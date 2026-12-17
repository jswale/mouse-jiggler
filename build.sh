#!/bin/sh
# Builds Jiggler.app next to this script. Install: cp -r Jiggler.app /Applications
# Put mouse.svg (https://www.svgrepo.com/svg/345009/mouse) next to this script: it becomes the app and menu bar icon.
set -e
cd "$(dirname "$0")"
APP=Jiggler.app/Contents
rm -rf Jiggler.app
mkdir -p $APP/MacOS $APP/Resources
# Universal binary: one slice per architecture, merged with lipo.
for arch in arm64 x86_64; do
  swiftc -O -target $arch-apple-macos14 -o $APP/MacOS/Jiggler-$arch *.swift
done
lipo -create -output $APP/MacOS/Jiggler $APP/MacOS/Jiggler-arm64 $APP/MacOS/Jiggler-x86_64
rm $APP/MacOS/Jiggler-arm64 $APP/MacOS/Jiggler-x86_64
ICON=""
if [ -f mouse.svg ]; then
  cp mouse.svg $APP/Resources/
  T=$(mktemp -d)
  qlmanage -t -s 1024 -o "$T" mouse.svg >/dev/null 2>&1
  mkdir "$T/icon.iconset"
  for s in 16 32 128 256 512; do
    sips -z $s $s "$T/mouse.svg.png" --out "$T/icon.iconset/icon_${s}x${s}.png" >/dev/null
    sips -z $((s*2)) $((s*2)) "$T/mouse.svg.png" --out "$T/icon.iconset/icon_${s}x${s}@2x.png" >/dev/null
  done
  iconutil -c icns "$T/icon.iconset" -o $APP/Resources/AppIcon.icns
  rm -rf "$T"
  ICON="<key>CFBundleIconFile</key><string>AppIcon</string>"
fi
cat > $APP/Info.plist <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Jiggler</string>
<key>CFBundleIdentifier</key><string>local.jiggler</string>
<key>CFBundleExecutable</key><string>Jiggler</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSUIElement</key><true/>
$ICON
</dict></plist>
PLIST
# A stable self-signed identity keeps the Accessibility grant across rebuilds; ad-hoc (-) changes identity every build.
ID=$(security find-identity -v -p codesigning | grep -q '"Jiggler Dev"' && echo "Jiggler Dev" || echo "-")
[ "$ID" = "-" ] && echo "WARNING: no 'Jiggler Dev' certificate, signing ad-hoc: Accessibility must be re-granted after every build"
codesign -s "$ID" -f Jiggler.app
echo "Built $(pwd)/Jiggler.app"
