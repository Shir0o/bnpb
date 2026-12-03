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
# Env:   MACOS_SIGN_IDENTITY     override the signing identity
#        MACOS_SIGN_ENTITLEMENTS override the entitlements plist
set -euo pipefail

APP="${1:-build/macos/Build/Products/Release/bnpb.app}"
IDENTITY="${MACOS_SIGN_IDENTITY:-Developer ID Application: Yilong Wang (4DP58Y67SQ)}"
ENTITLEMENTS="${MACOS_SIGN_ENTITLEMENTS:-macos/Runner/Release.entitlements}"

if [[ ! -d "$APP" ]]; then
  echo "error: app bundle not found at $APP" >&2
  exit 1
fi

echo "Signing $APP"
echo "  identity:     $IDENTITY"
echo "  entitlements: $ENTITLEMENTS"

codesign --force --deep --options runtime --timestamp \
  --sign "$IDENTITY" \
  --entitlements "$ENTITLEMENTS" \
  "$APP"

codesign --verify --deep --strict --verbose=2 "$APP"
codesign -d --verbose=4 "$APP" 2>&1 | grep -E "^(Authority|TeamIdentifier|Timestamp|flags)" || true

echo "Signed $APP"
