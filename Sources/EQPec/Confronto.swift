// 0.48.2 Tales contro Parmenide, dal vivo: quanto cambia il suono banda per banda (misurato fra entrata e uscita),
// chi lo cambia (profilo cuffia, filtri, bande, DSP, Dioniso) e che cosa servirebbe per questo disco e questo genere.
// Si apre solo dal menu Laboratorio; misura solo mentre la finestra e' aperta.
import AppKit
import EQCore

final class ConfrontoView: FlippedView {
    struct Row { var name: String; var v: [Double] }
    var title = "", sub = ""
    var curve: [(f: Double, db: Double)] = []
    var zones: [Double] = []
    var volDb: Double?
    var rows: [Row] = []
    var advice: [String] = []
    var note = ""
    var labState = "", labLog: [String] = []   // 0.48.3
    static let zoneNames = ["Bassi", "Corpo", "Medi", "Presenza", "Attacco", "Alti", "Aria"]
    static let zoneEdges: [(Double, Double)] = [(60, 150), (150, 400), (400, 1200), (1200, 3000), (3000, 6000), (6000, 11000), (11000, 18000)]
    static let zoneCenters: [Double] = [100, 250, 700, 2000, 4000, 8000, 14000]

    override func draw(_ r: NSRect) {
        Theme.bg.setFill(); bounds.fill()
        let w = bounds.width
        Theme.draw(title, at: NSPoint(x: 20, y: 14), size: 14, color: Theme.text, weight: .medium, align: .left)
        Theme.draw(sub, at: NSPoint(x: 20, y: 34), size: 11, color: Theme.dim, align: .left)
        // grafico
        let g = NSRect(x: 60, y: 62, width: w - 90, height: 200)
        Theme.panel.setFill(); NSBezierPath(rect: g).fill()
        func x(_ f: Double) -> CGFloat { g.minX + CGFloat(log10(f / 30) / log10(18000.0 / 30)) * g.width }
        func y(_ db: Double) -> CGFloat { g.midY - CGFloat(max(-12, min(12, db)) / 12) * g.height / 2 }
        Theme.line.setStroke()
        for db in [-12.0, -6, 0, 6, 12] {
            let p = NSBezierPath(); p.move(to: NSPoint(x: g.minX, y: y(db))); p.line(to: NSPoint(x: g.maxX, y: y(db))); p.lineWidth = db == 0 ? 1.2 : 0.5; p.stroke()
            Theme.draw(String(format: "%+.0f", db).replacingOccurrences(of: "-", with: "−"), at: NSPoint(x: g.minX - 30, y: y(db) - 7), size: 10, align: .left)
        }
        for f in [100.0, 1000, 10000] {
            let p = NSBezierPath(); p.move(to: NSPoint(x: x(f), y: g.minY)); p.line(to: NSPoint(x: x(f), y: g.maxY)); p.lineWidth = 0.5; p.stroke()
            Theme.draw(f >= 1000 ? "\(Int(f / 1000))k" : "\(Int(f))", at: NSPoint(x: x(f), y: g.maxY + 3), size: 10)
        }
        for (i, e) in Self.zoneEdges.enumerated() where i < zones.count {
            let cx = (x(e.0) + x(e.1)) / 2, v = zones[i]
            let col: NSColor = v > 1.5 ? Theme.amber : v < -1.5 ? Theme.accent : Theme.dim
            Theme.draw(Self.zoneNames[i], at: NSPoint(x: cx, y: g.minY + 4), size: 10, color: Theme.dim)
            Theme.draw(String(format: "%+.1f", v).replacingOccurrences(of: "-", with: "−"), at: NSPoint(x: cx, y: g.minY + 17), size: 12, color: col, weight: .medium)
        }
        if curve.count > 1 {
            let p = NSBezierPath()
            for (i, c) in curve.enumerated() { let pt = NSPoint(x: x(c.f), y: y(c.db)); if i == 0 { p.move(to: pt) } else { p.line(to: pt) } }
            Theme.accent.setStroke(); p.lineWidth = 2; p.stroke()
        }
        Theme.draw("Tales rispetto a Parmenide (dB, misurato dal vivo)", at: NSPoint(x: g.maxX, y: 44), size: 10, align: .right)
        if let v = volDb { Theme.draw(String(format: "volume %+.1f dB", v).replacingOccurrences(of: "-", with: "−"), at: NSPoint(x: g.maxX - 8, y: g.maxY - 18), size: 11, color: abs(v) > 1 ? Theme.amber : Theme.dim, align: .right) }
        if !note.isEmpty { Theme.draw(note, at: NSPoint(x: g.midX, y: g.midY - 8), size: 13, color: Theme.text) }
        // chi aggiunge
        var yy: CGFloat = 288
        Theme.draw("CHI AGGIUNGE E CHI NO (dB, rispetto a 1 kHz)", at: NSPoint(x: 20, y: yy), size: 11, color: Theme.text, weight: .medium, align: .left)
        yy += 20
        let c0: CGFloat = 250, cw = (w - c0 - 20) / CGFloat(Self.zoneNames.count)
        for (i, n) in Self.zoneNames.enumerated() { Theme.draw(n, at: NSPoint(x: c0 + cw * (CGFloat(i) + 0.5), y: yy), size: 10) }
        yy += 16
        for row in rows {
            Theme.draw(row.name, at: NSPoint(x: 20, y: yy), size: 11, color: Theme.text, align: .left)
            for (i, v) in row.v.enumerated() where i < Self.zoneNames.count {
                let col: NSColor = v > 1 ? Theme.amber : v < -1 ? Theme.accent : Theme.dim
                Theme.draw(abs(v) < 0.25 ? "·" : String(format: "%+.1f", v).replacingOccurrences(of: "-", with: "−"), at: NSPoint(x: c0 + cw * (CGFloat(i) + 0.5), y: yy), size: 11, color: col)
            }
            yy += 17
        }
        // cosa servirebbe
        yy += 10
        Theme.draw("COSA SERVIREBBE", at: NSPoint(x: 20, y: yy), size: 11, color: Theme.text, weight: .medium, align: .left)
        yy += 20
        for a in advice {
            let s = NSAttributedString(string: "•  " + a, attributes: [.font: Theme.font(12, .regular), .foregroundColor: Theme.text])
            let rr = s.boundingRect(with: NSSize(width: w - 40, height: 80), options: [.usesLineFragmentOrigin])
            s.draw(with: NSRect(x: 20, y: yy, width: w - 40, height: rr.height + 2), options: [.usesLineFragmentOrigin])
            yy += rr.height + 6
        }
        // 0.48.3 la correzione del Laboratorio: stato e ultime scelte (i tasti sono in fondo)
        let by = bounds.height - 150
        Theme.line.setStroke(); let sep = NSBezierPath(); sep.move(to: NSPoint(x: 20, y: by - 8)); sep.line(to: NSPoint(x: w - 20, y: by - 8)); sep.lineWidth = 0.5; sep.stroke()
        Theme.draw("CORREZIONE DEL LABORATORIO (brano per brano)", at: NSPoint(x: 20, y: by), size: 11, color: Theme.text, weight: .medium, align: .left)
        let st = NSAttributedString(string: labState, attributes: [.font: Theme.font(12, .medium), .foregroundColor: labState.hasPrefix("Attiva") || labState.hasPrefix("Ferma") ? Theme.amber : Theme.dim])
        st.draw(with: NSRect(x: 20, y: by + 20, width: w - 360, height: 34), options: [.usesLineFragmentOrigin])
        var ly = by + 58
        for l in labLog.suffix(4) { Theme.draw(l, at: NSPoint(x: 20, y: ly), size: 10, color: Theme.dim, align: .left); ly += 14 }
    }
}

