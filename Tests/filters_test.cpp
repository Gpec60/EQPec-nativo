// Prove della scheda Filtri (0.11.0): 6 tipi, pendenze 12/24/48, scaffali con S, notch, risposta per gruppi,
// nessun click quando il Consigliere cambia un filtro, nessun cambiamento quando non ci sono filtri.
// clang++ -std=c++17 -O2 -ISources/EQCore/include Sources/EQCore/eqcore.cpp Tests/filters_test.cpp
#include "eqcore.h"
#include <cmath>
#include <cstdio>
#include <cstring>
#include <vector>
#include <complex>
static int fails = 0;
#define CHECK(c, ...) do { if (!(c)) { fails++; printf("FALLITO: " __VA_ARGS__); printf("\n"); } else { printf("ok: " __VA_ARGS__); printf("\n"); } } while (0)
typedef std::vector<float> V;
static const double FS = 48000;
static void run(eqc_engine *e, V &L, V &R, int blk = 256) {
    for (size_t i = 0; i < L.size(); i += blk) { int n = (int)std::min<size_t>(blk, L.size() - i); eqc_process(e, &L[i], &R[i], &L[i], &R[i], n); }
}
static double measure(eqc_engine *e, double f) {
    const int N = 96000; V L(N), R(N);
    for (int i = 0; i < N; i++) L[i] = R[i] = (float)(0.01 * sin(2 * M_PI * f * i / FS));
    run(e, L, R);
    double c = 0, s = 0;
    for (int i = 60000; i < N; i++) { c += L[i] * cos(2 * M_PI * f * i / FS); s += L[i] * sin(2 * M_PI * f * i / FS); }
    return 20 * log10(2 * sqrt(c * c + s * s) / (N - 60000) / 0.01);
}
static double resp(eqc_engine *e, double f, int g = -1) { double o; if (g < 0) eqc_response(e, &f, &o, 1); else eqc_group_response(e, g, &f, &o, 1); return o; }
static eqc_ufilter uf(int t, double f, double g, double q, double s = 0, int ord = 12) { eqc_ufilter u; u.type = t; u.freq = f; u.gain = g; u.q = q; u.slope = s; u.order = ord; u.enabled = 1; return u; }

// riferimento indipendente: formule dell'Audio EQ Cookbook (R. Bristow-Johnson), risposta con i numeri complessi
static double cookbook_db(int type, double fs, double f0, double g, double Q, double S, double f) {
    double A = pow(10, g / 40), w0 = 2 * M_PI * f0 / fs, cw = cos(w0), sw = sin(w0);
    double al = S > 0 ? sw / 2 * sqrt((A + 1 / A) * (1 / S - 1) + 2) : sw / (2 * Q);
    double b0, b1, b2, a0, a1, a2, sa = 2 * sqrt(A) * al;
    switch (type) {
    case EQC_LOWPASS: b0 = (1 - cw) / 2; b1 = 1 - cw; b2 = b0; a0 = 1 + al; a1 = -2 * cw; a2 = 1 - al; break;
    case EQC_HIGHPASS: b0 = (1 + cw) / 2; b1 = -(1 + cw); b2 = b0; a0 = 1 + al; a1 = -2 * cw; a2 = 1 - al; break;
    case EQC_NOTCH: b0 = 1; b1 = -2 * cw; b2 = 1; a0 = 1 + al; a1 = -2 * cw; a2 = 1 - al; break;
    case EQC_LOWSHELF: b0 = A * ((A + 1) - (A - 1) * cw + sa); b1 = 2 * A * ((A - 1) - (A + 1) * cw); b2 = A * ((A + 1) - (A - 1) * cw - sa);
        a0 = (A + 1) + (A - 1) * cw + sa; a1 = -2 * ((A - 1) + (A + 1) * cw); a2 = (A + 1) + (A - 1) * cw - sa; break;
    case EQC_HIGHSHELF: b0 = A * ((A + 1) + (A - 1) * cw + sa); b1 = -2 * A * ((A - 1) + (A + 1) * cw); b2 = A * ((A + 1) + (A - 1) * cw - sa);
        a0 = (A + 1) - (A - 1) * cw + sa; a1 = 2 * ((A - 1) - (A + 1) * cw); a2 = (A + 1) - (A - 1) * cw - sa; break;
    default: b0 = 1 + al * A; b1 = -2 * cw; b2 = 1 - al * A; a0 = 1 + al / A; a1 = -2 * cw; a2 = 1 - al / A;
    }
    std::complex<double> z1 = std::polar(1.0, -2 * M_PI * f / fs), z2 = z1 * z1;
    return 20 * log10(std::abs((b0 + b1 * z1 + b2 * z2) / (a0 + a1 * z1 + a2 * z2)) + 1e-300);
}

