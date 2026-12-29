import AppKit
import AVFoundation
import EQCore

/// Tutti i moduli DSP: stanno in A, in B e nei preset. Spenti = suono identico.
struct DSPSetup: Codable, Equatable {
    var presOn = false, presDb = 2.0
    var bassOn = false, bassDb = 3.0
    var trebleOn = false, trebleDb = 2.0
    var loudOn = false, loudStrength = 0.5
    var voiceOn = false, voiceDb = 4.5
    var hpOn = false, hpFreq = 30.0
    var lpOn = false, lpFreq = 16000.0
    var humOn = false, humMains = 0          // 0 = 50 Hz, 1 = 60 Hz
    var xfeedOn = false, xfeedLevel = 1
    var widthOn = false, width = 1.0
    var bmonoOn = false
    var ambOn = false, amb = 0.3
    var balOn = false, balance = 0.0
    var compOn = false, compPreset = 0
    var punchOn = false, punch = 0.4
    var dessOn = false, dess = 0.5
    var warmOn = false, warmDb = 4.0
    var excOn = false, exc = 0.4
    var bplusOn = false, bplus = 0.5
    var elecOn = false, elecAmount = 1.0, elecPre = -1, elecFin = -1
    var spkOn = false, spk = -1, spkAmount = 1.0
    var slOn = false, slTarget = -1
    var convOn = false, convMix = 1.0, convFile = ""
    var agcOn = false, agcAmount = 0.5
    var autoOn = false
    var followOn = false, followAmount = 1.0
    var delayL = 0.0, delayR = 0.0, swapLR = false
    var profAmount = 1.0                    // quanto vale il profilo cuffia (0..1): serve quando si sovrappone all'elettronica
    // Studio (0.10.0)
    var linOn = false                       // Preciso: EQ a fase lineare
    var dynOn = false, dynPreset = 0, dynThr = -30.0, dynRange = 6.0
    var alignOn = false, alignUs = 0.0      // >0 ritarda il destro, <0 il sinistro
    var msOn = false, msMode = 0            // 0 EQ solo al centro, 1 solo ai lati
    var limComp = false
    var ditherOn = false, ditherMode = 1    // 0 24 bit, 1 24 + noise shaping, 2 16, 3 16 + noise shaping
    var barkOn = false
    var respOn = false, respSize = 0.5, respAir = 0.5, respBody = 0.5, respWidth = 0.5, respSpace = 0.5   // 0.13.1 Respiro
    var slComp = false                      // 0.12.2 Suona come: volume percepito uguale (entro il Tetto)
    var ceilingOn = true                    // 0.11.1 il tetto si puo' spegnere (resta acceso di default)
    var ceilingDb = 0.0                     // 0.10.1 tetto del guadagno totale: 0, -3, -6, -10 dB
    var protOn = false                      // 0.13.6 protezione distorsione (abbassa piano solo il livello d'ingresso)
    // 0.13.10 Automatico / Manuale. Tetto volume automatico = nessun taglio fisso: la protezione adattiva abbassa solo quando i picchi veri lo chiedono.
    var ceilingAuto = true                  // Tetto volume: Automatico (default) o Manuale (ceilingDb fisso)
    var protManual = false, protTargetDb = -3.0   // Anti-distorsione: Automatico (limite dal limitatore) o Manuale (picco massimo prima del limitatore)
    // 0.13.9 Colore: Saturazione, Aria, Riverbero, Colori pronti (tutto spento di default)
    var satOn = false, satType = 0, sat = 0.5          // 0 valvola, 1 nastro, 2 trasformatore
    var airOn = false, air = 0.5
    var revOn = false, revRoom = 1, rev = 0.3          // 0 stanza, 1 sala, 2 teatro, 3 chiesa
    var colorOn = false, colorPreset = 0, colorAmount = 0.5

    /// 0.13.6 per le funzioni solo accesa/spenta del Consigliere (Compressore, Protezione): nessun valore
    var advNone: Double { get { 0 } set {} }
    init() {}
    // impostazioni salvate prima: i campi che mancano restano ai valori iniziali
    init(from dec: Decoder) throws {
        self.init()
        let c = try dec.container(keyedBy: CodingKeys.self)
        func g<T: Decodable>(_ k: CodingKeys, _ v: inout T) { if let x = try? c.decodeIfPresent(T.self, forKey: k) { v = x } }
        g(.presOn, &presOn); g(.presDb, &presDb); g(.bassOn, &bassOn); g(.bassDb, &bassDb); g(.trebleOn, &trebleOn); g(.trebleDb, &trebleDb)
        g(.loudOn, &loudOn); g(.loudStrength, &loudStrength); g(.voiceOn, &voiceOn); g(.voiceDb, &voiceDb)
        g(.hpOn, &hpOn); g(.hpFreq, &hpFreq); g(.lpOn, &lpOn); g(.lpFreq, &lpFreq); g(.humOn, &humOn); g(.humMains, &humMains)
        g(.xfeedOn, &xfeedOn); g(.xfeedLevel, &xfeedLevel); g(.widthOn, &widthOn); g(.width, &width); g(.bmonoOn, &bmonoOn)
        g(.ambOn, &ambOn); g(.amb, &amb); g(.balOn, &balOn); g(.balance, &balance); g(.compOn, &compOn); g(.compPreset, &compPreset)
        g(.punchOn, &punchOn); g(.punch, &punch); g(.dessOn, &dessOn); g(.dess, &dess); g(.warmOn, &warmOn); g(.warmDb, &warmDb)
        g(.excOn, &excOn); g(.exc, &exc); g(.bplusOn, &bplusOn); g(.bplus, &bplus)
        g(.elecOn, &elecOn); g(.elecAmount, &elecAmount); g(.elecPre, &elecPre); g(.elecFin, &elecFin)
        g(.spkOn, &spkOn); g(.spk, &spk); g(.spkAmount, &spkAmount); g(.slOn, &slOn); g(.slTarget, &slTarget)
        g(.convOn, &convOn); g(.convMix, &convMix); g(.convFile, &convFile)
        g(.agcOn, &agcOn); g(.agcAmount, &agcAmount); g(.autoOn, &autoOn); g(.followOn, &followOn); g(.followAmount, &followAmount)
        g(.delayL, &delayL); g(.delayR, &delayR); g(.swapLR, &swapLR); g(.profAmount, &profAmount)
        g(.linOn, &linOn); g(.dynOn, &dynOn); g(.dynPreset, &dynPreset); g(.dynThr, &dynThr); g(.dynRange, &dynRange)
        g(.alignOn, &alignOn); g(.alignUs, &alignUs); g(.msOn, &msOn); g(.msMode, &msMode); g(.limComp, &limComp)
        g(.ditherOn, &ditherOn); g(.ditherMode, &ditherMode); g(.barkOn, &barkOn); g(.ceilingDb, &ceilingDb); g(.ceilingOn, &ceilingOn); g(.slComp, &slComp)
        g(.satOn, &satOn); g(.satType, &satType); g(.sat, &sat); g(.airOn, &airOn); g(.air, &air)
        g(.revOn, &revOn); g(.revRoom, &revRoom); g(.rev, &rev); g(.colorOn, &colorOn); g(.colorPreset, &colorPreset); g(.colorAmount, &colorAmount)
        g(.ceilingAuto, &ceilingAuto); g(.protManual, &protManual); g(.protTargetDb, &protTargetDb)
        g(.protOn, &protOn); g(.respOn, &respOn); g(.respSize, &respSize); g(.respAir, &respAir); g(.respBody, &respBody); g(.respWidth, &respWidth); g(.respSpace, &respSpace)
    }

    /// nomi delle funzioni accese (per l'avviso e il registro)
    var onNames: [String] {
        let l: [(Bool, String)] = [(presOn, "Presenza"), (bassOn, "Bassi"), (trebleOn, "Acuti"), (loudOn, "Loudness"), (voiceOn, "Voce"),
            (hpOn, "Anti-rombo"), (lpOn, "Alti morbidi"), (humOn, "Anti-ronzio"), (xfeedOn, "Crossfeed"), (widthOn, "Ampiezza"),
            (bmonoOn, "Bassi mono"), (ambOn, "Ambiente"), (balOn, "Bilanciamento"), (compOn, "Compressore"), (punchOn, "Punch"),
            (dessOn, "De-esser"), (warmOn, "Calore"), (excOn, "Brillantezza"), (bplusOn, "Bassi+"), (elecOn, "Elettronica"),
            (spkOn, "Casse"), (slOn, "Suona come"), (convOn, "Convoluzione"), (agcOn, "Livello intelligente"), (autoOn, "Auto-tono"),
            (followOn, "Segui la musica"), (linOn, "Preciso"), (dynOn, "EQ dinamico"), (alignOn, "Allinea canali"), (msOn, "Mid/Side"),
            (limComp, "Compensa livello"), (ditherOn, "Dithering"), (respOn, "Respiro"),
            (satOn, "Saturazione"), (airOn, "Aria"), (revOn, "Riverbero"), (colorOn, "Colori pronti")]
        return l.filter { $0.0 }.map { $0.1 }
    }
    var anyOn: Bool {
        presOn || bassOn || trebleOn || loudOn || voiceOn || hpOn || lpOn || humOn || xfeedOn || widthOn || bmonoOn || ambOn || balOn
            || compOn || punchOn || dessOn || warmOn || excOn || bplusOn || elecOn || spkOn || slOn || convOn || agcOn || autoOn || followOn
            || linOn || dynOn || alignOn || msOn || limComp || ditherOn || respOn || satOn || airOn || revOn || colorOn
    }
    mutating func allOff() {
        presOn = false; bassOn = false; trebleOn = false; loudOn = false; voiceOn = false; hpOn = false; lpOn = false; humOn = false
        xfeedOn = false; widthOn = false; bmonoOn = false; ambOn = false; balOn = false; compOn = false; punchOn = false; dessOn = false
        warmOn = false; excOn = false; bplusOn = false; elecOn = false; spkOn = false; slOn = false; convOn = false
        agcOn = false; autoOn = false; followOn = false
        linOn = false; dynOn = false; alignOn = false; msOn = false; limComp = false; ditherOn = false; respOn = false
        satOn = false; airOn = false; revOn = false; colorOn = false
    }
}

