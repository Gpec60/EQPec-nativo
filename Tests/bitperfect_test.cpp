// Prove del Bypass bit perfect: in Bypass i campioni devono uscire identici (solo ritardati)
#include "eqcore.h"
#include <cmath>
#include <cstdio>
#include <vector>
static int fails = 0;
static void check(bool ok, const char *what, double v) { printf("%s %s (%.4f)\n", ok ? "ok " : "NO ", what, v); if (!ok) fails++; }
int main() {
    const double fs = 44100; const int n = 132300;
    eqc_engine *e = eqc_create(fs);
    eqc_dsp d = {}; d.ceiling_db = 99; d.dither_bits = 24; d.prot_on = 1; eqc_set_dsp(e, &d);   // dithering e protezione accesi
    eqc_set_limiter(e, EQC_LIM_TRUEPEAK, 0); eqc_set_level(e, -4);
    eqc_filter f[2] = {{EQC_LOWSHELF, 100, 4, 0.7, 1}, {EQC_HIGHSHELF, 8000, -3, 0.7, 1}}; eqc_set_param(e, f, 2, -4);
    eqc_set_bypass(e, 1);
    std::vector<float> l(n), r(n), ol(n), orr(n);
    unsigned s = 1; for (int i = 0; i < n; i++) { s = s * 1664525u + 1013904223u; l[i] = (float)(0.9 * std::sin(i * 0.031) + ((s >> 9) / 8388608.0 - 1) * 0.05); r[i] = (float)(0.7 * std::cos(i * 0.017)); }
    std::vector<float> il = l, ir = r;
    for (int i = 0; i < n; i += 512) { int m = std::min(512, n - i); eqc_process(e, &l[i], &r[i], &ol[i], &orr[i], m); }
    const int N = 32768; int lag = 0; double md = 0;
    double p = eqc_bitperfect(il.data() + n - N, ir.data() + n - N, ol.data() + n - N, orr.data() + n - N, N, &lag, &md);
    check(p > 99.999, "Bypass con EQ, limitatore e dithering accesi: campioni identici", p);
    printf("   ritardo %d campioni, scarto massimo %.0f dBFS\n", lag, md);
    {   // col Preciso (FIR a fase lineare) il Bypass e' ritardato di molto: la prova deve trovare il ritardo lo stesso
        eqc_engine *e2 = eqc_create(fs);
        eqc_dsp d2 = {}; d2.ceiling_db = 99; d2.lin_on = 1; eqc_set_dsp(e2, &d2); eqc_set_param(e2, f, 2, -4);
        std::vector<float> a(n), b(n), oa(n), ob(n); s = 7;
        for (int i = 0; i < n; i++) { s = s * 1664525u + 1013904223u; a[i] = (float)(0.5 * std::sin(i * 0.013) + ((s >> 9) / 8388608.0 - 1) * 0.05); b[i] = a[i] * 0.8f; }
        std::vector<float> ia = a, ib = b;
        for (int i = 0; i < n; i += 512) { int m = std::min(512, n - i); eqc_process(e2, &a[i], &b[i], &oa[i], &ob[i], m); }
        for (int k = 0; k < 20; k++) eqc_housekeeping(e2);
        eqc_set_bypass(e2, 1);
        for (int i = 0; i < n; i += 512) { int m = std::min(512, n - i); eqc_process(e2, &ia[i], &ib[i], &oa[i], &ob[i], m); }
        int l2 = 0; double m2 = 0;
        std::vector<float> ja(n), jb(n); s = 7;
        for (int i = 0; i < n; i++) { s = s * 1664525u + 1013904223u; ja[i] = (float)(0.5 * std::sin(i * 0.013) + ((s >> 9) / 8388608.0 - 1) * 0.05); jb[i] = ja[i] * 0.8f; }
        double p3 = eqc_bitperfect(ja.data() + n - N, jb.data() + n - N, oa.data() + n - N, ob.data() + n - N, N, &l2, &m2);
        check(p3 > 99.999, "Bypass col Preciso acceso (ritardo lungo): campioni identici", p3);
        printf("   ritardo %d campioni\n", l2);
    }
    eqc_set_bypass(e, 0);   // EQPec acceso: non deve risultare bit perfect
    for (int i = 0; i < n; i += 512) { int m = std::min(512, n - i); eqc_process(e, &il[i], &ir[i], &ol[i], &orr[i], m); }
    std::vector<float> jl(n), jr(n); s = 1;
    for (int i = 0; i < n; i++) { s = s * 1664525u + 1013904223u; jl[i] = (float)(0.9 * std::sin(i * 0.031) + ((s >> 9) / 8388608.0 - 1) * 0.05); jr[i] = (float)(0.7 * std::cos(i * 0.017)); }
    double p2 = eqc_bitperfect(jl.data() + n - N, jr.data() + n - N, ol.data() + n - N, orr.data() + n - N, N, &lag, &md);
    check(p2 < 5, "EQPec acceso: non bit perfect (giusto)", p2);
    return fails ? 1 : 0;
}
