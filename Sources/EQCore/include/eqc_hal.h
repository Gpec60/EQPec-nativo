// EQPec: callback audio per Core Audio (macOS). Gira nel thread audio: niente lock, niente allocazioni.
#ifndef EQC_HAL_H
#define EQC_HAL_H
#ifdef __APPLE__
#include <CoreAudio/CoreAudio.h>
#include "eqcore.h"
#ifdef __cplusplus
extern "C" {
#endif
typedef struct eqc_hal eqc_hal;
// in_first / out_first: primo stream (dell'aggregato) da cui leggere / su cui scrivere.
eqc_hal *eqc_hal_create(eqc_engine *engine, int in_first_stream, int out_first_stream);
void eqc_hal_destroy(eqc_hal *h);
// volume applicato all'ingresso (0..100 lineare; 1 = intatto), con rampa di ~10 ms. Thread interfaccia.
void eqc_hal_set_volume(eqc_hal *h, float gain);
float eqc_hal_volume(eqc_hal *h);
// 0.44.0 massimo verso il DAC (lineare, 0..1; 1 = intatto): ultimo passo prima dell'uscita. now = 1: senza rampa, solo prima dell'avvio
void eqc_hal_set_trim(eqc_hal *h, float gain, int now);
unsigned long eqc_hal_callbacks(eqc_hal *h);
// picco d'ingresso (0..1) dall'ultima lettura
float eqc_hal_take_peak(eqc_hal *h);
// picco d'uscita (0..1) dall'ultima lettura
float eqc_hal_take_out_peak(eqc_hal *h);
// tono di prova 1 kHz (-20 dBFS) direttamente sull'uscita: 1 acceso, 0 spento
void eqc_hal_set_test_tone(eqc_hal *h, int on);
void eqc_hal_set_rate(eqc_hal *h, double rate);
// picchi per canale (0..1) dall'ultima lettura: in[2], out[2]
void eqc_hal_take_peaks(eqc_hal *h, float in_lr[2], float out_lr[2]);
// ultimi n campioni d'uscita (mono, dopo l'EQ) per lo spettro; n <= 8192
void eqc_hal_copy_recent(eqc_hal *h, float *dst, int n);
// ultimi n campioni d'ingresso (mono, prima dell'EQ)
void eqc_hal_copy_recent_in(eqc_hal *h, float *dst, int n);
/* 0.16.3 blocchi di 3 s per il misuratore di dinamica, 8 valori ciascuno: rms*sqrt2 ingresso L, R, uscita L, R, poi i picchi nello stesso ordine */
int eqc_hal_take_dr(eqc_hal *h, float *dst, int max_blocks);
/* 0.16.6 gli ultimi n campioni dei due canali, ingresso e uscita dello stesso tratto (per la misura in stereo) */
void eqc_hal_copy_recent_stereo(eqc_hal *h, float *inL, float *inR, float *outL, float *outR, int n);
/* 0.16.7 prova bit perfect: l'ingresso grezzo dal ponte (prima del volume) e l'uscita verso le cuffie, stesso tratto */
void eqc_hal_copy_bitcheck(eqc_hal *h, float *inL, float *inR, float *outL, float *outR, int n);
// salti bruschi fra un campione e il successivo (piu' di 0,5): 0 = ingresso, 1 = uscita, 2 = buchi (tratti di zeri esatti dentro la musica in ingresso)
// 3 = blocchi d'ingresso rovinati (3+ salti) ammutoliti dalla guardia; 4 = giri saltati dal Mac (il tempo dell'uscita fa un salto)
unsigned long eqc_hal_jumps(eqc_hal *h, int out);
// ultimi n fotogrammi d'ingresso grezzo, stereo interlacciato (max ~6 s); ritorna quanti
int eqc_hal_copy_capture(eqc_hal *h, float *dst, int n);
/// 0.48.0 gli ultimi n fotogrammi d'ingresso e d'uscita verso il DAC, stereo interlacciati; torna quanti ne ha copiati
int eqc_hal_copy_sample(eqc_hal *h, float *in, float *out, int n);
// tempo massimo di elaborazione di un giro (ms) dall'ultima lettura
float eqc_hal_take_max_ms(eqc_hal *h);
// 1 se l'uscita (stream out_first) esiste nell'aggregato
int eqc_hal_has_output(eqc_hal *h);
/* 0.13.7 modo separato (uscita Bluetooth): niente dispositivo aggregato. Un IOProc sul ponte mette l'ingresso in una
   coda, un IOProc sull'uscita la legge con un ricampionatore fine (sinc 32 punti) che tiene la coda a un livello fisso
   (corregge la differenza fra i due orologi, pochi ppm). Creare con eqc_hal_create(engine, 0, 0) e chiamare
   eqc_hal_split_setup prima di partire. */
void eqc_hal_split_setup(eqc_hal *h, int in_buffer_frames, int out_buffer_frames);
// livello della coda: medio (campioni), obiettivo (campioni), correzione (ppm), vuoti (coda finita), troppo piena
void eqc_hal_split_info(eqc_hal *h, double *fill, double *target, double *ppm, unsigned long *under, unsigned long *over);
OSStatus eqc_hal_ioproc_in(AudioObjectID inDevice, const AudioTimeStamp *_Nonnull inNow,
                        const AudioBufferList *_Nonnull inInputData, const AudioTimeStamp *_Nonnull inInputTime,
                        AudioBufferList *_Nonnull outOutputData, const AudioTimeStamp *_Nonnull inOutputTime,
                        void *_Nullable inClientData);
OSStatus eqc_hal_ioproc_out(AudioObjectID inDevice, const AudioTimeStamp *_Nonnull inNow,
                        const AudioBufferList *_Nonnull inInputData, const AudioTimeStamp *_Nonnull inInputTime,
                        AudioBufferList *_Nonnull outOutputData, const AudioTimeStamp *_Nonnull inOutputTime,
                        void *_Nullable inClientData);
OSStatus eqc_hal_ioproc(AudioObjectID inDevice, const AudioTimeStamp *_Nonnull inNow,
                        const AudioBufferList *_Nonnull inInputData, const AudioTimeStamp *_Nonnull inInputTime,
                        AudioBufferList *_Nonnull outOutputData, const AudioTimeStamp *_Nonnull inOutputTime,
                        void *_Nullable inClientData);
#ifdef __cplusplus
}
#endif
#endif
#endif
