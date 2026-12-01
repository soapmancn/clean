import AppKit
import MoleUICore
import SwiftUI

@MainActor
public final class UninstallViewModel: ObservableObject {
    public enum SourceFilter: String, CaseIterable {
        case all = "全部"
        case app = "常规应用"
        case homebrew = "Brew"
    }

    public enum SortOrder: String, CaseIterable {
        case size = "按体积"
        case name = "按名称"
    }

    @Published public var apps: [InstalledApp] = []
    @Published public var selectedApp: InstalledApp?
    @Published public var searchText: String = ""
    @Published public var sourceFilter: SourceFilter = .all
    @Published public var sortOrder: SortOrder = .size
    @Published public var isLoadingApps: Bool = false
    @Published public var isScanningLeftovers: Bool = false
    @Published public var isUninstalling: Bool = false
    @Published public var includePersonalData: Bool = false
    @Published public var permanentDelete: Bool = false
    @Published public var preview: UninstallPreview?
    @Published public var errorMessage: String?
    @Published public var consoleOutput: String = ""
    @Published public var isConsoleExpanded: Bool = false
    @Published public var showConfirmDialog: Bool = false

    private var loadTask: Task<Void, Never>?
    private var inspectTask: Task<Void, Never>?
    private var uninstallTask: Task<Void, Never>?
    private var previewCache: [String: UninstallPreview] = [:]

    public init() {}

