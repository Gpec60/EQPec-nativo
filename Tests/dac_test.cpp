// Prove del DAC virtuale
#include "eqcore.h"
#include <chrono>
#include <cmath>
#include <cstdio>
#include <vector>
#include <algorithm>

static int fails = 0;
static void check(bool ok, const char *what, double v) { printf("%s %s (%.2f)\n", ok ? "ok " : "NO ", what, v); if (!ok) fails++; }

// errore (dB) rispetto al diretto ritardato; ritorna anche il tempo di calcolo / tempo di musica
static double run(double fs, int filter, int listen, double amount, int conv, double *load) {
    eqc_engine *e = eqc_create(fs);
    eqc_set_limiter(e, EQC_LIM_OFF, 0);
    eqc_dac d = {1, listen, filter, conv, amount, 1, 2, 0};
    eqc_set_dac(e, &d);
    const int n = (int)fs * 2;
    std::vector<float> l(n), r(n), ol(n), orr(n);
    for (int i = 0; i < n; i++) l[i] = r[i] = (float)(0.5 * std::sin(2 * M_PI * 997.0 * i / fs));
    auto t0 = std::chrono::steady_clock::now();
    for (int i = 0; i < n; i += 512) { int m = n - i < 512 ? n - i : 512; eqc_process(e, &l[i], &r[i], &ol[i], &orr[i], m); }
    if (load) *load = std::chrono::duration<double>(std::chrono::steady_clock::now() - t0).count() / 2.0;
    const int P = 600;   // 0.48.2 (eqdac::kFix) ritardo sempre uguale (era quello del filtro)
    (void)filter;
    double se = 0, ss = 0;
    for (int i = n / 2; i < n; i++) { double a = l[i - P], er = ol[i] - a; se += er * er; ss += a * a; if (!std::isfinite(ol[i])) return 999; }
    eqc_destroy(e);
    return 10 * std::log10(se / ss + 1e-30);
}

// ampiezza (dB) di un seno a f, a regime
static double gain(double fs, int filter, double f) {
    eqc_engine *e = eqc_create(fs);
    eqc_set_limiter(e, EQC_LIM_OFF, 0);
    eqc_dac d = {1, 0, filter, 2, 0, 1, 2, 0, 24};
    eqc_set_dac(e, &d);
    const int n = (int)fs;
    std::vector<float> l(n), r(n), ol(n), orr(n);
    for (int i = 0; i < n; i++) l[i] = r[i] = (float)(0.5 * std::sin(2 * M_PI * f * i / fs));
    for (int i = 0; i < n; i += 441) eqc_process(e, &l[i], &r[i], &ol[i], &orr[i], std::min(441, n - i));
    double s = 0; for (int i = n / 2; i < n; i++) s += (double)ol[i] * ol[i];
    eqc_destroy(e);
    return 10 * std::log10(s / (n / 2) / 0.125);
}
static double run24(double fs) {
    eqc_engine *e = eqc_create(fs);
    eqc_set_limiter(e, EQC_LIM_OFF, 0);
    eqc_dac d = {1, 0, 2, 2, 0, 1, 2, 0, 24};
    eqc_set_dac(e, &d);
    const int n = (int)fs * 2, P = 600;   // 0.48.2 ritardo fisso
    std::vector<float> l(n), r(n), ol(n), orr(n);
    for (int i = 0; i < n; i++) l[i] = r[i] = (float)(0.5 * std::sin(2 * M_PI * 997.0 * i / fs));
    for (int i = 0; i < n; i += 441) eqc_process(e, &l[i], &r[i], &ol[i], &orr[i], std::min(441, n - i));
    double se = 0, ss = 0; for (int i = n / 2; i < n; i++) { double a = l[i - P], er = ol[i] - a; se += er * er; ss += a * a; }
    eqc_destroy(e);
    return 10 * std::log10(se / ss + 1e-30);
}

