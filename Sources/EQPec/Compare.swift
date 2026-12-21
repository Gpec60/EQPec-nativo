import AppKit

/// Scheda Confronto (0.12.0): spettro del brano originale (ingresso, prima di EQPec) e con le tue impostazioni (uscita),
/// la differenza in dB, e la diagnosi della distorsione (gia' nel brano o aggiunta da EQPec).
final class CompareView: FlippedView {
    var freqs: [Double] = []
    var inDb: [Double] = [], outDb: [Double] = []
    var diff: [Double] = [], expected: [Double] = []
    static let inColor = Theme.c(150, 150, 150), outColor = Theme.accent
    private func x(_ f: Double) -> CGFloat { 20 + CGFloat(Axis.t(f)) * (bounds.width - 40) }

    override func draw(_ dirtyRect: NSRect) {
        Theme.panel.setFill(); NSBezierPath(roundedRect: bounds, xRadius: 12, yRadius: 12).fill()
        let topH = bounds.height * 0.62, botY = topH + 8, botH = bounds.height - botY - 18
        // griglia frequenze
        for (f, l) in Axis.labels {
            Theme.line.setFill(); NSRect(x: x(f), y: 10, width: 0.5, height: bounds.height - 30).fill()
            Theme.draw(l, at: NSPoint(x: x(f), y: bounds.height - 9), size: 9)
        }
        // sopra: i due spettri (−90..0 dB)
        func ys(_ db: Double) -> CGFloat { 14 + CGFloat(max(0, min(1, -db / 90))) * (topH - 20) }
        for g in [-30.0, -60.0] { Theme.line.setFill(); NSRect(x: 14, y: ys(g), width: bounds.width - 28, height: 0.5).fill(); Theme.draw("\(Int(g))", at: NSPoint(x: 16, y: ys(g) - 7), size: 8, align: .left) }
        func line(_ v: [Double], _ y: (Double) -> CGFloat, _ c: NSColor, _ w: CGFloat, dash: Bool = false) {
            guard v.count == freqs.count, v.count > 1 else { return }
            let p = NSBezierPath(); p.lineWidth = w
            if dash { p.setLineDash([4, 3], count: 2, phase: 0) }
            // curva morbida (Catmull-Rom centripeta semplice): passa esattamente per i valori misurati, senza spigoli
            // tratti separati dove mancano i valori (NaN = li' il brano e' quasi vuoto)
            var seg: [[NSPoint]] = [[]]
            for i in freqs.indices { if v[i].isNaN { if !seg[seg.count - 1].isEmpty { seg.append([]) } } else { seg[seg.count - 1].append(NSPoint(x: x(freqs[i]), y: y(v[i]))) } }
            for pts in seg where pts.count > 1 {
            p.move(to: pts[0])
            for i in 0..<(pts.count - 1) {
                let p0 = pts[max(0, i - 1)], p1 = pts[i], p2 = pts[i + 1], p3 = pts[min(pts.count - 1, i + 2)]
                var c1 = NSPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6)
                var c2 = NSPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6)
                // niente rimbalzi oltre i punti vicini
                let lo = min(p1.y, p2.y), hi = max(p1.y, p2.y)
                c1.y = max(lo, min(hi, c1.y)); c2.y = max(lo, min(hi, c2.y))
                p.curve(to: p2, controlPoint1: c1, controlPoint2: c2)
            }
            }
            c.setStroke(); p.stroke()
        }
        line(inDb, ys, Self.inColor, 1.4)
        line(outDb, ys, Self.outColor, 1.8)
        Theme.draw("— brano originale", at: NSPoint(x: bounds.width - 230, y: 14), size: 10, color: Self.inColor, align: .left)
        Theme.draw("— con le tue impostazioni", at: NSPoint(x: bounds.width - 130, y: 14), size: 10, color: Self.outColor, align: .left)
        // sotto: differenza (uscita − ingresso), ±12 dB, e la curva attesa tratteggiata
        let mid = botY + botH / 2
        func yd(_ d: Double) -> CGFloat { mid - CGFloat(max(-12, min(12, d)) / 12) * (botH / 2) }
        Theme.c(70, 72, 78).setFill(); NSRect(x: 14, y: mid, width: bounds.width - 28, height: 0.5).fill()
        for g in [-6.0, 6.0] { Theme.line.setFill(); NSRect(x: 14, y: yd(g), width: bounds.width - 28, height: 0.5).fill(); Theme.draw(String(format: "%+.0f", g), at: NSPoint(x: 16, y: yd(g) - 6), size: 8, align: .left) }
        line(expected, yd, Theme.dim, 1, dash: true)
        line(diff, yd, Self.outColor, 1.6)
        Theme.draw("differenza in dB (tratteggio: quello che le tue impostazioni dovrebbero fare)", at: NSPoint(x: 24, y: botY + 6), size: 9, align: .left)
    }
}

final class ComparePanel: FlippedView {
    let view = CompareView()
    let summary = label("", 11, Theme.text)
    let diagCheck = NSButton(checkboxWithTitle: "Diagnosi distorsione", target: nil, action: nil)
    let diagText = label("", 11, Theme.text)
    let slow = SlowText(frame: .zero)   // 0.16.10
    private var slowFeed: Timer?
    var onDiag: ((Bool) -> Void)?
    let shapeCheck = NSButton(checkboxWithTitle: "Confronta solo la forma", target: nil, action: nil)
    var shapeOnly: Bool { shapeCheck.state == .on }
    // 0.13.11: di default il Livello (volume totale: Livello, profilo cuffia, Tetto) e' tolto dal disegno, cosi' i rialzi dei filtri si vedono
    let levelCheck = NSButton(checkboxWithTitle: "Mostra anche il Livello", target: nil, action: nil)
    var withLevel: Bool { levelCheck.state == .on }
    private var box: ActionBox?, shapeBox: ActionBox?, levelBox: ActionBox?

