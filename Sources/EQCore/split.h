// EQPec 0.13.7: coda fra due dispositivi con orologi diversi (ponte -> uscita Bluetooth), senza aggregato.
// Un solo scrittore (IOProc del ponte) e un solo lettore (IOProc dell'uscita), senza lock e senza allocazioni.
// Il lettore ricampiona con un sinc a 32 punti (tabella polifase) e tiene la coda a un livello fisso: la differenza fra
// i due orologi (pochi ppm) si corregge piano, senza salti ne' clic.
#ifndef EQC_SPLIT_H
#define EQC_SPLIT_H
#include <atomic>
#include <cmath>
#include <cstdint>
#include <cstring>

namespace eqsplit {
const int kRing = 1 << 16;          // fotogrammi stereo nella coda (~1,4 s a 48 kHz)
const int kTaps = 32, kHalf = 16;   // punti del sinc: servono 16 campioni prima e 16 dopo
const int kPh = 256;                // fasi della tabella

struct Table {
    float c[kPh + 1][kTaps];
    Table() {
        const double fc = 0.96;   // taglio appena sotto Nyquist: niente alias quando si accelera un poco
        for (int p = 0; p <= kPh; p++) {
            double frac = (double)p / kPh, sum = 0, v[kTaps];
            for (int k = 0; k < kTaps; k++) {
                double t = (k - (kHalf - 1)) - frac;   // distanza dal punto voluto
                double x = M_PI * fc * t;
                double s = std::fabs(t) < 1e-9 ? fc : std::sin(x) / (M_PI * t);
                double w = t / kHalf;                  // finestra di Blackman su [-16, 16]
                double bw = std::fabs(w) >= 1 ? 0 : 0.42 + 0.5 * std::cos(M_PI * w) + 0.08 * std::cos(2 * M_PI * w);
                v[k] = s * bw; sum += v[k];
            }
            for (int k = 0; k < kTaps; k++) c[p][k] = (float)(v[k] / sum);
        }
    }
};

struct Queue {
    float ring[2 * kRing];
    std::atomic<uint64_t> wr{0};   // fotogrammi scritti (solo lo scrittore lo cambia)
    // lettore
    double rd = 0;            // posizione di lettura (fotogrammi, con la frazione)
    bool primed = false;
    double target = 1024;     // livello voluto (fotogrammi fra la lettura e la scrittura)
    double fillAvg = -1, integ = 0, ratio = 1;
    float fade = 0;
    bool jumpNext = false;   // coda molto piu' piena del voluto (dopo un fermo): si sfuma, poi si salta avanti
    std::atomic<unsigned long> jumps{0};
    double fs = 48000;
    std::atomic<unsigned long> under{0}, over{0};
    std::atomic<float> fillShow{0}, ppmShow{0}, targetShow{0};
    const Table *tab = nullptr;

    void reset(double rate, double tgt) {
        std::memset(ring, 0, sizeof(ring)); wr.store(0); rd = 0; primed = false; target = tgt; fillAvg = -1; integ = 0; ratio = 1; fade = 0; jumpNext = false;
        fs = rate > 0 ? rate : 48000; targetShow.store((float)tgt);
    }
    // scrittore: n fotogrammi (L e R separati)
    void write(const float *L, const float *R, int n) {
        uint64_t w = wr.load(std::memory_order_relaxed);
        for (int t = 0; t < n; t++) { int i = (int)((w + t) & (kRing - 1)); ring[2 * i] = L[t]; ring[2 * i + 1] = R ? R[t] : L[t]; }
        wr.store(w + (uint64_t)n, std::memory_order_release);
    }
    // lettore: n fotogrammi interlacciati in dst
    void read(float *dst, int n) {
        const uint64_t w = wr.load(std::memory_order_acquire);
        const double need = kHalf + 1;
        if (!primed) {
            if ((double)w >= target + need) { rd = (double)w - target; primed = true; fade = 0; fillAvg = target; integ = 0; ratio = 1; }
            else { std::memset(dst, 0, sizeof(float) * 2 * n); return; }
        }
        if (jumpNext) {   // il blocco prima e' sceso a zero: si salta all'obiettivo e si risale in 10 ms (niente clic)
            jumpNext = false; rd = (double)w - target; fade = 0; fillAvg = target; integ = 0; ratio = 1;
            jumps.fetch_add(1, std::memory_order_relaxed);
        }
        double fill = (double)w - rd;
        bool fadeOut = false;
        if (fill > target + std::fmax(1024.0, target) + n && fill < kRing - 4096) { fadeOut = true; jumpNext = true; }   // un fermo ha accumulato troppo: non aspetto secondi di correzione
        if (fill > kRing - 4096) { over.fetch_add(1, std::memory_order_relaxed); rd = (double)w - target; fill = target; fillAvg = target; integ = 0; }
        if (fill < n * ratio + need) {   // coda finita: silenzio, si riparte quando torna piena (obiettivo un po' piu' alto)
            under.fetch_add(1, std::memory_order_relaxed);
            primed = false; target = std::fmin(8192.0, target * 1.25 + 64); targetShow.store((float)target);
            std::memset(dst, 0, sizeof(float) * 2 * n); return;
        }
        // regolazione lenta e liscia: livello medio (~2 s) contro l'obiettivo; correzione di qualche centinaio di ppm al massimo,
        // che cambia dentro il blocco campione per campione (niente scalini: nessuna modulazione udibile)
        double a = std::fmin(1.0, n / (2.0 * fs));
        fillAvg = fillAvg < 0 ? fill : fillAvg + (fill - fillAvg) * a;
        double e = fillAvg - target;
        double dt = n / fs;
        integ += e * 5e-8 * dt; integ = std::fmax(-1e-3, std::fmin(1e-3, integ));
        const double r0 = ratio;
        double r = 1.0 + std::fmax(-2e-3, std::fmin(2e-3, e * 2e-6 + integ));
        r = r0 + std::fmax(-2e-5, std::fmin(2e-5, r - r0));   // al massimo 20 ppm per blocco
        ratio = r;
        fillShow.store((float)fillAvg, std::memory_order_relaxed); ppmShow.store((float)((r - 1) * 1e6), std::memory_order_relaxed);
        const float fstep = 1.f / (0.010f * (float)fs);
        for (int j = 0; j < n; j++) {
            double ip = std::floor(rd); double frac = rd - ip;
            double pp = frac * kPh; int p0 = (int)pp; float b = (float)(pp - p0); if (p0 >= kPh) { p0 = kPh - 1; b = 1; }
            const float *c0 = tab->c[p0], *c1 = tab->c[p0 + 1];
            float yl = 0, yr = 0;
            int64_t base = (int64_t)ip - (kHalf - 1);
            for (int k = 0; k < kTaps; k++) {
                float cc = c0[k] + (c1[k] - c0[k]) * b;
                int i = (int)((uint64_t)(base + k) & (kRing - 1));
                yl += cc * ring[2 * i]; yr += cc * ring[2 * i + 1];
            }
            if (fadeOut) { float g = 1.f - (float)(j + 1) / n; yl *= g; yr *= g; }
            else if (fade < 1) { fade = std::fmin(1.f, fade + fstep); yl *= fade; yr *= fade; }
            dst[2 * j] = yl; dst[2 * j + 1] = yr;
            rd += r0 + (r - r0) * (j + 1) / n;
        }
    }
};
}  // namespace eqsplit
#endif
