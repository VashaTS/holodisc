#!/usr/bin/env bash
# Build, optionally Developer-ID sign + Apple-notarize, zip, and checksum a Release HoloDisc.app.
#
# Usage:
#   ./script/release.sh                     # Ad-hoc signed zip + SHA256SUMS.txt in dist/
#   DEVELOPER_ID_APP="Developer ID Application: Name (TEAMID)" \
#     NOTARY_PROFILE="holodisc-notary" \
#     ./script/release.sh                   # Hardened Runtime + notarized + stapled release
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/HoloDisc.app"

echo "▸ Building Release HoloDisc.app"
"$ROOT_DIR/script/build_and_run.sh" --build-only --release

VERSION="$(/usr/bin/plutil -extract CFBundleShortVersionString raw "$APP_BUNDLE/Contents/Info.plist")"
ARCH="$(uname -m)"
ZIP_NAME="HoloDisc-${VERSION}-macOS-${ARCH}.zip"
ZIP_PATH="$DIST_DIR/$ZIP_NAME"

if [ -n "${DEVELOPER_ID_APP:-}" ]; then
  echo "▸ Signing with Developer ID (Hardened Runtime + timestamp)"
  codesign --force --deep --options runtime --timestamp \
    --sign "$DEVELOPER_ID_APP" "$APP_BUNDLE"
  codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE"
else
  echo "▸ Using ad-hoc signature (set DEVELOPER_ID_APP for Developer ID distribution)"
fi

rm -f "$ZIP_PATH"
echo "▸ Packaging $ZIP_NAME"
ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$ZIP_PATH"

if [ -n "${DEVELOPER_ID_APP:-}" ] && [ -n "${NOTARY_PROFILE:-}" ]; then
  echo "▸ Submitting to Apple Notary Service (profile: $NOTARY_PROFILE)"
  xcrun notarytool submit "$ZIP_PATH" --keychain-profile "$NOTARY_PROFILE" --wait
  echo "▸ Stapling notarization ticket to HoloDisc.app"
  xcrun stapler staple "$APP_BUNDLE"
  xcrun stapler validate "$APP_BUNDLE"
  # Re-package with stapled ticket embedded
  rm -f "$ZIP_PATH"
  ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$ZIP_PATH"
fi

echo "▸ Generating SHA-256 checksums"
(
  cd "$DIST_DIR"
  shasum -a 256 "$ZIP_NAME" > SHA256SUMS.txt
)

cat "$DIST_DIR/SHA256SUMS.txt"
echo "✓ Release artifact ready: $ZIP_PATH"
