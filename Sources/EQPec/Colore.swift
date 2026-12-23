// 0.24.0 Pagina Colore: Palette, toni, Timbro, armoniche e nastro su quattordici manopole, con la curva e le armoniche misurate.
// Le misure girano su un motore di prova a parte: la musica non passa mai di qui.
import AppKit
import EQCore

/// Motore di prova: stesse regolazioni, segnali di misura
final class ColorProbe {
    private var e: OpaquePointer?
    private var rate = 0.0
    private func engine(_ fs: Double) -> OpaquePointer? {
        if fs != rate, let o = e { eqc_destroy(o); e = nil }
        if e == nil { e = eqc_create(fs); rate = fs; if let n = e { eqc_set_limiter(n, 0, 0) } }
        return e
    }
    deinit { if let o = e { eqc_destroy(o) } }
    private func quiet(_ n: OpaquePointer) {
        var dc = eqc_dac(), t = eqc_timbre(), a = eqc_analog()
        eqc_set_dac(n, &dc); eqc_set_timbre(n, &t); eqc_set_analog(n, &a)
    }
    /// curva in dB (0 a 1 kHz) di una parte dei comandi
    func response(_ a: eqc_analog, _ fs: Double, _ freqs: [Double]) -> [Double] {
        var out = [Double](repeating: 0, count: freqs.count)
        guard let n = engine(fs) else { return out }
        quiet(n)
        var x = a
        eqc_set_analog(n, &x)
        if eqc_color_response(n, freqs, &out, Int32(freqs.count)) == 0 { return [Double](repeating: 0, count: freqs.count) }
        return out
    }
    func response(dac s: eqc_dac, _ fs: Double, _ freqs: [Double]) -> [Double] {
        var out = [Double](repeating: 0, count: freqs.count)
        guard s.on != 0, let n = engine(fs) else { return out }
        quiet(n)
        var x = s
        x.listen = 0
        eqc_set_dac(n, &x)
        if eqc_color_response(n, freqs, &out, Int32(freqs.count)) == 0 { return [Double](repeating: 0, count: freqs.count) }
        return out
    }
    private func run(_ n: OpaquePointer, _ x: [Float]) -> [Float] {
        var l = x, r = x
        let block = 512
        var i = 0
        while i < x.count {
            let m = min(block, x.count - i)
            l.withUnsafeMutableBufferPointer { lp in
                r.withUnsafeMutableBufferPointer { rp in
                    let a = lp.baseAddress! + i, b = rp.baseAddress! + i
                    eqc_process(n, a, b, a, b, Int32(m))
                }
            }
            i += m
        }
        return l
    }
    /// armoniche dalla 2a alla 6a di un tono a 1 kHz (-6 dB), in dB rispetto al tono
    func harmonics(_ a: eqc_analog, _ t: eqc_timbre, _ fs: Double) -> [Double] {
        guard let n = engine(fs) else { return [] }
        quiet(n)
        var x = a, y = t
        eqc_set_analog(n, &x); eqc_set_timbre(n, &y)
        let win = Int(fs / 10), total = win * 7   // 0,1 s esatti: 100 cicli
        var tone = [Float](repeating: 0, count: total)
        let w = 2 * Double.pi * 1000 / fs
        for i in 0..<total { tone[i] = Float(0.5 * sin(w * Double(i))) }
        let y1 = run(n, tone)
        var lev: [Double] = []
        for k in 1...6 {
            var c = 0.0, s = 0.0
            let wk = w * Double(k)
            for i in 0..<win {
                let v = Double(y1[total - win + i]), p = wk * Double(i)
                c += v * cos(p); s += v * sin(p)
            }
            lev.append(2 * sqrt(c * c + s * s) / Double(win))
        }
        let base = max(lev[0], 1e-6)
        return lev.dropFirst().map { 20 * log10($0 / base + 1e-7) }
    }
    /// come il DAC restituisce un colpo solo: 40 campioni prima e 40 dopo il picco (picco = 1)
    func impulse(_ s: eqc_dac, _ fs: Double) -> [Double] {
        var ideal = [Double](repeating: 0, count: 81)
        ideal[40] = 1
        guard s.on != 0, let n = engine(fs) else { return ideal }
        quiet(n)
        var x = s
        x.listen = 0
        eqc_set_dac(n, &x)
        var v = [Float](repeating: 0, count: 10240)
        v[6000] = 0.5
        let y = run(n, v)
        var at = 6000, top: Float = 0
        for i in 5900..<9000 where abs(y[i]) > top { top = abs(y[i]); at = i }
        guard top > 0.01 else { return ideal }
        return (0...80).map { Double(y[at - 40 + $0] / top) }
    }
}

