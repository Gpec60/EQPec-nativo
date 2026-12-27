// 0.36.0 La gara: due modi di suonare, A e B, a volume pari e senza dire quali. Si tiene solo quello che vince due volte di fila.
import AppKit
import EQCore

/// Uno dei due sfidanti: un'impostazione completa, oppure il brano com'e'
struct GaraSound { var setup: Setup, original = false }

/// copre grafici e scritte durante la gara: si sceglie con le orecchie, non con gli occhi
final class GaraCover: FlippedView {
    var text = "" { didSet { needsDisplay = true } }
    override func draw(_ dirtyRect: NSRect) {
        Front.rgb(0.022, 0.024, 0.030).setFill(); NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
        Front.text(text, bounds.midX, bounds.midY, Theme.font(15, .regular), Front.dim, maxWidth: bounds.width - 20)
    }
    override func mouseDown(with e: NSEvent) {}
    override func scrollWheel(with e: NSEvent) {}
}

struct GaraState {
    var on = false, done = false
    var before = Setup()                 // com'era prima: se si interrompe torna questo
    var champ = GaraSound(setup: Setup()), other = GaraSound(setup: Setup())
    var step = -1, round = 0, number = 0
    var otherIsB = true, wins = 0, playing = 0
    var heard: Set<Int> = []
    var said: [String] = []
    var sapori = false                   // 0.37.0 gara dei sapori: cambiano i colori, bande e cuffia restano ferme
    var champKeys: [String: Any] = [:], otherKeys: [String: Any] = [:], beforeKeys: [String: Any] = [:]
}

extension AppController {
    static let garaNames = ["cuffia corretta", "più corpo", "voci e corde vicine", "voci e corde lontane", "suono caldo", "canali vicini, come da due casse", "brano originale"]

