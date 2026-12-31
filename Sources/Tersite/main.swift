import AppKit
import AVFoundation
import TersCore

let versione = "0.1.0"
func ters_hz(_ i: Int) -> Double { ters_band_hz(Int32(i)) }

enum Tinta {
    static let fondo = NSColor(srgbRed: 0.05, green: 0.055, blue: 0.07, alpha: 1)
    static let oro = NSColor(srgbRed: 0.88, green: 0.76, blue: 0.5, alpha: 1)
    static let testo = NSColor(srgbRed: 0.92, green: 0.9, blue: 0.84, alpha: 1)
    static let grigio = NSColor(srgbRed: 0.6, green: 0.6, blue: 0.58, alpha: 1)
    static let azzurro = NSColor(srgbRed: 0.45, green: 0.72, blue: 0.95, alpha: 1)
    static let riga = NSColor(srgbRed: 0.2, green: 0.21, blue: 0.24, alpha: 1)
}

/// Le frequenze: grigio prima (o il primo file), azzurro dopo (o il secondo)
final class Grafico: NSView {
    var a: [Double] = [], b: [Double] = []
    var nomeA = "", nomeB = ""
    override var isFlipped: Bool { true }
    private func write(_ s: String, _ p: NSPoint, _ c: NSColor, center: Bool = false) {
        let at: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: c]
        let w: CGFloat = center ? (s as NSString).size(withAttributes: at).width / 2 : 0
        (s as NSString).draw(at: NSPoint(x: p.x - w, y: p.y), withAttributes: at)
    }
    override func draw(_ dirty: NSRect) {
        let g = NSRect(x: 40, y: 24, width: bounds.width - 48, height: bounds.height - 48)
        guard !a.isEmpty else {
            write("Trascina qui un video, un disco o una registrazione", NSPoint(x: bounds.midX, y: bounds.midY - 8), Tinta.grigio, center: true)
            return
        }
        let top: Double = ((a + b).max() ?? 0) + 3, span = 60.0
        for k in 0...4 {
            let y = g.minY + g.height * CGFloat(k) / 4
            Tinta.riga.setFill(); NSRect(x: g.minX, y: y, width: g.width, height: 1).fill()
            write(Parole.n(top - span * Double(k) / 4), NSPoint(x: 6, y: y - 7), Tinta.grigio)
        }
        let w = g.width / CGFloat(a.count)
        func bars(_ v: [Double], _ c: NSColor, _ dx: CGFloat, _ bw: CGFloat) {
            c.setFill()
            for i in v.indices {
                let h = g.height * CGFloat(max(0, min(1, (v[i] - top + span) / span)))
                NSRect(x: g.minX + CGFloat(i) * w + dx, y: g.maxY - h, width: bw, height: h).fill()
            }
        }
        if b.isEmpty { bars(a, Tinta.grigio, 2, w - 4) } else { bars(a, Tinta.grigio, 2, w / 2 - 2); bars(b, Tinta.azzurro, w / 2, w / 2 - 2) }
        for (i, s) in [(3, "50"), (6, "100"), (10, "250"), (13, "500"), (16, "1k"), (19, "2k"), (22, "4k"), (25, "8k"), (28, "16k")] { write(s, NSPoint(x: g.minX + (CGFloat(i) + 0.5) * w, y: g.maxY + 4), Tinta.grigio, center: true) }
        write(nomeA, NSPoint(x: g.minX, y: 4), Tinta.grigio)
        if !b.isEmpty { write(nomeB, NSPoint(x: g.midX, y: 4), Tinta.azzurro) }
    }
}

/// La finestra accetta i file trascinati
final class Fondo: NSView {
    var onFile: ((URL) -> Void)?
    override var isFlipped: Bool { true }
    override func draw(_ dirty: NSRect) { Tinta.fondo.setFill(); dirty.fill() }
    override func draggingEntered(_ s: NSDraggingInfo) -> NSDragOperation { .copy }
    override func performDragOperation(_ s: NSDraggingInfo) -> Bool {
        guard let u = s.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])?.first as? URL else { return false }
        onFile?(u); return true
    }
}

