// 0.38.0 Epidauro: la cuffia diventa due casse in un luogo vero. Pianta della sala con casse e ascoltatore da spostare.
import AppKit
import EQCore

struct RoomPlace {
    let name: String, what: String
    static let all: [RoomPlace] = [
        RoomPlace(name: "Salotto", what: "Tappeto, divano e tende. Le casse a due metri e mezzo, come in casa."),
        RoomPlace(name: "Studio", what: "Stanza trattata, quasi senza riflessioni. Il più preciso."),
        RoomPlace(name: "Jazz club", what: "Soffitto basso, gente ai tavoli, mattoni. Vicino al palco."),
        RoomPlace(name: "Sala da camera", what: "Stucchi e legno, soffitto alto. Per archi, cembalo, barocco."),
        RoomPlace(name: "Teatro", what: "Palchi e velluto: grande ma asciutto. Per opera e voci."),
        RoomPlace(name: "Chiesa", what: "Pietra e volte: la coda dura più di quattro secondi. Per organo e cori."),
        RoomPlace(name: "Epidauro", what: "Teatro greco all'aperto: solo la pietra dell'orchestra e il cielo.")]
}

/// la pianta vista dall'alto: casse blu, tu in avorio
final class RoomPlan: FlippedView {
    var room = eqc_room() { didSet { needsDisplay = true } }
    var live = false { didSet { needsDisplay = true } }
    var onMove: ((eqc_room, Bool) -> Void)?   // Bool: hai lasciato il mouse
    private var grab = 0                       // 1 cassa sinistra, 2 destra, 3 tu
    private var scale: CGFloat {
        let l = CGFloat(max(1, room.len)), w = CGFloat(max(1, room.wid))
        return min((bounds.width - 60) / w, (bounds.height - 60) / l)
    }
    private var origin: NSPoint {
        let w = CGFloat(room.wid) * scale, l = CGFloat(room.len) * scale
        return NSPoint(x: (bounds.width - w) / 2, y: (bounds.height - l) / 2)
    }
    /// x = lungo la sala (in basso sullo schermo), y = larghezza
    private func pt(_ x: Double, _ y: Double) -> NSPoint { NSPoint(x: origin.x + CGFloat(y) * scale, y: origin.y + CGFloat(x) * scale) }
    override func draw(_ dirtyRect: NSRect) {
        Front.rgb(0.022, 0.024, 0.030).setFill(); NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()
        guard room.len > 1 else { return }
        let a = pt(0, 0), b = pt(room.len, room.wid)
        let wall = NSBezierPath(rect: NSRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y))
        Front.rgb(0.05, 0.055, 0.07).setFill(); wall.fill()
        if room.open_air != 0 { wall.setLineDash([3, 6], count: 2, phase: 0) }
        Front.ivory.withAlphaComponent(room.open_air != 0 ? 0.25 : 0.6).setStroke(); wall.lineWidth = 2; wall.stroke()
        let l = pt(room.sx.0, room.sy.0), r = pt(room.sx.1, room.sy.1), me = pt(room.lx, room.ly)
        if room.open_air == 0 {   // prime riflessioni sulle pareti
            rays(room.sx.0, room.sy.0); rays(room.sx.1, room.sy.1)
        }
        let col = live ? Front.blue : Front.dim
        for p in [l, r] {
            let line = NSBezierPath(); line.move(to: p); line.line(to: me); line.lineWidth = 1.6
            col.withAlphaComponent(0.75).setStroke(); line.stroke()
        }
        box(l, me, col, "S"); box(r, me, col, "D")
        // la testa con la cuffia
        Front.ivory.setFill(); NSBezierPath(ovalIn: NSRect(x: me.x - 9, y: me.y - 9, width: 18, height: 18)).fill()
        for s in [CGFloat(-1), 1] { col.setFill(); NSBezierPath(roundedRect: NSRect(x: me.x + s * 11 - 3, y: me.y - 6, width: 6, height: 12), xRadius: 2, yRadius: 2).fill() }
        let size = String(format: "%.0f × %.0f metri", room.len, room.wid)
        Front.text(size, bounds.midX, bounds.height - 14, Theme.font(11, .regular), Front.dim)
    }
    private func rays(_ x: Double, _ y: Double) {
        for side in [0.0, room.wid] {
            let my: Double = 2 * side - y                                    // la cassa vista nello specchio della parete
            let den: Double = room.ly - my
            guard abs(den) > 0.01 else { continue }
            let hit: Double = x + (room.lx - x) * (side - my) / den
            let p = NSBezierPath(); p.move(to: pt(x, y)); p.line(to: pt(hit, side)); p.line(to: pt(room.lx, room.ly))
            p.lineWidth = 0.8; Front.amber.withAlphaComponent(live ? 0.45 : 0.2).setStroke(); p.stroke()
        }
    }
    private func box(_ p: NSPoint, _ me: NSPoint, _ c: NSColor, _ t: String) {
        NSGraphicsContext.saveGraphicsState()
        let tr = NSAffineTransform(); tr.translateX(by: p.x, yBy: p.y)
        tr.rotate(byRadians: atan2(me.y - p.y, me.x - p.x) - .pi / 2); tr.concat()
        let b = NSBezierPath(roundedRect: NSRect(x: -11, y: -9, width: 22, height: 18), xRadius: 3, yRadius: 3)
        Front.rgb(0.10, 0.12, 0.16).setFill(); b.fill(); c.setStroke(); b.lineWidth = 1.6; b.stroke()
        NSGraphicsContext.restoreGraphicsState()
        Front.text(t, p.x, p.y, Theme.font(10, .medium), Front.ivory)
    }
    override func mouseDown(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        let q = [pt(room.sx.0, room.sy.0), pt(room.sx.1, room.sy.1), pt(room.lx, room.ly)]
        var best: CGFloat = 26; grab = 0
        for i in 0..<3 { let h = hypot(p.x - q[i].x, p.y - q[i].y); if h < best { best = h; grab = i + 1 } }
    }
    override func mouseDragged(with e: NSEvent) {
        guard grab > 0 else { return }
        let p = convert(e.locationInWindow, from: nil)
        let x = Double((p.y - origin.y) / scale), y = Double((p.x - origin.x) / scale), m = 0.4
        var r = room
        if grab == 3 {
            r.lx = max(max(r.sx.0, r.sx.1) + 0.6, min(r.len - m, x)); r.ly = max(m, min(r.wid - m, y))
        } else {   // le casse si muovono insieme, una specchio dell'altra
            let half = max(0.3, min(r.wid / 2 - m, abs(y - r.wid / 2)))
            let nx = max(m, min(r.lx - 0.6, x))
            r.sx.0 = nx; r.sx.1 = nx; r.sy.0 = r.wid / 2 - half; r.sy.1 = r.wid / 2 + half
        }
        room = r; onMove?(r, false)
    }
    override func mouseUp(with e: NSEvent) { if grab > 0 { grab = 0; onMove?(room, true) } }
}

