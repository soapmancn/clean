import Foundation

public final class ConfigStore: @unchecked Sendable {
    public static let shared = ConfigStore()

    private let configDirectory: URL
    private let fileManager: FileManager

    public init(configDirectory: URL? = nil, fileManager: FileManager = .default) {
        self.fileManager = fileManager
        if let configDirectory {
            self.configDirectory = configDirectory
        } else {
            self.configDirectory = fileManager.homeDirectoryForCurrentUser
                .appendingPathComponent(".config", isDirectory: true)
                .appendingPathComponent("mole", isDirectory: true)
        }
    }

    public var cleanWhitelistURL: URL {
        configDirectory.appendingPathComponent("whitelist")
    }

    public var optimizeWhitelistURL: URL {
        configDirectory.appendingPathComponent("whitelist_optimize")
    }

    public var purgePathsURL: URL {
        configDirectory.appendingPathComponent("purge_paths")
    }

    public var cleanPreviewFileURL: URL {
        configDirectory.appendingPathComponent("clean-list.txt")
    }

    // MARK: - Clean Whitelist

    public func loadCleanWhitelist() -> [String] {
        readLines(from: cleanWhitelistURL)
    }

    public func saveCleanWhitelist(_ patterns: [String]) throws {
        let header = """
        # Mole Whitelist - Protected paths won't be deleted
        # Saved selections replace optional defaults; built-in safety protections still apply.
        # Add one pattern per line to keep items safe.
        """
        try writeLines(patterns, to: cleanWhitelistURL, header: header)
    }

    public func addCleanWhitelistPattern(_ pattern: String) throws {
        let trimmed = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var current = loadCleanWhitelist()
        if !current.contains(trimmed) {
            current.append(trimmed)
            try saveCleanWhitelist(current)
        }
    }

    public func removeCleanWhitelistPattern(_ pattern: String) throws {
        var current = loadCleanWhitelist()
        current.removeAll { $0 == pattern }
        try saveCleanWhitelist(current)
    }

    // MARK: - Optimize Whitelist

    public func loadOptimizeWhitelist() -> Set<String> {
        Set(readLines(from: optimizeWhitelistURL))
    }

    public func saveOptimizeWhitelist(_ disabledTaskIDs: Set<String>) throws {
        let header = "# Mole Optimization Whitelist - These checks will be skipped during optimization"
        try writeLines(disabledTaskIDs.sorted(), to: optimizeWhitelistURL, header: header)
    }

    // MARK: - Purge Paths

    public func loadPurgePaths() -> [String] {
        readLines(from: purgePathsURL)
    }

    public func savePurgePaths(_ paths: [String]) throws {
        let header = "# Mole Purge Paths - Directories scanned for heavy project artifacts (one per line)"
        try writeLines(paths, to: purgePathsURL, header: header)
    }

    // MARK: - Helpers

    private func readLines(from url: URL) -> [String] {
        guard let content = try? String(contentsOf: url, encoding: .utf8) else {
            return []
        }
        return content
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
    }

    private func writeLines(_ lines: [String], to url: URL, header: String) throws {
        try fileManager.createDirectory(at: configDirectory, withIntermediateDirectories: true)
        var seen = Set<String>()
        let unique = lines
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }

        var body = header + "\n"
        if !unique.isEmpty {
            body += "\n" + unique.joined(separator: "\n") + "\n"
        }
        try body.write(to: url, atomically: true, encoding: .utf8)
    }

    // MARK: - Built-in Preset Catalog (from Mole whitelist.sh)

    public static let whitelistPresets: [WhitelistPreset] = [
        WhitelistPreset(name: "Apple 邮件缓存", pattern: "$HOME/Library/Caches/com.apple.mail/*", category: "系统"),
        WhitelistPreset(name: "Xcode DerivedData 编译缓存", pattern: "$HOME/Library/Developer/Xcode/DerivedData/*", category: "IDE"),
        WhitelistPreset(name: "Xcode 内部缓存", pattern: "$HOME/Library/Caches/com.apple.dt.Xcode/*", category: "IDE"),
        WhitelistPreset(name: "JetBrains 系列 IDE 数据", pattern: "$HOME/Library/Application Support/JetBrains/*", category: "IDE"),
        WhitelistPreset(name: "JetBrains 系列 IDE 缓存", pattern: "$HOME/Library/Caches/JetBrains/*", category: "IDE"),
        WhitelistPreset(name: "VS Code 运行时缓存", pattern: "$HOME/Library/Application Support/Code/Cache/*", category: "IDE"),
        WhitelistPreset(name: "Cursor 编辑器缓存", pattern: "$HOME/Library/Caches/com.todesktop.230313mzl4w4u92/*", category: "IDE"),
        WhitelistPreset(name: "Gradle 构建缓存", pattern: "$HOME/.gradle/caches/*", category: "IDE"),
        WhitelistPreset(name: "Homebrew 下载包缓存", pattern: "$HOME/Library/Caches/Homebrew/*", category: "包管理"),
        WhitelistPreset(name: "npm 依赖包缓存", pattern: "$HOME/.npm/_cacache/*", category: "包管理"),
        WhitelistPreset(name: "pnpm 包存储", pattern: "$HOME/Library/pnpm/store/*", category: "包管理"),
        WhitelistPreset(name: "pip Python 包缓存", pattern: "$HOME/Library/Caches/pip/*", category: "包管理"),
        WhitelistPreset(name: "uv Python 包缓存", pattern: "$HOME/.cache/uv/*", category: "包管理"),
        WhitelistPreset(name: "Rust Cargo 注册表缓存", pattern: "$HOME/.cargo/registry/cache/*", category: "编译器"),
        WhitelistPreset(name: "Swift Package Manager 缓存", pattern: "$HOME/.cache/swift-package-manager/*", category: "编译器"),
        WhitelistPreset(name: "CocoaPods 依赖缓存", pattern: "$HOME/Library/Caches/CocoaPods/*", category: "包管理"),
        WhitelistPreset(name: "Safari 浏览器缓存", pattern: "$HOME/Library/Caches/com.apple.Safari/*", category: "浏览器"),
        WhitelistPreset(name: "Chrome 浏览器缓存", pattern: "$HOME/Library/Caches/Google/Chrome/*", category: "浏览器"),
        WhitelistPreset(name: "Firefox 浏览器缓存", pattern: "$HOME/Library/Caches/Firefox/*", category: "浏览器"),
        WhitelistPreset(name: "Docker BuildX 构建缓存", pattern: "$HOME/.docker/buildx/cache/*", category: "容器"),
        WhitelistPreset(name: "LM Studio 应用缓存", pattern: "$HOME/Library/Caches/com.lmstudio.lmstudio/*", category: "AI/模型"),
        WhitelistPreset(name: "Playwright 浏览器二进制缓存", pattern: "$HOME/Library/Caches/ms-playwright*", category: "AI/模型")
    ]
}
