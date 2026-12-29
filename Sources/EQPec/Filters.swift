import AppKit
import EQCore

/// Un filtro della scheda Filtri (0.11.0). Sta in A, in B e nei preset, separato dal profilo cuffia.
struct UserFilter: Codable, Equatable {
    var type = 0             // 0 peaking, 1 low shelf, 2 high shelf, 3 passa-alto, 4 passa-basso, 5 notch (come eqc_type)
    var freq = 1000.0
    var gain = 0.0
    var q = 1.0
    var slope = 0.7          // scaffali: pendenza S (0.3 dolce .. 1 ripida)
    var order = 12           // passa-alto / passa-basso: 12, 24, 48 dB/ottava
    var enabled = true

    static let typeNames = ["Campana", "Scaffale bassi", "Scaffale alti", "Passa-alto", "Passa-basso", "Taglio stretto"]   // 0.18.1 in italiano
    static let typeHelp = ["campana: alza o abbassa una zona", "scaffale: alza o abbassa tutti i bassi", "scaffale: alza o abbassa tutti gli alti",
                           "toglie sotto la frequenza", "toglie sopra la frequenza", "taglio stretto e profondo (risonanze, ronzii)"]
    static let orders = [12, 24, 48]
    static let slopes: [(String, Double)] = [("S 0.3 dolce", 0.3), ("S 0.5", 0.5), ("S 0.7", 0.7), ("S 1.0 ripida", 1.0)]

    var hasGain: Bool { type <= 2 }
    var hasQ: Bool { type == 0 || type == 5 || ((type == 3 || type == 4) && order == 12) }
    var isPass: Bool { type == 3 || type == 4 }
    var isShelf: Bool { type == 1 || type == 2 }

    var c: eqc_ufilter {
        eqc_ufilter(type: Int32(type), freq: freq, gain: gain, q: q, slope: isShelf ? slope : 0, order: Int32(order), enabled: enabled ? 1 : 0)
    }
    /// nuovo tipo: valori di partenza sensati, la frequenza resta
    mutating func setType(_ t: Int) {
        type = max(0, min(5, t))
        switch type {
        case 0: q = 1.0
        case 1, 2: slope = 0.7; q = 0.7071
        case 3: q = 0.7071; order = 24; if freq > 300 { freq = 30 }
        case 4: q = 0.7071; order = 24; if freq < 2000 { freq = 16000 }
        default: q = 10; gain = 0
        }
    }
    var summary: String {
        var s = "\(Self.typeNames[type]) \(DSPPanel.hz(freq))"
        if hasGain { s += " " + DSPPanel.db(gain) }
        if isPass { s += " \(order) dB/ott" }
        if isShelf { s += String(format: " S %.1f", slope) }
        if type == 0 || type == 5 { s += String(format: " Q %.1f", q) }
        return s
    }
    /// righe Equalizer APO (24 e 48 dB/ott = piu' filtri Butterworth in serie)
    var apo: [String] {
        guard enabled, !(hasGain && abs(gain) < 0.05) else { return [] }
        let fc = String(format: "Fc %.0f Hz", freq)
        func qs(_ v: Double) -> String { String(format: "Q %.4f", v) }
        switch type {
        case 1, 2:
            let A = pow(10, gain / 40), S = max(0.1, min(1, slope))
            return ["ON \(type == 1 ? "LSC" : "HSC") \(fc) Gain \(String(format: "%.1f", gain)) dB \(qs(1 / sqrt((A + 1 / A) * (1 / S - 1) + 2)))"]
        case 3, 4:
            let k = type == 3 ? "HPQ" : "LPQ"
            let list = order >= 48 ? [0.5098, 0.6013, 0.9000, 2.5629] : order >= 24 ? [0.5412, 1.3066] : [q]
            return list.map { "ON \(k) \(fc) \(qs($0))" }
        case 5: return ["ON NO \(fc) \(qs(q))"]
        default: return ["ON PK \(fc) Gain \(String(format: "%.1f", gain)) dB \(qs(q))"]
        }
    }
}

/// Esegue una chiusura quando un controllo AppKit cambia.
final class ActionBox: NSObject {
    let f: (Any) -> Void
    init(_ f: @escaping (Any) -> Void) { self.f = f }
    @objc func fire(_ s: Any) { f(s) }
}

/// Miniatura della curva di un gruppo (DSP, Filtri, Impianto) accanto alle schede: clic = apre la scheda.
final class GroupMini: FlippedView {
    let title: String
    let graph = MiniGraph()
    var onClick: (() -> Void)?
    var values: [Double] = [] { didSet { graph.kind = .freq(values); needsDisplay = true } }
    init(_ title: String) {
        self.title = title
        super.init(frame: .zero)
        addSubview(graph)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() { super.layout(); graph.frame = NSRect(x: 44, y: 2, width: bounds.width - 46, height: bounds.height - 4) }
    var peak: Double { values.map { abs($0) }.max() ?? 0 }
    override func draw(_ dirtyRect: NSRect) {
        let active = peak > 0.05
        Theme.panel.setFill(); NSBezierPath(roundedRect: bounds, xRadius: 5, yRadius: 5).fill()
        Theme.draw(title, at: NSPoint(x: 6, y: bounds.midY), size: 10, color: active ? Theme.text : Theme.dim, align: .left)
        graph.alphaValue = active ? 1 : 0.35
    }
    override func mouseDown(with e: NSEvent) { onClick?() }
}

/// Consigliere: ascolta la musica che arriva (prima dell'EQ) e il genere del brano, propone filtri di partenza.
/// Pensato per cuffie, IEM e Bluetooth (niente correzione della stanza, niente microfono).
final class Advisor {
    static var scenes: [String] { ["Scena: automatica"] + sceneNames.dropFirst() }
    struct Result {
        var ready = false
        var confident = false
        var scene = ""
        var why = ""
        var targets: [UserFilter] = Advisor.slots()
        var lines: [String] = []
        var hints: [String] = []
        var measure = ""          // i numeri: perche' propone poco o molto
        var dsp: [String: Double] = [:]   // 0.13.0 funzioni DSP proposte (nome -> quantita'), solo valori piccoli e sicuri
        var balanced = false
        var dev: [String: Double] = [:]   // 0.16.0 scarti dal tipico della scena (dB): bass, pres, sib, air
        // 0.18.3 quanto e' sicura la stima
        var fromTag = false        // genere dal brano di Musica (genere, titolo) o scelto da te: sicuro
        var speech = 0.0           // 0..1 quanto c'e' parlato (anche con musica sotto)
        var sceneAge = 0.0         // da quanti secondi la stima dal suono non cambia
    }
    struct Context {
        var genre = ""
        var title = ""            // titolo e artista del brano: aiutano quando il genere manca (es. "Mozart", "Sinfonia")
        var choice = 0
        var genreNote = ""        // perche' il genere manca (permesso, brano senza genere, nessun brano)
        var bassChainDb = 0.0     // quanto alzano gia' i bassi (70 Hz) bande, profilo, DSP e impianto
        var hasProfile = false
        var tasteP = 0.0, tasteA = 0.0   // 0.48.2 quanto il tuo profilo cuffia alza gia' presenza e alti (rispetto a 1 kHz): non si aggiunge sopra
        var elecOn = false, elecAmount = 1.0, spkOn = false, dessOn = false
        var voiceMode = false     // 0.13.4 interruttore «Voce»: con il parlato, chiarezza
        // 0.13.6 «Tutto il DSP»
        var all = false
        var macVolume = 1.0       // volume del Mac 0..1 (basso: Loudness, Compressore dolce)
        var crestDb = 14.0        // picco meno livello medio del brano (dB, media lunga): basso = brano molto compresso
        var limWorkDb = 0.0       // quanto ha lavorato il limitatore negli ultimi 15 s (dB, massimo)
        var protDb = 0.0          // protezione distorsione adesso (dB, <= 0)
        var owned: Set<String> = []   // funzioni DSP gia' accese dal Consigliere (restano finche' servono: niente accendi-spegni)
    }
    /// le funzioni in piu' con «Tutto il DSP» (oltre a De-esser, EQ dinamico, Brillantezza, Bassi+, Calore, Voce)
    static let allExtra = ["Presenza", "Bassi", "Acuti", "Loudness", "Respiro", "Punch", "Compressore", "Livello intelligente", "Anti-distorsione"]
    /// 5 posti fissi: passa-alto, scaffale bassi, campana medi-alti, scaffale alti, campana sibilanti.
    /// Posti fissi = nel motore ogni filtro resta al suo posto e cambia piano (niente clic).
    static func slots() -> [UserFilter] {
        [UserFilter(type: 3, freq: 15, gain: 0, q: 0.7071, slope: 0.7, order: 12, enabled: false),
         UserFilter(type: 1, freq: 100, gain: 0, q: 0.7071, slope: 0.7, order: 12, enabled: true),
         UserFilter(type: 0, freq: 3000, gain: 0, q: 1.0, slope: 0.7, order: 12, enabled: true),
         UserFilter(type: 2, freq: 8000, gain: 0, q: 0.7071, slope: 0.7, order: 12, enabled: true),
         UserFilter(type: 0, freq: 7000, gain: 0, q: 2.0, slope: 0.7, order: 12, enabled: true)]
    }

