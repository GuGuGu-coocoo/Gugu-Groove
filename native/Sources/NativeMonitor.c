#include "ProbeCore.h"
#include <AudioUnit/AudioUnit.h>
#include <CoreAudio/CoreAudio.h>
#include <mach/mach_time.h>
#include <math.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

#define MONITOR_MAX_SLICE 8192u

struct ProbeMonitorOutput {
    AudioUnit unit;
    GGMonitor *monitor; // Borrowed; capture outlives the output unit.
    AudioDeviceID device;
    double rate, seconds_per_tick;
    UInt32 channels, buffer_frames, original_buffer, owned_buffer;
    double next_sample;
    bool sample_valid;
    float *mono;
    _Atomic uint64_t rendered, errors, last_callback;
};

static UInt32 device_uint(AudioDeviceID device, AudioObjectPropertySelector selector,
                          AudioObjectPropertyScope scope) {
    AudioObjectPropertyAddress address = { selector, scope, kAudioObjectPropertyElementMain };
    UInt32 value = 0, size = sizeof(value);
    AudioObjectGetPropertyData(device, &address, 0, NULL, &size, &value);
    return value;
}

static OSStatus monitor_callback(void *ref, AudioUnitRenderActionFlags *flags,
                                 const AudioTimeStamp *stamp, UInt32 bus,
                                 UInt32 frames, AudioBufferList *buffers) {
    (void)flags; (void)bus;
    ProbeMonitorOutput *output = ref;
    uint64_t callback_ticks = mach_absolute_time();
    atomic_store_explicit(&output->last_callback, callback_ticks, memory_order_relaxed);
    if (frames > MONITOR_MAX_SLICE) {
        for (UInt32 i = 0; i < buffers->mNumberBuffers; ++i)
            if (buffers->mBuffers[i].mData)
                memset(buffers->mBuffers[i].mData, 0, buffers->mBuffers[i].mDataByteSize);
        atomic_fetch_add_explicit(&output->errors, 1, memory_order_relaxed);
        return kAudioUnitErr_TooManyFramesToProcess;
    }
    GGMonitorClockObservation clock = {
        .sample_frame = (stamp->mFlags & kAudioTimeStampSampleTimeValid) ? stamp->mSampleTime : NAN,
        .sample_host_seconds = (stamp->mFlags & kAudioTimeStampHostTimeValid) ?
            (double)stamp->mHostTime * output->seconds_per_tick : NAN,
        .callback_host_seconds = (double)callback_ticks * output->seconds_per_tick,
        .effective_rate_hint = NAN,
        .period_frames = frames
    };
    if ((stamp->mFlags & kAudioTimeStampSampleHostTimeValid) == kAudioTimeStampSampleHostTimeValid) {
        clock.flags |= GG_MONITOR_CLOCK_SAMPLE_TIME_VALID;
        if (output->sample_valid && fabs(clock.sample_frame - output->next_sample) > .5)
            clock.flags |= GG_MONITOR_CLOCK_DISCONTINUITY;
        output->next_sample = clock.sample_frame + frames;
        output->sample_valid = isfinite(clock.sample_frame);
    } else output->sample_valid = false;
    if ((stamp->mFlags & kAudioTimeStampRateScalarValid) && isfinite(stamp->mRateScalar) && stamp->mRateScalar > 0) {
        clock.effective_rate_hint = output->rate / stamp->mRateScalar;
        clock.flags |= GG_MONITOR_CLOCK_RATE_HINT_VALID;
    }
    // Publish the actual render cycle even when device timestamp flags are
    // absent. Clock fitting stays on the worker, outside the device callback.
    gg_monitor_observe_output_clock(output->monitor, &clock);
    // The worker already applied effects, gain, and output rate matching.
    gg_monitor_render(output->monitor, output->mono, frames, output->rate);
    UInt32 channel = 0;
    for (UInt32 i = 0; i < buffers->mNumberBuffers; ++i) {
        AudioBuffer *buffer = &buffers->mBuffers[i];
        float *destination = buffer->mData;
        if (destination) {
            if (buffer->mNumberChannels == 1) {
                if (channel < 2) memcpy(destination, output->mono, frames * sizeof(float));
                else memset(destination, 0, frames * sizeof(float));
            } else {
                for (UInt32 frame = 0; frame < frames; ++frame)
                    for (UInt32 ch = 0; ch < buffer->mNumberChannels; ++ch)
                        destination[frame * buffer->mNumberChannels + ch] =
                            channel + ch < 2 ? output->mono[frame] : 0;
            }
        }
        buffer->mDataByteSize = frames * buffer->mNumberChannels * sizeof(float);
        channel += buffer->mNumberChannels;
    }
    atomic_fetch_add_explicit(&output->rendered, frames, memory_order_relaxed);
    return noErr;
}

