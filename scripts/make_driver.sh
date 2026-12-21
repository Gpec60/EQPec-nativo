#!/bin/bash
# Compila il driver audio EQPec (AudioServerPlugIn, da BlackHole GPL-3.0) come dist/EQPec.driver
set -euo pipefail
cd "$(dirname "$0")/.."
VER=$(grep 'let appVersion' Sources/EQPec/App.swift | sed 's/.*"\(.*\)".*/\1/')
DRV=$(cat Driver/VERSION)
UUID=6b77af68-ab89-437a-8484-ee36a1177647
D=dist/EQPec.driver
rm -rf "$D" && mkdir -p "$D/Contents/MacOS" "$D/Contents/Resources"
CPU=$(uname -m); [ "$(sysctl -n sysctl.proc_translated 2>/dev/null)" = "1" ] && CPU=arm64
if [ "${EQPEC_UNIVERSALE:-0}" = "1" ]; then ARCHS="-arch x86_64 -arch arm64"; else ARCHS="-arch $CPU"; fi   # solo il processore di questo Mac
clang -bundle -O2 $ARCHS -mmacosx-version-min=11.0 \
  -DkDriver_Name='"EQPec"' -DkPlugIn_BundleID='"it.eqpec.driver"' -DkPlugIn_Icon='"EQPec.icns"' \
  -DkManufacturer_Name='"EQPec"' \
  -framework CoreAudio -framework CoreFoundation -framework Accelerate \
  -o "$D/Contents/MacOS/EQPec" Driver/BlackHole.c
cp Resources/EQPec.icns "$D/Contents/Resources/"
cat > "$D/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleDevelopmentRegion</key><string>English</string>
  <key>CFBundleExecutable</key><string>EQPec</string>
  <key>CFBundleIconFile</key><string>EQPec.icns</string>
  <key>CFBundleIdentifier</key><string>it.eqpec.driver</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleName</key><string>EQPec</string>
  <key>CFBundlePackageType</key><string>BNDL</string>
  <key>CFBundleShortVersionString</key><string>$VER</string>
  <key>CFBundleVersion</key><string>$DRV</string>
  <key>CFBundleSignature</key><string>????</string>
  <key>CFPlugInFactories</key><dict><key>$UUID</key><string>BlackHole_Create</string></dict>
  <key>CFPlugInTypes</key><dict><key>443ABAB8-E7B3-491A-B985-BEB9187030DB</key><array><string>$UUID</string></array></dict>
</dict></plist>
PLIST
codesign --force --sign - "$D"
codesign --verify --verbose "$D"
lipo -info "$D/Contents/MacOS/EQPec"
