import Foundation
import Network
import Observation
import SightlineDiscovery
import SightlineProtocol
import SightlineRender
import SightlineSecurity
import SightlineTransport
import UIKit

enum ClientError: Error, LocalizedError {
    case protocolViolation
    case identityMismatch
    case unauthorized
    case pairingRejected(String)
    case noEndpoint
    case timeout

    var errorDescription: String? {
        switch self {
        case .protocolViolation:
            return "Unexpected message from the Mac"
        case .identityMismatch:
            return "The Mac's identity key did not match"
        case .unauthorized:
            return "The Mac rejected this device"
        case .pairingRejected(let reason):
            return reason
        case .noEndpoint:
            return "No reachable address for this Mac"
        case .timeout:
            return "Connection timed out"
        }
    }
}

@MainActor
@Observable
final class ClientModel {
    enum ConnectionState: Equatable {
        case disconnected
        case connecting
        case connected(latencyMilliseconds: Int?)
        case failed(String)
    }

    var pairedMacs: [PairedMac] = []
    var discoveredMacs: [DiscoveredMac] = []
    var selectedMac: PairedMac?
    var isAuthenticated = false
    var isDiscovering = false
    var isWaking = false
    var lastError: String?
    var connectionState: ConnectionState = .disconnected
    var displays: [DisplayDescriptor] = []
    var activeDisplayID: UInt32 = 1
    var isMacLocked = false
    var pendingUnlockChallenge: UnlockChallenge?
    var unlockResultMessage: String?
    var unlockNeedsCredential = false
    var isUnlocking = false
    var autoOpenSession = false
    var relayURLString: String

    let videoController = VideoSurfaceController()
    let metalController = MetalVideoController()
    let audioController = AudioPlaybackController()
    let clientID: UUID
    let deviceKey: DeviceSigningKey

    @ObservationIgnored private let store = PairingStore()
    @ObservationIgnored private let browser = MacBrowser()
    @ObservationIgnored private var discoveryTask: Task<Void, Never>?
    @ObservationIgnored private var readerTask: Task<Void, Never>?
    @ObservationIgnored private var pingTask: Task<Void, Never>?
    @ObservationIgnored private var activeChannel: MessageChannel?
    @ObservationIgnored private var activeEncrypted: EncryptedMessageChannel?
    @ObservationIgnored private var sender: MessageSender?
    @ObservationIgnored private var connectionMac: PairedMac?
    @ObservationIgnored private var pingSequence: UInt32 = 0
    @ObservationIgnored private var targetBitrate = 20_000_000
    @ObservationIgnored private var lastRoundTripMilliseconds: Int?
    @ObservationIgnored private var framesSinceFeedback = 0
    @ObservationIgnored private var lastFeedbackAt = Date()
    @ObservationIgnored private var videoFramesReceived = 0
    @ObservationIgnored private var audioFramesReceived = 0
    @ObservationIgnored private var streamRequested = false

    init() {
        let defaults = UserDefaults.standard
        if let stored = defaults.string(forKey: "sightline.clientID"),
           let uuid = UUID(uuidString: stored) {
            clientID = uuid
        } else {
            let uuid = UUID()
            defaults.set(uuid.uuidString, forKey: "sightline.clientID")
            clientID = uuid
        }

        do {
            deviceKey = try DeviceSigningKey.loadOrCreate(account: "ios.device-key")
        } catch {
            deviceKey = DeviceSigningKey.software()
            lastError = error.localizedDescription
        }

        relayURLString = defaults.string(forKey: "sightline.client.relayURL") ?? ""
        loadPairings()
        log("client init paired=\(pairedMacs.count)")

        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        log("client init args=\(arguments) paired=\(pairedMacs.count)")
        if arguments.contains("--autoauth") {
            isAuthenticated = true
        }
        if let flagIndex = arguments.firstIndex(of: "--autopair"),
           flagIndex + 1 < arguments.count {
            let code = arguments[flagIndex + 1]
            let autoConnect = arguments.contains("--autoconnect")
            let autoSession = arguments.contains("--autosession")
            Task { [weak self] in
                guard let self else { return }
                let paired = await self.pair(from: code)
                self.log("autopair result=\(paired)")
                if paired, autoSession {
                    self.autoOpenSession = true
                }
                if paired, autoConnect {
                    let mac = self.selectedMac ?? self.pairedMacs.last
                    if let mac {
                        self.log("autoconnect to \(mac.name)")
                        try? await Task.sleep(nanoseconds: 400_000_000)
                        await self.connect(to: mac)
                    }
                }
            }
        }
        #endif
    }

