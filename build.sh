#!/bin/bash
# Builds EyePomo.app (universal) and EyePomo.dmg into ./dist
set -euo pipefail
cd "$(dirname "$0")"

APP=EyePomo
BUILD=build
DIST=dist
BUNDLE="$BUILD/$APP.app"

rm -rf "$BUILD" "$DIST"
mkdir -p "$BUNDLE/Contents/MacOS" "$BUNDLE/Contents/Resources" "$DIST"

echo "› Compiling…"
for arch in arm64 x86_64; do
  swiftc -O -parse-as-library -swift-version 5 \
    -target "$arch-apple-macos14.0" \
    Sources/*.swift -o "$BUILD/$APP-$arch"
done
lipo -create "$BUILD/$APP-arm64" "$BUILD/$APP-x86_64" -output "$BUNDLE/Contents/MacOS/$APP"
cp Info.plist "$BUNDLE/Contents/Info.plist"

echo "› Icon…"
ICONSET="$BUILD/AppIcon.iconset"
mkdir -p "$ICONSET"
swift scripts/make_icon.swift "$BUILD/icon1024.png"
for s in 16 32 128 256 512; do
  sips -z $s $s "$BUILD/icon1024.png" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  d=$((s * 2))
  sips -z $d $d "$BUILD/icon1024.png" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$BUNDLE/Contents/Resources/AppIcon.icns"

echo "› Signing (ad-hoc)…"
codesign --force --deep --sign - "$BUNDLE"

echo "› DMG…"
STAGE="$BUILD/dmg"
mkdir -p "$STAGE"
cp -R "$BUNDLE" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "$APP" -srcfolder "$STAGE" -ov -format UDZO "$DIST/$APP.dmg" >/dev/null
cp -R "$BUNDLE" "$DIST/"

echo "✓ Done: $(pwd)/$DIST/$APP.dmg"
