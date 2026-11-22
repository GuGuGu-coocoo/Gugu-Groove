#include "ProbeCore.h"
#include <AudioUnit/AudioUnit.h>
#include <CoreAudio/CoreAudio.h>
#include <mach/mach_time.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>

#define RING_SIZE 131072u
#define MAX_SLICE 8192u

struct ProbeCapture {
    AudioUnit unit;
    GGMonitor *monitor;
    AudioBufferList *buffers;
    uint32_t channels;
    uint32_t channel;
    double rate;
    double seconds_per_tick;
    uint32_t buffer_frames;
    double monitor_next_sample;
    bool monitor_sample_valid;
    float *samples;
    double *times;
    double *available_times;
    uint64_t *frame_positions;
    _Atomic uint64_t write;
    _Atomic uint64_t read;
    _Atomic uint64_t dropped;
    _Atomic uint64_t errors;
    _Atomic uint64_t invalid_times;
    _Atomic uint64_t received;
    _Atomic uint64_t last_callback;
};

double probe_host_seconds(void) {
    mach_timebase_info_data_t info;
    mach_timebase_info(&info);
    return (double)mach_absolute_time() * (double)info.numer / (double)info.denom / 1e9;
}

static OSStatus capture_callback(void *ref, AudioUnitRenderActionFlags *flags,
                                const AudioTimeStamp *stamp, UInt32 bus,
                                UInt32 frames, AudioBufferList *unused) {
    (void)bus; (void)unused;
    ProbeCapture *c = ref;
    if (frames > MAX_SLICE) {
        atomic_fetch_add_explicit(&c->errors, 1, memory_order_relaxed);
        return kAudioUnitErr_TooManyFramesToProcess;
    }
    for (uint32_t ch = 0; ch < c->channels; ch++)
        c->buffers->mBuffers[ch].mDataByteSize = frames * sizeof(float);
    OSStatus result = AudioUnitRender(c->unit, flags, stamp, 1, frames, c->buffers);
    uint64_t callback_ticks = mach_absolute_time();
    double available = (double)callback_ticks * c->seconds_per_tick;
    atomic_store_explicit(&c->last_callback, callback_ticks, memory_order_relaxed);
    if (result) {
        atomic_fetch_add_explicit(&c->errors, 1, memory_order_relaxed);
        return result;
    }
    uint64_t first_frame = atomic_fetch_add_explicit(&c->received, frames, memory_order_relaxed);
    if ((stamp->mFlags & kAudioTimeStampSampleTimeValid) && stamp->mSampleTime >= 0)
        first_frame = (uint64_t)stamp->mSampleTime;
    bool valid = (stamp->mFlags & kAudioTimeStampHostTimeValid) != 0;
    if (!valid) atomic_fetch_add_explicit(&c->invalid_times, 1, memory_order_relaxed);
    const float *source = c->buffers->mBuffers[c->channel].mData;
    // Monitor delivery is independent of the analysis/recording queue. A slow
    // consumer may fill that queue without holding up the monitor worker.
    if (c->monitor) {
        GGMonitorClockObservation clock = {
            .sample_frame = (stamp->mFlags & kAudioTimeStampSampleTimeValid) ? stamp->mSampleTime : NAN,
            .sample_host_seconds = valid ? (double)stamp->mHostTime * c->seconds_per_tick : NAN,
            .callback_host_seconds = available,
            .effective_rate_hint = NAN,
            .period_frames = frames
        };
        if ((stamp->mFlags & kAudioTimeStampSampleHostTimeValid) == kAudioTimeStampSampleHostTimeValid) {
            clock.flags |= GG_MONITOR_CLOCK_SAMPLE_TIME_VALID;
            if (c->monitor_sample_valid && fabs(clock.sample_frame - c->monitor_next_sample) > .5)
                clock.flags |= GG_MONITOR_CLOCK_DISCONTINUITY;
            c->monitor_next_sample = clock.sample_frame + frames;
            c->monitor_sample_valid = isfinite(clock.sample_frame);
        } else c->monitor_sample_valid = false;
        if ((stamp->mFlags & kAudioTimeStampRateScalarValid) && isfinite(stamp->mRateScalar) && stamp->mRateScalar > 0) {
            // Core Audio's scalar is actual/nominal ticks per frame.
            clock.effective_rate_hint = c->rate / stamp->mRateScalar;
            clock.flags |= GG_MONITOR_CLOCK_RATE_HINT_VALID;
        }
        // Keep observing the running input on muted pages. The runtime owns
        // validation/estimation and queues PCM only while monitoring is active.
        gg_monitor_observe_input_clock(c->monitor, &clock);
        gg_monitor_push(c->monitor, source, frames);
    }
    uint64_t w = atomic_load_explicit(&c->write, memory_order_relaxed);
    uint64_t r = atomic_load_explicit(&c->read, memory_order_acquire);
    if (w - r + frames > RING_SIZE) {
        atomic_fetch_add_explicit(&c->dropped, frames, memory_order_relaxed);
        return noErr;
    }
    double t0 = valid ? (double)stamp->mHostTime * c->seconds_per_tick : NAN;
    double scalar = (stamp->mFlags & kAudioTimeStampRateScalarValid) &&
                    isfinite(stamp->mRateScalar) && stamp->mRateScalar > 0
                    ? stamp->mRateScalar : 1.0;
    for (uint32_t i = 0; i < frames; i++) {
        uint32_t slot = (uint32_t)(w + i) & (RING_SIZE - 1);
        c->samples[slot] = isfinite(source[i]) ? source[i] : 0;
        // mRateScalar is actual/nominal host ticks per frame, not the
        // reciprocal sample-rate ratio used by the monitor's rate hint.
        c->times[slot] = t0 + (double)i * scalar / c->rate;
        c->available_times[slot] = available;
        c->frame_positions[slot] = first_frame + i;
    }
    atomic_store_explicit(&c->write, w + frames, memory_order_release);
    return noErr;
}

