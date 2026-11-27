#!/bin/sh
# Builds "DCR License Maker.app" into ~/Applications and puts an alias on the Desktop.
set -e
cd "$(dirname "$0")"
APP="$HOME/Applications/DCR License Maker.app"
TMP="$(mktemp -d)/DCR License Maker.app"
mkdir -p "$TMP/Contents/MacOS" "$TMP/Contents/Resources"
ICONSET="$(dirname "$TMP")/AppIcon.iconset"
mkdir -p "$ICONSET"
swift make_icon.swift "$ICONSET/icon_512x512@2x.png"
for size in 16 32 128 256 512; do
  sips -z $size $size "$ICONSET/icon_512x512@2x.png" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
  double=$((size * 2))
  [ $size -lt 512 ] && sips -z $double $double "$ICONSET/icon_512x512@2x.png" --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$TMP/Contents/Resources/AppIcon.icns"
swiftc -O -parse-as-library -target arm64-apple-macos14 LicenseMaker.swift -o "$TMP/Contents/MacOS/LicenseMaker"
cat > "$TMP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>LicenseMaker</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleIdentifier</key><string>com.benjoni.dcr-license-maker</string>
<key>CFBundleName</key><string>DCR License Maker</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$TMP"
mkdir -p "$HOME/Applications"
if [ -e "$APP" ]; then mv "$APP" "$HOME/.Trash/DCR License Maker $(date +%s).app"; fi
mv "$TMP" "$APP"
osascript -e 'tell application "Finder"' \
  -e 'if exists alias file "DCR License Maker" of desktop then delete alias file "DCR License Maker" of desktop' \
  -e 'set a to make new alias file at desktop to POSIX file "'"$APP"'"' \
  -e 'set name of a to "DCR License Maker"' -e 'end tell' >/dev/null
echo "$APP"
