#!/usr/bin/env bash
set -euo pipefail

# Build a release Tinkerway.app and wrap it in a drag-to-Applications DMG.
#
# With a Developer ID identity and notarization credentials, the DMG is signed,
# notarized by Apple, stapled, and checked with Gatekeeper, so testers can open
# it on any Mac. Without them, it falls back to an ad hoc DMG for local testing.
#
#   TINKERWAY_SIGN_IDENTITY  "Developer ID Application: Name (TEAMID)". Defaults to
#                            the first Developer ID Application identity in the
#                            keychain, else ad hoc.
#   Notarization, either an App Store Connect API key:
#     ASC_KEY_PATH, ASC_KEY_ID, ASC_ISSUER_ID
#   or a profile saved with `xcrun notarytool store-credentials`:
#     NOTARY_PROFILE
#   TINKERWAY_VERSION, TINKERWAY_BUILD  passed through to build-app.sh.
#
# Output: apps/tinkerway-mac/.build/Tinkerway-<version>.dmg

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_PKG_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

if [[ -z "${TINKERWAY_SIGN_IDENTITY:-}" ]]; then
  TINKERWAY_SIGN_IDENTITY="$(security find-identity -v -p codesigning \
    | sed -n 's/.*"\(Developer ID Application: .*\)"$/\1/p' | head -n 1)"
  TINKERWAY_SIGN_IDENTITY="${TINKERWAY_SIGN_IDENTITY:--}"
fi
export TINKERWAY_SIGN_IDENTITY
VERSION="${TINKERWAY_VERSION:-0.1.0}"
export TINKERWAY_VERSION="$VERSION"

NOTARY_ARGS=()
if [[ -n "${ASC_KEY_PATH:-}" && -n "${ASC_KEY_ID:-}" && -n "${ASC_ISSUER_ID:-}" ]]; then
  NOTARY_ARGS=(--key "$ASC_KEY_PATH" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID")
elif [[ -n "${NOTARY_PROFILE:-}" ]]; then
  NOTARY_ARGS=(--keychain-profile "$NOTARY_PROFILE")
fi

"$SCRIPT_DIR/build-app.sh" release

APP_BUNDLE="$APP_PKG_DIR/.build/Tinkerway.app"
DMG="$APP_PKG_DIR/.build/Tinkerway-$VERSION.dmg"
STAGING="$(mktemp -d)"
trap 'rm -rf "$STAGING"' EXIT

# ditto keeps the code signature and extended attributes intact.
ditto "$APP_BUNDLE" "$STAGING/Tinkerway.app"
ln -s /Applications "$STAGING/Applications"

rm -f "$DMG"
hdiutil create -volname "Tinkerway" -srcfolder "$STAGING" -fs HFS+ -format UDZO -ov "$DMG" >/dev/null

if [[ "$TINKERWAY_SIGN_IDENTITY" == "-" ]]; then
  echo "Built $DMG (ad hoc: other Macs need Privacy & Security > Open Anyway)"
  exit 0
fi

codesign --force --timestamp --sign "$TINKERWAY_SIGN_IDENTITY" "$DMG"

if [[ ${#NOTARY_ARGS[@]} -eq 0 ]]; then
  echo "Built $DMG (Developer ID signed, NOT notarized: set ASC_KEY_* or NOTARY_PROFILE)" >&2
  exit 1
fi

# Notarizing the DMG also notarizes the app inside it. Stapling the ticket to
# the DMG lets Gatekeeper accept it offline; the copied app is checked online.
echo "Submitting $DMG to Apple notarization (usually a few minutes)..."
xcrun notarytool submit "$DMG" "${NOTARY_ARGS[@]}" --wait --timeout 30m
xcrun stapler staple "$DMG"
xcrun stapler validate "$DMG"

spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"
MOUNT="$(mktemp -d)"
hdiutil attach -nobrowse -readonly -mountpoint "$MOUNT" "$DMG" >/dev/null
spctl --assess --type execute --verbose=2 "$MOUNT/Tinkerway.app"
hdiutil detach "$MOUNT" >/dev/null

echo "Built $DMG (signed, notarized, stapled)"
