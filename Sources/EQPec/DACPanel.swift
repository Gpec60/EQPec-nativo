// 0.15.0 Finestra "DAC e Timbro" a schede: Timbro, Armoniche, Analogico, DAC. Le scelte restano salvate.
import AppKit
import EQCore

final class DACPanel: NSObject, NSWindowDelegate {
    static let shared = DACPanel()
    private var engine: OpaquePointer?
    private var window: NSPanel?
    private let d = UserDefaults.standard

    // controlli salvati: chiave -> controllo
    private var pops: [String: NSPopUpButton] = [:]
    private var checks: [String: NSButton] = [:]
    private var sliders: [String: (NSSlider, NSTextField, Double, String)] = [:]   // passo, formato

    private let listenSeg = NSSegmentedControl(labels: ["DAC", "Diretto", "Differenza"], trackingMode: .selectOne, target: nil, action: nil)
    private let speedSeg = NSSegmentedControl(labels: ["15 ips", "30 ips"], trackingMode: .selectOne, target: nil, action: nil)
    private let worldLabel = NSTextField(labelWithString: "")
    private let srcLabel = NSTextField(labelWithString: "Brano: in attesa…")
    private let toneLabel = NSTextField(labelWithString: "")
    private let amounts: [Double] = [0, 1, 10, 100, 300]
    private var autoBits = 24

    private let dacKeys: Set<String> = ["dacFilter", "dacConv", "dacAmount", "dacShape", "dacStage", "dacAfilter", "dacDither", "dacChar", "dacBits"]
    private let aiLabel = NSTextField(wrappingLabelWithString: "")
    let lights = LiveLights(frame: .zero)   // 0.16.3
    /// la finestra e' aperta sulla scheda DAC? (le luci si aggiornano solo allora)
    var lightsVisible: Bool { (window?.isVisible ?? false) && d.integer(forKey: "dacTab") == 4 }
    var dacOn: Bool { d.bool(forKey: "dacOn") && !excluded }
    /// 0.33.0 DAC esclusi: vince su tutti (Demiurgo, Tiranno, Supervisore e scelte a mano). Lo toglie solo Giuseppe
    var excluded: Bool { d.bool(forKey: "dacExcluded") }
    func exclude(_ on: Bool) { d.set(on, forKey: "dacExcluded"); if on { lens = false }; apply() }
    /// 0.16.0 il Consigliere decide anche il Timbro
    var aiOn: Bool { d.bool(forKey: "aiTimbre") }
    /// per il tasto della scheda Analisi: lo stesso volume nel Bypass vale anche per il pulsante principale?
    var bypassMatchedSetting: Bool { d.object(forKey: "bypassMatched3") as? Bool ?? true }   // 0.32.0 di serie si', sempre
    /// 0.32.0 lente: i difetti di questo DAC ingranditi finche' si sentono. E' una caricatura per l'orecchio, non si salva
    var lens = false
    func setLens(_ on: Bool) { if lens != on { lens = on; apply() } }
    /// 0.34.0 DAC contro DAC alla cieca: suona questo modello finche' dura la prova. Le scritte non cambiano, per non svelarlo
    var testSet: eqc_dac? = nil
    func setTest(_ i: Int?) {
        if let k = i, k >= 0, k < DACModel.all.count { var s = DACModel.all[k].set; s.on = 1; s.listen = 0; testSet = s } else { testSet = nil }
        guard let e = engine else { return }
        var s = testSet ?? lensed(dacSetting())
        eqc_set_dac(e, &s)
    }
    func lensed(_ s: eqc_dac) -> eqc_dac {
        guard lens, s.on != 0 else { return s }
        var x = s
        let m = max(x.h2, x.h3)
        if m > 0 { x.h2 = x.h2 * 5 / m; x.h3 = x.h3 * 5 / m }   // stesse proporzioni fra 2a e 3a armonica
        if x.noise_db < 0 { x.noise_db *= 0.55 }                // stesso ordine fra i DAC, ma udibile
        return x
    }

    func aiSet(_ v: [String: Double], force: Bool = false, why: String) {
        guard aiOn || force else { return }
        var changed = false
        for (k, x) in v where abs(num(k) - x) >= 0.25 { setSlider(k, x); changed = true }
        if v.keys.contains(where: { $0.hasPrefix("tim") }), !d.bool(forKey: "timOn") { d.set(true, forKey: "timOn"); checks["timOn"]?.state = .on; changed = true }
        let t = (force ? "Il Supervisore ha scelto la Palette — " : "Il Consigliere ha scelto — ") + why
        if aiLabel.stringValue != t { aiLabel.stringValue = t }
        if changed { apply(); Log.write("consigliere timbro: " + v.sorted { $0.key < $1.key }.map { String(format: "%@ %.1f", $0.key, $0.value) }.joined(separator: ", ") + " · " + why) }
    }
    private let timKeys = ["timColore", "timAttacco", "timAria", "timScena"]
    // Tipo di DAC: filtro, convertitore, difetti, noise shaping, dither, stadio d'uscita, filtro analogico | Timbro: colore, attacco, aria, scena
    private let types: [(String, [Int], [Double])] = [
        ("Decide lui (Supervisore)", [], []),   // 0.26.0 prima si chiamava Personalizzato
        ("R2R (multibit a scala, NOS)", [6, 0, 1, 0, 0, 3, 1], [0.5, 0.5, 0.0, 1.0]),
        ("Delta-sigma moderno", [0, 2, 1, 2, 0, 1, 2], [0.0, 1.0, 1.0, 0.5]),
        ("1 bit (DSD)", [5, 2, 0, 2, 1, 4, 1], [0.5, 0.0, 1.5, 1.5]),
        ("FPGA, filtro corto (tipo Mojo)", [1, 2, 0, 2, 0, 2, 2], [0.5, 1.5, 1.0, 2.0]),
        ("FPGA, filtro lungo (tipo Hugo)", [2, 2, 0, 2, 0, 1, 2], [0.3, 1.5, 1.0, 2.5])]