/// Elettronica (pre e finali): caratteri ISPIRATI a tipi e marche, non misure.
struct Amp: Decodable { let group: String; let name: String; let note: String; let h2, h3, bass, bloom, pres, air: Double; let zout: Double? }
/// Casse in cuffia: curve di carattere ISPIRATE a marche note, piu' stanza e larghezza.
struct Speaker: Decodable { let brand: String; let model: String; let note: String; let bands: [[Double]]; let room: Int; let width: Int; let crossfeed: Bool }

enum DSPData {
    static let amps: [Amp] = load("amps.json")
    static let speakers: [Speaker] = load("speakers.json")
    /// Suona come: cuffie di alto livello (profilo AutoEQ incluso nell'app)
    static let highEnd = ["Sennheiser HD 800 S", "Sennheiser HD 600", "Sennheiser HD 650", "Sennheiser HD 660 S",
        "Focal Utopia", "Focal Clear", "Focal Elear", "Focal Elegia", "Audeze LCD-2", "Audeze LCD-X",
        "HIFIMAN Arya", "HIFIMAN Ananda", "HIFIMAN HE6se", "HIFIMAN Edition XS", "Sony MDR-Z1R",
        "Meze 99 Classics", "Bowers & Wilkins Px8", "AKG K712", "Beyerdynamic DT 1990 Pro MKII",
        "Fostex TH-X00", "Grado SR325e", "Bang & Olufsen Beoplay H95", "Apple AirPods Max", "Philips Fidelio X2HR",
        "Sennheiser IE 900", "Sennheiser IE 600", "Etymotic ER4SR", "Campfire Audio Andromeda",
        "Shure SE846", "Moondrop Variations", "ThieAudio Monarch MKII", "Moondrop Blessing 2",
        // 0.11.1: altre cuffie di riferimento (in coda: le scelte salvate prima restano le stesse), per marca
        "Harman (neutro: la tua cuffia corretta)", "Sennheiser HD 6XX", "Sennheiser HD 560S", "Sennheiser HD 800", "Sennheiser HD 820", "Sennheiser Momentum 4 Wireless", "Sennheiser IE 300", "Beyerdynamic DT 770 Pro (80 Ohm)", "Beyerdynamic DT 880 (250 Ohm)", "Beyerdynamic DT 990 Pro", "Beyerdynamic Amiron Home", "AKG K701", "AKG K702", "AKG K371", "AKG K240 Studio", "AKG K361", "Focal Stellia", "Focal Bathys", "Focal Celestee", "Audeze LCD-3", "Audeze LCD-5", "Audeze Maxwell", "Audeze MM-500", "HIFIMAN Sundara", "HIFIMAN HE400se", "HIFIMAN Susvara", "HIFIMAN HE1000se", "HIFIMAN Edition XS", "Sony WH-1000XM5", "Sony WH-1000XM4", "Sony MDR-7506", "Sony WF-1000XM5", "Sony IER-Z1R", "Apple AirPods Pro", "Apple AirPods (2nd generation)", "Bose QuietComfort 45", "Bose QuietComfort Ultra Headphones", "Moondrop Aria", "Moondrop Starfield", "Truthear Hexa", "7Hz Timeless", "Etymotic ER2XR", "Shure SE215", "Shure SE535", "Westone W60", "64 Audio U12t", "Dan Clark Audio Stealth", "Dan Clark Audio E3", "Grado SR80e", "Audio-Technica ATH-M50x", "Audio-Technica ATH-R70x", "Meze Empyrean", "ZMF Verite Closed", "Stax SR-009S", "Koss Porta Pro",
        // 0.16.0
        "FiiO FT1", "FiiO FT3 (pleather earpads)", "FiiO FT5 (pleather earpads)", "HIFIMAN Sundara (post-2020 earpads)", "Sennheiser Momentum 4 Wireless (passive)"]
    /// Segui la musica: piccola correzione (bassi, alti in dB) per genere del brano (dal campo Genere di Musica)
    static let genreTilt: [(String, Double, Double)] = [
        ("classic", 0, 0.5), ("classica", 0, 0.5), ("opera", 0, 0.5), ("lirica", 0, 0.5), ("jazz", 0.5, 0.5), ("blues", 1, 0),
        ("metal", 0.5, -0.5), ("punk", 0.5, -0.5), ("rock", 1, 0.5), ("alternative", 1, 0.5), ("pop", 1, 0.5),
        ("electro", 2, 0.5), ("elettronica", 2, 0.5), ("dance", 2, 0.5), ("house", 2, 0.5), ("techno", 2, 0.5),
        ("hip", 2, 0), ("rap", 2, 0), ("r&b", 1.5, 0.5), ("soul", 1, 0.5), ("funk", 1.5, 0.5), ("reggae", 2, 0),
        ("folk", 0, 1), ("country", 0.5, 0.5), ("cantautor", 0, 1), ("singer", 0, 1), ("acustic", 0, 1), ("acoustic", 0, 1),
        ("ambient", 0.5, 0.5), ("soundtrack", 0.5, 0.5), ("colonn", 0.5, 0.5), ("world", 0.5, 0.5), ("latin", 1, 0.5)]
    static func tilt(_ genre: String) -> (Double, Double)? {
        let g = genre.lowercased()
        return genreTilt.first { g.contains($0.0) }.map { ($0.1, $0.2) }
    }

    private static func load<T: Decodable>(_ f: String) -> [T] {
        guard let d = try? Data(contentsOf: Presets.resources.appendingPathComponent(f)) else { return [] }
        return (try? JSONDecoder().decode([T].self, from: d)) ?? []
    }

    /// Carattere dell'elettronica a Intensità 100%: pre (meta') + finale. I dati sono "reali" e sottili:
    /// qui diventano marcati (curve x4, armoniche x3), cosi' si sentono davvero.
    struct ElecCharacter { var h2 = 0.0, h3 = 0.0, bass = 0.0, bloom = 0.0, pres = 0.0, air = 0.0, zout = 0.0 }
    static func elecCharacter(_ s: DSPSetup) -> ElecCharacter {
        var c = ElecCharacter()
        for (i, k) in [(s.elecPre, 0.5), (s.elecFin, 1.0)] where i >= 0 && i < amps.count {
            let a = amps[i]
            c.h2 += a.h2 * k * 3; c.h3 += a.h3 * k * 3
            c.bass += a.bass * k * 4; c.bloom += a.bloom * k * 4; c.pres += a.pres * k * 4; c.air += a.air * k * 4
            c.zout += (a.zout ?? 0) * k
        }
        // 0.13.3: le elettroniche molto pulite (transistor, DAC) cambiavano meno di 1 dB e 0,2%: non si sentivano.
        // Minimo a Intensita' 100%: curva fino a 1,5 dB e armoniche 0,4% in tutto (la forma resta la loro).
        let span = [c.bass, c.bloom, c.pres, c.air].map { abs($0) }.max() ?? 0
        if span > 0.01 && span < 1.5 { let m = 1.5 / span; c.bass *= m; c.bloom *= m; c.pres *= m; c.air *= m }
        let ht = c.h2 + c.h3
        if ht > 0.001 && ht < 0.4 { let m = 0.4 / ht; c.h2 *= m; c.h3 *= m }
        return c
    }
    /// 0.13.3: le casse molto neutre (curva sotto ±2 dB) si sentivano poco: la loro forma sale fino a ±2 dB a Intensita' 100%.
    static func spkScale(_ i: Int) -> Double {
        guard i >= 0 && i < speakers.count else { return 1 }
        let mx = speakers[i].bands.prefix(6).map { abs($0[2]) }.max() ?? 0
        return mx > 0.01 && mx < 2 ? 2 / mx : 1
    }
    /// "Cosa fa adesso" per le casse: di quanto cambia la curva, con stanza, larghezza e crossfeed.
    static func spkSummary(_ s: DSPSetup) -> String {
        guard s.spkOn, s.spk >= 0, s.spk < speakers.count else { return "Nessuna cassa scelta" }
        let g = speakers[s.spk].bands.prefix(6).map { $0[2] * s.spkAmount * spkScale(s.spk) }
        func db(_ v: Double) -> String { String(format: "%+.1f", v).replacingOccurrences(of: "-", with: "−").replacingOccurrences(of: ".", with: ",") }
        var p = ["curva da \(db(min(0, g.min() ?? 0))) a \(db(max(0, g.max() ?? 0))) dB"]
        if s.ambOn && s.amb > 0.01 { p.append("stanza \(Int((s.amb * 100).rounded()))%") }
        if s.widthOn && abs(s.width - 1) > 0.01 { p.append("larghezza \(Int((s.width * 100).rounded()))%") }
        if s.xfeedOn { p.append("crossfeed " + ["leggero", "medio", "forte"][max(0, min(2, s.xfeedLevel))]) }
        return "Adesso: " + p.joined(separator: " · ")
    }
    /// "Cosa fa adesso", con l'intensita' scelta.
    static func elecSummary(_ s: DSPSetup) -> String {
        guard s.elecOn, s.elecPre >= 0 || s.elecFin >= 0 else { return "Elettronica spenta" }
        let c = elecCharacter(s), k = s.elecAmount
        func db(_ v: Double) -> String { String(format: "%+.1f", v * k).replacingOccurrences(of: "-", with: "−") }
        var parts = ["bassi \(db(c.bass))", "medi \(db(c.bloom + c.pres))", "alti \(db(c.air)) dB"]
        if c.zout > 0.05 { parts.insert("gonfiore 90 Hz \(db(min(8 / max(k, 0.01), c.zout)))", at: 1) }
        return "Adesso: " + parts.joined(separator: " · ") + String(format: " · armoniche 2ª %.1f%% 3ª %.1f%%", c.h2 * k, c.h3 * k)
    }

