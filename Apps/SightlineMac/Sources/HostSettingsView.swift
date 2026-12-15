import ServiceManagement
import SightlineProtocol
import SightlineUI
import SwiftUI

struct HostSettingsView: View {
    let model: HostModel

    @AppStorage("advertiseOnLocalNetwork") private var advertiseOnLocalNetwork = true
    @AppStorage("allowRemoteRelay") private var allowRemoteRelay = false
    @AppStorage("requireBiometricUnlock") private var requireBiometricUnlock = true
    @AppStorage("sightline.passwordlessUnlock") private var passwordlessUnlock = false

    @State private var helperStatus = HelperInstaller.status
    @State private var helperError: String?
    @State private var relayURL = ""
    @State private var stunURL = ""
    @State private var turnURL = ""
    @State private var turnUsername = ""
    @State private var turnCredential = ""

    var body: some View {
        Form {
            Section("Sharing") {
                Toggle("Advertise on local network", isOn: $advertiseOnLocalNetwork)
                Toggle("Allow remote connections through relay", isOn: $allowRemoteRelay)
                Toggle("Require Face ID / Touch ID approval to unlock this Mac", isOn: $requireBiometricUnlock)
                Toggle("Passwordless unlock (SecurityAgent plugin, experimental)", isOn: $passwordlessUnlock)
                Text("Requires SightlineAuthPlugin.bundle installed in /Library/Security/SecurityAgentPlugins and registered for loginwindow. Without it, unlock falls back to credential injection.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section("Remote Relay") {
                TextField("https://relay.example.com", text: $relayURL)
                    .textFieldStyle(.roundedBorder)
                HStack {
                    Button("Apply") {
                        model.updateRelayURL(relayURL.trimmingCharacters(in: .whitespacesAndNewlines))
                    }
                    Button("Clear") {
                        relayURL = ""
                        model.updateRelayURL("")
                    }
                }
                Text("Wake token for the LAN Sentry")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Text(model.wakeToken)
                    .font(SightlineTheme.monoFont(10))
                    .textSelection(.enabled)
            }

            Section("ICE / WebRTC") {
                TextField("STUN URL", text: $stunURL)
                    .textFieldStyle(.roundedBorder)
                TextField("TURN URL (optional)", text: $turnURL)
                    .textFieldStyle(.roundedBorder)
                TextField("TURN username", text: $turnUsername)
                    .textFieldStyle(.roundedBorder)
                SecureField("TURN credential", text: $turnCredential)
                    .textFieldStyle(.roundedBorder)
                Button("Apply ICE Settings") {
                    model.updateIceSettings(
                        stunURL: stunURL,
                        turnURL: turnURL,
                        turnUsername: turnUsername,
                        turnCredential: turnCredential
                    )
                }
                Text("Included in new pairing codes for WebRTC P2P / TURN. Regenerate the pairing code after changing these if you pair a new device.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section("Privileged Helper") {
                HStack {
                    Text("Status")
                    Spacer()
                    Text(helperStatusLabel)
                        .foregroundStyle(.secondary)
                }

                if let helperError {
                    Text(helperError)
                        .font(.system(size: 11))
                        .foregroundStyle(SightlineTheme.danger)
                }

                HStack {
                    Button("Install / Register") {
                        installHelper()
                    }
                    .disabled(helperStatus == .enabled)

                    Button("Uninstall") {
                        uninstallHelper()
                    }
                    .disabled(helperStatus == .notRegistered)
                }
            }

            Section("Permissions") {
                Button("Re-check permissions") {
                    model.refreshPermissions()
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 680)
        .onAppear {
            let defaults = UserDefaults.standard
            relayURL = model.relayURLString
            stunURL = defaults.string(forKey: "sightline.stunURL") ?? "stun:stun.l.google.com:19302"
            turnURL = defaults.string(forKey: "sightline.turnURL") ?? ""
            turnUsername = defaults.string(forKey: "sightline.turnUsername") ?? ""
            turnCredential = defaults.string(forKey: "sightline.turnCredential") ?? ""
            helperStatus = HelperInstaller.status
        }
    }

    private var helperStatusLabel: String {
        switch helperStatus {
        case .enabled:
            return "Enabled"
        case .requiresApproval:
            return "Requires approval in System Settings"
        case .notRegistered:
            return "Not registered"
        case .notFound:
            return "Not found"
        @unknown default:
            return "Unknown"
        }
    }

    private func installHelper() {
        do {
            try HelperInstaller.install()
            helperStatus = HelperInstaller.status
            helperError = nil
        } catch {
            helperError = error.localizedDescription
        }
    }

    private func uninstallHelper() {
        Task {
            do {
                try await HelperInstaller.uninstall()
                helperStatus = HelperInstaller.status
                helperError = nil
            } catch {
                helperError = error.localizedDescription
            }
        }
    }
}

enum HelperInstaller {
    static var status: SMAppService.Status {
        SMAppService.daemon(plistName: WireProtocol.helperPlistName).status
    }

    static func install() throws {
        try SMAppService.daemon(plistName: WireProtocol.helperPlistName).register()
    }

    static func uninstall() async throws {
        try await SMAppService.daemon(plistName: WireProtocol.helperPlistName).unregister()
    }
}
