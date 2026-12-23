// 0.30.0 Pagina DAC: la strada della musica, dove sta il DAC fra gli altri, che cosa fa al suono e se si sente.
// I numeri vengono dall'analizzatore del motore, su segnali di prova: la musica non passa di qui.
import AppKit
import EQCore

/// Cinque passaggi, dal brano alla cuffia
final class DacRoad: FlippedView {
    struct Step { let small: String, big: String, a: String, b: String, blue: Bool }
    var steps: [Step] = [] { didSet { needsDisplay = true } }
    var note = "" { didSet { if note != oldValue { needsDisplay = true; toolTip = note } } }
    override func draw(_ dirtyRect: NSRect) {
        Front.window(bounds)
        Front.text("La strada della musica", 22, 22, Theme.font(12.5, .regular), Front.ivory, .left)
        Front.text(note, bounds.width - 22, 22, Theme.font(11, .regular), Front.dim, .right, maxWidth: bounds.width - 200)
        for (i, s) in steps.enumerated() {
            let x: CGFloat = 22 + CGFloat(i) * 193
            let r = NSRect(x: x, y: 38, width: 168, height: 78)
            (s.blue ? Front.blue : Front.ivory).withAlphaComponent(s.blue ? 0.09 : 0.035).setFill()
            NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4).fill()
            Front.text(s.small, x + 10, 50, Theme.font(10.5, .regular), Front.dim, .left, maxWidth: 150)
            Front.text(s.big, x + 10, 68, Theme.font(14.5, .regular), s.blue ? Front.blue : Front.ivory, .left, maxWidth: 150)
            Front.text(s.a, x + 10, 87, Theme.font(10.5, .regular), Front.dim, .left, maxWidth: 152)
            Front.text(s.b, x + 10, 102, Theme.font(10.5, .regular), Front.dim, .left, maxWidth: 152)
            if i < steps.count - 1 {
                let p = NSBezierPath()
                p.move(to: NSPoint(x: x + 175, y: 72)); p.line(to: NSPoint(x: x + 184, y: 77)); p.line(to: NSPoint(x: x + 175, y: 82)); p.close()
                Front.ivory.withAlphaComponent(0.55).setFill(); p.fill()
            }
        }
    }
}

