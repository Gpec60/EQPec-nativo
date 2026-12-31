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
/// pagine: 0 Bande, 1 DSP, 2 Filtri, 3 Casse, 4 Prima/dopo, 5 Solo, 6 Distorsione, 7 Ascolto, 8 DAC, 9 Cuffia, 10 Audio del Mac, 11 Colore, 12 Pultec, 13 Dal vivo
let tabGroups: [TabGroup] = [
    TabGroup(title: "Ascolto", width: 64, pages: [("Ascolto", 7)]),
    TabGroup(title: "Equalizzatore", width: 94, pages: [("Bande", 0), ("Filtri", 2)]),
    TabGroup(title: "Colore", width: 76, pages: [("Colore", 11)]),
    TabGroup(title: "DAC", width: 60, pages: [("DAC", 8)]),
    TabGroup(title: "Verifica", width: 78, pages: [("Distorsione", 6), ("Prima/dopo", 4)]),
    TabGroup(title: "Avanzate", width: 74, pages: [("DSP", 1), ("Cuffia", 9), ("Dal vivo", 13), ("Casse", 3), ("Solo bande", 5), ("Pultec", 12), ("Pulizia", 14), ("Audio Mac", 10)])]

/// Pagina DAC: i DAC famosi, il filtro e i grafici
final class ColorPanel: FlippedView {
    private let pop = NSPopUpButton(frame: .zero, pullsDown: false)
    private let osPop = NSPopUpButton(frame: .zero, pullsDown: false)
    private let onBox = NSButton(checkboxWithTitle: "DAC acceso", target: nil, action: nil)
    private let note = NSTextField(wrappingLabelWithString: ""), numbers = label("", 12, Theme.ink), source = label("", 10, Theme.dim)
    private let filtPop = NSPopUpButton(frame: .zero, pullsDown: false)
    /// 0.24.0 grafici: il DAC di adesso e quello di prima
    let resp = ColorCurveView(), impulse = ImpulseView(), legend = label("", 11, Theme.dim)
    var graphKey = "", nowName = "", oldName = "", nowResp: [Double] = [], oldResp: [Double] = []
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
        note.font = Theme.font(12, .regular); note.textColor = Theme.ink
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
        filtPop.addItems(withTitles: ["Filtro: decide lui"] + DACHint.filters.map { "Filtro: " + $0.name })
        filtPop.target = self; filtPop.action = #selector(filtPicked); filtPop.font = Theme.font(12, .regular)
        put(filtPop, 448, 205, 184, 26)
        resp.freqs = (0...120).map { 1000 * pow(21.5, Double($0) / 120) }   // da 1 a 21,5 kHz: sotto non cambia niente
        resp.marks = [(1000.0, "1k"), (2000.0, "2k"), (5000.0, "5k"), (10000.0, "10k"), (20000.0, "20k")]
        resp.auto = false; resp.topDb = 3; resp.floorDb = 9; resp.title = "Gli alti, in dB"
        resp.toolTip = "Quanto il DAC scelto abbassa gli alti (0 = come a 1 kHz)"
        impulse.toolTip = "Che cosa fa il filtro del DAC attorno a un colpo secco: le onde prima del colpo sono il pre-eco. Meno onde prima, attacco più netto."
        put(resp, 0, 250, 378, 206); put(impulse, 390, 250, 378, 206)
        legend.lineBreakMode = .byTruncatingTail; put(legend, 4, 462, 760, 16)
        refresh()
    }
    func refresh() {
        let p = DACPanel.shared, d = UserDefaults.standard
        let i = d.integer(forKey: "dacType")
        // si vede sempre il DAC che suona, chiunque l'abbia scelto
        let lui = Supervisor.shared.active("DAC"), mi = p.modelIndex
        let show = mi >= 0 ? DACPanel.typeTitles.count - DACModel.all.count + mi : (i > 0 ? i : (lui ? 0 : -1))
        if pop.indexOfSelectedItem != show { pop.selectItem(at: show) }
        osPop.selectItem(at: max(0, min(osPop.numberOfItems - 1, d.integer(forKey: "dacOs"))))
        let nos = p.dacSetting().filter == 6
        osPop.isEnabled = !nos
        onBox.state = p.dacOn ? .on : .off
        let m = p.model
        let base = p.baseModel
        func set(_ f: NSTextField, _ t: String) { if f.stringValue != t { f.stringValue = t } }
        let who = lui ? "Scelto dal Supervisore. " : ""
        if let m = m ?? base {
            let own = p.model != nil, fl = DACHint.filters.first { $0.id == d.integer(forKey: "dacFilter") }?.name ?? ""
            set(note, who + (own ? "" : "Filtro " + fl + (p.filterAuto ? ". " : ", scelto da te. ")) + m.note)
            set(numbers, m.numbers); set(source, "Da dove vengono i numeri: " + m.source)
        } else {
            set(note, i > 0 ? "Un tipo generico di DAC, non un modello preciso." : lui ? "Il Supervisore sceglie il DAC appena riconosce il brano." : "Su misura: regolazioni fatte a mano in «Tutti i controlli del DAC».")
            set(numbers, ""); set(source, "")
        }
        source.toolTip = source.stringValue
        filtPop.selectItem(at: 1 + (DACHint.filters.firstIndex { $0.id == d.integer(forKey: "dacFilter") } ?? 0))
        filtPop.item(at: 0)?.state = p.filterAuto ? .mixed : .off
        filtPop.isEnabled = p.dacOn
    }
    @objc private func filtPicked() {
        let i = filtPop.indexOfSelectedItem
        if i <= 0 { DACPanel.shared.onLui?("filtro") } else { DACPanel.shared.chooseFilter(DACHint.filters[i - 1].id) }
        refresh()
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
        if curTab == 9 && NSEvent.pressedMouseButtons == 0 {
            let v: Double = d.bool(forKey: "timOn") ? d.double(forKey: "timScena") : 0
            sceneSlider.doubleValue = v; sceneValue.stringValue = String(format: "%.1f", v).replacingOccurrences(of: ".", with: ",")
        }
        frontRefresh()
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
        func wordOf(_ p: String) -> CGFloat {   // 0.41.0 ogni voce larga quanto la sua scritta: «Temistocle · Audio Mac» era tagliata
            let w: CGFloat = (Antichi.page(p) as NSString).size(withAttributes: [.font: Theme.font(11, .regular)]).width
            return ceil(w)
        }
        let texts: CGFloat = g.pages.map { wordOf($0.0) }.reduce(0, +)
        let pad: CGFloat = max(6, min(18, (802 - texts) / CGFloat(max(1, g.pages.count)) - 2))   // 0.50.0 con otto schede si stringono i margini, non le scritte
        func wideOf(_ p: String) -> CGFloat { g.pages.count > 6 ? wordOf(p) + floor(pad) : max(74, wordOf(p) + 18) }
        for (i, p) in g.pages.enumerated() { subSeg.setLabel(Antichi.page(p.0), forSegment: i); subSeg.setToolTip(Antichi.on ? Antichi.pageTips[p.0] : nil, forSegment: i); subSeg.setWidth(wideOf(p.0), forSegment: i) }
        subSeg.selectedSegment = g.pages.firstIndex { $0.1 == k } ?? 0
        d.set(k, forKey: "tabLast\(gi)")
        subSeg.frame.size.width = g.pages.map { wideOf($0.0) + 2 }.reduce(0, +) + 4
    }
}
