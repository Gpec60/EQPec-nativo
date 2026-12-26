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
struct DiaryEvent { var t: Date; var text: String; var who: String; var sound = false }   // sound: un cambio vero del suono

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
        // 0.20.1 una linea sola: quanto EQPec alza (sopra lo zero) o abbassa (sotto) bassi e alti rispetto al disco, ±9 dB, media di 5 misure.
        // Prima si disegnava l'equilibrio del brano: usciva quasi sempre dalla scala e restava attaccato al bordo.
        for (y0, h) in [(CGFloat(38), CGFloat(60)), (106, 60)] {
            NSColor.white.withAlphaComponent(0.18).setFill(); NSRect(x: L, y: y0 + h / 2, width: W, height: 1).fill()
            ("+9" as NSString).draw(at: NSPoint(x: L - 20, y: y0 - 2), withAttributes: att)
            ("−9" as NSString).draw(at: NSPoint(x: L - 20, y: y0 + h - 12), withAttributes: att)
        }
        func lane(_ y0: CGFloat, _ h: CGFloat, _ get: (DiarySample) -> Double) {
            let zero = y0 + h / 2
            var run: [NSPoint] = [], last: [Double] = []
            func flush() {
                if run.count > 1 {
                    let area = NSBezierPath(); area.move(to: NSPoint(x: run[0].x, y: zero))
                    for p in run { area.line(to: p) }
                    area.line(to: NSPoint(x: run[run.count - 1].x, y: zero)); area.close()
                    NSColor.systemBlue.withAlphaComponent(0.25).setFill(); area.fill()
                    let l = NSBezierPath(); l.move(to: run[0]); for p in run.dropFirst() { l.line(to: p) }
                    l.lineWidth = 1.8; NSColor.systemBlue.setStroke(); l.stroke()
                }
                run = []; last = []
            }
            for s in samples {
                if s.content == 0 { flush(); continue }   // nel silenzio niente linea
                last.append(get(s)); if last.count > 5 { last.removeFirst() }
                let m = last.reduce(0, +) / Double(last.count)
                run.append(NSPoint(x: x(s.t), y: zero - CGFloat(max(-9, min(9, m))) / 9 * (h / 2 - 2)))
            }
            flush()
        }
        lane(38, 60) { $0.outBass - $0.inBass }
        lane(106, 60) { $0.outTreb - $0.inTreb }
        // cambi fatti da EQPec da solo: un segno per ciascuno
        for e in events where e.sound && now.timeIntervalSince(e.t) <= span {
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
    var answer: (([DiarySample], [DiaryEvent]) -> String)?
    /// ultima volta che hai fatto qualcosa tu
    var touched: Date { events.last { $0.who == "Tu" }?.t ?? .distantPast }
    /// una cosa fatta da te negli ultimi 15 secondi: alla sua riga si aggiunge l'effetto
    func completeMine(_ what: String) -> Bool {
        guard let i = events.lastIndex(where: { $0.who == "Tu" && !$0.sound && Date().timeIntervalSince($0.t) < 15 }) else { return false }
        events[i].text += ". Effetto: " + what; events[i].sound = true
        if window?.isVisible == true { refreshList(); view.events = events; refreshSummary() }
        return true
    }
    func event(_ text: String, who: String, sound: Bool = false) {
        if let l = events.last, l.text == text, l.who == who, Date().timeIntervalSince(l.t) < 120 { return }   // la stessa riga due volte non serve
        events.append(DiaryEvent(t: Date(), text: text, who: who, sound: sound))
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
        let w: CGFloat = 760, h: CGFloat = 610
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: w, height: h), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        p.title = "Diario del suono"
        p.isReleasedWhenClosed = false; p.hidesOnDeactivate = false; p.delegate = self
        p.minSize = NSSize(width: 700, height: 530)
        guard let c = p.contentView else { return }
        // 0.20.0 prima la risposta, in parole; poi come si legge
        summary.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        summary.maximumNumberOfLines = 8
        summary.frame = NSRect(x: 12, y: h - 144, width: w - 24, height: 134); summary.autoresizingMask = [.width, .minYMargin]
        c.addSubview(summary)
        let how = NSTextField(wrappingLabelWithString: "Come si legge: il tempo va da sinistra (5 minuti fa) a destra (adesso). "
            + "Suona: blu musica, verde voce, azzurro voce con musica, grigio silenzio. "
            + "Bassi e Alti: la riga in mezzo è il disco com'è; blu sopra = EQPec li alza rispetto ai medi, blu sotto = li abbassa. "
            + "Cambi: ogni pallino è un cambio che si può sentire, spiegato nell'elenco sotto.")
        how.font = NSFont.systemFont(ofSize: 11); how.textColor = .secondaryLabelColor
        how.frame = NSRect(x: 12, y: h - 192, width: w - 24, height: 46); how.autoresizingMask = [.width, .minYMargin]
        c.addSubview(how)
        view.frame = NSRect(x: 12, y: h - 420, width: w - 24, height: 220); view.autoresizingMask = [.width, .minYMargin]
        c.addSubview(view)
        back.bezelStyle = .rounded; back.target = self; back.action = #selector(backClicked)
        back.toolTip = "Per 15 secondi rimette le regolazioni che c'erano 10 secondi fa (gli automatismi si fermano), così senti se il cambio era di EQPec o del brano. Un altro clic torna ad adesso."
        back.frame = NSRect(x: 12, y: h - 454, width: 200, height: 28); back.autoresizingMask = [.minYMargin]
        c.addSubview(back)
        let lt = NSTextField(labelWithString: "Che cosa è cambiato nel suono (il più recente in alto)")
        lt.font = NSFont.boldSystemFont(ofSize: 11)
        lt.frame = NSRect(x: 224, y: h - 448, width: 400, height: 18); lt.autoresizingMask = [.minYMargin]
        c.addSubview(lt)
        let sv = NSScrollView(frame: NSRect(x: 12, y: 10, width: w - 24, height: h - 470))
        sv.hasVerticalScroller = true; sv.drawsBackground = false; sv.borderType = .lineBorder; sv.autoresizingMask = [.width, .height]
        list.isEditable = false; list.drawsBackground = false; list.font = NSFont.systemFont(ofSize: 11)
        list.isVerticallyResizable = true; list.autoresizingMask = [.width]; list.textContainer?.widthTracksTextView = true
        list.frame = NSRect(x: 0, y: 0, width: w - 28, height: h - 470)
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
    private func refreshSummary() {
        let t = answer?(samples, events) ?? ""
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
        if events.isEmpty { out.append(NSAttributedString(string: "Ancora niente: da quando è aperto, Tales non ha cambiato nulla che si senta.", attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor])) }
        list.textStorage?.setAttributedString(out)
    }
}

