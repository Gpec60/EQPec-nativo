// 0.37.0 volume pari nella gara dei sapori, ed esportazione per CamillaDSP uguale al motore
#include "eqcore.h"
#include <cstdio>
#include <cmath>
#include <vector>
#include <complex>
static int bad = 0;
static double rbj(double fs, double f0, double g, double q, double f) {   // campana come la calcola CamillaDSP
    const double A = std::pow(10, g / 40), w = 2 * M_PI * f0 / fs, al = std::sin(w) / (2 * q), c = std::cos(w);
    std::complex<double> z = std::exp(std::complex<double>(0, -2 * M_PI * f / fs));
    return 20 * std::log10(std::abs(((1 + al * A) - 2 * c * z + (1 - al * A) * z * z) / ((1 + al / A) - 2 * c * z + (1 - al / A) * z * z)));
}
int main() {
    const double fs = 44100; const int n = 65536;
    std::vector<float> l(n), r(n); unsigned s = 7; double b = 0, b2 = 0;
    for (int i = 0; i < n; i++) {
        s = s * 1664525u + 1013904223u; b = 0.97 * b + 0.02 * ((int)s / 2147483648.0); s = s * 1664525u + 1013904223u; b2 = 0.97 * b2 + 0.02 * ((int)s / 2147483648.0);
        const double env = std::exp(-(i % 11025) / 4000.0), t = i / fs, m = 0.15 * env * (std::sin(2 * M_PI * 220 * t) + 0.5 * std::sin(2 * M_PI * 1330 * t));
        l[i] = m + b; r[i] = 0.8 * m + b2;
    }
    eqc_timbre t0{}; t0.on = 1; eqc_analog a0{}; a0.on = 1;
    double z = eqc_flavor_db(fs, l.data(), r.data(), n, &t0, &a0);
    printf("sapori spenti: %+.3f dB\n", z); if (std::fabs(z) > 0.02) bad++;
    const char *nm[6] = {"armoniche", "bassi", "sala", "colpi", "aria", "nastro"};
    for (int k = 0; k < 6; k++) {
        eqc_timbre t = t0; eqc_analog a = a0;
        if (k == 0) { a.harm_type = 1; a.harm_amount = 2.5; a.harm_order = 5; a.harm_decay = 6; }
        if (k == 1) { a.pul_low_f = 2; a.pul_low_boost = 2.5; t.colore = 1; }
        if (k == 2) t.scena = 1.5;
        if (k == 3) t.attacco = 3;
        if (k == 4) { t.aria = 1; a.pul_high_f = 4; a.pul_high_boost = 2; a.pul_high_bw = 6; }
        if (k == 5) { a.tape_on = 1; a.tape_drive = 1.5; a.tape_speed = 1; }
        double d = eqc_flavor_db(fs, l.data(), r.data(), n, &t, &a);
        // quanto cambia davvero il suono (differenza rispetto al pulito, dopo il pareggio)
        printf("%-10s volume %+.2f dB\n", nm[k], d); if (!std::isfinite(d) || std::fabs(d) > 6) bad++;
    }
    // bande come Gara 2
    double g[31] = {5,5,5,5,5,5,5,5,5,5,4,4,1,1,1,1,1,3,5,5,5,4,4,2,0,0,0,0,0,0,0}, q[31], gf[31], qe[31];
    for (double &x : q) x = 1;
    eqc_engine *e = eqc_create(fs); eqc_set_graphic_q(e, q); eqc_set_graphic(e, g);
    eqc_graphic_filters(e, gf); eqc_graphic_qs(e, qe);
    const double bf[31] = {20,25,31.5,40,50,63,80,100,125,160,200,250,315,400,500,630,800,1000,1250,1600,2000,2500,3150,4000,5000,6300,8000,10000,12500,16000,20000};
    double worst = 0;
    for (int i = 0; i < 200; i++) {
        double f = 20 * std::pow(1000.0, i / 199.0), o = 0, m = 0; eqc_response(e, &f, &o, 1);
        for (int k = 0; k < 31; k++) m += rbj(fs, bf[k], gf[k], qe[k], f);
        worst = std::fmax(worst, std::fabs(o - m));
    }
    printf("esportazione contro motore: scarto massimo %.3f dB\n", worst); if (worst > 0.1) bad++;
    printf(bad ? "ERRORI: %d\n" : "tutto ok\n", bad); return bad;
}
