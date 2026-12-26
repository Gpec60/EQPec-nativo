// 0.17.0 Supervisore: ascolta il brano e riconosce il genere da solo (come il Consigliere), poi guida gli scenari
// che gli lasci: Filtri, DSP, DAC, Timbro, Armoniche, Palette, Nastro. Ogni scenario ha quattro livelli:
// Spento fisso · Decide lui · Acceso, dosa lui · Acceso fisso.
// Regole: niente compressione (controlla la dinamica e si ritira), non tocca mai il volume, cambia piano,
// scrive cosa fa. Spento il Supervisore, torna tutto come prima.
import AppKit
import EQCore

enum SupMode: Int { case off = 0, auto = 1, dose = 2, fixed = 3 }

/// cosa mette il Supervisore per un genere (valori piccoli: colore, non effetto)
struct SupPlan {
    var dac = "Chord DAVE"                     // 0.26.0 il DAC famoso da mettere (inizio del nome)
    var dacOn = true, dacFilter = 1, dacAfilter = 1, dacStage = 0, dacChar = 0
    var harmType = 0, harmAmount = 0.0, harmBand = 0
    var tapeOn = false, tapeDrive = 0.0, tapeSpeed = 1
    var timOn = true, colore = 0.3, aria = 0.5, scena = 1.0
    var attacco = 0.0                          // 0.18.2 colpi e pizzicati piu' netti, solo dove serve (jazz, classica, acustica)
    // 0.18.0 tutto il DAC e l'Analogico
    var dacConv = 2, dacShape = 2              // convertitore: 0 binario, 1 segmentato, 2 + DWA, 3 + casuale · noise shaping: voce del menu 0..4
    var pulLowF = 2, pulLowBoost = 0.0, pulLowAtten = 0.0   // Pultec bassi: 0 20 Hz, 1 30, 2 60, 3 100
    var pulHighF = 4, pulHighBoost = 0.0, pulHighBw = 6.0   // Pultec alti: 3 8k, 4 10k, 6 16k
    var baxBass = 0.0, baxTreble = 0.0
    var why = ""
}

final class Supervisor: NSObject, NSWindowDelegate {
    static let shared = Supervisor()
    static let scenarios = ["Filtri", "DSP", "DAC", "Timbro", "Armoniche", "Palette", "Nastro", "Analogico"]
    static let modeNames = ["Spento fisso", "Decide lui", "Acceso, dosa lui", "Acceso fisso"]
    static let scenarioNotes = ["Filtri": "i 5 filtri del Consigliere (bassi, medi, alti, sibilanti)",
                                "DSP": "li sceglie da solo per ogni brano (mai compressore, loudness, livello automatico)",
                                "DAC": "filtri, convertitore, noise shaping, stadio d'uscita, carattere",
                                "Timbro": "colore, aria e scena",
                                "Armoniche": "pari o dispari, quante e dove",
                                "Palette": "i 6 controlli larghi: solo con «Acceso, dosa lui»",
                                "Nastro": "saturazione dolce del nastro",
                                "Analogico": "Pultec e Baxandall: solo con «Acceso, dosa lui»"]
    static let scenarioShort = ["Filtri": "5 filtri del Consigliere", "DSP": "sceglie lui · ▾ sul tasto Demiurgo", "DAC": "tutto il DAC",
                                "Timbro": "colore, aria, scena", "Armoniche": "pari o dispari, quante", "Palette": "6 controlli larghi",
                                "Nastro": "saturazione dolce", "Analogico": "Pultec e Baxandall"]
    private let d = UserDefaults.standard

    // 0.37.0 che tipo di valore e' ogni comando dei sapori: riletto dalle impostazioni e' solo un numero
    static let bools: Set<String> = ["timOn", "tapeOn"], ints: Set<String> = ["harmType", "harmBand", "harmOrder", "pulLowF", "pulHighF", "tapeSpeed"]
    static let saporiKeys = ["timOn", "timColore", "timAttacco", "timAria", "timScena", "harmType", "harmAmount", "harmBand", "harmOrder", "tapeOn", "tapeDrive", "tapeSpeed",
                             "pulLowF", "pulLowBoost", "pulLowAtten", "pulHighF", "pulHighBoost", "pulHighBw", "pulHighAtten"]
    static func typed(_ k: String, _ v: Any) -> Any {
        guard let n = v as? NSNumber else { return v }
        return bools.contains(k) ? n.boolValue as Any : ints.contains(k) ? n.intValue as Any : n.doubleValue as Any
    }
    var on: Bool { d.bool(forKey: "supOn") }
    func mode(_ s: String) -> SupMode { SupMode(rawValue: d.object(forKey: "sup_" + s) as? Int ?? 1) ?? .auto }
    func active(_ s: String) -> Bool { on && (mode(s) == .auto || mode(s) == .dose) }

    var onSwitch: ((Bool) -> Void)?
    var onMode: ((String, SupMode) -> Void)?

    // ---------- i piani per genere ----------
    // filtro digitale: 0 Breve, 1 WTA 2048, 2 WTA 8192, 3 Sinc, 4 Fase minima, 5 Lento, 6 NOS
    // filtro analogico: 0 Nessuno, 1 Bessel, 2 Butterworth · stadio: 0 ideale, 2 transistor A, 3 valvola
    // carattere: 0 Neutro, 1 Caldo, 2 Incisivo, 3 Morbido · armoniche: 1 pari, 2 dispari; dove: 0 tutto, 1 bassi, 2 medi
    static func plan(_ sc: Int) -> SupPlan {
        var p = SupPlan()
        switch sc {
        case 1:   // Rock
            p.dac = "McIntosh DS200"
            p.dacFilter = 4; p.dacChar = 2; p.harmType = 2; p.harmAmount = 0.6; p.harmBand = 2
            p.tapeOn = true; p.tapeDrive = 0.8; p.tapeSpeed = 0; p.colore = 0.3; p.aria = 0.5; p.scena = 1.0
            p.dacStage = 1; p.dacShape = 2; p.pulLowF = 2; p.pulLowBoost = 1.5; p.pulLowAtten = 1.0
            p.attacco = 0.3
            p.why = "rock: attacchi netti (fase minima, op-amp, presenza, Attacco), un filo di grinta sui medi, nastro leggero"
        case 2:   // Pop
            p.dac = "Chord Mojo 2"
            p.colore = 0.3; p.aria = 0.8; p.scena = 1.0
            p.dacShape = 3; p.baxTreble = 0.5
            p.attacco = 0.3
            p.why = "pop: DAC pulito, un filo di attacco"
        case 3:   // Metal
            p.dac = "McIntosh DS200"
            p.dacFilter = 4; p.dacChar = 3; p.colore = 0; p.aria = 0.3; p.scena = 0.8
            p.dacConv = 3; p.baxTreble = -0.5
            p.why = "metal: già denso e duro, DAC morbido, niente armoniche né nastro"
        case 4:   // Hip-hop / R&B
            p.dac = "iFi nano iDSD Black Label"
            p.dacFilter = 4; p.harmType = 1; p.harmAmount = 0.8; p.harmBand = 1; p.colore = 0.3; p.aria = 0.5
            p.dacStage = 4; p.harmAmount = 0.5; p.pulLowF = 1; p.pulLowBoost = 2.0; p.pulLowAtten = 1.0
            p.attacco = 0.3
            p.why = "hip-hop: bassi densi (trasformatore), cassa più netta (Attacco) e un po' di armoniche pari sotto 250 Hz"
        case 5:   // Elettronica
            p.dac = "Chord Hugo 2"
            p.dacFilter = 2; p.dacAfilter = 2; p.colore = 0; p.aria = 0.8; p.scena = 1.5
            p.dacShape = 4; p.pulLowF = 1; p.pulLowBoost = 1.0; p.pulLowAtten = 0.5; p.pulHighF = 6; p.pulHighBoost = 1.0; p.pulHighBw = 8
            p.attacco = 0.3
            p.why = "elettronica: filtro lungo e noise shaping spinto (alti precisi), colpi netti (Attacco), scena larga"
        case 6:   // Jazz / Blues
            p.dac = "MSB Discrete DAC"
            p.dacFilter = 2; p.dacStage = 3; p.dacChar = 1; p.harmType = 1; p.harmAmount = 0.8
            p.tapeOn = true; p.tapeDrive = 0.6; p.tapeSpeed = 0; p.colore = 0.8; p.aria = 0.5; p.scena = 0.6
            p.dacShape = 3; p.pulLowF = 2; p.pulLowBoost = 1.0; p.pulLowAtten = 1.0; p.pulHighF = 4; p.pulHighBoost = 0.5
            p.attacco = 0.4
            p.why = "jazz: calore (valvola, armoniche pari), piatti e pizzicati più netti (Attacco), nastro 15 ips leggero, la sala è quella del disco"
        case 7:   // Classica
            p.dac = "Chord DAVE"
            p.dacFilter = 2; p.harmType = 1; p.harmAmount = 0.4; p.colore = 0.3; p.aria = 0.5; p.scena = 0.5
            p.dacShape = 4; p.pulHighF = 6; p.pulHighBoost = 1.0; p.pulHighBw = 8
            p.attacco = 0.3
            p.why = "classica: filtro lungo, la sala è quella del disco, un velo di armoniche pari, pianoforte e pizzicati un filo più netti"
        case 8:   // Acustica / Folk
            p.dac = "Denafrips Terminator Plus"
            p.dacFilter = 6; p.dacStage = 2; p.dacChar = 1; p.harmType = 1; p.harmAmount = 0.6; p.harmBand = 2
            p.tapeOn = true; p.tapeDrive = 0.5; p.tapeSpeed = 1; p.colore = 0.6; p.aria = 0.6; p.scena = 0.5
            p.dacShape = 3; p.pulHighF = 4; p.pulHighBoost = 1.0
            p.attacco = 0.5
            p.why = "acustica: legno contro legno (NOS, classe A, Attacco), armoniche pari sui medi, nastro 30 ips"
        case 9:   // Voce / Podcast
            p.dacOn = false; p.dacFilter = 0; p.dacAfilter = 0; p.timOn = false; p.colore = 0; p.aria = 0; p.scena = 0.3
            p.why = "parlato: niente colore, voce chiara"
        case 10:  // Cinema
            p.dac = "McIntosh DS200"
            p.dacFilter = 2; p.colore = 0; p.aria = 0.5; p.scena = 1.0
            p.dacStage = 4; p.dacShape = 3; p.pulLowF = 1; p.pulLowBoost = 1.5; p.pulLowAtten = 0.5
            p.why = "cinema: scena appena più larga, filtro lungo, bassi densi (trasformatore)"
        default:
            p.why = "musica senza genere chiaro: DAC pulito e poco altro"
        }
        return p
    }

