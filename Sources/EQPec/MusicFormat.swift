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
    private var buf = "", waiting = 0
    static let predicate = "process == \"Music\" AND (category == \"ampplay\" OR eventMessage CONTAINS \"subaq_buildCAAudioQueue\" OR eventMessage CONTAINS \"ACAppleLosslessDecoder\")"

    static func value(_ s: String, _ key: String, _ end: String) -> String? {
        guard let r = s.range(of: key) else { return nil }
        let rest = s[r.upperBound...]
        let e = rest.range(of: end)?.lowerBound ?? rest.endIndex
        let v = rest[..<e].trimmingCharacters(in: .whitespaces)
        return v.isEmpty || v.contains("<private>") ? nil : v
    }
    /// legge una riga; ritorna un formato completo quando trova la frequenza
    func feed(_ line: String, at now: Date) -> Info? {
        // 0.36.5 macOS 11 non scrive le righe «ampplay»: il formato si legge dal decodificatore Lossless e dalla coda audio
        if line.contains("ACAppleLosslessDecoder") {
            guard line.contains("Input format:"), let r = Self.value(line, "ch,", " Hz").flatMap({ Double($0) }), r >= 8000, r <= 768000 else { return nil }
            var i = Info(); i.rate = r; i.codec = "alac"; i.lossless = true; i.at = now
            i.bits = Self.value(line, "from ", "-bit source").flatMap({ Int($0) }) ?? 0
            return i
        }
        if line.contains("subaq_buildCAAudioQueue") {
            guard line.contains("Created new AudioQueue"), let c = Self.value(line, "for format '", "'"),
                  let r = Self.value(line, "sampleRate:", " ").flatMap({ Double($0) }), r >= 8000, r <= 768000 else { return nil }
            if Self.codecName(c) == "ALAC" { return nil }   // lo dice meglio il decodificatore, con i bit
            var i = Info(); i.rate = r; i.codec = c; i.at = now
            return i
        }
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
        // Musica parte in AAC e mezzo secondo dopo passa al Lossless: l'AAC di passaggio non conta
        if i.lossless, let l = history.last, Self.codecName(l.codec) == "AAC", i.at.timeIntervalSince(l.at) < 3 { history.removeLast() }
        if let l = history.last, l.rate == i.rate, l.bits == i.bits, l.codec == i.codec, i.at.timeIntervalSince(l.at) < 2 { return }
        history.append(i); if history.count > 8 { history.removeFirst() }
    }
    /// il formato del brano partito a `start`: l'ultimo annunciato prima di start + 5 s (quello annunciato dopo e' il brano seguente)
    func info(trackStart start: Date) -> Info? {
        let base = history.last { $0.at <= start.addingTimeInterval(5) }
        if let b = base, b.lossless { return b }   // con la rete lenta il Lossless arriva anche dopo: nel primo minuto e mezzo vale
        return history.first { $0.lossless && $0.at > start.addingTimeInterval(5) && $0.at <= start.addingTimeInterval(90) } ?? base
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
        listen()
    }
    private var again = 0, closing = false
    /// 2) i brani che arrivano. 0.43.1 se il comando finisce da solo riparte (fino a 5 volte): senza, "Nativa" restava ferma sull'ultima frequenza
    private func listen() {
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
            DispatchQueue.main.async {
                guard let self = self, !self.closing else { return }
                self.failed = "log stream finito (\(pr.terminationStatus))" + (e.isEmpty ? "" : ": " + String(e.prefix(160)))
                Log.write("formato dei brani: " + self.failed)
                guard self.again < 5 else { return }
                self.again += 1
                DispatchQueue.main.asyncAfter(deadline: .now() + 5 * Double(self.again)) { [weak self] in
                    guard let self = self, !self.closing else { return }
                    self.failed = ""; self.buf = ""; self.listen()
                }
            }
        }
        do { try p.run(); proc = p } catch { failed = "log stream: \(error.localizedDescription)" }
    }
    private func received(_ s: String) {
        buf += s
        while let r = buf.range(of: "\n") {
            let line = String(buf[..<r.lowerBound]); buf.removeSubrange(..<r.upperBound)
            guard let i = feed(line, at: Date()) else { continue }
            if Self.codecName(i.codec) == "AAC" {   // si aspetta: se arriva il Lossless, l'uscita non cambia frequenza due volte
                waiting += 1
                let k = waiting
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
                    guard let self = self, k == self.waiting else { return }
                    self.add(i); self.onChange?()
                }
            } else { waiting += 1; add(i); onChange?() }
        }
        if buf.count > 20000 { buf = "" }
    }
    func stop() { closing = true; proc?.terminate(); proc = nil }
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