ProbeCapture *probe_capture_open(uint32_t device, uint32_t channel, uint32_t wanted_buffer,
                                int32_t *error) {
    ProbeCapture *c = calloc(1, sizeof(*c));
    if (!c) { *error = -108; return NULL; }
    OSStatus status = noErr;
    UInt32 size;
    AudioObjectPropertyAddress addr = { kAudioDevicePropertyNominalSampleRate,
                                       kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    size = sizeof(c->rate);
    status = AudioObjectGetPropertyData(device, &addr, 0, NULL, &size, &c->rate);
    if (status || c->rate <= 0) goto fail;
    // Monitoring may not support every otherwise-valid capture format. Keep
    // recognition/recording available; its route reports preparation failure.
    c->monitor = gg_monitor_create(c->rate);
    addr.mSelector = kAudioDevicePropertyBufferFrameSize;
    AudioValueRange range = {0};
    AudioObjectPropertyAddress range_addr = addr;
    range_addr.mSelector = kAudioDevicePropertyBufferFrameSizeRange;
    size = sizeof(range);
    if (AudioObjectGetPropertyData(device, &range_addr, 0, NULL, &size, &range) == noErr) {
        wanted_buffer = (UInt32)fmax(range.mMinimum, fmin(range.mMaximum, wanted_buffer));
    }
    // Drivers may reject this hint. Always report the actual buffer size below.
    AudioObjectSetPropertyData(device, &addr, 0, NULL, sizeof(wanted_buffer), &wanted_buffer);
    size = sizeof(c->buffer_frames);
    status = AudioObjectGetPropertyData(device, &addr, 0, NULL, &size, &c->buffer_frames);
    if (status) goto fail;
    AudioComponentDescription desc = { kAudioUnitType_Output, kAudioUnitSubType_HALOutput,
                                       kAudioUnitManufacturer_Apple, 0, 0 };
    AudioComponent component = AudioComponentFindNext(NULL, &desc);
    if (!component) { status = kAudio_ParamError; goto fail; }
    status = AudioComponentInstanceNew(component, &c->unit);
    if (status) goto fail;
    UInt32 yes = 1, no = 0;
#define SET(prop, scope, element, value) do { \
    status = AudioUnitSetProperty(c->unit, prop, scope, element, &(value), sizeof(value)); \
    if (status) goto fail; } while (0)
    SET(kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, yes);
    SET(kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, no);
    SET(kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, device);
    AudioStreamBasicDescription hardware = {0};
    size = sizeof(hardware);
    status = AudioUnitGetProperty(c->unit, kAudioUnitProperty_StreamFormat,
                                  kAudioUnitScope_Input, 1, &hardware, &size);
    if (status) goto fail;
    c->channels = hardware.mChannelsPerFrame;
    if (channel >= c->channels || c->channels == 0 || c->channels > 64) {
        status = kAudio_ParamError; goto fail;
    }
    c->channel = channel;
    AudioStreamBasicDescription format = {0};
    format.mSampleRate = c->rate;
    format.mFormatID = kAudioFormatLinearPCM;
    format.mFormatFlags = kAudioFormatFlagsNativeFloatPacked | kAudioFormatFlagIsNonInterleaved;
    format.mBytesPerPacket = sizeof(float);
    format.mFramesPerPacket = 1;
    format.mBytesPerFrame = sizeof(float);
    format.mChannelsPerFrame = c->channels;
    format.mBitsPerChannel = 32;
    SET(kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 1, format);
    UInt32 max_slice = MAX_SLICE;
    SET(kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, max_slice);
    c->buffers = calloc(1, sizeof(AudioBufferList) + (c->channels - 1) * sizeof(AudioBuffer));
    c->samples = calloc(RING_SIZE, sizeof(float));
    c->times = calloc(RING_SIZE, sizeof(double));
    c->available_times = calloc(RING_SIZE, sizeof(double));
    c->frame_positions = calloc(RING_SIZE, sizeof(uint64_t));
    if (!c->buffers || !c->samples || !c->times || !c->available_times || !c->frame_positions) { status = -108; goto fail; }
    c->buffers->mNumberBuffers = c->channels;
    for (uint32_t ch = 0; ch < c->channels; ch++) {
        c->buffers->mBuffers[ch].mNumberChannels = 1;
        c->buffers->mBuffers[ch].mDataByteSize = MAX_SLICE * sizeof(float);
        c->buffers->mBuffers[ch].mData = calloc(MAX_SLICE, sizeof(float));
        if (!c->buffers->mBuffers[ch].mData) { status = -108; goto fail; }
    }
    mach_timebase_info_data_t timebase;
    mach_timebase_info(&timebase);
    c->seconds_per_tick = (double)timebase.numer / (double)timebase.denom / 1e9;
    AURenderCallbackStruct callback = { capture_callback, c };
    SET(kAudioOutputUnitProperty_SetInputCallback, kAudioUnitScope_Global, 0, callback);
    status = AudioUnitInitialize(c->unit);
    if (status) goto fail;
    status = AudioOutputUnitStart(c->unit);
    if (status) goto fail;
    *error = noErr;
    return c;
fail:
    *error = status ? status : kAudio_ParamError;
    probe_capture_close(c);
    return NULL;
}

