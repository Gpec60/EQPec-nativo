// EQPec core DSP - API C usabile da Swift (e in futuro da Windows/Linux/DACsim).
// Regole: eqc_process gira nel thread audio e non blocca e non alloca mai.
#ifndef EQCORE_H
#define EQCORE_H
#ifdef __cplusplus
extern "C" {
#endif

#define EQC_BANDS 31
#define EQC_MAX_PARAM 64

typedef enum { EQC_PEAK = 0, EQC_LOWSHELF = 1, EQC_HIGHSHELF = 2, EQC_HIGHPASS = 3, EQC_LOWPASS = 4, EQC_NOTCH = 5 } eqc_type;

typedef struct {
    int type;        // eqc_type
    double freq;     // Hz
    double gain;     // dB
    double q;
    int enabled;
} eqc_filter;

typedef struct eqc_engine eqc_engine;

// Filtri (0.11.0): banco a parte, non tocca profilo cuffia e preset.
// slope: solo scaffali, pendenza S 0.1..1 (0 = usa q). order: solo passa-alto/passa-basso, 12, 24 o 48 dB/ottava
// (12 usa q, 24 e 48 sono Butterworth a piu' stadi in serie).
#define EQC_MAX_USER 12
typedef struct {
    int type;        // eqc_type
    double freq, gain, q;
    double slope;
    int order;
    int enabled;
} eqc_ufilter;

// EQ dinamico: una banda agisce solo quando la musica in quella zona supera la soglia.
typedef struct {
    int on;
    double freq, q;      // centro (Hz) e larghezza
    double thr_db;       // soglia (dBFS, misurata nella banda)
    double range_db;     // riduzione massima (dB, 0..12)
} eqc_dynband;

eqc_engine *eqc_create(double sample_rate);
void eqc_destroy(eqc_engine *e);

// Thread interfaccia: preparano i parametri e li pubblicano senza lock.
void eqc_set_sample_rate(eqc_engine *e, double sample_rate);
void eqc_set_graphic(eqc_engine *e, const double gains_db[EQC_BANDS]);
void eqc_set_param(eqc_engine *e, const eqc_filter *filters, int count, double profile_preamp_db);
void eqc_set_level(eqc_engine *e, double level_db);
/* 0.16.3 volume tolto per fare posto a quanto alza il Consigliere (dB, <= 0): cosi' le sue aggiunte non fanno lavorare il limitatore */
void eqc_set_advisor_preamp(eqc_engine *e, double db);
/* 0.16.3 ingresso abbassato quando il brano arriva sopra 0 dB (dB, <= 0) */
void eqc_set_input_trim(eqc_engine *e, double db);
void eqc_set_bypass(eqc_engine *e, int bypass);
// Limitatore: 0 spento, 1 morbido, 2 true-peak con anticipo (4 ms, trasparente), 3 valvolare, 4 nastro.
// soglia in dBFS (-12..0): sopra la soglia il limitatore lavora.
// 0.13.3, tutti puliti (stesso cuore true-peak, solo guadagno): 5 lento (rilascio 1,5 s, classica),
// 6 denso (rilascio 60 ms, piu' forte), 7 notte (prima abbassa piano le parti forti, 3:1 sopra soglia-15 dB).
enum { EQC_LIM_OFF = 0, EQC_LIM_SOFT = 1, EQC_LIM_TRUEPEAK = 2, EQC_LIM_TUBE = 3, EQC_LIM_TAPE = 4,
       EQC_LIM_SLOW = 5, EQC_LIM_DENSE = 6, EQC_LIM_NIGHT = 7 };
void eqc_set_limiter(eqc_engine *e, int type, double threshold_db);
// Presenza: campana larga attorno a 3 kHz (voci, strumenti "davanti"), -6..+6 dB.
void eqc_set_presence(eqc_engine *e, double db);

// Moduli DSP (tutti spenti = suono identico). Ordine: filtri (EQ, Presenza, Bassi, Acuti, Loudness,
// Anti-rombo, Alti morbidi, Anti-ronzio, Casse, Elettronica) -> Livello -> armoniche Elettronica -> Voce ->
// Bassi mono -> Bassi+ -> Ampiezza -> Crossfeed -> Ambiente -> De-esser -> Calore -> Brillantezza -> Punch ->
// Convoluzione -> Compressore -> Bilanciamento -> Limitatore.
typedef struct {
    int bass_on;     double bass_db;       // scaffale a 80 Hz, 0..+8 dB
    int loud_on;     double loud_strength; // 0..1
                     double mac_volume;    // 0..1 volume del Mac (tasti): piu' basso = piu' loudness
    int comp_on;     int comp_preset;      // 0 Dolce, 1 Serale, 2 Forte
    int xfeed_on;    int xfeed_level;      // 0 Leggero, 1 Medio, 2 Forte
    int width_on;    double width;         // 0 = mono, 1 = normale, 2 = largo
    int treble_on;   double treble_db;     // Acuti: scaffale a 10 kHz, -6..+6
    int hp_on;       double hp_freq;       // Anti-rombo: passa-alto 20..120 Hz
    int lp_on;       double lp_freq;       // Alti morbidi: passa-basso 6..20 kHz
    int hum_on;      int hum_mains;        // Anti-ronzio 50 o 60 Hz (+ 2a e 3a armonica)
    int bmono_on;                          // Bassi mono sotto 120 Hz
    int bplus_on;    double bplus;         // Bassi+ (armoniche dei bassi) 0..1
    int voice_on;    double voice_db;      // Voce: 2,5 kHz solo al centro, 0..8 dB
    int amb_on;      double amb;           // Ambiente (prime riflessioni) 0..1
    int dess_on;     double dess;          // De-esser 0..1
    int warm_on;     double warm_db;       // Calore (saturazione morbida) 0..12 dB
    int exc_on;      double exc;           // Brillantezza 0..1
    int punch_on;    double punch;         // Punch 0..1
    int bal_on;      double balance;       // Bilanciamento -1 (sinistra) .. +1 (destra)
    int elec_on;     double elec_amount;   // Elettronica 0..2 (1 = carattere pieno, 2 = esagerato) con i valori sommati di pre + finale:
    double elec_h2, elec_h3;               //   % di 2a e 3a armonica a -12 dBFS
    double elec_bass, elec_bloom, elec_pres, elec_air;  // dB a 70 Hz, 1,2 kHz, 3 kHz, 12 kHz
    double elec_zout;                      // dB a 90 Hz: gonfiore del basso (uscita valvolare ad alta impedenza)
    int spk_on;      int spk_n;  eqc_filter spk[6];     // Casse in cuffia: filtri del carattere
    int conv_on;     double conv_mix;      // Convoluzione: 0..1 (1 = solo convoluto)
    int agc_on;      double agc_amount;    // Livello intelligente: 0..1 (lento: sale 0,3 dB/s, scende 1 dB/s, max +-6 dB)
    double auto_bass, auto_treble;         // Auto-tono e Segui la musica: dB (calcolati dall'interfaccia, -6..+6)
    double delay_l_ms, delay_r_ms;         // Casse vere: ritardo di ogni canale 0..20 ms (sei piu' vicino a una cassa)
    int swap_lr;                           // scambia sinistro e destro
    // Studio (0.10.0) - tutto 0 = spento, suono identico
    int lin_on;                            // Preciso: EQ a fase lineare (stessa curva, piu' ritardo)
    int dyn_n; eqc_dynband dyn[4];         // EQ dinamico (fino a 4 bande)
    int align_on; double align_us;         // allineamento canali: >0 ritarda il destro, <0 il sinistro (microsecondi, max 2000)
    int ms_mode;                           // 0 sinistra/destra, 1 EQ solo al centro (Mid), 2 EQ solo ai lati (Side)
    int lim_comp;                          // compensa il livello del limitatore (acceso/spento = stesso volume percepito)
    int dither_bits; int dither_shape;     // 0 spento, 16 o 24 bit; noise shaping 0/1
    int bark_on;                           // 31 bande su scala di Bark (dell'udito) invece di 1/3 d'ottava
    double ceiling_db;                     // 0.10.1 tetto: il guadagno totale (curva + Livello) non supera mai questo valore (0, -3, -6...)
    double resp_air_db, resp_body_db;      // 0.13.1 Respiro: Aria (scaffale 12 kHz) e Corpo (scaffale 90 Hz + passa-alto 22 Hz), 0..4 dB
    int prot_on;                           // 0.13.6 protezione distorsione: abbassa piano solo il livello d'ingresso quando i picchi
                                           //   prima del limitatore lo farebbero lavorare troppo (o tagliare); mai sotto -12 dB
    int prot_manual; double prot_target;   // 0.13.10 protezione manuale: picco massimo voluto prima del limitatore (dBFS, -12..0); 0 = automatico
    // 0.13.9 Colore (tutto 0 = spento, suono identico; limiti prudenti, armoniche solo da sotto 5 kHz / 150 Hz)
    int sat_on;  int sat_type; double sat; // Saturazione: 0 valvola (2a armonica), 1 nastro (3a + colpo di basso + alti morbidi),
                                           //   2 trasformatore (solo i bassi); quantita' 0..1 (al massimo ~1% a -12 dBFS)
    int air_on;  double air;               // Aria: armoniche pari leggere da 5-10 kHz verso 10-20 kHz + scaffale 12 kHz (+2 dB), 0..1
    int rev_on;  int rev_room; double rev; // Riverbero: 0 stanza, 1 sala, 2 teatro, 3 chiesa; quantita' 0..1 (riverbero max -10 dB)
} eqc_dsp;
void eqc_set_dsp(eqc_engine *e, const eqc_dsp *d);
// riduzione del compressore (dB, <= 0) dall'ultima lettura
double eqc_take_comp_db(eqc_engine *e);
// guadagno attuale del Livello intelligente (dB)
double eqc_agc_db(eqc_engine *e);
// riporta il Livello intelligente a un valore (dB), es. dopo un riavvio dell'app
void eqc_set_agc_db(eqc_engine *e, double db);
// numeri non validi trovati e azzerati: fase (1 filtri, 2 moduli, 3 convoluzione, 4 compressore/livello, 5 limitatore), 0 = niente
int eqc_take_nan(eqc_engine *e, unsigned long *count);
// Convoluzione: risposta all'impulso gia' alla frequenza del dispositivo (1 o 2 canali, max 4 s).
// Thread interfaccia. Ritorna 0 se ok. len 0 = toglie la risposta.
int eqc_set_ir(eqc_engine *e, const float *left, const float *right, int len);
/* 0.38.0 Epidauro: due casse in un luogo, sentite in cuffia. Misure in metri: x = lungo la sala (0 = parete dietro le casse),
   y = larghezza. a_*: quanto assorbono pareti, pavimento e soffitto a 125, 250, 500, 1000, 2000, 4000 Hz (0..1).
   amount: quanta stanza (0 = solo casse, 1 = quella vera). Il timbro medio e il volume restano quelli del disco. */
typedef struct {
    double len, wid, hei;
    double sx[2], sy[2];          // casse: 0 sinistra, 1 destra
    double lx, ly;                // chi ascolta (guarda in mezzo alle casse)
    double a_wall[6], a_floor[6], a_ceil[6];
    int open_air;                 // all'aperto: niente coda
    double amount;
} eqc_room;
typedef struct { double rt60, first_ms, direct_db, dist; } eqc_room_info;
#define EQC_ROOMS 7
// luoghi pronti: 0 salotto, 1 studio, 2 jazz club, 3 sala da camera, 4 teatro, 5 chiesa, 6 Epidauro. 0 se ok
int eqc_room_preset(int i, eqc_room *r);
// Calcola il luogo e lo accende (puo' durare qualche secondo: NON nel thread audio, va bene uno qualsiasi degli altri).
// r = NULL lo spegne. Il passaggio e' morbido. Ritorna 0 se ok.
int eqc_set_room(eqc_engine *e, const eqc_room *r, double fs, eqc_room_info *info);
// ritardo del luogo (campioni) quando e' acceso
int eqc_room_latency(void);
// prove: le quattro risposte (cassa sinistra -> orecchio s, d; destra -> s, d). Ritorna quanti campioni (0 = errore)
int eqc_room_ir(double fs, const eqc_room *r, float *ll, float *lr, float *rl, float *rr, int maxlen, eqc_room_info *info);
// latenza aggiunta dalla convoluzione (campioni)
int eqc_conv_latency(void);
// libera la memoria delle risposte non piu' usate (chiamare ogni tanto dal thread interfaccia)
void eqc_housekeeping(eqc_engine *e);
double eqc_band_freq(int band);
// frequenza attuale di una banda grafica (ISO o Bark)
double eqc_graphic_freq(eqc_engine *e, int band);
/* 0.50.0 Tersite, in diretta. flags: 1 conta i picchi tagliati (il suono non cambia), 2 li ricostruisce (256 campioni di ritardo),
   4 abbassa il rumore di fondo del parlato di noise_db (circa 22 ms di ritardo), 8 rombo e vento, 16 volume costante,
   32 voce davanti (stesso ritardo del 4), 64 canali storti, 128 profondita' (la voce al centro resta asciutta). 0 = fermo. Thread interfaccia. Ritorna 0 se ok */
int eqc_set_tersite(eqc_engine *e, int flags, double noise_db);
/* volume costante: guadagno di adesso (dB). canali: 0 a posto, 1 sinistro muto, 2 destro muto, 3 sinistro piu' debole, 4 destro piu' debole */
double eqc_tersite_gain_db(eqc_engine *e);
int eqc_tersite_side(eqc_engine *e);
/* toni fissi da togliere (al massimo 8, n = 0 nessuno). Lavora solo con flags diverso da 0 */
void eqc_set_tersite_tones(eqc_engine *e, const double *hz, int n);
/* picchi tagliati trovati dall'ultima lettura e quanto spuntava il peggiore (dB, stima) */
unsigned long eqc_take_tersite(eqc_engine *e, double *worst_db);
// ritardo aggiunto da Preciso, Tersite e Allineamento (campioni, con le impostazioni attuali)
int eqc_extra_latency(eqc_engine *e);
// riduzione massima dell'EQ dinamico (dB, <= 0) dall'ultima lettura
double eqc_take_dyn_db(eqc_engine *e);
// compensazione attuale del limitatore (dB)
double eqc_lim_makeup_db(eqc_engine *e);
// abbassamento automatico (dB, <= 0) perche' la somma di tutto non superi il tetto
double eqc_headroom_db(eqc_engine *e);
// 0.13.6 protezione distorsione: quanto e' abbassato adesso il livello d'ingresso (dB, <= 0) e il picco prima del limitatore
// che la guida (dBFS, senza la protezione) e il limite che vuole rispettare (dBFS)
double eqc_protect_db(eqc_engine *e);
void eqc_protect_info(eqc_engine *e, double *peak_db, double *target_db);

void eqc_set_user(eqc_engine *e, const eqc_ufilter *filters, int count);
/* 0.13.8 Solo bande: suonano solo le finestre scelte (da lo a hi Hz, filtri Linkwitz-Riley 24 dB/ottava), il resto si spegne.
   on 0/1; use[i] 1 = finestra i in uso; listen -1 = tutte quelle in uso, 0..3 = solo quella. Passaggi morbidi (20 ms),
   le frequenze scivolano (50 ms): niente clic. Solo il ramo con EQPec (il Bypass resta com'e'). Thread interfaccia. */
#define EQC_SOLO_N 4
void eqc_set_solo(eqc_engine *e, int on, const double lo[EQC_SOLO_N], const double hi[EQC_SOLO_N], const int use[EQC_SOLO_N], int listen);
// Risposta (dB) di un solo gruppo, per le miniature: 0 bande + profilo, 1 DSP, 2 Filtri, 3 Impianto (casse + elettronica)
enum { EQC_GROUP_EQ = 0, EQC_GROUP_DSP = 1, EQC_GROUP_FILTERS = 2, EQC_GROUP_SYSTEM = 3 };
void eqc_group_response(eqc_engine *e, int group, const double *freqs, double *out_db, int n);
// Diagnosi (0.12.1): distorsione aggiunta = uscita meno ingresso passato per la STESSA catena lineare (filtri, curva,
// guadagno stimato, ritardo allineato). scratch: un motore di appoggio (eqc_create) usato solo qui. in/out: mono, n campioni.
// Ritorna la distorsione in % (ampiezza), -1 se non misurabile (silenzio). lag_out: ritardo trovato (campioni).
double eqc_distortion(eqc_engine *scratch, eqc_engine *src, const float *in, const float *out, int n, int *lag_out);

/* 0.13.0 frequenza nativa.
   eqc_pick_rate: la frequenza da dare all'uscita. ranges = coppie min,max (come AvailableNominalSampleRates).
   want supportata -> want; altrimenti la piu' vicina con rapporto intero (x2, /2, x4, /4: stessa famiglia 44,1 o 48,
   conversione semplice); se nessuna -> current. want <= 0 -> current. */
double eqc_pick_rate(double want, const double *ranges, int nranges, double current);
/* eqc_pick_format: il formato fisico migliore per quella frequenza e quei canali: piu' bit (float a 32 bit = 24 bit
   di mantissa, conta come 24,5). Ritorna l'indice, o -1 se nessuno va bene. */
/* 0.13.1 cosa entra davvero: bit del segnale stimati dalla griglia dei campioni (16, 24) su n campioni mono (L+R)/2.
   Ritorna 16 o 24 se almeno il 99% dei campioni non nulli sta sulla griglia, 0 se non si puo' dire (volume di Musica
   sotto il massimo, Sound Check, conversione di frequenza), -1 se silenzio. hf_db: energia sopra 22 kHz rispetto al
   totale (dB), solo se fs >= 88200 (altrimenti -200): oltre -70 dB = contenuto ad alta risoluzione. */
int eqc_estimate_input(const float *x, int n, double fs, double *hf_db);
// 0.13.11 diagnosi: quota di campioni (non zero) sulla griglia di 16 e di 24 bit, e quota di campioni non zero
void eqc_input_grid(const float *x, int n, double *f16, double *f24, double *nzfrac);
int eqc_pick_format(int n, const int *bits, const int *is_float, const double *rmin, const double *rmax, const int *channels,
                    double rate, int channels_wanted);
// 0.36.5 bitrate stimato (kbps) di questo tratto se fosse compresso senza perdita (tipo ALAC); 0 in silenzio
double eqc_lossless_kbps(const float *l, const float *r, int n, int bits, double fs);
// Risposta (dB) della curva attuale alle frequenze date: per il grafico.
void eqc_response(eqc_engine *e, const double *freqs, double *out_db, int n);
// Picco piu' alto della curva (dB): per suggerire il Livello.
double eqc_peak_gain(eqc_engine *e);

/* 0.14.0 DAC virtuale: dopo il limitatore, solo sul ramo con EQPec (il Bypass resta l'originale). Thread interfaccia. */
typedef struct {
    int on;
    int listen;      // 0 DAC, 1 diretto (stesso ritardo), 2 solo la differenza (+30 dB)
    int filter;      // 0 breve, 1 WTA 2048, 2 WTA 8192, 3 sinc troncata 8192, 4 fase minima, 5 lento, 6 NOS
    int converter;   // 0 binario, 1 segmentato, 2 segmentato + DWA, 3 segmentato + DEM casuale
    double amount;   // difetti: 0 ideale, 1 tipico, fino a 300
    int world;       // quale estrazione di errori
    int shape;       // noise shaping 0, 1, 2, 3, 5 (5 = molto spinto, stile pulse array)
    int dither;
    int bits;        // risoluzione del convertitore: 16, 20 o 24 (0 = 16)
    int stage;       // stadio d'uscita: 0 nessuno, 1 op-amp, 2 transistor classe A, 3 valvola, 4 trasformatore
    int afilter;     // filtro analogico d'uscita: 0 nessuno, 1 Bessel, 2 Butterworth, 3 Cebysev
    int character;   // 0.16.0 carattere (stile selettore dell'Hugo): 0 neutro, 1 caldo, 2 incisivo, 3 morbido
    // 0.21.0 numeri misurati (DAC famosi); tutti 0 = come prima
    int os;          // sovracampionamento a 44,1/48 kHz: 0 automatico (x8), 2, 4, 8, 16. A frequenze piu' alte si dimezza
    double h2, h3;   // 2a e 3a armonica a fondo scala, in % (se > 0 sostituiscono quelle dello stadio d'uscita)
    double noise_db; // rumore in uscita, dB rispetto a un seno a fondo scala (0 = nessuno in piu')
    double jit_ps;   // jitter correlato, ps picco-picco
} eqc_dac;
/* 0.21.0 DAC famosi: modelli ispirati ai numeri pubblicati. Non sono copie degli apparecchi. */
typedef struct {
    const char *name, *note, *source;   // note: cosa lo distingue; source: da dove vengono i numeri
    eqc_dac set;
    double thd_pct, sn_db;              // valori di riferimento (0 = non trovato: la taratura e' una stima)
} eqc_dac_model;
int eqc_dac_models(const eqc_dac_model **list);   // ritorna quanti sono
void eqc_set_dac(eqc_engine *e, const eqc_dac *d);
/* 0.14.0 Timbro (dal Miglioratore): prima del limitatore, solo sul ramo con EQPec. Quantita' 0..4. Thread interfaccia. */
typedef struct { int on; double colore, attacco, aria, scena; } eqc_timbre;
void eqc_set_timbre(eqc_engine *e, const eqc_timbre *t);
/* 0.14.0 Bypass allo stesso volume di EQPec (stesso guadagno, tetto compreso): il confronto non premia il piu' forte. */
void eqc_set_bypass_matched(eqc_engine *e, int on);   // 0.32.0 pareggia il volume percepito, non solo il Livello
double eqc_bypass_match_db(eqc_engine *e);            // quanto si muove l'originale per pareggiare (dB)
/* 0.15.0 Analogico (prima del limitatore, solo sul ramo con EQPec). Thread interfaccia. */
typedef struct {
    int on;
    int harm_type;          // armoniche: 0 spente, 1 pari, 2 dispari, 3 miste
    int harm_order;         // fino alla 2..9
    double harm_amount;     // 0..4 (2 = 1% sulla prima armonica)
    double harm_decay;      // dB in meno per ogni armonica successiva (0..12)
    int harm_band;          // 0 tutto, 1 bassi, 2 medi, 3 alti
    double bax_bass, bax_treble;   // toni Baxandall, dB (-12..12)
    int pul_low_f;          // Pultec bassi: 0 20 Hz, 1 30, 2 60, 3 100
    double pul_low_boost, pul_low_atten;   // 0..10
    int pul_high_f;         // Pultec alti: 0 3k, 1 4k, 2 5k, 3 8k, 4 10k, 5 12k, 6 16k
    double pul_high_boost, pul_high_bw;    // 0..10 (larghezza: 0 stretta, 10 larga)
    int pul_atten_f;        // 0 5k, 1 10k, 2 20k
    double pul_high_atten;  // 0..10
    int tape_on; double tape_drive; int tape_speed;   // nastro: saturazione 0..4, velocita' 0 = 15 ips, 1 = 30 ips
    double palette[6];      // 0.16.0 Palette: 22 Hz, 120 Hz, 500 Hz, 2,5 kHz, 6 kHz, 18 kHz (dB; estremi +-12, medi +-6)
} eqc_analog;
// 0.37.0 quanti dB (pesati come l'orecchio) aggiungono Timbro e Analogico a questo pezzo di musica: per pareggiare il volume nella gara dei sapori
// 0.45.3 volume pesato (dB) di questo pezzo di musica dopo il motore di prova «e» (mai quello che suona). -200 = silenzio
double eqc_music_db(eqc_engine *e, double fs, const float *l, const float *r, int n);
double eqc_flavor_db(double fs, const float *l, const float *r, int n, const eqc_timbre *t, const eqc_analog *a);
void eqc_set_analog(eqc_engine *e, const eqc_analog *a);
/* 0.15.0 Analisi (thread interfaccia): spettro in dBFS su nbins bande logaritmiche fra fmin e fmax (il massimo in ogni banda) */
void eqc_spectrum(const float *x, int n, double fs, float *db, int nbins, double fmin, double fmax);
/* 0.16.3 dinamica DR dai blocchi di eqc_hal_take_dr (n blocchi, 8 valori ciascuno). which: 0 ingresso, 1 uscita. -1 se troppo pochi */
double eqc_dr(const float *blocks, int n, int which);
/* 0.16.4 quanto EQPec cambia la dinamica (dB, negativo = schiaccia), blocco per blocco: i cambi di volume lenti non contano */
double eqc_dr_delta(const float *blocks, int n);
/* 0.16.7 prova Bypass bit perfect: % di campioni identici bit per bit fra ingresso e uscita (al ritardo giusto), -1 se silenzio */
double eqc_bitperfect(const float *inL, const float *inR, const float *outL, const float *outR, int n, int *lag_out, double *maxdiff_db);
/* 0.16.3 forma del DAC acceso (filtro digitale, filtro analogico, carattere), 0 dB a 1 kHz. Ritorna 0 se il DAC e' spento. Thread interfaccia */
int eqc_dac_response(eqc_engine *e, const double *freqs, double *out_db, int n);
/* 0.16.3 analisi del solo DAC: gli ultimi n campioni (al massimo 32768) che entrano nel DAC e che ne escono */
int eqc_dac_capture(eqc_engine *e, float *in, float *out, int n);
/* 0.16.11 forma di DAC, Palette e Analogico insieme (solo le parti che cambiano le frequenze), 0 dB a 1 kHz. 0 se tutto spento */
int eqc_color_response(eqc_engine *e, const double *freqs, double *out_db, int n);
/* come eqc_distortion_map, ma il riferimento e' solo il DAC ideale (stesso filtro): misura cio' che aggiunge il DAC. -2 se spento */
double eqc_dac_map(eqc_engine *scratch, eqc_engine *src, const float *in, const float *out, int n,
                   float *sig_db, float *res_db, int nbins, double fmin, double fmax);
/* 0.18.0 Analizzatore del DAC: segnali di prova nel solo DAC virtuale (con le impostazioni di e), come un banco di misura.
   Lento (qualche secondo con i filtri lunghi): chiamarlo fuori dal thread audio e dal thread interfaccia. Ritorna 0 se il DAC e' spento.
   Spettri in dB rispetto alla fondamentale (o al fondo scala), su EQC_AN_BINS bande logaritmiche 20 Hz - 20 kHz. */
#define EQC_AN_BINS 240
#define EQC_AN_IMP 256
#define EQC_AN_JT 240
typedef struct {
    double fs;
    double thd_pct, thdn_pct, thdn_db;      // tono 1 kHz a -1 dBFS
    double harm_db[8];                      // armoniche 2..9, dB sotto la fondamentale
    double even_odd_db;                     // (2a+4a+6a+8a) meno (3a+5a+7a+9a), dB: > 0 prevalgono le pari
    double imd_ccif_db, imd_smpte_db;       // intermodulazione: 19+20 kHz (CCIF), 60 Hz + 7 kHz 4:1 (SMPTE), dB sotto il segnale
    double noise_dbfs, dyn_range_db;        // rumore col silenzio (20 Hz - 20 kHz) e gamma dinamica (tono a -60 dBFS, AES17)
    double lin_err_db[3];                   // linearita': errore di livello a -60, -80, -100 dBFS
    double resp_20k_db, resp_10k_db, resp_ripple_db;   // risposta: a 20 e 10 kHz (rispetto a 1 kHz), ondulazione 20 Hz - 15 kHz
    double pre_ms, post_ms, pre_db;         // impulso: durata del pre-eco e del post-eco (sopra -60 dB), energia del pre-eco rispetto al totale
    double jt_spur_db, jt_ps, jt_floor_db;  // J-test (fs/4 + bit meno significativo a fs/192): riga laterale piu' alta, jitter stimato (ps rms), fondo vicino
    float spec1k[EQC_AN_BINS];              // spettro del tono 1 kHz (dB rispetto alla fondamentale)
    float specImd[EQC_AN_BINS];             // spettro della prova 19+20 kHz (dB rispetto a un tono)
    float imp[EQC_AN_IMP];                  // risposta all'impulso, picco al centro (ampiezza, picco = 1)
    float jt[EQC_AN_JT];                    // J-test: da fs/4 - 2 kHz a fs/4 + 2 kHz, dB rispetto alla portante
} eqc_dac_report;
int eqc_dac_analyze(double fs, const eqc_dac *d, eqc_dac_report *r);   /* d: le impostazioni del DAC (si usa una copia) */
/* mappa della distorsione: come eqc_distortion, piu' spettro dell'uscita e del residuo (cio' che EQPec aggiunge), in dBFS */
/* 0.16.6 come eqc_distortion e eqc_distortion_map, ma con i due canali: Scena, ampiezza e crossfeed non contano come suono aggiunto */
double eqc_distortion_stereo(eqc_engine *scratch, eqc_engine *src, const float *inL, const float *inR, const float *outL, const float *outR, int n, int *lag_out);
double eqc_distortion_map_stereo(eqc_engine *scratch, eqc_engine *src, const float *inL, const float *inR, const float *outL, const float *outR, int n,
                                 float *sig_db, float *res_db, int nbins, double fmin, double fmax);
double eqc_distortion_map(eqc_engine *scratch, eqc_engine *src, const float *in, const float *out, int n,
                          float *sig_db, float *res_db, int nbins, double fmin, double fmax);

// Thread audio: stereo, non interleaved. in e out possono coincidere.
void eqc_process(eqc_engine *e, const float *inL, const float *inR, float *outL, float *outR, int frames);
// Numero di campioni limitati dalla protezione (contatore, letto dall'interfaccia).
unsigned long eqc_clip_count(eqc_engine *e);
// riduzione massima del limitatore (dB, <= 0) dall'ultima lettura
double eqc_take_limiter_db(eqc_engine *e);
// campioni che hanno toccato 0 dBFS (clip vero) dall'avvio
unsigned long eqc_hard_clips(eqc_engine *e);
// guadagni reali dei 31 filtri grafici (per esportare in Equalizer APO) e loro Q
void eqc_graphic_filters(eqc_engine *e, double out_gains[EQC_BANDS]);
double eqc_graphic_q(void);
// Q di ogni banda grafica (0.5..8; NULL = tutte al valore normale 2.0) e lettura per l'esportazione
void eqc_set_graphic_q(eqc_engine *e, const double q[EQC_BANDS]);
void eqc_graphic_qs(eqc_engine *e, double out_q[EQC_BANDS]);

/* 0.43.0 Universo: onda gravitazionale di due corpi che si fondono (vedi universe.h). Masse in masse solari, viste da vicino; z = spostamento
   verso il rosso; dist_mpc = distanza; octave = di quante ottave alzare il suono (0 = altezza vera, stessa durata) */
typedef struct { double m1, m2, z, dist_mpc, max_seconds; int octave, neutron; } eqc_gw;
typedef struct { float freq, phase, sep, amp; } eqc_gw_point;   // uno ogni millesimo di secondo: Hz dell'onda, angolo dell'orbita, distanza (GM/c^2), ampiezza 0..1
typedef struct { double seconds, t_merge, f_start, f_peak, f_ring, tau_ms, m_final, spin, e_sun, strain, v_peak, orbits; } eqc_gw_info;
// ritorna i campioni (0 = errore). out/track possono essere NULL
int eqc_gw_make(const eqc_gw *g, double fs, float *out, int maxlen, eqc_gw_point *track, int maxtrack, int *ntrack, eqc_gw_info *info);
int eqc_gw_resample(const float *x, int n, double fs_in, double fs_out, float *y, int maxlen);

#ifdef __cplusplus
}
#endif
#endif
