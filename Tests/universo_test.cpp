// Universo: numeri noti degli eventi, continuita', altezza e ricampionamento
#include "eqcore.h"
#include <cmath>
#include <cstdio>
#include <vector>
static int bad = 0;
static void ok(bool c, const char *t) { printf("%s  %s\n", c ? "ok " : "NO ", t); if (!c) bad++; }
int main() {
    struct E { const char *n; eqc_gw g; } ev[] = {{"GW150914", {35.6, 30.6, .09, 440, 20, 0, 0}}, {"GW250114", {33.6, 32.2, .09, 403, 20, 0, 0}},
        {"GW151226", {13.7, 7.7, .09, 450, 20, 0, 0}}, {"GW190521", {85, 66, .82, 5300, 20, 0, 0}}, {"GW170817", {1.46, 1.27, .01, 40, 25, 0, 1}}};
    const double fs = 48000; eqc_gw_info I[5];
    for (int k = 0; k < 5; k++) {
        std::vector<float> a(fs * 80); std::vector<eqc_gw_point> t(80000); int nt = 0;
        int n = eqc_gw_make(&ev[k].g, fs, a.data(), a.size(), t.data(), t.size(), &nt, &I[k]); auto &i = I[k];
        printf("%s: %.2f s, da %.0f Hz a %.0f Hz, vibrazione %.0f Hz %.1f ms, finale %.1f Msol spin %.2f, energia %.2f Msol, h %.2e, v %.2f c, %.0f orbite\n", ev[k].n, i.seconds, i.f_start, i.f_peak, i.f_ring, i.tau_ms, i.m_final, i.spin, i.e_sun, i.strain, i.v_peak, i.orbits);
        double pk = 0, jf = 0, ja = 0; bool fin = true, mono = true;
        for (int j = 0; j < n; j++) { fin &= std::isfinite(a[j]); pk = std::fmax(pk, std::fabs(a[j])); }
        for (int j = 1; j < nt; j++) { jf = std::fmax(jf, (t[j].freq - t[j-1].freq) / t[j].freq); mono &= t[j].freq >= t[j-1].freq * 0.9999; ja = std::fmax(ja, std::fabs(t[j].amp - t[j-1].amp)); }
        ok(n > 0 && fin && pk > .3 && pk <= .36, "suono finito e al livello giusto");
        ok(mono, "la frequenza sale sempre"); ok(std::fabs(a[n-1]) < 1e-3 && a[0] == 0, "comincia e finisce nel silenzio");
        printf("     salto massimo in 1 ms: frequenza %.1f%%, ampiezza %.3f\n", jf * 100, ja);
    }
    ok(std::fabs(I[0].m_final - 63.1) < 1.5, "GW150914: massa finale come quella pubblicata (63,1)");
    ok(std::fabs(I[0].e_sun - 3.1) < 0.6, "GW150914: circa 3 masse solari in onde");
    ok(I[0].f_ring > 235 && I[0].f_ring < 265 && I[0].tau_ms > 3.3 && I[0].tau_ms < 4.7, "GW150914: vibrazione finale circa 250 Hz, 4 ms");
    ok(I[0].strain > 7e-22 && I[0].strain < 3e-21, "GW150914: ampiezza dell'ordine di 1e-21");
    // durata da 35 Hz alla fusione, contro la formula newtoniana (devono stare vicine)
    eqc_gw g = ev[4].g; double Mc = std::pow(g.m1 * g.m2, .6) / std::pow(g.m1 + g.m2, .2) * 1.01 * 4.925490947e-6;
    double T = 5.0 / 256 * std::pow(M_PI * I[4].f_start, -8.0 / 3) * std::pow(Mc, -5.0 / 3);
    ok(std::fabs(I[4].t_merge / T - 1) < .05, "GW170817: durata come da formula, entro il 5%");
    // ottave: stessa durata, altezza doppia
    std::vector<float> a(fs * 3), b(fs * 3); eqc_gw h = ev[0].g; int n1 = eqc_gw_make(&h, fs, a.data(), a.size(), 0, 0, 0, 0); h.octave = 1; int n2 = eqc_gw_make(&h, fs, b.data(), b.size(), 0, 0, 0, 0);
    auto zc = [](const std::vector<float> &v, int n) { int c = 0; for (int i = 1; i < n - 3000; i++) c += (v[i] > 0) != (v[i-1] > 0); return c; };
    int z1 = zc(a, n1), z2 = zc(b, n2); ok(n1 == n2 && std::abs(z2 - 2 * z1) <= 2, "un'ottava sopra: stessa durata, doppio dei cicli");
    for (double q : {1.0, 3.0, 10.0}) for (double m : {10.0, 100.0}) { eqc_gw x{m, m / q, .1, 500, 20, 0, 0}; eqc_gw_info i; int n = eqc_gw_make(&x, fs, 0, 0, 0, 0, 0, &i); if (!(n > 0 && i.seconds < 30)) { printf("m %.0f q %.0f: %d %.1f s\n", m, q, n, i.seconds); ok(false, "masse scelte a mano"); } }
    std::vector<float> s(3440), r(20000); for (int i = 0; i < 3440; i++) s[i] = std::sin(2 * M_PI * 250 * i / 16384.0);
    int m = eqc_gw_resample(s.data(), 3440, 16384, 48000, r.data(), 20000); double e = 0; for (int i = 10; i < m - 10; i++) e = std::fmax(e, std::fabs(r[i] - std::sin(2 * M_PI * 250 * i / 48000.0)));
    printf("ricampionamento: errore massimo %.1e\n", e); ok(m > 10000 && e < 1e-3, "dati veri a 48 kHz");
    printf(bad ? "ERRORI: %d\n" : "tutto bene\n", bad); return bad;
}
