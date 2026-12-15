# Remote Unlock: Face ID / Touch ID → macOS

Apple has no public API for third-party remote biometric unlock of macOS. Face ID gates the iPhone; the Mac authenticates via a privileged helper and (optionally) a SecurityAgent plugin.

## 1. Implemented v1 — credential injection

1. Host monitors `com.apple.screenIsLocked` / `com.apple.screenIsUnlocked` and `CGSSessionCopyCurrentDictionary`.
2. On lock (or when a trusted client connects while locked), it sends `lockState(locked: true)` + `UnlockChallenge(nonce, expiresAt, requiresBiometry: true, requiresCredential: true)` to clients with `isTrustedForUnlock`.
3. iPhone shows a locked overlay. User taps **Unlock**. The app reads the Mac password from the Keychain (`SecAccessControl` `.biometryCurrentSet`, `WhenUnlockedThisDeviceOnly`) → Face ID/Touch ID prompt. Password never stored on the Mac.
4. Client signs `"sightline-unlock-v1" || nonce || clientID` with its P-256 device key and sends `UnlockResponse(clientID, nonce, signature, credential)` over the AES-GCM session.
5. Host verifies trust, nonce/TTL (300 s), signature, credential presence; clears nonce; calls helper XPC `enterCredential`.
6. Helper checks `AXIsProcessTrustedWithOptions` (prompts if needed), types the password as Unicode `CGEvent`s and presses Return.
7. Host returns `UnlockResult`; failures issue a fresh challenge for retry. Unlock event broadcasts `lockState(locked: false)`.

Requirements: signed app (ideally in `/Applications`), helper registered via Settings → Privileged Helper, helper binary granted Accessibility. Testing on real loginwindow across macOS versions is still required.

## 2. Passwordless path (implemented, loginwindow wiring experimental)

1. Mac setting "Passwordless unlock" enabled. Challenges are sent with `requiresCredential: false`.
2. iPhone runs `LocalAuthentication` Face ID explicitly, signs `"sightline-unlock-v1" || nonce || clientID` with its Secure Enclave key, and sends `UnlockResponse` with `credential: nil`.
3. Host verifies the signature and calls helper XPC `approveUnlock(ttlSeconds:)`.
4. Helper writes a root-owned directory `/var/run/ai.sightline` (0700) and file `unlock-approval` (0600), XML plist with `approved: true` and `expiresAt`.
5. `SightlineAuthPlugin.bundle` mechanism `unlock` reads the file, verifies owner root, mode has no group/other bits, `approved == true`, `now < expiresAt` and expiry within 5 minutes, deletes the file (single use), and returns `kAuthorizationResultAllow`; otherwise denies.

**Important caveat:** registering `SightlineAuthPlugin:unlock` in `system.login.console` is manual and macOS-version-specific. `loginwindow:login` normally owns the password UI; simply appending a mechanism may not skip that prompt. This path must be validated per macOS version in a VM before relying on it; v1 remains the default. See `Helper/SightlineAuthPlugin/README.md` for install/registration notes and safety rules.

## 3. FileVault

Out of scope. The helper cannot run in preboot. If FileVault is enabled, the Mac must be unlocked once after boot. Detection/onboarding messaging is future work.

## 4. Supporting APIs

| Piece | Location | Status |
| --- | --- | --- |
| Helper XPC protocol | `SightlineProtocol/HelperXPC.swift` | wake, enterCredential, approveUnlock, lock, version |
| Helper daemon | `Helper/SightlineHelper/Sources/main.swift` | implemented; release code-signing requirement enforced |
| Auth plugin | `Helper/SightlineAuthPlugin/SightlineAuthPlugin.c` | verification implemented; default deny without valid token |
| Challenge/response | `SightlineProtocol/ControlMessage.swift` | implemented incl. `requiresCredential` |
| Sign/verify | `SightlineSecurity/SessionCrypto.swift` | implemented |
| Keychain biometric store | `SightlineSecurity/KeychainStore.swift` | implemented |
| Client unlock flow | `Apps/SightlineIOS/Sources/ClientModel.swift` | implemented |

## 5. Remaining verification checklist

- [ ] Test credential injection on clean VM snapshots of each supported macOS version.
- [ ] Test BLE HID fallback if loginwindow filters synthetic events.
- [ ] Test passwordless registration + loginwindow ordering per macOS version.
- [ ] Confirm XPC rejects unsigned/other-team clients (release helper).
- [ ] Add rate limiting/audit log for unlock attempts.
- [ ] Detect FileVault and show clear preboot message.
- [ ] Verify uninstall restores stock login behavior.
