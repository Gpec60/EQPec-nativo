// 0.21.0 Layout a schede: Ascolto (dalla 0.22 il frontale, Front.swift), Equalizzatore, DAC, Spazio, Verifica, Avanzate.
// Le pagine di prima ci sono tutte; ogni scheda ne raccoglie una o piu' (secondo menu accanto).
import AppKit
import EQCore

/// i DAC famosi, dal motore (gli stessi che le prove misurano)
struct DACModel {
    let name: String, note: String, source: String, set: eqc_dac, thd: Double, sn: Double
    static let all: [DACModel] = {
        var p: UnsafePointer<eqc_dac_model>? = nil
        let n = Int(eqc_dac_models(&p))
        guard let q = p else { return [] }
        return (0..<n).map { (i: Int) -> DACModel in
            let m = q[i]
            func s(_ c: UnsafePointer<CChar>?) -> String { c == nil ? "" : String(cString: c!) }
            return DACModel(name: s(m.name), note: s(m.note), source: s(m.source), set: m.set, thd: m.thd_pct, sn: m.sn_db)
        }
    }()
    /// numeri in parole: quelli pubblicati, o la nostra stima
    var numbers: String {
        func pc(_ v: Double) -> String {
            var t = String(format: "%.5f", v)
            while t.hasSuffix("0") { t.removeLast() }
            return t.replacingOccurrences(of: ".", with: ",") + "%"
        }
        let est = max(set.h2, set.h3)
        let a = thd > 0 ? "Distorsione " + pc(thd) : "Distorsione circa " + pc(est) + " (stima)"
        let b = sn > 0 ? String(format: "rumore −%.0f dB", sn) : String(format: "rumore circa −%.0f dB (stima)", -set.noise_db)
        return a + " · " + b
    }
}

struct TabGroup { let title: String; let width: CGFloat; let pages: [(String, Int)] }
/// pagine: 0 Bande, 1 DSP, 2 Filtri, 3 Impianto, 4 Confronto, 5 Solo, 6 Analisi, 7 Ascolto, 8 DAC e colore, 9 Cuffia e spazio
let tabGroups: [TabGroup] = [
    TabGroup(title: "Ascolto", width: 56, pages: [("Ascolto", 7)]),
    TabGroup(title: "Equalizzatore", width: 86, pages: [("Bande", 0), ("Filtri", 2)]),
    TabGroup(title: "DAC", width: 50, pages: [("DAC", 8)]),
    TabGroup(title: "Spazio", width: 50, pages: [("Cuffia", 9), ("Casse", 3)]),
    TabGroup(title: "Verifica", width: 54, pages: [("Suoni nuovi", 6), ("Prima/dopo", 4), ("Solo", 5)]),
    TabGroup(title: "Avanzate", width: 62, pages: [("DSP", 1)])]

/// Scheda DAC e colore: i DAC famosi in primo piano, sotto il colore (armoniche, nastro, palette, timbro)
final class ColorPanel: FlippedView {
    private let pop = NSPopUpButton(frame: .zero, pullsDown: false)
    private let osPop = NSPopUpButton(frame: .zero, pullsDown: false)
    private let onBox = NSButton(checkboxWithTitle: "DAC acceso", target: nil, action: nil)
    private let note = NSTextField(wrappingLabelWithString: ""), numbers = label("", 12, Theme.ink), source = label("", 10, Theme.dim)
    private var rows: [NSTextField] = []
    private let rowTabs: [(String, Int)] = [("Armoniche", 1), ("Nastro, Pultec, Baxandall", 2), ("Palette", 3), ("Timbro (Attacco, Scena)", 0)]
    var onOpen: ((Int) -> Void)?

