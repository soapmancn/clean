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

    private static let devCacheExclusionNames: Set<String> = [
        "Homebrew",
        "pip",
        "Yarn",
        "CocoaPods",
        "ms-playwright"
    ]

    public init() {}

    public func scan(
        externalVolumePath: String? = nil,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        configStore: ConfigStore = .shared,
        onProgress: (@Sendable (String) -> Void)? = nil
    ) async throws -> CleanPreviewResult {
        try await Task.detached(priority: .userInitiated) { [self] in
            if let externalVolumePath {
                return try scanExternalVolume(
                    volumePath: externalVolumePath,
                    homeDirectory: homeDirectory,
                    configStore: configStore,
                    onProgress: onProgress
                )
            }
            return try scanHomeEnvironment(
                homeDirectory: homeDirectory,
                configStore: configStore,
                onProgress: onProgress
            )
        }.value
    }

    public func clean(
        items: [CleanItem],
        moveToTrash: Bool,
        configStore: ConfigStore = .shared,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        onProgress: (@Sendable (String) -> Void)? = nil
    ) async -> CleanExecutionResult {
        await Task.detached(priority: .userInitiated) {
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
                let adminResult = NativeFileSystemHelpers.elevatedRemove(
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

            emit("清理结束：废纸篓 \(trashedCount) 项，直接删除 \(removedCount) 项，跳过 \(skippedCount) 项，失败 \(failedItems.count) 项，释放约 \(ByteFormatter.format(freedBytes))")

            return CleanExecutionResult(
                freedBytes: freedBytes,
                removedCount: removedCount,
                trashedCount: trashedCount,
                skippedCount: skippedCount,
                failedItems: failedItems,
                logOutput: logLines.joined(separator: "\n")
            )
        }.value
    }

    // MARK: - Home Scan

    private func scanHomeEnvironment(
        homeDirectory: URL,
        configStore: ConfigStore,
        onProgress: (@Sendable (String) -> Void)?
    ) throws -> CleanPreviewResult {
        let fm = FileManager.default
        let patterns = configStore.loadCleanWhitelist()
        let homePath = homeDirectory.standardizedFileURL.path
        let realHomePath = fm.homeDirectoryForCurrentUser.standardizedFileURL.path
        let isRealHome = homePath == realHomePath

        let minCacheBytes: Int64 = isRealHome ? 64 * 1024 : 1
        let minLogBytes: Int64 = isRealHome ? 16 * 1024 : 1
        let minContainerBytes: Int64 = isRealHome ? 1_024 * 1024 : 1
        let savedStateAgeDays: Double = isRealHome ? 7 : 0

        var seenPaths = Set<String>()
        var categories: [CleanCategory] = []
        var logLines: [String] = []

        func emit(_ line: String) {
            logLines.append(line)
            onProgress?(line + "\n")
        }

        func makeItem(
            section: String,
            url: URL,
            displayName: String? = nil,
            note: String? = nil,
            safetyLevel: SafetyLevel,
            minBytes: Int64
        ) -> CleanItem? {
            let path = url.standardizedFileURL.path
            guard seenPaths.insert(path).inserted else { return nil }
            guard NativeFileSystemHelpers.isSafeToDelete(path: path, homePath: homePath) else { return nil }
            if configStore.isWhitelisted(path: path, patterns: patterns) {
                emit("[白名单跳过] \(path)")
                return nil
            }
            let metrics = NativeFileSystemHelpers.directorySizeAndCount(at: url)
            guard metrics.bytes >= minBytes else { return nil }
            return CleanItem(
                id: path,
                section: section,
                path: path,
                displayName: displayName ?? url.lastPathComponent,
                sizeBytes: metrics.bytes,
                sizeDisplay: ByteFormatter.format(metrics.bytes),
                itemCount: metrics.itemCount,
                note: note,
                safetyLevel: safetyLevel
            )
        }

        // 1. 浏览器缓存
        emit("正在扫描浏览器缓存...")
        let browserSection = "浏览器缓存"
        let browserSpecs: [(name: String, relPath: String)] = [
            ("Safari 网页缓存", "Library/Caches/com.apple.Safari"),
            ("Safari WebKit 缓存", "Library/Caches/com.apple.WebKit.WebContent"),
            ("Google Chrome 缓存", "Library/Caches/Google/Chrome"),
            ("Microsoft Edge 缓存", "Library/Caches/Microsoft Edge"),
            ("Arc 浏览器缓存", "Library/Caches/company.thebrowser.Browser"),
            ("Brave 浏览器缓存", "Library/Caches/BraveSoftware/Brave-Browser"),
            ("Firefox 浏览器缓存", "Library/Caches/Firefox/Profiles"),
            ("Vivaldi 浏览器缓存", "Library/Caches/Vivaldi"),
            ("Opera 浏览器缓存", "Library/Caches/com.operasoftware.Opera")
        ]
        var browserItems: [CleanItem] = []
        for spec in browserSpecs {
            try Task.checkCancellation()
            let target = homeDirectory.appendingPathComponent(spec.relPath)
            guard fm.fileExists(atPath: target.path) else { continue }
            if let item = makeItem(
                section: browserSection,
                url: target,
                displayName: spec.name,
                safetyLevel: .safe,
                minBytes: minCacheBytes
            ) {
                browserItems.append(item)
                emit("• \(spec.name): \(item.sizeDisplay)")
            }
        }
        if !browserItems.isEmpty {
            categories.append(CleanCategory(
                name: browserSection,
                items: browserItems.sorted { $0.sizeBytes > $1.sizeBytes },
                safetyLevel: .safe
            ))
        }

        // 2. 开发者与构建缓存
        emit("正在扫描开发者与构建缓存...")
        let devSection = "开发者与构建缓存"
        var devItems: [CleanItem] = []

        let derivedDataDir = homeDirectory.appendingPathComponent("Library/Developer/Xcode/DerivedData")
        if let children = try? fm.contentsOfDirectory(at: derivedDataDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for child in children where child.lastPathComponent != "ModuleCache.noindex" {
                try Task.checkCancellation()
                if let item = makeItem(
                    section: devSection,
                    url: child,
                    displayName: "Xcode · \(child.lastPathComponent)",
                    note: "DerivedData",
                    safetyLevel: .devCache,
                    minBytes: minCacheBytes
                ) {
                    devItems.append(item)
                }
            }
        }

        let devSpecs: [(name: String, relPath: String, note: String)] = [
            ("Xcode CoreSimulator 缓存", "Library/Developer/CoreSimulator/Caches", "模拟器缓存"),
            ("Homebrew 下载包缓存", "Library/Caches/Homebrew", "安装包缓存"),
            ("npm 依赖缓存", ".npm/_cacache", "Node.js"),
            ("pnpm 包存储缓存", "Library/pnpm/store", "Node.js"),
            ("Yarn 包缓存", "Library/Caches/Yarn", "Node.js"),
            ("pip Python 缓存", "Library/Caches/pip", "Python"),
            ("uv Python 缓存", ".cache/uv", "Python"),
            ("Cargo 注册表缓存", ".cargo/registry/cache", "Rust"),
            ("Gradle 构建缓存", ".gradle/caches", "Java / Android"),
            ("CocoaPods 依赖缓存", "Library/Caches/CocoaPods", "iOS / macOS"),
            ("Swift Package Manager 缓存", ".cache/swift-package-manager", "Swift"),
            ("Playwright 浏览器缓存", "Library/Caches/ms-playwright", "自动化测试"),
            ("Docker BuildX 构建缓存", ".docker/buildx/cache", "Docker")
        ]
        for spec in devSpecs {
            try Task.checkCancellation()
            let target = homeDirectory.appendingPathComponent(spec.relPath)
            guard fm.fileExists(atPath: target.path) else { continue }
            if let item = makeItem(
                section: devSection,
                url: target,
                displayName: spec.name,
                note: spec.note,
                safetyLevel: .devCache,
                minBytes: minCacheBytes
            ) {
                devItems.append(item)
                emit("• \(spec.name): \(item.sizeDisplay)")
            }
        }
        if !devItems.isEmpty {
            categories.append(CleanCategory(
                name: devSection,
                items: devItems.sorted { $0.sizeBytes > $1.sizeBytes },
                safetyLevel: .devCache
            ))
        }

        // 3. 用户应用缓存
        emit("正在扫描用户应用缓存...")
        let appCacheSection = "用户应用缓存"
        var appCacheItems: [CleanItem] = []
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
                if let item = makeItem(
                    section: appCacheSection,
                    url: child,
                    displayName: folderName,
                    safetyLevel: .safe,
                    minBytes: minCacheBytes
                ) {
                    appCacheItems.append(item)
                }
            }
        }
        if !appCacheItems.isEmpty {
            categories.append(CleanCategory(
                name: appCacheSection,
                items: appCacheItems.sorted { $0.sizeBytes > $1.sizeBytes },
                safetyLevel: .safe
            ))
        }

        // 4. 系统与应用日志
        emit("正在扫描日志与崩溃报告...")
        let logsSection = "系统与应用日志"
        var logItems: [CleanItem] = []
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
                if let item = makeItem(
                    section: logsSection,
                    url: child,
                    displayName: dirSpec.prefix + child.lastPathComponent,
                    safetyLevel: .safe,
                    minBytes: minLogBytes
                ) {
                    logItems.append(item)
                }
            }
        }
        if !logItems.isEmpty {
            categories.append(CleanCategory(
                name: logsSection,
                items: logItems.sorted { $0.sizeBytes > $1.sizeBytes },
                safetyLevel: .safe
            ))
        }

        // 5. 应用容器缓存与旧窗口状态
        emit("正在扫描容器缓存与旧窗口状态...")
        let containerSection = "应用容器缓存与旧状态"
        var containerItems: [CleanItem] = []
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
                for child in children {
                    if let item = makeItem(
                        section: containerSection,
                        url: child,
                        displayName: "\(bundleId) · \(child.lastPathComponent)",
                        note: "沙盒容器缓存",
                        safetyLevel: .safe,
                        minBytes: minContainerBytes
                    ) {
                        containerItems.append(item)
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
                if let item = makeItem(
                    section: containerSection,
                    url: stateURL,
                    displayName: stateURL.deletingPathExtension().lastPathComponent,
                    note: "旧窗口保存状态",
                    safetyLevel: .safe,
                    minBytes: minCacheBytes
                ) {
                    containerItems.append(item)
                }
            }
        }
        if !containerItems.isEmpty {
            categories.append(CleanCategory(
                name: containerSection,
                items: containerItems.sorted { $0.sizeBytes > $1.sizeBytes },
                safetyLevel: .safe
            ))
        }

        // 6. 废纸篓文件
        emit("正在扫描废纸篓...")
        let trashSection = "废纸篓"
        var trashItems: [CleanItem] = []
        let trashDir = homeDirectory.appendingPathComponent(".Trash")
        if let trashChildren = try? fm.contentsOfDirectory(at: trashDir, includingPropertiesForKeys: nil, options: []) {
            for child in trashChildren {
                try Task.checkCancellation()
                if let item = makeItem(
                    section: trashSection,
                    url: child,
                    displayName: child.lastPathComponent,
                    note: "将永久清空",
                    safetyLevel: .review,
                    minBytes: 1
                ) {
                    trashItems.append(item)
                }
            }
        }
        if !trashItems.isEmpty {
            categories.append(CleanCategory(
                name: trashSection,
                items: trashItems.sorted { $0.sizeBytes > $1.sizeBytes },
                safetyLevel: .review
            ))
        }

        let sortedCategories = categories.sorted { $0.totalBytes > $1.totalBytes }
        let totalBytes = sortedCategories.reduce(0) { $0 + $1.totalBytes }
        let totalItems = sortedCategories.reduce(0) { $0 + $1.items.count }
        emit("扫描完成：共 \(sortedCategories.count) 个分类，\(totalItems) 项，可释放 \(ByteFormatter.format(totalBytes))")

        return CleanPreviewResult(
            categories: sortedCategories,
            totalBytes: totalBytes,
            totalItems: totalItems,
            rawOutput: logLines.joined(separator: "\n")
        )
    }

    // MARK: - External Volume Scan

    private func scanExternalVolume(
        volumePath: String,
        homeDirectory: URL,
        configStore: ConfigStore,
        onProgress: (@Sendable (String) -> Void)?
    ) throws -> CleanPreviewResult {
        let fm = FileManager.default
        let volumeURL = URL(fileURLWithPath: volumePath)
        let patterns = configStore.loadCleanWhitelist()
        let homePath = homeDirectory.standardizedFileURL.path
        var logLines: [String] = []
        var seen = Set<String>()

        func emit(_ line: String) {
            logLines.append(line)
            onProgress?(line + "\n")
        }

        emit("正在扫描外接磁盘 \(volumeURL.lastPathComponent)...")

        var trashItems: [CleanItem] = []
        var systemClutterItems: [CleanItem] = []

        let volumeTrash = volumeURL.appendingPathComponent(".Trashes")
        if fm.fileExists(atPath: volumeTrash.path) {
            let path = volumeTrash.standardizedFileURL.path
            if !configStore.isWhitelisted(path: path, patterns: patterns),
               NativeFileSystemHelpers.isSafeToDelete(path: path, homePath: homePath) {
                let metrics = NativeFileSystemHelpers.directorySizeAndCount(at: volumeTrash)
                if metrics.bytes > 0 && seen.insert(path).inserted {
                    trashItems.append(CleanItem(
                        id: path,
                        section: "外接磁盘废纸篓",
                        path: path,
                        displayName: ".Trashes",
                        sizeBytes: metrics.bytes,
                        sizeDisplay: ByteFormatter.format(metrics.bytes),
                        itemCount: metrics.itemCount,
                        note: "清空外接卷废纸篓",
                        safetyLevel: .review
                    ))
                }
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
            let metrics = NativeFileSystemHelpers.directorySizeAndCount(at: target)
            if metrics.bytes > 0 {
                systemClutterItems.append(CleanItem(
                    id: path,
                    section: "外接磁盘索引与残留文件",
                    path: path,
                    displayName: name,
                    sizeBytes: metrics.bytes,
                    sizeDisplay: ByteFormatter.format(metrics.bytes),
                    itemCount: metrics.itemCount,
                    safetyLevel: .safe
                ))
            }
        }

        // Shallow scan (depth <= 3) for AppleDouble (._*) and .DS_Store files
        if let enumerator = fm.enumerator(
            at: volumeURL,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .totalFileAllocatedSizeKey, .fileSizeKey],
            options: [],
            errorHandler: { _, _ in true }
        ) {
            let rootComponentsCount = volumeURL.pathComponents.count
            for case let childURL as URL in enumerator {
                try Task.checkCancellation()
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
                    systemClutterItems.append(CleanItem(
                        id: path,
                        section: "外接磁盘索引与残留文件",
                        path: path,
                        displayName: fileName,
                        sizeBytes: bytes,
                        sizeDisplay: ByteFormatter.format(bytes),
                        itemCount: 1,
                        note: "Apple 元数据残留",
                        safetyLevel: .safe
                    ))
                }
            }
        }

        var categories: [CleanCategory] = []
        if !systemClutterItems.isEmpty {
            categories.append(CleanCategory(
                name: "外接磁盘索引与残留文件",
                items: systemClutterItems.sorted { $0.sizeBytes > $1.sizeBytes },
                safetyLevel: .safe
            ))
        }
        if !trashItems.isEmpty {
            categories.append(CleanCategory(
                name: "外接磁盘废纸篓",
                items: trashItems.sorted { $0.sizeBytes > $1.sizeBytes },
                safetyLevel: .review
            ))
        }

        let sortedCategories = categories.sorted { $0.totalBytes > $1.totalBytes }
        let totalBytes = sortedCategories.reduce(0) { $0 + $1.totalBytes }
        let totalItems = sortedCategories.reduce(0) { $0 + $1.items.count }
        emit("外接磁盘扫描完成：\(totalItems) 项，可释放 \(ByteFormatter.format(totalBytes))")

        return CleanPreviewResult(
            categories: sortedCategories,
            totalBytes: totalBytes,
            totalItems: totalItems,
            rawOutput: logLines.joined(separator: "\n")
        )
    }
}
