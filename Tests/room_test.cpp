// 0.38.0 prove di Epidauro: convoluzione esatta, timbro e volume pari al disco, simmetria, coda, accensione senza scatti, tempo di calcolo.
#include "eqcore.h"
#include <cstdio>
#include <cstdlib>
#include <cmath>
#include <vector>
#include <chrono>
#include <complex>
#include <random>
static int bad = 0;
static void ck(bool ok, const char *w) { printf("  %s %s\n", ok ? "ok" : "NO", w); if (!ok) bad++; }
static double now() { return std::chrono::duration<double>(std::chrono::steady_clock::now().time_since_epoch()).count(); }
static double pw(const std::vector<float> &a, const std::vector<float> &b, double rho, double f, double fs) {   // potenza a f con canali simili rho
    std::complex<double> x = 0, y = 0; for (size_t i = 0; i < a.size(); i++) { auto w = std::polar(1.0, -2 * M_PI * f * i / fs); x += (double)a[i] * w; y += (double)b[i] * w; }
    return std::norm(x) + std::norm(y) + 2 * rho * std::real(x * std::conj(y));
}
int main(int argc, char **argv) {
    const char *nm[] = {"salotto", "studio", "club", "camera", "teatro", "chiesa", "epidauro"};
    double fs = argc > 1 ? atof(argv[1]) : 44100;
    std::vector<float> h[4];
    for (int i = 0; i < EQC_ROOMS; i++) {
        eqc_room r; eqc_room_preset(i, &r);
        for (auto &v : h) v.assign(700000, 0);
        eqc_room_info in; double t0 = now(); int n = eqc_room_ir(fs, &r, h[0].data(), h[1].data(), h[2].data(), h[3].data(), 700000, &in); double t1 = now();
        for (auto &v : h) v.resize(n);
        double e1 = 0, e2 = 0, c1 = 0, c2 = 0; int k80 = (int)(0.08 * fs); for (int j = 0; j < n; j++) { e1 += h[0][j] * h[0][j]; e2 += h[3][j] * h[3][j]; (j < k80 ? c1 : c2) += h[0][j] * h[0][j]; }
        double mx = 0, sum = 0; int nb = 0;   // timbro: terzi d'ottava, 5 frequenze a banda
        for (double f = 40; f < 15000; f *= 1.2599) { double p = 0; for (int q = -4; q <= 4; q++) p += (pw(h[0], h[2], .6, f * pow(2, q / 24.), fs) + pw(h[1], h[3], .6, f * pow(2, q / 24.), fs)) / 18; double d = 10 * log10(p); mx = fmax(mx, fabs(d)); sum += p; nb++; }
        printf("%-9s n %6d  calcolo %.2f s  RT %.2f s  prima rifl. %.1f ms  dir/stanza %+.1f dB  dist %.1f m  C80 %+.1f  media %+.2f dB  max %.1f dB  s/d %+.2f dB\n", nm[i], n, t1 - t0, in.rt60, in.first_ms, in.direct_db, in.dist, 10 * log10(c1 / fmax(c2, 1e-12)), 10 * log10(sum / nb), mx, 10 * log10(e1 / e2));
        ck(n > 0 && fabs(10 * log10(sum / nb)) < 0.7, "volume pari al disco"); ck(mx < 3.5, "timbro medio pari al disco");
    }
    // motore contro convoluzione diretta, blocchi irregolari
    { eqc_room r; eqc_room_preset(3, &r); for (auto &v : h) v.assign(700000, 0);
      int n = eqc_room_ir(fs, &r, h[0].data(), h[1].data(), h[2].data(), h[3].data(), 700000, nullptr);
      eqc_engine *e = eqc_create(fs); eqc_set_limiter(e, 0, 0); eqc_set_room(e, &r, fs, nullptr);
      const int N = (int)(fs * 3.2), S = (int)(fs * 1.5); std::vector<float> a(N, 0), b(N, 0), oa(N), ob(N);
      std::mt19937 g(3); std::normal_distribution<float> G(0, .02);
      for (int q : {0, 100, 5000, 20011}) { a[S + q] = .3f + G(g); b[S + q + 37] = -.2f; }
      for (int p = 0; p < N;) { int m = std::min(N - p, 64 + (int)(g() % 900)); eqc_process(e, &a[p], &b[p], &oa[p], &ob[p], m); p += m; }
      double err = 0, ref = 0;
      for (int t = S; t < N; t += 7) { double y = 0, z = 0; for (int q : {0, 100, 5000, 20011}) for (int c = 0; c < 2; c++) { int k = t - eqc_room_latency() - (S + q + (c ? 37 : 0)); if (k >= 0 && k < n) { double x = c ? b[S + q + 37] : a[S + q]; y += x * h[c * 2][k]; z += x * h[c * 2 + 1][k]; } }
          err += pow(oa[t] - y, 2) + pow(ob[t] - z, 2); ref += y * y + z * z; }
      printf("motore: errore %.1f dB\n", 10 * log10(err / ref + 1e-20)); ck(err / ref < 1e-9, "convoluzione esatta");
      eqc_destroy(e); }
    // accendo, cambio, spengo sotto un tono: niente scatti; spento = identico
    { eqc_engine *e = eqc_create(fs); eqc_set_limiter(e, 0, 0); const int N = (int)(fs * 4); std::vector<float> a(N), oa(N), ob(N);
      for (int i = 0; i < N; i++) a[i] = .2f * (float)sin(2 * M_PI * 300 * i / fs);
      int st = 0; for (int p = 0; p + 512 <= N; p += 512) { double t = p / fs; eqc_room r;
          if (st == 0 && t > .5) { eqc_room_preset(0, &r); eqc_set_room(e, &r, fs, nullptr); st++; } if (st == 1 && t > 1.5) { eqc_housekeeping(e); eqc_room_preset(5, &r); eqc_set_room(e, &r, fs, nullptr); st++; }
          if (st == 2 && t > 2.7) { eqc_housekeeping(e); eqc_set_room(e, nullptr, fs, nullptr); st++; } eqc_process(e, &a[p], &a[p], &oa[p], &ob[p], 512); }
      double j = 0; for (int i = 2000; i < N - 1000; i++) j = fmax(j, fabs(oa[i + 1] - 2 * oa[i] + oa[i - 1])); double w = .2 * pow(2 * M_PI * 300 / fs, 2);
      printf("scatto massimo %.2f volte il tono\n", j / w); ck(j < fmax(4 * w, 2e-4), "senza scatti");
      double d = 0; for (int i = N - 20000; i < N - 1000; i++) d = fmax(d, fabs(oa[i] - a[i])); ck(d < 1e-6, "spento = identico");
      eqc_destroy(e); }
    // peso: chiesa
    { eqc_room r; eqc_room_preset(5, &r); double base = 0;
      for (int k = 0; k < 2; k++) { eqc_engine *e = eqc_create(fs); if (k) eqc_set_room(e, &r, fs, nullptr); std::vector<float> a(512, .01f), o(512), o2(512); double t0 = now(), worst = 0; int nb = (int)(fs * 10 / 512);
        for (int i = 0; i < nb; i++) { double x = now(); eqc_process(e, a.data(), a.data(), o.data(), o2.data(), 512); worst = fmax(worst, now() - x); }
        double c = (now() - t0) / 10 * 100; if (!k) base = c; else { printf("peso: %.1f%% di un processore (senza %.1f%%), blocco peggiore %.2f ms su %.2f\n", c, base, worst * 1000, 512000 / fs); ck(c < 60, "ci sta"); } eqc_destroy(e); } }
    printf(bad ? "PROVE FALLITE: %d\n" : "tutto ok\n", bad); return bad ? 1 : 0;
}
