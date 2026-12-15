# Sightline Architecture

Working codename: **Sightline**. Swift 6 strict-concurrency codebase across the shared package and both apps.

## 1. Product thesis

1. **Video system, not framebuffer:** ScreenCaptureKit → hardware HEVC → encrypted framed transport → hardware decode → Metal/AVSampleBuffer render.
2. **Absolute touch:** taps land on the touched pixel; gestures map to real macOS gestures.
3. **Identity on the phone:** Face ID/Touch ID gates Secure Enclave keys; the Mac trusts them after QR + confirmation + physical Allow.

## 2. System overview

```
┌──────────────────── iPhone / iPad / foldable ────────────────────┐
│  SwiftUI app (multi-window on iPad; adaptive compact/split/      │
│  continuous layout for foldable)                                 │
│  Pairing + Mac list        Metal 120 Hz renderer / fallback      │
│  Keychain / Face ID        AVAudioEngine playback                │
│  Direct touch surface      Adaptive bitrate feedback             │
│  AES-256-GCM session       WireFrame codec                       │
└───────────────┬──────────────────────────┬───────────────────────┘
                │ LAN TCP :47821           │ WebRTC data channel
                │ Bonjour                  │ (STUN/TURN) + relay fallback
                │                          │ Signaling via relay WebSocket
┌───────────────┴──────────────────────────┴───────────────────────┐
│ macOS host                                                       │
│  Menu bar app + dashboard (QR, diagnostics, settings)            │
│  TCPListener + Bonjour  ·  Relay fallback WebSocket              │
│  WebRTCServer (offer/answer/ICE over signaling room)             │
│  Handshake: X25519 + signatures → AES-GCM session                │
│  ScreenCaptureKit → HEVCEncoder + AudioPCM16Encoder → Broadcast  │
│  InputInjector (CGEvent) · Lock monitor · Helper XPC             │
│  Embedded LaunchDaemon: wake, credential typing, approval token  │
└──────────────────────────────────────────────────────────────────┘
```

## 3. Components

### macOS host (`Apps/SightlineMac`)

- `HostModel`: networking lifecycle, pairing, handshake, session handling, capture/encode/audio orchestration, adaptive bitrate application, lock monitor, relay/ICE config, diagnostics.
- `BroadcastHub`: thread-safe fan-out of encoded video/audio frames to authenticated clients.
- `HelperClient`: XPC to embedded root daemon (credential, approval token, version).
- `QRCodeImage`, `HostDashboardView`, `HostSettingsView`.

Libraries: `SightlineCapture` (ScreenCaptureKit + HEVC + audio conversion), `SightlineInput` (CGEvent + geometry), `SightlineDiscovery` (Bonjour).

### iOS/iPadOS client (`Apps/SightlineIOS`)

- `ClientModel`: pairing, channel selection (TCP → WebRTC → relay fallback), handshake, encrypted session, feedback loop, video/audio enqueue, wake, unlock (credential or passwordless).
- `MetalVideoController`/`MetalVideoView` (primary) + `VideoSurfaceController`/`VideoSurfaceView` (fallback), `AudioPlaybackController`, `InputSurfaceView`, `AdaptiveSessionLayout`.
- `MacListView` opens new windows on regular-width devices (`openWindow(id:"session", value: mac)`), `PairingView` + `QRScannerView` (AVFoundation).

### Network services

- `Relay/signaling` (Go): WebSocket relay/signaling with role routing (host ↔ clients), 32 MiB frames, wake long-poll endpoints.
- `Relay/docker-compose.yml` + `turnserver.conf`: coturn STUN/TURN.
- `Sentry` (Go): always-on LAN wake agent.

## 4. Media pipeline

### Capture and encode

- One `SCStream` per display; captures video + system audio even for full-screen apps/Spaces.
- `HEVCEncoder`: hardware `VTCompressionSession`, real-time, no reordering, 2 s keyframe interval, dynamic bitrate/frame-rate setters.
- `AudioPCM16Encoder`: `AVAudioConverter` from the ScreenCaptureKit audio format to 48 kHz stereo PCM16 interleaved.
- Frame status gated to `.complete`.

### Transport (implemented)

**Frames:** `WireFrame` = control (JSON) | video (JSON header + raw HEVC) | audio (JSON header + raw PCM16). Caps: 1 MiB control, 16 MiB video/audio.

**LAN:** `NWTCPMessageChannel` with 4-byte length prefix; Bonjour `_sightline._tcp`; client tries Bonjour endpoint then IPv4 addresses.

**Remote — WebRTC data channel (primary):**
- Host runs `WebRTCServer` on relay signaling room `<macID>` (`role=host`); client runs `WebRTCClientConnector` on the same room (`role=client`).
- Signaling messages (`WebRTCSignal`: offer/answer/candidate) are JSON forwarded by the relay. The signaling WebSocket is separate from media.
- Each peer creates an `RTCPeerConnection` with ICE servers from the pairing payload (`IceServerDescription`: STUN + optional TURN username/credential).
- A reliable ordered `RTCDataChannel` (`sightline`) carries the same `WireFrame`s. `WebRTCDataChannelChannel` fragments messages into 16 KiB chunks with a length-prefixed reassembly stream and applies `bufferedAmount` backpressure.
- All frames are AES-GCM encrypted at the app layer before entering WebRTC; TURN/relay only see ciphertext.
- The client closes signaling after the data channel opens. Timeout is 15 s before falling back.

