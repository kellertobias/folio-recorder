#include <AudioToolbox/AudioToolbox.h>
#include <assert.h>
#include <stdio.h>
static float *fixture;
static OSStatus fakeRender(AudioUnit u, AudioUnitRenderActionFlags *flags,
                           const AudioTimeStamp *ts, UInt32 bus, UInt32 count,
                           AudioBufferList *list) {
  memcpy(list->mBuffers[0].mData, fixture, count * sizeof(float));
  return noErr;
}
#define AudioUnitRender fakeRender
#include "Audio.c"
int main(void) {
  enum { n = 64 };
  float in[n], out[n], read[n];
  fixture = in;
  AudioBufferList list = {1, {{1, sizeof(out), out}}};
  FRStream *s = calloc(1, sizeof(FRStream));
  s->duplex = 1;
  frGain(s, 0.25f);
  for (int k = 0; k < 40000; k++) {
    for (int i = 0; i < n; i++)
      in[i] = sinf((k * n + i) * 0.07f);
    capture(s, 0, 0, 0, n, &list);
    assert(frRead(s, read, n) == n);
    for (int i = 0; i < n; i++) {
      assert(in[i] == read[i]);
      assert(out[i] == in[i] * 0.25f);
    }
  }
  assert(frError(s) == 0);
  free(s);
  printf("Direct path and ring wrap verified at 64 frames.\n");
  for (int rate = 0; rate < 2; rate++) {
    s = calloc(1, sizeof(FRStream));
    s->out = (AudioUnit)1;
    s->block = n;
    s->ratio = rate ? 44100. / 48000. : 1.;
    frGain(s, 0.5);
    int blocks = 0;
    double sum = 0;
    for (int k = 0; k < 50000; k++) {
      while (blocks < (k + 1) * s->ratio * 1.0001) {
        for (int i = 0; i < n; i++)
          in[i] = sinf((blocks * n + i) * 0.07f);
        capture(s, 0, 0, 0, n, NULL);
        blocks++;
        assert(frRead(s, read, n) == n);
        assert(memcmp(in, read, sizeof(in)) == 0);
      }
      monitor(s, 0, 0, 0, n, &list);
      for (int i = 0; i < n; i++) {
        assert(fabsf(out[i]) <= 0.5);
        sum += fabsf(out[i]);
      }
    }
    printf("Split output ratio %.5f, gaps %u, mean %.3f\n", s->ratio,
           frGlitches(s), sum / (50000 * n));
    assert(sum > 50000 * n * 0.3);
    assert(frGlitches(s) < 3);
    assert(frError(s) == 0);
    free(s);
  }
}
