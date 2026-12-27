// DAC virtuale in tempo reale (0.14.0), dalle idee di DACsim: sovracampionamento con filtro di ricostruzione,
// arrotondamento a 16 bit (dither, noise shaping), scala di pesi con errori (binaria o segmentata con DEM), filtro e ritorno.
// Thread audio: nessun lock, nessuna allocazione. La configurazione si prepara nel thread interfaccia.
#ifndef EQC_DAC_H
#define EQC_DAC_H
#include <atomic>
#include <cmath>
#include <cstring>
#include <algorithm>
#include <vector>
#include <complex>
#if defined(__x86_64__)
#include <immintrin.h>
#elif defined(__aarch64__)
#include <arm_neon.h>
#endif

namespace eqdac {

const int kMaxP = 1024;               // ritardo massimo (campioni alla frequenza d'ingresso)
const int kMaxOsr = 16;
const double kHr = 0.70794578;        // -3 dB di margine interno (come i DAC con headroom digitale)
const int kM2 = 24;                   // secondo passo: 24 campioni a x2 (12 d'ingresso)
const int kRingUp = 2048;             // > kMaxP + 1
const int kRingDn = 2048;
const int kFix = 600;                 // 0.48.2 ritardo sempre uguale (campioni d'ingresso): >= il ritardo del filtro piu' lungo
const int kPad = 1024;                // anello del ritardo fisso (potenza di 2, > kFix)             // > 80 * kMaxOsr + 1 (decimatore breve)

struct Cfg {
    int on, listen, osr, P, Pd, D, filter, shape, dither, conv, bits, sh, half, stage;
    double a2, a3, b3;                // stadio d'uscita: 2a e 3a armonica, 3a solo sui bassi (trasformatore)
    double kLow, kHf, kDc;           // poli: banda bassa del trasformatore, alti dello stadio, blocco della continua
    int af, naf; double afg;          // filtro analogico d'uscita (alla frequenza sovracampionata): tipo, quanti biquad, guadagno
    int nch; double chq[2][5];        // carattere
    double ab[3][5];                  // b0 b1 b2 a1 a2
    double noise;                     // rumore del convertitore (LSB)
    bool curve; double outN;          // 0.21.0 armoniche su misura; rumore in uscita (ampiezza della somma di due casuali)
    double jitR, jitP, jitW;          // 0.18.0 jitter dell'orologio: casuale (s rms), periodico (s di picco), pulsazione periodica per campione sovracampionato
    double fo;                        // frequenza sovracampionata
    double top;                       // 2^bits - 1
    std::vector<float> up;            // osr fasi x (P+1)
    // 0.21.0 filtri lunghi in due passi: prima x2 col filtro lungo (meta' dei campioni sono gia' esatti), poi x2 -> osr con uno corto.
    // Stessa risposta e stesso ritardo, circa un settimo dei conti
    int two, P1; float g0; std::vector<float> h1, h2;   // h1: P1+1 coefficienti; h2: osr/2 fasi x (kM2+1)
    std::vector<float> dn;            // Pd*osr+1 coefficienti (decimatore Kaiser breve)
    double lowA[1024], lowB[1024];    // bit bassi (bits-4), in due meta'
    double high[16];                  // 4 bit alti, scala binaria
    double cum[31];                   // 4 bit alti, 15 elementi uguali (somma cumulata, due giri)
};

inline float dot(const float *a, const float *b, int n) {
    int i = 0; float s = 0;
#if defined(__x86_64__)
    __m128 s0 = _mm_setzero_ps(), s1 = _mm_setzero_ps(), s2 = _mm_setzero_ps(), s3 = _mm_setzero_ps();
    for (; i + 16 <= n; i += 16) {
        s0 = _mm_add_ps(s0, _mm_mul_ps(_mm_loadu_ps(a + i), _mm_loadu_ps(b + i)));
        s1 = _mm_add_ps(s1, _mm_mul_ps(_mm_loadu_ps(a + i + 4), _mm_loadu_ps(b + i + 4)));
        s2 = _mm_add_ps(s2, _mm_mul_ps(_mm_loadu_ps(a + i + 8), _mm_loadu_ps(b + i + 8)));
        s3 = _mm_add_ps(s3, _mm_mul_ps(_mm_loadu_ps(a + i + 12), _mm_loadu_ps(b + i + 12)));
    }
    float t[4]; _mm_storeu_ps(t, _mm_add_ps(_mm_add_ps(s0, s1), _mm_add_ps(s2, s3)));
    s = t[0] + t[1] + t[2] + t[3];
#elif defined(__aarch64__)
    float32x4_t s0 = vdupq_n_f32(0), s1 = vdupq_n_f32(0);
    for (; i + 8 <= n; i += 8) {
        s0 = vfmaq_f32(s0, vld1q_f32(a + i), vld1q_f32(b + i));
        s1 = vfmaq_f32(s1, vld1q_f32(a + i + 4), vld1q_f32(b + i + 4));
    }
    s = vaddvq_f32(vaddq_f32(s0, s1));
#endif
    for (; i < n; i++) s += a[i] * b[i];
    return s;
}

#if defined(__x86_64__)
__attribute__((target("avx"))) inline float dot_avx(const float *a, const float *b, int n) {
    int i = 0;
    __m256 s0 = _mm256_setzero_ps(), s1 = _mm256_setzero_ps(), s2 = _mm256_setzero_ps(), s3 = _mm256_setzero_ps();
    for (; i + 32 <= n; i += 32) {
        s0 = _mm256_add_ps(s0, _mm256_mul_ps(_mm256_loadu_ps(a + i), _mm256_loadu_ps(b + i)));
        s1 = _mm256_add_ps(s1, _mm256_mul_ps(_mm256_loadu_ps(a + i + 8), _mm256_loadu_ps(b + i + 8)));
        s2 = _mm256_add_ps(s2, _mm256_mul_ps(_mm256_loadu_ps(a + i + 16), _mm256_loadu_ps(b + i + 16)));
        s3 = _mm256_add_ps(s3, _mm256_mul_ps(_mm256_loadu_ps(a + i + 24), _mm256_loadu_ps(b + i + 24)));
    }
    __m256 s = _mm256_add_ps(_mm256_add_ps(s0, s1), _mm256_add_ps(s2, s3));
    float t[8]; _mm256_storeu_ps(t, s);
    float r = t[0] + t[1] + t[2] + t[3] + t[4] + t[5] + t[6] + t[7];
    for (; i < n; i++) r += a[i] * b[i];
    return r;
}
inline bool has_avx() { static const bool v = __builtin_cpu_supports("avx"); return v; }
inline float dotx(const float *a, const float *b, int n) { return has_avx() ? dot_avx(a, b, n) : dot(a, b, n); }
#else
inline float dotx(const float *a, const float *b, int n) { return dot(a, b, n); }
#endif

// FFT complessa (radice 2), per il filtro a fase minima: si calcola una volta, nel thread interfaccia
inline void fft(std::vector<std::complex<double>> &a, bool inv) {
    const size_t n = a.size();
    for (size_t i = 1, j = 0; i < n; i++) { size_t bit = n >> 1; for (; j & bit; bit >>= 1) j ^= bit; j ^= bit; if (i < j) std::swap(a[i], a[j]); }
    for (size_t len = 2; len <= n; len <<= 1) {
        double ang = 2 * M_PI / len * (inv ? 1 : -1);
        std::complex<double> wl(std::cos(ang), std::sin(ang));
        for (size_t i = 0; i < n; i += len) { std::complex<double> w(1); for (size_t j = 0; j < len / 2; j++) { auto u = a[i + j], v = a[i + j + len / 2] * w; a[i + j] = u + v; a[i + j + len / 2] = u - v; w *= wl; } }
    }
    if (inv) for (auto &x : a) x /= (double)n;
}
// stessa risposta in ampiezza, tutta l'energia subito: niente pre-eco prima dei colpi (metodo del cepstro)
inline std::vector<double> minphase(const std::vector<double> &h) {
    size_t n = 1; while (n < h.size() * 8) n <<= 1;
    std::vector<std::complex<double>> a(n);
    for (size_t i = 0; i < h.size(); i++) a[i] = h[i];
    fft(a, false);
    for (auto &x : a) x = std::log(std::max(std::abs(x), 1e-9));
    fft(a, true);                                   // cepstro reale
    for (size_t i = 1; i < n / 2; i++) { a[i] *= 2.0; a[n - i] = 0; }
    fft(a, false);
    for (auto &x : a) x = std::exp(x);
    fft(a, true);
    std::vector<double> r(h.size());
    double s = 0; for (size_t i = 0; i < r.size(); i++) { r[i] = a[i].real(); s += r[i]; }
    for (double &v : r) v /= s;
    return r;
}

inline double bessel0(double x) { double s = 1, t = 1; for (int k = 1; k < 40; k++) { t *= (x / (2 * k)) * (x / (2 * k)); s += t; } return s; }

// generatore deterministico (stesso mondo = stessi errori)
struct Rng {
    unsigned long long s;
    double uni() { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return (double)(s >> 11) * (1.0 / 9007199254740992.0); }
    // 0.40.5 quasi gaussiano e molto piu' leggero: somma di quattro numeri a caso presi da un'estrazione sola (media 0, varianza 1)
    double gaussFast() {
        s ^= s << 13; s ^= s >> 7; s ^= s << 17;
        const int t = (int)(s >> 48) + (int)((s >> 32) & 65535) + (int)((s >> 16) & 65535) + (int)(s & 65535);
        return (t * (1.0 / 65536.0) - 2.0) * 1.7320508075688772;
    }
    double gauss() { double u = uni(), v = uni(); return std::sqrt(-2 * std::log(u + 1e-300)) * std::cos(2 * M_PI * v); }
};

// filtro: 0 breve (Kaiser 640), 1 WTA 2048, 2 WTA 8192, 3 sinc troncata 8192  (coefficienti riferiti a x8)
inline void lpBiquad(double *k, double fo, double f0, double q) {
    f0 = std::min(f0, 0.4 * fo);
    double w = 2 * M_PI * f0 / fo, cw = std::cos(w), al = std::sin(w) / (2 * q), a0 = 1 + al;
    k[0] = (1 - cw) / 2 / a0; k[1] = (1 - cw) / a0; k[2] = (1 - cw) / 2 / a0; k[3] = -2 * cw / a0; k[4] = (1 - al) / a0;
}
inline void lpFirst(double *k, double fo, double f0) {
    double K = std::tan(M_PI * std::min(f0, 0.4 * fo) / fo);
    k[0] = K / (1 + K); k[1] = K / (1 + K); k[2] = 0; k[3] = (K - 1) / (K + 1); k[4] = 0;
}

inline void rbjBq(double *k, int type, double fs, double f0, double gdb, double q) {   // 0 picco, 1 scaffale alto, 2 scaffale basso
    f0 = std::min(f0, 0.45 * fs);
    double A = std::pow(10.0, gdb / 40.0), w = 2 * M_PI * f0 / fs, cw = std::cos(w), sw = std::sin(w), al = sw / (2 * q), sA = 2 * std::sqrt(A) * al;
    double b0, b1, b2, a0, a1, a2;
    if (type == 0) { b0 = 1 + al * A; b1 = -2 * cw; b2 = 1 - al * A; a0 = 1 + al / A; a1 = -2 * cw; a2 = 1 - al / A; }
    else if (type == 1) { b0 = A * ((A + 1) + (A - 1) * cw + sA); b1 = -2 * A * ((A - 1) + (A + 1) * cw); b2 = A * ((A + 1) + (A - 1) * cw - sA);
                          a0 = (A + 1) - (A - 1) * cw + sA; a1 = 2 * ((A - 1) - (A + 1) * cw); a2 = (A + 1) - (A - 1) * cw - sA; }
    else { b0 = A * ((A + 1) - (A - 1) * cw + sA); b1 = 2 * A * ((A - 1) - (A + 1) * cw); b2 = A * ((A + 1) - (A - 1) * cw - sA);
           a0 = (A + 1) + (A - 1) * cw + sA; a1 = -2 * ((A - 1) + (A + 1) * cw); a2 = (A + 1) + (A - 1) * cw - sA; }
    k[0] = b0 / a0; k[1] = b1 / a0; k[2] = b2 / a0; k[3] = a1 / a0; k[4] = a2 / a0;
}

inline Cfg *make(double fs, int on, int listen, int filter, int conv, double amount, int world, int shape, int dither, int bits, int stage, int afilter = 0, int character = 0,
                 int os = 0, double h2 = 0, double h3 = 0, double noiseDb = 0, double jitPs = 0) {
    Cfg *c = new Cfg();
    // carattere (stile selettore dell'Hugo): piccole differenze sugli alti, dopo il ritorno alla frequenza d'ingresso
    c->nch = 0;
    switch (std::max(0, std::min(3, character))) {
        case 1: rbjBq(c->chq[0], 1, fs, 8000, -1.0, 0.6); rbjBq(c->chq[1], 2, fs, 120, 0.5, 0.6); c->nch = 2; break;   // caldo
        case 2: rbjBq(c->chq[0], 0, fs, 4000, 0.8, 0.9); c->nch = 1; break;                                            // incisivo
        case 3: rbjBq(c->chq[0], 1, fs, 12000, -2.0, 0.6); c->nch = 1; break;                                          // morbido
    }
    // stadio analogico d'uscita (livelli da apparecchio vero: a -6 dBFS le armoniche stanno tra -40 e -70 dB)
    const bool linOnly = stage >= 10;   // 0.16.1 riferimento della misura: stadio senza le sue curvature (resta il taglio della continua)
    if (linOnly) stage -= 10;
    c->stage = std::max(0, std::min(4, stage));
    c->a2 = c->a3 = c->b3 = 0; double fhf = 0.45 * fs;
    switch (c->stage) {
        // 0.14.9: molto piu' delicati. Con musica densa e forte (master moderni) l'aggiunta resta sotto l'1%, come gli apparecchi veri
        case 1: c->a3 = -0.0005; break;                                  // op-amp: pulito, un filo di 3a
        case 2: c->a2 = 0.003; c->a3 = -0.0015; fhf = 40000; break;      // transistor classe A: 2a e 3a, morbido
        case 3: c->a2 = 0.007; c->a3 = -0.0007; fhf = 30000; break;      // valvola: 2a dominante, alti appena tondi
        case 4: c->b3 = -0.025; c->a2 = 0.001; fhf = 25000; break;       // trasformatore: i bassi si "addensano", alti dolci
    }
    c->curve = h2 > 0 || h3 > 0;
    if (c->curve) {   // x + a2 x^2 + a3 x^3: a fondo scala la 2a vale a2/2 e la 3a a3/4
        c->a2 = 2 * std::min(5.0, std::max(0.0, h2)) / 100; c->a3 = -4 * std::min(5.0, std::max(0.0, h3)) / 100;
    }
    c->outN = noiseDb < 0 ? std::pow(10.0, std::max(-200.0, noiseDb) / 20) * 0.70710678 * 2.4494897 : 0.0;
    if (linOnly) { c->a2 = c->a3 = c->b3 = 0; c->outN = 0; }
    c->kLow = 1.0 - std::exp(-2 * M_PI * 150.0 / fs);
    c->kHf = 1.0 - std::exp(-2 * M_PI * std::min(fhf, 0.45 * fs) / fs);
    c->kDc = 1.0 - std::exp(-2 * M_PI * 3.0 / fs);   // 0.16.1 3 Hz, come il condensatore di uscita di un DAC vero: si assesta in fretta
    // filtro analogico d'uscita: lavora sul segnale sovracampionato, come il filtro vero dopo il convertitore
    c->af = std::max(0, std::min(3, afilter)); c->naf = 0; c->afg = 1;
    {   // 0.21.0 il NOS si calcola sempre a x8 (ogni campione tenuto fermo), gli altri come si sceglie
        int x = filter == 6 ? 8 : os >= 16 ? 16 : os >= 8 ? 8 : os >= 4 ? 4 : os >= 2 ? 2 : 8;
        c->osr = std::max(2, fs <= 50000 ? x : fs <= 100000 ? x / 2 : x / 4);
    }
    {
        const double fo = fs * c->osr;
        if (c->af == 1) { lpBiquad(c->ab[0], fo, 40000 * 1.2736, 0.5773); c->naf = 1; }                        // Bessel 2o ordine: dolce, attacchi intatti
        else if (c->af == 2) { lpFirst(c->ab[0], fo, 30000); lpBiquad(c->ab[1], fo, 30000, 1.0); c->naf = 2; } // Butterworth 3o: piatto, poi giu'
        else if (c->af == 3) { lpBiquad(c->ab[0], fo, 0.5286 * 24000, 0.7845); lpBiquad(c->ab[1], fo, 0.9932 * 24000, 3.559); c->naf = 2; }   // Cebysev 4o, 1 dB di ondulazione
    }   // solo per la continua della 2a armonica: sotto l'udibile, fase intatta
    c->bits = bits >= 24 ? 24 : bits >= 20 ? 20 : bits == 14 ? 14 : 16;
    c->on = on; c->listen = listen; c->filter = filter; c->conv = conv; c->shape = shape; c->dither = dither;
    // 0 breve, 1 WTA 2048, 2 WTA 8192, 3 sinc 8192, 4 fase minima (2048), 5 lento, 6 NOS (nessun sovracampionamento)
    c->P = filter == 0 ? 80 : filter == 1 || filter == 4 ? 256 : filter == 5 ? 32 : filter == 6 ? 2 : kMaxP;
    const int N = c->P * c->osr, mid = N / 2;
    std::vector<double> h(N + 1);
    double sum = 0;
    for (int k = 0; k <= N; k++) {
        double x = (double)(k - mid) / c->osr;
        double v = k == mid ? 1.0 : std::sin(M_PI * x) / (M_PI * x);
        double r = (double)k / N, q = 2 * r - 1;
        if (filter == 0) v *= bessel0(10.0 * std::sqrt(std::max(0.0, 1 - q * q))) / bessel0(10.0);
        else if (filter == 5) {   // lento: corto e dolce, la parte alta scende piano (meno "squillo" del filtro)
            double x2 = x * 0.85;
            v = (k == mid ? 1.0 : std::sin(M_PI * x2) / (M_PI * x2)) * bessel0(4.0 * std::sqrt(std::max(0.0, 1 - q * q))) / bessel0(4.0);
        } else if (filter == 6) v = (k >= mid - c->osr / 2 && k < mid + c->osr / 2) ? 1.0 : 0.0;   // ogni campione tenuto fermo
        else if (filter != 3) {   // piatto al centro, dissolvenza a coseno solo sui bordi (35%)
            const double a = 0.35, l = a / 2;
            if (r < l) v *= 0.5 * (1 + std::cos(2 * M_PI / a * (r - l)));
            else if (r > 1 - l) v *= 0.5 * (1 + std::cos(2 * M_PI / a * (r - 1 + l)));
        }
        h[k] = v; sum += v;
    }
    for (double &v : h) v /= sum;
    int peak = mid;
    if (filter == 4) { h = minphase(h); peak = (int)(std::max_element(h.begin(), h.end(), [](double x, double y) { return std::fabs(x) < std::fabs(y); }) - h.begin()); }
    {   // ritorno alla frequenza d'ingresso: Kaiser breve (stop ~100 dB). Il suono del filtro scelto e' nell'interpolazione,
        // come nel DAC vero; qui serve solo a riportare il segnale, e costa 13 volte meno del filtro lungo.
        c->Pd = 80; const int Nd = c->Pd * c->osr, md = Nd / 2; double sd = 0;
        std::vector<double> g(Nd + 1);
        for (int k = 0; k <= Nd; k++) {
            double x = (double)(k - md) / c->osr, q = 2.0 * k / Nd - 1;
            g[k] = (k == md ? 1.0 : std::sin(M_PI * x) / (M_PI * x)) * bessel0(10.0 * std::sqrt(std::max(0.0, 1 - q * q))) / bessel0(10.0);
            sd += g[k];
        }
        c->dn.resize(Nd + 1);
        for (int k = 0; k <= Nd; k++) c->dn[k] = (float)(g[k] / sd);
        c->D = (int)std::lround((double)peak / c->osr) + c->Pd / 2;
    }
    c->up.assign((size_t)c->osr * (c->P + 1), 0.f);
    for (int p = 0; p < c->osr; p++)
        for (int j = 0; j <= c->P; j++) {   // coefficienti al contrario: il prodotto scorre dal campione piu' vecchio
            int k = p + j * c->osr;
            if (k <= N) c->up[(size_t)p * (c->P + 1) + (c->P - j)] = (float)(h[k] * c->osr);
        }
    c->two = (filter >= 1 && filter <= 3 && c->osr >= 4) ? 1 : 0; c->P1 = 0; c->g0 = 1;
    if (c->two) {
        const int P1 = c->P - kM2 / 2, N1 = P1 * 2, m1 = P1, R = c->osr / 2;   // stesso ritardo del filtro in un passo solo
        c->P1 = P1;
        std::vector<double> a(N1 + 1); double s1 = 0;
        for (int k = 0; k <= N1; k++) {
            const double x = (k - m1) / 2.0, r = (double)k / N1;
            double v = k == m1 ? 1.0 : std::sin(M_PI * x) / (M_PI * x);
            if (filter != 3) {
                const double al = 0.35, l = al / 2;
                if (r < l) v *= 0.5 * (1 + std::cos(2 * M_PI / al * (r - l)));
                else if (r > 1 - l) v *= 0.5 * (1 + std::cos(2 * M_PI / al * (r - 1 + l)));
            }
            a[k] = v; if (k & 1) s1 += v;
        }
        c->g0 = 1.f;   // i campioni originali passano esatti; quelli in mezzo hanno guadagno 1
        c->h1.assign(P1 + 1, 0.f);
        for (int j = 0; j <= P1; j++) if (1 + 2 * j <= N1) c->h1[P1 - j] = (float)(a[1 + 2 * j] / s1);
        const int N2 = kM2 * R, m2 = N2 / 2; double s2 = 0;
        std::vector<double> b(N2 + 1);
        for (int k = 0; k <= N2; k++) {
            const double x = (double)(k - m2) / R, q = 2.0 * k / N2 - 1;
            b[k] = (k == m2 ? 1.0 : std::sin(M_PI * x) / (M_PI * x)) * bessel0(13.0 * std::sqrt(std::max(0.0, 1 - q * q))) / bessel0(13.0);
            s2 += b[k];
        }
        c->h2.assign((size_t)R * (kM2 + 1), 0.f);
        for (int p = 0; p < R; p++) for (int j = 0; j <= kM2; j++) { const int k = p + j * R; if (k <= N2) c->h2[(size_t)p * (kM2 + 1) + (kM2 - j)] = (float)(b[k] * R / s2); }
    }
    // il convertitore
    amount = std::max(0.0, std::min(300.0, amount));
    const double su = 3e-3 * amount;
    Rng g{0x9E3779B97F4A7C15ULL ^ (unsigned long long)(world + 1) * 0x2545F4914F6CDD1DULL};
    for (int i = 0; i < 20; i++) g.uni();
    // stessi difetti fisici (in LSB a 16 bit) qualunque sia la risoluzione: a 24 bit si aggiungono solo bit piu' fini
    const int B = c->bits, lowN = B - 4;
    c->sh = lowN; c->half = lowN / 2; c->top = std::ldexp(1.0, B) - 1;
    double w[24];
    for (int k = 0; k < B; k++) {
        double rel = std::max(1.0, std::ldexp(1.0, k - (B - 16)));
        w[k] = std::ldexp(1.0, k) * (1.0 + std::max(-0.9, std::min(0.9, g.gauss() * su / std::sqrt(rel))));
    }
    const int hA = c->half, hB = lowN - hA;
    for (int v = 0; v < (1 << hA); v++) { double s = 0; for (int k = 0; k < hA; k++) if (v >> k & 1) s += w[k]; c->lowA[v] = s; }
    for (int v = 0; v < (1 << hB); v++) { double s = 0; for (int k = 0; k < hB; k++) if (v >> k & 1) s += w[hA + k]; c->lowB[v] = s; }
    for (int v = 0; v < 16; v++) { double s = 0; for (int k = 0; k < 4; k++) if (v >> k & 1) s += w[lowN + k]; c->high[v] = s; }
    double el[15];
    const double unit = std::ldexp(1.0, lowN);
    for (double &x : el) x = unit * (1.0 + std::max(-0.5, std::min(0.5, g.gauss() * su / 64.0)));
    c->cum[0] = 0; for (int i = 0; i < 30; i++) c->cum[i + 1] = c->cum[i] + el[i % 15];
    c->noise = 0.3 * std::min(1.0, amount) * std::ldexp(1.0, B - 16);
    // 0.18.0 jitter: Ideale nessuno; Tipico 50 ps casuali + 20 ps periodici (sotto l'udibile, come un buon DAC); x10, x100, x300 di piu'
    c->fo = fs * c->osr;
    c->jitR = 50e-12 * amount + 0.05e-12 * std::max(0.0, jitPs); c->jitP = 20e-12 * amount + 0.5e-12 * std::max(0.0, jitPs);
    c->jitW = 2 * M_PI * (300.0 + 170.0 * (world % 10)) / c->fo;
    return c;
}

struct State {
    float upH[2][2 * kRingUp];        // ogni campione scritto due volte: la finestra e' sempre contigua
    float dnH[2][2 * kRingDn];
    float dly[2][kRingUp];
    float midH[2][128]; int mi;       // 0.21.0 segnale a x2 fra i due passi (64 campioni, scritti due volte)
    int ui, di, li;
    double e1[2], e2[2], eh[2][5];    // errori del noise shaping (eh: ordini 3 e 5)
    double zc[2][2][2];               // carattere
    int ptr[2];                       // DEM DWA
    double sLow[2], sHf[2], sDc[2];   // stadio d'uscita
    double za[2][3][2];               // filtro analogico d'uscita
    double jPrev[2]; double jPh;      // 0.18.0 jitter: campione sovracampionato precedente, fase del jitter periodico
    Rng rng;
    int fill;                         // campioni passati dall'ultimo azzeramento
    double fade, wDac, wDir, wDif;
    void clear() {
        std::memset(upH, 0, sizeof(upH)); std::memset(dnH, 0, sizeof(dnH)); std::memset(dly, 0, sizeof(dly));
        std::memset(midH, 0, sizeof(midH)); mi = 0;
        ui = di = li = 0; e1[0] = e1[1] = e2[0] = e2[1] = 0; std::memset(eh, 0, sizeof(eh)); std::memset(zc, 0, sizeof(zc)); sLow[0] = sLow[1] = sHf[0] = sHf[1] = sDc[0] = sDc[1] = 0; std::memset(za, 0, sizeof(za)); jPrev[0] = jPrev[1] = 0; jPh = 0; ptr[0] = ptr[1] = 0; rng.s = 0x123456789ABCDEFULL;
        fill = 0; fade = 0; wDac = 1; wDir = 0; wDif = 0;
    }
};

struct Dac {
    Cfg *cur = nullptr, *held = nullptr;   // held: gia' preso dal thread audio, entra a dissolvenza finita
    std::atomic<Cfg *> pending{nullptr}, retired{nullptr};
    State st;
    // 0.48.2 dalla prima accensione in poi il DAC, acceso o spento e con qualunque filtro, ritarda sempre di kFix:
    // niente piu' salti di tempo quando il Supervisore lo accende o lo spegne. Prima di allora non ritarda niente.
    float padIn[2][kPad] = {}, padY[2][kPad] = {}; int pw = 0;
    std::atomic<bool> sticky{false}; double sf = 0;   // sf: passaggio dolce (20 ms) al ritardo fisso, una volta sola
    Dac() { st.clear(); }
    ~Dac() { delete cur; delete held; delete pending.load(); delete retired.load(); }
    // thread interfaccia
    void publish(Cfg *c) {
        delete retired.exchange(nullptr, std::memory_order_acq_rel);
        delete pending.exchange(c, std::memory_order_acq_rel);
    }
    void collect() { delete retired.exchange(nullptr, std::memory_order_acq_rel); }

