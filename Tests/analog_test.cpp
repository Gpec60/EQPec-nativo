// Prove di armoniche, Pultec, Baxandall, nastro, filtro analogico del DAC, spettro e mappa della distorsione
#include "eqcore.h"
#include <cmath>
#include <complex>
#include <cstdio>
#include <vector>
#include <algorithm>

static int fails = 0;
static void check(bool ok, const char *what, double v) { printf("%s %s (%.2f)\n", ok ? "ok " : "NO ", what, v); if (!ok) fails++; }
static const double fs = 44100;

static eqc_analog none() { eqc_analog a = {}; a.on = 1; a.harm_order = 3; a.pul_low_f = 2; a.pul_high_f = 4; a.pul_high_bw = 5; a.pul_atten_f = 1; return a; }

static std::vector<float> render(const eqc_analog &a, double f0, double amp, int n, eqc_dac *dac = nullptr) {
    eqc_engine *e = eqc_create(fs);
    eqc_set_limiter(e, EQC_LIM_OFF, 0);
    eqc_set_analog(e, &a);
    if (dac) eqc_set_dac(e, dac);
    std::vector<float> l(n), r(n);
    for (int i = 0; i < n; i++) l[i] = r[i] = (float)(amp * std::sin(2 * M_PI * f0 * i / fs));
    for (int i = 0; i < n; i += 441) eqc_process(e, &l[i], &r[i], &l[i], &r[i], std::min(441, n - i));
    eqc_destroy(e);
    return l;
}
static double level(const std::vector<float> &y, double f) {
    const int a = (int)y.size() / 2, b = (int)y.size();
    std::complex<double> s = 0; double w = 0;
    for (int i = a; i < b; i++) { double h = 0.5 - 0.5 * std::cos(2 * M_PI * (i - a) / (b - a)); s += h * (double)y[i] * std::polar(1.0, -2 * M_PI * f * i / fs); w += h; }
    return 2 * std::abs(s) / w;
}
static double rel(const std::vector<float> &y, double f0, int n) { return 20 * std::log10(level(y, n * f0) / level(y, f0) + 1e-12); }

