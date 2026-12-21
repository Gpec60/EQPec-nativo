import AppKit
import EQCore

/// 0.13.4 scheda Bande, modo «Punti»: pochi punti grandi (campane e scaffali) da trascinare.
struct EQPoint: Codable, Equatable {
    var name: String
    var type: String      // "peaking" | "lowshelf" | "highshelf"
    var freq: Double
    var gain: Double
    var q: Double
    var filter: Filter { Filter(type: type, freq: freq, gain: gain, q: q) }
    /// i cinque punti di partenza: larghezza gia' scelta, tutti a 0 dB (= suono identico)
    static let defaults: [EQPoint] = [
        EQPoint(name: "Bassi", type: "lowshelf", freq: 80, gain: 0, q: 0.7),
        EQPoint(name: "Calore", type: "peaking", freq: 300, gain: 0, q: 0.9),
        EQPoint(name: "Medi", type: "peaking", freq: 1200, gain: 0, q: 0.9),
        EQPoint(name: "Voci", type: "peaking", freq: 3200, gain: 0, q: 0.9),
        EQPoint(name: "Alti", type: "highshelf", freq: 9000, gain: 0, q: 0.7)]
    var isFlat: Bool { abs(gain) < 0.05 }
}

/// Risposte dei biquad (formule dell'Audio EQ Cookbook) calcolate in Swift: per il disegno e per il calcolo dei profili.
enum RBJ {
    static func db(_ type: String, _ f0: Double, _ g: Double, _ q: Double, _ f: Double, fs: Double = 48000) -> Double {
        guard abs(g) > 1e-6 else { return 0 }
        let A = pow(10, g / 40), w0 = 2 * Double.pi * min(f0, fs * 0.45) / fs, cw = cos(w0), al = sin(w0) / (2 * max(0.1, q)), sa = 2 * sqrt(A) * al
        var b = [0.0, 0, 0], a = [0.0, 0, 0]
        switch type {
        case "lowshelf":
            b = [A * ((A + 1) - (A - 1) * cw + sa), 2 * A * ((A - 1) - (A + 1) * cw), A * ((A + 1) - (A - 1) * cw - sa)]
            a = [(A + 1) + (A - 1) * cw + sa, -2 * ((A - 1) + (A + 1) * cw), (A + 1) + (A - 1) * cw - sa]
        case "highshelf":
            b = [A * ((A + 1) + (A - 1) * cw + sa), -2 * A * ((A - 1) + (A + 1) * cw), A * ((A + 1) + (A - 1) * cw - sa)]
            a = [(A + 1) - (A - 1) * cw + sa, 2 * ((A - 1) - (A + 1) * cw), (A + 1) - (A - 1) * cw - sa]
        default:
            b = [1 + al * A, -2 * cw, 1 - al * A]; a = [1 + al / A, -2 * cw, 1 - al / A]
        }
        let w = 2 * Double.pi * f / fs
        func mag2(_ c: [Double]) -> Double {
            let re = c[0] + c[1] * cos(w) + c[2] * cos(2 * w), im = -(c[1] * sin(w) + c[2] * sin(2 * w))
            return re * re + im * im
        }
        return 10 * log10(max(1e-30, mag2(b)) / max(1e-30, mag2(a)))
    }
    static func sum(_ fl: [Filter], _ freqs: [Double]) -> [Double] {
        freqs.map { f in fl.reduce(0) { $0 + db($1.type, $1.freq, $1.gain, $1.q, f) } }
    }
}

