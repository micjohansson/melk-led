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
. "$PACKAGE/release.env"
SIGNING_FILE="$HOME/Library/Application Support/MelkLED/visual-sync-signing-identity"

case "$MODE" in
  run|--build-only|--debug|--logs|--telemetry|--verify) ;;
  *) echo "usage: $0 [--build-only|--debug|--logs|--telemetry|--verify]" >&2; exit 2 ;;
esac
# Pin the certificate across builds. Never silently fall back to ad-hoc signing
# or another certificate: doing so changes the app's privacy-permission identity.
IDENTITIES="$(/usr/bin/security find-identity -v -p codesigning)"
SIGNING_IDENTITY="${MELK_SIGNING_IDENTITY:-}"
if [[ -z "$SIGNING_IDENTITY" && -f "$SIGNING_FILE" ]]; then
  SIGNING_IDENTITY="$(/bin/cat "$SIGNING_FILE")"
fi
if [[ -z "$SIGNING_IDENTITY" ]]; then
  CANDIDATES="$(echo "$IDENTITIES" | /usr/bin/awk '/^[[:space:]]*[0-9]+\)/ && /"Developer ID Application:/ {print $2}')"
  COUNT="$(echo "$CANDIDATES" | /usr/bin/awk 'NF {n++} END {print n+0}')"
  if [[ "$COUNT" != 1 ]]; then
    echo "Set MELK_SIGNING_IDENTITY to a certificate SHA-1 from: security find-identity -v -p codesigning" >&2
    exit 1
  fi
  SIGNING_IDENTITY="$CANDIDATES"
fi
if [[ ! "$SIGNING_IDENTITY" =~ ^[[:xdigit:]]{40}$ ]] || ! echo "$IDENTITIES" | /usr/bin/awk '{print $2}' | /usr/bin/grep -Fxiq "$SIGNING_IDENTITY"; then
  echo "The selected signing certificate is unavailable. Set MELK_SIGNING_IDENTITY to a valid certificate SHA-1. No signing identity was changed." >&2
  exit 1
fi
/usr/bin/swift build --package-path "$PACKAGE" --scratch-path "$SCRATCH" -c release
BIN_DIR="$(/usr/bin/swift build --package-path "$PACKAGE" --scratch-path "$SCRATCH" -c release --show-bin-path)"
# Do not replace the signed executable underneath a running capture process.
/usr/bin/pkill -x "$APP_NAME" 2>/dev/null || true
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
<key>CFBundleURLTypes</key><array><dict>
<key>CFBundleURLName</key><string>local.melkled.visualsync.setup</string>
<key>CFBundleURLSchemes</key><array><string>melkvisualsync</string></array>
</dict></array>
<key>CFBundleShortVersionString</key><string>$MELK_VERSION</string>
<key>CFBundleVersion</key><string>$MELK_BUILD_NUMBER</string>
<key>MelkReleaseLabel</key><string>Beta $MELK_BETA_NUMBER</string>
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
/bin/mkdir -p "$APP_BUNDLE/Contents/Resources"
/bin/cp "$PACKAGE/BETA.md" "$APP_BUNDLE/Contents/Resources/BetaGuide.txt"
/usr/bin/codesign --force --deep --timestamp=none --sign "$SIGNING_IDENTITY" "$APP_BUNDLE"
/usr/bin/codesign --verify --deep --strict "$APP_BUNDLE"
/bin/mkdir -p "$(/usr/bin/dirname "$SIGNING_FILE")"
(umask 077; echo "$SIGNING_IDENTITY" > "$SIGNING_FILE")
echo "Signed with certificate: $SIGNING_IDENTITY"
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
