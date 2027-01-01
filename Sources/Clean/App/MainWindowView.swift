import CleanCore
import SwiftUI

public struct MainWindowView: View {
    @EnvironmentObject var appState: AppState

    @StateObject private var cleanVM = CleanViewModel()
    @StateObject private var uninstallVM = UninstallViewModel()

    public init() {}

    public var body: some View {
        ZStack(alignment: .bottomTrailing) {
            // Full-bleed frosted glass backdrop extending behind the top titlebar
            HStack(spacing: 0) {
                ZStack {
                    VisualEffectBlur(material: .sidebar, blendingMode: .behindWindow)
                    CleanTheme.sidebar
                }
                .frame(width: 220)
                .overlay(alignment: .trailing) {
                    Rectangle()
                        .fill(CleanTheme.separator)
                        .frame(width: 1)
                }

                ZStack {
                    VisualEffectBlur(material: .underWindowBackground, blendingMode: .behindWindow)
                    CleanTheme.canvas
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .ignoresSafeArea(.all)

            HStack(spacing: 0) {
                sidebar
                    .frame(width: 220)

                detailContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if let toast = appState.toastMessage {
                toastBanner(message: toast, isError: appState.toastIsError)
                    .padding(20)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: appState.toastMessage)
        .sheet(isPresented: $appState.showSettingsSheet) {
            SettingsView()
                .environmentObject(appState)
                .preferredColorScheme(appState.preferredColorScheme)
                .frame(width: 680, height: 580)
        }
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Top titlebar drag spacing + Clean brand header
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.white)
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(CleanTheme.borderStrong, lineWidth: 1)
                        )
                        .frame(width: 34, height: 34)
                    Image(systemName: "sparkles")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Color(hex: 0x111317))
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text("Clean")
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .foregroundStyle(CleanTheme.textPrimary)
                    HStack(spacing: 5) {
                        Circle()
                            .fill(CleanTheme.emerald)
                            .frame(width: 6, height: 6)
                        Text(L10n.t("macOS 原生引擎"))
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(CleanTheme.textSecondary)
                    }
                }
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 18)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(SidebarSection.allCases, id: \.rawValue) { section in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(section.title)
                                .font(.system(size: 10.5, weight: .bold))
                                .tracking(0.8)
                                .foregroundStyle(CleanTheme.textMuted)
                                .padding(.horizontal, 12)
                                .padding(.bottom, 2)

                            ForEach(NavigationTab.allCases.filter { $0.section == section }) { tab in
                                sidebarRow(tab)
                            }
                        }
                    }
                }
                .padding(.horizontal, 10)
            }

            Spacer(minLength: 10)

            // Compact storage footer + Settings
            VStack(spacing: 10) {
                SidebarDiskStatusView(monitor: appState.systemMonitor)

                Button {
                    appState.showSettingsSheet = true
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 12.5))
                        Text(L10n.t("设置与白名单"))
                            .font(.system(size: 12.5, weight: .medium))
                        Spacer()
                    }
                    .foregroundStyle(CleanTheme.textSecondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(CleanTheme.subtleFill)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.t("设置与白名单"))
            }
            .padding(12)
        }
    }

    private func sidebarRow(_ tab: NavigationTab) -> some View {
        let isSelected = appState.selectedTab == tab
        return Button {
            appState.selectedTab = tab
        } label: {
            HStack(spacing: 10) {
                Image(systemName: tab.systemImage)
                    .font(.system(size: 13.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? CleanTheme.accentForeground : CleanTheme.textSecondary)
                    .frame(width: 20)

                Text(tab.title)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? CleanTheme.accentForeground : CleanTheme.textSecondary)

                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8.5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isSelected ? AnyShapeStyle(CleanTheme.accentGradient) : AnyShapeStyle(Color.clear))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tab.title)
    }

    // MARK: - Detail Content

    @ViewBuilder
    private var detailContent: some View {
        switch appState.selectedTab {
        case .clean:
            CleanView(viewModel: cleanVM)
        case .uninstall:
            UninstallView(viewModel: uninstallVM)
        case .status:
            StatusView(viewModel: appState.systemMonitor)
        }
    }

    private func toastBanner(message: String, isError: Bool) -> some View {
        HStack(spacing: 9) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(isError ? CleanTheme.coral : CleanTheme.emerald)
            Text(message)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(CleanTheme.textPrimary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(CleanTheme.surfaceElevated)
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder((isError ? CleanTheme.coral : CleanTheme.emerald).opacity(0.45), lineWidth: 1)
                )
        )
        .shadow(color: .black.opacity(0.45), radius: 14, y: 6)
    }
}

@MainActor
private struct SidebarDiskStatusView: View {
    @ObservedObject var monitor: SystemMonitorViewModel

    var body: some View {
        let disk = monitor.snapshot
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(L10n.t("系统磁盘"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(CleanTheme.textSecondary)
                Spacer()
                Text(L10n.f("可用 %@", ByteFormatter.format(disk.diskFreeBytes)))
                    .font(.system(size: 11, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(CleanTheme.textMuted)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(CleanTheme.trackBackground)
                    Capsule()
                        .fill(disk.diskUsedPercent > 88 ? CleanTheme.coral : CleanTheme.violet)
                        .frame(width: geo.size.width * min(1, max(0.04, disk.diskUsedPercent / 100.0)))
                }
            }
            .frame(height: 5)
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(CleanTheme.surface)
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(CleanTheme.border, lineWidth: 1)
                )
        )
    }
}
