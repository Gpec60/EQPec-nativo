// 0.22.0 Frontale: la scheda Ascolto come il pannello di un amplificatore. Vetro nero, due strumenti a lancetta,
// la manopola blu del Livello, quattro manopole piccole (DAC, Tono, Armoniche, Scena), la curva e i tasti. Disegno nostro.
import AppKit
import EQCore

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
    /// 0.30.2 scritte dorate dei nomi antichi: chiare in alto, piu' scure in basso, come un'incisione. Le immagini si tengono, non si rifanno a ogni giro
    private static var goldKept: [String: NSImage] = [:]
    static func gold(_ s: String, _ x: CGFloat, _ y: CGFloat, _ font: NSFont, _ align: NSTextAlignment = .center, kern: CGFloat = 0, strong: Bool = true, maxWidth: CGFloat = 2000) {
        let ps = NSMutableParagraphStyle(); ps.lineBreakMode = .byTruncatingTail
        let str = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: NSColor.white, .kern: kern, .paragraphStyle: ps])
        let sz = str.size(), w = min(maxWidth, ceil(sz.width) + 2), h = ceil(sz.height)
        guard w > 1, h > 1 else { return }
        let key = "\(s)|\(font.fontName)|\(font.pointSize)|\(kern)|\(strong)|\(Int(w))"
        var img = goldKept[key]
        if img == nil {
            let made = Front.baked(NSSize(width: w, height: h)) {
                str.draw(in: NSRect(x: 0, y: 0, width: w, height: h))
                var yy: CGFloat = 0
                while yy < h {
                    let t = Double(max(0, min(1, (yy / h - 0.2) / 0.6)))
                    let k = strong ? 1.0 : 0.72
                    Front.rgb((0.99 - 0.21 * t) * k, (0.89 - 0.30 * t) * k, (0.62 - 0.36 * t) * k).setFill()
                    NSRect(x: 0, y: yy, width: w, height: 0.5).fill(using: .sourceAtop)
                    yy += 0.5
                }
            }
            if goldKept.count > 200 { goldKept = [:] }
            goldKept[key] = made; img = made
        }
        var px = x
        if align == .center { px -= w / 2 } else if align == .right { px -= w }
        img?.draw(in: NSRect(x: px, y: y - sz.height / 2, width: w, height: h), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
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
    /// finestra incassata nel vetro (grafici e strumenti)
    static func window(_ b: NSRect) {
        fill(NSBezierPath(roundedRect: b, xRadius: 9, yRadius: 9), NSGradient(starting: rgb(0.005, 0.005, 0.007), ending: rgb(0.16, 0.165, 0.175)), NSPoint(x: 0, y: b.minY), NSPoint(x: 0, y: b.maxY))
        Theme.panel.setFill(); NSBezierPath(roundedRect: b.insetBy(dx: 3, dy: 3), xRadius: 6, yRadius: 6).fill()
    }
    static func glass(_ b: NSRect, _ wins: [NSRect], _ ver: String) -> NSImage {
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
            if Antichi.on { Front.gold("Tales", 58, 60, Front.engraved(27), .left, kern: 3) } else { Front.text("EQPec", 58, 60, Front.engraved(25), Front.ivory, .left, kern: 3) }
            Front.text(Antichi.on ? "EQPec " + ver : ver, 60, 84, Theme.font(10, .regular), Front.dim, .left)
        }
    }
    static func num(_ v: Double) -> String { (abs(v) < 0.05 ? "0,0" : String(format: "%.1f", v)).replacingOccurrences(of: "-", with: "−").replacingOccurrences(of: ".", with: ",") }
}

/// Una lancetta con il suo peso: molla e smorzamento come in uno strumento vero (arriva in circa un terzo di secondo)
struct Needle {
    var x = 0.0, v = 0.0, target = 0.0
    mutating func step(_ dt: Double) {
        let w = 13.0, z = 0.80
        var left = min(0.1, dt)
        while left > 0 {
            let h = min(0.004, left); left -= h
            v += (w * w * (target - x) - 2 * z * w * v) * h
            x += v * h
            if x < 0 { x = 0; v = max(0, -v * 0.15) }        // il fermo a sinistra
            if x > 1.03 { x = 1.03; v = min(0, -v * 0.15) }  // e quello a destra
        }
    }
    var still: Bool { abs(v) < 0.0005 && abs(x - target) < 0.0005 }
}

/// Le parti che si muovono: la lancetta e il segno di IN, disegnate dalla scheda grafica (il quadrante sotto non si ridisegna)
final class NeedleHost: NSView {
    private let base = CALayer(), nIn = CAShapeLayer(), shade = CAShapeLayer(), nOut = CAShapeLayer()
    private var built: CGFloat = 0
    var pivot = NSPoint.zero, length: CGFloat = 100      // coordinate dall'alto, come il quadrante
    override init(frame: NSRect) {
        super.init(frame: frame)
        layer = base; wantsLayer = true
        base.masksToBounds = true
        for l in [nIn, shade, nOut] { base.addSublayer(l) }
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
    private func build(_ k: CGFloat) {
        func line(_ l: CAShapeLayer, _ from: CGFloat, _ to: CGFloat, _ w0: CGFloat, _ w1: CGFloat, _ c: NSColor) {
            let p = CGMutablePath()
            p.move(to: CGPoint(x: from * k, y: -w0 * k / 2)); p.addLine(to: CGPoint(x: to * k, y: -w1 * k / 2))
            p.addLine(to: CGPoint(x: to * k, y: w1 * k / 2)); p.addLine(to: CGPoint(x: from * k, y: w0 * k / 2)); p.closeSubpath()
            l.path = p; l.fillColor = c.cgColor
        }
        // IN: un triangolino blu sotto la scala. OUT: la lancetta
        let t = CGMutablePath(); t.move(to: CGPoint(x: (length - 2) * k, y: 0)); t.addLine(to: CGPoint(x: (length - 12) * k, y: -5 * k)); t.addLine(to: CGPoint(x: (length - 12) * k, y: 5 * k)); t.closeSubpath()
        nIn.path = t; nIn.fillColor = Front.rgb(0.10, 0.25, 0.58).cgColor
        line(shade, 0, length + 3, 3.4, 2.2, NSColor.black.withAlphaComponent(0.20))
        line(nOut, 0, length + 3, 2.6, 1.2, Front.rgb(0.06, 0.05, 0.05))
        let sc = max(2, (window?.backingScaleFactor ?? 2) * 1.5)
        for l in [nIn, shade, nOut] { l.contentsScale = sc }
        built = k
    }
    /// angoli in radianti, dall'alto verso il basso come nel quadrante
    var stale: Bool { bounds.width > 10 && abs(base.bounds.width / bounds.width - built) > 0.001 }   // finestra ingrandita o rimpicciolita
    func show(_ aIn: Double, _ aOut: Double) {
        guard bounds.width > 10, base.bounds.width > 10 else { return }
        let k = base.bounds.width / bounds.width, down = base.contentsAreFlipped()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if k != built { build(k) }
        let y: CGFloat = down ? pivot.y * k : (bounds.height - pivot.y) * k
        let o = CGPoint(x: pivot.x * k, y: y), sg: CGFloat = down ? 1 : -1
        for l in [nIn, nOut] { l.position = o }
        shade.position = CGPoint(x: o.x + 3 * k, y: o.y + 3 * k * sg)
        nIn.setAffineTransform(CGAffineTransform(rotationAngle: CGFloat(aIn) * sg))
        nOut.setAffineTransform(CGAffineTransform(rotationAngle: CGFloat(aOut) * sg))
        shade.setAffineTransform(CGAffineTransform(rotationAngle: CGFloat(aOut) * sg))
        CATransaction.commit()
    }
}

/// La copertura del perno, sopra la lancetta: campana nera, boccola in ottone, vite
final class HubView: FlippedView {
    private var img: NSImage?
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
    override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); img = nil }
    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 10 else { return }
        if img == nil { img = HubView.make(bounds.size) }
        img?.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
    /// larga 200, alta 58; il perno e' a 22 dal fondo
    private static func make(_ z: NSSize) -> NSImage {
        Front.baked(z) {
            let h = z.height, o = NSPoint(x: z.width / 2, y: z.height - 22)
            func v(_ a: Double, _ b: Double) -> NSGradient? { NSGradient(starting: Front.rgb(a, a, a * 1.05), ending: Front.rgb(b, b, b * 1.1)) }
            func bell(_ e: CGFloat, _ dy: CGFloat) -> NSBezierPath {
                let r = 30 - e, p = NSBezierPath()
                p.move(to: NSPoint(x: o.x - 92 + e, y: h + 6))
                p.curve(to: NSPoint(x: o.x - r, y: o.y + dy), controlPoint1: NSPoint(x: o.x - 52, y: h - 2 + e + dy), controlPoint2: NSPoint(x: o.x - r, y: o.y + 20 + dy))
                p.appendArc(withCenter: NSPoint(x: o.x, y: o.y + dy), radius: r, startAngle: 180, endAngle: 360)
                p.curve(to: NSPoint(x: o.x + 92 - e, y: h + 6), controlPoint1: NSPoint(x: o.x + r, y: o.y + 20 + dy), controlPoint2: NSPoint(x: o.x + 52, y: h - 2 + e + dy))
                p.close()
                return p
            }
            func disc(_ r: CGFloat, _ g: NSGradient?) {
                Front.fill(NSBezierPath(ovalIn: NSRect(x: o.x - r, y: o.y - r, width: 2 * r, height: 2 * r)), g, NSPoint(x: 0, y: o.y - r), NSPoint(x: 0, y: o.y + r))
            }
            for i in 0..<6 { NSColor.black.withAlphaComponent(0.05).setFill(); bell(-CGFloat(i) * 0.8, 1.5).fill() }
            let a = NSPoint(x: 0, y: o.y - 30), b = NSPoint(x: 0, y: h)
            Front.fill(bell(0, 0), v(0.38, 0.05), a, b)
            Front.fill(bell(1.2, 0), v(0.14, 0.03), a, b)
            disc(17, v(0.02, 0.22)); disc(15.8, v(0.10, 0.05))
            disc(10.5, NSGradient(starting: Front.rgb(0.80, 0.66, 0.42), ending: Front.rgb(0.36, 0.27, 0.14)))
            disc(9, NSGradient(starting: Front.rgb(0.50, 0.39, 0.22), ending: Front.rgb(0.72, 0.58, 0.36)))
            disc(7, v(0.84, 0.40))
            let s = NSBezierPath(); s.move(to: NSPoint(x: o.x - 5.2, y: o.y - 2.8)); s.line(to: NSPoint(x: o.x + 5.2, y: o.y + 2.8)); s.lineWidth = 1.7
            Front.rgb(0.12, 0.11, 0.10).setStroke(); s.stroke()
        }
    }
}

