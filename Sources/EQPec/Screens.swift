// 0.25.0 Tasto Schermi: al posto dei due strumenti, grafici a sinistra e brano (copertina, testo, chi fa cosa, comandi) a destra.
import AppKit
import EQCore

/// tutto quello che gli schermi mostrano; si riempie da AppController
struct ScreenData {
    var dist: [Double] = []                    // % aggiunta, una misura ogni 2 s (-1 = nessuna misura)
    var dyn: [(Double, Double, Double)] = []   // picchi IN e OUT in dB, e quanto schiaccia il limitatore; uno ogni mezzo secondo
    var press = "", pressBad = false           // 0.25.1 compressione, in parole
    var cover: NSImage?, lyrics = "", song: [(String, String)] = []
    var who: [(String, String, String, NSColor)] = []
    var events: [(String, String)] = []
    var switches: [(String, Bool)] = []
}

private final class ScreenDots: FlippedView {
    var n = 1
    var k = 0 { didSet { needsDisplay = true } }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        for i in 0..<n {
            (i == k ? Front.blue : Front.ivory.withAlphaComponent(0.28)).setFill()
            NSBezierPath(ovalIn: NSRect(x: cx(i) - 3.5, y: 4.7, width: 7, height: 7)).fill()
        }
    }
    static let step: CGFloat = 15
    private func cx(_ i: Int) -> CGFloat { bounds.width - 7 - CGFloat(n - 1 - i) * ScreenDots.step }
    /// 0.45.2 il pallino sotto il mouse; il bersaglio e' piu' grande del disegno
    func at(_ p: NSPoint) -> Int? {
        guard p.y > -9, p.y < 25 else { return nil }
        return (0..<n).first { abs(p.x - cx($0)) <= ScreenDots.step / 2 }
    }
}

/// Uno schermo: clic = pagina dopo
final class ScreenView: FlippedView {
    enum Page { case dist, dyn, freq, wave, harm, hit, song, lyrics, who, switches }
    let pages: [Page]
    var data = ScreenData() { didSet { needsDisplay = true } }
    var onPage: ((Int) -> Void)?, onSwitch: ((Int) -> Void)?
    let bars = HarmBarsView(), hit = ImpulseView()
    private let dots = ScreenDots()
    private var scroll: CGFloat = 0, lyricsShown = ""
    private(set) var k = 0
    var page: Page { pages[k] }
    init(_ p: [Page]) {
        pages = p; super.init(frame: .zero)
        appearance = NSAppearance(named: .darkAqua)
        addSubview(bars); addSubview(hit); addSubview(dots); dots.n = p.count
        toolTip = "Clic su un pallino: quella pagina. Clic altrove: pagina dopo. Tasto destro: pagina prima."
        go(0)
    }
    required init?(coder: NSCoder) { fatalError() }
    func go(_ i: Int) {
        k = (i + pages.count) % pages.count
        dots.k = k; scroll = 0
        bars.isHidden = page != .harm; hit.isHidden = page != .hit
        needsDisplay = true
    }
    override func setFrameSize(_ s: NSSize) {
        super.setFrameSize(s)
        bars.frame = bounds; hit.frame = bounds
        dots.frame = NSRect(x: bounds.width - 110, y: 11, width: 96, height: 18)
    }
    override func mouseDown(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        if let i = dots.at(dots.convert(p, from: self)) { if i != k { go(i); onPage?(k) }; return }   // 0.45.2 clic sul pallino: quella pagina
        if page == .switches, p.y > 36 {
            let i = Int((p.y - 40) / 28)
            if i >= 0 && i < data.switches.count { onSwitch?(i) }
            return
        }
        go(k + 1); onPage?(k)
    }
    override func rightMouseDown(with e: NSEvent) { go(k - 1); onPage?(k) }
    override func scrollWheel(with e: NSEvent) {
        guard page == .lyrics else { return }
        scroll = max(0, scroll - e.scrollingDeltaY); needsDisplay = true
    }

