// 0.50.0 Tersite: ricostruzione dei picchi tagliati (declipper), in diretta. Un oggetto per canale.
// Trova i tratti piatti in cima, che si ripetono allo stesso livello, e ridisegna la punta che manca: media di due stime,
// una curva morbida dai bordi (Hermite) e una predizione lineare dai campioni intorno (Janssen, ordine 32).
// Misurato su suoni di cui si conosce l'originale: +2..5 dB di fedelta' (Tests/tersite_test.cpp). Suono sano: identico.
// Niente memoria allocata, niente attese; il lavoro per blocco ha un tetto (oltre, resta la sola curva morbida).
#pragma once
#include <cmath>
#include <cstring>
namespace tersite {
const int kN = 4096, kMask = kN - 1;   // memoria circolare
const int kD = 256;                    // ritardo fisso (campioni)
const int kLA = 64, kP = 32, kW = 1024, kSpan = 150, kM = 96, kQ = 8;
struct Declip {
    double raw[kN], fix[kN];
    bool bad[kN];
    long n = 0;                        // campioni arrivati
    double ceil = 0, dec = 0.999997, lvl = 0, busy = 0, busyK = 1e-5;
    int trust = 0;
    long ra = -1; double rTop = 0, rMin = 0; int rSign = 0;   // tratto piatto in corso
    struct G { long a, b; } q[kQ]; int nq = 0;
    int budget = 0;                    // soluzioni complete ancora permesse in questo blocco
    unsigned long found = 0; double worst = 0;   // da leggere e azzerare a fine blocco
    double L[kM * kM], B[kM]; long u[kM];
    double win[kW];

