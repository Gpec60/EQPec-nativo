// Tersite: analisi e riparazione dell'audio, su file interi. Nessuna libreria esterna.
#pragma once
#ifdef __cplusplus
extern "C" {
#endif
#define TERS_BANDS 30   // terzi d'ottava, 25 Hz - 20 kHz
#define TERS_TONES 8
typedef struct {
    double seconds, peak_db, lufs;      // picco (dBFS) e volume percepito (ITU-R BS.1770, -99 = silenzio)
    double level_db, level_a_db;        // livello medio, senza e con pesatura A (dB rispetto al fondo scala)
    double max_a_db;                    // il secondo piu' forte, pesato A
    double noise_db, speech_db;         // fondo (il 10% piu' silenzioso) e parti forti (95%), dBFS
    int clips; double clip_worst_db;    // picchi tagliati e quanto spuntava il peggiore (stima)
    int tones; double tone_hz[TERS_TONES], tone_db[TERS_TONES];   // toni sempre presenti: frequenza e quanto escono dal resto
    int hum;                            // 50 o 60 se ci sono la rete elettrica o le sue armoniche, 0 = no
    double band_db[TERS_BANDS];         // livello medio in ogni terzo d'ottava (dBFS)
    double band_a_db[TERS_BANDS];       // lo stesso pesato A: quanto conta per l'orecchio
} ters_report;
typedef struct {
    int declip;     // ricostruisce i picchi tagliati
    int tones;      // toglie i toni sempre presenti (ronzio, ventole)
    int noise;      // rumore di fondo: 0 no, 1 poco (6 dB), 2 medio (12), 3 forte (18). Solo per il parlato
    int level;      // porta il volume a -16 LUFS, picchi sotto -1 dB
} ters_opts;
double ters_band_hz(int i);
int ters_analyze(const float *l, const float *r, long n, double fs, ters_report *out);
// lavora sul posto. progress (0..1) puo' essere NULL. Ritorna 0 se ok. gain_db: quanto ha cambiato il volume generale
int ters_process(float *l, float *r, long n, double fs, const ters_opts *o, double *gain_db, void (*progress)(double, void *), void *ctx);
#ifdef __cplusplus
}
#endif
