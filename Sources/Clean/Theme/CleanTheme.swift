import AppKit
import SwiftUI

public enum CleanTheme {
    private static func adaptive(
        dark: UInt32,
        darkAlpha: CGFloat = 1.0,
        light: UInt32,
        lightAlpha: CGFloat = 1.0
    ) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let hex = isDark ? dark : light
            let alpha = isDark ? darkAlpha : lightAlpha
            let r = CGFloat((hex >> 16) & 0xFF) / 255.0
            let g = CGFloat((hex >> 8) & 0xFF) / 255.0
            let b = CGFloat(hex & 0xFF) / 255.0
            return NSColor(srgbRed: r, green: g, blue: b, alpha: alpha)
        })
    }

    // Translucent glass veils layered over NSVisualEffectView
    public static let canvas = adaptive(dark: 0x101012, darkAlpha: 0.24, light: 0xFFFFFF, lightAlpha: 0.22)
    public static let sidebar = adaptive(dark: 0x0A0A0C, darkAlpha: 0.22, light: 0xFFFFFF, lightAlpha: 0.14)
    public static let surface = adaptive(dark: 0xFFFFFF, darkAlpha: 0.08, light: 0x000000, lightAlpha: 0.045)
    public static let surfaceElevated = adaptive(dark: 0xFFFFFF, darkAlpha: 0.13, light: 0x000000, lightAlpha: 0.075)

    // Specular rim & hairline borders
    public static let border = adaptive(dark: 0xFFFFFF, darkAlpha: 0.14, light: 0x000000, lightAlpha: 0.09)
    public static let borderStrong = adaptive(dark: 0xFFFFFF, darkAlpha: 0.24, light: 0x000000, lightAlpha: 0.16)
    public static let borderHighlight = adaptive(dark: 0xFFFFFF, darkAlpha: 0.28, light: 0xFFFFFF, lightAlpha: 0.80)
    public static let separator = adaptive(dark: 0x2C2C2E, light: 0xDCDCE0)

    public static let trackBackground = adaptive(dark: 0xFFFFFF, darkAlpha: 0.11, light: 0x000000, lightAlpha: 0.08)
    public static let subtleFill = adaptive(dark: 0xFFFFFF, darkAlpha: 0.06, light: 0x000000, lightAlpha: 0.04)
    public static let expandedBackground = adaptive(dark: 0x000000, darkAlpha: 0.22, light: 0x000000, lightAlpha: 0.03)
    public static let consoleBackground = adaptive(dark: 0x000000, darkAlpha: 0.34, light: 0x000000, lightAlpha: 0.05)

    // Crisp monochrome typography
    public static let textPrimary = adaptive(dark: 0xFFFFFF, light: 0x0A0A0A)
    public static let textSecondary = adaptive(dark: 0xFFFFFF, darkAlpha: 0.78, light: 0x0A0A0A, lightAlpha: 0.66)
    public static let textMuted = adaptive(dark: 0xFFFFFF, darkAlpha: 0.58, light: 0x0A0A0A, lightAlpha: 0.48)

    // Monochrome primary accent (Black button in Light Glass, White button in Dark Glass)
    public static let accent = adaptive(dark: 0xF5F5F7, light: 0x111111)
    public static let accentForeground = adaptive(dark: 0x0A0A0A, light: 0xFFFFFF)
    public static let violet = accent
    public static let indigo = adaptive(dark: 0xD4D4D8, light: 0x27272A)
    public static let accentGradient = LinearGradient(
        colors: [
            adaptive(dark: 0xFFFFFF, light: 0x1C1C1E),
            adaptive(dark: 0xE5E5EA, light: 0x050505)
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    // Monochrome-harmonized semantic accents
    public static let emerald = adaptive(dark: 0xF4F4F5, light: 0x18181B)
    public static let cyan = adaptive(dark: 0xD4D4D8, light: 0x3F3F46)
    public static let amber = adaptive(dark: 0xA1A1A6, light: 0x52525B)
    public static let coral = adaptive(dark: 0xF87171, light: 0xB91C1C)

    // Architectural graphite treemap palette
    public static let treemapPalette: [Color] = [
        adaptive(dark: 0xE4E4E7, light: 0x18181B),
        adaptive(dark: 0xD4D4D8, light: 0x27272A),
        adaptive(dark: 0xA1A1AA, light: 0x3F3F46),
        adaptive(dark: 0x71717A, light: 0x52525B),
        adaptive(dark: 0x52525B, light: 0x63636B),
        adaptive(dark: 0xB4B4BC, light: 0x2E2E34),
        adaptive(dark: 0x8E8E98, light: 0x484850),
        adaptive(dark: 0x63636B, light: 0x71717A)
    ]
}

public extension Color {
    init(hex: UInt32, opacity: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: opacity)
    }
}
