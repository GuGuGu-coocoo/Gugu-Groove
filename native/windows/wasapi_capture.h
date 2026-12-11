// Windows WASAPI capture. All functions, including close,
// must be called on the same COM-initialized thread. No DSP or IO in read.
#pragma once
#include <stdint.h>
#include <wchar.h>

typedef struct WinCapture WinCapture;
typedef int (*WinCaptureDeviceCallback)(const wchar_t *id, const wchar_t *name, void *context);
typedef struct {
    // Borrowed until the enumeration callback returns. IDs are opaque identities.
    const wchar_t *id, *name;
    // Driver-declared EndpointFormFactor; not proof of the connected instrument.
    int form_factor;       // -1 if not reported.
    int is_default_input;  // Capture/eConsole default: 0/1, or -1 if unavailable.
} WinCaptureDeviceInfo;
typedef int (*WinCaptureDeviceInfoCallback)(const WinCaptureDeviceInfo *device, void *context);
typedef struct {
    uint32_t sample_rate, channels, buffer_frames, bits_per_sample;
    int is_float;
    uint32_t engine_period_frames, default_period_frames, minimum_period_frames, maximum_period_frames, fundamental_period_frames;
    int low_period;
    int32_t low_period_error;
    double stream_latency_ms;
    int exclusive;
} WinCaptureFormat;
typedef struct {
    uint32_t frames, flags;
    uint64_t device_frame, raw_device_frame;
    // First sample in QPC seconds. The direct primitive uses the device stamp;
    // capture_worker maps continuous device frames using an estimated rate.
    // It is not a measured physical input latency. NAN if unanchored.
    double sample_seconds, available_seconds;
    // The first-frame QPC before clock fitting and its fit residual. Spark
    // exclusive capture adjusts the device stamp from end to start of packet.
    double raw_sample_seconds, clock_residual_seconds;
    // Unmodified GetBuffer QPC (NAN on TIMESTAMP_ERROR). Availability is
    // sampled from the host clock immediately after GetBuffer.
    double driver_qpc_seconds;
    double sample_period_seconds;
    int clock_rate_estimated;
    // The PCM and its position were checked against a later reliable packet.
    // Driver position/QPC and flags remain available for diagnostics.
    int timestamp_recovered;
    const char *clock_failure_reason;
    // A new segment never silently joins missing or invalid input. Consumers
    // must clear analysis history (or stop) when this is true after startup.
    int clock_discontinuity;
} WinCapturePacket;

// HRESULT: 0 is success; negative values are failures. Caller owns COM setup.
int32_t win_capture_enumerate(WinCaptureDeviceCallback callback, void *context);
// Reads endpoint properties only; does not initialize or start capture.
int32_t win_capture_enumerate_info(WinCaptureDeviceInfoCallback callback, void *context);
const char *win_capture_input_kind(int form_factor);
// Queries the shared mix format without starting capture; buffer_frames is unknown.
int32_t win_capture_inspect(const wchar_t *endpoint_id, WinCaptureFormat *format);
WinCapture *win_capture_open(const wchar_t *endpoint_id, uint32_t channel,
                             WinCaptureFormat *format, int32_t *error);
// Prepare without starting the device, so analysis buffers can be allocated
// before the producer thread begins filling its bounded queue.
WinCapture *win_capture_open_paused(const wchar_t *endpoint_id, uint32_t channel,
                                    WinCaptureFormat *format, int32_t *error);
WinCapture *win_capture_open_requested(const wchar_t *endpoint_id, uint32_t channel, uint32_t requested_frames,
                                       WinCaptureFormat *format, int32_t *error);
int32_t win_capture_start(WinCapture *capture);
// Producer-thread wait: 1 audio-ready, 0 stop event, negative HRESULT.
// An idle timeout also checks for invalidation because removed devices can
// stop signaling. The opaque stop_event is a Windows event HANDLE owned by caller.
int32_t win_capture_wait(WinCapture *capture, void *stop_event);
// 0 means success (including no pending packet, with frames == 0).
// An insufficient capacity error leaves the packet in WASAPI, unconsumed.
int32_t win_capture_read(WinCapture *capture, float *samples, uint32_t capacity,
                         WinCapturePacket *packet);
void win_capture_close(WinCapture *capture);
double win_capture_host_seconds(void);
