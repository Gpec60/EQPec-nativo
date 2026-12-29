import EQCore
import Foundation

/// Un filtro parametrico (formato compatibile con i preset JSON di EQPec Python).
struct Filter: Codable, Equatable {
    var type: String      // "peaking" | "lowshelf" | "highshelf"
    var freq: Double
    var gain: Double
    var q: Double
    var enabled: Bool = true

    /// 0.48.2 guadagno (dB) di questo filtro alla frequenza f (formule RBJ, a 48 kHz)
    func dbAt(_ f: Double) -> Double {
        guard enabled, gain != 0 else { return 0 }
        let fs = 48000.0, A = pow(10, gain / 40), w0 = 2 * Double.pi * min(freq, fs * 0.45) / fs, cw = cos(w0)
        let al = sin(w0) / (2 * max(0.1, q)), sa = 2 * sqrt(A) * al
        var b0 = 1.0, b1 = 0.0, b2 = 0.0, a0 = 1.0, a1 = 0.0, a2 = 0.0
        if type == "lowshelf" {
            b0 = A * ((A + 1) - (A - 1) * cw + sa); b1 = 2 * A * ((A - 1) - (A + 1) * cw); b2 = A * ((A + 1) - (A - 1) * cw - sa)
            a0 = (A + 1) + (A - 1) * cw + sa; a1 = -2 * ((A - 1) + (A + 1) * cw); a2 = (A + 1) + (A - 1) * cw - sa
        } else if type == "highshelf" {
            b0 = A * ((A + 1) + (A - 1) * cw + sa); b1 = -2 * A * ((A - 1) + (A + 1) * cw); b2 = A * ((A + 1) + (A - 1) * cw - sa)
            a0 = (A + 1) - (A - 1) * cw + sa; a1 = 2 * ((A - 1) - (A + 1) * cw); a2 = (A + 1) - (A - 1) * cw - sa
        } else {
            b0 = 1 + al * A; b1 = -2 * cw; b2 = 1 - al * A; a0 = 1 + al / A; a1 = -2 * cw; a2 = 1 - al / A
        }
        let w = 2 * Double.pi * f / fs, c1 = cos(w), s1 = sin(w), c2 = cos(2 * w), s2 = sin(2 * w)
        let nr = b0 + b1 * c1 + b2 * c2, ni = -(b1 * s1 + b2 * s2), dr = a0 + a1 * c1 + a2 * c2, di = -(a1 * s1 + a2 * s2)
        return 10 * log10(max(1e-20, (nr * nr + ni * ni) / max(1e-20, dr * dr + di * di)))
    }
    var c: eqc_filter {
        let t: Int32 = type == "lowshelf" ? Int32(EQC_LOWSHELF.rawValue) : type == "highshelf" ? Int32(EQC_HIGHSHELF.rawValue) : Int32(EQC_PEAK.rawValue)
        return eqc_filter(type: t, freq: freq, gain: gain, q: q, enabled: enabled ? 1 : 0)
    }
}

/// Profilo: filtri parametrici + preamp (preset o cuffia AutoEQ).
struct Profile: Codable, Equatable {
    var name: String
    var preamp: Double
    var filters: [Filter]
    static let none = Profile(name: "", preamp: 0, filters: [])
}

/// File preset su disco (compatibile con EQPec Python: name, preamp_db, bypass, bands).
private struct PresetFile: Codable {
    var name: String?
    var preamp_db: Double?
    var bypass: Bool?
    var bands: [Filter]?
    var eqpec_nativo: Native?
    struct Native: Codable { var profile: [Filter]; var profile_preamp: Double; var graphic: [Double]
                             var level: Double?; var q_index: Int?; var layout: Int?
                             var presence: Double?; var lim_type: Int?; var lim_thr: Double?
                             var band_q: [Double]?; var dsp: DSPSetup?
                             var user_filters: [UserFilter]?; var advisor_filters: [UserFilter]?; var points: [EQPoint]? }
}

