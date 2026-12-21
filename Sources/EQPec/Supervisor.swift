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
    var dacOn = true, dacFilter = 1, dacAfilter = 1, dacStage = 0, dacChar = 0
    var harmType = 0, harmAmount = 0.0, harmBand = 0
    var tapeOn = false, tapeDrive = 0.0, tapeSpeed = 1
    var timOn = true, colore = 0.3, aria = 0.5, scena = 1.0
    var why = ""
}

final class Supervisor: NSObject, NSWindowDelegate {
    static let shared = Supervisor()
    static let scenarios = ["Filtri", "DSP", "DAC", "Timbro", "Armoniche", "Palette", "Nastro"]
    static let modeNames = ["Spento fisso", "Decide lui", "Acceso, dosa lui", "Acceso fisso"]
    static let scenarioNotes = ["Filtri": "i 5 filtri del Consigliere (bassi, medi, alti, sibilanti)",
                                "DSP": "le funzioni DSP pulite (mai compressore, loudness, livello automatico)",
                                "DAC": "tipo di filtro digitale, stadio d'uscita, carattere",
                                "Timbro": "colore, aria e scena",
                                "Armoniche": "pari o dispari, quante e dove",
                                "Palette": "i 6 controlli larghi, corregge il disco",
                                "Nastro": "saturazione dolce del nastro"]
    private let d = UserDefaults.standard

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
            p.dacFilter = 4; p.dacChar = 2; p.harmType = 2; p.harmAmount = 0.6; p.harmBand = 2
            p.tapeOn = true; p.tapeDrive = 0.8; p.tapeSpeed = 0; p.colore = 0.3; p.aria = 0.5; p.scena = 1.0
            p.why = "rock: attacchi netti (fase minima, presenza), un filo di grinta sui medi, nastro leggero"
        case 2:   // Pop
            p.colore = 0.3; p.aria = 0.8; p.scena = 1.0
            p.why = "pop: DAC pulito, un po' di aria, niente colore in più"
        case 3:   // Metal
            p.dacFilter = 4; p.dacChar = 3; p.colore = 0; p.aria = 0.3; p.scena = 0.8
            p.why = "metal: già denso e duro, DAC morbido, niente armoniche né nastro"
        case 4:   // Hip-hop / R&B
            p.dacFilter = 4; p.harmType = 1; p.harmAmount = 0.8; p.harmBand = 1; p.colore = 0.3; p.aria = 0.5
            p.why = "hip-hop: bassi più pieni con armoniche pari solo sotto 250 Hz"
        case 5:   // Elettronica
            p.dacFilter = 2; p.dacAfilter = 2; p.colore = 0; p.aria = 0.8; p.scena = 1.5
            p.why = "elettronica: filtro lungo (alti precisi), scena larga, niente colore"
        case 6:   // Jazz / Blues
            p.dacFilter = 2; p.dacStage = 3; p.dacChar = 1; p.harmType = 1; p.harmAmount = 0.8
            p.tapeOn = true; p.tapeDrive = 0.6; p.tapeSpeed = 0; p.colore = 0.8; p.aria = 0.5; p.scena = 1.2
            p.why = "jazz: calore (valvola, armoniche pari), nastro 15 ips leggero, scena un po' più ampia"
        case 7:   // Classica
            p.dacFilter = 2; p.harmType = 1; p.harmAmount = 0.4; p.colore = 0.3; p.aria = 0.5; p.scena = 1.5
            p.why = "classica: filtro lungo, sala ampia, un velo di armoniche pari"
        case 8:   // Acustica / Folk
            p.dacFilter = 6; p.dacStage = 2; p.dacChar = 1; p.harmType = 1; p.harmAmount = 0.6; p.harmBand = 2
            p.tapeOn = true; p.tapeDrive = 0.5; p.tapeSpeed = 1; p.colore = 0.6; p.aria = 0.6; p.scena = 1.2
            p.why = "acustica: legno e corde (NOS, classe A), armoniche pari sui medi, nastro 30 ips"
        case 9:   // Voce / Podcast
            p.dacOn = false; p.dacFilter = 0; p.dacAfilter = 0; p.timOn = false; p.colore = 0; p.aria = 0; p.scena = 0.3
            p.why = "parlato: niente colore, voce chiara"
        case 10:  // Cinema
            p.dacFilter = 2; p.colore = 0; p.aria = 0.5; p.scena = 1.8
            p.why = "cinema: scena molto larga, filtro lungo"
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
    private var lines: [String] = []

    func show(beside main: NSWindow) {
        if let w = window, w.isVisible, w.isKeyWindow { w.orderOut(nil); return }
        if window == nil { build(beside: main) }
        window?.makeKeyAndOrderFront(nil)
    }

