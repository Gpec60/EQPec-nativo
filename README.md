# EQPec nativo

Equalizzatore per macOS 11 (Big Sur) e successivi, Intel e Apple Silicon.
Interfaccia in Swift/AppKit, motore audio in C++ (`Sources/EQCore`), riutilizzabile in futuro su Windows, Linux, DACsim e hardware.

## Come funziona
- L'audio del Mac va su **BlackHole 2ch** (EQPec lo imposta da solo all'avvio e rimette la tua uscita quando esci).
- EQPec crea un dispositivo aggregato privato (BlackHole + uscita scelta) con correzione della deriva di clock fatta da Core Audio: un solo callback audio, niente code, niente lock o allocazioni nel thread audio.
- EQ: 31 bande (1/3 di ottava) + profilo parametrico (preset o cuffia AutoEQ, fino a 20 filtri) + Livello. Acceso/Spento con dissolvenza di 15 ms (Spento = suono originale).
- Uscita automatica: quando colleghi un DAC/cuffie USB o Bluetooth, EQPec passa lì; se lo scolleghi torna alle casse del Mac.
- Preset compatibili con EQPec Python (`name`, `preamp_db`, `bands`). Importa anche file AutoEQ / Equalizer APO (.txt).

## Build
GitHub Actions (`.github/workflows/build.yml`) crea `EQPec-<versione>.dmg`. In locale: `scripts/make_app.sh` (serve Xcode).

## Crediti
Profili cuffie: [AutoEQ](https://github.com/jaakkopasanen/AutoEq) di Jaakko Pasanen, licenza MIT (`Resources/AUTOEQ_LICENSE.txt`).
