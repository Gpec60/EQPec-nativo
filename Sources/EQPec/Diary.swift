// 0.18.3 Diario del suono: cosa entrava, cosa usciva e cosa ha cambiato EQPec da solo, negli ultimi minuti.
// E «Com'era 10 secondi fa»: per un attimo rimette le regolazioni di prima, per confrontare a orecchio.
import AppKit
import EQCore

struct DiarySample {
    var t: Date
    var content: Int          // 0 silenzio, 1 musica, 2 parlato, 3 parlato con musica
    var scene: String
    var sure: Bool
    var inBass: Double, inTreb: Double, outBass: Double, outTreb: Double   // dB rispetto ai medi
    var added: Double         // suoni aggiunti %, -1 se non misurato
}
struct DiaryEvent { var t: Date; var text: String; var who: String }

/// la striscia del tempo
final class DiaryView: NSView {
    override var isFlipped: Bool { true }
    var samples: [DiarySample] = [] { didSet { needsDisplay = true } }
    var events: [DiaryEvent] = [] { didSet { needsDisplay = true } }
    let span: TimeInterval = 300
    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.22).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
        let L: CGFloat = 70, R: CGFloat = 10, W = bounds.width - L - R
        let now = Date()
        func x(_ t: Date) -> CGFloat { L + CGFloat(1 - min(span, max(0, now.timeIntervalSince(t))) / span) * W }
        let att: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 10), .foregroundColor: NSColor.secondaryLabelColor]
        // righe: entra (contenuto), equilibrio bassi, equilibrio alti, cambi
        let rows: [(String, CGFloat, CGFloat)] = [("Suona", 8, 22), ("Bassi", 38, 60), ("Alti", 106, 60), ("Cambi", 174, 24)]
        for (n, y, h) in rows {
            (n as NSString).draw(at: NSPoint(x: 6, y: y + h / 2 - 7), withAttributes: att)
            NSColor.white.withAlphaComponent(0.05).setFill(); NSRect(x: L, y: y, width: W, height: h).fill()
        }
        // tempo
        for m in 0...5 {
            let xx = L + CGFloat(m) / 5 * W
            NSColor.white.withAlphaComponent(0.07).setFill(); NSRect(x: xx, y: 8, width: 1, height: 190).fill()
            let s = m == 5 ? "adesso" : "−\(5 - m) min"
            (s as NSString).draw(at: NSPoint(x: min(xx - 14, bounds.width - 44), y: 202), withAttributes: att)
        }
        // entra: colori e nomi del genere quando cambia
        var lastScene = ""
        for (i, s) in samples.enumerated() {
            let x0 = x(s.t), x1 = i + 1 < samples.count ? x(samples[i + 1].t) : L + W
            let col: NSColor = s.content == 0 ? NSColor.gray.withAlphaComponent(0.3) : s.content == 1 ? NSColor.systemBlue.withAlphaComponent(0.55)
                : s.content == 2 ? NSColor.systemGreen.withAlphaComponent(0.6) : NSColor.systemTeal.withAlphaComponent(0.6)
            col.setFill(); NSRect(x: x0, y: 8, width: max(1, x1 - x0), height: 22).fill()
            if s.scene != lastScene && s.content != 0 {
                ((s.scene + (s.sure ? "" : "?")) as NSString).draw(at: NSPoint(x: x0 + 2, y: 11), withAttributes: [.font: NSFont.systemFont(ofSize: 9), .foregroundColor: NSColor.white])
                lastScene = s.scene
            }
        }
        // equilibrio: grigio tratteggiato = come entra, blu = come esce (dB rispetto ai medi, ±12)
        func lane(_ y0: CGFloat, _ h: CGFloat, _ get: (DiarySample) -> Double, _ col: NSColor, dash: Bool) {
            let p = NSBezierPath(); var first = true
            for s in samples where s.content != 0 {
                let v = max(-12, min(12, get(s)))
                let pt = NSPoint(x: x(s.t), y: y0 + h / 2 - CGFloat(v) / 12 * (h / 2 - 2))
                if first { p.move(to: pt); first = false } else { p.line(to: pt) }
            }
            p.lineWidth = dash ? 1.2 : 1.8
            if dash { p.setLineDash([3, 3], count: 2, phase: 0) }
            col.setStroke(); p.stroke()
        }
        for (y0, h) in [(CGFloat(38), CGFloat(60)), (106, 60)] {
            NSColor.white.withAlphaComponent(0.12).setFill(); NSRect(x: L, y: y0 + h / 2, width: W, height: 1).fill()
        }
        // 0.18.4 l'area fra le due linee e' quello che aggiunge o toglie EQPec
        func gap(_ y0: CGFloat, _ h: CGFloat, _ a: (DiarySample) -> Double, _ b: (DiarySample) -> Double) {
            let v = samples.filter { $0.content != 0 }
            guard v.count > 1 else { return }
            func yy(_ q: Double) -> CGFloat { y0 + h / 2 - CGFloat(max(-12, min(12, q))) / 12 * (h / 2 - 2) }
            let p = NSBezierPath(); p.move(to: NSPoint(x: x(v[0].t), y: yy(a(v[0]))))
            for s in v.dropFirst() { p.line(to: NSPoint(x: x(s.t), y: yy(a(s)))) }
            for s in v.reversed() { p.line(to: NSPoint(x: x(s.t), y: yy(b(s)))) }
            p.close(); NSColor.systemBlue.withAlphaComponent(0.16).setFill(); p.fill()
        }
        gap(38, 60, { $0.inBass }, { $0.outBass }); gap(106, 60, { $0.inTreb }, { $0.outTreb })
        lane(38, 60, { $0.inBass }, NSColor.systemGray, dash: true); lane(38, 60, { $0.outBass }, NSColor.systemBlue, dash: false)
        lane(106, 60, { $0.inTreb }, NSColor.systemGray, dash: true); lane(106, 60, { $0.outTreb }, NSColor.systemBlue, dash: false)
        // cambi fatti da EQPec da solo: un segno per ciascuno
        for e in events where now.timeIntervalSince(e.t) <= span {
            let xx = x(e.t)
            let col: NSColor = e.who == "Supervisore" ? .systemPurple : e.who == "Volume da solo" ? .systemOrange : .systemYellow
            col.setFill(); NSBezierPath(ovalIn: NSRect(x: xx - 4, y: 182, width: 8, height: 8)).fill()
            col.withAlphaComponent(0.35).setFill(); NSRect(x: xx, y: 8, width: 1, height: 174).fill()
        }
    }
}