/// Un'impostazione completa di EQPec: e' quello che sta in A, in B e in un preset.
struct Setup: Codable, Equatable {
    var gains = [Double](repeating: 0, count: 31)
    var profile = Profile.none
    var level = 0.0
    var qIndex = 2
    var layout = 0
    var name = ""
    var presence = 0.0
    var limType = 1          // 0 spento, 1 morbido, 2 true-peak, 3 valvolare, 4 nastro
    var limThr = -0.5        // dBFS
    var bandQ = [Double](repeating: Presets.graphicQ, count: 31)   // Q di ogni banda
    var dsp = DSPSetup()
    var filters: [UserFilter] = []       // 0.11.0 scheda Filtri: i miei filtri
    var advisor: [UserFilter] = []       // 0.11.0 filtri del Consigliere (5 posti fissi, vuoto = nessuno)
    var points = EQPoint.defaults        // 0.13.4 modo Punti della scheda Bande (tutti a 0 = suono identico)
    var advFrom = ""                     // 0.13.3 da dove vengono: "" / "Consigliere" = lui, altrimenti "preset «nome»" ecc.
    static let flat = Setup()
    init() {}
    // le impostazioni salvate dalle versioni precedenti non hanno tutti i campi
    init(from dec: Decoder) throws {
        let c = try dec.container(keyedBy: CodingKeys.self)
        gains = try c.decodeIfPresent([Double].self, forKey: .gains) ?? gains
        profile = try c.decodeIfPresent(Profile.self, forKey: .profile) ?? profile
        level = try c.decodeIfPresent(Double.self, forKey: .level) ?? 0
        qIndex = try c.decodeIfPresent(Int.self, forKey: .qIndex) ?? 2
        layout = try c.decodeIfPresent(Int.self, forKey: .layout) ?? 0
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        presence = try c.decodeIfPresent(Double.self, forKey: .presence) ?? 0
        limType = try c.decodeIfPresent(Int.self, forKey: .limType) ?? 1
        limThr = try c.decodeIfPresent(Double.self, forKey: .limThr) ?? -0.5
        if let q = try c.decodeIfPresent([Double].self, forKey: .bandQ), q.count == 31 { bandQ = q }
        filters = (try? c.decodeIfPresent([UserFilter].self, forKey: .filters)) ?? []
        advisor = (try? c.decodeIfPresent([UserFilter].self, forKey: .advisor)) ?? []
        advFrom = (try? c.decodeIfPresent(String.self, forKey: .advFrom)) ?? ""
        if let pts = try? c.decodeIfPresent([EQPoint].self, forKey: .points), !pts.isEmpty { points = pts }
        if let d = try c.decodeIfPresent(DSPSetup.self, forKey: .dsp) { dsp = d }
        else if presence != 0 { dsp.presOn = true; dsp.presDb = presence }   // 0.3.0: Presenza era un cursore a parte
    }
}

enum Presets {
    static let isoFreqs: [Double] = (0..<31).map { eqc_band_freq(Int32($0)) }
    /// frequenze attuali delle bande (ISO o Bark), per esportare
    static var bandFreqs: [Double] = isoFreqs
    static let graphicQ = 2.0

