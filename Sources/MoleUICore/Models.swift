import Foundation

// MARK: - Navigation & Theme

public enum NavigationTab: String, CaseIterable, Identifiable, Sendable {
    case clean
    case uninstall
    case optimize
    case analyze
    case status
    case tools
    case history

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .clean: return "深度清理"
        case .uninstall: return "应用卸载"
        case .optimize: return "系统优化"
        case .analyze: return "空间分析"
        case .status: return "系统状态"
        case .tools: return "进阶工具"
        case .history: return "清理记录"
        }
    }

    public var subtitle: String {
        switch self {
        case .clean: return "深度清理缓存与残留垃圾"
        case .uninstall: return "彻底卸载应用与相关残留"
        case .optimize: return "系统维护与性能调优"
        case .analyze: return "交互式磁盘空间占用分析"
        case .status: return "实时硬件与系统遥测监控"
        case .tools: return "构建清理、安装包清理与应用瘦身"
        case .history: return "操作日志与删除审计记录"
        }
    }

    public var systemImage: String {
        switch self {
        case .clean: return "sparkles"
        case .uninstall: return "shippingbox.and.arrow.backward"
        case .optimize: return "bolt.shield"
        case .analyze: return "chart.pie"
        case .status: return "waveform.path.ecg"
        case .tools: return "wrench.and.screwdriver"
        case .history: return "clock.arrow.circlepath"
        }
    }

    public var section: SidebarSection {
        switch self {
        case .clean, .uninstall, .optimize, .analyze, .status:
            return .core
        case .tools, .history:
            return .powerTools
        }
    }
}

public enum SidebarSection: String, CaseIterable, Sendable {
    case core = "核心功能"
    case powerTools = "进阶工具"
}

public enum AppColorTheme: String, CaseIterable, Identifiable, Sendable {
    case dark
    case system
    case light

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .dark: return "深色玻璃"
        case .system: return "跟随系统"
        case .light: return "浅色玻璃"
        }
    }
}

// MARK: - Clean Models

public enum SafetyLevel: String, Sendable, Hashable {
    case safe
    case review
    case devCache

    public var label: String {
        switch self {
        case .safe: return "安全"
        case .review: return "建议核对"
        case .devCache: return "开发缓存"
        }
    }
}

public struct CleanItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let section: String
    public let path: String
    public let displayName: String
    public let sizeBytes: Int64
    public let sizeDisplay: String
    public let itemCount: Int
    public let note: String?
    public let safetyLevel: SafetyLevel
    public let isCountedUnderAncestor: Bool

    public init(
        id: String = UUID().uuidString,
        section: String,
        path: String,
        displayName: String,
        sizeBytes: Int64,
        sizeDisplay: String,
        itemCount: Int = 1,
        note: String? = nil,
        safetyLevel: SafetyLevel = .safe,
        isCountedUnderAncestor: Bool = false
    ) {
        self.id = id
        self.section = section
        self.path = path
        self.displayName = displayName
        self.sizeBytes = sizeBytes
        self.sizeDisplay = sizeDisplay
        self.itemCount = itemCount
        self.note = note
        self.safetyLevel = safetyLevel
        self.isCountedUnderAncestor = isCountedUnderAncestor
    }
}

public struct CleanCategory: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let items: [CleanItem]
    public let totalBytes: Int64
    public let safetyLevel: SafetyLevel

    public init(name: String, items: [CleanItem], safetyLevel: SafetyLevel) {
        self.id = name
        self.name = name
        self.items = items
        self.totalBytes = items
            .filter { !$0.isCountedUnderAncestor }
            .reduce(0) { $0 + $1.sizeBytes }
        self.safetyLevel = safetyLevel
    }
}

public struct CleanPreviewResult: Sendable {
    public let categories: [CleanCategory]
    public let totalBytes: Int64
    public let totalItems: Int
    public let rawOutput: String
    public let previewFilePath: String?

    public init(
        categories: [CleanCategory],
        totalBytes: Int64,
        totalItems: Int,
        rawOutput: String,
        previewFilePath: String?
    ) {
        self.categories = categories
        self.totalBytes = totalBytes
        self.totalItems = totalItems
        self.rawOutput = rawOutput
        self.previewFilePath = previewFilePath
    }
}

