import XCTest
@testable import SightlineProtocol
@testable import SightlineSecurity
@testable import SightlineTransport

final class TransportTests: XCTestCase {
    func testHandshakeAndSessionKeyAgreement() throws {
        let macKey = DeviceSigningKey.software()
        let clientKey = DeviceSigningKey.software()
        let macID = UUID()
        let clientID = UUID()

        let clientEphemeral = EphemeralKeyAgreement()
        let macEphemeral = EphemeralKeyAgreement()
        let clientNonce = HandshakeCrypto.randomNonce()
        let macNonce = HandshakeCrypto.randomNonce()

        let request = try HandshakeCrypto.makeAuthRequest(
            macID: macID,
            clientID: clientID,
            clientName: "iPhone",
            clientModel: "iPhone18,1",
            deviceKey: clientKey,
            clientNonce: clientNonce,
            ephemeral: clientEphemeral
        )
        XCTAssertTrue(
            HandshakeCrypto.verifyAuthRequest(
                request,
                macID: macID,
                expectedPublicKey: clientKey.publicKey
            )
        )
        XCTAssertFalse(
            HandshakeCrypto.verifyAuthRequest(
                request,
                macID: UUID(),
                expectedPublicKey: clientKey.publicKey
            )
        )

        let challenge = try HandshakeCrypto.makeAuthChallenge(
            macID: macID,
            clientNonce: request.clientNonce,
            clientEphemeralPublicKey: request.clientEphemeralPublicKey,
            clientID: clientID,
            macNonce: macNonce,
            macEphemeral: macEphemeral,
            deviceKey: macKey
        )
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

        let response = try HandshakeCrypto.makeAuthResponse(
            clientID: clientID,
            macNonce: challenge.macNonce,
            macEphemeralPublicKey: challenge.macEphemeralPublicKey,
            deviceKey: clientKey
        )
        XCTAssertTrue(
            HandshakeCrypto.verifyAuthResponse(
                response,
                clientID: clientID,
                macNonce: macNonce,
                macEphemeralPublicKey: macEphemeral.publicKeyData,
                expectedPublicKey: clientKey.publicKey
            )
        )

        let clientKeyData = try HandshakeCrypto.deriveSessionKey(
            ephemeral: clientEphemeral,
            peerEphemeralPublicKeyData: challenge.macEphemeralPublicKey,
            clientNonce: clientNonce,
            macNonce: macNonce,
            macID: macID,
            clientID: clientID
        )
        let macKeyData = try HandshakeCrypto.deriveSessionKey(
            ephemeral: macEphemeral,
            peerEphemeralPublicKeyData: request.clientEphemeralPublicKey,
            clientNonce: request.clientNonce,
            macNonce: macNonce,
            macID: macID,
            clientID: clientID
        )
        XCTAssertEqual(clientKeyData, macKeyData)

        let clientCipher = SessionCipher(keyData: clientKeyData)
        let macCipher = SessionCipher(keyData: macKeyData)
        let sealed = try clientCipher.seal(Data("secret".utf8))
        XCTAssertEqual(try macCipher.open(sealed), Data("secret".utf8))
    }

    func testUnlockSignatureVerification() throws {
        let key = DeviceSigningKey.software()
        let nonce = HandshakeCrypto.randomNonce()
        let clientID = UUID()
        let signature = try HandshakeCrypto.makeUnlockSignature(
            nonce: nonce,
            clientID: clientID,
            deviceKey: key
        )
        XCTAssertTrue(
            HandshakeCrypto.verifyUnlockSignature(
                signature,
                nonce: nonce,
                clientID: clientID,
                publicKey: key.publicKey
            )
        )
        XCTAssertFalse(
            HandshakeCrypto.verifyUnlockSignature(
                signature,
                nonce: HandshakeCrypto.randomNonce(),
                clientID: clientID,
                publicKey: key.publicKey
            )
        )
    }

    func testEncryptedTCPChannelRoundTrip() async throws {
        let port = UInt16.random(in: 49000...59000)
        let listener = TCPListener(port: port)
        try await listener.start(serviceName: nil)
        defer { listener.stop() }

        let serverTask = Task { () throws -> NWTCPMessageChannel in
            var iterator = listener.connections.makeAsyncIterator()
            guard let channel = await iterator.next() else {
                throw ChannelError.closed
            }
            return channel
        }

        let clientRaw = try await NWTCPMessageChannel.connect(host: "127.0.0.1", port: port)
        let serverRaw = try await serverTask.value

        let keyData = Data(repeating: 0x2A, count: 32)
        let client = EncryptedMessageChannel(inner: clientRaw, cipher: SessionCipher(keyData: keyData))
        let server = EncryptedMessageChannel(inner: serverRaw, cipher: SessionCipher(keyData: keyData))

        let payload = Data(repeating: 0x7F, count: 200_000)
        try await client.send(payload)
        let received = try await server.receive()
        XCTAssertEqual(received, payload)

        try await server.send(Data("pong".utf8))
        let reply = try await client.receive()
        XCTAssertEqual(reply, Data("pong".utf8))

        await client.close()
        await server.close()
    }

    func testRelaySignalURL() {
        let base = URL(string: "https://relay.example.com")!
        let url = RelayEndpoint.signalURL(base: base, room: "room-1234567890", role: "client")
        XCTAssertEqual(url?.scheme, "wss")
        XCTAssertEqual(url?.path, "/v1/signal")
        XCTAssertTrue(url?.query?.contains("room=room-1234567890") ?? false)
    }

    func testWakeOnLANRejectsBadAddress() {
        XCTAssertThrowsError(try WakeOnLAN.send(macAddress: "not-a-mac"))
    }
}