    // ---------- finestra ----------
    private var window: NSPanel?
    private let master = NSButton(checkboxWithTitle: "Supervisore acceso", target: nil, action: nil)
    private var pops: [String: NSPopUpButton] = [:]
    let hears = NSTextField(wrappingLabelWithString: "")
    let doing = NSTextField(wrappingLabelWithString: "")
    private let logView = NSTextView(frame: .zero)
    private let reportView = NSTextView(frame: .zero)
    private var reportText = NSAttributedString(string: "Il rapporto arriva dopo una decina di secondi di musica, col Supervisore acceso.")
    /// 0.18.0 rapporto: righe (livello: 0 giusto, 1 da guardare, 2 esagera, -1 troppo poco, 9 informazione)
    func showReport(_ items: [(Int, String, String)], overall: String) {
        let out = NSMutableAttributedString()
        func add(_ t: String, _ col: NSColor, _ bold: Bool = false) {
            out.append(NSAttributedString(string: t, attributes: [.font: bold ? NSFont.boldSystemFont(ofSize: 11) : NSFont.systemFont(ofSize: 11), .foregroundColor: col]))
        }
        add("Nel complesso: " + overall + "\n\n", .labelColor, true)
        for (lv, name, t) in items {
            let (mark, col, word): (String, NSColor, String) = lv == 0 ? ("●", .systemGreen, "giusto") : lv == 1 ? ("▲", .systemOrange, "da guardare")
                : lv == 2 ? ("■", .systemRed, "esagera") : lv == -1 ? ("○", .systemYellow, "troppo poco") : ("·", .secondaryLabelColor, "")
            add(mark + " " + name + (word.isEmpty ? "" : " — " + word) + ": ", col, true)
            add(t + "\n", .labelColor)
        }
        reportText = out
        reportView.textStorage?.setAttributedString(out)
    }
    private var lines: [String] = []

    func show(beside main: NSWindow) {
        if let w = window, w.isVisible, w.isKeyWindow { w.orderOut(nil); return }
        if window == nil { build(beside: main) }
        window?.makeKeyAndOrderFront(nil)
    }

    private func build(beside main: NSWindow) {
        let w: CGFloat = 460, h: CGFloat = 760
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: w, height: h), styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        p.title = Antichi.on ? "Timeo · Supervisore" : "Supervisore"
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = false
        p.isFloatingPanel = false
        p.delegate = self
        guard let c = p.contentView else { return }
        func place(_ v: NSView, _ x: CGFloat, _ top: CGFloat, _ width: CGFloat, _ height: CGFloat) {
            v.frame = NSRect(x: x, y: h - top - height, width: width, height: height); c.addSubview(v)
        }
        master.target = self; master.action = #selector(masterClicked)
        master.state = on ? .on : .off
        master.font = NSFont.boldSystemFont(ofSize: 13)
        place(master, 16, 14, w - 200, 22)
        let diaryB = NSButton(title: "Diario del suono", target: self, action: #selector(diaryClicked))   // 0.18.3
        diaryB.bezelStyle = .rounded; diaryB.controlSize = .small
        diaryB.toolTip = "Cosa entrava, cosa usciva e cosa ha cambiato EQPec da solo negli ultimi 5 minuti"
        place(diaryB, w - 176, 12, 160, 24)
        let intro = NSTextField(wrappingLabelWithString: "Ascolta il brano, riconosce il genere da solo e regola gli scenari che gli lasci. Non comprime, non tocca il volume, cambia piano. Spento, torna tutto come prima.")
        intro.font = NSFont.systemFont(ofSize: 11); intro.textColor = .secondaryLabelColor
        place(intro, 16, 40, w - 32, 44)
        var top: CGFloat = 92
        for s in Self.scenarios {
            let l = NSTextField(labelWithString: s); l.font = NSFont.systemFont(ofSize: 12, weight: .medium)
            place(l, 16, top + 4, 90, 18)
            let b = NSPopUpButton(frame: .zero, pullsDown: false)
            b.addItems(withTitles: Self.modeNames)
            b.selectItem(at: mode(s).rawValue)
            b.identifier = NSUserInterfaceItemIdentifier(s)
            b.target = self; b.action = #selector(modePicked(_:))
            b.toolTip = Self.scenarioNotes[s]
            place(b, 108, top, 160, 26)
            let n = NSTextField(labelWithString: Self.scenarioShort[s] ?? "")
            n.font = NSFont.systemFont(ofSize: 10); n.textColor = .secondaryLabelColor; n.lineBreakMode = .byTruncatingTail
            n.toolTip = Self.scenarioNotes[s]
            place(n, 274, top + 6, w - 290, 16)
            pops[s] = b
            top += 28
        }
        let leg = NSTextField(wrappingLabelWithString: "Spento fisso: resta spento. Decide lui: lo accende, lo spegne e lo regola. Acceso, dosa lui: sempre acceso, lui decide quanto. Acceso fisso: resta come lo regoli tu. Se muovi tu un controllo, quello scenario passa ad Acceso fisso.")
        leg.font = NSFont.systemFont(ofSize: 10); leg.textColor = .secondaryLabelColor
        place(leg, 16, top + 2, w - 32, 40)
        top += 44
        hears.font = NSFont.systemFont(ofSize: 12, weight: .medium); hears.textColor = .systemBlue
        place(hears, 16, top, w - 32, 34); top += 36
        doing.font = NSFont.systemFont(ofSize: 11); doing.textColor = .labelColor
        place(doing, 16, top, w - 32, 48); top += 52
        // 0.18.0 rapporto: cosa ha acceso, da quanto, e il giudizio critico
        let rt = NSTextField(labelWithString: "Rapporto e giudizio")
        rt.font = NSFont.boldSystemFont(ofSize: 12)
        place(rt, 16, top, 200, 18); top += 20
        let rs = NSScrollView(frame: .zero)
        rs.hasVerticalScroller = true; rs.drawsBackground = false; rs.borderType = .lineBorder
        reportView.isEditable = false; reportView.drawsBackground = false
        reportView.isVerticallyResizable = true; reportView.autoresizingMask = [.width]
        reportView.textContainer?.widthTracksTextView = true
        rs.documentView = reportView
        place(rs, 16, top, w - 32, 160)
        reportView.frame = NSRect(x: 0, y: 0, width: w - 36, height: 160)
        reportView.textStorage?.setAttributedString(reportText)
        top += 168
        let lt = NSTextField(labelWithString: "Storia delle scelte")
        lt.font = NSFont.boldSystemFont(ofSize: 11)
        place(lt, 16, top, 200, 16); top += 18
        let sv = NSScrollView(frame: .zero)
        sv.hasVerticalScroller = true; sv.drawsBackground = false; sv.borderType = .lineBorder
        logView.isEditable = false; logView.drawsBackground = false
        logView.font = NSFont.systemFont(ofSize: 10); logView.textColor = .secondaryLabelColor
        logView.isVerticallyResizable = true; logView.autoresizingMask = [.width]
        logView.textContainer?.widthTracksTextView = true
        sv.documentView = logView
        place(sv, 16, top, w - 32, h - top - 14)
        logView.frame = NSRect(x: 0, y: 0, width: w - 36, height: h - top - 14)
        logView.string = lines.joined(separator: "\n")
        refreshTexts()
        let f = main.frame
        var x = f.maxX + 8
        if let s = main.screen?.visibleFrame, x + w > s.maxX { x = s.maxX - w - 8 }
        p.setFrameTopLeftPoint(NSPoint(x: x, y: f.maxY))
        window = p
    }