// MARK: - Uninstall Models

public struct InstalledApp: Identifiable, Codable, Hashable, Sendable {
    public let name: String
    public let bundleId: String
    public let source: String
    public let uninstallName: String
    public let path: String
    public let size: String

    public var id: String { "\(path)::\(uninstallName)" }

    public var sizeBytes: Int64 {
        ByteSizeParser.parseToBytes(size)
    }

    public var isHomebrew: Bool {
        source.localizedCaseInsensitiveContains("homebrew") || source.localizedCaseInsensitiveContains("brew")
    }

    enum CodingKeys: String, CodingKey {
        case name
        case bundleId = "bundle_id"
        case source
        case uninstallName = "uninstall_name"
        case path
        case size
    }

    public init(
        name: String,
        bundleId: String,
        source: String,
        uninstallName: String,
        path: String,
        size: String
    ) {
        self.name = name
        self.bundleId = bundleId
        self.source = source
        self.uninstallName = uninstallName
        self.path = path
        self.size = size
    }
}

public struct UninstallLeftoverItem: Identifiable, Hashable, Sendable {
    public enum Kind: String, Sendable {
        case appBundle = "应用本体"
        case leftover = "残留文件"
        case system = "系统文件"
        case review = "需核对"
        case personalData = "个人数据"
    }

    public let id: String
    public let path: String
    public let sizeDisplay: String
    public let sizeBytes: Int64
    public let kind: Kind

    public init(path: String, sizeDisplay: String, sizeBytes: Int64, kind: Kind) {
        self.id = "\(kind.rawValue)::\(path)"
        self.path = path
        self.sizeDisplay = sizeDisplay
        self.sizeBytes = sizeBytes
        self.kind = kind
    }
}

public struct UninstallPreview: Sendable {
    public let appName: String
    public let items: [UninstallLeftoverItem]
    public let warnings: [String]
    public let totalSizeDisplay: String
    public let totalBytes: Int64
    public let rawOutput: String

    public init(
        appName: String,
        items: [UninstallLeftoverItem],
        warnings: [String],
        totalSizeDisplay: String,
        totalBytes: Int64,
        rawOutput: String
    ) {
        self.appName = appName
        self.items = items
        self.warnings = warnings
        self.totalSizeDisplay = totalSizeDisplay
        self.totalBytes = totalBytes
        self.rawOutput = rawOutput
    }
}

// MARK: - Optimize Models

public enum OptimizeTaskCategory: String, CaseIterable, Sendable {
    case all = "全部"
    case caches = "缓存与聚焦"
    case network = "网络"
    case system = "系统与磁盘"
    case privacy = "隐私与启动"
}

public enum OptimizeOutcome: String, Sendable {
    case idle
    case running
    case applied
    case unchanged
    case skipped
    case unavailable
    case attention
    case failed

    public var label: String {
        switch self {
        case .idle: return "就绪"
        case .running: return "运行中"
        case .applied: return "已优化"
        case .unchanged: return "无需变更"
        case .skipped: return "已跳过"
        case .unavailable: return "不可用"
        case .attention: return "需关注"
        case .failed: return "失败"
        }
    }
}

public struct OptimizeTask: Identifiable, Hashable, Sendable {
    public let id: String // actionID e.g. "cache_refresh"
    public let cliHealthName: String
    public let title: String
    public let whitelistName: String
    public let description: String
    public let category: OptimizeTaskCategory
    public let requiresSudo: Bool
    public let systemImage: String
    public var isEnabled: Bool
    public var status: OptimizeOutcome
    public var detail: String?

    public init(
        id: String,
        cliHealthName: String,
        title: String,
        whitelistName: String,
        description: String,
        category: OptimizeTaskCategory,
        requiresSudo: Bool,
        systemImage: String,
        isEnabled: Bool = true,
        status: OptimizeOutcome = .idle,
        detail: String? = nil
    ) {
        self.id = id
        self.cliHealthName = cliHealthName
        self.title = title
        self.whitelistName = whitelistName
        self.description = description
        self.category = category
        self.requiresSudo = requiresSudo
        self.systemImage = systemImage
        self.isEnabled = isEnabled
        self.status = status
        self.detail = detail
    }

