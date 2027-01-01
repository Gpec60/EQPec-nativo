import AppKit

enum Theme {
    static func c(_ r: Int, _ g: Int, _ b: Int, _ a: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: a)
    }
    /// 0.23.0 una pelle sola, quella del frontale: vetro nero, scritte avorio, blu LED
    static let dark = true
    static let bg = c(8, 9, 11)
    static let panel = c(6, 7, 10)
    static let line = c(40, 42, 47)
    static let text = c(226, 216, 192)
    static let dim = c(153, 148, 135)
    static let accent = c(107, 173, 235)
    static let accent2 = c(74, 122, 180)
    static let alu = c(219, 204, 168)
    static let paper = c(16, 17, 19)
    static let ink = c(219, 204, 168)
    static let inkDim = c(153, 148, 135)
    static let pillLine = c(62, 64, 70)
    static let pillOff = c(40, 42, 47)
    static let knobA = c(76, 77, 80)
    static let knobB = c(40, 41, 44)
    static let knobText = c(219, 204, 168)
    static let limiterOn = c(26, 44, 70)
    static let green = c(80, 160, 90)
    static let amber = c(214, 150, 60)
    static let red = c(205, 80, 64)

    static func font(_ size: CGFloat, _ w: NSFont.Weight = .light) -> NSFont { NSFont.systemFont(ofSize: size, weight: w) }

    static func draw(_ s: String, at p: NSPoint, size: CGFloat, color: NSColor = dim, weight: NSFont.Weight = .regular, align: NSTextAlignment = .center) {
        let attrs: [NSAttributedString.Key: Any] = [.font: font(size, weight), .foregroundColor: color]
        let str = NSAttributedString(string: s, attributes: attrs)
        let sz = str.size()
        var x = p.x
        if align == .center { x -= sz.width / 2 } else if align == .right { x -= sz.width }
        str.draw(at: NSPoint(x: x, y: p.y - sz.height / 2))
    }
}

class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// Piccolo grafico sotto un controllo DSP: curva in frequenza (20 Hz-20 kHz), curva di dinamica o immagine stereo.
final class MiniGraph: FlippedView {
    enum Kind { case none, freq([Double]), dyn(Double), space(Double, Double = 0) }
    var kind: Kind = .none { didSet { needsDisplay = true } }
    var dimmed = false { didSet { if dimmed != oldValue { needsDisplay = true } } }   // 0.16.3 Bypass o spento: curva grigia
    override func draw(_ dirtyRect: NSRect) {
        let b = bounds, mid = b.midY
        let p = NSBezierPath(); p.lineWidth = 1.2
        switch kind {
        case .none: return
        case .freq(let v):
            guard v.count > 1 else { return }
            Theme.line.setFill(); NSRect(x: 0, y: mid, width: b.width, height: 0.5).fill()
            let top = max(6, v.map { abs($0) }.max() ?? 6)
            for (i, d) in v.enumerated() {
                let pt = NSPoint(x: b.width * CGFloat(i) / CGFloat(v.count - 1), y: mid - CGFloat(d / top) * (b.height / 2 - 1))
                if i == 0 { p.move(to: pt) } else { p.line(to: pt) }
            }
        case .dyn(let k):   // uscita rispetto all'ingresso: diagonale, sopra la soglia piega (k>0) o sale (k<0)
            Theme.line.setFill(); NSRect(x: 0, y: b.height - 0.5, width: b.width, height: 0.5).fill()
            let knee = b.width * 0.55
            p.move(to: NSPoint(x: 0, y: b.height))
            p.line(to: NSPoint(x: knee, y: b.height - knee * b.height / b.width))
            let endY = b.height - (knee + (b.width - knee) * CGFloat(1 - k)) * b.height / b.width
            p.line(to: NSPoint(x: b.width, y: max(0, endY)))
        case .space(let w, let bal):   // due punti: sinistra e destra, distanza = ampiezza
            let c = b.midX + CGFloat(bal) * b.width * 0.25, half = min(b.width / 2 - 3, CGFloat(w) * b.width * 0.22 + 2)
            for x in [c - half, c + half] { p.appendOval(in: NSRect(x: x - 2.5, y: mid - 2.5, width: 5, height: 5)) }
            Theme.accent.withAlphaComponent(0.25).setFill(); NSBezierPath(rect: NSRect(x: c - half, y: mid - 0.5, width: 2 * half, height: 1)).fill()
            Theme.accent.setFill(); p.fill(); return
        }
        (dimmed ? Theme.dim : Theme.accent).setStroke(); p.stroke()
    }
}

/// Sfondo arrotondato (la "pillola" del collegamento, i pannelli).
class PanelView: FlippedView {
    var radius: CGFloat = 12
    var fill: NSColor? = Theme.panel
    var stroke: NSColor?
    override func draw(_ dirtyRect: NSRect) {
        let p = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
        if let f = fill { f.setFill(); p.fill() }
        if let s = stroke { s.setStroke(); p.lineWidth = 1; p.stroke() }
    }
}

/// Indicatore del limitatore: la barra e' la riduzione di livello in questo momento (0..12 dB), scende piano.
final class GainReductionView: PanelView {
    var reduction = 0.0 { didSet { if abs(reduction - oldValue) > 0.01 { needsDisplay = true } } }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard reduction > 0.05 else { return }
        let w = bounds.width * CGFloat(min(1, reduction / 12))
        Theme.accent2.withAlphaComponent(0.55).setFill()
        NSBezierPath(roundedRect: NSRect(x: 0.5, y: 0.5, width: max(radius, w), height: bounds.height - 1), xRadius: radius, yRadius: radius).fill()
    }
}

/// Grafico della curva di EQ (20 Hz - 20 kHz, +-12 dB).
final class GraphView: FlippedView {
    var freqs: [Double] { Axis.points(220) }
    var response: [Double] = [] {
        didSet {
            let m = max(0, response.max() ?? 0)   // la scala si allarga da sola (±12 -> ±24) se la curva e' piu' alta
            if m > 11 && range < 24 { range = 24 } else if m < 9 && range > 12 { range = 12 }
            // 0.13.3 sotto: fino a -48 dB, cosi' un taglio forte (passa-alto) si vede tutto invece di fermarsi sul bordo
            let lo = max(0, -(response.min() ?? 0))
            let want = lo > 23 ? 48.0 : lo > 11 ? 24.0 : 12.0
            low = max(range, want)
            needsDisplay = true
        }
    }
    var range = 12.0 { didSet { needsDisplay = true } }
    /// parte sotto lo zero (puo' essere piu' profonda della parte sopra)
    var low = 12.0 { didSet { needsDisplay = true } }
    /// chi taglia di piu' nel punto piu' basso (es. "Filtri: Passa-alto 80 Hz, dal preset «AirPods»")
    var cutBy = "" { didSet { needsDisplay = true } }
    var caption = "somma di tutto"
    /// 0.16.11 la parte di DAC, Palette e Analogico (gia' compresa nella curva): tratteggio ambra
    var colorResp: [Double] = [] { didSet { needsDisplay = true } }
    /// 0.18.0 Bande + profilo cuffia da soli: tratteggio grigio (blu = grigio + arancione + DSP, Filtri, Impianto)
    var eqResp: [Double] = [] { didSet { needsDisplay = true } }
    /// 0.18.0 ritocco sul grafico (solo la curva principale, modo Cursori): trascina la curva, rotella = Q, trascina altrove = scegli un gruppo
    var interactive = false
    var bandFreqs: [Double] = []
    var onBandDrag: ((Int, Double, Int) -> Void)?   // banda, dB rispetto all'inizio, fase: 0 inizio, 1 movimento, 2 fine
    var onBandQ: ((Int, Int) -> Void)?              // banda, +1 piu' stretta / -1 piu' larga
    var onSelectRange: ((Double, Double) -> Void)?  // da Hz a Hz (0, 0 = togli la scelta)
    var selection: (Double, Double)? { didSet { needsDisplay = true } }
    private var lastQ = Date.distantPast
    private var dragBand = -1, dragStartY: CGFloat = 0, selStart: Double = 0, selNow: Double = 0, selecting = false
    var dimmed = false { didSet { needsDisplay = true } }
    var softSpectrum = false
    /// spettro: livelli in dB (circa -90..0) su 64 bande logaritmiche 20 Hz - 20 kHz
    var spectrum: [Double] = [] { didSet { needsDisplay = true } }
    var specLabel = (UserDefaults.standard.object(forKey: "specFraction") as? Int ?? 12) == 3 ? "1/3 ott" : "1/12 ott"
    static let peakDb = -18.0
    static let orange = Theme.c(232, 132, 42)

