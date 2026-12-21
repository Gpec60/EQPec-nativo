// Prove del misuratore di dinamica (DR)
#include "eqcore.h"
#include <cmath>
#include <cstdio>
#include <vector>
static int fails = 0;
static void check(bool ok, const char *what, double v) { printf("%s %s (%.2f)\n", ok ? "ok " : "NO ", what, v); if (!ok) fails++; }
static void block(std::vector<float> &b, double rms, double pk) { for (int k = 0; k < 2; k++) { b.push_back(0); } size_t i = b.size() - 2; b.resize(i); 
    float v[8] = {(float)rms, (float)rms, (float)rms, (float)rms, (float)pk, (float)pk, (float)pk, (float)pk}; b.insert(b.end(), v, v + 8); }
int main() {
    std::vector<float> s;   // seno costante: picco = rms*sqrt2 -> DR 0
    for (int i = 0; i < 20; i++) block(s, 0.5, 0.5);
    check(std::fabs(eqc_dr(s.data(), 20, 0)) < 0.01, "seno costante: DR 0", eqc_dr(s.data(), 20, 0));
    std::vector<float> m;   // musica con dinamica: picchi a 1, volume medio forte 0.2 -> DR 14
    for (int i = 0; i < 30; i++) block(m, i % 5 == 0 ? 0.2 : 0.05, i % 7 == 0 ? 1.0 : 0.6);
    double d = eqc_dr(m.data(), 30, 0);
    check(std::fabs(d - 20 * std::log10(1.0 / 0.2)) < 0.01, "dinamica ampia: DR 14", d);
    std::vector<float> few; for (int i = 0; i < 3; i++) block(few, 0.3, 0.9);
    check(eqc_dr(few.data(), 3, 0) < 0, "troppo pochi blocchi: nessun valore", eqc_dr(few.data(), 3, 0));
    std::vector<float> q; for (int i = 0; i < 10; i++) block(q, i < 5 ? 0.0 : 0.3, i < 5 ? 0.0 : 0.6);
    check(eqc_dr(q.data(), 10, 0) > 5.9 && eqc_dr(q.data(), 10, 0) < 6.1, "il silenzio non conta", eqc_dr(q.data(), 10, 0));
    {   // stesso brano, ma l'uscita cambia volume a meta' (Livello che si muove): niente compressione
        std::vector<float> g;
        for (int i = 0; i < 30; i++) { double ri = i % 5 == 0 ? 0.2 : 0.05, pi = i % 7 == 0 ? 1.0 : 0.6, k = i < 15 ? 0.5 : 1.0;
            float v[8] = {(float)ri, (float)ri, (float)(ri * k), (float)(ri * k), (float)pi, (float)pi, (float)(pi * k), (float)(pi * k)}; g.insert(g.end(), v, v + 8); }
        double dd = eqc_dr_delta(g.data(), 30), d2 = eqc_dr(g.data(), 30, 1) - eqc_dr(g.data(), 30, 0);
        check(std::fabs(dd) < 0.01, "volume che cambia: nessuna compressione", dd);
        printf("   (il DR semplice avrebbe detto %.1f)\n", d2);
    }
    {   // uscita con i picchi schiacciati di 6 dB: compressione vera
        std::vector<float> g;
        for (int i = 0; i < 30; i++) { double ri = i % 5 == 0 ? 0.2 : 0.05, pi = 0.6;
            float v[8] = {(float)ri, (float)ri, (float)ri, (float)ri, (float)pi, (float)pi, (float)(pi / 2), (float)(pi / 2)}; g.insert(g.end(), v, v + 8); }
        double dd = eqc_dr_delta(g.data(), 30);
        check(dd < -5.9 && dd > -6.1, "picchi schiacciati di 6 dB: -6", dd);
    }
    return fails ? 1 : 0;
}
