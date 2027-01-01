// 0.48.2 Tales contro Parmenide, dal vivo: quanto cambia il suono banda per banda (misurato fra entrata e uscita),
// chi lo cambia (profilo cuffia, filtri, bande, DSP, Dioniso) e che cosa servirebbe per questo disco e questo genere.
// Si apre solo dal menu Laboratorio; misura solo mentre la finestra e' aperta.
import AppKit
import EQCore

final class ConfrontoView: FlippedView {
    struct Row { var name: String; var v: [Double] }
    var title = "", sub = ""
    var curve: [(f: Double, db: Double)] = []
    var zones: [Double] = []
    var zoneMute: Set<Int> = []   // 0.49.6 zone dove l'originale e' vuoto: niente numero
    func zoneText(_ i: Int) -> String { zoneMute.contains(i) || i >= zones.count ? "·" : String(format: "%+.1f", zones[i]).replacingOccurrences(of: "-", with: "−") }
    var volDb: Double?
    var rows: [Row] = []
    var advice: [String] = []
    var note = ""
    var labState = "", labLog: [String] = []   // 0.48.3
    var specIn: [(f: Double, db: Double)] = [], specOut: [(f: Double, db: Double)] = []   // 0.50.3 i due suoni col loro volume vero (dB digitali, 0 = massimo)
    var specTop = 0.0   // 0.50.3 il numero in cima alla scala di sinistra
    static let zoneNames = ["Bassi", "Corpo", "Medi", "Presenza", "Attacco", "Alti", "Aria"]
    static let zoneEdges: [(Double, Double)] = [(60, 150), (150, 400), (400, 1200), (1200, 3000), (3000, 6000), (6000, 11000), (11000, 18000)]
    static let zoneCenters: [Double] = [100, 250, 700, 2000, 4000, 8000, 14000]

    override func draw(_ r: NSRect) {
        Theme.bg.setFill(); bounds.fill()
        let w = bounds.width
        Theme.draw(title, at: NSPoint(x: 20, y: 14), size: 14, color: Theme.text, weight: .medium, align: .left)
        Theme.draw(sub, at: NSPoint(x: 20, y: 34), size: 11, color: Theme.dim, align: .left)
        // grafico
        let g = NSRect(x: 60, y: 62, width: w - 90, height: 200)
        Theme.panel.setFill(); NSBezierPath(rect: g).fill()
        func x(_ f: Double) -> CGFloat { g.minX + CGFloat(log10(f / 30) / log10(18000.0 / 30)) * g.width }
        func y(_ db: Double) -> CGFloat { g.midY - CGFloat(max(-12, min(12, db)) / 12) * g.height / 2 }
        Theme.line.setStroke()
        for db in [-12.0, -6, 0, 6, 12] {
            let p = NSBezierPath(); p.move(to: NSPoint(x: g.minX, y: y(db))); p.line(to: NSPoint(x: g.maxX, y: y(db))); p.lineWidth = db == 0 ? 1.2 : 0.5; p.stroke()
            Theme.draw(String(format: "%+.0f", db).replacingOccurrences(of: "-", with: "−"), at: NSPoint(x: g.minX - 30, y: y(db) - 7), size: 10, align: .left)
        }
        for (f, l) in ConfrontoPage.marks {
            Theme.line.setStroke()
            let p = NSBezierPath(); p.move(to: NSPoint(x: x(f), y: g.minY)); p.line(to: NSPoint(x: x(f), y: g.maxY)); p.lineWidth = f == 100 || f == 1000 || f == 10000 ? 0.6 : 0.25; p.stroke()
            Theme.draw(l, at: NSPoint(x: x(f), y: g.maxY + 8), size: 10)
        }
        for (i, e) in Self.zoneEdges.enumerated() where i < zones.count {
            let cx = (x(e.0) + x(e.1)) / 2, v = zones[i]
            let col: NSColor = v > 1.5 ? Theme.amber : v < -1.5 ? Theme.accent : Theme.dim
            Theme.draw(Self.zoneNames[i], at: NSPoint(x: cx, y: g.minY + 4), size: 10, color: Theme.dim)
            Theme.draw(zoneText(i), at: NSPoint(x: cx, y: g.minY + 17), size: 12, color: col, weight: .medium)
        }
        if curve.count > 1 {
            let p = NSBezierPath()
            for (i, c) in curve.enumerated() { let pt = NSPoint(x: x(c.f), y: y(c.db)); if i == 0 { p.move(to: pt) } else { p.line(to: pt) } }
            Theme.accent.setStroke(); p.lineWidth = 2; p.stroke()
        }
        Theme.draw("Tales rispetto a Parmenide (dB, misurato dal vivo)", at: NSPoint(x: g.maxX, y: 44), size: 10, align: .right)
        if let v = volDb { Theme.draw(String(format: "volume %+.1f dB", v).replacingOccurrences(of: "-", with: "−"), at: NSPoint(x: g.maxX - 8, y: g.maxY - 18), size: 11, color: abs(v) > 1 ? Theme.amber : Theme.dim, align: .right) }
        if !note.isEmpty { Theme.draw(note, at: NSPoint(x: g.midX, y: g.midY - 8), size: 13, color: Theme.text) }
        // chi aggiunge
        var yy: CGFloat = 288
        Theme.draw("CHI AGGIUNGE E CHI NO (dB, rispetto a 1 kHz)", at: NSPoint(x: 20, y: yy), size: 11, color: Theme.text, weight: .medium, align: .left)
        yy += 20
        let c0: CGFloat = 250, cw = (w - c0 - 20) / CGFloat(Self.zoneNames.count)
        for (i, n) in Self.zoneNames.enumerated() { Theme.draw(n, at: NSPoint(x: c0 + cw * (CGFloat(i) + 0.5), y: yy), size: 10) }
        yy += 16
        for row in rows {
            Theme.draw(row.name, at: NSPoint(x: 20, y: yy), size: 11, color: Theme.text, align: .left)
            for (i, v) in row.v.enumerated() where i < Self.zoneNames.count {
                let col: NSColor = v > 1 ? Theme.amber : v < -1 ? Theme.accent : Theme.dim
                Theme.draw(abs(v) < 0.25 ? "·" : String(format: "%+.1f", v).replacingOccurrences(of: "-", with: "−"), at: NSPoint(x: c0 + cw * (CGFloat(i) + 0.5), y: yy), size: 11, color: col)
            }
            yy += 17
        }
        // cosa servirebbe
        yy += 10
        Theme.draw("COSA SERVIREBBE", at: NSPoint(x: 20, y: yy), size: 11, color: Theme.text, weight: .medium, align: .left)
        yy += 20
        for a in advice {
            let s = NSAttributedString(string: "•  " + a, attributes: [.font: Theme.font(12, .regular), .foregroundColor: Theme.text])
            let rr = s.boundingRect(with: NSSize(width: w - 40, height: 80), options: [.usesLineFragmentOrigin])
            s.draw(with: NSRect(x: 20, y: yy, width: w - 40, height: rr.height + 2), options: [.usesLineFragmentOrigin])
            yy += rr.height + 6
        }
        // 0.48.3 la correzione del Laboratorio: stato e ultime scelte (i tasti sono in fondo)
        let by = bounds.height - 150
        Theme.line.setStroke(); let sep = NSBezierPath(); sep.move(to: NSPoint(x: 20, y: by - 8)); sep.line(to: NSPoint(x: w - 20, y: by - 8)); sep.lineWidth = 0.5; sep.stroke()
        Theme.draw("CORREZIONE DEL LABORATORIO (solo il brano in ascolto)", at: NSPoint(x: 20, y: by), size: 11, color: Theme.text, weight: .medium, align: .left)
        let st = NSAttributedString(string: labState, attributes: [.font: Theme.font(12, .medium), .foregroundColor: labState.hasPrefix("Attiva") || labState.hasPrefix("Ferma") ? Theme.amber : Theme.dim])
        st.draw(with: NSRect(x: 20, y: by + 20, width: w - 360, height: 34), options: [.usesLineFragmentOrigin])
        var ly = by + 58
        for l in labLog.suffix(4) { Theme.draw(l, at: NSPoint(x: 20, y: ly), size: 10, color: Theme.dim, align: .left); ly += 14 }
    }
}

