import AppKit

/// 0.13.8 Solo bande: suonano solo una o piu' finestre di frequenza (da Hz a Hz), il resto si spegne.
/// Serve ad ascoltare una zona per volta (bassi, voci, sibilanti…) e trovare i difetti. Spento a ogni avvio.
struct SoloWin: Equatable {
    var lo: Double, hi: Double, use: Bool
    static let n = 4
    static let defaults = [SoloWin(lo: 60, hi: 250, use: true), SoloWin(lo: 500, hi: 2000, use: false),
                           SoloWin(lo: 2000, hi: 5000, use: false), SoloWin(lo: 10000, hi: 20000, use: false)]
    static let colors = [Theme.c(74, 158, 255), Theme.c(90, 180, 110), Theme.c(222, 160, 70), Theme.c(180, 120, 220)]
    static func hz(_ f: Double) -> String {
        f < 1000 ? String(format: "%.0f Hz", f) : String(format: f < 10000 ? "%.1f kHz" : "%.0f kHz", f / 1000).replacingOccurrences(of: ".", with: ",")
    }
    /// cursori: 20 Hz - 20 kHz in scala logaritmica
    static func t(_ f: Double) -> Double { log10(max(20, min(20000, f)) / 20) / 3 }
    static func f(_ t: Double) -> Double { 20 * pow(1000, max(0, min(1, t))) }
}

final class SoloView: FlippedView {
    var wins: [SoloWin] = SoloWin.defaults { didSet { needsDisplay = true } }
    var on = false { didSet { needsDisplay = true } }
    var listen = -1 { didSet { needsDisplay = true } }
    var selected = 0 { didSet { needsDisplay = true } }
    var spectrum: [Double] = [] { didSet { needsDisplay = true } }
    var onDrag: ((Int, SoloWin, Bool) -> Void)?   // finestra, nuovi valori, fine del trascinamento
    var onSelect: ((Int) -> Void)?
    private enum Grab { case lo, hi, move }
    private var grab: (Int, Grab, Double, SoloWin)?
    private func x(_ f: Double) -> CGFloat { 20 + CGFloat(Axis.t(f)) * (bounds.width - 40) }
    private func fx(_ x: CGFloat) -> Double { Axis.f(Double((x - 20) / (bounds.width - 40))) }
    private func plays(_ w: Int) -> Bool { wins[w].use && (listen < 0 || listen == w) }

    override func draw(_ dirtyRect: NSRect) {
        Theme.panel.setFill(); NSBezierPath(roundedRect: bounds, xRadius: 12, yRadius: 12).fill()
        let top: CGFloat = 12, base = bounds.height - 22
        for (f, l) in Axis.labels {
            Theme.line.setFill(); NSRect(x: x(f), y: top, width: 0.5, height: base - top).fill()
            Theme.draw(l, at: NSPoint(x: x(f), y: bounds.height - 10), size: 9)
        }
        // spettro: le barre dentro una finestra che suona prendono il suo colore
        if spectrum.count > 1 {
            let n = spectrum.count
            let bw = max(1.5, (bounds.width - 40) / CGFloat(n) - (n > 60 ? 1 : 2))
            for (i, db) in spectrum.enumerated() {
                let f = Axis.f((Double(i) + 0.5) / Double(n))
                let h = CGFloat(max(0, min(1, (db + 84) / 78))) * (base - top - 6)
                if h < 1 { continue }
                var c = Theme.dark ? Theme.c(52, 56, 64) : Theme.c(70, 67, 62)
                if on, let w = (0..<wins.count).first(where: { plays($0) && f >= wins[$0].lo && f <= wins[$0].hi }) { c = SoloWin.colors[w].withAlphaComponent(0.75) }
                c.setFill()
                NSBezierPath(roundedRect: NSRect(x: x(f) - bw / 2, y: base - h, width: bw, height: h), xRadius: 1.5, yRadius: 1.5).fill()
            }
        }
        // con Solo acceso: velo scuro su tutto, le finestre che suonano restano chiare
        if on {
            NSGraphicsContext.saveGraphicsState()
            let clip = NSBezierPath(rect: NSRect(x: 14, y: top, width: bounds.width - 28, height: base - top))
            for w in wins.indices where plays(w) { clip.appendRect(NSRect(x: x(wins[w].lo), y: top, width: x(wins[w].hi) - x(wins[w].lo), height: base - top)) }
            clip.windingRule = .evenOdd; clip.addClip()
            Theme.c(0, 0, 0, 0.35).setFill(); NSRect(x: 14, y: top, width: bounds.width - 28, height: base - top).fill()
            NSGraphicsContext.restoreGraphicsState()
        }
        for w in wins.indices {
            let r = NSRect(x: x(wins[w].lo), y: top, width: max(2, x(wins[w].hi) - x(wins[w].lo)), height: base - top)
            let c = SoloWin.colors[w]
            let live = plays(w)
            c.withAlphaComponent(live ? (on ? 0.16 : 0.10) : 0.04).setFill(); NSBezierPath(rect: r).fill()
            let p = NSBezierPath(rect: r.insetBy(dx: 0.5, dy: 0.5)); p.lineWidth = w == selected ? 2 : 1
            if !live { p.setLineDash([4, 3], count: 2, phase: 0) }
            c.withAlphaComponent(live ? 0.95 : 0.45).setStroke(); p.stroke()
            // maniglie sui bordi
            for ex in [r.minX, r.maxX] { c.withAlphaComponent(live ? 1 : 0.5).setFill(); NSBezierPath(roundedRect: NSRect(x: ex - 3, y: r.midY - 14, width: 6, height: 28), xRadius: 3, yRadius: 3).fill() }
            Theme.draw("\(w + 1)", at: NSPoint(x: r.midX, y: top + 12), size: 12, color: c.withAlphaComponent(live ? 1 : 0.5), weight: .semibold)
        }
    }

