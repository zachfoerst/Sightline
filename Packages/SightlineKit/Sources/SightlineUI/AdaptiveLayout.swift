import SwiftUI

public enum SessionLayoutMode: String, Sendable {
    case compact
    case split
    case continuous
}

public struct AdaptiveSessionLayout<Primary: View, Secondary: View>: View {
    private let primary: Primary
    private let secondary: Secondary

    public init(
        @ViewBuilder primary: () -> Primary,
        @ViewBuilder secondary: () -> Secondary
    ) {
        self.primary = primary()
        self.secondary = secondary()
    }

    public var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .trailing) {
                primary
                    .frame(width: proxy.size.width, height: proxy.size.height)
                if Self.mode(for: proxy.size) != .compact {
                    secondary
                        .frame(width: min(340, max(260, proxy.size.width * 0.38)))
                        .padding(12)
                        .background(
                            .ultraThinMaterial,
                            in: RoundedRectangle(cornerRadius: SightlineTheme.cornerRadius, style: .continuous)
                        )
                        .padding(12)
                }
            }
        }
    }

    public static func mode(for size: CGSize) -> SessionLayoutMode {
        if size.width < 640 {
            return .compact
        }
        if size.width < 1024 {
            return .split
        }
        return .continuous
    }
}
