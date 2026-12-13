import Foundation

/// 0.13.6 frequenza e bit del brano letti dal registro (log di sistema) dell'app Musica.
/// Per ogni brano Musica scrive righe come "asbdFormatID = qlac, sdFormatID = alac, lossless …" e
/// "sdBitDepth = 24 bit, asbdSampleRate = 96 kHz" (categoria «ampplay»). Sul Mac Musica NON cambia da sola la frequenza
/// dell'uscita (converte tutto a quella del dispositivo): il formato originale si sa solo da queste righe.
/// Servono un utente amministratore e il comando di sistema /usr/bin/log. Se non si puo', resta tutto come prima.
final class MusicFormat {
    struct Info: Equatable { var rate = 0.0; var bits = 0; var codec = ""; var lossless = false; var at = Date.distantPast }
    private(set) var history: [Info] = []      // ultimi formati annunciati (Musica prepara anche il brano dopo)
    private(set) var failed = ""               // perche' non si legge (vuoto = va)
    private(set) var started = false
    var onChange: (() -> Void)?
    private var proc: Process?
    private var partial = Info(), partialAt = Date.distantPast
    private var buf = ""
    static let predicate = "process == \"Music\" AND category == \"ampplay\""

    static func value(_ s: String, _ key: String, _ end: String) -> String? {
        guard let r = s.range(of: key) else { return nil }
        let rest = s[r.upperBound...]
        let e = rest.range(of: end)?.lowerBound ?? rest.endIndex
        let v = rest[..<e].trimmingCharacters(in: .whitespaces)
        return v.isEmpty || v.contains("<private>") ? nil : v
    }
    /// legge una riga; ritorna un formato completo quando trova la frequenza
    func feed(_ line: String, at now: Date) -> Info? {
        if now.timeIntervalSince(partialAt) > 2 { partial = Info() }   // pezzi di un brano precedente: si buttano
        var touched = false
        if let c = Self.value(line, "sdFormatID = ", ",") ?? Self.value(line, "asbdFormatID = ", ",") { partial.codec = c; touched = true }
        if line.contains("lossless") { partial.lossless = true; touched = true }
        if let b = Self.value(line, "sdBitDepth = ", " bit").flatMap({ Int($0) }) { partial.bits = b; touched = true }
        if touched { partialAt = now }
        guard let r = Self.value(line, "asbdSampleRate = ", " kHz").flatMap({ Double($0.replacingOccurrences(of: ",", with: ".")) }), r >= 8, r <= 768 else { return nil }
        var i = partial; i.rate = r * 1000; i.at = now
        if Self.value(line, "sdBitDepth = ", " bit") == nil && now.timeIntervalSince(partialAt) > 1 { i.bits = 0 }
        partial = Info(); partialAt = .distantPast
        return i
    }
    private func add(_ i: Info) {
        if let l = history.last, l.rate == i.rate, l.bits == i.bits, l.codec == i.codec, i.at.timeIntervalSince(l.at) < 2 { return }
        history.append(i); if history.count > 8 { history.removeFirst() }
    }
    /// il formato del brano partito a `start`: l'ultimo annunciato prima di start + 5 s (quello annunciato dopo e' il brano seguente)
    func info(trackStart start: Date) -> Info? {
        history.last { $0.at <= start.addingTimeInterval(5) }
    }
    func start() {
        guard !started else { return }
        started = true
        guard FileManager.default.isExecutableFile(atPath: "/usr/bin/log") else { failed = "manca /usr/bin/log"; return }
        // 1) l'ultimo brano: le righe degli ultimi 30 minuti
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/log")
            p.arguments = ["show", "--last", "30m", "--predicate", Self.predicate]
            let out = Pipe(); p.standardOutput = out; p.standardError = Pipe()
            do { try p.run() } catch { DispatchQueue.main.async { self?.failed = "log show: \(error.localizedDescription)" }; return }
            let data = out.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
            let text = String(decoding: data, as: UTF8.self)
            DispatchQueue.main.async {
                guard let self = self else { return }
                for l in text.split(separator: "\n") {
                    let s = String(l)
                    if let i = self.feed(s, at: Self.stamp(s) ?? Date()) { self.add(i) }
                }
                if !self.history.isEmpty { self.onChange?() }
            }
        }
        // 2) i brani che arrivano
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        p.arguments = ["stream", "--predicate", Self.predicate]
        let out = Pipe(), err = Pipe(); p.standardOutput = out; p.standardError = err
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            guard !d.isEmpty else { h.readabilityHandler = nil; return }
            let s = String(decoding: d, as: UTF8.self)
            DispatchQueue.main.async { self?.received(s) }
        }
        p.terminationHandler = { [weak self] pr in
            let e = String(decoding: err.fileHandleForReading.availableData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            DispatchQueue.main.async { self?.failed = "log stream finito (\(pr.terminationStatus))" + (e.isEmpty ? "" : ": " + String(e.prefix(160))) }
        }
        do { try p.run(); proc = p } catch { failed = "log stream: \(error.localizedDescription)" }
    }
    private func received(_ s: String) {
        buf += s
        while let r = buf.range(of: "\n") {
            let line = String(buf[..<r.lowerBound]); buf.removeSubrange(..<r.upperBound)
            if let i = feed(line, at: Date()) { add(i); onChange?() }
        }
        if buf.count > 20000 { buf = "" }
    }
    func stop() { proc?.terminate(); proc = nil }
    /// "2026-12-13 10:20:50.123456+0100" all'inizio della riga di log show
    static func stamp(_ s: String) -> Date? {
        guard s.count > 26 else { return nil }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSSSSSZ"
        return f.date(from: String(s.prefix(31)).trimmingCharacters(in: .whitespaces))
    }
    static func codecName(_ c: String) -> String {
        switch c.lowercased() {
        case "alac", "qlac": return "ALAC"
        case "aac ", "aac", "aach", "qach", "qaac": return "AAC"
        case "ec-3", "ec3", "qec3": return "Dolby"
        case "flac", "fLaC": return "FLAC"
        default: return c.uppercased()
        }
    }
}
