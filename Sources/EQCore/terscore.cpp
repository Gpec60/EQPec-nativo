#include "tersite_core.h"
#include "tersite.h"
#include <algorithm>
#include <cmath>
#include <complex>
#include <memory>
#include <vector>
typedef std::complex<double> C; typedef std::vector<double> V;
static double db(double p) { return p > 1e-14 ? 10 * std::log10(p) : -140; }
struct FFT {
    int n; std::vector<C> w; std::vector<int> rev;
    explicit FFT(int N) : n(N), w(N / 2), rev(N) {
        for (int i = 0; i < N / 2; i++) w[i] = std::polar(1.0, -2 * M_PI * i / N);
        int b = 0; while ((1 << b) < N) b++;
        for (int i = 0; i < N; i++) { int r = 0; for (int k = 0; k < b; k++) if (i >> k & 1) r |= 1 << (b - 1 - k); rev[i] = r; }
    }
    void run(std::vector<C> &a, bool inv) const {
        for (int i = 0; i < n; i++) if (i < rev[i]) std::swap(a[i], a[rev[i]]);
        for (int L = 2; L <= n; L <<= 1) for (int i = 0; i < n; i += L) for (int k = 0; k < L / 2; k++) {
            C t = a[i + k + L / 2] * (inv ? std::conj(w[k * (n / L)]) : w[k * (n / L)]);
            a[i + k + L / 2] = a[i + k] - t; a[i + k] += t;
        }
        if (inv) for (auto &x : a) x /= n;
    }
};
struct Bq { double b0, b1, b2, a1, a2, z1 = 0, z2 = 0; double run(double x) { double y = b0 * x + z1; z1 = b1 * x - a1 * y + z2; z2 = b2 * x - a2 * y; return y; } };
static Bq kshelf(double fs) { double K = std::tan(M_PI * 1681.974450955533 / fs), Q = 0.7071752369554196, Vh = std::pow(10, 3.999843853973347 / 20), Vb = std::pow(Vh, 0.4996667741545416), a0 = 1 + K / Q + K * K; return {(Vh + Vb * K / Q + K * K) / a0, 2 * (K * K - Vh) / a0, (Vh - Vb * K / Q + K * K) / a0, 2 * (K * K - 1) / a0, (1 - K / Q + K * K) / a0}; }
static Bq khp(double fs) { double K = std::tan(M_PI * 38.13547087602444 / fs), Q = 0.5003270373238773, a0 = 1 + K / Q + K * K; return {1, -2, 1, 2 * (K * K - 1) / a0, (1 - K / Q + K * K) / a0}; }
static Bq notch(double f, double q, double fs) { double w = 2 * M_PI * f / fs, al = std::sin(w) / (2 * q), a0 = 1 + al, c = std::cos(w); return {1 / a0, -2 * c / a0, 1 / a0, -2 * c / a0, (1 - al) / a0}; }
static double aw(double f) { double f2 = f * f; return 2.0 + 20 * std::log10(148693636.0 * f2 * f2 / ((f2 + 424.36) * std::sqrt((f2 + 11599.29) * (f2 + 544496.41)) * (f2 + 148693636.0))); }
double ters_band_hz(int i) { return 1000 * std::pow(10, (i - 16) / 10.0); }
static double pct(V v, double p) { if (v.empty()) return -140; size_t k = std::min(v.size() - 1, (size_t)(p * v.size())); std::nth_element(v.begin(), v.begin() + k, v.end()); return v[k]; }

