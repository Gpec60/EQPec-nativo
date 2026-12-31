// 0.50.0 Tersite: ascolta il suono del Mac (video, musica) e lo ripara mentre suona. Spento a ogni avvio.
import AppKit
import EQCore

final class Tersite: NSObject {
    static let shared = Tersite()
    weak var app: AppController?
    let page = FlippedView(frame: NSRect(x: 0, y: 0, width: 768, height: 480))
    private let modeSeg = NSSegmentedControl(labels: ["Spento", "Voce e video", "Musica"], trackingMode: .selectOne, target: nil, action: nil)
    private let hearSeg = NSSegmentedControl(labels: ["Riparato", "Com'era"], trackingMode: .selectOne, target: nil, action: nil)
    private let clipBox = NSButton(checkboxWithTitle: "Picchi tagliati", target: nil, action: nil)
    private let toneBox = NSButton(checkboxWithTitle: "Ronzio e toni fissi", target: nil, action: nil)
    private let noisePop = NSPopUpButton(frame: .zero, pullsDown: false)
    private let nowLabel = NSTextField(wrappingLabelWithString: ""), words = NSTextField(wrappingLabelWithString: "")
    private var mode = 0, seen = false, busy = false, ticks = 0
    private var recent: [Int] = [], worst = 0.0        // picchi negli ultimi 10 secondi
    private var lastTones: [Double] = [], cut: [Double] = [], misses = 0
    static let noiseDb: [Double] = [0, 6, 12, 18]

    /// acceso davvero (non mentre si ascolta com'era)
    var working: Bool { mode > 0 && hearSeg.selectedSegment == 0 }