    func build() {
        func put(_ v: NSView, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) { v.frame = NSRect(x: x, y: y, width: w, height: h); addSubview(v) }
        func head(_ s: String, _ y: CGFloat) {
            let t = label("", 10, Theme.dim)
            t.attributedStringValue = NSAttributedString(string: s.uppercased(), attributes: [.kern: 3.0, .font: Theme.font(10, .regular), .foregroundColor: Theme.dim])
            put(t, 4, y, 500, 14)
        }
        head("DAC famosi", 2)
        onBox.target = self; onBox.action = #selector(toggled); onBox.font = Theme.font(12, .regular)
        put(onBox, 640, 24, 120, 22)
        pop.addItems(withTitles: DACPanel.typeTitles)
        pop.target = self; pop.action = #selector(picked); pop.font = Theme.font(13, .regular)
        put(pop, 0, 22, 440, 26)
        osPop.addItems(withTitles: DACPanel.osTitles)
        osPop.target = self; osPop.action = #selector(osPicked); osPop.font = Theme.font(12, .regular)
        osPop.toolTip = "Quante volte il DAC virtuale moltiplica i campioni prima di convertirli. I DAC R2R «NOS» non lo fanno. A 88,2/96 kHz si dimezza, a 176,4/192 diventa un quarto. Oltre ×16 non cambierebbe niente di udibile."
        put(osPop, 448, 22, 184, 26)
        note.font = Theme.font(13, .regular); note.textColor = Theme.ink
        put(note, 4, 60, 756, 38)
        put(numbers, 4, 102, 756, 18); put(source, 4, 122, 756, 14)
        source.lineBreakMode = .byTruncatingTail
        let warn = NSTextField(wrappingLabelWithString: "Sono modelli «ispirati a»: distorsione, rumore, jitter e tipo di filtro seguono le misure pubblicate, ma non sono copie degli apparecchi. "
            + "Le differenze vere fra DAC sono piccole: le senti di più fra un R2R senza sovracampionamento, un Philips a 14 bit e il PS Audio; fra due delta-sigma moderni quasi per niente.")
        warn.font = Theme.font(11, .regular); warn.textColor = Theme.dim
        put(warn, 4, 144, 756, 48)
        for (i, (t, tab)) in [("Misura questo DAC…", 5), ("Tutti i controlli del DAC…", 4)].enumerated() {
            let b = NSButton(title: t, target: self, action: #selector(open(_:))); b.tag = tab
            b.bezelStyle = .rounded; b.font = Theme.font(12, .regular); put(b, CGFloat(i) * 200, 204, 192, 28)
        }
        head("Colore", 256)
        for (i, (t, tab)) in rowTabs.enumerated() {
            let y = 280 + CGFloat(i) * 32
            put(label(t, 12, Theme.ink), 4, y + 4, 180, 17)
            let v = label("", 12, Theme.dim); v.lineBreakMode = .byTruncatingTail
            put(v, 190, y + 4, 460, 17); rows.append(v)
            let b = NSButton(title: "Regola…", target: self, action: #selector(open(_:))); b.tag = tab
            b.bezelStyle = .rounded; b.font = Theme.font(11, .regular); put(b, 664, y - 1, 96, 26)
        }
        refresh()
    }
    func refresh() {
        let p = DACPanel.shared, d = UserDefaults.standard
        let i = d.integer(forKey: "dacType")
        if pop.indexOfSelectedItem != i { pop.selectItem(at: max(0, min(pop.numberOfItems - 1, i))) }
        osPop.selectItem(at: max(0, min(osPop.numberOfItems - 1, d.integer(forKey: "dacOs"))))
        let nos = p.dacSetting().filter == 6
        osPop.isEnabled = !nos
        onBox.state = p.dacOn ? .on : .off
        let m = p.model
        let base = p.baseModel
        func set(_ f: NSTextField, _ t: String) { if f.stringValue != t { f.stringValue = t } }
        if let m = m {
            set(note, m.note); set(numbers, m.numbers); set(source, "Da dove vengono i numeri: " + m.source)
        } else {
            var t = "Un tipo generico di DAC, non un modello preciso."
            if let b = base { t = "Partito da «" + b.name + "» e poi modificato." }
            else if i == 0 { t = "Regolazioni libere, oppure scelte dal Supervisore. Scegli un DAC qui sopra: il Supervisore lo lascia com'è." }
            set(note, t)
            set(numbers, ""); set(source, "")
        }
        source.toolTip = source.stringValue
        func n(_ v: Double) -> String { String(format: "%+.1f", v).replacingOccurrences(of: "-", with: "−").replacingOccurrences(of: ".", with: ",") }
        func u(_ v: Double) -> String { String(format: "%.1f", v).replacingOccurrences(of: ".", with: ",") }
        let ht = d.integer(forKey: "harmType"), ha = d.double(forKey: "harmAmount")
        var ana: [String] = []
        if d.bool(forKey: "tapeOn") { ana.append("nastro \(u(d.double(forKey: "tapeDrive")))") }
        if ["pulLowBoost", "pulLowAtten", "pulHighBoost", "pulHighAtten"].contains(where: { d.double(forKey: $0) > 0.05 }) { ana.append("Pultec") }
        if abs(d.double(forKey: "baxBass")) > 0.05 || abs(d.double(forKey: "baxTreble")) > 0.05 { ana.append("Baxandall") }
        let pal: [String] = ["22 Hz", "120 Hz", "500 Hz", "2,5 kHz", "6 kHz", "18 kHz"].enumerated().compactMap { (k: Int, t: String) -> String? in
            let v = d.double(forKey: "pal\(k)"); return abs(v) >= 0.05 ? t + " " + n(v) : nil }
        var tim: [String] = []
        if d.bool(forKey: "timOn") {
            for (t, k) in [("Colore", "timColore"), ("Attacco", "timAttacco"), ("Aria", "timAria"), ("Scena", "timScena")] where d.double(forKey: k) > 0.05 { tim.append(t + " " + u(d.double(forKey: k))) }
        }
        var h = "spente"
        if ht > 0 && ha > 0.05 { h = ["", "pari", "dispari", "miste"][min(3, ht)] + ", quantità " + u(ha) }
        let v1: String = ana.isEmpty ? "spenti" : ana.joined(separator: ", ")
        let v2: String = pal.isEmpty ? "tutto a zero" : pal.joined(separator: ", ")
        let v3: String = tim.isEmpty ? "spento" : tim.joined(separator: ", ")
        let vals: [String] = [h, v1, v2, v3]
        for (k, v) in vals.enumerated() where k < rows.count { set(rows[k], v) }
    }
    @objc private func picked() { DACPanel.shared.choose(pop.indexOfSelectedItem); refresh() }
    @objc private func osPicked() { DACPanel.shared.chooseOs(osPop.indexOfSelectedItem); refresh() }
    @objc private func toggled() { DACPanel.shared.chooseOn(onBox.state == .on); refresh() }
    @objc private func open(_ b: NSButton) { onOpen?(b.tag) }
}

extension AppController {
    /// ogni secondo circa: aggiorna le due schede nuove (solo quella che si vede)
    func layoutTick() {
        guard window.isVisible else { return }
        if curTab == 8 { colorPanel.refresh() }
        if curTab == 9 && NSEvent.pressedMouseButtons == 0 {
            let v: Double = d.bool(forKey: "timOn") ? d.double(forKey: "timScena") : 0
            sceneSlider.doubleValue = v; sceneValue.stringValue = String(format: "%.1f", v).replacingOccurrences(of: ".", with: ",")
        }
        if curTab == 7 { frontRefresh() }
    }
    @objc func sceneSlid(_ s: NSSlider) {
        let v = (s.doubleValue * 10).rounded() / 10
        DACPanel.shared.chooseScene(v); sceneValue.stringValue = String(format: "%.1f", v).replacingOccurrences(of: ".", with: ",")
    }
    @objc func subPicked(_ s: NSSegmentedControl) {
        let g = tabGroups[max(0, min(tabGroups.count - 1, tabSeg.selectedSegment))]
        guard s.selectedSegment >= 0, s.selectedSegment < g.pages.count else { return }
        showTab(g.pages[s.selectedSegment].1)
    }
    /// evidenzia la scheda e prepara il secondo menu
    func syncTabs(_ k: Int) {
        guard let gi = tabGroups.firstIndex(where: { g in g.pages.contains { $0.1 == k } }) else { return }
        let g = tabGroups[gi]
        tabSeg.selectedSegment = gi
        subSeg.isHidden = g.pages.count < 2
        subSeg.segmentCount = g.pages.count
        for (i, p) in g.pages.enumerated() { subSeg.setLabel(p.0, forSegment: i); subSeg.setWidth(g.pages.count > 2 ? 72 : 60, forSegment: i) }
        subSeg.selectedSegment = g.pages.firstIndex { $0.1 == k } ?? 0
        d.set(k, forKey: "tabLast\(gi)")
        subSeg.frame.size.width = CGFloat(g.pages.count) * (g.pages.count > 2 ? 74 : 62) + 4
    }
}
