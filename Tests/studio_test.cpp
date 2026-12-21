// Prove delle funzioni "Studio" (0.10.0): fase lineare, EQ dinamico, allineamento, Mid/Side, true-peak x4,
// compensazione del limitatore, dithering, scala di Bark.
// clang++ -std=c++17 -O2 -ISources/EQCore/include Sources/EQCore/eqcore.cpp Tests/studio_test.cpp
#include "eqcore.h"
#include <cmath>
#include <cstdio>
#include <cstring>
#include <vector>
#include <chrono>
static int fails = 0;
#define CHECK(c, ...) do { if (!(c)) { fails++; printf("FALLITO: " __VA_ARGS__); printf("\n"); } } while (0)
typedef std::vector<float> V;
static const double FS = 48000;

static void run(eqc_engine *e, V &L, V &R, int blk = 256) {
    for (size_t i = 0; i < L.size(); i += blk) { int n = (int)std::min<size_t>(blk, L.size() - i); eqc_process(e, &L[i], &R[i], &L[i], &R[i], n); }
}
static eqc_dsp off() { eqc_dsp d; std::memset(&d, 0, sizeof(d)); d.width = 1; d.xfeed_level = 1; d.mac_volume = 1; d.loud_strength = 0.5; d.bass_db = 3; d.ceiling_db = 99; return d; }
// ampiezza e fase di una frequenza in un tratto (correlazione)
static void ap(const V &x, size_t a, size_t b, double f, double &amp, double &ph) {
    double c = 0, s = 0;
    for (size_t i = a; i < b; i++) { c += x[i] * cos(2 * M_PI * f * i / FS); s += x[i] * sin(2 * M_PI * f * i / FS); }
    amp = 2 * sqrt(c * c + s * s) / (b - a); ph = atan2(c, s);
}
static double gain_db(eqc_engine *e, double f, double amp, int ms = 0) {   // ms: 0 L=R, 1 L=-R
    const int N = 96000; V L(N), R(N);
    for (int i = 0; i < N; i++) { L[i] = (float)(amp * sin(2 * M_PI * f * i / FS)); R[i] = ms ? -L[i] : L[i]; }
    run(e, L, R);
    double a, p; ap(L, 60000, 96000, f, a, p);
    return 20 * log10(a / amp);
}
// picco vero (x16, sinc lunga)
static double true_peak(const V &x, size_t a, size_t b) {
    double pk = 0;
    for (size_t i = a; i < b; i++)
        for (int k = 0; k < 16; k++) {
            double t = i + k / 16.0, v = 0;
            for (int j = -48; j <= 48; j++) {
                long n = (long)i + j; if (n < 0 || n >= (long)x.size()) continue;
                double d = t - n, sc = fabs(d) < 1e-12 ? 1 : sin(M_PI * d) / (M_PI * d);
                double w = 0.5 + 0.5 * cos(M_PI * d / 49);
                v += x[n] * sc * w;
            }
            pk = fmax(pk, fabs(v));
        }
    return pk;
}