/// Strumento a lancetta: picchi di un canale in dB sotto il massimo (0 = fondo scala). Lancetta = uscita, triangolino blu = ingresso
final class NeedleMeter: FlippedView {
    private let name: String
    private var nIn = Needle(), nOut = Needle(), host = NeedleHost(frame: .zero), hub = HubView(frame: .zero), shown = false
    private var holdIn = 0.0, holdOut = 0.0, count = 0, tIn = "−∞", tOut = "−∞", hot = false
    private var face: NSImage?
    init(_ n: String) {
        name = n; super.init(frame: .zero)
        addSubview(host); addSubview(hub)
        setAccessibilityElement(true); setAccessibilityRole(.levelIndicator); setAccessibilityLabel("Livello, canale " + n.lowercased())
        toolTip = "Canale " + n.lowercased() + ". Lancetta: OUT, quello che va alle cuffie. Triangolino blu: IN, il brano prima di EQPec. I picchi, in dB sotto il massimo: lo 0 è il limite."
    }
    required init?(coder: NSCoder) { fatalError() }
    /// ogni 50 ms: dove devono andare le lancette
    func feed(_ input: Float, _ output: Float) {
        func f(_ p: Float) -> Double { NeedleMeter.frac(p > 0.00001 ? 20 * log10(Double(p)) : -100) }
        nIn.target = f(input); nOut.target = f(output)
        holdIn = max(Double(input), holdIn * 0.985); holdOut = max(Double(output), holdOut * 0.985)
        count += 1
        if count % 6 == 0 {   // le cifre cambiano piu' piano delle lancette, per poterle leggere
            let a = NeedleMeter.dbText(holdIn), b = NeedleMeter.dbText(holdOut)
            if a != tIn || b != tOut { tIn = a; tOut = b; hot = holdIn > 1.0006; needsDisplay = true }
        }
    }
    /// 60 volte al secondo: il movimento
    func move(_ dt: Double) {
        if nIn.still && nOut.still && shown && !host.stale { return }
        nIn.step(dt); nOut.step(dt); shown = true
        host.show(NeedleMeter.angle(nIn.x), NeedleMeter.angle(nOut.x))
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
    private static func angle(_ f: Double) -> Double { (-152 + 124 * f) * Double.pi / 180 }
    private var pivot: NSPoint { NSPoint(x: bounds.midX, y: bounds.height - 22) }
    private var radius: CGFloat { bounds.height - 22 - 50 }
    private static func at(_ c: NSPoint, _ a: Double, _ r: CGFloat) -> NSPoint { NSPoint(x: c.x + r * CGFloat(cos(a)), y: c.y + r * CGFloat(sin(a))) }

    private func makeFace() -> NSImage {
        let b = bounds, o = pivot, R = radius, nm = name
        func ang(_ db: Double) -> Double { NeedleMeter.angle(NeedleMeter.frac(db)) }
        return Front.baked(b.size) {
            let ink = Front.rgb(0.13, 0.11, 0.085), red = Front.rgb(0.55, 0.13, 0.09), inkBlue = Front.rgb(0.10, 0.25, 0.58)
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(roundedRect: b, xRadius: 5, yRadius: 5).addClip()
            NSGradient(colors: [Front.rgb(0.50, 0.455, 0.355), Front.rgb(0.72, 0.665, 0.53), Front.rgb(0.80, 0.735, 0.58)])?
                .draw(from: NSPoint(x: 0, y: 0), to: NSPoint(x: 0, y: b.height), options: [])
            let low = NSPoint(x: b.midX, y: b.height * 1.05), mid = NSPoint(x: b.midX, y: b.height * 0.55)
            NSGradient(starting: Front.rgb(1, 0.95, 0.80, 0.42), ending: Front.rgb(1, 0.95, 0.80, 0))?.draw(fromCenter: low, radius: 10, toCenter: low, radius: b.width * 0.62, options: [])
            NSGradient(starting: Front.rgb(0.10, 0.07, 0.02, 0), ending: Front.rgb(0.10, 0.07, 0.02, 0.45))?.draw(fromCenter: mid, radius: b.width * 0.25, toCenter: mid, radius: b.width * 0.62, options: [.drawsAfterEndingLocation])
            func arc(_ from: Double, _ to: Double, _ r: CGFloat, _ w: CGFloat, _ c: NSColor) {
                let p = NSBezierPath(); p.appendArc(withCenter: o, radius: r, startAngle: CGFloat(ang(from) * 180 / Double.pi), endAngle: CGFloat(ang(to) * 180 / Double.pi))
                p.lineWidth = w; c.setStroke(); p.stroke()
            }
            arc(-40, -3, R, 1.3, ink); arc(-3, 0, R + 1.5, 4, red)
            let marks: [Double] = [-40, -30, -20, -15, -10, -8, -6, -5, -4, -3, -2, -1, 0]
            let big: [Double] = [-40, -20, -10, -6, -3, 0]
            for m in marks {
                let a = ang(m), isBig = big.contains(m), col = m > -3 ? red : ink
                let p = NSBezierPath(); p.move(to: NeedleMeter.at(o, a, R)); p.line(to: NeedleMeter.at(o, a, R + (isBig ? 12 : 7)))
                p.lineWidth = isBig ? 1.5 : 0.9; col.setStroke(); p.stroke()
                if isBig {
                    let q = NeedleMeter.at(o, a, R + 25)
                    Front.text(String(format: "%.0f", m).replacingOccurrences(of: "-", with: "−"), q.x, q.y, Front.engraved(14, bold: true), col)
                }
            }
            Front.text(nm.uppercased(), 20, 22, Front.engraved(12.5), ink, .left, kern: 1.5)
            Front.text("dB", b.width - 20, 22, Front.engraved(12.5), ink, .right)
            Front.text("IN", 20, b.height - 46, Front.engraved(12.5), inkBlue, .left, kern: 1.5)
            Front.text("OUT", b.width - 20, b.height - 46, Front.engraved(12.5), ink, .right, kern: 1.5)
            // riflesso del vetro e ombra della cornice
            let g = NSBezierPath(); g.move(to: .zero); g.line(to: NSPoint(x: b.width * 0.62, y: 0)); g.line(to: NSPoint(x: b.width * 0.40, y: b.height)); g.line(to: NSPoint(x: 0, y: b.height)); g.close()
            Front.fill(g, NSGradient(starting: Front.rgb(1, 1, 1, 0.13), ending: Front.rgb(1, 1, 1, 0.01)), .zero, NSPoint(x: b.width * 0.4, y: b.height))
            Front.fill(NSBezierPath(rect: NSRect(x: 0, y: 0, width: b.width, height: 9)), NSGradient(starting: Front.rgb(0, 0, 0, 0.55), ending: Front.rgb(0, 0, 0, 0)), .zero, NSPoint(x: 0, y: 9))
            NSGraphicsContext.restoreGraphicsState()
        }
    }
    override func setFrameSize(_ s: NSSize) {
        super.setFrameSize(s); face = nil; shown = false
        host.frame = bounds; hub.frame = NSRect(x: bounds.midX - 100, y: bounds.height - 58, width: 200, height: 58); host.pivot = pivot; host.length = radius
    }
    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 10 else { return }
        if face == nil { face = makeFace() }
        let b = bounds
        face?.draw(in: b, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        Front.text(tIn, 20, b.height - 25, Theme.font(17, .medium), hot ? Front.rgb(0.55, 0.13, 0.09) : Front.rgb(0.10, 0.25, 0.58), .left)
        Front.text(tOut, b.width - 20, b.height - 25, Theme.font(17, .medium), Front.rgb(0.10, 0.085, 0.07), .right)
    }
}

/// 0.22.1 le funzioni che si possono mettere sulle quattro manopole piccole
struct FrontFn {
    let key: String, title: String, lo: Double, hi: Double, step: Double, off: String, tip: String
    static let start = ["dac", "dacFilter", "harmAmount", "timScena"]
    static let all: [FrontFn] = {
        var a: [FrontFn] = []
        func add(_ k: String, _ t: String, _ lo: Double, _ hi: Double, _ st: Double, _ off: String, _ tip: String) { a.append(FrontFn(key: k, title: t, lo: lo, hi: hi, step: st, off: off, tip: tip)) }
        add("dac", "DAC", 0, 1, 1, "spento", "Clic: l'elenco dei DAC famosi. Trascina su o giù per passare da uno all'altro.")
        add("dacFilter", "Filtro", 0, 1, 1, "", "Il filtro digitale del DAC, dal più dolce al più preciso. Clic: l'elenco. Il resto del DAC non cambia.")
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
    /// solo nella pagina Pultec
    static let extra: [FrontFn] = [
        FrontFn(key: "dacOs", title: "Campioni", lo: 0, hi: 3, step: 1, off: "del modello", tip: "Quante volte il DAC virtuale moltiplica i campioni prima di convertirli. I DAC NOS non lo fanno. Doppio clic: come il modello."),
        FrontFn(key: "pulLowBoost", title: "Bassi più", lo: 0, hi: 10, step: 0.5, off: "0", tip: "Pultec: alza i bassi. Doppio clic: 0."),
        FrontFn(key: "pulLowAtten", title: "Bassi meno", lo: 0, hi: 10, step: 0.5, off: "0", tip: "Pultec: abbassa i bassi. Doppio clic: 0."),
        FrontFn(key: "pulHighBoost", title: "Alti più", lo: 0, hi: 10, step: 0.5, off: "0", tip: "Pultec: alza gli alti. Doppio clic: 0."),
        FrontFn(key: "pulHighBw", title: "Larghezza", lo: 0, hi: 10, step: 0.5, off: "0", tip: "Pultec: quanto è larga la zona di Alti più."),
        FrontFn(key: "pulHighAtten", title: "Alti meno", lo: 0, hi: 10, step: 0.5, off: "0", tip: "Pultec: abbassa gli alti. Doppio clic: 0.")]
    static func of(_ k: String) -> FrontFn { (all + extra).first { $0.key == k } ?? all[0] }
}

/// Manopola piccola in metallo: si trascina su e giu', si gira con due dita, doppio clic = valore di partenza
final class FrontKnob: FlippedView {
    private(set) var name: String
    /// 0.22.1 che cosa comanda (chiave di FrontFn); clic sul nome, o tasto destro: si sceglie un'altra funzione
    var fn = ""
    var onName: (() -> Void)?
    var lit = false { didSet { if lit != oldValue { needsDisplay = true } } }   // appena cambiata
    var fixed = false                                                            // funzione fissa (pagina Colore)
    var active = false { didSet { if active != oldValue { needsDisplay = true } } }   // diversa da zero: valore in blu
    func assign(_ f: FrontFn) {
        fn = f.key; name = f.title; toolTip = f.tip + Antichi.tip(Antichi.knobs[f.key]) + (fixed ? "" : " Clic sul nome, o tasto destro: scegli un'altra funzione.")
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
        let ty: CGFloat = 19
        var tx = c.x   // il triangolino dell'elenco
        if Antichi.on, let a = Antichi.knobs[fn] {
            Front.gold(a.0.uppercased(), c.x, 8, Front.engraved(12.5), kern: 2)
            Front.text(name, c.x, 21, Theme.font(10, .regular), Front.dim)
            tx = c.x + NSAttributedString(string: name, attributes: [.font: Theme.font(10, .regular)]).size().width / 2 + 9
        } else { Front.text(name.uppercased(), c.x, Antichi.on ? 8 : 9, Front.engraved(12.5), Front.ivory, kern: 2) }
        let tr = NSBezierPath(); tr.move(to: NSPoint(x: tx - 3.5, y: ty)); tr.line(to: NSPoint(x: tx + 3.5, y: ty)); tr.line(to: NSPoint(x: tx, y: ty + 4)); tr.close()
        Front.dim.withAlphaComponent(fixed ? 0 : 0.7).setFill(); tr.fill()   // qui si apre l'elenco delle funzioni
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
        Front.text(text, c.x, 134, Theme.font(12.5, lit ? .medium : .regular), lit || active ? Front.blue : Front.dim, maxWidth: bounds.width)
    }
    override func mouseDown(with e: NSEvent) {
        onText = !fixed && convert(e.locationInWindow, from: nil).y < 26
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

/// 0.28.0 nomi antichi: matematici e filosofi, quasi tutti della Magna Grecia. In grande il nome, sotto la parola semplice; si spengono dal menu Vista
enum Antichi {
    static var on: Bool { UserDefaults.standard.object(forKey: "nomiAntichi") as? Bool ?? true }
    static let keys: [String: (String, String)] = [
        "Equalizzatore": ("Aristosseno", "Taranto. Diceva che la musica si giudica con l'orecchio, non solo con i numeri."),
        "Colore": ("Empedocle", "Agrigento. Tutto nasce mescolando quattro elementi."),
        "DAC": ("Archita", "Taranto. Studiò l'acustica e costruiva macchine."),
        "Ascolto": ("Orfeo", "Tracia. Suonava e tutti si fermavano ad ascoltare."),
        "Schermi": ("Platone", "Atene. Nella caverna si vedono le ombre sul muro."),
        "Verifica": ("Archimede", "Siracusa. Misurava tutto."),
        "Avanzate": ("Odisseo", "Itaca. L'uomo dai mille ingegni, passato anche dalla Sicilia."),
        "Originale": ("Parmenide", "Elea. L'essere che non cambia."),
        "Demiurgo": ("Demiurgo", "Nel Timeo di Platone mette ordine nel mondo."),
        "Tiranno": ("Tiranno", "come Dionisio di Siracusa, che comandava su tutti."),
        "Dioniso": ("Dioniso", "Il dio del vino e dell'eccesso.")]
    /// la riga che spiega chi era
    static func tip(_ a: (String, String)?) -> String {
        guard on, let x = a else { return "" }
        return "\n" + x.0 + ", " + x.1 + " "
    }
    /// pagine dentro i tasti
    static let pages: [String: String] = ["Bande": "Ipazia", "Filtri": "Socrate", "Distorsione": "Pirrone", "Prima/dopo": "Protagora",
        "DSP": "Pirro", "Cuffia": "Alcmeone", "Casse": "Annibale", "Solo bande": "Leonida", "Pultec": "Alessandro", "Audio Mac": "Temistocle"]
    static let pageTips: [String: String] = ["Bande": "Ipazia, Alessandria: studiò le curve.", "Filtri": "Socrate, Atene: fa domande, poi corregge.", "Distorsione": "Pirrone, Elide: dubita di tutto.",
        "Prima/dopo": "Protagora, Abdera: su ogni cosa due discorsi opposti.", "DSP": "Pirro, re dell'Epiro: vince, ma a caro prezzo. Da usare poco.", "Cuffia": "Alcmeone, Crotone: medico, studiò i sensi.",
        "Casse": "Annibale, Cartagine: fece passare gli elefanti sulle Alpi.", "Solo bande": "Leonida, Sparta: pochi contro tutti.", "Pultec": "Alessandro, Macedonia: taglia il nodo e conquista.",
        "Audio Mac": "Temistocle, Atene: fece costruire il porto."]
    static func page(_ p: String) -> String { on ? (pages[p].map { $0 + " · " + p } ?? p) : p }
    static let sub: [String: String] = ["Demiurgo": "gestisce tutto", "Tiranno": "i tuoi sapori"]
    static let knobs: [String: (String, String)] = [
        "dac": ("Archita", "Taranto. Studiò l'acustica e costruiva macchine."),
        "dacOs": ("Eudosso", "Cnido. Misurava le curve dividendole in pezzi sempre più piccoli."),
        "advTone": ("Epicuro", "Samo. Il piacere, con misura."),
        "volume": ("Pericle", "Atene. Condottiero, famoso per la voce."),
        "dacFilter": ("Zenone", "Elea. Divideva il movimento in istanti sempre più piccoli, come il campionamento."),
        "harmAmount": ("Pitagora", "Crotone. Legò i suoni ai rapporti fra numeri."),
        "timAttacco": ("Ippaso", "Metaponto. Gli attribuiscono esperimenti con dischi di bronzo percossi."),
        "pal0": ("Democrito", "Abdera. Diceva che la verità sta nel profondo."),
        "pal1": ("Milone", "Crotone. Il lottatore fortissimo, vicino ai pitagorici."),
        "pal2": ("Teofrasto", "Ereso. Scrisse un trattato sul fuoco."),
        "pal3": ("Gorgia", "Lentini. Maestro della parola."),
        "pal4": ("Euclide", "Alessandria. I suoi Elementi si aprono con le definizioni."),
        "pal5": ("Anassimene", "Mileto. Per lui tutto nasce dall'aria."),
        "baxBass": ("Senofane", "Colofone, poi in Magna Grecia. Per lui tutto viene dalla terra."),
        "baxTreble": ("Iceta", "Siracusa. È la Terra che gira, non il cielo."),
        "timColore": ("Empedocle", "Agrigento. Tutto nasce mescolando quattro elementi."),
        "timAria": ("Diogene", "Apollonia. Anche per lui il principio è l'aria."),
        "timScena": ("Agatarco", "Samo. Dipinse scene in prospettiva per il teatro."),
        "tapeDrive": ("Eraclito", "Efeso. Tutto scorre, come il nastro.")]
}

/// Tasto con la lucina
final class FrontKey: FlippedView {
    var title: String { didSet { if title != oldValue { needsDisplay = true } } }
    var on = false { didSet { if on != oldValue { needsDisplay = true; setAccessibilityValue(on) } } }
    var lamp = Front.blue
    var subtitle: String? = nil   // 0.45.0 la riga piccola quando cambia (il grado di Dioniso)
    var onClick: (() -> Void)?, onMenu: (() -> Void)?   // 0.45.3 clic destro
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
        if on {   // 0.26.4 lucina accesa: alone e cuore chiaro
            for (w, h, a) in [(CGFloat(34), CGFloat(9), CGFloat(0.10)), (28, 6.5, 0.18), (22, 4, 0.35)] {
                lamp.withAlphaComponent(a).setFill(); NSBezierPath(roundedRect: NSRect(x: b.midX - w / 2, y: k.minY + 6 - h / 2, width: w, height: h), xRadius: h / 2, yRadius: h / 2).fill()
            }
            (lamp.blended(withFraction: 0.45, of: .white) ?? lamp).setFill(); NSBezierPath(roundedRect: NSRect(x: b.midX - 9, y: k.minY + 4.8, width: 18, height: 2.4), xRadius: 1.2, yRadius: 1.2).fill()
        } else { Front.rgb(0.20, 0.21, 0.23).setFill(); NSRect(x: b.midX - 9, y: k.minY + 5, width: 18, height: 2).fill() }
        let col = on ? Front.ivory : Front.dim
        if Antichi.on, let a = Antichi.keys[title] {
            Front.gold(a.0, b.midX, k.minY + 17, Theme.font(12, .regular), strong: on, maxWidth: b.width - 4)
            Front.text(subtitle ?? Antichi.sub[title] ?? title, b.midX, k.minY + 30, Theme.font(9.5, .regular), Front.dim, maxWidth: b.width - 4)
        } else { Front.text(title, b.midX, k.minY + 22, Theme.font(13, .regular), col) }
        if onMenu != nil {   // 0.45.4 freccina: qui si apre il menu, con un clic normale
            let x = k.maxX - 9, y = k.minY + 5, p = NSBezierPath()
            p.move(to: NSPoint(x: x - 4, y: y)); p.line(to: NSPoint(x: x + 4, y: y)); p.line(to: NSPoint(x: x, y: y + 5)); p.close()
            Front.ivory.withAlphaComponent(0.85).setFill(); p.fill()
        }
    }
    override func mouseDown(with e: NSEvent) { 
        let p = convert(e.locationInWindow, from: nil)
        if let m = onMenu, e.modifierFlags.contains(.control) || (p.x > bounds.width - 21 && p.y < 19) { m(); return }   // 0.45.4 la freccina in alto a destra
        down = true
    }
    override func rightMouseDown(with e: NSEvent) { if let m = onMenu { m() } else { super.rightMouseDown(with: e) } }
    override func mouseDragged(with e: NSEvent) { down = bounds.contains(convert(e.locationInWindow, from: nil)) }
    override func mouseUp(with e: NSEvent) { let hit = down; down = false; if hit { onClick?() } }
    override func accessibilityPerformPress() -> Bool { onClick?(); return true }
}

/// La curva di EQPec e lo spettro, dietro il vetro
final class FrontCurve: FlippedView {
    var response: [Double] = [] { didSet { if response != oldValue { needsDisplay = true } } }
    var spectrum: [Double] = [] { didSet { needsDisplay = true } }
    var dimmed = false { didSet { if dimmed != oldValue { needsDisplay = true } } }
    /// 0.23.0 avviso per qualche secondo: titolo e una riga (DAC cambiato: che cosa aspettarsi)
    private var note: (String, String)?, noteTurn = 0
    func announce(_ a: String, _ b: String) {
        note = (a, b); noteTurn += 1; needsDisplay = true
        let t = noteTurn
        DispatchQueue.main.asyncAfter(deadline: .now() + 9) { [weak self] in
            guard let self = self, self.noteTurn == t else { return }
            self.note = nil; self.needsDisplay = true
        }
    }
    private func x(_ f: Double) -> CGFloat { 34 + CGFloat(Axis.t(f)) * (bounds.width - 64) }
    override func draw(_ dirtyRect: NSRect) {
        let b = bounds
        NSGraphicsContext.saveGraphicsState()
        let box = NSBezierPath(roundedRect: b, xRadius: 5, yRadius: 5); box.addClip()
        Front.rgb(0.022, 0.026, 0.036).setFill(); b.fill()
        let hi = response.max() ?? 0, lo = response.min() ?? 0
        let top: Double = hi > 11 ? 24 : hi > 5.5 ? 12 : 6, low: Double = lo < -11 ? 24 : lo < -5.5 ? 12 : 6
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
        if let n = note {
            Front.rgb(0.022, 0.026, 0.036, 0.90).setFill(); b.fill(using: .sourceOver)
            Front.blue.setFill(); NSRect(x: b.midX - 14, y: 12, width: 28, height: 2.5).fill()
            Front.text(n.0, b.midX, 34, Theme.font(20, .regular), Front.ivory, maxWidth: b.width - 60)
            Front.text(n.1, b.midX, 64, Theme.font(14, .regular), Front.blue, maxWidth: b.width - 40)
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
    var title = "" { didSet { if title != oldValue { rollCheck() } } }
    var artist = "" { didSet { if artist != oldValue { rollCheck() } } }
    /// secondi; si ridisegna solo quando la barra si sposta davvero (un quarto di punto) o cambia la cifra
    var pos = 0.0 { didSet { let k = Double(bar.width) / Double(max(1, len)); if abs(pos - drawnPos) * k > 0.25 || Int(pos) != Int(drawnPos) { needsDisplay = true } } }
    private var drawnPos = -1.0
    var len = 0 { didSet { if len != oldValue { needsDisplay = true } } }
    var onSeek: ((Int) -> Void)?, onText: (() -> Void)?
    /// 0.36.0 titolo o artisti troppo lunghi: fermi 3 secondi, poi scorrono piano e ricominciano
    private var rollAt = Date(), rollTimer: Timer?
    private func wide(_ s: String, _ f: NSFont) -> CGFloat { NSAttributedString(string: s, attributes: [.font: f]).size().width }
    private func rollCheck() {
        rollAt = Date(); needsDisplay = true
        let need = wide(title, Theme.font(20, .regular)) > bounds.width || wide(artist, Theme.font(13.5, .regular)) > bounds.width
        if !need { rollTimer?.invalidate(); rollTimer = nil; return }
        guard rollTimer == nil else { return }
        let t = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            guard let self = self, let w = self.window, w.isVisible, w.occlusionState.contains(.visible) else { return }
            self.setNeedsDisplay(NSRect(x: 0, y: 0, width: self.bounds.width, height: 46))
        }
        RunLoop.main.add(t, forMode: .common); rollTimer = t
    }
    override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); rollCheck() }
    private func roll(_ s: String, _ y: CGFloat, _ f: NSFont, _ c: NSColor) {
        let w = wide(s, f)
        guard w > bounds.width else { Front.text(s, 0, y, f, c, .left, maxWidth: bounds.width); return }
        let loop = w + 60, run = Double(loop) / 28, t = Date().timeIntervalSince(rollAt).truncatingRemainder(dividingBy: run + 3)
        let dx = CGFloat(max(0, t - 3) * 28)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: NSRect(x: 0, y: 0, width: bounds.width, height: 46)).addClip()
        Front.text(s, -dx, y, f, c, .left); Front.text(s, loop - dx, y, f, c, .left)
        NSGraphicsContext.restoreGraphicsState()
    }
    private var bar: NSRect { NSRect(x: 44, y: 51, width: bounds.width - 88, height: 3) }
    private static func time(_ s: Int) -> String { String(format: "%d:%02d", s / 60, s % 60) }
    override func draw(_ dirtyRect: NSRect) {
        roll(title, 12, Theme.font(20, .regular), Front.ivory)
        roll(artist, 34, Theme.font(13.5, .regular), Front.dim)
        guard len > 0 else { return }
        drawnPos = pos
        let b = bar, f = CGFloat(max(0, min(1, pos / Double(len))))
        Front.text(FrontTrack.time(Int(pos)), 0, b.midY, Theme.font(11.5, .regular), Front.dim, .left)
        Front.text(FrontTrack.time(len), bounds.width, b.midY, Theme.font(11.5, .regular), Front.dim, .right)
        Front.rgb(0.20, 0.21, 0.23).setFill(); NSBezierPath(roundedRect: b, xRadius: 1.5, yRadius: 1.5).fill()
        Front.blue.setFill(); NSBezierPath(roundedRect: NSRect(x: b.minX, y: b.minY, width: b.width * f, height: b.height), xRadius: 1.5, yRadius: 1.5).fill()
        NSBezierPath(ovalIn: NSRect(x: b.minX + b.width * f - 4, y: b.midY - 4, width: 8, height: 8)).fill()
    }
    override func mouseDown(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        if len > 0 && p.y > 43 {
            let f = Double(max(0, min(1, (p.x - bar.minX) / bar.width)))
            pos = f * Double(len); onSeek?(Int(pos))
        } else if let t = onText, p.y <= 43 { t() } else { super.mouseDown(with: e) }
    }
}

/// Testo su cui si puo' cliccare (il genere: apre il Supervisore)
final class FrontText: FlippedView {
    var big = "" { didSet { if big != oldValue { needsDisplay = true; setAccessibilityLabel(big) } } }
    var small = "" { didSet { if small != oldValue { needsDisplay = true } } }
    var bigColor = Front.ivory, smallColor = Front.dim, right = false, center = false
    var onClick: (() -> Void)?
    override func draw(_ dirtyRect: NSRect) {
        if center { Front.text(small, bounds.midX, bounds.midY, Theme.font(11.5, .regular), smallColor, maxWidth: bounds.width); return }   // riga di stato
        let x = right ? bounds.width : 0
        Front.text(big, x, 12, Theme.font(16, .regular), bigColor, right ? .right : .left, maxWidth: bounds.width)
        Front.text(small, x, 32, Theme.font(small.count > 17 ? 10.5 : 11.5, .regular), smallColor, right ? .right : .left, maxWidth: bounds.width)
    }
    override func mouseUp(with e: NSEvent) { onClick?() }
    override func mouseDown(with e: NSEvent) {}
}

/// Sfondo delle altre pagine: lo stesso vetro del frontale
final class PageBack: FlippedView {
    var version = ""
    private var back: NSImage?
    override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); back = nil }
    override func draw(_ dirtyRect: NSRect) {
        if back == nil { back = Front.glass(bounds, [], version) }
        back?.draw(in: bounds, from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
    }
}

