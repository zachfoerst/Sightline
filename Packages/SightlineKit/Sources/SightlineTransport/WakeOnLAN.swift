import Darwin
import Foundation
import SightlineProtocol

public enum WakeOnLANError: Error, LocalizedError {
    case invalidMACAddress
    case invalidBroadcastAddress
    case socketFailed(Int32)

    public var errorDescription: String? {
        switch self {
        case .invalidMACAddress:
            return "Invalid MAC address"
        case .invalidBroadcastAddress:
            return "Invalid broadcast address"
        case .socketFailed(let code):
            return "Socket error \(code)"
        }
    }
}

public enum WakeOnLAN {
    public static func send(
        macAddress: String,
        broadcast: String = "255.255.255.255",
        port: UInt16 = WireProtocol.wakeMagicPort
    ) throws {
        let cleaned = macAddress
            .replacingOccurrences(of: ":", with: "")
            .replacingOccurrences(of: "-", with: "")
        guard cleaned.count == 12, let value = UInt64(cleaned, radix: 16) else {
            throw WakeOnLANError.invalidMACAddress
        }

        var macBytes: [UInt8] = []
        for shift in stride(from: 40, through: 0, by: -8) {
            macBytes.append(UInt8((value >> UInt64(shift)) & 0xFF))
        }

        var packet = [UInt8](repeating: 0xFF, count: 6)
        for _ in 0..<16 {
            packet.append(contentsOf: macBytes)
        }

        var broadcastAddress = in_addr()
        guard inet_pton(AF_INET, broadcast, &broadcastAddress) == 1 else {
            throw WakeOnLANError.invalidBroadcastAddress
        }

        let descriptor = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard descriptor >= 0 else {
            throw WakeOnLANError.socketFailed(errno)
        }
        defer { close(descriptor) }

        var enable: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_BROADCAST, &enable, socklen_t(MemoryLayout<Int32>.size))

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr = broadcastAddress

        let result = packet.withUnsafeBytes { raw -> ssize_t in
            withUnsafePointer(to: &address) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { socketAddress in
                    sendto(
                        descriptor,
                        raw.baseAddress,
                        raw.count,
                        0,
                        socketAddress,
                        socklen_t(MemoryLayout<sockaddr_in>.size)
                    )
                }
            }
        }
        guard result >= 0 else {
            throw WakeOnLANError.socketFailed(errno)
        }
    }
}