/// Misura di una cuffia (file "frequenza,dB") -> correzione verso il target Harman (cuffie over-ear 2018, da AutoEQ, licenza MIT).
enum Measure {
    static let grid: [Double] = (0..<240).map { 20 * pow(1000, Double($0) / 239) }
    /// legge il testo in qualunque codifica comune
    static func text(_ u: URL) -> String? {
        guard let d = try? Data(contentsOf: u) else { return nil }
        for e: String.Encoding in [.utf8, .utf16, .utf16LittleEndian, .utf16BigEndian, .isoLatin1] {
            if let s = String(data: d, encoding: e), !s.isEmpty, s.contains(where: { $0.isNumber }) { return s }
        }
        return nil
    }
    /// righe con due numeri (frequenza e dB), separati da virgola, punto e virgola, tab o spazi; le intestazioni si saltano
    static func pairs(_ t: String) -> [(Double, Double)] {
        var out: [(Double, Double)] = []
        for raw in t.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") || line.hasPrefix("*") { continue }
            let parts = line.split(whereSeparator: { $0 == "," || $0 == ";" || $0 == "\t" || $0 == " " }).map(String.init)
            guard parts.count >= 2, let f = Double(parts[0]), let g = Double(parts[1]), f > 0, g.isFinite else { continue }
            out.append((f, g))
        }
        return out.sorted { $0.0 < $1.0 }
    }
    /// "GraphicEQ: 20 -3.2; 21 -3.1; ..." (formato Wavelet / AutoEQ): e' gia' una correzione
    static func graphicEQ(_ t: String) -> [(Double, Double)]? {
        guard let r = t.range(of: "GraphicEQ:", options: .caseInsensitive) else { return nil }
        let body = t[r.upperBound...]
        var out: [(Double, Double)] = []
        for item in body.split(separator: ";") {
            let p = item.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" }).compactMap { Double($0) }
            if p.count >= 2, p[0] > 0 { out.append((p[0], p[1])) }
        }
        return out.count >= 5 ? out.sorted { $0.0 < $1.0 } : nil
    }
    static func onGrid(_ p: [(Double, Double)]) -> [Double] {
        grid.map { f in
            if f <= p[0].0 { return p[0].1 }
            if f >= p[p.count - 1].0 { return p[p.count - 1].1 }
            var lo = 0, hi = p.count - 1
            while hi - lo > 1 { let m = (lo + hi) / 2; if p[m].0 <= f { lo = m } else { hi = m } }
            let t = log(f / p[lo].0) / log(p[hi].0 / p[lo].0)
            return p[lo].1 + (p[hi].1 - p[lo].1) * t
        }
    }
    static func smooth(_ y: [Double], oct: Double) -> [Double] {
        let lf = grid.map { log2($0) }
        return lf.indices.map { i in
            var s = 0.0, n = 0.0
            for j in lf.indices where abs(lf[j] - lf[i]) <= oct / 2 { s += y[j]; n += 1 }
            return s / max(1, n)
        }
    }
    static var target: [Double]? = {
        guard let t = try? String(contentsOf: Presets.resources.appendingPathComponent("harman_over_ear_2018.csv"), encoding: .utf8) else { return nil }
        let p = pairs(t); return p.count > 10 ? onGrid(p) : nil
    }()
    /// misure (anche due file: sinistro e destro) -> curva che servirebbe alla cuffia, con limiti prudenti
    static func need(fromMeasures ms: [[(Double, Double)]]) -> [Double]? {
        guard let tg = target, !ms.isEmpty else { return nil }
        let curves = ms.map { onGrid($0) }
        var m = grid.indices.map { i in curves.reduce(0) { $0 + $1[i] } / Double(curves.count) }
        let band = grid.indices.filter { grid[$0] >= 250 && grid[$0] <= 2500 }
        let mm = band.reduce(0) { $0 + m[$1] } / Double(band.count), tm = band.reduce(0) { $0 + tg[$1] } / Double(band.count)
        m = smooth(m.map { $0 - mm }, oct: 1.0 / 12)
        var nd = grid.indices.map { (tg[$0] - tm) - m[$0] }
        let ns = smooth(nd, oct: 1.0 / 3)
        for i in nd.indices {   // alti: piu' lisci (le misure li ballano), niente aggiunte esagerate
            let k = max(0, min(1, log2(grid[i] / 2500)))
            nd[i] = nd[i] * (1 - k) + ns[i] * k
            nd[i] = max(-12, min(grid[i] > 7000 ? 4 : 6, nd[i]))
            if grid[i] > 14000 { nd[i] = min(0, nd[i]) }
        }
        return nd
    }
    /// curva voluta -> filtri (scaffale bassi, scaffale alti, fino a 8 campane), passo dopo passo, poi rifinitura dei dB
    static func fit(_ want: [Double], maxPeaks: Int = 8) -> Profile {
        var fl: [Filter] = []
        func resid() -> [Double] { let s = RBJ.sum(fl, grid); return grid.indices.map { want[$0] - s[$0] } }
        // scaffali: valore medio sotto 100 Hz e sopra 10 kHz
        func avg(_ r: [Double], _ ok: (Double) -> Bool) -> Double { let ix = grid.indices.filter { ok(grid[$0]) }; return ix.isEmpty ? 0 : ix.reduce(0) { $0 + r[$1] } / Double(ix.count) }
        let lowG = avg(want) { $0 < 90 }
        if abs(lowG) > 0.5 { fl.append(Filter(type: "lowshelf", freq: 105, gain: max(-10, min(6, lowG)), q: 0.7)) }
        let hiG = avg(resid()) { $0 > 10000 && $0 < 16000 }
        if abs(hiG) > 0.5 { fl.append(Filter(type: "highshelf", freq: 10000, gain: max(-8, min(4, hiG)), q: 0.7)) }
        for _ in 0..<maxPeaks {
            let r = smooth(resid(), oct: 1.0 / 6)
            guard let i = r.indices.filter({ grid[$0] > 25 && grid[$0] < 16000 }).max(by: { abs(r[$0]) < abs(r[$1]) }), abs(r[i]) >= 0.6 else { break }
            // larghezza: dove il residuo scende a meta' ai due lati
            var a = i, b = i
            while a > 0 && r[a] * r[i] > 0 && abs(r[a]) > abs(r[i]) / 2 { a -= 1 }
            while b < r.count - 1 && r[b] * r[i] > 0 && abs(r[b]) > abs(r[i]) / 2 { b += 1 }
            let bw = max(0.15, log2(grid[b] / grid[a]))
            let p = pow(2, bw), q = max(0.4, min(4, sqrt(p) / (p - 1)))
            fl.append(Filter(type: "peaking", freq: grid[i], gain: max(-8, min(6, r[i])), q: q))
        }
        // rifinitura: ogni filtro riprende il residuo medio nella sua zona
        for _ in 0..<4 {
            for k in fl.indices {
                var f = fl[k]; f.gain = 0
                var others = fl; others[k] = f
                let s = RBJ.sum(others, grid)
                let bw = f.type == "peaking" ? 2 * asinh(1 / (2 * f.q)) / log(2) : 1.0
                let ix = grid.indices.filter { f.type == "lowshelf" ? grid[$0] < f.freq : f.type == "highshelf" ? (grid[$0] > f.freq && grid[$0] < 16000) : abs(log2(grid[$0] / f.freq)) <= bw / 4 }
                guard !ix.isEmpty else { continue }
                let g = ix.reduce(0) { $0 + want[$1] - s[$1] } / Double(ix.count)
                fl[k].gain = max(-10, min(6, g))
            }
        }
        fl = fl.filter { abs($0.gain) >= 0.2 }.map { (g: Filter) -> Filter in var f = g; f.gain = (f.gain * 10).rounded() / 10; f.freq = f.freq.rounded(); f.q = (f.q * 100).rounded() / 100; return f }
        let peak = RBJ.sum(fl, grid).max() ?? 0
        return Profile(name: "", preamp: -max(0, (peak * 10).rounded() / 10), filters: fl)
    }
}

