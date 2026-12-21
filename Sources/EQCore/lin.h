// EQ a fase lineare ("Preciso"): FIR simmetrico calcolato dalla stessa curva dei filtri,
// eseguito con convoluzione partizionata (blocchi di 256, FFT 512). Memoria preparata nel thread interfaccia.
// Un nuovo kernel entra con una dissolvenza di un blocco (stesso ingresso, due uscite): niente click.
#pragma once
#include "conv.h"
#include <vector>
#include <cmath>

namespace eqlin {
using eqconv::cpx;
using eqconv::B;
using eqconv::N;
using eqconv::NB;
const int kMaxP = 256;   // fino a 65536 coefficienti

struct Kernel {
    int P = 0, taps = 0;
    std::vector<cpx> H;   // [2][P][NB]
};

// numero di coefficienti per la frequenza: ~0,34 s di finestra (risoluzione nei bassi), max 65536
inline int taps_for(double fs) {
    int t = 4096; while (t < fs * 0.34 && t < 65536) t <<= 1;
    return t;
}

struct Engine {
    std::vector<cpx> fdl;   // [2][kMaxP][NB]
    int fpos = 0, pos = 0;
    double prev[2][B] = {}, inb[2][B] = {}, outb[2][B] = {};
    cpx X[N], Y[N], Y2[N];
    const eqconv::FFT *fft = nullptr;
    const Kernel *k = nullptr, *old = nullptr;   // old: si usa per un blocco nella dissolvenza

    void init(const eqconv::FFT *f) { fft = f; fdl.assign((size_t)2 * kMaxP * NB, cpx(0, 0)); }
    void clear() {
        std::fill(fdl.begin(), fdl.end(), cpx(0, 0));
        std::memset(prev, 0, sizeof(prev)); std::memset(inb, 0, sizeof(inb)); std::memset(outb, 0, sizeof(outb));
        fpos = pos = 0; old = nullptr;
    }
    inline void tick(double xl, double xr, double &yl, double &yr) {
        yl = outb[0][pos]; yr = outb[1][pos];
        inb[0][pos] = xl; inb[1][pos] = xr;
        if (++pos == B) { pos = 0; block(); }
    }
    void accum(const Kernel *kk, int ch, cpx *out) {
        double yr[NB] = {}, yi[NB] = {};
        const cpx *h = &kk->H[(size_t)ch * kk->P * NB];
        for (int j = 0; j < kk->P; j++) {
            int idx = fpos - j; if (idx < 0) idx += kMaxP;
            const double *x = reinterpret_cast<const double *>(&fdl[((size_t)ch * kMaxP + idx) * NB]);
            const double *hk = reinterpret_cast<const double *>(h + (size_t)j * NB);
            for (int b = 0; b < NB; b++) {
                double ar = x[2 * b], ai = x[2 * b + 1], br = hk[2 * b], bi = hk[2 * b + 1];
                yr[b] += ar * br - ai * bi; yi[b] += ar * bi + ai * br;
            }
        }
        for (int b = 0; b < NB; b++) out[b] = cpx(yr[b], yi[b]);
        for (int b = 1; b < B; b++) out[N - b] = std::conj(out[b]);
        fft->run(out, true);
    }
    void block() {
        for (int ch = 0; ch < 2; ch++) {
            for (int i = 0; i < B; i++) { X[i] = cpx(prev[ch][i], 0); X[B + i] = cpx(inb[ch][i], 0); prev[ch][i] = inb[ch][i]; }
            fft->run(X, false);
            cpx *slot = &fdl[((size_t)ch * kMaxP + fpos) * NB];
            for (int j = 0; j < NB; j++) slot[j] = X[j];
            if (!k) { for (int i = 0; i < B; i++) outb[ch][i] = 0; continue; }
            accum(k, ch, Y);
            if (old) {
                accum(old, ch, Y2);
                for (int i = 0; i < B; i++) {
                    double a = (i + 0.5) / B, w = 0.5 - 0.5 * std::cos(M_PI * a);
                    outb[ch][i] = Y2[B + i].real() * (1 - w) + Y[B + i].real() * w;
                }
            } else for (int i = 0; i < B; i++) outb[ch][i] = Y[B + i].real();
        }
        old = nullptr;
        if (++fpos == kMaxP) fpos = 0;
    }
};

// Valuta |H| di una cascata di biquad su nb punti 0..pi (w_k = pi*k/(nb-1)).
// coef: [b0 b1 b2 a1 a2] per stadio.
inline void cascade_mag(const double (*coef)[5], int n, int nb, std::vector<double> &mag) {
    mag.assign(nb, 1.0);
    std::vector<double> c1(nb), s1(nb), c2(nb), s2(nb);
    for (int k = 0; k < nb; k++) { double w = M_PI * k / (nb - 1); c1[k] = std::cos(w); s1[k] = std::sin(w); c2[k] = std::cos(2 * w); s2[k] = std::sin(2 * w); }
    for (int i = 0; i < n; i++) {
        const double *c = coef[i];
        for (int k = 0; k < nb; k++) {
            double nr = c[0] + c[1] * c1[k] + c[2] * c2[k], ni = -(c[1] * s1[k] + c[2] * s2[k]);
            double dr = 1 + c[3] * c1[k] + c[4] * c2[k], di = -(c[3] * s1[k] + c[4] * s2[k]);
            mag[k] *= std::sqrt((nr * nr + ni * ni) / (dr * dr + di * di + 1e-300));
        }
    }
}

// Costruisce il kernel (thread interfaccia). mag0/mag1: |H| per canale su taps*2+1 punti (0..pi);
// nullptr = solo ritardo (canale che non si equalizza, es. i lati in Mid/Side).
inline Kernel *make(const eqconv::FFT &fft512, int taps, const std::vector<double> *mag0, const std::vector<double> *mag1) {
    Kernel *kk = new Kernel();
    kk->taps = taps; kk->P = taps / B;
    kk->H.assign((size_t)2 * kk->P * NB, cpx(0, 0));
    const int M = taps * 4;   // griglia fitta: poca sovrapposizione nel tempo
    eqconv::FFT big; big.init(M);
    std::vector<cpx> t(M);
    std::vector<double> h(taps);
    std::vector<cpx> a(N);
    for (int ch = 0; ch < 2; ch++) {
        const std::vector<double> *mg = ch ? mag1 : mag0;
        if (mg) {
            int nb = (int)mg->size();   // = M/2+1
            for (int k = 0; k < M; k++) {
                int kk2 = k <= M / 2 ? k : M - k;
                double v = kk2 < nb ? (*mg)[kk2] : 1.0;
                t[k] = cpx(v, 0);
            }
            big.run(t.data(), true);   // risposta a fase zero, centrata in 0
            for (int n = 0; n < taps; n++) {
                int src = n - taps / 2; if (src < 0) src += M;
                double win = 0.5 - 0.5 * std::cos(2 * M_PI * n / taps);   // Hann, centro esatto in taps/2
                h[n] = t[src].real() * win;
            }
        } else {
            std::fill(h.begin(), h.end(), 0.0); h[taps / 2] = 1.0;
        }
        for (int p = 0; p < kk->P; p++) {
            for (int i = 0; i < N; i++) a[i] = i < B ? cpx(h[p * B + i], 0) : cpx(0, 0);
            fft512.run(a.data(), false);
            for (int j = 0; j < NB; j++) kk->H[((size_t)ch * kk->P + p) * NB + j] = a[j];
        }
    }
    return kk;
}

}  // namespace eqlin
