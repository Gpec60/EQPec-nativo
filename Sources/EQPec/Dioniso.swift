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
        dionisoSet((DACPanel.shared.dioGrade + 1) % (DioGrade.all.count + 1))
    }
    func dionisoSet(_ g: Int) {
        guard g != DACPanel.shared.dioGrade else { return }
        let before: Double = garaLoud(cur), was = DACPanel.shared.dioGrade
        if was == 0 { dioBase = cur.level }
        DACPanel.shared.dioGrade = g
        DACPanel.shared.supSet([:])                                           // riapplica il Timbro e le armoniche con o senza lo strato
        let after: Double = garaLoud(cur)
        if garaSpec.reduce(0, +) > 0 { cur.level = max(-24, min(10, cur.level + before - after)); d.set(cur.level, forKey: "userLevel") }
        if g == 0 { cur.level = min(cur.level, max(dioBase, parLevel(cur) ?? dioBase)) }          // spegnendo, mai piu' forte di prima
        d.set(g == 0 ? 0 : dioBase - cur.level, forKey: "dioDelta")                               // se Tales si chiude con Dioniso acceso, il Livello torna giusto
        pkAt0 = 0
        applySetup(); refreshCurve(); saveState()
        if let x = dio {
            diaryEvent("Dioniso, " + x.name + ": " + x.words, who: "Tu")
            flash("Dioniso, " + x.name + ": " + x.words + (g < DioGrade.all.count ? ". Un altro clic: ancora di più" : ". Un altro clic: si torna sobri"))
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
        let t: String = "Dioniso: esagera tutto, sopra al suono che hai adesso. Ogni clic un grado in più: Allegro, Ebbro, Baccanale, poi si spegne. Il volume resta pari, e quando lo spegni torna tutto come prima." + Antichi.tip(Antichi.keys["Dioniso"])
        if k.toolTip != t { k.toolTip = t }
    }
}
