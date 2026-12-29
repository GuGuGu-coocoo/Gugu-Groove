#include <windows.h>
#include <objbase.h>
#include <audioclient.h>
#include <avrt.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>
#include <math.h>
#include <stdio.h>
#include "capture_worker.h"
#include "clock_fit.h"

enum { MIN_QUEUE_PACKETS = 64, MAX_QUEUE_PACKETS = 4096, MAX_QUEUE_BYTES = 16 * 1024 * 1024 };
typedef struct { float *samples; WinCapturePacket packet; } Slot;
struct WinCaptureWorker {
    wchar_t *endpoint;
    uint32_t channel, requested_frames;
    GGMonitor *monitor;
    HANDLE thread, opened, start, started, stop, packet_ready;
    WinCaptureFormat format;
    int32_t open_error, start_error;
    _Atomic int32_t worker_error;
    _Atomic uint64_t read_index, write_index;
    Slot *slots;
    float *storage, *overflow_scratch;
    uint32_t queue_packets, period_frames;
    uint64_t storage_bytes;
    _Atomic uint32_t high_water_packets, overflow_frames;
    uint32_t clock_wait_packets, max_clock_wait_packets;
    int start_requested;
    WinSampleClock sample_clock;
};
static int32_t allocate_queue(WinCaptureWorker *w) {
    if (!w->format.buffer_frames || !w->format.sample_rate) return E_INVALIDARG;
    w->period_frames = w->format.engine_period_frames ? w->format.engine_period_frames : w->format.buffer_frames;
    uint64_t sample_bytes = (uint64_t)w->format.buffer_frames * sizeof(float);
    if (sample_bytes >= MAX_QUEUE_BYTES) return E_OUTOFMEMORY;
    uint64_t memory_slots = (MAX_QUEUE_BYTES - sample_bytes) / (sample_bytes + sizeof(Slot));
    if (memory_slots < MIN_QUEUE_PACKETS) return E_OUTOFMEMORY;
    // Keep approximately a second of transient scheduling/DSP headroom even
    // when a low-latency device uses very small packets. Consumption never waits.
    uint64_t count = ((uint64_t)w->format.sample_rate + w->period_frames - 1) / w->period_frames + 1;
    if (count < MIN_QUEUE_PACKETS) count = MIN_QUEUE_PACKETS;
    if (count > MAX_QUEUE_PACKETS) count = MAX_QUEUE_PACKETS;
    if (count > memory_slots) count = memory_slots;
    w->queue_packets = (uint32_t)count;
    w->storage_bytes = (count + 1) * sample_bytes + count * sizeof(Slot);
    w->slots = calloc((size_t)count, sizeof(Slot));
    w->storage = calloc((size_t)(count + 1) * w->format.buffer_frames, sizeof(float));
    if (!w->slots || !w->storage) return E_OUTOFMEMORY;
    for (uint32_t i = 0; i < w->queue_packets; ++i)
        w->slots[i].samples = w->storage + (size_t)i * w->format.buffer_frames;
    w->overflow_scratch = w->storage + (size_t)count * w->format.buffer_frames;
    atomic_init(&w->high_water_packets, 0);
    atomic_init(&w->overflow_frames, 0);
    return 0;
}
static void publish_packet(WinCaptureWorker *w, uint64_t next) {
    uint64_t read = atomic_load_explicit(&w->read_index, memory_order_acquire);
    uint32_t depth = (uint32_t)(next - read);
    if (depth > atomic_load_explicit(&w->high_water_packets, memory_order_relaxed))
        atomic_store_explicit(&w->high_water_packets, depth, memory_order_relaxed);
    atomic_store_explicit(&w->write_index, next, memory_order_release);
    SetEvent(w->packet_ready);
}
static int32_t commit_packet(WinCaptureWorker *w, uint64_t write, const WinCapturePacket *packet,
                             const float *samples) {
    if (!packet->frames) return 0;
    // A consumer may have released a slot while the driver read into scratch.
    uint64_t read = atomic_load_explicit(&w->read_index, memory_order_acquire);
    if (write - read >= w->queue_packets) {
        atomic_store_explicit(&w->overflow_frames, packet->frames, memory_order_relaxed);
        int32_t error = HRESULT_FROM_WIN32(ERROR_BUFFER_OVERFLOW);
        atomic_store_explicit(&w->worker_error, error, memory_order_release);
        return error;
    }
    Slot *slot = &w->slots[write % w->queue_packets];
    if (samples != slot->samples) memcpy(slot->samples, samples, (size_t)packet->frames * sizeof(float));
    slot->packet = *packet;
    publish_packet(w, write + 1);
    return 0;
}

