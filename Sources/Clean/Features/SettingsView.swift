import AppKit
import CleanCore
import SwiftUI

public struct SettingsView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var selectedTab: SettingsTab = .general
    @State private var whitelistPatterns: [String] = []
    @State private var newPattern: String = ""

    enum SettingsTab: String, CaseIterable {
        case general = "常规设置"
        case whitelist = "清理白名单"
    }

    public init() {}

    public var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Clean 设置与白名单")
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                Spacer()
                Picker("", selection: $selectedTab) {
                    ForEach(SettingsTab.allCases, id: \.rawValue) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 240)

                Spacer()

                Button("完成") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }
            .padding(18)
            .background(
                ZStack {
                    VisualEffectBlur(material: .sidebar, blendingMode: .behindWindow)
                    MoleTheme.sidebar
                }
            )

            Divider().overlay(MoleTheme.border)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch selectedTab {
                    case .general: generalTab
                    case .whitelist: whitelistTab
                    }
                }
                .padding(20)
            }
            .background(
                ZStack {
                    VisualEffectBlur(material: .hudWindow, blendingMode: .behindWindow)
                    MoleTheme.canvas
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
                    Text("外观、菜单栏与常驻行为")
                        .font(.system(size: 14, weight: .bold))

                    Picker("界面主题", selection: $appState.themeSelection) {
                        ForEach(AppColorTheme.allCases) { theme in
                            Text(theme.label).tag(theme)
                        }
                    }

                    Picker("监控刷新频率", selection: Binding(
                        get: { appState.systemMonitor.refreshIntervalSeconds },
                        set: { appState.systemMonitor.refreshIntervalSeconds = $0 }
                    )) {
                        Text("1 秒").tag(1)
                        Text("2 秒").tag(2)
                        Text("3 秒（默认）").tag(3)
                        Text("5 秒").tag(5)
                    }

                    Toggle("关闭窗口或 ⌘Q 退出后继续常驻菜单栏", isOn: $appState.keepMenuBarOnQuit)

                    Divider().overlay(MoleTheme.border)

                    Toggle("在顶部菜单栏显示实时监控数据", isOn: $appState.showMenuBarLiveText)

                    if appState.showMenuBarLiveText {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("菜单栏显示项目")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(MoleTheme.textSecondary)
                            HStack(spacing: 16) {
                                Toggle("CPU", isOn: $appState.menuBarShowCPU)
                                Toggle("内存", isOn: $appState.menuBarShowMemory)
                                Toggle("内置磁盘", isOn: $appState.menuBarShowDisk)
                                Toggle("上下行网速", isOn: $appState.menuBarShowNetwork)
                                Toggle("温度", isOn: $appState.menuBarShowTemperature)
                            }
                            .font(.system(size: 12))
                        }
                        .padding(.leading, 4)
                    }
                }
            }

            GlassCard(padding: 16) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("原生引擎与数据")
                            .font(.system(size: 14, weight: .bold))
                        Text("macOS 原生模式 · 无需第三方 CLI，白名单保存于本地应用支持目录。")
                            .font(.system(size: 12))
                            .foregroundStyle(MoleTheme.textSecondary)
                    }
                    Spacer()
                    SecondaryOutlineButton("打开白名单目录", systemImage: "folder") {
                        let dir = ConfigStore.shared.configDirectory
                        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(dir)
                    }
                }
            }
        }
    }

    private var whitelistTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            GlassCard(padding: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("受保护路径（Clean 白名单）")
                        .font(.system(size: 14, weight: .bold))

                    HStack {
                        TextField("添加路径或通配符（例如 $HOME/Library/Caches/com.example/*）", text: $newPattern)
                            .textFieldStyle(.roundedBorder)
                        PrimaryGradientButton("添加", systemImage: "plus", isDisabled: newPattern.trimmingCharacters(in: .whitespaces).isEmpty) {
                            addWhitelist(newPattern)
                            newPattern = ""
                        }
                    }

                    if whitelistPatterns.isEmpty {
                        Text("当前使用 Clean 内置默认保护规则；添加任意自定义规则后将生成专属白名单文件。")
                            .font(.system(size: 12))
                            .foregroundStyle(MoleTheme.textSecondary)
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
                                        .foregroundStyle(MoleTheme.coral)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.vertical, 3)
                        }
                    }
                }
            }

            GlassCard(padding: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("一键保护常见开发与浏览器缓存")
                        .font(.system(size: 14, weight: .bold))
                    ForEach(ConfigStore.whitelistPresets) { preset in
                        let isProtected = whitelistPatterns.contains(preset.pattern)
                        HStack {
                            StatusPill(preset.category, color: MoleTheme.cyan)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(preset.name).font(.system(size: 12.5, weight: .semibold))
                                Text(preset.pattern).font(.system(size: 11, design: .monospaced)).foregroundStyle(MoleTheme.textMuted)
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

    private func loadData() {
        whitelistPatterns = ConfigStore.shared.loadCleanWhitelist()
    }

    private func addWhitelist(_ pattern: String) {
        try? ConfigStore.shared.addCleanWhitelistPattern(pattern)
        whitelistPatterns = ConfigStore.shared.loadCleanWhitelist()
    }

    private func removeWhitelist(_ pattern: String) {
        try? ConfigStore.shared.removeCleanWhitelistPattern(pattern)
        whitelistPatterns = ConfigStore.shared.loadCleanWhitelist()
    }
}