    override func mouseDown(with ev: NSEvent) {
        let p = convert(ev.locationInWindow, from: nil)
        let order = [selected] + wins.indices.filter { $0 != selected }
        for w in order {
            let a = x(wins[w].lo), b = x(wins[w].hi)
            let g: Grab? = abs(p.x - a) < 7 ? .lo : abs(p.x - b) < 7 ? .hi : (p.x > a && p.x < b ? .move : nil)
            if let g = g { grab = (w, g, fx(p.x), wins[w]); if w != selected { selected = w; onSelect?(w) }; return }
        }
    }
    override func mouseDragged(with ev: NSEvent) {
        guard let gr = grab else { return }
        let (w, g, f0, start) = gr
        let f = max(20, min(Axis.fMax, fx(convert(ev.locationInWindow, from: nil).x)))
        var n = start
        switch g {
        case .lo: n.lo = min(f, start.hi / 1.12)
        case .hi: n.hi = max(f, start.lo * 1.12)
        case .move:
            var r = f / f0
            r = max(20 / start.lo, min(Axis.fMax / start.hi, r))
            n.lo = start.lo * r; n.hi = start.hi * r
        }
        wins[w] = n; onDrag?(w, n, false)
    }
    override func mouseUp(with ev: NSEvent) {
        if let gr = grab { onDrag?(gr.0, wins[gr.0], true) }
        grab = nil
    }
}

final class SoloPanel: FlippedView {
    let view = SoloView()
    let powerSwitch = NSSwitch()
    let stateLabel = label("", 12, Theme.ink)
    var onChange: (() -> Void)?
    var wins: [SoloWin] { get { view.wins } set { view.wins = newValue; refreshRows() } }
    var on: Bool { get { view.on } set { view.on = newValue; powerSwitch.state = newValue ? .on : .off; refreshState() } }
    var listen: Int { get { view.listen } set { view.listen = newValue; refreshListen(); refreshState() } }
    private var boxes: [ActionBox] = []
    private var listenButtons: [NSButton] = []
    private var useChecks: [NSButton] = [], rangeLabels: [NSTextField] = [], loSliders: [NSSlider] = [], hiSliders: [NSSlider] = [], soloButtons: [NSButton] = []
    private var rowMarks: [NSTextField] = []
    private func box(_ f: @escaping (Any) -> Void) -> ActionBox { let b = ActionBox(f); boxes.append(b); return b }
    private func put(_ v: NSView, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) { v.frame = NSRect(x: x, y: y, width: w, height: h); addSubview(v) }