    // livelli medi rispetto ai medi (300 Hz-3 kHz), media di ~15 s
    private var rel: [String: Double] = [:]
    private(set) var heard = 0.0     // secondi di musica ascoltati

    // parlato: le frasi hanno pause brevi e frequenti (la musica classica no); serve una prova lunga e coerente
    private var midPeak = -120.0, dips: [Bool] = [], voiceRun = 0.0
    private(set) var voice = false

    private(set) var soundScene: Int?
    private var cand = -1, candTime = 0.0
    private(set) var speechScore = 0.0, sceneAge = 0.0   // 0.18.3
    func reset() { rel = [:]; heard = 0; midPeak = -120; dips = []; voiceRun = 0; voice = false; soundScene = nil; cand = -1; candTime = 0; speechScore = 0; sceneAge = 0 }
    /// cambi pausa <-> suono negli ultimi 30 s
    private var dipChanges: Int { zip(dips, dips.dropFirst()).filter { $0 != $1 }.count }

    func feed(_ b: [Double], dt: Double) {
        guard b.count > 10 else { return }
        func band(_ lo: Double, _ hi: Double) -> Double {
            var s = 0.0, n = 0.0
            for (i, v) in b.enumerated() { let f = 20 * pow(1000, (Double(i) + 0.5) / Double(b.count)); if f >= lo && f < hi { s += v; n += 1 } }
            return n > 0 ? s / n : -120
        }
        let mid = band(300, 3000)
        if heard > 0 {   // pause: il livello dei medi scende di 15 dB sotto il suo picco recente
            midPeak = max(mid, midPeak - 0.5)
            dips.append(mid < midPeak - 15); if dips.count > 60 { dips.removeFirst() }
        }
        guard mid > -90 else { return }   // silenzio: non impara (0.45.6: -70 scartava i passaggi piano)
        let now: [String: Double] = ["sub": band(20, 35) - mid, "bass": band(40, 150) - mid, "pres": band(2000, 5000) - mid,
                                     "sib": band(5000, 9000) - mid, "air": band(10000, 16000) - mid]
        // media veloce all'inizio (subito una proposta), poi lenta e stabile (~15 s): niente salti
        let k = min(1, dt / min(15, max(2, heard)))
        for (key, v) in now { rel[key] = rel[key].map { $0 + (v - $0) * k } ?? v }
        heard += dt
        // parlato solo con tutte le prove insieme, per almeno 12 s di fila; torna a Musica appena le prove mancano
        let voiceCand = (rel["bass"] ?? 14) < 6 && (rel["sib"] ?? -12) < -16 && (rel["pres"] ?? -7) > -12 && dipChanges >= 8
        voiceRun = voiceCand ? min(30, voiceRun + dt) : max(0, voiceRun - 2 * dt)
        if voiceRun >= 12 { voice = true } else if voiceRun <= 4 { voice = false }
        // 0.18.3 parlato anche con musica sotto (dialoghi di un video): pause frequenti nei medi e voce presente; media lenta
        let loose = dipChanges >= 6 && (rel["pres"] ?? -7) > -13 ? 1.0 : 0.0
        speechScore += (max(loose, voice ? 1 : 0) - speechScore) * min(1, dt / 20)
        sceneAge += dt
        // stima del genere dal suono (senza tag): cambia solo se la nuova stima resta uguale per 6 s
        let bs = rel["bass"] ?? 14, ps = rel["pres"] ?? -7, sb = rel["sib"] ?? -12, ar = rel["air"] ?? -20
        let est: Int
        if bs > 18 && ar > -22 { est = 5 }                      // bassi profondi e alti brillanti: elettronica
        else if bs > 16 { est = 4 }                             // bassi molto avanti: hip-hop / R&B
        else if ps > -4 && sb > -12 { est = 1 }                 // medi-alti densi e pieni: rock
        else if bs < 9 && ps < -8 && sb < -15 { est = 7 }       // pochi bassi, medi morbidi, niente spigoli: classica / orchestrale
        else if bs < 12 && ps < -6 { est = 8 }                  // leggero e morbido: acustica
        else { est = 2 }                                        // il resto: pop (valori leggeri)
        if heard < 6 { return }
        if est == soundScene { candTime = 0 }
        else if est == cand { candTime += dt; if candTime >= 6 || soundScene == nil { soundScene = est; candTime = 0; sceneAge = 0 } }
        else { cand = est; candTime = dt; if soundScene == nil && heard >= 8 { soundScene = est; sceneAge = 0 } }
    }

    /// classica riconosciuta dal titolo o dall'artista (quando il brano non ha genere)
    static func classicalByTitle(_ t: String) -> Bool {
        let s = " " + t.lowercased() + " "
        let words = ["mozart", "bach", "beethoven", "chopin", "vivaldi", "brahms", "schubert", "haydn", "handel", "händel", "tchaikovsky", "čajkovskij",
                     "debussy", "ravel", "verdi", "puccini", "rossini", "liszt", "mahler", "dvořák", "dvorak", "schumann", "mendelssohn", "bruckner",
                     "symphony", "sinfonia", "concerto", "sonata", "quartet", "quartetto", "nocturne", "notturno", "prelude", "preludio", "fugue",
                     "fuga", "adagio", "allegro", "andante", "largo", " op. ", " op ", " k. ", " kv ", " bwv ", " rv ", "orchestra", "philharmon", "filarmonic"]
        return words.contains { s.contains($0) }
    }

    // scene: 0 automatica, 1 Rock, 2 Pop, 3 Metal, 4 Hip-hop / R&B, 5 Elettronica / EDM, 6 Jazz / Blues,
    //        7 Classica / Orchestrale, 8 Acustica / Folk, 9 Voce / Podcast, 10 Cinema
    static let sceneNames = ["Musica", "Rock", "Pop", "Metal", "Hip-hop / R&B", "Elettronica / EDM", "Jazz / Blues",
                             "Classica / Orchestrale", "Acustica / Folk", "Voce / Podcast", "Cinema"]
    static let voiceScene = 9, classicScene = 7
    static func sceneOf(genre g: String) -> Int? {
        let s = g.lowercased()
        if s.isEmpty || s == "?" { return nil }
        func has(_ w: [String]) -> Bool { w.contains { s.contains($0) } }
        if has(["spoken", "podcast", "audiobook", "audiolibr", "parlato", "talk", "comedy", "news", "audiolivre"]) { return 9 }
        if has(["soundtrack", "colonna sonora", "film", "movie", "score", "cinema", "tv"]) { return 10 }
        if has(["metal", "hardcore", "hard rock", "grindcore", "thrash"]) { return 3 }
        if has(["hip hop", "hip-hop", "rap", "r&b", "rnb", "soul", "funk", "trap", "urban"]) { return 4 }
        if has(["electro", "elettronic", "dance", "house", "techno", "edm", "trance", "dubstep", "drum", "ambient", "disco"]) { return 5 }
        if has(["jazz", "blues", "swing", "bossa", "fusion", "brasil", "brazil", "samba"]) { return 6 }   // 0.49.7 «Brasiliana» (Take Ten) finiva in Pop
        if has(["classic", "classica", "opera", "baroque", "barocc", "orchestr", "chamber", "camera", "sinfon", "symphon", "lirica", "piano"]) { return 7 }
        if has(["acoustic", "acustic", "folk", "country", "singer", "cantautor", "world", "celtic", "bluegrass"]) { return 8 }
        if has(["rock", "alternative", "indie", "grunge", "punk"]) { return 1 }
        return 2   // pop, italiana, latin e ogni altro genere: Pop (valori leggeri)
    }