    static var supportDir: URL {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("EQPec")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    static var userDir: URL {
        let u = supportDir.appendingPathComponent("Preset")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    static var resources: URL {
        if let r = Bundle.main.resourceURL, FileManager.default.fileExists(atPath: r.appendingPathComponent("autoeq_index.json").path) { return r }
        return URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Resources")
    }

    static func list(_ dir: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension.lowercased() == "json" }
            .sorted { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }
    }
    static var builtIn: [URL] { list(resources.appendingPathComponent("Presets")) }
    static var user: [URL] { list(userDir) }

    /// Carica un preset JSON (EQPec nativo o Python) o un file di testo AutoEQ / Equalizer APO.
    /// Un preset sostituisce tutto: quello che il file non dice torna al valore neutro.
    static func load(_ url: URL, current: Setup) -> Setup? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let base = url.deletingPathExtension().lastPathComponent
        var st = Setup.flat
        st.qIndex = current.qIndex; st.layout = current.layout
        st.limType = current.limType; st.limThr = current.limThr
        if url.pathExtension.lowercased() == "json" {
            guard let p = try? JSONDecoder().decode(PresetFile.self, from: data) else { return nil }
            st.name = p.name ?? base
            if let n = p.eqpec_nativo {
                st.profile = Profile(name: n.profile.isEmpty ? "" : st.name, preamp: n.profile_preamp, filters: n.profile)
                if n.graphic.count == 31 { st.gains = n.graphic }
                st.level = n.level ?? 0
                if let q = n.q_index { st.qIndex = q }
                if let l = n.layout { st.layout = l }
                st.presence = n.presence ?? 0
                if let q = n.band_q, q.count == 31 { st.bandQ = q }
                if let d = n.dsp { st.dsp = d } else if st.presence != 0 { st.dsp.presOn = true; st.dsp.presDb = st.presence }
                if let t = n.lim_type { st.limType = t }
                if let t = n.lim_thr { st.limThr = t }
                st.filters = n.user_filters ?? []
                st.advisor = n.advisor_filters ?? []
                if let pts = n.points, !pts.isEmpty { st.points = pts }
                return st
            }
            let bands = p.bands ?? []
            // 31 bande grafiche (preset salvati dalla versione Python)?
            if bands.count == 31, zip(bands, isoFreqs).allSatisfy({ $0.type == "peaking" && abs($0.freq / $1 - 1) < 0.05 }) {
                st.gains = bands.map { $0.enabled ? $0.gain : 0 }
                st.level = p.preamp_db ?? 0
                return st
            }
            st.profile = Profile(name: st.name, preamp: p.preamp_db ?? 0, filters: Array(bands.prefix(Int(EQC_MAX_PARAM))))
            return st
        }
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else { return nil }
        let p = parseAutoEQ(text, name: base)
        guard !p.filters.isEmpty else { return nil }
        st.profile = p; st.name = base
        return st
    }

    /// Salva un preset completo (bande, profilo, Livello, Q, numero di bande).
    /// Il campo "bands" resta leggibile anche da EQPec Python.
    static func save(_ url: URL, _ st: Setup, graphicFilters: [Double], qs: [Double]) throws {
        var bands = st.profile.filters + st.points.filter { !$0.isFlat }.map { $0.filter }
        for (i, (f, g)) in zip(bandFreqs, graphicFilters).enumerated() where abs(g) > 0.01 {
            bands.append(Filter(type: "peaking", freq: f, gain: (g * 100).rounded() / 100, q: qs[i]))
        }
        let p = PresetFile(name: st.name, preamp_db: st.profile.preamp + st.level, bypass: false, bands: bands,
                           eqpec_nativo: .init(profile: st.profile.filters, profile_preamp: st.profile.preamp, graphic: st.gains,
                                               level: st.level, q_index: st.qIndex, layout: st.layout,
                                               presence: st.presence, lim_type: st.limType, lim_thr: st.limThr,
                                               band_q: st.bandQ, dsp: st.dsp,
                                               user_filters: st.filters.isEmpty ? nil : st.filters,
                                               advisor_filters: st.advisor.isEmpty ? nil : st.advisor,
                                               points: st.points.allSatisfy({ $0.isFlat }) ? nil : st.points))
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(p).write(to: url)
    }

