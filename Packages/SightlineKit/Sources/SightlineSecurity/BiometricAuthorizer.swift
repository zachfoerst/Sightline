import Foundation
import LocalAuthentication

public enum BiometricKind: String, Sendable {
    case none
    case touchID
    case faceID
    case opticID
    case unknown
}

public enum BiometricError: Error, LocalizedError, Sendable {
    case unavailable(String)
    case failed(String)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .unavailable(let reason):
            return reason
        case .failed(let reason):
            return reason
        case .cancelled:
            return "Authentication was cancelled"
        }
    }
}

public enum BiometricAuthorizer {
    public static func kind() -> BiometricKind {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) else {
            return .none
        }
        switch context.biometryType {
        case .faceID:
            return .faceID
        case .touchID:
            return .touchID
        case .opticID:
            return .opticID
        case .none:
            return .none
        @unknown default:
            return .unknown
        }
    }

    public static func authenticate(
        reason: String,
        context: LAContext = LAContext()
    ) async throws {
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) else {
            throw BiometricError.unavailable(error?.localizedDescription ?? "Biometrics are unavailable")
        }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason) { success, evaluationError in
                if success {
                    continuation.resume()
                } else {
                    let nsError = evaluationError as NSError?
                    if nsError?.code == LAError.userCancel.rawValue || nsError?.code == LAError.systemCancel.rawValue {
                        continuation.resume(throwing: BiometricError.cancelled)
                    } else {
                        continuation.resume(
                            throwing: BiometricError.failed(evaluationError?.localizedDescription ?? "Authentication failed")
                        )
                    }
                }
            }
        }
    }
}
