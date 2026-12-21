// 0.18.0 Analizzatore del DAC: segnali di prova nel solo DAC virtuale e giudizio "da audiofilo" basato sulle misure.
import AppKit
import EQCore

/// giudizio: 0 bene, 1 da tenere d'occhio, 2 esagera / male
struct Verdict { var level: Int; var text: String }

enum DACJudge {
    static func pct(_ v: Double) -> String {
        let s = v < 0.0001 ? "<0,0001" : v < 0.001 ? String(format: "%.4f", v) : v < 0.01 ? String(format: "%.3f", v) : v < 0.1 ? String(format: "%.3f", v) : String(format: "%.2f", v)
        return s.replacingOccurrences(of: ".", with: ",") + "%"
    }
    static func db(_ v: Double) -> String { (v <= -199 ? "sotto −200" : String(format: "%.0f", v).replacingOccurrences(of: "-", with: "−")) + " dB" }
    static func dbf(_ v: Double) -> String { String(format: "%+.1f", v).replacingOccurrences(of: "-", with: "−").replacingOccurrences(of: ".", with: ",") + " dB" }

    /// ogni misura con il suo giudizio. filter: filtro digitale (0..6), stage: stadio d'uscita (0..4)
    static func judge(_ r: eqc_dac_report, filter: Int, stage: Int) -> [Verdict] {
        var v: [Verdict] = []
        // armoniche
        let th = r.thd_pct, evenFirst = r.even_odd_db > 3
        if th < 0.001 { v.append(Verdict(level: 0, text: "Armoniche (THD \(pct(th))): pulito come un ottimo DAC moderno, non aggiunge niente che si senta.")) }
        else if th < 0.01 { v.append(Verdict(level: 0, text: "Armoniche (THD \(pct(th))): pulitissimo, sotto ogni soglia d'ascolto.")) }
        else if th < 0.1 { v.append(Verdict(level: 0, text: "Armoniche (THD \(pct(th))): un velo" + (evenFirst ? " di calore (prevalgono le pari, come una valvola leggera)." : ": non si sente sulla musica, forse sui toni puri."))) }
        else if th < 0.5 && evenFirst { v.append(Verdict(level: 1, text: "Armoniche (THD \(pct(th)) a −1 dBFS, pari prevalenti): calore da valvola. Su voci e archi arricchisce; con musica già densa può impastare un po'. A volume normale la musica sta più in basso e si sente meno.")) }
        else { v.append(Verdict(level: 2, text: "Armoniche (THD \(pct(th))" + (evenFirst ? "" : ", dispari prevalenti") + "): si sente, il suono si indurisce o si sporca. Abbassa lo stadio d'uscita o i difetti.")) }
        // THD+N
        let n = r.thdn_db
        let byHarm = r.thd_pct > 0.7 * r.thdn_pct && evenFirst   // quasi tutto e' la 2a armonica dello stadio, non rumore
        if byHarm && n >= -90 { v.append(Verdict(level: 1, text: "THD+N \(pct(r.thdn_pct)) (\(db(n))): quasi tutto è la seconda armonica dello stadio d'uscita, non rumore. È il prezzo del calore: scelta di gusto, non un difetto.")) }
        else { v.append(Verdict(level: n < -90 ? 0 : n < -70 ? 1 : 2, text: "THD+N \(pct(r.thdn_pct)) (\(db(n))): " + (n < -100 ? "livello da DAC di riferimento." : n < -90 ? "ottimo." : n < -70 ? "buono, ma rumore o armoniche si misurano." : "scarso: si sente su musica piano."))) }
        // intermodulazione
        let im = max(r.imd_ccif_db, r.imd_smpte_db)
        if im >= -70 && evenFirst { v.append(Verdict(level: 1, text: "Intermodulazione (CCIF \(db(r.imd_ccif_db)), SMPTE \(db(r.imd_smpte_db))): di secondo ordine, come le valvole: cade sotto i suoni veri ed è poco fastidiosa. Con piatti e archi forti un filo di spessore in più.")) }
        else { v.append(Verdict(level: im < -90 ? 0 : im < -70 ? 1 : 2, text: "Intermodulazione (CCIF \(db(r.imd_ccif_db)), SMPTE \(db(r.imd_smpte_db))): " +
            (im < -90 ? "alti puliti, niente suoni \"fantasma\"." : im < -70 ? "lieve: con piatti e archi forti un filo di durezza possibile." : "alta: alti duri, fatica d'ascolto."))) }
        // rumore e gamma dinamica
        if r.noise_dbfs <= -199 { v.append(Verdict(level: 0, text: "Rumore: nessuno (silenzio digitale perfetto). Gamma dinamica \(db(r.dyn_range_db).replacingOccurrences(of: "−", with: "")).")) }
        else {
            let dr = r.dyn_range_db
            v.append(Verdict(level: dr > 110 ? 0 : dr > 95 ? 0 : dr > 85 ? 1 : 2, text: "Rumore \(db(r.noise_dbfs))FS, gamma dinamica \(String(format: "%.0f", dr)) dB: " +
                (dr > 110 ? "silenzio nero, oltre l'udibile." : dr > 95 ? "come un buon CD: silenzio a volume normale." : dr > 85 ? "fruscio udibile a volume alto nelle pause." : "rumoroso.")))
        }
        // linearita'
        let l = r.lin_err_db.1
        v.append(Verdict(level: abs(l) < 0.5 ? 0 : abs(l) < 2 ? 1 : 2, text: "Linearità a −80 dBFS: errore \(dbf(l)) (a −60 \(dbf(r.lin_err_db.0)), a −100 \(dbf(r.lin_err_db.2))). " +
            (abs(l) < 0.5 ? "I dettagli piccoli (code dei riverberi) restano al loro posto." : "I dettagli piccoli cambiano livello: riverberi e code meno naturali.")))
        // risposta
        let r20 = r.resp_20k_db, r10 = r.resp_10k_db
        if r10 < -1 { v.append(Verdict(level: 1, text: "Risposta: \(dbf(r10)) a 10 kHz, \(dbf(r20)) a 20 kHz. Alti già in calo: morbido, un po' velato (tipico NOS o filtro lento).")) }
        else if r20 < -3 { v.append(Verdict(level: 0, text: "Risposta: piatta fino a 10 kHz, \(dbf(r20)) a 20 kHz. Alti dolci in cima, si sente poco.")) }
        else if r.resp_ripple_db > 0.5 { v.append(Verdict(level: 1, text: String(format: "Risposta: ondulazione %.1f dB fra 20 Hz e 15 kHz: carattere che colora.", r.resp_ripple_db).replacingOccurrences(of: ".", with: ","))) }
        else { v.append(Verdict(level: 0, text: "Risposta: piatta fino a 20 kHz (\(dbf(r20))). Neutro.")) }
        // impulso
        let pre = String(format: "%.2f", r.pre_ms).replacingOccurrences(of: ".", with: ","), post = String(format: "%.2f", r.post_ms).replacingOccurrences(of: ".", with: ",")
        if filter == 6 { v.append(Verdict(level: 0, text: "Impulso: NOS, il DAC non ricostruisce: niente pre-eco suo (quello che resta, \(pre) ms, è del ritorno alla frequenza del brano). Attacchi naturali, alti meno precisi.")) }
        else if filter == 4 || r.pre_db < -40 { v.append(Verdict(level: 0, text: "Impulso: pre-eco minimo (\(db(r.pre_db)) dell'energia), post-eco \(post) ms. Attacchi netti: colpi e pizzicati secchi.")) }
        else { v.append(Verdict(level: r.pre_ms > 3 ? 1 : 0, text: "Impulso: pre-eco \(pre) ms (\(db(r.pre_db)) dell'energia), simmetrico. Molto trasparente sui toni, colpi un filo meno secchi" + (r.pre_ms > 3 ? ": filtro lunghissimo." : "."))) }
        // jitter
        let j = r.jt_ps
        v.append(Verdict(level: j < 100 ? 0 : j < 500 ? 1 : 2, text: "Jitter (J-test): riga laterale \(db(r.jt_spur_db)), circa \(String(format: "%.0f", j)) ps. " +
            (j < 20 ? "Orologio pulitissimo." : j < 100 ? "Orologio buono: non si sente." : j < 500 ? "Si misura: alti un po' meno a fuoco e scena meno stabile su impianti molto risolventi." : "Alto: alti confusi, scena instabile.")))
        _ = stage
        return v
    }

