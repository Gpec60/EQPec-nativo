// Prove della frequenza nativa (0.13.0): scelta della frequenza d'uscita e del formato con piu' bit.
#include "eqcore.h"
#include <cstdio>
#include <cmath>
static int fails = 0;
#define CHECK(c, ...) do { printf((c) ? "ok: " : "ERRORE: "); printf(__VA_ARGS__); printf("\n"); if (!(c)) fails++; } while (0)
int main() {
    // uscita del Mac (Intel, Built-in): 44,1 48 88,2 96 kHz
    const double builtin[] = {44100, 44100, 48000, 48000, 88200, 88200, 96000, 96000};
    CHECK(eqc_pick_rate(96000, builtin, 4, 44100) == 96000, "brano 96 kHz -> uscita 96 kHz");
    CHECK(eqc_pick_rate(44100, builtin, 4, 48000) == 44100, "brano 44,1 kHz -> uscita 44,1 kHz (senza ricampionare)");
    CHECK(eqc_pick_rate(192000, builtin, 4, 44100) == 96000, "brano 192 kHz su uscita fino a 96 -> 96 kHz (meta' esatta)");
    CHECK(eqc_pick_rate(176400, builtin, 4, 48000) == 88200, "brano 176,4 kHz -> 88,2 kHz (stessa famiglia)");
    CHECK(eqc_pick_rate(0, builtin, 4, 48000) == 48000, "frequenza del brano non nota -> resta quella di adesso");
    // Bluetooth: solo 48 kHz
    const double bt[] = {48000, 48000};
    CHECK(eqc_pick_rate(44100, bt, 1, 48000) == 48000, "Bluetooth: 44,1 non c'e' -> resta 48 kHz");
    CHECK(eqc_pick_rate(96000, bt, 1, 48000) == 48000, "Bluetooth: 96 -> 48 kHz (meta')");
    // DAC USB con intervallo continuo
    const double usb[] = {44100, 384000};
    CHECK(eqc_pick_rate(352800, usb, 1, 48000) == 352800, "DAC USB 44,1-384 kHz: 352,8 kHz diretto");
    // formati: 16 e 24 bit interi, 32 float, a frequenze diverse
    const int bits[] = {16, 24, 32, 24, 24};
    const int fl[] = {0, 0, 1, 0, 0};
    const double rmin[] = {44100, 44100, 44100, 96000, 44100};
    const double rmax[] = {96000, 48000, 96000, 96000, 96000};
    const int ch[] = {2, 2, 2, 2, 6};
    CHECK(eqc_pick_format(5, bits, fl, rmin, rmax, ch, 44100, 2) == 2, "44,1 kHz: sceglie 32 bit float (24 di mantissa, conta come 24,5)");
    const int fl2[] = {0, 0, 0, 0, 0};
    const int bits2[] = {16, 24, 16, 24, 32};
    CHECK(eqc_pick_format(5, bits2, fl2, rmin, rmax, ch, 96000, 2) == 3, "96 kHz stereo: 24 bit (il 32 bit e' a 6 canali, scartato)");
    CHECK(eqc_pick_format(5, bits2, fl2, rmin, rmax, ch, 192000, 2) == -1, "192 kHz non supportato: nessun formato");
    const int b16[] = {16}; const int f0[] = {0}; const double m1[] = {48000}, x1[] = {48000}; const int c2[] = {2};
    CHECK(eqc_pick_format(1, b16, f0, m1, x1, c2, 48000, 2) == 0, "uscita solo 16 bit: 16 bit (qui serve il dithering)");
    {   // formato del segnale in ingresso
        const int N = 8192;
        static float x[N];
        auto mk = [&](int bits, double fs, bool hi, double vol) {
            double q = std::pow(2.0, bits - 1);
            for (int i = 0; i < N; i++) {
                double L = 0.4 * std::sin(2 * M_PI * 440 * i / fs) + 0.1 * std::sin(2 * M_PI * 5000 * i / fs) + (hi ? 0.01 * std::sin(2 * M_PI * 30000 * i / fs) : 0);
                double R = 0.3 * std::sin(2 * M_PI * 660 * i / fs + 1);
                L = std::round(L * q) / q; R = std::round(R * q) / q;
                x[i] = (float)((L + R) / 2 * vol);
            }
        };
        double hf;
        mk(16, 44100, false, 1); CHECK(eqc_estimate_input(x, N, 44100, &hf) == 16, "brano 16 bit, volume pieno: 16 bit riconosciuti");
        mk(24, 96000, true, 1); int b = eqc_estimate_input(x, N, 96000, &hf);
        CHECK(b == 24, "brano 24 bit a 96 kHz: %d bit", b);
        CHECK(hf > -70, "contenuto sopra 22 kHz trovato: %.1f dB", hf);
        mk(24, 96000, false, 1); eqc_estimate_input(x, N, 96000, &hf);
        CHECK(hf < -70, "niente sopra 22 kHz: %.1f dB", hf);
        mk(16, 44100, false, 0.7); CHECK(eqc_estimate_input(x, N, 44100, &hf) == 0, "volume di Musica al 70%%: non si puo' dire (0)");
        for (int i = 0; i < N; i++) x[i] = 0;
        CHECK(eqc_estimate_input(x, N, 44100, &hf) == -1, "silenzio: -1");
    }
    printf(fails ? "\n%d prove FALLITE\n" : "\nTutte le prove della frequenza nativa passate\n", fails);
    return fails ? 1 : 0;
}
