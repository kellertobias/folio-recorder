#pragma once
#include <stdint.h>
typedef struct FRStream FRStream;
FRStream *frOpen(uint32_t input, uint32_t channel, uint32_t output,
                 uint32_t frames, int32_t *err);
double frRate(FRStream *s);
uint32_t frBuffer(FRStream *s);
void frGain(FRStream *s, float gain);
int32_t frStart(FRStream *s);
void frStop(FRStream *s);
void frClose(FRStream *s);
uint32_t frRead(FRStream *s, float *data, uint32_t count);
int32_t frError(FRStream *s);
uint32_t frGlitches(FRStream *s);
uint32_t frPending(FRStream *s);
