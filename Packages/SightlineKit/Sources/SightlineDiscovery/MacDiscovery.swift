import Foundation
import Network
import SightlineProtocol

public struct DiscoveredMac: Identifiable, @unchecked Sendable {
    public let name: String
    public let endpoint: NWEndpoint

    public var id: String { name }

    public init(name: String, endpoint: NWEndpoint) {
        self.name = name
        self.endpoint = endpoint
    }
}

public final class MacBrowser: @unchecked Sendable {
    private let queue = DispatchQueue(label: "ai.sightline.discovery.browser")
    private var browser: NWBrowser?
    private var continuation: AsyncStream<[DiscoveredMac]>.Continuation?

    public init() {}

    public func updates() -> AsyncStream<[DiscoveredMac]> {
        AsyncStream { continuation in
            self.continuation = continuation
            continuation.onTermination = { [weak self] _ in
                self?.stop()
            }
        }
    }

    public func start() {
        stop()

        let parameters = NWParameters.tcp
        parameters.includePeerToPeer = true
        let browser = NWBrowser(
            for: .bonjour(type: WireProtocol.bonjourServiceType, domain: nil),
            using: parameters
        )
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self else { return }
            var discovered: [DiscoveredMac] = []
            for result in results {
                if case let .service(name, _, _, _) = result.endpoint {
                    discovered.append(DiscoveredMac(name: name, endpoint: result.endpoint))
                }
            }
            discovered.sort { $0.name < $1.name }
            let snapshot = discovered
            self.queue.async {
                self.continuation?.yield(snapshot)
            }
        }
        browser.stateUpdateHandler = { _ in }
        browser.start(queue: queue)
        self.browser = browser
    }

    public func stop() {
        browser?.cancel()
        browser = nil
        queue.async { [weak self] in
            self?.continuation?.yield([])
        }
    }
}

public final class MacAdvertiser: @unchecked Sendable {
    private let queue = DispatchQueue(label: "ai.sightline.discovery.advertiser")
    private let name: String
    private let port: UInt16
    private var listener: NWListener?

    public init(name: String, port: UInt16 = WireProtocol.defaultControlPort) {
        self.name = name
        self.port = port
    }

    public func start() throws {
        stop()
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return }
        let listener = try NWListener(using: .tcp, on: nwPort)
        listener.service = NWListener.Service(name: name, type: WireProtocol.bonjourServiceType)
        listener.newConnectionHandler = { connection in
            connection.cancel()
        }
        listener.stateUpdateHandler = { _ in }
        listener.start(queue: queue)
        self.listener = listener
    }

    public func stop() {
        listener?.cancel()
        listener = nil
    }
}
