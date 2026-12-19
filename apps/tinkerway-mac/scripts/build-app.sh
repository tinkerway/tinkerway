#!/usr/bin/env bash
set -euo pipefail

# Build a runnable, unsandboxed Tinkerway.app bundle for macOS 15+.
# Unsandboxed so it opens ~/Library/Application Support/ai.tinkerway.app/vault/
# and the existing macOS Keychain master key cleanly.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_PKG_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

CONFIG="${1:-release}"
if [[ "$CONFIG" != "debug" && "$CONFIG" != "release" ]]; then
  echo "Usage: $0 [debug|release]" >&2
  exit 1
fi

echo "Building TinkerwayMac ($CONFIG)..."
swift build --package-path "$APP_PKG_DIR" -c "$CONFIG"

BIN_DIR="$(swift build --package-path "$APP_PKG_DIR" -c "$CONFIG" --show-bin-path)"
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

cat > "$CONTENTS/Info.plist" <<'PLIST'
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
  <string>0.1.0</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>LSMinimumSystemVersion</key>
  <string>15.0</string>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSPrincipalClass</key>
  <string>NSApplication</string>
</dict>
</plist>
PLIST

# Ad-hoc sign so macOS Keychain ACLs identify the bundle cleanly on this Mac.
codesign --force --deep --sign - "$APP_BUNDLE" >/dev/null

echo "Built $APP_BUNDLE"
echo "Run: open \"$APP_BUNDLE\""
