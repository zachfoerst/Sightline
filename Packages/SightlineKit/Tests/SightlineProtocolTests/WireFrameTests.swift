import XCTest
@testable import SightlineProtocol

final class WireFrameTests: XCTestCase {
    private let key = DevicePublicKey(
        algorithm: .p256,
        x963Representation: Data(repeating: 0x04, count: 65)
    )

    func testControlFrameRoundTrip() throws {
        let message = ControlMessage.hello(
            Hello(
                deviceID: UUID(),
                deviceName: "iPhone",
                deviceModel: "iPhone18,1",
                publicKey: key,
                ephemeralPublicKey: Data(repeating: 9, count: 32)
            )
        )
        let encoded = try WireFrameCodec.encode(.control(message))
        let decoded = try WireFrameCodec.decode(encoded)
        guard case .control(let decodedMessage) = decoded else {
            return XCTFail("Expected control frame")
        }
        XCTAssertEqual(decodedMessage, message)
    }

    func testVideoFrameRoundTrip() throws {
        let frame = EncodedVideoFrame(
            displayID: 1,
            presentationTime: 123.456,
            isKeyframe: true,
            codec: .hevc,
            parameterSets: [Data([1, 2, 3]), Data([4, 5])],
            payload: Data(repeating: 0xAB, count: 4096),
            pixelWidth: 3024,
            pixelHeight: 1964
        )
        let encoded = try WireFrameCodec.encode(.video(frame))
        let decoded = try WireFrameCodec.decode(encoded)
        guard case .video(let decodedFrame) = decoded else {
            return XCTFail("Expected video frame")
        }
        XCTAssertEqual(decodedFrame, frame)
    }

    func testAudioFrameRoundTrip() throws {
        let frame = CapturedAudioFrame(
            displayID: 2,
            presentationTime: 5.5,
            sampleRate: 48_000,
            channelCount: 2,
            payload: Data([9, 8, 7, 6])
        )
        let encoded = try WireFrameCodec.encode(.audio(frame))
        let decoded = try WireFrameCodec.decode(encoded)
        guard case .audio(let decodedFrame) = decoded else {
            return XCTFail("Expected audio frame")
        }
        XCTAssertEqual(decodedFrame, frame)
    }

    func testInvalidFrameRejected() {
        XCTAssertThrowsError(try WireFrameCodec.decode(Data()))
        XCTAssertThrowsError(try WireFrameCodec.decode(Data([99, 1, 2, 3])))
        XCTAssertThrowsError(try WireFrameCodec.decode(Data([WireFrameKind.video.rawValue, 0, 0])))
    }

    func testAuthMessagesRoundTrip() throws {
        let request = AuthRequest(
            clientID: UUID(),
            clientName: "iPhone",
            clientModel: "iPhone18,1",
            clientPublicKey: key,
            clientNonce: Data(repeating: 1, count: 32),
            clientEphemeralPublicKey: Data(repeating: 2, count: 32),
            signature: DeviceSignature(algorithm: .p256, rawRepresentation: Data([3, 4, 5]))
        )
        let challenge = AuthChallenge(
            macID: UUID(),
            macNonce: Data(repeating: 6, count: 32),
            macEphemeralPublicKey: Data(repeating: 7, count: 32),
            signature: DeviceSignature(algorithm: .p256, rawRepresentation: Data([8, 9]))
        )
        let response = AuthResponse(
            clientID: UUID(),
            signature: DeviceSignature(algorithm: .p256, rawRepresentation: Data([10, 11]))
        )

        let messages: [ControlMessage] = [
            .authRequest(request),
            .authChallenge(challenge),
            .authResponse(response),
            .lockState(LockState(locked: true)),
            .streamFeedback(
                StreamFeedback(
                    displayID: 1,
                    targetBitrate: 18_000_000,
                    targetFrameRate: 60,
                    roundTripMilliseconds: 42,
                    receivedFramesPerSecond: 59.5
                )
            ),
        ]

        for message in messages {
            let data = try JSONEncoder().encode(message)
            let decoded = try JSONDecoder().decode(ControlMessage.self, from: data)
            XCTAssertEqual(decoded, message)
        }
    }

    func testWebRTCSignalRoundTrip() throws {
        let signal = WebRTCSignal(
            kind: .candidate,
            sessionID: UUID(),
            candidate: "candidate:1 1 udp 2122260223 192.168.1.2 54321 typ host",
            sdpMid: "0",
            sdpMLineIndex: 0
        )
        let data = try WebRTCSignal.encode(signal)
        XCTAssertEqual(try WebRTCSignal.decode(data), signal)
    }

    func testPairingConfirmationIsDeterministic() {
        let clientID = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
        let nonce = Data(repeating: 4, count: 32)
        let first = PairingConfirmation.code(payloadNonce: nonce, clientID: clientID, clientPublicKey: key)
        let second = PairingConfirmation.code(payloadNonce: nonce, clientID: clientID, clientPublicKey: key)
        XCTAssertEqual(first, second)
        XCTAssertEqual(first.count, 6)
        XCTAssertNotNil(Int(first))
    }
}
