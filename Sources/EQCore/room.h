// 0.38.0 Epidauro: due casse vere in un luogo vero, sentite in cuffia.
// Luogo a scatola: riflessioni con le sorgenti immagine (pareti, pavimento, soffitto, 8 bande), testa sferica (Brown e Duda),
// casse che sugli alti suonano in avanti, coda diffusa con i tempi calcolati (Eyring + aria) e coerenza fra le orecchie.
// Il timbro medio resta quello del disco: cambia lo spazio, non l'equilibrio.
#pragma once
#include "conv.h"
#include <random>
#include <algorithm>

namespace eqroom {
using eqconv::cpx; using eqconv::FFT;

const int NBD = 8;
static const double kF[NBD] = {125, 250, 500, 1000, 2000, 4000, 8000, 16000};
static const double kAir[NBD] = {0, 0.001, 0.002, 0.005, 0.01, 0.03, 0.10, 0.28};   // dB al metro
const double C = 343.0, HR = 0.0875;

struct V3 { double x, y, z; };
static inline double dot(V3 a, V3 b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
static inline double len(V3 a) { return std::sqrt(dot(a, a)); }

// 6 valori (125..4000) -> 8 bande
static inline double alpha(const double *a, int b) { return std::fmax(0.01, std::fmin(0.99, a[std::min(b, 5)])); }

struct Info { double rt = 0, first = 0, dr = 0, dist = 0; };   // s, ms, dB diretto/stanza, m

static double rt60(const eqc_room &r, int b) {
    double Sw = 2 * (r.len + r.wid) * r.hei, Sf = r.len * r.wid, S = Sw + 2 * Sf, V = Sf * r.hei;
    double am = (Sw * alpha(r.a_wall, b) + Sf * alpha(r.a_floor, b) + Sf * alpha(r.a_ceil, b)) / S;
    double inv = -S * std::log(1 - am) / (0.161 * V) + C * kAir[b] / 60;
    return 1 / inv;
}
static double mixTime(const eqc_room &r) {
    double S = 2 * (r.len + r.wid) * r.hei + 2 * r.len * r.wid, V = r.len * r.wid * r.hei;
    return std::fmax(0.045, std::fmin(0.20, 3.5 * 4 * V / S / C));
}
// quanto arriva a un orecchio: coseno dell'angolo fra sorgente e asse dell'orecchio
static inline double earDelay(double c) { return c >= 0 ? -HR / C * c : HR / C * (std::acos(std::fmax(-1.0, c)) - M_PI / 2); }
static inline cpx earGain(double c, double f) {
    double th = std::acos(std::fmax(-1.0, std::fmin(1.0, c))) * 180 / M_PI;
    double al = 1.05 + 0.95 * std::cos(th / 150 * M_PI), be = 2 * C / HR;
    cpx s(0, 2 * M_PI * f); return (al * s + be) / (s + be);
}
// cassa: sotto i 200 Hz suona dappertutto, sugli alti soprattutto davanti
static inline double spkDir(double c, double f) {
    double p = std::fmax(0.0, std::fmin(1.6, 0.27 * std::log2(f / 200)));
    return std::pow(std::fmax(0.02, (1 + c) / 2), p);
}
// finestre delle bande: coseni rialzati su scala logaritmica, la somma fa sempre 1
static inline double bandWin(int b, double f) {
    double x = std::log2(std::fmax(f, 1.0) / kF[b]);
    if (b == 0 && x <= 0) return 1;
    if (b == NBD - 1 && x >= 0) return 1;
    return std::fabs(x) >= 1 ? 0 : 0.5 + 0.5 * std::cos(M_PI * x);
}

// Le quattro strade: h[cassa][orecchio]
struct IR4 { int len = 0; std::vector<double> h[2][2]; Info info; };

static bool design(double fs, const eqc_room &r, IR4 &o) {
    if (!(fs >= 8000) || !(r.len > 1) || !(r.wid > 1) || !(r.hei > 1)) return false;
    const double tm = mixTime(r), amt = std::fmax(0, std::fmin(2, r.amount));
    V3 L = {r.len, r.wid, r.hei}, me = {r.lx, r.ly, 1.15};
    auto in = [](double v, double m) { return std::fmax(0.25, std::fmin(m - 0.25, v)); };
    me.x = in(me.x, L.x); me.y = in(me.y, L.y);
    V3 sp[2]; for (int s = 0; s < 2; s++) sp[s] = {in(r.sx[s], L.x), in(r.sy[s], L.y), 1.15};
    // la testa guarda il punto in mezzo alle casse; asse delle orecchie verso sinistra
    V3 fw = {(sp[0].x + sp[1].x) / 2 - me.x, (sp[0].y + sp[1].y) / 2 - me.y, 0};
    double fl = len(fw); if (fl < 0.05) { fw = {-1, 0, 0}; fl = 1; } fw.x /= fl; fw.y /= fl;
    V3 left = {-fw.y, fw.x, 0};
    double d0[2], dmin = 1e9, dmean = 0;
    for (int s = 0; s < 2; s++) { V3 v = {sp[s].x - me.x, sp[s].y - me.y, 0}; d0[s] = std::fmax(0.3, len(v)); dmin = std::fmin(dmin, d0[s]); dmean += d0[s] / 2; }
    const double t0 = dmin / C - 0.0008;   // si toglie il viaggio comune: niente ritardo inutile
    // ---- code ----
    double rt[NBD], rmax = 0; for (int b = 0; b < NBD; b++) { rt[b] = rt60(r, b); rmax = std::fmax(rmax, rt[b]); }
    const bool late = !r.open_air;
    double T = late ? std::fmin(3.2, std::fmax(tm * 1.5, rmax * 0.95)) : tm + 0.02;
    if (fs > 100000) T = std::fmin(T, 1.6);   // a 176 e 192 kHz la coda si accorcia: il Mac deve starci dentro
    const int n = std::max(1024, (int)(T * fs));
    int NE = 1; while (NE < (int)((tm + 0.06) * fs) * 2) NE <<= 1;
    FFT fe; fe.init(NE);
    // ---- diretto e riflessioni ----
    std::vector<double> bb[2][2][NBD];
    for (auto &a : bb) for (auto &c : a) for (auto &v : c) v.assign(NE, 0);
    std::mt19937 rng(20261224); std::uniform_real_distribution<double> U(-1, 1);
    double eDir = 0, eRef = 0, first = 1e9;
    const double R = (tm + t0) * C;
    for (int s = 0; s < 2; s++) {
        V3 aim = {me.x - sp[s].x, me.y - sp[s].y, 0}; double al = len(aim); aim.x /= al; aim.y /= al;
        int mx = (int)std::ceil(R / (2 * L.x)) + 1, my = (int)std::ceil(R / (2 * L.y)) + 1, mz = (int)std::ceil(R / (2 * L.z)) + 1;
        for (int ix = -mx; ix <= mx; ix++) for (int iy = -my; iy <= my; iy++) for (int iz = -mz; iz <= mz; iz++) for (int u = 0; u < 8; u++) {
            int ux = u & 1, uy = (u >> 1) & 1, uz = (u >> 2) & 1;
            int nx = std::abs(ix - ux) + std::abs(ix), ny = std::abs(iy - uy) + std::abs(iy), nf = std::abs(iz - uz), nc = std::abs(iz);
            int ord = nx + ny + nf + nc; if (!ord) continue;
            V3 p = {(1 - 2 * ux) * sp[s].x + 2 * ix * L.x, (1 - 2 * uy) * sp[s].y + 2 * iy * L.y, (1 - 2 * uz) * sp[s].z + 2 * iz * L.z};
            V3 v = {p.x - me.x, p.y - me.y, p.z - me.z}; double d = len(v); if (d < 0.2 || d > R) continue;
            if (ord > 1) d *= 1 + 0.02 * U(rng);   // i muri veri non sono specchi: niente echi a pettine
            double t = d / C - t0; if (t < 0.0003 || t >= tm) continue;
            V3 a2 = {aim.x * (1 - 2 * ux), aim.y * (1 - 2 * uy), aim.z * (1 - 2 * uz)};
            double cs = -dot(v, a2) / d;
            double fade = !late ? 1 : t < 0.5 * tm ? 1 : std::cos((t / tm - 0.5) * M_PI);
            double g[NBD], g1 = dmean / d * fade;
            for (int b = 0; b < NBD; b++)
                g[b] = g1 * std::pow(1 - alpha(r.a_wall, b), 0.5 * (nx + ny)) * std::pow(1 - alpha(r.a_floor, b), 0.5 * nf)
                     * std::pow(1 - alpha(r.a_ceil, b), 0.5 * nc) * std::pow(10, -kAir[b] * d / 20) * spkDir(cs, kF[b]);
            if (g[3] < 1e-5) continue;
            if (g[3] > 0.05) first = std::fmin(first, (d - d0[s]) / C * 1000);
            eRef += g[3] * g[3];
            for (int ear = 0; ear < 2; ear++) {
                double c = dot(v, left) / len(v) * (ear ? -1 : 1), pos = (t + earDelay(c)) * fs;
                int i0 = (int)std::floor(pos) - 7;
                double w[16];   // ritardo frazionario: sinc con finestra
                for (int k = 0; k < 16; k++) { double x = i0 + k - pos; w[k] = (std::fabs(x) < 1e-9 ? 1 : std::sin(M_PI * x) / (M_PI * x)) * (0.5 + 0.5 * std::cos(M_PI * x / 8.5)); }
                for (int b = 0; b < NBD; b++) {
                    double gg = g[b] * std::abs(earGain(c, kF[b]));
                    double *q = bb[s][ear][b].data();
                    for (int k = 0; k < 16; k++) { int i = i0 + k; if (i >= 0 && i < NE / 2) q[i] += gg * w[k]; }
                }
            }
        }
        eDir += dmean / d0[s] * dmean / d0[s];
    }
    // livello della coda: quello delle riflessioni, banda per banda, nella seconda meta' del tratto calcolato
    double Eb[NBD] = {};
    if (late) for (int b = 0; b < NBD; b++) {
        double e = 0; int a = (int)(0.2 * tm * fs), z = (int)(0.75 * tm * fs);
        double w = 0;
        for (int i = a; i < z; i++) {
            double tt = i / fs, fd = tt < 0.5 * tm ? 1 : std::cos((tt / tm - 0.5) * M_PI);
            for (auto &p : bb) for (auto &q : p) e += q[b][i] * q[b][i];
            w += fd * fd * std::pow(10, -6 * tt / rt[b]);
        }
        Eb[b] = e / 4 / std::fmax(w, 1e-12);   // energia per campione riportata a t = 0
    }
    int NL = 1; while (NL < n) NL <<= 1; NL *= 2;
    FFT fb; fb.init(NL);
    std::vector<double> dir[2][2], ref[2][2];
    std::vector<cpx> X(NE), S(NE);
    for (int s = 0; s < 2; s++) for (int ear = 0; ear < 2; ear++) {
        std::fill(S.begin(), S.end(), cpx(0, 0));
        for (int b = 0; b < NBD; b++) {
            for (int i = 0; i < NE; i++) X[i] = bb[s][ear][b][i];
            fe.run(X.data(), false);
            for (int k = 0; k <= NE / 2; k++) S[k] += X[k] * bandWin(b, k * fs / NE);
        }
        for (int k = 1; k < NE / 2; k++) S[NE - k] = std::conj(S[k]);
        fe.run(S.data(), true);
        ref[s][ear].assign(NL, 0); dir[s][ear].assign(NL, 0);
        for (int i = 0; i < NE / 2 && i < n; i++) ref[s][ear][i] = S[i].real();
        // diretto: esatto, con il ritardo e l'ombra della testa
        V3 v = {sp[s].x - me.x, sp[s].y - me.y, 0}; double c = dot(v, left) / len(v) * (ear ? -1 : 1);
        double t = d0[s] / C - t0 + earDelay(c), g = dmean / d0[s];
        for (int k = 0; k <= NE / 2; k++) { double f = k * fs / NE; X[k] = g * earGain(c, f) * std::polar(1.0, -2 * M_PI * f * t); }
        X[NE / 2] = X[NE / 2].real();
        for (int k = 1; k < NE / 2; k++) X[NE - k] = std::conj(X[k]);
        fe.run(X.data(), true);
        for (int i = 0; i < NE / 2 && i < n; i++) dir[s][ear][i] = X[i].real();
    }
    // ---- coda diffusa ----
    if (late) {
        std::normal_distribution<double> G(0, 1);
        std::vector<cpx> A(NL), D(NL), Y(NL);
        for (int s = 0; s < 2; s++) {
            for (int i = 0; i < NL; i++) A[i] = i < n ? cpx(G(rng), G(rng)) : cpx(0, 0);   // due rumori indipendenti in uno
            fb.run(A.data(), false);
            for (int b = 0; b < NBD; b++) {
                double x = 2 * M_PI * kF[b] * 0.21 / C, co = std::fmax(0.0, std::sin(x) / x);   // campo diffuso: i bassi arrivano uguali alle due orecchie
                double m = std::sqrt((1 + std::sqrt(1 - co * co)) / 2), k2 = co / (2 * m);
                double pw = 0;   // potenza del rumore in questa banda
                std::fill(Y.begin(), Y.end(), cpx(0, 0));
                for (int k = 0; k <= NL / 2; k++) {
                    double w = bandWin(b, k * fs / NL); if (w <= 0) continue;
                    int q = k ? NL - k : 0;
                    cpx a = 0.5 * (A[k] + std::conj(A[q])), c = cpx(0, -0.5) * (A[k] - std::conj(A[q]));
                    cpx l = w * (m * a + k2 * c), rr = w * (k2 * a + m * c);
                    Y[k] = l + cpx(0, 1) * rr; if (k && k < NL / 2) Y[q] = std::conj(l) + cpx(0, 1) * std::conj(rr);
                    pw += (k && k < NL / 2 ? 2 : 1) * w * w;
                }
                pw /= NL;
                fb.run(Y.data(), true);
                // Eb e' l'energia a banda piena degli impulsi: il rumore filtrato ne porta la stessa parte
                double g = std::sqrt(Eb[b]); (void)pw;
                for (int i = 0; i < n; i++) {
                    double t = i / fs, in = t < 0.5 * tm ? 0 : t < tm ? std::sin((t / tm - 0.5) * M_PI) : 1;
                    if (in <= 0) continue;
                    double en = g * in * std::pow(10, -3 * t / rt[b]);
                    ref[s][0][i] += Y[i].real() * en; ref[s][1][i] += Y[i].imag() * en;
                }
            }
        }
    }
    double eD = 0, eR = 0;
    for (int s = 0; s < 2; s++) for (int ear = 0; ear < 2; ear++) for (int i = 0; i < n; i++) {
        double q = ref[s][ear][i] * amt; eD += dir[s][ear][i] * dir[s][ear][i]; eR += q * q;
        dir[s][ear][i] += q;
    }
    // ---- timbro: la media delle due orecchie torna piatta (musica: canali simili al 60%) ----
    std::vector<cpx> H[2][2];
    std::vector<double> P(NL / 2 + 1, 0);
    for (int ear = 0; ear < 2; ear++) {
        std::vector<cpx> Z(NL);
        for (int i = 0; i < NL; i++) {
            double e = i < n ? (i > n * 0.9 ? 0.5 + 0.5 * std::cos((i - n * 0.9) / (n * 0.1) * M_PI) : 1) : 0;
            Z[i] = cpx(dir[0][ear][i] * e, dir[1][ear][i] * e);
        }
        fb.run(Z.data(), false);
        H[0][ear].resize(NL / 2 + 1); H[1][ear].resize(NL / 2 + 1);
        for (int k = 0; k <= NL / 2; k++) {
            int q = k ? NL - k : 0;
            cpx a = 0.5 * (Z[k] + std::conj(Z[q])), b = cpx(0, -0.5) * (Z[k] - std::conj(Z[q]));
            H[0][ear][k] = a; H[1][ear][k] = b;
            P[k] += 0.5 * (std::norm(a) + std::norm(b) + 2 * 0.6 * std::real(a * std::conj(b)));
        }
    }
    std::vector<double> cum(NL / 2 + 2, 0);
    for (int k = 0; k <= NL / 2; k++) cum[k + 1] = cum[k] + P[k];
    const int NM = 16384; FFT fm; fm.init(NM);
    std::vector<cpx> ce(NM);
    for (int k = 0; k <= NM / 2; k++) {
        double f = std::fmax(25.0, std::fmin(std::fmin(20000.0, fs * 0.45), k * fs / NM)), w = std::pow(2.0, 1.0 / 5);
        int a = (int)(f / w * NL / fs), z = std::min(NL / 2, (int)(f * w * NL / fs) + 1);
        double p = (cum[z + 1] - cum[a]) / (z + 1 - a);
        ce[k] = -0.5 * std::log(std::fmax(p, 1e-9));
        if (k && k < NM / 2) ce[NM - k] = ce[k];
    }
    fm.run(ce.data(), true);   // cepstro -> fase minima
    for (int i = 1; i < NM / 2; i++) { ce[i] *= 2; ce[NM - i] = 0; }
    fm.run(ce.data(), false);
    for (int k = 0; k < NM; k++) ce[k] = std::exp(ce[k]);
    fm.run(ce.data(), true);
    std::vector<cpx> Q(NL);
    const int nq = std::min(NM / 2, NL);
    for (int i = 0; i < NL; i++) Q[i] = i < nq ? cpx(ce[i].real() * (i > nq * 3 / 4 ? 0.5 + 0.5 * std::cos((i - nq * 0.75) / (nq * 0.25) * M_PI) : 1), 0) : cpx(0, 0);
    fb.run(Q.data(), false);
    for (int s = 0; s < 2; s++) {
        std::vector<cpx> Z(NL);
        for (int k = 0; k <= NL / 2; k++) {
            cpx a = H[s][0][k] * Q[k], b = H[s][1][k] * Q[k];
            if (k == 0 || k == NL / 2) { a = a.real(); b = b.real(); }
            Z[k] = a + cpx(0, 1) * b; if (k && k < NL / 2) Z[NL - k] = std::conj(a) + cpx(0, 1) * std::conj(b);
        }
        fb.run(Z.data(), true);
        for (int ear = 0; ear < 2; ear++) o.h[s][ear].resize(n);
        for (int i = 0; i < n; i++) { o.h[s][0][i] = Z[i].real(); o.h[s][1][i] = Z[i].imag(); }
    }
    for (auto &p : o.h) for (auto &q : p) for (double v : q) if (!std::isfinite(v)) return false;
    o.len = n;
    o.info.rt = late ? (rt[2] + rt[3]) / 2 : 0; o.info.first = first < 1e8 ? first : 0;
    o.info.dr = 10 * std::log10(eD / std::fmax(eR, 1e-12)); o.info.dist = dmean;
    return true;
}

// ---- convoluzione a quattro strade: testa a blocchi di 256, coda a blocchi di 4096 col lavoro spalmato su 16 turni ----
// 0.41.0 prodotto fra spettri, parte reale e immaginaria separate: con AVX otto alla volta
#define EQROOM_MAC(NAME, ATTR) ATTR static void NAME(const float *__restrict xr, const float *__restrict xi, const float *__restrict hr, const float *__restrict hi, float *__restrict yr, float *__restrict yi, int n) { \
    for (int j = 0; j < n; j++) { yr[j] += xr[j] * hr[j] - xi[j] * hi[j]; yi[j] += xr[j] * hi[j] + xi[j] * hr[j]; } }
EQROOM_MAC(macPlain, )
#if defined(__x86_64__)
EQROOM_MAC(macAvx, __attribute__((target("avx"))))
inline bool avx() { static const bool v = __builtin_cpu_supports("avx"); return v; }
#else
inline bool avx() { return false; }
#define macAvx macPlain
#endif
const int B = 256, N = 512, B2 = 4096, N2 = 8192, SUB = B2 / B;
struct Part {   // un gruppo di partizioni con lo stesso blocco
    int b = 0, n = 0, P = 0, fpos = 0;
    FFT fft; std::vector<cpx> X;
    std::vector<float> Hr[2][2], Hi[2][2], fr[2], fi[2], yr[2], yi[2];
    void init(int bl, const IR4 &ir, int from, int to) {
        b = bl; n = 2 * bl; fft.init(n);
        P = std::max(0, (to - from + b - 1) / b); if (!P) return;
        X.assign(n, 0);
        for (int e = 0; e < 2; e++) { fr[e].assign((size_t)P * (b + 1), 0); fi[e] = fr[e]; yr[e].assign(b + 1, 0); yi[e].assign(b + 1, 0); }
        for (int s = 0; s < 2; s++) for (int e = 0; e < 2; e++) {
            Hr[s][e].assign((size_t)P * (b + 1), 0); Hi[s][e] = Hr[s][e];
            for (int k = 0; k < P; k++) {
                for (int i = 0; i < n; i++) { int q = from + k * b + i; X[i] = (i < b && q < to) ? cpx(ir.h[s][e][q], 0) : cpx(0, 0); }
                fft.run(X.data(), false);
                for (int j = 0; j <= b; j++) { Hr[s][e][(size_t)k * (b + 1) + j] = (float)X[j].real(); Hi[s][e][(size_t)k * (b + 1) + j] = (float)X[j].imag(); }
            }
        }
    }
    void forward() { fft.run(X.data(), false); }   // X = L + jR
    void split() {
        const size_t o = (size_t)fpos * (b + 1);
        for (int j = 0; j <= b; j++) { cpx u = X[j], v = std::conj(X[(n - j) % n]); const cpx a = 0.5 * (u + v), c = cpx(0, -0.5) * (u - v); fr[0][o + j] = (float)a.real(); fi[0][o + j] = (float)a.imag(); fr[1][o + j] = (float)c.real(); fi[1][o + j] = (float)c.imag(); }
        for (int e = 0; e < 2; e++) { std::fill(yr[e].begin(), yr[e].end(), 0); std::fill(yi[e].begin(), yi[e].end(), 0); }
    }
    void mul(int k0, int k1) {
        for (int k = k0; k < k1; k++) {
            int idx = fpos - k; if (idx < 0) idx += P;
            const size_t o = (size_t)idx * (b + 1), q = (size_t)k * (b + 1);
            for (int s = 0; s < 2; s++) for (int e = 0; e < 2; e++)
                (avx() ? macAvx : macPlain)(&fr[s][o], &fi[s][o], &Hr[s][e][q], &Hi[s][e][q], yr[e].data(), yi[e].data(), b + 1);
        }
    }
    void inverse() {
        for (int j = 0; j <= b; j++) {
            cpx l(yr[0][j], yi[0][j]), r(yr[1][j], yi[1][j]);
            X[j] = l + cpx(0, 1) * r; if (j && j < b) X[n - j] = std::conj(l) + cpx(0, 1) * std::conj(r);
        }
        fft.run(X.data(), true);
        if (++fpos == P) fpos = 0;
    }
    void clear() { for (auto *q : {fr, fi}) for (int e = 0; e < 2; e++) std::fill(q[e].begin(), q[e].end(), 0.f); }
};
struct Kernel {
    Part hd, tl; int pos = 0, m = 0, step = 99;
    double pv[2][B] = {}, ib[2][B] = {}, ob[2][B] = {};
    std::vector<double> tp[2], tc[2], to[2], tr[2];
    explicit Kernel(const IR4 &ir) {
        int cut = 2 * B2; hd.init(B, ir, 0, std::min(ir.len, cut));
        if (ir.len > cut) tl.init(B2, ir, cut, ir.len);
        for (int e = 0; e < 2; e++) for (auto *v : {&tp[e], &tc[e], &to[e], &tr[e]}) v->assign(B2, 0);
    }
    inline void tick(double l, double r, double &yl, double &yr) {
        yl = ob[0][pos]; yr = ob[1][pos]; ib[0][pos] = l; ib[1][pos] = r;
        if (++pos == B) { pos = 0; block(); }
    }
    void block() {
        for (int i = 0; i < B; i++) { hd.X[i] = cpx(pv[0][i], pv[1][i]); hd.X[B + i] = cpx(ib[0][i], ib[1][i]); }
        std::memcpy(pv, ib, sizeof(pv));
        hd.forward(); hd.split(); hd.mul(0, hd.P); hd.inverse();
        for (int i = 0; i < B; i++) { ob[0][i] = hd.X[B + i].real(); ob[1][i] = hd.X[B + i].imag(); }
        if (!tl.P) return;
        for (int e = 0; e < 2; e++) {
            for (int i = 0; i < B; i++) ob[e][i] += to[e][m * B + i];
            std::memcpy(&tc[e][m * B], ib[e], sizeof(double) * B);
        }
        if (m == SUB - 1) {
            for (int e = 0; e < 2; e++) to[e].swap(tr[e]);
            for (int i = 0; i < B2; i++) { tl.X[i] = cpx(tp[0][i], tp[1][i]); tl.X[B2 + i] = cpx(tc[0][i], tc[1][i]); }
            for (int e = 0; e < 2; e++) tp[e].swap(tc[e]);
            step = 0;
        }
        const int K = SUB - 4;
        if (step == 0) tl.forward();
        else if (step == 1) tl.split();
        else if (step < 2 + K) tl.mul(tl.P * (step - 2) / K, tl.P * (step - 1) / K);
        else if (step == SUB - 2) tl.inverse();
        else if (step == SUB - 1) for (int i = 0; i < B2; i++) { tr[0][i] = tl.X[B2 + i].real(); tr[1][i] = tl.X[B2 + i].imag(); }
        if (step < SUB) step++;
        if (++m == SUB) m = 0;
    }
    void clear() {
        hd.clear(); tl.clear(); std::memset(pv, 0, sizeof(pv)); std::memset(ib, 0, sizeof(ib)); std::memset(ob, 0, sizeof(ob));
        for (int e = 0; e < 2; e++) for (auto *v : {&tp[e], &tc[e], &to[e], &tr[e]}) std::fill(v->begin(), v->end(), 0);
        step = 99;
    }
};
}  // namespace eqroom
