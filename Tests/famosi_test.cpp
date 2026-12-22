// 0.21.0 DAC famosi: ogni modello, misurato col nostro analizzatore, deve stare vicino ai numeri pubblicati
#include "eqcore.h"
#include <chrono>
#include <cmath>
#include <cstdio>
#include <vector>
static int fails = 0;
int main() {
    const eqc_dac_model *m; const int n = eqc_dac_models(&m);
    for (int i = 0; i < n; i++) {
        eqc_dac_report r; eqc_dac_analyze(44100, &m[i].set, &r);
        // peso sul processore: 2 s di musica
        eqc_engine *e = eqc_create(44100); eqc_set_dac(e, &m[i].set);
        std::vector<float> l(88200), q(88200); for (int k = 0; k < 88200; k++) l[k] = q[k] = 0.3f * (float)std::sin(k * 0.1);
        auto t0 = std::chrono::steady_clock::now();
        for (int k = 0; k + 512 <= 88200; k += 512) eqc_process(e, &l[k], &q[k], &l[k], &q[k], 512);
        const double load = std::chrono::duration<double>(std::chrono::steady_clock::now() - t0).count() / 2 * 100;
        bool fin = true; for (float v : l) if (!std::isfinite(v)) fin = false;
        eqc_destroy(e);
        bool ok = fin && load < 60;
        if (m[i].thd_pct > 0) ok = ok && r.thd_pct < m[i].thd_pct * 1.6 + 0.00003 && r.thd_pct > m[i].thd_pct * 0.5 - 0.00003;
        if (m[i].sn_db > 0) ok = ok && std::fabs(-r.noise_dbfs - m[i].sn_db) < 3.5;
        printf("%s %-46.46s THD %.5f (%.5f) H2 %.0f H3 %.0f rumore %.1f (%.1f) 20k %.2f J %.0f ps pre %.1f ms  peso %.0f%%\n", ok ? "ok " : "NO ", m[i].name, r.thd_pct, m[i].thd_pct,
               r.harm_db[0], r.harm_db[1], r.noise_dbfs, -m[i].sn_db, r.resp_20k_db, r.jt_ps, r.pre_ms, load);
        if (!ok) fails++;
    }
    printf("%s\n", fails ? "QUALCOSA NON VA" : "tutto ok");
    return fails ? 1 : 0;
}