/// Il grafico dei punti: trascina un punto (frequenza e dB); con un punto scelto compaiono due lineette per la larghezza.
final class PointsView: FlippedView {
    var points: [EQPoint] = EQPoint.defaults { didSet { needsDisplay = true } }
    var reference: [Double]? { didSet { needsDisplay = true } }   // curva da seguire (dalla misura della cuffia), sulla griglia Measure.grid
    var onChange: (([EQPoint], Bool) -> Void)?
    var onBegin: (() -> Void)?
    private(set) var selected = -1
    private enum Drag { case none, point(Int), width(Int, Bool) }
    private var drag = Drag.none
    private let range = 12.0
    private var plot: NSRect { NSRect(x: 34, y: 12, width: bounds.width - 46, height: bounds.height - 40) }
    private func x(_ f: Double) -> CGFloat { plot.minX + CGFloat(log10(f / 20) / 3) * plot.width }
    private func f(_ x: CGFloat) -> Double { 20 * pow(1000, Double((x - plot.minX) / plot.width) * 1) }
    private func y(_ g: Double) -> CGFloat { plot.midY - CGFloat(g / range) * plot.height / 2 }
    private func g(_ y: CGFloat) -> Double { Double((plot.midY - y) / (plot.height / 2)) * range }
    private let freqs: [Double] = (0..<200).map { 20 * pow(1000, Double($0) / 199) }
    func curve() -> [Double] { RBJ.sum(points.map { $0.filter }, freqs) }
    private func bw(_ p: EQPoint) -> Double { p.type == "peaking" ? 2 * asinh(1 / (2 * p.q)) / log(2) : 1 / p.q }
    private func edges(_ p: EQPoint) -> (Double, Double) { let b = bw(p); return (p.freq / pow(2, b / 2), p.freq * pow(2, b / 2)) }
    private func pointY(_ i: Int) -> CGFloat {
        let p = points[i]
        let v = p.type == "peaking" ? curve()[freqs.indices.min(by: { abs(freqs[$0] - p.freq) < abs(freqs[$1] - p.freq) })!] : p.gain / 2
        return y(max(-range, min(range, v)))
    }

