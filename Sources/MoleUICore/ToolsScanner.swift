import Foundation

public enum ToolsScanner {
    /// Matches Mole's `installer.sh` search locations.
    public static func defaultInstallerLocations(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] {
        [
            home.appendingPathComponent("Downloads"),
            home.appendingPathComponent("Desktop"),
            home.appendingPathComponent("Documents"),
            home.appendingPathComponent("Public"),
            home.appendingPathComponent("Library/Downloads"),
            URL(fileURLWithPath: "/Users/Shared"),
            URL(fileURLWithPath: "/Users/Shared/Downloads"),
            home.appendingPathComponent("Library/Caches/Homebrew"),
            home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs/Downloads"),
            home.appendingPathComponent("Library/Containers/com.apple.mail/Data/Library/Mail Downloads"),
            home.appendingPathComponent("Library/Application Support/Telegram Desktop"),
            home.appendingPathComponent("Downloads/Telegram Desktop")
        ]
    }

    public static func defaultPurgeRoots(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [String] {
        let configured = ConfigStore.shared.loadPurgePaths()
        if !configured.isEmpty {
            return configured.map { expandHome($0, home: home) }
        }
        let defaults = ["Developer", "Projects", "Code", "Workspace", "GitHub", "Documents"]
        return defaults
            .map { home.appendingPathComponent($0).path }
            .filter { FileManager.default.fileExists(atPath: $0) }
    }

    private static func expandHome(_ path: String, home: URL) -> String {
        if path == "~" { return home.path }
        if path.hasPrefix("~/") {
            return home.appendingPathComponent(String(path.dropFirst(2))).path
        }
        return path
    }

    public static func scanInstallers(locations: [URL]? = nil) -> [InstallerCandidate] {
        let fm = FileManager.default
        let targets = locations ?? defaultInstallerLocations()
        let allowedExts = Set(["dmg", "pkg", "mpkg", "iso", "xip"])
        var seenPaths = Set<String>()
        var results: [InstallerCandidate] = []

        for dir in targets {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue else { continue }
            scanInstallerDir(dir, depth: 0, maxDepth: 2, allowedExts: allowedExts, fm: fm, seen: &seenPaths, results: &results)
        }
        return results.sorted { $0.sizeBytes > $1.sizeBytes }
    }

    private static func scanInstallerDir(
        _ dir: URL,
        depth: Int,
        maxDepth: Int,
        allowedExts: Set<String>,
        fm: FileManager,
        seen: inout Set<String>,
        results: inout [InstallerCandidate]
    ) {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        guard let children = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else {
            return
        }

        for url in children {
            guard let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.isSymbolicLink != true else { continue }

            if values.isDirectory == true {
                if depth + 1 < maxDepth && !url.pathExtension.lowercased().hasSuffix("app") {
                    scanInstallerDir(url, depth: depth + 1, maxDepth: maxDepth, allowedExts: allowedExts, fm: fm, seen: &seen, results: &results)
                }
                continue
            }

            let ext = url.pathExtension.lowercased()
            guard allowedExts.contains(ext) else { continue }
            guard seen.insert(url.path).inserted else { continue }

            let size = Int64(values.fileSize ?? 0)
            let modified = values.contentModificationDate ?? Date()
            results.append(InstallerCandidate(
                fileName: url.lastPathComponent,
                path: url.path,
                fileExtension: ext.uppercased(),
                sizeBytes: size,
                modifiedAt: modified
            ))
        }
    }

    public static func scanPurgeProjects(roots: [String]) -> [PurgeCandidate] {
        let fm = FileManager.default
        let artifactNames: Set<String> = [
            "node_modules", ".build", "target", "venv", ".venv",
            "__pycache__", "dist", ".next", ".nuxt", "Pods",
            ".gradle", "DerivedData"
        ]
        var seen = Set<String>()
        var results: [PurgeCandidate] = []

        for rootPath in roots {
            let rootURL = URL(fileURLWithPath: rootPath)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: rootURL.path, isDirectory: &isDir), isDir.boolValue else { continue }
            scanProjectDir(rootURL, depth: 0, maxDepth: 4, artifactNames: artifactNames, fm: fm, seen: &seen, results: &results)
        }

        return results.sorted { $0.sizeBytes > $1.sizeBytes }
    }

    private static func scanProjectDir(
        _ dir: URL,
        depth: Int,
        maxDepth: Int,
        artifactNames: Set<String>,
        fm: FileManager,
        seen: inout Set<String>,
        results: inout [PurgeCandidate]
    ) {
        guard depth < maxDepth else { return }
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey]
        guard let children = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys, options: []) else {
            return
        }

        for url in children {
            let name = url.lastPathComponent
            if name == ".git" || name == "Library" || name == ".Trash" { continue }
            guard let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.isSymbolicLink != true,
                  values.isDirectory == true else { continue }

            if artifactNames.contains(name) {
                guard seen.insert(url.path).inserted else { continue }
                let size = directorySizeBytes(url: url, fm: fm)
                if size > 1024 * 1024 { // > 1 MB
                    results.append(PurgeCandidate(
                        projectName: dir.lastPathComponent,
                        artifactName: name,
                        path: url.path,
                        sizeBytes: size,
                        modifiedAt: values.contentModificationDate ?? Date()
                    ))
                }
                continue
            }

            if !name.hasPrefix(".") {
                scanProjectDir(url, depth: depth + 1, maxDepth: maxDepth, artifactNames: artifactNames, fm: fm, seen: &seen, results: &results)
            }
        }
    }

    public static func directorySizeBytes(url: URL, fm: FileManager = .default) -> Int64 {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileSizeKey]
        guard let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: Array(keys), options: [.skipsPackageDescendants]) else {
            return 0
        }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            if let values = try? fileURL.resourceValues(forKeys: keys), values.isRegularFile == true {
                total += Int64(values.totalFileAllocatedSize ?? values.fileSize ?? 0)
            }
        }
        return total
    }

    public static func trashItems(at paths: [String]) -> (trashed: Int, freedBytes: Int64, errors: [String]) {
        let fm = FileManager.default
        var trashed = 0
        var freed: Int64 = 0
        var errors: [String] = []

        for path in paths {
            let url = URL(fileURLWithPath: path)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: path, isDirectory: &isDir) else { continue }
            let size: Int64
            if isDir.boolValue {
                size = directorySizeBytes(url: url, fm: fm)
            } else {
                let attrs = try? fm.attributesOfItem(atPath: path)
                size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
            }
            do {
                try fm.trashItem(at: url, resultingItemURL: nil)
                trashed += 1
                freed += size
            } catch {
                errors.append("\(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        return (trashed, freed, errors)
    }
}
