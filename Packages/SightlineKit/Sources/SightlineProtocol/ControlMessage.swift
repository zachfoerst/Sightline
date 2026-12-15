import Foundation

public struct Hello: Codable, Sendable, Equatable {
    public let protocolVersion: ProtocolVersion
    public let deviceID: UUID
    public let deviceName: String
    public let deviceModel: String
    public let publicKey: DevicePublicKey
    public let ephemeralPublicKey: Data

    public init(
        protocolVersion: ProtocolVersion = .current,
        deviceID: UUID,
        deviceName: String,
        deviceModel: String,
        publicKey: DevicePublicKey,
        ephemeralPublicKey: Data = Data()
    ) {
        self.protocolVersion = protocolVersion
        self.deviceID = deviceID
        self.deviceName = deviceName
        self.deviceModel = deviceModel
        self.publicKey = publicKey
        self.ephemeralPublicKey = ephemeralPublicKey
    }
}

public struct AuthRequest: Codable, Sendable, Equatable {
    public let clientID: UUID
    public let clientName: String
    public let clientModel: String
    public let clientPublicKey: DevicePublicKey
    public let clientNonce: Data
    public let clientEphemeralPublicKey: Data
    public let signature: DeviceSignature

    public init(
        clientID: UUID,
        clientName: String,
        clientModel: String,
        clientPublicKey: DevicePublicKey,
        clientNonce: Data,
        clientEphemeralPublicKey: Data,
        signature: DeviceSignature
    ) {
        self.clientID = clientID
        self.clientName = clientName
        self.clientModel = clientModel
        self.clientPublicKey = clientPublicKey
        self.clientNonce = clientNonce
        self.clientEphemeralPublicKey = clientEphemeralPublicKey
        self.signature = signature
    }
}

public struct AuthChallenge: Codable, Sendable, Equatable {
    public let macID: UUID
    public let macNonce: Data
    public let macEphemeralPublicKey: Data
    public let signature: DeviceSignature

    public init(
        macID: UUID,
        macNonce: Data,
        macEphemeralPublicKey: Data,
        signature: DeviceSignature
    ) {
        self.macID = macID
        self.macNonce = macNonce
        self.macEphemeralPublicKey = macEphemeralPublicKey
        self.signature = signature
    }
}

public struct AuthResponse: Codable, Sendable, Equatable {
    public let clientID: UUID
    public let signature: DeviceSignature

    public init(clientID: UUID, signature: DeviceSignature) {
        self.clientID = clientID
        self.signature = signature
    }
}

public struct LockState: Codable, Sendable, Equatable {
    public let locked: Bool

    public init(locked: Bool) {
        self.locked = locked
    }
}

public enum WakeMethod: String, Codable, Sendable {
    case localMagicPacket
    case lanSentry
    case bonjourSleepProxy
}

public struct WakeRequest: Codable, Sendable, Equatable {
    public let macID: UUID
    public let macAddress: String?
    public let method: WakeMethod

    public init(macID: UUID, macAddress: String? = nil, method: WakeMethod = .localMagicPacket) {
        self.macID = macID
        self.macAddress = macAddress
        self.method = method
    }
}

public struct WakeResult: Codable, Sendable, Equatable {
    public let success: Bool
    public let method: WakeMethod
    public let message: String?

    public init(success: Bool, method: WakeMethod, message: String? = nil) {
        self.success = success
        self.method = method
        self.message = message
    }
}

public struct UnlockChallenge: Codable, Sendable, Equatable {
    public let nonce: Data
    public let expiresAt: Date
    public let requiresBiometry: Bool
    public let requiresCredential: Bool?

    public init(
        nonce: Data,
        expiresAt: Date,
        requiresBiometry: Bool = true,
        requiresCredential: Bool? = nil
    ) {
        self.nonce = nonce
        self.expiresAt = expiresAt
        self.requiresBiometry = requiresBiometry
        self.requiresCredential = requiresCredential
    }
}

