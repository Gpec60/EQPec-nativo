// 0.44.1 il Diario racconta solo quello che cambia davvero nel suono. Ogni 2 secondi guarda le regolazioni in funzione (non le intenzioni),
// aspetta che si fermino, le confronta con le ultime raccontate e scrive la differenza in dB, con chi l'ha fatta e perche'.
import AppKit
import EQCore

struct SoundFact {
    var total = [Double](repeating: 0, count: 31)      // tutto quello che Tales fa alle frequenze, dB (0 = come nel disco)
    var head = [Double](repeating: 0, count: 31)       // solo la correzione della cuffia
    var bands = [Double](repeating: 0, count: 31)      // solo le Bande
    var volume = 0.0
    var harm = 0.0, harmType = 0, tape = 0.0, attack = 0.0, scene = 1.0
    var dac = "", room = "", hp = "", dio = "", bypass = false

    static func avg(_ v: [Double], _ lo: Double, _ hi: Double) -> Double {
        var s = 0.0, n = 0.0
        for (i, f) in Presets.isoFreqs.enumerated() where i < v.count && f >= lo && f < hi { s += v[i]; n += 1 }
        return n > 0 ? s / n : 0
    }
    static func mid(_ v: [Double]) -> Double { avg(v, 250, 4000) }
    static func bass(_ v: [Double]) -> Double { avg(v, 40, 200) - mid(v) }
    static func treb(_ v: [Double]) -> Double { avg(v, 4500, 14000) - mid(v) }
    static func db(_ x: Double) -> String { String(format: "%+.1f dB", x).replacingOccurrences(of: "-", with: "−").replacingOccurrences(of: ".", with: ",") }
    static func pct(_ x: Double) -> String { String(format: "%.1f%%", x).replacingOccurrences(of: ".", with: ",") }

    /// uguali per l'orecchio: serve a capire se le regolazioni si sono fermate
    func still(_ b: SoundFact) -> Bool {
        let c: Bool = zip(total, b.total).allSatisfy { abs($0 - $1) < 0.12 }
        let s: Bool = abs(harm - b.harm) < 0.05 && abs(tape - b.tape) < 0.05 && abs(attack - b.attack) < 0.03 && abs(scene - b.scene) < 0.03
        return c && s && dac == b.dac && room == b.room && dio == b.dio && bypass == b.bypass
    }
    /// che cosa si sente di diverso passando da questo a «b»; vuoto = niente che si senta
    func changes(to b: SoundFact, volumes: Bool) -> [String] {
        if bypass != b.bypass { return [b.bypass ? "Parmenide acceso: adesso senti il disco com'è" : "Parmenide spento: tornano le tue regolazioni"] }
        var o: [String] = []
        let dB = Self.bass(b.total) - Self.bass(total), dT = Self.treb(b.total) - Self.treb(total)
        if abs(dB) >= 0.7 { o.append("bassi " + Self.db(dB)) }
        if abs(dT) >= 0.7 { o.append("alti " + Self.db(dT)) }
        if o.isEmpty {   // un ritocco stretto non muove le medie, ma si puo' sentire
            let mA = Self.mid(total), mB = Self.mid(b.total)
            var at = -1, big = 0.0
            for i in 2..<29 { let q = (b.total[i] - mB) - (total[i] - mA); if abs(q) > abs(big) { big = q; at = i } }
            if at >= 0 && abs(big) >= 1.5 { o.append(Self.db(big) + " a " + DSPPanel.hz(Presets.isoFreqs[at])) }
        }
        if volumes { let v = b.volume + Self.mid(b.total) - volume - Self.mid(total); if abs(v) >= 1 { o.append("volume " + Self.db(v)) } }
        if hp != b.hp { o.append(b.hp.isEmpty ? "correzione della cuffia tolta" : "cuffia: " + b.hp) }
        if abs(harm - b.harm) >= 0.2 || (harmType != b.harmType && max(harm, b.harm) >= 0.3) {
            let kind = ["", " pari", " dispari", " miste"][max(0, min(3, b.harm > 0 ? b.harmType : harmType))]
            o.append("armoniche" + kind + " dal " + Self.pct(harm) + " al " + Self.pct(b.harm))
        }
        if abs(tape - b.tape) >= 0.3 { o.append(b.tape == 0 ? "nastro tolto" : tape == 0 ? "nastro messo" : "nastro ritoccato") }
        if abs(attack - b.attack) >= 0.15 { o.append(b.attack > attack ? "colpi più netti" : "colpi più morbidi") }
        if abs(scene - b.scene) >= 0.15 { o.append(b.scene > scene ? "scena più larga" : "scena più stretta") }
        if dio != b.dio { o.append(b.dio.isEmpty ? "Dioniso spento" : "Dioniso " + b.dio) }
        if dac != b.dac { o.append(b.dac.isEmpty ? "DAC virtuale spento" : "DAC " + b.dac) }
        if room != b.room { o.append(b.room.isEmpty ? "Epidauro spento" : "Epidauro: " + b.room) }
        return o
    }
}
struct DiaryState { var told: SoundFact? = nil, last: SoundFact? = nil, hints: [(at: Date, who: String, text: String)] = [], quiet = 0 }

