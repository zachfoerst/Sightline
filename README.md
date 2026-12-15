# Sightline

**Sightline** (working codename) is a Mac remote-control system that feels native on iPhone, iPad, and a foldable iPhone ("the duo"). It captures with ScreenCaptureKit, encodes with hardware HEVC, streams with video + audio over an encrypted session, and connects over LAN/TCP, WebRTC P2P, TURN, or a WebSocket relay fallback — no VPN.

The project is **Swift 6** (strict concurrency) across the package and all app targets.

## What works now

- **Pairing:** Mac dashboard QR + pasteable code; iPhone camera scan or paste; 6-digit confirmation + Allow/Deny modal on the Mac; multi-Mac and multi-client storage.
- **Crypto:** Secure Enclave/software P-256 device identities; X25519 ephemeral ECDH + signed challenge/response; HKDF-SHA256 session key; AES-256-GCM on every control, video, and audio frame.
- **Media:** ScreenCaptureKit capture (display + system audio) → hardware VideoToolbox HEVC encode (video) / PCM16 conversion (audio) → wire frames.
- **Rendering:** Metal renderer (`MetalVideoController`, `MTKView` at 120 fps, BT.709 YUV→RGB, `CADisableMinimumFrameDurationOnPhone`) with `AVSampleBufferDisplayLayer` fallback. Hardware decode via `HEVCDecoder`.
- **Audio:** System audio captured, converted to 48 kHz stereo PCM16, streamed, and played with `AVAudioEngine`/`AVAudioPlayerNode`.
- **Adaptive bitrate:** Client measures RTT + FPS and sends `StreamFeedback` (AIMD); host updates `VTCompressionSession` bitrate/frame-rate live.
- **Transport:**
  - LAN: Bonjour + TCP on port 47821.
  - Remote: **WebRTC data channel** negotiated over the relay signaling room (STUN, optional TURN; host/srflx/relay ICE candidates), with app-layer AES-GCM frames. Fragmentation/reassembly handles frames up to 16 MiB over SCTP.
  - Fallback: encrypted WebSocket relay room (`macID-fallback`) if WebRTC fails or times out.
- **Input:** absolute direct touch, drag, long-press right click, two-finger scroll, pinch, three-finger Mission Control/App Exposé/Spaces, modifier bar, text injection; `CGEvent` on the host.
- **Wake:** iPhone Wake-on-LAN + relay/Sentry remote wake + reconnect polling.
- **Unlock:**
  - v1: lock detection, signed nonce, Face ID-gated Keychain credential (`.biometryCurrentSet`), embedded helper types credential into loginwindow, fresh challenge on failure.
  - Passwordless path: helper writes a root-only 600 approval token; `SightlineAuthPlugin` verifies/consumes it and returns Allow. Challenge includes `requiresCredential: false` so the iPhone only needs Face ID + signature. **Loginwindow mechanism-list wiring is experimental and must be validated per macOS version** (see `Helper/SightlineAuthPlugin/README.md`).
- **Helper hardening:** release helper enforces `NSXPCConnection` code-signing requirement (`identifier "ai.sightline.mac" and anchor apple generic`); XPC methods are limited to wake, credential entry, approval token, lock.
- **iPad:** multiple windows (one per Mac session) via `WindowGroup(for: PairedMac.self)`, Stage Manager sizing, external display, ProMotion.
- **Diagnostics:** Mac dashboard runs checks for Screen Recording, Accessibility, listener, displays, helper install + XPC version, lock state, relay health, and wake configuration.

## Known limits

- **Real-device validation still required** for TCC flows, helper install/signing, loginwindow credential injection, and loginwindow plugin integration. This is not something the build environment can exercise.
- **Passwordless SecurityAgent plugin:** the mechanism + token verification are implemented; adding `SightlineAuthPlugin:unlock` to `system.login.console` and ensuring loginwindow skips its password UI is macOS-version-specific and remains experimental. v1 credential injection is the reliable default.
- **FileVault preboot unlock** is out of scope.
- **Audio is PCM16** (~1.5 Mbps) rather than Opus/AAC; codec compression is a future optimization.
- **No HDR/10-bit or hybrid lossless text tiles yet**; HEVC 4:2:0 at adaptive bitrate.
- **Relay auth/TLS:** relay is plain HTTP/WebSocket in dev; deploy behind TLS. Room IDs are the Mac UUID (app-layer handshake prevents impersonation, but room flood protection/rate limiting is pending).
- **Foldable posture APIs** are unknown; layout is size-driven and reflows on fold/unfold.
- **Background session reconnect / multi-window polish / trackpad mode / file transfer** remain.
- **Software key fallback:** Secure Enclave unavailable (simulator/unsigned builds) falls back to a Keychain-persisted software P-256 key so pairing still works in development.

## Repo layout

