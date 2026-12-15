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
            switch Self.mode(for: proxy.size) {
            case .compact:
                primary
            case .split:
                splitLayout
            case .continuous:
                continuousLayout
            }
        }
    }

    @ViewBuilder
    private var splitLayout: some View {
        #if os(macOS)
        HSplitView {
            primary
            secondary
                .frame(minWidth: 280, idealWidth: 320, maxWidth: 380)
        }
        #else
        HStack(spacing: 0) {
            primary
            Divider()
            secondary
                .frame(width: 320)
        }
        #endif
    }

    private var continuousLayout: some View {
        ZStack(alignment: .trailing) {
            primary
            secondary
                .frame(width: 340)
                .padding(12)
                .background(
                    .ultraThinMaterial,
                    in: RoundedRectangle(cornerRadius: SightlineTheme.cornerRadius, style: .continuous)
                )
                .padding()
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
