import Foundation

#if canImport(Darwin)
import Darwin
#endif

public enum LocalNetworkInfo {
    public static func ipv4Addresses() -> [String] {
        var entries: [(name: String, ip: String)] = []
        var pointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&pointer) == 0, let first = pointer else { return [] }
        defer { freeifaddrs(pointer) }

        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let current = cursor {
            defer { cursor = current.pointee.ifa_next }
            let flags = Int32(current.pointee.ifa_flags)
            let isUp = (flags & IFF_UP) != 0
            let isLoopback = (flags & IFF_LOOPBACK) != 0
            guard isUp, !isLoopback, let address = current.pointee.ifa_addr else { continue }
            guard address.pointee.sa_family == UInt8(AF_INET) else { continue }

            let name = String(cString: current.pointee.ifa_name)
            if name.hasPrefix("lo") || name.hasPrefix("utun") || name.hasPrefix("awdl")
                || name.hasPrefix("llw") || name.hasPrefix("bridge") || name.hasPrefix("anpi") {
                continue
            }

            var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let status = getnameinfo(
                address,
                socklen_t(address.pointee.sa_len),
                &hostname,
                socklen_t(hostname.count),
                nil,
                0,
                NI_NUMERICHOST
            )
            if status == 0 {
                let ip = String(
                    decoding: hostname.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) },
                    as: UTF8.self
                )
                if !ip.isEmpty {
                    entries.append((name: name, ip: ip))
                }
            }
        }

        entries.sort { lhs, rhs in
            let lhsScore = lhs.name == "en0" ? 0 : (lhs.name.hasPrefix("en") ? 1 : 2)
            let rhsScore = rhs.name == "en0" ? 0 : (rhs.name.hasPrefix("en") ? 1 : 2)
            return lhsScore < rhsScore
        }

        var results: [String] = []
        for entry in entries where !results.contains(entry.ip) {
            results.append(entry.ip)
        }
        return results
    }

    public static func macAddresses() -> [String] {
        var results: [(name: String, mac: String)] = []
        var pointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&pointer) == 0, let first = pointer else { return [] }
        defer { freeifaddrs(pointer) }

        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let current = cursor {
            defer { cursor = current.pointee.ifa_next }
            guard let address = current.pointee.ifa_addr else { continue }
            guard address.pointee.sa_family == UInt8(AF_LINK) else { continue }
            let name = String(cString: current.pointee.ifa_name)
            guard name.hasPrefix("en") else { continue }

            let link = UnsafeRawPointer(address).assumingMemoryBound(to: sockaddr_dl.self)
            let length = Int(link.pointee.sdl_alen)
            guard length == 6 else { continue }
            let nameLength = Int(link.pointee.sdl_nlen)
            let base = UnsafeRawPointer(link).advanced(by: 8 + nameLength)
            let bytes = UnsafeRawBufferPointer(start: base, count: 6)
            let parts = bytes.map { String(format: "%02X", $0) }
            results.append((name: name, mac: parts.joined(separator: ":")))
        }

        results.sort { lhs, rhs in
            if lhs.name == "en0" { return true }
            if rhs.name == "en0" { return false }
            return lhs.name < rhs.name
        }

        var unique: [String] = []
        for entry in results where !unique.contains(entry.mac) {
            unique.append(entry.mac)
        }
        return unique
    }
}
