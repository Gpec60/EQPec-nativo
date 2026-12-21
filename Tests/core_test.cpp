#include <cstring>
// Prova del core: si compila con clang++ -std=c++17 -O2 -ISources/EQCore/include Sources/EQCore/eqcore.cpp Tests/core_test.cpp
#include "eqcore.h"
#include <cmath>
#include <cstdio>
#include <vector>
#include <chrono>
static int fails = 0;
#define CHECK(c, ...) do { if (!(c)) { fails++; printf("FALLITO: " __VA_ARGS__); printf("\n"); } } while (0)
static double rms_db(const std::vector<float> &v, size_t from) {
    double s = 0; for (size_t i = from; i < v.size(); i++) s += v[i] * v[i];
    return 10 * log10(s / (v.size() - from) + 1e-30);
}
static double tone(eqc_engine *e, double f, float amp = 0.1f) {
    const int N = 48000; std::vector<float> L(N), R(N);
    for (int i = 0; i < N; i++) L[i] = R[i] = amp * (float)sin(2 * M_PI * f * i / 48000);
    for (int i = 0; i < N; i += 256) eqc_process(e, &L[i], &R[i], &L[i], &R[i], N - i < 256 ? N - i : 256);
    return rms_db(L, 24000) - 20 * log10(amp / sqrt(2.0));
}
int main() {
    eqc_engine *e = eqc_create(48000);
    CHECK(fabs(tone(e, 1000)) < 0.01, "piatto non trasparente");
    // EQ piatto: uscita identica all'ingresso, campione per campione (rumore + musica finta)
    {
        for (double fs : {44100.0, 48000.0}) {
            eqc_engine *f = eqc_create(fs);
            const int N = 44100; std::vector<float> L(N), R(N), L0, R0;
            unsigned x = 1;
            for (int i = 0; i < N; i++) { x = x * 1664525u + 1013904223u; L[i] = ((x >> 9) / 8388608.0f - 1) * 0.5f + 0.3f * (float)sin(i * 0.01); R[i] = -L[i] * 0.7f; }
            L0 = L; R0 = R;
            for (int i = 0; i < N; i += 300) eqc_process(f, &L[i], &R[i], &L[i], &R[i], N - i < 300 ? N - i : 300);
            double maxd = 0; for (int i = 0; i < N; i++) maxd = fmax(maxd, fmax(fabs(L[i] - L0[i]), fabs(R[i] - R0[i])));
            CHECK(maxd == 0, "piatto a %.0f Hz non identico: diff %.3g", fs, maxd);
            double fr[6] = {20, 50, 100, 1000, 10000, 20000}, o[6]; eqc_response(f, fr, o, 6);
            for (int k = 0; k < 6; k++) CHECK(fabs(o[k]) < 1e-9, "risposta piatta %.0f Hz = %.3g dB", fr[k], o[k]);
            // bande mosse e poi rimesse a 0: torna identico
            double g[EQC_BANDS] = {0}; g[2] = 8; g[5] = 6; eqc_set_graphic(f, g);
            for (int i = 0; i < N; i += 300) eqc_process(f, &L0[i], &R0[i], &L0[i], &R0[i], N - i < 300 ? N - i : 300);
            for (double &v : g) v = 0; eqc_set_graphic(f, g); eqc_set_level(f, 0);
            std::vector<float> a(4800, 0.25f), b(4800, -0.25f), a0 = a;
            for (int r = 0; r < 60; r++) { a = a0; b = a0; for (auto &v : b) v = -v; eqc_process(f, a.data(), b.data(), a.data(), b.data(), 4800); }
            double md = 0; for (size_t i = 0; i < a.size(); i++) md = fmax(md, fabs(a[i] - a0[i]));
            CHECK(md < 1e-6, "dopo il reset non torna identico: %.3g", md);
            eqc_destroy(f);
        }
    }
    double g[EQC_BANDS] = {0}; g[17] = 6;  // 1 kHz +6
    eqc_set_graphic(e, g);
    double t = tone(e, 1000); CHECK(fabs(t - 6) < 0.3, "1k +6 -> %.2f", t);
    double f[1] = {1000}, o[1]; eqc_response(e, f, o, 1); CHECK(fabs(o[0] - 6) < 0.3, "risposta %.2f", o[0]);
    eqc_set_bypass(e, 1); t = tone(e, 1000); CHECK(fabs(t) < 0.01, "bypass non pulito %.3f", t);
    eqc_set_bypass(e, 0);
    eqc_filter pk = {EQC_PEAK, 3000, -4, 2, 1}; eqc_set_param(e, &pk, 1, -2);
    g[17] = 0; eqc_set_graphic(e, g);
    t = tone(e, 3000); CHECK(fabs(t + 6) < 0.3, "profilo 3k -4 + pre -2 -> %.2f", t);
    // curva come nella foto di Giuseppe: liscia, passa per i cursori, ondulazione piccola
    {
        eqc_engine *f = eqc_create(44100);
        double gg[EQC_BANDS] = {-5,-4.5,-4.5,-4,-3.5,-3.5,-3,-1.5,-1,-1,-0.5,-0.5,-0.5,1,1,1,1,3,2,2,2.5,2.5,3,3,3,3.5,3.5,3,4,2,1};
        eqc_set_graphic(f, gg);
        double maxerr = 0, ripple = 0;
        for (int i = 0; i < EQC_BANDS; i++) { double fr[1] = {eqc_band_freq(i)}, o[1]; eqc_response(f, fr, o, 1); maxerr = fmax(maxerr, fabs(o[0] - gg[i])); }
        // tra due bande la curva non deve uscire dall'intervallo dei due cursori di piu' di 0.3 dB
        for (int i = 0; i < EQC_BANDS - 2; i++) for (int k = 1; k < 8; k++) {  // fino a 16 kHz
            double fr[1] = {eqc_band_freq(i) * pow(eqc_band_freq(i + 1) / eqc_band_freq(i), k / 8.0)}, o[1]; eqc_response(f, fr, o, 1);
            double lo = fmin(gg[i], gg[i + 1]), hi = fmax(gg[i], gg[i + 1]);
            ripple = fmax(ripple, fmax(lo - o[0], o[0] - hi));
        }
        auto c0 = std::chrono::steady_clock::now();
        for (int r = 0; r < 20; r++) { gg[r % 31] += 0.5; eqc_set_graphic(f, gg); }
        double cms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - c0).count() / 20;
        printf("calcolo curva: %.1f ms per movimento\n", cms);
        printf("curva: errore ai cursori %.2f dB, ondulazione %.2f dB\n", maxerr, ripple);
        CHECK(maxerr < 0.2, "curva non passa per i cursori: %.2f", maxerr);
        CHECK(ripple < 0.3, "ondulazione %.2f dB", ripple);
        eqc_destroy(f);
    }
    eqc_set_level(e, -3); t = tone(e, 100); CHECK(fabs(t + 5) < 0.2, "livello -> %.2f", t);
    // 20 Hz con Q alto: stabilita' e precisione
    eqc_set_param(e, nullptr, 0, 0); eqc_set_level(e, 0); g[0] = 12; eqc_set_graphic(e, g);
    t = tone(e, 20); CHECK(fabs(t - 12) < 0.5, "20 Hz +12 -> %.2f", t);
    // costo: 48 kHz stereo, blocchi da 128
    std::vector<float> L(128, 0.01f), R(128, 0.01f);
    auto t0 = std::chrono::steady_clock::now();
    for (int i = 0; i < 375 * 10; i++) eqc_process(e, L.data(), R.data(), L.data(), R.data(), 128);
    double ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - t0).count();
    printf("10 s di audio elaborati in %.1f ms (%.2f%% di un core)\n", ms, ms / 100.0);
    // limitatori: un segnale a +6 dBFS non deve mai superare 0 dBFS; sotto soglia restano trasparenti
    {
        const char *names[5] = {"spento", "morbido", "true-peak", "valvolare", "nastro"};
        for (int ty = 1; ty <= 4; ty++) {
            eqc_engine *f = eqc_create(48000);
            eqc_set_limiter(f, ty, -1.0);
            eqc_set_level(f, 6);
            const int N = 48000; std::vector<float> L(N), R(N);
            for (int i = 0; i < N; i++) L[i] = R[i] = 0.9f * (float)sin(2 * M_PI * 997 * i / 48000);
            for (int i = 0; i < N; i += 256) eqc_process(f, &L[i], &R[i], &L[i], &R[i], N - i < 256 ? N - i : 256);
            double mx = 0; for (int i = 4800; i < N; i++) mx = fmax(mx, fabs(L[i]));
            printf("limitatore %-10s: picco %.2f dBFS, clip %lu\n", names[ty], 20 * log10(mx), eqc_hard_clips(f));
            CHECK(eqc_hard_clips(f) == 0, "%s: clip", names[ty]);
            CHECK(mx <= 1.0, "%s oltre 0 dBFS", names[ty]);
            // sotto soglia: true-peak e morbido identici (ritardati di 64 nel true-peak), saturatori quasi
            eqc_set_level(f, 0);
            std::vector<float> a(9600), b(9600);
            for (int i = 0; i < 9600; i++) a[i] = 0.05f * (float)sin(2 * M_PI * 440 * i / 48000);
            std::vector<float> a0 = a; b = a;
            for (int r = 0; r < 30; r++) { a = a0; b = a0; eqc_process(f, a.data(), b.data(), a.data(), b.data(), 9600); }
            double err = 0; int dl = ty == 2 ? 192 : 0;
            for (int i = 2000; i < 9600; i++) err = fmax(err, fabs(a[i] - a0[i - dl]));
            printf("   a -26 dBFS differenza max %.4f\n", err);
            CHECK(err < (ty >= 3 ? 0.002 : 1e-6), "%s non trasparente sotto soglia: %.4f", names[ty], err);
            eqc_destroy(f);
        }
        eqc_engine *f = eqc_create(48000);
        eqc_set_presence(f, 4);
        double fr[3] = {3000, 100, 15000}, o[3]; eqc_response(f, fr, o, 3);
        printf("presenza +4: 3 kHz %.1f dB, 100 Hz %.1f, 15 kHz %.1f\n", o[0], o[1], o[2]);
        CHECK(fabs(o[0] - 4) < 0.1 && fabs(o[1]) < 0.3, "presenza");
        eqc_destroy(f);
    }
    // moduli DSP
    {
        auto run = [](eqc_engine *f, float aL, float aR, double hz, double &oL, double &oR) {
            const int N = 48000; std::vector<float> L(N), R(N);
            for (int i = 0; i < N; i++) { float v = (float)sin(2 * M_PI * hz * i / 48000); L[i] = aL * v; R[i] = aR * v; }
            for (int i = 0; i < N; i += 256) eqc_process(f, &L[i], &R[i], &L[i], &R[i], N - i < 256 ? N - i : 256);
            double sl = 0, sr = 0; for (int i = 24000; i < N; i++) { sl += L[i] * L[i]; sr += R[i] * R[i]; }
            oL = 10 * log10(sl / 24000 * 2 + 1e-30); oR = 10 * log10(sr / 24000 * 2 + 1e-30);
        };
        eqc_engine *f = eqc_create(48000); eqc_dsp d = {}; d.width = 1; d.mac_volume = 1; d.ceiling_db = 99;
        double l, r;
        d.xfeed_on = 1; d.xfeed_level = 1; eqc_set_dsp(f, &d);
        run(f, 0.1f, 0.1f, 1000, l, r); printf("crossfeed, centro 1 kHz: %.1f dB\n", l + 20);
        CHECK(fabs(l + 20) < 1.5, "crossfeed cambia il centro: %.1f", l + 20);
        run(f, 0.1f, 0.0f, 200, l, r); printf("crossfeed, solo sinistro 200 Hz: L %.1f R %.1f (passaggio %.1f dB)\n", l + 20, r + 20, r - l);
        CHECK(r - l > -12 && r - l < -3, "crossfeed passaggio %.1f", r - l);
        d.xfeed_on = 0; d.width_on = 1; d.width = 0; eqc_set_dsp(f, &d);
        run(f, 0.1f, 0.0f, 1000, l, r); printf("mono: L %.1f R %.1f\n", l + 20, r + 20);
        CHECK(fabs(l - r) < 0.1, "mono non mono");
        d.width_on = 0; d.comp_on = 1; d.comp_preset = 1; eqc_set_dsp(f, &d);
        double lq, lf; run(f, 0.01f, 0.01f, 1000, lq, r); run(f, 0.5f, 0.5f, 1000, lf, r);
        printf("compressore serale: -40 dBFS -> %.1f, -6 dBFS -> %.1f (differenza %.1f invece di 34)\n", lq, lf, lf - lq);
        CHECK(lf - lq < 25, "compressore non comprime");
        d.comp_on = 0; d.loud_on = 1; d.loud_strength = 1; d.mac_volume = 0.25; eqc_set_dsp(f, &d);
        double fr[3] = {50, 1000, 14000}, o[3]; eqc_response(f, fr, o, 3);
        printf("loudness a volume 25%%: 50 Hz %+.1f, 1 kHz %+.1f, 14 kHz %+.1f\n", o[0], o[1], o[2]);
        CHECK(o[0] > 5 && fabs(o[1]) < 1.5, "loudness");
        d.loud_on = 0; d.bass_on = 1; d.bass_db = 4; eqc_set_dsp(f, &d); eqc_response(f, fr, o, 3);
        printf("bassi +4: 50 Hz %+.1f, 1 kHz %+.1f\n", o[0], o[1]);
        CHECK(o[0] > 3 && fabs(o[1]) < 0.3, "bassi");
        eqc_destroy(f);
    }
    // tutti i moduli: accesi cambiano il suono, niente NaN, e spenti si torna identici
    {
        const char *names[] = {"acuti", "anti-rombo", "alti morbidi", "anti-ronzio", "bassi mono", "bassi+", "voce", "ambiente",
                               "de-esser", "calore", "brillantezza", "punch", "bilanciamento", "elettronica", "casse"};
        for (int m = 0; m < 15; m++) {
            eqc_engine *f = eqc_create(48000); eqc_dsp d = {}; d.width = 1; d.mac_volume = 1; d.ceiling_db = 99;
            switch (m) {
                case 0: d.treble_on = 1; d.treble_db = 4; break;
                case 1: d.hp_on = 1; d.hp_freq = 80; break;
                case 2: d.lp_on = 1; d.lp_freq = 8000; break;
                case 3: d.hum_on = 1; d.hum_mains = 50; break;
                case 4: d.bmono_on = 1; break;
                case 5: d.bplus_on = 1; d.bplus = 1; break;
                case 6: d.voice_on = 1; d.voice_db = 5; break;
                case 7: d.amb_on = 1; d.amb = 0.5; break;
                case 8: d.dess_on = 1; d.dess = 1; break;
                case 9: d.warm_on = 1; d.warm_db = 8; break;
                case 10: d.exc_on = 1; d.exc = 1; break;
                case 11: d.punch_on = 1; d.punch = 1; break;
                case 12: d.bal_on = 1; d.balance = 0.5; break;
                case 13: d.elec_on = 1; d.elec_amount = 1; d.elec_h2 = 1; d.elec_h3 = 0.15; d.elec_bass = 1; d.elec_air = -1; break;
                case 14: d.spk_on = 1; d.spk_n = 2; d.spk[0] = {EQC_LOWSHELF, 120, 1.5, 0.7, 1}; d.spk[1] = {EQC_PEAK, 3000, -1.5, 1, 1}; break;
            }
            eqc_set_dsp(f, &d);
            const int N = 48000; std::vector<float> L(N), R(N), L0, R0; unsigned x = 7;
            for (int i = 0; i < N; i++) { x = x * 1664525u + 1013904223u; float nz = ((x >> 9) / 8388608.0f - 1) * 0.05f;
                L[i] = 0.3f * (float)sin(2 * M_PI * 50 * i / 48000) * (i % 12000 < 600 ? 1.0f : 0.3f) + nz + 0.2f * (float)sin(2 * M_PI * 6000 * i / 48000);
                R[i] = 0.5f * L[i] + nz; }
            L0 = L; R0 = R;
            for (int i = 0; i < N; i += 256) eqc_process(f, &L[i], &R[i], &L[i], &R[i], N - i < 256 ? N - i : 256);
            double diff = 0; bool ok = true;
            for (int i = 0; i < N; i++) { diff = fmax(diff, fabs(L[i] - L0[i]) + fabs(R[i] - R0[i])); if (!std::isfinite(L[i]) || !std::isfinite(R[i])) ok = false; }
            std::memset(&d, 0, sizeof d); d.width = 1; d.mac_volume = 1; eqc_set_dsp(f, &d);
            std::vector<float> a(9600, 0.1f), b(9600, -0.1f);
            for (int r = 0; r < 30; r++) { std::fill(a.begin(), a.end(), 0.1f); std::fill(b.begin(), b.end(), -0.1f); eqc_process(f, a.data(), b.data(), a.data(), b.data(), 9600); }
            double back = 0; for (int i = 0; i < 9600; i++) back = fmax(back, fabs(a[i] - 0.1f) + fabs(b[i] + 0.1f));
            printf("%-13s: cambia %.3f, spento torna identico (diff %.1g)\n", names[m], diff, back);
            CHECK(ok, "%s: NaN", names[m]);
            CHECK(diff > 1e-3, "%s non fa niente", names[m]);
            CHECK(back < 1e-6, "%s spento non torna identico", names[m]);
            eqc_destroy(f);
        }
    }
    // Q per banda: la curva passa per i cursori anche con Q diversi
    {
        eqc_engine *f = eqc_create(48000); unsigned x = 11; double worst = 0, worstg = 0;
        for (int trial = 0; trial < 20; trial++) {
            double g[EQC_BANDS], q[EQC_BANDS];
            for (int i = 0; i < EQC_BANDS; i++) { g[i] = 0;
                x = x * 1664525u + 1013904223u; double qs[] = {0.5, 0.7, 1.0, 1.4, 2.0, 2.9, 4.3, 6.0, 8.0}; q[i] = qs[(x >> 16) % 9]; }
            for (int b = 0; b < 4; b++) { x = x * 1664525u + 1013904223u; int c = (x >> 16) % EQC_BANDS; x = x * 1664525u + 1013904223u;
                double a = ((x >> 16) % 17) - 8.0; for (int i = 0; i < EQC_BANDS; i++) g[i] += a * exp(-0.5 * (i - c) * (i - c) / 4.0); }
            for (int i = 0; i < EQC_BANDS; i++) g[i] = round(g[i] * 2) / 2;
            eqc_set_graphic_q(f, q); eqc_set_graphic(f, g);
            double fr[EQC_BANDS], o[EQC_BANDS]; for (int i = 0; i < EQC_BANDS; i++) fr[i] = eqc_band_freq(i);
            eqc_response(f, fr, o, EQC_BANDS);
            for (int i = 0; i < EQC_BANDS - 1; i++) worst = fmax(worst, fabs(o[i] - g[i]));   // 20 kHz escluso (vicino a Nyquist)
            double gf[EQC_BANDS]; eqc_graphic_filters(f, gf); for (double v : gf) worstg = fmax(worstg, fabs(v));
        }
        printf("Q per banda: errore ai cursori %.2f dB, filtro piu' spinto %.1f dB\n", worst, worstg);
        CHECK(worst < 0.5, "Q per banda: curva lontana dai cursori %.2f", worst);
        eqc_destroy(f);
    }
    // livello intelligente: sale piano (0,3 dB/s), al massimo +6, senza salti; auto-tono sposta bassi e alti
    {
        eqc_engine *f = eqc_create(48000); eqc_dsp d = {}; d.width = 1; d.mac_volume = 1; d.ceiling_db = 99; d.agc_on = 1; d.agc_amount = 1;
        eqc_set_dsp(f, &d);
        std::vector<float> L(512), R(512); unsigned x = 5; double prev = 0, maxStep = 0, at10 = 0;
        for (int b = 0; b < 48000 * 30 / 512; b++) {
            for (int i = 0; i < 512; i++) { x = x * 1664525u + 1013904223u; L[i] = R[i] = ((x >> 9) / 8388608.0f - 1) * 0.03f; }
            eqc_process(f, L.data(), R.data(), L.data(), R.data(), 512);
            double g = eqc_agc_db(f); maxStep = fmax(maxStep, fabs(g - prev)); prev = g;
            if (b == 48000 * 10 / 512) at10 = g;
        }
        printf("livello intelligente: dopo 10 s %+.1f dB, dopo 30 s %+.1f dB, passo massimo %.3f dB per blocco\n", at10, prev, maxStep);
        CHECK(at10 > 2 && at10 < 3.5 && prev > 5.9 && prev <= 6.0 && maxStep < 0.01, "livello intelligente");
        d.agc_on = 0; d.auto_bass = 2; d.auto_treble = -1.5; eqc_set_dsp(f, &d);
        double fr[3] = {40, 1000, 15000}, o[3]; eqc_response(f, fr, o, 3);
        printf("auto-tono: 40 Hz %+.1f, 1 kHz %+.1f, 15 kHz %+.1f\n", o[0], o[1], o[2]);
        CHECK(o[0] > 1.5 && fabs(o[1]) < 0.3 && o[2] < -1, "auto-tono");
        eqc_destroy(f);
    }
    // livello intelligente fra due brani: dopo un finale piano e una pausa, il brano forte non parte con il guadagno in piu'
    {
        eqc_engine *f = eqc_create(48000); eqc_dsp d = {}; d.width = 1; d.mac_volume = 1; d.ceiling_db = 99; d.agc_on = 1; d.agc_amount = 1;
        eqc_set_dsp(f, &d); eqc_set_limiter(f, EQC_LIM_TRUEPEAK, 0);
        std::vector<float> L(512), R(512); unsigned x = 9; double before = 0, maxLim = 0;
        auto blk = [&](float amp) { for (int i = 0; i < 512; i++) { x = x * 1664525u + 1013904223u; L[i] = R[i] = ((x >> 9) / 8388608.0f - 1) * amp; }
                                    eqc_process(f, L.data(), R.data(), L.data(), R.data(), 512); };
        for (int b = 0; b < 48000 * 25 / 512; b++) blk(0.03f);          // finale piano: il guadagno sale
        before = eqc_agc_db(f);
        for (int b = 0; b < 48000 * 1 / 512; b++) blk(0.0f);            // pausa di 1 s
        eqc_take_limiter_db(f);
        for (int b = 0; b < 48000 * 2 / 512; b++) { blk(0.9f); maxLim = fmin(maxLim, eqc_take_limiter_db(f)); }   // brano forte
        printf("fra due brani: guadagno prima della pausa %+.1f dB, all'attacco forte il limitatore lavora %.1f dB\n", before, maxLim);
        CHECK(before > 5 && maxLim > -2.0, "livello intelligente: attacco forte troppo spinto");   // 0.10.0: true-peak x8 vede piu' picchi veri sul rumore bianco
        eqc_destroy(f);
    }
    // risposta all'impulso con valori non validi o muta: niente numeri non validi, il suono non si blocca
    {
        eqc_engine *f = eqc_create(48000); eqc_dsp d = {}; d.width = 1; d.mac_volume = 1; d.ceiling_db = 99; d.conv_on = 1; d.conv_mix = 1;
        std::vector<float> ir(2000, 0.f); ir[0] = NAN; ir[5] = 0.5f; ir[9] = INFINITY;
        eqc_set_ir(f, ir.data(), nullptr, 2000); eqc_set_dsp(f, &d);
        std::vector<float> L(48000), R(48000); for (int i = 0; i < 48000; i++) L[i] = R[i] = 0.2f * (float)sin(i * 0.05);
        L[100] = NAN;   // anche un ingresso non valido
        for (int i = 0; i < 48000; i += 512) eqc_process(f, &L[i], &R[i], &L[i], &R[i], 48000 - i < 512 ? 48000 - i : 512);
        bool fin = true; double pk = 0; for (int i = 24000; i < 48000; i++) { if (!std::isfinite(L[i])) fin = false; pk = fmax(pk, fabs(L[i])); }
        printf("risposta non valida: uscita finita %s, picco %.2f\n", fin ? "si" : "NO", pk);
        CHECK(fin && pk > 0.05, "risposta non valida blocca il suono");
        eqc_destroy(f);
    }
    // casse vere: ritardo di un canale e scambio sinistro/destro
    {
        eqc_engine *f = eqc_create(48000); eqc_dsp d = {}; d.width = 1; d.mac_volume = 1; d.ceiling_db = 99; d.delay_l_ms = 1.0; d.swap_lr = 1;
        eqc_set_dsp(f, &d);
        std::vector<float> L(48000, 0.f), R(48000, 0.f); L[30000] = 0.5f;
        for (int i = 0; i < 48000; i += 512) eqc_process(f, &L[i], &R[i], &L[i], &R[i], 48000 - i < 512 ? 48000 - i : 512);
        int pos = -1; for (int i = 0; i < 48000; i++) if (fabs(R[i]) > 0.25f) pos = i;
        double lmax = 0; for (float v : L) lmax = fmax(lmax, fabs(v));
        printf("casse vere: impulso a sinistra esce a destra (scambio) con %d campioni di ritardo, sinistro %.2f\n", pos - 30000, lmax);
        CHECK(pos - 30000 == 48 && lmax < 0.01, "ritardo/scambio");
        d.delay_l_ms = 0; d.swap_lr = 0; eqc_set_dsp(f, &d);
        std::vector<float> a(9600, 0.1f), b(9600, -0.1f);
        for (int r = 0; r < 10; r++) { std::fill(a.begin(), a.end(), 0.1f); std::fill(b.begin(), b.end(), -0.1f); eqc_process(f, a.data(), b.data(), a.data(), b.data(), 9600); }
        double back = 0; for (int i = 0; i < 9600; i++) back = fmax(back, fabs(a[i] - 0.1f) + fabs(b[i] + 0.1f));
        CHECK(back < 1e-6, "ritardo/scambio spenti non tornano identici %.3g", back);
        eqc_destroy(f);
    }
    // convoluzione: impulso -> identico ma in ritardo di 256; risposta lunga 4 s in tempo reale
    {
        eqc_engine *f = eqc_create(48000); eqc_dsp d = {}; d.width = 1; d.mac_volume = 1; d.ceiling_db = 99; d.conv_on = 1; d.conv_mix = 1;
        std::vector<float> ir(1000, 0.f); ir[0] = 1.f;
        CHECK(eqc_set_ir(f, ir.data(), nullptr, (int)ir.size()) == 0, "ir");
        eqc_set_dsp(f, &d);
        const int N = 48000; std::vector<float> L(N), R(N), L0;
        for (int i = 0; i < N; i++) { L[i] = 0.2f * (float)sin(i * 0.031); R[i] = 0.1f * (float)sin(i * 0.017); }
        L0 = L;
        for (int i = 0; i < N; i += 300) eqc_process(f, &L[i], &R[i], &L[i], &R[i], N - i < 300 ? N - i : 300);
        int D = eqc_conv_latency(); double err = 0;
        for (int i = 4800; i < N; i++) err = fmax(err, fabs(L[i] - L0[i - D]));
        printf("convoluzione impulso: errore %.2g (ritardo %d campioni = %.1f ms)\n", err, D, D / 48.0);
        CHECK(err < 1e-4, "convoluzione impulso sbagliata: %.3g", err);
        std::vector<float> lr(4 * 48000), rr(4 * 48000); unsigned x = 3;
        for (size_t i = 0; i < lr.size(); i++) { x = x * 1664525u + 1013904223u; double env = exp(-(double)i / 30000.0);
            lr[i] = (float)(env * ((x >> 9) / 8388608.0 - 1)); rr[i] = -lr[i] * 0.8f; }
        eqc_set_ir(f, lr.data(), rr.data(), (int)lr.size());
        auto t0 = std::chrono::steady_clock::now();
        std::vector<float> A(48000 * 5, 0.f), Bv(48000 * 5, 0.f); A[100] = 1;
        for (size_t i = 0; i < A.size(); i += 512) { int n = (int)std::min<size_t>(512, A.size() - i); eqc_process(f, &A[i], &Bv[i], &A[i], &Bv[i], n); eqc_housekeeping(f); }
        double ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - t0).count();
        double pk = 0; bool fin = true; for (float v : A) { pk = fmax(pk, fabs(v)); if (!std::isfinite(v)) fin = false; }
        printf("convoluzione 4 s stereo: 5 s di audio in %.0f ms (%.1f%% di un core), picco %.2f\n", ms, ms / 50.0, pk);
        CHECK(fin && ms < 4500, "convoluzione troppo lenta o NaN");   // 0.16.0: margine per i Mac Intel piu' vecchi (sotto il 90% di un core)
        eqc_destroy(f);
    }
    {
        eqc_engine *f = eqc_create(48000);
        eqc_destroy(f);
    }
    {   // profilo cuffia salvato dalle bande: profilo + bande come filtri parametrici = stesso suono
        eqc_engine *a = eqc_create(48000), *b = eqc_create(48000);
        double g[EQC_BANDS], gf[EQC_BANDS], qs[EQC_BANDS];
        for (int i = 0; i < EQC_BANDS; i++) g[i] = 4 * sin(i * 0.5) + (i == 20 ? 5 : 0);
        eqc_filter pf[3] = {{EQC_LOWSHELF, 105, 3, 0.7, 1}, {EQC_PEAK, 3000, -2, 1.2, 1}, {EQC_HIGHSHELF, 9000, 2, 0.7, 1}};
        eqc_set_graphic(a, g); eqc_set_param(a, pf, 3, -3);
        eqc_graphic_filters(a, gf); eqc_graphic_qs(a, qs);
        std::vector<eqc_filter> all(pf, pf + 3);
        for (int i = 0; i < EQC_BANDS; i++) if (fabs(gf[i]) > 0.001) all.push_back({EQC_PEAK, eqc_band_freq(i), gf[i], qs[i], 1});
        eqc_set_param(b, all.data(), (int)all.size(), -3);
        double maxerr = 0;
        for (int k = 0; k < 200; k++) { double fr[1] = {20 * pow(1000, k / 199.0)}, oa[1], ob[1]; eqc_response(a, fr, oa, 1); eqc_response(b, fr, ob, 1); maxerr = fmax(maxerr, fabs(oa[0] - ob[0])); }
        printf("profilo cuffia dalle bande: %d filtri, differenza massima %.4f dB\n", (int)all.size(), maxerr);
        CHECK(maxerr < 0.01 && all.size() <= EQC_MAX_PARAM, "profilo dalle bande diverso: %.3f dB", maxerr);
        eqc_destroy(a); eqc_destroy(b);
    }
    {   // nessun click quando si accende/spegne un'impostazione (musica finta: seno con L e R sfasati)
        struct Case { const char *name; void (*apply)(eqc_engine *, eqc_dsp &, int); };
        static const Case cases[] = {
            {"ampiezza", [](eqc_engine *, eqc_dsp &d, int on) { d.width_on = on; d.width = 0.2; }},
            {"crossfeed", [](eqc_engine *, eqc_dsp &d, int on) { d.xfeed_on = on; d.xfeed_level = 2; }},
            {"compressore", [](eqc_engine *, eqc_dsp &d, int on) { d.comp_on = on; d.comp_preset = 2; }},
            {"bilanciamento", [](eqc_engine *, eqc_dsp &d, int on) { d.bal_on = on; d.balance = 0.8; }},
            {"limitatore: spento", [](eqc_engine *e, eqc_dsp &, int on) { eqc_set_limiter(e, on ? 0 : 1, -6); }},
            {"limitatore: true-peak", [](eqc_engine *e, eqc_dsp &, int on) { eqc_set_limiter(e, on ? 2 : 1, -6); }},
            {"limitatore: valvolare", [](eqc_engine *e, eqc_dsp &, int on) { eqc_set_limiter(e, on ? 3 : 1, -6); }},
            {"limitatore: nastro", [](eqc_engine *e, eqc_dsp &, int on) { eqc_set_limiter(e, on ? 4 : 1, -6); }},
            {"elettronica", [](eqc_engine *, eqc_dsp &d, int on) { d.elec_on = on; d.elec_amount = 2; d.elec_h2 = 3; d.elec_h3 = 1; d.elec_bass = 4; d.elec_air = -6; }},
            {"casse", [](eqc_engine *, eqc_dsp &d, int on) { d.spk_on = on; d.spk_n = 1; d.spk[0] = eqc_filter{EQC_PEAK, 3000, 6, 1, 1}; }},
            {"ritardo e scambio", [](eqc_engine *, eqc_dsp &d, int on) { d.delay_l_ms = on ? 6 : 0; d.swap_lr = on; }},
            {"punch", [](eqc_engine *, eqc_dsp &d, int on) { d.punch_on = on; d.punch = 1; }},
            {"ambiente", [](eqc_engine *, eqc_dsp &d, int on) { d.amb_on = on; d.amb = 1; }},
        };
        for (const Case &c : cases) {
            eqc_engine *f = eqc_create(48000);
            eqc_set_limiter(f, 1, -6);
            eqc_dsp d; std::memset(&d, 0, sizeof(d)); d.width = 1; d.xfeed_level = 1; d.mac_volume = 1; d.ceiling_db = 99; d.loud_strength = 0.5; d.bass_db = 3;
            const int N = 48000; std::vector<float> L(N), R(N);
            for (int i = 0; i < N; i++) { L[i] = 0.3f * (float)sin(2 * M_PI * 440 * i / 48000.0); R[i] = 0.3f * (float)sin(2 * M_PI * 440 * i / 48000.0 + 1.1); }
            double worst = 0;
            for (int phase = 0; phase < 2; phase++) {   // acceso a meta', spento ai tre quarti
                std::vector<float> a = L, b = R;
                for (int i = 0; i < N; i += 256) {
                    int n = N - i < 256 ? N - i : 256;
                    if (i == 16384) { c.apply(f, d, phase == 0 ? 1 : 0); eqc_set_dsp(f, &d); }
                    eqc_process(f, &a[i], &b[i], &a[i], &b[i], n);
                }
                for (int i = 2000; i < N; i++) {
                    worst = fmax(worst, fabs(a[i] - a[i - 1])); worst = fmax(worst, fabs(b[i] - b[i - 1]));
                }
            }
            double natural = 0.3 * 2 * M_PI * 440 / 48000.0;   // salto massimo di un seno puro: ~0.017
            printf("click %-24s salto massimo %.3f (seno puro %.3f)\n", c.name, worst, natural);
            CHECK(worst < 0.07, "click accendendo %s: salto %.3f", c.name, worst);
            eqc_destroy(f);
        }
    }
    {   // la curva mostrata = quello che si sente: bande + profilo cuffia + presenza + elettronica x4 + casse + livello, misurato con toni
        eqc_engine *f = eqc_create(48000);
        double g[EQC_BANDS]; for (int i = 0; i < EQC_BANDS; i++) g[i] = 5 * sin(i * 0.45);
        eqc_set_graphic(f, g);
        eqc_filter pf[2] = {{EQC_LOWSHELF, 105, 4, 0.7, 1}, {EQC_PEAK, 3000, -3, 1.2, 1}};
        eqc_set_param(f, pf, 2, -5);
        eqc_set_presence(f, 3);
        eqc_dsp d; std::memset(&d, 0, sizeof(d)); d.width = 1; d.xfeed_level = 1; d.mac_volume = 1; d.ceiling_db = 99; d.loud_strength = 0.5; d.bass_db = 3;
        d.elec_on = 1; d.elec_amount = 2; d.elec_bass = 4; d.elec_bloom = 2.4; d.elec_pres = 1; d.elec_air = -6; d.elec_zout = 3;
        d.spk_on = 1; d.spk_n = 2; d.spk[0] = eqc_filter{EQC_LOWSHELF, 120, 3, 0.7, 1}; d.spk[1] = eqc_filter{EQC_PEAK, 5000, -2, 1.5, 1};
        eqc_set_dsp(f, &d);
        eqc_set_level(f, -3);
        double maxdiff = 0;
        for (double fq : {50.0, 90.0, 200.0, 1000.0, 3000.0, 8000.0, 14000.0}) {
            double fr[1] = {fq}, o[1]; eqc_response(f, fr, o, 1);
            double meas = tone(f, fq, 0.05f);
            maxdiff = fmax(maxdiff, fabs(meas - (o[0] - 3)));
        }
        printf("curva vs suono misurato: differenza massima %.2f dB (curva senza il Livello -3 dB)\n", maxdiff);
        CHECK(maxdiff < 0.5, "la curva non corrisponde al suono: %.2f dB", maxdiff);
        eqc_destroy(f);
    }
    {   // il limitatore lavora e lo dice: segnale forte -> riduzione, piano -> niente; l'uscita non supera la soglia
        eqc_engine *f = eqc_create(48000);
        eqc_set_limiter(f, 1, -6);
        const int N = 48000; std::vector<float> L(N), R(N);
        for (int i = 0; i < N; i++) L[i] = R[i] = 0.9f * (float)sin(2 * M_PI * 300 * i / 48000.0);
        for (int i = 0; i < N; i += 256) eqc_process(f, &L[i], &R[i], &L[i], &R[i], 256 < N - i ? 256 : N - i);
        double lim = eqc_take_limiter_db(f), mx = 0; for (int i = 4000; i < N; i++) mx = fmax(mx, fabs(L[i]));
        printf("limitatore: riduzione %.1f dB, picco in uscita %.3f (soglia %.3f)\n", lim, mx, pow(10, -6 / 20.0));
        CHECK(lim < -2 && mx <= pow(10, -6 / 20.0) * 1.02, "limitatore non limita: %.1f dB picco %.3f", lim, mx);
        for (int i = 0; i < N; i++) L[i] = R[i] = 0.1f * (float)sin(2 * M_PI * 300 * i / 48000.0);
        for (int rep = 0; rep < 2; rep++) {   // il primo giro lascia risalire il guadagno, il secondo e' a regime
            for (int i = 0; i < N; i++) L[i] = R[i] = 0.1f * (float)sin(2 * M_PI * 300 * i / 48000.0);
            eqc_take_limiter_db(f);
            for (int i = 0; i < N; i += 256) eqc_process(f, &L[i], &R[i], &L[i], &R[i], 256 < N - i ? 256 : N - i);
        }
        double lim2 = eqc_take_limiter_db(f);
        CHECK(lim2 > -0.5, "limitatore agisce su segnale piano: %.1f dB", lim2);
        eqc_destroy(f);
    }
    eqc_destroy(e);
    printf(fails ? "%d prove fallite\n" : "tutte le prove passate\n", fails);
    return fails ? 1 : 0;
}
