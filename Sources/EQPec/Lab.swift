// 0.48.3 correzione del Laboratorio: brano per brano, Tales ascolta 30 secondi e migliora quello che manca
// (rispetto al tipico del genere e ai tuoi gusti), tenendo conto di quello che profilo, filtri, bande e DSP fanno gia'.
// Strato a parte (non tocca i tuoi filtri ne' il Consigliere), volume pari, continua anche a finestra chiusa.
import AppKit
import EQCore

struct LabSave: Codable { var f: [Filter]; var words: String }

enum LabMem {
    static var key = "\u{1}"
    static var keyAt = Date.distantPast
    static var wait = false
    static var log: [String] = []
    /// 0.48.9 i passi fatti, per Annulla che torna indietro uno alla volta
    struct Step { var mode: Int; var f: [Filter]; var words: String; var what: String; var key: String?; var prev: LabSave?; var damp: [Double]? = nil; var wait = false }
    static var hist: [Step] = []
}

extension AppController {
    /// 0 spenta, 1 solo il brano in ascolto (al brano dopo si spegne), 2 ferma, 3 tutti i brani
    var labMode: Int { d.integer(forKey: "labMode") }
    var labChain: [Filter] {
        guard labMode != 0, let x = d.data(forKey: "labFilters"), let f = try? JSONDecoder().decode([Filter].self, from: x) else { return [] }
        return f
    }
    var labWords: String { d.string(forKey: "labWords") ?? "" }
    var labLogLines: [String] { LabMem.log }
    var labStateText: String {
        switch labMode {
        case 0: return "Spenta. Premi Applica: il brano in ascolto viene ascoltato 30 secondi e poi migliorato, a volume pari."
        case 2: return "Ferma (Stop): " + (labChain.isEmpty ? "nessuna correzione" : labWords) + ". Al prossimo brano si toglie."
        default:
            let all = labMode == 3
            if LabMem.wait { return (all ? "Attiva su tutti i brani" : "Attiva su questo brano") + " · sto ascoltando (30 secondi)…" }
            return (all ? "Tutti i brani · questo: " : "Su questo brano · ") + (labWords.isEmpty ? "niente da cambiare" : labWords) + (all ? "" : ". Al prossimo si toglie.")
        }
    }
    var labStatusShort: String {
        switch labMode {
        case 0: return ""
        case 2: return " · Laboratorio: fermo"
        default: return LabMem.wait ? " · Laboratorio: ascolto…" : (labChain.isEmpty ? " · Laboratorio: attivo" : " · Laboratorio: " + labChain.map { String(format: "%@ %+.1f", $0.type == "lowshelf" ? "bassi" : $0.type == "highshelf" ? "alti" : "presenza", $0.gain) }.joined(separator: ", ").replacingOccurrences(of: "-", with: "−"))
        }
    }
    private func labNote(_ t: String) {
        let f = DateFormatter(); f.dateFormat = "HH:mm"
        LabMem.log.append(f.string(from: Date()) + "  " + t)
        if LabMem.log.count > 20 { LabMem.log.removeFirst(LabMem.log.count - 20) }
        Log.write("Laboratorio: " + t)
    }

    /// quanto la catena fa gia' (senza lo strato del Laboratorio) a bassi, presenza e alti, rispetto a 1 kHz
    func labAlready(includeLab: Bool = false) -> (b: Double, p: Double, a: Double) {
        var parts: [(Double) -> Double] = []
        let c = cur
        if !c.profile.filters.isEmpty && !hpMute && !catalog.entries.contains(where: { $0.n == c.profile.name }) {   // un AutoEQ puro corregge la cuffia: non conta
            var fl = c.profile.filters.filter { $0.enabled }
            fl += profExtra
            parts.append { f in fl.reduce(0.0) { $0 + $1.dbAt(f) } }
        }
        parts.append { f in c.advisor.reduce(0.0) { $0 + Confronto.ufDb($1, f) } }
        parts.append { f in c.filters.reduce(0.0) { $0 + Confronto.ufDb($1, f) } }
        let bf = Presets.bandFreqs
        if c.gains.contains(where: { abs($0) >= 0.25 }) {
            parts.append { f in
                guard let i = bf.indices.min(by: { abs(log(bf[$0] / f)) < abs(log(bf[$1] / f)) }), i < c.gains.count else { return 0 }
                return c.gains[i]
            }
        }
        let extra = dioFilters + tirFront + (includeLab ? labChain : [])
        parts.append { f in extra.reduce(0.0) { $0 + $1.dbAt(f) } }
        var fr: [Double] = [1000, 100, 2000, 3000, 4000, 8000, 12000], g = [Double](repeating: 0, count: 7)
        eqc_group_response(audio.dsp, Int32(EQC_GROUP_DSP), &fr, &g, 7)
        func at(_ f: Double) -> Double { parts.reduce(0.0) { $0 + $1(f) } }
        let r = at(1000) + g[0]
        let b = at(100) + g[1] - r
        let p = (at(2000) + at(3000) + at(4000) + g[2] + g[3] + g[4]) / 3 - r
        let a = (at(8000) + at(12000) + g[5] + g[6]) / 2 - r
        return (b, p, a)
    }

