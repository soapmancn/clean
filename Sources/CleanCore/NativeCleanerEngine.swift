import AppKit
import Foundation

public final class NativeCleanerEngine: @unchecked Sendable {
    public static let shared = NativeCleanerEngine()

    private static let protectedApplePrefixes = [
        "com.apple.bird",
        "com.apple.cloudkit",
        "com.apple.icloud",
        "com.apple.launchservices",
        "com.apple.iconservices",
        "com.apple.nsservicescache",
        "com.apple.spotlight",
        "cloudkit",
        "com.apple.homekit",
        "com.apple.addressbook",
        "com.apple.tcc",
        "com.apple.accountsd",
        "com.apple.security"
    ]

    private static let browserCacheExclusionNames: Set<String> = [
        "com.apple.Safari",
        "com.apple.WebKit.WebContent",
        "Google",
        "Microsoft Edge",
        "company.thebrowser.Browser",
        "BraveSoftware",
        "Firefox",
        "Vivaldi",
        "com.operasoftware.Opera"
    ]

    private static let browserRunningBundleMap: [String: [String]] = [
        "Library/Caches/com.apple.Safari": ["com.apple.Safari"],
        "Library/Caches/com.apple.WebKit.WebContent": ["com.apple.Safari"],
        "Library/Caches/Google/Chrome": ["com.google.Chrome"],
        "Library/Caches/Microsoft Edge": ["com.microsoft.edgemac"],
        "Library/Caches/company.thebrowser.Browser": ["company.thebrowser.Browser"],
        "Library/Caches/BraveSoftware/Brave-Browser": ["com.brave.Browser"],
        "Library/Caches/Firefox/Profiles": ["org.mozilla.firefox"],
        "Library/Caches/Vivaldi": ["com.vivaldi.Vivaldi"],
        "Library/Caches/com.operasoftware.Opera": ["com.operasoftware.Opera"]
    ]

    private static let devCacheExclusionNames: Set<String> = [
        "Homebrew",
        "pip",
        "Yarn",
        "CocoaPods",
        "ms-playwright"
    ]

    private struct ScanTarget: Sendable {
        let section: String
        let url: URL
        let displayName: String
        let note: String?
        let safetyLevel: SafetyLevel
        let minBytes: Int64
        let isInUse: Bool
    }

    public init() {}

    public func scan(
        externalVolumePath: String? = nil,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        configStore: ConfigStore = .shared,
        includeSandboxContainers: Bool = false,
        runningBundleIDsOverride: Set<String>? = nil,
        runningAppNamesOverride: Set<String>? = nil,
        onProgress: (@Sendable (String) -> Void)? = nil
    ) async throws -> CleanPreviewResult {
        let runningInfo: (bundleIDs: Set<String>, names: Set<String>)
        if let ids = runningBundleIDsOverride, let names = runningAppNamesOverride {
            runningInfo = (ids, names)
        } else {
            runningInfo = await MainActor.run {
                var ids = Set<String>()
                var names = Set<String>()
                for app in NSWorkspace.shared.runningApplications {
                    if let bid = app.bundleIdentifier?.lowercased(), !bid.isEmpty {
                        ids.insert(bid)
                    }
                    if let loc = app.localizedName?.lowercased(), loc.count >= 4 {
                        names.insert(loc)
                    }
                }
                return (ids, names)
            }
        }

        return try await NativeFileSystemHelpers.runCancellableDetached(priority: .userInitiated) { [self] in
            if let externalVolumePath {
                return try await scanExternalVolume(
                    volumePath: externalVolumePath,
                    homeDirectory: homeDirectory,
                    configStore: configStore,
                    onProgress: onProgress
                )
            }
            return try await scanHomeEnvironment(
                homeDirectory: homeDirectory,
                configStore: configStore,
                includeSandboxContainers: includeSandboxContainers,
                runningBundleIDs: runningInfo.bundleIDs,
                runningAppNames: runningInfo.names,
                onProgress: onProgress
            )
        }
    }

