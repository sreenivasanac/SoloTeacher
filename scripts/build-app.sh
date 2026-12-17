#!/usr/bin/env bash
set -euo pipefail

# Single source of truth (keep in sync with Sources/SoloTeacherCore/AppConfig.swift)
APP_NAME="SoloTeacher"
BUNDLE_ID="com.sreenivasanac.soloteacher"
VERSION="0.1.0"
BUILD_NUMBER="1"
MIN_MACOS="14.2"

CONFIG="${1:-release}"
INSTALL_TO_APPS="${INSTALL_TO_APPS:-0}"
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/${APP_NAME}.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

echo "Building ${APP_NAME} (${CONFIG})..."
cd "$ROOT_DIR"
swift build -c "$CONFIG"

BIN_PATH="$(swift build -c "$CONFIG" --show-bin-path)/${APP_NAME}"
if [[ ! -f "$BIN_PATH" ]]; then
  echo "Error: built binary not found at $BIN_PATH" >&2
  exit 1
fi

rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"
cp "$BIN_PATH" "$MACOS_DIR/$APP_NAME"
chmod +x "$MACOS_DIR/$APP_NAME"

cat > "$CONTENTS_DIR/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleDisplayName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>LSMinimumSystemVersion</key>
    <string>${MIN_MACOS}</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSAudioCaptureUsageDescription</key>
    <string>${APP_NAME} taps Zoom's audio output locally so you can keep your teacher at full volume while muting or lowering other students.</string>
</dict>
</plist>
EOF

# Pick signing identity: explicit SIGN_IDENTITY > Developer ID Application > first valid cert > ad-hoc.
# Using a stable identity ensures macOS preserves Accessibility & System Audio permissions across rebuilds.
SIGN_IDENTITY="${SIGN_IDENTITY:-}"
IS_DEV_ID=0

if [[ -z "$SIGN_IDENTITY" ]]; then
  DEV_ID="$(security find-identity -v -p codesigning | grep -m1 'Developer ID Application:' | sed -E 's/.*"([^"]+)".*/\1/' || true)"
  if [[ -n "$DEV_ID" ]]; then
    SIGN_IDENTITY="$DEV_ID"
    IS_DEV_ID=1
  else
    FIRST_CERT="$(security find-identity -v -p codesigning | grep -m1 '"' | sed -E 's/.*"([^"]+)".*/\1/' || true)"
    if [[ -n "$FIRST_CERT" ]]; then
      SIGN_IDENTITY="$FIRST_CERT"
    else
      SIGN_IDENTITY="-"
    fi
  fi
elif [[ "$SIGN_IDENTITY" == *"Developer ID Application"* ]]; then
  IS_DEV_ID=1
fi

echo "Signing ${APP_BUNDLE} with identity: ${SIGN_IDENTITY}"
if [[ "$IS_DEV_ID" == "1" ]]; then
  codesign --force --deep --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP_BUNDLE"
else
  codesign --force --deep --sign "$SIGN_IDENTITY" "$APP_BUNDLE"
fi

codesign --verify --deep --strict "$APP_BUNDLE"
echo "Built and verified: ${APP_BUNDLE}"

if [[ "$INSTALL_TO_APPS" == "1" ]]; then
  rm -rf "/Applications/${APP_NAME}.app"
  cp -R "$APP_BUNDLE" "/Applications/${APP_NAME}.app"
  echo "Installed to /Applications/${APP_NAME}.app"
fi
