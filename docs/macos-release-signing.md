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
2. `Release.entitlements` declares `com.apple.application-identifier`,
   `com.apple.developer.team-identifier`, and `keychain-access-groups`
   (`4DP58Y67SQ.com.bnpb.app`) backed by `Contents/embedded.provisionprofile`.
   `GoogleSignIn-iOS` / `GTMAppAuth` uses the macOS Data Protection Keychain
   (`kSecUseDataProtectionKeychain = true`), which fails with
   `errSecMissingEntitlement` (`-34018`) without those entitlements — and
   macOS rejects restricted entitlements with AMFI `-413` unless a matching
   Developer ID provisioning profile is embedded in the bundle.

## Required GitHub secrets

Set these on the `production` environment (Settings → Environments →
production), because the macOS job runs there:

| Secret | What it is |
| --- | --- |
| `MACOS_CERTIFICATE_BASE64` | Base64 of a `.p12` export of "Developer ID Application: Yilong Wang (4DP58Y67SQ)" plus its private key |
| `MACOS_CERTIFICATE_PASSWORD` | Password chosen when exporting that `.p12` |
| `MACOS_PROVISIONING_PROFILE_BASE64` | Base64 of a Developer ID provisioning profile (`.provisionprofile`) for `com.bnpb.app` |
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

### Creating and exporting the Developer ID provisioning profile

1. In Apple Developer Portal → Certificates, Identifiers & Profiles → Profiles → **+**.
2. Choose **Distribution → Developer ID** (macOS) and select the App ID `com.bnpb.app` (enable Keychain Sharing if prompted).
3. Select the certificate `Developer ID Application: Yilong Wang (4DP58Y67SQ)` and generate/download the `.provisionprofile` file.
4. Upload it to the `production` GitHub environment:

```bash
base64 -i bnpb.provisionprofile | gh secret set MACOS_PROVISIONING_PROFILE_BASE64 --env production
```

### Creating the app-specific password

Apple ID → Sign-In and Security → App-Specific Passwords → generate one
(e.g. "bnpb notarization"). Use it as `MACOS_NOTARY_PASSWORD`; never use the
Apple ID password itself.

## What the workflow does

`build-and-publish-macos` in `.github/workflows/release.yml`:

1. imports the certificate into a throwaway keychain,
2. builds with `FLUTTER_XCODE_CODE_SIGNING_ALLOWED=NO flutter build macos
   --release`. Signing during the build is disabled because
   `Release.entitlements` declares restricted keychain entitlements and
   `PROVISIONING_PROFILE_SPECIFIER` is empty, which makes Xcode fail with
   `"Runner" requires a provisioning profile`. The profile is embedded in
   step 3 instead, so it does not need to exist during the build,
3. runs `tool/sign_macos_app.sh` with `MACOS_PROVISIONING_PROFILE`, which
   embeds the Developer ID provisioning profile at
   `Contents/embedded.provisionprofile`, signs embedded dylibs, Sparkle's nested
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
FLUTTER_XCODE_CODE_SIGNING_ALLOWED=NO flutter build macos --release
MACOS_PROVISIONING_PROFILE=/path/to/bnpb.provisionprofile tool/sign_macos_app.sh
codesign --verify --deep --strict --verbose=2 build/macos/Build/Products/Release/bnpb.app
codesign -d --entitlements :- build/macos/Build/Products/Release/bnpb.app
```

Then launch it. If it is rejected, read the reason instead of guessing:

```bash
/usr/bin/log show --last 2m --predicate 'process == "amfid" OR process == "launchd"' | grep -i bnpb
```

`-413 "No matching profile found"` means the embedded provisioning profile is
missing or does not grant the entitlements in `Release.entitlements`;
`-420 "signature is invalid"` means the bundle was modified after signing.
