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
    double frontG = 1, cc[kMax / 2 + 1], pp[kMax / 2 + 1], F[kMax / 2 + 1];   // 0.50.1 voce davanti: quanto scende cio' che non sta al centro (1 = niente)
    static int size(double fs) { int n = 1024; while (n < fs * 0.0155) n *= 2; return std::min(n, (int)kMax); }   // 21-23 ms: le labbra restano a tempo
    void init(double f) {
        fs = f; N = size(f); H = N / 4; B = N / 2 + 1; pos = 0; subN = subI = filled = 0; subLen = std::max(8, (int)(0.35 * fs / H));
        for (double *p : {inL, inR, oL, oR, re, im}) std::memset(p, 0, sizeof(double) * kMax);
        std::memset(cc, 0, sizeof cc); std::memset(pp, 0, sizeof pp); for (double &v : F) v = 1;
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
        // 0.50.1 voce davanti: nei film il dialogo e' uguale nei due canali, musica ed effetti no
        for (int k = 0; k < B; k++) {
            const int m = (N - k) & (N - 1);
            const double lr = 0.5 * (re[k] + re[m]), li = 0.5 * (im[k] - im[m]), rr = 0.5 * (im[k] + im[m]), ri = -0.5 * (re[k] - re[m]);
            cc[k] += ((lr * rr + li * ri) * 2 - cc[k]) * 0.3; pp[k] += (lr * lr + li * li + rr * rr + ri * ri - pp[k]) * 0.3;
            double c = pp[k] > 1e-18 ? std::max(0.0, cc[k] / pp[k]) : 1; c = c * c; c *= c;   // solo cio' che e' davvero al centro
            const double hz = k * fs / N; if (hz < 120) c *= hz / 120;
            F[k] += ((c + (1 - c) * frontG) - F[k]) * 0.5;
        }
        for (int k = 0; k < B; k++) {
            const double g = (G[std::max(0, k - 1)] + 2 * G[k] + G[std::min(B - 1, k + 1)]) / 4 * F[k];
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
struct Bq2 { double b0 = 1, b1 = 0, b2 = 0, a1 = 0, a2 = 0; };
static inline double step(const Bq2 &c, double *z, double x) { const double y = c.b0 * x + z[0]; z[0] = c.b1 * x - c.a1 * y + z[1]; z[1] = c.b2 * x - c.a2 * y; return y; }
static inline Bq2 cut2(bool high, double f, double fs) {   // Butterworth: due di fila = Linkwitz-Riley
    const double w = 2 * M_PI * f / fs, c = std::cos(w), al = std::sin(w) / (2 * 0.70710678), a0 = 1 + al, k = high ? (1 + c) / 2 : (1 - c) / 2;
    return {k / a0, (high ? -2 * k : 2 * k) / a0, k / a0, -2 * c / a0, (1 - al) / a0};
}
// 0.50.1 rombo, vento, «p» che scoppiano: i gravi scendono solo quando coprono la voce
struct Rumble {
    Bq2 lp, hp, sub; double z[2][5][2], eLo = 0, eHi = 0, g = 1, aUp = 0, aDn = 0, hUp = 0, hDn = 0, wet = 0;
    void init(double fs) { lp = cut2(false, 180, fs); hp = cut2(true, 180, fs); sub = cut2(true, 60, fs); std::memset(z, 0, sizeof z); eLo = eHi = 0; g = 1; wet = 0;
        aUp = 1 / (0.004 * fs); aDn = 1 / (0.12 * fs); hUp = 1 / (0.03 * fs); hDn = 1 / (0.6 * fs); }
    inline void run(double *x) {
        double lo[2], hi[2];
        for (int c = 0; c < 2; c++) { lo[c] = step(sub, z[c][4], step(lp, z[c][1], step(lp, z[c][0], x[c]))); hi[c] = step(hp, z[c][3], step(hp, z[c][2], x[c])); }
        const double pl = lo[0] * lo[0] + lo[1] * lo[1], ph = hi[0] * hi[0] + hi[1] * hi[1];
        eLo += (pl - eLo) * (pl > eLo ? aUp : aDn); eHi += (ph - eHi) * (ph > eHi ? hUp : hDn);
        const double want = eLo > 1e-9 ? std::max(0.1, std::min(1.0, std::sqrt((eHi * 0.7 + 1e-9) / eLo))) : 1;   // al massimo -20 dB
        g += (want - g) * (want < g ? aUp : aDn);
        for (int c = 0; c < 2; c++) { const double y = hi[c] + lo[c] * g; x[c] += (y - x[c]) * wet; }
    }
};
// 0.50.1 volume costante: attorno alla media di quel video, cosi' in media non diventa ne' piu' forte ne' piu' piano
struct Even {
    bool used = false;
    Bq2 hp; double z[2][2], e = 0, avg = 0, gDb = 0, g = 1, fs = 48000, wet = 0; int c16 = 0; double heard = 0;
    void init(double f) { fs = f; hp = cut2(true, 120, f); std::memset(z, 0, sizeof z); e = avg = gDb = heard = 0; g = 1; wet = 0; c16 = 0; }
    inline void run(double *x) {
        const double a = step(hp, z[0], x[0]), b = step(hp, z[1], x[1]), p = 0.5 * (a * a + b * b);
        e += (p - e) / ((p > e ? 0.06 : 0.35) * fs);
        if (++c16 >= 16) { c16 = 0; const double dt = 16 / fs;
            const bool loud = e > 1e-6 && (heard < 1 || e > avg * 0.0032);   // sotto i -60 dBFS o 25 dB sotto la media e' una pausa: il guadagno resta fermo, il fruscio non sale
            if (loud) { heard += dt; avg += (e - avg) * dt / std::min(45.0, std::max(0.4, heard));
                const double off = 10 * std::log10(e / std::max(1e-9, avg)), want = std::max(-15.0, std::min(12.0, -0.8 * off));
                const double d = want - gDb; gDb += std::max(-30 * dt, std::min(5 * dt, d)); }
            g = std::pow(10, gDb * wet / 20); }
        x[0] *= g; x[1] *= g;
    }
};
// 0.50.1 canali storti: un lato muto prende l'altro, un lato piu' debole si pareggia
struct Sides {
    bool used = false;
    double p[2] = {0, 0}, k[2] = {1, 1}, mix[2] = {0, 0}, fs = 48000, wet = 0, heard = 0; int c16 = 0; double acc[2] = {0, 0};
    void init(double f) { fs = f; p[0] = p[1] = mix[0] = mix[1] = heard = wet = 0; k[0] = k[1] = 1; c16 = 0; acc[0] = acc[1] = 0; }
    inline void run(double *x) {
        for (int c = 0; c < 2; c++) acc[c] += x[c] * x[c];
        if (++c16 >= 64) { c16 = 0; const double dt = 64 / fs, a = acc[0] / 64, b = acc[1] / 64; acc[0] = acc[1] = 0;
            if (a + b > 2e-6) { heard += dt; const double q = dt / std::min(6.0, std::max(0.2, heard)); p[0] += (a - p[0]) * q; p[1] += (b - p[1]) * q; }
            double want[2] = {1, 1}, wm[2] = {0, 0};
            if (heard > 2) { const double d = 10 * std::log10((p[0] + 1e-12) / (p[1] + 1e-12)); const int weak = d > 0 ? 1 : 0; const double ad = std::fabs(d);
                if (ad > 30) wm[weak] = 1; else if (ad > 2) { const double h = std::pow(10, std::min(ad, 14.0) / 40); want[weak] = h; want[1 - weak] = 1 / h; } }
            const double s = std::min(1.0, dt / 0.6); for (int c = 0; c < 2; c++) { k[c] += (want[c] - k[c]) * s; mix[c] += (wm[c] - mix[c]) * s; } }
        const double l = x[0], r = x[1];
        const double yl = (l + (r - l) * mix[0]) * k[0], yr = (r + (l - r) * mix[1]) * k[1];
        x[0] += (yl - l) * wet; x[1] += (yr - r) * wet;
    }
    int state() const { return mix[0] > 0.5 ? 1 : mix[1] > 0.5 ? 2 : std::fabs(k[0] - 1) > 0.1 ? (k[0] > 1 ? 3 : 4) : 0; }
};
// 0.50.1 profondita': riflessioni corte e morbide solo nella differenza fra i lati. La voce al centro resta asciutta e in mono il suono e' identico
struct Depth {
    bool used = false;
    static const int kL = 16384; double b[kL]; int w = 0, t[7] = {0}; Bq2 lp, hp; double z[2][2], wet = 0;
    void init(double fs) { std::memset(b, 0, sizeof b); std::memset(z, 0, sizeof z); w = 0; wet = 0; const double ms[7] = {9.7, 14.3, 19.9, 27.1, 35.3, 44.9, 57.7};
        for (int i = 0; i < 7; i++) t[i] = std::min(kL - 1, (int)(ms[i] * fs / 1000)); lp = cut2(false, 5200, fs); hp = cut2(true, 220, fs); }
    inline void run(double *x) {
        static const double g[7] = {0.18, -0.16, 0.145, -0.12, 0.10, -0.085, 0.065};
        b[w] = wet * step(hp, z[1], step(lp, z[0], 0.9 * (x[0] - x[1]) + 0.55 * (x[0] + x[1])));   // entra piano: niente scatto
        double d = 0; for (int i = 0; i < 7; i++) d += g[i] * b[(w - t[i]) & (kL - 1)];
        w = (w + 1) & (kL - 1); x[0] += d * wet; x[1] -= d * wet;
    }
};
struct Live {
    Rumble ru; Even ev; Sides si; Depth de;
    bool fading() const { return ru.wet > 0 || ev.wet > 0 || si.wet > 0 || de.wet > 0 || c.wet > 0; }
    Declip d[2]; Hush h; Combs c;
    double dl[8192][2]; int dp = 0;   // il suono com'era, con lo stesso ritardo (Bypass e confronto alla pari)
    double fs = 0; int seq = 0;
    void init(double f) { fs = f; d[0].init(f); d[1].init(f); h.init(f); ru.init(f); ev.init(f); si.init(f); de.init(f); c.n = 0; c.wet = 0; seq = 0; std::memset(dl, 0, sizeof dl); dp = 0; }
};
}
