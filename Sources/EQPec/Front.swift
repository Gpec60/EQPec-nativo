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

/// Strumento a due lancette: picchi di un canale in dB sotto il massimo (0 = fondo scala). Nera = uscita, blu = ingresso
final class NeedleMeter: FlippedView {
    private let name: String
    private var pos = 0.0, drawn = -1.0
    private var posIn = 0.0, drawnIn = -1.0, holdIn = 0.0, holdOut = 0.0, count = 0, tIn = "IN  −∞", tOut = "OUT  −∞", hot = false
    private var face: NSImage?
    init(_ n: String) {
        name = n; super.init(frame: .zero)
        setAccessibilityElement(true); setAccessibilityRole(.levelIndicator); setAccessibilityLabel("Livello in uscita, canale " + n.lowercased())
        toolTip = "Canale " + n.lowercased() + ". Lancetta blu: IN, il brano prima di EQPec. Lancetta nera: OUT, dopo EQPec. I picchi, in dB sotto il massimo: lo 0 è il limite."
    }
    required init?(coder: NSCoder) { fatalError() }
    /// ogni 50 ms: la lancetta sale svelta e scende piano
    func feed(_ input: Float, _ output: Float) {
        func move(_ p: Double, _ peak: Float) -> Double {
            let db: Double = peak > 0.00001 ? 20 * log10(Double(peak)) : -100
            let t = NeedleMeter.frac(db)
            return p + (t - p) * (t > p ? 0.45 : 0.15)
        }
        pos = move(pos, output); posIn = move(posIn, input)
        holdIn = max(Double(input), holdIn * 0.985); holdOut = max(Double(output), holdOut * 0.985)
        count += 1
        if count % 6 == 0 {   // le cifre cambiano piu' piano delle lancette, per poterle leggere
            let a = "IN  " + NeedleMeter.dbText(holdIn), b = "OUT  " + NeedleMeter.dbText(holdOut)
            if a != tIn || b != tOut { tIn = a; tOut = b; hot = holdIn > 1.0006; needsDisplay = true }
        }
        if abs(pos - drawn) > 0.0015 || abs(posIn - drawnIn) > 0.0015 { needsDisplay = true }
    }
    private static func dbText(_ v: Double) -> String {
        if v < 0.0001 { return "−∞" }
        let db = 20 * log10(v)
        return (db > 0.05 ? "+" : "") + Front.num(db)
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
            Front.text(nm.uppercased(), 20, b.height - 40, Front.engraved(12.5), ink, .left, kern: 1.5)
            Front.text("dB", b.width - 20, b.height - 40, Front.engraved(12.5), ink, .right)
            NSGraphicsContext.restoreGraphicsState()
        }
    }
    override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); face = nil }
    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 10 else { return }
        if face == nil { face = makeFace() }
        drawn = pos; drawnIn = posIn
        let b = bounds
        face?.draw(in: b, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: b, xRadius: 5, yRadius: 5).addClip()
        let o = pivot, a = angle(pos), R = radius
        let inkBlue = Front.rgb(0.10, 0.25, 0.58)
        let pi = NSBezierPath(); pi.move(to: o); pi.line(to: NeedleMeter.at(o, angle(posIn), R + 6)); pi.lineWidth = 1.4
        inkBlue.withAlphaComponent(0.85).setStroke(); pi.stroke()
        func needle(_ off: CGFloat, _ w: CGFloat, _ c: NSColor) {
            let c0 = NSPoint(x: o.x + off, y: o.y + off)
            let p = NSBezierPath(); p.move(to: c0); p.line(to: NeedleMeter.at(c0, a, R + 10)); p.lineWidth = w; c.setStroke(); p.stroke()
        }
        needle(5, 3, NSColor.black.withAlphaComponent(0.14)); needle(3, 2, NSColor.black.withAlphaComponent(0.12))
        needle(0, 1.5, Front.rgb(0.06, 0.05, 0.05))
        Front.rgb(0.05, 0.05, 0.055).setFill()
        NSBezierPath(ovalIn: NSRect(x: o.x - 46, y: b.height + 16 - 46, width: 92, height: 92)).fill()
        Front.text(tIn, 20, b.height - 19, Theme.font(14, .medium), hot ? Front.rgb(0.55, 0.13, 0.09) : inkBlue, .left)
        Front.text(tOut, b.width - 20, b.height - 19, Theme.font(14, .medium), Front.rgb(0.10, 0.085, 0.07), .right)
        // vetro: un riflesso e l'ombra della cornice
        let g = NSBezierPath(); g.move(to: .zero); g.line(to: NSPoint(x: b.width * 0.62, y: 0)); g.line(to: NSPoint(x: b.width * 0.40, y: b.height)); g.line(to: NSPoint(x: 0, y: b.height)); g.close()
        Front.fill(g, NSGradient(starting: Front.rgb(1, 1, 1, 0.13), ending: Front.rgb(1, 1, 1, 0.01)), .zero, NSPoint(x: b.width * 0.4, y: b.height))
        Front.fill(NSBezierPath(rect: NSRect(x: 0, y: 0, width: b.width, height: 9)), NSGradient(starting: Front.rgb(0, 0, 0, 0.55), ending: Front.rgb(0, 0, 0, 0)), .zero, NSPoint(x: 0, y: 9))
        NSGraphicsContext.restoreGraphicsState()
    }
}

