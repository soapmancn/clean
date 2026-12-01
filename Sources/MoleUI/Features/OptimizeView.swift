import MoleUICore
import SwiftUI

@MainActor
public final class OptimizeViewModel: ObservableObject {
    @Published public var tasks: [OptimizeTask] = OptimizeTask.defaultCatalog
    @Published public var selectedCategory: OptimizeTaskCategory = .all
    @Published public var isRunning: Bool = false
    @Published public var isDryRun: Bool = false
    @Published public var consoleOutput: String = ""
    @Published public var isConsoleExpanded: Bool = false
    @Published public var summaryLine: String?

    public init() {
        syncWhitelistState()
    }

    public var filteredTasks: [OptimizeTask] {
        if selectedCategory == .all { return tasks }
        return tasks.filter { $0.category == selectedCategory }
    }

    public func syncWhitelistState() {
        let disabled = ConfigStore.shared.loadOptimizeWhitelist()
        for i in tasks.indices {
            tasks[i].isEnabled = !disabled.contains(tasks[i].id)
        }
    }

    public func toggleTask(_ taskID: String, enabled: Bool, appState: AppState) {
        if let idx = tasks.firstIndex(where: { $0.id == taskID }) {
            tasks[idx].isEnabled = enabled
        }
        let disabledIDs = Set(tasks.filter { !$0.isEnabled }.map(\.id))
        do {
            try ConfigStore.shared.saveOptimizeWhitelist(disabledIDs)
        } catch {
            appState.showToast("保存优化白名单失败：\(error.localizedDescription)", isError: true)
        }
    }

    public func runOptimize(dryRun: Bool, appState: AppState) {
        isRunning = true
        isDryRun = dryRun
        consoleOutput = ""
        summaryLine = nil

        for i in tasks.indices {
            tasks[i].status = tasks[i].isEnabled ? .running : .skipped
            tasks[i].detail = tasks[i].isEnabled ? nil : "已在优化白名单中禁用"
        }

        Task {
            let args = dryRun ? ["optimize", "--dry-run"] : ["optimize"]
            do {
                let result = try await MoleCLIRunner.shared.run(arguments: args) { [weak self] chunk in
                    Task { @MainActor in
                        guard let self else { return }
                        self.consoleOutput += chunk
                        var updated = self.tasks
                        OptimizeOutputParser.apply(output: self.consoleOutput, to: &updated)
                        self.tasks = updated
                    }
                }
                let combined = ANSIStripper.strip(result.combinedOutput)
                if consoleOutput.isEmpty { consoleOutput = combined }
                var updated = tasks
                OptimizeOutputParser.apply(output: combined, to: &updated)
                for i in updated.indices where updated[i].status == .running {
                    updated[i].status = updated[i].isEnabled ? .unchanged : .skipped
                }
                tasks = updated

                let appliedCount = updated.filter { $0.status == .applied }.count
                let failedCount = updated.filter { $0.status == .failed }.count
                summaryLine = dryRun
                    ? "预览完成：共有 \(appliedCount) 项任务将执行优化。"
                    : "系统优化完成：已执行 \(appliedCount) 项，失败 \(failedCount) 项。"
                appState.showToast(summaryLine ?? "优化完成", isError: failedCount > 0)
            } catch {
                isConsoleExpanded = true
                appState.showToast(error.localizedDescription, isError: true)
            }
            isRunning = false
        }
    }

    public func openInTerminal() {
        MoleCLIRunner.openInTerminal(command: "mo optimize")
    }
}

public struct OptimizeView: View {
    @ObservedObject var viewModel: OptimizeViewModel
    @EnvironmentObject var appState: AppState

