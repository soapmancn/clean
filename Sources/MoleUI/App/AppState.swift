import AppKit
import Foundation
import MoleUICore
import SwiftUI

@MainActor
public final class SystemMonitorViewModel: ObservableObject {
    @Published public var snapshot: SystemMetricsSnapshot = .empty
    @Published public var cpuHistory: [Double] = Array(repeating: 0, count: 45)
    @Published public var memoryHistory: [Double] = Array(repeating: 0, count: 45)
    @Published public var netRxHistory: [Double] = Array(repeating: 0, count: 45)
    @Published public var netTxHistory: [Double] = Array(repeating: 0, count: 45)
    @Published public var isPaused: Bool = false

    @Published public var refreshIntervalSeconds: Int {
        didSet {
            let clamped = max(1, min(60, refreshIntervalSeconds))
            if clamped != refreshIntervalSeconds {
                refreshIntervalSeconds = clamped
                return
            }
            UserDefaults.standard.set(clamped, forKey: "mole_ui_refresh_interval")
            startPolling()
        }
    }

    private let collector = NativeSystemMetricsCollector()
    private var timerTask: Task<Void, Never>?

    public init() {
        let savedInterval = UserDefaults.standard.integer(forKey: "mole_ui_refresh_interval")
        self.refreshIntervalSeconds = savedInterval > 0 ? savedInterval : 3
        refreshNow()
        startPolling()
    }

    deinit {
        timerTask?.cancel()
    }

    public func startPolling() {
        timerTask?.cancel()
        let intervalNS = UInt64(max(1, refreshIntervalSeconds)) * 1_000_000_000
        timerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: intervalNS)
                guard !Task.isCancelled else { break }
                guard let self, !self.isPaused else { continue }
                await self.collectAsync()
            }
        }
    }

    public func refreshNow() {
        Task {
            await collectAsync()
        }
    }

    private func collectAsync() async {
        let collector = self.collector
        let newSnap = await Task.detached(priority: .utility) {
            collector.collectSnapshot(includeProcesses: true)
        }.value

        snapshot = newSnap
        appendPoint(newSnap.cpuTotalPercent, to: &cpuHistory)
        appendPoint(newSnap.memoryUsedPercent, to: &memoryHistory)
        appendPoint(newSnap.networkRxBytesPerSec / 1024.0, to: &netRxHistory)
        appendPoint(newSnap.networkTxBytesPerSec / 1024.0, to: &netTxHistory)
    }

    private func appendPoint(_ value: Double, to buffer: inout [Double]) {
        buffer.append(value)
        if buffer.count > 45 {
            buffer.removeFirst(buffer.count - 45)
        }
    }
}

@MainActor
public final class AppState: ObservableObject {
    @Published public var selectedTab: NavigationTab = .clean
    @Published public var cliVersion: String = "检测中..."
    @Published public var cliPath: String = "/opt/homebrew/bin/mo"
    @Published public var isCLIAvailable: Bool = true
    @Published public var showSettingsSheet: Bool = false
    @Published public var toastMessage: String?
    @Published public var toastIsError: Bool = false

    @Published public var themeSelection: AppColorTheme {
        didSet {
            UserDefaults.standard.set(themeSelection.rawValue, forKey: "mole_ui_theme")
            applyAppearance()
        }
    }

    @Published public var showMenuBarLiveText: Bool {
        didSet { UserDefaults.standard.set(showMenuBarLiveText, forKey: "mole_ui_menubar_live") }
    }
    @Published public var menuBarShowCPU: Bool {
        didSet { UserDefaults.standard.set(menuBarShowCPU, forKey: "mole_ui_menubar_cpu") }
    }
    @Published public var menuBarShowMemory: Bool {
        didSet { UserDefaults.standard.set(menuBarShowMemory, forKey: "mole_ui_menubar_mem") }
    }
    @Published public var menuBarShowDisk: Bool {
        didSet { UserDefaults.standard.set(menuBarShowDisk, forKey: "mole_ui_menubar_disk") }
    }
    @Published public var menuBarShowNetwork: Bool {
        didSet { UserDefaults.standard.set(menuBarShowNetwork, forKey: "mole_ui_menubar_net") }
    }
    @Published public var menuBarShowTemperature: Bool {
        didSet { UserDefaults.standard.set(menuBarShowTemperature, forKey: "mole_ui_menubar_temp") }
    }
    @Published public var keepMenuBarOnQuit: Bool {
        didSet {
            UserDefaults.standard.set(keepMenuBarOnQuit, forKey: "mole_ui_keep_menubar_on_quit")
            MoleAppDelegate.keepMenuBarOnQuit = keepMenuBarOnQuit
        }
    }