/// Grafico generico della pelle nuova: curve su frequenza
final class ColorCurveView: FlippedView {
    struct Line { let name: String, color: NSColor, dash: [CGFloat], main: Bool, values: [Double] }
    var lines: [Line] = [] { didSet { needsDisplay = true } }
    var spectrum: [Double] = [] { didSet { needsDisplay = true } }   // la musica, dietro: 20 Hz - Axis.fMax
    var freqs: [Double] = []
    var title = "", marks: [(Double, String)] = [], floorDb = 6.0, topDb = 6.0, auto = true
    override func draw(_ dirtyRect: NSRect) {
        Front.window(bounds)
        guard let f0 = freqs.first, let f1 = freqs.last, f1 > f0 else { return }
        var top = topDb, low = floorDb
        if auto {
            let all = lines.flatMap { $0.values }
            let m = max(all.max() ?? 0, -(all.min() ?? 0))
            top = m > 11.5 ? 24 : m > 5.7 ? 12 : 6; low = top
        }
        let x0: CGFloat = 42, x1 = bounds.width - 22, y0: CGFloat = 40, y1 = bounds.height - 30
        let span = log10(f1 / f0)
        func x(_ f: Double) -> CGFloat { x0 + CGFloat(log10(f / f0) / span) * (x1 - x0) }
        func y(_ v: Double) -> CGFloat { y0 + CGFloat((top - max(-low, min(top, v))) / (top + low)) * (y1 - y0) }
        if !spectrum.isEmpty {
            Front.rgb(0.42, 0.60, 0.85, 0.12).setFill()
            for (i, db) in spectrum.enumerated() {
                let a = Axis.f(Double(i) / Double(spectrum.count)), b = Axis.f(Double(i + 1) / Double(spectrum.count))
                if a < f0 || b > f1 * 1.02 { continue }
                let h = CGFloat(max(0, min(1, (db + 84) / 78))) * (y1 - y0)
                if h > 0.5 { NSRect(x: x(a) + 0.5, y: y1 - h, width: max(1, x(b) - x(a) - 1), height: h).fill(using: .sourceOver) }
            }
        }
        let step: Double = (top + low) / 4
        for i in 0...4 {
            let v = top - Double(i) * step
            let p = NSBezierPath(); p.move(to: NSPoint(x: x0, y: y(v))); p.line(to: NSPoint(x: x1, y: y(v))); p.lineWidth = 0.7
            Front.ivory.withAlphaComponent(abs(v) < 0.01 ? 0.24 : 0.09).setStroke(); p.stroke()
            let t = abs(v) < 0.01 ? "0" : (v > 0 ? "+" : "−") + String(format: "%g", abs(v)).replacingOccurrences(of: ".", with: ",")
            Front.text(t, x0 - 7, y(v), Theme.font(10, .regular), Front.dim, .right)
        }
        for (f, l) in marks { Front.text(l, x(f), bounds.height - 15, Theme.font(10, .regular), Front.dim) }
        for l in lines where l.values.count == freqs.count {
            let p = NSBezierPath(); p.lineJoinStyle = .round
            for (i, f) in freqs.enumerated() { let q = NSPoint(x: x(f), y: y(l.values[i])); if i == 0 { p.move(to: q) } else { p.line(to: q) } }
            if l.main {
                p.lineWidth = 7; l.color.withAlphaComponent(0.10).setStroke(); p.stroke()
                p.lineWidth = 2.2
            } else { p.lineWidth = 1.4 }
            if !l.dash.isEmpty { p.setLineDash(l.dash, count: l.dash.count, phase: 0) }
            l.color.setStroke(); p.stroke()
        }
        Front.text(title, 18, 21, Theme.font(12.5, .regular), Front.ivory, .left)
        var lx = bounds.width - 18
        for l in lines.reversed() where !l.name.isEmpty {
            Front.text(l.name, lx, 21, Theme.font(12, .regular), l.color, .right)
            lx -= NSAttributedString(string: l.name, attributes: [.font: Theme.font(12, .regular)]).size().width + 18
        }
    }
}

