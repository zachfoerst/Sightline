import XCTest
@testable import SightlineProtocol
@testable import SightlineTransport

private final class InMemoryChannel: MessageChannel, @unchecked Sendable {
    private let lock = NSLock()
    private var peer: InMemoryChannel?
    private var pending: [Data] = []
    private var waiter: CheckedContinuation<Data, Error>?
    private var closed = false

    func connect(to other: InMemoryChannel) {
        lock.lock()
        peer = other
        lock.unlock()
    }

    func send(_ message: Data) async throws {
        let target = peerSnapshot()
        guard let target else { throw ChannelError.closed }
        target.enqueue(message)
    }

    func receive() async throws -> Data {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
            lock.lock()
            if !pending.isEmpty {
                let data = pending.removeFirst()
                lock.unlock()
                continuation.resume(returning: data)
            } else if closed {
                lock.unlock()
                continuation.resume(throwing: ChannelError.closed)
            } else {
                waiter = continuation
                lock.unlock()
            }
        }
    }

    func close() async {
        let pendingWaiter = closeSnapshot()
        pendingWaiter?.resume(throwing: ChannelError.closed)
    }

    private func peerSnapshot() -> InMemoryChannel? {
        lock.lock()
        defer { lock.unlock() }
        return peer
    }

    private func closeSnapshot() -> CheckedContinuation<Data, Error>? {
        lock.lock()
        defer { lock.unlock() }
        closed = true
        let pendingWaiter = waiter
        waiter = nil
        return pendingWaiter
    }

    private func enqueue(_ data: Data) {
        lock.lock()
        if let pendingWaiter = waiter {
            waiter = nil
            lock.unlock()
            pendingWaiter.resume(returning: data)
            return
        }
        pending.append(data)
        lock.unlock()
    }
}

final class WebRTCLoopbackTests: XCTestCase {
    func testWebRTCDataChannelLoopbackWithFragmentation() async throws {
        let hostSignaling = InMemoryChannel()
        let clientSignaling = InMemoryChannel()
        hostSignaling.connect(to: clientSignaling)
        clientSignaling.connect(to: hostSignaling)

        let hostChannelBox = LockedBox<MessageChannel?>(nil)
        let server = WebRTCServer(signaling: hostSignaling, iceServers: []) { channel in
            hostChannelBox.set(channel)
        }
        await server.start()

        let connector = WebRTCClientConnector(signaling: clientSignaling, iceServers: [])
        let clientChannel = try await connector.connect(timeout: 25)

        var hostChannel: MessageChannel?
        for _ in 0..<100 {
            hostChannel = hostChannelBox.get()
            if hostChannel != nil {
                break
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        let serverChannel = try XCTUnwrap(hostChannel)

        let payload = Data((0..<2048).map { UInt8($0 % 251) })
        let largePayload = payload + payload + payload + payload
        try await clientChannel.send(largePayload)
        let received = try await serverChannel.receive()
        XCTAssertEqual(received, largePayload)

        try await serverChannel.send(Data("reply".utf8))
        let reply = try await clientChannel.receive()
        XCTAssertEqual(reply, Data("reply".utf8))

        await clientChannel.close()
        await serverChannel.close()
        await server.stop()
    }
}
