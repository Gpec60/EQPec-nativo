// 0.39.0 Il Demiurgo impara. Le bande che tieni mentre ascolti sono il tuo gusto per quella cuffia e quel genere:
// EQPec le segna e, quando torna quel genere, riparte da li'. Mai a meta' brano, a volume pari. Piu' una dose fissa di armoniche pari.
import AppKit
import EQCore

struct TasteVote: Codable {
    var hp: String            // impronta della correzione della cuffia
    var scene: Int
    var gains: [Double]       // sempre sulla scala ISO, 31 bande
    var at: Date
    var track: String
    var soft: Bool            // non hai toccato niente: vale meno di una correzione
}

/// i conti, senza interfaccia
enum Taste {
    static let keep = 0.6     // ogni scelta piu' nuova riduce cosi' il peso di quelle prima
    static let prior = 0.35   // quanto tira verso il tuo gusto generale quando le scelte sono poche
    static func resample(_ g: [Double], from: [Double], to: [Double]) -> [Double] {
        guard g.count == from.count, g.count > 1 else { return g }
        return to.map { (f: Double) -> Double in
            if f <= from[0] { return g[0] }
            for i in 1..<from.count where f <= from[i] {
                let t: Double = log(f / from[i - 1]) / log(from[i] / from[i - 1])
                return g[i - 1] + (g[i] - g[i - 1]) * t
            }
            return g[g.count - 1]
        }
    }
    /// media delle scelte di un genere: le ultime contano di piu'. Ritorna curva e peso
    static func mean(_ v: [TasteVote]) -> ([Double], Double) {
        var sum = [Double](repeating: 0, count: 31), w = 0.0, k = 1.0
        for x in v.sorted(by: { $0.at > $1.at }) where x.gains.count == 31 {
            let y: Double = k * (x.soft ? 0.4 : 1.0)
            for i in 0..<31 { sum[i] += y * x.gains[i] }
            w += y
            if !x.soft { k *= keep }
        }
        return (w > 0 ? sum.map { $0 / w } : sum, w)
    }
    /// curva per questo genere; nil = non ne so abbastanza, resta quella che c'e'
    static func curve(_ all: [TasteVote], hp: String, scene: Int) -> [Double]? {
        let mine = all.filter { $0.hp == hp }
        let scenes = Set(mine.map { $0.scene })
        var base = [Double](repeating: 0, count: 31)
        for s in scenes { let m = mean(mine.filter { $0.scene == s }).0; for i in 0..<31 { base[i] += m[i] / Double(scenes.count) } }
        let (own, w) = mean(mine.filter { $0.scene == scene })
        if w <= 0 { return scenes.count >= 2 ? base.map { ($0 * 10).rounded() / 10 } : nil }
        let p: Double = scenes.count >= 2 ? prior : 0
        return (0..<31).map { (i: Int) -> Double in ((own[i] * w + base[i] * p) / (w + p) * 10).rounded() / 10 }
    }
    static func group(_ g: [Double], _ lo: Double, _ hi: Double) -> Double {
        let f = Presets.isoFreqs
        let r = (0..<31).filter { f[$0] >= lo && f[$0] <= hi }
        return r.isEmpty ? 0 : r.map { g[$0] }.reduce(0, +) / Double(r.count)
    }
    static func words(_ g: [Double]) -> String {
        func s(_ v: Double) -> String { String(format: "%+.1f", v).replacingOccurrences(of: "-", with: "−").replacingOccurrences(of: ".", with: ",") }
        return "bassi \(s(group(g, 30, 200))) · medi \(s(group(g, 250, 1600))) · voci \(s(group(g, 2000, 5000))) · alti \(s(group(g, 6300, 16000)))"
    }
    static var file: URL { Presets.supportDir.appendingPathComponent("gusto.json") }
    static func load() -> [TasteVote] { (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([TasteVote].self, from: $0) } ?? [] }
    static func save(_ v: [TasteVote]) { if let x = try? JSONEncoder().encode(v) { try? x.write(to: file, options: .atomic) } }
}

struct TasteState {
    var votes: [TasteVote] = Taste.load()
    var ref: [Double] = []            // le bande come le ho messe io, o come le ho gia' segnate
    var seen: [Double] = [], seenAt = Date()
    var hp = "", track = "\u{1}", scene = -1
    var since = Date(), decided = false, ramp = 0
}

extension AppController {
    var tasteOn: Bool { d.object(forKey: "tasteOn") as? Bool ?? true }
    private var tasteHP: String { cur.profile.filters.map { String(format: "%.0f:%.1f", $0.freq, $0.gain) }.joined(separator: " ") }
    private var tasteISO: [Double] { Taste.resample(cur.gains, from: Presets.bandFreqs, to: Presets.isoFreqs) }