void probe_capture_close(ProbeCapture *c) {
    if (!c) return;
    if (c->unit) {
        AudioOutputUnitStop(c->unit);
        AudioUnitUninitialize(c->unit);
        AudioComponentInstanceDispose(c->unit);
    }
    if (c->buffers) {
        for (uint32_t ch = 0; ch < c->buffers->mNumberBuffers; ch++)
            free(c->buffers->mBuffers[ch].mData);
        free(c->buffers);
    }
    gg_monitor_destroy(c->monitor);
    free(c->samples); free(c->times); free(c->available_times); free(c->frame_positions); free(c);
}

GGMonitor *probe_capture_monitor(ProbeCapture *c) { return c ? c->monitor : NULL; }

uint32_t probe_capture_read(ProbeCapture *c, float *samples, double *times,
                            double *available_times, uint64_t *frame_positions, uint32_t capacity) {
    uint64_t r = atomic_load_explicit(&c->read, memory_order_relaxed);
    uint64_t w = atomic_load_explicit(&c->write, memory_order_acquire);
    uint32_t count = capacity < w - r ? capacity : (uint32_t)(w - r);
    if (!count) return 0;
    uint32_t slot = (uint32_t)r & (RING_SIZE - 1);
    uint32_t first = count < RING_SIZE - slot ? count : RING_SIZE - slot;
    memcpy(samples, c->samples + slot, first * sizeof(*samples));
    memcpy(times, c->times + slot, first * sizeof(*times));
    memcpy(available_times, c->available_times + slot, first * sizeof(*available_times));
    if (frame_positions) memcpy(frame_positions, c->frame_positions + slot, first * sizeof(*frame_positions));
    if (first < count) {
        uint32_t tail = count - first;
        memcpy(samples + first, c->samples, tail * sizeof(*samples));
        memcpy(times + first, c->times, tail * sizeof(*times));
        memcpy(available_times + first, c->available_times, tail * sizeof(*available_times));
        if (frame_positions) memcpy(frame_positions + first, c->frame_positions, tail * sizeof(*frame_positions));
    }
    atomic_store_explicit(&c->read, r + count, memory_order_release);
    return count;
}

ProbeCaptureInfo probe_capture_info(ProbeCapture *c) {
    return (ProbeCaptureInfo){ c->rate, c->buffer_frames,
        atomic_load_explicit(&c->dropped, memory_order_relaxed),
        atomic_load_explicit(&c->errors, memory_order_relaxed),
        atomic_load_explicit(&c->invalid_times, memory_order_relaxed),
        atomic_load_explicit(&c->received, memory_order_relaxed),
        (double)atomic_load_explicit(&c->last_callback, memory_order_relaxed) * c->seconds_per_tick };
}
