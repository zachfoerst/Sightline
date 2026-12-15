import SightlineProtocol
import SwiftUI

public struct StatusPill: View {
    public let text: String
    public let tint: Color

    public init(text: String, tint: Color) {
        self.text = text
        self.tint = tint
    }

    public var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(tint.opacity(0.14), in: Capsule())
    }
}

public struct SectionCard<Content: View>: View {
    private let title: String
    private let content: Content

    public init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(SightlineTheme.textSecondary)
                .textCase(.uppercase)
                .tracking(0.7)
            content
        }
        .padding(SightlineTheme.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            SightlineTheme.surface,
            in: RoundedRectangle(cornerRadius: SightlineTheme.cornerRadius, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: SightlineTheme.cornerRadius, style: .continuous)
                .strokeBorder(SightlineTheme.hairline, lineWidth: 1)
        )
    }
}

public struct PermissionRow: View {
    public let title: String
    public let detail: String
    public let granted: Bool
    public let actionTitle: String
    public let action: () -> Void

    public init(
        title: String,
        detail: String,
        granted: Bool,
        actionTitle: String = "Grant",
        action: @escaping () -> Void
    ) {
        self.title = title
        self.detail = detail
        self.granted = granted
        self.actionTitle = actionTitle
        self.action = action
    }

    public var body: some View {
        HStack(spacing: 12) {
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(granted ? SightlineTheme.success : SightlineTheme.warning)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(SightlineTheme.textPrimary)
                Text(detail)
                    .font(.system(size: 12, weight: .regular, design: .rounded))
                    .foregroundStyle(SightlineTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            if !granted {
                Button(actionTitle, action: action)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .tint(SightlineTheme.accent)
            }
        }
    }
}

public struct MacCard: View {
    public let mac: PairedMac
    public let isOnline: Bool

    public init(mac: PairedMac, isOnline: Bool) {
        self.mac = mac
        self.isOnline = isOnline
    }

    public var body: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(SightlineTheme.surfaceElevated)
                Image(systemName: "laptopcomputer")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(SightlineTheme.accent)
            }
            .frame(width: 44, height: 44)

            VStack(alignment: .leading, spacing: 3) {
                Text(mac.name)
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                    .foregroundStyle(SightlineTheme.textPrimary)
                Text(mac.model)
                    .font(.system(size: 12, weight: .regular, design: .rounded))
                    .foregroundStyle(SightlineTheme.textSecondary)
            }

            Spacer(minLength: 8)

            StatusPill(
                text: isOnline ? "Online" : "Paired",
                tint: isOnline ? SightlineTheme.success : SightlineTheme.textSecondary
            )

            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(SightlineTheme.textTertiary)
        }
        .padding(14)
        .background(
            SightlineTheme.surface,
            in: RoundedRectangle(cornerRadius: SightlineTheme.cornerRadius, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: SightlineTheme.cornerRadius, style: .continuous)
                .strokeBorder(SightlineTheme.hairline, lineWidth: 1)
        )
    }
}

public struct ModifierBar: View {
    @Binding public var active: KeyModifiers
    public let onSystemGesture: (SystemGestureKind) -> Void

    public init(active: Binding<KeyModifiers>, onSystemGesture: @escaping (SystemGestureKind) -> Void) {
        self._active = active
        self.onSystemGesture = onSystemGesture
    }

    public var body: some View {
        HStack(spacing: 6) {
            modifierButton(.command, label: "⌘")
            modifierButton(.control, label: "⌃")
            modifierButton(.option, label: "⌥")
            modifierButton(.shift, label: "⇧")
            Divider().frame(height: 20)
            systemButton("Mission Control", icon: "rectangle.3.group") {
                onSystemGesture(.missionControl)
            }
            systemButton("Windows", icon: "macwindow.on.rectangle") {
                onSystemGesture(.applicationWindows)
            }
            systemButton("App Switcher", icon: "arrow.left.arrow.right.square") {
                onSystemGesture(.appSwitcher)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(SightlineTheme.hairline, lineWidth: 1))
    }

    private func modifierButton(_ modifier: KeyModifiers, label: String) -> some View {
        Button {
            if active.contains(modifier) {
                active.remove(modifier)
            } else {
                active.insert(modifier)
            }
        } label: {
            Text(label)
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .frame(width: 30, height: 30)
        }
        .buttonStyle(.plain)
        .foregroundStyle(active.contains(modifier) ? SightlineTheme.accent : SightlineTheme.textPrimary)
        .background(
            active.contains(modifier) ? SightlineTheme.accent.opacity(0.18) : Color.clear,
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
    }

    private func systemButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .labelStyle(.iconOnly)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 30, height: 30)
        }
        .buttonStyle(.plain)
        .foregroundStyle(SightlineTheme.textSecondary)
    }
}

public struct LatencyBars: View {
    public let latencyMilliseconds: Int?

    public init(latencyMilliseconds: Int?) {
        self.latencyMilliseconds = latencyMilliseconds
    }

    public var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(0..<4, id: \.self) { index in
                RoundedRectangle(cornerRadius: 1)
                    .frame(width: 3, height: CGFloat(5 + index * 3))
                    .foregroundStyle(color(for: index))
            }
        }
    }

    private var activeBars: Int {
        guard let latencyMilliseconds else { return 0 }
        switch latencyMilliseconds {
        case ..<60:
            return 4
        case ..<120:
            return 3
        case ..<220:
            return 2
        default:
            return 1
        }
    }

    private func color(for index: Int) -> Color {
        if index < activeBars {
            return activeBars >= 3 ? SightlineTheme.success : SightlineTheme.warning
        }
        return SightlineTheme.textTertiary.opacity(0.4)
    }
}

public struct PairingCodeView: View {
    public let code: String

    public init(code: String) {
        self.code = code
    }

    public var body: some View {
        HStack(spacing: 8) {
            ForEach(Array(code.enumerated()), id: \.offset) { _, character in
                Text(String(character))
                    .font(.system(size: 24, weight: .semibold, design: .monospaced))
                    .foregroundStyle(SightlineTheme.textPrimary)
                    .frame(width: 28)
            }
        }
        .padding(12)
        .background(
            SightlineTheme.surfaceElevated,
            in: RoundedRectangle(cornerRadius: SightlineTheme.compactCornerRadius, style: .continuous)
        )
    }
}
