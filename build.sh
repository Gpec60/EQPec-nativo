#!/bin/bash
# Tersite: compila l'app sul Mac (macOS 11 o successivi). E' separata da Tales e non lo tocca.
#   ./build.sh              compila in dist/Tersite.app
#   ./build.sh --installa   compila, mette Tersite in Applicazioni e lo apre
set -euo pipefail
cd "$(dirname "$0")"
say() { printf '\n== %s\n' "$*"; }
if ! xcrun --find swift >/dev/null 2>&1; then echo "Mancano gli Strumenti da riga di comando di Apple: premi Installa e poi riscrivi il comando."; xcode-select --install || true; exit 1; fi
VER=$(grep 'let versione' Sources/Tersite/main.swift | sed 's/.*"\(.*\)".*/\1/')
say "Tersite $VER: compilo (qualche minuto la prima volta)"
swift build -c release
BIN="$(swift build -c release --show-bin-path)/Tersite"
APP=dist/Tersite.app
rm -rf dist && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Tersite"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Tersite</string>
  <key>CFBundleDisplayName</key><string>Tersite</string>
  <key>CFBundleIdentifier</key><string>it.eqpec.tersite</string>
  <key>CFBundleExecutable</key><string>Tersite</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VER</string>
  <key>CFBundleVersion</key><string>$VER</string>
  <key>LSMinimumSystemVersion</key><string>11.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSMicrophoneUsageDescription</key><string>Tersite ascolta la stanza o la macchina solo quando premi Registra. La registrazione resta su questo Mac e si cancella quando esci.</string>
</dict></plist>
PLIST
codesign --force --sign - "$APP" && codesign --verify "$APP"
if [ "${1:-}" != "--installa" ]; then say "FATTO: $PWD/$APP"; exit 0; fi
DEST=/Applications/Tersite.app
if pgrep -x Tersite >/dev/null; then
  osascript -e 'tell application id "it.eqpec.tersite" to quit' >/dev/null 2>&1 || true
  for _ in $(seq 1 20); do pgrep -x Tersite >/dev/null || break; sleep 1; done
  if pgrep -x Tersite >/dev/null; then echo "Tersite e' ancora aperto: chiudilo e riscrivi il comando. Non ho cambiato niente."; exit 1; fi
fi
rm -rf "$DEST" && ditto "$APP" "$DEST"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$DEST" >/dev/null 2>&1 || true
for _ in 1 2 3 4 5; do if open "$DEST" 2>/dev/null; then say "FATTO: Tersite $VER e' installato e aperto"; exit 0; fi; sleep 2; done
say "FATTO: Tersite $VER e' installato. Aprilo tu da Applicazioni."
