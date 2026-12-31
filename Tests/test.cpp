#include "tersite_core.h"
#include <chrono>
#include <cmath>
#include <cstdio>
#include <random>
#include <vector>
#include <algorithm>
typedef std::vector<float> F; static int fails = 0; const double FS = 48000;
#define CHECK(c, ...) do { if (!(c)) { fails++; printf("FALLITO: " __VA_ARGS__); printf("\n"); } } while (0)
static F voice(int N) { std::mt19937 g(3); std::uniform_real_distribution<double> u(0, 1); F x(N, 0.f); int t = 4000; while (t < N) { int len = 6000 + u(g) * 9000; double f = 110 + u(g) * 60, F1 = 350 + u(g) * 500, F2 = 1000 + u(g) * 1300; for (int i = 0; i < len && t + i < N; i++) { double e = sin(M_PI * i / len); e *= e; for (int h = 1; h < 30; h++) { double q = f * h * (1 + .03 * sin(i / 3000.)); double a = exp(-pow((q - F1) / 180, 2)) + .5 * exp(-pow((q - F2) / 250, 2)) + .02; x[t + i] += .12 * e * a * sin(2 * M_PI * f * h * i / FS); } } t += len + u(g) * 9000; if (u(g) < .25) t += 20000; } return x; }
static double err(const F &a, const F &b, double *lagless = nullptr) { double s = 0, e = 0; for (size_t i = 0; i < a.size(); i++) { s += a[i] * a[i]; e += (a[i] - b[i]) * (double)(a[i] - b[i]); } return 10 * log10(s / (e + 1e-30)); }
static void show(const char *n, const ters_report &r) { printf("%-22s picco %.1f  LUFS %.1f  dB(A)fs %.1f  fondo %.1f  forte %.1f  picchi tagliati %d  rete %d  toni", n, r.peak_db, r.lufs, r.level_a_db, r.noise_db, r.speech_db, r.clips, r.hum); for (int i = 0; i < r.tones; i++) printf(" %.1f(+%.0f)", r.tone_hz[i], r.tone_db[i]); puts(""); }
int main() {
    const int N = 48000 * 40; std::mt19937 g(5); std::normal_distribution<double> nd; F v = voice(N); ters_report r;
    { F s(N); for (int i = 0; i < N; i++) s[i] = (float)(pow(10, -23 / 20.) * sin(2 * M_PI * 1000 * i / FS)); ters_analyze(s.data(), s.data(), N, FS, &r); printf("taratura: seno 1 kHz stereo a -23 dBFS = %.2f LUFS (atteso -23.0), livello %.2f, dB(A) %.2f\n", r.lufs, r.level_db, r.level_a_db); CHECK(fabs(r.lufs + 23) < .15, "LUFS"); CHECK(fabs(r.level_db + 26.01) < .1 && fabs(r.level_a_db + 26.01) < .1, "livello"); }
    ters_analyze(v.data(), v.data(), N, FS, &r); show("voce pulita", r); CHECK(r.clips == 0 && r.hum == 0, "falsi sulla voce pulita");
    F q = v; double y = 0; for (int i = 0; i < N; i++) { y += .3 * (nd(g) - y); q[i] += (float)(.012 * y + .006 * sin(2 * M_PI * 50 * i / FS) + .004 * sin(2 * M_PI * 150 * i / FS) + .004 * sin(2 * M_PI * 1237 * i / FS)); }
    ters_analyze(q.data(), q.data(), N, FS, &r); show("rumore+ronzio+ventola", r); CHECK(r.hum == 50, "rete non trovata"); bool f = false; for (int i = 0; i < r.tones; i++) f |= fabs(r.tone_hz[i] - 1237) < 1; CHECK(f, "ventola non trovata");
    for (int k = 1; k <= 3; k++) { F L = q, R = q; ters_opts o = {0, 1, k, 0}; auto t = std::chrono::steady_clock::now(); double gd; ters_process(L.data(), R.data(), N, FS, &o, &gd, nullptr, nullptr); double s = std::chrono::duration<double>(std::chrono::steady_clock::now() - t).count(); ters_report z; ters_analyze(L.data(), R.data(), N, FS, &z); printf("  pulizia %d: fedelta' alla voce vera %.1f -> %.1f dB, fondo %.1f -> %.1f, forte %.1f, %.1f s per 40 s\n", k, err(v, q), err(v, L), r.noise_db, z.noise_db, z.speech_db, s); CHECK(err(v, L) > err(v, q) + 2, "pulizia %d non aiuta", k); }
    { F L = v, R = v; ters_opts o = {1, 1, 0, 0}; ters_process(L.data(), R.data(), N, FS, &o, nullptr, nullptr, nullptr); double e = err(v, L); printf("voce sana, picchi+toni accesi: uguale a %.0f dB\n", e); CHECK(e > 90, "voce sana toccata"); }
    { float pk = 0; for (float x : v) pk = std::max(pk, std::fabs(x)); F c = v; for (float &x : c) x = (float)std::max(-.5 * pk, std::min(.5 * pk, (double)x)); ters_analyze(c.data(), c.data(), N, FS, &r); show("voce tagliata di 6 dB", r); CHECK(r.clips > 20, "picchi non trovati"); F L = c, R = c; ters_opts o = {1, 0, 0, 0}; ters_process(L.data(), R.data(), N, FS, &o, nullptr, nullptr, nullptr); printf("  fedelta' %.1f -> %.1f dB\n", err(v, c), err(v, L)); CHECK(err(v, L) > err(v, c) + 1, "declip"); }
    { F L = v, R = v; for (float &x : L) x *= .1f; R = L; ters_opts o = {0, 0, 0, 1}; double gd; ters_process(L.data(), R.data(), N, FS, &o, &gd, nullptr, nullptr); ters_analyze(L.data(), R.data(), N, FS, &r); printf("volume: %+.1f dB -> %.1f LUFS, picco %.2f\n", gd, r.lufs, r.peak_db); CHECK(fabs(r.lufs + 16) < 1.5 && r.peak_db < -.95, "volume"); }
    printf(fails ? "%d fallite\n" : "tutto bene\n", fails); return fails != 0;
}
