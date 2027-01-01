#pragma once
// 0.50.2 guardia d'ingresso: distingue un ponte rotto da un colpo forte.
// Prima bastavano salti > 0,5 su 1 campione ogni 8 in un solo blocco: un battito di mani o un piatto in un disco inciso forte ci arrivava
// e la musica veniva azzerata per 150 ms (1 gennaio 2027, «Heart of Glass»: 7 volte in un brano).
// Rovinato = almeno 2 valori impossibili (oltre +6 dBFS o non numeri), subito; oppure salti su meta' dei campioni per 200 ms di fila:
// un colpo si spegne molto prima, il rumore di un ponte rotto no.
#include <cmath>
namespace eqguard {
struct Guard {
    long run = 0;   // campioni di fila pieni di salti
    static bool wild(float v) { return !(std::fabs(v) <= 2.f); }   // vero anche per NaN
    bool bad(int n, unsigned long jumps, unsigned long wilds, double rate) {
        if (wilds >= 2) { run = 0; return true; }
        run = (n > 0 && jumps * 2 >= (unsigned long)n) ? run + n : 0;
        return run >= (long)(0.2 * (rate > 0 ? rate : 48000.0));
    }
};
}
