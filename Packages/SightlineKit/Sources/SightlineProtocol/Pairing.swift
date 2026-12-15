import CryptoKit
import Foundation

public struct PairingPayload: Codable, Sendable, Hashable {
    public let version: ProtocolVersion
    public let macID: UUID
    public let macName: String
    public let macModel: String
    public let publicKey: DevicePublicKey
    public let addresses: [String]
    public let port: UInt16
    public let nonce: Data
    public let issuedAt: Date
    public let expiresAt: Date
    public let macAddresses: [String]
    public let relayURL: String?
    public let wakeToken: String?
    public let iceServers: [IceServerDescription]

    public init(
        version: ProtocolVersion = .current,
        macID: UUID,
        macName: String,
        macModel: String,
        publicKey: DevicePublicKey,
        addresses: [String],
        port: UInt16 = WireProtocol.defaultControlPort,
        nonce: Data,
        issuedAt: Date = Date(),
        expiresAt: Date,
        macAddresses: [String] = [],
        relayURL: String? = nil,
        wakeToken: String? = nil,
        iceServers: [IceServerDescription] = []
    ) {
        self.version = version
        self.macID = macID
        self.macName = macName
        self.macModel = macModel
        self.publicKey = publicKey
        self.addresses = addresses
        self.port = port
        self.nonce = nonce
        self.issuedAt = issuedAt
        self.expiresAt = expiresAt
        self.macAddresses = macAddresses
        self.relayURL = relayURL
        self.wakeToken = wakeToken
        self.iceServers = iceServers
    }

    public func isExpired(at date: Date = Date()) -> Bool {
        date > expiresAt
    }
}

public enum PairingConfirmation {
    public static func payloadData(
        payloadNonce: Data,
        clientID: UUID,
        clientPublicKey: DevicePublicKey
    ) -> Data {
        payloadNonce + Data(clientID.uuidString.utf8) + clientPublicKey.x963Representation
    }

    public static func code(
        payloadNonce: Data,
        clientID: UUID,
        clientPublicKey: DevicePublicKey
    ) -> String {
        let data = payloadData(
            payloadNonce: payloadNonce,
            clientID: clientID,
            clientPublicKey: clientPublicKey
        )
        let digest = SHA256.hash(data: data)
        let value = digest.prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) } % 1_000_000
        return String(format: "%06u", value)
    }
}

public struct PairingRequest: Codable, Sendable, Equatable {
    public let payload: PairingPayload
    public let clientID: UUID
    public let clientName: String
    public let clientModel: String
    public let clientPublicKey: DevicePublicKey
    public let confirmationCode: String
    public let signature: DeviceSignature

    public init(
        payload: PairingPayload,
        clientID: UUID,
        clientName: String,
        clientModel: String,
        clientPublicKey: DevicePublicKey,
        confirmationCode: String,
        signature: DeviceSignature
    ) {
        self.payload = payload
        self.clientID = clientID
        self.clientName = clientName
        self.clientModel = clientModel
        self.clientPublicKey = clientPublicKey
        self.confirmationCode = confirmationCode
        self.signature = signature
    }
}

public struct PairingResponse: Codable, Sendable, Equatable {
    public let macID: UUID
    public let clientID: UUID
    public let accepted: Bool
    public let serverSignature: DeviceSignature?
    public let sessionID: UUID?
    public let rejectionReason: String?

    public init(
        macID: UUID,
        clientID: UUID,
        accepted: Bool,
        serverSignature: DeviceSignature? = nil,
        sessionID: UUID? = nil,
        rejectionReason: String? = nil
    ) {
        self.macID = macID
        self.clientID = clientID
        self.accepted = accepted
        self.serverSignature = serverSignature
        self.sessionID = sessionID
        self.rejectionReason = rejectionReason
    }
}

public enum PairingCodec {
    public static let prefix = "\(WireProtocol.pairingScheme):pair:"

    public static func encode(_ payload: PairingPayload) throws -> String {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(payload)
        return prefix + base64URLEncode(data)
    }

    public static func decode(_ string: String) throws -> PairingPayload {
        let normalized = string.filter { !$0.isWhitespace }
        guard normalized.hasPrefix(prefix) else {
            throw PairingCodecError.invalidPrefix
        }
        let encoded = String(normalized.dropFirst(prefix.count))
        guard let data = base64URLDecode(encoded) else {
            throw PairingCodecError.invalidBase64
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(PairingPayload.self, from: data)
    }

    private static func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func base64URLDecode(_ string: String) -> Data? {
        var value = string
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = value.count % 4
        if remainder > 0 {
            value += String(repeating: "=", count: 4 - remainder)
        }
        return Data(base64Encoded: value)
    }
}

public enum PairingCodecError: Error, LocalizedError, Equatable {
    case invalidPrefix
    case invalidBase64

    public var errorDescription: String? {
        switch self {
        case .invalidPrefix:
            return "That doesn't look like a Sightline pairing code."
        case .invalidBase64:
            return "The pairing code is incomplete or corrupted. Copy the whole code and try again."
        }
    }
}