    /// 0.13.9 Colori pronti: (nome, saturazione tipo e quantita', aria, ambiente e riverbero, Bassi+, ampiezza)
    struct ColorPreset { let name: String, satType: Int, sat: Double, air: Double, room: Int, rev: Double, bplus: Double, width: Double, note: String }
    static let colors: [ColorPreset] = [
        ColorPreset(name: "Valvolare caldo", satType: 0, sat: 0.7, air: 0.2, room: 0, rev: 0, bplus: 0.3, width: 1, note: "valvola, un filo d'aria, bassi pieni"),
        ColorPreset(name: "Nastro anni '70", satType: 1, sat: 0.8, air: 0, room: 0, rev: 0.2, bplus: 0.2, width: 1, note: "nastro, stanza piccola"),
        ColorPreset(name: "Studio moderno", satType: 2, sat: 0.4, air: 0.6, room: 0, rev: 0, bplus: 0, width: 1.15, note: "trasformatore, aria, un po' più largo"),
        ColorPreset(name: "Live in sala", satType: 0, sat: 0.3, air: 0, room: 1, rev: 0.5, bplus: 0, width: 1.2, note: "sala, più largo"),
        ColorPreset(name: "Teatro", satType: 0, sat: 0, air: 0.2, room: 2, rev: 0.6, bplus: 0, width: 1.1, note: "teatro, un filo d'aria"),
        ColorPreset(name: "Cattedrale", satType: 0, sat: 0, air: 0, room: 3, rev: 0.7, bplus: 0, width: 1.1, note: "chiesa, coda lunga"),
        ColorPreset(name: "Cuffia aperta", satType: 0, sat: 0, air: 0.5, room: 0, rev: 0.15, bplus: 0, width: 1.25, note: "aria, più largo, stanza leggera"),
    ]
    static let satTypes = ["Valvola", "Nastro", "Trasformatore"]
    static let rooms = ["Stanza", "Sala", "Teatro", "Chiesa"]

    /// Dai valori dell'interfaccia alla struttura del motore.
    static func engine(_ s: DSPSetup, macVolume: Double, autoBass: Double = 0, autoTreble: Double = 0) -> eqc_dsp {
        var d = eqc_dsp()
        d.bass_on = s.bassOn ? 1 : 0; d.bass_db = s.bassDb
        d.loud_on = s.loudOn ? 1 : 0; d.loud_strength = s.loudStrength; d.mac_volume = macVolume
        d.comp_on = s.compOn ? 1 : 0; d.comp_preset = Int32(s.compPreset)
        d.xfeed_on = s.xfeedOn ? 1 : 0; d.xfeed_level = Int32(s.xfeedLevel)
        d.width_on = s.widthOn ? 1 : 0; d.width = s.width
        d.treble_on = s.trebleOn ? 1 : 0; d.treble_db = s.trebleDb
        d.hp_on = s.hpOn ? 1 : 0; d.hp_freq = s.hpFreq
        d.lp_on = s.lpOn ? 1 : 0; d.lp_freq = s.lpFreq
        d.hum_on = s.humOn ? 1 : 0; d.hum_mains = s.humMains == 1 ? 60 : 50
        d.bmono_on = s.bmonoOn ? 1 : 0
        d.bplus_on = s.bplusOn ? 1 : 0; d.bplus = s.bplus
        d.voice_on = s.voiceOn ? 1 : 0; d.voice_db = s.voiceDb
        d.amb_on = s.ambOn ? 1 : 0; d.amb = s.amb
        if s.respOn {   // Respiro: Grandezza muove tutte e quattro insieme (a meta' = valori scelti)
            func k(_ x: Double) -> Double { max(0, min(1, 2 * s.respSize * x)) }
            d.resp_air_db = 4 * k(s.respAir); d.resp_body_db = 4 * k(s.respBody)
            let w = 1 + 0.4 * k(s.respWidth)
            if s.widthOn { d.width = min(2, s.width * w) } else { d.width_on = 1; d.width = w }
            let a = 0.25 * k(s.respSpace)
            if s.ambOn { d.amb = min(1, s.amb + a) } else if a > 0 { d.amb_on = 1; d.amb = a }
        }
        d.dess_on = s.dessOn ? 1 : 0; d.dess = s.dess
        d.prot_on = s.protOn ? 1 : 0
        d.warm_on = s.warmOn ? 1 : 0; d.warm_db = s.warmDb
        // 0.13.9 Colore
        d.sat_on = s.satOn ? 1 : 0; d.sat_type = Int32(s.satType); d.sat = s.sat
        d.air_on = s.airOn ? 1 : 0; d.air = s.air
        d.rev_on = s.revOn ? 1 : 0; d.rev_room = Int32(s.revRoom); d.rev = s.rev
        if s.colorOn, s.colorPreset >= 0, s.colorPreset < colors.count {   // Colori pronti: solo le funzioni che non hai acceso tu
            let c = colors[s.colorPreset], k = max(0, min(1, s.colorAmount))
            if !s.satOn, c.sat > 0 { d.sat_on = 1; d.sat_type = Int32(c.satType); d.sat = c.sat * k }
            if !s.airOn, c.air > 0 { d.air_on = 1; d.air = c.air * k }
            if !s.revOn, c.rev > 0 { d.rev_on = 1; d.rev_room = Int32(c.room); d.rev = c.rev * k }
            if !s.bplusOn, c.bplus > 0 { d.bplus_on = 1; d.bplus = c.bplus * k }
            if !s.widthOn, !s.respOn, c.width != 1 { d.width_on = 1; d.width = 1 + (c.width - 1) * k }
        }
        d.exc_on = s.excOn ? 1 : 0; d.exc = s.exc
        d.punch_on = s.punchOn ? 1 : 0; d.punch = s.punch
        d.bal_on = s.balOn ? 1 : 0; d.balance = s.balance
        // elettronica: il pre colora la meta' di un finale
        let ec = elecCharacter(s)
        d.elec_on = s.elecOn && (s.elecPre >= 0 || s.elecFin >= 0) ? 1 : 0; d.elec_amount = s.elecAmount
        d.elec_h2 = ec.h2; d.elec_h3 = ec.h3; d.elec_bass = ec.bass; d.elec_bloom = ec.bloom; d.elec_pres = ec.pres; d.elec_air = ec.air; d.elec_zout = ec.zout
        // casse in cuffia
        if s.spkOn && s.spk >= 0 && s.spk < speakers.count {
            let sc = spkScale(s.spk)
            let b = speakers[s.spk].bands.prefix(6).map { v -> eqc_filter in
                eqc_filter(type: Int32(v[0]), freq: v[1], gain: v[2] * s.spkAmount * sc, q: v[3], enabled: 1)
            }
            var arr = b + [eqc_filter](repeating: eqc_filter(type: 0, freq: 1000, gain: 0, q: 1, enabled: 0), count: 6 - b.count)
            d.spk_on = 1; d.spk_n = Int32(b.count)
            d.spk = (arr[0], arr[1], arr[2], arr[3], arr[4], arr[5])
            arr.removeAll()
        }
        d.conv_on = s.convOn ? 1 : 0; d.conv_mix = s.convMix
        d.agc_on = s.agcOn ? 1 : 0; d.agc_amount = s.agcAmount
        d.auto_bass = autoBass; d.auto_treble = autoTreble
        d.delay_l_ms = s.delayL; d.delay_r_ms = s.delayR; d.swap_lr = s.swapLR ? 1 : 0
        // Studio
        d.lin_on = s.linOn ? 1 : 0
        let dp = dynPresets[max(0, min(dynPresets.count - 1, s.dynPreset))]
        d.dyn_n = 1
        d.dyn.0 = eqc_dynband(on: s.dynOn ? 1 : 0, freq: dp.1, q: dp.2, thr_db: s.dynThr, range_db: s.dynRange)
        d.align_on = s.alignOn ? 1 : 0; d.align_us = s.alignUs
        d.ms_mode = s.msOn ? Int32(s.msMode == 1 ? 2 : 1) : 0
        d.lim_comp = s.limComp ? 1 : 0
        d.dither_bits = s.ditherOn ? (s.ditherMode >= 2 ? 16 : 24) : 0; d.dither_shape = s.ditherMode % 2 == 1 ? 1 : 0
        d.bark_on = s.barkOn ? 1 : 0
        d.ceiling_db = s.ceilingOn && !s.ceilingAuto ? max(-20, min(0, s.ceilingDb)) : 99   // spento o automatico: nessun tetto fisso
        if s.ceilingOn && s.ceilingAuto { d.prot_on = 1 }                  // automatico: la protezione adattiva fa il lavoro, solo sui picchi veri
        d.prot_manual = s.protOn && s.protManual ? 1 : 0; d.prot_target = s.protTargetDb
        return d
    }

    /// EQ dinamico: zone pronte (nome, Hz, Q)
    static let dynPresets: [(String, Double, Double)] = [("Asprezza voce · 3 kHz", 3000, 1.4), ("Sibilanti · 7 kHz", 7000, 2.0),
        ("Durezza · 2 kHz", 2000, 1.2), ("Nasale · 1 kHz", 1000, 1.4), ("Rimbombo · 150 Hz", 150, 1.0)]

    /// Frequenze delle 31 bande (come il motore): ISO 1/3 d'ottava oppure scala di Bark 20 Hz - 18 kHz.
    static func bandFreqs(_ bark: Bool) -> [Double] {
        guard bark else { return (0..<31).map { eqc_band_freq(Int32($0)) } }
        func z(_ f: Double) -> Double { 26.81 * f / (1960 + f) - 0.53 }
        func inv(_ z: Double) -> Double { 1960 * (z + 0.53) / (26.28 - z) }
        let z0 = z(20), st = (z(18000) - z0) / 30
        return (0..<31).map { (inv(z0 + Double($0) * st) * 10).rounded() / 10 }
    }
    static func freqLabel(_ f: Double) -> String {
        f < 1000 ? String(format: f < 100 ? "%.0f" : "%.0f", f) : String(format: f < 10000 ? "%.1fk" : "%.0fk", f / 1000).replacingOccurrences(of: ".0k", with: "k")
    }

