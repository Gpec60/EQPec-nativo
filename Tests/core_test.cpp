// Prova del core: si compila con clang++ -std=c++17 -O2 -ISources/EQCore/include Sources/EQCore/eqcore.cpp Tests/core_test.cpp
#include "eqcore.h"
#include <cmath>
#include <cstdio>
#include <vector>
#include <chrono>
static int fails = 0;
#define CHECK(c, ...) do { if (!(c)) { fails++; printf("FALLITO: " __VA_ARGS__); printf("\n"); } } while (0)
static double rms_db(const std::vector<float> &v, size_t from) {
    double s = 0; for (size_t i = from; i < v.size(); i++) s += v[i] * v[i];
    return 10 * log10(s / (v.size() - from) + 1e-30);
}
static double tone(eqc_engine *e, double f, float amp = 0.1f) {
    const int N = 48000; std::vector<float> L(N), R(N);
    for (int i = 0; i < N; i++) L[i] = R[i] = amp * (float)sin(2 * M_PI * f * i / 48000);
    for (int i = 0; i < N; i += 256) eqc_process(e, &L[i], &R[i], &L[i], &R[i], N - i < 256 ? N - i : 256);
    return rms_db(L, 24000) - 20 * log10(amp / sqrt(2.0));
}
int main() {
    eqc_engine *e = eqc_create(48000);
    CHECK(fabs(tone(e, 1000)) < 0.01, "piatto non trasparente");
    // EQ piatto: uscita identica all'ingresso, campione per campione (rumore + musica finta)
    {
        for (double fs : {44100.0, 48000.0}) {
            eqc_engine *f = eqc_create(fs);
            const int N = 44100; std::vector<float> L(N), R(N), L0, R0;
            unsigned x = 1;
            for (int i = 0; i < N; i++) { x = x * 1664525u + 1013904223u; L[i] = ((x >> 9) / 8388608.0f - 1) * 0.5f + 0.3f * (float)sin(i * 0.01); R[i] = -L[i] * 0.7f; }
            L0 = L; R0 = R;
            for (int i = 0; i < N; i += 300) eqc_process(f, &L[i], &R[i], &L[i], &R[i], N - i < 300 ? N - i : 300);
            double maxd = 0; for (int i = 0; i < N; i++) maxd = fmax(maxd, fmax(fabs(L[i] - L0[i]), fabs(R[i] - R0[i])));
            CHECK(maxd == 0, "piatto a %.0f Hz non identico: diff %.3g", fs, maxd);
            double fr[6] = {20, 50, 100, 1000, 10000, 20000}, o[6]; eqc_response(f, fr, o, 6);
            for (int k = 0; k < 6; k++) CHECK(fabs(o[k]) < 1e-9, "risposta piatta %.0f Hz = %.3g dB", fr[k], o[k]);
            // bande mosse e poi rimesse a 0: torna identico
            double g[EQC_BANDS] = {0}; g[2] = 8; g[5] = 6; eqc_set_graphic(f, g);
            for (int i = 0; i < N; i += 300) eqc_process(f, &L0[i], &R0[i], &L0[i], &R0[i], N - i < 300 ? N - i : 300);
            for (double &v : g) v = 0; eqc_set_graphic(f, g); eqc_set_level(f, 0);
            std::vector<float> a(4800, 0.25f), b(4800, -0.25f), a0 = a;
            for (int r = 0; r < 20; r++) { a = a0; b = a0; for (auto &v : b) v = -v; eqc_process(f, a.data(), b.data(), a.data(), b.data(), 4800); }
            double md = 0; for (size_t i = 0; i < a.size(); i++) md = fmax(md, fabs(a[i] - a0[i]));
            CHECK(md < 1e-6, "dopo il reset non torna identico: %.3g", md);
            eqc_destroy(f);
        }
    }
    double g[EQC_BANDS] = {0}; g[17] = 6;  // 1 kHz +6
    eqc_set_graphic(e, g);
    double t = tone(e, 1000); CHECK(fabs(t - 6) < 0.3, "1k +6 -> %.2f", t);
    double f[1] = {1000}, o[1]; eqc_response(e, f, o, 1); CHECK(fabs(o[0] - 6) < 0.3, "risposta %.2f", o[0]);
    eqc_set_bypass(e, 1); t = tone(e, 1000); CHECK(fabs(t) < 0.01, "bypass non pulito %.3f", t);
    eqc_set_bypass(e, 0);
    eqc_filter pk = {EQC_PEAK, 3000, -4, 2, 1}; eqc_set_param(e, &pk, 1, -2);
    g[17] = 0; eqc_set_graphic(e, g);
    t = tone(e, 3000); CHECK(fabs(t + 6) < 0.3, "profilo 3k -4 + pre -2 -> %.2f", t);
    // curva come nella foto di Giuseppe: liscia, passa per i cursori, ondulazione piccola
    {
        eqc_engine *f = eqc_create(44100);
        double gg[EQC_BANDS] = {-5,-4.5,-4.5,-4,-3.5,-3.5,-3,-1.5,-1,-1,-0.5,-0.5,-0.5,1,1,1,1,3,2,2,2.5,2.5,3,3,3,3.5,3.5,3,4,2,1};
        eqc_set_graphic(f, gg);
        double maxerr = 0, ripple = 0;
        for (int i = 0; i < EQC_BANDS; i++) { double fr[1] = {eqc_band_freq(i)}, o[1]; eqc_response(f, fr, o, 1); maxerr = fmax(maxerr, fabs(o[0] - gg[i])); }
        // tra due bande la curva non deve uscire dall'intervallo dei due cursori di piu' di 0.3 dB
        for (int i = 0; i < EQC_BANDS - 2; i++) for (int k = 1; k < 8; k++) {  // fino a 16 kHz
            double fr[1] = {eqc_band_freq(i) * pow(eqc_band_freq(i + 1) / eqc_band_freq(i), k / 8.0)}, o[1]; eqc_response(f, fr, o, 1);
            double lo = fmin(gg[i], gg[i + 1]), hi = fmax(gg[i], gg[i + 1]);
            ripple = fmax(ripple, fmax(lo - o[0], o[0] - hi));
        }
        auto c0 = std::chrono::steady_clock::now();
        for (int r = 0; r < 20; r++) { gg[r % 31] += 0.5; eqc_set_graphic(f, gg); }
        double cms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - c0).count() / 20;
        printf("calcolo curva: %.1f ms per movimento\n", cms);
        printf("curva: errore ai cursori %.2f dB, ondulazione %.2f dB\n", maxerr, ripple);
        CHECK(maxerr < 0.2, "curva non passa per i cursori: %.2f", maxerr);
        CHECK(ripple < 0.3, "ondulazione %.2f dB", ripple);
        eqc_destroy(f);
    }
    eqc_set_level(e, -3); t = tone(e, 100); CHECK(fabs(t + 5) < 0.2, "livello -> %.2f", t);
    // 20 Hz con Q alto: stabilita' e precisione
    eqc_set_param(e, nullptr, 0, 0); eqc_set_level(e, 0); g[0] = 12; eqc_set_graphic(e, g);
    t = tone(e, 20); CHECK(fabs(t - 12) < 0.5, "20 Hz +12 -> %.2f", t);
    // costo: 48 kHz stereo, blocchi da 128
    std::vector<float> L(128, 0.01f), R(128, 0.01f);
    auto t0 = std::chrono::steady_clock::now();
    for (int i = 0; i < 375 * 10; i++) eqc_process(e, L.data(), R.data(), L.data(), R.data(), 128);
    double ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - t0).count();
    printf("10 s di audio elaborati in %.1f ms (%.2f%% di un core)\n", ms, ms / 100.0);
    eqc_destroy(e);
    printf(fails ? "%d prove fallite\n" : "tutte le prove passate\n", fails);
    return fails ? 1 : 0;
}
