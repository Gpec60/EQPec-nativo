import AppKit

/// 0.13.12: Guida in app (menu Guida › Guida di EQPec). Testo breve e semplice, in italiano.
enum Guida {
    static let sezioni: [(String, String)] = [
        ("Come si comincia",
         "1. Scegli l'uscita (cuffie, AirPods, casse) in basso a sinistra.\n2. Accendi EQPec con l'interruttore in alto.\n3. Fai partire la musica: il suono passa da EQPec.\nSe non senti niente, usa Audio › Prova suono. Se vuoi risentire la musica originale, premi Bypass (⌘B): non spegne niente, salta solo l'effetto."),
        ("Le schede",
         "Bande: l'equalizzatore. Trascina i cursori (o i Punti) per alzare o abbassare le frequenze.\nDSP: effetti pronti (Calore, Bassi, Colore, Riverbero, limitatore…). Tutto è spento finché non lo accendi.\nFiltri: tagli e rialzi mirati, con il Consigliere che propone le correzioni.\nImpianto: cuffie, casse ed elettronica da cui far \"suonare come\".\nConfronto: mostra come la musica cambia tra ingresso e uscita.\nSolo: ascolti soltanto una finestra di frequenze, per capire cosa fa ogni zona."),
        ("A e B, preset",
         "A e B sono due memorie dell'impostazione: si salvano da sole e puoi passare dall'una all'altra per confrontare (tasti 1 e 2).\n\"Salva\" sotto PRESET conserva un'impostazione con un nome; \"Esporta\" la salva in un file da portare altrove."),
        ("Volume e distorsione",
         "EQPec non tocca il volume del Mac: lo lascia com'è.\nSe il suono distorce, accendi Anti-distorsione (scheda DSP › Dinamica) in modo Automatico: abbassa solo quando serve."),
        ("Se qualcosa non va",
         "Il file ~/Library/Logs/EQPec.log racconta cosa è successo: puoi mandarlo a chi ti aiuta.\nSe il Mac non apre EQPec (\"potrebbe avere malware\"): apri Impostazioni di Sistema › Privacy e sicurezza, scorri in basso e premi \"Apri comunque\" accanto a EQPec."),
    ]

    static var win: NSWindow?

    static func show() {
        if let w = win { w.makeKeyAndOrderFront(nil); return }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 560),
                         styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        w.title = "Guida di EQPec"
        w.isReleasedWhenClosed = false
        let sv = NSScrollView(frame: w.contentView!.bounds)
        sv.autoresizingMask = [.width, .height]; sv.hasVerticalScroller = true; sv.drawsBackground = false
        let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: 540, height: 560))
        tv.isEditable = false; tv.isSelectable = true
        tv.textContainerInset = NSSize(width: 18, height: 16)
        tv.autoresizingMask = [.width]
        tv.isVerticallyResizable = true
        tv.textContainer?.widthTracksTextView = true
        tv.textStorage?.setAttributedString(testo())
        sv.documentView = tv
        w.contentView?.addSubview(sv)
        w.center()
        win = w
        w.makeKeyAndOrderFront(nil)
    }

    static func testo() -> NSAttributedString {
        let out = NSMutableAttributedString()
        let titolo = NSFont.systemFont(ofSize: 15, weight: .semibold)
        let corpo = NSFont.systemFont(ofSize: 13)
        let p = NSMutableParagraphStyle(); p.paragraphSpacing = 8; p.lineSpacing = 2
        for (t, b) in sezioni {
            out.append(NSAttributedString(string: t + "\n", attributes: [.font: titolo, .paragraphStyle: p, .foregroundColor: NSColor.labelColor]))
            out.append(NSAttributedString(string: b + "\n\n", attributes: [.font: corpo, .paragraphStyle: p, .foregroundColor: NSColor.labelColor]))
        }
        return out
    }
}
