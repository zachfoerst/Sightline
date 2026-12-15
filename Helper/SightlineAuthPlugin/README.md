# SightlineAuthPlugin

SecurityAgent authorization plugin for the experimental passwordless unlock path.

## Behavior

The plugin exposes mechanism id `unlock`. On invocation it:

1. Opens `/var/run/ai.sightline/unlock-approval` only if it is a regular file owned by root with no group/other permission bits.
2. Parses the XML plist and requires `approved == true`, `expiresAt` in the future, and `expiresAt - now <= 300 s`.
3. Unlinks the file (single use).
4. Calls `SetResult(kAuthorizationResultAllow)` only when valid; otherwise `kAuthorizationResultDeny`.

The helper writes this file only after the Mac host has verified a fresh unlock challenge signed by the paired iPhone's Secure Enclave key (`approveUnlock` XPC), and only while the "Passwordless unlock" Mac setting is enabled. The iPhone signs with Face ID (`LocalAuthentication`) and sends no password.

## Build

```bash
make
```

Produces `SightlineAuthPlugin.bundle`.

## Install (experimental)

1. Copy to `/Library/Security/SecurityAgentPlugins/SightlineAuthPlugin.bundle` (root-owned).
2. Register the mechanism for loginwindow. The `system.login.console` right is inspectable with:
   ```bash
   security authorizationdb read system.login.console
   ```
   Adding `SightlineAuthPlugin:unlock` requires editing that plist and writing it back (`security authorizationdb write system.login.console < file.plist`). **Mechanism ordering matters and varies by macOS version:** `loginwindow:login` normally owns the password UI, so appending a second mechanism may not skip the prompt. Only rely on this after validating in a VM snapshot for your macOS version. Keep the v1 credential-injection fallback available.
3. Enable "Passwordless unlock" in Sightline Mac Settings.

## Safety rules

- Fail closed on any read/permission/parse/expiry error.
- Keep the plugin small; it runs in the login path.
- Never remove the local password/Touch ID login path.
- Test on clean VM snapshots per supported macOS version; uninstall by deleting the bundle and rebooting.
- Sign and notarize the bundle for production; verify with `codesign -dv`.