/// I 19 DAC per distorsione e rumore; clic su un punto per provarlo
final class DacMap: FlippedView {
    var now = "", before = ""
    var here: (Double, Double)? = nil      // distorsione %, rumore dBFS, misurati adesso
    var onPick: ((Int) -> Void)?
    /// nomi scritti sempre (gli altri si leggono col mouse o quando li scegli)
    private static let labels: [String: String] = ["Philips CD960": "CD960", "Sony CDP-101": "Sony", "Denafrips Terminator Plus": "Terminator", "Holo Audio May": "Holo May",
        "Chord DAVE": "DAVE", "Chord Hugo 2": "Hugo 2", "McIntosh DS200": "McIntosh", "PS Audio DirectStream MK2": "PS Audio", "HiFi Rose RD160": "HiFi Rose", "Topping D90SE": "Topping",
        "iFi nano iDSD Black Label": "iFi nano", "Philips CD100 / CD104": "CD100"]
    static func short(_ s: String) -> String { s.components(separatedBy: " (").first ?? s }
    private func place(_ thd: Double, _ noise: Double) -> NSPoint {
        let a = log10(0.05), b = log10(0.00002)
        let t = log10(max(0.00002, min(0.05, thd)))
        let u = CGFloat((a - t) / (a - b))
        let v = CGFloat((134 - max(90, min(134, -noise))) / 44)
        return NSPoint(x: 34 + (bounds.width - 58) * u, y: 40 + (bounds.height - 74) * v)
    }
    private func spots() -> [(Int, String, NSPoint)] {
        var r: [(Int, String, NSPoint)] = []
        for (i, m) in DACModel.all.enumerated() {
            let n = DacMap.short(m.name)
            if let t = DACHint.table[n] { r.append((i, n, place(t[0], t[1]))) }
        }
        return r
    }
    override func draw(_ dirtyRect: NSRect) {
        Front.window(bounds)
        let W = bounds.width, H = bounds.height
        Front.text("Dove sta fra i \(DACModel.all.count) DAC", 22, 22, Theme.font(12.5, .regular), Front.ivory, .left)
        Front.text("clic su un punto per provarlo", W - 18, 22, Theme.font(10.5, .regular), Front.dim, .right)
        let p0 = place(0.01, -134), p1 = place(0.00002, -96)
        Front.green.withAlphaComponent(0.07).setFill()
        NSBezierPath(roundedRect: NSRect(x: p0.x, y: p0.y - 4, width: p1.x - p0.x + 8, height: p1.y - p0.y + 4), xRadius: 3, yRadius: 3).fill()
        Front.text("qui dentro i difetti non si sentono", p1.x + 2, p1.y - 10, Theme.font(10.5, .regular), Front.green, .right)
        for (_, n, p) in spots() where n != now {
            let old = n == before
            (old ? Front.amber : Front.dim).setFill()
            NSBezierPath(ovalIn: NSRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6)).fill()
            if old { let left = p.x > W - 110; Front.text(n, left ? p.x - 8 : p.x + 8, p.y + 1, Theme.font(10.5, .regular), Front.amber, left ? .right : .left) }
            else if let l = DacMap.labels[n] { Front.text(l, p.x, p.y - 10, Theme.font(9.5, .regular), Front.dim) }
        }
        if let h = here {
            let p = place(h.0, h.1)
            for (r, a) in [(CGFloat(13), CGFloat(0.12)), (9, 0.22), (5, 1)] {
                Front.blue.withAlphaComponent(a).setFill(); NSBezierPath(ovalIn: NSRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)).fill()
            }
            let left = p.x > W / 2
            Front.text(now, left ? p.x - 15 : p.x + 15, p.y + 1, Theme.font(12, .medium), Front.blue, left ? .right : .left)
        }
        Front.text("più distorsione", 34, H - 13, Theme.font(10, .regular), Front.dim, .left)
        Front.text("in alto: più silenzio", W / 2, H - 13, Theme.font(10, .regular), Front.dim)
        Front.text("meno distorsione", W - 20, H - 13, Theme.font(10, .regular), Front.dim, .right)
    }
    override func mouseDown(with e: NSEvent) {}
    override func mouseUp(with e: NSEvent) {
        let q = convert(e.locationInWindow, from: nil)
        var best = -1, d: CGFloat = 12
        for (i, _, p) in spots() { let h = hypot(p.x - q.x, p.y - q.y); if h < d { d = h; best = i } }
        if best >= 0 { onPick?(best) }
    }
}