    // ---- 0.37.0 la gara dei sapori ----
    static let saporiBase: [String: Any] = ["timOn": true, "timColore": 0.0, "timAttacco": 0.0, "timAria": 0.0, "timScena": 0.0, "harmType": 0, "harmAmount": 0.0,
                                            "tapeOn": false, "pulLowBoost": 0.0, "pulLowAtten": 0.0, "pulHighBoost": 0.0, "pulHighAtten": 0.0]
    static let sapori: [(String, [String: Any])] = [
        ("armoniche calde", ["harmType": 1, "harmAmount": 3.5, "harmBand": 0, "harmOrder": 3]),
        ("bassi rotondi", ["pulLowF": 2, "pulLowBoost": 4.0, "timColore": 1.0]),
        ("più sala", ["timScena": 2.0]),
        ("colpi più netti", ["timAttacco": 3.0]),
        ("più aria", ["timAria": 1.0, "pulHighF": 4, "pulHighBoost": 3.0, "pulHighBw": 6.0])]   // il nastro no: misurato, non si sente
    @objc func garaSaporiOpen() {
        showTab(6)
        analysisPanel.setTests(hidden: false)
        analysisPanel.abxMode.selectItem(at: 4); analysisPanel.showPick()
        abx(14)
    }
    /// quanti dB aggiungono i sapori accesi adesso, sulla musica che stai ascoltando
    private func saporiLoud() -> Double {
        let n = min(garaL.count, garaR.count)
        guard n >= 8192 else { return 0 }
        var t = DACPanel.shared.timbreSetting(), a = DACPanel.shared.analogSetting()
        return eqc_flavor_db(audio.sampleRate, garaL, garaR, Int32(n), &t, &a)
    }
    private func saporiFinish() {
        let k = gara.champKeys, said = gara.said
        gara.on = false; gara.done = true; garaCovers(false)
        cur = gara.before
        if said.isEmpty {
            d.removeObject(forKey: "tirFlavor"); d.removeObject(forKey: "tirNames")
            DACPanel.shared.supSet(gara.beforeKeys)
        } else {
            var keep: [String: Any] = [:]
            for (n, v) in Self.sapori where said.contains(n) { keep.merge(v) { $1 } }
            d.set(keep, forKey: "tirFlavor"); d.set(said, forKey: "tirNames"); d.set(true, forKey: "tiranno")
            DACPanel.shared.supSet(k)
        }
        pkAt0 = 0
        applySetup(); saveState(); refreshCurve(); frontRefresh()
        let what: String = said.isEmpty ? "nessun sapore ti piace più del Demiurgo pulito. Il Tiranno resta com'era" : said.joined(separator: ", ") + ". Adesso il Tiranno è questo, ed è acceso"
        analysisPanel.abxText.stringValue = "Sapori: " + what + "."
        analysisPanel.garaFace(done: true); analysisPanel.abxPlayingMark(-1)
        diaryEvent("Gara dei sapori finita: " + what, who: "Tu")
        flash("Sapori: " + what)
    }
    @objc func garaOpen() {
        showTab(6)
        analysisPanel.setTests(hidden: false)
        analysisPanel.abxMode.selectItem(at: 3); analysisPanel.showPick()
        abx(13)
    }
    /// quanto suona forte questa musica, in energia pesata come l'orecchio
    func garaFeed(_ x: [Float]) {
        guard inHold > 0.001 else { return }
        if audio.sampleRate > 0 {   // 0.37.0 gli ultimi 8 pezzetti di musica, per pareggiare il volume dei sapori
            let st = audio.recentStereo(8192)
            garaL += st.inL; garaR += st.inR
            if garaL.count > 65536 { garaL.removeFirst(garaL.count - 65536); garaR.removeFirst(garaR.count - 65536) }
        }
        let b = fft.octave(x, rate: audio.sampleRate, fraction: 3)
        guard b.count > 10 else { return }
        if garaSpec.count != b.count { garaSpec = [Double](repeating: 0, count: b.count) }
        for i in b.indices { garaSpec[i] = garaSpec[i] * 0.98 + pow(10, max(-120, b[i]) / 10) }
    }
    /// quanti dB aggiunge questa impostazione alla musica che stai ascoltando (Livello escluso)
    func garaLoud(_ s: Setup) -> Double {
        let fr: [Double] = garaSpec.indices.map { 20 * pow(2, Double($0) / 3) }
        guard fr.count > 10, let e = eqc_create(audio.sampleRate > 0 ? audio.sampleRate : 44100) else { return 0 }
        defer { eqc_destroy(e) }
        garaSet(e, s)
        let pa = hpMute ? 0 : max(0, min(1, s.dsp.profAmount))   // 0.40.2
        var r = [Double](repeating: 0, count: fr.count), col = r
        eqc_response(e, fr, &r, Int32(r.count))
        if eqc_color_response(audio.dsp, fr, &col, Int32(col.count)) == 0 { col = [Double](repeating: 0, count: fr.count) }
        var a = 0.0, b = 0.0
        for i in fr.indices {
            let f = fr[i], h = (f / 38) * (f / 38), low = h / (1 + h)
            let shelf: Double = 4 / (1 + (1500 / f) * (1500 / f))
            let w: Double = garaSpec[i] * low * low * pow(10, shelf / 10)
            a += w; b += w * pow(10, (r[i] + col[i]) / 10)
        }
        guard a > 0, b > 0 else { return 0 }
        return 10 * log10(b / a) + s.profile.preamp * pa - (s.dsp.xfeedOn ? 1.2 : 0) + (dio != nil || !autoDspNames.isEmpty ? dioExtra : 0)
    }
    /// bande, cuffia, strati e filtri di «s» in un motore di prova
    func garaSet(_ e: OpaquePointer, _ s: Setup) {
        eqc_set_graphic_q(e, s.bandQ); eqc_set_graphic(e, s.gains)
        let pa = hpMute ? 0 : max(0, min(1, s.dsp.profAmount))   // 0.40.2
        let airy = airHP
        var prof: [Filter] = s.profile.filters.map { (g: Filter) -> Filter in
            var f = g; f.gain *= pa
            if airy && f.type == "peaking" && f.gain < 0 && f.freq >= 2500 && f.freq <= 9500 { f.gain *= 0.35 }   // 0.41.0 come in applyParam
            return f
        }
        if !prof.isEmpty && profTreble < 0 && !hpMute { prof.append(Filter(type: "highshelf", freq: 4000, gain: profTreble, q: 0.7)) }   // 0.48.1
        prof += dioFilters + tirFront
        var c = Array((prof + s.points.filter { !$0.isFlat }.map { $0.filter }).prefix(Int(EQC_MAX_PARAM))).map { $0.c }
        eqc_set_param(e, &c, Int32(c.count), 0)
        var u = Array(s.filters.prefix(FiltersPanel.maxMine))
        while u.count < FiltersPanel.maxMine { var off = UserFilter(); off.enabled = false; u.append(off) }
        u += s.advisor.prefix(5)
        var uc = u.map { $0.c }
        eqc_set_user(e, &uc, Int32(uc.count))
    }
    /// 0.40.4 il Livello che fa suonare questa impostazione forte quanto l'originale; nil se non c'e' ancora musica per misurare
    func parLevel(_ s: Setup) -> Double? {
        guard garaSpec.reduce(0, +) > 0 else { return nil }
        return max(-12, min(10, -garaLoud(s)))
    }
    /// 0.41.0 col Demiurgo, o con «Volume giusto da solo», chi cambia cuffia o preset resta al volume dell'originale
    func parNow() {
        guard demiurgo || anaAuto, let l = parLevel(cur) else { return }
        cur.level = l; d.set(l, forKey: "userLevel"); pkAt0 = 0; levelHand = false
    }
    /// 0.41.0 un'impostazione presa da fuori (preset, disco, uscita, memoria): sotto al Demiurgo valgono solo curva e cuffia
    func demiTidy(_ had: Setup) {
        if demiurgo { cur.dsp.allOff(); cur.limType = had.limType; cur.limThr = had.limThr }
        parNow()
    }
    func garaCovers(_ on: Bool) {
        if on, garaSide.superview == nil, let p = pageView {
            garaSide.frame = NSRect(x: 818, y: 104, width: 252, height: 536); garaSide.text = "Gara in corso"
            p.addSubview(garaSide)
            garaMid.frame = NSRect(x: 0, y: 0, width: 768, height: 390); garaMid.text = "Chiudi gli occhi e ascolta"
            analysisPanel.addSubview(garaMid)
        }
        garaSide.isHidden = !on; garaMid.isHidden = !on
    }
    func garaPlay(_ k: Int) {
        guard gara.on else { return }
        garaCovers(true)
        gara.playing = k; gara.heard.insert(k)
        let isOther = (k == 1) == gara.otherIsB
        let s = isOther ? gara.other : gara.champ
        if bypass { toggleBypass() }
        if gara.sapori {
            DACPanel.shared.supSet(isOther ? gara.otherKeys : gara.champKeys)
            cur = gara.before
            cur.level = max(-24, min(12, gara.before.level - saporiLoud()))
            applySetup()
            analysisPanel.abxPlayingMark(k)
            return
        }
        cur = s.setup
        if !s.original { cur.level = max(-24, min(12, -garaLoud(s.setup))) }
        applySetup()
        // l'originale passa dal Bypass vero: volume pieno, com'e' gia' quello degli altri (pareggiati a lui)
        eqc_set_bypass_matched(audio.dsp, s.original ? 0 : (DACPanel.shared.bypassMatchedSetting ? 1 : 0))
        eqc_set_bypass(audio.dsp, s.original ? 1 : 0)
        analysisPanel.abxPlayingMark(k)
    }
    /// lo sfidante numero i, fatto a partire da chi sta vincendo
    private func garaMake(_ i: Int) -> GaraSound? {
        var s = gara.champ.setup
        func add(_ lo: Double, _ hi: Double, _ g: Double) {   // il centro prende tutto, i due bordi la meta'
            let f = Presets.bandFreqs
            for j in 0..<31 {
                let edge = lo / 1.35, top = hi * 1.35
                guard f[j] >= edge, f[j] <= top else { continue }
                let v = f[j] < lo * 0.99 || f[j] > hi * 1.01 ? g / 2 : g
                s.gains[j] = max(-12, min(12, s.gains[j] + v))
            }
        }
        switch i {
        case 0: guard !s.profile.filters.isEmpty else { return nil }; s.profile = .none
        case 1: add(100, 260, 4)
        case 2: add(1200, 3500, 4)
        case 3: guard !gara.said.contains(Self.garaNames[2]) else { return nil }; add(1200, 3500, -4)
        case 4: add(20, 200, 2.5); add(2500, 20000, -3)
        case 5: s.dsp.xfeedOn = true; s.dsp.xfeedLevel = 1
        case 6: return GaraSound(setup: Setup.flat, original: true)
        default: return nil
        }
        return GaraSound(setup: s)
    }
    func garaStart() {
        if gara.on { garaEnd(restore: true) }
        dionisoSet(0)   // 0.45.0 si gareggia sobri
        guard powered, audio.running, inHold > 0.001, garaSpec.reduce(0, +) > 0 else {
            gara.sapori = garaSaporiMode
            analysisPanel.abxText.stringValue = "Accendi EQPec e fai partire un brano che conosci, aspetta 10 secondi e premi Ricomincia."
            gara.done = true; analysisPanel.garaFace(done: true); return
        }
        if bypass { toggleBypass() }
        if garaSaporiMode && !demiurgo {
            gara.done = true; analysisPanel.garaFace(done: true)
            analysisPanel.abxText.stringValue = "Prima accendi il Demiurgo, aspetta un minuto che il volume si pareggi, poi premi Ricomincia."
            return
        }
        gara = GaraState(); gara.on = true; gara.sapori = garaSaporiMode
        if gara.sapori {
            for k in Supervisor.saporiKeys { if let o = d.object(forKey: k) { gara.beforeKeys[k] = Supervisor.typed(k, o) } }
            gara.champKeys = Self.saporiBase
        }
        gara.before = cur; gara.champ = GaraSound(setup: cur)
        diaryEvent(gara.sapori ? "Gara dei sapori cominciata" : "Gara cominciata", who: "Tu")
        garaNext()
    }
    private func garaNext() {
        gara.step += 1
        if gara.sapori {
            guard gara.step < Self.sapori.count else { saporiFinish(); return }
            gara.otherKeys = gara.champKeys.merging(Self.sapori[gara.step].1) { $1 }
            gara.round = 0; gara.wins = 0; gara.number += 1; garaRound(); return
        }
        while gara.step < Self.garaNames.count {
            if let o = garaMake(gara.step) { gara.other = o; gara.round = 0; gara.wins = 0; gara.number += 1; garaRound(); return }
            gara.step += 1
        }
        garaFinish()
    }
    private func garaRound() {
        gara.otherIsB = Bool.random(); gara.heard = []
        garaPlay(0)
        garaText()
    }
    private func garaText(_ extra: String = "") {
        let conf: String = gara.round == 1 ? " (conferma)" : ""
        analysisPanel.abxText.stringValue = extra + "Sfida \(gara.number)\(conf): passa da A a B quante volte vuoi, poi premi quale ti piace di più. Non pensarci troppo."
        analysisPanel.garaFace(done: false)
    }
    /// 0 A, 1 B, 3 meglio A, 4 meglio B, 5 uguali (o ricomincia)
    func garaAct(_ act: Int) {
        if !gara.on { if act == 5 { garaStart() }; return }
        switch act {
        case 0, 1: garaPlay(act)
        case 3, 4:
            guard gara.heard.count == 2 else { garaText("Prima ascoltali tutti e due. "); return }
            let otherWon = (act == 4) == gara.otherIsB
            if !otherWon { garaNext(); return }                     // resta chi vinceva gia'
            gara.wins += 1
            if gara.wins == 2 {
                if gara.sapori { gara.champKeys = gara.otherKeys; gara.said.append(Self.sapori[gara.step].0) }
                else { gara.champ = gara.other; gara.said.append(Self.garaNames[gara.step]) }
                garaNext()
            } else { gara.round = 1; garaRound() }                  // una vittoria da sola puo' essere un caso: si rifa' a ordine rimescolato
        case 5: garaNext()
        default: break
        }
    }
    private func garaFinish() {
        let c = gara.champ, said = gara.said, had = !gara.before.profile.filters.isEmpty
        gara.on = false; gara.done = true; garaCovers(false)
        cur = gara.before; pushUndo()   // «Annulla» riporta a prima della gara
        var res: [String] = []
        if !c.original {
            if had { res.append(said.contains(Self.garaNames[0]) ? "cuffia senza correzione" : "cuffia corretta") }
            res += said.filter { $0 != Self.garaNames[0] }
        }
        cur = c.setup
        cur.level = c.original ? 0 : max(-24, min(12, -garaLoud(c.setup)))
        cur.name = "Gara"
        d.set(cur.level, forKey: "userLevel")
        eqc_set_bypass_matched(audio.dsp, DACPanel.shared.bypassMatchedSetting ? 1 : 0)
        try? Presets.save(Presets.userDir.appendingPathComponent("Gara.json"), cur, graphicFilters: graphicFilters(), qs: cur.bandQ)
        applySetup(); saveState(); refreshCurve()
        let what: String = c.original ? "ha vinto il brano originale, senza correzioni" : res.joined(separator: ", ")
        analysisPanel.abxText.stringValue = "Il tuo suono: " + what + ". Salvato come preset «Gara»."
        analysisPanel.garaFace(done: true); analysisPanel.abxPlayingMark(-1)
        diaryEvent("Gara finita. Il tuo suono: " + what, who: "Tu")
        flash("Gara finita: " + what)
    }
    /// interrotta: torna tutto com'era
    func garaEnd(restore: Bool) {
        guard gara.on else { return }
        gara.on = false; garaCovers(false)
        if restore { cur = gara.before }
        if gara.sapori { DACPanel.shared.supSet(gara.beforeKeys) }
        eqc_set_bypass_matched(audio.dsp, DACPanel.shared.bypassMatchedSetting ? 1 : 0)
        applySetup(); saveState(); refreshCurve()
        analysisPanel.abxPlayingMark(-1)
        analysisPanel.abxText.stringValue = "Gara interrotta: è tornato il suono di prima. Per ricominciare premi Ricomincia."
        analysisPanel.garaFace(done: true)
    }
}
