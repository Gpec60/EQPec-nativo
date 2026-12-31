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
    {   // costo a 96 kHz, taglio forte
        FS = 96000; V x = music(0, N); F L(N), R; for (int i = 0; i < N; i++) L[i] = (float)std::max(-0.4, std::min(0.4, x[i])); R = L; F a = L, b = L;
        for (int mode : {0, 1, 2, 6}) { F l = a, r = b; worstUs = 0; auto t = std::chrono::steady_clock::now(); eqc_engine *e = mk(mode); run(e, l, r); double s = std::chrono::duration<double>(std::chrono::steady_clock::now() - t).count(); eqc_destroy(e); printf("96 kHz modo %d: %.2f%% del tempo, blocco peggiore %.2f ms su %.2f\n", mode, 100 * s / (N / FS), worstUs / 1000, 512 / FS * 1000); }
    }
    printf(fails ? "%d prove fallite\n" : "tutto bene\n", fails); return fails != 0;
}
