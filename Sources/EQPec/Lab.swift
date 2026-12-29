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
    static let probe = ColorProbe()   // 0.49.3 motore di prova suo, per il tono di Palette e nastro
    static var colCache: [Data: [Double]] = [:]
    /// 0.48.9 i passi fatti, per Annulla che torna indietro uno alla volta
    struct Step { var mode: Int; var f: [Filter]; var words: String; var what: String; var key: String?; var prev: LabSave?; var damp: [Double]? = nil; var wait = false
        var proposal: (key: String, f: [Filter], words: String)? = nil
        var doneKey: String? = nil; var doneOld: String? = nil }   // 0.49.2 Fatto e Salta: com'era segnato prima il brano
    /// 0.48.9 la proposta pronta per il brano, non ancora applicata
    static var proposal: (key: String, f: [Filter], words: String)?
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
        case 0: return "Spenta. Premi Inizia: ascolto il brano 30 secondi e ti propongo cosa migliorare. Non cambio niente finché non premi Applica."
        case 2: return "Ferma (Stop): nessuna analisi" + (labChain.isEmpty ? "." : ". Su questo brano resta " + labWords + ", al prossimo si toglie.")
        case 4:
            if LabMem.wait { return "In analisi · ascolto il brano (30 secondi)…" }
            if let p = LabMem.proposal, p.key == nowPlaying { return p.f.isEmpty ? "Proposta: niente da cambiare su questo brano." : "Proposta: " + p.words + ". Applica al brano, A tutti i brani o Salta." }
            if let dn = labDone { return (dn == "fatto" ? "Fatto da te" : "Saltato") + ": su questo brano non chiedo altro. In analisi il prossimo." }
            return "In analisi · il prossimo brano"
        default:
            let all = labMode == 3
            if LabMem.wait { return (all ? "Tutti i brani" : "Questo brano") + " · ascolto (30 secondi), poi la applico…" }
            return (all ? "Tutti i brani · questo: " : "Su questo brano · ") + (labWords.isEmpty ? "niente da cambiare" : labWords) + (all ? "" : ". Al prossimo si toglie.")
        }
    }
    var labStatusShort: String {
        switch labMode {
        case 0: return ""
        case 2: return " · Laboratorio: fermo"
        case 4: return LabMem.wait ? " · Laboratorio: ascolto…" : (LabMem.proposal.map { $0.f.isEmpty ? " · Laboratorio: niente da proporre" : " · Laboratorio: proposta pronta" } ?? " · Laboratorio: in analisi")
        default: return LabMem.wait ? " · Laboratorio: ascolto…" : (labChain.isEmpty ? " · Laboratorio: attivo" : " · Laboratorio: " + labChain.map { String(format: "%@ %+.1f", $0.type == "lowshelf" ? "bassi" : $0.type == "peaking" ? "presenza" : "alti", $0.gain) }.joined(separator: ", ").replacingOccurrences(of: "-", with: "−"))
        }
    }
    private func labNote(_ t: String) {
        let f = DateFormatter(); f.dateFormat = "HH:mm"
        LabMem.log.append(f.string(from: Date()) + "  " + t)
        if LabMem.log.count > 20 { LabMem.log.removeFirst(LabMem.log.count - 20) }
        Log.write("Laboratorio: " + t)
    }

    /// 0.49.4 il tono (dB rispetto a 1 kHz) di Palette, toni e nastro, DAC. Si ricalcola solo se cambia una regolazione
    func colorParts(_ fr: [Double]) -> [(name: String, v: [Double])] {
        let fs: Double = audio.sampleRate > 0 ? audio.sampleRate : 44100
        let a = DACPanel.shared.analogSetting()
        var pal = a, ton = a
        pal.bax_bass = 0; pal.bax_treble = 0; pal.pul_low_boost = 0; pal.pul_low_atten = 0; pal.pul_high_boost = 0; pal.pul_high_atten = 0; pal.tape_on = 0; pal.harm_type = 0
        ton.palette = (0, 0, 0, 0, 0, 0); ton.harm_type = 0
        let dac = DACPanel.shared.dacSetting()
        func key<T>(_ tag: UInt8, _ x: T) -> Data {
            var k = Data([tag, UInt8(min(255, fr.count))])
            withUnsafeBytes(of: x) { k.append(contentsOf: $0) }
            withUnsafeBytes(of: fs) { k.append(contentsOf: $0) }
            return k
        }
        func get(_ k: Data, _ make: () -> [Double]) -> [Double] {
            if let v = LabMem.colCache[k] { return v }
            let v = make()
            if LabMem.colCache.count > 60 { LabMem.colCache = [:] }
            LabMem.colCache[k] = v
            return v
        }
        return [(name: "Palette", v: get(key(1, pal)) { LabMem.probe.response(pal, fs, fr) }),
                (name: "Toni e nastro", v: get(key(2, ton)) { LabMem.probe.response(ton, fs, fr) }),
                (name: "DAC", v: get(key(3, dac)) { LabMem.probe.response(dac: dac, fs, fr) })]
    }

    // ---- 0.49.4 quello che hai mosso a mano resta fermo: qui si vede e si ridà ----
    static let handKeys: [String] = ["DAC", "Timbro", "Armoniche", "Palette", "Nastro", "Analogico"]
    var handFixed: [String] { sup.on ? Self.handKeys.filter { sup.mode($0) == .fixed } : [] }
    func handRefresh() {
        let f = handFixed, old = d.stringArray(forKey: "handOld") ?? []
        let sg = labMode == 1 ? 1 : labMode == 3 ? 2 : 0   // 0.49.6 OK automatico
        if autoOkSeg.selectedSegment != sg { autoOkSeg.selectedSegment = sg }
        handButton.isHidden = f.isEmpty && old.isEmpty
        handButton.title = !f.isEmpty ? "Ridai al Demiurgo: " + f.joined(separator: ", ") : "Rimetti i miei: " + old.joined(separator: ", ")
    }
    @objc func handPressed() {
        let f = handFixed
        if !f.isEmpty {
            var keep: [String: Any] = [:]
            for k in Self.supKeys where !["advisorAuto", "advisorDSP"].contains(k) { if let o = d.object(forKey: k) { keep[k] = o } }
            d.set(keep, forKey: "handVals"); d.set(f, forKey: "handOld")
            for s in f { sup.setMode(s, .auto); supModeChanged(s, .auto, quiet: true) }
            sup.log("ridato al Demiurgo: " + f.joined(separator: ", "))
            flash("Ridato al Demiurgo: " + f.joined(separator: ", ") + ". Cambia piano, in circa un minuto")
        } else if let old = d.stringArray(forKey: "handOld"), !old.isEmpty {
            var put: [String: Any] = [:]
            for (k, x) in d.dictionary(forKey: "handVals") ?? [:] {
                if let s = supScenario(ofKey: k), old.contains(s) { put[k] = Supervisor.typed(k, x) }
            }
            DACPanel.shared.supSet(put)
            for s in old { sup.setMode(s, .fixed) }
            d.removeObject(forKey: "handOld"); d.removeObject(forKey: "handVals")
            sup.log("rimessi i tuoi valori: " + old.joined(separator: ", "))
            flash("Rimessi i tuoi valori: " + old.joined(separator: ", "))
        }
        // 0.49.5 la proposta era fatta col suono di prima: si rifa' quando il cambio lento e' finito (circa un minuto)
        LabMem.proposal = nil
        if labMode == 4 { LabMem.wait = true; LabMem.keyAt = Date().addingTimeInterval(40) }
        handRefresh(); frontRefresh()
    }

    /// quanto la catena fa gia' (senza lo strato del Laboratorio) a bassi, presenza e alti, rispetto a 1 kHz
    func labAlready(includeLab: Bool = false) -> (b: Double, p: Double, a: Double) {
        var parts: [(Double) -> Double] = []
        let c = cur
        if !c.profile.filters.isEmpty && !hpMute {   // un profilo misurato corregge la cuffia: non conta. I tuoi cursori a orecchio si'
            var fl: [Filter] = hpMeasured(c.profile) ? [] : c.profile.filters.filter { $0.enabled }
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
        // 0.49.3 anche Palette, toni, Pultec e nastro: prima non contavano, e chiedeva bassi che la catena dava gia'
        for q in colorParts(fr) { for i in 0..<min(g.count, q.v.count) { g[i] += q.v[i] } }
        let pts: [Filter] = c.points.filter { !$0.isFlat }.map { $0.filter }   // 0.49.4 anche i Punti della scheda Bande
        parts.append { f in pts.reduce(0.0) { $0 + $1.dbAt(f) } }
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
            if dT > 2 { gA = min(0, gA) }   // 0.49.7 disco gia' chiaro: non rialza gli alti contro il taglio del Consigliere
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
        if d.integer(forKey: "labStoreVer") != 4 { d.removeObject(forKey: "labStore"); d.set(4, forKey: "labStoreVer") }   // 0.49.7 (e 0.48.9) formula nuova: le scelte vecchie (fino a 4 dB) si rifanno
        guard let m = d.dictionary(forKey: "labStore") as? [String: Data], let x = m[key] else { return nil }
        return try? JSONDecoder().decode(LabSave.self, from: x)
    }
    private func labRemember(_ key: String, _ s: LabSave) {
        var m = d.dictionary(forKey: "labStore") as? [String: Data] ?? [:]
        if m.count > 400 { m = [:] }   // si riparte, senza crescere per sempre
        m[key] = try? JSONEncoder().encode(s)
        d.set(m, forKey: "labStore")
    }

    // ---- 0.49.2 «Fatto»: quello che chiedevi a me l'ho gia' fatto io ----
    /// "fatto" o "saltato" per il brano che suona: niente consigli ne' proposte su questo brano
    var labDone: String? { nowPlaying.isEmpty ? nil : (d.dictionary(forKey: "labDone") as? [String: String])?[nowPlaying] }
    private func labMark(_ key: String, _ v: String?) {
        guard !key.isEmpty else { return }
        var m = d.dictionary(forKey: "labDone") as? [String: String] ?? [:]
        if m.count > 400 { m = [:] }
        m[key] = v
        d.set(m, forKey: "labDone")
    }
    /// Fatto: le regolazioni a mano restano, la correzione gia' messa resta, e su questo brano non chiede piu' niente. Non impara nessun «no».
    func labDid() {
        let key = nowPlaying
        guard !key.isEmpty else { flash("Laboratorio: questo audio non ha un titolo, non posso ricordarlo"); return }
        var st = LabMem.Step(mode: labMode, f: labRaw, words: labWords, what: "Fatto", key: key, prev: labStored(key))
        st.wait = LabMem.wait; st.proposal = LabMem.proposal; st.doneKey = key; st.doneOld = labDone
        LabMem.hist.append(st)
        labMark(key, "fatto")
        if labChain.isEmpty { labRemember(key, LabSave(f: [], words: "fatto da te")) }   // «A tutti i brani» non lo rifa' sopra al tuo
        LabMem.proposal = nil
        if labMode != 0 { LabMem.key = key; LabMem.wait = false }
        labNote("Fatto da te: su questo brano non chiedo altro")
        diaryEvent("Laboratorio: fatto a mano su questo brano", who: "Tu")
        flash("Laboratorio: ok, l'hai fatto tu. Su questo brano non chiedo altro")
        frontRefresh()
    }

    // ---- i tasti ----
    // 0.48.9 Inizia avvia l'ascolto: per ogni brano, dopo 30 secondi, prepara una proposta e la mostra, senza cambiare niente.
    // Senza Inizia nessuna analisi e nessun cambiamento. Applica al brano mette la proposta su questo brano;
    // A tutti i brani la mette e poi fa lo stesso da sola su ogni brano nuovo. Salta: questa proposta no.
    /// stati: 0 spenta, 4 in analisi (solo proposte), 1 applicata al brano, 3 tutti i brani, 2 ferma
    var labActive: Bool { labMode == 1 || labMode == 3 }
    var labListening: Bool { labMode == 1 || labMode == 3 || labMode == 4 }
    func labStart() {
        guard labMode == 0 || labMode == 2 else { flash("Laboratorio: sto già ascoltando"); return }
        labPush("Inizia")
        labMark(nowPlaying, nil)   // lo chiedi tu: il brano si riascolta
        d.set(4, forKey: "labMode")
        LabMem.key = nowPlaying; LabMem.keyAt = Date(); LabMem.wait = true; LabMem.proposal = nil
        labNote("Inizia: ascolto il brano e ti propongo una correzione (non cambio niente da solo)")
        flash("Laboratorio: ascolto 30 secondi, poi ti propongo cosa migliorare")
        labTick()
    }
    func labApply(all: Bool) {
        guard labListening else { flash("Laboratorio: prima premi Inizia, così ascolto il brano e preparo la proposta"); return }
        let m = all ? 3 : 1
        labMark(nowPlaying, nil)
        if labMode != m { labPush(all ? "A tutti i brani" : "Applica al brano") }
        d.set(m, forKey: "labMode")
        if let p = LabMem.proposal, p.key == nowPlaying {
            labPut(p.f, p.words, key: p.key)
            flash("Laboratorio: applicata · " + p.words)
        } else {
            flash("Laboratorio: la proposta non è ancora pronta, la applico appena lo è")
        }
        labNote(all ? "A tutti i brani: questo e ogni brano nuovo, a volume pari" : "Applica al brano: solo questo, a volume pari")
        diaryEvent("Correzione del Laboratorio: " + (all ? "su tutti i brani" : "su questo brano"), who: "Tu")
        frontRefresh()
    }
    /// 0.49.6 OK automatico: 0 spento, 1 questo brano, 2 tutti i brani. Non serve Inizia: ascolta 30 secondi e applica da solo, senza chiedere
    func labAuto(_ k: Int) {
        guard k > 0 else {
            if labActive { labStop() }
            handRefresh(); return
        }
        let all = k == 2, m = all ? 3 : 1
        guard labMode != m else { return }
        if labMode == 4, let p = LabMem.proposal, p.key == nowPlaying { labApply(all: all); handRefresh(); return }   // la proposta c'e' gia'
        let listening = labListening && LabMem.wait && LabMem.key == nowPlaying
        let decided = labActive && !LabMem.wait && LabMem.key == nowPlaying   // su questo brano ha gia' deciso
        labPush("OK automatico")
        LabMem.hist[LabMem.hist.count - 1].wait = listening
        if labMode == 0 && !labRaw.isEmpty { labSet([], "") }   // resti di prima: non devono riaccendersi
        labMark(nowPlaying, nil)
        d.set(m, forKey: "labMode")
        if !decided {
            LabMem.key = nowPlaying; LabMem.proposal = nil; LabMem.wait = true
            if !listening { LabMem.keyAt = Date() }
        }
        let t: String = all ? "OK automatico su tutti i brani: ascolto 30 secondi e applico da solo" : "OK automatico su questo brano" + (decided ? "" : ": ascolto 30 secondi e applico da solo")
        labNote(t); diaryEvent("Laboratorio: " + t, who: "Tu"); flash("Laboratorio: " + t)
        handRefresh(); frontRefresh()
    }
    /// mette la correzione sul brano e la ricorda
    private func labPut(_ f: [Filter], _ words: String, key: String) {
        if !f.isEmpty { labPush(key.isEmpty ? "correzione" : "correzione di «\(key)»", key: key.isEmpty ? nil : key) }
        labSet(f, words)
        if !key.isEmpty { labRemember(key, LabSave(f: f, words: words)) }
        LabMem.proposal = nil
        labNote((f.isEmpty ? "Niente da cambiare: " : "Applicata: ") + words)
        if !f.isEmpty { diaryEvent("Laboratorio: " + words, who: "Laboratorio") }
    }
    func labStop() {
        guard labListening else { return }
        labPush("Stop")
        d.set(2, forKey: "labMode"); LabMem.wait = false; LabMem.proposal = nil
        labNote("Stop: niente più analisi" + (labChain.isEmpty ? "" : "; la correzione resta solo su questo brano: " + labWords))
        flash("Laboratorio: fermo. Nessuna analisi" + (labChain.isEmpty ? "" : ", la correzione resta su questo brano e al prossimo si toglie"))
        frontRefresh()
    }
    /// Salta: questa proposta (o correzione) no. Il brano resta senza, non se la riprende, l'ascolto va avanti col prossimo.
    /// Dove dici di no, la correzione impara a fare meno.
    func labSkip() {
        let key = nowPlaying
        if labMode == 0 {   // 0.49.2 solo il consiglio: niente da togliere, su questo brano non lo ripeto
            guard !key.isEmpty else { flash("Laboratorio: niente da saltare"); return }
            var st = LabMem.Step(mode: 0, f: labRaw, words: labWords, what: "Salta", key: nil, prev: nil)
            st.doneKey = key; st.doneOld = labDone
            LabMem.hist.append(st)
            labMark(key, "saltato")
            labNote("Salta: su questo brano non lo ripeto"); flash("Laboratorio: saltato, su questo brano non lo ripeto")
            return
        }
        var g = labGains
        if !g.contains(where: { $0 != 0 }), let p = LabMem.proposal, p.key == key { g = Self.gainsOf(p.f) }
        var st = LabMem.Step(mode: labMode, f: labRaw, words: labWords, what: "Salta", key: key.isEmpty ? nil : key, prev: key.isEmpty ? nil : labStored(key))
        st.damp = labDamp; st.wait = LabMem.wait; st.proposal = LabMem.proposal
        if !key.isEmpty { st.doneKey = key; st.doneOld = labDone }
        LabMem.hist.append(st)
        labMark(key, "saltato")
        if g.contains(where: { $0 != 0 }) {
            var dm = labDamp
            for i in 0..<3 where g[i] != 0 { dm[i] = max(0.25, dm[i] * 0.75) }
            d.set(dm, forKey: "labDamp")
        }
        labSet([], ""); LabMem.proposal = nil
        if !key.isEmpty { labRemember(key, LabSave(f: [], words: "saltata da te")) }
        LabMem.key = key; LabMem.wait = false
        if labMode == 1 { d.set(4, forKey: "labMode") }   // si torna a sole proposte
        let msg = "Salta: " + (g.contains(where: { $0 != 0 }) ? "questa no" : "niente su questo brano") + (labMode == 2 ? "" : " · ascolto il prossimo brano")
        labNote(msg); diaryEvent("Correzione del Laboratorio: " + msg, who: "Tu"); flash("Laboratorio: " + msg)
        frontRefresh()
    }
    static func gainsOf(_ fl: [Filter]) -> [Double] {
        var g = [0.0, 0.0, 0.0]
        for f in fl { switch f.type { case "lowshelf": g[0] += f.gain; case "peaking": g[1] += f.gain; case "highshelf": g[2] += f.gain; default: break } }
        return g
    }
    /// un passo indietro a ogni pressione, finche' ce ne sono; alla fine come prima di Inizia
    func labUndo() {
        guard let s = LabMem.hist.popLast() else {
            if labMode != 0 {   // passi persi: si spegne e basta
                labSet([], ""); d.set(0, forKey: "labMode"); LabMem.wait = false; LabMem.key = "\u{1}"; LabMem.proposal = nil
                labNote("Annulla: tornato come prima"); flash("Laboratorio: correzione tolta, tornato come prima")
            } else { flash("Laboratorio: niente altro da annullare") }
            return
        }
        if let k = s.key { labForget(k, s.prev) }   // il brano non si riprende la correzione tolta
        if let k = s.doneKey { labMark(k, s.doneOld) }
        if let dm = s.damp { d.set(dm, forKey: "labDamp") }   // Salta annullato: anche il «no» imparato torna com'era
        d.set(s.mode, forKey: "labMode")
        labSet(s.f, s.words)
        LabMem.key = nowPlaying; LabMem.wait = s.wait; LabMem.proposal = s.proposal
        if s.wait { LabMem.keyAt = .distantPast }
        if s.mode == 0 { LabMem.key = "\u{1}"; LabMem.proposal = nil }
        let left = LabMem.hist.count
        let msg = "Annulla: tolto «\(s.what)»" + (left > 0 ? " · ancora \(left) passi indietro" : " · tornato come prima di Inizia")
        labNote(msg)
        diaryEvent("Correzione del Laboratorio: " + msg, who: "Tu")
        flash("Laboratorio: " + msg)
        frontRefresh()
    }
    /// ogni 2 s, anche a finestra chiusa
    func labTick() {
        // dopo Stop la correzione vale solo per il brano in cui l'hai fermata: al brano dopo si toglie
        if labMode == 2, audio.running, powered, !labRaw.isEmpty, nowPlaying != LabMem.key {
            LabMem.key = nowPlaying
            labSet([], "")
            labNote("Brano nuovo dopo Stop: correzione tolta")
            return
        }
        guard labListening, audio.running, powered else { return }
        let key: String = nowPlaying
        if key != LabMem.key {
            LabMem.key = key; LabMem.keyAt = Date(); LabMem.proposal = nil
            if labMode == 1 {   // applicata solo al brano di prima: si toglie, si torna a sole proposte
                labSet([], ""); d.set(4, forKey: "labMode")
                labNote("Brano nuovo: correzione di prima tolta")
            }
            if labMode == 3, !key.isEmpty, let sv = labStored(key) {   // tutti i brani: rimessa quella gia' decisa
                LabMem.wait = false
                labSet(sv.f, sv.words)
                labNote("«\(key)»: rimessa la sua correzione · " + sv.words)
                return
            }
            if !labRaw.isEmpty { labSet([], "") }
            if let dn = labDone {   // 0.49.2 brano gia' chiuso da te: non propongo
                LabMem.wait = false
                labNote("«\(key)»: " + dn + " da te, non propongo")
                frontRefresh()
                return
            }
            LabMem.wait = true
            labNote(key.isEmpty ? "Audio senza titolo: ascolto…" : "«\(key)»: ascolto 30 secondi…")
            frontRefresh()
            return
        }
        guard LabMem.wait, let w = labWant() else { return }
        LabMem.wait = false
        if labMode == 4 {   // solo proposta: si mostra, non si cambia niente
            LabMem.proposal = (key, w.f, w.words)
            labNote(w.f.isEmpty ? "Proposta: niente da cambiare" : "Proposta: " + w.words + " · Applica o Salta")
            if !w.f.isEmpty { flash("Laboratorio: proposta pronta · " + w.words) }
        } else {
            labPut(w.f, w.words, key: key)
        }
        frontRefresh()
    }
}
