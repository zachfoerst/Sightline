import Foundation

public enum WireProtocol {
    public static let version = 1
    public static let bonjourServiceType = "_sightline._tcp"
    public static let defaultControlPort: UInt16 = 47821
    public static let defaultStreamPort: UInt16 = 47822
    public static let wakeMagicPort: UInt16 = 9
    public static let signalingPath = "/v1/signal"
    public static let relayFallbackRoomSuffix = "-fallback"
    public static let pairingScheme = "sightline"
    public static let keychainService = "ai.sightline"
    public static let helperMachService = "ai.sightline.helper"
    public static let helperPlistName = "ai.sightline.helper.plist"
    public static let maxControlMessageBytes = 1 << 20
    public static let maxVideoFrameBytes = 16 << 20
    public static let maxFrameBytes = 16 << 20
    public static let handshakeTimeoutSeconds: TimeInterval = 15
    public static let pairingLifetimeSeconds: TimeInterval = 600
    public static let unlockChallengeLifetimeSeconds: TimeInterval = 300
}

public struct ProtocolVersion: Codable, Sendable, Hashable, Comparable, CustomStringConvertible {
    public let major: Int
    public let minor: Int

    public init(major: Int = WireProtocol.version, minor: Int = 0) {
        self.major = major
        self.minor = minor
    }

    public static let current = ProtocolVersion()

    public static func < (lhs: ProtocolVersion, rhs: ProtocolVersion) -> Bool {
        lhs.major == rhs.major ? lhs.minor < rhs.minor : lhs.major < rhs.major
    }

    public var description: String { "\(major).\(minor)" }
}
