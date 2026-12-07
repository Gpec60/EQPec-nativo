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
    double g[EQC_BANDS] = {0}; g[17] = 6;  // 1 kHz +6
    eqc_set_graphic(e, g);
    double t = tone(e, 1000); CHECK(fabs(t - 6) < 0.3, "1k +6 -> %.2f", t);
    double f[1] = {1000}, o[1]; eqc_response(e, f, o, 1); CHECK(fabs(o[0] - 6) < 0.3, "risposta %.2f", o[0]);
    eqc_set_bypass(e, 1); t = tone(e, 1000); CHECK(fabs(t) < 0.01, "bypass non pulito %.3f", t);
    eqc_set_bypass(e, 0);
    eqc_filter pk = {EQC_PEAK, 3000, -4, 2, 1}; eqc_set_param(e, &pk, 1, -2);
    g[17] = 0; eqc_set_graphic(e, g);
    t = tone(e, 3000); CHECK(fabs(t + 6) < 0.3, "profilo 3k -4 + pre -2 -> %.2f", t);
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
