#include "Audio.h"
#include <AudioToolbox/AudioToolbox.h>
#include <CoreAudio/CoreAudio.h>
#include <math.h>
#include <stdatomic.h>
#include <stdlib.h>

#define SIZE (1u << 21)
#define MASK (SIZE - 1)
#define MAXSLICE 16384
// One input producer, separate monitor and recorder consumers. No locks,
// heap operations, file access or Swift runtime on either HAL callback.
struct FRStream {
  AudioUnit in, out;
  AudioDeviceID mic, phones;
  UInt32 old[2], requested[2], block, outBlock;
  double rate, ratio, phase;
  int duplex, primed, running;
  _Atomic float gain;
  _Atomic int32_t error;
  _Atomic uint32_t write, read, glitches, monRead;
  float scratch[MAXSLICE], ring[SIZE];
};
static UInt32 quantum(AudioDeviceID d, UInt32 request, UInt32 *old,
                      UInt32 *set) {
  AudioObjectPropertyAddress addr = {kAudioDevicePropertyBufferFrameSize,
                                     kAudioObjectPropertyScopeGlobal,
                                     kAudioObjectPropertyElementMain};
  UInt32 bytes = 4, current = 0;
  if (AudioObjectGetPropertyData(d, &addr, 0, NULL, &bytes, &current))
    return 0;
  if (!old)
    return current;
  *old = current;
  if (request && current != request &&
      !AudioObjectSetPropertyData(d, &addr, 0, NULL, 4, &request)) {
    AudioObjectGetPropertyData(d, &addr, 0, NULL, &bytes, &current);
    *set = current;
  }
  return current;
}
static void restore(AudioDeviceID d, UInt32 old, UInt32 set) {
  UInt32 ignored;
  if (set && old && quantum(d, 0, NULL, NULL) == set)
    quantum(d, old, &ignored, &ignored);
}
static OSStatus capture(void *ctx, AudioUnitRenderActionFlags *flags,
                        const AudioTimeStamp *ts, UInt32 bus, UInt32 n,
                        AudioBufferList *out) {
  FRStream *s = ctx;
  if (n > MAXSLICE) {
    atomic_store(&s->error, -1);
    return noErr;
  }
  AudioBufferList list = {1, {{1, n * sizeof(float), s->scratch}}};
  OSStatus e = AudioUnitRender(s->in, flags, ts, 1, n, &list);
  if (e) {
    atomic_store(&s->error, e);
    memset(s->scratch, 0, n * sizeof(float));
  }
  uint32_t w = atomic_load(&s->write);
  if (w - atomic_load(&s->read) + n > SIZE ||
      (s->out && w - atomic_load(&s->monRead) + n > SIZE)) {
    atomic_store(&s->error, -2);
  } else {
    for (UInt32 i = 0; i < n; i++)
      s->ring[(w + i) & MASK] = s->scratch[i];
    atomic_store(&s->write, w + n);
  }
  if (out && s->duplex) {
    float g = atomic_load(&s->gain);
    for (UInt32 b = 0; b < out->mNumberBuffers; b++) {
      float *p = out->mBuffers[b].mData;
      for (UInt32 i = 0; i < n; i++)
        p[i] = s->scratch[i] * g;
    }
  }
  return noErr;
}
static OSStatus monitor(void *ctx, AudioUnitRenderActionFlags *flags,
                        const AudioTimeStamp *ts, UInt32 bus, UInt32 n,
                        AudioBufferList *out) {
  FRStream *s = ctx;
  uint32_t r = atomic_load(&s->monRead), available = atomic_load(&s->write) - r;
  double need = n * s->ratio, target = need + s->block + 2;
  if (available > target + fmax(need, s->block) * 3) {
    uint32_t excess = available - (uint32_t)target;
    r += excess;
    available -= excess;
    atomic_fetch_add(&s->glitches, 1);
  }
  // Slowly track drift between independently clocked devices.
  double step =
      s->ratio *
      (1 + fmin(.002, fmax(-.002, (available - target) / target * .001)));
  if ((!s->primed && available < target) ||
      available < ceil(s->phase + n * step) + 1) {
    if (s->primed)
      atomic_fetch_add(&s->glitches, 1);
    s->primed = 0;
    for (UInt32 b = 0; b < out->mNumberBuffers; b++)
      memset(out->mBuffers[b].mData, 0, n * sizeof(float));
    return noErr;
  }
  s->primed = 1;
  float g = atomic_load(&s->gain);
  for (UInt32 i = 0; i < n; i++) {
    UInt32 j = (UInt32)s->phase;
    float a = s->ring[(r + j) & MASK], b = s->ring[(r + j + 1) & MASK];
    float v = (a + (b - a) * (s->phase - j)) * g;
    for (UInt32 k = 0; k < out->mNumberBuffers; k++)
      ((float *)out->mBuffers[k].mData)[i] = v;
    s->phase += step;
  }
  UInt32 used = (UInt32)s->phase;
  s->phase -= used;
  atomic_store(&s->monRead, r + used);
  return noErr;
}
#define TRY(call)                                                              \
  do {                                                                         \
    if ((e = (call)))                                                          \
      return e;                                                                \
  } while (0)
