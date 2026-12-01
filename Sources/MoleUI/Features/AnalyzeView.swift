import AppKit
import MoleUICore
import SwiftUI

@MainActor
public final class AnalyzeViewModel: ObservableObject {
    @Published public var currentPath: String? = nil
    @Published public var response: AnalyzeResponse?
    @Published public var isScanning: Bool = false
    @Published public var errorMessage: String?
    @Published public var hoveredRect: TreemapRect?
    @Published public var pendingTrashEntry: AnalyzeEntry?

    private var scanTask: Task<Void, Never>?

    public init() {}

    public var entries: [AnalyzeEntry] {
        (response?.entries ?? []).sorted { $0.size > $1.size }
    }

    public var totalSize: Int64 {
        entries.reduce(0) { $0 + max(0, $1.size) }
    }

    public var breadcrumbs: [(label: String, path: String?)] {
        guard let currentPath else {
            return [("系统概览", nil)]
        }
        var crumbs: [(String, String?)] = [("系统概览", nil)]
        let components = URL(fileURLWithPath: currentPath).pathComponents
        var running = ""
        for comp in components {
            if comp == "/" {
                running = "/"
                crumbs.append(("/", "/"))
            } else {
                running = running == "/" ? "/\(comp)" : "\(running)/\(comp)"
                crumbs.append((comp, running))
            }
        }
        return crumbs
    }

    public func loadInitialIfNeeded() {
        if response == nil && !isScanning {
            scan(path: FileManager.default.homeDirectoryForCurrentUser.path)
        }
    }

    public func scan(path: String?) {
        scanTask?.cancel()
        currentPath = path
        isScanning = true
        errorMessage = nil
        hoveredRect = nil

        scanTask = Task {
            var args = ["analyze", "--json"]
            if let path { args.append(path) }
            do {
                let result = try await MoleCLIRunner.shared.run(arguments: args)
                guard !Task.isCancelled else { return }
                let parsed = try MoleJSONParser.parseAnalyzeResponse(result.stdout)
                response = parsed
            } catch is CancellationError {
                return
            } catch {
                errorMessage = error.localizedDescription
            }
            isScanning = false
        }
    }

    public func moveToTrash(_ entry: AnalyzeEntry, appState: AppState) {
        let outcome = ToolsScanner.trashItems(at: [entry.path])
        if outcome.trashed > 0 {
            appState.showToast("已将「\(entry.name)」移至废纸篓（\(ByteFormatter.format(outcome.freedBytes))）")
            scan(path: currentPath)
        } else {
            appState.showToast(outcome.errors.first ?? "无法将「\(entry.name)」移至废纸篓", isError: true)
        }
    }
}

public struct AnalyzeView: View {
    @ObservedObject var viewModel: AnalyzeViewModel
    @EnvironmentObject var appState: AppState

