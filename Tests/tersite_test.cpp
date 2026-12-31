// 0.50.0 Tersite: ricostruzione dei picchi tagliati, su suoni di cui si conosce l'originale
#include "eqcore.h"
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <random>
#include <vector>
#include <algorithm>
typedef std::vector<double> V; typedef std::vector<float> F;
static double FS = 44100; static int fails = 0;
#define CHECK(c, ...) do { if (!(c)) { fails++; printf("FALLITO: " __VA_ARGS__); printf("\n"); } } while (0)
static V music(int kind,int N){ std::mt19937 g(kind+7); std::normal_distribution<double> nd; std::uniform_real_distribution<double> ud(0,1); V x(N,0.0);
  auto note=[&](double f,double a,int s,int len,int H,double br){ std::vector<double> ph(H+1); for(auto&p:ph)p=ud(g)*2*M_PI; for(int i=0;i<len&&s+i<N;i++){double e=std::min(1.0,i/200.0)*exp(-2.5*i/(double)len); for(int h=1;h<=H&&h*f<18000;h++) x[s+i]+=a*e*pow(h,-br)*sin(2*M_PI*f*h*i/FS+ph[h]);}};
  if(kind==0){ for(int k=0;k<N/11025;k++){note(55*pow(2,int(ud(g)*12)/12.),1,k*11025,22000,8,1.2);for(int j=0;j<4;j++)note(220*pow(2,int(ud(g)*24)/12.),.35,k*11025+int(ud(g)*4000),20000,20,1.1);} }   // pop: basso+accordi
  if(kind==1){ for(int k=0;k<N/22050;k++)for(int j=0;j<3;j++)note(196*pow(2,int(ud(g)*24)/12.),.5,k*22050+j*3000,30000,30,.9); }          // archi
  if(kind==2){ double lp=0; for(int k=0;k<N/11025;k++){note(50,1.2,k*11025,9000,3,1.5); for(int i=0;i<6000&&k*11025+i<N;i++){double w=nd(g);lp+=.5*(w-lp);x[k*11025+i]+=.45*lp*exp(-i/900.);} for(int j=0;j<2;j++)note(330*pow(2,int(ud(g)*12)/12.),.3,k*11025,15000,16,1.);} } // batteria
  double m=0;for(double v:x)m=std::max(m,fabs(v));for(double&v:x)v/=m;return x;}

