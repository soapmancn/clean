import Charts
import CleanCore
import SwiftUI

public struct StatusView: View {
    @ObservedObject var viewModel: SystemMonitorViewModel
    @State private var processSortByCPU: Bool = true

    public init(viewModel: SystemMonitorViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        let snap = viewModel.snapshot
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                headerBar(snap)
                kpiGaugeRow(snap)
                sparklineRow(snap)
                perCoreGrid(snap)
                processesCard(snap)
            }
            .padding(24)
        }
        .onAppear {
            viewModel.isStatusTabVisible = true
        }
        .onDisappear {
            viewModel.isStatusTabVisible = false
        }
    }

    private func headerBar(_ snap: SystemMetricsSnapshot) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.t("系统健康与实时监控"))
                    .font(.system(size: 21, weight: .bold, design: .rounded))
                    .foregroundStyle(CleanTheme.textPrimary)
                Text(String(
                    format: L10n.t("平均负载 %.2f · %.2f · %.2f  |  已运行 %@  |  %d 个逻辑核心  |  每 %d 秒刷新"),
                    snap.loadAverages.0, snap.loadAverages.1, snap.loadAverages.2,
                    ByteFormatter.formatUptime(snap.uptimeSeconds),
                    snap.perCorePercents.count,
                    viewModel.refreshIntervalSeconds
                ))
                .font(.system(size: 12.5))
                .foregroundStyle(CleanTheme.textSecondary)
            }
            Spacer()
            SecondaryOutlineButton(
                viewModel.isPaused ? L10n.t("继续监控") : L10n.t("暂停监控"),
                systemImage: viewModel.isPaused ? "play.fill" : "pause.fill"
            ) {
                viewModel.isPaused.toggle()
            }
        }
    }

    private func kpiGaugeRow(_ snap: SystemMetricsSnapshot) -> some View {
        LazyVGrid(columns: [
            GridItem(.flexible()), GridItem(.flexible()),
            GridItem(.flexible()), GridItem(.flexible())
        ], spacing: 12) {
            GlassCard(padding: 16) {
                MetricRingGauge(
                    title: L10n.t("处理器 CPU"),
                    valueText: String(format: "%.0f%%", snap.cpuTotalPercent),
                    subtitle: String(format: L10n.t("用户 %.0f%% · 系统 %.0f%%"), snap.cpuUserPercent, snap.cpuSystemPercent),
                    progress: snap.cpuTotalPercent / 100.0,
                    colors: [CleanTheme.violet, CleanTheme.indigo]
                )
                .frame(maxWidth: .infinity)
            }

            GlassCard(padding: 16) {
                MetricRingGauge(
                    title: L10n.t("内存占用"),
                    valueText: String(format: "%.0f%%", snap.memoryUsedPercent),
                    subtitle: "\(ByteFormatter.formatMemory(snap.memoryUsedBytes)) / \(ByteFormatter.formatMemory(snap.memoryTotalBytes))",
                    progress: snap.memoryUsedPercent / 100.0,
                    colors: [CleanTheme.cyan, CleanTheme.indigo]
                )
                .frame(maxWidth: .infinity)
            }

            GlassCard(padding: 16) {
                MetricRingGauge(
                    title: L10n.t("启动磁盘"),
                    valueText: String(format: "%.0f%%", snap.diskUsedPercent),
                    subtitle: L10n.f("可用 %@", ByteFormatter.format(snap.diskFreeBytes)),
                    progress: snap.diskUsedPercent / 100.0,
                    colors: snap.diskUsedPercent > 85 ? [CleanTheme.coral, CleanTheme.amber] : [CleanTheme.emerald, CleanTheme.cyan]
                )
                .frame(maxWidth: .infinity)
            }

            GlassCard(padding: 16) {
                let tempDisplay = snap.temperatureCelsius.map { String(format: "%.0f°C", $0) } ?? thermalLabel(snap.thermalState)
                let tempSub = snap.temperatureCelsius.map { String(format: "%.1f°C · %@", $0, thermalLabel(snap.thermalState)) } ?? thermalLabel(snap.thermalState)
                MetricRingGauge(
                    title: snap.batteryPresent ? L10n.t("电池与温度") : L10n.t("温度与电源"),
                    valueText: snap.batteryPresent ? "\(Int(snap.batteryPercent.rounded()))%" : tempDisplay,
                    subtitle: snap.batteryPresent
                        ? "\(snap.isCharging ? L10n.t("充电中") : L10n.t("电池供电")) · \(tempDisplay)"
                        : L10n.f("交流电源 · %@", tempSub),
                    progress: snap.batteryPresent ? snap.batteryPercent / 100.0 : min(1.0, (snap.temperatureCelsius ?? 40.0) / 100.0),
                    colors: snap.batteryPercent < 20 && snap.batteryPresent ? [CleanTheme.coral, CleanTheme.amber] : [CleanTheme.emerald, CleanTheme.violet]
                )
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func sparklineRow(_ snap: SystemMetricsSnapshot) -> some View {
        LazyVGrid(columns: [
            GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())
        ], spacing: 12) {
            SparklineCard(
                title: L10n.t("CPU 负载趋势"),
                value: String(format: "%.1f%%", snap.cpuTotalPercent),
                subtitle: L10n.f("每 %@ 秒采样", "\(viewModel.refreshIntervalSeconds)"),
                points: viewModel.cpuHistory,
                color: CleanTheme.violet,
                maxY: 100
            )
            SparklineCard(
                title: L10n.t("内存压力趋势"),
                value: ByteFormatter.formatMemory(snap.memoryUsedBytes),
                subtitle: L10n.f("联动内存 %@", ByteFormatter.formatMemory(snap.memoryWiredBytes)),
                points: viewModel.memoryHistory,
                color: CleanTheme.cyan,
                maxY: 100
            )
            SparklineCard(
                title: L10n.t("网络实时下载"),
                value: ByteFormatter.formatCompactRate(snap.networkRxBytesPerSec),
                subtitle: L10n.f("上传 ↑ %@", ByteFormatter.formatCompactRate(snap.networkTxBytesPerSec)),
                points: viewModel.netRxHistory,
                color: CleanTheme.emerald,
                maxY: nil
            )
        }
    }

    @ViewBuilder
    private func perCoreGrid(_ snap: SystemMetricsSnapshot) -> some View {
        if !snap.perCorePercents.isEmpty {
            GlassCard(padding: 16) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text(L10n.t("各核心实时负载"))
                            .font(.system(size: 14, weight: .bold))
                        Spacer()
                        Text(L10n.f("共 %@ 个逻辑核心", "\(snap.perCorePercents.count)"))
                            .font(.system(size: 11.5))
                            .foregroundStyle(CleanTheme.textMuted)
                    }

                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 10)], spacing: 10) {
                        ForEach(Array(snap.perCorePercents.enumerated()), id: \.offset) { idx, pct in
                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    Text(L10n.f("核心 %@", "\(idx)"))
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(CleanTheme.textSecondary)
                                    Spacer()
                                    Text(String(format: "%.0f%%", pct))
                                        .font(.system(size: 11, weight: .bold, design: .rounded))
                                        .monospacedDigit()
                                        .foregroundStyle(CleanTheme.textPrimary)
                                }
                                GeometryReader { g in
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(CleanTheme.trackBackground)
                                        Capsule()
                                            .fill(pct > 80 ? CleanTheme.coral : (pct > 50 ? CleanTheme.amber : CleanTheme.violet))
                                            .frame(width: max(2, g.size.width * CGFloat(min(1, pct / 100.0))))
                                    }
                                }
                                .frame(height: 5)
                            }
                            .padding(8)
                            .background(RoundedRectangle(cornerRadius: 8).fill(CleanTheme.surfaceElevated))
                        }
                    }
                }
            }
        }
    }

    private func processesCard(_ snap: SystemMetricsSnapshot) -> some View {
        let list = processSortByCPU ? snap.topCPUProcesses : snap.topMemoryProcesses
        return GlassCard(padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(L10n.t("高占用活跃进程"))
                        .font(.system(size: 14, weight: .bold))
                    Spacer()
                    Picker("", selection: $processSortByCPU) {
                        Text(L10n.t("按 CPU")).tag(true)
                        Text(L10n.t("按内存")).tag(false)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 180)
                }

                VStack(spacing: 0) {
                    ForEach(list.prefix(8)) { proc in
                        HStack {
                            Text(proc.name)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(CleanTheme.textPrimary)
                                .lineLimit(1)
                            Text("PID \(proc.pid)")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(CleanTheme.textMuted)
                            Spacer()
                            Text(String(format: "%.1f%% CPU", proc.cpuPercent))
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(proc.cpuPercent > 50 ? CleanTheme.amber : CleanTheme.violet)
                                .frame(width: 90, alignment: .trailing)
                            Text(ByteFormatter.formatMemory(proc.residentBytes))
                                .font(.system(size: 12, weight: .medium, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(CleanTheme.textSecondary)
                                .frame(width: 85, alignment: .trailing)
                        }
                        .padding(.vertical, 7)
                        if proc.id != list.prefix(8).last?.id {
                            Divider().overlay(CleanTheme.border.opacity(0.6))
                        }
                    }
                }
            }
        }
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
