// EQPec core DSP: 31 bande grafiche (1/3 di ottava) + fino a 20 filtri parametrici
// (profilo cuffia AutoEQ o preset), Livello, Bypass con dissolvenza, protezione morbida.
// Thread audio: nessun lock, nessuna allocazione. I parametri passano con un triplo buffer atomico.
#include "eqcore.h"
#include <atomic>
#include <cmath>
#include <cstring>
#include <new>
#include <utility>
#include <memory>
#include <algorithm>
#include "conv.h"
#include "eqcore.h"
#include "universe.h"
#include "room.h"
#include "lin.h"
#include "dac.h"
#include "timbre.h"
#include "analog.h"
#include "tersite.h"
#include "tersite_live.h"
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
const int kExtra = 27;   // + Respiro x3 (Aria, Corpo, passa-alto del Corpo); Presenza, Bassi, Loudness x2, Acuti, Anti-rombo, Alti morbidi, Anti-ronzio x3, Casse x6, Elettronica x5, Auto-tono x2
const int kUserSt = 4;   // stadi per ogni filtro della scheda Filtri (48 dB/ott = 4 biquad)
const int kMaxStages = EQC_BANDS + EQC_MAX_PARAM + EQC_MAX_USER * kUserSt + kExtra;
const int kAmbN = 16384;
const int kChN = 4096;    // ritardo per canale: fino a 20 ms a 192 kHz   // memoria dell'Ambiente (fino a 42 ms a 192 kHz)
enum { M_ELEC, M_VOICE, M_BMONO, M_BPLUS, M_AMB, M_DESS, M_WARM, M_EXC, M_PUNCH, M_SAT, M_AIR, M_REV, M_N };
static const int kRevN = 32768, kRevPre = 8192;
const int kLA = 192;                                     // anticipo del limitatore true-peak (campioni)
const double kPresenceF = 3000, kPresenceQ = 0.7;
const int kLinDly = 65536;   // ritardo del diretto quando Preciso e' acceso (potenza di 2)
const int kAlN = 1024;       // allineamento canali: memoria (fino a 2 ms a 192 kHz + 32)
const int kAlT = 32;         // coefficienti del ritardo frazionario
const int kOsT = 24;         // true-peak: coefficienti per fase
const int kOsF = 8;          // true-peak: sovracampionamento x8

struct Coef { double b0, b1, b2, a1, a2; };
struct RevP { int room; double mix, g[8], damp; int len[8], pre; Coef hp; };
struct SatP { int type; double a, b; Coef lp1, lp2, dc, bump, hs; };

struct Params {
    Coef c[kMaxStages];
    int n;
    double gain;     // lineare: Livello + preamp del profilo
    int bypass;
    int limType;
    double ceil;     // soglia lineare
    // compressore
    int comp; double cThr, cRatio, cKnee, cAtk, cRel, cMakeup;
    // crossfeed (bs2b)
    int xf; double xa0lo, xb1lo, xa0hi, xa1hi, xb1hi, xgain;
    // ampiezza stereo
    double width;
    // moduli dopo il Livello
    int on[M_N];
    double a2, a3; Coef eLP1, eLP2, eDC;            // elettronica (armoniche)
    Coef vPk, vLs;                                  // voce
    Coef bmHP;                                      // bassi mono
    double bpAmt, bpEnv; Coef bpLP, bpHP, bpD1, bpD2;  // bassi+
    double ambA; int tapD[6]; Coef ambLP;           // ambiente
    double dThr, dEnv, dRel; Coef dHP;              // de-esser
    double warmD;                                   // calore
    SatP sat;                                       // 0.13.9 saturazione
    double airA; Coef airHP, airLP, airHP2, airHP3, airShelf; double airAtk, airRel; // 0.13.9 aria
    RevP rev;                                       // 0.13.9 riverbero
    double excA; Coef exHP;                         // brillantezza
    double puAmt, puF, puS, puG; Coef puHP;         // punch
    int conv; double convMix;                       // convoluzione
    double balL, balR;                              // bilanciamento
    double fadeStep;
    int agc; double agcAmt, agcCeilDb;              // livello intelligente
    int prot; double protTarget;                    // 0.13.6 protezione distorsione: picco massimo voluto prima del limitatore (dBFS)
    int dlyN[2]; int swap;                          // casse vere: ritardo (campioni) e scambio
    // Studio
    int lin, ms;                                    // Preciso, Mid/Side (0, 1 centro, 2 lati)
    int dynN; struct { int on; double cw, al, thr, range; Coef bp; } dyn[4]; double dynAtk, dynRel;
    int alOn; int alN0[2]; double alH[2][kAlT];     // allineamento: ritardo frazionario per canale
    int limComp; Coef kwHP, kwHS;                   // compensazione del limitatore (misura tipo K)
    int dBits, dShape;                              // dithering
    double agcUpMax;                                // il Livello intelligente puo' alzare solo fino al tetto
};

Coef identity() { return {1, 0, 0, 0, 0}; }

// passa-alto, passa-basso, notch (RBJ): non dipendono da un guadagno
Coef design(int type, double fs, double f0, double gdb, double q);
Coef design_pass(int type, double fs, double f0, double q) {
    if (fs <= 0 || f0 <= 0) return identity();
    if (f0 > fs * 0.45) { if (type == EQC_LOWPASS) return identity(); f0 = fs * 0.45; }
    double w = 2 * M_PI * f0 / fs, cw = std::cos(w), al = std::sin(w) / (2 * q);
    double b0, b1, b2, a0 = 1 + al, a1 = -2 * cw, a2 = 1 - al;
    if (type == EQC_HIGHPASS) { b0 = (1 + cw) / 2; b1 = -(1 + cw); b2 = (1 + cw) / 2; }
    else if (type == EQC_LOWPASS) { b0 = (1 - cw) / 2; b1 = 1 - cw; b2 = (1 - cw) / 2; }
    else { b0 = 1; b1 = -2 * cw; b2 = 1; }
    return {b0 / a0, b1 / a0, b2 / a0, a1 / a0, a2 / a0};
}
Coef design_any(int type, double fs, double f0, double g, double q) {
    return type >= EQC_HIGHPASS ? design_pass(type, fs, f0, q) : design(type, fs, f0, g, q);
}
inline double bq(const Coef &c, double *z, double x) {
    double y = c.b0 * x + z[0];
    z[0] = c.b1 * x - c.a1 * y + z[1];
    z[1] = c.b2 * x - c.a2 * y;
    return y;
}
double onepole(double fs, double sec) { return 1.0 - std::exp(-1.0 / (sec * fs)); }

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

// un filtro della scheda Filtri: 1..4 biquad in serie
int user_coefs(const eqc_ufilter &u, double fs, Coef *out) {
    if (!u.enabled || fs <= 0) return 0;
    double f0 = std::fmax(10, std::fmin(fs * 0.49, u.freq)), g = std::fmax(-18, std::fmin(18, u.gain));
    double q = std::fmax(0.1, std::fmin(40, u.q > 0 ? u.q : 0.7071));
    switch (u.type) {
    case EQC_LOWSHELF: case EQC_HIGHSHELF:
        if (u.slope > 0) {   // pendenza S (RBJ): 1 = la piu' ripida senza gobba
            double S = std::fmax(0.1, std::fmin(1.0, u.slope)), A = std::pow(10.0, g / 40.0);
            q = 1.0 / std::sqrt((A + 1 / A) * (1 / S - 1) + 2);
        }
        out[0] = design(u.type, fs, f0, g, q); return 1;
    case EQC_HIGHPASS: case EQC_LOWPASS: {
        static const double Q24[2] = {0.5412, 1.3066}, Q48[4] = {0.5098, 0.6013, 0.9000, 2.5629};
        if (u.order >= 48) { for (int k = 0; k < 4; k++) out[k] = design_pass(u.type, fs, f0, Q48[k]); return 4; }
        if (u.order >= 24) { for (int k = 0; k < 2; k++) out[k] = design_pass(u.type, fs, f0, Q24[k]); return 2; }
        out[0] = design_pass(u.type, fs, f0, q); return 1;
    }
    case EQC_NOTCH: out[0] = design_pass(EQC_NOTCH, fs, f0, q); return 1;
    default: out[0] = design(EQC_PEAK, fs, f0, g, q); return 1;
    }
}

double mag_db(const Coef &c, double fs, double f) {
    double w = 2 * M_PI * f / fs;
    double c1 = std::cos(w), s1 = std::sin(w), c2 = std::cos(2 * w), s2 = std::sin(2 * w);
    double nr = c.b0 + c.b1 * c1 + c.b2 * c2, ni = -(c.b1 * s1 + c.b2 * s2);
    double dr = 1 + c.a1 * c1 + c.a2 * c2, di = -(c.a1 * s1 + c.a2 * s2);
    return 10 * std::log10((nr * nr + ni * ni) / (dr * dr + di * di) + 1e-30);
}

}  // namespace

// 0.40.5 il picco piu' alto fra un campione e l'altro: 7 filtri da kOsT coefficienti
#if defined(__x86_64__)
__attribute__((target("avx"))) static double os_peak_avx(const double *c, const double *h) {
    double tp = 0;
    for (int ph = 1; ph < kOsF; ph++, c += kOsT) {
        __m256d a = _mm256_setzero_pd(), b = a, d = a;
        for (int j = 0; j < kOsT; j += 12) {
            a = _mm256_add_pd(a, _mm256_mul_pd(_mm256_loadu_pd(c + j), _mm256_loadu_pd(h + j)));
            b = _mm256_add_pd(b, _mm256_mul_pd(_mm256_loadu_pd(c + j + 4), _mm256_loadu_pd(h + j + 4)));
            d = _mm256_add_pd(d, _mm256_mul_pd(_mm256_loadu_pd(c + j + 8), _mm256_loadu_pd(h + j + 8)));
        }
        double t[4]; _mm256_storeu_pd(t, _mm256_add_pd(_mm256_add_pd(a, b), d));
        tp = std::fmax(tp, std::fabs(t[0] + t[1] + t[2] + t[3]));
    }
    return tp;
}
#endif
static inline double os_peak(const double *c, const double *h) {
#if defined(__x86_64__)
    if (eqdac::has_avx()) return os_peak_avx(c, h);
#endif
    double tp = 0;
    for (int ph = 1; ph < kOsF; ph++, c += kOsT) {
        double a = 0, b = 0, d = 0, f = 0;
        for (int j = 0; j < kOsT; j += 4) { a += c[j] * h[j]; b += c[j + 1] * h[j + 1]; d += c[j + 2] * h[j + 2]; f += c[j + 3] * h[j + 3]; }
        tp = std::fmax(tp, std::fabs(a + b + d + f));
    }
    return tp;
}

struct eqc_engine {
    // stato dell'interfaccia (solo thread interfaccia)
    double fs;
    double graphic[EQC_BANDS];
    double gfilt[EQC_BANDS];   // guadagni reali dei filtri (compensati)
    double gq[EQC_BANDS];      // Q di ogni banda
    eqc_filter param[EQC_MAX_PARAM];
    int nparam;
    eqc_ufilter user[EQC_MAX_USER];
    int nuser;
    double profile_pre, level, presence, limThr;
    eqc_dsp dsp;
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
    double nightEnv, nightGain, nightLv;  // 0.13.3 limitatore Notte: livello medio e guadagno lento
    // true-peak: ritardo di anticipo e minimi richiesti
    double dly[2][kLA], ddry[2][kLA], need[kLA];
    int lpos;
    int limHold;               // campioni di attesa prima del rilascio (niente pompaggio)
    double hist[2][3];         // ultimi campioni per stimare i picchi fra un campione e l'altro
    double dcx[2], dcy[2];     // filtro anti-continua (valvolare)
    int lastType;
    double compEnv;            // livello seguito dal compressore (dB)
    std::atomic<float> compMin;
    double xlo[2], xhi[2], xasis[2];
    std::atomic<unsigned long> clips;
    std::atomic<unsigned long> hard;
    std::atomic<float> minLim;
    // stato dei moduli
    double fx[M_N];                     // dissolvenza acceso/spento di ogni modulo
    double zE[2][3][2], zV[2][2], zBM[2], zBP[4][2], bpE, zA[2][2], zD[2][2], dE, dG, zX[2][2], zP[2], pF, pS, pG;
    double amb[kAmbN][2]; int ambPos;
    double satZ[2][5][2], airZ[2][5][2], airE[2];                  // 0.13.9
    RevP revK;
    SatP satK; int satTypeCur;                                     // saturazione in uso (il tipo cambia solo da fermo)
    double rv[8][kRevN], rvPre[kRevPre], rvD[8], rvHz[2]; int rvPos, rvPrePos, revRoomCur; bool revClean;
    // convoluzione
    eqconv::FFT fft;
    eqconv::IR *convCur;
    std::atomic<eqconv::IR *> convPending, convRetired;
    double convFade, cdly[eqconv::B][2]; int cpos;
    // 0.38.0 Epidauro: quello che suona, quello che entra, e la dissolvenza
    struct RoomSlot { eqroom::Kernel *k = nullptr; };
    std::atomic<RoomSlot *> roomPend{nullptr}; std::atomic<RoomSlot *> roomOld{nullptr};
    RoomSlot *roomA = nullptr, *roomB = nullptr; double roomX = 0;
    // livello intelligente
    double agcG, agcMs, agcEnv, blkSs, blkPk, agcQuiet; int blkN; std::atomic<float> agcDb;
    double protG, protEnv, protHold, prPk; int prN; std::atomic<float> protDb, protPkDb, protTgDb;   // 0.13.6 protezione
    // 0.13.8 Solo bande (valori scritti dall'interfaccia, letti a ogni blocco)
    std::atomic<int> soloOn, soloListen, soloUse[EQC_SOLO_N]; std::atomic<float> soloLoT[EQC_SOLO_N], soloHiT[EQC_SOLO_N];
    double soloMix, soloG[EQC_SOLO_N], soloLo[EQC_SOLO_N], soloHi[EQC_SOLO_N];
    Coef soloC[EQC_SOLO_N][4]; double soloZ[EQC_SOLO_N][4][2][2]; int soloLive[EQC_SOLO_N];
    std::atomic<int> nanStage; std::atomic<unsigned long> nanCount;
    double chd[kChN][2]; int chPos, chCur[2], chOld[2], chXf[2];   // ritardo per canale (con dissolvenza al cambio)
    double swapMix;
    double widthNow, balNow[2], xfMix, compMix, limFade;   // lisciati: accendere/spegnere non fa click
    // Studio
    double bf[EQC_BANDS], qe[EQC_BANDS];   // frequenze e Q effettive delle bande grafiche (ISO o Bark)
    eqlin::Engine lin; eqlin::Kernel *linCur; std::atomic<eqlin::Kernel *> linPending, linRetired;
    int linNow, msNow, linLat; double sFade; int sHold;
    // 0.50.0 Tersite: bit 1 diagnosi, 2 picchi tagliati, 4 rumore di fondo; 0.50.1: 8 rombo e vento, 16 volume costante, 32 voce davanti, 64 canali storti, 128 profondita'
    bool tersTail;   // spento da poco: si finisce la dissolvenza (solo thread audio)
    std::atomic<float> tersGain; std::atomic<int> tersSide;
    tersite::Live *ters; std::atomic<int> tersMode, tersCut, tersSeq; std::atomic<double> tersHz[8]; int tersNow; std::atomic<unsigned long> tersFound; std::atomic<float> tersWorst;
    double linDry[kLinDly][2]; int linDpos;
    double dynSc[4][2][2], dynZ[4][2][2], dynEnv[4], dynGdb[4]; Coef dynC[4]; std::atomic<float> dynMin;
    double alBuf[kAlN][2]; int alPos, alXf, alFromN0[2]; double alFrom[2][kAlT];
    double osH[kOsF][kOsT], osHist[2][2 * kOsT]; int osPos, osQuiet[2], needQuiet; double osL1, osCeil; double boxR[kLA], boxSum; int boxPos;
    double lcZ[2][2][2][2], lcPre, lcPost, lcG, lcDbNow, lcSsPre, lcSsPost; int lcN; std::atomic<float> lcDb;
    unsigned rng; double dErr[2][3];
    double headroom;   // dB, <= 0
    eqc_dac dacSet; eqdac::Dac dac;   // 0.14.0
    float drPad[2][eqdac::kPad] = {}; int drW = 0;   // 0.48.2 il diretto (Parmenide) ritarda come il DAC
    eqc_timbre timSet; eqtim::Timbre tim;
    eqc_analog anaSet; eqana::Analog ana;   // 0.15.0
    std::atomic<int> bypassMatched{0};
    // 0.32.0 originale allo stesso volume: energia pesata K con e senza EQPec (media ~4 s), ferma mentre si ascolta l'originale
    double lmZ[2][2][2][2] = {}, lmPre = 0, lmPost = 0, lmRatio = 1, lmPk = 0;
    long lmN = 0; bool lmHeld = false;
    std::atomic<float> lmDb{0.f};
    double advPre = 0, inTrim = 0;
    // 0.16.3 analisi del solo DAC: cio' che entra nel DAC e cio' che ne esce (canale centrale), scritti dal thread audio
    float dcapIn[32768], dcapOut[32768]; std::atomic<unsigned> dcapW{0};
    eqc_dac respKey{}; std::vector<double> respF, respV;
    eqc_dac colKeyD{}; eqc_analog colKeyA{}; std::vector<double> colF, colV;   // 0.16.11   // 0.16.3 forma del DAC gia' calcolata (si rifa' solo se cambia)   // 0.16.3 quanto si abbassa il volume per lasciare posto a cio' che alza il Consigliere (dB, <= 0)   // il Bypass con lo stesso guadagno di EQPec (confronto allo stesso volume)
};

// Frequenze delle bande: ISO 1/3 d'ottava oppure 31 bande uguali sulla scala di Bark (Traunmuller) da 20 Hz a 20 kHz.
// Con Bark la Q si adatta alla larghezza della banda (in basso bande larghe, nei medi strette come l'orecchio).
static double bark(double f) { return 26.81 * f / (1960 + f) - 0.53; }
static double bark_inv(double z) { return 1960 * (z + 0.53) / (26.28 - z); }
static void set_scale(eqc_engine *e) {
    if (!e->dsp.bark_on) { for (int i = 0; i < EQC_BANDS; i++) { e->bf[i] = kFreqs[i]; e->qe[i] = e->gq[i]; } return; }
    const double z0 = bark(20), z1 = bark(18000), st = (z1 - z0) / (EQC_BANDS - 1);   // fino a 18 kHz: sotto Nyquist anche a 44,1 kHz
    for (int i = 0; i < EQC_BANDS; i++) {
        double z = z0 + i * st, f = bark_inv(z);
        double bw = bark_inv(z + st / 2) - bark_inv(z - st / 2);
        e->bf[i] = std::round(f * 10) / 10;
        // a parita' di cursore Q (2,0 = normale) la banda copre il suo tratto di Bark come 1/3 d'ottava copre il suo
        e->qe[i] = std::fmax(0.3, std::fmin(12.0, e->gq[i] * (f / bw) / 4.32 * (f > 8000 ? 0.75 : 1.0)));
    }
}

// Correzione dell'interazione fra bande vicine: la risposta alle 31 frequenze centrali
// deve essere uguale ai cursori (curva liscia, niente "montagne russe").
static void compensate(eqc_engine *e) {
    bool flat = true;
    for (int i = 0; i < EQC_BANDS; i++) { e->gfilt[i] = e->graphic[i]; if (e->graphic[i] != 0) flat = false; }
    if (flat) return;
    const double fs = e->fs;
    const int K = EQC_BANDS;
    // matrice di influenza: quanti dB da' ogni banda (per 1 dB) alle frequenze dei cursori
    static thread_local double Bm[EQC_BANDS][EQC_BANDS];
    for (int i = 0; i < K; i++)
        for (int k = 0; k < K; k++) Bm[i][k] = mag_db(design(EQC_PEAK, fs, e->bf[i], 6.0, e->qe[i]), fs, e->bf[k]) / 6.0;
    // minimi quadrati con un piccolo freno (niente guadagni enormi alternati): (B Bt + l I) d = B err
    double M[EQC_BANDS][EQC_BANDS + 1], best[EQC_BANDS], bestErr = 1e9;
    for (int it = 0; it < 40; it++) {
        double err[EQC_BANDS], worst = 0;
        for (int k = 0; k < K; k++) {
            double r = 0;
            for (int i = 0; i < K; i++) if (e->gfilt[i] != 0) r += mag_db(design(EQC_PEAK, fs, e->bf[i], e->gfilt[i], e->qe[i]), fs, e->bf[k]);
            err[k] = e->graphic[k] - r;
            if (k < K - 1 || e->dsp.bark_on) worst = std::fmax(worst, std::fabs(err[k]));
        }
        if (worst < bestErr) { bestErr = worst; for (int i = 0; i < K; i++) best[i] = e->gfilt[i]; }
        if (worst < 0.03) break;
        for (int i = 0; i < K; i++) {
            for (int j = 0; j < K; j++) { double v = 0; for (int k = 0; k < K; k++) v += Bm[i][k] * Bm[j][k]; M[i][j] = v + (i == j ? 0.002 : 0); }
            double v = 0; for (int k = 0; k < K; k++) v += Bm[i][k] * err[k]; M[i][K] = v;
        }
        for (int c = 0; c < K; c++) {   // Gauss con pivot
            int pv = c; for (int r = c + 1; r < K; r++) if (std::fabs(M[r][c]) > std::fabs(M[pv][c])) pv = r;
            if (pv != c) for (int j = 0; j <= K; j++) std::swap(M[c][j], M[pv][j]);
            double d = M[c][c]; if (std::fabs(d) < 1e-12) continue;
            for (int r = 0; r < K; r++) if (r != c) { double f = M[r][c] / d; if (f != 0) for (int j = c; j <= K; j++) M[r][j] -= f * M[c][j]; }
        }
        for (int i = 0; i < K; i++) {
            double d = std::fabs(M[i][i]) > 1e-12 ? M[i][K] / M[i][i] : 0;
            e->gfilt[i] = std::fmax(-30, std::fmin(30, e->gfilt[i] + d));
        }
    }
    for (int i = 0; i < K; i++) e->gfilt[i] = best[i];   // la soluzione migliore trovata
}

// Loudness: piu' il volume del Mac e' basso, piu' tornano bassi (100 Hz) e alti (10 kHz).
static void loudness(eqc_engine *e, double &lb, double &lt) {
    lb = lt = 0;
    if (!e->dsp.loud_on) return;
    double v = std::fmax(0, std::fmin(1, e->dsp.mac_volume));
    double k = std::fmax(0, std::fmin(1, (1 - v) / 0.75)) * std::fmax(0, std::fmin(1, e->dsp.loud_strength));
    lb = 10 * k; lt = 4 * k;
}