static double lufs(const float *l, const float *r, long n, double fs) {
    const long H = (long)(0.1 * fs); V ms;
    Bq a[2] = {kshelf(fs), kshelf(fs)}, b[2] = {khp(fs), khp(fs)}; double s = 0; long c = 0;
    for (long i = 0; i < n; i++) { double x = b[0].run(a[0].run(l[i])), y = b[1].run(a[1].run(r[i])); s += x * x + y * y; if (++c == H) { ms.push_back(s / H); s = 0; c = 0; } }
    V bl; for (size_t i = 0; i + 4 <= ms.size(); i++) bl.push_back((ms[i] + ms[i + 1] + ms[i + 2] + ms[i + 3]) / 4);
    auto gate = [&](double th) { double q = 0; long k = 0; for (double v : bl) if (-0.691 + db(v) > th) { q += v; k++; } return k ? -0.691 + db(q / k) : -99.0; };
    double g = gate(-70); return g <= -99 ? -99 : gate(g - 10);
}
int ters_analyze(const float *l, const float *r, long n, double fs, ters_report *o) {
    *o = ters_report(); if (n < 2048 || fs < 8000) return 1;
    o->seconds = n / fs; double pk = 0; for (long i = 0; i < n; i++) pk = std::max(pk, (double)std::max(std::fabs(l[i]), std::fabs(r[i])));
    o->peak_db = 2 * db(pk); o->lufs = lufs(l, r, n, fs);
    { V b; const long H = (long)(0.05 * fs); for (long i = 0; i + H <= n; i += H) { double s = 0; for (long k = i; k < i + H; k++) s += 0.5 * ((double)l[k] * l[k] + (double)r[k] * r[k]); b.push_back(db(s / H)); } o->noise_db = pct(b, 0.1); o->speech_db = pct(b, 0.95); }
    for (int c = 0; c < 2; c++) {
        const float *x = c ? r : l;
        if (c) { bool same = true; for (long i = 0; i < n && same; i += 7) same = l[i] == r[i]; if (same) break; }   // mono: si conta una volta
        auto d = std::make_unique<tersite::Declip>(); d->init(fs); double y, q; for (long i = 0; i < n + tersite::kD; i++) { d->budget = 0; d->tick(i < n ? x[i] : 0, y, q); }
        o->clips += (int)d->found; o->clip_worst_db = std::max(o->clip_worst_db, d->worst);
    }
    // spettro: finestre lunghe, al massimo 1500 distribuite su tutto il file
    int N = 8192; while (N < fs * 0.65) N *= 2; if (n < N) { while (N > n) N /= 2; }
    FFT f(N); const int B = N / 2; const long hop = std::max((long)N / 2, (n - N) / 1500 + 1); V win(N); double wp = 0; for (int i = 0; i < N; i++) { win[i] = 0.5 - 0.5 * std::cos(2 * M_PI * i / N); wp += win[i] * win[i]; }
    std::vector<std::vector<float>> fr; V avg(B, 0.0); std::vector<C> a(N); V aW(B); for (int k = 1; k < B; k++) aW[k] = std::pow(10, aw(k * fs / N) / 10);
    for (long s = 0; s + N <= n; s += hop) {
        for (int i = 0; i < N; i++) a[i] = C(l[s + i] * win[i], r[s + i] * win[i]);
        f.run(a, false); std::vector<float> p(B); double ea = 0;
        for (int k = 1; k < B; k++) { double v = (std::norm(a[k]) + std::norm(a[N - k])) / (N * wp) / 2; p[k] = (float)v; avg[k] += v; ea += v * aW[k]; }
        o->max_a_db = fr.empty() ? db(ea) : std::max(o->max_a_db, db(ea)); fr.push_back(std::move(p));
    }
    double all = 0, alla = 0; for (int k = 1; k < B; k++) { avg[k] /= fr.size(); all += avg[k]; alla += avg[k] * aW[k]; }
    o->level_db = db(all); o->level_a_db = db(alla);
    for (int i = 0; i < TERS_BANDS; i++) { double c = ters_band_hz(i), lo = c / std::pow(10, .05), hi = c * std::pow(10, .05), s = 0, sa = 0; for (int k = std::max(1, (int)std::ceil(lo * N / fs)); k < B && k * fs / N < hi; k++) { s += avg[k]; sa += avg[k] * aW[k]; } o->band_db[i] = db(s); o->band_a_db[i] = db(sa); }
    // toni sempre presenti: anche nei momenti piu' silenziosi escono dal resto
    if (fr.size() >= 6) {
        V lowp(B, -140.0), t(fr.size()); for (int k = 1; k < B; k++) { for (size_t j = 0; j < fr.size(); j++) t[j] = fr[j][k]; lowp[k] = db(pct(t, 0.2)); }
        struct T { double hz, d; }; std::vector<T> ts; const int R = std::max(12, (int)(25 * N / fs));
        for (int k = std::max(3, (int)(30 * N / fs)); k < B - 3 && k * fs / N < 12000; k++) {
            if (!(lowp[k] > lowp[k - 1] && lowp[k] >= lowp[k + 1]) || lowp[k] < -110) continue;
            V nb; for (int j = std::max(1, k - R); j <= std::min(B - 1, k + R); j++) if (std::abs(j - k) > 3) nb.push_back(lowp[j]);
            double ex = lowp[k] - pct(nb, 0.5); if (ex < 14) continue;
            double y0 = lowp[k - 1], y1 = lowp[k], y2 = lowp[k + 1], de = 0.5 * (y0 - y2) / (y0 - 2 * y1 + y2 - 1e-12); ts.push_back({(k + de) * fs / N, ex});
        }
        std::sort(ts.begin(), ts.end(), [](const T &x, const T &y) { return x.d > y.d; });
        for (auto &x : ts) if (o->tones < TERS_TONES) { o->tone_hz[o->tones] = x.hz; o->tone_db[o->tones++] = x.d; }
        for (int m : {50, 60}) { int c = 0; for (int i = 0; i < o->tones; i++) for (int h = 1; h <= 6; h++) if (std::fabs(o->tone_hz[i] - m * h) < 1.2 && !(m == 60 && h == 5) && !(m == 50 && h == 6)) c++; if (c && !o->hum) o->hum = m; }
    }
    return 0;
}
static void denoise(float *l, float *r, long n, double fs, double cut, void (*pg)(double, void *), void *ctx) {
    int N = 1024; while (N < fs * 0.03) N *= 2; const int H = N / 4, B = N / 2 + 1; FFT f(N); V w(N); for (int i = 0; i < N; i++) w[i] = std::sqrt(0.5 - 0.5 * std::cos(2 * M_PI * i / N)); std::vector<C> a(N);
    auto grab = [&](long s) { for (int i = 0; i < N; i++) { long k = s + i; a[i] = k >= 0 && k < n ? C(l[k] * w[i], r[k] * w[i]) : C(0, 0); } f.run(a, false); };
    auto pw = [&](int k) { int m = (N - k) % N; return 0.5 * (std::norm(a[k]) + std::norm(a[m])); };
    // il fondo: per ogni frequenza, il livello dei momenti piu' silenziosi (media di 6 finestre vicine)
    const long tot = n / H, step = std::max(1L, tot / 6 / 1200); std::vector<V> v(B);
    for (long g = 0; (g + 1) * 6 * H + N <= n; g += step) { V s(B, 0.0); for (int j = 0; j < 6; j++) { grab((g * 6 + j) * H); for (int k = 0; k < B; k++) s[k] += pw(k) / 6; } for (int k = 0; k < B; k++) v[k].push_back(s[k]); }
    if (v[0].size() < 5) return;
    V nz(B); for (int k = 0; k < B; k++) nz[k] = pct(v[k], 0.1) * 1.5 + 1e-18;
    V sm(B); for (int k = 0; k < B; k++) { double s = 0; int c = 0; for (int j = std::max(0, k - 2); j <= std::min(B - 1, k + 2); j++) { s += nz[j]; c++; } sm[k] = s / c; } nz = sm;
    const double fl = std::pow(10, -cut / 20); V pr(B, 0.0), G(B), oL(N, 0.0), oR(N, 0.0); std::vector<float> yl(n), yr(n);
    for (long s = -N + H, c = 0; s < n; s += H, c++) {
        grab(s);
        for (int k = 0; k < B; k++) { double ga = std::min(1000.0, pw(k) / nz[k]), xi = 0.96 * pr[k] + 0.04 * std::max(0.0, ga - 1), g = xi / (1 + xi); G[k] = std::max(fl, g); pr[k] = g * g * ga; }
        for (int k = 0; k < B; k++) { double g = (G[std::max(0, k - 1)] + 2 * G[k] + G[std::min(B - 1, k + 1)]) / 4; a[k] *= g; if (k > 0 && k < N / 2) a[N - k] *= g; }
        f.run(a, true);
        for (int i = 0; i < N; i++) { oL[i] += a[i].real() * w[i] / 2; oR[i] += a[i].imag() * w[i] / 2; }
        for (int i = 0; i < H; i++) { long k = s + i; if (k >= 0 && k < n) { yl[k] = (float)oL[i]; yr[k] = (float)oR[i]; } }
        std::copy(oL.begin() + H, oL.end(), oL.begin()); std::fill(oL.end() - H, oL.end(), 0.0); std::copy(oR.begin() + H, oR.end(), oR.begin()); std::fill(oR.end() - H, oR.end(), 0.0);
        if (pg && c % 200 == 0) pg(0.3 + 0.6 * std::max(0.0, (double)s / n), ctx);
    }
    std::copy(yl.begin(), yl.end(), l); std::copy(yr.begin(), yr.end(), r);
}
int ters_process(float *l, float *r, long n, double fs, const ters_opts *o, double *gain, void (*pg)(double, void *), void *ctx) {
    if (gain) *gain = 0; if (n < 2048 || fs < 8000) return 1;
    ters_report rep; if (o->tones) ters_analyze(l, r, n, fs, &rep);
    if (pg) pg(0.1, ctx);
    if (o->declip) for (float *x : {l, r}) {
        auto d = std::make_unique<tersite::Declip>(); d->init(fs); double y, q;
        for (long i = 0; i < n + tersite::kD; i++) { d->budget = 9; d->tick(i < n ? x[i] : 0, y, q); if (i >= tersite::kD) x[i - tersite::kD] = (float)y; }
    }
    if (pg) pg(0.25, ctx);
    if (o->tones) for (int t = 0; t < rep.tones; t++) for (float *x : {l, r}) { double h = rep.tone_hz[t]; Bq b = notch(h, std::max(8.0, std::min(60.0, h / 4)), fs); for (long i = 0; i < n; i++) x[i] = (float)b.run(x[i]); }
    if (pg) pg(0.3, ctx);
    if (o->noise) denoise(l, r, n, fs, o->noise == 1 ? 6 : o->noise == 2 ? 12 : 18, pg, ctx);
    double g = 1; if (o->level) { double u = lufs(l, r, n, fs); if (u > -70) g = std::pow(10, std::max(-24.0, std::min(24.0, -16 - u)) / 20); }
    const double top = std::pow(10, -1 / 20.0); double pk = 0; for (long i = 0; i < n; i++) pk = std::max(pk, (double)std::max(std::fabs(l[i]), std::fabs(r[i])));
    if (!o->level) { if (pk > 1) g = top / pk; }   // le punte ricostruite passano lo 0: si abbassa tutto, senza schiacciare
    else if (pk * g > top) {   // limitatore con anticipo: 5 ms
        const int W = std::max(8, (int)(0.005 * fs)); std::vector<float> m(n); std::vector<long> q(n); size_t h = 0, e = 0;
        auto need = [&](long i) { double p = std::max(std::fabs(l[i]), std::fabs(r[i])) * g; return p > top ? top / p : 1.0; }; std::vector<float> v(n); for (long i = 0; i < n; i++) v[i] = (float)need(i);
        for (long i = 0, j = 0; i < n; i++) { for (; j < n && j <= i + W; j++) { while (e > h && v[q[e - 1]] >= v[j]) e--; q[e++] = j; } while (q[h] < i - W) h++; m[i] = v[q[h]]; }
        double s = 0; for (long i = -W; i <= W; i++) s += m[std::max(0L, std::min(n - 1, i))];
        for (long i = 0; i < n; i++) { double k = g * s / (2 * W + 1); l[i] = (float)(l[i] * k); r[i] = (float)(r[i] * k); s += m[std::min(n - 1, i + W + 1)] - m[std::max(0L, i - W)]; }
        for (long i = 0; i < n; i++) { l[i] = (float)std::max(-top, std::min(top, (double)l[i])); r[i] = (float)std::max(-top, std::min(top, (double)r[i])); }
        if (gain) *gain = 20 * std::log10(g); if (pg) pg(1, ctx); return 0;
    }
    if (g != 1) for (long i = 0; i < n; i++) { l[i] = (float)(l[i] * g); r[i] = (float)(r[i] * g); }
    if (gain) *gain = 20 * std::log10(g);
    if (pg) pg(1, ctx);
    return 0;
}