    override func draw(_ dirtyRect: NSRect) {
        Theme.panel.setFill(); NSBezierPath(roundedRect: bounds, xRadius: 12, yRadius: 12).fill()
        let pr = plot
        for gv in [-12.0, -6, 0, 6, 12] {
            (gv == 0 ? Theme.c(90, 92, 98) : Theme.line).setStroke()
            let p = NSBezierPath(); p.move(to: NSPoint(x: pr.minX, y: y(gv))); p.line(to: NSPoint(x: pr.maxX, y: y(gv))); p.stroke()
            Theme.draw(gv == 0 ? "0" : String(format: "%+.0f", gv), at: NSPoint(x: 14, y: y(gv) - 7), size: 9)
        }
        for (fq, l) in [(50.0, "50"), (100, "100"), (200, "200"), (500, "500"), (1000, "1k"), (2000, "2k"), (5000, "5k"), (10000, "10k")] {
            Theme.line.setStroke(); let p = NSBezierPath(); p.move(to: NSPoint(x: x(fq), y: pr.minY)); p.line(to: NSPoint(x: x(fq), y: pr.maxY)); p.stroke()
            Theme.draw(l, at: NSPoint(x: x(fq), y: bounds.height - 14), size: 9)
        }
        if let r = reference, r.count == Measure.grid.count {   // curva da seguire, tratteggiata
            let p = NSBezierPath()
            for (i, fq) in Measure.grid.enumerated() { let pt = NSPoint(x: x(fq), y: y(max(-range, min(range, r[i])))); i == 0 ? p.move(to: pt) : p.line(to: pt) }
            p.setLineDash([4, 3], count: 2, phase: 0); p.lineWidth = 1.2; Theme.dim.setStroke(); p.stroke()
        }
        let c = curve()
        let path = NSBezierPath(), fill = NSBezierPath()
        fill.move(to: NSPoint(x: x(freqs[0]), y: y(0)))
        for (i, fq) in freqs.enumerated() {
            let pt = NSPoint(x: x(fq), y: y(max(-range, min(range, c[i]))))
            i == 0 ? path.move(to: pt) : path.line(to: pt); fill.line(to: pt)
        }
        fill.line(to: NSPoint(x: x(freqs[freqs.count - 1]), y: y(0))); fill.close()
        Theme.accent.withAlphaComponent(0.12).setFill(); fill.fill()
        path.lineWidth = 2.5; Theme.accent.setStroke(); path.stroke()
        for (i, p) in points.enumerated() {
            let sel = i == selected, r: CGFloat = sel ? 10 : 8
            let cy = pointY(i), cx = x(p.freq)
            if sel {   // lineette della larghezza
                let (lo, hi) = edges(p)
                for e in [lo, hi] where e > 20 && e < 20000 {
                    let l = NSBezierPath(); l.move(to: NSPoint(x: x(e), y: cy - 16)); l.line(to: NSPoint(x: x(e), y: cy + 16)); l.lineWidth = 2.5
                    Theme.accent.withAlphaComponent(0.8).setStroke(); l.stroke()
                }
                Theme.draw("larghezza", at: NSPoint(x: cx, y: cy + 18), size: 9, color: Theme.accent)
            }
            let o = NSBezierPath(ovalIn: NSRect(x: cx - r, y: cy - r, width: 2 * r, height: 2 * r))
            (sel ? Theme.accent : Theme.panel).setFill(); o.fill()
            o.lineWidth = 2.2; Theme.accent.setStroke(); o.stroke()
            let gtxt = (abs(p.gain) < 0.05 ? "0" : String(format: "%+.1f", p.gain)).replacingOccurrences(of: ".", with: ",").replacingOccurrences(of: "-", with: "−") + " dB"
            Theme.draw(gtxt, at: NSPoint(x: cx, y: cy - r - 16), size: 10, color: Theme.text)
            if !p.name.isEmpty { Theme.draw(p.name, at: NSPoint(x: cx, y: pr.maxY - 16), size: 11, color: sel ? Theme.text : Theme.dim) }
        }
        if selected >= 0 && selected < points.count {
            let p = points[selected]
            let t = "\(p.name.isEmpty ? "punto" : p.name): \(DSPPanel.hz(p.freq)) · " + (abs(p.gain) < 0.05 ? "0 dB" : String(format: "%+.1f dB", p.gain)) + String(format: " · Q %.1f", p.q)
            Theme.draw(t.replacingOccurrences(of: ".", with: ",").replacingOccurrences(of: "-", with: "−"), at: NSPoint(x: pr.maxX - 4, y: pr.minY + 2), size: 10, color: Theme.dim, align: .right)
        } else {
            Theme.draw("trascina un punto: su/giù = più o meno, di lato = frequenza · tocca un punto per la larghezza", at: NSPoint(x: pr.maxX - 4, y: pr.minY + 2), size: 10, color: Theme.dim, align: .right)
        }
    }

