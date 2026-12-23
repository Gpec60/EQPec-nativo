// 0.22.0 Frontale: la scheda Ascolto come il pannello di un amplificatore. Vetro nero, due strumenti a lancetta,
// la manopola blu del Livello, quattro manopole piccole (DAC, Tono, Armoniche, Scena), la curva e i tasti. Disegno nostro.
import AppKit

enum Front {
    static let ivory = NSColor(calibratedRed: 0.86, green: 0.80, blue: 0.66, alpha: 1)
    static let dim = NSColor(calibratedRed: 0.60, green: 0.58, blue: 0.53, alpha: 1)
    static let blue = NSColor(calibratedRed: 0.42, green: 0.68, blue: 0.92, alpha: 1)
    static let amber = NSColor(calibratedRed: 0.86, green: 0.62, blue: 0.30, alpha: 1)
    static let green = NSColor(calibratedRed: 0.45, green: 0.72, blue: 0.50, alpha: 1)
    static let red = NSColor(calibratedRed: 0.90, green: 0.42, blue: 0.36, alpha: 1)
    static func rgb(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> NSColor { NSColor(calibratedRed: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: CGFloat(a)) }
    /// scritte incise: Optima (c'e' in ogni Mac), altrimenti il carattere di sistema
    static func engraved(_ size: CGFloat, bold: Bool = false) -> NSFont {
        NSFont(name: bold ? "Optima-Bold" : "Optima-Regular", size: size) ?? NSFont.systemFont(ofSize: size, weight: bold ? .medium : .regular)
    }
    static func text(_ s: String, _ x: CGFloat, _ y: CGFloat, _ font: NSFont, _ col: NSColor, _ align: NSTextAlignment = .center, kern: CGFloat = 0, maxWidth: CGFloat = 2000) {
        let ps = NSMutableParagraphStyle(); ps.lineBreakMode = .byTruncatingTail; ps.alignment = align
        let str = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: col, .kern: kern, .paragraphStyle: ps])
        let sz = str.size()
        let w = min(maxWidth, ceil(sz.width) + 2)
        var px = x
        if align == .center { px -= w / 2 } else if align == .right { px -= w }
        str.draw(in: NSRect(x: px, y: y - sz.height / 2, width: w, height: ceil(sz.height)))
    }
    static func fill(_ path: NSBezierPath, _ g: NSGradient?, _ a: NSPoint, _ b: NSPoint) {
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        g?.draw(from: a, to: b, options: [.drawsBeforeStartingLocation, .drawsAfterEndingLocation])
        NSGraphicsContext.restoreGraphicsState()
    }
    /// disegna una volta sola su una fotografia (doppia risoluzione): poi costa pochissimo mostrarla
    static func baked(_ size: NSSize, _ draw: () -> Void) -> NSImage {
        let img = NSImage(size: size)
        guard size.width > 1, size.height > 1,
              let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return img }
        let cg = ctx.cgContext
        cg.translateBy(x: 0, y: size.height * 2); cg.scaleBy(x: 2, y: -2)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)
        draw()
        NSGraphicsContext.restoreGraphicsState()
        ctx.flushGraphics()
        rep.size = size
        img.addRepresentation(rep)
        return img
    }
    static func num(_ v: Double) -> String { (abs(v) < 0.05 ? "0,0" : String(format: "%.1f", v)).replacingOccurrences(of: "-", with: "−").replacingOccurrences(of: ".", with: ",") }
}

/// Strumento a lancetta: picchi in uscita di un canale, in dB sotto il massimo (0 = fondo scala)
final class NeedleMeter: FlippedView {
    private let name: String
    private var pos = 0.0, drawn = -1.0
    private var face: NSImage?
    init(_ n: String) {
        name = n; super.init(frame: .zero)
        setAccessibilityElement(true); setAccessibilityRole(.levelIndicator); setAccessibilityLabel("Livello in uscita, canale " + n.lowercased())
        toolTip = "Livello in uscita, canale " + n.lowercased() + ": i picchi, in dB sotto il massimo. Lo 0 è il limite: nella zona rossa mancano meno di 3 dB."
    }
    required init?(coder: NSCoder) { fatalError() }
    /// ogni 50 ms: la lancetta sale svelta e scende piano
    func feed(_ peak: Float) {
        let db = peak > 0.00001 ? 20 * log10(Double(peak)) : -100
        let t = NeedleMeter.frac(db)
        pos += (t - pos) * (t > pos ? 0.45 : 0.15)
        if abs(pos - drawn) > 0.0015 { needsDisplay = true }
    }
    static func frac(_ db: Double) -> Double {
        let lo = pow(10.0, -40.0 / 28), x = pow(10.0, max(-60, min(0, db)) / 28)
        return max(0, min(1, (x - lo) / (1 - lo)))
    }
    private var pivot: NSPoint { NSPoint(x: bounds.midX, y: bounds.height + 92) }
    private var radius: CGFloat { bounds.height + 92 - 66 }
    private func angle(_ f: Double) -> Double { (-133 + 86 * f) * Double.pi / 180 }
    private static func at(_ c: NSPoint, _ a: Double, _ r: CGFloat) -> NSPoint { NSPoint(x: c.x + r * CGFloat(cos(a)), y: c.y + r * CGFloat(sin(a))) }

