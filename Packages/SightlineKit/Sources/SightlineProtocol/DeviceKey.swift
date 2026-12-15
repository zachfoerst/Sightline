import CryptoKit
import Foundation

public enum DeviceKeyAlgorithm: String, Codable, Sendable, Hashable {
    case p256
    case ed25519
}

public struct DevicePublicKey: Codable, Sendable, Hashable {
    public let algorithm: DeviceKeyAlgorithm
    public let x963Representation: Data

    public init(algorithm: DeviceKeyAlgorithm, x963Representation: Data) {
        self.algorithm = algorithm
        self.x963Representation = x963Representation
    }

    public var fingerprint: String {
        SHA256.hash(data: x963Representation)
            .prefix(8)
            .map { String(format: "%02x", $0) }
            .joined()
    }
}

public struct DeviceSignature: Codable, Sendable, Hashable {
    public let algorithm: DeviceKeyAlgorithm
    public let rawRepresentation: Data

    public init(algorithm: DeviceKeyAlgorithm, rawRepresentation: Data) {
        self.algorithm = algorithm
        self.rawRepresentation = rawRepresentation
    }
}
