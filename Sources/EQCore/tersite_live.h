// Tersite in diretta: rumore di fondo (solo parlato) e toni fissi. Memoria presa prima, niente attese nel thread audio.
#pragma once
#include <cmath>
#include <cstring>
#include <algorithm>
namespace tersite {
// Riduzione del rumore: finestre sovrapposte, il fondo e' il minimo degli ultimi secondi, frequenza per frequenza.
struct Hush {
    static const int kMax = 4096;
    int N = 1024, H = 256, B = 513, pos = 0; double fs = 48000;
    double inL[kMax], inR[kMax], oL[kMax], oR[kMax], win[kMax], re[kMax], im[kMax], cw[kMax / 2], sw[kMax / 2];
    int rev[kMax];
    double sm[kMax / 2 + 1], mn[kMax / 2 + 1], cur[kMax / 2 + 1], sub[8][kMax / 2 + 1], pr[kMax / 2 + 1], G[kMax / 2 + 1];
    int subN = 0, subI = 0, subLen = 40, filled = 0; double floorG = 0.25;
    static int size(double fs) { int n = 1024; while (n < fs * 0.0155) n *= 2; return std::min(n, (int)kMax); }   // 21-23 ms: le labbra restano a tempo
    void init(double f) {
        fs = f; N = size(f); H = N / 4; B = N / 2 + 1; pos = 0; subN = subI = filled = 0; subLen = std::max(8, (int)(0.35 * fs / H));
        for (double *p : {inL, inR, oL, oR, re, im}) std::memset(p, 0, sizeof(double) * kMax);
        std::memset(sm, 0, sizeof sm); std::memset(pr, 0, sizeof pr); std::memset(sub, 0, sizeof sub);
        for (int k = 0; k <= kMax / 2; k++) { mn[k] = 1e9; cur[k] = 1e9; G[k] = 1; }
        for (int i = 0; i < N; i++) win[i] = std::sqrt(0.5 - 0.5 * std::cos(2 * M_PI * i / N));
        for (int i = 0; i < N / 2; i++) { cw[i] = std::cos(2 * M_PI * i / N); sw[i] = -std::sin(2 * M_PI * i / N); }
        int b = 0; while ((1 << b) < N) b++;
        for (int i = 0; i < N; i++) { int r = 0; for (int k = 0; k < b; k++) if (i >> k & 1) r |= 1 << (b - 1 - k); rev[i] = r; }
    }
    void fft(bool inv) {
        for (int i = 0; i < N; i++) if (i < rev[i]) { std::swap(re[i], re[rev[i]]); std::swap(im[i], im[rev[i]]); }
        for (int L = 2; L <= N; L <<= 1) { const int h = L / 2, st = N / L;
            for (int i = 0; i < N; i += L) for (int k = 0; k < h; k++) {
                const double c = cw[k * st], s = inv ? -sw[k * st] : sw[k * st]; const int a = i + k, d = a + h;
                const double x = re[d] * c - im[d] * s, y = re[d] * s + im[d] * c; re[d] = re[a] - x; im[d] = im[a] - y; re[a] += x; im[a] += y; } }
        if (inv) { const double g = 1.0 / N; for (int i = 0; i < N; i++) { re[i] *= g; im[i] *= g; } }
    }
    void frame() {
        for (int i = 0; i < N; i++) { const int k = (pos + i) & (N - 1); re[i] = inL[k] * win[i]; im[i] = inR[k] * win[i]; }
        fft(false);
        double all = 0;
        for (int k = 0; k < B; k++) { const int m = (N - k) & (N - 1); const double p = 0.5 * (re[k] * re[k] + im[k] * im[k] + re[m] * re[m] + im[m] * im[m]); all += p; cur2[k] = p; }
        const bool mute = all < 1e-9 * N;   // silenzio digitale fra due video: non e' il fondo, non si impara
        if (!mute) {
            for (int k = 0; k < B; k++) { sm[k] += (cur2[k] - sm[k]) * 0.22; cur[k] = std::min(cur[k], sm[k]); }
            if (++subN >= subLen) {
                subN = 0; if (++filled > 1) { std::memcpy(sub[subI], cur, sizeof cur); subI = (subI + 1) & 7; }   // il primo pezzo parte da zero: si butta
                const int have = std::min(8, filled - 1);
                for (int k = 0; k < B; k++) { cur[k] = sm[k]; double v = 1e9; for (int j = 0; j < have; j++) v = std::min(v, sub[j][k]); mn[k] = v; }
            }
        }
        const bool ready = filled > 1;   // circa 0,7 secondi per capire il fondo; prima passa tutto
        for (int k = 0; k < B; k++) {
            double t = 1;
            if (ready) {
                const int a = std::max(0, k - 1), b = std::min(B - 1, k + 1);
                const double nz = (mn[a] + mn[k] + mn[b]) / 3 * 2.0 + 1e-18, ga = std::min(1000.0, cur2[k] / nz);
                const double xi = 0.96 * pr[k] + 0.04 * std::max(0.0, ga - 1); t = xi / (1 + xi); pr[k] = t * t * ga;
            }
            G[k] = std::max(floorG, t);
        }
        for (int k = 0; k < B; k++) {
            const double g = (G[std::max(0, k - 1)] + 2 * G[k] + G[std::min(B - 1, k + 1)]) / 4;
            re[k] *= g; im[k] *= g; if (k > 0 && k < N / 2) { re[N - k] *= g; im[N - k] *= g; }
        }
        fft(true);
        for (int i = 0; i < N; i++) { const int k = (pos + i) & (N - 1); oL[k] += re[i] * win[i] * 0.5; oR[k] += im[i] * win[i] * 0.5; }
    }
    double cur2[kMax / 2 + 1];
    // ritardo N campioni
    inline void tick(double l, double r, double &yl, double &yr) {
        yl = oL[pos]; yr = oR[pos]; oL[pos] = oR[pos] = 0;
        inL[pos] = l; inR[pos] = r; pos = (pos + 1) & (N - 1);
        if ((pos & (H - 1)) == 0) frame();
    }
};
// Toni fissi: fino a 8 tagli stretti. Il cambio di lista passa per lo zero, senza click
struct Combs {
    int n = 0; double b0[8], b1[8], b2[8], a1[8], a2[8], z[2][8][2]; double wet = 0;
    void set(const double *hz, int m, double fs) {
        n = 0; std::memset(z, 0, sizeof z);
        for (int i = 0; i < m && n < 8; i++) { if (!(hz[i] > 15 && hz[i] < fs * 0.45)) continue;
            const double q = std::max(8.0, std::min(60.0, hz[i] / 4)), w = 2 * M_PI * hz[i] / fs, al = std::sin(w) / (2 * q), a0 = 1 + al;
            b0[n] = 1 / a0; b1[n] = -2 * std::cos(w) / a0; b2[n] = 1 / a0; a1[n] = b1[n]; a2[n] = (1 - al) / a0; n++; }
    }
    inline double run(int ch, double x) { for (int i = 0; i < n; i++) { double *s = z[ch][i], y = b0[i] * x + s[0]; s[0] = b1[i] * x - a1[i] * y + s[1]; s[1] = b2[i] * x - a2[i] * y; x = y; } return x; }
};
struct Live {
    Declip d[2]; Hush h; Combs c;
    double dl[8192][2]; int dp = 0;   // il suono com'era, con lo stesso ritardo (Bypass e confronto alla pari)
    double fs = 0; int seq = 0;
    void init(double f) { fs = f; d[0].init(f); d[1].init(f); h.init(f); c.n = 0; c.wet = 0; seq = 0; std::memset(dl, 0, sizeof dl); dp = 0; }
};
}