    /// ogni 5 secondi, dal Supervisore, quando ha riconosciuto il genere
    func tasteTick() {
        guard demiurgo, tasteOn, powered, !bypass, !gara.on, dio == nil, audio.running, supScene >= 0, !supUncertain else { return }
        let hp = tasteHP, now = Date()
        if hp != taste.hp {   // altra cuffia: si ricomincia a guardare da qui
            taste.hp = hp; taste.ref = cur.gains; taste.seen = cur.gains; taste.seenAt = now; taste.scene = -1; taste.track = "\u{1}"
        }
        if nowPlaying != taste.track || supScene != taste.scene {
            let sameTrack = nowPlaying == taste.track, newScene = supScene != taste.scene
            tasteFlush()          // una correzione fatta sul brano di prima
            taste.track = nowPlaying; taste.scene = supScene; taste.since = now; taste.decided = false
            taste.ref = cur.gains; taste.seen = cur.gains; taste.seenAt = now
            // si cambia solo all'inizio di un brano, e solo se il genere e' un altro
            if newScene && !sameTrack && !nowPlaying.isEmpty && now.timeIntervalSince(trackStart) < 40, let c = Taste.curve(taste.votes, hp: hp, scene: supScene) {
                let to = Taste.resample(c, from: Presets.isoFreqs, to: Presets.bandFreqs).map { ($0 * 10).rounded() / 10 }
                if zip(to, cur.gains).contains(where: { abs($0 - $1) >= 0.3 }) { tasteApply(to) }
            }
            return
        }
        if cur.gains != taste.seen { taste.seen = cur.gains; taste.seenAt = now; return }
        if cur.gains != taste.ref {
            if now.timeIntervalSince(taste.seenAt) >= 45 { tasteVote(soft: false) }   // l'hai tenuta 45 secondi: ti piace
        } else if !taste.decided && inHold > 0.001 && now.timeIntervalSince(taste.since) > 180 && !taste.votes.contains(where: { $0.hp == hp && $0.scene == supScene }) {
            tasteVote(soft: true)     // tre minuti senza toccare niente: ti va bene cosi'
        }
    }
    /// cambi brano prima dei 45 secondi: la correzione conta se l'hai tenuta almeno 20
    private func tasteFlush() {
        guard taste.scene >= 0, !taste.ref.isEmpty, cur.gains != taste.ref, cur.gains == taste.seen, Date().timeIntervalSince(taste.seenAt) >= 20 else { return }
        tasteVote(soft: false)
    }
    private func tasteVote(soft: Bool) {
        // piu' ritocchi nello stesso brano sono una scelta sola: vale l'ultima
        let hp = taste.hp, sc = taste.scene, tr = taste.track, now = Date()
        taste.votes = taste.votes.filter { (x: TasteVote) -> Bool in
            guard x.hp == hp, x.scene == sc else { return true }
            if !soft && x.soft { return false }
            return !(x.track == tr && now.timeIntervalSince(x.at) < 3600)
        }
        taste.votes.append(TasteVote(hp: taste.hp, scene: taste.scene, gains: tasteISO, at: Date(), track: taste.track, soft: soft))
        if taste.votes.count > 400 { taste.votes.removeFirst(taste.votes.count - 400) }
        taste.ref = cur.gains; taste.decided = true
        Taste.save(taste.votes)
        let n = Advisor.sceneNames[max(0, min(Advisor.sceneNames.count - 1, taste.scene))]
        diaryEvent("Imparato per \(n): " + Taste.words(tasteISO), who: "Demiurgo")
        if !soft { flash("Imparato: per \(n) ti piace così") }
    }
    /// passa alla curva nuova in tre secondi, a volume pari
    private func tasteApply(_ to: [Double]) {
        var s = cur; s.gains = to
        let dl: Double = garaSpec.reduce(0, +) > 0 ? garaLoud(cur) - garaLoud(s) : 0
        let from = cur.gains, l0 = cur.level, l1 = max(-24, min(12, l0 + max(-6, min(6, dl))))
        taste.ramp += 1; let token = taste.ramp
        var last = from
        let steps = 15
        for k in 1...steps {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2 * Double(k)) { [weak self] in
                guard let s = self, s.taste.ramp == token, s.cur.gains == last, !s.gara.on, !s.bypass, s.demiurgo else { return }   // se tocchi tu, mi fermo
                let t = Double(k) / Double(steps)
                var g = from
                for i in 0..<min(g.count, to.count) { g[i] = k == steps ? to[i] : from[i] + (to[i] - from[i]) * t }
                s.cur.gains = g; s.cur.level = l0 + (l1 - l0) * t
                last = g; s.taste.ref = g; s.taste.seen = g; s.taste.seenAt = Date()
                if k < steps { eqc_set_graphic(s.audio.dsp, g); eqc_set_level(s.audio.dsp, s.cur.level) }
                else { s.pkAt0 = 0; s.d.set(l1, forKey: "userLevel"); s.applySetup(); s.saveState() }
            }
        }
        let n = Advisor.sceneNames[max(0, min(Advisor.sceneNames.count - 1, supScene))]
        diaryEvent("Il tuo gusto per \(n): " + Taste.words(Taste.resample(to, from: Presets.bandFreqs, to: Presets.isoFreqs)), who: "Demiurgo")
        flash("Il tuo gusto per \(n)")
    }
    @objc func toggleTaste(_ m: NSMenuItem) {
        d.set(!tasteOn, forKey: "tasteOn"); m.state = tasteOn ? .on : .off
        taste.scene = -1; taste.track = "\u{1}"
        flash(tasteOn ? "Il Demiurgo impara dalle tue correzioni" : "Il Demiurgo non impara più e non cambia le bande")
    }
    @objc func tasteShow() {
        let hp = tasteHP, mine = taste.votes.filter { $0.hp == hp }
        let a = NSAlert(); a.messageText = "Cosa ha imparato il Demiurgo"
        var lines: [String] = []
        for sc in Set(mine.map { $0.scene }).sorted() {
            guard sc >= 0, sc < Advisor.sceneNames.count, let c = Taste.curve(taste.votes, hp: hp, scene: sc) else { continue }
            let n = mine.filter { $0.scene == sc && !$0.soft }.count
            let how: String = n == 0 ? "non hai corretto niente" : n == 1 ? "1 correzione" : "\(n) correzioni"
            lines.append(Advisor.sceneNames[sc] + " (" + how + ")\n" + Taste.words(c))
        }
        let head = "Con questa cuffia, in dB sopra la correzione:\n\n"
        a.informativeText = lines.isEmpty ? "Ancora niente per questa cuffia. Tieni acceso il Demiurgo, muovi le bande come ti piace e ascolta: dopo 45 secondi se lo segna, per quel genere." : head + lines.joined(separator: "\n\n")
        a.addButton(withTitle: "Va bene")
        if !lines.isEmpty { a.addButton(withTitle: "Dimentica tutto") }
        if a.runModal() == .alertSecondButtonReturn {
            taste.votes = taste.votes.filter { $0.hp != hp }; Taste.save(taste.votes)
            taste.scene = -1; taste.track = "\u{1}"
            flash("Dimenticato tutto per questa cuffia")
        }
    }

    // ---- armoniche pari: una dose fissa scelta da te, su ogni genere ----
    static let pariNames = ["Niente", "Un filo (0,5%)", "Un po' (1%)", "Tante (1,5%)"], pariAmount = [0.0, 1.0, 2.0, 2.58]   // misurati: 0,5 1 1,5% di seconda armonica
    var pariDose: Int { max(0, min(3, d.object(forKey: "pariDose") as? Int ?? 2)) }
    var pariSet: [String: Any] {
        guard demiurgo, !gara.on, pariDose > 0 else { return [:] }
        return ["harmType": 1, "harmBand": 0, "harmOrder": 2, "harmAmount": Self.pariAmount[pariDose]]
    }
    @objc func pariPicked(_ m: NSMenuItem) {
        d.set(m.tag, forKey: "pariDose")
        for x in m.menu?.items ?? [] { x.state = x.tag == m.tag ? .on : .off }
        if !demiurgo && m.tag > 0 { demiurgoPressed() }
        if demiurgo { DACPanel.shared.supSet(Self.saporiBase.merging(tirSet) { $1 }.merging(pariSet) { $1 }) }
        diaryEvent("Armoniche pari: " + Self.pariNames[m.tag].lowercased(), who: "Tu")
        flash("Armoniche pari: " + Self.pariNames[m.tag].lowercased())
        frontRefresh()
    }
    func pariMenu() -> NSMenuItem {
        let it = NSMenuItem(title: "Armoniche pari nel Demiurgo", action: nil, keyEquivalent: ""), sub = NSMenu()
        for (i, n) in Self.pariNames.enumerated() {
            let x = NSMenuItem(title: n, action: #selector(pariPicked(_:)), keyEquivalent: "")
            x.target = self; x.tag = i; x.state = i == pariDose ? .on : .off; sub.addItem(x)
        }
        it.submenu = sub
        return it
    }
}