    public static let defaultCatalog: [OptimizeTask] = [
        OptimizeTask(id: "cache_refresh", cliHealthName: "Finder Cache Refresh", title: "访达缓存刷新", whitelistName: "Finder Cache Refresh", description: "刷新快速查看缩略图与系统图标服务缓存", category: .caches, requiresSudo: true, systemImage: "photo.on.rectangle.angled"),
        OptimizeTask(id: "saved_state_cleanup", cliHealthName: "App State Cleanup", title: "应用状态清理", whitelistName: "App State Cleanup", description: "移除超过 30 天的旧应用窗口保存状态", category: .caches, requiresSudo: false, systemImage: "macwindow.on.rectangle"),
        OptimizeTask(id: "fix_broken_configs", cliHealthName: "Broken Config Repair", title: "损坏配置修复", whitelistName: "Broken Config Repair", description: "检测并修复损坏的偏好设置（plist）文件", category: .system, requiresSudo: false, systemImage: "wrench.adjustable"),
        OptimizeTask(id: "network_optimization", cliHealthName: "Network Cache Refresh", title: "网络 DNS 缓存刷新", whitelistName: "Network Cache Refresh", description: "刷新 macOS DNS 解析缓存", category: .network, requiresSudo: true, systemImage: "network"),
        OptimizeTask(id: "sqlite_vacuum", cliHealthName: "Database Optimization", title: "数据库压缩优化", whitelistName: "Database Optimization", description: "压缩邮件、Safari 与信息等 SQLite 数据库（运行中自动跳过）", category: .caches, requiresSudo: false, systemImage: "cylinder.split.1x2"),
        OptimizeTask(id: "prevent_network_dsstore", cliHealthName: "Prevent Finder .DS_Store", title: "禁止外接/网络卷 .DS_Store", whitelistName: "Prevent Finder .DS_Store", description: "停止在 SMB/AFP/NFS 与 USB 存储设备上生成 .DS_Store", category: .system, requiresSudo: false, systemImage: "externaldrive.badge.minus"),
        OptimizeTask(id: "legacy_overrides_audit", cliHealthName: "Legacy Overrides", title: "历史覆盖项审计", whitelistName: "Legacy Overrides", description: "清除旧调优工具遗留的 App Nap 与镜像校验覆盖设置", category: .system, requiresSudo: false, systemImage: "slider.horizontal.below.square.filled.and.square"),
        OptimizeTask(id: "network_stack_optimize", cliHealthName: "Network Stack Refresh", title: "网络协议栈重置", whitelistName: "Network Stack Refresh", description: "刷新路由表与 ARP 缓存以排查网络异常", category: .network, requiresSudo: true, systemImage: "wifi.router"),
        OptimizeTask(id: "disk_permissions_repair", cliHealthName: "Permission Repair", title: "用户目录权限修复", whitelistName: "Permission Repair", description: "修复当前用户目录及偏好设置权限异常", category: .system, requiresSudo: false, systemImage: "lock.shield"),
        OptimizeTask(id: "spotlight_index_optimize", cliHealthName: "Spotlight Optimization", title: "聚焦搜索索引优化", whitelistName: "Spotlight Optimization", description: "智能检测聚焦搜索响应速度并在必要时重建索引", category: .caches, requiresSudo: true, systemImage: "magnifyingglass"),
        OptimizeTask(id: "spotlight_orphan_rules_cleanup", cliHealthName: "Spotlight Orphan Rules", title: "清理失效聚焦规则", whitelistName: "Spotlight Orphan Rules", description: "移除已卸载应用残留的 Spotlight 搜索规则条目", category: .caches, requiresSudo: false, systemImage: "sparkle.magnifyingglass"),
        OptimizeTask(id: "periodic_maintenance", cliHealthName: "Periodic Maintenance", title: "系统周期维护脚本", whitelistName: "Periodic Maintenance", description: "在过期时执行 macOS 每日/每周/每月系统维护脚本", category: .system, requiresSudo: true, systemImage: "calendar.badge.clock"),
        OptimizeTask(id: "shared_file_list_repair", cliHealthName: "Shared File Lists", title: "共享文件列表修复", whitelistName: "Shared File Lists", description: "修复损坏的访达个人收藏与最近使用文稿记录", category: .system, requiresSudo: false, systemImage: "sidebar.left"),
        OptimizeTask(id: "disk_verify", cliHealthName: "Disk Health", title: "磁盘健康检查", whitelistName: "Disk Health", description: "校验文件系统与磁盘结构完整性", category: .system, requiresSudo: false, systemImage: "internaldrive"),
        OptimizeTask(id: "login_items_audit", cliHealthName: "Login Items", title: "登录项审计", whitelistName: "Login Items Audit", description: "检查开机登录项中的失效或损坏条目", category: .privacy, requiresSudo: false, systemImage: "person.badge.key"),
        OptimizeTask(id: "quarantine_cleanup", cliHealthName: "Quarantine Database Cleanup", title: "下载隔离记录清理", whitelistName: "Quarantine Database Cleanup", description: "清理 Gatekeeper 记录的历史文件下载来源数据库", category: .privacy, requiresSudo: false, systemImage: "checkmark.shield"),
        OptimizeTask(id: "launch_agents_cleanup", cliHealthName: "Launch Agents Cleanup", title: "启动代理残留检查", whitelistName: "Launch Agents Cleanup", description: "排查指向已不存在可执行文件的 LaunchAgents", category: .privacy, requiresSudo: false, systemImage: "gearshape.2"),
        OptimizeTask(id: "notification_cleanup", cliHealthName: "Notifications", title: "历史通知清理", whitelistName: "Notifications", description: "清理旧的已送达通知以减少通知中心数据库膨胀", category: .privacy, requiresSudo: false, systemImage: "bell.slash"),
        OptimizeTask(id: "coreduet_cleanup", cliHealthName: "Usage Data", title: "使用行为数据清理", whitelistName: "Usage Data", description: "清理陈旧的系统使用追踪统计数据", category: .privacy, requiresSudo: false, systemImage: "hand.raised.shield")
    ]
}

