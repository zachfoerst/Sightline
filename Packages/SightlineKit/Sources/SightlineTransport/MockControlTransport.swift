import Foundation
import SightlineProtocol
import os

public final class MockControlTransport: ControlTransport, @unchecked Sendable {
    public var state: TransportState {
        stateLock.withLock { $0 }
    }

    public let messages: AsyncStream<ControlMessage>

    public var sent: [ControlMessage] {
        sentLock.withLock { $0 }
    }

    private let continuation: AsyncStream<ControlMessage>.Continuation
    private let stateLock = OSAllocatedUnfairLock(initialState: TransportState.idle)
    private let sentLock = OSAllocatedUnfairLock(initialState: [ControlMessage]())

    public init() {
        var streamContinuation: AsyncStream<ControlMessage>.Continuation!
        messages = AsyncStream { streamContinuation = $0 }
        continuation = streamContinuation
    }

    public func connect() async throws {
        stateLock.withLock { $0 = .connected }
    }

    public func disconnect() async {
        stateLock.withLock { $0 = .disconnected }
        continuation.finish()
    }

    public func send(_ message: ControlMessage) async throws {
        sentLock.withLock { $0.append(message) }
    }

    public func inject(_ message: ControlMessage) {
        continuation.yield(message)
    }
}
