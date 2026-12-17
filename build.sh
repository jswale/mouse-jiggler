#!/bin/sh
# Builds Jiggler.app next to this script. Install: cp -r Jiggler.app /Applications
set -e
cd "$(dirname "$0")"
APP=Jiggler.app/Contents
mkdir -p $APP/MacOS
swiftc -O -o $APP/MacOS/Jiggler main.swift
cat > $APP/Info.plist <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Jiggler</string>
<key>CFBundleIdentifier</key><string>local.jiggler</string>
<key>CFBundleExecutable</key><string>Jiggler</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
codesign -s - -f Jiggler.app
echo "Built $(pwd)/Jiggler.app"
