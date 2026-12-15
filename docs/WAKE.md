# Waking a Sleeping Mac

Two cases:

- **Same network:** the iPhone sends a Wake-on-LAN magic packet directly to the stored MAC address.
- **Remote:** a sleeping Mac cannot receive a cloud message. An always-on LAN **Sentry** receives a wake request through the relay and sends the magic packet.

## 1. Local wake (implemented)

- At pairing, the Mac's `en*` MAC addresses are collected (`LocalNetworkInfo.macAddresses()`) and embedded in the pairing payload; the iPhone stores them on `PairedMac`.
- `WakeOnLAN.send(macAddress:)` (SightlineTransport) creates a 102-byte magic packet (6 × `0xFF` + 16 × MAC) and sends it via UDP broadcast to port 9 with `SO_BROADCAST`.
- The iPhone's `wake(_:)` sends to every stored MAC address, then polls connection attempts (Bonjour endpoint → stored IPv4 → relay) for up to ~24 seconds, authenticating when the Mac responds.

Mac requirements:
- Enable **Wake for network access** (`pmset -g` shows `womp 1`).
- Ethernet is most reliable; Apple Silicon Wi-Fi wake is model/network-dependent.
- Mac must stay powered/connected; guest/isolated VLANs may drop broadcast wake.
- The iPhone needs Local Network permission and must be on the same L2 broadcast domain (no VPN).

Wake on Demand / Bonjour Sleep Proxy remains a possible optimization (`WakeMethod.bonjourSleepProxy` in the protocol), not implemented.

## 2. Remote wake: relay + Sentry (implemented)

The Sentry is a small Go program run on an always-on device on the Mac's LAN (Raspberry Pi, NAS, home server, always-on desktop). It cannot be an Apple TV/HomePod.

### Relay endpoints (`Relay/signaling/main.go`)

- `GET /v1/wake/{token}` — long-poll (server timeout 55 s). Returns `200` with `{"macAddress":"AA:BB:CC:DD:EE:FF","broadcast":"255.255.255.255"}` when a wake request is pending, otherwise `204`.
- `POST /v1/wake/{token}` — body `{"macAddress":"...","broadcast":"..."}`. Delivers immediately to a waiting Sentry or queues briefly (last 8). Returns `202`.

Tokens must be at least 16 characters; the Mac generates a 64-hex-character wake token and shows it in Mac Settings. The Mac includes the wake token and relay URL in new pairing payloads.

### Sentry (`Sentry/main.go`)

```bash
SENTRY_RELAY_URL=https://relay.example.com \
SENTRY_TOKEN=<Mac Settings wake token> \
SENTRY_BROADCAST=255.255.255.255 \
go run .
```

Loop: long-poll `GET /v1/wake/{token}` (65 s client timeout) → on `200`, normalize the MAC, send the magic packet via UDP broadcast port 9 → poll again. On errors it backs off 1–5 s. The Sentry only receives MAC addresses and can only send magic packets; it never sees credentials or screen data.

### iPhone remote wake (`ClientModel.wake`)

1. Sends local magic packets (if on the LAN).
2. If the Mac has a wake token and a relay URL (from pairing or the client's Relay setting), POSTs `/v1/wake/{token}` to the relay.
3. Polls connection attempts for ~24 s and authenticates when the Mac answers.

### Sequence

```
iPhone              Relay                  Sentry (LAN)           Mac
  │ POST /v1/wake     │                        │                   │
  ├──────────────────►│◄── long-poll GET ──────┤                   │
  │                   ├── 200 macAddress ─────►│                   │
  │                   │                        ├── magic packet ──►│ wakes
  │ connect (WebRTC/TURN or relay) ───────────────────────────────►│ host app answers
  │ Face ID unlock ───────────────────────────────────────────────►│ helper types password
```

### Limitations

- Requires running the relay and a Sentry; no NAT hole punching or router integration.
- If FileVault is enabled, the Mac wakes to the preboot password screen, where the helper cannot run. Remote unlock must wait until the Mac has been unlocked once after boot.
- A second sleeping Mac cannot act as a Sentry; it must stay awake.

## 3. Scaffold mapping

| Piece | File | Status |
| --- | --- | --- |
| Wake messages | `SightlineProtocol/ControlMessage.swift` | Defined |
| MAC/IP collection | `SightlineProtocol/LocalNetworkInfo.swift` | Implemented |
| iPhone magic packet | `SightlineTransport/WakeOnLAN.swift` | Implemented |
| Relay wake long-poll | `Relay/signaling/main.go` | Implemented |
| Sentry loop + magic packet | `Sentry/main.go` | Implemented |
| iPhone wake + reconnect polling | `ClientModel.wake` | Implemented |
| Relay wake POST | `SightlineTransport/SentryWakeClient` | Implemented |
| Pairing payload MAC/relay/token | `PairingPayload`, `PairedMac` | Implemented |
| Wake settings UI (womp status, Sentry setup copy) | Mac Settings shows token; no guided setup | Partial |

## 4. Verification checklist

- [ ] Wake a sleeping Apple Silicon Mac over Ethernet from the same LAN.
- [ ] Document/model Wi-Fi wake behavior in UI.
- [ ] Verify Sentry wake from cellular through the relay on real hardware.
- [ ] Verify expired/revoked tokens and rate limiting on the relay (not yet implemented).
- [ ] Detect FileVault and explain preboot behavior.
- [ ] Verify reconnect backoff does not hammer the Mac/relay.
