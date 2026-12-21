// Convoluzione partizionata uniforme (overlap-save, blocchi di 256 campioni, FFT 512).
// Tutta la memoria si prepara nel thread interfaccia; il thread audio non alloca mai.
#pragma once
#include <complex>
#include <vector>
#include <cmath>
#include <cstring>

namespace eqconv {

typedef std::complex<double> cpx;
const int B = 256, N = 512, NB = B + 1;

struct FFT {
    int n = 0;
    std::vector<int> rev;
    std::vector<cpx> tw;
    void init(int size) {
        n = size; rev.assign(n, 0); tw.resize(n / 2);
        int lg = 0; while ((1 << lg) < n) lg++;
        for (int i = 0; i < n; i++) { int r = 0; for (int b = 0; b < lg; b++) if (i & (1 << b)) r |= 1 << (lg - 1 - b); rev[i] = r; }
        for (int k = 0; k < n / 2; k++) tw[k] = std::polar(1.0, -2 * M_PI * k / n);
    }
    void run(cpx *a, bool inv) const {
        for (int i = 0; i < n; i++) if (i < rev[i]) std::swap(a[i], a[rev[i]]);
        for (int len = 2; len <= n; len <<= 1) {
            int step = n / len, h = len / 2;
            for (int i = 0; i < n; i += len)
                for (int j = 0; j < h; j++) {
                    cpx w = inv ? std::conj(tw[j * step]) : tw[j * step];
                    cpx u = a[i + j], v = a[i + j + h] * w;
                    a[i + j] = u + v; a[i + j + h] = u - v;
                }
        }
        if (inv) { double s = 1.0 / n; for (int i = 0; i < n; i++) a[i] *= s; }
    }
};

struct IR {
    int P = 0, nch = 1;
    std::vector<cpx> H;      // [nch][P][NB]
    std::vector<cpx> fdl;    // [2][P][NB] spettri degli ingressi passati
    int fpos = 0, pos = 0;
    double prev[2][B] = {}, inb[2][B] = {}, outb[2][B] = {};
    cpx X[N], Y[N];
    const FFT *fft = nullptr;

    // ritorna l'uscita di B campioni fa e accoda l'ingresso
    inline void tick(double xl, double xr, double &yl, double &yr) {
        yl = outb[0][pos]; yr = outb[1][pos];
        inb[0][pos] = xl; inb[1][pos] = xr;
        if (++pos == B) { pos = 0; block(); }
    }
    void block() {
        for (int ch = 0; ch < 2; ch++) {
            for (int i = 0; i < B; i++) { X[i] = cpx(prev[ch][i], 0); X[B + i] = cpx(inb[ch][i], 0); prev[ch][i] = inb[ch][i]; }
            fft->run(X, false);
            cpx *slot = &fdl[((size_t)ch * P + fpos) * NB];
            for (int j = 0; j < NB; j++) slot[j] = X[j];
            const cpx *h = &H[(size_t)(nch == 2 ? ch : 0) * P * NB];
            double yr[NB] = {}, yi[NB] = {};
            for (int k = 0; k < P; k++) {
                int idx = fpos - k; if (idx < 0) idx += P;
                const double *x = reinterpret_cast<const double *>(&fdl[((size_t)ch * P + idx) * NB]);
                const double *hk = reinterpret_cast<const double *>(h + (size_t)k * NB);
                for (int j = 0; j < NB; j++) {   // moltiplicazione complessa scritta a mano (veloce)
                    double ar = x[2 * j], ai = x[2 * j + 1], br = hk[2 * j], bi = hk[2 * j + 1];
                    yr[j] += ar * br - ai * bi; yi[j] += ar * bi + ai * br;
                }
            }
            for (int j = 0; j < NB; j++) Y[j] = cpx(yr[j], yi[j]);
            for (int j = 1; j < B; j++) Y[N - j] = std::conj(Y[j]);
            fft->run(Y, true);
            for (int i = 0; i < B; i++) outb[ch][i] = Y[B + i].real();
        }
        if (++fpos == P) fpos = 0;
    }
};

// prepara la risposta (thread interfaccia). Normalizzata: il guadagno massimo in frequenza e' 1.
inline IR *make_ir(const FFT &fft, const float *l, const float *r, int len) {
    IR *ir = new IR();
    ir->fft = &fft;
    if (len <= 0 || !l) return ir;
    ir->nch = r ? 2 : 1;
    // valori non validi nel file: diventano zero
    std::vector<float> cl(l, l + len), cr;
    if (r) cr.assign(r, r + len);
    for (float &v : cl) if (!std::isfinite(v)) v = 0;
    for (float &v : cr) if (!std::isfinite(v)) v = 0;
    l = cl.data(); r = r ? cr.data() : nullptr;
    // normalizzazione con una FFT lunga
    int big = 1; while (big < len) big <<= 1; big *= 2;
    FFT fb; fb.init(big);
    std::vector<cpx> t(big);
    double mx = 1e-12;
    for (int ch = 0; ch < ir->nch; ch++) {
        const float *s = ch ? r : l;
        for (int i = 0; i < big; i++) t[i] = i < len ? cpx(s[i], 0) : cpx(0, 0);
        fb.run(t.data(), false);
        for (int i = 0; i <= big / 2; i++) mx = std::fmax(mx, std::abs(t[i]));
    }
    if (mx < 1e-6) { ir->nch = 1; return ir; }   // risposta muta: niente convoluzione
    double g = 1.0 / mx;
    ir->P = (len + B - 1) / B;
    ir->H.assign((size_t)ir->nch * ir->P * NB, cpx(0, 0));
    ir->fdl.assign((size_t)2 * ir->P * NB, cpx(0, 0));
    std::vector<cpx> a(N);
    for (int ch = 0; ch < ir->nch; ch++) {
        const float *s = ch ? r : l;
        for (int k = 0; k < ir->P; k++) {
            for (int i = 0; i < N; i++) { int src = k * B + i; a[i] = (i < B && src < len) ? cpx(s[src] * g, 0) : cpx(0, 0); }
            fft.run(a.data(), false);
            for (int j = 0; j < NB; j++) ir->H[((size_t)ch * ir->P + k) * NB + j] = a[j];
        }
    }
    return ir;
}

}  // namespace eqconv
