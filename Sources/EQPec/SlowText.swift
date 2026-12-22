import AppKit

/// 0.16.10 testo che cambia piano e si puo' scorrere: un messaggio nuovo compare solo se il precedente e' rimasto
/// almeno `hold` secondi, si ferma del tutto finche' il mouse e' sopra, e sotto resta lo storico dei messaggi di prima.
final class SlowText: NSScrollView {
    let tv = NSTextView(frame: .zero)
    var hold: TimeInterval = 5
    private var pending: (head: String, body: String)?
    private var shown = ""
    private var shownAt = Date.distantPast
    private var history: [(time: String, text: String)] = []
    private var mouseIn = false
    private var timer: Timer?

    override init(frame: NSRect) {
        super.init(frame: frame)
        drawsBackground = false; borderType = .noBorder
        hasVerticalScroller = true; autohidesScrollers = true
        tv.isEditable = false; tv.isSelectable = true; tv.drawsBackground = false
        tv.textContainerInset = NSSize(width: 0, height: 2)
        tv.isVerticallyResizable = true; tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.textContainer?.widthTracksTextView = true
        tv.minSize = NSSize(width: 0, height: 0)
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        documentView = tv
        // 0.20.0 niente scritta sopra il testo: lo dice il suggerimento
        tv.toolTip = "Finché il mouse è qui il testo resta fermo. Scorri per vedere i messaggi di prima."
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.tickShow() }
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { timer?.invalidate() }

    override func layout() {
        super.layout()
        tv.frame.size.width = contentSize.width
        tv.textContainer?.containerSize = NSSize(width: contentSize.width, height: CGFloat.greatestFiniteMagnitude)
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }
    override func mouseEntered(with event: NSEvent) { mouseIn = true }
    override func mouseExited(with event: NSEvent) { mouseIn = false }

    /// testo nuovo: la prima riga in evidenza, il resto sotto
    func push(head: String, body: String) {
        if head + "\n" + body == shown { pending = nil; return }
        pending = (head, body)
        if shown.isEmpty { tickShow() }
    }
    func push(_ all: String) {
        let parts = all.components(separatedBy: "\n")
        push(head: parts.first ?? "", body: parts.dropFirst().joined(separator: "\n"))
    }

    private static func noDigits(_ s: String) -> String { String(s.filter { !$0.isNumber && $0 != "," && $0 != "." && $0 != "k" }) }
    private func tickShow() {
        guard let p = pending, !mouseIn else { return }
        // 0.20.0 stesso messaggio con numeri un po' diversi: si aggiorna di rado (20 s) e non riempie lo storico
        let same = Self.noDigits(p.head) == Self.noDigits(shown.components(separatedBy: "\n").first ?? "")
        guard shown.isEmpty || Date().timeIntervalSince(shownAt) >= (same ? 20 : max(hold, 8)) else { return }
        pending = nil
        if !shown.isEmpty && !same {
            let old = shown.components(separatedBy: "\n").first ?? ""
            if !old.isEmpty && history.first?.text != old {
                let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
                history.insert((f.string(from: shownAt), old), at: 0)
                if history.count > 30 { history.removeLast() }
            }
        }
        shown = p.head + "\n" + p.body; shownAt = Date()
        let s = NSMutableAttributedString()
        s.append(NSAttributedString(string: p.head + "\n", attributes: [.font: Theme.font(12, .medium), .foregroundColor: Theme.ink]))
        if !p.body.isEmpty { s.append(NSAttributedString(string: p.body + "\n", attributes: [.font: Theme.font(11, .regular), .foregroundColor: Theme.inkDim])) }
        if !history.isEmpty {
            s.append(NSAttributedString(string: "\nPrima (scorri per vedere):\n", attributes: [.font: Theme.font(10, .medium), .foregroundColor: Theme.inkDim]))
            for h in history { s.append(NSAttributedString(string: "\(h.time)  \(h.text)\n", attributes: [.font: Theme.font(10, .regular), .foregroundColor: Theme.inkDim])) }
        }
        tv.textStorage?.setAttributedString(s)
        tv.sizeToFit()
        tv.scroll(.zero)
    }
}
