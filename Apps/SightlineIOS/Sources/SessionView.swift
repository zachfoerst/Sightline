import SightlineProtocol
import SightlineRender
import SightlineUI
import SwiftUI

struct SessionView: View {
    let model: ClientModel
    let mac: PairedMac

    @Environment(\.dismiss) private var dismiss
    @State private var modifiers = KeyModifiers()
    @State private var showChrome = true
    @State private var showInspector = false
    @State private var macPassword = ""

    var body: some View {
        videoStage
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .task {
                await model.connect(to: mac)
            }
            .onDisappear {
                model.disconnect()
            }
            .sheet(isPresented: $showInspector) {
                NavigationStack {
                    SessionInspector(model: model, mac: mac)
                        .navigationTitle("Session")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") {
                                    showInspector = false
                                }
                            }
                        }
                }
                .preferredColorScheme(.dark)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
    }

    private var videoStage: some View {
        ZStack {
            Color.black
                .ignoresSafeArea()

            if model.metalController.isAvailable {
                MetalVideoView(controller: model.metalController)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .ignoresSafeArea()
            } else {
                VideoSurfaceView(controller: model.videoController)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .ignoresSafeArea()
            }

            InputSurfaceView(
                displayID: model.activeDisplayID,
                contentAspectRatio: activeAspectRatio
            ) { event in
                model.send(event)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .ignoresSafeArea()

            VStack(spacing: 0) {
                if showChrome {
                    topBar
                }
                Spacer()
                if showChrome {
                    ModifierBar(active: $modifiers) { kind in
                        model.send(.systemGesture(SystemGestureEvent(kind: kind)))
                    }
                    .padding(.bottom, 14)
                    .padding(.horizontal, 12)
                }
            }

            if !showChrome {
                VStack {
                    HStack {
                        Spacer()
                        Button {
                            showChrome = true
                        } label: {
                            Image(systemName: "eye")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(SightlineTheme.textPrimary)
                                .frame(width: 38, height: 38)
                                .background(.ultraThinMaterial, in: Circle())
                        }
                        .padding(.trailing, 14)
                        .padding(.top, 8)
                    }
                    Spacer()
                }
            }

            if model.isMacLocked || model.pendingUnlockChallenge != nil || model.unlockNeedsCredential {
                unlockOverlay
            }

            if let notice = sessionNotice,
               !model.isMacLocked,
               model.pendingUnlockChallenge == nil,
               !model.unlockNeedsCredential {
                VStack {
                    Spacer()
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(SightlineTheme.warning)
                        Text(notice)
                            .font(.system(size: 13, design: .rounded))
                            .foregroundStyle(SightlineTheme.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        .ultraThinMaterial,
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                    )
                    .padding(.horizontal, 16)
                    .padding(.bottom, 84)
                }
            }
        }
        .statusBarHidden(!showChrome)
        .persistentSystemOverlays(showChrome ? .automatic : .hidden)
    }

    private var unlockOverlay: some View {
        ZStack {
            Color.black.opacity(0.55)
                .ignoresSafeArea()

            VStack(spacing: 14) {
                Image(systemName: model.isMacLocked ? "lock.fill" : "lock.open")
                    .font(.system(size: 34, weight: .medium))
                    .foregroundStyle(SightlineTheme.accent)

                Text("Mac is locked")
                    .font(SightlineTheme.titleFont(22))
                    .foregroundStyle(SightlineTheme.textPrimary)

                if model.unlockNeedsCredential {
                    Text("Enter your Mac account password once. It is stored in the iOS Keychain behind Face ID.")
                        .font(.system(size: 13, design: .rounded))
                        .foregroundStyle(SightlineTheme.textSecondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)

                    SecureField("Mac password", text: $macPassword)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 300)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    Button {
                        let password = macPassword
                        macPassword = ""
                        Task { await model.saveUnlockPassword(password) }
                    } label: {
                        Text("Save & Unlock")
                            .font(.system(size: 15, weight: .semibold, design: .rounded))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(SightlineTheme.accent)
                    .disabled(macPassword.isEmpty || model.isUnlocking)
                } else {
                    Button {
                        Task { await model.unlockMac() }
                    } label: {
                        Label(
                            model.isUnlocking ? "Unlocking…" : "Unlock with Face ID",
                            systemImage: "faceid"
                        )
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(SightlineTheme.accent)
                    .disabled(model.isUnlocking || model.pendingUnlockChallenge == nil)
                }

                if let message = model.unlockResultMessage {
                    Text(message)
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(
                            message == "Mac unlocked" ? SightlineTheme.success : SightlineTheme.danger
                        )
                        .multilineTextAlignment(.center)
                }

                Text("You can also unlock the Mac locally. Remote unlock requires the Sightline Helper, Accessibility permission, and your Mac password saved behind Face ID.")
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(SightlineTheme.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(24)
            .background(
                .ultraThinMaterial,
                in: RoundedRectangle(cornerRadius: 22, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(SightlineTheme.hairline, lineWidth: 1)
            )
            .padding(24)
        }
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(SightlineTheme.textPrimary)
                    .frame(width: 36, height: 36)
                    .background(.ultraThinMaterial, in: Circle())
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(mac.name)
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(SightlineTheme.textPrimary)
                Text(connectionLabel)
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(SightlineTheme.textSecondary)
            }

            Spacer()

            LatencyBars(latencyMilliseconds: latencyMilliseconds)

            Button {
                showInspector = true
            } label: {
                Image(systemName: "info.circle")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(SightlineTheme.textPrimary)
                    .frame(width: 36, height: 36)
                    .background(.ultraThinMaterial, in: Circle())
            }

            Button {
                showChrome = false
            } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(SightlineTheme.textPrimary)
                    .frame(width: 36, height: 36)
                    .background(.ultraThinMaterial, in: Circle())
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
    }

    private var connectionLabel: String {
        switch model.connectionState {
        case .disconnected:
            return "Disconnected"
        case .connecting:
            return "Connecting…"
        case .connected(let latency):
            if let latency {
                return "Connected · \(latency) ms"
            }
            return "Connected · encrypted"
        case .failed(let message):
            return "Failed: \(message)"
        }
    }

    private var latencyMilliseconds: Int? {
        if case .connected(let latency) = model.connectionState {
            return latency
        }
        return nil
    }

    private var activeAspectRatio: CGFloat? {
        guard let display = model.displays.first(where: { $0.displayID == model.activeDisplayID }),
              display.pointHeight > 0 else {
            return 16.0 / 10.0
        }
        return CGFloat(display.pointWidth / display.pointHeight)
    }

    private var sessionNotice: String? {
        if let error = model.lastError, !error.isEmpty {
            return error
        }
        if case .connected = model.connectionState, model.displays.isEmpty {
            return "No display available. Grant Screen Recording permission on the Mac, then reconnect."
        }
        return nil
    }
}

private struct SessionInspector: View {
    let model: ClientModel
    let mac: PairedMac

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SectionCard("Connection") {
                    HStack {
                        StatusPill(
                            text: isConnected ? "Connected" : stateLabel,
                            tint: isConnected ? SightlineTheme.success : SightlineTheme.textSecondary
                        )
                        Spacer()
                        LatencyBars(latencyMilliseconds: latency)
                    }
                    Text("LAN: direct encrypted TCP. Remote: encrypted relay.")
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(SightlineTheme.textSecondary)

                    Button {
                        Task { await model.wake(mac) }
                    } label: {
                        Label(model.isWaking ? "Waking…" : "Wake Mac", systemImage: "power")
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(model.isWaking)
                }

                SectionCard("Touch model") {
                    inspectorRow("Direct touch", icon: "hand.tap")
                    inspectorRow("Two-finger scroll", icon: "scroll")
                    inspectorRow("Long-press for right click", icon: "cursorarrow.click.2")
                    inspectorRow("Three-finger swipes for Spaces", icon: "rectangle.3.group")
                    inspectorRow("Hardware keyboard + Pencil", icon: "keyboard")
                }

                SectionCard("Mac") {
                    Text(mac.name)
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundStyle(SightlineTheme.textPrimary)
                    Text(mac.model)
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(SightlineTheme.textSecondary)
                    Text(mac.publicKey.fingerprint)
                        .font(SightlineTheme.monoFont(11))
                        .foregroundStyle(SightlineTheme.textTertiary)
                    if let relay = mac.relayURL, !relay.isEmpty {
                        Text("Relay: \(relay)")
                            .font(.system(size: 11, design: .rounded))
                            .foregroundStyle(SightlineTheme.textTertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            }
            .padding(16)
        }
        .background(SightlineTheme.background)
    }

    private var isConnected: Bool {
        if case .connected = model.connectionState { return true }
        return false
    }

    private var stateLabel: String {
        switch model.connectionState {
        case .connecting:
            return "Connecting"
        case .failed:
            return "Failed"
        default:
            return "Idle"
        }
    }

    private var latency: Int? {
        if case .connected(let latency) = model.connectionState { return latency }
        return nil
    }

    private func inspectorRow(_ title: String, icon: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(SightlineTheme.accent)
                .frame(width: 20)
            Text(title)
                .font(.system(size: 13, design: .rounded))
                .foregroundStyle(SightlineTheme.textPrimary)
        }
    }
}
