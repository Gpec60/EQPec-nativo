import AppKit
import AVFoundation
import CoreAudio
import EQCore

let appVersion = "0.1.7"

final class AppController: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    let audio = AudioEngine()
    let catalog = HeadphoneCatalog()
    var window: NSWindow!
    var watcher: SystemWatcher?
    let d = UserDefaults.standard

    // stato
    var gains = [Double](repeating: 0, count: 31)
    var level = 0.0
    var eqOn = true
    var profile = Profile.none
    var outputUID: String?
    var knownOutputs = Set<String>()
    var quitting = false
    var lastCallbacks: UInt = 0
    var silentTicks = 0
    var errorText: String?
    var restartPending = false

    // viste
    let graph = GraphView()
    let sliders = SlidersView()
    let dial = DialView()
    let power = PowerButton()
    let inputName = label("BlackHole", 13, Theme.text)
    let outputPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    let latencyLabel = label("", 12, Theme.accent, align: .right)
    let presetPopup = NSPopUpButton(frame: .zero, pullsDown: true)
    let search = NSSearchField()
    let statusDot = label("●", 10, Theme.amber)
    let statusLabel = label("Avvio…", 11)
    let latencyPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    let bandsPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    let qPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    static let qChoices: [(String, Double)] = [("Q 0.7 · molto largo", 0.7), ("Q 1.0 · largo", 1.0), ("Q 1.4 · medio", 1.4),
                                               ("Q 2.0", 2.0), ("Q 3.0 · stretto", 3.0), ("Q 4.3 · una banda", 4.3)]
    let volSlider = NSSlider(value: 1, minValue: 0, maxValue: 1, target: nil, action: nil)
    let volLabel = label("", 10, Theme.dim, align: .right)
    /// volume originale delle uscite (per rimetterlo quando EQPec si chiude)
    var originalVolumes: [String: Float] = [:]
    var searchResults: [HeadphoneCatalog.Entry] = []

    static let latencyChoices: [(String, UInt32)] = [("Basso", 128), ("Normale", 256), ("Sicuro", 512)]

    // MARK: avvio

    func applicationDidFinishLaunching(_ n: Notification) {
        loadState()
        buildMenu()
        buildWindow()
        refreshDSP()
        audio.onRestartNeeded = { [weak self] in self?.scheduleRestart() }
        watcher = SystemWatcher(devicesChanged: { [weak self] in self?.devicesChanged() },
                                defaultOutputChanged: { [weak self] in self?.defaultOutputChanged() })
        knownOutputs = Set(AudioDevice.all().filter { $0.isRealOutput }.map { $0.uid })
        if outputUID == nil {
            // prima volta: l'uscita attuale del Mac (se non e' gia' BlackHole)
            let cur = AudioDevice.defaultOutput()
            outputUID = AudioDevice.all().first { $0.id == cur && $0.isRealOutput }?.uid
        }
        let sig = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        sig.setEventHandler { [weak self] in self?.shutdown(); exit(0) }
        sig.resume()
        signal(SIGTERM, SIG_IGN)
        signalSource = sig
        Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.tick() }
        askMicrophoneThenStart()
    }
    var signalSource: DispatchSourceSignal?

    func askMicrophoneThenStart() {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: startAudio()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { _ in DispatchQueue.main.async { self.startAudio() } }
        default:
            errorText = "Consenti il microfono: Preferenze di Sistema › Sicurezza e Privacy › Privacy › Microfono › EQPec"
            startAudio()
        }
    }

    func startAudio() {
        Log.write("EQPec \(appVersion), macOS \(ProcessInfo.processInfo.operatingSystemVersionString), microfono \(AVCaptureDevice.authorizationStatus(for: .audio).rawValue), uscite: \(AudioDevice.all().map { "\($0.name)[\($0.inputs)/\($0.outputs)]" })")
        audio.bufferFrames = Self.latencyChoices[min(2, max(0, d.integer(forKey: "latency")))].1
        if let err = audio.start(outputUID: outputUID) {
            errorText = err
            Log.write("errore: \(err)")
        } else {
            if errorText?.hasPrefix("Consenti") != true { errorText = nil }
            outputUID = audio.output?.uid
            d.set(outputUID, forKey: "outputUID")
            applyOutputVolume()
            outputChanged()
        }
        inputName.stringValue = audio.input?.name ?? "BlackHole"
        refreshOutputs()
        refreshDSP()
        tick()
    }

    /// Il volume si regola sull'uscita vera (Auricolari, DAC...), perche' con BlackHole
    /// scelto il Mac non lo mostra. Il volume del Mac (BlackHole) resta come secondo comando.
    func applyOutputVolume() {
        guard let out = audio.output else { return }
        if originalVolumes[out.uid] == nil, let v = out.hwVolume {
            originalVolumes[out.uid] = v
            var saved = d.dictionary(forKey: "originalVolumes") as? [String: Float] ?? [:]
            if saved[out.uid] == nil { saved[out.uid] = v; d.set(saved, forKey: "originalVolumes") }
        }
        let want = Float(d.object(forKey: "vol_" + out.uid) as? Double ?? 1.0)
        let ok = out.setHwVolume(want)
        volSlider.isEnabled = ok
        volSlider.doubleValue = Double(ok ? want : 1)
        if let real = out.hwVolume, ok { Log.write("volume letto dopo: \(real)") }
        volLabel.stringValue = ok ? "\(Int((want * 100).rounded()))%" : "fisso"
        Log.write("volume uscita \(out.name): prima \(originalVolumes[out.uid] ?? -1), ora \(want) (\(ok ? "ok" : "non regolabile"))")
        // BlackHole sempre al massimo? No: lasciamo i tasti del Mac all'utente, ma lo avvisiamo se e' basso.
    }

    @objc func volumeMoved(_ s: NSSlider) {
        guard let out = audio.output else { return }
        let v = Float(s.doubleValue)
        out.setHwVolume(v)
        d.set(Double(v), forKey: "vol_" + out.uid)
        volLabel.stringValue = "\(Int((v * 100).rounded()))%"
    }

    func scheduleRestart() {
        guard !restartPending, !quitting else { return }
        restartPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            self.restartPending = false
            if !self.quitting { self.startAudio() }
        }
    }

    func shutdown() {
        guard !quitting else { return }
        quitting = true
        saveState()
        let saved = d.dictionary(forKey: "originalVolumes") as? [String: Float] ?? [:]
        audio.stop(restoreTo: outputUID)
        // rimetti il volume che l'uscita aveva prima di EQPec (il suono torna diretto, senza EQ)
        if let uid = outputUID, let v = saved[uid], let dev = AudioDevice.byUID(uid) { dev.setHwVolume(v) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ n: Notification) { shutdown() }

    // MARK: dispositivi

    func devicesChanged() {
        guard !quitting else { return }
        let outs = AudioDevice.all().filter { $0.isRealOutput }
        let now = Set(outs.map { $0.uid })
        let added = now.subtracting(knownOutputs)
        knownOutputs = now
        if let newUID = added.first {
            // collegato un DAC / cuffie USB / Bluetooth: lo uso subito
            outputUID = newUID
            scheduleRestart()
        } else if let cur = outputUID, !now.contains(cur), audio.running {
            // l'uscita e' sparita (DAC scollegato): torno alle casse del Mac
            outputUID = outs.first { $0.isBuiltIn }?.uid ?? outs.first?.uid
            scheduleRestart()
        } else if !audio.running {
            scheduleRestart()
        }
        refreshOutputs()
    }

    func defaultOutputChanged() {
        guard !quitting, audio.running else { return }
        let id = AudioDevice.defaultOutput()
        guard let dev = AudioDevice.all().first(where: { $0.id == id }), dev.isRealOutput else { return }
        // l'utente ha scelto un'uscita in Preferenze di Sistema › Suono: EQPec la segue
        outputUID = dev.uid
        scheduleRestart()
    }

    func refreshOutputs() {
        outputPopup.removeAllItems()
        let outs = AudioDevice.all().filter { $0.isRealOutput }
        for o in outs {
            outputPopup.addItem(withTitle: o.displayName)
            outputPopup.lastItem?.representedObject = o.uid
        }
        if let i = outs.firstIndex(where: { $0.uid == outputUID }) { outputPopup.selectItem(at: i) }
    }

    @objc func outputPicked(_ s: NSPopUpButton) {
        guard let uid = s.selectedItem?.representedObject as? String, uid != outputUID || !audio.running else { return }
        outputUID = uid
        startAudio()
    }

    /// Cambia il numero di cursori: la curva attuale viene ricampionata sui nuovi cursori.
    @objc func bandsPicked(_ s: NSPopUpButton) {
        let vis = SlidersView.layouts[s.indexOfSelectedItem].1
        d.set(s.indexOfSelectedItem, forKey: "bandLayout")
        if vis.count < 31 {
            // media morbida attorno a ogni nuovo cursore, per non perdere la forma
            let half = 1
            let vals = vis.map { c -> Double in
                let r = max(0, c - half)...min(30, c + half)
                return ((r.map { gains[$0] }.reduce(0, +) / Double(r.count)) * 10).rounded() / 10
            }
            gains = SlidersView.expand(vals, vis)
        }
        sliders.visible = vis
        refreshDSP(); saveState()
    }

    @objc func qPicked(_ s: NSPopUpButton) {
        d.set(s.indexOfSelectedItem, forKey: "qIndex")
        sliders.q = Self.qChoices[s.indexOfSelectedItem].1
    }

    @objc func latencyPicked(_ s: NSPopUpButton) {
        d.set(s.indexOfSelectedItem, forKey: "latency")
        startAudio()
    }

    // MARK: EQ

    func refreshDSP() {
        eqc_set_graphic(audio.dsp, gains)
        var cf = profile.filters.map { $0.c }
        eqc_set_param(audio.dsp, &cf, Int32(cf.count), profile.preamp)
        eqc_set_level(audio.dsp, level)
        eqc_set_bypass(audio.dsp, eqOn ? 0 : 1)
        var out = [Double](repeating: 0, count: graph.freqs.count)
        eqc_response(audio.dsp, graph.freqs, &out, Int32(out.count))
        graph.response = out
        graph.dimmed = !eqOn
        sliders.gains = gains
        dial.value = level
        power.on = eqOn
        rebuildPresetMenu()
    }

    /// Reset: tutto piatto (bande a 0, nessun profilo, Livello 0). Suono identico all'originale.
    @objc func resetBands() {
        gains = [Double](repeating: 0, count: 31); profile = .none; level = 0; eqOn = true
        refreshDSP(); saveState(); flash("Reset: EQ piatto, suono originale")
    }

    /// Livello automatico: abbassa quanto la curva sale sopra 0 dB (niente distorsione).
    @objc func autoLevel() {
        eqc_set_level(audio.dsp, 0)
        let peak = eqc_peak_gain(audio.dsp)
        level = -max(0, (peak * 10).rounded(.up) / 10)
        refreshDSP(); saveState()
    }

    // MARK: preset e cuffie

    func rebuildPresetMenu() {
        let m = NSMenu()
        m.addItem(withTitle: profile.name.isEmpty ? "Nessun profilo" : profile.name, action: nil, keyEquivalent: "")
        func add(_ t: String, _ sel: Selector, _ obj: Any? = nil) {
            let it = NSMenuItem(title: t, action: sel, keyEquivalent: "")
            it.target = self; it.representedObject = obj; m.addItem(it)
        }
        add("Reset (tutto piatto)", #selector(clearProfile))
        m.addItem(.separator())
        for u in Presets.builtIn { add(u.deletingPathExtension().lastPathComponent, #selector(pickPreset(_:)), u) }
        let user = Presets.user
        if !user.isEmpty {
            m.addItem(.separator())
            for u in user { add(u.deletingPathExtension().lastPathComponent, #selector(pickPreset(_:)), u) }
        }
        m.addItem(.separator())
        add("Mostra cartella dei preset", #selector(showPresetFolder))
        presetPopup.menu = m
    }

    @objc func clearProfile() { resetBands() }
    @objc func showPresetFolder() { NSWorkspace.shared.open(Presets.userDir) }

    @objc func pickPreset(_ it: NSMenuItem) {
        guard let u = it.representedObject as? URL else { return }
        apply(file: u)
    }

    func apply(file u: URL) {
        guard let (p, g) = Presets.load(u) else { flash("File non riconosciuto."); return }
        // un preset sostituisce tutto: bande, profilo e Livello
        profile = p
        gains = g ?? [Double](repeating: 0, count: 31)
        level = 0
        refreshDSP(); saveState()
        flash("Preset: \(p.name)")
    }

    @objc func importPreset() {
        let p = NSOpenPanel()
        p.allowedFileTypes = ["json", "txt"]
        p.message = "Scegli un preset EQPec (.json) o un file AutoEQ / Equalizer APO (.txt)"
        if p.runModal() == .OK, let u = p.url { apply(file: u) }
    }

    @objc func savePreset() {
        let a = NSAlert()
        a.messageText = "Salva preset"
        a.informativeText = "Nome del preset:"
        let tf = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        tf.stringValue = profile.name.isEmpty ? "Il mio EQ" : profile.name
        a.accessoryView = tf
        a.addButton(withTitle: "Salva"); a.addButton(withTitle: "Annulla")
        a.window.initialFirstResponder = tf
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let name = tf.stringValue.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        let safe = String(name.map { "/:\\".contains($0) ? "-" : $0 })
        do {
            try Presets.save(Presets.userDir.appendingPathComponent(safe + ".json"), name: name, profile: profile, graphic: gains, level: level)
            profile.name = name
            refreshDSP(); saveState()
            flash("Salvato: \(name)")
        } catch { flash("Non riesco a salvare.") }
    }

    @objc func searchHeadphone(_ s: NSSearchField) {
        searchResults = catalog.search(s.stringValue)
        guard !s.stringValue.isEmpty else { return }
        let m = NSMenu()
        var header: String?
        if searchResults.isEmpty {
            searchResults = catalog.similar(s.stringValue)
            header = searchResults.isEmpty ? "Nessuna cuffia trovata" : "\"\(s.stringValue)\" non c'è. Modelli simili:"
        }
        if let h = header { m.addItem(withTitle: h, action: nil, keyEquivalent: "") }
        let std = NSMenuItem(title: "Profilo standard (generico)", action: #selector(pickStandard), keyEquivalent: "")
        std.target = self
        for (i, e) in searchResults.enumerated() {
            let it = NSMenuItem(title: HeadphoneCatalog.label(e), action: #selector(pickHeadphone(_:)), keyEquivalent: "")
            it.target = self; it.tag = i; m.addItem(it)
        }
        m.addItem(.separator())
        m.addItem(std)
        m.popUp(positioning: nil, at: NSPoint(x: 0, y: s.isFlipped ? s.bounds.height + 4 : -4), in: s)
    }

    @objc func pickStandard() {
        profile = HeadphoneCatalog.standard
        gains = [Double](repeating: 0, count: 31); level = 0
        refreshDSP(); saveState()
        flash("Profilo standard (generico): non è una misura delle tue cuffie")
    }

    @objc func pickHeadphone(_ it: NSMenuItem) {
        guard it.tag < searchResults.count else { return }
        let e = searchResults[it.tag]
        flash("Carico \(e.n)…")
        catalog.profile(e) { [weak self] p in
            guard let self = self else { return }
            guard let p = p else { self.flash("Profilo non scaricato: controlla internet."); return }
            self.profile = p
            self.gains = [Double](repeating: 0, count: 31)
            self.level = 0
            self.refreshDSP(); self.saveState()
            self.flash("Profilo: \(e.n)")
        }
    }

    // MARK: stato

    var flashText: String?
    var flashUntil = Date.distantPast
    func flash(_ s: String) { flashText = s; flashUntil = Date().addingTimeInterval(4); tick() }

    var lastMove = Date()
    var lastClips: UInt = 0
    var watchdogRestarts = 0
    var lastLog = Date.distantPast

    static func db(_ p: Float) -> String {
        p < 0.00001 ? "silenzio" : String(format: "%.0f dB", 20 * log10(Double(p))).replacingOccurrences(of: "-", with: "−")
    }

    func tick() {
        let lat = audio.latencyMs
        latencyLabel.stringValue = audio.running ? String(format: "%.0f ms", lat) : ""
        var color = Theme.green
        var text: String
        let inPk = audio.takePeak(), outPk = audio.takeOutPeak()
        if audio.running {
            let cb = audio.callbacks
            if cb != lastCallbacks { lastMove = Date(); lastCallbacks = cb; watchdogRestarts = 0 }
            silentTicks = inPk > 0.00001 ? 0 : silentTicks + 1
        }
        let bh = AudioDevice.blackHole()
        let macOut = AudioDevice.defaultOutput()
        let macOnBH = bh != nil && macOut == bh!.id
        let outName = audio.output?.name ?? "-"
        let detail = "Ingresso BlackHole: \(Self.db(inPk)) · Uscita \(outName): \(Self.db(outPk))"
        if let f = flashText, Date() < flashUntil {
            text = f
        } else if let e = errorText {
            text = e; color = Theme.red
        } else if !audio.running {
            text = "Fermo"; color = Theme.amber
        } else if Date().timeIntervalSince(lastMove) > 3 {
            text = "L'audio non gira verso \(outName)."; color = Theme.red
            if watchdogRestarts < 3 { watchdogRestarts += 1; lastMove = Date(); Log.write("callback fermi da 3 s: riavvio \(watchdogRestarts)"); scheduleRestart() }
        } else if !audio.outputMapped {
            text = "Uscita \(outName) non trovata nel collegamento."; color = Theme.red
        } else if !macOnBH {
            text = "L'uscita del Mac non è BlackHole: Preferenze di Sistema › Suono › Uscita › BlackHole 2ch"; color = Theme.amber
        } else if let b = bh, b.isMuted || (b.outputVolume ?? 1) < 0.02 {
            text = "Volume del Mac a zero: alzalo coi tasti volume"; color = Theme.amber
        } else if let b = bh, (b.outputVolume ?? 1) < 0.5, silentTicks == 0 {
            text = "Volume del Mac basso (\(Int(((b.outputVolume ?? 0) * 100).rounded()))%): alzalo coi tasti, il volume si regola in basso a destra · \(detail)"; color = Theme.amber
        } else if silentTicks > 4 {
            let mic = AVCaptureDevice.authorizationStatus(for: .audio)
            text = mic == .authorized ? "Nessun suono da BlackHole: fai partire la musica · \(detail)"
                : "Permesso Microfono mancante: Preferenze di Sistema › Sicurezza e Privacy › Privacy › Microfono › EQPec"
            color = mic == .authorized ? Theme.amber : Theme.red
        } else {
            let clips = UInt(eqc_clip_count(audio.dsp))
            let limiting = clips != lastClips
            lastClips = clips
            text = (eqOn ? "In funzione · " : "EQ spento · ") + detail + (limiting ? " · limitatore attivo" : "") + (audio.overloads == 0 ? " · nessun fermo" : " · fermi: \(audio.overloads)")
            if audio.overloads > 0 { color = Theme.amber }
        }
        statusLabel.stringValue = text
        statusLabel.toolTip = text
        statusDot.textColor = color
        if Date().timeIntervalSince(lastLog) > 30 {
            lastLog = Date()
            Log.write("stato: \(text) | callback \(audio.callbacks) | Mac su BlackHole \(macOnBH) | volume BlackHole \(bh?.outputVolume ?? -1) muto \(bh?.isMuted ?? false) | microfono \(AVCaptureDevice.authorizationStatus(for: .audio).rawValue)")
        }
    }

    @objc func testTone(_ b: NSButton) {
        audio.setTestTone(true)
        flash("Tono di prova su \(audio.output?.name ?? "-")…")
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.audio.setTestTone(false) }
    }

    func loadState() {
        if let g = d.array(forKey: "gains") as? [Double], g.count == 31 { gains = g }
        level = d.double(forKey: "level")
        eqOn = d.object(forKey: "eqOn") as? Bool ?? true
        outputUID = d.string(forKey: "outputUID")
        if let data = d.data(forKey: "profile"), let p = try? JSONDecoder().decode(Profile.self, from: data) { profile = p }
    }

    func saveState() {
        d.set(gains, forKey: "gains")
        d.set(level, forKey: "level")
        d.set(eqOn, forKey: "eqOn")
        d.set(try? JSONEncoder().encode(profile), forKey: "profile")
        // ogni uscita (cuffie USB, Bluetooth, jack) ricorda il suo profilo e le sue bande
        if let uid = currentDeviceUID {
            let rec = DeviceSetup(profile: profile, gains: gains, level: level)
            d.set(try? JSONEncoder().encode(rec), forKey: "dev_" + uid)
        }
    }

    struct DeviceSetup: Codable { var profile: Profile; var gains: [Double]; var level: Double }
    var currentDeviceUID: String?

    /// Uscita cambiata: rimetti le impostazioni ricordate, oppure riconosci le cuffie dal nome.
    func outputChanged() {
        guard let out = audio.output, out.uid != currentDeviceUID else { return }
        let first = currentDeviceUID == nil
        currentDeviceUID = out.uid
        if let data = d.data(forKey: "dev_" + out.uid), let rec = try? JSONDecoder().decode(DeviceSetup.self, from: data) {
            profile = rec.profile; gains = rec.gains.count == 31 ? rec.gains : gains; level = rec.level
            refreshDSP(); saveState()
            if !first { flash("\(out.name): " + (profile.name.isEmpty ? "impostazioni ricordate" : "profilo \(profile.name)")) }
            return
        }
        if first { saveState(); return }  // prima apertura: tieni quello che c'e'
        if out.isBuiltIn {
            flash("Uscita del Mac: il jack non dice che cuffie sono. Cercale in \"Cerca cuffia\": le ricordo per questa uscita.")
            saveState()
            return
        }
        if let e = HeadphoneCatalog.guess(catalog, deviceName: out.name) {
            catalog.profile(e) { [weak self] p in
                guard let self = self, let p = p, self.currentDeviceUID == out.uid else { return }
                self.profile = p
                self.gains = [Double](repeating: 0, count: 31)
                self.level = 0
                self.refreshDSP(); self.saveState()
                self.flash("Riconosciute: \(e.n) · profilo AutoEQ (\(e.s)). Reset per toglierlo.")
            }
        } else {
            profile = HeadphoneCatalog.standard
            gains = [Double](repeating: 0, count: 31); level = 0
            refreshDSP(); saveState()
            flash("\(out.name): non nel catalogo, uso il profilo standard (generico). Puoi cambiarlo.")
        }
    }

    // MARK: finestra

    func buildMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem(); main.addItem(appItem)
        let am = NSMenu()
        am.addItem(withTitle: "Informazioni su EQPec", action: #selector(about), keyEquivalent: "").target = self
        am.addItem(.separator())
        am.addItem(withTitle: "Nascondi EQPec", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        am.addItem(withTitle: "Esci da EQPec", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = am
        let editItem = NSMenuItem(); main.addItem(editItem)
        let em = NSMenu(title: "Modifica")
        em.addItem(withTitle: "Taglia", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        em.addItem(withTitle: "Copia", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        em.addItem(withTitle: "Incolla", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        em.addItem(withTitle: "Seleziona tutto", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = em
        NSApp.mainMenu = main
    }

    @objc func about() {
        let a = NSAlert()
        a.messageText = "EQPec \(appVersion)"
        a.informativeText = "Equalizzatore nativo per macOS.\nProfili cuffie: AutoEQ di Jaakko Pasanen (licenza MIT)."
        a.runModal()
    }

    func buildWindow() {
        let W: CGFloat = 1040, H: CGFloat = 600
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: W, height: H), styleMask: [.titled, .closable, .miniaturizable],
                          backing: .buffered, defer: false)
        window.title = "EQPec"
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = Theme.bg
        window.titlebarAppearsTransparent = true
        window.delegate = self
        let v = FlippedView(frame: NSRect(x: 0, y: 0, width: W, height: H))
        window.contentView = v
        func put(_ view: NSView, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) {
            view.frame = NSRect(x: x, y: y, width: w, height: h); v.addSubview(view)
        }
        // intestazione
        put(label("EQPec", 30, Theme.text, weight: .thin), 30, 12, 120, 40)
        put(label("equalizzatore", 12), 130, 27, 120, 18)
        let pill = PanelView(); pill.radius = 18; pill.stroke = Theme.line
        put(pill, 300, 14, 540, 36)
        put(label("Ingresso", 11), 320, 24, 56, 16)
        put(inputName, 378, 22, 120, 20)
        put(label("→", 14), 502, 21, 20, 20)
        put(label("Uscita", 11), 526, 24, 44, 16)
        outputPopup.isBordered = false
        outputPopup.font = Theme.font(13, .regular)
        outputPopup.target = self; outputPopup.action = #selector(outputPicked(_:))
        put(outputPopup, 570, 19, 210, 26)
        put(latencyLabel, 770, 24, 58, 16)
        power.onToggle = { [weak self] on in self?.eqOn = on; self?.refreshDSP(); self?.saveState() }
        put(power, W - 92, 10, 64, 70)
        // grafico e bande
        put(graph, 32, 80, 768, 212)
        bandsPopup.addItems(withTitles: SlidersView.layouts.map { $0.0 })
        bandsPopup.controlSize = .small
        bandsPopup.font = Theme.font(11, .regular)
        bandsPopup.selectItem(at: max(0, min(2, d.integer(forKey: "bandLayout"))))
        sliders.visible = SlidersView.layouts[bandsPopup.indexOfSelectedItem].1
        bandsPopup.target = self; bandsPopup.action = #selector(bandsPicked(_:))
        put(bandsPopup, 28, 295, 96, 24)
        qPopup.addItems(withTitles: Self.qChoices.map { $0.0 })
        qPopup.controlSize = .small
        qPopup.font = Theme.font(11, .regular)
        qPopup.selectItem(at: d.object(forKey: "qIndex") == nil ? 2 : max(0, min(5, d.integer(forKey: "qIndex"))))
        sliders.q = Self.qChoices[qPopup.indexOfSelectedItem].1
        qPopup.target = self; qPopup.action = #selector(qPicked(_:))
        put(qPopup, 128, 295, 150, 24)
        put(label("quanto un cursore trascina i vicini · Opzione ⌥ = uno solo", 11), 286, 300, 380, 16)
        put(textButton("Reset", Theme.accent, self, #selector(resetBands)), 740, 297, 60, 20)
        sliders.onChange = { [weak self] i, g in
            guard let self = self else { return }
            self.gains[i] = g
            eqc_set_graphic(self.audio.dsp, self.gains)
            var out = [Double](repeating: 0, count: self.graph.freqs.count)
            eqc_response(self.audio.dsp, self.graph.freqs, &out, Int32(out.count))
            self.graph.response = out
        }
        sliders.onEnd = { [weak self] in self?.saveState() }
        put(sliders, 32, 316, 768, 222)
        // livello
        dial.onChange = { [weak self] v in
            guard let self = self else { return }
            self.level = v
            eqc_set_level(self.audio.dsp, v)
            self.saveState()
        }
        put(dial, 820, 104, 200, 210)
        put(label("Livello", 11, align: .center), 820, 318, 200, 16)
        put(textButton("Adatta", Theme.accent, self, #selector(autoLevel)), 890, 336, 60, 18)
        // preset
        put(label("Preset e cuffie", 11), 840, 372, 170, 16)
        presetPopup.font = Theme.font(12, .regular)
        put(presetPopup, 836, 390, 176, 28)
        let imp = NSButton(title: "Importa", target: self, action: #selector(importPreset)); imp.bezelStyle = .rounded
        let sav = NSButton(title: "Salva", target: self, action: #selector(savePreset)); sav.bezelStyle = .rounded
        put(imp, 836, 424, 88, 28)
        put(sav, 924, 424, 88, 28)
        search.placeholderString = "Cerca cuffia e premi Invio"
        search.sendsWholeSearchString = true
        search.target = self; search.action = #selector(searchHeadphone(_:))
        put(search, 840, 466, 168, 24)
        put(label("\(catalog.entries.count) modelli AutoEQ", 10), 842, 494, 168, 14)
        // piede
        let sep = PanelView(); sep.fill = Theme.c(30, 31, 34); sep.radius = 0
        put(sep, 0, 552, W, 1)
        put(statusDot, 30, 568, 14, 16)
        put(statusLabel, 46, 568, 520, 16)
        put(textButton("Prova suono (tono 2 s)", Theme.accent, self, #selector(testTone(_:))), 836, 516, 176, 18)
        put(label("Ritardo", 11, align: .right), 600, 568, 70, 16)
        for (n, _) in Self.latencyChoices { latencyPopup.addItem(withTitle: n) }
        latencyPopup.selectItem(at: min(2, max(0, d.object(forKey: "latency") == nil ? 1 : d.integer(forKey: "latency"))))
        if d.object(forKey: "latency") == nil { d.set(1, forKey: "latency") }
        latencyPopup.font = Theme.font(11, .regular)
        latencyPopup.controlSize = .small
        latencyPopup.target = self; latencyPopup.action = #selector(latencyPicked(_:))
        put(latencyPopup, 676, 563, 100, 24)
        put(label("Volume", 11, align: .right), 790, 568, 50, 16)
        volSlider.target = self; volSlider.action = #selector(volumeMoved(_:))
        volSlider.controlSize = .small
        volSlider.isContinuous = true
        put(volSlider, 846, 566, 130, 20)
        put(volLabel, 976, 569, 36, 14)
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

// MARK: test automatico (GitHub Actions): EQPec --selftest-audio "BlackHole 16ch"

func runAudioSelfTest(outputName: String) -> Int32 {
    let a = AudioEngine()
    a.manageSystemOutput = false
    let devs = AudioDevice.all()
    print("Dispositivi:", devs.map { "\($0.name) [in \($0.inputs) out \($0.outputs) t \($0.transport)]" })
    let out = devs.first { $0.name.contains(outputName) }
    print("BlackHole ingresso:", AudioDevice.blackHole()?.name ?? "-", " uscita:", out?.name ?? "-")
    // per il test anche un BlackHole puo' fare da uscita
    if let err = a.startForTest(outputUID: out?.uid) { print("ERRORE:", err); return 1 }
    var g = [Double](repeating: 0, count: 31); g[17] = 6
    for _ in 0..<30 {
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        eqc_set_graphic(a.dsp, g); g[17] = -g[17]
    }
    let cb = a.callbacks
    print(String(format: "callback: %lu  fermi: %d  ritardo: %.1f ms  rate: %.0f  buffer: %u", cb, a.overloads, a.latencyMs, a.sampleRate, a.bufferFrames))
    a.stop(restoreTo: nil)
    return cb > 50 ? 0 : 2
}

extension AudioEngine {
    func startForTest(outputUID: String?) -> String? { testMode = true; defer { testMode = false }; return start(outputUID: outputUID) }
}
