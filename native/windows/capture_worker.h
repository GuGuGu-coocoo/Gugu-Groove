// WASAPI producer and consumer queue. The producer does no DSP, JSON or IO.
#pragma once
#include <stdint.h>
#include <wchar.h>
#include "wasapi_capture.h"
#include "../portable/monitor_runtime.h"
typedef struct WinCaptureWorker WinCaptureWorker;
typedef struct {
    uint32_t capacity_packets, queued_packets, high_water_packets, overflow_frames;
    uint32_t clock_wait_packets, max_clock_wait_packets;
    uint64_t queued_frames, storage_bytes;
    // Reserved capacity at the negotiated period, not an initial playback delay.
    double reserve_seconds;
} WinCaptureQueueStats;

// Opens the device on its producer thread, but does not start capture until
// win_capture_worker_start. This permits analyzer allocation/pre-warming.
WinCaptureWorker *win_capture_worker_open(const wchar_t *endpoint_id, uint32_t channel,
                                          WinCaptureFormat *format, int32_t *error);
WinCaptureWorker *win_capture_worker_open_requested(const wchar_t *endpoint_id, uint32_t channel, uint32_t requested_frames,
                                                   WinCaptureFormat *format, int32_t *error);
// Set before start; runtime outlives the stopped producer.
void win_capture_worker_set_monitor(WinCaptureWorker *worker, GGMonitor *monitor);
int32_t win_capture_worker_start(WinCaptureWorker *worker);
// Wait for a producer notification without consuming PCM. 1 signalled, 0 timeout, negative HRESULT.
int32_t win_capture_worker_wait(WinCaptureWorker *worker, uint32_t timeout_ms);
// 1: copied one packet, 0: empty or waiting for a reliable later timestamp,
// negative: failure. Pending and too-small destinations leave PCM unconsumed.
int32_t win_capture_worker_read(WinCaptureWorker *worker, float *samples, uint32_t capacity,
                                WinCapturePacket *packet);
// Consumer-thread diagnostics only: copies the oldest raw packet metadata and
// returns queued packet count. Does not consume PCM or map timestamps; an empty
// queue leaves packet untouched. Mapped fields are NAN for an unconsumed packet.
uint32_t win_capture_worker_pending_packet(WinCaptureWorker *worker, WinCapturePacket *packet);
// Consumer thread only. Queued frame totals refer to the same immutable snapshot.
void win_capture_worker_queue_stats(WinCaptureWorker *worker, WinCaptureQueueStats *stats);
void win_capture_worker_close(WinCaptureWorker *worker);
#ifdef WIN_CAPTURE_WORKER_TESTING
// Deterministic queue fixtures only; not compiled into the production helper.
WinCaptureWorker *win_capture_worker_test_open(uint32_t rate, uint32_t packet_capacity);
WinCaptureWorker *win_capture_worker_test_open_format(uint32_t rate, uint32_t packet_capacity, uint32_t period_frames);
int32_t win_capture_worker_test_push(WinCaptureWorker *worker, const WinCapturePacket *packet, const float *samples);
void win_capture_worker_test_error(WinCaptureWorker *worker, int32_t error);
#endif
