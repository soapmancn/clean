import AppKit
import CleanCore
import SwiftUI

public struct MenuBarHUDView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var monitor: SystemMonitorViewModel
    let openMainWindow: () -> Void
    let quitCompletely: () -> Void

    private let hudSecondary = CleanTheme.textPrimary.opacity(0.86)

    public init(
        appState: AppState,
        monitor: SystemMonitorViewModel,
        openMainWindow: @escaping () -> Void,
        quitCompletely: @escaping () -> Void
    ) {
        self.appState = appState
        self.monitor = monitor
        self.openMainWindow = openMainWindow
        self.quitCompletely = quitCompletely
    }

    public var body: some View {
        let snap = monitor.snapshot
        let tempBig = snap.temperatureCelsius.map { String(format: "%.0f°", $0) } ?? "--°"
        let loadRatio = min(1.0, max(0.02, snap.cpuTotalPercent / 100.0))

        VStack(alignment: .leading, spacing: 12) {
            // Top Frosted Hero Card (styled after macOS Weather Liquid Glass popover)
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center) {
                    HStack(spacing: 5) {
                        Text(L10n.t("实时状态"))
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(CleanTheme.textPrimary)
                        Image(systemName: "location.fill")
                            .font(.system(size: 9.5))
                            .foregroundStyle(CleanTheme.textPrimary)
                    }
                    Spacer()
                }

                HStack(alignment: .bottom) {
                    Text(tempBig)
                        .font(.system(size: 38, weight: .regular, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(CleanTheme.textPrimary)

                    Spacer()

                    VStack(alignment: .trailing, spacing: 3) {
                        Text(thermalLabel(snap.thermalState))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(CleanTheme.textPrimary)
                        HStack(spacing: 10) {
                            Text("CPU \(Int(snap.cpuTotalPercent.rounded()))%")
                            Text("\(L10n.t("内存")) \(Int(snap.memoryUsedPercent.rounded()))%")
                            Text("\(L10n.t("磁盘")) \(Int(snap.diskUsedPercent.rounded()))%")
                        }
                        .font(.system(size: 12.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(CleanTheme.textPrimary)
                    }
                }
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(CleanTheme.surface)
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [CleanTheme.borderHighlight, CleanTheme.border],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 1
                            )
                    )
            )

            // System Load / Thermal Gauge Strip
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "gauge.with.dots.needle.33percent")
                        .font(.system(size: 12))
                        .foregroundStyle(CleanTheme.textPrimary)
                    Text(L10n.t("系统负载"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(CleanTheme.textPrimary)
                    Spacer()
                    Text(String(format: "%.0f%% - %@", snap.cpuTotalPercent, loadStatusText(snap.cpuTotalPercent)))
                        .font(.system(size: 12, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(hudSecondary)
                }

                GeometryReader { geo in
                    let dotX = max(4, min(geo.size.width - 8, geo.size.width * loadRatio))
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [
                                        Color(hex: 0x22C55E),
                                        Color(hex: 0xEAB308),
                                        Color(hex: 0xF97316),
                                        Color(hex: 0xEC4899),
                                        Color(hex: 0x8B5CF6)
                                    ],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(height: 5)

                        Circle()
                            .fill(CleanTheme.textPrimary)
                            .frame(width: 8, height: 8)
                            .overlay(Circle().stroke(CleanTheme.accentForeground, lineWidth: 1.5))
                            .offset(x: dotX - 4)
                    }
                }
                .frame(height: 8)
            }
            .padding(.horizontal, 4)

            Divider().overlay(CleanTheme.border)

            // Monochrome Snapshot Row
            HStack(spacing: 6) {
                compactSlot(label: "CPU", icon: "cpu", value: String(format: "%.0f%%", snap.cpuTotalPercent))
                compactSlot(label: L10n.t("内存"), icon: "memorychip", value: String(format: "%.0f%%", snap.memoryUsedPercent))
                compactSlot(label: L10n.t("磁盘"), icon: "internaldrive", value: String(format: "%.0f%%", snap.diskUsedPercent))
                compactSlot(label: L10n.t("下行"), icon: "arrow.down", value: ByteFormatter.formatMenuBarRate(snap.networkRxBytesPerSec))
                compactSlot(label: L10n.t("上行"), icon: "arrow.up", value: ByteFormatter.formatMenuBarRate(snap.networkTxBytesPerSec))
            }

            Divider().overlay(CleanTheme.border)

            // Clean Monochrome Detail List (Processes + Storage + Battery)
            VStack(spacing: 8) {
                HStack {
                    Text(L10n.t("内置磁盘剩余"))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(CleanTheme.textPrimary)
                    Spacer()
                    Text("\(ByteFormatter.format(snap.diskFreeBytes)) / \(ByteFormatter.format(snap.diskTotalBytes))")
                        .font(.system(size: 12.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(hudSecondary)
                }

                if let topProc = snap.topCPUProcesses.first {
                    HStack {
                        Text(L10n.t("最高占用进程"))
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(CleanTheme.textPrimary)
                        Spacer()
                        Text("\(topProc.name) · \(String(format: "%.1f%%", topProc.cpuPercent))")
                            .font(.system(size: 12.5, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(hudSecondary)
                            .lineLimit(1)
                    }
                }

                HStack {
                    Text(snap.batteryPresent ? L10n.t("电池与运行时间") : L10n.t("系统运行时间"))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(CleanTheme.textPrimary)
                    Spacer()
                    if snap.batteryPresent {
                        Text("\(Int(snap.batteryPercent.rounded()))% · \(ByteFormatter.formatUptime(snap.uptimeSeconds))")
                            .font(.system(size: 12.5, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(hudSecondary)
                    } else {
                        Text("\(ByteFormatter.formatUptime(snap.uptimeSeconds))")
                            .font(.system(size: 12.5, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(hudSecondary)
                    }
                }
            }
            .padding(.horizontal, 4)

            // Monochrome Quick Action Pills
            HStack(spacing: 6) {
                quickJumpButton(L10n.t("深度清理"), icon: "sparkles", tab: .clean)
                quickJumpButton(L10n.t("应用卸载"), icon: "shippingbox.and.arrow.backward", tab: .uninstall)
                quickJumpButton(L10n.t("系统状态"), icon: "waveform.path.ecg", tab: .status)
            }

            Divider().overlay(CleanTheme.border)

            HStack {
                Button {
                    openMainWindow()
                } label: {
                    Text(L10n.t("打开"))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(CleanTheme.textPrimary)
                        .padding(.vertical, 2)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.t("打开"))

                Spacer()

                Button {
                    quitCompletely()
                } label: {
                    Text(L10n.t("彻底退出"))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(hudSecondary)
                        .padding(.vertical, 2)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.t("彻底退出"))
            }
            .padding(.horizontal, 4)
        }
        .padding(14)
        .frame(width: 332)
        .background(Color.clear)
        .onAppear {
            monitor.isHUDVisible = true
        }
        .onDisappear {
            monitor.isHUDVisible = false
        }
    }

    private func compactSlot(label: String, icon: String, value: String) -> some View {
        VStack(spacing: 7) {
            Text(label)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(hudSecondary)
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(CleanTheme.textPrimary)
            Text(value)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(CleanTheme.textPrimary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(CleanTheme.surface)
                .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(CleanTheme.border, lineWidth: 0.75))
        )
    }

    private func quickJumpButton(_ title: String, icon: String, tab: NavigationTab) -> some View {
        Button {
            appState.selectedTab = tab
            openMainWindow()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 11))
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .foregroundStyle(CleanTheme.textPrimary)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(CleanTheme.surface)
                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(CleanTheme.border, lineWidth: 0.75))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    private func loadStatusText(_ cpu: Double) -> String {
        if cpu < 25 { return L10n.t("轻载") }
        if cpu < 60 { return L10n.t("中等") }
        if cpu < 85 { return L10n.t("较高") }
        return L10n.t("满载")
    }

    private func thermalLabel(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: return L10n.t("温度正常")
        case .fair: return L10n.t("微温")
        case .serious: return L10n.t("偏热")
        case .critical: return L10n.t("过热降频")
        @unknown default: return L10n.t("正常")
        }
    }
}
