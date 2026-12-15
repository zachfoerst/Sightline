import Foundation
import Network
import SightlineProtocol

public enum ChannelError: Error, LocalizedError {
    case closed
    case connectionFailed(String)
    case frameTooLarge(Int)
    case invalidEndpoint
    case timeout

    public var errorDescription: String? {
        switch self {
        case .closed:
            return "Connection closed"
        case .connectionFailed(let message):
            return message
        case .frameTooLarge(let size):
            return "Frame too large (\(size) bytes)"
        case .invalidEndpoint:
            return "Invalid endpoint"
        case .timeout:
            return "Connection timed out"
        }
    }
}

public final class NWTCPMessageChannel: MessageChannel, @unchecked Sendable {
    private let connection: NWConnection
    private let queue: DispatchQueue
    private let stateLock = NSLock()
    private var isReady = false
    private var lastError: String?
    private var readyContinuations: [CheckedContinuation<Void, Error>] = []
    private var receiveBuffer = Data()

    private init(connection: NWConnection, queue: DispatchQueue) {
        self.connection = connection
        self.queue = queue
        connection.stateUpdateHandler = { [weak self] state in
            self?.handle(state: state)
        }
        connection.start(queue: queue)
    }

    deinit {
        connection.cancel()
    }

    public static func connect(host: String, port: UInt16) async throws -> NWTCPMessageChannel {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            throw ChannelError.invalidEndpoint
        }
        let connection = NWConnection(
            host: NWEndpoint.Host(host),
            port: nwPort,
            using: .tcp
        )
        let channel = NWTCPMessageChannel(
            connection: connection,
            queue: DispatchQueue(label: "ai.sightline.tcp.\(UUID().uuidString)")
        )
        try await channel.waitUntilReady()
        return channel
    }

    public static func connect(endpoint: NWEndpoint) async throws -> NWTCPMessageChannel {
        let connection = NWConnection(to: endpoint, using: .tcp)
        let channel = NWTCPMessageChannel(
            connection: connection,
            queue: DispatchQueue(label: "ai.sightline.tcp.\(UUID().uuidString)")
        )
        try await channel.waitUntilReady()
        return channel
    }

    public static func adopt(_ connection: NWConnection) async throws -> NWTCPMessageChannel {
        let channel = NWTCPMessageChannel(
            connection: connection,
            queue: DispatchQueue(label: "ai.sightline.tcp.\(UUID().uuidString)")
        )
        try await channel.waitUntilReady()
        return channel
    }

    public func waitUntilReady() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            stateLock.lock()
            if isReady {
                stateLock.unlock()
                continuation.resume()
            } else if let lastError {
                stateLock.unlock()
                continuation.resume(throwing: ChannelError.connectionFailed(lastError))
            } else {
                readyContinuations.append(continuation)
                stateLock.unlock()
            }
        }
    }

    public func send(_ message: Data) async throws {
        var frame = Data()
        appendUInt32(UInt32(message.count), to: &frame)
        frame.append(message)

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: frame, completion: .contentProcessed { error in
                if let error {
                    continuation.resume(
                        throwing: ChannelError.connectionFailed(
                            Self.friendlyMessage(for: error)
                        )
                    )
                } else {
                    continuation.resume()
                }
            })
        }
    }

    public func receive() async throws -> Data {
        let header = try await receiveExact(4)
        let length = Int(readUInt32(header))
        guard length >= 0, length <= WireProtocol.maxFrameBytes + (64 * 1024) else {
            throw ChannelError.frameTooLarge(length)
        }
        return try await receiveExact(length)
    }

    public func close() async {
        connection.cancel()
    }

    private func handle(state: NWConnection.State) {
        switch state {
        case .ready:
            stateLock.lock()
            isReady = true
            let continuations = readyContinuations
            readyContinuations.removeAll()
            stateLock.unlock()
            for continuation in continuations {
                continuation.resume()
            }
        case .failed(let error):
            fail(with: Self.friendlyMessage(for: error))
        case .cancelled:
            fail(with: "Connection cancelled")
        default:
            break
        }
    }

    private static func friendlyMessage(for error: Error) -> String {
        if let nwError = error as? NWError,
           case .posix(let code) = nwError,
           code == .EPERM {
            return "Local Network permission is blocked. Enable Sightline in Settings → Privacy & Security → Local Network."
        }
        return error.localizedDescription
    }

    private func fail(with message: String) {
        stateLock.lock()
        lastError = message
        let continuations = readyContinuations
        readyContinuations.removeAll()
        stateLock.unlock()
        for continuation in continuations {
            continuation.resume(throwing: ChannelError.connectionFailed(message))
        }
    }

    private func receiveExact(_ count: Int) async throws -> Data {
        while receiveBuffer.count < count {
            let chunk = try await receiveChunk()
            receiveBuffer.append(chunk)
        }
        let result = Data(receiveBuffer.prefix(count))
        receiveBuffer.removeFirst(count)
        return result
    }

    private func receiveChunk() async throws -> Data {
        while true {
            let (data, isComplete) = try await withCheckedThrowingContinuation {
                (continuation: CheckedContinuation<(Data, Bool), Error>) in
                connection.receive(minimumIncompleteLength: 1, maximumLength: 128 * 1024) { data, _, isComplete, error in
                    if let error {
                        continuation.resume(
                            throwing: ChannelError.connectionFailed(
                                Self.friendlyMessage(for: error)
                            )
                        )
                        return
                    }
                    continuation.resume(returning: (data ?? Data(), isComplete))
                }
            }

            if !data.isEmpty {
                return data
            }
            if isComplete {
                throw ChannelError.closed
            }
        }
    }
}