    public func clean(
        items: [CleanItem],
        moveToTrash: Bool,
        configStore: ConfigStore = .shared,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        onProgress: (@Sendable (String) -> Void)? = nil
    ) async -> CleanExecutionResult {
        await NativeFileSystemHelpers.runCancellableDetached(priority: .userInitiated) {
            let fm = FileManager.default
            let patterns = configStore.loadCleanWhitelist()
            let homePath = homeDirectory.standardizedFileURL.path
            let trashPrefix = homeDirectory.appendingPathComponent(".Trash").standardizedFileURL.path + "/"

            var freedBytes: Int64 = 0
            var removedCount = 0
            var trashedCount = 0
            var skippedCount = 0
            var failedItems: [(path: String, reason: String)] = []
            var logLines: [String] = []

            func emit(_ line: String) {
                logLines.append(line)
                onProgress?(line + "\n")
            }

            var seenPaths = Set<String>()
            var adminCandidates: [CleanItem] = []

            for item in items {
                if Task.isCancelled { break }
                let normalizedPath = URL(fileURLWithPath: item.path).standardizedFileURL.path
                guard seenPaths.insert(normalizedPath).inserted else { continue }

                if configStore.isWhitelisted(path: normalizedPath, patterns: patterns) {
                    skippedCount += 1
                    emit("[白名单跳过] \(normalizedPath)")
                    continue
                }

                guard NativeFileSystemHelpers.isSafeToDelete(path: normalizedPath, homePath: homePath) else {
                    skippedCount += 1
                    emit("[安全规则跳过] \(normalizedPath)")
                    continue
                }

                guard fm.fileExists(atPath: normalizedPath) else {
                    continue
                }

                let itemURL = URL(fileURLWithPath: normalizedPath)
                let alreadyInTrash = normalizedPath.hasPrefix(trashPrefix)

                do {
                    if moveToTrash && !alreadyInTrash {
                        try fm.trashItem(at: itemURL, resultingItemURL: nil)
                        trashedCount += 1
                        freedBytes += item.sizeBytes
                        emit("[移至废纸篓] \(normalizedPath) (\(item.sizeDisplay))")
                    } else {
                        try fm.removeItem(at: itemURL)
                        removedCount += 1
                        freedBytes += item.sizeBytes
                        emit("[已删除] \(normalizedPath) (\(item.sizeDisplay))")
                    }
                } catch {
                    if NativeFileSystemHelpers.isPermissionError(error) {
                        adminCandidates.append(item)
                    } else {
                        failedItems.append((normalizedPath, error.localizedDescription))
                        emit("[失败] \(normalizedPath): \(error.localizedDescription)")
                    }
                }
            }

            if !adminCandidates.isEmpty && !Task.isCancelled {
                emit("[权限] 正在请求 macOS 管理员授权以清理 \(adminCandidates.count) 个受保护项目...")
                let adminResult = await NativeFileSystemHelpers.elevatedRemove(
                    paths: adminCandidates.map(\.path),
                    homePath: homePath
                )
                let candidateByPath = Dictionary(
                    adminCandidates.map { (URL(fileURLWithPath: $0.path).standardizedFileURL.path, $0) },
                    uniquingKeysWith: { first, _ in first }
                )
                for path in adminResult.succeeded {
                    let norm = URL(fileURLWithPath: path).standardizedFileURL.path
                    removedCount += 1
                    let bytes = candidateByPath[norm]?.sizeBytes ?? 0
                    freedBytes += bytes
                    emit("[管理员已删除] \(norm) (\(ByteFormatter.format(bytes)))")
                }
                for failure in adminResult.failed {
                    failedItems.append(failure)
                    emit("[失败] \(failure.path): \(failure.reason)")
                }
            }

            let cancelled = Task.isCancelled
            emit(L10n.f(
                "清理结束：废纸篓 %@ 项，直接删除 %@ 项，跳过 %@ 项，失败 %@ 项，释放约 %@",
                "\(trashedCount)", "\(removedCount)", "\(skippedCount)", "\(failedItems.count)", ByteFormatter.format(freedBytes)
            ))

            return CleanExecutionResult(
                freedBytes: freedBytes,
                removedCount: removedCount,
                trashedCount: trashedCount,
                skippedCount: skippedCount,
                failedItems: failedItems,
                logOutput: logLines.joined(separator: "\n"),
                wasCancelled: cancelled
            )
        }
    }

    // MARK: - Home Scan