static void publish(eqc_engine *e) {
    Params &p = e->slots[e->w];
    int n = 0;
    for (int i = 0; i < EQC_BANDS; i++) p.c[n++] = design(EQC_PEAK, e->fs, e->bf[i], e->gfilt[i], e->qe[i]);
    for (int i = 0; i < e->nparam; i++) {
        const eqc_filter &f = e->param[i];
        p.c[n++] = f.enabled ? design(f.type, e->fs, f.freq, f.gain, f.q) : identity();
    }
    for (; n < EQC_BANDS + EQC_MAX_PARAM; n++) p.c[n] = identity();
    for (int i = 0; i < EQC_MAX_USER; i++) {   // scheda Filtri: posti fissi, cosi' la rampa lega sempre lo stesso filtro
        Coef uc[kUserSt]; int m = i < e->nuser ? user_coefs(e->user[i], e->fs, uc) : 0;
        for (int k = 0; k < kUserSt; k++) p.c[n++] = k < m ? uc[k] : identity();
    }
    p.c[n++] = design(EQC_PEAK, e->fs, kPresenceF, e->presence, kPresenceQ);
    double lb, lt; loudness(e, lb, lt);
    p.c[n++] = design(EQC_LOWSHELF, e->fs, 80, e->dsp.bass_on ? e->dsp.bass_db : 0, 0.7);
    p.c[n++] = design(EQC_LOWSHELF, e->fs, 100, lb, 0.7);
    p.c[n++] = design(EQC_HIGHSHELF, e->fs, 10000, lt, 0.7);
    const eqc_dsp &d = e->dsp;
    const double fs = e->fs;
    p.c[n++] = design(EQC_HIGHSHELF, fs, 10000, d.treble_on ? std::fmax(-6, std::fmin(6, d.treble_db)) : 0, 0.7);
    p.c[n++] = d.hp_on ? design_pass(EQC_HIGHPASS, fs, std::fmax(15, std::fmin(150, d.hp_freq)), 0.7071) : identity();
    p.c[n++] = d.lp_on ? design_pass(EQC_LOWPASS, fs, std::fmax(4000, std::fmin(22000, d.lp_freq)), 0.7071) : identity();
    for (int k = 1; k <= 3; k++) p.c[n++] = d.hum_on ? design_pass(EQC_NOTCH, fs, (d.hum_mains == 60 ? 60 : 50) * k, 20) : identity();
    for (int k = 0; k < 6; k++) {
        const eqc_filter &f = d.spk[k];
        p.c[n++] = (d.spk_on && k < d.spk_n && f.enabled) ? design_any(f.type, fs, f.freq, f.gain, f.q) : identity();
    }
    double ek = d.elec_on ? std::fmax(0, std::fmin(2, d.elec_amount)) : 0;
    p.c[n++] = design(EQC_LOWSHELF, fs, 70, d.elec_bass * ek, 0.7);
    p.c[n++] = design(EQC_PEAK, fs, 90, std::fmin(8, d.elec_zout * ek), 1.4);
    p.c[n++] = design(EQC_PEAK, fs, 1200, d.elec_bloom * ek, 0.8);
    p.c[n++] = design(EQC_PEAK, fs, 3000, d.elec_pres * ek, 1.0);
    p.c[n++] = design(EQC_HIGHSHELF, fs, 12000, d.elec_air * ek, 0.7);
    p.c[n++] = design(EQC_LOWSHELF, fs, 100, std::fmax(-6, std::fmin(6, d.auto_bass)), 0.7);
    p.c[n++] = design(EQC_HIGHSHELF, fs, 8000, std::fmax(-6, std::fmin(6, d.auto_treble)), 0.7);
    {   // Respiro: aria sopra 12 kHz, corpo sotto 90 Hz; col corpo un passa-alto a 22 Hz (niente rombo)
        double ra = std::fmax(0, std::fmin(4, d.resp_air_db)), rb = std::fmax(0, std::fmin(4, d.resp_body_db));
        p.c[n++] = design(EQC_HIGHSHELF, fs, 12000, ra, 0.7);
        p.c[n++] = design(EQC_LOWSHELF, fs, 90, rb, 0.7);
        p.c[n++] = rb > 0 ? design_pass(EQC_HIGHPASS, fs, 22, 0.7071) : identity();
        // Brillantezza 0.13.2: scaffale pulito sopra 9 kHz, fino a +3 dB (lineare, nessuna armonica)
        p.c[n++] = design(EQC_HIGHSHELF, fs, 9000, d.exc_on ? 3.0 * std::fmax(0, std::fmin(1, d.exc)) : 0, 0.7);
    }
    for (int c = 0; c < 2; c++) p.dlyN[c] = std::max(0, std::min(kChN - 1, (int)std::lround(std::fmax(0, std::fmin(20, c ? d.delay_r_ms : d.delay_l_ms)) * fs / 1000)));
    p.swap = d.swap_lr ? 1 : 0;
    p.agc = d.agc_on; p.agcAmt = std::fmax(0, std::fmin(1, d.agc_amount)); p.agcCeilDb = e->limThr;
    {   // protezione: quanto puo' lavorare il limitatore prima che la protezione abbassi l'ingresso
        p.prot = d.prot_on ? 1 : 0;
        const int lt = e->limType; const double th = e->limThr;
        p.protTarget = lt == EQC_LIM_OFF ? -1.0                                  // senza limitatore: niente taglio (anche fra i campioni)
                     : (lt == EQC_LIM_TUBE || lt == EQC_LIM_TAPE) ? th + 1.0      // saturazione: solo un filo
                     : lt == EQC_LIM_DENSE ? th + 4.0 : lt == EQC_LIM_NIGHT ? th + 8.0
                     : th + 2.0;                                                // true-peak/morbido/lento: fino a 2 dB, trasparente
        if (d.prot_manual) p.protTarget = std::fmax(-12.0, std::fmin(0.0, d.prot_target));   // 0.13.10 manuale: il tuo limite
    }
    // moduli dopo il Livello
    const double REF_A = std::pow(10.0, -12 / 20.0);
    p.on[M_ELEC] = d.elec_on && (d.elec_h2 > 0 || d.elec_h3 > 0) && ek > 0;
    p.a2 = ek * 2.0 * (d.elec_h2 / 100.0) / REF_A; p.a3 = ek * 4.0 * (d.elec_h3 / 100.0) / (REF_A * REF_A);
    p.eLP1 = design_pass(EQC_LOWPASS, fs, 5000, 0.5412); p.eLP2 = design_pass(EQC_LOWPASS, fs, 5000, 1.3066); p.eDC = design_pass(EQC_HIGHPASS, fs, 15, 0.7071);
    double vg = std::fmax(0, std::fmin(8, d.voice_db));
    p.on[M_VOICE] = d.voice_on && vg > 0;
    p.vPk = design(EQC_PEAK, fs, 2500, vg, 0.9); p.vLs = design(EQC_LOWSHELF, fs, 150, -2.0 * vg / 4.5, 0.7071);
    p.on[M_BMONO] = d.bmono_on; p.bmHP = design_pass(EQC_HIGHPASS, fs, 120, 0.7071);
    p.on[M_BPLUS] = d.bplus_on && d.bplus > 0; p.bpAmt = 0.13 * std::fmax(0, std::fmin(1, d.bplus));
    p.bpLP = design_pass(EQC_LOWPASS, fs, 100, 0.7071); p.bpHP = design_pass(EQC_HIGHPASS, fs, 25, 0.7071);
    p.bpD1 = design_pass(EQC_HIGHPASS, fs, 30, 0.7071); p.bpD2 = design_pass(EQC_LOWPASS, fs, 250, 0.7071); p.bpEnv = onepole(fs, 0.03);
    p.on[M_AMB] = d.amb_on && d.amb > 0; p.ambA = std::fmax(0, std::fmin(1, d.amb));
    static const double TAP[6] = {7.1, 11.3, 17.9, 23.7, 31.3, 41.9};
    for (int k = 0; k < 6; k++) p.tapD[k] = std::min(kAmbN - 1, (int)(TAP[k] * fs / 1000));
    p.ambLP = design_pass(EQC_LOWPASS, fs, 6000, 0.7071);
    p.on[M_DESS] = d.dess_on && d.dess > 0; p.dThr = -20 - 20 * std::fmax(0, std::fmin(1, d.dess));
    p.dHP = design_pass(EQC_HIGHPASS, fs, 5500, 0.7071); p.dEnv = onepole(fs, 0.005); p.dRel = onepole(fs, 0.08);
    p.on[M_WARM] = d.warm_on && d.warm_db > 0; p.warmD = std::pow(10, std::fmax(0, std::fmin(12, d.warm_db)) / 20);
    {   // 0.13.9 Saturazione: armoniche solo dalla parte bassa (niente aliasing), poi via la continua
        double k = std::fmax(0, std::fmin(1, d.sat)); int t = d.sat_type < 0 || d.sat_type > 2 ? 0 : d.sat_type;
        p.on[M_SAT] = d.sat_on && k > 0; p.sat.type = t;
        p.sat.a = t == 0 ? 0.08 * k : t == 1 ? 0.0 : 0.10 * k;      // 2a armonica
        p.sat.b = t == 0 ? 0.02 * k : t == 1 ? 0.20 * k : 0.15 * k;  // 3a armonica
        double fc = t == 2 ? 150 : 5000;
        p.sat.lp1 = design_pass(EQC_LOWPASS, fs, fc, 0.7071); p.sat.lp2 = p.sat.lp1;
        p.sat.dc = design_pass(EQC_HIGHPASS, fs, 12, 0.7071);
        p.sat.bump = t == 1 ? design_any(EQC_PEAK, fs, 70, 1.0 * k, 1.0) : identity();
        p.sat.hs = t == 1 ? design_any(EQC_HIGHSHELF, fs, 14000, -1.0 * k, 0.7071) : identity();
    }
    {   // 0.13.9 Aria: dalla banda 5-10 kHz nascono armoniche pari (10-20 kHz) a livello costante e basso
        double k = std::fmax(0, std::fmin(1, d.air));
        p.on[M_AIR] = d.air_on && k > 0; p.airA = 0.08 * k;
        p.airHP = design_pass(EQC_HIGHPASS, fs, 5000, 0.7071); p.airLP = design_pass(EQC_LOWPASS, fs, std::fmin(10000, 0.22 * fs), 0.7071);
        p.airHP2 = design_pass(EQC_HIGHPASS, fs, 9000, 0.7071); p.airHP3 = p.airHP2;
        p.airShelf = design_any(EQC_HIGHSHELF, fs, 12000, 2.0 * k, 0.7071);
        p.airAtk = onepole(fs, 0.005); p.airRel = onepole(fs, 0.05);
    }
    {   // 0.13.9 Riverbero: 8 linee di ritardo con matrice di Hadamard, coda smorzata negli alti, niente bassi (sotto 150 Hz)
        static const double LEN[8] = {29.7, 37.1, 41.1, 43.7, 53.3, 59.9, 67.7, 73.1};
        static const double SC[4] = {0.35, 0.8, 1.0, 1.5}, T60[4] = {0.5, 1.3, 1.9, 3.2}, PRE[4] = {4, 12, 20, 30}, DAMP[4] = {7000, 6000, 5000, 4000};
        int r = d.rev_room < 0 || d.rev_room > 3 ? 0 : d.rev_room;
        double k = std::fmax(0, std::fmin(1, d.rev));
        p.on[M_REV] = d.rev_on && k > 0; p.rev.room = r; p.rev.mix = 0.32 * k;
        for (int i = 0; i < 8; i++) {
            p.rev.len[i] = std::max(1, std::min(kRevN - 1, (int)(LEN[i] * SC[r] * fs / 1000)));
            p.rev.g[i] = std::pow(10.0, -3.0 * p.rev.len[i] / (T60[r] * fs));
        }
        p.rev.pre = std::max(1, std::min(kRevPre - 1, (int)(PRE[r] * fs / 1000)));
        p.rev.damp = 1.0 - std::exp(-2 * M_PI * DAMP[r] / fs);
        p.rev.hp = design_pass(EQC_HIGHPASS, fs, 150, 0.7071);
    }
    p.on[M_EXC] = false;   // 0.13.2: Brillantezza non genera piu' armoniche (dava distorsione): ora e' uno scaffale pulito
    p.excA = 3.0 * std::fmax(0, std::fmin(1, d.exc)); p.exHP = design_pass(EQC_HIGHPASS, fs, 3500, 0.7071);
    p.on[M_PUNCH] = d.punch_on && d.punch > 0; p.puAmt = 0.6 * std::fmax(0, std::fmin(1, d.punch));
    p.puHP = design_pass(EQC_HIGHPASS, fs, 300, 0.7071); p.puF = onepole(fs, 0.005); p.puS = onepole(fs, 0.08); p.puG = onepole(fs, 0.003);
    p.conv = d.conv_on; p.convMix = std::fmax(0, std::fmin(1, d.conv_mix));
    double b = d.bal_on ? std::fmax(-1, std::fmin(1, d.balance)) : 0;
    p.balL = b > 0 ? std::pow(10, -12 * b / 20) : 1; p.balR = b < 0 ? std::pow(10, 12 * b / 20) : 1;
    p.fadeStep = 1.0 / (0.02 * fs);
    // compressore: Dolce, Serale, Forte
    // 0.10.1: niente guadagno di recupero (makeup): il compressore abbassa i forti, non alza mai fruscio e totale
    static const double CP[3][6] = {{-20, 2.0, 6, 0.015, 0.300, 0}, {-32, 3.0, 8, 0.010, 0.400, 0}, {-24, 4.0, 6, 0.005, 0.150, 0}};
    int cp = e->dsp.comp_preset < 0 || e->dsp.comp_preset > 2 ? 0 : e->dsp.comp_preset;
    p.comp = e->dsp.comp_on; p.cThr = CP[cp][0]; p.cRatio = CP[cp][1]; p.cKnee = CP[cp][2];
    p.cAtk = 1 - std::exp(-1.0 / (CP[cp][3] * e->fs)); p.cRel = 1 - std::exp(-1.0 / (CP[cp][4] * e->fs)); p.cMakeup = CP[cp][5];
    // crossfeed alla Bauer (bs2b): Leggero 650 Hz/9.5 dB, Medio 700/6.0, Forte 700/4.5
    static const double XF[3][2] = {{650, 9.5}, {700, 6.0}, {700, 4.5}};
    int xl = e->dsp.xfeed_level < 0 || e->dsp.xfeed_level > 2 ? 1 : e->dsp.xfeed_level;
    p.xf = e->dsp.xfeed_on;
    {
        double level = XF[xl][1], fc = XF[xl][0];
        double GB_lo = level * -5.0 / 6.0 - 3.0, GB_hi = level / 6.0 - 3.0;
        double G_lo = std::pow(10, GB_lo / 20.0), G_hi = 1.0 - std::pow(10, GB_hi / 20.0);
        double Fc_hi = fc * std::pow(2.0, (GB_lo - 20.0 * std::log10(G_hi)) / 12.0);
        double x = std::exp(-2.0 * M_PI * fc / e->fs);
        p.xb1lo = x; p.xa0lo = G_lo * (1.0 - x);
        x = std::exp(-2.0 * M_PI * Fc_hi / e->fs);
        p.xb1hi = x; p.xa0hi = 1.0 - G_hi * (1.0 - x); p.xa1hi = -x;
        p.xgain = 1.0 / (1.0 - G_hi + G_lo);
    }
    p.width = e->dsp.width_on ? std::fmax(0, std::fmin(2, e->dsp.width)) : 1.0;
    p.n = kMaxStages;
    p.limType = e->limType;
    p.ceil = std::pow(10.0, e->limThr / 20.0);
    {   // tetto: la curva piu' alta (tutti i filtri + Voce + preamp del profilo) piu' il Livello non supera mai il tetto
        double P = eqc_peak_gain(e);
        if (d.ceiling_db > 50) { e->headroom = 0; p.agcUpMax = 6; } else {
        double ceilDb = std::fmax(-20, std::fmin(0, d.ceiling_db));
        e->headroom = -std::fmax(0.0, P + e->level - ceilDb);
        p.agcUpMax = std::fmax(0.0, std::fmin(6.0, ceilDb - (P + e->level + e->headroom)));
    } }
    p.gain = std::pow(10.0, (e->level + e->profile_pre + e->headroom + e->advPre + e->inTrim) / 20.0);
    p.bypass = e->bypass;
    // ---- Studio ----
    p.ms = (d.ms_mode == 1 || d.ms_mode == 2) ? d.ms_mode : 0;
    p.lin = d.lin_on ? 1 : 0;
    if (p.lin) {   // Preciso: la stessa curva dei filtri come FIR simmetrico (fase lineare)
        int taps = eqlin::taps_for(fs);
        static thread_local double cf[kMaxStages][5];
        int m = 0;
        for (int i = 0; i < p.n; i++) {
            const Coef &c = p.c[i];
            if (c.b0 == 1 && c.b1 == 0 && c.b2 == 0 && c.a1 == 0 && c.a2 == 0) continue;
            cf[m][0] = c.b0; cf[m][1] = c.b1; cf[m][2] = c.b2; cf[m][3] = c.a1; cf[m][4] = c.a2; m++;
        }
        std::vector<double> mag;
        eqlin::cascade_mag(cf, m, 2 * taps + 1, mag);
        const std::vector<double> *m0 = &mag, *m1 = &mag;
        if (p.ms == 1) m1 = nullptr; else if (p.ms == 2) m0 = nullptr;
        eqlin::Kernel *k = eqlin::make(e->fft, taps, m0, m1);
        delete e->linRetired.exchange(nullptr, std::memory_order_acq_rel);
        delete e->linPending.exchange(k, std::memory_order_acq_rel);
        e->linLat = taps / 2 + eqconv::B;
    }
    p.dynN = 0;
    {
        int nd = std::max(0, std::min(4, d.dyn_n));
        for (int b = 0; b < 4; b++) {
            const eqc_dynband &db = d.dyn[b];
            auto &o = p.dyn[b];
            o.on = b < nd && db.on && db.range_db > 0.05;
            double f = std::fmax(30, std::fmin(fs * 0.45, db.freq > 0 ? db.freq : 1000)), q = std::fmax(0.3, std::fmin(10, db.q > 0 ? db.q : 1.4));
            double w = 2 * M_PI * f / fs;
            o.cw = std::cos(w); o.al = std::sin(w) / (2 * q);
            o.thr = std::fmax(-80, std::fmin(0, db.thr_db)); o.range = std::fmax(0, std::fmin(12, db.range_db));
            double a0 = 1 + o.al;   // passa-banda (0 dB al centro) per ascoltare la banda
            o.bp = {o.al / a0, 0, -o.al / a0, -2 * o.cw / a0, (1 - o.al) / a0};
            if (b < nd) p.dynN = b + 1;
        }
        p.dynAtk = onepole(fs, 0.003); p.dynRel = onepole(fs, 0.120);
    }
    p.alOn = d.align_on ? 1 : 0;
    for (int c = 0; c < 2; c++) {
        double us = std::fmax(-2000, std::fmin(2000, d.align_us));
        double T = 0;
        if (p.alOn) T = kAlT / 2 + ((c == 1 && us > 0) || (c == 0 && us < 0) ? std::fabs(us) * fs / 1e6 : 0);
        int n0 = std::max(0, (int)std::floor(T) - (kAlT / 2 - 1));
        p.alN0[c] = n0;
        for (int k = 0; k < kAlT; k++) {
            double x = (n0 + k) - T, v;
            if (std::fabs(x) < 1e-12) v = 1; else v = std::sin(M_PI * x) / (M_PI * x);
            double wpos = (x + kAlT / 2) / kAlT;   // finestra di Blackman centrata sul ritardo
            double win = (wpos <= 0 || wpos >= 1) ? 0 : 0.42 - 0.5 * std::cos(2 * M_PI * wpos) + 0.08 * std::cos(4 * M_PI * wpos);
            p.alH[c][k] = T == 0 ? (k == 0 ? 1 : 0) : v * win;
        }
    }
    p.limComp = d.lim_comp ? 1 : 0;
    p.kwHP = design_pass(EQC_HIGHPASS, fs, 38, 0.5);
    p.kwHS = design(EQC_HIGHSHELF, fs, 1500, 4.0, 0.7071);
    p.dBits = (d.dither_bits == 16 || d.dither_bits == 24) ? d.dither_bits : 0;
    p.dShape = d.dither_shape ? 1 : 0;
    int old = e->shared.exchange(e->w | 4, std::memory_order_acq_rel);
    e->w = old & 3;
}

// azzera tutti gli stati audio (filtri, moduli, limitatore, convoluzione). Thread audio: niente allocazioni.
static void reset_state(eqc_engine *e) {
    e->dac.st.clear(); e->tim.st.clear(); e->ana.st.clear();
    std::memset(e->z, 0, sizeof(e->z));
    for (int i = 0; i < kMaxStages; i++) e->from[i] = e->cur.c[i];
    e->ramp = 0;
    std::memset(e->zE, 0, sizeof(e->zE)); std::memset(e->zV, 0, sizeof(e->zV)); std::memset(e->zBM, 0, sizeof(e->zBM));
    std::memset(e->zBP, 0, sizeof(e->zBP)); std::memset(e->zA, 0, sizeof(e->zA)); std::memset(e->zD, 0, sizeof(e->zD));
    std::memset(e->zX, 0, sizeof(e->zX)); std::memset(e->zP, 0, sizeof(e->zP)); std::memset(e->amb, 0, sizeof(e->amb));
    std::memset(e->satZ, 0, sizeof(e->satZ)); std::memset(e->airZ, 0, sizeof(e->airZ)); std::memset(e->airE, 0, sizeof(e->airE)); e->revClean = false;
    e->bpE = 0; e->dE = 0; e->dG = 1; e->pF = e->pS = e->pG = 0;
    e->widthNow = 1; e->balNow[0] = e->balNow[1] = 1; e->xfMix = 0; e->compMix = 0; e->limFade = 1; e->nightEnv = 0; e->nightGain = 1; e->nightLv = -200;
    e->compEnv = -120; std::memset(e->xlo, 0, sizeof(e->xlo)); std::memset(e->xhi, 0, sizeof(e->xhi)); std::memset(e->xasis, 0, sizeof(e->xasis));
    e->limGain = 1; e->limHold = 0; std::memset(e->dly, 0, sizeof(e->dly)); std::memset(e->ddry, 0, sizeof(e->ddry)); std::memset(e->hist, 0, sizeof(e->hist));
    for (double &v : e->need) v = 1;
    e->dcx[0] = e->dcx[1] = e->dcy[0] = e->dcy[1] = 0;
    e->agcG = 1; e->agcMs = -1; e->agcEnv = -120; e->blkSs = 0; e->blkPk = 0; e->blkN = 0; e->agcQuiet = 0;
    e->protG = 1; e->protEnv = -120; e->protHold = 0; e->prPk = 0; e->prN = 0; e->protDb.store(0.f);
    std::memset(e->soloZ, 0, sizeof(e->soloZ));
    if (!std::isfinite(e->gainNow)) e->gainNow = e->cur.gain;
    std::memset(e->lmZ, 0, sizeof(e->lmZ)); e->lmPre = e->lmPost = 0; e->lmN = 0; e->lmPk = 0;
    if (!std::isfinite(e->lmRatio)) e->lmRatio = 1;
    std::memset(e->cdly, 0, sizeof(e->cdly)); std::memset(e->chd, 0, sizeof(e->chd));
    e->lin.clear(); e->lin.k = e->linCur; std::memset(e->linDry, 0, sizeof(e->linDry));
    std::memset(e->dynSc, 0, sizeof(e->dynSc)); std::memset(e->dynZ, 0, sizeof(e->dynZ));
    for (int b = 0; b < 4; b++) { e->dynEnv[b] = 0; e->dynGdb[b] = 0; e->dynC[b] = identity(); }
    std::memset(e->alBuf, 0, sizeof(e->alBuf)); e->alXf = 0;
    std::memset(e->osHist, 0, sizeof(e->osHist)); for (double &v : e->boxR) v = 1; e->boxSum = kLA - kOsT / 2 + 1; std::memset(e->lcZ, 0, sizeof(e->lcZ)); std::memset(e->dErr, 0, sizeof(e->dErr));
    e->lcSsPre = e->lcSsPost = 0; e->lcN = 0;
    for (auto *q : {e->roomA, e->roomB}) if (q && q->k) q->k->clear();
    if (e->convCur) {
        eqconv::IR *c = e->convCur;
        std::fill(c->fdl.begin(), c->fdl.end(), eqconv::cpx(0, 0));
        std::memset(c->prev, 0, sizeof(c->prev)); std::memset(c->inb, 0, sizeof(c->inb)); std::memset(c->outb, 0, sizeof(c->outb));
    }
}