final class RoomWindow: NSObject, NSWindowDelegate {
    static let shared = RoomWindow()
    private var win: NSPanel?
    private var boxes: [ActionBox] = []
    let plan = RoomPlan(frame: NSRect(x: 16, y: 16, width: 430, height: 488))
    let places = NSPopUpButton(frame: .zero, pullsDown: false)
    let what = NSTextField(wrappingLabelWithString: ""), info = NSTextField(wrappingLabelWithString: "")
    let amount = NSSlider(value: 0.7, minValue: 0, maxValue: 1.5, target: nil, action: nil), amountText = label("", 12, Theme.ink, align: .right)
    let onButton = NSButton(title: "Accendi", target: nil, action: nil)
    var onPlace: ((Int) -> Void)?, onAmount: ((Double) -> Void)?, onToggle: (() -> Void)?, onReset: (() -> Void)?
    private func wire(_ c: NSControl, _ f: @escaping (Any) -> Void) { let b = ActionBox(f); boxes.append(b); c.target = b; c.action = #selector(ActionBox.fire(_:)) }
    var isOpen: Bool { win?.isVisible ?? false }
    func show() {
        if win == nil { build() }
        win?.makeKeyAndOrderFront(nil)
    }
    private func build() {
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 760, height: 520), styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        p.title = "Epidauro · Ascolta in un luogo"
        p.isReleasedWhenClosed = false; p.hidesOnDeactivate = false; p.delegate = self
        p.appearance = NSAppearance(named: .darkAqua); p.backgroundColor = Theme.bg
        let v = FlippedView(frame: NSRect(x: 0, y: 0, width: 760, height: 520)); p.contentView = v
        v.addSubview(plan)
        let x: CGFloat = 470, w: CGFloat = 270
        func put(_ s: NSView, _ y: CGFloat, _ h: CGFloat) { s.frame = NSRect(x: x, y: y, width: w, height: h); v.addSubview(s) }
        put(label("Luogo", 12), 20, 18)
        places.addItems(withTitles: RoomPlace.all.map { $0.name }); put(places, 40, 26)
        wire(places) { [weak self] _ in guard let s = self else { return }; s.onPlace?(s.places.indexOfSelectedItem) }
        for t in [what, info] { t.font = Theme.font(12, .regular); t.textColor = Theme.text }
        put(what, 74, 54)
        put(label("Quanta stanza", 12), 144, 18)
        amountText.frame = NSRect(x: x + w - 70, y: 144, width: 70, height: 18); v.addSubview(amountText)
        amount.isContinuous = false; put(amount, 164, 22)
        amount.toolTip = "0 = solo le due casse, senza stanza. 100% = il luogo vero"
        wire(amount) { [weak self] _ in guard let s = self else { return }; s.onAmount?(s.amount.doubleValue) }
        info.textColor = Theme.dim; put(info, 200, 92)
        onButton.bezelStyle = .rounded; onButton.font = Theme.font(14, .medium); put(onButton, 306, 34)
        wire(onButton) { [weak self] _ in self?.onToggle?() }
        let back = NSButton(title: "Rimetti casse e posto", target: nil, action: nil); back.bezelStyle = .rounded; put(back, 344, 28)
        wire(back) { [weak self] _ in self?.onReset?() }
        let h = NSTextField(wrappingLabelWithString: "Trascina le casse e te stesso sulla pianta. Il timbro e il volume restano quelli del disco: cambia solo lo spazio. Serve la cuffia: con le casse vere tienilo spento.")
        h.font = Theme.font(11, .regular); h.textColor = Theme.dim; put(h, 392, 96)
        plan.toolTip = "Trascina: S e D sono le casse, il cerchio sei tu"
        p.center(); win = p
    }
}