```
Sightline/
├── Apps/
│   ├── SightlineMac/          host app (QR pairing, capture/encode, audio, input, relay/WebRTC, diagnostics)
│   └── SightlineIOS/          client (pairing, session, Metal renderer, audio, touch, unlock, wake)
├── Packages/SightlineKit/
│   ├── SightlineProtocol      wire types, WebRTCSignal, WireFrame codec, pairing, LAN info
│   ├── SightlineTransport     TCP/WebSocket/WebRTC data channels, encryption, handshake, WoL
│   ├── SightlineSecurity      Secure Enclave/software keys, X25519, AES-GCM, Keychain/biometrics
│   ├── SightlineDiscovery     Bonjour browse/advertise
│   ├── SightlineCapture       ScreenCaptureKit, HEVC encoder, PCM16 audio converter (macOS)
│   ├── SightlineInput         CGEvent injection + display geometry (macOS)
│   ├── SightlineRender        HEVC decoder, Metal 120 Hz renderer, AVSampleBuffer fallback, audio playback
│   └── SightlineUI            theme, components, adaptive layout, native touch surface
├── Helper/
│   ├── SightlineHelper        root LaunchDaemon (wake, credential injection, unlock approval)
│   └── SightlineAuthPlugin    SecurityAgent plugin (approval-token verification)
├── Relay/                     Go relay/signaling + wake endpoints; coturn compose (STUN/TURN)
├── Sentry/                    LAN wake agent (Go)
└── docs/                      ARCHITECTURE, ROADMAP, UNLOCK, WAKE, SECURITY
```

## Build and run

Requirements: Xcode 16+ (targets macOS 15 / iOS 18), `xcodegen`, Go 1.22+. The Swift package pulls WebRTC 157 from `stasel/WebRTC` (binary XCFramework).

```bash
./scripts/bootstrap.sh
open Sightline.xcodeproj
```

Set your Development Team in Xcode for `SightlineMac`, `SightlineIOS`, and `SightlineHelper`.

### 1. Mac host

Run `SightlineMac`. It starts TCP :47821 + Bonjour and generates a pairing QR in the dashboard. Grant **Screen Recording** and **Accessibility** in System Settings. Optionally configure:
- **Remote Relay** URL (e.g. `https://relay.example.com`),
- **ICE / WebRTC**: STUN URL (default Google STUN), optional TURN URL + username + credential,
- **Wake token** (shown for the Sentry).

### 2. iPhone / iPad

Run `SightlineIOS` on a device (simulator works for UI with software keys; no real Face ID). Face ID → **Pair a Mac** → scan QR → **Allow** on the Mac. Tap a Mac on iPhone (or open a new window on iPad) to connect. On iPad, each Mac session can live in its own window.

### 3. Remote (WebRTC/TURN + fallback)

```bash
cd Relay/signaling && go run .
# or: docker compose -f Relay/docker-compose.yml up --build
```

Expose the signaling/relay behind TLS (`https://your-relay`). For TURN, run the `coturn` service with credentials matching the Mac's ICE settings and use a `turn:` URL (e.g. `turn:relay.example.com:3478`). Client connection order: Bonjour/direct TCP → WebRTC data channel via signaling (STUN/TURN) → WebSocket relay fallback.

### 4. Remote wake (Sentry)

```bash
cd Sentry
SENTRY_RELAY_URL=https://your-relay SENTRY_TOKEN=<Mac Settings wake token> go run .
```

Enable "Wake for network access" on the Mac. Local wake sends magic packets directly from the iPhone.

### 5. Unlock

1. Build signed; place `Sightline.app` in `/Applications`.
2. Mac Settings → Privileged Helper → Install / Register, approve it in System Settings.
3. Grant **Accessibility** to the embedded helper (`Sightline.app/Contents/Library/HelperTools/ai.sightline.helper`).
4. v1: lock the Mac → in the iPhone session tap Unlock → Face ID → enter the Mac password once (stored behind Face ID); helper types it.
5. Experimental passwordless: build/install `SightlineAuthPlugin.bundle` and register `SightlineAuthPlugin:unlock` for loginwindow (see plugin README); enable the Mac setting. The iPhone only does Face ID + signature.

## Tests

```bash
swift test --package-path Packages/SightlineKit
```

25 tests cover: protocol/frame round-trips, pairing codec/confirmation, auth handshake + session key agreement, encrypted TCP round-trip, full pairing→auth→encrypted session over TCP, wake/relay URLs, hardware HEVC encode/decode, live bitrate updates, audio PCM16 conversion, real WebRTC loopback data channel with fragmentation, unlock signatures, and key derivation.

## Docs

- `docs/ARCHITECTURE.md`
- `docs/TESTING.md`
- `docs/ROADMAP.md`
- `docs/UNLOCK.md`
- `docs/WAKE.md`
- `docs/SECURITY.md`
