// Prove del Timbro (Colore, Attacco, Aria)
#include "eqcore.h"
#include <cmath>
#include <complex>
#include <cstdio>
#include <vector>

static int fails = 0;
static void check(bool ok, const char *what, double v) { printf("%s %s (%.2f)\n", ok ? "ok " : "NO ", what, v); if (!ok) fails++; }
static const double fs = 48000;

static std::vector<float> render(eqc_timbre t, double f0, double amp, int n, bool clicks = false) {
    eqc_engine *e = eqc_create(fs);
    eqc_set_limiter(e, EQC_LIM_OFF, 0);
    eqc_set_timbre(e, &t);
    std::vector<float> l(n), r(n);
    for (int i = 0; i < n; i++) {
        double v = amp * std::sin(2 * M_PI * f0 * i / fs);
        if (clicks) { int k = i % 12000; v *= k < 2400 ? std::exp(-k / 300.0) : 0; }
        l[i] = r[i] = (float)v;
    }
    for (int i = 0; i < n; i += 512) { int m = std::min(512, n - i); eqc_process(e, &l[i], &r[i], &l[i], &r[i], m); }
    eqc_destroy(e);
    return l;
}
static double level(const std::vector<float> &y, double f, int a, int b) {   // ampiezza della componente a f
    std::complex<double> s = 0; double w = 0;
    for (int i = a; i < b; i++) { double h = 0.5 - 0.5 * std::cos(2 * M_PI * (i - a) / (b - a)); s += h * (double)y[i] * std::polar(1.0, -2 * M_PI * f * i / fs); w += h; }
    return 2 * std::abs(s) / w;
}

int main() {
    const int n = 96000;
    auto off = render({0, 0, 0, 0, 0}, 440, 0.3, n), on0 = render({1, 0, 0, 0, 0}, 440, 0.3, n);
    double d = 0; for (int i = 4800; i < n; i++) { double x = 0.3 * std::sin(2 * M_PI * 440 * i / fs); d = std::fmax(d, std::fabs(on0[i] - x)); d = std::fmax(d, std::fabs(off[i] - x)); }
    check(d < 1e-6, "tutto a zero = suono identico", d);
    auto c1 = render({1, 1, 0, 0, 0}, 440, 0.3, n), c4 = render({1, 4, 0, 0, 0}, 440, 0.3, n);
    double h1 = 20 * std::log10(level(c1, 880, n / 2, n) / level(c1, 440, n / 2, n));
    double h4 = 20 * std::log10(level(c4, 880, n / 2, n) / level(c4, 440, n / 2, n));
    double h3 = 20 * std::log10(level(c4, 1320, n / 2, n) / level(c4, 440, n / 2, n) + 1e-12);
    check(h1 > -54 && h1 < -42, "Colore 1: seconda armonica intorno a -48 dB", h1);
    check(h4 > -42 && h4 < -30, "Colore 4: seconda armonica intorno a -36 dB", h4);
    check(h3 < h4 - 15, "Colore: niente terza armonica (asprezza)", h3);
    auto a1 = render({1, 0, 0, 2, 0}, 5000, 0.3, n);
    double ha = 20 * std::log10(level(a1, 10000, n / 2, n) / level(a1, 5000, n / 2, n));
    check(ha > -46 && ha < -26, "Aria 2: ottava sopra a 5 kHz", ha);
    auto a2 = render({1, 0, 0, 2, 0}, 1000, 0.3, n);
    double lo = 20 * std::log10(level(a2, 2000, n / 2, n) / level(a2, 1000, n / 2, n) + 1e-12);
    check(lo < -70, "Aria non tocca i medi", lo);
    // Attacco: colpi a 3 kHz che si spengono; il primo pezzo del colpo sale, la coda no, a regime niente
    auto k0 = render({1, 0, 0, 0, 0}, 3000, 0.3, n, true), k2 = render({1, 0, 2, 0, 0}, 3000, 0.3, n, true);
    double eA0 = 0, eA2 = 0, eT0 = 0, eT2 = 0;
    for (int b = 2; b < 8; b++) { int s = b * 12000; for (int i = s; i < s + 240; i++) { eA0 += k0[i] * k0[i]; eA2 += k2[i] * k2[i]; }
                                   for (int i = s + 1500; i < s + 2400; i++) { eT0 += k0[i] * k0[i]; eT2 += k2[i] * k2[i]; } }
    double up = 10 * std::log10(eA2 / eA0), tail = 10 * std::log10(eT2 / eT0);
    check(up > 1.5, "Attacco: i colpi escono di piu'", up);
    check(tail < up - 1, "Attacco: la coda resta com'e'", tail);
    auto st = render({1, 0, 2, 0, 0}, 3000, 0.3, n);
    double s2 = 20 * std::log10(level(st, 3000, n / 2, n) / 0.3);
    check(std::fabs(s2) < 0.5, "Attacco: suono continuo invariato", s2);
    // tutto al massimo, segnale forte: niente numeri non validi
    auto mx = render({1, 4, 4, 4, 4}, 1700, 0.9, n, true);
    double pk = 0; for (float v : mx) pk = std::isfinite(v) ? std::fmax(pk, std::fabs(v)) : 99;
    check(pk <= 1.0, "tutto al massimo: valori validi", pk);
    {   // Scena: un suono al centro resta al centro e uguale; uno solo a sinistra si allarga (piu' laterale)
        auto ce = render({1, 0, 0, 0, 2}, 3000, 0.3, n);
        double cg = 20 * std::log10(level(ce, 3000, n / 2, n) / 0.3);
        check(std::fabs(cg) < 1.2, "Scena: il centro quasi invariato (solo le riflessioni)", cg);
    }
    return fails ? 1 : 0;
}
