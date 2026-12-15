import CryptoKit
import Foundation
import SightlineProtocol

public enum DeviceSigningKeyError: Error, LocalizedError {
    case keyCreationFailed

    public var errorDescription: String? {
        switch self {
        case .keyCreationFailed:
            return "Unable to create a device signing key"
        }
    }
}

public struct DeviceSigningKey: @unchecked Sendable {
    private enum Storage {
        case secureEnclave(SecureEnclave.P256.Signing.PrivateKey)
        case software(P256.Signing.PrivateKey)
    }

    private let storage: Storage

    public init(secureEnclaveKey: SecureEnclave.P256.Signing.PrivateKey) {
        self.storage = .secureEnclave(secureEnclaveKey)
    }

    public init(softwareKey: P256.Signing.PrivateKey) {
        self.storage = .software(softwareKey)
    }

    public var isHardwareBacked: Bool {
        if case .secureEnclave = storage { return true }
        return false
    }

    public var publicKey: DevicePublicKey {
        switch storage {
        case .secureEnclave(let key):
            return DevicePublicKey(
                algorithm: .p256,
                x963Representation: key.publicKey.x963Representation
            )
        case .software(let key):
            return DevicePublicKey(
                algorithm: .p256,
                x963Representation: key.publicKey.x963Representation
            )
        }
    }

    public static func loadOrCreate(
        account: String,
        service: String = "\(WireProtocol.keychainService).device-key"
    ) throws -> DeviceSigningKey {
        let hardwareAccount = "\(account).secure-enclave"
        if let stored = try? KeychainStore.load(service: service, account: hardwareAccount),
           let key = try? SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: stored) {
            return DeviceSigningKey(secureEnclaveKey: key)
        }

        if let key = try? SecureEnclave.P256.Signing.PrivateKey(),
           (try? KeychainStore.save(key.dataRepresentation, service: service, account: hardwareAccount)) != nil,
           let stored = try? KeychainStore.load(service: service, account: hardwareAccount),
           let reloaded = try? SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: stored) {
            return DeviceSigningKey(secureEnclaveKey: reloaded)
        }
        try? KeychainStore.delete(service: service, account: hardwareAccount)

        let softwareAccount = "\(account).software"
        if let stored = try? KeychainStore.load(service: service, account: softwareAccount),
           let key = try? P256.Signing.PrivateKey(rawRepresentation: stored) {
            return DeviceSigningKey(softwareKey: key)
        }

        let key = P256.Signing.PrivateKey()
        try KeychainStore.save(key.rawRepresentation, service: service, account: softwareAccount)
        if let stored = try? KeychainStore.load(service: service, account: softwareAccount),
           let reloaded = try? P256.Signing.PrivateKey(rawRepresentation: stored) {
            return DeviceSigningKey(softwareKey: reloaded)
        }
        return DeviceSigningKey(softwareKey: key)
    }

    public static func software() -> DeviceSigningKey {
        DeviceSigningKey(softwareKey: P256.Signing.PrivateKey())
    }

    public func sign(_ data: Data) throws -> DeviceSignature {
        switch storage {
        case .secureEnclave(let key):
            let signature = try key.signature(for: data)
            return DeviceSignature(algorithm: .p256, rawRepresentation: signature.rawRepresentation)
        case .software(let key):
            let signature = try key.signature(for: data)
            return DeviceSignature(algorithm: .p256, rawRepresentation: signature.rawRepresentation)
        }
    }

    public func verify(_ signature: DeviceSignature, for data: Data) -> Bool {
        Self.verify(signature, for: data, publicKey: publicKey)
    }

    public static func verify(
        _ signature: DeviceSignature,
        for data: Data,
        publicKey: DevicePublicKey
    ) -> Bool {
        guard signature.algorithm == .p256,
              let p256PublicKey = try? P256.Signing.PublicKey(x963Representation: publicKey.x963Representation),
              let p256Signature = try? P256.Signing.ECDSASignature(rawRepresentation: signature.rawRepresentation) else {
            return false
        }
        return p256PublicKey.isValidSignature(p256Signature, for: data)
    }
}
