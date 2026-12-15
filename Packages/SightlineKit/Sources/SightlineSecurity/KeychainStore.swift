import Foundation
import LocalAuthentication
import Security

public enum KeychainError: Error, LocalizedError {
    case osStatus(OSStatus)
    case accessControlCreationFailed
    case invalidData

    public var errorDescription: String? {
        switch self {
        case .osStatus(let status):
            return "Keychain error \(status)"
        case .accessControlCreationFailed:
            return "Unable to create biometric access control"
        case .invalidData:
            return "Keychain item contained unexpected data"
        }
    }
}

public enum KeychainStore {
    public static func save(
        _ data: Data,
        service: String,
        account: String,
        requireBiometry: Bool = false
    ) throws {
        do {
            try save(
                data,
                service: service,
                account: account,
                requireBiometry: requireBiometry,
                useDataProtection: true
            )
        } catch KeychainError.osStatus(let status) where shouldRetryWithoutDataProtection(status) {
            try save(
                data,
                service: service,
                account: account,
                requireBiometry: requireBiometry,
                useDataProtection: false
            )
        }
    }

    public static func load(
        service: String,
        account: String,
        context: LAContext? = nil
    ) throws -> Data? {
        do {
            return try load(
                service: service,
                account: account,
                context: context,
                useDataProtection: true
            )
        } catch KeychainError.osStatus(let status) where shouldRetryWithoutDataProtection(status) {
            return try load(
                service: service,
                account: account,
                context: context,
                useDataProtection: false
            )
        }
    }

    public static func delete(service: String, account: String) throws {
        do {
            try delete(service: service, account: account, useDataProtection: true)
        } catch KeychainError.osStatus(let status) where shouldRetryWithoutDataProtection(status) {
            try delete(service: service, account: account, useDataProtection: false)
        }
    }

    private static func baseQuery(
        service: String,
        account: String,
        useDataProtection: Bool
    ) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        if useDataProtection {
            query[kSecUseDataProtectionKeychain as String] = true
        }
        return query
    }

    private static func save(
        _ data: Data,
        service: String,
        account: String,
        requireBiometry: Bool,
        useDataProtection: Bool
    ) throws {
        let query = baseQuery(service: service, account: account, useDataProtection: useDataProtection)
        SecItemDelete(query as CFDictionary)

        var attributes = query
        attributes[kSecValueData as String] = data

        if requireBiometry {
            var accessError: Unmanaged<CFError>?
            guard let access = SecAccessControlCreateWithFlags(
                kCFAllocatorDefault,
                kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                [.biometryCurrentSet],
                &accessError
            ) else {
                throw KeychainError.accessControlCreationFailed
            }
            attributes[kSecAttrAccessControl as String] = access
        } else {
            attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        }

        let status = SecItemAdd(attributes as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw KeychainError.osStatus(status)
        }
    }

    private static func load(
        service: String,
        account: String,
        context: LAContext?,
        useDataProtection: Bool
    ) throws -> Data? {
        var query = baseQuery(service: service, account: account, useDataProtection: useDataProtection)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        if let context {
            query[kSecUseAuthenticationContext as String] = context
        }

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        switch status {
        case errSecSuccess:
            guard let data = item as? Data else { throw KeychainError.invalidData }
            return data
        case errSecItemNotFound:
            return nil
        default:
            throw KeychainError.osStatus(status)
        }
    }

    private static func delete(
        service: String,
        account: String,
        useDataProtection: Bool
    ) throws {
        let query = baseQuery(service: service, account: account, useDataProtection: useDataProtection)
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.osStatus(status)
        }
    }

    private static func shouldRetryWithoutDataProtection(_ status: OSStatus) -> Bool {
        status == OSStatus(-34018) || status == errSecParam || status == errSecNotAvailable
    }
}