    static var irDir: URL {
        let u = Presets.supportDir.appendingPathComponent("Convoluzione")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    /// Legge un file audio (wav, aiff, caf) alla frequenza del dispositivo: max 2 canali, max 3 secondi.
    static func readIR(_ url: URL, rate: Double) -> ([Float], [Float]?)? {
        guard let f = try? AVAudioFile(forReading: url), f.length > 0 else { return nil }
        let inFmt = f.processingFormat
        let chans = min(2, Int(inFmt.channelCount))
        guard let src = AVAudioPCMBuffer(pcmFormat: inFmt, frameCapacity: AVAudioFrameCount(min(f.length, Int64(inFmt.sampleRate * 10)))) else { return nil }
        do { try f.read(into: src) } catch { return nil }
        guard let outFmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: AVAudioChannelCount(chans), interleaved: false),
              let conv = AVAudioConverter(from: inFmt, to: outFmt) else { return nil }
        let cap = AVAudioFrameCount(Double(src.frameLength) * rate / inFmt.sampleRate + 1024)
        guard let dst = AVAudioPCMBuffer(pcmFormat: outFmt, frameCapacity: cap) else { return nil }
        var done = false
        var err: NSError?
        conv.convert(to: dst, error: &err) { _, status in
            if done { status.pointee = .endOfStream; return nil }
            done = true; status.pointee = .haveData; return src
        }
        guard err == nil, dst.frameLength > 0, let ch = dst.floatChannelData else { return nil }
        let n = min(Int(dst.frameLength), Int(rate * 3))
        let l = Array(UnsafeBufferPointer(start: ch[0], count: n))
        let r = chans == 2 ? Array(UnsafeBufferPointer(start: ch[1], count: n)) : nil
        return (l, r)
    }
}

/// Scheda DSP: righe semplici "interruttore · nome · regolazione · valore", in gruppi.
final class DSPPanel: FlippedView {
    var setup = DSPSetup() { didSet { if !updating { refresh() } } }
    var onChange: ((DSPSetup, Bool) -> Void)?     // (nuovo stato, fine del gesto)
    var onLoadIR: (() -> Void)?
    var onAllOff: (() -> Void)?
    var irName = ""
    private var updating = false

    private enum Kind { case slider(Double, Double, (Double) -> String), popup([String]), none, irButton }
    private struct Row {
        let title: String
        let help: String
        let kind: Kind
        let get: (DSPSetup) -> (Bool, Double)
        let set: (inout DSPSetup, Bool?, Double) -> Void
    }
    private var rows: [Row] = []
    private var toggles: [NSButton?] = [], sliders: [NSSlider?] = [], popups: [NSPopUpButton?] = [], values: [NSTextField] = []
    private var irLabel: NSTextField?

    static func pct(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }
    static func db(_ v: Double) -> String { (abs(v) < 0.05 ? "0" : String(format: v > 0 ? "+%.1f" : "%.1f", v)).replacingOccurrences(of: "-", with: "−") + " dB" }
    static func hz(_ v: Double) -> String { v >= 1000 ? String(format: "%.1f kHz", v / 1000).replacingOccurrences(of: ".0 ", with: " ") : "\(Int(v)) Hz" }