extern "C" {

int eqc_take_nan(eqc_engine *e, unsigned long *count) { if (count) *count = e->nanCount.load(); return e->nanStage.exchange(0); }

eqc_engine *eqc_create(double fs) {
    eqc_engine *e = new (std::nothrow) eqc_engine();
    if (!e) return nullptr;
    e->fs = fs > 0 ? fs : 48000;
    e->ters = nullptr; e->tersMode.store(0); e->tersTail = false; e->tersGain.store(0.f); e->tersSide.store(0); e->tersCut.store(0); e->tersSeq.store(0); for (auto &h : e->tersHz) h.store(0); e->tersFound.store(0); e->tersWorst.store(0.f);
    e->w = 0; e->r = 1; e->shared.store(2);
    e->level = 0; e->profile_pre = 0; e->presence = 0; e->limType = EQC_LIM_SOFT; e->limThr = -0.5; e->bypass = 0; e->nparam = 0; e->nuser = 0;
    for (double &g : e->graphic) g = 0;
    for (double &g : e->gfilt) g = 0;
    for (double &q : e->gq) q = kGraphicQ;
    std::memset(e->z, 0, sizeof(e->z));
    for (int i = 0; i < kMaxStages; i++) e->cur.c[i] = e->from[i] = identity();
    e->cur.n = kMaxStages; e->cur.gain = 1; e->cur.bypass = 0;
    for (auto &s : e->slots) s = e->cur;
    e->gainNow = 1; e->mix = 1; e->limGain = 1; e->limHold = 0;
    for (double &v : e->fx) v = 0;
    std::memset(e->zE, 0, sizeof(e->zE)); std::memset(e->zV, 0, sizeof(e->zV)); std::memset(e->zBM, 0, sizeof(e->zBM));
    std::memset(e->zBP, 0, sizeof(e->zBP)); std::memset(e->zA, 0, sizeof(e->zA)); std::memset(e->zD, 0, sizeof(e->zD));
    std::memset(e->zX, 0, sizeof(e->zX)); std::memset(e->zP, 0, sizeof(e->zP)); std::memset(e->amb, 0, sizeof(e->amb));
    std::memset(e->satZ, 0, sizeof(e->satZ)); std::memset(e->airZ, 0, sizeof(e->airZ)); std::memset(e->airE, 0, sizeof(e->airE)); e->revClean = false;
    e->bpE = 0; e->dE = 0; e->dG = 1; e->pF = e->pS = e->pG = 0; e->ambPos = 0;
    e->fft.init(eqconv::N); e->convCur = nullptr; e->convPending.store(nullptr); e->convRetired.store(nullptr);
    e->convFade = 0; std::memset(e->cdly, 0, sizeof(e->cdly)); e->cpos = 0;
    e->agcG = 1; e->agcMs = -1; e->agcEnv = -120; e->blkSs = 0; e->blkPk = 0; e->blkN = 0; e->agcQuiet = 0; e->agcDb.store(0.f);
    e->protG = 1; e->protEnv = -120; e->protHold = 0; e->prPk = 0; e->prN = 0; e->protDb.store(0.f); e->protPkDb.store(-120.f); e->protTgDb.store(0.f);
    e->soloOn.store(0); e->soloListen.store(-1); e->soloMix = 0;
    e->revRoomCur = -1; e->revClean = false; e->satTypeCur = -1; e->rvPos = 0; e->rvPrePos = 0;
    for (int w = 0; w < EQC_SOLO_N; w++) { e->soloUse[w].store(0); e->soloLoT[w].store(20.f); e->soloHiT[w].store(20000.f); e->soloG[w] = 0; e->soloLo[w] = 0; e->soloHi[w] = 0; e->soloLive[w] = 0; }
    std::memset(e->soloZ, 0, sizeof(e->soloZ)); e->nanStage.store(0); e->nanCount.store(0);
    std::memset(e->chd, 0, sizeof(e->chd)); e->chPos = 0; e->swapMix = 0;
    for (int c = 0; c < 2; c++) { e->chCur[c] = e->chOld[c] = 0; e->chXf[c] = 0; }
    std::memset(e->dly, 0, sizeof(e->dly)); std::memset(e->ddry, 0, sizeof(e->ddry)); std::memset(e->hist, 0, sizeof(e->hist));
    for (double &v : e->need) v = 1;
    std::memset(&e->dsp, 0, sizeof(e->dsp)); e->dsp.width = 1; e->dsp.xfeed_level = 1; e->dsp.mac_volume = 1; e->dsp.loud_strength = 0.5; e->dsp.bass_db = 3; e->dsp.ceiling_db = 99; e->headroom = 0;   // senza eqc_set_dsp: nessun tetto (compatibile)
    e->compEnv = -120; e->compMin.store(1.f); std::memset(e->xlo, 0, sizeof(e->xlo)); std::memset(e->xhi, 0, sizeof(e->xhi)); std::memset(e->xasis, 0, sizeof(e->xasis));
    e->lpos = 0; e->dcx[0] = e->dcx[1] = e->dcy[0] = e->dcy[1] = 0; e->lastType = EQC_LIM_SOFT; e->nightEnv = 0; e->nightGain = 1; e->nightLv = -200; e->widthNow = 1; e->balNow[0] = e->balNow[1] = 1; e->xfMix = 0; e->compMix = 0; e->limFade = 1;
    e->cur.limType = EQC_LIM_SOFT; for (int &o : e->cur.on) o = 0; e->cur.conv = 0; e->cur.balL = e->cur.balR = 1; e->cur.agc = 0; e->cur.dlyN[0] = e->cur.dlyN[1] = 0; e->cur.swap = 0; e->cur.comp = 0; e->cur.xf = 0; e->cur.width = 1; e->cur.ceil = std::pow(10.0, -0.5 / 20); e->ramp = 0; e->clips.store(0); e->hard.store(0); e->minLim.store(1.f);
    // Studio
    e->lin.init(&e->fft); e->linCur = nullptr; e->linPending.store(nullptr); e->linRetired.store(nullptr);
    e->linNow = 0; e->msNow = 0; e->linLat = 0; e->sFade = 1; e->sHold = 0;
    e->tersNow = 0;
    std::memset(e->linDry, 0, sizeof(e->linDry)); e->linDpos = 0;
    std::memset(e->dynSc, 0, sizeof(e->dynSc)); std::memset(e->dynZ, 0, sizeof(e->dynZ));
    for (int b = 0; b < 4; b++) { e->dynEnv[b] = 0; e->dynGdb[b] = 0; e->dynC[b] = identity(); }
    e->dynMin.store(0.f);
    std::memset(e->alBuf, 0, sizeof(e->alBuf)); e->alPos = 0; e->alXf = 0; e->alFromN0[0] = e->alFromN0[1] = 0;
    std::memset(e->alFrom, 0, sizeof(e->alFrom)); e->alFrom[0][0] = e->alFrom[1][0] = 1;
    e->cur.alOn = 0; e->cur.alN0[0] = e->cur.alN0[1] = 0; std::memset(e->cur.alH, 0, sizeof(e->cur.alH)); e->cur.alH[0][0] = e->cur.alH[1][0] = 1;
    e->cur.lin = 0; e->cur.ms = 0; e->cur.dynN = 0; e->cur.limComp = 0; e->cur.dBits = 0; e->cur.dShape = 0;
    for (auto &s : e->slots) s = e->cur;
    {   // true-peak: interpolatore x8 (sinc con finestra di Kaiser, 192 coefficienti)
        const int L = kOsF * kOsT; const double beta = 8.0;
        auto i0 = [](double x) { double s = 1, t = 1; for (int k = 1; k < 30; k++) { t *= (x / 2) / k; s += t * t; } return s; };
        for (int n = 0; n < L; n++) {
            double m = n - L / 2.0, x = m / (double)kOsF;   // centro su un campione: le fasi cadono a 0, 1/8, 2/8...
            double sn = std::fabs(x) < 1e-12 ? 1 : std::sin(M_PI * x) / (M_PI * x);
            double r = m / (L / 2.0);
            double w = i0(beta * std::sqrt(std::fmax(0, 1 - r * r))) / i0(beta);
            e->osH[n % kOsF][n / kOsF] = sn * w;
        }
        for (int ph = 0; ph < kOsF; ph++) { double sum = 0; for (int j = 0; j < kOsT; j++) sum += e->osH[ph][j]; for (int j = 0; j < kOsT; j++) e->osH[ph][j] /= sum;
            double l1 = 0; for (int j = 0; j < kOsT; j++) l1 += std::fabs(e->osH[ph][j]); e->osL1 = std::fmax(e->osL1, l1); }
        std::memset(e->osHist, 0, sizeof(e->osHist));
    }
    for (double &v : e->boxR) v = 1; e->boxSum = kLA - kOsT / 2 + 1; e->boxPos = 0;
    std::memset(e->lcZ, 0, sizeof(e->lcZ)); e->lcPre = e->lcPost = 0; e->lcSsPre = e->lcSsPost = 0; e->lcN = 0; e->lcG = 1; e->lcDbNow = 0; e->lcDb.store(0.f);
    e->rng = 22222u; std::memset(e->dErr, 0, sizeof(e->dErr));
    set_scale(e);
    publish(e);
    return e;
}

void eqc_destroy(eqc_engine *e) {
    if (!e) return;
    delete e->convCur; delete e->convPending.exchange(nullptr); delete e->convRetired.exchange(nullptr);
    for (auto *q : {e->roomA, e->roomB, e->roomPend.exchange(nullptr), e->roomOld.exchange(nullptr)}) if (q) { delete q->k; delete q; }
    delete e->linCur; delete e->linPending.exchange(nullptr); delete e->linRetired.exchange(nullptr); delete e->ters;
    delete e;
}
void eqc_housekeeping(eqc_engine *e) { if (auto *q = e->roomOld.exchange(nullptr, std::memory_order_acq_rel)) { delete q->k; delete q; } e->dac.collect(); e->tim.collect(); e->ana.collect(); delete e->convRetired.exchange(nullptr, std::memory_order_acq_rel); delete e->linRetired.exchange(nullptr, std::memory_order_acq_rel); }
double eqc_graphic_freq(eqc_engine *e, int b) { return (b >= 0 && b < EQC_BANDS) ? e->bf[b] : 0; }
/* 0.50.0 Tersite */
int eqc_set_tersite(eqc_engine *e, int flags, double noise_db) {
    flags &= 255;
    if (flags && !e->ters) {   // la memoria si prende qui (interfaccia), mai nel thread audio; resta fino alla fine
        tersite::Live *t = new (std::nothrow) tersite::Live;
        if (!t) return 1;
        t->init(e->fs); e->ters = t;
    }
    e->tersCut.store((int)std::lround(std::fmax(0, std::fmin(24, noise_db)) * 10), std::memory_order_relaxed);
    e->tersMode.store(flags, std::memory_order_release);
    return 0;
}
void eqc_set_tersite_tones(eqc_engine *e, const double *hz, int n) {
    bool same = true;
    for (int i = 0; i < 8; i++) { double v = i < n ? hz[i] : 0; if (std::fabs(e->tersHz[i].load(std::memory_order_relaxed) - v) > 0.05) same = false; }
    if (same) return;   // la stessa lista non si riaccende
    for (int i = 0; i < 8; i++) e->tersHz[i].store(i < n ? hz[i] : 0, std::memory_order_relaxed);
    e->tersSeq.fetch_add(1, std::memory_order_release);
}
unsigned long eqc_take_tersite(eqc_engine *e, double *worst_db) {
    if (worst_db) *worst_db = e->tersWorst.exchange(0.f, std::memory_order_relaxed);
    return e->tersFound.exchange(0, std::memory_order_relaxed);
}
double eqc_tersite_gain_db(eqc_engine *e) { return e->tersGain.load(std::memory_order_relaxed); }
int eqc_tersite_side(eqc_engine *e) { return e->tersSide.load(std::memory_order_relaxed); }
int eqc_extra_latency(eqc_engine *e) {
    int n = e->dac.sticky.load(std::memory_order_relaxed) ? eqdac::kFix : 0;   // 0.48.2 dalla prima accensione il DAC virtuale ritarda sempre uguale
    { const int m = e->tersMode.load(std::memory_order_relaxed); if (m & 2) n += tersite::kD; if (m & 36) n += tersite::Hush::size(e->fs); }
    if (e->dsp.lin_on) n += eqlin::taps_for(e->fs) / 2 + eqconv::B;
    if (e->dsp.align_on) n += kAlT / 2 + (int)std::lround(std::fabs(std::fmax(-2000, std::fmin(2000, e->dsp.align_us))) * e->fs / 2e6);
    return n;
}
double eqc_take_dyn_db(eqc_engine *e) { return e->dynMin.exchange(0.f, std::memory_order_relaxed); }
double eqc_lim_makeup_db(eqc_engine *e) { return e->lcDb.load(std::memory_order_relaxed); }
double eqc_headroom_db(eqc_engine *e) { return e->headroom; }
void eqc_set_solo(eqc_engine *e, int on, const double lo[EQC_SOLO_N], const double hi[EQC_SOLO_N], const int use[EQC_SOLO_N], int listen) {
    if (!e) return;
    for (int w = 0; w < EQC_SOLO_N; w++) {
        double a = std::fmax(10.0, std::fmin(40000.0, lo[w])), b = std::fmax(10.0, std::fmin(40000.0, hi[w]));
        if (b < a * 1.05) b = a * 1.05;
        e->soloLoT[w].store((float)a); e->soloHiT[w].store((float)b); e->soloUse[w].store(use[w] ? 1 : 0);
    }
    e->soloListen.store(listen < -1 || listen >= EQC_SOLO_N ? -1 : listen);
    e->soloOn.store(on ? 1 : 0);
}
double eqc_protect_db(eqc_engine *e) { return e->protDb.load(std::memory_order_relaxed); }
void eqc_protect_info(eqc_engine *e, double *pk, double *tg) { if (pk) *pk = e->protPkDb.load(std::memory_order_relaxed); if (tg) *tg = e->protTgDb.load(std::memory_order_relaxed); }
int eqc_conv_latency(void) { return eqconv::B; }
int eqc_gw_make(const eqc_gw *g, double fs, float *out, int maxlen, eqc_gw_point *track, int maxtrack, int *ntrack, eqc_gw_info *info) {
    return g ? equni::make(*g, fs, out, maxlen, track, maxtrack, ntrack, info) : 0;
}
int eqc_gw_resample(const float *x, int n, double fi, double fo, float *y, int maxlen) { return equni::resample(x, n, fi, fo, y, maxlen); }
int eqc_room_latency(void) { return eqroom::B; }
int eqc_room_ir(double fs, const eqc_room *r, float *ll, float *lr, float *rl, float *rr, int maxlen, eqc_room_info *info) {
    eqroom::IR4 ir; if (!r || !eqroom::design(fs, *r, ir)) return 0;
    if (info) *info = {ir.info.rt, ir.info.first, ir.info.dr, ir.info.dist};
    int n = std::min(maxlen, ir.len);
    for (int i = 0; i < n; i++) {
        if (ll) ll[i] = (float)ir.h[0][0][i];
        if (lr) lr[i] = (float)ir.h[0][1][i];
        if (rl) rl[i] = (float)ir.h[1][0][i];
        if (rr) rr[i] = (float)ir.h[1][1][i];
    }
    return n;
}
int eqc_set_room(eqc_engine *e, const eqc_room *r, double fs, eqc_room_info *info) {
    eqc_engine::RoomSlot *s = new eqc_engine::RoomSlot();
    if (r) {
        eqroom::IR4 ir; if (!eqroom::design(fs, *r, ir)) { delete s; return -1; }
        if (info) *info = {ir.info.rt, ir.info.first, ir.info.dr, ir.info.dist};
        s->k = new eqroom::Kernel(ir);
    }
    if (auto *q = e->roomPend.exchange(s, std::memory_order_acq_rel)) { delete q->k; delete q; }   // una non ancora usata si butta
    return 0;
}
int eqc_room_preset(int i, eqc_room *r) {
    struct P { double L, W, H, sx, half, lx; double w[6], f[6], c[6]; int open; };
    static const P p[EQC_ROOMS] = {
        {5.6, 4.2, 2.7, 0.9, 1.15, 3.1, {.18, .17, .16, .18, .22, .26}, {.08, .16, .32, .45, .52, .55}, {.20, .14, .10, .08, .08, .08}, 0},   // salotto: tappeto, divano, tende
        {6.8, 5.2, 3.1, 1.3, 1.30, 3.6, {.30, .42, .50, .52, .52, .50}, {.10, .12, .14, .16, .18, .20}, {.35, .50, .62, .66, .66, .64}, 0},   // studio trattato
        {13., 9.0, 3.4, 1.6, 1.90, 5.2, {.16, .15, .14, .14, .16, .18}, {.22, .34, .48, .58, .62, .62}, {.22, .20, .18, .18, .20, .22}, 0},   // club: gente, tavoli, mattoni
        {21., 11., 8.5, 3.0, 2.60, 9.5, {.12, .10, .08, .08, .09, .10}, {.20, .30, .42, .50, .54, .54}, {.16, .12, .09, .08, .08, .08}, 0},   // sala da camera: stucchi e legno
        {30., 19., 15., 4.0, 3.40, 12., {.22, .24, .26, .28, .30, .32}, {.36, .46, .56, .62, .66, .66}, {.18, .14, .12, .12, .12, .12}, 0},   // teatro all'italiana: palchi e velluto
        {42., 17., 16., 6.0, 2.90, 13., {.07, .07, .07, .08, .09, .10}, {.12, .16, .22, .28, .32, .34}, {.08, .08, .08, .09, .10, .11}, 0},   // chiesa: pietra, intonaco, gente
        {60., 60., 30., 20., 3.20, 34., {.98, .98, .98, .98, .98, .98}, {.02, .02, .03, .03, .04, .05}, {.99, .99, .99, .99, .99, .99}, 1},   // Epidauro: pietra, gradoni, cielo
    };
    if (!r || i < 0 || i >= EQC_ROOMS) return -1;
    const P &q = p[i];
    r->len = q.L; r->wid = q.W; r->hei = q.H; r->sx[0] = r->sx[1] = q.sx; r->sy[0] = q.W / 2 - q.half; r->sy[1] = q.W / 2 + q.half;
    r->lx = q.lx; r->ly = q.W / 2; r->open_air = q.open; r->amount = 0.7;
    for (int k = 0; k < 6; k++) { r->a_wall[k] = q.w[k]; r->a_floor[k] = q.f[k]; r->a_ceil[k] = q.c[k]; }
    return 0;
}
int eqc_set_ir(eqc_engine *e, const float *l, const float *r, int len) {
    eqc_housekeeping(e);
    if (len > 4 * 192000) len = 4 * 192000;
    eqconv::IR *ir = eqconv::make_ir(e->fft, l, r, len);
    if (!ir) return -1;
    delete e->convPending.exchange(ir, std::memory_order_acq_rel);   // una non ancora usata si butta
    return 0;
}

// solo la parte lineare del DAC (stesso filtro, niente difetti ne' armoniche): riferimento delle misure e forma nel grafico
static eqc_dac dac_linear(eqc_dac d) {
    if (d.h2 > 0 || d.h3 > 0) d.stage = std::max(1, d.stage);   // il taglio della continua resta anche nel riferimento
    d.amount = 0; d.dither = 0; d.stage = d.stage > 0 ? d.stage + 10 : 0; d.h2 = d.h3 = d.noise_db = d.jit_ps = 0;
    return d;
}
static void publish_dac(eqc_engine *e) {
    const eqc_dac &d = e->dacSet;
    e->dac.publish(eqdac::make(e->fs, d.on ? 1 : 0, std::max(0, std::min(2, d.listen)), std::max(0, std::min(6, d.filter)),
                               std::max(0, std::min(3, d.converter)), d.amount, d.world, std::max(0, std::min(5, d.shape)), d.dither ? 1 : 0, d.bits, d.stage, d.afilter, d.character,
                               d.os, d.h2, d.h3, d.noise_db, d.jit_ps));
}
void eqc_set_dac(eqc_engine *e, const eqc_dac *d) { if (e && d) { e->dacSet = *d; publish_dac(e); } }
static void publish_tim(eqc_engine *e) { const eqc_timbre &t = e->timSet; e->tim.publish(eqtim::make(e->fs, t.on, t.colore, t.attacco, t.aria, t.scena)); }
void eqc_set_timbre(eqc_engine *e, const eqc_timbre *t) { if (e && t) { e->timSet = *t; publish_tim(e); } }
static void publish_ana(eqc_engine *e) {
    const eqc_analog &a = e->anaSet;
    e->ana.publish(eqana::make(e->fs, a.on, a.harm_type, a.harm_order, a.harm_amount, a.harm_decay, a.harm_band, a.bax_bass, a.bax_treble,
                               a.pul_low_f, a.pul_low_boost, a.pul_low_atten, a.pul_high_f, a.pul_high_boost, a.pul_high_bw, a.pul_atten_f,
                               a.pul_high_atten, a.tape_on, a.tape_drive, a.tape_speed, a.palette));
}
void eqc_set_analog(eqc_engine *e, const eqc_analog *a) { if (e && a) { e->anaSet = *a; publish_ana(e); } }
void eqc_set_sample_rate(eqc_engine *e, double fs) {
    if (fs <= 0) return;
    const bool moved = fs != e->fs;
    e->fs = fs; set_scale(e); compensate(e); publish(e);
    if (moved && e->dacSet.on) publish_dac(e);
    if (moved && e->timSet.on) publish_tim(e);
    if (moved && e->anaSet.on) publish_ana(e);
}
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
void eqc_set_user(eqc_engine *e, const eqc_ufilter *f, int n) {
    if (n < 0 || !f) n = 0;
    if (n > EQC_MAX_USER) n = EQC_MAX_USER;
    for (int i = 0; i < n; i++) e->user[i] = f[i];
    e->nuser = n;
    publish(e);
}
void eqc_set_level(eqc_engine *e, double db) { e->level = std::fmax(-60, std::fmin(12, db)); publish(e); }
void eqc_set_limiter(eqc_engine *e, int type, double thr) {
    e->limType = (type >= 0 && type <= 7) ? type : EQC_LIM_SOFT;
    e->limThr = std::fmax(-12, std::fmin(0, thr));
    publish(e);
}
void eqc_set_dsp(eqc_engine *e, const eqc_dsp *d) {
    if (!d) return;
    bool sc = (d->bark_on != 0) != (e->dsp.bark_on != 0);
    e->dsp = *d;
    if (sc) { set_scale(e); compensate(e); }
    publish(e);
}
double eqc_agc_db(eqc_engine *e) { return e->agcDb.load(std::memory_order_relaxed); }
void eqc_set_agc_db(eqc_engine *e, double db) { if (!e || !std::isfinite(db)) return; db = std::fmax(-6, std::fmin(6, db)); e->agcG = std::pow(10, db / 20); e->agcDb.store((float)db); }
double eqc_take_comp_db(eqc_engine *e) { float g = e->compMin.exchange(1.f, std::memory_order_relaxed); return 20 * std::log10(std::fmax(1e-6, (double)g)); }
void eqc_set_presence(eqc_engine *e, double db) { e->presence = std::fmax(-6, std::fmin(6, db)); publish(e); }
void eqc_set_bypass(eqc_engine *e, int b) { e->bypass = b ? 1 : 0; publish(e); }
void eqc_set_input_trim(eqc_engine *e, double db) { if (e) { e->inTrim = std::fmax(-24, std::fmin(0, db)); publish(e); } }
void eqc_set_advisor_preamp(eqc_engine *e, double db) { if (e) { e->advPre = std::fmax(-24, std::fmin(0, db)); publish(e); } }
void eqc_set_bypass_matched(eqc_engine *e, int on) { if (e) e->bypassMatched.store(on ? 1 : 0); }
double eqc_bypass_match_db(eqc_engine *e) { return e ? e->lmDb.load(std::memory_order_relaxed) : 0; }
double eqc_band_freq(int b) { return (b >= 0 && b < EQC_BANDS) ? kFreqs[b] : 0; }
unsigned long eqc_clip_count(eqc_engine *e) { return e->clips.load(std::memory_order_relaxed); }
unsigned long eqc_hard_clips(eqc_engine *e) { return e->hard.load(std::memory_order_relaxed); }
double eqc_take_limiter_db(eqc_engine *e) { float g = e->minLim.exchange(1.f, std::memory_order_relaxed); return 20 * std::log10(std::fmax(1e-6, (double)g)); }
void eqc_graphic_filters(eqc_engine *e, double *o) { for (int i = 0; i < EQC_BANDS; i++) o[i] = e->gfilt[i]; }
double eqc_graphic_q(void) { return kGraphicQ; }
void eqc_set_graphic_q(eqc_engine *e, const double *q) {
    for (int i = 0; i < EQC_BANDS; i++) e->gq[i] = q ? std::fmax(0.5, std::fmin(8, q[i])) : kGraphicQ;
    set_scale(e);
    compensate(e);
    publish(e);
}
void eqc_graphic_qs(eqc_engine *e, double *o) { for (int i = 0; i < EQC_BANDS; i++) o[i] = e->qe[i]; }   // Q vere (con Bark adattate)

static double group_db(eqc_engine *e, int g, double f) {
    const double fs = e->fs; const eqc_dsp &d = e->dsp;
    double s = 0;
    if (g == EQC_GROUP_EQ) {
        for (int i = 0; i < EQC_BANDS; i++) s += mag_db(design(EQC_PEAK, fs, e->bf[i], e->gfilt[i], e->qe[i]), fs, f);
        for (int i = 0; i < e->nparam; i++)
            if (e->param[i].enabled) s += mag_db(design(e->param[i].type, fs, e->param[i].freq, e->param[i].gain, e->param[i].q), fs, f);
    } else if (g == EQC_GROUP_DSP) {
        s += mag_db(design(EQC_PEAK, fs, kPresenceF, e->presence, kPresenceQ), fs, f);
        if (d.bass_on) s += mag_db(design(EQC_LOWSHELF, fs, 80, d.bass_db, 0.7), fs, f);
        double lb, lt; loudness(e, lb, lt);
        s += mag_db(design(EQC_LOWSHELF, fs, 100, lb, 0.7), fs, f) + mag_db(design(EQC_HIGHSHELF, fs, 10000, lt, 0.7), fs, f);
        s += mag_db(design(EQC_LOWSHELF, fs, 100, std::fmax(-6, std::fmin(6, d.auto_bass)), 0.7), fs, f)
           + mag_db(design(EQC_HIGHSHELF, fs, 8000, std::fmax(-6, std::fmin(6, d.auto_treble)), 0.7), fs, f);
        if (d.treble_on) s += mag_db(design(EQC_HIGHSHELF, fs, 10000, d.treble_db, 0.7), fs, f);
        { double ra = std::fmax(0, std::fmin(4, d.resp_air_db)), rb = std::fmax(0, std::fmin(4, d.resp_body_db));
          s += mag_db(design(EQC_HIGHSHELF, fs, 12000, ra, 0.7), fs, f) + mag_db(design(EQC_LOWSHELF, fs, 90, rb, 0.7), fs, f);
          if (rb > 0) s += mag_db(design_pass(EQC_HIGHPASS, fs, 22, 0.7071), fs, f);
          if (d.exc_on) s += mag_db(design(EQC_HIGHSHELF, fs, 9000, 3.0 * std::fmax(0, std::fmin(1, d.exc)), 0.7), fs, f); }
        // 0.13.9 Colore: la parte lineare di Aria (scaffale 12 kHz) e del Nastro (colpo di basso, alti morbidi)
        if (d.air_on) s += mag_db(design(EQC_HIGHSHELF, fs, 12000, 2.0 * std::fmax(0, std::fmin(1, d.air)), 0.7071), fs, f);
        if (d.sat_on && d.sat_type == 1) { double k = std::fmax(0, std::fmin(1, d.sat));
            s += mag_db(design(EQC_PEAK, fs, 70, 1.0 * k, 1.0), fs, f) + mag_db(design(EQC_HIGHSHELF, fs, 14000, -1.0 * k, 0.7071), fs, f); }
        if (d.voice_on) { double vg = std::fmax(0, std::fmin(8, d.voice_db)); s += mag_db(design(EQC_PEAK, fs, 2500, vg, 0.9), fs, f) + mag_db(design(EQC_LOWSHELF, fs, 150, -2.0 * vg / 4.5, 0.7071), fs, f); }
        if (d.hp_on) s += mag_db(design_pass(EQC_HIGHPASS, fs, std::fmax(15, std::fmin(150, d.hp_freq)), 0.7071), fs, f);
        if (d.lp_on) s += mag_db(design_pass(EQC_LOWPASS, fs, std::fmax(4000, std::fmin(22000, d.lp_freq)), 0.7071), fs, f);
    } else if (g == EQC_GROUP_FILTERS) {
        for (int i = 0; i < e->nuser; i++) { Coef uc[kUserSt]; int m = user_coefs(e->user[i], fs, uc); for (int k = 0; k < m; k++) s += mag_db(uc[k], fs, f); }
    } else if (g == EQC_GROUP_SYSTEM) {
        if (d.spk_on) for (int i = 0; i < d.spk_n && i < 6; i++) if (d.spk[i].enabled) s += mag_db(design_any(d.spk[i].type, fs, d.spk[i].freq, d.spk[i].gain, d.spk[i].q), fs, f);
        if (d.elec_on) {
            double ek = std::fmax(0, std::fmin(2, d.elec_amount));
            s += mag_db(design(EQC_PEAK, fs, 90, std::fmin(8, d.elec_zout * ek), 1.4), fs, f);
            s += mag_db(design(EQC_LOWSHELF, fs, 70, d.elec_bass * ek, 0.7), fs, f) + mag_db(design(EQC_PEAK, fs, 1200, d.elec_bloom * ek, 0.8), fs, f)
               + mag_db(design(EQC_PEAK, fs, 3000, d.elec_pres * ek, 1.0), fs, f) + mag_db(design(EQC_HIGHSHELF, fs, 12000, d.elec_air * ek, 0.7), fs, f);
        }
    }
    return s;
}
void eqc_group_response(eqc_engine *e, int g, const double *freqs, double *out, int n) {
    for (int k = 0; k < n; k++) out[k] = group_db(e, g, freqs[k]);
}
void eqc_response(eqc_engine *e, const double *freqs, double *out, int n) {
    for (int k = 0; k < n; k++) {
        double f = freqs[k];
        out[k] = group_db(e, EQC_GROUP_EQ, f) + group_db(e, EQC_GROUP_DSP, f) + group_db(e, EQC_GROUP_FILTERS, f)
               + group_db(e, EQC_GROUP_SYSTEM, f) + e->profile_pre;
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
        const Params &nw = e->slots[e->r];
        if (std::memcmp(nw.alH, e->cur.alH, sizeof(nw.alH)) != 0 || nw.alN0[0] != e->cur.alN0[0] || nw.alN0[1] != e->cur.alN0[1]) {
            std::memcpy(e->alFrom, e->cur.alH, sizeof(e->alFrom)); e->alFromN0[0] = e->cur.alN0[0]; e->alFromN0[1] = e->cur.alN0[1]; e->alXf = 512;
        }
        e->cur = nw;
        e->ramp = 512;  // ~10 ms: niente click quando si muove un cursore
    }
    const Params &p = e->cur;
    // nuova risposta per la convoluzione: si cambia quando la convoluzione e' a zero
    if (e->convFade <= 0 && e->convPending.load(std::memory_order_acquire) && !e->convRetired.load(std::memory_order_acquire)) {
        eqconv::IR *nx = e->convPending.exchange(nullptr, std::memory_order_acq_rel);
        if (nx) { e->convRetired.store(e->convCur, std::memory_order_release); e->convCur = nx; }
    }
    if (!e->roomB && e->roomPend.load(std::memory_order_acquire) && !e->roomOld.load(std::memory_order_acquire)) {
        e->roomB = e->roomPend.exchange(nullptr, std::memory_order_acq_rel); e->roomX = 0;
    }
    const double roomStep = 1.0 / (0.14 * e->fs);
    const bool convReady = e->convCur && e->convCur->P > 0 && !e->convPending.load(std::memory_order_relaxed);
    const double convTarget = (p.conv && convReady) ? 1.0 : 0.0;
    // livello intelligente: il guadagno si decide con le misure dei blocchi passati e cambia piano
    double agc0 = e->agcG, agc1 = e->agcG;
    if (e->blkN > 0) {
        double dt = e->blkN / e->fs, ms = e->blkSs / e->blkN;
        double a = std::exp(-dt / 8.0);
        e->agcMs = e->agcMs < 0 ? ms : a * e->agcMs + (1 - a) * ms;
        double rms = 10 * std::log10(e->agcMs + 1e-12), blk = 10 * std::log10(ms + 1e-12);
        double pk = 20 * std::log10(e->blkPk + 1e-9);
        e->agcEnv = std::fmax(pk, e->agcEnv - 0.3 * dt);
        double g0 = 20 * std::log10(e->agcG);
        // pausa fra due brani (silenzio da 0,3 s): il guadagno in piu' si toglie subito (in silenzio non si sente)
        e->agcQuiet = blk < -55 ? e->agcQuiet + dt : 0;
        if (e->agcQuiet > 0.3 && g0 > 0) { g0 = 0; agc0 = 1.0; }
        double g1 = g0;
        // un attacco forte che con il guadagno passerebbe la soglia: si scende in fretta (12 dB/s), non a 1 dB/s
        double over = pk + g0 - p.agcCeilDb;
        if (p.agc && over > 0 && g0 > -6) {
            g1 = std::fmax(-6.0, g0 - std::fmin(over, 12.0 * dt));
        } else if (p.agc && rms > -55 && blk > -55) {
            double want = p.agcAmt * (-16.0 - rms);
            want = std::fmin(want, p.agcCeilDb + 2.0 - e->agcEnv);
            want = std::fmax(-6.0, std::fmin(p.agcUpMax, want));   // mai sopra il tetto
            double step = (want > g0 ? 0.3 : 1.0) * dt;
            g1 = g0 + std::fmax(-step, std::fmin(step, want - g0));
        } else if (!p.agc) {
            double step = 1.0 * dt;   // spento: torna a 0 dB piano
            g1 = g0 + std::fmax(-step, std::fmin(step, -g0));
            if (std::fabs(g1) < 0.01) g1 = 0;
        }
        agc1 = std::pow(10, g1 / 20);
        e->agcG = agc1;
        e->agcDb.store((float)g1, std::memory_order_relaxed);
    }
    e->blkSs = 0; e->blkPk = 0; e->blkN = 0;
    // 0.13.6 protezione distorsione: picco (prima del limitatore, senza la protezione) con tenuta 2 s e discesa 1 dB/s;
    // l'ingresso scende al massimo 6 dB/s, risale 0,5 dB/s, mai sotto -12 dB. I cursori non si toccano.
    double pr0 = e->protG, pr1 = e->protG;
    if (e->prN > 0) {
        double dt = e->prN / e->fs, g = 20 * std::log10(e->protG);
        double pk = 20 * std::log10(e->prPk + 1e-9) - g;
        if (pk >= e->protEnv) { e->protEnv = pk; e->protHold = 2.0; }
        else if (e->protHold > 0) e->protHold -= dt;
        else e->protEnv = std::fmax(pk, e->protEnv - 1.0 * dt);
        double want = p.prot ? std::fmin(0.0, std::fmax(-12.0, p.protTarget - e->protEnv)) : 0.0;
        double ng = want < g ? g - std::fmin(g - want, 6.0 * dt) : g + std::fmin(want - g, (p.prot ? 0.5 : 1.0) * dt);
        if (ng > -0.01 && want >= 0) ng = 0;
        pr1 = std::pow(10.0, ng / 20); e->protG = pr1;
        e->protDb.store((float)ng, std::memory_order_relaxed);
        e->protPkDb.store((float)e->protEnv, std::memory_order_relaxed); e->protTgDb.store((float)p.protTarget, std::memory_order_relaxed);
    }
    e->prPk = 0; e->prN = 0;
    const bool protActive = p.prot || pr0 != 1.0 || pr1 != 1.0;
    // 0.13.8 Solo bande: obiettivi del blocco, frequenze che scivolano (50 ms), filtri ricalcolati solo se si muovono
    const int soloOnNow = e->soloOn.load(std::memory_order_relaxed);
    double soloGT[EQC_SOLO_N]; bool soloActive = soloOnNow || e->soloMix > 0;
    {
        const int lis = e->soloListen.load(std::memory_order_relaxed);
        const double k = 1.0 - std::exp(-(double)frames / (0.050 * e->fs));
        for (int w = 0; w < EQC_SOLO_N; w++) {
            soloGT[w] = (soloOnNow && e->soloUse[w].load(std::memory_order_relaxed) && (lis < 0 || lis == w)) ? 1.0 : 0.0;
            if (soloGT[w] > 0 || e->soloG[w] > 1e-5) soloActive = true;
            if (!soloActive && soloGT[w] == 0) continue;
            double lt = e->soloLoT[w].load(std::memory_order_relaxed), ht = e->soloHiT[w].load(std::memory_order_relaxed);
            bool fresh = e->soloLo[w] <= 0;
            double nl = fresh ? lt : std::exp(std::log(e->soloLo[w]) + (std::log(lt) - std::log(e->soloLo[w])) * k);
            double nh = fresh ? ht : std::exp(std::log(e->soloHi[w]) + (std::log(ht) - std::log(e->soloHi[w])) * k);
            if (fresh || std::fabs(nl / e->soloLo[w] - 1) > 1e-5 || std::fabs(nh / e->soloHi[w] - 1) > 1e-5) {
                e->soloLo[w] = nl; e->soloHi[w] = nh;
                Coef h = nl > 12 ? design_pass(EQC_HIGHPASS, e->fs, nl, M_SQRT1_2) : identity();
                Coef l = design_pass(EQC_LOWPASS, e->fs, nh, M_SQRT1_2);
                e->soloC[w][0] = h; e->soloC[w][1] = h; e->soloC[w][2] = l; e->soloC[w][3] = l;
            }
        }
    }
    const double soloMixT = soloOnNow ? 1.0 : 0.0, soloK = 1.0 - std::exp(-1.0 / (0.020 * e->fs));
    // compensazione del limitatore: il livello (pesato come l'orecchio) dopo il limitatore torna uguale a quello prima
    double lc0 = e->lcG, lc1 = e->lcG;
    {
        const bool want = p.limComp && p.limType != EQC_LIM_OFF;
        double dt = e->lcN / e->fs, mk = 20 * std::log10(e->lcG);
        if (e->lcN > 0) {
            double a = std::exp(-dt / 3.0);
            e->lcPre = a * e->lcPre + (1 - a) * e->lcSsPre / e->lcN;
            e->lcPost = a * e->lcPost + (1 - a) * e->lcSsPost / e->lcN;
            double pre = 10 * std::log10(e->lcPre + 1e-20), post = 10 * std::log10(e->lcPost + 1e-20);
            double nm = mk;
            if (want && pre > -50 && e->lcSsPre / e->lcN > 1e-6) nm = mk + std::fmax(-1.0 * dt, std::fmin(1.0 * dt, pre - post));
            else if (!want) nm = mk + std::fmax(-2.0 * dt, std::fmin(2.0 * dt, -mk));
            nm = std::fmax(0, std::fmin(4, nm));   // max +4 dB: non spinge il limitatore a lavorare troppo
            if (!want && nm < 0.005) nm = 0;
            lc1 = std::pow(10, nm / 20); e->lcG = lc1; e->lcDb.store((float)nm, std::memory_order_relaxed);
        }
        e->lcSsPre = e->lcSsPost = 0; e->lcN = 0;
    }
    const bool lcActive = (p.limComp && p.limType != EQC_LIM_OFF) || lc0 != 1.0 || lc1 != 1.0;
    float dynMinB = 0;
    const bool agcActive = p.agc || agc0 != 1.0 || agc1 != 1.0;
    const double mixTarget = p.bypass ? 0.0 : 1.0;
    const double mixStep = 1.0 / (0.015 * e->fs);      // dissolvenza bypass 15 ms
    const double gainCoef = 1.0 - std::exp(-1.0 / (0.010 * e->fs));
    const int lt0 = e->lastType;
    const double relS = lt0 == EQC_LIM_SLOW ? 1.5 : lt0 == EQC_LIM_DENSE ? 0.060 : 0.300;
    const double relCoef = 1.0 - std::exp(-1.0 / (relS * e->fs));   // rilascio lento: niente salti di timbro
    const int holdN = (int)((lt0 == EQC_LIM_SLOW ? 0.100 : lt0 == EQC_LIM_DENSE ? 0.005 : 0.030) * e->fs);
    const double nAtk = 1.0 - std::exp(-1.0 / (0.050 * e->fs)), nRel = 1.0 - std::exp(-1.0 / (0.600 * e->fs));
    const double nGc = 1.0 - std::exp(-1.0 / (0.150 * e->fs));
    const double smCoef = 1.0 - std::exp(-1.0 / (0.008 * e->fs));   // ~8 ms
    const double limFStep = 1.0 / (0.006 * e->fs);                   // ~6 ms
    const float *in[2] = {inL, inR};
    float *out[2] = {outL, outR};
    const double lmCoef = 1.0 - std::exp(-1.0 / (15.0 * e->fs));   // 0.35.1 media lunga: non insegue i passaggi piano e forte
    unsigned long clipped = 0, hard = 0;
    int bad = 0;
    double minLim = 1.0, compMin = 1.0;

    // solo gli stadi che fanno qualcosa (i filtri piatti e fermi si saltano: con 64 parametrici costa poco)
    int act[kMaxStages], nAct = 0;
    {
        auto isId = [](const Coef &c) { return c.b0 == 1 && c.b1 == 0 && c.b2 == 0 && c.a1 == 0 && c.a2 == 0; };
        for (int i = 0; i < p.n; i++) {
            bool still = isId(p.c[i]) && (e->ramp == 0 || isId(e->from[i])) &&
                         e->z[0][i][0] == 0 && e->z[0][i][1] == 0 && e->z[1][i][0] == 0 && e->z[1][i][1] == 0;
            if (!still) act[nAct++] = i;
        }
    }
    const int tersWant = e->tersMode.load(std::memory_order_acquire), tersPos = (tersWant & 2) | ((tersWant & 36) ? 4 : 0);   // solo questi due danno ritardo
    tersite::Live *tl = (tersWant || e->tersNow || e->tersTail) ? e->ters : nullptr;
    double tersStep = 0;
    if (tl) {
        if (tl->fs != e->fs) tl->init(e->fs);
        tl->d[0].budget = tl->d[1].budget = 1 + frames / 128;   // tetto al lavoro: una soluzione completa ogni 128 campioni
        tl->h.floorG = (tersWant & 4) ? std::pow(10, -e->tersCut.load(std::memory_order_relaxed) / 200.0) : 1.0;
        tl->h.frontG = (tersWant & 32) ? 0.35 : 1.0;   // musica ed effetti ai lati: circa -9 dB
        if (!(tersWant & 16) && tl->ev.wet <= 0 && tl->ev.used) { tl->ev.init(e->fs); tl->ev.used = false; } else if (tersWant & 16) tl->ev.used = true;
        if (!(tersWant & 64) && tl->si.wet <= 0 && tl->si.used) { tl->si.init(e->fs); tl->si.used = false; } else if (tersWant & 64) tl->si.used = true;
        if (!(tersWant & 128) && tl->de.wet <= 0 && tl->de.used) { tl->de.init(e->fs); tl->de.used = false; } else if (tersWant & 128) tl->de.used = true;
        tersStep = 1 / (0.02 * e->fs);
    }
    const int tersSeq = e->tersSeq.load(std::memory_order_acquire);
    int tersDelay = 0; if (tl) tersDelay = ((e->tersNow & 2) ? tersite::kD : 0) + ((e->tersNow & 4) ? tl->h.N : 0);
    for (int t = 0; t < frames; t++) {
        // rampa dei coefficienti (interpolazione lineare)
        double a = 1.0;
        if (e->ramp > 0) { a = 1.0 - (double)e->ramp / 512.0; e->ramp--; }
        if (e->mix < mixTarget) e->mix = std::fmin(mixTarget, e->mix + mixStep);
        else if (e->mix > mixTarget) e->mix = std::fmax(mixTarget, e->mix - mixStep);
        e->gainNow += (p.gain - e->gainNow) * gainCoef;
        const double wet = e->mix >= 1 ? 1 : e->mix <= 0 ? 0 : 0.5 - 0.5 * std::cos(M_PI * e->mix);  // dissolvenza morbida

        double xs[2], dry[2];
        for (int ch = 0; ch < 2; ch++) {   // ingresso non valido o assurdo (oltre +12 dB sopra il fondo scala): non deve rompere i filtri
            double v = in[ch][t];
            dry[ch] = std::isfinite(v) ? std::fmax(-4.0, std::fmin(4.0, v)) : 0.0;
        }
        // cambio di struttura (Preciso o Mid/Side): l'uscita scende in ~6 ms, si cambia, poi risale (niente click)
        double rep[2] = {dry[0], dry[1]};   // 0.50.0 Tersite: rep = riparato, dry = com'era, con lo stesso ritardo
        if (tl) {
            tl->dl[tl->dp][0] = dry[0]; tl->dl[tl->dp][1] = dry[1];
            const int back = (tl->dp - tersDelay) & 8191; dry[0] = tl->dl[back][0]; dry[1] = tl->dl[back][1]; tl->dp = (tl->dp + 1) & 8191;
            if ((tersWant | e->tersNow) & 3) for (int ch = 0; ch < 2; ch++) { double y, o; tl->d[ch].tick(rep[ch], y, o); if (e->tersNow & 2) rep[ch] = y; }
            auto fade = [&](double &w, bool on) { w = on ? std::fmin(1.0, w + tersStep) : std::fmax(0.0, w - tersStep); return w > 0; };
            if (fade(tl->si.wet, tersWant & 64)) tl->si.run(rep);
            if (fade(tl->ru.wet, tersWant & 8)) tl->ru.run(rep);
            if (tl->seq != tersSeq) {   // lista nuova: prima si spegne la vecchia
                tl->c.wet = std::fmax(0.0, tl->c.wet - tersStep);
                if (tl->c.wet <= 0) { double hz[8]; for (int i = 0; i < 8; i++) hz[i] = e->tersHz[i].load(std::memory_order_relaxed); tl->c.set(hz, 8, e->fs); tl->seq = tersSeq; }
            } else if (tl->c.n && !tersWant) tl->c.wet = std::fmax(0.0, tl->c.wet - tersStep);
            else if (tl->c.n && tl->c.wet < 1) tl->c.wet = std::fmin(1.0, tl->c.wet + tersStep);
            if (tl->c.n) for (int ch = 0; ch < 2; ch++) { const double y = tl->c.run(ch, rep[ch]); rep[ch] += (y - rep[ch]) * tl->c.wet; }
            if (tersPos & 4 || e->tersNow & 4) { double a, b; tl->h.tick(rep[0], rep[1], a, b); if (e->tersNow & 4) { rep[0] = a; rep[1] = b; } }
            if (fade(tl->ev.wet, tersWant & 16)) tl->ev.run(rep);
            if (fade(tl->de.wet, (tersWant & 128) && e->sHold == 0 && tersPos == e->tersNow)) tl->de.run(rep);
        }
        if (p.lin != e->linNow || p.ms != e->msNow || tersPos != e->tersNow) {
            e->sFade = std::fmax(0.0, e->sFade - limFStep);
            if (e->sFade <= 0) {
                e->linNow = p.lin; e->msNow = p.ms; e->tersNow = tersPos;
                std::memset(e->z, 0, sizeof(e->z));
                e->lin.clear();
                if (e->linNow && !e->linRetired.load(std::memory_order_acquire)) {
                    eqlin::Kernel *nx = e->linPending.exchange(nullptr, std::memory_order_acq_rel);
                    if (nx) { if (e->linCur) e->linRetired.store(e->linCur, std::memory_order_release); e->linCur = nx; }
                }
                e->lin.k = e->linCur;
                std::memset(e->linDry, 0, sizeof(e->linDry));
                e->sHold = (e->linNow && e->linCur) ? e->linCur->taps / 2 + eqconv::B : 0;   // aspetta che il FIR si riempia
                if (tl) { tersDelay = ((tersPos & 2) ? tersite::kD : 0) + ((tersPos & 4) ? tl->h.N : 0); e->sHold += tersDelay; if (tersPos & 4) e->sHold += tl->h.N; }
                e->sHold += kLA + (e->dac.sticky.load(std::memory_order_relaxed) ? eqdac::kFix : 0);   // 0.50.0 il cambio esce dopo l'anticipo del limitatore e il DAC virtuale: prima si sentiva un click
            }
        } else if (e->sHold > 0) e->sHold--;
        else if (e->sFade < 1) e->sFade = std::fmin(1.0, e->sFade + limFStep);
        double u[2] = {rep[0], rep[1]};
        if (e->msNow) { u[0] = 0.5 * (rep[0] + rep[1]); u[1] = 0.5 * (rep[0] - rep[1]); }
        if (protActive) { double g = pr0 + (pr1 - pr0) * (double)t / frames; u[0] *= g; u[1] *= g; }   // solo il ramo con EQPec (il Bypass resta com'e')
        if (e->linNow) {   // Preciso: FIR a fase lineare; il diretto (bypass) si ritarda uguale
            eqlin::Kernel *retire = nullptr;
            if (e->lin.pos == eqconv::B - 1 && e->linPending.load(std::memory_order_acquire) && !e->linRetired.load(std::memory_order_acquire)) {
                eqlin::Kernel *nx = e->linPending.exchange(nullptr, std::memory_order_acq_rel);
                if (nx) {
                    e->lin.old = (e->linCur && e->linCur->taps == nx->taps) ? e->linCur : nullptr;
                    retire = e->linCur; e->linCur = nx; e->lin.k = nx;
                }
            }
            double o0, o1;
            e->lin.tick(u[0], u[1], o0, o1);
            if (retire) e->linRetired.store(retire, std::memory_order_release);
            u[0] = o0; u[1] = o1;
            const int lat = e->linCur ? e->linCur->taps / 2 + eqconv::B : 0;
            int w = e->linDpos;
            e->linDry[w][0] = dry[0]; e->linDry[w][1] = dry[1];
            int r = (w - lat) & (kLinDly - 1);
            dry[0] = e->linDry[r][0]; dry[1] = e->linDry[r][1];
            e->linDpos = (w + 1) & (kLinDly - 1);
        }
        for (int ch = 0; ch < 2; ch++) {
            if (e->linNow || (e->msNow && ch != e->msNow - 1)) { xs[ch] = u[ch]; continue; }
            double x = u[ch];
            for (int k = 0; k < nAct; k++) {
                const int i = act[k];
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
            xs[ch] = x;
        }
        if (e->msNow) { double l = xs[0] + xs[1], r = xs[0] - xs[1]; xs[0] = l; xs[1] = r; }
        xs[0] *= e->gainNow; xs[1] *= e->gainNow;
        // EQ dinamico: ogni banda scende solo quando la sua zona supera la soglia (stereo collegato)
        for (int b = 0; b < 4; b++) {
            const auto &o = p.dyn[b];
            if (!(b < p.dynN && o.on) && e->dynGdb[b] == 0) continue;
            double s0 = bq(o.bp, e->dynSc[b][0], xs[0]), s1 = bq(o.bp, e->dynSc[b][1], xs[1]);
            double pw = std::fmax(s0 * s0, s1 * s1);
            e->dynEnv[b] += (pw - e->dynEnv[b]) * (pw > e->dynEnv[b] ? p.dynAtk : p.dynRel);
            if ((t & 15) == 0) {
                bool on = b < p.dynN && o.on;
                double lv = 10 * std::log10(e->dynEnv[b] * 2 + 1e-20);   // livello della banda come sinusoide (dBFS)
                double tg = on ? -std::fmin(o.range, std::fmax(0.0, lv - o.thr) * 0.75) : 0.0;
                double g = e->dynGdb[b] + (tg - e->dynGdb[b]) * 0.25;
                if (!on && g > -0.005) g = 0;
                e->dynGdb[b] = g;
                if (g < dynMinB) dynMinB = (float)g;
                if (g == 0) e->dynC[b] = identity();
                else {
                    double A = std::pow(10.0, g / 40.0), a0 = 1 + o.al / A;
                    e->dynC[b] = {(1 + o.al * A) / a0, -2 * o.cw / a0, (1 - o.al * A) / a0, -2 * o.cw / a0, (1 - o.al / A) / a0};
                }
            }
            xs[0] = bq(e->dynC[b], e->dynZ[b][0], xs[0]); xs[1] = bq(e->dynC[b], e->dynZ[b][1], xs[1]);
        }
        if (!bad && !(std::isfinite(xs[0]) && std::isfinite(xs[1]))) bad = 1;
        // moduli: ognuno entra e esce con una dissolvenza di 20 ms (niente click)
        for (int m = 0; m < M_N; m++) {
            if (p.on[m] && (m != M_REV || p.rev.room == e->revRoomCur) && (m != M_SAT || p.sat.type == e->satTypeCur)) { if (e->fx[m] < 1) e->fx[m] = std::fmin(1, e->fx[m] + p.fadeStep); }
            else if (e->fx[m] > 0) e->fx[m] = std::fmax(0, e->fx[m] - p.fadeStep);
        }
        const double *fx = e->fx;
        if (p.sat.type == e->satTypeCur) e->satK = p.sat;          // stesso tipo: la quantita' segue subito
        else if (fx[M_SAT] == 0) { e->satK = p.sat; e->satTypeCur = p.sat.type; std::memset(e->satZ, 0, sizeof(e->satZ)); }
        if (p.rev.room == e->revRoomCur) e->revK = p.rev;
        if (fx[M_REV] == 0 && (!e->revClean || e->revRoomCur != p.rev.room)) {   // riverbero fermo: coda pulita; cambio ambiente da fermo
            std::memset(e->rv, 0, sizeof(e->rv)); std::memset(e->rvPre, 0, sizeof(e->rvPre)); std::memset(e->rvD, 0, sizeof(e->rvD));
            std::memset(e->rvHz, 0, sizeof(e->rvHz)); e->revRoomCur = p.rev.room; e->revK = p.rev; e->revClean = true;
        }
        if (fx[M_ELEC] > 0) {   // armoniche di pre e finale, solo dalla parte sotto 5 kHz
            for (int ch = 0; ch < 2; ch++) {
                double lo = bq(p.eLP2, e->zE[ch][1], bq(p.eLP1, e->zE[ch][0], xs[ch]));
                double h = bq(p.eDC, e->zE[ch][2], p.a2 * lo * lo - p.a3 * lo * lo * lo);
                xs[ch] += h * fx[M_ELEC];
            }
        }
        if (fx[M_VOICE] > 0) {  // voce: solo il centro
            double m = 0.5 * (xs[0] + xs[1]), sd = 0.5 * (xs[0] - xs[1]);
            double m2 = bq(p.vLs, e->zV[1], bq(p.vPk, e->zV[0], m));
            m = m + (m2 - m) * fx[M_VOICE];
            xs[0] = m + sd; xs[1] = m - sd;
        }
        if (fx[M_BMONO] > 0) {  // bassi mono: i lati perdono i bassi
            double m = 0.5 * (xs[0] + xs[1]), sd = 0.5 * (xs[0] - xs[1]);
            double hs = bq(p.bmHP, e->zBM, sd);
            sd = sd + (hs - sd) * fx[M_BMONO];
            xs[0] = m + sd; xs[1] = m - sd;
        }
        if (fx[M_BPLUS] > 0) {  // bassi+: ottava sopra i bassi, proporzionata alla musica
            double m = 0.5 * (xs[0] + xs[1]);
            double lo = bq(p.bpHP, e->zBP[1], bq(p.bpLP, e->zBP[0], m));
            e->bpE += (std::fabs(lo) - e->bpE) * p.bpEnv;
            double h = bq(p.bpD2, e->zBP[3], bq(p.bpD1, e->zBP[2], lo * lo / (e->bpE + 1e-4)));
            double add = h * p.bpAmt * fx[M_BPLUS];
            xs[0] += add; xs[1] += add;
        }
        e->widthNow += (p.width - e->widthNow) * smCoef;
        if (std::fabs(e->widthNow - 1.0) < 1e-5 && p.width == 1.0) e->widthNow = 1.0;
        if (e->widthNow != 1.0) {   // ampiezza stereo (centro/lati)
            double m = 0.5 * (xs[0] + xs[1]), sd = 0.5 * (xs[0] - xs[1]) * e->widthNow;
            xs[0] = m + sd; xs[1] = m - sd;
        }
        // crossfeed: un po' di ogni canale, filtrato e in ritardo, passa nell'altro (come con le casse)
        e->xfMix = p.xf ? std::fmin(1.0, e->xfMix + p.fadeStep) : std::fmax(0.0, e->xfMix - p.fadeStep);
        if (e->xfMix > 0) {
            double o[2];
            for (int ch = 0; ch < 2; ch++) {
                e->xlo[ch] = p.xa0lo * xs[ch] + p.xb1lo * e->xlo[ch];
                e->xhi[ch] = p.xa0hi * xs[ch] + p.xa1hi * e->xasis[ch] + p.xb1hi * e->xhi[ch];
                e->xasis[ch] = xs[ch];
            }
            o[0] = (e->xhi[0] + e->xlo[1]) * p.xgain; o[1] = (e->xhi[1] + e->xlo[0]) * p.xgain;
            xs[0] += (o[0] - xs[0]) * e->xfMix; xs[1] += (o[1] - xs[1]) * e->xfMix;
        }
        {   // la memoria dell'Ambiente gira sempre (riaccenderlo non fa click)
            int w = e->ambPos;
            e->amb[w][0] = xs[0]; e->amb[w][1] = xs[1];
            if (fx[M_AMB] > 0) {
                static const double G[6] = {0.40, 0.33, 0.27, 0.22, 0.17, 0.12};
                double r[2] = {0, 0};
                for (int k = 0; k < 6; k++) {
                    int c = k & 1, idx = w - p.tapD[k]; if (idx < 0) idx += kAmbN;
                    r[c] += e->amb[idx][1 - c] * G[k];          // riflessione dal lato opposto
                    r[1 - c] += e->amb[idx][c] * G[k] * 0.5;
                }
                double a = p.ambA * fx[M_AMB];
                for (int ch = 0; ch < 2; ch++) xs[ch] = (xs[ch] + bq(p.ambLP, e->zA[ch], r[ch]) * a) / (1.0 + 0.6 * a);
            }
            e->ambPos = (w + 1) % kAmbN;
        }
        if (fx[M_DESS] > 0) {   // de-esser: abbassa solo le "s" quando superano la soglia
            double hi[2];
            for (int ch = 0; ch < 2; ch++) hi[ch] = bq(p.dHP, e->zD[ch], xs[ch]);
            e->dE += (0.5 * (hi[0] * hi[0] + hi[1] * hi[1]) - e->dE) * p.dEnv;
            double lvl = 10 * std::log10(e->dE + 1e-12);
            double red = std::fmin(8.0, std::fmax(0.0, (lvl - p.dThr) * 0.7));
            double g = std::pow(10, -red / 20);
            e->dG = g < e->dG ? g : e->dG + (g - e->dG) * p.dRel;
            for (int ch = 0; ch < 2; ch++) xs[ch] -= hi[ch] * (1 - e->dG) * fx[M_DESS];
        }
        if (fx[M_WARM] > 0) {   // calore: saturazione morbida tipo valvola
            for (int ch = 0; ch < 2; ch++) { double w = std::tanh(xs[ch] * p.warmD) / p.warmD; xs[ch] += (w - xs[ch]) * fx[M_WARM]; }
        }
        if (fx[M_SAT] > 0) {    // 0.13.9 saturazione (valvola / nastro / trasformatore)
            for (int ch = 0; ch < 2; ch++) {
                const SatP &k = e->satK;
                double lo = bq(k.lp2, e->satZ[ch][1], bq(k.lp1, e->satZ[ch][0], xs[ch]));
                lo = std::fmax(-1.5, std::fmin(1.5, lo));
                double n = bq(k.dc, e->satZ[ch][2], k.a * lo * lo - k.b * lo * lo * lo);
                double y = xs[ch] + n;
                if (k.type == 1) y = bq(k.hs, e->satZ[ch][4], bq(k.bump, e->satZ[ch][3], y));
                xs[ch] += (y - xs[ch]) * fx[M_SAT];
            }
        }
        if (fx[M_AIR] > 0) {    // 0.13.9 aria: armoniche pari a livello costante (non crescono col volume) + scaffale
            for (int ch = 0; ch < 2; ch++) {
                double b = bq(p.airLP, e->airZ[ch][1], bq(p.airHP, e->airZ[ch][0], xs[ch]));
                double en = b * b; e->airE[ch] += (en - e->airE[ch]) * (en > e->airE[ch] ? p.airAtk : p.airRel);
                double g = b * b / (std::sqrt(e->airE[ch]) + 1e-4);
                g = bq(p.airHP3, e->airZ[ch][3], bq(p.airHP2, e->airZ[ch][2], g));
                double y = bq(p.airShelf, e->airZ[ch][4], xs[ch]) + g * p.airA;
                xs[ch] += (y - xs[ch]) * fx[M_AIR];
            }
        }
        if (fx[M_REV] > 0) {    // 0.13.9 riverbero (FDN 8 linee)
            e->revClean = false;
            const RevP &rk = e->revK;
            double in = bq(rk.hp, e->rvHz, 0.5 * (xs[0] + xs[1]));
            e->rvPre[e->rvPrePos] = in;
            double pin = e->rvPre[(e->rvPrePos - rk.pre + kRevPre) % kRevPre];
            e->rvPrePos = (e->rvPrePos + 1) % kRevPre;
            double o[8];
            for (int i = 0; i < 8; i++) {
                double v = e->rv[i][(e->rvPos - rk.len[i] + kRevN) % kRevN];
                e->rvD[i] += (v - e->rvD[i]) * rk.damp;   // alti che si spengono prima
                o[i] = e->rvD[i];
            }
            // Hadamard 8 (veloce), normalizzata
            double h[8]; for (int i = 0; i < 8; i++) h[i] = o[i];
            for (int len = 1; len < 8; len <<= 1)
                for (int i = 0; i < 8; i += len << 1)
                    for (int j = i; j < i + len; j++) { double a = h[j], b2 = h[j + len]; h[j] = a + b2; h[j + len] = a - b2; }
            const double nrm = 0.35355339059327373;
            for (int i = 0; i < 8; i++) e->rv[i][e->rvPos] = pin * ((i & 1) ? -0.5 : 0.5) + h[i] * nrm * rk.g[i];
            e->rvPos = (e->rvPos + 1) % kRevN;
            double wl = (o[0] - o[2] + o[4] - o[6] + o[1] * 0.5 - o[7] * 0.5) * 0.45;
            double wr = (o[1] - o[3] + o[5] - o[7] + o[0] * 0.5 - o[6] * 0.5) * 0.45;
            double a = rk.mix * fx[M_REV];
            xs[0] += wl * a; xs[1] += wr * a;
        }
        if (fx[M_EXC] > 0) {    // brillantezza: armoniche delicate sopra 3,5 kHz
            for (int ch = 0; ch < 2; ch++) {
                double hi = bq(p.exHP, e->zX[ch], xs[ch]);
                xs[ch] += (std::tanh(hi * 6.0) / 6.0 - hi * 0.98) * p.excA * fx[M_EXC];
            }
        }
        if (fx[M_PUNCH] > 0) {  // punch: gli attacchi escono di piu', il resto no
            double hi = bq(p.puHP, e->zP, 0.5 * (xs[0] + xs[1])), en = hi * hi;
            e->pF += (en - e->pF) * p.puF; e->pS += (en - e->pS) * p.puS;
            double ratio = std::sqrt((e->pF + 1e-9) / (e->pS + 1e-9)) / 1.25;
            ratio = std::fmax(1.0, std::fmin(3.0, ratio));
            double g = std::fmin(std::pow(ratio, p.puAmt), 1.8) - 1.0;
            e->pG += (g - e->pG) * p.puG;
            double k = 1.0 + e->pG * fx[M_PUNCH];
            xs[0] *= k; xs[1] *= k;
        }
        e->tim.tick(xs);   // 0.14.0 Timbro
        e->ana.tick(xs);   // 0.15.0 armoniche, Pultec, Baxandall, nastro
        if (!bad && !(std::isfinite(xs[0]) && std::isfinite(xs[1]))) bad = 2;
        // convoluzione (ritardo di 256 campioni; il diretto viene ritardato uguale)
        if (convTarget > e->convFade) e->convFade = std::fmin(1, e->convFade + p.fadeStep * 2);
        else if (convTarget < e->convFade) e->convFade = std::fmax(0, e->convFade - p.fadeStep * 2);
        if (e->convFade > 0 && e->convCur) {
            double wl, wr, dl = e->cdly[e->cpos][0], dr2 = e->cdly[e->cpos][1];
            e->cdly[e->cpos][0] = xs[0]; e->cdly[e->cpos][1] = xs[1];
            e->cpos = (e->cpos + 1) % eqconv::B;
            e->convCur->tick(xs[0], xs[1], wl, wr);
            double f = e->convFade, mx = p.convMix;
            xs[0] = xs[0] * (1 - f) + f * (dl * (1 - mx) + wl * mx);
            xs[1] = xs[1] * (1 - f) + f * (dr2 * (1 - mx) + wr * mx);
        } else {
            e->cdly[e->cpos][0] = xs[0]; e->cdly[e->cpos][1] = xs[1];
            e->cpos = (e->cpos + 1) % eqconv::B;
        }
        if (e->roomA || e->roomB) {   // 0.38.0 Epidauro
            double a0 = xs[0], a1 = xs[1], b0 = a0, b1 = a1;
            if (e->roomA && e->roomA->k) e->roomA->k->tick(xs[0], xs[1], a0, a1);
            if (e->roomB) {
                double gi = e->roomX < 0.35 ? 0.5 - 0.5 * std::cos(M_PI * e->roomX / 0.35) : 1;   // la musica entra piano nel luogo nuovo, poi si passa di la'
                if (e->roomB->k) e->roomB->k->tick(xs[0] * gi, xs[1] * gi, b0, b1);
                e->roomX = std::fmin(1.0, e->roomX + roomStep);
                double w = e->roomX < 0.35 ? 0 : 0.5 - 0.5 * std::cos(M_PI * (e->roomX - 0.35) / 0.65);
                a0 += (b0 - a0) * w; a1 += (b1 - a1) * w;
                if (e->roomX >= 1) { if (e->roomA) e->roomOld.store(e->roomA, std::memory_order_release); e->roomA = e->roomB; e->roomB = nullptr; }
            }
            xs[0] = a0; xs[1] = a1;
        }
        if (!bad && !(std::isfinite(xs[0]) && std::isfinite(xs[1]))) bad = 3;
        // compressore (stereo collegato)
        e->compMix = p.comp ? std::fmin(1.0, e->compMix + p.fadeStep) : std::fmax(0.0, e->compMix - p.fadeStep);
        if (e->compMix > 0) {
            double pk = std::fmax(std::fabs(xs[0]), std::fabs(xs[1]));
            double lv = pk > 1e-6 ? 20 * std::log10(pk) : -120;
            e->compEnv += (lv - e->compEnv) * (lv > e->compEnv ? p.cAtk : p.cRel);
            double over = e->compEnv - p.cThr, gr = 0;
            if (2 * over > p.cKnee) gr = over * (1 / p.cRatio - 1);
            else if (2 * over > -p.cKnee) { double t = over + p.cKnee / 2; gr = (1 / p.cRatio - 1) * t * t / (2 * p.cKnee); }
            double g = std::pow(10, (gr + p.cMakeup) * e->compMix / 20);
            xs[0] *= g; xs[1] *= g;
            double grl = std::pow(10, gr * e->compMix / 20);
            if (grl < compMin) compMin = grl;
        }
        e->balNow[0] += (p.balL - e->balNow[0]) * smCoef; e->balNow[1] += (p.balR - e->balNow[1]) * smCoef;
        xs[0] *= e->balNow[0]; xs[1] *= e->balNow[1];   // bilanciamento
        {   // casse vere: ritardo per canale (dissolvenza di ~10 ms quando cambia) e scambio sinistro/destro
            int w = e->chPos;
            e->chd[w][0] = xs[0]; e->chd[w][1] = xs[1];
            const int xfN = 512;
            for (int c = 0; c < 2; c++) {
                if (p.dlyN[c] != e->chCur[c] && e->chXf[c] == 0) { e->chOld[c] = e->chCur[c]; e->chCur[c] = p.dlyN[c]; e->chXf[c] = xfN; }
                if (e->chCur[c] == 0 && e->chXf[c] == 0) continue;
                int i1 = w - e->chCur[c]; if (i1 < 0) i1 += kChN;
                double v = e->chd[i1][c];
                if (e->chXf[c] > 0) {
                    int i0 = w - e->chOld[c]; if (i0 < 0) i0 += kChN;
                    double a = (double)e->chXf[c] / xfN;
                    v = e->chd[i0][c] * a + v * (1 - a);
                    e->chXf[c]--;
                }
                xs[c] = v;
            }
            e->chPos = (w + 1) % kChN;
            double st = p.swap ? 1.0 : 0.0;
            if (e->swapMix != st) e->swapMix = st > e->swapMix ? std::fmin(st, e->swapMix + p.fadeStep) : std::fmax(st, e->swapMix - p.fadeStep);
            if (e->swapMix > 0) {
                double m = e->swapMix, l = xs[0], r = xs[1];
                xs[0] = l * (1 - m) + r * m; xs[1] = r * (1 - m) + l * m;
            }
        }
        {   // allineamento dei canali: ritardo frazionario (sinc con finestra), al microsecondo
            int w = e->alPos;
            e->alBuf[w][0] = xs[0]; e->alBuf[w][1] = xs[1];
            if (p.alOn || e->alXf > 0) {
                for (int c = 0; c < 2; c++) {
                    double y = 0;
                    for (int k = 0; k < kAlT; k++) y += p.alH[c][k] * e->alBuf[(w - p.alN0[c] - k) & (kAlN - 1)][c];
                    if (e->alXf > 0) {
                        double y0 = 0;
                        for (int k = 0; k < kAlT; k++) y0 += e->alFrom[c][k] * e->alBuf[(w - e->alFromN0[c] - k) & (kAlN - 1)][c];
                        double a = (double)e->alXf / 512;
                        y = y0 * a + y * (1 - a);
                    }
                    xs[c] = y;
                }
                if (e->alXf > 0) e->alXf--;
            }
            e->alPos = (w + 1) & (kAlN - 1);
        }
        if (agcActive) {
            double pk = std::fmax(std::fabs(xs[0]), std::fabs(xs[1]));
            e->blkSs += 0.5 * (xs[0] * xs[0] + xs[1] * xs[1]); if (pk > e->blkPk) e->blkPk = pk; e->blkN++;
            double g = agc0 + (agc1 - agc0) * (double)t / frames;
            xs[0] *= g; xs[1] *= g;
        }
        if (!bad && !(std::isfinite(xs[0]) && std::isfinite(xs[1]))) bad = 4;
        // limitatore (stesso guadagno sui due canali: l'immagine stereo non si sposta)
        if (p.limType != e->lastType) {   // cambio di tipo: l'uscita scende in ~6 ms, si cambia, poi risale (niente click)
            e->limFade -= limFStep;
            if (e->limFade <= 0) {
                e->lastType = p.limType; e->limGain = 1;
                e->limFade = (p.limType == EQC_LIM_TRUEPEAK || p.limType >= EQC_LIM_SLOW) ? -(double)kLA * limFStep : 0.0;   // true-peak: aspetta che l'anticipo si riempia
                std::memset(e->dly, 0, sizeof(e->dly)); std::memset(e->ddry, 0, sizeof(e->ddry));
                for (double &v : e->need) v = 1;
                for (double &v : e->boxR) v = 1; e->boxSum = kLA - kOsT / 2 + 1;
                e->dcx[0] = e->dcx[1] = e->dcy[0] = e->dcy[1] = 0;
                e->nightEnv = 0; e->nightGain = 1; e->nightLv = -200;
            }
        } else if (e->limFade < 1) e->limFade = std::fmin(1.0, e->limFade + limFStep);
        const int lt = e->lastType;
        const double ceil = p.ceil;
        if (lcActive) {   // compensazione: misura prima (senza compensazione), poi alza
            for (int ch = 0; ch < 2; ch++) { double k = bq(p.kwHS, e->lcZ[0][1][ch], bq(p.kwHP, e->lcZ[0][0][ch], xs[ch])); e->lcSsPre += 0.5 * k * k; }
            double g = lc0 + (lc1 - lc0) * (double)t / frames;
            xs[0] *= g; xs[1] *= g;
        }
        if (soloActive) {   // Solo bande: tutto -> solo le finestre (somma), con dissolvenze morbide
            e->soloMix += (soloMixT - e->soloMix) * soloK; if (soloMixT == 0 && e->soloMix < 1e-6) e->soloMix = 0;
            double sum[2] = {0, 0};
            for (int w = 0; w < EQC_SOLO_N; w++) {
                e->soloG[w] += (soloGT[w] - e->soloG[w]) * soloK;
                if (soloGT[w] == 0 && e->soloG[w] < 1e-6) {   // spenta: stato a zero, cosi' riparte pulita
                    if (e->soloLive[w]) { e->soloG[w] = 0; std::memset(e->soloZ[w], 0, sizeof(e->soloZ[w])); e->soloLive[w] = 0; }
                    continue;
                }
                e->soloLive[w] = 1;
                for (int ch = 0; ch < 2; ch++) {
                    double v = xs[ch];
                    for (int st = 0; st < 4; st++) v = bq(e->soloC[w][st], e->soloZ[w][st][ch], v);
                    sum[ch] += e->soloG[w] * v;
                }
            }
            for (int ch = 0; ch < 2; ch++) xs[ch] = xs[ch] * (1 - e->soloMix) + sum[ch] * e->soloMix;
        }
        if (protActive) { double pk = std::fmax(std::fabs(xs[0]), std::fabs(xs[1])); if (pk > e->prPk) e->prPk = pk; e->prN++; }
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
        if (lt == EQC_LIM_NIGHT) {   // Notte: livello medio (50 ms su, 600 ms giu'), 3:1 sopra soglia-15 dB, guadagno liscio
            double ms = 0.5 * (xs[0] * xs[0] + xs[1] * xs[1]);
            e->nightEnv += (ms - e->nightEnv) * nAtk;   // media di potenza (50 ms)
            double lvNow = 10 * std::log10(e->nightEnv * 2 + 1e-20);
            // livello in dB: sale subito, scende piano (600 ms) ma in dB, cosi' dopo un forte non resta basso a lungo
            e->nightLv = lvNow > e->nightLv ? lvNow : e->nightLv + (lvNow - e->nightLv) * nRel;
            double lv = e->nightLv, knee = 20 * std::log10(ceil) - 15;
            double gdb = lv > knee ? -(lv - knee) * (1 - 1.0 / 3) : 0;
            double gt = std::pow(10.0, std::fmax(-12.0, gdb) / 20);
            e->nightGain += (gt - e->nightGain) * nGc;
            xs[0] *= e->nightGain; xs[1] *= e->nightGain;
        }
        if (lt == EQC_LIM_TRUEPEAK || lt >= EQC_LIM_SLOW) {
            // stima del picco vero (anche fra un campione e l'altro) e anticipo di kLA campioni
            double tp = 0;
            if (ceil != e->osCeil) { e->osCeil = ceil; e->osQuiet[0] = e->osQuiet[1] = 0; }
            e->osPos = e->osPos == 0 ? kOsT - 1 : e->osPos - 1;
            for (int ch = 0; ch < 2; ch++) {   // sovracampionamento x8 (interpolatore a 192 coefficienti): picchi fra i campioni
                const double ax = std::fabs(xs[ch]);
                e->osHist[ch][e->osPos] = e->osHist[ch][e->osPos + kOsT] = xs[ch];   // finestra sempre contigua, dal piu' nuovo
                tp = std::fmax(tp, ax);
                // 0.40.5 se gli ultimi campioni sono bassi, nessun picco fra loro puo' arrivare alla soglia: si salta (stesso risultato)
                if (ax * e->osL1 > ceil) e->osQuiet[ch] = 0; else if (e->osQuiet[ch] < kOsT) e->osQuiet[ch]++;
                if (e->osQuiet[ch] >= kOsT) continue;
                tp = std::fmax(tp, os_peak(e->osH[1], e->osHist[ch] + e->osPos));
            }
            e->need[e->lpos] = tp > ceil ? ceil / tp : 1.0;
            // minimo sugli ultimi H campioni, poi media mobile di H: il guadagno scende con una rampa liscia
            // e arriva al valore chiesto esattamente quando il picco esce (H = anticipo - ritardo della stima)
            const int H = kLA - kOsT / 2 + 1;   // ritardo della stima: kOsT/2 campioni
            double mn = 1.0;
            if (e->need[e->lpos] < 1.0) e->needQuiet = 0; else if (e->needQuiet < H) e->needQuiet++;
            if (e->needQuiet < H) for (int k = 0; k < H; k++) { int i = e->lpos - k; if (i < 0) i += kLA; mn = std::fmin(mn, e->need[i]); }
            int bp = e->boxPos;
            e->boxSum += mn - e->boxR[bp]; e->boxR[bp] = mn;
            e->boxPos = bp + 1 >= H ? 0 : bp + 1;
            if (e->boxPos == 0) { double sm = 0; for (int k = 0; k < H; k++) sm += e->boxR[k]; e->boxSum = sm; }
            double target = std::fmin(1.0, e->boxSum / H);
            if (target <= e->limGain) { e->limGain = target; e->limHold = holdN; }
            else if (e->limHold > 0) e->limHold--;
            else { e->limGain += (target - e->limGain) * relCoef; if (e->limGain > 0.999999) e->limGain = target; }
            double gs = e->limGain;
            for (int ch = 0; ch < 2; ch++) {
                double o = e->dly[ch][e->lpos], od = e->ddry[ch][e->lpos];
                e->dly[ch][e->lpos] = xs[ch]; e->ddry[ch][e->lpos] = dry[ch];
                ys[ch] = o * gs; dr[ch] = od;
            }
            e->lpos = (e->lpos + 1) % kLA;
        } else if (lt != EQC_LIM_OFF) {
            // picco: abbassa subito, risale in ~150 ms (dopo la saturazione fa da sicurezza a -0.3 dBFS)
            const double c2 = (lt == EQC_LIM_SOFT) ? ceil : 0.966;
            double pk = std::fmax(std::fabs(ys[0]), std::fabs(ys[1]));
            double nd = pk > c2 ? c2 / pk : 1.0;
            if (nd < e->limGain) { e->limGain = nd; e->limHold = holdN; }
            else if (e->limHold > 0) e->limHold--;
            else { e->limGain += (1.0 - e->limGain) * relCoef; if (e->limGain > 0.999999) e->limGain = 1.0; }
            ys[0] *= e->limGain; ys[1] *= e->limGain;
        } else {
            e->limGain = 1.0;
        }
        {   // 0.16.3 anche per l'analisi del solo DAC
            const unsigned w = e->dcapW.load(std::memory_order_relaxed) & 32767;
            e->dcapIn[w] = (float)(0.5 * (ys[0] + ys[1]));
            e->dac.tick(ys, e->fs);   // 0.14.0 DAC virtuale
            e->dcapOut[w] = (float)(0.5 * (ys[0] + ys[1]));
            e->dcapW.store(e->dcapW.load(std::memory_order_relaxed) + 1, std::memory_order_release);
        }
        {   // 0.48.2 il diretto segue il ritardo fisso del DAC: passare a Parmenide non sposta il tempo
            const int w = e->drW;
            for (int ch = 0; ch < 2; ch++) e->drPad[ch][w] = std::isfinite(dr[ch]) ? (float)dr[ch] : 0.f;
            const double sf = e->dac.sticky.load(std::memory_order_relaxed) ? e->dac.sf : 0.0;
            if (sf > 0) for (int ch = 0; ch < 2; ch++) dr[ch] += (e->drPad[ch][(w - eqdac::kFix) & (eqdac::kPad - 1)] - dr[ch]) * sf;
            e->drW = (w + 1) & (eqdac::kPad - 1);
        }
        for (int ch = 0; ch < 2; ch++) e->lmPk = std::fmax(e->lmPk, std::fabs(dr[ch]));
        if (!p.bypass && e->mix >= 1) {
            double a0 = 0, b0 = 0;
            for (int ch = 0; ch < 2; ch++) {
                double k = bq(p.kwHS, e->lmZ[0][1][ch], bq(p.kwHP, e->lmZ[0][0][ch], dr[ch])); a0 += k * k;
                k = bq(p.kwHS, e->lmZ[1][1][ch], bq(p.kwHP, e->lmZ[1][0][ch], ys[ch])); b0 += k * k;
            }
            b0 /= std::fmax(1e-8, e->gainNow * e->gainNow);   // solo quello che fa l'equalizzazione: il Livello si conta subito, a parte
            if (e->lmPre > 1e-9 || a0 > 1e-9) {   // nel silenzio non si impara niente
                const double c = std::fmax(1.0 / (e->lmN + 1.0), lmCoef);
                e->lmPre += (a0 - e->lmPre) * c; e->lmPost += (b0 - e->lmPost) * c;
                if (e->lmN < (1L << 30)) e->lmN++;
            }
            e->lmHeld = false;
        } else if (p.bypass && !e->lmHeld) {   // si entra nell'originale: il pareggio si decide qui e poi resta fermo
            e->lmHeld = true;
            if (e->lmN > (long)(0.5 * e->fs) && e->lmPre > 1e-9) e->lmRatio = std::fmax(0.25, std::fmin(4.0, std::sqrt(e->lmPost / e->lmPre)));
            else e->lmRatio = 1;
        }
        double bmMatch = e->lmRatio * e->gainNow;
        if (bmMatch > 1) bmMatch = std::fmax(1.0, std::fmin(bmMatch, 0.999 / std::fmax(1e-3, e->lmPk)));   // se EQPec suona piu' forte: su, ma senza tagliare i picchi
        const double gNow = e->limGain * (lt == EQC_LIM_NIGHT ? e->nightGain : 1.0);
        if (e->limGain < 0.999) clipped++;
        if (gNow < minLim) minLim = gNow;
        if (lcActive) { for (int ch = 0; ch < 2; ch++) { double k = bq(p.kwHS, e->lcZ[1][1][ch], bq(p.kwHP, e->lcZ[1][0][ch], ys[ch])); e->lcSsPost += 0.5 * k * k; } e->lcN++; }
        for (int ch = 0; ch < 2; ch++) {
            double x = ys[ch];
            // clip vero solo oltre 0 dB di piu' di 0,005 dB (a soglia 0 dB il limitatore arriva a 1,0 con gli arrotondamenti)
            if (x > 1.0) { if (x > 1.0006) hard++; x = 1.0; } else if (x < -1.0) { if (x < -1.0006) hard++; x = -1.0; }
            const double bm = e->bypassMatched.load(std::memory_order_relaxed) ? bmMatch : 1.0;
            double o = (wet * x + (1 - wet) * dr[ch] * bm) * std::fmax(0.0, e->limFade);
            if (e->sFade < 1) o *= e->sFade;
            if (p.dBits && wet > 0 && std::isfinite(o)) {   // dithering TPDF (0.16.7: non in Bypass, dove i campioni passano intatti) (+ noise shaping) sulla griglia a 16 o 24 bit
                const double q = p.dBits == 16 ? 32768.0 : 8388608.0;
                double *er = e->dErr[ch], w = o * q;
                if (p.dShape) w -= 1.623 * er[0] - 0.982 * er[1] + 0.109 * er[2];
                unsigned r = e->rng; r ^= r << 13; r ^= r >> 17; r ^= r << 5; double r1 = r * 2.3283064365386963e-10;
                r ^= r << 13; r ^= r >> 17; r ^= r << 5; double r2 = r * 2.3283064365386963e-10; e->rng = r;
                double y = std::floor(w + (r1 - r2) + 0.5);
                y = std::fmax(-q, std::fmin(q - 1, y));
                er[2] = er[1]; er[1] = er[0]; er[0] = std::fmax(-4.0, std::fmin(4.0, y - w));
                o = y / q;
            }
            if (!std::isfinite(o)) { if (!bad) bad = 5; o = 0; }
            out[ch][t] = bad ? 0.f : (float)o;
        }
    }
    if (bad) {   // numeri non validi: tutto lo stato si azzera e al blocco dopo si riparte (niente silenzio per sempre)
        reset_state(e);
        e->nanStage.store(bad, std::memory_order_relaxed);
        e->nanCount.fetch_add(1, std::memory_order_relaxed);
    }
    {   // 0.35.0 mentre suona EQPec: quanto suona piu' forte o piu' piano dell'originale, adesso
        double m = 20 * std::log10(std::fmax(1e-6, e->lmRatio * e->gainNow));
        if (p.bypass && m > 0) m = std::fmax(0.0, std::fmin(m, 20 * std::log10(0.999 / std::fmax(1e-3, e->lmPk))));   // quello applicato davvero: i picchi non si tagliano
        if (!p.bypass) m = (e->lmN > (long)(3 * e->fs) && e->lmPre > 1e-9 && e->lmPost > 0) ? 10 * std::log10(e->lmPost / e->lmPre) + 20 * std::log10(std::fmax(1e-6, e->gainNow)) : 0;
        e->lmDb.store((float)m, std::memory_order_relaxed);
    }
    if (tl) {
        e->tersTail = tl->fading();
        e->tersGain.store((float)(tl->ev.gDb * tl->ev.wet), std::memory_order_relaxed); e->tersSide.store(tl->si.wet > 0 ? tl->si.state() : 0, std::memory_order_relaxed);
        unsigned long f = 0; double w = 0;
        for (auto &q : tl->d) { f += q.found; w = std::fmax(w, q.worst); q.found = 0; q.worst = 0; }
        if (f) e->tersFound.fetch_add(f, std::memory_order_relaxed);
        if (w > e->tersWorst.load(std::memory_order_relaxed)) e->tersWorst.store((float)w, std::memory_order_relaxed);
    }
    if (clipped) e->clips.fetch_add(clipped, std::memory_order_relaxed);
    if (hard) e->hard.fetch_add(hard, std::memory_order_relaxed);
    if (compMin < e->compMin.load(std::memory_order_relaxed)) e->compMin.store((float)compMin, std::memory_order_relaxed);
    if (minLim < e->minLim.load(std::memory_order_relaxed)) e->minLim.store((float)minLim, std::memory_order_relaxed);
    if (dynMinB < e->dynMin.load(std::memory_order_relaxed)) e->dynMin.store(dynMinB, std::memory_order_relaxed);
#if defined(__x86_64__) || defined(__i386__)
    _mm_setcsr(csr);
#endif
}

}  // extern "C"

// riferimento lineare, allineamento e guadagno (comune a eqc_distortion e alla mappa)
static double dist_core(eqc_engine *sc, eqc_engine *src, const float *in, const float *out, int n, int *lag_out, std::vector<float> *ref, double *gain, bool dacOnly = false,
                        const float *inR = nullptr, const float *outR = nullptr) {
    if (!sc || !src || n < 2048) return -1;
    // copia dello stato lineare (solo thread interfaccia): moduli non lineari, dinamica e limitatore spenti
    sc->fs = src->fs;
    std::memcpy(sc->graphic, src->graphic, sizeof(sc->graphic)); std::memcpy(sc->gq, src->gq, sizeof(sc->gq));
    std::memcpy(sc->param, src->param, sizeof(sc->param)); sc->nparam = src->nparam;
    std::memcpy(sc->user, src->user, sizeof(sc->user)); sc->nuser = src->nuser;
    sc->presence = src->presence; sc->profile_pre = 0; sc->level = 0; sc->bypass = 0;
    sc->dsp = src->dsp;
    eqc_dsp &d = sc->dsp;
    d.elec_h2 = d.elec_h3 = 0; d.voice_on = 0; d.bmono_on = 0; d.bplus_on = 0; d.amb_on = 0; d.dess_on = 0; d.warm_on = 0; d.sat_on = 0; d.air_on = 0; d.rev_on = 0;
    d.punch_on = 0; d.conv_on = 0; d.comp_on = 0; d.agc_on = 0; d.xfeed_on = 0; d.width_on = 0; d.bal_on = 0;
    d.lin_on = 0; d.dyn_n = 0; d.align_on = 0; d.ms_mode = 0; d.lim_comp = 0; d.dither_bits = 0; d.ceiling_db = 99;
    d.prot_on = 0;   // 0.16.6 anche la protezione (abbassa l'ingresso nel tempo): nel riferimento, senza Livello, scattava da sola sui brani sopra 0 dB e falsava la misura
    d.delay_l_ms = d.delay_r_ms = 0; d.swap_lr = 0;
    sc->limType = EQC_LIM_OFF;
    if (dacOnly) {   // 0.16.3 solo il DAC: niente EQ, filtri, DSP, Timbro, Analogico; resta solo il DAC ideale con lo stesso filtro
        std::memset(sc->graphic, 0, sizeof(sc->graphic)); sc->nparam = 0; sc->nuser = 0; sc->presence = 0;
        d = eqc_dsp{}; d.ceiling_db = 99;   // nessun modulo DSP
    }
    set_scale(sc); compensate(sc); publish(sc);
    // 0.14.9: anche il riferimento passa nel DAC, con lo stesso filtro ma convertitore ideale e senza stadio d'uscita:
    // il filtro del DAC (NOS, lento, fase minima) e' lineare e non e' distorsione; restano i difetti e le armoniche vere
    if (src->dacSet.on) {
        eqc_dac dd = dac_linear(src->dacSet); dd.listen = 0;
        sc->dacSet = dd; publish_dac(sc);
    } else if (sc->dacSet.on) { sc->dacSet.on = 0; publish_dac(sc); }
    // 0.15.0 anche le parti lineari di Timbro (Scena) e Analogico (Pultec, Baxandall, nastro quasi pulito) vanno nel riferimento:
    // cambiano il suono ma non sono distorsione. Restano fuori armoniche, Colore, Attacco, Aria e la saturazione del nastro.
    {
        eqc_timbre t = {}; t.on = dacOnly ? 0 : src->timSet.on; t.scena = src->timSet.scena;
        sc->timSet = t; publish_tim(sc);
        eqc_analog a = src->anaSet; a.harm_type = 0; a.tape_drive = 0;
        if (dacOnly) a = eqc_analog{};
        sc->anaSet = a; publish_ana(sc);
    }
    reset_state(sc);
    // 0.16.6 in stereo quando ci sono i due canali: Scena, ampiezza, crossfeed lavorano su sinistro e destro separati,
    // e col solo canale centrale la misura contava come "suono nuovo" anche cio' che e' solo spazio (Scena su musica stereo: 4%)
    std::vector<float> y(in, in + n), y2(inR ? inR : in, (inR ? inR : in) + n);
    std::vector<float> om;
    if (outR) { om.resize(n); for (int k = 0; k < n; k++) om[k] = 0.5f * (out[k] + outR[k]); out = om.data(); }
    // in Bypass il riferimento e' il brano stesso (curva piatta): non si filtra
    if (!src->bypass || dacOnly) for (int i = 0; i < n; i += 256) { int m = std::min(256, n - i); eqc_process(sc, &y[i], &y2[i], &y[i], &y2[i], m); }
    reset_state(sc);
    if (inR) for (int k = 0; k < n; k++) y[k] = 0.5f * (y[k] + y2[k]);
    // allineamento: il ritardo con la correlazione piu' alta (0..1024), sulla seconda meta' (i filtri si sono assestati)
    const int a = (n * 3) / 4, maxLag = std::min(1024, a - 1);
    double best = -1, bestG = 0; int bestL = 0;
    double sOut = 0; for (int k = a; k < n; k++) sOut += (double)out[k] * out[k];
    if (sOut < 1e-9 * (n - a)) return -1;   // silenzio
    for (int L = 0; L <= maxLag; L++) {
        double xy = 0, yy = 0;
        for (int k = a; k < n; k++) { double v = y[k - L]; xy += out[k] * v; yy += v * v; }
        if (yy <= 0) continue;
        double c = xy * xy / yy;   // energia spiegata
        if (c > best) { best = c; bestG = xy / yy; bestL = L; }
    }
    double r = 0;
    for (int k = a; k < n; k++) { double e = out[k] - bestG * y[k - bestL]; r += e * e; }
    if (lag_out) *lag_out = bestL;
    if (gain) *gain = bestG;
    if (ref) { ref->assign(n, 0.f); for (int k = bestL; k < n; k++) (*ref)[k] = y[k - bestL]; }
    return 100.0 * std::sqrt(r / sOut);
}
double eqc_distortion(eqc_engine *sc, eqc_engine *src, const float *in, const float *out, int n, int *lag_out) {
    return dist_core(sc, src, in, out, n, lag_out, nullptr, nullptr);
}
double eqc_distortion_stereo(eqc_engine *sc, eqc_engine *src, const float *inL, const float *inR, const float *outL, const float *outR, int n, int *lag_out) {
    return dist_core(sc, src, inL, outL, n, lag_out, nullptr, nullptr, false, inR, outR);
}
static void spectrum_db(const float *x, int n, double fs, float *db, int nbins, double fmin, double fmax);
double eqc_distortion_map_stereo(eqc_engine *sc, eqc_engine *src, const float *inL, const float *inR, const float *outL, const float *outR, int n,
                                 float *sig_db, float *res_db, int nbins, double fmin, double fmax) {
    std::vector<float> ref; double g = 0; int L = 0;
    double pct = dist_core(sc, src, inL, outL, n, &L, &ref, &g, false, inR, outR);
    if (pct < 0 || (int)ref.size() != n) { for (int i = 0; i < nbins; i++) { if (sig_db) sig_db[i] = -160; if (res_db) res_db[i] = -160; } return pct; }
    std::vector<float> om(n), res(n);
    for (int k = 0; k < n; k++) { om[k] = 0.5f * (outL[k] + outR[k]); res[k] = k >= L ? (float)(om[k] - g * ref[k]) : 0.f; }
    // 0.16.7 solo la seconda meta': all'inizio i filtri del riferimento si stanno assestando (falsi rossi nei bassi)
    if (sig_db) spectrum_db(om.data() + n / 2, n - n / 2, src->fs, sig_db, nbins, fmin, fmax);
    if (res_db) spectrum_db(res.data() + n / 2, n - n / 2, src->fs, res_db, nbins, fmin, fmax);
    return pct;
}

// ---------- 0.16.3 forma del DAC: risposta in frequenza delle sue parti lineari (filtro digitale, filtro analogico, carattere) ----------
int eqc_dac_response(eqc_engine *e, const double *freqs, double *out_db, int n) {
    for (int k = 0; k < n; k++) out_db[k] = 0;
    if (!e || !e->dacSet.on || e->dacSet.listen != 0) return 0;
    {   // gia' calcolata con le stesse regolazioni e le stesse frequenze?
        eqc_dac k = e->dacSet; k.world = 0; k.amount = 0; k.dither = 0; k.bits = 0; k.shape = 0; k.jit_ps = 0; k.noise_db = 0;
        if (std::memcmp(&k, &e->respKey, sizeof k) == 0 && (int)e->respF.size() == n && std::equal(freqs, freqs + n, e->respF.begin())) {
            for (int i = 0; i < n; i++) out_db[i] = e->respV[i];
            return 1;
        }
        e->respKey = k;
    }
    eqc_engine *sc = eqc_create(e->fs);
    if (!sc) return 0;
    eqc_set_limiter(sc, EQC_LIM_OFF, 0);
    eqc_dac d = dac_linear(e->dacSet);
    eqc_set_dac(sc, &d);
    // l'impulso arriva dopo che il DAC e' entrato del tutto (la sua dissolvenza d'ingresso falserebbe la misura)
    const int N = 16384, T = 32768, at = 12000;
    std::vector<float> l(T, 0.f), r(T, 0.f);
    l[at] = r[at] = 0.25f;
    for (int i = 0; i < T; i += 512) eqc_process(sc, &l[i], &r[i], &l[i], &r[i], 512);
    eqc_destroy(sc);
    std::vector<std::complex<double>> a(N);
    for (int i = 0; i < N; i++) a[i] = l[at - 512 + i] / 0.25;
    eqdac::fft(a, false);
    auto mag = [&](double f) { double x = f / e->fs * N; int i = (int)x; double t = x - i;
        if (i < 0 || i + 1 > N / 2) return -120.0;
        double m = std::abs(a[i]) * (1 - t) + std::abs(a[i + 1]) * t; return 20 * std::log10(m + 1e-9); };
    const double ref = mag(1000);
    for (int k = 0; k < n; k++) out_db[k] = mag(std::fmin(freqs[k], 0.499 * e->fs)) - ref;   // 0.16.12 oltre la meta' della frequenza (22 kHz a 44,1) si tiene l'ultimo valore: prima -60 dB schiacciava tutta la curva
    e->respF.assign(freqs, freqs + n); e->respV.assign(out_db, out_db + n);
    return 1;
}

// ---------- 0.16.11 forma di DAC, Palette e Analogico insieme (le parti lineari: filtri del DAC, carattere, Palette,
// Baxandall, Pultec, colore del nastro). Le armoniche, Colore, Attacco e Aria non cambiano la forma e restano fuori.
int eqc_color_response(eqc_engine *e, const double *freqs, double *out_db, int n) {
    for (int k = 0; k < n; k++) out_db[k] = 0;
    if (!e) return 0;
    const bool dacOn = e->dacSet.on && e->dacSet.listen == 0;
    eqc_analog a = e->anaSet; a.harm_type = 0;
    bool anaOn = a.on && (a.bax_bass != 0 || a.bax_treble != 0 || a.pul_low_boost != 0 || a.pul_low_atten != 0 || a.pul_high_boost != 0 || a.pul_high_atten != 0 || a.tape_on);
    for (int i = 0; i < 6; i++) if (a.on && a.palette[i] != 0) anaOn = true;
    if (!dacOn && !anaOn) return 0;
    {   // gia' calcolata con le stesse regolazioni?
        eqc_dac k = e->dacSet; k.world = 0; k.amount = 0; k.dither = 0; k.bits = 0; k.shape = 0; k.jit_ps = 0; k.noise_db = 0;
        if (!dacOn) k = eqc_dac{};
        if (std::memcmp(&k, &e->colKeyD, sizeof k) == 0 && std::memcmp(&a, &e->colKeyA, sizeof a) == 0 && (int)e->colF.size() == n && std::equal(freqs, freqs + n, e->colF.begin())) {
            for (int i = 0; i < n; i++) out_db[i] = e->colV[i];
            return 1;
        }
        e->colKeyD = k; e->colKeyA = a;
    }
    eqc_engine *sc = eqc_create(e->fs);
    if (!sc) return 0;
    eqc_set_limiter(sc, EQC_LIM_OFF, 0);
    if (dacOn) { eqc_dac d = dac_linear(e->dacSet); eqc_set_dac(sc, &d); }
    if (anaOn) eqc_set_analog(sc, &a);
    const int N = 16384, T = 32768, at = 12000;
    const float amp = 0.01f;   // impulso piccolo: il nastro resta nella sua zona lineare
    std::vector<float> l(T, 0.f), r(T, 0.f);
    l[at] = r[at] = amp;
    for (int i = 0; i < T; i += 512) eqc_process(sc, &l[i], &r[i], &l[i], &r[i], 512);
    eqc_destroy(sc);
    std::vector<std::complex<double>> v(N);
    for (int i = 0; i < N; i++) v[i] = l[at - 512 + i] / amp;
    eqdac::fft(v, false);
    auto mag = [&](double f) { double x = f / e->fs * N; int i = (int)x; double t = x - i;
        if (i < 0 || i + 1 > N / 2) return -120.0;
        double m = std::abs(v[i]) * (1 - t) + std::abs(v[i + 1]) * t; return 20 * std::log10(m + 1e-9); };
    const double ref = mag(1000);
    for (int k = 0; k < n; k++) out_db[k] = mag(std::fmin(freqs[k], 0.499 * e->fs)) - ref;   // 0.16.12 oltre la meta' della frequenza (22 kHz a 44,1) si tiene l'ultimo valore: prima -60 dB schiacciava tutta la curva
    e->colF.assign(freqs, freqs + n); e->colV.assign(out_db, out_db + n);
    return 1;
}

// ---------- 0.16.3 dinamica (metodo DR: picco, secondo piu' alto, contro il volume medio del 20% piu' forte) ----------
double eqc_dr(const float *blocks, int n, int which) {
    if (!blocks || n < 5) return -1;
    double sum = 0; int chs = 0;
    for (int ch = 0; ch < 2; ch++) {
        std::vector<double> r, p;
        for (int i = 0; i < n; i++) {
            double rv = blocks[8 * i + 2 * which + ch], pv = blocks[8 * i + 4 + 2 * which + ch];
            if (rv > 1e-4) { r.push_back(rv); p.push_back(pv); }   // i blocchi di silenzio non contano
        }
        if (r.size() < 5) continue;
        std::sort(p.begin(), p.end(), std::greater<double>());
        std::sort(r.begin(), r.end(), std::greater<double>());
        const double pk = p.size() >= 2 ? p[1] : p[0];
        const size_t top = std::max<size_t>(1, (size_t)std::ceil(0.2 * r.size()));
        double ms = 0; for (size_t i = 0; i < top; i++) ms += r[i] * r[i];
        const double rms = std::sqrt(ms / top);
        if (rms <= 0 || pk <= 0) continue;
        sum += 20 * std::log10(pk / rms); chs++;
    }
    return chs ? sum / chs : -1;
}

// 0.16.4 di quanto EQPec cambia la dinamica, blocco per blocco (picco contro volume medio dentro lo stesso blocco di 3 s):
// un cambio di volume lento (il Livello che si muove, il volume automatico) non conta, un compressore o un limitatore si'.
// Media sul 20% dei blocchi piu' forti del brano, i due canali. Negativo = EQPec schiaccia.
double eqc_dr_delta(const float *blocks, int n) {
    if (!blocks || n < 5) return 0;
    std::vector<std::pair<double, double>> v;   // (volume del blocco, differenza di cresta in dB)
    for (int i = 0; i < n; i++) for (int ch = 0; ch < 2; ch++) {
        const double ri = blocks[8 * i + ch], ro = blocks[8 * i + 2 + ch], pi = blocks[8 * i + 4 + ch], po = blocks[8 * i + 6 + ch];
        if (ri > 1e-4 && ro > 1e-5 && pi > 0 && po > 0) v.push_back({ri, 20 * std::log10(po / ro) - 20 * std::log10(pi / ri)});
    }
    if (v.size() < 10) return 0;
    std::sort(v.begin(), v.end(), [](const std::pair<double, double> &a, const std::pair<double, double> &b) { return a.first > b.first; });
    const size_t top = std::max<size_t>(2, (size_t)std::ceil(0.2 * v.size()));
    double s = 0; for (size_t i = 0; i < top; i++) s += v[i].second;
    return s / top;
}

// ---------- 0.16.7 prova Bypass bit perfect ----------
// Cerca il ritardo a cui l'uscita e' uguale all'ingresso e conta i campioni identici bit per bit (i due canali).
// Ritorna la percentuale di campioni identici (-1 se silenzio), il ritardo e lo scarto massimo (dBFS, -200 se nessuno).
double eqc_bitperfect(const float *inL, const float *inR, const float *outL, const float *outR, int n, int *lag_out, double *maxdiff_db) {
    if (lag_out) *lag_out = 0;
    if (maxdiff_db) *maxdiff_db = -200;
    if (!inL || !inR || !outL || !outR || n < 1024) return -1;
    double e = 0; for (int k = 0; k < n; k++) e += (double)outL[k] * outL[k] + (double)outR[k] * outR[k];
    if (e < 1e-10 * n) return -1;   // silenzio: non si puo' dire
    const int maxLag = n / 2, a = n / 2;
    int bestL = 0; long best = -1;
    for (int L = 0; L <= maxLag; L++) {
        int quick = 0;   // prima un assaggio di 64 punti: se meno di un quarto coincide, questo ritardo non e' quello giusto
        for (int q = 0; q < 64; q++) { int k = a + q * ((n - a) / 64); quick += (outL[k] == inL[k - L]); }
        if (quick < 16) continue;
        long same = 0;
        for (int k = a; k < n; k += 4) same += (outL[k] == inL[k - L]) + (outR[k] == inR[k - L]);
        if (same > best) { best = same; bestL = L; }
    }
    if (best < 0) {   // nessun ritardo con campioni uguali: si cerca quello piu' simile, per dire di quanto si scosta
        double be = 1e300;
        for (int L = 0; L <= maxLag; L += 1) {
            double s = 0; for (int k = a; k < n; k += 16) { double d = (double)outL[k] - inL[k - L]; s += d * d; }
            if (s < be) { be = s; bestL = L; }
        }
    }
    long same = 0; double md = 0;
    for (int k = a; k < n; k++) {
        same += (outL[k] == inL[k - bestL]) + (outR[k] == inR[k - bestL]);
        md = std::fmax(md, std::fmax(std::fabs((double)outL[k] - inL[k - bestL]), std::fabs((double)outR[k] - inR[k - bestL])));
    }
    if (lag_out) *lag_out = bestL;
    if (maxdiff_db) *maxdiff_db = md > 0 ? 20 * std::log10(md) : -200;
    return 100.0 * same / (2.0 * (n - a));
}

// ---------- 0.15.0 Analisi ----------
static void spectrum_db(const float *x, int n, double fs, float *db, int nbins, double fmin, double fmax) {
    int N = 1; while (N * 2 <= n && N < 16384) N *= 2;
    for (int i = 0; i < nbins; i++) db[i] = -160;
    if (N < 256 || nbins < 1 || fs <= 0) return;
    std::vector<std::complex<double>> a(N);
    double sw = 0;
    for (int i = 0; i < N; i++) { double w = 0.5 - 0.5 * std::cos(2 * M_PI * i / (N - 1)); a[i] = w * x[n - N + i]; sw += w; }
    eqdac::fft(a, false);
    std::vector<double> mag(N / 2 + 1);
    for (int i = 0; i <= N / 2; i++) mag[i] = 2 * std::abs(a[i]) / sw;
    {   // sui picchi, interpolazione parabolica in dB: un seno fra due bin si legge al suo livello vero
        std::vector<double> c = mag;
        for (int i = 2; i < N / 2 - 1; i++)
            if (mag[i] > mag[i - 1] && mag[i] >= mag[i + 1] && mag[i] > 1e-7) {
                double al = 20 * std::log10(mag[i - 1] + 1e-12), be = 20 * std::log10(mag[i]), ga = 20 * std::log10(mag[i + 1] + 1e-12);
                double den = al - 2 * be + ga, p = std::fabs(den) > 1e-9 ? 0.5 * (al - ga) / den : 0;
                c[i] = std::pow(10.0, (be - 0.25 * (al - ga) * p) / 20);
            }
        mag.swap(c);
    }
    const double df = fs / N, lr = std::log(fmax / fmin);
    for (int b = 0; b < nbins; b++) {
        double f0 = fmin * std::exp(lr * b / nbins), f1 = fmin * std::exp(lr * (b + 1) / nbins);
        int i0 = (int)std::ceil(f0 / df), i1 = (int)std::floor(f1 / df);
        double m = 0;
        if (i1 >= i0) { for (int i = std::max(1, i0); i <= std::min(N / 2, i1); i++) m = std::max(m, mag[i]); }
        else { double fi = std::sqrt(f0 * f1) / df; int k = std::max(1, std::min(N / 2 - 1, (int)fi)); double t = fi - k; m = mag[k] * (1 - t) + mag[k + 1] * t; }
        db[b] = (float)(20 * std::log10(m + 1e-9));
    }
}
void eqc_spectrum(const float *x, int n, double fs, float *db, int nbins, double fmin, double fmax) {
    if (x && db) spectrum_db(x, n, fs, db, nbins, fmin, fmax);
}
double eqc_distortion_map(eqc_engine *sc, eqc_engine *src, const float *in, const float *out, int n,
                          float *sig_db, float *res_db, int nbins, double fmin, double fmax) {
    std::vector<float> ref; double g = 0; int L = 0;
    double pct = dist_core(sc, src, in, out, n, &L, &ref, &g);
    if (pct < 0 || (int)ref.size() != n) { for (int i = 0; i < nbins; i++) { if (sig_db) sig_db[i] = -160; if (res_db) res_db[i] = -160; } return pct; }
    std::vector<float> res(n);
    for (int k = 0; k < n; k++) res[k] = k >= L ? (float)(out[k] - g * ref[k]) : 0.f;
    // 0.16.7 solo la seconda meta': all'inizio i filtri del riferimento si stanno assestando (falsi rossi nei bassi)
    if (sig_db) spectrum_db(out + n / 2, n - n / 2, src->fs, sig_db, nbins, fmin, fmax);
    if (res_db) spectrum_db(res.data() + n / 2, n - n / 2, src->fs, res_db, nbins, fmin, fmax);
    return pct;
}

// ---- 0.16.3 analisi del solo DAC ----
int eqc_dac_capture(eqc_engine *e, float *in, float *out, int n) {
    if (!e || n <= 0) return 0;
    if (n > 32768) n = 32768;
    const unsigned w = e->dcapW.load(std::memory_order_acquire);
    for (int k = 0; k < n; k++) { unsigned i = (w - (unsigned)n + (unsigned)k) & 32767; in[k] = e->dcapIn[i]; out[k] = e->dcapOut[i]; }
    return n;
}
double eqc_dac_map(eqc_engine *sc, eqc_engine *src, const float *in, const float *out, int n,
                   float *sig_db, float *res_db, int nbins, double fmin, double fmax) {
    for (int i = 0; i < nbins; i++) { if (sig_db) sig_db[i] = -160; if (res_db) res_db[i] = -160; }
    if (!src || !src->dacSet.on) return -2;
    std::vector<float> ref; double g = 0; int L = 0;
    double pct = dist_core(sc, src, in, out, n, &L, &ref, &g, true);
    if (pct < 0 || (int)ref.size() != n) return pct;
    std::vector<float> res(n);
    for (int k = 0; k < n; k++) res[k] = k >= L ? (float)(out[k] - g * ref[k]) : 0.f;
    // 0.16.7 solo la seconda meta': all'inizio i filtri del riferimento si stanno assestando (falsi rossi nei bassi)
    if (sig_db) spectrum_db(out + n / 2, n - n / 2, src->fs, sig_db, nbins, fmin, fmax);
    if (res_db) spectrum_db(res.data() + n / 2, n - n / 2, src->fs, res_db, nbins, fmin, fmax);
    return pct;
}

// ---- 0.13.0 frequenza nativa ----
static bool rate_ok(double r, const double *rg, int n) {
    for (int i = 0; i < n; i++) if (r >= rg[2 * i] - 0.5 && r <= rg[2 * i + 1] + 0.5) return true;
    return false;
}
double eqc_pick_rate(double want, const double *ranges, int nranges, double current) {
    if (want <= 0 || !ranges || nranges <= 0) return current;
    if (rate_ok(want, ranges, nranges)) return want;
    // stessa famiglia, rapporto intero: prima il piu' vicino (x2 e /2), a parita' il piu' alto (non si perde banda)
    const double ratios[] = {2, 0.5, 4, 0.25, 8, 0.125};
    for (double k : ratios) if (rate_ok(want * k, ranges, nranges)) return want * k;
    return current;
}
int eqc_pick_format(int n, const int *bits, const int *is_float, const double *rmin, const double *rmax, const int *channels,
                    double rate, int channels_wanted) {
    int best = -1; double bs = -1;
    for (int i = 0; i < n; i++) {
        if (rate < rmin[i] - 0.5 || rate > rmax[i] + 0.5) continue;
        if (channels_wanted > 0 && channels[i] != channels_wanted) continue;
        double sc = is_float[i] ? (bits[i] >= 32 ? 24.5 : bits[i]) : bits[i];
        if (sc > bs) { bs = sc; best = i; }
    }
    return best;
}

// ---- 0.13.1 formato del segnale in ingresso ----
void eqc_input_grid(const float *x, int n, double *f16, double *f24, double *nzfrac) {
    int nz = 0, on16 = 0, on24 = 0;
    for (int i = 0; i < n; i++) {
        double v = x[i]; if (std::fabs(v) < 1e-9) continue;
        nz++; double a = v * 65536.0, b = v * 16777216.0;
        if (std::fabs(a - std::round(a)) < 1e-4) on16++;
        if (std::fabs(b - std::round(b)) < 1e-3) on24++;
    }
    if (f16) *f16 = nz ? (double)on16 / nz : 0; if (f24) *f24 = nz ? (double)on24 / nz : 0; if (nzfrac) *nzfrac = n ? (double)nz / n : 0;
}
double eqc_music_db(eqc_engine *e, double fs, const float *l, const float *r, int n) {
    if (!e || !l || !r || n < 8192 || fs < 8000) return -200;
    std::vector<float> x(l, l + n), y(r, r + n);
    for (int i = 0; i < n; i += 512) eqc_process(e, &x[i], &y[i], &x[i], &y[i], std::min(512, n - i));
    const Coef hs = design(EQC_HIGHSHELF, fs, 1500, 4, 0.7071), hp = design_pass(EQC_HIGHPASS, fs, 38, 0.5);
    double z[2][2][2] = {}, p = 0;
    for (int i = 0; i < n; i++) for (int c = 0; c < 2; c++) {
        const double v = bq(hs, z[c][1], bq(hp, z[c][0], c ? y[i] : x[i]));
        if (i >= n / 4) p += v * v;
    }
    p /= n - n / 4;
    return p > 1e-12 ? 10 * std::log10(p) : -200;
}
double eqc_flavor_db(double fs, const float *l, const float *r, int n, const eqc_timbre *t, const eqc_analog *a) {
    if (!l || !r || n < 8192 || fs < 8000) return 0;
    double pw[2] = {0, 0};
    for (int k = 0; k < 2; k++) {
        eqc_engine *e = eqc_create(fs);
        if (!e) return 0;
        eqc_set_limiter(e, EQC_LIM_OFF, 0);
        if (k) { if (t) eqc_set_timbre(e, t); if (a) eqc_set_analog(e, a); }
        std::vector<float> x(l, l + n), y(r, r + n);
        for (int i = 0; i < n; i += 512) eqc_process(e, &x[i], &y[i], &x[i], &y[i], std::min(512, n - i));
        eqc_destroy(e);
        const Coef hs = design(EQC_HIGHSHELF, fs, 1500, 4, 0.7071), hp = design_pass(EQC_HIGHPASS, fs, 38, 0.5);
        double z[2][2][2] = {};
        for (int i = 0; i < n; i++) for (int c = 0; c < 2; c++) {
            const double v = bq(hs, z[c][1], bq(hp, z[c][0], c ? y[i] : x[i]));
            if (i >= 4096) pw[k] += v * v;
        }
    }
    return pw[0] > 1e-9 && pw[1] > 1e-9 ? 10 * std::log10(pw[1] / pw[0]) : 0;
}
// residuo di una predizione lineare di ordine 8, in bit per campione
static double lossless_bits(const double *x, int n) {
    const int P = 8;
    double r[P + 1], a[P + 1] = {1}, t[P + 1];
    for (int k = 0; k <= P; k++) { double s = 0; for (int i = k; i < n; i++) s += x[i] * x[i - k]; r[k] = s; }
    if (r[0] < 1) return 0.3;
    double e = r[0] * (1 + 1e-9);
    for (int m = 1; m <= P && e > 0; m++) {
        double s = r[m]; for (int j = 1; j < m; j++) s += a[j] * r[m - j];
        const double k = -s / e;
        for (int j = 1; j < m; j++) t[j] = a[j] + k * a[m - j];
        for (int j = 1; j < m; j++) a[j] = t[j];
        a[m] = k; e *= 1 - k * k;
    }
    double q = 0;
    for (int i = P; i < n; i++) { double v = x[i]; for (int j = 1; j <= P; j++) v += a[j] * x[i - j]; q += std::fabs(std::floor(v + 0.5)); }
    return std::log2(2 * 2.718281828 * (q / (n - P) + 0.35));
}
double eqc_lossless_kbps(const float *l, const float *r, int n, int bits, double fs) {
    if (!l || !r || n < 4096 || bits < 8 || bits > 32) return 0;
    const int raw = bits >= 24 ? 8 : 0;   // a 24 bit ALAC scrive gli 8 bit bassi cosi' come sono
    const double sc = std::ldexp(1.0, bits - 1 - raw);
    std::vector<double> L(4096), R(4096), S(4096), M(4096);
    double tot = 0, pk = 0; int nb = 0;
    for (int o = 0; o + 4096 <= n; o += 4096, nb++) {
        for (int i = 0; i < 4096; i++) {
            L[i] = std::floor(l[o + i] * sc); R[i] = std::floor(r[o + i] * sc); S[i] = L[i] - R[i]; M[i] = 0.5 * (L[i] + R[i]);
            pk = std::fmax(pk, std::fmax(std::fabs(L[i]), std::fabs(R[i])));
        }
        const double b = lossless_bits(L.data(), 4096), c = lossless_bits(R.data(), 4096), d = lossless_bits(S.data(), 4096), e = lossless_bits(M.data(), 4096);
        tot += 2 * raw + std::fmin(2.0 * (bits - raw), std::fmin(b + c, std::fmin(d + std::fmin(b, c), d + e)));
    }
    return pk < 1 ? 0 : tot / nb * fs / 1000;
}
int eqc_estimate_input(const float *x, int n, double fs, double *hf_db) {
    if (hf_db) *hf_db = -200;
    if (!x || n < 1024) return -1;
    int nz = 0, on16 = 0, on24 = 0;
    for (int i = 0; i < n; i++) {
        double v = x[i];
        if (std::fabs(v) < 1e-9) continue;
        nz++;
        // ingresso mono = (L+R)/2: un brano a 16 bit cade sulla griglia di 2^-16, uno a 24 bit su 2^-24
        double a = v * 65536.0, b = v * 16777216.0;
        if (std::fabs(a - std::round(a)) < 1e-4) on16++;
        if (std::fabs(b - std::round(b)) < 1e-3) on24++;
    }
    int bits = -1;
    if (nz >= n / 4) bits = on16 >= nz * 0.9 ? 16 : on24 >= nz * 0.9 ? 24 : 0;   // 0.13.11: 90% (un caso a caso fuori griglia non cancella la misura; per caso ne cade ~0,02%)
    if (hf_db && fs >= 88200 && nz >= n / 4) {
        // 4 passa-alto a 22 kHz (Butterworth 8 poli) e confronto delle energie
        const double qs[4] = {0.5098, 0.6013, 0.9000, 2.5629};
        double e = 0, et = 0;
        std::vector<double> y(x, x + n);
        for (double q : qs) {
            double w0 = 2 * M_PI * 22000 / fs, al = std::sin(w0) / (2 * q), c = std::cos(w0), a0 = 1 + al;
            double b0 = (1 + c) / 2 / a0, b1 = -(1 + c) / a0, b2 = b0, a1 = -2 * c / a0, a2 = (1 - al) / a0;
            double x1 = 0, x2 = 0, y1 = 0, y2 = 0;
            for (int i = 0; i < n; i++) { double in = y[i], o = b0 * in + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2; x2 = x1; x1 = in; y2 = y1; y1 = o; y[i] = o; }
        }
        for (int i = n / 4; i < n; i++) { e += y[i] * y[i]; et += (double)x[i] * x[i]; }
        *hf_db = et > 0 ? 10 * std::log10(e / et + 1e-30) : -200;
    }
    return bits;
}

// ---------------------------------------------------------------------------------------------
// 0.18.0 Analizzatore del DAC: segnali di prova nel solo DAC virtuale, come al banco di misura
namespace {
struct AnRun {
    double fs; eqc_dac set;
    // suona x (mono, su tutti e due i canali) nel DAC e ritorna gli ultimi n campioni del canale sinistro
    std::vector<double> run(const std::vector<double> &x, int n) const {
        std::unique_ptr<eqdac::Dac> d(new eqdac::Dac());
        d->publish(eqdac::make(fs, 1, 0, std::max(0, std::min(6, set.filter)), std::max(0, std::min(3, set.converter)), set.amount, set.world,
                               std::max(0, std::min(5, set.shape)), set.dither ? 1 : 0, set.bits, set.stage, set.afilter, set.character,
                               set.os, set.h2, set.h3, set.noise_db, set.jit_ps));
        std::vector<double> y(x.size());
        for (size_t i = 0; i < x.size(); i++) { double f[2] = {x[i], x[i]}; d->tick(f, fs); y[i] = f[0]; }
        return std::vector<double>(y.end() - n, y.end());
    }
    int warm() const { return 2 * eqdac::kMaxP + 2 * (int)(0.05 * fs) + 64; }
};
const int kAnN = 32768;
// spettro di potenza con finestra Blackman-Harris a 4 termini
std::vector<double> an_power(const std::vector<double> &y) {
    const int n = (int)y.size();
    std::vector<std::complex<double>> a(n);
    for (int i = 0; i < n; i++) {
        const double t = 2 * M_PI * i / n;
        const double w = 0.35875 - 0.48829 * std::cos(t) + 0.14128 * std::cos(2 * t) - 0.01168 * std::cos(3 * t);
        a[i] = y[i] * w;
    }
    eqdac::fft(a, false);
    std::vector<double> p(n / 2);
    for (int k = 0; k < n / 2; k++) p[k] = std::norm(a[k]);
    return p;
}
double an_lobe(const std::vector<double> &p, int k, int half = 4) {
    double s = 0; for (int j = std::max(1, k - half); j <= std::min((int)p.size() - 1, k + half); j++) s += p[j]; return s;
}
double an_db(double r) { return r > 1e-30 ? 10 * std::log10(r) : -300; }
int an_bin(double f, double fs) { return (int)std::lround(f * kAnN / fs); }
std::vector<double> an_tone(double fs, const std::vector<std::pair<int, double>> &bins, int len) {
    std::vector<double> x(len);
    for (int i = 0; i < len; i++) { double s = 0; for (auto &b : bins) s += b.second * std::sin(2 * M_PI * b.first * (double)i / kAnN); x[i] = s; }
    (void)fs; return x;
}
// banda log 20 Hz - 20 kHz: il massimo in ogni banda, in dB rispetto a ref
void an_logspec(const std::vector<double> &p, double fs, double ref, float *out, int nb) {
    for (int b = 0; b < nb; b++) {
        const double f0 = 20 * std::pow(1000.0, (double)b / nb), f1 = 20 * std::pow(1000.0, (double)(b + 1) / nb);
        int k0 = std::max(1, (int)std::floor(f0 * kAnN / fs)), k1 = std::min((int)p.size() - 1, std::max(k0, (int)std::ceil(f1 * kAnN / fs)));
        double m = 0; for (int k = k0; k <= k1; k++) m = std::max(m, p[k]);
        out[b] = (float)std::max(-200.0, an_db(m / ref));
    }
}
}  // namespace

int eqc_dac_analyze(double fsIn, const eqc_dac *dIn, eqc_dac_report *r) {
    if (!dIn || !r || !dIn->on || fsIn < 8000) return 0;
    *r = eqc_dac_report{};
    eqc_dac set = *dIn; set.listen = 0;
    AnRun R{fsIn, set};
    const double fs = fsIn; r->fs = fs;
    const int W = R.warm(), L = W + kAnN;
    const double nyq = fs / 2, top = std::min(20000.0, 0.48 * fs);
    // riferimento: un seno a fondo scala senza DAC (per i dBFS)
    const int k1k = an_bin(1000, fs);
    const double refFS = an_lobe(an_power(an_tone(fs, {{k1k, 1.0}}, kAnN)), k1k);
    // 1) tono 1 kHz a -1 dBFS: armoniche, THD, THD+N
    {
        const double A = std::pow(10.0, -1.0 / 20);
        auto p = an_power(R.run(an_tone(fs, {{k1k, A}}, L), kAnN));
        const double fund = an_lobe(p, k1k);
        double hs = 0, ev = 0, od = 0;
        for (int h = 2; h <= 9; h++) {
            const int k = k1k * h;
            const double v = k < (int)p.size() - 5 && h * 1000.0 < nyq ? an_lobe(p, k) : 0;
            r->harm_db[h - 2] = std::max(-200.0, an_db(v / fund));
            hs += v; (h % 2 ? od : ev) += v;
        }
        double nd = 0;
        for (int k = std::max(1, an_bin(20, fs)); k <= an_bin(top, fs) && k < (int)p.size(); k++) if (std::abs(k - k1k) > 6) nd += p[k];
        r->thd_pct = 100 * std::sqrt(hs / fund);
        r->thdn_pct = 100 * std::sqrt(nd / fund);
        r->thdn_db = an_db(nd / fund);
        r->even_odd_db = an_db((ev + 1e-30) / (od + 1e-30));
        an_logspec(p, fs, fund, r->spec1k, EQC_AN_BINS);
    }
    // 2) silenzio: rumore del DAC (20 Hz - 20 kHz, rispetto a un seno a fondo scala)
    {
        auto p = an_power(R.run(std::vector<double>(L, 0.0), kAnN));
        double s = 0; for (int k = std::max(1, an_bin(20, fs)); k <= an_bin(top, fs) && k < (int)p.size(); k++) s += p[k];
        r->noise_dbfs = std::max(-200.0, an_db(s / refFS));
    }
    // 3) piccoli segnali: gamma dinamica (AES17, -60 dBFS) e linearita' (-60, -80, -100 dBFS)
    {
        const double lv[3] = {-60, -80, -100};
        for (int i = 0; i < 3; i++) {
            const double A = std::pow(10.0, lv[i] / 20);
            auto p = an_power(R.run(an_tone(fs, {{k1k, A}}, L), kAnN));
            const double fund = an_lobe(p, k1k);
            r->lin_err_db[i] = an_db(fund / refFS) - lv[i];
            if (i == 0) {
                double nd = 0;
                for (int k = std::max(1, an_bin(20, fs)); k <= an_bin(top, fs) && k < (int)p.size(); k++) if (std::abs(k - k1k) > 6) nd += p[k];
                r->dyn_range_db = -std::max(-200.0, an_db(nd / refFS));
            }
        }
    }
    // 4) intermodulazione CCIF: 19 + 20 kHz (solo se la frequenza lo permette)
    if (nyq > 21500) {
        const int a = an_bin(19000, fs), b = an_bin(20000, fs), A = 0;
        (void)A;
        const double amp = 0.5 * std::pow(10.0, -1.0 / 20);
        auto p = an_power(R.run(an_tone(fs, {{a, amp}, {b, amp}}, L), kAnN));
        const double tone = an_lobe(p, a);
        const double prod = an_lobe(p, b - a) + an_lobe(p, 2 * a - b) + (2 * b - a < (int)p.size() - 5 ? an_lobe(p, 2 * b - a) : 0);
        r->imd_ccif_db = std::max(-200.0, an_db(prod / tone));
        an_logspec(p, fs, tone, r->specImd, EQC_AN_BINS);
    } else { r->imd_ccif_db = -200; for (float &v : r->specImd) v = -200; }
    // 5) intermodulazione SMPTE: 60 Hz + 7 kHz, 4:1
    {
        const int lo = an_bin(60, fs), hi = an_bin(7000, fs);
        const double A = std::pow(10.0, -1.0 / 20);
        auto p = an_power(R.run(an_tone(fs, {{lo, 0.8 * A}, {hi, 0.2 * A}}, L), kAnN));
        const double tone = an_lobe(p, hi, 3);
        double prod = 0; for (int m = 1; m <= 3; m++) prod += an_lobe(p, hi - m * lo, 3) + an_lobe(p, hi + m * lo, 3);
        r->imd_smpte_db = std::max(-200.0, an_db(prod / tone));
    }
    // 6) risposta in frequenza (dal calcolo gia' usato per il grafico)
    {
        double f[66], v[66];
        for (int i = 0; i < 64; i++) f[i] = 20 * std::pow(15000.0 / 20, i / 63.0);
        f[64] = 10000; f[65] = std::min(20000.0, 0.499 * fs);
        eqc_engine *tmp = eqc_create(fs);
        if (tmp) eqc_set_dac(tmp, &set);
        if (tmp && eqc_dac_response(tmp, f, v, 66)) {
            double mx = -1e9, mn = 1e9; for (int i = 0; i < 64; i++) { mx = std::max(mx, v[i]); mn = std::min(mn, v[i]); }
            r->resp_ripple_db = mx - mn; r->resp_10k_db = v[64]; r->resp_20k_db = v[65];
        }
        if (tmp) eqc_destroy(tmp);
    }
    // 7) impulso: pre-eco e post-eco
    {
        const int n = 8192; std::vector<double> x(W + n, 0.0); x[W + 1024] = 0.5;
        auto y = R.run(x, n);
        int pk = 0; for (int i = 0; i < n; i++) if (std::fabs(y[i]) > std::fabs(y[pk])) pk = i;
        const double P = std::fabs(y[pk]) + 1e-30, th = P * 1e-3;
        int first = pk, last = pk;
        for (int i = 0; i < pk; i++) if (std::fabs(y[i]) > th) { first = i; break; }
        for (int i = n - 1; i > pk; i--) if (std::fabs(y[i]) > th) { last = i; break; }
        double pre = 0, tot = 0; for (int i = 0; i < n; i++) { tot += y[i] * y[i]; if (i < pk - 1) pre += y[i] * y[i]; }
        r->pre_ms = 1000.0 * (pk - first) / fs; r->post_ms = 1000.0 * (last - pk) / fs;
        r->pre_db = std::max(-200.0, an_db(pre / tot));
        for (int i = 0; i < EQC_AN_IMP; i++) { int j = pk - EQC_AN_IMP / 2 + i; r->imp[i] = (float)(j >= 0 && j < n ? y[j] / (y[pk] >= 0 ? P : -P) : 0.0); }
    }
    // 8) J-test: portante a fs/4 (-3 dBFS) + il bit meno significativo che cambia a fs/192
    {
        const int kc = kAnN / 4;
        const int B = set.bits >= 24 ? 24 : set.bits >= 20 ? 20 : 16;
        const double lsb = std::ldexp(1.0, 1 - B), A = std::pow(10.0, -3.0 / 20);
        std::vector<double> x(L);
        for (int i = 0; i < L; i++) x[i] = A * std::sin(2 * M_PI * kc * (double)i / kAnN) + ((i / 96) % 2 ? 0.5 : -0.5) * lsb;
        auto p = an_power(R.run(x, kAnN));
        const double car = an_lobe(p, kc);
        const int span = (int)std::lround(2000.0 * kAnN / fs);
        double spur = 0; std::vector<double> lv;
        for (int k = kc - span; k <= kc + span; k++) if (std::abs(k - kc) > 6) { spur = std::max(spur, an_lobe(p, k, 0)); lv.push_back(p[k]); }
        std::sort(lv.begin(), lv.end());
        r->jt_spur_db = std::max(-200.0, an_db(spur / car));
        r->jt_floor_db = lv.empty() ? -200 : std::max(-200.0, an_db(lv[lv.size() / 2] / car));
        // una riga laterale di ampiezza s (rispetto alla portante) = jitter sinusoidale di picco s / (pi f0)
        const double s = std::sqrt(spur / car);
        r->jt_ps = 1e12 * s / (M_PI * fs / 4) / std::sqrt(2.0);
        for (int i = 0; i < EQC_AN_JT; i++) {
            const int k0 = kc - span + (2 * span * i) / EQC_AN_JT, k1 = kc - span + (2 * span * (i + 1)) / EQC_AN_JT;
            double m = 0; for (int k = k0; k <= std::max(k0, k1 - 1); k++) m = std::max(m, p[k]);
            r->jt[i] = (float)std::max(-200.0, an_db(m / car));
        }
    }
    return 1;
}

// ---------------------------------------------------------------------------------------------
// 0.21.0 DAC famosi. Architettura e numeri da misure pubblicate; dove manca la divisione fra armoniche pari e dispari e' una stima.
// Il filtro e' quello del nostro DAC virtuale piu' vicino al tipo dichiarato o misurato, non il filtro originale.
int eqc_dac_models(const eqc_dac_model **list) {
#define M(flt, conv, amt, shp, dth, bit, af, osr, H2, H3, NDB, JIT) {1, 0, flt, conv, amt, 1, shp, dth, bit, 0, af, 0, osr, H2, H3, NDB, JIT}
    static const eqc_dac_model m[] = {
        {"Philips CD100 / CD104 (TDA1540, 14 bit)", "I primi Philips: 14 bit con sovracampionamento ×4 e noise shaping, filtro analogico dolce.",
         "Hi-Fi News (Beogram CD X con la stessa scheda del CD104; Meridian MCD su base CD100)", M(0, 1, 0, 1, 0, 14, 1, 4, 0.0016, 0.0015, -104, 430), 0.0022, 104},
        {"Philips CD960 (TDA1541A, 16 bit)", "Il multibit classico: 16 bit, filtro SAA7220 ×4. Pulito in alto, meno preciso nei suoni debolissimi.",
         "Hi-Fi News, prova del CD960", M(0, 1, 0.25, 0, 0, 16, 1, 4, 0.0002, 0.0002, -109.9, 160), 0.00039, 109.9},
        {"Philips CD380 (TDA1543, economico)", "Il fratello economico del 1541: più distorsione e molto più jitter.",
         "Hi-Fi News, prova del CD380", M(0, 1, 1, 0, 0, 16, 1, 4, 0.0045, 0.0030, -99, 1450), 0.0055, 99},
        {"Sony CDP-101 (1982)", "Il primo lettore CD: 16 bit, niente sovracampionamento, filtro analogico ripidissimo (qui: fase minima).",
         "Dati del costruttore", M(4, 1, 1, 0, 0, 16, 0, 2, 0.0025, 0.0030, -95, 400), 0.004, 95},
        {"Denafrips Ares II / Pontus II (R2R, NOS)", "Scala di resistenze senza sovracampionamento: alti che calano appena, nessuna eco del filtro.",
         "Architettura dal costruttore; distorsione e rumore sono una stima", M(6, 1, 0.25, 0, 0, 24, 1, 0, 0.0020, 0.0010, -115, 20), 0, 0},
        {"Denafrips Terminator Plus (R2R, NOS)", "Come sopra, con molto meno rumore.",
         "GoldenSound (rumore); distorsione stimata", M(6, 1, 0, 0, 0, 24, 1, 0, 0.0008, 0.0005, -123, 5), 0, 123},
        {"Holo Audio May (R2R, NOS)", "R2R con seconda scala di compensazione: suono NOS con numeri da primato.",
         "Dati del costruttore; prova Stereophile", M(6, 1, 0, 0, 0, 24, 1, 0, 0.00012, 0.00010, -130, 2), 0.00017, 130},
        {"MSB Discrete DAC (R2R)", "R2R con filtro digitale molto lungo a fase lineare e jitter bassissimo.",
         "Hi-Fi News, prova del Discrete DAC", M(2, 1, 0, 0, 0, 24, 0, 8, 0.0011, 0.0009, -114.1, 6), 0.0014, 114.1},
        {"Chord DAVE", "FPGA con filtro WTA lunghissimo (164.000 coefficienti; qui 8192) e noise shaping spinto. Quasi solo 3ª armonica, a −120 dB.",
         "Stereophile (armoniche); costruttore (rumore)", M(2, 2, 0, 5, 0, 24, 0, 16, 0.00001, 0.0001, -127.5, 0), 0.0001, 127.5},
        {"Chord Hugo 2", "Stessa idea del DAVE con filtro più corto (49.152 coefficienti; qui 8192).",
         "Hi-Fi News, prova dell'Hugo 2", M(2, 2, 0, 5, 0, 24, 0, 16, 0.00010, 0.00005, -116.1, 0), 0, 116.1},
        {"Chord Mojo 2", "Il piccolo Chord: filtro ancora più corto (qui 2048), quasi solo 2ª armonica.",
         "Headphones.com (THD+N); Hi-Fi News (rumore)", M(1, 2, 0, 3, 0, 24, 0, 16, 0.00010, 0.00002, -114, 0), 0, 114},
        {"McIntosh DS200", "Filtro lungo a fase minima: niente eco prima dei colpi. 2ª armonica a −110 dB, 3ª a −120.",
         "Stereophile (armoniche e filtro); rumore stimato dalla risoluzione di 19 bit", M(4, 2, 0, 3, 0, 24, 2, 8, 0.0003, 0.0001, -114, 100), 0.0003, 0},
        {"PS Audio DirectStream MK2", "Tutto convertito in DSD su FPGA, uscita a trasformatore: più armoniche di tutti i moderni, alti appena giù.",
         "Hi-Fi News, prova del DirectStream DAC 2; rumore stimato", M(0, 2, 0, 3, 0, 24, 1, 16, 0.0250, 0.0125, -105, 50), 0.028, 0},
        {"HiFi Rose RD160 (AKM)", "Chip AK4499 in due pezzi: rumore bassissimo, un filo di armoniche a fondo scala.",
         "Hi-Fi News, prova dell'RD160", M(0, 2, 0, 3, 0, 24, 2, 16, 0.0022, 0.0012, -120.3, 10), 0.0025, 120.3},
        {"Eversolo DMP-A8 (AKM)", "Delta-sigma moderno: praticamente trasparente.",
         "Hi-Fi News, prova del DMP-A8", M(0, 2, 0, 3, 0, 24, 2, 16, 0.00002, 0.00002, -115.8, 10), 0.00003, 115.8},
        {"Topping D90SE (ESS)", "Uno dei più puliti mai misurati: distorsione sotto −130 dB.",
         "Archimago, misure del D90SE", M(0, 2, 0, 3, 0, 24, 2, 16, 0.00002, 0.00002, -122, 5), 0, 122},
        {"Geshelli J2 (AKM)", "Artigianale americano, pulito e semplice.",
         "Dati del costruttore; divisione delle armoniche stimata", M(0, 2, 0, 3, 0, 24, 2, 8, 0.00020, 0.00015, -121, 10), 0, 121},
        {"dCS Bartók APEX (Ring DAC)", "Convertitore ad anello: gli errori si trasformano in rumore invece che in distorsione.",
         "Hi-Fi News, prova del Bartók APEX", M(1, 3, 0, 5, 0, 24, 2, 16, 0.00004, 0.00003, -117.5, 7), 0.00005, 117.5},
        {"iFi nano iDSD Black Label (Burr-Brown)", "Il tuo piccolo iFi: chip Burr-Brown, filtro a fase minima.",
         "Dati del costruttore (limiti massimi, non valori tipici)", M(4, 2, 0, 3, 0, 24, 1, 8, 0.0040, 0.0025, -109, 50), 0.005, 109},
    };
#undef M
    if (list) *list = m;
    return (int)(sizeof m / sizeof m[0]);
}