final class DiaryWindow: NSObject, NSWindowDelegate {
    static let shared = DiaryWindow()
    private var window: NSPanel?
    let view = DiaryView()
    private let list = NSTextView(frame: .zero)
    let back = NSButton(title: "Com'era 10 secondi fa", target: nil, action: nil)
    var onBack: (() -> Void)?
    private(set) var samples: [DiarySample] = []
    private(set) var events: [DiaryEvent] = []

    func add(_ s: DiarySample) {
        samples.append(s)
        let cut = Date().addingTimeInterval(-310)
        samples.removeAll { $0.t < cut }
        if window?.isVisible == true { view.samples = samples; view.events = events }
    }
    func event(_ text: String, who: String) {
        events.append(DiaryEvent(t: Date(), text: text, who: who))
        if events.count > 120 { events.removeFirst(events.count - 120) }
        if window?.isVisible == true { refreshList(); view.events = events; refreshSummary() }
    }
    func show(beside main: NSWindow) {
        if let w = window, w.isVisible, w.isKeyWindow { w.orderOut(nil); return }
        if window == nil { build(beside: main) }
        view.samples = samples; view.events = events; refreshList(); refreshSummary()
        window?.makeKeyAndOrderFront(nil)
    }
    func backState(_ on: Bool) { back.title = on ? "Torna ad adesso" : "Com'era 10 secondi fa" }

