import AppKit
import CleanCore
import SwiftUI

@MainActor
public final class UninstallViewModel: ObservableObject {
    public enum SourceFilter: String, CaseIterable {
        case all = "全部"
        case app = "常规应用"
        case homebrew = "Brew"

        public var label: String {
            self == .homebrew ? rawValue : L10n.t(rawValue)
        }
    }

    public enum SortOrder: String, CaseIterable {
        case size = "按体积"
        case name = "按名称"

        public var label: String { L10n.t(rawValue) }
    }

    @Published public var apps: [InstalledApp] = [] {
        didSet { recomputeFilteredApps() }
    }
    @Published public private(set) var filteredApps: [InstalledApp] = []
    @Published public var selectedApp: InstalledApp?
    @Published public var searchText: String = "" {
        didSet { recomputeFilteredApps() }
    }
    @Published public var sourceFilter: SourceFilter = .all {
        didSet { recomputeFilteredApps() }
    }
    @Published public var sortOrder: SortOrder = .size {
        didSet { recomputeFilteredApps() }
    }
    @Published public var isLoadingApps: Bool = false
    @Published public var isScanningLeftovers: Bool = false
    @Published public var isUninstalling: Bool = false
    @Published public var includePersonalData: Bool = false
    @Published public var permanentDelete: Bool = false
    @Published public var preview: UninstallPreview?
    @Published public var selectedLeftoverIDs: Set<String> = []
    @Published public var errorMessage: String?
    @Published public var consoleOutput: String = ""
    @Published public var isConsoleExpanded: Bool = false
    @Published public var showConfirmDialog: Bool = false

    private var loadTask: Task<Void, Never>?
    private var inspectTask: Task<Void, Never>?
    private var uninstallTask: Task<Void, Never>?
    private var previewCache: [String: UninstallPreview] = [:]

    public init() {}

    public var selectedLeftovers: [UninstallLeftoverItem] {
        guard let preview else { return [] }
        return preview.items.filter { selectedLeftoverIDs.contains($0.id) }
    }

    public var selectedTotalBytes: Int64 {
        selectedLeftovers.reduce(0) { $0 + $1.sizeBytes }
    }

    public func toggleLeftover(_ item: UninstallLeftoverItem) {
        if selectedLeftoverIDs.contains(item.id) {
            selectedLeftoverIDs.remove(item.id)
        } else {
            selectedLeftoverIDs.insert(item.id)
        }
    }

