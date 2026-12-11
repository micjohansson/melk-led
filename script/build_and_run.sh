#!/bin/bash
set -euo pipefail
export PATH="/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin"
MODE="${1:-run}"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="MelkVisualSync"
BUNDLE_ID="local.melkled.visualsync"
APP_BUNDLE="$ROOT_DIR/dist/Melk Visual Sync.app"
PACKAGE="$ROOT_DIR/visual-sync"
SCRATCH="$ROOT_DIR/build/visual-sync"

case "$MODE" in
  run|--build-only|--debug|--logs|--telemetry|--verify) ;;
  *) echo "usage: $0 [--build-only|--debug|--logs|--telemetry|--verify]" >&2; exit 2 ;;
esac
if [[ "$MODE" != "--build-only" ]]; then
  /usr/bin/pkill -x "$APP_NAME" 2>/dev/null || true
fi
/usr/bin/swift build --package-path "$PACKAGE" --scratch-path "$SCRATCH" -c release
BIN_DIR="$(/usr/bin/swift build --package-path "$PACKAGE" --scratch-path "$SCRATCH" -c release --show-bin-path)"
/bin/mkdir -p "$APP_BUNDLE/Contents/MacOS"
/bin/cp "$BIN_DIR/$APP_NAME" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
/bin/chmod +x "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
/bin/cat > "$APP_BUNDLE/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>$APP_NAME</string>
<key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
<key>CFBundleName</key><string>Melk Visual Sync</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSPrincipalClass</key><string>NSApplication</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSAppTransportSecurity</key><dict>
<key>NSAllowsLocalNetworking</key><true/>
<key>NSExceptionDomains</key><dict><key>127.0.0.1</key><dict>
<key>NSExceptionAllowsInsecureHTTPLoads</key><true/>
</dict></dict></dict>
</dict></plist>
PLIST
/usr/bin/codesign --force --deep --sign - "$APP_BUNDLE"
/usr/bin/codesign --verify --deep --strict "$APP_BUNDLE"
if [[ "$MODE" == "--build-only" ]]; then
  echo "Built: $APP_BUNDLE"
  exit 0
fi
if [[ "$MODE" == "--debug" ]]; then
  /usr/bin/lldb "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
  exit 0
fi
/usr/bin/open -n "$APP_BUNDLE"
case "$MODE" in
  --verify) /bin/sleep 1; /usr/bin/pgrep -x "$APP_NAME" >/dev/null ;;
  --logs) /usr/bin/log stream --info --style compact --predicate "process == \"$APP_NAME\"" ;;
  --telemetry) /usr/bin/log stream --info --style compact --predicate "subsystem == \"$BUNDLE_ID\"" ;;
esac