final class FrontPanel: FlippedView {
    let left = NeedleMeter("Sinistro"), right = NeedleMeter("Destro"), curve = FrontCurve(), dial = DialView()
    let knobs = [FrontKnob(), FrontKnob(), FrontKnob(), FrontKnob()]
    let outText = FrontText(), genre = FrontText(), diary = FrontText()
    /// 0.23.0 testata (player) e tasti: gli stessi su tutte le pagine
    let head = FlippedView(frame: NSRect(x: 150, y: 30, width: 894, height: 68)), bar = FlippedView(frame: NSRect(x: 26, y: 645, width: 1048, height: 75))
    let groups: [FrontKey] = [FrontKey("Ascolto", tip: "Il frontale"), FrontKey("Equalizzatore", tip: "Bande e filtri"), FrontKey("Colore", tip: "Palette, toni, armoniche, nastro, scena"), FrontKey("DAC", tip: "DAC famosi, filtro e grafici"),
                              FrontKey("Verifica", tip: "Che cosa aggiunge EQPec, prima e dopo"), FrontKey("Avanzate", tip: "DSP, cuffia, casse, solo bande, Pultec, audio del Mac")]
    let line = FrontText()
    lazy var groupTips: [String] = groups.map { $0.toolTip ?? "" }
    let keyAll = FrontKey("Demiurgo", tip: ""), keyTir = FrontKey("Tiranno", tip: ""), keyDio = FrontKey("Dioniso", tip: "")
    let keyScr = FrontKey("Schermi", tip: "Al posto delle lancette: grafici a sinistra, copertina, testo e comandi a destra")
    let scrL = ScreenView([.dist, .dyn, .freq, .wave, .harm, .hit]), scrR = ScreenView([.song, .lyrics, .who, .switches]), mini = MiniLevel()
    let keyA = FrontKey("A", tip: "Prima impostazione"), keyB = FrontKey("B", tip: "Seconda impostazione")
    let keyOrig = FrontKey("Originale", tip: "Ascolta il brano senza EQPec, allo stesso volume"), keyOn = FrontKey("Acceso", tip: "Accende o spegne EQPec")
    let track = FrontTrack(), cover = FrontCover(frame: .zero)
    let kDisc = PlayKey(.disc, tip: "Dal primo brano del disco"), kPrev = PlayKey(.prev, tip: "Brano precedente")
    let kPlay = PlayKey(.play, tip: "Play e pausa"), kNext = PlayKey(.next, tip: "Brano successivo")
    var version = ""
    let volSlider = NSSlider(value: 1, minValue: 0, maxValue: 1, target: nil, action: nil), volName = label("VOLUME", 10, Theme.dim), volText = label("", 11, Theme.ink)   // 0.48.3
    let labName = label("", 10, Theme.dim), labText = label("", 11, Theme.ink)   // 0.48.3 a destra, simmetrico al Volume: cosa fa il Laboratorio
    private var back: NSImage?
    private let mL = NSRect(x: 60, y: 108, width: 482, height: 212), mR = NSRect(x: 558, y: 108, width: 482, height: 212), cv = NSRect(x: 60, y: 338, width: 980, height: 96)