    /// una frase sull'insieme
    static func overall(_ r: eqc_dac_report, filter: Int, stage: Int, char: Int) -> String {
        let warm = stage == 3 || stage == 4 || char == 1 || filter == 6 || filter == 5
        let crisp = filter == 4 || char == 2
        let clean = r.thd_pct < 0.01 && r.thdn_db < -90 && r.jt_ps < 100
        var s: String
        if clean && !warm && !crisp { s = "DAC trasparente e neutro: non mette niente di suo. Ottimo per sentire il disco com'è." }
        else if warm && r.thd_pct < 0.5 { s = "DAC caldo e rotondo: ottimo per jazz, voci e acustica; un po' lento sugli attacchi rock e meno adatto alla musica già densa." }
        else if crisp { s = "DAC incisivo e veloce: attacchi netti, ottimo per rock e percussioni; con dischi già brillanti può stancare." }
        else if r.thd_pct >= 0.5 || r.jt_ps >= 500 { s = "DAC che si sente troppo: sporca o confonde. Va bene per capire i difetti, non per ascoltare." }
        else { s = "DAC con un carattere leggero, senza difetti che si sentano." }
        return s
    }
}

/// piccolo grafico a linee: x da 0 a 1, y in dB
final class PlotView: NSView {
    var series: [([Float], NSColor)] = [] { didSet { needsDisplay = true } }
    var yMin: Double = -160, yMax: Double = 0
    var xTicks: [(Double, String)] = []
    var title = ""
    var bars = false
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.25).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
        let L: CGFloat = 34, R: CGFloat = 6, T: CGFloat = 16, B: CGFloat = 14
        let w = bounds.width - L - R, h = bounds.height - T - B
        func yy(_ v: Double) -> CGFloat { T + CGFloat((yMax - max(yMin, min(yMax, v))) / (yMax - yMin)) * h }
        let att: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 9), .foregroundColor: NSColor.secondaryLabelColor]
        (title as NSString).draw(at: NSPoint(x: L, y: 1), withAttributes: att)
        let step = (yMax - yMin) > 100 ? 40.0 : (yMax - yMin) > 40 ? 20.0 : (yMax - yMin) > 4 ? 1.0 : 0.5
        var g = (yMin / step).rounded(.up) * step
        while g <= yMax + 1e-9 {
            NSColor.white.withAlphaComponent(0.08).setFill(); NSRect(x: L, y: yy(g), width: w, height: 1).fill()
            let t = (abs(g) < 1e-9 ? "0" : String(format: step < 1 ? "%.1f" : "%.0f", g)).replacingOccurrences(of: "-", with: "−")
            (t as NSString).draw(at: NSPoint(x: 2, y: yy(g) - 6), withAttributes: att)
            g += step
        }
        for (t, s) in xTicks {
            let x = L + CGFloat(t) * w
            NSColor.white.withAlphaComponent(0.06).setFill(); NSRect(x: x, y: T, width: 1, height: h).fill()
            (s as NSString).draw(at: NSPoint(x: x - 8, y: bounds.height - 12), withAttributes: att)
        }
        for (vals, col) in series where vals.count > 1 {
            if bars {
                col.withAlphaComponent(0.8).setFill()
                let bw = max(1, w / CGFloat(vals.count))
                for (i, v) in vals.enumerated() {
                    let x = L + CGFloat(i) / CGFloat(vals.count) * w, y0 = yy(Double(v))
                    NSRect(x: x, y: y0, width: bw, height: max(0, T + h - y0)).fill()
                }
            } else {
                let p = NSBezierPath()
                for (i, v) in vals.enumerated() {
                    let pt = NSPoint(x: L + CGFloat(i) / CGFloat(vals.count - 1) * w, y: yy(Double(v)))
                    i == 0 ? p.move(to: pt) : p.line(to: pt)
                }
                p.lineWidth = 1.3; col.setStroke(); p.stroke()
            }
        }
    }
}

