// 0.15.0 Scheda Analisi: spettro FFT (ingresso e uscita) e mappa della distorsione (a quali frequenze EQPec aggiunge qualcosa).
import AppKit

/// Grafico su asse logaritmico 20 Hz - 20 kHz. mode 0 = spettro, mode 1 = mappa della distorsione.
final class AnaGraph: FlippedView {
    var mode = 0
    var fmin = 20.0, fmax = 20000.0
    var inDb: [Float] = [], outDb: [Float] = [], peakDb: [Float] = []
    var relDb: [Float] = []          // mappa: residuo rispetto al segnale (dB)
    var showIn = true, showPeak = true
    var note = ""

    override func draw(_ dirtyRect: NSRect) {
        Front.window(bounds)
        let L: CGFloat = 40, R: CGFloat = 12, T: CGFloat = 22, B: CGFloat = 22
        let w = bounds.width - L - R, h = bounds.height - T - B
        let top: Double = 0, bot: Double = mode == 0 ? -120 : -90
        func x(_ f: Double) -> CGFloat { L + CGFloat(log(f / fmin) / log(fmax / fmin)) * w }
        func y(_ db: Double) -> CGFloat { T + CGFloat((top - max(bot, min(top, db))) / (top - bot)) * h }
        // griglia
        Theme.line.setStroke()
        for f in [50.0, 100, 200, 500, 1000, 2000, 5000, 10000] {
            let p = NSBezierPath(); p.move(to: NSPoint(x: x(f), y: T)); p.line(to: NSPoint(x: x(f), y: T + h)); p.lineWidth = 0.5; p.stroke()
            let t = f >= 1000 ? "\(Int(f / 1000))k" : "\(Int(f))"
            Theme.draw(t, at: NSPoint(x: x(f), y: T + h + 4), size: 9)
        }
        let step: Double = mode == 0 ? 20 : 30   // 0.41.0 ogni 10 dB i numeri si coprivano
        var db = top
        while db >= bot {
            let p = NSBezierPath(); p.move(to: NSPoint(x: L, y: y(db))); p.line(to: NSPoint(x: L + w, y: y(db))); p.lineWidth = 0.5; p.stroke()
            Theme.draw("\(Int(db))", at: NSPoint(x: L - 18, y: y(db) - 6), size: 9)
            db -= step
        }
        Theme.draw(note, at: NSPoint(x: L + 6, y: 4), size: 10, color: Theme.dim, align: .left)
        let n = mode == 0 ? outDb.count : relDb.count
        guard n > 1 else { return }
        func fx(_ i: Int) -> Double { fmin * exp(log(fmax / fmin) * (Double(i) + 0.5) / Double(n)) }
        if mode == 0 {
            func line(_ v: [Float], _ c: NSColor, _ width: CGFloat) {
                guard v.count == n else { return }
                let p = NSBezierPath()
                for i in 0..<n { let pt = NSPoint(x: x(fx(i)), y: y(Double(v[i]))); if i == 0 { p.move(to: pt) } else { p.line(to: pt) } }
                c.setStroke(); p.lineWidth = width; p.stroke()
            }
            if showIn { line(inDb, Theme.dim.withAlphaComponent(0.8), 1) }
            if showPeak { line(peakDb, Theme.accent.withAlphaComponent(0.35), 1) }
            line(outDb, Theme.accent, 1.5)
        } else {
            // barre: verde sotto -60 dB (0,1%), ambra fino a -40 dB (1%), rosso sopra
            let bw = max(1, w / CGFloat(n) - 1)
            for i in 0..<n {
                let v = Double(relDb[i])
                guard v > bot + 1 else { continue }
                let c = v > -40 ? Theme.red : v > -60 ? Theme.amber : Theme.green
                c.setFill()
                NSBezierPath(rect: NSRect(x: x(fx(i)) - bw / 2, y: y(v), width: bw, height: y(bot) - y(v))).fill()
            }
            Theme.draw("1%", at: NSPoint(x: L + w - 22, y: y(-40) - 12), size: 9, color: Theme.red)
            Theme.draw("0,1%", at: NSPoint(x: L + w - 26, y: y(-60) - 12), size: 9, color: Theme.amber)
        }
    }
}

