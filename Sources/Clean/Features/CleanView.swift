import AppKit
import CleanCore
import SwiftUI

@MainActor
public final class CleanViewModel: ObservableObject {
    public enum Phase: Equatable {
        case idle
        case scanning
        case reviewReady
        case cleaning
        case completed
        case failed(String)
    }

    @Published public var phase: Phase = .idle
    @Published public var previewResult: CleanPreviewResult?
    @Published public var expandedCategories: Set<String> = []
    @Published public var consoleOutput: String = ""
    @Published public var isConsoleExpanded: Bool = false
    @Published public var externalVolumePath: String?
    @Published public var moveToTrash: Bool = true
    @Published public var lastFreedSummary: String?
    @Published public var showCleanConfirm: Bool = false
    @Published public var statusLine: String = "准备就绪，可扫描系统缓存、日志与无主残留文件。"

    private var scanTask: Task<Void, Never>?
    private var cleanTask: Task<Void, Never>?

    public init() {}

    public func scanMac(externalPath: String? = nil) {
        scanTask?.cancel()
        cleanTask?.cancel()

        externalVolumePath = externalPath
        phase = .scanning
        consoleOutput = ""
        lastFreedSummary = nil
        statusLine = externalPath == nil ? "正在扫描用户与开发者缓存..." : "正在扫描外接存储卷..."

        scanTask = Task {
            do {
                let parsed = try await NativeCleanerEngine.shared.scan(
                    externalVolumePath: externalPath
                ) { [weak self] chunk in
                    Task { @MainActor in
                        guard let self else { return }
                        self.consoleOutput += chunk
                        if let last = chunk.split(separator: "\n").last {
                            self.statusLine = String(last).trimmingCharacters(in: .whitespaces)
                        }
                    }
                }
                guard !Task.isCancelled else { return }

                previewResult = parsed
                expandedCategories = Set(parsed.categories.prefix(3).map(\.id))
                phase = .reviewReady
                statusLine = parsed.categories.isEmpty
                    ? "你的 Mac 非常干净，暂无需要清理的垃圾！"
                    : "在 \(parsed.categories.count) 个分类中共发现 \(ByteFormatter.format(parsed.totalBytes)) 可释放空间。"
            } catch is CancellationError {
                phase = .idle
                statusLine = "已取消扫描。"
            } catch {
                phase = .failed(error.localizedDescription)
                isConsoleExpanded = true
            }
        }
    }

    public func executeClean() {
        guard let result = previewResult else { return }
        cleanTask?.cancel()

        phase = .cleaning
        consoleOutput = ""
        statusLine = moveToTrash ? "正在将选中缓存与残留移至废纸篓..." : "正在直接删除选中缓存与残留..."

        let allItems = result.categories.flatMap(\.items)
        let useTrash = moveToTrash

        cleanTask = Task {
            let execution = await NativeCleanerEngine.shared.clean(
                items: allItems,
                moveToTrash: useTrash
            ) { [weak self] chunk in
                Task { @MainActor in
                    self?.consoleOutput += chunk
                }
            }
            guard !Task.isCancelled else { return }

            if execution.failedItems.isEmpty || execution.trashedCount + execution.removedCount > 0 {
                let count = execution.trashedCount + execution.removedCount
                if execution.failedItems.isEmpty {
                    lastFreedSummary = "已清理 \(count) 项，释放约 \(ByteFormatter.format(execution.freedBytes))"
                } else {
                    lastFreedSummary = "已清理 \(count) 项（\(execution.failedItems.count) 项未移除），释放约 \(ByteFormatter.format(execution.freedBytes))"
                    isConsoleExpanded = true
                }
                phase = .completed
                statusLine = lastFreedSummary ?? "清理完成"
            } else {
                phase = .failed(execution.failedItems.first?.reason ?? "未能清理任何项目")
                isConsoleExpanded = true
            }
        }
    }

    public func cancelCurrentOperation() {
        scanTask?.cancel()
        scanTask = nil
        cleanTask?.cancel()
        cleanTask = nil
        phase = .idle
        statusLine = "已取消当前操作。"
    }

