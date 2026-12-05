import AppKit
import Foundation

public final class NativeUninstallerEngine: @unchecked Sendable {
    public static let shared = NativeUninstallerEngine()

    public init() {}

    /// Fast metadata scan (without directory traversal) so the app list renders immediately.
    public func quickScanInstalledApps(searchDirectories: [URL]? = nil) -> [InstalledApp] {
        let fm = FileManager.default
        let defaultDirs = [
            URL(fileURLWithPath: "/Applications"),
            fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications")
        ]
        let dirs = searchDirectories ?? defaultDirs
        let homebrewApps = scanHomebrewCaskAppNames()

        var results: [InstalledApp] = []
        var seen = Set<String>()

        func inspectBundle(at url: URL) {
            let standardized = url.standardizedFileURL.path
            guard seen.insert(standardized).inserted else { return }

            let plistURL = url.appendingPathComponent("Contents/Info.plist")
            var plist: [String: Any]?
            if let data = try? Data(contentsOf: plistURL),
               let obj = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] {
                plist = obj
            }

            let fileStem = url.deletingPathExtension().lastPathComponent
            let displayName = (plist?["CFBundleDisplayName"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let bundleName = (plist?["CFBundleName"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedName = [displayName, bundleName, fileStem]
                .compactMap { $0 }
                .first { !$0.isEmpty } ?? fileStem

            let bundleId = (plist?["CFBundleIdentifier"] as? String) ?? "unknown"
            let isBrew = homebrewApps.contains(url.lastPathComponent.lowercased()) ||
                homebrewApps.contains(fileStem.lowercased())

            results.append(InstalledApp(
                name: resolvedName,
                bundleId: bundleId,
                source: isBrew ? "Homebrew" : "App",
                uninstallName: fileStem,
                path: standardized,
                size: "--",
                sizeBytesValue: nil
            ))
        }

        for dir in dirs {
            guard let items = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else {
                continue
            }
            for itemURL in items {
                if itemURL.pathExtension.lowercased() == "app" {
                    inspectBundle(at: itemURL)
                } else {
                    let isDir = (try? itemURL.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
                    if isDir,
                       let subItems = try? fm.contentsOfDirectory(at: itemURL, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                        for sub in subItems where sub.pathExtension.lowercased() == "app" {
                            inspectBundle(at: sub)
                        }
                    }
                }
            }
        }

        return results.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Computes exact disk usage for each installed app bundle in parallel.
    public func populateSizes(for apps: [InstalledApp]) async -> [InstalledApp] {
        guard !apps.isEmpty else { return [] }
        return await withTaskGroup(of: (Int, InstalledApp).self) { group in
            let maxConcurrent = 8
            var nextIndex = 0

            func enqueueNext() {
                guard nextIndex < apps.count else { return }
                let index = nextIndex
                let app = apps[index]
                nextIndex += 1
                group.addTask {
                    if Task.isCancelled {
                        return (index, app)
                    }
                    let metrics = NativeFileSystemHelpers.directorySizeAndCount(at: URL(fileURLWithPath: app.path))
                    let formatted = metrics.bytes > 0 ? ByteFormatter.format(metrics.bytes) : app.size
                    let updated = InstalledApp(
                        name: app.name,
                        bundleId: app.bundleId,
                        source: app.source,
                        uninstallName: app.uninstallName,
                        path: app.path,
                        size: formatted,
                        sizeBytesValue: metrics.bytes
                    )
                    return (index, updated)
                }
            }

            for _ in 0..<min(maxConcurrent, apps.count) {
                enqueueNext()
            }

            var buffer = apps
            while let (idx, updatedApp) = await group.next() {
                buffer[idx] = updatedApp
                if !Task.isCancelled {
                    enqueueNext()
                }
            }
            return buffer
        }
    }

    /// Native macOS leftover scanner covering caches, preferences, containers, receipts, and launch agents.
    public func scanLeftovers(
        for app: InstalledApp,
        includePersonalData: Bool,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        systemLibraryDirectory: URL = URL(fileURLWithPath: "/Library"),
        receiptsDirectory: URL = URL(fileURLWithPath: "/private/var/db/receipts")
    ) async -> UninstallPreview {
        await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let homePath = homeDirectory.standardizedFileURL.path
            let bundleId = app.bundleId.trimmingCharacters(in: .whitespacesAndNewlines)
            let hasValidBundleId = !bundleId.isEmpty && bundleId != "unknown"
            let bundleStem = URL(fileURLWithPath: app.path).deletingPathExtension().lastPathComponent

            var nameTokens: Set<String> = []
            for candidate in [app.name, bundleStem, app.uninstallName] {
                let cleaned = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
                if cleaned.count >= 4 {
                    nameTokens.insert(cleaned.lowercased())
                    nameTokens.insert(cleaned.lowercased().replacingOccurrences(of: " ", with: ""))
                    nameTokens.insert(cleaned.lowercased().replacingOccurrences(of: " ", with: "-"))
                }
            }

            func matchesEntry(_ entryName: String, strictBundleOnly: Bool) -> Bool {
                let lowerEntry = entryName.lowercased()
                if hasValidBundleId {
                    let lowerId = bundleId.lowercased()
                    if lowerEntry == lowerId ||
                        lowerEntry.hasPrefix(lowerId + ".") ||
                        lowerEntry.hasPrefix(lowerId + "-") ||
                        lowerEntry.contains(lowerId) {
                        return true
                    }
                    // Group container patterns like TEAMID.com.vendor.app
                    if lowerEntry.hasSuffix(".\(lowerId)") {
                        return true
                    }
                }
                if strictBundleOnly {
                    return false
                }
                let normalizedEntry = lowerEntry
                    .replacingOccurrences(of: ".plist", with: "")
                    .replacingOccurrences(of: ".savedstate", with: "")
                    .replacingOccurrences(of: ".binarycookies", with: "")
                let compactEntry = normalizedEntry
                    .replacingOccurrences(of: " ", with: "")
                    .replacingOccurrences(of: "-", with: "")
                for token in nameTokens {
                    if normalizedEntry == token || compactEntry == token {
                        return true
                    }
                    if token.count >= 6 && (normalizedEntry.hasPrefix(token + ".") || normalizedEntry.hasPrefix(token + " ")) {
                        return true
                    }
                }
                return false
            }

            var candidatePaths: [(url: URL, kind: UninstallLeftoverItem.Kind)] = []
            var seenPaths = Set<String>()

            func appendCandidate(url: URL, kind: UninstallLeftoverItem.Kind) {
                let std = url.standardizedFileURL.path
                guard fm.fileExists(atPath: std) else { return }
                guard NativeFileSystemHelpers.isSafeToDelete(path: std, homePath: homePath) else { return }
                guard seenPaths.insert(std).inserted else { return }
                candidatePaths.append((url: url, kind: kind))
            }

            // 1. App bundle itself
            appendCandidate(url: URL(fileURLWithPath: app.path), kind: .appBundle)

            // 2. Standard leftover directories (always scanned)
            let userLeftoverDirs: [(rel: String, strictBundleOnly: Bool)] = [
                ("Library/Caches", false),
                ("Library/Logs", false),
                ("Library/Saved Application State", true),
                ("Library/HTTPStorages", true),
                ("Library/WebKit", true),
                ("Library/Cookies", true),
                ("Library/Application Support/CrashReporter", false),
                ("Library/LaunchAgents", true),
                ("Library/Application Scripts", true)
            ]

            for spec in userLeftoverDirs {
                if Task.isCancelled { break }
                let dir = homeDirectory.appendingPathComponent(spec.rel)
                guard let children = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: []) else {
                    continue
                }
                for child in children where matchesEntry(child.lastPathComponent, strictBundleOnly: spec.strictBundleOnly) {
                    appendCandidate(url: child, kind: .leftover)
                }
            }

            // 3. Personal data / preferences / containers (when includePersonalData is ON)
            if includePersonalData {
                let personalDirs: [(rel: String, strictBundleOnly: Bool)] = [
                    ("Library/Preferences", true),
                    ("Library/Preferences/ByHost", true),
                    ("Library/Application Support", false),
                    ("Library/Containers", true),
                    ("Library/Group Containers", true)
                ]
                for spec in personalDirs {
                    if Task.isCancelled { break }
                    let dir = homeDirectory.appendingPathComponent(spec.rel)
                    guard let children = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: []) else {
                        continue
                    }
                    for child in children where matchesEntry(child.lastPathComponent, strictBundleOnly: spec.strictBundleOnly) {
                        appendCandidate(url: child, kind: .personalData)
                    }
                }
            }

            // 4. System-wide files (/Library)
            let systemDirs: [(rel: String, strictBundleOnly: Bool)] = [
                ("Application Support", false),
                ("Caches", false),
                ("Preferences", true),
                ("LaunchAgents", true),
                ("LaunchDaemons", true),
                ("PrivilegedHelperTools", true)
            ]
            for spec in systemDirs {
                if Task.isCancelled { break }
                let dir = systemLibraryDirectory.appendingPathComponent(spec.rel)
                guard let children = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: []) else {
                    continue
                }
                for child in children where matchesEntry(child.lastPathComponent, strictBundleOnly: spec.strictBundleOnly) {
                    appendCandidate(url: child, kind: .system)
                }
            }

            // 5. System installer receipts (mark as .review so user can inspect without auto-deleting critical receipts)
            if hasValidBundleId,
               let receipts = try? fm.contentsOfDirectory(at: receiptsDirectory, includingPropertiesForKeys: nil, options: []) {
                let lowerId = bundleId.lowercased()
                for receipt in receipts {
                    let name = receipt.lastPathComponent.lowercased()
                    if name == "\(lowerId).bom" || name == "\(lowerId).plist" || name.hasPrefix("\(lowerId).") {
                        appendCandidate(url: receipt, kind: .review)
                    }
                }
            }

            // Compute sizes concurrently
            var sizedItems: [UninstallLeftoverItem] = Array(
                repeating: UninstallLeftoverItem(path: "", sizeDisplay: "--", sizeBytes: 0, kind: .leftover),
                count: candidatePaths.count
            )

            await withTaskGroup(of: (Int, UninstallLeftoverItem).self) { group in
                for (idx, candidate) in candidatePaths.enumerated() {
                    group.addTask {
                        let metrics = NativeFileSystemHelpers.directorySizeAndCount(at: candidate.url)
                        let display = metrics.bytes > 0 ? ByteFormatter.format(metrics.bytes) : "--"
                        let item = UninstallLeftoverItem(
                            path: candidate.url.standardizedFileURL.path,
                            sizeDisplay: display,
                            sizeBytes: metrics.bytes,
                            kind: candidate.kind
                        )
                        return (idx, item)
                    }
                }
                for await (idx, item) in group {
                    sizedItems[idx] = item
                }
            }

            // Keep appBundle first, then sorted by size descending
            let orderedItems = sizedItems.filter { !$0.path.isEmpty }.sorted { lhs, rhs in
                if lhs.kind == .appBundle && rhs.kind != .appBundle { return true }
                if rhs.kind == .appBundle && lhs.kind != .appBundle { return false }
                if lhs.kind == .review && rhs.kind != .review { return false }
                if rhs.kind == .review && lhs.kind != .review { return true }
                return lhs.sizeBytes > rhs.sizeBytes
            }

            var warnings: [String] = []
            if hasValidBundleId && !NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).isEmpty {
                warnings.append("应用正在运行，执行卸载时将先自动结束该应用进程。")
            }
            if orderedItems.contains(where: { $0.kind == .system }) {
                warnings.append("检测到系统级支持文件或守护进程，删除时可能会弹出 macOS 管理员授权窗口。")
            }

            let reclaimableBytes = orderedItems
                .filter { $0.kind != .review }
                .reduce(0) { $0 + $1.sizeBytes }
            let totalDisplay = reclaimableBytes > 0 ? ByteFormatter.format(reclaimableBytes) : "--"
            let rawLines = orderedItems.map { "[\($0.kind.rawValue)] \($0.path) · \($0.sizeDisplay)" }

            return UninstallPreview(
                appName: app.name,
                items: orderedItems,
                warnings: warnings,
                totalSizeDisplay: totalDisplay,
                totalBytes: reclaimableBytes,
                rawOutput: rawLines.joined(separator: "\n")
            )
        }.value
    }