    private func scanHomeEnvironment(
        homeDirectory: URL,
        configStore: ConfigStore,
        includeSandboxContainers: Bool,
        runningBundleIDs: Set<String>,
        runningAppNames: Set<String>,
        onProgress: (@Sendable (String) -> Void)?
    ) async throws -> CleanPreviewResult {
        let fm = FileManager.default
        let patterns = configStore.loadCleanWhitelist()
        let homePath = homeDirectory.standardizedFileURL.path
        let realHomePath = fm.homeDirectoryForCurrentUser.standardizedFileURL.path
        let isRealHome = homePath == realHomePath

        let minCacheBytes: Int64 = isRealHome ? 64 * 1024 : 1
        let minLogBytes: Int64 = isRealHome ? 16 * 1024 : 1
        let minContainerBytes: Int64 = isRealHome ? 1_024 * 1024 : 1
        let minInstallerBytes: Int64 = isRealHome ? 1_024 * 1024 : 1
        let savedStateAgeDays: Double = isRealHome ? 7 : 0

        var seenPaths = Set<String>()
        var targets: [ScanTarget] = []
        var logLines: [String] = []

        func emit(_ line: String) {
            logLines.append(line)
            onProgress?(line + "\n")
        }

        func enqueue(
            section: String,
            url: URL,
            displayName: String? = nil,
            note: String? = nil,
            safetyLevel: SafetyLevel,
            minBytes: Int64,
            isInUse: Bool = false
        ) {
            let path = url.standardizedFileURL.path
            guard seenPaths.insert(path).inserted else { return }
            guard NativeFileSystemHelpers.isSafeToDelete(path: path, homePath: homePath) else { return }
            if configStore.isWhitelisted(path: path, patterns: patterns) {
                emit("[白名单跳过] \(path)")
                return
            }
            let effectiveNote = isInUse ? L10n.t("应用运行中，默认不勾选") : note
            targets.append(ScanTarget(
                section: section,
                url: url,
                displayName: displayName ?? url.lastPathComponent,
                note: effectiveNote,
                safetyLevel: safetyLevel,
                minBytes: minBytes,
                isInUse: isInUse
            ))
        }

        func isCacheFolderInUse(_ folderName: String) -> Bool {
            let lower = folderName.lowercased()
            if runningBundleIDs.contains(lower) {
                return true
            }
            if runningBundleIDs.contains(where: { lower.hasPrefix($0 + ".") || lower == $0 }) {
                return true
            }
            if lower.count >= 4 && runningAppNames.contains(lower) {
                return true
            }
            return false
        }

        // 1. 浏览器缓存
        emit(L10n.t("正在扫描浏览器缓存..."))
        let browserSection = L10n.t("浏览器缓存")
        let browserSpecs: [(name: String, relPath: String)] = [
            (L10n.t("Safari 网页缓存"), "Library/Caches/com.apple.Safari"),
            (L10n.t("Safari WebKit 缓存"), "Library/Caches/com.apple.WebKit.WebContent"),
            (L10n.t("Google Chrome 缓存"), "Library/Caches/Google/Chrome"),
            (L10n.t("Microsoft Edge 缓存"), "Library/Caches/Microsoft Edge"),
            (L10n.t("Arc 浏览器缓存"), "Library/Caches/company.thebrowser.Browser"),
            (L10n.t("Brave 浏览器缓存"), "Library/Caches/BraveSoftware/Brave-Browser"),
            (L10n.t("Firefox 浏览器缓存"), "Library/Caches/Firefox/Profiles"),
            (L10n.t("Vivaldi 浏览器缓存"), "Library/Caches/Vivaldi"),
            (L10n.t("Opera 浏览器缓存"), "Library/Caches/com.operasoftware.Opera")
        ]
        for spec in browserSpecs {
            try Task.checkCancellation()
            let target = homeDirectory.appendingPathComponent(spec.relPath)
            guard fm.fileExists(atPath: target.path) else { continue }
            let mappedIDs = Self.browserRunningBundleMap[spec.relPath] ?? []
            let inUse = mappedIDs.contains { runningBundleIDs.contains($0.lowercased()) }
            enqueue(
                section: browserSection,
                url: target,
                displayName: spec.name,
                safetyLevel: .safe,
                minBytes: minCacheBytes,
                isInUse: inUse
            )
        }

        // 2. 开发者与构建缓存
        emit(L10n.t("正在扫描开发者与构建缓存..."))
        let devSection = L10n.t("开发者与构建缓存")
        let derivedDataDir = homeDirectory.appendingPathComponent("Library/Developer/Xcode/DerivedData")
        if let children = try? fm.contentsOfDirectory(at: derivedDataDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for child in children where child.lastPathComponent != "ModuleCache.noindex" {
                try Task.checkCancellation()
                enqueue(
                    section: devSection,
                    url: child,
                    displayName: "Xcode · \(child.lastPathComponent)",
                    note: "DerivedData",
                    safetyLevel: .devCache,
                    minBytes: minCacheBytes
                )
            }
        }

        let devSpecs: [(name: String, relPath: String, note: String)] = [
            (L10n.t("Xcode CoreSimulator 缓存"), "Library/Developer/CoreSimulator/Caches", L10n.t("模拟器缓存")),
            (L10n.t("Homebrew 下载包缓存"), "Library/Caches/Homebrew", L10n.t("安装包缓存")),
            (L10n.t("npm 依赖缓存"), ".npm/_cacache", "Node.js"),
            (L10n.t("pnpm 包存储缓存"), "Library/pnpm/store", "Node.js"),
            (L10n.t("Yarn 包缓存"), "Library/Caches/Yarn", "Node.js"),
            (L10n.t("pip Python 缓存"), "Library/Caches/pip", "Python"),
            (L10n.t("uv Python 缓存"), ".cache/uv", "Python"),
            (L10n.t("Cargo 注册表缓存"), ".cargo/registry/cache", "Rust"),
            (L10n.t("Gradle 构建缓存"), ".gradle/caches", "Java / Android"),
            (L10n.t("CocoaPods 依赖缓存"), "Library/Caches/CocoaPods", "iOS / macOS"),
            (L10n.t("Swift Package Manager 缓存"), ".cache/swift-package-manager", "Swift"),
            (L10n.t("Playwright 浏览器缓存"), "Library/Caches/ms-playwright", L10n.t("自动化测试")),
            (L10n.t("Docker BuildX 构建缓存"), ".docker/buildx/cache", "Docker")
        ]
        for spec in devSpecs {
            try Task.checkCancellation()
            let target = homeDirectory.appendingPathComponent(spec.relPath)
            guard fm.fileExists(atPath: target.path) else { continue }
            enqueue(
                section: devSection,
                url: target,
                displayName: spec.name,
                note: spec.note,
                safetyLevel: .devCache,
                minBytes: minCacheBytes
            )
        }

        // 3. 用户应用缓存
        emit(L10n.t("正在扫描用户应用缓存..."))
        let appCacheSection = L10n.t("用户应用缓存")
        let userCachesDir = homeDirectory.appendingPathComponent("Library/Caches")
        if let cacheChildren = try? fm.contentsOfDirectory(at: userCachesDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for child in cacheChildren {
                try Task.checkCancellation()
                let folderName = child.lastPathComponent
                let lowerName = folderName.lowercased()
                if Self.protectedApplePrefixes.contains(where: { lowerName.hasPrefix($0) }) {
                    continue
                }
                if Self.browserCacheExclusionNames.contains(folderName) || Self.devCacheExclusionNames.contains(folderName) {
                    continue
                }
                enqueue(
                    section: appCacheSection,
                    url: child,
                    displayName: folderName,
                    safetyLevel: .safe,
                    minBytes: minCacheBytes,
                    isInUse: isCacheFolderInUse(folderName)
                )
            }
        }

        // 4. 系统与应用日志
        emit(L10n.t("正在扫描日志与崩溃报告..."))
        let logsSection = L10n.t("系统与应用日志")
        let logDirs: [(url: URL, prefix: String)] = [
            (homeDirectory.appendingPathComponent("Library/Logs"), ""),
            (homeDirectory.appendingPathComponent("Library/Application Support/CrashReporter"), "CrashReporter · ")
        ]
        for dirSpec in logDirs {
            guard let children = try? fm.contentsOfDirectory(at: dirSpec.url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
                continue
            }
            for child in children {
                try Task.checkCancellation()
                enqueue(
                    section: logsSection,
                    url: child,
                    displayName: dirSpec.prefix + child.lastPathComponent,
                    safetyLevel: .safe,
                    minBytes: minLogBytes
                )
            }
        }

        // 5. 应用容器缓存与旧窗口状态 (containers are opt-in to avoid macOS TCC prompt storms)
        emit(L10n.t("正在扫描容器缓存与旧窗口状态..."))
        let containerSection = L10n.t("应用容器缓存与旧状态")
        if includeSandboxContainers {
            let containersDir = homeDirectory.appendingPathComponent("Library/Containers")
            if let containers = try? fm.contentsOfDirectory(at: containersDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                for container in containers {
                    try Task.checkCancellation()
                    let bundleId = container.lastPathComponent
                    let lower = bundleId.lowercased()
                    if Self.protectedApplePrefixes.contains(where: { lower.hasPrefix($0) }) || lower.hasPrefix("com.apple.") {
                        continue
                    }
                    let dataCacheDir = container.appendingPathComponent("Data/Library/Caches")
                    guard let children = try? fm.contentsOfDirectory(at: dataCacheDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
                        continue
                    }
                    let inUse = isCacheFolderInUse(bundleId)
                    for child in children {
                        enqueue(
                            section: containerSection,
                            url: child,
                            displayName: "\(bundleId) · \(child.lastPathComponent)",
                            note: L10n.t("沙盒容器缓存"),
                            safetyLevel: .safe,
                            minBytes: minContainerBytes,
                            isInUse: inUse
                        )
                    }
                }
            }
        }

        let savedStateDir = homeDirectory.appendingPathComponent("Library/Saved Application State")
        let cutoffDate = Date().addingTimeInterval(-savedStateAgeDays * 86_400)
        if let savedStates = try? fm.contentsOfDirectory(at: savedStateDir, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]) {
            for stateURL in savedStates where stateURL.pathExtension == "savedState" {
                try Task.checkCancellation()
                if savedStateAgeDays > 0,
                   let vals = try? stateURL.resourceValues(forKeys: [.contentModificationDateKey]),
                   let mtime = vals.contentModificationDate,
                   mtime > cutoffDate {
                    continue
                }
                enqueue(
                    section: containerSection,
                    url: stateURL,
                    displayName: stateURL.deletingPathExtension().lastPathComponent,
                    note: L10n.t("旧窗口保存状态"),
                    safetyLevel: .safe,
                    minBytes: minCacheBytes
                )
            }
        }