    /// 0.48.7 che cosa servirebbe a questo brano (bassi, presenza, alti in dB) rispetto al tipico del genere e ai tuoi gusti,
    /// contando quello che la catena fa gia'. Lo usano sia la correzione (senza il suo strato) sia i consigli della finestra (con lo strato).
    func labNeed(includeLab: Bool) -> (g: [Double], parts: [String], notes: [String], genre: String)? {
        let r = advResult
        guard r.ready else { return nil }
        let sc = supScene >= 0 ? supScene : (Advisor.sceneNames.firstIndex(of: r.scene) ?? 0)
        let genre: String = Advisor.sceneNames[max(0, min(Advisor.sceneNames.count - 1, sc))]
        guard sc != 0 else { return ([0, 0, 0], [], ["genere non riconosciuto (video, audio misto): non cambio niente"], genre) }   // 0.48.8
        // 0.48.9 il tipico del Consigliere e' piu' brillante dei dischi veri: misurati sui tuoi campioni (stesso metodo),
        // gli alti reali stanno ~10 dB sotto, presenza e bassi ~4 dB sotto. Il Laboratorio ne tiene conto.
        let dB = (r.dev["bass"] ?? 0) + 4, dP = (r.dev["pres"] ?? 0) + 4
        let dT = ((r.dev["sib"] ?? 0) + (r.dev["air"] ?? 0)) / 2 + 9
        let al = labAlready(includeLab: includeLab)
        let tc = Taste.curve(Taste.load(), hp: cur.profile.name, scene: sc)
        func taste(_ lo: Double, _ hi: Double) -> Double { tc.map { Taste.group($0, lo, hi) } ?? 0 }
        func cl(_ v: Double) -> Double { let x = (max(-3, min(3, v)) * 2).rounded() / 2; return abs(x) < 1 ? 0 : x }   // al massimo 3 dB; sotto 1 dB non si sente
        // fuori dalla zona morta di 2 dB, meta' della differenza; oltre 8 dB e' il carattere del disco: non si insegue
        func push(_ dev: Double) -> Double { abs(dev) > 8 || abs(dev) <= 2 ? 0 : -0.5 * (dev - (dev > 0 ? 2 : -2)) }
        let voice = sc == Advisor.voiceScene
        var gB = 0.0, gA = 0.0
        var notes: [String] = []
        // 0.48.9 non si combatte con gli altri: dove il disco va bene non taglia quello che Consigliere, bande o profilo aggiungono,
        // e dove il disco ne ha troppo non alza. Taglia solo se e' il disco ad averne troppo, alza solo se gli manca.
        func side(_ p: Double, _ v: Double) -> Double { p > 0 ? max(0, v) : p < 0 ? min(0, v) : max(0, v) }
        if !voice {
            let dm = labDamp   // 0.48.9 quanto hai saltato per zona: meno correzione dove dici spesso di no
            gB = cl(side(push(dB), push(dB) + taste(40, 160) - al.b) * dm[0])
            gA = cl(side(push(dT), push(dT) + taste(6000, 16000) - al.a) * dm[2])
            if dB < -8 { notes.append("pochi gravi di suo: carattere del disco, non li alzo") }
            if dB > 8 { notes.append("molti gravi di suo: carattere del disco") }
            if dT < -8 { notes.append("alti scuri di suo: carattere del disco, non li alzo") }
            if dT > 8 { notes.append("alti chiari di suo: carattere del disco") }
        }
        var gP = cl(side(push(dP), push(dP) + taste(2000, 4500) - al.p) * labDamp[1])
        // 0.48.9 la correzione ha gia' deciso per questo brano: sulle sue bande non si torna indietro, e non si contraddice
        if includeLab && labDecidedHere {
            let lg = labGains
            if lg[0] != 0 { gB = 0; notes.removeAll { $0.hasPrefix("pochi gravi") } }
            if lg[1] != 0 { gP = 0 }
            if lg[2] != 0 { gA = 0; notes.removeAll { $0.hasPrefix("alti scuri") } }
        }
        func why(_ dev: Double, _ already: Double, _ t: Double) -> String {   // 0.48.9 corto: non deve finire troncato
            if abs(dev) > 2 && abs(dev) <= 8 { return dev < 0 ? "il disco ne ha meno del tipico" : "il disco ne ha più del tipico" }
            if abs(already) >= 1.5 { return "per la catena" }
            return abs(t) >= 0.5 ? "tuo gusto" : "equilibrio"
        }
        var parts: [String] = []
        if gB != 0 { parts.append(String(format: "Bassi %+.1f dB", gB) + " (" + why(dB, al.b, taste(40, 160)) + ")") }
        if gP != 0 { parts.append(String(format: "Presenza %+.1f dB", gP) + " (" + why(dP, al.p, taste(2000, 4500)) + ")") }
        if gA != 0 { parts.append(String(format: "Alti %+.1f dB", gA) + " (" + why(dT, al.a, taste(6000, 16000)) + ")") }
        return ([gB, gP, gA], parts.map { $0.replacingOccurrences(of: "-", with: "−") }, notes, genre)
    }
    /// 0.48.9 la correzione ha gia' scelto per il brano che suona adesso
    var labDecidedHere: Bool { labMode != 0 && !LabMem.wait && LabMem.key == nowPlaying && !labChain.isEmpty }
    /// 0.48.9 i tre guadagni della correzione: bassi, presenza, alti
    /// 0.48.9 per bassi, presenza, alti: 1 = normale; ogni Salta su quella zona la riduce di un quarto (non sotto 0,25)
    var labDamp: [Double] {
        let v = d.array(forKey: "labDamp") as? [Double] ?? []
        return v.count == 3 ? v.map { max(0.25, min(1, $0)) } : [1, 1, 1]
    }
    var labGains: [Double] {
        var g = [0.0, 0.0, 0.0]
        for f in labChain { switch f.type { case "lowshelf": g[0] += f.gain; case "peaking": g[1] += f.gain; case "highshelf": g[2] += f.gain; default: break } }
        return g
    }
    /// che cosa migliorare in questo brano: nil finche' non ha ascoltato abbastanza
    func labWant() -> (f: [Filter], words: String)? {
        // 0.48.9 dopo il Consigliere (20 s): decide per ultimo, una volta sola
        guard advisor.heard >= 30, Date().timeIntervalSince(LabMem.keyAt) >= 30, let n = labNeed(includeLab: false) else { return nil }
        var f: [Filter] = []
        if n.g[0] != 0 { f.append(Filter(type: "lowshelf", freq: 110, gain: n.g[0], q: 0.7)) }
        if n.g[1] != 0 { f.append(Filter(type: "peaking", freq: 2800, gain: n.g[1], q: 0.9)) }
        if n.g[2] != 0 { f.append(Filter(type: "highshelf", freq: 8000, gain: n.g[2], q: 0.7)) }
        // 0.48.9 corto: si legge intero nello stato; le note sul carattere del disco vanno nel registro
        let words: String = n.parts.isEmpty ? "niente da cambiare (\(n.genre))" : n.parts.joined(separator: " · ")
        for t in n.notes { labNote(t) }
        return (f, words)
    }

