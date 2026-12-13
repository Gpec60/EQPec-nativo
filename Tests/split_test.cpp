// 0.13.7: coda ponte -> uscita Bluetooth senza aggregato. Orologi diversi (+-300 ppm), blocchi diversi e irregolari.
// g++ -std=c++17 -O2 -ISources/EQCore Tests/split_test.cpp
#include "split.h"
#include <cstdio>
#include <vector>
#include <random>
#include <algorithm>
#include <cstdlib>
static int fails = 0;
#define CHECK(c, ...) do { if (!(c)) { fails++; printf("FALLITO: " __VA_ARGS__); printf("\n"); } else { printf("ok: " __VA_ARGS__); printf("\n"); } } while (0)
static eqsplit::Table tab;
struct R { unsigned long under, over; double fillMin, fillMax, ppm, snr1k, snr15k, wow; };
// simula: scrittore a fs*(1+ppm) in blocchi inB, lettore a fs in blocchi outB, con ritardi casuali fino a jit secondi
static R sim(double ppm, int inB, int outB, double jit, double secs, double freq) {
    static eqsplit::Queue q; q.tab = &tab;
    const double fs = 48000; q.reset(fs, outB + inB + 128);
    std::mt19937 rng(1); std::uniform_real_distribution<double> U(0, jit);
    double tw = 0, trd = 0, tEnd = secs; uint64_t wn = 0;
    std::vector<float> L(inB), Rr(inB), out(2 * outB), all; all.reserve((size_t)(secs * fs * 2));
    double ws = fs * (1 + ppm * 1e-6);
    double nextW = inB / ws + U(rng), nextR = outB / fs + U(rng);
    double fmin = 1e9, fmax = -1e9, ppmSum = 0, wowMax = 0; int ppmN = 0;
    while (tw < tEnd || trd < tEnd) {
        if (nextW <= nextR) {
            for (int t = 0; t < inB; t++) { double x = sin(2 * M_PI * freq * (double)(wn + t) / ws) * 0.5; L[t] = Rr[t] = (float)x; }
            wn += inB; q.write(L.data(), Rr.data(), inB);
            tw += inB / ws; nextW = tw + inB / ws + U(rng);
        } else {
            q.read(out.data(), outB);
            for (int t = 0; t < 2 * outB; t++) all.push_back(out[t]);
            trd += outB / fs; nextR = trd + outB / fs + U(rng);
            if (trd > secs / 2 && q.primed) { ppmSum += q.ppmShow.load(); ppmN++; wowMax = std::max(wowMax, fabs(q.ppmShow.load() - ppm)); }
            if (trd > 10 && q.primed) { double f = (double)q.wr.load() - q.rd; fmin = std::min(fmin, f); fmax = std::max(fmax, f); }
        }
    }
    // qualita': finestre di 4096 negli ultimi 4 s; per ogni finestra il seno che meglio la spiega (anche la frequenza, che
    // con la correzione cambia di qualche ppm) e l'errore che resta. Vale la finestra peggiore.
    auto fitRes = [&](int st, int N, double fo, double &snr) {
        double sxx = 0, syy = 0, sxy = 0, sxz = 0, syz = 0, szz = 0;
        for (int i = 0; i < N; i++) { double s = sin(2 * M_PI * fo * i / fs), c = cos(2 * M_PI * fo * i / fs), z = all[2 * (st + i)];
            sxx += s * s; syy += c * c; sxy += s * c; sxz += s * z; syz += c * z; szz += z * z; }
        double det = sxx * syy - sxy * sxy, a = (sxz * syy - syz * sxy) / det, b = (syz * sxx - sxz * sxy) / det;
        double res = szz - a * sxz - b * syz, sig = a * sxz + b * syz;
        snr = 10 * log10(sig / std::max(res, 1e-30)); return res;
    };
    double worst = 1e9; const int N = 1024; int total = (int)(all.size() / 2);
    for (int st = total - (int)(4 * fs); st + N <= total; st += N) {
        double best = -1e9, lo = freq * (1 - 3e-3), hi = freq * (1 + 3e-3);
        for (int it = 0; it < 3; it++) {
            double bf = lo, bs = -1e9;
            for (int k = 0; k <= 40; k++) { double f = lo + (hi - lo) * k / 40, sn; fitRes(st, N, f, sn); if (sn > bs) { bs = sn; bf = f; } }
            double w = (hi - lo) / 40; lo = bf - w; hi = bf + w; best = bs;
        }
        worst = std::min(worst, best); if (getenv("DBG")) printf("   win %d snr %.1f\n", st, best);
    }
    double snr = worst;
    return {q.under.load(), q.over.load(), fmin, fmax, ppmSum / std::max(1, ppmN), freq < 5000 ? snr : 0, freq >= 5000 ? snr : 0, wowMax};
}
int main() {
    for (double ppm : {0.0, 120.0, -300.0}) {
        R r = sim(ppm, 512, 512, 0.002, 400, 1000);
        printf("   %+.0f ppm (wow %.0f): vuoti %lu, troppo piena %lu, coda %.0f..%.0f, correzione %+.1f ppm, SNR 1 kHz %.1f dB\n", ppm, r.wow, r.under, r.over, r.fillMin, r.fillMax, r.ppm, r.snr1k);
        CHECK(r.under <= 1 && r.over == 0, "%+.0f ppm: niente vuoti dopo l'avvio (%lu)", ppm, r.under);
        CHECK(fabs(r.ppm - ppm) < 30, "%+.0f ppm: correzione media trovata %+.1f", ppm, r.ppm);
        CHECK(r.wow < 1000, "%+.0f ppm: variazione di velocita' sotto lo 0,1%% (max %.0f ppm)", ppm, r.wow);
        CHECK(r.snr1k > 80, "%+.0f ppm: suono pulito a 1 kHz (%.1f dB)", ppm, r.snr1k);
    }
    R h = sim(200, 256, 1024, 0.003, 400, 15000);
    printf("   15 kHz, blocchi 256/1024: vuoti %lu, SNR %.1f dB\n", h.under, h.snr15k);
    CHECK(h.under <= 2, "blocchi diversi (256 dentro, 1024 fuori): niente vuoti dopo l'avvio (%lu)", h.under);
    CHECK(h.snr15k > 60, "suono pulito anche a 15 kHz (%.1f dB)", h.snr15k);
    {   // un fermo dell'uscita di 150 ms: la coda si riempie, poi torna all'obiettivo in fretta, senza vuoti
        static eqsplit::Queue q; q.tab = &tab; q.reset(48000, 1088);
        std::vector<float> L(256, 0.1f), out(512); double tw = 0, tr = 0, stallAt = 5, stallEnd = 5.15; double maxAfter = 0;
        while (tr < 12) {
            if (tw <= tr || (tr >= stallAt && tr < stallEnd && tw < stallEnd)) { q.write(L.data(), L.data(), 256); tw += 256 / 48000.0; }
            else { if (tr >= stallAt && tr < stallEnd) { tr = stallEnd; continue; } q.read(out.data(), 256); tr += 256 / 48000.0;
                   if (tr > 7) maxAfter = std::max(maxAfter, (double)q.wr.load() - q.rd); }
        }
        printf("   fermo di 150 ms: salti %lu, vuoti %lu, coda dopo 2 s al massimo %.0f (obiettivo 1088)\n", q.jumps.load(), q.under.load(), maxAfter);
        CHECK(q.jumps.load() == 1 && q.under.load() == 0 && maxAfter < 1088 + 600, "dopo un fermo la coda torna subito all'obiettivo (un salto sfumato)");
    }
    printf(fails ? "\n%d prove FALLITE\n" : "\ncoda Bluetooth: tutte le prove passate\n", fails);
    return fails ? 1 : 0;
}
