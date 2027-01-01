import AppKit
import Charts
import CleanCore
import SwiftUI

// MARK: - Native macOS Frosted / Liquid Glass Helpers

public struct VisualEffectBlur: NSViewRepresentable {
    public let material: NSVisualEffectView.Material
    public let blendingMode: NSVisualEffectView.BlendingMode
    public let state: NSVisualEffectView.State

    public init(
        material: NSVisualEffectView.Material = .underWindowBackground,
        blendingMode: NSVisualEffectView.BlendingMode = .behindWindow,
        state: NSVisualEffectView.State = .active
    ) {
        self.material = material
        self.blendingMode = blendingMode
        self.state = state
    }

    public func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = state
        return view
    }

    public func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = state
    }
}

public struct WindowGlassConfigurator: NSViewRepresentable {
    public init() {}

    public final class Coordinator {
        var configuredWindowID: ObjectIdentifier?
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    public func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            if let window = view.window {
                let id = ObjectIdentifier(window)
                if context.coordinator.configuredWindowID != id {
                    context.coordinator.configuredWindowID = id
                    configure(window: window)
                }
            }
        }
        return view
    }

    public func updateNSView(_ nsView: NSView, context: Context) {
        guard let window = nsView.window else { return }
        let id = ObjectIdentifier(window)
        guard context.coordinator.configuredWindowID != id else { return }
        context.coordinator.configuredWindowID = id
        DispatchQueue.main.async {
            configure(window: window)
        }
    }

    private func configure(window: NSWindow?) {
        guard let window else { return }
        window.styleMask.insert(.fullSizeContentView)
        window.styleMask.insert(.resizable)
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
    }
}

// MARK: - App Icon Cache

@MainActor
public final class AppIconCache {
    public static let shared = AppIconCache()
    private var cache: [String: NSImage] = [:]

    public func icon(forPath path: String) -> NSImage {
        if let cached = cache[path] {
            return cached
        }
        let img = NSWorkspace.shared.icon(forFile: path)
        img.size = NSSize(width: 64, height: 64)
        cache[path] = img
        return img
    }
}

// MARK: - Glass Card

public struct GlassCard<Content: View>: View {
    private let padding: CGFloat
    private let cornerRadius: CGFloat
    private let content: Content

    public init(
        padding: CGFloat = 16,
        cornerRadius: CGFloat = 16,
        @ViewBuilder content: () -> Content
    ) {
        self.padding = padding
        self.cornerRadius = cornerRadius
        self.content = content()
    }

    public var body: some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(CleanTheme.surface)
                    .overlay(
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [CleanTheme.borderHighlight, CleanTheme.border],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 1
                            )
                    )
            )
    }
}

// MARK: - Buttons

public struct PrimaryGradientButton: View {
    let title: String
    let systemImage: String?
    let isLoading: Bool
    let isDisabled: Bool
    let action: () -> Void

    @State private var isHovered = false

    public init(
        _ title: String,
        systemImage: String? = nil,
        isLoading: Bool = false,
        isDisabled: Bool = false,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.isLoading = isLoading
        self.isDisabled = isDisabled
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .tint(CleanTheme.accentForeground)
                } else if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 13, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
            }
            .foregroundStyle(CleanTheme.accentForeground)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(CleanTheme.accentGradient)
                    .opacity(isHovered && !isDisabled ? 0.88 : 1.0)
            )
            .shadow(color: Color.black.opacity(isDisabled ? 0 : 0.14), radius: 8, y: 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled || isLoading)
        .opacity(isDisabled ? 0.45 : 1.0)
        .onHover { isHovered = $0 }
    }
}

public struct SecondaryOutlineButton: View {
    let title: String
    let systemImage: String?
    let tint: Color
    let isDisabled: Bool
    let action: () -> Void

    @State private var isHovered = false

    public init(
        _ title: String,
        systemImage: String? = nil,
        tint: Color = CleanTheme.textPrimary,
        isDisabled: Bool = false,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.tint = tint
        self.isDisabled = isDisabled
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 12, weight: .medium))
                }
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 13)
            .padding(.vertical, 7.5)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isHovered ? CleanTheme.surfaceElevated : CleanTheme.surface)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(CleanTheme.borderStrong, lineWidth: 1)
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.45 : 1.0)
        .onHover { isHovered = $0 }
    }
}

// MARK: - Status Pill Badge

public struct StatusPill: View {
    let text: String
    let color: Color

    public init(_ text: String, color: Color) {
        self.text = text
        self.color = color
    }

    public var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(
                Capsule()
                    .fill(CleanTheme.subtleFill)
                    .overlay(
                        Capsule()
                            .strokeBorder(CleanTheme.borderStrong, lineWidth: 0.75)
                    )
            )
    }
}

// MARK: - Metric Ring Gauge

public struct MetricRingGauge: View {
    let title: String
    let valueText: String
    let subtitle: String
    let progress: Double
    let colors: [Color]
    let size: CGFloat

    public init(
        title: String,
        valueText: String,
        subtitle: String,
        progress: Double,
        colors: [Color] = [CleanTheme.textPrimary, CleanTheme.textSecondary],
        size: CGFloat = 86
    ) {
        self.title = title
        self.valueText = valueText
        self.subtitle = subtitle
        self.progress = min(1, max(0, progress))
        self.colors = colors
        self.size = size
    }

    public var body: some View {
        VStack(spacing: 10) {
            ZStack {
                Circle()
                    .stroke(CleanTheme.trackBackground, lineWidth: 8)
                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(
                        AngularGradient(colors: colors + [colors.first ?? CleanTheme.textPrimary], center: .center),
                        style: StrokeStyle(lineWidth: 8, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.35), value: progress)

                Text(valueText)
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(CleanTheme.textPrimary)
            }
            .frame(width: size, height: size)

            VStack(spacing: 2) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(CleanTheme.textPrimary)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(CleanTheme.textSecondary)
                    .lineLimit(1)
            }
        }
    }
}

