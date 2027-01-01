// 0.50.2 la guardia non deve azzerare la musica forte, e deve fermare il rumore di un ponte rotto
#include "../Sources/EQCore/guard.h"
#include <cstdio>
#include <cstring>
#include <cstdint>
#include <random>
#include <vector>
#include <algorithm>
using V = std::vector<float>;
static int fails = 0;
static void ck(bool ok, const char *s) { std::printf("%s %s\n", ok ? "ok " : "NO ", s); if (!ok) fails++; }
struct Out { int oldHits = 0, hits = 0; double first = -1; };
static Out run(const V &L, const V &R, double fs, int n) {
    Out o; eqguard::Guard g; float a = L[0], b = R[0];
    for (size_t i = 0; i + n <= L.size(); i += n) {
        unsigned long j = 0, w = 0, ow = 0;
        for (int t = 0; t < n; t++) { float l = L[i + t], r = R[i + t];
            if (eqguard::Guard::wild(l) || eqguard::Guard::wild(r)) w++;
            if (std::fabs(l) > 2 || std::fabs(r) > 2) ow++;
            if (std::fabs(l - a) > .5f || std::fabs(r - b) > .5f) { j++; }
            a = l; b = r; }
        if (j >= 3 && (j * 8 >= (unsigned long)n || ow >= 2)) o.oldHits++;
        if (g.bad(n, j, w, fs)) { if (!o.hits++) o.first = (i + n) / fs; }
    }
    return o;
}
int main() {
    std::mt19937 r(7); std::normal_distribution<float> N(0, 1); std::uniform_real_distribution<float> U(-1, 1);
    for (double fs : {44100.0, 48000.0, 96000.0}) for (int n : {256, 512, 1024}) {
        const int T = (int)(fs * 8); V l(T), q(T); char s[160];
        // disco forte: colpi larghissimi di rumore ogni mezzo secondo, tagliati a 0 dBFS, sopra un basso
        for (int t = 0; t < T; t++) { double x = std::fmod(t / fs, 0.5), e = 0.6 * std::exp(-x / 0.08), b = .3 * std::sin(6.2832 * 50 * t / fs);
            l[t] = std::max(-1.f, std::min(1.f, (float)(b + e * N(r)))); q[t] = std::max(-1.f, std::min(1.f, (float)(b + e * N(r)))); }
        Out a = run(l, q, fs, n);
        std::snprintf(s, sizeof s, "%.0f/%d colpi forti: prima %d falsi allarmi, adesso %d", fs, n, a.oldHits, a.hits); ck(a.hits == 0 && a.oldHits > 0, s);
        // ponte rotto 1: byte a caso letti come numeri
        for (int t = 0; t < T; t++) { uint32_t u = r(); std::memcpy(&l[t], &u, 4); u = r(); std::memcpy(&q[t], &u, 4); }
        a = run(l, q, fs, n); std::snprintf(s, sizeof s, "%.0f/%d dati a caso: fermati dopo %.0f ms", fs, n, a.first * 1000); ck(a.first > 0 && a.first <= n / fs + 1e-9, s);
        // ponte rotto 2: rumore pieno dentro 0 dBFS
        for (int t = 0; t < T; t++) { l[t] = U(r); q[t] = U(r); }
        a = run(l, q, fs, n); std::snprintf(s, sizeof s, "%.0f/%d rumore pieno: fermato dopo %.0f ms", fs, n, a.first * 1000); ck(a.first > 0 && a.first < 0.23, s);
        std::fill(l.begin(), l.end(), NAN); q = l; a = run(l, q, fs, n); ck(a.first > 0 && a.first <= n / fs + 1e-9, "non numeri: fermati subito");
    }
    std::printf(fails ? "FALLITI %d\n" : "tutto bene\n", fails); return fails != 0;
}
