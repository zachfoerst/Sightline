import Foundation
import SightlineProtocol
@preconcurrency import WebRTC

public enum WebRTCTransportError: Error, LocalizedError {
    case peerConnectionFailed
    case dataChannelFailed
    case offerFailed(String)
    case answerFailed(String)
    case timeout
    case closed

    public var errorDescription: String? {
        switch self {
        case .peerConnectionFailed:
            return "Unable to create WebRTC peer connection"
        case .dataChannelFailed:
            return "WebRTC data channel failed"
        case .offerFailed(let message):
            return "WebRTC offer failed: \(message)"
        case .answerFailed(let message):
            return "WebRTC answer failed: \(message)"
        case .timeout:
            return "WebRTC connection timed out"
        case .closed:
            return "WebRTC transport closed"
        }
    }
}

enum WebRTCSupport {
    static let mediaConstraints = RTCMediaConstraints(
        mandatoryConstraints: nil,
        optionalConstraints: nil
    )

    static func configuration(
        iceServers: [IceServerDescription],
        forceRelay: Bool = false
    ) -> RTCConfiguration {
        let config = RTCConfiguration()
        let servers: [RTCIceServer] = iceServers.map { server in
            if let username = server.username, let credential = server.credential {
                return RTCIceServer(
                    urlStrings: server.urls,
                    username: username,
                    credential: credential
                )
            }
            return RTCIceServer(urlStrings: server.urls)
        }
        config.iceServers = servers
        config.sdpSemantics = .unifiedPlan
        config.bundlePolicy = .maxBundle
        config.rtcpMuxPolicy = .require
        config.continualGatheringPolicy = .gatherContinually
        config.iceTransportPolicy = forceRelay ? .relay : .all
        return config
    }
}

final class WebRTCPeerDelegateBox: NSObject, RTCPeerConnectionDelegate {
    var onIceCandidate: ((RTCIceCandidate) -> Void)?
    var onDataChannel: ((RTCDataChannel) -> Void)?

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}

    func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        onIceCandidate?(candidate)
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {
        onDataChannel?(dataChannel)
    }
}

final class WebRTCSignaler: @unchecked Sendable {
    private let sender: MessageSender

    init(channel: MessageChannel) {
        let sender = MessageSender { data in
            try await channel.send(data)
        }
        self.sender = sender
    }

    func send(_ signal: WebRTCSignal) {
        guard let data = try? WebRTCSignal.encode(signal) else { return }
        sender.enqueue(data)
    }

    func finish() {
        sender.finish()
    }
}

private final class DataChannelOpenWatcher: NSObject, RTCDataChannelDelegate {
    var onOpen: (() -> Void)?
    var onClosed: (() -> Void)?

    func dataChannelDidChangeState(_ dataChannel: RTCDataChannel) {
        switch dataChannel.readyState {
        case .open:
            onOpen?()
        case .closing, .closed:
            onClosed?()
        default:
            break
        }
    }

    func dataChannel(_ dataChannel: RTCDataChannel, didReceiveMessageWith buffer: RTCDataBuffer) {}
}

private final class ClientConnectContext: @unchecked Sendable {
    let continuation: CheckedContinuation<MessageChannel, Error>
    var pendingCandidates: [RTCIceCandidate] = []
    var remoteDescriptionSet = false
    var finished = false
    var readerTask: Task<Void, Never>?
    var timeoutTask: Task<Void, Never>?

    init(continuation: CheckedContinuation<MessageChannel, Error>) {
        self.continuation = continuation
    }
}

public final class WebRTCClientConnector: @unchecked Sendable {
    private let signaling: MessageChannel
    private let signaler: WebRTCSignaler
    private let factory = RTCPeerConnectionFactory()
    private let sessionID: UUID
    private let iceServers: [IceServerDescription]
    private let delegateBox = WebRTCPeerDelegateBox()
    private let channelWatcher = DataChannelOpenWatcher()
    private let lock = NSLock()

    private var peerConnection: RTCPeerConnection?
    private var dataChannel: RTCDataChannel?
    private var context: ClientConnectContext?

