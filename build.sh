#!/bin/bash
# Builds DisplaySwap.app next to this script. Signs with your Developer ID certificate; set SIGN_ID to use another.
set -euo pipefail
cd "$(dirname "$0")"
app=DisplaySwap.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cat > "$app/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>DisplaySwap</string>
<key>CFBundleIdentifier</key><string>local.displayswap</string>
<key>CFBundleName</key><string>DisplaySwap</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
P
swiftc -O -swift-version 5 -target arm64-apple-macosx14.0 main.swift -o "$app/Contents/MacOS/DisplaySwap"
"$app/Contents/MacOS/DisplaySwap" --self-test
codesign --force --options runtime --timestamp --sign "${SIGN_ID:-Developer ID Application}" "$app"
codesign --verify --strict "$app" && echo "Built $PWD/$app"