    private func build(beside main: NSWindow) {
        let w: CGFloat = 430, h: CGFloat = 600
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: w, height: h), styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        p.title = "Supervisore"
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = false
        p.isFloatingPanel = false
        p.appearance = NSAppearance(named: .darkAqua)
        p.delegate = self
        guard let c = p.contentView else { return }
        func place(_ v: NSView, _ x: CGFloat, _ top: CGFloat, _ width: CGFloat, _ height: CGFloat) {
            v.frame = NSRect(x: x, y: h - top - height, width: width, height: height); c.addSubview(v)
        }
        master.target = self; master.action = #selector(masterClicked)
        master.state = on ? .on : .off
        master.font = NSFont.boldSystemFont(ofSize: 13)
        place(master, 16, 14, w - 32, 22)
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
            let n = NSTextField(labelWithString: Self.scenarioNotes[s] ?? "")
            n.font = NSFont.systemFont(ofSize: 10); n.textColor = .secondaryLabelColor; n.lineBreakMode = .byTruncatingTail
            n.toolTip = Self.scenarioNotes[s]
            place(n, 274, top + 6, w - 290, 16)
            pops[s] = b
            top += 32
        }
        let leg = NSTextField(wrappingLabelWithString: "Spento fisso: resta spento. Decide lui: lo accende, lo spegne e lo regola. Acceso, dosa lui: sempre acceso, lui decide quanto. Acceso fisso: resta come lo regoli tu. Se muovi tu un controllo, quello scenario passa ad Acceso fisso.")
        leg.font = NSFont.systemFont(ofSize: 10); leg.textColor = .secondaryLabelColor
        place(leg, 16, top + 2, w - 32, 44)
        top += 52
        hears.font = NSFont.systemFont(ofSize: 12, weight: .medium); hears.textColor = .systemBlue
        place(hears, 16, top, w - 32, 34); top += 36
        doing.font = NSFont.systemFont(ofSize: 11); doing.textColor = .labelColor
        place(doing, 16, top, w - 32, 48); top += 52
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
    func log(_ s: String) {
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
        lines.insert(f.string(from: Date()) + "  " + s, at: 0)
        if lines.count > 60 { lines.removeLast() }
        logView.string = lines.joined(separator: "\n")
        Log.write("supervisore: " + s)
    }
}

// ---------- il lavoro, dentro EQPec ----------
extension AppController {
    static let supKeys = ["dacOn", "dacFilter", "dacAfilter", "dacStage", "dacChar", "dacType", "timOn", "timColore", "timAttacco", "timAria", "timScena",
                          "harmType", "harmAmount", "harmBand", "harmOrder", "tapeOn", "tapeDrive", "tapeSpeed",
                          "pal0", "pal1", "pal2", "pal3", "pal4", "pal5", "aiTimbre", "advisorAuto", "advisorDSP", "advAll"]
    /// funzioni DSP che il Supervisore non accende mai: comprimono o cambiano il volume
    static let supNoDSP: Set<String> = ["Compressore", "Livello intelligente", "Loudness", "Anti-distorsione", "Punch", "EQ dinamico", "De-esser"]

    var sup: Supervisor { Supervisor.shared }
    var supPaletteActive: Bool { sup.active("Palette") }
    var supDSPActive: Bool { sup.active("DSP") }

    func supSetup() {
        sup.onSwitch = { [weak self] v in self?.supSwitched(v) }
        sup.onMode = { [weak self] s, m in self?.supModeChanged(s, m, quiet: false) }
        DACPanel.shared.onUserTouch = { [weak self] key in self?.supUserTouched(key) }
        sup.status(hears: "In ascolto…", doing: "")
    }

    @objc func showSupervisor() { sup.show(beside: window) }