    var onDiary: (() -> Void)?
    @objc private func diaryClicked() { onDiary?() }
    @objc private func masterClicked() {
        let v = master.state == .on
        d.set(v, forKey: "supOn")
        onSwitch?(v)
        refreshTexts()
    }
    @objc private func modePicked(_ b: NSPopUpButton) {
        let s = b.identifier?.rawValue ?? ""
        let m = SupMode(rawValue: b.indexOfSelectedItem) ?? .auto
        d.set(m.rawValue, forKey: "sup_" + s)
        onMode?(s, m)
    }

    /// lo scenario passa ad Acceso fisso (hai mosso tu un controllo)
    func setMode(_ s: String, _ m: SupMode) {
        d.set(m.rawValue, forKey: "sup_" + s)
        pops[s]?.selectItem(at: m.rawValue)
    }
    func nameTitle() { window?.title = Antichi.on ? "Timeo · Supervisore" : "Supervisore" }
    func setMaster(_ v: Bool) { d.set(v, forKey: "supOn"); master.state = v ? .on : .off; refreshTexts() }

    var hearsText = "", doingText = ""
    func status(hears h: String, doing g: String) {
        hearsText = h; doingText = g
        refreshTexts()
    }
    private func refreshTexts() {
        let h = on ? hearsText : "Spento: EQPec suona come lo hai regolato tu."
        let g = on ? doingText : ""
        if hears.stringValue != h { hears.stringValue = h }
        if doing.stringValue != g { doing.stringValue = g }
    }
    var onLog: ((String) -> Void)?   // 0.18.3 anche nel Diario del suono
    func log(_ s: String) {
        onLog?(s)
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
        lines.insert(f.string(from: Date()) + "  " + s, at: 0)
        if lines.count > 60 { lines.removeLast() }
        logView.string = lines.joined(separator: "\n")
        Log.write("supervisore: " + s)
    }
}

// ---------- il lavoro, dentro EQPec ----------
extension AppController {
    static let supBools = Supervisor.bools, supInts = Supervisor.ints
    static let supKeys = ["dacOn", "dacFilter", "dacAfilter", "dacStage", "dacChar", "dacType", "dacBase", "dacOs", "dacBits", "timOn", "timColore", "timAttacco", "timAria", "timScena",
                          "harmType", "harmAmount", "harmBand", "harmOrder", "tapeOn", "tapeDrive", "tapeSpeed",
                          "pal0", "pal1", "pal2", "pal3", "pal4", "pal5", "aiTimbre", "advisorAuto", "advisorDSP", "advAll",
                          "dacConv", "dacShape", "pulLowF", "pulLowBoost", "pulLowAtten", "pulHighF", "pulHighBoost", "pulHighBw", "pulHighAtten", "baxBass", "baxTreble"]
    /// funzioni DSP che il Supervisore non accende mai: comprimono o cambiano il volume
    /// 0.21.0 un solo comando per compito: bassi, alti e presenza ai Filtri; armoniche al generatore e al nastro; attacchi all'Attacco; spazio alla Scena.
    /// I doppioni (Palette, Pultec, Baxandall, Colore, Aria e alcune funzioni DSP) il Supervisore li usa solo se li metti su «Acceso, dosa lui».
    var supSingle: Bool { demiurgo ? true : (d.object(forKey: "supSingle") as? Bool ?? true) }
    static let supDoubles: Set<String> = ["Calore", "Bassi", "Acuti", "Presenza", "Brillantezza", "Bassi+", "Respiro"]
    static let supNoDSP: Set<String> = ["Compressore", "Livello intelligente", "Loudness", "Anti-distorsione", "Punch", "EQ dinamico", "De-esser"]

    var sup: Supervisor { Supervisor.shared }
    var supPaletteActive: Bool { sup.active("Palette") && !(supSingle && !demiHas("Palette") && sup.mode("Palette") == .auto) }
    var supDSPActive: Bool { sup.active("DSP") }

    func supSetup() {
        sup.onSwitch = { [weak self] v in self?.supSwitched(v) }
        sup.onMode = { [weak self] s, m in self?.supModeChanged(s, m, quiet: false) }
        DACPanel.shared.onUserTouch = { [weak self] key in self?.supUserTouched(key) }
        DACPanel.shared.onLui = { [weak self] what in self?.supTake(what) }
        sup.status(hears: "In ascolto…", doing: "")
    }

    @objc func showSupervisor() { sup.show(beside: window) }

    func supScenario(ofKey k: String) -> String? {
        if k.hasPrefix("dac") { return "DAC" }
        if k.hasPrefix("tim") { return "Timbro" }
        if k.hasPrefix("harm") { return "Armoniche" }
        if k.hasPrefix("tape") { return "Nastro" }
        if k.hasPrefix("pal") { return "Palette" }
        if k.hasPrefix("pul") || k.hasPrefix("bax") { return "Analogico" }   // 0.18.0
        return nil
    }
    /// hai mosso tu un controllo della finestra DAC e Timbro: quello scenario e' tuo
    // ---- 0.26.0 DAC e filtro: decide lui, o tu ----
    /// 0.33.0 col Demiurgo il DAC si accende solo se il suo carattere si sente; col filtro scelto da te, sempre
    func dacWorth(_ plan: SupPlan) -> Bool {
        if !demiurgo || !DACPanel.shared.filterAuto { return true }
        guard let t = DACHint.table[plan.dac] else { return true }
        return t[0] >= 0.01 || t[1] > -96 || t[2] < -1
    }
    func supDacApply(_ plan: SupPlan) {
        guard sup.on else { return }
        let p = DACPanel.shared
        if sup.active("DAC"), (plan.dacOn && dacWorth(plan)) || sup.mode("DAC") == .dose, let i = DACModel.all.firstIndex(where: { $0.name.hasPrefix(plan.dac) }), p.modelIndex != i {
            p.supModel(i)
            sup.log("DAC: scelgo " + DACModel.all[i].name)
        }
        if p.filterAuto, p.dacOn, d.integer(forKey: "dacFilter") != plan.dacFilter { p.supFilter(plan.dacFilter) }
    }
    /// scelto «Decide lui» nell'elenco
    func supTake(_ what: String) {
        if what == "dac" { sup.setMode("DAC", .auto) } else { d.set(true, forKey: "filtAuto") }
        let name = what == "dac" ? "Il DAC" : "Il filtro"
        guard sup.on else { flash(name + " lo sceglie il Supervisore, ma adesso è spento: accendilo in Schermi › Comandi rapidi"); return }
        sup.log(name + ": torna a me")
        if supScene >= 0 {
            let pl = Supervisor.plan(supScene)
            if what == "dac" && pl.dacOn && dacWorth(pl) && !DACPanel.shared.dacOn { DACPanel.shared.supSet(["dacOn": true]) }
            supDacApply(pl)
        }
        flash(name + (supScene >= 0 ? " lo ha scelto il Supervisore per questo brano" : " lo sceglie il Supervisore appena riconosce il brano"))
    }
    func supUserTouched(_ key: String) {
        if key == "dacFilter" {   // il filtro si prende da solo: il DAC resta a chi ce l'ha
            if DACPanel.shared.filterAuto { flash("Supervisore: il filtro è tuo") }
            d.set(false, forKey: "filtAuto"); return
        }
        guard let s = supScenario(ofKey: key), sup.active(s) else { return }
        sup.setMode(s, .fixed)
        sup.log("hai preso tu il comando di \(s): Acceso fisso, non lo tocco più")
        flash("Supervisore: \(s) è tuo (Acceso fisso)")
    }

