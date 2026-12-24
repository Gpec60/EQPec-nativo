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
         "Dinamica: in alto a destra nella scheda Verifica, «brano DR x → dopo EQPec DR y». 14 o più è molto aperto (The Nightfly), 10 compresso, 8 o meno schiacciato. Se il secondo numero è più basso, EQPec comprime.\nSolo il DAC: nella scheda Analisi scegli «Solo il DAC» per vedere cosa entra nel DAC virtuale, cosa ne esce e cosa aggiunge lui. La curva principale (scheda Bande) mostra anche la forma del DAC acceso.\nLuci vive: nella finestra DAC e Timbro, scheda DAC. Livello a colori come il Mojo, Bassi che pulsano, Alti che brillano.\nIngresso giusto: se il brano arriva sopra 0 dB, EQPec abbassa l'ingresso da solo, prima di tutto il resto (si azzera a ogni brano).\nLoudness a volume basso (menu Audio, spento finché non lo accendi tu): con il volume del Mac basso aggiunge un po' di bassi e di aria, che l'orecchio perde quando si ascolta piano.\nRicorda le regolazioni per ogni disco (menu Audio): quando torni a un disco, rimette le regolazioni che avevi. La cuffia resta quella in uso.\nAvviso sulla qualità: la scheda Analisi dice se il brano non ha alti (streaming ridotto) o se è già schiacciato nel disco.\nIl Consigliere sulla Palette corregge solo quello che i suoi filtri non hanno già corretto, e cambia piano. Nessuna funzione automatica cambia più il volume da sola, tranne «Volume giusto da solo» se lo spunti tu (e l'ingresso abbassato quando il brano arriva sopra 0 dB).\nIn Bypass tutte le curve diventano grigie."),
        ("Novità 0.40.5",
         "EQPec pesa meno della metà sul processore, con lo stesso suono: a 96 kHz alcuni Mac non facevano in tempo e la musica aveva dei fermi."),
        ("Novità 0.40.4",
         "Accendendo o spegnendo il Demiurgo, e cambiando preset col Demiurgo acceso, il volume va subito a quello dell'originale. Dal preset il Demiurgo prende solo curva e cuffia, non le funzioni salvate dentro."),
        ("Novità 0.40.3",
         "Demiurgo spento vuol dire spento: restano la cuffia, le tue bande e il volume. Prima tornavano accese da sole Brillantezza, Bassi+, Loudness e Supervisore.\nA 96 kHz il blocco audio dura il doppio: meno fermi. Se la correzione della cuffia è spenta, si legge accanto al suo nome."),
        ("Novità 0.40.2",
         "Foglio prove: ogni voto segna anche se il volume era pari all'originale, e quelli a volume diverso non contano in classifica. Il tasto Cuffia passa da 100% a 50% a niente, sempre a volume pari: prima «cuffia nuda» suonava più forte."),
        ("Novità 0.40.1",
         "Spegnendo il Demiurgo il volume resta quello di prima. Tornava il Livello vecchio, molto più basso."),
        ("Novità 0.40.0",
         "Foglio prove (menu Audio): ascolti, dai un voto da 1 a 10 e premi Segna. Suono, brano, uscita e ora li scrive EQPec. In fondo la classifica dei suoni. «Rimetti questo suono» torna a quello di una riga. «Copia tutto» lo copia come tabella.\nGare e confronti (Originale, A e B, cuffia senza correzione) stanno lì, non più nel menu Audio."),
        ("Novità 0.39.2",
         "Menu Audio più corto: in vista restano Dillo al Demiurgo ed Epidauro, il resto è in tre sottomenu: Demiurgo e Tiranno, Cuffia e memoria, Tecnico. Le scorciatoie sono le stesse."),
        ("Novità 0.39.1",
         "Dillo al Demiurgo (menu Audio): una finestrella con i tasti Squillante, Cupo, Troppi bassi, Pochi bassi, Voci lontane, Voci addosso e Va bene così. Ogni tasto sposta il suono di poco, a volume pari, e il Demiurgo lo impara subito per quella cuffia e quel genere."),
        ("Novità 0.39.0",
         "Il Demiurgo impara. Muovi le bande come ti piace: se le tieni 45 secondi, se le segna per quella cuffia e quel genere. Quando torna quel genere riparte da lì, piano, all'inizio del brano e a volume pari. Se correggi ancora, le scelte nuove contano di più. Menu Audio › «Cosa ha imparato il Demiurgo…» per vederlo o cancellarlo.\nArmoniche pari nel Demiurgo (menu Audio): un filo, un po' o tante, sempre uguali su ogni genere. Di serie: un po'.\nTiranno: i sapori della gara valgono la metà. Nel confronto veloce vince chi brilla di più, ma a lungo stanca. Dose piena nel menu Audio."),
        ("Novità 0.38.1",
         "Verifica: la frase sotto ai grafici adesso va d'accordo con le barre. Prima guardava solo il totale, che è comandato dai bassi, e diceva «non si sentono» con le barre rosse. Durante la gara la misura si ferma: passando da A a B segnava distorsioni che non c'erano."),
        ("Novità 0.38.0",
         "Epidauro (menu Audio): la cuffia diventa due casse in un luogo vero. Salotto, studio, jazz club, sala da camera, teatro, chiesa o il teatro greco all'aperto. Trascini le casse e te stesso sulla pianta. EQPec calcola i rimbalzi su pareti, pavimento e soffitto e come arrivano alle due orecchie. Il timbro e il volume restano quelli del disco. Spento di serie: lo accendi tu."),
        ("Novità 0.37.1",
         "Frequenza nativa: se al cambio di brano l'uscita non segue, EQPec riprova da solo. Se il DAC non ha quella frequenza, la riga in basso lo dice (per esempio «non ha 88,2 kHz») e l'uscita usa la metà o il doppio esatto."),
        ("Novità 0.37.0",
         "Gara dei sapori (menu Audio › Foglio prove, o Verifica › Test alla cieca): armoniche, bassi rotondi, sala, colpi e aria, uno alla volta contro il Demiurgo pulito, a volume pari e senza dire quale. Quelli che vincono due volte di fila diventano il Tiranno.\nEsporta il suono per il DAC vero: cuffia e bande in un file per CamillaDSP.\nUn video in pausa non lascia più il suo titolo quando suona altro; con Qobuz si legge a che brano della coda sei. Un brano Lossless con pochi acuti non viene più scambiato per streaming ridotto."),
        ("Novità 0.36.5",
         "La riga in basso dice il formato vero del brano di Musica: tipo, frequenza, bit e bitrate. Su macOS 11 prima non si leggeva, e «Frequenza: nativa» non poteva seguire il brano. Il bitrate del Lossless cambia di continuo e Musica non lo dichiara: quello con «circa» è una media stimata.\nTitolo e artista si vedono anche dagli altri programmi che li dicono al Mac (Qobuz, browser e altri), e i tasti del player li comandano."),
        ("Novità 0.36.4",
         "A e B ricordano anche Demiurgo, Tiranno e Supervisore: puoi tenere una cuffia su A e una su B e passare dall'una all'altra con un tasto solo. La prima volta li imposti a mano, poi tornano da soli."),
        ("Novità 0.36.3",
         "Tiranno ha un compito solo: voci e corde un passo avanti, 2 dB larghi attorno a 2 kHz, sopra a tutto quello che fa il Demiurgo. Tolte aria e attacco in più: non si sentivano. Entra subito, poi il volume si pareggia in circa un minuto."),
        ("Novità 0.36.2",
         "Spegnendo il Demiurgo tornavano la vecchia scala delle bande e la correzione della cuffia a zero. Adesso cuffia, bande e scala restano le tue. Se il profilo cuffia non vale per intero, accanto al nome c'è la percentuale. Puntini grigi sempre sulla scala giusta.\nTiranno: non abbassa più gli alti, che allontanavano i musicisti, e se le bande hanno già la presenza (come nel preset Gara) non ne aggiunge altra."),
        ("Novità 0.36.1",
         "Tiranno rifatto: porta i musicisti più avanti. Più presenza attorno a 2,5 kHz, colpi più netti, un po' d'aria. Via calore, armoniche, nastro e riflessi della Scena, che allontanavano. Volume pari al Mac."),
        ("Novità 0.36.0",
         "La gara: menu Audio › Foglio prove › Gara. Lo stesso brano in due modi, A e B, a volume pari e senza dirti quali: tu premi solo quale ti piace. Chi vince due volte resta, il resto si butta. Alla fine il tuo suono si salva come preset «Gara». Se la interrompi torna tutto com'era.\nTitoli e artisti troppo lunghi scorrono. Player più a sinistra."),
        ("Novità 0.35.4",
         "I tasti del player sono a sinistra, accanto al nome: in alto a destra li coprivano le notifiche del Mac."),
        ("Novità 0.35.3",
         "Bande: il puntino grigio su ogni cursore mostra quanto corregge il profilo della cuffia in quel punto. Il cursore resta tuo."),
        ("Novità 0.35.2",
         "Demiurgo: recupera anche il volume che toglie il profilo cuffia, se i picchi ci stanno. «Lascia passare l'aria» vale cuffia per cuffia: di serie solo per la CMF."),
        ("Novità 0.35.1",
         "Demiurgo: il volume si pareggia nei due sensi. Prima sapeva solo salire e finiva più forte dell'originale."),
        ("Novità 0.35.0",
         "Demiurgo nuovo: fa meno e meglio. Corregge la cuffia e i difetti veri del disco; se il disco è già a posto non lo tocca. Niente armoniche, nastro, scena e attacco: quelli arrivano solo col Tiranno.\nIl volume sale piano fino a pareggiare quello del Mac senza EQPec, solo se i picchi del brano ci stanno: nessuna compressione, e mai più forte dell'originale."),
        ("Novità 0.34.0",
         "Verifica › Distorsione › Test alla cieca › DAC contro DAC: scegli due DAC, ascoltali e prova a indovinare quale suona. A ogni cambio c'è lo stesso breve silenzio, così il passaggio non svela niente. Finita la prova torna il DAC di prima."),
        ("Novità 0.33.1",
         "Con Parmenide acceso le lucine delle pagine e degli Schermi restano accese: si spengono solo A, B, Demiurgo e Tiranno."),
        ("Novità 0.33.0",
         "Pagina DAC › Escludi i DAC (anche nel menu Audio): suona solo il DAC vero. Vince su tutti, Demiurgo e Tiranno compresi, finché non lo ripremi.\nIl Demiurgo accende il DAC virtuale solo quando il suo carattere si sente; se sarebbe trasparente lo tiene spento."),
        ("Novità 0.32.0",
         "Parmenide (Originale) comanda su tutti: quando lo premi gli altri tasti si spengono e aspettano. Premendo A, B, Demiurgo o Tiranno si torna a EQPec. Il volume dell'originale è pareggiato a orecchio con quello di EQPec: prima contava solo il Livello.\nPagina DAC › Fammi sentire: ingrandisce i difetti del DAC finché si sentono, per capire il carattere di ognuno."),
        ("Novità 0.31.0",
         "Più aria dei musicisti. La correzione della cuffia taglia meno fra 2,5 e 9,5 kHz, dove stanno respiri, dita e sala. Con classica, jazz, acustica e cinema gli automatismi lì tagliano poco e la Scena è più leggera: la sala è quella del disco. Il Tiranno ha un tetto di circa +6 dB.\nPer confrontare: menu Audio › Cuffia: lascia passare l'aria dei musicisti; Cuffia: correzione spenta."),
        ("Novità 0.30.2",
         "I nomi antichi sono scritti in oro."),
        ("Novità 0.30.1",
         "In alto il nome Tales (Talete di Mileto, il primo dei fisici). L'app si chiama sempre EQPec: coi nomi semplici torna scritto così."),
        ("Novità 0.30.0",
         "Pagina DAC nuova: la strada della musica dal brano alla cuffia, dove sta il DAC fra gli altri, che cosa fa al suono e se si sente davvero, un colpo visto da vicino e una spiegazione semplice. Clic su un punto della mappa per provare quel DAC.\nNomi di filosofi e condottieri anche nelle pagine nascoste."),
        ("Novità 0.29.0",
         "Demiurgo: brano per brano sceglie chi fa il tono (Filtri se il difetto è forte, Palette se è largo e moderato, Pultec se basta un tocco) e chi fa il colore (Armoniche o Timbro). Un comando solo per compito. Lo trovi scritto in Schermi e nel Diario.\nTiranno: lavorano tutti insieme, anche due volte sulla stessa cosa. Più effetto, meno fedeltà. Porta il Livello a −6 dB.\nNomi antichi anche per tutte le manopole della pagina Colore."),
        ("Novità 0.28.1",
         "Nella pagina Colore, quando decide lui, le manopole ferme a zero dicono «ci pensano i Filtri» e non più «tua»."),
        ("Novità 0.28.0",
         "Nomi antichi, con la parola semplice sotto: Timeo (Supervisore), Aristosseno (Equalizzatore), Archita (DAC), Zenone (Filtro), Pitagora (Armoniche), Empedocle (Colore), Filolao (Livello), Ippaso (Attacco), Archimede (Verifica), Parmenide (Originale), Demiurgo. Col mouse fermo leggi chi era.\nPer tornare ai soli nomi semplici: menu Vista › Nomi antichi."),
        ("Novità 0.27.0",
         "Tasto Demiurgo: EQPec gestisce tutto. Accende il Supervisore con ogni comando affidato a lui, compresi DAC e filtro, spegne le funzioni DSP rimaste accese a mano, porta il Livello almeno a −4 e poi lo abbassa da solo se serve. Restano a te la cuffia, le bande e il volume del Mac.\nLucina blu: decide tutto lui. Lucina ambra: qualcosa l'hai ripreso tu, premi per ridarglielo. Premuto con la lucina blu si spegne, e torna tutto com'era prima."),
        ("Novità 0.26.5",
         "In Ascolto, accanto alla manopola grande, c'è la riga arancione delle altre pagine: quanto esce in dB e chi toglie (cuffia, tetto, picchi)."),
        ("Novità 0.26.4",
         "Luci più forti: le tre sfere nella finestra DAC e Timbro e le lucine dei tasti."),
        ("Novità 0.26.3",
         "Finestra DAC e Timbro: «Tipo di DAC» mostra il DAC che suona davvero, anche se gli hai cambiato il filtro. Il segno S sul filtro c'è solo quando lo sceglie il Supervisore.\nPagina Colore: sotto le manopole a zero c'è scritto chi se ne occupa."),
        ("Novità 0.26.2",
         "Consigliere: se in un brano gli strumenti gravi non ci sono, non gonfia più i bassi. Se mancano di poco li rialza come prima.\nRapporto del Supervisore: il profilo cuffia e le tue bande non contano più come errori suoi.\nPagina Colore: la linea verde è quello che fanno i Filtri, la blu quello che fanno le manopole di questa pagina."),
        ("Novità 0.26.1",
         "In Ascolto, clic sul genere accanto alla manopola: «Decide lui», oppure Classica, Jazz, Acustica, Rock e gli altri. Se scegli tu un genere il Supervisore si spegne e le regolazioni restano ferme; «Decide lui» lo riaccende."),
        ("Novità 0.26.0",
         "DAC e Filtro: la prima voce è «Decide lui». Il Supervisore sceglie un DAC della lista e un filtro secondo il genere, e il nome compare con «lui:» davanti. Rock, metal e cinema: McIntosh. Pop: Mojo 2. Hip-hop: iFi. Elettronica: Hugo 2. Jazz: MSB. Classica e generi incerti: DAVE. Acustica: Denafrips Terminator. Parlato: DAC spento.\nDAC e filtro sono separati: puoi tenere il tuo DAC e lasciare a lui il filtro, o il contrario. Appena scegli un nome tu, quel comando torna tuo.\n«Personalizzato» non c'è più. «Su misura» vuol dire: regolazioni fatte a mano in Tutti i controlli del DAC."),
        ("Novità 0.25.0",
         "Tasto Schermi (in Ascolto): al posto delle lancette, due schermi. A sinistra i grafici: distorsione aggiunta, compressione (picchi nel tempo: segni ambra dove il limitatore schiaccia), dB e frequenze dal vivo, frequenze nell'ultimo minuto, armoniche, un colpo solo. A destra il brano: copertina e dati, testo, chi sta facendo cosa, comandi rapidi. Clic: pagina dopo. Tasto destro: pagina prima.\nIl testo si vede solo se è salvato nella tua libreria di Musica.\nPagina Colore: il grafico ora segue le manopole, con la musica dietro, e c'è una manopola piccola del Livello.\nIl tempo del brano scorre senza scatti."),
        ("Novità 0.24.0",
         "Tasto Colore: Palette, Bassi, Alti, Timbro, Armoniche e Nastro su quattordici manopole, con due grafici: la curva del colore e le armoniche aggiunte, misurate davvero.\nPagina DAC: il filtro e due grafici, gli alti e un colpo solo, con il DAC di prima in grigio.\nPultec: Avanzate › Pultec.\nIn Ascolto: col mouse fermo sul genere leggi i filtri in uso e cosa è acceso; Diario apre il diario del suono."),
        ("Novità 0.23.1",
         "Strumenti: una lancetta sola (OUT) e un triangolino blu per IN; perno con la sua copertura.\nManopola Filtro: i sette filtri digitali del DAC, dal più dolce al più preciso. Tono è ancora nell'elenco: clic sul nome.\nQuando EQPec toglie volume da solo il frontale scrive quanto e chi è stato.\nLa distorsione sta in Verifica › Distorsione."),
        ("Novità 0.23.0",
         "Tutte le pagine hanno l'aspetto del frontale, con lo stesso player in alto e gli stessi tasti in basso. Uscita, frequenza, ritardo e driver stanno in Avanzate › Audio Mac.\nLancette: il perno si vede e il movimento ha il peso di uno strumento vero.\nQuando cambia il DAC, il frontale lo scrive per qualche secondo con quello che ti puoi aspettare in dB.\nClic sulla manopola Armoniche: pari, dispari o miste.\nManopola grande: il puntino ambra e «frena» compaiono solo quando EQPec toglie volume da solo."),
        ("Novità 0.22.1",
         "Player più grande: titolo, artista, disco e barra del tempo (un clic sulla barra va in quel punto). I tasti: dall'inizio del disco, precedente, play e pausa, successivo.\nOgni strumento ha due lancette: blu IN (il brano prima di EQPec), nera OUT (dopo EQPec), con i numeri sotto.\nLe quattro manopole piccole le scegli tu: clic sul nome (o tasto destro) e prendi una funzione dall'elenco. Cambiare funzione non cambia il suono."),
        ("Novità 0.22.0",
         "La scheda Ascolto è un frontale hi-fi: due strumenti a lancetta (picchi, 0 = massimo), la manopola del Livello, quattro manopole per DAC, Tono, Armoniche e Scena, la curva e i tasti.\nManopole piccole: trascina su o giù, oppure scorri con due dita; doppio clic torna al valore di partenza. Clic su DAC: l'elenco. Clic sul genere: il Supervisore.\nIl tasto Originale fa sentire il brano senza EQPec allo stesso volume.\nLa scheda Analisi si chiama Verifica: Suoni nuovi, Prima/dopo, Solo."),
        ("Novità 0.21.1",
         "Le funzioni spente hanno il cursore grigio, e i controlli con lo zero al centro non sembrano più accesi a metà. La Diagnosi distorsione nomina anche armoniche, Timbro, nastro e DAC. Testi e schede non più tagliati."),
        ("Novità 0.21.0",
         "Sei schede al posto di sette sparse: Ascolto (cosa sta facendo EQPec, in parole), Equalizzatore (Bande e Filtri), DAC e colore, Spazio (Cuffia e Casse), Analisi (Analisi, Confronto, Solo) e Avanzate (tutto il DSP).\nDAC famosi: Philips, Sony, Denafrips, Holo, MSB, Chord, McIntosh, PS Audio, HiFi Rose, Eversolo, Topping, Geshelli, dCS, iFi. Sono modelli ispirati alle misure pubblicate, non copie. Quando ne scegli uno, il Supervisore lo lascia com'è.\nEQPec più leggero: i filtri lunghi del DAC fanno molti meno conti, con lo stesso suono (meno «fermi»).\nCorretto: un preset poteva portarsi dietro vecchi filtri automatici (per esempio un taglio dei bassi a 65 Hz) e fermare il Supervisore.\nUn solo comando per compito: il Supervisore corregge il tono solo coi Filtri; Palette, Pultec, Baxandall, Colore, Aria e i doppioni del DSP li usa solo se li metti su «Acceso, dosa lui»."),
        ("Novità 0.20.1",
         "La manopola resta dove la metti: «Volume giusto da solo» non la riporta più a zero. Clicca il numero sotto la manopola per scrivere i dB (Invio conferma, Esc annulla).\nManopola nuova in metallo blu notte, senza riquadro: puntino blu e numero blu = il livello scelto da te; puntino ambra e riga ambra = quello che esce davvero.\nDiario: una linea sola, sopra lo zero EQPec alza, sotto abbassa. Le decisioni sono scritte una volta per brano, coi numeri.\nIl Calore non si spegne e riaccende più a ogni brano. L'Attacco torna sotto controllo severo (0,3%)."),
        ("Novità 0.20.0",
         "Grafico: più alto, e le scritte hanno una fascia loro sopra le curve.\nOrologio agganciato (menu Audio): il ponte segue l'orologio delle cuffie e macOS non ricalcola il segnale. Lo stato è in alto, sotto PONTE; dice «agganciato» solo dopo averlo misurato, e se non ci riesce torna alla correzione di macOS.\nLoudness automatico (menu Audio): ora si vede anche nella scheda DSP, e «Spegni tutti» spegne anche lui.\nManopola: piccolo display scuro con cifre a LED, ambra quello che esce e blu quello scelto da te.\nDiario del suono: in alto una frase dice cosa suona, cosa cambia EQPec e se nell'ultimo minuto ha cambiato qualcosa da solo. Sotto, come si legge il grafico.\nFiltri liberi: col Supervisore non c'è più il tetto di 4 dB (arrivano a 12) e la somma degli automatismi può arrivare a +9 dB (era +6). Se il limitatore comprime, i rialzi scendono. Il Supervisore usa anche il Calore (pop, hip-hop, jazz, classica, acustica) e l'Attacco (anche rock, pop, hip-hop, elettronica; non metal e voce). Pultec e Baxandall dipendono dal genere e anche dal disco: più bassi o aria se ne ha pochi, un po' meno se ne ha troppi. Corretto: l'Attacco veniva spento per colpa delle armoniche e del nastro."),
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
         "Nella scheda Verifica, in basso a destra. Per 2,5 secondi EQPec va in Bypass e controlla se i campioni escono identici, bit per bit, a come arrivano dal ponte. Poi controlla il volume (se è applicato in digitale cambia i bit), il volume di Musica (deve stare al 100%) e l'orologio (finché il ponte e le cuffie hanno due orologi diversi, macOS ricalcola il segnale prima che arrivi a EQPec). Ogni punto ha ✓ o ✗ e dice cosa fare. In Bypass ora anche il dithering è saltato: prima, se era acceso, cambiava gli ultimi bit."),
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