    // gruppi: (titolo, righe)
    private func spec() -> [(String, [Row])] {
        let ampNames = ["Nessuno"] + DSPData.amps.map { "\($0.name) · \($0.note)" }
        let spkNames = ["Nessuna"] + DSPData.speakers.map { "\($0.brand) \($0.model) · \($0.note)" }
        return [
            ("Tono", [
                Row(title: "Presenza", help: "voci e strumenti davanti (3 kHz)", kind: .slider(-6, 6, Self.db),
                    get: { ($0.presOn, $0.presDb) }, set: { s, on, v in if let on = on { s.presOn = on } else { s.presDb = (v * 2).rounded() / 2 } }),
                Row(title: "Bassi", help: "più corpo sotto 80 Hz", kind: .slider(0, 8, Self.db),
                    get: { ($0.bassOn, $0.bassDb) }, set: { s, on, v in if let on = on { s.bassOn = on } else { s.bassDb = (v * 2).rounded() / 2 } }),
                Row(title: "Acuti", help: "più o meno brillanti (10 kHz)", kind: .slider(-6, 6, Self.db),
                    get: { ($0.trebleOn, $0.trebleDb) }, set: { s, on, v in if let on = on { s.trebleOn = on } else { s.trebleDb = (v * 2).rounded() / 2 } }),
                Row(title: "Loudness", help: "a volume basso tornano bassi e alti", kind: .slider(0, 1, Self.pct),
                    get: { ($0.loudOn, $0.loudStrength) }, set: { s, on, v in if let on = on { s.loudOn = on } else { s.loudStrength = v } }),
                Row(title: "Voce", help: "voci più chiare, solo al centro", kind: .slider(0, 8, Self.db),
                    get: { ($0.voiceOn, $0.voiceDb) }, set: { s, on, v in if let on = on { s.voiceOn = on } else { s.voiceDb = (v * 2).rounded() / 2 } }),
                Row(title: "Anti-rombo", help: "toglie i bassissimi", kind: .slider(20, 120, Self.hz),
                    get: { ($0.hpOn, $0.hpFreq) }, set: { s, on, v in if let on = on { s.hpOn = on } else { s.hpFreq = (v / 5).rounded() * 5 } }),
                Row(title: "Alti morbidi", help: "ammorbidisce alti duri e fruscio", kind: .slider(6000, 20000, Self.hz),
                    get: { ($0.lpOn, $0.lpFreq) }, set: { s, on, v in if let on = on { s.lpOn = on } else { s.lpFreq = (v / 500).rounded() * 500 } }),
                Row(title: "Anti-ronzio", help: "toglie il ronzio della corrente", kind: .popup(["50 Hz (Italia)", "60 Hz"]),
                    get: { ($0.humOn, Double($0.humMains)) }, set: { s, on, v in if let on = on { s.humOn = on } else { s.humMains = Int(v) } }),
            ]),
            ("Casse e cuffie", [
                Row(title: "Casse in cuffia", help: "carattere", kind: .popup(spkNames),
                    get: { ($0.spkOn, Double($0.spk + 1)) }, set: { s, on, v in if let on = on { s.spkOn = on } else { s.spk = Int(v) - 1 } }),
                Row(title: "", help: "intensità", kind: .slider(0, 1.5, Self.pct),
                    get: { (false, $0.spkAmount) }, set: { s, _, v in s.spkAmount = v }),
                Row(title: "Suona come", help: "la tua cuffia verso", kind: .popup(["Scegli…"] + DSPData.highEnd),
                    get: { ($0.slOn, Double($0.slTarget + 1)) }, set: { s, on, v in if let on = on { s.slOn = on } else { s.slTarget = Int(v) - 1 } }),
                Row(title: "Compensa volume", help: "Suona come: stesso volume percepito", kind: .none,
                    get: { ($0.slComp, 0) }, set: { s, on, _ in if let on = on { s.slComp = on } }),
            ]),
            ("Dinamica", [
                Row(title: "Compressore", help: "pianissimi più udibili", kind: .popup(["Dolce", "Serale", "Forte"]),
                    get: { ($0.compOn, Double($0.compPreset)) }, set: { s, on, v in if let on = on { s.compOn = on } else { s.compPreset = Int(v) } }),
                Row(title: "Punch", help: "attacchi di batteria e corde", kind: .slider(0, 1, Self.pct),
                    get: { ($0.punchOn, $0.punch) }, set: { s, on, v in if let on = on { s.punchOn = on } else { s.punch = v } }),
                Row(title: "De-esser", help: "addolcisce le \"s\" taglienti", kind: .slider(0, 1, Self.pct),
                    get: { ($0.dessOn, $0.dess) }, set: { s, on, v in if let on = on { s.dessOn = on } else { s.dess = v } }),
                Row(title: "Anti-distorsione", help: "abbassa piano solo l'ingresso", kind: .popup(["Automatico", "Manuale"]),
                    get: { ($0.protOn, $0.protManual ? 1 : 0) }, set: { s, on, v in if let on = on { s.protOn = on } else { s.protManual = Int(v) == 1 } }),
                Row(title: "", help: "picco massimo (manuale)", kind: .slider(-12, 0, { Self.db($0) }),
                    get: { (false, $0.protTargetDb) }, set: { s, _, v in s.protTargetDb = (v * 2).rounded() / 2; s.protManual = true }),
            ]),
            ("Spazio", [
                Row(title: "Crossfeed", help: "in cuffia come con le casse", kind: .popup(["Leggero", "Medio", "Forte"]),
                    get: { ($0.xfeedOn, Double($0.xfeedLevel)) }, set: { s, on, v in if let on = on { s.xfeedOn = on } else { s.xfeedLevel = Int(v) } }),
                Row(title: "Ampiezza", help: "0% mono · 100% normale · 200% largo", kind: .slider(0, 2, Self.pct),
                    get: { ($0.widthOn, $0.width) }, set: { s, on, v in if let on = on { s.widthOn = on } else { s.width = (v * 20).rounded() / 20 } }),
                Row(title: "Bassi mono", help: "bassi al centro (sotto 120 Hz)", kind: .none,
                    get: { ($0.bmonoOn, 0) }, set: { s, on, _ in if let on = on { s.bmonoOn = on } }),
                Row(title: "Ambiente", help: "una stanza piccola, senza eco", kind: .slider(0, 1, Self.pct),
                    get: { ($0.ambOn, $0.amb) }, set: { s, on, v in if let on = on { s.ambOn = on } else { s.amb = v } }),
                Row(title: "Bilanciamento", help: "sinistra ↔ destra", kind: .slider(-1, 1, { v in abs(v) < 0.03 ? "centro" : (v < 0 ? "S " : "D ") + Self.pct(abs(v)) }),
                    get: { ($0.balOn, $0.balance) }, set: { s, on, v in if let on = on { s.balOn = on } else { s.balance = (v * 20).rounded() / 20 } }),
            ]),
            ("Colore", [
                Row(title: "Calore", help: "saturazione morbida tipo valvola", kind: .slider(0, 12, Self.db),
                    get: { ($0.warmOn, $0.warmDb) }, set: { s, on, v in if let on = on { s.warmOn = on } else { s.warmDb = (v * 2).rounded() / 2 } }),
                Row(title: "Brillantezza", help: "alti più aperti, pulito", kind: .slider(0, 1, Self.pct),
                    get: { ($0.excOn, $0.exc) }, set: { s, on, v in if let on = on { s.excOn = on } else { s.exc = v } }),
                Row(title: "Bassi+", help: "bassi suggeriti a cuffie piccole", kind: .slider(0, 1, Self.pct),
                    get: { ($0.bplusOn, $0.bplus) }, set: { s, on, v in if let on = on { s.bplusOn = on } else { s.bplus = v } }),
                Row(title: "Elettronica", help: "pre", kind: .popup(ampNames),
                    get: { ($0.elecOn, Double($0.elecPre + 1)) }, set: { s, on, v in if let on = on { s.elecOn = on } else { s.elecPre = Int(v) - 1 } }),
                Row(title: "", help: "finale", kind: .popup(ampNames),
                    get: { (false, Double($0.elecFin + 1)) }, set: { s, _, v in s.elecFin = Int(v) - 1 }),
                Row(title: "", help: "intensità", kind: .slider(0, 2, Self.pct),
                    get: { (false, $0.elecAmount) }, set: { s, _, v in s.elecAmount = v }),
                // 0.13.9
                Row(title: "Saturazione", help: "tipo", kind: .popup(DSPData.satTypes),
                    get: { ($0.satOn, Double($0.satType)) }, set: { s, on, v in if let on = on { s.satOn = on } else { s.satType = Int(v) } }),
                Row(title: "", help: "quantità", kind: .slider(0, 1, Self.pct),
                    get: { (false, $0.sat) }, set: { s, _, v in s.sat = v }),
                Row(title: "Aria", help: "alti ariosi, armoniche leggere", kind: .slider(0, 1, Self.pct),
                    get: { ($0.airOn, $0.air) }, set: { s, on, v in if let on = on { s.airOn = on } else { s.air = v } }),
                Row(title: "Riverbero", help: "ambiente", kind: .popup(DSPData.rooms),
                    get: { ($0.revOn, Double($0.revRoom)) }, set: { s, on, v in if let on = on { s.revOn = on } else { s.revRoom = Int(v) } }),
                Row(title: "", help: "quantità", kind: .slider(0, 1, Self.pct),
                    get: { (false, $0.rev) }, set: { s, _, v in s.rev = v }),
                Row(title: "Colori pronti", help: "colore", kind: .popup(DSPData.colors.map { $0.name }),
                    get: { ($0.colorOn, Double($0.colorPreset)) }, set: { s, on, v in if let on = on { s.colorOn = on } else { s.colorPreset = Int(v) } }),
                Row(title: "", help: "quantità", kind: .slider(0, 1, Self.pct),
                    get: { (false, $0.colorAmount) }, set: { s, _, v in s.colorAmount = v }),
            ]),
            ("Automatici", [
                Row(title: "Livello intelligente", help: "volume costante fra brani (piano)", kind: .slider(0, 1, Self.pct),
                    get: { ($0.agcOn, $0.agcAmount) }, set: { s, on, v in if let on = on { s.agcOn = on } else { s.agcAmount = v } }),
                Row(title: "Auto-tono", help: "bassi e alti in equilibrio, piano (±3 dB)", kind: .none,
                    get: { ($0.autoOn, 0) }, set: { s, on, _ in if let on = on { s.autoOn = on } }),
                Row(title: "Segui la musica", help: "tocco di bassi/alti secondo il genere", kind: .slider(0, 1, Self.pct),
                    get: { ($0.followOn, $0.followAmount) }, set: { s, on, v in if let on = on { s.followOn = on } else { s.followAmount = v } }),
            ]),
            ("Studio", [
                Row(title: "Preciso", help: "fase lineare · più ritardo", kind: .none,
                    get: { ($0.linOn, 0) }, set: { s, on, _ in if let on = on { s.linOn = on } }),
                Row(title: "EQ dinamico", help: "zona", kind: .popup(DSPData.dynPresets.map { $0.0 }),
                    get: { ($0.dynOn, Double($0.dynPreset)) }, set: { s, on, v in if let on = on { s.dynOn = on } else { s.dynPreset = Int(v) } }),
                Row(title: "", help: "agisce sopra", kind: .slider(-60, 0, { String(format: "%.0f dB", $0).replacingOccurrences(of: "-", with: "−") }),
                    get: { (false, $0.dynThr) }, set: { s, _, v in s.dynThr = v.rounded() }),
                Row(title: "", help: "abbassa al max", kind: .slider(0, 12, { Self.db(-$0) }),
                    get: { (false, $0.dynRange) }, set: { s, _, v in s.dynRange = (v * 2).rounded() / 2 }),
                Row(title: "Allinea canali", help: "ritarda un canale", kind: .slider(-1000, 1000, { v in abs(v) < 2.5 ? "0 µs" : (v < 0 ? "S " : "D ") + "\(Int(abs(v))) µs" }),
                    get: { ($0.alignOn, $0.alignUs) }, set: { s, on, v in if let on = on { s.alignOn = on } else { s.alignUs = (v / 5).rounded() * 5 } }),
                Row(title: "Mid/Side", help: "dove agisce l'EQ", kind: .popup(["EQ solo al centro (Mid)", "EQ solo ai lati (Side)"]),
                    get: { ($0.msOn, Double($0.msMode)) }, set: { s, on, v in if let on = on { s.msOn = on } else { s.msMode = Int(v) } }),
                Row(title: "Compensa livello", help: "limitatore: stesso volume", kind: .none,
                    get: { ($0.limComp, 0) }, set: { s, on, _ in if let on = on { s.limComp = on } }),
                Row(title: "Dithering", help: "uscita", kind: .popup(["24 bit", "24 bit + noise shaping", "16 bit", "16 bit + noise shaping"]),
                    get: { ($0.ditherOn, Double($0.ditherMode)) }, set: { s, on, v in if let on = on { s.ditherOn = on } else { s.ditherMode = Int(v) } }),
                Row(title: "Bande Bark", help: "31 bande sulla scala dell'udito", kind: .none,
                    get: { ($0.barkOn, 0) }, set: { s, on, _ in if let on = on { s.barkOn = on } }),
                Row(title: "Tetto volume", help: "acceso consigliato", kind: .popup(["Automatico", "Manuale"]),
                    get: { ($0.ceilingOn, $0.ceilingAuto ? 0 : 1) }, set: { s, on, v in if let on = on { s.ceilingOn = on } else { s.ceilingAuto = Int(v) == 0 } }),
                Row(title: "", help: "tetto (manuale)", kind: .slider(-20, 0, { Self.db($0) }),
                    get: { (false, $0.ceilingDb) }, set: { s, _, v in s.ceilingDb = (v * 2).rounded() / 2; s.ceilingAuto = false }),
            ]),
            ("Respiro", [
                Row(title: "Respiro", help: "grandezza", kind: .slider(0, 1, Self.pct),
                    get: { ($0.respOn, $0.respSize) }, set: { s, on, v in if let on = on { s.respOn = on } else { s.respSize = v } }),
                Row(title: "", help: "aria", kind: .slider(0, 1, Self.pct), get: { (false, $0.respAir) }, set: { s, _, v in s.respAir = v }),
                Row(title: "", help: "corpo", kind: .slider(0, 1, Self.pct), get: { (false, $0.respBody) }, set: { s, _, v in s.respBody = v }),
                Row(title: "", help: "ampiezza", kind: .slider(0, 1, Self.pct), get: { (false, $0.respWidth) }, set: { s, _, v in s.respWidth = v }),
                Row(title: "", help: "spazio", kind: .slider(0, 1, Self.pct), get: { (false, $0.respSpace) }, set: { s, _, v in s.respSpace = v }),
            ]),
            ("Convoluzione", [
                Row(title: "Convoluzione", help: "file .wav", kind: .irButton,
                    get: { ($0.convOn, 0) }, set: { s, on, _ in if let on = on { s.convOn = on } }),
                Row(title: "", help: "livello", kind: .slider(0, 1, Self.pct),
                    get: { (false, $0.convMix) }, set: { s, _, v in s.convMix = v }),
            ]),
        ]
    }