    // ---- acceso / spento: fotografia di prima e ritorno ----
    func supSwitched(_ v: Bool) {
        if v {
            var snap: [String: Any] = [:]
            for k in Self.supKeys { if let o = d.object(forKey: k) { snap[k] = o } }
            d.set(snap, forKey: "supBackup")
            if let a = try? JSONEncoder().encode(cur.advisor) { d.set(a, forKey: "supBackupAdv") }
            d.set(cur.advFrom, forKey: "supBackupAdvFrom")
            if DACPanel.shared.aiOn { d.set(false, forKey: "aiTimbre"); DACPanel.shared.supRefresh() }   // il Consigliere del Timbro lascia il posto
            supScene = -1; supCand = -1; supCandN = 0; supBackoff = 0
            autoDspGone(); autoDspReset()   // 0.47.0 si decide da capo, a volume pari
            for s in Supervisor.scenarios { supModeChanged(s, sup.mode(s), quiet: true) }
            sup.log("acceso: " + Supervisor.scenarios.map { "\($0) \(Supervisor.modeNames[sup.mode($0).rawValue].lowercased())" }.joined(separator: " · "))
            flash("Supervisore acceso: ascolta e decide fra qualche secondo")
        } else {
            autoDspGone()   // 0.47.0
            supRestore()
            DACPanel.shared.setMarks([]); supSince = [:]; supDose = [:]
            sup.log("spento: tutto come prima")
            flash("Supervisore spento: tutto come prima")
        }
        supRefreshButton()
    }

    func supRestore() {
        let snap = d.dictionary(forKey: "supBackup") ?? [:]
        let wasDSP = snap["advisorDSP"] as? Bool ?? false
        if advDSP && !wasDSP { advisorRestoreDSP() }
        for k in Self.supKeys where !["advisorAuto", "advisorDSP"].contains(k) {
            if let o = snap[k] { d.set(o, forKey: k) } else { d.removeObject(forKey: k) }
        }
        d.set(wasDSP, forKey: "advisorDSP")
        let wasAuto = snap["advisorAuto"] as? Bool ?? false
        advAuto = wasAuto; d.set(wasAuto, forKey: "advisorAuto")
        if let a = d.data(forKey: "supBackupAdv"), let adv = try? JSONDecoder().decode([UserFilter].self, from: a) { cur.advisor = adv }
        cur.advFrom = d.string(forKey: "supBackupAdvFrom") ?? cur.advFrom
        DACPanel.shared.supRefresh()
        applyFilters(); applyDSP(); refreshCurve(); saveState(); showAdvisorDSP()
    }

    /// un livello scelto: Spento fisso e Acceso fisso agiscono subito, una volta; gli altri due li fa il giro normale
    func supModeChanged(_ s: String, _ m: SupMode, quiet: Bool) {
        guard sup.on else { return }
        if !quiet { sup.log("\(s): \(Supervisor.modeNames[m.rawValue].lowercased())") }
        switch s {
        case "Filtri":
            if m == .off { if advAuto { advisorSetAuto(false) } }
            else if m == .fixed { if advAuto { advAuto = false; d.set(false, forKey: "advisorAuto"); if !cur.advisor.isEmpty { cur.advFrom = "Supervisore (fissati)" }; saveState() } }
            else if !advAuto { advisorSetAuto(true) }
        case "DSP":
            if m == .off || m == .fixed { autoDspGone() } else { autoDspReset() }   // 0.47.0
            if m == .off { if advDSP { advisorSetDSP(false) } }
            else if m == .fixed { if advDSP { d.set(false, forKey: "advisorDSP"); d.set(Array(advOwned), forKey: "advFixed"); advOwned = []; advBackup = nil; saveAdvOwned(); showAdvisorDSP() } }
            else { if !advAll { d.set(true, forKey: "advAll") }; if !advDSP { advisorSetDSP(true) }; advReclaim() }
            applyDSP(); showAdvisorDSP()   // 0.47.0 gli automatici entrano o escono subito
        case "DAC":
            if m == .off { DACPanel.shared.supSet(["dacOn": false]) }
            if m == .fixed || m == .dose { DACPanel.shared.supSet(["dacOn": true]) }
        case "Timbro":
            if m == .off { DACPanel.shared.supSet(["timOn": false]) }
            if m == .fixed || m == .dose { DACPanel.shared.supSet(["timOn": true]) }
        case "Armoniche":
            if m == .off { DACPanel.shared.supSet(["harmType": 0]) }
            if m == .fixed || m == .dose, d.integer(forKey: "harmType") == 0 { DACPanel.shared.supSet(["harmType": 1, "harmAmount": max(0.3, d.double(forKey: "harmAmount"))]) }
        case "Palette":
            if m == .off { DACPanel.shared.supSet((0..<6).reduce(into: [String: Any]()) { $0["pal\($1)"] = 0.0 }) }
        case "Nastro":
            if m == .off { DACPanel.shared.supSet(["tapeOn": false]) }
            if m == .fixed || m == .dose { DACPanel.shared.supSet(["tapeOn": true]) }
        case "Analogico":   // 0.18.0
            if m == .off { DACPanel.shared.supSet(["pulLowBoost": 0.0, "pulLowAtten": 0.0, "pulHighBoost": 0.0, "pulHighAtten": 0.0, "baxBass": 0.0, "baxTreble": 0.0]) }
        default: break
        }
        supRefreshButton()
    }

    // ---- il giro: ogni 5 secondi ----
    /// di quanto EQPec ha schiacciato i picchi negli ultimi 30 s (dB, positivo = comprime)
    func supRecentLoss() -> Double {
        let nb = drBlocks.count / 8
        guard nb >= 6 else { return 0 }
        let take = min(10, nb)
        let tail = Array(drBlocks.suffix(take * 8))
        return -tail.withUnsafeBufferPointer { eqc_dr_delta($0.baseAddress, Int32(take)) }
    }