final class AnalysisPanel: FlippedView {
    let spec = AnaGraph()
    let map = AnaGraph()
    let summary = label("Fai partire un brano.", 12, Theme.ink)
    // 0.16.3 dinamica del brano e dopo EQPec · 0.18.1 caratteri sempre della stessa grandezza (non si rimpicciolisce), su una riga sua
    let dynText: NSTextField = {
        let t = NSTextField(labelWithString: "")
        t.font = Theme.font(11, .regular); t.textColor = Theme.accent; t.lineBreakMode = .byTruncatingTail
        return t
    }()
    let causes = NSTextField(wrappingLabelWithString: "")
    let slow = SlowText(frame: .zero)   // 0.16.10
    private var slowFeed: Timer?
    let peakCheck = NSButton(checkboxWithTitle: "Picchi", target: nil, action: nil)
    let inCheck = NSButton(checkboxWithTitle: "Ingresso", target: nil, action: nil)
    let autoCheck = NSButton(checkboxWithTitle: "Volume giusto da solo", target: nil, action: nil)
    let bypassButton = NSButton(title: "Ascolta l'originale, stesso volume", target: nil, action: nil)
    var onBypass: (() -> Void)?
    var onABX: ((Int) -> Void)?
    var onBitTest: (() -> Void)?
    let bitButton = NSButton(title: "Prova bit perfect", target: nil, action: nil)
    let abxText = label("", 11, Theme.ink)
    private var abxButtons: [NSButton] = []
    let abxMode = NSPopUpButton(frame: .zero, pullsDown: false)
    let what = NSPopUpButton(frame: .zero, pullsDown: false)   // 0.16.3 tutto EQPec oppure solo il DAC
    var dacOnly: Bool { what.indexOfSelectedItem == 1 }
    /// evidenzia il tasto in ascolto (0 A, 1 B, 2 X), -1 nessuno
    func abxPlayingMark(_ k: Int) {
        for (i, b) in abxButtons.prefix(3).enumerated() { b.state = i == k ? .on : .off }
    }
    var onAuto: ((Bool) -> Void)?
    private var boxes: [ActionBox] = []
    private func box(_ f: @escaping (Any) -> Void) -> ActionBox { let b = ActionBox(f); boxes.append(b); return b }
    private func put(_ v: NSView, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) { v.frame = NSRect(x: x, y: y, width: w, height: h); addSubview(v) }