    public var filteredApps: [InstalledApp] {
        var list = apps
        switch sourceFilter {
        case .all: break
        case .app: list = list.filter { !$0.isHomebrew }
        case .homebrew: list = list.filter { $0.isHomebrew }
        }
        if !searchText.trimmingCharacters(in: .whitespaces).isEmpty {
            let q = searchText.lowercased()
            list = list.filter {
                $0.name.lowercased().contains(q) ||
                $0.bundleId.lowercased().contains(q) ||
                $0.uninstallName.lowercased().contains(q)
            }
        }
        switch sortOrder {
        case .size:
            return list.sorted { $0.sizeBytes > $1.sizeBytes }
        case .name:
            return list.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
    }

    public func loadAppsIfNeeded() {
        if apps.isEmpty && !isLoadingApps {
            loadApps()
        }
    }

    public func loadApps() {
        loadTask?.cancel()
        let showSpinner = apps.isEmpty
        isLoadingApps = showSpinner
        errorMessage = nil

        loadTask = Task {
            if apps.isEmpty {
                let fastApps = await Task.detached(priority: .userInitiated) {
                    Self.quickScanApplications()
                }.value
                guard !Task.isCancelled else { return }
                if !fastApps.isEmpty {
                    apps = fastApps
                    isLoadingApps = false
                    if selectedApp == nil, let first = filteredApps.first {
                        selectedApp = first
                        inspectApp(first)
                    }
                }
            }

            do {
                let result = try await MoleCLIRunner.shared.run(arguments: ["uninstall", "--list"])
                guard !Task.isCancelled else { return }
                let parsed = try MoleJSONParser.parseInstalledApps(result.stdout)
                if !parsed.isEmpty {
                    apps = parsed
                }
                if let current = selectedApp,
                   let refreshed = apps.first(where: { $0.path == current.path || $0.id == current.id }) {
                    selectedApp = refreshed
                } else if selectedApp == nil {
                    selectedApp = filteredApps.first
                    if let first = selectedApp {
                        inspectApp(first)
                    }
                }
            } catch is CancellationError {
                return
            } catch {
                if apps.isEmpty {
                    errorMessage = error.localizedDescription
                }
            }
            isLoadingApps = false
        }
    }

    private nonisolated static func quickScanApplications() -> [InstalledApp] {
        let fm = FileManager.default
        let dirs = [
            URL(fileURLWithPath: "/Applications"),
            fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications")
        ]
        var results: [InstalledApp] = []
        var seen = Set<String>()

        for dir in dirs {
            guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
                continue
            }
            for url in items where url.pathExtension == "app" {
                guard seen.insert(url.path).inserted else { continue }
                let bundle = Bundle(url: url)
                let info = bundle?.infoDictionary
                let displayName = (info?["CFBundleDisplayName"] as? String)
                    ?? (info?["CFBundleName"] as? String)
                    ?? url.deletingPathExtension().lastPathComponent
                let bundleId = bundle?.bundleIdentifier ?? "unknown"
                results.append(InstalledApp(
                    name: displayName,
                    bundleId: bundleId,
                    source: "App",
                    uninstallName: displayName,
                    path: url.path,
                    size: "--"
                ))
            }
        }
        return results.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    public func selectApp(_ app: InstalledApp) {
        selectedApp = app
        inspectApp(app)
    }

    public func inspectApp(_ app: InstalledApp, force: Bool = false) {
        let cacheKey = "\(app.path)::\(includePersonalData)"
        if !force, let cached = previewCache[cacheKey] {
            inspectTask?.cancel()
            preview = cached
            isScanningLeftovers = false
            return
        }

        inspectTask?.cancel()
        isScanningLeftovers = true
        preview = nil

        let withData = includePersonalData
        inspectTask = Task {
            var args = ["uninstall", "--dry-run"]
            if withData { args.append("--with-data") }
            args.append(app.uninstallName)

            do {
                let result = try await MoleCLIRunner.shared.run(arguments: args)
                guard !Task.isCancelled else { return }
                let parsed = UninstallPreviewParser.parse(appName: app.name, output: result.combinedOutput)
                previewCache[cacheKey] = parsed
                if selectedApp?.path == app.path {
                    preview = parsed
                }
            } catch is CancellationError {
                return
            } catch {
                if selectedApp?.path == app.path {
                    errorMessage = error.localizedDescription
                }
            }
            if selectedApp?.path == app.path {
                isScanningLeftovers = false
            }
        }
    }

    public func performUninstall(appState: AppState) {
        guard let app = selectedApp else { return }
        uninstallTask?.cancel()
        isUninstalling = true
        consoleOutput = ""

        let withData = includePersonalData
        let permanent = permanentDelete
        uninstallTask = Task {
            var args = ["uninstall"]
            if withData { args.append("--with-data") }
            if permanent { args.append("--permanent") }
            args.append(app.uninstallName)

            do {
                let result = try await MoleCLIRunner.shared.runInPTY(
                    arguments: args,
                    autoConfirmSubstring: "Enter confirm"
                ) { [weak self] chunk in
                    Task { @MainActor in
                        self?.consoleOutput += chunk
                    }
                }
                guard !Task.isCancelled else { return }
                if result.exitCode == 0 {
                    appState.showToast("已卸载 \(app.name)")
                    previewCache = previewCache.filter { !$0.key.hasPrefix(app.path + "::") }
                    selectedApp = nil
                    preview = nil
                    loadApps()
                } else {
                    isConsoleExpanded = true
                    appState.showToast("卸载退出状态码 \(result.exitCode)，请查看日志或在终端中运行", isError: true)
                }
            } catch is CancellationError {
                appState.showToast("已取消卸载 \(app.name)")
            } catch MoleCLIError.requiresInteractiveAuth {
                isConsoleExpanded = true
                appState.showToast("该应用需要管理员权限，已在终端打开卸载窗口")
                openInTerminal(app)
            } catch {
                isConsoleExpanded = true
                appState.showToast(error.localizedDescription, isError: true)
            }
            isUninstalling = false
        }
    }

    public func cancelUninstall() {
        uninstallTask?.cancel()
        uninstallTask = nil
        isUninstalling = false
    }

    public func openInTerminal(_ app: InstalledApp) {
        var parts = ["mo", "uninstall"]
        if includePersonalData { parts.append("--with-data") }
        if permanentDelete { parts.append("--permanent") }
        parts.append("\"\(app.uninstallName)\"")
        MoleCLIRunner.openInTerminal(command: parts.joined(separator: " "))
    }
}

public struct UninstallView: View {
    @ObservedObject var viewModel: UninstallViewModel
    @EnvironmentObject var appState: AppState

