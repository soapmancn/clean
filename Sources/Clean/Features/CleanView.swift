import AppKit
import CleanCore
import SwiftUI

/// Buffers rapid background log chunks and flushes them to the MainActor roughly every 80ms.
final class LogBatcher: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = ""
    private var flushScheduled = false
    private let onFlush: @MainActor @Sendable (String, String?) -> Void

    init(onFlush: @escaping @MainActor @Sendable (String, String?) -> Void) {
        self.onFlush = onFlush
    }

    func append(_ chunk: String) {
        var shouldSchedule = false
        lock.lock()
        buffer.append(chunk)
        if !flushScheduled {
            flushScheduled = true
            shouldSchedule = true
        }
        lock.unlock()

        if shouldSchedule {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
                self?.flush()
            }
        }
    }

    func flush() {
        lock.lock()
        let text = buffer
        buffer = ""
        flushScheduled = false
        lock.unlock()
        guard !text.isEmpty else { return }
        let lastLine = text.split(separator: "\n").last.map { String($0).trimmingCharacters(in: .whitespaces) }
        Task { @MainActor in
            onFlush(text, lastLine)
        }
    }
}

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
    @Published public var selectedItemIDs: Set<String> = []
    @Published public var expandedCategories: Set<String> = []
    @Published public var consoleOutput: String = ""
    @Published public var isConsoleExpanded: Bool = false
    @Published public var externalVolumePath: String?
    @Published public var moveToTrash: Bool = true
    @Published public var lastFreedSummary: String?
    @Published public var showCleanConfirm: Bool = false
    @Published public var statusLine: String = L10n.t("准备就绪，可扫描系统缓存、日志与无主残留文件。")

    private var scanTask: Task<Void, Never>?
    private var cleanTask: Task<Void, Never>?

    public init() {}

    public var selectedItems: [CleanItem] {
        guard let previewResult else { return [] }
        return previewResult.categories.flatMap(\.items).filter { selectedItemIDs.contains($0.id) }
    }

    public var selectedBytes: Int64 {
        selectedItems.reduce(0) { $0 + $1.sizeBytes }
    }

    public var selectionIncludesTrash: Bool {
        let trashPrefix = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".Trash").standardizedFileURL.path + "/"
        return selectedItems.contains { $0.path.hasPrefix(trashPrefix) }
    }

    public func toggleItem(_ item: CleanItem) {
        if selectedItemIDs.contains(item.id) {
            selectedItemIDs.remove(item.id)
        } else {
            selectedItemIDs.insert(item.id)
        }
    }

    public func toggleCategory(_ category: CleanCategory) {
        let ids = Set(category.items.map(\.id))
        let allSelected = ids.isSubset(of: selectedItemIDs)
        if allSelected {
            selectedItemIDs.subtract(ids)
        } else {
            selectedItemIDs.formUnion(ids)
        }
    }

    public func isCategoryFullySelected(_ category: CleanCategory) -> Bool {
        guard !category.items.isEmpty else { return false }
        return category.items.allSatisfy { selectedItemIDs.contains($0.id) }
    }

    public func isCategoryPartiallySelected(_ category: CleanCategory) -> Bool {
        let count = category.items.filter { selectedItemIDs.contains($0.id) }.count
        return count > 0 && count < category.items.count
    }

    public func scanMac(externalPath: String? = nil, includeSandboxContainers: Bool = false) {
        scanTask?.cancel()
        cleanTask?.cancel()

        externalVolumePath = externalPath
        phase = .scanning
        consoleOutput = ""
        lastFreedSummary = nil
        selectedItemIDs = []
        statusLine = externalPath == nil ? L10n.t("正在扫描用户与开发者缓存...") : L10n.t("正在扫描外接存储卷...")

        let batcher = LogBatcher { [weak self] chunk, lastLine in
            guard let self else { return }
            self.consoleOutput += chunk
            if let lastLine, !lastLine.isEmpty {
                self.statusLine = lastLine
            }
        }

        scanTask = Task {
            do {
                let parsed = try await NativeCleanerEngine.shared.scan(
                    externalVolumePath: externalPath,
                    includeSandboxContainers: includeSandboxContainers
                ) { chunk in
                    batcher.append(chunk)
                }
                batcher.flush()
                guard !Task.isCancelled else { return }

                previewResult = parsed
                selectedItemIDs = Set(parsed.categories.flatMap(\.items).filter(\.isSelectedByDefault).map(\.id))
                expandedCategories = Set(parsed.categories.prefix(3).map(\.id))
                phase = .reviewReady
                statusLine = parsed.categories.isEmpty
                    ? L10n.t("你的 Mac 非常干净，暂无需要清理的垃圾！")
                    : L10n.f("在 %@ 个分类中共发现 %@ 可释放空间。", "\(parsed.categories.count)", ByteFormatter.format(parsed.totalBytes))
            } catch is CancellationError {
                batcher.flush()
                phase = .idle
                statusLine = L10n.t("已取消扫描。")
            } catch {
                batcher.flush()
                phase = .failed(error.localizedDescription)
                isConsoleExpanded = true
            }
        }
    }

    public func executeClean(appState: AppState) {
        let itemsToClean = selectedItems
        guard !itemsToClean.isEmpty else { return }
        cleanTask?.cancel()

        phase = .cleaning
        consoleOutput = ""
        statusLine = moveToTrash ? L10n.t("正在将选中缓存与残留移至废纸篓...") : L10n.t("正在直接删除选中缓存与残留...")

        let useTrash = moveToTrash
        let batcher = LogBatcher { [weak self] chunk, _ in
            self?.consoleOutput += chunk
        }

        cleanTask = Task {
            let execution = await NativeCleanerEngine.shared.clean(
                items: itemsToClean,
                moveToTrash: useTrash
            ) { chunk in
                batcher.append(chunk)
            }
            batcher.flush()
            guard !Task.isCancelled else { return }

            let count = execution.trashedCount + execution.removedCount
            if count > 0 {
                appState.recordHistory(
                    kind: .clean,
                    title: externalVolumePath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? L10n.t("深度清理"),
                    freedBytes: execution.freedBytes,
                    itemCount: count
                )
            }

            if execution.wasCancelled {
                phase = .idle
                statusLine = L10n.t("已取消清理。")
            } else if execution.failedItems.isEmpty || count > 0 {
                if execution.failedItems.isEmpty {
                    lastFreedSummary = L10n.f("已清理 %@ 项，释放约 %@", "\(count)", ByteFormatter.format(execution.freedBytes))
                } else {
                    lastFreedSummary = L10n.f("已清理 %@ 项（%@ 项未移除），释放约 %@", "\(count)", "\(execution.failedItems.count)", ByteFormatter.format(execution.freedBytes))
                    isConsoleExpanded = true
                }
                phase = .completed
                statusLine = lastFreedSummary ?? L10n.t("清理完成")
            } else {
                phase = .failed(execution.failedItems.first?.reason ?? L10n.t("未能清理任何项目"))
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
        statusLine = L10n.t("已取消当前操作。")
    }

    public func addToWhitelist(item: CleanItem, appState: AppState) {
        do {
            try ConfigStore.shared.addCleanWhitelistPattern(item.path)
            selectedItemIDs.remove(item.id)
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
                    ? L10n.t("所有项目均已在白名单保护中。")
                    : L10n.f("在 %@ 个分类中共发现 %@ 可释放空间。", "\(updatedCategories.count)", ByteFormatter.format(updatedBytes))
            }
            appState.showToast(L10n.f("已将「%@」加入 Clean 保护白名单", item.displayName))
        } catch {
            appState.showToast(L10n.f("更新白名单失败：%@", error.localizedDescription), isError: true)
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
                title: L10n.t("清理日志输出"),
                output: viewModel.consoleOutput,
                isExpanded: $viewModel.isConsoleExpanded,
                onClear: { viewModel.consoleOutput = "" }
            )
            .padding(.horizontal, 24)
            .padding(.bottom, 16)
        }
        .confirmationDialog(
            L10n.t("确认清理 Mac 缓存与残留垃圾？"),
            isPresented: $viewModel.showCleanConfirm,
            titleVisibility: .visible
        ) {
            Button(viewModel.moveToTrash ? L10n.t("移至废纸篓") : L10n.t("立即永久删除"), role: .destructive) {
                viewModel.executeClean(appState: appState)
            }
            Button(L10n.t("取消"), role: .cancel) {}
        } message: {
            let actionText = viewModel.moveToTrash ? L10n.t("移至废纸篓") : L10n.t("直接删除")
            let base = L10n.f(
                "Clean 将%@共 %@ 项，预计释放约 %@。白名单保护路径不会被删除。",
                actionText,
                "\(viewModel.selectedItems.count)",
                ByteFormatter.format(viewModel.selectedBytes)
            )
            if viewModel.selectionIncludesTrash {
                Text(base + "\n" + L10n.t("注意：包含废纸篓中的文件，这些项目将被永久清空且无法恢复！"))
            } else {
                Text(base)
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
                        Text(L10n.t("智能深度清理"))
                            .font(.system(size: 21, weight: .bold, design: .rounded))
                            .foregroundStyle(CleanTheme.textPrimary)
                        if let ext = viewModel.externalVolumePath {
                            StatusPill(URL(fileURLWithPath: ext).lastPathComponent, color: CleanTheme.cyan)
                        }
                    }

                    Text(viewModel.statusLine)
                        .font(.system(size: 13))
                        .foregroundStyle(CleanTheme.textSecondary)
                        .lineLimit(2)

                    if case .reviewReady = viewModel.phase, let result = viewModel.previewResult {
                        HStack(spacing: 16) {
                            Label(
                                L10n.f("已选择 %@ 项（%@）", "\(viewModel.selectedItems.count)", ByteFormatter.format(viewModel.selectedBytes)),
                                systemImage: "checkmark.circle"
                            )
                            .font(.system(size: 13.5, weight: .bold, design: .rounded))
                            .foregroundStyle(CleanTheme.emerald)

                            Label(L10n.f("%@ 个分类", "\(result.categories.count)"), systemImage: "square.stack.3d.up")
                                .font(.system(size: 12.5))
                                .foregroundStyle(CleanTheme.textSecondary)
                        }
                        .padding(.top, 2)
                    } else if case .completed = viewModel.phase, let summary = viewModel.lastFreedSummary {
                        Text(summary)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(CleanTheme.emerald)
                            .padding(.top, 2)
                    } else if appState.totalFreedBytes > 0 {
                        HStack(spacing: 12) {
                            Text(L10n.f("累计已释放 %@", ByteFormatter.format(appState.totalFreedBytes)))
                            if let last = appState.lastCleanedDate {
                                Text(L10n.f("上次清理 %@", last.formatted(date: .abbreviated, time: .shortened)))
                            }
                        }
                        .font(.system(size: 11.5))
                        .foregroundStyle(CleanTheme.textMuted)
                    }
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 8) {
                    HStack(spacing: 8) {
                        if viewModel.phase == .scanning || viewModel.phase == .cleaning {
                            SecondaryOutlineButton(L10n.t("取消"), systemImage: "xmark") {
                                viewModel.cancelCurrentOperation()
                            }
                        }

                        SecondaryOutlineButton(
                            L10n.t("外接磁盘..."),
                            systemImage: "externaldrive",
                            isDisabled: viewModel.phase == .scanning || viewModel.phase == .cleaning
                        ) {
                            chooseExternalVolume()
                        }

                        PrimaryGradientButton(
                            viewModel.phase == .scanning ? L10n.t("扫描中...") : L10n.t("扫描 Mac"),
                            systemImage: "sparkle.magnifyingglass",
                            isLoading: viewModel.phase == .scanning,
                            isDisabled: viewModel.phase == .cleaning
                        ) {
                            viewModel.scanMac(
                                externalPath: viewModel.externalVolumePath,
                                includeSandboxContainers: appState.includeSandboxContainers
                            )
                        }

                        if case .reviewReady = viewModel.phase,
                           let result = viewModel.previewResult,
                           !result.categories.isEmpty {
                            PrimaryGradientButton(
                                L10n.t("立即清理"),
                                systemImage: "sparkles",
                                isLoading: viewModel.phase == .cleaning,
                                isDisabled: viewModel.selectedItemIDs.isEmpty
                            ) {
                                viewModel.showCleanConfirm = true
                            }
                        }
                    }
                    .fixedSize(horizontal: true, vertical: false)

                    Toggle(L10n.t("移至废纸篓（可恢复）"), isOn: $viewModel.moveToTrash)
                        .toggleStyle(.checkbox)
                        .font(.system(size: 11.5))
                        .foregroundStyle(CleanTheme.textMuted)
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
                        .tint(CleanTheme.violet)
                    Text(viewModel.phase == .scanning ? L10n.t("正在分析应用缓存、浏览器残留与构建产物...") : L10n.t("正在安全清理选中项目..."))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(CleanTheme.textPrimary)
                    Text(L10n.t("Clean 会先完成完整预览扫描再展示结果，确保删除前每一项路径都清晰可核对。"))
                        .font(.system(size: 12.5))
                        .foregroundStyle(CleanTheme.textSecondary)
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
                                .foregroundStyle(CleanTheme.emerald)
                            Text(L10n.t("未检测到可清理垃圾"))
                                .font(.system(size: 15, weight: .bold))
                            Text(L10n.t("已扫描路径均已保持整洁或处于白名单保护中。"))
                                .font(.system(size: 12.5))
                                .foregroundStyle(CleanTheme.textSecondary)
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
                        .foregroundStyle(CleanTheme.emerald)
                    Text(L10n.t("Mac 深度清理完成"))
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(CleanTheme.textPrimary)
                    Text(viewModel.lastFreedSummary ?? L10n.t("用户缓存与临时文件已清理完成。"))
                        .font(.system(size: 13))
                        .foregroundStyle(CleanTheme.textSecondary)
                    PrimaryGradientButton(L10n.t("重新扫描"), systemImage: "arrow.clockwise") {
                        viewModel.scanMac(includeSandboxContainers: appState.includeSandboxContainers)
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
                        .foregroundStyle(CleanTheme.coral)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L10n.t("清理过程遇到问题"))
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(CleanTheme.textPrimary)
                        Text(message)
                            .font(.system(size: 12.5))
                            .foregroundStyle(CleanTheme.textSecondary)
                    }
                    Spacer()
                    SecondaryOutlineButton(L10n.t("重新扫描"), systemImage: "arrow.clockwise") {
                        viewModel.scanMac(
                            externalPath: viewModel.externalVolumePath,
                            includeSandboxContainers: appState.includeSandboxContainers
                        )
                    }
                }
            }
        }
    }

    private var idleGuidanceCard: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
            infoCard(
                icon: "checkmark.shield.fill",
                color: CleanTheme.emerald,
                title: L10n.t("先预览、再清理"),
                body: L10n.t("原生安全扫描会先检测缓存、日志与浏览器残留并生成可核对清单，默认移至废纸篓，确认后再清理。")
            )
            infoCard(
                icon: "hammer.fill",
                color: CleanTheme.violet,
                title: L10n.t("开发者缓存识别"),
                body: L10n.t("智能识别 Xcode DerivedData、Homebrew、npm、pnpm、Cargo、uv 及 Docker 构建缓存。")
            )
            infoCard(
                icon: "lock.doc.fill",
                color: CleanTheme.cyan,
                title: L10n.t("原生白名单保护"),
                body: L10n.t("任意项目均可一键加入保护白名单，保存在本地应用支持目录中，后续扫描自动跳过。")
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
                    .foregroundStyle(CleanTheme.textPrimary)
                Text(body)
                    .font(.system(size: 12))
                    .foregroundStyle(CleanTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func categoryCard(_ category: CleanCategory) -> some View {
        let isExpanded = viewModel.expandedCategories.contains(category.id)
        let isAllSelected = viewModel.isCategoryFullySelected(category)
        let isPartial = viewModel.isCategoryPartiallySelected(category)
        let selectedInCategory = category.items.filter { viewModel.selectedItemIDs.contains($0.id) }
        let selectedCategoryBytes = selectedInCategory.reduce(0) { $0 + $1.sizeBytes }

        return GlassCard(padding: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Button {
                        viewModel.toggleCategory(category)
                    } label: {
                        Image(systemName: isAllSelected ? "checkmark.square.fill" : (isPartial ? "minus.square.fill" : "square"))
                            .font(.system(size: 15))
                            .foregroundStyle(isAllSelected || isPartial ? CleanTheme.textPrimary : CleanTheme.textMuted)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L10n.t("勾选或取消勾选此分类"))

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
                                .foregroundStyle(CleanTheme.textMuted)
                                .frame(width: 14)

                            Text(category.name)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(CleanTheme.textPrimary)

                            StatusPill(category.safetyLevel.label, color: safetyColor(category.safetyLevel))

                            Text("\(selectedInCategory.count)/\(category.items.count)")
                                .font(.system(size: 12))
                                .monospacedDigit()
                                .foregroundStyle(CleanTheme.textMuted)

                            Spacer()

                            Text(ByteFormatter.format(selectedCategoryBytes))
                                .font(.system(size: 13.5, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(selectedCategoryBytes > 0 ? CleanTheme.textPrimary : CleanTheme.textMuted)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 13)

                if isExpanded {
                    Divider().overlay(CleanTheme.border)
                    VStack(spacing: 0) {
                        ForEach(category.items) { item in
                            let isSelected = viewModel.selectedItemIDs.contains(item.id)
                            HStack(spacing: 10) {
                                Button {
                                    viewModel.toggleItem(item)
                                } label: {
                                    Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                                        .font(.system(size: 14))
                                        .foregroundStyle(isSelected ? CleanTheme.textPrimary : CleanTheme.textMuted)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(L10n.t("勾选或取消勾选此项"))

                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(item.displayName)
                                            .font(.system(size: 12.5, weight: .medium))
                                            .foregroundStyle(CleanTheme.textPrimary)
                                        if item.isInUse {
                                            StatusPill(L10n.t("运行中"), color: CleanTheme.amber)
                                        }
                                    }
                                    Text(item.path)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(CleanTheme.textMuted)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                                Spacer()
                                if let note = item.note {
                                    Text(note)
                                        .font(.system(size: 11))
                                        .foregroundStyle(CleanTheme.textSecondary)
                                }
                                Text(item.sizeDisplay)
                                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(CleanTheme.textSecondary)
                                    .frame(minWidth: 68, alignment: .trailing)

                                Button {
                                    viewModel.addToWhitelist(item: item, appState: appState)
                                } label: {
                                    Image(systemName: "shield.lefthalf.filled")
                                        .font(.system(size: 12))
                                        .foregroundStyle(CleanTheme.textMuted)
                                        .padding(4)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .help(L10n.t("加入 Clean 保护白名单"))
                                .accessibilityLabel(L10n.t("加入 Clean 保护白名单"))
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            if item.id != category.items.last?.id {
                                Divider().overlay(CleanTheme.border.opacity(0.6)).padding(.leading, 40)
                            }
                        }
                    }
                    .background(CleanTheme.expandedBackground)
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
        case .completed: return CleanTheme.emerald
        case .failed: return CleanTheme.coral
        default: return CleanTheme.violet
        }
    }

    private func safetyColor(_ level: SafetyLevel) -> Color {
        switch level {
        case .safe: return CleanTheme.emerald
        case .review: return CleanTheme.amber
        case .devCache: return CleanTheme.cyan
        }
    }

    private func chooseExternalVolume() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: "/Volumes")
        panel.prompt = L10n.t("扫描此卷")
        if panel.runModal() == .OK, let url = panel.url {
            viewModel.scanMac(
                externalPath: url.path,
                includeSandboxContainers: appState.includeSandboxContainers
            )
        }
    }
}
