import XCTest
@testable import SightlineProtocol

final class ProtocolTests: XCTestCase {
    private let key = DevicePublicKey(
        algorithm: .p256,
        x963Representation: Data(repeating: 0x04, count: 65)
    )

    func testPairingCodecRoundTrip() throws {
        let payload = PairingPayload(
            macID: UUID(),
            macName: "Studio Mac",
            macModel: "Mac15,9",
            publicKey: key,
            addresses: ["192.168.1.20"],
            port: 47821,
            nonce: Data([1, 2, 3, 4]),
            issuedAt: Date(timeIntervalSince1970: 1_000),
            expiresAt: Date(timeIntervalSince1970: 2_000),
            macAddresses: ["AA:BB:CC:DD:EE:FF"],
            relayURL: "https://relay.example.com",
            wakeToken: "0123456789abcdef0123456789abcdef",
            iceServers: [
                IceServerDescription(urls: ["stun:stun.example.com"]),
                IceServerDescription(
                    urls: ["turn:turn.example.com:3478"],
                    username: "user",
                    credential: "secret"
                ),
            ]
        )

        let encoded = try PairingCodec.encode(payload)
        XCTAssertTrue(encoded.hasPrefix(PairingCodec.prefix))

        let decoded = try PairingCodec.decode(encoded)
        XCTAssertEqual(decoded, payload)

        let wrapped = encoded.enumerated().map { index, character in
            index > 0 && index % 48 == 0 ? "\n\(character)" : String(character)
        }.joined()
        XCTAssertEqual(try PairingCodec.decode(wrapped), payload)
    }

    func testPairingCodecRejectsBadInput() {
        XCTAssertThrowsError(try PairingCodec.decode("not-a-pairing-code"))
        XCTAssertThrowsError(try PairingCodec.decode("\(PairingCodec.prefix)!!!"))
    }

    func testControlMessageRoundTrip() throws {
        let messages: [ControlMessage] = [
            .hello(Hello(deviceID: UUID(), deviceName: "iPhone", deviceModel: "iPhone18,1", publicKey: key)),
            .pairingResponse(PairingResponse(macID: UUID(), clientID: UUID(), accepted: true, sessionID: UUID())),
            .requestDisplays,
            .displays([
                DisplayDescriptor(
                    displayID: 1,
                    name: "Built-in Display",
                    pixelWidth: 3024,
                    pixelHeight: 1964,
                    pointWidth: 1512,
                    pointHeight: 982,
                    refreshRate: 120,
                    isMain: true
                ),
            ]),
            .startStream(StreamRequest(displayID: 1)),
            .stopStream(UUID()),
            .input(.pointer(.down, PointerEvent(displayID: 1, point: NormalizedPoint(x: 0.2, y: 0.4)))),
            .input(.key(KeyEvent(keyCode: 12, isDown: true, modifiers: [.command]))),
            .input(.text("hello")),
            .input(.systemGesture(SystemGestureEvent(kind: .missionControl))),
            .clipboard(ClipboardPayload(kind: .text, text: "clipboard")),
            .wake(WakeRequest(macID: UUID(), macAddress: "AA:BB:CC:DD:EE:FF")),
            .wakeResult(WakeResult(success: true, method: .localMagicPacket)),
            .unlockChallenge(UnlockChallenge(nonce: Data([9, 9]), expiresAt: Date(timeIntervalSince1970: 5_000))),
            .unlockResult(UnlockResult(success: true)),
            .ping(Ping(sequence: 7, sentAtMicros: 123)),
            .pong(Pong(sequence: 7, sentAtMicros: 123, receivedAtMicros: 456)),
            .failure(RemoteFailure(code: "permission", message: "Screen Recording required", retryable: true)),
        ]

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        for message in messages {
            let data = try encoder.encode(message)
            let decoded = try decoder.decode(ControlMessage.self, from: data)
            XCTAssertEqual(decoded, message)
        }
    }

    func testKeyModifiersCodable() throws {
        let modifiers: KeyModifiers = [.command, .shift]
        let data = try JSONEncoder().encode(modifiers)
        let decoded = try JSONDecoder().decode(KeyModifiers.self, from: data)
        XCTAssertEqual(decoded, modifiers)
        XCTAssertTrue(decoded.contains(.command))
        XCTAssertFalse(decoded.contains(.option))
    }

    func testNormalizedPointClamps() {
        let point = NormalizedPoint(x: -0.5, y: 1.5).clamped
        XCTAssertEqual(point.x, 0)
        XCTAssertEqual(point.y, 1)
    }

    func testDisplayDescriptorScale() {
        let display = DisplayDescriptor(
            displayID: 1,
            name: "Test",
            pixelWidth: 3024,
            pixelHeight: 1964,
            pointWidth: 1512,
            pointHeight: 982,
            refreshRate: 120,
            isMain: true
        )
        XCTAssertEqual(display.scale, 2, accuracy: 0.0001)
    }

    func testFingerprintIsStable() {
        let a = DevicePublicKey(algorithm: .p256, x963Representation: Data([1, 2, 3]))
        let b = DevicePublicKey(algorithm: .p256, x963Representation: Data([1, 2, 3]))
        XCTAssertEqual(a.fingerprint, b.fingerprint)
        XCTAssertEqual(a.fingerprint.count, 16)
    }
}
