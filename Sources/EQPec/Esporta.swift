// 0.37.0 il tuo suono per il DAC vero: cuffia, bande, punti e filtri tuoi in un file per CamillaDSP (Raspberry Pi, moOde).
// Restano fuori i filtri del Consigliere (cambiano a ogni brano) e i sapori: quelli li sa fare solo EQPec.
import AppKit
import EQCore

extension AppController {
    /// la correzione della cuffia come suona davvero (quanto vale il profilo, piu' aria)
    func phonesNow(_ s: Setup) -> [Filter] {
        let pa = max(0, min(1, s.dsp.profAmount))
        var f = s.profile.filters.filter { $0.enabled }.map { (g: Filter) -> Filter in var x = g; x.gain *= pa; return x }
        if airHP { for i in f.indices where f[i].type == "peaking" && f[i].gain < 0 && f[i].freq >= 2500 && f[i].freq <= 9500 { f[i].gain *= 0.35 } }
        return f
    }
    func camillaText(_ s: Setup) -> String {
        var names: [String] = [], body: [String] = []
        func num(_ v: Double) -> String { String(format: "%.4f", locale: Locale(identifier: "en_US_POSIX"), v) }
        func biquad(_ n: String, _ t: String, _ f: Double, _ g: Double?, _ q: Double) {
            names.append(n)
            body += ["  \(n):", "    type: Biquad", "    parameters:", "      type: \(t)", "      freq: \(num(f))", "      q: \(num(q))"]
            if let g = g { body.append("      gain: \(num(g))") }
        }
        func kind(_ t: String) -> String { t == "lowshelf" ? "Lowshelf" : t == "highshelf" ? "Highshelf" : "Peaking" }
        for (i, f) in phonesNow(s).enumerated() where abs(f.gain) > 0.01 { biquad("cuffia_\(i + 1)", kind(f.type), f.freq, f.gain, f.q) }
        let bf = DSPData.bandFreqs(s.dsp.barkOn), gf = graphicFilters()
        var qs = [Double](repeating: 1, count: 31)
        eqc_graphic_qs(audio.dsp, &qs)
        for i in 0..<31 where abs(gf[i]) > 0.01 { biquad("banda_\(i + 1)", "Peaking", bf[i], gf[i], qs[i]) }
        for (i, p) in s.points.enumerated() where !p.isFlat { let f = p.filter; biquad("punto_\(i + 1)", kind(f.type), f.freq, f.gain, f.q) }
        for (i, u) in s.filters.enumerated() where u.enabled {
            let n = "filtro_\(i + 1)"
            if u.isPass && u.order > 12 {
                names.append(n)
                let t: String = u.type == 3 ? "ButterworthHighpass" : "ButterworthLowpass"
                body += ["  \(n):", "    type: BiquadCombo", "    parameters:", "      type: \(t)", "      freq: \(num(u.freq))", "      order: \(u.order / 6)"]
            } else if u.isPass { biquad(n, u.type == 3 ? "Highpass" : "Lowpass", u.freq, nil, u.q) }
            else if u.type == 5 { biquad(n, "Notch", u.freq, nil, u.q) }
            else if abs(u.gain) > 0.01 {
                let a: Double = pow(10, u.gain / 40), sl: Double = max(0.1, min(1, u.slope))
                let q: Double = u.isShelf ? 1 / ((a + 1 / a) * (1 / sl - 1) + 2).squareRoot() : u.q
                biquad(n, u.type == 1 ? "Lowshelf" : u.type == 2 ? "Highshelf" : "Peaking", u.freq, u.gain, q)
            }
        }
        // il DAC vero non ha il nostro limitatore: si abbassa di quanto la curva sale, cosi' non puo' distorcere
        var top = 0.0
        if let e = eqc_create(44100) {
            defer { eqc_destroy(e) }
            eqc_set_graphic_q(e, s.bandQ); eqc_set_graphic(e, s.gains)
            var c = Array((phonesNow(s) + s.points.filter { !$0.isFlat }.map { $0.filter }).prefix(Int(EQC_MAX_PARAM))).map { $0.c }
            eqc_set_param(e, &c, Int32(c.count), 0)
            var u = s.filters.map { $0.c }
            eqc_set_user(e, &u, Int32(u.count))
            let fr: [Double] = (0..<600).map { 20 * pow(1000, Double($0) / 599) }
            var o = [Double](repeating: 0, count: 600)
            eqc_response(e, fr, &o, 600)
            top = max(0, o.max() ?? 0)
        }
        let gain = -(top + 0.5)
        let title: String = s.name.isEmpty ? "senza nome" : s.name
        var out: [String] = ["# Il suono di EQPec «\(title)» per CamillaDSP",
                   "# I dispositivi (devices) sono un esempio: moOde li mette da solo, altrimenti vanno scritti quelli del tuo Raspberry.",
                   "devices:", "  samplerate: 44100", "  chunksize: 1024",
                   "  capture:", "    type: Alsa", "    channels: 2", "    device: \"hw:Loopback,1\"", "    format: S32_LE",
                   "  playback:", "    type: Alsa", "    channels: 2", "    device: \"hw:0\"", "    format: S32_LE",
                   "filters:", "  volume_sicuro:", "    type: Gain", "    parameters:", "      gain: \(num(gain))", "      inverted: false"]
        out += body
        out += ["pipeline:", "  - type: Filter", "    channels: [0, 1]", "    names:", "      - volume_sicuro"]
        out += names.map { "      - " + $0 }
        return out.joined(separator: "\n") + "\n"
    }
    @objc func exportCamilla() {
        let p = NSSavePanel()
        p.allowedFileTypes = ["yml"]
        p.nameFieldStringValue = (cur.name.isEmpty ? "EQPec" : Self.safeName(cur.name)) + ".yml"
        p.message = "Cuffia, bande, punti e filtri tuoi. I sapori e i filtri automatici restano in EQPec."
        guard p.runModal() == .OK, let u = p.url else { return }
        do { try camillaText(cur).write(to: u, atomically: true, encoding: .utf8); flash("Esportato per il DAC vero: \(u.lastPathComponent)") }
        catch { flash("Non riesco a esportare.") }
    }
}
