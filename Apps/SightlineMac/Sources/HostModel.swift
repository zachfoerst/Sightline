import AppKit
import CoreGraphics
import Foundation
import Observation
import SightlineCapture
import SightlineDiscovery
import SightlineInput
import SightlineProtocol
import SightlineSecurity
import SightlineTransport

enum HostConnectionError: Error, LocalizedError {
    case protocolViolation
    case unauthorized
    case pairingRejected

    var errorDescription: String? {
        switch self {
        case .protocolViolation:
            return "Unexpected message during handshake"
        case .unauthorized:
            return "Client is not authorized"
        case .pairingRejected:
            return "Pairing was rejected"
        }
    }
}

@MainActor
final class HostConnection {
    let id = UUID()
    let rawChannel: MessageChannel
    var encrypted: EncryptedMessageChannel?
    var sender: MessageSender?
    var client: PairedClient?
    var isAuthenticated = false
    var requestedDisplayID: UInt32?
    var connectedAt = Date()
    var macNonce: Data?
    var macEphemeral: EphemeralKeyAgreement?

    init(rawChannel: MessageChannel) {
        self.rawChannel = rawChannel
    }
}

@MainActor
@Observable
final class HostModel {
    struct ConnectedClient: Identifiable {
        let id: UUID
        let name: String
        let model: String
        let connectedAt: Date
        let isStreaming: Bool
    }

    enum StreamingState: Equatable {
        case idle
        case streaming(displayID: UInt32, frames: UInt64)
        case failed(String)
    }

    enum DiagnosticStatus: String {
        case pass
        case warn
        case fail
        case info
    }

    struct DiagnosticItem: Identifiable {
        let id = UUID()
        let title: String
        let detail: String
        let status: DiagnosticStatus
    }

    var displays: [DisplayDescriptor] = []
    var selectedDisplayID: UInt32?
    var pairedClients: [PairedClient] = []
    var connectedClients: [ConnectedClient] = []
    var streamingState: StreamingState = .idle
    var screenRecordingGranted = CapturePermission.isScreenRecordingGranted
    var accessibilityGranted = InputPermission.isAccessibilityGranted
    var isRefreshing = false
    var isAdvertisingLocal = false
    var isLocked = false
    var helperInstalled = false
    var lastError: String?
    var diagnostics: [DiagnosticItem] = []
    var isRunningDiagnostics = false
    var pairingPayload: PairingPayload?
    var pairingPayloadString: String?
    var currentBitrateBps: Int?
    var relayURLString: String
    var wakeToken: String

    let macID: UUID
    let deviceKey: DeviceSigningKey

    @ObservationIgnored private let clientStore = PairedClientStore()
    @ObservationIgnored private var listener: TCPListener?
    @ObservationIgnored private var listenerTask: Task<Void, Never>?
    @ObservationIgnored private var relayChannel: WebSocketMessageChannel?
    @ObservationIgnored private var relayTask: Task<Void, Never>?
    @ObservationIgnored private var relayConnection: HostConnection?
    @ObservationIgnored private var signalingChannel: WebSocketMessageChannel?
    @ObservationIgnored private var webRTCServer: WebRTCServer?
    @ObservationIgnored private var connections: [UUID: HostConnection] = [:]
    @ObservationIgnored private var engine: ScreenCaptureEngine?
    @ObservationIgnored private var encoder: HEVCEncoder?
    @ObservationIgnored private var audioEncoder: AudioPCM16Encoder?
    @ObservationIgnored private var frameTask: Task<Void, Never>?
    @ObservationIgnored private let broadcastHub = BroadcastHub()
    @ObservationIgnored private let helperClient = HelperClient()
    @ObservationIgnored private var frameCount: UInt64 = 0
    @ObservationIgnored private let inputInjector = InputInjector()
    @ObservationIgnored private var lockObservers: [NSObjectProtocol] = []
    @ObservationIgnored private var pendingUnlockNonce: Data?
    @ObservationIgnored private var pendingUnlockExpiry: Date?
    @ObservationIgnored private var currentCaptureDisplayID: UInt32?
    @ObservationIgnored private var networkStarted = false

    init() {
        let defaults = UserDefaults.standard

        if let storedID = defaults.string(forKey: "sightline.macID"),
           let uuid = UUID(uuidString: storedID) {
            macID = uuid
        } else {
            let uuid = UUID()
            defaults.set(uuid.uuidString, forKey: "sightline.macID")
            macID = uuid
        }

        if let storedToken = defaults.string(forKey: "sightline.wakeToken"), !storedToken.isEmpty {
            wakeToken = storedToken
        } else {
            let token = HandshakeCrypto.randomNonce().map { String(format: "%02x", $0) }.joined()
            defaults.set(token, forKey: "sightline.wakeToken")
            wakeToken = token
        }

        relayURLString = defaults.string(forKey: "sightline.relayURL") ?? ""

        do {
            deviceKey = try DeviceSigningKey.loadOrCreate(account: "mac.device-key")
        } catch {
            deviceKey = DeviceSigningKey.software()
            lastError = error.localizedDescription
        }

        loadPairedClients()
        isLocked = Self.currentLockState()
        startLockMonitoring()
        generatePairingPayload()

        Task { [weak self] in
            await self?.refresh()
        }
    }