final class App: NSObject, NSApplicationDelegate, AVAudioRecorderDelegate {
    var window: NSWindow!
    let root = Fondo(frame: NSRect(x: 0, y: 0, width: 920, height: 640))
    let graph = Grafico(frame: NSRect(x: 24, y: 118, width: 872, height: 220))
    let words = NSTextView(frame: NSRect(x: 0, y: 0, width: 872, height: 162))
    let scroll = NSScrollView(frame: NSRect(x: 24, y: 346, width: 872, height: 162))
    let status = NSTextField(labelWithString: "")
    let fileLabel = NSTextField(labelWithString: "")
    let bar = NSProgressIndicator()
    let modeSeg = NSSegmentedControl(labels: ["Voce e video", "Musica", "Macchina o stanza"], trackingMode: .selectOne, target: nil, action: nil)
    let hearSeg = NSSegmentedControl(labels: ["Prima", "Dopo"], trackingMode: .selectOne, target: nil, action: nil)
    let noisePop = NSPopUpButton(frame: .zero, pullsDown: false)
    var cDeclip = NSButton(), cTones = NSButton(), cLevel = NSButton()
    var bOpen = NSButton(), bRec = NSButton(), bCompare = NSButton(), bCal = NSButton(), bFix = NSButton(), bPlay = NSButton(), bSave = NSButton()

    var first: Suono?, second: Suono?       // il file, e la sua copia riparata oppure il file di confronto
    var isRepair = false, busy = false, gainDb = 0.0
    var pA: AVAudioPlayer?, pB: AVAudioPlayer?
    var recorder: AVAudioRecorder?, recTimer: Timer?, recURL: URL?
    var temps: [URL] = []
    let store = UserDefaults.standard
    var cal: Double? { store.object(forKey: "taratura") as? Double }
    var mode: Modo { Modo(rawValue: modeSeg.selectedSegment) ?? .voce }