    private func x(_ f: Double) -> CGFloat { 20 + CGFloat(Axis.t(f)) * (bounds.width - 40) }
    private func fAt(_ px: CGFloat) -> Double { Axis.f(Double(max(0, min(1, (px - 20) / max(1, bounds.width - 40))))) }
    private func nearestBand(_ f: Double) -> Int {
        guard !bandFreqs.isEmpty else { return -1 }
        var best = 0
        for (i, b) in bandFreqs.enumerated() where abs(log(b / f)) < abs(log(bandFreqs[best] / f)) { best = i }
        return best
    }
    private func respAt(_ px: CGFloat) -> Double? {
        guard response.count == freqs.count, response.count > 1 else { return nil }
        let t = Double(max(0, min(1, (px - 20) / max(1, bounds.width - 40))))
        return response[max(0, min(response.count - 1, Int((t * Double(response.count - 1)).rounded())))]
    }
    override func mouseDown(with e: NSEvent) {
        guard interactive else { super.mouseDown(with: e); return }
        let p = convert(e.locationInWindow, from: nil)
        if let r = respAt(p.x), abs(y(max(-low - 1, min(range + 1, r))) - p.y) < 14 {
            dragBand = nearestBand(fAt(p.x)); dragStartY = p.y
            if dragBand >= 0 { onBandDrag?(dragBand, 0, 0) }
        } else {
            dragBand = -1; selecting = true; selStart = fAt(p.x); selNow = selStart
        }
    }
    override func mouseDragged(with e: NSEvent) {
        guard interactive else { return }
        let p = convert(e.locationInWindow, from: nil)
        if dragBand >= 0 {
            let dbPerPx = (range + low) / Double(max(1, bounds.height - 15 - plotTop))
            let d = (Double(dragStartY - p.y) * dbPerPx * 2).rounded() / 2
            onBandDrag?(dragBand, d, 1)
        } else if selecting {
            selNow = fAt(p.x); selection = (min(selStart, selNow), max(selStart, selNow))
        }
    }
    override func mouseUp(with e: NSEvent) {
        guard interactive else { return }
        if dragBand >= 0 { onBandDrag?(dragBand, 0, 2); dragBand = -1; return }
        if selecting {
            selecting = false
            if abs(x(selNow) - x(selStart)) > 6 { onSelectRange?(min(selStart, selNow), max(selStart, selNow)) }
            else { selection = nil; onSelectRange?(0, 0) }
        }
    }
    override func scrollWheel(with e: NSEvent) {
        guard interactive, abs(e.scrollingDeltaY) > 0.5 else { super.scrollWheel(with: e); return }
        // il trackpad manda tanti scatti e l'inerzia: un passo di Q ogni 0,15 s, niente inerzia
        guard e.momentumPhase == [], Date().timeIntervalSince(lastQ) > 0.15 else { return }
        lastQ = Date()
        let i = nearestBand(fAt(convert(e.locationInWindow, from: nil).x))
        if i >= 0 { onBandQ?(i, e.scrollingDeltaY > 0 ? 1 : -1) }
    }
    /// 0.20.0 le scritte stanno in una fascia tutta loro, sopra il disegno: curve e barre non ci passano piu' sopra
    private var hasLegend: Bool {
        func on(_ r: [Double]) -> Bool { r.count == freqs.count && r.contains { abs($0) >= 0.1 } }
        return on(eqResp) || on(colorResp)
    }
    private var plotTop: CGFloat { hasLegend ? 54 : bounds.height > 200 ? 38 : 32 }
    private func y(_ g: Double) -> CGFloat {
        return plotTop + CGFloat(range - g) * (bounds.height - 15 - plotTop) / CGFloat(range + low)
    }