    /// Esporta in formato Equalizer APO / AutoEQ (testo), usabile in altri equalizzatori.
    static func exportAPO(_ url: URL, _ st: Setup, graphicFilters: [Double], qs: [Double]) throws {
        var lines = ["Preamp: \(String(format: "%.1f", st.profile.preamp + st.level)) dB"]
        var n = 1
        func add(_ t: String, _ f: Double, _ g: Double, _ qq: Double) {
            lines.append("Filter \(n): ON \(t) Fc \(String(format: "%.0f", f)) Hz Gain \(String(format: "%.1f", g)) dB Q \(String(format: "%.2f", qq))")
            n += 1
        }
        for f in st.profile.filters where f.enabled {
            add(f.type == "lowshelf" ? "LSC" : f.type == "highshelf" ? "HSC" : "PK", f.freq, f.gain, f.q)
        }
        for (i, (f, g)) in zip(bandFreqs, graphicFilters).enumerated() where abs(g) > 0.01 { add("PK", f, g, qs[i]) }
        if abs(st.presence) > 0.01 { add("PK", 3000, st.presence, 0.7) }
        for f in st.filters + st.advisor { for l in f.apo { lines.append("Filter \(n): \(l)"); n += 1 } }   // scheda Filtri e Consigliere
        try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    /// Formato AutoEQ "ParametricEQ.txt" / Equalizer APO:
    /// "Preamp: -6.0 dB" e "Filter 1: ON PK Fc 105 Hz Gain 2.6 dB Q 0.70" (LSC/HSC/LS/HS).
    static func parseAutoEQ(_ text: String, name: String) -> Profile {
        var pre = 0.0
        var out: [Filter] = []
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            let tok = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            if line.lowercased().hasPrefix("preamp:"), tok.count >= 2, let v = Double(tok[1]) { pre = v; continue }
            guard line.lowercased().hasPrefix("filter"), let onIdx = tok.firstIndex(where: { $0 == "ON" || $0 == "OFF" }),
                  onIdx + 1 < tok.count else { continue }
            let kind = tok[onIdx + 1].uppercased()
            func num(after key: String) -> Double? {
                guard let i = tok.firstIndex(where: { $0.caseInsensitiveCompare(key) == .orderedSame }), i + 1 < tok.count else { return nil }
                return Double(tok[i + 1].replacingOccurrences(of: ",", with: "."))
            }
            guard let fc = num(after: "Fc") else { continue }
            let gain = num(after: "Gain") ?? 0
            var q = num(after: "Q") ?? 0.707
            if let bw = num(after: "Oct") ?? num(after: "BW") {  // "BW Oct 1.0"
                let p = pow(2.0, bw); q = sqrt(p) / (p - 1)
            }
            let type: String
            switch kind {
            case "PK", "PEQ", "MODAL": type = "peaking"
            case "LSC", "LS", "LSQ", "LSCQ": type = "lowshelf"
            case "HSC", "HS", "HSQ", "HSCQ": type = "highshelf"
            default: continue
            }
            out.append(Filter(type: type, freq: fc, gain: gain, q: q, enabled: tok[onIdx] == "ON"))
            if out.count == Int(EQC_MAX_PARAM) { break }
        }
        return Profile(name: name, preamp: pre, filters: out)
    }
}

/// Catalogo cuffie AutoEQ (Jaakko Pasanen, licenza MIT): ~9000 modelli.
final class HeadphoneCatalog {
    struct Entry: Decodable { let n: String; let p: String; let s: String; let r: String?; let k: String }
    private(set) var entries: [Entry] = []
    private var builtin: [String: String] = [:]
    static let raw = "https://raw.githubusercontent.com/jaakkopasanen/AutoEq/master/results/"
    static let rank = ["oratory1990", "crinacle", "Rtings", "Innerfidelity", "HypetheSonics", "Super Review", "Headphone.com Legacy"]

    init() {
        let r = Presets.resources
        if let d = try? Data(contentsOf: r.appendingPathComponent("autoeq_index.json")),
           let e = try? JSONDecoder().decode([Entry].self, from: d) { entries = e }
        if let d = try? Data(contentsOf: r.appendingPathComponent("autoeq_builtin.json")),
           let b = try? JSONDecoder().decode([String: String].self, from: d) { builtin = b }
    }

    /// minuscole, senza spazi/trattini/punti: "HD-560 s" -> "hd560s"
    static func compact(_ s: String) -> String { String(s.lowercased().filter { $0.isLetter || $0.isNumber }) }
    private lazy var compactNames: [String] = entries.map { Self.compact($0.n) }

    /// 0.49.6 il nome di un preset e' il nome di una cuffia? («IE 200» si', «Bass Boost» no: serve un numero di modello)
    func isModel(_ name: String) -> Bool {
        let n = Self.compact(name)
        guard n.count >= 5, n.contains(where: { $0.isNumber }) else { return false }
        return compactNames.contains { $0.contains(n) }
    }
    func search(_ q: String, limit: Int = 25) -> [Entry] {
        let words = q.lowercased().split(whereSeparator: { " -_.,/".contains($0) }).map { Self.compact(String($0)) }.filter { !$0.isEmpty }
        guard !words.isEmpty else { return [] }
        // le parole si cercano anche attaccate: "hd 560s", "hd560s", "hd-560-s" trovano tutti "HD 560S"
        let joined = words.joined()
        let hits = entries.indices.filter { i in
            let n = compactNames[i]
            return words.allSatisfy { n.contains($0) } || n.contains(joined)
        }.map { entries[$0] }
        func score(_ e: Entry) -> Int { (Self.rank.firstIndex(of: e.s) ?? 9) + (e.k == "over-ear" ? 0 : 1) }
        return Array(hits.sorted { (score($0), $0.n.count) < (score($1), $1.n.count) }.prefix(limit))
    }