static void harm(int stage, double f, double *h2, double *h3) {
    const double fs = 48000; eqc_engine *e = eqc_create(fs); eqc_set_limiter(e, EQC_LIM_OFF, 0);
    eqc_dac d = {1, 0, 0, 2, 0, 1, 2, 0, 24, stage}; eqc_set_dac(e, &d);
    const int n = 96000; std::vector<float> l(n), r(n), ol(n), orr(n);
    for (int i = 0; i < n; i++) l[i] = r[i] = (float)(0.5 * std::sin(2 * M_PI * f * i / fs));
    for (int i = 0; i < n; i += 480) eqc_process(e, &l[i], &r[i], &ol[i], &orr[i], 480);
    auto lv = [&](double g) { double re = 0, im = 0, w = 0; for (int i = n / 2; i < n; i++) { double h = 0.5 - 0.5 * std::cos(2 * M_PI * (i - n / 2) / (n / 2)); re += h * ol[i] * std::cos(2 * M_PI * g * i / fs); im += h * ol[i] * std::sin(2 * M_PI * g * i / fs); w += h; } return 2 * std::sqrt(re * re + im * im) / w; };
    double a1 = lv(f); *h2 = 20 * std::log10(lv(2 * f) / a1 + 1e-12); *h3 = 20 * std::log10(lv(3 * f) / a1 + 1e-12);
    eqc_destroy(e);
}