    override func draw(_ dirtyRect: NSRect) {
        Front.window(bounds)
        for g in [-low, -low / 2, 0, range / 2, range] {
            (g == 0 ? Theme.c(70, 72, 78) : Theme.line).setStroke()
            let p = NSBezierPath(); p.move(to: NSPoint(x: 14, y: y(g))); p.line(to: NSPoint(x: bounds.width - 14, y: y(g))); p.lineWidth = 1; p.stroke()
            Theme.draw(g == 0 ? "0" : String(format: "%+.0f", g), at: NSPoint(x: 8, y: y(g) - 7), size: 9, align: .left)
        }
        for (f, l) in Axis.labels {
            Theme.line.setStroke()
            let p = NSBezierPath(); p.move(to: NSPoint(x: x(f), y: plotTop)); p.line(to: NSPoint(x: x(f), y: bounds.height - 15)); p.stroke()
            Theme.draw(l, at: NSPoint(x: x(f), y: bounds.height - 7), size: 9)
        }
        if spectrum.count > 1 && softSpectrum {   // scheda Filtri: area morbida bassa e trasparente, la curva dei filtri resta in primo piano
            let n = spectrum.count, base = bounds.height - 22, maxH = (bounds.height - 22 - plotTop) * 0.5
            let pts = (0..<n).map { i -> NSPoint in
                let f = Axis.f((Double(i) + 0.5) / Double(n))
                return NSPoint(x: x(f), y: base - CGFloat(max(0, min(1, (spectrum[i] + 84) / 78))) * maxH)
            }
            let p = NSBezierPath(); p.move(to: NSPoint(x: pts[0].x, y: base)); p.line(to: pts[0])
            for i in 0..<(n - 1) {
                let p0 = pts[max(0, i - 1)], p1 = pts[i], p2 = pts[i + 1], p3 = pts[min(n - 1, i + 2)]
                let lo = min(p1.y, p2.y), hi = max(p1.y, p2.y)
                let c1 = NSPoint(x: p1.x + (p2.x - p0.x) / 6, y: max(lo, min(hi, p1.y + (p2.y - p0.y) / 6)))
                let c2 = NSPoint(x: p2.x - (p3.x - p1.x) / 6, y: max(lo, min(hi, p2.y - (p3.y - p1.y) / 6)))
                p.curve(to: p2, controlPoint1: c1, controlPoint2: c2)
            }
            p.line(to: NSPoint(x: pts[n - 1].x, y: base)); p.close()
            (Theme.dark ? Theme.c(120, 128, 140) : Theme.c(120, 115, 105)).withAlphaComponent(0.18).setFill(); p.fill()
            Theme.draw("spettro in tempo reale · \(specLabel)", at: NSPoint(x: bounds.width - 16, y: 16), size: 9, align: .right)
        } else if spectrum.count > 1 {
            let n = spectrum.count
            let bw = max(1.5, (bounds.width - 40) / CGFloat(n) - (n > 60 ? 1 : 2))
            (Theme.dark ? Theme.c(44, 48, 56) : Theme.c(62, 60, 55)).setFill()
            for (i, db) in spectrum.enumerated() {
                let f = Axis.f((Double(i) + 0.5) / Double(n))
                let h = CGFloat(max(0, min(1, (db + 84) / 78))) * (bounds.height - 22 - plotTop)
                if h < 1 { continue }
                NSBezierPath(roundedRect: NSRect(x: x(f) - bw / 2, y: bounds.height - 22 - h, width: bw, height: h), xRadius: 1.5, yRadius: 1.5).fill()
            }
            func hgt(_ db: Double) -> CGFloat { CGFloat(max(0, min(1, (db + 84) / 78))) * (bounds.height - 22 - plotTop) }
            let hp = hgt(Self.peakDb)
            for (i, db) in spectrum.enumerated() where db > Self.peakDb {   // picchi: la parte alta diventa arancione
                let f = Axis.f((Double(i) + 0.5) / Double(n)), h = hgt(db)
                Self.orange.setFill()
                NSBezierPath(rect: NSRect(x: x(f) - bw / 2, y: bounds.height - 22 - h, width: bw, height: h - hp)).fill()
            }
            Theme.draw("spettro in tempo reale · \(specLabel)", at: NSPoint(x: bounds.width - 16, y: 16), size: 9, align: .right)
        }
        guard response.count == freqs.count else { return }
        if let s = selection, s.1 > s.0 {   // 0.18.0 gruppo scelto: fascia ambra
            Theme.amber.withAlphaComponent(0.12).setFill()
            NSRect(x: x(s.0), y: plotTop, width: max(2, x(s.1) - x(s.0)), height: bounds.height - 15 - plotTop).fill()
        }
        var legend: [String] = []
        if eqResp.count == freqs.count && eqResp.contains(where: { abs($0) >= 0.1 }) {   // 0.18.0 Bande + cuffia
            let gp = NSBezierPath()
            for (i, f) in freqs.enumerated() {
                let pt = NSPoint(x: x(f), y: y(max(-low - 1, min(range + 1, eqResp[i]))))
                i == 0 ? gp.move(to: pt) : gp.line(to: pt)
            }
            gp.lineWidth = 1.2; gp.setLineDash([2, 3], count: 2, phase: 0)
            (Theme.dark ? Theme.c(170, 174, 182) : Theme.c(110, 106, 98)).setStroke(); gp.stroke()
            legend.append("grigio: Bande + cuffia")
        }
        if colorResp.count == freqs.count && colorResp.contains(where: { abs($0) >= 0.1 }) {
            let cp = NSBezierPath()
            for (i, f) in freqs.enumerated() {
                let pt = NSPoint(x: x(f), y: y(max(-low - 1, min(range + 1, colorResp[i]))))
                i == 0 ? cp.move(to: pt) : cp.line(to: pt)
            }
            cp.lineWidth = 1.2; cp.setLineDash([5, 3], count: 2, phase: 0)
            (dimmed ? Theme.dim : Theme.amber).setStroke(); cp.stroke()
            legend.append("arancione: DAC, Palette, Analogico")
        }
        if !legend.isEmpty {
            Theme.draw("blu: tutto insieme · " + legend.joined(separator: " · ") + (legend.count == 2 ? " (blu = grigio + arancione + DSP e Filtri)" : ""), at: NSPoint(x: 24, y: 30), size: 9, align: .left)
        }
        let path = NSBezierPath()
        for (i, f) in freqs.enumerated() {
            let pt = NSPoint(x: x(f), y: y(max(-low - 1, min(range + 1, response[i]))))
            i == 0 ? path.move(to: pt) : path.line(to: pt)
        }
        path.lineWidth = 2
        path.lineJoinStyle = .round
        NSGraphicsContext.saveGraphicsState()
        let sh = NSShadow()
        sh.shadowColor = (Theme.dark ? Theme.accent : Theme.alu).withAlphaComponent(dimmed ? 0.0 : (Theme.dark ? 0.7 : 0.25))
        sh.shadowBlurRadius = 6
        sh.set()
        (dimmed ? Theme.dim : (Theme.dark ? Theme.accent : Theme.alu)).setStroke()
        path.stroke()
        NSGraphicsContext.restoreGraphicsState()
        if let hi = response.enumerated().max(by: { $0.element < $1.element }), let lo = response.enumerated().min(by: { $0.element < $1.element }) {
            func fq(_ f: Double) -> String { f >= 1000 ? String(format: "%.1f kHz", f / 1000) : String(format: "%.0f Hz", f) }
            let top = String(format: "%+.1f", hi.element)
            let bottom = String(format: "%+.1f", lo.element)
            var t = caption + ":"
            if abs(hi.element) >= 0.1 || lo.element > -3 { t += " picco " + top + " dB a " + fq(freqs[hi.offset]) + " ·" }
            t += " minimo " + bottom + " dB"
            if lo.element < -3 { t += " a " + fq(freqs[lo.offset]) + (cutBy.isEmpty ? "" : " (" + cutBy + ")") }
            if (range > 12 || low > 12) && cutBy.isEmpty { t += " · scala " + (range == low ? "±" + String(Int(range)) : "+" + String(Int(range)) + "/−" + String(Int(low))) + " dB" }
            t = t.replacingOccurrences(of: "-", with: "−")
            Theme.draw(t, at: NSPoint(x: 24, y: 16), size: 9, align: .left)
        }
    }
}