        // 6. 下载目录安装包 (.dmg/.pkg/.mpkg) — review-only, unchecked by default
        emit(L10n.t("正在扫描下载目录安装包..."))
        let downloadsSection = L10n.t("下载目录安装包")
        let downloadsDir = homeDirectory.appendingPathComponent("Downloads")
        let installerExts: Set<String> = ["dmg", "pkg", "mpkg"]
        if let downloads = try? fm.contentsOfDirectory(at: downloadsDir, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) {
            for fileURL in downloads where installerExts.contains(fileURL.pathExtension.lowercased()) {
                try Task.checkCancellation()
                enqueue(
                    section: downloadsSection,
                    url: fileURL,
                    displayName: fileURL.lastPathComponent,
                    note: L10n.t("旧安装包（.dmg/.pkg）"),
                    safetyLevel: .review,
                    minBytes: minInstallerBytes
                )
            }
        }

        // 7. 废纸篓文件 — review-only, unchecked by default
        emit(L10n.t("正在扫描废纸篓..."))
        let trashSection = L10n.t("废纸篓")
        let trashDir = homeDirectory.appendingPathComponent(".Trash")
        if let trashChildren = try? fm.contentsOfDirectory(at: trashDir, includingPropertiesForKeys: nil, options: []) {
            for child in trashChildren {
                try Task.checkCancellation()
                enqueue(
                    section: trashSection,
                    url: child,
                    displayName: child.lastPathComponent,
                    note: L10n.t("将永久清空"),
                    safetyLevel: .review,
                    minBytes: 1
                )
            }
        }

