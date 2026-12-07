// EQPec: callback audio per Core Audio (macOS). Gira nel thread audio: niente lock, niente allocazioni.
#ifndef EQC_HAL_H
#define EQC_HAL_H
#ifdef __APPLE__
#include <CoreAudio/CoreAudio.h>
#include "eqcore.h"
#ifdef __cplusplus
extern "C" {
#endif
typedef struct eqc_hal eqc_hal;
// in_first / out_first: primo stream (dell'aggregato) da cui leggere / su cui scrivere.
eqc_hal *eqc_hal_create(eqc_engine *engine, int in_first_stream, int out_first_stream);
void eqc_hal_destroy(eqc_hal *h);
unsigned long eqc_hal_callbacks(eqc_hal *h);
// picco d'ingresso (0..1) dall'ultima lettura
float eqc_hal_take_peak(eqc_hal *h);
OSStatus eqc_hal_ioproc(AudioObjectID inDevice, const AudioTimeStamp *_Nonnull inNow,
                        const AudioBufferList *_Nonnull inInputData, const AudioTimeStamp *_Nonnull inInputTime,
                        AudioBufferList *_Nonnull outOutputData, const AudioTimeStamp *_Nonnull inOutputTime,
                        void *_Nullable inClientData);
#ifdef __cplusplus
}
#endif
#endif
#endif
