#include <algorithm>
#ifdef __APPLE__
#include "eqc_hal.h"
#include <atomic>
#include <cmath>
#include <cstring>
#include <chrono>
#include <new>
#include "split.h"
#include "guard.h"

namespace { const int kChunk = 1024; const int kRing = 65536; const int kCap = 1 << 20; }   // 0.48.0 ~24 s a 44,1 kHz (campioni da confrontare)

struct eqc_hal {
    eqc_engine *engine;
    int in_first, out_first;
    float L[kChunk], R[kChunk];
    std::atomic<unsigned long> callbacks;
    std::atomic<float> peak;
    std::atomic<float> outPeak;
    std::atomic<int> tone;
    std::atomic<int> hasOut;
    double phase;
    std::atomic<float> pin[2], pout[2];
    float ring[kRing], ringIn[kRing];
    float sInL[kRing], sInR[kRing], sOutL[kRing], sOutR[kRing];
    // 0.16.8 prova bit perfect: ingresso grezzo dal ponte (prima del volume) e uscita, 1,5 s (il ritardo di EQPec puo' superare 0,2 s col Preciso)
    static constexpr int kBit = 65536;
    float rawL[kBit], rawR[kBit], bOutL[kBit], bOutR[kBit];   // 0.16.6 i due canali, per la misura in stereo
    std::atomic<unsigned long> jumpIn, jumpOut, holes;
    int zeroRun; float lastNZ;
    std::atomic<unsigned long> skips; double wantTime;   // 0.42.1 giri saltati: il tempo dell'uscita ha fatto un salto
    std::atomic<unsigned long> guards;   // blocchi d'ingresso rovinati e ammutoliti
    int guardHold; float guardGain; eqguard::Guard guard;
    float cap[2 * kCap]; std::atomic<unsigned> cpos;   // ultimi ~24 s d'ingresso (per il file del colpo e i campioni)
    float capOut[2 * kCap];   // 0.48.0 la stessa finestra all'uscita verso il DAC, stessi indici
   // buchi: tratti di zeri esatti dentro musica
    std::atomic<float> maxMs;   // tempo massimo di un giro (ms) dall'ultima lettura   // salti bruschi (colpi) in ingresso e in uscita
    float lastIn[2], lastOut[2];
    std::atomic<unsigned> wpos;
    double rate;
    std::atomic<float> volTarget; float volNow; float G[kChunk];   // volume (tasti del Mac) applicato qui, con rampa
    std::atomic<float> trimTgt; float trimNow;   // 0.44.0 massimo verso il DAC: dopo tutto il resto, quindi non cambia ne' i sapori ne' le misure
    // 0.13.7 modo separato (Bluetooth): coda fra l'IOProc del ponte e quello dell'uscita
    eqsplit::Queue q;
    float sx[2 * 16384];
    float tL[kChunk], tR[kChunk];
    // 0.16.3 misuratore di dinamica: blocchi di 3 s (ingresso L, R, uscita L, R: somma dei quadrati e picco)
    double drSum[4]; float drPk[4]; long drN;
    float drBlk[64][9]; std::atomic<unsigned> drW; unsigned drR;
};
static eqsplit::Table gSplitTable;