    private func build(beside main: NSWindow) {
        let w: CGFloat = 760, h: CGFloat = 530
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: w, height: h), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        p.title = "Diario del suono"
        p.isReleasedWhenClosed = false; p.hidesOnDeactivate = false; p.delegate = self
        p.minSize = NSSize(width: 700, height: 450)
        guard let c = p.contentView else { return }
        // 0.18.4 prima la risposta, in parole; poi come si legge
        summary.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        summary.maximumNumberOfLines = 3
        summary.frame = NSRect(x: 12, y: h - 64, width: w - 24, height: 54); summary.autoresizingMask = [.width, .minYMargin]
        c.addSubview(summary)
        let how = NSTextField(wrappingLabelWithString: "Come si legge: il tempo va da sinistra (5 minuti fa) a destra (adesso). "
            + "Suona: blu musica, verde voce, azzurro voce con musica, grigio silenzio. "
            + "Bassi e Alti: la linea tratteggiata è il disco, la blu è dopo EQPec; l'area fra le due è quello che cambia EQPec. "
            + "Cambi: ogni pallino è una cosa che EQPec ha cambiato da solo, spiegata nell'elenco sotto.")
        how.font = NSFont.systemFont(ofSize: 11); how.textColor = .secondaryLabelColor
        how.frame = NSRect(x: 12, y: h - 112, width: w - 24, height: 46); how.autoresizingMask = [.width, .minYMargin]
        c.addSubview(how)
        view.frame = NSRect(x: 12, y: h - 340, width: w - 24, height: 220); view.autoresizingMask = [.width, .minYMargin]
        c.addSubview(view)
        back.bezelStyle = .rounded; back.target = self; back.action = #selector(backClicked)
        back.toolTip = "Per 15 secondi rimette le regolazioni che c'erano 10 secondi fa (gli automatismi si fermano), così senti se il cambio era di EQPec o del brano. Un altro clic torna ad adesso."
        back.frame = NSRect(x: 12, y: h - 374, width: 200, height: 28); back.autoresizingMask = [.minYMargin]
        c.addSubview(back)
        let lt = NSTextField(labelWithString: "Cosa ha cambiato EQPec da solo (il più recente in alto)")
        lt.font = NSFont.boldSystemFont(ofSize: 11)
        lt.frame = NSRect(x: 224, y: h - 368, width: 400, height: 18); lt.autoresizingMask = [.minYMargin]
        c.addSubview(lt)
        let sv = NSScrollView(frame: NSRect(x: 12, y: 10, width: w - 24, height: h - 390))
        sv.hasVerticalScroller = true; sv.drawsBackground = false; sv.borderType = .lineBorder; sv.autoresizingMask = [.width, .height]
        list.isEditable = false; list.drawsBackground = false; list.font = NSFont.systemFont(ofSize: 11)
        list.isVerticallyResizable = true; list.autoresizingMask = [.width]; list.textContainer?.widthTracksTextView = true
        list.frame = NSRect(x: 0, y: 0, width: w - 28, height: h - 390)
        sv.documentView = list
        c.addSubview(sv)
        let f = main.frame
        p.setFrameTopLeftPoint(NSPoint(x: f.minX + 40, y: f.minY + 40 + h))
        window = p
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            guard let self = self, self.window?.isVisible == true else { return }
            self.view.samples = self.samples
            self.refreshSummary()
        }
        refreshSummary()
    }
    private let summary = NSTextField(wrappingLabelWithString: "")
    /// la risposta in parole: cosa suona, cosa fa EQPec al suono, e se il suono e' cambiato per colpa sua o del brano
    private func refreshSummary() {
        guard let last = samples.last(where: { $0.content != 0 }) else { summary.stringValue = "Fai partire la musica: qui scrivo cosa entra, cosa esce e cosa cambia EQPec."; return }
        let rec = samples.filter { $0.content != 0 }.suffix(10)
        let n = Double(max(1, rec.count))
        let db = rec.map { $0.outBass - $0.inBass }.reduce(0, +) / n, dt = rec.map { $0.outTreb - $0.inTreb }.reduce(0, +) / n
        func say(_ v: Double, _ what: String, _ up: String, _ down: String) -> String {
            if abs(v) < 1 { return what + " quasi come nel disco" }
            return what + " " + (v > 0 ? up : down) + String(format: " (%+.0f dB)", v).replacingOccurrences(of: "-", with: "−")
        }
        let what = last.content == 2 ? "una voce" : last.content == 3 ? "una voce con musica sotto" : last.sure ? "musica (" + last.scene + ")" : "musica, genere incerto"
        var t = "Adesso suona " + what + ". Dopo EQPec: " + say(db, "bassi", "più forti", "più leggeri") + ", " + say(dt, "alti", "più presenti", "più morbidi") + ".\n"
        let mine = events.filter { $0.who != "Tu" && Date().timeIntervalSince($0.t) < 60 }
        if let e = mine.last { t += "Nell'ultimo minuto EQPec ha cambiato qualcosa da solo (" + e.who + "): se senti una differenza, può essere lui." }
        else { t += "Nell'ultimo minuto EQPec non ha cambiato niente: se senti una differenza, viene dal brano." }
        if summary.stringValue != t { summary.stringValue = t }
    }
    @objc private func backClicked() { onBack?() }
    private func refreshList() {
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
        let out = NSMutableAttributedString()
        for e in events.reversed() {
            let col: NSColor = e.who == "Supervisore" ? .systemPurple : e.who == "Volume da solo" ? .systemOrange : .systemYellow
            out.append(NSAttributedString(string: f.string(from: e.t) + "  " + e.who + ": ", attributes: [.font: NSFont.boldSystemFont(ofSize: 11), .foregroundColor: col]))
            out.append(NSAttributedString(string: e.text + "\n", attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.labelColor]))
        }
        if events.isEmpty { out.append(NSAttributedString(string: "Niente: EQPec non ha cambiato niente da solo.", attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor])) }
        list.textStorage?.setAttributedString(out)
    }
}

