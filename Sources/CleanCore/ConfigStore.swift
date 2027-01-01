import Darwin
import Foundation

public final class ConfigStore: @unchecked Sendable {
    public static let shared = ConfigStore()

    public let configDirectory: URL
    private let homeDirectory: URL
    private let fileManager: FileManager
    private let historyLock = NSLock()

    public init(
        configDirectory: URL? = nil,
        homeDirectory: URL? = nil,
        fileManager: FileManager = .default
    ) {
        self.fileManager = fileManager
        let resolvedHome = homeDirectory ?? fileManager.homeDirectoryForCurrentUser
        self.homeDirectory = resolvedHome
        if let configDirectory {
            self.configDirectory = configDirectory
        } else {
            let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? resolvedHome.appendingPathComponent("Library/Application Support", isDirectory: true)
            self.configDirectory = appSupport.appendingPathComponent("Clean", isDirectory: true)
        }
    }

    public var cleanWhitelistURL: URL {
        configDirectory.appendingPathComponent("whitelist.txt")
    }

    public var historyURL: URL {
        configDirectory.appendingPathComponent("history.json")
    }

    // MARK: - Legacy Mole Migration

    @discardableResult
    public func migrateLegacyMoleWhitelistIfNeeded(legacyURL: URL? = nil) -> Bool {
        guard !fileManager.fileExists(atPath: cleanWhitelistURL.path) else {
            return false
        }
        let sourceURL = legacyURL ?? homeDirectory
            .appendingPathComponent(".config/mole/whitelist")
        guard fileManager.fileExists(atPath: sourceURL.path) else {
            return false
        }
        let lines = readLines(from: sourceURL)
        guard !lines.isEmpty else { return false }
        do {
            try saveCleanWhitelist(lines)
            return true
        } catch {
            return false
        }
    }

    // MARK: - Clean Whitelist

    public func loadCleanWhitelist() -> [String] {
        readLines(from: cleanWhitelistURL)
    }

    public func saveCleanWhitelist(_ patterns: [String]) throws {
        let header = """
        # Clean Whitelist - Protected paths won't be deleted
        # Add one path or glob pattern per line to keep items safe.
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

    public func isWhitelisted(path: String, patterns: [String]? = nil) -> Bool {
        let activePatterns = patterns ?? loadCleanWhitelist()
        guard !activePatterns.isEmpty else { return false }

        let normalizedPath = URL(fileURLWithPath: path).standardizedFileURL.path
        let homePath = homeDirectory.standardizedFileURL.path

        for rawPattern in activePatterns {
            let expanded = expandPattern(rawPattern, homePath: homePath)
            guard !expanded.isEmpty else { continue }

            if expanded == normalizedPath {
                return true
            }

            if expanded.hasSuffix("/*") {
                let prefix = String(expanded.dropLast(2))
                if normalizedPath == prefix || normalizedPath.hasPrefix(prefix + "/") {
                    return true
                }
            }

            if fnmatch(expanded, normalizedPath, 0) == 0 {
                return true
            }
        }
        return false
    }

    // MARK: - Clean & Uninstall History

    public func loadHistory() -> [CleanHistoryRecord] {
        historyLock.lock()
        defer { historyLock.unlock() }
        guard let data = try? Data(contentsOf: historyURL) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([CleanHistoryRecord].self, from: data)) ?? []
    }

    public func appendHistory(_ record: CleanHistoryRecord) {
        historyLock.lock()
        defer { historyLock.unlock() }
        var records: [CleanHistoryRecord] = []
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: historyURL),
           let decoded = try? decoder.decode([CleanHistoryRecord].self, from: data) {
            records = decoded
        }
        records.insert(record, at: 0)
        if records.count > 100 {
            records = Array(records.prefix(100))
        }
        try? saveHistoryLocked(records)
    }

    public func totalFreedBytes() -> Int64 {
        loadHistory().reduce(0) { $0 + $1.freedBytes }
    }

    public func lastCleanedAt() -> Date? {
        loadHistory().first?.date
    }

    public func clearHistory() {
        historyLock.lock()
        defer { historyLock.unlock() }
        try? fileManager.removeItem(at: historyURL)
    }

    private func saveHistoryLocked(_ records: [CleanHistoryRecord]) throws {
        try fileManager.createDirectory(at: configDirectory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(records)
        try data.write(to: historyURL, options: .atomic)
    }

    // MARK: - Helpers

    private func expandPattern(_ rawPattern: String, homePath: String) -> String {
        var value = rawPattern.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("$HOME/") {
            value = homePath + String(value.dropFirst("$HOME".count))
        } else if value == "$HOME" {
            value = homePath
        } else if value.hasPrefix("~/") {
            value = homePath + String(value.dropFirst(1))
        } else if value == "~" {
            value = homePath
        }
        if value.hasSuffix("/") && value.count > 1 {
            value.removeLast()
        }
        return value
    }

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

    // MARK: - Built-in Preset Catalog

    public static let whitelistPresets: [WhitelistPreset] = [
        WhitelistPreset(name: "Apple 邮件缓存", pattern: "$HOME/Library/Caches/com.apple.mail/*", category: "系统"),
        WhitelistPreset(name: "Xcode DerivedData 编译缓存", pattern: "$HOME/Library/Developer/Xcode/DerivedData/*", category: "IDE"),
        WhitelistPreset(name: "Xcode 内部缓存", pattern: "$HOME/Library/Caches/com.apple.dt.Xcode/*", category: "IDE"),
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
