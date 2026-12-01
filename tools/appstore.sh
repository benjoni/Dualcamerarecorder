#!/bin/bash
# Mac App Store build of Benjoni Video Assist (DualCamRecorder project) (the website version is tools/release.sh).
#   tools/appstore.sh            archive + export the .pkg into build-appstore/ (check only)
#   tools/appstore.sh --upload   archive + upload to App Store Connect
# Configuration AppStore: App Sandbox (tools/DualCamRecorder-appstore.entitlements), the lifetime licence as an
# In-App Purchase (sk.dualcam.DualCamRecorder.lifetime) instead of the website shop, no own update check.
# Signing and the upload use the Apple Account signed in to Xcode (Settings → Accounts); Xcode makes the
# certificates and profiles itself (-allowProvisioningUpdates). Raise CURRENT_PROJECT_VERSION before each upload.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/build-appstore"
ARCHIVE="$OUT/DualCamRecorder.xcarchive"
DESTINATION=export
[[ "${1:-}" == "--upload" ]] && DESTINATION=upload

rm -rf "$OUT"
mkdir -p "$OUT"

xcodebuild archive \
  -project "$ROOT/DualCamRecorder.xcodeproj" \
  -scheme "DualCamRecorder App Store" \
  -configuration AppStore \
  -archivePath "$ARCHIVE" \
  -allowProvisioningUpdates | grep -E "error:|warning: .*sign|ARCHIVE" || true
[[ -d "$ARCHIVE" ]] || { echo "Archive failed"; exit 1; }

cat > "$OUT/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>method</key><string>app-store-connect</string>
	<key>destination</key><string>$DESTINATION</string>
	<key>teamID</key><string>T8QNB934G2</string>
	<key>signingStyle</key><string>automatic</string>
	<key>uploadSymbols</key><true/>
</dict>
</plist>
PLIST

xcodebuild -exportArchive \
  -archivePath "$ARCHIVE" \
  -exportOptionsPlist "$OUT/ExportOptions.plist" \
  -exportPath "$OUT/export" \
  -allowProvisioningUpdates > "$OUT/export.log" 2>&1 || true
grep -E "error:|EXPORT SUCCEEDED|EXPORT FAILED|Upload" "$OUT/export.log" || true
grep -q "EXPORT SUCCEEDED" "$OUT/export.log" || { echo "Export failed – see $OUT/export.log"; exit 1; }

VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$ARCHIVE/Products/Applications/Benjoni Video Assist.app/Contents/Info.plist")
BUILD=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$ARCHIVE/Products/Applications/Benjoni Video Assist.app/Contents/Info.plist")
echo "Benjoni Video Assist $VERSION ($BUILD) – $DESTINATION done: $OUT"
