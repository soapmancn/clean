import AppKit
import CleanCore
import SwiftUI

public struct SettingsView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var selectedTab: SettingsTab = .general
    @State private var whitelistPatterns: [String] = []
    @State private var newPattern: String = ""
    @State private var fullDiskAccessGranted: Bool = false
    @State private var isCheckingUpdate: Bool = false
    @State private var updateStatusText: String?
    @State private var updateReleaseURL: URL?

    enum SettingsTab: String, CaseIterable {
        case general = "常规设置"
        case whitelist = "清理白名单"
        case history = "清理记录"

        var label: String { L10n.t(rawValue) }
    }

    public init() {}

    public var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(L10n.t("Clean 设置与白名单"))
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                Spacer()
                Picker("", selection: $selectedTab) {
                    ForEach(SettingsTab.allCases, id: \.rawValue) { tab in
                        Text(tab.label).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 280)

                Spacer()

                Button(L10n.t("完成")) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }
            .padding(18)
            .background(
                ZStack {
                    VisualEffectBlur(material: .sidebar, blendingMode: .behindWindow)
                    CleanTheme.sidebar
                }
            )

            Divider().overlay(CleanTheme.border)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch selectedTab {
                    case .general: generalTab
                    case .whitelist: whitelistTab
                    case .history: historyTab
                    }
                }
                .padding(20)
            }
            .background(
                ZStack {
                    VisualEffectBlur(material: .hudWindow, blendingMode: .behindWindow)
                    CleanTheme.canvas
                }
            )
        }
        .onAppear {
            loadData()
        }
    }

    private var generalTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            GlassCard(padding: 16) {
                VStack(alignment: .leading, spacing: 12) {
                    Text(L10n.t("外观、菜单栏与常驻行为"))
                        .font(.system(size: 14, weight: .bold))

                    Picker(L10n.t("界面主题"), selection: $appState.themeSelection) {
                        ForEach(AppColorTheme.allCases) { theme in
                            Text(theme.label).tag(theme)
                        }
                    }

                    Picker(L10n.t("界面语言"), selection: $appState.languageSelection) {
                        ForEach(AppLanguage.allCases) { lang in
                            Text(lang.label).tag(lang)
                        }
                    }

                    Picker(L10n.t("监控刷新频率"), selection: Binding(
                        get: { appState.systemMonitor.refreshIntervalSeconds },
                        set: { appState.systemMonitor.refreshIntervalSeconds = $0 }
                    )) {
                        Text(L10n.t("1 秒")).tag(1)
                        Text(L10n.t("2 秒")).tag(2)
                        Text(L10n.t("3 秒（默认）")).tag(3)
                        Text(L10n.t("5 秒")).tag(5)
                    }

                    Toggle(L10n.t("开机自动启动"), isOn: Binding(
                        get: { appState.launchAtLogin },
                        set: { appState.setLaunchAtLogin($0) }
                    ))

                    Toggle(L10n.t("关闭窗口或 ⌘Q 退出后继续常驻菜单栏"), isOn: $appState.keepMenuBarOnQuit)

                    Divider().overlay(CleanTheme.border)

                    Toggle(L10n.t("在顶部菜单栏显示实时监控数据"), isOn: $appState.showMenuBarLiveText)

                    if appState.showMenuBarLiveText {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(L10n.t("菜单栏显示项目"))
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(CleanTheme.textSecondary)
                            HStack(spacing: 16) {
                                Toggle("CPU", isOn: $appState.menuBarShowCPU)
                                Toggle(L10n.t("内存"), isOn: $appState.menuBarShowMemory)
                                Toggle(L10n.t("内置磁盘"), isOn: $appState.menuBarShowDisk)
                                Toggle(L10n.t("上下行网速"), isOn: $appState.menuBarShowNetwork)
                                Toggle(L10n.t("温度"), isOn: $appState.menuBarShowTemperature)
                            }
                            .font(.system(size: 12))
                        }
                        .padding(.leading, 4)
                    }
                }
            }

            GlassCard(padding: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(L10n.t("隐私与高级扫描"))
                        .font(.system(size: 14, weight: .bold))

                    Toggle(L10n.t("扫描其他应用沙盒容器缓存"), isOn: $appState.includeSandboxContainers)

                    Text(L10n.t("开启后可能触发 macOS 访问权限提示；建议先授予「完全磁盘访问权限」。"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(CleanTheme.textSecondary)

                    HStack(spacing: 10) {
                        Text(L10n.t("完全磁盘访问权限："))
                            .font(.system(size: 12))
                            .foregroundStyle(CleanTheme.textSecondary)
                        StatusPill(fullDiskAccessGranted ? L10n.t("已授权") : L10n.t("未授权"), color: fullDiskAccessGranted ? CleanTheme.emerald : CleanTheme.amber)
                        Spacer()
                        SecondaryOutlineButton(L10n.t("打开系统设置"), systemImage: "lock.shield") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
                }
            }

            GlassCard(padding: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(L10n.t("原生引擎与版本"))
                                .font(.system(size: 14, weight: .bold))
                            Text(L10n.f("macOS 原生模式 · 无需第三方 CLI · 当前版本 v%@", UpdateChecker.currentVersion()))
                                .font(.system(size: 12))
                                .foregroundStyle(CleanTheme.textSecondary)
                        }
                        Spacer()
                        SecondaryOutlineButton(L10n.t("打开白名单目录"), systemImage: "folder") {
                            let dir = ConfigStore.shared.configDirectory
                            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                            NSWorkspace.shared.open(dir)
                        }
                        SecondaryOutlineButton(
                            isCheckingUpdate ? L10n.t("检查中...") : L10n.t("检查更新"),
                            systemImage: "arrow.triangle.2.circlepath",
                            isDisabled: isCheckingUpdate
                        ) {
                            checkForUpdates()
                        }
                    }

                    if let status = updateStatusText {
                        HStack {
                            Text(status)
                                .font(.system(size: 12))
                                .foregroundStyle(updateReleaseURL != nil ? CleanTheme.emerald : CleanTheme.textSecondary)
                            Spacer()
                            if let url = updateReleaseURL {
                                Button(L10n.t("前往下载")) {
                                    NSWorkspace.shared.open(url)
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(CleanTheme.textPrimary)
                            }
                        }
                    }
                }
            }
        }
    }

    private var whitelistTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            GlassCard(padding: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(L10n.t("受保护路径（Clean 白名单）"))
                        .font(.system(size: 14, weight: .bold))

                    HStack {
                        TextField(L10n.t("添加路径或通配符（例如 $HOME/Library/Caches/com.example/*）"), text: $newPattern)
                            .textFieldStyle(.roundedBorder)
                        PrimaryGradientButton(L10n.t("添加"), systemImage: "plus", isDisabled: newPattern.trimmingCharacters(in: .whitespaces).isEmpty) {
                            addWhitelist(newPattern)
                            newPattern = ""
                        }
                    }

                    if whitelistPatterns.isEmpty {
                        Text(L10n.t("当前使用 Clean 内置默认保护规则；添加任意自定义规则后将生成专属白名单文件。"))
                            .font(.system(size: 12))
                            .foregroundStyle(CleanTheme.textSecondary)
                    } else {
                        ForEach(whitelistPatterns, id: \.self) { pattern in
                            HStack {
                                Text(pattern)
                                    .font(.system(size: 12, design: .monospaced))
                                Spacer()
                                Button {
                                    removeWhitelist(pattern)
                                } label: {
                                    Image(systemName: "minus.circle.fill")
                                        .foregroundStyle(CleanTheme.coral)
                                        .padding(4)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(L10n.t("移除规则"))
                            }
                            .padding(.vertical, 3)
                        }
                    }
                }
            }

            GlassCard(padding: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(L10n.t("一键保护常见开发与浏览器缓存"))
                        .font(.system(size: 14, weight: .bold))
                    ForEach(ConfigStore.whitelistPresets) { preset in
                        let isProtected = whitelistPatterns.contains(preset.pattern)
                        HStack {
                            StatusPill(L10n.t(preset.category), color: CleanTheme.cyan)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(L10n.t(preset.name)).font(.system(size: 12.5, weight: .semibold))
                                Text(preset.pattern).font(.system(size: 11, design: .monospaced)).foregroundStyle(CleanTheme.textMuted)
                            }
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { isProtected },
                                set: { enabled in
                                    if enabled {
                                        addWhitelist(preset.pattern)
                                    } else {
                                        removeWhitelist(preset.pattern)
                                    }
                                }
                            ))
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                        }
                    }
                }
            }
        }
    }

    private var historyTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            GlassCard(padding: 16) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L10n.t("累计释放空间"))
                            .font(.system(size: 12))
                            .foregroundStyle(CleanTheme.textSecondary)
                        Text(ByteFormatter.format(appState.totalFreedBytes))
                            .font(.system(size: 24, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(CleanTheme.textPrimary)
                    }
                    Spacer()
                    Text(L10n.f("共 %@ 条记录", "\(appState.historyRecords.count)"))
                        .font(.system(size: 12))
                        .foregroundStyle(CleanTheme.textMuted)
                    if !appState.historyRecords.isEmpty {
                        SecondaryOutlineButton(L10n.t("清空记录"), systemImage: "trash") {
                            appState.clearHistory()
                        }
                    }
                }
            }

            GlassCard(padding: 16) {
                if appState.historyRecords.isEmpty {
                    Text(L10n.t("暂无清理或卸载记录。"))
                        .font(.system(size: 12.5))
                        .foregroundStyle(CleanTheme.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 20)
                } else {
                    VStack(spacing: 0) {
                        ForEach(appState.historyRecords) { record in
                            HStack(spacing: 12) {
                                Image(systemName: record.kind == .clean ? "sparkles" : "shippingbox.and.arrow.backward")
                                    .font(.system(size: 13))
                                    .foregroundStyle(CleanTheme.textSecondary)
                                    .frame(width: 20)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(record.title)
                                        .font(.system(size: 12.5, weight: .semibold))
                                        .foregroundStyle(CleanTheme.textPrimary)
                                    Text(record.date.formatted(date: .abbreviated, time: .shortened))
                                        .font(.system(size: 11))
                                        .foregroundStyle(CleanTheme.textMuted)
                                }
                                Spacer()
                                Text(L10n.f("%@ 项", "\(record.itemCount)"))
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(CleanTheme.textMuted)
                                Text(ByteFormatter.format(record.freedBytes))
                                    .font(.system(size: 12.5, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(CleanTheme.emerald)
                                    .frame(minWidth: 72, alignment: .trailing)
                            }
                            .padding(.vertical, 8)
                            if record.id != appState.historyRecords.last?.id {
                                Divider().overlay(CleanTheme.border.opacity(0.6))
                            }
                        }
                    }
                }
            }
        }
    }

    private func loadData() {
        whitelistPatterns = ConfigStore.shared.loadCleanWhitelist()
        fullDiskAccessGranted = NativeFileSystemHelpers.hasFullDiskAccess()
        appState.reloadHistory()
    }

    private func addWhitelist(_ pattern: String) {
        try? ConfigStore.shared.addCleanWhitelistPattern(pattern)
        whitelistPatterns = ConfigStore.shared.loadCleanWhitelist()
    }

    private func removeWhitelist(_ pattern: String) {
        try? ConfigStore.shared.removeCleanWhitelistPattern(pattern)
        whitelistPatterns = ConfigStore.shared.loadCleanWhitelist()
    }

    private func checkForUpdates() {
        isCheckingUpdate = true
        updateStatusText = nil
        updateReleaseURL = nil
        Task {
            let result = await UpdateChecker.checkLatestRelease()
            isCheckingUpdate = false
            switch result {
            case .upToDate(let current):
                updateStatusText = L10n.f("已是最新版本（v%@）", current)
            case .updateAvailable(let latest, let url):
                updateStatusText = L10n.f("发现新版本 v%@", latest)
                updateReleaseURL = url
            case .failed(let message):
                updateStatusText = L10n.f("检查更新失败：%@", message)
            }
        }
    }
}