    void init(double fs) {
        std::memset(raw, 0, sizeof raw); std::memset(fix, 0, sizeof fix); std::memset(bad, 0, sizeof bad);
        n = 0; ceil = lvl = busy = 0; trust = 0; ra = -1; nq = 0; found = 0; worst = 0; budget = 0;
        dec = std::pow(10.0, -1.1 / 20 / fs); busyK = 1 / (0.7 * fs);
        for (int i = 0; i < kW; i++) win[i] = 0.5 - 0.5 * std::cos(2 * M_PI * (i + 0.5) / kW);
    }
    // fine di un tratto piatto: [ra, e]
    void endRun(long e) {
        const long a = ra; ra = -1;
        const int len = (int)(e - a + 1);
        if (len < 3 || len > kSpan || a < 8) return;
        if (std::fabs(rTop - lvl) < 0.004 * lvl) { if (trust < 20) trust++; }
        else if (trust <= 1) { lvl = rTop; trust = 1; }
        else trust--;
        // tagliato davvero = la stessa altezza che torna; un'onda quadra (piatta quasi sempre) si lascia stare
        if (trust < 3 || std::fabs(rTop - lvl) >= 0.004 * lvl || busy > 0.2) return;
        if (nq > 0 && a - q[nq - 1].b <= kP && e - q[nq - 1].a < kSpan) q[nq - 1].b = e;
        else if (nq < kQ) q[nq++] = {a, e};
        else return;
        for (long i = a; i <= e; i++) bad[i & kMask] = true;
    }
    void hermite(long a, long b, double *o) const {
        const double s = raw[a & kMask] > 0 ? 1 : -1, top = std::fabs(raw[a & kMask]);
        auto X = [&](long i) { return s * raw[i & kMask]; };
        const double y0 = X(a - 1), y1 = X(b + 1);
        const double m0 = std::fmax(0, 0.5 * ((X(a - 1) - X(a - 2)) + (X(a - 1) - X(a - 3)) / 2));
        const double m1 = std::fmin(0, 0.5 * ((X(b + 2) - X(b + 1)) + (X(b + 3) - X(b + 1)) / 2));
        const double T = (double)(b - a + 2);
        for (long i = a; i <= b; i++) {
            double t = (i - a + 1) / T, t2 = t * t, t3 = t2 * t;
            double v = (2 * t3 - 3 * t2 + 1) * y0 + (t3 - 2 * t2 + t) * T * m0 + (3 * t2 - 2 * t3) * y1 + (t3 - t2) * T * m1;
            o[i - a] = s * std::fmin(1.8 * top, std::fmax(top, v));
        }
    }
    void solve(const G &g) {
        double h[kSpan + 2];
        for (long i = g.a; i <= g.b;) {     // prima stima: curva morbida, tratto per tratto
            if (!bad[i & kMask]) { i++; continue; }
            long j = i; while (j < g.b && bad[(j + 1) & kMask] && raw[(j + 1) & kMask] * raw[i & kMask] > 0) j++;
            hermite(i, j, h);
            for (long k = i; k <= j; k++) fix[k & kMask] = h[k - i];
            i = j + 1;
        }
        int m = 0;
        for (long i = g.a; i <= g.b && m <= kM; i++) if (bad[i & kMask]) { if (m < kM) u[m] = i; m++; }
        if (m <= kM && budget > 0 && n > kW + kLA) { budget--; predict(g, m); }
        double pk = 0, top = 0;
        for (long i = g.a; i <= g.b; i++) if (bad[i & kMask]) { pk = std::fmax(pk, std::fabs(fix[i & kMask])); top = std::fmax(top, std::fabs(raw[i & kMask])); }
        if (top > 0 && pk > top * 1.0116) { found++; worst = std::fmax(worst, 20 * std::log10(pk / top)); }
    }
    void predict(const G &g, int m) {
        const long s = g.b + kLA - kW + 1;
        double z[kW], r[kP + 1], c[kP + 1], d[kP + 1], b2[kP + 1];
        for (int i = 0; i < kW; i++) z[i] = fix[(s + i) & kMask] * win[i];
        for (int l = 0; l <= kP; l++) { double v = 0; for (int i = l; i < kW; i++) v += z[i] * z[i - l]; r[l] = v; }
        r[0] *= 1 + 1e-7;
        double E = r[0]; if (!(E > 1e-12)) return;
        std::memset(c, 0, sizeof c); c[0] = 1;
        for (int i = 1; i <= kP; i++) {
            double k = r[i]; for (int j = 1; j < i; j++) k += c[j] * r[i - j];
            k = -k / E; std::memcpy(d, c, sizeof d);
            for (int j = 1; j < i; j++) d[j] = c[j] + k * c[i - j];
            d[i] = k; std::memcpy(c, d, sizeof c); E *= 1 - k * k;
            if (!(E > 0)) return;
        }
        for (int l = 0; l <= kP; l++) { double v = 0; for (int j = 0; j + l <= kP; j++) v += c[j] * c[j + l]; b2[l] = v; }
        for (int i = 0; i < m; i++) {
            for (int j = 0; j <= i; j++) { long k = u[i] - u[j]; L[i * kM + j] = k <= kP ? b2[k] : 0; }
            double v = 0;
            for (int l = -kP; l <= kP; l++) {
                long k = u[i] + l;
                if (k >= g.a && k <= g.b && bad[k & kMask]) continue;
                v -= b2[l < 0 ? -l : l] * fix[k & kMask];
            }
            B[i] = v;
        }
        for (int j = 0; j < m; j++) {       // Cholesky a banda (kP)
            const int lo = j > kP ? j - kP : 0;
            double v = L[j * kM + j]; for (int k = lo; k < j; k++) v -= L[j * kM + k] * L[j * kM + k];
            if (!(v > 1e-12)) return;
            const double p = std::sqrt(v); L[j * kM + j] = p;
            for (int i = j + 1; i < m && i <= j + kP; i++) {
                double t = L[i * kM + j]; for (int k = (i > kP ? i - kP : 0); k < j; k++) t -= L[i * kM + k] * L[j * kM + k];
                L[i * kM + j] = t / p;
            }
        }
        for (int i = 0; i < m; i++) { double t = B[i]; for (int k = (i > kP ? i - kP : 0); k < i; k++) t -= L[i * kM + k] * B[k]; B[i] = t / L[i * kM + i]; }
        for (int i = m - 1; i >= 0; i--) { double t = B[i]; for (int k = i + 1; k < m && k <= i + kP; k++) t -= L[k * kM + i] * B[k]; B[i] = t / L[i * kM + i]; }
        for (int i = 0; i < m; i++) if (!std::isfinite(B[i])) return;
        for (int i = 0; i < m; i++) {
            const long k = u[i] & kMask; const double sg = raw[k] > 0 ? 1 : -1, top = std::fabs(raw[k]);
            const double v = std::fmin(1.8 * top, std::fmax(top, sg * B[i]));
            fix[k] = 0.5 * (fix[k] + sg * v);
        }
    }
    // un campione dentro; esce quello di kD campioni fa: riparato (y) e com'era (d)
    inline void tick(double x, double &y, double &d) {
        const long i = n; const int w = (int)(i & kMask);
        raw[w] = fix[w] = x; bad[w] = false;
        const double v = std::fabs(x); const int sg = x > 0 ? 1 : -1;
        ceil = std::fmax(v, ceil * dec);
        bool flat = false;
        if (ra >= 0) {
            const double M = std::fmax(rTop, v), mi = std::fmin(rMin, v);
            if (sg == rSign && mi >= 0.997 * M) { rTop = M; rMin = mi; flat = true; } else endRun(i - 1);
        }
        if (!flat && v >= 0.1 && v >= 0.97 * ceil) { ra = i; rTop = rMin = v; rSign = sg; }
        busy += ((flat && i - ra >= 3 ? 1.0 : 0.0) - busy) * busyK;
        n = i + 1;
        while (nq > 0 && i >= q[0].b + kLA) { solve(q[0]); for (int k = 1; k < nq; k++) q[k - 1] = q[k]; nq--; }
        const int o = (int)((i - kD) & kMask);
        y = fix[o]; d = raw[o];
    }
};
}