    private func t(_ s: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ c: NSColor = Front.ivory, _ a: NSTextAlignment = .left, _ w: CGFloat = 2000) {
        Front.text(s, x, y, Theme.font(size, .regular), c, a, maxWidth: w)
    }
    override func draw(_ dirtyRect: NSRect) {
        Theme.panel.setFill(); NSBezierPath(roundedRect: bounds, xRadius: 5, yRadius: 5).fill()   // la cornice c'e' gia' nel vetro
        switch page {
        case .dist: drawDist()
        case .dyn: drawDyn()
        case .freq: drawFreq()
        case .wave: drawWave()
        case .song: drawSong()
        case .lyrics: drawLyrics()
        case .who: drawWho()
        case .switches: drawSwitches()
        case .harm, .hit: break   // hanno la loro vista
        }
    }
    private var plot: NSRect { NSRect(x: 50, y: 42, width: bounds.width - 70, height: bounds.height - 72) }
    private func grid(_ rows: [(CGFloat, String)]) {
        let r = plot
        for (v, l) in rows {
            let y = r.minY + r.height * v
            let p = NSBezierPath(); p.move(to: NSPoint(x: r.minX, y: y)); p.line(to: NSPoint(x: r.maxX, y: y)); p.lineWidth = 0.7
            Front.ivory.withAlphaComponent(0.10).setStroke(); p.stroke()
            t(l, r.minX - 7, y, 10, Front.dim, .right)
        }
        t("−2 min di musica", r.minX, bounds.height - 15, 10, Front.dim); t("−1 min", r.midX, bounds.height - 15, 10, Front.dim, .center); t("adesso", r.maxX, bounds.height - 15, 10, Front.dim, .right)
    }
    private func stroke(_ p: NSBezierPath, _ c: NSColor) {
        p.lineJoinStyle = .round
        p.lineWidth = 6; c.withAlphaComponent(0.10).setStroke(); p.stroke()
        p.lineWidth = 1.8; c.setStroke(); p.stroke()
    }
    private func drawDist() {
        t("Distorsione aggiunta", 18, 20, 12.5, Front.dim)
        // 0.45.3 scala: 0,01 - 10 %, logaritmica (prima finiva a 1)
        func y(_ v: Double) -> CGFloat { CGFloat(1 - max(0, min(1, (log10(max(0.01, min(10, v))) + 2) / 3))) }
        let r = plot, edge = y(0.3)
        Front.amber.withAlphaComponent(0.07).setFill(); NSRect(x: r.minX, y: r.minY, width: r.width, height: r.height * edge).fill(using: .sourceOver)
        grid([(0, "10%"), (y(3), "3"), (y(1), "1"), (edge, "0,3"), (y(0.1), "0,1"), (y(0.03), "0,03"), (1, "0,01")])
        t("da qui in su si comincia a sentire", r.maxX - 6, r.minY + r.height * edge - 9, 10.5, Front.amber, .right)
        let n = 60, v = data.dist
        let p = NSBezierPath()
        var open = false
        for (i, d) in v.enumerated() {
            if d < 0 { open = false; continue }
            let q = NSPoint(x: r.maxX - CGFloat(v.count - 1 - i) / CGFloat(n - 1) * r.width, y: r.minY + r.height * y(d))
            if open { p.line(to: q) } else { p.move(to: q); open = true }
        }
        if !p.isEmpty { stroke(p, Front.blue) }
        if let l = v.last, l >= 0 {
            let s = String(format: l < 0.1 ? "%.2f" : "%.1f", l).replacingOccurrences(of: ".", with: ",") + "%"
            let c = l < 0.3 ? Front.green : l < 1.5 ? Front.amber : Front.red
            t(s, 182, 20, 13, Front.blue); t(l < 0.3 ? "non si sente" : l < 1.5 ? "si sente appena" : "si sente", 230, 20, 12.5, c)
        } else { t("serve musica, con EQPec acceso", 182, 20, 12, Front.dim) }
    }
    // ---- 0.25.2 dB e frequenze ----
    /// 120 bande da 20 Hz a 20 kHz, in dB: brano (IN) e dopo EQPec (OUT)
    var fIn: [Float] = [], fOut: [Float] = []
    /// una colonna ogni quarto di secondo, l'ultimo minuto (valori 0-255)
    var columns: [[UInt8]] = []
    private static let marks: [(Double, String)] = [(50.0, "50"), (100.0, "100"), (200.0, "200"), (500.0, "500"), (1000.0, "1k"), (2000.0, "2k"), (5000.0, "5k"), (10000.0, "10k")]
    private static func hz(_ f: Double) -> String { f >= 1000 ? String(format: "%.1f kHz", f / 1000).replacingOccurrences(of: ".", with: ",") : String(format: "%.0f Hz", f) }
    private func drawFreq() {
        t("dB e frequenze", 18, 20, 12.5, Front.dim)
        let r = plot
        func y(_ v: Double) -> CGFloat { r.minY + r.height * CGFloat(max(0, min(1, -v / 84))) }
        for v in [0.0, -20, -40, -60, -80] {
            let p = NSBezierPath(); p.move(to: NSPoint(x: r.minX, y: y(v))); p.line(to: NSPoint(x: r.maxX, y: y(v))); p.lineWidth = 0.7
            Front.ivory.withAlphaComponent(0.10).setStroke(); p.stroke()
            t(v == 0 ? "0" : "−" + String(format: "%.0f", -v), r.minX - 7, y(v), 10, Front.dim, .right)
        }
        for (f, l) in ScreenView.marks { t(l, r.minX + r.width * CGFloat(log10(f / 20) / 3), bounds.height - 15, 10, Front.dim, .center) }
        func path(_ v: [Float]) -> NSBezierPath {
            let p = NSBezierPath()
            for (i, d) in v.enumerated() {
                let q = NSPoint(x: r.minX + r.width * (CGFloat(i) + 0.5) / CGFloat(v.count), y: y(Double(d)))
                if i == 0 { p.move(to: q) } else { p.line(to: q) }
            }
            return p
        }
        guard fIn.count > 1, fOut.count == fIn.count else { return }
        let a = path(fIn); a.lineWidth = 1.2; a.lineJoinStyle = .round; Front.dim.setStroke(); a.stroke()
        stroke(path(fOut), Front.blue)
        var best = 0
        for i in fOut.indices where fOut[i] > fOut[best] { best = i }
        if fOut[best] > -70 {
            let f = 20 * pow(1000.0, (Double(best) + 0.5) / Double(fOut.count))
            t("grigio IN · blu OUT · più forte: " + ScreenView.hz(f), 124, 20, 12, Front.dim)
        }
    }
    private func drawWave() {
        t("Frequenze nel tempo", 18, 20, 12.5, Front.dim); t("più chiaro = più forte", 158, 20, 12, Front.dim)
        let r = plot, w = 240, h = columns.last?.count ?? 0
        guard h > 1 else { return }
        var px = [UInt8](repeating: 0, count: w * h * 4)
        for (c, col) in columns.enumerated() where col.count == h {
            let x = w - columns.count + c
            if x < 0 { continue }
            for b in 0..<h {
                let k = ((h - 1 - b) * w + x) * 4, i = Int(col[b]) * 3
                px[k] = ScreenView.ramp[i]; px[k + 1] = ScreenView.ramp[i + 1]; px[k + 2] = ScreenView.ramp[i + 2]; px[k + 3] = 255
            }
        }
        if let pr = CGDataProvider(data: Data(px) as CFData),
           let im = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: pr, decode: nil, shouldInterpolate: true, intent: .defaultIntent) {
            NSImage(cgImage: im, size: NSSize(width: w, height: h)).draw(in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        for (f, l) in ScreenView.marks where l != "50" && l != "2k" && l != "200" { t(l, r.minX - 7, r.maxY - r.height * CGFloat(Axis.t(f)), 10, Front.dim, .right) }
        t("−1 min", r.minX, bounds.height - 15, 10, Front.dim); t("adesso", r.maxX, bounds.height - 15, 10, Front.dim, .right)
    }
    /// dal nero al blu, all'avorio, all'ambra: 256 colori
    private static let ramp: [UInt8] = {
        let stops: [[Double]] = [[0, 6, 7, 10], [0.35, 18, 44, 88], [0.65, 84, 150, 214], [0.88, 226, 216, 192], [1, 236, 170, 84]]
        var out: [UInt8] = []
        for i in 0..<256 {
            let v = Double(i) / 255
            var s = 0
            while s < stops.count - 2 && v > stops[s + 1][0] { s += 1 }
            let a = stops[s], b = stops[s + 1], k = (v - a[0]) / (b[0] - a[0])
            for c in 1...3 { out.append(UInt8(max(0, min(255, a[c] + (b[c] - a[c]) * k)))) }
        }
        return out
    }()
    private func drawDyn() {
        t("Compressione", 18, 20, 12.5, Front.dim); t(data.press, 116, 20, 12.5, data.pressBad ? Front.amber : Front.green, .left, 250)
        grid([(0, "0"), (0.25, "−12"), (0.5, "−24"), (0.75, "−36"), (1, "−48")])
        let r = plot, n = 240, v = data.dyn
        func y(_ d: Double) -> CGFloat { r.minY + r.height * CGFloat(max(0, min(1, -d / 48))) }
        let p = NSBezierPath()
        Front.ivory.withAlphaComponent(0.26).setFill()
        for (i, d) in v.enumerated() {
            let x = r.maxX - CGFloat(v.count - 1 - i) / CGFloat(n - 1) * r.width
            NSRect(x: x - 0.6, y: y(d.0), width: 1.2, height: r.maxY - y(d.0)).fill(using: .sourceOver)
            if d.2 > 0.3 {   // qui il limitatore ha schiacciato: segno ambra dall'alto, lungo quanto ha tolto
                Front.amber.setFill(); NSRect(x: x - 1, y: r.minY, width: 2, height: max(3, r.height * CGFloat(min(12, d.2) / 48))).fill()
                Front.ivory.withAlphaComponent(0.26).setFill()
            }
            let q = NSPoint(x: x, y: y(d.1))
            if i == 0 { p.move(to: q) } else { p.line(to: q) }
        }
        if v.count > 1 { stroke(p, Front.blue) }
    }
    private func drawSong() {
        t("Il brano", 18, 20, 12.5, Front.dim)
        let q = bounds.height - 58, box = NSRect(x: 18, y: 38, width: q, height: q)
        if let c = data.cover {
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(roundedRect: box, xRadius: 4, yRadius: 4).addClip()
            NSGraphicsContext.current?.imageInterpolation = .high
            c.draw(in: box, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            NSGraphicsContext.restoreGraphicsState()
        } else {
            Front.rgb(0.07, 0.075, 0.085).setFill(); NSBezierPath(roundedRect: box, xRadius: 4, yRadius: 4).fill()
            t("senza copertina", box.midX, box.midY, 11.5, Front.dim, .center)
        }
        let x = box.maxX + 18
        for (i, a) in data.song.enumerated() {
            let y = 50 + CGFloat(i) * 23
            t(a.0, x, y, 12, Front.dim); t(a.1, x + 68, y, 12.5, Front.ivory, .left, bounds.width - x - 84)
        }
    }
    private func drawLyrics() {
        t("Il testo", 18, 20, 12.5, Front.dim)
        if data.lyrics != lyricsShown { lyricsShown = data.lyrics; scroll = 0 }
        let box = NSRect(x: 18, y: 36, width: bounds.width - 36, height: bounds.height - 48)
        guard !data.lyrics.isEmpty else {
            t("Musica non ha il testo di questo brano", bounds.midX, bounds.midY - 8, 14, Front.ivory, .center)
            t("Si vedono solo i testi salvati nella tua libreria", bounds.midX, bounds.midY + 14, 11.5, Front.dim, .center)
            return
        }
        let ps = NSMutableParagraphStyle(); ps.lineSpacing = 5
        let s = NSAttributedString(string: data.lyrics, attributes: [.font: Theme.font(14, .regular), .foregroundColor: Front.ivory, .paragraphStyle: ps])
        let h = ceil(s.boundingRect(with: NSSize(width: box.width, height: 100000), options: [.usesLineFragmentOrigin]).height)
        scroll = min(scroll, max(0, h - box.height + 6))
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: box).addClip()
        s.draw(with: NSRect(x: box.minX, y: box.minY - scroll, width: box.width, height: h + 10), options: [.usesLineFragmentOrigin])
        NSGraphicsContext.restoreGraphicsState()
    }
    private func drawWho() {
        t("Chi sta facendo cosa", 18, 20, 12.5, Front.dim)
        for (i, a) in data.who.enumerated() {
            let y = 48 + CGFloat(i) * 23
            a.3.setFill(); NSBezierPath(ovalIn: NSRect(x: 18, y: y - 3, width: 6.4, height: 6.4)).fill()
            t(a.0, 34, y, 12.5); t(a.1, 122, y, 12.5, Front.dim, .left, bounds.width - 122 - 78); t(a.2, bounds.width - 18, y, 12, a.3, .right)
        }
        let y0 = bounds.height - 50
        Front.ivory.withAlphaComponent(0.12).setFill(); NSRect(x: 18, y: y0 - 2, width: bounds.width - 36, height: 0.7).fill(using: .sourceOver)
        for (i, a) in data.events.prefix(2).enumerated() {
            let y = y0 + 12 + CGFloat(i) * 18
            t(a.0, 18, y, 11.5, Front.dim); t(a.1, 62, y, 11.5, i == 0 ? Front.blue : Front.dim, .left, bounds.width - 80)
        }
    }
    private func drawSwitches() {
        t("Comandi rapidi", 18, 20, 12.5, Front.dim)
        for (i, a) in data.switches.enumerated() {
            let y = 54 + CGFloat(i) * 28
            t(a.0, 18, y, 13.5)
            let r = NSRect(x: bounds.width - 56, y: y - 9, width: 38, height: 18)
            (a.1 ? Front.rgb(0.18, 0.34, 0.52) : Front.rgb(0.14, 0.145, 0.16)).setFill(); NSBezierPath(roundedRect: r, xRadius: 9, yRadius: 9).fill()
            (a.1 ? Front.ivory : Front.dim).setFill(); NSBezierPath(ovalIn: NSRect(x: a.1 ? r.maxX - 16 : r.minX + 2, y: r.minY + 2, width: 14, height: 14)).fill()
        }
    }
}

/// Livello in piccolo, nella testata: nelle pagine dove la manopola grande non c'e'
final class MiniLevel: FlippedView {
    var value = 0.0 { didSet { if value != oldValue { needsDisplay = true } } }
    var onChange: ((Double) -> Void)?
    private var y0: CGFloat = 0, v0 = 0.0, metal: NSImage?
    init() {
        super.init(frame: .zero)
        toolTip = "Livello: trascina su o giù, oppure scorri con due dita. Doppio clic: 0 dB."
        setAccessibilityElement(true); setAccessibilityRole(.slider); setAccessibilityLabel("Livello")
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        let r: CGFloat = 20, c = NSPoint(x: bounds.midX, y: 25), side = 2 * (r + 16)
        if metal == nil { metal = DialView.metal(r) }
        metal?.draw(in: NSRect(x: c.x - side / 2, y: c.y - side / 2, width: side, height: side), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        let a = (135 + 270 * (value + 24) / 36) * Double.pi / 180
        let p = NSPoint(x: c.x + 12 * CGFloat(cos(a)), y: c.y + 12 * CGFloat(sin(a)))
        Front.blue.setFill(); NSBezierPath(ovalIn: NSRect(x: p.x - 2.4, y: p.y - 2.4, width: 4.8, height: 4.8)).fill()
        Front.text((value > 0.05 ? "+" : "") + Front.num(value) + " dB", c.x, 57, Theme.font(12, .medium), Front.blue)
    }
    private func set(_ v: Double) {
        let n = max(-24, min(12, (v * 10).rounded() / 10))
        if n != value { value = n; onChange?(n) }
    }
    override func mouseDown(with e: NSEvent) { if e.clickCount == 2 { set(0); return }; y0 = e.locationInWindow.y; v0 = value }
    override func mouseDragged(with e: NSEvent) { if e.clickCount < 2 { set(v0 + Double(e.locationInWindow.y - y0) * 0.1) } }
    override func scrollWheel(with e: NSEvent) { if abs(e.scrollingDeltaY) > 0.5 { set(value + (e.scrollingDeltaY > 0 ? 0.5 : -0.5)) } }
}

extension AppController {
    var screensOn: Bool { d.bool(forKey: "scrOn") }
    func buildScreens() {
        let f = frontPanel
        f.scrL.go(d.integer(forKey: "scrL")); f.scrR.go(d.integer(forKey: "scrR"))
        f.scrL.onPage = { [weak self] i in self?.d.set(i, forKey: "scrL"); self?.screensRefresh() }
        f.scrR.onPage = { [weak self] i in self?.d.set(i, forKey: "scrR"); self?.screensRefresh() }
        f.scrR.onSwitch = { [weak self] i in self?.screenSwitch(i) }
        f.keyScr.onClick = { [weak self] in
            guard let self = self else { return }
            if self.curTab == 7 { self.d.set(!self.screensOn, forKey: "scrOn") } else { self.d.set(true, forKey: "scrOn"); self.showTab(7) }
            self.screensShow(); self.frontRefresh()
        }
        f.mini.onChange = { [weak self] v in guard let self = self else { return }; self.dial.value = v; self.dial.onChange?(v) }
        screensShow()
    }
    func screensShow() {
        let f = frontPanel, on = screensOn
        f.left.isHidden = on; f.right.isHidden = on; f.scrL.isHidden = !on; f.scrR.isHidden = !on
        if on { screensRefresh() }
    }
    /// 20 volte al secondo: raccoglie i picchi; un punto ogni mezzo secondo
    func screensFast(_ pk: [Float]) {
        guard pk.count >= 4 else { return }
        let v = frontPanel.scrL
        scrFast += 1
        if powered && !bypass { scrLim = max(scrLim, limRed) }   // 0.25.4 il massimo del mezzo secondo: prima i colpi brevi si perdevano
        if screensOn && !frontPanel.isHidden {
            if v.page == .freq && scrFast % 2 == 0 {   // dieci volte al secondo; le punte scendono piano
                let n = Spectrum.n, x = audio.recentIn(n), y = audio.recent(n)
                var a = [Float](repeating: -160, count: 120), b = a
                x.withUnsafeBufferPointer { p in eqc_spectrum(p.baseAddress, Int32(p.count), audio.sampleRate, &a, 120, 20, 20000) }
                y.withUnsafeBufferPointer { p in eqc_spectrum(p.baseAddress, Int32(p.count), audio.sampleRate, &b, 120, 20, 20000) }
                if v.fIn.count == 120 && v.fOut.count == 120 { for i in 0..<120 { a[i] = max(a[i], v.fIn[i] - 2.5); b[i] = max(b[i], v.fOut[i] - 2.5) } }
                v.fIn = a; v.fOut = b; v.needsDisplay = true
            }
            if scrFast % 5 == 0 && !spec.isEmpty && scrSilent <= 2 {
                v.columns.append(spec.map { UInt8(max(0, min(255, ($0 + 84) / 78 * 255))) })
                if v.columns.count > 240 { v.columns.removeFirst(v.columns.count - 240) }
                if v.page == .wave { v.needsDisplay = true }
            }
        }
        scrPkIn = max(scrPkIn, pk[0], pk[1]); scrPkOut = max(scrPkOut, pk[2], pk[3]); scrTicks += 1
        guard scrTicks >= 10 else { return }
        func db(_ v: Float) -> Double { v > 0.00001 ? 20 * log10(Double(v)) : -100 }
        // 0.25.5 senza segnale i grafici si fermano (dopo un secondo, cosi' si vede la musica che finisce) e ripartono con la musica
        scrSilent = db(scrPkIn) < -80 ? scrSilent + 1 : 0
        if scrSilent > 2 { scrPkIn = 0; scrPkOut = 0; scrTicks = 0; scrLim = 0; return }
        scr.dyn.append((db(scrPkIn), db(scrPkOut), scrLim))
        if scr.dyn.count > 240 { scr.dyn.removeFirst(scr.dyn.count - 240) }
        scrPkIn = 0; scrPkOut = 0; scrTicks = 0; scrLim = 0
    }
    /// due volte al secondo, solo se gli schermi si vedono
    func screensRefresh() {
        let f = frontPanel
        guard screensOn, !f.isHidden else { return }
        // distorsione: una misura ogni 2 s
        if Date().timeIntervalSince(scrDistAt) >= 2 {
            scrDistAt = Date()
            var m = -1.0
            if audio.running && powered && !bypass && !roomOn && soundStill >= 1 {
                let n = audio.distN, st = audio.recentStereo(n)
                if diagEngine == nil { diagEngine = eqc_create(max(8000, audio.sampleRate)) }
                var lag: Int32 = 0
                m = Double(eqc_distortion_stereo(diagEngine, audio.dsp, st.inL, st.inR, st.outL, st.outR, Int32(n), &lag))
            }
            if m >= 0 || (scr.dist.last ?? -1) >= 0 { scr.dist.append(m) }   // in silenzio una sola interruzione, poi fermo
            if scr.dist.count > 60 { scr.dist.removeFirst() }
        }
        if nowPlaying != scrTrack { scrTrack = nowPlaying; scrFetch() }
        // il brano
        var fmt = trackCodec
        if trackBits > 0 { fmt += (fmt.isEmpty ? "" : " · ") + "\(trackBits) bit" }
        if trackRate > 0 { fmt += (fmt.isEmpty ? "" : " · ") + Self.khzText(trackRate) }
        if trackRate > 0 && !kbpsText().isEmpty { fmt += " · " + kbpsText() }
        var dr = "la misuro…"
        if drIn >= 0 {
            dr = String(format: "DR %.0f", drIn)
            if drBlocks.count / 8 < 25 { dr += ", provvisoria" }   // meno di 75 s di musica: presto per giudicare
            else if drIn >= 14 { dr += ", molto aperta" } else if drIn >= 11 { dr += ", aperta" } else if drIn >= 9 { dr += ", compressa" } else { dr += ", schiacciata" }
        }
        let fl = DACHint.filters.first { $0.id == d.integer(forKey: "dacFilter") }?.name ?? ""
        let names = DACPanel.shared.activeNames()
        let tim = names.first { $0.hasPrefix("Timbro (") }.map { String($0.dropFirst(8).dropLast()) } ?? "niente"
        let act = names.filter { !$0.hasPrefix("DAC ") && !$0.hasPrefix("Timbro (") }
        let gen: String = lastGenre.isEmpty ? "–" : lastGenre
        let ff: String = fmt.isEmpty ? (nowPlaying.isEmpty ? "–" : "in streaming, non dichiarato") : fmt, onn: String = act.isEmpty ? "niente" : act.joined(separator: " · ")
        let dd: String = DACPanel.shared.dacOn ? dacName() + ", " + fl : "spento"
        scr.song = [("Genere", gen), ("Formato", ff), ("Dinamica", dr), ("DAC", dd), ("Timbro", tim), ("Altro", onn)]
        // compressione: tutto quello che si vede nel grafico (2 minuti), non solo l'ultimo momento
        let red = scr.dyn.map { $0.2 }, hit: Double = red.max() ?? 0
        var times = 0, inside = false
        for v in red { if v > 0.3 { if !inside { times += 1 }; inside = true } else { inside = false } }
        scr.pressBad = false
        if bypass || !powered { scr.press = "EQPec non agisce" }
        else if scrSilent > 2 { scr.press = "in pausa: nessun segnale in ingresso" }
        else if times > 0 {
            scr.pressBad = true
            scr.press = (times == 1 ? "una volta" : "\(times) volte") + ", fino a " + Front.num(hit) + " dB: abbassa il Livello"
        } else if drIn >= 0 && drIn - drOut >= 2.5 { scr.pressBad = true; scr.press = String(format: "DR %.0f → %.0f: qualcosa comprime", drIn, drOut) }
        else if drIn < 0 { scr.press = "nessuna finora · grigio IN, blu OUT" }
        else { scr.press = String(format: "nessuna · DR %.0f → %.0f", drIn, drOut) }
        scr.who = screenWho()
        let hm = DateFormatter(); hm.dateFormat = "H:mm"
        scr.events = DiaryWindow.shared.events.suffix(2).reversed().map { (hm.string(from: $0.t), $0.who + ": " + $0.text) }
        scr.switches = [("Supervisore", sup.on), ("Volume giusto da solo", anaAuto), ("Loudness automatico", loudOn), ("Crossfeed in cuffia", cur.dsp.xfeedOn), ("Ricorda le regolazioni per ogni disco", albumMemOn)]
        if f.scrL.page == .harm {
            let a = DACPanel.shared.analogSetting(), t = DACPanel.shared.timbreSetting(), fs = audio.sampleRate > 0 ? audio.sampleRate : 44100
            let key = colorKey(a, t, fs)
            if key != scrHarmKey { scrHarmKey = key; f.scrL.bars.levels = colorProbe.harmonics(a, t, fs) }
        }
        if f.scrL.page == .hit {
            dacGraphRefresh()
            let c = colorPanel, v = f.scrL.hit
            if v.now != c.impulse.now || v.before != c.impulse.before {
                v.now = c.impulse.now; v.before = c.impulse.before; v.title = "Un colpo solo: " + c.nowName; v.needsDisplay = true
            }
        }
        f.scrL.data = scr; f.scrR.data = scr
    }
    private func screenWho() -> [(String, String, String, NSColor)] {
        var r: [(String, String, String, NSColor)] = []
        if !sup.on { r.append(("Supervisore", "non tocca niente", "spento", Front.dim)) }
        else if supScene < 0 { r.append(("Supervisore", "sta ascoltando il brano", "ascolta", Front.amber)) }
        else {
            let full = Advisor.sceneNames[max(0, min(Advisor.sceneNames.count - 1, supScene))]
            let left = 30 - Int(Date().timeIntervalSince(supDecidedAt))
            var what: String = Supervisor.plan(supScene).why
            if demiurgo && !demiWhy.isEmpty { what = "tono: \(demiTone), \(demiWhy)" }
            if tiranno { what += tirNames.isEmpty ? " · voci e corde avanti di 2 dB" : " · " + tirNames }
            let chief: String = tiranno ? "Tiranno" : (demiurgo ? "Demiurgo" : "Supervisore")
            r.append((chief, full + ": " + what, left > 0 ? "fra \(left) s" : "deciso", left > 0 ? Front.amber : Front.green))
        }
        let fl: [String] = advActive.filter { !$0.isPass }.map { advFilterLine($0) }
        var none = "nessun filtro: il brano è già equilibrato"
        if demiurgo && demiTone == "Palette" { none = "fermo: in questo brano ci pensa la Palette" }
        if demiurgo && demiTone == "Pultec" { none = "fermo: in questo brano ci pensa il Pultec" }
        if advAuto { r.append(("Consigliere", fl.isEmpty ? none : fl.joined(separator: " · "), fl.isEmpty ? "a posto" : "\(fl.count) filtri", Front.green)) }
        else { r.append(("Consigliere", "non tocca niente", "spento", Front.dim)) }
        if let m = scr.dist.last, m >= 0 {
            let p = String(format: m < 0.1 ? "%.2f" : "%.1f", m).replacingOccurrences(of: ".", with: ",")
            var st = "a posto", c = Front.green
            if m >= 1.5 { st = "troppa"; c = Front.red } else if m >= 0.3 { st = "al limite"; c = Front.amber }
            r.append(("Controllo", "distorsione aggiunta " + p + "%", st, c))
        } else { r.append(("Controllo", "aspetta la musica", "fermo", Front.dim)) }
        let cut: Double = cur.level + lastPre - (dial.live ?? cur.level + lastPre)
        if cut > 0.25 { r.append(("Volume", "tolti " + Front.num(cut) + " dB per non distorcere", "lavora", Front.amber)) }
        else { r.append(("Volume", "i picchi hanno spazio", "fermo", Front.dim)) }
        let mine = !sup.active("DAC")
        r.append(("DAC", dacName() + (DACPanel.shared.dacOn ? ", " + (DACHint.filters.first { $0.id == d.integer(forKey: "dacFilter") }?.name ?? "") : ""), mine ? "tuo" : "suo", mine ? Front.blue : Front.green))
        return r
    }
    /// copertina e testo da Musica, una volta per brano
    private func scrFetch() {
        scr.lyrics = ""   // la copertina la porta coverTick
        guard !nowPlaying.isEmpty else { return }
        func ask(_ what: String) -> NSAppleEventDescriptor? {
            var err: NSDictionary?
            let s = "tell application \"Music\"\ntry\nreturn \(what)\nend try\nend tell\nreturn \"\""
            let r = NSAppleScript(source: s)?.executeAndReturnError(&err)
            return err == nil ? r : nil
        }
        scr.lyrics = ask("lyrics of current track")?.stringValue ?? ""
    }
    private func screenSwitch(_ i: Int) {
        switch i {
        case 0: let v = !sup.on; sup.setMaster(v); supSwitched(v)
        case 1: let v = !anaAuto; analysisPanel.autoCheck.state = v ? .on : .off; analysisPanel.onAuto?(v)
        case 2: pressMenu(#selector(toggleLoudness(_:)))
        case 3: pushUndo(); cur.dsp.xfeedOn.toggle(); applySetup(); refreshCurve(); saveState()
        case 4: pressMenu(#selector(toggleAlbumMemory(_:)))
        default: break
        }
        frontRefresh()
    }
    /// come scegliere la voce dal menu: resta giusta anche la spunta
    private func pressMenu(_ s: Selector) {
        func find(_ m: NSMenu?) -> NSMenuItem? {
            for it in m?.items ?? [] {
                if it.action == s { return it }
                if let x = find(it.submenu) { return x }
            }
            return nil
        }
        if let it = find(NSApp.mainMenu) { NSApp.sendAction(s, to: self, from: it) }
    }
    /// impronta delle regolazioni di colore: cambia quando ne cambia una
    func colorKey(_ a: eqc_analog, _ t: eqc_timbre, _ fs: Double) -> String {
        let p = a.palette
        var v: [Double] = [p.0, p.1, p.2, p.3, p.4, p.5, a.harm_amount, a.harm_decay, a.bax_bass, a.bax_treble, a.pul_low_boost, a.pul_low_atten]
        v += [a.pul_high_boost, a.pul_high_bw, a.pul_high_atten, a.tape_drive, t.colore, t.attacco, t.aria, t.scena, fs]
        let w: [Int32] = [a.on, a.harm_type, a.harm_order, a.harm_band, a.pul_low_f, a.pul_high_f, a.pul_atten_f, a.tape_on, a.tape_speed, t.on]
        return v.map { String($0) }.joined(separator: ",") + "|" + w.map { String($0) }.joined(separator: ",")
    }
}
