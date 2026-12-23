// 0.27.0 Demiurgo: un tasto solo, EQPec gestisce tutto (Supervisore con tutti gli scenari, DAC, filtro, Livello) e spegne quello che era rimasto acceso a mano.
// Restano fuori: la cuffia, le bande messe a mano e il volume del Mac. Spento, torna tutto com'era.
import AppKit

extension AppController {
    var demiurgo: Bool { d.bool(forKey: "demiurgo") }
    // ---- 0.29.0 chi fa cosa: un comando solo per compito, scelto brano per brano ----
    /// Tiranno: tutti lavorano, anche due volte sulla stessa cosa. Vale solo col Demiurgo acceso
    var tiranno: Bool { demiurgo && d.bool(forKey: "tiranno") }
    func demiHas(_ tone: String) -> Bool { demiurgo && !tiranno && demiTone == tone }
    var demiColorTim: Bool { demiurgo && !tiranno && demiColor == "Timbro" }
    var demiAirTim: Bool { demiurgo && !tiranno && demiAir }
    /// una volta per brano, dopo 20 secondi di ascolto; intanto resta la scelta di prima
    func demiDecide(_ r: Advisor.Result) {
        guard demiurgo, sup.on, r.ready, r.confident, audio.running, powered, !bypass else { return }
        if nowPlaying != demiKey { demiKey = nowPlaying; demiAt = Date(); demiScene = -1 }
        guard supScene >= 0, Date().timeIntervalSince(demiAt) > 20 else { return }
        guard demiScene < 0 || (nowPlaying.isEmpty && demiScene != supScene) else { return }
        demiScene = supScene
        let plan = Supervisor.plan(supScene)
        var b = r.dev["bass"] ?? 0
        let p = r.dev["pres"] ?? 0, s = r.dev["sib"] ?? 0, a = r.dev["air"] ?? 0
        if b < -12 { b = 0 }   // gli strumenti gravi non ci sono: non e' un difetto
        let analog = plan.pulLowBoost > 0 || plan.pulHighBoost > 0 || plan.baxBass != 0 || plan.baxTreble != 0
        let worst = max(abs(b), max(abs(p), abs(a)))
        var tone = "Filtri", why = "genere incerto o parlato, servono correzioni precise"
        if supScene > 0 && supScene != Advisor.voiceScene {
            if s > 4 || abs(p) > 5 || worst > 8 { why = "il difetto è forte, serve precisione" }
            else if analog && abs(b) < 2.5 && abs(p) < 2.5 && abs(a) < 3.5 { tone = "Pultec"; why = "il brano è già equilibrato, basta un tocco" }
            else { tone = "Palette"; why = "il difetto è largo e moderato, basta un ritocco morbido" }
        }
        // colore: strumenti acustici e caldi al Timbro; altrimenti le Armoniche, se il genere le vuole
        let color = plan.colore > 0 && (plan.harmType == 0 || plan.colore >= 0.6) ? "Timbro" : "Armoniche"
        // aria: di norma la fa chi fa il tono; col Pultec che lascia stare gli alti, il Timbro
        let air = tone == "Pultec" && plan.pulHighBoost == 0 && plan.baxTreble == 0 && a < 1.5 && s < 2
        if tone != demiTone { aiGoal = [:]; aiCand = [:] }
        demiTone = tone; demiColor = color; demiAir = air; demiWhy = why
        if tiranno { return }
        let col: String = plan.colore == 0 && plan.harmType == 0 ? "nessun colore" : "colore: " + color
        let tail: String = air ? ", aria: Timbro" : ""
        let line: String = "tono: \(tone) (\(why)), \(col)\(tail)"
        sup.log("Demiurgo, " + line)
        diaryEvent("Chi fa cosa in questo brano. " + line, who: "Demiurgo")
    }
    /// se il tono lo fa un altro, i filtri larghi vanno a zero; resta quello delle sibilanti
    func demiFilters(_ t: [UserFilter]) -> [UserFilter] {
        var o = t
        if airScene { for i in o.indices where o[i].hasGain && o[i].gain < -1.5 && o[i].freq >= 2000 && o[i].freq <= 9500 { o[i].gain = -1.5 } }   // 0.31.0
        guard demiHas("Palette") || demiHas("Pultec") else { return o }
        for i in o.indices where i != 4 && o[i].hasGain { o[i].gain = 0 }
        return o
    }
    /// 0.31.0 musica suonata in una stanza vera: respiri, dita e sala stanno fra 2 e 9 kHz, gli automatismi li' tagliano poco
    var airScene: Bool { sup.on && [6, 7, 8, 10].contains(supScene) }
    @objc func toggleAirHP(_ m: NSMenuItem) {
        d.set(!airHP, forKey: "airHP"); m.state = airHP ? .on : .off
        applyParam(); refreshCurve()
        flash(airHP ? "Cuffia: più aria, i tagli fra 2,5 e 9,5 kHz valgono un terzo" : "Cuffia: correzione piena")
    }
    @objc func toggleHpMute(_ m: NSMenuItem) {
        hpMute = !hpMute; m.state = hpMute ? .on : .off
        applyParam(); refreshCurve()
        flash(hpMute ? "Correzione della cuffia spenta: solo per confronto" : "Correzione della cuffia accesa")
    }
    /// scritta di una manopola a zero nella pagina Colore
    func demiZero(_ key: String) -> String? {
        guard demiurgo, sup.on else { return nil }
        if tiranno { return "non serve" }
        if key.hasPrefix("pal") || key.hasPrefix("bax") {
            guard sup.mode(key.hasPrefix("pal") ? "Palette" : "Analogico") == .auto else { return nil }
            if demiTone == (key.hasPrefix("pal") ? "Palette" : "Pultec") { return "non serve" }
            return demiTone == "Filtri" ? "ci pensano i Filtri" : demiTone == "Palette" ? "ci pensa la Palette" : "ci pensa il Pultec"
        }
        if key == "timColore" && sup.mode("Timbro") == .auto { return demiColor == "Timbro" ? "non serve" : "lo fanno le Armoniche" }
        if key == "timAria" && sup.mode("Timbro") == .auto { return demiAir ? "non serve" : demiTone == "Filtri" ? "la fanno i Filtri" : demiTone == "Palette" ? "la fa la Palette" : "la fa il Pultec" }
        if key == "harmAmount" && sup.mode("Armoniche") == .auto { return demiColor == "Timbro" ? "le fa il Colore" : "non serve" }
        return nil
    }
    @objc func tirannoPressed() {
        if tiranno {
            d.set(false, forKey: "tiranno")
            if let v = d.object(forKey: "tirannoLevel") as? Double, cur.level <= -5.9 { cur.level = v; d.set(v, forKey: "userLevel") }
            diaryEvent("Tiranno spento: un comando solo per compito", who: "Tu")
            flash("Tiranno spento: ogni lavoro torna a uno solo")
        } else {
            if !demiurgo { demiurgoPressed() }
            d.set(true, forKey: "tiranno")
            d.set(cur.level, forKey: "tirannoLevel")
            cur.level = min(cur.level, -6); d.set(cur.level, forKey: "userLevel")   // i rialzi si sommano: piu' spazio per i picchi
            diaryEvent("Tiranno acceso: lavorano tutti, anche due volte. Livello " + Front.num(cur.level) + " dB", who: "Tu")
            flash("Tiranno acceso: lavorano tutti insieme, anche due volte. Livello a " + Front.num(cur.level) + " dB per i picchi")
        }
        aiGoal = [:]; aiCand = [:]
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
        if demiurgo && demiurgoYours().isEmpty { demiurgoOff() }
        else if demiurgo { demiurgoTake(); flash("Demiurgo: ho ripreso tutto io") }
        else { demiurgoSave(); demiurgoTake(); flash("Demiurgo acceso: gestisco tutto io. Ascolto e decido entro 30 secondi. Premi ancora per tornare com'era") }
        frontRefresh()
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
        demiTone = "Filtri"; demiColor = "Armoniche"; demiAir = false; demiWhy = ""; demiKey = "\u{1}"; demiScene = -1
        diaryEvent("Demiurgo acceso: gestisce tutto EQPec", who: "Tu")
    }
    private func demiurgoTake() {
        if sup.on { sup.setMaster(false); supSwitched(false) }
        loudAutoOff()
        cur.dsp.allOff()                                  // le funzioni rimaste accese a mano: quelle che servono le riaccende lui
        cur.level = min(cur.level, -4)                    // spazio per i picchi; da qui puo' solo scendere, e tornare a questo punto
        d.set(cur.level, forKey: "userLevel")
        for s in Supervisor.scenarios { sup.setMode(s, .auto) }
        d.set(true, forKey: "filtAuto"); d.set(0, forKey: "genrePreset")
        applySetup(); refreshCurve(); saveState()
        if !anaAuto { analysisPanel.autoCheck.state = .on; analysisPanel.onAuto?(true) }
        sup.setMaster(true); supSwitched(true)
    }
    private func demiurgoOff() {
        let b = d.dictionary(forKey: "demiurgoBackup") ?? [:]
        if sup.on { sup.setMaster(false); supSwitched(false) }
        if let e = b["cur"] as? Data, var s = try? JSONDecoder().decode(Setup.self, from: e) {
            s.profile = cur.profile; s.gains = cur.gains   // la cuffia e le bande restano quelle di adesso
            cur = s
        }
        for s in Supervisor.scenarios { if let m = b["mode_" + s] as? Int, let v = SupMode(rawValue: m) { sup.setMode(s, v) } }
        if let f = b["filt"] as? Bool { d.set(f, forKey: "filtAuto") } else { d.removeObject(forKey: "filtAuto") }
        d.set(b["user"] as? Double ?? cur.level, forKey: "userLevel")
        d.set(b["genre"] as? Int ?? 0, forKey: "genrePreset")
        let a = b["auto"] as? Bool ?? false
        if a != anaAuto { analysisPanel.autoCheck.state = a ? .on : .off; analysisPanel.onAuto?(a) }
        if b["loud"] as? Bool ?? false { d.set(true, forKey: "loudOn164"); loudItem?.state = .on; tickLoudness() }
        applySetup(); refreshCurve(); saveState()
        d.set(false, forKey: "demiurgo"); d.set(false, forKey: "tiranno")
        if b["sup"] as? Bool ?? false { sup.setMaster(true); supSwitched(true) }
        diaryEvent("Demiurgo spento: tutto com'era prima", who: "Tu")
        flash("Demiurgo spento: tutto com'era prima")
    }
    func demiurgoShow() {
        let k = frontPanel.keyAll, on = demiurgo, y = on ? demiurgoYours() : []
        let lamp = y.isEmpty ? Front.blue : Front.amber
        if k.lamp != lamp { k.lamp = lamp; k.needsDisplay = true }
        k.on = on && !bypass
        let t: String
        if !on { t = "Demiurgo: EQPec gestisce tutto da solo. Genere, filtri, DAC, colore, scena, Livello, e spegne quello che era rimasto acceso a mano. La cuffia, le tue bande e il volume del Mac restano a te." }
        else if y.isEmpty { t = "Demiurgo acceso: gestisce tutto EQPec. Premi per spegnerlo: torna tutto com'era prima." }
        else { t = "Demiurgo acceso, ma questi li hai ripresi tu: " + y.joined(separator: ", ") + ". Premi per ridarglieli." }
        if k.toolTip != t { k.toolTip = t }
        let q = frontPanel.keyTir, tt = tiranno
        q.on = tt && !bypass
        let u: String = (tt ? "Tiranno acceso: lavorano tutti insieme. Premi per tornare a un comando solo per compito." : "Tiranno: Filtri, Palette, Pultec e Timbro lavorano insieme, anche due volte sulla stessa cosa. Più effetto, meno fedeltà. Accende anche il Demiurgo e porta il Livello a −6 dB.") + Antichi.tip(Antichi.keys["Tiranno"])
        if q.toolTip != u { q.toolTip = u }
    }
}