    private func makeFace() -> NSImage {
        let b = bounds, o = pivot, R = radius, nm = name
        let ang: (Double) -> Double = { (db: Double) -> Double in (-133 + 86 * NeedleMeter.frac(db)) * Double.pi / 180 }
        return Front.baked(b.size) {
            let ink = Front.rgb(0.13, 0.11, 0.085), red = Front.rgb(0.55, 0.13, 0.09)
            let box = NSBezierPath(roundedRect: b, xRadius: 5, yRadius: 5)
            NSGraphicsContext.saveGraphicsState()
            box.addClip()
            // carta avorio illuminata dal basso, bordi in ombra
            NSGradient(colors: [Front.rgb(0.50, 0.455, 0.355), Front.rgb(0.72, 0.665, 0.53), Front.rgb(0.80, 0.735, 0.58)])?
                .draw(from: NSPoint(x: 0, y: 0), to: NSPoint(x: 0, y: b.height), options: [])
            let low = NSPoint(x: b.midX, y: b.height * 1.05), mid = NSPoint(x: b.midX, y: b.height * 0.55)
            NSGradient(starting: Front.rgb(1, 0.95, 0.80, 0.42), ending: Front.rgb(1, 0.95, 0.80, 0))?.draw(fromCenter: low, radius: 10, toCenter: low, radius: b.width * 0.62, options: [])
            NSGradient(starting: Front.rgb(0.10, 0.07, 0.02, 0), ending: Front.rgb(0.10, 0.07, 0.02, 0.45))?.draw(fromCenter: mid, radius: b.width * 0.25, toCenter: mid, radius: b.width * 0.62, options: [.drawsAfterEndingLocation])
            // scala
            func arc(_ from: Double, _ to: Double, _ r: CGFloat, _ w: CGFloat, _ c: NSColor) {
                let p = NSBezierPath(); p.appendArc(withCenter: o, radius: r, startAngle: CGFloat(ang(from) * 180 / Double.pi), endAngle: CGFloat(ang(to) * 180 / Double.pi))
                p.lineWidth = w; c.setStroke(); p.stroke()
            }
            arc(-40, -3, R, 1.3, ink); arc(-3, 0, R + 1.5, 4, red)
            let marks: [Double] = [-40, -30, -20, -15, -10, -8, -6, -5, -4, -3, -2, -1, 0]
            let big: [Double] = [-40, -20, -10, -6, -3, 0]
            for m in marks {
                let a = ang(m), isBig = big.contains(m), col = m > -3 ? red : ink
                let p = NSBezierPath(); p.move(to: NeedleMeter.at(o, a, R)); p.line(to: NeedleMeter.at(o, a, R + (isBig ? 13 : 8)))
                p.lineWidth = isBig ? 1.5 : 0.9; col.setStroke(); p.stroke()
                if isBig {
                    let q = NeedleMeter.at(o, a, R + 24)
                    Front.text(String(format: "%.0f", m).replacingOccurrences(of: "-", with: "−"), q.x, q.y, Front.engraved(13, bold: true), col)
                }
            }
            Front.text(nm.uppercased(), 20, b.height - 22, Front.engraved(12.5), ink, .left, kern: 1.5)
            Front.text("dB", b.width - 20, b.height - 22, Front.engraved(12.5), ink, .right)
            NSGraphicsContext.restoreGraphicsState()
        }
    }
    override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); face = nil }
    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 10 else { return }
        if face == nil { face = makeFace() }
        drawn = pos
        let b = bounds
        face?.draw(in: b, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: b, xRadius: 5, yRadius: 5).addClip()
        let o = pivot, a = angle(pos), R = radius
        func needle(_ off: CGFloat, _ w: CGFloat, _ c: NSColor) {
            let c0 = NSPoint(x: o.x + off, y: o.y + off)
            let p = NSBezierPath(); p.move(to: c0); p.line(to: NeedleMeter.at(c0, a, R + 10)); p.lineWidth = w; c.setStroke(); p.stroke()
        }
        needle(5, 3, NSColor.black.withAlphaComponent(0.14)); needle(3, 2, NSColor.black.withAlphaComponent(0.12))
        needle(0, 1.5, Front.rgb(0.06, 0.05, 0.05))
        Front.rgb(0.05, 0.05, 0.055).setFill()
        NSBezierPath(ovalIn: NSRect(x: o.x - 46, y: b.height + 16 - 46, width: 92, height: 92)).fill()
        // vetro: un riflesso e l'ombra della cornice
        let g = NSBezierPath(); g.move(to: .zero); g.line(to: NSPoint(x: b.width * 0.62, y: 0)); g.line(to: NSPoint(x: b.width * 0.40, y: b.height)); g.line(to: NSPoint(x: 0, y: b.height)); g.close()
        Front.fill(g, NSGradient(starting: Front.rgb(1, 1, 1, 0.13), ending: Front.rgb(1, 1, 1, 0.01)), .zero, NSPoint(x: b.width * 0.4, y: b.height))
        Front.fill(NSBezierPath(rect: NSRect(x: 0, y: 0, width: b.width, height: 9)), NSGradient(starting: Front.rgb(0, 0, 0, 0.55), ending: Front.rgb(0, 0, 0, 0)), .zero, NSPoint(x: 0, y: 9))
        NSGraphicsContext.restoreGraphicsState()
    }
}

