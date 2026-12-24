// 0.43.0 Universo: ascoltare e vedere due buchi neri che si fondono. Suono calcolato (universe.h) oppure registrazione vera di LIGO.
import AppKit
import AVFoundation
import EQCore

struct SkyEvent {
    let name: String, what: String, g: eqc_gw
    static let all: [SkyEvent] = [
        SkyEvent(name: "GW150914 · la prima", what: "14 settembre 2015: la prima onda gravitazionale mai sentita. Due buchi neri diventano uno.",
                 g: eqc_gw(m1: 35.6, m2: 30.6, z: 0.09, dist_mpc: 440, max_seconds: 20, octave: 0, neutron: 0)),
        SkyEvent(name: "GW250114 · la più limpida", what: "14 gennaio 2025: quasi gemella della prima, ma sentita tre volte più chiara.",
                 g: eqc_gw(m1: 33.6, m2: 32.2, z: 0.09, dist_mpc: 403, max_seconds: 20, octave: 0, neutron: 0)),
        SkyEvent(name: "GW151226 · la lunga", what: "26 dicembre 2015, il giorno di Santo Stefano: due buchi neri più leggeri, un sibilo di cinque secondi.",
                 g: eqc_gw(m1: 13.7, m2: 7.7, z: 0.09, dist_mpc: 450, max_seconds: 20, octave: 0, neutron: 0)),
        SkyEvent(name: "GW190521 · il gigante", what: "21 maggio 2019: talmente pesanti che il suono è un tonfo di 40 Hz. Prova due ottave sopra.",
                 g: eqc_gw(m1: 85, m2: 66, z: 0.82, dist_mpc: 5300, max_seconds: 20, octave: 0, neutron: 0)),
        SkyEvent(name: "GW170817 · le stelle di neutroni", what: "17 agosto 2017: due stelle grandi come una città. Si vide anche la luce, e ne nacque dell'oro.",
                 g: eqc_gw(m1: 1.46, m2: 1.27, z: 0.01, dist_mpc: 40, max_seconds: 25, octave: 0, neutron: 1))]
}