    public init(viewModel: UninstallViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                appListPane
                    .frame(width: 310)
                    .background(MoleTheme.sidebar.opacity(0.55))

                Rectangle().fill(MoleTheme.separator).frame(width: 1)

                inspectorPane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            CollapsibleConsoleDrawer(
                title: "卸载日志",
                output: viewModel.consoleOutput,
                isExpanded: $viewModel.isConsoleExpanded,
                onClear: { viewModel.consoleOutput = "" }
            )
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .onAppear {
            viewModel.loadAppsIfNeeded()
        }
        .confirmationDialog(
            "确认卸载「\(viewModel.selectedApp?.name ?? "应用")」？",
            isPresented: $viewModel.showConfirmDialog,
            titleVisibility: .visible
        ) {
            Button(viewModel.permanentDelete ? "彻底删除（不经过废纸篓）" : "将应用与残留移至废纸篓", role: .destructive) {
                viewModel.performUninstall(appState: appState)
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text(viewModel.permanentDelete
                 ? "此操作将跳过废纸篓并直接永久删除应用本体与残留文件。"
                 : "应用本体及相关偏好设置、缓存残留将被移至 macOS 废纸篓，随时可恢复。")
        }
    }

    private var appListPane: some View {
        VStack(spacing: 10) {
            HStack {
                Text("已安装应用")
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .foregroundStyle(MoleTheme.textPrimary)
                Spacer()
                Text("\(viewModel.filteredApps.count)")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(MoleTheme.textMuted)
                Button {
                    viewModel.loadApps()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12.5))
                        .foregroundStyle(MoleTheme.textSecondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.top, 18)

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(MoleTheme.textMuted)
                TextField("搜索应用名称或 Bundle ID...", text: $viewModel.searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(MoleTheme.surface)
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(MoleTheme.border, lineWidth: 1))
            )
            .padding(.horizontal, 14)

            HStack(spacing: 6) {
                ForEach(UninstallViewModel.SourceFilter.allCases, id: \.rawValue) { filter in
                    Button {
                        viewModel.sourceFilter = filter
                    } label: {
                        Text(filter.rawValue)
                            .font(.system(size: 11, weight: .semibold))
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .foregroundStyle(viewModel.sourceFilter == filter ? MoleTheme.accentForeground : MoleTheme.textSecondary)
                            .background(
                                Capsule().fill(viewModel.sourceFilter == filter ? MoleTheme.accent : MoleTheme.surface)
                            )
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                Picker("", selection: $viewModel.sortOrder) {
                    ForEach(UninstallViewModel.SortOrder.allCases, id: \.rawValue) { order in
                        Text(order.rawValue).tag(order)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(width: 82)
            }
            .padding(.horizontal, 14)

            Divider().overlay(MoleTheme.border)

            if viewModel.isLoadingApps {
                Spacer()
                ProgressView("正在扫描已安装应用...")
                    .controlSize(.regular)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(viewModel.filteredApps) { app in
                            appRow(app)
                        }
                    }
                    .padding(10)
                }
            }
        }
    }

    private func appRow(_ app: InstalledApp) -> some View {
        let isSelected = viewModel.selectedApp?.id == app.id
        return Button {
            viewModel.selectApp(app)
        } label: {
            HStack(spacing: 10) {
                Image(nsImage: AppIconCache.shared.icon(forPath: app.path))
                    .resizable()
                    .frame(width: 30, height: 30)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(app.name)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(MoleTheme.textPrimary)
                            .lineLimit(1)
                        if app.isHomebrew {
                            Text("Brew")
                                .font(.system(size: 9.5, weight: .bold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .foregroundStyle(MoleTheme.cyan)
                                .background(Capsule().fill(MoleTheme.cyan.opacity(0.16)))
                        }
                    }
                    Text(app.bundleId == "unknown" ? app.path : app.bundleId)
                        .font(.system(size: 10.5))
                        .foregroundStyle(MoleTheme.textMuted)
                        .lineLimit(1)
                }
                Spacer()
                Text(app.size)
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(MoleTheme.textSecondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isSelected ? MoleTheme.violet.opacity(0.22) : Color.clear)
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(isSelected ? MoleTheme.violet.opacity(0.55) : Color.clear, lineWidth: 1)
                    )
            )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var inspectorPane: some View {
        if let app = viewModel.selectedApp {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    GlassCard(padding: 18) {
                        HStack(spacing: 16) {
                            Image(nsImage: AppIconCache.shared.icon(forPath: app.path))
                                .resizable()
                                .frame(width: 56, height: 56)

                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 8) {
                                    Text(app.name)
                                        .font(.system(size: 19, weight: .bold, design: .rounded))
                                        .foregroundStyle(MoleTheme.textPrimary)
                                    StatusPill(app.isHomebrew ? "Homebrew" : "本地应用", color: app.isHomebrew ? MoleTheme.cyan : MoleTheme.violet)
                                }
                                Text(app.bundleId)
                                    .font(.system(size: 12, design: .monospaced))
                                    .foregroundStyle(MoleTheme.textSecondary)
                                Text(app.path)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(MoleTheme.textMuted)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 6) {
                                Text(viewModel.preview?.totalSizeDisplay ?? app.size)
                                    .font(.system(size: 20, weight: .bold, design: .rounded))
                                    .foregroundStyle(MoleTheme.emerald)
                                Button("在访达中显示") {
                                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: app.path)])
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 11.5))
                                .foregroundStyle(MoleTheme.violet)
                            }
                        }
                    }