    /// equilibrio tipico di una scena (livelli rispetto ai medi 300 Hz-3 kHz) e quanto si tollera sui bassi
    struct Ref { var bass, pres, sib, air, bassDead: Double }
    /// 0.14.8 Tono preferito (-2 caldo ... +2 chiaro): sposta gli obiettivi del Consigliere verso il gusto di chi ascolta
    static var tone: Double { max(-2, min(2, UserDefaults.standard.double(forKey: "advTone"))) }
    static func reference(_ sc: Int) -> Ref {
        var r = referenceBase(sc)
        let t = tone
        r.air += 2.0 * t; r.sib += 1.0 * t; r.pres += 0.75 * t; r.bass -= 1.0 * t
        return r
    }
    static func referenceBase(_ sc: Int) -> Ref {
        switch sc {
        case 1: return Ref(bass: 13, pres: -5, sib: -11, air: -20, bassDead: 2.5)    // Rock
        case 3: return Ref(bass: 12, pres: -4, sib: -10, air: -19, bassDead: 2.5)    // Metal
        case 4, 5: return Ref(bass: 17, pres: -7, sib: -12, air: -19, bassDead: 3)   // Hip-hop, Elettronica
        case 6: return Ref(bass: 14, pres: -7, sib: -13, air: -21, bassDead: 3)      // Jazz
        case 7: return Ref(bass: 16, pres: -9, sib: -15, air: -24, bassDead: 5)      // Classica: tollera molti piu' bassi (piano, archi, organo)
        case 8: return Ref(bass: 12, pres: -7, sib: -13, air: -21, bassDead: 3)      // Acustica
        case 9: return Ref(bass: 6, pres: -4, sib: -14, air: -24, bassDead: 3)       // Voce
        case 10: return Ref(bass: 16, pres: -7, sib: -13, air: -21, bassDead: 4)     // Cinema
        default: return Ref(bass: 14, pres: -7, sib: -12, air: -20, bassDead: 3)     // Pop, Musica
        }
    }

    /// 0.14.3 preset rapidi: valori piu' decisi, perche' si distinguano davvero (i valori prudenti di sceneTargets, +-1 dB,
    /// restano per il Consigliere automatico, che poi corregge da solo ascoltando)
    static func presetTargets(_ sc: Int) -> [UserFilter] {
        var t = slots()
        func hp(_ f: Double) { t[0].enabled = true; t[0].freq = min(40, f); t[0].order = 12 }
        switch sc {
        case 1: hp(30); t[1].gain = 3; t[2].gain = 1.5; t[3].gain = 1                              // Rock: bassi pieni, chitarre avanti
        case 2: hp(30); t[1].gain = 2.5; t[2].gain = 2; t[3].gain = 2.5                            // Pop: brillante, voce avanti
        case 3: hp(35); t[1].gain = 2; t[2].gain = -3; t[3].gain = 1.5                             // Metal: meno durezza, piu' aria
        case 4: hp(25); t[1].freq = 80; t[1].gain = 5; t[2].gain = -1; t[3].gain = 1               // Hip-hop / R&B: basso profondo
        case 5: hp(25); t[1].freq = 70; t[1].gain = 5; t[3].gain = 3                               // Elettronica: sub e alti scintillanti
        case 6: hp(25); t[1].gain = 3; t[2].freq = 2500; t[2].gain = -2; t[3].gain = 2.5           // Jazz: contrabbasso caldo, ottoni morbidi, piatti ariosi
        case 7: hp(20); t[1].gain = 1; t[2].gain = -1; t[3].gain = 1.5                             // Classica: archi meno duri, piu' sala
        case 8: hp(40); t[2].gain = 2; t[3].gain = 2                                               // Acustica / Folk: legno e corde in evidenza
        case 9: t[1].freq = 120; t[1].gain = -2; t[2].gain = 2                                     // Voce
        case 10: hp(25); t[1].freq = 80; t[1].gain = 4; t[3].gain = 2                              // Cinema
        default: hp(25)
        }
        return t
    }

    /// valori di partenza prudenti di una scena (anche per i preset rapidi): passa-alto, scaffale bassi, campana 3 kHz, scaffale alti
    static func sceneTargets(_ sc: Int) -> [UserFilter] {
        var t = slots()
        func hp(_ f: Double) { t[0].enabled = true; t[0].freq = min(40, f); t[0].order = 12 }   // 0.13.4: mai passa-alto ripido o alto
        // valori di partenza prudenti per ogni scena (hp, scaffale bassi, campana 3 kHz, scaffale alti)
        switch sc {
        case 1: hp(30); t[1].gain = 1.5                                     // Rock
        case 2: hp(30); t[1].gain = 1.5; t[2].gain = 1; t[3].gain = 1       // Pop
        case 3: hp(35); t[1].gain = 1; t[2].gain = -2                       // Metal: meno durezza
        case 4: hp(25); t[1].freq = 80; t[1].gain = 2.5; t[3].gain = 0.5    // Hip-hop / R&B
        case 5: hp(25); t[1].freq = 70; t[1].gain = 2.5; t[3].gain = 1.5    // Elettronica
        case 6: hp(25); t[1].gain = 2; t[2].freq = 2500; t[2].gain = -1; t[3].gain = 1.5   // Jazz: contrabbasso caldo, ottoni meno duri, piatti ariosi
        case 7: hp(20)                                                      // Classica: quasi piatto
        case 8: hp(40); t[2].gain = 1; t[3].gain = 1                        // Acustica / Folk
        case 9: t[1].freq = 120; t[1].gain = -2; t[2].gain = 2                // Voce: bassi giu' con uno scaffale, niente passa-alto
        case 10: hp(25); t[1].freq = 80; t[1].gain = 3; t[3].gain = 1.5     // Cinema
        default: hp(25)
        }
        return t
    }