        // Compute sizes in parallel with bounded concurrency
        let items = try await measureTargetsInParallel(targets, maxConcurrent: 8)
        let grouped = Dictionary(grouping: items, by: \.section)
        let sectionOrder: [(name: String, level: SafetyLevel)] = [
            (browserSection, .safe),
            (devSection, .devCache),
            (appCacheSection, .safe),
            (logsSection, .safe),
            (containerSection, .safe),
            (downloadsSection, .review),
            (trashSection, .review)
        ]

        var categories: [CleanCategory] = []
        for spec in sectionOrder {
            if let sectionItems = grouped[spec.name], !sectionItems.isEmpty {
                categories.append(CleanCategory(
                    name: spec.name,
                    items: sectionItems.sorted { $0.sizeBytes > $1.sizeBytes },
                    safetyLevel: spec.level
                ))
            }
        }

        let sortedCategories = categories.sorted { $0.totalBytes > $1.totalBytes }
        let totalBytes = sortedCategories.reduce(0) { $0 + $1.totalBytes }
        let totalItems = sortedCategories.reduce(0) { $0 + $1.items.count }
        emit(L10n.f("扫描完成：共 %@ 个分类，%@ 项，可释放 %@", "\(sortedCategories.count)", "\(totalItems)", ByteFormatter.format(totalBytes)))