    static bool samePath(const Cfg &a, const Cfg &b) { return a.on == b.on && a.osr == b.osr && a.P == b.P && a.filter == b.filter && a.bits == b.bits && a.af == b.af; }

    // thread audio: un fotogramma stereo, sul posto
    void tick(double *xs, double fs) {
        const double step = 1.0 / (0.020 * fs);
        bool change = false;
        // 0.43.1 prima si prende, poi si guarda: quello lasciato in "pending" l'interfaccia lo puo' cancellare in ogni momento
        if (!held && pending.load(std::memory_order_acquire) && !retired.load(std::memory_order_acquire)) held = pending.exchange(nullptr, std::memory_order_acq_rel);
        if (held) {
            // cambia solo il convertitore o l'ascolto: subito; cambia il percorso: prima si sfuma
            const bool same = cur && samePath(*cur, *held);
            if (cur && !same && st.fade > 0) change = true;
            else {
                if (!same) st.clear();
                retired.store(cur, std::memory_order_release); cur = held; held = nullptr;
            }
        }
        double ind[2] = {padIn[0][(pw - kFix) & (kPad - 1)], padIn[1][(pw - kFix) & (kPad - 1)]};
        for (int ch = 0; ch < 2; ch++) padIn[ch][pw] = std::isfinite(xs[ch]) ? (float)xs[ch] : 0.f;
        const bool on = cur && cur->on;
        if (on && !sticky.load(std::memory_order_relaxed)) sticky.store(true, std::memory_order_relaxed);
        if (!sticky.load(std::memory_order_relaxed)) { pw = (pw + 1) & (kPad - 1); return; }
        if (sf < 1) { sf = std::min(1.0, sf + step); for (int ch = 0; ch < 2; ch++) ind[ch] = xs[ch] + (ind[ch] - xs[ch]) * sf; }
        if (!on) { xs[0] = ind[0]; xs[1] = ind[1]; pw = (pw + 1) & (kPad - 1); return; }
        const Cfg &c = *cur;
        const int P = c.P, osr = c.osr, Nd = c.Pd * osr, D = c.D;
        (void)P;
        if (change) st.fade = std::max(0.0, st.fade - step);
        else if (st.fill > 2 * P) st.fade = std::min(1.0, st.fade + step);
        if (st.fill <= 2 * P) st.fill++;
        const double tDac = c.listen == 0, tDir = c.listen == 1, tDif = c.listen == 2;
        st.wDac += std::max(-step, std::min(step, tDac - st.wDac));
        st.wDir += std::max(-step, std::min(step, tDir - st.wDir));
        st.wDif += std::max(-step, std::min(step, tDif - st.wDif));
        const int uw = st.ui, lw = st.li;
        const bool jit = c.jitR > 0 || c.jitP > 0;
        const double js = jit ? std::sin(st.jPh) : 0, jc = jit ? std::cos(st.jPh) : 0;   // dentro un campione la fase cambia pochissimo
        for (int ch = 0; ch < 2; ch++) {
            double in = std::isfinite(xs[ch]) ? std::max(-1.0, std::min(1.0, xs[ch])) : 0.0;
            st.upH[ch][uw] = st.upH[ch][uw + kRingUp] = (float)in;
            st.dly[ch][lw] = (float)in;
            const float *hist = st.upH[ch] + uw + kRingUp - P;     // P+1 campioni, dal piu' vecchio
            double out = 0;
            int di = st.di;
            const int half = osr >> 1;
            const float *mh = nullptr;
            if (c.two) {
                const int P1 = c.P1; float *m = st.midH[ch];
                const float *h = st.upH[ch] + uw + kRingUp - P1;
                const int a0 = st.mi, a1 = (st.mi + 1) & 63;
                m[a0] = m[a0 + 64] = c.g0 * h[P1 - P1 / 2];
                m[a1] = m[a1 + 64] = dotx(c.h1.data(), h, P1 + 1);
            }
            for (int p = 0; p < osr; p++) {
                double v;
                if (c.two) {
                    const int q = p >= half ? 1 : 0;
                    if (p == 0 || p == half) mh = st.midH[ch] + ((st.mi + q) & 63) + 64 - kM2;
                    v = dot(c.h2.data() + (size_t)(p - q * half) * (kM2 + 1), mh, kM2 + 1);
                } else v = dotx(c.up.data() + (size_t)p * (P + 1), hist, P + 1);
                double u = (v * kHr * 0.5 + 0.5) * c.top;   // 3 dB di margine: i picchi fra i campioni non si tagliano
                if (c.shape == 1) u -= st.e1[ch]; else if (c.shape == 2) u -= 2 * st.e1[ch] - st.e2[ch];
                else if (c.shape >= 3) {   // NTF = (1 - z^-1)^n: il rumore va sempre piu' in alto, fuori dall'udibile
                    static const double k3[5] = {3, -3, 1, 0, 0}, k5[5] = {5, -10, 10, -5, 1};
                    const double *kk = c.shape >= 5 ? k5 : k3; const double *e = st.eh[ch];
                    u -= kk[0] * e[0] + kk[1] * e[1] + kk[2] * e[2] + kk[3] * e[3] + kk[4] * e[4];
                }
                double d = c.dither ? st.rng.uni() - st.rng.uni() : 0.0;
                double q = std::floor(u + d + 0.5);
                q = std::max(0.0, std::min(c.top, q));
                st.e2[ch] = st.e1[ch]; st.e1[ch] = std::max(-4.0, std::min(4.0, q - u));
                if (c.shape >= 3) { double *e = st.eh[ch]; e[4] = e[3]; e[3] = e[2]; e[2] = e[1]; e[1] = e[0]; e[0] = std::max(-24.0, std::min(24.0, q - u)); }
                const long code = (long)q; const int t = (int)(code >> c.sh);
                const long lo = code & ((1L << c.sh) - 1);
                double a = c.lowA[lo & ((1L << c.half) - 1)] + c.lowB[lo >> c.half];
                if (c.conv == 0) a += c.high[t];
                else {
                    int s = 0;
                    if (c.conv == 2) { s = st.ptr[ch]; st.ptr[ch] = (s + t) % 15; }
                    else if (c.conv == 3) s = (int)(st.rng.uni() * 15) % 15;
                    a += c.cum[s + t] - c.cum[s];
                }
                if (c.noise > 0) a += (st.rng.uni() - st.rng.uni()) * c.noise * 2.449;
                double av = (a / c.top - 0.5) * 2.0 / kHr;
                if (c.jitR > 0 || c.jitP > 0) {   // 0.18.0 l'orologio campiona un po' prima o dopo: errore = ritardo x pendenza
                    const double slope = (av - st.jPrev[ch]) * c.fo;
                    const double dt = c.jitR * st.rng.gaussFast() + c.jitP * (js + jc * c.jitW * p);
                    st.jPrev[ch] = av;
                    av += std::max(-0.01, std::min(0.01, dt * slope));
                }
                for (int k = 0; k < c.naf; k++) {   // filtro analogico d'uscita
                    const double *b = c.ab[k]; double *z = st.za[ch][k];
                    const double yv = b[0] * av + z[0]; z[0] = b[1] * av - b[3] * yv + z[1]; z[1] = b[2] * av - b[4] * yv; av = yv;
                }
                st.dnH[ch][di] = st.dnH[ch][di + kRingDn] = (float)(av * c.afg);
                if (p == 0) out = dotx(c.dn.data(), st.dnH[ch] + di + kRingDn - Nd, Nd + 1);
                di = (di + 1) & (kRingDn - 1);
            }
            if (c.stage || c.curve) {   // stadio analogico d'uscita
                double v = out + c.a2 * out * out + c.a3 * out * out * out;
                if (c.b3 != 0) { st.sLow[ch] += (out - st.sLow[ch]) * c.kLow; const double l = st.sLow[ch]; v += c.b3 * l * l * l; }
                st.sDc[ch] += (v - st.sDc[ch]) * c.kDc; out = v - st.sDc[ch];   // via la continua della 2a armonica
            }
            if (c.outN > 0) out += (st.rng.uni() - st.rng.uni()) * c.outN;
            for (int k = 0; k < c.nch; k++) {   // carattere
                const double *b = c.chq[k]; double *z = st.zc[ch][k];
                const double yv = b[0] * out + z[0]; z[0] = b[1] * out - b[3] * yv + z[1]; z[1] = b[2] * out - b[4] * yv; out = yv;
            }
            const double direct = st.dly[ch][(lw - D) & (kRingUp - 1)];
            const double diff = std::max(-0.25, std::min(0.25, (out - direct) * 31.6227766));   // +30 dB, mai oltre -12 dBFS
            double y = st.wDac * out + st.wDir * direct + st.wDif * diff;
            y = std::max(-1.0, std::min(1.0, y));
            padY[ch][pw] = (float)y;
            const double yd = padY[ch][(pw - std::max(0, kFix - D)) & (kPad - 1)];   // y e' gia' indietro di D: si arriva a kFix
            xs[ch] = ind[ch] + (yd - ind[ch]) * st.fade;
        }
        pw = (pw + 1) & (kPad - 1);
        st.mi = (st.mi + 2) & 63;
        st.ui = (uw + 1) & (kRingUp - 1);
        st.li = (lw + 1) & (kRingUp - 1);
        st.di = (st.di + osr) & (kRingDn - 1);
        st.jPh += c.jitW * osr; if (st.jPh > 2 * M_PI) st.jPh -= 2 * M_PI;
    }
};

}  // namespace eqdac
#endif