/// 0.22.1 le funzioni che si possono mettere sulle quattro manopole piccole
struct FrontFn {
    let key: String, title: String, lo: Double, hi: Double, step: Double, off: String, tip: String
    static let start = ["dac", "advTone", "harmAmount", "timScena"]
    static let all: [FrontFn] = {
        var a: [FrontFn] = []
        func add(_ k: String, _ t: String, _ lo: Double, _ hi: Double, _ st: Double, _ off: String, _ tip: String) { a.append(FrontFn(key: k, title: t, lo: lo, hi: hi, step: st, off: off, tip: tip)) }
        add("dac", "DAC", 0, 1, 1, "spento", "Clic: l'elenco dei DAC famosi. Trascina su o giù per passare da uno all'altro.")
        add("advTone", "Tono", -2, 2, 0.5, "neutro", "Dove punta il Consigliere: a sinistra più caldo, a destra più chiaro. Doppio clic: neutro.")
        add("harmAmount", "Armoniche", 0, 4, 0.1, "spente", "Quante armoniche aggiunge EQPec (calore). Doppio clic: nessuna.")
        add("timScena", "Scena", 0, 4, 0.1, "spenta", "Stereo più largo e profondo. Doppio clic: spenta.")
        add("timColore", "Colore", 0, 4, 0.1, "spento", "Timbro: un po' di calore sui medi. Doppio clic: spento.")
        add("timAttacco", "Attacco", 0, 4, 0.1, "spento", "Timbro: colpi più netti. Aggiunge un po' di distorsione. Doppio clic: spento.")
        add("timAria", "Aria", 0, 4, 0.1, "spenta", "Timbro: più respiro negli alti. Doppio clic: spenta.")
        add("tapeDrive", "Nastro", 0, 4, 0.1, "spento", "Saturazione del nastro magnetico. Doppio clic: spento.")
        add("baxBass", "Bassi", -12, 12, 0.5, "0 dB", "Toni bassi (Baxandall), in dB. Doppio clic: 0.")
        add("baxTreble", "Alti", -12, 12, 0.5, "0 dB", "Toni alti (Baxandall), in dB. Doppio clic: 0.")
        add("pal0", "Profondità", -12, 12, 0.5, "0 dB", "Palette, 22 Hz. Doppio clic: 0.")
        add("pal1", "Corpo", -9, 9, 0.5, "0 dB", "Palette, 120 Hz. Doppio clic: 0.")
        add("pal2", "Calore", -6, 6, 0.5, "0 dB", "Palette, 500 Hz. Doppio clic: 0.")
        add("pal3", "Presenza", -6, 6, 0.5, "0 dB", "Palette, 2,5 kHz. Doppio clic: 0.")
        add("pal4", "Definizione", -9, 9, 0.5, "0 dB", "Palette, 6 kHz. Doppio clic: 0.")
        add("pal5", "Aria 18k", -12, 12, 0.5, "0 dB", "Palette, 18 kHz. Doppio clic: 0.")
        add("volume", "Volume", 0, 1, 0.01, "muto", "Il volume del Mac.")
        return a
    }()
    static func of(_ k: String) -> FrontFn { all.first { $0.key == k } ?? all[0] }
}