    /// 0.49.7 quanto gli automatismi possono togliere agli alti, in tutto (dB): oltre e' il carattere del disco
    static let hiCutMax = 4.0
    func analyse(_ c: Context) -> Result {
        var r = Result()
        guard heard >= 3 else { r.why = heard > 0 ? "sto ascoltando la musica…" : "fai partire un brano: il Consigliere ascolta e propone"; return r }
        r.ready = true
        let bass = rel["bass"] ?? 14, pres = rel["pres"] ?? -7, sib = rel["sib"] ?? -12, air = rel["air"] ?? -20
        let tag = Self.sceneOf(genre: c.genre)
        // la classica dal titolo/album/artista vince su un genere che manca o e' generico
        let byTitle = Self.classicalByTitle(c.title) && (tag == nil || tag == 2) ? Self.classicScene : nil
        let known = byTitle ?? tag
        var sc = c.choice > 0 ? c.choice : (known ?? 0)
        var src = c.choice > 0 ? "scelta da te" : byTitle != nil ? "dal titolo del brano" : tag != nil ? "dal genere del brano (\(c.genre))" : ""
        if c.choice == 0 && known == nil {
            if voice { sc = Self.voiceScene; src = "stima dal suono: parlato confermato" }
            else if let e = soundScene { sc = e; src = "stima dal suono" }
            else { src = "stima dal suono in corso" }
            if !c.genreNote.isEmpty { src += " (\(c.genreNote))" }
        }
        // sicura: scelta da te, dal genere/titolo, oppure dal suono quando la stima e' stabile
        r.confident = c.choice > 0 || known != nil || (heard >= 10 && (soundScene != nil || voice))
        r.scene = Self.sceneNames[sc]
        r.why = src
        r.fromTag = c.choice > 0 || known != nil; r.speech = speechScore; r.sceneAge = sceneAge   // 0.18.3
        if !r.confident { r.why += " · sto ancora ascoltando, non cambio niente" }
        var t = Self.sceneTargets(sc)
        var notes: [String] = []
        // misure contro il tipico della scena (media lunga, ~15 s). I bassi contano anche quanto li alzano gia'
        // bande, DSP e impianto (il profilo cuffia no: corregge la cuffia, non la musica).
        let ref = Self.reference(sc)
        let dB = bass + c.bassChainDb - ref.bass, dP = pres - ref.pres, dS = sib - ref.sib, dA = air - ref.air
        r.dev = ["bass": dB, "pres": dP, "sib": dS, "air": dA]
        func corr(_ d: Double, _ dead: Double, _ k: Double) -> Double {   // proporzionale, fuori dalla zona morta, a mezzi dB
            let x = abs(d) <= dead ? 0 : -(d - (d > 0 ? dead : -dead)) * k
            return (x * 2).rounded() / 2
        }
        // 0.13.5 bassi: zona tranquilla piu' stretta (2 dB, classica 3,5), corregge l'80%, taglia a 150 Hz (prende anche il gonfio
        // 100-250 Hz) fino a -5 dB; senza profilo cuffia 1 dB in piu' quando sono gonfi. 0.16.2: niente tetto prudente, solo ±12 dB di sicurezza.
        let bassDead = sc == Self.classicScene ? 3.5 : min(ref.bassDead, 2)
        var cb = corr(dB, bassDead, 1.0)   // 0.16.2 correzione piena, senza tetto prudente
        // 0.26.2 se mancano di molto non e' un difetto del disco: in quel brano gli strumenti gravi non ci sono. Correzione piena fino a -9 dB, poi cala, da -15 niente
        if dB < -9 && cb > 0 {
            cb = (corr(-9, bassDead, 1.0) * max(0, min(1, (dB + 15) / 6)) * 2).rounded() / 2
            if dB < -12 { notes.append("quasi senza strumenti gravi: i bassi non li invento") }
        }
        if cb < 0 && !c.hasProfile { cb -= 1 }
        if cb != 0 {
            t[1].freq = cb < 0 ? 150 : t[1].freq
            t[1].gain = max(-12, min(12, t[1].gain + cb))
            notes.append(cb < 0 ? (c.bassChainDb > 3 ? String(format: "bassi già alzati di %.0f dB", c.bassChainDb) : "bassi sopra il tipico") : "bassi sotto il tipico")
        }
        if sc != 9 {
            let cp = corr(dP, 2, 0.8)   // 0.16.2 medi-alti nei due sensi: toglie la durezza, oppure apre i medi velati
            if cp < 0 { t[2].freq = 3000; t[2].gain = max(-12, t[2].gain + cp); t[2].q = cp <= -2 ? 1.8 : 1.4; notes.append("medi-alti aggressivi") }
            else if cp > 0 {
                let cpb = max(0, ((cp - max(0, c.tasteP)) * 2).rounded() / 2)   // 0.48.2 quello che il profilo cuffia alza gia' non si rialza
                if cpb > 0 { t[2].freq = 2500; t[2].gain = min(12, t[2].gain + cpb); t[2].q = 0.9; notes.append("medi velati") }
                else { notes.append(String(format: "medi velati, ma il profilo cuffia alza già la presenza di %.0f dB", c.tasteP)) }
            }
        }
        let cs = min(0, corr(dS, 2.5, 0.8))     // sibilanti: taglio stretto se forti
        if cs < 0 { t[4].gain = max(-12, cs); t[4].q = cs <= -2 ? 3.0 : 2.0; t[4].freq = cs <= -2 ? 7500 : 7000; notes.append("sibilanti") }
        if ![9].contains(sc) {
            var ca = corr(dA, 3, 0.8)
            // 0.47.3 come per i bassi: se gli alti mancano di molto, in quel brano non ci sono (strumenti scuri, passaggi piano). Alzarli porta su il fruscio: al massimo +4 dB, da -9 cala, da -15 niente
            if ca > 0 {
                ca = min(4, ca)
                if dA < -9 { ca = (ca * max(0, min(1, (dA + 15) / 6)) * 2).rounded() / 2 }
                if dA < -12 { notes.append("quasi senza alti: non li invento") }
                if c.tasteA > 0.5 {   // 0.48.2 il profilo cuffia li ha gia' alzati: non si somma
                    ca = max(0, ((ca - c.tasteA) * 2).rounded() / 2)
                    notes.append(String(format: "alti già alzati di %.0f dB dal profilo cuffia", c.tasteA))
                }
            }
            // alti: un tocco d'aria se spenti, poco meno se molto brillanti
            if ca != 0 { t[3].gain = max(-12, min(12, t[3].gain + ca)); notes.append(ca > 0 ? "alti spenti" : "alti molto brillanti") }
        }
        // 0.49.7 scaffale degli alti e taglio delle sibilanti si sommavano (fino a −12 dB l'uno): insieme al massimo hiCutMax
        let hiCut: Double = max(0, -t[3].gain) + max(0, -t[4].gain)
        if sc != Self.voiceScene && hiCut > Self.hiCutMax {
            let k: Double = Self.hiCutMax / hiCut
            for i in [3, 4] where t[i].gain < 0 { t[i].gain *= k }
            notes.append("alti chiari di suo: ne tolgo al massimo 4 dB")
        }
        // 0.13.4 Voce: con il parlato riconosciuto (o scelto), voce chiara e bassi puliti senza passa-alto
        if c.voiceMode && sc == Self.voiceScene {
            t[0].enabled = false
            t[1].type = 1; t[1].freq = 120; t[1].gain = -2.5
            t[2].freq = 3000; t[2].gain = 2.5; t[2].q = 0.9
            t[3].gain = 0
            t[4].freq = 7000; t[4].q = 2; t[4].gain = min(t[4].gain, -1.5)
            r.dsp["De-esser"] = max(r.dsp["De-esser"] ?? 0, 0.3); r.dsp["Voce"] = 2
            notes.append("Voce: parlato più chiaro")
        }
        for i in [2, 4] where t[i].gain > 0 { t[i].q = min(t[i].q, 0.9) }   // le aggiunte sempre larghe e dolci
        for i in 1..<t.count { t[i].gain = max(-12, min(12, t[i].gain)) }   // 0.16.2 solo il tetto di sicurezza di ±12 dB
        // DSP (solo se l'utente lo permette): poche funzioni sicure, a dosi piccole
        if cs < 0 { r.dsp["De-esser"] = cs <= -2 ? 0.4 : 0.25 }
        let cp0 = min(0, corr(dP, 2, 0.6))
        if sc != 9 && cp0 < 0 { r.dsp["EQ dinamico"] = cp0 <= -2 ? 4 : 3 }
        if ![7, 9].contains(sc), dA > -12, c.tasteA < 2, corr(dA, 3, 0.5) > 0 { r.dsp["Brillantezza"] = corr(dA, 3, 0.5) >= 1 ? 0.3 : 0.2 }
        if [0, 1, 2, 3, 4, 5, 10].contains(sc), cb > 0 { r.dsp["Bassi+"] = cb >= 1.5 ? 0.35 : 0.25 }
        if [6, 8].contains(sc), (min(0, corr(dP, 2, 0.6)) < 0 || corr(dA, 3, 0.5) < 0) { r.dsp["Calore"] = 2 }
        if c.all {   // 0.13.6 Tutto il DSP: solo quando i filtri non bastano o la situazione lo chiede, sempre poco
            if ![9].contains(sc), dP <= -3, c.tasteP < 2 { r.dsp["Presenza"] = dP <= -5 ? 1.5 : 1 }                       // medi-alti lontani
            // scaffale dei bassi gia' al massimo (i Bassi accesi contano gia' nella misura: restano finche' i bassi non sono sopra il tipico)
            if c.owned.contains("Bassi") ? cb >= 0 : (t[1].gain >= 3 && cb >= 2) { r.dsp["Bassi"] = 1.5 }
            if t[3].gain >= 3, dA <= -6, c.tasteA < 2 { r.dsp["Acuti"] = 1 }                                               // scaffale degli alti gia' al massimo
            if c.macVolume < 0.35 && sc != Self.voiceScene { r.dsp["Loudness"] = 0.3 }                      // volume basso: l'orecchio perde bassi e alti
            if [6, 7, 8].contains(sc) && r.confident && dP <= 2 && dS <= 2.5 { r.dsp["Respiro"] = 0.3 }      // jazz, classica, acustica: un po' d'aria e spazio
            if [1, 3, 4, 5].contains(sc) && c.crestDb < 9 { r.dsp["Punch"] = 0.2 }                         // brano molto compresso: attacchi un filo piu' netti
            if [7, 10].contains(sc) && c.macVolume < 0.35 && c.crestDb > 16 { r.dsp["Compressore"] = 1 }    // classica/cinema a volume basso: pianissimi udibili
            if sc == Self.voiceScene { r.dsp["Livello intelligente"] = 0.4 }                                // parlato: volume costante
            if c.limWorkDb > 3 || c.protDb < -0.3 { r.dsp["Anti-distorsione"] = 1 }                   // il limitatore lavora troppo
        }
        func sg(_ x: Double) -> String { (abs(x) < 0.5 ? "0" : String(format: "%+.0f", x)).replacingOccurrences(of: "-", with: "−") }
        r.measure = "Misura (media 15 s) rispetto al tipico di \(Self.sceneNames[sc]): bassi \(sg(dB)) dB · medi-alti \(sg(dP)) · sibilanti \(sg(dS)) · aria \(sg(dA))"
            + (abs(c.bassChainDb) >= 1 ? String(format: " · bassi già cambiati da bande/DSP/impianto: %+.0f dB", c.bassChainDb).replacingOccurrences(of: "-", with: "−") : "")
        if cb < 0 { r.measure += " → scaffale " + (String(format: "%.1f", t[1].gain).replacingOccurrences(of: "-", with: "−").replacingOccurrences(of: ".", with: ",")) + " dB sotto 150 Hz" }
        r.balanced = cb == 0 && dP <= 2 && dS <= 2.5 && abs(dA) <= 3
        if !notes.isEmpty { r.why += " · " + notes.joined(separator: ", ") }
        t[0].order = 12; t[0].freq = min(40, t[0].freq)   // 0.13.4: niente tagli profondi dei bassi
        r.targets = t
        r.lines = t.filter { $0.enabled && ($0.isPass || abs($0.gain) >= 0.05) }.map { f -> String in
            let why: String
            switch (f.type, f.freq) {
            case (3, _): why = "toglie il rombo sotto i bassi, il basso resta pulito"
            case (1, _): why = f.gain > 0 ? "più corpo ai bassi" : "sgonfia i bassi, più dettaglio"
            case (0, let fr) where fr < 5000: why = f.gain > 0 ? "voci più chiare e vicine" : "meno durezza e fatica d'ascolto"
            case (2, _): why = f.gain > 0 ? "più aria e dettaglio" : "alti più morbidi"
            default: why = "S e T meno taglienti"
            }
            return "\(f.summary)   ·   \(why)"
        }
        if r.lines.isEmpty { r.lines = ["Niente da cambiare: suona già equilibrato."] }
        if r.balanced { r.lines.append("Musica equilibrata per questa scena: tutte le misure sono vicine al tipico, quindi cambia solo i valori di partenza della scena.") }
        // consigli sugli altri gruppi (solo testo, non cambia niente da solo)
        if !c.hasProfile { r.hints.append("Cuffia: scegli il profilo della tua cuffia (cerca in basso a destra), è la correzione più importante.") }
        if c.bassChainDb >= 2 && cb < 0 { r.hints.insert(String(format: "Bassi già alzati di +%.0f dB da Cursori/Punti, DSP o Impianto: abbassali lì, è meglio che aggiungere tagli.", c.bassChainDb), at: 0) }
        if sib > -7 && !c.dessOn { r.hints.append("DSP: il De-esser aiuta con le S taglienti.") }
        if c.elecOn && c.elecAmount > 1.2 && [6, 7, 9].contains(sc) { r.hints.append("Impianto: con \(sc == 9 ? "le voci" : "classica e jazz") l'elettronica forte colora troppo, prova intensità 100%.") }
        if c.spkOn && sc == 9 { r.hints.append("Impianto: per il parlato le Casse in cuffia con meno stanza sono più chiare.") }
        return r
    }

