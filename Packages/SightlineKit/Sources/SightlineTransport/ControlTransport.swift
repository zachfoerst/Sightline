import Foundation
import SightlineProtocol

public struct TransportFailure: Sendable, Equatable {
    public let code: String
    public let message: String
    public let retryable: Bool

    public init(code: String, message: String, retryable: Bool = false) {
        self.code = code
        self.message = message
        self.retryable = retryable
    }
}

public enum TransportState: Sendable, Equatable {
    case idle
    case connecting
    case connected
    case reconnecting(attempt: Int)
    case disconnected
    case failed(TransportFailure)
}

public protocol ControlTransport: AnyObject, Sendable {
    var state: TransportState { get }
    var messages: AsyncStream<ControlMessage> { get }
    func connect() async throws
    func disconnect() async
    func send(_ message: ControlMessage) async throws
}

public protocol ControlTransportFactory: Sendable {
    func makeTransport(configuration: TransportConfiguration) throws -> ControlTransport
}

public enum TransportPath: String, Codable, Sendable {
    case localBonjour
    case direct
    case relay
}

public struct TransportConfiguration: Sendable, Equatable {
    public var path: TransportPath
    public var host: String?
    public var port: UInt16
    public var macID: UUID?
    public var clientID: UUID?
    public var relay: RelayConfiguration?
    public var preferLowLatency: Bool

    public init(
        path: TransportPath,
        host: String? = nil,
        port: UInt16 = WireProtocol.defaultControlPort,
        macID: UUID? = nil,
        clientID: UUID? = nil,
        relay: RelayConfiguration? = nil,
        preferLowLatency: Bool = true
    ) {
        self.path = path
        self.host = host
        self.port = port
        self.macID = macID
        self.clientID = clientID
        self.relay = relay
        self.preferLowLatency = preferLowLatency
    }
}

public struct RelayConfiguration: Codable, Sendable, Equatable {
    public var signalingURL: URL
    public var iceServerURLs: [URL]
    public var roomID: String
    public var accessToken: String?
    public var forceRelay: Bool

    public init(
        signalingURL: URL,
        iceServerURLs: [URL] = [],
        roomID: String,
        accessToken: String? = nil,
        forceRelay: Bool = false
    ) {
        self.signalingURL = signalingURL
        self.iceServerURLs = iceServerURLs
        self.roomID = roomID
        self.accessToken = accessToken
        self.forceRelay = forceRelay
    }
}