/// Manopola piccola in metallo: si trascina su e giu', si gira con due dita, doppio clic = valore di partenza
final class FrontKnob: FlippedView {
    private let name: String
    var frac = 0.0 { didSet { if abs(frac - oldValue) > 0.0005 { needsDisplay = true } } }
    var text = "" { didSet { if text != oldValue { needsDisplay = true; setAccessibilityValue(text) } } }
    var onTurn: ((Double) -> Void)?      // di quanto si e' girata (1 = tutta la corsa)
    var onClick: (() -> Void)?, onReset: (() -> Void)?
    private(set) var turning = false
    private var lastY: CGFloat = 0, moved: CGFloat = 0, metal: NSImage?
    init(_ n: String, tip: String) {
        name = n; super.init(frame: .zero); toolTip = tip
        setAccessibilityElement(true); setAccessibilityRole(.slider); setAccessibilityLabel(n)
    }
    required init?(coder: NSCoder) { fatalError() }
    private let r: CGFloat = 33
    private var c: NSPoint { NSPoint(x: bounds.midX, y: 75) }

    private static func makeMetal(_ r: CGFloat) -> NSImage {
        let side = 2 * (r + 14)
        return Front.baked(NSSize(width: side, height: side)) {
            let c = NSPoint(x: side / 2, y: side / 2)
            func gray(_ v: Double) -> NSColor { Front.rgb(v * 0.61, v * 0.62, v * 0.65) }
            func circle(_ rad: CGFloat, _ dy: CGFloat = 0) -> NSBezierPath { NSBezierPath(ovalIn: NSRect(x: c.x - rad, y: c.y - rad + dy, width: 2 * rad, height: 2 * rad)) }
            func at(_ a: Double, _ rad: CGFloat) -> NSPoint { NSPoint(x: c.x + rad * CGFloat(cos(a)), y: c.y + rad * CGFloat(sin(a))) }
            for i in 0..<12 { NSColor.black.withAlphaComponent(0.055).setFill(); circle(r + 8 - CGFloat(i) * 0.7, 4).fill() }
            Front.fill(circle(r), NSGradient(starting: gray(0.55), ending: gray(0.10)), NSPoint(x: c.x - r * 0.5, y: c.y - r), NSPoint(x: c.x + r * 0.5, y: c.y + r))
            for i in 0..<72 {
                let a = Double(i) * Double.pi / 36
                let v = 0.10 + 0.22 * (0.5 + 0.5 * cos(a + 2.0))
                let p = NSBezierPath(); p.move(to: at(a, r * 0.90)); p.line(to: at(a, r - 0.6)); p.lineWidth = 1.1; gray(v).setStroke(); p.stroke()
            }
            let f1 = r * 0.885
            Front.fill(circle(f1), NSGradient(starting: gray(0.85), ending: gray(0.16)), NSPoint(x: c.x - f1 * 0.4, y: c.y - f1), NSPoint(x: c.x + f1 * 0.4, y: c.y + f1))
            let f = f1 - 1.2
            for i in 0..<180 {
                let deg = Double(i) * 2, u = (deg + 60) * Double.pi / 180
                let v1: Double = 0.09 * cos(2 * u), v2: Double = 0.04 * cos(4 * u + 0.6)
                let w = NSBezierPath(); w.move(to: c); w.appendArc(withCenter: c, radius: f, startAngle: CGFloat(deg), endAngle: CGFloat(deg + 3)); w.close()
                gray(0.30 + v1 + v2).setFill(); w.fill()
            }
            for k in 1..<30 {
                (k % 2 == 0 ? NSColor.white : NSColor.black).withAlphaComponent(k % 3 == 0 ? 0.04 : 0.02).setStroke()
                let ring = circle(f * CGFloat(k) / 30); ring.lineWidth = 0.5; ring.stroke()
            }
        }
    }
    override func draw(_ dirtyRect: NSRect) {
        let c = self.c
        func at(_ a: Double, _ rad: CGFloat) -> NSPoint { NSPoint(x: c.x + rad * CGFloat(cos(a)), y: c.y + rad * CGFloat(sin(a))) }
        Front.text(name.uppercased(), c.x, 9, Front.engraved(12.5), Front.ivory, kern: 2)
        for i in 0..<11 {
            let a = (135 + 27 * Double(i)) * Double.pi / 180
            let p = NSBezierPath(); p.move(to: at(a, r + 8)); p.line(to: at(a, r + 12)); p.lineWidth = 0.9
            Front.ivory.withAlphaComponent(0.42).setStroke(); p.stroke()
        }
        if metal == nil { metal = FrontKnob.makeMetal(r) }
        let side = 2 * (r + 14)
        metal?.draw(in: NSRect(x: c.x - side / 2, y: c.y - side / 2, width: side, height: side), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        let d = at((135 + 270 * max(0, min(1, frac))) * Double.pi / 180, 22)
        Front.ivory.withAlphaComponent(0.22).setFill(); NSBezierPath(ovalIn: NSRect(x: d.x - 4, y: d.y - 4, width: 8, height: 8)).fill()
        Front.ivory.setFill(); NSBezierPath(ovalIn: NSRect(x: d.x - 2.3, y: d.y - 2.3, width: 4.6, height: 4.6)).fill()
        Front.text(text, c.x, 134, Theme.font(12.5, .regular), Front.dim, maxWidth: bounds.width)
    }
    override func mouseDown(with e: NSEvent) {
        if e.clickCount == 2, let f = onReset { f(); return }
        turning = true; moved = 0; lastY = e.locationInWindow.y
    }
    override func mouseDragged(with e: NSEvent) {
        let dy = e.locationInWindow.y - lastY; lastY = e.locationInWindow.y
        moved += abs(dy)
        if moved > 3 { onTurn?(Double(dy) / 160) }
    }
    override func mouseUp(with e: NSEvent) { turning = false; if moved <= 3 { onClick?() } }
    override func scrollWheel(with e: NSEvent) { if abs(e.scrollingDeltaY) > 0.2 { onTurn?(Double(e.scrollingDeltaY) / 300) } }
}

/// Tasto con la lucina
final class FrontKey: FlippedView {
    var title: String { didSet { if title != oldValue { needsDisplay = true } } }
    var on = false { didSet { if on != oldValue { needsDisplay = true; setAccessibilityValue(on) } } }
    var lamp = Front.blue
    var onClick: (() -> Void)?
    private var down = false { didSet { needsDisplay = true } }
    init(_ t: String, tip: String) {
        title = t; super.init(frame: .zero); toolTip = tip
        setAccessibilityElement(true); setAccessibilityRole(.button); setAccessibilityLabel(t)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        let b = bounds, k = b.insetBy(dx: 1.5, dy: 1.5)
        NSColor.black.setFill(); NSBezierPath(roundedRect: b, xRadius: 5, yRadius: 5).fill()
        let sunk = on || down
        let top = sunk ? Front.rgb(0.075, 0.08, 0.09) : Front.rgb(0.115, 0.12, 0.13), bot = sunk ? Front.rgb(0.10, 0.105, 0.118) : Front.rgb(0.065, 0.068, 0.076)
        Front.fill(NSBezierPath(roundedRect: k, xRadius: 4, yRadius: 4), NSGradient(starting: top, ending: bot), NSPoint(x: 0, y: k.minY), NSPoint(x: 0, y: k.maxY))
        NSColor.white.withAlphaComponent(sunk ? 0.04 : 0.14).setFill(); NSRect(x: k.minX + 4, y: k.minY + 0.5, width: k.width - 8, height: 0.7).fill(using: .sourceOver)
        (on ? lamp : Front.rgb(0.20, 0.21, 0.23)).setFill(); NSRect(x: b.midX - 9, y: k.minY + 5, width: 18, height: 2).fill()
        Front.text(title, b.midX, k.minY + 22, Theme.font(13, .regular), on ? Front.ivory : Front.dim)
    }
    override func mouseDown(with e: NSEvent) { down = true }
    override func mouseDragged(with e: NSEvent) { down = bounds.contains(convert(e.locationInWindow, from: nil)) }
    override func mouseUp(with e: NSEvent) { let hit = down; down = false; if hit { onClick?() } }
    override func accessibilityPerformPress() -> Bool { onClick?(); return true }
}

/// La curva di EQPec e lo spettro, dietro il vetro
final class FrontCurve: FlippedView {
    var response: [Double] = [] { didSet { if response != oldValue { needsDisplay = true } } }
    var spectrum: [Double] = [] { didSet { needsDisplay = true } }
    var dimmed = false { didSet { if dimmed != oldValue { needsDisplay = true } } }
    private func x(_ f: Double) -> CGFloat { 34 + CGFloat(Axis.t(f)) * (bounds.width - 64) }
    override func draw(_ dirtyRect: NSRect) {
        let b = bounds
        NSGraphicsContext.saveGraphicsState()
        let box = NSBezierPath(roundedRect: b, xRadius: 5, yRadius: 5); box.addClip()
        Front.rgb(0.022, 0.026, 0.036).setFill(); b.fill()
        let hi = response.max() ?? 0, lo = response.min() ?? 0
        let top: Double = hi > 11 ? 24 : hi > 6.5 ? 12 : 6, low: Double = lo < -11 ? 24 : lo < -6.5 ? 12 : 6
        let y0: CGFloat = 16, y1 = b.height - 22
        func y(_ v: Double) -> CGFloat { y0 + CGFloat((top - max(-low, min(top, v))) / (top + low)) * (y1 - y0) }
        if !spectrum.isEmpty {
            Front.rgb(0.42, 0.60, 0.85, dimmed ? 0.07 : 0.13).setFill()
            let n = spectrum.count, w = (b.width - 64) / CGFloat(n)
            for (i, db) in spectrum.enumerated() {
                let h = CGFloat(max(0, min(1, (db + 84) / 78))) * (y1 - y0 + 8)
                if h > 0.5 { NSRect(x: 34 + CGFloat(i) * w + 0.5, y: b.height - 18 - h, width: max(1, w - 1), height: h).fill(using: .sourceOver) }
            }
        }
        for v in [top, 0, -low] {
            let p = NSBezierPath(); p.move(to: NSPoint(x: 34, y: y(v))); p.line(to: NSPoint(x: b.width - 30, y: y(v))); p.lineWidth = 0.7
            Front.ivory.withAlphaComponent(v == 0 ? 0.22 : 0.09).setStroke(); p.stroke()
            let t = v == 0 ? "0" : (v > 0 ? "+" : "−") + String(format: "%.0f", abs(v))
            Front.text(t, 27, y(v), Theme.font(9.5, .regular), Front.dim, .right)
        }
        for (f, l) in [(50.0, "50"), (100.0, "100"), (200.0, "200"), (500.0, "500"), (1000.0, "1k"), (2000.0, "2k"), (5000.0, "5k"), (10000.0, "10k")] {
            Front.text(l, x(f), b.height - 9, Theme.font(9.5, .regular), Front.dim)
        }
        let fs = Axis.points(220)
        if response.count == fs.count {
            let p = NSBezierPath(); p.lineJoinStyle = .round
            for (i, f) in fs.enumerated() { let q = NSPoint(x: x(f), y: y(response[i])); if i == 0 { p.move(to: q) } else { p.line(to: q) } }
            let col = dimmed ? Front.dim : Front.blue
            for (w, a) in [(CGFloat(8), CGFloat(0.07)), (4.5, 0.12), (2, 1)] { p.lineWidth = w; col.withAlphaComponent(a).setStroke(); p.stroke() }
        }
        NSGraphicsContext.restoreGraphicsState()
    }
}

/// Testo su cui si puo' cliccare (il genere: apre il Supervisore)
final class FrontText: FlippedView {
    var big = "" { didSet { if big != oldValue { needsDisplay = true; setAccessibilityLabel(big) } } }
    var small = "" { didSet { if small != oldValue { needsDisplay = true } } }
    var bigColor = Front.ivory, smallColor = Front.dim, right = false
    var onClick: (() -> Void)?
    override func draw(_ dirtyRect: NSRect) {
        let x = right ? bounds.width : 0
        Front.text(big, x, 12, Theme.font(16, .regular), bigColor, right ? .right : .left, maxWidth: bounds.width)
        Front.text(small, x, 32, Theme.font(11.5, .regular), smallColor, right ? .right : .left, maxWidth: bounds.width)
    }
    override func mouseUp(with e: NSEvent) { onClick?() }
    override func mouseDown(with e: NSEvent) {}
}

final class FrontPanel: FlippedView {
    let left = NeedleMeter("Sinistro"), right = NeedleMeter("Destro"), curve = FrontCurve(), dial = DialView()
    let dac = FrontKnob("DAC", tip: "Clic: l'elenco dei DAC famosi. Trascina su o giù per passare da uno all'altro.")
    let tone = FrontKnob("Tono", tip: "Dove punta il Consigliere: a sinistra più caldo, a destra più chiaro. Decide di nuovo dopo pochi secondi. Doppio clic: neutro.")
    let harm = FrontKnob("Armoniche", tip: "Quante armoniche aggiunge EQPec (calore). Se la muovi, il Supervisore te la lascia. Doppio clic: nessuna.")
    let scene = FrontKnob("Scena", tip: "Stereo più largo e profondo. Se la muovi, il Supervisore te la lascia. Doppio clic: spenta.")
    let outText = FrontText(), genre = FrontText()
    let pages: [(FrontKey, Int)] = [(FrontKey("Ascolto", tip: "Questa pagina"), 7), (FrontKey("Equalizzatore", tip: "Bande e filtri"), 0),
                                    (FrontKey("DAC", tip: "DAC famosi, armoniche, nastro"), 8), (FrontKey("Verifica", tip: "Misure, prima e dopo, test alla cieca"), 6)]
    let keyA = FrontKey("A", tip: "Prima impostazione"), keyB = FrontKey("B", tip: "Seconda impostazione")
    let keyOrig = FrontKey("Originale", tip: "Ascolta il brano senza EQPec, allo stesso volume"), keyOn = FrontKey("Acceso", tip: "Accende o spegne EQPec")
    var track = "" { didSet { if track != oldValue { needsDisplay = true } } }
    var status = "" { didSet { if status != oldValue { needsDisplay = true } } }
    var statusColor = Front.dim { didSet { if statusColor != oldValue { needsDisplay = true } } }
    var version = ""
    private var back: NSImage?
    private let mL = NSRect(x: 60, y: 82, width: 482, height: 206), mR = NSRect(x: 558, y: 82, width: 482, height: 206), cv = NSRect(x: 60, y: 308, width: 980, height: 120)

