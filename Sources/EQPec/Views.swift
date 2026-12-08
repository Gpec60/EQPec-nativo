import AppKit

enum Theme {
    static func c(_ r: Int, _ g: Int, _ b: Int, _ a: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: a)
    }
    static let bg = c(18, 19, 21)
    static let panel = c(28, 29, 32)
    static let line = c(52, 54, 58)
    static let text = c(222, 224, 228)
    static let dim = c(128, 132, 140)
    static let accent = c(74, 158, 255)
    static let alu = c(178, 182, 188)
    static let green = c(40, 200, 64)
    static let amber = c(254, 188, 46)
    static let red = c(255, 95, 87)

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

/// Sfondo arrotondato (la "pillola" del collegamento, i pannelli).
final class PanelView: FlippedView {
    var radius: CGFloat = 12
    var fill: NSColor? = Theme.panel
    var stroke: NSColor?
    override func draw(_ dirtyRect: NSRect) {
        let p = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
        if let f = fill { f.setFill(); p.fill() }
        if let s = stroke { s.setStroke(); p.lineWidth = 1; p.stroke() }
    }
}

/// Grafico della curva di EQ (20 Hz - 20 kHz, +-12 dB).
final class GraphView: FlippedView {
    var freqs: [Double] = (0..<220).map { 20 * pow(1000, Double($0) / 219) }
    var response: [Double] = [] { didSet { needsDisplay = true } }
    var dimmed = false { didSet { needsDisplay = true } }

    private func x(_ f: Double) -> CGFloat { 20 + CGFloat(log10(f / 20) / 3) * (bounds.width - 40) }
    private func y(_ g: Double) -> CGFloat { bounds.height / 2 - CGFloat(g) * (bounds.height - 30) / 24 }

    override func draw(_ dirtyRect: NSRect) {
        Theme.panel.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 12, yRadius: 12).fill()
        for g in [-12.0, -6, 0, 6, 12] {
            (g == 0 ? Theme.c(70, 72, 78) : Theme.line).setStroke()
            let p = NSBezierPath(); p.move(to: NSPoint(x: 14, y: y(g))); p.line(to: NSPoint(x: bounds.width - 14, y: y(g))); p.lineWidth = 1; p.stroke()
            Theme.draw(g == 0 ? "0" : String(format: "%+.0f", g), at: NSPoint(x: 8, y: y(g) - 7), size: 9, align: .left)
        }
        for (f, l) in [(100.0, "100"), (1000, "1k"), (10000, "10k")] {
            Theme.line.setStroke()
            let p = NSBezierPath(); p.move(to: NSPoint(x: x(f), y: 10)); p.line(to: NSPoint(x: x(f), y: bounds.height - 10)); p.stroke()
            Theme.draw(l, at: NSPoint(x: x(f), y: bounds.height - 16), size: 9)
        }
        guard response.count == freqs.count else { return }
        let path = NSBezierPath()
        for (i, f) in freqs.enumerated() {
            let pt = NSPoint(x: x(f), y: y(max(-13, min(13, response[i]))))
            i == 0 ? path.move(to: pt) : path.line(to: pt)
        }
        path.lineWidth = 2
        path.lineJoinStyle = .round
        NSGraphicsContext.saveGraphicsState()
        let sh = NSShadow()
        sh.shadowColor = Theme.accent.withAlphaComponent(dimmed ? 0.0 : 0.7)
        sh.shadowBlurRadius = 8
        sh.set()
        (dimmed ? Theme.dim : Theme.accent).setStroke()
        path.stroke()
        NSGraphicsContext.restoreGraphicsState()
    }
}