    func build() {
        appearance = NSAppearance(named: .darkAqua)
        func put(_ v: NSView, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) { v.frame = NSRect(x: x, y: y, width: w, height: h); addSubview(v) }
        left.frame = mL; right.frame = mR; curve.frame = cv
        for v in [left, right, curve] as [NSView] { addSubview(v) }
        scrL.frame = mL; scrR.frame = mR; addSubview(scrL); addSubview(scrR)
        for (k, x) in zip(knobs, [CGFloat(132), 272, 828, 968]) { put(k, x - 66, 470, 132, 150) }
        put(dial, 450, 446, 200, 192)
        // 0.48.3 Volume orizzontale anche nel frontale, sotto la curva a sinistra (lo stesso cursore della pagina Equalizzatore)
        volName.attributedStringValue = NSAttributedString(string: "VOLUME", attributes: [.kern: 2.0, .font: Theme.font(10, .regular), .foregroundColor: Front.ivory])
        put(volName, 66, 444, 64, 14)
        volSlider.controlSize = .small; volSlider.isContinuous = true
        put(volSlider, 132, 441, 230, 20)
        put(volText, 368, 444, 50, 14)
        // a specchio del Volume (66..418 ↔ 682..1034): lo stato della correzione del Laboratorio; clic = apre la finestra
        labName.attributedStringValue = NSAttributedString(string: "LABORATORIO", attributes: [.kern: 2.0, .font: Theme.font(10, .regular), .foregroundColor: Front.ivory])
        labName.alignment = .right; put(labName, 934, 444, 100, 14)
        labText.alignment = .right; labText.lineBreakMode = .byTruncatingTail; put(labText, 682, 444, 248, 14)
        outText.right = true; outText.bigColor = Front.amber
        outText.smallColor = Front.amber; put(outText, 304, 528, 140, 44); put(genre, 656, 528, 108, 44)
        diary.center = true; diary.small = "Diario"; diary.smallColor = Front.blue; put(diary, 652, 576, 44, 20)
        diary.toolTip = "Diario del suono: cosa suonava e cosa ha fatto EQPec"
        genre.toolTip = "Il genere deciso dal Supervisore. Clic: scegli un genere o lascia decidere a lui."
        func on(_ host: NSView, _ v: NSView, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) { v.frame = NSRect(x: x - host.frame.minX, y: y - host.frame.minY, width: w, height: h); host.addSubview(v) }
        for h in [head, bar] { h.appearance = appearance }
        var x: CGFloat = 58
        for (k, g) in zip(groups, tabGroups) { on(bar, k, x, 648, g.width, 41); x += g.width + 5 }
        on(bar, keyA, 533, 648, 36, 41); on(bar, keyB, 572, 648, 36, 41); on(bar, keyOrig, 612, 648, 76, 41); on(bar, keyScr, 692, 648, 68, 41)
        on(bar, keyAll, 765, 648, 78, 41); on(bar, keyTir, 846, 648, 68, 41); on(bar, keyDio, 917, 648, 68, 41); on(bar, keyOn, 990, 648, 52, 41)
        keyDio.lamp = Front.rgb(0.80, 0.30, 0.62)   // vino
        keyTir.lamp = Front.amber
        keyOn.lamp = Front.green
        line.center = true; on(bar, line, 60, 693, 980, 22)
        on(head, mini, 372, 34, 72, 64)   // solo dove la manopola grande non c'e'
        // 0.35.4 comandi a sinistra: in alto a destra il Mac ci mette sopra le notifiche
        on(head, kDisc, 160, 45, 38, 38); on(head, kPrev, 206, 43, 42, 42); on(head, kPlay, 256, 36, 56, 56); on(head, kNext, 320, 43, 42, 42)
        on(head, track, 386, 32, 656, 64)
        on(head, cover, 386, 34, 60, 60); cover.isHidden = true   // 0.42.0
    }
    override func mouseDown(with e: NSEvent) { window?.makeFirstResponder(nil); window?.performDrag(with: e) }   // si sposta la finestra dal vetro
    override func scrollWheel(with e: NSEvent) {}