/// lo spazio visto di sbieco: una rete che i due corpi scavano e fanno ondeggiare
final class SkyView: FlippedView {
    var track: [eqc_gw_point] = [], fs = 1000.0, now = 0.0, merge = 0.0, slow = 8.0, q = 1.0
    var star = false, note = ""
    private func at(_ t: Double) -> eqc_gw_point {
        guard !track.isEmpty else { return eqc_gw_point(freq: 0, phase: 0, sep: 1, amp: 0) }
        return track[max(0, min(track.count - 1, Int(t * fs)))]
    }
    private func project(_ x: Double, _ y: Double, _ z: Double) -> NSPoint {
        let depth: Double = 1 / (1 + 0.22 * (1 - y))
        let w = Double(bounds.width), h = Double(bounds.height)
        let sx: Double = w * (0.5 + 0.47 * x * depth)
        let flat: Double = h * (0.50 + 0.36 * y * depth), lift: Double = z * h * 0.30 * depth
        let sy: Double = flat - lift
        return NSPoint(x: sx, y: sy)
    }
    override func draw(_ dirtyRect: NSRect) {
        NSGraphicsContext.saveGraphicsState()
        let box = NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8); box.addClip()
        Front.rgb(0.012, 0.014, 0.024).setFill(); box.fill()
        var seed: UInt32 = 7   // stelle fisse
        func rnd() -> CGFloat { seed = seed &* 1664525 &+ 1013904223; return CGFloat(seed >> 8) / 16777216 }
        for _ in 0..<90 {
            let x = rnd() * bounds.width, y = rnd() * bounds.height * 0.55, s = 0.6 + rnd() * 1.1
            Front.ivory.withAlphaComponent(0.15 + 0.4 * rnd()).setFill(); NSBezierPath(ovalIn: NSRect(x: x, y: y, width: s, height: s)).fill()
        }
        guard !track.isEmpty else { NSGraphicsContext.restoreGraphicsState(); return }
        let p = at(now), first = at(0)
        let merged = now >= merge
        let ratio: Double = Double(p.sep) / max(1e-6, Double(first.sep))
        let gap: Double = merged ? 0 : 0.06 + 0.32 * ratio
        let ang: Double = Double(p.phase) / slow
        let share1: Double = 1 / (1 + q), share2: Double = q / (1 + q)          // q = m1 / m2: il piu' leggero sta piu' lontano dal centro
        let arm1: Double = gap * 2 * share1, arm2: Double = -gap * 2 * share2, ca = cos(ang), sa = sin(ang)
        let x1: Double = arm1 * ca, y1: Double = arm1 * sa, x2: Double = arm2 * ca, y2: Double = arm2 * sa
        let track0 = track, fs0 = fs, now0 = now, slow0 = slow
        func height(_ x: Double, _ y: Double) -> Double {
            let ax: Double = x - x1, ay: Double = y - y1, bx: Double = x - x2, by: Double = y - y2
            let d1: Double = ax * ax + ay * ay + 0.012, d2: Double = bx * bx + by * by + 0.012
            let w1: Double = 0.060 * share2 / d1.squareRoot(), w2: Double = 0.060 * share1 / d2.squareRoot()
            let well: Double = -w1 - w2
            let r: Double = (x * x + y * y).squareRoot()
            let i = Int((now0 - r * 0.055) * fs0)                                 // l'onda parte dal centro e viaggia: piu' lontano si vede com'era prima
            guard i >= 0 else { return well }
            let k = track0[min(track0.count - 1, i)]
            let past: Double = i < track0.count ? 1 : 0
            let near: Double = min(1, r / 0.35)
            let turn: Double = 2 * (atan2(y, x) - Double(k.phase) / slow0)
            let size: Double = past * 0.26 * Double(k.amp) * near / (0.6 + r)
            return well + size * cos(turn)
        }
        let lines = 30, pts = 44
        for dir in 0..<2 {
            for a in 0...lines {
                let u: Double = -1.3 + 2.6 * Double(a) / Double(lines), path = NSBezierPath()
                for b in 0...pts {
                    let w: Double = -1.3 + 2.6 * Double(b) / Double(pts)
                    let x: Double = dir == 0 ? w : u, y: Double = dir == 0 ? u : w
                    let o = project(x, y, height(x, y))
                    if b == 0 { path.move(to: o) } else { path.line(to: o) }
                }
                let far: Double = dir == 0 ? 0.20 + 0.16 * (u + 1.3) / 2.6 : 0.24
                Front.blue.withAlphaComponent(CGFloat(far)).setStroke(); path.lineWidth = 0.8; path.stroke()
            }
        }
        func hole(_ x: Double, _ y: Double, _ r: CGFloat, _ glow: CGFloat) {
            let c = project(x, y, merged ? -0.34 : -0.16)   // seduti nella conca che scavano
            for k in 0..<4 {
                let e = r + CGFloat(k) * 2.5 + 1.5
                Front.amber.withAlphaComponent(glow * (0.55 - 0.13 * CGFloat(k))).setStroke()
                let o = NSBezierPath(ovalIn: NSRect(x: c.x - e, y: c.y - e, width: 2 * e, height: 2 * e)); o.lineWidth = 2; o.stroke()
            }
            (star ? Front.rgb(0.80, 0.88, 1) : NSColor.black).setFill()
            NSBezierPath(ovalIn: NSRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)).fill()
        }
        if merged {
            let ring = CGFloat(p.amp)
            hole(0, 0, 21 + 3 * ring, 0.6 + 0.4 * ring)
        } else {
            let r1 = CGFloat(8 + 14 * share2), r2 = CGFloat(8 + 14 * share1)
            if y1 < y2 { hole(x1, y1, r1, 0.8); hole(x2, y2, r2, 0.8) } else { hole(x2, y2, r2, 0.8); hole(x1, y1, r1, 0.8) }
        }
        let hz = merged ? (star ? "le stelle si toccano" : "un solo buco nero, che vibra e si calma") : String(format: "%.0f giri al secondo · onda a %.0f Hz", p.freq / 2, p.freq)
        Front.text(hz, 16, 20, Theme.font(13, .medium), Front.ivory, .left)
        Front.text(note, 16, bounds.height - 16, Theme.font(11, .regular), Front.dim, .left)
        NSGraphicsContext.restoreGraphicsState()
    }
}

