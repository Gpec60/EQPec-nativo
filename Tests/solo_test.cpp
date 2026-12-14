// 0.13.8 Solo bande: suonano solo le finestre scelte, il resto si spegne, senza clic.
// g++ -std=c++17 -O2 -ISources/EQCore/include Sources/EQCore/eqcore.cpp Tests/solo_test.cpp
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
static double level(eqc_engine *e, double f) {   // livello d'uscita (dB) di un seno a -20 dBFS, ultimo mezzo secondo
    const int N = 48000; V L(N), R(N); double A = 0.1;
    for (int i = 0; i < N; i++) L[i] = R[i] = (float)(A * sin(2 * M_PI * f * i / FS));
    for (int i = 0; i < N; i += 256) eqc_process(e, &L[i], &R[i], &L[i], &R[i], std::min(256, N - i));
    double c = 0, s = 0; for (int i = N / 2; i < N; i++) { c += L[i] * cos(2 * M_PI * f * i / FS); s += L[i] * sin(2 * M_PI * f * i / FS); }
    return 20 * log10(2 * sqrt(c * c + s * s) / (N / 2) / A + 1e-12);
}
int main() {
    eqc_engine *e = eqc_create(FS); eqc_set_limiter(e, EQC_LIM_OFF, 0);
    double lo[4] = {200, 1000, 20, 20}, hi[4] = {1000, 5000, 20000, 20000}; int use[4] = {1, 0, 0, 0};
    double a0 = level(e, 800);
    CHECK(fabs(a0) < 0.01, "spento: suono identico (%.3f dB)", a0);
    eqc_set_solo(e, 1, lo, hi, use, -1);
    double l50 = level(e, 50), l500 = level(e, 450), l8k = level(e, 8000);
    printf("   finestra 200-1000 Hz: 50 Hz %.1f, 450 Hz %.2f, 8 kHz %.1f dB\n", l50, l500, l8k);
    CHECK(l50 < -40 && l8k < -40, "fuori dalla finestra si spegne (50 Hz %.1f, 8 kHz %.1f dB)", l50, l8k);
    CHECK(fabs(l500) < 1.0, "dentro la finestra resta (450 Hz %.2f dB)", l500);
    use[1] = 1; eqc_set_solo(e, 1, lo, hi, use, -1);
    double l1k = level(e, 1000), l2k = level(e, 2200);
    CHECK(fabs(l1k) < 2.0 && fabs(l2k) < 1.0, "due finestre vicine: il confine non fa buco (1 kHz %.2f, 2,2 kHz %.2f dB)", l1k, l2k);
    eqc_set_solo(e, 1, lo, hi, use, 1);   // ascolta solo la seconda
    double s450 = level(e, 450), s2k = level(e, 2200);
    CHECK(s450 < -25 && fabs(s2k) < 1.0, "ascolta solo la 2: la 1 tace (450 Hz %.1f), la 2 suona (2,2 kHz %.2f)", s450, s2k);
    // clic: accendere e spegnere con la musica (seno 300 Hz a -6 dBFS): il salto massimo fra campioni non supera quello del seno
    eqc_set_solo(e, 0, lo, hi, use, -1);
    const int N = 96000; V L(N), R(N); double A = 0.5;
    for (int i = 0; i < N; i++) L[i] = R[i] = (float)(A * sin(2 * M_PI * 300 * i / FS));
    double mx = 0; float prev = 0, prev2 = 0;
    for (int i = 0; i < N; i += 256) {
        if (i == 24064) eqc_set_solo(e, 1, lo, hi, use, -1);
        if (i == 48128) eqc_set_solo(e, 1, lo, hi, use, 1);
        if (i == 72192) eqc_set_solo(e, 0, lo, hi, use, -1);
        eqc_process(e, &L[i], &R[i], &L[i], &R[i], 256);
        for (int k = 0; k < 256; k++) { if (i > 9600) mx = std::max(mx, (double)fabs(L[i + k] - 2 * prev + prev2)); prev2 = prev; prev = L[i + k]; }   // dopo 0,2 s: prima suona ancora la coda della prova di prima
    }
    // un clic e' a banda larga: si vede nella differenza seconda (per un seno puro e' A*w^2)
    double w0 = 2 * M_PI * 300 / FS, ref = A * w0 * w0;
    CHECK(mx < ref * 1.5, "acceso, una finestra, spento: nessun clic (differenza seconda %.5f, seno %.5f)", mx, ref);
    // finestra che si sposta mentre suona (trascinata): niente clic
    use[0] = 1; use[1] = 0; eqc_set_solo(e, 1, lo, hi, use, -1);
    for (int i = 0; i < N; i++) L[i] = R[i] = (float)(A * sin(2 * M_PI * 300 * i / FS));
    mx = 0;
    for (int i = 0; i < N; i += 256) {
        double l2[4] = {100 + 300.0 * i / N, 1000, 20, 20}, h2[4] = {600 + 2000.0 * i / N, 5000, 20000, 20000};
        eqc_set_solo(e, 1, l2, h2, use, -1);
        eqc_process(e, &L[i], &R[i], &L[i], &R[i], 256);
        for (int k = 0; k < 256; k++) { if (i > 4800) mx = std::max(mx, (double)fabs(L[i + k] - 2 * prev + prev2)); prev2 = prev; prev = L[i + k]; }
    }
    CHECK(mx < ref * 1.5, "finestra trascinata mentre suona: nessun clic (differenza seconda %.5f)", mx);
    // Bypass: il brano com'e'
    eqc_set_bypass(e, 1);
    double by = level(e, 50); CHECK(fabs(by) < 0.05, "Bypass: brano intero (50 Hz %.2f dB)", by);
    eqc_destroy(e);
    printf(fails ? "\n%d prove FALLITE\n" : "\nSolo bande: tutte le prove passate\n", fails);
    return fails ? 1 : 0;
}
