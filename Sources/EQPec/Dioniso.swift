// 0.45.0 Dioniso, il dio dell'eccesso: esagera tutto, in tre gradi. E' uno strato sopra al suono di adesso: non scrive niente nelle bande, nella cuffia,
// nei sapori e nei preset; spento, torna tutto identico. All'apertura e' sempre spento. Volume pari e limitatore restano: senza, si sentirebbe solo forte e rotto.
import AppKit
import EQCore

struct DioGrade {
    let name: String, words: String
    let low: Double, high: Double, voice: Double                              // dB: scaffale a 110 Hz, scaffale a 8,5 kHz, campana a 3 kHz
    let warm: Double, punch: Double, air: Double, stage: Double               // Timbro
    let harm: Double, order: Int32, fall: Double, tape: Double                // armoniche pari e nastro
    static let all: [DioGrade] = [
        DioGrade(name: "Allegro", words: "più bassi, più aria, colpi più netti", low: 4, high: 3, voice: 1, warm: 0, punch: 1.2, air: 0.4, stage: 1.3, harm: 3, order: 6, fall: 5, tape: 0),
        DioGrade(name: "Ebbro", words: "bassi grossi, armoniche al 4%, scena larga", low: 7, high: 5, voice: 1.5, warm: 0.5, punch: 2.2, air: 0.8, stage: 1.7, harm: 4, order: 8, fall: 4, tape: 0.8),
        DioGrade(name: "Baccanale", words: "tutto al massimo, senza misura", low: 10, high: 7, voice: 2, warm: 1.2, punch: 3.5, air: 1.4, stage: 2.2, harm: 4, order: 8, fall: 2, tape: 1.6)]
    static func at(_ g: Int) -> DioGrade? { g >= 1 && g <= all.count ? all[g - 1] : nil }
    func over(_ t: inout eqc_timbre) {
        if t.on == 0 { t = eqc_timbre() }
        t.on = 1
        t.colore = max(t.colore, warm); t.attacco = max(t.attacco, punch); t.aria = max(t.aria, air); t.scena = max(t.scena, stage)
    }
    func over(_ a: inout eqc_analog) {
        a.harm_type = 1; a.harm_band = 0; a.harm_amount = max(a.harm_amount, harm); a.harm_order = order; a.harm_decay = fall
        if tape > 0 { a.tape_drive = a.tape_on != 0 ? max(a.tape_drive, tape) : tape; a.tape_on = 1 }
    }
    var filters: [Filter] {
        [Filter(type: "lowshelf", freq: 110, gain: low, q: 0.7), Filter(type: "highshelf", freq: 8500, gain: high, q: 0.7), Filter(type: "peaking", freq: 3000, gain: voice, q: 0.8)]
    }
}

