import XCTest
@testable import SightlineProtocol
@testable import SightlineSecurity
@testable import SightlineTransport

private enum TestFailure: Error {
    case unexpectedFrame
}

final class EndToEndHandshakeTests: XCTestCase {
    func testFullPairingAuthAndEncryptedSessionOverTCP() async throws {
        let port = UInt16.random(in: 50000...60000)
        let listener = TCPListener(port: port)
        try await listener.start(serviceName: nil)
        defer { listener.stop() }

        let macKey = DeviceSigningKey.software()
        let clientKey = DeviceSigningKey.software()
        let macID = UUID()
        let clientID = UUID()
        let payload = PairingPayload(
            macID: macID,
            macName: "Test Mac",
            macModel: "Mac15,9",
            publicKey: macKey.publicKey,
            addresses: ["127.0.0.1"],
            port: port,
            nonce: HandshakeCrypto.randomNonce(),
            expiresAt: Date().addingTimeInterval(600)
        )
        let expectedCode = PairingConfirmation.code(
            payloadNonce: payload.nonce,
            clientID: clientID,
            clientPublicKey: clientKey.publicKey
        )

        let serverTask = Task {
            var iterator = listener.connections.makeAsyncIterator()
            guard let channel = await iterator.next() else {
                throw ChannelError.closed
            }

            let helloFrame = try WireFrameCodec.decode(try await channel.receive())
            guard case .control(.hello(let hello)) = helloFrame else {
                throw TestFailure.unexpectedFrame
            }
            XCTAssertEqual(hello.deviceID, clientID)

            let serverHello = Hello(
                deviceID: macID,
                deviceName: "Test Mac",
                deviceModel: "Mac15,9",
                publicKey: macKey.publicKey
            )
            try await channel.send(try WireFrameCodec.encode(.control(.hello(serverHello))))

            let pairingFrame = try WireFrameCodec.decode(try await channel.receive())
            guard case .control(.pairingRequest(let pairingRequest)) = pairingFrame else {
                throw TestFailure.unexpectedFrame
            }
            XCTAssertEqual(pairingRequest.confirmationCode, expectedCode)
            let signedData = PairingConfirmation.payloadData(
                payloadNonce: payload.nonce,
                clientID: clientID,
                clientPublicKey: clientKey.publicKey
            )
            XCTAssertTrue(
                DeviceSigningKey.verify(
                    pairingRequest.signature,
                    for: signedData,
                    publicKey: clientKey.publicKey
                )
            )
            try await channel.send(
                try WireFrameCodec.encode(
                    .control(
                        .pairingResponse(
                            PairingResponse(macID: macID, clientID: clientID, accepted: true)
                        )
                    )
                )
            )

            let authFrame = try WireFrameCodec.decode(try await channel.receive())
            guard case .control(.authRequest(let authRequest)) = authFrame else {
                throw TestFailure.unexpectedFrame
            }
            XCTAssertTrue(
                HandshakeCrypto.verifyAuthRequest(
                    authRequest,
                    macID: macID,
                    expectedPublicKey: clientKey.publicKey
                )
            )

            let macEphemeral = EphemeralKeyAgreement()
            let macNonce = HandshakeCrypto.randomNonce()
            let challenge = try HandshakeCrypto.makeAuthChallenge(
                macID: macID,
                clientNonce: authRequest.clientNonce,
                clientEphemeralPublicKey: authRequest.clientEphemeralPublicKey,
                clientID: clientID,
                macNonce: macNonce,
                macEphemeral: macEphemeral,
                deviceKey: macKey
            )
            try await channel.send(try WireFrameCodec.encode(.control(.authChallenge(challenge))))

            let responseFrame = try WireFrameCodec.decode(try await channel.receive())
            guard case .control(.authResponse(let authResponse)) = responseFrame else {
                throw TestFailure.unexpectedFrame
            }
            XCTAssertTrue(
                HandshakeCrypto.verifyAuthResponse(
                    authResponse,
                    clientID: clientID,
                    macNonce: macNonce,
                    macEphemeralPublicKey: macEphemeral.publicKeyData,
                    expectedPublicKey: clientKey.publicKey
                )
            )

            let sessionKey = try HandshakeCrypto.deriveSessionKey(
                ephemeral: macEphemeral,
                peerEphemeralPublicKeyData: authRequest.clientEphemeralPublicKey,
                clientNonce: authRequest.clientNonce,
                macNonce: macNonce,
                macID: macID,
                clientID: clientID
            )
            let encrypted = EncryptedMessageChannel(
                inner: channel,
                cipher: SessionCipher(keyData: sessionKey)
            )

            let display = DisplayDescriptor(
                displayID: 1,
                name: "Built-in Display",
                pixelWidth: 3024,
                pixelHeight: 1964,
                pointWidth: 1512,
                pointHeight: 982,
                refreshRate: 120,
                isMain: true
            )
            try await encrypted.send(try WireFrameCodec.encode(.control(.displays([display]))))

            let inputFrame = try WireFrameCodec.decode(try await encrypted.receive())
            guard case .control(.input(let inputEvent)) = inputFrame else {
                throw TestFailure.unexpectedFrame
            }
            XCTAssertEqual(inputEvent, .text("hello"))

            let videoFrame = EncodedVideoFrame(
                displayID: 1,
                presentationTime: 1.5,
                isKeyframe: true,
                codec: .hevc,
                parameterSets: [Data([1, 2, 3])],
                payload: Data(repeating: 7, count: 2048),
                pixelWidth: 3024,
                pixelHeight: 1964
            )
            try await encrypted.send(try WireFrameCodec.encode(.video(videoFrame)))
            await encrypted.close()
        }

        let clientRaw = try await NWTCPMessageChannel.connect(host: "127.0.0.1", port: port)
        let clientEphemeral = EphemeralKeyAgreement()
        let clientNonce = HandshakeCrypto.randomNonce()

        let clientHello = Hello(
            deviceID: clientID,
            deviceName: "iPhone",
            deviceModel: "iPhone18,1",
            publicKey: clientKey.publicKey,
            ephemeralPublicKey: clientEphemeral.publicKeyData
        )
        try await clientRaw.send(try WireFrameCodec.encode(.control(.hello(clientHello))))

        let serverHelloFrame = try WireFrameCodec.decode(try await clientRaw.receive())
        guard case .control(.hello(let serverHello)) = serverHelloFrame else {
            throw TestFailure.unexpectedFrame
        }
        XCTAssertEqual(serverHello.publicKey, macKey.publicKey)

        let pairingRequest = PairingRequest(
            payload: payload,
            clientID: clientID,
            clientName: "iPhone",
            clientModel: "iPhone18,1",
            clientPublicKey: clientKey.publicKey,
            confirmationCode: expectedCode,
            signature: try clientKey.sign(
                PairingConfirmation.payloadData(
                    payloadNonce: payload.nonce,
                    clientID: clientID,
                    clientPublicKey: clientKey.publicKey
                )
            )
        )
        try await clientRaw.send(try WireFrameCodec.encode(.control(.pairingRequest(pairingRequest))))

        let pairingResponseFrame = try WireFrameCodec.decode(try await clientRaw.receive())
        guard case .control(.pairingResponse(let pairingResponse)) = pairingResponseFrame else {
            throw TestFailure.unexpectedFrame
        }
        XCTAssertTrue(pairingResponse.accepted)

        let authRequest = try HandshakeCrypto.makeAuthRequest(
            macID: macID,
            clientID: clientID,
            clientName: "iPhone",
            clientModel: "iPhone18,1",
            deviceKey: clientKey,
            clientNonce: clientNonce,
            ephemeral: clientEphemeral
        )
        try await clientRaw.send(try WireFrameCodec.encode(.control(.authRequest(authRequest))))

        let challengeFrame = try WireFrameCodec.decode(try await clientRaw.receive())
        guard case .control(.authChallenge(let challenge)) = challengeFrame else {
            throw TestFailure.unexpectedFrame
        }
        XCTAssertTrue(
            HandshakeCrypto.verifyAuthChallenge(
                challenge,
                clientNonce: clientNonce,
                clientEphemeralPublicKey: clientEphemeral.publicKeyData,
                clientID: clientID,
                expectedMacID: macID,
                expectedMacPublicKey: macKey.publicKey
            )
        )

        let authResponse = try HandshakeCrypto.makeAuthResponse(
            clientID: clientID,
            macNonce: challenge.macNonce,
            macEphemeralPublicKey: challenge.macEphemeralPublicKey,
            deviceKey: clientKey
        )
        try await clientRaw.send(try WireFrameCodec.encode(.control(.authResponse(authResponse))))

        let sessionKey = try HandshakeCrypto.deriveSessionKey(
            ephemeral: clientEphemeral,
            peerEphemeralPublicKeyData: challenge.macEphemeralPublicKey,
            clientNonce: clientNonce,
            macNonce: challenge.macNonce,
            macID: macID,
            clientID: clientID
        )
        let encrypted = EncryptedMessageChannel(
            inner: clientRaw,
            cipher: SessionCipher(keyData: sessionKey)
        )

        let displaysFrame = try WireFrameCodec.decode(try await encrypted.receive())
        guard case .control(.displays(let displays)) = displaysFrame else {
            throw TestFailure.unexpectedFrame
        }
        XCTAssertEqual(displays.count, 1)

        try await encrypted.send(try WireFrameCodec.encode(.control(.input(.text("hello")))))

        let videoFrame = try WireFrameCodec.decode(try await encrypted.receive())
        guard case .video(let video) = videoFrame else {
            throw TestFailure.unexpectedFrame
        }
        XCTAssertEqual(video.payload.count, 2048)
        XCTAssertEqual(video.pixelWidth, 3024)

        await encrypted.close()
        try await serverTask.value
    }
}