/// 0.48.7 la stessa misura dal vivo, in piccolo, nella pagina Odisseo → Cuffia: grafico, numeri, consiglio e correzione
final class ConfrontoMini: FlippedView {
    weak var big: ConfrontoView?
    override func draw(_ r: NSRect) {
        Theme.panel.setFill(); bounds.fill()
        guard let v = big else { return }
        Theme.draw("TALES CONTRO PARMENIDE · DAL VIVO", at: NSPoint(x: 8, y: 6), size: 10, color: Theme.dim, align: .left)
        if let vd = v.volDb { Theme.draw(String(format: "volume %+.1f dB", vd).replacingOccurrences(of: "-", with: "−"), at: NSPoint(x: bounds.width - 8, y: 6), size: 10, color: abs(vd) > 1 ? Theme.amber : Theme.dim, align: .right) }
        let g = NSRect(x: 30, y: 24, width: bounds.width - 40, height: 70)
        func x(_ f: Double) -> CGFloat { g.minX + CGFloat(log10(f / 30) / log10(18000.0 / 30)) * g.width }
        func y(_ db: Double) -> CGFloat { g.midY - CGFloat(max(-12, min(12, db)) / 12) * g.height / 2 }
        Theme.line.setStroke()
        for db in [-6.0, 0, 6] { let p = NSBezierPath(); p.move(to: NSPoint(x: g.minX, y: y(db))); p.line(to: NSPoint(x: g.maxX, y: y(db))); p.lineWidth = db == 0 ? 1 : 0.4; p.stroke()
            Theme.draw(String(format: "%+.0f", db).replacingOccurrences(of: "-", with: "−"), at: NSPoint(x: g.minX - 24, y: y(db) - 6), size: 9, align: .left) }
        if v.curve.count > 1 {
            let p = NSBezierPath()
            for (i, c) in v.curve.enumerated() { let pt = NSPoint(x: x(c.f), y: y(c.db)); if i == 0 { p.move(to: pt) } else { p.line(to: pt) } }
            Theme.accent.setStroke(); p.lineWidth = 1.6; p.stroke()
        } else if !v.note.isEmpty { Theme.draw(v.note, at: NSPoint(x: g.midX, y: g.midY - 7), size: 11, color: Theme.text) }
        for (i, e) in ConfrontoView.zoneEdges.enumerated() where i < v.zones.count {
            let cx = (x(e.0) + x(e.1)) / 2, z = v.zones[i]
            Theme.draw(ConfrontoView.zoneNames[i], at: NSPoint(x: cx, y: g.maxY + 2), size: 9)
            Theme.draw(v.zoneText(i), at: NSPoint(x: cx, y: g.maxY + 13), size: 10, color: z > 1.5 ? Theme.amber : z < -1.5 ? Theme.accent : Theme.dim, weight: .medium)
        }
        let first = v.advice.first ?? ""
        let s = NSAttributedString(string: first, attributes: [.font: Theme.font(11, .regular), .foregroundColor: Theme.text])
        s.draw(with: NSRect(x: 8, y: g.maxY + 30, width: bounds.width - 16, height: max(30, bounds.height - g.maxY - 64)), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        let l = NSAttributedString(string: "Correzione: " + v.labState, attributes: [.font: Theme.font(10, .medium), .foregroundColor: v.labState.hasPrefix("Attiva") || v.labState.hasPrefix("Ferma") ? Theme.amber : Theme.dim])
        l.draw(with: NSRect(x: 8, y: bounds.height - 30, width: bounds.width - 16, height: 28), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}

/// 0.48.9 la misura dal vivo a pagina intera in Odisseo: grafico in alto, sotto a sinistra chi aggiunge, a destra cosa servirebbe e la correzione
final class ConfrontoPage: FlippedView {
    weak var big: ConfrontoView?
    static let marks: [(Double, String)] = [(50.0, "50"), (100.0, "100"), (200.0, "200"), (500.0, "500"), (1000.0, "1k"), (2000.0, "2k"), (5000.0, "5k"), (10000.0, "10k")]
    private func t(_ s: String, _ r: NSRect, _ size: CGFloat, _ c: NSColor, _ w: NSFont.Weight = .regular) -> CGFloat {
        let a = NSAttributedString(string: s, attributes: [.font: Theme.font(size, w), .foregroundColor: c])
        let h = a.boundingRect(with: NSSize(width: r.width, height: 400), options: [.usesLineFragmentOrigin]).height
        a.draw(with: NSRect(x: r.minX, y: r.minY, width: r.width, height: min(h + 2, r.height)), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        return min(h + 2, r.height)
    }
    private func head(_ s: String, _ x: CGFloat, _ y: CGFloat) {
        NSAttributedString(string: s, attributes: [.kern: 2.0, .font: Theme.font(10, .regular), .foregroundColor: Theme.dim]).draw(at: NSPoint(x: x, y: y))
    }
    // 0.50.4 il mouse sul grafico: una riga sottile e i numeri di quella zona, nella riga del titolo
    private var mouseX: CGFloat?
    private var plot: NSRect { NSRect(x: 62, y: 32, width: bounds.width - 90, height: 124) }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow], owner: self))
    }
    override func mouseMoved(with e: NSEvent) {
        let p: NSPoint = convert(e.locationInWindow, from: nil)
        let now: CGFloat? = plot.contains(p) ? p.x : nil
        if now != mouseX { mouseX = now; needsDisplay = true }
    }
    override func mouseExited(with e: NSEvent) { if mouseX != nil { mouseX = nil; needsDisplay = true } }
    private static func db1(_ v: Double, sign: Bool = false) -> String {
        String(format: sign ? "%+.1f" : "%.1f", v).replacingOccurrences(of: "-", with: "−").replacingOccurrences(of: ".", with: ",")
    }
    /// la zona (terzo d'ottava) sotto il mouse, scritta per esteso
    private func hover(_ v: ConfrontoView, _ mx: CGFloat, _ g: NSRect) -> String {
        let f: Double = 30 * pow(600.0, Double((mx - g.minX) / g.width))
        guard let i = v.specIn.indices.min(by: { abs(log(v.specIn[$0].f / f)) < abs(log(v.specIn[$1].f / f)) }), i < v.specOut.count else { return "" }
        let c: Double = v.specIn[i].f, a: Double = v.specIn[i].db, b: Double = v.specOut[i].db
        let hz: String = c < 1000 ? String(format: "%.0f Hz", c) : Self.db1(c / 1000) + " kHz"
        return hz + ":  disco " + Self.db1(a) + "  ·  Tales " + Self.db1(b) + " dB"
    }
    override func draw(_ r: NSRect) {
        guard let v = big else { return }
        let w = bounds.width
        head("TALES CONTRO PARMENIDE · DAL VIVO", 0, 2)
        // 0.50.3 titolo e cantante tolti: sono gia' in alto, accanto alla copertina
        if let vd = v.volDb { Theme.draw(String(format: "volume %+.1f dB", vd).replacingOccurrences(of: "-", with: "−"), at: NSPoint(x: w, y: 9), size: 11, color: abs(vd) > 1 ? Theme.amber : Theme.dim, align: .right) }
        // grafico
        let g = plot
        Theme.panel.setFill(); NSBezierPath(rect: g).fill()
        func x(_ f: Double) -> CGFloat { g.minX + CGFloat(log10(f / 30) / log10(18000.0 / 30)) * g.width }
        func y(_ db: Double) -> CGFloat { g.midY - CGFloat(max(-12, min(12, db)) / 12) * g.height / 2 }
        Theme.line.setStroke()
        let two = v.specIn.count > 1 && v.specOut.count > 1   // 0.48.9 i due suoni veri: scala a sinistra; la differenza: scala a destra
        for (k, db) in [-12.0, -6, 0, 6, 12].enumerated() {
            Theme.line.setStroke()   // le scritte cambiano il colore: la griglia era diventata arancio
            let p = NSBezierPath(); p.move(to: NSPoint(x: g.minX, y: y(db))); p.line(to: NSPoint(x: g.maxX, y: y(db))); p.lineWidth = db == 0 && !two ? 1.2 : 0.4; p.stroke()
            let left = two ? String(format: "%.0f", v.specTop - 12.0 * Double(4 - k)) : String(format: "%+.0f", db)
            Theme.draw(left.replacingOccurrences(of: "-", with: "−"), at: NSPoint(x: g.minX - 5, y: y(db)), size: 9, color: Theme.dim, align: .right)
            if two { Theme.draw(String(format: "%+.0f", db).replacingOccurrences(of: "-", with: "−"), at: NSPoint(x: g.maxX + 2, y: y(db)), size: 9, color: Theme.amber, align: .left) }
        }
        if two {   // 0.50.4 numeri e parole: ogni fascia di 12 dB ha il suo nome, rispetto al punto piu' forte del brano
            for (k, name) in ["forte", "medio", "piano", "quasi niente"].enumerated() {
                Theme.draw(name, at: NSPoint(x: g.minX - 5, y: g.minY + g.height * (CGFloat(k) + 0.5) / 4), size: 9, color: Theme.text, align: .right)
            }
            if let mx = mouseX {
                Theme.dim.setStroke()
                let p = NSBezierPath(); p.move(to: NSPoint(x: mx, y: g.minY)); p.line(to: NSPoint(x: mx, y: g.maxY)); p.lineWidth = 0.6; p.stroke()
                Theme.draw(hover(v, mx, g), at: NSPoint(x: 300, y: 9), size: 11, color: Theme.text, align: .left)
            }
        }
        for (f, l) in Self.marks {   // 0.49.2 le frequenze sotto il grafico
            Theme.line.setStroke()
            let p = NSBezierPath(); p.move(to: NSPoint(x: x(f), y: g.minY)); p.line(to: NSPoint(x: x(f), y: g.maxY)); p.lineWidth = f == 100 || f == 1000 || f == 10000 ? 0.6 : 0.25; p.stroke()
            Theme.draw(l, at: NSPoint(x: x(f), y: g.maxY + 8), size: 9, color: Theme.dim)
        }
        // 0.48.9 i due suoni veri (grigio Parmenide, azzurro Tales a volume pari) e, sottile, la differenza (scala a destra)
        if two {
            func ys(_ db: Double) -> CGFloat { g.minY + CGFloat(min(1, max(0, (v.specTop - db) / 48))) * g.height }   // specTop in alto, 48 dB sotto in basso
            for (spec, col, lw) in [(v.specIn, Theme.dim, CGFloat(1.8)), (v.specOut, Theme.accent, CGFloat(1.8))] {   // 0.48.9 stesso spessore: il grigio piu' grosso sembrava sempre sopra
                let p = NSBezierPath()
                for (i, c) in spec.enumerated() { let pt = NSPoint(x: x(c.f), y: ys(c.db)); if i == 0 { p.move(to: pt) } else { p.line(to: pt) } }
                col.setStroke(); p.lineWidth = lw; p.stroke()
            }
        }
        if v.curve.count > 1 {
            let p = NSBezierPath()
            for (i, c) in v.curve.enumerated() { let pt = NSPoint(x: x(c.f), y: y(c.db)); if i == 0 { p.move(to: pt) } else { p.line(to: pt) } }
            (two ? Theme.amber : Theme.accent).setStroke(); p.lineWidth = two ? 1.2 : 2; p.stroke()
        }
        if two {
            // 0.50.3 sopra il grafico: dentro finivano sulle curve
            Theme.draw("grigio: il disco · azzurro: Tales · volume vero (0 dB = massimo digitale)", at: NSPoint(x: g.minX, y: g.minY - 9), size: 10, color: Theme.dim, align: .left)
            Theme.draw("arancio: quanto cambia Tales, a volume pari", at: NSPoint(x: g.maxX, y: g.minY - 9), size: 10, color: Theme.amber, align: .right)
        }
        if !v.note.isEmpty { Theme.draw(v.note, at: NSPoint(x: g.midX, y: g.midY - 8), size: 13, color: Theme.text) }
        for (i, e) in ConfrontoView.zoneEdges.enumerated() where i < v.zones.count {
            let cx = (x(e.0) + x(e.1)) / 2, z = v.zones[i]
            Theme.draw(ConfrontoView.zoneNames[i], at: NSPoint(x: cx, y: g.maxY + 22), size: 10, color: Theme.dim)
            Theme.draw(v.zoneText(i), at: NSPoint(x: cx, y: g.maxY + 36), size: 12, color: z > 1.5 ? Theme.amber : z < -1.5 ? Theme.accent : Theme.dim, weight: .medium)
        }
        // sotto a sinistra: chi aggiunge
        let top: CGFloat = g.maxY + 52, lw: CGFloat = 380
        head("CHI AGGIUNGE (dB rispetto a 1 kHz)", 0, top)
        let c0: CGFloat = 132, cw = (lw - c0) / CGFloat(ConfrontoView.zoneNames.count)
        for (i, n) in ConfrontoView.zoneNames.enumerated() { Theme.draw(String(n.prefix(4)), at: NSPoint(x: c0 + cw * (CGFloat(i) + 0.5), y: top + 18), size: 9, color: Theme.dim) }
        var yy = top + 34
        let pitch = min(17, 134 / CGFloat(max(1, v.rows.count)))   // 0.49.6 sotto c'e' OK automatico: tante righe si stringono
        for row in v.rows {
            let short = row.name.replacingOccurrences(of: "Correzione del Laboratorio", with: "Correzione").components(separatedBy: " (").first ?? row.name
            let nm = short.components(separatedBy: " «").first ?? short
            Theme.draw(nm, at: NSPoint(x: 0, y: yy), size: 11, color: Theme.text, align: .left)
            for (i, z) in row.v.enumerated() where i < ConfrontoView.zoneNames.count {
                Theme.draw(abs(z) < 0.25 ? "·" : String(format: "%+.1f", z).replacingOccurrences(of: "-", with: "−"), at: NSPoint(x: c0 + cw * (CGFloat(i) + 0.5), y: yy), size: 10, color: z > 1 ? Theme.amber : z < -1 ? Theme.accent : Theme.dim)
            }
            yy += pitch
        }
        // sotto a destra: cosa servirebbe e la correzione
        let rx: CGFloat = 400, rw = w - rx
        Theme.line.setStroke(); let sep = NSBezierPath(); sep.move(to: NSPoint(x: rx - 10, y: top)); sep.line(to: NSPoint(x: rx - 10, y: bounds.height - 4)); sep.lineWidth = 0.5; sep.stroke()
        head("COSA SERVIREBBE", rx, top)
        var ay = top + 18
        let labTop: CGFloat = bounds.height - 128
        for a in v.advice {
            guard ay < labTop - 14 else { break }
            ay += t("•  " + a, NSRect(x: rx, y: ay, width: rw, height: labTop - 6 - ay), 11.5, Theme.text) + 5
        }
        head("CORREZIONE DEL BRANO IN ASCOLTO", rx, labTop)
        let on = v.labState.hasPrefix("Attiva") || v.labState.hasPrefix("Ferma")
        var ly = labTop + 16 + t(v.labState, NSRect(x: rx, y: labTop + 16, width: rw, height: 48), 11.5, on ? Theme.amber : Theme.dim, .medium)
        let roomy = ly - labTop < 50   // 0.49.6 righe lunghe su due righe, non troncate
        for l in v.labLog.suffix(roomy ? 2 : 1) where bounds.height - 38 - ly >= 12 { ly += t(l, NSRect(x: rx, y: ly, width: rw, height: min(27, bounds.height - 38 - ly)), 10, Theme.dim) }
    }
}