/// Armoniche aggiunte, dalla 2a alla 6a. Ambra le pari, avorio le dispari
final class HarmBarsView: FlippedView {
    var levels: [Double] = [] { didSet { if levels != oldValue { needsDisplay = true } } }
    override func draw(_ dirtyRect: NSRect) {
        Front.window(bounds)
        Front.text("Armoniche aggiunte", 18, 21, Theme.font(12.5, .regular), Front.ivory, .left)
        let base = bounds.height - 32, tall = base - 44, n = 5
        func h(_ db: Double) -> CGFloat { CGFloat(max(0, min(1, (db + 80) / 60))) * tall }   // da -80 a -20 dB
        let w = (bounds.width - 40) / CGFloat(n)
        for i in 0..<n {
            let cx = 20 + w * (CGFloat(i) + 0.5)
            Front.rgb(1, 1, 1, 0.035).setFill(); NSRect(x: cx - 10, y: base - tall, width: 20, height: tall).fill(using: .sourceOver)
            if i < levels.count {
                let k = h(levels[i])
                if k > 0.5 {
                    let r = NSRect(x: cx - 10, y: base - k, width: 20, height: k)
                    let g = i % 2 == 0 ? NSGradient(starting: Front.amber, ending: Front.rgb(0.45, 0.32, 0.15)) : NSGradient(starting: Front.ivory, ending: Front.rgb(0.36, 0.34, 0.28))
                    Front.fill(NSBezierPath(rect: r), g, NSPoint(x: 0, y: r.minY), NSPoint(x: 0, y: r.maxY))
                }
            }
            Front.text("\(i + 2)ª", cx, bounds.height - 16, Theme.font(11, .regular), Front.dim)
        }
        let y = base - h(-50)
        let p = NSBezierPath(); p.move(to: NSPoint(x: 18, y: y)); p.line(to: NSPoint(x: bounds.width - 18, y: y)); p.setLineDash([3, 4], count: 2, phase: 0); p.lineWidth = 0.8
        Front.ivory.withAlphaComponent(0.4).setStroke(); p.stroke()
        Front.text("0,3%: qui si comincia a sentire", bounds.width - 18, y - 9, Theme.font(10, .regular), Front.dim, .right)
        if (levels.max() ?? -200) < -80 { Front.text("nessuna", bounds.midX, base - tall / 2 + 30, Theme.font(13, .regular), Front.dim) }
    }
}

/// Un colpo solo: come esce dal DAC
final class ImpulseView: FlippedView {
    var now: [Double] = [], before: [Double] = [], title = "Un colpo solo"
    override func draw(_ dirtyRect: NSRect) {
        Front.window(bounds)
        Front.text(title, 18, 21, Theme.font(12.5, .regular), Front.ivory, .left)
        let x0: CGFloat = 20, x1 = bounds.width - 20, y0: CGFloat = 38, y1 = bounds.height - 30
        func pt(_ i: Int, _ v: Double, _ n: Int) -> NSPoint { NSPoint(x: x0 + (x1 - x0) * CGFloat(i) / CGFloat(max(1, n - 1)), y: y0 + CGFloat((1.05 - max(-0.45, min(1.05, v))) / 1.5) * (y1 - y0)) }
        let z = NSBezierPath(); z.move(to: pt(0, 0, 81)); z.line(to: pt(80, 0, 81)); z.lineWidth = 0.7; Front.ivory.withAlphaComponent(0.22).setStroke(); z.stroke()
        for (v, c, w) in [(before, Front.dim, CGFloat(1.2)), (now, Front.blue, 2)] where v.count > 2 {
            let p = NSBezierPath(); p.lineJoinStyle = .round
            for (i, a) in v.enumerated() { if i == 0 { p.move(to: pt(i, a, v.count)) } else { p.line(to: pt(i, a, v.count)) } }
            p.lineWidth = w; c.setStroke(); p.stroke()
        }
        Front.text("prima", x0 + 30, bounds.height - 15, Theme.font(10, .regular), Front.dim)
        Front.text("il colpo", bounds.midX, bounds.height - 15, Theme.font(10, .regular), Front.dim)
        Front.text("dopo", x1 - 30, bounds.height - 15, Theme.font(10, .regular), Front.dim)
    }
}