final class Confronto: NSObject, NSWindowDelegate {
    static let shared = Confronto()
    /// guadagno (dB) di un filtro dei tuoi o del Consigliere alla frequenza f
    static func ufDb(_ u: UserFilter, _ f: Double) -> Double {
        guard u.enabled else { return 0 }
        switch u.type {
        case 0: return Filter(type: "peaking", freq: u.freq, gain: u.gain, q: u.q).dbAt(f)
        case 1, 2:
            let A = pow(10, u.gain / 40), s = max(0.1, min(1, u.slope))
            let q = 1 / sqrt(max(0.01, (A + 1 / A) * (1 / s - 1) + 2))
            return Filter(type: u.type == 1 ? "lowshelf" : "highshelf", freq: u.freq, gain: u.gain, q: q).dbAt(f)
        case 3: let nn = Double(max(6, u.order)) / 6; return -10 * log10(1 + pow(u.freq / f, 2 * nn))
        case 4: let nn = Double(max(6, u.order)) / 6; return -10 * log10(1 + pow(f / u.freq, 2 * nn))
        default: return 0
        }
    }
    weak var app: AppController?
    private var win: NSPanel?
    private let view = ConfrontoView(frame: NSRect(x: 0, y: 0, width: 900, height: 780))
    private var timer: Timer?
    private var pIn: [Double] = [], pOut: [Double] = [], key = ""
    private static let n = 16384
    private static let centers: [Double] = (0..<28).map { 31.5 * pow(2, Double($0) / 3) }   // terzi d'ottava, 31,5 Hz .. 16 kHz