// MARK: - Celestial Orb Illustration

public struct CelestialOrbView: View {
    let systemImage: String
    let isAnimating: Bool
    let accent: Color

    @State private var rotation: Double = 0

    public init(systemImage: String, isAnimating: Bool = false, accent: Color = CleanTheme.textPrimary) {
        self.systemImage = systemImage
        self.isAnimating = isAnimating
        self.accent = accent
    }

    public var body: some View {
        ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        colors: [accent.opacity(0.16), accent.opacity(0.03), .clear],
                        center: .center,
                        startRadius: 8,
                        endRadius: 56
                    )
                )
                .frame(width: 112, height: 112)

            Circle()
                .strokeBorder(
                    AngularGradient(
                        colors: [accent.opacity(0.85), accent.opacity(0.25), accent.opacity(0.08), accent.opacity(0.85)],
                        center: .center
                    ),
                    lineWidth: 2
                )
                .frame(width: 78, height: 78)
                .rotationEffect(.degrees(rotation))

            Circle()
                .fill(CleanTheme.surfaceElevated)
                .frame(width: 64, height: 64)
                .overlay(
                    Circle().strokeBorder(CleanTheme.borderStrong, lineWidth: 1)
                )

            Image(systemName: systemImage)
                .font(.system(size: 26, weight: .medium))
                .foregroundStyle(accent)
        }
        .onAppear {
            if isAnimating { startSpin() }
        }
        .onChange(of: isAnimating) { _, active in
            if active {
                startSpin()
            } else {
                withAnimation(.easeOut(duration: 0.3)) {
                    rotation = 0
                }
            }
        }
    }

    private func startSpin() {
        withAnimation(.linear(duration: 2.8).repeatForever(autoreverses: false)) {
            rotation = 360
        }
    }
}

// MARK: - Collapsible Console Drawer

public struct CollapsibleConsoleDrawer: View {
    let title: String
    let output: String
    @Binding var isExpanded: Bool
    let onClear: (() -> Void)?

    public init(
        title: String = "命令行输出",
        output: String,
        isExpanded: Binding<Bool>,
        onClear: (() -> Void)? = nil
    ) {
        self.title = title
        self.output = output
        self._isExpanded = isExpanded
        self.onClear = onClear
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        isExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 10, weight: .bold))
                        Image(systemName: "terminal")
                            .font(.system(size: 11.5))
                        Text(title)
                            .font(.system(size: 12, weight: .semibold))
                        if !output.isEmpty {
                            Text(L10n.f("（%@ 行）", "\(output.split(separator: "\n").count)"))
                                .font(.system(size: 11))
                                .foregroundStyle(CleanTheme.textMuted)
                        }
                    }
                    .foregroundStyle(CleanTheme.textSecondary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(title)

                Spacer()

                if !output.isEmpty {
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(output, forType: .string)
                    } label: {
                        Label(L10n.t("复制"), systemImage: "doc.on.doc")
                            .font(.system(size: 11))
                            .foregroundStyle(CleanTheme.textSecondary)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L10n.t("复制"))

                    if let onClear {
                        Button(action: onClear) {
                            Label(L10n.t("清空"), systemImage: "trash")
                                .font(.system(size: 11))
                                .foregroundStyle(CleanTheme.textSecondary)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(L10n.t("清空"))
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(CleanTheme.surface)

            if isExpanded {
                Divider().overlay(CleanTheme.border)
                ScrollView {
                    Text(output.isEmpty ? L10n.t("暂无输出内容。") : output)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(output.isEmpty ? CleanTheme.textMuted : CleanTheme.textPrimary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(12)
                }
                .frame(height: 165)
                .background(CleanTheme.consoleBackground)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(CleanTheme.border, lineWidth: 1)
        )
    }
}

// MARK: - Sparkline Card

public struct MetricSparklineSeries: Identifiable {
    public let id = UUID()
    public let index: Int
    public let value: Double
}

public struct SparklineCard: View {
    let title: String
    let value: String
    let subtitle: String
    let points: [Double]
    let color: Color
    let maxY: Double?

    public init(
        title: String,
        value: String,
        subtitle: String,
        points: [Double],
        color: Color,
        maxY: Double? = 100
    ) {
        self.title = title
        self.value = value
        self.subtitle = subtitle
        self.points = points
        self.color = color
        self.maxY = maxY
    }

    public var body: some View {
        GlassCard(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(CleanTheme.textSecondary)
                        Text(value)
                            .font(.system(size: 20, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(CleanTheme.textPrimary)
                    }
                    Spacer()
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(CleanTheme.textMuted)
                }

                let data = points.enumerated().map { MetricSparklineSeries(index: $0.offset, value: $0.element) }
                Chart(data) { pt in
                    AreaMark(
                        x: .value("Tick", pt.index),
                        y: .value("Value", pt.value)
                    )
                    .interpolationMethod(.catmullRom)
                    .foregroundStyle(
                        LinearGradient(
                            colors: [color.opacity(0.26), color.opacity(0.02)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    LineMark(
                        x: .value("Tick", pt.index),
                        y: .value("Value", pt.value)
                    )
                    .interpolationMethod(.catmullRom)
                    .lineStyle(StrokeStyle(lineWidth: 2))
                    .foregroundStyle(color)
                }
                .chartXAxis(.hidden)
                .chartYAxis(.hidden)
                .chartYScale(domain: 0...(maxY ?? max(1, (points.max() ?? 1) * 1.25)))
                .frame(height: 62)
            }
        }
    }
}