    static let ceilings: [(String, Double)] = [("0 dB · mai più forte dell'originale", 0), ("−3 dB · cuffie sensibili", -3),
                                               ("−6 dB · cuffie molto sensibili (HD 569)", -6), ("−10 dB", -10)]
    /// una frase sotto ogni controllo
    static let notes: [String: String] = [
        "Presenza": "Alza la zona dei 3 kHz: voci e strumenti più vicini.",
        "Bassi": "Più corpo sotto 80 Hz, come la manopola dei bassi.",
        "Acuti": "Alza o abbassa tutto quello che sta sopra i 10 kHz.",
        "Loudness": "A volume basso rimette i bassi e gli alti che l'orecchio perde.",
        "Voce": "Alza la voce solo al centro: gli strumenti ai lati restano.",
        "Anti-rombo": "Taglia i bassissimi inutili (vibrazioni, rombo del giradischi).",
        "Alti morbidi": "Taglia gli alti estremi: meno fruscio e durezza.",
        "Anti-ronzio": "Toglie il ronzio della corrente (50 Hz e armoniche).",
        "Crossfeed": "Un po' di ogni canale passa all'altro, come ascoltando le casse.",
        "Ampiezza": "Restringe o allarga l'immagine stereo.",
        "Bassi mono": "I bassi sotto 120 Hz restano al centro, più compatti.",
        "Ambiente": "Le prime riflessioni di una piccola stanza, senza eco.",
        "Bilanciamento": "Sposta il suono verso sinistra o verso destra.",
        "Compressore": "Abbassa solo i passaggi forti: non alza mai il fruscio.",
        "Punch": "Attacchi di batteria e corde più netti.",
        "De-esser": "Abbassa solo le \"s\" quando sono taglienti.",
        "Anti-distorsione": "Se i picchi farebbero tagliare o lavorare troppo il limitatore, abbassa piano solo l'ingresso (max −12 dB). Automatico: il limite lo decide il limitatore. Manuale: scegli tu il picco massimo. I cursori non cambiano.",
        "Calore": "Leggera saturazione tipo valvola sui passaggi forti.",
        "Saturazione": "Armoniche calde: valvola (2a), nastro (3a, bassi rotondi, alti morbidi), trasformatore (solo i bassi). Al massimo ~1% a −12 dB.",
        "Aria": "Alti ariosi sopra 10 kHz: armoniche pari leggere, uguali piano o forte, e +2 dB sopra 12 kHz. Voci e strumenti restano puliti.",
        "Riverbero": "Uno spazio vero intorno alla musica: stanza, sala, teatro o chiesa. Niente bassi nel riverbero (resta pulito).",
        "Colori pronti": "Un colore già fatto con un solo cursore: usa Saturazione, Aria, Riverbero, Bassi+ e Ampiezza, ma non tocca quelle che hai acceso tu. Le cuffie famose sono in «Suona come».",
        "Brillantezza": "Alti più vivi e aperti sopra 9 kHz (fino a +3 dB), pulito: nessuna distorsione.",
        "Bassi+": "Armoniche dei bassi: si sentono anche su cuffie piccole.",
        "Elettronica": "Il carattere di un pre e di un finale (ispirato, non misurato).",
        "Casse in cuffia": "Il carattere di una cassa nota, con stanza e larghezza.",
        "Suona come": "Avvicina la tua cuffia a una cuffia di riferimento.",
        "Livello intelligente": "Volume simile fra un brano e l'altro (mai sopra il tetto).",
        "Auto-tono": "Corregge piano bassi e alti secondo la musica.",
        "Segui la musica": "Un tocco di bassi o alti secondo il genere del brano.",
        "Preciso": "Stessa curva senza spostare la fase; più ritardo: non per video e Bluetooth.",
        "EQ dinamico": "Abbassa la zona scelta solo quando suona troppo forte, il resto non cambia.",
        "Allinea canali": "Ritarda un canale di pochi µs per centrare l'immagine.",
        "Mid/Side": "L'EQ agisce solo al centro (voce, basso) o solo ai lati (ambiente).",
        "Compensa livello": "Con il limitatore acceso il volume percepito non scende.",
        "Dithering": "Un fruscio minimo e invisibile che pulisce l'uscita a 16 o 24 bit.",
        "Bande Bark": "Le 31 bande seguono la scala dell'orecchio: più fitte nei medi.",
        "Tetto volume": "Automatico: nessun taglio fisso, EQPec abbassa solo quando i picchi veri del brano lo chiedono (si vede in «anti-distorsione −x dB»): il resto, anche i suoni più deboli, resta come in Bypass. Manuale: un tetto fisso, tutta la musica scende di quei dB. Spento: protegge solo il limitatore.",
        "Respiro": "Suono più grande e aperto: aria sopra 12 kHz, corpo nei bassi (senza rombo), più largo, un filo di spazio.",
        "Convoluzione": "La risposta di una stanza o di una cassa presa da un file .wav.",
    ]
    static let freqGraph: Set<String> = ["Presenza", "Bassi", "Acuti", "Loudness", "Voce", "Anti-rombo", "Alti morbidi", "Anti-ronzio",
                                         "Elettronica", "Casse in cuffia", "EQ dinamico", "Respiro", "Aria"]
    static let dynGraph: [String: MiniGraph.Kind] = ["Compressore": .dyn(0.5), "De-esser": .dyn(0.3), "Punch": .dyn(-0.4),
        "Livello intelligente": .dyn(0.8), "Compensa livello": .dyn(0.2), "Calore": .dyn(0.25), "Saturazione": .dyn(0.3), "Tetto volume": .dyn(0.0),
        "Riverbero": .space(1.4), "Colori pronti": .space(1.15),
        "Crossfeed": .space(0.55), "Ampiezza": .space(1.0), "Bassi mono": .space(0.35), "Ambiente": .space(1.3),
        "Bilanciamento": .space(0.8), "Allinea canali": .space(0.9), "Mid/Side": .space(0.6)]
    static let liveNames: Set<String> = ["EQ dinamico", "Tetto volume", "Livello intelligente", "Auto-tono", "Segui la musica", "De-esser", "Brillantezza", "Bassi+", "Calore"]
    var liveNote: [String: String] = [:]   // valori che cambiano da soli, davanti alla frase (es. EQ dinamico)
    /// 0.18.1 chi ha acceso la funzione: "C" Consigliere, "S" Supervisore (titolo colorato e lettera accanto)
    var owner: [String: String] = [:]
    var auto: [String] = []   // 0.49.6 scelti dal Demiurgo: lavorano anche con la casella spenta
    private var styled: Set<Int> = []
    private var notesV: [Int: NSTextField] = [:]
    private var graphsV: [Int: MiniGraph] = [:]
    private var countLabel: NSTextField?
    private var graphSetup: DSPSetup?
    private lazy var scratch: OpaquePointer? = eqc_create(48000)
    private static var gFreqs: [Double] { Axis.points(40) }