static OSStatus configure(FRStream *s, AudioUnit *unit, AudioDeviceID id,
                          int input, int output, UInt32 channel) {
  OSStatus e;
  AudioComponentDescription desc = {kAudioUnitType_Output,
                                    kAudioUnitSubType_HALOutput,
                                    kAudioUnitManufacturer_Apple, 0, 0};
  AudioComponent component = AudioComponentFindNext(NULL, &desc);
  if (!component)
    return -3;
  TRY(AudioComponentInstanceNew(component, unit));
  AudioUnit u = *unit;
  UInt32 yes = input, no = output, bytes;
  TRY(AudioUnitSetProperty(u, kAudioOutputUnitProperty_EnableIO,
                           kAudioUnitScope_Input, 1, &yes, 4));
  TRY(AudioUnitSetProperty(u, kAudioOutputUnitProperty_EnableIO,
                           kAudioUnitScope_Output, 0, &no, 4));
  TRY(AudioUnitSetProperty(u, kAudioOutputUnitProperty_CurrentDevice,
                           kAudioUnitScope_Global, 0, &id, 4));
  AudioStreamBasicDescription hw = {0}, fmt = {0};
  fmt.mFormatID = kAudioFormatLinearPCM;
  fmt.mFormatFlags =
      kAudioFormatFlagsNativeFloatPacked | kAudioFormatFlagIsNonInterleaved;
  fmt.mBytesPerPacket = fmt.mBytesPerFrame = 4;
  fmt.mBitsPerChannel = 32;
  fmt.mFramesPerPacket = 1;
  if (input) {
    bytes = sizeof(hw);
    TRY(AudioUnitGetProperty(u, kAudioUnitProperty_StreamFormat,
                             kAudioUnitScope_Input, 1, &hw, &bytes));
    if (channel >= hw.mChannelsPerFrame || hw.mSampleRate < 8000)
      return -4;
    fmt.mSampleRate = s->rate = hw.mSampleRate;
    fmt.mChannelsPerFrame = 1;
    TRY(AudioUnitSetProperty(u, kAudioUnitProperty_StreamFormat,
                             kAudioUnitScope_Output, 1, &fmt, sizeof(fmt)));
    if (hw.mChannelsPerFrame > 1) {
      SInt32 map = channel;
      TRY(AudioUnitSetProperty(u, kAudioOutputUnitProperty_ChannelMap,
                               kAudioUnitScope_Output, 1, &map, 4));
    }
  }
  if (output) {
    bytes = sizeof(hw);
    TRY(AudioUnitGetProperty(u, kAudioUnitProperty_StreamFormat,
                             kAudioUnitScope_Output, 0, &hw, &bytes));
    if (!hw.mChannelsPerFrame || hw.mSampleRate < 8000)
      return -5;
    fmt.mSampleRate = hw.mSampleRate;
    fmt.mChannelsPerFrame = hw.mChannelsPerFrame > 1 ? 2 : 1;
    s->ratio = s->rate / hw.mSampleRate;
    TRY(AudioUnitSetProperty(u, kAudioUnitProperty_StreamFormat,
                             kAudioUnitScope_Input, 0, &fmt, sizeof(fmt)));
  }
  AURenderCallbackStruct cb = {input ? capture : monitor, s};
  if (output) {
    TRY(AudioUnitSetProperty(u, kAudioUnitProperty_SetRenderCallback,
                             kAudioUnitScope_Input, 0, &cb, sizeof(cb)));
  } else {
    TRY(AudioUnitSetProperty(u, kAudioOutputUnitProperty_SetInputCallback,
                             kAudioUnitScope_Global, 0, &cb, sizeof(cb)));
  }
  TRY(AudioUnitInitialize(u));
  return noErr;
}
FRStream *frOpen(uint32_t mic, uint32_t channel, uint32_t phones,
                 uint32_t frames, int32_t *err) {
  FRStream *s = calloc(1, sizeof(FRStream));
  if (!s) {
    *err = -6;
    return NULL;
  }
  s->mic = mic;
  s->phones = phones;
  s->duplex = mic == phones;
  s->block = quantum(mic, frames, &s->old[0], &s->requested[0]);
  if (!s->block)
    s->block = 256;
  if (phones && phones != mic)
    s->outBlock = quantum(phones, frames, &s->old[1], &s->requested[1]);
  *err = configure(s, &s->in, mic, 1, s->duplex, channel);
  if (!*err && phones && !s->duplex)
    *err = configure(s, &s->out, phones, 0, 1, 0);
  if (*err) {
    frClose(s);
    return NULL;
  }
  return s;
}
double frRate(FRStream *s) { return s->rate; }
uint32_t frBuffer(FRStream *s) { return s->block; }
void frGain(FRStream *s, float g) { atomic_store(&s->gain, g); }
int32_t frStart(FRStream *s) {
  OSStatus e = AudioOutputUnitStart(s->in);
  if (!e) {
    s->running = 1;
    if (s->out)
      e = AudioOutputUnitStart(s->out);
  }
  return e;
}
void frStop(FRStream *s) {
  if (s->running) {
    if (s->out)
      AudioOutputUnitStop(s->out);
    AudioOutputUnitStop(s->in);
    s->running = 0;
  }
}
void frClose(FRStream *s) {
  frStop(s);
  if (s->in) {
    AudioUnitUninitialize(s->in);
    AudioComponentInstanceDispose(s->in);
  }
  if (s->out) {
    AudioUnitUninitialize(s->out);
    AudioComponentInstanceDispose(s->out);
  }
  restore(s->mic, s->old[0], s->requested[0]);
  restore(s->phones, s->old[1], s->requested[1]);
  free(s);
}
uint32_t frPending(FRStream *s) {
  return atomic_load(&s->write) - atomic_load(&s->read);
}
uint32_t frRead(FRStream *s, float *p, uint32_t n) {
  uint32_t r = atomic_load(&s->read), size = atomic_load(&s->write) - r;
  if (n > size)
    n = size;
  for (uint32_t i = 0; i < n; i++)
    p[i] = s->ring[(r + i) & MASK];
  atomic_store(&s->read, r + n);
  return n;
}
int32_t frError(FRStream *s) { return atomic_load(&s->error); }
uint32_t frGlitches(FRStream *s) { return atomic_load(&s->glitches); }