// MARK: - Analyze Models

public struct AnalyzeResponse: Codable, Sendable {
    public let scanStatus: String
    public let path: String
    public let overview: Bool?
    public let entries: [AnalyzeEntry]

    enum CodingKeys: String, CodingKey {
        case scanStatus = "scan_status"
        case path
        case overview
        case entries
    }
}

public struct AnalyzeEntry: Identifiable, Codable, Hashable, Sendable {
    public let scanStatus: String?
    public let name: String
    public let path: String
    public let size: Int64
    public let isDir: Bool
    public let lastAccess: String?

    public var id: String { path }

    enum CodingKeys: String, CodingKey {
        case scanStatus = "scan_status"
        case name
        case path
        case size
        case isDir = "is_dir"
        case lastAccess = "last_access"
    }

    public init(scanStatus: String? = "complete", name: String, path: String, size: Int64, isDir: Bool, lastAccess: String? = nil) {
        self.scanStatus = scanStatus
        self.name = name
        self.path = path
        self.size = size
        self.isDir = isDir
        self.lastAccess = lastAccess
    }
}

// MARK: - History Models

public struct HistoryLogs: Codable, Sendable {
    public let operations: String
    public let deletions: String
}

public struct HistoryActions: Codable, Hashable, Sendable {
    public let removed: Int
    public let trashed: Int
    public let skipped: Int
    public let failed: Int
    public let rebuilt: Int
    public let other: Int
}

public struct HistorySession: Identifiable, Codable, Hashable, Sendable {
    public let command: String
    public let runId: String
    public let attribution: String
    public let startedAt: String
    public let endedAt: String
    public let items: Int
    public let size: String
    public let operationCount: Int
    public let failedTasks: Int
    public let actions: HistoryActions

    public var id: String {
        "\(startedAt)-\(command)-\(runId)-\(operationCount)"
    }

    public var sizeBytes: Int64 {
        ByteSizeParser.parseToBytes(size)
    }

