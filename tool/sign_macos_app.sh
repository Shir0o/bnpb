#!/usr/bin/env bash
#
# Sign the built macOS app for distribution: Developer ID identity, hardened
# runtime, secure timestamp, and the Release entitlements.
#
# The Xcode target is already configured for Developer ID signing, so this
# re-signs the finished bundle to guarantee those three properties regardless
# of how the build was driven (flutter build, xcodebuild, CI).
#
# Usage: tool/sign_macos_app.sh [path/to/bnpb.app]
# Env:   MACOS_SIGN_IDENTITY        override the signing identity
#        MACOS_SIGN_ENTITLEMENTS    override the entitlements plist
#        MACOS_PROVISIONING_PROFILE path to Developer ID .provisionprofile to embed
set -euo pipefail

APP="${1:-build/macos/Build/Products/Release/bnpb.app}"
IDENTITY="${MACOS_SIGN_IDENTITY:-Developer ID Application: Yilong Wang (4DP58Y67SQ)}"
ENTITLEMENTS="${MACOS_SIGN_ENTITLEMENTS:-macos/Runner/Release.entitlements}"
PROFILE="${MACOS_PROVISIONING_PROFILE:-}"
EMBEDDED_PROFILE="$APP/Contents/embedded.provisionprofile"

if [[ ! -d "$APP" ]]; then
  echo "error: app bundle not found at $APP" >&2
  exit 1
fi

HAS_RESTRICTED_ENTITLEMENTS=0
if grep -qE '<key>(keychain-access-groups|com\.apple\.application-identifier)</key>' "$ENTITLEMENTS"; then
  HAS_RESTRICTED_ENTITLEMENTS=1
fi

if [[ -n "$PROFILE" ]]; then
  if [[ ! -f "$PROFILE" ]]; then
    echo "error: provisioning profile not found at $PROFILE" >&2
    exit 1
  fi

  DECODED_PROFILE=$(mktemp)
  trap 'rm -f "$DECODED_PROFILE"' EXIT
  security cms -D -i "$PROFILE" > "$DECODED_PROFILE"
  PROFILE_APP_ID=$(/usr/libexec/PlistBuddy -c "Print :Entitlements:com.apple.application-identifier" "$DECODED_PROFILE" 2>/dev/null || true)
  if [[ "$PROFILE_APP_ID" != "4DP58Y67SQ.com.bnpb.app" && "$PROFILE_APP_ID" != "4DP58Y67SQ.*" ]]; then
    echo "error: provisioning profile com.apple.application-identifier '$PROFILE_APP_ID' does not match 4DP58Y67SQ.com.bnpb.app or 4DP58Y67SQ.*" >&2
    exit 1
  fi

  mkdir -p "$APP/Contents"
  cp "$PROFILE" "$EMBEDDED_PROFILE"
fi

if [[ "$HAS_RESTRICTED_ENTITLEMENTS" -eq 1 && ! -f "$EMBEDDED_PROFILE" ]]; then
  echo "error: $ENTITLEMENTS declares restricted keychain/application-identifier entitlements, which require an embedded Developer ID provisioning profile. Set MACOS_PROVISIONING_PROFILE=/path/to/profile.provisionprofile (see docs/macos-release-signing.md)." >&2
  exit 1
fi

echo "Signing $APP"
echo "  identity:     $IDENTITY"
echo "  entitlements: $ENTITLEMENTS"

FRAMEWORKS_DIR="$APP/Contents/Frameworks"

if [[ -d "$FRAMEWORKS_DIR" ]]; then
  while IFS= read -r -d '' dylib; do
    codesign --force --options runtime --timestamp --sign "$IDENTITY" "$dylib"
  done < <(find "$FRAMEWORKS_DIR" -maxdepth 1 -type f -name '*.dylib' -print0)

  SPARKLE_FW="$FRAMEWORKS_DIR/Sparkle.framework"
  if [[ -d "$SPARKLE_FW" ]]; then
    for nested in \
      "$SPARKLE_FW/Versions/B/XPCServices/Installer.xpc" \
      "$SPARKLE_FW/Versions/B/XPCServices/Downloader.xpc" \
      "$SPARKLE_FW/Versions/B/Autoupdate" \
      "$SPARKLE_FW/Versions/B/Updater.app"; do
      if [[ -e "$nested" ]]; then
        codesign --force --options runtime --timestamp --sign "$IDENTITY" "$nested"
      fi
    done
    codesign --force --options runtime --timestamp --sign "$IDENTITY" "$SPARKLE_FW"
  fi

  while IFS= read -r -d '' fw; do
    if [[ "$(basename "$fw")" == "Sparkle.framework" ]]; then
      continue
    fi
    codesign --force --options runtime --timestamp --sign "$IDENTITY" "$fw"
  done < <(find "$FRAMEWORKS_DIR" -maxdepth 1 -type d -name '*.framework' -print0)
fi

codesign --force --options runtime --timestamp \
  --sign "$IDENTITY" \
  --entitlements "$ENTITLEMENTS" \
  "$APP"

codesign --verify --deep --strict --verbose=2 "$APP"
codesign -d --verbose=4 "$APP" 2>&1 | grep -E "^(Authority|TeamIdentifier|Timestamp|flags)" || true

echo "Signed $APP"