ProbeMonitorOutput *probe_monitor_output_open(GGMonitor *monitor, uint32_t device,
                                             uint32_t wanted_buffer, int32_t *error) {
    OSStatus status = kAudio_ParamError;
    if (!monitor || device == kAudioObjectUnknown) { *error = status; return NULL; }
    ProbeMonitorOutput *output = calloc(1, sizeof(*output));
    if (!output) { *error = -108; return NULL; }
    output->monitor = monitor;
    output->device = device;
    output->original_buffer = device_uint(device, kAudioDevicePropertyBufferFrameSize,
                                         kAudioObjectPropertyScopeGlobal);
    if (wanted_buffer && output->original_buffer) {
        AudioObjectPropertyAddress address = { kAudioDevicePropertyBufferFrameSizeRange,
            kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
        AudioValueRange range = {0};
        UInt32 size = sizeof(range);
        if (AudioObjectGetPropertyData(device, &address, 0, NULL, &size, &range) == noErr)
            wanted_buffer = (UInt32)fmax(range.mMinimum, fmin(range.mMaximum, wanted_buffer));
        address.mSelector = kAudioDevicePropertyBufferFrameSize;
        // Preserve the user's previous setting when we later relinquish it.
        if (wanted_buffer != output->original_buffer &&
            AudioObjectSetPropertyData(device, &address, 0, NULL,
                                       sizeof(wanted_buffer), &wanted_buffer) == noErr)
            output->owned_buffer = device_uint(device, kAudioDevicePropertyBufferFrameSize,
                                               kAudioObjectPropertyScopeGlobal);
    }
    output->buffer_frames = device_uint(device, kAudioDevicePropertyBufferFrameSize,
                                        kAudioObjectPropertyScopeGlobal);
    AudioComponentDescription description = { kAudioUnitType_Output, kAudioUnitSubType_HALOutput,
                                               kAudioUnitManufacturer_Apple, 0, 0 };
    AudioComponent component = AudioComponentFindNext(NULL, &description);
    if (!component) goto fail;
    status = AudioComponentInstanceNew(component, &output->unit);
    if (status) goto fail;
    UInt32 yes = 1, no = 0;
#define SET(prop, scope, element, value) do { \
    status = AudioUnitSetProperty(output->unit, prop, scope, element, &(value), sizeof(value)); \
    if (status) goto fail; } while (0)
    SET(kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, no);
    SET(kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, yes);
    SET(kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, device);
    AudioStreamBasicDescription hardware = {0};
    UInt32 size = sizeof(hardware);
    status = AudioUnitGetProperty(output->unit, kAudioUnitProperty_StreamFormat,
                                  kAudioUnitScope_Output, 0, &hardware, &size);
    if (status) goto fail;
    if (!isfinite(hardware.mSampleRate) || hardware.mSampleRate < 8000 || hardware.mSampleRate > 192000 ||
        !hardware.mChannelsPerFrame || hardware.mChannelsPerFrame > 64) {
        status = kAudio_ParamError; goto fail;
    }
    output->rate = hardware.mSampleRate;
    output->channels = hardware.mChannelsPerFrame;
    AudioStreamBasicDescription format = {0};
    format.mSampleRate = output->rate;
    format.mFormatID = kAudioFormatLinearPCM;
    format.mFormatFlags = kAudioFormatFlagsNativeFloatPacked | kAudioFormatFlagIsNonInterleaved;
    format.mBytesPerPacket = sizeof(float);
    format.mFramesPerPacket = 1;
    format.mBytesPerFrame = sizeof(float);
    format.mChannelsPerFrame = output->channels;
    format.mBitsPerChannel = 32;
    SET(kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, format);
    UInt32 max_slice = MONITOR_MAX_SLICE;
    SET(kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, max_slice);
    output->mono = calloc(MONITOR_MAX_SLICE, sizeof(float));
    if (!output->mono) { status = -108; goto fail; }
    mach_timebase_info_data_t timebase;
    mach_timebase_info(&timebase);
    output->seconds_per_tick = (double)timebase.numer / timebase.denom / 1e9;
    gg_monitor_set_output_rate(monitor, output->rate);
    AURenderCallbackStruct callback = { monitor_callback, output };
    SET(kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, callback);
    status = AudioUnitInitialize(output->unit);
    if (status) goto fail;
    status = AudioOutputUnitStart(output->unit);
    if (status) goto fail;
    // A running device may negotiate a different actual buffer size.
    output->buffer_frames = device_uint(device, kAudioDevicePropertyBufferFrameSize,
                                        kAudioObjectPropertyScopeGlobal);
    *error = noErr;
    return output;
fail:
    *error = status ? status : kAudio_ParamError;
    probe_monitor_output_close(output);
    return NULL;
#undef SET
}