    public let systemMonitor = SystemMonitorViewModel()

    public var preferredColorScheme: ColorScheme? {
        switch themeSelection {
        case .dark: return .dark
        case .light: return .light
        case .system: return nil
        }
    }

    public var menuBarSummaryText: String {
        let snap = systemMonitor.snapshot
        guard snap.memoryTotalBytes > 0 else { return "" }
        var parts: [String] = []
        if menuBarShowCPU {
            parts.append(String(format: "C%.0f%%", snap.cpuTotalPercent))
        }
        if menuBarShowMemory {
            parts.append(String(format: "M%.0f%%", snap.memoryUsedPercent))
        }
        if menuBarShowDisk {
            parts.append(String(format: "D%.0f%%", snap.diskUsedPercent))
        }
        if menuBarShowTemperature {
            if let temp = snap.temperatureCelsius {
                parts.append(String(format: "T%.0f°C", temp))
            } else {
                parts.append("T--")
            }
        }
        if menuBarShowNetwork {
            let down = ByteFormatter.formatMenuBarRate(snap.networkRxBytesPerSec)
            let up = ByteFormatter.formatMenuBarRate(snap.networkTxBytesPerSec)
            parts.append("↓\(down) ↑\(up)")
        }
        return parts.joined(separator: " ")
    }

    public init() {
        let savedTheme = UserDefaults.standard.string(forKey: "mole_ui_theme") ?? AppColorTheme.dark.rawValue
        self.themeSelection = AppColorTheme(rawValue: savedTheme) ?? .dark
        self.showMenuBarLiveText = Self.boolDefault(key: "mole_ui_menubar_live", defaultValue: true)
        self.menuBarShowCPU = Self.boolDefault(key: "mole_ui_menubar_cpu", defaultValue: true)
        self.menuBarShowMemory = Self.boolDefault(key: "mole_ui_menubar_mem", defaultValue: true)
        self.menuBarShowDisk = Self.boolDefault(key: "mole_ui_menubar_disk", defaultValue: true)
        self.menuBarShowNetwork = Self.boolDefault(key: "mole_ui_menubar_net", defaultValue: true)
        self.menuBarShowTemperature = Self.boolDefault(key: "mole_ui_menubar_temp", defaultValue: true)
        let keepResident = Self.boolDefault(key: "mole_ui_keep_menubar_on_quit", defaultValue: true)
        self.keepMenuBarOnQuit = keepResident
        MoleAppDelegate.keepMenuBarOnQuit = keepResident

        applyAppearance()

        Task {
            await refreshCLIStatus()
        }
    }

    public func applyAppearance() {
        let targetAppearance: NSAppearance?
        switch themeSelection {
        case .dark:
            targetAppearance = NSAppearance(named: .darkAqua)
        case .light:
            targetAppearance = NSAppearance(named: .aqua)
        case .system:
            targetAppearance = nil
        }
        // Keep NSApp.appearance nil so NSStatusBarWindow inherits the true system menu bar tint
        // (white/black matching all other menu bar icons), while styling app windows explicitly.
        NSApp?.appearance = nil
        for window in NSApp?.windows ?? [] {
            let className = NSStringFromClass(type(of: window))
            if className.contains("StatusBar") { continue }
            window.appearance = targetAppearance
        }
    }

    public func refreshCLIStatus() async {
        if let info = await MoleCLIRunner.shared.detectVersion() {
            cliVersion = info.version
            cliPath = info.path
            isCLIAvailable = true
        } else {
            cliVersion = "未检测到"
            cliPath = ""
            isCLIAvailable = false
        }
    }

    public func showToast(_ message: String, isError: Bool = false) {
        toastMessage = message
        toastIsError = isError
        Task {
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            if toastMessage == message {
                toastMessage = nil
            }
        }
    }

    private static func boolDefault(key: String, defaultValue: Bool) -> Bool {
        if UserDefaults.standard.object(forKey: key) != nil {
            return UserDefaults.standard.bool(forKey: key)
        }
        return defaultValue
    }

    private static func shortThermalLabel(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: return "正常"
        case .fair: return "微温"
        case .serious: return "偏热"
        case .critical: return "过热"
        @unknown default: return "正常"
        }
    }
}