// ---------- dentro EQPec ----------
extension AppController {
    /// 0.44.1 le intenzioni degli automatismi restano da parte: si scrive solo se il suono cambia davvero (vedi DiarioVero)
    func diaryEvent(_ text: String, who: String) {
        let plan = ["Volume da solo", "Consigliere", "Supervisore", "DAC"].contains(who) || text.hasPrefix("Chi fa cosa") || text.hasPrefix("Il tuo gusto")
        guard plan else { DiaryWindow.shared.event(text, who: who); return }
        diaryHint(text.replacingOccurrences(of: "Chi fa cosa in questo brano. ", with: "").replacingOccurrences(of: "Volume da solo: ", with: ""), who: who)
    }
    @objc func showDiary() { DiaryWindow.shared.show(beside: window) }

    func diarySetup() {
        sup.onLog = { [weak self] s in
            guard !s.hasPrefix("sento "), !s.hasPrefix("Demiurgo,"), !s.hasPrefix("acceso:"), !s.hasPrefix("spento:") else { return }   // non sono cambi del suono
            if s.hasPrefix("comprime il limitatore") { DiaryWindow.shared.event("Consiglio: " + s, who: "Supervisore") } else { self?.diaryHint(s, who: "Supervisore") }
        }
        DiaryWindow.shared.answer = { [weak self] s, e in self?.diaryAnswer(s, e) ?? "" }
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
        diaryFacts()   // 0.44.1
        guard audio.running, powered else { return }
        let n = 8192
        let st = audio.recentStereo(n)
        var si = [Float](repeating: -160, count: 48)
        let mi = zip(st.inL, st.inR).map { ($0 + $1) * 0.5 }
        mi.withUnsafeBufferPointer { eqc_spectrum($0.baseAddress, Int32($0.count), audio.sampleRate, &si, 48, 20, 20000) }
        let fact = diaryState.last ?? soundFact()   // 0.44.1 la linea e' quello che Tales fa davvero: due misure in istanti diversi ballavano
        func band(_ v: [Float], _ lo: Double, _ hi: Double) -> Double {
            var s = 0.0, c = 0.0
            for i in 0..<48 { let f = 20 * pow(1000.0, (Double(i) + 0.5) / 48); if f >= lo && f < hi { s += Double(v[i]); c += 1 } }
            return c > 0 ? s / c : -160
        }
        let inMid = band(si, 250, 4000), inB = band(si, 40, 250) - inMid, inT = band(si, 4000, 16000) - inMid
        let silent = inMid < -75
        let r = advResult
        let content = silent ? 0 : r.speech > 0.5 ? (advisor.voice ? 2 : 3) : 1
        let s = DiarySample(t: Date(), content: content, scene: sup.on && supScene >= 0 ? Advisor.sceneNames[supScene] : r.scene,
                            sure: r.fromTag || (sup.on && !supUncertain),
                            inBass: inB, inTreb: inT, outBass: inB + SoundFact.bass(fact.total), outTreb: inT + SoundFact.treb(fact.total), added: -1)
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