    /// Executes native macOS uninstall: terminates running app, deletes/trashes items, and escalates root-owned items once if needed.
    public func uninstall(
        app: InstalledApp,
        items: [UninstallLeftoverItem],
        permanent: Bool,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        onLog: (@Sendable (String) -> Void)? = nil
    ) async -> UninstallExecutionResult {
        await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let homePath = homeDirectory.standardizedFileURL.path
            var logLines: [String] = []

            func emit(_ line: String) {
                logLines.append(line)
                onLog?(line + "\n")
            }

            // Terminate running instances before deleting bundle
            if !app.bundleId.isEmpty && app.bundleId != "unknown" {
                let running = await MainActor.run {
                    NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleId)
                }
                if !running.isEmpty {
                    emit("[进程] 正在退出运行中的 \(app.name)...")
                    _ = await MainActor.run {
                        for instance in running {
                            instance.terminate()
                        }
                    }
                    try? await Task.sleep(nanoseconds: 900_000_000)
                    let stillRunning = await MainActor.run {
                        NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleId)
                            .filter { !$0.isTerminated }
                    }
                    if !stillRunning.isEmpty {
                        _ = await MainActor.run {
                            for instance in stillRunning {
                                instance.forceTerminate()
                            }
                        }
                        try? await Task.sleep(nanoseconds: 400_000_000)
                    }
                }
            }

            var removedCount = 0
            var trashedCount = 0
            var skippedCount = 0
            var freedBytes: Int64 = 0
            var failedItems: [(path: String, reason: String)] = []
            var adminCandidates: [UninstallLeftoverItem] = []

            var targetItems = items
            if !targetItems.contains(where: { $0.path == app.path }) {
                targetItems.insert(
                    UninstallLeftoverItem(path: app.path, sizeDisplay: app.size, sizeBytes: app.sizeBytes, kind: .appBundle),
                    at: 0
                )
            }

            var seen = Set<String>()
            for item in targetItems {
                if Task.isCancelled { break }
                let normalized = URL(fileURLWithPath: item.path).standardizedFileURL.path
                guard seen.insert(normalized).inserted else { continue }

                if item.kind == .review {
                    skippedCount += 1
                    emit("[需核对跳过] \(normalized)")
                    continue
                }

                guard NativeFileSystemHelpers.isSafeToDelete(path: normalized, homePath: homePath) else {
                    skippedCount += 1
                    emit("[安全保护跳过] \(normalized)")
                    continue
                }

                guard fm.fileExists(atPath: normalized) else { continue }

                let itemURL = URL(fileURLWithPath: normalized)
                do {
                    if permanent {
                        try fm.removeItem(at: itemURL)
                        removedCount += 1
                        freedBytes += item.sizeBytes
                        emit("[彻底删除] \(normalized) (\(item.sizeDisplay))")
                    } else {
                        try fm.trashItem(at: itemURL, resultingItemURL: nil)
                        trashedCount += 1
                        freedBytes += item.sizeBytes
                        emit("[移至废纸篓] \(normalized) (\(item.sizeDisplay))")
                    }
                } catch {
                    if NativeFileSystemHelpers.isPermissionError(error) {
                        adminCandidates.append(item)
                    } else {
                        failedItems.append((normalized, error.localizedDescription))
                        emit("[失败] \(normalized): \(error.localizedDescription)")
                    }
                }
            }

            var usedAdmin = false
            if !adminCandidates.isEmpty && !Task.isCancelled {
                usedAdmin = true
                emit("[权限] 正在请求 macOS 管理员授权以清理 \(adminCandidates.count) 个受保护系统/应用路径...")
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
                    emit("[管理员已移除] \(norm) (\(ByteFormatter.format(bytes)))")
                }
                for failure in adminResult.failed {
                    failedItems.append(failure)
                    emit("[失败] \(failure.path): \(failure.reason)")
                }
            }

            emit("卸载完成：废纸篓 \(trashedCount) 项，直接删除 \(removedCount) 项，跳过 \(skippedCount) 项，失败 \(failedItems.count) 项，释放约 \(ByteFormatter.format(freedBytes))")

            return UninstallExecutionResult(
                appName: app.name,
                removedCount: removedCount,
                trashedCount: trashedCount,
                skippedCount: skippedCount,
                freedBytes: freedBytes,
                failedItems: failedItems,
                usedAdminAuth: usedAdmin,
                logOutput: logLines.joined(separator: "\n")
            )
        }.value
    }

    // MARK: - Helpers

    private func scanHomebrewCaskAppNames() -> Set<String> {
        let fm = FileManager.default
        let roots = [
            "/opt/homebrew/Caskroom",
            "/usr/local/Caskroom"
        ]
        var names = Set<String>()
        for root in roots {
            guard let casks = try? fm.contentsOfDirectory(atPath: root) else { continue }
            for cask in casks where !cask.hasPrefix(".") {
                names.insert(cask.lowercased())
                let caskPath = "\(root)/\(cask)"
                guard let versions = try? fm.contentsOfDirectory(atPath: caskPath) else { continue }
                for version in versions where !version.hasPrefix(".") {
                    let versionPath = "\(caskPath)/\(version)"
                    guard let entries = try? fm.contentsOfDirectory(atPath: versionPath) else { continue }
                    for entry in entries where entry.lowercased().hasSuffix(".app") {
                        names.insert(entry.lowercased())
                        names.insert(URL(fileURLWithPath: entry).deletingPathExtension().lastPathComponent.lowercased())
                    }
                }
            }
        }
        return names
    }
}
