import Accelerate
import AppKit
import AVFoundation
import CoreAudio
import EQCore

let appVersion = "0.50.4"

final class AppController: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    let audio = AudioEngine()
    lazy var vol = VolumeLink(audio: audio)
    let catalog = HeadphoneCatalog()
    var window: NSWindow!
    var watcher: SystemWatcher?
    var statusItem: NSStatusItem?
    let d = UserDefaults.standard
    let fft = Spectrum()

    // stato: l'impostazione in uso (cur) e le due memorie A e B
    var cur = Setup()
    var slots = [Setup(), Setup()]
    var active = 0
    var slotOf = -1   // 0.36.4 la memoria (A o B) a cui appartengono adesso Demiurgo e Supervisore
    var bypass = false
    var powered = true
    /// 0.46.0 spento a volume pari: con un DAC che il Mac non sa regolare la musica passa com'e', ma il volume lo tiene ancora Tales
    var offHold = false
    /// l'uscita non ha volume regolabile e il Mac e' sotto il massimo: senza Tales suonerebbe molto piu' forte
    var needsHold: Bool {
        guard audio.running, let o = audio.output, !o.volumeSettable else { return false }
        return vol.shown < 0.97
    }
    var outputUID: String?
    var knownOutputs = Set<String>()
    var quitting = false
    var lastCallbacks: UInt = 0
    var silentTicks = 0
    var errorText: String?
    var restartPending = false
    var startedAtLogin = false

    // viste
    let graph = GraphView()
    let sliders = SlidersView()
    let dial = DialView()
    let meters = MeterView()
    let pillA = PillButton("A"), pillB = PillButton("B"), pillBypass = PillButton("Bypass"), pillOn = PillButton("Acceso", style: 1)
    let outputPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    let latencyLabel = label("", 13, Theme.ink)
    let latencyDetail = label("", 9, Theme.inkDim)
    let presetPopup = NSPopUpButton(frame: .zero, pullsDown: true)
    let search = NSSearchField()
    let statusDot = label("●", 11, Theme.amber)
    let statusLabel = label("Avvio…", 12, Theme.ink)
    let limiterLabel = label("limitatore: fermo", 11, Theme.dim)
    let limiterBox = GainReductionView()
    let clipLabel = label("nessun clip", 11, Theme.dim)
    let peakLabel = label("", 11, Theme.dim)
    let latencyPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    // 0.13.0 frequenza: 0 come l'uscita, 1 nativa (segue il brano), 2... frequenza fissa
    let ratePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    static let fixedRates: [Double] = [44100, 48000, 88200, 96000, 176400, 192000]
    static let rateChoices = ["Frequenza: come l'uscita", "Frequenza: nativa"] + fixedRates.map { "Frequenza: " + khzText($0) }
    var rateMode: Int { max(0, min(Self.rateChoices.count - 1, d.integer(forKey: "rateMode"))) }
    var trackRate = 0.0, lastNativeWant: Double?
    var emptyAbove: Double?   // Confronto: sopra questa frequenza il brano e' quasi vuoto
    // 0.13.1 cosa entra davvero (dal segnale del ponte): bit stimati e contenuto sopra 22 kHz
    var inBitsHist: [Int] = [], inBits = -1, inHF = -200.0
    static func khzText(_ r: Double) -> String {
        let k = r / 1000
        return (k.truncatingRemainder(dividingBy: 1) == 0 ? String(format: "%.0f kHz", k) : String(format: "%.1f kHz", k)).replacingOccurrences(of: ".", with: ",")
    }
    /// la frequenza da chiedere all'uscita (nil = come l'avevamo trovata)
    func desiredRate() -> Double? {
        switch rateMode {
        case 0: return nil
        case 1: if trackRate > 0 { lastNativeWant = trackRate }; return lastNativeWant
        default: return Self.fixedRates[rateMode - 2]
        }
    }
    /// Nativa. 0.49.9 mai mentre suona: cambiare frequenza riavvia l'uscita e la musica staccava. Il brano nuovo continua alla frequenza
    /// di prima (converte macOS) e l'uscita passa alla sua solo a musica ferma: nessun brano in Musica e 3 secondi di silenzio vero
    func nativeCheck() {
        guard rateMode == 1, powered || offHold, audio.running, let out = audio.output, !out.isBluetooth else { nativeQuiet = nil; return }
        if trackRate > 0 { nativePending = trackRate }
        guard nowPlaying.isEmpty, silentTicks > 4 else { nativeQuiet = nil; return }
        guard let q = nativeQuiet else { nativeQuiet = Date(); return }
        guard Date().timeIntervalSince(q) >= 3, nativePending > 0 else { return }
        var rg = out.rateRanges
        let tgt = rg.isEmpty ? audio.sampleRate : eqc_pick_rate(nativePending, &rg, Int32(rg.count / 2), audio.sampleRate)
        let key = out.uid + " \(Int(nativePending))"
        if abs(tgt - audio.sampleRate) <= 1 {
            if abs(tgt - nativePending) > 1 && nativeNoted != key {   // il DAC non ha quella frequenza: si scrive una volta quali accetta
                nativeNoted = key
                Log.write("nativa: \(out.name) non ha \(Self.khzText(nativePending)), resta a \(Self.khzText(tgt)). Accetta: \(rg)")
            }
            return
        }
        // 0.37.1 al massimo 2 volte per brano-frequenza: niente riavvii a ripetizione
        if nativeKey != key { nativeKey = key; nativeTries = 0 }
        guard nativeTries < 2, !restartPending, Date().timeIntervalSince(nativeAt) > 5 else { return }
        nativeTries += 1; nativeAt = Date(); lastNativeWant = nativePending
        scheduleRestart("musica ferma, ultimo brano a \(Self.khzText(nativePending)): uscita a \(Self.khzText(tgt)), prova \(nativeTries)", short: Self.rateWhy, wait: 0.05)
    }
    var nativePending = 0.0, nativeQuiet: Date?
    var nativeKey = "", nativeNoted = "", nativeTries = 0, nativeAt = Date.distantPast
    /// 0.37.1 perche' l'uscita non e' alla frequenza del brano ("" = lo e', o non e' su nativa)
    func nativeWhy() -> String {
        guard rateMode == 1, audio.running, trackRate > 0, abs(trackRate - audio.sampleRate) > 1 else { return "" }
        guard let out = audio.output, !out.isBluetooth else { return "" }
        let rg = out.rateRanges
        var ok = false
        for i in stride(from: 0, to: rg.count - 1, by: 2) where trackRate >= rg[i] - 1 && trackRate <= rg[i + 1] + 1 { ok = true }
        return ok ? "l'uscita cambia quando metti in pausa" : "l'uscita non ha \(Self.khzText(trackRate))"
    }
    // 0.13.1 comandi dell'app Musica
    func musicCommand(_ c: String) {
        var err: NSDictionary?
        NSAppleScript(source: "with timeout of 4 seconds\ntell application \"Music\" to \(c)\nend timeout")?.executeAndReturnError(&err)
        if let e = err { Log.write("Musica: \(c) non riuscito \(e)"); flash("Musica non risponde: serve il permesso Automazione (Preferenze di Sistema › Sicurezza e Privacy › Privacy › Automazione)") }
        genreTicks = 0   // il titolo si aggiorna subito
    }
    /// 0.37.0 un video in pausa non conta, se intanto suona qualcos'altro
    var otherShown: Bool { other.active && (other.playing || outPeakHold <= 0.003) }
    @objc func musicPrev() { if nowPlaying.isEmpty && otherShown { other.send(5); genreTicks = 0 } else { musicCommand("previous track") } }
    @objc func musicPlayPause() { if nowPlaying.isEmpty && otherShown { other.send(2); genreTicks = 0 } else { musicCommand("playpause") } }
    @objc func musicNext() { if nowPlaying.isEmpty && otherShown { other.send(4); genreTicks = 0 } else { musicCommand("next track") } }
    /// 0.18.1 dal primo brano del disco scelto in Musica (o di quello che suona)
    @objc func musicAlbumStart() {
        let src = """
        tell application "Music"
            set t to missing value
            try
                set s to selection as list
                if (count of s) > 0 then set t to item 1 of s
            end try
            if t is missing value then
                try
                    set t to current track
                end try
            end if
            if t is missing value then return "NESSUNO"
            set a to album of t
            set aa to album artist of t
            set best to missing value
            set bd to 999
            set bn to 9999
            repeat with x in (every track of library playlist 1 whose album is a)
                if aa is "" or album artist of x is aa then
                    set dn to disc number of x
                    if dn is 0 then set dn to 1
                    set tn to track number of x
                    if dn < bd or (dn = bd and tn < bn) then
                        set best to contents of x
                        set bd to dn
                        set bn to tn
                    end if
                end if
            end repeat
            if best is missing value then return "FUORI:" & a
            play best
            return "OK:" & a
        end tell
        """
        var err: NSDictionary?
        let res = NSAppleScript(source: src)?.executeAndReturnError(&err).stringValue ?? ""
        genreTicks = 0
        if let e = err { Log.write("Musica: inizio disco non riuscito \(e)"); flash("Musica non risponde: serve il permesso Automazione (Preferenze di Sistema › Sicurezza e Privacy › Privacy › Automazione)"); return }
        if res == "NESSUNO" { flash("In Musica non c'è un disco scelto né un brano che suona") }
        else if res.hasPrefix("FUORI:") { flash("«\(res.dropFirst(6))» non è nella libreria di Musica: aggiungilo alla libreria (+) e riprova") }
        else if res.hasPrefix("OK:") { flash("Dall'inizio del disco: «\(res.dropFirst(3))»") }
    }

    @objc func ratePicked(_ s: NSPopUpButton) {
        d.set(s.indexOfSelectedItem, forKey: "rateMode")
        Log.write("frequenza: \(Self.rateChoices[rateMode])")
        if powered || offHold { startAudio() }
    }
    /// "256 kbps" se si sa, "circa 850 kbps" se e' la media stimata del Lossless
    func kbpsText() -> String {
        if trackKbps > 0 { return String(format: "%.0f kbps", trackKbps) }
        guard trackCodec == "ALAC", kbpsN >= 5 else { return "" }
        return String(format: "circa %.0f kbps", (kbpsSum / kbpsN / 50).rounded() * 50)
    }
    /// 0.36.5 il Lossless non ha un bitrate fisso e Musica non lo dice: si calcola quanto occuperebbe la musica che entra, e si fa la media del brano
    func tickKbps() {
        guard trackCodec == "ALAC", trackBits >= 16, trackKbps <= 0, trackRate > 0, audio.running, !nowPlaying.isEmpty else { return }
        let st = audio.recentStereo(8192)
        let k = eqc_lossless_kbps(st.inL, st.inR, 8192, Int32(trackBits), trackRate)
        if k > 0 { kbpsSum += k; kbpsN += 1 }
    }
    /// testo per la barra in basso: "brano 96 kHz → uscita 96 kHz · 24 bit"
    /// 0.50.2 la riga in basso ci sta sempre: se e' lunga toglie prima i kbps, poi la spiegazione fra parentesi dopo l'uscita, poi i pezzi in coda. Il testo intero resta nel riquadro del mouse
    static func fitStatus(_ s: String) -> String {
        let limit = 160   // nella foto del 1 gennaio ce ne stavano circa 172
        if s.count <= limit { return s }
        var t = s
        for pat in [" · circa [0-9]+ kbps", " \\((l'uscita|scelta|Bluetooth)[^)]*\\)", " · orologio[^·]*", " · Laboratorio:.*$"] {
            t = t.replacingOccurrences(of: pat, with: "", options: .regularExpression)
            if t.count <= limit { return t }
        }
        while t.count > limit, let r = t.range(of: " · ", options: .backwards) { t = String(t[..<r.lowerBound]) }
        return t
    }
    func rateText() -> (String, String) {
        let o = Self.khzText(audio.sampleRate)
        let outB = audio.outBits > 0 ? " · \(audio.outBits) bit\(audio.outFloat ? " float" : "")" : ""
        let bt = audio.output?.isBluetooth ?? false
        // ingresso: quello che Musica manda nel ponte (frequenza del ponte; bit letti dal segnale)
        var inB: String
        switch inBits {
        case 16, 24: inB = " · \(inBits) bit"
        case 0: inB = " · bit ?"
        default: inB = ""
        }
        if trackBits > 0 { inB = " · \(trackBits) bit" }   // 0.13.6 dal registro di Musica: il formato vero del brano
        let hi = inHF > -70 && trackBits == 0 ? " · alta risoluzione" : ""
        let src = trackRate > 0 ? "brano " + (trackCodec.isEmpty ? "" : trackCodec + " ") + Self.khzText(trackRate) : "ingresso \(o)"
        let kb = trackRate > 0 ? kbpsText() : ""
        let nw = nativeWhy()
        let mode: String = bt ? " (Bluetooth)" : rateMode > 1 ? " (scelta)" : nw.isEmpty ? "" : " (\(nw))"
        let text = "\(src)\(inB)\(kb.isEmpty ? "" : " · " + kb)\(hi) → \(audio.output?.name ?? "uscita") \(o)\(outB)" + mode + (audio.trimDb < 0 ? String(format: " · massimo %.0f dB", audio.trimDb) : "")   // 0.43.2 si vede dove suona
        var why = "Ingresso = quello che Musica manda a EQPec: la frequenza è quella del ponte (\(o)), i bit sono letti dal segnale. "
        switch inBits {
        case 16, 24: why += "Il segnale è a \(inBits) bit esatti: arriva senza conversioni, uscita uguale all'ingresso. "
        case 0: why += String(format: "Bit ?: solo il %.0f%% dei campioni sta sulla griglia a 16 bit e il %.0f%% su quella a 24 (ne servono almeno 90%%). ", inGrid.0 * 100, inGrid.1 * 100) + "Il segnale non sta su una griglia di 16 o 24 bit. Succede con lo streaming normale (AAC compresso: non ha bit fissi, è normale), oppure con Lossless se il volume di Musica non è al massimo o è acceso Controllo volume (Sound Check). "
        default: break
        }
        if trackFromLog { why += "Il formato del brano (\(trackCodec.isEmpty ? "" : trackCodec + " ")\(Self.khzText(trackRate))\(trackBits > 0 ? " · \(trackBits) bit" : "")) viene dal registro di sistema di Musica. Attenzione: Musica sul Mac non cambia da sola la frequenza dell'uscita, converte tutto alla frequenza del dispositivo: perché il brano arrivi senza conversioni scegli «Frequenza: nativa». " }
        else if trackRate <= 0 { why += musicFmt.failed.isEmpty ? "Formato del brano non ancora noto: Musica lo scrive nel suo registro quando parte un brano (serve Lossless acceso in Musica). " : "Il registro di Musica non si legge (\(musicFmt.failed)): serve un utente amministratore. " }
        why += bt ? "Il Bluetooth decide da solo frequenza e bit." : rateMode == 0 ? "Scegli «nativa» perché l'uscita segua il brano quando Musica ne dice la frequenza."
            : "L'uscita usa la stessa frequenza dell'ingresso e il massimo dei bit (un brano a 16 bit ci entra identico)."
        return (text, why)
    }

    let bandsPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    let qPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    let loginCheck = NSButton(checkboxWithTitle: "Apri al login", target: nil, action: nil)
    static let qChoices: [(String, Double)] = [("Q 0.7 · molto largo", 0.7), ("Q 1.0 · largo", 1.0), ("Q 1.4 · medio", 1.4),
                                               ("Q 2.0", 2.0), ("Q 3.0 · stretto", 3.0), ("Q 4.3 · una banda", 4.3)]
    let volSlider = NSSlider(value: 1, minValue: 0, maxValue: 1, target: nil, action: nil)
    let dspPanel = DSPPanel(frame: NSRect(x: 0, y: 0, width: 768, height: 490))
    let dspScroll = NSScrollView()
    let tabSeg = NSSegmentedControl(labels: tabGroups.map { $0.title }, trackingMode: .selectOne, target: nil, action: nil)
    let subSeg = NSSegmentedControl(labels: ["Bande", "Filtri"], trackingMode: .selectOne, target: nil, action: nil)   // 0.21.0 pagine dentro la scheda
    var curTab = 7
    let frontPanel = FrontPanel(frame: .zero)   // 0.22.0 la scheda Ascolto
    var frontAcc = 0.0, frontKey = ""
    weak var pageView: NSView?
    let colorePage = ColorePage(frame: .zero), colorProbe = ColorProbe()   // 0.24.0
    let pultecPanel = FlippedView(frame: NSRect(x: 0, y: 0, width: 768, height: 480))
    var pultecKnobs: [FrontKnob] = []
    var scr = ScreenData(), scrTrack = "\u{1}", scrDistAt = Date.distantPast, scrHarmKey = ""   // 0.25.0 schermi
    var scrPkIn: Float = 0, scrPkOut: Float = 0, scrTicks = 0, scrFast = 0, scrLim = 0.0, scrSilent = 0   // scrSilent: mezzi secondi di silenzio in ingresso
    var posClock = 0.0, posAt = Date.distantPast   // 0.25.0 il tempo del brano scorre da solo fra una lettura e l'altra
    let autoOkSeg = NSSegmentedControl(labels: ["Spento", "Questo brano", "Tutti i brani"], trackingMode: .selectOne, target: nil, action: nil)   // 0.49.6
    let handButton = NSButton(title: "", target: nil, action: nil)   // 0.49.4 ridai al Demiurgo
    let vivoPanel = FlippedView(frame: NSRect(x: 0, y: 0, width: 768, height: 480))   // 0.48.9 pagina Dal vivo
    let sysPanel = FlippedView(frame: NSRect(x: 0, y: 0, width: 768, height: 480))   // 0.23.0 pagina Audio del Mac
    var needleTimer: Timer?, needleAt = 0.0, dacShown = "", dacFrom = "", dacAt = Date.distantPast, filterShown = -1
    let colorPanel = ColorPanel(frame: NSRect(x: 0, y: 0, width: 768, height: 480))
    let spacePanel = DSPPanel(frame: NSRect(x: 0, y: 0, width: 768, height: 480))   // solo i gruppi Cuffia e Spazio
    let filtersPanel = FiltersPanel(frame: NSRect(x: 0, y: 0, width: 768, height: 480))
    let miniDSP = GroupMini("DSP"), miniFilt = GroupMini("Filtri"), miniSys = GroupMini("Impianto")
    let advisor = Advisor()
    let comparePanel = ComparePanel(frame: NSRect(x: 0, y: 0, width: 768, height: 480))
    let soloPanel = SoloPanel(frame: NSRect(x: 0, y: 0, width: 768, height: 480))   // 0.13.8
    let analysisPanel = AnalysisPanel(frame: NSRect(x: 0, y: 0, width: 768, height: 480))   // 0.15.0
    var anaTicks = 0, anaEngine: OpaquePointer?, anaLimSec = 0.0, lastHardAna: UInt = 0, anaHardSeen: UInt = 0
    var anaAuto = UserDefaults.standard.bool(forKey: "anaAuto")
    let cmp = CompareMeter()
    var cmpTicks = 0, lastHardDiag: UInt = 0
    var diagOn = false
    var inHold = 0.0, outHold2 = 0.0, meterTicks = 0
    var peakText = "IN\nOUT"
    var diagEngine: OpaquePointer?
    var diagHist: [Double] = []
    var advResult = Advisor.Result()
    var advAuto = UserDefaults.standard.bool(forKey: "advisorAuto")
    var advScene = UserDefaults.standard.integer(forKey: "advisorScene2")
    var advSaveTicks = 0
    var lastGenre = "", lastTrack = "", lastAlbum = ""
    // 0.13.6 formato del brano: AppleScript (file locali) o registro di Musica (anche streaming Lossless)
    let musicFmt = MusicFormat()
    var asRate = 0.0, trackStart = Date(), trackBits = 0, trackCodec = "", trackFromLog = false
    var asKbps = 0.0, trackKbps = 0.0, kbpsSum = 0.0, kbpsN = 0.0   // 0.36.5 bitrate: dichiarato, o media stimata per il Lossless
    let other = OtherPlayer()
    var musicFailLogged = false
    func updateTrackFormat() {
        if !musicFmt.failed.isEmpty && !musicFailLogged { musicFailLogged = true; Log.write("registro di Musica non leggibile: \(musicFmt.failed)") }
        var r = asRate, b = 0, c = "", fromLog = false
        if !nowPlaying.isEmpty, let i = musicFmt.info(trackStart: trackStart) {
            if r <= 0 { r = i.rate; fromLog = true }
            if abs(i.rate - r) < 1 { b = i.bits; c = MusicFormat.codecName(i.codec) + (i.lossless && !["ALAC", "FLAC"].contains(MusicFormat.codecName(i.codec)) ? " lossless" : "") }
        }
        if nowPlaying.isEmpty { r = 0 }
        if c != trackCodec || b != trackBits { kbpsSum = 0; kbpsN = 0 }
        trackBits = b; trackCodec = c; trackFromLog = fromLog
        let raw = nowPlaying.isEmpty ? "" : (musicFmt.info(trackStart: trackStart)?.codec ?? "")
        trackKbps = nowPlaying.isEmpty ? 0 : asKbps > 0 ? asKbps : c == "AAC" && raw == "qaac" ? 256 : 0   // lo streaming AAC di Apple Music e' a 256
        if r != trackRate { trackRate = r; if r > 0 { Log.write("brano a \(r) Hz" + (b > 0 ? ", \(b) bit" : "") + (c.isEmpty ? "" : " \(c)") + (fromLog ? " (dal registro di Musica)" : "")) } }
        nativeCheck()   // 0.37.1 a ogni lettura, non solo quando la frequenza cambia
    }
    var slNote = ""
    var lastPre = 0.0
    var tickCount2 = 0
    var paramProbe: OpaquePointer?
    let levelTotal = label("", 10, Theme.amber, align: .center)
    let spkPanel = SpeakersPanel(frame: NSRect(x: 0, y: 0, width: 768, height: 480))
    var dspGesture = false
    var undoStack: [Setup] = [], redoStack: [Setup] = []
    let drawCheck = NSButton(checkboxWithTitle: "Disegna", target: nil, action: nil)
    let dspSummary = label("DSP: tutti spenti", 11, Theme.dim)
    // 0.17.0 Supervisore
    var supScene = -1, supCand = -1, supCandN = 0, supBackoff = 0, supBackoffAt = -1000, supTicks = 0
    // 0.18.0 rapporto e giudizio del Supervisore
    var supDose: [String: Double] = [:]          // quanto ridurre uno scenario che esagera (1 = come il piano)
    var supSince: [String: Date] = [:]           // da quando il Supervisore ha acceso cosa
    var supWhy: [String: String] = [:]           // perche'
    var supBass: Double? = nil, supTreb: Double? = nil   // equilibrio misurato (dB rispetto al disco), mediato
    var supCorrAt: [String: Date] = [:]
    // 0.18.3 decisioni per brano: chi decide, quando ha deciso
    var supTrackKey = "\u{1}", supDecidedAt = Date(), supUncertain = false, supHow = ""
    var advLockKey = "\u{1}", advLockTargets: [UserFilter]? = nil, advLockAt = Date.distantPast
    var aiLockAt = Date()
    var pkAt0 = 0.0, pkKey = ""   // 0.35.0 picco piu' alto del brano, come se il Livello fosse 0
    var demiTone = "Niente", demiColor = "Armoniche", demiAir = false, demiWhy = "", demiKey = "\u{1}", demiScene = -1, demiAt = Date()   // 0.29.0 chi fa cosa
    var supDisc: (Double, Double)? = nil   // 0.20.0 bassi e alti del disco rispetto al tipico del genere
    let clockLabel = label("", 9, Theme.inkDim)
    var layoutTicks = 0
    let sceneSlider = NSSlider(value: 0, minValue: 0, maxValue: 4, target: nil, action: nil), sceneValue = label("", 11, Theme.dim)
    // 0.18.3 Diario del suono
    var diaryTicks = 0, diarySnaps: [(Date, Setup, [String: Any])] = [], diaryBackUntil: Date? = nil, diaryNow: (Setup, [String: Any])? = nil
    var dspLockKey = "\u{1}", dspLockAt = Date(), dspLockWant: [String: Double]? = nil, dspLockPrev: [String: Double]? = nil
    // 0.18.1 rialzi automatici: scala (1 = piena) che scende se la somma supera +6 dB o se il limitatore comprime
    var supBoostScale = 1.0
    var supRamping: Set<String> = []   // scenari che stanno ancora andando verso il piano (si giudicano quando arrivano)
    var autoTotalTicks = 0
    /// rialzo massimo dei filtri del Consigliere. 0.20.0 liberi anche col Supervisore (12 dB); scala giu' solo se la somma e' troppa o il limitatore comprime
    var supFilterCap: Double { (demiClean ? 4.0 : 12.0) * supBoostScale }
    var autoSumCap: Double { Self.autoSumMax }
    /// 0.35.2 per ogni cuffia la sua scelta: di serie solo la CMF, le altre seguono la misura per intero
    var airKey: String { "airHP_" + cur.profile.name }
    var airHP: Bool { d.object(forKey: airKey) as? Bool ?? cur.profile.name.uppercased().contains("CMF") }
    var airItem: NSMenuItem? = nil
    var hpMute = false
    static let autoSumMax = 9.0   // 0.20.0 somma massima dovuta agli automatismi (era 6)
    var supScratch: OpaquePointer? = nil         // motore di appoggio per le misure
    let dacPage = DacPage(frame: .zero)   // 0.30.0
    var roomKey = "", roomRate = 0.0, roomBusy = false, roomFail = false   // 0.38.0 Epidauro
    var roomInfo = eqc_room_info(rt60: 0, first_ms: 0, direct_db: 0, dist: 0)
    let roomQueue = DispatchQueue(label: "epidauro", qos: .userInitiated)
    var taste = TasteState()   // 0.39.0
    var cover = CoverState()   // 0.42.0
    var skyPaused = false      // 0.43.0
    var diaryState = DiaryState()   // 0.44.1
    var dioNow: [String]? = nil     // 0.45.5 i DSP proposti da Dioniso e approvati: valgono finche' resta acceso
    var autoDspKey = "\u{1}"         // 0.47.0 brano e genere per cui i DSP automatici sono gia' decisi
    var dioExtra = 0.0              // 0.45.3 dB che gli strati di Dioniso aggiungono oltre alla curva, misurati sulla musica
    var dioBase = 0.0               // 0.45.0 il Livello prima di Dioniso
    var lastMusic = ""         // 0.43.1
    /// 0.42.1 sganci: ogni volta che il suono si interrompe per un motivo che non e' un fermo dichiarato dal Mac (ultimi 30 minuti)
    var drops: [(at: Date, why: String)] = []
    var lastSkips: UInt = 0
    static let rateWhy = "cambio di frequenza"
    func dropNote(_ why: String) {
        Log.write("sgancio: " + why)
        if let l = drops.last, Date().timeIntervalSince(l.at) < 2 { return }   // lo stesso sgancio visto da due parti conta uno
        drops.append((Date(), why)); diaryEvent((why == Self.rateWhy ? "Pausa: " : "Sgancio: ") + why, who: "Audio")
    }
    func dropText() -> String {
        drops = drops.filter { Date().timeIntervalSince($0.at) < 1800 }
        // 0.49.7 il cambio di frequenza e' una pausa voluta: si conta a parte, «sganci» sono solo le interruzioni vere
        let f = DateFormatter(); f.dateFormat = "HH:mm"
        let real = drops.filter { $0.why != Self.rateWhy }, rate = drops.count - real.count
        var t = ""
        if let l = real.last { t += " · sganci: \(real.count) (\(f.string(from: l.at)), \(l.why))" }
        if rate > 0 { t += " · cambi di frequenza: \(rate)" }
        return t
    }
    var parWait = false, parTicks = 0   // 0.41.0
    /// 0.41.2 il Livello l'hai messo tu a mano: allora non lo muovo piu' (a Demiurgo spento), finche' non premi Adatta o cambi cuffia o preset
    var levelHand: Bool { get { d.bool(forKey: "levelHand") } set { d.set(newValue, forKey: "levelHand") } }
    // 0.41.1 da quanti secondi il suono e' fermo (Livello, bande, filtri, sapori, limitatore)
    var soundSig: [Double] = [], soundMovedAt = Date()
    var soundStill: Double { Date().timeIntervalSince(soundMovedAt) }
    func soundWatch() {
        var s: [Double] = [cur.level, limRed > 0.3 ? 1 : 0, bypass ? 1 : 0]
        s += cur.gains
        s += cur.advisor.map { $0.enabled ? $0.gain : 0 }
        for k in Supervisor.saporiKeys { s.append(d.double(forKey: k)) }
        for i in 0..<6 { s.append(d.double(forKey: "pal\(i)")) }
        if s != soundSig { soundSig = s; soundMovedAt = Date() }
    }
    var garaSeen = Date.distantPast   // 0.38.1
    var gara = GaraState(), garaSpec: [Double] = []   // 0.36.0
    var garaSaporiMode = false, garaL: [Float] = [], garaR: [Float] = []   // 0.37.0
    let garaSide = GaraCover(frame: .zero), garaMid = GaraCover(frame: .zero)
    var dacPgLens = false
    var dacOutItem: NSMenuItem? = nil
    var dacPgKey = "", dacPgBusy = false, dacPgName = "", dacPgOldName = ""
    var dacPgRep: eqc_dac_report? = nil, dacPgOld: eqc_dac_report? = nil
    var dacReport = eqc_dac_report(), dacReportKey = "", dacReportBusy = false
    lazy var supButton: NSButton = textButton("Supervisore: spento", Theme.dim, self, #selector(showSupervisor))
    let dspOffButton = NSButton(title: "Spegni tutte", target: nil, action: nil)
    var bandViews: [NSView] = []
    // 0.13.4 Bande: Cursori (31 bande) o Punti (pochi punti grandi)
    let pointsView = PointsView()
    let modeSeg = NSSegmentedControl(labels: ["Cursori", "Punti"], trackingMode: .selectOne, target: nil, action: nil)
    let pointsMore = NSPopUpButton(frame: .zero, pullsDown: true)
    var sliderOnly: [NSView] = [], pointsOnly: [NSView] = []
    let bandsNote = label("", 10, Theme.dim)
    // 0.18.0 cursori: Singolo o Morbido, gruppi, ritocco sul grafico
    let smoothSeg = NSSegmentedControl(labels: ["Singolo", "Morbido"], trackingMode: .selectOne, target: nil, action: nil)
    var groupButtons: [NSButton] = []
    var graphDragBase: [Double] = []
    var bandMode: Int { get { d.integer(forKey: "bandMode") } set { d.set(newValue, forKey: "bandMode") } }
    /// curva da seguire (dalla misura della cuffia importata), mostrata nel modo Punti se scelto
    var measureRef: [Double]? {
        guard d.bool(forKey: "showMeasureRef"), let a = d.array(forKey: "measureNeed") as? [Double], a.count == Measure.grid.count else { return nil }
        return a
    }
    var macVolume = 1.0
    var loadedIR = ""
    var slProfiles: [Int: Profile] = [:]
    var slFit: [Int: [Filter]] = [:]          // 0.16.0 Suona come dalle misure vere: differenza fra le due cuffie, trasformata in filtri
    var slFitOwn: [Int: String] = [:]         // per quale cuffia tua e' stata calcolata
    var lastLimLog = Date.distantPast
    var lastHoles: UInt = 0
    var lastGuards: UInt = 0
    var captureSaved = false
    var lastJumps: (UInt, UInt) = (0, 0)
    // moduli automatici
    var autoB = 0.0, autoT = 0.0, autoLB: Double?, autoLT: Double?
    var tiltB = 0.0, tiltT = 0.0, tiltWant = (0.0, 0.0), genre = "", genreTicks = 0
    var sentAuto = (0.0, 0.0)
    /// Brano in riproduzione in Musica: "titolo, artista, genere" separati da tabulazioni (vuoto se Musica e' chiusa o ferma).
    lazy var musicScript = NSAppleScript(source: """
        if application "Music" is running then
            with timeout of 2 seconds
            tell application "Music"
                if player state is playing then
                    set t to current track
                    set sr to 0
                    try
                        set sr to sample rate of t
                    end try
                    set br to 0
                    try
                        set br to bit rate of t
                    end try
                    set pp to 0
                    set du to 0
                    try
                        set pp to ((player position) * 1000 as integer)
                        set du to ((duration of t) as integer)
                    end try
                    return (name of t) & tab & (artist of t) & tab & (genre of t) & tab & (album of t) & tab & (sr as text) & tab & (pp as text) & tab & (du as text) & tab & (br as text)
                end if
            end tell
            end timeout
        end if
        return ""
        """)
    var nowPlaying = "", musicErr = false, musicErrCode = 0, trackPos = 0, trackLen = 0   // 0.22.1 posizione e durata, in secondi
    let trackLabel = MarqueeLabel()
    let limPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    static let limChoices = ["Limitatore spento", "Morbido (soft knee)", "True-peak (trasparente)", "Valvolare", "Nastro",
                             "Lento (classica)", "Denso (più forte)", "Notte (piano)"]
    static let limInfo = ["Nessuna protezione: oltre 0 dB il suono si taglia (clip).",
                          "Morbido: sopra la soglia abbassa i picchi con una curva dolce (soft knee), senza colore.",
                          "True-peak: guarda avanti 4 ms e anche fra un campione e l'altro. Il più pulito.",
                          "Valvolare: sopra la soglia arrotonda come una valvola (un po' di calore).",
                          "Nastro: imita un registratore a nastro analogico. Sopra la soglia schiaccia i picchi in modo dolce e simmetrico: un leggero colore, non del tutto pulito.",
                          "Lento: come True-peak (pulito, guarda avanti), ma risale in 1,5 s: nessun «respiro» del volume. Per classica, jazz, acustica.",
                          "Denso: come True-peak (pulito), ma risale in fretta (60 ms): suono più pieno e forte. Per rock, pop, elettronica.",
                          "Notte: prima abbassa piano le parti forti (3:1, fino a −12 dB), poi ferma i picchi come True-peak. Esplosioni e forti meno forti, voci chiare: per ascoltare piano."]
    let thrSlider = NSSlider(value: -1, minValue: -12, maxValue: -1, target: nil, action: nil)
    let thrLabel = label("", 11, Theme.dim, align: .right)
    let driverButton = NSButton(title: "", target: nil, action: nil)
    let volLabel = label("", 11, Theme.dim, align: .right)
    var searchResults: [HeadphoneCatalog.Entry] = []
    let hpLabel = label("", 10)
    let toneSliders = (0..<4).map { _ in NSSlider(value: 0, minValue: -6, maxValue: 6, target: nil, action: nil) }   // 0.48.3 bassi, presenza, alti della cuffia
    let toneValues = (0..<4).map { _ in label("", 11, Theme.ink) }
    let hpName2 = label("", 12, Theme.ink), volSlider2 = NSSlider(value: 1, minValue: 0, maxValue: 1, target: nil, action: nil), volLabel2 = label("", 11, Theme.ink)
    static let latencyChoices: [(String, UInt32)] = [("Basso", 128), ("Normale", 256), ("Sicuro", 512)]

    // MARK: avvio

    func applicationDidFinishLaunching(_ n: Notification) {
        startedAtLogin = CommandLine.arguments.contains("--login")
        if let i = CommandLine.arguments.firstIndex(of: "--snapshot") {   // prova automatica: foto delle schede, senza audio
            let dir = i + 1 < CommandLine.arguments.count ? CommandLine.arguments[i + 1] : "/tmp/eqpec-shots"
            snapshot(dir); return
        }
        if let i = CommandLine.arguments.firstIndex(of: "--snapshot018") {   // 0.18.0 foto delle novita' e controllo delle sovrapposizioni
            snapshot018(i + 1 < CommandLine.arguments.count ? CommandLine.arguments[i + 1] : "/tmp/eqpec-018"); return
        }
        loadState()
        buildMenu()
        buildWindow()
        buildStatusItem()
        musicFmt.onChange = { [weak self] in self?.updateTrackFormat() }
        musicFmt.start()
        applySetup()
        DACPanel.shared.onApply = { [weak self] in self?.refreshCurve() }
        DACPanel.shared.attach(audio.dsp)
        DACPanel.shared.rateProvider = { [weak self] in self?.audio.sampleRate ?? 48000 }   // 0.18.0 analizzatore
        audio.onRestartNeeded = { [weak self] why in self?.scheduleRestart(why) }
        audio.onNote = { [weak self] t in self?.flash(t) }
        watcher = SystemWatcher(devicesChanged: { [weak self] in self?.devicesChanged() },
                                defaultOutputChanged: { [weak self] in self?.defaultOutputChanged() })
        knownOutputs = Set(AudioDevice.all().filter { $0.isRealOutput }.map { $0.uid })
        if outputUID == nil {
            let c = AudioDevice.defaultOutput()
            outputUID = AudioDevice.all().first { $0.id == c && $0.isRealOutput }?.uid
        }
        let sig = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        sig.setEventHandler { [weak self] in self?.shutdown(); exit(0) }
        sig.resume()
        signal(SIGTERM, SIG_IGN)
        signalSource = sig
        restoreAutoState()
        cleanOnce()   // 0.41.0
        Confronto.shared.resume(self)   // 0.48.9 all'avvio la correzione del Laboratorio parte spenta
        dspOrphans()  // 0.47.3
        Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.tick() }
        Timer.scheduledTimer(withTimeInterval: 1.0 / 20, repeats: true) { [weak self] _ in self?.fastTick() }
        if powered { askMicrophoneThenStart() } else { restoreSystemOutput(); refreshPower() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in   // una volta per versione: driver nuovo = volume e ritardo giusti
            guard let self = self, self.driverNeedsUpdate, self.d.string(forKey: "driverAsked") != appVersion else { return }
            self.d.set(appVersion, forKey: "driverAsked")
            self.installDriver()
        }
        if !startedAtLogin {
            window.center()
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
        window.makeFirstResponder(nil)   // 0.13.5: la ricerca cuffia non prende i tasti premuti per sbaglio (es. «ù»)
    }
    var signalSource: DispatchSourceSignal?

    /// Foto di ogni scheda (PNG) e elenco dei testi tagliati: usata dalla prova automatica.
    /// 0.18.0 prova automatica delle novita': foto e controlli che si coprono (scritte su scritte)
    func snapshot018(_ dir: String) {
        loadState(); powered = false
        buildMenu(); buildWindow(); applySetup()
        DACPanel.shared.attach(audio.dsp)
        DACPanel.shared.rateProvider = { 44100 }
        supSetup()
        window.center(); window.orderFrontRegardless()
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in self?.snap018Run(dir) }
    }
    private func snap018Run(_ dir: String) {
            var report: [String] = []
            func shot(_ v: NSView, _ name: String) {
                v.layoutSubtreeIfNeeded(); v.display()
                guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { report.append("\(name): niente foto"); return }
                v.cacheDisplay(in: v.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir + "/" + name + ".png"))
            }
            /// controlli visibili che si sovrappongono (fra fratelli)
            func overlaps(_ v: NSView, _ where_: String) {
                let kids = v.subviews.filter { !$0.isHidden && $0.alphaValue > 0.01 && ($0 is NSControl) && !($0 is NSScrollView) && $0.frame.width > 2 && $0.frame.height > 2 }
                for i in 0..<kids.count { for j in (i + 1)..<max(i + 1, kids.count) {
                    let a = kids[i].frame.insetBy(dx: 1, dy: 1), b = kids[j].frame.insetBy(dx: 1, dy: 1)
                    let x = a.intersection(b)
                    if !x.isNull && x.width > 2 && x.height > 2 {
                        func nm(_ c: NSView) -> String { (c as? NSButton)?.title ?? (c as? NSTextField)?.stringValue ?? String(describing: type(of: c)) }
                        report.append("\(where_): «\(nm(kids[i]))» copre «\(nm(kids[j]))» \(Int(x.width))x\(Int(x.height))")
                    }
                } }
                for c in v.subviews where !c.isHidden { overlaps(c, where_) }
            }
            var fake = [Double](repeating: -60, count: 160)
            for i in 0..<160 { let f: Double = Axis.f((Double(i) + 0.5) / 160); let a: Double = -20.0 - 9.0 * log2(max(1.0, f / 150.0)); fake[i] = a + 6.0 * sin(Double(i) * 0.9) - (f < 40 ? 10.0 : 0.0) }
            graph.spectrum = fake
            // bande con un gruppo scelto, DAC e Palette accesi (linea grigia e arancione)
            var gs = [Double](repeating: 0, count: 31)
            for i in 0..<31 { let x = Double(i); gs[i] = i < 3 ? -6.0 + x * 2.0 : 3.0 - x * 0.1 }
            cur.gains = gs
            sliders.gains = cur.gains
            d.set(true, forKey: "dacOn"); d.set(4.0, forKey: "pal1"); d.set(3.0, forKey: "pal5"); DACPanel.shared.supRefresh()
            applySetup(); refreshCurve()
            showTab(0); setBandSelection(Set(0...11))
            dial.turned(1); frontPanel.dial.turned(1); dial.value = -2; dial.live = -5.3
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            overlaps(window.contentView!, "finestra")
            var cut: [String] = []; cutTexts(in: window.contentView!, &cut); report += cut.map { "bande: \($0)" }
            shot(window.contentView!, "bande")
            dial.turned(-1); frontPanel.dial.turned(-1); RunLoop.current.run(until: Date().addingTimeInterval(0.2)); shot(dial, "manopola-abbassa")
            // 0.18.1 scheda DSP con funzioni accese dal Supervisore e dal Consigliere
            cur.dsp.presOn = true; cur.dsp.presDb = 1; cur.dsp.excOn = true; cur.dsp.exc = 0.2
            applyDSP(); dspPanel.owner = ["Presenza": "S", "Brillantezza": "C"]; dspPanel.refresh()
            showTab(1); RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            if let doc = dspScroll.documentView { overlaps(doc, "dsp"); shot(doc, "dsp") }
            // 0.18.1 Analisi con la scritta lunga della dinamica
            showTab(6); analysisPanel.dynText.stringValue = "Dinamica: brano DR 15 → dopo EQPec DR 14 · quasi invariata (l'EQ sposta un po' i picchi)"
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            overlaps(window.contentView!, "analisi"); shot(window.contentView!, "analisi")
            analysisPanel.setTests(hidden: true); RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            overlaps(window.contentView!, "analisi-chiusa"); shot(window.contentView!, "analisi-test-chiusi")
            analysisPanel.setTests(hidden: false)
            // 0.20.0 tutte le schede: niente deve coprire altro (i -1/+1 dB restavano visibili fuori dalle Bande)
            // 0.49.4 con quattro scenari fissati a mano, per vedere «Ridai al Demiurgo» in Eraclito (pagina 13)
            let wasSup = d.bool(forKey: "supOn"); d.set(true, forKey: "supOn")
            for s in ["Palette", "DAC", "Timbro", "Analogico"] { d.set(SupMode.fixed.rawValue, forKey: "sup_" + s) }
            for k in 0..<14 { showTab(k); RunLoop.current.run(until: Date().addingTimeInterval(0.2)); overlaps(window.contentView!, "scheda\(k)"); shot(window.contentView!, "scheda\(k)") }
            d.set(wasSup, forKey: "supOn")
            for s in ["Palette", "DAC", "Timbro", "Analogico"] { d.removeObject(forKey: "sup_" + s) }
            showTab(6)
            // 0.18.3 Diario del suono con dati finti
            let t0 = Date().addingTimeInterval(-290)
            for i in 0..<145 {
                let t = t0.addingTimeInterval(Double(i) * 2)
                let c = i < 40 ? 1 : i < 70 ? 3 : i < 75 ? 0 : i < 110 ? 2 : 1
                DiaryWindow.shared.add(DiarySample(t: t, content: c, scene: c == 1 ? "Jazz / Blues" : "Voce / Podcast", sure: c == 1, inBass: -4 + sin(Double(i) / 9) * 3, inTreb: -9 + cos(Double(i) / 7) * 2, outBass: -1 + sin(Double(i) / 9) * 3, outTreb: -8 + cos(Double(i) / 7) * 2, added: -1))
            }
            DiaryWindow.shared.event("Filtri decisi per questo brano: Bassi · scaffale bassi 150 Hz +2,0 dB (più corpo)", who: "Consigliere")
            DiaryWindow.shared.event("sento Voce / Podcast (c'è parlato) → parlato: niente colore, voce chiara", who: "Supervisore")
            DiaryWindow.shared.event("Volume da solo: alza a −1,75 dB", who: "Volume da solo")
            DiaryWindow.shared.show(beside: window)
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            if let w = NSApp.windows.first(where: { $0.title == "Diario del suono" }) { overlaps(w.contentView!, "diario"); shot(w.contentView!, "diario") }
            showTab(0)
            // finestra DAC e Timbro, tutte le schede, con i segni S
            DACPanel.shared.show(beside: window)
            DACPanel.shared.setMarks(Set(["dacFilter", "dacStage", "dacConv", "dacShape", "timColore", "harmAmount", "pal1", "pulLowBoost", "tapeDrive"]))
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            if let w = NSApp.windows.first(where: { $0.title == "DAC e Timbro" }), let tv = w.contentView?.subviews.first(where: { $0 is NSTabView }) as? NSTabView {
                for k in 0..<tv.numberOfTabViewItems {
                    tv.selectTabViewItem(at: k)
                    let name = ((tv.tabViewItem(at: k).identifier as? String) ?? "scheda\(k)").lowercased()
                    if name == "misura" {
                        var s = DACPanel.shared.dacSetting(); s.on = 1; s.stage = 3; var r = eqc_dac_report()
                        if eqc_dac_analyze(44100, &s, &r) != 0 { DACPanel.shared.meter?.show(r, filter: Int(s.filter), stage: 3, char: Int(s.character)) }
                    }
                    RunLoop.current.run(until: Date().addingTimeInterval(0.3))
                    overlaps(w.contentView!, "dac-" + name)
                    var c2: [String] = []; cutTexts(in: w.contentView!, &c2); report += c2.map { "dac-\(name): \($0)" }
                    shot(w.contentView!, "dac-" + name)
                }
            } else { report.append("finestra DAC non trovata") }
            // Supervisore con un rapporto finto
            sup.show(beside: window)
            sup.status(hears: "Sento: Jazz / Blues (dal genere del brano (Jazz)) · dinamica: intatta", doing: "DAC WTA 8192, valvola, caldo · Timbro colore 0,8 aria 0,5 scena 1,2 · Armoniche pari 0,8 · Nastro 15 ips 0,6")
            let items: [(Int, String, String)] = [(0, "DAC", "DAC caldo e rotondo: ottimo per jazz, voci e acustica. THD 0,31%, jitter 11 ps. [Supervisore (da 3 minuti)]"),
                            (2, "Armoniche", "pari al 0,8%: si sentono come effetto, il suono si ispessisce. [Supervisore (da 3 minuti)]"),
                            (-1, "Analogico", "tocchi troppo piccoli per sentirli. [Supervisore (da meno di un minuto)]"),
                            (1, "Timbro", "Aria 1,6: rischio fruscio sulle sibilanti. [tuo]")]
            sup.showReport(items, overall: "colore leggero (suoni aggiunti 0,42%, non si sentono come sporco), bassi più pieni (+1,4 dB), dinamica intatta: c'è qualcosa che esagera, vedi sotto.")
            sup.log("sento Jazz / Blues → jazz: calore (valvola, armoniche pari), nastro 15 ips leggero")
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            if let w = NSApp.windows.first(where: { $0.title == "Supervisore" }) {
                overlaps(w.contentView!, "supervisore")
                var c3: [String] = []; cutTexts(in: w.contentView!, &c3); report += c3.map { "supervisore: \($0)" }
                shot(w.contentView!, "supervisore")
            } else { report.append("finestra Supervisore non trovata") }
            try? (report.isEmpty ? "nessun problema\n" : report.joined(separator: "\n") + "\n").write(toFile: dir + "/controllo.txt", atomically: true, encoding: .utf8)
            print(report.isEmpty ? "snapshot018: nessun problema" : "snapshot018:\n" + report.joined(separator: "\n"))
            exit(0)
    }

    func snapshot(_ dir: String) {
        loadState(); powered = false
        buildMenu(); buildWindow(); applySetup()
        window.center(); window.orderFrontRegardless()
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [self] in
            let names = ["bande", "dsp", "filtri", "impianto", "confronto", "solo"]
            var report: [String] = []
            func shot(_ v: NSView, _ name: String) {
                v.layoutSubtreeIfNeeded(); v.display()
                guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
                v.cacheDisplay(in: v.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir + "/" + name + ".png"))
            }
            // spettro finto (musica tipica) solo per la foto
            let fake = (0..<160).map { i -> Double in let f = Axis.f((Double(i) + 0.5) / 160); return -20 - 9 * log2(max(1, f / 150)) + 6 * sin(Double(i) * 0.9) - (f < 40 ? 10 : 0) }
            graph.spectrum = fake; filtersPanel.graph.spectrum = fake; soloPanel.view.spectrum = fake
            let longStatus = "In funzione · ingresso 44,1 kHz · bit ? · alta risoluzione → 44,1 kHz · 24 bit · fermi: 12"
            for k in 0..<names.count {
                showTab(k)
                statusLabel.stringValue = longStatus; ratePopup.selectItem(at: 1)
                RunLoop.current.run(until: Date().addingTimeInterval(0.3))
                var cut: [String] = []
                cutTexts(in: window.contentView!, &cut)
                if k == 1, let doc = dspScroll.documentView { cutTexts(in: doc, &cut); shot(doc, "dsp-tutto") }
                report += cut.map { "\(names[k]): \($0)" }
                shot(window.contentView!, names[k])
            }
            // 0.13.3: Consigliere spento con un passa-alto messo da un preset, poi acceso; grafico con il taglio
            cur.advisor = [UserFilter(type: 3, freq: 80, gain: 0, q: 0.7071, slope: 0.7, order: 24, enabled: true)]
            cur.advFrom = "preset «Airpods pro 2»"; advAuto = false
            applyFilters(); refreshCurve()
            showTab(2); RunLoop.current.run(until: Date().addingTimeInterval(0.3)); shot(window.contentView!, "filtri-spento")
            var cut2: [String] = []; cutTexts(in: window.contentView!, &cut2); report += cut2.map { "filtri-spento: \($0)" }
            showTab(0); RunLoop.current.run(until: Date().addingTimeInterval(0.3)); shot(window.contentView!, "bande-taglio")
            advAuto = true; cur.advisor = Advisor.slots(); cur.advisor[1].gain = 1.5; cur.advisor[3].gain = -1.0; cur.advFrom = "Consigliere"
            applyFilters(); refreshCurve()
            showTab(2); RunLoop.current.run(until: Date().addingTimeInterval(0.3)); shot(window.contentView!, "filtri-acceso")
            var cut3: [String] = []; cutTexts(in: window.contentView!, &cut3); report += cut3.map { "filtri-acceso: \($0)" }
            // 0.13.4: modo Punti
            cur.points = EQPoint.defaults; cur.points[0].gain = -2.5; cur.points[1].gain = -1; cur.points[2].gain = 0.5; cur.points[3].gain = 2; cur.points[4].gain = 1.5
            cur.advisor = []; cur.advFrom = ""; advAuto = false
            pointsView.points = cur.points; pointsView.select(3); applyParam(); applyFilters(); refreshCurve()
            bandMode = 1; showTab(0); RunLoop.current.run(until: Date().addingTimeInterval(0.3)); shot(window.contentView!, "bande-punti")
            var cut4: [String] = []; cutTexts(in: window.contentView!, &cut4); report += cut4.map { "bande-punti: \($0)" }
            bandMode = 0
            // 0.13.6: Consigliere con «Tutto il DSP», protezione che lavora, formato del brano dal registro di Musica
            advAuto = true; cur.advisor = Advisor.slots(); cur.advisor[1].freq = 150; cur.advisor[1].gain = -3; cur.advFrom = "Consigliere"
            d.set(true, forKey: "advisorDSP"); d.set(true, forKey: "advAll")
            cur.dsp.presOn = true; cur.dsp.presDb = 1; cur.dsp.dessOn = true; cur.dsp.dess = 0.25; cur.dsp.protOn = true
            advOwned = ["Presenza", "De-esser", "Anti-distorsione"]
            applyFilters(); applyDSP(); refreshCurve(); showAdvisorDSP()
            showTab(2); RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            statusLabel.stringValue = "In funzione · brano ALAC 96 kHz · 24 bit → 96 kHz · 24 bit · nessun fermo"
            peakLabel.stringValue = "anti-distorsione −2,5 dB"; peakLabel.textColor = Theme.amber
            shot(window.contentView!, "filtri-tutto")
            var cut5: [String] = []; cutTexts(in: window.contentView!, &cut5); report += cut5.map { "filtri-tutto: \($0)" }
            showTab(1); RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            statusLabel.stringValue = "In funzione · brano ALAC 96 kHz · 24 bit → 96 kHz · 24 bit · nessun fermo"
            peakLabel.stringValue = "anti-distorsione −2,5 dB"; peakLabel.textColor = Theme.amber
            shot(window.contentView!, "dsp-protezione")
            d.set(false, forKey: "advisorDSP"); d.set(false, forKey: "advAll")
            // 0.13.7: ritardo Bluetooth e Sincronia video
            showTab(0); RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            latencyLabel.stringValue = "EQPec 22 ms"; latencyDetail.stringValue = "BT 191 · video +40"
            statusLabel.stringValue = "In funzione · ingresso 48 kHz → 48 kHz · 32 bit float (Bluetooth) · nessun fermo"
            shot(window.contentView!, "bande-bluetooth")
            showTab(10); showSync(syncButton); syncSlider.doubleValue = 40; syncValue.stringValue = "+40 ms"
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            if let v = syncPopover.contentViewController?.view { shot(v, "sincronia-video"); var c6: [String] = []; cutTexts(in: v, &c6); report += c6.map { "sincronia: \($0)" } }
            syncPopover.close()
            // 0.13.11: Confronto con un Livello basso e rialzi dei filtri (dati finti ma stessa catena di calcolo)
            cur.level = -4.4; cur.advisor = Advisor.slots(); cur.advisor[3].gain = 2.5; cur.advisor[3].freq = 3000; cur.advFrom = "Consigliere"; advAuto = true
            applyFilters(); applySetup(); refreshCurve()
            do {   // Consigliere con tre righe di filtri + consiglio: nessuna riga tagliata
                var r = Advisor.Result(); r.ready = true; r.scene = "Rock / Pop"; r.why = "bassi e alti nella norma"
                r.lines = ["Scaffale bassi 150 Hz −2,0 dB: bassi più asciutti", "Campana 3 kHz +2,5 dB: voci più chiare", "Campana 7 kHz −1,5 dB: S meno taglienti"]
                r.hints = ["Consiglio: la catena dei bassi alza già di 3 dB sotto 100 Hz"]; r.measure = "Misura (media 15 s) rispetto al tipico: bassi +3 dB · alti −1 dB"
                filtersPanel.showAdvisor(r, inUse: cur.advisor, auto: true, scene: 0, from: "Consigliere", total: "da −2,0 dB a +2,5 dB", voice: false)
                showTab(2); RunLoop.current.run(until: Date().addingTimeInterval(0.3)); shot(window.contentView!, "filtri-righe")
                var c12: [String] = []; cutTexts(in: window.contentView!, &c12); report += c12.map { "filtri-righe: \($0)" }
            }
            do {
                cmp.reset()
                let fr = cmp.freqs
                let inD = fr.map { f -> Double in -32 - 9 * log2(max(1, f / 200)) + (f < 40 ? -12 : 0) }
                var ex = [Double](repeating: 0, count: fr.count)
                eqc_response(audio.dsp, fr, &ex, Int32(ex.count))
                let hrr = eqc_headroom_db(audio.dsp)
                testCompare = (inD, zip(inD, ex).map { $0 + $1 + self.cur.level + hrr })
                bypass = false; powered = true
                for _ in 0..<5 { tickCompare() }
                showTab(4); RunLoop.current.run(until: Date().addingTimeInterval(0.4)); shot(window.contentView!, "confronto-livello")
                var c11: [String] = []; cutTexts(in: window.contentView!, &c11); report += c11.map { "confronto-livello: \($0)" }
                testCompare = nil; powered = false
            }
            cur.level = 0; cur.advisor = []; cur.advFrom = ""; advAuto = false; applyFilters(); applySetup(); refreshCurve()
            // 0.13.10: Tetto volume e Anti-distorsione con Automatico / Manuale
            cur.dsp.ceilingOn = true; cur.dsp.ceilingAuto = false; cur.dsp.ceilingDb = -6; cur.dsp.protOn = true; cur.dsp.protManual = true; cur.dsp.protTargetDb = -3
            applyDSP(); showTab(1); RunLoop.current.run(until: Date().addingTimeInterval(0.4))
            if let doc = dspScroll.documentView { shot(doc, "dsp-tetto"); var c10: [String] = []; cutTexts(in: doc, &c10); report += c10.map { "dsp-tetto: \($0)" } }
            cur.dsp.ceilingAuto = true; cur.dsp.protOn = false; cur.dsp.protManual = false; applyDSP()
            // 0.13.9: Filtri con piu' righe e Consigliere compatto; DSP Colore acceso
            cur.filters = [UserFilter(type: 3, freq: 30, gain: 0, q: 0.7071, slope: 0.7, order: 12, enabled: true),
                           UserFilter(type: 1, freq: 105, gain: 2, q: 0.7, slope: 0.7, order: 12, enabled: true),
                           UserFilter(type: 0, freq: 250, gain: -1.5, q: 1.2, slope: 0.7, order: 12, enabled: true),
                           UserFilter(type: 0, freq: 3200, gain: 1, q: 1.0, slope: 0.7, order: 12, enabled: true),
                           UserFilter(type: 5, freq: 6500, gain: 0, q: 4, slope: 0.7, order: 12, enabled: true),
                           UserFilter(type: 2, freq: 10000, gain: 1.5, q: 0.7, slope: 0.7, order: 12, enabled: true)]
            advAuto = true; cur.advisor = Advisor.slots(); cur.advisor[1].freq = 150; cur.advisor[1].gain = -2; cur.advFrom = "Consigliere"
            applyFilters(); refreshCurve()
            showTab(2); RunLoop.current.run(until: Date().addingTimeInterval(0.3)); shot(window.contentView!, "filtri-lista")
            var c8: [String] = []; cutTexts(in: window.contentView!, &c8); report += c8.map { "filtri-lista: \($0)" }
            cur.filters = []; cur.advisor = []; cur.advFrom = ""; advAuto = false; applyFilters(); refreshCurve()
            cur.dsp.satOn = true; cur.dsp.satType = 1; cur.dsp.sat = 0.6; cur.dsp.airOn = true; cur.dsp.air = 0.4
            cur.dsp.revOn = true; cur.dsp.revRoom = 2; cur.dsp.rev = 0.35; cur.dsp.colorOn = true; cur.dsp.colorPreset = 3; cur.dsp.colorAmount = 0.6
            applyDSP(); showTab(1); RunLoop.current.run(until: Date().addingTimeInterval(0.4))
            if let doc = dspScroll.documentView { shot(doc, "dsp-colore"); var c9: [String] = []; cutTexts(in: doc, &c9); report += c9.map { "dsp-colore: \($0)" } }
            cur.dsp.satOn = false; cur.dsp.airOn = false; cur.dsp.revOn = false; cur.dsp.colorOn = false; applyDSP()
            // 0.13.8: Solo bande acceso, due finestre, poi una sola in ascolto
            soloPanel.wins = [SoloWin(lo: 60, hi: 250, use: true), SoloWin(lo: 2000, hi: 5000, use: true), SoloWin(lo: 5000, hi: 10000, use: false), SoloWin(lo: 10000, hi: 20000, use: false)]
            soloPanel.on = true; soloPanel.view.spectrum = fake
            showTab(5); RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            statusLabel.stringValue = "SOLO BANDE · ingresso 44,1 kHz → 44,1 kHz · 24 bit · nessun fermo"
            shot(window.contentView!, "solo-acceso")
            var c7: [String] = []; cutTexts(in: window.contentView!, &c7); report += c7.map { "solo-acceso: \($0)" }
            soloPanel.listen = 1; soloPanel.refreshRows(); RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            shot(window.contentView!, "solo-una")
            soloPanel.listen = -1; soloPanel.on = false
            // 0.13.12: finestra Guida
            Guida.show(); RunLoop.current.run(until: Date().addingTimeInterval(0.4))
            if let gv = Guida.win?.contentView { shot(gv, "guida") }
            Guida.win?.orderOut(nil)
            // prova del lettore del registro di Musica con righe vere (come le scrive Musica)
            let mf = MusicFormat(); var lines: [String] = []
            let t0 = Date()
            for (k, l) in ["2026-12-13 10:20:50.123456+0100 0x1 Default 0x0 777 0 Music: [ampplay] asbdFormatID = qlac, sdFormatID = alac, lossless, asbdNumChannels = 2,",
                           "2026-12-13 10:20:50.124000+0100 0x1 Default 0x0 777 0 Music: [ampplay] sdBitDepth = 24 bit, asbdSampleRate = 96.0 kHz,",
                           "Music: [ampplay] asbdFormatID = qlac, lossless, asbdNumChannels = 2, asbdSampleRate = 44.1 kHz, is not rendering spatial audio,",
                           "Music: [ampplay] sdFormatID = aac , asbdSampleRate = 48 kHz,"].enumerated() {
                let r = mf.feed(l, at: t0.addingTimeInterval(Double(k) * (k >= 2 ? 5 : 0.001)))
                lines.append(r.map { "\($0.rate) Hz · \($0.bits) bit · \(MusicFormat.codecName($0.codec)) · lossless \($0.lossless)" } ?? "(niente)")
            }
            lines.append("data: " + (MusicFormat.stamp("2026-12-13 10:20:50.123456+0100 0x1").map { "\($0)" } ?? "non letta"))
            let lp = Process(); lp.executableURL = URL(fileURLWithPath: "/usr/bin/log"); lp.arguments = ["show", "--last", "1m", "--predicate", MusicFormat.predicate]
            let po = Pipe(); lp.standardOutput = po; lp.standardError = po
            if (try? lp.run()) != nil { let dd = po.fileHandleForReading.readDataToEndOfFile(); lp.waitUntilExit(); lines.append("log show: uscita \(lp.terminationStatus) · " + String(String(decoding: dd, as: UTF8.self).prefix(300))) }
            try? lines.joined(separator: "\n").write(toFile: dir + "/registro-musica.txt", atomically: true, encoding: .utf8)
            let uniq = Array(NSOrderedSet(array: report)) as! [String]
            print("testi tagliati: \(uniq.count)"); uniq.forEach { print("  " + $0) }
            try? uniq.joined(separator: "\n").write(toFile: dir + "/tagliati.txt", atomically: true, encoding: .utf8)
            exit(0)
        }
    }

    func askMicrophoneThenStart() {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: startAudio()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { _ in DispatchQueue.main.async { self.startAudio() } }
        default:
            errorText = "Consenti il microfono: Preferenze di Sistema › Sicurezza e Privacy › Privacy › Microfono › EQPec"
            startAudio()
        }
    }

    /// 0.19.0 orologio agganciato acceso/spento: si riavvia il collegamento audio (un attimo di silenzio)
    @objc func toggleClockLock(_ it: NSMenuItem) {
        let on = !d.bool(forKey: "clockLock")
        d.set(on, forKey: "clockLock"); it.state = on ? .on : .off
        audio.clockSuspended = false
        Log.write("orologio agganciato: \(on ? "acceso" : "spento")")
        diaryEvent("Orologio agganciato: " + (on ? "acceso" : "spento"), who: "Tu")
        startAudio()
        flash(on ? (audio.clockLocked ? "Orologio agganciato: il ponte segue le cuffie, niente ricalcolo (si assesta in ~20 secondi)" : "Orologio agganciato non disponibile: " + audio.clock.status) : "Orologio: di nuovo la correzione di macOS")
    }
    func startAudio() {
        guard powered || offHold else { return }
        audio.clock.onFail = { [weak self] msg in   // 0.19.0 non regge: si torna alla correzione di macOS, per questa sessione
            guard let self = self else { return }
            Log.write(msg); self.flash(msg); self.diaryEvent(msg, who: "Orologio")
            self.audio.clockSuspended = true
            self.dropNote("orologio non agganciato")   // 0.42.1
            self.startAudio()
        }
        Log.write("EQPec \(appVersion), macOS \(ProcessInfo.processInfo.operatingSystemVersionString), uscite: \(AudioDevice.all().map { "\($0.name)[\($0.inputs)/\($0.outputs)]" })")
        audio.bufferFrames = Self.latencyChoices[min(2, max(0, d.integer(forKey: "latency")))].1
        // volume vero scelto dall'utente, letto prima di toccare qualsiasi uscita
        let preDev = outputUID.flatMap { AudioDevice.byUID($0) } ?? AudioDevice.all().first { $0.isRealOutput && $0.isBuiltIn }
        preVolume = preDev?.hwVolume
        audio.wantRate = desiredRate(); audio.bestBits = rateMode != 0
        defer { if audio.running { Axis.fMax = max(20000, audio.sampleRate / 2); refreshCurve() } }
        inBitsHist = []; inBits = -1; inHF = -200
        if audio.running { saveState() }   // 0.13.3: il setup resta ricordato per l'uscita che si lascia
        if let err = audio.start(outputUID: outputUID) {
            errorText = err
            Log.write("errore: \(err)")
            startFailed()   // 0.42.1
        } else {
            startTries = 0
            if errorText?.hasPrefix("Consenti") != true { errorText = nil }
            outputUID = audio.output?.uid
            d.set(outputUID, forKey: "outputUID")
            applyOutputVolume()
            restoreSetupForOutput()
            if offHold && !needsHold {   // l'uscita nuova la regola il Mac: si puo' spegnere davvero
                offHold = false; eqc_set_bypass(audio.dsp, bypass ? 1 : 0)
                stopAndRestore()
            }
        }
        refreshOutputs()
        refreshDriver()
        applySetup()
        tick()
    }

    /// Volume come eqMac (vedi VolumeLink): un solo volume, che EQPec non alza mai da solo.
    func applyOutputVolume() {
        guard let out = audio.output else { return }
        // Rimedio per le versioni vecchie, che avevano portato il volume vero al 100%: si torna a quello che c'era prima (una volta sola).
        var saved = d.dictionary(forKey: "originalVolumes") as? [String: Double] ?? [:]
        if let orig = saved[out.uid], let cur = out.hwVolume, cur >= 0.95, orig < 0.9, orig > 0.02 {
            out.setVolumeScalar(Float(orig))
            Log.write("volume: l'uscita era rimasta al 100% da una versione vecchia, rimessa a \(Int((orig * 100).rounded()))%")
        }
        if saved[out.uid] != nil { saved[out.uid] = nil; d.set(saved, forKey: "originalVolumes") }
        let drv = audio.input?.isEQPecDriver == true ? Self.driverVersion("/Library/Audio/Plug-Ins/HAL/EQPec.driver") : 0
        vol.onChange = { [weak self] in self?.showOutputVolume() }
        vol.attach(driverVersion: drv, preVolume: (preVolume != nil && audio.output?.uid == outputUID) ? preVolume : nil)
        declareLatency(force: true)
    }

    func showOutputVolume() {
        let v = vol.shown
        volSlider.isEnabled = true
        volSlider.doubleValue = Double(v)
        volLabel.stringValue = "\(Int((v * 100).rounded()))%"
        volSlider2.doubleValue = Double(v); volLabel2.stringValue = volLabel.stringValue   // 0.48.3 Odisseo → Cuffia
        frontPanel.volSlider.doubleValue = Double(v); frontPanel.volText.stringValue = volLabel.stringValue   // 0.48.3 frontale
    }

    @objc func volumeMoved(_ s: NSSlider) {
        vol.userSet(Float(s.doubleValue))
        volLabel.stringValue = "\(Int((s.doubleValue * 100).rounded()))%"
    }

    /// Dice al Mac quanto ritardo ha davvero l'uscita (EQPec + cuffie): i video restano in sincrono come senza EQPec.
    var declaredMs = -1.0
    /// 0.13.7 Sincronia video (ms, per uscita): si aggiunge al ritardo dichiarato al Mac
    var videoSync: Double {
        get { (d.dictionary(forKey: "videoSync") as? [String: Double])?[audio.output?.uid ?? ""] ?? 0 }
        set { var m = d.dictionary(forKey: "videoSync") as? [String: Double] ?? [:]; if let u = audio.output?.uid { m[u] = newValue }; d.set(m, forKey: "videoSync") }
    }
    let syncPopover = NSPopover()
    let syncButton = NSButton(title: "", target: nil, action: nil)
    let syncSlider = NSSlider(value: 0, minValue: -200, maxValue: 400, target: nil, action: nil)
    let syncValue = label("", 12, .labelColor)
    @objc func showSync(_ b: NSButton) {
        if syncPopover.contentViewController == nil {
            let v = FlippedView(frame: NSRect(x: 0, y: 0, width: 320, height: 132))
            let t = label("Sincronia video", 13, .labelColor); t.frame = NSRect(x: 14, y: 10, width: 200, height: 18); v.addSubview(t)
            syncValue.frame = NSRect(x: 220, y: 10, width: 86, height: 18); syncValue.alignment = .right; v.addSubview(syncValue)
            syncSlider.frame = NSRect(x: 12, y: 34, width: 296, height: 22); syncSlider.target = self; syncSlider.action = #selector(syncMoved(_:))
            syncSlider.isContinuous = true; syncSlider.numberOfTickMarks = 13; v.addSubview(syncSlider)
            let h = label("Se nei video la voce arriva dopo le labbra, sposta a destra (+): il Mac ritarda un po' le immagini. Vale per questa uscita. Dopo un cambio riavvia il video.", 10, .secondaryLabelColor)
            h.frame = NSRect(x: 14, y: 62, width: 292, height: 44); h.maximumNumberOfLines = 3; h.lineBreakMode = .byWordWrapping; v.addSubview(h)
            let z = NSButton(title: "Azzera", target: self, action: #selector(syncZero)); z.bezelStyle = .rounded; z.controlSize = .small
            z.frame = NSRect(x: 236, y: 104, width: 74, height: 22); v.addSubview(z)
            let vc = NSViewController(); vc.view = v
            syncPopover.contentViewController = vc; syncPopover.behavior = .transient
        }
        syncSlider.doubleValue = videoSync; syncText()
        syncPopover.show(relativeTo: b.bounds, of: b, preferredEdge: .maxY)
    }
    func syncText() { syncValue.stringValue = (videoSync == 0 ? "0" : String(format: "%+.0f", videoSync).replacingOccurrences(of: "-", with: "−")) + " ms" }
    @objc func syncMoved(_ s: NSSlider) { videoSync = (s.doubleValue / 10).rounded() * 10; syncText(); declareLatency() }
    @objc func syncZero() { videoSync = 0; syncSlider.doubleValue = 0; syncText(); declareLatency() }
    var preVolume: Float?
    func declareLatency(force: Bool = false) {
        guard audio.running else { return }
        let lp = audio.latencyParts(truePeak: cur.limType == 2 || cur.limType >= 5, convolution: (cur.dsp.convOn && !cur.dsp.convFile.isEmpty) || roomOn)
        let total = max(0, lp.total + videoSync)   // 0.13.7 Sincronia video: correzione a mano (cuffie che hanno piu' ritardo di quanto dichiarano)
        if force || abs(total - declaredMs) > 3 {
            if audio.declareLatency(ms: total) {
                if abs(total - declaredMs) > 3 || force { Log.write(String(format: "ritardo dichiarato al Mac: %.0f ms (EQPec %.0f + uscita %.0f%@)", total, lp.ours, lp.device, videoSync == 0 ? "" : String(format: " + sincronia video %+.0f", videoSync))) }
                declaredMs = total
            } else if force { Log.write("ritardo: il driver installato non lo accetta (serve il driver 4)") }
        }
    }

    var startTries = 0
    /// 0.42.1 l'audio non e' ripartito: si riprova 3 volte, poi il Mac torna sull'uscita vera (meglio la musica senza EQPec che il silenzio)
    func startFailed() {
        guard powered || offHold, !quitting else { return }
        startTries += 1
        if startTries > 3 { Log.write("audio non ripartito dopo 3 prove: il Mac torna sull'uscita vera"); restoreSystemOutput(); return }
        let n = startTries
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5 * Double(n)) { [weak self] in
            guard let self = self, self.powered || self.offHold, !self.quitting, !self.audio.running, !self.restartPending, self.startTries == n else { return }
            Log.write("audio non ripartito: riprovo (\(n) di 3)")
            self.startAudio()
        }
    }
    func scheduleRestart(_ why: String, short: String = "", wait: Double = 0.4) {
        guard !restartPending, !quitting, powered || offHold else { return }
        Log.write("riavvio audio: " + why)
        if audio.running && silentTicks < 4 { dropNote(short.isEmpty ? why : short) }   // 0.42.1
        restartPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
            self.restartPending = false
            if !self.quitting && (self.powered || self.offHold) { self.startAudio() }
        }
    }

    /// Spento: EQPec si ferma e il Mac torna a suonare direttamente sull'uscita scelta.
    func stopAndRestore() {
        declaredMs = -1
        vol.detach()
        audio.stop(restoreTo: outputUID)
        restoreSystemOutput()
    }

    /// Se il Mac e' rimasto sul ponte (uscita sparita, arresto anomalo, EQPec spento) lo rimetto sull'uscita vera.
    func restoreSystemOutput() {
        if !audio.running { audio.restoreOriginals() }   // frequenza e bit dell'uscita come li avevamo trovati
        guard let b = AudioDevice.blackHole(), AudioDevice.defaultOutput() == b.id else { return }
        let real = outputUID.flatMap { AudioDevice.byUID($0) }.flatMap { $0.isRealOutput ? $0 : nil }
            ?? AudioDevice.all().first { $0.isRealOutput && $0.isBuiltIn }
            ?? AudioDevice.all().first { $0.isRealOutput }
        if let r = real {
            let ok = AudioDevice.setDefaultOutput(r.id)
            Log.write("uscita del Mac rimessa su \(r.name): \(ok ? "ok" : "non riuscito")")
        }
    }

    /// I tre automatici (Auto-tono, Segui la musica, Livello intelligente) ricordano dov'erano arrivati:
    /// se EQPec si riapre entro 2 minuti (cambio stile) ripartono da li', e il timbro non cambia.
    func saveAutoState() {
        d.set([autoB, autoT, tiltB, tiltT, eqc_agc_db(audio.dsp), Date().timeIntervalSince1970], forKey: "autoState")
        d.set(genre, forKey: "autoGenre")
    }
    func restoreAutoState() {
        guard let a = d.array(forKey: "autoState") as? [Double], a.count == 6,
              Date().timeIntervalSince1970 - a[5] < 120 else { return }
        if cur.dsp.autoOn { autoB = a[0]; autoT = a[1] }
        if cur.dsp.followOn { tiltB = a[2]; tiltT = a[3]; genre = d.string(forKey: "autoGenre") ?? ""; tiltWant = DSPData.tilt(genre) ?? (0, 0) }
        if cur.dsp.agcOn { eqc_set_agc_db(audio.dsp, a[4]) }
        d.removeObject(forKey: "autoState")
        applyDSP()
        Log.write(String(format: "automatici ripresi: auto-tono B%+.1f A%+.1f, segui la musica B%+.1f A%+.1f, livello %+.1f dB", a[0], a[1], a[2], a[3], a[4]))
    }

    func shutdown() {
        guard !quitting else { return }
        quitting = true
        musicFmt.stop()
        saveState()
        saveAutoState()
        if audio.running { stopAndRestore() } else { restoreSystemOutput() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { false }
    /// 0.46.1 uscendo con un DAC a volume fisso e il Mac basso il suono salirebbe di colpo: prima si avvisa (non quando il Mac si spegne o si esce dalla sessione)
    func applicationShouldTerminate(_ s: NSApplication) -> NSApplication.TerminateReply {
        guard needsHold, !quitting else { return .terminateNow }
        let why: NSAppleEventDescriptor? = NSAppleEventManager.shared().currentAppleEvent?.attributeDescriptor(forKeyword: AEKeyword(0x7768793F))   // 'why?'
        if why != nil { return .terminateNow }
        let up: Int = Int((64 - Double(vol.shown) * 64).rounded())
        let name: String = audio.output?.name ?? "il DAC"
        let a = NSAlert()
        a.alertStyle = .warning
        a.messageText = "Attento al volume: senza Tales salirà di circa \(up) dB"
        a.informativeText = "\(name) non si regola dal Mac: adesso il volume lo abbassa Tales. Prima di uscire togli le cuffie e abbassa la manopola del DAC."
        a.addButton(withTitle: "Annulla")
        a.addButton(withTitle: "Ho abbassato, esci")
        NSApp.activate(ignoringOtherApps: true)
        return a.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }
    func applicationWillTerminate(_ n: Notification) { garaEnd(restore: true); shutdown() }
    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows: Bool) -> Bool { showWindow(); return true }
    @objc func showWindow() { window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true); if window.firstResponder is NSTextView { window.makeFirstResponder(nil) } }

    // MARK: dispositivi

    func devicesChanged() {
        guard !quitting else { return }
        let outs = AudioDevice.all().filter { $0.isRealOutput }
        let now = Set(outs.map { $0.uid })
        let added = now.subtracting(knownOutputs)
        knownOutputs = now
        if let newUID = added.first {
            outputUID = newUID           // collegato un DAC / cuffie USB / Bluetooth: lo uso subito
            scheduleRestart("collegata una nuova uscita: \(AudioDevice.byUID(newUID)?.name ?? newUID)")
            dacArrived(newUID)   // 0.44.0
        } else if let c = outputUID, !now.contains(c), audio.running {
            outputUID = outs.first { $0.isBuiltIn }?.uid ?? outs.first?.uid
            scheduleRestart("l'uscita in uso è sparita")
        } else if !audio.running {
            scheduleRestart("dispositivi cambiati mentre l'audio era fermo")
        }
        refreshOutputs()
    }

    /// Il Mac ha cambiato uscita da solo (es. AirPods che si ricollegano): se e' la stessa uscita che
    /// EQPec sta gia' usando, rimetto solo il ponte come uscita del Mac, senza fermare la musica.
    func defaultOutputChanged() {
        guard !quitting, audio.running else { return }
        let id = AudioDevice.defaultOutput()
        guard let dev = AudioDevice.all().first(where: { $0.id == id }), dev.isRealOutput else { return }
        if dev.uid == audio.output?.uid, let b = AudioDevice.blackHole() {
            let ok = AudioDevice.setDefaultOutput(b.id)
            dropNote("il Mac aveva scavalcato EQPec")   // 0.42.1
            Log.write("il Mac aveva rimesso \(dev.name) come uscita: ripristinato il ponte senza fermare l'audio (\(ok ? "ok" : "non riuscito"))")
            return
        }
        outputUID = dev.uid
        scheduleRestart("uscita del Mac cambiata in \(dev.name)")
    }

    func refreshOutputs() {
        outputPopup.removeAllItems()
        let outs = AudioDevice.all().filter { $0.isRealOutput }
        for o in outs {
            outputPopup.addItem(withTitle: o.displayName)
            outputPopup.lastItem?.representedObject = o.uid
        }
        if let i = outs.firstIndex(where: { $0.uid == outputUID }) { outputPopup.selectItem(at: i) }
    }

    /// 0.43.2 clic sulla riga in basso: scegli l'uscita da qualsiasi pagina
    func outputMenu(from v: NSView) {
        let m = NSMenu(title: "Uscita")
        for o in AudioDevice.all().filter({ $0.isRealOutput }) {
            let i = NSMenuItem(title: o.displayName, action: #selector(outputFromMenu(_:)), keyEquivalent: "")
            i.target = self; i.representedObject = o.uid; i.state = o.uid == audio.output?.uid ? .on : .off
            m.addItem(i)
        }
        dacMenu(m)   // 0.44.0
        m.popUp(positioning: nil, at: NSPoint(x: v.bounds.midX - 80, y: 0), in: v)
    }
    @objc func outputFromMenu(_ i: NSMenuItem) {
        guard let uid = i.representedObject as? String, uid != audio.output?.uid else { return }
        outputUID = uid; d.set(uid, forKey: "outputUID")
        if powered || offHold { startAudio() } else { refreshOutputs() }
    }

    @objc func outputPicked(_ s: NSPopUpButton) {
        guard let uid = s.selectedItem?.representedObject as? String else { return }
        outputUID = uid
        d.set(uid, forKey: "outputUID")
        if powered || offHold { startAudio() }
    }

    @objc func latencyPicked(_ s: NSPopUpButton) {
        d.set(s.indexOfSelectedItem, forKey: "latency")
        if powered || offHold { startAudio() }
    }

    // MARK: acceso, bypass, A/B

    @objc func togglePower() {
        garaEnd(restore: true)
        powered.toggle()
        d.set(powered, forKey: "powered")
        startTries = 0
        if powered {
            errorText = nil
            let held = offHold && audio.running
            offHold = false
            eqc_set_bypass(audio.dsp, bypass ? 1 : 0)
            if !held { startAudio() }
        } else if needsHold {   // 0.46.0
            offHold = true
            eqc_set_bypass(audio.dsp, 1)
            Log.write("spento a volume pari: \(audio.output?.name ?? "uscita") non ha volume regolabile, lo tiene Tales (Mac \(Int((vol.shown * 100).rounded()))%)")
        } else { stopAndRestore() }
        refreshPower()
    }

    // ---- 0.16.7 prova Bypass bit perfect ----
    var bitTesting = false
    func runBitTest() {
        guard !bitTesting else { return }
        guard powered, audio.running, nowPlaying != "" || inHold > 0.001 else {
            let a = NSAlert(); a.messageText = "Prova bit perfect"; a.informativeText = "Accendi EQPec e fai partire un brano in Musica, poi riprova."; a.runModal(); return
        }
        bitTesting = true
        analysisPanel.bitButton.title = "Provo…"; analysisPanel.bitButton.isEnabled = false
        let wasBypass = bypass
        eqc_set_bypass_matched(audio.dsp, 0)          // Bypass vero, senza ritocco di volume
        if !bypass { toggleBypass() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            guard let self = self else { return }
            let n = 65536   // 0.16.8 1,5 s: col Preciso EQPec ritarda di quasi 0,2 s, con 8192 campioni il ritardo non si trovava
            let c = self.audio.bitCheck(n)
            var lag: Int32 = 0, md = 0.0
            let pct = eqc_bitperfect(c.inL, c.inR, c.outL, c.outR, Int32(n), &lag, &md)
            if !wasBypass && self.bypass { self.toggleBypass() }
            eqc_set_bypass_matched(self.audio.dsp, DACPanel.shared.bypassMatchedSetting ? 1 : 0)
            self.bitTesting = false
            self.analysisPanel.bitButton.title = "Prova bit perfect"; self.analysisPanel.bitButton.isEnabled = true
            self.showBitResult(pct: pct, lag: Int(lag), maxDiff: md)
        }
    }
    private func showBitResult(pct: Double, lag: Int, maxDiff: Double) {
        var lines: [String] = []
        var ok = true
        let g = audio.digitalVolume
        if pct < 0 {
            lines.append("• Non ho sentito musica durante la prova: riprova con un brano che suona.")
            ok = false
        } else if pct >= 99.99 {
            lines.append(String(format: "✓ Dentro EQPec: %.2f%% dei campioni escono identici, bit per bit, a come arrivano (solo ritardati di %d campioni).", pct, lag))
        } else {
            ok = false
            lines.append(String(format: "✗ Dentro EQPec: solo il %.1f%% dei campioni esce identico (scarto massimo %.0f dB sotto il massimo)%@.", pct, maxDiff, abs(g - 1) > 1e-6 ? ", per colpa del volume qui sotto" : ""))
        }
        if abs(g - 1) <= 1e-6 { lines.append("✓ Volume: lo regola la scheda audio delle cuffie, i bit non cambiano.") }
        else { ok = false; lines.append(String(format: "✗ Volume: i tasti del Mac vengono applicati in digitale da EQPec (%.0f%%), e questo cambia i bit. Lo sistemerà il driver nuovo (passo 2).", Double(g) * 100)) }
        var musicVol = -1
        var err: NSDictionary?
        if let r = NSAppleScript(source: "tell application \"Music\" to get sound volume")?.executeAndReturnError(&err) { musicVol = Int(r.int32Value) }
        if musicVol == 100 { lines.append("✓ Musica: il suo volume è al 100%.") }
        else if musicVol >= 0 { ok = false; lines.append("✗ Musica: il suo volume è al \(musicVol)%, e così Musica cambia i bit prima ancora di EQPec. Mettilo al 100% (il cursore in alto nella finestra di Musica).") }
        else { lines.append("• Musica: non riesco a leggere il suo volume (controlla che il cursore in alto nella finestra di Musica sia al massimo).") }
        let ppm = audio.clockPPM()
        if audio.clock.locked {   // 0.19.0
            lines.append("✓ Orologio: agganciato. Il ponte EQPec segue l'orologio delle cuffie (\(commaNum(audio.clock.status))), e macOS non ricalcola più il segnale.")
        } else if audio.clockLocked {
            ok = false
            lines.append("✗ Orologio: si sta ancora agganciando (\(commaNum(audio.clock.status))). Riprova fra mezzo minuto.")
        } else {
        ok = false
        lines.append("✗ Orologio: il ponte EQPec e le cuffie hanno due orologi diversi" + (ppm.map { abs($0) >= 0.05 ? String(format: " (scarto misurato %.1f ppm)", $0) : " (il Mac non dichiara lo scarto: da qui non lo misuro)" } ?? "") + ", e macOS ricalcola di continuo il segnale per tenerli allineati, prima ancora che arrivi a EQPec. Per toglierlo: menu Audio › Orologio agganciato.")
        }
        lines.append("Controlli che da qui non vedo: Sound Enhancer, Sound Check ed Equalizzatore di Musica devono essere spenti.")
        let head = ok ? "Bypass bit perfect: sì" : "Bypass bit perfect: non ancora"
        Log.write("prova bit perfect: " + head + " · " + lines.joined(separator: " "))
        let a = NSAlert(); a.messageText = head; a.informativeText = lines.joined(separator: "\n\n"); a.runModal()
    }

    @objc func toggleBypass() {
        bypass.toggle()
        if bypass { abxDacEnd(); garaEnd(restore: true) }
        if bypass { DACPanel.shared.setLens(false); if bitTesting { eqc_set_bypass_matched(audio.dsp, 0) } }
        eqc_set_bypass(audio.dsp, bypass || offHold ? 1 : 0); diagHist.removeAll()
        refreshPower()
    }

    /// 0.32.0 l'originale comanda su tutti: gli altri tasti prima lo spengono
    func leaveOriginal() -> Bool {
        guard bypass else { return false }
        toggleBypass(); analysisPanel.bypassButton.title = "Ascolta l'originale, stesso volume"
        return true
    }
    func refreshPower() {
        pillOn.on = powered
        pillOn.title = powered ? "Acceso" : "Spento"
        pillBypass.on = bypass
        analysisPanel.bypassButton.title = bypass ? "Torna a EQPec" : "Ascolta l'originale, stesso volume"
        pillA.on = active == 0
        pillB.on = active == 1
        graph.dimmed = bypass || !powered
        // 0.16.3 in Bypass (o spento) EQPec non agisce: tutte le curve diventano grigie
        filtersPanel.graph.dimmed = bypass || !powered
        for m in [miniDSP, miniFilt, miniSys] { m.graph.dimmed = bypass || !powered }
        tick()
    }

    /// A/B: ognuno ha la sua impostazione completa. Cambiare non perde niente.
    func selectSlot(_ k: Int, quiet: Bool = false) {
        guard k != active else { return }
        dionisoSet(0)   // 0.45.0
        garaEnd(restore: true)
        if slotOf < 0 { slotOf = active }
        if quiet { slotSwap(k, keepHP: false) } else { slotModes(k) }   // 0.36.4 A e B ricordano anche Demiurgo, Tiranno e Supervisore
        refreshPower()
        if !quiet { flash(k == 0 ? "A" : "B") }   // 0.16.0 nel test alla cieca non si dice
    }
    func slotSwap(_ k: Int, keepHP: Bool = true) {
        slots[active] = cur
        active = k
        cur = slots[k]
        if keepHP { _ = keepHeadphone("A/B") }   // 0.48.2 la cuffia scelta da te resta (non nel test alla cieca)
        applySetup(); saveState()
    }
    @objc func selectA() { selectSlot(0) }
    @objc func selectB() { selectSlot(1) }

    // MARK: EQ

    func applySetup() {
        eqc_set_graphic_q(audio.dsp, cur.bandQ)
        eqc_set_graphic(audio.dsp, cur.gains)
        applyParam()
        eqc_set_level(audio.dsp, cur.level)
        eqc_set_bypass(audio.dsp, bypass || offHold ? 1 : 0); diagHist.removeAll()
        eqc_set_limiter(audio.dsp, Int32(cur.limType), limEff)
        applyDSP()
        applyFilters()
        applySolo()
        sliders.bandQ = cur.bandQ
        if pointsView.points != cur.points { pointsView.points = cur.points }
        pointsView.reference = measureRef
        limPopup.selectItem(at: max(0, min(7, cur.limType)))
        thrSlider.doubleValue = limEff
        thrLabel.stringValue = Self.dbText(limEff)
        thrSlider.isEnabled = cur.limType != 0
        refreshCurve()
        sliders.gains = cur.gains
        let layout = max(0, min(2, cur.layout))
        sliders.visible = SlidersView.layouts[layout].1
        bandsPopup.selectItem(at: layout)
        let qi = max(0, min(5, cur.qIndex))
        sliders.q = Self.qChoices[qi].1
        qPopup.selectItem(at: qi)
        dial.value = cur.level
        rebuildPresetMenu()
        refreshHPLabel()
    }
    func refreshHPLabel() {
        let mine = MyHeadphones.names()
        let isMine = mine.contains(cur.profile.name)
        let pct = Int((cur.dsp.profAmount * 100).rounded())
        var who = "Nessun profilo cuffia"
        if !cur.profile.filters.isEmpty {
            who = "Cuffia: " + cur.profile.name
            if isMine { who += " (mio)" }
            if hpMute { who += " SPENTA" } else if pct < 99 { who += " al \(pct)%" }   // 0.36.2 se non lavora per intero si deve vedere
        }
        hpLabel.stringValue = who + " · \(catalog.entries.count) AutoEQ + \(mine.count) tuoi"
        toneRefresh()   // 0.48.3
        hpLabel.toolTip = hpLabel.stringValue
        airItem?.state = airHP ? .on : .off
    }

    func refreshCurve() {
        var out = [Double](repeating: 0, count: graph.freqs.count)
        eqc_response(audio.dsp, graph.freqs, &out, Int32(out.count))
        // 0.16.3 anche la forma del DAC virtuale (filtro digitale, filtro analogico, carattere), quando e' acceso
        // 0.16.11 DAC, Palette e Analogico insieme (le parti che cambiano le frequenze), anche come tratteggio a parte
        var dr = [Double](repeating: 0, count: graph.freqs.count)
        if eqc_color_response(audio.dsp, graph.freqs, &dr, Int32(dr.count)) != 0 { for i in out.indices { out[i] += dr[i] }; graph.colorResp = dr }
        else { graph.colorResp = [] }
        graph.cutBy = cutSource(out, graph.freqs)
        var eqo = [Double](repeating: 0, count: graph.freqs.count)   // 0.18.0 Bande + cuffia da sole
        eqc_group_response(audio.dsp, Int32(EQC_GROUP_EQ), graph.freqs, &eqo, Int32(eqo.count))
        graph.eqResp = graph.colorResp.isEmpty ? [] : eqo
        graph.response = out
        // miniature: la forma di ogni gruppo
        let mf: [Double] = Axis.points(48)
        for (m, g) in [(miniDSP, EQC_GROUP_DSP), (miniFilt, EQC_GROUP_FILTERS), (miniSys, EQC_GROUP_SYSTEM)] {
            var o = [Double](repeating: 0, count: mf.count)
            eqc_group_response(audio.dsp, Int32(g), mf, &o, Int32(o.count))
            m.values = o
            m.toolTip = m.peak > 0.05 ? String(format: "%@: curva da %+.1f a %+.1f dB (clic per aprire)", m.title, o.min() ?? 0, o.max() ?? 0) : "\(m.title): niente cambia la curva"
        }
        var fo = [Double](repeating: 0, count: filtersPanel.graph.freqs.count)
        eqc_group_response(audio.dsp, Int32(EQC_GROUP_FILTERS), filtersPanel.graph.freqs, &fo, Int32(fo.count))
        filtersPanel.graph.response = fo
        refreshBandsNote()
    }

    /// 0.13.3: nel punto piu' basso della curva, quale parte taglia di piu' (per la scritta sotto il grafico)
    func cutSource(_ r: [Double], _ fr: [Double]) -> String {
        guard let lo = r.enumerated().min(by: { $0.element < $1.element }), lo.element < -3 else { return "" }
        var f = [fr[lo.offset]]
        var best = (0.0, "")
        for (g, name) in [(EQC_GROUP_EQ, "bande e profilo cuffia"), (EQC_GROUP_DSP, "DSP"), (EQC_GROUP_FILTERS, "Filtri"), (EQC_GROUP_SYSTEM, "Impianto")] {
            var o = [0.0]; eqc_group_response(audio.dsp, Int32(g), &f, &o, 1)
            if o[0] < best.0 { best = (o[0], name) }
        }
        guard best.0 < -1 else { return "" }
        switch best.1 {
        case "Filtri":
            let hz = f[0]
            func hits(_ l: [UserFilter]) -> [UserFilter] { l.filter { $0.enabled && (($0.type == 3 && hz < $0.freq * 1.5) || ($0.type == 4 && hz > $0.freq / 1.5) || ($0.hasGain && $0.gain < -1)) } }
            let mine = hits(cur.filters), adv = hits(cur.advisor)
            func short(_ u: UserFilter) -> String { UserFilter.typeNames[u.type] + " " + DSPPanel.hz(u.freq) }
            if let a = adv.first { return short(a) + " · " + (advMine ? "Consigliere" : cur.advFrom) }
            if let m = mine.first { return short(m) + " · tuo filtro" }
            return "Filtri"
        case "DSP":
            let lowCut = [(cur.dsp.hpOn, "Anti-rombo"), (cur.dsp.respOn && cur.dsp.respBody > 0, "Respiro"), (cur.dsp.lpOn, "Alti morbidi"), (cur.dsp.humOn, "Anti-ronzio")].filter { $0.0 }.map { $0.1 }
            return "DSP" + (lowCut.isEmpty ? "" : ": " + lowCut.joined(separator: ", "))
        default: return best.1
        }
    }

    /// 0.13.8 Solo bande: finestre e interruttore al motore (passaggi morbidi li fa il motore)
    func applySolo() {
        let w = soloPanel.wins
        let lo = w.map { $0.lo }, hi = w.map { $0.hi }, use = w.map { Int32($0.use ? 1 : 0) }
        eqc_set_solo(audio.dsp, soloPanel.on ? 1 : 0, lo, hi, use, Int32(soloPanel.listen))
        if soloPanel.on != lastSoloLog { lastSoloLog = soloPanel.on; Log.write("solo bande: " + (soloPanel.on ? w.enumerated().filter { $0.element.use }.map { "\($0.offset + 1) \(Int($0.element.lo))-\(Int($0.element.hi)) Hz" }.joined(separator: ", ") : "spento")) }
    }
    var lastSoloLog = false

    /// Scheda Filtri: i miei filtri ai posti 0-6, il Consigliere ai posti fissi 7-11.
    func applyFilters() {
        var a = Array(cur.filters.prefix(FiltersPanel.maxMine))
        while a.count < FiltersPanel.maxMine { var off = UserFilter(); off.enabled = false; a.append(off) }
        a += cur.advisor.prefix(5)
        var c = a.map { $0.c }
        eqc_set_user(audio.dsp, &c, Int32(c.count))
        // 0.16.3 il Consigliere e' libero, ma quanto alza lo toglie dal volume: il limitatore non deve schiacciare per colpa sua
        var advPre = 0.0
        let adv = cur.advisor.prefix(5).filter { $0.enabled && !$0.isPass && $0.gain > 0.05 }
        if !adv.isEmpty, let tmp = eqc_create(48000) {
            var off = UserFilter(); off.enabled = false
            var only = [UserFilter](repeating: off, count: FiltersPanel.maxMine)
            only += cur.advisor.prefix(5)
            var oc = only.map { $0.c }
            eqc_set_user(tmp, &oc, Int32(oc.count))
            // 0.16.3 solo dove la musica ha la sua energia (20 Hz - 6 kHz), al massimo 6 dB: un rialzo degli alti estremi,
            // dove il brano e' quasi vuoto, non deve abbassare tutto (prima: aria +9 dB = tutto -9 dB, EQPec "dietro")
            let fq: [Double] = (0..<60).map { 20 * pow(300, Double($0) / 59) }
            var ro = [Double](repeating: 0, count: fq.count)
            eqc_response(tmp, fq, &ro, Int32(fq.count))
            advPre = -min(6, max(0, ro.max() ?? 0))
            eqc_destroy(tmp)
        }
        // 0.16.4 tolto: abbassare il volume mentre il Consigliere si muove faceva variare il suono. Resta solo il calcolo, per la scritta.
        _ = advPre
        eqc_set_advisor_preamp(audio.dsp, 0)
        advPreNow = 0
        if filtersPanel.filters != cur.filters { filtersPanel.filters = cur.filters }
        filtersPanel.showAdvisor(advResult, inUse: cur.advisor, auto: advAuto, scene: advScene, from: cur.advFrom, total: advTotal(), voice: advVoice)
    }

    func filtersChanged(_ f: [UserFilter], _ end: Bool) {
        if !dspGesture { pushUndo(); dspGesture = true }
        if end { dspGesture = false }
        cur.filters = f
        applyFilters(); refreshCurve()
        if end { saveState() }
    }

    func advisorContext() -> Advisor.Context {
        var c = Advisor.Context()
        c.genre = lastGenre; c.choice = advScene; c.title = nowPlaying + " " + lastAlbum
        c.genreNote = musicErr ? "genere non letto: l'app Musica non risponde, serve il permesso Automazione" :
            nowPlaying.isEmpty ? "nessun brano in Musica" : lastGenre.isEmpty ? "il brano non ha genere nei dati di Musica" : ""
        var f = [70.0], o = [0.0], sum = 0.0
        for g in [EQC_GROUP_EQ, EQC_GROUP_DSP, EQC_GROUP_SYSTEM] { eqc_group_response(audio.dsp, Int32(g), &f, &o, 1); sum += o[0] }
        if let pp = paramProbe { var po = [0.0]; eqc_group_response(pp, Int32(EQC_GROUP_EQ), &f, &po, 1); sum -= po[0] }
        c.bassChainDb = sum
        c.hasProfile = !cur.profile.filters.isEmpty
        let tp = profileTaste(); c.tasteP = tp.p; c.tasteA = tp.a   // 0.48.2
        c.elecOn = cur.dsp.elecOn; c.elecAmount = cur.dsp.elecAmount; c.spkOn = cur.dsp.spkOn; c.dessOn = cur.dsp.dessOn
        c.voiceMode = advVoice
        c.all = advAll; c.macVolume = macVolume; c.crestDb = advCrest; c.limWorkDb = advLimWork
        c.protDb = eqc_protect_db(audio.dsp); c.owned = advOwned
        return c
    }

    /// Consigliere: ascolta ogni mezzo secondo (solo con la scheda Filtri aperta o con Automatico acceso).
    func tickAdvisor() {
        let visible = curTab == 2 && window.isVisible
        // 0.18.3 ascolta sempre (serve anche al Diario del suono), ma agisce solo se c'e' qualcosa di acceso
        if audio.running && !bypass && powered {
            let x = audio.recentIn(Spectrum.n)
            garaFeed(x)
            if gara.on { return }   // durante la gara nessuno tocca il suono
            advisor.feed(fft.bands(x, rate: audio.sampleRate, count: 160), dt: 0.5)
            // 0.13.6 per «Tutto il DSP»: quanto e' compresso il brano (picco - medio, media lunga) e quanto lavora il limitatore
            var pk: Float = 0, ss = 0.0
            for v in x { pk = max(pk, abs(v)); ss += Double(v) * Double(v) }
            let rms = (ss / Double(max(1, x.count))).squareRoot()
            if rms > 0.003 { let cr = 20 * log10(Double(pk) / rms); advCrest += (cr - advCrest) * 0.5 / 15 }
        }
        advLimWork = max(advLimHold, advLimWork - 0.1); advLimHold = 0
        let r = advisor.analyse(advisorContext())
        if r.scene != advResult.scene && r.ready { Log.write("consigliere: \(r.scene) · \(r.why)") }
        advResult = r
        guard visible || advAuto || sup.on || DACPanel.shared.aiOn else { return }
        if diaryFrozen { return }   // 0.18.3 si sta ascoltando «com'era»: nessuno cambia niente
        demiDecide(r)   // 0.29.0
        aiTimbre(r)   // 0.16.0
        if advAuto && advMine && r.ready && r.confident && audio.running && !bypass {
            // 0.18.3 i filtri si decidono all'inizio del brano (25 s) e poi restano: non inseguono musica/voce
            if nowPlaying != advLockKey || advLockTargets == nil && advLockAt == .distantPast { advLockKey = nowPlaying; advLockTargets = nil; advLockAt = Date() }
            // 0.45.7 un taglio dei bassi deciso su un inizio poco indicativo si ritira se poi i bassi risultano sotto il tipico
            if let l = advLockTargets, l.count > 1, l[1].gain < 0, advisor.heard >= 20, r.targets.count > 1, (r.dev["bass"] ?? 0) < 0 {
                advLockTargets?[1] = r.targets[1]
                diaryEvent("Bassi: il taglio deciso all'inizio non serve, i bassi sono sotto il tipico. Lo tolgo.", who: "Consigliere")
            }
            // 0.47.1 lo stesso per gli alti: i tagli si tolgono (niente rialzi a meta' brano), una volta sola
            if let l = advLockTargets, l.count > 4, r.targets.count > 4, advisor.heard >= 20 {
                let zones: [(Int, String, String)] = [(2, "pres", "medi-alti"), (3, "air", "alti"), (4, "sib", "sibilanti")]
                var gone: [String] = []
                for (i, k, name) in zones where l[i].gain < 0 && r.targets[i].gain >= 0 && (r.dev[k] ?? 0) < 0 {
                    advLockTargets?[i].gain = 0; gone.append(name)
                }
                if !gone.isEmpty { diaryEvent("Tolgo il taglio su " + gone.joined(separator: ", ") + ": deciso all'inizio, adesso non serve.", who: "Consigliere") }
            }
            if advLockTargets == nil && Date().timeIntervalSince(advLockAt) > 25 && advisor.heard >= 20 {   // 0.45.7 servono 20 s di musica sentita
                advLockTargets = r.targets
                diaryEvent("Filtri decisi per " + (nowPlaying.isEmpty ? "questo audio (senza brano: restano fermi)" : "questo brano") + ": " + demiFilters(r.targets).filter { $0.enabled && ($0.isPass || abs($0.gain) >= 0.1) }.map { advFilterLine($0) }.joined(separator: "; "), who: sup.active("Filtri") ? "Supervisore" : "Consigliere")
            }
            var tg = demiFilters(advLockTargets ?? r.targets)   // 0.18.1 rialzi entro il tetto (±4 dB col Supervisore) e la somma entro +6 dB
            let cap = supFilterCap
            for i in tg.indices where tg[i].hasGain && tg[i].gain > cap { tg[i].gain = (cap * 2).rounded(.down) / 2 }
            let n = Advisor.step(cur.advisor, toward: tg, dt: 0.5)
            if n != cur.advisor {
                cur.advisor = n
                applyFilters(); refreshCurve()
                advSaveTicks += 1
                if advSaveTicks % 20 == 0 { saveState() }
            }
        }
        if advDSP && (advAuto || supDSPActive) && r.ready && r.confident && audio.running && !bypass, advisorDSPStep(r) {
            applyDSP(); refreshCurve()
            advSaveTicks += 1
            if advSaveTicks % 20 == 0 { saveState() }
        }
        if visible || advAuto { filtersPanel.showAdvisor(r, inUse: cur.advisor, auto: advAuto, scene: advScene, from: cur.advFrom, total: advTotal(), voice: advVoice); showAdvisorDSP() }
        supTick(r)   // 0.17.0
        autoTotalCheck()   // 0.18.1
    }

    /// 0.18.1 la somma di tutto non supera +6 dB per colpa degli automatismi: se succede, i rialzi automatici scendono piano
    func autoTotalCheck() {
        autoTotalTicks += 1
        guard autoTotalTicks % 10 == 0, advAuto || sup.on || DACPanel.shared.aiOn else { return }
        let resp = graph.response, fr = graph.freqs
        guard resp.count == fr.count, let mi = resp.indices.max(by: { resp[$0] < resp[$1] }) else { return }
        let peak = resp[mi]
        if peak > autoSumCap {
            var f = [fr[mi]], o = [0.0]
            eqc_group_response(audio.dsp, Int32(EQC_GROUP_FILTERS), &f, &o, 1)
            let pal = graph.colorResp.count == fr.count && (supPaletteActive || DACPanel.shared.aiOn) ? graph.colorResp[mi] : 0
            let autoPart = (advAuto ? o[0] : 0) + pal
            if autoPart > 0.5 && supBoostScale > 0.31 {
                supBoostScale = max(0.3, supBoostScale - 0.1)
                let msg = String(format: "la somma arriva a %+.1f dB a %@: abbasso i rialzi automatici (%d%%)", peak, DSPPanel.hz(fr[mi]), Int(supBoostScale * 100))
                Log.write(msg); if sup.on { sup.log(commaNum(msg)) }
            }
        } else if peak < autoSumCap - 1 && supBoostScale < 1 && autoTotalTicks % 60 == 0 {
            supBoostScale = min(1, supBoostScale + 0.05)
        }
    }

    // ---- 0.13.0 il Consigliere usa anche il DSP (solo se permesso, solo con Automatico) ----
    static let advMods: [(String, WritableKeyPath<DSPSetup, Bool>, WritableKeyPath<DSPSetup, Double>, Double)] = [
        ("De-esser", \.dessOn, \.dess, 0.02), ("EQ dinamico", \.dynOn, \.dynRange, 0.2), ("Brillantezza", \.excOn, \.exc, 0.02),
        ("Bassi+", \.bplusOn, \.bplus, 0.02), ("Calore", \.warmOn, \.warmDb, 0.1), ("Voce", \.voiceOn, \.voiceDb, 0.1),
        // 0.13.6 «Tutto il DSP» (Advisor.allExtra): dosi piccole, piano
        ("Presenza", \.presOn, \.presDb, 0.05), ("Bassi", \.bassOn, \.bassDb, 0.05), ("Acuti", \.trebleOn, \.trebleDb, 0.05),
        ("Loudness", \.loudOn, \.loudStrength, 0.01), ("Respiro", \.respOn, \.respSize, 0.01), ("Punch", \.punchOn, \.punch, 0.01),
        ("Compressore", \.compOn, \.advNone, 1), ("Livello intelligente", \.agcOn, \.agcAmount, 0.01),
        ("Anti-distorsione", \.protOn, \.advNone, 1)]
    /// 0.13.6 il Consigliere puo' usare anche le funzioni di «Tutto il DSP» (spento all'inizio)
    var advAll: Bool { d.bool(forKey: "advAll") }
    func advisorSetAll(_ on: Bool) {
        d.set(on, forKey: "advAll")
        Log.write("consigliere DSP: tutto \(on ? "permesso" : "non permesso")")
        if !on {
            let extra = advOwned.filter { Advisor.allExtra.contains($0) }.sorted()
            if !extra.isEmpty { for n in extra { advRelease(n) }; saveAdvOwned(); applyDSP(); refreshCurve(); saveState() }
        }
        flash(on ? "Il Consigliere può usare tutto il DSP che cambia la musica (dosi piccole, piano; mai quello che accendi tu)" : "Il Consigliere usa solo le 6 funzioni di base")
        showAdvisorDSP()
    }
    /// funzioni solo accesa/spenta: si spengono dopo 20 s che non servono (niente accendi-spegni)
    var advOffTicks: [String: Int] = [:]
    var advCrest = 14.0, advLimWork = 0.0, advLimHold = 0.0
    var advDSP: Bool { d.bool(forKey: "advisorDSP") }
    /// funzioni che non vuoi far toccare al Consigliere (caselle nel box): non le accende mai
    lazy var advExcluded: Set<String> = Set(d.stringArray(forKey: "advExcluded") ?? [])
    func advisorAllow(_ name: String, _ on: Bool) {
        if on { advExcluded.remove(name) } else {
            advExcluded.insert(name)
            if advOwned.contains(name) { advRelease(name); saveAdvOwned(); applyDSP(); refreshCurve() }
        }
        d.set(Array(advExcluded), forKey: "advExcluded")
        Log.write("consigliere DSP: \(name) \(on ? "permessa" : "esclusa")")
        showAdvisorDSP()
    }
    lazy var advOwned: Set<String> = Set(d.stringArray(forKey: "advOwned") ?? [])
    lazy var advBackup: DSPSetup? = d.data(forKey: "advBackup").flatMap { try? JSONDecoder().decode(DSPSetup.self, from: $0) }
    func saveAdvOwned() {
        d.set(Array(advOwned), forKey: "advOwned")
        if let b = advBackup, let data = try? JSONEncoder().encode(b) { d.set(data, forKey: "advBackup") } else { d.removeObject(forKey: "advBackup") }
    }
    /// un passo piccolo verso le funzioni proposte; ritorna true se ha cambiato qualcosa
    func advisorDSPStep(_ r: Advisor.Result) -> Bool {
        var changed = false
        // 0.18.3 anche le funzioni DSP si decidono all'inizio del brano (25 s) e poi restano
        if nowPlaying != dspLockKey { dspLockKey = nowPlaying; dspLockAt = Date(); dspLockPrev = dspLockWant ?? dspLockPrev; dspLockWant = nil }
        var fresh = r.dsp
        // 0.20.0 col Supervisore anche il Calore fa parte del genere (non solo correzione), se il disco non e' gia' pieno di bassi
        // 0.49.8 qui il Supervisore aggiungeva Calore: tolto, e' distorsione
        if dspLockWant == nil && Date().timeIntervalSince(dspLockAt) > 25 && advisor.heard >= 20 { dspLockWant = fresh }
        // 0.47.1 De-esser ed EQ dinamico si ritirano se poi il brano non e' duro
        if advisor.heard >= 20 {
            for (n, k) in [("De-esser", "sib"), ("EQ dinamico", "pres")] where (dspLockWant?[n] ?? 0) > 0 && (fresh[n] ?? 0) <= 0 && (r.dev[k] ?? 0) < 0 { dspLockWant?[n] = 0 }
        }
        var want = dspLockWant ?? dspLockPrev ?? fresh
        // 0.47.4 De-esser ed EQ dinamico abbassano i passaggi duri: solo se questo brano li chiede adesso, dopo 20 s sentiti.
        // Mai dal brano prima o dai primi secondi (prima a inizio brano si riaccendevano cosi')
        for n in ["De-esser", "EQ dinamico"] where !(dspLockWant != nil && advisor.heard >= 20 && (fresh[n] ?? 0) > 0) { want[n] = 0 }
        _ = want   // 0.20.1 finche' non ha deciso resta com'era: niente spento e riacceso a ogni brano
        let who = supDSPActive ? "Supervisore" : "Consigliere"
        for (name, on, val, step) in Self.advMods {
            let isSwitch = val == \DSPSetup.advNone
            // 0.18.0 ne' il Consigliere ne' il Supervisore accendono da soli funzioni che comprimono o cambiano il volume
            // (prima, col volume del Mac basso, il Consigliere accendeva Loudness; con musica dura, EQ dinamico)
            // 0.45.8 le sei funzioni con la casella «può usare» le usa chiunque, se spuntate (la spunta e' il tuo permesso).
            // Il Demiurgo resta com'era: non aggiunge sapori.
            let ticked = !demiClean && !Advisor.allExtra.contains(name)
            let usable = ticked || ((advAll || !Advisor.allExtra.contains(name)) && !Self.supNoDSP.contains(name) && !(supDSPActive && supSingle && Self.supDoubles.contains(name)))
            let target = usable ? (want[name] ?? 0) : 0
            if advOwned.contains(name) {
                if !cur.dsp[keyPath: on] {   // l'hai spenta tu: non la riaccende piu' (casella tolta nel box)
                    advOwned.remove(name); advExcluded.insert(name); d.set(Array(advExcluded), forKey: "advExcluded"); changed = true; continue }
                if advExcluded.contains(name) { advRelease(name); changed = true; continue }
                if isSwitch {
                    if target > 0 { advOffTicks[name] = 0; continue }
                    advOffTicks[name, default: 0] += 1
                    if advOffTicks[name, default: 0] >= 40 || !usable { advRelease(name); advOffTicks[name] = 0; changed = true; Log.write("consigliere DSP: spegne \(name)"); diaryEvent("DSP: spenta \(name)", who: who) }
                    continue
                }
                let v = cur.dsp[keyPath: val]
                var nv = v + max(-step, min(step, target - v)); if abs(nv - target) < step * 0.5 { nv = target }
                if abs(nv - v) > 1e-9 { cur.dsp[keyPath: val] = nv; changed = true }
                if target <= 0 && nv <= 1e-6 { advRelease(name); changed = true; Log.write("consigliere DSP: spegne \(name)"); diaryEvent("DSP: spenta \(name)", who: who) }
            } else if target > 0 && !cur.dsp[keyPath: on] && !advExcluded.contains(name) {   // accesa da te o esclusa: non si tocca
                if advBackup == nil { advBackup = cur.dsp }
                advOwned.insert(name)
                cur.dsp[keyPath: on] = true
                if !isSwitch { cur.dsp[keyPath: val] = 0 }
                if name == "EQ dinamico" { cur.dsp.dynPreset = 0; cur.dsp.dynThr = -30 }
                if name == "Compressore" { cur.dsp.compPreset = 0 }   // sempre Dolce
                if name == "Respiro" { cur.dsp.respAir = 0.5; cur.dsp.respBody = 0.5; cur.dsp.respWidth = 0.5; cur.dsp.respSpace = 0.5 }
                advOffTicks[name] = 0
                Log.write("consigliere DSP: accende \(name)" + (isSwitch ? "" : " (fino a \(target))")); changed = true
                diaryEvent("DSP: accesa \(name)", who: who)
                if name == "Anti-distorsione" { flash("Consigliere: accesa l'Anti-distorsione (il limitatore lavorava più di 3 dB)") }
            }
        }
        if changed { saveAdvOwned() }
        return changed
    }
    private func advRelease(_ name: String) {
        guard let m = Self.advMods.first(where: { $0.0 == name }) else { return }
        let b = advBackup ?? DSPSetup()
        cur.dsp[keyPath: m.1] = false; cur.dsp[keyPath: m.2] = b[keyPath: m.2]
        if name == "EQ dinamico" { cur.dsp.dynPreset = b.dynPreset; cur.dsp.dynThr = b.dynThr }
        if name == "Compressore" { cur.dsp.compPreset = b.compPreset }
        if name == "Respiro" { cur.dsp.respAir = b.respAir; cur.dsp.respBody = b.respBody; cur.dsp.respWidth = b.respWidth; cur.dsp.respSpace = b.respSpace }
        advOwned.remove(name)
        if advOwned.isEmpty { advBackup = nil }
    }
    /// 0.47.3 le funzioni che aveva acceso lui e che «Acceso fisso» aveva lasciato accese tornano sue: prima restavano accese per sempre
    func advReclaim() {
        let was = d.stringArray(forKey: "advFixed") ?? []
        guard !was.isEmpty else { return }
        d.removeObject(forKey: "advFixed")
        for (name, on, _, _) in Self.advMods where was.contains(name) && cur.dsp[keyPath: on] { advOwned.insert(name) }
        saveAdvOwned()
    }
    /// 0.47.3 una volta sola: De-esser ed EQ dinamico rimasti accesi dal passaggio ad «Acceso fisso» e poi di nuovo a «Decide lui»
    func dspOrphans() {
        guard d.object(forKey: "pulizia0473") == nil else { return }
        d.set(true, forKey: "pulizia0473")
        guard sup.on, sup.active("DSP"), advOwned.isEmpty, cur.dsp.dessOn || cur.dsp.dynOn else { return }
        cur.dsp.dessOn = false; cur.dsp.dynOn = false
        applyDSP(); refreshCurve(); saveState()
        Log.write("DSP: spenti De-esser ed EQ dinamico rimasti accesi senza padrone")
        diaryEvent("Spenti De-esser ed EQ dinamico: erano rimasti accesi per errore", who: "Supervisore")
    }
    /// Rimetti come prima: spegne le funzioni accese dal Consigliere, con i valori di prima
    func advisorRestoreDSP() {
        guard !advOwned.isEmpty else { return }
        let names = advOwned.sorted()
        for n in names { advRelease(n) }
        saveAdvOwned(); applyDSP(); refreshCurve(); saveState()
        Log.write("consigliere DSP: rimesso come prima (\(names.joined(separator: ", ")))")
        flash("DSP come prima: spente \(names.joined(separator: ", "))")
        showAdvisorDSP()
    }
    func advisorSetDSP(_ on: Bool) {
        d.set(on, forKey: "advisorDSP")
        Log.write("consigliere DSP: \(on ? "permesso" : "non permesso")")
        if !on { advisorRestoreDSP() }
        flash(on ? (advAuto ? "Il Consigliere può usare anche il DSP (dosi piccole, piano)" : "Il Consigliere userà il DSP quando lo accendi") : "Il Consigliere non usa più il DSP")
        showAdvisorDSP()
    }
    func advDSPText(_ name: String) -> String {
        func pc(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }
        switch name {
        case "EQ dinamico": return String(format: "EQ dinamico −%.1f dB", cur.dsp.dynRange)
        case "Calore": return String(format: "Calore %.1f dB", cur.dsp.warmDb)
        case "Voce": return String(format: "Voce %.1f dB", cur.dsp.voiceDb)
        case "De-esser": return "De-esser " + pc(cur.dsp.dess)
        case "Brillantezza": return "Brillantezza " + pc(cur.dsp.exc)
        case "Presenza": return String(format: "Presenza +%.1f dB", cur.dsp.presDb)
        case "Bassi": return String(format: "Bassi +%.1f dB", cur.dsp.bassDb)
        case "Acuti": return String(format: "Acuti +%.1f dB", cur.dsp.trebleDb)
        case "Loudness": return "Loudness " + pc(cur.dsp.loudStrength)
        case "Respiro": return "Respiro " + pc(cur.dsp.respSize)
        case "Punch": return "Punch " + pc(cur.dsp.punch)
        case "Compressore": return "Compressore Dolce"
        case "Livello intelligente": return "Livello intelligente " + pc(cur.dsp.agcAmount)
        case "Anti-distorsione":
            let p = eqc_protect_db(audio.dsp)
            return p < -0.1 ? String(format: "Anti-distorsione %.1f dB", p).replacingOccurrences(of: "-", with: "−") : "Anti-distorsione (ferma)"
        default: return "Bassi+ " + pc(cur.dsp.bplus)
        }
    }
    func showAdvisorDSP() {
        let line: String
        if !advDSP { line = "spento: il Consigliere cambia solo i suoi filtri" }
        else if advOwned.isEmpty && !autoDspNames.isEmpty { line = "scelti da solo: " + autoDspNames.joined(separator: ", ") }   // 0.47.0
        else if advOwned.isEmpty { line = advAuto ? "nessuna funzione DSP serve adesso" : "accendi il Consigliere per farlo lavorare" }
        else { line = (supDSPActive ? "S · accese dal Supervisore: " : "accese dal Consigliere: ") + advOwned.sorted().map { advDSPText($0) }.joined(separator: " · ").replacingOccurrences(of: ".", with: ",") }
        filtersPanel.showAdvisorDSP(on: advDSP, line: line, canRestore: !advOwned.isEmpty, allowed: Set(Self.advMods.map { $0.0 }).subtracting(advExcluded), all: advAll)
    }

    func advisorAccept() {
        guard advResult.ready else { return }
        pushUndo()
        cur.advisor = advResult.targets
        Log.write("consigliere accettato: " + cur.advisor.filter { $0.enabled && ($0.isPass || abs($0.gain) >= 0.05) }.map { $0.summary }.joined(separator: ", "))
        applyFilters(); refreshCurve(); saveState()
        flash("Consigliere: filtri messi")
    }
    /// 0.13.4 interruttore Voce del Consigliere (spento all'inizio)
    var advVoice: Bool { d.bool(forKey: "advVoice") }
    func advisorSetVoice(_ on: Bool) {
        d.set(on, forKey: "advVoice")
        Log.write("consigliere voce: \(on ? "acceso" : "spento")")
        advResult = advisor.analyse(advisorContext())
        flash(on ? "Voce: con il parlato il Consigliere rende la voce più chiara (da solo, piano)" : "Voce spenta")
    }
    /// totale dei filtri nei posti del Consigliere (da quanto a quanto cambia la curva)
    private var advTotalCache: ([UserFilter], String) = ([], "")
    func advTotal() -> String {
        if advTotalCache.0 == cur.advisor { return advTotalCache.1 }
        var txt = ""
        if cur.advisor.contains(where: { $0.enabled && ($0.isPass || abs($0.gain) >= 0.05) }), let tmp = eqc_create(48000) {
            var a = [eqc_ufilter](repeating: { var o = UserFilter(); o.enabled = false; return o.c }(), count: FiltersPanel.maxMine)
            a += cur.advisor.prefix(5).map { $0.c }
            eqc_set_user(tmp, &a, Int32(a.count))
            let fr: [Double] = (0..<120).map { 20 * pow(1000, Double($0) / 119) }
            var o = [Double](repeating: 0, count: fr.count)
            eqc_group_response(tmp, Int32(EQC_GROUP_FILTERS), fr, &o, Int32(o.count))
            eqc_destroy(tmp)
            let lo = o.min() ?? 0, hi = o.max() ?? 0
            txt = "da \(Self.dbText(min(0, lo))) a \(Self.dbText(max(0, hi)))"
        }
        advTotalCache = (cur.advisor, txt)
        return txt
    }
    /// i filtri nei posti del Consigliere sono suoi (non di un preset)
    var advMine: Bool { cur.advFrom.isEmpty || cur.advFrom == "Consigliere" }
    /// Togli: toglie i filtri nei posti del Consigliere (es. quelli di un preset). Se il Consigliere e' acceso riparte da zero.
    func advisorClear() {
        pushUndo()
        let what = advMine ? "del Consigliere" : cur.advFrom
        cur.advisor = advAuto ? Advisor.slots() : []
        cur.advFrom = advAuto ? "Consigliere" : ""
        applyFilters(); refreshCurve(); saveState()
        Log.write("consigliere: tolti i filtri \(what)")
        flash("Tolti i filtri " + (what.hasPrefix("preset") ? "del " : "") + what)
    }
    /// dimentica le funzioni DSP accese dal Consigliere senza rimettere valori (il setup e' gia' nuovo: preset o Reset)
    func advForgetDSP() {
        guard !advOwned.isEmpty || advBackup != nil else { return }
        advOwned = []; advBackup = nil; saveAdvOwned()
    }
    /// un preset (o Reset, o la memoria dell'uscita) ha messo un setup nuovo: il Consigliere si spegne se il preset ha i suoi filtri
    func advisorAfterNewSetup(name: String, reset: Bool) -> String {
        advForgetDSP()
        // 0.21.0 col Supervisore che guida i Filtri, o col Consigliere acceso su un preset: i filtri automatici vecchi salvati nel preset non contano
        // (un passa-alto a 65 Hz rimasto in un preset tagliava i bassi, e il Consigliere si spegneva senza farlo notare)
        if sup.active("Filtri") || (advAuto && !reset) {
            if !advAuto { advAuto = true; d.set(true, forKey: "advisorAuto") }
            let old = cur.advisor.contains { $0.enabled && ($0.isPass || abs($0.gain) >= 0.05) }
            cur.advisor = Advisor.slots(); cur.advFrom = "Consigliere"
            advLockTargets = nil; advLockAt = Date()   // riascolta il brano e decide di nuovo
            Log.write("nuovo setup: filtri automatici da zero" + (old ? " (scartati quelli salvati nel preset)" : ""))
            return ""
        }
        if !cur.advisor.isEmpty && !reset && (cur.advFrom.isEmpty || cur.advFrom == "Consigliere") {
            cur.advFrom = name.isEmpty ? "preset" : "preset «\(name)»"
        }
        var note = ""
        if advAuto && (reset || !cur.advisor.isEmpty) {
            advAuto = false; d.set(false, forKey: "advisorAuto")
            Log.write("consigliere spento: \(reset ? "Reset" : "il preset ha i suoi filtri")")
            note = reset ? " · Consigliere spento" : " · Consigliere spento (il preset ha i suoi filtri)"
        } else if advAuto { cur.advisor = Advisor.slots(); cur.advFrom = "Consigliere" }
        return note
    }
    /// l'interruttore: acceso = lavora da solo; spento = toglie i suoi filtri e le funzioni DSP che aveva acceso
    func advisorSetAuto(_ on: Bool) {
        advAuto = on; d.set(on, forKey: "advisorAuto")
        Log.write("consigliere: \(on ? "acceso" : "spento")")
        if on {
            if !advMine || cur.advisor.count != 5 { pushUndo(); cur.advisor = Advisor.slots() }
            cur.advFrom = "Consigliere"
            flash("Consigliere acceso: regola da solo, piano (0,4 dB/s), al massimo ±3 dB")
        } else {
            if advMine && !cur.advisor.isEmpty { pushUndo(); cur.advisor = []; cur.advFrom = "" }
            if !advOwned.isEmpty { for n in advOwned.sorted() { advRelease(n) }; saveAdvOwned(); applyDSP() }
            flash("Consigliere spento: suoi filtri tolti")
        }
        applyFilters(); refreshCurve(); saveState(); showAdvisorDSP()
    }
    /// Scheda Confronto: spettri medi di ingresso e uscita, differenza, diagnosi (20 volte al secondo, disegno 4 volte)
    func tickCompare() {
        let n = Spectrum.n, rate = audio.sampleRate
        if let t = testCompare { cmp.feed(inDb: t.0, outDb: t.1, k: 1) }   // solo per la foto automatica
        else {
        cmp.feed(inDb: fft.octave(audio.recentIn(n), rate: rate, fraction: CompareMeter.fraction),
                 outDb: fft.octave(audio.recent(n), rate: rate, fraction: CompareMeter.fraction), k: 0.05)
        }
        cmpTicks += 1
        guard cmpTicks % 5 == 0 else { return }
        let fr = cmp.freqs, a = cmp.inDb, b0 = cmp.outDb
        guard a.count == fr.count else { return }
        var ex = [Double](repeating: 0, count: fr.count)
        eqc_response(audio.dsp, fr, &ex, Int32(ex.count))
        let hr = eqc_headroom_db(audio.dsp), lvl = cur.level + hr
        // solo la forma: si toglie il volume medio (mediana della differenza dove c'e' musica)
        let valid = fr.indices.filter { a[$0] > -85 && b0[$0] > -85 }
        func median(_ v: [Double]) -> Double { v.isEmpty ? 0 : v.sorted()[v.count / 2] }
        let shape = comparePanel.shapeOnly
        let g = shape ? median(valid.map { b0[$0] - a[$0] }) : 0
        let ge = shape ? median(valid.map { ex[$0] + lvl }) : 0
        // senza «Mostra anche il Livello»: tolgo il volume totale noto (Livello + profilo cuffia + Tetto), cosi' si vede la forma dei filtri
        let levelOff = (!shape && !comparePanel.withLevel && !bypass && powered) ? cur.level + lastPre + hr : 0
        let b = b0.map { $0 - g - levelOff }
        let v = comparePanel.view
        v.freqs = fr; v.inDb = a; v.outDb = b
        // differenza solo dove il brano ha suono: dove e' quasi vuoto (es. sopra 16 kHz nello streaming) non vuol dire niente
        let inTop = valid.map { a[$0] }.max() ?? -60
        v.diff = fr.indices.map { i in a[i] > max(-85, inTop - 50) ? max(-30, min(30, b[i] - a[i])) : .nan }
        let empty = fr.indices.filter { fr[$0] > 8000 && v.diff[$0].isNaN }.first.map { fr[$0] }
        emptyAbove = empty
        v.expected = (bypass || !powered) ? ex.map { _ in 0 } : ex.map { $0 + lvl - ge - levelOff }   // in Bypass la curva applicata e' piatta
        v.needsDisplay = true
        func avg(_ lo: Double, _ hi: Double) -> Double? {
            let idx = fr.indices.filter { fr[$0] >= lo && fr[$0] < hi && a[$0] > -85 }
            guard !idx.isEmpty else { return nil }
            return idx.map { b[$0] - a[$0] }.reduce(0, +) / Double(idx.count)
        }
        func f1(_ x: Double) -> String { String(format: "%+.1f", x).replacingOccurrences(of: "-", with: "−").replacingOccurrences(of: ".", with: ",") }
        if bypass || !powered { comparePanel.summary.stringValue = "EQPec è in Bypass o spento: le due curve sono uguali." }
        else if let lo = avg(20, 150), let mi = avg(300, 3000), let hi = avg(5000, 16000) {
            var parts = ["Livello \(f1(cur.level))"]
            if abs(lastPre) >= 0.05 { parts.append((loudBass > 0.05 ? "profilo cuffia e loudness " : "profilo cuffia ") + f1(lastPre)) }
            if hr < -0.05 { parts.append("Tetto \(f1(hr))") }
            if advPreNow < -0.05 { parts.append("spazio per il Consigliere \(f1(advPreNow))") }
            if inTrim < -0.05 { parts.append("ingresso sopra 0 dB \(f1(inTrim))") }
            let total = "Livello complessivo: \(f1(cur.level + lastPre + hr + advPreNow + inTrim)) dB (" + parts.joined(separator: ", ") + ")" + (abs(levelOff) >= 0.05 ? " · tolto dal disegno: vedi solo cosa fanno filtri e DSP" : "")
            comparePanel.summary.stringValue = (shape
                ? "Solo la forma (volume medio tolto): bassi \(f1(lo)) dB · medi \(f1(mi)) dB · alti \(f1(hi)) dB rispetto al brano."
                : "Rispetto al brano originale: bassi \(f1(lo)) dB · medi \(f1(mi)) dB · alti \(f1(hi)) dB (fra bassi e medi \(f1(lo - mi)), fra alti e medi \(f1(hi - mi))).")
                + "\n" + total + (emptyAbove.map { " · sopra \(Self.khzText($0)) il brano è quasi vuoto (tipico dello streaming): lì vedi solo quello che aggiungono le tue impostazioni" } ?? "")
        } else { comparePanel.summary.stringValue = "Fai partire un brano: qui vedi il brano originale e come lo ascolti con le tue impostazioni." }
        guard diagOn, cmpTicks % 20 == 0 else { return }
        // diagnosi (ogni secondo)
        var lines: [String] = []
        let raw = audio.recentIn(n)
        var run = 0, clipsIn = 0
        for x in raw { if abs(x) >= 0.995 { run += 1; if run == 3 { clipsIn += 1 } } else { run = 0 } }
        lines.append(clipsIn > 0 ? "Nel brano: \(clipsIn) picchi già tagliati (clip) nella registrazione: questa distorsione non dipende da EQPec."
                                 : "Nel brano: nessun picco tagliato nella registrazione.")
        // misura vera: uscita meno ingresso passato per la stessa catena lineare (ritardo allineato, guadagno stimato)
        if diagEngine == nil { diagEngine = eqc_create(max(8000, rate)) }
        var lag: Int32 = 0
        let nd = audio.distN, st = audio.recentStereo(nd)   // 0.16.6 in stereo, stesso tratto per ingresso e uscita
        let m = soundStill < 1 ? -1 : eqc_distortion_stereo(diagEngine, audio.dsp, st.inL, st.inR, st.outL, st.outR, Int32(nd), &lag)
        if m >= 0 { diagHist.append(m); if diagHist.count > 5 { diagHist.removeFirst() } }
        let added = diagHist.isEmpty ? 0 : diagHist.sorted()[diagHist.count / 2]   // mediana degli ultimi 5 secondi
        let hard = UInt(eqc_hard_clips(audio.dsp)), newHard = hard &- lastHardDiag; lastHardDiag = hard
        let pct = String(format: added < 0.1 ? "%.2f" : "%.1f", added).replacingOccurrences(of: ".", with: ",")
        let judge = added < 0.3 ? "inaudibile" : added < 1.5 ? "leggera" : "udibile"
        var causes: [String] = []
        if newHard > 0 { causes.append("clip in uscita (\(newHard) \(newHard == 1 ? "campione" : "campioni") oltre 0 dB: abbassa il Livello o metti la soglia a −0,5 dB)") }
        if limRed > 0.3 { causes.append(String(format: "limitatore che lavora (−%.1f dB)", limRed)) }
        let dsp = cur.dsp
        if dsp.warmOn { causes.append("Calore") }
        if dsp.satOn || (dsp.colorOn && DSPData.colors[max(0, min(DSPData.colors.count - 1, dsp.colorPreset))].sat > 0) { causes.append("Saturazione (armoniche volute)") }
        if dsp.airOn { causes.append("Aria (armoniche volute sopra 10 kHz)") }
        if dsp.elecOn && (dsp.elecPre >= 0 || dsp.elecFin >= 0) { causes.append("Elettronica (armoniche volute)") }
        if dsp.bplusOn { causes.append("Bassi+") }
        if dsp.punchOn { causes.append("Punch") }
        if cur.limType == 3 || cur.limType == 4 { causes.append(cur.limType == 3 ? "limitatore Valvolare" : "limitatore Nastro") }
        causes += DACPanel.shared.activeNames()   // 0.21.1 anche Timbro, armoniche, nastro e DAC: prima diceva «nessuna causa» con le armoniche accese
        if !powered { lines.append("EQPec è spento: nessuna aggiunta."); comparePanel.diagText.stringValue = lines.joined(separator: "\n"); return }
        if bypass {
            lines.append(added < 0.3 ? "EQPec in Bypass: nessuna aggiunta (\(pct)%). Se senti distorsione, è nel brano o dopo EQPec."
                                     : "EQPec in Bypass: differenza \(pct)% fra ingresso e uscita (controlla il registro: possibili buchi del ponte).")
            if m < 0 { lines.append("Misura in attesa: serve musica (adesso c'è silenzio).") }
            comparePanel.diagText.stringValue = lines.joined(separator: "\n"); return
        }
        lines.append("Aggiunta da EQPec: circa \(pct)% (\(judge))" + (causes.isEmpty ? ": nessuna causa attiva." : ". Da dove viene: " + causes.joined(separator: ", ") + "."))
        let mixers = [(dsp.xfeedOn, "Crossfeed"), (dsp.ambOn, "Ambiente"), (dsp.convOn, "Convoluzione"), (roomOn, "Epidauro"), (dsp.linOn, "Preciso"), (dsp.dynOn, "EQ dinamico"),
                      (dsp.compOn, "Compressore"), (dsp.agcOn, "Livello intelligente"), (dsp.balOn, "Bilanciamento"), (dsp.voiceOn, "Voce"),
                      (dsp.msOn, "Mid/Side"), (dsp.respOn, "Respiro"), (dsp.dessOn, "De-esser"), (dsp.excOn, "Brillantezza"), (dsp.delayL > 0 || dsp.delayR > 0 || dsp.swapLR, "casse vere")].filter { $0.0 }.map { $0.1 }
        if !mixers.isEmpty { lines.append("Con " + mixers.joined(separator: ", ") + " accesi il numero è più alto del vero: mescolano i canali o alzano e abbassano il volume da soli mentre lavorano. Non è distorsione.") }
        if m < 0 { lines.append("Misura in attesa: serve musica (adesso c'è silenzio).") }
        comparePanel.diagText.stringValue = lines.joined(separator: "\n")
        if added >= 1.5 || newHard > 0 { Log.write("diagnosi: aggiunta \(pct)% · " + causes.joined(separator: ", ")) }
    }

    // ---- 0.16.0 il Consigliere decide anche il carattere (Timbro): regole, non una rete neurale ----
    var aiTicks = 0
    // 0.16.3 Consigliere sulla Palette, piu' intelligente:
    // - corregge solo quello che i filtri del Consigliere NON hanno gia' corretto (prima correggevano tutti e due: effetto doppio);
    // - decide per brano: un obiettivo nuovo vale solo se resta uguale in due misure di fila (niente su e giu');
    // - si muove piano, mezzo dB ogni 5 secondi, e con limiti moderati.
    var aiGoal: [String: Double] = [:], aiCand: [String: Double] = [:], aiTrack = "", aiSaid = "\u{1}"
    func aiTimbre(_ r: Advisor.Result) {
        let bySup = supPaletteActive   // 0.17.0 col Supervisore: solo la Palette (il Timbro lo guida lui)
        guard (DACPanel.shared.aiOn && !sup.on) || bySup, r.ready, r.confident, audio.running, !bypass, powered else { return }   // 0.18.1 un solo capo
        aiTicks += 1
        guard aiTicks % 10 == 0 else { return }   // ogni 5 secondi circa
        if nowPlaying != aiTrack { aiTrack = nowPlaying; aiCand = [:]; aiLockAt = Date() }   // brano nuovo: si riascolta, ma senza azzerare (niente salti)
        // 0.18.3 decide all'inizio del brano (25 s) e poi sta fermo: non insegue i passaggi musica/voce. Senza brano (video) idem.
        let aiLocked = !aiGoal.isEmpty && Date().timeIntervalSince(aiLockAt) > 25
        let dB = r.dev["bass"] ?? 0, dP = r.dev["pres"] ?? 0, dS = r.dev["sib"] ?? 0, dA = r.dev["air"] ?? 0
        // quanto hanno gia' corretto i filtri del Consigliere (posti: 1 bassi, 2 medi, 3 alti, 4 sibilanti)
        let a = cur.advisor
        func g(_ i: Int) -> Double { advAuto && i < a.count && a[i].enabled ? a[i].gain : 0 }
        let rB = -dB - g(1), rP = -dP - g(2), rS = -dS - g(4), rA = -dA - g(3)   // resto da correggere (positivo = alzare)
        func dead(_ v: Double, _ z: Double) -> Double { abs(v) <= z ? 0 : v - (v > 0 ? z : -z) }
        func half(_ v: Double) -> Double { (v * 2).rounded() / 2 }
        var why: [String] = []
        let bass = max(-4, min(4, dead(rB, 1.5) * 0.6))
        let pres = max(-3, min(3, dead(rP, 1.5) * 0.6))
        // 0.49.7 filtri e Palette insieme non tolgono agli alti piu' di hiCutMax: prima la Palette continuava il taglio dove i filtri si fermavano
        let room: Double = max(0, Advisor.hiCutMax - max(0, -g(3)) - max(0, -g(4)))
        let sib = min(0, max(-min(4, room), dead(rS, 2) * 0.6))
        let air = dS > 2 ? 0 : max(-min(2, room + sib), min(5, dead(rA, 2) * 0.6))
        if bass != 0 { why.append(bass > 0 ? "bassi ancora magri" : "bassi ancora gonfi") }
        if pres != 0 { why.append(pres > 0 ? "medi ancora velati" : "medi ancora duri") }
        if sib != 0 { why.append("sibilanti ancora forti") }
        if air != 0 { why.append(air > 0 ? "alti ancora spenti" : "alti ancora troppo brillanti") }
        let sc = r.scene.lowercased()
        let scena = sc.contains("voce") || sc.contains("parlato") ? 0.3 : sc.contains("classica") || sc.contains("barocc") ? 1.5 : 1.0
        var want: [String: Double] = ["timColore": 0, "timAttacco": 0, "timAria": 0, "timScena": scena,
                                      "pal1": half(bass), "pal3": half(pres), "pal4": half(sib), "pal5": half(air)]
        if bySup {
            for k in ["timColore", "timAttacco", "timAria", "timScena"] { want[k] = nil }
            want["pal0"] = 0; want["pal2"] = 0   // 0.49.5 Profondita' e Calore messi a mano restavano li' per sempre
        }
        for k in ["pal1", "pal3", "pal4", "pal5"] { if let v = want[k], v > 0 { want[k] = (v * supBoostScale * 2).rounded() / 2 } }   // 0.18.1 somma entro +6 dB
        if airScene { for k in ["pal3", "pal4"] { if let v = want[k] { want[k] = max(-1, v) } } }   // 0.31.0
        // un obiettivo nuovo conta solo se la misura dopo lo conferma (entro 1 dB)
        let confirmed = !aiCand.isEmpty && want.allSatisfy { abs(($0.value) - (aiCand[$0.key] ?? 99)) <= 1.0 }
        aiCand = want
        if aiGoal.isEmpty || (confirmed && !aiLocked) {
            aiGoal = want
        }
        if bySup { aiGoal = aiGoal.filter { $0.key.hasPrefix("pal") } }
        if aiLocked && aiSaid != aiTrack {   // 0.20.1 nel diario una volta sola per brano, a decisione presa, e con i numeri
            aiSaid = aiTrack
            let parts: [String] = [("pal1", "bassi"), ("pal3", "medi"), ("pal4", "sibilanti"), ("pal5", "aria")].compactMap { (k: String, n: String) -> String? in
                guard let v = aiGoal[k], abs(v) >= 0.25 else { return nil }
                return n + String(format: " %+.1f dB", v).replacingOccurrences(of: "-", with: "−").replacingOccurrences(of: ".", with: ",")
            }
            diaryEvent("Palette decisa per questo brano: " + (parts.isEmpty ? "nessun ritocco" : parts.joined(separator: ", ")), who: bySup ? "Supervisore" : "Consigliere")
        }
        // passo piccolo verso l'obiettivo
        var step: [String: Double] = [:]
        for (k, v) in aiGoal {
            let now = UserDefaults.standard.double(forKey: k)
            step[k] = abs(v - now) <= 0.5 ? v : now + (v > now ? 0.5 : -0.5)
        }
        DACPanel.shared.aiSet(step, force: bySup, why: r.scene + ": " + (why.isEmpty ? "i filtri del Consigliere bastano, la Palette resta piatta" : why.joined(separator: ", ")) + " · solo regolazioni pulite, cambi lenti")
    }

    // ---- 0.16.0 test alla cieca (ABX) ----
    var abxMode = 0, abxX = 0, abxTrials = 0, abxRight = 0, abxPlaying = -1
    func abxPlay(_ k: Int) {   // 0 = A, 1 = B
        abxPlaying = k
        if abxMode == 0 {   // A = EQPec, B = originale allo stesso volume
            let wantBypass = k == 1
            if wantBypass != bypass {
                eqc_set_bypass_matched(audio.dsp, 1)
                toggleBypass()
                if !bypass { eqc_set_bypass_matched(audio.dsp, DACPanel.shared.bypassMatchedSetting ? 1 : 0) }
            }
        } else if abxMode == 2 {   // 0.34.0 due DAC: stesso silenzio a ogni cambio, qualunque sia il DAC, cosi' il passaggio non svela niente
            if bypass { toggleBypass() }
            abxTok += 1
            let tok = abxTok, p = analysisPanel
            audio.setVolumeGain(0)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                guard let self = self, tok == self.abxTok else { return }
                DACPanel.shared.setTest(k == 0 ? p.dacA.indexOfSelectedItem : p.dacB.indexOfSelectedItem)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                guard let self = self, tok == self.abxTok else { return }
                self.vol.update()
            }
        } else {            // A e B: le due memorie di EQPec
            if bypass { toggleBypass() }
            selectSlot(k, quiet: true)
        }
    }
    var abxTok = 0
    /// fine della prova fra DAC: torna quello di prima
    func abxDacEnd() {
        guard abxMode == 2, DACPanel.shared.testSet != nil || abxPlaying >= 0 else { return }
        abxTok += 1; abxPlaying = -1
        DACPanel.shared.setTest(nil); vol.update()
        analysisPanel.abxPlayingMark(-1)
    }
    func abx(_ act: Int) {   // 0 A, 1 B, 2 X, 3 risposta "X e' A", 4 risposta "X e' B", 5 nuovo test, 10/11 modo
        let p = analysisPanel
        if act == 13 || act == 14 { garaEnd(restore: true); abxDacEnd(); abxMode = 3; garaSaporiMode = act == 14; garaStart(); return }
        if act >= 10 { garaEnd(restore: true) }
        if abxMode == 3 && act <= 5 { garaAct(act); return }
        switch act {
        case 10, 11, 12: abxDacEnd(); abxMode = act - 10; abx(5); return
        case 5: abxDacEnd(); abxTrials = 0; abxRight = 0; abxX = Int.random(in: 0...1)
        case 0, 1: abxPlay(act)
        case 2: abxPlay(abxX)
        case 3, 4:
            abxTrials += 1
            if (act - 3) == abxX { abxRight += 1 }
            abxX = Int.random(in: 0...1)
            abxPlay(abxX)   // si riparte subito con la nuova X, senza dire quale
        default: break
        }
        // probabilita' di fare almeno questo punteggio tirando a indovinare
        var pChance = 0.0
        if abxTrials > 0 {
            for k in abxRight...abxTrials {
                var c = 1.0
                for i in 0..<k { c *= Double(abxTrials - i) / Double(i + 1) }
                pChance += c * pow(0.5, Double(abxTrials))
            }
        }
        var names = abxMode == 0 ? ("EQPec", "originale") : ("memoria A", "memoria B")
        if abxMode == 2 {
            let i = max(0, p.dacA.indexOfSelectedItem), j = max(0, p.dacB.indexOfSelectedItem)
            names = (DacMap.short(DACModel.all[i].name), DacMap.short(DACModel.all[j].name))
        }
        var t = "A = \(names.0), B = \(names.1). Ascolta A e B, poi X (uno dei due, non ti dico quale) e indovina."
        if abxTrials > 0 {
            t = String(format: "Giuste %d su %d · tirando a indovinare succederebbe nel %.0f%% dei casi", abxRight, abxTrials, pChance * 100)
            if abxTrials >= 8 { t += pChance < 0.05 ? " → la differenza la senti davvero" : " → per ora potrebbe essere fortuna: continua" }
        }
        p.abxText.stringValue = t
        p.abxPlayingMark(abxPlaying == -1 ? -1 : (act == 2 || act == 3 || act == 4) ? 2 : abxPlaying)
    }

    // ---- 0.15.0 Analisi ----
    // 0.16.3 loudness fisiologico: segue il volume del Mac (riferimento: 80%). Spegnibile dal menu Audio.
    var loudBass = 0.0, loudTreble = 0.0, advPreNow = 0.0
    var loudOn: Bool { UserDefaults.standard.bool(forKey: "loudOn164") }   // 0.16.4 spento di serie: si accende dal menu Audio
    weak var loudItem: NSMenuItem? = nil
    /// 0.20.0 «Spegni tutti» spegne anche il Loudness automatico del menu Audio
    func loudAutoOff() {
        guard loudOn else { return }
        UserDefaults.standard.set(false, forKey: "loudOn164"); loudItem?.state = .off
        tickLoudness()
    }
    func tickLoudness() {
        var b = 0.0, t = 0.0
        if loudOn && powered && audio.running && volSlider.doubleValue > 0.01 {   // volume non ancora letto: niente loudness
            let s = volSlider.doubleValue
            let att = min(0, 40 * log10(s / 0.8))            // quanto piu' piano del riferimento (dB, stima)
            b = min(6, -att * 0.25); t = min(2.5, -att * 0.1)   // 0.16.3 piu' delicato
            b = (b * 2).rounded() / 2; t = (t * 2).rounded() / 2   // a mezzi dB: niente ricalcoli continui
        }
        if b != loudBass || t != loudTreble {
            loudBass = b; loudTreble = t
            applyParam(); refreshCurve()
            Log.write(String(format: "loudness: bassi %+.1f dB, aria %+.1f dB (volume %d%%)", b, t, Int(volSlider.doubleValue * 100)))
        }
    }
    @objc func toggleLoudness(_ m: NSMenuItem) {
        UserDefaults.standard.set(!loudOn, forKey: "loudOn164"); m.state = loudOn ? .on : .off
        tickLoudness(); applyDSP()
    }

    // 0.16.3 volume d'ingresso giusto: se il brano arriva sopra 0 dB (Musica in virgola mobile), si abbassa l'ingresso
    // di quanto serve, prima di tutto il resto, cosi' il limitatore non deve schiacciare. Si azzera a ogni brano.
    var inTrim = 0.0, inTrimTrack = ""
    func tickInputTrim() {
        guard powered, audio.running else { return }
        if nowPlaying != inTrimTrack { inTrimTrack = nowPlaying; if inTrim != 0 { inTrim = 0; eqc_set_input_trim(audio.dsp, 0) } }
        let over = inHold > 1.0 ? 20 * log10(inHold) : 0
        let want = over > 0.1 ? -((over + 1.5) * 2).rounded(.up) / 2 : 0   // 0.16.6 margine 1,5 dB: fra un campione e l'altro i picchi veri salgono ancora
        if want < inTrim - 0.01 {
            inTrim = max(-12, want); eqc_set_input_trim(audio.dsp, inTrim)
            Log.write(String(format: "ingresso sopra 0 dB (%+.1f dB): abbassato di %.1f dB prima di EQPec", over, -inTrim))
        }
    }

    // 0.16.3 regolazioni per disco: quando cambia disco, salva quelle del disco di prima e rimette quelle del nuovo, se ci sono.
    // La cuffia (profilo) resta quella in uso: cambia la musica, non le cuffie.
    var albumMemOn: Bool { UserDefaults.standard.bool(forKey: "albumMem") }
    var albumKey = "", albumSaved: Setup?, albumTicks = 0
    @objc func toggleAlbumMemory(_ m: NSMenuItem) {
        UserDefaults.standard.set(!albumMemOn, forKey: "albumMem"); m.state = albumMemOn ? .on : .off
        flash(albumMemOn ? "Ricordo le regolazioni per ogni disco" : "Non ricordo più le regolazioni per disco")
    }
    private func albumStore() -> [String: Data] { UserDefaults.standard.dictionary(forKey: "albumSetups") as? [String: Data] ?? [:] }
    private func albumSave(_ key: String) {
        guard !key.isEmpty, let d = try? JSONEncoder().encode(cur) else { return }
        var st = albumStore(); st[key] = d
        if st.count > 300 { st.removeValue(forKey: st.keys.sorted().first!) }
        UserDefaults.standard.set(st, forKey: "albumSetups"); albumSaved = cur
    }
    func tickAlbumMemory() {
        guard albumMemOn, !musicErr, !(demiurgo && tasteOn) else { albumKey = ""; return }   // 0.41.0 col Demiurgo i gusti li tiene lui: le due memorie si pestavano i piedi
        let artist = nowPlaying.components(separatedBy: "  —  ").dropFirst().first ?? ""
        let key = lastAlbum.isEmpty ? "" : artist + " | " + lastAlbum
        albumTicks += 1
        if key == albumKey {   // stesso disco: ogni 10 s, se hai cambiato qualcosa, lo ricordo
            if albumTicks % 20 == 0, cur != albumSaved { albumSave(key) }
            return
        }
        if !albumKey.isEmpty && cur != albumSaved { albumSave(albumKey) }
        albumKey = key; albumSaved = nil
        guard !key.isEmpty, let d = albumStore()[key], var st = try? JSONDecoder().decode(Setup.self, from: d) else { albumSaved = cur; return }
        st.profile = cur.profile
        cur = st; albumSaved = st
        applySetup(); saveState(); refreshCurve()
        flash("Disco «\(lastAlbum)»: rimesse le tue regolazioni")
        Log.write("regolazioni per disco: rimesse per \(key)")
    }

    // 0.16.3 misuratore di dinamica: blocchi di 3 s dall'inizio del brano (al massimo 10 minuti)
    var drBlocks: [Float] = []
    var drIn = -1.0, drOut = -1.0
    func tickDR() {
        let b = audio.takeDR()
        guard !b.isEmpty else { return }
        drBlocks += b
        if drBlocks.count > 8 * 200 { drBlocks.removeFirst(drBlocks.count - 8 * 200) }
        let n = Int32(drBlocks.count / 8)
        drIn = drBlocks.withUnsafeBufferPointer { eqc_dr($0.baseAddress, n, 0) }
        // 0.16.4 il numero "dopo EQPec" si ricava blocco per blocco: se il Livello o il volume automatico si muovono durante
        // il brano, il DR semplice dell'uscita scendeva anche senza nessuna compressione (falso allarme)
        let delta = drBlocks.withUnsafeBufferPointer { eqc_dr_delta($0.baseAddress, n) }
        drOut = drIn < 0 ? -1 : drIn + delta
        let t: String
        if drIn < 0 { t = "Dinamica: misuro… (servono 15 secondi di musica)" }
        else {
            let lost = drIn - drOut
            // 0.16.7 sotto 1 punto: invariata; 1-2,5: l'equalizzazione sposta un po' i picchi (non e' compressione); oltre: comprime
            let note = bypass ? "" : lost >= 2.5 ? " · EQPec comprime" : lost >= 1 ? " · quasi invariata (l'EQ sposta un po' i picchi)" : lost <= -2.5 ? " · EQPec apre" : lost <= -1 ? " · quasi invariata" : " · invariata"
            t = String(format: "Dinamica: brano DR %.0f → dopo EQPec DR %.0f", drIn, drOut) + note
        }
        if analysisPanel.dynText.stringValue != t { analysisPanel.dynText.stringValue = t }
        analysisPanel.dynText.textColor = !bypass && drIn > 0 && drIn - drOut >= 2.5 ? Theme.amber : Theme.accent
    }

    /// 0.16.6 tutto quello che e' acceso adesso e cambia il suono (per capire da dove viene una misura strana)
    func activeAll() -> String {
        var a: [String] = []
        if !cur.profile.filters.isEmpty { a.append("profilo cuffia") }
        if cur.gains.contains(where: { abs($0) > 0.05 }) { a.append("Bande") }
        if cur.filters.contains(where: { $0.enabled }) { a.append("i tuoi Filtri") }
        if advAuto && cur.advisor.contains(where: { $0.enabled && ($0.isPass || abs($0.gain) >= 0.05) }) { a.append("filtri del Consigliere") }
        if cur.dsp.slOn { a.append("Suona come") }
        let pal = (0..<6).map { UserDefaults.standard.double(forKey: "pal\($0)") }
        if pal.contains(where: { abs($0) > 0.05 }) { a.append("Palette") }
        a += DACPanel.shared.activeNames()
        if DACPanel.shared.dacOn { a.append("DAC virtuale") }
        if inTrim < -0.05 { a.append(String(format: "ingresso abbassato %.1f dB", -inTrim)) }
        let pr = eqc_protect_db(audio.dsp); if pr < -0.05 { a.append(String(format: "protezione %.1f dB", pr)) }
        if limRed > 0.05 { a.append(String(format: "limitatore %.1f dB", limRed)) }
        return a.isEmpty ? "niente" : a.joined(separator: ", ")
    }
    var anaInSpec: [Float] = []
    /// 0.16.3 avviso sulla qualita' del brano: alti tagliati (streaming ridotto, audio di un video) o dinamica schiacciata
    func qualityNote() -> String? {
        var notes: [String] = []
        if anaInSpec.count == 200, let top = anaInSpec.max(), top > -70 {
            var cut = 20000.0
            for i in stride(from: 199, through: 0, by: -1) where anaInSpec[i] > top - 65 { cut = 20 * pow(1000, (Double(i) + 0.5) / 200); break }
            if cut < 15500 && !(trackCodec == "ALAC" && !nowPlaying.isEmpty) { notes.append(String(format: "sopra %.1f kHz non c'è niente (streaming in qualità ridotta o audio di un video): l'EQ non può ricreare quegli alti", cut / 1000).replacingOccurrences(of: ".", with: ",")) }
        }
        if drIn > 0 && drIn < 8.5 { notes.append(String(format: "è molto compresso già nel disco (DR %.0f): il «pompato» è nella registrazione, non in EQPec", drIn)) }
        return notes.isEmpty ? nil : "Il brano: " + notes.joined(separator: "; ") + "."
    }

    /// 0.16.3 analisi del solo DAC: cosa aggiunge il DAC virtuale (rumore, difetti, stadio d'uscita) e come cambia la forma
    func tickDacAnalysis(_ n: Int) {
        let p = analysisPanel
        guard DACPanel.shared.dacOn else {
            p.summary.stringValue = "Il DAC virtuale è spento: accendilo nella finestra DAC e Timbro (⌘D)."
            p.map.relDb = []; p.map.needsDisplay = true; p.causes.stringValue = ""; return
        }
        var di = [Float](repeating: 0, count: n), dout = [Float](repeating: 0, count: n)
        eqc_dac_capture(audio.dsp, &di, &dout, Int32(n))
        var sig = [Float](repeating: -160, count: 80), res = [Float](repeating: -160, count: 80)
        let m: Double = di.withUnsafeBufferPointer { ip in dout.withUnsafeBufferPointer { op in
            eqc_dac_map(anaEngine, audio.dsp, ip.baseAddress, op.baseAddress, Int32(n), &sig, &res, 80, 20, 20000) } }
        if m < 0 { p.summary.stringValue = "Per misurare serve musica: fai partire un brano."; p.map.relDb = []; p.map.needsDisplay = true; return }
        var rel = [Float](repeating: -200, count: 80)
        var worst = -1, worstV: Float = -200
        for i in 0..<80 where sig[i] > -90 {
            rel[i] = res[i] - sig[i]
            if res[i] < -100 { rel[i] = min(rel[i], -61); continue }
            if rel[i] > worstV { worstV = rel[i]; worst = i }
        }
        p.map.relDb = rel; p.map.needsDisplay = true
        let pct = String(format: m < 0.1 ? "%.3f" : "%.2f", m).replacingOccurrences(of: ".", with: ",")
        let judge = m < 0.3 ? "non si sente" : m < 1.5 ? "si sente appena" : "si sente"
        var s = "Il DAC aggiunge \(pct)% di suono che non c'era (rumore, difetti, stadio d'uscita): \(judge)."
        if worst >= 0 && m >= 0.3 { s += String(format: " Soprattutto a %@.", DSPPanel.hz(20 * pow(1000.0, (Double(worst) + 0.5) / 80))) }
        p.summary.stringValue = s
        // la forma: quanto il filtro del DAC (e il carattere) cambia gli alti
        let fr: [Double] = [5000, 10000, 15000, 19000]
        var o = [Double](repeating: 0, count: fr.count)
        eqc_dac_response(audio.dsp, fr, &o, Int32(fr.count))
        func f1(_ v: Double) -> String { (abs(v) < 0.05 ? "0,0" : String(format: "%+.1f", v).replacingOccurrences(of: ".", with: ",")) }
        var lines = ["La forma del DAC (filtro digitale, filtro analogico, carattere), rispetto a 1 kHz: 5 kHz \(f1(o[0])) dB · 10 kHz \(f1(o[1])) dB · 15 kHz \(f1(o[2])) dB · 19 kHz \(f1(o[3])) dB. Non è sporco: è il suo modo di suonare."]
        let dn = DACPanel.shared.activeNames().filter { $0.hasPrefix("stadio") || $0.hasPrefix("difetti") }
        lines.append(dn.isEmpty ? "Nessun difetto o stadio d'uscita acceso: il DAC è pulito." : "Accesi nel DAC: " + dn.joined(separator: ", ") + ".")
        p.causes.stringValue = lines.joined(separator: "\n")
    }

    func tickAnalysis() {
        anaTicks += 1
        let n = Spectrum.n, rate = audio.sampleRate
        if anaTicks % 2 == 0 {
            let x = audio.recentIn(n), y = audio.recent(n)
            var a = [Float](repeating: -160, count: 200), b = [Float](repeating: -160, count: 200)
            x.withUnsafeBufferPointer { p in eqc_spectrum(p.baseAddress, Int32(p.count), rate, &a, 200, 20, 20000) }
            y.withUnsafeBufferPointer { p in eqc_spectrum(p.baseAddress, Int32(p.count), rate, &b, 200, 20, 20000) }
            anaInSpec = a
            if analysisPanel.dacOnly {   // 0.16.3 cosa entra nel DAC e cosa ne esce
                var di = [Float](repeating: 0, count: n), dout = [Float](repeating: 0, count: n)
                eqc_dac_capture(audio.dsp, &di, &dout, Int32(n))
                di.withUnsafeBufferPointer { p in eqc_spectrum(p.baseAddress, Int32(p.count), rate, &a, 200, 20, 20000) }
                dout.withUnsafeBufferPointer { p in eqc_spectrum(p.baseAddress, Int32(p.count), rate, &b, 200, 20, 20000) }
            }
            analysisPanel.setSpectrum(inDb: a, outDb: b)
        }
        guard anaTicks % 20 == 0 else { return }
        let p = analysisPanel
        if bypass || !powered {
            p.summary.stringValue = bypass ? "Parmenide acceso: esce il suono originale, nessuna aggiunta." : "EQPec è spento."
            p.map.relDb = []; p.map.needsDisplay = true; p.causes.stringValue = ""; return
        }
        if roomOn && !p.dacOnly {   // la stanza aggiunge riflessioni: non sono distorsione
            p.summary.stringValue = "Con Epidauro acceso questa misura non vale: conterebbe le riflessioni della sala come suoni nuovi. Spegnilo per misurare."
            p.map.relDb = []; p.map.needsDisplay = true; p.causes.stringValue = ""; return
        }
        if gara.on { garaSeen = Date() }
        if Date().timeIntervalSince(garaSeen) < 12 {   // 0.38.1 passando da A a B la misura vedeva il cambio di suono e lo chiamava distorsione
            p.summary.stringValue = "Misura ferma durante la gara: riparte da sola fra qualche secondo."
            p.map.relDb = []; p.map.needsDisplay = true; p.causes.stringValue = ""; return
        }
        if anaEngine == nil { anaEngine = eqc_create(max(8000, rate)) }
        if p.dacOnly { tickDacAnalysis(n); return }
        var sig = [Float](repeating: -160, count: 80), res = [Float](repeating: -160, count: 80)
        if soundStill < 1 {   // 0.41.1 Livello, filtri o sapori si stanno muovendo: la misura prenderebbe il movimento per distorsione
            if p.map.relDb.isEmpty { p.summary.stringValue = "Il suono si sta assestando: misuro appena è fermo." }
            anaTicks -= 4; return
        }
        let nd = audio.distN
        let st = audio.recentStereo(nd)   // 0.16.6 in stereo: Scena e ampiezza non contano piu' come suono aggiunto
        let m = eqc_distortion_map_stereo(anaEngine, audio.dsp, st.inL, st.inR, st.outL, st.outR, Int32(nd), &sig, &res, 80, 20, 20000)
        if m < 0 { p.summary.stringValue = "Per misurare serve musica: fai partire un brano."; p.map.relDb = []; p.map.needsDisplay = true; return }
        var rel = [Float](repeating: -200, count: 80)
        var worst = -1, worstV: Float = -200
        for i in 0..<80 where sig[i] > -90 {
            rel[i] = res[i] - sig[i]
            // 0.16.2 un suono aggiunto sotto -100 dBFS non si sente comunque, anche se la musica in quella zona e' debole: verde
            if res[i] < -100 { rel[i] = min(rel[i], -61); continue }
            if rel[i] > worstV { worstV = rel[i]; worst = i }
        }
        p.map.relDb = rel; p.map.needsDisplay = true
        let pct = String(format: m < 0.1 ? "%.2f" : "%.1f", m).replacingOccurrences(of: ".", with: ",")
        // 0.38.1 il totale lo comandano i bassi: si guarda anche quanto sono vicini alla musica da 500 Hz a 8 kHz, come fanno le barre
        var mids: [Float] = []
        for i in 0..<80 where sig[i] > -90 && rel[i] > -200 {
            let f: Double = 20 * pow(1000.0, (Double(i) + 0.5) / 80)
            if f > 500 && f < 8000 { mids.append(rel[i]) }
        }
        mids.sort()
        let mid: Float = mids.isEmpty ? -200 : mids[mids.count / 2]
        let near: Bool = m < 0.3 && mid > -40
        let judge = near ? "pochi in tutto, ma vicini a voci e strumenti, dove si possono sentire" : m < 0.3 ? "non si sentono" : m < 1.5 ? "si sentono appena" : "si sentono"
        var s = "EQPec crea suoni nuovi, che nel brano non c'erano, pari al \(pct)% della musica: \(judge)."
        if worst >= 0 && m >= 0.3 {
            let f = 20 * pow(1000.0, (Double(worst) + 0.5) / 80)
            s += String(format: " Il punto peggiore è a %@: lì sono solo %.0f dB più bassi della musica.", DSPPanel.hz(f), -Double(worstV))
        }
        p.summary.stringValue = s
        // perche': cose volute (armoniche, timbro, nastro, stadio d'uscita) e cose da evitare (limitatore, clip)
        var want = DACPanel.shared.activeNames()
        if dioDsp(cur.dsp).satOn { want.append("Saturazione") }
        if dioDsp(cur.dsp).airOn { want.append("Aria (DSP)") }
        for n in autoDspNames where ["Ambiente", "Riverbero", "Bassi+", "Brillantezza"].contains(n) { want.append(n) }   // 0.47.0
        if dioDsp(cur.dsp).warmOn { want.append("Calore") }
        // 0.16.2 funzioni che alzano e abbassano il volume da sole: la misura le conta come differenza, ma non sono distorsione
        let hits: Bool = d.bool(forKey: "timOn") && d.double(forKey: "timAttacco") > 0.05   // 0.41.1 i colpi piu' netti sono volume che si muove
        let movers = [(hits, "Attacco (i colpi più netti)"), (cur.dsp.dessOn, "De-esser"), (cur.dsp.excOn, "Brillantezza"), (cur.dsp.dynOn, "EQ dinamico"), (cur.dsp.compOn, "Compressore"),
                      (cur.dsp.agcOn, "Livello intelligente")].filter { $0.0 }.map { $0.1 }
        var bad: [String] = []
        let hard = UInt(eqc_hard_clips(audio.dsp))
        if hard > anaHardSeen { bad.append("picchi tagliati in uscita") }
        anaHardSeen = hard
        if limRed > 0.3 { bad.append(String(format: "limitatore che schiaccia (−%.1f dB)", limRed)) }
        let pr = eqc_protect_db(audio.dsp)
        if pr < -0.1 { bad.append(String(format: "anti-distorsione attiva (−%.1f dB all'ingresso)", -pr)) }
        var lines: [String] = []
        if !want.isEmpty { lines.append("Da dove vengono: " + want.joined(separator: ", ") + (sup.on ? ". Aggiungono suono apposta (non sono guasti): parte li ha accesi il Supervisore, quelli col segno S." : ". Aggiungono suono apposta (non sono guasti): se non li vuoi, spegnili.")) }
        if !bad.isEmpty {
            lines.append("Da evitare: " + bad.joined(separator: ", ") + " (il volume di EQPec è troppo alto)." + (anaAuto ? " EQPec sta già abbassando il volume da solo." : String(format: " Abbassa di circa %.0f dB la manopola LIVELLO (il volume di EQPec), oppure spunta «Volume giusto da solo».", max(1, limRed.rounded(.up)))))
        }
        if let q = qualityNote() { lines.insert(q, at: 0) }
        if !movers.isEmpty { lines.append("Con " + movers.joined(separator: ", ") + " accesi il numero è più alto del vero: alzano e abbassano il volume da soli mentre lavorano, e la misura lo conta come differenza, ma non è distorsione.") }
        if want.isEmpty && bad.isEmpty && movers.isEmpty { lines.append(m < 0.3 && !near ? "Tutto pulito: EQPec non aggiunge niente che si senta." : "Non so da dove vengono. Acceso adesso: " + activeAll() + ".") }
        p.causes.stringValue = lines.joined(separator: "\n")
    }

    /// 0.15.0 se il limitatore schiaccia a lungo o l'uscita taglia, mezzo dB in meno alla volta (fino a -12). Mai in su da solo.
    var anaNoRaiseUntil = Date.distantPast
    var statusShownAt = Date.distantPast
    var anaQuietSec = 0.0
    var parLogKey = ""   // 0.48.1
    func anaAutoLevel() {
        let hard = UInt(eqc_hard_clips(audio.dsp)), newHard = hard &- lastHardAna
        lastHardAna = hard
        guard anaAuto, powered, !bypass, audio.running, !diaryFrozen, !gara.on else { anaLimSec = 0; return }
        if limRed > 0.75 { anaLimSec += 0.5 } else { anaLimSec = max(0, anaLimSec - 0.25) }   // 0.16.3 prima 2,5 dB: il limitatore schiacciava 1-2 dB senza che il volume scendesse
        // 0.16.2 anche in su: EQPec non deve suonare piu' piano dell'originale (piu' piano sembra sempre peggio).
        // Sale di un quarto di dB alla volta finche' l'uscita arriva allo stesso volume dell'ingresso, se il limitatore e' tranquillo.
        if newHard == 0 && anaLimSec == 0 && limRed < 0.1 { anaQuietSec += 0.5 } else { anaQuietSec = 0 }
        if demiurgo || !levelHand {   // 0.41.2 anche a Demiurgo spento, finche' non giri tu la manopola · 0.35.0 pari al Mac (0.36.1 anche col Tiranno): sale solo se i picchi di questo brano ci stanno davvero, al massimo fino al volume dell'originale
            if nowPlaying != pkKey { pkKey = nowPlaying; pkAt0 *= 0.8 }
            pkAt0 = max(pkAt0, Double(outPeakHold) * pow(10, (limRed - cur.level) / 20))
            let room: Double = -1 - 20 * log10(max(1e-4, pkAt0)) - cur.level
            let behind: Double = eqc_bypass_match_db(audio.dsp)
            if anaQuietSec >= 5 && Date() > anaNoRaiseUntil && behind < -0.3 && room >= 0.25 && cur.level + lastPre < 3 && cur.level < 10 {   // 0.35.2 conta anche quello che toglie il profilo cuffia
                cur.level = min(10, cur.level + 0.25)
                eqc_set_level(audio.dsp, cur.level); dial.value = cur.level; dial.turned(1); frontPanel.dial.turned(1); saveState()
                return
            }
            if behind < -1 && room < 0.25 && nowPlaying != parLogKey {   // 0.48.1 piu' piano dell'originale ma senza spazio per i picchi: si scrive, una volta per brano
                parLogKey = nowPlaying
                Log.write(String(format: "volume %.1f dB sotto l'originale: non alzo, i picchi del brano arriverebbero al limitatore (spazio %.1f dB)", behind, room))
            }
            if behind > 0.3 && cur.level > -12 {   // 0.35.1 anche in giu': mai piu' forte dell'originale, o il confronto non vale
                cur.level = max(-12, cur.level - 0.25)
                eqc_set_level(audio.dsp, cur.level); dial.value = cur.level; dial.turned(-1); frontPanel.dial.turned(-1); saveState()
                return
            }
        }
        // 0.16.3 sale solo se: limitatore fermo da 10 s, picchi d'uscita sotto -2 dB (c'e' davvero spazio), mai oltre 0 dB
        if !demiurgo && levelHand && anaQuietSec >= 10 && outPeakHold < 0.79 && Date() > anaNoRaiseUntil, eqc_bypass_match_db(audio.dsp) < -0.5, cur.level < min(max(0, -lastPre), d.double(forKey: "userLevel")) {   // 0.40.1 si puo' riprendere anche quello che toglie la cuffia
            cur.level = min(max(0, -lastPre), d.double(forKey: "userLevel"), cur.level + 0.25)
            eqc_set_level(audio.dsp, cur.level); dial.value = cur.level; dial.turned(1); frontPanel.dial.turned(1); saveState()
            diaryEvent(String(format: "Volume da solo: alza a %.2f dB", cur.level), who: "Volume da solo")
            if Int(cur.level * 4) % 4 == 0 { Log.write(String(format: "livello rialzato: %.1f dB (stesso volume dell'originale)", cur.level)) }
            return
        }
        guard (newHard > 0 || anaLimSec >= 2), cur.level > -12 else { return }
        anaNoRaiseUntil = Date().addingTimeInterval(30)   // dopo un passo in giu', per un po' non risale
        cur.level = max(-12, cur.level - 0.5)
        eqc_set_level(audio.dsp, cur.level)
        dial.value = cur.level; dial.turned(-1); frontPanel.dial.turned(-1)
        diaryEvent(String(format: "Volume da solo: abbassa a %.1f dB (%@)", cur.level, newHard > 0 ? "picchi tagliati" : "limitatore"), who: "Volume da solo")
        saveState()
        anaLimSec = 0
        Log.write(String(format: "livello adattato: %.1f dB (%@)", cur.level, newHard > 0 ? "picchi tagliati" : "limitatore"))
    }

    /// I filtri del Consigliere diventano "miei" (stessi valori = stessa curva e stesso suono), Automatico si spegne.
    func advisorCopyToMine() {
        let used = cur.advisor.filter { $0.enabled && ($0.isPass || abs($0.gain) >= 0.05) }
        guard !used.isEmpty else { return }
        let free = FiltersPanel.maxMine - cur.filters.count
        guard free > 0 else { flash("I miei filtri sono già 7: togline qualcuno"); return }
        pushUndo()
        let take = Array(used.prefix(free))
        cur.filters += take
        cur.advisor = used.count > free ? Array(used.dropFirst(free)) : []
        if cur.advisor.isEmpty { cur.advFrom = "" }
        if advAuto { advAuto = false; d.set(false, forKey: "advisorAuto") }
        applyFilters(); refreshCurve(); saveState()
        flash(used.count > free ? "Copiati \(take.count) filtri (posto finito)" : "Copiati \(take.count) filtri nei miei filtri: ora li puoi rifinire")
    }
    /// preset rapido: i filtri di partenza della scena, subito (Automatico si spegne, se no li cambierebbe)
    func advisorPreset(_ k: Int) {
        pushUndo()
        if advAuto { advAuto = false; d.set(false, forKey: "advisorAuto") }
        cur.advisor = Advisor.presetTargets(k); cur.advFrom = "preset rapido \(Advisor.sceneNames[k])"
        Log.write("preset rapido: \(Advisor.sceneNames[k])")
        applyFilters(); refreshCurve(); saveState()
        flash("Filtri: preset \(Advisor.sceneNames[k])")
    }
    func advisorScene(_ k: Int) {
        advScene = max(0, min(Advisor.scenes.count - 1, k)); d.set(advScene, forKey: "advisorScene2")
        advResult = advisor.analyse(advisorContext())
        filtersPanel.showAdvisor(advResult, inUse: cur.advisor, auto: advAuto, scene: advScene, from: cur.advFrom, total: advTotal(), voice: advVoice)
    }

    static func dbText(_ v: Double) -> String {
        (abs(v) < 0.05 ? "0" : String(format: v > 0 ? "+%.1f" : "%.1f", v)).replacingOccurrences(of: "-", with: "−") + " dB"
    }

    /// Profilo cuffia, piu' "Suona come": la tua cuffia corretta, piu' il contrario della correzione dell'altra.
    func applyParam() {
        let pa = max(0, min(1, cur.dsp.profAmount))   // quanto vale il profilo cuffia (si abbassa se si sovrappone all'elettronica)
        var filters = cur.profile.filters.map { (g: Filter) -> Filter in var f = g; f.gain *= pa; return f }
        var pre = cur.profile.preamp * pa
        if airHP {   // 0.31.0 fra 2,5 e 9,5 kHz ci sono respiri, dita e sala: i tagli della cuffia li' valgono un terzo. Il profilo salvato non cambia
            for i in filters.indices where filters[i].type == "peaking" && filters[i].gain < 0 && filters[i].freq >= 2500 && filters[i].freq <= 9500 { filters[i].gain *= 0.35 }
        }
        if !filters.isEmpty { filters += profExtra }   // 0.48.3 bassi, presenza e alti della cuffia
        if hpMute { filters = []; pre = 0 }   // solo per confronto, si riaccende alla riapertura
        let t = cur.dsp.slTarget
        if cur.dsp.slOn && !hpMute && t >= 0 && t < DSPData.highEnd.count && !cur.profile.filters.isEmpty {
            let fit = slFitOwn[t] == cur.profile.name ? slFit[t] : nil
            if fit == nil && slFitOwn[t] != cur.profile.name { slFitOwn[t] = cur.profile.name; loadSoundLikeFit(t) }
            if fit != nil || slProfiles[t] != nil {
                if let fit = fit { filters = fit }   // 0.16.0 misure vere: dalla tua cuffia direttamente all'altra
                else if let other = slProfiles[t] { filters += other.filters.map { (g: Filter) -> Filter in var f = g; f.gain = -f.gain; return f } }
                filters = Array(filters.prefix(Int(EQC_MAX_PARAM)))
                // margine: quanto la curva combinata sale sopra 0 dB
                if let tmp = eqc_create(48000) {
                    var c = filters.map { $0.c }
                    eqc_set_param(tmp, &c, Int32(c.count), 0)
                    pre = -max(0, eqc_peak_gain(tmp))
                    // perche' il volume scende: il punto piu' alto della curva combinata
                    let fr: [Double] = (0..<121).map { 20 * pow(1000, Double($0) / 120) }
                    var o = [Double](repeating: 0, count: fr.count)
                    eqc_response(tmp, fr, &o, Int32(o.count))
                    if let m = o.indices.max(by: { o[$0] < o[$1] }), pre < -0.05 {
                        slNote = String(format: "abbassa %.1f dB: la curva sale di %.1f dB a %@, così non distorce", -pre, o[m], DSPPanel.hz(fr[m])).replacingOccurrences(of: ".", with: ",")
                    } else { slNote = "" }
                    if cur.dsp.slComp {   // volume percepito: media (in potenza, peso uguale per ottava, 50 Hz-10 kHz) della curva combinata
                        let fr2: [Double] = (0..<64).map { 50 * pow(200, Double($0) / 63) }
                        var o2 = [Double](repeating: 0, count: fr2.count), own = o2
                        eqc_response(tmp, fr2, &o2, Int32(o2.count))
                        var c0 = cur.profile.filters.map { (g: Filter) -> eqc_filter in var f = g; f.gain *= pa; return f.c }
                        eqc_set_param(tmp, &c0, Int32(c0.count), 0)
                        eqc_response(tmp, fr2, &own, Int32(own.count))
                        func pw(_ v: [Double]) -> Double { 10 * log10(v.map { pow(10, $0 / 10) }.reduce(0, +) / Double(v.count)) }
                        // stesso volume della tua cuffia corretta; i picchi li ferma il Tetto (se acceso) o il limitatore
                        pre = cur.profile.preamp * pa - (pw(o2) - pw(own))
                        slNote = String(format: "volume compensato: %+.1f dB rispetto alla tua cuffia corretta (i picchi li ferma Tetto/limitatore)", -(pw(o2) - pw(own))).replacingOccurrences(of: ".", with: ",")
                    }
                    eqc_destroy(tmp)
                }
            } else {
                loadSoundLike(t)
            }
        }
        var cf = filters.map { $0.c }
        // 0.13.4: i Punti della scheda Bande si sommano al profilo (sono gusto, come le bande: il Consigliere li conta)
        // 0.16.3 loudness fisiologico: a volume basso un po' di bassi e di aria (l'orecchio li perde), con il volume abbassato di uguale
        var loud: [Filter] = []
        if loudBass > 0.05 { loud.append(Filter(type: "lowshelf", freq: 100, gain: loudBass, q: 0.7)) }
        if loudTreble > 0.05 { loud.append(Filter(type: "highshelf", freq: 10000, gain: loudTreble, q: 0.7)) }
        var all = Array((loud + dioFilters + tirFront + labChain + filters + cur.points.filter { !$0.isFlat }.map { $0.filter }).prefix(Int(EQC_MAX_PARAM))).map { $0.c }
        pre -= max(0, loudBass) * 0.5   // 0.16.3 solo meta': a volume basso c'e' spazio, e il limitatore ferma i rari picchi
        eqc_set_param(audio.dsp, &all, Int32(all.count), pre)
        if abs(pre - lastPre) > 0.05 { pkAt0 = 0 }   // cuffia diversa: i picchi si rimisurano
        lastPre = pre
        if paramProbe == nil { paramProbe = eqc_create(48000) }   // solo profilo cuffia (+ Suona come): il Consigliere non lo conta nei bassi
        // 0.16.3 anche il loudness va nella sonda: il Consigliere non deve scambiarlo per "bassi gia' alzati" e toglierlo
        var cfp = (loud + filters).prefix(Int(EQC_MAX_PARAM)).map { $0.c }
        eqc_set_param(paramProbe, &cfp, Int32(cfp.count), 0)
        var seen = [Double](repeating: 0, count: 31)   // 0.35.3 puntini grigi sui cursori
        if !cfp.isEmpty { eqc_response(paramProbe, Presets.bandFreqs, &seen, 31) }
        sliders.phones = cfp.isEmpty ? [] : seen
        if !tirFront.isEmpty || !dioFilters.isEmpty || !labChain.isEmpty {   // 0.48.9 anche la correzione del Laboratorio · 0.36.3 anche nella sonda, dopo i puntini: il Consigliere non deve toglierlo credendolo un difetto del disco
            cfp = (loud + dioFilters + tirFront + labChain + filters).prefix(Int(EQC_MAX_PARAM)).map { $0.c }
            eqc_set_param(paramProbe, &cfp, Int32(cfp.count), 0)
        }
    }

    func loadSoundLike(_ t: Int) {
        let name = DSPData.highEnd[t]
        if name.hasPrefix("Harman") {   // il target Harman e' quello delle correzioni AutoEQ: basta la tua cuffia corretta
            slProfiles[t] = .none
            if cur.dsp.slOn && cur.dsp.slTarget == t { applyParam(); refreshCurve() }
            return
        }
        guard let e = catalog.search(name, limit: 1).first else { flash("\(name): profilo non trovato"); return }
        catalog.profile(e) { [weak self] p in
            guard let self = self, let p = p else { self?.flash("\(name): profilo non disponibile (serve internet)"); return }
            self.slProfiles[t] = p
            if self.cur.dsp.slOn && self.cur.dsp.slTarget == t { self.applyParam(); self.refreshCurve() }
        }
    }

    /// 0.16.0 Suona come dalle misure: scarto dell'altra cuffia meno scarto della tua (tutte e due rispetto allo stesso bersaglio),
    /// lisciato, prudente sopra 10 kHz (le misure li' sono incerte), poi trasformato in filtri (fino a 18) con un adattamento automatico.
    func loadSoundLikeFit(_ t: Int) {
        let name = DSPData.highEnd[t]
        guard !name.hasPrefix("Harman"), let other = catalog.search(name, limit: 1).first,
              let mine = catalog.search(cur.profile.name, limit: 1).first else { return }
        let ownName = cur.profile.name
        catalog.curve(mine) { [weak self] a in
            guard let self = self, let a = a else { return }
            self.catalog.curve(other) { [weak self] b in
                guard let self = self, let b = b else { return }
                let fl = Self.fitDifference(own: a, target: b)
                guard !fl.isEmpty else { return }
                self.slFit[t] = fl; self.slFitOwn[t] = ownName
                Log.write("suona come \(name): \(fl.count) filtri dalle misure (\(ownName) → \(name))")
                if self.cur.dsp.slOn && self.cur.dsp.slTarget == t { self.applyParam(); self.refreshCurve() }
            }
        }
    }

    static func fitDifference(own: ([Double], [Double]), target: ([Double], [Double])) -> [Filter] {
        func interp(_ c: ([Double], [Double]), _ f: Double) -> Double {
            let (x, y) = c
            guard let j = x.firstIndex(where: { $0 >= f }) else { return y.last ?? 0 }
            if j == 0 { return y[0] }
            let t = (log(f) - log(x[j - 1])) / (log(x[j]) - log(x[j - 1]))
            return y[j - 1] + (y[j] - y[j - 1]) * t
        }
        let n = 120
        let fr: [Double] = (0..<n).map { 20 * pow(1000, Double($0) / Double(n - 1)) }
        var d: [Double] = fr.map { interp(target, $0) - interp(own, $0) }
        let mids = fr.indices.filter { fr[$0] >= 300 && fr[$0] <= 3000 }
        let m0 = mids.map { d[$0] }.reduce(0, +) / Double(max(1, mids.count))
        for i in 0..<n {
            let w = fr[i] <= 10000 ? 1.0 : max(0.2, 1 - log2(fr[i] / 10000))
            d[i] = max(-12, min(12, (d[i] - m0) * w))
        }
        guard let tmp = eqc_create(48000) else { return [] }
        defer { eqc_destroy(tmp) }
        func resp(_ fl: [Filter]) -> [Double] {
            var c = fl.map { $0.c }
            eqc_set_param(tmp, &c, Int32(c.count), 0)
            var o = [Double](repeating: 0, count: n)
            eqc_response(tmp, fr, &o, Int32(n))
            return o
        }
        func avg(_ lo: Double, _ hi: Double) -> Double {
            let ix = fr.indices.filter { fr[$0] >= lo && fr[$0] <= hi }
            return ix.map { d[$0] }.reduce(0, +) / Double(max(1, ix.count))
        }
        var fl: [Filter] = [Filter(type: "lowshelf", freq: 105, gain: max(-10, min(10, avg(20, 70))), q: 0.7),
                            Filter(type: "highshelf", freq: 9000, gain: max(-8, min(8, avg(9000, 15000))), q: 0.7)]
        for _ in 0..<16 {
            let r0 = resp(fl)
            let r: [Double] = (0..<n).map { d[$0] - r0[$0] }
            var bi = -1, bv = 0.0
            for i in 0..<n where fr[i] >= 30 && fr[i] <= 16000 {
                let s = (r[max(0, i - 1)] + r[i] + r[min(n - 1, i + 1)]) / 3
                if abs(s) > abs(bv) { bv = s; bi = i }
            }
            if bi < 0 || abs(bv) < 0.75 { break }
            var lo = bi, hi = bi
            while lo > 0 && r[lo - 1] * bv > 0 && abs(r[lo - 1]) > abs(bv) / 2 { lo -= 1 }
            while hi < n - 1 && r[hi + 1] * bv > 0 && abs(r[hi + 1]) > abs(bv) / 2 { hi += 1 }
            let bw = max(fr[min(n - 1, hi + 1)] - fr[max(0, lo - 1)], 1)
            let q = max(0.5, min(6, fr[bi] / bw))
            fl.append(Filter(type: "peaking", freq: fr[bi], gain: max(-10, min(10, bv)), q: q))
        }
        // rifinitura: ogni guadagno a turno, ai minimi quadrati (derivata numerica)
        for _ in 0..<3 {
            for k in 0..<fl.count {
                let r0 = resp(fl)
                var f2 = fl; f2[k].gain += 0.5
                let r1 = resp(f2)
                var num = 0.0, den = 0.0
                for i in 0..<n { let g = (r1[i] - r0[i]) / 0.5; num += g * (d[i] - r0[i]); den += g * g }
                if den > 1e-9 { fl[k].gain = max(-12, min(12, fl[k].gain + num / den)) }
            }
        }
        return fl.filter { abs($0.gain) >= 0.2 }
    }

    /// Moduli DSP: al motore, alla scheda e al riassunto.
    func applyDSP() {
        cur.presence = cur.dsp.presOn ? cur.dsp.presDb : 0
        eqc_set_presence(audio.dsp, cur.presence)
        let ab = autoB + tiltB * (cur.dsp.followOn ? cur.dsp.followAmount : 1), at = autoT + tiltT * (cur.dsp.followOn ? cur.dsp.followAmount : 1)
        sentAuto = (ab, at)
        var dd = DSPData.engine(dioDsp(cur.dsp), macVolume: macVolume, autoBass: ab, autoTreble: at)
        // si scende a 16 bit (uscita che non va oltre): dithering automatico, se non l'hai gia' acceso tu
        if !cur.dsp.ditherOn && rateMode != 0 && audio.outBits > 0 && audio.outBits <= 16 && !audio.outFloat { dd.dither_bits = 16; dd.dither_shape = 0 }
        eqc_set_dsp(audio.dsp, &dd)
        let bf = DSPData.bandFreqs(cur.dsp.barkOn)
        qPopup.isEnabled = !cur.dsp.barkOn   // 0.14.7: con le bande Bark la Q la decide la scala (larghezza di ogni banda)
        do {   // 0.20.0 con Bark il menu diceva «Q 1.0 · largo», ma il Q e' automatico
            let auto = "Q auto (Bark)", has = qPopup.itemTitles.contains(auto)
            if cur.dsp.barkOn { if !has { qPopup.addItem(withTitle: auto) }; qPopup.selectItem(withTitle: auto) }
            else if has { qPopup.removeItem(withTitle: auto); qPopup.selectItem(at: max(0, min(Self.qChoices.count - 1, cur.qIndex))) }
        }
        qPopup.toolTip = cur.dsp.barkOn ? "Con le Bande Bark (scheda DSP) la Q segue la larghezza di ogni banda: per sceglierla spegni Bark" : nil
        if Presets.bandFreqs != bf {   // scala delle bande cambiata: etichette nuove
            Presets.bandFreqs = bf
            SlidersView.bandLabels = cur.dsp.barkOn ? bf.map { DSPData.freqLabel($0) } : SlidersView.isoLabels
            applyParam()   // 0.36.2 i puntini grigi si ricalcolano sulle frequenze nuove
            sliders.needsDisplay = true
        }
        if dspPanel.setup != cur.dsp { dspPanel.setup = cur.dsp }
        if spacePanel.setup != cur.dsp { spacePanel.setup = cur.dsp }
        spacePanel.refresh()
        if spkPanel.setup != cur.dsp { spkPanel.setup = cur.dsp }
        loadIRIfNeeded(); roomUpdate()
        dspPanel.irName = cur.dsp.convFile
        dspPanel.refresh()
        var on: [String] = cur.dsp.onNames + (loudOn ? ["Loudness automatico"] : []) + (roomOn ? ["Epidauro (" + RoomPlace.all[roomPlace].name + ")"] : [])   // 0.20.0 si vede anche quello del menu Audio
        for n in autoDspNames where !dioDspNames.contains(n) { on.append(n + (demiurgo ? " (Demiurgo)" : " (Supervisore)")) }   // 0.47.0
        for n in dioDspNames { on.append(n + " (Dioniso)") }   // 0.45.3
        dspSummary.stringValue = on.isEmpty ? "DSP: tutti spenti" : "DSP (\(on.count)): " + on.joined(separator: ", ")
        dspSummary.toolTip = dspSummary.stringValue
        dspSummary.textColor = on.isEmpty ? Theme.dim : on.count >= 6 ? Theme.amber : Theme.accent
        dspOffButton.isHidden = on.isEmpty
        dspOffButton.toolTip = "\(on.count) funzioni DSP accese: clic per spegnerle tutte"
        dspOffButton.attributedTitle = NSAttributedString(string: "Spegni tutte",
            attributes: [.foregroundColor: on.count >= 6 ? Theme.amber : Theme.accent, .font: Theme.font(11, .regular)])
    }

    /// Moduli che cambiano da soli, sempre piano: Livello intelligente (nel motore), Auto-tono, Segui la musica.
    func tickAutomatic() {
        let dt = 0.5
        // Auto-tono: equilibrio bassi/medi/alti della musica che arriva (prima dell'EQ), media di ~20 s
        if cur.dsp.autoOn && audio.running && !bypass {
            let rate = audio.sampleRate
            let b = fft.bands(audio.recentIn(Spectrum.n), rate: rate, count: 160)
            func band(_ lo: Double, _ hi: Double) -> Double {
                var s = 0.0, n = 0.0
                for (i, v) in b.enumerated() { let f = 20 * pow(1000, (Double(i) + 0.5) / 160); if f >= lo && f < hi { s += v; n += 1 } }
                return n > 0 ? s / n : -120
            }
            let lo = band(40, 150), mid = band(300, 3000), hi = band(4000, 12000)
            if mid > -70 {
                let k = 0.025   // ogni mezzo secondo: ~20 s per arrivare
                autoLB = autoLB.map { $0 + (lo - mid - $0) * k } ?? (lo - mid)
                autoLT = autoLT.map { $0 + (hi - mid - $0) * k } ?? (hi - mid)
                let wantB = max(-3, min(3, -((autoLB ?? 14) - 14) * 0.5)), wantT = max(-3, min(3, -((autoLT ?? -13) + 13) * 0.5))
                autoB += max(-0.1 * dt, min(0.1 * dt, wantB - autoB))   // al massimo 0,1 dB al secondo
                autoT += max(-0.1 * dt, min(0.1 * dt, wantT - autoT))
            }
        } else {
            autoLB = nil; autoLT = nil
            autoB += max(-0.5 * dt, min(0.5 * dt, -autoB)); autoT += max(-0.5 * dt, min(0.5 * dt, -autoT))
        }
        // Musica: titolo e genere del brano, ogni 3 s (il genere serve a "Segui la musica")
        genreTicks += 1
        if genreTicks % 2 == 1 {   // ogni secondo: il Consigliere sa subito quando cambia brano
            var err: NSDictionary?
            var r = musicScript?.executeAndReturnError(&err).stringValue ?? ""
            if (err?["NSAppleScriptErrorNumber"] as? Int) == -1712 {   // 0.43.1 Musica occupata: tengo quello che sapevo e la lascio in pace 5 secondi
                Log.write("Musica non risponde entro 2 secondi: riprovo fra poco")
                err = nil; r = lastMusic; genreTicks = -9
            } else { lastMusic = r }
            var g = ""
            if err != nil {
                if !musicErr { Log.write("Musica non risponde (permesso Automazione?) \(err ?? [:])") }
                musicErr = true; nowPlaying = ""; musicErrCode = (err?["NSAppleScriptErrorNumber"] as? Int) ?? 0
            } else {
                musicErr = false
                let parts = r.components(separatedBy: "\t")
                var now = parts.count >= 2 ? parts[0] + (parts[1].isEmpty ? "" : "  —  " + parts[1]) : ""
                if now.hasPrefix("Connessione in corso") { now = nowPlaying }   // Musica lo scrive mentre si collega: tengo il brano di prima
                if now != nowPlaying { Log.write("brano: \(now.isEmpty ? "(niente in riproduzione)" : now)") }
                nowPlaying = now
                g = parts.count >= 3 ? parts[2] : ""
            }
            if g != lastGenre { lastGenre = g; Log.write("genere scritto da Musica: \(g.isEmpty ? "(nessuno)" : g)") }   // 0.49.7 per capire i brani presi per Pop
            lastAlbum = (!musicErr && r.components(separatedBy: "\t").count >= 4) ? r.components(separatedBy: "\t")[3] : ""
            let pr = r.components(separatedBy: "\t")
            let sr = (!musicErr && pr.count >= 5) ? (Double(pr[4].trimmingCharacters(in: .whitespaces)) ?? 0) : 0
            asRate = sr
            asKbps = (!musicErr && pr.count >= 8) ? (Double(pr[7].trimmingCharacters(in: .whitespaces)) ?? 0) : 0
            trackPos = (!musicErr && pr.count >= 7) ? (Int(pr[5].trimmingCharacters(in: .whitespaces)) ?? 0) : 0   // millesimi
            songClock(Double(trackPos) / 1000)
            trackLen = (!musicErr && pr.count >= 7) ? (Int(pr[6].trimmingCharacters(in: .whitespaces)) ?? 0) : 0
            if nowPlaying != lastTrack { lastTrack = nowPlaying; trackStart = Date(); drBlocks = []; kbpsSum = 0; kbpsN = 0; if !nowPlaying.isEmpty { advisor.reset() } }   // brano nuovo: il Consigliere riascolta (pochi secondi)
            if nowPlaying.isEmpty {   // 0.36.5 niente da Musica: guardo se suona un altro programma
                other.poll()
                if !other.playing { other.pollQobuz() }
                if otherShown { songClock(other.position); trackLen = Int(other.length) }
            }
            updateTrackFormat()
            trackLabel.stringValue = nowPlaying.isEmpty ? "" : "♪   " + nowPlaying
            if cur.dsp.followOn {
                let gg = musicErr ? "?" : g
                if gg != genre { genre = gg; Log.write("genere: \(gg)") }
                tiltWant = DSPData.tilt(genre) ?? (0, 0)
            }
        }
        if !cur.dsp.followOn { tiltWant = (0, 0); genre = "" }
        tiltB += max(-0.1 * dt, min(0.1 * dt, tiltWant.0 - tiltB))
        tiltT += max(-0.1 * dt, min(0.1 * dt, tiltWant.1 - tiltT))
        // al motore solo quando cambia (con rampa: niente salti)
        let k = cur.dsp.followOn ? cur.dsp.followAmount : 1
        let ab = autoB + tiltB * k, at = autoT + tiltT * k
        if abs(ab - sentAuto.0) > 0.02 || abs(at - sentAuto.1) > 0.02 || (ab == 0 && sentAuto.0 != 0) || (at == 0 && sentAuto.1 != 0) {
            if abs(autoB) < 0.01 { autoB = 0 }; if abs(autoT) < 0.01 { autoT = 0 }
            if abs(tiltB) < 0.01 { tiltB = 0 }; if abs(tiltT) < 0.01 { tiltT = 0 }
            applyDSP(); refreshCurve()
        }
        // cosa stanno facendo
        func f(_ v: Double) -> String { String(format: "%+.1f", v).replacingOccurrences(of: "-", with: "−") }
        var live: [String: String] = [:]
        if cur.dsp.agcOn { live["Livello intelligente"] = f(eqc_agc_db(audio.dsp)) + " dB" }
        if cur.dsp.autoOn { live["Auto-tono"] = "B\(f(autoB)) A\(f(autoT))" }
        if cur.dsp.followOn { live["Segui la musica"] = genre.isEmpty ? "nessun brano" : genre == "?" ? "Musica?" : genre }
        if cur.dsp.linOn { live["Preciso"] = String(format: "+%.0f ms", Double(eqc_extra_latency(audio.dsp)) / max(8000, audio.sampleRate) * 1000) }
        if cur.dsp.limComp { live["Compensa livello"] = f(eqc_lim_makeup_db(audio.dsp)) + " dB" }
        var ln: [String: String] = [:]
        if loudOn { ln["Loudness"] = "ACCESO quello automatico (menu Audio)" + (loudBass > 0.05 ? ": bassi " + f(loudBass) + ", alti " + f(loudTreble) + " dB" : ": fermo a questo volume") }   // 0.20.0
        if cur.dsp.dynOn {   // riduzione vera dell'EQ dinamico (la piu' forte dall'ultima lettura)
            let r = eqc_take_dyn_db(audio.dsp)
            ln["EQ dinamico"] = r < -0.05 ? "adesso abbassa " + f(r) + " dB" : "adesso fermo (sotto la soglia)"
        }
        let hr = eqc_headroom_db(audio.dsp)
        showLevelTotal()
        if cur.dsp.slOn && !slNote.isEmpty { ln["Suona come"] = slNote }
        for n in advOwned { ln[n] = (supDSPActive ? "S · Supervisore" : "C · Consigliere") + (ln[n].map { " · " + $0 } ?? "") }   // accese dal Consigliere (o dal Supervisore): si vede
        var own: [String: String] = [:]; for n in advOwned { own[n] = supDSPActive ? "S" : "C" }   // 0.18.1
        if own != dspPanel.owner { dspPanel.owner = own; dspPanel.refresh() }
        if dspPanel.auto != autoDspNames { dspPanel.auto = autoDspNames; dspPanel.refresh() }   // 0.49.6
        let protNow = eqc_protect_db(audio.dsp)
        ln["Tetto volume"] = !cur.dsp.ceilingOn ? "spento: nessun tetto"
            : cur.dsp.ceilingAuto ? (protNow < -0.1 ? "automatico: adesso abbassa " + f(protNow) + " dB" : "automatico: adesso non serve abbassare")
            : hr < -0.05 ? "manuale: abbassa " + f(hr) + " dB fissi" : "manuale: adesso non serve abbassare"
        if ln != dspPanel.liveNote { dspPanel.liveNote = ln; dspPanel.refresh() }
        if live != dspPanel.live { dspPanel.live = live; dspPanel.refresh() }
        tickAdvisor()
    }

    /// Convoluzione: carica il file alla frequenza attuale (anche dopo un cambio di frequenza).
    func loadIRIfNeeded() {
        let f = cur.dsp.convFile
        let key = f.isEmpty ? "" : "\(f)@\(audio.sampleRate)"
        guard key != loadedIR else { return }
        loadedIR = key
        if f.isEmpty { _ = eqc_set_ir(audio.dsp, nil, nil, 0); return }
        let url = DSPData.irDir.appendingPathComponent(f)
        let rate = audio.sampleRate > 0 ? audio.sampleRate : 48000
        DispatchQueue.global(qos: .userInitiated).async {
            let ir = DSPData.readIR(url, rate: rate)
            DispatchQueue.main.async {
                guard self.loadedIR == key else { return }
                guard let pair = ir else { self.flash("Non riesco a leggere \(f)"); _ = eqc_set_ir(self.audio.dsp, nil, nil, 0); return }
                let (l, r) = pair
                l.withUnsafeBufferPointer { lp in
                    if let r = r { r.withUnsafeBufferPointer { rp in _ = eqc_set_ir(self.audio.dsp, lp.baseAddress, rp.baseAddress, Int32(l.count)) } }
                    else { _ = eqc_set_ir(self.audio.dsp, lp.baseAddress, nil, Int32(l.count)) }
                }
                Log.write("convoluzione: \(f) \(l.count) campioni a \(rate) Hz, \(r == nil ? 1 : 2) canali")
            }
        }
    }

    @objc func chooseIR() {
        let p = NSOpenPanel()
        p.allowedFileTypes = ["wav", "wave", "aif", "aiff", "caf"]
        p.message = "Scegli una risposta all'impulso (.wav)"
        guard p.runModal() == .OK, let u = p.url else { return }
        let dst = DSPData.irDir.appendingPathComponent(u.lastPathComponent)
        if u.standardizedFileURL != dst.standardizedFileURL {
            try? FileManager.default.removeItem(at: dst)
            do { try FileManager.default.copyItem(at: u, to: dst) } catch { flash("Non riesco a copiare il file"); return }
        }
        guard DSPData.readIR(dst, rate: 48000) != nil else { flash("File non valido: serve un .wav con una risposta all'impulso"); return }
        cur.dsp.convFile = dst.lastPathComponent
        cur.dsp.convOn = true
        loadedIR = ""
        applyDSP(); refreshCurve(); saveState()
        flash("Convoluzione: \(dst.lastPathComponent)")
    }

    @objc func dspAllOff() {
        loudAutoOff()
        pushUndo()
        d.set(false, forKey: "roomOn"); if RoomWindow.shared.isOpen { roomFace() }   // 0.38.0 anche Epidauro
        let auto = !autoDspNames.isEmpty
        if auto { dioChange { d.set(0, forKey: "autoDspDose") } }   // 0.47.0 anche quelli scelti da soli
        cur.dsp.allOff(); applyParam(); applyDSP(); refreshCurve(); saveState()
        flash(auto ? "DSP: tutti spenti, anche gli automatici (per riaverli: freccina sul Demiurgo)" : "DSP: tutti spenti")
    }

    func dspChanged(_ st: DSPSetup, _ end: Bool) {
        do {
            if dspGesture == false { pushUndo(); dspGesture = true }
            if end { dspGesture = false }
            let self_ = self
            let wasSL = (self_.cur.dsp.slOn, self_.cur.dsp.slTarget)
            let prevProf = self_.cur.dsp.profAmount
            let prevSlComp = self_.cur.dsp.slComp
            let prevBark = self_.cur.dsp.barkOn
            let prevElec = (self_.cur.dsp.elecOn, self_.cur.dsp.elecPre, self_.cur.dsp.elecFin)
            // Casse in cuffia: una cassa nuova porta anche stanza, larghezza e crossfeed
            if st.spk != self_.cur.dsp.spk, st.spkOn, st.spk >= 0, st.spk < DSPData.speakers.count {
                var n = st; let sp = DSPData.speakers[st.spk]
                n.ambOn = sp.room > 0; n.amb = Double(sp.room) / 100
                n.widthOn = sp.width != 100; n.width = Double(sp.width) / 100
                if sp.crossfeed { n.xfeedOn = true; n.xfeedLevel = 1 }
                self_.cur.dsp = n
            } else {
                self_.cur.dsp = st
            }
            if self_.cur.dsp.slOn && self_.cur.profile.filters.isEmpty {
                self_.cur.dsp.slOn = false
                self_.flash("Suona come: prima scegli la tua cuffia (cerca in basso a destra)")
            }
            if self_.cur.dsp.convOn && self_.cur.dsp.convFile.isEmpty { self_.cur.dsp.convOn = false; self_.chooseIR() }
            if prevBark != self_.cur.dsp.barkOn {   // Bark acceso/spento: la curva resta la stessa sulle nuove frequenze
                let of = DSPData.bandFreqs(prevBark), nf = DSPData.bandFreqs(self_.cur.dsp.barkOn), g = self_.cur.gains
                self_.cur.gains = nf.map { f -> Double in
                    if f <= of[0] { return g[0] }
                    if f >= of[30] { return g[30] }
                    let k = of.lastIndex { $0 <= f }!
                    let t = log(f / of[k]) / log(of[k + 1] / of[k])
                    return ((g[k] + (g[k + 1] - g[k]) * t) * 10).rounded() / 10
                }
                self_.sliders.gains = self_.cur.gains
                eqc_set_graphic(self_.audio.dsp, self_.cur.gains)
            }
            if wasSL != (self_.cur.dsp.slOn, self_.cur.dsp.slTarget) { self_.applyParam() }
            if prevProf != self_.cur.dsp.profAmount || prevSlComp != self_.cur.dsp.slComp { self_.applyParam() }
            self_.applyDSP(); self_.refreshCurve()
            if end { self_.saveState() }
            if end && (prevElec.0 != self_.cur.dsp.elecOn || prevElec.1 != self_.cur.dsp.elecPre || prevElec.2 != self_.cur.dsp.elecFin) {
                DispatchQueue.main.async { self_.checkOverlap() }
            }
        }
    }

    func showTab(_ k: Int) {
        if k != 6 { abxDacEnd(); garaEnd(restore: true) }   // 0.34.0
        curTab = k; syncTabs(k)
        Confronto.shared.miniShown(k == 13, self)   // 0.48.9 la misura dal vivo lavora solo quando la sua pagina si vede
        for v in bandViews { v.isHidden = k != 0 }
        if k == 0 {
            for v in sliderOnly { v.isHidden = bandMode != 0 }
            for v in pointsOnly { v.isHidden = bandMode != 1 }
            modeSeg.selectedSegment = bandMode
            refreshBandsNote()
        }
        graph.isHidden = k != 0
        frontPanel.isHidden = k != 7; pageView?.isHidden = k == 7 || k == 8 || k == 11; colorePage.isHidden = k != 11; dacPage.isHidden = k != 8; pultecPanel.isHidden = k != 12; colorPanel.isHidden = true; spacePanel.isHidden = k != 9; vivoPanel.isHidden = k != 13; Tersite.shared.page.isHidden = k != 14; Tersite.shared.shown(k == 14); sysPanel.isHidden = k != 10
        graph.interactive = k == 0 && bandMode == 0   // 0.18.0 ritocco sul grafico solo con i Cursori
        graph.bandFreqs = Presets.bandFreqs
        dspScroll.isHidden = k != 1
        filtersPanel.isHidden = k != 2
        spkPanel.isHidden = k != 3
        comparePanel.isHidden = k != 4
        soloPanel.isHidden = k != 5
        analysisPanel.isHidden = k != 6
        if k == 4 { cmp.reset() }
        d.set(k, forKey: "tab5")
        layoutTick()
    }
    /// si torna alla pagina usata l'ultima volta
    func openGroup(_ i: Int) {
        let g = tabGroups[i], last = d.object(forKey: "tabLast\(i)") as? Int
        showTab(g.pages.contains { $0.1 == last } ? last! : g.pages[0].1)
    }
    // ---- 0.13.4 modo Punti ----
    @objc func bandModePicked(_ s: NSSegmentedControl) { bandMode = s.selectedSegment; showTab(0) }
    /// una riga che dice se l'altro modo sta cambiando qualcosa (si sommano)
    func refreshBandsNote() {
        let ptsOn = cur.points.contains { !$0.isFlat }, bandsOn = cur.gains.contains { abs($0) > 0.05 }
        bandsNote.stringValue = bandMode == 0 ? (ptsOn ? "anche i Punti sono attivi" : "") : (bandsOn ? "anche i Cursori sono attivi" : "")
    }
    @objc func pointsFlat() {
        pushUndo()
        cur.points = EQPoint.defaults
        pointsView.points = cur.points; pointsView.select(-1)
        applyParam(); refreshCurve(); saveState(); refreshBandsNote()
        flash("Punti: tutti a 0 dB")
    }
    @objc func pointsAdd() {
        guard cur.points.count < 10 else { flash("Al massimo 10 punti"); return }
        pushUndo()
        // nel buco piu' grande fra i punti che ci sono
        let fs = ([20.0] + cur.points.map { $0.freq }.sorted() + [20000.0])
        var best = (0.0, 1000.0)
        for i in 0..<(fs.count - 1) { let gap = log2(fs[i + 1] / fs[i]); if gap > best.0 { best = (gap, sqrt(fs[i] * fs[i + 1])) } }
        cur.points.append(EQPoint(name: "", type: "peaking", freq: PointsView.snapFreq(best.1), gain: 0, q: 1.4))
        pointsView.points = cur.points; pointsView.select(cur.points.count - 1)
        saveState()
        flash("Punto aggiunto a \(DSPPanel.hz(best.1)): trascinalo (doppio clic per toglierlo)")
    }
    @objc func pointsRemove() {
        let i = pointsView.selected
        guard i >= 0 && i < cur.points.count else { flash("Tocca prima un punto"); return }
        pushUndo()
        if cur.points[i].name.isEmpty { cur.points.remove(at: i) } else { cur.points[i].gain = 0; cur.points[i].freq = EQPoint.defaults.first { $0.name == cur.points[i].name }?.freq ?? cur.points[i].freq }
        pointsView.points = cur.points; pointsView.select(-1)
        applyParam(); refreshCurve(); saveState(); refreshBandsNote()
    }
    @objc func toggleMeasureRef(_ it: NSMenuItem) {
        guard d.array(forKey: "measureNeed") != nil else { flash("Prima importa la misura della cuffia (Altro › Importa misura della cuffia…)"); return }
        d.set(!d.bool(forKey: "showMeasureRef"), forKey: "showMeasureRef")
        pointsView.reference = measureRef
        flash(measureRef != nil ? "Tratteggio: quello che servirebbe alla tua cuffia (dalla misura)" : "Curva della misura nascosta")
    }

    /// Clic sul numero di una banda: il suo Q.
    func bandQMenu(_ i: Int, _ view: NSView, _ p: NSPoint) {
        let m = NSMenu()
        let names = SlidersView.freqLabel(i)
        let head = NSMenuItem(title: "Q della banda \(names) Hz", action: nil, keyEquivalent: ""); head.isEnabled = false
        m.addItem(head)
        for (t, q) in Self.bandQChoices {
            let it = NSMenuItem(title: t, action: #selector(bandQPicked(_:)), keyEquivalent: "")
            it.target = self; it.representedObject = [Double(i), q]
            if abs(cur.bandQ[i] - q) < 0.01 { it.state = .on }
            m.addItem(it)
        }
        m.addItem(.separator())
        let all = NSMenuItem(title: "Tutte le bande come questa", action: #selector(bandQAll(_:)), keyEquivalent: "")
        all.target = self; all.representedObject = Double(i)
        m.addItem(all)
        m.popUp(positioning: nil, at: p, in: view)
    }
    static let bandQChoices: [(String, Double)] = [("0.5 · larghissima", 0.5), ("0.7 · molto larga", 0.7), ("1.0 · larga", 1.0),
        ("1.4 · media", 1.4), ("2.0 · normale", 2.0), ("3.0 · stretta", 3.0), ("4.3 · un terzo d'ottava", 4.3), ("6.0 · molto stretta", 6.0), ("8.0 · strettissima", 8.0)]
    @objc func bandQPicked(_ it: NSMenuItem) {
        guard let v = it.representedObject as? [Double] else { return }
        pushUndo()
        cur.bandQ[Int(v[0])] = v[1]
        eqc_set_graphic_q(audio.dsp, cur.bandQ)
        sliders.bandQ = cur.bandQ
        refreshCurve(); saveState()
        flash("Banda \(SlidersView.freqLabel(Int(v[0]))) Hz: Q \(v[1])")
    }
    @objc func bandQAll(_ it: NSMenuItem) {
        guard let i = it.representedObject as? Double else { return }
        cur.bandQ = [Double](repeating: cur.bandQ[Int(i)], count: 31)
        eqc_set_graphic_q(audio.dsp, cur.bandQ)
        sliders.bandQ = cur.bandQ
        refreshCurve(); saveState()
    }

    @objc func limiterPicked(_ s: NSPopUpButton) {
        cur.limType = s.indexOfSelectedItem
        eqc_set_limiter(audio.dsp, Int32(cur.limType), limEff)
        thrSlider.isEnabled = cur.limType != 0
        saveState()
        limPopup.toolTip = Self.limInfo[cur.limType]
        flash(Self.limInfo[cur.limType])
    }

    /// 0.44.0 margine di 1 dB per qualunque dispositivo: molti DAC distorcono se i picchi ricostruiti arrivano a 0
    var limEff: Double { min(cur.limThr, -1) }
    @objc func thresholdMoved(_ s: NSSlider) {
        cur.limThr = (s.doubleValue * 2).rounded() / 2
        eqc_set_limiter(audio.dsp, Int32(cur.limType), limEff)
        thrLabel.stringValue = Self.dbText(limEff)
        saveState()
    }

    // MARK: driver EQPec

    /// Versione del driver (CFBundleVersion): installato e dentro l'app.
    static func driverVersion(_ path: String) -> Int {
        guard let d = NSDictionary(contentsOfFile: path + "/Contents/Info.plist"), let v = d["CFBundleVersion"] as? String else { return 0 }
        return Int(v) ?? 1   // 0.3.0 scriveva la versione dell'app: conta come 1
    }
    var driverNeedsUpdate: Bool {
        guard AudioDevice.driverInstalled, let src = Bundle.main.resourceURL?.appendingPathComponent("EQPec.driver").path else { return false }
        return Self.driverVersion(src) > Self.driverVersion("/Library/Audio/Plug-Ins/HAL/EQPec.driver")
    }

    func refreshDriver() {
        let on = AudioDevice.driverInstalled
        let title = driverNeedsUpdate ? "EQPec · Aggiorna driver" : on ? "EQPec · Disinstalla" : (AudioDevice.blackHole()?.name ?? "BlackHole") + " · Installa EQPec"
        driverButton.attributedTitle = NSAttributedString(string: title, attributes: [.foregroundColor: Theme.ink, .font: Theme.font(12, .regular)])
    }

    @objc func driverClicked() {
        if driverNeedsUpdate { installDriver() } else if AudioDevice.driverInstalled { uninstallDriver() } else { installDriver() }
    }

    /// Esegue un comando come amministratore (il Mac chiede la password).
    func runAsAdmin(_ cmd: String) -> Bool {
        let esc = cmd.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        var err: NSDictionary?
        NSAppleScript(source: "do shell script \"\(esc)\" with administrator privileges")?.executeAndReturnError(&err)
        if let e = err { Log.write("admin: \(e)") }
        return err == nil
    }

    @objc func installDriver() {
        guard let src = Bundle.main.resourceURL?.appendingPathComponent("EQPec.driver").path,
              FileManager.default.fileExists(atPath: src) else { flash("Driver non trovato dentro l'app."); return }
        let a = NSAlert()
        let upd = driverNeedsUpdate
        a.messageText = upd ? "Aggiornare il driver audio EQPec?" : "Installare il driver audio EQPec?"
        a.informativeText = upd ? "La nuova versione fa funzionare bene il volume (tasti del Mac e delle cuffie) e dichiara il ritardo vero del Bluetooth, cosi' i video restano in sincrono. Il Mac chiede la password e l'audio si ferma 2-3 secondi."
            : "Prende il posto di BlackHole (che resta installato come ripiego). Il Mac chiede la password e l'audio si ferma 2-3 secondi. Si toglie quando vuoi con Disinstalla."
        a.addButton(withTitle: upd ? "Aggiorna" : "Installa"); a.addButton(withTitle: "Annulla")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let dst = "/Library/Audio/Plug-Ins/HAL/EQPec.driver"
        let cmd = "rm -rf '\(dst)' && mkdir -p /Library/Audio/Plug-Ins/HAL && cp -R '\(src)' '\(dst)' && xattr -cr '\(dst)' && chown -R root:wheel '\(dst)' && (launchctl kickstart -kp system/com.apple.audio.coreaudiod || killall coreaudiod)"
        if runAsAdmin(cmd) {
            Log.write("driver EQPec installato")
            flash("Driver EQPec installato: l'audio riparte tra un attimo")
            waitForDriver(present: true)
        } else {
            flash("Installazione annullata")
        }
        refreshDriver()
    }

    @objc func uninstallDriver() {
        let a = NSAlert()
        a.messageText = "Togliere il driver audio EQPec?"
        a.informativeText = "EQPec tornerà a usare BlackHole. Il Mac chiede la password e l'audio si ferma 2-3 secondi."
        a.addButton(withTitle: "Disinstalla"); a.addButton(withTitle: "Annulla")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        // prima rimetto l'uscita vera, cosi' il Mac non resta senza suono
        if let uid = outputUID, let dev = AudioDevice.byUID(uid) { AudioDevice.setDefaultOutput(dev.id) }
        let cmd = "rm -rf /Library/Audio/Plug-Ins/HAL/EQPec.driver && (launchctl kickstart -kp system/com.apple.audio.coreaudiod || killall coreaudiod)"
        if runAsAdmin(cmd) {
            Log.write("driver EQPec tolto")
            flash("Driver EQPec tolto: torno a BlackHole")
            waitForDriver(present: false)
        }
        refreshDriver()
    }

    /// Dopo il riavvio dell'audio del Mac aspetto che il driver compaia (o sparisca) e riparto.
    func waitForDriver(present: Bool, tries: Int = 0) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            let has = AudioDevice.all().contains { $0.isEQPecDriver }
            if has == present || tries > 15 {
                if present && !has { self.errorText = "Il driver EQPec non si è attivato: premi Disinstalla, EQPec usa BlackHole"; Log.write("driver non visto dopo l'installazione") }
                self.refreshDriver()
                if self.powered || self.offHold { self.startAudio() }
            } else {
                self.waitForDriver(present: present, tries: tries + 1)
            }
        }
    }

    @objc func bandsPicked(_ s: NSPopUpButton) {
        let vis = SlidersView.layouts[s.indexOfSelectedItem].1
        cur.layout = s.indexOfSelectedItem
        if vis.count < 31 {
            let vals = vis.map { c -> Double in
                let r = max(0, c - 1)...min(30, c + 1)
                return ((r.map { cur.gains[$0] }.reduce(0, +) / Double(r.count)) * 10).rounded() / 10
            }
            cur.gains = SlidersView.expand(vals, vis)
        }
        applySetup(); saveState()
    }

    /// Q per tutte le bande insieme (e quanto un cursore trascina i vicini).
    @objc func qPicked(_ s: NSPopUpButton) {
        pushUndo()
        if !sliders.selected.isEmpty {   // 0.18.0 con un gruppo scelto il menu vale solo per il gruppo
            let q = Self.qChoices[s.indexOfSelectedItem].1
            for i in sliders.selected { cur.bandQ[i] = q }
            eqc_set_graphic_q(audio.dsp, cur.bandQ); sliders.bandQ = cur.bandQ
            refreshCurve(); saveState()
            flash("Q \(q) solo sul gruppo scelto (\(sliders.selected.count) bande)")
            s.selectItem(at: cur.qIndex); return
        }
        cur.qIndex = s.indexOfSelectedItem
        sliders.q = Self.qChoices[cur.qIndex].1
        cur.bandQ = [Double](repeating: Self.qChoices[cur.qIndex].1, count: 31)
        eqc_set_graphic_q(audio.dsp, cur.bandQ)
        sliders.bandQ = cur.bandQ
        refreshCurve(); saveState()
    }

    // MARK: annulla, ripeti, leviga, disegna

    func pushUndo() {
        if undoStack.last != cur { undoStack.append(cur) }
        if undoStack.count > 60 { undoStack.removeFirst() }
        redoStack.removeAll()
    }
    @objc func undoEQ() {
        guard let prev = undoStack.popLast() else { flash("Niente da annullare"); return }
        redoStack.append(cur); cur = prev
        applySetup(); saveState(); flash("Annullato")
    }
    @objc func redoEQ() {
        guard let next = redoStack.popLast() else { flash("Niente da ripetere"); return }
        undoStack.append(cur); cur = next
        applySetup(); saveState(); flash("Ripetuto")
    }
    /// Leviga: ogni banda va verso la media con le vicine (picchi e valli isolati spariscono, la forma resta).
    @objc func smoothCurve() {
        pushUndo()
        let g = cur.gains
        cur.gains = (0..<31).map { i in
            let a = g[max(0, i - 1)], b = g[i], c = g[min(30, i + 1)]
            return ((0.25 * a + 0.5 * b + 0.25 * c) * 10).rounded() / 10
        }
        applySetup(); saveState(); flash("Curva levigata (Annulla per tornare indietro)")
    }
    @objc func bandsDown(_ s: NSButton) { blink(s); shiftBands(-1) }
    @objc func bandsUp(_ s: NSButton) { blink(s); shiftBands(1) }
    /// il pulsante si accende di verde per un attimo quando lo clicchi
    func blink(_ b: NSButton) {
        let t = b.title
        b.attributedTitle = NSAttributedString(string: t, attributes: [.foregroundColor: Theme.green, .font: Theme.font(11, .semibold)])
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            b.attributedTitle = NSAttributedString(string: t, attributes: [.foregroundColor: Theme.accent, .font: Theme.font(11, .regular)])
        }
    }
    func shiftBands(_ d: Double) {
        let which = sliders.selected.isEmpty ? Set(0..<31) : sliders.selected   // 0.18.0 con un gruppo scelto: solo il gruppo
        if d > 0 && which.contains(where: { cur.gains[$0] >= 12 }) || d < 0 && which.contains(where: { cur.gains[$0] <= -12 }) {
            flash("Una banda è già al limite (±12 dB): spostare tutto cambierebbe la forma"); return
        }
        pushUndo()
        for i in which { cur.gains[i] = ((cur.gains[i] + d) * 10).rounded() / 10 }
        applySetup(); saveState()
        if which.count < 31 { flash(String(format: "Gruppo scelto (%d bande) %+.0f dB", which.count, d)); return }
        flash(d < 0 ? "Tutte le bande −1 dB: stessa forma. Per lo stesso volume alza LIVELLO di 1 dB" : "Tutte le bande +1 dB: stessa forma")
    }
    // ---------- 0.18.0 gruppi e ritocco sul grafico ----------
    static let bandGroups: [(String, ClosedRange<Int>)] = [("Bassi", 0...11), ("Medi", 11...20), ("Presenza", 20...24), ("Alti", 24...30)]
    @objc func smoothPicked(_ s: NSSegmentedControl) {
        sliders.smooth = s.selectedSegment == 1
        d.set(sliders.smooth, forKey: "bandsSmooth")
        flash(sliders.smooth ? "Morbido: i cursori vicini seguono un po' quello che muovi (⌥ = uno solo)" : "Singolo: si muove solo il cursore che prendi (⌥ = morbido)")
    }
    @objc func groupPicked(_ b: NSButton) {
        let k = b.tag
        if k < 0 { setBandSelection([]); flash("Nessun gruppo: −1 / +1 dB e il Q valgono per tutte le bande"); return }
        let g = Set(Self.bandGroups[k].1)
        setBandSelection(sliders.selected == g ? [] : g)
        if !sliders.selected.isEmpty { flash("Gruppo \(Self.bandGroups[k].0): trascina uno dei cursori ambra, o usa −1 / +1 dB e il Q") }
    }
    func setBandSelection(_ s: Set<Int>) {
        sliders.selected = s
        if let lo = s.min(), let hi = s.max() {
            let f = Presets.bandFreqs
            graph.selection = (f[lo] / pow(2, 1.0 / 6), f[hi] * pow(2, 1.0 / 6))
        } else { graph.selection = nil }
        for b in groupButtons where b.tag >= 0 {
            let on = !s.isEmpty && s == Set(Self.bandGroups[b.tag].1)
            b.attributedTitle = NSAttributedString(string: b.title, attributes: [.foregroundColor: on ? Theme.amber : Theme.accent, .font: Theme.font(11, on ? .semibold : .regular)])
        }
    }
    func graphRangePicked(_ lo: Double, _ hi: Double) {
        guard hi > lo else { setBandSelection([]); return }
        let f = Presets.bandFreqs
        var s = Set(f.indices.filter { f[$0] >= lo && f[$0] <= hi })
        if s.isEmpty, let i = f.indices.min(by: { abs(log(f[$0] / sqrt(lo * hi))) < abs(log(f[$1] / sqrt(lo * hi))) }) { s = [i] }
        setBandSelection(s)
        flash("Gruppo scelto: \(SlidersView.freqLabel(s.min() ?? 0)) – \(SlidersView.freqLabel(s.max() ?? 0)) Hz (\(s.count) bande). Clic fuori dalla curva per toglierlo")
    }
    func graphBandDrag(_ i: Int, _ delta: Double, _ phase: Int) {
        if phase == 0 { pushUndo(); graphDragBase = cur.gains; return }
        if phase == 2 { graphDragBase = []; saveState(); return }
        guard graphDragBase.count == 31 else { return }
        var w = [Double](repeating: 0, count: 31)
        if sliders.selected.contains(i) && sliders.selected.count > 1 { for j in sliders.selected { w[j] = 1 } }
        else {
            w[i] = 1
            if sliders.smooth { for (dd, ww) in [(1, 0.5), (2, 0.15)] { if i - dd >= 0 { w[i - dd] = ww }; if i + dd < 31 { w[i + dd] = ww } } }
        }
        for j in 0..<31 where w[j] > 0 { cur.gains[j] = max(-12, min(12, ((graphDragBase[j] + delta * w[j]) * 10).rounded() / 10)) }
        sliders.gains = cur.gains
        eqc_set_graphic(audio.dsp, cur.gains)
        refreshCurve()
    }
    func graphBandQ(_ i: Int, _ dir: Int) {
        if cur.dsp.barkOn { flash("Con le Bande Bark il Q lo decide la scala: per cambiarlo spegni Bark (scheda DSP)"); return }
        let which = sliders.selected.contains(i) && sliders.selected.count > 1 ? sliders.selected : [i]
        let qs = Self.bandQChoices.map { $0.1 }
        pushUndo()
        for j in which {
            let k = qs.indices.min(by: { abs(qs[$0] - cur.bandQ[j]) < abs(qs[$1] - cur.bandQ[j]) }) ?? 4
            cur.bandQ[j] = qs[max(0, min(qs.count - 1, k + dir))]
        }
        eqc_set_graphic_q(audio.dsp, cur.bandQ); sliders.bandQ = cur.bandQ
        refreshCurve(); saveState()
        let q = cur.bandQ[i], name = Self.bandQChoices.first(where: { abs($0.1 - q) < 0.01 })?.0 ?? String(q)
        flash((which.count > 1 ? "Gruppo (\(which.count) bande)" : "Banda \(SlidersView.freqLabel(i)) Hz") + ": Q " + name + " (due dita o rotella, verso l'alto = più stretta)")
    }
    @objc func drawToggled() {
        sliders.drawMode = drawCheck.state == .on
        flash(sliders.drawMode ? "Disegna: trascina sopra i cursori, ognuno prende l'altezza del mouse" : "Disegna spento")
    }

    /// Reset: tutto piatto (bande a 0, nessun profilo, Livello 0). Suono identico all'originale.
    @objc func resetBands() {
        pushUndo()
        let keep = (cur.qIndex, cur.layout, cur.limType, cur.limThr, cur.dsp.convFile)
        cur = Setup(); cur.qIndex = keep.0; cur.layout = keep.1; cur.limType = keep.2; cur.limThr = keep.3; cur.dsp.convFile = keep.4
        let note = advisorAfterNewSetup(name: "", reset: true)
        applySetup(); saveState(); flash("Reset: EQ piatto, suono originale" + note)
    }

    /// Livello adatto: abbassa quanto la curva sale sopra 0 dB.
    /// Adatta: abbassa il Livello di quanto la curva alza la MUSICA, non il suo picco piu' alto.
    /// Una montagna stretta (es. +8 dB a 70 Hz) non deve portare tutto a -8 dB: conta quanta energia
    /// ha la musica in quella zona (media pesata su uno spettro tipico). I picchi li ferma il limitatore.
    @objc func autoLevel() {
        if let l = parLevel(cur) {   // 0.41.0 prima sapeva solo abbassare: adesso porta al volume dell'originale, in su o in giu'
            cur.level = l; d.set(l, forKey: "userLevel"); pkAt0 = 0; levelHand = false
            applySetup(); saveState()
            flash("Adatta: Livello " + Self.dbText(l) + ", volume pari all'originale")
            return
        }
        eqc_set_level(audio.dsp, 0)
        var resp = [Double](repeating: 0, count: graph.freqs.count)
        eqc_response(audio.dsp, graph.freqs, &resp, Int32(resp.count))
        var num = 0.0, den = 0.0, peak = -100.0, peakF = 1000.0
        for (i, f) in graph.freqs.enumerated() {
            let w = f < 40 ? pow(f / 40, 2) : f > 4000 ? pow(4000 / f, 2) : 1   // musica: poca energia sotto 40 Hz e sopra 4 kHz
            num += w * pow(10, resp[i] / 10); den += w
            if resp[i] > peak { peak = resp[i]; peakF = f }
        }
        let avg = 10 * log10(max(1e-6, num / den))
        let boost = max(0, avg)
        cur.level = -min(6, (boost * 10).rounded(.up) / 10)
        applySetup(); saveState()
        flash(String(format: "Adatta: Livello %@ dB (la curva alza la musica di %.1f dB; picco della curva %+.1f dB a %.0f Hz, il resto lo ferma il limitatore)",
                     String(format: "%.1f", cur.level).replacingOccurrences(of: "-", with: "−"), avg, peak, peakF))
    }

    // MARK: preset

    func presetMenuItems(into m: NSMenu) {
        func add(_ t: String, _ sel: Selector, _ obj: Any? = nil) {
            let it = NSMenuItem(title: t, action: sel, keyEquivalent: "")
            it.target = self; it.representedObject = obj; m.addItem(it)
        }
        func head(_ t: String) { let h = NSMenuItem(title: t, action: nil, keyEquivalent: ""); h.isEnabled = false; m.addItem(h) }
        add("Reset (tutto piatto)", #selector(resetBands))
        let user = Presets.user
        m.addItem(.separator())
        head("I miei preset")
        if user.isEmpty { head("   (nessuno: premi Salva)") }
        for u in user {
            let n = u.deletingPathExtension().lastPathComponent
            add(n, #selector(pickPreset(_:)), u)
            if n == cur.name { m.items.last?.state = .on }
        }
        if let u = currentUserPreset {
            let n = u.deletingPathExtension().lastPathComponent
            m.addItem(.separator())
            add("Aggiorna «\(n)» con le impostazioni attuali", #selector(updatePreset))
            add("Rinomina «\(n)»…", #selector(renamePreset))
            add("Duplica «\(n)»", #selector(duplicatePreset))
            add("Elimina «\(n)»…", #selector(deletePreset))
        }
        // 0.18.3 preset per genere: tutto il suono (DAC, Timbro, Armoniche, Nastro, Analogico e filtri di partenza), la cuffia resta
        m.addItem(.separator())
        head("Generi (la cuffia resta)")
        for k in [6, 7, 8, 1, 2, 3, 4, 5, 9, 10, 0] {
            let it = NSMenuItem(title: k == 0 ? "Neutro" : Advisor.sceneNames[k], action: #selector(pickGenrePreset(_:)), keyEquivalent: "")
            it.target = self; it.tag = k; it.toolTip = Supervisor.plan(k).why
            if d.integer(forKey: "genrePreset") == k + 1 { it.state = .on }
            m.addItem(it)
        }
        m.addItem(.separator())
        head("Preset inclusi")
        for u in Presets.builtIn { add(u.deletingPathExtension().lastPathComponent, #selector(pickPreset(_:)), u) }
    }

    /// 0.18.3 preset per genere: lo stesso piano del Supervisore, ma fisso (scelto da te)
    @objc func pickGenrePreset(_ it: NSMenuItem) {
        let k = it.tag, p = Supervisor.plan(k)
        pushUndo()
        if sup.on { sup.setMaster(false); DACPanel.shared.setMarks([]); supRefreshButton() }   // e' una scelta tua: il Supervisore si spegne e non rimette niente
        var v: [String: Any] = ["dacOn": p.dacOn, "dacFilter": p.dacFilter, "dacAfilter": p.dacAfilter, "dacStage": p.dacStage, "dacChar": p.dacChar,
                                "dacConv": p.dacConv, "dacShape": p.dacShape,
                                "timOn": p.timOn, "timColore": p.colore, "timAria": p.aria, "timScena": p.scena, "timAttacco": p.attacco,
                                "harmType": p.harmType, "harmAmount": p.harmAmount, "harmBand": p.harmBand,
                                "tapeOn": p.tapeOn, "tapeDrive": p.tapeDrive, "tapeSpeed": p.tapeSpeed,
                                "pulLowF": p.pulLowF, "pulLowBoost": p.pulLowBoost, "pulLowAtten": p.pulLowAtten,
                                "pulHighF": p.pulHighF, "pulHighBoost": p.pulHighBoost, "pulHighBw": p.pulHighBw,
                                "baxBass": p.baxBass, "baxTreble": p.baxTreble]
        if DACPanel.shared.aiOn { v["aiTimbre"] = false }
        DACPanel.shared.supSet(v)
        // 0.26.1 anche qui un DAC vero, col suo nome
        if p.dacOn, let i = DACModel.all.firstIndex(where: { $0.name.hasPrefix(p.dac) }) {
            DACPanel.shared.supModel(i)
            if d.integer(forKey: "dacFilter") != p.dacFilter { DACPanel.shared.supFilter(p.dacFilter) }
        }
        advisorPreset(k)
        d.set(k + 1, forKey: "genrePreset")
        rebuildPresetMenu()
        flash("Preset " + (k == 0 ? "Neutro" : Advisor.sceneNames[k]) + ": " + p.why)
        diaryEvent("Preset scelto da te: " + (k == 0 ? "Neutro" : Advisor.sceneNames[k]), who: "Tu")
    }

    func rebuildPresetMenu() {
        let m = NSMenu()
        m.addItem(withTitle: cur.name.isEmpty ? (cur.profile.name.isEmpty ? "Nessun preset" : cur.profile.name) : cur.name, action: nil, keyEquivalent: "")
        presetMenuItems(into: m)
        m.addItem(.separator())
        let it = NSMenuItem(title: "Mostra cartella dei preset", action: #selector(showPresetFolder), keyEquivalent: "")
        it.target = self; m.addItem(it)
        presetPopup.menu = m
    }

    /// Il preset dell'utente in uso (stesso nome dell'impostazione attuale).
    var currentUserPreset: URL? {
        guard !cur.name.isEmpty else { return nil }
        return Presets.user.first { $0.deletingPathExtension().lastPathComponent == cur.name }
    }
    static func safeName(_ n: String) -> String { String(n.map { "/:\\".contains($0) ? "-" : $0 }) }
    func askName(_ title: String, _ start: String) -> String? {
        let a = NSAlert(); a.messageText = title; a.informativeText = "Nome:"
        let tf = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24)); tf.stringValue = start
        a.accessoryView = tf; a.addButton(withTitle: "OK"); a.addButton(withTitle: "Annulla")
        a.window.initialFirstResponder = tf
        guard a.runModal() == .alertFirstButtonReturn else { return nil }
        let n = Self.safeName(tf.stringValue.trimmingCharacters(in: .whitespaces))
        return n.isEmpty ? nil : n
    }
    func writePreset(_ name: String) -> Bool {
        var st = cur; st.name = name
        do { try Presets.save(Presets.userDir.appendingPathComponent(name + ".json"), st, graphicFilters: graphicFilters(), qs: cur.bandQ); return true }
        catch { flash("Non riesco a salvare."); return false }
    }
    @objc func updatePreset() {
        guard let u = currentUserPreset else { return }
        if writePreset(u.deletingPathExtension().lastPathComponent) { flash("Aggiornato: \(cur.name)") }
    }
    @objc func renamePreset() {
        guard let u = currentUserPreset, let n = askName("Rinomina preset", cur.name), n != cur.name else { return }
        let dst = Presets.userDir.appendingPathComponent(n + ".json")
        if FileManager.default.fileExists(atPath: dst.path) { flash("Esiste già un preset «\(n)»"); return }
        cur.name = n
        if writePreset(n) { try? FileManager.default.removeItem(at: u); saveState(); rebuildPresetMenu(); flash("Rinominato: \(n)") }
    }
    @objc func duplicatePreset() {
        guard currentUserPreset != nil else { return }
        var n = cur.name + " copia"; var k = 2
        while FileManager.default.fileExists(atPath: Presets.userDir.appendingPathComponent(n + ".json").path) { n = cur.name + " copia \(k)"; k += 1 }
        cur.name = n
        if writePreset(n) { saveState(); rebuildPresetMenu(); flash("Duplicato: \(n)") }
    }
    @objc func deletePreset() {
        guard let u = currentUserPreset else { return }
        let a = NSAlert(); a.messageText = "Eliminare il preset «\(cur.name)»?"
        a.informativeText = "Il suono attuale non cambia: si cancella solo il preset salvato."
        a.addButton(withTitle: "Elimina"); a.addButton(withTitle: "Annulla")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        try? FileManager.default.removeItem(at: u)
        let n = cur.name; cur.name = ""; saveState(); rebuildPresetMenu(); flash("Eliminato: \(n)")
    }

    @objc func showPresetFolder() { NSWorkspace.shared.open(Presets.userDir) }

    @objc func pickPreset(_ it: NSMenuItem) {
        guard let u = it.representedObject as? URL else { return }
        apply(file: u)
    }

    func apply(file u: URL) {
        guard let st = Presets.load(u, current: cur) else { flash("File non riconosciuto."); return }
        pushUndo()
        let had = cur
        cur = st
        hpMute = false
        // 0.49.6 un preset col nome di una cuffia («IE 200») porta la sua: prima restava quella scelta per ultima su quell'uscita (le Sony)
        let nm: String = HeadphoneCatalog.compact(st.name)
        let own: Bool = !st.profile.filters.isEmpty && (catalog.isModel(st.name) || MyHeadphones.names().contains { HeadphoneCatalog.compact($0) == nm || (nm.count >= 4 && HeadphoneCatalog.compact($0).contains(nm)) })
        let hpNote: String = own ? " · cuffia: \(st.name)" : keepHeadphone("il preset")   // 0.48.2
        if own { rememberHeadphone() }
        demiTidy(had)   // 0.40.4 dal preset si prendono curva e cuffia: le funzioni salvate dentro si riaccendevano sotto al Demiurgo
        let note = advisorAfterNewSetup(name: st.name, reset: false)
        applySetup(); saveState()
        flash("Preset: \(st.name)" + note + hpNote)
    }

    @objc func importPreset() {
        let p = NSOpenPanel()
        p.allowedFileTypes = ["json", "txt"]
        p.message = "Scegli un preset EQPec (.json) o un file AutoEQ / Equalizer APO (.txt)"
        if p.runModal() == .OK, let u = p.url { apply(file: u) }
    }

    func graphicFilters() -> [Double] {
        var g = [Double](repeating: 0, count: 31)
        eqc_graphic_filters(audio.dsp, &g)
        return g
    }

    @objc func savePreset() {
        let a = NSAlert()
        a.messageText = "Salva preset"
        a.informativeText = "Salva tutto: bande, Q, Livello, profilo cuffia, DSP, casse e limitatore. Lo ritrovi nel menu dei preset, sotto «I miei preset». Nome:"
        let tf = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        tf.stringValue = cur.name.isEmpty ? "Il mio EQ" : cur.name
        a.accessoryView = tf
        a.addButton(withTitle: "Salva"); a.addButton(withTitle: "Annulla")
        a.window.initialFirstResponder = tf
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let name = tf.stringValue.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        let safe = Self.safeName(name)
        if FileManager.default.fileExists(atPath: Presets.userDir.appendingPathComponent(safe + ".json").path) && safe != cur.name {
            let c = NSAlert(); c.messageText = "Esiste già «\(safe)». Sostituirlo?"
            c.addButton(withTitle: "Sostituisci"); c.addButton(withTitle: "Annulla")
            guard c.runModal() == .alertFirstButtonReturn else { return }
        }
        cur.name = safe
        do {
            try Presets.save(Presets.userDir.appendingPathComponent(safe + ".json"), cur, graphicFilters: graphicFilters(), qs: cur.bandQ)
            applySetup(); saveState()
            flash("Salvato: \(name)")
        } catch { flash("Non riesco a salvare.") }
    }

    @objc func exportPreset() {
        let p = NSSavePanel()
        p.allowedFileTypes = ["txt", "json"]
        p.nameFieldStringValue = (cur.name.isEmpty ? "EQPec" : cur.name) + ".txt"
        p.message = ".txt = formato Equalizer APO / AutoEQ (per altri equalizzatori) · .json = preset EQPec completo"
        guard p.runModal() == .OK, let u = p.url else { return }
        do {
            if u.pathExtension.lowercased() == "json" {
                try Presets.save(u, cur, graphicFilters: graphicFilters(), qs: cur.bandQ)
            } else {
                try Presets.exportAPO(u, cur, graphicFilters: graphicFilters(), qs: { var q = [Double](repeating: 0, count: 31); eqc_graphic_qs(self.audio.dsp, &q); return q }())
            }
            flash("Esportato: \(u.lastPathComponent)")
        } catch { flash("Non riesco a esportare.") }
    }

    @objc func searchHeadphone(_ s: NSSearchField) {
        let q = s.stringValue.trimmingCharacters(in: .whitespaces)
        searchResults = q.isEmpty ? [] : catalog.search(q)
        let words = q.lowercased().split(whereSeparator: { " -_.,/".contains($0) }).map(String.init)
        func compact(_ t: String) -> String { String(t.lowercased().filter { !" -_.,/".contains($0) }) }
        let mine = MyHeadphones.names().filter { n in words.allSatisfy { compact(n).contains(compact($0)) } }
        let m = NSMenu()
        func header(_ t: String) {
            let h = NSMenuItem(title: t, action: nil, keyEquivalent: "")
            h.attributedTitle = NSAttributedString(string: t.uppercased(), attributes: [.font: Theme.font(10, .regular), .foregroundColor: NSColor.secondaryLabelColor])
            h.isEnabled = false; m.addItem(h)
        }
        if !mine.isEmpty {
            header("I miei profili cuffie")
            for n in mine {
                let it = NSMenuItem(title: n + "  ·  mio", action: nil, keyEquivalent: "")
                if n == cur.profile.name { it.state = .on }
                let sub = NSMenu()
                for (t, sel) in [("Usa", #selector(useMyHeadphone(_:))), ("Aggiorna con profilo e bande attuali", #selector(updateMyHeadphone(_:))),
                                 ("Rinomina…", #selector(renameMyHeadphone(_:))), ("Elimina…", #selector(deleteMyHeadphone(_:)))] {
                    let x = NSMenuItem(title: t, action: sel, keyEquivalent: ""); x.target = self; x.representedObject = n; sub.addItem(x)
                }
                it.submenu = sub; m.addItem(it)
            }
            m.addItem(.separator())
        }
        if !q.isEmpty {
            if searchResults.isEmpty {
                searchResults = catalog.similar(q)
                m.addItem(withTitle: searchResults.isEmpty ? "Nessuna cuffia trovata nel catalogo" : "\"\(q)\" non c'è nel catalogo. Modelli simili:", action: nil, keyEquivalent: "")
            } else if !mine.isEmpty { header("Catalogo AutoEQ") }
            for (i, e) in searchResults.enumerated() {
                let it = NSMenuItem(title: HeadphoneCatalog.label(e), action: #selector(pickHeadphone(_:)), keyEquivalent: "")
                it.target = self; it.tag = i; m.addItem(it)
            }
            m.addItem(.separator())
        } else if mine.isEmpty { return }
        let std = NSMenuItem(title: "Profilo standard (generico)", action: #selector(pickStandard), keyEquivalent: "")
        std.target = self; m.addItem(std)
        m.popUp(positioning: nil, at: NSPoint(x: 0, y: s.isFlipped ? s.bounds.height + 4 : -4), in: s)
    }

    // MARK: elettronica e cuffie insieme

    var overlapAsked = Set<String>()
    /// Risposta (dB) di un insieme di filtri sulle frequenze del grafico, su un motore di prova.
    func scratchResponse(_ build: (OpaquePointer) -> Void) -> [Double] {
        var out = [Double](repeating: 0, count: graph.freqs.count)
        guard let tmp = eqc_create(48000) else { return out }
        build(tmp)
        eqc_response(tmp, graph.freqs, &out, Int32(out.count))
        eqc_destroy(tmp)
        return out
    }
    /// Se il profilo della cuffia e l'elettronica agiscono sulle stesse frequenze, EQPec lo dice con i dB
    /// e chiede come bilanciarli. Una volta sola per ogni combinazione.
    func checkOverlap() {
        let dsp = cur.dsp
        guard dsp.elecOn, dsp.elecPre >= 0 || dsp.elecFin >= 0, !cur.profile.filters.isEmpty,
              dsp.profAmount > 0.01, dsp.elecAmount > 0.01 else { return }
        let key = "\(cur.profile.name)|\(dsp.elecPre)|\(dsp.elecFin)"
        guard !overlapAsked.contains(key) else { return }
        let fl = cur.profile.filters.map { $0.c }
        let p = scratchResponse { eqc_set_param($0, fl, Int32(fl.count), 0) }
        var es = DSPSetup(); es.elecOn = true; es.elecAmount = dsp.elecAmount; es.elecPre = dsp.elecPre; es.elecFin = dsp.elecFin
        var ed = DSPData.engine(es, macVolume: 1)
        let e = scratchResponse { eqc_set_dsp($0, &ed) }
        let f = graph.freqs
        var best = -1.0, bi = 0
        for i in 0..<f.count where abs(p[i]) >= 1.5 && abs(e[i]) >= 1.5 {
            let m = min(abs(p[i]), abs(e[i])); if m > best { best = m; bi = i }
        }
        guard best > 0 else { return }
        overlapAsked.insert(key)
        func db(_ v: Double) -> String { String(format: "%+.1f dB", v).replacingOccurrences(of: "-", with: "−") }
        func hz(_ v: Double) -> String { v >= 1000 ? String(format: "%.1f kHz", v / 1000) : String(format: "%.0f Hz", v) }
        func peak(_ pa: Double, _ ea: Double) -> String {
            var mi = 0
            for i in 0..<f.count where abs(pa * p[i] + ea * e[i]) > abs(pa * p[mi] + ea * e[mi]) { mi = i }
            return "\(db(pa * p[mi] + ea * e[mi])) a \(hz(f[mi]))"
        }
        let a = NSAlert()
        a.messageText = "Elettronica e cuffie si sovrappongono"
        a.informativeText = """
            A \(hz(f[bi])) il profilo della tua cuffia fa \(db(p[bi])) e l'elettronica fa \(db(e[bi])): insieme \(db(p[bi] + e[bi])).
            Picco totale della curva adesso: \(peak(1, 1)).

            Bilancia: tutti e due a metà → \(peak(0.5, 0.5))
            Cuffie in primo piano: elettronica al 25% → \(peak(1, 0.25))
            Elettronica in primo piano: profilo cuffia al 25% → \(peak(0.25, 1))
            """
        a.addButton(withTitle: "Bilancia")
        a.addButton(withTitle: "Cuffie in primo piano")
        a.addButton(withTitle: "Elettronica in primo piano")
        a.addButton(withTitle: "Lascia com'è")
        let r = a.runModal()
        var pa = dsp.profAmount, ea = dsp.elecAmount
        switch r {
        case .alertFirstButtonReturn: pa = 0.5; ea = dsp.elecAmount * 0.5
        case .alertSecondButtonReturn: ea = dsp.elecAmount * 0.25
        case .alertThirdButtonReturn: pa = 0.25
        default: return
        }
        pushUndo()
        cur.dsp.profAmount = pa; cur.dsp.elecAmount = ea
        applySetup(); saveState()
        flash("Bilanciato: profilo cuffia \(Int((pa * 100).rounded()))%, elettronica \(Int((ea * 100).rounded()))%")
    }

    // MARK: i miei profili cuffie

    /// Profilo cuffia attuale + le tue bande (come filtri, con le stesse Q): stesso identico suono.
    func profileWithBands(_ name: String) -> Profile? {
        let gf = graphicFilters()
        var qs = [Double](repeating: 0, count: 31)
        eqc_graphic_qs(audio.dsp, &qs)
        var fl = cur.profile.filters
        for i in 0..<31 where abs(gf[i]) > 0.001 { fl.append(Filter(type: "peaking", freq: Presets.bandFreqs[i], gain: gf[i], q: qs[i])) }
        fl += cur.points.filter { !$0.isFlat }.map { $0.filter }
        guard fl.count <= Int(EQC_MAX_PARAM) else { return nil }
        return Profile(name: name, preamp: cur.profile.preamp, filters: fl)
    }
    func writeMyHeadphone(_ name: String) {
        guard let p = profileWithBands(name) else { flash("Troppi filtri insieme: leviga o azzera qualche banda e riprova"); return }
        do { try MyHeadphones.save(p, as: name) } catch { flash("Non riesco a salvare il profilo cuffia."); return }
        pushUndo()
        cur.profile = p
        cur.gains = [Double](repeating: 0, count: 31)
        cur.points = EQPoint.defaults
        applySetup(); saveState(); rememberHeadphone()   // 0.48.2
        flash("Profilo cuffia salvato: \(name) · bande e punti di nuovo piatti, stesso suono")
    }
    @objc func saveMyHeadphone() {
        let base = cur.profile.name == HeadphoneCatalog.standard.name ? "" : cur.profile.name
        let parts = base.split(separator: " ", maxSplits: 1).map(String.init)
        let a = NSAlert(); a.messageText = "Salva profilo cuffia"
        a.informativeText = "Salvo il profilo cuffia attuale più le tue bande e i tuoi punti. Poi bande e punti tornano piatti: il suono resta identico e le bande restano libere per il tuo gusto.\n\nLo ritrovi cercando la cuffia, in cima: «I miei profili cuffie»."
        let v = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 60))
        let brand = NSTextField(frame: NSRect(x: 70, y: 32, width: 230, height: 24)); brand.stringValue = parts.first ?? ""; brand.placeholderString = "es. Sennheiser"
        let model = NSTextField(frame: NSRect(x: 70, y: 2, width: 230, height: 24)); model.stringValue = parts.count > 1 ? parts[1] : ""; model.placeholderString = "es. HD 567"
        let l1 = NSTextField(labelWithString: "Marca"); l1.frame = NSRect(x: 0, y: 36, width: 66, height: 18)
        let l2 = NSTextField(labelWithString: "Modello"); l2.frame = NSRect(x: 0, y: 6, width: 66, height: 18)
        [brand, model, l1, l2].forEach { v.addSubview($0) }
        a.accessoryView = v; a.addButton(withTitle: "Salva"); a.addButton(withTitle: "Annulla")
        a.window.initialFirstResponder = parts.isEmpty ? brand : model
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let name = Self.safeName((brand.stringValue.trimmingCharacters(in: .whitespaces) + " " + model.stringValue.trimmingCharacters(in: .whitespaces)).trimmingCharacters(in: .whitespaces))
        guard !name.isEmpty else { flash("Scrivi almeno marca o modello"); return }
        if FileManager.default.fileExists(atPath: MyHeadphones.url(name).path) {
            let c = NSAlert(); c.messageText = "«\(name)» esiste già. Sostituirlo?"
            c.addButton(withTitle: "Sostituisci"); c.addButton(withTitle: "Annulla")
            guard c.runModal() == .alertFirstButtonReturn else { return }
        }
        writeMyHeadphone(name)
    }
    @objc func useMyHeadphone(_ it: NSMenuItem) {
        guard let n = it.representedObject as? String else { return }
        guard let p = MyHeadphones.load(n) else { flash("Profilo «\(n)» vuoto o illeggibile"); return }
        pushUndo()
        cur.profile = p
        cur.name = ""   // 0.49.6 nel menu PRESET restava il nome di un'altra cuffia
        applySetup(); saveState(); rememberHeadphone()   // 0.48.2
        flash("Profilo cuffia: \(n) (mio)")
        DispatchQueue.main.async { self.checkOverlap() }
    }
    @objc func updateMyHeadphone(_ it: NSMenuItem) {
        guard let n = it.representedObject as? String else { return }
        let a = NSAlert(); a.messageText = "Aggiornare «\(n)»?"
        a.informativeText = "Ci salvo il profilo cuffia attuale (\(cur.profile.filters.isEmpty ? "nessuno" : cur.profile.name)) più le tue bande. Poi le bande tornano piatte, il suono non cambia."
        a.addButton(withTitle: "Aggiorna"); a.addButton(withTitle: "Annulla")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        writeMyHeadphone(n)
    }
    @objc func renameMyHeadphone(_ it: NSMenuItem) {
        guard let n = it.representedObject as? String, let nn = askName("Rinomina profilo cuffia", n), nn != n else { return }
        if FileManager.default.fileExists(atPath: MyHeadphones.url(nn).path) { flash("Esiste già «\(nn)»"); return }
        do { try FileManager.default.moveItem(at: MyHeadphones.url(n), to: MyHeadphones.url(nn)) } catch { flash("Non riesco a rinominare."); return }
        if cur.profile.name == n { cur.profile.name = nn; saveState() }
        refreshHPLabel(); flash("Rinominato: \(nn)")
    }
    @objc func deleteMyHeadphone(_ it: NSMenuItem) {
        guard let n = it.representedObject as? String else { return }
        let a = NSAlert(); a.messageText = "Eliminare il profilo cuffia «\(n)»?"
        a.informativeText = "Il suono attuale non cambia: si cancella solo il profilo salvato."
        a.addButton(withTitle: "Elimina"); a.addButton(withTitle: "Annulla")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        try? FileManager.default.removeItem(at: MyHeadphones.url(n))
        refreshHPLabel(); flash("Eliminato: \(n)")
    }
    /// Importa: profilo AutoEQ / Equalizer APO (righe Filter), GraphicEQ, oppure MISURA della cuffia ("frequenza,dB", anche
    /// due file sinistro/destro: si fa la media) -> correzione calcolata verso il target Harman. Dice sempre cosa ha letto.
    @objc func importMyHeadphone() {
        let p = NSOpenPanel()
        p.allowedFileTypes = ["txt", "csv", "tsv", "dat"]
        p.allowsMultipleSelection = true
        p.message = "Scegli un profilo cuffia (AutoEQ / Equalizer APO / GraphicEQ) o la misura della cuffia (frequenza,dB: puoi scegliere due file, sinistro e destro)"
        guard p.runModal() == .OK, !p.urls.isEmpty else { return }
        var texts: [(URL, String)] = []
        for u in p.urls {
            guard let t = Measure.text(u) else { alert("Non riesco a leggere «\(u.lastPathComponent)»", "Il file è vuoto o non è testo."); return }
            texts.append((u, t))
        }
        let u0 = texts[0].0
        var start = u0.deletingPathExtension().lastPathComponent.replacingOccurrences(of: " ParametricEQ", with: "")
        if texts.count > 1 { start = start.replacingOccurrences(of: " L", with: "").replacingOccurrences(of: " R", with: "").trimmingCharacters(in: .whitespaces) }
        var prof = Presets.parseAutoEQ(texts[0].1, name: start)
        var what = "", fileText = texts[0].1
        if !prof.filters.isEmpty {
            what = "profilo con \(prof.filters.count) filtri"
        } else if let ge = Measure.graphicEQ(texts[0].1) {
            prof = Measure.fit(Measure.onGrid(ge)); what = "GraphicEQ (\(ge.count) punti) → \(prof.filters.count) filtri"
        } else {
            let ms = texts.map { Measure.pairs($0.1) }
            guard ms.allSatisfy({ $0.count >= 20 && ($0.last?.0 ?? 0) / max(1, $0.first?.0 ?? 1) > 50 }) else {
                alert("File non riconosciuto", "Leggo tre tipi di file:\n• profilo AutoEQ / Equalizer APO (righe «Preamp:» e «Filter 1: ON PK Fc …»)\n• GraphicEQ («GraphicEQ: 20 -3.2; 21 -3.1; …»)\n• misura della cuffia: righe «frequenza,dB» (es. «1000,92.5»), da 20 Hz a 20 kHz.\n\n«\(u0.lastPathComponent)» non è nessuno dei tre.")
                return
            }
            guard let nd = Measure.need(fromMeasures: ms) else { alert("Manca il target", "Non trovo la curva di riferimento nell'app."); return }
            prof = Measure.fit(nd)
            d.set(nd, forKey: "measureNeed")
            let span = "\(DSPPanel.hz(ms[0].first!.0))–\(DSPPanel.hz(ms[0].last!.0))"
            what = (ms.count > 1 ? "misura: \(ms.count) file (media), " : "misura: ") + "\(ms[0].count) punti \(span) → correzione verso Harman (cuffie) con \(prof.filters.count) filtri"
            fileText = ""
        }
        guard !prof.filters.isEmpty else { alert("Niente da correggere", "Ho letto il file (\(what)), ma non serve nessun filtro."); return }
        guard let n = askName("Nome del profilo cuffia (marca e modello)", start) else { return }
        if FileManager.default.fileExists(atPath: MyHeadphones.url(n).path) {
            let c = NSAlert(); c.messageText = "«\(n)» esiste già. Sostituirlo?"
            c.addButton(withTitle: "Sostituisci"); c.addButton(withTitle: "Annulla")
            guard c.runModal() == .alertFirstButtonReturn else { return }
        }
        let named = Profile(name: n, preamp: prof.preamp, filters: prof.filters)
        do {
            if fileText.isEmpty || !what.hasPrefix("profilo") { try MyHeadphones.save(named, as: n) } else { try fileText.write(to: MyHeadphones.url(n), atomically: true, encoding: .utf8) }
        } catch { flash("Non riesco a salvare."); return }
        var ms = d.stringArray(forKey: "hpMeasured") ?? []   // 0.49.3
        if !ms.contains(Self.hpSign(named)) { ms.append(Self.hpSign(named)); d.set(Array(ms.suffix(100)), forKey: "hpMeasured") }
        pushUndo()
        cur.profile = named
        applySetup(); saveState(); rememberHeadphone()   // 0.48.2
        Log.write("importato profilo cuffia \(n): \(what), volume \(prof.preamp) dB")
        flash("Profilo cuffia «\(n)»: \(what) · volume \(Self.dbText(prof.preamp))")
    }
    func alert(_ title: String, _ text: String) {
        let a = NSAlert(); a.messageText = title; a.informativeText = text; a.addButton(withTitle: "OK"); a.runModal()
        flash(title)
    }

    @objc func pickStandard() {
        cur.profile = HeadphoneCatalog.standard
        cur.name = ""
        hpMute = false; parNow()
        applySetup(); saveState(); rememberHeadphone()   // 0.48.2
        flash("Profilo standard (generico): non è una misura delle tue cuffie")
    }

    /// Il profilo cuffia si aggiunge alle tue bande (non le cancella).
    @objc func pickHeadphone(_ it: NSMenuItem) {
        guard it.tag < searchResults.count else { return }
        let e = searchResults[it.tag]
        flash("Carico \(e.n)…")
        catalog.profile(e) { [weak self] p in
            guard let self = self else { return }
            guard let p = p else { self.flash("Profilo non scaricato: controlla internet."); return }
            self.cur.profile = p
            self.cur.name = ""
            self.hpMute = false; self.parNow()
            self.applySetup(); self.saveState(); self.rememberHeadphone()   // 0.48.2
            self.flash("Profilo cuffia: \(e.n)")
            DispatchQueue.main.async { self.checkOverlap() }
        }
    }

    // MARK: stato e misure

    var flashText: String?
    var flashUntil = Date.distantPast
    func flash(_ s: String) { flashText = s; flashUntil = Date().addingTimeInterval(4); tick() }

    var lastMove = Date()
    var lastHard: UInt = 0
    var watchdogRestarts = 0
    var lastLog = Date.distantPast
    var spec: [Double] = []
    var specFraction = UserDefaults.standard.object(forKey: "specFraction") as? Int ?? 12   // 3 = 1/3 d'ottava, 12 = 1/12
    var limRed = 0.0
    var limShownUntil = Date.distantPast
    var outPeakHold: Float = 0
    var diffDb: Double?
    let diffLabel = label("", 10, Theme.dim)

    static func db(_ p: Float) -> String {
        p < 0.00001 ? "silenzio" : String(format: "%.1f dB", 20 * log10(Double(p))).replacingOccurrences(of: "-", with: "−")
    }

    /// 20 volte al secondo: spettro, misuratori, limitatore.
    // 0.16.3 luci vive del DAC: livello, bassi e alti dal suono che esce (solo con la scheda DAC aperta)
    var llAvgB = -60.0, llAvgT = -60.0, llB = 0.0, llT = 0.0, llL = 0.0
    func tickLights() {
        let p = DACPanel.shared
        guard p.lightsVisible else { return }
        let on = p.dacOn && powered && !bypass && audio.running
        guard on else { p.lights.set(level: 0, bass: 0, treble: 0, on: false); return }
        let x = audio.recent(2048), fs = max(8000, audio.sampleRate)
        let kL = 1 - exp(-2 * Double.pi * 150 / fs), kH = 1 - exp(-2 * Double.pi * 5000 / fs)
        var lp = 0.0, lp5 = 0.0, eA = 0.0, eB = 0.0, eT = 0.0
        for v in x { let d = Double(v); lp += (d - lp) * kL; lp5 += (d - lp5) * kH; let h = d - lp5; eA += d * d; eB += lp * lp; eT += h * h }
        let n = Double(max(1, x.count))
        func db(_ e: Double) -> Double { 10 * log10(e / n + 1e-12) }
        let dA = db(eA), dB = db(eB), dT = db(eT)
        if dA < -70 { p.lights.set(level: 0, bass: 0, treble: 0, on: false); return }
        llAvgB += (dB - llAvgB) * 0.02; llAvgT += (dT - llAvgT) * 0.02   // media lenta: le luci pulsano rispetto al brano
        let tl = max(0, min(1, (dA + 40) / 34))
        let tb = max(0, min(1, (dB - llAvgB + 3) / 9)), tt = max(0, min(1, (dT - llAvgT + 3) / 9))
        llL += (tl - llL) * 0.3
        llB = tb > llB ? tb : llB * 0.82; llT = tt > llT ? tt : llT * 0.75   // salgono subito, scendono piano
        p.lights.set(level: llL, bass: llB, treble: llT, on: true)
    }

    /// 0.20.0 la riga sotto la manopola: sempre lo stesso numero della manopola, con tutto quello che lo compone
    func showLevelTotal() {
        let hr = eqc_headroom_db(audio.dsp), pr = eqc_protect_db(audio.dsp)
        func f1(_ v: Double) -> String { (abs(v) < 0.05 ? "0" : String(format: "%+.1f", v)).replacingOccurrences(of: "-", with: "−").replacingOccurrences(of: ".", with: ",") }
        var t = "in uscita " + f1(dial.live ?? (cur.level + lastPre + hr)) + " dB"
        if abs(lastPre) >= 0.05 { t += " · cuffia " + f1(lastPre) }
        if hr < -0.05 { t += " · tetto " + f1(hr) }
        let rest = pr - limRed
        if dial.live != nil && rest < -0.05 { t += " · picchi " + f1(rest) }
        if levelTotal.stringValue != t {
            levelTotal.stringValue = t
            levelTotal.toolTip = t + ". Scelto da te: " + f1(cur.level) + " dB. «Picchi»: quanto abbassano in questo momento anti-distorsione e limitatore."
        }
    }
    func fastTick() {
        tickLights()
        guard audio.running, window.isVisible, window.occlusionState.contains(.visible) else {
            if !audio.running { if !spec.isEmpty { spec = []; graph.spectrum = []; meters.levels = [0, 0, 0, 0] }; if window.isVisible { frontFast([0, 0, 0, 0]) } }
            return
        }
        let pk = audio.takePeaks()
        meters.levels = pk
        // 0.16.0 la manopola mostra anche il livello vero in uscita (Livello + cuffia + tetto + anti-distorsione + limitatore), che si muove
        if powered && !bypass {
            let live = cur.level + lastPre + eqc_headroom_db(audio.dsp) + eqc_protect_db(audio.dsp) - limRed
            dial.live = dial.live.map { $0 + (live - $0) * 0.3 } ?? live
            showLevelTotal()
        } else if dial.live != nil { dial.live = nil }
        let iP = Double(max(pk[0], pk[1])), oP = Double(max(pk[2], pk[3]))
        inHold = max(iP, inHold * 0.995); outHold2 = max(oP, outHold2 * 0.995)
        meterTicks += 1
        if meterTicks % 5 == 0 {
            func db(_ v: Double) -> String { v < 0.00001 ? "−∞" : String(format: "%.1f", 20 * log10(v)).replacingOccurrences(of: "-", with: "−").replacingOccurrences(of: ".", with: ",") }
            func sdb(_ v: Double) -> String { v > 1.0006 ? "+" + db(v) : db(v) }
            peakText = "IN \(sdb(inHold)) dB\nOUT \(db(outHold2)) dB"
            diffLabel.toolTip = (inHold > 1.0006 ? "IN sopra 0 dB: Musica lavora in virgola mobile e il brano supera lo 0 dB; EQPec lo riporta sotto con Livello e limitatore. " : inHold >= 0.99 ? "IN pieno: il brano arriva già al massimo (0 dB). È normale, non è una distorsione di EQPec. " : "") + "IN = brano prima di EQPec, OUT = dopo EQPec. OUT − IN = quanto EQPec alza o abbassa in media."
        }
        if iP > 0.001 && oP > 0.00001 {
            let dd = 20 * log10(oP / iP)
            diffDb = diffDb.map { $0 + (dd - $0) * 0.05 } ?? dd
        }
        if let dd = diffDb {
            _ = dd
            let hear: Double = bypass ? 0 : eqc_bypass_match_db(audio.dsp)   // 0.41.0 come lo sente l'orecchio: la differenza dei picchi ingannava, coi bassi alzati
            let t = peakText + "\n" + (abs(hear) < 0.5 ? "volume pari" : "volume " + String(format: "%+.1f", hear).replacingOccurrences(of: "-", with: "−").replacingOccurrences(of: ".", with: ","))
            if diffLabel.stringValue != t { diffLabel.stringValue = t }
        }
        outPeakHold = max(pk[2], pk[3], outPeakHold * 0.97)
        let bands = fft.octave(audio.recent(Spectrum.n), rate: audio.sampleRate, fraction: specFraction)
        if spec.count != bands.count { spec = bands } else {
            for i in 0..<bands.count { spec[i] = max(bands[i], spec[i] - 1.2) }   // discesa morbida
        }
        graph.spectrum = spec
        frontFast(pk)   // 0.22.0
        if curTab == 4 { tickCompare() }
        if curTab == 6 { tickAnalysis() }
        if curTab == 5 { soloPanel.view.spectrum = spec } else if !soloPanel.view.spectrum.isEmpty { soloPanel.view.spectrum = [] }
        if curTab == 2 { filtersPanel.graph.spectrum = spec } else if !filtersPanel.graph.spectrum.isEmpty { filtersPanel.graph.spectrum = [] }
        let l = eqc_take_limiter_db(audio.dsp)
        advLimHold = max(advLimHold, -l)
        if l < -3, Date().timeIntervalSince(lastLimLog) > 5 { lastLimLog = Date(); Log.write(String(format: "limitatore: %.1f dB (Livello %.1f, soglia %.1f)", l, cur.level, cur.limThr)) }
        // indicatore vivo: sale subito, scende piano (circa 10 dB al secondo)
        limRed = max(-l, limRed - 0.5)
        if limRed < 0.05 { limRed = 0 }
        limiterBox.reduction = limRed
        if bypass {   // 0.41.1 l'originale non passa dal limitatore
            limRed = 0; limiterBox.reduction = 0
            limiterLabel.stringValue = "a riposo: suona l'originale"; limiterLabel.textColor = Theme.dim; limiterBox.fill = Theme.panel
        } else if cur.limType == 0 {
            limiterLabel.stringValue = "spento: nessuna protezione"; limiterLabel.textColor = Theme.dim; limiterBox.fill = Theme.panel
        } else if limRed > 0.05 {
            limiterLabel.stringValue = "attivo: abbassa " + String(format: "%.1f dB", limRed).replacingOccurrences(of: ".", with: ",")
            limiterLabel.textColor = Theme.text; limiterBox.fill = Theme.limiterOn
        } else {
            limiterLabel.stringValue = "fermo, tutto ok"
            limiterLabel.textColor = Theme.dim; limiterBox.fill = Theme.panel
        }
        limiterBox.needsDisplay = true
        // 0.13.6 protezione distorsione: spia con i dB tolti all'ingresso, messaggio quando comincia
        let pr = eqc_protect_db(audio.dsp)
        if pr < -0.1 {
            let t = "anti-distorsione " + String(format: "%.1f dB", pr).replacingOccurrences(of: "-", with: "−").replacingOccurrences(of: ".", with: ",")
            if peakLabel.stringValue != t { peakLabel.stringValue = t; peakLabel.textColor = Theme.amber }
            var pk = 0.0, tg = 0.0; eqc_protect_info(audio.dsp, &pk, &tg)
            peakLabel.toolTip = "Anti-distorsione: i picchi arriverebbero a \(Self.dbText(pk))FS prima del limitatore (limite \(Self.dbText(tg))FS). EQPec abbassa piano solo il livello d'ingresso; i tuoi cursori non cambiano. Si spegne nella scheda DSP › Dinamica. Picco uscita \(Self.db(outPeakHold))."
            if pr < -1, !protWarned {
                protWarned = true
                Log.write(String(format: "protezione: ingresso %.1f dB (picco %.1f dBFS prima del limitatore, limite %.1f)", pr, pk, tg))
                flash("Anti-distorsione: ingresso abbassato di " + String(format: "%.1f dB", -pr).replacingOccurrences(of: ".", with: ",") + " (i picchi facevano lavorare troppo il limitatore). I tuoi cursori non cambiano.")
            }
        } else {
            if pr == 0 { protWarned = false }
            let t = "picco uscita " + Self.db(outPeakHold)
            if peakLabel.stringValue != t { peakLabel.stringValue = t; peakLabel.textColor = Theme.dim; peakLabel.toolTip = cur.dsp.protOn || (cur.dsp.ceilingOn && cur.dsp.ceilingAuto) ? "Protezione automatica accesa: ferma, tutto ok" : nil }
        }
    }
    var protWarned = false
    var testCompare: ([Double], [Double])?
    var inGrid = (0.0, 0.0)   // 0.13.11 quota di campioni sulla griglia 16 / 24 bit

    var tersHalf = false
    func tick() {
        tersHalf.toggle(); if tersHalf { Tersite.shared.tick() }   // 0.50.0 una volta al secondo
        tickCount2 += 1
        anaAutoLevel()   // 0.15.0
        if parWait && active == 0 && powered && !bypass && audio.running && !gara.on && inHold > 0.01 {   // 0.41.0 dopo la pulizia: volume pari appena c'e' musica da misurare
            parTicks += 1
            if parTicks > 20 { parWait = false; parNow(); applySetup(); saveState() }
        }
        tickDR()         // 0.16.3
        frontRefresh(); layoutTicks += 1; if layoutTicks % 2 == 0 { layoutTick() }   // 0.21.0
        diaryTick()      // 0.18.3
        let ck = !audio.running || !d.bool(forKey: "clockLock") ? "" : audio.clock.locked ? "● orologio agganciato" : audio.clockLocked ? "orologio: aggancio…" : "orologio: di macOS"
        if clockLabel.stringValue != ck { clockLabel.stringValue = ck; clockLabel.textColor = ck.hasPrefix("●") ? Theme.green : Theme.inkDim; clockLabel.toolTip = commaNum(audio.clock.status) }
        tickLoudness()   // 0.16.3
        tickInputTrim()  // 0.16.3
        tickAlbumMemory() // 0.16.3
        soundWatch()      // 0.41.1
        if tickCount2 % 4 == 0 { tickKbps() }
        if tickCount2 % 2 == 0 { DACPanel.shared.source(trackBits: trackBits, inBits: inBits, rate: audio.sampleRate) }   // 0.14.0
        if tickCount2 % 2 == 0 && audio.running && !bypass {   // ogni secondo: bit del segnale in ingresso (maggioranza degli ultimi 5)
            var hf = -200.0
            let x = audio.recentIn(Spectrum.n)
            let b = Int(eqc_estimate_input(x, Int32(x.count), audio.sampleRate, &hf))
            if b >= 0 {
                inBitsHist.append(b); if inBitsHist.count > 5 { inBitsHist.removeFirst() }
                let m = Dictionary(grouping: inBitsHist, by: { $0 }).max { $0.value.count < $1.value.count }?.key ?? -1
                var g16 = 0.0, g24 = 0.0, gnz = 0.0
                eqc_input_grid(x, Int32(x.count), &g16, &g24, &gnz)
                inGrid = (g16, g24)
                if m != inBits { inBits = m; Log.write(String(format: "ingresso: %@ a %.0f Hz (su griglia 16 bit %.0f%%, 24 bit %.0f%%, campioni non nulli %.0f%%)", m == 0 ? "bit non noti" : "\(m) bit", audio.sampleRate, g16 * 100, g24 * 100, gnz * 100)) }
                inHF = hf
            }
        }
        if tickCount2 % 4 == 0, window.isVisible, let cv = window.contentView { var c: [String] = []; cutTexts(in: cv, &c) }   // suggerimenti col testo intero
        eqc_housekeeping(audio.dsp)
        tickAutomatic()
        var nanCount: UInt = 0
        let nan = eqc_take_nan(audio.dsp, &nanCount)
        if nan != 0 {
            let where_ = ["", "filtri", "moduli DSP", "convoluzione", "compressore / livello", "limitatore"][Int(max(0, min(5, nan)))]
            Log.write("numeri non validi in \(where_): motore azzerato (volta n. \(nanCount)) | \(dspSummary.stringValue) | Livello \(cur.level)")
            flash("EQPec si è azzerato da solo (\(where_)): il suono riparte")
        }
        // diagnosi dei colpi: arrivano gia' dall'ingresso (Musica / driver) o nascono in EQPec?
        if audio.running {
            let ji = audio.jumps(false), jo = audio.jumps(true)
            if ji < lastJumps.0 || jo < lastJumps.1 { lastJumps = (0, 0) }
            if ji > lastJumps.0 || jo > lastJumps.1 {
                Log.write("salti bruschi: ingresso +\(ji - lastJumps.0), uscita +\(jo - lastJumps.1) | \(dspSummary.stringValue) | Livello int. \(String(format: "%.1f", eqc_agc_db(audio.dsp))) dB | limitatore \(Self.limChoices[max(0, min(7, cur.limType))]) soglia \(cur.limThr) | Livello \(cur.level) | bypass \(bypass)")
            }
            lastJumps = (ji, jo)
            let hz = audio.jumps(2)
            if hz < lastHoles { lastHoles = 0 }
            if hz > lastHoles {
                Log.write("buchi nell'ingresso: +\(hz - lastHoles) (audio mancante dal ponte \(audio.bridgeName)) | uscita \(audio.output?.name ?? "?") | buffer \(audio.bufferFrames) | brano \(nowPlaying)")
                if hz - lastHoles >= 2 && !captureSaved {   // una serie di buchi = i clic: salvo i 5 secondi grezzi per ascoltarli
                    captureSaved = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                        guard let self = self else { return }
                        let u = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/EQPec-colpo.wav")
                        Log.write("registrazione dei buchi: \(self.audio.saveCapture(seconds: 5, to: u) ? u.path : "non riuscita")")
                    }
                }
            }
            if hz > lastHoles && silentTicks < 4 { dropNote("buco dal ponte") }   // 0.42.1
            lastHoles = hz
            let sk = audio.jumps(4)
            if sk < lastSkips { lastSkips = 0 }
            if sk > lastSkips && silentTicks < 4 { dropNote("il Mac ha saltato \(sk - lastSkips) giri") }
            lastSkips = sk
            let gz = audio.jumps(3)
            if gz < lastGuards { lastGuards = 0 }
            if gz > lastGuards {
                dropNote("ingresso rovinato")   // 0.42.1
                Log.write("guardia: ingresso rovinato dal ponte \(audio.bridgeName), ammutolito (volta n. \(gz)) | Musica aperta \(NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == "com.apple.Music" })")
                if !captureSaved {
                    captureSaved = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                        guard let self = self else { return }
                        let u = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/EQPec-colpo.wav")
                        Log.write("registrazione del colpo: \(self.audio.saveCapture(seconds: 5, to: u) ? u.path : "non riuscita")")
                    }
                }
            }
            lastGuards = gz
            let ms = Double(audio.takeMaxMs()), budget = Double(audio.bufferFrames) / max(1, audio.sampleRate) * 1000
            if ms > budget * 0.5 { Log.write(String(format: "giro lento: %.1f ms su %.1f ms | ", ms, budget) + dspSummary.stringValue) }
            if !window.isVisible || !window.occlusionState.contains(.visible) {
                let l = eqc_take_limiter_db(audio.dsp)
                if l < -3, Date().timeIntervalSince(lastLimLog) > 5 { lastLimLog = Date(); Log.write(String(format: "limitatore: %.1f dB (Livello %.1f, soglia %.1f)", l, cur.level, cur.limThr)) }
            }
        }
        if let b = AudioDevice.blackHole(), audio.running {
            let v = Double(vol.shown)
            if abs(v - macVolume) > 0.02 { macVolume = v; if cur.dsp.loudOn { applyDSP(); refreshCurve() } }
        }
        declareLatency()
        let lp = audio.latencyParts(truePeak: cur.limType == 2 || cur.limType >= 5, convolution: (cur.dsp.convOn && !cur.dsp.convFile.isEmpty) || roomOn)
        // con il Bluetooth il Mac dichiara un ritardo "di sicurezza" molto alto che non e' misurato: lo mostro come stima
        let bt = audio.output?.isBluetooth ?? false
        latencyLabel.stringValue = audio.running ? (bt ? String(format: "EQPec %.0f ms", lp.ours) : String(format: "%.0f ms", lp.total)) : "—"
        let vs = videoSync == 0 ? "" : " · video " + String(format: "%+.0f", videoSync).replacingOccurrences(of: "-", with: "−")
        latencyDetail.stringValue = audio.running ? (bt ? (vs.isEmpty ? String(format: "BT dichiarato %.0f", lp.device) : String(format: "BT %.0f", lp.device) + vs)
            : (vs.isEmpty ? String(format: "EQPec %.0f + uscita %.0f", lp.ours, lp.device) : String(format: "%.0f + %.0f", lp.ours, lp.device) + vs)) : ""
        let si = audio.splitInfo()
        latencyDetail.toolTip = "Il ritardo di EQPec (ponte, buffer, coda, anticipo del limitatore) è calcolato. Quello dell'uscita è il valore che il Mac dichiara per la cuffia: con il Bluetooth è il codec, uguale con ogni app."
            + (audio.split ? String(format: " Bluetooth: ponte e cuffia separati, coda %.0f campioni, correzione orologio %+.0f ppm%@.", si.fill, si.ppm, si.under > 0 ? ", vuoti \(si.under)" : "") : "")
            + " Clic per la Sincronia video."
        let hard = UInt(eqc_hard_clips(audio.dsp))
        clipLabel.stringValue = hard == 0 ? "nessun clip" : "clip: \(hard) da quando è acceso"
        clipLabel.toolTip = "Campioni tagliati oltre 0 dB in uscita, contati da quando EQPec è acceso. Rosso = ce ne sono di nuovi adesso: abbassa il Livello o la soglia del limitatore (−0,5 dB)."
        clipLabel.textColor = hard != lastHard ? Theme.red : Theme.dim
        meters.outClip = hard != lastHard
        lastHard = hard
        var color = Theme.green
        var text: String
        let inPk = audio.takePeak(), outPk = audio.takeOutPeak()
        if audio.running {
            let cb = audio.callbacks
            if cb != lastCallbacks { lastMove = Date(); lastCallbacks = cb; watchdogRestarts = 0 }
            silentTicks = inPk > 0.00001 ? 0 : silentTicks + 1
        }
        let bh = AudioDevice.blackHole()
        let macOnBH = bh != nil && AudioDevice.defaultOutput() == bh!.id
        let outName = audio.output?.name ?? "-"
        if let f = flashText, Date() < flashUntil {
            text = f
        } else if offHold && audio.running {
            text = "Spento a volume pari: la musica passa com'è, Tales tiene solo il volume per \(audio.output?.name ?? "l'uscita")"; color = Theme.inkDim
        } else if !powered {
            text = "Spento: il Mac suona direttamente su \(AudioDevice.byUID(outputUID ?? "")?.name ?? "l'uscita scelta"), senza EQ"; color = Theme.inkDim
        } else if let e = errorText {
            text = e; color = Theme.red
        } else if !audio.running {
            text = "Fermo"; color = Theme.amber
        } else if Date().timeIntervalSince(lastMove) > 3 {
            text = "L'audio non gira verso \(outName)."; color = Theme.red
            if watchdogRestarts < 3 { watchdogRestarts += 1; lastMove = Date(); Log.write("callback fermi: riavvio \(watchdogRestarts)"); scheduleRestart("callback fermi") }
        } else if !audio.outputMapped {
            text = "Uscita \(outName) non trovata nel collegamento."; color = Theme.red
        } else if !macOnBH {
            text = "L'uscita del Mac non è \(bh?.name ?? "BlackHole"): Preferenze di Sistema › Suono › Uscita › \(bh?.name ?? "BlackHole 2ch")"; color = Theme.amber
        } else if let b = bh, b.isMuted || (b.outputVolume ?? 1) < 0.02 {
            text = "Volume del Mac a zero: alzalo coi tasti volume"; color = Theme.amber
        } else if silentTicks > 4 {
            let mic = AVCaptureDevice.authorizationStatus(for: .audio)
            text = mic == .authorized ? "In attesa di musica"
                : "Permesso Microfono mancante: Preferenze di Sistema › Sicurezza e Privacy › Privacy › Microfono › EQPec"
            color = mic == .authorized ? Theme.inkDim : Theme.red
        } else {
            let (rate, why) = rateText()
            ratePopup.toolTip = why
            // 0.50.2 fermi e sganci subito dopo lo stato: in fondo alla riga venivano tagliati
            text = (bypass ? "Originale" : soloPanel.on ? "SOLO BANDE" : "In funzione")
                + (audio.recentOverloads == 0 ? " · nessun fermo" : " · fermi: \(audio.recentOverloads)")
                + dropText() + " · \(rate)"
                + (audio.clockLocked ? (audio.clock.locked ? " · orologio agganciato" : " · orologio: aggancio…") : "")
            if text.count + labStatusShort.count <= 175 { text += labStatusShort }   // 0.49.6 mai troncato: se non ci sta, lo dice gia' Eraclito
            let lt: String = labMode == 0 ? "spento · clic per aprire" : String(labStatusShort.dropFirst(" · Laboratorio: ".count))
            if frontPanel.labText.stringValue != lt { frontPanel.labText.stringValue = lt; frontPanel.labText.textColor = labMode == 0 ? Theme.dim : Front.amber }
            if audio.recentOverloads > 0 || (soloPanel.on && !bypass) { color = Theme.amber }
        }
        _ = outPk
        // 0.16.10 la riga in basso tiene ogni messaggio almeno 4 s (prima cambiava troppo in fretta per leggerla); gli avvisi rossi subito
        let shown = Self.fitStatus(text)
        if shown != statusLabel.stringValue && Date().timeIntervalSince(statusShownAt) < 4 && color != Theme.red { return }
        if shown != statusLabel.stringValue { statusShownAt = Date() }
        statusLabel.stringValue = shown
        statusLabel.toolTip = text
        statusDot.textColor = color
        if Date().timeIntervalSince(lastLog) > 30 {
            lastLog = Date()
            Log.write("stato: \(text) | callback \(audio.callbacks) | Mac su BlackHole \(macOnBH) | Livello \(cur.level) | \(dspSummary.stringValue) | IN \(Self.db(inPk)) OUT \(Self.db(outPk))")
        }
    }

    @objc func testTone() {
        audio.setTestTone(true)
        flash("Tono di prova su \(audio.output?.name ?? "-")…")
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.audio.setTestTone(false) }
    }

    // MARK: salvataggio

    func loadState() {
        let dec = JSONDecoder()
        if let data = d.data(forKey: "setup"), let s = try? dec.decode(Setup.self, from: data) {
            cur = s
        } else {
            // dalle versioni 0.1.x
            if let g = d.array(forKey: "gains") as? [Double], g.count == 31 { cur.gains = g }
            cur.level = d.double(forKey: "level")
            if let data = d.data(forKey: "profile"), let p = try? dec.decode(Profile.self, from: data) { cur.profile = p }
            if d.object(forKey: "qIndex") != nil { cur.qIndex = d.integer(forKey: "qIndex") }
            cur.layout = d.integer(forKey: "bandLayout")
        }
        active = d.integer(forKey: "activeSlot") == 1 ? 1 : 0
        slots = [cur, cur]
        if let data = d.data(forKey: "slots"), let s = try? dec.decode([Setup].self, from: data), s.count == 2 { slots = s }
        slots[active] = cur
        powered = d.object(forKey: "powered") as? Bool ?? true
        outputUID = d.string(forKey: "outputUID")
        let dd = d.double(forKey: "dioDelta")   // 0.45.0
        if dd != 0 { cur.level = max(-24, min(10, cur.level + dd)); slots[active] = cur; d.set(0, forKey: "dioDelta") }
    }

    /// 0.13.3 memoria per uscita: l'ultimo setup usato su ogni uscita (cuffie, AirPods, DAC...) torna da solo
    var perOutput: Bool { d.object(forKey: "perOutputSetup") as? Bool ?? true }
    func restoreSetupForOutput() {
        guard let uid = audio.output?.uid else { return }
        defer { d.set(uid, forKey: "lastSetupUID") }
        guard perOutput, let last = d.string(forKey: "lastSetupUID"), last != uid else { return }
        guard let data = d.data(forKey: "setupFor_" + uid), let st = try? JSONDecoder().decode(Setup.self, from: data), st != cur else { return }
        pushUndo()
        let had = cur
        cur = st
        let hpNote = keepHeadphone("setup dell'uscita")   // 0.48.2
        demiTidy(had)   // 0.41.0
        let note = advisorAfterNewSetup(name: st.name, reset: false) + hpNote
        let name = audio.output?.displayName ?? "uscita"
        Log.write("memoria uscita: \(name) -> setup «\(st.name)»")
        DispatchQueue.main.async { [weak self] in
            self?.flash("\(name): rimesso il tuo setup" + (st.name.isEmpty ? "" : " «\(st.name)»") + note)
        }
    }
    @objc func toggleBtAggregate(_ m: NSMenuItem) {
        let on = !d.bool(forKey: "btAggregate"); d.set(on, forKey: "btAggregate"); m.state = on ? .on : .off
        Log.write("Bluetooth: \(on ? "collegamento combinato" : "separato")")
        flash(on ? "Bluetooth: collegamento combinato (come prima)" : "Bluetooth: ponte e cuffia separati (meno ritardo)")
        if (powered || offHold) && (audio.output?.isBluetooth ?? false) { startAudio() }
    }
    @objc func togglePerOutput(_ m: NSMenuItem) {
        d.set(!perOutput, forKey: "perOutputSetup"); m.state = perOutput ? .on : .off
        flash(perOutput ? "Ogni uscita ricorda il suo setup" : "Stesso setup per tutte le uscite")
    }

    func saveState() {
        let enc = JSONEncoder()
        slots[active] = cur
        d.set(try? enc.encode(cur), forKey: "setup")
        if audio.running, let uid = audio.output?.uid { d.set(try? enc.encode(cur), forKey: "setupFor_" + uid) }
        d.set(try? enc.encode(slots), forKey: "slots")
        d.set(active, forKey: "activeSlot")
    }

    // MARK: barra dei menu

    func buildStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.autosaveName = "EQPecMenuBar"   // macOS ricorda il posto; se era stata nascosta torna visibile
        item.isVisible = true
        item.behavior = []                    // non si toglie trascinandola via per sbaglio
        item.button?.toolTip = "EQPec"
        if let img = NSImage(contentsOf: Presets.resources.appendingPathComponent("menubar.png")) {
            img.size = NSSize(width: 18, height: 18)
            img.isTemplate = true
            item.button?.image = img
        } else {
            item.button?.title = "EQ"
        }
        let m = NSMenu()
        m.delegate = self
        item.menu = m
        statusItem = item
    }

    func menuNeedsUpdate(_ m: NSMenu) {
        guard m == statusItem?.menu else { return }
        m.removeAllItems()
        func add(_ t: String, _ sel: Selector, on: Bool? = nil) {
            let it = NSMenuItem(title: t, action: sel, keyEquivalent: "")
            it.target = self
            if let on = on { it.state = on ? .on : .off }
            m.addItem(it)
        }
        add("EQPec acceso", #selector(togglePower), on: powered)
        add("Bypass (suono originale)", #selector(toggleBypass), on: bypass)
        m.addItem(.separator())
        add("A", #selector(selectA), on: active == 0)
        add("B", #selector(selectB), on: active == 1)
        m.addItem(.separator())
        let pm = NSMenu()
        presetMenuItems(into: pm)
        let pi = NSMenuItem(title: "Preset", action: nil, keyEquivalent: "")
        pi.submenu = pm
        m.addItem(pi)
        m.addItem(.separator())
        add("Apri EQPec", #selector(showWindow))
        add("Apri al login", #selector(toggleLogin), on: LoginItem.enabled)
        m.addItem(.separator())
        let q = NSMenuItem(title: "Esci da EQPec", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        m.addItem(q)
    }

    @objc func toggleLogin() {
        LoginItem.set(!LoginItem.enabled)
        loginCheck.state = LoginItem.enabled ? .on : .off
        flash(LoginItem.enabled ? "EQPec si aprirà da solo all'accensione del Mac" : "Avvio al login tolto")
    }

    // MARK: finestra

    func buildMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem(); main.addItem(appItem)
        let am = NSMenu()
        am.addItem(withTitle: "Informazioni su EQPec", action: #selector(about), keyEquivalent: "").target = self
        am.addItem(.separator())
        am.addItem(withTitle: "Nascondi EQPec", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        am.addItem(withTitle: "Esci da EQPec", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = am
        let editItem = NSMenuItem(); main.addItem(editItem)
        let em = NSMenu(title: "Modifica")
        em.addItem(withTitle: "Annulla modifica EQ", action: #selector(undoEQ), keyEquivalent: "z").target = self
        let redoItem = NSMenuItem(title: "Ripeti modifica EQ", action: #selector(redoEQ), keyEquivalent: "z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]; redoItem.target = self; em.addItem(redoItem)
        em.addItem(.separator())
        em.addItem(withTitle: "Taglia", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        em.addItem(withTitle: "Copia", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        em.addItem(withTitle: "Incolla", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        em.addItem(withTitle: "Seleziona tutto", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = em
        let audioItem = NSMenuItem(); main.addItem(audioItem)
        let au = NSMenu(title: "Audio")
        // 0.39.2 poche voci: quello che si usa ascoltando, il resto in tre sottomenu
        func sub(_ t: String) -> NSMenu {
            let it = NSMenuItem(title: t, action: nil, keyEquivalent: ""), m = NSMenu(title: t)
            it.submenu = m; au.addItem(it); return m
        }
        au.addItem(withTitle: "Dillo al Demiurgo: com'è il suono?", action: #selector(tellOpen), keyEquivalent: "").target = self   // 0.39.1
        au.addItem(withTitle: "Foglio prove…", action: #selector(proveOpen), keyEquivalent: "").target = self   // 0.40.0
        au.addItem(withTitle: "Epidauro: ascolta in un luogo…", action: #selector(roomOpen), keyEquivalent: "").target = self   // 0.38.0
        au.addItem(.separator())
        let mDemi = sub("Demiurgo e Tiranno")   // 0.40.0 gare e confronti stanno nel Foglio prove
        au.addItem(.separator())
        let mHp = sub("Cuffia e memoria"), mTec = sub("Tecnico")
        let ti = mDemi.addItem(withTitle: "Demiurgo: impara i miei gusti", action: #selector(toggleTaste(_:)), keyEquivalent: "")
        ti.target = self; ti.state = tasteOn ? .on : .off
        mDemi.addItem(withTitle: "Cosa ha imparato il Demiurgo…", action: #selector(tasteShow), keyEquivalent: "").target = self
        mDemi.addItem(pariMenu())
        let tf = mDemi.addItem(withTitle: "Tiranno a dose piena", action: #selector(toggleTirFull(_:)), keyEquivalent: "")
        tf.target = self; tf.state = tirFull ? .on : .off
        for (t, a, k) in [("Originale", #selector(toggleBypass), "b"), ("Memoria A", #selector(selectA), "1"), ("Memoria B", #selector(selectB), "2")] {
            let it = au.addItem(withTitle: t, action: a, keyEquivalent: k)   // non si vedono, ma le scorciatoie restano
            it.target = self; it.isHidden = true; it.allowsKeyEquivalentWhenHidden = true
        }
        let hpAir = mHp.addItem(withTitle: "Cuffia: lascia passare l'aria dei musicisti", action: #selector(toggleAirHP(_:)), keyEquivalent: "")
        hpAir.target = self; hpAir.state = airHP ? .on : .off; airItem = hpAir
        let li = mHp.addItem(withTitle: "Loudness automatico a volume basso", action: #selector(toggleLoudness(_:)), keyEquivalent: "")
        li.target = self; li.state = loudOn ? .on : .off; loudItem = li
        let ri = mHp.addItem(withTitle: "Ricorda le regolazioni per ogni disco", action: #selector(toggleAlbumMemory(_:)), keyEquivalent: "")
        ri.target = self; ri.state = albumMemOn ? .on : .off
        let po = NSMenuItem(title: "Ricorda il setup per ogni uscita", action: #selector(togglePerOutput(_:)), keyEquivalent: "")
        po.target = self; po.state = perOutput ? .on : .off
        po.toolTip = "Cuffie, AirPods, DAC: ognuna ritrova l'ultimo setup (bande, preset, DSP) che hai usato con lei"
        mHp.addItem(po)
        mTec.addItem(withTitle: "DAC e Timbro…", action: #selector(showDAC), keyEquivalent: "d").target = self
        mTec.addItem(withTitle: "Diario del suono…", action: #selector(showDiary), keyEquivalent: "").target = self   // 0.18.3
        mTec.addItem(withTitle: "Esporta il suono per il DAC vero (CamillaDSP)…", action: #selector(exportCamilla), keyEquivalent: "").target = self
        mTec.addItem(.separator())
        let ck = mTec.addItem(withTitle: "Orologio agganciato (senza ricalcolo)", action: #selector(toggleClockLock(_:)), keyEquivalent: "")   // 0.19.0
        ck.target = self; ck.state = d.bool(forKey: "clockLock") ? .on : .off
        ck.toolTip = "Il ponte EQPec segue l'orologio delle cuffie: macOS non deve più ricalcolare il segnale (bit perfect anche sull'orologio). Se non regge, EQPec torna da solo alla correzione di macOS."
        let dx = mTec.addItem(withTitle: "Escludi i DAC virtuali (anche da Demiurgo e Tiranno)", action: #selector(toggleDacOut(_:)), keyEquivalent: "")
        dx.target = self; dx.state = DACPanel.shared.excluded ? .on : .off; dacOutItem = dx
        let ba = NSMenuItem(title: "Bluetooth: collegamento combinato (come fino alla 0.13.6)", action: #selector(toggleBtAggregate(_:)), keyEquivalent: "")
        ba.target = self; ba.state = d.bool(forKey: "btAggregate") ? .on : .off
        ba.toolTip = "Di solito spento: con il Bluetooth EQPec legge il ponte e scrive alla cuffia separatamente (meno ritardo). Accendilo solo se il Bluetooth ha problemi."
        mTec.addItem(ba)
        mTec.addItem(.separator())
        let bmode = d.string(forKey: "bridge") ?? "eqpec"
        let b1 = NSMenuItem(title: "Ponte: EQPec 2ch", action: #selector(bridgeEQPec), keyEquivalent: "")
        b1.target = self; b1.state = bmode == "blackhole" ? .off : .on; mTec.addItem(b1)
        let b2 = NSMenuItem(title: "Ponte: BlackHole 2ch", action: #selector(bridgeBlackHole), keyEquivalent: "")
        b2.target = self; b2.state = bmode == "blackhole" ? .on : .off; mTec.addItem(b2)
        bridgeItems = [b1, b2]
        mTec.addItem(withTitle: "Installa driver EQPec…", action: #selector(installDriver), keyEquivalent: "").target = self
        mTec.addItem(withTitle: "Disinstalla driver EQPec…", action: #selector(uninstallDriver), keyEquivalent: "").target = self
        audioItem.submenu = au
        let viewItem = NSMenuItem(); main.addItem(viewItem)
        let vm = NSMenu(title: "Vista")
        specItems = [NSMenuItem(title: "Spettro a 1/3 d'ottava (calmo)", action: #selector(spec3), keyEquivalent: ""),
                     NSMenuItem(title: "Spettro a 1/12 d'ottava (dettagliato)", action: #selector(spec12), keyEquivalent: "")]
        for it in specItems { it.target = self; vm.addItem(it) }
        refreshSpecItems()
        vm.addItem(.separator())
        let na = NSMenuItem(title: "Nomi antichi (matematici e filosofi)", action: #selector(toggleAntichi(_:)), keyEquivalent: "")
        na.target = self; na.state = Antichi.on ? .on : .off; vm.addItem(na)
        viewItem.submenu = vm
        let labItem = NSMenuItem(); main.addItem(labItem)   // 0.43.0 le cose nuove stanno qui, non in Audio
        let lab = NSMenu(title: "Laboratorio")
        lab.addItem(withTitle: "Universo: ascolta i buchi neri…", action: #selector(skyOpen), keyEquivalent: "").target = self
        lab.addItem(.separator())
        let rec = NSMenuItem(title: "Registra campione (gli ultimi 20 secondi)", action: #selector(recordSample), keyEquivalent: "r")
        rec.keyEquivalentModifierMask = [.command, .option]; rec.target = self; lab.addItem(rec)   // 0.48.0
        lab.addItem(withTitle: "Tales contro Parmenide, dal vivo…", action: #selector(confrontoOpen), keyEquivalent: "").target = self   // 0.48.2
        labItem.submenu = lab
        let helpItem = NSMenuItem(); main.addItem(helpItem)
        let hm = NSMenu(title: "Guida")
        let gi = NSMenuItem(title: "Guida di EQPec", action: #selector(showGuida), keyEquivalent: "?")
        gi.target = self; hm.addItem(gi)
        helpItem.submenu = hm
        NSApp.helpMenu = hm
        NSApp.mainMenu = main
    }

    @objc func showDAC() { DACPanel.shared.show(beside: window) }

    var specItems: [NSMenuItem] = []
    @objc func spec3() { setSpec(3) }
    @objc func spec12() { setSpec(12) }
    func setSpec(_ f: Int) { specFraction = f; d.set(f, forKey: "specFraction"); spec = []; graph.specLabel = f == 3 ? "1/3 ott" : "1/12 ott"; refreshSpecItems() }
    func refreshSpecItems() { if specItems.count == 2 { specItems[0].state = specFraction == 3 ? .on : .off; specItems[1].state = specFraction == 12 ? .on : .off } }

    var bridgeItems: [NSMenuItem] = []
    @objc func bridgeEQPec() { setBridge("eqpec") }
    @objc func bridgeBlackHole() { setBridge("blackhole") }
    /// Sceglie il driver ponte (per confrontare EQPec 2ch e BlackHole 2ch) e riparte subito.
    func setBridge(_ m: String) {
        d.set(m, forKey: "bridge")
        bridgeItems.first?.state = m == "blackhole" ? .off : .on
        bridgeItems.last?.state = m == "blackhole" ? .on : .off
        startAudio()
        Log.write("ponte scelto: \(audio.bridgeName)")
        flash("Ponte: \(audio.bridgeName)")
    }
    /// 0.48.0 salva sulla Scrivania gli ultimi 20 s: entrata (il brano dal Mac, come Parmenide) e uscita (Tales verso il DAC), piu' un foglio con le regolazioni
    @objc func recordSample() {
        guard audio.running else { flash("Campione: fai partire la musica con Tales acceso"); return }
        let f = DateFormatter(); f.dateFormat = "dd-MM HH.mm.ss"
        let stamp: String = f.string(from: Date())
        let desk = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first ?? FileManager.default.homeDirectoryForCurrentUser
        let dir = desk.appendingPathComponent("Campioni Tales", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let base: String = "Tales " + stamp
        let inU = dir.appendingPathComponent(base + " entrata.wav"), outU = dir.appendingPathComponent(base + " uscita.wav")
        let got = audio.saveSample(seconds: 20, inURL: inU, outURL: outU)
        guard got > 0 else { flash("Campione non riuscito: ascolta almeno qualche secondo e riprova"); return }
        let sec: Double = Double(got) / max(8000, audio.sampleRate)
        let t: [String] = ["Campione di Tales \(appVersion), \(stamp)",
                           "Brano: \(nowPlaying)",
                           String(format: "Durata: %.1f s, %.0f Hz", sec, audio.sampleRate),
                           "Entrata: il brano come lo manda il Mac (come Parmenide). Uscita: Tales verso \(audio.output?.name ?? "il DAC").",
                           "Stato: " + (powered ? (bypass ? "Parmenide acceso (uscita = entrata)" : "Tales acceso") : "spento"),
                           "Livello \(cur.level) dB, volume \(Int((vol.shown * 100).rounded()))%",
                           dspSummary.stringValue,
                           "Demiurgo: \(demiurgo ? "acceso" : "spento") · Supervisore: \(sup.on ? "acceso" : "spento") · Dioniso: \(dio?.name ?? "spento")",
                           "Filtri del Consigliere: " + (cur.advisor.isEmpty ? "nessuno" : cur.advisor.filter { $0.enabled }.map { $0.summary }.joined(separator: " · ")),
                           "Cuffia: \(cur.profile.name), bassi \(profTone[0]) dB, medi \(profTone[3]) dB, presenza \(profTone[1]) dB, alti \(profTone[2]) dB",
                           "I miei filtri: " + (cur.filters.isEmpty ? "nessuno" : cur.filters.filter { $0.enabled }.map { $0.summary }.joined(separator: " · "))]
        try? t.joined(separator: "\n").write(to: dir.appendingPathComponent(base + " regolazioni.txt"), atomically: true, encoding: .utf8)
        Log.write("campione salvato: \(dir.path)/\(base) (\(String(format: "%.1f", sec)) s)")
        NSWorkspace.shared.activateFileViewerSelecting([inU, outU])
        flash(String(format: "Campione salvato sulla Scrivania, cartella «Campioni Tales» (%.0f s)", sec))
    }
    /// 0.48.2 la cuffia scelta a mano si ricorda per l'uscita: setup dell'uscita, A/B e preset non la cambiano piu'
    func rememberHeadphone() {
        guard let uid = audio.output?.uid, let data = try? JSONEncoder().encode(cur.profile) else { return }
        d.set(data, forKey: "hpFor_" + uid)
    }
    func keepHeadphone(_ why: String) -> String {
        guard let uid = audio.output?.uid, let data = d.data(forKey: "hpFor_" + uid),
              let p = try? JSONDecoder().decode(Profile.self, from: data), p != cur.profile else { return "" }
        let was: String = cur.profile.name
        cur.profile = p
        Log.write("cuffia: tengo «\(p.name)» scelta da te (\(why) aveva «\(was)»)")
        return " · cuffia: tengo la tua «\(p.name)»"
    }
    /// 0.48.2 quanto il profilo cuffia alza gia' presenza, sibilanti e alti rispetto a 1 kHz. Conta solo per i tuoi profili:
    /// un AutoEQ puro corregge la cuffia (e' giusto non contarlo), un profilo tuo contiene anche un gusto ("ricca", gara).
    func profileTaste() -> (p: Double, s: Double, a: Double) {
        let prof = cur.profile
        guard !prof.filters.isEmpty, !hpMute, !hpMeasured(prof) else { return (0, 0, 0) }
        var fl = prof.filters.filter { $0.enabled }
        fl += profExtra
        func at(_ f: Double) -> Double { fl.reduce(0.0) { $0 + $1.dbAt(f) } }
        let ref = at(1000)
        return ((at(2500) + at(3500)) / 2 - ref, (at(6000) + at(8000)) / 2 - ref, (at(11000) + at(14000)) / 2 - ref)
    }
    /// 0.49.3 il profilo viene da una misura (catalogo AutoEQ o file importato): corregge la cuffia, non e' un gusto
    func hpMeasured(_ p: Profile) -> Bool {
        if catalog.entries.contains(where: { $0.n == p.name }) { return true }
        if p.name.lowercased().contains("ier-m500") { return true }   // importato da RTINGS prima della 0.49.3
        return (d.stringArray(forKey: "hpMeasured") ?? []).contains(Self.hpSign(p))
    }
    /// dai filtri, non dal nome: vale anche se poi lo salvi con un altro nome
    static func hpSign(_ p: Profile) -> String {
        var out: [String] = []
        for f in p.filters { out.append(f.type + String(format: " %.0f %.1f %.2f", f.freq, f.gain, f.q)) }
        return out.joined(separator: "|")
    }
    /// 0.48.3 bassi, presenza e alti della cuffia (dB, -6..+6), per profilo: si aggiungono al profilo senza cambiarlo
    var profTone: [Double] {
        if let v = (d.dictionary(forKey: "profTone") as? [String: [Double]])?[cur.profile.name], v.count == 3 || v.count == 4 {   // 0.49.2 il quarto sono i medi
            let c: [Double] = v.map { max(-6, min(6, $0)) }
            return c.count == 3 ? c + [0] : c
        }
        let old = (d.dictionary(forKey: "profTreble") as? [String: Double])?[cur.profile.name] ?? 0   // da 0.48.1
        return [0, 0, max(-6, min(6, old)), 0]
    }
    var profTreble: Double { profTone[2] }
    var profExtra: [Filter] {
        let t = profTone
        var f: [Filter] = []
        if t[0] != 0 { f.append(Filter(type: "lowshelf", freq: 120, gain: t[0], q: 0.7)) }
        if t[1] != 0 { f.append(Filter(type: "peaking", freq: 2500, gain: t[1], q: 0.8)) }
        if t[2] != 0 { f.append(Filter(type: "highshelf", freq: 4000, gain: t[2], q: 0.7)) }
        if t[3] != 0 { f.append(Filter(type: "peaking", freq: 700, gain: t[3], q: 0.7)) }   // 0.49.2 medi
        return f
    }
    func toneRefresh() {
        let t = profTone, on = !cur.profile.filters.isEmpty
        for k in 0..<4 {
            toneSliders[k].doubleValue = t[k]; toneSliders[k].isEnabled = on
            toneValues[k].stringValue = String(format: "%+.1f dB", t[k]).replacingOccurrences(of: "-", with: "−").replacingOccurrences(of: ".", with: ",")
        }
        hpName2.stringValue = on ? "Cuffia: " + cur.profile.name : "Nessun profilo cuffia: scegline uno (Cerca cuffia, a destra)"
    }
    @objc func toneMoved(_ s: NSSlider) {
        let k = max(0, min(3, s.tag)), v = (s.doubleValue * 2).rounded() / 2
        let name: String = cur.profile.name
        guard !cur.profile.filters.isEmpty, v != profTone[k] else { toneRefresh(); return }
        dioChange {   // a volume pari
            var m = d.dictionary(forKey: "profTone") as? [String: [Double]] ?? [:]
            var t = profTone; t[k] = v; m[name] = t; d.set(m, forKey: "profTone")
        }
        applySetup(); refreshCurve(); saveState(); refreshHPLabel(); toneRefresh()
        let what = ["Bassi", "Presenza", "Alti", "Medi"][k]
        diaryEvent(String(format: "%@ della cuffia %@: %+.1f dB", what, name, v), who: "Tu")
        flash(String(format: "%@ della cuffia: %+.1f dB, volume pari", what, v).replacingOccurrences(of: "-", with: "−"))
    }
    @objc func volumeMoved2(_ s: NSSlider) {
        volSlider.doubleValue = s.doubleValue
        volumeMoved(volSlider)
        volLabel2.stringValue = volLabel.stringValue
        volSlider2.doubleValue = s.doubleValue; frontPanel.volSlider.doubleValue = s.doubleValue; frontPanel.volText.stringValue = volLabel.stringValue
    }
    @objc func showGuida() { Guida.show() }

    @objc func about() {
        let a = NSAlert()
        a.messageText = "EQPec \(appVersion)"
        a.informativeText = "Equalizzatore nativo per macOS.\nProfili cuffie: AutoEQ di Jaakko Pasanen (licenza MIT)."
        a.runModal()
    }

    var designSize = NSSize(width: 1100, height: 720)
    /// zoom (Opzione+clic sul pallino verde): la finestra piu' grande che entra nello schermo, stesse proporzioni; secondo clic torna com'era
    func windowWillUseStandardFrame(_ window: NSWindow, defaultFrame: NSRect) -> NSRect {
        let vis = window.screen?.visibleFrame ?? defaultFrame
        let s = min(vis.width / designSize.width, vis.height / designSize.height)
        let c = NSRect(x: 0, y: 0, width: designSize.width * s, height: designSize.height * s)
        let f = window.frameRect(forContentRect: c)
        return NSRect(x: vis.midX - f.width / 2, y: vis.midY - f.height / 2, width: f.width, height: f.height)
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool { sender.orderOut(nil); return false }   // resta nella barra dei menu

    func buildWindow() {
        let W: CGFloat = 1100, H: CGFloat = 720
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: W, height: H), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        window.title = "EQPec"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = Theme.bg
        window.delegate = self
        let v = PageBack(frame: NSRect(x: 0, y: 0, width: W, height: H)); v.version = appVersion
        // 0.13.9: pallino verde funzionante (schermo intero; Opzione+clic = zoom), contenuto scalato in proporzione
        let root = FlippedView(frame: v.frame)   // 0.22.0 due strati: le pagine e il frontale; si vede sempre uno solo dei due
        root.addSubview(v); pageView = v
        window.contentView = ScaleHost(root, size: NSSize(width: W, height: H))
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.contentAspectRatio = NSSize(width: W, height: H)
        window.contentMinSize = NSSize(width: W * 0.75, height: H * 0.75)
        designSize = NSSize(width: W, height: H)
        func put(_ view: NSView, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, in parent: NSView? = nil) {
            view.frame = NSRect(x: x, y: y, width: w, height: h); (parent ?? v).addSubview(view)
        }
        func section(_ s: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat = 300) {
            let t = label("", 10, Theme.dim)
            t.attributedStringValue = NSAttributedString(string: s.uppercased(), attributes: [.kern: 3.0, .font: Theme.font(10, .regular), .foregroundColor: Theme.dim])
            put(t, x, y, w, 14)
        }
        func popup(_ p: NSPopUpButton, _ titles: [String]) {
            p.addItems(withTitles: titles); p.controlSize = .small; p.font = Theme.font(11, .regular)
        }

        // 0.23.0 l'audio del Mac (uscita, frequenza, ritardo, driver): una pagina sola, sotto Avanzate
        func sysRow(_ s: String, _ y: CGFloat) { put(label(s, 13, Theme.text), 4, y, 150, 18, in: sysPanel) }
        sysRow("Uscita", 10)
        outputPopup.font = Theme.font(12, .regular)
        outputPopup.target = self; outputPopup.action = #selector(outputPicked(_:))
        put(outputPopup, 160, 6, 300, 26, in: sysPanel)
        sysRow("Frequenza", 52)
        popup(ratePopup, Self.rateChoices)
        ratePopup.selectItem(at: rateMode)
        ratePopup.target = self; ratePopup.action = #selector(ratePicked(_:))
        put(ratePopup, 160, 49, 300, 24, in: sysPanel)
        sysRow("Ritardo", 94)
        popup(latencyPopup, Self.latencyChoices.map { $0.0 })
        latencyPopup.selectItem(at: min(2, max(0, d.object(forKey: "latency") == nil ? 1 : d.integer(forKey: "latency"))))
        if d.object(forKey: "latency") == nil { d.set(1, forKey: "latency") }
        latencyPopup.target = self; latencyPopup.action = #selector(latencyPicked(_:))
        put(latencyPopup, 160, 91, 140, 24, in: sysPanel)
        put(latencyLabel, 314, 94, 110, 18, in: sysPanel)
        latencyDetail.font = Theme.font(11, .regular); put(latencyDetail, 430, 96, 330, 16, in: sysPanel)
        sysRow("Video fuori tempo", 136)
        syncButton.title = "Sincronia video…"; syncButton.bezelStyle = .rounded; syncButton.controlSize = .small
        syncButton.target = self; syncButton.action = #selector(showSync(_:)); syncButton.toolTip = "Se la voce non va insieme alle labbra: clic per regolare"
        put(syncButton, 156, 132, 150, 26, in: sysPanel)
        sysRow("Driver", 178)
        driverButton.isBordered = false; driverButton.alignment = .left
        driverButton.target = self; driverButton.action = #selector(driverClicked)
        put(driverButton, 158, 175, 230, 24, in: sysPanel)
        clockLabel.font = Theme.font(11, .regular); put(clockLabel, 400, 180, 340, 16, in: sysPanel)
        sysRow("Prova", 220)
        let tb = NSButton(title: "Suona un tono", target: self, action: #selector(testTone)); tb.bezelStyle = .rounded; tb.controlSize = .small
        put(tb, 156, 216, 150, 26, in: sysPanel)
        sysRow("All'accensione", 262)
        loginCheck.target = self; loginCheck.action = #selector(toggleLogin)
        loginCheck.state = LoginItem.enabled ? .on : .off
        loginCheck.font = Theme.font(12, .regular)
        put(loginCheck, 160, 261, 220, 20, in: sysPanel)
        put(sysPanel, 32, 138, 768, 480)
        put(pultecPanel, 32, 138, 768, 480)

        // curva e spettro
        put(graph, 32, 128, 768, 260)   // 0.20.0 piu' alto di 38

        // bande / DSP
        subSeg.target = self; subSeg.action = #selector(subPicked(_:))
        subSeg.controlSize = .small; subSeg.font = Theme.font(11, .regular)
        put(subSeg, 32, 102, 220, 22)
        for (i, (m, tab)) in [(miniDSP, 1), (miniFilt, 2), (miniSys, 3)].enumerated() {
            m.onClick = { [weak self] in self?.showTab(tab) }
            put(m, 392 + CGFloat(i) * 80, 102, 76, 22); m.isHidden = true   // 0.21.0 al loro posto c'e' il secondo menu
        }
        modeSeg.controlSize = .small; modeSeg.font = Theme.font(11, .regular)
        modeSeg.target = self; modeSeg.action = #selector(bandModePicked(_:))
        modeSeg.toolTip = "Cursori: le 31 bande. Punti: cinque punti grandi da trascinare (Bassi, Calore, Medi, Voci, Alti). Si sommano."
        put(modeSeg, 32, 375, 128, 22)
        popup(bandsPopup, SlidersView.layouts.map { $0.0 })
        bandsPopup.target = self; bandsPopup.action = #selector(bandsPicked(_:))
        put(bandsPopup, 166, 374, 90, 24)
        popup(qPopup, Self.qChoices.map { $0.0 })
        qPopup.target = self; qPopup.action = #selector(qPicked(_:))
        put(qPopup, 260, 374, 130, 24)
        drawCheck.target = self; drawCheck.action = #selector(drawToggled); drawCheck.font = Theme.font(11, .regular)
        drawCheck.toolTip = "Trascina sopra i cursori per disegnare la curva: ogni cursore prende l'altezza del mouse"
        put(drawCheck, 396, 376, 76, 20)
        let smooth = textButton("Leviga", Theme.accent, self, #selector(smoothCurve)); put(smooth, 472, 376, 50, 20)
        smooth.toolTip = "Ammorbidisce picchi e valli della curva"
        // 0.16.12 sposta tutta la curva delle bande in un colpo
        let downB = textButton("−1 dB", Theme.accent, self, #selector(bandsDown)); put(downB, 526, 376, 36, 20)
        downB.toolTip = "Abbassa tutte le bande di 1 dB (la forma resta uguale), o solo il gruppo scelto. Per sentire lo stesso volume, alza LIVELLO di 1 dB."
        let upB = textButton("+1 dB", Theme.accent, self, #selector(bandsUp)); put(upB, 562, 376, 36, 20)
        upB.toolTip = "Alza tutte le bande di 1 dB (la forma resta uguale)."
        let undoB = textButton("Annulla", Theme.accent, self, #selector(undoEQ)); put(undoB, 600, 376, 58, 20)
        let redoB = textButton("Ripeti", Theme.accent, self, #selector(redoEQ)); put(redoB, 660, 376, 50, 20)
        let help = label("", 10); help.isHidden = true
        sliders.toolTip = "Clic sul numero di una banda: il suo Q · ⌥ trascina: il contrario di Singolo/Morbido, a passi fini · ⌘-clic: aggiungi o togli dal gruppo"
        let reset = textButton("Reset", Theme.accent, self, #selector(resetBands))
        put(reset, 740, 376, 60, 20)
        // modo Punti: Rimetti piatto + Altro
        let flatB = textButton("Rimetti piatto", Theme.accent, self, #selector(pointsFlat)); put(flatB, 170, 376, 100, 20)
        flatB.toolTip = "Tutti i punti a 0 dB, con la loro frequenza e larghezza di partenza"
        pointsMore.addItem(withTitle: "Altro")
        for (t, sel) in [("Aggiungi un punto", #selector(pointsAdd)), ("Togli il punto scelto", #selector(pointsRemove)),
                         ("Salva come profilo cuffia…", #selector(saveMyHeadphone)), ("Importa misura della cuffia…", #selector(importMyHeadphone)),
                         ("Mostra la curva della mia misura", #selector(toggleMeasureRef(_:)))] as [(String, Selector)] {
            let it = NSMenuItem(title: t, action: sel, keyEquivalent: ""); it.target = self; pointsMore.menu?.addItem(it)
        }
        pointsMore.controlSize = .small; pointsMore.font = Theme.font(11, .regular)
        put(pointsMore, 276, 374, 110, 24)
        put(bandsNote, 396, 380, 200, 14)
        // 0.14.7: la nota stava sopra a Disegna e Leviga e si prendeva i clic: i due controlli tornano davanti
        for c in [drawCheck, smooth, downB, upB] as [NSView] { c.superview?.addSubview(c, positioned: .above, relativeTo: bandsNote) }
        pointsView.onBegin = { [weak self] in self?.pushUndo() }
        pointsView.onChange = { [weak self] pts, end in
            guard let self = self else { return }
            self.cur.points = pts
            self.applyParam(); self.refreshCurve()
            if end { self.saveState() }
        }
        put(pointsView, 32, 404, 768, 214)
        // 0.18.0 riga sopra i cursori: Singolo/Morbido e i gruppi
        smoothSeg.controlSize = .small; smoothSeg.font = Theme.font(11, .regular)
        smoothSeg.target = self; smoothSeg.action = #selector(smoothPicked(_:))
        sliders.smooth = d.bool(forKey: "bandsSmooth"); smoothSeg.selectedSegment = sliders.smooth ? 1 : 0
        smoothSeg.toolTip = "Singolo: si muove solo il cursore che prendi. Morbido: i vicini lo seguono un po'. Con ⌥ fai il contrario."
        put(smoothSeg, 32, 402, 128, 20)
        let gl = label("Gruppo:", 11, Theme.dim); put(gl, 172, 404, 56, 16)
        for (k, g) in Self.bandGroups.enumerated() {
            let b = textButton(g.0, Theme.accent, self, #selector(groupPicked(_:))); b.tag = k
            b.toolTip = "Sceglie le bande \(SlidersView.freqLabel(g.1.lowerBound))–\(SlidersView.freqLabel(g.1.upperBound)) Hz: poi trascinane una, o usa −1 / +1 dB e il Q. Puoi anche trascinare sul grafico per scegliere, o ⌘-clic sui cursori."
            put(b, 226 + CGFloat(k) * 70, 404, 66, 16); groupButtons.append(b)
        }
        let noneB = textButton("Nessuno", Theme.accent, self, #selector(groupPicked(_:))); noneB.tag = -1
        put(noneB, 226 + 4 * 70, 404, 66, 16); groupButtons.append(noneB)
        let gh = label("grafico: trascina la curva · due dita = Q", 10, Theme.dim); gh.toolTip = "Con il puntatore sul grafico, scorri con due dita sul trackpad (o con la rotella del mouse) per cambiare il Q della banda. Oppure clicca il numero sotto un cursore e scegli il Q. Con le Bande Bark il Q è automatico."; put(gh, 580, 405, 220, 14)
        sliders.onSelect = { [weak self] s in self?.setBandSelection(s) }
        graph.onSelectRange = { [weak self] lo, hi in self?.graphRangePicked(lo, hi) }
        graph.onBandDrag = { [weak self] i, dlt, ph in self?.graphBandDrag(i, dlt, ph) }
        graph.onBandQ = { [weak self] i, dir in self?.graphBandQ(i, dir) }
        sliderOnly = [bandsPopup, qPopup, drawCheck, smooth, downB, upB, sliders, smoothSeg, gl, gh] + groupButtons
        pointsOnly = [pointsView, flatB, pointsMore]
        sliders.onChange = { [weak self] i, g in
            guard let self = self else { return }
            self.cur.gains[i] = g
            eqc_set_graphic(self.audio.dsp, self.cur.gains)
            self.refreshCurve()
        }
        sliders.onEnd = { [weak self] in self?.saveState() }
        put(sliders, 32, 426, 768, 192)
        sliders.onLabelClick = { [weak self] i, p in guard let self = self else { return }; self.bandQMenu(i, self.sliders, p) }
        bandViews = [bandsPopup, qPopup, reset, sliders, drawCheck, smooth, downB, upB, undoB, redoB, modeSeg, bandsNote, smoothSeg, gl, gh] + groupButtons + pointsOnly
        var moved = Set<ObjectIdentifier>()   // 0.20.0 il grafico e' piu' alto: tutto quello che sta sotto scende
        for v in bandViews where v.frame.origin.y >= 370 && moved.insert(ObjectIdentifier(v)).inserted { v.frame.origin.y += 24 }
        sliders.onBegin = { [weak self] in self?.pushUndo() }
        // scheda DSP: al posto di curva e cursori
        dspPanel.onChange = { [weak self] st, end in self?.dspChanged(st, end) }
        spkPanel.onChange = { [weak self] st, end in self?.dspChanged(st, end) }
        dspPanel.onLoadIR = { [weak self] in self?.chooseIR() }
        dspPanel.onAllOff = { [weak self] in self?.dspAllOff() }
        dspPanel.build()
        spacePanel.only = ["Casse e cuffie", "Spazio"]
        spacePanel.onChange = { [weak self] st, end in self?.dspChanged(st, end) }
        spacePanel.build()
        do {   // Scena (stereo piu' largo e profondo): era solo nella finestra DAC e Timbro
            let y = (spacePanel.subviews.map { $0.frame.maxY }.max() ?? 300) + 18
            let t = label("Scena", 12, Theme.ink); t.frame = NSRect(x: 0, y: y, width: 60, height: 18); spacePanel.addSubview(t)
            sceneSlider.minValue = 0; sceneSlider.maxValue = 4; sceneSlider.controlSize = .small
            sceneSlider.target = self; sceneSlider.action = #selector(sceneSlid(_:))
            sceneSlider.frame = NSRect(x: 138, y: y - 1, width: 180, height: 20); spacePanel.addSubview(sceneSlider)
            sceneValue.frame = NSRect(x: 324, y: y, width: 40, height: 16); spacePanel.addSubview(sceneValue)
            let h = label("stereo più largo e profondo · 0 = spenta, 1 = appena, 4 = molto", 10, Theme.dim); h.frame = NSRect(x: 76, y: y + 20, width: 330, height: 14); spacePanel.addSubview(h)
            // 0.48.3 la cuffia a orecchio: bassi, presenza e alti sopra al profilo, volume, e il Laboratorio
            var yy = y + 52
            let head = label("", 10, Theme.dim)
            head.attributedStringValue = NSAttributedString(string: "LA TUA CUFFIA, A ORECCHIO", attributes: [.kern: 3.0, .font: Theme.font(10, .regular), .foregroundColor: Theme.dim])
            head.frame = NSRect(x: 0, y: yy, width: 380, height: 14); spacePanel.addSubview(head)
            hpName2.frame = NSRect(x: 0, y: yy + 16, width: 380, height: 18); hpName2.lineBreakMode = .byTruncatingTail; spacePanel.addSubview(hpName2)   // 0.48.7 sotto il titolo: a destra c'e' la misura
            yy += 40
            let tips = ["Bassi sotto i 120 Hz", "Presenza intorno a 2,5 kHz (voci, attacco degli strumenti)", "Alti sopra i 4 kHz", "Medi intorno a 700 Hz (corpo delle voci e degli strumenti)"]
            for k in [0, 3, 1, 2] {   // bassi, medi, presenza, alti
                let t = label(["Bassi", "Presenza", "Alti", "Medi"][k], 12, Theme.ink); t.frame = NSRect(x: 0, y: yy, width: 80, height: 18); spacePanel.addSubview(t)
                let s = toneSliders[k]; s.tag = k; s.controlSize = .small; s.isContinuous = false; s.numberOfTickMarks = 25; s.allowsTickMarkValuesOnly = true
                s.target = self; s.action = #selector(toneMoved(_:)); s.toolTip = tips[k] + ": da −6 a +6 dB sopra al profilo cuffia, a volume pari. Si ricorda per ogni profilo."
                s.frame = NSRect(x: 84, y: yy - 2, width: 220, height: 22); spacePanel.addSubview(s)
                toneValues[k].frame = NSRect(x: 310, y: yy, width: 70, height: 16); spacePanel.addSubview(toneValues[k])
                yy += 26
            }
            toneRefresh()
        }
        put(spacePanel, 32, 138, 768, 480)
        do {   // 0.48.9 pagina tutta sua: Tales contro Parmenide dal vivo, con i tasti della correzione
            let pg = Confronto.shared.page; pg.frame = NSRect(x: 0, y: 0, width: 768, height: 480); vivoPanel.addSubview(pg)
            // 0.48.9 due Applica: solo il brano in ascolto, oppure tutti i brani da qui in poi
            let tips = ["Mette la proposta solo sul brano in ascolto (dopo Inizia), a volume pari. Al brano dopo si toglie.",
                            "Mette la proposta su questo brano e poi corregge da sola ogni brano nuovo (playlist), finché non premi Stop o Annulla. Volume pari.",
                            "Salta: questo suggerimento no. Il brano resta senza correzione e non se la riprende; con «A tutti i brani» si va avanti col prossimo. Dove salti spesso, la correzione impara a fare meno.",
                            "Un passo indietro a ogni pressione (correzione di un brano, Salta, Stop, Applica), fino a com'era prima del primo Applica.",
                            "Stop: niente più analisi. Una correzione già messa resta su questo brano e al prossimo si toglie.",
                            "Inizia: ascolto ogni brano 30 secondi e ti propongo cosa migliorare. Non cambio niente finché non premi Applica al brano o A tutti i brani.",
                            "Fatto: quello che chiedeva il Laboratorio l'hai già regolato tu. Le tue regolazioni restano e su questo brano non chiede altro. Annulla toglie il segno."]
            var bx: CGFloat = 392
            for (i, (t, tag, wd)) in [("Applica al brano", 0, CGFloat(134)), ("A tutti i brani", 3, CGFloat(114)), ("Salta", 4, CGFloat(58)), ("Annulla", 2, CGFloat(80)), ("Stop", 1, CGFloat(60)), ("Inizia", 5, CGFloat(70)), ("Fatto", 6, CGFloat(60))].enumerated() {
                if tag == 1 { bx = 180 }   // a sinistra: Finestra, Inizia, Stop, Annulla
                if tag == 2 { bx = 244 }
                if tag == 6 { bx = 392 + 136 + 116 + 60 }   // 0.49.2 a destra, dopo Salta
                if tag == 5 { bx = 106 }
                let b = NSButton(title: t, target: Confronto.shared, action: #selector(Confronto.labButtonMini(_:)))
                b.tag = tag; b.bezelStyle = .rounded; b.toolTip = tips[i]; b.font = Theme.font(12, .regular)   // 0.48.9 «Applica al brano» intero
                b.frame = NSRect(x: bx, y: 446, width: wd, height: 28); vivoPanel.addSubview(b); bx += wd + 2
            }
            let full = NSButton(title: "Finestra…", target: self, action: #selector(confrontoOpen)); full.bezelStyle = .rounded
            full.toolTip = "La stessa misura in una finestra a parte, che puoi tenere aperta mentre giri le altre pagine."
            full.frame = NSRect(x: 0, y: 446, width: 100, height: 28); vivoPanel.addSubview(full)
            handButton.target = self; handButton.action = #selector(handPressed); handButton.bezelStyle = .rounded; handButton.font = Theme.font(12, .regular)
            handButton.toolTip = "Questi li hai mossi tu a mano, quindi restano fermi per ogni brano e ogni cuffia. Premi e tornano al Demiurgo; premi ancora e tornano i tuoi valori."
            handButton.frame = NSRect(x: 0, y: 414, width: 384, height: 28); handButton.isHidden = true; vivoPanel.addSubview(handButton)
        }
        do {   // 0.49.6 OK automatico ai suggerimenti
            let l = label("OK automatico", 12, Theme.ink); l.frame = NSRect(x: 0, y: 386, width: 96, height: 18); vivoPanel.addSubview(l)
            let s = autoOkSeg; s.target = Confronto.shared; s.action = #selector(Confronto.labAutoSeg(_:)); s.font = Theme.font(12, .regular); s.selectedSegment = 0
            for (i, w) in [CGFloat(72), 106, 98].enumerated() { s.setWidth(w, forSegment: i) }
            s.toolTip = "Dice OK da solo ai suggerimenti: ascolta 30 secondi e li applica, a volume pari, senza Inizia né Applica. Questo brano: solo quello che suona. Tutti i brani: anche ogni brano nuovo, finché non rimetti Spento o chiudi Tales. Annulla torna indietro, Salta dice no."
            s.frame = NSRect(x: 98, y: 382, width: 286, height: 26); vivoPanel.addSubview(s)
        }
        put(vivoPanel, 32, 138, 768, 480)
        Tersite.shared.build(self); put(Tersite.shared.page, 32, 138, 768, 480)   // 0.50.0
        colorPanel.build(); put(colorPanel, 32, 138, 768, 480)
        colorPanel.onOpen = { [weak self] t in guard let self = self else { return }; DACPanel.shared.open(tab: t, beside: self.window) }
        dspScroll.documentView = dspPanel
        dspScroll.hasVerticalScroller = true
        dspScroll.drawsBackground = false
        dspScroll.autohidesScrollers = true
        put(dspScroll, 32, 138, 768, 480)
        spkPanel.build()
        put(spkPanel, 32, 138, 768, 480)
        filtersPanel.onChange = { [weak self] f, end in self?.filtersChanged(f, end) }
        filtersPanel.onAccept = { [weak self] in self?.advisorAccept() }
        filtersPanel.onClearAdvisor = { [weak self] in self?.advisorClear() }
        filtersPanel.onAuto = { [weak self] on in self?.advisorSetAuto(on) }
        supSetup(); supRefreshButton()   // 0.17.0
        diarySetup()   // 0.18.3
        filtersPanel.onVoice = { [weak self] on in self?.advisorSetVoice(on) }
        filtersPanel.onScene = { [weak self] k in self?.advisorScene(k) }
        filtersPanel.onPreset = { [weak self] k in self?.advisorPreset(k) }
        filtersPanel.onCopyToMine = { [weak self] in self?.advisorCopyToMine() }
        filtersPanel.onSavePreset = { [weak self] in self?.savePreset() }
        filtersPanel.onDSP = { [weak self] on in self?.advisorSetDSP(on) }
        filtersPanel.onRestoreDSP = { [weak self] in self?.advisorRestoreDSP() }
        filtersPanel.onAllow = { [weak self] n, on in self?.advisorAllow(n, on) }
        filtersPanel.onAll = { [weak self] on in self?.advisorSetAll(on) }
        showAdvisorDSP()
        filtersPanel.build()
        put(filtersPanel, 32, 138, 768, 480)
        // 0.11.0: c'e' la scheda Filtri prima di Impianto (la scheda salvata prima: 2 era Impianto)
        let savedTab = d.object(forKey: "tab5") as? Int ?? 7   // 0.21.0 la prima volta si apre su Ascolto
        comparePanel.build()
        comparePanel.onDiag = { [weak self] on in
            guard let self = self else { return }
            self.diagOn = on; self.lastHardDiag = UInt(eqc_hard_clips(self.audio.dsp))
            if !on { self.comparePanel.diagText.stringValue = "" }
            Log.write("diagnosi distorsione: \(on ? "accesa" : "spenta")")
        }
        put(comparePanel, 32, 138, 768, 480)
        // 0.13.8 Solo bande: le finestre restano salvate, l'interruttore parte sempre spento
        if let a = d.array(forKey: "soloWins") as? [[Double]], a.count == SoloWin.n, a.allSatisfy({ $0.count == 3 }) {
            soloPanel.wins = a.map { SoloWin(lo: $0[0], hi: $0[1], use: $0[2] > 0.5) }
        }
        soloPanel.build()
        soloPanel.onChange = { [weak self] in
            guard let self = self else { return }
            self.applySolo()
            self.d.set(self.soloPanel.wins.map { [$0.lo, $0.hi, $0.use ? 1 : 0] }, forKey: "soloWins")
        }
        put(soloPanel, 32, 138, 768, 480)
        // 0.15.0 Analisi
        analysisPanel.build(auto: anaAuto)
        analysisPanel.onBypass = { [weak self] in
            guard let self = self else { return }
            // 0.16.0 lo stesso volume vale solo per questo tasto: il pulsante Bypass principale resta quello vero
            if !self.bypass { eqc_set_bypass_matched(self.audio.dsp, 1) }
            self.toggleBypass()
            if !self.bypass { eqc_set_bypass_matched(self.audio.dsp, DACPanel.shared.bypassMatchedSetting ? 1 : 0) }
            self.analysisPanel.bypassButton.title = self.bypass ? "Torna a EQPec" : "Ascolta l'originale, stesso volume"
        }
        analysisPanel.onABX = { [weak self] act in self?.abx(act) }
        analysisPanel.onBitTest = { [weak self] in self?.runBitTest() }   // 0.16.7
        analysisPanel.onWhat = { [weak self] in self?.anaTicks = 19; self?.tickAnalysis() }   // 0.16.3 subito la nuova misura
        analysisPanel.onAuto = { [weak self] on in
            guard let self = self else { return }
            self.anaAuto = on; self.d.set(on, forKey: "anaAuto"); self.anaLimSec = 0
            self.flash(on ? "Livello adattato da solo: se il limitatore schiaccia o l'uscita taglia, EQPec abbassa il Livello" : "Livello: lo decidi tu")
        }
        put(analysisPanel, 32, 138, 768, 480)
        showTab(max(0, min(12, savedTab)))

        // livello
        section("Livello", 848, 110)   // 0.49.6 la barra delle schede copriva la L
        dial.onChange = { [weak self] val in
            guard let self = self else { return }
            self.cur.level = val
            self.levelHand = true
            self.d.set(val, forKey: "userLevel")   // 0.20.1 «Volume giusto da solo» non risale oltre quello che hai scelto tu
            eqc_set_level(self.audio.dsp, val)
            self.saveState()
        }
        put(dial, 846, 120, 200, 156)
        dial.toolTip = "Puntino blu: il Livello che scegli tu. Clicca il numero per scriverlo. Puntino ambra: compare solo quando EQPec toglie volume da solo (cuffia, tetto, anti-distorsione, limitatore). Frecce blu: il Livello si sta muovendo da solo."
        put(textButton("Adatta", Theme.accent, self, #selector(autoLevel)), 916, 274, 60, 18)
        levelTotal.toolTip = "Guadagno davvero applicato: manopola Livello + preamp della cuffia (e di Suona come) + abbassamento del Tetto volume"
        put(levelTotal, 830, 291, 240, 14)

        // DSP accesi
        put(dspSummary, 830, 306, 240, 16)
        supButton.alignment = .left; supButton.toolTip = "Il Supervisore: riconosce il genere e guida DSP, Filtri, DAC, Timbro, Armoniche, Palette, Nastro (clic per aprire)"
        put(supButton, 830, 324, 160, 16)   // 0.17.0 a sinistra; «Spegni tutte» del DSP a destra, non si coprono più
        dspOffButton.isBordered = false; dspOffButton.alignment = .right
        dspOffButton.target = self; dspOffButton.action = #selector(dspAllOff)
        put(dspOffButton, 992, 324, 80, 16)

        // misure e limitatore
        // 0.13.3 ogni nome sopra le sue barre (IN: barre a 840-860, OUT: 880-900)
        for (t, x, w) in [("ingresso", 822.0, 56.0), ("uscita", 866.0, 48.0)] as [(String, CGFloat, CGFloat)] {
            let l = label(t, 10, Theme.dim); l.alignment = .center
            put(l, x, 344, w, 14)
        }
        put(meters, 840, 362, 64, 120)
        meters.toolTip = "Picchi in dB: 0 è il massimo possibile. IN: il brano come arriva, prima di EQPec (il volume del Mac e la manopola Livello non lo cambiano: molti brani arrivano a 0 dB, è normale). OUT: dopo EQPec; rosso = l'uscita tocca 0 dB."

        diffLabel.maximumNumberOfLines = 3
        diffLabel.toolTip = "IN e OUT: i picchi di ingresso e uscita. Volume: quanto EQPec suona più forte (+) o più piano (−) dell'originale, come lo sente l'orecchio"
        put(diffLabel, 830, 480, 80, 40)
        popup(limPopup, Self.limChoices)
        for (i, it) in limPopup.itemArray.enumerated() { it.toolTip = Self.limInfo[i] }
        limPopup.target = self; limPopup.action = #selector(limiterPicked(_:))
        put(limPopup, 908, 360, 164, 24)
        put(label("Soglia", 11), 912, 390, 44, 16)
        thrSlider.target = self; thrSlider.action = #selector(thresholdMoved(_:))
        thrSlider.controlSize = .small; thrSlider.isContinuous = true
        put(thrSlider, 954, 388, 76, 20)
        put(thrLabel, 1030, 390, 42, 16)
        limiterBox.radius = 6; limiterBox.fill = Theme.panel
        put(limiterBox, 912, 414, 158, 22)
        put(limiterLabel, 920, 417, 146, 16)
        put(clipLabel, 912, 442, 158, 16)
        put(peakLabel, 912, 458, 158, 16)
        put(label("Volume", 11), 912, 478, 60, 16)
        put(volLabel, 1020, 478, 50, 16)
        volSlider.target = self; volSlider.action = #selector(volumeMoved(_:))
        volSlider.controlSize = .small
        volSlider.isContinuous = true
        put(volSlider, 910, 494, 160, 20)

        // preset
        section("Preset", 830, 520)
        presetPopup.font = Theme.font(12, .regular)
        put(presetPopup, 826, 529, 248, 26)
        for (i, (t, sel)) in [("Salva", #selector(savePreset)), ("Importa", #selector(importPreset)), ("Esporta", #selector(exportPreset))].enumerated() {
            let b = NSButton(title: t, target: self, action: sel); b.bezelStyle = .rounded
            put(b, 826 + CGFloat(i) * 82, 554, 84, 28)
        }
        search.placeholderString = "Cerca cuffia e premi Invio"
        search.sendsWholeSearchString = true
        search.target = self; search.action = #selector(searchHeadphone(_:))
        put(search, 830, 583, 240, 22)
        for (i, (t, sel)) in [("Salva cuffia…", #selector(saveMyHeadphone)), ("Importa .txt…", #selector(importMyHeadphone))].enumerated() {
            let b = NSButton(title: t, target: self, action: sel); b.bezelStyle = .rounded; b.controlSize = .small
            b.font = Theme.font(11, .regular)
            put(b, 826 + CGFloat(i) * 124, 606, 122, 24)
        }
        hpLabel.lineBreakMode = .byTruncatingTail
        put(hpLabel, 832, 629, 240, 14)   // 0.48.3 di nuovo intera: bassi, presenza e alti della cuffia sono in Odisseo → Cuffia

        buildColore(in: root, W, H)
        buildDacPage(in: root, W, H)
        buildFront(in: root, W, H)
        refreshPower()
    }
}

/// Spettro: FFT di 8192 campioni (finestra Blackman-Harris), livelli in dB su bande logaritmiche o a frazione d'ottava.
final class Spectrum {
    static let n = 8192
    /// bande a frazione d'ottava da 20 Hz a Axis.fMax
    static func bandCount(_ fraction: Int) -> Int { max(10, Int((log2(Axis.fMax / 20) * Double(max(1, fraction))).rounded())) }
    private let setup = vDSP_create_fftsetup(13, FFTRadix(kFFTRadix2))!
    private var window = [Float](repeating: 0, count: Spectrum.n)
    private var calib = 0.0      // dB: la finestra Blackman-Harris tarata come la Hann di prima (sinusoide A -> 20*log10(A))
    private var enbw = 2.0       // larghezza di banda equivalente della finestra (bin)
    init() {
        // Blackman-Harris a 4 termini: lobi laterali a -92 dB, niente "sbavature" dei bassi forti sulle frequenze vicine
        let N = Double(Spectrum.n), a = [0.35875, 0.48829, 0.14128, 0.01168]
        var s1 = 0.0, s2 = 0.0
        for i in 0..<Spectrum.n {
            let x = 2 * Double.pi * Double(i) / N
            let w = a[0] - a[1] * cos(x) + a[2] * cos(2 * x) - a[3] * cos(3 * x)
            window[i] = Float(w); s1 += w; s2 += w * w
        }
        calib = 20 * log10(s1 / (N / 2))   // la Hann normalizzata di prima sommava circa N/2
        enbw = N * s2 / (s1 * s1)
    }
    deinit { vDSP_destroy_fftsetup(setup) }

    private func power(_ x: [Float]) -> [Float]? {
        let n = Spectrum.n
        guard x.count == n else { return nil }
        var w = [Float](repeating: 0, count: n)
        vDSP_vmul(x, 1, window, 1, &w, 1, vDSP_Length(n))
        var re = [Float](repeating: 0, count: n / 2), im = [Float](repeating: 0, count: n / 2)
        var mags = [Float](repeating: 0, count: n / 2)
        re.withUnsafeMutableBufferPointer { rp in
            im.withUnsafeMutableBufferPointer { ip in
                var sc = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                w.withUnsafeBufferPointer { wp in
                    wp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: n / 2) { vDSP_ctoz($0, 2, &sc, 1, vDSP_Length(n / 2)) }
                }
                vDSP_fft_zrip(setup, &sc, 1, 13, FFTDirection(FFT_FORWARD))
                vDSP_zvmags(&sc, 1, &mags, 1, vDSP_Length(n / 2))
            }
        }
        return mags
    }
    private var ref: Double { 20 * log10(Double(Spectrum.n) / 2) + calib }

    /// livelli (dB) su bande logaritmiche 20 Hz-20 kHz: il bin piu' forte di ogni banda (per Auto-tono e Consigliere)
    func bands(_ x: [Float], rate: Double, count: Int) -> [Double] {
        let n = Spectrum.n
        guard rate > 0, let mags = power(x) else { return [] }
        var out = [Double](repeating: -120, count: count)
        for b in 0..<count {
            let f0 = 20 * pow(1000, Double(b) / Double(count)), f1 = 20 * pow(1000, Double(b + 1) / Double(count))
            var k0 = Int(f0 * Double(n) / rate), k1 = Int(f1 * Double(n) / rate)
            k0 = max(1, min(n / 2 - 1, k0)); k1 = max(k0, min(n / 2 - 1, k1))
            var m: Float = 0
            for k in k0...k1 { m = max(m, mags[k]) }
            out[b] = 10 * log10(Double(m) + 1e-20) - ref
        }
        return out
    }

    /// Spettro da vedere, smussato a frazione d'ottava (3 = 1/3, 12 = 1/12): somma della potenza nella banda,
    /// come un analizzatore RTA (il rumore rosa e' piatto, una sinusoide si legge al suo livello).
    func octave(_ x: [Float], rate: Double, fraction: Int) -> [Double] {
        let n = Spectrum.n
        guard rate > 0, let mags = power(x) else { return [] }
        let count = Spectrum.bandCount(fraction)   // da 20 Hz a meta' della frequenza in uso (oltre i 20 kHz)
        let half = pow(2, 0.5 / Double(max(1, fraction)))
        let corr = 10 * log10(enbw)
        var out = [Double](repeating: -120, count: count)
        for b in 0..<count {
            let fc = Axis.f((Double(b) + 0.5) / Double(count))
            var k0 = Int((fc / half * Double(n) / rate).rounded(.up)), k1 = Int((fc * half * Double(n) / rate).rounded(.down))
            if k1 < k0 { k0 = Int((fc * Double(n) / rate).rounded()); k1 = k0 }   // banda piu' stretta di un bin: il bin piu' vicino
            k0 = max(1, min(n / 2 - 1, k0)); k1 = max(k0, min(n / 2 - 1, k1))
            var s: Float = 0
            for k in k0...k1 { s += mags[k] }
            out[b] = 10 * log10(Double(s) + 1e-20) - ref - corr
        }
        return out
    }
}

enum LoginItem {
    static var url: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents/it.eqpec.nativo.plist")
    }
    static var enabled: Bool { FileManager.default.fileExists(atPath: url.path) }
    static func set(_ on: Bool) {
        if on {
            let plist: [String: Any] = [
                "Label": "it.eqpec.nativo",
                "ProgramArguments": ["/usr/bin/open", "-a", Bundle.main.bundlePath, "--args", "--login"],
                "RunAtLoad": true,
            ]
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) {
                try? data.write(to: url)
            }
        } else {
            try? FileManager.default.removeItem(at: url)
        }
    }
}

// MARK: test automatico: EQPec --selftest-audio "BlackHole 16ch"

func runAudioSelfTest(outputName: String) -> Int32 {
    let a = AudioEngine()
    a.manageSystemOutput = false
    let devs = AudioDevice.all()
    print("Dispositivi:", devs.map { "\($0.name) [in \($0.inputs) out \($0.outputs) t \($0.transport)]" })
    let out = devs.first { $0.name.contains(outputName) }
    print("BlackHole ingresso:", AudioDevice.blackHole()?.name ?? "-", " uscita:", out?.name ?? "-")
    if let err = a.startForTest(outputUID: out?.uid) { print("ERRORE:", err); return 1 }
    var g = [Double](repeating: 0, count: 31); g[17] = 6
    let fft = Spectrum()
    a.setTestTone(true)
    for _ in 0..<30 {
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        eqc_set_graphic(a.dsp, g); g[17] = -g[17]
    }
    let sp = fft.octave(a.recent(Spectrum.n), rate: a.sampleRate, fraction: 12)
    if let mx = sp.indices.max(by: { sp[$0] < sp[$1] }) {
        print(String(format: "spettro: picco nella banda %d (%.0f Hz) a %.1f dB (tono 1 kHz atteso, -20 dB)", mx, Axis.f((Double(mx) + 0.5) / Double(sp.count)), sp[mx]))
    }
    a.setTestTone(false)
    // volume e ritardo dichiarato (solo con il driver EQPec 4, che li gestisce)
    var failed: Int32 = 0
    if let b = a.input, let o = a.output {
        let v = VolumeLink(audio: a)
        let drv = b.isEQPecDriver ? AppController.driverVersion("/Library/Audio/Plug-Ins/HAL/EQPec.driver") : 0
        let realBefore = o.hwVolume
        v.attach(driverVersion: drv)
        print("volume: hwMode \(v.hwMode) ponte \(b.outputVolume ?? -1) uscita \(o.hwVolume ?? -1) (prima \(realBefore ?? -1)) guadagno \(a.volumeGain)")
        if let rb = realBefore, let ro = o.hwVolume, abs(rb - ro) > 0.01 { print("ERRORE volume: attach ha cambiato il volume vero"); failed = 3 }
        if v.hwMode {
            v.userSet(0.3)
            RunLoop.current.run(until: Date().addingTimeInterval(0.4))
            print("tasti Mac 30% -> uscita \(o.hwVolume ?? -1), guadagno \(a.volumeGain)")
            if abs((o.hwVolume ?? 0) - 0.3) > 0.03 { print("ERRORE: l'uscita non ha seguito il Mac"); failed = 3 }
            o.setVolumeScalar(0.6)
            RunLoop.current.run(until: Date().addingTimeInterval(0.4))
            print("tasti cuffie 60% -> Mac \(b.outputVolume ?? -1), guadagno \(a.volumeGain)")
            if abs((b.outputVolume ?? 0) - 0.6) > 0.03 { print("ERRORE: il Mac non ha seguito le cuffie"); failed = 3 }
            if drv >= 4 && abs(a.volumeGain - 1) > 0.01 { print("ERRORE: guadagno interno diverso da 1 con volume sulle cuffie"); failed = 3 }
            if let rb = realBefore { o.setVolumeScalar(rb) }
        }
        if b.isEQPecDriver && drv >= 4 {
            let ok = a.declareLatency(ms: 123)
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            print(String(format: "ritardo dichiarato: %@ letto %.1f ms (atteso 123)", ok ? "ok" : "NO", a.declaredLatencyMs))
            if !ok || abs(a.declaredLatencyMs - 123) > 2 { failed = 3 }
        }
    }
    let cb = a.callbacks
    print(String(format: "callback: %lu  fermi: %d  ritardo: %.1f ms  rate: %.0f  buffer: %u", cb, a.overloads, a.latencyMs, a.sampleRate, a.bufferFrames))
    a.stop(restoreTo: nil)
    return failed != 0 ? failed : (cb > 50 ? 0 : 2)
}

extension AudioEngine {
    func startForTest(outputUID: String?) -> String? { testMode = true; defer { testMode = false }; return start(outputUID: outputUID) }
}


/// Prova completa del volume (prova automatica): EQPec --selftest-volume "BlackHole 16ch"
/// Il volume vero scelto dall'utente non deve cambiare ne' all'avvio ne' allo spegnimento, anche col cambio dell'uscita del Mac.
func runVolumeSelfTest(outputName: String) -> Int32 {
    var failed: Int32 = 0
    func check(_ ok: Bool, _ msg: String) { print(ok ? "ok:" : "ERRORE:", msg); if !ok { failed = 3 } }
    guard let out = AudioDevice.all().first(where: { $0.name.contains(outputName) }) else { print("uscita non trovata"); return 1 }
    guard out.volumeSettable else { print("l'uscita di prova non ha volume regolabile"); return 1 }
    let a = AudioEngine()
    for start in [0.5, 0.25] as [Float] {
        out.setVolumeScalar(start)
        AudioDevice.setDefaultOutput(out.id)            // come nell'uso vero: il Mac suona sull'uscita vera
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        let pre = out.hwVolume
        print(String(format: "--- volume scelto %.0f%%, letto %.0f%%", start * 100, (pre ?? -1) * 100))
        if let err = a.startForTest(outputUID: out.uid) { print("ERRORE avvio:", err); return 1 }
        let v = VolumeLink(audio: a)
        v.attach(driverVersion: a.input?.isEQPecDriver == true ? AppController.driverVersion("/Library/Audio/Plug-Ins/HAL/EQPec.driver") : 0, preVolume: pre)
        RunLoop.current.run(until: Date().addingTimeInterval(1.0))
        check(abs((out.hwVolume ?? -1) - (pre ?? 0)) < 0.02, String(format: "dopo l'avvio l'uscita e' a %.0f%% (era %.0f%%)", (out.hwVolume ?? -1) * 100, (pre ?? -1) * 100))
        check(abs((a.input?.outputVolume ?? -1) - (pre ?? 0)) < 0.03, String(format: "il Mac mostra %.0f%%", (a.input?.outputVolume ?? -1) * 100))
        check(AudioDevice.defaultOutput() == a.input?.id, "il Mac suona sul ponte")
        v.detach()
        a.stop(restoreTo: out.uid)
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        check(abs((out.hwVolume ?? -1) - (pre ?? 0)) < 0.02, String(format: "dopo lo spegnimento l'uscita e' a %.0f%%", (out.hwVolume ?? -1) * 100))
        check(AudioDevice.defaultOutput() == out.id, "il Mac e' tornato sull'uscita vera")
    }
    out.setVolumeScalar(0.5)
    return failed
}

/// Prova della frequenza nativa (prova automatica): EQPec --selftest-rate "BlackHole 16ch"
/// l'uscita passa alla frequenza voluta, poi allo spegnimento torna a quella di prima.
func runRateSelfTest(outputName: String) -> Int32 {
    var failed: Int32 = 0
    func check(_ ok: Bool, _ msg: String) { print(ok ? "ok:" : "ERRORE:", msg); if !ok { failed = 3 } }
    guard let out = AudioDevice.all().first(where: { $0.name.contains(outputName) }) else { print("uscita non trovata"); return 1 }
    CA.set(out.id, kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, Float64(44100))
    RunLoop.current.run(until: Date().addingTimeInterval(0.5))
    let before = out.nominalRate
    print("--- uscita di prova a \(before) Hz, frequenze \(out.rateRanges)")
    let a = AudioEngine()
    for want in [96000.0, 48000.0, 192000.0] {
        a.wantRate = want; a.bestBits = true
        if let err = a.startForTest(outputUID: out.uid) { print("ERRORE avvio:", err); return 1 }
        RunLoop.current.run(until: Date().addingTimeInterval(1.0))
        check(abs(out.nominalRate - want) < 1, "brano \(want) Hz -> uscita \(out.nominalRate) Hz, motore \(a.sampleRate) Hz, \(a.outBits) bit")
        check(abs(a.sampleRate - want) < 1, "il motore lavora alla stessa frequenza")
        let cb = a.callbacks
        RunLoop.current.run(until: Date().addingTimeInterval(1.0))
        check(a.callbacks > cb, "l'audio gira (\(a.callbacks - cb) giri in 1 s)")
    }
    a.stop(restoreTo: out.uid)
    RunLoop.current.run(until: Date().addingTimeInterval(0.8))
    check(abs(out.nominalRate - before) < 1, "dopo lo spegnimento l'uscita e' tornata a \(out.nominalRate) Hz (era \(before))")
    return failed
}


/// 0.13.7 prova del percorso Bluetooth senza aggregato (la prova automatica non ha Bluetooth: si forza su BlackHole 16ch).
/// Un tono a 1 kHz entra nel ponte, passa dalla coda e dal ricampionatore, esce dall'EQ: si guarda lo spettro e la coda.
func runSplitSelfTest(outputName: String) -> Int32 {
    var failed: Int32 = 0
    func check(_ ok: Bool, _ msg: String) { print(ok ? "ok:" : "ERRORE:", msg); if !ok { failed = 3 } }
    guard let out = AudioDevice.all().first(where: { $0.name.contains(outputName) }), let bh = AudioDevice.blackHole() else { print("dispositivi mancanti"); return 1 }
    let a = AudioEngine(); a.manageSystemOutput = false; a.forceSplit = true
    if let err = a.startForTest(outputUID: out.uid) { print("ERRORE avvio:", err); return 1 }
    check(a.split, "percorso separato attivo (niente aggregato)")
    a.setVolumeGain(1)
    let bhVol = bh.outputVolume
    if bh.volumeSettable { _ = bh.setVolumeScalar(1) }   // BlackHole scala con il suo volume (le prove prima lo lasciano basso)
    defer { if let v = bhVol, bh.volumeSettable { _ = bh.setVolumeScalar(v) } }
    // un'altra app (come Musica) suona nel ponte: tono 1 kHz a -12 dBFS
    var ph = 0.0; let rate = a.sampleRate
    var pid: AudioDeviceIOProcID?
    let step: Double = 2.0 * Double.pi * 1000.0 / rate
    let block: AudioDeviceIOBlock = { (_: UnsafePointer<AudioTimeStamp>, _: UnsafePointer<AudioBufferList>, _: UnsafePointer<AudioTimeStamp>,
                                       outData: UnsafeMutablePointer<AudioBufferList>, _: UnsafePointer<AudioTimeStamp>) in
        let abl = UnsafeMutableAudioBufferListPointer(outData)
        var frames = 0
        for b in abl {
            guard let d = b.mData?.assumingMemoryBound(to: Float.self) else { continue }
            let ch: Int = max(1, Int(b.mNumberChannels))
            let n: Int = Int(b.mDataByteSize) / 4 / ch
            frames = n
            for t in 0..<n {
                let x: Double = ph + step * Double(t)
                let v = Float(0.25 * sin(x))
                for c in 0..<ch { d[t * ch + c] = v }
            }
        }
        ph += step * Double(frames)
    }
    AudioDeviceCreateIOProcIDWithBlock(&pid, bh.id, nil, block)
    if let p = pid { AudioDeviceStart(bh.id, p) }
    RunLoop.current.run(until: Date().addingTimeInterval(4))
    let fft = Spectrum()
    let sp = fft.octave(a.recent(Spectrum.n), rate: a.sampleRate, fraction: 12)
    if let mx = sp.indices.max(by: { sp[$0] < sp[$1] }) {
        let f = Axis.f((Double(mx) + 0.5) / Double(sp.count))
        print(String(format: "spettro dopo la coda: picco a %.0f Hz, %.1f dB", f, sp[mx]))
        check(abs(f - 1000) < 80 && sp[mx] > -30, "il tono del ponte arriva all'uscita passando dalla coda")
    }
    let i1 = a.splitInfo()
    RunLoop.current.run(until: Date().addingTimeInterval(6))
    let i2 = a.splitInfo()
    print(String(format: "coda: %.0f campioni (obiettivo %.0f), correzione %+.0f ppm, vuoti %lu -> %lu, troppo piena %lu, buffer ponte %u uscita %u", i2.fill, i2.target, i2.ppm, i1.under, i2.under, i2.over, a.bufferFrames, a.outBufferFrames))
    check(i2.under == i1.under, "nessun vuoto della coda in 6 s")
    check(i2.over == 0, "coda mai troppo piena")
    let lp = a.latencyParts()
    print(String(format: "ritardo EQPec %.1f ms, uscita %.1f ms; callback %lu, fermi %d", lp.ours, lp.device, a.callbacks, a.overloads))
    check(lp.ours < 60, "ritardo di EQPec sotto 60 ms")
    if let p = pid { AudioDeviceStop(bh.id, p); AudioDeviceDestroyIOProcID(bh.id, p) }
    a.stop(restoreTo: nil)
    check(!a.split, "spento: percorso separato chiuso")
    return failed
}
