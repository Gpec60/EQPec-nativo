// EQPec core DSP: 31 bande grafiche (1/3 di ottava) + fino a 20 filtri parametrici
// (profilo cuffia AutoEQ o preset), Livello, Bypass con dissolvenza, protezione morbida.
// Thread audio: nessun lock, nessuna allocazione. I parametri passano con un triplo buffer atomico.
#include "eqcore.h"
#include <atomic>
#include <cmath>
#include <cstring>
#include <new>
#if defined(__x86_64__) || defined(__i386__)
#include <xmmintrin.h>
#include <pmmintrin.h>
#endif

namespace {

const double kFreqs[EQC_BANDS] = {20, 25, 31.5, 40, 50, 63, 80, 100, 125, 160, 200, 250, 315, 400, 500, 630,
                                  800, 1000, 1250, 1600, 2000, 2500, 3150, 4000, 5000, 6300, 8000, 10000,
                                  12500, 16000, 20000};
// Q delle bande: piu' larga del classico 1/3 d'ottava (4.3) per non avere ondulazioni fra le bande;
// i guadagni dei filtri vengono poi corretti perche' la curva passi esattamente per i cursori.
const double kGraphicQ = 2.0;
const int kMaxStages = EQC_BANDS + EQC_MAX_PARAM + 1;   // + Presenza
const int kLA = 64;                                      // anticipo del limitatore true-peak (campioni)
const double kPresenceF = 3000, kPresenceQ = 0.7;

struct Coef { double b0, b1, b2, a1, a2; };

struct Params {
    Coef c[kMaxStages];
    int n;
    double gain;     // lineare: Livello + preamp del profilo
    int bypass;
    int limType;
    double ceil;     // soglia lineare
};

Coef identity() { return {1, 0, 0, 0, 0}; }

// RBJ Audio EQ Cookbook
Coef design(int type, double fs, double f0, double gdb, double q) {
    if (fs <= 0 || f0 <= 0 || q <= 0 || std::fabs(gdb) < 1e-4) return identity();
    if (f0 > fs * 0.49) f0 = fs * 0.49;
    double A = std::pow(10.0, gdb / 40.0);
    double w = 2 * M_PI * f0 / fs, cw = std::cos(w), sw = std::sin(w);
    double al = sw / (2 * q);
    double b0, b1, b2, a0, a1, a2;
    if (type == EQC_LOWSHELF || type == EQC_HIGHSHELF) {
        double s = 2 * std::sqrt(A) * al;
        if (type == EQC_LOWSHELF) {
            b0 = A * ((A + 1) - (A - 1) * cw + s); b1 = 2 * A * ((A - 1) - (A + 1) * cw);
            b2 = A * ((A + 1) - (A - 1) * cw - s); a0 = (A + 1) + (A - 1) * cw + s;
            a1 = -2 * ((A - 1) + (A + 1) * cw);    a2 = (A + 1) + (A - 1) * cw - s;
        } else {
            b0 = A * ((A + 1) + (A - 1) * cw + s); b1 = -2 * A * ((A - 1) + (A + 1) * cw);
            b2 = A * ((A + 1) + (A - 1) * cw - s); a0 = (A + 1) - (A - 1) * cw + s;
            a1 = 2 * ((A - 1) - (A + 1) * cw);     a2 = (A + 1) - (A - 1) * cw - s;
        }
    } else {
        b0 = 1 + al * A; b1 = -2 * cw; b2 = 1 - al * A; a0 = 1 + al / A; a1 = -2 * cw; a2 = 1 - al / A;
    }
    return {b0 / a0, b1 / a0, b2 / a0, a1 / a0, a2 / a0};
}

double mag_db(const Coef &c, double fs, double f) {
    double w = 2 * M_PI * f / fs;
    double c1 = std::cos(w), s1 = std::sin(w), c2 = std::cos(2 * w), s2 = std::sin(2 * w);
    double nr = c.b0 + c.b1 * c1 + c.b2 * c2, ni = -(c.b1 * s1 + c.b2 * s2);
    double dr = 1 + c.a1 * c1 + c.a2 * c2, di = -(c.a1 * s1 + c.a2 * s2);
    return 10 * std::log10((nr * nr + ni * ni) / (dr * dr + di * di) + 1e-30);
}

}  // namespace