extension AppController {
    var dio: DioGrade? { gara.on ? nil : DioGrade.at(DACPanel.shared.dioGrade) }
    var dioFilters: [Filter] { dio?.filters ?? [] }
    /// ogni clic un grado in piu'; dopo l'ultimo si spegne
    func dionisoPressed() {
        guard powered else { flash("Prima accendi EQPec"); return }
        if leaveOriginal() && dio != nil { frontRefresh(); return }
        garaEnd(restore: true)
        let next = (DACPanel.shared.dioGrade + 1) % (DioGrade.all.count + 1)
        if DACPanel.shared.dioGrade == 0 {   // 0.45.5 all'accensione: proposta e benestare
            dioNow = nil
            if dioAuto {
                let (list, why) = dioPropose()
                let a = NSAlert()
                a.messageText = "Dioniso propone: " + list.joined(separator: ", ")
                a.informativeText = "Perché " + why + ". Li accendo solo con il tuo sì."
                for t in ["Va bene", "Scelgo io", "Senza DSP", "Annulla"] { a.addButton(withTitle: t) }
                switch a.runModal() {
                case .alertFirstButtonReturn: dioNow = list
                case .alertSecondButtonReturn:
                    d.set(false, forKey: "dioAuto"); d.set(list, forKey: "dioDsp")
                    dionisoSet(next); dioMenu(); return
                case .alertThirdButtonReturn: dioNow = []
                default: frontRefresh(); return
                }
            }
        }
        dionisoSet(next)
    }
    func dionisoSet(_ g: Int) {
        guard g != DACPanel.shared.dioGrade else { return }
        if DACPanel.shared.dioGrade == 0 { dioBase = cur.level }
        dioChange { DACPanel.shared.dioGrade = g; DACPanel.shared.supSet([:]) }   // riapplica il Timbro e le armoniche con o senza lo strato
        if g == 0 { dioNow = nil }
        if g == 0 { cur.level = min(cur.level, max(dioBase, parLevel(cur) ?? dioBase)) }          // spegnendo, mai piu' forte di prima
        d.set(g == 0 ? 0 : dioBase - cur.level, forKey: "dioDelta")                               // se Tales si chiude con Dioniso acceso, il Livello torna giusto
        pkAt0 = 0
        applySetup(); refreshCurve(); saveState()
        if let x = dio {
            let extra: String = dioDspNames.isEmpty ? "" : ", più " + dioDspNames.joined(separator: ", ")
            diaryEvent("Dioniso, " + x.name + ": " + x.words + extra, who: "Tu")
            flash("Dioniso, " + x.name + extra + ". Freccina sul tasto: scegli i DSP")
        } else {
            diaryEvent("Dioniso spento", who: "Tu")
            flash("Dioniso spento: è tornato il tuo suono")
        }
        frontRefresh()
    }
    func dionisoKey() {
        let k = frontPanel.keyDio, x = dio
        k.on = x != nil && !bypass
        let s: String = x?.name ?? "esagera"
        if k.subtitle != s { k.subtitle = s; k.needsDisplay = true }
        let t: String = "Dioniso: esagera tutto, sopra al suono che hai adesso. Ogni clic un grado in più: Allegro, Ebbro, Baccanale, poi si spegne. Clic sulla freccina in alto a destra: scegli tu quali DSP accende. Il volume resta pari, e quando lo spegni torna tutto come prima." + Antichi.tip(Antichi.keys["Dioniso"])
        if k.toolTip != t { k.toolTip = t }
    }
}

/// 0.45.3 i DSP che Dioniso puo' accendere: li sceglie chi ascolta. Tre dosi, una per grado; se una funzione e' gia' accesa vince la dose piu' alta.
/// Il compressore non c'e': provato, toglie proprio i colpi che Dioniso esagera.
struct DioDSP {
    let name: String, help: String
    let put: (inout DSPSetup, Int) -> Void
    static let first = ["Ambiente", "Riverbero", "Respiro"]
    private static func most(_ on: Bool, _ v: Double, _ to: Double) -> Double { on ? max(v, to) : to }
    static let all: [DioDSP] = [
        DioDSP(name: "Bassi+", help: "bassi più profondi", put: { s, g in s.bplus = most(s.bplusOn, s.bplus, [0.4, 0.7, 1.0][g]); s.bplusOn = true }),
        DioDSP(name: "Punch", help: "colpi più netti (si sente poco)", put: { s, g in s.punch = most(s.punchOn, s.punch, [0.4, 0.7, 1.0][g]); s.punchOn = true }),
        DioDSP(name: "Calore", help: "come una valvola", put: { s, g in s.warmDb = most(s.warmOn, s.warmDb, [3.0, 6.0, 10.0][g]); s.warmOn = true }),
        DioDSP(name: "Saturazione", help: "più ricca (si sente poco)", put: { s, g in s.sat = most(s.satOn, s.sat, [0.4, 0.7, 1.0][g]); s.satOn = true }),
        DioDSP(name: "Brillantezza", help: "alti più vivi", put: { s, g in s.exc = most(s.excOn, s.exc, [0.3, 0.6, 1.0][g]); s.excOn = true }),
        DioDSP(name: "Aria", help: "alti più aperti", put: { s, g in s.air = most(s.airOn, s.air, [0.4, 0.7, 1.0][g]); s.airOn = true }),
        DioDSP(name: "Voce", help: "voci in avanti", put: { s, g in s.voiceDb = most(s.voiceOn, s.voiceDb, [2.0, 4.0, 6.0][g]); s.voiceOn = true }),
        DioDSP(name: "Respiro", help: "tutto più grande", put: { s, g in s.respSize = most(s.respOn, s.respSize, [0.5, 0.75, 1.0][g]); s.respOn = true }),
        DioDSP(name: "Ampiezza", help: "più largo", put: { s, g in s.width = most(s.widthOn, s.width, [1.2, 1.45, 1.8][g]); s.widthOn = true }),
        DioDSP(name: "Ambiente", help: "una stanza intorno", put: { s, g in s.amb = most(s.ambOn, s.amb, [0.5, 0.75, 1.0][g]); s.ambOn = true }),
        DioDSP(name: "Riverbero", help: "una sala", put: { s, g in if !s.revOn { s.revRoom = [1, 2, 2][g] }; s.rev = most(s.revOn, s.rev, [0.5, 0.75, 1.0][g]); s.revOn = true }),
        DioDSP(name: "Crossfeed", help: "in cuffia come con le casse", put: { s, g in s.xfeedLevel = s.xfeedOn ? max(s.xfeedLevel, g) : g; s.xfeedOn = true })
    ]
}