    /// Nessun risultato: modelli simili (stessa marca/sigla, numero piu' corto). Es. "HD 567" -> HD 560S, HD 565, HD 569.
    func similar(_ q: String, limit: Int = 12) -> [Entry] {
        var words = q.lowercased().split(whereSeparator: { " -_.,/".contains($0) }).map { Self.compact(String($0)) }.filter { !$0.isEmpty }
        guard let wi = words.lastIndex(where: { $0.contains(where: { $0.isNumber }) }) else { return [] }
        while words[wi].count > 2 {
            words[wi].removeLast()
            let r = search(words.joined(separator: " "), limit: 200)
            if !r.isEmpty {
                var seen = Set<String>()
                return Array(r.filter { seen.insert($0.n).inserted }.prefix(limit))
            }
        }
        return []
    }

    /// Profilo standard quando le cuffie non sono nel catalogo: correzione generica e leggera
    /// verso una curva neutra (un po' di bassi profondi, presenza ammorbidita). Non e' una misura.
    static let standard = Profile(name: "Profilo standard (generico)", preamp: -2.5, filters: [
        Filter(type: "lowshelf", freq: 105, gain: 2.5, q: 0.7),
        Filter(type: "peaking", freq: 3000, gain: -1.5, q: 1.2),
        Filter(type: "peaking", freq: 7000, gain: -1.0, q: 2.0),
    ])

    /// Indovina il modello dal nome del dispositivo (USB / Bluetooth), es. "Sony WH-1000XM4",
    /// "AirPods Pro di Giuseppe", "Giuseppe's AirPods Max", "HD 660S USB Audio".
    static func guess(_ cat: HeadphoneCatalog, deviceName: String) -> Entry? {
        var name = deviceName.replacingOccurrences(of: "’", with: "'")
        if let r = name.range(of: "'s ") { name = String(name[r.upperBound...]) }         // "Giuseppe's AirPods"
        if let r = name.range(of: " di ", options: .backwards) { name = String(name[..<r.lowerBound]) }  // "AirPods di Giuseppe"
        let noise: Set<String> = ["headphones", "headphone", "headset", "cuffie", "usb", "audio", "bluetooth", "stereo", "output",
                                  "uscita", "device", "dac", "amp", "le", "the", "wireless", "hands-free", "a2dp", "(bluetooth)"]
        var words = name.lowercased().split(whereSeparator: { " ()[],".contains($0) }).map(String.init).filter { !noise.contains($0) }
        guard !words.isEmpty else { return nil }
        // prova con tutte le parole, poi togliendone una alla volta dalla fine (es. "WH-1000XM4 Sony Edition")
        while !words.isEmpty {
            let q = words.joined(separator: " ")
            if q.count >= 3, let hit = cat.search(q, limit: 1).first { return hit }
            words.removeLast()
            if words.count == 1 && words[0].count < 4 { break }   // una sola parola corta (es. "sony"): troppo vago
        }
        return nil
    }

    static func label(_ e: Entry) -> String {
        let k = ["over-ear": "cuffia", "in-ear": "in-ear", "earbud": "earbud"][e.k] ?? e.k
        return "\(e.n)  ·  \(k)  ·  \(e.s)"
    }

    private func cacheFile(_ e: Entry) -> URL {
        let safe = (e.p.removingPercentEncoding ?? e.p).map { $0.isLetter || $0.isNumber || ".-_".contains($0) ? $0 : "_" }
        let dir = Presets.supportDir.appendingPathComponent("AutoEQ")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(String(safe) + ".txt")
    }