/// Manopola piccola in metallo: si trascina su e giu', si gira con due dita, doppio clic = valore di partenza
final class FrontKnob: FlippedView {
    private(set) var name: String
    /// 0.22.1 che cosa comanda (chiave di FrontFn); clic sul nome, o tasto destro: si sceglie un'altra funzione
    var fn = ""
    var onName: (() -> Void)?
    func assign(_ f: FrontFn) {
        fn = f.key; name = f.title; toolTip = f.tip + " Clic sul nome, o tasto destro: scegli un'altra funzione."
        setAccessibilityLabel(f.title); needsDisplay = true
    }
    var frac = 0.0 { didSet { if abs(frac - oldValue) > 0.0005 { needsDisplay = true } } }
    var text = "" { didSet { if text != oldValue { needsDisplay = true; setAccessibilityValue(text) } } }
    var onTurn: ((Double) -> Void)?      // di quanto si e' girata (1 = tutta la corsa)
    var onClick: (() -> Void)?, onReset: (() -> Void)?
    private(set) var turning = false
    private var lastY: CGFloat = 0, moved: CGFloat = 0, metal: NSImage?
    init() {
        name = ""; super.init(frame: .zero)
        setAccessibilityElement(true); setAccessibilityRole(.slider)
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
        let tr = NSBezierPath(); tr.move(to: NSPoint(x: c.x - 3.5, y: 19)); tr.line(to: NSPoint(x: c.x + 3.5, y: 19)); tr.line(to: NSPoint(x: c.x, y: 23)); tr.close()
        Front.dim.withAlphaComponent(0.7).setFill(); tr.fill()   // qui si apre l'elenco delle funzioni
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
        onText = convert(e.locationInWindow, from: nil).y < 26
        if onText { onName?(); return }
        if e.clickCount == 2, let f = onReset { f(); return }
        turning = true; moved = 0; lastY = e.locationInWindow.y
    }
    private var onText = false
    override func rightMouseDown(with e: NSEvent) { onName?() }
    override func mouseDragged(with e: NSEvent) {
        if onText { return }
        let dy = e.locationInWindow.y - lastY; lastY = e.locationInWindow.y
        moved += abs(dy)
        if moved > 3 { onTurn?(Double(dy) / 160) }
    }
    override func mouseUp(with e: NSEvent) { if onText { onText = false; return }; turning = false; if moved <= 3 { onClick?() } }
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

/// Tasto rotondo del player
final class PlayKey: FlippedView {
    enum Kind { case disc, prev, play, next }
    private let kind: Kind
    var playing = false { didSet { if playing != oldValue { needsDisplay = true } } }
    var onClick: (() -> Void)?
    private var down = false { didSet { needsDisplay = true } }
    init(_ k: Kind, tip: String) {
        kind = k; super.init(frame: .zero); toolTip = tip
        setAccessibilityElement(true); setAccessibilityRole(.button); setAccessibilityLabel(tip)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        let c = NSPoint(x: bounds.midX, y: bounds.midY), r = min(bounds.width, bounds.height) / 2 - 1
        func disc(_ q: CGFloat) -> NSBezierPath { NSBezierPath(ovalIn: NSRect(x: c.x - q, y: c.y - q, width: 2 * q, height: 2 * q)) }
        NSColor.black.setFill(); disc(r).fill()
        Front.fill(disc(r - 1), NSGradient(starting: Front.rgb(0.34, 0.35, 0.37), ending: Front.rgb(0.09, 0.095, 0.105)), NSPoint(x: 0, y: c.y - r), NSPoint(x: 0, y: c.y + r))
        let a = down ? 0.07 : 0.155, z = down ? 0.12 : 0.075
        Front.fill(disc(r - 2.2), NSGradient(starting: Front.rgb(a, a * 1.03, a * 1.1), ending: Front.rgb(z, z * 1.03, z * 1.1)), NSPoint(x: 0, y: c.y - r), NSPoint(x: 0, y: c.y + r))
        let s = r * 0.40
        (kind == .play && playing ? Front.blue : Front.ivory).setFill()
        func tri(_ x: CGFloat, _ w: CGFloat, _ dir: CGFloat) {   // punta a x + w * dir
            let p = NSBezierPath(); p.move(to: NSPoint(x: x + w * dir, y: c.y)); p.line(to: NSPoint(x: x, y: c.y - s)); p.line(to: NSPoint(x: x, y: c.y + s)); p.close(); p.fill()
        }
        func bar(_ x: CGFloat, _ w: CGFloat) { NSBezierPath(rect: NSRect(x: x, y: c.y - s, width: w, height: 2 * s)).fill() }
        switch kind {
        case .play:
            if playing { bar(c.x - s * 0.80, s * 0.55); bar(c.x + s * 0.25, s * 0.55) } else { tri(c.x - s * 0.62, s * 1.65, 1) }
        case .next: tri(c.x - s * 1.05, s * 1.05, 1); tri(c.x, s * 1.05, 1)
        case .prev: tri(c.x, s * 1.05, -1); tri(c.x + s * 1.05, s * 1.05, -1)
        case .disc: bar(c.x - s * 0.85, s * 0.28); tri(c.x + s * 0.75, s * 1.25, -1)
        }
    }
    override func mouseDown(with e: NSEvent) { down = true }
    override func mouseDragged(with e: NSEvent) { down = bounds.contains(convert(e.locationInWindow, from: nil)) }
    override func mouseUp(with e: NSEvent) { let hit = down; down = false; if hit { onClick?() } }
    override func accessibilityPerformPress() -> Bool { onClick?(); return true }
}

/// Titolo, artista e barra del tempo: un clic sulla barra va in quel punto del brano
final class FrontTrack: FlippedView {
    var title = "" { didSet { if title != oldValue { needsDisplay = true } } }
    var artist = "" { didSet { if artist != oldValue { needsDisplay = true } } }
    var pos = 0 { didSet { if pos != oldValue { needsDisplay = true } } }
    var len = 0 { didSet { if len != oldValue { needsDisplay = true } } }
    var onSeek: ((Int) -> Void)?, onText: (() -> Void)?
    private var bar: NSRect { NSRect(x: 44, y: 51, width: bounds.width - 88, height: 3) }
    private static func time(_ s: Int) -> String { String(format: "%d:%02d", s / 60, s % 60) }
    override func draw(_ dirtyRect: NSRect) {
        Front.text(title, 0, 12, Theme.font(20, .regular), Front.ivory, .left, maxWidth: bounds.width)
        Front.text(artist, 0, 34, Theme.font(13.5, .regular), Front.dim, .left, maxWidth: bounds.width)
        guard len > 0 else { return }
        let b = bar, f = CGFloat(max(0, min(1, Double(pos) / Double(len))))
        Front.text(FrontTrack.time(pos), 0, b.midY, Theme.font(11.5, .regular), Front.dim, .left)
        Front.text(FrontTrack.time(len), bounds.width, b.midY, Theme.font(11.5, .regular), Front.dim, .right)
        Front.rgb(0.20, 0.21, 0.23).setFill(); NSBezierPath(roundedRect: b, xRadius: 1.5, yRadius: 1.5).fill()
        Front.blue.setFill(); NSBezierPath(roundedRect: NSRect(x: b.minX, y: b.minY, width: b.width * f, height: b.height), xRadius: 1.5, yRadius: 1.5).fill()
        NSBezierPath(ovalIn: NSRect(x: b.minX + b.width * f - 4, y: b.midY - 4, width: 8, height: 8)).fill()
    }
    override func mouseDown(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        if len > 0 && p.y > 43 {
            let f = Double(max(0, min(1, (p.x - bar.minX) / bar.width)))
            pos = Int(f * Double(len)); onSeek?(pos)
        } else if let t = onText, p.y <= 43 { t() } else { super.mouseDown(with: e) }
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
    let knobs = [FrontKnob(), FrontKnob(), FrontKnob(), FrontKnob()]
    let outText = FrontText(), genre = FrontText()
    let pages: [(FrontKey, Int)] = [(FrontKey("Ascolto", tip: "Questa pagina"), 7), (FrontKey("Equalizzatore", tip: "Bande e filtri"), 0),
                                    (FrontKey("DAC", tip: "DAC famosi, armoniche, nastro"), 8), (FrontKey("Verifica", tip: "Misure, prima e dopo, test alla cieca"), 6)]
    let keyA = FrontKey("A", tip: "Prima impostazione"), keyB = FrontKey("B", tip: "Seconda impostazione")
    let keyOrig = FrontKey("Originale", tip: "Ascolta il brano senza EQPec, allo stesso volume"), keyOn = FrontKey("Acceso", tip: "Accende o spegne EQPec")
    let track = FrontTrack()
    let kDisc = PlayKey(.disc, tip: "Dal primo brano del disco"), kPrev = PlayKey(.prev, tip: "Brano precedente")
    let kPlay = PlayKey(.play, tip: "Play e pausa"), kNext = PlayKey(.next, tip: "Brano successivo")
    var status = "" { didSet { if status != oldValue { needsDisplay = true } } }
    var statusColor = Front.dim { didSet { if statusColor != oldValue { needsDisplay = true } } }
    var version = ""
    private var back: NSImage?
    private let mL = NSRect(x: 60, y: 108, width: 482, height: 188), mR = NSRect(x: 558, y: 108, width: 482, height: 188), cv = NSRect(x: 60, y: 314, width: 980, height: 118)

    func build() {
        appearance = NSAppearance(named: .darkAqua)
        func put(_ v: NSView, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) { v.frame = NSRect(x: x, y: y, width: w, height: h); addSubview(v) }
        left.frame = mL; right.frame = mR; curve.frame = cv
        for v in [left, right, curve] as [NSView] { addSubview(v) }
        for (k, x) in zip(knobs, [CGFloat(132), 272, 828, 968]) { put(k, x - 66, 470, 132, 150) }
        put(dial, 450, 446, 200, 192)
        outText.right = true; outText.bigColor = Front.amber
        put(outText, 340, 528, 104, 44); put(genre, 656, 528, 108, 44)
        genre.toolTip = "Il genere deciso dal Supervisore. Clic: apre il Supervisore."
        var x: CGFloat = 58
        for ((k, _), w) in zip(pages, [CGFloat(115), 135, 95, 107]) { put(k, x, 648, w, 41); x += w + 4 }
        put(keyA, 638, 648, 53, 41); put(keyB, 695, 648, 53, 41); put(keyOrig, 752, 648, 115, 41); put(keyOn, 927, 648, 115, 41)
        keyOn.lamp = Front.green
        put(track, 256, 32, 566, 64)
        put(kDisc, 838, 43, 42, 42); put(kPrev, 886, 43, 42, 42); put(kPlay, 934, 36, 56, 56); put(kNext, 996, 43, 42, 42)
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
            Front.text("EQPec", 58, 60, Front.engraved(25), Front.ivory, .left, kern: 3)
            Front.text(ver, 60, 84, Theme.font(10, .regular), Front.dim, .left)
        }
    }
    override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); back = nil }
    override func draw(_ dirtyRect: NSRect) {
        if back == nil { back = makeBack() }
        back?.draw(in: bounds, from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
        // la riga di stato resta sempre leggibile: qui arrivano anche gli avvisi
        Front.text(status, 550, 704, Theme.font(11.5, .regular), statusColor, maxWidth: 960)
    }
}