    /// 0.48.9 i filtri salvati anche a correzione spenta (labChain da spenta da' vuoto)
    private var labRaw: [Filter] {
        guard let x = d.data(forKey: "labFilters"), let f = try? JSONDecoder().decode([Filter].self, from: x) else { return [] }
        return f
    }
    /// 0.48.9 segna com'era prima di un passo, per poterci tornare
    private func labPush(_ what: String, key: String? = nil) {
        LabMem.hist.append(LabMem.Step(mode: labMode, f: labRaw, words: labWords, what: what, key: key, prev: key.flatMap { labStored($0) }))
        if LabMem.hist.count > 100 { LabMem.hist.removeFirst(LabMem.hist.count - 100) }
    }
    private func labForget(_ key: String, _ prev: LabSave?) {
        var m = d.dictionary(forKey: "labStore") as? [String: Data] ?? [:]
        m[key] = prev.flatMap { try? JSONEncoder().encode($0) }
        d.set(m, forKey: "labStore")
    }
    private func labSet(_ f: [Filter], _ words: String) {
        dioChange {   // a volume pari
            d.set(try? JSONEncoder().encode(f), forKey: "labFilters")
            d.set(words, forKey: "labWords")
        }
        pkAt0 = 0
        applySetup(); refreshCurve(); saveState(); frontRefresh()
    }
    private func labStored(_ key: String) -> LabSave? {
        if d.integer(forKey: "labStoreVer") != 3 { d.removeObject(forKey: "labStore"); d.set(3, forKey: "labStoreVer") }   // 0.48.9 formula nuova: le scelte vecchie (fino a 4 dB) si rifanno
        guard let m = d.dictionary(forKey: "labStore") as? [String: Data], let x = m[key] else { return nil }
        return try? JSONDecoder().decode(LabSave.self, from: x)
    }
    private func labRemember(_ key: String, _ s: LabSave) {
        var m = d.dictionary(forKey: "labStore") as? [String: Data] ?? [:]
        if m.count > 400 { m = [:] }   // si riparte, senza crescere per sempre
        m[key] = try? JSONEncoder().encode(s)
        d.set(m, forKey: "labStore")
    }