final class Confronto: NSObject, NSWindowDelegate {
    static let shared = Confronto()
    /// guadagno (dB) di un filtro dei tuoi o del Consigliere alla frequenza f
    static func ufDb(_ u: UserFilter, _ f: Double) -> Double {
        guard u.enabled else { return 0 }
        switch u.type {
        case 0: return Filter(type: "peaking", freq: u.freq, gain: u.gain, q: u.q).dbAt(f)
        case 1, 2:
            let A = pow(10, u.gain / 40), s = max(0.1, min(1, u.slope))
            let q = 1 / sqrt(max(0.01, (A + 1 / A) * (1 / s - 1) + 2))
            return Filter(type: u.type == 1 ? "lowshelf" : "highshelf", freq: u.freq, gain: u.gain, q: q).dbAt(f)
        case 3: let nn = Double(max(6, u.order)) / 6; return -10 * log10(1 + pow(u.freq / f, 2 * nn))
        case 4: let nn = Double(max(6, u.order)) / 6; return -10 * log10(1 + pow(f / u.freq, 2 * nn))
        default: return 0
        }
    }
    weak var app: AppController?
    private var win: NSPanel?
    private let view = ConfrontoView(frame: NSRect(x: 0, y: 0, width: 900, height: 780))
    private var timer: Timer?
    let mini = ConfrontoMini(frame: .zero)   // 0.48.7 (non piu' usata in pagina)
    let page = ConfrontoPage(frame: .zero)   // 0.48.9 pagina Odisseo → Dal vivo
    var miniOn = false
    /// la pagina Odisseo → Cuffia si apre o si chiude: misura anche senza la finestra grande
    func miniShown(_ on: Bool, _ a: AppController) {
        app = a; miniOn = on; mini.big = view; page.big = view
        if on { ensureTimer(); tick() } else if !(win?.isVisible ?? false) { timer?.invalidate(); timer = nil }
    }
    private func ensureTimer() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
    }
    /// i tre tasti anche dalla pagina Odisseo
    @objc func labButtonMini(_ b: NSButton) { labButton(b) }
    private var pIn: [Double] = [], pOut: [Double] = [], key = ""
    private static let n = 16384
    private static let centers: [Double] = (0..<28).map { 31.5 * pow(2, Double($0) / 3) }   // terzi d'ottava, 31,5 Hz .. 16 kHz

    func show(_ a: AppController) {
        app = a
        if win == nil {
            let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 900, height: 780), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            p.title = "Tales contro Parmenide · dal vivo"
            p.isReleasedWhenClosed = false; p.hidesOnDeactivate = false; p.delegate = self
            p.appearance = NSAppearance(named: .darkAqua); p.backgroundColor = Theme.bg
            view.autoresizingMask = [.width, .height]
            p.contentView = view
            let tips = ["Mette la proposta solo sul brano in ascolto (dopo Inizia), a volume pari. Al brano dopo si toglie.",
                            "Mette la proposta su questo brano e poi corregge da sola ogni brano nuovo (playlist), finché non premi Stop o Annulla. Volume pari.",
                            "Salta: questo suggerimento no. Il brano resta senza correzione e non se la riprende; con «A tutti i brani» si va avanti col prossimo. Dove salti spesso, la correzione impara a fare meno.",
                            "Un passo indietro a ogni pressione (correzione di un brano, Salta, Stop, Applica), fino a com'era prima del primo Applica.",
                            "Stop: niente più analisi. Una correzione già messa resta su questo brano e al prossimo si toglie.",
                            "Inizia: ascolto ogni brano 30 secondi e ti propongo cosa migliorare. Non cambio niente finché non premi Applica al brano o A tutti i brani.",
                            "Fatto: quello che chiedeva il Laboratorio l'hai già regolato tu. Le tue regolazioni restano e su questo brano non chiede altro. Annulla toglie il segno."]
            var bx: CGFloat = 900 - 464
            for (i, (t, tag, wd)) in [("Applica al brano", 0, CGFloat(128)), ("A tutti i brani", 3, CGFloat(118)), ("Salta", 4, CGFloat(60)), ("Annulla", 2, CGFloat(70)), ("Stop", 1, CGFloat(56)), ("Inizia", 5, CGFloat(64)), ("Fatto", 6, CGFloat(64))].enumerated() {
                if tag == 5 { bx = 20 }   // Inizia e Fatto a sinistra
                let b = NSButton(title: t, target: self, action: #selector(labButton(_:)))
                b.tag = tag; b.bezelStyle = .rounded; b.toolTip = tips[i]
                b.frame = NSRect(x: bx, y: 780 - 150 + 16, width: wd, height: 28); bx += wd + 4
                b.autoresizingMask = [.minXMargin, .minYMargin]
                view.addSubview(b)
            }
            p.center()
            win = p
        }
        mini.big = view; page.big = view
        tick()
        ensureTimer()
        win?.makeKeyAndOrderFront(nil)
    }
    func windowWillClose(_ n: Notification) { if !miniOn { timer?.invalidate(); timer = nil } }

    // FFT radice 2 (ricorsione evitata): potenza per bin con finestra di Hann
    private var tw: [Double] = [], hann: [Double] = []
    private func power(_ a: [Float], _ b: [Float]) -> [Double] {
        let n = Self.n
        if hann.count != n {
            hann = (0..<n).map { 0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(n)) }
            tw = (0..<n / 2).flatMap { k -> [Double] in let t = -2 * Double.pi * Double(k) / Double(n); return [cos(t), sin(t)] }
        }
        var out = [Double](repeating: 0, count: n / 2)
        for src in [a, b] where src.count >= n {
            var re = [Double](repeating: 0, count: n), im = [Double](repeating: 0, count: n)
            var j = 0
            for i in 0..<n {   // ordine dei bit invertito
                re[j] = Double(src[i]) * hann[i]
                var m = n >> 1
                while m >= 1 && (j & m) != 0 { j ^= m; m >>= 1 }
                j |= m
            }
            var len = 2
            while len <= n {
                let half = len / 2, step = n / len
                var s = 0
                while s < n {
                    for k in 0..<half {
                        let wr = tw[2 * k * step], wi = tw[2 * k * step + 1]
                        let a1 = s + k, b1 = a1 + half
                        let tr = re[b1] * wr - im[b1] * wi, ti = re[b1] * wi + im[b1] * wr
                        re[b1] = re[a1] - tr; im[b1] = im[a1] - ti
                        re[a1] += tr; im[a1] += ti
                    }
                    s += len
                }
                len <<= 1
            }
            for k in 0..<n / 2 { out[k] += re[k] * re[k] + im[k] * im[k] }
        }
        return out
    }

    /// guadagno in potenza di un biquad a 48 kHz (a0 = 1)
    private static func biquadPow(_ b0: Double, _ b1: Double, _ b2: Double, _ a1: Double, _ a2: Double, _ f: Double) -> Double {
        let w: Double = 2 * Double.pi * f / 48000
        let c1: Double = cos(w), s1: Double = sin(w), c2: Double = cos(2 * w), s2: Double = sin(2 * w)
        let nr: Double = b0 + b1 * c1 + b2 * c2
        let ni: Double = b1 * s1 + b2 * s2
        let dr: Double = 1 + a1 * c1 + a2 * c2
        let di: Double = a1 * s1 + a2 * s2
        return (nr * nr + ni * ni) / max(1e-30, dr * dr + di * di)
    }
    /// 0.49.2 media (dB) in ogni zona della tabella, rispetto a un riferimento
    private static func zoneMeans(_ c: [Double], minus ref: Double) -> [Double] {
        var out: [Double] = []
        for e in ConfrontoView.zoneEdges {
            var sum = 0.0, cnt = 0.0
            for (i, f) in centers.enumerated() where f >= e.0 && f < e.1 { sum += c[i] - ref; cnt += 1 }
            out.append(cnt > 0 ? sum / cnt : 0)
        }
        return out
    }
    /// 0.49.1 peso K (BS.1770): quanto conta ogni frequenza nel volume che si sente
    private static func kWeight(_ f: Double) -> Double {
        let shelf = biquadPow(1.53512485958697, -2.69169618940638, 1.19839281085285, -1.69065929318241, 0.73248077421585, f)
        let high = biquadPow(1, -2, 1, -1.99004745483398, 0.99007225036621, f)
        return shelf * high
    }
    private func tick() {
        guard let a = app else { return }
        let album: String = a.lastAlbum.isEmpty ? "" : " · " + a.lastAlbum
        view.title = (a.nowPlaying.isEmpty ? "Audio dal Mac" : a.nowPlaying) + album
        let r = a.advResult
        view.sub = r.ready ? "Genere: \(r.scene)" + (r.why.isEmpty ? "" : " · " + r.why) : "Genere: sto ascoltando…"
        let song: String = a.nowPlaying
        if song != key { key = song; pIn = []; pOut = [] }   // brano nuovo: si riparte
        guard a.audio.running, a.powered else { view.note = "Tales non sta suonando"; view.curve = []; view.zones = []; view.volDb = nil; view.specIn = []; view.specOut = []; fill(a, nil); view.needsDisplay = true; mini.needsDisplay = true; page.needsDisplay = true; return }
        if a.bypass { view.note = "Parmenide acceso: l'uscita è l'originale"; view.curve = []; view.zones = []; view.volDb = nil; view.specIn = []; view.specOut = []; fill(a, nil); view.needsDisplay = true; mini.needsDisplay = true; page.needsDisplay = true; return }
        view.note = ""
        let st = a.audio.recentStereo(Self.n)
        let pi = power(st.inL, st.inR), po = power(st.outL, st.outR)
        let fs = max(8000, a.audio.sampleRate), binHz = fs / Double(Self.n)
        var bi: [Double] = [], bo: [Double] = []
        for c in Self.centers {
            let lo = Int(c / pow(2, 1.0 / 6) / binHz), hi = max(lo + 1, Int(c * pow(2, 1.0 / 6) / binHz))
            var si = 0.0, so = 0.0
            for k in max(1, lo)..<min(pi.count, hi) { si += pi[k]; so += po[k] }
            bi.append(si); bo.append(so)
        }
        let loud = bi.reduce(0, +) > 1e-9
        if loud {   // media che scorre (~10 s): si legge senza saltare
            if pIn.count != bi.count { pIn = bi; pOut = bo }
            else { for i in 0..<bi.count { pIn[i] += (bi[i] - pIn[i]) * 0.12; pOut[i] += (bo[i] - pOut[i]) * 0.12 } }
        }
        guard !pIn.isEmpty else { view.note = "In attesa di musica…"; fill(a, nil); view.needsDisplay = true; mini.needsDisplay = true; page.needsDisplay = true; return }
        let tin = pIn.reduce(0, +)
        // 0.49.1 volume pari come lo sente l'orecchio (pesi K, BS.1770): con la somma semplice comandavano i bassi,
        // e bastava aggiungerne un po' perche' tutta la curva azzurra finisse sotto la grigia
        var kin = 0.0, kout = 0.0
        for (i, c) in Self.centers.enumerated() { let w = Self.kWeight(c); kin += pIn[i] * w; kout += pOut[i] * w }
        let vol = 10 * log10(max(1e-30, kout) / max(1e-30, kin))
        view.volDb = vol
        var cv: [(f: Double, db: Double)] = []
        for (i, c) in Self.centers.enumerated() where pIn[i] > tin * 1e-7 { cv.append((c, 10 * log10(max(1e-30, pOut[i]) / max(1e-30, pIn[i])) - vol)) }
        view.curve = cv
        // 0.50.3 i due spettri, in terzi d'ottava, col volume vero: 0 dB = un suono puro al massimo digitale su tutti e due i canali (come le barre IN e OUT)
        // somma delle potenze di quel suono con finestra di Hann, due canali: 3/16 n^2
        let full: Double = 10 * log10(3.0 / 16.0 * Double(Self.n) * Double(Self.n))
        let high: Double = 10 * log10(max(1e-30, max(pIn.max() ?? 0, pOut.max() ?? 0))) - full
        // la scala si sposta a passi di 6 dB, e solo quando serve: i numeri non ballano
        if high > view.specTop || high < view.specTop - 10 { view.specTop = max(-96, (high / 6).rounded(.up) * 6) + 0.0 }   // + 0.0: niente «−0»
        view.specIn = Self.centers.enumerated().filter { pIn[$0.offset] > tin * 1e-7 }.map { ($0.element, 10 * log10(max(1e-30, pIn[$0.offset])) - full) }
        view.specOut = Self.centers.enumerated().filter { pIn[$0.offset] > tin * 1e-7 }.map { ($0.element, 10 * log10(max(1e-30, pOut[$0.offset])) - full) }
        var zs: [Double] = [], mute: Set<Int> = []
        for (zi, e) in ConfrontoView.zoneEdges.enumerated() {
            var si = 0.0, so = 0.0
            // 0.49.6 dove l'originale e' vuoto (video, streaming ridotto) si divideva per quasi zero: «+38,6 dB» di aria che non c'era
            for (i, c) in Self.centers.enumerated() where c >= e.0 && c < e.1 && pIn[i] > tin * 1e-6 { si += pIn[i]; so += pOut[i] }
            if si <= 0 { mute.insert(zi) }
            zs.append(si > 0 ? 10 * log10(max(1e-30, so) / si) - vol : 0)
        }
        view.zoneMute = mute
        view.zones = zs
        fill(a, zs)
        view.needsDisplay = true; mini.needsDisplay = true; page.needsDisplay = true
    }

    /// chi aggiunge e cosa servirebbe
    private func fill(_ a: AppController, _ zs: [Double]?) {
        func uf(_ u: UserFilter, _ f: Double) -> Double { Confronto.ufDb(u, f) }
        var known = [Double](repeating: 0, count: Self.centers.count)   // 0.49.2 somma di quello che la tabella sa spiegare
        func row(_ name: String, _ g: (Double) -> Double) -> ConfrontoView.Row? {
            // 0.49.2 media sulla zona intera, non solo il centro: un taglio stretto (es. −12 dB a 5 kHz) prima non si vedeva
            let c: [Double] = Self.centers.map { g($0) }
            for i in 0..<c.count { known[i] += c[i] }
            let v = Self.zoneMeans(c, minus: g(1000))
            return v.contains(where: { abs($0) >= 0.25 }) ? ConfrontoView.Row(name: name, v: v) : nil
        }
        var rows: [ConfrontoView.Row] = []
        let cur = a.cur
        if !cur.profile.filters.isEmpty && !a.hpMute {
            var fl = cur.profile.filters.filter { $0.enabled }
            fl += a.profExtra
            if let r = row("Profilo cuffia «\(cur.profile.name)»", { f in fl.reduce(0.0) { $0 + $1.dbAt(f) } }) { rows.append(r) }
        }
        if let r = row("Filtri del Consigliere", { f in cur.advisor.reduce(0.0) { $0 + uf($1, f) } }) { rows.append(r) }
        if let r = row("I miei filtri", { f in cur.filters.reduce(0.0) { $0 + uf($1, f) } }) { rows.append(r) }
        let bf = Presets.bandFreqs
        if cur.gains.contains(where: { abs($0) >= 0.25 }), let r = row("Bande (Ipazia)", { f in
            guard let i = bf.indices.min(by: { abs(log(bf[$0] / f)) < abs(log(bf[$1] / f)) }), i < cur.gains.count else { return 0 }
            return cur.gains[i] }) { rows.append(r) }
        let lab = a.labChain
        if let r = row("Correzione del Laboratorio", { f in lab.reduce(0.0) { $0 + $1.dbAt(f) } }) { rows.append(r) }
        let extra = a.dioFilters + a.tirFront
        if let r = row(a.dio != nil ? "Dioniso «\(a.dio?.name ?? "")»" : "Tiranno", { f in extra.reduce(0.0) { $0 + $1.dbAt(f) } }) { rows.append(r) }
        var fr = Self.centers + [1000], gout = [Double](repeating: 0, count: fr.count)
        eqc_group_response(a.audio.dsp, Int32(EQC_GROUP_DSP), &fr, &gout, Int32(fr.count))
        let names: [String] = a.dioDspNames + a.autoDspNames.filter { !a.dioDspNames.contains($0) }
        let dspName: String = "DSP" + (names.isEmpty ? "" : " (" + names.joined(separator: ", ") + ")")
        let g1k = gout[fr.count - 1]
        for i in 0..<Self.centers.count { known[i] += gout[i] }
        let dv = Self.zoneMeans(Array(gout.prefix(Self.centers.count)), minus: g1k)
        if dv.contains(where: { abs($0) >= 0.25 }) { rows.append(ConfrontoView.Row(name: dspName, v: dv)) }
        else if !names.isEmpty { rows.append(ConfrontoView.Row(name: dspName + ": sala e spazio, non cambiano l'equilibrio", v: dv)) }
        // 0.49.4 punti, Palette, toni e DAC ognuno con la sua riga
        let pts: [Filter] = cur.points.filter { !$0.isFlat }.map { $0.filter }
        if let r = row("Punti (Bande)", { f in pts.reduce(0.0) { $0 + $1.dbAt(f) } }) { rows.append(r) }
        for q in a.colorParts(Self.centers) where q.v.count == Self.centers.count {
            for i in 0..<q.v.count { known[i] += q.v[i] }
            let pv = Self.zoneMeans(q.v, minus: 0)
            if pv.contains(where: { abs($0) >= 0.25 }) { rows.append(ConfrontoView.Row(name: q.name, v: pv)) }
        }
        a.handRefresh()
        // 0.49.2 il resto: quello che si misura e che le righe sopra non spiegano (Palette, Pultec, nastro, armoniche, Timbro)
        if zs != nil, pIn.count == Self.centers.count, pOut.count == pIn.count {
            let tot: Double = pIn.reduce(0, +)
            var rest = [Double?](repeating: nil, count: pIn.count)
            for i in 0..<pIn.count where pIn[i] > tot * 1e-6 { 
                let up: Double = max(1e-30, pOut[i]), dn: Double = max(1e-30, pIn[i])
                let meas: Double = 10 * log10(up / dn)
                rest[i] = meas - known[i]
            }
            let near: [Double] = (14...16).compactMap { rest[$0] }   // intorno a 1 kHz
            if !near.isEmpty {
                let ref: Double = near.reduce(0, +) / Double(near.count)
                var rv: [Double] = []
                for e in ConfrontoView.zoneEdges {
                    var sum = 0.0, cnt = 0.0
                    for (i, c) in Self.centers.enumerated() where c >= e.0 && c < e.1 { if let x = rest[i] { sum += x - ref; cnt += 1 } }
                    rv.append(cnt > 0 ? sum / cnt : 0)
                }
                if rv.contains(where: { abs($0) >= 0.7 }) { rows.append(ConfrontoView.Row(name: "Armoniche e resto", v: rv)) }
            }
        }
        view.rows = rows

        // cosa servirebbe
        var adv: [String] = []
        let r = a.advResult
        let sc = Advisor.sceneNames.firstIndex(of: r.scene) ?? 0
        let genre: String = r.ready ? r.scene : "questa musica"
        func who(_ z: Int, _ up: Bool) -> String {
            let best = rows.max(by: { (up ? $0.v[z] : -$0.v[z]) < (up ? $1.v[z] : -$1.v[z]) })
            guard let b = best, up ? b.v[z] > 0.8 : b.v[z] < -0.8 else { return "" }
            return " Il più forte: " + b.name + String(format: " (%+.1f dB).", b.v[z]).replacingOccurrences(of: "-", with: "−")
        }
        // 0.48.7 i consigli guardano quello che servirebbe al brano (lo stesso calcolo della correzione), non la distanza dall'originale:
        // migliorare non vuol dire tornare a Parmenide. Dall'originale si avvisa solo quando ci si allontana molto.
        if let z = zs {
            if let v = view.volDb, abs(v) >= 1.5 { adv.append(String(format: "Volume %+.1f dB rispetto all'originale: il confronto con Parmenide non è alla pari.", v).replacingOccurrences(of: "-", with: "−")) }
            if let dn = a.labDone {   // 0.49.2 l'hai fatto o saltato: non lo richiedo
                adv.append(dn == "fatto" ? "Fatto da te: su questo brano non chiedo altro." : "Saltato da te: su questo brano non lo ripeto.")
            } else if let n = a.labNeed(includeLab: true) {
                if n.parts.isEmpty {
                    adv.append(a.labMode != 0 && !a.labChain.isEmpty ? "La correzione del Laboratorio ha già dato a questo brano quello che serviva." : "Per \(n.genre) è al punto giusto: niente da migliorare di sensibile.")
                } else {
                    adv.append("Servirebbe: " + n.parts.joined(separator: " · ") + (a.labDecidedHere ? ". La correzione questo non lo tocca: puoi farlo tu (Alcmeone · Cuffia o Bande), poi premi Fatto. Oppure Salta." : a.labActive ? ". La correzione lo fa dopo 30 secondi di ascolto." : a.labMode == 4 ? ". Per metterlo: Applica al brano." : ". Premi Inizia e poi Applica: lo fa Tales."))
                }
                for t in n.notes { adv.append(t.prefix(1).uppercased() + t.dropFirst() + ".") }
            } else {
                adv.append("Sto ascoltando il brano: tra poco ti dico cosa servirebbe.")
            }
            let names: [String] = a.dioDspNames + a.autoDspNames
            let hi = max(z[5], z[6]), pres = max(z[3], z[4])
            if hi > 6 { adv.append(String(format: "Attento: gli alti sono +%.1f dB sopra l'originale, alla lunga stancano.", hi) + who(z[5] >= z[6] ? 5 : 6, true)) }
            if pres > 6 { adv.append(String(format: "Attento: la presenza è +%.1f dB sopra l'originale, può diventare dura.", pres) + who(z[3] >= z[4] ? 3 : 4, true)) }
            if z[0] > 7 { adv.append(String(format: "Attento: i bassi sono +%.1f dB sopra l'originale.", z[0]) + who(0, true)) }
            let room = names.contains("Ambiente") || names.contains("Riverbero")
            if room && [1, 2, 3, 4, 5].contains(sc) { adv.append("Ambiente o Riverbero su \(genre): di solito la sala c'è già nel mix, si può togliere.") }
        } else {
            adv.append("Fai suonare un brano con Tales acceso: la misura parte da sola.")
        }
        view.advice = adv
        view.labState = a.labStateText
        view.labLog = a.labLogLines
    }

    // ---- 0.48.3 correzione del Laboratorio ----
    private var labTimer: Timer?
    func resume(_ a: AppController) {
        app = a
        // 0.48.9 a ogni avvio la correzione parte spenta: si accende solo quando premi Applica (le scelte per brano restano salvate)
        if a.labMode != 0 { a.d.set(0, forKey: "labMode"); a.d.removeObject(forKey: "labFilters"); a.d.set("", forKey: "labWords"); a.applySetup() }
        startLab()
    }
    private func startLab() {
        labTimer?.invalidate()
        labTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.app?.labTick() }
    }
    /// 0.49.6 OK automatico: spento, questo brano, tutti i brani
    @objc func labAutoSeg(_ s: NSSegmentedControl) {
        guard let a = app else { return }
        a.labAuto(s.selectedSegment); startLab()
        fill(a, view.zones.isEmpty ? nil : view.zones)
        view.needsDisplay = true; mini.needsDisplay = true; page.needsDisplay = true
    }
    @objc func labButton(_ b: NSButton) {
        guard let a = app else { return }
        switch b.tag {
        case 0: a.labApply(all: false); startLab()
        case 3: a.labApply(all: true); startLab()
        case 1: a.labStop()
        case 4: a.labSkip()
        case 5: a.labStart(); startLab()
        case 6: a.labDid()
        default: a.labUndo()   // 0.48.9 il giro resta: Annulla puo' riportare a una correzione attiva
        }
        fill(a, view.zones.isEmpty ? nil : view.zones)
        view.needsDisplay = true; mini.needsDisplay = true; page.needsDisplay = true
    }
}

extension AppController {
    @objc func confrontoOpen() { Confronto.shared.show(self) }
}