/// Cinque righe: che cosa fa, quanto, e se si sente
final class DacTraits: FlippedView {
    struct Row { let name: String, lo: String, hi: String, q: Double, what: String, heard: String, strong: Bool }
    var rows: [Row] = [] { didSet { needsDisplay = true } }
    var wait = "" { didSet { if wait != oldValue { needsDisplay = true } } }
    override func draw(_ dirtyRect: NSRect) {
        Front.window(bounds)
        let W = bounds.width
        Front.text("Cosa fa al suono", 22, 22, Theme.font(12.5, .regular), Front.ivory, .left)
        Front.text("si sente?", W - 18, 22, Theme.font(10.5, .regular), Front.dim, .right)
        if rows.isEmpty { Front.text(wait, bounds.midX, bounds.midY, Theme.font(13, .regular), Front.dim); return }
        for (i, r) in rows.enumerated() {
            let y: CGFloat = 54 + CGFloat(i) * 36, x0: CGFloat = 140, x1: CGFloat = 244
            Front.text(r.name, 22, y, Theme.font(13, .regular), Front.ivory, .left)
            Front.text(r.lo, x0 - 9, y, Theme.font(10, .regular), Front.dim, .right)
            Front.text(r.hi, x1 + 9, y, Theme.font(10, .regular), Front.dim, .left)
            Front.ivory.withAlphaComponent(0.13).setFill()
            NSBezierPath(roundedRect: NSRect(x: x0, y: y - 2, width: x1 - x0, height: 4), xRadius: 2, yRadius: 2).fill()
            Front.blue.setFill()
            NSBezierPath(ovalIn: NSRect(x: x0 + (x1 - x0) * CGFloat(max(0, min(1, r.q))) - 5, y: y - 5, width: 10, height: 10)).fill()
            Front.text(r.what, 296, y, Theme.font(11, .regular), Front.dim, .left, maxWidth: W - 296 - 74)
            Front.text(r.heard, W - 18, y, Theme.font(12.5, .regular), r.strong ? Front.amber : Front.dim, .right)
        }
    }
    static func comma(_ f: String, _ v: Double) -> String { String(format: f, v).replacingOccurrences(of: "-", with: "−").replacingOccurrences(of: ".", with: ",") }
    static func make(_ r: eqc_dac_report) -> [Row] {
        var o: [Row] = []
        func add(_ n: String, _ lo: String, _ hi: String, _ q: Double, _ what: String, _ heard: String, _ strong: Bool) {
            o.append(Row(name: n, lo: lo, hi: hi, q: q, what: what, heard: heard, strong: strong))
        }
        /// si sente: sopra la prima soglia si', sopra la seconda appena
        func ear(_ yes: Bool, _ bit: Bool) -> String { yes ? "sì" : (bit ? "appena" : "no") }
        let r20: Double = r.resp_20k_db, r10: Double = r.resp_10k_db, h2: Double = r.harm_db.0
        let cut: String = r20 > -0.25 ? "non toglie niente" : comma("%.1f dB a 20 kHz", r20)
        add("Alti", "dolci", "interi", 1 + r20 / 4, cut, ear(r10 < -1, r20 < -1), r20 < -1)
        // l'eco del filtro sta attorno alla frequenza piu' alta del brano: quasi nessuno la sente
        let qHit: Double = (-r.pre_db - 10) / 40
        add("Colpi", "morbidi", "netti", qHit, comma("%.1f ms di eco prima", r.pre_ms), r.pre_ms < 0.3 ? "no" : "quasi no", false)
        let qWarm: Double = (h2 + 130) / 70
        add("Calore", "nessuno", "tanto", qWarm, comma("2ª armonica a %.0f dB", h2), ear(r.thd_pct >= 0.1, r.thd_pct >= 0.01), r.thd_pct >= 0.01)
        let quiet: Double = r.noise_dbfs, qQuiet: Double = (-quiet - 88) / 42
        add("Silenzio", "fruscio", "nero", qQuiet, quiet <= -199 ? "nessun rumore" : comma("rumore a %.0f dB", quiet), ear(quiet > -88, quiet > -96), quiet > -96)
        let j: Double = max(0.1, r.jt_ps), top: Double = log10(800), low: Double = log10(0.3)
        let qClock: Double = (top - log10(j)) / (top - low)
        add("Orologio", "incerto", "fermo", qClock, comma(j < 10 ? "%.1f ps di tremolio" : "%.0f ps di tremolio", j), ear(false, j >= 500), j >= 500)
        return o
    }
    /// che cosa cambia fra due DAC misurati
    static func compare(_ a: eqc_dac_report, _ b: eqc_dac_report) -> String {
        var r: [String] = []
        var small = true
        let dh = b.resp_20k_db - a.resp_20k_db
        if abs(dh) >= 1 { r.append((dh < 0 ? "alti più dolci" : "alti più aperti") + comma(" (%+.1f dB a 20 kHz)", dh)); small = abs(dh) < 2 }
        if max(a.thd_pct, b.thd_pct) >= 0.01 && abs(b.thd_pct - a.thd_pct) >= 0.005 { r.append(b.thd_pct > a.thd_pct ? "un filo più di calore" : "un filo meno di calore") }
        let dp = b.pre_ms - a.pre_ms
        if abs(dp) >= 0.3 { r.append(dp > 0 ? "eco più lunga prima dei colpi" : "eco più corta prima dei colpi") }
        if max(a.noise_dbfs, b.noise_dbfs) > -98 && abs(b.noise_dbfs - a.noise_dbfs) >= 4 { r.append(b.noise_dbfs > a.noise_dbfs ? "un po' più di fruscio" : "più silenzio") }
        if r.isEmpty { return "Niente che si senta: cambiano solo numeri lontani dall'orecchio." }
        let t = r.joined(separator: ", ")
        return t.prefix(1).uppercased() + t.dropFirst() + "." + (small ? " Normale sentire poca differenza." : "")
    }
}