    func loadPairings() {
        do {
            pairedMacs = try store.load()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func setRelayURL(_ value: String) {
        relayURLString = value
        UserDefaults.standard.set(value, forKey: "sightline.client.relayURL")
    }

    func authenticate() async {
        do {
            try await BiometricAuthorizer.authenticate(reason: "Unlock Sightline and your paired Macs")
            isAuthenticated = true
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    func startDiscovery() {
        guard discoveryTask == nil else { return }
        isDiscovering = true
        let updates = browser.updates()
        browser.start()
        discoveryTask = Task { [weak self] in
            for await results in updates {
                guard let self else { return }
                self.discoveredMacs = results
            }
        }
    }

    func stopDiscovery() {
        discoveryTask?.cancel()
        discoveryTask = nil
        browser.stop()
        isDiscovering = false
        discoveredMacs = []
    }

    func remove(_ mac: PairedMac) {
        do {
            try store.remove(id: mac.id)
            pairedMacs = try store.load()
            if selectedMac?.id == mac.id {
                selectedMac = nil
            }
        } catch {
            lastError = error.localizedDescription
        }
    }

    @discardableResult
    func pair(from text: String) async -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var openedChannel: MessageChannel?
        log("pair start codeLength=\(trimmed.count)")
        do {
            let payload = try PairingCodec.decode(trimmed)
            log("pair payload macName=\(payload.macName) addresses=\(payload.addresses) port=\(payload.port) relay=\(payload.relayURL ?? "nil")")
            guard !payload.isExpired() else {
                lastError = "That pairing code has expired."
                return false
            }

            await closeSession()
            connectionState = .connecting
            lastError = nil

            let channel = try await openChannel(
                macID: payload.macID,
                addresses: payload.addresses,
                port: payload.port,
                relayURL: payload.relayURL,
                iceServers: payload.iceServers,
                discoveredName: payload.macName
            )
            openedChannel = channel

            let ephemeral = EphemeralKeyAgreement()
            let clientNonce = HandshakeCrypto.randomNonce()

            try await exchangeHello(
                channel: channel,
                ephemeral: ephemeral,
                expectedMacID: payload.macID,
                expectedMacPublicKey: payload.publicKey
            )
            log("pair hello exchanged with Mac")

            let signedData = PairingConfirmation.payloadData(
                payloadNonce: payload.nonce,
                clientID: clientID,
                clientPublicKey: deviceKey.publicKey
            )
            let signature = try deviceKey.sign(signedData)
            let request = PairingRequest(
                payload: payload,
                clientID: clientID,
                clientName: Self.deviceName(),
                clientModel: Self.deviceModel(),
                clientPublicKey: deviceKey.publicKey,
                confirmationCode: PairingConfirmation.code(
                    payloadNonce: payload.nonce,
                    clientID: clientID,
                    clientPublicKey: deviceKey.publicKey
                ),
                signature: signature
            )
            try await sendPlainControl(.pairingRequest(request), over: channel)

            let responseFrame = try await receivePlainFrame(from: channel)
            guard case .control(.pairingResponse(let response)) = responseFrame else {
                throw ClientError.protocolViolation
            }
            guard response.accepted else {
                throw ClientError.pairingRejected(
                    response.rejectionReason ?? "Pairing was declined on the Mac"
                )
            }
            log("pair request accepted by Mac")

            let mac = PairedMac(
                id: payload.macID,
                name: payload.macName,
                model: payload.macModel,
                publicKey: payload.publicKey,
                addresses: payload.addresses,
                port: payload.port,
                pairedAt: Date(),
                lastSeenAt: Date(),
                isTrustedForUnlock: true,
                macAddresses: payload.macAddresses,
                relayURL: payload.relayURL,
                wakeToken: payload.wakeToken,
                iceServers: payload.iceServers
            )
            try store.upsert(mac)
            pairedMacs = try store.load()
            selectedMac = mac

            try await completeAuth(
                channel: channel,
                mac: mac,
                clientEphemeral: ephemeral,
                clientNonce: clientNonce
            )
            openedChannel = nil
            log("pair complete mac=\(mac.name)")
            await closeSession()
            return true
        } catch {
            if let openedChannel, activeChannel == nil {
                await openedChannel.close()
            }
            log("pair failed: \(describe(error))")
            lastError = error.localizedDescription
            connectionState = .failed(error.localizedDescription)
            return false
        }
    }

    func connect(to mac: PairedMac) async {
        await closeSession()
        connectionState = .connecting
        lastError = nil
        selectedMac = mac
        videoFramesReceived = 0
        audioFramesReceived = 0
        streamRequested = false
        log("connect start mac=\(mac.name) addresses=\(mac.addresses) relay=\(mac.relayURL ?? relayURLString)")
        var openedChannel: MessageChannel?

        do {
            let channel = try await openChannel(
                macID: mac.id,
                addresses: mac.addresses,
                port: mac.port,
                relayURL: mac.relayURL,
                iceServers: mac.iceServers,
                discoveredName: mac.name
            )
            openedChannel = channel

            let ephemeral = EphemeralKeyAgreement()
            let clientNonce = HandshakeCrypto.randomNonce()

            try await exchangeHello(
                channel: channel,
                ephemeral: ephemeral,
                expectedMacID: mac.id,
                expectedMacPublicKey: mac.publicKey
            )
            log("connect hello exchanged")
            try await completeAuth(
                channel: channel,
                mac: mac,
                clientEphemeral: ephemeral,
                clientNonce: clientNonce
            )
            openedChannel = nil
            log("connect complete")
        } catch {
            if let openedChannel, activeChannel == nil {
                await openedChannel.close()
            }
            log("connect failed: \(describe(error))")
            connectionState = .failed(error.localizedDescription)
            lastError = error.localizedDescription
            await closeSession(keepFailureState: true)
        }
    }

    func disconnect() {
        Task { await closeSession() }
    }

    func send(_ event: InputEvent) {
        sendControl(.input(event))
    }

    func wake(_ mac: PairedMac) async {
        isWaking = true
        defer { isWaking = false }
        lastError = nil

        var sentAny = false
        for address in mac.macAddresses {
            do {
                try WakeOnLAN.send(macAddress: address)
                sentAny = true
            } catch {
                lastError = error.localizedDescription
            }
        }

        let relayString = (mac.relayURL ?? relayURLString)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let token = mac.wakeToken,
           !token.isEmpty,
           let base = URL(string: relayString),
           let address = mac.macAddresses.first {
            do {
                try await SentryWakeClient.requestWake(
                    relayURL: base,
                    token: token,
                    macAddress: address
                )
                sentAny = true
            } catch {
                lastError = error.localizedDescription
            }
        }

        guard sentAny else {
            lastError = lastError ?? "No wake address is stored for this Mac."
            return
        }

        await closeSession()
        selectedMac = mac
        connectionState = .connecting

        for _ in 0..<12 {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            var channel: MessageChannel?
            do {
                let opened = try await openChannel(
                    macID: mac.id,
                    addresses: mac.addresses,
                    port: mac.port,
                    relayURL: mac.relayURL,
                    iceServers: mac.iceServers,
                    discoveredName: mac.name
                )
                channel = opened
                let ephemeral = EphemeralKeyAgreement()
                let clientNonce = HandshakeCrypto.randomNonce()
                try await exchangeHello(
                    channel: opened,
                    ephemeral: ephemeral,
                    expectedMacID: mac.id,
                    expectedMacPublicKey: mac.publicKey
                )
                try await completeAuth(
                    channel: opened,
                    mac: mac,
                    clientEphemeral: ephemeral,
                    clientNonce: clientNonce
                )
                channel = nil
                return
            } catch {
                if let channel {
                    await channel.close()
                }
                continue
            }
        }

        connectionState = .failed("Mac did not wake in time")
        lastError = "Mac did not wake in time"
    }

    func unlockMac() async {
        guard let mac = selectedMac ?? connectionMac,
              let challenge = pendingUnlockChallenge else {
            return
        }
        isUnlocking = true
        lastError = nil
        defer { isUnlocking = false }

        if challenge.requiresCredential == false {
            do {
                try await BiometricAuthorizer.authenticate(
                    reason: "Unlock \(mac.name) with Face ID"
                )
                try await sendUnlock(password: nil, mac: mac, challenge: challenge)
            } catch {
                unlockResultMessage = error.localizedDescription
                lastError = error.localizedDescription
            }
            return
        }

        do {
            let password = try RemoteUnlockCredentialStore.loadPassword(macID: mac.id)
            guard let password, !password.isEmpty else {
                unlockNeedsCredential = true
                return
            }
            try await sendUnlock(password: password, mac: mac, challenge: challenge)
        } catch {
            unlockResultMessage = error.localizedDescription
            lastError = error.localizedDescription
        }
    }

    func saveUnlockPassword(_ password: String) async {
        guard let mac = selectedMac ?? connectionMac,
              let challenge = pendingUnlockChallenge,
              !password.isEmpty else {
            return
        }
        isUnlocking = true
        lastError = nil
        defer { isUnlocking = false }
        do {
            try RemoteUnlockCredentialStore.save(password: password, macID: mac.id)
            unlockNeedsCredential = false
            try await sendUnlock(password: password, mac: mac, challenge: challenge)
        } catch {
            unlockResultMessage = error.localizedDescription
            lastError = error.localizedDescription
        }
    }

    func clearUnlockMessage() {
        unlockResultMessage = nil
    }

    private func sendUnlock(password: String?, mac: PairedMac, challenge: UnlockChallenge) async throws {
        let signature = try HandshakeCrypto.makeUnlockSignature(
            nonce: challenge.nonce,
            clientID: clientID,
            deviceKey: deviceKey
        )
        let response = UnlockResponse(
            clientID: clientID,
            challengeNonce: challenge.nonce,
            signature: signature,
            credential: password.map { Data($0.utf8) }
        )
        sendControl(.unlockResponse(response))
    }

    private func openChannel(
        macID: UUID,
        addresses: [String],
        port: UInt16,
        relayURL: String?,
        iceServers: [IceServerDescription],
        discoveredName: String?
    ) async throws -> MessageChannel {
        var lastFailure: Error = ClientError.noEndpoint

        if let discoveredName,
           let discovered = discoveredMacs.first(where: { $0.name == discoveredName }) {
            do {
                log("openChannel trying bonjour endpoint for \(discoveredName)")
                let channel = try await connectTCP(endpoint: discovered.endpoint, timeout: 5)
                log("openChannel connected via bonjour endpoint")
                return channel
            } catch {
                log("openChannel bonjour failed: \(describe(error))")
                lastFailure = error
            }
        } else {
            log("openChannel no discovered Mac for name=\(discoveredName ?? "nil") discovered=\(discoveredMacs.map(\.name))")
        }

        for address in addresses {
            do {
                log("openChannel trying \(address):\(port)")
                let channel = try await connectTCP(host: address, port: port, timeout: 4)
                log("openChannel connected to \(address):\(port)")
                return channel
            } catch {
                log("openChannel \(address):\(port) failed: \(describe(error))")
                lastFailure = error
            }
        }

        let relayString = (relayURL ?? relayURLString)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        log("openChannel relay=\(relayString.isEmpty ? "nil" : relayString)")
        if !relayString.isEmpty, let base = URL(string: relayString) {
            if let signalURL = RelayEndpoint.signalURL(
                base: base,
                room: macID.uuidString,
                role: "client"
            ) {
                do {
                    let signaling = WebSocketMessageChannel(url: signalURL)
                    let servers = iceServers.isEmpty
                        ? [IceServerDescription(urls: ["stun:stun.l.google.com:19302"])]
                        : iceServers
                    let connector = WebRTCClientConnector(
                        signaling: signaling,
                        iceServers: servers
                    )
                    return try await connector.connect(timeout: 15)
                } catch {
                    lastFailure = error
                }
            }

            let fallbackRoom = macID.uuidString + WireProtocol.relayFallbackRoomSuffix
            if let fallbackURL = RelayEndpoint.signalURL(
                base: base,
                room: fallbackRoom,
                role: "client"
            ) {
                return WebSocketMessageChannel(url: fallbackURL)
            }
        }

        throw lastFailure
    }

    private func connectTCP(host: String, port: UInt16, timeout: Double) async throws -> NWTCPMessageChannel {
        try await withThrowingTaskGroup(of: NWTCPMessageChannel.self) { group in
            group.addTask {
                try await NWTCPMessageChannel.connect(host: host, port: port)
            }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                throw ClientError.timeout
            }
            guard let result = try await group.next() else {
                throw ClientError.timeout
            }
            group.cancelAll()
            return result
        }
    }

    private func connectTCP(endpoint: NWEndpoint, timeout: Double) async throws -> NWTCPMessageChannel {
        try await withThrowingTaskGroup(of: NWTCPMessageChannel.self) { group in
            group.addTask {
                try await NWTCPMessageChannel.connect(endpoint: endpoint)
            }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                throw ClientError.timeout
            }
            guard let result = try await group.next() else {
                throw ClientError.timeout
            }
            group.cancelAll()
            return result
        }
    }

    private func exchangeHello(
        channel: MessageChannel,
        ephemeral: EphemeralKeyAgreement,
        expectedMacID: UUID,
        expectedMacPublicKey: DevicePublicKey
    ) async throws {
        let hello = Hello(
            protocolVersion: .current,
            deviceID: clientID,
            deviceName: Self.deviceName(),
            deviceModel: Self.deviceModel(),
            publicKey: deviceKey.publicKey,
            ephemeralPublicKey: ephemeral.publicKeyData
        )
        try await sendPlainControl(.hello(hello), over: channel)

        let frame = try await receivePlainFrame(from: channel)
        guard case .control(.hello(let macHello)) = frame else {
            throw ClientError.protocolViolation
        }
        guard macHello.deviceID == expectedMacID,
              macHello.publicKey == expectedMacPublicKey else {
            throw ClientError.identityMismatch
        }
    }

    private func completeAuth(
        channel: MessageChannel,
        mac: PairedMac,
        clientEphemeral: EphemeralKeyAgreement,
        clientNonce: Data
    ) async throws {
        let request = try HandshakeCrypto.makeAuthRequest(
            macID: mac.id,
            clientID: clientID,
            clientName: Self.deviceName(),
            clientModel: Self.deviceModel(),
            deviceKey: deviceKey,
            clientNonce: clientNonce,
            ephemeral: clientEphemeral
        )
        try await sendPlainControl(.authRequest(request), over: channel)

        let challengeFrame = try await receivePlainFrame(from: channel)
        guard case .control(.authChallenge(let challenge)) = challengeFrame else {
            throw ClientError.protocolViolation
        }
        guard HandshakeCrypto.verifyAuthChallenge(
            challenge,
            clientNonce: clientNonce,
            clientEphemeralPublicKey: clientEphemeral.publicKeyData,
            clientID: clientID,
            expectedMacID: mac.id,
            expectedMacPublicKey: mac.publicKey
        ) else {
            throw ClientError.unauthorized
        }

        let response = try HandshakeCrypto.makeAuthResponse(
            clientID: clientID,
            macNonce: challenge.macNonce,
            macEphemeralPublicKey: challenge.macEphemeralPublicKey,
            deviceKey: deviceKey
        )
        try await sendPlainControl(.authResponse(response), over: channel)

        let sessionKey = try HandshakeCrypto.deriveSessionKey(
            ephemeral: clientEphemeral,
            peerEphemeralPublicKeyData: challenge.macEphemeralPublicKey,
            clientNonce: clientNonce,
            macNonce: challenge.macNonce,
            macID: mac.id,
            clientID: clientID
        )
        let cipher = SessionCipher(keyData: sessionKey)
        let encrypted = EncryptedMessageChannel(inner: channel, cipher: cipher)
        let newSender = MessageSender { data in
            try await encrypted.send(data)
        }

        activeChannel = channel
        activeEncrypted = encrypted
        sender = newSender
        connectionMac = mac
        connectionState = .connected(latencyMilliseconds: nil)
        isMacLocked = false
        pendingUnlockChallenge = nil
        unlockResultMessage = nil

        if let index = pairedMacs.firstIndex(where: { $0.id == mac.id }) {
            pairedMacs[index].lastSeenAt = Date()
            try? store.save(pairedMacs)
        }

        startReader(encrypted: encrypted)
        startPingLoop()
        do {
            try audioController.start()
        } catch {
            lastError = error.localizedDescription
        }
        log("session established; requesting displays")
        sendControl(.requestDisplays)
    }

    private func startReader(encrypted: EncryptedMessageChannel) {
        readerTask?.cancel()
        readerTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    let data = try await encrypted.receive()
                    let frame = try WireFrameCodec.decode(data)
                    guard let self else { return }
                    switch frame {
                    case .video(let video):
                        if self.metalController.isAvailable {
                            self.metalController.enqueue(video)
                        } else {
                            self.videoController.enqueue(video)
                        }
                        self.framesSinceFeedback += 1
                        self.videoFramesReceived += 1
                        if self.videoFramesReceived == 1 || self.videoFramesReceived % 120 == 0 {
                            self.log("video frames received=\(self.videoFramesReceived) keyframe=\(video.isKeyframe) bytes=\(video.payload.count)")
                        }
                    case .audio(let audio):
                        self.audioController.enqueue(audio)
                        self.audioFramesReceived += 1
                        if self.audioFramesReceived == 1 || self.audioFramesReceived % 200 == 0 {
                            self.log("audio frames received=\(self.audioFramesReceived) bytes=\(audio.payload.count)")
                        }
                    case .control(let message):
                        self.handleControl(message)
                    }
                } catch {
                    guard let self else { return }
                    if !Task.isCancelled {
                        self.log("reader ended: \(self.describe(error))")
                        self.connectionState = .failed(error.localizedDescription)
                        self.lastError = error.localizedDescription
                        await self.closeSession(keepFailureState: true)
                    }
                    break
                }
            }
        }
    }

    private func startPingLoop() {
        pingTask?.cancel()
        pingTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard let self, let sender = self.sender else { continue }
                self.pingSequence &+= 1
                let ping = Ping(sequence: self.pingSequence, sentAtMicros: Self.nowMicros())
                if let data = try? WireFrameCodec.encode(.control(.ping(ping))) {
                    sender.enqueue(data)
                }
                self.sendAdaptiveFeedback()
            }
        }
    }

    private func sendAdaptiveFeedback() {
        guard let display = displays.first(where: { $0.displayID == activeDisplayID }) else {
            return
        }
        let now = Date()
        let elapsed = max(0.5, now.timeIntervalSince(lastFeedbackAt))
        let fps = Double(framesSinceFeedback) / elapsed
        let roundTrip = lastRoundTripMilliseconds ?? 0
        let cap = Self.maxBitrate(for: display)

        if fps < 25 || roundTrip > 180 {
            targetBitrate = max(4_000_000, Int(Double(targetBitrate) * 0.8))
        } else if fps > 45 && roundTrip < 100 {
            targetBitrate = min(cap, Int(Double(targetBitrate) * 1.1))
        }
        targetBitrate = min(cap, max(4_000_000, targetBitrate))

        sendControl(
            .streamFeedback(
                StreamFeedback(
                    displayID: activeDisplayID,
                    targetBitrate: targetBitrate,
                    targetFrameRate: min(60, max(30, display.refreshRate)),
                    roundTripMilliseconds: roundTrip,
                    receivedFramesPerSecond: fps
                )
            )
        )

        framesSinceFeedback = 0
        lastFeedbackAt = now
    }

    private static func maxBitrate(for display: DisplayDescriptor) -> Int {
        let pixelsPerSecond = Double(display.pixelWidth * display.pixelHeight) * 60
        return Int(min(40_000_000, max(4_000_000, pixelsPerSecond * 0.07)))
    }

    private func handleControl(_ message: ControlMessage) {
        switch message {
        case .displays(let list):
            displays = list
            let chosen = list.first(where: { $0.displayID == activeDisplayID }) ?? list.first
            log("control displays count=\(list.count) chosen=\(chosen?.displayID ?? 0)")
            if let chosen {
                activeDisplayID = chosen.displayID
                targetBitrate = Self.maxBitrate(for: chosen)
                framesSinceFeedback = 0
                lastFeedbackAt = Date()
                streamRequested = true
                log("sending startStream for display=\(chosen.displayID)")
                sendControl(
                    .startStream(
                        StreamRequest(
                            displayID: chosen.displayID,
                            preferredCodec: .hevc,
                            maxWidth: chosen.pixelWidth,
                            maxHeight: chosen.pixelHeight,
                            maxFrameRate: min(60, max(30, chosen.refreshRate)),
                            wantsAudio: true,
                            wantsHDR: false
                        )
                    )
                )
            }

        case .lockState(let state):
            isMacLocked = state.locked
            if !state.locked {
                pendingUnlockChallenge = nil
                unlockResultMessage = nil
                log("Mac unlocked; re-requesting displays")
                sendControl(.requestDisplays)
            }

        case .unlockChallenge(let challenge):
            pendingUnlockChallenge = challenge
            isMacLocked = true
            unlockResultMessage = nil

        case .unlockResult(let result):
            isUnlocking = false
            if result.success {
                pendingUnlockChallenge = nil
                isMacLocked = false
                unlockNeedsCredential = false
                unlockResultMessage = "Mac unlocked"
            } else {
                unlockResultMessage = result.reason ?? "Unlock failed"
            }

        case .pong(let pong):
            let now = Self.nowMicros()
            let rttMicros = now >= pong.sentAtMicros ? now - pong.sentAtMicros : 0
            let milliseconds = Int(rttMicros / 1000)
            lastRoundTripMilliseconds = milliseconds
            connectionState = .connected(latencyMilliseconds: milliseconds)

        case .failure(let failure):
            log("control failure code=\(failure.code) message=\(failure.message)")
            lastError = failure.message

        default:
            break
        }
    }

    private func sendControl(_ message: ControlMessage) {
        guard let sender,
              let data = try? WireFrameCodec.encode(.control(message)) else {
            return
        }
        sender.enqueue(data)
    }

    private func sendPlainControl(_ message: ControlMessage, over channel: MessageChannel) async throws {
        let data = try WireFrameCodec.encode(.control(message))
        try await channel.send(data)
    }

    private func receivePlainFrame(from channel: MessageChannel) async throws -> WireFrame {
        let data = try await channel.receive()
        return try WireFrameCodec.decode(data)
    }

    private func closeSession(keepFailureState: Bool = false) async {
        log("closeSession keepFailureState=\(keepFailureState)")
        readerTask?.cancel()
        readerTask = nil
        pingTask?.cancel()
        pingTask = nil
        audioController.stop()
        metalController.reset()
        sender?.finish()
        sender = nil
        activeEncrypted = nil
        if let activeChannel {
            await activeChannel.close()
        }
        activeChannel = nil
        connectionMac = nil
        pendingUnlockChallenge = nil
        unlockNeedsCredential = false
        isUnlocking = false
        if !keepFailureState {
            connectionState = .disconnected
            isMacLocked = false
            unlockResultMessage = nil
        }
    }

    private func log(_ message: String) {
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(message)\n"
        guard let documents = FileManager.default.urls(
            for: .documentDirectory,
            in: .userDomainMask
        ).first else {
            return
        }
        try? FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
        let fileURL = documents.appendingPathComponent("sightline.log")
        let existing = (try? Data(contentsOf: fileURL)) ?? Data()
        try? (existing + Data(line.utf8)).write(to: fileURL)
    }

    private func describe(_ error: Error) -> String {
        let nsError = error as NSError
        return "\(String(reflecting: error)) [domain=\(nsError.domain) code=\(nsError.code)] \(nsError.localizedDescription)"
    }

    private static func deviceName() -> String {
        UIDevice.current.name
    }

    private static func deviceModel() -> String {
        "\(UIDevice.current.model) · \(UIDevice.current.systemName) \(UIDevice.current.systemVersion)"
    }

    private static func nowMicros() -> UInt64 {
        UInt64(Date().timeIntervalSince1970 * 1_000_000)
    }
}
