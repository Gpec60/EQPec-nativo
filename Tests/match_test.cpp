// 0.32.0 l'originale deve suonare forte come EQPec (volume percepito), e il Bypass vero restare intatto
#include "eqcore.h"
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>
using V = std::vector<float>;
static double kw(const V &x, int a, int b) {   // misura K indipendente (BS.1770 a 48 kHz)
    double z1 = 0, z2 = 0, y1 = 0, y2 = 0, s = 0;
    for (int i = 0; i < b; i++) {
        double v = x[i], o = 1.53512485958697 * v + z1; z1 = -2.69169618940638 * v + 1.69065929318241 * o + z2; z2 = 1.19839281085285 * v - 0.73248077421585 * o;
        double w = o + y1; y1 = -2 * o + 1.99004745483398 * w + y2; y2 = o - 0.99007225036621 * w;
        if (i >= a) s += w * w;
    }
    return 10 * std::log10(s / (b - a) + 1e-20);
}
int main() {
    const int fs = 48000, N = fs * 24; int fail = 0;
    V L(N), R(N); srand(5); double p1 = 0, p2 = 0;
    for (int i = 0; i < N; i++) { double w = rand() / (double)RAND_MAX * 2 - 1; p1 += .08 * (w - p1); p2 += .5 * (w - p2); L[i] = (float)(.18 * p1 + .05 * p2); R[i] = (float)(.17 * p1 - .04 * p2); }
    const eqc_dac_model *m; eqc_dac_models(&m);
    struct T { const char *n; double lev; double pal[6]; int dac; } t[] = {
        {"solo Livello -4", -4, {0, 0, 0, 0, 0, 0}, 0}, {"Livello -4, bassi +5 aria +4", -4, {2, 5, 0, 0, 0, 4}, 0},
        {"Livello -6, tagli -5", -6, {-3, -5, -2, -4, -4, 0}, 0}, {"Livello -4, DAVE, medi +4", -4, {0, 0, 0, 4, 4, 0}, 9}, {"Livello 0, medi +5 (piu' forte)", 0, {0, 3, 0, 5, 5, 0}, 0}};
    for (auto &c : t) {
        eqc_engine *e = eqc_create(fs); eqc_set_limiter(e, 0, 0); eqc_set_level(e, c.lev);
        eqc_analog a = {}; a.on = 1; std::memcpy(a.palette, c.pal, sizeof(a.palette)); eqc_set_analog(e, &a);
        if (c.dac) { eqc_dac d = m[c.dac - 1].set; d.on = 1; eqc_set_dac(e, &d); }
        eqc_set_bypass_matched(e, 1);
        V x(N), y(N);
        for (int i = 0; i < N; i += 512) { if (i == 512 * (12 * fs / 512)) eqc_set_bypass(e, 1); int k = std::min(512, N - i); eqc_process(e, &L[i], &R[i], &x[i], &y[i], k); }
        double wet = kw(x, 7 * fs, 12 * fs), dry = kw(x, 13 * fs, 23 * fs), in1 = kw(L, 7 * fs, 12 * fs), in2 = kw(L, 13 * fs, 23 * fs);
        double diff = (dry - in2) - (wet - in1); bool ok = std::fabs(diff) < 0.4;
        printf("%s %-36s EQPec %+.2f dB, originale pareggiato %+.2f dB: scarto %+.2f dB (motore dice %+.2f)\n", ok ? "ok " : "NO ", c.n, wet - in1, dry - in2, diff, eqc_bypass_match_db(e)); fail += !ok;
        // Bypass vero: identico
        eqc_set_bypass_matched(e, 0); V x2(N), y2(N); int same = 0, tot = 0, lag = -1;
        for (int i = 0; i < 4 * fs; i += 512) { int k = 512; eqc_process(e, &L[i], &R[i], &x2[i], &y2[i], k); }
        for (int l = 0; l < 4000 && lag < 0; l++) { bool q = true; for (int i = 2 * fs; i < 2 * fs + 200; i++) if (x2[i + l] != L[i]) { q = false; break; } if (q) lag = l; }
        for (int i = 2 * fs; i < 3 * fs && lag >= 0; i++) { tot++; same += x2[i + lag] == L[i]; }
        bool bit = tot && same == tot; if (!bit) { printf("NO  Bypass vero non identico\n"); fail++; }
        eqc_destroy(e);
    }
    {   // 0.35.1 brano con passaggi diversi (bassi, poi alti): quanto dice il motore dev'essere stabile e vicino alla media vera
        V a(N), b(N); double q1 = 0;
        for (int i = 0; i < N; i++) { double w = rand() / (double)RAND_MAX * 2 - 1; q1 += .02 * (w - q1); bool low = (i / (2 * fs)) % 2 == 0; a[i] = b[i] = (float)(low ? 1.2 * q1 : .05 * (w - q1)); }
        eqc_engine *e = eqc_create(fs); eqc_set_limiter(e, 0, 0); eqc_set_level(e, -2);
        eqc_analog n = {}; n.on = 1; double p[6] = {2, 5, 0, 0, 0, 0}; std::memcpy(n.palette, p, sizeof(p)); eqc_set_analog(e, &n);
        V x(N), y(N); double lo = 99, hi = -99;
        for (int i = 0; i < N; i += 512) { int k = std::min(512, N - i); eqc_process(e, &a[i], &b[i], &x[i], &y[i], k); if (i > 14 * fs) { double m2 = eqc_bypass_match_db(e); lo = std::fmin(lo, m2); hi = std::fmax(hi, m2); } }
        double real = kw(x, 2 * fs, N) - kw(a, 2 * fs, N); bool ok = hi - lo < 0.8 && std::fabs((hi + lo) / 2 - real) < 0.6;
        printf("%s passaggi diversi: motore fra %+.2f e %+.2f dB, media vera %+.2f\n", ok ? "ok " : "NO ", lo, hi, real); fail += !ok; eqc_destroy(e);
    }
    printf(fail ? "FALLITO %d\n" : "tutto ok\n", fail); return fail;
}