int32_t win_capture_worker_wait(WinCaptureWorker *w, uint32_t timeout_ms) {
    if (!w) return E_INVALIDARG;
    DWORD result = WaitForSingleObject(w->packet_ready, timeout_ms);
    if (result == WAIT_OBJECT_0) return 1;
    if (result == WAIT_TIMEOUT) return 0;
    return HRESULT_FROM_WIN32(GetLastError());
}
#ifndef WIN_CAPTURE_WORKER_TESTING
static DWORD WINAPI producer(void *context) {
    WinCaptureWorker *w = context;
    HRESULT hr = CoInitializeEx(NULL, COINIT_MULTITHREADED);
    if (FAILED(hr)) { w->open_error = hr; SetEvent(w->opened); return 1; }
    int32_t error = 0;
    WinCapture *capture = win_capture_open_requested(w->endpoint, w->channel, w->requested_frames, &w->format, &error);
    if (!capture) { w->open_error = error; SetEvent(w->opened); CoUninitialize(); return 1; }
    w->open_error = allocate_queue(w);
    if (w->open_error < 0) { SetEvent(w->opened); win_capture_close(capture); CoUninitialize(); return 1; }
    w->open_error = 0; SetEvent(w->opened);
    HANDLE signals[2] = {w->stop, w->start};
    if (WaitForMultipleObjects(2, signals, FALSE, INFINITE) != WAIT_OBJECT_0 + 1) {
        win_capture_close(capture); CoUninitialize(); return 0;
    }
    DWORD task = 0;
    HANDLE mmcss = AvSetMmThreadCharacteristicsW(L"Audio", &task);
    if (!mmcss) fprintf(stderr, "Audio capture MMCSS unavailable: %lu; using normal scheduling.\n", (unsigned long)GetLastError());
    w->start_error = win_capture_start(capture); SetEvent(w->started);
    if (w->start_error < 0) {
        if (mmcss) AvRevertMmThreadCharacteristics(mmcss);
        win_capture_close(capture); CoUninitialize(); return 1;
    }
    while (WaitForSingleObject(w->stop, 0) == WAIT_TIMEOUT) {
        int32_t ready = win_capture_wait(capture, w->stop);
        if (ready <= 0) { if (ready < 0) atomic_store(&w->worker_error, ready); break; }
        // Each audio notification can represent several packets. Drain them
        // before waiting again; no DSP, JSON or file IO runs on this thread.
        while (WaitForSingleObject(w->stop, 0) == WAIT_TIMEOUT) {
            uint64_t write = atomic_load_explicit(&w->write_index, memory_order_relaxed);
            uint64_t read = atomic_load_explicit(&w->read_index, memory_order_acquire);
            // A full application queue is only an overrun when another driver
            // packet exists. Never overwrite its oldest unconsumed slot.
            float *samples = write - read >= w->queue_packets ? w->overflow_scratch :
                w->slots[write % w->queue_packets].samples;
            WinCapturePacket packet;
            error = win_capture_read(capture, samples, w->format.buffer_frames, &packet);
            if (error < 0) { atomic_store(&w->worker_error, error); break; }
            if (!packet.frames) break;
            error = commit_packet(w, write, &packet, samples);
            if (error < 0) break;
            if (w->monitor) {
                GGMonitorClockObservation clock = {
                    .sample_frame = (double)packet.raw_device_frame,
                    .sample_host_seconds = packet.raw_sample_seconds,
                    .callback_host_seconds = packet.available_seconds,
                    .period_frames = packet.frames
                };
                if (!(packet.flags & AUDCLNT_BUFFERFLAGS_TIMESTAMP_ERROR) &&
                    isfinite(packet.raw_sample_seconds) && packet.raw_sample_seconds > 0)
                    clock.flags |= GG_MONITOR_CLOCK_SAMPLE_TIME_VALID;
                if (packet.flags & AUDCLNT_BUFFERFLAGS_DATA_DISCONTINUITY)
                    clock.flags |= GG_MONITOR_CLOCK_DISCONTINUITY;
                // Publish the driver's original clock pair, before consumer
                // timestamp recovery. A bad timestamp never mutes valid PCM.
                gg_monitor_observe_input_clock(w->monitor, &clock);
                gg_monitor_push(w->monitor, samples, packet.frames);
            }
        }
        if (atomic_load(&w->worker_error) < 0) break;
    }
    SetEvent(w->packet_ready);
    if (mmcss) AvRevertMmThreadCharacteristics(mmcss);
    win_capture_close(capture); CoUninitialize(); return 0;
}
WinCaptureWorker *win_capture_worker_open_requested(const wchar_t *endpoint, uint32_t channel, uint32_t requested_frames,
                                          WinCaptureFormat *format, int32_t *error) {
    if (error) *error = E_INVALIDARG;
    if (!endpoint || !format || !error) return NULL;
    WinCaptureWorker *w = calloc(1, sizeof(*w));
    if (!w) { *error = E_OUTOFMEMORY; return NULL; }
    atomic_init(&w->worker_error, 0); atomic_init(&w->read_index, 0); atomic_init(&w->write_index, 0);
    size_t chars = wcslen(endpoint) + 1;
    w->endpoint = malloc(chars * sizeof(wchar_t));
    if (!w->endpoint) { free(w); *error = E_OUTOFMEMORY; return NULL; }
    memcpy(w->endpoint, endpoint, chars * sizeof(wchar_t)); w->channel = channel; w->requested_frames = requested_frames;
    w->opened = CreateEventW(NULL, TRUE, FALSE, NULL); w->start = CreateEventW(NULL, TRUE, FALSE, NULL);
    w->started = CreateEventW(NULL, TRUE, FALSE, NULL); w->stop = CreateEventW(NULL, TRUE, FALSE, NULL);
    w->packet_ready = CreateEventW(NULL, FALSE, FALSE, NULL);
    if (!w->opened || !w->start || !w->started || !w->stop || !w->packet_ready) { *error = HRESULT_FROM_WIN32(GetLastError()); win_capture_worker_close(w); return NULL; }
    w->thread = CreateThread(NULL, 0, producer, w, 0, NULL);
    if (!w->thread) { *error = HRESULT_FROM_WIN32(GetLastError()); win_capture_worker_close(w); return NULL; }
    WaitForSingleObject(w->opened, INFINITE);
    if (w->open_error < 0) { *error = w->open_error; win_capture_worker_close(w); return NULL; }
    win_sample_clock_init(&w->sample_clock, w->format.sample_rate);
    *format = w->format; *error = 0; return w;
}
WinCaptureWorker *win_capture_worker_open(const wchar_t *endpoint, uint32_t channel,
                                          WinCaptureFormat *format, int32_t *error) {
    return win_capture_worker_open_requested(endpoint, channel, 0, format, error);
}
void win_capture_worker_set_monitor(WinCaptureWorker *w, GGMonitor *monitor) {
    if (w && !w->start_requested) w->monitor = monitor;
}
int32_t win_capture_worker_start(WinCaptureWorker *w) {
    if (!w || w->start_requested) return E_INVALIDARG;
    w->start_requested = 1; SetEvent(w->start); WaitForSingleObject(w->started, INFINITE); return w->start_error;
}
#endif
static bool packet_can_anchor(const WinCapturePacket *packet, uint32_t rate) {
    return !(packet->flags & AUDCLNT_BUFFERFLAGS_TIMESTAMP_ERROR) &&
        win_clock_raw_packet_available(rate, packet->frames, packet->raw_sample_seconds, packet->available_seconds);
}
int32_t win_capture_worker_read(WinCaptureWorker *w, float *samples, uint32_t capacity,
                                WinCapturePacket *packet) {
    if (!w || !samples || !packet) return E_INVALIDARG;
    int32_t error = atomic_load(&w->worker_error);
    if (error < 0) return error;
    uint64_t read = atomic_load_explicit(&w->read_index, memory_order_relaxed);
    uint64_t write = atomic_load_explicit(&w->write_index, memory_order_acquire);
    if (read == write) return 0;
    const Slot *slot = &w->slots[read % w->queue_packets];
    if (capacity < slot->packet.frames) return HRESULT_FROM_WIN32(ERROR_INSUFFICIENT_BUFFER);
    const WinCapturePacket *front = &slot->packet;
    const char *failure = NULL;
    uint64_t position = front->device_frame;
    double recovered_first = NAN;
    double recovered_period_limit = INFINITY;
    bool recovered = false;
    bool timestamp_valid = !(front->flags & AUDCLNT_BUFFERFLAGS_TIMESTAMP_ERROR) &&
        isfinite(front->raw_sample_seconds) && front->raw_sample_seconds > 0;
    w->clock_wait_packets = 0;
    if (read && (front->flags & AUDCLNT_BUFFERFLAGS_DATA_DISCONTINUITY)) failure = "driver_data_discontinuity";
    else if (timestamp_valid && w->sample_clock.anchored && position != w->sample_clock.expected_next_frame)
        failure = "device_frame_gap";
    else if (!packet_can_anchor(front, w->format.sample_rate)) {
        // Do not publish an unverified packet or release its queue slot. A
        // later reliable position can validate all intervening received PCM.
        double period = w->sample_clock.anchored ? w->sample_clock.period_seconds : 1.0 / w->format.sample_rate;
        uint64_t preceding = 0;
        bool found = false;
        for (uint64_t index = read; index < write; ++index) {
            const WinCapturePacket *anchor = &w->slots[index % w->queue_packets].packet;
            if ((index != 0) && (anchor->flags & AUDCLNT_BUFFERFLAGS_DATA_DISCONTINUITY)) {
                failure = "driver_data_discontinuity"; break;
            }
            if (packet_can_anchor(anchor, w->format.sample_rate)) {
                if (anchor->device_frame < preceding) { failure = "device_frame_underflow"; break; }
                uint64_t first_position = anchor->device_frame - preceding;
                if (w->sample_clock.anchored && first_position != w->sample_clock.expected_next_frame) {
                    failure = "device_frame_gap_after_timestamp_error"; break;
                }
                double first = w->sample_clock.anchored ? w->sample_clock.next_seconds :
                    anchor->raw_sample_seconds - preceding * period;
                uint64_t offset = 0;
                double period_limit = period;
                for (uint64_t check = read; check <= index; ++check) {
                    const WinCapturePacket *p = &w->slots[check % w->queue_packets].packet;
                    if (!(p->flags & AUDCLNT_BUFFERFLAGS_TIMESTAMP_ERROR) && p->device_frame != first_position + offset) {
                        failure = "device_frame_gap_during_timestamp_recovery"; break;
                    }
                    if (!isfinite(first) || !isfinite(p->available_seconds) || first > p->available_seconds) {
                        failure = "clock_availability_conflict"; break;
                    }
                    // Choose one positive period that satisfies every packet
                    // in this verified batch. Per-packet greedy maxima can
                    // leave the next packet starting after its availability.
                    double last_index = offset + p->frames - 1.0;
                    if (last_index > 0) period_limit = fmin(period_limit, (p->available_seconds - first) / last_index);
                    offset += p->frames;
                }
                if (failure) break;
                WinSampleClock verification = w->sample_clock;
                offset = 0;
                for (uint64_t check = read; check <= index; ++check) {
                    const WinCapturePacket *p = &w->slots[check % w->queue_packets].packet;
                    WinSampleTime verified;
                    if (!win_sample_clock_add_recovered(&verification, first_position + offset,
                            p->frames, first, p->available_seconds, period_limit, &verified)) {
                        failure = verified.failure_reason; break;
                    }
                    offset += p->frames;
                }
                if (failure) break;
                position = first_position; recovered_first = first; recovered_period_limit = period_limit;
                recovered = found = true; break;
            }
            preceding += anchor->frames;
        }
        if (!failure && !found) {
            w->clock_wait_packets = (uint32_t)(write - read);
            if (w->clock_wait_packets > w->max_clock_wait_packets)
                w->max_clock_wait_packets = w->clock_wait_packets;
            if (w->clock_wait_packets < w->queue_packets - 1) return 0;
            failure = "clock_anchor_unavailable";
        }
    }
    *packet = *front;
    packet->device_frame = position;
    packet->timestamp_recovered = recovered;
    packet->clock_failure_reason = NULL;
    // Clock estimation is consumer work, outside the capture producer.
    WinSampleTime time;
    WinSampleClock trial = w->sample_clock;
    int mapped = !failure && (recovered ? win_sample_clock_add_recovered(&trial, packet->device_frame,
        packet->frames, recovered_first, packet->available_seconds, recovered_period_limit, &time) :
        win_sample_clock_add(&trial, packet->device_frame, packet->frames,
        packet->raw_sample_seconds, packet->available_seconds, isfinite(packet->raw_sample_seconds),
        packet->clock_discontinuity, &time));
    if (mapped) {
        w->sample_clock = trial;
        packet->sample_seconds = time.first_seconds;
        packet->sample_period_seconds = time.period_seconds;
        packet->clock_residual_seconds = isfinite(packet->raw_sample_seconds) ? packet->raw_sample_seconds - time.first_seconds : NAN;
        packet->clock_rate_estimated = time.rate_estimated;
        // A time-only flag was back-validated; real data discontinuities above
        // are still errors. Raw driver flags remain untouched.
        packet->clock_discontinuity = 0;
    } else {
        packet->sample_seconds = NAN; packet->clock_discontinuity = 1;
        packet->clock_failure_reason = failure ? failure : time.failure_reason;
    }
    memcpy(samples, slot->samples, (size_t)packet->frames * sizeof(float));
    atomic_store_explicit(&w->read_index, read + 1, memory_order_release);
    return 1;
}
uint32_t win_capture_worker_pending_packet(WinCaptureWorker *w, WinCapturePacket *packet) {
    if (!w) return 0;
    uint64_t read = atomic_load_explicit(&w->read_index, memory_order_relaxed);
    uint64_t write = atomic_load_explicit(&w->write_index, memory_order_acquire);
    uint32_t count = (uint32_t)(write - read);
    if (count && packet) {
        *packet = w->slots[read % w->queue_packets].packet;
        // This is raw queued metadata, not a completed consumer mapping.
        packet->sample_seconds = packet->sample_period_seconds = packet->clock_residual_seconds = NAN;
        packet->clock_rate_estimated = packet->timestamp_recovered = 0;
        packet->clock_failure_reason = "queue_unconsumed";
    }
    return count;
}
void win_capture_worker_queue_stats(WinCaptureWorker *w, WinCaptureQueueStats *stats) {
    if (!stats) return;
    *stats = (WinCaptureQueueStats){0};
    if (!w) return;
    // Called by the sole consumer, so read stays fixed and published slots
    // cannot be reused while this snapshot is summed.
    uint64_t read = atomic_load_explicit(&w->read_index, memory_order_relaxed);
    uint64_t write = atomic_load_explicit(&w->write_index, memory_order_acquire);
    stats->capacity_packets = w->queue_packets;
    stats->queued_packets = (uint32_t)(write - read);
    stats->high_water_packets = atomic_load_explicit(&w->high_water_packets, memory_order_relaxed);
    stats->overflow_frames = atomic_load_explicit(&w->overflow_frames, memory_order_relaxed);
    stats->clock_wait_packets = w->clock_wait_packets;
    stats->max_clock_wait_packets = w->max_clock_wait_packets;
    stats->storage_bytes = w->storage_bytes;
    stats->reserve_seconds = w->queue_packets * (double)w->period_frames / w->format.sample_rate;
    for (uint64_t i = read; i < write; ++i) stats->queued_frames += w->slots[i % w->queue_packets].packet.frames;
}
#ifdef WIN_CAPTURE_WORKER_TESTING
WinCaptureWorker *win_capture_worker_test_open(uint32_t rate, uint32_t packet_capacity) {
    return win_capture_worker_test_open_format(rate, packet_capacity, packet_capacity);
}
WinCaptureWorker *win_capture_worker_test_open_format(uint32_t rate, uint32_t packet_capacity, uint32_t period_frames) {
    WinCaptureWorker *w = calloc(1, sizeof(*w));
    if (!w) return NULL;
    atomic_init(&w->worker_error, 0); atomic_init(&w->read_index, 0); atomic_init(&w->write_index, 0);
    w->format.sample_rate = rate; w->format.buffer_frames = packet_capacity;
    w->format.engine_period_frames = period_frames;
    w->packet_ready = CreateEventW(NULL, FALSE, FALSE, NULL);
    if (!w->packet_ready || allocate_queue(w) < 0) { win_capture_worker_close(w); return NULL; }
    win_sample_clock_init(&w->sample_clock, rate);
    return w;
}
int32_t win_capture_worker_test_push(WinCaptureWorker *w, const WinCapturePacket *packet, const float *samples) {
    if (packet->frames > w->format.buffer_frames) return E_INVALIDARG;
    return commit_packet(w, atomic_load(&w->write_index), packet, samples);
}
void win_capture_worker_test_error(WinCaptureWorker *w, int32_t error) { atomic_store(&w->worker_error, error); }
#endif
void win_capture_worker_close(WinCaptureWorker *w) {
    if (!w) return;
    if (w->stop) SetEvent(w->stop);
    if (w->thread) { WaitForSingleObject(w->thread, INFINITE); CloseHandle(w->thread); }
    if (w->opened) CloseHandle(w->opened); if (w->start) CloseHandle(w->start);
    if (w->started) CloseHandle(w->started); if (w->stop) CloseHandle(w->stop);
    if (w->packet_ready) CloseHandle(w->packet_ready);
    free(w->storage); free(w->slots); free(w->endpoint); free(w);
}
