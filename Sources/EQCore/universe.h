// 0.43.0 Universo: l'onda gravitazionale di due corpi che cadono l'uno sull'altro.
// Caduta: equazioni post-newtoniane (TaylorT4, ordine 3,5, corpi che non ruotano su se' stessi). Fusione e vibrazione finale: modello semplice
// attaccato con continuita', con frequenza e smorzamento del buco nero finale presi dalle formule pubblicate (Berti, Cardoso, Will 2006).
// Non e' relativita' numerica: serve per ascoltare e capire, non per analizzare dati.
#pragma once
#include <algorithm>
#include <cmath>
#include <vector>
#include "include/eqcore.h"

namespace equni {
const double kSun = 4.925490947e-6;      // massa del Sole in secondi (GM/c^3)
const double kMpc = 1.02927125e14;       // un megaparsec in secondi luce

// dv/dt con v = velocita' orbitale / c; M in secondi
inline double dv(double v, double eta, double M) {
    const double pi = M_PI, g = 0.5772156649015329, x = v * v;
    const double a2 = -743.0 / 336 - 11.0 / 4 * eta, a3 = 4 * pi, a4 = 34103.0 / 18144 + 13661.0 / 2016 * eta + 59.0 / 18 * eta * eta;
    const double a5 = -pi * (4159.0 / 672 + 189.0 / 8 * eta);
    const double a6 = 16447322263.0 / 139708800 - 1712.0 / 105 * g + 16 * pi * pi / 3 - 856.0 / 105 * std::log(16 * x)
                    + (-56198689.0 / 217728 + 451 * pi * pi / 48) * eta + 541.0 / 896 * eta * eta - 5605.0 / 2592 * eta * eta * eta;
    const double a7 = pi * (-4415.0 / 4032 + 358675.0 / 6048 * eta + 91495.0 / 1512 * eta * eta);
    const double s = 1 + x * (a2 + v * (a3 + v * (a4 + v * (a5 + v * (a6 + v * a7)))));
    const double d = 32.0 / 5 * eta / M * std::pow(v, 9) * std::max(0.2, s);
    const double top = 0.012 / (6 * x * M), q = d / top;   // vicino alla fusione la formula corre troppo: nei calcoli completi M^2 domega/dt si ferma verso 0,012
    return d / std::sqrt(1 + q * q);
}

inline int make(const eqc_gw &g, double fs, float *out, int maxlen, eqc_gw_point *trk, int maxtrk, int *ntrk, eqc_gw_info *inf) {
    if (!(fs > 7999) || !(g.m1 > 0.5) || !(g.m2 > 0.5) || g.m1 > 500 || g.m2 > 500) return 0;
    const double z1 = 1 + std::max(0.0, g.z), Ms = g.m1 + g.m2, eta = g.m1 * g.m2 / (Ms * Ms), M = Ms * z1 * kSun;
    const bool ns = g.neutron != 0;
    const double wpk = 0.2733 + 0.2316 * eta + 0.4463 * eta * eta;                       // M*omega dell'onda al massimo
    double vEnd = std::cbrt(wpk / 2);
    if (ns) vEnd = std::min(vEnd, std::cbrt(M_PI * 1600.0 * M));                // le stelle si toccano verso 1600 Hz
    const double fPeak = vEnd * vEnd * vEnd / (M_PI * M);
    const double Mc = M * std::pow(eta, 0.6), T = std::max(1.0, std::min(60.0, g.max_seconds));
    double f0 = std::max(20.0, std::pow(5.0 / (256 * T), 0.375) / (M_PI * std::pow(Mc, 0.625)));
    f0 = std::min(f0, 0.25 * fPeak);
    // buco nero finale
    const double af = std::min(0.95, 2 * std::sqrt(3.0) * eta - 3.871 * eta * eta + 4.028 * eta * eta * eta);
    const double mf = 1 + (std::sqrt(8.0 / 9) - 1) * eta - 0.4333 * eta * eta - 0.4392 * eta * eta * eta;
    const double wrd = (1.5251 - 1.1568 * std::pow(1 - af, 0.1292)) / mf, Q = 0.7 + 1.4187 * std::pow(1 - af, -0.499);
    const double tau = ns ? 0.0012 : 2 * Q / wrd * M;
    const double mult = std::pow(2.0, std::max(0, std::min(3, g.octave)));
    const int sub = M < 5e-5 ? 4 : 1; const double h = 1 / fs / sub;
    double v = std::cbrt(M_PI * M * f0), ph = 0, wEnd = 0, slope = 0, aEnd = 0; long n = 0, nt = 0;
    const double cap = 0.35, vv = vEnd * vEnd, norm = vv * 0.75;
    const long lim = (long)(fs * 75), step = std::max(1L, std::lround(fs / 1000.0));
    auto put = [&](double a, double f, double sep) {
        if (out && n < maxlen) { double e = std::min(1.0, n / (0.03 * fs)); out[n] = (float)(cap * a * e * std::cos(2 * ph * mult)); }
        if (n % step == 0) { if (trk && nt < maxtrk) trk[nt] = {(float)f, (float)ph, (float)sep, (float)a}; nt++; }
        n++;
    };
    while (v < vEnd && n < lim) {
        const double r = v / vEnd;
        put(v * v * (1 - 0.25 * std::pow(r, 6)) / norm, v * v * v / (M_PI * M), 1 / (v * v));
        for (int s = 0; s < sub; s++) {
            const double k1 = dv(v, eta, M), k2 = dv(v + h / 2 * k1, eta, M), k3 = dv(v + h / 2 * k2, eta, M), k4 = dv(v + h * k3, eta, M);
            const double vm = v + h / 2 * k2, vn = v + h / 6 * (k1 + 2 * k2 + 2 * k3 + k4);
            ph += h / 6 * (v * v * v + 4 * vm * vm * vm + vn * vn * vn) / M; v = vn;
        }
    }
    if (n >= lim) return 0;
    const double tm = n / fs; wEnd = v * v * v / M; slope = 3 * v * v * dv(v, eta, M) / M; aEnd = 1;
    const double wr = ns ? wEnd : std::max(wEnd * 1.001, wrd / M / 2), Tr = std::max(1e-5, (wr - wEnd) / slope), sepE = 1 / (v * v);
    const long tail = (long)(fs * std::max(0.05, 10 * tau));
    for (long i = 0; i < tail; i++) {
        const double t = i / fs, w = wr - (wr - wEnd) * std::exp(-t / Tr);
        put(aEnd / std::cosh(t / tau), w / M_PI, sepE * std::exp(-t / (2 * tau)));
        ph += w / fs;
    }
    if (ntrk) *ntrk = (int)std::min<long>(nt, maxtrk);
    if (inf) {
        const double D = std::max(1e-3, g.dist_mpc) * kMpc;
        *inf = {n / fs, tm, f0, fPeak, ns ? 0 : wr / M_PI, ns ? 0 : tau * 1000, ns ? 0 : Ms * mf, ns ? 0 : af, ns ? 0 : Ms * (1 - mf),
                0.6308 * 6.3417 * eta * vv * 0.75 * M / D, v, ph / (2 * M_PI)};
    }
    return (int)n;
}
// da una serie a passo costante (es. dati veri) a un'altra frequenza, interpolando con una cubica: vale per segnali molto piu' lenti del passo
inline int resample(const float *x, int n, double fin, double fout, float *y, int maxlen) {
    if (!x || n < 4 || fin <= 0 || fout <= 0) return 0;
    int m = (int)std::floor((n - 1) / fin * fout) + 1; if (y) m = std::min(m, maxlen);
    if (y) for (int i = 0; i < m; i++) {
        const double p = i * fin / fout; const int k = (int)p; const double u = p - k;
        auto at = [&](int j) { return (double)x[std::max(0, std::min(n - 1, j))]; };
        const double a = at(k - 1), b = at(k), c = at(k + 1), d = at(k + 2);
        y[i] = (float)(b + 0.5 * u * (c - a + u * (2 * a - 5 * b + 4 * c - d + u * (3 * (b - c) + d - a))));
    }
    return m;
}
}
