import AppKit

/// 0.13.12: Guida in app (menu Guida › Guida di EQPec). Testo breve e semplice, in italiano.
enum Guida {
    static let sezioni: [(String, String)] = [
        ("Come si comincia",
         "1. Scegli l'uscita (cuffie, AirPods, casse) in basso a sinistra.\n2. Accendi EQPec con l'interruttore in alto.\n3. Fai partire la musica: il suono passa da EQPec.\nSe non senti niente, usa Odisseo › Audio Mac › Suona un tono. Se vuoi risentire la musica originale, premi Parmenide (⌘B): non spegne niente, salta solo l'effetto."),
        ("Le schede",
         "Bande: l'equalizzatore. Trascina i cursori (o i Punti) per alzare o abbassare le frequenze.\nDSP: effetti pronti (Calore, Bassi, Colore, Riverbero, limitatore…). Tutto è spento finché non lo accendi.\nFiltri: tagli e rialzi mirati, con il Consigliere che propone le correzioni.\nImpianto: cuffie, casse ed elettronica da cui far \"suonare come\".\nConfronto: mostra come la musica cambia tra ingresso e uscita.\nSolo: ascolti soltanto una finestra di frequenze, per capire cosa fa ogni zona.\nAnalisi: spettro, mappa dello sporco aggiunto e test alla cieca.\n⌘D apre la finestra DAC e Timbro (Timbro, Armoniche, Analogico, Palette, DAC)."),
        ("A e B, preset",
         "A e B sono due memorie dell'impostazione: si salvano da sole e puoi passare dall'una all'altra per confrontare (tasti 1 e 2).\n\"Salva\" sotto PRESET conserva un'impostazione con un nome; \"Esporta\" la salva in un file da portare altrove."),
        ("Volume, Livello e distorsione",
         "Volume (il cursore a destra, e i tasti del Mac): quanto forte ascolti. Lo decidi solo tu.\nLIVELLO (la manopola blu): compensa quello che tolgono la cuffia e le bande, perché EQPec suoni forte come l'originale. Col Demiurgo acceso, o con «Volume giusto da solo» nella Verifica, si regola da sola. Se la giri tu col Demiurgo spento, resta dove la metti. «Adatta», sotto alla manopola, la porta subito a volume pari.\n«volume pari», in basso a destra: EQPec e originale suonano forti uguali. Solo così un confronto vale.\nSe i picchi non ci stanno, il limitatore li ferma e il Livello scende da solo."),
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
        ("Novità 0.50.4",
         "Eraclito · Dal vivo: la scala a sinistra ha numeri e parole (forte, medio, piano, quasi niente), rispetto al punto più forte del brano. Passa il mouse sul grafico per leggere i valori di quella zona, per il disco e per Tales. Le barre IN e OUT hanno la scala in dB."),
        ("Novità 0.50.3",
         "Eraclito · Dal vivo: il titolo del brano non è più ripetuto e le spiegazioni dei colori stanno sopra il grafico, non sulle curve. Scala a sinistra: il volume vero di ogni zona in dB digitali, come le barre IN e OUT (0 è il massimo possibile); se Tales suona più piano del disco, adesso l'azzurro sta più in basso. Scala a destra (arancio): quanto Tales aggiunge o toglie a volume pari. Il riquadro della riga in basso non sembra più una richiesta."),
        ("Novità 0.50.2",
         "Sganci «ingresso rovinato»: una protezione di Tales scambiava i colpi forti dei dischi incisi alti per un guasto e azzerava il suono per un attimo. Adesso interviene solo su un guasto vero. La riga in basso mostra subito fermi e sganci e non viene più tagliata. Tersite: quando suona Musica non giudica più le note come rumore o ventole."),
        ("Novità 0.50.1",
         "Tersite: cinque caselle nuove, tutte spente finché non le accendi. Volume costante, Voce davanti (film stereo), Rombo e vento, Canali storti, Profondità."),
        ("Novità 0.50.0",
         "Odisseo › Tersite · Pulizia: ascolta il suono del Mac e lo ripara mentre suona. «Voce e video»: picchi tagliati, ronzio, fischi e rumore di fondo. «Musica»: solo picchi tagliati e ronzio. «Com'era» fa sentire la differenza. A ogni avvio è spento, e spento non cambia il suono."),
        ("Novità 0.49.9",
         "Frequenza nativa: la musica non stacca più. Se il brano nuovo ha un'altra frequenza, continua senza interruzioni e lo converte il Mac; l'uscita passa alla frequenza giusta solo a musica ferma, dopo qualche secondo di pausa."),
        ("Novità 0.49.8",
         "Il Demiurgo, il Supervisore e il Consigliere non accendono più Calore da soli: sui passaggi forti del jazz distorceva in modo udibile. Se ti piace puoi accenderlo tu in Pirro · DSP."),
        ("Novità 0.49.7",
         "Alti: sui dischi chiari di suo gli automatismi tolgono al massimo 4 dB in tutto (prima anche più di 10), e la correzione non li rialza contro il taglio.\nLa riga in basso conta a parte i cambi di frequenza: sono pause volute. «Sganci» sono solo le interruzioni vere. A brano nuovo Tales aspetta un attimo il formato giusto: una pausa sola, non due.\nIl genere «Brasiliana» (bossa, samba) è trattato come jazz, non più come Pop."),
        ("Novità 0.49.6",
         "Eraclito · Dal vivo: «OK automatico». Spento, Questo brano o Tutti i brani: ascolta 30 secondi e applica i suggerimenti da solo, a volume pari, senza premere Inizia né Applica. Annulla torna indietro. A ogni avvio è spento.\nUn preset col nome di una cuffia (per esempio IE 200) adesso porta la sua cuffia: prima restava quella scelta per ultima.\nPirro · DSP: le funzioni scelte dal Demiurgo si vedono, segnate «auto».\nDove l'originale è vuoto (video senza alti) niente più numeri falsi: compare un punto."),
        ("Novità 0.49.5",
         "Quando la Palette torna al Demiurgo si azzerano anche Profondità e Calore: prima, se li avevi mossi a mano, restavano fermi. E dopo «Ridai al Demiurgo» la proposta del Laboratorio si rifà col suono nuovo."),
        ("Novità 0.49.4",
         "Eraclito · Dal vivo: Palette, toni e nastro, DAC e Punti hanno ognuno la sua riga in «Chi aggiunge». Se hai mosso a mano DAC, Timbro, Armoniche, Palette, Nastro o Analogico, restano fermi per ogni brano e ogni cuffia: adesso un tasto te lo dice e li ridà al Demiurgo. Premendolo di nuovo tornano i tuoi valori."),
        ("Novità 0.49.3",
         "Cosa servirebbe e la correzione contano anche Palette, toni, Pultec e nastro: prima potevano chiedere bassi che la catena dava già. I profili cuffia importati da file valgono come correzione misurata, come quelli AutoEQ: Consigliere e Laboratorio non cercano più di compensarli. I cursori a orecchio invece contano sempre."),
        ("Novità 0.49.2",
         "Odisseo, pagina Alcmeone · Cuffia: nuovo cursore Medi (intorno a 700 Hz), fra Bassi e Presenza. Come gli altri va da −6 a +6 dB, a volume pari, e si ricorda per ogni profilo.\nEraclito · Dal vivo: la tabella «Chi aggiunge» guarda la zona intera, quindi vede anche i tagli stretti dei profili cuffia, e ha una riga in più, «Palette e colore»: quello che si misura e che le altre righe non spiegano (Palette, Pultec, nastro, armoniche, Timbro).\nTasto nuovo Fatto: quello che il Laboratorio chiedeva l'hai regolato tu a mano. Le tue regolazioni restano e su quel brano non chiede più niente, anche quando ci ritorni. Se non lo vuoi fare, Salta. Annulla toglie il segno, Applica pure.\nLe frequenze (50, 100, 200, 500, 1k, 2k, 5k, 10k) sono scritte sotto il grafico di Eraclito e negli altri grafici che ne mostravano solo tre."),
        ("Novità 0.49.1",
         "Eraclito · Dal vivo: le due curve sono messe a pari volume come lo sente l'orecchio. Prima contavano troppo i bassi, e aggiungerne un po' faceva scendere tutta la curva azzurra. Se l'azzurra resta sotto dai medi in su, Tales sta davvero dando più bassi e meno alti dell'originale."),
        ("Novità 0.49.0",
         "Meno fermi con i brani ad alta risoluzione (88,2, 96, 176,4 e 192 kHz): Tales ha più tempo per finire i calcoli di ogni pezzetto di musica. Il suono non cambia; arriva circa 20 millesimi di secondo più tardi, e il ritardo è dichiarato al Mac per tenere i video a tempo."),
        ("Novità 0.48.9",
         "Odisseo ha una pagina nuova, Eraclito · Dal vivo: Tales contro Parmenide a pagina intera, con grafico, chi aggiunge, cosa servirebbe e i tasti Applica, Stop, Annulla. Nella pagina Cuffia restano i tuoi bassi, presenza e alti.\nNessun giro a vuoto: la correzione del Laboratorio decide una volta sola per brano, dopo 30 secondi, cioè dopo il Consigliere. Consigliere, Demiurgo, Supervisore e Dioniso non la vedono e non reagiscono: niente ne compensa un'altra all'infinito, e non viene scambiata per distorsione.\nAnnulla torna indietro un passo alla volta (la correzione di un brano, Stop, Applica), finché ce ne sono: alla fine sei come prima del primo Applica. Un brano a cui hai tolto la correzione non se la riprende.\nCorrezione più prudente: al massimo 3 dB, metà della differenza dal tipico, e niente sotto i 2 dB. Misurando i tuoi campioni il tipico usato era più brillante dei dischi veri (alti circa 10 dB, presenza e bassi circa 4 dB): ora se ne tiene conto. Se un disco è molto lontano dal tipico (oltre 8 dB), è il suo carattere e non lo insegue. Le correzioni salvate prima si rifanno con la formula nuova.\nNella pagina Dal vivo il grafico mostra anche i due suoni veri: grigio Parmenide (l'originale), azzurro Tales a volume pari, con la scala a sinistra; la linea arancio sottile è la loro differenza, con la scala a destra.\nStop: la correzione resta solo sul brano in cui l'hai fermata; al brano dopo si toglie e non ne decide altre. Per ripartire, Applica.\nA ogni avvio di Tales la correzione parte spenta. Inizia: Tales ascolta ogni brano 30 secondi e ti propone cosa migliorare, senza cambiare niente; senza Inizia non c'è analisi. Applica al brano mette la proposta solo sul brano in ascolto (al brano dopo si toglie, e arriva la proposta nuova). «A tutti i brani» la mette e poi corregge da sola ogni brano nuovo (playlist), finché non premi Stop o Annulla. Stop ferma anche l'analisi.\nSalta: quel suggerimento no. Il brano resta senza correzione (anche se non era ancora decisa) e non se la riprende; con «A tutti i brani» si va avanti col prossimo. Ogni Salta riduce di un quarto la correzione di quella zona (bassi, presenza o alti) per i brani dopo, fino a un quarto del normale. Annulla toglie anche il Salta e quello che aveva imparato.\nLa correzione non combatte gli altri: non taglia quello che Consigliere, bande o profilo aggiungono se il disco va bene; taglia solo se è il disco ad averne troppo, e alza solo se gli manca."),
        ("Novità 0.48.3",
         "Nella finestra Tales contro Parmenide ci sono tre tasti. Applica: per ogni brano Tales ascolta 20 secondi e migliora quello che manca rispetto al tipico del genere e ai tuoi gusti (bassi, presenza, alti, fino a 4 dB), contando quello che profilo cuffia, filtri e DSP fanno già. Volume pari. Continua a finestra chiusa e ricorda la correzione di ogni brano. Stop: la ferma com'è. Annulla: torna come prima. Cosa sta facendo lo vedi nella finestra, nella riga in basso di Tales e nel Diario."),
        ("Novità 0.48.2",
         "Laboratorio → Tales contro Parmenide, dal vivo: una finestra a parte che misura mentre ascolti quanto Tales cambia il suono banda per banda, chi lo cambia (profilo cuffia, filtri, bande, DSP, Dioniso) e che cosa servirebbe per quel disco e quel genere. Misura solo mentre è aperta. Inoltre: Consigliere, DSP automatici e Dioniso non alzano più presenza e alti che il tuo profilo cuffia alza già; la cuffia scelta a mano resta per quell'uscita anche se cambiano setup, A/B o preset; il simulatore DAC, dalla prima accensione, ritarda sempre uguale e non sposta più il suono quando si accende o si spegne."),
        ("Novità 0.48.1",
         "Sotto la ricerca cuffie c'è «Alti cuffia»: da 0 a −4 dB abbassa gli alti del profilo cuffia sopra i 4 kHz, a volume pari. Il profilo salvato non cambia e la scelta resta legata a quella cuffia."),
        ("Novità 0.48.0",
         "Laboratorio → Registra campione (Cmd+Opzione+R): salva gli ultimi 20 secondi sulla Scrivania, nella cartella «Campioni Tales». Due file dello stesso istante: «entrata», il brano come lo manda il Mac (come Parmenide), e «uscita», come lo manda Tales al DAC. In più un foglio con le regolazioni del momento."),
        ("Novità 0.47.4",
         "De-esser ed EQ dinamico non si riaccendono più a inizio brano: li usa solo se il brano li chiede davvero, dopo 20 secondi di ascolto."),
        ("Novità 0.47.3",
         "Se un brano ha pochissimi alti, il Consigliere non li inventa più: al massimo +4 dB, e meno se mancano davvero (prima arrivava a +11,5 e portava su il fruscio). De-esser ed EQ dinamico non restano più accesi dopo un passaggio da «Acceso fisso» a «Decide lui»."),
        ("Novità 0.47.2",
         "Il rapporto non dà più per giusti i filtri che tagliano gli alti di un brano già spento, e non scrive «0,00%» quando la misura non è stata fatta. Se all'inizio di un brano il Consigliere taglia medi-alti, alti o sibilanti e poi il brano risulta spento, toglie quei tagli. Lo stesso per De-esser ed EQ dinamico."),
        ("Novità 0.47.0",
         "Demiurgo e Supervisore scelgono da soli i DSP, una volta per brano, dal genere e da quello che misurano: per esempio Ambiente, Riverbero e Respiro sulla classica. Il volume resta pari. Dalla freccina sul tasto Demiurgo scegli la dose (Spenti, Poca, Media, Tanta) e quali può usare. Nel Supervisore il DSP va su «Decide lui»."),
        ("Novità 0.46.2",
         "Il rapporto del Supervisore non dice più «si sente sporco» quando i suoni aggiunti sono le armoniche scelte da te. Se ce ne sono molte di più, lo segnala ancora."),
        ("Novità 0.46.1",
         "Se esci da Tales con un DAC che il Mac non sa regolare (per esempio l'iFi) e il volume non è al massimo, un avviso ti dice di quanto salirebbe il suono e ti fa abbassare prima la manopola."),
        ("Novità 0.46.0",
         "Con un DAC che il Mac non sa regolare (per esempio l'iFi), il tasto Acceso ora spegne a volume pari: la musica passa com'è, senza filtri né DSP, e Tales tiene solo il volume. Se invece esci da Tales, il volume non lo tiene più nessuno: abbassa prima la manopola del DAC."),
        ("Novità 0.45.9",
         "Le caselle «può usare» valgono davvero: Consigliere e Supervisore possono accendere le funzioni spuntate, quando il brano le chiede. De-esser ed EQ dinamico abbassano i passaggi duri: se non li vuoi, togli la spunta. Nel Supervisore il DSP va messo su «Decide lui»."),
        ("Novità 0.45.7",
         "Il Consigliere decide i filtri solo dopo 20 secondi di musica sentita. Se aveva tagliato i bassi e poi il brano risulta magro di bassi, toglie il taglio."),
        ("Novità 0.45.6",
         "Supervisore e Consigliere ascoltano anche i brani che cominciano molto piano: prima restavano «in ascolto» finché la musica non si alzava."),
        ("Novità 0.45.5",
         "Quando accendi Dioniso ti propone i DSP adatti al brano e aspetta il tuo sì: Va bene, Scelgo io, Senza DSP o Annulla. Se metti le spunte tu, usa le tue senza chiedere; per tornare alle proposte scegli «Proponi tu, e chiedimi» nel menu della freccina. Ambiente e Riverbero sono molto più presenti."),
        ("Novità 0.45.4",
         "Sul tasto Dioniso c'è una freccina in alto a destra: un clic normale lì apre l'elenco dei DSP da spuntare. Il clic destro sul tasto fa la stessa cosa."),
        ("Novità 0.45.3",
         "Dioniso accende anche i DSP, e quali lo scegli tu: clic destro sul tasto Dioniso e metti le spunte. Il menu si riapre finché non clicchi fuori. A ogni grado aumenta la dose. All'inizio ci sono Bassi+, Punch e Respiro. Quando spegni Dioniso si spengono anche loro; i DSP che avevi acceso tu restano. Schermi: il grafico della distorsione arriva al 10%, prima finiva all'1%."),
        ("Novità 0.45.2",
         "Schermi: clic su un pallino e il grafico va a quella pagina. Clic nel resto dello schermo: pagina dopo, come prima."),
        ("Novità 0.45.1",
         "La lucina di Dioniso e il nome del grado si aggiornano su ogni pagina, non solo in Ascolto. Lo stesso per le lucine che si spengono con Parmenide."),
        ("Novità 0.45.0",
         "Tasto Dioniso: esagera. Ogni clic un grado in più: Allegro, Ebbro, Baccanale, poi si spegne. Bassi, aria, colpi, scena, armoniche pari fino all'ottava e nastro. È uno strato sopra al tuo suono: le tue regolazioni non cambiano e quando lo spegni torna tutto come prima. Il volume resta pari e il limitatore resta acceso. Il Demiurgo non impara e non giudica mentre Dioniso è acceso."),
        ("Novità 0.44.1",
         "Il Diario del suono è rifatto. Scrive solo i cambi che si possono sentire, in dB, con chi li ha fatti e perché. In alto risponde a tre domande: che cosa suona, che cosa fa Tales rispetto al disco e da dove viene (cuffia, Bande, Demiurgo), che cosa è cambiato nell'ultimo minuto. Se la differenza è del disco, lo dice. Il Supervisore non dice più di ridurre le armoniche che hai scelto tu: non lo faceva davvero."),
        ("Novità 0.44.0",
         "Protezione dalla saturazione per qualunque dispositivo. Il limitatore lascia sempre almeno 1 dB di margine. Con un clic sulla riga in basso scegli il Massimo verso il DAC: 0, −3, −6 o −10 dB. Abbassa tutto insieme, senza schiacciare i colpi, e Tales lo ricorda per ogni dispositivo. Serve quando dopo il DAC c'è un ampli che distorce. Nello stesso menu c'è la Scheda del dispositivo: che cos'è, quanta tensione dà e che cosa conviene."),
        ("Novità 0.43.2",
         "La riga in basso dice dove sta suonando (per esempio Built-in Output, iFi, JCally). Un clic sulla riga apre l'elenco delle uscite, da qualsiasi pagina."),
        ("Novità 0.43.1",
         "Solo correzioni. Cambiando il filtro del DAC mentre suona la musica, in casi rari Tales poteva fare un colpo o chiudersi: non succede più. Se Musica si blocca, Tales non si blocca con lei. La lettura della frequenza dei brani riparte da sola. Il registro vecchio si conserva."),
        ("Novità 0.43.0",
         "Menu Laboratorio, prima voce: Universo. Ascolti due buchi neri che si fondono, con le masse vere di cinque eventi o con quelle che scegli tu, e vedi lo spazio che ondeggia. Per il primo evento c'è anche la registrazione vera di LIGO, che si scarica dal sito pubblico gwosc.org. L'onda calcolata usa le equazioni di Einstein approssimate; la fusione finale è un modello semplice. La musica va in pausa e poi riprende."),
        ("Novità 0.42.2",
         "Quando un brano cambia frequenza (per esempio da 44,1 a 96 kHz) l'audio ripartiva due volte: ora una sola, e più in fretta. La fine sfumata dei dischi a 16 bit non viene più scambiata per un buco."),
        ("Novità 0.42.1",
         "La riga in basso conta anche gli sganci: quante volte il suono si è interrotto negli ultimi 30 minuti, a che ora e perché. Prima mostrava solo i fermi dichiarati dal Mac, e un riavvio dell'audio ne azzerava il conto. Gli sganci restano anche nel Diario. Se l'audio non riparte, EQPec riprova tre volte; se non ci riesce, la musica torna a passare direttamente dal Mac invece di restare muta."),
        ("Novità 0.42.0",
         "La copertina del disco nel lettore, su tutte le pagine. La dà Musica; se non ce l'ha, EQPec la cerca nel catalogo pubblico di Apple con artista e titolo del disco. Se non è sicuro che sia quella giusta, non la mostra."),
        ("Novità 0.41.2",
         "«Volume giusto da solo» tiene il volume pari anche a Demiurgo spento. Se giri tu la manopola LIVELLO resta dove la metti; «Adatta» la rimette in automatico."),
        ("Novità 0.41.1",
         "Misura dei suoni nuovi (Verifica) corretta: guardava un pezzo di musica troppo corto e a 96 kHz segnava fino a 1% anche quando non c'era niente. Adesso aspetta che Livello e filtri siano fermi. L'Attacco viene spiegato a parte: rende i colpi più netti, non è distorsione.\nCon Parmenide acceso il limitatore dice che è a riposo."),
        ("Novità 0.41.0",
         "Revisione di tutto. Volume: cuffia, preset, memorie A e B, uscita e disco restano pari all'originale; «Adatta» porta a volume pari anche in su; al posto di OUT−IN si legge «volume pari» o di quanto è diverso, come lo sente l'orecchio.\nCol Demiurgo acceso non rientrano più funzioni vecchie da preset, memorie, dischi e uscite. La «cuffia nuda» torna normale quando cambi cuffia, preset o accendi il Demiurgo.\nAl primo avvio, una volta sola, spegne le funzioni DSP rimaste accese dalle versioni prima e porta il volume pari. La memoria B non viene toccata.\nI fermi contano gli ultimi 5 minuti. Epidauro pesa la metà. Voci tagliate e numeri sovrapposti a posto. Guida accorciata: via le novità più vecchie della 0.36."),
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
        ("Supervisore (0.17.0)",
         "Clic su «Supervisore» sotto la manopola LIVELLO. Ascolta il brano, riconosce il genere da solo (come il Consigliere) e guida gli scenari che gli lasci: Filtri, DSP, DAC, Timbro, Armoniche, Palette, Nastro.\nOgni scenario ha quattro livelli: Spento fisso (resta spento), Decide lui (lo accende, lo spegne e lo regola), Acceso, dosa lui (sempre acceso, lui decide quanto), Acceso fisso (resta come lo regoli tu). Se muovi tu un controllo, quello scenario passa ad Acceso fisso.\nRegole: non accende mai compressore, loudness o livello automatico; non tocca il volume; cambia piano (il genere cambia solo se resta uguale 15 secondi). Controlla la dinamica: se scende, toglie prima il nastro, poi armoniche e colore, poi il DSP. Spento, torna tutto come prima."),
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