extern "C" {

eqc_hal *eqc_hal_create(eqc_engine *engine, int in_first, int out_first) {
    eqc_hal *h = new (std::nothrow) eqc_hal();
    if (!h) return nullptr;
    h->engine = engine; h->in_first = in_first < 0 ? 0 : in_first; h->out_first = out_first < 0 ? 0 : out_first;
    h->skips.store(0); h->wantTime = -1; h->trimTgt.store(1.f); h->trimNow = 1.f;
    h->callbacks.store(0); h->peak.store(0); h->outPeak.store(0); h->tone.store(0); h->hasOut.store(0); h->phase = 0; h->rate = 48000; for (int c = 0; c < 2; c++) { h->pin[c].store(0); h->pout[c].store(0); } std::memset(h->ring, 0, sizeof(h->ring)); std::memset(h->ringIn, 0, sizeof(h->ringIn)); h->jumpIn.store(0); h->jumpOut.store(0); h->holes.store(0); h->zeroRun = 0; h->lastNZ = 0; h->guards.store(0); h->guardHold = 0; h->guardGain = 1; h->cpos.store(0); std::memset(h->cap, 0, sizeof(h->cap)); std::memset(h->capOut, 0, sizeof(h->capOut)); h->maxMs.store(0); h->lastIn[0] = h->lastIn[1] = h->lastOut[0] = h->lastOut[1] = 0; h->wpos.store(0); for (int i = 0; i < 4; i++) { h->drSum[i] = 0; h->drPk[i] = 0; } h->drN = 0; h->drW.store(0); h->drR = 0; h->volTarget.store(0.f); h->volNow = 0.f;   // muto finche l'app non ha letto i volumi
    return h;
}
void eqc_hal_destroy(eqc_hal *h) { delete h; }
void eqc_hal_set_volume(eqc_hal *h, float gain) {
    if (!h) return;
    if (!(gain >= 0.f)) gain = 0.f;          // anche NaN -> 0
    if (gain > 100.f) gain = 100.f;          // mai piu' di +40 dB (solo per compensare un vecchio driver)
    h->volTarget.store(gain, std::memory_order_relaxed);
}
void eqc_hal_set_trim(eqc_hal *h, float gain, int now) {
    if (!h) return;
    if (!(gain > 0.f)) gain = 1.f;
    if (gain > 1.f) gain = 1.f;               // puo' solo abbassare
    h->trimTgt.store(gain, std::memory_order_relaxed);
    if (now) h->trimNow = gain;               // solo prima dell'avvio
}
float eqc_hal_volume(eqc_hal *h) { return h ? h->volTarget.load(std::memory_order_relaxed) : 0.f; }
unsigned long eqc_hal_callbacks(eqc_hal *h) { return h ? h->callbacks.load(std::memory_order_relaxed) : 0; }
float eqc_hal_take_peak(eqc_hal *h) { return h ? h->peak.exchange(0.f, std::memory_order_relaxed) : 0.f; }
float eqc_hal_take_out_peak(eqc_hal *h) { return h ? h->outPeak.exchange(0.f, std::memory_order_relaxed) : 0.f; }
void eqc_hal_set_test_tone(eqc_hal *h, int on) { if (h) h->tone.store(on ? 1 : 0, std::memory_order_relaxed); }
void eqc_hal_take_peaks(eqc_hal *h, float *i, float *o) {
    for (int c = 0; c < 2; c++) { i[c] = h ? h->pin[c].exchange(0.f) : 0; o[c] = h ? h->pout[c].exchange(0.f) : 0; }
}
void eqc_hal_copy_recent(eqc_hal *h, float *dst, int n) {
    if (!h || n <= 0) return;
    if (n > kRing) n = kRing;
    unsigned w = h->wpos.load(std::memory_order_acquire);
    for (int k = 0; k < n; k++) dst[k] = h->ring[(w - (unsigned)n + (unsigned)k) & (kRing - 1)];
}
void eqc_hal_copy_bitcheck(eqc_hal *h, float *inL, float *inR, float *outL, float *outR, int n) {
    if (!h || n <= 0) return;
    if (n > eqc_hal::kBit) n = eqc_hal::kBit;
    unsigned w = h->wpos.load(std::memory_order_acquire);
    for (int k = 0; k < n; k++) { unsigned i = (w - (unsigned)n + (unsigned)k) & (eqc_hal::kBit - 1); inL[k] = h->rawL[i]; inR[k] = h->rawR[i]; outL[k] = h->bOutL[i]; outR[k] = h->bOutR[i]; }
}
void eqc_hal_copy_recent_stereo(eqc_hal *h, float *inL, float *inR, float *outL, float *outR, int n) {
    if (!h || n <= 0) return;
    if (n > kRing) n = kRing;
    unsigned w = h->wpos.load(std::memory_order_acquire);   // una sola lettura: ingresso e uscita dello stesso tratto
    for (int k = 0; k < n; k++) { unsigned i = (w - (unsigned)n + (unsigned)k) & (kRing - 1); inL[k] = h->sInL[i]; inR[k] = h->sInR[i]; outL[k] = h->sOutL[i]; outR[k] = h->sOutR[i]; }
}
int eqc_hal_take_dr(eqc_hal *h, float *dst, int max_blocks) {
    if (!h || !dst || max_blocks <= 0) return 0;
    unsigned w = h->drW.load(std::memory_order_acquire);
    if (w - h->drR > 64) h->drR = w - 64;
    int n = 0;
    while (h->drR != w && n < max_blocks) { if (h->drBlk[h->drR & 63][8] == 0.f) { for (int i = 0; i < 8; i++) dst[8 * n + i] = h->drBlk[h->drR & 63][i]; n++; } h->drR++; }
    return n;
}
void eqc_hal_copy_recent_in(eqc_hal *h, float *dst, int n) {
    if (!h || n <= 0) return;
    if (n > kRing) n = kRing;
    unsigned w = h->wpos.load(std::memory_order_acquire);
    for (int k = 0; k < n; k++) dst[k] = h->ringIn[(w - (unsigned)n + (unsigned)k) & (kRing - 1)];
}
int eqc_hal_copy_capture(eqc_hal *h, float *dst, int n) {
    if (!h || n <= 0) return 0;
    if (n > kCap) n = kCap;
    unsigned w = h->cpos.load(std::memory_order_acquire);
    for (int k = 0; k < n; k++) { unsigned i = (w - (unsigned)n + (unsigned)k) & (kCap - 1); dst[2 * k] = h->cap[2 * i]; dst[2 * k + 1] = h->cap[2 * i + 1]; }
    return n;
}
int eqc_hal_copy_sample(eqc_hal *h, float *in, float *out, int n) {
    if (!h || n <= 0) return 0;
    if (n > kCap) n = kCap;
    unsigned w = h->cpos.load(std::memory_order_acquire);
    if (w < (unsigned)n) n = (int)w;   // non ancora pieno: solo quello che c'e'
    for (int k = 0; k < n; k++) { unsigned i = (w - (unsigned)n + (unsigned)k) & (kCap - 1); in[2 * k] = h->cap[2 * i]; in[2 * k + 1] = h->cap[2 * i + 1]; out[2 * k] = h->capOut[2 * i]; out[2 * k + 1] = h->capOut[2 * i + 1]; }
    return n;
}
float eqc_hal_take_max_ms(eqc_hal *h) { return h ? h->maxMs.exchange(0.f) : 0.f; }
unsigned long eqc_hal_jumps(eqc_hal *h, int out) { return h ? (out == 4 ? h->skips : out == 3 ? h->guards : out == 2 ? h->holes : out ? h->jumpOut : h->jumpIn).load(std::memory_order_relaxed) : 0; }
void eqc_hal_set_rate(eqc_hal *h, double r) { if (h && r > 0) h->rate = r; }
int eqc_hal_has_output(eqc_hal *h) { return h ? h->hasOut.load(std::memory_order_relaxed) : 0; }
void eqc_hal_split_setup(eqc_hal *h, int inB, int outB) {
    if (!h) return;
    h->q.tab = &gSplitTable;
    // obiettivo: un blocco d'ingresso + uno d'uscita + margine (i due IOProc non sono allineati); se la coda si svuota sale da solo
    // margine 12 ms: i due IOProc girano su thread diversi e il Mac a volte li ritarda (il Bluetooth ha comunque ~200 ms suoi)
    h->q.reset(h->rate, (double)(inB > 0 ? inB : 512) + (outB > 0 ? outB : 512) + std::max(128.0, 0.012 * (h->rate > 0 ? h->rate : 48000.0)));
}
void eqc_hal_split_info(eqc_hal *h, double *fill, double *target, double *ppm, unsigned long *under, unsigned long *over) {
    if (!h) return;
    if (fill) *fill = h->q.fillShow.load(std::memory_order_relaxed);
    if (target) *target = h->q.targetShow.load(std::memory_order_relaxed);
    if (ppm) *ppm = h->q.ppmShow.load(std::memory_order_relaxed);
    if (under) *under = h->q.under.load(std::memory_order_relaxed);
    if (over) *over = h->q.over.load(std::memory_order_relaxed);
}

// trova (buffer, canale) del canale logico `ch` partendo dallo stream `first`
static bool locate(const AudioBufferList *bl, int first, int ch, int &buf, int &sub) {
    if (!bl) return false;
    int n = 0;
    for (UInt32 b = (UInt32)first; b < bl->mNumberBuffers; b++) {
        int nc = (int)bl->mBuffers[b].mNumberChannels;
        if (ch < n + nc) { buf = (int)b; sub = ch - n; return true; }
        n += nc;
    }
    return false;
}

OSStatus eqc_hal_ioproc(AudioObjectID, const AudioTimeStamp *, const AudioBufferList *in,
                        const AudioTimeStamp *, AudioBufferList *out, const AudioTimeStamp *outTime, void *ctx) {
    eqc_hal *h = (eqc_hal *)ctx;
    if (!h || !out) return noErr;
    const auto t0 = std::chrono::steady_clock::now();
    struct Timer { eqc_hal *h; std::chrono::steady_clock::time_point t0;
        ~Timer() { float ms = std::chrono::duration<float, std::milli>(std::chrono::steady_clock::now() - t0).count();
                   if (ms > h->maxMs.load(std::memory_order_relaxed)) h->maxMs.store(ms, std::memory_order_relaxed); } } timer{h, t0};
    // silenzio su tutte le uscite (anche quelle di BlackHole: niente ritorno)
    for (UInt32 b = 0; b < out->mNumberBuffers; b++)
        if (out->mBuffers[b].mData) std::memset(out->mBuffers[b].mData, 0, out->mBuffers[b].mDataByteSize);

    int ob[2], os[2], ib[2], is[2];
    bool haveOutL = locate(out, h->out_first, 0, ob[0], os[0]);
    bool haveOutR = locate(out, h->out_first, 1, ob[1], os[1]);
    h->hasOut.store(haveOutL ? 1 : 0, std::memory_order_relaxed);
    if (!haveOutL) { h->callbacks.fetch_add(1, std::memory_order_relaxed); return noErr; }
    const int tone = h->tone.load(std::memory_order_relaxed);
    const double dph = 2.0 * M_PI * 1000.0 / (h->rate > 0 ? h->rate : 48000.0);
    float opk = 0;
    const AudioBuffer &ab0 = out->mBuffers[ob[0]];
    int frames = ab0.mNumberChannels ? (int)(ab0.mDataByteSize / (sizeof(float) * ab0.mNumberChannels)) : 0;
    if (outTime && (outTime->mFlags & kAudioTimeStampSampleTimeValid)) {   // 0.42.1 il Mac a volte salta un giro senza dichiarare un fermo
        const double st = outTime->mSampleTime;
        if (h->wantTime >= 0 && h->callbacks.load(std::memory_order_relaxed) > 200 && std::fabs(st - h->wantTime) > 1.5) h->skips.fetch_add(1, std::memory_order_relaxed);
        h->wantTime = st + frames;
    }

    bool haveInL = locate(in, h->in_first, 0, ib[0], is[0]);
    bool haveInR = locate(in, h->in_first, 1, ib[1], is[1]);
    if (haveInL && !haveInR) { ib[1] = ib[0]; is[1] = is[0]; haveInR = true; }

    float pk = 0, pkc[2] = {0, 0}, pko[2] = {0, 0};
    for (int done = 0; done < frames; done += kChunk) {
        int n = frames - done < kChunk ? frames - done : kChunk;
        {   // volume: rampa esponenziale di ~10 ms verso il valore voluto (niente scatti, parte da 0 all'avvio)
            const float tgt = h->volTarget.load(std::memory_order_relaxed);
            const float k = 1.f - std::exp(-1.f / (0.010f * (float)(h->rate > 0 ? h->rate : 48000.0)));
            // 0.16.9 la rampa in float si fermava a circa 1,3e-5 dal valore voluto (il passo diventava piu' piccolo dell'ultima cifra)
            // e non arrivava mai a 1: ogni campione veniva moltiplicato per 0,99999 (-99 dB di scarto, niente bit perfect)
            if (h->volNow == tgt) { for (int t = 0; t < n; t++) h->G[t] = tgt; }
            else {
                for (int t = 0; t < n; t++) { h->volNow += (tgt - h->volNow) * k; if (std::fabs(tgt - h->volNow) < 1e-4f) h->volNow = tgt; h->G[t] = h->volNow; }
            }
        }
        for (int c = 0; c < 2; c++) {
            float *dst = c ? h->R : h->L;
            bool ok = c ? haveInR : haveInL;
            const AudioBuffer *src = ok ? &in->mBuffers[ib[c]] : nullptr;
            int stride = src ? (int)src->mNumberChannels : 0;
            int avail = src && stride ? (int)(src->mDataByteSize / (sizeof(float) * stride)) : 0;
            if (!src || !src->mData) { std::memset(dst, 0, sizeof(float) * n); continue; }
            const float *s = (const float *)src->mData;
            const unsigned wr = h->wpos.load(std::memory_order_relaxed);
            float *raw = c ? h->rawR : h->rawL;
            for (int t = 0; t < n; t++) {
                int k = done + t;
                const float rv = k < avail ? s[k * stride + (c ? is[1] : is[0])] : 0.f;
                raw[(wr + (unsigned)t) & (eqc_hal::kBit - 1)] = rv;
                float v = rv * h->G[t];
                dst[t] = v;
                float a = std::fabs(v); if (a > pk) pk = a; if (a > pkc[c]) pkc[c] = a;
            }
        }
        {   // ingresso (prima dell'EQ): per Auto-tono e Segui la musica; e conta i salti bruschi
            unsigned w0 = h->wpos.load(std::memory_order_relaxed);
            unsigned long j = 0, wild = 0;
            for (int t = 0; t < n; t++) {
                if (eqguard::Guard::wild(h->L[t]) || eqguard::Guard::wild(h->R[t])) wild++;
                h->ringIn[(w0 + (unsigned)t) & (kRing - 1)] = 0.5f * (h->L[t] + h->R[t]);
                h->sInL[(w0 + (unsigned)t) & (kRing - 1)] = h->L[t]; h->sInR[(w0 + (unsigned)t) & (kRing - 1)] = h->R[t];
                h->drSum[0] += (double)h->L[t] * h->L[t]; h->drSum[1] += (double)h->R[t] * h->R[t];
                h->drPk[0] = std::max(h->drPk[0], std::fabs(h->L[t])); h->drPk[1] = std::max(h->drPk[1], std::fabs(h->R[t]));
                if (std::fabs(h->L[t] - h->lastIn[0]) > 0.5f || std::fabs(h->R[t] - h->lastIn[1]) > 0.5f) j++;
                h->lastIn[0] = h->L[t]; h->lastIn[1] = h->R[t];
                if (h->L[t] == 0.f && h->R[t] == 0.f) h->zeroRun++;
                else {
                    float a = std::fabs(h->L[t]) + std::fabs(h->R[t]);
                    if (h->zeroRun >= 8 && h->zeroRun < 480 && h->lastNZ > 1e-3f && a > 1e-3f) h->holes.fetch_add(1, std::memory_order_relaxed);   // buco di 0,2-10 ms dentro la musica (anche piano)
                    h->zeroRun = 0; h->lastNZ = a;
                }
            }
            if (j) h->jumpIn.fetch_add(j, std::memory_order_relaxed);
            // copia grezza per il file del colpo
            unsigned cw = h->cpos.load(std::memory_order_relaxed);
            for (int t = 0; t < n; t++) { unsigned i = (cw + (unsigned)t) & (kCap - 1); h->cap[2 * i] = h->L[t]; h->cap[2 * i + 1] = h->R[t]; }
            h->cpos.store(cw + (unsigned)n, std::memory_order_release);
            // guardia: il rumore dal ponte (0.5.1: 1492 salti in pochi blocchi) salta quasi a ogni campione o va oltre +6 dB;
            // la musica forte con piatti o master tagliati puo' avere qualche salto >0,5 (0.10.0, 01:54: 11 salti = falso allarme).
            // 0.50.2 la regola sta in guard.h (provata in Tests/guard_test.cpp). Se scatta: silenzio, 120 ms d'attesa e rientro dolce
            if (h->guard.bad(n, j, wild, h->rate)) {
                if (h->guardHold <= 0) h->guards.fetch_add(1, std::memory_order_relaxed);
                h->guardHold = (int)(0.12 * (h->rate > 0 ? h->rate : 48000.0)) + n;
                std::memset(h->L, 0, sizeof(float) * n); std::memset(h->R, 0, sizeof(float) * n);
                h->guardGain = 0;
            } else if (h->guardHold > 0) {
                h->guardHold -= n;
                std::memset(h->L, 0, sizeof(float) * n); std::memset(h->R, 0, sizeof(float) * n);
            } else if (h->guardGain < 1) {
                const float step = 1.f / (0.03f * (float)(h->rate > 0 ? h->rate : 48000.0));
                for (int t = 0; t < n; t++) { h->guardGain = std::min(1.f, h->guardGain + step); h->L[t] *= h->guardGain; h->R[t] *= h->guardGain; }
            }
        }
        eqc_process(h->engine, h->L, h->R, h->L, h->R, n);
        if (tone) {
            for (int t = 0; t < n; t++) {
                float v = 0.1f * (float)std::sin(h->phase);
                h->phase += dph; if (h->phase > 2 * M_PI) h->phase -= 2 * M_PI;
                h->L[t] = v; h->R[t] = v;
            }
        }
        unsigned w = h->wpos.load(std::memory_order_relaxed);
        for (int t = 0; t < n; t++) {
            float a = std::fabs(h->L[t]), b = std::fabs(h->R[t]);
            if (a > opk) opk = a; if (b > opk) opk = b;
            if (a > pko[0]) pko[0] = a; if (b > pko[1]) pko[1] = b;
            h->ring[(w + (unsigned)t) & (kRing - 1)] = 0.5f * (h->L[t] + h->R[t]);
            h->sOutL[(w + (unsigned)t) & (kRing - 1)] = h->L[t]; h->sOutR[(w + (unsigned)t) & (kRing - 1)] = h->R[t];
            h->bOutL[(w + (unsigned)t) & (eqc_hal::kBit - 1)] = h->L[t]; h->bOutR[(w + (unsigned)t) & (eqc_hal::kBit - 1)] = h->R[t];
            h->drSum[2] += (double)h->L[t] * h->L[t]; h->drSum[3] += (double)h->R[t] * h->R[t];
            h->drPk[2] = std::max(h->drPk[2], a); h->drPk[3] = std::max(h->drPk[3], b);
            if (std::fabs(h->L[t] - h->lastOut[0]) > 0.5f || std::fabs(h->R[t] - h->lastOut[1]) > 0.5f) h->jumpOut.fetch_add(1, std::memory_order_relaxed);
            h->lastOut[0] = h->L[t]; h->lastOut[1] = h->R[t];
        }
        h->wpos.store(w + (unsigned)n, std::memory_order_release);
        h->drN += n;
        if (h->drN >= (long)(3.0 * (h->rate > 0 ? h->rate : 48000.0))) {   // blocco di 3 s finito
            unsigned wi = h->drW.load(std::memory_order_relaxed);
            float *bk = h->drBlk[wi & 63];
            for (int i = 0; i < 4; i++) { bk[i] = (float)std::sqrt(2.0 * h->drSum[i] / (double)h->drN); bk[4 + i] = h->drPk[i]; h->drSum[i] = 0; h->drPk[i] = 0; }
            bk[8] = tone ? 1.f : 0.f;
            h->drN = 0;
            h->drW.store(wi + 1, std::memory_order_release);
        }
        {   // massimo verso il DAC, per ultimo; a 0 dB non tocca neanche un bit
            const float tt = h->trimTgt.load(std::memory_order_relaxed);
            if (h->trimNow != tt) {
                const float k = 1.f - std::exp(-1.f / (0.030f * (float)(h->rate > 0 ? h->rate : 48000.0)));
                for (int t = 0; t < n; t++) { h->trimNow += (tt - h->trimNow) * k; if (std::fabs(tt - h->trimNow) < 1e-4f) h->trimNow = tt; h->L[t] *= h->trimNow; h->R[t] *= h->trimNow; }
            } else if (tt != 1.f) for (int t = 0; t < n; t++) { h->L[t] *= tt; h->R[t] *= tt; }
        }
        {   // 0.48.0 campione d'uscita: stessi indici dell'ingresso di questo giro (cpos e' gia' avanti di n)
            unsigned cw = h->cpos.load(std::memory_order_relaxed) - (unsigned)n;
            for (int t = 0; t < n; t++) { unsigned i = (cw + (unsigned)t) & (kCap - 1); h->capOut[2 * i] = h->L[t]; h->capOut[2 * i + 1] = h->R[t]; }
        }
        for (int c = 0; c < 2; c++) {
            const float *srcp = c ? h->R : h->L;
            int b = c ? ob[1] : ob[0], sc = c ? os[1] : os[0];
            if (c == 1 && !haveOutR) break;
            AudioBuffer &dst = out->mBuffers[b];
            int stride = (int)dst.mNumberChannels;
            int avail = stride ? (int)(dst.mDataByteSize / (sizeof(float) * stride)) : 0;
            float *d = (float *)dst.mData;
            if (!d) continue;
            for (int t = 0; t < n && done + t < avail; t++) {
                float v = srcp[t];
                if (!haveOutR) v = 0.5f * (h->L[t] + h->R[t]);  // uscita mono
                d[(done + t) * stride + sc] = v;
            }
        }
    }
    float old = h->peak.load(std::memory_order_relaxed);
    if (pk > old) h->peak.store(pk, std::memory_order_relaxed);
    for (int c = 0; c < 2; c++) {
        if (pkc[c] > h->pin[c].load(std::memory_order_relaxed)) h->pin[c].store(pkc[c], std::memory_order_relaxed);
        if (pko[c] > h->pout[c].load(std::memory_order_relaxed)) h->pout[c].store(pko[c], std::memory_order_relaxed);
    }
    if (opk > h->outPeak.load(std::memory_order_relaxed)) h->outPeak.store(opk, std::memory_order_relaxed);
    h->callbacks.fetch_add(1, std::memory_order_relaxed);
    return noErr;
}

// 0.13.7 ponte: legge l'ingresso e lo mette in coda (nient'altro: l'EQ gira dalla parte dell'uscita)
OSStatus eqc_hal_ioproc_in(AudioObjectID, const AudioTimeStamp *, const AudioBufferList *in,
                           const AudioTimeStamp *, AudioBufferList *out, const AudioTimeStamp *, void *ctx) {
    eqc_hal *h = (eqc_hal *)ctx;
    if (!h) return noErr;
    if (out) for (UInt32 b = 0; b < out->mNumberBuffers; b++) if (out->mBuffers[b].mData) std::memset(out->mBuffers[b].mData, 0, out->mBuffers[b].mDataByteSize);
    int ib[2], is[2];
    bool l = locate(in, 0, 0, ib[0], is[0]), r = locate(in, 0, 1, ib[1], is[1]);
    if (!l) return noErr;
    if (!r) { ib[1] = ib[0]; is[1] = is[0]; }
    const AudioBuffer &a0 = in->mBuffers[ib[0]], &a1 = in->mBuffers[ib[1]];
    int st0 = (int)a0.mNumberChannels, st1 = (int)a1.mNumberChannels;
    if (!a0.mData || !a1.mData || st0 <= 0 || st1 <= 0) return noErr;
    int frames = std::min((int)(a0.mDataByteSize / (sizeof(float) * st0)), (int)(a1.mDataByteSize / (sizeof(float) * st1)));
    const float *s0 = (const float *)a0.mData, *s1 = (const float *)a1.mData;
    for (int done = 0; done < frames; done += kChunk) {
        int n = std::min(kChunk, frames - done);
        for (int t = 0; t < n; t++) { h->tL[t] = s0[(done + t) * st0 + is[0]]; h->tR[t] = s1[(done + t) * st1 + is[1]]; }
        h->q.write(h->tL, h->tR, n);
    }
    return noErr;
}
// 0.13.7 uscita: prende dalla coda (ricampionato), poi tutto come sempre (volume, guardia, EQ, misure)
OSStatus eqc_hal_ioproc_out(AudioObjectID dev, const AudioTimeStamp *now, const AudioBufferList *,
                            const AudioTimeStamp *inTime, AudioBufferList *out, const AudioTimeStamp *outTime, void *ctx) {
    eqc_hal *h = (eqc_hal *)ctx;
    if (!h || !out) return noErr;
    int ob, os;
    if (!locate(out, 0, 0, ob, os)) return eqc_hal_ioproc(dev, now, nullptr, inTime, out, outTime, ctx);
    const AudioBuffer &a = out->mBuffers[ob];
    int frames = a.mNumberChannels ? (int)(a.mDataByteSize / (sizeof(float) * a.mNumberChannels)) : 0;
    if (frames > 16384) frames = 16384;
    h->q.read(h->sx, frames);
    AudioBufferList fake;
    fake.mNumberBuffers = 1;
    fake.mBuffers[0].mNumberChannels = 2;
    fake.mBuffers[0].mDataByteSize = (UInt32)(frames * 2 * sizeof(float));
    fake.mBuffers[0].mData = h->sx;
    return eqc_hal_ioproc(dev, now, &fake, inTime, out, outTime, ctx);
}

}  // extern "C"
#endif
