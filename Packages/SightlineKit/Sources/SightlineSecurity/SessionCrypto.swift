import CryptoKit
import Foundation
import LocalAuthentication
import SightlineProtocol

public enum SessionCryptoError: Error, LocalizedError {
    case invalidEphemeralKey
    case sealFailed
    case openFailed

    public var errorDescription: String? {
        switch self {
        case .invalidEphemeralKey:
            return "Invalid ephemeral key"
        case .sealFailed:
            return "Unable to encrypt frame"
        case .openFailed:
            return "Unable to decrypt frame"
        }
    }
}

public struct EphemeralKeyAgreement: Sendable {
    public let privateKey: Curve25519.KeyAgreement.PrivateKey

    public init() {
        self.privateKey = Curve25519.KeyAgreement.PrivateKey()
    }

    public var publicKeyData: Data {
        privateKey.publicKey.rawRepresentation
    }

    public func sharedSecret(with peerPublicKeyData: Data) throws -> SharedSecret {
        guard let peerKey = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: peerPublicKeyData) else {
            throw SessionCryptoError.invalidEphemeralKey
        }
        return try privateKey.sharedSecretFromKeyAgreement(with: peerKey)
    }
}

public final class SessionCipher: @unchecked Sendable {
    private let key: SymmetricKey

    public init(keyData: Data) {
        self.key = SymmetricKey(data: keyData)
    }

    public func seal(_ plaintext: Data) throws -> Data {
        let box = try AES.GCM.seal(plaintext, using: key)
        guard let combined = box.combined else {
            throw SessionCryptoError.sealFailed
        }
        return combined
    }

    public func open(_ sealed: Data) throws -> Data {
        do {
            let box = try AES.GCM.SealedBox(combined: sealed)
            return try AES.GCM.open(box, using: key)
        } catch {
            throw SessionCryptoError.openFailed
        }
    }
}

public enum HandshakeCrypto {
    public static func randomNonce() -> Data {
        let key = SymmetricKey(size: .bits256)
        return key.withUnsafeBytes { Data($0) }
    }

    public static func clientAuthPayload(
        macID: UUID,
        clientNonce: Data,
        clientEphemeralPublicKey: Data
    ) -> Data {
        Data(macID.uuidString.utf8) + clientNonce + clientEphemeralPublicKey
    }

    public static func macChallengePayload(
        clientNonce: Data,
        macNonce: Data,
        clientEphemeralPublicKey: Data,
        macEphemeralPublicKey: Data,
        clientID: UUID
    ) -> Data {
        clientNonce
            + macNonce
            + clientEphemeralPublicKey
            + macEphemeralPublicKey
            + Data(clientID.uuidString.utf8)
    }

    public static func clientAuthResponsePayload(
        macNonce: Data,
        clientID: UUID,
        macEphemeralPublicKey: Data
    ) -> Data {
        macNonce + Data(clientID.uuidString.utf8) + macEphemeralPublicKey
    }

    public static func unlockPayload(nonce: Data, clientID: UUID) -> Data {
        Data("sightline-unlock-v1".utf8) + nonce + Data(clientID.uuidString.utf8)
    }

    public static func makeAuthRequest(
        macID: UUID,
        clientID: UUID,
        clientName: String,
        clientModel: String,
        deviceKey: DeviceSigningKey,
        clientNonce: Data,
        ephemeral: EphemeralKeyAgreement
    ) throws -> AuthRequest {
        let payload = clientAuthPayload(
            macID: macID,
            clientNonce: clientNonce,
            clientEphemeralPublicKey: ephemeral.publicKeyData
        )
        let signature = try deviceKey.sign(payload)
        return AuthRequest(
            clientID: clientID,
            clientName: clientName,
            clientModel: clientModel,
            clientPublicKey: deviceKey.publicKey,
            clientNonce: clientNonce,
            clientEphemeralPublicKey: ephemeral.publicKeyData,
            signature: signature
        )
    }

    public static func verifyAuthRequest(
        _ request: AuthRequest,
        macID: UUID,
        expectedPublicKey: DevicePublicKey
    ) -> Bool {
        guard request.clientPublicKey == expectedPublicKey else { return false }
        let payload = clientAuthPayload(
            macID: macID,
            clientNonce: request.clientNonce,
            clientEphemeralPublicKey: request.clientEphemeralPublicKey
        )
        return DeviceSigningKey.verify(
            request.signature,
            for: payload,
            publicKey: expectedPublicKey
        )
    }

