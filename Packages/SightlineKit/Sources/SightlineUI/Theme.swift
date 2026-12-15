import SwiftUI

public enum SightlineTheme {
    public static let accent = Color(red: 0.35, green: 0.76, blue: 1.0)
    public static let accentMuted = Color(red: 0.24, green: 0.5, blue: 0.76)
    public static let background = Color(red: 0.04, green: 0.05, blue: 0.07)
    public static let surface = Color(red: 0.08, green: 0.09, blue: 0.12)
    public static let surfaceElevated = Color(red: 0.12, green: 0.13, blue: 0.17)
    public static let hairline = Color.white.opacity(0.08)
    public static let textPrimary = Color.white
    public static let textSecondary = Color.white.opacity(0.62)
    public static let textTertiary = Color.white.opacity(0.38)
    public static let success = Color(red: 0.35, green: 0.85, blue: 0.55)
    public static let warning = Color(red: 1.0, green: 0.72, blue: 0.3)
    public static let danger = Color(red: 1.0, green: 0.38, blue: 0.38)

    public static let cornerRadius: CGFloat = 16
    public static let compactCornerRadius: CGFloat = 10
    public static let cardPadding: CGFloat = 16

    public static func titleFont(_ size: CGFloat = 28) -> Font {
        .system(size: size, weight: .semibold, design: .rounded)
    }

    public static func monoFont(_ size: CGFloat = 13) -> Font {
        .system(size: size, weight: .medium, design: .monospaced)
    }
}
