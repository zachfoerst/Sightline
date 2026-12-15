import SightlineProtocol
import SightlineUI
import SwiftUI

struct MacListView: View {
    let model: ClientModel
    @State private var showingRelaySettings = false
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                header

                if let error = model.lastError {
                    errorBanner(error)
                }

                pairedSection
                discoveredSection
                pairingLink
            }
            .padding(20)
        }
        .background(SightlineTheme.background.ignoresSafeArea())
        .navigationDestination(for: PairedMac.self) { mac in
            SessionView(model: model, mac: mac)
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingRelaySettings = true
                } label: {
                    Image(systemName: "gearshape")
                }
            }
        }
        .sheet(isPresented: $showingRelaySettings) {
            RelaySettingsView(model: model)
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Your Macs")
                    .font(SightlineTheme.titleFont(32))
                    .foregroundStyle(SightlineTheme.textPrimary)
                Text("Pair multiple Macs. Unlock with Face ID. Touch directly.")
                    .font(.system(size: 14, design: .rounded))
                    .foregroundStyle(SightlineTheme.textSecondary)
            }
            Spacer()
            if model.isDiscovering || model.isWaking {
                ProgressView()
                    .controlSize(.small)
            }
        }
        .padding(.top, 8)
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(SightlineTheme.warning)
            Text(message)
                .font(.system(size: 13, design: .rounded))
                .foregroundStyle(SightlineTheme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            SightlineTheme.warning.opacity(0.12),
            in: RoundedRectangle(cornerRadius: SightlineTheme.compactCornerRadius, style: .continuous)
        )
    }

    private var pairedSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Paired")

            if model.pairedMacs.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("No Macs yet")
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .foregroundStyle(SightlineTheme.textPrimary)
                    Text("Pair a Mac with its code to get started.")
                        .font(.system(size: 13, design: .rounded))
                        .foregroundStyle(SightlineTheme.textSecondary)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    SightlineTheme.surface,
                    in: RoundedRectangle(cornerRadius: SightlineTheme.cornerRadius, style: .continuous)
                )
            } else {
                ForEach(model.pairedMacs) { mac in
                    if horizontalSizeClass == .regular {
                        Button {
                            openWindow(id: "session", value: mac)
                        } label: {
                            MacCard(
                                mac: mac,
                                isOnline: model.discoveredMacs.contains { $0.name == mac.name }
                            )
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            macContextMenu(mac)
                        }
                    } else {
                        NavigationLink(value: mac) {
                            MacCard(
                                mac: mac,
                                isOnline: model.discoveredMacs.contains { $0.name == mac.name }
                            )
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            macContextMenu(mac)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func macContextMenu(_ mac: PairedMac) -> some View {
        Button {
            Task { await model.wake(mac) }
        } label: {
            Label("Wake Mac", systemImage: "power")
        }
        if horizontalSizeClass == .regular {
            Button {
                openWindow(id: "session", value: mac)
            } label: {
                Label("Open in New Window", systemImage: "macwindow")
            }
        }
        Button(role: .destructive) {
            model.remove(mac)
        } label: {
            Label("Forget Mac", systemImage: "trash")
        }
    }

    private var discoveredSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Nearby")

            if model.discoveredMacs.isEmpty {
                Text("Looking for Macs running Sightline on this network…")
                    .font(.system(size: 13, design: .rounded))
                    .foregroundStyle(SightlineTheme.textTertiary)
            } else {
                ForEach(model.discoveredMacs) { discovered in
                    HStack(spacing: 12) {
                        Image(systemName: "wifi")
                            .foregroundStyle(SightlineTheme.accent)
                        Text(discovered.name)
                            .font(.system(size: 14, weight: .medium, design: .rounded))
                            .foregroundStyle(SightlineTheme.textPrimary)
                        Spacer()
                        StatusPill(text: "Bonjour", tint: SightlineTheme.accent)
                    }
                    .padding(14)
                    .background(
                        SightlineTheme.surface,
                        in: RoundedRectangle(cornerRadius: SightlineTheme.cornerRadius, style: .continuous)
                    )
                }
            }
        }
    }

    private var pairingLink: some View {
        NavigationLink {
            PairingView(model: model)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "qrcode.viewfinder")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(SightlineTheme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Pair a Mac")
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .foregroundStyle(SightlineTheme.textPrimary)
                    Text("Paste a pairing code or scan a QR code")
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(SightlineTheme.textSecondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(SightlineTheme.textTertiary)
            }
            .padding(16)
            .background(
                SightlineTheme.surface,
                in: RoundedRectangle(cornerRadius: SightlineTheme.cornerRadius, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: SightlineTheme.cornerRadius, style: .continuous)
                    .strokeBorder(SightlineTheme.accent.opacity(0.35), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold, design: .rounded))
            .foregroundStyle(SightlineTheme.textSecondary)
            .textCase(.uppercase)
            .tracking(0.7)
    }
}

private struct RelaySettingsView: View {
    let model: ClientModel

    @Environment(\.dismiss) private var dismiss
    @State private var relayURL = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Remote Relay") {
                    TextField("https://relay.example.com", text: $relayURL)
                        .textFieldStyle(.roundedBorder)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Text("Used when a paired Mac is not reachable on the local network.")
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Relay")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        model.setRelayURL(relayURL.trimmingCharacters(in: .whitespacesAndNewlines))
                        dismiss()
                    }
                }
            }
            .onAppear {
                relayURL = model.relayURLString
            }
        }
    }
}
