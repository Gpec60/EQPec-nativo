// 0.47.0 DSP automatici: Demiurgo e Supervisore scelgono da soli i DSP, una volta per brano, dal genere e da quello che misurano.
// E' uno strato come Dioniso: non scrive niente nelle funzioni messe a mano. Mai compressore, loudness o livello automatico.
import AppKit
import EQCore

struct AutoDSP {
    static let doses = ["Spenti", "Poca", "Media", "Tanta"]
    /// quelli che puo' usare, con le tre dosi
    /// 0.49.8 Calore non c'e' piu': satura tutta la musica (misurato: 2,7-5,5% e contrabbasso che sporca il sax). Resta a mano e in Dioniso
    static let table: [(String, [Double])] = [
        ("Ambiente", [0.35, 0.5, 0.75]), ("Riverbero", [0.25, 0.4, 0.65]), ("Respiro", [0.2, 0.35, 0.55]), ("Ampiezza", [1.1, 1.2, 1.35]),
        ("Bassi+", [0.25, 0.4, 0.7]), ("Brillantezza", [0.2, 0.3, 0.5]), ("Aria", [0.25, 0.4, 0.7]), ("Voce", [1.5, 2.5, 4.0])]
    /// per genere, nell'ordine di Advisor.sceneNames
    static let scenes: [[String]] = [
        [],                                                  // non riconosciuto: niente
        ["Ambiente", "Bassi+", "Ampiezza"],                  // rock
        ["Ambiente", "Bassi+", "Brillantezza"],              // pop
        ["Bassi+", "Ampiezza"],                              // metal
        ["Bassi+", "Ampiezza"],                              // hip-hop
        ["Bassi+", "Ampiezza", "Brillantezza"],              // elettronica
        ["Ambiente", "Riverbero"],                           // jazz
        ["Ambiente", "Riverbero", "Respiro"],                // classica
        ["Ambiente", "Aria"],                                // acustica
        ["Voce"],                                            // parlato
        ["Ambiente", "Riverbero", "Bassi+", "Ampiezza"]]     // cinema
    static func put(_ name: String, _ v: Double, _ s: inout DSPSetup) {
        func most(_ on: Bool, _ old: Double) -> Double { on ? max(old, v) : v }
        switch name {
        case "Ambiente": s.amb = most(s.ambOn, s.amb); s.ambOn = true
        case "Riverbero": if !s.revOn { s.revRoom = 1 }; s.rev = most(s.revOn, s.rev); s.revOn = true
        case "Respiro": s.respSize = most(s.respOn, s.respSize); s.respOn = true
        case "Ampiezza": s.width = most(s.widthOn, s.width); s.widthOn = true
        case "Bassi+": s.bplus = most(s.bplusOn, s.bplus); s.bplusOn = true
        case "Brillantezza": s.exc = most(s.excOn, s.exc); s.excOn = true
        case "Aria": s.air = most(s.airOn, s.air); s.airOn = true
        case "Voce": s.voiceDb = most(s.voiceOn, s.voiceDb); s.voiceOn = true
        default: break
        }
    }
}