static eqc_engine *mk(int mode) {
    eqc_engine *e = eqc_create(FS); eqc_dsp d; std::memset(&d, 0, sizeof d);
    d.width = 1; d.xfeed_level = 1; d.mac_volume = 1; d.loud_strength = 0.5; d.bass_db = 3; d.ceiling_db = 99;
    eqc_set_dsp(e, &d); eqc_set_limiter(e, EQC_LIM_OFF, 0); eqc_set_tersite(e, mode, 12); return e;
}
static double worstUs = 0;
static void run(eqc_engine *e, F &L, F &R, int blk = 512) {
    for (size_t i = 0; i < L.size(); i += blk) { int n = (int)std::min<size_t>(blk, L.size() - i);
        auto a = std::chrono::steady_clock::now(); eqc_process(e, &L[i], &R[i], &L[i], &R[i], n);
        worstUs = std::max(worstUs, std::chrono::duration<double, std::micro>(std::chrono::steady_clock::now() - a).count()); }
}
static double sdr(const V &x, const F &y, int d, int from) { double s = 0, q = 0; for (size_t i = from; i + d < y.size(); i++) { double v = x[i] - y[i + d]; s += x[i] * x[i]; q += v * v; } return 10 * log10(s / (q + 1e-30)); }
int main() {
    const int N = 441000, D = 256, S = 60000; const char *nm[] = {"pop", "archi", "batteria"};
    for (int k = 0; k < 3; k++) {
        V x = music(k, N); for (double &v : x) v *= 0.45;   // meta' livello: le punte ricostruite ci stanno senza limitatore
        for (double cut : {1.5, 3.0, 6.0}) {
            double c = 0.45 * pow(10, -cut / 20); F L(N), R; for (int i = 0; i < N; i++) L[i] = (float)std::max(-c, std::min(c, x[i])); R = L; F raw = L;
            eqc_engine *e = mk(2); run(e, L, R); double w; unsigned long n = eqc_take_tersite(e, &w); eqc_destroy(e);
            double a = sdr(x, raw, 0, S), b = sdr(x, L, D, S);
            printf("%-9s tagliato di %.1f dB: fedelta' %5.1f -> %5.1f dB (%+.1f), picchi %lu, peggiore %.1f dB\n", nm[k], cut, a, b, b - a, n, w);
            CHECK(b >= a - 0.05, "%s %.1f peggiora: %.2f -> %.2f", nm[k], cut, a, b);
        }
        F L(N), R; for (int i = 0; i < N; i++) L[i] = (float)x[i]; R = L; F raw = L;
        eqc_engine *e = mk(2); run(e, L, R); double w; unsigned long n = eqc_take_tersite(e, &w); eqc_destroy(e);
        double b = sdr(x, L, D, S); printf("%-9s sano: picchi %lu, resta uguale a %.0f dB\n", nm[k], n, b); CHECK(n <= 3 && b > 80, "%s sano toccato", nm[k]);
    }
    {   // diagnosi: suono identico bit per bit; spento: identico
        V x = music(0, N); for (int mode : {0, 1}) { F L(N), R; for (int i = 0; i < N; i++) L[i] = (float)std::max(-0.4, std::min(0.4, x[i])); R = L; F raw = L; F q = L, q2 = L;
            eqc_engine *z = mk(0); run(z, q, q2); eqc_destroy(z);
            eqc_engine *e = mk(mode); run(e, L, R); unsigned long n = eqc_take_tersite(e, nullptr); eqc_destroy(e);
            double d = 0; for (int i = 0; i < N; i++) d = std::max(d, (double)fabsf(L[i] - q[i])); printf("modo %d: differenza %.1e, picchi %lu\n", mode, d, n); CHECK(d == 0, "modo %d cambia il suono", mode); CHECK(mode == 0 || n > 20, "diagnosi non trova"); }
    }
    {   // seni puri a fondo scala e onda quadra: niente falsi
        for (double f : {50., 100., 440., 1000., 5000.}) { F L(N), R; for (int i = 0; i < N; i++) L[i] = (float)(0.5 * sin(2 * M_PI * f * i / FS)); R = L; eqc_engine *e = mk(2); run(e, L, R); unsigned long n = eqc_take_tersite(e, nullptr); eqc_destroy(e); CHECK(n == 0, "seno %.0f Hz: %lu falsi", f, n); }
        F L(N), R; for (int i = 0; i < N; i++) L[i] = (i / 40) % 2 ? 0.4f : -0.4f; R = L; eqc_engine *e = mk(2); run(e, L, R); unsigned long n = eqc_take_tersite(e, nullptr); float pk = 0; for (int i = S; i < N; i++) pk = std::max(pk, fabsf(L[i])); eqc_destroy(e); printf("onda quadra: picchi %lu, massimo %.3f (era 0.400)\n", n, pk); CHECK(pk < 0.41, "onda quadra gonfiata a %.2f", pk);
    }
    {   // accendere e spegnere mentre suona: nessun salto
        F L(N), R; for (int i = 0; i < N; i++) L[i] = (float)(0.4 * sin(2 * M_PI * 220 * i / FS)); R = L; eqc_engine *e = mk(0); int k = 0; eqc_set_limiter(e, EQC_LIM_TRUEPEAK, -1);
        for (int i = 0; i + 512 <= N; i += 512) { if (i % 44032 == 0) eqc_set_tersite(e, (k++ % 2) ? 0 : 2 + 4 * ((k / 2) % 2), 12); eqc_process(e, &L[i], &R[i], &L[i], &R[i], 512); }
        double j = 0; for (int i = 5000; i < N / 512 * 512; i++) j = std::max(j, (double)fabsf(L[i] - L[i - 1])); eqc_destroy(e); printf("accendi/spegni: salto massimo %.4f (il suono da solo %.4f)\n", j, 0.4 * 2 * M_PI * 220 / FS); CHECK(j < 0.02, "click %.3f", j);
    }
    {   // rumore di fondo e ronzio sulla voce
        std::mt19937 g(5); std::normal_distribution<double> nd; std::uniform_real_distribution<double> u(0, 1); const int M = 44100 * 40; V v(M, 0.0); int t = 4000;
        while (t < M) { int len = 6000 + u(g) * 9000; double f = 110 + u(g) * 60, F1 = 350 + u(g) * 500, F2 = 1000 + u(g) * 1300; for (int i = 0; i < len && t + i < M; i++) { double q = sin(M_PI * i / len); q *= q; for (int h = 1; h < 30; h++) { double a = exp(-pow((f * h - F1) / 180, 2)) + .5 * exp(-pow((f * h - F2) / 250, 2)) + .02; v[t + i] += .12 * q * a * sin(2 * M_PI * f * h * i / FS); } } t += len + u(g) * 9000; if (u(g) < .25) t += 20000; }
        F L(M), R; double y = 0; for (int i = 0; i < M; i++) { y += .3 * (nd(g) - y); L[i] = (float)(v[i] + .012 * y + .006 * sin(2 * M_PI * 50 * i / FS)); } R = L; F raw = L;
        eqc_engine *e = mk(4); double hz[1] = {50}; eqc_set_tersite_tones(e, hz, 1); int lat = eqc_extra_latency(e); run(e, L, R); eqc_destroy(e);
        double a = sdr(v, raw, 0, 44100 * 5), b = sdr(v, L, lat, 44100 * 5), n0 = 0, n1 = 0; int c = 0; for (int i = 44100 * 5; i + lat < M; i++) if (v[i] == 0) { n0 += raw[i] * raw[i]; n1 += L[i + lat] * L[i + lat]; c++; }
        printf("voce con rumore e ronzio: fedelta' %.1f -> %.1f dB, fondo nelle pause %.1f dB, ritardo %d campioni (%.1f ms)\n", a, b, 10 * log10(n1 / n0), lat, 1000 * lat / FS);
        CHECK(b > a + 2, "il rumore non cala bene"); CHECK(10 * log10(n1 / n0) < -8, "fondo troppo alto");
        L.assign(M, 0); for (int i = 0; i < M; i++) L[i] = (float)v[i]; R = L; e = mk(4); run(e, L, R); eqc_destroy(e); b = sdr(v, L, lat, 44100 * 5); printf("voce gia' pulita con il rumore acceso: uguale a %.0f dB\n", b); CHECK(b > 25, "voce pulita rovinata");
    }
    {   // 0.50.1 le quattro cose nuove
        const int M = 44100 * 40; auto rms = [&](const F &x, int a, int b) { double q = 0; for (int i = a; i < b; i++) q += (double)x[i] * x[i]; return 10 * log10(q / (b - a) + 1e-20); };
        auto tone = [&](const F &x, double f, int a, int b) { double c = 0, d = 0; for (int i = a; i < b; i++) { c += x[i] * cos(2 * M_PI * f * i / FS); d += x[i] * sin(2 * M_PI * f * i / FS); } return 20 * log10(2 * sqrt(c * c + d * d) / (b - a) + 1e-12); };
        V v = music(1, M); F L(M), R(M);
        // volume: 10 s forte, 10 s piano (-18 dB)
        for (int i = 0; i < M; i++) L[i] = (float)(v[i % 441000] * ((i / 441000) % 2 ? .06 : .5)); R = L; F raw = L; eqc_engine *e = mk(16); run(e, L, R); eqc_destroy(e);
        double d0 = rms(raw, 441000 * 2 + 200000, 441000 * 3) - rms(raw, 441000 * 3 + 200000, 441000 * 4), d1 = rms(L, 441000 * 2 + 200000, 441000 * 3) - rms(L, 441000 * 3 + 200000, 441000 * 4);
        printf("volume costante: salto %.1f -> %.1f dB, volume medio %+.1f dB\n", d0, d1, rms(L, 441000, M) - rms(raw, 441000, M)); CHECK(d1 < d0 * 0.45, "volume ancora a salti");
        // rombo: 50 Hz forte sotto una voce a 400/1200 Hz; e voce senza rombo: non si tocca
        for (int k = 0; k < 2; k++) { for (int i = 0; i < M; i++) L[i] = (float)(.08 * sin(2 * M_PI * 400 * i / FS) + .05 * sin(2 * M_PI * 1200 * i / FS) + (k ? 0 : .4 * sin(2 * M_PI * 50 * i / FS)) + .04 * sin(2 * M_PI * 130 * i / FS)); R = L; raw = L; e = mk(8); run(e, L, R); eqc_destroy(e);
            printf("rombo %s: 50 Hz %+.1f dB, 130 Hz %+.1f, 400 Hz %+.1f, 1200 Hz %+.1f\n", k ? "assente" : "presente", k ? 0. : tone(L, 50, 441000, M) - tone(raw, 50, 441000, M), tone(L, 130, 441000, M) - tone(raw, 130, 441000, M), tone(L, 400, 441000, M) - tone(raw, 400, 441000, M), tone(L, 1200, 441000, M) - tone(raw, 1200, 441000, M));
            CHECK(fabs(tone(L, 1200, 441000, M) - tone(raw, 1200, 441000, M)) < .5, "tocca la voce"); if (!k) CHECK(tone(L, 50, 441000, M) - tone(raw, 50, 441000, M) < -10, "rombo resta"); else CHECK(fabs(tone(L, 130, 441000, M) - tone(raw, 130, 441000, M)) < 1.5, "toglie corpo alla voce"); }
        // voce davanti: centro 500 Hz, lati 700 e 900 Hz
        for (int i = 0; i < M; i++) { double c = .1 * sin(2 * M_PI * 500 * i / FS); L[i] = (float)(c + .1 * sin(2 * M_PI * 700 * i / FS)); R[i] = (float)(c + .1 * sin(2 * M_PI * 900 * i / FS)); } raw = L; e = mk(32); int lat = eqc_extra_latency(e); run(e, L, R); eqc_destroy(e);
        printf("voce davanti: centro %+.1f dB, lati %+.1f dB, ritardo %.1f ms\n", tone(L, 500, 441000, M) - tone(raw, 500, 441000, M), tone(L, 700, 441000, M) - tone(raw, 700, 441000, M), 1000 * lat / FS); CHECK(fabs(tone(L, 500, 441000, M) - tone(raw, 500, 441000, M)) < 1 && tone(L, 700, 441000, M) - tone(raw, 700, 441000, M) < -6, "voce davanti");
        // canali
        for (int k = 0; k < 2; k++) { for (int i = 0; i < M; i++) { L[i] = (float)(v[i % 441000] * .4); R[i] = k ? L[i] * .4f : 0; } e = mk(64); run(e, L, R); int st = eqc_tersite_side(e); eqc_destroy(e); printf("canali %s: differenza %.1f dB, stato %d\n", k ? "sbilanciati di 8 dB" : "destro muto", rms(L, 882000, M) - rms(R, 882000, M), st); CHECK(fabs(rms(L, 882000, M) - rms(R, 882000, M)) < .7, "canali"); }
        // profondita': in mono uguale, i lati si riempiono, il volume quasi non cambia
        for (int i = 0; i < M; i++) L[i] = (float)(v[i % 441000] * .4); R = L; raw = L; e = mk(128); run(e, L, R); eqc_destroy(e); { double mm = 0, sd = 0; for (int i = 5000; i < M; i++) { mm = std::max(mm, (double)fabsf(.5f * (L[i] + R[i]) - raw[i])); sd += pow(.5 * (L[i] - R[i]), 2); } double q = 10 * log10(sd / (M - 5000)) - rms(raw, 5000, M); printf("profondita': in mono cambia di %.1e, lati %.1f dB sotto la voce, volume %+.2f dB\n", mm, q, rms(L, 441000, M) - rms(raw, 441000, M)); CHECK(mm < 1e-6 && q < -6 && q > -20, "profondita'"); }
        // accendere e spegnere tutto: nessuno scatto
        for (int i = 0; i < M; i++) L[i] = (float)(.3 * sin(2 * M_PI * 220 * i / FS)); R = L; e = mk(0); eqc_set_limiter(e, EQC_LIM_TRUEPEAK, -1); int q = 0; const int fl[8] = {8, 0, 144, 64, 248, 0, 32, 255};
        for (int i = 0; i + 512 <= M; i += 512) { if (i % 44032 == 0) eqc_set_tersite(e, fl[q++ % 8], 12); eqc_process(e, &L[i], &R[i], &L[i], &R[i], 512); }
        double j = 0; for (int i = 5000; i < M / 512 * 512; i++) j = std::max(j, (double)fabsf(L[i] - L[i - 1])); eqc_destroy(e); printf("accendi/spegni tutto: salto massimo %.4f (il suono da solo %.4f)\n", j, .3 * 2 * M_PI * 220 / FS); CHECK(j < .02, "click %.3f", j);
    }
    {   // costo a 96 kHz, taglio forte
        FS = 96000; V x = music(0, N); F L(N), R; for (int i = 0; i < N; i++) L[i] = (float)std::max(-0.4, std::min(0.4, x[i])); R = L; F a = L, b = L;
        for (int mode : {0, 1, 2, 6, 255}) { F l = a, r = b; worstUs = 0; auto t = std::chrono::steady_clock::now(); eqc_engine *e = mk(mode); run(e, l, r); double s = std::chrono::duration<double>(std::chrono::steady_clock::now() - t).count(); eqc_destroy(e); printf("96 kHz modo %d: %.2f%% del tempo, blocco peggiore %.2f ms su %.2f\n", mode, 100 * s / (N / FS), worstUs / 1000, 512 / FS * 1000); }
    }
    printf(fails ? "%d prove fallite\n" : "tutto bene\n", fails); return fails != 0;
}
