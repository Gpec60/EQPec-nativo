// 0.40.0 Foglio prove: dai un voto a quello che senti; suono, brano, uscita e ora li scrive EQPec. Ogni riga si puo' rimettere.
import AppKit
import EQCore

struct Prova: Codable {
    var at = Date(), track = "", out = "", what = ""
    var vote = 0, word = "", note = ""
    var setup = Setup()
    var orig = false, demi = false, tir = false, tirFull = false, room = false
    var place = 0, pari = 0
    var dv: Double? = nil                  // 0.40.2 quanto suonava piu' forte (+) o piu' piano (-) dell'originale, in dB
    var fair: Bool { dv.map { abs($0) <= 1 } ?? !(what.contains("cuffia nuda")) }
}

final class ProveWindow: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    static let shared = ProveWindow()
    static let words = ["—", "Giusto", "Squillante", "Cupo", "Troppi bassi", "Pochi bassi", "Voci lontane", "Voci addosso", "Uguale all'altra"]
    private static var file: URL { Presets.supportDir.appendingPathComponent("prove.json") }
    private var win: NSPanel?
    private var boxes: [ActionBox] = []
    private let table = NSTableView()
    private let now = NSTextField(wrappingLabelWithString: ""), best = NSTextField(wrappingLabelWithString: "")
    private let vote = NSSegmentedControl(labels: (1...10).map { String($0) }, trackingMode: .selectOne, target: nil, action: nil)
    private let word = NSPopUpButton(frame: .zero, pullsDown: false), note = NSTextField(string: "")
    private var timer: Timer?
    private weak var hpKey: NSButton?
    var hpText = "Cuffia 100%" { didSet { if hpKey?.title != hpText { hpKey?.title = hpText } } }
    private(set) var rows: [Prova] = {
        guard let x = try? Data(contentsOf: ProveWindow.file) else { return [] }
        return (try? JSONDecoder().decode([Prova].self, from: x)) ?? []
    }()
    var snap: (() -> Prova)?, onRestore: ((Prova) -> Void)?, onTest: ((Int) -> Void)?

    func show() {
        if win == nil { build() }
        win?.makeKeyAndOrderFront(nil)
        refresh()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] t in
            guard let s = self, s.win?.isVisible ?? false else { t.invalidate(); return }
            s.showNow()
        }
    }
    private func wire(_ c: NSControl, _ f: @escaping () -> Void) {
        let b = ActionBox { _ in f() }
        boxes.append(b); c.target = b; c.action = #selector(ActionBox.fire(_:))
    }
    private func build() {
        let w: CGFloat = 860, h: CGFloat = 560
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: w, height: h), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        p.title = "Foglio prove"
        p.isReleasedWhenClosed = false; p.hidesOnDeactivate = false
        p.appearance = NSAppearance(named: .darkAqua); p.backgroundColor = Theme.bg
        p.minSize = NSSize(width: 840, height: 420)
        let v = FlippedView(frame: NSRect(x: 0, y: 0, width: w, height: h)); p.contentView = v
        now.font = Theme.font(13, .regular); now.textColor = Theme.text
        now.frame = NSRect(x: 16, y: 12, width: w - 32, height: 36); now.autoresizingMask = [.width]; v.addSubview(now)
        let t = label("Voto", 12, Theme.dim); t.frame = NSRect(x: 16, y: 58, width: 36, height: 18); v.addSubview(t)
        vote.frame = NSRect(x: 54, y: 54, width: 330, height: 26); v.addSubview(vote)
        word.addItems(withTitles: Self.words); word.frame = NSRect(x: 394, y: 54, width: 140, height: 26); v.addSubview(word)
        note.placeholderString = "Nota, se vuoi"; note.frame = NSRect(x: 542, y: 55, width: w - 542 - 116, height: 24); note.autoresizingMask = [.width]; v.addSubview(note)
        let ok = NSButton(title: "Segna", target: nil, action: nil); ok.bezelStyle = .rounded
        ok.frame = NSRect(x: w - 108, y: 52, width: 96, height: 30); ok.autoresizingMask = [.minXMargin]; v.addSubview(ok)
        wire(ok) { [weak self] in self?.mark() }

        // 0.40.0 cosa ascoltare: i confronti e le gare che prima stavano nel menu Audio
        let c = label("Ascolta", 12, Theme.dim); c.frame = NSRect(x: 16, y: 98, width: 54, height: 18); v.addSubview(c)
        let tests = ["Originale", "A", "B", "Demiurgo", "Tiranno", "Cuffia 100%", "Epidauro…", "Gara…", "Sapori…"], widths: [CGFloat] = [92, 44, 44, 96, 88, 108, 100, 80, 90]
        var tx: CGFloat = 70
        for (i, n) in tests.enumerated() {
            let b = NSButton(title: n, target: nil, action: nil); b.bezelStyle = .rounded
            b.frame = NSRect(x: tx, y: 92, width: widths[i], height: 30); tx += widths[i]; v.addSubview(b)
            b.toolTip = i == 5 ? "Quanto vale la correzione della cuffia: 100%, 50% o niente. Il volume resta pari" : nil
            if i == 5 { hpKey = b }
            wire(b) { [weak self] in self?.onTest?(i); self?.showNow() }
        }
        let sv = NSScrollView(frame: NSRect(x: 16, y: 134, width: w - 32, height: h - 134 - 86))
        sv.autoresizingMask = [.width, .height]; sv.hasVerticalScroller = true; sv.borderType = .lineBorder
        let cols: [(String, String, CGFloat)] = [("vote", "Voto", 44), ("what", "Suono", 270), ("word", "Com'è", 100), ("track", "Brano", 180), ("dv", "Vol.", 44), ("out", "Uscita", 90), ("at", "Ora", 74), ("note", "Nota", 160)]
        for (id, title, cw) in cols {
            let c = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id)); c.title = title; c.width = cw
            c.isEditable = id == "note"
            table.addTableColumn(c)
        }
        table.dataSource = self; table.delegate = self
        table.rowHeight = 20; table.usesAlternatingRowBackgroundColors = true; table.allowsMultipleSelection = false
        sv.documentView = table; v.addSubview(sv)

        best.font = Theme.font(12, .regular); best.textColor = Theme.accent
        best.frame = NSRect(x: 16, y: h - 80, width: w - 32, height: 34); best.autoresizingMask = [.width, .minYMargin]; v.addSubview(best)
        var x: CGFloat = 12
        func key(_ s: String, _ bw: CGFloat, _ f: @escaping () -> Void) {
            let b = NSButton(title: s, target: nil, action: nil); b.bezelStyle = .rounded
            b.frame = NSRect(x: x, y: h - 42, width: bw, height: 30); b.autoresizingMask = [.minYMargin]; v.addSubview(b)
            wire(b, f); x += bw + 6
        }
        key("Rimetti questo suono", 180) { [weak self] in
            guard let s = self, let r = s.picked() else { return }
            s.onRestore?(s.rows[r]); s.showNow()
        }
        key("Cancella riga", 120) { [weak self] in
            guard let s = self, let r = s.picked() else { return }
            s.rows.remove(at: r); s.save(); s.refresh()
        }
        key("Copia tutto", 110) { [weak self] in
            guard let s = self else { return }
            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(s.asText(), forType: .string)
            s.best.stringValue = "Copiato: incollalo dove vuoi."
        }
        p.center(); win = p
    }
    /// la riga scelta; le piu' nuove stanno in alto
    private func picked() -> Int? {
        let r = table.selectedRow
        guard r >= 0, r < rows.count else { best.stringValue = "Prima clicca una riga."; return nil }
        return r
    }
    private func showNow() {
        guard let p = snap?() else { return }
        let v = p.dv ?? 0
        let vol: String = abs(v) <= 1 ? "volume pari" : String(format: v > 0 ? "%.0f dB più forte: aspetta" : "%.0f dB più piano: aspetta", abs(v))
        let t = "Adesso: " + p.what + "   ·   " + vol + (p.track.isEmpty ? "" : "\n" + p.track)
        if now.stringValue != t { now.stringValue = t }
    }
    private func mark() {
        guard vote.selectedSegment >= 0 else { best.stringValue = "Prima scegli un voto da 1 a 10."; return }
        guard var p = snap?() else { return }
        p.vote = vote.selectedSegment + 1
        p.word = word.indexOfSelectedItem > 0 ? Self.words[word.indexOfSelectedItem] : ""
        p.note = note.stringValue
        rows.insert(p, at: 0); save()
        vote.selectedSegment = -1; word.selectItem(at: 0); note.stringValue = ""
        refresh()
    }
    private func save() { if let x = try? JSONEncoder().encode(rows) { try? x.write(to: Self.file, options: .atomic) } }
    private func refresh() { table.reloadData(); showNow(); best.stringValue = ranking() }
    /// i suoni in ordine di voto medio
    private func ranking() -> String {
        guard !rows.isEmpty else { return "Ascolta, scegli un voto e premi Segna. Il suono, il brano e l'uscita li scrivo io." }
        var sum: [String: (Int, Int)] = [:]
        for r in rows where r.fair { let o = sum[r.what] ?? (0, 0); sum[r.what] = (o.0 + r.vote, o.1 + 1) }
        guard !sum.isEmpty else { return "Nessun voto a volume pari: aspetta che in alto ci sia scritto «volume pari», poi segna." }
        let list = sum.keys.map { (k: String) -> (String, Double, Int) in
            let v = sum[k] ?? (0, 1)
            return (k, Double(v.0) / Double(v.1), v.1)
        }.sorted { $0.1 > $1.1 }
        let top = list.prefix(2).map { (x: (String, Double, Int)) -> String in
            let m = String(format: "%.1f", x.1).replacingOccurrences(of: ".", with: ",")
            return x.0 + ": " + m + (x.2 == 1 ? " (1 prova)" : " (\(x.2) prove)")
        }
        var t: String = "In testa: " + top.joined(separator: "   ·   ")
        if list[0].2 < 3 { t += "   Con meno di 3 prove può essere un caso." }
        if rows.contains(where: { !$0.fair }) { t += "   I voti a volume diverso non contano." }
        return t
    }
    private static let clock: DateFormatter = { let f = DateFormatter(); f.dateFormat = "d/M H:mm"; return f }()
    private func text(_ r: Prova, _ id: String) -> String {
        switch id {
        case "vote": return String(r.vote)
        case "what": return r.what
        case "word": return r.word
        case "track": return r.track
        case "out": return r.out
        case "dv":
            guard let v = r.dv else { return r.fair ? "" : "no" }
            return abs(v) < 0.5 ? "pari" : String(format: "%+.0f", v)
        case "at": return Self.clock.string(from: r.at)
        default: return r.note
        }
    }
    private func asText() -> String {
        let ids = ["at", "vote", "what", "word", "track", "dv", "out", "note"]
        return (["Ora\tVoto\tSuono\tCom'è\tBrano\tVol.\tUscita\tNota"] + rows.map { (r: Prova) -> String in ids.map { text(r, $0) }.joined(separator: "\t") }).joined(separator: "\n")
    }
    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
    func tableView(_ tableView: NSTableView, objectValueFor tableColumn: NSTableColumn?, row: Int) -> Any? {
        guard row < rows.count, let c = tableColumn else { return nil }
        return text(rows[row], c.identifier.rawValue)
    }
    func tableView(_ tableView: NSTableView, setObjectValue object: Any?, for tableColumn: NSTableColumn?, row: Int) {
        guard row < rows.count, tableColumn?.identifier.rawValue == "note", let s = object as? String else { return }
        rows[row].note = s; save()
    }
}

