import SightlineSecurity
import SightlineUI
import SwiftUI

struct RootView: View {
    let model: ClientModel

    var body: some View {
        NavigationStack {
            Group {
                if model.isAuthenticated {
                    if model.autoOpenSession, let mac = model.selectedMac {
                        SessionView(model: model, mac: mac)
                    } else {
                        MacListView(model: model)
                    }
                } else {
                    LockedView(model: model)
                }
            }
        }
        .preferredColorScheme(.dark)
        .task { model.startDiscovery() }
        .onDisappear { model.stopDiscovery() }
    }
}

private struct LockedView: View {
    let model: ClientModel

    var body: some View {
        ZStack {
            SightlineTheme.background.ignoresSafeArea()

            VStack(spacing: 24) {
                Image(systemName: "rectangle.on.rectangle.angled")
                    .font(.system(size: 56, weight: .light))
                    .foregroundStyle(SightlineTheme.accent)

                VStack(spacing: 8) {
                    Text("Sightline")
                        .font(SightlineTheme.titleFont(34))
                        .foregroundStyle(SightlineTheme.textPrimary)
                    Text("Face ID protects your paired Macs, pairing keys, and remote unlock.")
                        .font(.system(size: 15, design: .rounded))
                        .foregroundStyle(SightlineTheme.textSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)
                }

                Button {
                    Task { await model.authenticate() }
                } label: {
                    Label("Unlock with \(biometricLabel)", systemImage: biometricSymbol)
                        .font(.system(size: 16, weight: .semibold, design: .rounded))
                        .padding(.horizontal, 20)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
                .tint(SightlineTheme.accent)

                if let error = model.lastError {
                    Text(error)
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(SightlineTheme.danger)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)
                }
            }
            .padding(32)
        }
    }

    private var biometricLabel: String {
        switch BiometricAuthorizer.kind() {
        case .faceID:
            return "Face ID"
        case .touchID:
            return "Touch ID"
        default:
            return "Biometrics"
        }
    }

    private var biometricSymbol: String {
        switch BiometricAuthorizer.kind() {
        case .touchID:
            return "touchid"
        default:
            return "faceid"
        }
    }
}