    override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); back = nil }
    override func draw(_ dirtyRect: NSRect) {
        if back == nil { back = Front.glass(bounds, [mL, mR, cv], version) }
        back?.draw(in: bounds, from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
        if Antichi.on {   // Filolao di Crotone: l'armonia nasce dal limite
            Front.gold("FILOLAO", 510, 621, Front.engraved(12.5), .right, kern: 2)
            Front.text("Livello", 508, 635, Theme.font(10, .regular), Front.dim, .right)
        } else { Front.text("LIVELLO", 510, 628, Front.engraved(12.5), Front.ivory, .right, kern: 2) }   // nome della manopola grande, accanto al suo numero
    }
}

extension AppController {
    func buildFront(in host: NSView, _ W: CGFloat, _ H: CGFloat) {
        let f = frontPanel
        f.version = appVersion
        f.frame = NSRect(x: 0, y: 0, width: W, height: H)
        f.build()
        f.volSlider.target = self; f.volSlider.action = #selector(volumeMoved2(_:))   // 0.48.3
        for v in [f.labName, f.labText] {
            v.addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(confrontoOpen)))
            v.toolTip = "Correzione del Laboratorio: clic per aprire Tales contro Parmenide"
        }
        f.kDisc.onClick = { [weak self] in self?.musicAlbumStart() }
        f.kPrev.onClick = { [weak self] in self?.musicPrev() }
        f.line.onClick = { [weak self] in if let s = self { s.outputMenu(from: s.frontPanel.line) } }   // 0.43.2
        f.kPlay.onClick = { [weak self] in self?.musicPlayPause() }
        f.kNext.onClick = { [weak self] in self?.musicNext() }
        f.track.onSeek = { [weak self] s in if self?.nowPlaying.isEmpty ?? true { return }; self?.posClock = Double(s); self?.posAt = Date(); self?.musicCommand("set player position to \(s)") }
        host.addSubview(f); host.addSubview(f.head); host.addSubview(f.bar)
        for (i, k) in f.groups.enumerated() { k.onClick = { [weak self] in self?.openGroup(i) } }
        needleTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] _ in self?.needleTick() }
        if let t = needleTimer { RunLoop.main.add(t, forMode: .common) }   // si muovono anche mentre trascini una manopola
        f.keyA.onClick = { [weak self] in _ = self?.leaveOriginal(); self?.selectA(); self?.frontRefresh() }
        f.keyB.onClick = { [weak self] in _ = self?.leaveOriginal(); self?.selectB(); self?.frontRefresh() }
        f.keyOrig.onClick = { [weak self] in self?.analysisPanel.onBypass?(); self?.frontRefresh() }   // stesso volume: confronto onesto
        f.keyAll.onClick = { [weak self] in guard let self = self else { return }; if self.leaveOriginal() && self.demiurgo { self.frontRefresh() } else { self.demiurgoPressed() } }
        f.keyTir.onClick = { [weak self] in guard let self = self else { return }; if self.leaveOriginal() && self.tiranno { self.frontRefresh() } else { self.tirannoPressed() } }
        f.keyDio.onClick = { [weak self] in self?.dionisoPressed() }   // 0.45.0
        f.keyAll.onMenu = { [weak self] in self?.autoDspMenu() }    // 0.47.0
        f.keyDio.onMenu = { [weak self] in self?.dioMenu() }        // 0.45.3
        f.keyOn.onClick = { [weak self] in self?.togglePower(); self?.frontRefresh() }
        f.genre.onClick = { [weak self] in self?.genreMenu() }
        f.diary.onClick = { [weak self] in self?.showDiary() }
        f.dial.toolTip = dial.toolTip
        f.dial.onChange = { [weak self] v in guard let self = self else { return }; self.dial.value = v; self.dial.onChange?(v) }
        var saved: [String] = (d.array(forKey: "frontKnobs") as? [String]) ?? FrontFn.start
        if saved.count != 4 || Set(saved).count != 4 { saved = FrontFn.start }
        for (i, k) in f.knobs.enumerated() {
            k.assign(FrontFn.of(saved[i]))
            k.onName = { [weak self] in self?.frontFnMenu(i) }
            wire(k)
        }
        f.isHidden = curTab != 7
        buildScreens()
        namesShow()
        frontRefresh()
    }
    // ---- 0.22.1 manopole a scelta ----
    func frontFnMenu(_ i: Int) {
        let m = NSMenu(), now = frontPanel.knobs[i].fn
        for (n, x) in FrontFn.all.enumerated() {
            if n == 5 || n == 9 || n == 11 || n == 17 { m.addItem(.separator()) }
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
    // ---- 0.28.0 nomi antichi ----
    @objc func toggleAntichi(_ m: NSMenuItem) {
        d.set(!Antichi.on, forKey: "nomiAntichi"); m.state = Antichi.on ? .on : .off
        namesShow(); frontRefresh()
        flash(Antichi.on ? "Nomi antichi, con la parola semplice sotto" : "Nomi semplici")
    }
    func namesShow() {
        let f = frontPanel
        for k in f.groups + [f.keyOrig, f.keyAll, f.keyTir, f.keyDio, f.keyScr] { k.needsDisplay = true }
        for (k, tip) in zip(f.groups, f.groupTips) { k.toolTip = tip + Antichi.tip(Antichi.keys[k.title]) }
        for k in f.knobs + colorePage.knobs + dacPage.knobs + pultecKnobs { k.assign(FrontFn.of(k.fn)) }
        f.keyScr.toolTip = "Al posto delle lancette: grafici a sinistra, copertina, testo e comandi a destra" + Antichi.tip(Antichi.keys["Schermi"])
        f.keyOrig.toolTip = "Ascolta il brano senza EQPec, allo stesso volume" + Antichi.tip(Antichi.keys["Originale"])
        for v in [f, colorePage, dacPage] as [NSView] { v.setFrameSize(v.frame.size); v.needsDisplay = true }   // il nome in alto fa parte dello sfondo: si ridisegna
        if let v = pageView { v.setFrameSize(v.frame.size); v.needsDisplay = true }
        syncTabs(curTab)
        sup.nameTitle()
    }
    /// 0.26.1 clic sul genere: decide lui, oppure un genere scelto da te
    func genreMenu() {
        let m = NSMenu(), now = d.integer(forKey: "genrePreset") - 1
        let lui = NSMenuItem(title: "Decide lui (Supervisore)", action: #selector(genreLui), keyEquivalent: ""); lui.target = self; lui.state = sup.on ? .on : .off; m.addItem(lui)
        m.addItem(.separator())
        for k in [7, 6, 8, 1, 2, 3, 4, 5, 9, 10, 0] {
            let it = NSMenuItem(title: k == 0 ? "Neutro" : Advisor.sceneNames[k], action: #selector(pickGenrePreset(_:)), keyEquivalent: "")
            it.target = self; it.tag = k; it.toolTip = Supervisor.plan(k).why; it.state = !sup.on && now == k ? .on : .off; m.addItem(it)
        }
        m.addItem(.separator())
        let s = NSMenuItem(title: "Apri il Supervisore…", action: #selector(showSupervisor), keyEquivalent: ""); s.target = self; m.addItem(s)
        m.popUp(positioning: nil, at: NSPoint(x: 0, y: 24), in: frontPanel.genre)
    }
    @objc func genreLui() { if !sup.on { sup.setMaster(true); supSwitched(true) }; frontRefresh() }
    func frontKnobClick(_ kn: FrontKnob) {
        let k = kn.fn
        if k == "dac" { frontDACMenu(kn) }
        if k == "dacFilter" {
            let m = NSMenu(), now = d.integer(forKey: "dacFilter")
            let lui = NSMenuItem(title: "Decide lui (Supervisore)", action: #selector(filterPicked(_:)), keyEquivalent: "")
            lui.target = self; lui.tag = -1; lui.state = DACPanel.shared.filterAuto ? .on : .off; m.addItem(lui); m.addItem(.separator())
            for x in DACHint.filters {
                let it = NSMenuItem(title: x.name + ": " + x.what, action: #selector(filterPicked(_:)), keyEquivalent: "")
                it.target = self; it.tag = x.id; it.state = x.id == now ? .on : .off; m.addItem(it)
            }
            m.popUp(positioning: nil, at: NSPoint(x: 10, y: 60), in: kn)
        }
        guard k == "harmAmount" else { return }
        let m = NSMenu(), now = d.integer(forKey: "harmType")
        for (n, t) in ["Spente", "Pari: calde, come la valvola", "Dispari: decise, come il transistor", "Miste"].enumerated() {
            let it = NSMenuItem(title: t, action: #selector(harmTypePicked(_:)), keyEquivalent: "")
            it.target = self; it.tag = n; it.state = n == now ? .on : .off; m.addItem(it)
        }
        m.popUp(positioning: nil, at: NSPoint(x: 10, y: 60), in: kn)
    }
    @objc func filterPicked(_ it: NSMenuItem) {
        if dacBarred() { return }
        if it.tag < 0 { DACPanel.shared.onLui?("filtro") } else { DACPanel.shared.chooseFilter(it.tag) }
        frontRefresh()
    }
    @objc func harmTypePicked(_ it: NSMenuItem) { DACPanel.shared.chooseHarmType(it.tag); frontRefresh() }

    // ---- 0.23.0 DAC cambiato: si vede, e si dice che cosa aspettarsi ----
    /// posto nell'elenco; se hai ritoccato un DAC famoso resta il suo
    func dacIndex() -> Int {
        let t = d.integer(forKey: "dacType"), b = d.integer(forKey: "dacBase")
        return t == 0 && b > 0 ? min(DACPanel.typeTitles.count - 1, DACPanel.typeTitles.count - DACModel.all.count + b - 1) : t
    }
    func dacName() -> String {
        if DACPanel.shared.excluded { return "escluso" }
        guard DACPanel.shared.dacOn else { return "spento" }
        if let m = DACPanel.shared.model ?? DACPanel.shared.baseModel { return m.name.components(separatedBy: " (").first ?? m.name }
        let dt = d.integer(forKey: "dacType"), all = DACPanel.typeTitles
        if dt > 0 && dt < all.count { return all[dt].components(separatedBy: " (").first ?? "" }
        return sup.active("DAC") ? "sta scegliendo" : "su misura"
    }
    func dacNotice() {
        let now = dacName(), fi = DACPanel.shared.dacOn ? d.integer(forKey: "dacFilter") : -1
        let fWas = filterShown; filterShown = fi
        guard now != dacShown else {
            if fi != fWas, fi >= 0, fWas >= 0, let x = DACHint.filters.first(where: { $0.id == fi }) {   // cambiato solo il filtro
                frontPanel.curve.announce("Filtro del DAC:  " + x.name, x.what)
                for k in frontPanel.knobs where k.fn == "dacFilter" {
                    k.lit = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 9) { [weak self, weak k] in if self?.filterShown == fi { k?.lit = false } }
                }
            }
            return
        }
        // passando in fretta da uno all'altro, il confronto resta con quello da cui sei partito
        if Date().timeIntervalSince(dacAt) > 3 { dacFrom = dacShown }
        let was = dacFrom
        dacShown = now; dacAt = Date()
        guard !was.isEmpty, was != now else { return }   // all'apertura niente avviso
        let what = DACHint.expect(from: was, to: now)
        frontPanel.curve.announce("DAC:  " + was + "  →  " + now, what)
        if curTab != 7 { flash("DAC: " + now + ". " + what) }
        for k in frontPanel.knobs where k.fn == "dac" {
            k.lit = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 9) { [weak self, weak k] in if self?.dacShown == now { k?.lit = false } }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in   // nel diario solo quello su cui ti fermi
            guard let self = self, self.dacShown == now, Date().timeIntervalSince(self.dacAt) >= 2.9 else { return }
            self.diaryEvent("DAC: " + was + " → " + now + ". " + what, who: "DAC")
        }
    }
    func frontKnobReset(_ kn: FrontKnob) {
        let k = kn.fn
        if k == "dacOs" { DACPanel.shared.chooseOs(0); frontRefresh(); return }
        if k == "dac" || k == "dacFilter" || k == "volume" { return }
        frontSet(k, 0); frontRefresh()
    }
    func frontKnobTurn(_ kn: FrontKnob, _ dv: Double) {
        let x = FrontFn.of(kn.fn)
        if x.key.hasPrefix("dac"), dacBarred() { return }
        if x.key == "dacFilter" {
            if frontKey != x.key { frontKey = x.key; frontAcc = 0 }
            frontAcc += dv
            guard abs(frontAcc) >= 0.14 else { return }
            let now = DACHint.filters.firstIndex { $0.id == d.integer(forKey: "dacFilter") } ?? 0
            let to = max(0, min(DACHint.filters.count - 1, now + (frontAcc > 0 ? 1 : -1)))
            frontAcc = 0
            if to != now { DACPanel.shared.chooseFilter(DACHint.filters[to].id); frontRefresh() }
            return
        }
        if x.key == "dacOs" {
            if frontKey != x.key { frontKey = x.key; frontAcc = 0 }
            frontAcc += dv
            guard abs(frontAcc) >= 0.2 else { return }
            let now = d.integer(forKey: "dacOs"), to = max(0, min(3, now + (frontAcc > 0 ? 1 : -1)))
            frontAcc = 0
            if to != now { DACPanel.shared.chooseOs(to); frontRefresh() }
            return
        }
        if x.key != "dac" { frontTurn(x.key, dv, x.lo, x.hi, x.step) { self.frontSet(x.key, $0) }; return }
        if frontKey != "dac" { frontKey = "dac"; frontAcc = 0 }
        frontAcc += dv
        let n = DACPanel.typeTitles.count, now = dacIndex()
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
            let n = max(1, DACPanel.typeTitles.count - 1)
            k.frac = Double(dacIndex()) / Double(n)
            let nm = dacName()
            k.text = (sup.active("DAC") && DACPanel.shared.modelIndex >= 0 && DACPanel.shared.dacOn ? "lui: " : "") + nm
            return
        }
        if x.key == "dacFilter" {
            let i = DACHint.filters.firstIndex { $0.id == d.integer(forKey: "dacFilter") } ?? 0
            k.frac = Double(i) / Double(DACHint.filters.count - 1)
            k.text = DACPanel.shared.dacOn ? (DACPanel.shared.filterAuto ? "lui: " : "") + DACHint.filters[i].name : (DACPanel.shared.excluded ? "DAC escluso" : "DAC spento")
            return
        }
        if x.key == "dacOs" {
            let i = max(0, min(3, d.integer(forKey: "dacOs")))
            k.frac = Double(i) / 3
            k.text = d.integer(forKey: "dacFilter") == 6 ? "non serve (NOS)" : ["del modello", "×4", "×8", "×16"][i]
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
        k.active = k.fixed && t != x.off
        // 0.26.3 a zero si dice chi se ne occupa
        if k.fixed && sup.on && t == x.off {
            let timbro = supSingle && sup.mode("Timbro") == .auto
            if let z = demiZero(x.key) { t = z }
            else if x.key == "timColore" && timbro { t = "lo fanno le Armoniche" }
            else if x.key == "timAria" && timbro { t = "la fanno i Filtri" }
            else if x.key.hasPrefix("pal") || x.key.hasPrefix("bax") {   // 0.28.1 prima diceva "tua" anche quando la teneva ferma lui
                let who = x.key.hasPrefix("pal") ? "Palette" : "Analogico", m = sup.mode(who)
                if m == .off || m == .fixed { t = x.key.hasPrefix("pal") ? "0 dB · tua" : "0 dB · tuoi" }
                else if m == .auto && supSingle && sup.active("Filtri") { t = "ci pensano i Filtri" }
            }
        }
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
    func frontDACMenu(_ kn: FrontKnob) {
        let m = NSMenu(), now = dacIndex(), lui = sup.active("DAC")
        for (i, t) in DACPanel.typeTitles.enumerated() {
            let it = NSMenuItem(title: t, action: #selector(frontDACPicked(_:)), keyEquivalent: "")
            it.target = self; it.tag = i; it.state = i == 0 ? (lui ? .on : .off) : i == now ? (lui ? .mixed : .on) : .off
            m.addItem(it)
        }
        m.popUp(positioning: m.item(withTag: now), at: NSPoint(x: 10, y: 60), in: kn)
    }
    @objc func toggleDacOut(_ m: Any?) {
        let on = !DACPanel.shared.excluded
        DACPanel.shared.exclude(on); dacOutItem?.state = on ? .on : .off
        diaryEvent(on ? "DAC virtuali esclusi" : "DAC virtuali riammessi", who: "Tu")
        flash(on ? "DAC virtuali esclusi: suona solo il DAC vero. Vale anche per Demiurgo e Tiranno" : "DAC virtuali riammessi")
        refreshCurve(); frontRefresh()
    }
    /// 0.33.0 esclusi: nessuna scelta li riaccende
    func dacBarred() -> Bool {
        guard DACPanel.shared.excluded else { return false }
        if Date() > flashUntil { flash("I DAC sono esclusi: per usarli premi «DAC esclusi» nella pagina DAC") }
        return true
    }
    @objc func frontDACPicked(_ i: NSMenuItem) { if dacBarred() { return }; DACPanel.shared.choose(i.tag); frontRefresh() }

    func needleTick() {
        let now = CACurrentMediaTime(), dt = needleAt > 0 ? now - needleAt : 1.0 / 60
        needleAt = now
        guard !frontPanel.isHidden, window.isVisible, window.occlusionState.contains(.visible) else { return }
        frontPanel.left.move(dt); frontPanel.right.move(dt)
    }
    /// 20 volte al secondo: dove vanno le lancette, curva, livello vero
    /// lettura da Musica (una al secondo): se e' vicina al nostro orologio lo corregge piano, se no lo rimette
    func songClock(_ p: Double) {
        let mine = posClock + (Date().timeIntervalSince(posAt))
        posClock = abs(mine - p) > 0.8 ? p : mine + (p - mine) * 0.15
        posAt = Date()
    }
    func frontFast(_ pk: [Float]) {
        let f = frontPanel
        f.track.pos = nowPlaying.isEmpty ? (otherShown ? other.position : 0) : min(Double(max(0, trackLen)), posClock + Date().timeIntervalSince(posAt))
        screensFast(pk)
        if !colorePage.isHidden && colorePage.curve.spectrum != spec { colorePage.curve.spectrum = spec }
        guard !f.isHidden else { return }
        if pk.count >= 4 { f.left.feed(pk[0], pk[2]); f.right.feed(pk[1], pk[3]) }
        dial.fixed = lastPre; f.dial.fixed = lastPre
        f.dial.live = dial.live
        if f.curve.spectrum != spec { f.curve.spectrum = spec }
    }
    /// due volte al secondo, e subito dopo ogni comando
    func frontRefresh() {
        let f = frontPanel
        guard window.isVisible else { return }
        let np = nowPlaying.components(separatedBy: "  —  ")
        var t1 = np[0], t2 = np.count > 1 ? np[1] : ""
        if !nowPlaying.isEmpty && !lastAlbum.isEmpty { t2 = lastAlbum + (t2.isEmpty ? "" : "  ·  " + t2) }
        let denied = musicErr && musicErrCode == -1743
        if nowPlaying.isEmpty {
            let sound = audio.running && outPeakHold > 0.003   // suona qualcosa che non viene da Musica: un video, il browser
            if otherShown {   // 0.36.5
                let who: [String] = [other.app, other.album, other.artist].filter { !$0.isEmpty }
                t1 = other.title; t2 = who.joined(separator: "  ·  ")
            } else {
            t1 = sound ? (other.qobuz.isEmpty ? "Audio del Mac" : "Qobuz") : "Nessun brano"
            t2 = denied ? "Per vedere i titoli di Musica serve il permesso Automazione: clicca qui" : (sound ? (other.qobuz.isEmpty ? "un video, il browser o un'altra app" : other.qobuz) : "")
            }
        }
        f.track.title = t1; f.track.artist = t2; f.track.len = trackLen
        f.track.onText = nil
        if denied {
            f.track.onText = {
                if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") { NSWorkspace.shared.open(u) }
            }
        }
        f.kPlay.playing = !nowPlaying.isEmpty || (otherShown && other.playing)
        let gi = tabGroups.firstIndex { g in g.pages.contains { $0.1 == curTab } } ?? 0
        for (i, k) in f.groups.enumerated() { k.on = i == gi }
        f.keyA.on = active == 0; f.keyB.on = active == 1; f.keyOrig.on = bypass
        f.keyOn.on = powered; f.keyOn.title = powered ? "Acceso" : "Spento"
        f.line.small = statusLabel.stringValue; f.line.toolTip = statusLabel.stringValue + "\nClic: scegli l'uscita"
        let c = statusDot.textColor
        let col = c == Theme.red ? Front.red : c == Theme.amber ? Front.amber : Front.dim
        if f.line.smallColor != col { f.line.smallColor = col; f.line.needsDisplay = true }
        dacNotice()
        coloreRefresh()
        dacPageRefresh()
        f.mini.isHidden = curTab != 11 && curTab != 8   // dove la manopola grande non c'e'
        coverTick()   // 0.42.0
        let room: CGFloat = f.cover.isHidden ? 0 : 74, base: CGFloat = f.mini.isHidden ? 386 : 458
        f.cover.frame.origin.x = base - f.head.frame.minX
        let tx: CGFloat = base + room - f.head.frame.minX, tw: CGFloat = (f.mini.isHidden ? 656 : 584) - room
        if f.track.frame.minX != tx { f.track.frame.origin.x = tx; f.track.frame.size.width = tw; f.track.needsDisplay = true }
        if f.mini.value != cur.level { f.mini.value = cur.level }
        f.keyScr.on = screensOn && curTab == 7
        demiurgoShow()
        dionisoKey()   // 0.45.1 qui, prima del guard: le lucine valgono su ogni pagina
        if bypass { for k in [f.keyA, f.keyB, f.keyAll, f.keyTir, f.keyDio] { k.on = false } }   // 0.33.1 con Parmenide si spegne chi tocca il suono; le pagine e gli Schermi no
        screensRefresh()
        guard !f.isHidden else { return }
        if f.dial.value != cur.level { f.dial.value = cur.level }
        f.curve.response = graph.response; f.curve.dimmed = bypass || !powered
        // 0.26.5 la stessa riga arancione che sta sotto la manopola nelle altre pagine: quanto esce, e chi toglie
        if !powered || bypass { f.outText.big = powered ? "originale" : "spento"
            f.outText.small = powered ? "pareggiato " + (eqc_bypass_match_db(audio.dsp) >= 0.05 ? "+" : "") + Front.num(eqc_bypass_match_db(audio.dsp)) + " dB" : ""
            f.outText.toolTip = powered ? "Suona il brano com'è, senza EQPec. Il volume è pareggiato a orecchio con quello di EQPec, così il confronto è onesto." : nil
        }
        else {
            showLevelTotal()
            let bits = levelTotal.stringValue.components(separatedBy: " · ")
            f.outText.big = bits[0]
            f.outText.small = bits.dropFirst().joined(separator: " · ")
            if f.outText.toolTip != levelTotal.toolTip { f.outText.toolTip = levelTotal.toolTip }
        }
        // Supervisore
        var g = "Supervisore", s = "spento", tip = "Il Supervisore è spento: le regolazioni restano come le hai messe tu. Clic: scegli un genere o lascia decidere a lui."
        let gp = d.integer(forKey: "genrePreset") - 1
        if !sup.on && gp >= 0 && gp < Advisor.sceneNames.count {   // preset scelto da te
            g = gp == 0 ? "Neutro" : (Advisor.sceneNames[gp].components(separatedBy: " / ").first ?? "")
            s = "scelto da te"; tip = Supervisor.plan(gp).why
        }
        if sup.on {
            let left = 30 - Int(Date().timeIntervalSince(supDecidedAt))
            g = "In ascolto"; s = "Supervisore"
            if supScene >= 0 {
                let full = Advisor.sceneNames[max(0, min(Advisor.sceneNames.count - 1, supScene))]
                g = full.components(separatedBy: " / ").first ?? full
                if left <= 0 { tip = full + ". " + Supervisor.plan(supScene).why + ". Resta fermo fino al prossimo brano. Clic: scegli un genere o lascia decidere a lui." }
            }
            if left > 0 && audio.running && !bypass { s = "decide fra \(left) s" }
        }
        if demiurgo && sup.on && s == "Supervisore" { s = tiranno ? "Tiranno" : "Demiurgo" }
        if Antichi.on && s == "Supervisore" { s = "Timeo · Supervisore" }
        if bypass && powered { g = "Originale"; s = "gli altri aspettano" }
        f.genre.big = g; f.genre.small = s
        let fl: [String] = advActive.filter { !$0.isPass }.map { advFilterLine($0) }
        var on: [String] = cur.dsp.onNames
        for n in autoDspNames where !dioDspNames.contains(n) { on.append(n + (demiurgo ? " (Demiurgo)" : " (Supervisore)")) }   // 0.47.0
        for n in dioDspNames { on.append(n + " (Dioniso)") }   // 0.45.3
        if loudOn { on.append("Loudness automatico") }
        tip += "\n\nFiltri adesso: " + (fl.isEmpty ? "nessuno" : fl.joined(separator: " · ")) + ".\nAcceso: " + (on.isEmpty ? "niente altro" : on.joined(separator: ", ")) + "."
        if f.genre.toolTip != tip { f.genre.toolTip = tip }
        for k in f.knobs { frontShow(k) }
    }
}

/// 0.23.0 che cosa cambia da un DAC all'altro, coi numeri misurati sui nostri modelli (Tests/famosi_test.cpp, brano a 44,1 kHz)
enum DACHint {
    struct Filter { let id: Int, name: String, what: String }
    /// dal piu' dolce al piu' preciso; i dB sono misurati (brano a 44,1 kHz)
    static let filters: [Filter] = [
        Filter(id: 5, name: "Lento", what: "−23 dB a 20 kHz, alti morbidi, quasi niente eco prima dei colpi"),
        Filter(id: 6, name: "NOS", what: "−3,1 dB a 20 kHz, alti dolci, come i DAC senza sovracampionamento"),
        Filter(id: 4, name: "Fase minima", what: "alti interi, i colpi partono puliti; la fase cambia un po'"),
        Filter(id: 0, name: "Breve", what: "alti interi; differenza minima dagli altri filtri dritti"),
        Filter(id: 1, name: "WTA 2048", what: "alti interi, taglio ripido; differenza minima dal Breve"),
        Filter(id: 2, name: "WTA 8192", what: "alti interi, taglio ancora più ripido; differenza minima"),
        Filter(id: 3, name: "Sinc", what: "alti interi, il taglio più ripido; differenza minima")]
    /// distorsione %, rumore dBFS, livello a 20 kHz in dB
    static let table: [String: [Double]] = [
        "Philips CD100 / CD104": [0.00186, -104.4, -0.38],
        "Philips CD960": [0.00036, -108.7, -0.39],
        "Philips CD380": [0.00496, -97.4, -0.39],
        "Sony CDP-101": [0.00331, -93.5, -0],
        "Denafrips Ares II / Pontus II": [0.00186, -112.8, -3.74],
        "Denafrips Terminator Plus": [0.00082, -123.4, -3.74],
        "Holo Audio May": [0.00013, -130.4, -3.74],
        "MSB Discrete DAC": [0.00121, -114.5, -0],
        "Chord DAVE": [8e-05, -127.9, -0],
        "Chord Hugo 2": [0.0001, -116.5, -0],
        "Chord Mojo 2": [9e-05, -114.4, -0],
        "McIntosh DS200": [0.00028, -114.4, -0.33],
        "PS Audio DirectStream MK2": [0.02439, -105.4, -0.69],
        "HiFi Rose RD160": [0.00218, -120.7, -0.36],
        "Eversolo DMP-A8": [2e-05, -116.2, -0.36],
        "Topping D90SE": [2e-05, -122.4, -0.36],
        "Geshelli J2": [0.00021, -121.4, -0.34],
        "dCS Bartók APEX": [4e-05, -118, -0.36],
        "iFi nano iDSD Black Label": [0.00409, -109.4, -0.62]]
    static func expect(from a: String, to b: String) -> String {
        if b == "spento" || b == "escluso" { return "Senza DAC virtuale: resta solo quello vero del Mac" }
        guard let y = table[b] else { return "Impostazioni su misura: i numeri li trovi nella pagina DAC" }
        let x = table[a] ?? [0, -140, 0]   // dal DAC spento, o su misura: confronto con un DAC perfetto
        let dh = y[2] - x[2]
        var r: [String] = []
        if abs(dh) >= 0.25 { r.append("a 20 kHz " + (dh > 0 ? "+" : "") + Front.num(dh) + " dB: " + (abs(dh) >= 2 ? (dh < 0 ? "alti più dolci" : "alti più aperti") : (dh < 0 ? "alti appena più dolci" : "alti appena più aperti"))) }
        else { r.append("stessi alti") }
        let pc = y[0] < 0.0001 ? "sotto 0,0001" : String(format: y[0] < 0.001 ? "%.4f" : "%.3f", y[0]).replacingOccurrences(of: ".", with: ",")
        r.append("distorsione " + pc + "%" + (y[0] >= 0.01 ? ": un filo di calore" : ": non si sente"))
        if abs(dh) < 1.5 && y[0] < 0.01 { r.append("differenza minima, normale sentirla poco") }
        return r.joined(separator: "  ·  ")
    }
}