struct eqc_engine {
    // stato dell'interfaccia (solo thread interfaccia)
    double fs;
    double graphic[EQC_BANDS];
    double gfilt[EQC_BANDS];   // guadagni reali dei filtri (compensati)
    eqc_filter param[EQC_MAX_PARAM];
    int nparam;
    double profile_pre, level, presence, limThr;
    int limType;
    int bypass;

    // triplo buffer: ui scrive in slots[w], audio legge slots[r]
    Params slots[3];
    int w, r;
    std::atomic<int> shared;   // indice + bit "nuovo" (4)

    // stato audio
    Params cur;                // parametri attivi
    Coef from[kMaxStages];     // per la rampa dei coefficienti
    int ramp;                  // campioni rimanenti di rampa
    double z[2][kMaxStages][2];
    double gainNow;
    double mix;                // 1 = EQ, 0 = bypass
    double limGain;            // guadagno del limitatore (1 = non interviene)
    // true-peak: ritardo di anticipo e minimi richiesti
    double dly[2][kLA], ddry[2][kLA], need[kLA];
    int lpos;
    double hist[2][3];         // ultimi campioni per stimare i picchi fra un campione e l'altro
    double dcx[2], dcy[2];     // filtro anti-continua (valvolare)
    int lastType;
    std::atomic<unsigned long> clips;
    std::atomic<unsigned long> hard;
    std::atomic<float> minLim;
};

// Correzione dell'interazione fra bande vicine: la risposta alle 31 frequenze centrali
// deve essere uguale ai cursori (curva liscia, niente "montagne russe").
static void compensate(eqc_engine *e) {
    bool flat = true;
    for (int i = 0; i < EQC_BANDS; i++) { e->gfilt[i] = e->graphic[i]; if (e->graphic[i] != 0) flat = false; }
    if (flat) return;
    const double fs = e->fs;
    for (int it = 0; it < 200; it++) {
        double worst = 0;
        double resp[EQC_BANDS];
        for (int k = 0; k < EQC_BANDS; k++) {
            double r = 0;
            for (int i = 0; i < EQC_BANDS; i++)
                if (e->gfilt[i] != 0) r += mag_db(design(EQC_PEAK, fs, kFreqs[i], e->gfilt[i], kGraphicQ), fs, kFreqs[k]);
            resp[k] = r;
        }
        for (int k = 0; k < EQC_BANDS; k++) {
            double err = e->graphic[k] - resp[k];
            worst = std::fmax(worst, std::fabs(err));
            e->gfilt[k] = std::fmax(-30, std::fmin(30, e->gfilt[k] + 0.5 * err));
        }
        if (worst < 0.05) break;
    }
}

static void publish(eqc_engine *e) {
    Params &p = e->slots[e->w];
    int n = 0;
    for (int i = 0; i < EQC_BANDS; i++) p.c[n++] = design(EQC_PEAK, e->fs, kFreqs[i], e->gfilt[i], kGraphicQ);
    for (int i = 0; i < e->nparam; i++) {
        const eqc_filter &f = e->param[i];
        p.c[n++] = f.enabled ? design(f.type, e->fs, f.freq, f.gain, f.q) : identity();
    }
    for (; n < kMaxStages - 1; n++) p.c[n] = identity();
    p.c[n++] = design(EQC_PEAK, e->fs, kPresenceF, e->presence, kPresenceQ);
    p.n = kMaxStages;
    p.limType = e->limType;
    p.ceil = std::pow(10.0, e->limThr / 20.0);
    p.gain = std::pow(10.0, (e->level + e->profile_pre) / 20.0);
    p.bypass = e->bypass;
    int old = e->shared.exchange(e->w | 4, std::memory_order_acq_rel);
    e->w = old & 3;
}