/// Cursori verticali (+-12 dB): 31, 15 o 10 bande. Il motore lavora sempre a 31 bande:
/// con 15 o 10 cursori le bande intermedie seguono una linea morbida fra i cursori.
/// Doppio clic = 0. Rotella = 0,5 dB. Opzione = una sola banda, passi fini.
final class SlidersView: FlippedView {
    var gains = [Double](repeating: 0, count: 31) { didSet { needsDisplay = true } }
    var onChange: ((Int, Double) -> Void)?
    var onEnd: (() -> Void)?
    /// indici (0..30) delle bande mostrate
    var visible: [Int] = Array(0..<31) { didSet { needsDisplay = true } }
    static let layouts: [(String, [Int])] = [("31 bande", Array(0..<31)),
                                            ("15 bande", Array(stride(from: 1, through: 29, by: 2))),
                                            ("10 bande", Array(stride(from: 2, through: 29, by: 3)))]
    private var active: Int?
    private var hover: Int?
    private let labels = ["20", "25", "31.5", "40", "50", "63", "80", "100", "125", "160", "200", "250", "315", "400", "500",
                          "630", "800", "1k", "1.25k", "1.6k", "2k", "2.5k", "3.15k", "4k", "5k", "6.3k", "8k", "10k", "12.5k", "16k", "20k"]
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
            Theme.accent.setFill()
            NSRect(x: x - 1, y: min(mid, yy), width: 2, height: abs(yy - mid)).fill()
            (k == active ? Theme.text : Theme.alu).setFill()
            let r: CGFloat = n < 31 ? 6 : 5
            NSBezierPath(ovalIn: NSRect(x: x - r, y: yy - r, width: 2 * r, height: 2 * r)).fill()
            Theme.draw(labels[i], at: NSPoint(x: x, y: bounds.height - 10), size: n < 31 ? 10 : 8.5)
        }
        if let k = active ?? hover, k < n {
            Theme.draw(String(format: "%+.1f", gains[visible[k]]), at: NSPoint(x: cx(k), y: 8), size: 10, color: Theme.accent)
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
        let single = e.modifierFlags.contains(.option)
        let step = single ? 0.1 : 0.5
        var g = Double(((bottom + top) / 2 - p.y) / (bottom - top) * 24)
        g = max(-12, min(12, (g / step).rounded() * step))
        if base.count != n { base = visible.map { gains[$0] } }
        let delta = g - base[k]
        var vals = visible.map { gains[$0] }
        for j in 0..<n {
            let d = abs(j - k)
            let w = single ? (d == 0 ? 1 : 0) : (d < spread.count ? spread[d] : 0)
            guard w > 0 else { continue }
            vals[j] = max(-12, min(12, ((base[j] + delta * w) * 10).rounded() / 10))
        }
        publish(vals)
    }
    override func mouseDown(with e: NSEvent) {
        let k = slot(at: convert(e.locationInWindow, from: nil))
        active = k
        base = visible.map { gains[$0] }
        if e.clickCount == 2 { var v = base; v[k] = 0; publish(v) } else { set(k, e) }
    }
    override func mouseDragged(with e: NSEvent) { if let k = active { set(k, e) } }
    override func mouseUp(with e: NSEvent) { active = nil; base = []; needsDisplay = true; onEnd?() }
    override func scrollWheel(with e: NSEvent) {
        let k = slot(at: convert(e.locationInWindow, from: nil))
        guard abs(e.scrollingDeltaY) > 0.5 else { return }
        var v = visible.map { gains[$0] }
        v[k] = max(-12, min(12, v[k] + (e.scrollingDeltaY > 0 ? 0.5 : -0.5)))
        publish(v); onEnd?()
    }
}

/// Manopola Livello (dB). Trascina su/giu', rotella, doppio clic = 0.
final class DialView: FlippedView {
    var value: Double = 0 { didSet { needsDisplay = true } }
    let minV = -24.0, maxV = 12.0
    var onChange: ((Double) -> Void)?
    private var startY: CGFloat = 0, startV = 0.0

