import Foundation

public struct DisplayDescriptor: Codable, Sendable, Hashable, Identifiable {
    public let displayID: UInt32
    public var name: String
    public var pixelWidth: Int
    public var pixelHeight: Int
    public var pointWidth: Double
    public var pointHeight: Double
    public var refreshRate: Double
    public var isMain: Bool

    public var id: UInt32 { displayID }

    public var scale: Double {
        pointWidth > 0 ? Double(pixelWidth) / pointWidth : 1
    }

    public init(
        displayID: UInt32,
        name: String,
        pixelWidth: Int,
        pixelHeight: Int,
        pointWidth: Double,
        pointHeight: Double,
        refreshRate: Double,
        isMain: Bool
    ) {
        self.displayID = displayID
        self.name = name
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.pointWidth = pointWidth
        self.pointHeight = pointHeight
        self.refreshRate = refreshRate
        self.isMain = isMain
    }
}

public struct IceServerDescription: Codable, Sendable, Hashable {
    public let urls: [String]
    public let username: String?
    public let credential: String?

    public init(urls: [String], username: String? = nil, credential: String? = nil) {
        self.urls = urls
        self.username = username
        self.credential = credential
    }
}

public struct WebRTCSignal: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable {
        case offer
        case answer
        case candidate
    }

    public let kind: Kind
    public let sessionID: UUID
    public let sdp: String?
    public let candidate: String?
    public let sdpMid: String?
    public let sdpMLineIndex: Int32?

    public init(
        kind: Kind,
        sessionID: UUID,
        sdp: String? = nil,
        candidate: String? = nil,
        sdpMid: String? = nil,
        sdpMLineIndex: Int32? = nil
    ) {
        self.kind = kind
        self.sessionID = sessionID
        self.sdp = sdp
        self.candidate = candidate
        self.sdpMid = sdpMid
        self.sdpMLineIndex = sdpMLineIndex
    }

    public static func encode(_ signal: WebRTCSignal) throws -> Data {
        try JSONEncoder().encode(signal)
    }

    public static func decode(_ data: Data) throws -> WebRTCSignal {
        try JSONDecoder().decode(WebRTCSignal.self, from: data)
    }
}

public struct PairedMac: Codable, Sendable, Hashable, Identifiable {
    public let id: UUID
    public var name: String
    public var model: String
    public var publicKey: DevicePublicKey
    public var addresses: [String]
    public var port: UInt16
    public var pairedAt: Date
    public var lastSeenAt: Date?
    public var isTrustedForUnlock: Bool
    public var macAddresses: [String]
    public var relayURL: String?
    public var wakeToken: String?
    public var iceServers: [IceServerDescription]

    public init(
        id: UUID,
        name: String,
        model: String,
        publicKey: DevicePublicKey,
        addresses: [String],
        port: UInt16 = WireProtocol.defaultControlPort,
        pairedAt: Date = Date(),
        lastSeenAt: Date? = nil,
        isTrustedForUnlock: Bool = false,
        macAddresses: [String] = [],
        relayURL: String? = nil,
        wakeToken: String? = nil,
        iceServers: [IceServerDescription] = []
    ) {
        self.id = id
        self.name = name
        self.model = model
        self.publicKey = publicKey
        self.addresses = addresses
        self.port = port
        self.pairedAt = pairedAt
        self.lastSeenAt = lastSeenAt
        self.isTrustedForUnlock = isTrustedForUnlock
        self.macAddresses = macAddresses
        self.relayURL = relayURL
        self.wakeToken = wakeToken
        self.iceServers = iceServers
    }
}

public struct PairedClient: Codable, Sendable, Hashable, Identifiable {
    public let id: UUID
    public var name: String
    public var model: String
    public var publicKey: DevicePublicKey
    public var pairedAt: Date
    public var lastSeenAt: Date?
    public var isTrustedForUnlock: Bool

    public init(
        id: UUID,
        name: String,
        model: String,
        publicKey: DevicePublicKey,
        pairedAt: Date = Date(),
        lastSeenAt: Date? = nil,
        isTrustedForUnlock: Bool = false
    ) {
        self.id = id
        self.name = name
        self.model = model
        self.publicKey = publicKey
        self.pairedAt = pairedAt
        self.lastSeenAt = lastSeenAt
        self.isTrustedForUnlock = isTrustedForUnlock
    }
}

public struct SessionSummary: Codable, Sendable, Hashable {
    public let id: UUID
    public let macID: UUID
    public let displayID: UInt32
    public let startedAt: Date

    public init(id: UUID = UUID(), macID: UUID, displayID: UInt32, startedAt: Date = Date()) {
        self.id = id
        self.macID = macID
        self.displayID = displayID
        self.startedAt = startedAt
    }
}