    public init(
        signaling: MessageChannel,
        iceServers: [IceServerDescription],
        sessionID: UUID = UUID()
    ) {
        self.signaling = signaling
        self.signaler = WebRTCSignaler(channel: signaling)
        self.iceServers = iceServers
        self.sessionID = sessionID
    }

    public func connect(timeout: TimeInterval = 15) async throws -> MessageChannel {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<MessageChannel, Error>) in
            let newContext = ClientConnectContext(continuation: continuation)
            lock.lock()
            context = newContext
            lock.unlock()
            begin(with: newContext, timeout: timeout)
        }
    }

    private func begin(with context: ClientConnectContext, timeout: TimeInterval) {
        let configuration = WebRTCSupport.configuration(iceServers: iceServers)
        let pc = factory.peerConnection(
            with: configuration,
            constraints: WebRTCSupport.mediaConstraints,
            delegate: delegateBox
        )
        guard let pc else {
            fail(WebRTCTransportError.peerConnectionFailed)
            return
        }
        peerConnection = pc

        delegateBox.onIceCandidate = { [weak self] candidate in
            self?.sendCandidate(candidate)
        }

        let channelConfiguration = RTCDataChannelConfiguration()
        channelConfiguration.isOrdered = true
        guard let dataChannel = pc.dataChannel(
            forLabel: "sightline",
            configuration: channelConfiguration
        ) else {
            fail(WebRTCTransportError.dataChannelFailed)
            return
        }
        self.dataChannel = dataChannel
        dataChannel.delegate = channelWatcher
        channelWatcher.onOpen = { [weak self] in
            self?.dataChannelOpened()
        }
        channelWatcher.onClosed = { [weak self] in
            self?.fail(WebRTCTransportError.dataChannelFailed)
        }

        context.readerTask = Task { [weak self] in
            await self?.readSignaling()
        }
        context.timeoutTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            self?.fail(WebRTCTransportError.timeout)
        }

        pc.offer(for: WebRTCSupport.mediaConstraints) { [weak self] description, error in
            guard let self else { return }
            if let error {
                self.fail(WebRTCTransportError.offerFailed(error.localizedDescription))
                return
            }
            guard let description else {
                self.fail(WebRTCTransportError.offerFailed("Missing offer"))
                return
            }
            pc.setLocalDescription(description) { error in
                if let error {
                    self.fail(WebRTCTransportError.offerFailed(error.localizedDescription))
                    return
                }
                let sdp = pc.localDescription?.sdp ?? description.sdp
                self.signaler.send(
                    WebRTCSignal(kind: .offer, sessionID: self.sessionID, sdp: sdp)
                )
            }
        }
    }

    private func readSignaling() async {
        while !Task.isCancelled {
            do {
                let data = try await signaling.receive()
                guard let signal = try? WebRTCSignal.decode(data),
                      signal.sessionID == sessionID else {
                    continue
                }
                handle(signal)
            } catch {
                break
            }
        }
    }

    private func handle(_ signal: WebRTCSignal) {
        lock.lock()
        let context = self.context
        let pc = peerConnection
        lock.unlock()
        guard let pc else { return }

        switch signal.kind {
        case .answer:
            guard let sdp = signal.sdp else { return }
            pc.setRemoteDescription(RTCSessionDescription(type: .answer, sdp: sdp)) { [weak self] error in
                guard let self else { return }
                if let error {
                    self.fail(WebRTCTransportError.answerFailed(error.localizedDescription))
                    return
                }
                self.lock.lock()
                context?.remoteDescriptionSet = true
                let pending = context?.pendingCandidates ?? []
                context?.pendingCandidates = []
                self.lock.unlock()
                for candidate in pending {
                    pc.add(candidate) { _ in }
                }
            }

        case .candidate:
            guard let candidateSdp = signal.candidate else { return }
            let candidate = RTCIceCandidate(
                sdp: candidateSdp,
                sdpMLineIndex: signal.sdpMLineIndex ?? 0,
                sdpMid: signal.sdpMid
            )
            lock.lock()
            let ready = context?.remoteDescriptionSet ?? false
            if ready {
                lock.unlock()
                pc.add(candidate) { _ in }
            } else {
                context?.pendingCandidates.append(candidate)
                lock.unlock()
            }

        case .offer:
            break
        }
    }

    private func sendCandidate(_ candidate: RTCIceCandidate) {
        signaler.send(
            WebRTCSignal(
                kind: .candidate,
                sessionID: sessionID,
                candidate: candidate.sdp,
                sdpMid: candidate.sdpMid,
                sdpMLineIndex: Int32(candidate.sdpMLineIndex)
            )
        )
    }

    private func dataChannelOpened() {
        lock.lock()
        guard let dataChannel, let context, !context.finished else {
            lock.unlock()
            return
        }
        context.finished = true
        let continuation = context.continuation
        let reader = context.readerTask
        let timeout = context.timeoutTask
        let pc = peerConnection
        self.context = nil
        lock.unlock()

        reader?.cancel()
        timeout?.cancel()
        signaler.finish()

        let signalingChannel = signaling
        Task {
            await signalingChannel.close()
        }

        var retained: [AnyObject] = [factory, delegateBox, channelWatcher]
        if let pc {
            retained.append(pc)
        }
        let channel = WebRTCDataChannelChannel(channel: dataChannel, retainedObjects: retained)
        continuation.resume(returning: channel)
    }

    private func fail(_ error: Error) {
        lock.lock()
        guard let context, !context.finished else {
            lock.unlock()
            return
        }
        context.finished = true
        let continuation = context.continuation
        let reader = context.readerTask
        let timeout = context.timeoutTask
        let pc = peerConnection
        self.context = nil
        lock.unlock()

        reader?.cancel()
        timeout?.cancel()
        pc?.close()
        signaler.finish()
        let signalingChannel = signaling
        Task {
            await signalingChannel.close()
        }
        continuation.resume(throwing: error)
    }
}