/// scheda «Misura» della finestra DAC e Timbro
final class DACMeterView: NSView {
    override var isFlipped: Bool { true }
    let run = NSButton(title: "Misura il DAC", target: nil, action: nil)
    let status = NSTextField(labelWithString: "Manda nel solo DAC virtuale toni, due toni, silenzio, impulso e J-test, come un banco di misura.")
    let spec = PlotView(), jt = PlotView(), imp = PlotView()
    let text = NSTextView(frame: .zero)
    let scroll = NSScrollView(frame: .zero)
    var measure: (() -> Void)?
    /// ultimo giudizio, per il Supervisore
    private(set) var last: (eqc_dac_report, [Verdict], String)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        let W = frame.width
        run.bezelStyle = .rounded; run.target = self; run.action = #selector(go)
        run.frame = NSRect(x: 8, y: 6, width: 140, height: 28); addSubview(run)
        status.font = NSFont.systemFont(ofSize: 10); status.textColor = .secondaryLabelColor
        status.lineBreakMode = .byWordWrapping; status.maximumNumberOfLines = 2
        status.frame = NSRect(x: 154, y: 6, width: W - 160, height: 28); addSubview(status)
        spec.title = "Tono 1 kHz: armoniche e rumore (dB sotto il tono)"
        spec.yMin = -160; spec.yMax = 0; spec.bars = true
        spec.xTicks = [(0, "20"), (log10(5.0) / 3, "100"), (log10(50.0) / 3, "1k"), (log10(500.0) / 3, "10k")]
        spec.frame = NSRect(x: 4, y: 40, width: W - 8, height: 110); addSubview(spec)
        jt.title = "J-test (fs/4 ±2 kHz)"
        jt.yMin = -180; jt.yMax = 0; jt.xTicks = [(0, "−2k"), (0.5, "fs/4"), (1, "+2k")]
        jt.frame = NSRect(x: 4, y: 154, width: (W - 12) / 2, height: 96); addSubview(jt)
        imp.title = "Impulso (5,8 ms)"
        imp.yMin = -0.4; imp.yMax = 1.1; imp.xTicks = [(0.5, "picco")]
        imp.frame = NSRect(x: 8 + (W - 12) / 2, y: 154, width: (W - 12) / 2, height: 96); addSubview(imp)
        text.isEditable = false; text.drawsBackground = false; text.font = NSFont.systemFont(ofSize: 11)
        text.textContainerInset = NSSize(width: 2, height: 4)
        text.isVerticallyResizable = true; text.autoresizingMask = [.width]; text.textContainer?.widthTracksTextView = true
        scroll.hasVerticalScroller = true; scroll.drawsBackground = false; scroll.borderType = .noBorder
        scroll.documentView = text
        scroll.frame = NSRect(x: 4, y: 256, width: W - 8, height: frame.height - 260); addSubview(scroll)
        text.frame = NSRect(x: 0, y: 0, width: W - 12, height: frame.height - 260)
    }
    required init?(coder: NSCoder) { nil }

    @objc private func go() { measure?() }
    func busy() { run.isEnabled = false; status.stringValue = "Misuro… (qualche secondo con i filtri lunghi)" }
    func off() { run.isEnabled = true; status.stringValue = "Il DAC è spento: accendilo nella scheda DAC per misurarlo." }

    func show(_ r: eqc_dac_report, filter: Int, stage: Int, char: Int) {
        run.isEnabled = true
        var s1 = r.spec1k; let a = withUnsafeBytes(of: &s1) { Array($0.bindMemory(to: Float.self)) }
        var s2 = r.jt; let b = withUnsafeBytes(of: &s2) { Array($0.bindMemory(to: Float.self)) }
        var s3 = r.imp; let c = withUnsafeBytes(of: &s3) { Array($0.bindMemory(to: Float.self)) }
        spec.series = [(a.map { max(-160, $0) }, NSColor.systemBlue)]
        jt.series = [(b.map { max(-180, $0) }, NSColor.systemOrange)]
        imp.series = [(c, NSColor.systemGreen)]
        let v = DACJudge.judge(r, filter: filter, stage: stage)
        let all = DACJudge.overall(r, filter: filter, stage: stage, char: char)
        last = (r, v, all)
        let out = NSMutableAttributedString()
        func add(_ t: String, _ col: NSColor, bold: Bool = false) {
            out.append(NSAttributedString(string: t, attributes: [.font: bold ? NSFont.boldSystemFont(ofSize: 11) : NSFont.systemFont(ofSize: 11), .foregroundColor: col]))
        }
        add("Giudizio: " + all + "\n\n", .labelColor, bold: true)
        for x in v {
            let mark = x.level == 0 ? "●  " : x.level == 1 ? "▲  " : "■  "
            add(mark, x.level == 0 ? .systemGreen : x.level == 1 ? .systemOrange : .systemRed, bold: true)
            add(x.text + "\n", .labelColor)
        }
        add("\nMisure del DAC virtuale, a \(Int(r.fs)) Hz. Il jitter vero del tuo impianto dipende dal DAC fisico e dall'orologio dell'uscita: questo è quello che simula EQPec (Ideale = nessuno, Tipico = 50 ps, x10… di più).", .secondaryLabelColor)
        text.textStorage?.setAttributedString(out)
        status.stringValue = "Fatto. ● bene  ▲ da tenere d'occhio  ■ esagera o male"
    }
}