    public init(viewModel: AnalyzeViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                topBar
                breadcrumbBar

                if viewModel.isScanning {
                    GlassCard(padding: 40) {
                        VStack(spacing: 14) {
                            ProgressView().controlSize(.large).tint(MoleTheme.violet)
                            Text("正在扫描 \(viewModel.currentPath ?? "Mac 系统概览")...")
                                .font(.system(size: 14, weight: .semibold))
                            Text("正在通过 `mo analyze --json` 统计目录树与文件大小。")
                                .font(.system(size: 12))
                                .foregroundStyle(MoleTheme.textSecondary)
                        }
                        .frame(maxWidth: .infinity)
                    }
                } else if let err = viewModel.errorMessage {
                    GlassCard(padding: 20) {
                        HStack {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(MoleTheme.coral)
                            Text(err).font(.system(size: 13))
                            Spacer()
                            SecondaryOutlineButton("重试") {
                                viewModel.scan(path: viewModel.currentPath)
                            }
                        }
                    }
                } else {
                    treemapCard
                    entriesListCard
                }
            }
            .padding(24)
        }
        .onAppear {
            viewModel.loadInitialIfNeeded()
        }
        .confirmationDialog(
            "确认移至废纸篓？",
            isPresented: Binding(
                get: { viewModel.pendingTrashEntry != nil },
                set: { if !$0 { viewModel.pendingTrashEntry = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let entry = viewModel.pendingTrashEntry {
                Button("将「\(entry.name)」移至废纸篓", role: .destructive) {
                    viewModel.moveToTrash(entry, appState: appState)
                    viewModel.pendingTrashEntry = nil
                }
            }
            Button("取消", role: .cancel) {
                viewModel.pendingTrashEntry = nil
            }
        } message: {
            if let entry = viewModel.pendingTrashEntry {
                Text("\(entry.path)（\(ByteFormatter.format(entry.size))）将被移至 macOS 废纸篓。")
            }
        }
    }

    private var topBar: some View {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let quickLocations: [(String, String?)] = [
            ("个人目录", home),
            ("资源库", "\(home)/Library"),
            ("应用程序", "/Applications"),
            ("下载", "\(home)/Downloads"),
            ("外接卷", "/Volumes"),
            ("系统概览", nil)
        ]

        return GlassCard(padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("磁盘空间分析")
                            .font(.system(size: 19, weight: .bold, design: .rounded))
                        Text("点击任意文件夹区块或列表行即可逐层下钻，快速揪出大文件。")
                            .font(.system(size: 12.5))
                            .foregroundStyle(MoleTheme.textSecondary)
                    }
                    Spacer()
                    SecondaryOutlineButton("选择文件夹...", systemImage: "folder") {
                        pickFolder()
                    }
                }

                HStack(spacing: 8) {
                    ForEach(quickLocations, id: \.0) { label, path in
                        let selected = viewModel.currentPath == path
                        Button {
                            viewModel.scan(path: path)
                        } label: {
                            Text(label)
                                .font(.system(size: 11.5, weight: .semibold))
                                .padding(.horizontal, 11)
                                .padding(.vertical, 5)
                                .foregroundStyle(selected ? MoleTheme.accentForeground : MoleTheme.textSecondary)
                                .background(
                                    Capsule().fill(selected ? MoleTheme.accent : MoleTheme.surfaceElevated)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                }
            }
        }
    }

    private var breadcrumbBar: some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(Array(viewModel.breadcrumbs.enumerated()), id: \.offset) { idx, crumb in
                        if idx > 0 {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10))
                                .foregroundStyle(MoleTheme.textMuted)
                        }
                        Button {
                            viewModel.scan(path: crumb.path)
                        } label: {
                            Text(crumb.label)
                                .font(.system(size: 12, weight: idx == viewModel.breadcrumbs.count - 1 ? .bold : .medium))
                                .foregroundStyle(idx == viewModel.breadcrumbs.count - 1 ? MoleTheme.textPrimary : MoleTheme.textSecondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(RoundedRectangle(cornerRadius: 6).fill(MoleTheme.surface))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            Spacer()
            Text("总计：\(ByteFormatter.format(viewModel.totalSize))")
                .font(.system(size: 12.5, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(MoleTheme.cyan)
        }
    }

    private var treemapCard: some View {
        GlassCard(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("空间占用可视化树图")
                        .font(.system(size: 13.5, weight: .bold))
                    Spacer()
                    if let hovered = viewModel.hoveredRect {
                        let pct = viewModel.totalSize > 0 ? (Double(hovered.size) / Double(viewModel.totalSize)) * 100 : 0
                        Text("\(hovered.name) · \(ByteFormatter.format(hovered.size))（\(String(format: "%.1f%%", pct))）")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(MoleTheme.violet)
                    } else {
                        Text("悬停查看详情 · 点击目录逐层深入")
                            .font(.system(size: 11.5))
                            .foregroundStyle(MoleTheme.textMuted)
                    }
                }

                GeometryReader { geo in
                    let rects = SquarifiedTreemap.layout(
                        entries: viewModel.entries,
                        in: CGRect(origin: .zero, size: geo.size)
                    )
                    ZStack(alignment: .topLeading) {
                        ForEach(rects) { tile in
                            let color = MoleTheme.treemapPalette[tile.colorIndex % MoleTheme.treemapPalette.count]
                            let isHovered = viewModel.hoveredRect?.id == tile.id
                            ZStack(alignment: .topLeading) {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(color.opacity(isHovered ? 0.92 : 0.72))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .strokeBorder(isHovered ? MoleTheme.textPrimary.opacity(0.85) : MoleTheme.canvas, lineWidth: isHovered ? 1.5 : 2)
                                    )

                                if tile.rect.width > 68 && tile.rect.height > 36 {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(tile.name)
                                            .font(.system(size: 11.5, weight: .bold))
                                            .foregroundStyle(.white)
                                            .lineLimit(1)
                                        Text(ByteFormatter.format(tile.size))
                                            .font(.system(size: 10.5, weight: .medium))
                                            .foregroundStyle(.white.opacity(0.85))
                                            .lineLimit(1)
                                    }
                                    .padding(7)
                                }
                            }
                            .frame(width: max(0, tile.rect.width), height: max(0, tile.rect.height))
                            .offset(x: tile.rect.minX, y: tile.rect.minY)
                            .onHover { hovering in
                                viewModel.hoveredRect = hovering ? tile : (viewModel.hoveredRect?.id == tile.id ? nil : viewModel.hoveredRect)
                            }
                            .onTapGesture {
                                if tile.isDir {
                                    viewModel.scan(path: tile.path)
                                } else {
                                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: tile.path)])
                                }
                            }
                        }
                    }
                }
                .frame(height: 240)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
    }

    private var entriesListCard: some View {
        let total = max(1, viewModel.totalSize)
        return GlassCard(padding: 0) {
            VStack(spacing: 0) {
                ForEach(Array(viewModel.entries.enumerated()), id: \.element.id) { idx, entry in
                    let ratio = Double(entry.size) / Double(total)
                    let barColor = MoleTheme.treemapPalette[idx % MoleTheme.treemapPalette.count]
                    HStack(spacing: 12) {
                        Image(systemName: entry.isDir ? "folder.fill" : "doc.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(entry.isDir ? barColor : MoleTheme.textSecondary)
                            .frame(width: 20)

                        VStack(alignment: .leading, spacing: 3) {
                            Text(entry.name)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(MoleTheme.textPrimary)
                                .lineLimit(1)

                            GeometryReader { g in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(MoleTheme.trackBackground)
                                    Capsule()
                                        .fill(barColor)
                                        .frame(width: max(3, g.size.width * CGFloat(min(1, ratio))))
                                }
                            }
                            .frame(height: 4)
                        }

                        Spacer()

                        Text(String(format: "%.1f%%", ratio * 100))
                            .font(.system(size: 11.5))
                            .monospacedDigit()
                            .foregroundStyle(MoleTheme.textMuted)
                            .frame(width: 48, alignment: .trailing)

                        Text(ByteFormatter.format(entry.size))
                            .font(.system(size: 12.5, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(MoleTheme.textPrimary)
                            .frame(width: 82, alignment: .trailing)

                        HStack(spacing: 8) {
                            if entry.isDir {
                                Button {
                                    viewModel.scan(path: entry.path)
                                } label: {
                                    Image(systemName: "arrow.right.circle")
                                        .foregroundStyle(MoleTheme.violet)
                                }
                                .buttonStyle(.plain)
                                .help("进入文件夹")
                            }
                            Button {
                                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: entry.path)])
                            } label: {
                                Image(systemName: "finder")
                                    .foregroundStyle(MoleTheme.textSecondary)
                            }
                            .buttonStyle(.plain)
                            .help("在访达中显示")

                            if viewModel.currentPath != nil {
                                Button {
                                    viewModel.pendingTrashEntry = entry
                                } label: {
                                    Image(systemName: "trash")
                                        .foregroundStyle(MoleTheme.coral.opacity(0.85))
                                }
                                .buttonStyle(.plain)
                                .help("移至废纸篓")
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if entry.isDir {
                            viewModel.scan(path: entry.path)
                        }
                    }
                    if entry.id != viewModel.entries.last?.id {
                        Divider().overlay(MoleTheme.border.opacity(0.6))
                    }
                }
            }
        }
    }

    private func pickFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "分析此目录"
        if panel.runModal() == .OK, let url = panel.url {
            viewModel.scan(path: url.path)
        }
    }
}