int main() {
    const double rates[3] = {44100, 96000, 192000};
    for (double fs : rates)
        for (int f = 0; f < 4; f++) {
            double load = 0, db = run(fs, f, 0, 0, 2, &load);
            printf("   %.0f Hz filtro %d: errore %.1f dB, carico %.0f%%\n", fs, f, db, load * 100);
            check(db < (f == 3 ? -45 : -75), "DAC ideale fedele (filtro e ritardo giusti)", db);
        }
    // filtri di carattere: ampiezza a 1 kHz invariata, a 18 kHz NOS e lento scendono, fase minima no
    for (int f : {4, 5, 6}) {
        double a1 = gain(44100, f, 1000), a18 = gain(44100, f, 18000);
        printf("   filtro %d: 1 kHz %.2f dB, 18 kHz %.2f dB\n", f, a1, a18);
        check(std::fabs(a1) < 0.3, "filtro di carattere: medi invariati", a1);
        if (f == 4) check(std::fabs(a18) < 0.3, "fase minima: alti invariati", a18);
        else check(a18 < -1.0 && a18 > -6, "lento / NOS: alti che scendono dolcemente", a18);
    }
    double e16 = run(44100, 2, 0, 0, 2, nullptr), e24 = run24(44100);
    check(e24 < e16 - 5, "24 bit: piu' fedele del 16 bit", e24);
    {   // picchi fra i campioni: seno a fs/4 sfasato di 45 gradi, campioni a 0,99, vero picco +2,6 dB: non deve tagliare
        eqc_engine *e = eqc_create(44100); eqc_set_limiter(e, EQC_LIM_OFF, 0);
        eqc_dac d = {1, 0, 2, 2, 0, 1, 2, 0, 24}; eqc_set_dac(e, &d);
        const int n = 88200; std::vector<float> l(n), r(n), ol(n), orr(n);
        for (int i = 0; i < n; i++) l[i] = r[i] = (float)(0.99 * 1.41421356 * std::sin(M_PI / 2 * i + M_PI / 4) / 1.41421356 * 1.0);
        for (int i = 0; i < n; i += 441) eqc_process(e, &l[i], &r[i], &ol[i], &orr[i], 441);
        const int D = 600; double se = 0, ss = 0;   // 0.48.2 ritardo fisso
        for (int i = n / 2; i < n; i++) { double er = ol[i] - l[i - D]; se += er * er; ss += (double)l[i - D] * l[i - D]; }
        eqc_destroy(e);
        check(10 * std::log10(se / ss) < -60, "picchi fra i campioni non tagliati", 10 * std::log10(se / ss));
    }
    // stadio d'uscita: valvola = 2a armonica dominante, op-amp quasi niente, trasformatore 3a sui bassi
    for (int stg = 1; stg <= 4; stg++) {
        double h2, h3; harm(stg, stg == 4 ? 60.0 : 1000.0, &h2, &h3);
        printf("   stadio %d: 2a %.1f dB, 3a %.1f dB\n", stg, h2, h3);
        check(h2 < -54 && h3 < -54, "stadio d'uscita delicato (sotto lo 0,2% a -6 dB)", std::max(h2, h3));
        if (stg == 3) check(h2 > h3 + 10, "valvola: seconda armonica dominante", h2 - h3);
        if (stg == 1) check(h2 < -90 && h3 < -74, "op-amp: pulito", h3);
    }
    // noise shaping 5: a 16 bit, rumore nella banda udibile molto piu' basso dell'ordine 2, e stabile anche a pieno volume
    {
        auto err = [](int shape, double amp) {
            eqc_engine *e = eqc_create(44100); eqc_set_limiter(e, EQC_LIM_OFF, 0);
            eqc_dac d = {1, 0, 1, 2, 0, 1, shape, 0, 16, 0, 0, 0}; eqc_set_dac(e, &d);
            const int n = 88200, D = 600; /* 0.48.2 ritardo fisso */ std::vector<float> l(n), r(n), ol(n), orr(n);
            for (int i = 0; i < n; i++) l[i] = r[i] = (float)(amp * std::sin(2 * M_PI * 997.0 * i / 44100));
            for (int i = 0; i < n; i += 441) eqc_process(e, &l[i], &r[i], &ol[i], &orr[i], 441);
            double se = 0, ss = 0, pk = 0; for (int i = n / 2; i < n; i++) { double er = ol[i] - l[i - D]; se += er * er; ss += (double)l[i - D] * l[i - D]; pk = std::max(pk, std::fabs((double)ol[i])); }
            eqc_destroy(e); return std::isfinite(pk) ? 10 * std::log10(se / ss) : 999.0;
        };
        double e2 = err(2, 0.5), e5 = err(5, 0.5), e5f = err(5, 0.97);
        printf("   noise shaping 16 bit: ordine 2 %.1f dB, ordine 5 %.1f dB, ordine 5 a pieno volume %.1f dB\n", e2, e5, e5f);
        check(e5 < e2 - 6, "noise shaping 5: piu' pulito dell'ordine 2", e5);
        check(e5f < -60, "noise shaping 5: stabile a pieno volume", e5f);
    }
    // carattere: caldo e morbido abbassano un po' gli alti, incisivo alza la presenza
    {
        double g = gain(44100, 1, 1000);
        auto gc = [](int ch, double f) {
            eqc_engine *e = eqc_create(44100); eqc_set_limiter(e, EQC_LIM_OFF, 0);
            eqc_dac d = {1, 0, 1, 2, 0, 1, 2, 0, 24, 0, 0, ch}; eqc_set_dac(e, &d);
            const int n = 44100; std::vector<float> l(n), r(n), ol(n), orr(n);
            for (int i = 0; i < n; i++) l[i] = r[i] = (float)(0.5 * std::sin(2 * M_PI * f * i / 44100));
            for (int i = 0; i < n; i += 441) eqc_process(e, &l[i], &r[i], &ol[i], &orr[i], 441);
            double s = 0; for (int i = n / 2; i < n; i++) s += (double)ol[i] * ol[i];
            eqc_destroy(e); return 10 * std::log10(s / (n / 2) / 0.125);
        };
        double w = gc(1, 14000), inc = gc(2, 4000), sm = gc(3, 16000), mid = gc(3, 1000);
        printf("   carattere: caldo 14k %.2f, incisivo 4k %.2f, morbido 16k %.2f, morbido 1k %.2f dB\n", w, inc, sm, mid);
        check(w < -0.6 && inc > 0.5 && sm < -1.2 && std::fabs(mid) < 0.2 && std::fabs(g) < 0.3, "carattere: piccole differenze dove devono essere", sm);
    }
    double typ = run(44100, 2, 0, 1, 2, nullptr), bad = run(44100, 2, 0, 100, 0, nullptr);
    check(typ < -70, "DAC tipico: errore piccolo", typ);
    check(bad > typ + 10, "DAC scadente: errore chiaramente maggiore", bad);
    check(run(44100, 2, 1, 100, 0, nullptr) < -100, "Diretto = ingresso ritardato", 0);
    // cambi continui mentre suona: niente numeri non validi ne' picchi
    eqc_engine *e = eqc_create(44100);
    std::vector<float> l(512), r(512);
    double pk = 0; long k = 0;
    for (int it = 0; it < 600; it++) {
        if (it % 7 == 0) { eqc_dac d = {(it / 7) % 9 != 0, (it / 7) % 3, (it / 14) % 7, (it / 7) % 4, 100, it % 5, (it / 7) % 3, it % 2, (it / 21) % 2 ? 24 : 16}; eqc_set_dac(e, &d); }
        if (it == 300) eqc_set_sample_rate(e, 96000);
        for (int i = 0; i < 512; i++, k++) l[i] = r[i] = (float)(0.5 * std::sin(0.14 * k));
        eqc_process(e, l.data(), r.data(), l.data(), r.data(), 512);
        eqc_housekeeping(e);
        for (float v : l) { if (!std::isfinite(v)) pk = 99; else if (std::fabs(v) > pk) pk = std::fabs(v); }
    }
    eqc_destroy(e);
    check(pk <= 1.0, "cambi a raffica senza numeri non validi", pk);
    return fails ? 1 : 0;
}