/// 0.39.1 si dice a parole com'e' il suono, e le bande si spostano di poco
final class TellWindow: NSObject {
    static let shared = TellWindow()
    private var win: NSPanel?
    private var boxes: [ActionBox] = []
    let note = NSTextField(wrappingLabelWithString: "")
    var onTell: ((Int) -> Void)?
    static let words = ["Squillante", "Cupo", "Troppi bassi", "Pochi bassi", "Voci lontane", "Voci addosso"]
    func show() {
        if win == nil { build() }
        win?.makeKeyAndOrderFront(nil)
    }
    private func build() {
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 262), styleMask: [.titled, .closable, .utilityWindow], backing: .buffered, defer: false)
        p.title = "Dillo al Demiurgo"
        p.isReleasedWhenClosed = false; p.hidesOnDeactivate = false; p.isFloatingPanel = true
        p.appearance = NSAppearance(named: .darkAqua); p.backgroundColor = Theme.bg
        let v = FlippedView(frame: NSRect(x: 0, y: 0, width: 340, height: 262)); p.contentView = v
        let t = label("Com'è il suono adesso?", 13, Theme.ink); t.frame = NSRect(x: 16, y: 12, width: 308, height: 20); v.addSubview(t)
        func key(_ title: String, _ k: Int, _ r: NSRect) {
            let b = NSButton(title: title, target: nil, action: nil); b.bezelStyle = .rounded; b.frame = r
            let box = ActionBox { [weak self] _ in self?.onTell?(k) }
            boxes.append(box); b.target = box; b.action = #selector(ActionBox.fire(_:))
            v.addSubview(b)
        }
        for (i, w) in Self.words.enumerated() {
            let col = CGFloat(i % 2), row = CGFloat(i / 2)
            key(w, i, NSRect(x: 12 + col * 158, y: 40 + row * 36, width: 156, height: 30))
        }
        key("Va bene così", 6, NSRect(x: 12, y: 152, width: 314, height: 32))
        note.font = Theme.font(11, .regular); note.textColor = Theme.dim
        note.frame = NSRect(x: 16, y: 192, width: 308, height: 60); v.addSubview(note)
        p.center(); win = p
    }
}