    override func draw(_ dirtyRect: NSRect) {
        let c = NSPoint(x: bounds.midX, y: bounds.midY)
        let r: CGFloat = min(bounds.width, bounds.height) / 2 - 18
        let frac = (value - minV) / (maxV - minV)
        let lit = Int((frac * 39).rounded())
        for k in 0..<40 {
            // da 135 a 405 gradi in senso orario (vista capovolta)
            let a = (135 + Double(k) * 270 / 39) * .pi / 180
            let p = NSBezierPath()
            p.move(to: NSPoint(x: c.x + (r + 8) * CGFloat(cos(a)), y: c.y + (r + 8) * CGFloat(sin(a))))
            p.line(to: NSPoint(x: c.x + (r + 14) * CGFloat(cos(a)), y: c.y + (r + 14) * CGFloat(sin(a))))
            p.lineWidth = 2
            (k <= lit ? Theme.accent : Theme.line).setStroke()
            p.stroke()
        }
        let knob = NSBezierPath(ovalIn: NSRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
        NSGradient(starting: Theme.c(76, 77, 80), ending: Theme.c(40, 41, 44))?.draw(in: knob, relativeCenterPosition: NSPoint(x: -0.2, y: 0.3))
        Theme.c(90, 93, 98).setStroke(); knob.lineWidth = 1; knob.stroke()
        let a = (135 + frac * 270) * .pi / 180
        let d = NSPoint(x: c.x + (r - 16) * CGFloat(cos(a)), y: c.y + (r - 16) * CGFloat(sin(a)))
        Theme.accent.setFill()
        NSBezierPath(ovalIn: NSRect(x: d.x - 3, y: d.y - 3, width: 6, height: 6)).fill()
        let s = abs(value) < 0.05 ? "0.0" : String(format: "%.1f", value).replacingOccurrences(of: "-", with: "−")
        Theme.draw(s, at: NSPoint(x: c.x, y: c.y - 4), size: 26, color: Theme.text, weight: .thin)
        Theme.draw("dB", at: NSPoint(x: c.x, y: c.y + 22), size: 11)
    }
    private func set(_ v: Double) {
        let nv = max(minV, min(maxV, (v * 10).rounded() / 10))
        if nv != value { value = nv; onChange?(nv) }
    }
    override func mouseDown(with e: NSEvent) {
        if e.clickCount == 2 { set(0); return }
        startY = e.locationInWindow.y; startV = value
    }
    override func mouseDragged(with e: NSEvent) {
        let k = e.modifierFlags.contains(.option) ? 0.02 : 0.1
        set(startV + Double(e.locationInWindow.y - startY) * k)
    }
    override func scrollWheel(with e: NSEvent) {
        guard abs(e.scrollingDeltaY) > 0.5 else { return }
        set(value + (e.scrollingDeltaY > 0 ? 0.5 : -0.5))
    }
}

/// Pulsante Acceso/Spento (Spento = suono originale, senza EQ).
final class PowerButton: FlippedView {
    var on = true { didSet { needsDisplay = true } }
    var onToggle: ((Bool) -> Void)?
    override func draw(_ dirtyRect: NSRect) {
        let col = on ? Theme.accent : Theme.dim
        let r = NSRect(x: bounds.midX - 22, y: 2, width: 44, height: 44)
        let ring = NSBezierPath(ovalIn: r); ring.lineWidth = 2; col.setStroke(); ring.stroke()
        let c = NSPoint(x: r.midX, y: r.midY)
        let arc = NSBezierPath()
        arc.appendArc(withCenter: c, radius: 10, startAngle: 300, endAngle: 240, clockwise: false)
        arc.lineWidth = 2; arc.lineCapStyle = .round; arc.stroke()
        let bar = NSBezierPath(); bar.move(to: NSPoint(x: c.x, y: c.y - 13)); bar.line(to: NSPoint(x: c.x, y: c.y - 2))
        bar.lineWidth = 2; bar.lineCapStyle = .round; bar.stroke()
        Theme.draw(on ? "Acceso" : "Spento", at: NSPoint(x: bounds.midX, y: 58), size: 10)
    }
    override func mouseDown(with e: NSEvent) { on.toggle(); onToggle?(on) }
}

/// Etichetta semplice.
func label(_ s: String, _ size: CGFloat, _ color: NSColor = Theme.dim, weight: NSFont.Weight = .regular, align: NSTextAlignment = .left) -> NSTextField {
    let t = NSTextField(labelWithString: s)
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