    /// Automatico: un passo piccolo verso i valori proposti (0,4 dB/s, frequenze al massimo 4% ogni mezzo secondo).
    static func step(_ cur: [UserFilter], toward t: [UserFilter], dt: Double) -> [UserFilter] {
        var c = cur.count == t.count ? cur : slots()
        let gStep = 0.4 * dt
        for i in 0..<c.count {
            if c[i].isPass {
                c[i].order = t[i].order
                let want = t[i].enabled ? t[i].freq : 15
                if !c[i].enabled && t[i].enabled { c[i].enabled = true; c[i].freq = 15 }
                let r = want / c[i].freq
                c[i].freq *= max(1 / 1.04, min(1.04, r))
                if abs(log(want / c[i].freq)) < 0.005 { c[i].freq = want }
                if !t[i].enabled && c[i].freq <= 15.01 { c[i].enabled = false }
            } else {
                // la frequenza si sposta solo quando il guadagno e' quasi zero o va nella stessa zona
                let r = t[i].freq / c[i].freq
                if abs(c[i].gain) < 0.3 || abs(log(r)) < 0.5 { c[i].freq *= max(1 / 1.04, min(1.04, r)); if abs(log(t[i].freq / c[i].freq)) < 0.005 { c[i].freq = t[i].freq } }
                let rq = t[i].q / c[i].q   // anche la Q cambia piano (4% ogni mezzo secondo)
                c[i].q *= max(1 / 1.04, min(1.04, rq)); if abs(log(t[i].q / c[i].q)) < 0.005 { c[i].q = t[i].q }
                let d = t[i].gain - c[i].gain
                c[i].gain += max(-gStep, min(gStep, d))
                if abs(c[i].gain - t[i].gain) < 0.01 { c[i].gain = t[i].gain }
                c[i].gain = max(-12, min(12, c[i].gain))
            }
        }
        return c
    }
}

/// Scheda Filtri: i miei filtri (fino a 7) e il Consigliere.
final class FiltersPanel: FlippedView {
    static let maxMine = 7
    var filters: [UserFilter] = [] { didSet { if !updating && filters != oldValue { reload() } } }
    var onChange: (([UserFilter], Bool) -> Void)?
    var onAccept: (() -> Void)?
    var onClearAdvisor: (() -> Void)?
    var onAuto: ((Bool) -> Void)?
    var onScene: ((Int) -> Void)?
    var onPreset: ((Int) -> Void)?
    var onCopyToMine: (() -> Void)?
    var onSavePreset: (() -> Void)?
    var onDSP: ((Bool) -> Void)?
    var onRestoreDSP: (() -> Void)?
    var onAllow: ((String, Bool) -> Void)?
    var onAll: ((Bool) -> Void)?
    static let advDSPNames = ["De-esser", "EQ dinamico", "Brillantezza", "Bassi+", "Calore", "Voce"]
    private var allowChecks: [NSButton] = []
    let dspCheck = NSButton(checkboxWithTitle: "Anche il DSP", target: nil, action: nil)
    let allCheck = NSButton(checkboxWithTitle: "Tutto il DSP", target: nil, action: nil)
    let allLine = label("", 10, Theme.dim)
    let dspLine = label("", 10, Theme.accent)
    let restoreButton = NSButton(title: "Rimetti come prima", target: nil, action: nil)
    let copyButton = NSButton(title: "Copia nei miei filtri", target: nil, action: nil)
    let saveButton = NSButton(title: "Salva come preset…", target: nil, action: nil)
    let graph = GraphView()
    private var updating = false
    private var fixedBoxes = 0
    private var headerViews: [NSView] = [], presetViews: [NSView] = []
    private var retiredViews: [NSView] = [], retiredBoxes: [ActionBox] = []
    private var rowViews: [NSView] = []
    private var boxes: [ActionBox] = []
    private var valueLabels: [(NSTextField, NSTextField, NSTextField)] = []
    private let emptyLabel = label("Nessun filtro. «Aggiungi filtro» per crearne uno, oppure lascia fare al Consigliere qui sotto.", 11)
    // Consigliere
    let advBox = PanelView()
    let advScene = label("", 11, Theme.text)
    let advLines = label("", 11, Theme.text)
    let advHints = label("", 10, Theme.dim)
    let advMeasure = label("", 10, Theme.accent)
    let advInUse = label("", 10, Theme.dim)
    let scenePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    let advSwitch = NSSwitch()
    let voiceCheck = NSButton(checkboxWithTitle: "Voce (parlato)", target: nil, action: nil)
    var onVoice: ((Bool) -> Void)?
    let advState = label("", 11, Theme.text)
    let clearButton = NSButton(title: "Togli", target: nil, action: nil)
    private var onlyWhenOn: [NSView] = []
    static let advHOn: CGFloat = 160, advHOffBare: CGFloat = 32, advHOffUsed: CGFloat = 54
    private(set) var advOn = false
    private var advHasUsed = false
    private var advExtra: CGFloat = 0           // 0.13.11: spazio in piu' quando il Consigliere ha piu' di 2 righe: nessuna riga tagliata
    private var lowerBase: [(NSView, CGFloat)] = []
    var advH: CGFloat { advOn ? Self.advHOn + advExtra : (advHasUsed ? Self.advHOffUsed : Self.advHOffBare) }
    private func setAdvLines(_ n: Int) {
        let extra = CGFloat(max(0, n - 2)) * 14
        advLines.maximumNumberOfLines = max(2, n)
        advLines.frame.size.height = 14 * CGFloat(max(2, n)) + 2
        for (v, y) in lowerBase { v.frame.origin.y = y + extra }
        if extra != advExtra { advExtra = extra; reload() }
    }