extension AppController {
    var roomOn: Bool { d.bool(forKey: "roomOn") }
    var roomPlace: Int { max(0, min(RoomPlace.all.count - 1, d.integer(forKey: "roomPlace"))) }
    /// il luogo scelto, con le casse e il posto dove li hai messi
    func roomNow() -> eqc_room {
        var r = eqc_room(); _ = eqc_room_preset(Int32(roomPlace), &r)
        if let a = d.array(forKey: "roomAmount") as? [Double], a.count == 1 { r.amount = a[0] }
        if let q = d.array(forKey: "roomPos\(roomPlace)") as? [Double], q.count == 4 {   // cassa: distanza dalla parete e dal centro; tu: x, y
            r.sx.0 = q[0]; r.sx.1 = q[0]; r.sy.0 = r.wid / 2 - q[1]; r.sy.1 = r.wid / 2 + q[1]; r.lx = q[2]; r.ly = q[3]
        }
        return r
    }
    @objc func roomOpen() {
        let w = RoomWindow.shared
        w.onPlace = { [weak self] k in self?.d.set(k, forKey: "roomPlace"); self?.roomChanged() }
        w.onAmount = { [weak self] v in self?.d.set([v], forKey: "roomAmount"); self?.roomChanged() }
        w.onToggle = { [weak self] in self?.roomToggle() }
        w.onReset = { [weak self] in guard let s = self else { return }; s.d.removeObject(forKey: "roomPos\(s.roomPlace)"); s.roomChanged() }
        w.plan.onMove = { [weak self] r, done in
            guard let s = self, done else { return }
            let pos: [Double] = [r.sx.0, r.wid / 2 - r.sy.0, r.lx, r.ly]
            s.d.set(pos, forKey: "roomPos\(s.roomPlace)"); s.roomChanged()
        }
        w.show(); roomFace()
    }
    @objc func roomToggle() {
        d.set(!roomOn, forKey: "roomOn")
        let n = RoomPlace.all[roomPlace].name
        diaryEvent(roomOn ? "Epidauro acceso: " + n : "Epidauro spento", who: "Tu")
        flash(roomOn ? "Epidauro: " + n : "Epidauro spento: solo cuffia")
        roomChanged()
    }
    func roomChanged() { applyDSP(); declareLatency(); roomFace() }
    func roomFace() {
        let w = RoomWindow.shared, k = roomPlace, r = roomNow()
        w.places.selectItem(at: k); w.what.stringValue = RoomPlace.all[k].what
        w.plan.room = r; w.plan.live = roomOn
        w.amount.doubleValue = r.amount; w.amountText.stringValue = String(format: "%.0f%%", r.amount * 100)
        w.onButton.title = roomOn ? "Spegni" : "Accendi"
        let dx: Double = r.lx - r.sx.0, dy: Double = r.ly - r.sy.0
        var t = String(format: "Casse a %.1f metri. ", (dx * dx + dy * dy).squareRoot())
        if !roomOn { t += "Spento: senti la cuffia com'è." }
        else if roomBusy { t += "Calcolo il luogo…" }
        else if roomFail { t += "Non sono riuscito a calcolare questo luogo." }
        else {
            t += roomInfo.rt60 > 0 ? String(format: "La coda dura %.1f secondi. ", roomInfo.rt60) : "Nessuna coda: sei all'aperto. "
            t += roomInfo.direct_db > 1 ? "Senti più le casse che la stanza." : roomInfo.direct_db < -1 ? "Senti più la stanza che le casse." : "Casse e stanza alla pari."
        }
        w.info.stringValue = t
    }
    /// calcola e accende il luogo quando cambia qualcosa (anche la frequenza dell'uscita)
    func roomUpdate() {
        let rate = audio.sampleRate > 0 ? audio.sampleRate : 48000
        var r = roomNow()
        let key: String = roomOn ? "\(roomPlace) \(rate) \(r.amount) \(r.sx.0) \(r.sy.0) \(r.lx) \(r.ly)" : ""
        guard key != roomKey else { return }
        let otherRate = rate != roomRate
        roomKey = key; roomRate = rate; roomFail = false
        let dsp = audio.dsp
        if key.isEmpty || otherRate { _ = eqc_set_room(dsp, nil, rate, nil) }   // a un'altra frequenza quello di prima suonerebbe storto
        roomBusy = !key.isEmpty
        guard !key.isEmpty else { return }
        roomQueue.async { [weak self] in
            guard let s = self else { return }
            var stale = false
            DispatchQueue.main.sync { stale = s.roomKey != key }   // nel frattempo hai spostato ancora: si salta
            if stale { return }
            var inf = eqc_room_info(rt60: 0, first_ms: 0, direct_db: 0, dist: 0)
            let ok = eqc_set_room(dsp, &r, rate, &inf) == 0
            DispatchQueue.main.async {
                guard s.roomKey == key else {   // cambiato mentre calcolavo
                    if s.roomKey.isEmpty { _ = eqc_set_room(dsp, nil, rate, nil) }
                    return
                }
                s.roomBusy = false; s.roomFail = !ok; s.roomInfo = inf
                Log.write(ok ? "Epidauro: \(RoomPlace.all[s.roomPlace].name) a \(rate) Hz" : "Epidauro: calcolo non riuscito")
                s.roomFace()
            }
        }
    }
}