extension AppController {
    @objc func proveOpen() {
        let w = ProveWindow.shared
        w.snap = { [weak self] in self?.provaNow() ?? Prova() }
        w.onRestore = { [weak self] p in self?.provaRestore(p) }
        w.onTest = { [weak self] k in self?.provaTest(k) }
        w.show()
    }
    var hpWord: String { hpMute ? "niente" : String(format: "%.0f%%", cur.dsp.profAmount * 100) }
    func provaTest(_ k: Int) {
        if bypass && k != 0 { toggleBypass() }   // con l'originale acceso gli altri tasti non si sentirebbero
        switch k {
        case 0: toggleBypass()
        case 1: selectA()
        case 2: selectB()
        case 3: demiurgoPressed()
        case 4: tirannoPressed()
        case 5:
            guard !cur.profile.filters.isEmpty else { flash("Nessuna correzione della cuffia da cambiare"); return }
            let before: Double = garaLoud(cur), pa = cur.dsp.profAmount
            if hpMute { hpMute = false; cur.dsp.profAmount = 1 }
            else if pa > 0.75 { cur.dsp.profAmount = 0.5 }
            else { hpMute = true }
            let after: Double = garaLoud(cur)
            if garaSpec.reduce(0, +) > 0 { cur.level = max(-24, min(12, cur.level + before - after)); d.set(cur.level, forKey: "userLevel") }
            pkAt0 = 0
            applySetup(); refreshCurve(); saveState()
            flash("Correzione della cuffia: " + hpWord)
        case 6: roomOpen()
        case 7: window.makeKeyAndOrderFront(nil); garaOpen()
        default: window.makeKeyAndOrderFront(nil); garaSaporiOpen()
        }
    }
    func provaNow() -> Prova {
        var p = Prova()
        p.track = nowPlaying.isEmpty ? (otherShown ? other.title : "") : nowPlaying
        p.out = audio.output?.name ?? ""
        p.setup = cur; p.orig = bypass; p.demi = demiurgo; p.tir = tiranno; p.tirFull = tirFull
        p.room = roomOn; p.place = roomPlace; p.pari = pariDose
        p.dv = bypass || !powered ? 0 : eqc_bypass_match_db(audio.dsp)
        ProveWindow.shared.hpText = "Cuffia " + hpWord
        if !powered { p.what = "EQPec spento"; return p }
        if bypass { p.what = "Originale (Parmenide)"; return p }
        var s: [String] = [demiurgo ? (tiranno ? (tirFull ? "Demiurgo + Tiranno pieno" : "Demiurgo + Tiranno") : "Demiurgo") : sup.on ? "Supervisore" : "A mano"]
        if !cur.name.isEmpty { s.append(cur.name) }
        if demiurgo { s.append("pari: " + ["niente", "un filo", "un po'", "tante"][pariDose]) }
        if !cur.profile.filters.isEmpty && (hpMute || cur.dsp.profAmount < 0.99) { s.append(hpMute ? "cuffia nuda" : "cuffia " + hpWord) }
        if let x = dio { s.append("Dioniso " + x.name) }
        if roomOn { s.append("Epidauro " + RoomPlace.all[roomPlace].name) }
        p.what = s.joined(separator: " · ")
        return p
    }
    /// torna al suono di una riga: bande, cuffia, Demiurgo, Tiranno, armoniche pari e luogo (non cambia l'uscita)
    func provaRestore(_ p: Prova) {
        guard powered else { flash("Prima accendi EQPec"); return }
        dionisoSet(0)
        garaEnd(restore: true)
        if bypass { toggleBypass() }
        hpMute = p.what.contains("cuffia nuda")
        if p.orig { toggleBypass(); flash("Rimesso: originale"); return }
        pushUndo()
        d.set(p.pari, forKey: "pariDose"); d.set(p.tirFull, forKey: "tirFull"); d.set(p.place, forKey: "roomPlace"); d.set(p.room, forKey: "roomOn")
        for _ in 0..<2 where demiurgo != p.demi { demiurgoPressed() }   // la prima volta puo' solo riprendersi quello che avevi toccato
        if tiranno != p.tir { tirannoPressed() }
        if demiurgo {
            cur.profile = p.setup.profile; cur.gains = p.setup.gains; cur.bandQ = p.setup.bandQ; cur.qIndex = p.setup.qIndex
            cur.points = p.setup.points; cur.filters = p.setup.filters; cur.name = p.setup.name; cur.level = p.setup.level
            cur.dsp.barkOn = p.setup.dsp.barkOn; cur.dsp.profAmount = p.setup.dsp.profAmount
            DACPanel.shared.supSet(Self.saporiBase.merging(tirSet) { $1 }.merging(pariSet) { $1 })
        } else { cur = p.setup }
        d.set(cur.level, forKey: "userLevel"); pkAt0 = 0
        applySetup(); refreshCurve(); saveState(); frontRefresh()
        if RoomWindow.shared.isOpen { roomFace() }
        flash("Rimesso: " + p.what)
    }
}