    override func mouseDown(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        if selected >= 0 && selected < points.count {   // prima le lineette del punto scelto
            let (lo, hi) = edges(points[selected]), cy = pointY(selected)
            for (k, ed) in [lo, hi].enumerated() where abs(p.x - x(ed)) < 7 && abs(p.y - cy) < 20 {
                drag = .width(selected, k == 1); onBegin?(); return
            }
        }
        var best = -1, bd: CGFloat = 16
        for i in points.indices { let d = hypot(p.x - x(points[i].freq), p.y - pointY(i)); if d < bd { bd = d; best = i } }
        if e.clickCount == 2 && best >= 0 && points[best].name.isEmpty {   // doppio clic su un punto aggiunto: lo togli
            onBegin?(); points.remove(at: best); selected = -1; onChange?(points, true); return
        }
        selected = best
        if best >= 0 { drag = .point(best); onBegin?() } else { drag = .none }
        needsDisplay = true
    }
    override func mouseDragged(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        switch drag {
        case .point(let i):
            var fq = max(20, min(20000, f(p.x)))
            if !e.modifierFlags.contains(.option) { fq = Self.snapFreq(fq) }
            points[i].freq = fq
            var gv = max(-range, min(range, g(p.y) * (points[i].type == "peaking" ? 1 : 2)))
            gv = (gv * 2).rounded() / 2
            points[i].gain = max(-12, min(12, gv))
            onChange?(points, false)
        case .width(let i, let right):
            let pt = points[i], fq = max(20, min(20000, f(p.x)))
            let half = abs(log2(fq / pt.freq)), b = max(0.1, min(4, 2 * half))
            _ = right
            if pt.type == "peaking" { let pw = pow(2, b); points[i].q = max(0.3, min(8, sqrt(pw) / (pw - 1))) }
            else { points[i].q = max(0.3, min(2, 1 / b)) }
            onChange?(points, false)
        case .none: break
        }
    }
    override func mouseUp(with e: NSEvent) {
        if case .none = drag { return }
        drag = .none; onChange?(points, true)
    }
    /// aggancio a 1/12 d'ottava (con ⌥ libero)
    static func snapFreq(_ f: Double) -> Double {
        let n = (log2(f / 1000) * 12).rounded()
        let v = 1000 * pow(2, n / 12)
        return v >= 1000 ? (v / 10).rounded() * 10 : v >= 100 ? v.rounded() : (v * 10).rounded() / 10
    }
    func select(_ i: Int) { selected = i; needsDisplay = true }
}
