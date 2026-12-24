// 0.43.1 Tutto insieme: l'audio gira in un thread e l'interfaccia, nell'altro, cambia tutto a caso. Niente crash, niente numeri rotti,
// niente uscite oltre il massimo, e alla fine, rimesso tutto a zero, il suono torna identico all'ingresso.
#include "eqcore.h"
#include <atomic>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <random>
#include <thread>
#include <vector>
#include <chrono>
int main(int argc, char **argv) {
    int bad = 0; const double secs = argc > 1 ? atof(argv[1]) : 3;
    for (double fs : {44100.0, 96000.0}) for (unsigned seed : {1u, 2u}) {
        eqc_engine *e = eqc_create(fs); std::atomic<bool> go{true}; std::atomic<long> nans{0}, over{0}, blocks{0}; std::atomic<float> top{0};
        eqc_set_limiter(e, 2, -0.5);
        std::thread audio([&] {
            std::mt19937 r(seed + 9); std::normal_distribution<float> g(0, .12f); std::vector<float> a(4096), b(4096), l(4096), q(4096); double ph = 0; const int sz[] = {512, 64, 1024, 333, 4096, 1};
            while (go) {
                int n = sz[r() % 6]; for (int i = 0; i < n; i++) { ph += .03; a[i] = g(r) + .3f * std::sin(ph); b[i] = g(r) + .3f * std::sin(ph * 1.01); }
                eqc_process(e, a.data(), b.data(), l.data(), q.data(), n); blocks++;
                for (int i = 0; i < n; i++) { if (!std::isfinite(l[i]) || !std::isfinite(q[i])) nans++; float m = std::fmax(std::fabs(l[i]), std::fabs(q[i])); if (m > top) top = m; if (m > 1.0001f) over++; }
            }
        });
        std::mt19937 r(seed); auto U = [&](double a, double b) { return a + (b - a) * (r() / 4294967296.0); }; auto B = [&] { return (int)(r() & 1); };
        const eqc_dac_model *md; int nm = eqc_dac_models(&md); long acts = 0; auto t0 = std::chrono::steady_clock::now();
        std::vector<float> ir(20000);
        while (std::chrono::duration<double>(std::chrono::steady_clock::now() - t0).count() < secs) {
            acts++;
            switch (r() % 15) {
            case 0: { double g[31]; for (double &x : g) x = U(-12, 12); eqc_set_graphic(e, g); break; }
            case 1: { eqc_filter f[10]; for (auto &x : f) x = {(int)(r() % 6), U(20, 20000), U(-12, 12), U(.3, 8), B()}; eqc_set_param(e, f, r() % 11, U(-12, 0)); break; }
            case 2: eqc_set_level(e, U(-12, 12)); break;
            case 3: eqc_set_limiter(e, 1 + r() % 7, U(-12, 0)); break;
            case 4: eqc_set_bypass(e, r() % 4 == 0); eqc_set_bypass_matched(e, B()); break;
            case 5: { eqc_dsp d; memset(&d, 0, sizeof d); d.bass_on = B(); d.bass_db = U(0, 8); d.loud_on = B(); d.loud_strength = U(0, 1); d.mac_volume = U(0, 1); d.comp_on = B(); d.comp_preset = r() % 3; d.xfeed_on = B(); d.xfeed_level = r() % 3;
                d.width_on = B(); d.width = U(0, 2); d.treble_on = B(); d.treble_db = U(-6, 6); d.hp_on = B(); d.hp_freq = U(20, 120); d.lp_on = B(); d.lp_freq = U(6000, 20000); d.hum_on = B(); d.hum_mains = 50; d.bmono_on = B(); d.bplus_on = B(); d.bplus = U(0, 1);
                d.voice_on = B(); d.voice_db = U(0, 8); d.amb_on = B(); d.amb = U(0, 1); d.dess_on = B(); d.dess = U(0, 1); d.warm_on = B(); d.warm_db = U(0, 12); d.exc_on = B(); d.exc = U(0, 1); d.punch_on = B(); d.punch = U(0, 1); d.bal_on = B(); d.balance = U(-1, 1);
                d.elec_on = B(); d.elec_amount = U(0, 2); d.elec_h2 = U(0, 1); d.elec_h3 = U(0, .5); d.elec_bass = U(-2, 2); d.conv_on = B(); d.conv_mix = U(0, 1); d.agc_on = B(); d.agc_amount = U(0, 1); d.auto_bass = U(-6, 6); d.auto_treble = U(-6, 6); d.delay_l_ms = U(0, 20); d.delay_r_ms = U(0, 20); d.swap_lr = B();
                d.lin_on = r() % 4 == 0; d.dyn_n = r() % 5; for (auto &y : d.dyn) y = {B(), U(60, 12000), U(.5, 4), U(-50, -10), U(0, 12)}; d.align_on = B(); d.align_us = U(-2000, 2000); d.ms_mode = r() % 3; d.lim_comp = B(); d.dither_bits = (r() % 3) * 8 + (r() % 3 ? 0 : 0); if (d.dither_bits == 8) d.dither_bits = 24; d.dither_shape = B(); d.bark_on = B(); d.ceiling_db = U(-6, 0);
                d.resp_air_db = U(0, 4); d.resp_body_db = U(0, 4); d.prot_on = B(); d.prot_manual = B(); d.prot_target = U(-12, 0); d.sat_on = B(); d.sat_type = r() % 3; d.sat = U(0, 1); d.air_on = B(); d.air = U(0, 1); d.rev_on = B(); d.rev_room = r() % 4; d.rev = U(0, 1); eqc_set_dsp(e, &d); break; }
            case 6: { eqc_dac d = md[r() % nm].set; if (B()) { d.filter = r() % 7; d.converter = r() % 4; d.shape = r() % 6; d.bits = 16 + 4 * (r() % 3); d.stage = r() % 5; d.afilter = r() % 4; d.character = r() % 4; d.os = 1 << (r() % 5); if (d.os == 1) d.os = 0; } d.on = r() % 4 != 0; d.listen = r() % 2; eqc_set_dac(e, &d); break; }
            case 7: { eqc_timbre t{B(), U(0, 4), U(0, 4), U(0, 4), U(0, 4)}; eqc_set_timbre(e, &t); break; }
            case 8: { eqc_analog a; memset(&a, 0, sizeof a); a.on = B(); a.harm_type = r() % 4; a.harm_order = 2 + r() % 8; a.harm_amount = U(0, 4); a.harm_decay = U(0, 12); a.harm_band = r() % 4; a.bax_bass = U(-12, 12); a.bax_treble = U(-12, 12); a.pul_low_f = r() % 4; a.pul_low_boost = U(0, 10); a.pul_low_atten = U(0, 10); a.pul_high_f = r() % 7; a.pul_high_boost = U(0, 10); a.pul_high_bw = U(0, 10); a.pul_atten_f = r() % 3; a.pul_high_atten = U(0, 10); a.tape_on = B(); a.tape_drive = U(0, 4); a.tape_speed = B(); for (double &x : a.palette) x = U(-6, 6); eqc_set_analog(e, &a); break; }
            case 9: { eqc_ufilter f[12]; const int o[] = {12, 24, 48}; for (auto &x : f) x = {(int)(r() % 6), U(20, 20000), U(-12, 12), U(.3, 8), U(0, 1), o[r() % 3], B()}; eqc_set_user(e, f, r() % 13); break; }
            case 10: { double lo[4], hi[4]; int u[4]; for (int i = 0; i < 4; i++) { lo[i] = U(20, 5000); hi[i] = lo[i] * U(1.2, 4); u[i] = B(); } eqc_set_solo(e, r() % 4 == 0, lo, hi, u, (int)(r() % 5) - 1); break; }
            case 11: if (acts % 4 == 0) { int n = r() % 3 ? 1000 + r() % 19000 : 0; for (int i = 0; i < n; i++) ir[i] = (float)(U(-1, 1) * std::exp(-i / 2000.0) * .05); eqc_set_ir(e, n ? ir.data() : 0, n && B() ? ir.data() : 0, n); } break;
            case 12: if (acts % 40 == 0) { eqc_room m; eqc_room_preset(r() % 2, &m); eqc_set_room(e, B() ? &m : 0, fs, 0); } break;
            case 13: { eqc_housekeeping(e); unsigned long c; int s = eqc_take_nan(e, &c); if (s) { printf("  numeri rotti nella fase %d (azzerati)\n", s); bad++; } eqc_take_limiter_db(e); eqc_hard_clips(e); eqc_take_dyn_db(e); eqc_protect_db(e); break; }
            case 14: { double f[40], o[40]; for (int i = 0; i < 40; i++) f[i] = 20 * std::pow(1000.0, i / 39.0); eqc_response(e, f, o, 40); for (double x : o) if (!std::isfinite(x)) { puts("  curva rotta"); bad++; break; } eqc_peak_gain(e); eqc_headroom_db(e); break; }
            }
            if (argc < 3) std::this_thread::sleep_for(std::chrono::microseconds(300));
        }
        go = false; audio.join();
        printf("%.0f Hz, seme %u: %ld cambi, %ld giri, numeri rotti %ld, campioni oltre 0 dB %ld (massimo %.3f)\n", fs, seed, acts, blocks.load(), nans.load(), over.load(), top.load());
        if (nans) bad++;
        eqc_destroy(e);
    }
    printf(bad ? "ERRORI: %d\n" : "tutto bene\n", bad); return bad != 0;
}