    private func recomputeFilteredApps() {
        var list = apps
        switch sourceFilter {
        case .all: break
        case .app: list = list.filter { !$0.isHomebrew }
        case .homebrew: list = list.filter { $0.isHomebrew }
        }
        let query = searchText.trimmingCharacters(in: .whitespaces).lowercased()
        if !query.isEmpty {
            list = list.filter {
                $0.name.lowercased().contains(query) ||
                $0.bundleId.lowercased().contains(query) ||
                $0.uninstallName.lowercased().contains(query)
            }
        }
        switch sortOrder {
        case .size:
            list.sort {
                if $0.sizeBytes != $1.sizeBytes {
                    return $0.sizeBytes > $1.sizeBytes
                }
                return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
        case .name:
            list.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
        filteredApps = list
    }

    public func loadAppsIfNeeded() {
        if apps.isEmpty && !isLoadingApps {
            loadApps()
        }
    }

    public func loadApps() {
        loadTask?.cancel()
        isLoadingApps = apps.isEmpty
        errorMessage = nil

        loadTask = Task {
            let quickList = await NativeFileSystemHelpers.runCancellableDetached(priority: .userInitiated) {
                NativeUninstallerEngine.shared.quickScanInstalledApps()
            }
            guard !Task.isCancelled else { return }

            apps = quickList
            isLoadingApps = false

            if let current = selectedApp,
               let refreshed = apps.first(where: { $0.path == current.path }) {
                selectedApp = refreshed
            } else if selectedApp == nil, let first = filteredApps.first {
                selectedApp = first
                inspectApp(first)
            }

            let sizedApps = await NativeUninstallerEngine.shared.populateSizes(for: quickList)
            guard !Task.isCancelled else { return }

            apps = sizedApps
            if let current = selectedApp,
               let refreshed = apps.first(where: { $0.path == current.path }) {
                selectedApp = refreshed
            }
        }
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
            selectedLeftoverIDs = Set(cached.items.filter { $0.kind != .review }.map(\.id))
            isScanningLeftovers = false
            return
        }

        inspectTask?.cancel()
        isScanningLeftovers = true
        preview = nil
        selectedLeftoverIDs = []

        let withData = includePersonalData
        inspectTask = Task {
            let scanned = await NativeUninstallerEngine.shared.scanLeftovers(
                for: app,
                includePersonalData: withData
            )
            guard !Task.isCancelled else { return }
            previewCache[cacheKey] = scanned
            if selectedApp?.path == app.path {
                preview = scanned
                selectedLeftoverIDs = Set(scanned.items.filter { $0.kind != .review }.map(\.id))
                isScanningLeftovers = false
            }
        }
    }

    public func performUninstall(appState: AppState) {
        guard let app = selectedApp else { return }
        let itemsToRemove = preview != nil
            ? selectedLeftovers
            : [UninstallLeftoverItem(path: app.path, sizeDisplay: app.size, sizeBytes: app.sizeBytes, kind: .appBundle)]
        guard !itemsToRemove.isEmpty else { return }

        uninstallTask?.cancel()
        isUninstalling = true
        consoleOutput = ""

        let permanent = permanentDelete
        let batcher = LogBatcher { [weak self] chunk, _ in
            self?.consoleOutput += chunk
        }

        uninstallTask = Task {
            let result = await NativeUninstallerEngine.shared.uninstall(
                app: app,
                items: itemsToRemove,
                permanent: permanent
            ) { chunk in
                batcher.append(chunk)
            }
            batcher.flush()
            guard !Task.isCancelled else { return }

            isUninstalling = false
            let count = result.trashedCount + result.removedCount
            if count > 0 {
                appState.recordHistory(
                    kind: .uninstall,
                    title: app.name,
                    freedBytes: result.freedBytes,
                    itemCount: count
                )
            }

            if result.wasCancelled {
                appState.showToast(L10n.f("已取消卸载 %@", app.name))
            } else if result.failedItems.isEmpty {
                appState.showToast(L10n.f("已卸载 %@，释放约 %@", app.name, ByteFormatter.format(result.freedBytes)))
                previewCache = previewCache.filter { !$0.key.hasPrefix(app.path + "::") }
                selectedApp = nil
                preview = nil
                selectedLeftoverIDs = []
                loadApps()
            } else {
                isConsoleExpanded = true
                appState.showToast(L10n.f("部分项目未能删除（%@ 项），请查看日志", "\(result.failedItems.count)"), isError: true)
                loadApps()
            }
        }
    }

    public func cancelUninstall() {
        uninstallTask?.cancel()
        uninstallTask = nil
        isUninstalling = false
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
                    .background(CleanTheme.sidebar.opacity(0.55))

                Rectangle().fill(CleanTheme.separator).frame(width: 1)

                inspectorPane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            CollapsibleConsoleDrawer(
                title: L10n.t("卸载日志"),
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
            L10n.f("确认卸载「%@」？", viewModel.selectedApp?.name ?? L10n.t("应用本体")),
            isPresented: $viewModel.showConfirmDialog,
            titleVisibility: .visible
        ) {
            Button(viewModel.permanentDelete ? L10n.t("彻底删除（不经过废纸篓）") : L10n.t("将应用与残留移至废纸篓"), role: .destructive) {
                viewModel.performUninstall(appState: appState)
            }
            Button(L10n.t("取消"), role: .cancel) {}
        } message: {
            Text(viewModel.permanentDelete
                 ? L10n.t("此操作将跳过废纸篓并直接永久删除应用本体与残留文件。")
                 : L10n.t("应用本体及相关缓存残留将被移至 macOS 废纸篓，随时可恢复。"))
        }
    }

    private var appListPane: some View {
        VStack(spacing: 10) {
            HStack {
                Text(L10n.t("已安装应用"))
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .foregroundStyle(CleanTheme.textPrimary)
                Spacer()
                Text("\(viewModel.filteredApps.count)")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(CleanTheme.textMuted)
                Button {
                    NativeUninstallerEngine.shared.invalidateSizeCache()
                    viewModel.loadApps()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12.5))
                        .foregroundStyle(CleanTheme.textSecondary)
                        .padding(4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.t("刷新应用列表"))
            }
            .padding(.horizontal, 14)
            .padding(.top, 18)

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(CleanTheme.textMuted)
                TextField(L10n.t("搜索应用名称或 Bundle ID..."), text: $viewModel.searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(CleanTheme.surface)
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(CleanTheme.border, lineWidth: 1))
            )
            .padding(.horizontal, 14)

            HStack(spacing: 6) {
                ForEach(UninstallViewModel.SourceFilter.allCases, id: \.rawValue) { filter in
                    Button {
                        viewModel.sourceFilter = filter
                    } label: {
                        Text(filter.label)
                            .font(.system(size: 11, weight: .semibold))
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .foregroundStyle(viewModel.sourceFilter == filter ? CleanTheme.accentForeground : CleanTheme.textSecondary)
                            .background(
                                Capsule().fill(viewModel.sourceFilter == filter ? CleanTheme.accent : CleanTheme.surface)
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                Picker("", selection: $viewModel.sortOrder) {
                    ForEach(UninstallViewModel.SortOrder.allCases, id: \.rawValue) { order in
                        Text(order.label).tag(order)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(width: 92)
            }
            .padding(.horizontal, 14)

            Divider().overlay(CleanTheme.border)

            if viewModel.isLoadingApps {
                Spacer()
                ProgressView(L10n.t("正在扫描已安装应用..."))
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
                            .foregroundStyle(CleanTheme.textPrimary)
                            .lineLimit(1)
                        if app.isHomebrew {
                            Text("Brew")
                                .font(.system(size: 9.5, weight: .bold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .foregroundStyle(CleanTheme.cyan)
                                .background(Capsule().fill(CleanTheme.cyan.opacity(0.16)))
                        }
                    }
                    Text(app.bundleId == "unknown" ? app.path : app.bundleId)
                        .font(.system(size: 10.5))
                        .foregroundStyle(CleanTheme.textMuted)
                        .lineLimit(1)
                }
                Spacer()
                Text(app.size)
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(CleanTheme.textSecondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isSelected ? CleanTheme.violet.opacity(0.22) : Color.clear)
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(isSelected ? CleanTheme.violet.opacity(0.55) : Color.clear, lineWidth: 1)
                    )
            )
            .contentShape(Rectangle())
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
                                        .foregroundStyle(CleanTheme.textPrimary)
                                    StatusPill(app.isHomebrew ? "Homebrew" : L10n.t("本地应用"), color: app.isHomebrew ? CleanTheme.cyan : CleanTheme.violet)
                                }
                                Text(app.bundleId)
                                    .font(.system(size: 12, design: .monospaced))
                                    .foregroundStyle(CleanTheme.textSecondary)
                                Text(app.path)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(CleanTheme.textMuted)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 6) {
                                let displayTotal = viewModel.preview != nil
                                    ? (viewModel.selectedTotalBytes > 0 ? ByteFormatter.format(viewModel.selectedTotalBytes) : "--")
                                    : app.size
                                Text(displayTotal)
                                    .font(.system(size: 20, weight: .bold, design: .rounded))
                                    .foregroundStyle(CleanTheme.emerald)
                                Button(L10n.t("在访达中显示")) {
                                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: app.path)])
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 11.5))
                                .foregroundStyle(CleanTheme.violet)
                            }
                        }
                    }

                    GlassCard(padding: 14) {
                        VStack(spacing: 12) {
                            HStack(spacing: 20) {
                                Toggle(L10n.t("包含个人数据"), isOn: $viewModel.includePersonalData)
                                    .toggleStyle(.switch)
                                    .help(L10n.t("同时检索偏好设置、Application Support 与沙盒容器数据"))
                                    .onChange(of: viewModel.includePersonalData) { _, _ in
                                        viewModel.inspectApp(app, force: true)
                                    }

                                Toggle(L10n.t("彻底删除"), isOn: $viewModel.permanentDelete)
                                    .toggleStyle(.switch)
                                    .help(L10n.t("跳过废纸篓直接从磁盘移除"))

                                Spacer()
                            }
                            .font(.system(size: 12.5))

                            HStack(spacing: 10) {
                                Spacer()
                                if viewModel.isUninstalling {
                                    SecondaryOutlineButton(L10n.t("取消"), systemImage: "xmark") {
                                        viewModel.cancelUninstall()
                                    }
                                }

                                PrimaryGradientButton(
                                    viewModel.isUninstalling ? L10n.t("卸载中...") : L10n.t("卸载应用"),
                                    systemImage: "trash",
                                    isLoading: viewModel.isUninstalling,
                                    isDisabled: viewModel.preview != nil && viewModel.selectedLeftoverIDs.isEmpty
                                ) {
                                    viewModel.showConfirmDialog = true
                                }
                            }
                        }
                    }

                    GlassCard(padding: 16) {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Text(L10n.t("已检测到的应用本体与关联残留"))
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(CleanTheme.textPrimary)
                                Spacer()
                                if viewModel.isScanningLeftovers {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Button(L10n.t("重新扫描")) {
                                        viewModel.inspectApp(app, force: true)
                                    }
                                    .buttonStyle(.plain)
                                    .font(.system(size: 12))
                                    .foregroundStyle(CleanTheme.violet)
                                }
                            }

                            if let preview = viewModel.preview {
                                ForEach(preview.warnings, id: \.self) { warning in
                                    HStack(spacing: 8) {
                                        Image(systemName: "exclamationmark.triangle.fill")
                                            .foregroundStyle(CleanTheme.amber)
                                        Text(warning)
                                            .font(.system(size: 12))
                                            .foregroundStyle(CleanTheme.amber)
                                    }
                                    .padding(8)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(RoundedRectangle(cornerRadius: 8).fill(CleanTheme.amber.opacity(0.12)))
                                }

                                if preview.items.isEmpty && !viewModel.isScanningLeftovers {
                                    Text(L10n.t("未检测到额外关联残留。"))
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(CleanTheme.textSecondary)
                                } else {
                                    ForEach(preview.items) { item in
                                        let isChecked = viewModel.selectedLeftoverIDs.contains(item.id)
                                        HStack(spacing: 10) {
                                            Button {
                                                viewModel.toggleLeftover(item)
                                            } label: {
                                                Image(systemName: isChecked ? "checkmark.square.fill" : "square")
                                                    .font(.system(size: 14))
                                                    .foregroundStyle(isChecked ? CleanTheme.textPrimary : CleanTheme.textMuted)
                                                    .contentShape(Rectangle())
                                            }
                                            .buttonStyle(.plain)
                                            .accessibilityLabel(L10n.t("勾选或取消勾选此项"))

                                            StatusPill(item.kind.label, color: leftoverColor(item.kind))
                                            Text(item.path)
                                                .font(.system(size: 11.5, design: .monospaced))
                                                .foregroundStyle(CleanTheme.textPrimary)
                                                .lineLimit(1)
                                                .truncationMode(.middle)
                                            Spacer()
                                            Text(item.sizeDisplay)
                                                .font(.system(size: 11.5, weight: .semibold))
                                                .monospacedDigit()
                                                .foregroundStyle(CleanTheme.textSecondary)
                                        }
                                        .padding(.vertical, 4)
                                    }
                                }
                            } else if viewModel.isScanningLeftovers {
                                Text(L10n.t("正在原生检索缓存、偏好设置、沙盒容器与 LaunchAgents..."))
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(CleanTheme.textSecondary)
                            }
                        }
                    }
                }
                .padding(22)
            }
        } else {
            VStack(spacing: 12) {
                CelestialOrbView(systemImage: "shippingbox.and.arrow.backward")
                Text(L10n.t("选择要卸载的应用"))
                    .font(.system(size: 16, weight: .bold))
                Text(L10n.t("Clean 会原生扫描 macOS 系统目录，自动定位缓存、配置、容器和后台启动项残留。"))
                    .font(.system(size: 12.5))
                    .foregroundStyle(CleanTheme.textSecondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func leftoverColor(_ kind: UninstallLeftoverItem.Kind) -> Color {
        switch kind {
        case .appBundle: return CleanTheme.violet
        case .leftover: return CleanTheme.emerald
        case .system: return CleanTheme.cyan
        case .review: return CleanTheme.amber
        case .personalData: return CleanTheme.coral
        }
    }
}
