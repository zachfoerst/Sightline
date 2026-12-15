import Foundation
import SightlineProtocol

public final class WebSocketMessageChannel: MessageChannel, @unchecked Sendable {
    private let session: URLSession
    private let task: URLSessionWebSocketTask

    public init(url: URL, headers: [String: String] = [:]) {
        let configuration = URLSessionConfiguration.default
        configuration.waitsForConnectivity = false
        configuration.timeoutIntervalForRequest = 30
        let session = URLSession(configuration: configuration)
        var request = URLRequest(url: url)
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        self.session = session
        self.task = session.webSocketTask(with: request)
        self.task.maximumMessageSize = WireProtocol.maxFrameBytes + (64 * 1024)
        self.task.resume()
    }

    public func send(_ message: Data) async throws {
        try await task.send(.data(message))
    }

    public func receive() async throws -> Data {
        let message = try await task.receive()
        switch message {
        case .data(let data):
            return data
        case .string(let string):
            return Data(string.utf8)
        @unknown default:
            throw ChannelError.closed
        }
    }

    public func close() async {
        task.cancel(with: .normalClosure, reason: nil)
        session.invalidateAndCancel()
    }
}

public enum RelayEndpoint {
    public static func signalURL(base: URL, room: String, role: String) -> URL? {
        guard var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else {
            return nil
        }
        switch components.scheme?.lowercased() {
        case "http":
            components.scheme = "ws"
        case "https":
            components.scheme = "wss"
        case "ws", "wss":
            break
        default:
            return nil
        }
        components.path = WireProtocol.signalingPath
        components.queryItems = [
            URLQueryItem(name: "room", value: room),
            URLQueryItem(name: "role", value: role),
        ]
        return components.url
    }
}

public enum SentryWakeClient {
    public static func requestWake(
        relayURL: URL,
        token: String,
        macAddress: String,
        broadcast: String? = nil,
        session: URLSession = .shared
    ) async throws {
        guard var components = URLComponents(url: relayURL, resolvingAgainstBaseURL: false) else {
            throw ChannelError.invalidEndpoint
        }
        switch components.scheme?.lowercased() {
        case "ws":
            components.scheme = "http"
        case "wss":
            components.scheme = "https"
        default:
            break
        }
        var basePath = components.path
        while basePath.hasSuffix("/") {
            basePath.removeLast()
        }
        components.path = basePath + "/v1/wake/\(token)"
        guard let url = components.url else {
            throw ChannelError.invalidEndpoint
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        var body: [String: String] = ["macAddress": macAddress]
        if let broadcast {
            body["broadcast"] = broadcast
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (_, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse,
              (200..<300).contains(httpResponse.statusCode) else {
            throw ChannelError.connectionFailed("Relay wake request failed")
        }
    }
}