public final class TCPListener: @unchecked Sendable {
    public let port: UInt16
    public let connections: AsyncStream<NWTCPMessageChannel>

    private let continuation: AsyncStream<NWTCPMessageChannel>.Continuation
    private let queue = DispatchQueue(label: "ai.sightline.listener")
    private let lock = NSLock()
    private var listener: NWListener?
    private var readyContinuations: [CheckedContinuation<Void, Error>] = []

    public init(port: UInt16 = WireProtocol.defaultControlPort) {
        self.port = port
        var streamContinuation: AsyncStream<NWTCPMessageChannel>.Continuation!
        self.connections = AsyncStream { streamContinuation = $0 }
        self.continuation = streamContinuation
    }

    public func start(serviceName: String?) async throws {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            throw ChannelError.invalidEndpoint
        }
        let listener = try NWListener(using: .tcp, on: nwPort)
        if let serviceName {
            listener.service = NWListener.Service(name: serviceName, type: WireProtocol.bonjourServiceType)
        }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else {
                connection.cancel()
                return
            }
            Task {
                do {
                    let channel = try await NWTCPMessageChannel.adopt(connection)
                    self.continuation.yield(channel)
                } catch {
                    connection.cancel()
                }
            }
        }
        listener.stateUpdateHandler = { [weak self] state in
            self?.handle(state: state)
        }
        self.listener = listener

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            lock.lock()
            readyContinuations.append(continuation)
            lock.unlock()
            listener.start(queue: queue)
        }
    }

    public func stop() {
        listener?.cancel()
        listener = nil
        continuation.finish()
    }

    private func handle(state: NWListener.State) {
        switch state {
        case .ready:
            lock.lock()
            let continuations = readyContinuations
            readyContinuations.removeAll()
            lock.unlock()
            for continuation in continuations {
                continuation.resume()
            }
        case .failed(let error):
            lock.lock()
            let continuations = readyContinuations
            readyContinuations.removeAll()
            lock.unlock()
            for continuation in continuations {
                continuation.resume(
                    throwing: ChannelError.connectionFailed(error.localizedDescription)
                )
            }
        default:
            break
        }
    }
}

private func appendUInt32(_ value: UInt32, to data: inout Data) {
    var bigEndian = value.bigEndian
    withUnsafeBytes(of: &bigEndian) { data.append(contentsOf: $0) }
}

private func readUInt32(_ data: Data) -> UInt32 {
    var value: UInt32 = 0
    for byte in data {
        value = (value << 8) | UInt32(byte)
    }
    return value
}
