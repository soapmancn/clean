import AppKit
import Foundation

public enum NativeFileSystemHelpers {
    private static let sizeResourceKeys: [URLResourceKey] = [
        .isRegularFileKey,
        .isSymbolicLinkKey,
        .totalFileAllocatedSizeKey,
        .fileAllocatedSizeKey,
        .fileSizeKey
    ]

    /// Runs a detached operation while propagating outer Task cancellation into it.
    public static func runCancellableDetached<T: Sendable>(
        priority: TaskPriority = .userInitiated,
        operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        let inner = Task.detached(priority: priority) {
            try await operation()
        }
        return try await withTaskCancellationHandler {
            try await inner.value
        } onCancel: {
            inner.cancel()
        }
    }

    /// Non-throwing variant of `runCancellableDetached`.
    public static func runCancellableDetached<T: Sendable>(
        priority: TaskPriority = .userInitiated,
        operation: @escaping @Sendable () async -> T
    ) async -> T {
        let inner = Task.detached(priority: priority) {
            await operation()
        }
        return await withTaskCancellationHandler {
            await inner.value
        } onCancel: {
            inner.cancel()
        }
    }

    /// Safely checks whether Full Disk Access is granted without probing third-party Containers.
    public static func hasFullDiskAccess() -> Bool {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        let probePaths = [
            "/Library/Application Support/com.apple.TCC/TCC.db",
            "\(home)/Library/Safari/Bookmarks.plist"
        ]
        for path in probePaths where fm.fileExists(atPath: path) {
            if fm.isReadableFile(atPath: path) {
                return true
            }
        }
        return false
    }

    /// Computes total allocated disk bytes and file count for a file or directory.
    /// Does not skip package descendants so `.app` bundles are measured accurately.
    public static func directorySizeAndCount(at url: URL) -> (bytes: Int64, itemCount: Int) {
        let fm = FileManager.default
        if let linkCheck = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .fileSizeKey]) {
            if linkCheck.isSymbolicLink == true {
                return (0, 0)
            }
            if linkCheck.isRegularFile == true {
                let bytes = Int64(linkCheck.totalFileAllocatedSize ?? linkCheck.fileAllocatedSize ?? linkCheck.fileSize ?? 0)
                return (max(0, bytes), 1)
            }
        }

        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            return (0, 0)
        }
        if !isDirectory.boolValue {
            let attrs = try? fm.attributesOfItem(atPath: url.path)
            let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
            return (max(0, size), 1)
        }

        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: sizeResourceKeys,
            options: [],
            errorHandler: { _, _ in true }
        ) else {
            return (0, 0)
        }

        var totalBytes: Int64 = 0
        var count = 0
        var step = 0

        for case let childURL as URL in enumerator {
            step += 1
            if step & 0xFF == 0 && Task.isCancelled {
                break
            }
            guard let values = try? childURL.resourceValues(forKeys: Set(sizeResourceKeys)) else {
                continue
            }
            if values.isSymbolicLink == true {
                enumerator.skipDescendants()
                continue
            }
            if values.isRegularFile == true {
                let size = Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? values.fileSize ?? 0)
                totalBytes += max(0, size)
                count += 1
            }
        }

        return (totalBytes, max(count, 1))
    }

    /// Guards against accidentally deleting root/system/home/critical user roots.
    public static func isSafeToDelete(
        path: String,
        homePath: String = FileManager.default.homeDirectoryForCurrentUser.path
    ) -> Bool {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.hasPrefix("/") else { return false }

        let normalized = URL(fileURLWithPath: trimmed).standardizedFileURL.path
        let normalizedHome = URL(fileURLWithPath: homePath).standardizedFileURL.path

        let forbiddenExact: Set<String> = [
            "/",
            "/System",
            "/usr",
            "/bin",
            "/sbin",
            "/etc",
            "/var",
            "/private",
            "/private/var",
            "/Library",
            "/Library/Caches",
            "/Library/Logs",
            "/Library/Preferences",
            "/Library/Application Support",
            "/Library/LaunchAgents",
            "/Library/LaunchDaemons",
            "/Applications",
            "/Users",
            "/Volumes",
            normalizedHome,
            "\(normalizedHome)/Library",
            "\(normalizedHome)/Library/Caches",
            "\(normalizedHome)/Library/Logs",
            "\(normalizedHome)/Library/Preferences",
            "\(normalizedHome)/Library/Application Support",
            "\(normalizedHome)/Library/Containers",
            "\(normalizedHome)/Library/Group Containers",
            "\(normalizedHome)/Desktop",
            "\(normalizedHome)/Documents",
            "\(normalizedHome)/Downloads",
            "\(normalizedHome)/.Trash"
        ]

        if forbiddenExact.contains(normalized) {
            return false
        }

        let forbiddenPrefixes = [
            "/System/",
            "/usr/",
            "/bin/",
            "/sbin/",
            "/System/Volumes/"
        ]
        for prefix in forbiddenPrefixes where normalized.hasPrefix(prefix) {
            return false
        }

        return true
    }

    public static func isPermissionError(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain &&
            (nsError.code == NSFileWriteNoPermissionError || nsError.code == NSFileReadNoPermissionError) {
            return true
        }
        if nsError.domain == NSPOSIXErrorDomain &&
            (nsError.code == Int(EACCES) || nsError.code == Int(EPERM)) {
            return true
        }
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? Error {
            return isPermissionError(underlying)
        }
        return false
    }

    /// Removes root/admin-owned paths via a single native macOS administrator privilege prompt.
    /// `NSAppleScript` is executed on the MainActor as required by AppKit.
    public static func elevatedRemove(
        paths: [String],
        homePath: String = FileManager.default.homeDirectoryForCurrentUser.path
    ) async -> (succeeded: [String], failed: [(path: String, reason: String)]) {
        let safePaths = paths.filter { isSafeToDelete(path: $0, homePath: homePath) }
        let rejected = paths.filter { !isSafeToDelete(path: $0, homePath: homePath) }
            .map { ($0, L10n.t("受系统安全规则保护，已阻止删除")) }

        guard !safePaths.isEmpty else {
            return ([], rejected)
        }

        let quotedArgs = safePaths.map { shellSingleQuote($0) }.joined(separator: " ")
        let shellCommand = "/bin/rm -rf -- \(quotedArgs)"
        let appleScriptSource = """
        do shell script "\(escapeForAppleScriptString(shellCommand))" with administrator privileges
        """

        let errorMessage: String? = await MainActor.run {
            var errorDict: NSDictionary?
            let script = NSAppleScript(source: appleScriptSource)
            _ = script?.executeAndReturnError(&errorDict)
            return errorDict?[NSAppleScript.errorMessage] as? String
        }

        let fm = FileManager.default
        var succeeded: [String] = []
        var failed = rejected

        let errMsg = errorMessage ?? L10n.t("管理员权限验证已取消或失败")
        for path in safePaths {
            if !fm.fileExists(atPath: path) {
                succeeded.append(path)
            } else {
                failed.append((path, errMsg))
            }
        }
        return (succeeded, failed)
    }

    private static func shellSingleQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func escapeForAppleScriptString(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }
}
