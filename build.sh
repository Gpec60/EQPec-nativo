#!/bin/bash
# EQPec - compila l'app e crea il dmg sul Mac (macOS 11 Big Sur o successivi).
# Uso: apri Terminale nella cartella dei sorgenti e scrivi   ./build.sh
# Risultato: dist/EQPec.app e dist/EQPec-<versione>.dmg
set -euo pipefail
cd "$(dirname "$0")"

say() { printf '\n== %s\n' "$*"; }

# 1) Strumenti di Apple (Strumenti da riga di comando o Xcode)
if ! xcrun --find swift >/dev/null 2>&1 || ! xcrun --find clang++ >/dev/null 2>&1; then
  say "Mancano gli Strumenti da riga di comando di Apple."
  echo "Si apre una finestra: premi Installa e attendi la fine (qualche minuto)."
  echo "Poi riscrivi:  ./build.sh"
  xcode-select --install || true
  exit 1
fi
echo "Swift: $(swift --version 2>&1 | head -1)"

VER=$(grep 'let appVersion' Sources/EQPec/App.swift | sed 's/.*"\(.*\)".*/\1/')
say "EQPec $VER"

# 2) Prove del motore audio (C++). Per saltarle: ./build.sh --senza-prove
if [ "${1:-}" != "--senza-prove" ]; then
  say "Prove del motore audio"
  T=$(mktemp -d)
  for t in core studio filters native impianto protect solo colore dac timbre analog dr bitperfect dacan famosi match sapori room universo stress; do
    clang++ -std=c++17 -O2 -ISources/EQCore/include Sources/EQCore/eqcore.cpp "Tests/${t}_test.cpp" -o "$T/$t"
    "$T/$t" >/dev/null
    echo "  ok  $t"
  done
  clang++ -std=c++17 -O2 -ISources/EQCore Tests/split_test.cpp -o "$T/split"
  "$T/split" >/dev/null
  echo "  ok  split"
  rm -rf "$T"
fi

# 3) Programma: solo per il processore di questo Mac (Intel o Apple Silicon), cosi' si compila una volta sola
#    (per averlo per tutti e due: EQPEC_UNIVERSALE=1 ./build.sh)
say "Compilazione (qualche minuto la prima volta)"
CPU=$(uname -m)
if [ "$(sysctl -n sysctl.proc_translated 2>/dev/null)" = "1" ]; then CPU=arm64; fi   # Terminale aperto con Rosetta su un Mac Apple Silicon
if [ "${EQPEC_UNIVERSALE:-0}" = "1" ]; then
  echo "  universale (Intel + Apple Silicon)"
  swift build -c release --arch arm64 --arch x86_64
  BIN=.build/apple/Products/Release/EQPec
else
  # compilazione normale, senza indicare il processore: SwiftPM compila per quello di questo Mac
  # (indicarlo a mano con --triple, su Swift 5.5, segnava l'app come "richiede macOS 11.11")
  echo "  questo Mac ha un processore $( [ "$CPU" = "arm64" ] && echo "Apple Silicon" || echo "Intel" ): compilo solo per lui"
  swift build -c release
  BIN="$(swift build -c release --show-bin-path)/EQPec"
fi
lipo -info "$BIN"

# 4) App, driver audio e dmg (come la versione pubblicata)
say "Creazione di EQPec.app e del dmg"
APP=dist/EQPec.app
rm -rf dist && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/EQPec"
strip -x "$APP/Contents/MacOS/EQPec"
cp -R Resources/* "$APP/Contents/Resources/"
scripts/make_driver.sh
mkdir -p dist/drv && mv dist/EQPec.driver dist/drv/
cp -R dist/drv/EQPec.driver "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>EQPec</string>
  <key>CFBundleDisplayName</key><string>EQPec</string>
  <key>CFBundleIdentifier</key><string>it.eqpec.nativo</string>
  <key>CFBundleExecutable</key><string>EQPec</string>
  <key>CFBundleIconFile</key><string>EQPec</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VER</string>
  <key>CFBundleVersion</key><string>$VER</string>
  <key>LSMinimumSystemVersion</key><string>11.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSAppleEventsUsageDescription</key><string>Segui la musica legge solo il genere del brano in ascolto in Musica.</string>
  <key>NSMicrophoneUsageDescription</key><string>EQPec ascolta l'audio del ponte audio per equalizzarlo. Non registra niente.</string>
</dict></plist>
PLIST
codesign --force --deep --sign - "$APP"
codesign --verify "$APP"
mkdir -p dist/dmg && cp -R "$APP" dist/dmg/ && ln -s /Applications dist/dmg/Applicazioni
cp scripts/Disinstalla_driver_EQPec.command dist/dmg/
chmod +x dist/dmg/Disinstalla_driver_EQPec.command
hdiutil create -volname "EQPec $VER" -srcfolder dist/dmg -ov -format UDZO "dist/EQPec-$VER.dmg" >/dev/null

say "FATTO"
echo "App:  $PWD/$APP"
echo "dmg:  $PWD/dist/EQPec-$VER.dmg"
[ -z "${CI:-}" ] && open dist 2>/dev/null || true