/// Cursori verticali (+-12 dB): 31, 15 o 10 bande. Il motore lavora sempre a 31 bande:
/// con 15 o 10 cursori le bande intermedie seguono una linea morbida fra i cursori.
/// Doppio clic = 0. Rotella = 0,5 dB. Opzione = una sola banda, passi fini.
final class SlidersView: FlippedView {
    var gains = [Double](repeating: 0, count: 31) { didSet { needsDisplay = true } }
    /// 0.35.3 quanto corregge il profilo cuffia in ogni banda (solo da vedere: il cursore resta tuo)
    var phones: [Double] = [] { didSet { if phones != oldValue { needsDisplay = true } } }
    var onChange: ((Int, Double) -> Void)?
    var onEnd: (() -> Void)?
    var onLabelClick: ((Int, NSPoint) -> Void)?
    var onBegin: (() -> Void)?
    var drawMode = false
    /// 0.18.0 Singolo (predefinito): si muove solo il cursore che prendi. Morbido: i vicini lo seguono un po'. ⌥ fa il contrario
    var smooth = false
    /// 0.18.0 gruppo scelto (indici 0..30): ⌘-clic su un cursore lo aggiunge o lo toglie; trascinarne uno muove tutto il gruppo
    var selected: Set<Int> = [] { didSet { needsDisplay = true } }
    var onSelect: ((Set<Int>) -> Void)?
    private var lastDraw: (Int, Double)?
    var bandQ = [Double](repeating: 2.0, count: 31) { didSet { needsDisplay = true } }
    static let isoLabels = ["20", "25", "31.5", "40", "50", "63", "80", "100", "125", "160", "200", "250", "315", "400", "500",
         "630", "800", "1k", "1.25k", "1.6k", "2k", "2.5k", "3.15k", "4k", "5k", "6.3k", "8k", "10k", "12.5k", "16k", "20k"]
    /// etichette attuali (ISO o Bark)
    static var bandLabels = isoLabels
    static func freqLabel(_ i: Int) -> String { bandLabels[max(0, min(30, i))] }
    /// indici (0..30) delle bande mostrate
    var visible: [Int] = Array(0..<31) { didSet { needsDisplay = true } }
    static let layouts: [(String, [Int])] = [("31 bande", Array(0..<31)),
                                            ("15 bande", Array(stride(from: 1, through: 29, by: 2))),
                                            ("10 bande", Array(stride(from: 2, through: 29, by: 3)))]
    private var active: Int?
    private var hover: Int?
    private var labels: [String] { Self.bandLabels }
    private var n: Int { visible.count }
    private var top: CGFloat { 22 }
    private var bottom: CGFloat { bounds.height - 26 }
    private func cx(_ k: Int) -> CGFloat { n < 2 ? bounds.midX : 16 + CGFloat(k) * (bounds.width - 32) / CGFloat(n - 1) }
    private func y(_ g: Double) -> CGFloat { (top + bottom) / 2 - CGFloat(g) * (bottom - top) / 24 }
    private func slot(at p: NSPoint) -> Int { max(0, min(n - 1, Int(((p.x - 16) / ((bounds.width - 32) / CGFloat(max(1, n - 1)))).rounded()))) }

    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow], owner: self))
    }
    override func mouseMoved(with e: NSEvent) { hover = slot(at: convert(e.locationInWindow, from: nil)); needsDisplay = true }
    override func mouseExited(with e: NSEvent) { hover = nil; needsDisplay = true }

    override func draw(_ dirtyRect: NSRect) {
        let mid = y(0)
        for k in 0..<n {
            let x = cx(k), i = visible[k]
            Theme.line.setFill()
            NSRect(x: x - 1, y: top, width: 2, height: bottom - top).fill()
            let yy = y(gains[i])
            let sel = selected.contains(i)
            (sel ? Theme.amber : Theme.accent).setFill()
            NSRect(x: x - 1, y: min(mid, yy), width: 2, height: abs(yy - mid)).fill()
            (k == active ? Theme.text : sel ? Theme.amber : Theme.alu).setFill()
            let r: CGFloat = n < 31 ? 6 : 5
            let mark = NSColor.black.withAlphaComponent(0.85)
            let cap = NSRect(x: x - r - 2, y: yy - r + 0.5, width: 2 * r + 4, height: 2 * r - 1)
            let edge = k == active ? Theme.text : sel ? Theme.amber : Theme.alu
            mark.setFill(); NSBezierPath(roundedRect: cap.insetBy(dx: -1, dy: -1), xRadius: 2.5, yRadius: 2.5).fill()
            Front.fill(NSBezierPath(roundedRect: cap, xRadius: 2, yRadius: 2), NSGradient(starting: Front.rgb(0.42, 0.43, 0.45), ending: Front.rgb(0.13, 0.135, 0.145)), NSPoint(x: 0, y: cap.minY), NSPoint(x: 0, y: cap.maxY))
            edge.setFill(); NSRect(x: cap.minX + 1.5, y: yy - 0.75, width: cap.width - 3, height: 1.5).fill()
            if phones.count == 31 && abs(phones[i]) >= 0.3 {
                let py = y(max(-12, min(12, phones[i])))
                NSColor.black.withAlphaComponent(0.9).setFill(); NSBezierPath(ovalIn: NSRect(x: x - 4, y: py - 4, width: 8, height: 8)).fill()
                NSColor(calibratedWhite: 0.68, alpha: 1).setFill(); NSBezierPath(ovalIn: NSRect(x: x - 2.8, y: py - 2.8, width: 5.6, height: 5.6)).fill()
            }
            let qDiff = abs(bandQ[i] - 2.0) > 0.01 && bandQ.contains { abs($0 - bandQ[i]) > 0.01 }
            Theme.draw(labels[i], at: NSPoint(x: x, y: bounds.height - 10), size: n < 31 ? 10 : 8.5, color: qDiff ? Theme.accent : Theme.dim)
        }
        if let k = active ?? hover, k < n {
            var tip: String = String(format: "%+.1f", gains[visible[k]]) + String(format: "  Q %.1f", bandQ[visible[k]])
            var tx = cx(k)
            if phones.count == 31 && abs(phones[visible[k]]) >= 0.05 {
                tip += String(format: "  cuffia %+.1f", phones[visible[k]])
                tx = max(70, min(bounds.width - 70, tx))   // piu' lunga: non esce dai bordi
            }
            Theme.draw(tip, at: NSPoint(x: tx, y: 8), size: 10, color: Theme.accent)
        }
    }

    /// Dai valori dei cursori visibili a tutte le 31 bande (linea fra un cursore e l'altro, piatta ai bordi).
    static func expand(_ vals: [Double], _ vis: [Int]) -> [Double] {
        guard vis.count < 31, vis.count >= 2 else { return vals.count == 31 ? vals : [Double](repeating: 0, count: 31) }
        return (0..<31).map { i in
            if i <= vis[0] { return vals[0] }
            if i >= vis[vis.count - 1] { return vals[vis.count - 1] }
            let k = vis.lastIndex { $0 <= i }!
            let t = Double(i - vis[k]) / Double(vis[k + 1] - vis[k])
            return ((vals[k] + (vals[k + 1] - vals[k]) * t) * 10).rounded() / 10
        }
    }

    private func publish(_ vals: [Double]) {
        let full = Self.expand(vals, visible)
        for j in 0..<31 where full[j] != gains[j] { gains[j] = full[j]; onChange?(j, full[j]) }
    }

    /// Morbido (predefinito): il cursore trascina un po' anche i vicini, per una curva raccordata.
    private var base: [Double] = []
    /// Q scelto dall'utente: quanto un cursore trascina i vicini.
    /// Larghezza di banda (ottave) di un filtro con quel Q; a meta' larghezza il vicino si muove del 50%.
    var q: Double = 1.4
    private var spread: [Double] {
        let bw = 2 / log(2.0) * asinh(1 / (2 * q))
        let stepOct = n == 31 ? 1.0 / 3 : n == 15 ? 2.0 / 3 : 1.0
        var out: [Double] = [1]
        for d in 1..<12 {
            let x: Double = Double(d) * stepOct / (bw / 2)
            let w: Double = exp(-x * x * log(2.0))
            if w < 0.03 { break }
            out.append(w)
        }
        return out
    }
    private func set(_ k: Int, _ e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        let opt = e.modifierFlags.contains(.option)
        let single = smooth ? opt : !opt
        let step = opt ? 0.1 : 0.5
        let group = selected.contains(visible[k]) && selected.count > 1
        var g = Double(((bottom + top) / 2 - p.y) / (bottom - top) * 24)
        g = max(-12, min(12, (g / step).rounded() * step))
        if base.count != n { base = visible.map { gains[$0] } }
        let delta = g - base[k]
        var vals = visible.map { gains[$0] }
        for j in 0..<n {
            let d = abs(j - k)
            let w = group ? (selected.contains(visible[j]) ? 1 : 0) : single ? (d == 0 ? 1 : 0) : (d < spread.count ? spread[d] : 0)
            guard w > 0 else { continue }
            vals[j] = max(-12, min(12, ((base[j] + delta * w) * 10).rounded() / 10))
        }
        publish(vals)
    }
    override func mouseDown(with e: NSEvent) {
        let pt = convert(e.locationInWindow, from: nil)
        let k = slot(at: pt)
        if pt.y > bottom + 6 { onLabelClick?(visible[k], NSPoint(x: cx(k), y: bounds.height)); return }
        if e.modifierFlags.contains(.command) {   // 0.18.0 scegli il gruppo
            let i = visible[k]
            if selected.contains(i) { selected.remove(i) } else { selected.insert(i) }
            onSelect?(selected); return
        }
        onBegin?()
        if drawMode { active = k; lastDraw = nil; paint(pt); return }
        active = k
        base = visible.map { gains[$0] }
        if e.clickCount == 2 { var v = base; v[k] = 0; publish(v) } else { set(k, e) }
    }
    override func mouseDragged(with e: NSEvent) {
        if drawMode { paint(convert(e.locationInWindow, from: nil)); return }
        if let k = active { set(k, e) }
    }
    /// Disegna: ogni cursore sotto il mouse prende la sua altezza; fra due punti la linea e' dritta.
    private func paint(_ p: NSPoint) {
        let k = slot(at: p)
        var g = Double(((bottom + top) / 2 - p.y) / (bottom - top) * 24)
        g = max(-12, min(12, (g * 2).rounded() / 2))
        var vals = visible.map { gains[$0] }
        if let ld = lastDraw, ld.0 != k {
            let k0 = ld.0, g0 = ld.1
            let step = k > k0 ? 1 : -1
            var j = k0
            while j != k { let t = Double(j - k0) / Double(k - k0); vals[j] = ((g0 + (g - g0) * t) * 2).rounded() / 2; j += step }
        }
        vals[k] = g
        lastDraw = (k, g); active = k
        publish(vals)
    }
    override func mouseUp(with e: NSEvent) { active = nil; base = []; lastDraw = nil; needsDisplay = true; onEnd?() }
    override func scrollWheel(with e: NSEvent) {
        let k = slot(at: convert(e.locationInWindow, from: nil))
        guard abs(e.scrollingDeltaY) > 0.5 else { return }
        if e.phase == .began || e.phase == [] { onBegin?() }
        var v = visible.map { gains[$0] }
        let st = e.scrollingDeltaY > 0 ? 0.5 : -0.5
        if selected.contains(visible[k]) && selected.count > 1 {   // 0.18.0 tutto il gruppo
            for j in 0..<n where selected.contains(visible[j]) { v[j] = max(-12, min(12, v[j] + st)) }
        } else { v[k] = max(-12, min(12, v[k] + st)) }
        publish(v); onEnd?()
    }
}