    func build(music: [NSButton]) {
        appearance = NSAppearance(named: .darkAqua)
        func put(_ v: NSView, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) { v.frame = NSRect(x: x, y: y, width: w, height: h); addSubview(v) }
        left.frame = mL; right.frame = mR; curve.frame = cv
        for v in [left, right, curve] as [NSView] { addSubview(v) }
        for (k, x) in [(dac, CGFloat(132)), (tone, 272), (harm, 828), (scene, 968)] { put(k, x - 66, 470, 132, 150) }
        put(dial, 450, 446, 200, 192)
        outText.right = true; outText.bigColor = Front.amber
        put(outText, 340, 528, 104, 44); put(genre, 656, 528, 108, 44)
        genre.toolTip = "Il genere deciso dal Supervisore. Clic: apre il Supervisore."
        var x: CGFloat = 58
        for ((k, _), w) in zip(pages, [CGFloat(115), 135, 95, 107]) { put(k, x, 648, w, 41); x += w + 4 }
        put(keyA, 638, 648, 53, 41); put(keyB, 695, 648, 53, 41); put(keyOrig, 752, 648, 115, 41); put(keyOn, 927, 648, 115, 41)
        keyOn.lamp = Front.green
        for (i, b) in music.enumerated() { put(b, 968 + CGFloat(i) * 24, 40, 24, 22) }
        toolTip = nil
    }
    override func mouseDown(with e: NSEvent) { window?.makeFirstResponder(nil); window?.performDrag(with: e) }   // si sposta la finestra dal vetro
    override func scrollWheel(with e: NSEvent) {}