extension AppController {
    func buildFront(in host: NSView, _ W: CGFloat, _ H: CGFloat) {
        let f = frontPanel
        f.version = appVersion
        f.frame = NSRect(x: 0, y: 0, width: W, height: H)
        f.build()
        f.kDisc.onClick = { [weak self] in self?.musicAlbumStart() }
        f.kPrev.onClick = { [weak self] in self?.musicPrev() }
        f.kPlay.onClick = { [weak self] in self?.musicPlayPause() }
        f.kNext.onClick = { [weak self] in self?.musicNext() }
        f.track.onSeek = { [weak self] s in self?.musicCommand("set player position to \(s)") }
        host.addSubview(f)
        for (k, page) in f.pages { k.onClick = { [weak self] in self?.showTab(page) } }
        f.keyA.onClick = { [weak self] in self?.selectA(); self?.frontRefresh() }
        f.keyB.onClick = { [weak self] in self?.selectB(); self?.frontRefresh() }
        f.keyOrig.onClick = { [weak self] in self?.analysisPanel.onBypass?(); self?.frontRefresh() }   // stesso volume: confronto onesto
        f.keyOn.onClick = { [weak self] in self?.togglePower(); self?.frontRefresh() }
        f.genre.onClick = { [weak self] in self?.showSupervisor() }
        f.dial.toolTip = dial.toolTip
        f.dial.onChange = { [weak self] v in guard let self = self else { return }; self.dial.value = v; self.dial.onChange?(v) }
        var saved: [String] = (d.array(forKey: "frontKnobs") as? [String]) ?? FrontFn.start
        if saved.count != 4 || Set(saved).count != 4 { saved = FrontFn.start }
        for (i, k) in f.knobs.enumerated() {
            k.assign(FrontFn.of(saved[i]))
            k.onName = { [weak self] in self?.frontFnMenu(i) }
            k.onClick = { [weak self] in self?.frontKnobClick(i) }
            k.onTurn = { [weak self] dv in self?.frontKnobTurn(i, dv) }
            k.onReset = { [weak self] in self?.frontKnobReset(i) }
        }
        f.isHidden = curTab != 7
        frontRefresh()
    }
    // ---- 0.22.1 manopole a scelta ----
    func frontFnMenu(_ i: Int) {
        let m = NSMenu(), now = frontPanel.knobs[i].fn
        for (n, x) in FrontFn.all.enumerated() {
            if n == 4 || n == 8 || n == 10 || n == 16 { m.addItem(.separator()) }
            let it = NSMenuItem(title: x.title, action: #selector(frontFnPicked(_:)), keyEquivalent: "")
            it.target = self; it.tag = i * 100 + n; it.state = x.key == now ? .on : .off; it.toolTip = x.tip
            m.addItem(it)
        }
        m.popUp(positioning: nil, at: NSPoint(x: 20, y: 28), in: frontPanel.knobs[i])
    }
    @objc func frontFnPicked(_ it: NSMenuItem) {
        let i = it.tag / 100, want = FrontFn.all[it.tag % 100], ks = frontPanel.knobs
        let old = ks[i].fn
        if let o = ks.firstIndex(where: { $0.fn == want.key }), o != i { ks[o].assign(FrontFn.of(old)) }   // gia' su un'altra manopola: si scambiano
        ks[i].assign(want)
        d.set(ks.map { $0.fn }, forKey: "frontKnobs")
        frontRefresh()   // cambia solo cosa comanda la manopola: il suono resta com'e'
    }
    func frontKnobClick(_ i: Int) { if frontPanel.knobs[i].fn == "dac" { frontDACMenu(i) } }
    func frontKnobReset(_ i: Int) {
        let k = frontPanel.knobs[i].fn
        if k == "dac" || k == "volume" { return }
        frontSet(k, 0); frontRefresh()
    }
    func frontKnobTurn(_ i: Int, _ dv: Double) {
        let x = FrontFn.of(frontPanel.knobs[i].fn)
        if x.key != "dac" { frontTurn(x.key, dv, x.lo, x.hi, x.step) { self.frontSet(x.key, $0) }; return }
        if frontKey != "dac" { frontKey = "dac"; frontAcc = 0 }
        frontAcc += dv
        let n = DACPanel.typeTitles.count, now = d.integer(forKey: "dacType")
        guard n > 0, abs(frontAcc) >= 0.10 else { return }
        let to = max(0, min(n - 1, now + (frontAcc > 0 ? 1 : -1)))
        frontAcc = 0
        if to != now { DACPanel.shared.choose(to); frontRefresh() }
    }
    func frontSet(_ key: String, _ v: Double) {
        switch key {
        case "advTone": DACPanel.shared.chooseTone(v); advRethink()
        case "volume": volSlider.doubleValue = v; volumeMoved(volSlider)
        default: DACPanel.shared.chooseSlider(key, v)
        }
    }
    /// testo e posizione di una manopola
    func frontShow(_ k: FrontKnob) {
        let x = FrontFn.of(k.fn)
        if x.key == "dac" {
            let n = max(1, DACPanel.typeTitles.count - 1), dt = d.integer(forKey: "dacType")
            var dn = "spento"
            if DACPanel.shared.dacOn {
                if let m = DACPanel.shared.model { dn = m.name.components(separatedBy: " (").first ?? m.name }
                else if dt > 0 { dn = DACPanel.typeTitles[min(dt, n)].components(separatedBy: " (").first ?? "" }
                else { dn = sup.on ? "lo sceglie lui" : "su misura" }
            }
            k.frac = Double(dt) / Double(n); k.text = dn
            return
        }
        let v = frontValue(x.key)
        k.frac = (v - x.lo) / (x.hi - x.lo)
        var t = Front.num(v)
        if x.key == "volume" { t = v < 0.005 ? x.off : "\(Int((v * 100).rounded()))%" }
        else if abs(v) < 0.05 { t = x.off }
        else if x.key == "advTone" {
            let much: String = abs(v) < 1 ? "un po' più " : (abs(v) < 2 ? "più " : "molto più ")
            t = much + (v < 0 ? "caldo" : "chiaro")
        } else if x.key == "harmAmount" {
            let kinds = ["", "pari ", "dispari ", "miste "]
            t = kinds[max(0, min(3, d.integer(forKey: "harmType")))] + t
        } else if x.lo < 0 { t = (v > 0 ? "+" : "") + t + " dB" }
        k.text = t
    }
    /// valore di una manopola piccola come si vede: a zero se la sua funzione e' spenta
    func frontValue(_ key: String) -> Double {
        if key == "volume" { return volSlider.doubleValue }
        if key == "harmAmount" && d.integer(forKey: "harmType") == 0 { return 0 }
        if key.hasPrefix("tim") && !d.bool(forKey: "timOn") { return 0 }
        if key == "tapeDrive" && !d.bool(forKey: "tapeOn") { return 0 }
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
    func frontDACMenu(_ i: Int) {
        let m = NSMenu(), now = d.integer(forKey: "dacType")
        for (i, t) in DACPanel.typeTitles.enumerated() {
            let it = NSMenuItem(title: t, action: #selector(frontDACPicked(_:)), keyEquivalent: "")
            it.target = self; it.tag = i; it.state = i == now ? .on : .off
            m.addItem(it)
        }
        m.popUp(positioning: m.item(withTag: now), at: NSPoint(x: 10, y: 60), in: frontPanel.knobs[i])
    }
    @objc func frontDACPicked(_ i: NSMenuItem) { DACPanel.shared.choose(i.tag); frontRefresh() }

    /// 20 volte al secondo: lancette, curva, livello vero
    func frontFast(_ pk: [Float]) {
        let f = frontPanel
        guard !f.isHidden else { return }
        if pk.count >= 4 { f.left.feed(pk[0], pk[2]); f.right.feed(pk[1], pk[3]) }
        f.dial.live = dial.live
        if f.curve.spectrum != spec { f.curve.spectrum = spec }
    }
    /// due volte al secondo, e subito dopo ogni comando
    func frontRefresh() {
        let f = frontPanel
        guard !f.isHidden else { return }
        if f.dial.value != cur.level { f.dial.value = cur.level }
        f.curve.response = graph.response; f.curve.dimmed = bypass || !powered
        let np = nowPlaying.components(separatedBy: "  —  ")
        var t1 = np[0], t2 = np.count > 1 ? np[1] : ""
        if !nowPlaying.isEmpty && !lastAlbum.isEmpty { t2 += (t2.isEmpty ? "" : "  ·  ") + lastAlbum }
        let denied = musicErr && musicErrCode == -1743
        if nowPlaying.isEmpty {
            let sound = audio.running && outPeakHold > 0.003   // suona qualcosa che non viene da Musica: un video, il browser
            t1 = sound ? "Audio del Mac" : "Nessun brano"
            t2 = denied ? "Per vedere i titoli di Musica serve il permesso Automazione: clicca qui" : (sound ? "un video, il browser o un'altra app" : "")
        }
        f.track.title = t1; f.track.artist = t2; f.track.pos = trackPos; f.track.len = trackLen
        f.track.onText = nil
        if denied {
            f.track.onText = {
                if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") { NSWorkspace.shared.open(u) }
            }
        }
        f.kPlay.playing = !nowPlaying.isEmpty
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
        for k in f.knobs { frontShow(k) }
        // stato
        f.status = statusLabel.stringValue
        let c = statusDot.textColor
        f.statusColor = c == Theme.red ? Front.red : c == Theme.amber ? Front.amber : Front.dim
    }
}