    public init(viewModel: OptimizeViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    headerCard
                    categoryFilterBar
                    taskGrid
                }
                .padding(24)
            }

            CollapsibleConsoleDrawer(
                title: "优化日志输出",
                output: viewModel.consoleOutput,
                isExpanded: $viewModel.isConsoleExpanded,
                onClear: { viewModel.consoleOutput = "" }
            )
            .padding(.horizontal, 24)
            .padding(.bottom, 16)
        }
    }

    private var headerCard: some View {
        GlassCard(padding: 20) {
            HStack(spacing: 18) {
                CelestialOrbView(
                    systemImage: "bolt.shield.fill",
                    isAnimating: viewModel.isRunning,
                    accent: MoleTheme.cyan
                )

                VStack(alignment: .leading, spacing: 6) {
                    Text("系统优化与维护")
                        .font(.system(size: 21, weight: .bold, design: .rounded))
                        .foregroundStyle(MoleTheme.textPrimary)

                    Text("内置 19 项安全维护例程，涵盖快速查看缓存、DNS 刷新、SQLite 压缩、聚焦索引与权限修复。")
                        .font(.system(size: 13))
                        .foregroundStyle(MoleTheme.textSecondary)

                    OptimizeHealthStripView(monitor: appState.systemMonitor)

                    if let summary = viewModel.summaryLine {
                        Text(summary)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(MoleTheme.emerald)
                    }
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 8) {
                    HStack(spacing: 10) {
                        SecondaryOutlineButton("预览 (--dry-run)", systemImage: "eye", isDisabled: viewModel.isRunning) {
                            viewModel.runOptimize(dryRun: true, appState: appState)
                        }
                        PrimaryGradientButton(
                            viewModel.isRunning ? "执行中..." : "立即优化",
                            systemImage: "bolt.fill",
                            isLoading: viewModel.isRunning
                        ) {
                            viewModel.runOptimize(dryRun: false, appState: appState)
                        }
                    }

                    Button {
                        viewModel.openInTerminal()
                    } label: {
                        Label("在终端运行含 sudo 的完整优化", systemImage: "terminal")
                            .font(.system(size: 11.5))
                            .foregroundStyle(MoleTheme.textMuted)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var categoryFilterBar: some View {
        HStack(spacing: 8) {
            ForEach(OptimizeTaskCategory.allCases, id: \.rawValue) { cat in
                let active = viewModel.selectedCategory == cat
                Button {
                    viewModel.selectedCategory = cat
                } label: {
                    Text(cat.rawValue)
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .foregroundStyle(active ? MoleTheme.accentForeground : MoleTheme.textSecondary)
                        .background(
                            Capsule()
                                .fill(active ? AnyShapeStyle(MoleTheme.accentGradient) : AnyShapeStyle(MoleTheme.surface))
                                .overlay(Capsule().strokeBorder(MoleTheme.border, lineWidth: active ? 0 : 1))
                        )
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
    }

    private var taskGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
            ForEach(viewModel.filteredTasks) { task in
                GlassCard(padding: 14) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: task.systemImage)
                                .font(.system(size: 16))
                                .foregroundStyle(MoleTheme.violet)
                                .frame(width: 28, height: 28)
                                .background(RoundedRectangle(cornerRadius: 7).fill(MoleTheme.violet.opacity(0.14)))

                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(task.title)
                                        .font(.system(size: 13.5, weight: .bold))
                                        .foregroundStyle(MoleTheme.textPrimary)
                                    if task.requiresSudo {
                                        StatusPill("需 sudo", color: MoleTheme.amber)
                                    }
                                }
                                Text(task.description)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(MoleTheme.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer()

                            Toggle("", isOn: Binding(
                                get: { task.isEnabled },
                                set: { viewModel.toggleTask(task.id, enabled: $0, appState: appState) }
                            ))
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                        }

                        HStack {
                            StatusPill(task.status.label, color: outcomeColor(task.status))
                            if let detail = task.detail {
                                Text(detail)
                                    .font(.system(size: 11))
                                    .foregroundStyle(MoleTheme.textMuted)
                                    .lineLimit(1)
                            }
                            Spacer()
                        }
                    }
                }
                .opacity(task.isEnabled ? 1.0 : 0.62)
            }
        }
    }

    private func outcomeColor(_ status: OptimizeOutcome) -> Color {
        switch status {
        case .idle: return MoleTheme.textMuted
        case .running: return MoleTheme.cyan
        case .applied, .unchanged: return MoleTheme.emerald
        case .skipped: return MoleTheme.textSecondary
        case .unavailable, .attention: return MoleTheme.amber
        case .failed: return MoleTheme.coral
        }
    }
}

@MainActor
private struct OptimizeHealthStripView: View {
    @ObservedObject var monitor: SystemMonitorViewModel

    var body: some View {
        let snap = monitor.snapshot
        HStack(spacing: 14) {
            Label("内存 \(ByteFormatter.formatMemory(snap.memoryUsedBytes)) / \(ByteFormatter.formatMemory(snap.memoryTotalBytes))", systemImage: "memorychip")
            Label("可用空间 \(ByteFormatter.format(snap.diskFreeBytes))", systemImage: "internaldrive")
            Label("已运行 \(ByteFormatter.formatUptime(snap.uptimeSeconds))", systemImage: "clock")
        }
        .font(.system(size: 11.5, weight: .medium))
        .foregroundStyle(MoleTheme.textMuted)
        .padding(.top, 2)
    }
}
