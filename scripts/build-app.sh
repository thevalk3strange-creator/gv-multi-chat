#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

APP_NAME="GVMultiChat"
BUNDLE_ID="com.gv.multichat"
APP_VERSION="${APP_VERSION:-1.0.0}"
BUILD_NUMBER="${BUILD_NUMBER:-1}"

DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/${APP_NAME}.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/gvmc-icon.XXXXXX")"
trap 'rm -rf "$WORK_DIR"' EXIT

echo "[1/5] Building release binary..."
swift build -c release

BIN_DIR="$(swift build -c release --show-bin-path)"
EXECUTABLE_PATH="$BIN_DIR/$APP_NAME"
if [[ ! -x "$EXECUTABLE_PATH" ]]; then
    echo "error: release binary not found at $EXECUTABLE_PATH" >&2
    exit 1
fi

echo "[2/5] Generating AppIcon.icns..."
BASE_PNG="$WORK_DIR/icon_1024.png"
ICONSET_DIR="$WORK_DIR/AppIcon.iconset"
mkdir -p "$ICONSET_DIR"

swift "$ROOT_DIR/scripts/generate_icon.swift" "$BASE_PNG"

for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$BASE_PNG" --out "$ICONSET_DIR/icon_${size}x${size}.png" >/dev/null
    retina=$((size * 2))
    sips -z "$retina" "$retina" "$BASE_PNG" --out "$ICONSET_DIR/icon_${size}x${size}@2x.png" >/dev/null
done

ICNS_PATH="$WORK_DIR/AppIcon.icns"
iconutil -c icns "$ICONSET_DIR" -o "$ICNS_PATH"

echo "[3/5] Assembling $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$EXECUTABLE_PATH" "$MACOS_DIR/$APP_NAME"
chmod +x "$MACOS_DIR/$APP_NAME"
cp "$ICNS_PATH" "$RESOURCES_DIR/AppIcon.icns"

ICON_ASSETS_DIR="$ROOT_DIR/Sources/GVMultiChatCore/Resources/ChannelIcons"
if [[ -d "$ICON_ASSETS_DIR" ]]; then
    mkdir -p "$RESOURCES_DIR/ChannelIcons"
    cp "$ICON_ASSETS_DIR"/*.png "$RESOURCES_DIR/ChannelIcons/"
fi

cat > "$CONTENTS_DIR/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>GV MultiChat</string>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.social-networking</string>
    <key>LSMinimumSystemVersion</key>
    <string>15.0</string>
    <key>NSCameraUsageDescription</key>
    <string>GV MultiChat uses the camera for video calls inside your connected chat channels.</string>
    <key>NSMicrophoneUsageDescription</key>
    <string>GV MultiChat uses the microphone for voice and video calls inside your connected chat channels.</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSSupportsAutomaticGraphicsSwitching</key>
    <true/>
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsArbitraryLoadsInWebContent</key>
        <true/>
    </dict>
</dict>
</plist>
EOF

echo "[4/5] Applying ad-hoc code signature..."
codesign --force --deep --sign - "$APP_BUNDLE"

echo "[5/5] Verifying bundle and signature..."
plutil -lint "$CONTENTS_DIR/Info.plist"
codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE"

echo "Built $APP_BUNDLE successfully."
