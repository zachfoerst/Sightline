import Foundation
import SightlineProtocol

enum HelperClientError: Error, LocalizedError {
    case unavailable
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .unavailable:
            return "Sightline helper is not installed"
        case .failed(let message):
            return message
        }
    }
}

final class HelperClient: @unchecked Sendable {
    private let lock = NSLock()
    private var connection: NSXPCConnection?

    private func openConnection() -> NSXPCConnection {
        lock.lock()
        defer { lock.unlock() }
        if let connection {
            return connection
        }
        let connection = NSXPCConnection(
            machServiceName: WireProtocol.helperMachService,
            options: .privileged
        )
        connection.remoteObjectInterface = NSXPCInterface(with: SightlineHelperXPC.self)
        connection.invalidationHandler = { [weak self] in
            self?.invalidate()
        }
        connection.interruptionHandler = { [weak self] in
            self?.invalidate()
        }
        connection.resume()
        self.connection = connection
        return connection
    }

    private func invalidate() {
        lock.lock()
        connection?.invalidate()
        connection = nil
        lock.unlock()
    }

    func enterCredential(_ credential: Data) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let connection = openConnection()
            let proxy = connection.remoteObjectProxyWithErrorHandler { error in
                continuation.resume(throwing: HelperClientError.failed(error.localizedDescription))
            }
            guard let helper = proxy as? SightlineHelperXPC else {
                continuation.resume(throwing: HelperClientError.unavailable)
                return
            }
            helper.enterCredential(credential) { success, message in
                if success {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: HelperClientError.failed(message ?? "Unlock failed"))
                }
            }
        }
    }

    func approveUnlock(ttlSeconds: Double = 30) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let connection = openConnection()
            let proxy = connection.remoteObjectProxyWithErrorHandler { error in
                continuation.resume(throwing: HelperClientError.failed(error.localizedDescription))
            }
            guard let helper = proxy as? SightlineHelperXPC else {
                continuation.resume(throwing: HelperClientError.unavailable)
                return
            }
            helper.approveUnlock(ttlSeconds: ttlSeconds) { success, message in
                if success {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: HelperClientError.failed(message ?? "Unlock approval failed"))
                }
            }
        }
    }

    func helperVersion() async throws -> String {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in
            let connection = openConnection()
            let proxy = connection.remoteObjectProxyWithErrorHandler { error in
                continuation.resume(throwing: HelperClientError.failed(error.localizedDescription))
            }
            guard let helper = proxy as? SightlineHelperXPC else {
                continuation.resume(throwing: HelperClientError.unavailable)
                return
            }
            helper.helperVersion { version in
                continuation.resume(returning: version)
            }
        }
    }
}