    private func makeBack() -> NSImage {
        let b = bounds, wins = [mL, mR, cv], ver = version
        return Front.baked(b.size) {
            let W = b.width, H = b.height
            Front.fill(NSBezierPath(rect: b), NSGradient(colorsAndLocations: (Front.rgb(0.070, 0.074, 0.082), 0), (Front.rgb(0.038, 0.040, 0.046), 0.12), (Front.rgb(0.020, 0.021, 0.025), 1)), .zero, NSPoint(x: 0, y: H))
            let gl = NSBezierPath(); gl.move(to: NSPoint(x: 24, y: 0)); gl.line(to: NSPoint(x: 520, y: 0)); gl.line(to: NSPoint(x: 190, y: H)); gl.line(to: NSPoint(x: 24, y: H)); gl.close()
            Front.fill(gl, NSGradient(starting: Front.rgb(1, 1, 1, 0.030), ending: Front.rgb(1, 1, 1, 0.004)), NSPoint(x: 24, y: 0), NSPoint(x: 420, y: 300))
            // fianchi in alluminio spazzolato (sotto i pallini della finestra)
            for x0 in [CGFloat(0), W - 24] {
                let r = NSRect(x: x0, y: 28, width: 24, height: H - 28)
                Front.fill(NSBezierPath(rect: r), NSGradient(colorsAndLocations: (Front.rgb(0.20, 0.205, 0.21), 0), (Front.rgb(0.52, 0.525, 0.53), 0.18), (Front.rgb(0.38, 0.385, 0.39), 0.5), (Front.rgb(0.46, 0.465, 0.47), 0.85), (Front.rgb(0.13, 0.135, 0.14), 1)), NSPoint(x: x0, y: 0), NSPoint(x: x0 + 24, y: 0))
                var seed: UInt32 = 77
                var yy: CGFloat = 28
                while yy < H {
                    seed = seed &* 1664525 &+ 1013904223
                    (seed & 256 == 0 ? NSColor.white : NSColor.black).withAlphaComponent(0.035 * CGFloat(seed >> 24) / 255).setFill()
                    NSRect(x: x0, y: yy, width: 24, height: 0.5).fill(using: .sourceOver); yy += 0.5
                }
            }
            // cornici incassate
            for r in wins {
                let o = r.insetBy(dx: -5, dy: -5)
                Front.fill(NSBezierPath(roundedRect: o, xRadius: 9, yRadius: 9), NSGradient(starting: Front.rgb(0.005, 0.005, 0.007), ending: Front.rgb(0.16, 0.165, 0.175)), NSPoint(x: 0, y: o.minY), NSPoint(x: 0, y: o.maxY))
            }
            Front.text("EQPec", 58, 50, Front.engraved(25), Front.ivory, .left, kern: 3)
            Front.text(ver, 162, 54, Theme.font(10, .regular), Front.dim, .left)
        }
    }
    override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); back = nil }
    override func draw(_ dirtyRect: NSRect) {
        if back == nil { back = makeBack() }
        back?.draw(in: bounds, from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
        Front.text(track.isEmpty ? "Nessun brano" : track, 582, 51, Theme.font(13.5, .regular), Front.dim, maxWidth: 740)
        // la riga di stato resta sempre leggibile: qui arrivano anche gli avvisi
        Front.text(status, 550, 704, Theme.font(11.5, .regular), statusColor, maxWidth: 960)
    }
}