    public func addToWhitelist(item: CleanItem, appState: AppState) {
        do {
            try ConfigStore.shared.addCleanWhitelistPattern(item.path)
            if let current = previewResult {
                let updatedCategories: [CleanCategory] = current.categories.compactMap { category in
                    let remaining = category.items.filter { $0.path != item.path }
                    guard !remaining.isEmpty else { return nil }
                    return CleanCategory(name: category.name, items: remaining, safetyLevel: category.safetyLevel)
                }
                let updatedBytes = updatedCategories.reduce(0) { $0 + $1.totalBytes }
                let updatedCount = updatedCategories.reduce(0) { $0 + $1.items.count }
                previewResult = CleanPreviewResult(
                    categories: updatedCategories,
                    totalBytes: updatedBytes,
                    totalItems: updatedCount,
                    rawOutput: current.rawOutput
                )
                statusLine = updatedCategories.isEmpty
                    ? "所有项目均已在白名单保护中。"
                    : "在 \(updatedCategories.count) 个分类中共发现 \(ByteFormatter.format(updatedBytes)) 可释放空间。"
            }
            appState.showToast("已将「\(item.displayName)」加入 Clean 保护白名单")
        } catch {
            appState.showToast("更新白名单失败：\(error.localizedDescription)", isError: true)
        }
    }
}

public struct CleanView: View {
    @ObservedObject var viewModel: CleanViewModel
    @EnvironmentObject var appState: AppState

