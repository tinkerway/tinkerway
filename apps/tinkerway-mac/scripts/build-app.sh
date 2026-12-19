#!/usr/bin/env bash
set -euo pipefail

# Build a runnable, unsandboxed Tinkerway.app bundle for macOS 15+.
# Unsandboxed so it opens ~/Library/Application Support/ai.tinkerway.app/vault/
# and the existing macOS Keychain master key cleanly.
#
# Release builds are universal (Apple silicon and Intel). Signing:
#   TINKERWAY_SIGN_IDENTITY  unset or "-" signs ad hoc (other Macs need Open Anyway);
#                            a "Developer ID Application: ..." identity signs
#                            with the hardened runtime for notarization.
#   TINKERWAY_VERSION        CFBundleShortVersionString (default 0.1.0)
#   TINKERWAY_BUILD          CFBundleVersion (default 1)

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_PKG_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

CONFIG="${1:-release}"
if [[ "$CONFIG" != "debug" && "$CONFIG" != "release" ]]; then
  echo "Usage: $0 [debug|release]" >&2
  exit 1
fi

SIGN_IDENTITY="${TINKERWAY_SIGN_IDENTITY:--}"
VERSION="${TINKERWAY_VERSION:-0.1.0}"
BUILD_NUMBER="${TINKERWAY_BUILD:-1}"

BUILD_ARGS=(--package-path "$APP_PKG_DIR" -c "$CONFIG")
if [[ "$CONFIG" == "release" ]]; then
  BUILD_ARGS+=(--arch arm64 --arch x86_64)
fi

echo "Building TinkerwayMac ($CONFIG)..."
swift build "${BUILD_ARGS[@]}"

BIN_DIR="$(swift build "${BUILD_ARGS[@]}" --show-bin-path)"
EXECUTABLE="$BIN_DIR/TinkerwayMac"
APP_BUNDLE="$APP_PKG_DIR/.build/Tinkerway.app"
CONTENTS="$APP_BUNDLE/Contents"

rm -rf "$APP_BUNDLE"
mkdir -p "$CONTENTS/MacOS" "$CONTENTS/Resources"

cp "$EXECUTABLE" "$CONTENTS/MacOS/Tinkerway"
chmod +x "$CONTENTS/MacOS/Tinkerway"

# Build AppIcon.icns from the 1024px app icon when sips & iconutil are present.
SOURCE_ICON="$APP_PKG_DIR/Assets/icon-1024.png"
if [[ -f "$SOURCE_ICON" ]] && command -v sips >/dev/null && command -v iconutil >/dev/null; then
  ICONSET_DIR="$(mktemp -d)/AppIcon.iconset"
  mkdir -p "$ICONSET_DIR"
  for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$SOURCE_ICON" --out "$ICONSET_DIR/icon_${size}x${size}.png" >/dev/null
    double=$((size * 2))
    sips -z "$double" "$double" "$SOURCE_ICON" --out "$ICONSET_DIR/icon_${size}x${size}@2x.png" >/dev/null
  done
  iconutil -c icns "$ICONSET_DIR" -o "$CONTENTS/Resources/AppIcon.icns"
  rm -rf "$(dirname "$ICONSET_DIR")"
fi

cat > "$CONTENTS/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleDisplayName</key>
  <string>Tinkerway</string>
  <key>CFBundleExecutable</key>
  <string>Tinkerway</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>ai.tinkerway.app</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>Tinkerway</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>$VERSION</string>
  <key>CFBundleVersion</key>
  <string>$BUILD_NUMBER</string>
  <key>LSMinimumSystemVersion</key>
  <string>15.0</string>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSPrincipalClass</key>
  <string>NSApplication</string>
</dict>
</plist>
PLIST

if [[ "$SIGN_IDENTITY" == "-" ]]; then
  # Ad hoc: Gatekeeper blocks the first launch on other Macs until allowed.
  codesign --force --sign - "$APP_BUNDLE"
else
  # Developer ID: hardened runtime and a secure timestamp, both required for
  # notarization. The app needs no runtime exceptions or entitlements.
  codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP_BUNDLE"
fi
codesign --verify --strict "$APP_BUNDLE"

echo "Built $APP_BUNDLE (signed: $SIGN_IDENTITY)"
echo "Run: open \"$APP_BUNDLE\""