extension AppController {
    func buildFront(in host: NSView, _ W: CGFloat, _ H: CGFloat) {
        let f = frontPanel
        f.version = appVersion
        f.frame = NSRect(x: 0, y: 0, width: W, height: H)
        var music: [NSButton] = []
        for (t, sym, sel, tip) in [("⏮", "backward.fill", #selector(musicPrev), "Brano precedente"), ("⏯", "playpause.fill", #selector(musicPlayPause), "Play e pausa"), ("⏭", "forward.fill", #selector(musicNext), "Brano successivo")] {
            let b = NSButton(title: "", target: self, action: sel)
            b.isBordered = false; b.toolTip = tip
            if #available(macOS 11.0, *), let img = NSImage(systemSymbolName: sym, accessibilityDescription: tip) {
                b.image = img; b.imagePosition = .imageOnly; b.contentTintColor = Front.ivory
            } else { b.title = t }
            music.append(b)
        }
        f.build(music: music)
        host.addSubview(f)
        for (k, page) in f.pages { k.onClick = { [weak self] in self?.showTab(page) } }
        f.keyA.onClick = { [weak self] in self?.selectA(); self?.frontRefresh() }
        f.keyB.onClick = { [weak self] in self?.selectB(); self?.frontRefresh() }
        f.keyOrig.onClick = { [weak self] in self?.analysisPanel.onBypass?(); self?.frontRefresh() }   // stesso volume: confronto onesto
        f.keyOn.onClick = { [weak self] in self?.togglePower(); self?.frontRefresh() }
        f.genre.onClick = { [weak self] in self?.showSupervisor() }
        f.dial.toolTip = dial.toolTip
        f.dial.onChange = { [weak self] v in guard let self = self else { return }; self.dial.value = v; self.dial.onChange?(v) }
        // DAC: clic = elenco, trascinando si passa al successivo
        f.dac.onClick = { [weak self] in self?.frontDACMenu() }
        f.dac.onTurn = { [weak self] dv in
            guard let self = self else { return }
            self.frontAcc += dv
            let n = DACPanel.typeTitles.count, step = 0.10
            guard n > 0, abs(self.frontAcc) >= step else { return }
            let i = max(0, min(n - 1, self.d.integer(forKey: "dacType") + (self.frontAcc > 0 ? 1 : -1)))
            self.frontAcc = 0
            if i != self.d.integer(forKey: "dacType") { DACPanel.shared.choose(i); self.frontRefresh() }
        }
        f.tone.onTurn = { [weak self] dv in self?.frontTurn("advTone", dv, -2, 2, 0.5) { DACPanel.shared.chooseTone($0); self?.advRethink() } }
        f.tone.onReset = { [weak self] in DACPanel.shared.chooseTone(0); self?.advRethink(); self?.frontRefresh() }
        f.harm.onTurn = { [weak self] dv in self?.frontTurn("harmAmount", dv, 0, 4, 0.1) { DACPanel.shared.chooseHarm($0) } }
        f.harm.onReset = { [weak self] in DACPanel.shared.chooseHarm(0); self?.frontRefresh() }
        f.scene.onTurn = { [weak self] dv in self?.frontTurn("timScena", dv, 0, 4, 0.1) { DACPanel.shared.chooseScene($0) } }
        f.scene.onReset = { [weak self] in DACPanel.shared.chooseScene(0); self?.frontRefresh() }
        f.isHidden = curTab != 7
        frontRefresh()
    }
    /// valore di una manopola piccola come si vede: a zero se la sua funzione e' spenta
    func frontValue(_ key: String) -> Double {
        if key == "harmAmount" && d.integer(forKey: "harmType") == 0 { return 0 }
        if key == "timScena" && !d.bool(forKey: "timOn") { return 0 }
        return d.double(forKey: key)
    }
    /// gira di un pezzetto; gli scatti piccoli si sommano finche' non fanno un passo
    func frontTurn(_ key: String, _ dv: Double, _ lo: Double, _ hi: Double, _ step: Double, _ set: (Double) -> Void) {
        if key != frontKey { frontKey = key; frontAcc = 0 }
        frontAcc += dv * (hi - lo)
        let n = (frontAcc / step).rounded(.towardZero)
        guard n != 0 else { return }
        frontAcc -= n * step
        let old: Double = frontValue(key)
        let v: Double = max(lo, min(hi, ((old + n * step) / step).rounded() * step))
        if abs(v - old) > step * 0.4 { set(v); frontRefresh() }
    }
    /// il Consigliere ripensa ai filtri fra pochi secondi (tono cambiato a mano)
    func advRethink() { advLockTargets = nil; advLockAt = Date(timeIntervalSinceNow: -22) }
    func frontDACMenu() {
        let m = NSMenu(), now = d.integer(forKey: "dacType")
        for (i, t) in DACPanel.typeTitles.enumerated() {
            let it = NSMenuItem(title: t, action: #selector(frontDACPicked(_:)), keyEquivalent: "")
            it.target = self; it.tag = i; it.state = i == now ? .on : .off
            m.addItem(it)
        }
        m.popUp(positioning: m.item(withTag: now), at: NSPoint(x: 10, y: 60), in: frontPanel.dac)
    }
    @objc func frontDACPicked(_ i: NSMenuItem) { DACPanel.shared.choose(i.tag); frontRefresh() }

    /// 20 volte al secondo: lancette, curva, livello vero
    func frontFast(_ pk: [Float]) {
        let f = frontPanel
        guard !f.isHidden else { return }
        f.left.feed(pk.count > 2 ? pk[2] : 0); f.right.feed(pk.count > 3 ? pk[3] : 0)
        f.dial.live = dial.live
        if f.curve.spectrum != spec { f.curve.spectrum = spec }
    }
    /// due volte al secondo, e subito dopo ogni comando
    func frontRefresh() {
        let f = frontPanel
        guard !f.isHidden else { return }
        if f.dial.value != cur.level { f.dial.value = cur.level }
        f.curve.response = graph.response; f.curve.dimmed = bypass || !powered
        f.track = nowPlaying
        for (k, page) in f.pages { k.on = page == 7 }
        f.keyA.on = active == 0; f.keyB.on = active == 1; f.keyOrig.on = bypass
        f.keyOn.on = powered; f.keyOn.title = powered ? "Acceso" : "Spento"
        // uscita vera
        var ot = "spento"
        if bypass { ot = "originale" } else if powered { ot = "esce " + Front.num(dial.live ?? cur.level) }
        f.outText.big = ot
        f.outText.small = "Livello, dB"
        // Supervisore
        var g = "Supervisore", s = "spento", tip = "Il Supervisore è spento: le regolazioni restano come le hai messe tu. Clic: apre il Supervisore."
        if sup.on {
            let left = 30 - Int(Date().timeIntervalSince(supDecidedAt))
            g = "In ascolto"; s = "Supervisore"
            if supScene >= 0 {
                let full = Advisor.sceneNames[max(0, min(Advisor.sceneNames.count - 1, supScene))]
                g = full.components(separatedBy: " / ").first ?? full
                if left <= 0 { tip = full + ". " + Supervisor.plan(supScene).why + ". Resta fermo fino al prossimo brano. Clic: apre il Supervisore." }
            }
            if left > 0 && audio.running && !bypass { s = "decide fra \(left) s" }
        }
        f.genre.big = g; f.genre.small = s
        if f.genre.toolTip != tip { f.genre.toolTip = tip }
        // manopole piccole
        let n = max(1, DACPanel.typeTitles.count - 1), dt = d.integer(forKey: "dacType")
        f.dac.frac = Double(dt) / Double(n)
        var dn = "spento"
        if DACPanel.shared.dacOn {
            if let m = DACPanel.shared.model { dn = m.name.components(separatedBy: " (").first ?? m.name }
            else if dt > 0 { dn = DACPanel.typeTitles[min(dt, n)].components(separatedBy: " (").first ?? "" }
            else { dn = sup.on ? "lo sceglie lui" : "su misura" }
        }
        f.dac.text = dn
        let t = d.double(forKey: "advTone")
        f.tone.frac = (t + 2) / 4
        var tt = "neutro"
        if t != 0 {
            let much: String = abs(t) < 1 ? "un po' più " : (abs(t) < 2 ? "più " : "molto più ")
            tt = much + (t < 0 ? "caldo" : "chiaro")
        }
        f.tone.text = tt
        let h = frontValue("harmAmount"), ht = max(0, min(3, d.integer(forKey: "harmType")))
        f.harm.frac = h / 4
        f.harm.text = h < 0.05 ? "spente" : ["", "pari ", "dispari ", "miste "][ht] + Front.num(h)
        let sc = frontValue("timScena")
        f.scene.frac = sc / 4; f.scene.text = sc < 0.05 ? "spenta" : Front.num(sc)
        // stato
        f.status = statusLabel.stringValue
        let c = statusDot.textColor
        f.statusColor = c == Theme.red ? Front.red : c == Theme.amber ? Front.amber : Front.dim
        if !audio.running { f.left.feed(0); f.right.feed(0) }
    }
}
