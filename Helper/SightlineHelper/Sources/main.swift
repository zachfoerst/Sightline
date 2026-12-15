import ApplicationServices
import CoreGraphics
import Darwin
import Foundation
import SightlineProtocol
import os

private let logger = Logger(subsystem: "ai.sightline.helper", category: "daemon")

enum LocalWakeError: Error, LocalizedError {
    case invalidMACAddress
    case socketFailed(Int32)

    var errorDescription: String? {
        switch self {
        case .invalidMACAddress:
            return "Invalid MAC address"
        case .socketFailed(let code):
            return "Socket error \(code)"
        }
    }
}

enum LocalWake {
    static func sendMagicPacket(
        to macAddress: String,
        broadcast: String = "255.255.255.255",
        port: UInt16 = WireProtocol.wakeMagicPort
    ) throws {
        let cleaned = macAddress
            .replacingOccurrences(of: ":", with: "")
            .replacingOccurrences(of: "-", with: "")
        guard cleaned.count == 12, let value = UInt64(cleaned, radix: 16) else {
            throw LocalWakeError.invalidMACAddress
        }

        var macBytes: [UInt8] = []
        for shift in stride(from: 40, through: 0, by: -8) {
            macBytes.append(UInt8((value >> UInt64(shift)) & 0xFF))
        }

        var packet = [UInt8](repeating: 0xFF, count: 6)
        for _ in 0..<16 {
            packet.append(contentsOf: macBytes)
        }

        let descriptor = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard descriptor >= 0 else {
            throw LocalWakeError.socketFailed(errno)
        }
        defer { close(descriptor) }

        var enable: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_BROADCAST, &enable, socklen_t(MemoryLayout<Int32>.size))

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr(broadcast)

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
            throw LocalWakeError.socketFailed(errno)
        }
    }
}

final class HelperService: NSObject, SightlineHelperXPC {
    func helperVersion(withReply reply: @escaping (String) -> Void) {
        let version = ProcessInfo.processInfo.operatingSystemVersionString
        reply("Sightline Helper 0.1.0 (\(version))")
    }

    func wake(macAddress: String, reply: @escaping (Bool, String?) -> Void) {
        do {
            try LocalWake.sendMagicPacket(to: macAddress)
            logger.info("Wake-on-LAN packet sent")
            reply(true, nil)
        } catch {
            logger.error("Wake-on-LAN failed: \(error.localizedDescription, privacy: .public)")
            reply(false, error.localizedDescription)
        }
    }

    func unlock(challenge: Data, signature: Data, reply: @escaping (Bool, String?) -> Void) {
        logger.info("Unlock request received (challenge=\(challenge.count) bytes, signature=\(signature.count) bytes)")
        reply(false, "Passwordless unlock plugin is not enabled in this build")
    }

    func enterCredential(_ credential: Data, reply: @escaping (Bool, String?) -> Void) {
        guard let password = String(data: credential, encoding: .utf8), !password.isEmpty else {
            reply(false, "Empty credential")
            return
        }
        let promptOptions = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        guard AXIsProcessTrustedWithOptions(promptOptions) else {
            reply(false, "Grant Accessibility permission to the Sightline helper in System Settings")
            return
        }

        let source = CGEventSource(stateID: .hidSystemState)
        let utf16 = Array(password.utf16)

        func postUnicode(_ isDown: Bool) {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: isDown) else {
                return
            }
            utf16.withUnsafeBufferPointer { buffer in
                if let base = buffer.baseAddress {
                    event.keyboardSetUnicodeString(stringLength: utf16.count, unicodeString: base)
                }
            }
            event.post(tap: .cghidEventTap)
        }

        postUnicode(true)
        postUnicode(false)

        DispatchQueue.global().asyncAfter(deadline: .now() + 0.15) {
            if let down = CGEvent(keyboardEventSource: source, virtualKey: 36, keyDown: true) {
                down.post(tap: .cghidEventTap)
            }
            if let up = CGEvent(keyboardEventSource: source, virtualKey: 36, keyDown: false) {
                up.post(tap: .cghidEventTap)
            }
            logger.info("Credential injected at login window")
            reply(true, nil)
        }
    }

    func approveUnlock(ttlSeconds: Double, reply: @escaping (Bool, String?) -> Void) {
        do {
            let directory = URL(fileURLWithPath: "/var/run/ai.sightline", isDirectory: true)
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o700],
                ofItemAtPath: directory.path
            )
            let approval: [String: Any] = [
                "approved": true,
                "expiresAt": Date().addingTimeInterval(max(5, min(120, ttlSeconds))),
            ]
            let data = try PropertyListSerialization.data(
                fromPropertyList: approval,
                format: .xml,
                options: 0
            )
            let fileURL = directory.appendingPathComponent("unlock-approval")
            try data.write(to: fileURL, options: .atomic)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o600],
                ofItemAtPath: fileURL.path
            )
            logger.info("Passwordless unlock approval written")
            reply(true, nil)
        } catch {
            logger.error("Failed to write unlock approval: \(error.localizedDescription, privacy: .public)")
            reply(false, error.localizedDescription)
        }
    }

    func lock(reply: @escaping (Bool) -> Void) {
        reply(true)
    }
}

final class HelperListenerDelegate: NSObject, NSXPCListenerDelegate {
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection newConnection: NSXPCConnection) -> Bool {
        newConnection.exportedInterface = NSXPCInterface(with: SightlineHelperXPC.self)
        newConnection.exportedObject = HelperService()
        newConnection.resume()
        return true
    }
}

let listener = NSXPCListener(machServiceName: WireProtocol.helperMachService)
#if !DEBUG
listener.setConnectionCodeSigningRequirement(
    "identifier \"ai.sightline.mac\" and anchor apple generic"
)
#endif
let listenerDelegate = HelperListenerDelegate()
listener.delegate = listenerDelegate
listener.resume()
logger.info("Sightline helper listening on \(WireProtocol.helperMachService, privacy: .public)")
dispatchMain()