    func supTick(_ r: Advisor.Result) {
        guard sup.on else { return }
        supTicks += 1
        guard supTicks % 10 == 0, !DACPanel.shared.lens, DACPanel.shared.testSet == nil, !gara.on else { return }
        guard audio.running, powered, !bypass else { sup.status(hears: bypass ? "Bypass: fermo" : "Fermo: niente musica", doing: ""); return }
        guard r.ready, r.confident else { sup.status(hears: "In ascolto… (" + (r.why.isEmpty ? "riconosco il genere" : r.why) + ")", doing: ""); return }
        // genere: cambia solo se la stima resta uguale per 15 s
        // 0.18.3 quale piano. Col genere del brano di Musica: quello, deciso una volta per brano.
        // Senza genere sicuro (browser, video, brano senza genere): neutro, o Voce se c'e' parlato; un genere dal suono solo se stabile a lungo e senza voci.
        let key = nowPlaying
        if key != supTrackKey { supTrackKey = key; supDisc = nil; supScene = -1; supCand = -1; supCandN = 0; supDecidedAt = Date() }
        var sc = Advisor.sceneNames.firstIndex(of: r.scene) ?? 0
        supUncertain = false
        if r.fromTag { supHow = r.why }
        else if r.speech > 0.5 { sc = Advisor.voiceScene; supHow = "c'è parlato (anche con musica sotto): niente colore, voce chiara" }
        else if !key.isEmpty && r.sceneAge >= 90 && r.speech < 0.2 { supHow = "stima dal suono, stabile da \(Int(r.sceneAge)) s" }
        else { sc = 0; supUncertain = true; supHow = key.isEmpty ? "stima incerta (audio non da Musica): regolazione neutra e ferma" : "stima incerta: regolazione neutra" }
        if sc == supCand { supCandN += 1 } else { supCand = sc; supCandN = 1 }
        // all'inizio (30 s) si assesta; poi col brano resta fermo, senza brano cambia solo se la nuova stima dura 3 minuti
        let early = Date().timeIntervalSince(supDecidedAt) < 30
        let need = early ? 3 : (key.isEmpty ? 36 : Int.max)
        if supScene < 0 || (sc != supScene && supCandN >= need) {
            supScene = sc; supBackoff = 0; supDose = [:]   // 0.18.0 genere nuovo: si riparte dal piano
            sup.log("sento \(Advisor.sceneNames[sc]) (\(supHow)) → " + (demiClean ? "col Demiurgo non aggiungo sapori: decide lui dopo 20 secondi di ascolto" : Supervisor.plan(sc).why))
        }
        // dinamica: se EQPec schiaccia, il Supervisore si ritira un passo alla volta
        let lost = supRecentLoss()
        if lost >= 2.0 && supTicks - supBackoffAt >= 60 {
            if limRed > 0.5 && supBoostScale > 0.35 {   // 0.18.1 comprime il limitatore: prima giu' i rialzi di filtri e Palette
                supBoostScale = max(0.3, supBoostScale * 0.7); supBackoffAt = supTicks
                sup.log(commaNum(String(format: "la dinamica scende di %.1f dB e il limitatore lavora: abbasso i rialzi di filtri e Palette (%d%%)", lost, Int(supBoostScale * 100))))
            } else if supBackoff < 3 {
                supBackoff += 1; supBackoffAt = supTicks
                sup.log(String(format: "la dinamica scende di %.1f dB: ", lost) + ["", "tolgo il nastro", "tolgo armoniche e colore", "tolgo le funzioni DSP"][supBackoff])
            } else if limRed > 1 {
                supBackoffAt = supTicks
                sup.log(String(format: "comprime il limitatore (%.1f dB): abbassa LIVELLO di 2-3 dB (il volume non lo tocco)", limRed))
                flash("Supervisore: il limitatore comprime, abbassa LIVELLO di 2-3 dB")
            }
        }
        autoDspTick(r)   // 0.47.0
        var plan = Supervisor.plan(supScene)
        if demiClean {   // 0.35.0 il Demiurgo non aggiunge sapori: ogni aggiunta deve prima vincere alla cieca.
            plan.tapeOn = false; plan.harmType = 0; plan.colore = 0; plan.attacco = 0; plan.aria = 0; plan.scena = 0
        }
        if supBackoff >= 1 { plan.tapeOn = false }
        if supBackoff >= 2 { plan.harmType = 0; plan.colore = 0 }
        if supBackoff >= 3, supDSPActive, !advOwned.isEmpty { advisorRestoreDSP() }

        var set: [String: Any] = [:]
        func ramp(_ k: String, _ target: Double, _ step: Double) {
            let now = d.double(forKey: k)
            guard abs(now - target) > 1e-6 else { return }
            set[k] = abs(target - now) <= step ? target : now + (target > now ? step : -step)
        }
        func pick(_ k: String, _ v: Int) { if d.integer(forKey: k) != v { set[k] = v } }
        func flag(_ k: String, _ v: Bool) { if d.bool(forKey: k) != v { set[k] = v } }

        // DAC
        let mDac = sup.mode("DAC")
        if mDac == .auto || mDac == .dose {
            flag("dacOn", mDac == .dose ? true : plan.dacOn && dacWorth(plan))
        }
        supDacApply(plan)   // 0.26.0 un DAC della lista e un filtro, col loro nome
        // 0.18.0 Analogico: Pultec e Baxandall, piccoli tocchi che salgono e scendono piano
        let mAna = sup.mode("Analogico")
        if mAna == .auto || mAna == .dose {
            var p2 = plan
            let solo = supSingle && !demiHas("Pultec") && mAna == .auto   // 0.21.0 il tono lo correggono i Filtri
            if solo { p2.pulLowBoost = 0; p2.pulLowAtten = 0; p2.pulHighBoost = 0; p2.baxBass = 0; p2.baxTreble = 0 }
            // 0.20.0 non solo il genere: anche il disco. Deciso nei primi 30 s, poi fermo; dosi piccole perche' correggono gia' Filtri e Palette
            if Date().timeIntervalSince(supDecidedAt) < 35 || supDisc == nil { supDisc = (r.dev["bass"] ?? 0, r.dev["air"] ?? 0) }
            if !solo, supScene > 0, supScene != Advisor.voiceScene, let q = supDisc {
                func dose(_ v: Double, _ mx: Double) -> Double { (min(mx, max(0, (abs(v) - 1.5) * 0.35)) * 4).rounded() / 4 }   // sotto 1,5 dB di scarto: niente
                if q.0 < 0 { let k = dose(q.0, 1.5); p2.pulLowBoost += k; p2.pulLowAtten += k * 0.5 } else { p2.baxBass -= dose(q.0, 1.5) }
                if q.1 < 0 { p2.pulHighBoost += dose(q.1, 1.5) } else { p2.baxTreble -= dose(q.1, 1.5) }
            }
            let empty = p2.pulLowBoost == 0 && p2.pulHighBoost == 0 && p2.baxBass == 0 && p2.baxTreble == 0
            if mAna == .dose && empty { p2.pulHighF = 4; p2.pulHighBoost = 0.5; p2.pulHighBw = 6 }
            let f = (supDose["Analogico"] ?? 1)
            pick("pulLowF", p2.pulLowF); pick("pulHighF", p2.pulHighF)
            ramp("pulLowBoost", p2.pulLowBoost * f, 0.25); ramp("pulLowAtten", p2.pulLowAtten * f, 0.25)
            ramp("pulHighBoost", p2.pulHighBoost * f, 0.25); ramp("pulHighBw", p2.pulHighBw, 0.5)
            ramp("baxBass", p2.baxBass * f, 0.25); ramp("baxTreble", p2.baxTreble * f, 0.25)
        }
        // Timbro (0.18.2: l'Attacco solo a piccole dosi e dove serve, sotto controllo)
        let mTim = sup.mode("Timbro")
        if mTim == .auto || mTim == .dose {
            let dose = mTim == .dose && !plan.timOn
            flag("timOn", mTim == .dose ? true : plan.timOn)
            let f = supDose["Timbro"] ?? 1   // 0.18.0 il giudizio puo' chiedere meno
            let one = supSingle && !dose   // 0.21.0 le armoniche le fa il generatore, l'aria i Filtri
            ramp("timColore", dose ? 0.2 * f : one && !demiColorTim ? 0 : plan.colore * f, 0.1); ramp("timAria", dose ? 0.3 * f : one && !demiAirTim ? 0 : plan.aria * f, 0.1)
            let sc = dose ? 0.8 : plan.scena
            // 0.18.2 Attacco solo dove il piano lo vuole; il giudizio puo' abbassarlo (e sotto la meta' lo spegne)
            let fa = supDose["Attacco"] ?? 1
            ramp("timScena", sc > 1 ? 1 + (sc - 1) * f : sc, 0.1); ramp("timAttacco", fa < 0.5 ? 0 : plan.attacco * fa, 0.05)
        }
        // 0.21.0 Palette: un doppione dei Filtri, torna piano a zero
        if !supPaletteActive && sup.mode("Palette") == .auto { for i in 0..<6 { ramp("pal\(i)", 0, 0.5) } }
        // Armoniche: per cambiare tipo prima scendono a zero
        let mHarm = sup.mode("Armoniche")
        if mHarm == .auto || mHarm == .dose {
            var type = plan.harmType, amt = plan.harmAmount, band = plan.harmBand
            if mHarm == .dose && type == 0 { type = 1; amt = 0.3; band = 0 }
            if mHarm == .auto && supSingle && demiColorTim { type = 0 }   // 0.29.0 il colore lo fa il Timbro
            amt *= supDose["Armoniche"] ?? 1
            let curType = d.integer(forKey: "harmType")
            if curType != 0 && curType != type {
                ramp("harmAmount", 0, 0.1)
                if d.double(forKey: "harmAmount") <= 0.1 { set["harmType"] = type; set["harmAmount"] = 0.0 }
            } else {
                if curType == 0 && type != 0 { set["harmType"] = type; set["harmAmount"] = 0.0; set["harmBand"] = band; pick("harmOrder", 3) }
                else if type != 0 { ramp("harmAmount", amt, 0.1); pick("harmBand", band) }
            }
        }
        // Nastro: entra e esce piano
        let mTape = sup.mode("Nastro")
        if mTape == .auto || mTape == .dose {
            var tOn = plan.tapeOn, drive = plan.tapeDrive, speed = plan.tapeSpeed
            if mTape == .dose && !tOn { tOn = true; drive = 0.4; speed = 1 }
            drive *= supDose["Nastro"] ?? 1
            let isOn = d.bool(forKey: "tapeOn")
            if tOn {
                if !isOn { set["tapeOn"] = true; set["tapeDrive"] = 0.2 }
                else { ramp("tapeDrive", drive, 0.1) }
                pick("tapeSpeed", speed)
            } else if isOn {
                if d.double(forKey: "tapeDrive") > 0.25 { ramp("tapeDrive", 0.2, 0.1) } else { set["tapeOn"] = false }
            }
        }
        if supBackoff < 2 {   // 0.37.0 Tiranno: i sapori scelti nella gara, qualunque sia il genere
            for (k, v) in tirSet.merging(pariSet, uniquingKeysWith: { $1 }) {   // 0.39.0 anche la dose di armoniche pari
                set.removeValue(forKey: k)
                if let b = v as? Bool, Self.supBools.contains(k) { flag(k, b) } else if let i = v as? Int, Self.supInts.contains(k) { pick(k, i) } else if let x = v as? Double { ramp(k, x, max(0.1, abs(x) / 6)) }
            }
        }
        supRamping = Set(set.keys.compactMap { supScenario(ofKey: $0) })   // 0.18.1
        if !set.isEmpty { DACPanel.shared.supSet(set) }

        // cosa sta facendo, in parole
        var parts: [String] = []
        func m(_ s: String) -> SupMode { sup.mode(s) }
        if m("DAC") != .off && DACPanel.shared.dacOn {
            let fl = ["breve", "WTA 2048", "WTA 8192", "sinc", "fase minima", "lento", "NOS"][max(0, min(6, d.integer(forKey: "dacFilter")))]
            let st = ["", ", op-amp", ", transistor A", ", valvola", ", trasformatore"][max(0, min(4, d.integer(forKey: "dacStage")))]
            let ch = ["", ", caldo", ", incisivo", ", morbido"][max(0, min(3, d.integer(forKey: "dacChar")))]
            let nm = DACPanel.shared.modelIndex >= 0 ? DACModel.all[DACPanel.shared.modelIndex].name : ""
            parts.append(nm.isEmpty ? "DAC " + fl + st + ch : "DAC " + nm + ", " + fl)
        } else { parts.append("DAC spento") }
        if d.bool(forKey: "timOn") { parts.append(String(format: "Timbro colore %.1f aria %.1f scena %.1f", d.double(forKey: "timColore"), d.double(forKey: "timAria"), d.double(forKey: "timScena"))) }
        let ht = d.integer(forKey: "harmType")
        if ht > 0 { parts.append(String(format: "Armoniche %@ %.1f", ["", "pari", "dispari", "miste"][min(3, ht)], d.double(forKey: "harmAmount"))) }
        if d.bool(forKey: "tapeOn") { parts.append(String(format: "Nastro %@ %.1f", d.integer(forKey: "tapeSpeed") == 0 ? "15 ips" : "30 ips", d.double(forKey: "tapeDrive"))) }
        if advAuto { let l = advActive.map { advFilterLine($0) }; parts.append(l.isEmpty ? (demiurgo && demiTone != "Filtri" ? (demiTone == "Niente" ? "Tono: il disco va bene così" : "Tono: " + demiTone) : "Filtri: nessuno serve") : "Filtri: " + l.joined(separator: "; ")) }
        if advDSP && !advOwned.isEmpty { parts.append("DSP: " + advOwned.sorted().joined(separator: ", ")) }
        let dyn = drIn > 0 ? String(format: " · dinamica: %@", lost >= 2.0 ? String(format: "scende %.1f dB", lost) : "intatta") : ""
        sup.status(hears: (supUncertain ? "Stima incerta → " : "Sento: ") + "\(Advisor.sceneNames[supScene]) (\(supHow))" + dyn,
                   doing: parts.joined(separator: " · ").replacingOccurrences(of: ".", with: ","))
        supRefreshButton()
        tasteTick()   // 0.39.0
        if supTicks % 20 == 0 { supJudge(r) }   // 0.18.0 rapporto e giudizio ogni 10 secondi
    }

