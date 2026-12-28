#!/bin/zsh
# Build Zdrave and install it on a connected / Wi-Fi-paired iPhone.
#
#   scripts/install-iphone.sh                 # DEVELOPMENT_TEAM from Config/Secrets.xcconfig, bundle com.matejkrcek.Zdrave
#   scripts/install-iphone.sh --personal      # ZD_PERSONAL_TEAM_ID (free team), bundle cz.matejkrcek.zdrave
#   scripts/install-iphone.sh [--personal] <udid>
#
# The iPhone must be unlocked, trusted, with Developer Mode on (Settings → Privacy & Security → Developer Mode).
# --personal builds expire after 7 days (re-run this script). After the first install:
# Settings → General → VPN & Device Management → Apple Development: <your Apple ID> → Trust.
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

CONFIG=Debug
BUNDLE=com.matejkrcek.Zdrave
if [[ "${1:-}" == "--personal" ]]; then CONFIG=Personal; BUNDLE=cz.matejkrcek.zdrave; shift; fi

DEVICE="${1:-$(xcrun devicectl list devices 2>/dev/null | awk '/iPhone/ && / available / && !/simulated/ {for(i=1;i<=NF;i++) if ($i ~ /^[0-9A-F]{8}-[0-9A-F]{16}$/) print $i}' | head -1)}"
[[ -n "$DEVICE" ]] || { echo "No iPhone available. Unlock it, connect the cable (or same Wi-Fi) and retry."; exit 1; }

xcodegen generate >/dev/null
xcodebuild -project Zdrave.xcodeproj -scheme Zdrave -configuration "$CONFIG" \
  -destination "id=$DEVICE" -derivedDataPath build/dd-device \
  -allowProvisioningUpdates -allowProvisioningDeviceRegistration build \
  | grep -E "error:|\*\* BUILD" || true
APP="build/dd-device/Build/Products/$CONFIG-iphoneos/Zdrave.app"
[[ -d "$APP" ]] || { echo "Build failed"; exit 1; }
xcrun devicectl device install app --device "$DEVICE" "$APP"
xcrun devicectl device process launch --device "$DEVICE" "$BUNDLE" || \
  echo "Installed. If it won't open: Settings → General → VPN & Device Management → trust the developer."
echo "▸ Installed $CONFIG build on $DEVICE"