extension AppController {
    var dioPicks: [String] { dioNow ?? (d.array(forKey: "dioDsp") as? [String]) ?? DioDSP.first }
    /// Dioniso propone da se' e chiede il benestare; diventa false quando le spunte le metti tu
    var dioAuto: Bool { d.object(forKey: "dioAuto") as? Bool ?? true }
    /// la proposta per questo brano: genere, poi quello che la misura dice di bassi e alti
    func dioPropose() -> ([String], String) {
        let r = advResult
        var sc = supScene
        if sc < 0 && r.ready { sc = Advisor.sceneNames.firstIndex(of: r.scene) ?? 0 }
        sc = max(0, min(10, sc))
        let table: [[String]] = [
            ["Ambiente", "Riverbero", "Respiro"],          // non riconosciuto
            ["Ambiente", "Bassi+", "Ampiezza"],            // rock
            ["Ambiente", "Bassi+", "Brillantezza"],        // pop
            ["Ambiente", "Bassi+", "Ampiezza"],            // metal
            ["Ambiente", "Bassi+", "Ampiezza"],            // hip-hop
            ["Ambiente", "Bassi+", "Ampiezza"],            // elettronica
            ["Ambiente", "Riverbero", "Calore"],           // jazz
            ["Ambiente", "Riverbero", "Respiro"],          // classica
            ["Ambiente", "Calore", "Brillantezza"],        // acustica
            ["Voce"],                                      // parlato
            ["Ambiente", "Riverbero", "Bassi+"]]           // cinema
        var l = table[sc]
        var why: String = sc == 0 ? "il genere non lo so ancora, intanto ti do la sala" : "è " + Advisor.sceneNames[sc]
        if sc != Advisor.voiceScene && r.ready {
            if (r.dev["bass"] ?? 0) > 3 && l.contains("Bassi+") { l.removeAll { $0 == "Bassi+" }; why += ", i bassi ci sono già" }
            if (r.dev["air"] ?? 0) < -3 { l.append("Aria"); why += ", gli alti sono un po' spenti" }
            let tp = profileTaste()   // 0.48.2 il profilo cuffia li alza gia': niente Aria e Brillantezza in piu'
            if tp.a >= 2 || tp.s >= 2, l.contains(where: { $0 == "Brillantezza" || $0 == "Aria" }) { l.removeAll { $0 == "Brillantezza" || $0 == "Aria" }; why += String(format: ", il profilo cuffia alza già gli alti di %.0f dB", max(tp.a, tp.s)) }
        }
        return (DioDSP.all.map { $0.name }.filter { l.contains($0) }, why)
    }
    /// quelli accesi adesso da Dioniso
    var dioDspNames: [String] {
        guard dio != nil else { return [] }
        let p = dioPicks
        return DioDSP.all.map { $0.name }.filter { p.contains($0) }
    }
    /// le funzioni tue piu' quelle di Dioniso: solo per il motore, le tue restano come sono
    func dioDsp(_ s0: DSPSetup) -> DSPSetup {
        let s = autoDspPut(s0)   // 0.47.0 prima quelli scelti da Demiurgo e Supervisore
        guard dio != nil else { return s }
        var o = s
        let p = dioPicks, g = max(0, min(2, DACPanel.shared.dioGrade - 1))
        for x in DioDSP.all where p.contains(x.name) { x.put(&o, g) }
        return o
    }
    /// quanto suona forte la musica degli ultimi secondi con tutto quello che c'e' adesso, a questo Livello (limitatore escluso); nil = niente musica
    private func dioMusic(_ level: Double) -> Double? {
        let n = min(garaL.count, garaR.count), fs = audio.sampleRate
        guard n >= 16384, fs >= 8000, let e = eqc_create(fs) else { return nil }
        defer { eqc_destroy(e) }
        eqc_set_limiter(e, 0, 0)
        garaSet(e, cur)
        eqc_set_presence(e, cur.dsp.presOn ? cur.dsp.presDb : 0)
        eqc_set_level(e, level)
        var q = DSPData.engine(dioDsp(cur.dsp), macVolume: macVolume)
        q.ceiling_db = 99; q.prot_on = 0; q.agc_on = 0; q.conv_on = 0
        eqc_set_dsp(e, &q)
        var t = DACPanel.shared.timbreSetting(), a = DACPanel.shared.analogSetting()
        eqc_set_timbre(e, &t); eqc_set_analog(e, &a)
        let v = eqc_music_db(e, fs, garaL, garaR, Int32(n))
        return v > -90 ? v : nil
    }
    /// un cambio di Dioniso a volume pari: si misura la musica prima e dopo, tutto compreso.
    /// Armoniche e valvole cambiano col Livello, per questo la misura si ripete al Livello trovato.
    func dioChange(_ body: () -> Void) {
        let old = cur.level, before: Double = garaLoud(cur), m0 = dioMusic(old)
        body()
        dioExtra = 0
        let plain: Double = garaLoud(cur)
        var lev = old + before - plain
        if dio != nil || !autoDspNames.isEmpty, let a = m0 {
            for _ in 0..<3 {
                guard let b = dioMusic(lev) else { break }
                lev = max(-24, min(10, lev + a - b))
                if abs(a - b) < 0.1 { break }
            }
            dioExtra = max(-12, min(12, before + old - lev - plain))
        }
        if garaSpec.reduce(0, +) > 0 { cur.level = max(-24, min(10, lev)); d.set(cur.level, forKey: "userLevel") }
    }
    func dioMenu() {
        let m = NSMenu(), p = dioPicks
        let h = NSMenuItem(title: "DSP che Dioniso accende", action: nil, keyEquivalent: ""); h.isEnabled = false; m.addItem(h)
        for (k, x) in DioDSP.all.enumerated() {
            let i = NSMenuItem(title: x.name + ": " + x.help, action: #selector(dioPicked(_:)), keyEquivalent: "")
            i.target = self; i.tag = k; i.state = p.contains(x.name) ? .on : .off; i.indentationLevel = 1; m.addItem(i)
        }
        m.addItem(.separator())
        let au = NSMenuItem(title: "Proponi tu, e chiedimi", action: #selector(dioPicked(_:)), keyEquivalent: "")
        au.target = self; au.tag = 102; au.state = dioAuto ? .on : .off; m.addItem(au)
        for (k, t) in [(100, "Tutti"), (101, "Nessuno")] {
            let i = NSMenuItem(title: t, action: #selector(dioPicked(_:)), keyEquivalent: ""); i.target = self; i.tag = k; m.addItem(i)
        }
        m.popUp(positioning: nil, at: NSPoint(x: 0, y: 0), in: frontPanel.keyDio)
    }
    @objc func dioPicked(_ i: NSMenuItem) {
        if i.tag == 102 {
            d.set(!dioAuto, forKey: "dioAuto")
            flash(dioAuto ? "Dioniso: alla prossima accensione propone lui e ti chiede" : "Dioniso: usa le tue spunte, senza chiedere")
            return
        }
        var p = dioPicks
        if i.tag == 100 { p = DioDSP.all.map { $0.name } }
        else if i.tag == 101 { p = [] }
        else if i.tag >= 0 && i.tag < DioDSP.all.count {
            let n = DioDSP.all[i.tag].name
            if let at = p.firstIndex(of: n) { p.remove(at: at) } else { p.append(n) }
        }
        let live = dio != nil
        let keep = { () -> Void in self.d.set(false, forKey: "dioAuto"); self.d.set(p, forKey: "dioDsp"); self.dioNow = nil }   // hai scelto tu
        if live { dioChange(keep) } else { keep() }
        let names: [String] = DioDSP.all.map { $0.name }.filter { p.contains($0) }
        let list: String = names.isEmpty ? "nessun DSP" : names.joined(separator: ", ")
        if live {
            d.set(dioBase - cur.level, forKey: "dioDelta")
            pkAt0 = 0; applySetup(); refreshCurve(); saveState()
            diaryEvent("Dioniso accende: " + list, who: "Tu")
        }
        flash("Dioniso: " + list + (live ? "" : ". Si sentono quando lo accendi"))
        frontRefresh()
        DispatchQueue.main.async { [weak self] in self?.dioMenu() }               // il menu si riapre: se ne scelgono quanti si vuole, clic fuori per finire
    }
}
