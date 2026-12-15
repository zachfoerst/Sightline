import Foundation
import SightlineProtocol
@preconcurrency import WebRTC

public enum WebRTCChannelError: Error, LocalizedError {
    case closed
    case sendFailed
    case frameTooLarge(Int)

    public var errorDescription: String? {
        switch self {
        case .closed:
            return "WebRTC data channel closed"
        case .sendFailed:
            return "WebRTC data channel send failed"
        case .frameTooLarge(let size):
            return "WebRTC frame too large (\(size) bytes)"
        }
    }
}

private final class DataChannelDelegateBox: NSObject, RTCDataChannelDelegate {
    var onState: ((RTCDataChannelState) -> Void)?
    var onMessage: ((Data) -> Void)?

    func dataChannelDidChangeState(_ dataChannel: RTCDataChannel) {
        onState?(dataChannel.readyState)
    }

    func dataChannel(_ dataChannel: RTCDataChannel, didReceiveMessageWith buffer: RTCDataBuffer) {
        onMessage?(buffer.data)
    }
}

public final class WebRTCDataChannelChannel: MessageChannel, @unchecked Sendable {
    private static let chunkSize = 16 * 1024

    private let channel: RTCDataChannel
    private let retainedObjects: [AnyObject]
    private let delegateBox = DataChannelDelegateBox()
    private let lock = NSLock()
    private var receiveBuffer = Data()
    private var pendingMessages: [Data] = []
    private var receiverWaiter: CheckedContinuation<Data, Error>?
    private var openWaiter: CheckedContinuation<Void, Error>?
    private var isOpen = false
    private var isClosed = false
    private var closeError: Error?

    public init(channel: RTCDataChannel, retainedObjects: [AnyObject] = []) {
        self.channel = channel
        self.retainedObjects = retainedObjects
        let box = delegateBox
        box.onState = { [weak self] state in self?.handleState(state) }
        box.onMessage = { [weak self] data in self?.handleMessage(data) }
        channel.delegate = box
        let state = channel.readyState
        isOpen = state == .open
        isClosed = state == .closing || state == .closed
    }

    public static func connect(channel: RTCDataChannel, retainedObjects: [AnyObject] = []) async throws -> WebRTCDataChannelChannel {
        let wrapped = WebRTCDataChannelChannel(channel: channel, retainedObjects: retainedObjects)
        try await wrapped.waitUntilOpen()
        return wrapped
    }

    public func waitUntilOpen() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            lock.lock()
            if isOpen {
                lock.unlock()
                continuation.resume()
            } else if isClosed {
                let error = closeError ?? WebRTCChannelError.closed
                lock.unlock()
                continuation.resume(throwing: error)
            } else {
                openWaiter = continuation
                lock.unlock()
            }
        }
    }

    public func send(_ message: Data) async throws {
        guard message.count <= WireProtocol.maxFrameBytes else {
            throw WebRTCChannelError.frameTooLarge(message.count)
        }

        var framed = Data()
        appendWebRTCUInt32(UInt32(message.count), to: &framed)
        framed.append(message)

        var offset = 0
        while offset < framed.count {
            let end = min(offset + Self.chunkSize, framed.count)
            let chunk = framed.subdata(in: offset..<end)
            offset = end

            while true {
                if isClosedSnapshot() {
                    throw WebRTCChannelError.closed
                }
                if channel.bufferedAmount < 1_000_000 {
                    break
                }
                try await Task.sleep(nanoseconds: 2_000_000)
            }

            guard channel.sendData(RTCDataBuffer(data: chunk, isBinary: true)) else {
                throw WebRTCChannelError.sendFailed
            }
        }
    }

    public func receive() async throws -> Data {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
            lock.lock()
            if !pendingMessages.isEmpty {
                let message = pendingMessages.removeFirst()
                lock.unlock()
                continuation.resume(returning: message)
            } else if isClosed {
                let error = closeError ?? WebRTCChannelError.closed
                lock.unlock()
                continuation.resume(throwing: error)
            } else {
                receiverWaiter = continuation
                lock.unlock()
            }
        }
    }

    public func close() async {
        channel.close()
        handleClosed(error: WebRTCChannelError.closed)
    }

    private func isClosedSnapshot() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return isClosed
    }

    private func handleState(_ state: RTCDataChannelState) {
        lock.lock()
        isOpen = state == .open
        if state == .open, let waiter = openWaiter {
            openWaiter = nil
            lock.unlock()
            waiter.resume()
            return
        }
        lock.unlock()

        if state == .closing || state == .closed {
            handleClosed(error: WebRTCChannelError.closed)
        }
    }

    private func handleClosed(error: Error) {
        lock.lock()
        guard !isClosed else {
            lock.unlock()
            return
        }
        isClosed = true
        closeError = error
        let open = openWaiter
        openWaiter = nil
        let receiver = receiverWaiter
        receiverWaiter = nil
        lock.unlock()
        open?.resume(throwing: error)
        receiver?.resume(throwing: error)
    }

    private func handleMessage(_ data: Data) {
        var waiter: CheckedContinuation<Data, Error>?
        var firstMessage: Data?

        lock.lock()
        receiveBuffer.append(data)
        while receiveBuffer.count >= 4 {
            let length = Int(readWebRTCUInt32(receiveBuffer.prefix(4)))
            guard length >= 0, length <= WireProtocol.maxFrameBytes else {
                lock.unlock()
                channel.close()
                handleClosed(error: WebRTCChannelError.frameTooLarge(length))
                return
            }
            guard receiveBuffer.count >= 4 + length else {
                break
            }
            let message = receiveBuffer.subdata(in: 4..<(4 + length))
            receiveBuffer = Data(receiveBuffer.dropFirst(4 + length))
            if receiverWaiter != nil, firstMessage == nil {
                waiter = receiverWaiter
                receiverWaiter = nil
                firstMessage = message
            } else {
                pendingMessages.append(message)
            }
        }
        lock.unlock()

        if let waiter, let firstMessage {
            waiter.resume(returning: firstMessage)
        }
    }
}

private func appendWebRTCUInt32(_ value: UInt32, to data: inout Data) {
    var bigEndian = value.bigEndian
    withUnsafeBytes(of: &bigEndian) { data.append(contentsOf: $0) }
}

private func readWebRTCUInt32(_ data: Data) -> UInt32 {
    var value: UInt32 = 0
    for byte in data {
        value = (value << 8) | UInt32(byte)
    }
    return value
}