int main() {
    // 1. Preciso: fase lineare = risposta simmetrica, stesso modulo della curva, ritardo dichiarato giusto
    {
        eqc_engine *e = eqc_create(FS);
        double g[EQC_BANDS] = {0}; g[17] = 6; g[5] = -6; g[26] = 4; eqc_set_graphic(e, g);
        eqc_dsp d = off(); d.lin_on = 1; eqc_set_dsp(e, &d);
        int lat = eqc_extra_latency(e);
        CHECK(lat == 16384 / 2 + 256, "ritardo Preciso %d", lat);
        V L(48000, 0.f), R(48000, 0.f); run(e, L, R);   // cambio di struttura e riempimento
        const int N = 65536; V a(N, 0.f), b(N, 0.f); a[0] = b[0] = 0.1f;
        eqc_set_limiter(e, EQC_LIM_OFF, 0);
        run(e, a, b);
        int pk = 0; for (int i = 0; i < N; i++) if (fabs(a[i]) > fabs(a[pk])) pk = i;
        for (float &v : a) v *= 10;
        CHECK(pk == lat, "picco dell'impulso a %d (atteso %d)", pk, lat);
        double asym = 0, mx = fabs(a[pk]);
        for (int k = 1; k < 8000; k++) asym = fmax(asym, fabs(a[pk + k] - a[pk - k]));
        CHECK(asym < 1e-5 * mx + 1e-6, "risposta non simmetrica: %.3g", asym);
        printf("Preciso: ritardo %d campioni (%.0f ms a 48 kHz), asimmetria %.2g\n", lat, lat / 48.0, asym);
        double worst = 0;
        for (double f : {40.0, 63.0, 100.0, 300.0, 1000.0, 3000.0, 8000.0, 12000.0, 16000.0}) {
            double re = 0, im = 0;
            for (int i = 0; i < N; i++) { re += a[i] * cos(2 * M_PI * f * i / FS); im -= a[i] * sin(2 * M_PI * f * i / FS); }
            double m = 10 * log10(re * re + im * im), r; eqc_response(e, &f, &r, 1);
            worst = fmax(worst, fabs(m - r));
            CHECK(fabs(m - r) < 0.3, "Preciso %.0f Hz: %.2f dB invece di %.2f", f, m, r);
        }
        printf("Preciso: differenza massima dalla curva %.2f dB (40 Hz-16 kHz)\n", worst);
        // bypass con Preciso: il diretto e' ritardato uguale (confronto A/B a tempo)
        eqc_set_bypass(e, 1); V z1(48000, 0.f), z2(48000, 0.f); run(e, z1, z2);
        V c(N, 0.f), c2(N, 0.f); c[0] = c2[0] = 1; run(e, c, c2);
        CHECK(fabs(c[lat] - 1) < 1e-6, "bypass Preciso: impulso a %d = %.3f", lat, c[lat]);
        eqc_set_bypass(e, 0);
        // spento di nuovo: identico all'ingresso
        d.lin_on = 0; eqc_set_dsp(e, &d); for (double &v : g) v = 0; eqc_set_graphic(e, g);
        V q1(48000, 0.f), q2(48000, 0.f); run(e, q1, q2);
        V s1(9600), s2(9600); for (int i = 0; i < 9600; i++) { s1[i] = 0.3f * (float)sin(i * 0.05); s2[i] = -s1[i]; }
        V o1 = s1, o2 = s2; run(e, o1, o2);
        double md = 0; for (int i = 0; i < 9600; i++) md = fmax(md, fabs(o1[i] - s1[i]));
        CHECK(md == 0, "Preciso spento: non identico (%.3g)", md);
        // costo
        d.lin_on = 1; g[17] = 6; eqc_set_graphic(e, g); eqc_set_dsp(e, &d);
        V nL(480000), nR(480000); unsigned x = 1; for (size_t i = 0; i < nL.size(); i++) { x = x * 1664525u + 1013904223u; nL[i] = nR[i] = ((x >> 8) / 8388608.0f - 1) * 0.3f; }
        auto t0 = std::chrono::steady_clock::now(); run(e, nL, nR, 512);
        double sec = std::chrono::duration<double>(std::chrono::steady_clock::now() - t0).count();
        printf("Preciso: %.1f%% di un core (10 s di audio in %.2f s)\n", sec / 10 * 100, sec);
        CHECK(sec / 10 < 0.15, "Preciso troppo pesante: %.0f%%", sec * 10);
        eqc_destroy(e);
    }
    // 2. EQ dinamico: lavora solo sopra la soglia
    {
        eqc_engine *e = eqc_create(FS);
        eqc_dsp d = off(); d.dyn_n = 1; d.dyn[0] = {1, 3000, 1.4, -30, 6}; eqc_set_dsp(e, &d);
        double loud = gain_db(e, 3000, 0.3), soft = gain_db(e, 3000, 0.005), other = gain_db(e, 500, 0.3);
        printf("EQ dinamico 3 kHz soglia -30, max -6: forte %.2f dB, piano %.2f dB, 500 Hz forte %.2f dB\n", loud, soft, other);
        CHECK(fabs(loud + 6) < 0.5, "dinamico forte %.2f", loud);
        CHECK(fabs(soft) < 0.1, "dinamico piano %.2f", soft);
        CHECK(fabs(other) < 1.0, "dinamico fuori banda %.2f", other);
        d.dyn[0].on = 0; eqc_set_dsp(e, &d);
        double back = gain_db(e, 3000, 0.3);
        CHECK(fabs(back) < 0.05, "dinamico spento non torna a 0: %.2f", back);
        eqc_destroy(e);
    }
    // 3. Allineamento al microsecondo
    {
        eqc_engine *e = eqc_create(FS);
        eqc_dsp d = off(); d.align_on = 1; d.align_us = 100; eqc_set_dsp(e, &d);
        for (double f : {1000.0, 3000.0}) {
            const int N = 96000; V L(N), R(N);
            for (int i = 0; i < N; i++) L[i] = R[i] = (float)(0.3 * sin(2 * M_PI * f * i / FS));
            run(e, L, R);
            double al, pl, ar, pr; ap(L, 60000, 96000, f, al, pl); ap(R, 60000, 96000, f, ar, pr);
            double dp = pl - pr; while (dp > M_PI) dp -= 2 * M_PI; while (dp < -M_PI) dp += 2 * M_PI;
            double us = dp / (2 * M_PI * f) * 1e6;
            printf("Allineamento +100 us a %.0f Hz: misurato %.2f us, livello D-S %.3f dB\n", f, us, 20 * log10(ar / al));
            CHECK(fabs(us - 100) < 1.0, "allineamento %.2f us", us);
            CHECK(fabs(20 * log10(ar / al)) < 0.1, "allineamento cambia il livello");
        }
        eqc_destroy(e);
    }
    // 4. Mid/Side: EQ solo al centro non tocca i lati, e viceversa
    {
        eqc_engine *e = eqc_create(FS);
        double g[EQC_BANDS] = {0}; g[17] = 6; eqc_set_graphic(e, g);
        eqc_dsp d = off(); d.ms_mode = 1; eqc_set_dsp(e, &d);
        double mid = gain_db(e, 1000, 0.1, 0), side = gain_db(e, 1000, 0.1, 1);
        d.ms_mode = 2; eqc_set_dsp(e, &d);
        double mid2 = gain_db(e, 1000, 0.1, 0), side2 = gain_db(e, 1000, 0.1, 1);
        printf("Mid/Side: solo centro -> centro %+.2f lati %+.2f; solo lati -> centro %+.2f lati %+.2f dB\n", mid, side, mid2, side2);
        CHECK(fabs(mid - 6) < 0.3 && fabs(side) < 0.01, "Mid");
        CHECK(fabs(mid2) < 0.01 && fabs(side2 - 6) < 0.3, "Side");
        d.lin_on = 1; eqc_set_dsp(e, &d);   // anche con Preciso
        double side3 = gain_db(e, 1000, 0.1, 1), mid3 = gain_db(e, 1000, 0.1, 0);
        CHECK(fabs(mid3) < 0.05 && fabs(side3 - 6) < 0.3, "Side + Preciso: centro %.2f lati %.2f", mid3, side3);
        eqc_destroy(e);
    }
    // 5. True-peak x4: picchi fra i campioni (seno a fs/4 sfasato di 45 gradi: campioni a 0,707 del picco vero)
    {
        eqc_engine *e = eqc_create(FS);
        eqc_set_limiter(e, EQC_LIM_TRUEPEAK, -1.0);
        const int N = 48000; V L(N), R(N);
        for (int i = 0; i < N; i++) { double env = (i / 4800) % 2 ? 1.2 : 0.3; L[i] = R[i] = (float)(env * sin(M_PI / 2 * i + M_PI / 4)); }
        double inS = 0; for (int i = 0; i < N; i++) inS = fmax(inS, fabs(L[i]));
        run(e, L, R);
        double tp = true_peak(L, 4800, N), smp = 0; for (int i = 4800; i < N; i++) smp = fmax(smp, fabs(L[i]));
        printf("True-peak x8 (soglia -1,0 dBTP): ingresso campioni %.2f dB / vero +1,58 dB -> uscita campioni %.2f dB, vero %.2f dBTP\n",
               20 * log10(inS), 20 * log10(smp), 20 * log10(tp));
        CHECK(20 * log10(tp) < -0.9, "true-peak in uscita %.2f dBTP", 20 * log10(tp));
        // musica finta con transienti
        eqc_engine *f = eqc_create(FS); eqc_set_limiter(f, EQC_LIM_TRUEPEAK, -1.0);
        double g[EQC_BANDS] = {0}; g[26] = 9; g[28] = 9; eqc_set_graphic(f, g);
        V a(96000), b(96000); unsigned x = 7;
        for (int i = 0; i < 96000; i++) { x = x * 1664525u + 1013904223u; double n = ((x >> 8) / 8388608.0 - 1); a[i] = (float)(0.25 * n + ((i % 9000) < 40 ? 0.7 : 0)); b[i] = (float)(0.25 * n * 0.8); }
        run(f, a, b);
        double t2 = fmax(true_peak(a, 48000, 72000), true_peak(b, 48000, 72000));
        printf("True-peak su rumore con acuti +9 dB e colpi: uscita vera %.2f dBTP\n", 20 * log10(t2));
        CHECK(20 * log10(t2) < -0.85, "true-peak rumore %.2f dBTP", 20 * log10(t2));
        eqc_destroy(e); eqc_destroy(f);
    }
    // 6. Compensazione: limitatore acceso o spento = stesso livello percepito
    {
        auto loud = [](int type, int comp, double thr) {
            eqc_engine *e = eqc_create(FS);
            eqc_set_limiter(e, type, thr);
            eqc_dsp d = off(); d.lim_comp = comp; eqc_set_dsp(e, &d);
            const int N = 48000 * 25; V L(N), R(N); unsigned x = 3; double lp = 0;
            for (int i = 0; i < N; i++) {
                x = x * 1664525u + 1013904223u; double n = ((x >> 8) / 8388608.0 - 1); lp += (n - lp) * 0.2;
                double beat = 1 + ((i % 12000) < 3000 ? 3.0 * exp(-(i % 12000) / 900.0) : 0);   // colpi: lo stesso suono piu' forte
                L[i] = R[i] = (float)(0.3 * lp * beat);
            }
            run(e, L, R);
            double s = 0; for (int i = N - 48000 * 6; i < N; i++) s += (double)L[i] * L[i];
            double mk = eqc_lim_makeup_db(e); eqc_destroy(e);
            return std::make_pair(10 * log10(s / (48000 * 6)), mk);
        };
        double ref = loud(EQC_LIM_OFF, 0, 0).first;
        auto tpN = loud(EQC_LIM_TRUEPEAK, 0, -6), tpC = loud(EQC_LIM_TRUEPEAK, 1, -6), tbN = loud(EQC_LIM_TUBE, 0, -1), tbC = loud(EQC_LIM_TUBE, 1, -1);
        printf("Compensazione: true-peak -6 dB senza %+.2f dB, con %+.2f dB (alza %.1f dB); valvolare -1 dB senza %+.2f, con %+.2f dB\n",
               tpN.first - ref, tpC.first - ref, tpC.second, tbN.first - ref, tbC.first - ref);
        CHECK(tpN.first - ref < -0.7, "il segnale di prova non fa lavorare il limitatore");
        CHECK(fabs(tpC.first - ref) < 0.5, "compensazione true-peak %.2f dB", tpC.first - ref);
        CHECK(fabs(tbC.first - ref) < 0.7, "compensazione valvolare %.2f dB", tbC.first - ref);
    }
    // 7. Dithering 16 bit: uscita sulla griglia, rumore giusto, noise shaping sposta il rumore in alto
    {
        double lowp[2];
        for (int sh = 0; sh < 2; sh++) {
            eqc_engine *e = eqc_create(FS);
            eqc_dsp d = off(); d.dither_bits = 16; d.dither_shape = sh; eqc_set_dsp(e, &d);
            const int N = 96000; V L(N), R(N);
            for (int i = 0; i < N; i++) L[i] = R[i] = (float)(0.1 * sin(2 * M_PI * 997 * i / FS));
            run(e, L, R);
            int off16 = 0; for (int i = 0; i < N; i++) { double v = L[i] * 32768.0; if (fabs(v - std::round(v)) > 1e-6) off16++; }
            CHECK(off16 == 0, "16 bit: %d campioni fuori griglia", off16);
            V z1(N, 0.f), z2(N, 0.f); run(e, z1, z2);
            double s = 0, sl = 0, m = 0;
            for (int i = 1000; i < N; i++) { double v = z1[i] * 32768.0; s += v * v; m += (v - m) * 0.06; sl += m * m; }
            double rms = sqrt(s / (N - 1000)); lowp[sh] = 10 * log10(sl / (N - 1000));
            printf("Dither 16 bit%s: rumore %.2f LSB rms, sotto ~500 Hz %.1f dB\n", sh ? " + noise shaping" : "", rms, lowp[sh]);
            if (!sh) CHECK(rms > 0.35 && rms < 0.7, "rumore TPDF %.2f LSB", rms);
            eqc_destroy(e);
        }
        CHECK(lowp[1] < lowp[0] - 6, "noise shaping non abbassa il rumore in basso (%.1f vs %.1f)", lowp[1], lowp[0]);
        eqc_engine *e = eqc_create(FS); eqc_dsp d = off(); d.dither_bits = 24; eqc_set_dsp(e, &d);
        V L(9600), R(9600); for (int i = 0; i < 9600; i++) L[i] = R[i] = (float)(0.3 * sin(i * 0.01)); V L0 = L;
        run(e, L, R);
        double md = 0; int og = 0; for (int i = 0; i < 9600; i++) { md = fmax(md, fabs(L[i] - L0[i])); double v = L[i] * 8388608.0; if (fabs(v - std::round(v)) > 1e-3) og++; }
        CHECK(og == 0 && md < 3.0 / 8388608, "24 bit: fuori griglia %d, differenza %.3g", og, md);
        eqc_destroy(e);
    }
    // 8. Bark: 31 bande sulla scala dell'udito, la curva passa per i cursori
    {
        eqc_engine *e = eqc_create(FS);
        eqc_dsp d = off(); d.bark_on = 1; eqc_set_dsp(e, &d);
        printf("Bark: ");
        for (int i = 0; i < EQC_BANDS; i += 5) printf("%.0f ", eqc_graphic_freq(e, i));
        printf("... %.0f Hz\n", eqc_graphic_freq(e, 30));
        CHECK(fabs(eqc_graphic_freq(e, 0) - 20) < 1 && fabs(eqc_graphic_freq(e, 30) - 18000) < 50, "estremi Bark");
        double g[EQC_BANDS]; for (int i = 0; i < EQC_BANDS; i++) g[i] = 3; eqc_set_graphic(e, g);
        double lo = 99, hi = -99;
        for (int k = 0; k <= 60; k++) { double f = 30 * pow(16000.0 / 30, k / 60.0), r; eqc_response(e, &f, &r, 1); lo = fmin(lo, r); hi = fmax(hi, r); }
        for (int k = 0; k <= 60; k += 4) { double f = 30 * pow(16000.0 / 30, k / 60.0), r; eqc_response(e, &f, &r, 1); printf("%.0f:%.2f ", f, r); } printf("\n");
        printf("Bark: tutte a +3 dB -> curva fra %.2f e %.2f dB (30 Hz-16 kHz)\n", lo, hi);
        CHECK(lo > 2.5 && hi < 3.5, "Bark +3 ondulata: %.2f..%.2f", lo, hi);
        for (double &v : g) v = 0; g[18] = 6; eqc_set_graphic(e, g);
        double f = eqc_graphic_freq(e, 18), r; eqc_response(e, &f, &r, 1);
        CHECK(fabs(r - 6) < 0.2, "Bark banda 18 (%.0f Hz) = %.2f dB", f, r);
        double t = gain_db(e, f, 0.1);
        CHECK(fabs(t - 6) < 0.3, "Bark suono %.2f dB", t);
        d.bark_on = 0; eqc_set_dsp(e, &d);
        CHECK(fabs(eqc_graphic_freq(e, 18) - 1250) < 1, "ritorno a ISO");
        eqc_destroy(e);
    }
    // 9. Tetto (0.10.1): la somma di curva e Livello non supera mai il tetto; il Livello intelligente non lo supera
    {
        eqc_engine *e = eqc_create(FS);
        double g[EQC_BANDS] = {0}; g[17] = 6; eqc_set_graphic(e, g);
        eqc_dsp d = off(); d.ceiling_db = 0; eqc_set_dsp(e, &d);
        double t0 = gain_db(e, 1000, 0.05), h = eqc_headroom_db(e);
        d.ceiling_db = -6; eqc_set_dsp(e, &d); double t6 = gain_db(e, 1000, 0.05);
        d.ceiling_db = 0; eqc_set_dsp(e, &d); eqc_set_level(e, -10); double tl = gain_db(e, 1000, 0.05);
        printf("Tetto: +6 dB a 1 kHz -> con tetto 0 dB %+.2f (abbassa %.1f), tetto -6 %+.2f, con Livello -10 %+.2f dB\n", t0, h, t6, tl);
        CHECK(fabs(t0) < 0.1 && fabs(t6 + 6) < 0.1 && fabs(tl + 4) < 0.1, "tetto");
        eqc_destroy(e);
        eqc_engine *f = eqc_create(FS); eqc_dsp a = off(); a.ceiling_db = 0; a.agc_on = 1; a.agc_amount = 1; eqc_set_dsp(f, &a);
        V L(512), R(512); unsigned x = 5;
        for (int b2 = 0; b2 < 48000 * 20 / 512; b2++) { for (int i = 0; i < 512; i++) { x = x * 1664525u + 1013904223u; L[i] = R[i] = (float)(((x >> 8) / 8388608.0 - 1) * 0.02); } eqc_process(f, L.data(), R.data(), L.data(), R.data(), 512); }
        printf("Tetto: Livello intelligente su musica piana dopo 20 s %+.2f dB (prima poteva +6)\n", eqc_agc_db(f));
        CHECK(eqc_agc_db(f) < 0.01, "il Livello intelligente supera il tetto");
        eqc_destroy(f);
    }
    // 10. Fruscio: le 12 funzioni del log di Giuseppe tutte accese, rumore a -80 dBFS: l'uscita non e' piu' rumorosa
    {
        eqc_engine *e = eqc_create(44100);
        double g[EQC_BANDS] = {0}; g[26] = 4; g[27] = 5; g[3] = 4; eqc_set_graphic(e, g);
        eqc_set_presence(e, 3); eqc_set_limiter(e, EQC_LIM_TRUEPEAK, 0);
        eqc_dsp d = off(); d.ceiling_db = 0;
        d.voice_on = 1; d.voice_db = 4.5; d.xfeed_on = 1; d.width_on = 1; d.width = 1.3; d.amb_on = 1; d.amb = 0.3;
        d.comp_on = 1; d.comp_preset = 1; d.warm_on = 1; d.warm_db = 4; d.exc_on = 1; d.exc = 0.4; d.bplus_on = 1; d.bplus = 0.5;
        d.elec_on = 1; d.elec_amount = 1; d.elec_h2 = 0.8; d.elec_h3 = 0.4; d.elec_bass = 1; d.elec_bloom = 0.5; d.elec_pres = 0.5; d.elec_air = 1;
        d.spk_on = 1; d.spk_n = 1; d.spk[0] = {EQC_PEAK, 120, 3, 1, 1}; d.auto_treble = 2; d.auto_bass = 1;
        eqc_set_dsp(e, &d);
        const int N = 44100 * 6; V L(N), R(N), L0; unsigned x = 11; double amp = pow(10, -80 / 20.0) * sqrt(3.0);
        for (int i = 0; i < N; i++) { x = x * 1664525u + 1013904223u; L[i] = (float)(((x >> 8) / 8388608.0 - 1) * amp); x = x * 1664525u + 1013904223u; R[i] = (float)(((x >> 8) / 8388608.0 - 1) * amp); }
        L0 = L; run(e, L, R);
        auto rms = [](const V &v, int a) { double s = 0; for (size_t i = a; i < v.size(); i++) s += (double)v[i] * v[i]; return 10 * log10(s / (v.size() - a)); };
        // acuti (sopra ~5 kHz): differenza prima-dopo con un passa-alto semplice
        auto hi = [](const V &v, int a) { double s = 0, p = 0; for (size_t i = a; i < v.size(); i++) { double y = v[i] - p; p = v[i]; s += y * y; } return 10 * log10(s / (v.size() - a)); };
        double di = rms(L, 44100) - rms(L0, 44100), dh = hi(L, 44100) - hi(L0, 44100);
        printf("Fruscio con 12 funzioni accese (curva fino a +5 dB, tetto 0): totale %+.2f dB, acuti %+.2f dB, abbassamento automatico %.1f dB\n", di, dh, eqc_headroom_db(e));
        CHECK(di < 0.5 && dh < 0.5, "il fruscio aumenta: %+.2f / %+.2f dB", di, dh);
        eqc_destroy(e);
    }
    printf(fails ? "%d prove Studio fallite\n" : "prove Studio passate\n", fails);
    return fails ? 1 : 0;
}
