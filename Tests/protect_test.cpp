// 0.13.6: protezione distorsione. Abbassa piano solo l'ingresso quando i picchi farebbero lavorare troppo il limitatore.
// g++ -std=c++17 -O2 -ISources/EQCore/include Sources/EQCore/eqcore.cpp Tests/protect_test.cpp
#include "eqcore.h"
#include <cmath>
#include <cstdio>
#include <cstring>
#include <vector>
#include <algorithm>
static int fails = 0;
#define CHECK(c, ...) do { if (!(c)) { fails++; printf("FALLITO: " __VA_ARGS__); printf("\n"); } else { printf("ok: " __VA_ARGS__); printf("\n"); } } while (0)
typedef std::vector<float> V;
static const double FS = 48000;
static eqc_dsp base() { eqc_dsp d; memset(&d, 0, sizeof d); d.ceiling_db = 99; d.mac_volume = 1; d.width = 1; return d; }
struct Stat { double peak, maxStep, lastProt, minProt; };
// sine f Hz, ampiezza a (dBFS) per sec secondi; misura picco uscita nell'ultima meta' e salto massimo fra campioni
static Stat play(eqc_engine *e, double f, double adb, double sec, double &ph) {
    const int N = (int)(sec * FS), B = 256; double A = pow(10, adb / 20);
    V L(B), R(B); Stat s{0, 0, 0, 0}; float prev = 0; bool first = true;
    for (int i = 0; i < N; i += B) {
        for (int k = 0; k < B; k++) { L[k] = R[k] = (float)(A * sin(ph)); ph += 2 * M_PI * f / FS; }
        eqc_process(e, L.data(), R.data(), L.data(), R.data(), B);
        for (int k = 0; k < B; k++) {
            if (i > N / 2) s.peak = std::max(s.peak, (double)fabs(L[k]));
            if (!first) s.maxStep = std::max(s.maxStep, (double)fabs(L[k] - prev));
            prev = L[k]; first = false;
        }
        double p = eqc_protect_db(e); s.lastProt = p; s.minProt = std::min(s.minProt, p);
    }
    return s;
}
static double db(double x) { return 20 * log10(x + 1e-12); }
int main() {
    double ph = 0;
    eqc_engine *e = eqc_create(FS);
    eqc_set_limiter(e, EQC_LIM_TRUEPEAK, -1);
    eqc_set_level(e, 6);                 // +6 dB: un brano a -3 dBFS arriva a +3 prima del limitatore
    eqc_dsp d = base(); eqc_set_dsp(e, &d);
    Stat s0 = play(e, 200, -3, 4, ph);
    CHECK(s0.lastProt == 0, "spenta: nessun intervento (%.2f dB)", s0.lastProt);
    d.prot_on = 1; eqc_set_dsp(e, &d);
    Stat s1 = play(e, 200, -3, 6, ph);
    double pk, tg; eqc_protect_info(e, &pk, &tg);
    printf("   picco senza protezione %.2f dBFS, limite %.2f, protezione %.2f dB, uscita %.2f dBFS\n", pk, tg, s1.lastProt, db(s1.peak));
    CHECK(fabs(s1.lastProt - (-2.0)) < 0.3, "accesa: ingresso -2 dB (picco +3, limite +1) -> %.2f", s1.lastProt);
    CHECK(db(s1.peak) <= -0.99, "uscita sotto la soglia del limitatore (%.2f dBFS)", db(s1.peak));
    double stepRef = 2 * M_PI * 200 / FS * pow(10, 3 / 20.0);   // pendenza massima del seno a +3 dBFS
    CHECK(s1.maxStep < stepRef * 1.05, "nessun clic quando scende (salto %.4f, seno %.4f)", s1.maxStep, stepRef);
    // musica piano: risale piano a 0 (0,5 dB/s dopo 2 s di tenuta e la discesa del picco)
    Stat s2 = play(e, 200, -20, 3, ph);
    CHECK(s2.lastProt < -0.2, "risale piano, non di colpo (dopo 3 s %.2f dB)", s2.lastProt);
    Stat s3 = play(e, 200, -20, 12, ph);
    CHECK(s3.lastProt == 0, "brano piano: torna a 0 (%.2f dB)", s3.lastProt);
    // tetto: mai sotto -12 dB anche con picchi enormi
    eqc_set_limiter(e, EQC_LIM_TRUEPEAK, -6); eqc_set_level(e, 12);   // picco +12, limite -4: vorrebbe -16
    Stat s4 = play(e, 200, 0, 8, ph);
    CHECK(s4.lastProt >= -12.001 && s4.lastProt <= -11.5, "mai sotto -12 dB (%.2f)", s4.lastProt);
    // spegnendola torna a 0 piano (1 dB/s)
    d.prot_on = 0; eqc_set_dsp(e, &d);
    Stat s5 = play(e, 200, 0, 2, ph);
    CHECK(s5.lastProt < -9.5 && s5.lastProt > -10.5, "spenta: risale a 1 dB/s (dopo 2 s %.2f)", s5.lastProt);
    Stat s6 = play(e, 200, 0, 11, ph);
    CHECK(s6.lastProt == 0, "spenta: arriva a 0 (%.2f)", s6.lastProt);
    // senza limitatore: limite -1 dBFS -> niente clip
    eqc_set_limiter(e, EQC_LIM_OFF, 0); eqc_set_level(e, 6); d.prot_on = 1; eqc_set_dsp(e, &d);
    play(e, 200, -3, 25, ph);
    Stat s7 = play(e, 200, -3, 4, ph);
    CHECK(db(s7.peak) < -0.9 && db(s7.peak) > -1.6, "senza limitatore: uscita sotto -1 dBFS, niente taglio (%.2f dBFS)", db(s7.peak));
    // 0.13.10 manuale: il picco massimo lo scegli tu; e Tetto automatico = nessun taglio fisso su un brano normale
    {
        eqc_engine *m = eqc_create(FS); double ph2 = 0;
        eqc_set_limiter(m, EQC_LIM_TRUEPEAK, -1); eqc_set_level(m, 0);
        eqc_dsp dm = base(); dm.prot_on = 1; dm.prot_manual = 1; dm.prot_target = -8; eqc_set_dsp(m, &dm);
        play(m, 200, -3, 6, ph2); Stat sm = play(m, 200, -3, 3, ph2);
        CHECK(fabs(db(sm.peak) + 8) < 0.7, "manuale, picco massimo -8 dBFS: uscita %.2f dBFS", db(sm.peak));
        dm.prot_target = 5; eqc_set_dsp(m, &dm);   // fuori scala: limitato a 0 dBFS, brano a -3 non viene toccato
        play(m, 200, -3, 30, ph2); Stat sn = play(m, 200, -3, 2, ph2);
        CHECK(sn.lastProt == 0 && fabs(db(sn.peak) + 3) < 0.1, "manuale con limite alto: brano intatto (%.2f dBFS, %.2f dB)", db(sn.peak), sn.lastProt);
        // automatico (tetto auto = prot_on senza tetto fisso): brano a -12 dBFS con curva piatta resta identico (non nasconde i suoni deboli)
        eqc_dsp da = base(); da.prot_on = 1; da.ceiling_db = 99; eqc_set_dsp(m, &da);
        Stat sq = play(m, 200, -40, 3, ph2);
        CHECK(fabs(db(sq.peak) + 40) < 0.05 && sq.lastProt == 0, "automatico: suono debole intatto come in Bypass (%.2f dBFS)", db(sq.peak));
        eqc_destroy(m);
    }
    // Bypass: il diretto non viene abbassato
    eqc_set_bypass(e, 1);
    Stat s8 = play(e, 200, -3, 1, ph);
    CHECK(fabs(db(s8.peak) + 3) < 0.05, "Bypass: brano com'e' (%.2f dBFS)", db(s8.peak));
    eqc_destroy(e);
    printf(fails ? "\n%d prove FALLITE\n" : "\nprotezione: tutte le prove passate\n", fails);
    return fails ? 1 : 0;
}