    func build() {
        let t = label("", 10)
        t.attributedStringValue = NSAttributedString(string: "SOLO BANDE", attributes: [.kern: 3.0, .font: Theme.font(10, .regular), .foregroundColor: Theme.accent])
        put(t, 4, 6, 110, 14)
        powerSwitch.controlSize = .small
        let sb = box { [weak self] s in
            guard let self = self else { return }
            self.view.on = (s as? NSSwitch)?.state == .on
            self.refreshState(); self.onChange?()
        }
        powerSwitch.target = sb; powerSwitch.action = #selector(ActionBox.fire(_:))
        powerSwitch.toolTip = "Acceso: suonano solo le finestre di frequenza scelte, il resto si spegne (passaggi morbidi, niente clic). Si spegne da solo alla riapertura di EQPec."
        put(powerSwitch, 112, 2, 40, 22)
        stateLabel.lineBreakMode = .byTruncatingTail
        put(stateLabel, 158, 5, 330, 16)
        // ascolta: tutte le finestre accese, oppure una sola
        put(label("Ascolta:", 11, Theme.inkDim), 496, 5, 54, 16)
        for k in -1..<SoloWin.n {
            let b = box { [weak self] _ in self?.pickListen(k) }
            let btn = textButton(k < 0 ? "Tutte" : "\(k + 1)", Theme.dim, b, #selector(ActionBox.fire(_:)))
            btn.toolTip = k < 0 ? "Suonano tutte le finestre spuntate" : "Suona solo la finestra \(k + 1)"
            put(btn, k < 0 ? 548 : 596 + CGFloat(k) * 42, 2, k < 0 ? 46 : 38, 22)
            listenButtons.append(btn)
        }
        view.frame = NSRect(x: 0, y: 30, width: 768, height: 200); addSubview(view)
        view.onDrag = { [weak self] w, _, _ in self?.refreshRows(); self?.onChange?() }
        view.onSelect = { [weak self] _ in self?.refreshRows() }
        // una riga per finestra
        for w in 0..<SoloWin.n {
            let y = 254 + CGFloat(w) * 30
            let mark = label("\(w + 1)", 12, SoloWin.colors[w], weight: .semibold, align: .center)
            mark.wantsLayer = true; mark.layer?.cornerRadius = 4; mark.layer?.backgroundColor = SoloWin.colors[w].withAlphaComponent(0.18).cgColor
            put(mark, 4, y + 2, 22, 18); rowMarks.append(mark)
            let cb = NSButton(checkboxWithTitle: "", target: nil, action: nil)
            let ub = box { [weak self] s in
                guard let self = self else { return }
                var a = self.view.wins; a[w].use = (s as? NSButton)?.state == .on; self.view.wins = a
                if !a[w].use && self.view.listen == w { self.view.listen = -1; self.refreshListen() }
                self.refreshRows(); self.refreshState(); self.onChange?()
            }
            cb.target = ub; cb.action = #selector(ActionBox.fire(_:)); cb.toolTip = "Spunta: la finestra \(w + 1) suona quando Solo bande è acceso"
            put(cb, 32, y + 2, 22, 18); useChecks.append(cb)
            let rl = label("", 12, Theme.ink)
            put(rl, 56, y + 3, 170, 16); rangeLabels.append(rl)
            for k in 0..<2 {
                let s = NSSlider(value: 0, minValue: 0, maxValue: 1, target: nil, action: nil)
                s.controlSize = .small; s.isContinuous = true
                let b = box { [weak self] v in
                    guard let self = self, let sl = v as? NSSlider else { return }
                    var a = self.view.wins
                    let f = SoloWin.f(sl.doubleValue)
                    if k == 0 { a[w].lo = min(f, a[w].hi / 1.12) } else { a[w].hi = max(f, a[w].lo * 1.12) }
                    self.view.wins = a; self.view.selected = w
                    self.refreshRows(); self.onChange?()
                }
                s.target = b; s.action = #selector(ActionBox.fire(_:))
                s.toolTip = k == 0 ? "Da (frequenza più bassa che suona)" : "A (frequenza più alta che suona)"
                put(s, 232 + CGFloat(k) * 196, y + 1, 186, 20)
                if k == 0 { loSliders.append(s) } else { hiSliders.append(s) }
            }
            let ob = box { [weak self] _ in self?.pickListen(self?.view.listen == w ? -1 : w) }
            let btn = textButton("Ascolta solo questa", Theme.accent, ob, #selector(ActionBox.fire(_:)))
            put(btn, 628, y, 136, 22); soloButtons.append(btn)
        }
        put(label("da", 10, Theme.inkDim), 232, 236, 30, 13); put(label("a", 10, Theme.inkDim), 428, 236, 30, 13)
        put(label("Nel grafico: trascina i bordi di una finestra per allargarla, il centro per spostarla.", 10, Theme.inkDim, align: .right), 464, 236, 300, 13)
        // zone pronte: mettono la finestra selezionata
        put(label("Zone pronte (finestra scelta):", 11, Theme.inkDim), 4, 382, 190, 16)
        var px: CGFloat = 192
        for (n, lo, hi) in [("Sub", 20.0, 60.0), ("Bassi", 60, 250), ("Medio-bassi", 250, 500), ("Medi", 500, 2000), ("Presenza", 2000, 5000), ("Brillanza", 5000, 10000), ("Aria", 10000, 20000)] {
            let b = box { [weak self] _ in
                guard let self = self else { return }
                var a = self.view.wins; let w = self.view.selected
                a[w].lo = lo; a[w].hi = min(hi, Axis.fMax); a[w].use = true; self.view.wins = a
                self.refreshRows(); self.refreshState(); self.onChange?()
            }
            let btn = textButton(n, Theme.accent, b, #selector(ActionBox.fire(_:)))
            btn.toolTip = "\(SoloWin.hz(lo)) – \(SoloWin.hz(hi))"
            let w = CGFloat(n.count) * 7 + 14
            put(btn, px, 379, w, 22); px += w + 4
        }
        let note = label("Serve ad ascoltare una zona per volta e trovare i difetti (rimbombi, voci dure, sibilanti). Bypass fa sentire sempre tutto il brano. Riaprendo EQPec, Solo bande è spento.", 10, Theme.inkDim)
        note.lineBreakMode = .byWordWrapping; note.maximumNumberOfLines = 2
        put(note, 4, 410, 760, 30)
        refreshRows(); refreshListen(); refreshState()
    }

    private func pickListen(_ k: Int) {
        if k >= 0 { var a = view.wins; a[k].use = true; view.wins = a; view.selected = k }
        view.listen = k
        refreshRows(); refreshListen(); refreshState(); onChange?()
    }
    func refreshRows() {
        for w in 0..<min(SoloWin.n, useChecks.count) {
            let s = view.wins[w]
            useChecks[w].state = s.use ? .on : .off
            rangeLabels[w].stringValue = "da \(SoloWin.hz(s.lo)) a \(SoloWin.hz(s.hi))"
            rangeLabels[w].textColor = s.use ? Theme.ink : Theme.inkDim
            rangeLabels[w].font = Theme.font(12, w == view.selected ? .semibold : .regular)
            loSliders[w].doubleValue = SoloWin.t(s.lo); hiSliders[w].doubleValue = SoloWin.t(s.hi)
            let mine = view.listen == w
            soloButtons[w].attributedTitle = NSAttributedString(string: mine ? "Ascolta tutte" : "Ascolta solo questa",
                attributes: [.foregroundColor: mine ? Theme.amber : Theme.accent, .font: Theme.font(11, .regular)])
        }
    }
    private func refreshListen() {
        for (i, b) in listenButtons.enumerated() {
            let k = i - 1, sel = k == view.listen
            b.attributedTitle = NSAttributedString(string: k < 0 ? "Tutte" : "\(k + 1)",
                attributes: [.foregroundColor: sel ? (k < 0 ? Theme.accent : SoloWin.colors[k]) : Theme.inkDim, .font: Theme.font(12, sel ? .semibold : .regular)])
        }
    }
    func refreshState() {
        let n = view.wins.filter { $0.use }.count
        if !view.on { stateLabel.stringValue = "Spento: suona tutto il brano"; stateLabel.textColor = Theme.inkDim }
        else if n == 0 { stateLabel.stringValue = "Acceso, ma nessuna finestra spuntata: silenzio"; stateLabel.textColor = Theme.amber }
        else if view.listen >= 0 { let s = view.wins[view.listen]; stateLabel.stringValue = "Acceso: suona solo la finestra \(view.listen + 1) (\(SoloWin.hz(s.lo))–\(SoloWin.hz(s.hi)))"; stateLabel.textColor = Theme.amber }
        else { stateLabel.stringValue = "Acceso: suona" + (n == 1 ? " solo la finestra spuntata" : "no solo le \(n) finestre spuntate"); stateLabel.textColor = Theme.amber }
    }
}