/// Manopola Livello (dB). Trascina su/giu', rotella, doppio clic = 0.
final class DialView: FlippedView, NSTextFieldDelegate {
    var value: Double = 0 { didSet { needsDisplay = true } }
    /// 0.16.0 livello vero in uscita (si muove con tetto, anti-distorsione e limitatore): pallino ambra sull'anello
    var live: Double? = nil { didSet { if let a = live, let b = drawnLive, abs(a - b) < 0.02 { return }; needsDisplay = true } }
    private var drawnLive: Double? = nil   // 0.20.1 confronto col valore disegnato: prima gli ultimi passetti si perdevano e la cifra restava vecchia
    /// 0.25.3 parte fissa (profilo cuffia): non conta come volume tolto da solo
    var fixed = 0.0 { didSet { if abs(fixed - oldValue) > 0.01 { needsDisplay = true } } }
    let minV = -24.0, maxV = 12.0
    var onChange: ((Double) -> Void)?
    /// 0.18.0 frecce curve a LED blu: -1 il volume automatico sta abbassando, +1 sta alzando. Restano accese un attimo e si spengono piano
    func turned(_ dir: Int) {
        guard dir != 0 else { return }
        turnDir = dir; turnAt = Date()
        if turnTimer == nil {
            turnTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 20, repeats: true) { [weak self] t in
                guard let self = self else { t.invalidate(); return }
                self.needsDisplay = true
                if Date().timeIntervalSince(self.turnAt) > 13.5 { t.invalidate(); self.turnTimer = nil; self.turnDir = 0 }
            }
        }
        needsDisplay = true
    }
    private var turnDir = 0, turnAt = Date.distantPast, turnTimer: Timer?
    private var turnGlow: Double {
        let s = Date().timeIntervalSince(turnAt)
        // 0.18.1 accesa per tutto il tempo in cui il volume automatico lavora (un passo ogni 2-10 s), poi si spegne piano
        return s < 12 ? 1 : max(0, 1 - (s - 12) / 1.2)
    }
    private var startY: CGFloat = 0, startV = 0.0

    /// Manopola da impianto hi-fi: alluminio spazzolato, tacche ogni dB con i numeri ogni 6, indice luminoso.
    override func draw(_ dirtyRect: NSRect) {
        drawnLive = live
        let c = NSPoint(x: bounds.midX, y: bounds.midY)
        let r: CGFloat = min(bounds.width, bounds.height) / 2 - 27
        let frac = (value - minV) / (maxV - minV)
        func pt(_ ang: Double, _ rad: CGFloat) -> NSPoint { NSPoint(x: c.x + rad * CGFloat(cos(ang)), y: c.y + rad * CGFloat(sin(ang))) }
        // tacche: una per dB, piu' lunghe e numerate ogni 6 dB; quelle fino al valore sono illuminate
        let steps = Int(maxV - minV)
        for k in 0...steps {
            let major = k % 6 == 0
            let a = (135 + Double(k) * 270 / Double(steps)) * .pi / 180
            let p = NSBezierPath()
            p.move(to: pt(a, r + 6)); p.line(to: pt(a, r + (major ? 14 : 10)))
            p.lineWidth = major ? 2 : 1
            (major ? Theme.c(150, 150, 152) : Theme.c(98, 99, 102)).setStroke()
            p.stroke()
            if major { Theme.draw(String(format: "%.0f", minV + Double(k)).replacingOccurrences(of: "-", with: "−"), at: pt(a, r + 23), size: 8, color: Theme.dim) }
        }
        // 0.20.1 metallo tornito, disegnato una volta sola (e' sempre uguale); sopra, solo i due puntini LED
        let side: CGFloat = 2 * (r + 16)
        if knob == nil || knobR != r { knob = DialView.metal(r); knobR = r }
        knob?.draw(in: NSRect(x: c.x - side / 2, y: c.y - side / 2, width: side, height: side), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        let ledBlue = NSColor(calibratedRed: 0.42, green: 0.68, blue: 0.92, alpha: 1)
        let ledAmber = NSColor(calibratedRed: 0.86, green: 0.62, blue: 0.30, alpha: 1)
        func dot(_ ang: Double, _ rad: CGFloat, _ size: CGFloat, _ col: NSColor) {
            let p = pt(ang, rad)
            NSGraphicsContext.saveGraphicsState()
            let sh = NSShadow(); sh.shadowColor = col.withAlphaComponent(0.4); sh.shadowBlurRadius = 4; sh.shadowOffset = .zero; sh.set()
            let o = NSBezierPath(ovalIn: NSRect(x: p.x - size, y: p.y - size, width: 2 * size, height: 2 * size))
            col.setFill(); o.fill(); o.fill()
            NSGraphicsContext.restoreGraphicsState()
            let h = size * 0.42
            NSColor.white.withAlphaComponent(0.35).setFill()
            NSBezierPath(ovalIn: NSRect(x: p.x - size * 0.25 - h, y: p.y - size * 0.3 - h, width: 2 * h, height: 2 * h)).fill()
        }
        // blu: il livello scelto, sulla manopola. Ambra: quello che esce davvero, sul bordo
        dot((135 + frac * 270) * .pi / 180, r - 13, 3.4, ledBlue)
        if let raw = live, raw - fixed < value - 0.25 {   // 0.23.0 si vede solo quando EQPec frena
            let lv = raw - fixed
            let lf = (max(minV, min(maxV, lv)) - minV) / (maxV - minV)
            dot((135 + lf * 270) * .pi / 180, r + 4.5, 3.2, ledAmber)
        }
        // 0.18.0 frecce curve sul bordo della manopola: sinistra = abbassa, destra = alza (LED blu quando lavora)
        do {
            let R = r - 9, g = turnGlow
            func arrow(_ a0: Double, _ a1: Double, _ headAt: Double, _ dirSign: Double, _ lit: Double) {
                if lit <= 0.01 {   // 0.23.0 spente: appena incise nel metallo
                    let ha = headAt * .pi / 180
                    let e = NSBezierPath(); e.appendArc(withCenter: c, radius: R, startAngle: CGFloat(a0), endAngle: CGFloat(a1)); e.lineWidth = 2; e.lineCapStyle = .round
                    let h = NSBezierPath(); h.move(to: pt(ha + dirSign * 9 * .pi / 180, R)); h.line(to: pt(ha, R - 4)); h.line(to: pt(ha, R + 4)); h.close()
                    let dark = Front.rgb(0.22, 0.32, 0.52, 0.55); dark.setStroke(); e.stroke(); dark.setFill(); h.fill()
                    return
                }
                // 0.18.1 LED blu vero: piu' spessa, colore pieno, alone forte (anche sul metallo chiaro)
                let led = NSColor(calibratedRed: 0.42, green: 0.68, blue: 0.92, alpha: 1)
                let col = lit > 0.01 ? led.withAlphaComponent(CGFloat(0.35 + 0.65 * lit)) : (Theme.dark ? Theme.c(70, 74, 82) : Theme.c(170, 166, 158)).withAlphaComponent(0.4)
                NSGraphicsContext.saveGraphicsState()
                if lit > 0.01 { let sh = NSShadow(); sh.shadowColor = led.withAlphaComponent(CGFloat(lit) * 0.4); sh.shadowBlurRadius = 4; sh.shadowOffset = .zero; sh.set() }
                let arc = NSBezierPath()
                arc.appendArc(withCenter: c, radius: R, startAngle: CGFloat(a0), endAngle: CGFloat(a1))
                arc.lineWidth = 4; arc.lineCapStyle = .round
                if lit > 0.01 { Theme.c(10, 20, 40).withAlphaComponent(0.5).setStroke(); let under = arc.copy() as! NSBezierPath; under.lineWidth = 6; under.stroke() }   // bordo scuro: stacca dal metallo
                col.setStroke(); arc.stroke()
                let ha = headAt * .pi / 180, tip = pt(ha + dirSign * 13 * .pi / 180, R)
                let head = NSBezierPath(); head.move(to: tip); head.line(to: pt(ha, R - 6.5)); head.line(to: pt(ha, R + 6.5)); head.close()
                col.setFill(); head.fill()
                NSGraphicsContext.restoreGraphicsState()
            }
            arrow(168, 212, 168, -1, turnDir < 0 ? g : 0)   // sinistra: gira all'indietro
            arrow(328, 372, 372, 1, turnDir > 0 ? g : 0)    // destra: gira in avanti
        }
        // 0.20.1 il livello scelto sotto la manopola, in blu; quello che esce e' nella riga ambra sotto
        let t0 = abs(value) < 0.05 ? "0,0" : String(format: "%+.1f", value).replacingOccurrences(of: "-", with: "−").replacingOccurrences(of: ".", with: ",")
        Theme.draw(t0 + " dB", at: NSPoint(x: c.x, y: c.y + r + 17), size: 15, color: ledBlue, weight: .medium)
    }
    private var knob: NSImage? = nil, knobR: CGFloat = 0
    // 0.20.1 clic sul numero sotto la manopola: si scrivono i dB (Invio conferma, Esc annulla)
    private var numberDrag = false, field: NSTextField? = nil
    private var numberRect: NSRect {
        let r: CGFloat = min(bounds.width, bounds.height) / 2 - 27
        return NSRect(x: bounds.midX - 32, y: bounds.midY + r + 6, width: 64, height: 21)
    }
    private func editNumber() {
        guard field == nil else { return }
        let f = NSTextField(frame: numberRect)
        f.stringValue = String(format: "%.1f", value).replacingOccurrences(of: ".", with: ",")
        f.font = Theme.font(13, .medium); f.alignment = .center; f.focusRingType = .none
        f.delegate = self
        addSubview(f); field = f
        window?.makeFirstResponder(f); f.currentEditor()?.selectAll(nil)
    }
    func controlTextDidEndEditing(_ n: Notification) {
        guard let f = field else { return }
        field = nil
        let t = f.stringValue.lowercased().replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: "−", with: "-")
            .replacingOccurrences(of: "db", with: "").replacingOccurrences(of: " ", with: "")
        f.removeFromSuperview()
        if let v = Double(t), v.isFinite { set(v) }
        needsDisplay = true
    }
    func control(_ c: NSControl, textView: NSTextView, doCommandBy s: Selector) -> Bool {
        guard s == #selector(NSResponder.cancelOperation(_:)), let f = field else { return false }
        field = nil; f.abortEditing(); f.removeFromSuperview(); needsDisplay = true
        return true
    }
    static func metal(_ r: CGFloat) -> NSImage {
        let side: CGFloat = 2 * (r + 16)
        return NSImage(size: NSSize(width: side, height: side), flipped: true) { _ in
            let c = NSPoint(x: side / 2, y: side / 2)
            func circle(_ rad: CGFloat, _ dy: CGFloat = 0) -> NSBezierPath { NSBezierPath(ovalIn: NSRect(x: c.x - rad, y: c.y - rad + dy, width: 2 * rad, height: 2 * rad)) }
            func at(_ a: Double, _ rad: CGFloat) -> NSPoint { NSPoint(x: c.x + rad * CGFloat(cos(a)), y: c.y + rad * CGFloat(sin(a))) }
            func gray(_ v: Double) -> NSColor { NSColor(calibratedRed: CGFloat(v * 0.128), green: CGFloat(v * 0.224), blue: CGFloat(min(1, v * 0.688)), alpha: 1) }   // blu notte elettrico satinato, contrasto basso: non deve abbagliare
            func shade(_ rad: CGFloat, _ top: Double, _ bottom: Double) {
                NSGraphicsContext.saveGraphicsState()
                circle(rad).addClip()
                NSGradient(starting: gray(top), ending: gray(bottom))?.draw(from: NSPoint(x: c.x - rad * 0.5, y: c.y - rad), to: NSPoint(x: c.x + rad * 0.5, y: c.y + rad), options: [.drawsBeforeStartingLocation, .drawsAfterEndingLocation])
                NSGraphicsContext.restoreGraphicsState()
            }
            for i in 0..<14 { NSColor.black.withAlphaComponent(0.055).setFill(); circle(r + 9 - CGFloat(i) * 0.7, 5).fill() }   // ombra
            shade(r, 0.38, 0.10)
            for i in 0..<120 {   // zigrinatura del bordo
                let a = Double(i) * Double.pi / 60
                let v = 0.10 + 0.16 * (0.5 + 0.5 * cos(a + 2.007))
                let p = NSBezierPath(); p.move(to: at(a, r - 5)); p.line(to: at(a, r - 0.6)); p.lineWidth = 1.1
                gray(v).setStroke(); p.stroke()
            }
            shade(r - 6, 0.60, 0.16)   // smusso
            let f = r - 7.8
            for i in 0..<180 {   // faccia tornita: la luce cambia girando
                let deg = Double(i) * 2
                let u: Double = (deg + 60) * Double.pi / 180
                let v1: Double = 0.07 * cos(2 * u), v2: Double = 0.03 * cos(4 * u + 0.6)
                let w = NSBezierPath(); w.move(to: c)
                w.appendArc(withCenter: c, radius: f, startAngle: CGFloat(deg), endAngle: CGFloat(deg + 3)); w.close()
                gray(0.27 + v1 + v2).setFill(); w.fill()
            }
            var seed: UInt32 = 12345
            for k in 1..<60 {   // solchi del tornio
                seed = seed &* 1664525 &+ 1013904223
                let al = 0.01 + 0.035 * CGFloat(seed >> 24) / 255
                (seed & 1 == 0 ? NSColor.white : NSColor.black).withAlphaComponent(al).setStroke()
                let ring = circle(f * CGFloat(k) / 60); ring.lineWidth = 0.5; ring.stroke()
            }
            return true
        }
    }
    private func set(_ v: Double) {
        let nv = max(minV, min(maxV, (v * 10).rounded() / 10))
        if nv != value { value = nv; onChange?(nv) }
    }
    override func mouseDown(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        numberDrag = numberRect.contains(p)
        if numberDrag { editNumber(); return }
        window?.makeFirstResponder(nil)   // chiude il numero, se lo stavi scrivendo
        if e.clickCount == 2 { set(0); return }
        startY = e.locationInWindow.y; startV = value
    }
    override func mouseDragged(with e: NSEvent) {
        if numberDrag { return }
        let k = e.modifierFlags.contains(.option) ? 0.02 : 0.1
        set(startV + Double(e.locationInWindow.y - startY) * k)
    }
    override func scrollWheel(with e: NSEvent) {
        guard abs(e.scrollingDeltaY) > 0.5 else { return }
        set(value + (e.scrollingDeltaY > 0 ? 0.5 : -0.5))
    }
}