extension AppController {
    /// le regolazioni che stanno suonando adesso
    func soundFact() -> SoundFact {
        var f = SoundFact()
        f.bypass = bypass
        guard !bypass else { return f }
        let fr = Presets.isoFreqs, n = Int32(fr.count)
        eqc_response(audio.dsp, fr, &f.total, n)
        var c = [Double](repeating: 0, count: fr.count)
        if eqc_color_response(audio.dsp, fr, &c, n) != 0 { for i in 0..<fr.count { f.total[i] += c[i] } }
        var eq = [Double](repeating: 0, count: fr.count)
        eqc_group_response(audio.dsp, Int32(EQC_GROUP_EQ), fr, &eq, n)
        var extra = [Double](repeating: 0, count: fr.count)                    // lo strato di Dioniso non e' della cuffia
        if !dioFilters.isEmpty, let e = eqc_create(48000) {
            var c = dioFilters.map { $0.c }
            eqc_set_param(e, &c, Int32(c.count), 0); eqc_response(e, fr, &extra, n); eqc_destroy(e)
        }
        for i in 0..<fr.count {
            f.bands[i] = i < cur.gains.count ? cur.gains[i] : 0
            f.head[i] = eq[i] - f.bands[i] - extra[i]
        }
        f.dio = dio?.name ?? ""
        f.volume = cur.level
        let an = DACPanel.shared.analogSetting(), ti = DACPanel.shared.timbreSetting()   // quello che suona, strati compresi
        f.harmType = Int(an.harm_type); f.harm = an.harm_type == 0 ? 0 : an.harm_amount * 0.5
        f.tape = an.tape_on != 0 ? an.tape_drive : 0
        if ti.on != 0 { f.attack = ti.attacco; f.scene = ti.scena }
        f.dac = DACPanel.shared.dacOn ? dacShown : ""
        f.room = roomOn ? RoomPlace.all[max(0, min(RoomPlace.all.count - 1, roomPlace))].name : ""
        f.hp = cur.profile.filters.isEmpty || hpMute ? "" : cur.profile.name
        return f
    }
    /// quello che un automatismo dice di voler fare: non si scrive, resta da parte come spiegazione di un cambio vero
    func diaryHint(_ text: String, who: String) {
        diaryState.hints.append((Date(), who, text))
        if diaryState.hints.count > 12 { diaryState.hints.removeFirst() }
    }
    func diaryFacts() {
        guard audio.running, powered, !gara.on, diaryBackUntil == nil else { diaryState.told = nil; diaryState.last = nil; return }
        let now = soundFact()
        defer { diaryState.last = now }
        guard let told = diaryState.told else { diaryState.told = now; return }
        guard let l = diaryState.last, l.still(now) else { diaryState.quiet = 0; return }
        diaryState.quiet += 1
        guard diaryState.quiet >= 2 else { return }                               // fermo da 4 secondi: ora si puo' dire
        let parity = demiurgo || anaAuto                                          // col volume pari il Livello insegue la musica: non e' un cambio
        let c = told.changes(to: now, volumes: !parity)
        guard !c.isEmpty else { return }
        diaryState.told = now
        let what = c.joined(separator: ", ")
        let recent = diaryState.hints.filter { Date().timeIntervalSince($0.at) < 40 }
        diaryState.hints = []
        if DiaryWindow.shared.completeMine(what) { return }                       // l'hai fatto tu poco fa: si aggiunge l'effetto a quella riga
        var why: [String] = []
        for h in recent.reversed() where why.count < 2 && !why.contains(h.text) { why.append(h.text) }
        let auto = demiurgo ? "Demiurgo" : sup.on ? "Supervisore" : "Tales"
        let who = recent.last?.who ?? (Date().timeIntervalSince(DiaryWindow.shared.touched) < 20 ? "Tu" : auto)
        let head: String = what.prefix(1).uppercased() + String(what.dropFirst())
        let tail: String = why.isEmpty ? "" : ". Perché: " + why.reversed().joined(separator: "; ")
        DiaryWindow.shared.event(head + tail, who: who, sound: true)
    }
    /// la risposta in tre righe: che cosa suona, che cosa fa Tales e per colpa di chi, che cosa e' cambiato nell'ultimo minuto
    func diaryAnswer(_ samples: [DiarySample], _ events: [DiaryEvent]) -> String {
        guard powered, audio.running else { return "Tales è spento: la musica passa com'è." }
        let snd = samples.filter { $0.content != 0 }
        guard let last = snd.last else { return "Fai partire la musica: qui scrivo che cosa fa Tales al suono e che cosa cambia." }
        // 1
        let what = last.content == 2 ? "una voce" : last.content == 3 ? "una voce con musica sotto" : last.sure ? last.scene : "musica, genere non sicuro (uso regolazioni neutre)"
        var t = "Suona: " + what + ".\n"
        // 2
        let f = soundFact()
        if bypass { t += "Parmenide è acceso: senti il disco com'è, Tales non tocca niente.\n" }
        else {
            let B = SoundFact.bass(f.total), T = SoundFact.treb(f.total), hB = SoundFact.bass(f.head), hT = SoundFact.treb(f.head), mB = SoundFact.bass(f.bands), mT = SoundFact.treb(f.bands)
            if abs(B) < 0.7 && abs(T) < 0.7 { t += "Bassi e alti escono come nel disco." }
            else {
                t += "Rispetto al disco: bassi " + SoundFact.db(B) + ", alti " + SoundFact.db(T) + "."
                var from: [String] = []
                if abs(hB) >= 0.7 || abs(hT) >= 0.7 { from.append("correzione della cuffia (bassi " + SoundFact.db(hB) + ", alti " + SoundFact.db(hT) + ")") }
                if abs(mB) >= 0.7 || abs(mT) >= 0.7 { from.append("le tue Bande (bassi " + SoundFact.db(mB) + ", alti " + SoundFact.db(mT) + ")") }
                let rB = B - hB - mB, rT = T - hT - mT
                if abs(rB) >= 0.7 || abs(rT) >= 0.7 { from.append((dio != nil ? "Dioniso" : demiurgo ? "il Demiurgo" : "filtri e sapori") + " (bassi " + SoundFact.db(rB) + ", alti " + SoundFact.db(rT) + ")") }
                if !from.isEmpty { t += " Viene da: " + from.joined(separator: "; ") + "." }
                if hB <= -3 { t += " La cuffia gonfia i bassi da sola: all'orecchio il calo è minore." }
            }
            t += "\n"
        }
        // 3
        if let e = events.last(where: { $0.sound && Date().timeIntervalSince($0.t) < 60 }) {
            t += "Nell'ultimo minuto è cambiato: " + e.text + " (" + e.who + ")."
        } else {
            let a = snd.filter { Date().timeIntervalSince($0.t) < 12 }, b = snd.filter { let q = Date().timeIntervalSince($0.t); return q >= 12 && q < 60 }
            t += "Nell'ultimo minuto Tales non ha cambiato niente che si senta."
            if a.count >= 4 && b.count >= 8 {
                func m(_ v: [DiarySample], _ g: (DiarySample) -> Double) -> Double { v.map(g).reduce(0, +) / Double(v.count) }
                let qB = m(a) { $0.inBass } - m(b) { $0.inBass }, qT = m(a) { $0.inTreb } - m(b) { $0.inTreb }
                if abs(qB) >= 3 || abs(qT) >= 3 {
                    var p: [String] = []
                    if abs(qB) >= 3 { p.append(qB > 0 ? "più bassi" : "meno bassi") }
                    if abs(qT) >= 3 { p.append(qT > 0 ? "più alti" : "meno alti") }
                    t += " È il disco che in questo punto ha " + p.joined(separator: " e ") + "."
                }
            }
        }
        return t
    }
}