public struct UnlockResponse: Codable, Sendable, Equatable {
    public let clientID: UUID
    public let challengeNonce: Data
    public let signature: DeviceSignature
    public let credential: Data?

    public init(
        clientID: UUID,
        challengeNonce: Data,
        signature: DeviceSignature,
        credential: Data? = nil
    ) {
        self.clientID = clientID
        self.challengeNonce = challengeNonce
        self.signature = signature
        self.credential = credential
    }
}

public struct UnlockResult: Codable, Sendable, Equatable {
    public let success: Bool
    public let reason: String?

    public init(success: Bool, reason: String? = nil) {
        self.success = success
        self.reason = reason
    }
}

public struct StreamFeedback: Codable, Sendable, Equatable {
    public let displayID: UInt32
    public let targetBitrate: Int
    public let targetFrameRate: Double
    public let roundTripMilliseconds: Int
    public let receivedFramesPerSecond: Double

    public init(
        displayID: UInt32,
        targetBitrate: Int,
        targetFrameRate: Double,
        roundTripMilliseconds: Int,
        receivedFramesPerSecond: Double
    ) {
        self.displayID = displayID
        self.targetBitrate = targetBitrate
        self.targetFrameRate = targetFrameRate
        self.roundTripMilliseconds = roundTripMilliseconds
        self.receivedFramesPerSecond = receivedFramesPerSecond
    }
}

public enum ClipboardKind: String, Codable, Sendable {
    case text
    case image
    case file
}

public struct ClipboardPayload: Codable, Sendable, Equatable {
    public let kind: ClipboardKind
    public let text: String?
    public let data: Data?
    public let mimeType: String?

    public init(kind: ClipboardKind, text: String? = nil, data: Data? = nil, mimeType: String? = nil) {
        self.kind = kind
        self.text = text
        self.data = data
        self.mimeType = mimeType
    }
}

public struct Ping: Codable, Sendable, Equatable {
    public let sequence: UInt32
    public let sentAtMicros: UInt64

    public init(sequence: UInt32, sentAtMicros: UInt64) {
        self.sequence = sequence
        self.sentAtMicros = sentAtMicros
    }
}

public struct Pong: Codable, Sendable, Equatable {
    public let sequence: UInt32
    public let sentAtMicros: UInt64
    public let receivedAtMicros: UInt64

    public init(sequence: UInt32, sentAtMicros: UInt64, receivedAtMicros: UInt64) {
        self.sequence = sequence
        self.sentAtMicros = sentAtMicros
        self.receivedAtMicros = receivedAtMicros
    }
}

public struct RemoteFailure: Codable, Sendable, Equatable {
    public let code: String
    public let message: String
    public let retryable: Bool

    public init(code: String, message: String, retryable: Bool = false) {
        self.code = code
        self.message = message
        self.retryable = retryable
    }
}

public enum ControlMessage: Codable, Sendable, Equatable {
    case hello(Hello)
    case pairingRequest(PairingRequest)
    case pairingResponse(PairingResponse)
    case authRequest(AuthRequest)
    case authChallenge(AuthChallenge)
    case authResponse(AuthResponse)
    case lockState(LockState)
    case requestDisplays
    case displays([DisplayDescriptor])
    case startStream(StreamRequest)
    case streamFeedback(StreamFeedback)
    case stopStream(UUID)
    case input(InputEvent)
    case clipboard(ClipboardPayload)
    case wake(WakeRequest)
    case wakeResult(WakeResult)
    case unlockChallenge(UnlockChallenge)
    case unlockResponse(UnlockResponse)
    case unlockResult(UnlockResult)
    case ping(Ping)
    case pong(Pong)
    case failure(RemoteFailure)
}

public extension ControlMessage {
    var isMediaControl: Bool {
        switch self {
        case .startStream, .stopStream, .requestDisplays, .displays:
            return true
        default:
            return false
        }
    }

    var isLatencySensitive: Bool {
        switch self {
        case .input, .ping, .pong:
            return true
        default:
            return false
        }
    }
}