    enum CodingKeys: String, CodingKey {
        case command
        case runId = "run_id"
        case attribution
        case startedAt = "started_at"
        case endedAt = "ended_at"
        case items
        case size
        case operationCount = "operation_count"
        case failedTasks = "failed_tasks"
        case actions
    }
}

public struct HistoryDeletion: Identifiable, Codable, Hashable, Sendable {
    public let timestamp: String
    public let mode: String
    public let status: String
    public let sizeKb: Int64
    public let path: String

    public var id: String { "\(timestamp)-\(path)-\(sizeKb)" }

    public var sizeBytes: Int64 { sizeKb * 1024 }

    enum CodingKeys: String, CodingKey {
        case timestamp
        case mode
        case status
        case sizeKb = "size_kb"
        case path
    }
}

public struct HistoryResponse: Codable, Sendable {
    public let logs: HistoryLogs
    public let limit: Int
    public let sessions: [HistorySession]
    public let deletions: [HistoryDeletion]
}

// MARK: - System Metrics Models

public struct ProcessMetric: Identifiable, Hashable, Sendable {
    public let pid: Int32
    public let name: String
    public let cpuPercent: Double
    public let memoryPercent: Double
    public let residentBytes: Int64

    public var id: Int32 { pid }
}

public struct SystemMetricsSnapshot: Sendable {
    public let timestamp: Date
    public let cpuTotalPercent: Double
    public let cpuUserPercent: Double
    public let cpuSystemPercent: Double
    public let cpuIdlePercent: Double
    public let perCorePercents: [Double]

    public let memoryTotalBytes: Int64
    public let memoryUsedBytes: Int64
    public let memoryActiveBytes: Int64
    public let memoryWiredBytes: Int64
    public let memoryCompressedBytes: Int64
    public let memoryFreeBytes: Int64
    public let memoryUsedPercent: Double

    public let diskTotalBytes: Int64
    public let diskUsedBytes: Int64
    public let diskFreeBytes: Int64
    public let diskUsedPercent: Double

    public let networkRxBytesPerSec: Double
    public let networkTxBytesPerSec: Double

    public let batteryPresent: Bool
    public let batteryPercent: Double
    public let isCharging: Bool
    public let powerSource: String
    public let temperatureCelsius: Double?

    public let thermalState: ProcessInfo.ThermalState
    public let uptimeSeconds: TimeInterval
    public let loadAverages: (Double, Double, Double)
    public let topCPUProcesses: [ProcessMetric]
    public let topMemoryProcesses: [ProcessMetric]

    public init(
        timestamp: Date,
        cpuTotalPercent: Double,
        cpuUserPercent: Double,
        cpuSystemPercent: Double,
        cpuIdlePercent: Double,
        perCorePercents: [Double],
        memoryTotalBytes: Int64,
        memoryUsedBytes: Int64,
        memoryActiveBytes: Int64,
        memoryWiredBytes: Int64,
        memoryCompressedBytes: Int64,
        memoryFreeBytes: Int64,
        memoryUsedPercent: Double,
        diskTotalBytes: Int64,
        diskUsedBytes: Int64,
        diskFreeBytes: Int64,
        diskUsedPercent: Double,
        networkRxBytesPerSec: Double,
        networkTxBytesPerSec: Double,
        batteryPresent: Bool,
        batteryPercent: Double,
        isCharging: Bool,
        powerSource: String,
        temperatureCelsius: Double? = nil,
        thermalState: ProcessInfo.ThermalState,
        uptimeSeconds: TimeInterval,
        loadAverages: (Double, Double, Double),
        topCPUProcesses: [ProcessMetric],
        topMemoryProcesses: [ProcessMetric]
    ) {
        self.timestamp = timestamp
        self.cpuTotalPercent = cpuTotalPercent
        self.cpuUserPercent = cpuUserPercent
        self.cpuSystemPercent = cpuSystemPercent
        self.cpuIdlePercent = cpuIdlePercent
        self.perCorePercents = perCorePercents
        self.memoryTotalBytes = memoryTotalBytes
        self.memoryUsedBytes = memoryUsedBytes
        self.memoryActiveBytes = memoryActiveBytes
        self.memoryWiredBytes = memoryWiredBytes
        self.memoryCompressedBytes = memoryCompressedBytes
        self.memoryFreeBytes = memoryFreeBytes
        self.memoryUsedPercent = memoryUsedPercent
        self.diskTotalBytes = diskTotalBytes
        self.diskUsedBytes = diskUsedBytes
        self.diskFreeBytes = diskFreeBytes
        self.diskUsedPercent = diskUsedPercent
        self.networkRxBytesPerSec = networkRxBytesPerSec
        self.networkTxBytesPerSec = networkTxBytesPerSec
        self.batteryPresent = batteryPresent
        self.batteryPercent = batteryPercent
        self.isCharging = isCharging
        self.powerSource = powerSource
        self.temperatureCelsius = temperatureCelsius
        self.thermalState = thermalState
        self.uptimeSeconds = uptimeSeconds
        self.loadAverages = loadAverages
        self.topCPUProcesses = topCPUProcesses
        self.topMemoryProcesses = topMemoryProcesses
    }

