// Timbro (0.14.0): Colore, Attacco e Aria del Miglioratore di DACsim, rifatti in tempo reale (filtri causali).
// Colore: seconda armonica, banda per banda (8 mezze ottave 150-2400 Hz), a livello costante rispetto al suono.
// Attacco: dove un colpo parte, la parte sopra ~1,2 kHz sale per pochi millisecondi ("legno contro legno").
// Aria: seconda armonica della banda 3,5-9 kHz portata sopra 7,5 kHz (brillantezza rigenerata, niente velo).
// Quantita' 0..4 (1 = circa -38 dB di armoniche, come una buona valvola). Tutto 0 = suono identico.
#ifndef EQC_TIMBRE_H
#define EQC_TIMBRE_H
#include <atomic>
#include <cmath>
#include <cstring>
#include <algorithm>

namespace eqtim {

struct C { double b0, b1, b2, a1, a2; };
inline C rbj(int type, double fs, double f0, double q) {   // 0 passa-banda (0 dB al centro), 1 passa-alto, 2 passa-basso
    f0 = std::min(f0, 0.45 * fs);
    double w = 2 * M_PI * f0 / fs, cw = std::cos(w), al = std::sin(w) / (2 * q), a0 = 1 + al, b0, b1, b2;
    if (type == 0) { b0 = al; b1 = 0; b2 = -al; }
    else if (type == 3) { b0 = 1 - al; b1 = -2 * cw; b2 = 1 + al; }   // passa-tutto
    else if (type == 1) { b0 = (1 + cw) / 2; b1 = -(1 + cw); b2 = (1 + cw) / 2; }
    else { b0 = (1 - cw) / 2; b1 = 1 - cw; b2 = (1 - cw) / 2; }
    return {b0 / a0, b1 / a0, b2 / a0, -2 * cw / a0, (1 - al) / a0};
}
inline double run(const C &c, double *z, double x) {
    double y = c.b0 * x + z[0];
    z[0] = c.b1 * x - c.a1 * y + z[1];
    z[1] = c.b2 * x - c.a2 * y;
    return y;
}
inline double pole(double fs, double s) { return 1.0 - std::exp(-1.0 / (s * fs)); }

const int NB = 8;
struct Cfg {
    double col, att, air, sce;       // obiettivi 0..4 (0 = spento)
    C hp[NB + 1], lp[NB + 1], ap[NB + 1];   // Colore: incroci Linkwitz-Riley a 150..2400 Hz (mezze ottave)
    C chp, clp;
    double kCol;
    C ahp[2];                        // Attacco: passa-alto 1,2 kHz (4o ordine)
    double kv, kl, kg, ks;
    C rhp[2], rlp[2], ohp[2], olp;   // Aria
    double kAirE, fade;
    C shp, rhp2;                     // Scena: alti del laterale (da 800 Hz), riflessioni senza bassi (da 300 Hz)
    int d1, d2;                      // ritardi delle due riflessioni (11 e 17 ms)
};
const int kDly = 8192;

inline Cfg *make(double fs, int on, double col, double att, double air, double sce) {
    Cfg *c = new Cfg();
    auto cl = [](double v) { return std::max(0.0, std::min(4.0, v)); };
    c->col = on ? cl(col) : 0; c->att = on ? cl(att) : 0; c->air = on ? cl(air) : 0; c->sce = on ? cl(sce) : 0;
    c->shp = rbj(1, fs, 800, 0.7071); c->rhp2 = rbj(1, fs, 300, 0.7071);
    c->d1 = std::min(kDly - 1, (int)(0.011 * fs)); c->d2 = std::min(kDly - 1, (int)(0.017 * fs));
    // ogni banda: passa-alto e passa-basso Linkwitz-Riley ai suoi bordi, piu' il passa-tutto di tutti gli altri incroci:
    // cosi' tutte le bande hanno la stessa fase e le armoniche di bande vicine si sommano invece di cancellarsi
    for (int j = 0; j <= NB; j++) {
        double f = 150.0 * std::pow(2.0, j / 2.0);
        c->hp[j] = rbj(1, fs, f, 0.7071); c->lp[j] = rbj(2, fs, f, 0.7071); c->ap[j] = rbj(3, fs, f, 0.7071);
    }
    c->chp = rbj(1, fs, 250, 0.7071); c->clp = rbj(2, fs, 7000, 0.7071);
    c->kCol = pole(fs, 0.040);
    c->ahp[0] = rbj(1, fs, 1200, 0.5412); c->ahp[1] = rbj(1, fs, 1200, 1.3066);
    c->kv = pole(fs, 0.002); c->kl = pole(fs, 0.040); c->kg = pole(fs, 0.0006);
    c->rhp[0] = rbj(1, fs, 3500, 0.7071); c->rhp[1] = c->rhp[0];
    c->rlp[0] = rbj(2, fs, 9000, 0.7071); c->rlp[1] = c->rlp[0];
    c->ohp[0] = rbj(1, fs, 7500, 0.5412); c->ohp[1] = rbj(1, fs, 7500, 1.3066);
    c->olp = rbj(2, fs, std::min(19000.0, 0.43 * fs), 0.7071);
    c->kAirE = pole(fs, 0.010);
    c->fade = pole(fs, 0.020);
    return c;
}

struct State {
    double zin[2][NB][NB + 3][2], zout[2][4][2], ecol[2][NB];
    double za[2][2][2], ev1, ev2, el, ems, gs;
    double zr[2][4][2], zo[2][3][2], eair[2];
    double col, att, air, sce;       // quantita' attuali (scivolano verso gli obiettivi)
    double zs[2][2], zrf[2][2];
    float dl[2][kDly]; int di;
    void clear() { std::memset(this, 0, sizeof(*this)); gs = 1; }
};

struct Timbre {
    Cfg *cur = nullptr;
    std::atomic<Cfg *> pending{nullptr}, retired{nullptr};
    State st;
    Timbre() { st.clear(); }
    ~Timbre() { delete cur; delete pending.load(); delete retired.load(); }
    void publish(Cfg *c) { delete retired.exchange(nullptr, std::memory_order_acq_rel); delete pending.exchange(c, std::memory_order_acq_rel); }
    void collect() { delete retired.exchange(nullptr, std::memory_order_acq_rel); }