/// Un colpo solo, da vicino: l'onda ricostruita fra un campione e l'altro
final class DacHit: FlippedView {
    var now: [Double] = [] { didSet { if now != oldValue { a = DacHit.wave(now); needsDisplay = true } } }
    var before: [Double] = [] { didSet { if before != oldValue { b = DacHit.wave(before); needsDisplay = true } } }
    private var a: [Double] = [], b: [Double] = []
    private static func wave(_ v: [Double]) -> [Double] {
        guard v.count == 81 else { return [] }
        return (0...264).map { (k: Int) -> Double in
            let t = 40.0 - 11.0 + Double(k) / 12.0
            var s = 0.0
            for i in 0..<81 {
                let u = t - Double(i)
                if abs(u) < 1e-9 { s += v[i]; continue }
                if abs(u) >= 24 { continue }
                let w = 0.5 + 0.5 * cos(Double.pi * u / 24)
                s += v[i] * w * sin(Double.pi * u) / (Double.pi * u)
            }
            return s
        }
    }
    override func draw(_ dirtyRect: NSRect) {
        Front.window(bounds)
        let W = bounds.width, H = bounds.height
        Front.text("Un colpo, da vicino", 18, 20, Theme.font(12, .regular), Front.ivory, .left)
        let y0: CGFloat = H * 0.66, k: CGFloat = min(H * 0.42, H * 0.66 - 36)   // il picco resta sotto il titolo
        if a.isEmpty { Front.text("DAC spento", bounds.midX, H * 0.55, Theme.font(12, .regular), Front.dim); return }
        for (v, c, w) in [(b, Front.dim, CGFloat(1.1)), (a, Front.blue, CGFloat(1.9))] where v.count > 2 {
            let p = NSBezierPath(); p.lineJoinStyle = .round; p.lineWidth = w
            for (i, z) in v.enumerated() {
                let q = NSPoint(x: 18 + (W - 36) * CGFloat(i) / CGFloat(v.count - 1), y: y0 - k * CGFloat(max(-0.6, min(1.1, z))))
                if i == 0 { p.move(to: q) } else { p.line(to: q) }
            }
            c.setStroke(); p.stroke()
        }
        Front.text("eco prima", 20, H - 13, Theme.font(10, .regular), Front.dim, .left)
        Front.text("eco dopo", W - 20, H - 13, Theme.font(10, .regular), Front.dim, .right)
    }
}