    public static let empty = SystemMetricsSnapshot(
        timestamp: Date(),
        cpuTotalPercent: 0,
        cpuUserPercent: 0,
        cpuSystemPercent: 0,
        cpuIdlePercent: 100,
        perCorePercents: [],
        memoryTotalBytes: 0,
        memoryUsedBytes: 0,
        memoryActiveBytes: 0,
        memoryWiredBytes: 0,
        memoryCompressedBytes: 0,
        memoryFreeBytes: 0,
        memoryUsedPercent: 0,
        diskTotalBytes: 0,
        diskUsedBytes: 0,
        diskFreeBytes: 0,
        diskUsedPercent: 0,
        networkRxBytesPerSec: 0,
        networkTxBytesPerSec: 0,
        batteryPresent: false,
        batteryPercent: 0,
        isCharging: false,
        powerSource: "AC Power",
        temperatureCelsius: nil,
        thermalState: .nominal,
        uptimeSeconds: 0,
        loadAverages: (0, 0, 0),
        topCPUProcesses: [],
        topMemoryProcesses: []
    )
}

// MARK: - Power Tools Models

public struct PurgeCandidate: Identifiable, Hashable, Sendable {
    public let id: String
    public let projectName: String
    public let artifactName: String
    public let path: String
    public let sizeBytes: Int64
    public let modifiedAt: Date
    public var isSelected: Bool

    public init(
        projectName: String,
        artifactName: String,
        path: String,
        sizeBytes: Int64,
        modifiedAt: Date,
        isSelected: Bool = true
    ) {
        self.id = path
        self.projectName = projectName
        self.artifactName = artifactName
        self.path = path
        self.sizeBytes = sizeBytes
        self.modifiedAt = modifiedAt
        self.isSelected = isSelected
    }
}

public struct InstallerCandidate: Identifiable, Hashable, Sendable {
    public let id: String
    public let fileName: String
    public let path: String
    public let fileExtension: String
    public let sizeBytes: Int64
    public let modifiedAt: Date
    public var isSelected: Bool

    public init(
        fileName: String,
        path: String,
        fileExtension: String,
        sizeBytes: Int64,
        modifiedAt: Date,
        isSelected: Bool = true
    ) {
        self.id = path
        self.fileName = fileName
        self.path = path
        self.fileExtension = fileExtension
        self.sizeBytes = sizeBytes
        self.modifiedAt = modifiedAt
        self.isSelected = isSelected
    }
}

public struct SlimCandidate: Identifiable, Hashable, Sendable {
    public let id: String
    public let appName: String
    public let path: String
    public let reclaimableBytes: Int64
    public let sizeDisplay: String
    public let note: String?

    public init(
        appName: String,
        path: String,
        reclaimableBytes: Int64,
        sizeDisplay: String,
        note: String? = nil
    ) {
        self.id = "\(appName)::\(path)"
        self.appName = appName
        self.path = path
        self.reclaimableBytes = reclaimableBytes
        self.sizeDisplay = sizeDisplay
        self.note = note
    }
}

// MARK: - Whitelist Catalog

public struct WhitelistPreset: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let pattern: String
    public let category: String

    public init(name: String, pattern: String, category: String) {
        self.id = pattern
        self.name = name
        self.pattern = pattern
        self.category = category
    }
}