    // ---- 0.21.0 DAC famosi ----
    static let osTitles = ["Campioni: del modello", "Campioni ×4", "Campioni ×8", "Campioni ×16"]
    static var typeTitles: [String] { shared.types.map { $0.0 } + DACModel.all.map { $0.name } }
    /// il modello scelto (nil: personalizzato o tipo generico)
    var model: DACModel? {
        let i = d.integer(forKey: "dacType") - types.count
        return i >= 0 && i < DACModel.all.count ? DACModel.all[i] : nil
    }
    /// il modello da cui si e' partiti, se poi e' stato modificato a mano
    var baseModel: DACModel? {
        let i = d.integer(forKey: "dacBase") - 1
        return i >= 0 && i < DACModel.all.count ? DACModel.all[i] : nil
    }
    var title: String {
        if let m = model { return m.name }
        let i = d.integer(forKey: "dacType")
        return i > 0 && i < types.count ? types[i].0 : baseModel != nil ? baseModel!.name + ", modificato" : "personalizzato o scelto dal Supervisore"
    }
    /// 0 = lo sceglie il Supervisore; gli altri sono tuoi
    func choose(_ i: Int) {
        if i == 0 { onLui?("dac"); return }
        onUserTouch?("dacType"); pickType(i); pops["dacType"]?.selectItem(at: i)
    }
    var onLui: ((String) -> Void)?
    /// posto del DAC famoso in uso, anche se ha un filtro diverso dal suo (-1: nessuno)
    var modelIndex: Int {
        let t = d.integer(forKey: "dacType") - types.count, b = d.integer(forKey: "dacBase") - 1
        if t >= 0 && t < DACModel.all.count { return t }
        return d.integer(forKey: "dacType") == 0 && b >= 0 && b < DACModel.all.count ? b : -1
    }
    /// il filtro lo sceglie il Supervisore? (finche' non lo dici, segue il DAC)
    var filterAuto: Bool { Supervisor.shared.on && (d.object(forKey: "filtAuto") as? Bool ?? Supervisor.shared.active("DAC")) }
    func supModel(_ i: Int) { pickType(types.count + i); pops["dacType"]?.selectItem(at: types.count + i) }
    func supFilter(_ i: Int) { d.set(i, forKey: "dacFilter"); pops["dacFilter"]?.selectItem(at: i); resetType(); apply() }
    func chooseOs(_ i: Int) { onUserTouch?("dacOs"); d.set(i, forKey: "dacOs"); pops["dacOs"]?.selectItem(at: i); apply() }
    func chooseOn(_ on: Bool) { onUserTouch?("dacOn"); d.set(on, forKey: "dacOn"); checks["dacOn"]?.state = on ? .on : .off; apply() }
    /// 0.22.0 manopole del frontale
    func chooseSlider(_ k: String, _ v: Double) {
        onUserTouch?(k)
        if timKeys.contains(k) {
            if !d.bool(forKey: "timOn") {   // si accende solo quello che hai girato: gli altri tre partono da zero
                for o in timKeys where o != k { setSlider(o, 0) }
                d.set(true, forKey: "timOn"); checks["timOn"]?.state = .on
            }
            resetType()
        }
        if timKeys.contains(k) || k.hasPrefix("pal"), aiOn { d.set(false, forKey: "aiTimbre"); checks["aiTimbre"]?.state = .off; aiLabel.stringValue = "Hai preso tu il comando del Timbro: il Consigliere non lo tocca più." }
        if k == "tapeDrive" { let on = v > 0.05; d.set(on, forKey: "tapeOn"); checks["tapeOn"]?.state = on ? .on : .off }
        if k == "harmAmount", v > 0.05, d.integer(forKey: "harmType") == 0 { d.set(1, forKey: "harmType"); pops["harmType"]?.selectItem(at: 1) }
        setSlider(k, v)
        apply()
    }
    /// 0.23.1 filtro di ricostruzione del DAC; il resto del DAC scelto rimane (armoniche, rumore, jitter)
    func chooseFilter(_ i: Int) {
        onUserTouch?("dacFilter"); d.set(i, forKey: "dacFilter"); pops["dacFilter"]?.selectItem(at: i)
        if !d.bool(forKey: "dacOn") { d.set(true, forKey: "dacOn"); checks["dacOn"]?.state = .on }
        resetType(); apply()
    }
    /// 0 spente, 1 pari, 2 dispari, 3 miste
    func chooseHarmType(_ i: Int) {
        onUserTouch?("harmType"); d.set(i, forKey: "harmType"); pops["harmType"]?.selectItem(at: i)
        if i > 0, d.double(forKey: "harmAmount") < 0.05 { setSlider("harmAmount", 0.5) }
        apply()
    }
    func chooseTone(_ v: Double) { d.set(v, forKey: "advTone"); toneSlider?.doubleValue = v; if window != nil { toneLabel.stringValue = toneText(v) } }
    private weak var toneSlider: NSSlider?
    /// 0.21.0 Scena dalla scheda Spazio
    func chooseScene(_ v: Double) {
        onUserTouch?("timScena"); setSlider("timScena", v)
        if !d.bool(forKey: "timOn") { d.set(true, forKey: "timOn"); checks["timOn"]?.state = .on }
        apply()
    }
    /// apre la finestra direttamente su una scheda
    func open(tab: Int, beside main: NSWindow) {
        if window == nil { build(beside: main) }
        if let tv = tabView, tab >= 0, tab < tv.numberOfTabViewItems { tv.selectTabViewItem(at: tab) }
        syncType()
        window?.makeKeyAndOrderFront(nil)
        if tab == 5 { runMeter() }
    }