    static let rowH: CGFloat = 23
    /// 0.21.0 mostra solo questi gruppi (nil: tutti)
    var only: Set<String>?
    var live: [String: String] = [:]    // valori che i moduli automatici cambiano da soli
    func build() {
        subviews.forEach { $0.removeFromSuperview() }
        rows = []; toggles = []; sliders = []; popups = []; values = []; notesV = [:]; graphsV = [:]; graphSetup = nil; styled = []
        let colW = (bounds.width - 24) / 2
        var col = 0
        var y: [CGFloat] = [22, 22]
        let cl = label("", 11, Theme.dim); cl.frame = NSRect(x: 0, y: 3, width: bounds.width - 100, height: 16); addSubview(cl); countLabel = cl
        let groups = spec()
        // gruppi a sinistra: Tono, Dinamica, Convoluzione; a destra: Spazio, Colore, Casse
        // Tono, Casse e cuffie, Dinamica, Spazio, Colore, Automatici, Studio, Convoluzione
        let place = [0, 1, 0, 1, 1, 1, 0, 1, 1]
        for (gi, (title, rs)) in groups.enumerated() {
            if let o = only { guard o.contains(title) else { continue }; col = title == "Spazio" ? 1 : 0 } else { col = place[gi] }
            let x0 = CGFloat(col) * (colW + 24)
            let t = label("", 10, Theme.dim)
            t.attributedStringValue = NSAttributedString(string: title.uppercased(), attributes: [.kern: 3.0, .font: Theme.font(10, .regular), .foregroundColor: Theme.dim])
            t.frame = NSRect(x: x0, y: y[col] + 6, width: colW, height: 14); addSubview(t)
            y[col] += 22
            var pending: Int? = nil
            func flushNote() {
                guard let k = pending else { return }
                pending = nil
                // frase lunga (o con valori che cambiano davanti): due righe, cosi' non si taglia
                let phrase = (Self.notes[rows[k].title] ?? "") + (Self.liveNames.contains(rows[k].title) ? " · adesso abbassa −10,0 dB" : "")
                let two = (phrase as NSString).size(withAttributes: [.font: Theme.font(10, .regular)]).width > colW - 82
                let n = label("", 10, Theme.dim); n.frame = NSRect(x: x0 + 76, y: y[col] - 1, width: colW - 76, height: two ? 27 : 14)
                addSubview(n); notesV[k] = n
                let g = MiniGraph(frame: NSRect(x: x0 + 20, y: y[col] - 1, width: 50, height: 14)); addSubview(g); graphsV[k] = g
                y[col] += two ? 28 : 15
            }
            for r in rs {
                let idx = rows.count
                if !r.title.isEmpty { flushNote() }
                rows.append(r)
                let yy = y[col]
                var tg: NSButton? = nil
                if !r.title.isEmpty {
                    let b = NSButton(checkboxWithTitle: r.title, target: self, action: #selector(toggled(_:)))
                    b.font = Theme.font(12, .regular); b.tag = idx
                    b.frame = NSRect(x: x0, y: yy, width: 136, height: 22); addSubview(b); tg = b
                } else {
                    let h = label(r.help, 11, Theme.dim, align: .right)
                    h.frame = NSRect(x: x0, y: yy + 3, width: 120, height: 16); addSubview(h)
                }
                toggles.append(tg)
                let cx = x0 + 138, cw = colW - 138 - 66
                var sl: NSSlider? = nil, pp: NSPopUpButton? = nil
                let val = label("", 11, Theme.dim, align: .right)
                switch r.kind {
                case .slider(let lo, let hi, _):
                    let s = NSSlider(value: lo, minValue: lo, maxValue: hi, target: self, action: #selector(slid(_:)))
                    s.controlSize = .small; s.isContinuous = true; s.tag = idx
                    s.frame = NSRect(x: cx, y: yy + 2, width: cw, height: 20); addSubview(s); sl = s
                case .popup(let items):
                    let p = NSPopUpButton(frame: NSRect(x: cx, y: yy, width: cw + 60, height: 22), pullsDown: false)
                    p.addItems(withTitles: items); p.controlSize = .small; p.font = Theme.font(11, .regular)
                    p.target = self; p.action = #selector(picked(_:)); p.tag = idx
                    addSubview(p); pp = p
                case .none:
                    let h = label(r.help, 11, Theme.dim); h.frame = NSRect(x: cx, y: yy + 3, width: cw, height: 16); addSubview(h)
                case .irButton:
                    let b = NSButton(title: "Carica file…", target: self, action: #selector(loadIR))
                    b.bezelStyle = .rounded; b.controlSize = .small; b.font = Theme.font(11, .regular)
                    b.frame = NSRect(x: cx - 4, y: yy - 1, width: 96, height: 24); addSubview(b)
                    let n = label("nessun file", 11, Theme.dim); n.frame = NSRect(x: cx + 96, y: yy + 3, width: cw - 36, height: 16); addSubview(n)
                    irLabel = n
                }
                sliders.append(sl); popups.append(pp)
                val.frame = NSRect(x: x0 + colW - 64, y: yy + 3, width: 64, height: 16); addSubview(val)
                values.append(val)
                tg?.toolTip = r.help
                y[col] += Self.rowH
                if !r.title.isEmpty { pending = idx }
            }
            flushNote()
            y[col] += 4
        }
        let off = NSButton(title: "Spegni tutti", target: self, action: #selector(allOff))
        off.isBordered = false
        off.attributedTitle = NSAttributedString(string: "Spegni tutti", attributes: [.foregroundColor: Theme.accent, .font: Theme.font(11, .regular)])
        off.frame = NSRect(x: bounds.width - 90, y: 2, width: 90, height: 18); if only == nil { addSubview(off) } else { cl.isHidden = true }
        setFrameSize(NSSize(width: bounds.width, height: max(y[0], y[1]) + 8))
        refresh()
    }

    func refresh() {
        for (i, r) in rows.enumerated() {
            let (on, v) = r.get(setup)
            toggles[i]?.state = on ? .on : .off
            if let b = toggles[i] {   // 0.18.1 accesa dal Consigliere o dal Supervisore: si vede subito
                if let who = owner[r.title], on {
                    let t = NSMutableAttributedString(string: r.title, attributes: [.font: Theme.font(12, .semibold), .foregroundColor: Theme.accent])
                    t.append(NSAttributedString(string: "  " + who, attributes: [.font: Theme.font(10, .bold), .foregroundColor: Theme.accent]))
                    b.attributedTitle = t
                    b.toolTip = (who == "S" ? "Accesa dal Supervisore. " : "Accesa dal Consigliere. ") + r.help
                    styled.insert(i)
                } else if auto.contains(r.title) {   // 0.49.6
                    let t = NSMutableAttributedString(string: r.title, attributes: [.font: Theme.font(12, .semibold), .foregroundColor: Theme.accent])
                    t.append(NSAttributedString(string: " · auto", attributes: [.font: Theme.font(10, .bold), .foregroundColor: Theme.accent]))
                    b.attributedTitle = t
                    b.toolTip = "In funzione: scelta dal Demiurgo. Si toglie dalla freccina sul tasto Demiurgo, «Può usare». La casella la accende anche a mano. " + r.help
                    styled.insert(i)
                } else if styled.contains(i) {   // solo le righe cambiate qui tornano come erano: titolo e spiegazione originali
                    b.title = r.title; b.font = Theme.font(12, .regular)
                    b.toolTip = r.help
                    styled.remove(i)
                }
            }
            sliders[i]?.doubleValue = v
            if let s = sliders[i] {   // 0.21.1 funzione spenta: cursore grigio, non sembra piu' accesa (le righe senza titolo seguono la loro funzione)
                var k = i
                while k > 0 && rows[k].title.isEmpty { k -= 1 }
                s.trackFillColor = rows[k].get(setup).0 ? nil : NSColor.gray.withAlphaComponent(0.5)
            }
            popups[i]?.selectItem(at: max(0, Int(v)))
            if case .slider(_, _, let fmt) = r.kind { values[i].stringValue = fmt(v) }
            if let t = live[r.title], on { values[i].stringValue = t; values[i].textColor = Theme.accent } else { values[i].textColor = Theme.dim }
            if live[r.title] == nil, case .none = r.kind { values[i].stringValue = "" }
        }
        irLabel?.stringValue = irName.isEmpty ? "nessun file" : irName
        let n = setup.onNames.count
        let autoText: String = auto.isEmpty ? "" : "Scelte dal Demiurgo: " + auto.joined(separator: ", ") + " (freccina sul Demiurgo per toglierle)"
        countLabel?.stringValue = n == 0 && !auto.isEmpty ? autoText : n == 0 ? "Qui è tutto spento. Tono, DAC e colore lavorano nelle altre schede: il riassunto è in Ascolto."
            : "\(n) funzion\(n == 1 ? "e accesa" : "i accese")" + (n >= 6 ? " · tante insieme si sommano e possono pompare il suono: prova a spegnerne qualcuna" : "")
        countLabel?.textColor = n >= 6 ? Theme.amber : Theme.dim
        for (k, v) in notesV {
            let t = rows[k].title
            let base = Self.notes[t] ?? ""
            if let ln = liveNote[t], rows[k].get(setup).0 || t == "Loudness" { v.stringValue = ln + " · " + base; v.textColor = Theme.accent } else { v.stringValue = base; v.textColor = Theme.dim }
        }
        if graphSetup != setup { graphSetup = setup; updateGraphs() }
    }

    /// piccolo grafico dell'effetto: curva in frequenza (solo quella funzione, ai valori scelti) o un disegno
    private func updateGraphs() {
        guard let sc = scratch else { return }
        for (k, g) in graphsV {
            let r = rows[k]
            if let kind = Self.dynGraph[r.title] {
                var kk = kind
                if r.title == "Ampiezza" { kk = .space(setup.width) }
                if r.title == "Bilanciamento" { kk = .space(1.0, setup.balance) }
                g.kind = kk; continue
            }
            guard Self.freqGraph.contains(r.title) else { g.kind = .none; continue }
            var out = [Double](repeating: 0, count: Self.gFreqs.count)
            var fr = Self.gFreqs
            if r.title == "EQ dinamico" {
                let dp = DSPData.dynPresets[max(0, min(DSPData.dynPresets.count - 1, setup.dynPreset))]
                var f = [eqc_filter(type: Int32(EQC_PEAK.rawValue), freq: dp.1, gain: -setup.dynRange, q: dp.2, enabled: 1)]
                eqc_set_param(sc, &f, 1, 0)
                var dd = DSPData.engine(DSPSetup(), macVolume: 1); dd.ceiling_db = 99; eqc_set_dsp(sc, &dd)
                eqc_response(sc, &fr, &out, Int32(fr.count))
                eqc_set_param(sc, nil, 0, 0)
            } else {
                var s = setup; s.allOff(); r.set(&s, true, 0)
                var dd = DSPData.engine(s, macVolume: 0.3); dd.ceiling_db = 99
                eqc_set_dsp(sc, &dd); eqc_set_presence(sc, s.presOn ? s.presDb : 0)
                eqc_response(sc, &fr, &out, Int32(fr.count))
                eqc_set_presence(sc, 0)
            }
            g.kind = .freq(out)
        }
    }
    deinit { if let s = scratch { eqc_destroy(s) } }

    private func changed(_ end: Bool) { updating = true; onChange?(setup, end); updating = false }
    @objc private func toggled(_ b: NSButton) { rows[b.tag].set(&setup, b.state == .on, 0); changed(true); refresh() }
    @objc private func slid(_ s: NSSlider) {
        let r = rows[s.tag]
        r.set(&setup, nil, s.doubleValue)
        // muovere una regolazione accende il modulo
        var k = s.tag
        while k > 0 && rows[k].title.isEmpty { k -= 1 }
        if !rows[k].title.isEmpty && !rows[k].get(setup).0 { rows[k].set(&setup, true, 0) }
        let end = NSApp.currentEvent?.type == .leftMouseUp
        changed(end); refresh()
    }
    @objc private func picked(_ p: NSPopUpButton) {
        rows[p.tag].set(&setup, nil, Double(p.indexOfSelectedItem))
        var k = p.tag
        while k > 0 && rows[k].title.isEmpty { k -= 1 }
        if !rows[k].title.isEmpty && !rows[k].get(setup).0 { rows[k].set(&setup, true, 0) }
        changed(true); refresh()
    }
    @objc private func loadIR() { onLoadIR?() }
    @objc private func allOff() { onAllOff?() }
}

/// Scheda Casse (come nella versione Python): casse in cuffia con elenco e ricerca, stanza, elettronica, casse vere.
final class SpeakersPanel: FlippedView, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    var setup = DSPSetup() { didSet { if !updating { refresh() } } }
    var onChange: ((DSPSetup, Bool) -> Void)?
    private var updating = false
    private var shown: [Int] = Array(0..<DSPData.speakers.count)
    private let table = NSTableView()
    private let search = NSSearchField()
    private let note = label("", 11, Theme.dim)
    private var sliders: [String: NSSlider] = [:], values: [String: NSTextField] = [:]
    private let xfPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let prePopup = NSPopUpButton(frame: .zero, pullsDown: false), finPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let elecCheck = NSButton(checkboxWithTitle: "Elettronica accesa", target: nil, action: nil)
    private let spkCheck = NSButton(checkboxWithTitle: "Casse in cuffia accese", target: nil, action: nil)
    private let elecInfo = label("", 10.5, Theme.accent)
    private let swapCheck = NSButton(checkboxWithTitle: "Scambia sinistra e destra", target: nil, action: nil)

    private func sec(_ t: String, _ x: CGFloat, _ y: CGFloat) {
        let l = label("", 10, Theme.dim)
        l.attributedStringValue = NSAttributedString(string: t.uppercased(), attributes: [.kern: 3.0, .font: Theme.font(10, .regular), .foregroundColor: Theme.dim])
        l.frame = NSRect(x: x, y: y, width: 360, height: 14); addSubview(l)
    }
    private func row(_ key: String, _ title: String, _ x: CGFloat, _ y: CGFloat, _ lo: Double, _ hi: Double) {
        let t = label(title, 12, Theme.text); t.frame = NSRect(x: x, y: y + 2, width: 110, height: 18); addSubview(t)
        let s = NSSlider(value: lo, minValue: lo, maxValue: hi, target: self, action: #selector(slid(_:)))
        s.controlSize = .small; s.isContinuous = true; s.identifier = NSUserInterfaceItemIdentifier(key)
        s.frame = NSRect(x: x + 112, y: y + 2, width: 180, height: 20); addSubview(s); sliders[key] = s
        let v = label("", 11, Theme.dim, align: .right); v.frame = NSRect(x: x + 296, y: y + 4, width: 64, height: 16); addSubview(v); values[key] = v
    }
    private func popup(_ p: NSPopUpButton, _ items: [String], _ x: CGFloat, _ y: CGFloat, _ w: CGFloat) {
        p.removeAllItems(); p.addItems(withTitles: items); p.controlSize = .small; p.font = Theme.font(11, .regular)
        p.target = self; p.action = #selector(picked(_:)); p.frame = NSRect(x: x, y: y, width: w, height: 22); addSubview(p)
    }

    func build() {
        subviews.forEach { $0.removeFromSuperview() }
        let L: CGFloat = 0, R: CGFloat = 398
        // sinistra: casse in cuffia
        sec("Casse in cuffia · carattere ispirato, non misure", L, 0)
        spkCheck.target = self; spkCheck.action = #selector(checked(_:)); spkCheck.font = Theme.font(12, .regular)
        spkCheck.frame = NSRect(x: L, y: 20, width: 200, height: 20); addSubview(spkCheck)
        search.placeholderString = "Cerca marca o modello"; search.delegate = self
        search.frame = NSRect(x: L + 204, y: 19, width: 166, height: 22); addSubview(search)
        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("c")); col.width = 350
        table.addTableColumn(col); table.headerView = nil; table.rowHeight = 20
        table.dataSource = self; table.delegate = self; table.backgroundColor = Theme.panel
        let sc = NSScrollView(frame: NSRect(x: L, y: 46, width: 370, height: 196))
        sc.documentView = table; sc.hasVerticalScroller = true; sc.drawsBackground = false
        addSubview(sc)
        note.frame = NSRect(x: L, y: 246, width: 370, height: 16); addSubview(note)
        row("spkAmount", "Intensità", L, 268, 0, 1.5)
        row("amb", "Stanza", L, 294, 0, 1)
        row("width", "Larghezza", L, 320, 0, 2)
        let xl = label("Crossfeed", 12, Theme.text); xl.frame = NSRect(x: L, y: 348, width: 110, height: 18); addSubview(xl)
        popup(xfPopup, ["Spento", "Leggero", "Medio", "Forte"], L + 112, 346, 180)
        let none = NSButton(title: "Nessuna cassa", target: self, action: #selector(noSpeaker))
        none.bezelStyle = .rounded; none.controlSize = .small; none.frame = NSRect(x: L, y: 380, width: 130, height: 24); addSubview(none)
        // destra: elettronica
        sec("Elettronica · pre e finale", R, 0)
        elecCheck.target = self; elecCheck.action = #selector(checked(_:)); elecCheck.font = Theme.font(12, .regular)
        elecCheck.frame = NSRect(x: R, y: 20, width: 200, height: 20); addSubview(elecCheck)
        let names = ["Nessuno"] + DSPData.amps.map { "\($0.name) · \($0.note)" }
        let pl = label("Sorgente / pre", 12, Theme.text); pl.frame = NSRect(x: R, y: 50, width: 110, height: 18); addSubview(pl)
        popup(prePopup, names, R + 112, 48, 258)
        let fl = label("Finale", 12, Theme.text); fl.frame = NSRect(x: R, y: 78, width: 110, height: 18); addSubview(fl)
        popup(finPopup, names, R + 112, 76, 258)
        row("elecAmount", "Intensità", R, 104, 0, 2)
        elecInfo.frame = NSRect(x: R, y: 126, width: 372, height: 16); elecInfo.lineBreakMode = .byTruncatingTail; addSubview(elecInfo)
        row("profAmount", "Profilo cuffia", R, 146, 0, 1)
        // destra: casse vere
        sec("Casse vere · in stanza", R, 184)
        row("delayL", "Ritardo sinistra", R, 204, 0, 20)
        row("delayR", "Ritardo destra", R, 230, 0, 20)
        let h = label("Sei più vicino a una cassa? Ritarda quella: circa 3 ms ogni metro di differenza.", 10.5, Theme.dim)
        h.frame = NSRect(x: R, y: 256, width: 370, height: 16); addSubview(h)
        swapCheck.target = self; swapCheck.action = #selector(checked(_:)); swapCheck.font = Theme.font(12, .regular)
        swapCheck.frame = NSRect(x: R, y: 278, width: 260, height: 20); addSubview(swapCheck)
        row("balance", "Bilanciamento", R, 304, -1, 1)
        refresh()
    }

    private func name(of i: Int) -> String { let s = DSPData.speakers[i]; return "\(s.brand) \(s.model)  ·  \(s.note)" }
    func numberOfRows(in tableView: NSTableView) -> Int { shown.count }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let t = (tableView.makeView(withIdentifier: NSUserInterfaceItemIdentifier("cell"), owner: self) as? NSTextField) ?? {
            let l = NSTextField(labelWithString: ""); l.identifier = NSUserInterfaceItemIdentifier("cell"); l.font = Theme.font(12, .regular); l.lineBreakMode = .byTruncatingTail; return l }()
        t.stringValue = name(of: shown[row]); t.textColor = Theme.text
        return t
    }
    func controlTextDidChange(_ obj: Notification) {
        let q = search.stringValue.lowercased().trimmingCharacters(in: .whitespaces)
        shown = DSPData.speakers.indices.filter { q.isEmpty || name(of: $0).lowercased().contains(q) }
        table.reloadData(); selectCurrent()
    }
    private func selectCurrent() {
        if let r = shown.firstIndex(of: setup.spk) { table.selectRowIndexes(IndexSet(integer: r), byExtendingSelection: false); table.scrollRowToVisible(r) }
        else { table.deselectAll(nil) }
    }

    func refresh() {
        spkCheck.state = setup.spkOn ? .on : .off
        elecCheck.state = setup.elecOn ? .on : .off
        swapCheck.state = setup.swapLR ? .on : .off
        selectCurrent()
        note.stringValue = DSPData.spkSummary(setup)
        note.toolTip = setup.spk >= 0 && setup.spk < DSPData.speakers.count ? name(of: setup.spk) + "\n" + note.stringValue : nil
        let vals: [String: Double] = ["spkAmount": setup.spkAmount, "amb": setup.ambOn ? setup.amb : 0, "width": setup.widthOn ? setup.width : 1,
                                      "elecAmount": setup.elecAmount, "profAmount": setup.profAmount, "delayL": setup.delayL, "delayR": setup.delayR, "balance": setup.balOn ? setup.balance : 0]
        for (k, v) in vals { sliders[k]?.doubleValue = v }
        func pct(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }
        values["spkAmount"]?.stringValue = pct(vals["spkAmount"]!); values["amb"]?.stringValue = pct(vals["amb"]!)
        values["width"]?.stringValue = pct(vals["width"]!); values["elecAmount"]?.stringValue = pct(setup.elecAmount); values["profAmount"]?.stringValue = pct(setup.profAmount)
        values["delayL"]?.stringValue = String(format: "%.1f ms", setup.delayL); values["delayR"]?.stringValue = String(format: "%.1f ms", setup.delayR)
        let b = vals["balance"]!
        values["balance"]?.stringValue = abs(b) < 0.03 ? "centro" : (b < 0 ? "S " : "D ") + pct(abs(b))
        xfPopup.selectItem(at: setup.xfeedOn ? setup.xfeedLevel + 1 : 0)
        prePopup.selectItem(at: setup.elecPre + 1); finPopup.selectItem(at: setup.elecFin + 1)
        elecInfo.stringValue = DSPData.elecSummary(setup); elecInfo.toolTip = elecInfo.stringValue
    }

    private func changed(_ end: Bool) { updating = true; onChange?(setup, end); updating = false; refresh() }
    @objc private func rowClicked() {
        let r = table.clickedRow >= 0 ? table.clickedRow : table.selectedRow
        guard r >= 0 && r < shown.count else { return }
        setup.spk = shown[r]; setup.spkOn = true
        changed(true)
    }
    func tableViewSelectionDidChange(_ n: Notification) {
        let r = table.selectedRow
        guard r >= 0 && r < shown.count, shown[r] != setup.spk else { return }
        setup.spk = shown[r]; setup.spkOn = true
        changed(true)
    }
    @objc private func noSpeaker() { setup.spkOn = false; setup.spk = -1; changed(true) }
    @objc private func checked(_ b: NSButton) {
        if b === spkCheck { setup.spkOn = b.state == .on }
        if b === elecCheck { setup.elecOn = b.state == .on }
        if b === swapCheck { setup.swapLR = b.state == .on }
        changed(true)
    }
    @objc private func picked(_ p: NSPopUpButton) {
        let i = p.indexOfSelectedItem
        if p === xfPopup { setup.xfeedOn = i > 0; if i > 0 { setup.xfeedLevel = i - 1 } }
        if p === prePopup { setup.elecPre = i - 1; setup.elecOn = true }
        if p === finPopup { setup.elecFin = i - 1; setup.elecOn = true }
        changed(true)
    }
    @objc private func slid(_ s: NSSlider) {
        let v = s.doubleValue
        switch s.identifier?.rawValue ?? "" {
        case "spkAmount": setup.spkAmount = v
        case "amb": setup.amb = v; setup.ambOn = v > 0.005
        case "width": setup.width = (v * 20).rounded() / 20; setup.widthOn = abs(setup.width - 1) > 0.001
        case "elecAmount": setup.elecAmount = v; setup.elecOn = true
        case "profAmount": setup.profAmount = v
        case "delayL": setup.delayL = (v * 10).rounded() / 10
        case "delayR": setup.delayR = (v * 10).rounded() / 10
        case "balance": setup.balance = (v * 20).rounded() / 20; setup.balOn = abs(setup.balance) > 0.001
        default: break
        }
        changed(NSApp.currentEvent?.type == .leftMouseUp)
    }
}
