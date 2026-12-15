import Foundation
import SightlineSecurity

public protocol MessageChannel: AnyObject, Sendable {
    func send(_ message: Data) async throws
    func receive() async throws -> Data
    func close() async
}

public final class EncryptedMessageChannel: MessageChannel, @unchecked Sendable {
    private let inner: MessageChannel
    private let cipher: SessionCipher

    public init(inner: MessageChannel, cipher: SessionCipher) {
        self.inner = inner
        self.cipher = cipher
    }

    public func send(_ message: Data) async throws {
        try await inner.send(cipher.seal(message))
    }

    public func receive() async throws -> Data {
        let sealed = try await inner.receive()
        return try cipher.open(sealed)
    }

    public func close() async {
        await inner.close()
    }
}

public final class MessageSender: @unchecked Sendable {
    private let continuation: AsyncStream<Data>.Continuation
    private let task: Task<Void, Never>

    public init(send: @escaping @Sendable (Data) async throws -> Void) {
        var streamContinuation: AsyncStream<Data>.Continuation!
        let stream = AsyncStream<Data> { streamContinuation = $0 }
        self.continuation = streamContinuation
        self.task = Task.detached(priority: .userInitiated) {
            for await data in stream {
                do {
                    try await send(data)
                } catch {
                    break
                }
            }
        }
    }

    public func enqueue(_ data: Data) {
        continuation.yield(data)
    }

    public func finish() {
        continuation.finish()
        task.cancel()
    }
}
