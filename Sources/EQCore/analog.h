// 0.15.0 Analogico: generatore di armoniche (Cebysev), toni Baxandall, equalizzatore stile Pultec, nastro magnetico.
// Tutto prima del limitatore, solo sul ramo con EQPec. Thread audio: niente lock ne' allocazioni.
#ifndef EQC_ANALOG_H
#define EQC_ANALOG_H
#include <atomic>
#include <cmath>
#include <cstring>
#include <algorithm>
#include "timbre.h"   // biquad rbj / run

namespace eqana {
using eqtim::C; using eqtim::rbj; using eqtim::run;

inline C shelf(int high, double fs, double f0, double gdb, double q) {   // RBJ shelf con Q
    f0 = std::min(f0, 0.45 * fs);
    double A = std::pow(10.0, gdb / 40.0), w = 2 * M_PI * f0 / fs, cw = std::cos(w), sw = std::sin(w), al = sw / (2 * q), sA = 2 * std::sqrt(A) * al;
    double b0, b1, b2, a0, a1, a2;
    if (!high) { b0 = A * ((A + 1) - (A - 1) * cw + sA); b1 = 2 * A * ((A - 1) - (A + 1) * cw); b2 = A * ((A + 1) - (A - 1) * cw - sA);
                 a0 = (A + 1) + (A - 1) * cw + sA; a1 = -2 * ((A - 1) + (A + 1) * cw); a2 = (A + 1) + (A - 1) * cw - sA; }
    else       { b0 = A * ((A + 1) + (A - 1) * cw + sA); b1 = -2 * A * ((A - 1) + (A + 1) * cw); b2 = A * ((A + 1) + (A - 1) * cw - sA);
                 a0 = (A + 1) - (A - 1) * cw + sA; a1 = 2 * ((A - 1) - (A + 1) * cw); a2 = (A + 1) - (A - 1) * cw - sA; }
    return {b0 / a0, b1 / a0, b2 / a0, a1 / a0, a2 / a0};
}
inline C peak(double fs, double f0, double gdb, double q) {
    f0 = std::min(f0, 0.45 * fs);
    double A = std::pow(10.0, gdb / 40.0), w = 2 * M_PI * f0 / fs, cw = std::cos(w), al = std::sin(w) / (2 * q);
    double a0 = 1 + al / A;
    return {(1 + al * A) / a0, -2 * cw / a0, (1 - al * A) / a0, -2 * cw / a0, (1 - al / A) / a0};
}

const int NH = 3;          // bande del generatore: bassi, medi, alti
const int NF = 14;         // biquad massimi della catena EQ (Palette 6 + Pultec 4 + Baxandall 2)

struct Cfg {
    // armoniche
    int hOn, hBand[NH], hMax[NH];
    double hc[NH][10];      // coefficienti di T_n, n = 0..9
    C lp250, hp250, ap250, lp2500, hp2500, ap2500, hpDc;
    double kEnv;
    // catena EQ analogica
    int nf; C f[NF];
    double tube;            // un filo di seconda armonica (Pultec a valvole)
    // nastro
    int tOn; double tk; C pre, de, bump, hf;
    double fade;
};

inline double clamp(double v, double a, double b) { return std::max(a, std::min(b, v)); }

// type 0 spento, 1 pari, 2 dispari, 3 miste; amount 0..4 (2 = 1% sulla prima armonica); decay dB per ordine; band 0 tutto, 1 bassi, 2 medi, 3 alti
inline Cfg *make(double fs, int on, int type, int order, double amount, double decay, int band,
                 double baxB, double baxT, int pLf, double pLb, double pLa, int pHf, double pHb, double pHbw, int pAf, double pHa,
                 int tOn, double drive, int speed, const double *pal = nullptr) {
    Cfg *c = new Cfg();
    std::memset(c, 0, sizeof(*c));
    c->fade = 1.0 - std::exp(-1.0 / (0.020 * fs));
    // --- armoniche ---
    order = (int)clamp(order, 2, 9);
    c->hOn = on && type > 0 && amount > 0;
    if (c->hOn) {
        const double edgeHi[NH] = {350.0, 3500.0, 9000.0};          // dove la banda e' ormai bassa: limite per non ripiegare oltre Nyquist
        for (int b = 0; b < NH; b++) {
            c->hBand[b] = band == 0 || band == b + 1;
            c->hMax[b] = std::min(order, (int)std::floor(0.45 * fs / edgeHi[b]));
            const int first = type == 2 ? 3 : 2;
            const double L0 = -52.0 + 6.0 * clamp(amount, 0, 4);    // livello della prima armonica (dB sotto il suono)
            for (int n = 2; n <= 9; n++) {
                bool ok = n <= c->hMax[b] && (type == 3 || (type == 1 && n % 2 == 0) || (type == 2 && n % 2 == 1));
                c->hc[b][n] = ok ? std::pow(10.0, (L0 - clamp(decay, 0, 12) * (n - first)) / 20.0) : 0.0;
            }
        }
        c->lp250 = rbj(2, fs, 250, 0.7071); c->hp250 = rbj(1, fs, 250, 0.7071); c->ap250 = rbj(3, fs, 250, 0.7071);
        c->lp2500 = rbj(2, fs, 2500, 0.7071); c->hp2500 = rbj(1, fs, 2500, 0.7071); c->ap2500 = rbj(3, fs, 2500, 0.7071);
        c->hpDc = rbj(1, fs, 20, 0.7071);
        c->kEnv = 1.0 - std::exp(-1.0 / (0.030 * fs));
    }
    // --- Pultec ---
    if (on) {
        const double lf[4] = {20, 30, 60, 100}, hf[7] = {3000, 4000, 5000, 8000, 10000, 12000, 16000}, af[3] = {5000, 10000, 20000};
        pLb = clamp(pLb, 0, 10); pLa = clamp(pLa, 0, 10); pHb = clamp(pHb, 0, 10); pHa = clamp(pHa, 0, 10); pHbw = clamp(pHbw, 0, 10);
        const double fL = lf[(int)clamp(pLf, 0, 3)];
        if (pLb > 0) c->f[c->nf++] = shelf(0, fs, fL, 1.35 * pLb, 0.5);                       // bassi in piu' (fino a +13,5 dB)
        if (pLa > 0) c->f[c->nf++] = peak(fs, fL * 3.0, -1.0 * pLa, 0.7);                     // e in meno subito sopra: la "gobba" e la conca del Pultec
        if (pHb > 0) c->f[c->nf++] = peak(fs, hf[(int)clamp(pHf, 0, 6)], 1.8 * pHb, 2.5 - 0.22 * pHbw);
        if (pHa > 0) c->f[c->nf++] = shelf(1, fs, af[(int)clamp(pAf, 0, 2)], -2.0 * pHa, 0.7071);
        c->tube = 0.0;   // 0.16.1 niente valvola: il Pultec resta solo equalizzatore (nessuna distorsione inutile)
        // --- Palette (0.16.0): sei controlli larghissimi e musicali, nello stile del Cello Audio Palette.
        //     Piu' escursione agli estremi, poca nei medi: si corregge il disco, non si equalizza. ---
        if (pal) {
            const double pf[6] = {22, 120, 500, 2500, 6000, 18000}, pq[6] = {0.5, 0.55, 0.6, 0.6, 0.55, 0.5}, pr[6] = {12, 9, 6, 6, 9, 12};
            for (int k = 0; k < 6; k++) {
                const double g = clamp(pal[k], -pr[k], pr[k]);
                if (std::fabs(g) < 0.05) continue;
                c->f[c->nf++] = k == 0 ? shelf(0, fs, pf[k] * 2.5, g, pq[k]) : k == 5 ? shelf(1, fs, pf[k] * 0.6, g, pq[k]) : peak(fs, pf[k], g, pq[k]);
            }
        }
        // --- Baxandall: scaffali larghi e dolci, come i toni di un preamplificatore ---
        if (std::fabs(baxB) > 0.05) c->f[c->nf++] = shelf(0, fs, 250, clamp(baxB, -12, 12), 0.5);
        if (std::fabs(baxT) > 0.05) c->f[c->nf++] = shelf(1, fs, 3500, clamp(baxT, -12, 12), 0.5);
    }
    // --- nastro ---
    c->tOn = on && tOn;
    if (c->tOn) {
        const bool fast = speed == 1;                                                            // 0 = 15 ips, 1 = 30 ips
        c->tk = 0.15 + 0.22 * clamp(drive, 0, 4);                                                // saturazione: a 4 circa 1-2% su musica forte
        c->pre = shelf(1, fs, 3000, 6, 0.7071); c->de = shelf(1, fs, 3000, -6, 0.7071);          // gli alti saturano prima, come sul nastro vero
        c->bump = peak(fs, fast ? 100 : 50, fast ? 1.0 : 1.5, 1.2);                               // "head bump" sui bassi
        c->hf = shelf(1, fs, fast ? 16000 : 10000, fast ? -0.8 : -1.5, 0.7071);                   // alti appena arrotondati
    }
    return c;
}

// Cebysev: T_n(u) per un seno di ampiezza 1 da' esattamente la n-esima armonica
inline double cheb(const double *k, int nmax, double u) {
    double t0 = 1, t1 = u, s = 0;
    for (int n = 2; n <= nmax; n++) { double t2 = 2 * u * t1 - t0; s += k[n] * t2; t0 = t1; t1 = t2; }
    return s;
}

struct State {
    double zs[2][NH][5][2], env[2][NH], zdc[2][NH][2];
    double zf[2][NF][2], zt[2][4][2];
    double mix;
    void clear() { std::memset(this, 0, sizeof(*this)); }
};

struct Analog {
    Cfg *cur = nullptr;
    std::atomic<Cfg *> pending{nullptr}, retired{nullptr};
    State st;
    Analog() { st.clear(); }
    ~Analog() { delete cur; delete pending.load(); delete retired.load(); }
    void publish(Cfg *c) { delete retired.exchange(nullptr, std::memory_order_acq_rel); delete pending.exchange(c, std::memory_order_acq_rel); }
    void collect() { delete retired.exchange(nullptr, std::memory_order_acq_rel); }