    func label(_ s: String, _ size: CGFloat, _ c: NSColor, _ f: NSRect, _ w: NSFont.Weight = .regular) {
        let l = NSTextField(labelWithString: s); l.font = NSFont.systemFont(ofSize: size, weight: w); l.textColor = c; l.frame = f; root.addSubview(l)
    }
    func button(_ t: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ s: Selector, _ tip: String) -> NSButton {
        let b = NSButton(title: t, target: self, action: s); b.bezelStyle = .rounded; b.toolTip = tip
        b.frame = NSRect(x: x, y: y, width: w, height: 30); root.addSubview(b); return b
    }
    func check(_ t: String, _ x: CGFloat, _ w: CGFloat, _ tip: String) -> NSButton {
        let b = NSButton(checkboxWithTitle: t, target: nil, action: nil); b.toolTip = tip
        b.frame = NSRect(x: x, y: 516, width: w, height: 24); root.addSubview(b); return b
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        window = NSWindow(contentRect: root.frame, styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "Tersite"; window.appearance = NSAppearance(named: .darkAqua); window.isReleasedWhenClosed = false
        window.contentView = root; window.center()
        root.registerForDraggedTypes([.fileURL]); root.onFile = { [weak self] u in self?.open(u) }

        label("Tersite", 30, Tinta.oro, NSRect(x: 24, y: 14, width: 150, height: 40), .light)
        label("dice in faccia cosa non va · \(versione)", 11, Tinta.grigio, NSRect(x: 26, y: 52, width: 260, height: 16))
        bOpen = button("Apri…", 300, 20, 90, #selector(openPanel), "Un video, un disco o una registrazione. L'originale non si tocca mai.")
        bRec = button("Registra", 394, 20, 100, #selector(recordPressed), "Ascolta col microfono del Mac: 20-30 secondi, fermo nello stesso punto.")
        bCompare = button("Confronta con…", 498, 20, 140, #selector(comparePanel), "Apre un secondo file e dice di quanto è cambiato, frequenza per frequenza.")
        bCal = button("Tara…", 642, 20, 80, #selector(calibrate), "Scrivi quanti dB(A) segnava un fonometro durante questa registrazione.")
        modeSeg.target = self; modeSeg.action = #selector(modeChanged); modeSeg.selectedSegment = 0
        modeSeg.frame = NSRect(x: 298, y: 56, width: 400, height: 26); root.addSubview(modeSeg)
        fileLabel.font = NSFont.systemFont(ofSize: 13, weight: .medium); fileLabel.textColor = Tinta.testo; fileLabel.lineBreakMode = .byTruncatingMiddle
        fileLabel.frame = NSRect(x: 24, y: 92, width: 872, height: 20); root.addSubview(fileLabel)
        root.addSubview(graph)
        words.font = NSFont.systemFont(ofSize: 13); words.textColor = Tinta.testo; words.isEditable = false; words.drawsBackground = false
        words.isVerticallyResizable = true; words.autoresizingMask = [.width]; words.textContainer?.widthTracksTextView = true
        scroll.documentView = words; scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true; scroll.drawsBackground = false; root.addSubview(scroll)

        cDeclip = check("Picchi tagliati", 24, 130, "Ridisegna le punte che la registrazione ha tagliato.")
        cTones = check("Ronzio e toni fissi", 160, 160, "Toglie la rete elettrica, le ventole, i fischi continui.")
        label("Rumore di fondo", 13, Tinta.testo, NSRect(x: 336, y: 519, width: 110, height: 18))
        noisePop.addItems(withTitles: ["no", "poco", "medio", "forte"]); noisePop.toolTip = "Solo per il parlato: sulla musica toglie anche gli strumenti."
        noisePop.frame = NSRect(x: 446, y: 514, width: 100, height: 26); root.addSubview(noisePop)
        cLevel = check("Volume giusto", 566, 130, "Porta il volume a un livello da video (−16 LUFS), senza distorcere.")

        bFix = button("Ripara", 24, 554, 110, #selector(repair), "Prepara una copia riparata. Poi ascolta Prima e Dopo.")
        bPlay = button("Ascolta", 150, 554, 110, #selector(playPressed), "Ascolta e ferma. Prima e Dopo hanno lo stesso volume, così il confronto è onesto.")
        hearSeg.target = self; hearSeg.action = #selector(hearChanged); hearSeg.selectedSegment = 0
        hearSeg.frame = NSRect(x: 270, y: 556, width: 160, height: 26); root.addSubview(hearSeg)
        bSave = button("Salva copia…", 446, 554, 130, #selector(save), "Salva un file nuovo: wav, oppure il video con l'audio riparato.")
        bar.style = .bar; bar.isIndeterminate = false; bar.minValue = 0; bar.maxValue = 1; bar.isHidden = true
        bar.frame = NSRect(x: 596, y: 560, width: 300, height: 18); root.addSubview(bar)
        status.font = NSFont.systemFont(ofSize: 12); status.textColor = Tinta.grigio; status.lineBreakMode = .byTruncatingTail
        status.frame = NSRect(x: 24, y: 600, width: 872, height: 18); root.addSubview(status)

        menu()
        defaults(); refresh()
        window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
        // prova su GitHub:  Tersite --foto cartella file
        let arg = CommandLine.arguments
        if arg.count >= 4 && arg[1] == "--foto" { photo(arg[2], arg[3]) }
    }
    func photo(_ dir: String, _ file: String) {
        func shot(_ n: String) {
            guard let r = root.bitmapImageRepForCachingDisplay(in: root.bounds) else { return }
            root.cacheDisplay(in: root.bounds, to: r)
            try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent(n))
        }
        shot("1-vuota.png"); open(URL(fileURLWithPath: file))
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
            shot("2-aperta.png"); self.repair()
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) {
                shot("3-riparata.png")
                if let s = self.second { try? s.writeWav(URL(fileURLWithPath: dir).appendingPathComponent("riparato.wav")) }
                self.modeSeg.selectedSegment = 2; self.modeChanged(); shot("4-macchina.png")
                NSApp.terminate(nil)
            }
        }
    }
    func menu() {
        let m = NSMenu(), a = NSMenuItem(), sub = NSMenu(), e = NSMenuItem(), ed = NSMenu(title: "Modifica")
        sub.addItem(withTitle: "Apri…", action: #selector(openPanel), keyEquivalent: "o").target = self
        sub.addItem(NSMenuItem.separator())
        sub.addItem(withTitle: "Esci da Tersite", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        ed.addItem(withTitle: "Copia", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        ed.addItem(withTitle: "Incolla", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        ed.addItem(withTitle: "Seleziona tutto", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        a.submenu = sub; e.submenu = ed; m.addItem(a); m.addItem(e); NSApp.mainMenu = m
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ n: Notification) { recorder?.stop(); stop(); for u in temps { try? FileManager.default.removeItem(at: u) } }
    func application(_ s: NSApplication, open urls: [URL]) { if let u = urls.first { DispatchQueue.main.async { self.open(u) } } }

    // MARK: aprire

    @objc func openPanel() { if let u = pick("Scegli un video, un disco o una registrazione") { open(u) } }
    @objc func comparePanel() {
        guard first != nil, let u = pick("Scegli il secondo file, quello di dopo") else { return }
        load(u) { s in self.second = s; self.isRepair = false; self.stop() }
    }
    func pick(_ t: String) -> URL? {
        let p = NSOpenPanel(); p.message = t; p.allowsMultipleSelection = false; p.canChooseDirectories = false
        return p.runModal() == .OK ? p.url : nil
    }
    func open(_ u: URL) {
        load(u) { s in
            self.stop(); self.first = s; self.second = nil; self.isRepair = false
            if self.mode != .rumore { self.modeSeg.selectedSegment = s.hasVideo ? 0 : self.modeSeg.selectedSegment }
            self.defaults()
        }
    }
    func load(_ u: URL, _ done: @escaping (Suono) -> Void) {
        guard !busy, recorder == nil else { return }
        begin("Leggo e ascolto «\(u.lastPathComponent)»…", spin: true)
        DispatchQueue.global(qos: .userInitiated).async {
            let res = Result { try Suono.load(u) }
            DispatchQueue.main.async {
                self.end()
                switch res {
                case .success(let s): done(s); self.status.stringValue = ""; self.refresh()
                case .failure(let e): self.status.stringValue = e.localizedDescription; self.refresh()
                }
            }
        }
    }
    func begin(_ t: String, spin: Bool) {
        busy = true; status.stringValue = t; bar.isHidden = false; bar.isIndeterminate = spin; bar.doubleValue = 0
        if spin { bar.startAnimation(nil) }
        refresh()
    }
    func end() { busy = false; bar.stopAnimation(nil); bar.isHidden = true }

    // MARK: microfono

    @objc func recordPressed() {
        if let r = recorder { r.stop(); return }
        guard !busy else { return }
        AVCaptureDevice.requestAccess(for: .audio) { ok in
            DispatchQueue.main.async {
                if ok { self.startRecording() }
                else { self.status.stringValue = "Il microfono non è permesso. Preferenze di Sistema → Sicurezza e Privacy → Privacy → Microfono: spunta Tersite." }
            }
        }
    }
    func startRecording() {
        guard recorder == nil else { return }
        stop()
        let f = DateFormatter(); f.dateFormat = "HH.mm.ss"
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("Registrazione \(f.string(from: Date())).wav")
        let set: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 1,
                                  AVLinearPCMBitDepthKey: 24, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false]
        do {
            let r = try AVAudioRecorder(url: u, settings: set)
            r.delegate = self; r.isMeteringEnabled = true
            guard r.record(forDuration: 120) else { throw Guaio("Il microfono non parte.") }
            recorder = r; recURL = u; temps.append(u)
            let mic: String = AVCaptureDevice.default(for: .audio)?.localizedName ?? "microfono"
            recTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
                guard let self = self, let r = self.recorder, r.isRecording else { return }
                r.updateMeters()
                let p = Double(r.peakPower(forChannel: 0))
                let loud: String = p > -1 ? " · TROPPO FORTE, allontanati" : ""
                self.status.stringValue = "Ascolto da «\(mic)»: \(Int(r.currentTime)) s · picco \(Parole.n(p)) dB\(loud) · premi Ferma quando basta (almeno 10 s)"
            }
            refresh()
        } catch { status.stringValue = error.localizedDescription }
    }
    func audioRecorderDidFinishRecording(_ r: AVAudioRecorder, successfully ok: Bool) {
        DispatchQueue.main.async {
            self.recTimer?.invalidate(); self.recTimer = nil; self.recorder = nil
            guard ok, let u = self.recURL else { self.status.stringValue = "Registrazione non riuscita."; self.refresh(); return }
            self.open(u)
        }
    }
    @objc func calibrate() {
        guard let s = first else { return }
        let a = NSAlert(); a.messageText = "Quanti dB(A) segnava il fonometro?"
        a.informativeText = "Il valore medio letto mentre facevi questa registrazione, nello stesso punto. Vale finché usi lo stesso microfono con lo stesso volume d'ingresso."
        let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 120, height: 24)); f.placeholderString = "per esempio 86"; a.accessoryView = f
        a.addButton(withTitle: "Tara"); a.addButton(withTitle: "Annulla"); a.addButton(withTitle: "Togli la taratura")
        a.window.initialFirstResponder = f
        let r = a.runModal()
        if r == .alertThirdButtonReturn { store.removeObject(forKey: "taratura") }
        else if r == .alertFirstButtonReturn {
            guard let v = Double(f.stringValue.replacingOccurrences(of: ",", with: ".")), v > 20, v < 150 else { status.stringValue = "Scrivi un numero fra 20 e 150."; return }
            store.set(v - s.report.level_a_db, forKey: "taratura")
        }
        refresh()
    }

    // MARK: riparare

    @objc func modeChanged() { defaults(); refresh() }
    /// le scelte consigliate per il tipo di suono
    func defaults() {
        let r = first?.report ?? ters_report()
        cDeclip.state = r.clips > 0 && mode != .rumore ? .on : .off
        cTones.state = mode == .voce && r.tones > 0 ? .on : .off
        cLevel.state = mode == .voce && r.lufs > -70 && (r.lufs < -19 || r.lufs > -13) ? .on : .off
        noisePop.selectItem(at: mode == .voce && r.noise_db > -65 && r.speech_db - r.noise_db < 35 ? 2 : 0)
    }
    @objc func repair() {
        guard !busy, let s = first else { return }
        var o = ters_opts()
        o.declip = cDeclip.state == .on ? 1 : 0; o.tones = cTones.state == .on ? 1 : 0
        o.noise = Int32(noisePop.indexOfSelectedItem); o.level = cLevel.state == .on ? 1 : 0
        guard o.declip + o.tones + o.noise + o.level > 0 else { status.stringValue = "Scegli prima cosa riparare."; return }
        stop(); begin("Riparo…", spin: false)
        DispatchQueue.global(qos: .userInitiated).async {
            let res = s.repaired(o) { v in DispatchQueue.main.async { self.bar.doubleValue = v } }
            DispatchQueue.main.async {
                self.end(); self.second = res.0; self.gainDb = res.1; self.isRepair = true
                self.hearSeg.selectedSegment = 1
                self.status.stringValue = "Fatto. Premi Ascolta e passa da Prima a Dopo." + (abs(res.1) > 0.3 ? " Volume cambiato di \(Parole.n(res.1, 1)) dB." : "")
                self.refresh()
            }
        }
    }

    // MARK: ascoltare

    func player(_ s: Suono) throws -> AVAudioPlayer {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("tersite-\(UUID().uuidString).wav")
        try s.writeWav(u); temps.append(u)
        let p = try AVAudioPlayer(contentsOf: u); p.prepareToPlay(); return p
    }
    @objc func playPressed() {
        if let a = pA, a.isPlaying { a.pause(); pB?.pause(); refresh(); return }
        guard let s = first else { return }
        do {
            if pA == nil { pA = try player(s); if let t = second { pB = try player(t) } }
            guard let a = pA else { return }
            hearChanged()
            let at = a.deviceCurrentTime + 0.15
            if let b = pB { b.currentTime = min(a.currentTime, b.duration); b.play(atTime: at) }
            a.play(atTime: at)
        } catch { status.stringValue = "Non riesco a suonarlo: \(error.localizedDescription)" }
        refresh()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.refresh() }
    }
    /// Prima e Dopo suonano insieme, uno muto: si passa dall'uno all'altro senza stacchi, allo stesso volume percepito
    @objc func hearChanged() {
        var va: Float = 1, vb: Float = 1
        if isRepair, let x = first?.report, let y = second?.report, x.lufs > -70, y.lufs > -70 {
            let d = y.lufs - x.lufs
            if d > 0 { vb = Float(pow(10, -d / 20)) } else { va = Float(pow(10, d / 20)) }
        }
        let after = hearSeg.selectedSegment == 1 && pB != nil
        pA?.volume = after ? 0 : va; pB?.volume = after ? vb : 0
    }
    func stop() { pA?.stop(); pB?.stop(); pA = nil; pB = nil }

    // MARK: salvare

    @objc func save() {
        guard !busy, isRepair, let s = second else { return }
        let p = NSSavePanel(), base = (s.name as NSString).deletingPathExtension, ext = s.hasVideo ? "mov" : "wav"
        p.nameFieldStringValue = "\(base) riparato.\(ext)"
        guard p.runModal() == .OK, var u = p.url else { return }
        if u.pathExtension.lowercased() != ext { u = u.appendingPathExtension(ext) }
        if let o = s.url, o.standardizedFileURL == u.standardizedFileURL { status.stringValue = "L'originale non si tocca: scegli un altro nome."; return }
        begin("Salvo…", spin: true)
        let done: (Error?) -> Void = { e in
            self.end(); self.status.stringValue = e == nil ? "Salvato: \(u.lastPathComponent)" : "Non salvato: \(e!.localizedDescription)"; self.refresh()
        }
        DispatchQueue.global(qos: .userInitiated).async {
            if s.hasVideo { s.writeVideo(u) { e in DispatchQueue.main.async { done(e) } } }
            else { let r = Result { try s.writeWav(u) }; var err: Error?; if case .failure(let e) = r { err = e }; let e2 = err; DispatchQueue.main.async { done(e2) } }
        }
    }

    // MARK: mostrare

    func refresh() {
        let has = first != nil, rec = recorder != nil, free = !busy && !rec
        bOpen.isEnabled = free; bRec.isEnabled = !busy; bRec.title = rec ? "Ferma" : "Registra"
        bCompare.isEnabled = free && has; bCal.isEnabled = free && has && mode == .rumore
        bFix.isEnabled = free && has && mode != .rumore; bPlay.isEnabled = free && has; bSave.isEnabled = free && isRepair
        bPlay.title = pA?.isPlaying == true ? "Pausa" : "Ascolta"
        hearSeg.setEnabled(second != nil, forSegment: 1); if second == nil { hearSeg.selectedSegment = 0 }
        for c in [cDeclip, cTones, cLevel] { c.isEnabled = free && has && mode != .rumore }
        noisePop.isEnabled = free && has && mode == .voce; if mode != .voce { noisePop.selectItem(at: 0) }
        guard let s = first else {
            words.string = "Apri un file o trascinalo qui: ti dico cosa non va e, se si può, lo riparo su una copia.\nPer una macchina o una stanza: scegli «Macchina o stanza», premi Registra per 20-30 secondi, poi rifallo dopo il rimedio e confronta."
            return
        }
        fileLabel.stringValue = "\(s.name) · \(Int(s.report.seconds / 60)) min \(Int(s.report.seconds) % 60) s · \(Parole.n(s.rate / 1000, 1)) kHz"
        graph.a = mode == .rumore ? s.bandsA : s.bands; graph.nomeA = isRepair ? "Prima" : s.name
        graph.b = second.map { mode == .rumore ? $0.bandsA : $0.bands } ?? []; graph.nomeB = isRepair ? "Dopo" : (second?.name ?? "")
        graph.needsDisplay = true
        var t = Parole.verdict(s, mode, cal: cal)
        if let b = second { if isRepair { t += ["DOPO"] + Parole.verdict(b, mode, cal: cal) } else { t = Parole.compare(s, b) + t } }
        words.string = t.joined(separator: "\n")
        words.scroll(NSPoint.zero)
    }
}

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