    func supRefreshButton() {
        let t = !sup.on ? "Supervisore: spento" : supScene >= 0 ? "Supervisore: " + Advisor.sceneNames[supScene] : "Supervisore: in ascolto…"
        if supButton.title != t {
            let ps = NSMutableParagraphStyle(); ps.alignment = .left; ps.lineBreakMode = .byTruncatingTail
            supButton.attributedTitle = NSAttributedString(string: t, attributes: [.foregroundColor: sup.on ? Theme.accent : Theme.dim, .font: Theme.font(11, .regular), .paragraphStyle: ps])
            supButton.toolTip = t + " — clic per aprire il Supervisore"
        }
    }
}

// ---------- 0.18.0 rapporto, segni «S» e giudizio critico ----------
extension AppController {
    /// 0.18.1 un filtro del Consigliere a parole: zona, tipo, frequenza, dB e cosa fa
    func advFilterLine(_ u: UserFilter) -> String {
        let f = u.freq
        let zone = f < 120 ? "Bassi profondi" : f < 300 ? "Bassi" : f < 800 ? "Calore" : f < 2500 ? "Medi" : f < 5000 ? "Voci" : f < 9000 ? "Sibilanti" : "Aria"
        let t = ["campana", "scaffale bassi", "scaffale alti", "passa-alto", "passa-basso", "taglio stretto"][max(0, min(5, u.type))]   // 0.18.1 tutto in italiano
        if !u.hasGain { return "\(zone) · \(t) \(DSPPanel.hz(f))" }
        let up = u.gain > 0
        let eff: String
        switch zone {
        case "Bassi profondi", "Bassi": eff = up ? "più corpo" : "più asciutti"
        case "Calore": eff = up ? "più caldo" : "meno impastato"
        case "Medi", "Voci": eff = up ? "più avanti" : "meno duro"
        case "Sibilanti": eff = up ? "più dettaglio" : "meno taglienti"
        default: eff = up ? "più aria" : "alti più morbidi"
        }
        return commaNum(String(format: "%@ · %@ %@ %+.1f dB (%@)", zone, t, DSPPanel.hz(f), u.gain, eff))
    }
    var advActive: [UserFilter] { cur.advisor.filter { $0.enabled && ($0.isPass || abs($0.gain) >= 0.1) } }
    static let supScenarioKeys: [String: [String]] = [
        "DAC": ["dacOn", "dacFilter", "dacAfilter", "dacStage", "dacChar", "dacConv", "dacShape"],
        "Timbro": ["timOn", "timColore", "timAria", "timScena", "timAttacco"],
        "Armoniche": ["harmType", "harmAmount", "harmBand", "harmOrder"],
        "Nastro": ["tapeOn", "tapeDrive", "tapeSpeed"],
        "Palette": ["pal0", "pal1", "pal2", "pal3", "pal4", "pal5"],
        "Analogico": ["pulLowF", "pulLowBoost", "pulLowAtten", "pulHighF", "pulHighBoost", "pulHighBw", "baxBass", "baxTreble"]]

    /// i controlli che adesso guida il Supervisore (per i segni «S» nelle pagine)
    func supControlledKeys() -> Set<String> {
        guard sup.on else { return [] }
        var s = Set<String>()
        for (sc, keys) in Self.supScenarioKeys where sup.active(sc) { s.formUnion(keys) }
        if DACPanel.shared.filterAuto { s.insert("dacFilter") } else { s.remove("dacFilter") }   // 0.26.3 il filtro ha un padrone suo
        return s
    }

    /// e' acceso davvero? (per il rapporto)
    func supModuleOn(_ s: String) -> Bool {
        switch s {
        case "DAC": return DACPanel.shared.dacOn
        case "Timbro": return d.bool(forKey: "timOn") && (d.double(forKey: "timColore") + d.double(forKey: "timAria") + d.double(forKey: "timAttacco") + abs(d.double(forKey: "timScena") - 1)) > 0.05
        case "Armoniche": return d.integer(forKey: "harmType") > 0 && d.double(forKey: "harmAmount") > 0.05
        case "Nastro": return d.bool(forKey: "tapeOn")
        case "Palette": return (0..<6).contains { abs(d.double(forKey: "pal\($0)")) > 0.05 }
        case "Analogico": return ["pulLowBoost", "pulLowAtten", "pulHighBoost", "pulHighAtten"].contains { d.double(forKey: $0) > 0.05 } || abs(d.double(forKey: "baxBass")) > 0.05 || abs(d.double(forKey: "baxTreble")) > 0.05
        case "Filtri": return advAuto && cur.advisor.contains { $0.enabled && ($0.isPass || abs($0.gain) >= 0.05) }
        case "DSP": return advDSP && !advOwned.isEmpty || !autoDspNames.isEmpty
        default: return false
        }
    }

    func supAge(_ s: String) -> String {
        guard let t = supSince[s] else { return "" }
        let m = Int(Date().timeIntervalSince(t) / 60)
        return m < 1 ? " (da meno di un minuto)" : m == 1 ? " (da 1 minuto)" : " (da \(m) minuti)"
    }