        return CleanPreviewResult(
            categories: sortedCategories,
            totalBytes: totalBytes,
            totalItems: totalItems,
            rawOutput: logLines.joined(separator: "\n")
        )
    }

    private func measureTargetsInParallel(_ targets: [ScanTarget], maxConcurrent: Int) async throws -> [CleanItem] {
        guard !targets.isEmpty else { return [] }
        return try await withThrowingTaskGroup(of: CleanItem?.self) { group in
            var nextIndex = 0
            var results: [CleanItem] = []

            func enqueueNext() {
                guard nextIndex < targets.count else { return }
                let target = targets[nextIndex]
                nextIndex += 1
                group.addTask {
                    try Task.checkCancellation()
                    let metrics = NativeFileSystemHelpers.directorySizeAndCount(at: target.url)
                    try Task.checkCancellation()
                    guard metrics.bytes >= target.minBytes else { return nil }
                    return CleanItem(
                        id: target.url.standardizedFileURL.path,
                        section: target.section,
                        path: target.url.standardizedFileURL.path,
                        displayName: target.displayName,
                        sizeBytes: metrics.bytes,
                        sizeDisplay: ByteFormatter.format(metrics.bytes),
                        itemCount: metrics.itemCount,
                        note: target.note,
                        safetyLevel: target.safetyLevel,
                        isInUse: target.isInUse
                    )
                }
            }

            for _ in 0..<min(maxConcurrent, targets.count) {
                enqueueNext()
            }

            while let item = try await group.next() {
                if let item {
                    results.append(item)
                }
                enqueueNext()
            }
            return results
        }
    }

    // MARK: - External Volume Scan

    private func scanExternalVolume(
        volumePath: String,
        homeDirectory: URL,
        configStore: ConfigStore,
        onProgress: (@Sendable (String) -> Void)?
    ) async throws -> CleanPreviewResult {
        let fm = FileManager.default
        let volumeURL = URL(fileURLWithPath: volumePath)
        let patterns = configStore.loadCleanWhitelist()
        let homePath = homeDirectory.standardizedFileURL.path
        var logLines: [String] = []
        var seen = Set<String>()
        var targets: [ScanTarget] = []

        func emit(_ line: String) {
            logLines.append(line)
            onProgress?(line + "\n")
        }

        emit(L10n.f("正在扫描外接磁盘 %@...", volumeURL.lastPathComponent))

        let trashSection = L10n.t("外接磁盘废纸篓")
        let clutterSection = L10n.t("外接磁盘索引与残留文件")

        let volumeTrash = volumeURL.appendingPathComponent(".Trashes")
        if fm.fileExists(atPath: volumeTrash.path) {
            let path = volumeTrash.standardizedFileURL.path
            if !configStore.isWhitelisted(path: path, patterns: patterns),
               NativeFileSystemHelpers.isSafeToDelete(path: path, homePath: homePath),
               seen.insert(path).inserted {
                targets.append(ScanTarget(
                    section: trashSection,
                    url: volumeTrash,
                    displayName: ".Trashes",
                    note: L10n.t("清空外接卷废纸篓"),
                    safetyLevel: .review,
                    minBytes: 1,
                    isInUse: false
                ))
            }
        }

        let clutterNames = [".Spotlight-V100", ".fseventsd", ".TemporaryItems"]
        for name in clutterNames {
            try Task.checkCancellation()
            let target = volumeURL.appendingPathComponent(name)
            guard fm.fileExists(atPath: target.path) else { continue }
            let path = target.standardizedFileURL.path
            guard seen.insert(path).inserted else { continue }
            guard !configStore.isWhitelisted(path: path, patterns: patterns) else { continue }
            targets.append(ScanTarget(
                section: clutterSection,
                url: target,
                displayName: name,
                note: nil,
                safetyLevel: .safe,
                minBytes: 1,
                isInUse: false
            ))
        }

        var systemClutterItems = try await measureTargetsInParallel(targets, maxConcurrent: 4)
        var trashItems = systemClutterItems.filter { $0.section == trashSection }
        systemClutterItems = systemClutterItems.filter { $0.section == clutterSection }

        // Shallow scan (depth <= 3) for AppleDouble (._*) and .DS_Store files (synchronous helper for Swift 6 compatibility)
        let clutterFiles = collectExternalClutterFiles(
            volumeURL: volumeURL,
            clutterSection: clutterSection,
            clutterNames: clutterNames,
            seen: &seen,
            configStore: configStore,
            patterns: patterns
        )
        systemClutterItems.append(contentsOf: clutterFiles)

        var categories: [CleanCategory] = []
        if !systemClutterItems.isEmpty {
            categories.append(CleanCategory(
                name: clutterSection,
                items: systemClutterItems.sorted { $0.sizeBytes > $1.sizeBytes },
                safetyLevel: .safe
            ))
        }
        if !trashItems.isEmpty {
            trashItems.sort { $0.sizeBytes > $1.sizeBytes }
            categories.append(CleanCategory(
                name: trashSection,
                items: trashItems,
                safetyLevel: .review
            ))
        }

        let sortedCategories = categories.sorted { $0.totalBytes > $1.totalBytes }
        let totalBytes = sortedCategories.reduce(0) { $0 + $1.totalBytes }
        let totalItems = sortedCategories.reduce(0) { $0 + $1.items.count }
        emit(L10n.f("外接磁盘扫描完成：%@ 项，可释放 %@", "\(totalItems)", ByteFormatter.format(totalBytes)))

        return CleanPreviewResult(
            categories: sortedCategories,
            totalBytes: totalBytes,
            totalItems: totalItems,
            rawOutput: logLines.joined(separator: "\n")
        )
    }

    private func collectExternalClutterFiles(
        volumeURL: URL,
        clutterSection: String,
        clutterNames: [String],
        seen: inout Set<String>,
        configStore: ConfigStore,
        patterns: [String]
    ) -> [CleanItem] {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: volumeURL,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .totalFileAllocatedSizeKey, .fileSizeKey],
            options: [],
            errorHandler: { _, _ in true }
        ) else {
            return []
        }

        var items: [CleanItem] = []
        let rootComponentsCount = volumeURL.pathComponents.count
        var step = 0
        for case let childURL as URL in enumerator {
            step += 1
            if step & 0xFF == 0 && Task.isCancelled {
                break
            }
            let depth = childURL.pathComponents.count - rootComponentsCount
            let values = try? childURL.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .totalFileAllocatedSizeKey, .fileSizeKey])
            if values?.isDirectory == true {
                if depth >= 3 || clutterNames.contains(childURL.lastPathComponent) || childURL.lastPathComponent == ".Trashes" {
                    enumerator.skipDescendants()
                }
                continue
            }
            let fileName = childURL.lastPathComponent
            guard fileName == ".DS_Store" || fileName.hasPrefix("._") else { continue }
            let path = childURL.standardizedFileURL.path
            guard seen.insert(path).inserted else { continue }
            guard !configStore.isWhitelisted(path: path, patterns: patterns) else { continue }
            let bytes = Int64(values?.totalFileAllocatedSize ?? values?.fileSize ?? 0)
            if bytes > 0 {
                items.append(CleanItem(
                    id: path,
                    section: clutterSection,
                    path: path,
                    displayName: fileName,
                    sizeBytes: bytes,
                    sizeDisplay: ByteFormatter.format(bytes),
                    itemCount: 1,
                    note: L10n.t("Apple 元数据残留"),
                    safetyLevel: .safe
                ))
            }
        }
        return items
    }
}
