import SightlineCapture
import SightlineInput
import SightlineProtocol
import SightlineUI
import SwiftUI

struct HostDashboardView: View {
    let model: HostModel

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            detail
        }
        .navigationTitle("Sightline")
        .task { await model.refresh() }
        .preferredColorScheme(.dark)
    }

    private var sidebar: some View {
        List(
            selection: Binding(
                get: { model.selectedDisplayID },
                set: { model.selectedDisplayID = $0 }
            )
        ) {
            Section("Displays") {
                if model.displays.isEmpty {
                    Text("No displays found")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(model.displays) { display in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(display.name)
                                .font(.system(size: 13, weight: .semibold, design: .rounded))
                            Text("\(display.pixelWidth)×\(display.pixelHeight) · \(Int(display.refreshRate)) Hz")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        .tag(display.displayID)
                    }
                }
            }

            Section("Paired Devices") {
                if model.pairedClients.isEmpty {
                    Text("No paired devices yet")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(model.pairedClients) { client in
                        HStack(spacing: 8) {
                            Image(systemName: "iphone")
                                .foregroundStyle(SightlineTheme.accent)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(client.name)
                                    .font(.system(size: 13, weight: .medium, design: .rounded))
                                Text(client.model)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(role: .destructive) {
                                model.removeClient(client)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .navigationSplitViewColumnWidth(min: 240, ideal: 280, max: 340)
        .scrollContentBackground(.hidden)
        .background(SightlineTheme.background)
    }

    private var detail: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header

                if let error = model.lastError {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(SightlineTheme.warning)
                        Text(error)
                            .font(.system(size: 13, design: .rounded))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        SightlineTheme.warning.opacity(0.12),
                        in: RoundedRectangle(cornerRadius: SightlineTheme.compactCornerRadius, style: .continuous)
                    )
                }

                permissionsCard
                diagnosticsCard
                streamingCard
                connectivityCard
                connectedCard
                pairingCard
            }
            .padding(24)
            .frame(maxWidth: 780, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(SightlineTheme.background)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Your Mac")
                    .font(SightlineTheme.titleFont(30))
                    .foregroundStyle(SightlineTheme.textPrimary)
                Text("Native remote control for iPhone, iPad, and foldable.")
                    .font(.system(size: 14, design: .rounded))
                    .foregroundStyle(SightlineTheme.textSecondary)
            }

            Spacer()

            StatusPill(
                text: statusText,
                tint: statusTint
            )

            Button(model.isStreaming ? "Stop Sharing" : "Start Sharing") {
                model.toggleStreaming()
            }
            .buttonStyle(.borderedProminent)
            .tint(SightlineTheme.accent)
            .disabled(model.selectedDisplayID == nil)
        }
    }

    private var diagnosticsCard: some View {
        SectionCard("Diagnostics") {
            HStack {
                Text("Check permissions, helper XPC, relay reachability, lock state, and wake configuration.")
                    .font(.system(size: 12, design: .rounded))
                    .foregroundStyle(SightlineTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button(model.isRunningDiagnostics ? "Running…" : "Run Diagnostics") {
                    Task { await model.runDiagnostics() }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(model.isRunningDiagnostics)
            }

            if !model.diagnostics.isEmpty {
                Divider()
                ForEach(model.diagnostics) { item in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: diagnosticIcon(item.status))
                            .foregroundStyle(diagnosticColor(item.status))
                            .frame(width: 16)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.title)
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                .foregroundStyle(SightlineTheme.textPrimary)
                            Text(item.detail)
                                .font(.system(size: 11, design: .rounded))
                                .foregroundStyle(SightlineTheme.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                    }
                }
            }
        }
    }

    private func diagnosticIcon(_ status: HostModel.DiagnosticStatus) -> String {
        switch status {
        case .pass:
            return "checkmark.circle.fill"
        case .warn:
            return "exclamationmark.triangle.fill"
        case .fail:
            return "xmark.circle.fill"
        case .info:
            return "info.circle.fill"
        }
    }

    private func diagnosticColor(_ status: HostModel.DiagnosticStatus) -> Color {
        switch status {
        case .pass:
            return SightlineTheme.success
        case .warn:
            return SightlineTheme.warning
        case .fail:
            return SightlineTheme.danger
        case .info:
            return SightlineTheme.accent
        }
    }

    private var permissionsCard: some View {
        SectionCard("Permissions") {
            PermissionRow(
                title: "Screen Recording",
                detail: "Required by ScreenCaptureKit to capture displays and audio.",
                granted: model.screenRecordingGranted,
                actionTitle: "Open Settings"
            ) {
                CapturePermission.openSettings()
            }

            Divider()

            PermissionRow(
                title: "Accessibility",
                detail: "Required to inject absolute touch, keyboard, and gesture events.",
                granted: model.accessibilityGranted,
                actionTitle: "Open Settings"
            ) {
                InputPermission.openSettings()
            }

            HStack {
                Button("Re-check") {
                    model.refreshPermissions()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer()

                Text("macOS 15+")
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(SightlineTheme.textTertiary)
            }
        }
    }

    private var streamingCard: some View {
        SectionCard("Streaming") {
            if let display = model.selectedDisplay {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(display.name)
                            .font(.system(size: 15, weight: .semibold, design: .rounded))
                            .foregroundStyle(SightlineTheme.textPrimary)
                        Text("\(display.pixelWidth)×\(display.pixelHeight) at \(Int(display.refreshRate)) Hz · scale \(display.scale, specifier: "%.1f")x")
                            .font(.system(size: 12, design: .rounded))
                            .foregroundStyle(SightlineTheme.textSecondary)
                    }
                    Spacer()
                    StatusPill(text: model.isStreaming ? "Capturing" : "Idle", tint: model.isStreaming ? SightlineTheme.success : SightlineTheme.textSecondary)
                }
            } else {
                Text("Choose a display to stream.")
                    .font(.system(size: 13, design: .rounded))
                    .foregroundStyle(SightlineTheme.textSecondary)
            }

            Divider()

            HStack(spacing: 12) {
                Text("Pipeline")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(SightlineTheme.textSecondary)
                Text("ScreenCaptureKit → VideoToolbox HEVC → WebRTC")
                    .font(SightlineTheme.monoFont(12))
                    .foregroundStyle(SightlineTheme.textPrimary)
                Spacer()
                if case .streaming(_, let frames) = model.streamingState {
                    Text("\(frames) frames")
                        .font(SightlineTheme.monoFont(12))
                        .foregroundStyle(SightlineTheme.textSecondary)
                }
                if let bitrate = model.currentBitrateBps {
                    Text("\(bitrate / 1_000_000) Mbps")
                        .font(SightlineTheme.monoFont(12))
                        .foregroundStyle(SightlineTheme.accent)
                }
            }
        }
    }

    private var connectivityCard: some View {
        SectionCard("Connectivity") {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Local network")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(SightlineTheme.textPrimary)
                    Text("Bonjour \(WireProtocol.bonjourServiceType)")
                        .font(SightlineTheme.monoFont(11))
                        .foregroundStyle(SightlineTheme.textSecondary)
                }
                Spacer()
                StatusPill(
                    text: model.isAdvertisingLocal ? "Advertised" : "Off",
                    tint: model.isAdvertisingLocal ? SightlineTheme.success : SightlineTheme.textSecondary
                )
            }

            Divider()

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Remote access")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(SightlineTheme.textPrimary)
                    Text("WebRTC + TURN relay (no VPN)")
                        .font(.system(size: 11, design: .rounded))
                        .foregroundStyle(SightlineTheme.textSecondary)
                }
                Spacer()
                StatusPill(text: "Not configured", tint: SightlineTheme.warning)
            }
        }
    }

    private var connectedCard: some View {
        SectionCard("Connected Devices") {
            if model.connectedClients.isEmpty {
                Text("No devices connected. Scan the pairing code below from the Sightline iPhone app.")
                    .font(.system(size: 13, design: .rounded))
                    .foregroundStyle(SightlineTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(model.connectedClients) { client in
                    HStack(spacing: 12) {
                        Image(systemName: "iphone")
                            .foregroundStyle(SightlineTheme.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(client.name)
                                .font(.system(size: 13, weight: .semibold, design: .rounded))
                                .foregroundStyle(SightlineTheme.textPrimary)
                            Text(client.model)
                                .font(.system(size: 11, design: .rounded))
                                .foregroundStyle(SightlineTheme.textSecondary)
                        }
                        Spacer()
                        StatusPill(
                            text: client.isStreaming ? "Streaming" : "Connected",
                            tint: client.isStreaming ? SightlineTheme.success : SightlineTheme.accent
                        )
                    }
                }
            }
        }
    }

    private var pairingCard: some View {
        SectionCard("Pair an iPhone or iPad") {
            if let payload = model.pairingPayload,
               let payloadString = model.pairingPayloadString,
               let qrImage = QRCodeImage.make(from: payloadString) {
                HStack(alignment: .top, spacing: 18) {
                    Image(nsImage: qrImage)
                        .interpolation(.none)
                        .resizable()
                        .frame(width: 168, height: 168)
                        .padding(8)
                        .background(
                            Color.white,
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )

                    VStack(alignment: .leading, spacing: 6) {
                        Text(payload.macName)
                            .font(.system(size: 15, weight: .semibold, design: .rounded))
                            .foregroundStyle(SightlineTheme.textPrimary)

                        if !payload.addresses.isEmpty {
                            Text("LAN: \(payload.addresses.joined(separator: ", ")):\(payload.port)")
                                .font(SightlineTheme.monoFont(11))
                                .foregroundStyle(SightlineTheme.textSecondary)
                                .textSelection(.enabled)
                        }

                        if let relay = payload.relayURL {
                            Text("Relay: \(relay)")
                                .font(.system(size: 12, design: .rounded))
                                .foregroundStyle(SightlineTheme.textSecondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }

                        if !payload.macAddresses.isEmpty {
                            Text("MAC: \(payload.macAddresses.joined(separator: ", "))")
                                .font(SightlineTheme.monoFont(11))
                                .foregroundStyle(SightlineTheme.textSecondary)
                                .textSelection(.enabled)
                        }

                        Text("Expires \(payload.expiresAt.formatted(date: .omitted, time: .shortened))")
                            .font(.system(size: 11, design: .rounded))
                            .foregroundStyle(SightlineTheme.textTertiary)

                        HStack(spacing: 8) {
                            Button("Generate New Code") {
                                model.generatePairingPayload()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            Button("Copy Pairing Code") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(payloadString, forType: .string)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    }

                    Spacer()
                }
            } else {
                Text("Unable to generate a pairing code. Check the console for details.")
                    .font(.system(size: 13, design: .rounded))
                    .foregroundStyle(SightlineTheme.textSecondary)
            }
        }
    }

    private var statusText: String {
        switch model.streamingState {
        case .idle:
            return "Idle"
        case .streaming(_, let frames):
            return "Capturing · \(frames) frames"
        case .failed:
            return "Error"
        }
    }

    private var statusTint: Color {
        switch model.streamingState {
        case .idle:
            return SightlineTheme.textSecondary
        case .streaming:
            return SightlineTheme.success
        case .failed:
            return SightlineTheme.danger
        }
    }
}
