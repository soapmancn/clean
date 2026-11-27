import AppKit
import MoleUICore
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
    @Published public var lastFreedSummary: String?
    @Published public var showCleanConfirm: Bool = false
    @Published public var statusLine: String = "准备就绪，可扫描系统缓存、日志与无主残留文件。"

    public init() {}

    public func scanMac(externalPath: String? = nil) {
        externalVolumePath = externalPath
        phase = .scanning
        consoleOutput = ""
        lastFreedSummary = nil
        statusLine = externalPath == nil ? "正在扫描用户与开发者缓存..." : "正在扫描外接存储卷..."

        Task {
            var args = ["clean", "--dry-run"]
            if let externalPath {
                args.append(contentsOf: ["--external", externalPath])
            }
            do {
                let result = try await MoleCLIRunner.shared.run(arguments: args) { [weak self] chunk in
                    Task { @MainActor in
                        self?.consoleOutput += chunk
                        if let last = chunk.split(separator: "\n").last {
                            self?.statusLine = String(last).trimmingCharacters(in: .whitespaces)
                        }
                    }
                }
                let combined = ANSIStripper.strip(result.combinedOutput)
                if consoleOutput.isEmpty { consoleOutput = combined }

                let previewURL = ConfigStore.shared.cleanPreviewFileURL
                let parsed: CleanPreviewResult
                if result.exitCode == 0,
                   let fileText = try? String(contentsOf: previewURL, encoding: .utf8),
                   !fileText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    parsed = CleanPreviewParser.parse(
                        previewFileContent: fileText,
                        rawOutput: combined,
                        previewFilePath: previewURL.path
                    )
                } else if result.exitCode == 0 {
                    parsed = CleanPreviewParser.parse(stdout: combined, previewFilePath: nil)
                } else {
                    phase = .failed(extractFailureReason(from: combined, exitCode: result.exitCode))
                    isConsoleExpanded = true
                    return
                }

                previewResult = parsed
                expandedCategories = Set(parsed.categories.prefix(3).map(\.id))
                phase = .reviewReady
                statusLine = parsed.categories.isEmpty
                    ? "你的 Mac 非常干净，暂无需要清理的垃圾！"
                    : "在 \(parsed.categories.count) 个分类中共发现 \(ByteFormatter.format(parsed.totalBytes)) 可释放空间。"
            } catch {
                phase = .failed(error.localizedDescription)
                isConsoleExpanded = true
            }
        }
    }

    public func executeClean() {
        phase = .cleaning
        consoleOutput = ""
        statusLine = "正在安全清理缓存与残留项目..."

        Task {
            var args = ["clean"]
            if let externalVolumePath {
                args.append(contentsOf: ["--external", externalVolumePath])
            }
            do {
                let beforeBytes = previewResult?.totalBytes ?? 0
                let result = try await MoleCLIRunner.shared.run(arguments: args) { [weak self] chunk in
                    Task { @MainActor in
                        self?.consoleOutput += chunk
                    }
                }
                let combined = ANSIStripper.strip(result.combinedOutput)
                if consoleOutput.isEmpty { consoleOutput = combined }

                if result.exitCode == 0 {
                    lastFreedSummary = extractFreedSummary(from: combined) ?? (beforeBytes > 0 ? "已释放约 \(ByteFormatter.format(beforeBytes)) 空间" : "清理完成")
                    phase = .completed
                    statusLine = lastFreedSummary ?? "清理完成"
                } else {
                    phase = .failed(extractFailureReason(from: combined, exitCode: result.exitCode))
                    isConsoleExpanded = true
                }
            } catch {
                phase = .failed(error.localizedDescription)
                isConsoleExpanded = true
            }
        }
    }

    public func addToWhitelist(item: CleanItem, appState: AppState) {
        do {
            try ConfigStore.shared.addCleanWhitelistPattern(item.path)
            appState.showToast("已将「\(item.displayName)」加入 Mole 保护白名单")
        } catch {
            appState.showToast("更新白名单失败：\(error.localizedDescription)", isError: true)
        }
    }

    public func openAdminCleanInTerminal() {
        let cmd = externalVolumePath.map { "mo clean --external \"\($0)\"" } ?? "mo clean"
        MoleCLIRunner.openInTerminal(command: cmd)
    }

    private func extractFreedSummary(from output: String) -> String? {
        for line in output.components(separatedBy: .newlines).reversed() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.localizedCaseInsensitiveContains("Space freed") ||
                trimmed.localizedCaseInsensitiveContains("freed") ||
                trimmed.localizedCaseInsensitiveContains("Cleanup complete") {
                return trimmed
            }
        }
        return nil
    }

    private func extractFailureReason(from output: String, exitCode: Int32) -> String {
        let lines = output
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return lines.last ?? "mo clean 退出状态码为 \(exitCode)"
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
            Button("立即清理", role: .destructive) {
                viewModel.executeClean()
            }
            Button("取消", role: .cancel) {}
        } message: {
            if let result = viewModel.previewResult {
                Text("Mole 将清理共 \(result.categories.count) 个分类，预计释放约 \(ByteFormatter.format(result.totalBytes))。白名单保护路径不会被删除。")
            } else {
                Text("Mole 将执行用户级深度清理，白名单保护路径不会被删除。")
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

                    Button {
                        viewModel.openAdminCleanInTerminal()
                    } label: {
                        Label("在终端以管理员权限（sudo）运行", systemImage: "terminal")
                            .font(.system(size: 11.5))
                            .foregroundStyle(MoleTheme.textMuted)
                    }
                    .buttonStyle(.plain)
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
                    Text("Mole 会先完成完整预览扫描再展示结果，确保删除前每一项路径都清晰可核对。")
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
                    SecondaryOutlineButton("在终端中运行", systemImage: "terminal") {
                        viewModel.openAdminCleanInTerminal()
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
                body: "Dry-Run 预览模式会先检测缓存、日志与浏览器残留并生成可核对清单，确认后再执行删除。"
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
                title: "原生白名单同步",
                body: "任意项目均可一键加入保护，直接同步写入 ~/.config/mole/whitelist，后续自动跳过。"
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
                                .help("加入 ~/.config/mole/whitelist 保护白名单")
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