**Remote — WebSocket relay fallback:** encrypted `WireFrame`s over `WebSocketMessageChannel` in room `<macID>-fallback`.

**Control-plane crypto:** fresh X25519 ephemeral keys + P-256 signatures; HKDF-SHA256 session key; AES-256-GCM (`SessionCipher`).

**Adaptive bitrate:** client sends `StreamFeedback` every ~2 s with target bitrate (AIMD: −20% on RTT > 180 ms or FPS < 25; +10% on RTT < 100 ms & FPS > 45, clamped 4–40 Mbps), target frame rate, RTT, FPS. Host calls `HEVCEncoder.updateBitrate/updateFrameRate` and shows current Mbps.

### Decode and render

- `HEVCDecoder`: modern closure-based `VTDecompressionSession`, outputs NV12 (`420v`).
- `MetalVideoController`: `MTKView` at 120 fps, runtime-compiled Metal shader (YUV→RGB BT.709), `CVMetalTextureCache`, latest-frame presentation to avoid buffering. Fallback to `AVSampleBufferDisplayLayer` when Metal setup fails.
- Audio: `AudioPlaybackController` uses `AVAudioEngine` + `AVAudioPlayerNode` scheduling `AVAudioPCMBuffer`s, with `.playback` audio session and `.mixWithOthers`.

**Shared sample-buffer factory:** `VideoSampleBufferFactory` keeps all HEVC/H.264 parameter-set pointers valid simultaneously (small `Data` uses inline storage) — essential for format-description creation.

## 5. Control plane

- `ControlMessage`: hello, pairing, auth (request/challenge/response), lockState, displays, startStream/streamFeedback/stopStream, input, clipboard, wake, unlock (challenge/response/result), ping/pong, failure.
- Pairing: QR envelope (`sightline:pair:`), 10 min single-use payload, signature + 6-digit confirmation + Allow modal; consumes payload on accept.
- Reconnect: Hello → AuthRequest/Challenge/Response using stored keys.
- Discovery: Bonjour advertising + IPv4 list; client matches by name/address/relay.

## 6. Input

- Normalized per-display coordinates map through `CGDisplayBounds` (Retina/multi-display safe); client maps touches through aspect-fit content rect.
- Direct touch/drag, long-press right click, two-finger scroll, pinch (Cmd+scroll), three-finger Mission Control/App Exposé/Spaces, modifier latch bar, Unicode text injection; coalesced touches.
- `InputInjector` posts at `.cghidEventTap` (Accessibility TCC required).

## 7. Native feel

- `AdaptiveSessionLayout`: compact (<640 pt), split (<1024 pt), continuous (≥1024 pt); the video canvas always fills the full screen in every orientation and the secondary inspector overlays or presents as a sheet instead of shrinking the video.
- iPad multi-window: `WindowGroup("Session", id: "session", for: PairedMac.self)` + `UIApplicationSupportsMultipleScenes`; regular-width devices open one window per Mac.
- ProMotion enabled via `CADisableMinimumFrameDurationOnPhone` + 120 fps MTKView.
- Locked-Mac overlay supports Face ID unlock inline.

## 8. Wake and unlock

- **Wake:** iPhone magic packets + relay `/v1/wake/{token}` + `Sentry` long-poll; reconnect polling after wake.
- **Unlock v1:** lock events → signed 5-minute nonce → iPhone Face ID gates Keychain password (`.biometryCurrentSet`) → helper `enterCredential` types it via CGEvent.
- **Unlock passwordless (experimental):** challenge sets `requiresCredential: false`; iPhone performs Face ID via `LocalAuthentication` and signs with Secure Enclave; host verifies signature and calls helper `approveUnlock` which writes a root-only `0600` XML plist at `/var/run/ai.sightline/unlock-approval` (`approved`, `expiresAt`). `SightlineAuthPlugin:unlock` reads, validates expiry/ownership/permissions, deletes the file, and returns Allow. Loginwindow mechanism-list wiring is macOS-version-specific and remains experimental; v1 remains the fallback.
- FileVault preboot unsupported.

## 9. Security

- Secure Enclave P-256 identities (software fallback for simulator/unsigned), X25519 ECDH, HKDF, AES-256-GCM.
- Release helper enforces XPC code-signing requirement `identifier "ai.sightline.mac" and anchor apple generic` (DEBUG bypass for local development).
- Relay sees only encrypted frames; signaling cannot impersonate peers because app-layer mutual signatures run over the data channel.
- Passwordless approval file is root-owned, 0600, single-use, expiry-bounded, deleted by the plugin.

## 10. Testing

- Protocol: 14 tests (codec/framing/pairing/auth/feedback/ICE/WebRTCSignal).
- Transport: 11 tests — handshake + key agreement, unlock signatures, encrypted TCP round-trip, full pairing→auth→encrypted session over TCP, relay URL, WoL validation, hardware HEVC encode (+ live bitrate update), hardware HEVC decode, audio PCM16 conversion, **real WebRTC loopback data channel with fragmentation**.
- Manual: TCC, helper install/signing, loginwindow injection, TURN/relay, Sentry, multi-window iPad, Metal render on device.

## 11. Open work

See `docs/ROADMAP.md`.
