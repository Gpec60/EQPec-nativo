#!/bin/bash
# Crea EQPec.app (binario universale Intel + Apple Silicon) e EQPec-<versione>.dmg
set -euo pipefail
cd "$(dirname "$0")/.."
VER=$(grep 'let appVersion' Sources/EQPec/App.swift | sed 's/.*"\(.*\)".*/\1/')
swift build -c release --arch arm64 --arch x86_64
BIN=.build/apple/Products/Release/EQPec
lipo -info "$BIN"
APP=dist/EQPec.app
rm -rf dist && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/EQPec"
strip -x "$APP/Contents/MacOS/EQPec"   # 0.13.12: niente nomi di cartelle e simboli di compilazione dentro il programma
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
codesign --verify --verbose "$APP"
mkdir -p dist/dmg && cp -R "$APP" dist/dmg/ && ln -s /Applications dist/dmg/Applicazioni
cp scripts/Disinstalla_driver_EQPec.command dist/dmg/
chmod +x dist/dmg/Disinstalla_driver_EQPec.command
cat > "dist/dmg/LEGGIMI - se macOS blocca EQPec.txt" <<'TXT'
EQPEC - SE macOS DICE "POTREBBE CONTENERE MALWARE" O "SPOSTALO NEL CESTINO"

Succede perche' EQPec non e' firmata da Apple (serve un abbonamento che non ho).
Non e' un virus e non e' danneggiata. Si sblocca una volta sola.

1) Trascina EQPec nella cartella Applicazioni (a fianco, in questa finestra).

2) Scegli UN modo:

   MODO A - Impostazioni di Sistema (macOS 13, 14, 15)
   - Apri EQPec dalle Applicazioni. Compare l'avviso: premi "Fine" (NON "Sposta nel Cestino").
   - Apri Impostazioni di Sistema > Privacy e sicurezza.
   - Scorri in basso fino a "EQPec e' stata bloccata": premi "Apri comunque".
   - Scrivi la password del Mac e premi "Apri".

   MODO B - Preferenze di Sistema (macOS 11 e 12)
   - Nelle Applicazioni, tasto destro (o Ctrl + clic) su EQPec > Apri > Apri.

   MODO C - Terminale (funziona su tutti)
   - Apri Terminale, incolla questa riga e premi Invio:
        xattr -cr /Applications/EQPec.app
   - Poi apri EQPec normalmente.

3) La prima volta macOS chiede il permesso Microfono: concedilo (EQPec ascolta solo
   l'audio del ponte per equalizzarlo, non registra niente).

Per disinstallare il driver audio: doppio clic su "Disinstalla_driver_EQPec.command".
TXT
hdiutil create -volname "EQPec $VER" -srcfolder dist/dmg -ov -format UDZO "dist/EQPec-$VER.dmg"
echo "dist/EQPec-$VER.dmg"