    func show(_ a: AppController) {
        app = a
        if win == nil {
            let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 900, height: 780), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            p.title = "Tales contro Parmenide · dal vivo"
            p.isReleasedWhenClosed = false; p.hidesOnDeactivate = false; p.delegate = self
            p.appearance = NSAppearance(named: .darkAqua); p.backgroundColor = Theme.bg
            view.autoresizingMask = [.width, .height]
            p.contentView = view
            for (i, t) in ["Applica", "Stop", "Annulla"].enumerated() {
                let b = NSButton(title: t, target: self, action: #selector(labButton(_:)))
                b.tag = i; b.bezelStyle = .rounded
                b.toolTip = ["Migliora il suono di ogni brano partendo da quello che manca al disco e dai tuoi gusti. Volume pari. Continua anche a finestra chiusa.",
                             "Ferma la correzione com'è adesso: resta applicata ma non cambia più da sola.",
                             "Toglie la correzione e torna esattamente come prima."][i]
                b.frame = NSRect(x: 900 - 330 + CGFloat(i) * 104, y: 780 - 150 + 16, width: 96, height: 28)
                b.autoresizingMask = [.minXMargin, .minYMargin]
                view.addSubview(b)
            }
            p.center()
            win = p
        }
        pIn = []; pOut = []
        tick()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        win?.makeKeyAndOrderFront(nil)
    }
    func windowWillClose(_ n: Notification) { timer?.invalidate(); timer = nil }

