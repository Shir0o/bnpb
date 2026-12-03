#!/usr/bin/env bash
#
# Generate a Sparkle 2 appcast.xml for a packaged macOS release archive.
#
# Usage: tool/generate_appcast.sh
# Env:
#   TAG                  Release tag (e.g. v1.18.0)
#   VERSION_CODE         Numeric build number (CFBundleVersion)
#   SPARKLE_PRIVATE_KEY  EdDSA private key exported by Sparkle's generate_keys -x
#   ZIP_PATH             Path to release zip (default: bnpb-macos.zip)
#   OUTPUT_PATH          Output appcast path (default: appcast.xml)
#   GITHUB_REPOSITORY    owner/repo (default: Shir0o/bnpb)
#   SIGN_UPDATE_BIN      Path to Sparkle's sign_update binary
#                        (default: macos/Pods/Sparkle/bin/sign_update)
set -euo pipefail

TAG="${TAG:?TAG is required}"
VERSION_CODE="${VERSION_CODE:?VERSION_CODE is required}"
SPARKLE_PRIVATE_KEY="${SPARKLE_PRIVATE_KEY:?SPARKLE_PRIVATE_KEY is required}"
ZIP_PATH="${ZIP_PATH:-bnpb-macos.zip}"
OUTPUT_PATH="${OUTPUT_PATH:-appcast.xml}"
REPO="${GITHUB_REPOSITORY:-Shir0o/bnpb}"
SIGN_UPDATE_BIN="${SIGN_UPDATE_BIN:-macos/Pods/Sparkle/bin/sign_update}"

if [[ ! -f "$ZIP_PATH" ]]; then
  echo "error: release zip not found at $ZIP_PATH" >&2
  exit 1
fi

if [[ ! -x "$SIGN_UPDATE_BIN" ]]; then
  echo "error: sign_update binary not found or not executable at $SIGN_UPDATE_BIN" >&2
  exit 1
fi

VERSION_NAME="${TAG#v}"
ZIP_SIZE=$(stat -f%z "$ZIP_PATH" 2>/dev/null || stat -c%s "$ZIP_PATH")
PUB_DATE=$(LC_ALL=C date -u "+%a, %d %b %Y %H:%M:%S +0000")
DOWNLOAD_URL="https://github.com/${REPO}/releases/download/${TAG}/bnpb-macos.zip"
RELEASE_NOTES_URL="https://github.com/${REPO}/releases/tag/${TAG}"

ED_SIGNATURE=$(printf '%s' "$SPARKLE_PRIVATE_KEY" | "$SIGN_UPDATE_BIN" --ed-key-file - -p "$ZIP_PATH")
if [[ -z "$ED_SIGNATURE" ]]; then
  echo "error: sign_update returned empty signature" >&2
  exit 1
fi

cat > "$OUTPUT_PATH" <<EOF
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" xmlns:dc="http://purl.org/dc/elements/1.1/">
  <channel>
    <title>BNPB Changelog</title>
    <link>https://github.com/${REPO}/releases</link>
    <description>Most recent changes with links to updates.</description>
    <language>en</language>
    <item>
      <title>Version ${VERSION_NAME}</title>
      <link>${RELEASE_NOTES_URL}</link>
      <sparkle:releaseNotesLink>${RELEASE_NOTES_URL}</sparkle:releaseNotesLink>
      <pubDate>${PUB_DATE}</pubDate>
      <sparkle:version>${VERSION_CODE}</sparkle:version>
      <sparkle:shortVersionString>${VERSION_NAME}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>12.0</sparkle:minimumSystemVersion>
      <enclosure url="${DOWNLOAD_URL}" length="${ZIP_SIZE}" type="application/octet-stream" sparkle:edSignature="${ED_SIGNATURE}" />
    </item>
  </channel>
</rss>
EOF

echo "Generated $OUTPUT_PATH for $TAG (version=$VERSION_CODE, size=$ZIP_SIZE bytes)."