    func build() {
        view.frame = NSRect(x: 0, y: 0, width: 768, height: 330); addSubview(view)
        summary.maximumNumberOfLines = 2; summary.lineBreakMode = .byTruncatingTail
        summary.frame = NSRect(x: 4, y: 336, width: 760, height: 32); addSubview(summary)
        diagCheck.font = Theme.font(11, .regular)
        let b = ActionBox { [weak self] s in self?.onDiag?((s as? NSButton)?.state == .on) }; box = b
        diagCheck.target = b; diagCheck.action = #selector(ActionBox.fire(_:))
        diagCheck.toolTip = "Confronta ingresso e uscita togliendo guadagno e curva: quello che resta è distorsione aggiunta"
        diagCheck.frame = NSRect(x: 2, y: 374, width: 200, height: 18); addSubview(diagCheck)
        shapeCheck.font = Theme.font(11, .regular)
        shapeCheck.toolTip = "Toglie il volume medio: le due curve si sovrappongono e vedi solo come cambiano bassi, medi e alti"
        shapeCheck.state = UserDefaults.standard.bool(forKey: "compareShape") ? .on : .off
        let sb = ActionBox { s in UserDefaults.standard.set((s as? NSButton)?.state == .on, forKey: "compareShape") }; shapeBox = sb
        shapeCheck.target = sb; shapeCheck.action = #selector(ActionBox.fire(_:))
        shapeCheck.frame = NSRect(x: 210, y: 374, width: 220, height: 18); addSubview(shapeCheck)
        levelCheck.font = Theme.font(11, .regular)
        levelCheck.toolTip = "Acceso: le curve mostrano anche quanto il Livello, il profilo cuffia e il Tetto alzano o abbassano tutto. Spento: quel volume totale è tolto e vedi solo cosa alzano e abbassano i filtri e il DSP"
        levelCheck.state = UserDefaults.standard.bool(forKey: "compareWithLevel") ? .on : .off
        let lb = ActionBox { s in UserDefaults.standard.set((s as? NSButton)?.state == .on, forKey: "compareWithLevel") }; levelBox = lb
        levelCheck.target = lb; levelCheck.action = #selector(ActionBox.fire(_:))
        levelCheck.frame = NSRect(x: 440, y: 374, width: 220, height: 18); addSubview(levelCheck)
        diagText.maximumNumberOfLines = 5; diagText.lineBreakMode = .byWordWrapping
        diagText.frame = NSRect(x: 4, y: 396, width: 760, height: 84); addSubview(diagText)
        // 0.16.10 testo lento e scorrevole al posto di quello che cambiava ogni secondo
        diagText.isHidden = true
        slow.frame = NSRect(x: 4, y: 394, width: 760, height: 88); addSubview(slow)
        slowFeed = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            let t = self.diagText.stringValue
            if !t.isEmpty { self.slow.push(t) }
        }
    }
}

/// Misure del confronto: medie lente (circa 2 s) in potenza su bande da 1/6 d'ottava.
final class CompareMeter {
    static let fraction = 6
    private(set) var inP: [Double] = [], outP: [Double] = []
    var freqs: [Double] { Axis.points(Spectrum.bandCount(Self.fraction), mid: true) }
    func reset() { inP = []; outP = [] }
    func feed(inDb: [Double], outDb: [Double], k: Double) {
        guard inDb.count == outDb.count, !inDb.isEmpty else { return }
        let i = inDb.map { pow(10, $0 / 10) }, o = outDb.map { pow(10, $0 / 10) }
        if inP.count != i.count { inP = i; outP = o; return }
        for b in 0..<i.count { inP[b] += (i[b] - inP[b]) * k; outP[b] += (o[b] - outP[b]) * k }
    }
    var inDb: [Double] { inP.map { 10 * log10($0 + 1e-14) } }
    var outDb: [Double] { outP.map { 10 * log10($0 + 1e-14) } }

    struct Diagnosis { var addedPct = 0.0; var lines: [String] = []; var gainDb = 0.0 }
    /// differenza misurata meno curva attesa: il guadagno comune (mediana) e' Livello/volume; quello che resta in piu',
    /// dove il brano ha poca energia, e' contenuto nuovo (armoniche, distorsione)
    func diagnose(expected: [Double]) -> Diagnosis {
        var d = Diagnosis()
        let a = inDb, b = outDb
        guard a.count == expected.count, a.count > 10 else { return d }
        var rem: [Double] = []
        for i in 0..<a.count where a[i] > -85 && b[i] > -85 { rem.append(b[i] - a[i] - expected[i]) }
        guard rem.count > 10 else { return d }
        let g = rem.sorted()[rem.count / 2]
        d.gainDb = g
        var extra = 0.0, total = 0.0
        for i in 0..<a.count where b[i] > -95 {
            let want = pow(10, (a[i] + expected[i] + g) / 10), got = pow(10, b[i] / 10)
            total += got
            if got > want * 2 { extra += got - want }   // oltre +3 dB rispetto all'atteso
        }
        d.addedPct = total > 0 ? 100 * sqrt(extra / total) : 0   // come una distorsione armonica (ampiezza)
        return d
    }
}