    void tick(double *xs) {
        if (pending.load(std::memory_order_acquire) && !retired.load(std::memory_order_acquire)) {
            Cfg *nx = pending.exchange(nullptr, std::memory_order_acq_rel);
            if (nx) {
                bool sameChain = cur && cur->nf == nx->nf;   // stessa catena: i filtri continuano, altrimenti si riparte puliti
                retired.store(cur, std::memory_order_release); cur = nx;
                if (!sameChain) std::memset(st.zf, 0, sizeof(st.zf));
            }
        }
        if (!cur) return;
        const Cfg &c = *cur;
        const bool active = c.hOn || c.nf > 0 || c.tOn;
        st.mix += ((active ? 1.0 : 0.0) - st.mix) * c.fade;
        if (!active && st.mix < 1e-4) { if (st.mix != 0) st.clear(); return; }
        for (int ch = 0; ch < 2; ch++) {
            const double x = xs[ch];
            double y = x;
            if (c.hOn) {   // armoniche, banda per banda (incroci Linkwitz-Riley con compensazione di fase)
                double (*z)[2] = st.zs[ch][0];
                double lo = run(c.lp250, z[0], run(c.lp250, z[1], x)); lo = run(c.ap2500, z[2], lo);
                double rest = run(c.hp250, z[3], run(c.hp250, z[4], x));
                double (*z2)[2] = st.zs[ch][1];
                double mid = run(c.lp2500, z2[0], run(c.lp2500, z2[1], rest));
                double hi = run(c.hp2500, z2[2], run(c.hp2500, z2[3], rest));
                const double bands[NH] = {lo, mid, hi};
                double add = 0;
                for (int b = 0; b < NH; b++) {
                    if (!c.hBand[b]) continue;
                    const double v = bands[b];
                    double &e = st.env[ch][b];
                    e += (v * v - e) * c.kEnv;
                    const double a = std::sqrt(2 * e) + 1e-9;               // ampiezza come seno
                    const double u = clamp(v / a, -1.0, 1.0);
                    add += run(c.hpDc, st.zdc[ch][b], a * cheb(c.hc[b], c.hMax[b], u));
                }
                y += add;
            }
            for (int i = 0; i < c.nf; i++) y = run(c.f[i], st.zf[ch][i], y);
            if (c.tube > 0) y += c.tube * y * y;
            if (c.tOn) {
                double t = run(c.pre, st.zt[ch][0], y);
                t = std::tanh(c.tk * t) / c.tk;
                t = run(c.de, st.zt[ch][1], t);
                t = run(c.bump, st.zt[ch][2], t);
                y = run(c.hf, st.zt[ch][3], t);
            }
            xs[ch] = x + (y - x) * st.mix;
        }
    }
};

}  // namespace eqana
#endif
