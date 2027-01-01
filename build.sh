#!/bin/bash
# EQPec - compila l'app e crea il dmg sul Mac (macOS 11 Big Sur o successivi).
# Uso: apri Terminale nella cartella dei sorgenti e scrivi   ./build.sh
# Compila e installa da solo (chiude EQPec, lo sostituisce in Applicazioni, lo riapre):   ./build.sh --installa
# Scarica l'app gia' compilata da GitHub e la installa, senza compilare (Mac Intel):   ./build.sh --scarica
# Torna alla versione di prima, se quella nuova non va:   ./build.sh --torna-indietro
# Risultato: dist/EQPec.app e dist/EQPec-<versione>.dmg
set -euo pipefail
cd "$(dirname "$0")"

say() { printf '\n== %s\n' "$*"; }

DEST=/Applications/EQPec.app
OLD="$PWD/.precedente/EQPec.app"

# chiude EQPec come fa il menu Esci (cosi' rimette a posto uscita e volume). Mai a forza.
close_app() {
  pgrep -x EQPec >/dev/null || return 0
  echo "  chiudo EQPec (se ti chiede qualcosa, rispondi nella sua finestra)"
  osascript -e 'with timeout of 5 seconds' -e 'tell application id "it.eqpec.nativo" to quit' -e 'end timeout' >/dev/null 2>&1 || true
  for _ in $(seq 1 60); do pgrep -x EQPec >/dev/null || return 0; sleep 1; done
  return 1
}

# riapre EQPec. Appena sostituita, macOS puo' ricordare ancora quella tolta (errore -10827): si aggiorna il suo elenco e si riprova
open_app() {
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$DEST" >/dev/null 2>&1 || true
  for _ in 1 2 3 4 5; do open "$DEST" 2>/dev/null && return 0; sleep 2; done
  echo "  EQPec e' installato, ma non si e' riaperto da solo: aprilo tu da Applicazioni."
}

# mette l'app $1 in Applicazioni; quella di prima, se c'e', va in $2
put_app() {
  if ! close_app; then echo "  EQPec e' ancora aperto: chiudilo tu e riscrivi il comando. Non ho cambiato niente."; exit 1; fi
  if [ ! -w /Applications ] || { [ -e "$DEST" ] && [ ! -w "$DEST" ]; }; then
    echo "  Non ho il permesso di scrivere in Applicazioni: trascina l'app a mano dalla finestra che si apre."
    open "$(dirname "$1")"; exit 1
  fi
  rm -rf "$DEST.nuova"
  ditto "$1" "$DEST.nuova"
  codesign --verify "$DEST.nuova"
  if [ -e "$DEST" ]; then
    mkdir -p "$(dirname "$2")"; rm -rf "$2"; ditto "$DEST" "$2"; rm -rf "$DEST"
  fi
  mv "$DEST.nuova" "$DEST"
  [ -x "$DEST/Contents/MacOS/EQPec" ] || { echo "  L'app installata e' incompleta: scrivi ./build.sh --torna-indietro"; exit 1; }
  open_app
}

if [ "${1:-}" = "--torna-indietro" ]; then
  [ -d "$OLD" ] || { echo "Non c'e' una versione di prima da rimettere."; exit 1; }
  say "Rimetto la versione di prima"
  T=$(mktemp -d); ditto "$OLD" "$T/EQPec.app"
  put_app "$T/EQPec.app" "$OLD"
  rm -rf "$T"
  say "FATTO: riaperto EQPec $(defaults read "$DEST/Contents/Info" CFBundleShortVersionString)"
  exit 0
fi

if [ "${1:-}" = "--scarica" ]; then
  if [ "$(uname -m)" != "x86_64" ] || [ "$(sysctl -n sysctl.proc_translated 2>/dev/null || true)" = "1" ]; then echo "L'app pronta e' per Mac Intel: su questo Mac usa ./build.sh --installa"; exit 1; fi
  URL=https://github.com/Gpec60/EQPec-nativo/releases/download/prova
  say "Scarico l'app pronta"
  T=$(mktemp -d)
  curl -fsSL "$URL/EQPec.txt" -o "$T/EQPec.txt" || { echo "Non riesco a scaricare (internet, o la versione si sta ancora preparando). Non ho cambiato niente."; exit 1; }
  NEW=$(sed -n 1p "$T/EQPec.txt"); SUM=$(sed -n 2p "$T/EQPec.txt")
  HAVE=$(defaults read "$DEST/Contents/Info" CFBundleShortVersionString 2>/dev/null || echo nessuna)
  echo "  installata: $HAVE   pronta: $NEW"
  curl -fL --progress-bar "$URL/EQPec.zip" -o "$T/EQPec.zip" || { echo "Scaricamento interrotto. Non ho cambiato niente."; exit 1; }
  [ "$(shasum -a 256 "$T/EQPec.zip" | cut -d' ' -f1)" = "$SUM" ] || { echo "Il file scaricato non corrisponde a quello pubblicato. Non ho cambiato niente: riprova fra un minuto."; exit 1; }
  ditto -x -k "$T/EQPec.zip" "$T"
  codesign --verify "$T/EQPec.app"
  put_app "$T/EQPec.app" "$OLD"
  rm -rf "$T"
  say "FATTO: EQPec $NEW e' installato e aperto"
  echo "Se non va bene:  ./build.sh --torna-indietro"
  exit 0
fi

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
if [ "${1:-}" != "--senza-prove" ] && [ "${1:-}" != "--installa" ]; then
  say "Prove del motore audio"
  T=$(mktemp -d)
  for t in core studio filters native impianto protect solo colore dac timbre analog dr bitperfect dacan famosi match sapori room universo stress tersite guard; do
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
if [ "${1:-}" = "--installa" ]; then
  say "Installo EQPec $VER"
  put_app "$APP" "$OLD"
  say "FATTO: EQPec $VER e' installato e aperto"
  echo "Se non va bene:  ./build.sh --torna-indietro"
  exit 0
fi
mkdir -p dist/dmg && cp -R "$APP" dist/dmg/ && ln -s /Applications dist/dmg/Applicazioni
cp scripts/Disinstalla_driver_EQPec.command dist/dmg/
chmod +x dist/dmg/Disinstalla_driver_EQPec.command
hdiutil create -volname "EQPec $VER" -srcfolder dist/dmg -ov -format UDZO "dist/EQPec-$VER.dmg" >/dev/null

say "FATTO"
echo "App:  $PWD/$APP"
echo "dmg:  $PWD/dist/EQPec-$VER.dmg"
[ -z "${CI:-}" ] && open dist 2>/dev/null || true