    func build(_ a: AppController) {
        app = a
        func put(_ v: NSView, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) { v.frame = NSRect(x: x, y: y, width: w, height: h); page.addSubview(v) }
        func text(_ s: String, _ size: CGFloat, _ c: NSColor, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) {
            let l = NSTextField(wrappingLabelWithString: s); l.font = Theme.font(size, .regular); l.textColor = c; put(l, x, y, w, h)
        }
        text("Ascolta il suono del Mac e lo ripara mentre suona: video, anche da internet, e musica. A ogni avvio è spento.", 12, Theme.dim, 0, 4, 760, 18)
        modeSeg.target = self; modeSeg.action = #selector(modePicked); modeSeg.font = Theme.font(13, .regular); modeSeg.selectedSegment = 0
        modeSeg.toolTip = "Voce e video: anche il rumore di fondo. Musica: solo picchi tagliati e ronzio della corrente, così gli strumenti non si toccano."
        put(modeSeg, 0, 32, 360, 28)
        hearSeg.target = self; hearSeg.action = #selector(changed); hearSeg.font = Theme.font(13, .regular); hearSeg.selectedSegment = 0
        hearSeg.toolTip = "Passa dall'uno all'altro per sentire cosa cambia."
        put(hearSeg, 400, 32, 220, 28)
        for b in [clipBox, toneBox] { b.target = self; b.action = #selector(changed); b.font = Theme.font(13, .regular) }
        clipBox.toolTip = "Ridisegna le punte che la registrazione ha tagliato: meno gracchio sui passaggi forti."
        toneBox.toolTip = "Toglie il ronzio della corrente. In «Voce e video» anche ventole e fischi continui. Ci mette circa 15 secondi a riconoscerli."
        put(clipBox, 0, 76, 150, 22); put(toneBox, 164, 76, 180, 22)
        text("Rumore di fondo", 13, Theme.ink, 372, 78, 116, 20)
        noisePop.addItems(withTitles: ["no", "poco", "medio", "forte"]); noisePop.target = self; noisePop.action = #selector(changed)
        noisePop.font = Theme.font(12, .regular); noisePop.toolTip = "Solo per il parlato: sulla musica toglierebbe anche gli strumenti. Con «forte» la voce può diventare un po' metallica."
        put(noisePop, 490, 74, 110, 26)
        nowLabel.font = Theme.font(14, .medium); nowLabel.textColor = Theme.accent; put(nowLabel, 0, 118, 760, 44)
        text("COSA NON VA, NEGLI ULTIMI SECONDI", 11, Theme.dim, 0, 176, 400, 16)
        words.font = Theme.font(13, .regular); words.textColor = Theme.ink; put(words, 0, 198, 760, 230)
        text("Quello che la registrazione ha perso non torna del tutto: Tersite lo ricostruisce a stima. L'eco della stanza non la toglie.", 11, Theme.dim, 0, 446, 760, 18)
        words.stringValue = "Fai partire un video o un disco: dopo una decina di secondi ti dico cosa non va."
        refresh()
    }
    @objc private func modePicked() {
        mode = max(0, modeSeg.selectedSegment)
        if mode > 0 {   // le scelte consigliate; poi si cambiano a mano
            clipBox.state = .on; toneBox.state = .on; noisePop.selectItem(at: mode == 1 ? 2 : 0); hearSeg.selectedSegment = 0
        }
        cut = []; lastTones = []; misses = 0
        changed()
        app?.diaryEvent("Tersite: " + ["spento", "voce e video", "musica"][mode], who: "Tu")
    }
    @objc private func changed() { apply(); refresh() }

    /// in Musica il rumore di fondo si ferma anche se era rimasto acceso
    private var noiseNow: Double {
        guard mode == 1, let a = app, a.nowPlaying.isEmpty else { return 0 }
        return Self.noiseDb[max(0, min(3, noisePop.indexOfSelectedItem))]
    }
    func apply() {
        guard let a = app else { return }
        var f: Int32 = 0
        if working {
            if clipBox.state == .on { f |= 2 }
            if noiseNow > 0 { f |= 4 }
        }
        if mode > 0 || seen { f |= 1 }
        _ = eqc_set_tersite(a.audio.dsp, f, noiseNow)
        let list: [Double] = working && toneBox.state == .on ? cut : []
        eqc_set_tersite_tones(a.audio.dsp, list, Int32(list.count))
    }
    func shown(_ on: Bool) {
        guard seen != on else { return }
        seen = on; recent = []; worst = 0; ticks = 0
        apply(); if on { refresh() }
    }
    /// una volta al secondo, solo se la scheda si vede o Tersite e' acceso
    func tick() {
        guard let a = app, seen || mode > 0 else { return }
        var w = 0.0
        let n = Int(eqc_take_tersite(a.audio.dsp, &w))
        recent.append(n); if recent.count > 10 { recent.removeFirst() }
        if n > 0 { worst = max(worst, w) }
        if recent.reduce(0, +) == 0 { worst = 0 }
        ticks += 1
        apply()
        if ticks % 6 == 0 { analyze(a) }
        if seen { refresh() }
    }
    private func analyze(_ a: AppController) {
        guard !busy, a.audio.running, let s = a.audio.lastInput(seconds: 12) else { return }
        busy = true
        DispatchQueue.global(qos: .utility).async {
            var r = ters_report()
            let n = s.l.count
            let ok = ters_analyze(s.l, s.r, n, s.rate, &r) == 0
            DispatchQueue.main.async { self.busy = false; if ok { self.heard(r) } }
        }
    }
    private func heard(_ r: ters_report) {
        guard r.level_db > -75 else { words.stringValue = "Silenzio: fai partire un video o un disco."; return }
        let hz: [Double] = withUnsafeBytes(of: r.tone_hz) { Array($0.bindMemory(to: Double.self)) }
        let tones: [Double] = Array(hz.prefix(Int(r.tones)))
        let hum: Double = Double(r.hum)
        func mains(_ f: Double) -> Bool { hum > 0 && (1...6).contains { abs(f - hum * Double($0)) < 1.2 } }
        // un tono si toglie solo se c'era anche la volta prima: una nota tenuta non basta
        let sure = tones.filter { f in lastTones.contains { abs($0 - f) < 1 } && (mode == 1 || mains(f)) }.sorted()
        lastTones = tones
        if sure.isEmpty { misses += 1; if misses >= 3 { cut = [] } }
        else { misses = 0; if sure.count != cut.count || zip(sure, cut).contains(where: { abs($0 - $1) > 0.5 }) { cut = sure } }
        apply()

        func num(_ v: Double) -> String { String(format: "%.0f", v).replacingOccurrences(of: "-", with: "−") }
        var t: [String] = []
        if r.clips == 0 { t.append("Picchi tagliati: nessuno.") }
        else { t.append("Picchi tagliati: \(r.clips) in \(num(r.seconds)) secondi. " + (r.clips > 12 ? "È inciso o registrato troppo forte: la distorsione è già dentro." : "Pochi: forse non si sentono.")) }
        if r.lufs > -99 { t.append("Volume: \(num(r.lufs)) LUFS. " + (r.lufs > -11 ? "Molto alto e schiacciato." : r.lufs > -20 ? "Normale." : r.lufs > -28 ? "Un po' basso." : "Basso.")) }
        if hum > 0 { t.append("Ronzio della corrente a \(num(hum)) Hz.") }
        let other = tones.filter { !mains($0) }
        if mode != 2 && !other.isEmpty { t.append("Toni fissi: " + other.prefix(4).map { num($0) + " Hz" }.joined(separator: ", ") + ". Nel parlato di solito è una ventola o un fischio; nella musica sono note.") }
        let gap: Double = r.speech_db - r.noise_db
        if mode != 2 && gap > 6 && r.noise_db > -70 { t.append("Fondo: \(num(gap)) dB sotto le parti forti. " + (gap < 20 ? "Nel parlato si sente parecchio." : gap < 35 ? "Nel parlato si sente nelle pause." : "Si nota poco.")) }
        words.stringValue = t.joined(separator: "\n")
    }
    func refresh() {
        let on = mode > 0
        if modeSeg.selectedSegment != mode { modeSeg.selectedSegment = mode }
        clipBox.isEnabled = on; toneBox.isEnabled = on; hearSeg.isEnabled = on; noisePop.isEnabled = mode == 1
        if mode == 2 && noisePop.indexOfSelectedItem != 0 { noisePop.selectItem(at: 0) }
        var t = ""
        if !on { t = "Spento: ascolto soltanto, il suono non cambia." }
        else if !working { t = "Stai sentendo com'era." }
        else {
            let n = recent.reduce(0, +)
            var p: [String] = []
            if clipBox.state == .on { p.append(n > 0 ? "\(n) picchi ricostruiti in 10 secondi, il peggiore di \(String(format: "%.1f", worst).replacingOccurrences(of: ".", with: ",")) dB" : "nessun picco da ricostruire") }
            if toneBox.state == .on { p.append(cut.isEmpty ? "nessun ronzio da togliere" : "tolgo " + cut.prefix(4).map { String(format: "%.0f Hz", $0) }.joined(separator: ", ")) }
            if mode == 1 && noisePop.indexOfSelectedItem > 0 { p.append(noiseNow > 0 ? "abbasso il fondo fino a \(Int(noiseNow)) dB" : "rumore di fondo sospeso: sta suonando Musica") }
            t = p.isEmpty ? "Acceso, ma non hai scelto cosa riparare." : "Al lavoro: " + p.joined(separator: " · ") + "."
        }
        if nowLabel.stringValue != t { nowLabel.stringValue = t }
    }
}
