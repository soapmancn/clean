import AppKit
import MoleUICore
import SwiftUI

@MainActor
public final class ToolsViewModel: ObservableObject {
    public enum SubTool: String, CaseIterable, Identifiable {
        case purge = "项目构建清理"
        case installers = "安装包清理"
        case slim = "应用架构瘦身"

        public var id: String { rawValue }
    }

    @Published public var activeTool: SubTool = .purge
    @Published public var purgeRoots: [String] = []
    @Published public var purgeCandidates: [PurgeCandidate] = []
    @Published public var installerCandidates: [InstallerCandidate] = []
    @Published public var slimCandidates: [SlimCandidate] = []
    @Published public var isScanning: Bool = false
    @Published public var statusMessage: String?
    @Published public var showConfirmTrash: Bool = false

    public init() {
        reloadPurgeRoots()
    }

    public func reloadPurgeRoots() {
        purgeRoots = ToolsScanner.defaultPurgeRoots()
    }

    public func addPurgeRoot(_ path: String, appState: AppState) {
        var current = ConfigStore.shared.loadPurgePaths()
        if current.isEmpty {
            current = purgeRoots
        }
        if !current.contains(path) {
            current.append(path)
            do {
                try ConfigStore.shared.savePurgePaths(current)
                reloadPurgeRoots()
            } catch {
                appState.showToast("保存项目扫描路径失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    public func scanPurge() {
        isScanning = true
        statusMessage = "正在扫描开发目录中的 node_modules、target、.build、venv 等构建产物..."
        let roots = purgeRoots
        Task {
            let results = await Task.detached(priority: .utility) {
                ToolsScanner.scanPurgeProjects(roots: roots)
            }.value
            purgeCandidates = results
            isScanning = false
            statusMessage = results.isEmpty
                ? "在已配置目录中未发现大型构建产物。"
                : "共发现 \(results.count) 个可清理的项目构建目录。"
        }
    }

    public func scanInstallers() {
        isScanning = true
        statusMessage = "正在扫描下载、桌面、邮件附件与 Homebrew 缓存目录..."
        Task {
            let results = await Task.detached(priority: .utility) {
                ToolsScanner.scanInstallers()
            }.value
            installerCandidates = results
            isScanning = false
            statusMessage = results.isEmpty
                ? "未发现残留的 .dmg、.pkg、.iso 或 .xip 安装包。"
                : "共发现 \(results.count) 个安装包文件。"
        }
    }

    public func scanSlim() {
        isScanning = true
        statusMessage = "正在调用 `mo slim --dry-run` 检测通用二进制应用..."
        Task {
            do {
                let result = try await MoleCLIRunner.shared.run(arguments: ["slim", "--dry-run"])
                let parsed = SlimOutputParser.parse(output: result.combinedOutput)
                slimCandidates = parsed
                statusMessage = parsed.isEmpty
                    ? "未检测到可移除 Intel 架构代码的应用。"
                    : "共发现 \(parsed.count) 个包含可移除 x86_64 代码的通用应用。"
            } catch {
                statusMessage = error.localizedDescription
            }
            isScanning = false
        }
    }

    public var selectedPurgeTotalBytes: Int64 {
        purgeCandidates.filter(\.isSelected).reduce(0) { $0 + $1.sizeBytes }
    }

    public var selectedInstallerTotalBytes: Int64 {
        installerCandidates.filter(\.isSelected).reduce(0) { $0 + $1.sizeBytes }
    }

    public func trashSelected(appState: AppState) {
        let paths: [String]
        switch activeTool {
        case .purge:
            paths = purgeCandidates.filter(\.isSelected).map(\.path)
        case .installers:
            paths = installerCandidates.filter(\.isSelected).map(\.path)
        case .slim:
            return
        }
        guard !paths.isEmpty else { return }

        let outcome = ToolsScanner.trashItems(at: paths)
        if outcome.trashed > 0 {
            appState.showToast("已将 \(outcome.trashed) 项移至废纸篓（\(ByteFormatter.format(outcome.freedBytes))）")
        } else if let firstErr = outcome.errors.first {
            appState.showToast(firstErr, isError: true)
        }

        if activeTool == .purge {
            scanPurge()
        } else if activeTool == .installers {
            scanInstallers()
        }
    }

    public func runSlimInTerminal() {
        MoleCLIRunner.openInTerminal(command: "mo slim")
    }
}

public struct ToolsView: View {
    @ObservedObject var viewModel: ToolsViewModel
    @EnvironmentObject var appState: AppState

    public init(viewModel: ToolsViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                headerCard
                switch viewModel.activeTool {
                case .purge: purgeSection
                case .installers: installersSection
                case .slim: slimSection
                }
            }
            .padding(24)
        }
        .confirmationDialog(
            "确认将选中项移至废纸篓？",
            isPresented: $viewModel.showConfirmTrash,
            titleVisibility: .visible
        ) {
            Button("移至废纸篓", role: .destructive) {
                viewModel.trashSelected(appState: appState)
            }
            Button("取消", role: .cancel) {}
        } message: {
            let bytes = viewModel.activeTool == .purge ? viewModel.selectedPurgeTotalBytes : viewModel.selectedInstallerTotalBytes
            Text("选中项目（共 \(ByteFormatter.format(bytes))）将被移入 macOS 废纸篓，必要时仍可还原。")
        }
    }

    private var headerCard: some View {
        GlassCard(padding: 18) {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("进阶清理工具")
                        .font(.system(size: 21, weight: .bold, design: .rounded))
                    Text(viewModel.statusMessage ?? "清理项目构建依赖产物、扫描遗留安装包，或在 Apple Silicon 上为通用应用瘦身。")
                        .font(.system(size: 12.5))
                        .foregroundStyle(MoleTheme.textSecondary)
                }
                Spacer()
                Picker("", selection: $viewModel.activeTool) {
                    ForEach(ToolsViewModel.SubTool.allCases) { tool in
                        Text(tool.rawValue).tag(tool)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 340)
            }
        }
    }

