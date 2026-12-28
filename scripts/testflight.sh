#!/bin/zsh
# Archive Zdrave and upload it to TestFlight (App Store Connect).
#
# Prerequisites (one time):
#   1. Config/Secrets.xcconfig sets DEVELOPMENT_TEAM and GOOGLE_IOS_CLIENT_ID (see Config/Secrets.example.xcconfig),
#      and Xcode > Settings > Accounts has an Apple ID on that team.
#   2. App Store Connect: an app record exists for the bundle ID in Config/Shared.xcconfig
#      (https://appstoreconnect.apple.com > My Apps > + > New App).
#   3. `brew install xcodegen`.
#
# Usage:
#   scripts/testflight.sh            # archive + upload
#   scripts/testflight.sh --no-upload   # archive + export .ipa only (build/export/)
set -euo pipefail
cd "$(dirname "$0")/.."

export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
ARCHIVE=build/Zdrave.xcarchive
EXPORT_DIR=build/export

# The team ID is not in the repo: take it from Config/Secrets.xcconfig and put it into a local copy of the export options.
TEAM_ID=$(grep -E '^DEVELOPMENT_TEAM *=' Config/Secrets.xcconfig 2>/dev/null | tail -1 | sed 's/.*= *//') || true
[[ -n "$TEAM_ID" ]] || { echo "✗ Set DEVELOPMENT_TEAM in Config/Secrets.xcconfig (see Config/Secrets.example.xcconfig)."; exit 1; }
mkdir -p build
EXPORT_OPTIONS=build/ExportOptions-local.plist
plutil -replace teamID -string "$TEAM_ID" -o "$EXPORT_OPTIONS" ExportOptions.plist
if [[ "${1:-}" == "--no-upload" ]]; then
  plutil -replace destination -string export "$EXPORT_OPTIONS"
fi

# `|| true`: grep exits 2 when the optional Secrets.xcconfig is missing, which pipefail + set -e would turn into a silent exit.
CLIENT_ID=$(grep -E '^GOOGLE_IOS_CLIENT_ID' Config/Shared.xcconfig Config/Secrets.xcconfig 2>/dev/null | tail -1 | sed 's/.*= *//') || true
if [[ "$CLIENT_ID" == REPLACE_ME* ]]; then
  echo "⚠︎ GOOGLE_IOS_CLIENT_ID is not set in Config/Secrets.xcconfig - Google sign-in will be disabled in this build."
fi

echo "▸ Generating Xcode project"
xcodegen generate >/dev/null

# Build number = UTC timestamp, so every upload is unique.
BUILD_NUMBER=$(date -u +%Y%m%d%H%M)

echo "▸ Archiving (build $BUILD_NUMBER)"
rm -rf "$ARCHIVE"
xcodebuild -project Zdrave.xcodeproj -scheme Zdrave -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$ARCHIVE" \
  -allowProvisioningUpdates -allowProvisioningDeviceRegistration \
  CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
  archive | grep -E "error:|warning: .*signing|\*\* ARCHIVE" || true

[[ -d "$ARCHIVE" ]] || { echo "Archive failed"; exit 1; }

echo "▸ Exporting / uploading"
rm -rf "$EXPORT_DIR"
EXPORT_LOG=build/export.log
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist "$EXPORT_OPTIONS" \
  -exportPath "$EXPORT_DIR" -allowProvisioningUpdates 2>&1 | tee "$EXPORT_LOG" \
  | grep -E -A2 "error:|EXPORT|Upload|uploaded" || true
# xcodebuild's exit code is lost in the pipe, so check the log instead of printing "Done" after a failed upload.
grep -q "EXPORT SUCCEEDED" "$EXPORT_LOG" || { echo "✗ Export/upload failed (full log: $EXPORT_LOG)"; exit 1; }

if [[ "${1:-}" == "--no-upload" ]]; then
  echo "▸ Done. The .ipa is in $EXPORT_DIR."
else
  echo "▸ Uploaded. Check App Store Connect > TestFlight in a few minutes."
fi
