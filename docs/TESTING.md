# Testing

## Package tests

```bash
swift test --package-path Packages/SightlineKit
```

Covers protocol/framing, pairing codec (including whitespace-wrapped codes), auth handshake, encrypted TCP, full pairing→auth→session, hardware HEVC encode/decode, audio PCM16 conversion, live bitrate updates, and a real WebRTC loopback data channel with fragmentation.

## Simulator end-to-end harness

The debug builds include test hooks (compiled out of Release):

Mac host:
- `--auto-approve-pairing` skips the Allow dialog for automated pairing.
- `--synthetic-video` bypasses ScreenCaptureKit/TCC and streams a synthetic 960×600 HEVC video + 48 kHz sine audio display.

iOS debug app:
- `--autopair <code>` runs pairing at launch.
- `--autoauth` bypasses the Face ID gate for automation.
- `--autosession` opens `SessionView` after pairing (which auto-connects).
- `--autoconnect` connects immediately after pairing instead of opening the session UI.
- `--landscape` requests a landscape scene rotation after launch (layout/orientation verification).

Example (iPhone Duo simulator):

```bash
# 1. Start Mac host in test mode
open -n /path/to/Sightline.app --args --auto-approve-pairing --synthetic-video

# 2. Read the generated pairing code
CODE=$(cat "$HOME/Library/Application Support/Sightline/pairing-code.txt")

# 3. Install and launch on simulator
SIM=<simulator-udid>
xcrun simctl boot "$SIM"
xcrun simctl install "$SIM" /path/to/Sightline.app
xcrun simctl launch "$SIM" ai.sightline.ios --autopair "$CODE" --autoauth --autosession
```

Logs:
- Mac host: `~/Library/Application Support/Sightline/host.log`
- Simulator app: `<simulator data container>/Documents/sightline.log` via `xcrun simctl get_app_container "$SIM" ai.sightline.ios data`
- Real device app: copy with `xcrun devicectl device copy from --device <udid> --domain-type appDataContainer --domain-identifier ai.sightline.ios --source Documents/sightline.log --destination /tmp/sightline.log`

Screenshot (foldable simulators expose multiple displays; pick one):
```bash
xcrun simctl io "$SIM" screenshot --display=1 /tmp/sim.png
```

## Real device

Use a signed build (Development Team required):

```bash
xcodebuild -project Sightline.xcodeproj -scheme SightlineIOS -configuration Release \
  -destination 'platform=iOS,id=<device-udid>' -allowProvisioningUpdates \
  DEVELOPMENT_TEAM=<TEAM_ID> build
xcrun devicectl device install app --device <device-udid> path/to/Sightline.app
```

To copy the pairing code to the device clipboard:
```bash
xcrun devicectl device pasteboard copy --device <device-udid> \
  --file "$HOME/Library/Application Support/Sightline/pairing-code.txt"
```

## Debug flags and stored state

- `~/Library/Application Support/Sightline/pairing-code.txt` — latest pairing code (valid ~10 min; regenerated on launch/Generate).
- `~/Library/Application Support/Sightline/host.log` — host handshake/session log.
- On unsigned macOS builds, device keys use a verified software P-256 fallback in the legacy Keychain when Secure Enclave reload is unavailable; signed builds use Secure Enclave when possible.
- On the iOS simulator (unsigned, no keychain entitlement), `KeychainStore` falls back to files in the simulator temp directory. Real signed devices use the Keychain.

## Manual validation checklist

1. Unlock the Mac (loginwindow) and open Sightline (dashboard opens on launch).
2. Grant **Screen Recording** and **Accessibility** in System Settings; quit and reopen Sightline after granting Screen Recording if macOS requests it.
3. Unlock the iPhone with Face ID, open Sightline, tap the paired Mac.
4. For a new device: scan the Mac QR (or paste the code via the Copy Pairing Code button) and click **Allow** on the Mac — the dialog is forced to floating level and the app is activated.
5. Verify video/audio, direct touch, right-click, scroll, three-finger Space/Mission Control gestures, and the modifier bar.
