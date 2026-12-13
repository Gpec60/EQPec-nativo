// 0.13.3: Elettronica e Casse si sentono? (dB e armoniche misurati) + i tre limitatori nuovi (Lento, Denso, Notte).
// g++ -std=c++17 -O2 -ISources/EQCore/include Sources/EQCore/eqcore.cpp Tests/impianto_test.cpp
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
static void run(eqc_engine *e, V &L, V &R, int blk = 256) {
    for (size_t i = 0; i < L.size(); i += blk) { int n = (int)std::min<size_t>(blk, L.size() - i); eqc_process(e, &L[i], &R[i], &L[i], &R[i], n); }
}
static double tone(const V &x, double f, int a, int b) {
    double c = 0, s = 0; for (int i = a; i < b; i++) { c += x[i] * cos(2 * M_PI * f * i / FS); s += x[i] * sin(2 * M_PI * f * i / FS); }
    return 2 * sqrt(c * c + s * s) / (b - a);
}
static double resp(eqc_engine *e, double f) { double o; eqc_response(e, &f, &o, 1); return o; }
static eqc_dsp base() { eqc_dsp d; memset(&d, 0, sizeof d); d.ceiling_db = 99; d.mac_volume = 1; return d; }
// armoniche (%) a -12 dBFS, 1 kHz
static void harm(eqc_engine *e, double &h2, double &h3) {
    const int N = 96000; V L(N), R(N); double A = pow(10, -12 / 20.0);
    for (int i = 0; i < N; i++) L[i] = R[i] = (float)(A * sin(2 * M_PI * 1000 * i / FS));
    run(e, L, R);
    double f1 = tone(L, 1000, 48000, N); h2 = 100 * tone(L, 2000, 48000, N) / f1; h3 = 100 * tone(L, 3000, 48000, N) / f1;
}
static void elec(const char *name, double h2, double h3, double bass, double bloom, double pres, double air, double zout) {
    eqc_engine *e = eqc_create(FS); eqc_set_limiter(e, EQC_LIM_OFF, 0);
    eqc_dsp d = base(); d.elec_on = 1; d.elec_amount = 1;   // finale a Intensita' 100% (valori x4 curve, x3 armoniche come l'app)
    d.elec_h2 = h2 * 3; d.elec_h3 = h3 * 3; d.elec_bass = bass * 4; d.elec_bloom = bloom * 4; d.elec_pres = pres * 4; d.elec_air = air * 4; d.elec_zout = zout;
    // come DSPData.elecCharacter: minimo 1,5 dB di curva e 0,4% di armoniche
    double span = std::max(std::max(fabs(d.elec_bass), fabs(d.elec_bloom)), std::max(fabs(d.elec_pres), fabs(d.elec_air)));
    if (span > 0.01 && span < 1.5) { double m = 1.5 / span; d.elec_bass *= m; d.elec_bloom *= m; d.elec_pres *= m; d.elec_air *= m; }
    double ht = d.elec_h2 + d.elec_h3; if (ht > 0.001 && ht < 0.4) { d.elec_h2 *= 0.4 / ht; d.elec_h3 *= 0.4 / ht; }
    eqc_set_dsp(e, &d);
    double r[5] = {resp(e, 60), resp(e, 300), resp(e, 1200), resp(e, 3000), resp(e, 12000)};
    double mn = 1e9, mx = -1e9; for (double v : r) { mn = std::min(mn, v); mx = std::max(mx, v); }
    double a2, a3; harm(e, a2, a3);
    printf("  %s: 60 Hz %+.1f · 300 Hz %+.1f · 1,2 kHz %+.1f · 3 kHz %+.1f · 12 kHz %+.1f dB | armoniche 2a %.2f%% 3a %.2f%%\n", name, r[0], r[1], r[2], r[3], r[4], a2, a3);
    CHECK(mx - mn > 1 && a2 + a3 > 0.3, "%s si sente: differenza fra le zone %.1f dB, 2a armonica %.2f%%", name, mx - mn, a2);
    eqc_destroy(e);
}
int main() {
    printf("Elettronica (finale da solo, Intensità 100%%):\n");
    elec("Triodo SE 300B", 1.0, 0.15, 1.0, 0.6, 0, -1.0, 3.0);
    elec("Audio Tekne", 0.7, 0.05, 0.3, 0.2, 0.5, 0.5, 2.0);
    elec("Accuphase", 0.05, 0.03, 0.1, 0.1, 0.0, 0.1, 0.0);
    // Casse: Dynaudio Contour (curva +-1,2 dB, nell'app sale a +-2 dB perche' sotto la soglia)
    {
        eqc_engine *e = eqc_create(FS); eqc_set_limiter(e, EQC_LIM_OFF, 0);
        eqc_dsp d = base(); d.spk_on = 1; d.spk_n = 3; double k = 2 / 1.2;
        eqc_filter f[3] = {{EQC_LOWSHELF, 120, 1.2 * k, 0.7, 1}, {EQC_PEAK, 3000, -1.2 * k, 1.0, 1}, {EQC_HIGHSHELF, 10000, -0.6 * k, 0.7, 1}};
        for (int i = 0; i < 6; i++) d.spk[i] = i < 3 ? f[i] : eqc_filter{EQC_PEAK, 1000, 0, 1, 0};
        eqc_set_dsp(e, &d);
        printf("Casse Dynaudio Contour (Intensità 100%%): 60 Hz %+.1f · 1 kHz %+.1f · 3 kHz %+.1f · 12 kHz %+.1f dB\n", resp(e, 60), resp(e, 1000), resp(e, 3000), resp(e, 12000));
        CHECK(resp(e, 60) - resp(e, 3000) > 3, "Dynaudio: bassi contro 3 kHz %.1f dB", resp(e, 60) - resp(e, 3000));
        eqc_destroy(e);
    }
    // limitatori nuovi: picco sotto la soglia, nessun salto, Notte abbassa le parti forti
    const char *nm[] = {"", "", "", "", "", "Lento", "Denso", "Notte"};
    double loudOut[8] = {0}, quietOut[8] = {0};
    for (int t = 5; t <= 7; t++) {
        eqc_engine *e = eqc_create(FS); eqc_set_limiter(e, t, -1.0);
        const int N = 6 * 48000; V L(N), R(N);
        for (int i = 0; i < N; i++) {   // 2 s piano (-30 dB), 2 s forte (+4 dB, oltre 0), 2 s piano
            double a = (i >= 2 * 48000 && i < 4 * 48000) ? 1.6 : 0.03;
            L[i] = R[i] = (float)(a * sin(2 * M_PI * 220 * i / FS) * (0.7 + 0.3 * sin(2 * M_PI * 3 * i / FS)));
        }
        run(e, L, R);
        double pk = 0, step = 0; for (int i = 1; i < N; i++) { pk = std::max(pk, (double)fabs(L[i])); step = std::max(step, (double)fabs(L[i] - L[i - 1])); }
        loudOut[t] = 20 * log10(tone(L, 220, 3 * 48000, 4 * 48000) + 1e-12); quietOut[t] = 20 * log10(tone(L, 220, 5 * 48000 + 24000, 6 * 48000) + 1e-12);
        printf("  %s: picco %.2f dBFS, salto massimo %.3f, forte %.1f dB, piano dopo %.1f dB\n", nm[t], 20 * log10(pk), step, loudOut[t], quietOut[t]);
        CHECK(pk <= pow(10, -1.0 / 20) * 1.01, "%s: picco sotto la soglia -1 dB", nm[t]);
        CHECK(step < 0.2, "%s: nessun salto brusco", nm[t]);
        eqc_destroy(e);
    }
    CHECK(loudOut[7] < loudOut[6] - 3, "Notte: le parti forti più basse di Denso (%.1f vs %.1f dB)", loudOut[7], loudOut[6]);
    CHECK(quietOut[5] < quietOut[6], "Lento: dopo il forte risale più piano di Denso (%.1f vs %.1f dB)", quietOut[5], quietOut[6]);
    printf(fails ? "\n%d PROVE FALLITE\n" : "\nTUTTE LE PROVE PASSATE\n", fails);
    return fails ? 1 : 0;
}