    public static func makeAuthChallenge(
        macID: UUID,
        clientNonce: Data,
        clientEphemeralPublicKey: Data,
        clientID: UUID,
        macNonce: Data,
        macEphemeral: EphemeralKeyAgreement,
        deviceKey: DeviceSigningKey
    ) throws -> AuthChallenge {
        let payload = macChallengePayload(
            clientNonce: clientNonce,
            macNonce: macNonce,
            clientEphemeralPublicKey: clientEphemeralPublicKey,
            macEphemeralPublicKey: macEphemeral.publicKeyData,
            clientID: clientID
        )
        let signature = try deviceKey.sign(payload)
        return AuthChallenge(
            macID: macID,
            macNonce: macNonce,
            macEphemeralPublicKey: macEphemeral.publicKeyData,
            signature: signature
        )
    }

    public static func verifyAuthChallenge(
        _ challenge: AuthChallenge,
        clientNonce: Data,
        clientEphemeralPublicKey: Data,
        clientID: UUID,
        expectedMacID: UUID,
        expectedMacPublicKey: DevicePublicKey
    ) -> Bool {
        guard challenge.macID == expectedMacID else { return false }
        let payload = macChallengePayload(
            clientNonce: clientNonce,
            macNonce: challenge.macNonce,
            clientEphemeralPublicKey: clientEphemeralPublicKey,
            macEphemeralPublicKey: challenge.macEphemeralPublicKey,
            clientID: clientID
        )
        return DeviceSigningKey.verify(
            challenge.signature,
            for: payload,
            publicKey: expectedMacPublicKey
        )
    }

    public static func makeAuthResponse(
        clientID: UUID,
        macNonce: Data,
        macEphemeralPublicKey: Data,
        deviceKey: DeviceSigningKey
    ) throws -> AuthResponse {
        let payload = clientAuthResponsePayload(
            macNonce: macNonce,
            clientID: clientID,
            macEphemeralPublicKey: macEphemeralPublicKey
        )
        let signature = try deviceKey.sign(payload)
        return AuthResponse(clientID: clientID, signature: signature)
    }

    public static func verifyAuthResponse(
        _ response: AuthResponse,
        clientID: UUID,
        macNonce: Data,
        macEphemeralPublicKey: Data,
        expectedPublicKey: DevicePublicKey
    ) -> Bool {
        guard response.clientID == clientID else { return false }
        let payload = clientAuthResponsePayload(
            macNonce: macNonce,
            clientID: clientID,
            macEphemeralPublicKey: macEphemeralPublicKey
        )
        return DeviceSigningKey.verify(
            response.signature,
            for: payload,
            publicKey: expectedPublicKey
        )
    }

    public static func deriveSessionKey(
        sharedSecret: SharedSecret,
        clientNonce: Data,
        macNonce: Data,
        macID: UUID,
        clientID: UUID
    ) -> Data {
        let salt = clientNonce + macNonce
        let info = Data("sightline-session-v1".utf8)
            + Data(macID.uuidString.utf8)
            + Data(clientID.uuidString.utf8)
        let key = sharedSecret.hkdfDerivedSymmetricKey(
            using: SHA256.self,
            salt: salt,
            sharedInfo: info,
            outputByteCount: 32
        )
        return key.withUnsafeBytes { Data($0) }
    }

    public static func deriveSessionKey(
        ephemeral: EphemeralKeyAgreement,
        peerEphemeralPublicKeyData: Data,
        clientNonce: Data,
        macNonce: Data,
        macID: UUID,
        clientID: UUID
    ) throws -> Data {
        let sharedSecret = try ephemeral.sharedSecret(with: peerEphemeralPublicKeyData)
        return deriveSessionKey(
            sharedSecret: sharedSecret,
            clientNonce: clientNonce,
            macNonce: macNonce,
            macID: macID,
            clientID: clientID
        )
    }

    public static func makeUnlockSignature(
        nonce: Data,
        clientID: UUID,
        deviceKey: DeviceSigningKey
    ) throws -> DeviceSignature {
        try deviceKey.sign(unlockPayload(nonce: nonce, clientID: clientID))
    }

    public static func verifyUnlockSignature(
        _ signature: DeviceSignature,
        nonce: Data,
        clientID: UUID,
        publicKey: DevicePublicKey
    ) -> Bool {
        DeviceSigningKey.verify(
            signature,
            for: unlockPayload(nonce: nonce, clientID: clientID),
            publicKey: publicKey
        )
    }
}

public enum RemoteUnlockCredentialStore {
    private static let service = "\(WireProtocol.keychainService).remote-unlock"

    public static func save(password: String, macID: UUID) throws {
        try KeychainStore.save(
            Data(password.utf8),
            service: service,
            account: macID.uuidString,
            requireBiometry: true
        )
    }

    public static func loadPassword(macID: UUID, context: LAContext? = nil) throws -> String? {
        guard let data = try KeychainStore.load(
            service: service,
            account: macID.uuidString,
            context: context
        ) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    public static func delete(macID: UUID) throws {
        try KeychainStore.delete(service: service, account: macID.uuidString)
    }
}
