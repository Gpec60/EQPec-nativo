// 0.18.0 Prove dell'analizzatore del DAC
#include "eqcore.h"
#include <chrono>
#include <cmath>
#include <cstdio>

static int fails = 0;
static void check(bool ok, const char *what, double v) { printf("%s %s (%.2f)\n", ok ? "ok " : "NO ", what, v); if (!ok) fails++; }

static eqc_dac_report an(int filter, double amount, int stage, int bits, int shape, int dither, double *secs) {
    eqc_engine *e = eqc_create(44100);
    eqc_dac d = {}; d.on = 1; d.filter = filter; d.converter = 2; d.amount = amount; d.world = 1; d.shape = shape; d.dither = dither; d.bits = bits; d.stage = stage;
    eqc_set_dac(e, &d);
    eqc_dac_report r;
    auto t0 = std::chrono::steady_clock::now();
    eqc_dac_analyze(e, &r);
    *secs = std::chrono::duration<double>(std::chrono::steady_clock::now() - t0).count();
    eqc_destroy(e);
    printf("  filtro %d difetti %.0f stadio %d bit %d: THD %.5f%% THD+N %.5f%% (%.1f dB) H2 %.1f H3 %.1f pari-dispari %.1f | CCIF %.1f SMPTE %.1f | rumore %.1f DR %.1f lin %.2f %.2f %.2f | 10k %.2f 20k %.2f ond %.2f | pre %.2f ms post %.2f ms pre %.1f dB | J %.1f dB %.1f ps fondo %.1f | %.1f s\n",
           filter, amount, stage, bits, r.thd_pct, r.thdn_pct, r.thdn_db, r.harm_db[0], r.harm_db[1], r.even_odd_db, r.imd_ccif_db, r.imd_smpte_db,
           r.noise_dbfs, r.dyn_range_db, r.lin_err_db[0], r.lin_err_db[1], r.lin_err_db[2], r.resp_10k_db, r.resp_20k_db, r.resp_ripple_db,
           r.pre_ms, r.post_ms, r.pre_db, r.jt_spur_db, r.jt_ps, r.jt_floor_db, *secs);
    return r;
}

int main() {
    double s;
    // spento: niente
    { eqc_engine *e = eqc_create(44100); eqc_dac_report r; check(eqc_dac_analyze(e, &r) == 0, "DAC spento: nessuna misura", 0); eqc_destroy(e); }
    auto ideal = an(1, 0, 0, 24, 2, 0, &s);
    check(ideal.thdn_db < -110, "ideale 24 bit: THD+N sotto -110 dB", ideal.thdn_db);
    check(ideal.jt_ps < 1, "ideale: niente jitter", ideal.jt_ps);
    check(ideal.pre_ms > 0.5, "WTA: pre-eco presente", ideal.pre_ms);
    check(s < 15, "tempo ragionevole", s);
    auto minph = an(4, 0, 0, 24, 2, 0, &s);
    check(minph.pre_db < ideal.pre_db - 10, "fase minima: pre-eco molto piu' piccolo", minph.pre_db);
    auto valve = an(1, 0, 3, 24, 2, 0, &s);
    check(valve.harm_db[0] > -70 && valve.even_odd_db > 3, "valvola: 2a armonica e pari prevalenti", valve.harm_db[0]);
    auto bad = an(1, 100, 0, 16, 2, 0, &s);
    check(bad.jt_ps > 500, "difetti x100: jitter misurato", bad.jt_ps);
    check(bad.thdn_db > ideal.thdn_db + 20, "difetti x100: THD+N peggiore", bad.thdn_db);
    auto typ = an(1, 1, 0, 16, 2, 0, &s);
    check(typ.jt_ps < 100, "tipico: jitter piccolo", typ.jt_ps);
    auto nos = an(6, 0, 0, 16, 0, 0, &s);
    check(nos.resp_20k_db < -2, "NOS: alti in calo a 20 kHz", nos.resp_20k_db);
    check(nos.pre_ms < ideal.pre_ms, "NOS: pre-eco piu corto del WTA", nos.pre_ms);
    printf("%s\n", fails ? "QUALCOSA NON VA" : "tutto ok");
    return fails ? 1 : 0;
}