extension AppController {
    @objc func tellOpen() {
        let w = TellWindow.shared
        w.onTell = { [weak self] k in self?.tell(k) }
        w.note.stringValue = "Ogni tasto sposta il suono di poco. Premi, ascolta mezzo minuto, e se serve premi ancora. Per tornare indietro premi il contrario."
        w.show()
    }
    func tell(_ k: Int) {
        let w = TellWindow.shared
        guard powered, !bypass, !gara.on else { w.note.stringValue = "Prima accendi EQPec, spegni Parmenide e finisci la gara."; return }
        if k < 6 {
            // centro (Hz), dB, da che parte continua: -1 in giu', 1 in su, 0 da nessuna
            let plan: [(Double, Double, Int)] = [(5000, -1.5, 1), (5000, 1.5, 1), (160, -1.5, -1), (160, 1.5, -1), (2200, 1.5, 0), (2200, -1.5, 0)]
            let (f0, db, side) = plan[k]
            pushUndo()
            let old = cur
            var g = cur.gains
            for i in 0..<31 {
                let x: Double = log2(Presets.bandFreqs[i] / f0)
                let inside: Bool = side == 0 ? abs(x) < 0.35 : x * Double(side) > 0
                let edge: Double = side == 0 ? abs(x) - 0.35 : -x * Double(side)
                let s: Double = inside ? 1 : max(0, 1 - edge)          // sfuma in un'ottava
                g[i] = max(-12, min(12, ((g[i] + db * s) * 10).rounded() / 10))
            }
            if g == old.gains { w.note.stringValue = "Qui le bande sono già al massimo."; return }
            taste.ramp += 1                                             // se stavo passando a un'altra curva, mi fermo
            cur.gains = g
            if garaSpec.reduce(0, +) > 0 {
                let dl: Double = garaLoud(old) - garaLoud(cur)
                cur.level = max(-24, min(12, cur.level + max(-3, min(3, dl))))
                d.set(cur.level, forKey: "userLevel")
            }
            pkAt0 = 0
            applySetup(); refreshCurve(); saveState()
        }
        let said: String = k < 6 ? TellWindow.words[k] : "Va bene così"
        diaryEvent("«" + said + "»", who: "Tu")
        w.note.stringValue = said + (k < 6 ? ": fatto. " : ". ") + tasteSay()
    }
    /// lo segna subito; ritorna cosa ha fatto, in parole
    private func tasteSay() -> String {
        guard demiurgo, tasteOn else { return "Il Demiurgo è spento, quindi non lo imparo." }
        guard supScene >= 0, !supUncertain, audio.running else { return "Non so ancora che genere è: fra un po' premi «Va bene così» e lo imparo." }
        let hp = tasteHP
        if taste.hp != hp || taste.scene != supScene || taste.track != nowPlaying {
            taste.hp = hp; taste.scene = supScene; taste.track = nowPlaying; taste.since = Date()
        }
        taste.seen = cur.gains; taste.seenAt = Date()
        tasteVote(soft: false)
        return "Imparato per " + Advisor.sceneNames[max(0, min(Advisor.sceneNames.count - 1, supScene))] + "."
    }
}
