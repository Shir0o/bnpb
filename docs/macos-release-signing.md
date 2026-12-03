# macOS release signing

The macOS release is signed with a **Developer ID Application** certificate,
hardened at runtime, and notarized. Anything less and macOS refuses to launch
the app at all.

## Why this exists

The app was previously shipped adhoc-signed (`CODE_SIGN_IDENTITY = "-"`) while
`macos/Runner/Release.entitlements` asked for a `keychain-access-groups`
entitlement. macOS treats a keychain group without an embedded provisioning
profile as an invalid signature and kills the process before Flutter starts:

```
amfid: ... not valid: Code=-413 "No matching profile found"
AMFI: ... killing xpcproxy: Attempt to execute completely unsigned code
launchd: job state = spawn failed  (INIT code = 153)
```

From the user's side that is an app that bounces once and shows
"the application cannot be opened", with no crash report and no window.

Two rules follow from that:

1. Release builds sign with the Developer ID identity
   (`macos/Runner.xcodeproj` → Runner target → Release).
2. `Release.entitlements` declares no `keychain-access-groups`. Requesting a
   keychain group requires a Developer ID provisioning profile granting it.
   Google Sign-In does not need one here: GTMAppAuth is constructed with
   `GTMKeychainStore(itemName:)` and no access group, so credentials land in
   the app's default keychain group, which the Developer ID signature already
   grants.

## Required GitHub secrets

Set these on the `production` environment (Settings → Environments →
production), because the macOS job runs there:

| Secret | What it is |
| --- | --- |
| `MACOS_CERTIFICATE_BASE64` | Base64 of a `.p12` export of "Developer ID Application: Yilong Wang (4DP58Y67SQ)" plus its private key |
| `MACOS_CERTIFICATE_PASSWORD` | Password chosen when exporting that `.p12` |
| `MACOS_NOTARY_APPLE_ID` | Apple ID email used for notarization |
| `MACOS_NOTARY_PASSWORD` | App-specific password for that Apple ID |
| `SPARKLE_PRIVATE_KEY` | EdDSA private key exported by Sparkle's `generate_keys -x` for signing `appcast.xml` enclosures |

The team ID (`4DP58Y67SQ`) is hardcoded in the workflow as `MACOS_TEAM_ID`.

### Sparkle 2 EdDSA key setup

Sparkle 2 verifies update archives using an EdDSA (ed25519) key pair:
- The public key is committed in `macos/Runner/Info.plist` as `SUPublicEDKey`, alongside `SUFeedURL` (`https://github.com/Shir0o/bnpb/releases/latest/download/appcast.xml`).
- The private key is stored in `SPARKLE_PRIVATE_KEY` on the `production` GitHub environment.
- To inspect the public key or export the private key from your login Keychain (after `pod install` in `macos/`):

```bash
macos/Pods/Sparkle/bin/generate_keys
macos/Pods/Sparkle/bin/generate_keys -x /tmp/sparkle.key
gh secret set SPARKLE_PRIVATE_KEY --env production < /tmp/sparkle.key
rm -f /tmp/sparkle.key
```

### Exporting the certificate

1. Keychain Access → login → My Certificates → "Developer ID Application:
   Yilong Wang (4DP58Y67SQ)".
2. Right-click → Export → `.p12`, set a password.
3. `base64 -i DeveloperID.p12 | pbcopy` and paste into the secret.
4. Delete the `.p12` afterwards.

### Creating the app-specific password

Apple ID → Sign-In and Security → App-Specific Passwords → generate one
(e.g. "bnpb notarization"). Use it as `MACOS_NOTARY_PASSWORD`; never use the
Apple ID password itself.

## What the workflow does

`build-and-publish-macos` in `.github/workflows/release.yml`:

1. imports the certificate into a throwaway keychain,
2. builds with `flutter build macos --release`,
3. runs `tool/sign_macos_app.sh`, which signs embedded dylibs, Sparkle's nested
   XPC services / `Autoupdate` / `Updater.app` / `Sparkle.framework`, and other
   frameworks inside-out (without `--deep`, so the app's entitlements are not
   applied to Sparkle's helpers) before signing the outer `.app` bundle with
   `macos/Runner/Release.entitlements`,
4. notarizes the app, staples the ticket, and gates on
   `spctl -a -t exec` saying `accepted`,
5. packages the DMG and ZIP,
6. notarizes and staples the DMG, so first launch works even offline.

## Verifying locally

Sign and check a local build without going through CI:

```bash
flutter build macos --release
tool/sign_macos_app.sh
codesign --verify --deep --strict --verbose=2 build/macos/Build/Products/Release/bnpb.app
codesign -d --entitlements :- build/macos/Build/Products/Release/bnpb.app
```

Then launch it. If it is rejected, read the reason instead of guessing:

```bash
/usr/bin/log show --last 2m --predicate 'process == "amfid" OR process == "launchd"' | grep -i bnpb
```

`-413 "No matching profile found"` means a keychain entitlement crept back in;
`-420 "signature is invalid"` means the bundle was modified after signing.

## If a keychain group is ever genuinely required

That needs a Developer ID provisioning profile whose App ID enables Keychain
Sharing with the group, embedded in the bundle and installed in CI. Until that
exists, do not add `keychain-access-groups` to `Release.entitlements` — it
turns the release into an app that cannot start.
