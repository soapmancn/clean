import AppKit
import MoleUICore
import SwiftUI

@MainActor
public final class HistoryViewModel: ObservableObject {
    public enum Segment: String, CaseIterable {
        case sessions = "操作会话"
        case deletions = "删除明细"
    }

    @Published public var response: HistoryResponse?
    @Published public var isLoading: Bool = false
    @Published public var segment: Segment = .sessions
    @Published public var searchText: String = ""
    @Published public var errorMessage: String?

    public init() {}

    public func loadIfNeeded() {
        if response == nil && !isLoading {
            load()
        }
    }

    public func load() {
        isLoading = true
        errorMessage = nil
        Task {
            do {
                let result = try await MoleCLIRunner.shared.run(arguments: ["history", "--json", "--limit", "200"])
                response = try MoleJSONParser.parseHistoryResponse(result.stdout)
            } catch {
                errorMessage = error.localizedDescription
            }
            isLoading = false
        }
    }

    public var filteredSessions: [HistorySession] {
        let all = response?.sessions ?? []
        guard !searchText.isEmpty else { return all }
        let q = searchText.lowercased()
        return all.filter { $0.command.lowercased().contains(q) || $0.startedAt.lowercased().contains(q) }
    }

    public var filteredDeletions: [HistoryDeletion] {
        let all = response?.deletions ?? []
        guard !searchText.isEmpty else { return all }
        let q = searchText.lowercased()
        return all.filter { $0.path.lowercased().contains(q) || $0.mode.lowercased().contains(q) }
    }

    public var totalSpaceFreedBytes: Int64 {
        (response?.sessions ?? []).reduce(0) { $0 + $1.sizeBytes }
    }

    public var totalItemsCleaned: Int {
        (response?.sessions ?? []).reduce(0) { $0 + $1.items }
    }
}

public struct HistoryView: View {
    @ObservedObject var viewModel: HistoryViewModel

    public init(viewModel: HistoryViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                headerCard
                summaryRow
                contentCard
            }
            .padding(24)
        }
        .onAppear {
            viewModel.loadIfNeeded()
        }
    }

    private var headerCard: some View {
        GlassCard(padding: 18) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("清理与操作记录")
                        .font(.system(size: 21, weight: .bold, design: .rounded))
                    Text("实时读取自 `mo history --json` 本地审计日志。")
                        .font(.system(size: 12.5))
                        .foregroundStyle(MoleTheme.textSecondary)
                }
                Spacer()
                HStack(spacing: 8) {
                    if let logs = viewModel.response?.logs {
                        SecondaryOutlineButton("操作日志", systemImage: "doc.text") {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: logs.operations)])
                        }
                        SecondaryOutlineButton("删除日志", systemImage: "trash.circle") {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: logs.deletions)])
                        }
                    }
                    PrimaryGradientButton("刷新", systemImage: "arrow.clockwise", isLoading: viewModel.isLoading) {
                        viewModel.load()
                    }
                }
            }
        }
    }

    private var summaryRow: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
            statCard(title: "记录会话数", value: "\(viewModel.response?.sessions.count ?? 0)", color: MoleTheme.violet)
            statCard(title: "累计处理项目", value: "\(viewModel.totalItemsCleaned)", color: MoleTheme.cyan)
            statCard(title: "累计释放空间", value: ByteFormatter.format(viewModel.totalSpaceFreedBytes), color: MoleTheme.emerald)
        }
    }

    private func statCard(title: String, value: String, color: Color) -> some View {
        GlassCard(padding: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(MoleTheme.textSecondary)
                Text(value)
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(color)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var contentCard: some View {
        GlassCard(padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Picker("", selection: $viewModel.segment) {
                        ForEach(HistoryViewModel.Segment.allCases, id: \.rawValue) { seg in
                            Text(seg.rawValue).tag(seg)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 220)

                    Spacer()

                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").foregroundStyle(MoleTheme.textMuted)
                        TextField("筛选记录...", text: $viewModel.searchText)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .frame(width: 220)
                    .background(RoundedRectangle(cornerRadius: 8).fill(MoleTheme.surfaceElevated))
                }

                Divider().overlay(MoleTheme.border)

                if let err = viewModel.errorMessage {
                    Text(err).foregroundStyle(MoleTheme.coral).font(.system(size: 12.5))
                } else if viewModel.segment == .sessions {
                    LazyVStack(spacing: 8) {
                        ForEach(viewModel.filteredSessions) { session in
                            HStack(spacing: 12) {
                                StatusPill(session.command.uppercased(), color: commandColor(session.command))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(session.startedAt)
                                        .font(.system(size: 12.5, weight: .semibold))
                                    Text("\(session.items) 项 · \(session.operationCount) 次操作 · 废纸篓: \(session.actions.trashed), 移除: \(session.actions.removed), 重建: \(session.actions.rebuilt)")
                                        .font(.system(size: 11))
                                        .foregroundStyle(MoleTheme.textSecondary)
                                }
                                Spacer()
                                Text(session.size)
                                    .font(.system(size: 13, weight: .bold, design: .rounded))
                                    .foregroundStyle(session.sizeBytes > 0 ? MoleTheme.emerald : MoleTheme.textMuted)
                            }
                            .padding(.vertical, 5)
                            Divider().overlay(MoleTheme.border.opacity(0.5))
                        }
                    }
                } else {
                    LazyVStack(spacing: 8) {
                        ForEach(viewModel.filteredDeletions) { item in
                            HStack(spacing: 12) {
                                StatusPill(item.mode == "trash" ? "废纸篓" : item.mode, color: item.mode == "trash" ? MoleTheme.cyan : MoleTheme.coral)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.path)
                                        .font(.system(size: 12, design: .monospaced))
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Text(item.timestamp)
                                        .font(.system(size: 11))
                                        .foregroundStyle(MoleTheme.textMuted)
                                }
                                Spacer()
                                Text(ByteFormatter.format(item.sizeBytes))
                                    .font(.system(size: 12.5, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                            }
                            .padding(.vertical, 5)
                            Divider().overlay(MoleTheme.border.opacity(0.5))
                        }
                    }
                }
            }
        }
    }

    private func commandColor(_ cmd: String) -> Color {
        switch cmd.lowercased() {
        case "clean": return MoleTheme.emerald
        case "uninstall": return MoleTheme.coral
        case "optimize": return MoleTheme.cyan
        case "slim": return MoleTheme.violet
        default: return MoleTheme.amber
        }
    }
}
