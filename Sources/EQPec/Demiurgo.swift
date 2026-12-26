// 0.27.0 Demiurgo: un tasto solo, EQPec gestisce tutto (Supervisore con tutti gli scenari, DAC, filtro, Livello) e spegne quello che era rimasto acceso a mano.
// Restano fuori: la cuffia, le bande messe a mano e il volume del Mac. Spento, torna tutto com'era.
import AppKit

extension AppController {
    var demiurgo: Bool { d.bool(forKey: "demiurgo") }
    // ---- 0.29.0 chi fa cosa: un comando solo per compito, scelto brano per brano ----
    /// 0.36.3 Tiranno: il Demiurgo com'e', piu' voci e corde un passo avanti (vedi tirFront). Vale solo col Demiurgo acceso
    var tiranno: Bool { demiurgo && d.bool(forKey: "tiranno") }
    /// 0.35.0 Demiurgo da solo: fedele. Corregge la cuffia e i difetti veri del disco, e basta
    var demiClean: Bool { demiurgo }
    /// 0.36.3 l'unico compito del Tiranno: +2 dB larghi attorno a 2 kHz, sopra a tutto il resto
    var tirFront: [Filter] { tiranno && !gara.on && d.dictionary(forKey: "tirFlavor") == nil ? [Filter(type: "peaking", freq: 2000, gain: 2, q: 0.6)] : [] }
    /// 0.37.0 i sapori che hanno vinto la gara: se ci sono, il Tiranno sono loro
    var tirSet: [String: Any] {
        guard tiranno, !gara.on, let v = d.dictionary(forKey: "tirFlavor") else { return [:] }
        var o: [String: Any] = [:]
        for (k, x) in v {
            let t = Supervisor.typed(k, x)
            if !tirFull, Self.tirScaled.contains(k), let a = t as? Double { o[k] = a / 2 } else { o[k] = t }
        }
        return o
    }
    /// 0.39.0 a confronto veloce vince chi brilla di piu', ma a lungo stanca: di serie i sapori valgono la meta' di quelli della gara
    var tirFull: Bool { d.bool(forKey: "tirFull") }
    static let tirScaled: Set<String> = ["timColore", "timAttacco", "timAria", "timScena", "harmAmount", "pulLowBoost", "pulHighBoost"]
    @objc func toggleTirFull(_ m: NSMenuItem) {
        d.set(!tirFull, forKey: "tirFull"); m.state = tirFull ? .on : .off
        if tiranno { DACPanel.shared.supSet(Self.saporiBase.merging(tirSet) { $1 }.merging(pariSet) { $1 }) }
        flash(tirFull ? "Tiranno a dose piena, come nella gara" : "Tiranno a mezza dose")
        frontRefresh()
    }
    var tirNames: String { d.dictionary(forKey: "tirFlavor") == nil ? "" : (d.stringArray(forKey: "tirNames") ?? []).joined(separator: ", ") }
    func demiHas(_ tone: String) -> Bool { demiurgo && demiTone == tone }
    var demiColorTim: Bool { demiurgo && demiColor == "Timbro" }
    var demiAirTim: Bool { demiurgo && demiAir }
    /// una volta per brano, dopo 20 secondi di ascolto; intanto resta la scelta di prima
    func demiDecide(_ r: Advisor.Result) {
        guard demiurgo, sup.on, r.ready, r.confident, audio.running, powered, !bypass else { return }
        if nowPlaying != demiKey { demiKey = nowPlaying; demiAt = Date(); demiScene = -1 }
        guard supScene >= 0, Date().timeIntervalSince(demiAt) > 20 else { return }
        guard demiScene < 0 || (nowPlaying.isEmpty && demiScene != supScene) else { return }
        demiScene = supScene
        var b = r.dev["bass"] ?? 0
        let p = r.dev["pres"] ?? 0, s = r.dev["sib"] ?? 0, a = r.dev["air"] ?? 0
        if b < -12 { b = 0 }   // gli strumenti gravi non ci sono: non e' un difetto
        let worst = max(abs(b), max(abs(p), abs(a)))
        var tone = "Filtri", why = "parlato, servono correzioni precise"
        if supScene != Advisor.voiceScene {
            if abs(b) < 3 && abs(p) < 3 && abs(a) < 4 && s < 3 { tone = "Niente"; why = "il disco è già a posto, non lo tocco" }
            else if s > 4 || abs(p) > 5 || worst > 8 { why = "il difetto è forte, serve precisione" }
            else { tone = "Palette"; why = "il difetto è largo e moderato, basta un ritocco morbido" }
        }
        let color = "Nessuno", air = false   // 0.35.0 niente sapori
        if tone != demiTone { aiGoal = [:]; aiCand = [:] }
        demiTone = tone; demiColor = color; demiAir = air; demiWhy = why
        let line: String = "tono: \(tone) (\(why))"
        sup.log("Demiurgo, " + line)
        diaryEvent("Chi fa cosa in questo brano. " + line, who: "Demiurgo")
    }
    /// se il tono lo fa un altro, i filtri larghi vanno a zero; resta quello delle sibilanti
    func demiFilters(_ t: [UserFilter]) -> [UserFilter] {
        var o = t
        if airScene { for i in o.indices where o[i].hasGain && o[i].gain < -1.5 && o[i].freq >= 2000 && o[i].freq <= 9500 { o[i].gain = -1.5 } }   // 0.31.0
        if demiHas("Niente") { for i in o.indices where o[i].hasGain { o[i].gain = 0 }; return o }
        guard demiHas("Palette") || demiHas("Pultec") else { return o }
        for i in o.indices where i != 4 && o[i].hasGain { o[i].gain = 0 }
        return o
    }
    /// 0.31.0 musica suonata in una stanza vera: respiri, dita e sala stanno fra 2 e 9 kHz, gli automatismi li' tagliano poco
    var airScene: Bool { sup.on && [6, 7, 8, 10].contains(supScene) }
    @objc func toggleAirHP(_ m: NSMenuItem) {
        d.set(!airHP, forKey: airKey); m.state = airHP ? .on : .off
        applyParam(); refreshCurve()
        flash(airHP ? "Cuffia: più aria, i tagli fra 2,5 e 9,5 kHz valgono un terzo" : "Cuffia: correzione piena")
    }
    /// scritta di una manopola a zero nella pagina Colore
    func demiZero(_ key: String) -> String? {
        guard demiurgo, sup.on else { return nil }
        if key.hasPrefix("pal") || key.hasPrefix("bax") {
            guard sup.mode(key.hasPrefix("pal") ? "Palette" : "Analogico") == .auto else { return nil }
            if demiTone == "Niente" || demiTone == (key.hasPrefix("pal") ? "Palette" : "Pultec") { return "non serve" }
            return demiTone == "Filtri" ? "ci pensano i Filtri" : demiTone == "Palette" ? "ci pensa la Palette" : "ci pensa il Pultec"
        }
        if (key.hasPrefix("tim") && sup.mode("Timbro") == .auto) || (key == "harmAmount" && sup.mode("Armoniche") == .auto) || (key.hasPrefix("tape") && sup.mode("Nastro") == .auto) { return key == "timAttacco" || key == "timAria" ? "solo col Tiranno" : "non serve" }
        return nil
    }
    @objc func tirannoPressed() {
        garaEnd(restore: true)
        if tiranno {
            d.set(false, forKey: "tiranno")
            if !tirNames.isEmpty { DACPanel.shared.supSet(Self.saporiBase.merging(pariSet) { $1 }) }
            diaryEvent("Tiranno spento", who: "Tu")
            flash(tirNames.isEmpty ? "Tiranno spento: voci e corde tornano al loro posto" : "Tiranno spento: via i sapori")
        } else {
            if !demiurgo { demiurgoPressed() }
            d.set(true, forKey: "tiranno")
            let t = tirSet
            if !t.isEmpty { DACPanel.shared.supSet(Self.saporiBase.merging(t) { $1 }.merging(pariSet) { $1 }) }
            let what: String = t.isEmpty ? "voci e corde un passo avanti" : tirNames
            diaryEvent("Tiranno acceso: " + what, who: "Tu")
            flash("Tiranno acceso: " + what + ". Il volume si pareggia da solo in un minuto")
        }
        pkAt0 = 0   // la curva cambia: i picchi si rimisurano
        applySetup(); refreshCurve(); saveState(); frontRefresh()
    }
    /// quello che nel frattempo hai ripreso tu
    func demiurgoYours() -> [String] {
        guard sup.on else { return ["il Supervisore (è spento)"] }
        var r: [String] = Supervisor.scenarios.filter { sup.mode($0) != .auto }
        if !DACPanel.shared.filterAuto { r.append("filtro del DAC") }
        if !anaAuto { r.append("Livello") }
        return r
    }
    /// spento -> acceso; acceso con qualcosa di tuo -> se lo riprende; acceso del tutto -> spento
    @objc func demiurgoPressed() {
        garaEnd(restore: true)
        if demiurgo && demiurgoYours().isEmpty { demiurgoOff() }
        else if demiurgo { demiurgoTake(); flash("Demiurgo: ho ripreso tutto io") }
        else { demiurgoSave(); demiurgoTake(); flash("Demiurgo acceso: gestisco tutto io. Ascolto e decido entro 30 secondi. Premi ancora per spegnerlo") }
        frontRefresh()
    }
    /// 0.36.4 cambio di memoria: ognuna si riprende il suo Demiurgo, il suo Tiranno e il suo Supervisore.
    /// Il Supervisore si spegne nella memoria che lasci e si riaccende in quella che prendi: cosi' non mescola le due.
    func slotModes(_ k: Int) {
        let old = slotOf
        d.set(["demi": demiurgo, "tir": tiranno, "sup": sup.on], forKey: "slotMode\(old)")
        let want = k == old ? nil : d.dictionary(forKey: "slotMode\(k)") as? [String: Bool]
        slotOf = k
        let wDemi = want?["demi"] ?? demiurgo, wTir = want?["tir"] ?? tiranno, wSup = want?["sup"] ?? sup.on
        guard wDemi != demiurgo else {
            if !demiurgo && wSup != sup.on {
                if sup.on { sup.setMaster(false); supSwitched(false) }
                slotSwap(k)
                if wSup { sup.setMaster(true); supSwitched(true) }
            } else {
                let had = cur
                slotSwap(k)
                if demiurgo { demiTidy(had); applySetup(); saveState() }   // 0.41.0
            }
            if demiurgo && wTir != tiranno { d.set(wTir, forKey: "tiranno"); pkAt0 = 0; applySetup() }
            frontRefresh(); return
        }
        if demiurgo {   // di la' il Demiurgo e' spento
            let keep = cur
            demiurgoOff()
            if sup.on { sup.setMaster(false); supSwitched(false) }
            cur = keep   // la memoria che lasci resta com'era col Demiurgo: spegnerlo rimetterebbe il Livello e il limitatore di prima
            slotSwap(k)
            if wSup { sup.setMaster(true); supSwitched(true) }
        } else {        // di la' il Demiurgo e' acceso
            let was = sup.on
            if was { sup.setMaster(false); supSwitched(false) }
            slotSwap(k)
            let level = cur.level
            demiurgoSave()
            if var b = d.dictionary(forKey: "demiurgoBackup") { b["sup"] = was; d.set(b, forKey: "demiurgoBackup") }
            demiurgoTake()
            cur.level = level; d.set(level, forKey: "userLevel")   // il Livello a cui era gia' arrivato
            if wTir { d.set(true, forKey: "tiranno") }
            applySetup(); saveState()
        }
        refreshCurve(); frontRefresh()
    }
    private func demiurgoSave() {
        let was = sup.on
        if was { sup.setMaster(false); supSwitched(false) }   // prima le tue regolazioni di base, poi la fotografia
        pushUndo()
        var b: [String: Any] = ["sup": was, "auto": anaAuto, "user": d.double(forKey: "userLevel"), "loud": loudOn, "genre": d.integer(forKey: "genrePreset")]
        for s in Supervisor.scenarios { b["mode_" + s] = sup.mode(s).rawValue }
        if let f = d.object(forKey: "filtAuto") as? Bool { b["filt"] = f }
        if let e = try? JSONEncoder().encode(cur) { b["cur"] = e }
        d.set(b, forKey: "demiurgoBackup"); d.set(true, forKey: "demiurgo"); d.set(false, forKey: "tiranno")
        demiTone = "Niente"; demiColor = "Nessuno"; demiAir = false; demiWhy = ""; pkAt0 = 0; demiKey = "\u{1}"; demiScene = -1
        diaryEvent("Demiurgo acceso: gestisce tutto EQPec", who: "Tu")
    }
    private func demiurgoTake() {
        if sup.on { sup.setMaster(false); supSwitched(false) }
        loudAutoOff(); hpMute = false
        cur.dsp.allOff()                                  // le funzioni rimaste accese a mano: quelle che servono le riaccende lui
        // 0.40.4 subito al volume dell'originale (prima partiva piano e saliva in un minuto); se i picchi non ci stanno scende lui
        cur.level = parLevel(cur) ?? min(cur.level, -2); pkAt0 = 0; levelHand = false
        d.set(cur.level, forKey: "userLevel")
        for s in Supervisor.scenarios { sup.setMode(s, .auto) }
        d.set(true, forKey: "filtAuto"); d.set(0, forKey: "genrePreset")
        applySetup(); refreshCurve(); saveState()
        if !anaAuto { analysisPanel.autoCheck.state = .on; analysisPanel.onAuto?(true) }
        sup.setMaster(true); supSwitched(true)
    }
    /// 0.41.0 una volta sola: le versioni prima, a Demiurgo spento, lasciavano accese funzioni vecchie e il Livello basso
    func cleanOnce() {
        guard d.object(forKey: "pulizia041") == nil else { return }
        guard active == 0 else { return }   // la memoria B non si tocca: li' ci sono scelte tue
        d.set(true, forKey: "pulizia041")
        let had = cur.dsp.onNames
        pushUndo()
        if !demiurgo {
            if sup.on { sup.setMaster(false); supSwitched(false) }
            DACPanel.shared.supSet(Self.saporiBase.merging(["timOn": false]) { $1 })
            cur.advisor = []; cur.advFrom = ""
        }
        cur.dsp.allOff(); loudAutoOff()
        applySetup(); saveState()
        parWait = true
        Log.write("pulizia: spente " + (had.isEmpty ? "nessuna" : had.joined(separator: ", ")))
        diaryEvent("Pulizia dopo l'aggiornamento: spente le funzioni rimaste accese (" + (had.isEmpty ? "nessuna" : had.joined(separator: ", ")) + ")", who: "EQPec")
    }
    private func demiurgoOff() {
        let b = d.dictionary(forKey: "demiurgoBackup") ?? [:]
        // 0.40.3 spento vuol dire spento: restano la cuffia, le tue bande e il volume. Prima tornavano accese le funzioni di prima (Brillantezza, Bassi+, Loudness, Supervisore) e restavano i sapori
        let had = cur
        if sup.on { sup.setMaster(false); supSwitched(false) }
        cur = had
        cur.dsp.allOff(); cur.advisor = []; cur.advFrom = ""
        loudAutoOff()
        DACPanel.shared.supSet(Self.saporiBase.merging(["timOn": false]) { $1 })
        cur.level = parLevel(cur) ?? had.level; levelHand = false; pkAt0 = 0
        for s in Supervisor.scenarios { if let m = b["mode_" + s] as? Int, let v = SupMode(rawValue: m) { sup.setMode(s, v) } }
        if let f = b["filt"] as? Bool { d.set(f, forKey: "filtAuto") } else { d.removeObject(forKey: "filtAuto") }
        d.set(cur.level, forKey: "userLevel")
        d.set(b["genre"] as? Int ?? 0, forKey: "genrePreset")
        applySetup(); refreshCurve(); saveState()
        d.set(false, forKey: "demiurgo"); d.set(false, forKey: "tiranno")
        diaryEvent("Demiurgo spento: restano cuffia, bande e volume", who: "Tu")
        flash("Demiurgo spento: restano solo la cuffia e le tue bande")
    }
    func demiurgoShow() {
        let k = frontPanel.keyAll, on = demiurgo, y = on ? demiurgoYours() : []
        let lamp = y.isEmpty ? Front.blue : Front.amber
        if k.lamp != lamp { k.lamp = lamp; k.needsDisplay = true }
        k.on = on && !bypass
        let t: String
        if !on { t = "Demiurgo: fedele. Corregge la cuffia e i difetti veri del disco, porta il volume pari a quello del Mac senza comprimere, e se il disco è a posto non lo tocca. Il Tiranno porta i musicisti più avanti." }
        else if y.isEmpty { t = "Demiurgo acceso: gestisce tutto EQPec. Premi per spegnerlo: restano solo la cuffia e le tue bande." }
        else { t = "Demiurgo acceso, ma questi li hai ripresi tu: " + y.joined(separator: ", ") + ". Premi per ridarglieli." }
        let t2: String = t + " Freccina in alto a destra: i DSP che sceglie da solo."
        if k.toolTip != t2 { k.toolTip = t2 }
        let q = frontPanel.keyTir, tt = tiranno
        q.on = tt && !bypass
        let names: String = tirNames
        var u: String
        if tt { u = "Tiranno acceso: " + (names.isEmpty ? "musicisti più avanti" : names) + ". Premi per tornare al Demiurgo." }
        else if names.isEmpty { u = "Tiranno: porta voci e corde un passo avanti (2 dB attorno a 2 kHz). Il resto lo fa il Demiurgo, che si accende con lui." }
        else { u = "Tiranno: i sapori che hai scelto alla cieca (" + names + "), sopra al Demiurgo, che si accende con lui." }
        u += Antichi.tip(Antichi.keys["Tiranno"])
        if q.toolTip != u { q.toolTip = u }
    }
}
