// 0.13.9 Colore: Saturazione (valvola/nastro/trasformatore), Aria, Riverbero. Spenti = identico; distorsione prudente; niente clic.
// g++ -std=c++17 -O2 -ISources/EQCore/include Sources/EQCore/eqcore.cpp Tests/colore_test.cpp
#include "eqcore.h"
#include <cmath>
#include <cstdio>
#include <cstring>
#include <vector>
#include <algorithm>
static int fails = 0;
#define CHECK(c, ...) do { if (!(c)) { fails++; printf("FALLITO: " __VA_ARGS__); printf("\n"); } else { printf("ok: " __VA_ARGS__); printf("\n"); } } while (0)
typedef std::vector<float> V;
static const double FS = 48000;
static eqc_dsp base() { eqc_dsp d; memset(&d, 0, sizeof d); d.ceiling_db = 99; d.mac_volume = 1; d.width = 1; return d; }
static eqc_engine *mk(const eqc_dsp &d) { eqc_engine *e = eqc_create(FS); eqc_set_limiter(e, EQC_LIM_OFF, 0); eqc_set_dsp(e, &d); return e; }
// seno f ad ampiezza A per 1 s; ritorna armoniche 2..5 relative alla fondamentale (%), e la fondamentale in dB
static double harm(eqc_engine *e, double f, double A, double *h2, double *h3, double *fund) {
    const int N = 48000; V L(N), R(N);
    for (int i = 0; i < N; i++) L[i] = R[i] = (float)(A * sin(2 * M_PI * f * i / FS));
    for (int i = 0; i < N; i += 256) eqc_process(e, &L[i], &R[i], &L[i], &R[i], std::min(256, N - i));
    auto amp = [&](double fr) { double c = 0, s = 0; for (int i = N / 2; i < N; i++) { double w = 0.5 - 0.5 * cos(2 * M_PI * (i - N / 2) / (N / 2)); c += w * L[i] * cos(2 * M_PI * fr * i / FS); s += w * L[i] * sin(2 * M_PI * fr * i / FS); } return 2 * sqrt(c * c + s * s) / (N / 4); };
    double a1 = amp(f), a2 = amp(2 * f), a3 = amp(3 * f), a4 = amp(4 * f), a5 = amp(5 * f);
    if (h2) *h2 = 100 * a2 / a1; if (h3) *h3 = 100 * a3 / a1; if (fund) *fund = 20 * log10(a1 / A);
    return 100 * sqrt(a2 * a2 + a3 * a3 + a4 * a4 + a5 * a5) / a1;
}
int main() {
    {   // spenti: identico
        eqc_engine *e = mk(base()); double h2, h3, f0; double t = harm(e, 1000, 0.25, &h2, &h3, &f0);
        CHECK(t < 0.001 && fabs(f0) < 0.01, "tutto spento: suono identico (THD %.4f%%, %.3f dB)", t, f0); eqc_destroy(e);
    }
    const char *nm[3] = {"valvola", "nastro", "trasformatore"};
    for (int ty = 0; ty < 3; ty++) {
        eqc_dsp d = base(); d.sat_on = 1; d.sat_type = ty; d.sat = 1;
        eqc_engine *e = mk(d); double h2, h3, f0;
        double fr = ty == 2 ? 60 : 1000;
        double t12 = harm(e, fr, 0.25, &h2, &h3, &f0);
        double t0 = harm(e, fr, 1.0, nullptr, nullptr, nullptr);
        printf("   %s al massimo, %g Hz: -12 dBFS THD %.2f%% (2a %.2f, 3a %.2f), 0 dBFS THD %.2f%%\n", nm[ty], fr, t12, h2, h3, t0);
        CHECK(t12 > 0.1 && t12 < 1.5, "%s: colore udibile ma prudente a -12 dBFS (%.2f%%)", nm[ty], t12);
        CHECK(t0 < 7, "%s: anche a 0 dBFS niente distorsione cattiva (%.2f%%)", nm[ty], t0);
        if (ty == 0) CHECK(h2 > h3 * 3, "valvola: soprattutto 2a armonica (%.2f vs %.2f)", h2, h3);
        if (ty == 1) CHECK(h3 > h2 * 3, "nastro: soprattutto 3a armonica (%.2f vs %.2f)", h3, h2);
        double hf = harm(e, ty == 2 ? 1000 : 9000, 0.25, nullptr, nullptr, nullptr);
        if (ty == 2) CHECK(hf < 0.05, "trasformatore: lascia puliti medi e alti (1 kHz THD %.3f%%)", hf);
        eqc_destroy(e);
    }
    {   // aria: armonica pari a livello costante e bassa, alti +2 dB
        eqc_dsp d = base(); d.air_on = 1; d.air = 1; eqc_engine *e = mk(d); double h2, f0;
        harm(e, 7000, 0.05, &h2, nullptr, &f0); double hq = h2;
        harm(e, 7000, 0.5, &h2, nullptr, nullptr); double hl = h2;
        double fl; harm(e, 1000, 0.25, nullptr, nullptr, &fl); double fh; harm(e, 16000, 0.1, nullptr, nullptr, &fh);
        printf("   aria: 2a armonica di 7 kHz %.2f%% (piano) / %.2f%% (forte); 1 kHz %.2f dB, 16 kHz %+.2f dB\n", hq, hl, fl, fh);
        CHECK(hq < 10 && hl < 10 && fabs(hq - hl) < 3, "aria: armonica leggera e uguale piano o forte (%.2f / %.2f%%)", hq, hl);
        CHECK(fabs(fl) < 0.2 && fh > 1.2 && fh < 2.6, "aria: medi uguali (%.2f dB), alti piu' aperti (%+.2f dB)", fl, fh);
        double t1 = harm(e, 1000, 0.5, nullptr, nullptr, nullptr);
        CHECK(t1 < 0.05, "aria: niente armoniche su voci e strumenti sotto 5 kHz (1 kHz %.3f%%)", t1);
        eqc_destroy(e);
    }
    {   // riverbero: coda che si spegne, stabile, ambienti diversi
        const char *rn[4] = {"stanza", "sala", "teatro", "chiesa"}; double prevT = 0;
        for (int r = 0; r < 4; r++) {
            eqc_dsp d = base(); d.rev_on = 1; d.rev_room = r; d.rev = 1; eqc_engine *e = mk(d);
            const int N = 48000 * 6; V L(N, 0.f), R(N, 0.f);
            // prima 0,1 s di silenzio (dissolvenza), poi un colpo di rumore di 10 ms
            unsigned s = 1; for (int i = 4800; i < 5280; i++) { s = s * 1664525 + 1013904223; L[i] = R[i] = (float)(((s >> 9) / 4194304.0 - 1) * 0.5); }
            for (int i = 0; i < N; i += 256) eqc_process(e, &L[i], &R[i], &L[i], &R[i], std::min(256, N - i));
            auto en = [&](int a, int b) { double x = 0; for (int i = a; i < b; i++) x += L[i] * L[i] + R[i] * R[i]; return 10 * log10(x / (b - a) + 1e-20); };
            double e1 = en(6000, 8400), t = 0; bool fin = true;
            for (int i = 0; i < N; i++) if (!std::isfinite(L[i])) fin = false;
            for (int k = 1; k < 115; k++) { if (en(6000 + k * 2400, 8400 + k * 2400) < e1 - 40) { t = k * 0.05 * 1.5; break; } }
            double tail = en(N - 4800, N);
            printf("   %s: T60 circa %.2f s, coda alla fine %.0f dB\n", rn[r], t, tail - e1);
            CHECK(fin && tail < e1 - 60, "%s: la coda si spegne e resta stabile", rn[r]);
            CHECK(r == 0 || t > prevT, "%s: piu' lungo dell'ambiente prima (%.2f s)", rn[r], t);
            prevT = t; eqc_destroy(e);
        }
    }
    {   // clic: accendo, cambio tipo/ambiente, spengo durante un seno a -6 dBFS
        eqc_dsp d = base(); eqc_engine *e = mk(d);
        const int N = 48000 * 3; V L(N), R(N); double A = 0.5;
        for (int i = 0; i < N; i++) L[i] = R[i] = (float)(A * sin(2 * M_PI * 300 * i / FS));
        double mx = 0; float p1 = 0, p2 = 0;
        for (int i = 0; i < N; i += 256) {
            int b = i / 256;
            if (b == 40) { d.sat_on = 1; d.sat = 1; d.sat_type = 0; d.air_on = 1; d.air = 1; d.rev_on = 1; d.rev = 1; d.rev_room = 1; eqc_set_dsp(e, &d); }
            if (b == 200) { d.sat_type = 1; d.rev_room = 3; eqc_set_dsp(e, &d); }
            if (b == 400) { d.sat_on = 0; d.air_on = 0; d.rev_on = 0; eqc_set_dsp(e, &d); }
            eqc_process(e, &L[i], &R[i], &L[i], &R[i], std::min(256, N - i));
            for (int k = 0; k < std::min(256, N - i); k++) { if (i > 4800) mx = std::max(mx, (double)fabs(L[i + k] - 2 * p1 + p2)); p2 = p1; p1 = L[i + k]; }
        }
        double w0 = 2 * M_PI * 300 / FS, ref = A * w0 * w0;
        printf("   differenza seconda massima %.5f (seno %.5f)\n", mx, ref);
        CHECK(mx < ref * 2.5, "accendo, cambio tipo e ambiente, spengo: nessun clic");
        eqc_destroy(e);
    }
    printf(fails ? "\n%d PROVE FALLITE\n" : "\nTUTTO OK\n", fails);
    return fails ? 1 : 0;
}