                    GlassCard(padding: 14) {
                        VStack(spacing: 12) {
                            HStack(spacing: 20) {
                                Toggle("包含个人数据", isOn: $viewModel.includePersonalData)
                                    .toggleStyle(.switch)
                                    .help("--with-data：同时清理个人数据目录")
                                    .onChange(of: viewModel.includePersonalData) { _, _ in
                                        viewModel.inspectApp(app, force: true)
                                    }

                                Toggle("彻底删除", isOn: $viewModel.permanentDelete)
                                    .toggleStyle(.switch)
                                    .help("--permanent：跳过废纸篓直接删除")

                                Spacer()
                            }
                            .font(.system(size: 12.5))

                            HStack(spacing: 10) {
                                Spacer()
                                if viewModel.isUninstalling {
                                    SecondaryOutlineButton("取消", systemImage: "xmark") {
                                        viewModel.cancelUninstall()
                                    }
                                }
                                SecondaryOutlineButton("在终端运行", systemImage: "terminal") {
                                    viewModel.openInTerminal(app)
                                }

                                PrimaryGradientButton(
                                    viewModel.isUninstalling ? "卸载中..." : "卸载应用",
                                    systemImage: "trash",
                                    isLoading: viewModel.isUninstalling
                                ) {
                                    viewModel.showConfirmDialog = true
                                }
                            }
                        }
                    }

                    GlassCard(padding: 16) {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Text("已检测到的应用本体与关联残留")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(MoleTheme.textPrimary)
                                Spacer()
                                if viewModel.isScanningLeftovers {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Button("重新扫描") {
                                        viewModel.inspectApp(app, force: true)
                                    }
                                    .buttonStyle(.plain)
                                    .font(.system(size: 12))
                                    .foregroundStyle(MoleTheme.violet)
                                }
                            }

                            if let preview = viewModel.preview {
                                ForEach(preview.warnings, id: \.self) { warning in
                                    HStack(spacing: 8) {
                                        Image(systemName: "exclamationmark.triangle.fill")
                                            .foregroundStyle(MoleTheme.amber)
                                        Text(warning)
                                            .font(.system(size: 12))
                                            .foregroundStyle(MoleTheme.amber)
                                    }
                                    .padding(8)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(RoundedRectangle(cornerRadius: 8).fill(MoleTheme.amber.opacity(0.12)))
                                }

                                if preview.items.isEmpty && !viewModel.isScanningLeftovers {
                                    Text("未检测到额外关联残留，或该应用需要在终端中进行交互核对。")
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(MoleTheme.textSecondary)
                                } else {
                                    ForEach(preview.items) { item in
                                        HStack(spacing: 10) {
                                            StatusPill(item.kind.rawValue, color: leftoverColor(item.kind))
                                            Text(item.path)
                                                .font(.system(size: 11.5, design: .monospaced))
                                                .foregroundStyle(MoleTheme.textPrimary)
                                                .lineLimit(1)
                                                .truncationMode(.middle)
                                            Spacer()
                                            Text(item.sizeDisplay)
                                                .font(.system(size: 11.5, weight: .semibold))
                                                .monospacedDigit()
                                                .foregroundStyle(MoleTheme.textSecondary)
                                        }
                                        .padding(.vertical, 4)
                                    }
                                }
                            } else if viewModel.isScanningLeftovers {
                                Text("正在调用 `mo uninstall --dry-run` 深度检索缓存、偏好设置、沙盒容器与 LaunchAgents...")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(MoleTheme.textSecondary)
                            }
                        }
                    }
                }
                .padding(22)
            }
        } else {
            VStack(spacing: 12) {
                CelestialOrbView(systemImage: "shippingbox.and.arrow.backward")
                Text("选择要卸载的应用")
                    .font(.system(size: 16, weight: .bold))
                Text("Mole 会扫描 30 余个 macOS 系统目录，自动定位缓存、配置、容器和后台启动项残留。")
                    .font(.system(size: 12.5))
                    .foregroundStyle(MoleTheme.textSecondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func leftoverColor(_ kind: UninstallLeftoverItem.Kind) -> Color {
        switch kind {
        case .appBundle: return MoleTheme.violet
        case .leftover: return MoleTheme.emerald
        case .system: return MoleTheme.cyan
        case .review: return MoleTheme.amber
        case .personalData: return MoleTheme.coral
        }
    }
}
