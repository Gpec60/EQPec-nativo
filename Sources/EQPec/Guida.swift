import AppKit

/// 0.13.12: Guida in app (menu Guida › Guida di EQPec). Testo breve e semplice, in italiano.
enum Guida {
    static let sezioni: [(String, String)] = [
        ("Come si comincia",
         "1. Scegli l'uscita (cuffie, AirPods, casse) in basso a sinistra.\n2. Accendi EQPec con l'interruttore in alto.\n3. Fai partire la musica: il suono passa da EQPec.\nSe non senti niente, usa Audio › Prova suono. Se vuoi risentire la musica originale, premi Bypass (⌘B): non spegne niente, salta solo l'effetto."),
        ("Le schede",
         "Bande: l'equalizzatore. Trascina i cursori (o i Punti) per alzare o abbassare le frequenze.\nDSP: effetti pronti (Calore, Bassi, Colore, Riverbero, limitatore…). Tutto è spento finché non lo accendi.\nFiltri: tagli e rialzi mirati, con il Consigliere che propone le correzioni.\nImpianto: cuffie, casse ed elettronica da cui far \"suonare come\".\nConfronto: mostra come la musica cambia tra ingresso e uscita.\nSolo: ascolti soltanto una finestra di frequenze, per capire cosa fa ogni zona.\nAnalisi: spettro, mappa dello sporco aggiunto e test alla cieca.\n⌘D apre la finestra DAC e Timbro (Timbro, Armoniche, Analogico, Palette, DAC)."),
        ("A e B, preset",
         "A e B sono due memorie dell'impostazione: si salvano da sole e puoi passare dall'una all'altra per confrontare (tasti 1 e 2).\n\"Salva\" sotto PRESET conserva un'impostazione con un nome; \"Esporta\" la salva in un file da portare altrove."),
        ("Volume e distorsione",
         "EQPec non tocca il volume del Mac: lo lascia com'è.\nSe il suono distorce, accendi Anti-distorsione (scheda DSP › Dinamica) in modo Automatico: abbassa solo quando serve."),
        ("Chi fa cosa: il percorso del suono",
         "Il suono passa in quest'ordine: profilo cuffia e Bande (l'EQ) → Filtri e Consigliere → DSP → Timbro → Armoniche e Analogico (Pultec, Palette, Baxandall, nastro) → limitatore → DAC virtuale → uscita.\nBypass salta tutto e fa sentire il brano com'è arrivato. Il pulsante Bypass in alto è quello vero (stesso volume del Mac); il tasto «Ascolta l'originale, stesso volume» della scheda Analisi serve solo per confrontare in modo giusto."),
        ("Bande, Filtri e Consigliere",
         "Bande: cursori a frequenze fisse. Alzare una banda = più di quella zona.\nProfilo cuffia: corregge la tua cuffia verso un suono neutro (misure AutoEQ). È la cosa che cambia di più.\nConsigliere: ascolta il brano, capisce il genere e corregge bassi, presenza e aria verso l'equilibrio tipico. Tono del Consigliere (finestra DAC e Timbro): verso Chiaro punta a più aria, verso Caldo a più corpo.\nSe accendi «Lascia decidere il Consigliere», regola da solo la Palette (corpo, definizione, sibilanti, aria) e la Scena a seconda del brano. Usa solo regolazioni pulite: non aggiunge armoniche e lascia a zero Colore, Attacco e Aria. Appena muovi tu un cursore del Timbro o della Palette, il comando torna a te."),
        ("Timbro (⌘D, scheda Timbro)",
         "Colore: un velo di seconda armonica, come una valvola: timbro più ricco e caldo. Troppo = impasta.\nAttacco: i colpi (pizzicati, percussioni, piano) escono più netti, «legno contro legno». Non tocca le note tenute.\nAria: rigenera la brillantezza sopra 7 kHz nei dischi spenti. Troppo = fruscio sulle sibilanti.\nScena: stereo più largo e un po' di profondità; la voce resta al centro.\nLegno su legno: Colore, Attacco e Aria insieme, un buon punto di partenza."),
        ("Armoniche e Analogico",
         "Armoniche pari: calore e corpo (le ottave). Dispari: grinta e mordente. Quantità 2 = 1%, come un buon apparecchio a valvole. Calo: quanto scendono quelle più alte (più calo = più morbido). Dove: tutto, solo bassi, medi o alti.\nPultec: alza e abbassa i bassi insieme per la sua famosa «gobba» (bassi pieni ma puliti); alti più aria con larghezza regolabile.\nPalette: sei controlli larghissimi alla Cello, per correggere il disco: profondità (22 Hz), corpo (120 Hz), calore (500 Hz), presenza (2,5 kHz), definizione (6 kHz), aria (18 kHz).\nBaxandall: i toni bassi e alti di un preamplificatore.\nNastro: compressione morbida, bassi rotondi, alti dolci. 15 ips più caldo, 30 ips più fedele."),
        ("DAC virtuale",
         "Tipo di DAC: imposta tutto insieme (R2R caldo, Delta-sigma cristallino, 1 bit morbido, FPGA scena ampia).\nFiltro digitale: come il DAC ricostruisce il segnale. NOS e Lento ammorbidiscono gli alti; Fase minima toglie il pre-eco prima dei colpi; WTA lungo è il più trasparente (pesante per il processore).\nFiltro analogico: Bessel dolce, Butterworth piatto, Čebyšëv ripido.\nStadio d'uscita: op-amp pulito, transistor, valvola (calda), trasformatore (bassi densi).\nCarattere: come il selettore dell'Hugo: neutro, caldo, incisivo, morbido.\nConvertitore, Difetti, Mondo: per capire cosa sbaglia un DAC; con Ideale o Tipico non si sente niente, ed è giusto.\nNoise shaping: sposta il rumore oltre l'udibile (ordine 5 = il più spinto)."),
        ("Scheda Analisi: come si legge",
         "Grafico in alto: le frequenze della musica. Grigio = come entra in EQPec, blu = come esce verso le cuffie. Dove il blu sta sopra, EQPec alza; sotto, abbassa.\nGrafico in basso: i suoni nuovi che EQPec crea (cose che nel brano non c'erano), frequenza per frequenza. Più la barra è alta, più quei suoni sono vicini al volume della musica. Verde: non si sentono. Ambra: appena. Rosso: si sentono.\nSotto: da dove vengono (i controlli che hai acceso tu, come Colore, Armoniche, nastro: aggiungono suono apposta) e cosa evitare (volume troppo alto, picchi tagliati). LIVELLO è la manopola del volume di EQPec: «Volume giusto da solo» la gira da sola: su finché EQPec suona forte come l'originale, giù se i picchi vengono tagliati.\nTest alla cieca: ascolta A, B, poi X e indovina. Dopo 8 risposte ti dice se la differenza la senti davvero."),
        ("Novità 0.16.3 e 0.16.4",
         "Dinamica: in alto a destra nella scheda Analisi, «brano DR x → dopo EQPec DR y». 14 o più è molto aperto (The Nightfly), 10 compresso, 8 o meno schiacciato. Se il secondo numero è più basso, EQPec comprime.\nSolo il DAC: nella scheda Analisi scegli «Solo il DAC» per vedere cosa entra nel DAC virtuale, cosa ne esce e cosa aggiunge lui. La curva principale (scheda Bande) mostra anche la forma del DAC acceso.\nLuci vive: nella finestra DAC e Timbro, scheda DAC. Livello a colori come il Mojo, Bassi che pulsano, Alti che brillano.\nIngresso giusto: se il brano arriva sopra 0 dB, EQPec abbassa l'ingresso da solo, prima di tutto il resto (si azzera a ogni brano).\nLoudness a volume basso (menu Audio, spento finché non lo accendi tu): con il volume del Mac basso aggiunge un po' di bassi e di aria, che l'orecchio perde quando si ascolta piano.\nRicorda le regolazioni per ogni disco (menu Audio): quando torni a un disco, rimette le regolazioni che avevi. La cuffia resta quella in uso.\nAvviso sulla qualità: la scheda Analisi dice se il brano non ha alti (streaming ridotto) o se è già schiacciato nel disco.\nIl Consigliere sulla Palette corregge solo quello che i suoi filtri non hanno già corretto, e cambia piano. Nessuna funzione automatica cambia più il volume da sola, tranne «Volume giusto da solo» se lo spunti tu (e l'ingresso abbassato quando il brano arriva sopra 0 dB).\nIn Bypass tutte le curve diventano grigie."),
        ("Novità 0.20.0",
         "Orologio agganciato (menu Audio): il ponte segue l'orologio delle cuffie e macOS non ricalcola il segnale. Lo stato è in alto, sotto PONTE; dice «agganciato» solo dopo averlo misurato, e se non ci riesce torna alla correzione di macOS.\nLoudness automatico (menu Audio): ora si vede anche nella scheda DSP, e «Spegni tutti» spegne anche lui.\nManopola: piccolo display scuro con cifre a LED, ambra quello che esce e blu quello scelto da te.\nDiario del suono: in alto una frase dice cosa suona, cosa cambia EQPec e se nell'ultimo minuto ha cambiato qualcosa da solo. Sotto, come si legge il grafico.\nFiltri liberi: col Supervisore non c'è più il tetto di 4 dB (arrivano a 12) e la somma degli automatismi può arrivare a +9 dB (era +6). Se il limitatore comprime, i rialzi scendono. Il Supervisore usa anche il Calore (pop, hip-hop, jazz, classica, acustica) e l'Attacco (anche rock, pop, hip-hop, elettronica; non metal e voce). Corretto: l'Attacco veniva spento per colpa delle armoniche e del nastro."),
        ("Novità 0.18.3",
         "Gli automatismi (Supervisore, filtri del Consigliere, funzioni DSP, Palette automatica) decidono all'inizio del brano, nei primi 25-30 secondi, e poi stanno fermi: non inseguono più i passaggi fra musica e voce. Senza un brano di Musica (browser, video) il Supervisore usa una regolazione neutra e ferma, o Voce se c'è parlato, e scrive «stima incerta»; un genere dal solo suono lo usa solo se resta stabile a lungo e senza voci.\nDiario del suono (menu Audio, o dalla finestra del Supervisore): gli ultimi 5 minuti di cosa entrava (musica, parlato, genere), di bassi e alti prima e dopo EQPec, e di ogni cambio fatto da EQPec da solo, con chi l'ha fatto. «Com'era 10 secondi fa» rimette per 15 secondi le regolazioni di prima, per confrontare a orecchio.\nPreset: nuova sezione «Generi» (Jazz, Classica, Acustica, Rock, Pop, Metal, Hip-hop, Elettronica, Voce, Cinema, Neutro): tutto il suono di quel genere, fisso; la cuffia resta.\nAnalisi: il test alla cieca e la prova bit perfect si chiudono con «chiudi ✕» e si riaprono con «mostra».\nManopola: «scelto» più grande e leggibile."),
        ("Novità 0.18.2",
         "Il Supervisore usa l'Attacco del Timbro a piccole dosi, solo dove serve: jazz 0,4, classica 0,3, acustica 0,5 (colpi e pizzicati più netti, legno contro legno). Mai su rock, metal, elettronica e voce. Se i suoni aggiunti superano lo 0,3% lo abbassa, e se non basta lo spegne per quel genere.\nManopola LIVELLO: il numero grande, in ambra come il pallino, è il livello che esce davvero; sotto, in blu come l'indice, quello scelto da te."),
        ("Novità 0.18.1",
         "Sistemazioni: frecce della manopola più grandi e luminose, accese per tutto il tempo in cui il volume automatico lavora. Il Supervisore scrive i filtri uno per uno (zona, tipo, frequenza, dB e cosa fa) e giudica bassi e alti insieme al disco: alzare i bassi di un disco che ne ha pochi è giusto, gonfiarli a uno che ne ha già è troppo. Col Supervisore i filtri del Consigliere restano entro ±4 dB; e nessun automatismo porta la somma di tutto oltre +6 dB (se succede, i rialzi automatici scendono piano). Se il limitatore comprime, il Supervisore abbassa prima i rialzi di filtri e Palette. Nella scheda DSP le funzioni accese dal Consigliere (C) o dal Supervisore (S) sono colorate. Col Supervisore acceso c'è un solo capo: la Palette automatica lavora solo per lui. Tipi di filtro in italiano: Campana, Scaffale bassi, Scaffale alti, Taglio stretto. Nuovo pulsante accanto a ⏮ ⏯ ⏭: dall'inizio del disco scelto in Musica (il disco deve essere nella libreria)."),
        ("Novità 0.18.0",
         "Supervisore: decide tutto il DAC (filtri, convertitore, noise shaping, i quattro stadi d'uscita, carattere) e il nuovo scenario Analogico (Pultec e Baxandall). Nella sua finestra c'è il Rapporto: cosa ha acceso, da quanto, e un giudizio per ognuno (● giusto, ▲ da guardare, ■ esagera, ○ troppo poco) misurato sul suono vero: suoni aggiunti, equilibrio bassi/alti rispetto al disco, dinamica. Se uno scenario che decide lui esagera, lo riduce da solo. Nelle pagine, la «S» blu segna i controlli scelti da lui (e la scheda ha «·S» nel nome).\nNessuna funzione automatica accende più De-esser, EQ dinamico, Loudness, Compressore, Punch, Livello intelligente o Anti-distorsione: li accendi tu se li vuoi.\nDAC e Timbro › Misura: «Misura il DAC» manda nel solo DAC virtuale un tono a 1 kHz (armoniche, THD, THD+N), due toni (intermodulazione CCIF e SMPTE), il silenzio (rumore, gamma dinamica), toni piccolissimi (linearità), un impulso (pre-eco e post-eco) e il J-test (jitter). Poi dà un giudizio per ogni misura e uno sull'insieme. Il DAC virtuale ora simula anche il jitter (Ideale: nessuno, Tipico: 50 ps).\nBande: «Singolo» (si muove solo il cursore che prendi) o «Morbido» (i vicini seguono). Gruppo: Bassi, Medi, Presenza, Alti, oppure ⌘-clic sui cursori, oppure trascina sul grafico fuori dalla curva: poi trascini un cursore ambra e si muove tutto il gruppo; −1 / +1 dB e il menu del Q valgono solo per il gruppo. Sul grafico: prendi la curva blu e tirala su o giù; due dita sul trackpad (o la rotella) sopra il grafico cambiano il Q (su = più stretta).\nGrafico: tratteggio grigio = Bande + cuffia, arancione = DAC, Palette e Analogico; la blu è tutto insieme.\nManopola LIVELLO: due frecce curve si accendono di blu quando «Volume giusto da solo» abbassa (sinistra) o alza (destra)."),
        ("Supervisore (0.17.0)",
         "Menu Audio › Supervisore…, oppure clic su «Supervisore» sotto la manopola LIVELLO. Ascolta il brano, riconosce il genere da solo (come il Consigliere) e guida gli scenari che gli lasci: Filtri, DSP, DAC, Timbro, Armoniche, Palette, Nastro.\nOgni scenario ha quattro livelli: Spento fisso (resta spento), Decide lui (lo accende, lo spegne e lo regola), Acceso, dosa lui (sempre acceso, lui decide quanto), Acceso fisso (resta come lo regoli tu). Se muovi tu un controllo, quello scenario passa ad Acceso fisso.\nRegole: non accende mai compressore, loudness o livello automatico; non tocca il volume; cambia piano (il genere cambia solo se resta uguale 15 secondi). Controlla la dinamica: se scende, toglie prima il nastro, poi armoniche e colore, poi il DSP. Spento, torna tutto come prima."),
        ("Prova bit perfect (0.16.7)",
         "Nella scheda Analisi, in basso a destra. Per 2,5 secondi EQPec va in Bypass e controlla se i campioni escono identici, bit per bit, a come arrivano dal ponte. Poi controlla il volume (se è applicato in digitale cambia i bit), il volume di Musica (deve stare al 100%) e l'orologio (finché il ponte e le cuffie hanno due orologi diversi, macOS ricalcola il segnale prima che arrivi a EQPec). Ogni punto ha ✓ o ✗ e dice cosa fare. In Bypass ora anche il dithering è saltato: prima, se era acceso, cambiava gli ultimi bit."),
        ("La manopola Livello",
         "L'indice blu è il Livello che scegli tu. Il pallino ambra è il livello che esce davvero: si sposta quando il profilo cuffia, il tetto, l'anti-distorsione o il limitatore abbassano."),
        ("Ricette",
         "Disco velato o spento: Palette aria +3, Aria 1, Tono del Consigliere +1.\nDisco magro: Palette corpo +2, Colore 1, Pultec bassi più 3 e meno 2.\nDisco duro o aspro: Palette definizione −2, Carattere Morbido, niente Aria.\nMusica barocca e acustica: Scena 1,5, Colore 0,8, DAC R2R o 1 bit (l'Attacco sporca un po': usalo poco).\nSe senti gracchiare: guarda la Mappa; di solito basta abbassare Colore o il Livello."),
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