/// l'onda nel tempo; si trascina per spostarsi
final class WaveStrip: FlippedView {
    var a: [Float] = [] { didSet { back = nil; needsDisplay = true } }
    var b: [Float] = [] { didSet { back = nil; needsDisplay = true } }
    var total = 1.0
    var now = 0.0 { didSet { needsDisplay = true } }
    var names = ("", ""), onSeek: ((Double) -> Void)?
    private var back: NSImage?
    private func wave(_ v: [Float], _ c: NSColor) {
        guard v.count > 1 else { return }
        let w = Int(bounds.width), mid = bounds.midY + 6, k = bounds.height * 0.40, top = CGFloat(max(1e-9, v.reduce(Float(0)) { max($0, abs($1)) }))
        let p = NSBezierPath()
        for x in 0..<w {   // minimo e massimo di ogni colonna: niente punte perse
            let i = x * v.count / w, j = max(i + 1, (x + 1) * v.count / w)
            var lo = v[i], hi = v[i]
            for t in i..<min(j, v.count) { lo = min(lo, v[t]); hi = max(hi, v[t]) }
            let y1 = mid - CGFloat(hi) / top * k, y2 = mid - CGFloat(lo) / top * k
            if x == 0 { p.move(to: NSPoint(x: 0, y: y1)) } else { p.line(to: NSPoint(x: CGFloat(x), y: y1)) }
            p.line(to: NSPoint(x: CGFloat(x), y: y2))
        }
        c.setStroke(); p.lineWidth = 1.1; p.stroke()
    }
    override func draw(_ dirtyRect: NSRect) {
        if back == nil {
            back = Front.baked(bounds.size) { [weak self] in
                guard let s = self else { return }
                Front.rgb(0.022, 0.024, 0.030).setFill(); NSBezierPath(roundedRect: s.bounds, xRadius: 8, yRadius: 8).fill()
                s.wave(s.b, Front.amber.withAlphaComponent(0.75)); s.wave(s.a, Front.blue)
                Front.text(s.names.0, 12, 14, Theme.font(11, .regular), Front.blue, .left)
                Front.text(s.names.1, s.bounds.width - 12, 14, Theme.font(11, .regular), Front.amber, .right)
            }
        }
        back?.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        let x = bounds.width * CGFloat(max(0, min(1, now / max(0.001, total))))
        Front.ivory.setFill(); NSRect(x: x - 0.75, y: 4, width: 1.5, height: bounds.height - 8).fill()
    }
    private func seek(_ e: NSEvent) { let p = convert(e.locationInWindow, from: nil); onSeek?(total * Double(max(0, min(1, p.x / bounds.width)))) }
    override func mouseDown(with e: NSEvent) { seek(e) }
    override func mouseDragged(with e: NSEvent) { seek(e) }
}