/// Pulsante a pillola sulla fascia chiara (Acceso, Bypass, A, B).
final class PillButton: FlippedView {
    var title: String { didSet { needsDisplay = true } }
    var on = false { didSet { needsDisplay = true } }
    var style = 0          // 0 = contorno (attivo: inchiostro), 1 = sabbia piena (Acceso)
    var onClick: (() -> Void)?
    init(_ t: String, style: Int = 0) { title = t; self.style = style; super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 1, dy: 1)
        let p = NSBezierPath(roundedRect: r, xRadius: r.height / 2, yRadius: r.height / 2)
        var fg = Theme.ink
        if style == 1 {
            fg = Theme.dark && on ? Theme.bg : Theme.ink
            (on ? Theme.accent : Theme.pillOff).setFill(); p.fill()
        } else if on {
            Theme.ink.setFill(); p.fill(); fg = Theme.dark ? Theme.bg : Theme.paper
        } else {
            Theme.pillLine.setStroke(); p.lineWidth = 1; p.stroke()
        }
        Theme.draw(title, at: NSPoint(x: bounds.midX, y: bounds.midY), size: 13, color: fg, weight: style == 1 ? .medium : .regular)
    }
    override func mouseDown(with e: NSEvent) { onClick?() }
}

/// Misuratori a barre L/R (picco, con memoria di picco che scende piano).
final class MeterView: FlippedView {
    var levels: [Float] = [0, 0, 0, 0] { didSet { for i in 0..<4 { hold[i] = max(levels[i], hold[i] * 0.85) }; needsDisplay = true } }
    private var hold: [Float] = [0, 0, 0, 0]
    var outClip = false   // OUT rosso solo con clip veri (campioni tagliati adesso), se no ambra a 0 dB
    private func frac(_ v: Float) -> CGFloat {
        guard v > 0.00001 else { return 0 }
        return CGFloat(max(0, min(1, (20 * log10(Double(v)) + 60) / 60)))
    }
    override func draw(_ dirtyRect: NSRect) {
        let h = bounds.height - 18
        for i in 0..<4 {
            let x = CGFloat(i < 2 ? i * 12 : 40 + (i - 2) * 12)
            Theme.c(50, 48, 45).setFill()
            NSBezierPath(roundedRect: NSRect(x: x, y: 0, width: 8, height: h), xRadius: 3, yRadius: 3).fill()
            let f = frac(hold[i])
            // IN e' il brano com'e' (prima di EQPec, il volume del Mac non lo cambia): pieno = ambra, non e' un errore.
            // OUT rosso solo quando l'uscita tocca davvero 0 dB.
            (hold[i] >= 0.99 ? (i < 2 || !outClip ? Theme.amber : Theme.red) : f > 0.9 ? Theme.accent : Theme.accent2).setFill()
            NSBezierPath(roundedRect: NSRect(x: x, y: h * (1 - f), width: 8, height: h * f), xRadius: 3, yRadius: 3).fill()
        }
        // 0.50.4 la scala fra IN e OUT, uguale per tutte e quattro le barre (da −60 a 0 dB); lo 0 un filo piu' giu' per non uscire dal bordo
        for db in [0, -12, -24, -36, -48] {
            let y: CGFloat = max(5, h * CGFloat(-db) / 60)
            Theme.draw(db == 0 ? "0" : "−\(-db)", at: NSPoint(x: 30, y: y), size: 8)
        }
        Theme.draw("IN", at: NSPoint(x: 10, y: bounds.height - 6), size: 9)
        Theme.draw("OUT", at: NSPoint(x: 50, y: bounds.height - 6), size: 9)
    }
}