    private func box(_ f: @escaping (Any) -> Void) -> ActionBox { let b = ActionBox(f); boxes.append(b); return b }
    private func put(_ v: NSView, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, in p: NSView? = nil) { v.frame = NSRect(x: x, y: y, width: w, height: h); (p ?? self).addSubview(v) }

    func build() {
        graph.caption = "solo filtri"; graph.softSpectrum = true
        put(graph, 0, 0, 768, 116)
        let t = label("", 10, Theme.dim)
        t.attributedStringValue = NSAttributedString(string: "I MIEI FILTRI", attributes: [.kern: 3.0, .font: Theme.font(10, .regular), .foregroundColor: Theme.dim])
        put(t, 4, 126, 140, 14)
        let sub = label("fino a 7 · separati da bande, profilo cuffia e preset", 10)
        put(sub, 130, 126, 300, 14)
        headerViews = [t, sub]
        let actions: [(String, () -> Void)] = [("Aggiungi filtro", { [weak self] in self?.add() }), ("Spegni tutti", { [weak self] in self?.allOff() }),
                                               ("Togli tutti", { [weak self] in self?.removeAll() })]
        for (i, a) in actions.enumerated() {
            let f = a.1
            let b = box { _ in f() }
            let btn = textButton(a.0, Theme.accent, b, #selector(ActionBox.fire(_:)))
            put(btn, 470 + CGFloat(i) * 100, 123, 96, 20)
            headerViews.append(btn)
        }
        // preset rapidi: un tocco mette i filtri di partenza della scena (nei posti del Consigliere)
        let pl = label("Preset rapidi:", 10)
        put(pl, 4, 150, 80, 14); presetViews.append(pl)
        var px: CGFloat = 84
        for k in 1..<Advisor.sceneNames.count {
            let short = ["", "Rock", "Pop", "Metal", "Hip-hop", "EDM", "Jazz", "Classica", "Acustica", "Voce", "Cinema"][k]
            let b = box { [weak self] _ in self?.onPreset?(k) }
            let btn = textButton(short, Theme.accent, b, #selector(ActionBox.fire(_:)))
            btn.toolTip = Advisor.sceneNames[k] + ": " + Advisor.presetTargets(k).filter { $0.enabled && ($0.isPass || abs($0.gain) >= 0.05) }.map { $0.summary }.joined(separator: " · ")
            let w = CGFloat(short.count) * 7 + 16
            put(btn, px, 147, w, 20); presetViews.append(btn); px += w + 4
        }
        let cg = box { [weak self] _ in self?.copyGraph() }
        let cgb = textButton("Copia grafico", Theme.accent, cg, #selector(ActionBox.fire(_:)))
        cgb.toolTip = "Copia l'immagine del grafico negli appunti (poi Incolla dove vuoi)"
        put(cgb, 668, 147, 96, 20); presetViews.append(cgb)
        emptyLabel.lineBreakMode = .byWordWrapping
        put(emptyLabel, 8, 156, 740, 16)
        // Consigliere (0.13.3): un solo interruttore. Spento = riquadro piccolo, nessuna proposta.
        advBox.radius = 10
        put(advBox, 0, 338, 768, Self.advHOn)
        let at = label("", 10, Theme.dim)
        at.attributedStringValue = NSAttributedString(string: "CONSIGLIERE", attributes: [.kern: 3.0, .font: Theme.font(10, .regular), .foregroundColor: Theme.accent])
        put(at, 12, 9, 110, 14, in: advBox)
        advSwitch.controlSize = .small
        let cb = box { [weak self] s in self?.onAuto?((s as? NSSwitch)?.state == .on) }
        advSwitch.target = cb; advSwitch.action = #selector(ActionBox.fire(_:))
        advSwitch.toolTip = "Acceso: il Consigliere ascolta la musica e regola da solo i suoi filtri, piano (0,4 dB al secondo, al massimo ±3 dB). Spento: toglie i suoi filtri e non propone niente."
        put(advSwitch, 122, 5, 40, 22, in: advBox)
        advState.lineBreakMode = .byTruncatingTail
        put(advState, 168, 9, 290, 16, in: advBox)
        voiceCheck.font = Theme.font(11, .regular)
        let vb = box { [weak self] s in self?.onVoice?((s as? NSButton)?.state == .on) }
        voiceCheck.target = vb; voiceCheck.action = #selector(ActionBox.fire(_:))
        voiceCheck.toolTip = "Con il parlato (podcast, audiolibri, interviste), riconosciuto da solo o scelto in Scena: voce più chiara (+2,5 dB a 3 kHz), bassi puliti (scaffale −2,5 dB sotto 120 Hz, niente passa-alto), S meno taglienti. Con «Anche il DSP»: anche Voce al centro e De-esser leggero."
        put(voiceCheck, 460, 8, 122, 18, in: advBox)
        scenePopup.addItems(withTitles: Advisor.scenes); scenePopup.controlSize = .small; scenePopup.font = Theme.font(11, .regular)
        let sb = box { [weak self] s in self?.onScene?((s as? NSPopUpButton)?.indexOfSelectedItem ?? 0) }
        scenePopup.target = sb; scenePopup.action = #selector(ActionBox.fire(_:))
        scenePopup.toolTip = "Cosa stai ascoltando: Automatica lo capisce dal brano"
        put(scenePopup, 584, 5, 176, 22, in: advBox)
        // riga della provenienza: c'e' anche da spento, se un preset ha messo dei filtri in questi posti
        advInUse.lineBreakMode = .byTruncatingTail
        put(advInUse, 12, 32, 668, 14, in: advBox)
        clearButton.title = "Togli"; clearButton.bezelStyle = .rounded; clearButton.controlSize = .small
        let cl = box { [weak self] _ in self?.onClearAdvisor?() }
        clearButton.target = cl; clearButton.action = #selector(ActionBox.fire(_:))
        clearButton.toolTip = "Toglie questi filtri"
        put(clearButton, 688, 28, 70, 22, in: advBox)
        // da qui in giu' solo con il Consigliere acceso
        advScene.lineBreakMode = .byTruncatingTail
        put(advScene, 12, 50, 444, 16, in: advBox)
        put(advMeasure, 12, 70, 744, 14, in: advBox)
        advLines.maximumNumberOfLines = 2; advLines.lineBreakMode = .byTruncatingTail
        put(advLines, 12, 86, 744, 30, in: advBox)
        dspCheck.font = Theme.font(11, .regular)
        let dcb = box { [weak self] s in self?.onDSP?((s as? NSButton)?.state == .on) }
        dspCheck.target = dcb; dspCheck.action = #selector(ActionBox.fire(_:))
        dspCheck.toolTip = "Il Consigliere può accendere e regolare poche funzioni DSP sicure, a dosi piccole (quelle spuntate qui sotto). Non tocca mai il volume del Mac né il limitatore, e non tocca le funzioni che hai acceso tu. Dalla 0.18.0 non accende mai da solo De-esser, EQ dinamico, Loudness, Compressore, Punch, Livello intelligente e Anti-distorsione: comprimono o cambiano il volume, li accendi tu se li vuoi."
        put(dspCheck, 8, 118, 108, 18, in: advBox)
        put(dspLine, 230, 120, 364, 14, in: advBox)
        restoreButton.bezelStyle = .rounded; restoreButton.controlSize = .small
        let rb = box { [weak self] _ in self?.onRestoreDSP?() }
        restoreButton.target = rb; restoreButton.action = #selector(ActionBox.fire(_:))
        restoreButton.toolTip = "Spegne le funzioni DSP accese dal Consigliere e rimette i valori di prima"
        put(restoreButton, 600, 115, 156, 22, in: advBox)
        let canUse = label("può usare:", 10, Theme.dim); put(canUse, 24, 140, 70, 14, in: advBox)
        for (i, n) in Self.advDSPNames.enumerated() {   // casella per funzione: sempre cliccabile, quella tolta il Consigliere non la accende
            let c = NSButton(checkboxWithTitle: n, target: nil, action: nil); c.font = Theme.font(10, .regular); c.state = .on
            let bx = box { [weak self] s in self?.onAllow?(n, (s as? NSButton)?.state == .on) }
            c.target = bx; c.action = #selector(ActionBox.fire(_:))
            c.toolTip = "Togli la spunta: il Consigliere non accende \(n) (e la spegne se l'aveva accesa lui)"
            put(c, 96 + CGFloat(i) * 110, 138, 108, 18, in: advBox); allowChecks.append(c)
        }
        for (b, x, w, f) in [(copyButton, 462.0, 146.0, { [weak self] in self?.onCopyToMine?() }), (saveButton, 612.0, 146.0, { [weak self] in self?.onSavePreset?() })] as [(NSButton, CGFloat, CGFloat, () -> Void)] {
            b.bezelStyle = .rounded; b.controlSize = .small
            let bx = box { _ in f() }
            b.target = bx; b.action = #selector(ActionBox.fire(_:))
            put(b, x, 46, w, 22, in: advBox)
        }
        // 0.13.6 «Tutto il DSP»: anche le altre funzioni che cambiano il suono della musica, sempre a dosi piccole
        allCheck.font = Theme.font(11, .regular)
        let alb = box { [weak self] s in self?.onAll?((s as? NSButton)?.state == .on) }
        allCheck.target = alb; allCheck.action = #selector(ActionBox.fire(_:))
        allCheck.toolTip = "Il Consigliere può usare anche: " + Advisor.allExtra.joined(separator: ", ") + ". Sempre a dosi piccole e piano, mai sulle funzioni che hai acceso tu, mai il volume del Mac. Restano tue (non le tocca): cuffie, casse, elettronica, Suona come, crossfeed, ampiezza, bilanciamento, convoluzione e le funzioni Studio."
        put(allCheck, 118, 118, 108, 18, in: advBox)
        allLine.lineBreakMode = .byTruncatingTail
        allLine.stringValue = "+ altre \(Advisor.allExtra.count) funzioni (Presenza, Bassi, Acuti…)"
        allLine.toolTip = allCheck.toolTip
        allLine.isHidden = true   // 0.13.9: riquadro piu' compatto, l'elenco e' nel suggerimento di «Tutto il DSP»
        lowerBase = ([dspCheck, dspLine, restoreButton, canUse, allCheck] + allowChecks).map { ($0, $0.frame.origin.y) }
        onlyWhenOn = [voiceCheck, scenePopup, advScene, advMeasure, advLines, dspCheck, dspLine, restoreButton, canUse, copyButton, saveButton, allCheck] + allowChecks
        copyButton.toolTip = "I filtri del Consigliere diventano filtri tuoi, da rifinire a mano: stesso suono, stessa curva"
        saveButton.toolTip = "Salva tutto come preset, compresi i filtri del Consigliere e i tuoi"
        for v in onlyWhenOn { v.isHidden = true }
        advInUse.isHidden = true; clearButton.isHidden = true
        fixedBoxes = boxes.count
        reload()
    }

    /// from: da dove vengono i filtri nei posti del Consigliere ("" o "Consigliere" = lui, altrimenti un preset)
    func showAdvisor(_ r: Advisor.Result, inUse: [UserFilter], auto: Bool, scene: Int, from: String = "", total: String = "", voice: Bool = false) {
        voiceCheck.state = voice ? .on : .off
        let used = inUse.filter { $0.enabled && ($0.isPass || abs($0.gain) >= 0.05) }
        let mine = from.isEmpty || from == "Consigliere"
        advSwitch.state = auto ? .on : .off
        advState.stringValue = auto ? "Acceso: ascolta la musica e regola da solo i suoi filtri" : "Spento: non propone niente e non cambia il suono"
        advState.textColor = auto ? Theme.text : Theme.dim
        if auto {
            advScene.stringValue = r.ready ? "Ascolta: \(r.scene)  ·  \(r.why)" : r.why
            var lines = r.ready ? r.lines.map { "•  " + $0 } : []
            if let h = r.hints.first { lines += [h] }   // 0.13.11: tutte le righe dei filtri, poi il consiglio (il riquadro si allunga)
            advLines.stringValue = lines.joined(separator: "\n")
            setAdvLines(lines.count)
            advMeasure.stringValue = r.ready ? r.measure : ""; advMeasure.toolTip = "Livelli del brano (prima dell'EQ) rispetto ai medi, confrontati con l'equilibrio tipico della scena. Zona tranquilla: bassi ±\(Int(Advisor.reference(scene).bassDead)) dB, il resto ±2-3 dB."
        }
        let src = mine ? "messi dal Consigliere" : "dal " + from
        advInUse.stringValue = used.isEmpty ? (auto ? "Filtri in uso: nessuno per ora (aspetta la musica…)" : "")
            : "Filtri in uso (\(src)): " + used.map { $0.summary }.joined(separator: " · ") + (total.isEmpty ? "" : "  ·  totale " + total)
        advInUse.textColor = mine ? Theme.dim : Theme.accent
        advInUse.toolTip = advInUse.stringValue
        clearButton.isHidden = used.isEmpty || (auto && mine)
        clearButton.toolTip = mine ? "Toglie i filtri del Consigliere" : "Toglie i filtri messi \(src)"
        copyButton.isEnabled = !used.isEmpty
        if scenePopup.indexOfSelectedItem != scene { scenePopup.selectItem(at: scene) }
        let hasUsed = !used.isEmpty
        if auto != advOn || hasUsed != advHasUsed {
            advOn = auto; advHasUsed = hasUsed
            for v in onlyWhenOn { v.isHidden = !auto }
            advInUse.isHidden = !auto && !hasUsed
            reload()
        }
    }

    func showAdvisorDSP(on: Bool, line: String, canRestore: Bool, allowed: Set<String>, all: Bool = false) {
        allCheck.state = all ? .on : .off; allCheck.isEnabled = on; allLine.textColor = on && all ? Theme.accent : Theme.dim
        for (i, c) in allowChecks.enumerated() { let st: NSControl.StateValue = allowed.contains(Self.advDSPNames[i]) ? .on : .off; if c.state != st { c.state = st }; c.isEnabled = true }
        dspCheck.state = on ? .on : .off
        if dspLine.stringValue != line { dspLine.stringValue = line }
        restoreButton.isEnabled = canRestore
    }

    func copyGraph() {
        guard let rep = graph.bitmapImageRepForCachingDisplay(in: graph.bounds) else { return }
        graph.cacheDisplay(in: graph.bounds, to: rep)
        let img = NSImage(size: graph.bounds.size); img.addRepresentation(rep)
        NSPasteboard.general.clearContents(); NSPasteboard.general.writeObjects([img])
    }
    private func changed(_ end: Bool) { updating = true; onChange?(filters, end); updating = false }
    /// modifica dall'interno di una riga: senza ricostruire le righe (il cursore trascinato resta vivo), poi avvisa
    private func mutate(_ i: Int, rebuild: Bool = false, end: Bool = true, _ f: (inout UserFilter) -> Void) {
        guard i < filters.count else { return }
        updating = true; f(&filters[i]); updating = false
        if rebuild { reload() }
        changed(end)
    }
    private func add() {
        guard filters.count < Self.maxMine else { return }
        filters.append(UserFilter())   // didSet -> reload
        changed(true)
    }
    private func allOff() { for i in filters.indices { filters[i].enabled = false }; changed(true) }
    private func removeAll() { filters = []; changed(true) }

    // frequenza: cursore 0..1 su scala logaritmica 20 Hz - 20 kHz; Q: 0.3..20 logaritmica
    static func f2s(_ f: Double) -> Double { log10(max(20, min(20000, f)) / 20) / 3 }
    static func s2f(_ s: Double) -> Double { let f = 20 * pow(1000, s); return f < 100 ? f.rounded() : f < 1000 ? (f / 5).rounded() * 5 : (f / 50).rounded() * 50 }
    static func q2s(_ q: Double) -> Double { log(max(0.3, min(20, q)) / 0.3) / log(20 / 0.3) }
    static func s2q(_ s: Double) -> Double { ((0.3 * pow(20 / 0.3, s)) * 10).rounded() / 10 }

    func reload() {
        // le righe vecchie restano vive fino alla ricostruzione dopo: un controllo puo' essere proprio quello che ha chiamato
        for v in rowViews { v.removeFromSuperview() }
        retiredViews = rowViews; retiredBoxes = Array(boxes.dropFirst(fixedBoxes))
        rowViews = []; valueLabels = []
        boxes = Array(boxes.prefix(fixedBoxes))   // i primi sono dei pulsanti fissi
        emptyLabel.isHidden = !filters.isEmpty
        // niente buchi: il grafico prende lo spazio libero, i filtri subito sotto, il Consigliere attaccato
        let rowH: CGFloat = 26, rowsH = CGFloat(max(1, filters.count)) * rowH
        let H = bounds.height
        let gh = max(80, H - advH - 8 - 50 - rowsH - 6)
        graph.frame = NSRect(x: 0, y: 0, width: bounds.width, height: gh)
        for v in headerViews { v.setFrameOrigin(NSPoint(x: v.frame.minX, y: gh + 10 - (v is NSButton ? 3 : 0))) }
        for v in presetViews { v.setFrameOrigin(NSPoint(x: v.frame.minX, y: gh + 32 - (v is NSButton ? 3 : 0))) }
        let y0 = gh + 54
        emptyLabel.setFrameOrigin(NSPoint(x: 8, y: y0 + 3))
        advBox.frame = NSRect(x: 0, y: min(H - advH, y0 + rowsH + 6), width: 768, height: advH)
        for (i, f) in filters.enumerated() {
            let y = y0 + CGFloat(i) * rowH
            func add(_ v: NSView, _ x: CGFloat, _ w: CGFloat, _ h: CGFloat = 20) { put(v, x, y, w, h); rowViews.append(v) }
            let on = NSButton(checkboxWithTitle: "", target: nil, action: nil); on.state = f.enabled ? .on : .off
            let ob = box { [weak self] s in self?.mutate(i) { $0.enabled = (s as? NSButton)?.state == .on } }
            on.target = ob; on.action = #selector(ActionBox.fire(_:)); on.toolTip = "acceso / spento"
            add(on, 6, 20)
            let tp = NSPopUpButton(frame: .zero, pullsDown: false); tp.addItems(withTitles: UserFilter.typeNames); tp.selectItem(at: f.type)
            tp.controlSize = .small; tp.font = Theme.font(11, .regular); tp.toolTip = UserFilter.typeHelp[f.type]
            let tb = box { [weak self] s in guard let p = s as? NSPopUpButton else { return }; self?.mutate(i, rebuild: true) { $0.setType(p.indexOfSelectedItem) } }
            tp.target = tb; tp.action = #selector(ActionBox.fire(_:))
            add(tp, 28, 118, 22)
            let fl = label(DSPPanel.hz(f.freq), 11, Theme.text), gl = label(DSPPanel.db(f.gain), 11, Theme.text), ql = label(String(format: "Q %.1f", f.q), 11, Theme.text)
            func slider(_ v: Double, _ lo: Double, _ hi: Double, _ x: CGFloat, _ w: CGFloat, enabled: Bool, _ set: @escaping (inout UserFilter, Double) -> Void) {
                let s = NSSlider(value: v, minValue: lo, maxValue: hi, target: nil, action: nil)
                s.controlSize = .small; s.isContinuous = true; s.isEnabled = enabled
                let b = box { [weak self] x in
                    guard let self = self, i < self.filters.count, let s = x as? NSSlider else { return }
                    let end = NSApp.currentEvent?.type == .leftMouseUp
                    self.mutate(i, end: end) { set(&$0, s.doubleValue) }
                    let f = self.filters[i]
                    if i < self.valueLabels.count { self.valueLabels[i].0.stringValue = DSPPanel.hz(f.freq); self.valueLabels[i].1.stringValue = DSPPanel.db(f.gain); self.valueLabels[i].2.stringValue = String(format: "Q %.1f", f.q) }
                }
                s.target = b; s.action = #selector(ActionBox.fire(_:))
                add(s, x, w)
            }
            slider(Self.f2s(f.freq), 0, 1, 152, 130, enabled: true) { $0.freq = Self.s2f($1) }
            add(fl, 284, 62)
            slider(f.gain, -12, 12, 348, 96, enabled: f.hasGain) { $0.gain = ($1 * 2).rounded() / 2 }
            gl.textColor = f.hasGain ? Theme.text : Theme.dim
            add(gl, 446, 54)
            slider(Self.q2s(f.q), 0, 1, 502, 80, enabled: f.hasQ) { $0.q = Self.s2q($1) }
            ql.textColor = f.hasQ ? Theme.text : Theme.dim
            add(ql, 584, 44)
            valueLabels.append((fl, gl, ql))
            if f.isPass || f.isShelf {
                let sp = NSPopUpButton(frame: .zero, pullsDown: false); sp.controlSize = .small; sp.font = Theme.font(11, .regular)
                if f.isPass { sp.addItems(withTitles: UserFilter.orders.map { "\($0) dB/ott" }); sp.selectItem(at: UserFilter.orders.firstIndex(of: f.order) ?? 0) }
                else { sp.addItems(withTitles: UserFilter.slopes.map { $0.0 }); sp.selectItem(at: UserFilter.slopes.firstIndex { abs($0.1 - f.slope) < 0.01 } ?? 2) }
                sp.toolTip = f.isPass ? "pendenza: 12 dolce, 48 taglio netto" : "pendenza dello scaffale"
                let pb = box { [weak self] s in guard let p = s as? NSPopUpButton else { return }
                    let k = p.indexOfSelectedItem
                    self?.mutate(i, rebuild: true) { if $0.isPass { $0.order = UserFilter.orders[k] } else { $0.slope = UserFilter.slopes[k].1 } } }
                sp.target = pb; sp.action = #selector(ActionBox.fire(_:))
                add(sp, 632, 104, 22)
            }
            let rm = box { [weak self] _ in guard let self = self, i < self.filters.count else { return }; self.filters.remove(at: i); self.changed(true) }
            let x = textButton("✕", Theme.dim, rm, #selector(ActionBox.fire(_:))); x.toolTip = "togli questo filtro"
            add(x, 742, 22)
        }
    }
}