extern "C" {

eqc_engine *eqc_create(double fs) {
    eqc_engine *e = new (std::nothrow) eqc_engine();
    if (!e) return nullptr;
    e->fs = fs > 0 ? fs : 48000;
    e->w = 0; e->r = 1; e->shared.store(2);
    e->level = 0; e->profile_pre = 0; e->presence = 0; e->limType = EQC_LIM_SOFT; e->limThr = -0.5; e->bypass = 0; e->nparam = 0;
    for (double &g : e->graphic) g = 0;
    for (double &g : e->gfilt) g = 0;
    std::memset(e->z, 0, sizeof(e->z));
    for (int i = 0; i < kMaxStages; i++) e->cur.c[i] = e->from[i] = identity();
    e->cur.n = kMaxStages; e->cur.gain = 1; e->cur.bypass = 0;
    for (auto &s : e->slots) s = e->cur;
    e->gainNow = 1; e->mix = 1; e->limGain = 1;
    std::memset(e->dly, 0, sizeof(e->dly)); std::memset(e->ddry, 0, sizeof(e->ddry)); std::memset(e->hist, 0, sizeof(e->hist));
    for (double &v : e->need) v = 1;
    e->lpos = 0; e->dcx[0] = e->dcx[1] = e->dcy[0] = e->dcy[1] = 0; e->lastType = EQC_LIM_SOFT;
    e->cur.limType = EQC_LIM_SOFT; e->cur.ceil = std::pow(10.0, -0.5 / 20); e->ramp = 0; e->clips.store(0); e->hard.store(0); e->minLim.store(1.f);
    publish(e);
    return e;
}

void eqc_destroy(eqc_engine *e) { delete e; }

void eqc_set_sample_rate(eqc_engine *e, double fs) { if (fs > 0) { e->fs = fs; compensate(e); publish(e); } }
void eqc_set_graphic(eqc_engine *e, const double *g) {
    for (int i = 0; i < EQC_BANDS; i++) e->graphic[i] = std::fmax(-24, std::fmin(24, g[i]));
    compensate(e);
    publish(e);
}
void eqc_set_param(eqc_engine *e, const eqc_filter *f, int n, double pre) {
    if (n < 0) n = 0;
    if (n > EQC_MAX_PARAM) n = EQC_MAX_PARAM;
    for (int i = 0; i < n; i++) e->param[i] = f[i];
    e->nparam = n; e->profile_pre = pre;
    publish(e);
}
void eqc_set_level(eqc_engine *e, double db) { e->level = std::fmax(-60, std::fmin(12, db)); publish(e); }
void eqc_set_limiter(eqc_engine *e, int type, double thr) {
    e->limType = (type >= 0 && type <= 4) ? type : EQC_LIM_SOFT;
    e->limThr = std::fmax(-12, std::fmin(0, thr));
    publish(e);
}
void eqc_set_presence(eqc_engine *e, double db) { e->presence = std::fmax(-6, std::fmin(6, db)); publish(e); }
void eqc_set_bypass(eqc_engine *e, int b) { e->bypass = b ? 1 : 0; publish(e); }
double eqc_band_freq(int b) { return (b >= 0 && b < EQC_BANDS) ? kFreqs[b] : 0; }
unsigned long eqc_clip_count(eqc_engine *e) { return e->clips.load(std::memory_order_relaxed); }
unsigned long eqc_hard_clips(eqc_engine *e) { return e->hard.load(std::memory_order_relaxed); }
double eqc_take_limiter_db(eqc_engine *e) { float g = e->minLim.exchange(1.f, std::memory_order_relaxed); return 20 * std::log10(std::fmax(1e-6, (double)g)); }
void eqc_graphic_filters(eqc_engine *e, double *o) { for (int i = 0; i < EQC_BANDS; i++) o[i] = e->gfilt[i]; }
double eqc_graphic_q(void) { return kGraphicQ; }

void eqc_response(eqc_engine *e, const double *freqs, double *out, int n) {
    for (int k = 0; k < n; k++) {
        double s = 0;
        for (int i = 0; i < EQC_BANDS; i++)
            s += mag_db(design(EQC_PEAK, e->fs, kFreqs[i], e->gfilt[i], kGraphicQ), e->fs, freqs[k]);
        for (int i = 0; i < e->nparam; i++)
            if (e->param[i].enabled)
                s += mag_db(design(e->param[i].type, e->fs, e->param[i].freq, e->param[i].gain, e->param[i].q), e->fs, freqs[k]);
        s += mag_db(design(EQC_PEAK, e->fs, kPresenceF, e->presence, kPresenceQ), e->fs, freqs[k]);
        out[k] = s + e->profile_pre;
    }
}

double eqc_peak_gain(eqc_engine *e) {
    double best = -100, f[1], o[1];
    for (int k = 0; k <= 240; k++) {
        f[0] = 20 * std::pow(1000.0, k / 240.0);
        eqc_response(e, f, o, 1);
        if (o[0] > best) best = o[0];
    }
    return best;
}

void eqc_process(eqc_engine *e, const float *inL, const float *inR, float *outL, float *outR, int frames) {
#if defined(__x86_64__) || defined(__i386__)
    unsigned csr = _mm_getcsr();
    _mm_setcsr(csr | 0x8040);  // flush-to-zero + denormals-are-zero
#endif
    // nuovi parametri? (senza lock)
    if (e->shared.load(std::memory_order_acquire) & 4) {
        int old = e->shared.exchange(e->r, std::memory_order_acq_rel);
        e->r = old & 3;
        for (int i = 0; i < kMaxStages; i++) e->from[i] = e->cur.c[i];
        e->cur = e->slots[e->r];
        e->ramp = 512;  // ~10 ms: niente click quando si muove un cursore
        if (e->cur.limType != e->lastType) {
            e->lastType = e->cur.limType; e->limGain = 1;
            std::memset(e->dly, 0, sizeof(e->dly)); std::memset(e->ddry, 0, sizeof(e->ddry));
            for (double &v : e->need) v = 1;
            e->dcx[0] = e->dcx[1] = e->dcy[0] = e->dcy[1] = 0;
        }
    }
    const Params &p = e->cur;
    const double mixTarget = p.bypass ? 0.0 : 1.0;
    const double mixStep = 1.0 / (0.015 * e->fs);      // dissolvenza bypass 15 ms
    const double gainCoef = 1.0 - std::exp(-1.0 / (0.010 * e->fs));
    const double relCoef = 1.0 - std::exp(-1.0 / (0.150 * e->fs));
    const double atkCoef = 1.0 - std::exp(-1.0 / (kLA / 5.0));
    const float *in[2] = {inL, inR};
    float *out[2] = {outL, outR};
    unsigned long clipped = 0, hard = 0;
    double minLim = 1.0;

    for (int t = 0; t < frames; t++) {
        // rampa dei coefficienti (interpolazione lineare)
        double a = 1.0;
        if (e->ramp > 0) { a = 1.0 - (double)e->ramp / 512.0; e->ramp--; }
        if (e->mix < mixTarget) e->mix = std::fmin(mixTarget, e->mix + mixStep);
        else if (e->mix > mixTarget) e->mix = std::fmax(mixTarget, e->mix - mixStep);
        e->gainNow += (p.gain - e->gainNow) * gainCoef;
        const double wet = 0.5 - 0.5 * std::cos(M_PI * e->mix);  // dissolvenza morbida

        double xs[2], dry[2];
        for (int ch = 0; ch < 2; ch++) {
            dry[ch] = in[ch][t];
            double x = dry[ch];
            for (int i = 0; i < p.n; i++) {
                Coef c = p.c[i];
                if (a < 1.0) {
                    const Coef &f = e->from[i];
                    c.b0 = f.b0 + (c.b0 - f.b0) * a; c.b1 = f.b1 + (c.b1 - f.b1) * a; c.b2 = f.b2 + (c.b2 - f.b2) * a;
                    c.a1 = f.a1 + (c.a1 - f.a1) * a; c.a2 = f.a2 + (c.a2 - f.a2) * a;
                }
                double *s = e->z[ch][i];
                double y = c.b0 * x + s[0];
                s[0] = c.b1 * x - c.a1 * y + s[1];
                s[1] = c.b2 * x - c.a2 * y;
                x = y;
            }
            xs[ch] = x * e->gainNow;
        }
        // limitatore (stesso guadagno sui due canali: l'immagine stereo non si sposta)
        const int lt = p.limType;
        const double ceil = p.ceil;
        double ys[2] = {xs[0], xs[1]}, dr[2] = {dry[0], dry[1]};
        if (lt == EQC_LIM_TUBE || lt == EQC_LIM_TAPE) {
            // saturazione morbida sopra la soglia: guadagno 1 per i segnali piccoli
            for (int ch = 0; ch < 2; ch++) {
                double u = xs[ch] / ceil, y;
                if (lt == EQC_LIM_TUBE) {
                    const double T0 = 0.19737532;  // tanh(0.2): curva asimmetrica = armoniche pari, "valvola"
                    y = (std::tanh(u + 0.2) - T0) / (1 - T0 * T0);
                    double hp = y - e->dcx[ch] + 0.9995 * e->dcy[ch];   // toglie la continua
                    e->dcx[ch] = y; e->dcy[ch] = hp; y = hp;
                } else {
                    y = u / std::pow(1 + std::pow(std::fabs(u), 2.5), 0.4);   // "nastro": compressione dolce e simmetrica
                }
                ys[ch] = y * ceil;
            }
        }
        if (lt == EQC_LIM_TRUEPEAK) {
            // stima del picco vero (anche fra un campione e l'altro) e anticipo di kLA campioni
            double tp = 0;
            for (int ch = 0; ch < 2; ch++) {
                double *h = e->hist[ch], x3 = xs[ch];
                tp = std::fmax(tp, std::fabs(x3));
                for (int k = 1; k < 4; k++) {   // Catmull-Rom fra h[1] e h[2]
                    double t2 = k / 4.0;
                    double v = 0.5 * ((2 * h[1]) + (-h[0] + h[2]) * t2 + (2 * h[0] - 5 * h[1] + 4 * h[2] - x3) * t2 * t2
                                      + (-h[0] + 3 * h[1] - 3 * h[2] + x3) * t2 * t2 * t2);
                    tp = std::fmax(tp, std::fabs(v));
                }
                h[0] = h[1]; h[1] = h[2]; h[2] = x3;
            }
            e->need[e->lpos] = tp > ceil ? ceil / tp : 1.0;
            double mn = 1.0;
            for (int k = 0; k < kLA; k++) mn = std::fmin(mn, e->need[k]);
            if (mn < e->limGain) e->limGain += (mn - e->limGain) * atkCoef;
            else e->limGain += (1.0 - e->limGain) * relCoef;
            for (int ch = 0; ch < 2; ch++) {
                double o = e->dly[ch][e->lpos], od = e->ddry[ch][e->lpos];
                e->dly[ch][e->lpos] = xs[ch]; e->ddry[ch][e->lpos] = dry[ch];
                ys[ch] = o * e->limGain; dr[ch] = od;
            }
            e->lpos = (e->lpos + 1) % kLA;
        } else if (lt != EQC_LIM_OFF) {
            // picco: abbassa subito, risale in ~150 ms (dopo la saturazione fa da sicurezza a -0.3 dBFS)
            const double c2 = (lt == EQC_LIM_SOFT) ? ceil : 0.966;
            double pk = std::fmax(std::fabs(ys[0]), std::fabs(ys[1]));
            double nd = pk > c2 ? c2 / pk : 1.0;
            if (nd < e->limGain) e->limGain = nd;
            else e->limGain += (1.0 - e->limGain) * relCoef;
            ys[0] *= e->limGain; ys[1] *= e->limGain;
        } else {
            e->limGain = 1.0;
        }
        if (e->limGain < 0.999) clipped++;
        if (e->limGain < minLim) minLim = e->limGain;
        for (int ch = 0; ch < 2; ch++) {
            double x = ys[ch];
            if (x > 1.0) { x = 1.0; hard++; } else if (x < -1.0) { x = -1.0; hard++; }
            out[ch][t] = (float)(wet * x + (1 - wet) * dr[ch]);
        }
    }
    if (clipped) e->clips.fetch_add(clipped, std::memory_order_relaxed);
    if (hard) e->hard.fetch_add(hard, std::memory_order_relaxed);
    if (minLim < e->minLim.load(std::memory_order_relaxed)) e->minLim.store((float)minLim, std::memory_order_relaxed);
#if defined(__x86_64__) || defined(__i386__)
    _mm_setcsr(csr);
#endif
}

}  // extern "C"
