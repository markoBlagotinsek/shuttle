#!/bin/bash
# Builds Shuttle.app next to this script. Usage: ./build.sh [--install]
set -euo pipefail
cd "$(dirname "$0")"

APP=build/Shuttle.app
# macOS ties Accessibility / Screen Recording permissions to this ID + the signing certificate below.
BUNDLE_ID="${BUNDLE_ID:-local.Servitor}"
SIGNING_NAME="${SIGNING_NAME:-Servitor Local Signing}"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

swiftc -O -swift-version 5 -target arm64-apple-macos14.0 \
  -framework AppKit -framework ScreenCaptureKit -framework ServiceManagement \
  Sources/*.swift -o "$APP/Contents/MacOS/Shuttle"

# App icon (Lucide app-window-mac), rendered by the binary itself.
ICONSET=build/AppIcon.iconset
rm -rf "$ICONSET" && mkdir -p "$ICONSET"
"$APP/Contents/MacOS/Shuttle" --render-icon "$ICONSET"
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>${BUNDLE_ID}</string>
  <key>CFBundleName</key><string>Shuttle</string>
  <key>CFBundleDisplayName</key><string>Shuttle</string>
  <key>CFBundleExecutable</key><string>Shuttle</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST

# Sign with the local self-signed identity when it exists: a stable signature means macOS keeps the
# Accessibility / Screen Recording permissions across rebuilds. Falls back to ad-hoc signing.
IDENTITY=$(security find-identity -p codesigning | awk -v n="\"$SIGNING_NAME\"" 'index($0, n) {print $2; exit}')
if [[ -n "$IDENTITY" ]]; then
  codesign --force --deep --sign "$IDENTITY" "$APP"
else
  echo "warning: '$SIGNING_NAME' identity not found; ad-hoc signing (permissions reset on each rebuild)"
  codesign --force --deep --sign - "$APP"
fi
echo "Built $APP"

if [[ "${1:-}" == "--install" ]]; then
  pkill -x Shuttle || true
  pkill -x WinSwitch || true            # pre-rename build
  rm -rf /Applications/WinSwitch.app    # pre-rename build
  # old name: remove its login item, then the app
  if [[ -x /Applications/Servitor.app/Contents/MacOS/Servitor ]]; then
    pkill -x Servitor || true
    /Applications/Servitor.app/Contents/MacOS/Servitor --unregister-login-item || true
    rm -rf /Applications/Servitor.app
  fi
  rm -rf /Applications/Shuttle.app
  cp -R "$APP" /Applications/
  open /Applications/Shuttle.app
  echo "Installed to /Applications and launched"
fi
