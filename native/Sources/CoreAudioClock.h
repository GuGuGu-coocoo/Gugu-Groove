#pragma once

#include "../portable/monitor_runtime.h"
#include <CoreAudio/CoreAudio.h>
#include <math.h>
#include <stdbool.h>

/* Per-device callback continuity, owned by the capture or output adapter.
 * Clock fitting and validation remain on the shared monitor worker. */
typedef struct {
    double next_sample;
    bool sample_valid;
} ProbeCoreAudioClock;

/* Project Core Audio's timestamp into the platform-neutral observation without
 * allocation, locking, or consulting the monitor's active/muted state. */
static inline GGMonitorClockObservation probe_coreaudio_clock_observation(
    ProbeCoreAudioClock *state, const AudioTimeStamp *stamp, uint32_t frames,
    double rate, double seconds_per_tick, double callback_host_seconds) {
    GGMonitorClockObservation clock = {
        .sample_frame = (stamp->mFlags & kAudioTimeStampSampleTimeValid) ? stamp->mSampleTime : NAN,
        .sample_host_seconds = (stamp->mFlags & kAudioTimeStampHostTimeValid) ?
            (double)stamp->mHostTime * seconds_per_tick : NAN,
        .callback_host_seconds = callback_host_seconds,
        .effective_rate_hint = NAN,
        .period_frames = frames
    };
    if ((stamp->mFlags & kAudioTimeStampSampleHostTimeValid) == kAudioTimeStampSampleHostTimeValid) {
        clock.flags |= GG_MONITOR_CLOCK_SAMPLE_TIME_VALID;
        if (state->sample_valid && fabs(clock.sample_frame - state->next_sample) > .5)
            clock.flags |= GG_MONITOR_CLOCK_DISCONTINUITY;
        state->next_sample = clock.sample_frame + frames;
        state->sample_valid = isfinite(clock.sample_frame);
    } else state->sample_valid = false;
    if ((stamp->mFlags & kAudioTimeStampRateScalarValid) && isfinite(stamp->mRateScalar) && stamp->mRateScalar > 0) {
        // Core Audio's scalar is actual/nominal host ticks per frame.
        clock.effective_rate_hint = rate / stamp->mRateScalar;
        clock.flags |= GG_MONITOR_CLOCK_RATE_HINT_VALID;
    }
    return clock;
}