    private var purgeSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            GlassCard(padding: 14) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("扫描根目录（~/.config/mole/purge_paths）")
                            .font(.system(size: 12.5, weight: .bold))
                        Text(viewModel.purgeRoots.isEmpty ? "尚未配置扫描目录。" : viewModel.purgeRoots.joined(separator: " · "))
                            .font(.system(size: 11.5))
                            .foregroundStyle(MoleTheme.textSecondary)
                            .lineLimit(2)
                    }
                    Spacer()
                    SecondaryOutlineButton("添加目录...", systemImage: "folder.badge.plus") {
                        pickPurgeFolder()
                    }
                    PrimaryGradientButton(
                        viewModel.isScanning ? "扫描中..." : "扫描项目",
                        systemImage: "magnifyingglass",
                        isLoading: viewModel.isScanning
                    ) {
                        viewModel.scanPurge()
                    }
                }
            }

            if !viewModel.purgeCandidates.isEmpty {
                GlassCard(padding: 14) {
                    VStack(spacing: 10) {
                        HStack {
                            Text("共 \(viewModel.purgeCandidates.count) 个构建产物目录")
                                .font(.system(size: 13.5, weight: .bold))
                            Spacer()
                            Text("已选：\(ByteFormatter.format(viewModel.selectedPurgeTotalBytes))")
                                .font(.system(size: 13, weight: .bold, design: .rounded))
                                .foregroundStyle(MoleTheme.emerald)
                            PrimaryGradientButton("移至废纸篓", systemImage: "trash", isDisabled: viewModel.selectedPurgeTotalBytes == 0) {
                                viewModel.showConfirmTrash = true
                            }
                        }
                        Divider().overlay(MoleTheme.border)
                        ForEach($viewModel.purgeCandidates) { $item in
                            HStack(spacing: 10) {
                                Toggle("", isOn: $item.isSelected).labelsHidden()
                                StatusPill(item.artifactName, color: MoleTheme.cyan)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.projectName)
                                        .font(.system(size: 12.5, weight: .semibold))
                                    Text(item.path)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(MoleTheme.textMuted)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                                Spacer()
                                Text(ByteFormatter.format(item.sizeBytes))
                                    .font(.system(size: 12.5, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
        }
    }

    private var installersSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            GlassCard(padding: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("安装包清理（mo installer）")
                            .font(.system(size: 14, weight: .bold))
                        Text("扫描下载、桌面、邮件下载、iCloud 与 Homebrew 缓存中的 .dmg、.pkg、.iso 及 .xip 安装文件。")
                            .font(.system(size: 12))
                            .foregroundStyle(MoleTheme.textSecondary)
                    }
                    Spacer()
                    PrimaryGradientButton(
                        viewModel.isScanning ? "扫描中..." : "扫描安装包",
                        systemImage: "opticaldisc",
                        isLoading: viewModel.isScanning
                    ) {
                        viewModel.scanInstallers()
                    }
                }
            }

            if !viewModel.installerCandidates.isEmpty {
                GlassCard(padding: 14) {
                    VStack(spacing: 10) {
                        HStack {
                            Text("共 \(viewModel.installerCandidates.count) 个安装包文件")
                                .font(.system(size: 13.5, weight: .bold))
                            Spacer()
                            Text("已选：\(ByteFormatter.format(viewModel.selectedInstallerTotalBytes))")
                                .font(.system(size: 13, weight: .bold, design: .rounded))
                                .foregroundStyle(MoleTheme.emerald)
                            PrimaryGradientButton("移至废纸篓", systemImage: "trash", isDisabled: viewModel.selectedInstallerTotalBytes == 0) {
                                viewModel.showConfirmTrash = true
                            }
                        }
                        Divider().overlay(MoleTheme.border)
                        ForEach($viewModel.installerCandidates) { $item in
                            HStack(spacing: 10) {
                                Toggle("", isOn: $item.isSelected).labelsHidden()
                                StatusPill(item.fileExtension, color: MoleTheme.amber)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.fileName)
                                        .font(.system(size: 12.5, weight: .semibold))
                                    Text(item.path)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(MoleTheme.textMuted)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                                Spacer()
                                Text(ByteFormatter.format(item.sizeBytes))
                                    .font(.system(size: 12.5, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
        }
    }

    private var slimSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            GlassCard(padding: 16) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Apple Silicon 应用瘦身（mo slim）")
                            .font(.system(size: 15, weight: .bold))
                        Text("在 Apple Silicon Mac 上安全剥离通用应用中的 x86_64 Intel 架构切片，并自动校验代码签名与 Gatekeeper。")
                            .font(.system(size: 12))
                            .foregroundStyle(MoleTheme.textSecondary)
                    }
                    Spacer()
                    SecondaryOutlineButton("在终端运行 mo slim", systemImage: "terminal") {
                        viewModel.runSlimInTerminal()
                    }
                    PrimaryGradientButton(
                        viewModel.isScanning ? "扫描中..." : "扫描通用应用",
                        systemImage: "cpu",
                        isLoading: viewModel.isScanning
                    ) {
                        viewModel.scanSlim()
                    }
                }
            }

            if !viewModel.slimCandidates.isEmpty {
                GlassCard(padding: 14) {
                    VStack(spacing: 8) {
                        ForEach(viewModel.slimCandidates) { candidate in
                            HStack(spacing: 12) {
                                Image(nsImage: AppIconCache.shared.icon(forPath: candidate.path))
                                    .resizable()
                                    .frame(width: 28, height: 28)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(candidate.appName)
                                        .font(.system(size: 13, weight: .semibold))
                                    Text(candidate.path)
                                        .font(.system(size: 11))
                                        .foregroundStyle(MoleTheme.textMuted)
                                }
                                Spacer()
                                Text(candidate.sizeDisplay)
                                    .font(.system(size: 13, weight: .bold, design: .rounded))
                                    .foregroundStyle(MoleTheme.emerald)
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
        }
    }

    private func pickPurgeFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "添加扫描目录"
        if panel.runModal() == .OK, let url = panel.url {
            viewModel.addPurgeRoot(url.path, appState: appState)
        }
    }
}