final class DacPage: FlippedView {
    let road = DacRoad(), map = DacMap(), traits = DacTraits(), hit = DacHit()
    let words = NSTextField(wrappingLabelWithString: "")
    let toAnalyze = FrontText(), toAll = FrontText(), toHear = FrontText()
    let keyOut = FrontKey("Escludi i DAC", tip: "Toglie del tutto i DAC virtuali: suona solo quello vero. Vince su Demiurgo, Tiranno e su ogni scelta. Resta così finché non lo ripremi.")
    var knobs: [FrontKnob] = []
    var version = "", wrote = "", roadKey = "", traitsKey = ""
    private var back: NSImage?
    func build() {
        appearance = NSAppearance(named: .darkAqua)
        road.frame = NSRect(x: 57, y: 107, width: 986, height: 124)
        map.frame = NSRect(x: 57, y: 241, width: 446, height: 236)
        traits.frame = NSRect(x: 513, y: 241, width: 530, height: 236)
        hit.frame = NSRect(x: 437, y: 489, width: 236, height: 102)
        keyOut.frame = NSRect(x: 440, y: 599, width: 230, height: 38); keyOut.lamp = Front.amber; addSubview(keyOut)
        map.toolTip = "Ogni punto è un DAC della lista. A destra quelli con meno distorsione, in alto quelli più silenziosi. In blu quello che suona adesso, misurato da EQPec; in arancione quello di prima."
        traits.toolTip = "Misure del DAC virtuale che suona adesso. «Si sente?» è una stima per un orecchio normale a volume normale."
        hit.toolTip = "Un colpo secco che passa nel DAC. Le onde prima del colpo sono l'eco del filtro. In grigio il DAC di prima."
        for v in [road, map, traits, hit] as [NSView] { addSubview(v) }
        for (i, k) in ["dac", "dacFilter", "dacOs"].enumerated() {
            let b = FrontKnob()
            b.fixed = true; b.assign(FrontFn.of(k))
            b.frame = NSRect(x: 52 + CGFloat(i) * 126, y: 487, width: 124, height: 150)
            addSubview(b); knobs.append(b)
        }
        words.frame = NSRect(x: 688, y: 487, width: 354, height: 134)
        words.drawsBackground = false; words.isSelectable = false; addSubview(words)
        toHear.small = "Fammi sentire"; toAnalyze.small = "Misure complete…"; toAll.small = "Tutti i controlli…"
        toHear.toolTip = "Ingrandisce i difetti di questo DAC finché si sentono: calore, asprezza e fruscio, con le stesse proporzioni. È una caricatura, serve solo all'orecchio. Mentre è acceso clicca gli altri punti della mappa e senti le differenze."
        for (i, t) in [toHear, toAnalyze, toAll].enumerated() {
            t.center = true; t.smallColor = Front.blue
            t.frame = NSRect(x: 686 + CGFloat(i) * 120, y: 622, width: 116, height: 18); addSubview(t)
        }
    }
    override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); back = nil }
    override func draw(_ dirtyRect: NSRect) {
        if back == nil { back = Front.glass(bounds, [], version) }
        back?.draw(in: bounds, from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
    }
}

