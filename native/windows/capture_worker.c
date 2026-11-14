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

enum { QUEUE_PACKETS = 64 };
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
    Slot slots[QUEUE_PACKETS];
    float *storage;
    int start_requested;
    WinSampleClock sample_clock;
};
static void publish_packet(WinCaptureWorker *w, uint64_t next) {
    atomic_store_explicit(&w->write_index, next, memory_order_release);
    SetEvent(w->packet_ready);
}

int32_t win_capture_worker_wait(WinCaptureWorker *w, uint32_t timeout_ms) {
    if (!w) return E_INVALIDARG;
    DWORD result = WaitForSingleObject(w->packet_ready, timeout_ms);
    if (result == WAIT_OBJECT_0) return 1;
    if (result == WAIT_TIMEOUT) return 0;
    return HRESULT_FROM_WIN32(GetLastError());
}
static DWORD WINAPI producer(void *context) {
    WinCaptureWorker *w = context;
    HRESULT hr = CoInitializeEx(NULL, COINIT_MULTITHREADED);
    if (FAILED(hr)) { w->open_error = hr; SetEvent(w->opened); return 1; }
    int32_t error = 0;
    WinCapture *capture = win_capture_open_requested(w->endpoint, w->channel, w->requested_frames, &w->format, &error);
    if (!capture) { w->open_error = error; SetEvent(w->opened); CoUninitialize(); return 1; }
    w->storage = calloc((size_t)QUEUE_PACKETS * w->format.buffer_frames, sizeof(float));
    if (!w->storage) { w->open_error = E_OUTOFMEMORY; SetEvent(w->opened); win_capture_close(capture); CoUninitialize(); return 1; }
    for (int i = 0; i < QUEUE_PACKETS; ++i) w->slots[i].samples = w->storage + (size_t)i * w->format.buffer_frames;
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
            if (write - read >= QUEUE_PACKETS) {
                atomic_store(&w->worker_error, HRESULT_FROM_WIN32(ERROR_BUFFER_OVERFLOW)); break;
            }
            Slot *slot = &w->slots[write % QUEUE_PACKETS];
            error = win_capture_read(capture, slot->samples, w->format.buffer_frames, &slot->packet);
            if (error < 0) { atomic_store(&w->worker_error, error); break; }
            if (!slot->packet.frames) break;
            if (w->monitor) {
                const WinCapturePacket *packet = &slot->packet;
                GGMonitorClockObservation clock = {
                    .sample_frame = (double)packet->raw_device_frame,
                    .sample_host_seconds = packet->raw_sample_seconds,
                    .callback_host_seconds = packet->available_seconds,
                    .period_frames = packet->frames
                };
                if (!(packet->flags & AUDCLNT_BUFFERFLAGS_TIMESTAMP_ERROR) &&
                    isfinite(packet->raw_sample_seconds) && packet->raw_sample_seconds > 0)
                    clock.flags |= GG_MONITOR_CLOCK_SAMPLE_TIME_VALID;
                if (packet->flags & AUDCLNT_BUFFERFLAGS_DATA_DISCONTINUITY)
                    clock.flags |= GG_MONITOR_CLOCK_DISCONTINUITY;
                // Publish the driver's original clock pair, before consumer
                // timestamp recovery. A bad timestamp never mutes valid PCM.
                gg_monitor_observe_input_clock(w->monitor, &clock);
                gg_monitor_push(w->monitor, slot->samples, packet->frames);
            }
            publish_packet(w, write + 1);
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
int32_t win_capture_worker_read(WinCaptureWorker *w, float *samples, uint32_t capacity,
                                WinCapturePacket *packet) {
    if (!w || !samples || !packet) return E_INVALIDARG;
    int32_t error = atomic_load(&w->worker_error);
    if (error < 0) return error;
    uint64_t read = atomic_load_explicit(&w->read_index, memory_order_relaxed);
    uint64_t write = atomic_load_explicit(&w->write_index, memory_order_acquire);
    if (read == write) return 0;
    const Slot *slot = &w->slots[read % QUEUE_PACKETS];
    if (capacity < slot->packet.frames) return HRESULT_FROM_WIN32(ERROR_INSUFFICIENT_BUFFER);
    const WinCapturePacket *front = &slot->packet;
    const char *failure = NULL;
    uint64_t position = front->device_frame;
    double recovered_first = NAN;
    double recovered_period_limit = INFINITY;
    bool recovered = false;
    double period = w->sample_clock.anchored ? w->sample_clock.period_seconds : 1.0 / w->format.sample_rate;
    bool timestamp_valid = !(front->flags & AUDCLNT_BUFFERFLAGS_TIMESTAMP_ERROR) &&
        isfinite(front->raw_sample_seconds) && front->raw_sample_seconds > 0;
    if (read && (front->flags & AUDCLNT_BUFFERFLAGS_DATA_DISCONTINUITY)) failure = "driver_data_discontinuity";
    else if (timestamp_valid && w->sample_clock.anchored && position != w->sample_clock.expected_next_frame)
        failure = "device_frame_gap";
    else if (!timestamp_valid || front->raw_sample_seconds + (front->frames - 1.0) * period > front->available_seconds) {
        // Do not publish an unverified packet or release its queue slot. A
        // later reliable position can validate all intervening received PCM.
        uint64_t preceding = 0;
        bool found = false;
        for (uint64_t index = read; index < write; ++index) {
            const WinCapturePacket *anchor = &w->slots[index % QUEUE_PACKETS].packet;
            if ((index != 0) && (anchor->flags & AUDCLNT_BUFFERFLAGS_DATA_DISCONTINUITY)) {
                failure = "driver_data_discontinuity"; break;
            }
            bool valid = !(anchor->flags & AUDCLNT_BUFFERFLAGS_TIMESTAMP_ERROR) &&
                isfinite(anchor->raw_sample_seconds) && anchor->raw_sample_seconds > 0;
            if (valid && anchor->raw_sample_seconds + (anchor->frames - 1.0) * period <= anchor->available_seconds) {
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
                    const WinCapturePacket *p = &w->slots[check % QUEUE_PACKETS].packet;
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
                    const WinCapturePacket *p = &w->slots[check % QUEUE_PACKETS].packet;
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
        if (!failure && !found) return 0;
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
        *packet = w->slots[read % QUEUE_PACKETS].packet;
        // This is raw queued metadata, not a completed consumer mapping.
        packet->sample_seconds = packet->sample_period_seconds = packet->clock_residual_seconds = NAN;
        packet->clock_rate_estimated = packet->timestamp_recovered = 0;
        packet->clock_failure_reason = "queue_unconsumed";
    }
    return count;
}
#ifdef WIN_CAPTURE_WORKER_TESTING
WinCaptureWorker *win_capture_worker_test_open(uint32_t rate, uint32_t packet_capacity) {
    WinCaptureWorker *w = calloc(1, sizeof(*w));
    if (!w) return NULL;
    atomic_init(&w->worker_error, 0); atomic_init(&w->read_index, 0); atomic_init(&w->write_index, 0);
    w->format.sample_rate = rate; w->format.buffer_frames = packet_capacity;
    w->storage = calloc((size_t)QUEUE_PACKETS * packet_capacity, sizeof(float));
    w->packet_ready = CreateEventW(NULL, FALSE, FALSE, NULL);
    if (!w->packet_ready || !w->storage) { win_capture_worker_close(w); return NULL; }
    for (int i = 0; i < QUEUE_PACKETS; ++i) w->slots[i].samples = w->storage + (size_t)i * packet_capacity;
    win_sample_clock_init(&w->sample_clock, rate);
    return w;
}
int32_t win_capture_worker_test_push(WinCaptureWorker *w, const WinCapturePacket *packet, const float *samples) {
    uint64_t read = atomic_load(&w->read_index), write = atomic_load(&w->write_index);
    if (packet->frames > w->format.buffer_frames || write - read >= QUEUE_PACKETS) return E_INVALIDARG;
    Slot *slot = &w->slots[write % QUEUE_PACKETS]; slot->packet = *packet;
    memcpy(slot->samples, samples, (size_t)packet->frames * sizeof(float));
    publish_packet(w, write + 1); return 0;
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
    free(w->storage); free(w->endpoint); free(w);
}
