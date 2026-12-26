// 0.44.0 che cosa c'e' attaccato: Tales legge il nome che il dispositivo dichiara al Mac e lo cerca in un elenco con i dati pubblicati.
// Quello che c'e' dopo il DAC (ampli, casse) il Mac non lo puo' sapere: per questo il massimo lo sceglie chi ascolta.
import AppKit
import CoreAudio

struct DACCard {
    let keys: [String], name: String, facts: String, advice: String
    static let all: [DACCard] = [
        DACCard(keys: ["cx31993", "jm6"], name: "JCally JM6 Pro (o un adattatore con gli stessi chip)",
                facts: "Chip CX31993 con amplificatore MAX97220. Il venditore dichiara 60 mW su 32 Ω, cioè circa 1,4 volt. Non ho trovato misure indipendenti.",
                advice: "Cuffia attaccata direttamente: lascia 0 dB. Il volume si regola dal Mac, perché non ha una manopola."),
        DACCard(keys: ["ifi", "amr hd usb"], name: "iFi (Nano iDSD Black Label o simile)",
                facts: "Dati del Nano iDSD Black Label. Uscita cuffia diretta: almeno 2,9 volt su 30 Ω. Uscita iEMatch: più bassa, per cuffie molto sensibili. Uscita linea dietro: 2,15 volt fissi.",
                advice: "Cuffia davanti: 0 dB e regola con la sua manopola. Uscita linea verso un ampli: se senti sporco nei forti, prova −3 o −6 dB."),
        DACCard(keys: ["usb-c to 3.5", "headphone jack adapter", "external headphones"], name: "Adattatore Apple USB-C → jack (dongle)",
                facts: "Versione europea, A2155: 0,5 volt al massimo. Quella americana, A2049: 1 volt. Al Mac si presentano uguali: il codice è scritto piccolo sull'adattatore.",
                advice: "Lascia 0 dB: la versione europea è già la più debole di tutte e non può saturare un ampli. Se la musica è troppo piano, con lei serve un ampli dopo."),
        DACCard(keys: ["built-in", "integrat", "macbook"], name: "Jack del Mac",
                facts: "La tensione massima dipende dal modello di Mac: per il tuo non ho un dato sicuro.",
                advice: "Cuffia attaccata direttamente: lascia 0 dB.")
    ]
    static func find(_ d: AudioDevice) -> DACCard? {
        let n = d.name.lowercased()
        if d.isBuiltIn { return all.last }
        if d.isBluetooth { return nil }
        return all.first { c in c.keys.contains { n.contains($0) } }
    }
}

extension AppController {
    static let dacMax: [(Double, String)] = [(0, "0 dB · cuffia attaccata al DAC"), (-3, "−3 dB · ampli un po' sensibile"),
                                             (-6, "−6 dB · ampli che distorce nei forti"), (-10, "−10 dB · ingresso molto sensibile")]
    /// le voci sotto l'elenco delle uscite
    func dacMenu(_ m: NSMenu) {
        guard let o = audio.output else { return }
        m.addItem(.separator())
        let t = NSMenuItem(title: "Massimo verso \(o.name)", action: nil, keyEquivalent: ""); t.isEnabled = false; m.addItem(t)
        for (v, s) in Self.dacMax {
            let i = NSMenuItem(title: s, action: #selector(dacMaxPicked(_:)), keyEquivalent: "")
            i.target = self; i.representedObject = v; i.state = abs(audio.trimDb - v) < 0.1 ? .on : .off; i.indentationLevel = 1
            m.addItem(i)
        }
        m.addItem(.separator())
        let c = NSMenuItem(title: "Scheda di questo dispositivo…", action: #selector(dacShowCard), keyEquivalent: ""); c.target = self; m.addItem(c)
    }
    @objc func dacMaxPicked(_ i: NSMenuItem) {
        guard let v = i.representedObject as? Double, let o = audio.output else { return }
        audio.setTrim(v)
        Log.write("massimo verso \(o.name): \(v) dB")
        flash(v < 0 ? "\(o.name): \(Self.dbText(v)). Se serve, alza la manopola dell'ampli" : "\(o.name): segnale pieno")
    }
    /// quello che il dispositivo dichiara al Mac
    func dacDeclared(_ o: AudioDevice) -> String {
        var rates: [Double] = []
        for r in o.rateRanges where !rates.contains(r) { rates.append(r) }
        let list: String = rates.sorted().map { Self.khzText($0) }.joined(separator: ", ")
        var s = "Nome: \(o.name)\nCollegamento: "
        s += o.isBluetooth ? "Bluetooth" : o.isBuiltIn ? "interno" : o.transport == kAudioDeviceTransportTypeUSB ? "USB" : "altro"
        if !list.isEmpty { s += "\nFrequenze: " + list }
        if o.uid == audio.output?.uid && audio.outBits > 0 { s += "\nIn uso: \(Self.khzText(audio.sampleRate)), \(audio.outBits) bit" }
        s += o.hwVolume == nil ? "\nVolume: non ne ha uno suo, lo fa Tales" : "\nVolume: ne ha uno suo, comandato dal Mac"
        return s
    }
    @objc func dacShowCard() {
        guard let o = audio.output else { return }
        let c = DACCard.find(o), said = dacDeclared(o), a = NSAlert()
        a.messageText = c?.name ?? o.displayName
        let body: String
        if let c = c { body = c.facts + "\n\nChe cosa conviene: " + c.advice }
        else if o.isBluetooth { body = "Con il Bluetooth il volume finale lo decide la cuffia: lascia 0 dB." }
        else { body = "Non è ancora nel mio elenco. La protezione vale lo stesso: 1 dB di margine sempre, e il massimo lo scegli tu.\n\nPremi Copia e incolla il testo a Claude, che cerca le caratteristiche e lo aggiunge." }
        a.informativeText = body + "\n\nChe cosa dichiara al Mac\n" + said
        a.addButton(withTitle: "Chiudi"); a.addButton(withTitle: "Copia")
        if a.runModal() == .alertSecondButtonReturn {
            NSPasteboard.general.clearContents(); NSPasteboard.general.setString("Scheda dispositivo audio\n" + said, forType: .string)
            flash("Scheda copiata")
        }
    }
    /// appena collegato: una riga in basso, nessuna finestra
    func dacArrived(_ uid: String) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let s = self, let o = s.audio.output, o.uid == uid else { return }
            let v = s.audio.trimDb, known = DACCard.find(o)?.name ?? o.displayName
            Log.write("collegato: \(s.dacDeclared(o).replacingOccurrences(of: "\n", with: " · ")) · massimo \(v) dB")
            s.flash("Collegato: \(known)" + (v < 0 ? ", massimo \(Self.dbText(v))" : "") + ". Clic qui per la scheda")
        }
    }
}
