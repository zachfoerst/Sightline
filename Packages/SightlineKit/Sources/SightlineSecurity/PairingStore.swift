import Foundation
import SightlineProtocol

public final class PairingStore {
    private let service: String
    private let account = "paired-macs"

    public init(service: String = "\(WireProtocol.keychainService).pairings") {
        self.service = service
    }

    public func load() throws -> [PairedMac] {
        guard let data = try KeychainStore.load(service: service, account: account) else {
            return []
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode([PairedMac].self, from: data)
    }

    public func save(_ macs: [PairedMac]) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try KeychainStore.save(try encoder.encode(macs), service: service, account: account)
    }

    public func upsert(_ mac: PairedMac) throws {
        var macs = try load()
        if let index = macs.firstIndex(where: { $0.id == mac.id }) {
            macs[index] = mac
        } else {
            macs.append(mac)
        }
        try save(macs)
    }

    public func remove(id: UUID) throws {
        try save(try load().filter { $0.id != id })
    }
}

public final class PairedClientStore {
    private let service: String
    private let account = "paired-clients"

    public init(service: String = "\(WireProtocol.keychainService).clients") {
        self.service = service
    }

    public func load() throws -> [PairedClient] {
        guard let data = try KeychainStore.load(service: service, account: account) else {
            return []
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode([PairedClient].self, from: data)
    }

    public func save(_ clients: [PairedClient]) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try KeychainStore.save(try encoder.encode(clients), service: service, account: account)
    }

    public func upsert(_ client: PairedClient) throws {
        var clients = try load()
        if let index = clients.firstIndex(where: { $0.id == client.id }) {
            clients[index] = client
        } else {
            clients.append(client)
        }
        try save(clients)
    }

    public func remove(id: UUID) throws {
        try save(try load().filter { $0.id != id })
    }
}