    var onApply: (() -> Void)?
    /// 0.18.0 frequenza attuale (per l'analizzatore) e segni «S» dove ha deciso il Supervisore
    var rateProvider: (() -> Double)?
    private(set) var meter: DACMeterView?
    private var marks: [String: NSTextField] = [:]
    private var tabOfKey: [String: NSView] = [:]
    private var tabView: NSTabView?
    private var supKeys: Set<String> = []
    func setMarks(_ keys: Set<String>) {
        syncType()
        guard keys != supKeys else { return }
        supKeys = keys
        for (k, l) in marks { l.isHidden = !keys.contains(k) }
        for it in tabView?.tabViewItems ?? [] {
            let base = (it.identifier as? String) ?? it.label
            let has = keys.contains { tabOfKey[$0] === it.view }
            it.label = has ? base + " ·S" : base
        }
    }
    /// misura il DAC in sottofondo e mostra il risultato nella scheda Misura
    func runMeter(_ done: ((eqc_dac_report) -> Void)? = nil) {
        let s = dacSetting()
        guard s.on != 0 else { meter?.off(); return }
        let fs = rateProvider?() ?? 48000
        meter?.busy()
        let f = d.integer(forKey: "dacFilter"), st = d.integer(forKey: "dacStage"), ch = d.integer(forKey: "dacChar")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var set = s, r = eqc_dac_report()
            let ok = eqc_dac_analyze(fs, &set, &r)
            DispatchQueue.main.async {
                guard let self = self else { return }
                if ok != 0 { self.meter?.show(r, filter: f, stage: st, char: ch); done?(r) } else { self.meter?.off() }
            }
        }
    }
    /// 0.17.0 hai mosso tu un controllo (chiave): il Supervisore lascia a te quello scenario
    var onUserTouch: ((String) -> Void)?
    /// 0.17.0 il Supervisore cambia dei valori: Bool = casella, Int = menu, Double = cursore
    func supSet(_ v: [String: Any]) {
        for (k, x) in v {
            if let b = x as? Bool { d.set(b, forKey: k); checks[k]?.state = b ? .on : .off }
            else if let i = x as? Int { d.set(i, forKey: k); pops[k]?.selectItem(at: i) }
            else if let f = x as? Double { setSlider(k, f) }
        }
        if v.keys.contains(where: { dacKeys.contains($0) }) { resetType(); d.set(0, forKey: "dacBase") }
        apply()
    }
    /// 0.17.0 rimette i controlli come dicono le impostazioni salvate (dopo il ritorno a come prima)
    func supRefresh() {
        for (k, b) in pops { b.selectItem(at: max(0, min(b.numberOfItems - 1, d.integer(forKey: k)))) }
        for (k, b) in checks { b.state = d.bool(forKey: k) ? .on : .off }
        syncType()
        for (k, s) in sliders { s.0.doubleValue = d.double(forKey: k); s.1.stringValue = String(format: s.3, d.double(forKey: k)) }
        apply()
    }
    func attach(_ e: OpaquePointer) {
        engine = e
        d.register(defaults: ["dacFilter": 1, "dacConv": 2, "dacAmount": 1, "dacShape": 2, "dacWorld": 1, "dacBits": 0,
                              "timColore": 1.0, "timAttacco": 0.0, "timAria": 1.0, "timScena": 1.0, "bypassMatched3": true, "dacType": 0, "dacStage": 0, "dacChar": 0,
                              "harmOrder": 3, "harmAmount": 2.0, "harmDecay": 6.0, "pulLowF": 2, "pulHighF": 4, "pulHighBw": 5.0, "pulAttenF": 1,
                              "tapeDrive": 1.5])
        if !d.bool(forKey: "pulito161") {   // 0.16.1 una volta sola: Timbro piu' pulito, niente Attacco
            d.set(true, forKey: "pulito161")
            if d.double(forKey: "timColore") > 1 { d.set(1.0, forKey: "timColore") }
            if d.double(forKey: "timAria") > 1 { d.set(1.0, forKey: "timAria") }
            d.set(0.0, forKey: "timAttacco")
        }
        apply()
    }

    private func num(_ k: String) -> Double { d.double(forKey: k) }
    private func int(_ k: String) -> Int32 { Int32(d.integer(forKey: k)) }

    /// 0.18.0 le impostazioni del DAC come le riceve il motore (anche per l'analizzatore)
    func dacSetting() -> eqc_dac {
        var s = eqc_dac()
        s.on = dacOn ? 1 : 0
        s.listen = Int32(listenSeg.selectedSegment < 0 ? 0 : listenSeg.selectedSegment)
        s.filter = int("dacFilter"); s.converter = int("dacConv")
        s.amount = amounts[max(0, min(amounts.count - 1, d.integer(forKey: "dacAmount")))]
        s.world = int("dacWorld")
        s.dither = d.bool(forKey: "dacDither") ? 1 : 0
        let b = d.integer(forKey: "dacBits")
        s.bits = Int32(b == 1 ? 16 : b == 2 ? 20 : b == 3 ? 24 : autoBits)
        s.stage = int("dacStage"); s.afilter = int("dacAfilter"); s.character = int("dacChar")
        let sh = d.integer(forKey: "dacShape"); s.shape = Int32(sh == 4 ? 5 : sh)   // la voce 4 del menu e' l'ordine 5
        if b == 4 { s.bits = 14 }
        if let m = model {   // 0.21.0 modello scelto: i suoi numeri, senza ritocchi
            let on = s.on, li = s.listen
            s = m.set; s.on = on; s.listen = li
        } else if let m = baseModel {   // modificato a mano: restano le sue armoniche, il rumore e il jitter
            s.os = m.set.os; s.h2 = m.set.h2; s.h3 = m.set.h3; s.noise_db = m.set.noise_db; s.jit_ps = m.set.jit_ps
        }
        let o = d.integer(forKey: "dacOs"); if o > 0 && s.filter != 6 { s.os = o == 1 ? 4 : o == 2 ? 8 : 16 }
        return s
    }
    var dioGrade = 0   // 0.45.0 Dioniso: 0 spento, 1..3. Non si salva
    func timbreSetting() -> eqc_timbre {
        var t = eqc_timbre()
        t.on = d.bool(forKey: "timOn") ? 1 : 0
        t.colore = num("timColore"); t.attacco = num("timAttacco"); t.aria = num("timAria"); t.scena = num("timScena")
        DioGrade.at(dioGrade)?.over(&t)   // 0.45.0
        return t
    }
    func analogSetting() -> eqc_analog {
        var a = eqc_analog()
        a.on = 1
        a.harm_type = int("harmType"); a.harm_order = int("harmOrder") + 2; a.harm_amount = num("harmAmount")
        a.harm_decay = num("harmDecay"); a.harm_band = int("harmBand")
        a.bax_bass = num("baxBass"); a.bax_treble = num("baxTreble")
        a.pul_low_f = int("pulLowF"); a.pul_low_boost = num("pulLowBoost"); a.pul_low_atten = num("pulLowAtten")
        a.pul_high_f = int("pulHighF"); a.pul_high_boost = num("pulHighBoost"); a.pul_high_bw = num("pulHighBw")
        a.pul_atten_f = int("pulAttenF"); a.pul_high_atten = num("pulHighAtten")
        a.tape_on = d.bool(forKey: "tapeOn") ? 1 : 0; a.tape_drive = num("tapeDrive"); a.tape_speed = int("tapeSpeed")
        a.palette = (num("pal0"), num("pal1"), num("pal2"), num("pal3"), num("pal4"), num("pal5"))
        DioGrade.at(dioGrade)?.over(&a)   // 0.45.0
        return a
    }
    private func apply() {
        guard let e = engine else { return }
        var s = testSet ?? lensed(dacSetting())
        eqc_set_dac(e, &s)
        var t = timbreSetting()
        eqc_set_timbre(e, &t)
        var a = analogSetting()
        eqc_set_analog(e, &a)
        eqc_set_bypass_matched(e, bypassMatchedSetting ? 1 : 0)
        onApply?()   // 0.16.3 la curva principale mostra anche la forma del DAC
        worldLabel.stringValue = "Mondo n. \(d.integer(forKey: "dacWorld"))"
    }

    /// per la scheda Analisi: le cose accese che aggiungono armoniche apposta
    func activeNames() -> [String] {
        var r: [String] = []
        if d.bool(forKey: "timOn") {
            let n = ["Colore", "Attacco", "Aria", "Scena"].enumerated().filter { num(timKeys[$0.offset]) > 0 }.map { $0.element }
            if !n.isEmpty { r.append("Timbro (" + n.joined(separator: ", ") + ")") }
        }
        let ht = d.integer(forKey: "harmType")
        if ht > 0 && num("harmAmount") > 0 { r.append("Armoniche " + ["", "pari", "dispari", "miste"][min(3, ht)]) }
        if d.bool(forKey: "tapeOn") { r.append("Nastro") }
        if dacOn {
            let st = d.integer(forKey: "dacStage")
            if let m = model, max(m.set.h2, m.set.h3) >= 0.002 { r.append("DAC " + m.name) }
            if st > 0 { r.append("stadio d'uscita " + ["", "op-amp", "transistor", "valvola", "trasformatore"][min(4, st)]) }
            if d.integer(forKey: "dacAmount") >= 2 { r.append("difetti del DAC") }
        }
        return r
    }

    /// dal timer di EQPec: bit del brano (registro di Musica, o stima dal segnale) e frequenza a cui lavora
    func source(trackBits: Int, inBits: Int, rate: Double) {
        let known = trackBits >= 16 ? trackBits : (inBits == 16 || inBits == 24 ? inBits : 0)
        let bb = known >= 24 ? 24 : known >= 20 ? 20 : known >= 16 ? 16 : 24
        let from = trackBits >= 16 ? "dal brano" : (known > 0 ? "stimati dal segnale" : "non noti")
        let txt = String(format: "Brano: %d bit (%@) · %.1f kHz", bb, from, rate / 1000)
        if srcLabel.stringValue != txt { srcLabel.stringValue = txt }
        if bb != autoBits { autoBits = bb; if d.integer(forKey: "dacBits") == 0 { apply() } }
    }

    /// ⌘D: se la finestra e' davanti la chiude, altrimenti la porta davanti (anche se era finita dietro a EQPec)
    func show(beside main: NSWindow) {
        if let w = window, w.isVisible, w.isKeyWindow { w.orderOut(nil); listenBack(); return }
        if window == nil { build(beside: main) }
        window?.makeKeyAndOrderFront(nil)
    }

    /// Diretto e Differenza sono strumenti di confronto: a finestra chiusa si torna sempre ad ascoltare il DAC
    private func listenBack() {
        if listenSeg.selectedSegment != 0 { listenSeg.selectedSegment = 0; apply() }
    }

    func windowWillClose(_ notification: Notification) { listenBack() }

    private func toneText(_ v: Double) -> String {
        v == 0 ? "Neutro (equilibrio tipico del genere)" : String(format: "%@ %+.1f: alti %+.1f dB, bassi %+.1f dB rispetto al tipico", v > 0 ? "Chiaro" : "Caldo", v, 2 * v, -v)
    }

    // ---------- costruzione ----------
    private func build(beside main: NSWindow) {
        let w: CGFloat = 580, h: CGFloat = 620   // 0.18.0 piu' larga: sei schede, anche con «·S»
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: w, height: h), styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        p.title = "DAC e Timbro"
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = false
        p.isFloatingPanel = false
        p.level = .normal
        p.delegate = self
        guard let content = p.contentView else { return }
        let tv = NSTabView(frame: NSRect(x: 8, y: 8, width: w - 16, height: h - 16))
        content.addSubview(tv)
        func tab(_ name: String) -> NSView {
            let it = NSTabViewItem(identifier: name)
            it.label = name
            tv.addTabViewItem(it)
            return it.view ?? NSView()
        }
        let tTim = tab("Timbro"), tHarm = tab("Armoniche"), tAna = tab("Analogico"), tPal = tab("Palette"), tDac = tab("DAC"), tMis = tab("Misura")
        tabView = tv
        let H = tv.contentRect.height
        let W = tv.contentRect.width
        // 0.18.0 scheda Misura: l'analizzatore del DAC
        let mv = DACMeterView(frame: NSRect(x: 0, y: 0, width: W, height: H))
        mv.measure = { [weak self] in self?.runMeter() }
        tMis.addSubview(mv); meter = mv
        // 0.18.0 segno «S» accanto ai controlli scelti dal Supervisore
        func mark(_ key: String, _ into: NSView, _ x: CGFloat, _ top: CGFloat) {
            let l = NSTextField(labelWithString: "S")
            l.font = NSFont.boldSystemFont(ofSize: 9); l.textColor = .systemBlue; l.alignment = .center
            l.toolTip = "Scelto dal Supervisore"
            l.frame = NSRect(x: x, y: H - top - 14, width: 11, height: 14)
            l.isHidden = !supKeys.contains(key)
            into.addSubview(l); marks[key] = l; tabOfKey[key] = into
        }

        // posizione dall'alto (le viste di AppKit contano dal basso)
        func place(_ v: NSView, _ into: NSView, _ x: CGFloat, _ top: CGFloat, _ width: CGFloat, _ height: CGFloat = 24) {
            v.frame = NSRect(x: x, y: H - top - height, width: width, height: height)
            into.addSubview(v)
        }
        func title(_ t: String, _ into: NSView, _ top: CGFloat) {
            let l = NSTextField(labelWithString: t)
            l.font = NSFont.boldSystemFont(ofSize: 12)
            place(l, into, 12, top, W - 24, 18)
        }
        func note(_ t: String, _ into: NSView, _ top: CGFloat, _ height: CGFloat) {
            let l = NSTextField(wrappingLabelWithString: t)
            l.font = NSFont.systemFont(ofSize: 11)
            l.textColor = .secondaryLabelColor
            place(l, into, 12, top, W - 24, height)
        }
        func pop(_ t: String, _ key: String, _ items: [String], _ into: NSView, _ top: CGFloat) {
            place(NSTextField(labelWithString: t), into, 12, top + 3, 120, 18)
            let b = NSPopUpButton(frame: .zero, pullsDown: false)
            b.addItems(withTitles: items)
            b.selectItem(at: max(0, min(items.count - 1, d.integer(forKey: key))))
            b.identifier = NSUserInterfaceItemIdentifier(key)
            b.target = self; b.action = #selector(popped(_:))
            place(b, into, 134, top, W - 146, 26)
            pops[key] = b
            mark(key, into, 0, top + 2)
        }
        func check(_ t: String, _ key: String, _ into: NSView, _ x: CGFloat, _ top: CGFloat) {
            let b = NSButton(checkboxWithTitle: t, target: self, action: #selector(checked(_:)))
            b.state = d.bool(forKey: key) ? .on : .off
            b.identifier = NSUserInterfaceItemIdentifier(key)
            place(b, into, x, top, W - x - 12, 22)
            b.sizeToFit(); b.frame.origin.y = H - top - b.frame.height - (22 - b.frame.height) / 2   // 0.18.0 larga quanto la scritta: non copre i controlli accanto
            checks[key] = b
            mark(key, into, max(0, x - 12), top + 1)
        }
        func slider(_ t: String, _ key: String, _ lo: Double, _ hi: Double, _ step: Double, _ fmt: String, _ into: NSView, _ top: CGFloat) {
            place(NSTextField(labelWithString: t), into, 12, top + 3, 120, 18)
            let s = NSSlider(value: d.double(forKey: key), minValue: lo, maxValue: hi, target: self, action: #selector(slid(_:)))
            s.isContinuous = true
            if lo < 0 { s.trackFillColor = NSColor.gray.withAlphaComponent(0.35) }   // 0.21.1 zero al centro: niente blu fino a meta' (sembrava acceso)
            s.identifier = NSUserInterfaceItemIdentifier(key)
            place(s, into, 134, top, W - 200, 24)
            let v = NSTextField(labelWithString: String(format: fmt, s.doubleValue))
            v.alignment = .right
            place(v, into, W - 62, top + 3, 50, 18)
            sliders[key] = (s, v, step, fmt)
            mark(key, into, 0, top + 2)
        }
        func button(_ t: String, _ sel: Selector, _ into: NSView, _ x: CGFloat, _ top: CGFloat, _ width: CGFloat) {
            let b = NSButton(title: t, target: self, action: sel)
            b.bezelStyle = .rounded
            place(b, into, x, top, width, 28)
        }

        // --- Timbro ---
        title("Timbro (dal Miglioratore)", tTim, 10)
        check("Timbro acceso", "timOn", tTim, 12, 34)
        slider("Colore", "timColore", 0, 4, 0.1, "%.1f", tTim, 64)
        slider("Attacco", "timAttacco", 0, 4, 0.1, "%.1f", tTim, 94)
        slider("Aria", "timAria", 0, 4, 0.1, "%.1f", tTim, 124)
        slider("Scena", "timScena", 0, 4, 0.1, "%.1f", tTim, 154)
        button("Legno su legno", #selector(legno), tTim, 134, 186, 150)
        note("Colore = seconda armonica (timbro). Attacco = colpi più netti. Aria = brillantezza sopra 7 kHz. Scena = stereo più largo e profondo.", tTim, 222, 44)
        check("Lascia decidere il Consigliere (Palette e Scena)", "aiTimbre", tTim, 12, 270)
        aiLabel.font = NSFont.systemFont(ofSize: 11); aiLabel.textColor = .systemBlue
        aiLabel.stringValue = aiOn ? "Il Consigliere sta ascoltando…" : ""
        place(aiLabel, tTim, 30, 294, W - 42, 30)
        check("Bypass allo stesso volume (anche il pulsante principale)", "bypassMatched3", tTim, 12, 330)
        title("Tono del Consigliere", tTim, 366)
        place(NSTextField(labelWithString: "Caldo"), tTim, 12, 393, 44, 18)
        let ts = NSSlider(value: d.double(forKey: "advTone"), minValue: -2, maxValue: 2, target: self, action: #selector(toned(_:)))
        toneSlider = ts
        ts.numberOfTickMarks = 9
        ts.allowsTickMarkValuesOnly = true
        place(ts, tTim, 60, 388, W - 130, 28)
        place(NSTextField(labelWithString: "Chiaro"), tTim, W - 64, 393, 52, 18)
        toneLabel.stringValue = toneText(d.double(forKey: "advTone"))
        place(toneLabel, tTim, 12, 422, W - 24, 18)
        note("Dove punta il Consigliere: verso destra più aria e brillantezza, verso sinistra più calore.", tTim, 444, 32)

        // --- Armoniche ---
        title("Generatore di armoniche", tHarm, 10)
        pop("Tipo", "harmType", ["Spente", "Pari (calde, come la valvola)", "Dispari (decise, come il transistor)", "Miste"], tHarm, 36)
        pop("Fino alla", "harmOrder", ["2ª", "3ª", "4ª", "5ª", "6ª", "7ª", "8ª", "9ª"], tHarm, 68)
        slider("Quantità", "harmAmount", 0, 4, 0.1, "%.1f", tHarm, 102)
        slider("Calo (dB/arm.)", "harmDecay", 0, 12, 0.5, "%.1f", tHarm, 132)
        pop("Dove", "harmBand", ["Tutto", "Bassi (sotto 250 Hz)", "Medi (250 Hz - 2,5 kHz)", "Alti (sopra 2,5 kHz)"], tHarm, 162)
        note("Pari = calore e corpo (ottave). Dispari = grinta e mordente. Quantità 2 = 1% sulla prima armonica, come un buon apparecchio a valvole; 4 = 4%. Calo = quanto scendono le armoniche più alte: più calo, suono più morbido. Ogni banda segue il volume della musica e non supera mai la metà della frequenza di campionamento, così non gracchia.", tHarm, 200, 110)

        // --- Analogico ---
        title("Equalizzatore stile Pultec", tAna, 6)
        pop("Bassi a", "pulLowF", ["20 Hz", "30 Hz", "60 Hz", "100 Hz"], tAna, 28)
        slider("Bassi più", "pulLowBoost", 0, 10, 0.5, "%.1f", tAna, 58)
        slider("Bassi meno", "pulLowAtten", 0, 10, 0.5, "%.1f", tAna, 84)
        pop("Alti a", "pulHighF", ["3 kHz", "4 kHz", "5 kHz", "8 kHz", "10 kHz", "12 kHz", "16 kHz"], tAna, 112)
        slider("Alti più", "pulHighBoost", 0, 10, 0.5, "%.1f", tAna, 142)
        slider("Larghezza", "pulHighBw", 0, 10, 0.5, "%.1f", tAna, 168)
        pop("Alti meno a", "pulAttenF", ["5 kHz", "10 kHz", "20 kHz"], tAna, 196)
        slider("Alti meno", "pulHighAtten", 0, 10, 0.5, "%.1f", tAna, 226)
        title("Toni Baxandall", tAna, 258)
        slider("Bassi (dB)", "baxBass", -12, 12, 0.5, "%+.1f", tAna, 280)
        slider("Alti (dB)", "baxTreble", -12, 12, 0.5, "%+.1f", tAna, 306)
        title("Nastro magnetico", tAna, 338)
        check("Nastro acceso", "tapeOn", tAna, 12, 360)
        speedSeg.selectedSegment = max(0, min(1, d.integer(forKey: "tapeSpeed")))
        speedSeg.target = self; speedSeg.action = #selector(speedPicked(_:))
        place(speedSeg, tAna, 210, 358, W - 222, 24)
        slider("Saturazione", "tapeDrive", 0, 4, 0.1, "%.1f", tAna, 388)
        note("Pultec: alza e abbassa i bassi insieme per la sua «gobba» (pieni ma puliti). Nastro: compressione morbida, bassi più rotondi, alti dolci; 15 ips più caldo, 30 ips più fedele.", tAna, 418, 46)

        // --- Palette ---
        title("Palette (nello stile del Cello Audio Palette)", tPal, 10)
        slider("22 Hz · profondità", "pal0", -12, 12, 0.5, "%+.1f", tPal, 40)
        slider("120 Hz · corpo", "pal1", -9, 9, 0.5, "%+.1f", tPal, 74)
        slider("500 Hz · calore", "pal2", -6, 6, 0.5, "%+.1f", tPal, 108)
        slider("2,5 kHz · presenza", "pal3", -6, 6, 0.5, "%+.1f", tPal, 142)
        slider("6 kHz · definizione", "pal4", -9, 9, 0.5, "%+.1f", tPal, 176)
        slider("18 kHz · aria", "pal5", -12, 12, 0.5, "%+.1f", tPal, 210)
        button("Tutto a zero", #selector(paletteFlat), tPal, 134, 246, 150)
        note("Sei controlli larghissimi e dolci, pensati per correggere il disco più che per equalizzare: tanta escursione agli estremi (profondità e aria), poca nei medi, dove l'orecchio è sensibilissimo. Un disco velato: un po' di aria (+2/+4). Un disco magro: un po' di corpo (+2). Un disco duro: definizione giù (−2). Le curve sono nello stile del Palette, non una copia: quelle originali non sono pubbliche nei dettagli.", tPal, 286, 120)

        // --- DAC ---
        title("DAC virtuale", tDac, 6)
        check("DAC acceso", "dacOn", tDac, 12, 28)
        pop("Tipo di DAC", "dacType", Self.typeTitles, tDac, 54)
        place(NSTextField(labelWithString: "Ascolto"), tDac, 12, 89, 120, 18)
        listenSeg.selectedSegment = 0
        listenSeg.target = self; listenSeg.action = #selector(listenPicked)
        place(listenSeg, tDac, 134, 86, W - 146, 24)
        pop("Filtro digitale", "dacFilter", ["Breve", "WTA 2048", "WTA 8192 (lungo)", "Sinc 8192", "Fase minima (niente pre-eco)",
                                             "Lento (alti morbidi)", "NOS (senza sovracampionamento)"], tDac, 116)
        pop("Filtro analogico", "dacAfilter", ["Nessuno", "Bessel (dolce, attacchi intatti)", "Butterworth (piatto)", "Čebyšëv (ripido)"], tDac, 146)
        pop("Stadio d'uscita", "dacStage", ["Nessuno (ideale)", "Op-amp", "Transistor classe A", "Valvola", "Trasformatore"], tDac, 176)
        pop("Carattere", "dacChar", ["Neutro", "Caldo (alti appena giù)", "Incisivo (presenza appena su)", "Morbido (alti più giù)"], tDac, 206)
        pop("Convertitore", "dacConv", ["Binario", "Segmentato", "Segmentato + DWA", "Segmentato + casuale"], tDac, 236)
        pop("Difetti", "dacAmount", ["Ideale", "Tipico", "x10", "x100 (scadente)", "x300 (rotto)"], tDac, 266)
        pop("Noise shaping", "dacShape", ["Spento", "Ordine 1", "Ordine 2", "Ordine 3", "Ordine 5 (stile pulse array)"], tDac, 296)
        pop("Bit", "dacBits", ["Automatico (dal brano)", "16 bit", "20 bit", "24 bit", "14 bit (primi Philips)"], tDac, 326)
        srcLabel.font = NSFont.systemFont(ofSize: 11)
        srcLabel.textColor = .secondaryLabelColor
        place(srcLabel, tDac, 134, 354, W - 146, 16)
        check("Dither", "dacDither", tDac, 134, 372)
        place(worldLabel, tDac, 12, 405, 110, 18)
        button("◀", #selector(prevWorld), tDac, 128, 400, 50)
        button("▶", #selector(nextWorld), tDac, 180, 400, 50)
        note("Mondo = un altro esemplare dello stesso DAC (conta con Difetti x10 o più). Filtro digitale, carattere e stadio d'uscita sono quello che distingue davvero i DAC. Il Bypass salta tutto. Con un DAC famoso, la sua distorsione, il rumore e il jitter lavorano anche se qui non hanno un menu.", tDac, 436, 46)
        // 0.16.3 luci vive: livello (colori come il Mojo), bassi che pulsano, alti che brillano
        lights.toolTip = "Livello: il colore segue il volume della musica (rosso piano → arancio → giallo → verde → azzurro → blu → viola → bianco forte). Bassi: pulsa con grancassa e basso. Alti: brilla con piatti, voci e attacchi. Spente: DAC spento o musica ferma."
        place(lights, tDac, 12, 488, W - 24, 70)

        worldLabel.stringValue = "Mondo n. \(d.integer(forKey: "dacWorld"))"
        tv.selectTabViewItem(at: max(0, min(4, d.integer(forKey: "dacTab"))))
        tv.delegate = self
        let f = main.frame
        var x = f.maxX + 8
        if let s = main.screen?.visibleFrame, x + w > s.maxX { x = s.maxX - w - 8 }
        p.setFrameTopLeftPoint(NSPoint(x: x, y: f.maxY))
        window = p
    }

    // ---------- azioni ----------
    private func key(_ v: NSView) -> String { v.identifier?.rawValue ?? "" }

    @objc private func popped(_ b: NSPopUpButton) {
        let k = key(b)
        if k == "dacType" && b.indexOfSelectedItem == 0 { onLui?("dac"); syncType(); return }
        onUserTouch?(k)
        if k == "dacType" { pickType(b.indexOfSelectedItem); return }
        d.set(b.indexOfSelectedItem, forKey: k)
        if dacKeys.contains(k) { resetType() }
        apply()
    }

    @objc private func checked(_ b: NSButton) {
        let k = key(b)
        onUserTouch?(k)
        d.set(b.state == .on, forKey: k)
        if k == "aiTimbre" { aiLabel.stringValue = b.state == .on ? "Il Consigliere sta ascoltando: sceglie fra qualche secondo." : "" }
        if dacKeys.contains(k) { resetType() }
        apply()
    }

    @objc private func slid(_ s: NSSlider) {
        let k = key(s)
        guard let (_, lab, step, fmt) = sliders[k] else { return }
        onUserTouch?(k)
        let v = (s.doubleValue / step).rounded() * step
        d.set(v, forKey: k)
        lab.stringValue = String(format: fmt, v)
        if timKeys.contains(k), !d.bool(forKey: "timOn") { d.set(true, forKey: "timOn"); checks["timOn"]?.state = .on }   // muovere un cursore accende il Timbro
        if timKeys.contains(k) { resetType() }
        if timKeys.contains(k) || k.hasPrefix("pal"), aiOn { d.set(false, forKey: "aiTimbre"); checks["aiTimbre"]?.state = .off; aiLabel.stringValue = "Hai preso tu il comando del Timbro: il Consigliere non lo tocca più." }
        if k == "tapeDrive", !d.bool(forKey: "tapeOn") { d.set(true, forKey: "tapeOn"); checks["tapeOn"]?.state = .on }
        if k == "harmAmount", d.integer(forKey: "harmType") == 0 { d.set(1, forKey: "harmType"); pops["harmType"]?.selectItem(at: 1) }
        apply()
    }

    @objc private func toned(_ s: NSSlider) {
        let v = (s.doubleValue * 2).rounded() / 2
        d.set(v, forKey: "advTone")
        toneLabel.stringValue = toneText(v)
    }

    @objc private func listenPicked() { apply() }
    @objc private func speedPicked(_ s: NSSegmentedControl) { d.set(s.selectedSegment, forKey: "tapeSpeed"); apply() }

    private func resetType() {
        if d.integer(forKey: "dacType") != 0 { d.set(0, forKey: "dacType") }
        syncType()
    }
    /// 0.26.3 «Tipo di DAC» mostra sempre il DAC che suona, anche con un filtro diverso dal suo; e la casella del Consigliere dice se serve
    func syncType() {
        let t = d.integer(forKey: "dacType"), sup = Supervisor.shared
        let show = modelIndex >= 0 ? types.count + modelIndex : (t > 0 ? t : (sup.active("DAC") ? 0 : -1))
        if let b = pops["dacType"], b.indexOfSelectedItem != show { b.selectItem(at: show) }
        if let c = checks["aiTimbre"] {
            c.isEnabled = !sup.on
            c.title = sup.on ? "Palette e Scena: ci pensa il Supervisore" : "Lascia decidere il Consigliere (Palette e Scena)"
            c.sizeToFit()
        }
    }

    private func setSlider(_ k: String, _ v: Double) {
        d.set(v, forKey: k)
        if let (s, lab, _, fmt) = sliders[k] { s.doubleValue = v; lab.stringValue = String(format: fmt, v) }
    }

    private func pickType(_ i: Int) {
        d.set(i, forKey: "dacType")
        if i >= types.count, i - types.count < DACModel.all.count {   // 0.21.0 DAC famoso: i menu mostrano le scelte piu' vicine; il Timbro resta com'e'
            let m = DACModel.all[i - types.count].set
            d.set(i - types.count + 1, forKey: "dacBase"); d.set(0, forKey: "dacOs"); pops["dacOs"]?.selectItem(at: 0)
            let am: Int = m.amount > 0 ? 1 : 0, shp: Int = m.shape == 5 ? 4 : Int(m.shape)
            var bi = 3
            if m.bits == 14 { bi = 4 } else if m.bits == 16 { bi = 1 }
            let v: [(String, Int)] = [("dacFilter", Int(m.filter)), ("dacConv", Int(m.converter)), ("dacAmount", am), ("dacShape", shp),
                                      ("dacStage", 0), ("dacAfilter", Int(m.afilter)), ("dacChar", 0), ("dacBits", bi)]
            for (k, x) in v { d.set(x, forKey: k); pops[k]?.selectItem(at: x) }
            d.set(m.dither != 0, forKey: "dacDither"); checks["dacDither"]?.state = m.dither != 0 ? .on : .off
            d.set(true, forKey: "dacOn"); checks["dacOn"]?.state = .on
            apply()
            return
        }
        d.set(0, forKey: "dacBase")
        guard i > 0 && i < types.count else { apply(); return }
        d.set(0, forKey: "dacBits"); pops["dacBits"]?.selectItem(at: 0)
        let (_, a, t) = types[i]
        let keys = ["dacFilter", "dacConv", "dacAmount", "dacShape"]
        for k in 0..<4 { d.set(a[k], forKey: keys[k]); pops[keys[k]]?.selectItem(at: a[k]) }
        d.set(a[4] != 0, forKey: "dacDither"); checks["dacDither"]?.state = a[4] != 0 ? .on : .off
        d.set(a[5], forKey: "dacStage"); pops["dacStage"]?.selectItem(at: a[5])
        d.set(a[6], forKey: "dacAfilter"); pops["dacAfilter"]?.selectItem(at: a[6])
        for k in 0..<4 { setSlider(timKeys[k], t[k]) }
        d.set(true, forKey: "dacOn"); checks["dacOn"]?.state = .on
        d.set(true, forKey: "timOn"); checks["timOn"]?.state = .on
        apply()
    }

    @objc private func legno() {
        let preset: [Double] = [1.5, 1.5, 2.0]
        resetType()
        for i in 0..<3 { setSlider(timKeys[i], preset[i]) }
        d.set(true, forKey: "timOn"); checks["timOn"]?.state = .on
        apply()
    }

    @objc private func paletteFlat() {
        for k in 0..<6 { setSlider("pal\(k)", 0) }
        apply()
    }

    @objc private func prevWorld() {
        d.set((d.integer(forKey: "dacWorld") + 97) % 99 + 1, forKey: "dacWorld")
        apply()
    }

    @objc private func nextWorld() {
        d.set(d.integer(forKey: "dacWorld") % 99 + 1, forKey: "dacWorld")
        apply()
    }
}

extension DACPanel: NSTabViewDelegate {
    func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        if let it = tabViewItem { d.set(tabView.indexOfTabViewItem(it), forKey: "dacTab") }
    }
}



/// 0.16.3 tre luci vive: livello (colore come le sfere del Mojo), bassi che pulsano, alti che brillano.
final class LiveLights: NSView {
    var level = 0.0, bass = 0.0, treble = 0.0, on = false   // 0..1
    func set(level l: Double, bass b: Double, treble t: Double, on o: Bool) {
        if abs(l - level) + abs(b - bass) + abs(t - treble) < 0.01 && o == on { return }
        level = l; bass = b; treble = t; on = o; needsDisplay = true
    }
    static func levelColor(_ x: Double) -> NSColor {
        let cols: [NSColor] = [.systemRed, .systemOrange, .systemYellow, .systemGreen, NSColor(calibratedRed: 0.35, green: 0.85, blue: 1, alpha: 1), .systemBlue, .systemPurple, .white]
        let p = max(0, min(1, x)) * Double(cols.count - 1), i = Int(p), t = CGFloat(p - Double(i))
        return i >= cols.count - 1 ? cols.last! : (cols[i].blended(withFraction: t, of: cols[i + 1]) ?? cols[i])
    }
    override func draw(_ dirtyRect: NSRect) {
        let names = ["Livello", "Bassi", "Alti"]
        let base: [NSColor] = [Self.levelColor(level), NSColor(calibratedRed: 1, green: 0.45, blue: 0.15, alpha: 1), NSColor(calibratedRed: 0.75, green: 0.9, blue: 1, alpha: 1)]
        // 0.26.4 luci accese davvero: sfera piccola, cuore quasi bianco, alone largo che cresce con la musica
        let glow = on ? [0.55 + 0.45 * level, 0.30 + 0.70 * bass, 0.30 + 0.70 * treble] : [0.0, 0.0, 0.0]
        let room = bounds.height - 16, d = min(room * 0.52, 34), cy = 16 + room / 2, col = bounds.width / 3
        for i in 0..<3 {
            let c0 = NSPoint(x: col * (CGFloat(i) + 0.5), y: cy), x = c0.x - d / 2
            let r = NSRect(x: x, y: c0.y - d / 2, width: d, height: d)
            let g = CGFloat(max(0, min(1, glow[i]))), c = base[i]
            NSGraphicsContext.saveGraphicsState()
            if on {
                let vivid = c.blended(withFraction: 0.15, of: .white) ?? c
                for (rad, al) in [(room * 0.5, 0.55 * g), (room * 0.5 * 0.72, 0.60 * g)] as [(CGFloat, CGFloat)] {
                    NSGradient(starting: vivid.withAlphaComponent(al), ending: vivid.withAlphaComponent(0))?.draw(fromCenter: c0, radius: d * 0.32, toCenter: c0, radius: max(d * 0.5, rad), options: [])
                }
                let edge = c.blended(withFraction: 0.45 * (1 - g), of: .black) ?? c
                let core = c.blended(withFraction: 0.35 + 0.60 * g, of: .white) ?? c
                NSGradient(colorsAndLocations: (core, 0), (vivid, 0.55), (edge, 1))?.draw(in: NSBezierPath(ovalIn: r), relativeCenterPosition: NSPoint(x: -0.12, y: 0.15))
            } else {
                NSGradient(starting: NSColor(calibratedWhite: 0.30, alpha: 1), ending: NSColor(calibratedWhite: 0.12, alpha: 1))?.draw(in: NSBezierPath(ovalIn: r), relativeCenterPosition: NSPoint(x: -0.3, y: 0.35))
            }
            NSGraphicsContext.restoreGraphicsState()
            let a: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 10), .foregroundColor: NSColor.secondaryLabelColor]
            let s = NSAttributedString(string: names[i], attributes: a)
            s.draw(at: NSPoint(x: x + d / 2 - s.size().width / 2, y: 0))
        }
    }
}