final class ColorePage: FlippedView {
    static let keys = ["pal0", "pal1", "pal2", "pal3", "pal4", "pal5", "harmAmount", "baxBass", "baxTreble", "timColore", "timAttacco", "timAria", "timScena", "tapeDrive"]
    let curve = ColorCurveView(), bars = HarmBarsView()
    var knobs: [FrontKnob] = []
    var version = "", shown = "", at = Date.distantPast
    var mine: [ColorCurveView.Line] = [], filt: [Double] = []
    private var back: NSImage?
    private let r1 = NSRect(x: 60, y: 108, width: 690, height: 216), r2 = NSRect(x: 776, y: 108, width: 264, height: 216)
    func build() {
        appearance = NSAppearance(named: .darkAqua)
        curve.frame = r1; bars.frame = r2
        curve.freqs = (0...160).map { 20 * pow(1000.0, Double($0) / 160) }
        curve.marks = [(50.0, "50"), (100.0, "100"), (200.0, "200"), (500.0, "500"), (1000.0, "1k"), (2000.0, "2k"), (5000.0, "5k"), (10000.0, "10k")]
        curve.title = "Il colore, in dB"
        curve.toolTip = "Blu: che cosa fanno le manopole di questa pagina, più il Pultec (0 = come a 1 kHz). Verde: che cosa fanno i Filtri, cioè il lavoro del Consigliere. Barre dietro: la musica."
        bars.toolTip = "Armoniche che aggiungono Armoniche, Colore, Attacco e Nastro, misurate con un tono a 1 kHz. Pari in ambra: calde. Dispari in avorio: più decise."
        addSubview(curve); addSubview(bars)
        for (i, k) in ColorePage.keys.enumerated() {
            let b = FrontKnob()
            b.fixed = true; b.assign(FrontFn.of(k))
            let col = CGFloat(i % 7), row = CGFloat(i / 7)
            b.frame = NSRect(x: 130 + col * 140 - 68, y: 338 + row * 154, width: 136, height: 150)
            addSubview(b); knobs.append(b)
        }
    }
    override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); back = nil }
    override func draw(_ dirtyRect: NSRect) {
        if back == nil { back = Front.glass(bounds, [], version) }
        back?.draw(in: bounds, from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
    }
}