extension AppController {
    /// 0 spenti, 1 poca, 2 media, 3 tanta
    var autoDose: Int { max(0, min(3, d.object(forKey: "autoDspDose") as? Int ?? 2)) }
    var autoDspOn: Bool { sup.on && sup.active("DSP") && autoDose > 0 && !gara.on }
    /// quelli in funzione adesso
    var autoDspNames: [String] { autoDspOn ? (d.stringArray(forKey: "autoDspNow") ?? []).filter { n in AutoDSP.table.contains { $0.0 == n } } : [] }
    /// permesso: le caselle «puo' usare» per quelle che ci sono, la freccina del Demiurgo per tutte
    func autoAllowed(_ n: String) -> Bool { !advExcluded.contains(n) && !(d.stringArray(forKey: "autoDspNo") ?? []).contains(n) }
    func autoDspPut(_ s: DSPSetup) -> DSPSetup {
        let names = autoDspNames
        guard !names.isEmpty else { return s }
        var o = s
        for (n, v) in AutoDSP.table where names.contains(n) { AutoDSP.put(n, v[autoDose - 1], &o) }
        return o
    }
    func autoDspWant(_ sc: Int, _ r: Advisor.Result) -> ([String], String) {
        guard sc >= 0 && sc < AutoDSP.scenes.count, !supUncertain, supBackoff < 3 else { return ([], "genere non sicuro o dinamica in calo: niente") }
        var l = AutoDSP.scenes[sc]
        var why: String = Advisor.sceneNames[sc]
        let b: Double = r.dev["bass"] ?? 0, a: Double = r.dev["air"] ?? 0, s: Double = r.dev["sib"] ?? 0
        if b > 3 { l.removeAll { $0 == "Bassi+" || $0 == "Calore" }; why += ", i bassi ci sono già" }
        if b < -12 { l.removeAll { $0 == "Bassi+" }; why += ", quasi senza strumenti gravi" }
        if a > 3 || s > 3 { l.removeAll { $0 == "Brillantezza" || $0 == "Aria" }; why += ", gli alti sono già vivi" }
        let tp = profileTaste()   // 0.48.2 il tuo profilo cuffia li alza gia': non si somma
        if tp.a >= 2 || tp.s >= 2, l.contains(where: { $0 == "Brillantezza" || $0 == "Aria" }) { l.removeAll { $0 == "Brillantezza" || $0 == "Aria" }; why += String(format: ", il profilo cuffia alza già gli alti di %.0f dB", max(tp.a, tp.s)) }
        return (l.filter { autoAllowed($0) }, why)
    }
    /// dal Supervisore ogni 5 secondi: decide una volta per brano, dopo 20 secondi di musica sentita; intanto resta com'era
    func autoDspTick(_ r: Advisor.Result) {
        guard autoDspOn, supScene >= 0, advisor.heard >= 20 else { return }
        let key: String = nowPlaying + "|\(supScene)|\(supBackoff >= 3)"
        guard key != autoDspKey else { return }
        autoDspKey = key
        let (list, why) = autoDspWant(supScene, r)
        autoDspSet(list, why)
    }
    func autoDspSet(_ list: [String], _ why: String) {
        guard Set(list) != Set(autoDspNames) else { return }
        let l0 = cur.level
        dioChange { d.set(list, forKey: "autoDspNow") }   // a volume pari
        Log.write(String(format: "DSP automatici %@: Livello %.2f -> %.2f dB (compensa %.2f)", list.joined(separator: ","), l0, cur.level, -dioExtra))   // 0.48.1
        autoDspApply()
        let t: String = "DSP scelti da solo: " + (list.isEmpty ? "nessuno" : list.joined(separator: ", ")) + " (" + why + ")"
        sup.log(t); diaryEvent(t, who: demiurgo ? "Demiurgo" : "Supervisore")
    }
    /// il Supervisore si spegne o il DSP torna fisso: gli effetti escono e il Livello, che li compensava, scende con loro
    func autoDspGone() {
        guard !(d.stringArray(forKey: "autoDspNow") ?? []).isEmpty else { return }
        let ex: Double = autoDose > 0 ? min(0, d.double(forKey: "autoDspExtra")) : 0
        d.set([String](), forKey: "autoDspNow"); d.set(0.0, forKey: "autoDspExtra"); autoDspReset()
        if dio != nil { dioBase = max(-24, dioBase + ex) }
        else {
            dioExtra = 0
            cur.level = max(-24, cur.level + ex); d.set(cur.level, forKey: "userLevel")
        }
        pkAt0 = 0
        applySetup(); saveState()
    }
    private func autoDspApply() {
        if dio == nil { d.set(autoDspNames.isEmpty ? 0 : dioExtra, forKey: "autoDspExtra") }
        if dio != nil { d.set(dioBase - cur.level, forKey: "dioDelta") }
        pkAt0 = 0
        applySetup(); refreshCurve(); saveState(); showAdvisorDSP(); frontRefresh()
    }
    /// si riparte da zero (Supervisore appena acceso, permessi cambiati)
    func autoDspReset() { autoDspKey = "\u{1}" }

    // ---- freccina sul tasto Demiurgo ----
    func autoDspMenu() {
        let m = NSMenu()
        func head(_ t: String) { let h = NSMenuItem(title: t, action: nil, keyEquivalent: ""); h.isEnabled = false; m.addItem(h) }
        head("DSP scelti da soli (Demiurgo e Supervisore)")
        for (k, t) in AutoDSP.doses.enumerated() {
            let i = NSMenuItem(title: k == 0 ? t : "Dose: " + t.lowercased(), action: #selector(autoDspPicked(_:)), keyEquivalent: "")
            i.target = self; i.tag = 200 + k; i.state = autoDose == k ? .on : .off; i.indentationLevel = 1; m.addItem(i)
        }
        m.addItem(.separator())
        head("Può usare")
        for (k, x) in AutoDSP.table.enumerated() {
            let i = NSMenuItem(title: x.0, action: #selector(autoDspPicked(_:)), keyEquivalent: "")
            i.target = self; i.tag = k; i.state = autoAllowed(x.0) ? .on : .off; i.indentationLevel = 1; m.addItem(i)
        }
        m.addItem(.separator())
        let now = autoDspNames
        head(!sup.on ? "Accendi Demiurgo o Supervisore per usarli" : !sup.active("DSP") ? "Nel Supervisore metti DSP su «Decide lui»" : now.isEmpty ? "Adesso: nessuno" : "Adesso: " + now.joined(separator: ", "))
        m.popUp(positioning: nil, at: NSPoint(x: 0, y: 0), in: frontPanel.keyAll)
    }
    @objc func autoDspPicked(_ i: NSMenuItem) {
        if i.tag >= 200 {
            let k = i.tag - 200
            dioChange { d.set(k, forKey: "autoDspDose") }
            autoDspApply()
            flash(k == 0 ? "DSP automatici spenti" : "DSP automatici: dose " + AutoDSP.doses[k].lowercased())
        } else if i.tag >= 0 && i.tag < AutoDSP.table.count {
            let n: String = AutoDSP.table[i.tag].0, on = !autoAllowed(n)
            var no = d.stringArray(forKey: "autoDspNo") ?? []
            no.removeAll { $0 == n }
            if !on { no.append(n) }
            d.set(no, forKey: "autoDspNo")
            if on && advExcluded.contains(n) { advisorAllow(n, true) }
            flash(n + (on ? ": può usarlo" : ": non lo usa più"))
        }
        // subito, se il brano e' gia' stato deciso
        if autoDspOn, supScene >= 0, advisor.heard >= 20 { autoDspReset(); autoDspTick(advResult) }
    }
}