final class SkyWindow: NSObject, NSWindowDelegate, AVAudioPlayerDelegate {
    static let shared = SkyWindow()
    private var win: NSPanel?, boxes: [ActionBox] = [], timer: Timer?, player: AVAudioPlayer?
    private let sky = SkyView(frame: NSRect(x: 16, y: 16, width: 600, height: 400)), strip = WaveStrip(frame: NSRect(x: 16, y: 428, width: 600, height: 116))
    private let pick = NSPopUpButton(frame: .zero, pullsDown: false), high = NSPopUpButton(frame: .zero, pullsDown: false)
    private let what = NSTextField(wrappingLabelWithString: ""), facts = NSTextField(wrappingLabelWithString: "")
    private let s1 = NSSlider(value: 35.6, minValue: 5, maxValue: 100, target: nil, action: nil), s2 = NSSlider(value: 30.6, minValue: 5, maxValue: 100, target: nil, action: nil)
    private let t1 = label("", 12, Theme.ink, align: .right), t2 = label("", 12, Theme.ink, align: .right)
    private let play = NSButton(title: "Suona", target: nil, action: nil), real = NSButton(title: "La registrazione vera di LIGO", target: nil, action: nil)
    var sounding: Bool { player != nil }
    var onStart: (() -> Void)?, onEnd: (() -> Void)?
    private var g = SkyEvent.all[0].g, info = eqc_gw_info(), wave: [Float] = [], rate = 48000.0
    private var ligo: (h: [Float], l: [Float])?, onLigo = false, offset = 0.0, length = 1.0, loading = false
    private func wire(_ c: NSControl, _ f: @escaping (Any) -> Void) { let b = ActionBox(f); boxes.append(b); c.target = b; c.action = #selector(ActionBox.fire(_:)) }

    func show() {
        if win == nil { build(); choose(0) }
        win?.makeKeyAndOrderFront(nil)
    }
    private func build() {
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 930, height: 560), styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        p.title = "Universo · Ascolta i buchi neri"
        p.isReleasedWhenClosed = false; p.hidesOnDeactivate = false; p.delegate = self
        p.appearance = NSAppearance(named: .darkAqua); p.backgroundColor = Theme.bg
        let v = FlippedView(frame: NSRect(x: 0, y: 0, width: 930, height: 560)); p.contentView = v
        v.addSubview(sky); v.addSubview(strip)
        let x: CGFloat = 640, w: CGFloat = 274
        func put(_ s: NSView, _ y: CGFloat, _ h: CGFloat) { s.frame = NSRect(x: x, y: y, width: w, height: h); v.addSubview(s) }
        func side(_ s: NSView, _ y: CGFloat) { s.frame = NSRect(x: x + w - 90, y: y, width: 90, height: 18); v.addSubview(s) }
        put(label("Che cosa ascolti", 12), 18, 18)
        pick.addItems(withTitles: SkyEvent.all.map { $0.name } + ["I tuoi buchi neri"]); put(pick, 38, 26)
        wire(pick) { [weak self] _ in guard let s = self else { return }; s.choose(s.pick.indexOfSelectedItem) }
        for t in [what, facts] { t.font = Theme.font(12, .regular); t.textColor = Theme.text }
        put(what, 70, 54)
        put(label("Massa del primo", 12), 130, 18); side(t1, 130); put(s1, 148, 22)
        put(label("Massa del secondo", 12), 176, 18); side(t2, 176); put(s2, 194, 22)
        for s in [s1, s2] { s.isContinuous = true; s.toolTip = "In masse solari: 30 vuol dire trenta volte il Sole"; wire(s) { [weak self] _ in self?.mine() } }
        put(label("Altezza del suono", 12), 226, 18)
        high.addItems(withTitles: ["Quella vera", "Un'ottava sopra", "Due ottave sopra"]); put(high, 246, 26)
        high.toolTip = "Le ottave rendono più facile sentire i suoni molto gravi. La durata non cambia."
        wire(high) { [weak self] _ in guard let s = self else { return }; s.g.octave = Int32(s.high.indexOfSelectedItem); s.compute() }
        play.bezelStyle = .rounded; play.font = Theme.font(14, .medium); put(play, 284, 34)
        wire(play) { [weak self] _ in guard let s = self else { return }; if s.player != nil && !s.onLigo { s.stop() } else { s.stop(); s.showModel(); s.start([s.wave, s.wave]) } }
        real.bezelStyle = .rounded; put(real, 320, 28)
        real.toolTip = "Il segnale registrato il 14 settembre 2015: antenna di Hanford a sinistra, di Livingston a destra. La prima volta si scarica dal sito di LIGO."
        wire(real) { [weak self] _ in self?.realPressed() }
        facts.textColor = Theme.dim; put(facts, 358, 190)
        strip.toolTip = "Trascina per fermare il tempo e guardare"
        strip.onSeek = { [weak self] t in guard let s = self else { return }; s.stop(); s.moment(t) }
        p.center(); win = p
    }
    private func choose(_ i: Int) {
        stop()
        if i < SkyEvent.all.count {
            let e = SkyEvent.all[i], o = g.octave
            g = e.g; g.octave = o; what.stringValue = e.what
            s1.doubleValue = g.m1; s2.doubleValue = g.m2
        } else { what.stringValue = "Scegli tu le masse: più pesanti, più grave e più breve."; g.neutron = 0; mine(); return }
        compute()
    }
    private func mine() {
        stop()
        pick.selectItem(at: SkyEvent.all.count); what.stringValue = "Scegli tu le masse: più pesanti, più grave e più breve."
        g = eqc_gw(m1: max(s1.doubleValue, s2.doubleValue), m2: min(s1.doubleValue, s2.doubleValue), z: 0.09, dist_mpc: 440, max_seconds: 8, octave: g.octave, neutron: 0)
        compute()
    }
    private static func it(_ s: String) -> String { s.replacingOccurrences(of: ".", with: ",") }
    private func compute() {
        stop()
        var out = [Float](repeating: 0, count: Int(rate) * 76), tr = [eqc_gw_point](repeating: eqc_gw_point(), count: 77000), n: Int32 = 0
        let k = Int(eqc_gw_make(&g, rate, &out, Int32(out.count), &tr, Int32(tr.count), &n, &info))
        guard k > 0 else { wave = []; facts.stringValue = "Con queste masse il calcolo non riesce."; return }
        wave = Array(out.prefix(k)); sky.track = Array(tr.prefix(Int(n)))
        sky.star = g.neutron != 0; sky.q = g.m1 / max(0.1, g.m2); sky.merge = info.t_merge; sky.fs = 1000
        sky.slow = g.neutron != 0 ? 40 : 8
        t1.stringValue = Self.it(String(format: g.m1 < 5 ? "%.2f" : "%.1f", pick.indexOfSelectedItem == SkyEvent.all.count ? s1.doubleValue : g.m1)) + " Soli"
        t2.stringValue = Self.it(String(format: g.m2 < 5 ? "%.2f" : "%.1f", pick.indexOfSelectedItem == SkyEvent.all.count ? s2.doubleValue : g.m2)) + " Soli"
        real.isEnabled = pick.indexOfSelectedItem == 0
        let years: Double = g.dist_mpc * 3.2616
        let far = years > 1000 ? Self.it(String(format: "%.1f miliardi", years / 1000)) : String(format: "%.0f milioni", years)
        let km: Double = info.strain * 4e21   // il braccio di LIGO e' lungo 4 km; risultato in unita' di 1e-18 m
        var f = "Distanza: \(far) di anni luce.\n"
        f += Self.it(String(format: "Si sfiorano al %.0f%% della velocità della luce, dopo %.0f orbite.\n", info.v_peak * 100, info.orbits))
        if g.neutron == 0 {
            f += Self.it(String(format: "Resta un buco nero di %.0f Soli: %.1f Soli sono diventati onde.\n", info.m_final, info.e_sun))
            f += Self.it(String(format: "Vibra a %.0f Hz e si spegne in %.0f millesimi.\n", info.f_ring, info.tau_ms))
        } else { f += "Quello che succede dopo il contatto qui non c'è: nessuno l'ha ancora sentito.\n" }
        f += Self.it(String(format: "Al massimo i 4 km di LIGO si allungano di %.1f miliardesimi di miliardesimo di metro.", km))
        facts.stringValue = f
        showModel()
    }
    private func showModel() {
        onLigo = false; offset = 0; length = Double(wave.count) / rate
        strip.a = wave; strip.b = []; strip.names = ("onda calcolata" + (g.octave > 0 ? ", alzata di \(g.octave == 1 ? "un'ottava" : "due ottave")" : ""), ""); strip.total = length
        sky.note = "calcolo · giri rallentati \(Int(sky.slow)) volte per poterli vedere"
        moment(0)
    }
    private func moment(_ t: Double) { strip.now = t; sky.now = max(0, t + offset); sky.needsDisplay = true }

    // MARK: suono
    private func start(_ ch: [[Float]]) {
        guard let n = ch.map({ $0.count }).min(), n > 0, ch.count == 2 else { return }
        let gap = Int(rate * 0.7), repeats = Double(n) / rate < 3 ? 2 : 0         // i suoni brevi si sentono tre volte
        var d = Data(capacity: 44 + (n + gap) * 4)
        func u32(_ v: Int) { var x = UInt32(v).littleEndian; d.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: Int) { var x = UInt16(v).littleEndian; d.append(Data(bytes: &x, count: 2)) }
        let bytes = (n + gap) * 4
        d.append("RIFF".data(using: .ascii)!); u32(36 + bytes); d.append("WAVEfmt ".data(using: .ascii)!)
        u32(16); u16(1); u16(2); u32(Int(rate)); u32(Int(rate) * 4); u16(4); u16(16)
        d.append("data".data(using: .ascii)!); u32(bytes)
        var pcm = [Int16](repeating: 0, count: (n + gap) * 2)
        for i in 0..<n { for c in 0..<2 { pcm[2 * i + c] = Int16(max(-32767, min(32767, (ch[c][i] * 32767).rounded()))).littleEndian } }
        pcm.withUnsafeBufferPointer { d.append($0) }
        guard let pl = try? AVAudioPlayer(data: d) else { facts.stringValue = "Il Mac non riesce a suonare questo segnale."; return }
        onStart?()
        pl.numberOfLoops = repeats; pl.delegate = self; pl.prepareToPlay(); pl.play(); player = pl
        if onLigo { real.title = "Ferma" } else { play.title = "Ferma" }
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            guard let s = self, let pl = s.player else { return }
            s.moment(min(s.length, pl.currentTime))
        }
    }
    private func stop() {
        guard player != nil else { return }
        player?.stop(); player = nil; timer?.invalidate(); timer = nil
        play.title = "Suona"; real.title = "La registrazione vera di LIGO"
        onEnd?()
    }
    func audioPlayerDidFinishPlaying(_ p: AVAudioPlayer, successfully ok: Bool) { DispatchQueue.main.async { [weak self] in if self?.player === p { self?.stop() } } }
    func windowWillClose(_ n: Notification) { stop() }

    // MARK: la registrazione vera (dati pubblici GWOSC, gia' filtrati 35-350 Hz dagli autori)
    private func realPressed() {
        if player != nil && onLigo { stop(); return }
        if let d = ligo { playReal(d); return }
        guard !loading else { return }
        loading = true; real.title = "Scarico da LIGO…"
        var got: [String: [Float]] = [:]; let group = DispatchGroup()
        for k in ["H", "L"] {
            group.enter()
            SkyWindow.fetch(k) { v in got[k] = v; group.leave() }
        }
        group.notify(queue: .main) { [weak self] in
            guard let s = self else { return }
            s.loading = false; s.real.title = "La registrazione vera di LIGO"
            guard let h = got["H"], let l = got["L"], !h.isEmpty, !l.isEmpty else {
                s.facts.stringValue = "Non riesco a scaricare i dati da gwosc.org. Controlla Internet e riprova: l'onda calcolata funziona lo stesso."; return
            }
            s.ligo = (h, l); if s.pick.indexOfSelectedItem == 0 { s.playReal((h, l)) }
        }
    }
    /// una colonna di secondi e una di segnale; torna a 48 kHz. La copia resta sul Mac
    private static func fetch(_ k: String, _ done: @escaping ([Float]) -> Void) {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("EQPec")
        let file = dir.appendingPathComponent("GW150914-\(k).txt")
        func parse(_ d: Data) -> [Float] {
            var t: [Double] = [], v: [Float] = []
            for line in String(decoding: d, as: UTF8.self).split(separator: "\n") where !line.hasPrefix("#") {
                let c = line.split(separator: " ")
                if c.count >= 2, let a = Double(c[0]), let b = Float(c[1]), b.isFinite { t.append(a); v.append(b) }
            }
            guard v.count > 1000, let a = t.first, let b = t.last, b > a else { return [] }
            let fin: Double = Double(v.count - 1) / (b - a)
            guard fin > 2000 && fin < 40000 else { return [] }
            var out = [Float](repeating: 0, count: Int(Double(v.count) / fin * 48000) + 10)
            let n = Int(eqc_gw_resample(v, Int32(v.count), fin, 48000, &out, Int32(out.count)))
            return Array(out.prefix(n))
        }
        if let d = try? Data(contentsOf: file) { let v = parse(d); if !v.isEmpty { DispatchQueue.main.async { done(v) }; return } }
        guard let u = URL(string: "https://gwosc.org/s/events/GW150914/P150914/fig1-observed-\(k).txt") else { done([]); return }
        URLSession.shared.dataTask(with: u) { d, r, _ in
            var v: [Float] = []
            if let d = d, (r as? HTTPURLResponse)?.statusCode == 200 {
                v = parse(d)
                if !v.isEmpty { try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true); try? d.write(to: file) }
            }
            DispatchQueue.main.async { done(v) }
        }.resume()
    }
    private func playReal(_ d: (h: [Float], l: [Float])) {
        stop()
        let n = min(d.h.count, d.l.count), fade = 480
        func ready(_ v: [Float]) -> [Float] {   // al livello del suono calcolato, con i bordi sfumati
            let top = max(1e-9, v.prefix(n).reduce(Float(0)) { max($0, abs($1)) })
            var o = v.prefix(n).map { $0 / top * 0.35 }
            for i in 0..<min(fade, n / 2) { let k = Float(i) / Float(fade); o[i] *= k; o[n - 1 - i] *= k }
            return o
        }
        let h = ready(d.h), l = ready(d.l)
        var peak = 0; for i in 0..<n where abs(h[i]) > abs(h[peak]) { peak = i }
        onLigo = true; length = Double(n) / 48000; offset = info.t_merge - Double(peak) / 48000
        strip.a = h; strip.b = l; strip.names = ("Hanford (sinistra)", "Livingston (destra)"); strip.total = length
        sky.note = "registrazione vera di LIGO; il disegno è calcolato · dati: GWOSC (gwosc.org)"
        start([h, l])
    }
}

extension AppController {
    @objc func skyOpen() {
        let w = SkyWindow.shared
        w.onStart = { [weak self] in   // la musica si mette in pausa, e dopo riprende da dove era
            guard let s = self else { return }
            if !s.skyPaused && !s.nowPlaying.isEmpty { s.skyPaused = true; s.musicCommand("pause") }
        }
        w.onEnd = { [weak self] in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {   // se intanto e' partito un altro suono, si aspetta quello
                guard let s = self, s.skyPaused, !SkyWindow.shared.sounding else { return }
                s.skyPaused = false; s.musicCommand("play")
            }
        }
        w.show()
    }
}