    public init(viewModel: CleanViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    heroHeader
                    bodyContent
                }
                .padding(24)
            }

            CollapsibleConsoleDrawer(
                title: "清理日志输出",
                output: viewModel.consoleOutput,
                isExpanded: $viewModel.isConsoleExpanded,
                onClear: { viewModel.consoleOutput = "" }
            )
            .padding(.horizontal, 24)
            .padding(.bottom, 16)
        }
        .confirmationDialog(
            "确认清理 Mac 缓存与残留垃圾？",
            isPresented: $viewModel.showCleanConfirm,
            titleVisibility: .visible
        ) {
            Button(viewModel.moveToTrash ? "移至废纸篓" : "立即永久删除", role: .destructive) {
                viewModel.executeClean()
            }
            Button("取消", role: .cancel) {}
        } message: {
            if let result = viewModel.previewResult {
                Text("Clean 将\(viewModel.moveToTrash ? "移至废纸篓" : "直接删除")共 \(result.categories.count) 个分类，预计释放约 \(ByteFormatter.format(result.totalBytes))。白名单保护路径不会被删除。")
            } else {
                Text("Clean 将执行原生深度清理，白名单保护路径不会被删除。")
            }
        }
    }

    private var heroHeader: some View {
        GlassCard(padding: 20) {
            HStack(spacing: 20) {
                CelestialOrbView(
                    systemImage: heroIcon,
                    isAnimating: viewModel.phase == .scanning || viewModel.phase == .cleaning,
                    accent: heroAccent
                )

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text("智能深度清理")
                            .font(.system(size: 21, weight: .bold, design: .rounded))
                            .foregroundStyle(MoleTheme.textPrimary)
                        if let ext = viewModel.externalVolumePath {
                            StatusPill(URL(fileURLWithPath: ext).lastPathComponent, color: MoleTheme.cyan)
                        }
                    }

                    Text(viewModel.statusLine)
                        .font(.system(size: 13))
                        .foregroundStyle(MoleTheme.textSecondary)
                        .lineLimit(2)

                    if case .reviewReady = viewModel.phase, let result = viewModel.previewResult {
                        HStack(spacing: 16) {
                            Label(ByteFormatter.format(result.totalBytes), systemImage: "internaldrive")
                                .font(.system(size: 14, weight: .bold, design: .rounded))
                                .foregroundStyle(MoleTheme.emerald)
                            Label("\(result.categories.count) 个分类", systemImage: "square.stack.3d.up")
                                .font(.system(size: 12.5))
                                .foregroundStyle(MoleTheme.textSecondary)
                            Label("\(result.totalItems) 项", systemImage: "doc.on.doc")
                                .font(.system(size: 12.5))
                                .foregroundStyle(MoleTheme.textSecondary)
                        }
                        .padding(.top, 2)
                    } else if case .completed = viewModel.phase, let summary = viewModel.lastFreedSummary {
                        Text(summary)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(MoleTheme.emerald)
                            .padding(.top, 2)
                    }
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 8) {
                    HStack(spacing: 8) {
                        if viewModel.phase == .scanning || viewModel.phase == .cleaning {
                            SecondaryOutlineButton("取消", systemImage: "xmark") {
                                viewModel.cancelCurrentOperation()
                            }
                        }

                        SecondaryOutlineButton(
                            "外接磁盘...",
                            systemImage: "externaldrive",
                            isDisabled: viewModel.phase == .scanning || viewModel.phase == .cleaning
                        ) {
                            chooseExternalVolume()
                        }

                        PrimaryGradientButton(
                            viewModel.phase == .scanning ? "扫描中..." : "扫描 Mac",
                            systemImage: "sparkle.magnifyingglass",
                            isLoading: viewModel.phase == .scanning,
                            isDisabled: viewModel.phase == .cleaning
                        ) {
                            viewModel.scanMac(externalPath: viewModel.externalVolumePath)
                        }

                        if case .reviewReady = viewModel.phase,
                           let result = viewModel.previewResult,
                           !result.categories.isEmpty {
                            PrimaryGradientButton(
                                "立即清理",
                                systemImage: "sparkles",
                                isLoading: viewModel.phase == .cleaning
                            ) {
                                viewModel.showCleanConfirm = true
                            }
                        }
                    }
                    .fixedSize(horizontal: true, vertical: false)

                    Toggle("移至废纸篓（可恢复）", isOn: $viewModel.moveToTrash)
                        .toggleStyle(.checkbox)
                        .font(.system(size: 11.5))
                        .foregroundStyle(MoleTheme.textMuted)
                }
            }
        }
    }

    @ViewBuilder
    private var bodyContent: some View {
        switch viewModel.phase {
        case .idle:
            idleGuidanceCard
        case .scanning, .cleaning:
            GlassCard(padding: 28) {
                VStack(spacing: 14) {
                    ProgressView()
                        .controlSize(.large)
                        .tint(MoleTheme.violet)
                    Text(viewModel.phase == .scanning ? "正在分析应用缓存、浏览器残留与构建产物..." : "正在安全清理选中项目...")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(MoleTheme.textPrimary)
                    Text("Clean 会先完成完整预览扫描再展示结果，确保删除前每一项路径都清晰可核对。")
                        .font(.system(size: 12.5))
                        .foregroundStyle(MoleTheme.textSecondary)
                }
                .frame(maxWidth: .infinity)
            }
        case .reviewReady:
            if let result = viewModel.previewResult {
                if result.categories.isEmpty {
                    GlassCard(padding: 28) {
                        VStack(spacing: 10) {
                            Image(systemName: "checkmark.seal.fill")
                                .font(.system(size: 34))
                                .foregroundStyle(MoleTheme.emerald)
                            Text("未检测到可清理垃圾")
                                .font(.system(size: 15, weight: .bold))
                            Text("已扫描路径均已保持整洁或处于白名单保护中。")
                                .font(.system(size: 12.5))
                                .foregroundStyle(MoleTheme.textSecondary)
                        }
                        .frame(maxWidth: .infinity)
                    }
                } else {
                    LazyVStack(spacing: 12) {
                        ForEach(result.categories) { category in
                            categoryCard(category)
                        }
                    }
                }
            }
        case .completed:
            GlassCard(padding: 28) {
                VStack(spacing: 12) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 40))
                        .foregroundStyle(MoleTheme.emerald)
                    Text("Mac 深度清理完成")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(MoleTheme.textPrimary)
                    Text(viewModel.lastFreedSummary ?? "用户缓存与临时文件已清理完成。")
                        .font(.system(size: 13))
                        .foregroundStyle(MoleTheme.textSecondary)
                    PrimaryGradientButton("重新扫描", systemImage: "arrow.clockwise") {
                        viewModel.scanMac()
                    }
                    .padding(.top, 4)
                }
                .frame(maxWidth: .infinity)
            }
        case .failed(let message):
            GlassCard(padding: 20) {
                HStack(spacing: 14) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 24))
                        .foregroundStyle(MoleTheme.coral)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("清理过程遇到问题")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(MoleTheme.textPrimary)
                        Text(message)
                            .font(.system(size: 12.5))
                            .foregroundStyle(MoleTheme.textSecondary)
                    }
                    Spacer()
                    SecondaryOutlineButton("重新扫描", systemImage: "arrow.clockwise") {
                        viewModel.scanMac(externalPath: viewModel.externalVolumePath)
                    }
                }
            }
        }
    }

    private var idleGuidanceCard: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
            infoCard(
                icon: "checkmark.shield.fill",
                color: MoleTheme.emerald,
                title: "先预览、再清理",
                body: "原生安全扫描会先检测缓存、日志与浏览器残留并生成可核对清单，默认移至废纸篓，确认后再清理。"
            )
            infoCard(
                icon: "hammer.fill",
                color: MoleTheme.violet,
                title: "开发者缓存识别",
                body: "智能识别 Xcode DerivedData、Homebrew、npm、pnpm、Cargo、uv 及 Docker 构建缓存。"
            )
            infoCard(
                icon: "lock.doc.fill",
                color: MoleTheme.cyan,
                title: "原生白名单保护",
                body: "任意项目均可一键加入保护白名单，保存在本地应用支持目录中，后续扫描自动跳过。"
            )
        }
    }

    private func infoCard(icon: String, color: Color, title: String, body: String) -> some View {
        GlassCard(padding: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 20))
                    .foregroundStyle(color)
                Text(title)
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(MoleTheme.textPrimary)
                Text(body)
                    .font(.system(size: 12))
                    .foregroundStyle(MoleTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func categoryCard(_ category: CleanCategory) -> some View {
        let isExpanded = viewModel.expandedCategories.contains(category.id)
        return GlassCard(padding: 0) {
            VStack(spacing: 0) {
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        if isExpanded {
                            viewModel.expandedCategories.remove(category.id)
                        } else {
                            viewModel.expandedCategories.insert(category.id)
                        }
                    }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(MoleTheme.textMuted)
                            .frame(width: 14)

                        Text(category.name)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(MoleTheme.textPrimary)

                        StatusPill(category.safetyLevel.label, color: safetyColor(category.safetyLevel))

                        Text("\(category.items.count) 项")
                            .font(.system(size: 12))
                            .foregroundStyle(MoleTheme.textMuted)

                        Spacer()

                        Text(ByteFormatter.format(category.totalBytes))
                            .font(.system(size: 13.5, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(MoleTheme.textPrimary)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 13)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if isExpanded {
                    Divider().overlay(MoleTheme.border)
                    VStack(spacing: 0) {
                        ForEach(category.items) { item in
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.displayName)
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundStyle(MoleTheme.textPrimary)
                                    Text(item.path)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(MoleTheme.textMuted)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                                Spacer()
                                if let note = item.note {
                                    Text(note)
                                        .font(.system(size: 11))
                                        .foregroundStyle(MoleTheme.textSecondary)
                                }
                                Text(item.sizeDisplay)
                                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(MoleTheme.textSecondary)
                                    .frame(minWidth: 68, alignment: .trailing)

                                Button {
                                    viewModel.addToWhitelist(item: item, appState: appState)
                                } label: {
                                    Image(systemName: "shield.lefthalf.filled")
                                        .font(.system(size: 12))
                                        .foregroundStyle(MoleTheme.textMuted)
                                }
                                .buttonStyle(.plain)
                                .help("加入 Clean 保护白名单")
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            if item.id != category.items.last?.id {
                                Divider().overlay(MoleTheme.border.opacity(0.6)).padding(.leading, 16)
                            }
                        }
                    }
                    .background(MoleTheme.expandedBackground)
                }
            }
        }
    }

    private var heroIcon: String {
        switch viewModel.phase {
        case .completed: return "checkmark.seal.fill"
        case .failed: return "exclamationmark.triangle"
        default: return "sparkles"
        }
    }

    private var heroAccent: Color {
        switch viewModel.phase {
        case .completed: return MoleTheme.emerald
        case .failed: return MoleTheme.coral
        default: return MoleTheme.violet
        }
    }

    private func safetyColor(_ level: SafetyLevel) -> Color {
        switch level {
        case .safe: return MoleTheme.emerald
        case .review: return MoleTheme.amber
        case .devCache: return MoleTheme.cyan
        }
    }

    private func chooseExternalVolume() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: "/Volumes")
        panel.prompt = "扫描此卷"
        if panel.runModal() == .OK, let url = panel.url {
            viewModel.scanMac(externalPath: url.path)
        }
    }
}