// ---------- dentro EQPec ----------
extension AppController {
    func diaryEvent(_ text: String, who: String) { DiaryWindow.shared.event(text, who: who) }
    @objc func showDiary() { DiaryWindow.shared.show(beside: window) }

    func diarySetup() {
        sup.onLog = { [weak self] s in self?.diaryEvent(s, who: "Supervisore") }
        sup.onDiary = { [weak self] in self?.showDiary() }
        DiaryWindow.shared.onBack = { [weak self] in self?.diaryBackToggle() }
    }

    /// ogni 2 secondi: un campione di cosa entra e cosa esce, e la fotografia delle regolazioni (per «Com'era 10 secondi fa»)
    func diaryTick() {
        diaryTicks += 1
        guard diaryTicks % 4 == 0 else { return }
        // fotografia delle regolazioni (le ultime ~12 s)
        if diaryBackUntil == nil {
            var dk: [String: Any] = [:]
            for k in Self.supKeys { if let o = d.object(forKey: k) { dk[k] = o } }
            diarySnaps.append((Date(), cur, dk))
            if diarySnaps.count > 7 { diarySnaps.removeFirst() }
        } else if let u = diaryBackUntil, Date() > u { diaryBackToggle() }
        guard audio.running, powered else { return }
        let n = 8192
        let st = audio.recentStereo(n)
        var si = [Float](repeating: -160, count: 48), so = [Float](repeating: -160, count: 48)
        let mi = zip(st.inL, st.inR).map { ($0 + $1) * 0.5 }, mo = zip(st.outL, st.outR).map { ($0 + $1) * 0.5 }
        mi.withUnsafeBufferPointer { eqc_spectrum($0.baseAddress, Int32($0.count), audio.sampleRate, &si, 48, 20, 20000) }
        mo.withUnsafeBufferPointer { eqc_spectrum($0.baseAddress, Int32($0.count), audio.sampleRate, &so, 48, 20, 20000) }
        func band(_ v: [Float], _ lo: Double, _ hi: Double) -> Double {
            var s = 0.0, c = 0.0
            for i in 0..<48 { let f = 20 * pow(1000.0, (Double(i) + 0.5) / 48); if f >= lo && f < hi { s += Double(v[i]); c += 1 } }
            return c > 0 ? s / c : -160
        }
        let inMid = band(si, 250, 4000), outMid = band(so, 250, 4000)
        let silent = inMid < -75
        let r = advResult
        let content = silent ? 0 : r.speech > 0.5 ? (advisor.voice ? 2 : 3) : 1
        let s = DiarySample(t: Date(), content: content, scene: sup.on && supScene >= 0 ? Advisor.sceneNames[supScene] : r.scene,
                            sure: r.fromTag || (sup.on && !supUncertain),
                            inBass: band(si, 40, 250) - inMid, inTreb: band(si, 4000, 16000) - inMid,
                            outBass: band(so, 40, 250) - outMid, outTreb: band(so, 4000, 16000) - outMid, added: -1)
        DiaryWindow.shared.add(s)
    }

    /// «Com'era 10 secondi fa»: per 15 s le regolazioni di prima (automatismi fermi), poi torna ad adesso
    func diaryBackToggle() {
        if diaryBackUntil == nil {
            guard diarySnaps.count >= 5, let old = diarySnaps.first else { flash("Aspetta qualche secondo: sto ancora prendendo nota delle regolazioni"); return }
            var nowDk: [String: Any] = [:]
            for k in Self.supKeys { if let o = d.object(forKey: k) { nowDk[k] = o } }
            diaryNow = (cur, nowDk)
            diaryBackUntil = Date().addingTimeInterval(15)
            cur = old.1
            for (k, v) in old.2 { d.set(v, forKey: k) }
            DACPanel.shared.supRefresh(); applySetup()
            DiaryWindow.shared.backState(true)
            let ago = Int(Date().timeIntervalSince(old.0).rounded())
            flash("Senti com'era \(ago) secondi fa (per 15 s, automatismi fermi)")
        } else {
            diaryBackUntil = nil
            if let n = diaryNow {
                cur = n.0
                for k in Self.supKeys { if let v = n.1[k] { d.set(v, forKey: k) } else { d.removeObject(forKey: k) } }
                DACPanel.shared.supRefresh(); applySetup()
            }
            diaryNow = nil; diarySnaps = []
            DiaryWindow.shared.backState(false)
            flash("Di nuovo adesso")
        }
    }
    /// mentre si ascolta «com'era», gli automatismi non devono cambiare niente
    var diaryFrozen: Bool { diaryBackUntil != nil }
}