    func build(auto: Bool) {
        let t = label("", 10)
        t.attributedStringValue = NSAttributedString(string: "DISTORSIONE", attributes: [.kern: 3.0, .font: Theme.font(10, .regular), .foregroundColor: Theme.accent])
        put(t, 4, 6, 116, 14)
        let pb = box { [weak self] _ in guard let self = self else { return }; self.spec.showPeak = self.peakCheck.state == .on; self.spec.peakDb = []; self.spec.needsDisplay = true }
        peakCheck.state = .on; peakCheck.target = pb; peakCheck.action = #selector(ActionBox.fire(_:))
        what.addItems(withTitles: ["Tutto EQPec", "Solo il DAC"]); what.controlSize = .small
        what.toolTip = "Tutto EQPec: cosa cambia fra il brano e quello che esce. Solo il DAC: cosa entra nel DAC virtuale e cosa ne esce, e cosa aggiunge lui."
        let wb = box { [weak self] _ in self?.whatChanged() }
        what.target = wb; what.action = #selector(ActionBox.fire(_:))
        put(what, 118, 0, 118, 22)
        put(peakCheck, 240, 2, 66, 20)
        let ib = box { [weak self] _ in guard let self = self else { return }; self.spec.showIn = self.inCheck.state == .on; self.spec.needsDisplay = true }
        inCheck.state = .on; inCheck.target = ib; inCheck.action = #selector(ActionBox.fire(_:))
        put(inCheck, 306, 2, 84, 20)
        let bb = box { [weak self] _ in self?.onBypass?() }
        bypassButton.bezelStyle = .rounded; bypassButton.controlSize = .small
        bypassButton.target = bb; bypassButton.action = #selector(ActionBox.fire(_:))
        bypassButton.toolTip = "Passa al suono originale allo stesso volume di EQPec (e ritorno): il confronto non premia il più forte"
        put(bypassButton, 392, 0, 196, 24)
        let ab = box { [weak self] _ in guard let self = self else { return }; self.onAuto?(self.autoCheck.state == .on) }
        autoCheck.state = auto ? .on : .off; autoCheck.target = ab; autoCheck.action = #selector(ActionBox.fire(_:))
        autoCheck.toolTip = "EQPec gira da solo la manopola LIVELLO (il suo volume): la alza piano finché suona forte come l'originale, e la abbassa di mezzo dB se i picchi vengono tagliati. Così non suona mai più piano del brano, e non distorce."
        put(autoCheck, 592, 2, 176, 20)
        spec.mode = 0; spec.note = "Le frequenze della musica · grigio: come entra in EQPec · blu: come esce verso le cuffie"
        put(spec, 0, 28, 768, 162)
        dynText.alignment = .right
        dynText.toolTip = "Dinamica (DR): differenza fra i picchi e il volume medio dei passaggi forti, misurata a blocchi di 3 s dall'inizio del brano. 14 o più: molto aperto (es. The Nightfly). 10: compresso. 8 o meno: schiacciato. Se il numero dopo EQPec è più basso di quello del brano, EQPec sta comprimendo."
        put(dynText, 200, 46, 560, 16)   // 0.18.1 un po' piu' in basso, sotto la scritta del grafico, larga
        map.mode = 1; map.note = "Suoni nuovi creati da EQPec (barra più alta = più vicini alla musica) · verde: non si sentono · ambra: appena · rosso: si sentono"
        put(map, 0, 194, 768, 110)
        summary.lineBreakMode = .byTruncatingTail
        put(summary, 4, 308, 760, 18)
        causes.font = Theme.font(11, .regular); causes.textColor = Theme.inkDim
        put(causes, 4, 326, 760, 64)
        // 0.16.10 i messaggi cambiano piano (almeno 5 s), si fermano col mouse sopra e si possono scorrere con lo storico
        summary.isHidden = true; causes.isHidden = true
        put(slow, 4, 306, 760, 86)
        slowFeed = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            self.slow.push(head: self.summary.stringValue, body: self.causes.stringValue)
        }
        // 0.16.0 test alla cieca
        let tt = label("", 10)
        tt.attributedStringValue = NSAttributedString(string: "TEST ALLA CIECA", attributes: [.kern: 2.0, .font: Theme.font(10, .regular), .foregroundColor: Theme.accent])
        put(tt, 4, 398, 130, 14); testTitle = tt
        abxMode.addItems(withTitles: ["EQPec contro originale", "Memoria A contro B", "DAC contro DAC", "Gara: il tuo suono", "Gara dei sapori"])
        abxMode.controlSize = .small
        let mb = box { [weak self] _ in guard let self = self else { return }; self.showPick(); self.onABX?(10 + self.abxMode.indexOfSelectedItem) }
        abxMode.target = mb; abxMode.action = #selector(ActionBox.fire(_:))
        put(abxMode, 134, 394, 180, 22)
        for (i, t) in ["A", "B", "X", "X è A", "X è B", "Nuovo test"].enumerated() {
            let b = NSButton(title: t, target: nil, action: nil)
            b.bezelStyle = .rounded; b.controlSize = .small
            if i < 3 { b.setButtonType(.pushOnPushOff) }
            let bx = box { [weak self] _ in self?.onABX?(i == 5 ? 5 : i) }
            b.target = bx; b.action = #selector(ActionBox.fire(_:))
            let xs: [CGFloat] = [322, 364, 406, 460, 530, 610]
            put(b, xs[i], 393, i < 3 ? 40 : (i == 5 ? 100 : 66), 24)
            abxButtons.append(b)
        }
        abxText.lineBreakMode = .byTruncatingTail
        abxText.stringValue = "Ascolta A e B, poi X (uno dei due, a caso) e indovina. Durante il test guarda solo qui, non i pulsanti in alto."
        put(abxText, 4, 424, 760, 18)
        let hint = label("Dopo almeno 8 risposte ti dico se la differenza la senti davvero o se potrebbe essere fortuna. Il volume è lo stesso per A e B solo nel confronto con l'originale.", 10, Theme.inkDim)
        hint.lineBreakMode = .byTruncatingTail
        put(hint, 4, 444, 590, 16); testHint = hint
        // 0.34.0 i due DAC da confrontare
        for (i, p) in [dacA, dacB].enumerated() {
            p.addItems(withTitles: DACModel.all.map { (i == 0 ? "A: " : "B: ") + DacMap.short($0.name) })
            p.controlSize = .small
            let want = i == 0 ? "PS Audio" : "Chord DAVE"
            p.selectItem(at: DACModel.all.firstIndex { $0.name.hasPrefix(want) } ?? i)
            let pb2 = box { [weak self] _ in self?.onABX?(5) }
            p.target = pb2; p.action = #selector(ActionBox.fire(_:))
            put(p, 4 + CGFloat(i) * 250, 441, 240, 22)
        }
        // 0.16.7 prova Bypass bit perfect
        bitButton.bezelStyle = .rounded; bitButton.controlSize = .small
        bitButton.toolTip = "Per 2,5 secondi mette EQPec in Bypass e controlla se i campioni escono identici, bit per bit, a come arrivano. Poi controlla anche volume, Musica e orologio. Serve musica che suona."
        let bitBox = box { [weak self] _ in self?.onBitTest?() }
        bitButton.target = bitBox; bitButton.action = #selector(ActionBox.fire(_:))
        put(bitButton, 604, 440, 160, 24)
        // 0.18.3 i test si possono chiudere (e riaprire): restano nascosti anche alla prossima apertura
        testViews = [abxMode, abxText, hint, bitButton] + abxButtons
        testToggle.isBordered = false
        testToggle.target = self; testToggle.action = #selector(toggleTests)
        put(testToggle, 690, 396, 74, 16)
        setTests(hidden: UserDefaults.standard.bool(forKey: "hideTests"))
    }
    private var testViews: [NSView] = []
    private var testTitle: NSView?
    private var testHint: NSView?
    private var garaOver = false
    func garaFace(done: Bool) { garaOver = done; showPick() }
    let dacA = NSPopUpButton(frame: .zero, pullsDown: false), dacB = NSPopUpButton(frame: .zero, pullsDown: false)
    /// i due elenchi si vedono solo nel modo DAC contro DAC
    func showPick() {
        let closed = abxMode.isHidden, dac = abxMode.indexOfSelectedItem == 2
        dacA.isHidden = closed || !dac; dacB.isHidden = closed || !dac
        testHint?.isHidden = closed || abxMode.indexOfSelectedItem >= 2
        // 0.36.0 nella gara gli stessi tasti dicono altro
        let g = abxMode.indexOfSelectedItem >= 3
        if abxButtons.count == 6 {
            abxButtons[2].isHidden = closed || g
            let t = g ? ["A", "B", "X", "Meglio A", "Meglio B", garaOver ? "Ricomincia" : "Uguali"] : ["A", "B", "X", "X è A", "X è B", "Nuovo test"]
            let xs: [CGFloat] = g ? [322, 364, 406, 418, 502, 586] : [322, 364, 406, 460, 530, 610]
            for i in 0..<6 {
                abxButtons[i].title = t[i]
                abxButtons[i].frame.origin.x = xs[i]
                abxButtons[i].frame.size.width = i < 3 ? 40 : (g ? (i == 5 ? 98 : 84) : (i == 5 ? 100 : 66))
            }
        }
    }
    let testToggle = NSButton(title: "", target: nil, action: nil)
    @objc private func toggleTests() { setTests(hidden: !(testViews.first?.isHidden ?? false)) }
    func setTests(hidden: Bool) {
        for v in testViews { v.isHidden = hidden }
        showPick()
        // 0.20.0 test chiusi: lo spazio va al testo del giudizio
        slow.frame.size.height = hidden ? 146 : 86
        testTitle?.frame.origin.y = hidden ? 460 : 398
        testToggle.frame.origin.y = hidden ? 458 : 396
        UserDefaults.standard.set(hidden, forKey: "hideTests")
        testToggle.attributedTitle = NSAttributedString(string: hidden ? "mostra ▸" : "chiudi ✕", attributes: [.foregroundColor: Theme.accent, .font: Theme.font(10, .regular)])
        testToggle.toolTip = hidden ? "Mostra il test alla cieca e la prova bit perfect" : "Chiudi il test alla cieca e la prova bit perfect (li riapri da qui)"
    }

    func whatChanged() {
        spec.peakDb = []; map.relDb = []; map.needsDisplay = true
        spec.note = dacOnly ? "Solo il DAC · grigio: cosa entra nel DAC · blu: cosa ne esce" : "Le frequenze della musica · grigio: come entra in EQPec · blu: come esce verso le cuffie"
        map.note = dacOnly ? "Suoni nuovi aggiunti dal solo DAC (rumore, difetti, stadio d'uscita), frequenza per frequenza · verde: non si sentono · ambra: appena · rosso: si sentono"
                           : "Suoni nuovi creati da EQPec (barra più alta = più vicini alla musica) · verde: non si sentono · ambra: appena · rosso: si sentono"
        spec.needsDisplay = true
        onWhat?()
    }
    var onWhat: (() -> Void)?

    func setSpectrum(inDb: [Float], outDb: [Float]) {
        spec.inDb = inDb; spec.outDb = outDb
        if spec.showPeak {
            if spec.peakDb.count != outDb.count { spec.peakDb = outDb }
            else { for i in 0..<outDb.count { spec.peakDb[i] = max(outDb[i], spec.peakDb[i] - 0.4) } }   // i picchi scendono piano
        }
        spec.needsDisplay = true
    }
}