int main() {
    const int n = 88200;
    // neutro = identico
    { auto y = render(none(), 1000, 0.3, n); double d = 0; for (int i = 4410; i < n; i++) d = std::max(d, std::fabs(y[i] - 0.3 * std::sin(2 * M_PI * 1000 * i / fs))); check(d < 1e-6, "tutto neutro: suono identico", d); }
    // armoniche pari: 2a a -40 dB con quantita' 2, niente 3a
    { eqc_analog a = none(); a.harm_type = 1; a.harm_order = 4; a.harm_amount = 2; a.harm_decay = 6; auto y = render(a, 500, 0.3, n);
      double h2 = rel(y, 500, 2), h3 = rel(y, 500, 3), h4 = rel(y, 500, 4);
      printf("   pari: 2a %.1f 3a %.1f 4a %.1f dB\n", h2, h3, h4);
      check(h2 > -43 && h2 < -37, "pari: 2a intorno a -40 dB", h2); check(h3 < -70, "pari: niente 3a", h3); check(h4 > -55 && h4 < -49, "pari: 4a 12 dB sotto (due passi da 6)", h4); }
    { eqc_analog a = none(); a.harm_type = 2; a.harm_order = 5; a.harm_amount = 2; a.harm_decay = 6; auto y = render(a, 500, 0.3, n);
      double h2 = rel(y, 500, 2), h3 = rel(y, 500, 3), h5 = rel(y, 500, 5);
      printf("   dispari: 2a %.1f 3a %.1f 5a %.1f dB\n", h2, h3, h5);
      check(h3 > -43 && h3 < -37, "dispari: 3a intorno a -40 dB", h3); check(h2 < -70, "dispari: niente 2a", h2); check(h5 > -55 && h5 < -49, "dispari: 5a 12 dB sotto (due passi da 6)", h5); }
    // alti: niente ripiegamenti oltre Nyquist (8 kHz: solo 2a a 16 kHz)
    { eqc_analog a = none(); a.harm_type = 3; a.harm_order = 9; a.harm_amount = 4; a.harm_decay = 0; auto y = render(a, 8000, 0.3, n);
      double al = 20 * std::log10(level(y, 44100 - 24000) / level(y, 8000) + 1e-12);   // la 3a (24 kHz) ripiegherebbe a 20,1 kHz
      check(al < -70, "alti: niente armoniche ripiegate", al); }
    // Pultec: bassi piu' e meno insieme -> gobba a 60 Hz, conca sopra
    { eqc_analog a = none(); a.pul_low_boost = 6; a.pul_low_atten = 4;
      double g40 = 20 * std::log10(level(render(a, 40, 0.1, n), 40) / 0.1), g200 = 20 * std::log10(level(render(a, 200, 0.1, n), 200) / 0.1);
      printf("   Pultec: 40 Hz %+.1f dB, 200 Hz %+.1f dB\n", g40, g200);
      check(g40 > 2, "Pultec: bassi pieni", g40); check(g200 < g40 - 2, "Pultec: conca sopra ai bassi", g200); }
    { eqc_analog a = none(); a.bax_treble = 6; double g = 20 * std::log10(level(render(a, 12000, 0.1, n), 12000) / 0.1); check(g > 4.5 && g < 6.5, "Baxandall: alti +6", g); }
    // Palette: alti +6 a 18 kHz, bassi +6 a 30 Hz, medi intatti
    { eqc_analog a = none(); a.palette[0] = 6; a.palette[5] = 6;
      double g30 = 20 * std::log10(level(render(a, 30, 0.1, n), 30) / 0.1), g1k = 20 * std::log10(level(render(a, 1000, 0.1, n), 1000) / 0.1),
             g18 = 20 * std::log10(level(render(a, 18000, 0.1, n), 18000) / 0.1);
      printf("   Palette: 30 Hz %+.1f, 1 kHz %+.1f, 18 kHz %+.1f dB\n", g30, g1k, g18);
      check(g30 > 3.5 && g18 > 3.5 && std::fabs(g1k) < 0.8, "Palette: estremi su, medi intatti", g1k); }
    // nastro: un po' di 3a su segnale forte, quasi niente su segnale piano
    { eqc_analog a = none(); a.tape_on = 1; a.tape_drive = 4;
      double loud = rel(render(a, 1000, 0.7, n), 1000, 3), soft = rel(render(a, 1000, 0.05, n), 1000, 3);
      printf("   nastro: 3a %.1f dB forte, %.1f dB piano\n", loud, soft);
      check(loud > -50 && loud < -25, "nastro: saturazione morbida sul forte", loud); check(soft < loud - 20, "nastro: pulito sul piano", soft); }
    // filtro analogico del DAC: Cebysev un po' di ondulazione, Bessel cala piano
    { eqc_analog a = none();
      for (int af = 1; af <= 3; af++) {
          eqc_dac d = {1, 0, 1, 2, 0, 1, 2, 0, 24, 0, af};
          double g1 = 20 * std::log10(level(render(a, 1000, 0.3, n, &d), 1000) / 0.3), g18 = 20 * std::log10(level(render(a, 18000, 0.3, n, &d), 18000) / 0.3);
          printf("   filtro analogico %d: 1 kHz %+.2f dB, 18 kHz %+.2f dB\n", af, g1, g18);
          check(std::fabs(g1) < 0.6 && g18 > -4 && g18 < 1.5, "filtro analogico: medi intatti, alti appena toccati", g18);
      } }
    // spettro: un seno a -6 dBFS si legge a -6
    { std::vector<float> x(16384); for (int i = 0; i < 16384; i++) x[i] = (float)(0.5 * std::sin(2 * M_PI * 1000 * i / fs));
      std::vector<float> db(200); eqc_spectrum(x.data(), 16384, fs, db.data(), 200, 20, 20000);
      float mx = *std::max_element(db.begin(), db.end()); check(std::fabs(mx + 6.02) < 0.5, "spettro: seno a -6 dBFS letto giusto", mx); }
    // mappa: con armoniche pari la distorsione compare a 2x la frequenza
    { eqc_engine *e = eqc_create(fs), *sc = eqc_create(fs); eqc_set_limiter(e, EQC_LIM_OFF, 0);
      eqc_analog a = none(); a.harm_type = 1; a.harm_order = 2; a.harm_amount = 4; eqc_set_analog(e, &a);
      const int N = 16384; std::vector<float> in(N + 8820), l, r, o(N + 8820), o2(N + 8820);
      for (size_t i = 0; i < in.size(); i++) in[i] = (float)(0.3 * std::sin(2 * M_PI * 400 * i / fs));
      l = in; r = in;
      for (size_t i = 0; i < in.size(); i += 441) eqc_process(e, &l[i], &r[i], &o[i], &o2[i], (int)std::min<size_t>(441, in.size() - i));
      std::vector<float> sig(80), res(80);
      double m = eqc_distortion_map(sc, e, in.data() + 8820, o.data() + 8820, N, sig.data(), res.data(), 80, 20, 20000);
      int worst = 0; float wv = -999; for (int i = 0; i < 80; i++) if (sig[i] > -90 && res[i] - sig[i] > wv) { wv = res[i] - sig[i]; worst = i; }
      double f = 20 * std::pow(1000.0, (worst + 0.5) / 80);
      printf("   mappa: %.2f%%, peggiore a %.0f Hz\n", m, f);
      check(m > 1 && m < 6, "mappa: aggiunta misurata", m); check(f > 650 && f < 1000, "mappa: la distorsione e' all'ottava (800 Hz)", f);
      eqc_destroy(e); eqc_destroy(sc); }
    return fails ? 1 : 0;
}