/// Etichetta semplice.
/// 0.13.1 asse delle frequenze di tutti i grafici: da 20 Hz a meta' della frequenza in uso (22,05 kHz a 44,1; 48 kHz a 96)
enum Axis {
    static var fMax = 22050.0 { didSet { NotificationCenter.default.post(name: .init("EQPecAxis"), object: nil) } }
    static var span: Double { log10(fMax / 20) }
    static func t(_ f: Double) -> Double { log10(max(1, f) / 20) / span }          // 0..1
    static func f(_ t: Double) -> Double { 20 * pow(fMax / 20, t) }
    private static var cache: [String: [Double]] = [:]
    static func points(_ n: Int, mid: Bool = false) -> [Double] {
        let k = "\(n)\(mid)\(fMax)"
        if let c = cache[k] { return c }
        let v = (0..<n).map { f(mid ? (Double($0) + 0.5) / Double(n) : Double($0) / Double(n - 1)) }
        if cache.count > 40 { cache = [:] }
        cache[k] = v; return v
    }
    /// etichette in basso: 100, 1k, 10k, e 20k / 40k quando c'e' posto
    static var labels: [(Double, String)] {
        var v: [(Double, String)] = [(50.0, "50"), (100.0, "100"), (200.0, "200"), (500.0, "500"), (1000.0, "1k"), (2000.0, "2k"), (5000.0, "5k"), (10000.0, "10k")]
        if fMax >= 40000 { v.append((20000.0, "20k")) }
        if fMax >= 80000 { v.append((40000.0, "40k")) }
        return v
    }
}