extension AppController {
    func buildColore(in host: NSView, _ W: CGFloat, _ H: CGFloat) {
        colorePage.version = appVersion
        colorePage.frame = NSRect(x: 0, y: 0, width: W, height: H)
        colorePage.build()
        for k in colorePage.knobs { wire(k) }
        host.addSubview(colorePage)
        colorePage.isHidden = curTab != 11
        // Pultec: cinque manopole, in Avanzate
        for (i, key) in ["pulLowBoost", "pulLowAtten", "pulHighBoost", "pulHighBw", "pulHighAtten"].enumerated() {
            let b = FrontKnob()
            b.fixed = true; b.assign(FrontFn.of(key)); wire(b)
            b.frame = NSRect(x: 8 + CGFloat(i) * 150, y: 60, width: 140, height: 150)
            pultecPanel.addSubview(b); pultecKnobs.append(b)
        }
        let t = label("Pultec: alza e abbassa i bassi insieme, per la sua «gobba» piena ma pulita. La curva si vede nella pagina Colore.", 12, Theme.dim)
        t.frame = NSRect(x: 4, y: 14, width: 760, height: 18); pultecPanel.addSubview(t)
        let b = NSButton(title: "Frequenze e altri dettagli…", target: self, action: #selector(openPultec)); b.bezelStyle = .rounded
        b.frame = NSRect(x: 4, y: 240, width: 220, height: 28); pultecPanel.addSubview(b)
    }
    @objc func openPultec() { DACPanel.shared.open(tab: 2, beside: window) }
    func wire(_ k: FrontKnob) {
        k.onClick = { [weak self, weak k] in if let k = k { self?.frontKnobClick(k) } }
        k.onTurn = { [weak self, weak k] dv in if let k = k { self?.frontKnobTurn(k, dv) } }
        k.onReset = { [weak self, weak k] in if let k = k { self?.frontKnobReset(k) } }
    }
    func coloreRefresh() {
        if curTab == 12 { for k in pultecKnobs { frontShow(k) } }
        guard curTab == 11 else { return }
        let p = colorePage
        for k in p.knobs { frontShow(k) }
        let a = DACPanel.shared.analogSetting(), t = DACPanel.shared.timbreSetting()
        let fs = audio.sampleRate > 0 ? audio.sampleRate : 44100
        let key = colorKey(a, t, fs)   // 0.25.0 prima la stampa delle strutture del motore era sempre uguale: il grafico restava fermo
        if key != p.shown, Date().timeIntervalSince(p.at) > 0.12 {   // si rimisura solo se qualcosa e' cambiato
            p.shown = key; p.at = Date()
            var pal = a, ton = a
            pal.bax_bass = 0; pal.bax_treble = 0; pal.pul_low_boost = 0; pal.pul_low_atten = 0; pal.pul_high_boost = 0; pal.pul_high_atten = 0; pal.tape_on = 0; pal.harm_type = 0
            ton.palette = (0, 0, 0, 0, 0, 0); ton.harm_type = 0
            let v1 = colorProbe.response(pal, fs, p.curve.freqs), v2 = colorProbe.response(ton, fs, p.curve.freqs)
            let sum = zip(v1, v2).map { $0 + $1 }
            p.mine = [ColorCurveView.Line(name: "Palette", color: Front.amber, dash: [5, 4], main: false, values: v1),
                      ColorCurveView.Line(name: "Toni e nastro", color: Front.dim, dash: [2, 3], main: false, values: v2),
                      ColorCurveView.Line(name: "questa pagina", color: Front.blue, dash: [], main: true, values: sum)]
            p.bars.levels = colorProbe.harmonics(a, t, fs)
            p.filt = []
        }
        // 0.26.2 quello che fanno i Filtri (Consigliere o tuoi): si aggiorna da solo
        var fl = [Double](repeating: 0, count: p.curve.freqs.count)
        eqc_group_response(audio.dsp, Int32(EQC_GROUP_FILTERS), p.curve.freqs, &fl, Int32(fl.count))
        if fl != p.filt {
            p.filt = fl
            p.curve.lines = [ColorCurveView.Line(name: advAuto ? "Filtri: lui" : "Filtri", color: Front.green, dash: [], main: false, values: fl)] + p.mine
        }
    }
    /// pagina DAC: risposta e colpo, con il DAC di prima in grigio
    func dacGraphRefresh() {
        let s = DACPanel.shared.dacSetting(), fs = audio.sampleRate > 0 ? audio.sampleRate : 44100
        let c = colorPanel
        let name = dacName() + (s.on != 0 ? ", " + (DACHint.filters.first { $0.id == Int(s.filter) }?.name ?? "") : "")
        let key = name + " \(s.os) \(s.afilter) \(s.character) \(fs)"
        guard key != c.graphKey else { return }
        let first = c.graphKey.isEmpty
        c.graphKey = key
        if !first { c.oldName = c.nowName; c.oldResp = c.nowResp; c.impulse.before = c.impulse.now }
        c.nowName = name
        c.nowResp = colorProbe.response(dac: s, fs, c.resp.freqs)
        c.impulse.now = colorProbe.impulse(s, fs)
        var l: [ColorCurveView.Line] = []
        if !c.oldResp.isEmpty { l.append(ColorCurveView.Line(name: "", color: Front.dim, dash: [], main: false, values: c.oldResp)) }
        l.append(ColorCurveView.Line(name: "", color: Front.blue, dash: [], main: true, values: c.nowResp))
        c.resp.lines = l
        c.impulse.needsDisplay = true
        c.legend.stringValue = "In blu: " + name + (c.oldName.isEmpty ? "" : "   ·   in grigio, quello di prima: " + c.oldName)
        c.legend.toolTip = c.legend.stringValue
    }
}