private final class ServerSession {
    let sessionID: UUID
    let peerConnection: RTCPeerConnection?
    let delegateBox: WebRTCPeerDelegateBox
    var pendingCandidates: [RTCIceCandidate] = []
    var remoteDescriptionSet = false

    init(
        sessionID: UUID,
        peerConnection: RTCPeerConnection?,
        delegateBox: WebRTCPeerDelegateBox
    ) {
        self.sessionID = sessionID
        self.peerConnection = peerConnection
        self.delegateBox = delegateBox
    }
}

public actor WebRTCServer {
    private let factory: RTCPeerConnectionFactory
    private let signaling: MessageChannel
    private let signaler: WebRTCSignaler
    private let iceServers: [IceServerDescription]
    private let onDataChannel: @Sendable (MessageChannel) -> Void
    private var sessions: [UUID: ServerSession] = [:]
    private var readerTask: Task<Void, Never>?
    private var running = false

    public init(
        signaling: MessageChannel,
        iceServers: [IceServerDescription],
        onDataChannel: @escaping @Sendable (MessageChannel) -> Void
    ) {
        self.signaling = signaling
        self.signaler = WebRTCSignaler(channel: signaling)
        self.iceServers = iceServers
        self.onDataChannel = onDataChannel
        self.factory = RTCPeerConnectionFactory()
    }

    public func start() {
        guard !running else { return }
        running = true
        readerTask = Task { [weak self] in
            await self?.readLoop()
        }
    }

    public func stop() {
        running = false
        readerTask?.cancel()
        readerTask = nil
        for session in sessions.values {
            session.peerConnection?.close()
        }
        sessions.removeAll()
        signaler.finish()
        let channel = signaling
        Task {
            await channel.close()
        }
    }

    private func readLoop() async {
        while running && !Task.isCancelled {
            do {
                let data = try await signaling.receive()
                guard let signal = try? WebRTCSignal.decode(data) else {
                    continue
                }
                handle(signal)
            } catch {
                break
            }
        }
    }

    private func handle(_ signal: WebRTCSignal) {
        switch signal.kind {
        case .offer:
            guard let sdp = signal.sdp else { return }
            let session = sessions[signal.sessionID] ?? makeSession(sessionID: signal.sessionID)
            sessions[signal.sessionID] = session
            guard let pc = session.peerConnection else { return }

            pc.setRemoteDescription(RTCSessionDescription(type: .offer, sdp: sdp)) { [weak self] error in
                guard let self else { return }
                if error != nil {
                    Task { await self.fail(sessionID: signal.sessionID) }
                    return
                }
                pc.answer(for: WebRTCSupport.mediaConstraints) { description, error in
                    if error != nil {
                        Task { await self.fail(sessionID: signal.sessionID) }
                        return
                    }
                    guard let description else {
                        Task { await self.fail(sessionID: signal.sessionID) }
                        return
                    }
                    pc.setLocalDescription(description) { error in
                        if error != nil {
                            Task { await self.fail(sessionID: signal.sessionID) }
                            return
                        }
                        let answerSDP = pc.localDescription?.sdp ?? description.sdp
                        Task {
                            await self.sendAnswer(sessionID: signal.sessionID, sdp: answerSDP)
                            await self.remoteDescriptionReady(sessionID: signal.sessionID, pc: pc)
                        }
                    }
                }
            }

        case .candidate:
            guard let candidateSdp = signal.candidate else { return }
            let candidate = RTCIceCandidate(
                sdp: candidateSdp,
                sdpMLineIndex: signal.sdpMLineIndex ?? 0,
                sdpMid: signal.sdpMid
            )
            if let session = sessions[signal.sessionID],
               session.remoteDescriptionSet,
               let pc = session.peerConnection {
                pc.add(candidate) { _ in }
            } else {
                sessions[signal.sessionID]?.pendingCandidates.append(candidate)
            }

        case .answer:
            break
        }
    }

    private func makeSession(sessionID: UUID) -> ServerSession {
        let box = WebRTCPeerDelegateBox()
        let pc = factory.peerConnection(
            with: WebRTCSupport.configuration(iceServers: iceServers),
            constraints: WebRTCSupport.mediaConstraints,
            delegate: box
        )
        box.onIceCandidate = { [weak self] candidate in
            Task {
                await self?.sendCandidate(sessionID: sessionID, candidate: candidate)
            }
        }
        box.onDataChannel = { [weak self] dataChannel in
            Task {
                await self?.dataChannelOpened(sessionID: sessionID, dataChannel: dataChannel)
            }
        }
        return ServerSession(sessionID: sessionID, peerConnection: pc, delegateBox: box)
    }

    private func sendAnswer(sessionID: UUID, sdp: String) {
        signaler.send(WebRTCSignal(kind: .answer, sessionID: sessionID, sdp: sdp))
    }

    private func sendCandidate(sessionID: UUID, candidate: RTCIceCandidate) {
        signaler.send(
            WebRTCSignal(
                kind: .candidate,
                sessionID: sessionID,
                candidate: candidate.sdp,
                sdpMid: candidate.sdpMid,
                sdpMLineIndex: Int32(candidate.sdpMLineIndex)
            )
        )
    }

    private func remoteDescriptionReady(sessionID: UUID, pc: RTCPeerConnection) {
        guard let session = sessions[sessionID] else { return }
        session.remoteDescriptionSet = true
        let pending = session.pendingCandidates
        session.pendingCandidates = []
        for candidate in pending {
            pc.add(candidate) { _ in }
        }
    }

    private func dataChannelOpened(sessionID: UUID, dataChannel: RTCDataChannel) {
        guard let session = sessions[sessionID] else { return }
        var retained: [AnyObject] = [factory, session.delegateBox]
        if let pc = session.peerConnection {
            retained.append(pc)
        }
        let channel = WebRTCDataChannelChannel(
            channel: dataChannel,
            retainedObjects: retained
        )
        onDataChannel(channel)
    }

    private func fail(sessionID: UUID) {
        if let session = sessions.removeValue(forKey: sessionID) {
            session.peerConnection?.close()
        }
    }
}