    func supScenario(ofKey k: String) -> String? {
        if k.hasPrefix("dac") { return "DAC" }
        if k.hasPrefix("tim") { return "Timbro" }
        if k.hasPrefix("harm") { return "Armoniche" }
        if k.hasPrefix("tape") { return "Nastro" }
        if k.hasPrefix("pal") { return "Palette" }
        return nil
    }
    /// hai mosso tu un controllo della finestra DAC e Timbro: quello scenario e' tuo
    func supUserTouched(_ key: String) {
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
            for s in Supervisor.scenarios { supModeChanged(s, sup.mode(s), quiet: true) }
            sup.log("acceso: " + Supervisor.scenarios.map { "\($0) \(Supervisor.modeNames[sup.mode($0).rawValue].lowercased())" }.joined(separator: " · "))
            flash("Supervisore acceso: ascolta e decide fra qualche secondo")
        } else {
            supRestore()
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
            if m == .off { if advDSP { advisorSetDSP(false) } }
            else if m == .fixed { if advDSP { d.set(false, forKey: "advisorDSP"); advOwned = []; advBackup = nil; saveAdvOwned(); showAdvisorDSP() } }
            else { if !advAll { d.set(true, forKey: "advAll") }; if !advDSP { advisorSetDSP(true) } }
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
        guard supTicks % 10 == 0 else { return }
        guard audio.running, powered, !bypass else { sup.status(hears: bypass ? "Bypass: fermo" : "Fermo: niente musica", doing: ""); return }
        guard r.ready, r.confident else { sup.status(hears: "In ascolto… (" + (r.why.isEmpty ? "riconosco il genere" : r.why) + ")", doing: ""); return }
        // genere: cambia solo se la stima resta uguale per 15 s
        let sc = Advisor.sceneNames.firstIndex(of: r.scene) ?? 0
        if sc == supCand { supCandN += 1 } else { supCand = sc; supCandN = 1 }
        if supScene < 0 || (sc != supScene && supCandN >= 3) {
            supScene = sc; supBackoff = 0
            sup.log("sento \(Advisor.sceneNames[sc]) → " + Supervisor.plan(sc).why)
        }
        // dinamica: se EQPec schiaccia, il Supervisore si ritira un passo alla volta
        let lost = supRecentLoss()
        if lost >= 2.0 && supTicks - supBackoffAt >= 60 {
            if supBackoff < 3 {
                supBackoff += 1; supBackoffAt = supTicks
                sup.log(String(format: "la dinamica scende di %.1f dB: ", lost) + ["", "tolgo il nastro", "tolgo armoniche e colore", "tolgo le funzioni DSP"][supBackoff])
            } else if limRed > 1 {
                supBackoffAt = supTicks
                sup.log(String(format: "comprime il limitatore (%.1f dB): abbassa LIVELLO di 2-3 dB (il volume non lo tocco)", limRed))
                flash("Supervisore: il limitatore comprime, abbassa LIVELLO di 2-3 dB")
            }
        }
        var plan = Supervisor.plan(supScene)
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
            flag("dacOn", mDac == .dose ? true : plan.dacOn)
            pick("dacFilter", plan.dacFilter); pick("dacAfilter", plan.dacAfilter); pick("dacStage", plan.dacStage); pick("dacChar", plan.dacChar)
        }
        // Timbro (l'Attacco resta a zero: rendeva duri i colpi)
        let mTim = sup.mode("Timbro")
        if mTim == .auto || mTim == .dose {
            let dose = mTim == .dose && !plan.timOn
            flag("timOn", mTim == .dose ? true : plan.timOn)
            ramp("timColore", dose ? 0.2 : plan.colore, 0.1); ramp("timAria", dose ? 0.3 : plan.aria, 0.1)
            ramp("timScena", dose ? 0.8 : plan.scena, 0.1); ramp("timAttacco", 0, 0.1)
        }
        // Armoniche: per cambiare tipo prima scendono a zero
        let mHarm = sup.mode("Armoniche")
        if mHarm == .auto || mHarm == .dose {
            var type = plan.harmType, amt = plan.harmAmount, band = plan.harmBand
            if mHarm == .dose && type == 0 { type = 1; amt = 0.3; band = 0 }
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
            let isOn = d.bool(forKey: "tapeOn")
            if tOn {
                if !isOn { set["tapeOn"] = true; set["tapeDrive"] = 0.2 }
                else { ramp("tapeDrive", drive, 0.1) }
                pick("tapeSpeed", speed)
            } else if isOn {
                if d.double(forKey: "tapeDrive") > 0.25 { ramp("tapeDrive", 0.2, 0.1) } else { set["tapeOn"] = false }
            }
        }
        if !set.isEmpty { DACPanel.shared.supSet(set) }

        // cosa sta facendo, in parole
        var parts: [String] = []
        func m(_ s: String) -> SupMode { sup.mode(s) }
        if m("DAC") != .off && d.bool(forKey: "dacOn") {
            let fl = ["breve", "WTA 2048", "WTA 8192", "sinc", "fase minima", "lento", "NOS"][max(0, min(6, d.integer(forKey: "dacFilter")))]
            let st = ["", ", op-amp", ", transistor A", ", valvola", ", trasformatore"][max(0, min(4, d.integer(forKey: "dacStage")))]
            let ch = ["", ", caldo", ", incisivo", ", morbido"][max(0, min(3, d.integer(forKey: "dacChar")))]
            parts.append("DAC " + fl + st + ch)
        } else { parts.append("DAC spento") }
        if d.bool(forKey: "timOn") { parts.append(String(format: "Timbro colore %.1f aria %.1f scena %.1f", d.double(forKey: "timColore"), d.double(forKey: "timAria"), d.double(forKey: "timScena"))) }
        let ht = d.integer(forKey: "harmType")
        if ht > 0 { parts.append(String(format: "Armoniche %@ %.1f", ["", "pari", "dispari", "miste"][min(3, ht)], d.double(forKey: "harmAmount"))) }
        if d.bool(forKey: "tapeOn") { parts.append(String(format: "Nastro %@ %.1f", d.integer(forKey: "tapeSpeed") == 0 ? "15 ips" : "30 ips", d.double(forKey: "tapeDrive"))) }
        if advAuto { parts.append("Filtri del Consigliere " + advTotal()) }
        if advDSP && !advOwned.isEmpty { parts.append("DSP: " + advOwned.sorted().joined(separator: ", ")) }
        let dyn = drIn > 0 ? String(format: " · dinamica: %@", lost >= 2.0 ? String(format: "scende %.1f dB", lost) : "intatta") : ""
        sup.status(hears: "Sento: \(Advisor.sceneNames[supScene]) (\(r.why.isEmpty ? "dal suono" : r.why))" + dyn,
                   doing: parts.joined(separator: " · ").replacingOccurrences(of: ".", with: ","))
        supRefreshButton()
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
