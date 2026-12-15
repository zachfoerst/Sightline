# Roadmap

## Status

Implemented and verified by build/tests:

- **Swift 6** across package + apps (`SWIFT_VERSION 6.0`, strict concurrency complete).
- **Pairing/auth/encryption:** DOM QR, camera/paste pairing, Allow modal, mutual auth, AES-256-GCM sessions.
- **Media:** HEVC video + PCM16 audio capture/encode/stream/decode/playback; Metal 120 Hz renderer with AVSampleBuffer fallback; adaptive bitrate feedback.
- **Transport:** LAN TCP/Bonjour; remote WebRTC data channel (STUN/TURN, relay signaling) with WebSocket relay fallback; fragmentation/backpressure; real WebRTC loopback test passing.
- **Input:** direct touch + gestures + text + modifier bar.
- **Wake:** local WoL + relay/Sentry + reconnect polling.
- **Unlock:** v1 helper credential injection; passwordless approval-token flow + SecurityAgent plugin verification (loginwindow mechanism wiring experimental).
- **Helper hardening:** release XPC code-signing requirement; embedded helper + launchd plist via SMAppService.
- **iPad:** multi-window sessions, Stage Manager sizing, ProMotion.
- **Diagnostics:** permissions, listener, displays, helper XPC, lock state, relay health, wake.
- **Tests:** 25 passing (protocol, crypto, TCP, full session, HEVC encode/decode, live bitrate, audio PCM16, WebRTC loopback).
- **End-to-end verification:** pairing → reconnect → display list → synthetic video/audio stream → adaptive feedback → Metal render verified on the iPhone Duo simulator; pairing + live session verified on a physical iPhone. Fixes found by the harness: whitespace-wrapped pairing codes, legacy/data-protection Keychain load mismatch, Secure Enclave/software key persistence, simulator keychain fallback, hidden pairing approval dialog, dashboard launch behavior, explicit permission error surface on the client.

Remaining:

1. **Real-device validation** (this cannot be done from a headless build environment):
   - TCC grants/revocation, ScreenCaptureKit system audio, Accessibility injection.
   - Signed helper install via SMAppService, helper Accessibility grant, loginwindow credential injection across macOS versions.
   - Passwordless plugin registration in `system.login.console` and loginwindow behavior per macOS version.
   - TURN/relay deployment and WebRTC over cellular/CGNAT; Sentry wake from cellular.
   - Metal render/ProMotion/fold behavior on real iPhone/iPad/foldable.
2. **Audio compression:** move PCM16 (~1.5 Mbps) to Opus/AAC with jitter buffering.
3. **Video quality:** HDR/10-bit, hybrid lossless tiles for static text, adaptive resolution downshift, frame dropping under backpressure.
4. **Relay hardening:** TLS deployment defaults, room authentication/rate limiting, short-lived TURN credentials.
5. **iPad/foldable polish:** Stage Manager shortcuts, external display presenter, fold posture APIs, drag/drop, PiP, background reconnect.
6. **Product features:** trackpad mode, reverse clipboard/file transfer, privacy screen, multi-display follow-cursor, local cursor echo.
7. **Packaging:** notarization, helper signing checks, App Store review prep, update channel, privacy manifest, soak/security audit.

## Risks

| Risk | Mitigation |
| --- | --- |
| loginwindow blocks helper typing or plugin mechanism ordering | Test on VM snapshots; keep v1 + BLE HID fallback option; passwordless experimental |
| WebRTC binary size/build time | WebRTC 157 XCFramework; abstracted behind MessageChannel; fallback relay path |
| TURN deployment friction | Compose + docs; static credential sample; future ephemeral TURN credentials |
| Real-device performance unknown | Instrumentation already in place (RTT/FPS/bitrate), Metal renderer ready to tune |
| FileVault preboot | Out of scope; detect and message in future |