    // FFT radice 2 (ricorsione evitata): potenza per bin con finestra di Hann
    private var tw: [Double] = [], hann: [Double] = []
    private func power(_ a: [Float], _ b: [Float]) -> [Double] {
        let n = Self.n
        if hann.count != n {
            hann = (0..<n).map { 0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(n)) }
            tw = (0..<n / 2).flatMap { k -> [Double] in let t = -2 * Double.pi * Double(k) / Double(n); return [cos(t), sin(t)] }
        }
        var out = [Double](repeating: 0, count: n / 2)
        for src in [a, b] where src.count >= n {
            var re = [Double](repeating: 0, count: n), im = [Double](repeating: 0, count: n)
            var j = 0
            for i in 0..<n {   // ordine dei bit invertito
                re[j] = Double(src[i]) * hann[i]
                var m = n >> 1
                while m >= 1 && (j & m) != 0 { j ^= m; m >>= 1 }
                j |= m
            }
            var len = 2
            while len <= n {
                let half = len / 2, step = n / len
                var s = 0
                while s < n {
                    for k in 0..<half {
                        let wr = tw[2 * k * step], wi = tw[2 * k * step + 1]
                        let a1 = s + k, b1 = a1 + half
                        let tr = re[b1] * wr - im[b1] * wi, ti = re[b1] * wi + im[b1] * wr
                        re[b1] = re[a1] - tr; im[b1] = im[a1] - ti
                        re[a1] += tr; im[a1] += ti
                    }
                    s += len
                }
                len <<= 1
            }
            for k in 0..<n / 2 { out[k] += re[k] * re[k] + im[k] * im[k] }
        }
        return out
    }

    private func tick() {
        guard let a = app else { return }
        let album: String = a.lastAlbum.isEmpty ? "" : " · " + a.lastAlbum
        view.title = (a.nowPlaying.isEmpty ? "Audio dal Mac" : a.nowPlaying) + album
        let r = a.advResult
        view.sub = r.ready ? "Genere: \(r.scene)" + (r.why.isEmpty ? "" : " · " + r.why) : "Genere: sto ascoltando…"
        let song: String = a.nowPlaying
        if song != key { key = song; pIn = []; pOut = [] }   // brano nuovo: si riparte
        guard a.audio.running, a.powered else { view.note = "Tales non sta suonando"; view.curve = []; view.zones = []; view.volDb = nil; fill(a, nil); view.needsDisplay = true; return }
        if a.bypass { view.note = "Parmenide acceso: l'uscita è l'originale"; view.curve = []; view.zones = []; view.volDb = nil; fill(a, nil); view.needsDisplay = true; return }
        view.note = ""
        let st = a.audio.recentStereo(Self.n)
        let pi = power(st.inL, st.inR), po = power(st.outL, st.outR)
        let fs = max(8000, a.audio.sampleRate), binHz = fs / Double(Self.n)
        var bi: [Double] = [], bo: [Double] = []
        for c in Self.centers {
            let lo = Int(c / pow(2, 1.0 / 6) / binHz), hi = max(lo + 1, Int(c * pow(2, 1.0 / 6) / binHz))
            var si = 0.0, so = 0.0
            for k in max(1, lo)..<min(pi.count, hi) { si += pi[k]; so += po[k] }
            bi.append(si); bo.append(so)
        }
        let loud = bi.reduce(0, +) > 1e-9
        if loud {   // media che scorre (~10 s): si legge senza saltare
            if pIn.count != bi.count { pIn = bi; pOut = bo }
            else { for i in 0..<bi.count { pIn[i] += (bi[i] - pIn[i]) * 0.12; pOut[i] += (bo[i] - pOut[i]) * 0.12 } }
        }
        guard !pIn.isEmpty else { view.note = "In attesa di musica…"; fill(a, nil); view.needsDisplay = true; return }
        let tin = pIn.reduce(0, +), tout = pOut.reduce(0, +)
        let vol = 10 * log10(max(1e-30, tout) / max(1e-30, tin))
        view.volDb = vol
        var cv: [(f: Double, db: Double)] = []
        for (i, c) in Self.centers.enumerated() where pIn[i] > tin * 1e-7 { cv.append((c, 10 * log10(max(1e-30, pOut[i]) / max(1e-30, pIn[i])) - vol)) }
        view.curve = cv
        var zs: [Double] = []
        for e in ConfrontoView.zoneEdges {
            var si = 0.0, so = 0.0
            for (i, c) in Self.centers.enumerated() where c >= e.0 && c < e.1 { si += pIn[i]; so += pOut[i] }
            zs.append(si > 0 ? 10 * log10(max(1e-30, so) / si) - vol : 0)
        }
        view.zones = zs
        fill(a, zs)
        view.needsDisplay = true
    }

    /// chi aggiunge e cosa servirebbe
    private func fill(_ a: AppController, _ zs: [Double]?) {
        func uf(_ u: UserFilter, _ f: Double) -> Double { Confronto.ufDb(u, f) }
        func row(_ name: String, _ g: (Double) -> Double) -> ConfrontoView.Row? {
            let ref = g(1000)
            let v = ConfrontoView.zoneCenters.map { g($0) - ref }
            return v.contains(where: { abs($0) >= 0.25 }) ? ConfrontoView.Row(name: name, v: v) : nil
        }
        var rows: [ConfrontoView.Row] = []
        let cur = a.cur
        if !cur.profile.filters.isEmpty && !a.hpMute {
            var fl = cur.profile.filters.filter { $0.enabled }
            fl += a.profExtra
            if let r = row("Profilo cuffia «\(cur.profile.name)»", { f in fl.reduce(0.0) { $0 + $1.dbAt(f) } }) { rows.append(r) }
        }
        if let r = row("Filtri del Consigliere", { f in cur.advisor.reduce(0.0) { $0 + uf($1, f) } }) { rows.append(r) }
        if let r = row("I miei filtri", { f in cur.filters.reduce(0.0) { $0 + uf($1, f) } }) { rows.append(r) }
        let bf = Presets.bandFreqs
        if cur.gains.contains(where: { abs($0) >= 0.25 }), let r = row("Bande (Ipazia)", { f in
            guard let i = bf.indices.min(by: { abs(log(bf[$0] / f)) < abs(log(bf[$1] / f)) }), i < cur.gains.count else { return 0 }
            return cur.gains[i] }) { rows.append(r) }
        let lab = a.labChain
        if let r = row("Correzione del Laboratorio", { f in lab.reduce(0.0) { $0 + $1.dbAt(f) } }) { rows.append(r) }
        let extra = a.dioFilters + a.tirFront
        if let r = row(a.dio != nil ? "Dioniso «\(a.dio?.name ?? "")»" : "Tiranno", { f in extra.reduce(0.0) { $0 + $1.dbAt(f) } }) { rows.append(r) }
        var fr = ConfrontoView.zoneCenters + [1000], gout = [Double](repeating: 0, count: fr.count)
        eqc_group_response(a.audio.dsp, Int32(EQC_GROUP_DSP), &fr, &gout, Int32(fr.count))
        let names: [String] = a.dioDspNames + a.autoDspNames.filter { !a.dioDspNames.contains($0) }
        let dspName: String = "DSP" + (names.isEmpty ? "" : " (" + names.joined(separator: ", ") + ")")
        let g1k = gout[fr.count - 1]
        let dv = (0..<ConfrontoView.zoneCenters.count).map { gout[$0] - g1k }
        if dv.contains(where: { abs($0) >= 0.25 }) { rows.append(ConfrontoView.Row(name: dspName, v: dv)) }
        else if !names.isEmpty { rows.append(ConfrontoView.Row(name: dspName + ": sala e spazio, non cambiano l'equilibrio", v: dv)) }
        view.rows = rows

        // cosa servirebbe
        var adv: [String] = []
        let r = a.advResult
        let sc = Advisor.sceneNames.firstIndex(of: r.scene) ?? 0
        let genre: String = r.ready ? r.scene : "questa musica"
        let neutral = [6, 7, 8, 9].contains(sc)
        let tol = neutral ? 2.0 : 3.0
        func who(_ z: Int, _ up: Bool) -> String {
            let best = rows.max(by: { (up ? $0.v[z] : -$0.v[z]) < (up ? $1.v[z] : -$1.v[z]) })
            guard let b = best, up ? b.v[z] > 0.8 : b.v[z] < -0.8 else { return "" }
            return " Il più forte: " + b.name + String(format: " (%+.1f dB).", b.v[z]).replacingOccurrences(of: "-", with: "−")
        }
        if let z = zs {
            if let v = view.volDb, abs(v) >= 1 { adv.append(String(format: "Volume %+.1f dB rispetto all'originale: il confronto con Parmenide non è alla pari.", v).replacingOccurrences(of: "-", with: "−")) }
            let hi = max(z[5], z[6]), pres = max(z[3], z[4])
            if hi > tol { adv.append(String(format: "Alti +%.1f dB: per %@ sono tanti, alla lunga stancano.", hi, genre) + who(z[5] >= z[6] ? 5 : 6, true) + (a.profTreble > -6 && !cur.profile.filters.isEmpty ? " Prova a scendere con gli Alti della cuffia (Odisseo → Cuffia)." : "")) }
            if pres > tol + 1 { adv.append(String(format: "Presenza +%.1f dB: voci e strumenti molto in avanti, possono diventare duri.", pres) + who(z[3] >= z[4] ? 3 : 4, true)) }
            if z[0] < -tol { adv.append(String(format: "Bassi %.1f dB: manca corpo rispetto all'originale.", z[0]).replacingOccurrences(of: "-", with: "−") + who(0, false)) }
            if z[0] > tol + 1 { adv.append(String(format: "Bassi +%.1f dB: pieni, attento che non coprano i medi.", z[0]) + who(0, true)) }
            if z[2] < -tol { adv.append(String(format: "Medi %.1f dB: il suono si svuota al centro (voci e strumenti più lontani).", z[2]).replacingOccurrences(of: "-", with: "−")) }
            if r.ready {
                let dA = r.dev["air"] ?? 0, dB = r.dev["bass"] ?? 0
                if dA < -8 { adv.append(String(format: "Il disco ha alti scuri di suo (%.0f dB sotto il tipico per %@): è come è stato registrato, alzarli molto porta su anche il fruscio.", dA, genre).replacingOccurrences(of: "-", with: "−")) }
                if dB < -8 { adv.append(String(format: "Il disco ha pochi bassi di suo (%.0f dB sotto il tipico): non c'è niente da inventare lì.", dB).replacingOccurrences(of: "-", with: "−")) }
            }
            let room = names.contains("Ambiente") || names.contains("Riverbero")
            if room && [1, 2, 3, 4, 5].contains(sc) { adv.append("Ambiente o Riverbero su \(genre): di solito la sala c'è già nel mix, si può togliere.") }
            if room && neutral && sc != 9 { adv.append("Sala aggiunta su \(genre): se ti allontana gli strumenti, scegli dose «Poca» (freccina sul Demiurgo).") }
            if adv.isEmpty { adv.append("Equilibrio vicino all'originale (entro \(Int(tol)) dB): per \(genre) va bene così.") }
        } else {
            adv.append("Fai suonare un brano con Tales acceso: la misura parte da sola.")
        }
        view.advice = adv
        view.labState = a.labStateText
        view.labLog = a.labLogLines
    }

    // ---- 0.48.3 correzione del Laboratorio ----
    private var labTimer: Timer?
    func resume(_ a: AppController) {
        app = a
        if a.labMode != 0 { startLab() }
    }
    private func startLab() {
        labTimer?.invalidate()
        labTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.app?.labTick() }
    }
    @objc func labButton(_ b: NSButton) {
        guard let a = app else { return }
        switch b.tag {
        case 0: a.labApply(); startLab()
        case 1: a.labStop()
        default: a.labUndo(); labTimer?.invalidate(); labTimer = nil
        }
        fill(a, view.zones.isEmpty ? nil : view.zones)
        view.needsDisplay = true
    }
}

extension AppController {
    @objc func confrontoOpen() { Confronto.shared.show(self) }
}