    /// ogni 10 secondi: misura, giudica, e se uno scenario suo esagera lo riduce
    func supJudge(_ r: Advisor.Result) {
        DACPanel.shared.setMarks(supControlledKeys())
        // da quando e' acceso cosa
        for s in Supervisor.scenarios {
            if sup.active(s) && supModuleOn(s) { if supSince[s] == nil { supSince[s] = Date() } } else { supSince[s] = nil }
        }
        // misure sul suono vero: suoni aggiunti, equilibrio, dinamica
        guard soundStill >= 1, !roomOn, dio == nil else { return }   // 0.45.0 Dioniso esagera apposta: non si giudica · 0.41.1 si giudica solo a suono fermo
        let n = audio.distN
        let st = audio.recentStereo(n)
        if supScratch == nil { supScratch = eqc_create(max(8000, audio.sampleRate)) }
        var lag: Int32 = 0
        // 0.47.0 Ambiente, Riverbero e Respiro non sono sporco, ma la misura non li distingue: con i DSP automatici non si giudica
        let added = !autoDspNames.isEmpty ? -1 : eqc_distortion_stereo(supScratch, audio.dsp, st.inL, st.inR, st.outL, st.outR, Int32(n), &lag)
        var si = [Float](repeating: -160, count: 48), so = [Float](repeating: -160, count: 48)
        let mi = zip(st.inL, st.inR).map { ($0 + $1) * 0.5 }, mo = zip(st.outL, st.outR).map { ($0 + $1) * 0.5 }
        mi.withUnsafeBufferPointer { eqc_spectrum($0.baseAddress, Int32($0.count), audio.sampleRate, &si, 48, 20, 20000) }
        mo.withUnsafeBufferPointer { eqc_spectrum($0.baseAddress, Int32($0.count), audio.sampleRate, &so, 48, 20, 20000) }
        // 0.26.2 profilo cuffia e bande non sono scelte sue: si tolgono dal conto
        let fq: [Double] = (0..<48).map { 20 * pow(1000.0, (Double($0) + 0.5) / 48) }
        var own = [Double](repeating: 0, count: 48)
        eqc_group_response(audio.dsp, Int32(EQC_GROUP_EQ), fq, &own, 48)
        func band(_ lo: Double, _ hi: Double) -> Double {
            var s = 0.0, c = 0.0
            for i in 0..<48 {
                let f = 20 * pow(1000.0, (Double(i) + 0.5) / 48)
                if f >= lo && f < hi && si[i] > -90 { s += Double(so[i] - si[i]) - own[i]; c += 1 }
            }
            return c > 0 ? s / c : 0
        }
        let midD = band(250, 4000)
        let bassNow = band(20, 250) - midD, trebNow = band(4000, 16000) - midD
        supBass = supBass == nil ? bassNow : supBass! * 0.7 + bassNow * 0.3
        supTreb = supTreb == nil ? trebNow : supTreb! * 0.7 + trebNow * 0.3
        let lost = supRecentLoss()

        // il DAC: si misura solo quando cambiano le sue impostazioni
        let ds = DACPanel.shared.dacSetting()
        let key = "\(ds.on) \(ds.filter) \(ds.converter) \(ds.amount) \(ds.world) \(ds.shape) \(ds.dither) \(ds.bits) \(ds.stage) \(ds.afilter) \(ds.character) \(Int(audio.sampleRate))"
        if ds.on != 0 && key != dacReportKey && !dacReportBusy {
            dacReportBusy = true
            let fs = audio.sampleRate
            DispatchQueue.global(qos: .utility).async { [weak self] in
                var set = ds, rep = eqc_dac_report()
                let ok = eqc_dac_analyze(fs, &set, &rep)
                DispatchQueue.main.async { guard let self = self else { return }; self.dacReportBusy = false; if ok != 0 { self.dacReport = rep; self.dacReportKey = key } }
            }
        }

        var items: [(Int, String, String)] = []
        var verdict: [String: Int] = [:]
        func say(_ s: String, _ lv0: Int, _ t0: String) {
            let who = sup.active(s) ? "Supervisore" : "tuo"
            var lv = lv0, t = t0
            if sup.active(s) && supRamping.contains(s) && (lv == 2 || lv == -1) { lv = 9; t = "sto ancora regolando, lo giudico quando arriva (" + t0 + ")" }
            items.append((lv, s, t + " [\(who)\(supAge(s))]")); verdict[s] = lv
        }
        let pc = { (v: Double) -> String in String(format: v < 0.1 ? "%.2f" : "%.1f", v).replacingOccurrences(of: ".", with: ",") + "%" }
        // DAC
        if supModuleOn("DAC") {
            if dacReportKey == key {
                let v = DACJudge.judge(dacReport, filter: Int(ds.filter), stage: Int(ds.stage))
                let worst = v.max { $0.level < $1.level }
                let lv = worst?.level ?? 0
                say("DAC", lv, DACJudge.overall(dacReport, filter: Int(ds.filter), stage: Int(ds.stage), char: Int(ds.character)) + (lv > 0 ? " Da guardare: " + (worst?.text ?? "") : String(format: " THD %@, jitter %.0f ps.", DACJudge.pct(dacReport.thd_pct), dacReport.jt_ps)))
            } else { say("DAC", 9, "lo sto misurando…") }
        }
        // Timbro
        if supModuleOn("Timbro") {
            let c = d.double(forKey: "timColore"), a = d.double(forKey: "timAria"), sc = d.double(forKey: "timScena"), at = d.double(forKey: "timAttacco")
            // 0.20.1 di nuovo severo: sopra 0,3% di suoni aggiunti l'Attacco scende
            if at > 0.05 && added > 0.3 && tirSet["timAttacco"] == nil && pariSet.isEmpty && !supRamping.contains("Timbro") {   // 0.18.2 l'Attacco non deve sporcare i colpi
                say("Timbro", 2, commaNum(String(format: "Attacco %.1f e suoni aggiunti al %.2f%%: i colpi si sporcano.", at, added)) + (sup.active("Timbro") ? " Lo abbasso." : ""))
                if sup.active("Timbro"), Date().timeIntervalSince(supCorrAt["Attacco"] ?? .distantPast) > 30 {
                    let nd = (supDose["Attacco"] ?? 1) * 0.7
                    supDose["Attacco"] = nd; supCorrAt["Attacco"] = Date()
                    sup.log(nd < 0.5 ? "Attacco: sporca ancora, lo spengo per questo genere" : "Attacco: sporca i colpi, meno \(Int(((1 - nd) * 100).rounded()))% rispetto al previsto")
                }
            } else if at > 0.05 { say("Timbro", 0, commaNum(added < 0 ? String(format: "Attacco %.1f: colpi e pizzicati più netti.", at) : String(format: "Attacco %.1f: colpi e pizzicati più netti, puliti (suoni aggiunti %.2f%%).", at, added))) }
            if c > 1.5 { say("Timbro", 2, String(format: "Colore %.1f: troppa seconda armonica, i medi si impastano.", c)) }
            else if sc > 1.6 { say("Timbro", 2, String(format: "Scena %.1f: troppo larga, la voce si allontana e il centro si svuota.", sc)) }
            else if a > 1.5 { say("Timbro", 1, String(format: "Aria %.1f: rischio fruscio sulle sibilanti.", a)) }
            else if c + a + abs(sc - 1) < 0.4 { say("Timbro", -1, "quasi non si sente: va bene se vuoi il disco com'è.") }
            else { say("Timbro", 0, String(format: "colore %.1f, aria %.1f, scena %.1f: un tocco, non si nota come effetto.", c, a, sc)) }
        }
        // Armoniche
        if supModuleOn("Armoniche") {
            let amt = d.double(forKey: "harmAmount"), t = ["", "pari", "dispari", "miste"][min(3, d.integer(forKey: "harmType"))]
            let p = amt * 0.5
            if supChosen("Armoniche") { say("Armoniche", 0, "\(t) al \(pc(p)): è la dose che hai scelto tu, non la tocco.") }
            else if amt > 1.2 { say("Armoniche", 2, "\(t) al \(pc(p)): si sentono come effetto, il suono si ispessisce.") }
            else if amt < 0.3 { say("Armoniche", -1, "\(t) al \(pc(p)): sotto la soglia, non cambiano niente.") }
            else { say("Armoniche", 0, "\(t) al \(pc(p)): calore senza sporco.") }
        }
        // Nastro
        if supModuleOn("Nastro") {
            let dr = d.double(forKey: "tapeDrive")
            if lost >= 1.5 { say("Nastro", 2, String(format: "la dinamica scende di %.1f dB: comprime.", lost)) }
            else if dr > 1.5 { say("Nastro", 2, String(format: "saturazione %.1f: troppo, i picchi si arrotondano.", dr)) }
            else if dr < 0.3 { say("Nastro", -1, "saturazione minima: resta solo la curva del nastro.") }
            else { say("Nastro", 0, String(format: "saturazione %.1f: rotondo, dinamica intatta.", dr)) }
        }
        // Palette
        if supModuleOn("Palette") {
            let v = (0..<6).map { d.double(forKey: "pal\($0)") }
            let mx = v.map { abs($0) }.max() ?? 0, sum = v.map { abs($0) }.reduce(0, +)
            let names = ["profondità", "corpo", "calore", "presenza", "definizione", "aria"]
            let big = v.indices.max { abs(v[$0]) < abs(v[$1]) } ?? 0
            if mx > 4 { say("Palette", 2, String(format: "%@ %+.1f dB: correzione forte, cambia il disco più del necessario.", names[big], v[big])) }
            else if sum < 0.5 { say("Palette", -1, "quasi piatta: il disco è già equilibrato o ci pensano i filtri.") }
            else { say("Palette", 0, String(format: "%@ %+.1f dB e piccoli ritocchi: corregge senza snaturare.", names[big], v[big])) }
        }
        // Analogico
        if supModuleOn("Analogico") {
            let lb = d.double(forKey: "pulLowBoost"), hb = d.double(forKey: "pulHighBoost"), bb = abs(d.double(forKey: "baxBass")), bt = abs(d.double(forKey: "baxTreble"))
            if max(lb, hb) > 4 || max(bb, bt) > 3 { say("Analogico", 2, "Pultec o Baxandall spinti: diventano un effetto.") }
            else if max(lb, hb, bb, bt) < 0.3 { say("Analogico", -1, "tocchi troppo piccoli per sentirli.") }
            else { say("Analogico", 0, String(format: "Pultec bassi %.1f, alti %.1f: gobba e aria leggere.", lb, hb)) }
        }
        // Filtri del Consigliere
        if supModuleOn("Filtri") {
            let act = advActive
            let worst = act.filter { $0.hasGain }.max { abs($0.gain) < abs($1.gain) }
            let mx = abs(worst?.gain ?? 0)
            let list = act.map { advFilterLine($0) }.joined(separator: "; ")
            if let w = worst, mx > 6, mx <= supFilterCap + 0.05 { say("Filtri", 1, "correzione forte, " + advFilterLine(w) + ". Tutti: " + list + ".") }
            else if let w = worst, mx > supFilterCap + 0.05 { say("Filtri", 2, advFilterLine(w) + ": troppo, il disco forse è così di suo." + (sup.active("Filtri") ? " Lo riporto entro " + commaNum(String(format: "%.1f", supFilterCap)) + " dB." : "") + " Tutti: " + list + ".") }
            else if mx < 0.5 { say("Filtri", -1, "correzioni minime: il disco è già equilibrato. " + list) }
            else if act.contains(where: { $0.hasGain && $0.gain < -0.4 && $0.freq >= 2000 }) && (r.dev["air"] ?? 0) < -3 { say("Filtri", 1, "taglia gli alti, ma adesso il brano li ha già spenti. " + list + ".") }   // 0.47.2
            else { say("Filtri", 0, list + ".") }
        }
        // DSP
        if supModuleOn("DSP") { say("DSP", 0, Array(Set(advOwned).union(autoDspNames)).sorted().joined(separator: ", ") + ": scelti per questo brano, dose " + AutoDSP.doses[autoDose].lowercased() + ".") }
        if items.isEmpty { items.append((9, "Niente", "il Supervisore non ha acceso niente: il suono è quello che hai regolato tu.")) }

        // insieme: suoni aggiunti, equilibrio, dinamica
        var parts: [String] = []
        var bad = 0
        if added >= 0 {
            if added < 0.1 { parts.append("pulito (suoni aggiunti \(pc(added)))") }
            else if added < 1 { parts.append("colore leggero (suoni aggiunti \(pc(added)), non si sentono come sporco)") }
            else if supModuleOn("Armoniche"), supChosen("Armoniche"), added <= d.double(forKey: "harmAmount") * 0.75 + 0.3 {   // 0.46.2 e' la dose scelta da lui: non e' un difetto. Se c'e' molto di piu', viene da altro e si dice
                parts.append("colore scelto da te (suoni aggiunti \(pc(added)), quasi tutti dalle tue armoniche)")
            }
            else { parts.append("troppe aggiunte (\(pc(added))): si sente sporco"); bad += 1 }
        }
        // 0.18.1 bassi e alti giudicati insieme al disco: alzare i bassi di un disco che ne ha pochi e' giusto, gonfiarli a uno che ne ha gia' e' troppo
        let b = supBass ?? 0, t = supTreb ?? 0
        let dB = r.dev["bass"] ?? 0, dA = r.dev["air"] ?? 0
        func disc(_ d: Double, _ what: String) -> String { d < -12 ? "in questo brano quasi non ci sono \(what)" : abs(d) < 1.5 ? "il disco ha \(what) nella norma" : String(format: d < 0 ? "il disco ha %@ sotto il tipico (%+.1f dB)" : "il disco ha già %@ sopra il tipico (%+.1f dB)", what, d) }
        if b >= 1 {
            let over = b > 3 && (dB > -1.5 || dB < -12), comp = dB <= -1.5 && dB >= -12 && b <= -dB + 1.5
            parts.append(String(format: "bassi più pieni (%+.1f dB): ", b) + disc(dB, "bassi") + (comp ? ", quindi giusto" : over ? ", quindi troppo" : b > -dB + 1.5 && dB < 0 ? ", un po' più del necessario" : ""))
            if over { bad += 1 }
        } else if b <= -1 {
            let over = b < -3 && dB < 1.5
            parts.append(String(format: "bassi più asciutti (%+.1f dB): ", b) + disc(dB, "bassi") + (dB >= 1.5 ? ", quindi giusto" : over ? ", quindi troppo magri" : ""))
            if over { bad += 1 }
        }
        if t >= 1 {
            let over = t > 3 && dA > -1.5, comp = dA <= -1.5 && t <= -dA + 1.5
            parts.append(String(format: "più aria (%+.1f dB): ", t) + disc(dA, "alti") + (comp ? ", quindi giusto" : over ? ", quindi troppo: rischio fatica" : ""))
            if over { bad += 1 }
        } else if t <= -1 {
            let over = t < -3 && dA < 1.5
            parts.append(String(format: "alti più dolci (%+.1f dB): ", t) + disc(dA, "alti") + (dA >= 1.5 ? ", quindi giusto" : over ? ", quindi spenti" : ""))
            if over { bad += 1 }
        }
        if lost >= 1.5 { parts.append(String(format: "dinamica giù di %.1f dB: comprime", lost)); bad += 1 } else { parts.append("dinamica intatta") }
        let exaggerated = verdict.filter { $0.value == 2 }.count
        let verdictAll = bad == 0 && exaggerated == 0 ? "va bene così." : exaggerated > 0 ? "c'è qualcosa che esagera, vedi sotto." : "da correggere."
        let overall = commaNum(parts.joined(separator: ", ") + ": " + verdictAll)
        sup.showReport(items.map { ($0.0, $0.1, commaNum($0.2)) }, overall: overall)

        // si corregge da solo, solo dove decide lui
        for (s, lv) in verdict where lv == 2 && sup.active(s) && !supChosen(s) && ["Timbro", "Armoniche", "Nastro", "Analogico"].contains(s) {
            let last = supCorrAt[s] ?? .distantPast
            guard Date().timeIntervalSince(last) > 30 else { continue }
            var floor = 0.4
            if s == "Armoniche", let pa = Optional(Supervisor.plan(max(0, supScene)).harmAmount), pa > 0 { floor = min(1, 0.35 / pa) }   // 0.18.1 mai sotto lo 0,17%: sotto non serve a niente
            let nd = max(floor, (supDose[s] ?? 1) * 0.75)
            if nd < (supDose[s] ?? 1) - 0.01 { supDose[s] = nd; supCorrAt[s] = Date(); sup.log("\(s): " + (nd > 0.8 ? "un po' troppo, meno " : "troppo, meno ") + "\(Int(((1 - nd) * 100).rounded()))% rispetto al previsto") }
        }
    }

    /// 0.44.1 un sapore scelto da te (armoniche pari, Tiranno): il giudizio non lo corregge, e non dice di averlo fatto
    func supChosen(_ s: String) -> Bool { tirSet.merging(pariSet) { $1 }.keys.contains { supScenario(ofKey: $0) == s } }
    /// i numeri con la virgola (3.5 -> 3,5), il resto com'e'
    func commaNum(_ s: String) -> String {
        guard let re = try? NSRegularExpression(pattern: "(\\d)\\.(\\d)") else { return s }
        let a = re.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "$1,$2")
        guard let neg = try? NSRegularExpression(pattern: "-(\\d)") else { return a }
        return neg.stringByReplacingMatches(in: a, range: NSRange(a.startIndex..., in: a), withTemplate: "−$1")
    }
}