    var isStreaming: Bool {
        if case .streaming = streamingState { return true }
        return false
    }

    var usePasswordlessUnlock: Bool {
        UserDefaults.standard.bool(forKey: "sightline.passwordlessUnlock")
    }

    var iceServers: [IceServerDescription] {
        let defaults = UserDefaults.standard
        var servers: [IceServerDescription] = []
        let stun = (defaults.string(forKey: "sightline.stunURL") ?? "stun:stun.l.google.com:19302")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !stun.isEmpty {
            servers.append(IceServerDescription(urls: [stun]))
        }
        let turn = (defaults.string(forKey: "sightline.turnURL") ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !turn.isEmpty {
            let username = (defaults.string(forKey: "sightline.turnUsername") ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let credential = (defaults.string(forKey: "sightline.turnCredential") ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            servers.append(
                IceServerDescription(
                    urls: [turn],
                    username: username.isEmpty ? nil : username,
                    credential: credential.isEmpty ? nil : credential
                )
            )
        }
        return servers
    }

    func updateIceSettings(
        stunURL: String,
        turnURL: String,
        turnUsername: String,
        turnCredential: String
    ) {
        let defaults = UserDefaults.standard
        defaults.set(stunURL.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "sightline.stunURL")
        defaults.set(turnURL.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "sightline.turnURL")
        defaults.set(turnUsername.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "sightline.turnUsername")
        defaults.set(turnCredential.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "sightline.turnCredential")
        generatePairingPayload()
        Task { await restartRelayIfConfigured() }
    }

    var selectedDisplay: DisplayDescriptor? {
        displays.first { $0.displayID == selectedDisplayID }
    }

    func refresh() async {
        isRefreshing = true
        defer { isRefreshing = false }

        refreshPermissions()
        helperInstalled = HelperInstaller.status == .enabled
        isLocked = Self.currentLockState()

        do {
            let discoveredDisplays = try await ScreenCaptureEngine.displays()
            displays = discoveredDisplays
            if selectedDisplayID == nil || !discoveredDisplays.contains(where: { $0.displayID == selectedDisplayID }) {
                selectedDisplayID = discoveredDisplays.first(where: \.isMain)?.displayID
                    ?? discoveredDisplays.first?.displayID
            }
        } catch {
            lastError = error.localizedDescription
        }

        await startNetworkingIfNeeded()
    }

    func refreshPermissions() {
        screenRecordingGranted = CapturePermission.isScreenRecordingGranted
        accessibilityGranted = InputPermission.isAccessibilityGranted
    }

    func requestScreenRecording() {
        CapturePermission.requestScreenRecording()
        refreshPermissions()
    }

    func requestAccessibility() {
        InputPermission.requestAccessibility()
        refreshPermissions()
    }

    func loadPairedClients() {
        do {
            pairedClients = try clientStore.load()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func removeClient(_ client: PairedClient) {
        pairedClients.removeAll { $0.id == client.id }
        do {
            try clientStore.save(pairedClients)
            if let connection = connections.values.first(where: { $0.client?.id == client.id }) {
                Task { await closeConnection(connection) }
            }
        } catch {
            lastError = error.localizedDescription
        }
    }

    func generatePairingPayload() {
        let now = Date()
        let relay = relayURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        let payload = PairingPayload(
            macID: macID,
            macName: Host.current().localizedName ?? "Mac",
            macModel: Self.macModelIdentifier(),
            publicKey: deviceKey.publicKey,
            addresses: LocalNetworkInfo.ipv4Addresses(),
            port: WireProtocol.defaultControlPort,
            nonce: HandshakeCrypto.randomNonce(),
            issuedAt: now,
            expiresAt: now.addingTimeInterval(WireProtocol.pairingLifetimeSeconds),
            macAddresses: LocalNetworkInfo.macAddresses(),
            relayURL: relay.isEmpty ? nil : relay,
            wakeToken: wakeToken,
            iceServers: iceServers
        )
        pairingPayload = payload
        pairingPayloadString = try? PairingCodec.encode(payload)
    }

    func updateRelayURL(_ value: String) {
        relayURLString = value
        UserDefaults.standard.set(value, forKey: "sightline.relayURL")
        generatePairingPayload()
        Task { await restartRelayIfConfigured() }
    }

    func runDiagnostics() async {
        isRunningDiagnostics = true
        defer { isRunningDiagnostics = false }

        refreshPermissions()
        var items: [DiagnosticItem] = []

        items.append(
            DiagnosticItem(
                title: "Screen Recording",
                detail: screenRecordingGranted ? "Granted" : "Missing — ScreenCaptureKit cannot capture",
                status: screenRecordingGranted ? .pass : .fail
            )
        )
        items.append(
            DiagnosticItem(
                title: "Accessibility",
                detail: accessibilityGranted ? "Granted" : "Missing — remote input cannot be injected",
                status: accessibilityGranted ? .pass : .fail
            )
        )
        items.append(
            DiagnosticItem(
                title: "Local listener",
                detail: isAdvertisingLocal
                    ? "Bonjour advertising on port \(WireProtocol.defaultControlPort)"
                    : "Not listening — check port \(WireProtocol.defaultControlPort)",
                status: isAdvertisingLocal ? .pass : .fail
            )
        )
        items.append(
            DiagnosticItem(
                title: "Displays",
                detail: displays.isEmpty ? "No displays discovered" : "\(displays.count) display(s) detected",
                status: displays.isEmpty ? .warn : .pass
            )
        )

        let helperStatus = HelperInstaller.status
        switch helperStatus {
        case .enabled:
            items.append(
                DiagnosticItem(
                    title: "Privileged helper",
                    detail: "Registered and enabled",
                    status: .pass
                )
            )
            do {
                let version = try await helperClient.helperVersion()
                items.append(
                    DiagnosticItem(
                        title: "Helper XPC",
                        detail: version,
                        status: .pass
                    )
                )
            } catch {
                items.append(
                    DiagnosticItem(
                        title: "Helper XPC",
                        detail: error.localizedDescription,
                        status: .fail
                    )
                )
            }
        case .requiresApproval:
            items.append(
                DiagnosticItem(
                    title: "Privileged helper",
                    detail: "Requires approval in System Settings → Login Items & Extensions",
                    status: .warn
                )
            )
        default:
            items.append(
                DiagnosticItem(
                    title: "Privileged helper",
                    detail: "Not installed — remote unlock is unavailable",
                    status: .warn
                )
            )
        }

        items.append(
            DiagnosticItem(
                title: "Login window",
                detail: isLocked ? "Screen is locked — unlock path is armed" : "Screen is unlocked",
                status: .info
            )
        )

        let relay = relayURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        if relay.isEmpty {
            items.append(
                DiagnosticItem(
                    title: "Remote relay",
                    detail: "Not configured — LAN-only",
                    status: .info
                )
            )
        } else if let base = URL(string: relay) {
            items.append(
                DiagnosticItem(
                    title: "Remote relay",
                    detail: "Configured at \(relay)",
                    status: .info
                )
            )
            if let healthURL = Self.healthURL(from: base) {
                do {
                    var request = URLRequest(url: healthURL)
                    request.timeoutInterval = 5
                    let (_, response) = try await URLSession.shared.data(for: request)
                    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                    items.append(
                        DiagnosticItem(
                            title: "Relay health",
                            detail: status == 200 ? "Reachable" : "HTTP \(status)",
                            status: status == 200 ? .pass : .warn
                        )
                    )
                } catch {
                    items.append(
                        DiagnosticItem(
                            title: "Relay health",
                            detail: error.localizedDescription,
                            status: .warn
                        )
                    )
                }
            }
        } else {
            items.append(
                DiagnosticItem(
                    title: "Remote relay",
                    detail: "Invalid URL",
                    status: .fail
                )
            )
        }

        items.append(
            DiagnosticItem(
                title: "Wake",
                detail: "Token \(wakeToken.prefix(8))… · \(LocalNetworkInfo.macAddresses().count) MAC address(es)",
                status: LocalNetworkInfo.macAddresses().isEmpty ? .warn : .pass
            )
        )

        diagnostics = items
    }

    private static func healthURL(from base: URL) -> URL? {
        var components = URLComponents(url: base, resolvingAgainstBaseURL: false)
        switch components?.scheme?.lowercased() {
        case "ws":
            components?.scheme = "http"
        case "wss":
            components?.scheme = "https"
        default:
            break
        }
        components?.path = "/healthz"
        components?.query = nil
        return components?.url
    }

    func toggleStreaming() {
        if isStreaming {
            Task { await stopCapture() }
        } else if let displayID = selectedDisplayID {
            Task {
                await startCapture(
                    for: StreamRequest(displayID: displayID),
                    connection: nil
                )
            }
        }
    }

    func startNetworkingIfNeeded() async {
        guard !networkStarted else { return }
        networkStarted = true

        let listener = TCPListener(port: WireProtocol.defaultControlPort)
        do {
            try await listener.start(serviceName: Host.current().localizedName ?? "Mac")
            self.listener = listener
            isAdvertisingLocal = true
            listenerTask = Task { [weak self] in
                for await channel in listener.connections {
                    guard let self else { return }
                    self.acceptConnection(channel)
                }
            }
        } catch {
            lastError = "Could not listen on port \(WireProtocol.defaultControlPort): \(error.localizedDescription)"
            isAdvertisingLocal = false
            networkStarted = false
        }

        await restartRelayIfConfigured()
    }

    private func restartRelayIfConfigured() async {
        if let existing = relayConnection {
            await closeConnection(existing)
            relayConnection = nil
        }
        relayTask?.cancel()
        relayTask = nil
        if let relayChannel {
            await relayChannel.close()
            self.relayChannel = nil
        }
        if let server = webRTCServer {
            await server.stop()
            webRTCServer = nil
        }
        if let signalingChannel {
            await signalingChannel.close()
            self.signalingChannel = nil
        }

        let trimmed = relayURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let base = URL(string: trimmed) else {
            return
        }

        let fallbackRoom = macID.uuidString + WireProtocol.relayFallbackRoomSuffix
        if let fallbackURL = RelayEndpoint.signalURL(base: base, room: fallbackRoom, role: "host") {
            let channel = WebSocketMessageChannel(url: fallbackURL)
            let connection = HostConnection(rawChannel: channel)
            relayChannel = channel
            relayConnection = connection
            connections[connection.id] = connection
            relayTask = Task { [weak self] in
                await self?.runHandshake(for: connection)
            }
        }

        if let signalURL = RelayEndpoint.signalURL(
            base: base,
            room: macID.uuidString,
            role: "host"
        ) {
            let channel = WebSocketMessageChannel(url: signalURL)
            signalingChannel = channel
            let servers = iceServers
            let server = WebRTCServer(
                signaling: channel,
                iceServers: servers
            ) { [weak self] dataChannel in
                Task { @MainActor in
                    self?.acceptConnection(dataChannel)
                }
            }
            webRTCServer = server
            await server.start()
        }
    }

    private func acceptConnection(_ channel: MessageChannel) {
        let connection = HostConnection(rawChannel: channel)
        connections[connection.id] = connection
        Task { [weak self] in
            await self?.runHandshake(for: connection)
        }
    }

    private func runHandshake(for connection: HostConnection) async {
        let rawChannel: MessageChannel = connection.rawChannel
        do {
            let first = try await receiveWireFrame(from: rawChannel)
            guard case .control(.hello(let hello)) = first else {
                throw HostConnectionError.protocolViolation
            }

            let macHello = Hello(
                protocolVersion: .current,
                deviceID: macID,
                deviceName: Host.current().localizedName ?? "Mac",
                deviceModel: Self.macModelIdentifier(),
                publicKey: deviceKey.publicKey,
                ephemeralPublicKey: Data()
            )
            try await sendRawControl(.hello(macHello), over: rawChannel)

            let secondFrame = try await receiveWireFrame(from: rawChannel)
            guard case .control(let second) = secondFrame else {
                throw HostConnectionError.protocolViolation
            }

            var pendingClient: PairedClient?
            var initialAuthRequest: AuthRequest?

            switch second {
            case .pairingRequest(let request):
                let accepted = await handlePairingRequest(request, hello: hello, connection: connection)
                guard accepted else {
                    try? await sendRawControl(
                        .pairingResponse(
                            PairingResponse(
                                macID: macID,
                                clientID: request.clientID,
                                accepted: false,
                                rejectionReason: "Pairing was declined"
                            )
                        ),
                        over: rawChannel
                    )
                    throw HostConnectionError.pairingRejected
                }
                try await sendRawControl(
                    .pairingResponse(
                        PairingResponse(
                            macID: macID,
                            clientID: request.clientID,
                            accepted: true
                        )
                    ),
                    over: rawChannel
                )
                pendingClient = PairedClient(
                    id: request.clientID,
                    name: request.clientName,
                    model: request.clientModel,
                    publicKey: request.clientPublicKey,
                    pairedAt: Date(),
                    lastSeenAt: Date(),
                    isTrustedForUnlock: true
                )

            case .authRequest(let request):
                initialAuthRequest = request

            default:
                throw HostConnectionError.protocolViolation
            }

            let authRequest: AuthRequest
            if let initialAuthRequest {
                authRequest = initialAuthRequest
            } else {
                let frame = try await receiveWireFrame(from: rawChannel)
                guard case .control(.authRequest(let request)) = frame else {
                    throw HostConnectionError.protocolViolation
                }
                authRequest = request
            }

            let client: PairedClient
            if let pendingClient {
                guard authRequest.clientID == pendingClient.id,
                      authRequest.clientPublicKey == pendingClient.publicKey else {
                    throw HostConnectionError.unauthorized
                }
                client = pendingClient
            } else {
                guard let paired = pairedClients.first(where: { $0.id == authRequest.clientID }),
                      paired.publicKey == authRequest.clientPublicKey else {
                    throw HostConnectionError.unauthorized
                }
                client = paired
            }

            guard HandshakeCrypto.verifyAuthRequest(
                authRequest,
                macID: macID,
                expectedPublicKey: client.publicKey
            ) else {
                throw HostConnectionError.unauthorized
            }

            let macEphemeral = EphemeralKeyAgreement()
            let macNonce = HandshakeCrypto.randomNonce()
            let challenge = try HandshakeCrypto.makeAuthChallenge(
                macID: macID,
                clientNonce: authRequest.clientNonce,
                clientEphemeralPublicKey: authRequest.clientEphemeralPublicKey,
                clientID: authRequest.clientID,
                macNonce: macNonce,
                macEphemeral: macEphemeral,
                deviceKey: deviceKey
            )
            connection.macEphemeral = macEphemeral
            connection.macNonce = macNonce
            try await sendRawControl(.authChallenge(challenge), over: rawChannel)

            let responseFrame = try await receiveWireFrame(from: rawChannel)
            guard case .control(.authResponse(let authResponse)) = responseFrame else {
                throw HostConnectionError.protocolViolation
            }
            guard HandshakeCrypto.verifyAuthResponse(
                authResponse,
                clientID: authRequest.clientID,
                macNonce: macNonce,
                macEphemeralPublicKey: macEphemeral.publicKeyData,
                expectedPublicKey: client.publicKey
            ) else {
                throw HostConnectionError.unauthorized
            }

            let sessionKey = try HandshakeCrypto.deriveSessionKey(
                ephemeral: macEphemeral,
                peerEphemeralPublicKeyData: authRequest.clientEphemeralPublicKey,
                clientNonce: authRequest.clientNonce,
                macNonce: macNonce,
                macID: macID,
                clientID: authRequest.clientID
            )
            let cipher = SessionCipher(keyData: sessionKey)
            let encrypted = EncryptedMessageChannel(inner: rawChannel, cipher: cipher)
            let sender = MessageSender { data in
                try await encrypted.send(data)
            }

            connection.encrypted = encrypted
            connection.sender = sender
            connection.client = client
            connection.isAuthenticated = true
            connection.connectedAt = Date()
            connection.macNonce = nil
            connection.macEphemeral = nil

            broadcastHub.add(connection.id, sender: sender)

            if let index = pairedClients.firstIndex(where: { $0.id == client.id }) {
                pairedClients[index].lastSeenAt = Date()
                try? clientStore.save(pairedClients)
            }
            updateConnectedClients()
            sendLockStateIfNeeded(to: connection)

            while true {
                let frame = try await receiveWireFrame(from: encrypted)
                guard case .control(let message) = frame else { continue }
                await handleControl(message, from: connection)
            }
        } catch {
            await closeConnection(connection)
        }
    }

    private func handlePairingRequest(
        _ request: PairingRequest,
        hello: Hello,
        connection: HostConnection
    ) async -> Bool {
        guard let active = pairingPayload else { return false }
        let payload = request.payload
        guard payload.macID == active.macID,
              payload.nonce == active.nonce,
              payload.publicKey == deviceKey.publicKey,
              !payload.isExpired() else {
            return false
        }
        guard request.clientID == hello.deviceID,
              request.clientPublicKey == hello.publicKey else {
            return false
        }
        let signedData = PairingConfirmation.payloadData(
            payloadNonce: payload.nonce,
            clientID: request.clientID,
            clientPublicKey: request.clientPublicKey
        )
        guard DeviceSigningKey.verify(
            request.signature,
            for: signedData,
            publicKey: request.clientPublicKey
        ) else {
            return false
        }
        let expectedCode = PairingConfirmation.code(
            payloadNonce: payload.nonce,
            clientID: request.clientID,
            clientPublicKey: request.clientPublicKey
        )
        guard request.confirmationCode == expectedCode else {
            return false
        }

        let accepted = await askUserToApprovePairing(request)
        guard accepted else { return false }

        let client = PairedClient(
            id: request.clientID,
            name: request.clientName,
            model: request.clientModel,
            publicKey: request.clientPublicKey,
            pairedAt: Date(),
            lastSeenAt: Date(),
            isTrustedForUnlock: true
        )
        do {
            try clientStore.upsert(client)
            pairedClients = try clientStore.load()
            connection.client = client
            generatePairingPayload()
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    private func askUserToApprovePairing(_ request: PairingRequest) async -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "Allow \(request.clientName) to pair?"
        alert.informativeText = "\(request.clientName) (\(request.clientModel)) is requesting access.\n\nConfirmation code: \(request.confirmationCode)\n\nOnly allow this if you just scanned the pairing code."
        alert.addButton(withTitle: "Allow")
        alert.addButton(withTitle: "Deny")
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func handleControl(_ message: ControlMessage, from connection: HostConnection) async {
        switch message {
        case .requestDisplays:
            if displays.isEmpty {
                await refresh()
            }
            sendControl(.displays(displays), to: connection)

        case .startStream(let request):
            connection.requestedDisplayID = request.displayID
            updateConnectedClients()
            await startCapture(for: request, connection: connection)

        case .streamFeedback(let feedback):
            guard feedback.displayID == currentCaptureDisplayID else { break }
            encoder?.updateBitrate(feedback.targetBitrate)
            encoder?.updateFrameRate(feedback.targetFrameRate)
            currentBitrateBps = feedback.targetBitrate

        case .stopStream:
            connection.requestedDisplayID = nil
            updateConnectedClients()
            await stopCaptureIfNeeded()

        case .input(let event):
            refreshPermissions()
            guard accessibilityGranted else { return }
            try? inputInjector.inject(event)

        case .ping(let ping):
            sendControl(
                .pong(
                    Pong(
                        sequence: ping.sequence,
                        sentAtMicros: ping.sentAtMicros,
                        receivedAtMicros: Self.nowMicros()
                    )
                ),
                to: connection
            )

        case .unlockResponse(let response):
            await handleUnlockResponse(response, from: connection)

        case .clipboard(let payload):
            if payload.kind == .text, let text = payload.text {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }

        case .wake, .wakeResult:
            break

        default:
            break
        }
    }

    private func startCapture(for request: StreamRequest, connection: HostConnection?) async {
        refreshPermissions()
        guard screenRecordingGranted else {
            if let connection {
                sendControl(
                    .failure(
                        RemoteFailure(
                            code: "permission",
                            message: "Screen Recording permission is required on the Mac",
                            retryable: false
                        )
                    ),
                    to: connection
                )
            }
            return
        }

        if displays.isEmpty {
            await refresh()
        }
        guard let descriptor = displays.first(where: { $0.displayID == request.displayID }) ?? displays.first else {
            if let connection {
                sendControl(
                    .failure(
                        RemoteFailure(code: "no_display", message: "No display available", retryable: true)
                    ),
                    to: connection
                )
            }
            return
        }

        if currentCaptureDisplayID == descriptor.displayID, engine != nil {
            return
        }

        await stopCapture()

        let frameRate = max(15, min(request.maxFrameRate, descriptor.refreshRate > 0 ? descriptor.refreshRate : 60))
        let configuration = CaptureConfiguration(
            displayID: descriptor.displayID,
            frameRate: frameRate,
            showsCursor: true,
            capturesAudio: true,
            scalesToFit: true
        )
        let captureEngine = ScreenCaptureEngine(configuration: configuration)

        let videoEncoder: HEVCEncoder
        do {
            videoEncoder = try HEVCEncoder(
                configuration: .init(
                    width: descriptor.pixelWidth,
                    height: descriptor.pixelHeight,
                    frameRate: frameRate,
                    averageBitRate: Self.bitrate(for: descriptor, frameRate: frameRate),
                    maxKeyFrameInterval: Int(frameRate * 2)
                ),
                displayID: descriptor.displayID
            )
        } catch {
            lastError = error.localizedDescription
            if let connection {
                sendControl(
                    .failure(
                        RemoteFailure(
                            code: "encoder",
                            message: error.localizedDescription,
                            retryable: false
                        )
                    ),
                    to: connection
                )
            }
            return
        }

        let hub = broadcastHub
        videoEncoder.onFrame = { frame in
            hub.broadcast(.video(frame))
        }

        engine = captureEngine
        encoder = videoEncoder
        audioEncoder = AudioPCM16Encoder()
        currentCaptureDisplayID = descriptor.displayID
        frameCount = 0
        lastError = nil
        currentBitrateBps = Self.bitrate(for: descriptor, frameRate: frameRate)
        streamingState = .streaming(displayID: descriptor.displayID, frames: 0)

        frameTask = Task { [weak self] in
            for await event in captureEngine.events {
                guard let self else { return }
                switch event {
                case .video(let captured):
                    try? videoEncoder.encode(captured.sampleBuffer)
                    self.frameCount += 1
                    if self.frameCount % 15 == 0 {
                        self.streamingState = .streaming(
                            displayID: descriptor.displayID,
                            frames: self.frameCount
                        )
                    }
                case .audio(let sample):
                    guard let audioEncoder = self.audioEncoder,
                          let payload = try? audioEncoder.encode(sample.sampleBuffer),
                          !payload.isEmpty else {
                        break
                    }
                    let frame = CapturedAudioFrame(
                        displayID: descriptor.displayID,
                        presentationTime: sample.presentationTime,
                        payload: payload
                    )
                    self.broadcastHub.broadcast(.audio(frame))
                case .failed(let message):
                    self.lastError = message
                    self.streamingState = .failed(message)
                    self.broadcastHub.broadcastControl(
                        .failure(
                            RemoteFailure(code: "capture", message: message, retryable: true)
                        )
                    )
                case .started, .stopped:
                    break
                }
            }
        }

        do {
            try await captureEngine.start()
        } catch {
            lastError = error.localizedDescription
            streamingState = .failed(error.localizedDescription)
            if let connection {
                sendControl(
                    .failure(
                        RemoteFailure(
                            code: "capture",
                            message: error.localizedDescription,
                            retryable: true
                        )
                    ),
                    to: connection
                )
            }
            await stopCapture()
        }
    }

    private func stopCapture() async {
        frameTask?.cancel()
        frameTask = nil
        encoder?.invalidate()
        encoder = nil
        audioEncoder = nil
        if let engine {
            await engine.stop()
        }
        engine = nil
        currentCaptureDisplayID = nil
        currentBitrateBps = nil
        if case .failed = streamingState {
            return
        }
        streamingState = .idle
    }

    private func stopCaptureIfNeeded() async {
        let anyStreaming = connections.values.contains { $0.requestedDisplayID != nil && $0.isAuthenticated }
        if !anyStreaming {
            await stopCapture()
        }
    }

    private func closeConnection(_ connection: HostConnection) async {
        guard connections.removeValue(forKey: connection.id) != nil else { return }
        broadcastHub.remove(connection.id)
        connection.sender?.finish()
        connection.sender = nil
        connection.encrypted = nil
        connection.isAuthenticated = false
        await connection.rawChannel.close()
        if relayConnection === connection {
            relayConnection = nil
            relayChannel = nil
        }
        updateConnectedClients()
        await stopCaptureIfNeeded()
    }

    private func updateConnectedClients() {
        connectedClients = connections.values.compactMap { connection in
            guard connection.isAuthenticated, let client = connection.client else { return nil }
            return ConnectedClient(
                id: connection.id,
                name: client.name,
                model: client.model,
                connectedAt: connection.connectedAt,
                isStreaming: connection.requestedDisplayID != nil
            )
        }
        .sorted { $0.connectedAt < $1.connectedAt }
    }

    private func sendControl(_ message: ControlMessage, to connection: HostConnection) {
        guard let sender = connection.sender,
              let data = try? WireFrameCodec.encode(.control(message)) else {
            return
        }
        sender.enqueue(data)
    }

    private func sendRawControl(_ message: ControlMessage, over channel: MessageChannel) async throws {
        let data = try WireFrameCodec.encode(.control(message))
        try await channel.send(data)
    }

    private func receiveWireFrame(from channel: MessageChannel) async throws -> WireFrame {
        let data = try await channel.receive()
        return try WireFrameCodec.decode(data)
    }

    private func startLockMonitoring() {
        let center = DistributedNotificationCenter.default()
        lockObservers.append(
            center.addObserver(
                forName: NSNotification.Name("com.apple.screenIsLocked"),
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.handleLockStateChange(locked: true)
                }
            }
        )
        lockObservers.append(
            center.addObserver(
                forName: NSNotification.Name("com.apple.screenIsUnlocked"),
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.handleLockStateChange(locked: false)
                }
            }
        )
    }

    private func handleLockStateChange(locked: Bool) {
        isLocked = locked
        if locked {
            sendUnlockChallenges()
        } else {
            pendingUnlockNonce = nil
            pendingUnlockExpiry = nil
            broadcastHub.broadcastControl(.lockState(LockState(locked: false)))
        }
    }

    private func sendUnlockChallenges() {
        if pendingUnlockNonce == nil || (pendingUnlockExpiry ?? .distantPast) < Date() {
            pendingUnlockNonce = HandshakeCrypto.randomNonce()
            pendingUnlockExpiry = Date().addingTimeInterval(WireProtocol.unlockChallengeLifetimeSeconds)
        }
        guard let nonce = pendingUnlockNonce, let expiry = pendingUnlockExpiry else { return }
        let challenge = UnlockChallenge(
            nonce: nonce,
            expiresAt: expiry,
            requiresBiometry: true,
            requiresCredential: !usePasswordlessUnlock
        )
        for connection in connections.values where connection.isAuthenticated {
            guard connection.client?.isTrustedForUnlock == true else { continue }
            sendControl(.lockState(LockState(locked: true)), to: connection)
            sendControl(.unlockChallenge(challenge), to: connection)
        }
    }

    private func sendLockStateIfNeeded(to connection: HostConnection) {
        guard connection.isAuthenticated else { return }
        sendControl(.lockState(LockState(locked: isLocked)), to: connection)
        guard isLocked, connection.client?.isTrustedForUnlock == true else { return }

        if pendingUnlockNonce == nil || (pendingUnlockExpiry ?? .distantPast) < Date() {
            pendingUnlockNonce = HandshakeCrypto.randomNonce()
            pendingUnlockExpiry = Date().addingTimeInterval(WireProtocol.unlockChallengeLifetimeSeconds)
        }
        guard let nonce = pendingUnlockNonce, let expiry = pendingUnlockExpiry else { return }
        sendControl(
            .unlockChallenge(
                UnlockChallenge(
                    nonce: nonce,
                    expiresAt: expiry,
                    requiresBiometry: true,
                    requiresCredential: !usePasswordlessUnlock
                )
            ),
            to: connection
        )
    }

    private func handleUnlockResponse(_ response: UnlockResponse, from connection: HostConnection) async {
        guard let client = connection.client, client.isTrustedForUnlock else {
            sendControl(
                .unlockResult(UnlockResult(success: false, reason: "This device is not trusted for unlock")),
                to: connection
            )
            return
        }
        guard response.clientID == client.id else {
            sendControl(
                .unlockResult(UnlockResult(success: false, reason: "Client mismatch")),
                to: connection
            )
            return
        }
        guard let nonce = pendingUnlockNonce,
              response.challengeNonce == nonce,
              let expiry = pendingUnlockExpiry,
              Date() <= expiry else {
            sendControl(
                .unlockResult(UnlockResult(success: false, reason: "Unlock challenge expired")),
                to: connection
            )
            issueUnlockChallenge(to: connection)
            return
        }
        guard HandshakeCrypto.verifyUnlockSignature(
            response.signature,
            nonce: nonce,
            clientID: client.id,
            publicKey: client.publicKey
        ) else {
            sendControl(
                .unlockResult(UnlockResult(success: false, reason: "Invalid unlock signature")),
                to: connection
            )
            issueUnlockChallenge(to: connection)
            return
        }
        if usePasswordlessUnlock {
            pendingUnlockNonce = nil
            pendingUnlockExpiry = nil
            do {
                try await helperClient.approveUnlock(ttlSeconds: 30)
                sendControl(.unlockResult(UnlockResult(success: true)), to: connection)
            } catch {
                sendControl(
                    .unlockResult(UnlockResult(success: false, reason: error.localizedDescription)),
                    to: connection
                )
                issueUnlockChallenge(to: connection)
            }
            return
        }

        guard let credential = response.credential, !credential.isEmpty else {
            sendControl(
                .unlockResult(UnlockResult(success: false, reason: "No credential supplied")),
                to: connection
            )
            issueUnlockChallenge(to: connection)
            return
        }

        pendingUnlockNonce = nil
        pendingUnlockExpiry = nil
        do {
            try await helperClient.enterCredential(credential)
            sendControl(.unlockResult(UnlockResult(success: true)), to: connection)
        } catch {
            sendControl(
                .unlockResult(UnlockResult(success: false, reason: error.localizedDescription)),
                to: connection
            )
            issueUnlockChallenge(to: connection)
        }
    }

    private func issueUnlockChallenge(to connection: HostConnection) {
        guard connection.isAuthenticated,
              connection.client?.isTrustedForUnlock == true,
              isLocked else {
            return
        }
        let nonce = HandshakeCrypto.randomNonce()
        let expiry = Date().addingTimeInterval(WireProtocol.unlockChallengeLifetimeSeconds)
        pendingUnlockNonce = nonce
        pendingUnlockExpiry = expiry
        sendControl(
            .unlockChallenge(
                UnlockChallenge(
                    nonce: nonce,
                    expiresAt: expiry,
                    requiresBiometry: true,
                    requiresCredential: !usePasswordlessUnlock
                )
            ),
            to: connection
        )
    }

    private static func currentLockState() -> Bool {
        guard let dictionary = CGSessionCopyCurrentDictionary() as? [String: Any] else {
            return false
        }
        return (dictionary["CGSSessionScreenIsLocked"] as? Bool) ?? false
    }

    private static func macModelIdentifier() -> String {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        guard size > 0 else { return "Mac" }
        var buffer = [CChar](repeating: 0, count: size)
        sysctlbyname("hw.model", &buffer, &size, nil, 0)
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }

    private static func bitrate(for descriptor: DisplayDescriptor, frameRate: Double) -> Int {
        let pixelsPerSecond = Double(descriptor.pixelWidth * descriptor.pixelHeight) * frameRate
        return Int(min(40_000_000, max(4_000_000, pixelsPerSecond * 0.07)))
    }

    private static func nowMicros() -> UInt64 {
        UInt64(Date().timeIntervalSince1970 * 1_000_000)
    }
}