extension AppController {
    func buildDacPage(in host: NSView, _ W: CGFloat, _ H: CGFloat) {
        let p = dacPage
        p.version = appVersion
        p.frame = NSRect(x: 0, y: 0, width: W, height: H)
        p.build()
        for k in p.knobs { wire(k) }
        p.map.onPick = { [weak self] i in
            guard let self = self, !self.dacBarred() else { return }
            DACPanel.shared.choose(DACPanel.typeTitles.count - DACModel.all.count + i); self.frontRefresh()
        }
        p.toAnalyze.onClick = { [weak self] in guard let self = self else { return }; DACPanel.shared.open(tab: 5, beside: self.window) }
        p.toAll.onClick = { [weak self] in guard let self = self else { return }; DACPanel.shared.open(tab: 4, beside: self.window) }
        p.keyOut.onClick = { [weak self] in self?.toggleDacOut(nil) }
        p.toHear.onClick = { [weak self] in
            guard let self = self, !self.dacBarred() else { return }
            let on = !DACPanel.shared.lens
            if on { _ = self.leaveOriginal() }
            DACPanel.shared.setLens(on); self.frontRefresh()
            self.flash(on ? "Lente accesa: i difetti di questo DAC sono ingranditi. Prova anche gli altri punti della mappa" : "Lente spenta: il DAC torna normale")
        }
        host.addSubview(p)
        p.isHidden = curTab != 8
    }
    private func dacMeasureKey(_ s: eqc_dac, _ fs: Double) -> String {
        let a: String = "\(s.on) \(s.filter) \(s.converter) \(s.amount) \(s.world) \(s.shape) \(s.dither) \(s.bits) \(s.stage)"
        let b: String = "\(s.afilter) \(s.character) \(s.os) \(s.h2) \(s.h3) \(s.noise_db) \(s.jit_ps) \(Int(fs))"
        return a + " " + b
    }
    func dacPageRefresh() {
        guard curTab == 8 else { if DACPanel.shared.lens { DACPanel.shared.setLens(false) }; return }   // la lente vale solo su questa pagina
        let p = dacPage, lens = DACPanel.shared.lens
        if lens != dacPgLens { dacPgLens = lens; dacPgOld = nil; dacPgOldName = ""; dacPgRep = nil; dacPgName = "" }   // non si confronta una caricatura con una misura vera
        let hear: String = lens ? "Torna normale" : "Fammi sentire"
        if p.toHear.small != hear { p.toHear.small = hear; p.toHear.smallColor = lens ? Front.amber : Front.blue }
        for k in p.knobs { frontShow(k) }
        let out = DACPanel.shared.excluded, face: String = out ? "DAC esclusi" : "Escludi i DAC"
        p.keyOut.on = out
        if p.keyOut.title != face { p.keyOut.title = face }
        dacGraphRefresh()
        let live = DACPanel.shared.dacOn
        let w0: [Double] = live ? colorPanel.impulse.now : [], w1: [Double] = live ? colorPanel.impulse.before : []
        if p.hit.now != w0 { p.hit.now = w0 }
        if p.hit.before != w1 { p.hit.before = w1 }
        let s = DACPanel.shared.lensed(DACPanel.shared.dacSetting()), fs = audio.sampleRate > 0 ? audio.sampleRate : 44100
        let key = dacMeasureKey(s, fs), name = dacName()
        // misura: fuori dal suono, una volta per ogni impostazione
        if s.on != 0 && key != dacPgKey && !dacPgBusy {
            dacPgBusy = true
            DispatchQueue.global(qos: .utility).async { [weak self] in
                var set = s, rep = eqc_dac_report()
                let ok = eqc_dac_analyze(fs, &set, &rep)
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    self.dacPgBusy = false
                    if self.dacPgRep != nil && self.dacPgName != name { self.dacPgOld = self.dacPgRep; self.dacPgOldName = self.dacPgName }
                    self.dacPgKey = key; self.dacPgName = name; self.dacPgRep = ok != 0 ? rep : nil
                    self.dacPageRefresh()
                }
            }
        }
        let fresh = s.on != 0 && key == dacPgKey
        let show: String = s.on == 0 ? "off " + name : (fresh ? key : "wait")
        if show != p.traitsKey {
            p.traitsKey = show
            p.traits.wait = s.on == 0 ? "DAC spento: il suono passa intatto" : "lo sto misurando…"
            if fresh, let r = dacPgRep {
                p.traits.rows = DacTraits.make(r); p.map.here = (r.thd_pct, r.noise_dbfs)
            } else { p.traits.rows = []; p.map.here = nil }
            p.map.now = name; p.map.before = dacPgOldName == name ? "" : dacPgOldName
            p.map.needsDisplay = true
        }
        dacRoadShow(p, s, fs, name)
        dacWords(p, s, name, fresh)
    }
    private func dacRoadShow(_ p: DacPage, _ s: eqc_dac, _ fs: Double, _ name: String) {
        let out = audio.output
        let filt = DACHint.filters.first { $0.id == Int(s.filter) }?.name ?? ""
        let key = "\(name) \(s.on) \(s.filter) \(s.os) \(s.stage) \(fs) \(out?.uid ?? "") \(Antichi.on)"
        guard key != p.roadKey else { return }
        p.roadKey = key
        let on = s.on != 0
        let kHz: String = fs.truncatingRemainder(dividingBy: 1000) == 0 ? "\(Int(fs / 1000)) kHz" : DacTraits.comma("%.1f kHz", fs / 1000)
        let how: [Int: (String, String)] = [0: ("ricostruisce la curva", "fra un punto e l'altro"), 1: ("ricostruisce la curva", "con 2.048 coefficienti"), 2: ("ricostruisce la curva", "con 8.192 coefficienti"),
            3: ("ricostruisce la curva", "col taglio più ripido"), 4: ("toglie quasi tutta l'eco", "prima dei colpi"), 5: ("arrotonda piano gli alti,", "pochissima eco"), 6: ("non ricostruisce:", "alti appena più dolci")]
        let f = how[Int(s.filter)] ?? ("", "")
        let stages = ["neutra", "op-amp", "transistor", "valvola", "trasformatore"], st = max(0, min(4, Int(s.stage)))
        let warm: (String, String) = st >= 3 ? ("aggiunge calore,", "armoniche pari") : st > 0 ? ("un velo di carattere", "suo") : ("di suo non aggiunge", "calore")
        let times: Int = s.os == 0 ? 8 : Int(s.os)
        var os = fs < 50000 ? "campioni ×\(times)" : "campioni moltiplicati"
        if s.filter == 6 { os = "un campione alla volta" }
        let bt = out?.isBluetooth ?? false
        let small1: String = Antichi.on ? "Zenone · Filtro" : "Filtro", small2: String = Antichi.on ? "Archita · DAC" : "DAC"
        var l: [DacRoad.Step] = []
        l.append(DacRoad.Step(small: "Il brano", big: kHz, a: "arriva a punti,", b: "\(Int(fs)) al secondo", blue: false))
        l.append(DacRoad.Step(small: small1, big: on ? filt : "spento", a: on ? f.0 : "passa tutto", b: on ? f.1 : "com'è", blue: on))
        l.append(DacRoad.Step(small: small2, big: name, a: on ? "aggiunge il suo carattere:" : "passa tutto", b: on ? os : "com'è", blue: on))
        l.append(DacRoad.Step(small: "Uscita del DAC", big: on ? stages[st] : "spenta", a: on ? warm.0 : "passa tutto", b: on ? warm.1 : "com'è", blue: false))
        l.append(DacRoad.Step(small: "Dove ascolti", big: out?.displayName ?? "uscita", a: bt ? "il DAC vero è" : "qui c'è il DAC vero,", b: bt ? "dentro la cuffia" : "quello che fa il suono", blue: false))
        p.road.steps = l
        let m = DACPanel.shared.model ?? DACPanel.shared.baseModel
        p.road.note = on ? (m?.note ?? "") : ""
    }
    private func dacWords(_ p: DacPage, _ s: eqc_dac, _ name: String, _ fresh: Bool) {
        var body = "", versus = "", diff = ""
        if s.on == 0 {
            body = "Il DAC virtuale è spento: senti solo quello vero. Gira Archita, o clicca un punto della mappa, per accenderne uno."
            if demiurgo && sup.active("DAC") && supScene >= 0 { body = "Il Demiurgo lo tiene spento: in questo brano un DAC virtuale non aggiungerebbe niente che si senta. Suona solo quello vero." }
            if DACPanel.shared.excluded { body = "I DAC virtuali sono esclusi, anche per Demiurgo e Tiranno. Suona solo quello vero. Per riaverli premi «DAC esclusi»." }
        }
        else if fresh, let r = dacPgRep {
            body = DACJudge.overall(r, filter: Int(s.filter), stage: Int(s.stage), char: Int(s.character))
            if DACPanel.shared.lens { body = "LENTE ACCESA. Stai sentendo una caricatura: i difetti di questo DAC sono ingranditi, con le stesse proporzioni. Clicca altri punti della mappa e senti come cambia il carattere." }
            else if sup.active("DAC") && supScene > 0 {
                let chief: String = demiurgo ? "Demiurgo" : "Supervisore"
                body += " L'ha scelto il \(chief) per: \(Advisor.sceneNames[min(supScene, Advisor.sceneNames.count - 1)])."
            }
            if let o = dacPgOld, dacPgOldName != name { versus = "Cosa cambia rispetto a: " + dacPgOldName; diff = DacTraits.compare(o, r) }
            else { versus = "Quanto conta"; diff = "Fra due DAC moderni quasi niente. Si sente di più con un NOS, un vecchio Philips o il PS Audio." }
        } else { body = "Lo sto misurando, un attimo…" }
        let all = body + versus + diff
        guard all != p.wrote else { return }
        p.wrote = all
        let t = NSMutableAttributedString()
        func add(_ x: String, _ size: CGFloat, _ c: NSColor) { t.append(NSAttributedString(string: x, attributes: [.font: Theme.font(size, .regular), .foregroundColor: c])) }
        add("In parole semplici\n", 12.5, Front.ivory)
        add(body, 11.5, Front.ivory)
        if !versus.isEmpty { add("\n" + versus + "\n", 11, Front.amber); add(diff, 11.5, Front.dim) }
        p.words.attributedStringValue = t
        p.words.toolTip = body + "\n" + diff + "\nSono modelli «ispirati a»: seguono le misure pubblicate, non sono copie degli apparecchi."
    }
}
