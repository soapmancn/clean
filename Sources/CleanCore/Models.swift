import Foundation

// MARK: - Navigation & Theme

public enum NavigationTab: String, CaseIterable, Identifiable, Sendable {
    case clean
    case uninstall
    case status

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .clean: return L10n.t("深度清理")
        case .uninstall: return L10n.t("应用卸载")
        case .status: return L10n.t("系统状态")
        }
    }

    public var subtitle: String {
        switch self {
        case .clean: return L10n.t("深度清理缓存与残留垃圾")
        case .uninstall: return L10n.t("彻底卸载应用与相关残留")
        case .status: return L10n.t("实时硬件与系统遥测监控")
        }
    }

    public var systemImage: String {
        switch self {
        case .clean: return "sparkles"
        case .uninstall: return "shippingbox.and.arrow.backward"
        case .status: return "waveform.path.ecg"
        }
    }

    public var section: SidebarSection {
        .core
    }
}

public enum SidebarSection: String, CaseIterable, Sendable {
    case core = "核心功能"

    public var title: String { L10n.t(rawValue) }
}

public enum AppColorTheme: String, CaseIterable, Identifiable, Sendable {
    case dark
    case system
    case light

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .dark: return L10n.t("深色玻璃")
        case .system: return L10n.t("跟随系统")
        case .light: return L10n.t("浅色玻璃")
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
        case .safe: return L10n.t("安全")
        case .review: return L10n.t("建议核对")
        case .devCache: return L10n.t("开发缓存")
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
    /// The owning app is currently running, so deleting its cache may disrupt it.
    public let isInUse: Bool

    /// Review-level items (e.g. Trash, installers) and caches of running apps are not pre-selected.
    public var isSelectedByDefault: Bool {
        safetyLevel != .review && !isInUse
    }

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
        isCountedUnderAncestor: Bool = false,
        isInUse: Bool = false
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
        self.isInUse = isInUse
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
        previewFilePath: String? = nil
    ) {
        self.categories = categories
        self.totalBytes = totalBytes
        self.totalItems = totalItems
        self.rawOutput = rawOutput
        self.previewFilePath = previewFilePath
    }
}

public struct CleanExecutionResult: Sendable {
    public let freedBytes: Int64
    public let removedCount: Int
    public let trashedCount: Int
    public let skippedCount: Int
    public let failedItems: [(path: String, reason: String)]
    public let logOutput: String
    public let wasCancelled: Bool

    public init(
        freedBytes: Int64,
        removedCount: Int,
        trashedCount: Int,
        skippedCount: Int,
        failedItems: [(path: String, reason: String)],
        logOutput: String,
        wasCancelled: Bool = false
    ) {
        self.freedBytes = freedBytes
        self.removedCount = removedCount
        self.trashedCount = trashedCount
        self.skippedCount = skippedCount
        self.failedItems = failedItems
        self.logOutput = logOutput
        self.wasCancelled = wasCancelled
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
    public let sizeBytesValue: Int64?

    public var id: String { "\(path)::\(uninstallName)" }

    public var sizeBytes: Int64 {
        sizeBytesValue ?? ByteSizeParser.parseToBytes(size)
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
        case sizeBytesValue = "size_bytes"
    }

    public init(
        name: String,
        bundleId: String,
        source: String,
        uninstallName: String,
        path: String,
        size: String,
        sizeBytesValue: Int64? = nil
    ) {
        self.name = name
        self.bundleId = bundleId
        self.source = source
        self.uninstallName = uninstallName
        self.path = path
        self.size = size
        self.sizeBytesValue = sizeBytesValue
    }
}

public struct UninstallLeftoverItem: Identifiable, Hashable, Sendable {
    public enum Kind: String, Sendable {
        case appBundle = "应用本体"
        case leftover = "残留文件"
        case system = "系统文件"
        case review = "需核对"
        case personalData = "个人数据"

        public var label: String { L10n.t(rawValue) }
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

public struct UninstallExecutionResult: Sendable {
    public let appName: String
    public let removedCount: Int
    public let trashedCount: Int
    public let skippedCount: Int
    public let freedBytes: Int64
    public let failedItems: [(path: String, reason: String)]
    public let usedAdminAuth: Bool
    public let logOutput: String
    public let wasCancelled: Bool

    public init(
        appName: String,
        removedCount: Int,
        trashedCount: Int,
        skippedCount: Int,
        freedBytes: Int64,
        failedItems: [(path: String, reason: String)],
        usedAdminAuth: Bool,
        logOutput: String,
        wasCancelled: Bool = false
    ) {
        self.appName = appName
        self.removedCount = removedCount
        self.trashedCount = trashedCount
        self.skippedCount = skippedCount
        self.freedBytes = freedBytes
        self.failedItems = failedItems
        self.usedAdminAuth = usedAdminAuth
        self.logOutput = logOutput
        self.wasCancelled = wasCancelled
    }
}

// MARK: - History Models

public struct CleanHistoryRecord: Identifiable, Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case clean
        case uninstall
    }

    public let id: UUID
    public let date: Date
    public let kind: Kind
    public let title: String
    public let freedBytes: Int64
    public let itemCount: Int

    public init(
        id: UUID = UUID(),
        date: Date = Date(),
        kind: Kind,
        title: String,
        freedBytes: Int64,
        itemCount: Int
    ) {
        self.id = id
        self.date = date
        self.kind = kind
        self.title = title
        self.freedBytes = freedBytes
        self.itemCount = itemCount
    }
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
