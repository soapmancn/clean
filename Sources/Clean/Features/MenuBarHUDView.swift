import AppKit
import CleanCore
import SwiftUI

public struct MenuBarHUDView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var monitor: SystemMonitorViewModel
    let openMainWindow: () -> Void
    let quitCompletely: () -> Void

    private let hudSecondary = MoleTheme.textPrimary.opacity(0.86)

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
                        Text("实时状态")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(MoleTheme.textPrimary)
                        Image(systemName: "location.fill")
                            .font(.system(size: 9.5))
                            .foregroundStyle(MoleTheme.textPrimary)
                    }
                    Spacer()
                }

                HStack(alignment: .bottom) {
                    Text(tempBig)
                        .font(.system(size: 38, weight: .regular, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(MoleTheme.textPrimary)

                    Spacer()

                    VStack(alignment: .trailing, spacing: 3) {
                        Text(thermalLabel(snap.thermalState))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(MoleTheme.textPrimary)
                        HStack(spacing: 10) {
                            Text("CPU \(Int(snap.cpuTotalPercent.rounded()))%")
                            Text("内存 \(Int(snap.memoryUsedPercent.rounded()))%")
                            Text("磁盘 \(Int(snap.diskUsedPercent.rounded()))%")
                        }
                        .font(.system(size: 12.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(MoleTheme.textPrimary)
                    }
                }
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(MoleTheme.surface)
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [MoleTheme.borderHighlight, MoleTheme.border],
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
                        .foregroundStyle(MoleTheme.textPrimary)
                    Text("系统负载")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(MoleTheme.textPrimary)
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
                            .fill(MoleTheme.textPrimary)
                            .frame(width: 8, height: 8)
                            .overlay(Circle().stroke(MoleTheme.accentForeground, lineWidth: 1.5))
                            .offset(x: dotX - 4)
                    }
                }
                .frame(height: 8)
            }
            .padding(.horizontal, 4)

            Divider().overlay(MoleTheme.border)

            // Monochrome 4-Column Snapshot Row (like hourly weather strip)
            HStack(spacing: 6) {
                compactSlot(
                    label: "CPU",
                    icon: "cpu",
                    value: String(format: "%.0f%%", snap.cpuTotalPercent)
                )
                compactSlot(
                    label: "内存",
                    icon: "memorychip",
                    value: String(format: "%.0f%%", snap.memoryUsedPercent)
                )
                compactSlot(
                    label: "磁盘",
                    icon: "internaldrive",
                    value: String(format: "%.0f%%", snap.diskUsedPercent)
                )
                compactSlot(
                    label: "下行",
                    icon: "arrow.down",
                    value: ByteFormatter.formatMenuBarRate(snap.networkRxBytesPerSec)
                )
                compactSlot(
                    label: "上行",
                    icon: "arrow.up",
                    value: ByteFormatter.formatMenuBarRate(snap.networkTxBytesPerSec)
                )
            }

            Divider().overlay(MoleTheme.border)

            // Clean Monochrome Detail List (Processes + Storage + Battery)
            VStack(spacing: 8) {
                HStack {
                    Text("内置磁盘剩余")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(MoleTheme.textPrimary)
                    Spacer()
                    Text("\(ByteFormatter.format(snap.diskFreeBytes)) / \(ByteFormatter.format(snap.diskTotalBytes))")
                        .font(.system(size: 12.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(hudSecondary)
                }

                if let topProc = snap.topCPUProcesses.first {
                    HStack {
                        Text("最高占用进程")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(MoleTheme.textPrimary)
                        Spacer()
                        Text("\(topProc.name) · \(String(format: "%.1f%%", topProc.cpuPercent))")
                            .font(.system(size: 12.5, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(hudSecondary)
                            .lineLimit(1)
                    }
                }

                HStack {
                    Text(snap.batteryPresent ? "电池与运行时间" : "系统运行时间")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(MoleTheme.textPrimary)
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
                quickJumpButton("深度清理", icon: "sparkles", tab: .clean)
                quickJumpButton("应用卸载", icon: "shippingbox.and.arrow.backward", tab: .uninstall)
                quickJumpButton("系统状态", icon: "waveform.path.ecg", tab: .status)
            }

            Divider().overlay(MoleTheme.border)

            HStack {
                Button {
                    openMainWindow()
                } label: {
                    Text("打开")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(MoleTheme.textPrimary)
                        .padding(.vertical, 2)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Spacer()

                Button {
                    quitCompletely()
                } label: {
                    Text("彻底退出")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(hudSecondary)
                        .padding(.vertical, 2)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 4)
        }
        .padding(14)
        .frame(width: 332)
        .background(Color.clear)
    }

    private func compactSlot(label: String, icon: String, value: String) -> some View {
        VStack(spacing: 7) {
            Text(label)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(hudSecondary)
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(MoleTheme.textPrimary)
            Text(value)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(MoleTheme.textPrimary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(MoleTheme.surface)
                .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(MoleTheme.border, lineWidth: 0.75))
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
            .foregroundStyle(MoleTheme.textPrimary)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(MoleTheme.surface)
                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(MoleTheme.border, lineWidth: 0.75))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func loadStatusText(_ cpu: Double) -> String {
        if cpu < 25 { return "轻载" }
        if cpu < 60 { return "中等" }
        if cpu < 85 { return "较高" }
        return "满载"
    }

    private func thermalLabel(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: return "温度正常"
        case .fair: return "微温"
        case .serious: return "偏热"
        case .critical: return "过热降频"
        @unknown default: return "正常"
        }
    }
}
