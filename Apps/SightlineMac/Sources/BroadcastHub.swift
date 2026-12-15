import Foundation
import os
import SightlineProtocol
import SightlineTransport

final class BroadcastHub: @unchecked Sendable {
    private let senders = OSAllocatedUnfairLock(initialState: [UUID: MessageSender]())

    func add(_ id: UUID, sender: MessageSender) {
        senders.withLock { $0[id] = sender }
    }

    func remove(_ id: UUID) {
        senders.withLock { _ = $0.removeValue(forKey: id) }
    }

    func broadcast(_ frame: WireFrame) {
        guard let data = try? WireFrameCodec.encode(frame) else { return }
        senders.withLock { current in
            for sender in current.values {
                sender.enqueue(data)
            }
        }
    }

    func broadcastControl(_ message: ControlMessage) {
        broadcast(.control(message))
    }
}