    // ---- i tre tasti ----
    /// 0.48.9 attiva: 1 solo il brano in ascolto, 3 tutti i brani da qui in poi
    var labActive: Bool { labMode == 1 || labMode == 3 }
    func labApply(all: Bool) {
        let m = all ? 3 : 1
        if labMode != m { labPush(all ? "A tutti i brani" : "Applica al brano") }
        d.set(m, forKey: "labMode")
        LabMem.key = nowPlaying; LabMem.keyAt = .distantPast; LabMem.wait = true
        labNote(all ? "A tutti i brani: miglioro questo e ogni brano nuovo, a volume pari" : "Applica: miglioro il brano in ascolto, a volume pari")
        diaryEvent("Correzione del Laboratorio: accesa " + (all ? "su tutti i brani" : "su questo brano"), who: "Tu")
        flash("Laboratorio: ascolto questo brano e lo correggo entro 30 secondi")
        labTick()
    }
    func labStop() {
        guard labActive else { return }
        labPush("Stop")
        d.set(2, forKey: "labMode"); LabMem.wait = false
        labNote("Stop: la correzione resta solo su questo brano" + (labChain.isEmpty ? " (nessuna)" : ": " + labWords))
        flash("Laboratorio: correzione ferma. Resta su questo brano, al prossimo si toglie")
        frontRefresh()
    }
    /// 0.48.9 Salta: questo suggerimento no. Il brano resta com'era senza correzione (anche se non era ancora decisa),
    /// non se la riprende, e con «A tutti i brani» si va avanti col prossimo. Dove dici di no, la correzione impara a fare meno.
    func labSkip() {
        guard labActive || labMode == 2 else { flash("Laboratorio: niente da saltare"); return }
        let key = nowPlaying
        let g = labGains
        var st = LabMem.Step(mode: labMode, f: labRaw, words: labWords, what: "Salta", key: key.isEmpty ? nil : key, prev: key.isEmpty ? nil : labStored(key))
        st.damp = labDamp; st.wait = LabMem.wait
        LabMem.hist.append(st)
        if g.contains(where: { $0 != 0 }) {
            var dm = labDamp
            for i in 0..<3 where g[i] != 0 { dm[i] = max(0.25, dm[i] * 0.75) }
            d.set(dm, forKey: "labDamp")
        }
        labSet([], "")
        if !key.isEmpty { labRemember(key, LabSave(f: [], words: "saltata da te")) }
        LabMem.key = key; LabMem.wait = false
        let what = g.contains(where: { $0 != 0 }) ? "saltata" : (st.wait ? "non la faccio su questo brano" : "niente da saltare, ma ne tengo conto")
        let msg = "Salta: " + what + (labMode == 3 ? " · continuo con il prossimo brano" : "")
        labNote(msg); diaryEvent("Correzione del Laboratorio: " + msg, who: "Tu"); flash("Laboratorio: " + msg)
    }
    /// 0.48.9 un passo indietro a ogni pressione, finche' ce ne sono; alla fine come prima del primo Applica
    func labUndo() {
        guard let s = LabMem.hist.popLast() else {
            if labMode != 0 {   // passi persi (Tales riaperto): si spegne e basta
                labSet([], ""); d.set(0, forKey: "labMode"); LabMem.wait = false; LabMem.key = "\u{1}"
                labNote("Annulla: tornato come prima"); flash("Laboratorio: correzione tolta, tornato come prima")
            } else { flash("Laboratorio: niente altro da annullare") }
            return
        }
        if let k = s.key { labForget(k, s.prev) }   // il brano non si riprende la correzione tolta
        if let dm = s.damp { d.set(dm, forKey: "labDamp") }   // Salta annullato: anche il «no» imparato torna com'era
        d.set(s.mode, forKey: "labMode")
        labSet(s.f, s.words)
        LabMem.key = nowPlaying; LabMem.wait = s.wait   // su questo brano non decide di nuovo da sola (tranne un Salta fatto mentre ascoltava)
        if s.wait { LabMem.keyAt = .distantPast }
        if s.mode == 0 { LabMem.key = "\u{1}" }
        let left = LabMem.hist.count
        let msg = "Annulla: tolto «\(s.what)»" + (left > 0 ? " · ancora \(left) passi indietro" : " · tornato come prima di Applica")
        labNote(msg)
        diaryEvent("Correzione del Laboratorio: " + msg, who: "Tu")
        flash("Laboratorio: " + msg)
    }
    /// ogni 2 s mentre e' attiva, anche a finestra chiusa
    func labTick() {
        // 0.48.9 dopo Stop la correzione vale solo per il brano in cui l'hai fermata: al brano dopo si toglie
        if labMode == 2, audio.running, powered, !labRaw.isEmpty, nowPlaying != LabMem.key {
            LabMem.key = nowPlaying
            labSet([], "")
            labNote("Brano nuovo dopo Stop: correzione tolta")
            return
        }
        guard labActive, audio.running, powered else { return }
        let key: String = nowPlaying
        if key != LabMem.key && labMode == 1 {   // 0.48.9 vale solo per il brano in cui hai premuto Applica: al brano dopo si spegne
            LabMem.key = key; LabMem.wait = false
            labSet([], ""); d.set(0, forKey: "labMode")
            labNote("Brano nuovo: correzione tolta (Applica per correggere anche questo)")
            frontRefresh()
            return
        }
        if key != LabMem.key {   // 3: tutti i brani, ognuno con la sua (rimessa se gia' decisa)
            LabMem.key = key; LabMem.keyAt = Date()
            if !key.isEmpty, let s = labStored(key) {
                LabMem.wait = false
                labSet(s.f, s.words)
                labNote("«\(key)»: rimessa la sua correzione · " + s.words)
            } else {
                if !labRaw.isEmpty { labSet([], "") }
                LabMem.wait = true
                labNote(key.isEmpty ? "Audio senza titolo: ascolto…" : "«\(key)»: ascolto 30 secondi…")
            }
            return
        }
        guard LabMem.wait, let w = labWant() else { return }
        LabMem.wait = false
        if !w.f.isEmpty { labPush(key.isEmpty ? "correzione" : "correzione di «\(key)»", key: key.isEmpty ? nil : key) }
        labSet(w.f, w.words)
        if !key.isEmpty { labRemember(key, LabSave(f: w.f, words: w.words)) }
        labNote((w.f.isEmpty ? "Niente da cambiare: " : "Applicata: ") + w.words)
        if !w.f.isEmpty { diaryEvent("Laboratorio: " + w.words, who: "Laboratorio") }
    }
}