/// Etichetta che non taglia il testo: se non entra va a capo (se c'e' altezza per piu' righe),
/// poi rimpicciolisce il carattere fino al 78%; se ancora non basta, il testo intero e' nel suggerimento (tooltip).
final class FitTextField: NSTextField {
    private var baseFont: NSFont?
    private var fitting = false
    private var autoTip: String?
    override var font: NSFont? { didSet { if !fitting { baseFont = font; refit() } } }
    override var stringValue: String { didSet { refit() } }
    override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); refit() }

    static func lineHeight(_ f: NSFont) -> CGFloat { ceil(f.ascender - f.descender + f.leading) }

    func refit() {
        guard !fitting, let base = baseFont, bounds.width > 8, bounds.height > 4 else { return }
        fitting = true; defer { fitting = false }
        let text = stringValue
        let avail = bounds.width - 5
        let lines = max(1, Int(floor(bounds.height / Self.lineHeight(base))))
        func fits(_ f: NSFont) -> Bool {
            let parts = text.components(separatedBy: "\n")
            if lines == 1 || parts.count >= lines && parts.count > 1 {
                if parts.count > lines { return false }
                return parts.allSatisfy { ($0 as NSString).size(withAttributes: [.font: f]).width <= avail }
            }
            let r = (text as NSString).boundingRect(with: NSSize(width: avail, height: 1e5), options: [.usesLineFragmentOrigin], attributes: [.font: f])
            return ceil(r.height) <= bounds.height + 1
        }
        if lines > 1 {   // c'e' posto per piu' righe: si va a capo
            cell?.wraps = true; cell?.truncatesLastVisibleLine = true
            lineBreakMode = .byWordWrapping
            if maximumNumberOfLines == 1 { maximumNumberOfLines = 0 }
        }
        var f = base
        if !fits(base) {
            for k in [0.94, 0.88, 0.83, 0.78] {
                f = NSFont(descriptor: base.fontDescriptor, size: (base.pointSize * CGFloat(k) * 2).rounded() / 2) ?? base
                if fits(f) { break }
            }
        }
        if font != f { font = f }
        let cut = !fits(f)
        if cut, toolTip == nil || toolTip == autoTip { autoTip = text; toolTip = text }
        else if !cut, toolTip != nil, toolTip == autoTip { toolTip = nil; autoTip = nil }
    }
    /// testo che resta tagliato anche col carattere piu' piccolo (per la prova automatica)
    var isCut: Bool { guard let f = font else { return false }
        let w = stringValue.components(separatedBy: "\n").map { ($0 as NSString).size(withAttributes: [.font: f]).width }.max() ?? 0
        let lines = max(1, Int(floor(bounds.height / Self.lineHeight(f))))
        if lines == 1 { return w > bounds.width - 5 }
        let r = (stringValue as NSString).boundingRect(with: NSSize(width: bounds.width - 5, height: 1e5), options: [.usesLineFragmentOrigin], attributes: [.font: f])
        return ceil(r.height) > bounds.height + 1 }
}

/// Testi tagliati nella finestra (etichette, menu a tendina, pulsanti): per la prova automatica e i suggerimenti.
func cutTexts(in v: NSView, _ out: inout [String]) {
    if v.isHidden { return }
    if let t = v as? FitTextField { if t.isCut && !t.stringValue.isEmpty { out.append("etichetta «\(t.stringValue)» \(Int(t.frame.width))x\(Int(t.frame.height))") } }
    else if let t = v as? NSTextField, !t.isEditable, !(t.superview is NSPopUpButton), let f = t.font, !t.stringValue.isEmpty {
        let w = t.stringValue.components(separatedBy: "\n").map { ($0 as NSString).size(withAttributes: [.font: f]).width }.max() ?? 0
        if w > t.frame.width - 4 && t.frame.height < FitTextField.lineHeight(f) * 1.8 {
            out.append("testo «\(t.stringValue)» \(Int(t.frame.width))")
            if t.toolTip == nil { t.toolTip = t.stringValue }
        }
    } else if let b = v as? NSPopUpButton, let c = b.cell {
        let need = ((b.titleOfSelectedItem ?? "") as NSString).size(withAttributes: [.font: b.font ?? NSFont.systemFont(ofSize: 11)]).width + (c.controlSize == .small ? 30 : 36)
        if need > b.frame.width + 1 { out.append("menu «\(b.titleOfSelectedItem ?? "")» \(Int(b.frame.width)) < \(Int(need))") }
        b.toolTip = b.titleOfSelectedItem
    } else if let b = v as? NSButton, let c = b.cell, !b.title.isEmpty {
        if c.cellSize.width > b.frame.width + 1 {
            out.append("pulsante «\(b.title)» \(Int(b.frame.width)) < \(Int(c.cellSize.width))")
            if b.toolTip == nil { b.toolTip = b.title }
        }
    }
    for s in v.subviews { cutTexts(in: s, &out) }
}

func label(_ s: String, _ size: CGFloat, _ color: NSColor = Theme.dim, weight: NSFont.Weight = .regular, align: NSTextAlignment = .left) -> NSTextField {
    let t = FitTextField(labelWithString: s)
    t.font = Theme.font(size, weight)
    t.textColor = color
    t.alignment = align
    t.lineBreakMode = .byTruncatingTail
    return t
}

/// Pulsante di testo senza bordo (es. "Azzera").
func textButton(_ s: String, _ color: NSColor, _ target: AnyObject, _ action: Selector) -> NSButton {
    let b = NSButton(title: s, target: target, action: action)
    b.isBordered = false
    b.attributedTitle = NSAttributedString(string: s, attributes: [.foregroundColor: color, .font: Theme.font(11, .regular)])
    return b
}

/// Titolo del brano: se non entra scorre piano (pausa all'inizio e alla fine), al passaggio del mouse si vede tutto.
final class MarqueeLabel: FlippedView {
    var stringValue = "" { didSet { if stringValue != oldValue { offset = 0; pause = 2.5; toolTip = stringValue.isEmpty ? nil : stringValue; restart() } } }
    private var offset: CGFloat = 0, pause = 2.5, atEnd = false
    private var timer: Timer?
    private var attrs: [NSAttributedString.Key: Any] { [.font: Theme.font(12, .regular), .foregroundColor: Theme.text] }
    private var textWidth: CGFloat { (stringValue as NSString).size(withAttributes: attrs).width }
    private func restart() {
        timer?.invalidate(); timer = nil
        needsDisplay = true
        guard textWidth > bounds.width else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in self?.step() }
    }
    override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); restart() }
    private func step() {
        guard window?.isVisible == true else { return }
        if pause > 0 { pause -= 1.0 / 30; return }
        let over = textWidth - bounds.width + 8
        if atEnd { offset = 0; atEnd = false; pause = 2.5 }
        else { offset += 1; if offset >= over { offset = over; atEnd = true; pause = 2.0 } }   // 30 px al secondo
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: bounds).addClip()
        let sz = (stringValue as NSString).size(withAttributes: attrs)
        (stringValue as NSString).draw(at: NSPoint(x: -offset, y: (bounds.height - sz.height) / 2), withAttributes: attrs)
        NSGraphicsContext.restoreGraphicsState()
    }
}

/// 0.13.9 pallino verde: la finestra si ingrandisce (zoom e schermo intero) e tutto il contenuto
/// si scala in proporzione, centrato; ai lati resta lo sfondo.
final class ScaleHost: NSView {
    let design: NSView
    let size: NSSize
    init(_ design: NSView, size: NSSize) {
        self.design = design; self.size = size
        super.init(frame: NSRect(origin: .zero, size: size))
        wantsLayer = true; layer?.backgroundColor = Theme.bg.cgColor
        addSubview(design)
        fit()
    }
    required init?(coder: NSCoder) { fatalError() }
    override func resizeSubviews(withOldSize oldSize: NSSize) { fit() }
    private func fit() {
        let s = max(0.3, min(bounds.width / size.width, bounds.height / size.height))
        let w = size.width * s, h = size.height * s
        design.frame = NSRect(x: ((bounds.width - w) / 2).rounded(), y: ((bounds.height - h) / 2).rounded(), width: w, height: h)
        design.bounds = NSRect(origin: .zero, size: size)
    }
}
