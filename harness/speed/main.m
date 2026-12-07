// Offline regression test for the exact SGTimePitch units used by SpeedPitch.x.
// Deliberately does not create AVAudioSession or RemoteIO: simulator RemoteIO can deadlock
// independently of the processing unit, which made the previous test inconclusive.
#import <Foundation/Foundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import <stdatomic.h>
#import <math.h>
#import "SGTimePitch.h"

static const double kSampleRate = 44100.0;
static const UInt32 kFrames = 512;
static const unsigned kWarmupBlocks = 32;
static const unsigned kMeasureBlocks = 160;

typedef struct {
    atomic_uint_fast64_t frames;
} SourceState;

static OSStatus source(void *context, UInt32 frames, AudioBufferList *data) {
    SourceState *state = context;
    uint64_t start = atomic_fetch_add_explicit(&state->frames, frames, memory_order_relaxed);
    for (UInt32 channel = 0; channel < data->mNumberBuffers; channel++) {
        float *samples = data->mBuffers[channel].mData;
        if (!samples) return kAudio_ParamError;
        for (UInt32 i = 0; i < frames; i++) {
            samples[i] = 0.15f * sinf((float)(2.0 * M_PI * 440.0 * (double)(start + i) / kSampleRate));
        }
        data->mBuffers[channel].mDataByteSize = frames * sizeof(float);
    }
    return noErr;
}

static BOOL runCase(NSString *name, BOOL varispeed, float rate, float semitones, double expectedPitch) {
    SourceState state = {0};
    SGTimePitch *unit = varispeed
        ? SGTimePitchCreateVarispeed(kSampleRate, 2, source, &state)
        : SGTimePitchCreate(kSampleRate, 2, source, &state);
    if (!unit) {
        NSLog(@"[harness] FAIL %@: could not create processing AudioUnit", name);
        return NO;
    }

    SGTimePitchSetRate(unit, rate);
    SGTimePitchSetSemitones(unit, semitones);

    float left[kFrames] = {0}, right[kFrames] = {0};
    // AudioBufferList declares storage for only one AudioBuffer. Allocate the second
    // channel explicitly; writing mBuffers[1] on a plain AudioBufferList corrupts memory.
    struct {
        AudioBufferList list;
        AudioBuffer extra;
    } outputStorage = {0};
    AudioBufferList *output = &outputStorage.list;
    output->mNumberBuffers = 2;
    output->mBuffers[0] = (AudioBuffer){1, sizeof(left), left};
    output->mBuffers[1] = (AudioBuffer){1, sizeof(right), right};

    OSStatus status = noErr;
    for (unsigned block = 0; block < kWarmupBlocks; block++) {
        status = SGTimePitchRender(unit, kFrames, output);
        if (status != noErr) break;
    }

    uint64_t consumedBefore = SGTimePitchConsumed(unit);
    uint64_t crossings = 0;
    float previous = left[0];
    for (unsigned block = 0; status == noErr && block < kMeasureBlocks; block++) {
        status = SGTimePitchRender(unit, kFrames, output);
        if (status != noErr) break;
        for (UInt32 i = 0; i < kFrames; i++) {
            float sample = left[i];
            if (previous < 0.0f && sample >= 0.0f) crossings++;
            previous = sample;
        }
    }

    uint64_t consumed = SGTimePitchConsumed(unit) - consumedBefore;
    uint64_t outputFrames = (uint64_t)kMeasureBlocks * kFrames;
    double drainRatio = outputFrames ? (double)consumed / (double)outputFrames : 0;
    double measuredPitch = (double)crossings * kSampleRate / (double)outputFrames;
    UInt32 failures = SGTimePitchFailures(unit);
    int lastError = SGTimePitchLastError(unit);

    BOOL passed = status == noErr && failures == 0 &&
        fabs(drainRatio - rate) <= 0.18 &&
        fabs(measuredPitch - expectedPitch) <= 45.0;

    NSLog(@"[harness] %@: input %.3fx, output %.1f Hz, expected %.1f Hz, status %d, failures %u, last error %d",
          name, drainRatio, measuredPitch, expectedPitch, (int)status, failures, lastError);
    if (passed) NSLog(@"[harness] PASS 2.0x regression: %@", name);
    else NSLog(@"[harness] FAIL 2.0x regression: %@ (rate %.3fx, pitch %.1f Hz)", name, drainRatio, measuredPitch);

    // AudioUnits are intentionally process-lifetime objects in this short-lived harness.
    return passed;
}

int main(int argc, char *argv[]) {
    @autoreleasepool {
        NSLog(@"[harness] Starting offline SGTimePitch regression; no RemoteIO or audio session");
        BOOL held = runCase(@"2.0x pitch held", NO, 2.0f, 0.0f, 440.0);
        BOOL follows = runCase(@"2.0x pitch follows", YES, 2.0f, 0.0f, 880.0);
        if (!held || !follows) {
            NSLog(@"[harness] Playback speed regression: FAIL");
            return 2;
        }
        NSLog(@"[harness] Playback speed offline regression: PASS");
        return 0;
    }
}