int main() {
    // 8. tutti i 6 tipi contro l'Audio EQ Cookbook a 44,1 / 48 / 96 kHz: curva del motore, suono misurato e formula di riferimento
    {
        struct T { int type; double f0, g, q, s; } ts[] = {{EQC_PEAK, 1000, 6, 1.4, 0}, {EQC_PEAK, 8000, -5, 3, 0}, {EQC_LOWSHELF, 100, 4, 0.7071, 0.7},
            {EQC_HIGHSHELF, 8000, -3, 0.7071, 1.0}, {EQC_HIGHPASS, 80, 0, 0.7071, 0}, {EQC_LOWPASS, 12000, 0, 0.7071, 0}, {EQC_NOTCH, 1000, 0, 10, 0}};
        double fr[] = {30, 63, 100, 250, 707, 1000, 1414, 3000, 6000, 8000, 12000, 16000};
        double worstC = 0, worstM = 0;
        for (double fs : {44100.0, 48000.0, 96000.0})
            for (const T &t : ts) {
                eqc_engine *e = eqc_create(fs); eqc_set_limiter(e, EQC_LIM_OFF, 0);
                eqc_ufilter u = uf(t.type, t.f0, t.g, t.q, t.s); eqc_set_user(e, &u, 1);
                for (double f : fr) {
                    double ref = cookbook_db(t.type, fs, t.f0, t.g, t.q, t.s, f), r = resp(e, f);
                    if (ref > -40) worstC = fmax(worstC, fabs(ref - r));
                }
                for (double f : {100.0, 1414.0, 6000.0}) {   // suono vero (sinusoide a 0,01): solo dove la curva e' sopra -40 dB
                    double r = resp(e, f); if (r < -40) continue;
                    const int N = (int)(fs * 2); V L(N), R(N);
                    for (int i = 0; i < N; i++) L[i] = R[i] = (float)(0.01 * sin(2 * M_PI * f * i / fs));
                    run(e, L, R);
                    double c = 0, sn = 0; int a = N / 2;
                    for (int i = a; i < N; i++) { c += L[i] * cos(2 * M_PI * f * i / fs); sn += L[i] * sin(2 * M_PI * f * i / fs); }
                    double m = 20 * log10(2 * sqrt(c * c + sn * sn) / (N - a) / 0.01);
                    worstM = fmax(worstM, fabs(m - r));
                }
                eqc_destroy(e);
            }
        CHECK(worstC < 0.01 && worstM < 0.05, "Cookbook a 44,1/48/96 kHz, 6 tipi: scarto formula %.4f dB, scarto suono misurato %.4f dB", worstC, worstM);
    }
    // 0. senza filtri: uscita identica all'ingresso (limitatore spento)
    {
        eqc_engine *e = eqc_create(FS);
        V L(20000), R(20000), L0, R0;
        for (int i = 0; i < 20000; i++) { L[i] = (float)(0.3 * sin(i * 0.01)); R[i] = (float)(0.2 * sin(i * 0.037)); }
        L0 = L; R0 = R;
        eqc_set_user(e, nullptr, 0);
        run(e, L, R);
        double d = 0; for (int i = 0; i < 20000; i++) d = fmax(d, fmax(fabs(L[i] - L0[i]), fabs(R[i] - R0[i])));
        CHECK(d == 0, "nessun filtro = suono identico (diff %g)", d);
        eqc_destroy(e);
    }
    // 1. passa-alto 100 Hz: un'ottava sotto -12/-24/-48 dB
    int ords[3] = {12, 24, 48}; double want[3] = {-12.3, -24.1, -48.2};
    for (int k = 0; k < 3; k++) {
        eqc_engine *e = eqc_create(FS); eqc_set_limiter(e, EQC_LIM_OFF, 0);
        eqc_ufilter u = uf(EQC_HIGHPASS, 100, 0, 0.7071, 0, ords[k]); eqc_set_user(e, &u, 1);
        double r = resp(e, 50), m = measure(e, 50), pass = measure(e, 1000);
        CHECK(fabs(r - want[k]) < 0.6 && fabs(m - r) < 0.5 && fabs(pass) < 0.1, "passa-alto %d dB/ott: 50 Hz curva %.1f misurato %.1f, 1 kHz %.2f", ords[k], r, m, pass);
        eqc_destroy(e);
    }
    // 2. passa-basso 24 dB a 5 kHz: 10 kHz circa -24
    {
        eqc_engine *e = eqc_create(FS); eqc_set_limiter(e, EQC_LIM_OFF, 0);
        eqc_ufilter u = uf(EQC_LOWPASS, 5000, 0, 0.7071, 0, 24); eqc_set_user(e, &u, 1);
        double m = measure(e, 10000), r = resp(e, 10000);
        CHECK(fabs(m - r) < 0.5 && r < -20, "passa-basso 24: 10 kHz curva %.1f misurato %.1f", r, m);
        eqc_destroy(e);
    }
    // 3. scaffali con pendenza S: +6 dB in fondo, metà alla frequenza
    {
        eqc_engine *e = eqc_create(FS); eqc_set_limiter(e, EQC_LIM_OFF, 0);
        eqc_ufilter u[2] = {uf(EQC_LOWSHELF, 100, 6, 0.7, 1.0), uf(EQC_HIGHSHELF, 8000, -4, 0.7, 0.5)}; eqc_set_user(e, u, 2);
        double lo = resp(e, 20), mid = resp(e, 100), hi = resp(e, 20000), m = measure(e, 20);
        CHECK(fabs(lo - 6) < 0.4 && fabs(mid - 3) < 0.4 && fabs(hi + 4) < 0.6 && fabs(m - lo) < 0.3, "scaffali: 20 Hz %.1f (mis. %.1f), 100 Hz %.1f, 20 kHz %.1f", lo, m, mid, hi);
        eqc_destroy(e);
    }
    // 4. notch Q 10 a 1 kHz: profondo al centro, quasi niente a mezza ottava
    {
        eqc_engine *e = eqc_create(FS); eqc_set_limiter(e, EQC_LIM_OFF, 0);
        eqc_ufilter u = uf(EQC_NOTCH, 1000, 0, 10); eqc_set_user(e, &u, 1);
        double c = measure(e, 1000), side = measure(e, 1414);
        CHECK(c < -30 && side > -0.3, "notch: 1 kHz %.1f dB, 1,4 kHz %.2f dB", c, side);
        eqc_destroy(e);
    }
    // 5. peaking + gruppi: la somma dei gruppi e' la curva totale
    {
        eqc_engine *e = eqc_create(FS);
        double g[EQC_BANDS] = {0}; g[10] = 3; eqc_set_graphic(e, g);
        eqc_ufilter u = uf(EQC_PEAK, 3000, -2, 1.0); eqc_set_user(e, &u, 1);
        eqc_set_presence(e, 2);
        double t = resp(e, 3000), s = resp(e, 3000, 0) + resp(e, 3000, 1) + resp(e, 3000, 2) + resp(e, 3000, 3);
        double fp = resp(e, 3000, EQC_GROUP_FILTERS);
        CHECK(fabs(t - s) < 1e-9 && fabs(fp + 2) < 0.01, "gruppi: totale %.3f somma %.3f, filtri a 3 kHz %.2f", t, s, fp);
        eqc_destroy(e);
    }
    // 6. Automatico: il guadagno sale a passi di 0,05 dB ogni mezzo secondo -> nessun click (salto max come il segnale puro)
    {
        eqc_engine *e = eqc_create(FS); eqc_set_limiter(e, EQC_LIM_OFF, 0);
        const int N = 48000 * 4; V L(N), R(N);
        for (int i = 0; i < N; i++) L[i] = R[i] = (float)(0.5 * sin(2 * M_PI * 100 * i / FS));
        double maxStep0 = 0; for (int i = 1; i < N; i++) maxStep0 = fmax(maxStep0, fabs(L[i] - L[i - 1]));
        double gdb = 0; double maxStep = 0; float prev = 0;
        for (int b = 0; b < N / 256; b++) {
            if (b % 94 == 0) { gdb -= 0.5; eqc_ufilter u[2] = {uf(EQC_LOWSHELF, 100, gdb, 0.7, 1.0), uf(EQC_HIGHPASS, 25 + b / 94, 0, 0.7071, 0, 24)}; eqc_set_user(e, u, 2); }
            eqc_process(e, &L[b * 256], &R[b * 256], &L[b * 256], &R[b * 256], 256);
            for (int i = 0; i < 256; i++) { float v = L[b * 256 + i]; if (b || i) maxStep = fmax(maxStep, fabs(v - prev)); prev = v; }
        }
        CHECK(maxStep < maxStep0 * 1.05, "cambi automatici senza click: salto max %.4f (segnale %.4f)", maxStep, maxStep0);
        eqc_destroy(e);
    }
    // 7. dodici filtri da 48 dB tutti accesi: nessun numero non valido
    {
        eqc_engine *e = eqc_create(44100);
        eqc_ufilter u[EQC_MAX_USER]; for (int i = 0; i < EQC_MAX_USER; i++) u[i] = uf(i % 2 ? EQC_LOWPASS : EQC_HIGHPASS, i % 2 ? 18000 : 20, 0, 0.7071, 0, 48);
        eqc_set_user(e, u, EQC_MAX_USER);
        V L(44100), R(44100); for (int i = 0; i < 44100; i++) L[i] = R[i] = (float)(0.5 * sin(i * 0.05));
        run(e, L, R); bool ok = true; for (float v : L) if (!std::isfinite(v)) ok = false;
        CHECK(ok, "12 filtri a 48 dB: numeri validi");
        eqc_destroy(e);
    }
    // 9. manopola Livello: -6 dB e -2 dB si misurano in uscita (RMS), +3 dB con il tetto a 0 e curva piatta passa intero
    {
        for (double lv : {-6.0, -2.0, 3.0}) {
            eqc_engine *e = eqc_create(FS); eqc_set_limiter(e, EQC_LIM_OFF, 0);
            eqc_dsp d; std::memset(&d, 0, sizeof(d)); d.width = 1; d.xfeed_level = 1; d.mac_volume = 1; d.ceiling_db = 0; eqc_set_dsp(e, &d);
            eqc_set_level(e, lv);
            const int N = 96000; V L(N), R(N); for (int i = 0; i < N; i++) L[i] = R[i] = (float)(0.1 * sin(2 * M_PI * 1000 * i / FS));
            run(e, L, R);
            double ss = 0; for (int i = 48000; i < N; i++) ss += L[i] * L[i];
            double got = 20 * log10(sqrt(ss / 48000) / (0.1 / sqrt(2)));
            double want = lv > 0 ? 0.0 : lv;   // con il tetto a 0 dB e curva piatta il Livello positivo viene riportato a 0 (niente distorsione)
            CHECK(fabs(got - want) < 0.05, "Livello %+.0f dB: misurato %+.2f dB (atteso %+.1f)", lv, got, want);
            eqc_destroy(e);
        }
    }
    // 10. Tetto spento (99): il Livello +3 dB passa intero
    {
        eqc_engine *e = eqc_create(FS); eqc_set_limiter(e, EQC_LIM_OFF, 0);
        eqc_dsp d; std::memset(&d, 0, sizeof(d)); d.width = 1; d.xfeed_level = 1; d.mac_volume = 1; d.ceiling_db = 99; eqc_set_dsp(e, &d);
        eqc_set_level(e, 3);
        const int N = 96000; V L(N), R(N); for (int i = 0; i < N; i++) L[i] = R[i] = (float)(0.1 * sin(2 * M_PI * 1000 * i / FS));
        run(e, L, R);
        double ss = 0; for (int i = 48000; i < N; i++) ss += L[i] * L[i];
        double got = 20 * log10(sqrt(ss / 48000) / (0.1 / sqrt(2)));
        CHECK(fabs(got - 3) < 0.05, "Tetto spento: Livello +3 dB misurato %+.2f dB", got);
        eqc_destroy(e);
    }
    // 11. diagnosi: catena lineare (bande + profilo + filtri + Presenza) = distorsione ~0; con il clip forzato = rilevata
    {
        const int N = 8192;
        V src(N); unsigned x = 7;
        for (int i = 0; i < N; i++) { x = x * 1664525u + 1013904223u; src[i] = (float)(0.15 * sin(2 * M_PI * 110 * i / FS) + 0.1 * sin(2 * M_PI * 1750 * i / FS) + 0.05 * (((x >> 9) / 8388608.0) - 1)); }
        for (int mode = 0; mode < 2; mode++) {
            eqc_engine *e = eqc_create(FS), *sc = eqc_create(FS);
            double g[EQC_BANDS] = {0}; g[8] = 4; g[22] = -3; eqc_set_graphic(e, g);
            eqc_filter pk = {EQC_PEAK, 3000, -4, 2, 1}; eqc_set_param(e, &pk, 1, -2);
            eqc_ufilter u[2] = {uf(EQC_HIGHPASS, 30, 0, 0.7071, 0, 24), uf(EQC_LOWSHELF, 100, 2, 0.7, 0.7)}; eqc_set_user(e, u, 2);
            eqc_set_presence(e, 1.5);
            eqc_dsp d; std::memset(&d, 0, sizeof(d)); d.width = 1; d.xfeed_level = 1; d.mac_volume = 1; d.ceiling_db = mode ? 99 : 0; eqc_set_dsp(e, &d);
            if (mode) { eqc_set_limiter(e, EQC_LIM_SOFT, -12); eqc_set_level(e, 12); } else eqc_set_limiter(e, EQC_LIM_OFF, 0);
            V L(3 * N), R(3 * N); for (int i = 0; i < 3 * N; i++) L[i] = R[i] = src[i % N];
            run(e, L, R);   // regime
            V in(src.begin(), src.end()), out(L.begin() + 2 * N, L.end());
            int lag = -1; double pct = eqc_distortion(sc, e, in.data(), out.data(), N, &lag);
            if (mode == 0) CHECK(pct >= 0 && pct < 0.05, "diagnosi, solo filtri lineari: %.4f%% (ritardo %d)", pct, lag);
            else CHECK(pct > 1, "diagnosi, Livello +12 con limitatore a -12: %.2f%% rilevata", pct);
            eqc_destroy(e); eqc_destroy(sc);
        }
    }
    {   // diagnosi in Bypass: uscita = brano (anche col volume software), riferimento piatto -> ~0%
        const int N = 8192;
        V in(N), out(N);
        for (int i = 0; i < N; i++) { in[i] = (float)(0.3 * sin(2 * M_PI * 220 * i / FS) + 0.2 * sin(2 * M_PI * 3100 * i / FS)); out[i] = 0.25f * in[i]; }
        eqc_engine *e = eqc_create(FS), *sc = eqc_create(FS);
        double g[EQC_BANDS] = {0}; g[3] = 6; g[25] = -6; eqc_set_graphic(e, g);
        eqc_filter pk = {EQC_PEAK, 3000, -6, 1, 1}; eqc_set_param(e, &pk, 1, -3);
        eqc_set_bypass(e, 1);
        int lag = -1; double pct = eqc_distortion(sc, e, in.data(), out.data(), N, &lag);
        CHECK(pct >= 0 && pct < 0.01, "diagnosi in Bypass (curva cuffia caricata, volume 25%%): %.4f%% (ritardo %d)", pct, lag);
        eqc_destroy(e); eqc_destroy(sc);
    }
    {   // 0.13.1 Respiro: Aria e Corpo, curva = suono misurato, nel gruppo DSP, il tetto impedisce il clip
        eqc_engine *e = eqc_create(FS);
        eqc_dsp d; std::memset(&d, 0, sizeof(d)); d.width = 1; d.xfeed_level = 1; d.mac_volume = 1; d.ceiling_db = 0;
        d.resp_air_db = 4; d.resp_body_db = 4; eqc_set_dsp(e, &d); eqc_set_limiter(e, EQC_LIM_OFF, 0);
        double c18 = resp(e, 18000, EQC_GROUP_DSP), m18 = measure(e, 18000), c60 = resp(e, 60, EQC_GROUP_DSP), m60 = measure(e, 60);
        double c1k = resp(e, 1000), c12 = resp(e, 12, EQC_GROUP_DSP);
        double hr = eqc_headroom_db(e);
        CHECK(c18 > 3 && c60 > 2.5 && fabs(c1k) < 0.3, "Respiro: aria a 18 kHz %+.2f dB, corpo a 60 Hz %+.2f dB, 1 kHz %+.2f (tetto %+.2f)", c18, c60, c1k, hr);
        CHECK(fabs(m18 - (c18 + hr)) < 0.1 && fabs(m60 - (c60 + hr)) < 0.1, "Respiro: suono misurato uguale alla curva (18 kHz %+.2f, 60 Hz %+.2f)", m18, m60);
        CHECK(c12 < c60 - 3, "Respiro: sotto 22 Hz niente rombo (12 Hz %+.2f dB)", c12);
        CHECK(hr <= -3.5, "Respiro col tetto a 0 dB: il motore abbassa di %.2f dB, niente clip", hr);
        eqc_destroy(e);
    }
    {   // 0.13.2 Brillantezza pulita: nessuna armonica, solo +3 dB sopra 9 kHz
        eqc_engine *e = eqc_create(FS), *sc = eqc_create(FS);
        eqc_dsp d; std::memset(&d, 0, sizeof(d)); d.width = 1; d.xfeed_level = 1; d.mac_volume = 1; d.ceiling_db = 99;
        d.exc_on = 1; d.exc = 1; eqc_set_dsp(e, &d); eqc_set_limiter(e, EQC_LIM_OFF, 0);
        const int N = 8192; V src(N);
        for (int i = 0; i < N; i++) src[i] = (float)(0.7 * sin(2 * M_PI * 5000 * i / FS) + 0.2 * sin(2 * M_PI * 300 * i / FS));
        V L(3 * N), R(3 * N); for (int i = 0; i < 3 * N; i++) L[i] = R[i] = src[i % N];
        run(e, L, R);
        V in(src.begin(), src.end()), out(L.begin() + 2 * N, L.end());
        int lag = -1; double pct = eqc_distortion(sc, e, in.data(), out.data(), N, &lag);
        double c18 = resp(e, 18000, EQC_GROUP_DSP), c1k = resp(e, 1000, EQC_GROUP_DSP);
        CHECK(pct >= 0 && pct < 0.05, "Brillantezza al 100%% con segnale forte (-3 dB): distorsione aggiunta %.4f%%", pct);
        CHECK(c18 > 2.5 && c18 < 3.2 && fabs(c1k) < 0.2, "Brillantezza: 18 kHz %+.2f dB, 1 kHz %+.2f dB", c18, c1k);
        eqc_destroy(e); eqc_destroy(sc);
    }
    printf(fails ? "\n%d prove FALLITE\n" : "\nTutte le prove dei Filtri passate\n", fails);
    return fails ? 1 : 0;
}