    void tick(double *xs) {
        if (pending.load(std::memory_order_acquire) && !retired.load(std::memory_order_acquire)) {
            Cfg *nx = pending.exchange(nullptr, std::memory_order_acq_rel);
            if (nx) { retired.store(cur, std::memory_order_release); cur = nx; }
        }
        if (!cur) return;
        const Cfg &c = *cur;
        State &s = st;
        if (c.col == 0 && c.att == 0 && c.air == 0 && c.sce == 0 && s.col < 1e-4 && s.att < 1e-4 && s.air < 1e-4 && s.sce < 1e-4) {
            if (s.col != 0 || s.att != 0 || s.air != 0 || s.sce != 0) s.clear();   // fermo: si riparte puliti
            return;
        }
        s.col += (c.col - s.col) * c.fade; s.att += (c.att - s.att) * c.fade; s.air += (c.air - s.air) * c.fade; s.sce += (c.sce - s.sce) * c.fade;
        const double inL = xs[0], inR = xs[1];
        double add[2] = {0, 0};
        if (s.col > 1e-4) {
            const double k = 0.0042 * s.col;   // 0.16.1 tarato: forza 1 = -48 dB (prima -38: troppo sporco)
            for (int ch = 0; ch < 2; ch++) {
                double sum = 0;
                for (int b = 0; b < NB; b++) {
                    double *z = &s.zin[ch][b][0][0];
                    double v = run(c.hp[b], z, xs[ch]); v = run(c.hp[b], z + 2, v);
                    v = run(c.lp[b + 1], z + 4, v); v = run(c.lp[b + 1], z + 6, v);
                    int m = 8;
                    for (int j = 0; j <= NB; j++) if (j != b && j != b + 1) { v = run(c.ap[j], z + m, v); m += 2; }
                    double &e = s.ecol[ch][b];
                    e += (v * v - e) * c.kCol;
                    double en = std::sqrt(e + 1e-12), q = std::min(std::fabs(v), 3.0 * en);
                    sum += q * q / en;   // seconda armonica (e continua, che il filtro d'uscita toglie)
                }
                double h = k * sum;
                h = run(c.chp, s.zout[ch][0], h); h = run(c.chp, s.zout[ch][1], h); h = run(c.clp, s.zout[ch][2], h);
                add[ch] += h;
            }
        }
        if (s.air > 1e-4) {
            const double k = 0.02 * s.air;   // 0.16.1 un terzo di prima
            for (int ch = 0; ch < 2; ch++) {
                double v = xs[ch];
                v = run(c.rhp[0], s.zr[ch][0], v); v = run(c.rhp[1], s.zr[ch][1], v);
                v = run(c.rlp[0], s.zr[ch][2], v); v = run(c.rlp[1], s.zr[ch][3], v);
                double &e = s.eair[ch];
                e += (v * v - e) * c.kAirE;
                double en = std::sqrt(e + 1e-12), q = std::min(std::fabs(v), 3.0 * en);
                double h = k * q * q / en;
                h = run(c.ohp[0], s.zo[ch][0], h); h = run(c.ohp[1], s.zo[ch][1], h); h = run(c.olp, s.zo[ch][2], h);
                add[ch] += h;
            }
        }
        if (s.att > 1e-4) {
            double h[2];
            for (int ch = 0; ch < 2; ch++) h[ch] = run(c.ahp[1], s.za[ch][1], run(c.ahp[0], s.za[ch][0], xs[ch]));
            const double p = 0.5 * (h[0] * h[0] + h[1] * h[1]);
            s.ev1 += (p - s.ev1) * c.kv; s.ev2 += (s.ev1 - s.ev2) * c.kv;
            s.el += (p - s.el) * c.kl; s.ems += (p - s.ems) * c.ks;
            const double soglia = 0.05 * std::sqrt(s.ems) + 1e-9;
            double r = std::max(1.0, std::min(3.0, std::sqrt(s.ev2) / (std::sqrt(s.el) + soglia)));
            double g = std::min(2.0, std::pow(r, 0.35 * s.att));   // al massimo +6 dB: il limitatore non deve schiacciare i colpi
            s.gs += (g - s.gs) * c.kg;
            const double gx = std::max(1.0, s.gs) - 1.0;
            for (int ch = 0; ch < 2; ch++) add[ch] += h[ch] * gx;
        }
        for (int ch = 0; ch < 2; ch++) xs[ch] += add[ch];
        // SCENA: il laterale (L-R) sale sugli alti, piu' due riflessioni brevi incrociate e senza bassi (profondita')
        s.dl[0][s.di] = (float)inL; s.dl[1][s.di] = (float)inR;
        if (s.sce > 1e-4) {
            const double M = 0.5 * (xs[0] + xs[1]);
            double S = 0.5 * (xs[0] - xs[1]);
            S += 0.22 * s.sce * run(c.shp, s.zs[0], run(c.shp, s.zs[1], S));    // scena 1 = circa +2 dB sul laterale alto
            const double rL = s.dl[1][(s.di - c.d1 + kDly) & (kDly - 1)], rR = s.dl[0][(s.di - c.d2 + kDly) & (kDly - 1)];
            const double a = 0.06 * s.sce;                                      // scena 1 = riflessioni a circa -24 dB
            xs[0] = M + S + a * run(c.rhp2, s.zrf[0], rL);
            xs[1] = M - S - a * run(c.rhp2, s.zrf[1], rR);
        }
        s.di = (s.di + 1) & (kDly - 1);
    }
};

}  // namespace eqtim
#endif