    /// 0.16.0 misura della cuffia (AutoEQ, file .csv): frequenze e scarto dal bersaglio Harman (lisciato), gia' corretto per il banco di misura.
    func curve(_ e: Entry, done: @escaping (([Double], [Double])?) -> Void) {
        let f = cacheFile(e).deletingPathExtension().appendingPathExtension("csv")
        func parse(_ t: String) -> ([Double], [Double])? {
            let lines = t.split(whereSeparator: { $0 == "\n" || $0 == "\r" })
            guard let head = lines.first?.split(separator: ",").map({ String($0).trimmingCharacters(in: .whitespaces) }),
                  let fi = head.firstIndex(of: "frequency") else { return nil }
            guard let ei = head.firstIndex(of: "error_smoothed") ?? head.firstIndex(of: "error") else { return nil }
            var fr: [Double] = [], er: [Double] = []
            for l in lines.dropFirst() {
                let c = l.split(separator: ",", omittingEmptySubsequences: false)
                guard c.count > max(fi, ei), let a = Double(c[fi]), let b = Double(c[ei]), a > 0 else { continue }
                fr.append(a); er.append(b)
            }
            return fr.count > 20 ? (fr, er) : nil
        }
        if let t = try? String(contentsOf: f, encoding: .utf8), let r = parse(t) { done(r); return }
        let model = (e.p.removingPercentEncoding ?? e.p).split(separator: "/").last.map(String.init) ?? e.n
        let file = (model + ".csv").addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ""
        guard let url = URL(string: Self.raw + e.p + "/" + file) else { done(nil); return }
        URLSession.shared.dataTask(with: url) { data, resp, _ in
            var r: ([Double], [Double])?
            if let data = data, (resp as? HTTPURLResponse)?.statusCode == 200, let t = String(data: data, encoding: .utf8), let p = parse(t) {
                try? t.write(to: f, atomically: true, encoding: .utf8); r = p
            }
            DispatchQueue.main.async { done(r) }
        }.resume()
    }

    /// Profilo della cuffia: incluso, gia' scaricato, oppure scaricato ora da internet (AutoEQ).
    func profile(_ e: Entry, done: @escaping (Profile?) -> Void) {
        if let t = builtin[e.p] { done(Presets.parseAutoEQ(t, name: e.n)); return }
        let f = cacheFile(e)
        if let t = try? String(contentsOf: f, encoding: .utf8) { done(Presets.parseAutoEQ(t, name: e.n)); return }
        let model = (e.p.removingPercentEncoding ?? e.p).split(separator: "/").last.map(String.init) ?? e.n
        let file = (model + " ParametricEQ.txt").addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ""
        guard let url = URL(string: Self.raw + e.p + "/" + file) else { done(nil); return }
        URLSession.shared.dataTask(with: url) { data, resp, _ in
            var p: Profile?
            if let data = data, (resp as? HTTPURLResponse)?.statusCode == 200, let t = String(data: data, encoding: .utf8) {
                let prof = Presets.parseAutoEQ(t, name: e.n)
                if !prof.filters.isEmpty { try? t.write(to: f, atomically: true, encoding: .utf8); p = prof }
            }
            DispatchQueue.main.async { done(p) }
        }.resume()
    }
}

/// I profili cuffie scritti da te: file .txt (formato AutoEQ / Equalizer APO) in Application Support/EQPec/Cuffie.
enum MyHeadphones {
    static var dir: URL {
        let u = Presets.supportDir.appendingPathComponent("Cuffie")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    static func url(_ name: String) -> URL { dir.appendingPathComponent(name + ".txt") }
    static func names() -> [String] {
        let fs = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return fs.filter { $0.pathExtension.lowercased() == "txt" }.map { $0.deletingPathExtension().lastPathComponent }
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }
    static func load(_ name: String) -> Profile? {
        guard let t = try? String(contentsOf: url(name), encoding: .utf8) else { return nil }
        let p = Presets.parseAutoEQ(t, name: name)
        return p.filters.isEmpty && p.preamp == 0 ? nil : p
    }
    static func text(_ p: Profile) -> String {
        var lines = ["# EQPec · profilo cuffia «\(p.name)»", "Preamp: \(String(format: "%.1f", p.preamp)) dB"]
        for (i, f) in p.filters.enumerated() where f.enabled {
            let t = f.type == "lowshelf" ? "LSC" : f.type == "highshelf" ? "HSC" : "PK"
            lines.append("Filter \(i + 1): ON \(t) Fc \(String(format: "%.1f", f.freq)) Hz Gain \(String(format: "%.2f", f.gain)) dB Q \(String(format: "%.3f", f.q))")
        }
        return lines.joined(separator: "\n") + "\n"
    }
    static func save(_ p: Profile, as name: String) throws {
        try text(p).write(to: url(name), atomically: true, encoding: .utf8)
    }
}
