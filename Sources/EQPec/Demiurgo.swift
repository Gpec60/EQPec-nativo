// 0.27.0 Demiurgo: un tasto solo, EQPec gestisce tutto (Supervisore con tutti gli scenari, DAC, filtro, Livello) e spegne quello che era rimasto acceso a mano.
// Restano fuori: la cuffia, le bande messe a mano e il volume del Mac. Spento, torna tutto com'era.
import AppKit

extension AppController {
    var demiurgo: Bool { d.bool(forKey: "demiurgo") }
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
        d.set(b, forKey: "demiurgoBackup"); d.set(true, forKey: "demiurgo")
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
        d.set(false, forKey: "demiurgo")
        if b["sup"] as? Bool ?? false { sup.setMaster(true); supSwitched(true) }
        diaryEvent("Demiurgo spento: tutto com'era prima", who: "Tu")
        flash("Demiurgo spento: tutto com'era prima")
    }
    func demiurgoShow() {
        let k = frontPanel.keyAll, on = demiurgo, y = on ? demiurgoYours() : []
        let lamp = y.isEmpty ? Front.blue : Front.amber
        if k.lamp != lamp { k.lamp = lamp; k.needsDisplay = true }
        k.on = on
        let t: String
        if !on { t = "Demiurgo: EQPec gestisce tutto da solo. Genere, filtri, DAC, colore, scena, Livello, e spegne quello che era rimasto acceso a mano. La cuffia, le tue bande e il volume del Mac restano a te." }
        else if y.isEmpty { t = "Demiurgo acceso: gestisce tutto EQPec. Premi per spegnerlo: torna tutto com'era prima." }
        else { t = "Demiurgo acceso, ma questi li hai ripresi tu: " + y.joined(separator: ", ") + ". Premi per ridarglieli." }
        if k.toolTip != t { k.toolTip = t }
    }
}
