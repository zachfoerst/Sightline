# Security Model

## 1. Assets

Mac display/input/clipboard/audio, pairing trust, remote-unlock credential or approval, session frames, relay/wake tokens.

## 2. Threat model

| Adversary | Mitigation |
| --- | --- |
| Passive network attacker | Signed X25519 handshake; AES-256-GCM on all control/video/audio frames |
| Malicious relay/TURN/signaling | Relay and TURN see only ciphertext; app-layer mutual signatures prevent impersonation even if signaling is altered |
| Unpaired LAN attacker | Mutual P-256 signatures before session keys; helpers reject unknown clients |
| Pairing MITM | QR out-of-band Mac key; 6-digit confirmation + Allow modal on Mac; 10-minute single-use payload |
| Stolen locked iPhone | Face ID app gate; unlock credential requires `.biometryCurrentSet`; Keychain device-bound |
| Malicious local process / helper XPC abuse | Release helper sets `NSXPCConnection` code-signing requirement (`identifier "ai.sightline.mac" and anchor apple generic`); DEBUG bypass only for development. **Open:** add team-ID pinning and audit log |
| Replay | Fresh nonces per handshake; per-session HKDF key; unlock nonce single-use with 300 s TTL; passwordless approval file deleted on use |
| Brute force | Pairing single-use/expiry/Allow prompt; unlock rotates nonce on failure. **Open:** explicit rate limiting/backoff |
| Malicious paired client | Per-client `isTrustedForUnlock`; revoke disconnects session |
| Supply chain | Minimal deps; WebRTC 157 pinned from `stasel/WebRTC`; Go relay only gorilla/websocket |

## 3. Cryptography (implemented)

- **Identity:** P-256 Secure Enclave (`DeviceSigningKey`), software fallback in Keychain for simulator/unsigned builds. Fingerprint = first 8 bytes SHA-256(X9.63).
- **Pairing:** QR URL-safe base64 JSON; client signs `payloadNonce || clientID || clientPublicKey`; confirmation code = first 6 digits of SHA-256 of same; single-use payload consumed after Allow.
- **Session handshake:** fresh X25519 ephemeral keys; mutual P-256 signatures over nonces and ephemeral keys; session key = HKDF-SHA256(ECDH secret, salt `clientNonce || macNonce`, info `sightline-session-v1 || macID || clientID`).
- **Frames:** AES-256-GCM (`SessionCipher`, random 12-byte nonce per frame) for control, video, audio; wraps TCP, WebSocket and WebRTC data-channel transports. TURN sees ciphertext.
- **Unlock:** signature over `"sightline-unlock-v1" || nonce || clientID`; nonce 300 s single-use; fresh challenge on failure.
- **Passwordless approval:** root-owned `/var/run/ai.sightline` (0700), `unlock-approval` (0600), XML plist `{approved: true, expiresAt: now+ttl}`; plugin checks ownership/mode/expiry and unlinks before Allow.
- **Key storage:** data-protection Keychain with dev fallback; unlock credential uses `.biometryCurrentSet` + `WhenUnlockedThisDeviceOnly`; pairing lists `AfterFirstUnlockThisDeviceOnly`.

## 4. Authorization and helper hardening

- Helper XPC surface: `helperVersion`, `wake`, `unlock` (stub), `enterCredential`, `approveUnlock`, `lock`. No generic command execution.
- Release helper enforces code-signing requirement on incoming connections. Debug builds skip it for local development.
- Client unlock requires `isTrustedForUnlock`; touch ID/Face ID required on phone.
- Open: audit log, numeric rate limits/cooldown for unlock, revoke-all.

## 5. Platform permissions

macOS: Screen Recording, Accessibility (app + helper for loginwindow), Local Network/Bonjour, LaunchDaemon via SMAppService (signed app in `/Applications` recommended). App Sandbox disabled in scaffold.

iOS: Local Network/Bonjour, Camera (QR), Face ID, Playback audio (`audio` background mode declared; background session handling partially implemented).

## 6. Network hardening

- WebRTC: STUN by default; TURN credentials supplied via Mac Settings → ICE and carried in pairing payloads (sensitive — use ephemeral credentials in production). Data channel is DTLS-protected by WebRTC plus app-layer AES-GCM.
- Relay: plain WS/HTTP in dev; deploy behind TLS. Room IDs are Mac UUIDs; app-layer handshake prevents impersonation; **open:** room auth tokens and rate limiting.
- Wake endpoints: high-entropy token from Mac, 16+ chars required; **open:** expiry/revocation and rate limiting.
- Frame caps: 1 MiB control, 16 MiB video/audio; WebRTC fragmentation 16 KiB chunks; relay read limit 32 MiB.

## 7. Privacy

No telemetry implemented. Relay sees encrypted frames + room/timing only. Crash reporting must scrub pairing payloads/credentials. Add privacy manifest and opt-in diagnostics before beta.

## 8. Open security work

- [ ] Pin helper code-signing requirement to a specific team ID (currently identifier + Apple anchor).
- [ ] Unlock attempt rate limiting, cooldown, local audit log.
- [ ] Relay TLS guide/defaults, room authentication, rate limits; short-lived TURN credentials.
- [ ] Security review of passwordless plugin + VM loginwindow testing.
- [ ] Tamper/replay tests for encrypted frames and auth messages; decoder fuzzing.
- [ ] Verify Secure Enclave on signed devices; surface hardware-backed status.
- [ ] App Sandbox/distribution decision, notarization, key rotation/revoke-all.