void probe_monitor_output_close(ProbeMonitorOutput *output) {
    if (!output) return;
    if (output->unit) {
        AudioOutputUnitStop(output->unit);
        AudioUnitUninitialize(output->unit);
        AudioComponentInstanceDispose(output->unit);
    }
    if (output->owned_buffer &&
        device_uint(output->device, kAudioDevicePropertyBufferFrameSize,
                    kAudioObjectPropertyScopeGlobal) == output->owned_buffer) {
        AudioObjectPropertyAddress address = { kAudioDevicePropertyBufferFrameSize,
            kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
        AudioObjectSetPropertyData(output->device, &address, 0, NULL,
                                   sizeof(output->original_buffer), &output->original_buffer);
    }
    free(output->mono);
    free(output);
}

ProbeMonitorOutputInfo probe_monitor_output_info(ProbeMonitorOutput *output) {
    ProbeMonitorOutputInfo info = {0};
    if (!output) return info;
    info.sample_rate = output->rate;
    info.buffer_frames = device_uint(output->device, kAudioDevicePropertyBufferFrameSize,
                                     kAudioObjectPropertyScopeGlobal);
    info.channels = output->channels;
    info.device_id = output->device;
    info.device_latency_frames = device_uint(output->device, kAudioDevicePropertyLatency,
                                             kAudioObjectPropertyScopeOutput);
    info.safety_offset_frames = device_uint(output->device, kAudioDevicePropertySafetyOffset,
                                            kAudioObjectPropertyScopeOutput);
    info.device_alive = device_uint(output->device, kAudioDevicePropertyDeviceIsAlive,
                                    kAudioObjectPropertyScopeGlobal);
    AudioObjectPropertyAddress address = { kAudioDevicePropertyStreams,
        kAudioObjectPropertyScopeOutput, kAudioObjectPropertyElementMain };
    UInt32 size = 0;
    if (AudioObjectGetPropertyDataSize(output->device, &address, 0, NULL, &size) == noErr && size) {
        AudioStreamID *streams = malloc(size);
        if (streams) {
            if (AudioObjectGetPropertyData(output->device, &address, 0, NULL, &size, streams) == noErr) {
                for (UInt32 i = 0; i < size / sizeof(AudioStreamID); ++i) {
                    UInt32 latency = device_uint(streams[i], kAudioStreamPropertyLatency,
                                                  kAudioObjectPropertyScopeGlobal);
                    if (latency > info.stream_latency_frames) info.stream_latency_frames = latency;
                }
            }
            free(streams);
        }
    }
    size = sizeof(info.unit_latency_seconds);
    AudioUnitGetProperty(output->unit, kAudioUnitProperty_Latency, kAudioUnitScope_Global,
                          0, &info.unit_latency_seconds, &size);
    info.rendered_frames = atomic_load_explicit(&output->rendered, memory_order_relaxed);
    info.render_errors = atomic_load_explicit(&output->errors, memory_order_relaxed);
    info.last_callback_seconds = (double)atomic_load_explicit(&output->last_callback,
                                                            memory_order_relaxed) * output->seconds_per_tick;
    return info;
}
