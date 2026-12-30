// Windows input service. Capture is isolated from consumer-thread analysis,
// control messages and diagnostic recording.
#include <winsock2.h>
#include <windows.h>
#include <timeapi.h>
#include <objbase.h>
#include <audioclient.h>
#include <avrt.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>
#include "control_transport.h"
#include "capture_worker.h"
#include "wasapi_monitor.h"
#include "recording_writer.h"
#include "../portable/streaming_analyzer.h"
#include "../portable/monitor_pcm.h"
#include "../portable/monitor_effects.h"
#include "../portable/causal_pitch_model.h"
#include "../portable/polyphonic_witness.h"

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif
typedef struct Server Server;
typedef struct { Server *server; int lane; } LaneContext;
enum { DEMO_BLOCK_FRAMES = 256 };
typedef struct {
    double last_packet_started;
    double max_packet_start_gap_ms;
    double max_record_block_ms;
    double max_analyze_packet_ms;
    double max_analyze_packet_cpu_ms;
    double max_control_ms;
    double max_maintenance_ms;
} CaptureTiming;
struct Server {
    WinControl *control;
    SOCKET monitor_socket;
    GGEffects *effects;
    GGMonitor *native_monitor;
    WinMonitorOutput *native_output;
    char *effects_json;
    int legacy_effects_stale, native_effects_stale;
    char native_output_name[4096];
    uint32_t native_stream;
    uint32_t monitor_stream;
    double monitor_started;
    int monitor_timer_active;
    StreamingAnalyzer *lanes[2];
    PolyphonicWitness *polyphonic_witness;
    uint16_t polyphonic_witness_port;
    LaneContext contexts[2];
    double rate, start, last_frame;
    uint64_t frames, next_device_frame;
    uint32_t last_packet_frames;
    char session[40];
    int score_point_revision;
    WinCaptureWorker *worker;
    HANDLE capture_consumer_mmcss;
    CaptureTiming capture_timing;
    WinCaptureFormat format;
    float *capture_samples;
    double *sample_times, *available_times;
    double last_sample, sample_period, clock_residual;
    int clock_rate_estimated;
    char device_name[1024], device_uid[4096];
    int channel, analysis_window;
    double requested_rate;
    int requested_buffer;
    WinRecording *recording;
    cJSON *last_recording, *active_config;
    char *wav_path, *events_path;
    wchar_t *path_identity;
    double recording_start, recording_rate, recording_first, recording_last;
    uint64_t recording_frames_accepted;
    int recording_discontinuities;
    bool recording_failure_pending;
    int quit, send_error, simulation, lane_count, chords, tuning, extended;
    bool compact_pitch, input_waveform;
    // The alternate range profile needs seconds of scalar Gram preparation.
    // Build it off the control/consumer thread so capture keeps draining.
    HANDLE prepare_thread;
    volatile LONG prepare_running, prepare_result;
    int pending_modes, pending_chords, pending_tuning, pending_extended;
};
static const char *pitch_names[] = {"C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"};
static double clock_now(void *unused) {
    (void)unused;
    // This clock has multiple callers. Windows fixes the QPC frequency at boot.
    static _Thread_local LARGE_INTEGER frequency;
    LARGE_INTEGER counter;
    if ((!frequency.QuadPart && !QueryPerformanceFrequency(&frequency)) ||
        !frequency.QuadPart || !QueryPerformanceCounter(&counter)) return NAN;
    return (double)counter.QuadPart / frequency.QuadPart;
}
static void num(cJSON *obj, const char *key, double value) { cJSON_AddNumberToObject(obj, key, isfinite(value) ? value : 0); }
static void json_bool(cJSON *obj, const char *key, int value) { cJSON_AddBoolToObject(obj, key, value != 0); }
static void text(cJSON *obj, const char *key, const char *value) { cJSON_AddStringToObject(obj, key, value ? value : ""); }
static void nullable_num(cJSON *obj, const char *key, double value) {
    if (isfinite(value)) cJSON_AddNumberToObject(obj, key, value); else cJSON_AddNullToObject(obj, key);
}
static cJSON *reply(const char *type) { cJSON *o = cJSON_CreateObject(); if (o) text(o, "type", type); return o; }
static cJSON *fail(const char *message) { cJSON *o = reply("error"); if (o) text(o, "message", message); return o; }

static double thread_cpu_ms(void) {
    FILETIME created, exited, kernel, user;
    if (!GetThreadTimes(GetCurrentThread(), &created, &exited, &kernel, &user)) return NAN;
    uint64_t kernel_ticks = (uint64_t)kernel.dwHighDateTime << 32 | kernel.dwLowDateTime;
    uint64_t user_ticks = (uint64_t)user.dwHighDateTime << 32 | user.dwLowDateTime;
    return (kernel_ticks + user_ticks) / 10000.0;
}

static void capture_health_json(cJSON *object, Server *s) {
    if (!s->worker) return;
    cJSON *health = cJSON_AddObjectToObject(object, "capture_health");
    if (!health) return;
    WinCaptureQueueStats stats;
    win_capture_worker_queue_stats(s->worker, &stats);
    num(health, "capacity_packets", stats.capacity_packets);
    num(health, "queued_packets", stats.queued_packets);
    num(health, "queued_frames", (double)stats.queued_frames);
    num(health, "high_water_packets", stats.high_water_packets);
    num(health, "clock_wait_packets", stats.clock_wait_packets);
    num(health, "max_clock_wait_packets", stats.max_clock_wait_packets);
    num(health, "reserve_ms", 1000 * stats.reserve_seconds);
    num(health, "overflow_frames", stats.overflow_frames);
    json_bool(health, "consumer_mmcss_audio", s->capture_consumer_mmcss != NULL);
    const CaptureTiming *timing = &s->capture_timing;
    num(health, "max_packet_start_gap_ms", timing->max_packet_start_gap_ms);
    num(health, "max_record_block_wall_ms", timing->max_record_block_ms);
    num(health, "max_analyze_packet_wall_ms", timing->max_analyze_packet_ms);
    nullable_num(health, "max_analyze_packet_thread_cpu_ms", timing->max_analyze_packet_cpu_ms);
    num(health, "max_control_wall_ms", timing->max_control_ms);
    num(health, "max_maintenance_wall_ms", timing->max_maintenance_ms);
}

static cJSON *capture_start_failure(int32_t error, bool opening) {
    const char *reason = opening ? "capture_open_failed" : "capture_start_failed";
    switch (error) {
        case E_ACCESSDENIED: reason = "input_permission_denied"; break;
        case AUDCLNT_E_DEVICE_IN_USE: reason = "input_device_in_use"; break;
        case AUDCLNT_E_DEVICE_INVALIDATED:
        case AUDCLNT_E_RESOURCES_INVALIDATED:
        case HRESULT_FROM_WIN32(ERROR_DEVICE_NOT_CONNECTED):
        case HRESULT_FROM_WIN32(ERROR_NOT_FOUND): reason = "device_invalidated"; break;
        case AUDCLNT_E_UNSUPPORTED_FORMAT: reason = "input_format_unsupported"; break;
    }
    cJSON *o = fail(opening ? "Unable to open the selected Windows input device." :
                             "Unable to start the selected Windows input device.");
    if (!o) return NULL;
    cJSON *diagnostics = cJSON_AddObjectToObject(o, "diagnostics");
    if (diagnostics) {
        text(diagnostics, "reason", reason);
        num(diagnostics, "hresult", (double)(uint32_t)error);
    }
    return o;
}

// The control poll, synthetic feed and analysis share one thread. A synchronous
// extended-profile build there stops draining the capture queue and drops input.
static DWORD WINAPI prepare_modes_thread(void *context) {
    Server *s = context;
    int ok = 1;
    for (int i = 0; i < s->lane_count; ++i)
        if (!streaming_analyzer_prepare_modes(s->lanes[i])) { ok = 0; break; }
    InterlockedExchange(&s->prepare_result, ok ? 1 : -1);
    InterlockedExchange(&s->prepare_running, 0);
    return 0;
}
static void begin_mode_prepare(Server *s) {
    if (!s->lanes[0] || InterlockedCompareExchange(&s->prepare_running, 0, 0)) return;
    if (s->prepare_thread) {
        if (WaitForSingleObject(s->prepare_thread, 0) != WAIT_OBJECT_0) return;
        CloseHandle(s->prepare_thread); s->prepare_thread = NULL;
    }
    InterlockedExchange(&s->prepare_result, 0);
    InterlockedExchange(&s->prepare_running, 1);
    HANDLE thread = CreateThread(NULL, 0, prepare_modes_thread, s, CREATE_SUSPENDED, NULL);
    if (!thread) {
        InterlockedExchange(&s->prepare_result, -1);
        InterlockedExchange(&s->prepare_running, 0);
        return;
    }
    SetThreadPriority(thread, THREAD_PRIORITY_BELOW_NORMAL);
    s->prepare_thread = thread;
    ResumeThread(thread);
}
static void join_mode_prepare(Server *s) {
    if (!s->prepare_thread) return;
    WaitForSingleObject(s->prepare_thread, INFINITE);
    CloseHandle(s->prepare_thread); s->prepare_thread = NULL;
    InterlockedExchange(&s->prepare_running, 0);
}
static void apply_pending_modes(Server *s) {
    if (!s->pending_modes || !s->lanes[0]) return;
    if (InterlockedCompareExchange(&s->prepare_running, 0, 0)) return;
    LONG result = InterlockedCompareExchange(&s->prepare_result, 0, 0);
    if (!result) return;
    if (s->prepare_thread) {
        if (WaitForSingleObject(s->prepare_thread, 0) != WAIT_OBJECT_0) return;
        CloseHandle(s->prepare_thread); s->prepare_thread = NULL;
    }
    int chords = s->pending_chords, tuning = s->pending_tuning, extended = s->pending_extended;
    int ok = result > 0;
    for (int i = 0; ok && i < s->lane_count; ++i)
        if (!streaming_analyzer_set_modes(s->lanes[i], chords != 0, tuning != 0, extended != 0)) ok = 0;
    s->pending_modes = 0;
    if (!ok) {
        cJSON *event = fail("Unable to switch the guitar range mode.");
        if (event) { win_control_send_event(s->control, event); cJSON_Delete(event); }
        return;
    }
    s->chords = chords; s->tuning = tuning; s->extended = extended;
}
static int modes_prepared(Server *s) {
    return !InterlockedCompareExchange(&s->prepare_running, 0, 0) && s->lanes[0] &&
           streaming_analyzer_modes_ready(s->lanes[0]);
}
static void stop_monitor(Server *s) {
    if (s->native_monitor) gg_monitor_set_active(s->native_monitor, 0, .5f);
    if (s->native_output) { win_monitor_output_close(s->native_output); s->native_output = NULL; }
    s->native_stream = 0; s->native_output_name[0] = 0;
    if (s->monitor_timer_active) {
        timeEndPeriod(1);
        s->monitor_timer_active = 0;
    }
    if (s->monitor_socket != INVALID_SOCKET) closesocket(s->monitor_socket);
    s->monitor_socket = INVALID_SOCKET;
    s->monitor_stream = 0;
}
static cJSON *monitor_reply(uint32_t stream, const char *error) {
    cJSON *o = reply("monitor_updated");
    if (o) {
        json_bool(o, "ok", !error); num(o, "stream_id", stream);
        if (error) text(o, "message", error);
    }
    return o;
}
static cJSON *configure_effects(Server *s, const cJSON *message) {
    char error[256] = {0};
    char *json = cJSON_PrintUnformatted(message);
    // Only the selected monitor consumes this configuration. Preparing a cold
    // 8-bit dictionary twice here can starve the capture queue.
    int native = s->native_monitor && !s->monitor_stream;
    int ok = json && (native ? gg_monitor_configure_json(s->native_monitor, json, error, sizeof(error))
                             : gg_effects_configure_json(s->effects, json, error, sizeof(error)));
    if (ok) {
        cJSON_free(s->effects_json);
        s->effects_json = json;
        s->legacy_effects_stale = native;
        s->native_effects_stale = !native && s->native_monitor != NULL;
    } else {
        cJSON_free(json);
    }
    cJSON *out = reply("effects_updated");
    json_bool(out, "ok", ok);
    if (!ok) text(out, "message", error[0] ? error : "Unable to configure effects.");
    return out;
}
static cJSON *native_monitor_reply(Server *s, uint32_t stream, const char *error) {
    cJSON *o = monitor_reply(stream, error);
    if (!o) return NULL;
    text(o, "backend", "native"); num(o, "sample_rate", s->rate);
    num(o, "buffer_frames", s->format.engine_period_frames);
    num(o, "input_buffer_capacity_frames", s->format.buffer_frames);
    json_bool(o, "input_exclusive", s->format.exclusive);
    json_bool(o, "input_low_period", s->format.low_period);
    num(o, "input_low_period_error", s->format.low_period_error);
    num(o, "input_stream_latency_ms", s->format.stream_latency_ms);
    if (s->native_output) {
        WinMonitorOutputInfo info = win_monitor_output_info(s->native_output);
        num(o, "output_sample_rate", info.sample_rate); num(o, "output_buffer_frames", info.period_frames);
        num(o, "output_buffer_capacity_frames", info.buffer_frames); num(o, "output_padding_frames", info.padding_frames);
        json_bool(o, "output_low_period", info.low_period); num(o, "output_low_period_error", info.low_period_error);
        num(o, "output_stream_latency_ms", info.stream_latency_ms);
        num(o, "output_default_period_frames", info.default_period_frames);
        num(o, "output_minimum_period_frames", info.minimum_period_frames);
        num(o, "output_maximum_period_frames", info.maximum_period_frames);
        num(o, "output_fundamental_period_frames", info.fundamental_period_frames);
    }
    if (s->native_monitor) {
        GGMonitorStats stats = gg_monitor_stats(s->native_monitor);
        num(o, "input_frames", stats.input_frames); num(o, "output_frames", stats.output_frames);
        num(o, "dropped_input_frames", stats.dropped_input_frames); num(o, "dropped_output_frames", stats.dropped_output_frames);
        num(o, "underrun_frames", stats.underrun_frames); num(o, "input_queue_frames", stats.input_queue_frames);
        num(o, "output_queue_frames", stats.output_queue_frames); num(o, "max_process_ms", stats.max_process_ms);
        num(o, "processed_frames", stats.processed_frames); json_bool(o, "active", stats.active);
        json_bool(o, "realtime_scheduling", stats.realtime_scheduling);
        num(o, "input_rate", stats.input_rate); num(o, "output_rate", stats.output_rate);
        num(o, "correction_ppm", stats.correction_ppm);
        num(o, "requested_frames", stats.requested_frames); num(o, "startup_silent_frames", stats.startup_silent_frames);
        num(o, "input_effective_rate", stats.input_effective_rate); num(o, "output_effective_rate", stats.output_effective_rate);
        num(o, "clock_uncertainty_ppm", stats.clock_uncertainty_ppm); json_bool(o, "clock_ready", stats.clock_ready);
        num(o, "reserve_frames", stats.reserve_frames); num(o, "max_ready_delay_ms", stats.max_ready_delay_ms);
        num(o, "resampling_filter_delay_ms", stats.resampling_filter_delay_ms);
    }
    return o;
}
static cJSON *configure_native_monitor(Server *s, const cJSON *message) {
    const cJSON *enabled = cJSON_GetObjectItemCaseSensitive(message, "enabled");
    const cJSON *volume = cJSON_GetObjectItemCaseSensitive(message, "volume");
    const cJSON *master = cJSON_GetObjectItemCaseSensitive(message, "master_volume");
    const cJSON *name = cJSON_GetObjectItemCaseSensitive(message, "output_device");
    const cJSON *stream = cJSON_GetObjectItemCaseSensitive(message, "stream_id");
    uint32_t requested_stream = cJSON_IsTrue(enabled) && cJSON_IsNumber(stream) &&
        stream->valuedouble == stream->valueint && stream->valueint > 0 ? (uint32_t)stream->valueint : 0;
    if (!cJSON_IsBool(enabled) || !cJSON_IsNumber(volume) || !isfinite(volume->valuedouble) ||
        volume->valuedouble < 0 || volume->valuedouble > 1 || !cJSON_IsString(name) ||
        (master && (!cJSON_IsNumber(master) || !isfinite(master->valuedouble) ||
                    master->valuedouble < 0 || master->valuedouble > 1)) ||
        strlen(name->valuestring) >= sizeof(s->native_output_name) ||
        (cJSON_IsTrue(enabled) && (!cJSON_IsNumber(stream) || stream->valuedouble != stream->valueint || stream->valueint <= 0)))
        return native_monitor_reply(s, requested_stream, "Invalid native monitor configuration.");
    if (!s->native_monitor) return native_monitor_reply(s, requested_stream, cJSON_IsTrue(enabled) ? (s->lanes[0] ? "Native monitoring is unavailable for this input configuration." : "No active input for monitoring.") : NULL);
    float gain = gg_monitor_gain_for_level((float)volume->valuedouble);
    if (!cJSON_IsTrue(enabled)) {
        gg_monitor_set_active(s->native_monitor, 0, gain); s->native_stream = 0;
        return native_monitor_reply(s, 0, NULL);
    }
    // A new route identity is a new listening interval even on a warm device.
    // Same-route gain updates keep DSP history; a replacement flushes it.
    if (s->native_stream && s->native_stream != requested_stream)
        gg_monitor_set_active(s->native_monitor, 0, gain);
    if (s->native_effects_stale) {
        char error[256];
        if (!gg_monitor_configure_json(s->native_monitor, s->effects_json, error, sizeof(error)))
            return native_monitor_reply(s, requested_stream, error);
        s->native_effects_stale = 0;
    }
    if (s->monitor_socket != INVALID_SOCKET || (s->native_output && strcmp(s->native_output_name, name->valuestring))) stop_monitor(s);
    if (s->native_output && win_monitor_output_info(s->native_output).error < 0) stop_monitor(s);
    if (!s->native_output) {
        int32_t error = 0;
        s->native_output = win_monitor_output_open(s->native_monitor, name->valuestring,
            s->requested_buffer > 0 ? (uint32_t)s->requested_buffer : 128, &error);
        if (!s->native_output) {
            char text[128]; snprintf(text, sizeof(text), "Unable to open native monitor output (0x%08lx).", (unsigned long)(uint32_t)error);
            return native_monitor_reply(s, (uint32_t)stream->valueint, text);
        }
        strcpy(s->native_output_name, name->valuestring);
    }
    s->native_stream = (uint32_t)stream->valueint;
    gg_monitor_set_master_volume(s->native_monitor, master ? (float)master->valuedouble : 1.f);
    gg_monitor_set_active(s->native_monitor, 1, gain);
    return native_monitor_reply(s, s->native_stream, NULL);
}
static cJSON *configure_monitor(Server *s, const cJSON *message) {
    const cJSON *backend = cJSON_GetObjectItemCaseSensitive(message, "backend");
    if (cJSON_IsString(backend) && !strcmp(backend->valuestring, "native")) return configure_native_monitor(s, message);
    const cJSON *port = cJSON_GetObjectItemCaseSensitive(message, "port");
    const cJSON *stream = cJSON_GetObjectItemCaseSensitive(message, "stream_id");
    if (!cJSON_IsNumber(port) || port->valuedouble != port->valueint || port->valueint < 0 || port->valueint > 65535 ||
        (port->valueint && (!cJSON_IsNumber(stream) || stream->valuedouble != stream->valueint || stream->valueint <= 0)))
        return monitor_reply(0, "Invalid monitor endpoint.");
    stop_monitor(s);
    if (!port->valueint) return monitor_reply(0, NULL);
    if (!s->lanes[0]) return monitor_reply(stream->valueint, "No active input for monitoring.");
    struct sockaddr_in dest = {0}; dest.sin_family = AF_INET;
    dest.sin_port = htons((uint16_t)port->valueint); dest.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    s->monitor_socket = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
    u_long nonblocking = 1;
    if (s->monitor_socket == INVALID_SOCKET ||
        connect(s->monitor_socket, (const struct sockaddr *)&dest, sizeof(dest)) == SOCKET_ERROR ||
        ioctlsocket(s->monitor_socket, FIONBIO, &nonblocking) == SOCKET_ERROR) {
        stop_monitor(s);
        return monitor_reply(stream->valueint, "Unable to open the local monitor output.");
    }
    if (s->legacy_effects_stale) {
        char error[256];
        if (!gg_effects_configure_json(s->effects, s->effects_json, error, sizeof(error))) {
            stop_monitor(s);
            return monitor_reply(stream->valueint, error);
        }
        s->legacy_effects_stale = 0;
    }
    if (!gg_effects_prepare(s->effects, s->rate)) {
        stop_monitor(s);
        return monitor_reply(stream->valueint, "Unable to prepare monitor effects.");
    }
    s->monitor_stream = (uint32_t)stream->valueint;
    // Sleep(1) in the control/consumer loop otherwise batches real-time PCM
    // to the default Windows timer period. Only request this while monitoring.
    s->monitor_timer_active = timeBeginPeriod(1) == TIMERR_NOERROR;
    s->monitor_started = clock_now(NULL);
    cJSON *o = monitor_reply(s->monitor_stream, NULL);
    if (o) {
        num(o, "sample_rate", s->rate);
        // WASAPI's endpoint buffer can span multiple delivery periods.
        uint32_t frames = s->simulation ? DEMO_BLOCK_FRAMES : s->last_packet_frames;
        if (frames) num(o, "buffer_frames", frames);
    }
    return o;
}
// Runs on the consumer thread. Monitor backpressure never blocks capture or analysis.
static void monitor_block(Server *s, const float *samples, const double *times,
                          uint32_t frames, uint64_t first, double available) {
    if (!s->monitor_stream) return;
    // Input may already be running on a silent page when the route opens.
    uint32_t offset = 0;
    while (offset < frames && times[offset] < s->monitor_started) ++offset;
    uint8_t packet[GG_MONITOR_MAX_PACKET];
    float processed[GG_MONITOR_MAX_FRAMES];
    while (offset < frames) {
        uint32_t count = frames - offset;
        if (count > GG_MONITOR_MAX_FRAMES) count = GG_MONITOR_MAX_FRAMES;
        gg_effects_process(s->effects, samples + offset, processed, count);
        int bytes = (int)gg_monitor_encode(packet, s->monitor_stream, (uint32_t)s->rate, first + offset,
                                           available, processed, count);
        if (send(s->monitor_socket, (const char *)packet, bytes, 0) == SOCKET_ERROR) {
            int error = WSAGetLastError();
            if (error == WSAEWOULDBLOCK || error == WSAENOBUFS) return;
            cJSON *event = monitor_reply(s->monitor_stream, "The local monitor output stopped.");
            stop_monitor(s);
            if (event) { win_control_send_event(s->control, event); cJSON_Delete(event); }
            return;
        }
        offset += count;
    }
}
static void finish_recording(Server *s, const char *reason, int32_t failure, int notify);
static cJSON *lane_json(Server *s, int lane);
static void defer_recording_failure(Server *s, int32_t failure) {
    if (!s->recording || s->recording_failure_pending) return;
    s->recording_failure_pending = true;
    win_recording_request_finish(s->recording, failure);
}

static int32_t recording_event(Server *s, const cJSON *event) {
    if (!s->events_path || s->recording_failure_pending) return 0;
    char *json = cJSON_PrintUnformatted(event);
    if (!json) return E_OUTOFMEMORY;
    size_t length = strlen(json);
    int32_t result = length > UINT32_MAX ? E_OUTOFMEMORY : win_recording_event(s->recording, json, (uint32_t)length);
    cJSON_free(json); return result;
}
static void send_lane_event(LaneContext *lane, const cJSON *event) {
    Server *s = lane->server;
    bool save = lane->lane == 0 && s->events_path && !s->recording_failure_pending;
    WinEventBody body;
    if (win_control_send_with_body(s->control, event, save ? &body : NULL)) s->send_error = 1;
    if (save) {
        // Enqueue copies this borrowed transport body before it can be reused.
        // Oversized transport payloads still follow the original sidecar path.
        int32_t error = body.json ? win_recording_event(s->recording, body.json, body.length) : recording_event(s, event);
        if (error) defer_recording_failure(s, error);
    }
}
static cJSON *recording_status(Server *s, int finalized) {
    cJSON *o = reply("recording"); if (!o) return NULL;
    json_bool(o, "active", !finalized); json_bool(o, "finalized", finalized);
    text(o, "wav_path", s->wav_path);
    if (s->events_path) text(o, "events_path", s->events_path);
    else json_bool(o, "audio_only", 1);
    num(o, "sample_rate", s->recording_rate); num(o, "channels", 1);
    uint64_t frames = win_recording_frames(s->recording);
    num(o, "frames", (double)frames); num(o, "duration_seconds", frames / s->recording_rate);
    num(o, "started_host_seconds", s->recording_start); num(o, "discontinuities", s->recording_discontinuities);
    text(o, "session_id", s->session); json_bool(o, "simulation", s->simulation);
    return o;
}
static void recording_paths_clear(Server *s) {
    free(s->wav_path); free(s->events_path); free(s->path_identity);
    s->wav_path = s->events_path = NULL; s->path_identity = NULL;
}
static void finish_recording(Server *s, const char *reason, int32_t failure, int notify) {
    if (!s->recording) return;
    int32_t result = win_recording_finish_audio(s->recording); if (!failure) failure = result;
    if (failure == HRESULT_FROM_WIN32(ERROR_BUFFER_OVERFLOW)) reason = "recording_queue_overflow";
    else if (s->recording_failure_pending) reason = "write_error";
    cJSON *status = recording_status(s, 1);
    if (status) {
        json_bool(status, "ok", !failure);
        if (failure) { char error[96]; snprintf(error, sizeof(error), "Unable to complete recording (0x%08lx).", (unsigned long)(uint32_t)failure); text(status, "error", error); }
        text(status, "reason", reason); num(status, "ended_host_seconds", clock_now(NULL));
        uint64_t frames = win_recording_frames(s->recording);
        nullable_num(status, "first_sample_host_seconds", frames ? s->recording_first : NAN);
        nullable_num(status, "last_sample_host_seconds", frames == s->recording_frames_accepted ? s->recording_last : NAN);
        if (s->events_path && !s->recording_failure_pending) {
            if (s->lanes[0]) cJSON_AddItemToObject(status, "diagnostics", lane_json(s, 0));
            cJSON *end = cJSON_Duplicate(status, 1);
            if (end) {
                cJSON_ReplaceItemInObjectCaseSensitive(end, "type", cJSON_CreateString("recording_end"));
                int32_t result = recording_event(s, end); if (!failure) failure = result;
                cJSON_Delete(end);
            } else if (!failure) failure = E_OUTOFMEMORY;
        }
    } else if (!failure) failure = E_OUTOFMEMORY;
    result = win_recording_finish(s->recording); if (!failure) failure = result;
    win_recording_destroy(s->recording); s->recording = NULL;
    s->recording_failure_pending = false;
    if (status) {
        cJSON_ReplaceItemInObjectCaseSensitive(status, "ok", cJSON_CreateBool(!failure));
        if (failure && !cJSON_GetObjectItemCaseSensitive(status, "error")) { char error[96]; snprintf(error, sizeof(error), "Unable to complete recording (0x%08lx).", (unsigned long)(uint32_t)failure); text(status, "error", error); }
        cJSON_Delete(s->last_recording); s->last_recording = status;
        if (notify && win_control_send_event(s->control, status)) s->send_error = 1;
    }
    recording_paths_clear(s);
}
static void poll_recording(Server *s) {
    if (!s->recording) return;
    if (!s->recording_failure_pending) {
        int32_t failure = win_recording_error(s->recording);
        if (failure) defer_recording_failure(s, failure);
    }
    if (s->recording_failure_pending && win_recording_is_finished(s->recording)) {
        finish_recording(s, "write_error", 0, 1);
    }
}

static void record_block(Server *s, const float *samples, const double *times, const double *available, uint32_t frames, const WinCapturePacket *packet) {
    if (!s->recording || s->recording_failure_pending || !frames) return;
    uint64_t offset = win_recording_frames(s->recording);
    int32_t error = win_recording_append(s->recording, samples, frames);
    if (error) { defer_recording_failure(s, error); return; }
    s->recording_frames_accepted = offset + frames;
    double gap = isfinite(s->recording_last) ? times[0] - s->recording_last - 1 / s->recording_rate : 0;
    if (fabs(gap) > .001) ++s->recording_discontinuities;
    if (!isfinite(s->recording_first)) s->recording_first = times[0];
    s->recording_last = times[frames - 1];
    if (!s->events_path) return;
    cJSON *event = reply("audio_block");
    if (!event) { defer_recording_failure(s, E_OUTOFMEMORY); return; }
    num(event, "frame_offset", (double)offset); num(event, "frame_count", frames);
    nullable_num(event, "sample_host_start", times[0]); nullable_num(event, "sample_host_end", times[frames - 1]);
    nullable_num(event, "available_host_start", available[0]); nullable_num(event, "available_host_end", available[frames - 1]);
    num(event, "gap_seconds", gap);
    if (packet) {
        num(event, "device_frame", (double)packet->device_frame); num(event, "capture_flags", packet->flags);
        num(event, "raw_device_frame", (double)packet->raw_device_frame);
        json_bool(event, "timestamp_recovered", packet->timestamp_recovered);
        nullable_num(event, "raw_qpc_sample_host_seconds", packet->driver_qpc_seconds);
        if (s->format.exclusive) nullable_num(event, "capture_first_frame_qpc_seconds", packet->raw_sample_seconds);
        nullable_num(event, "raw_qpc_residual_seconds", packet->clock_residual_seconds);
        json_bool(event, "clock_discontinuity", packet->clock_discontinuity);
        num(event, "sample_period_seconds", packet->sample_period_seconds);
        num(event, "sample_time_scale", packet->sample_period_seconds * s->rate);
        json_bool(event, "clock_rate_estimated", packet->clock_rate_estimated);
        text(event, "sample_time_method", "device_frame_qpc_continuous_estimate");
    }
    error = recording_event(s, event); cJSON_Delete(event);
    if (error) defer_recording_failure(s, error);
}
static void note_name(int midi, char out[20]) {
    if (midi < 0 || midi > 127) { strcpy(out, "—"); return; }
    snprintf(out, 20, "%s%d", pitch_names[midi % 12], midi / 12 - 1);
}
static cJSON *gate_json(const PortableNoiseGate *g) {
    cJSON *o = cJSON_CreateObject(); if (!o) return NULL;
    json_bool(o, "automatic", g->automatic); json_bool(o, "calibrating", g->calibrating);
    json_bool(o, "noise_floor_measured", g->calibrated); json_bool(o, "gate_open", g->is_open);
    num(o, "calibration_id", (double)g->calibration_id);
    num(o, "manual_db", g->manual_db); num(o, "effective_db", portable_gate_effective_db(g));
    num(o, "noise_floor_db", g->floor_db); num(o, "margin_db", g->margin_db);
    num(o, "close_db", portable_gate_closing_db(g)); num(o, "hold_ms", 120);
    num(o, "calibration_remaining_s", g->calibrating ? fmax(0, 2 - g->elapsed) : 0);
    return o;
}
static cJSON *chord_json(int enabled, const StreamingChord *chord) {
    cJSON *o = cJSON_CreateObject(); if (!o) return NULL;
    const char *quality = probe_chord_quality_name(chord->quality);
    int named = enabled && chord->root >= 0 && chord->root < 12 && quality;
    char name[32];
    if (named) snprintf(name, sizeof(name), "%s%s", pitch_names[chord->root], quality);
    text(o, "name", !enabled ? "已关闭" : named ? name : "—");
    if (enabled) {
        num(o, "score", chord->score); num(o, "margin", chord->margin);
        json_bool(o, "ambiguous", named && chord->margin < 0.01);
    }
    cJSON *chroma = cJSON_AddArrayToObject(o, "chroma");
    if (!chroma) { cJSON_Delete(o); return NULL; }
    for (int i = 0; i < 12; ++i) cJSON_AddItemToArray(chroma, cJSON_CreateNumber(enabled ? chord->chroma[i] : 0));
    if (named) {
        cJSON *alternatives = cJSON_AddArrayToObject(o, "alternatives");
        if (!alternatives) { cJSON_Delete(o); return NULL; }
        ProbeChordAlternatives remaining = chord->alternatives;
        int root;
        const char *suffix;
        while ((suffix = probe_chord_take_alternative(&remaining, &root))) {
            snprintf(name, sizeof(name), "%s%s", pitch_names[root], suffix);
            cJSON_AddItemToArray(alternatives, cJSON_CreateString(name));
        }
        num(o, "window_ms", chord->window_ms); num(o, "dsp_ms", chord->dsp_ms);
        json_bool(o, "experimental", 1); text(o, "method", "separated_pitch_classes");
    }
    return o;
}
static cJSON *attack_evidence_json(const StreamingAttackEvidence *voices, int count) {
    cJSON *array = cJSON_CreateArray();
    if (!array) return NULL;
    for (int i = 0; i < count && i < PROBE_POLY_CANDIDATES; ++i) {
        const StreamingAttackEvidence *v = &voices[i];
        cJSON *item = cJSON_CreateObject();
        if (!item) { cJSON_Delete(array); return NULL; }
        num(item, "midi", v->midi); num(item, "onset_id", v->onset_id);
        num(item, "level_db", v->level_db); num(item, "amplitude", v->amplitude);
        num(item, "peak_level_db", v->peak_level_db); num(item, "peak_amplitude", v->peak_amplitude);
        num(item, "relative_energy", v->relative_energy); num(item, "confidence", v->confidence);
        num(item, "harmonic_support", v->harmonic_support); num(item, "flags", v->flags);
        num(item, "growth_hops", v->growth_hops);
        num(item, "spectral_support_hops", v->spectral_support_hops);
        json_bool(item, "fundamental_growth", v->fundamental_growth);
        json_bool(item, "actual_partial_support", v->actual_partial_support);
        json_bool(item, "spectral_peak", v->spectral_peak);
        text(item, "source", v->actual_partial_support ? "actual_partial" : "sparse_template");
        num(item, "first_observed_host_seconds", v->first_observed_host_seconds);
        num(item, "last_observed_host_seconds", v->last_observed_host_seconds);
        num(item, "window_ms", v->window_ms); num(item, "support_ms", v->support_ms);
        cJSON_AddItemToArray(array, item);
    }
    return array;
}
static cJSON *pitch_json(const StreamingPitch *p, const char *session, bool include_logits) {
    cJSON *o = cJSON_CreateObject(); if (!o) return NULL;
    char name[20]; note_name(p->midi, name); text(o, "note", name);
    text(o, "session_id", session);
    num(o, "frequency", p->frequency); num(o, "midi", p->midi); num(o, "cents", p->cents);
    num(o, "raw_frequency", p->raw_frequency); num(o, "raw_midi", p->raw_midi); num(o, "raw_cents", p->raw_cents);
    num(o, "motion_prediction_cents", p->motion_prediction_cents);
    if (p->slide_pair_end_frame && !p->attack_revision_only) {
        cJSON *pair = cJSON_AddObjectToObject(o, "ridge_pair");
        if (!pair) { cJSON_Delete(o); return NULL; }
        cJSON_AddItemToObject(pair, "midi", cJSON_CreateDoubleArray(p->slide_pair.midi, 2));
        cJSON_AddItemToObject(pair, "support", cJSON_CreateIntArray(p->slide_pair.support, 2));
        num(pair, "rival", p->slide_pair.rival);
        num(pair, "rival_midi", p->slide_pair.rival_midi);
        num(pair, "phase", p->slide_pair.phase);
        num(pair, "phase_voice", p->slide_pair.phase_voice);
        num(pair, "window_ms", p->slide_pair_window_ms);
        num(pair, "end_frame", (double)p->slide_pair_end_frame);
    }
    text(o, "pitch_estimation_method", p->pitch_estimation_method ? p->pitch_estimation_method : "none");
    cJSON *lead = cJSON_AddObjectToObject(o, "lead_observation");
    if (!lead) { cJSON_Delete(o); return NULL; }
    text(lead, "source", p->lead_observation.source ? p->lead_observation.source : "none");
    num(lead, "frequency", p->lead_observation.frequency);
    num(lead, "observed_host_seconds", p->lead_observation.observed_host_seconds);
    num(lead, "window_ms", p->lead_observation.window_ms);
    num(lead, "source_end_frame", (double)p->lead_observation.source_end_frame);
    num(o, "clarity", p->clarity); num(o, "rms_db", p->rms_db); num(o, "peak", p->peak);
    num(o, "periodic_recovery_dsp_ms", p->periodic_recovery_dsp_ms); text(o, "onset_method", p->onset_method);
    num(o, "dsp_ms", p->dsp_ms); num(o, "window_ms", p->window_ms); num(o, "hop_ms", p->hop_ms);
    num(o, "analysis_age_ms", p->analysis_age_ms); num(o, "sample_host_seconds", p->sample_host_seconds);
    num(o, "available_host_seconds", p->available_host_seconds); num(o, "pitch_after_onset_ms", p->pitch_after_onset_ms);
    num(o, "onset_id", p->onset_id); num(o, "recognition_latency_ms", p->recognition_latency_ms);
    num(o, "sample_to_recognition_ms", p->sample_to_recognition_ms); num(o, "recognition_host_seconds", p->recognition_host_seconds);
    num(o, "first_recognition_host_seconds", p->first_recognition_host_seconds); num(o, "recognition_revision", p->recognition_revision);
    num(o, "decision_host_seconds", p->decision_host_seconds); num(o, "onset_host_seconds", p->onset_host_seconds);
    num(o, "onset_available_host_seconds", p->onset_available_host_seconds); num(o, "discontinuities", p->discontinuities);
    num(o, "recognition_count", p->recognition_count);
    nullable_num(o, "recognition_median_ms", p->recognition_count ? p->recognition_median_ms : NAN);
    nullable_num(o, "recognition_p95_ms", p->recognition_count ? p->recognition_p95_ms : NAN);
    num(o, "polyphonic_dsp_ms", p->polyphonic_dsp_ms); num(o, "fast_polyphonic_dsp_ms", p->fast_polyphonic_dsp_ms);
    num(o, "polyphonic_window_ms", 4096.0 * p->hop_ms / 256);
    num(o, "poly_midi_min", p->poly_midi_min); num(o, "poly_candidate_count", p->poly_candidate_count);
    json_bool(o, "clipping", p->clipping); json_bool(o, "pitch_stable", p->pitch_stable);
    json_bool(o, "recognition_final", p->recognition_final); json_bool(o, "recognition_measured", p->recognition_measured);
    json_bool(o, "attack_revision_only", p->attack_revision_only);
    json_bool(o, "polyphonic_attack_measured", p->polyphonic_attack_measured); json_bool(o, "timestamp_valid", p->timestamp_valid);
    json_bool(o, "extended_guitar", p->extended_guitar); text(o, "pitch_rejection", p->pitch_rejection);
    text(o, "analysis_profile", p->analysis_profile ? p->analysis_profile : "balanced");
    json_bool(o, "onset_evidence_complete", p->onset_evidence_complete);
    num(o, "onset_evidence_observed_until_host_seconds", p->onset_evidence_observed_until_host_seconds);
    cJSON *evidence = attack_evidence_json(p->onset_evidence, p->onset_evidence_count);
    cJSON *candidates = attack_evidence_json(p->onset_candidates, p->onset_candidate_count);
    if (!evidence || !candidates) { cJSON_Delete(evidence); cJSON_Delete(candidates); cJSON_Delete(o); return NULL; }
    cJSON_AddItemToObject(o, "onset_evidence", evidence);
    cJSON_AddItemToObject(o, "onset_candidates", candidates);
    cJSON *model = cJSON_AddObjectToObject(o, "causal_model");
    if (!model) { cJSON_Delete(o); return NULL; }
    text(model, "version", causal_pitch_model_version());
#ifdef GUGU_INTEGRATED
    num(model, "label_offset_ms", 0.0);
#else
    num(model, "label_offset_ms", 10.0);
#endif
    json_bool(model, "available", p->model_available);
    num(model, "rows", (double)p->causal_model.rows);
    num(model, "source_end_frame", p->causal_model.source_end_frame);
    num(model, "source_last_frame", (double)p->causal_model.source_last_frame);
    num(model, "source_end_host_seconds", p->model_source_host_seconds);
    num(model, "row_age_ms", p->model_row_age_ms);
    json_bool(model, "silent", p->causal_model.silent);
    cJSON *present = cJSON_AddArrayToObject(model, "present_midis");
    cJSON *logits = include_logits ? cJSON_AddArrayToObject(model, "logits") : NULL;
    cJSON *rejected = cJSON_AddArrayToObject(model, "rejected_harmonic_midis");
    if (!present || (include_logits && !logits) || !rejected) { cJSON_Delete(o); return NULL; }
    for (int i = 0; i < p->model_rejected_count && i < PROBE_POLY_NOTES; ++i)
        cJSON_AddItemToArray(rejected, cJSON_CreateNumber(p->model_rejected_midis[i]));
    if (p->model_available) for (int note = 0; note < 88; ++note) {
        if (logits) cJSON_AddItemToArray(logits, cJSON_CreateNumber(p->causal_model.logits[note]));
        if (!p->causal_model.silent && p->causal_model.logits[note] >= 0)
            cJSON_AddItemToArray(present, cJSON_CreateNumber(note + 21));
    }
    cJSON *refinement = cJSON_AddObjectToObject(model, "refinement");
    if (!refinement) { cJSON_Delete(o); return NULL; }
    json_bool(refinement, "applied", p->model_refinement.applied);
    json_bool(refinement, "coverage_used", p->model_refinement.coverage_used);
    text(refinement, "coverage_method", p->model_refinement.coverage >= 0 ? "actual_partial_nnls_v1" : "none");
    num(refinement, "raw_fit", p->model_refinement.raw_fit);
    num(refinement, "fit", p->model_refinement.fit);
    num(refinement, "raw_coverage", p->model_refinement.raw_coverage);
    num(refinement, "coverage", p->model_refinement.coverage);
    num(refinement, "source_host_seconds", p->model_refinement.source_host_seconds);
    num(refinement, "window_ms", p->model_refinement.window_ms);
    num(refinement, "veto_midi", p->model_refinement.veto_midi);
    cJSON *prior = cJSON_AddArrayToObject(refinement, "prior_midis");
    if (!prior) { cJSON_Delete(o); return NULL; }
    for (int i = 0; i < p->model_refinement.prior_count && i < PROBE_POLY_NOTES; ++i)
        cJSON_AddItemToArray(prior, cJSON_CreateNumber(p->model_refinement.prior_midis[i]));
    cJSON *technique = cJSON_AddObjectToObject(o, "technique");
    if (!technique) { cJSON_Delete(o); return NULL; }
    text(technique, "label", technique_detector_label(p->technique.label));
    text(technique, "model", TECHNIQUE_DETECTOR_MODEL_VERSION);
    json_bool(technique, "experimental", 1); json_bool(technique, "score_eligible", 0);
    num(technique, "onset_id", (double)p->technique.onset_id);
    num(technique, "confidence", p->technique.confidence); num(technique, "observed_ms", p->technique.observed_ms);
    num(technique, "decay_db", p->technique.decay_db); num(technique, "periodicity", p->technique.periodicity);
    num(technique, "abrupt_drop_db", p->technique.abrupt_drop_db); num(technique, "revision", p->technique.revision);
    json_bool(technique, "final", p->technique.final);
    cJSON_AddItemToObject(o, "noise_gate", gate_json(&p->gate));
    cJSON *chord = chord_json(p->chords_enabled, &p->chord);
    if (!chord) { cJSON_Delete(o); return NULL; }
    cJSON_AddItemToObject(o, "chord", chord);
    cJSON *notes = cJSON_AddArrayToObject(o, "notes"), *active = cJSON_AddArrayToObject(o, "active_midis"), *onsets = cJSON_AddArrayToObject(o, "onset_notes");
    if (!notes || !active || !onsets) { cJSON_Delete(o); return NULL; }
    for (int i = 0; i < p->note_count && i < PROBE_POLY_NOTES; ++i) {
        const StreamingVoice *v = &p->notes[i]; cJSON *voice = cJSON_CreateObject(); if (!voice) { cJSON_Delete(o); return NULL; }
        note_name(v->note.midi, name); text(voice, "note", name); num(voice, "midi", v->note.midi);
        num(voice, "frequency", v->note.frequency); num(voice, "cents", v->note.cents); num(voice, "confidence", v->note.confidence);
        num(voice, "level_db", v->note.level_db); num(voice, "harmonic_support", v->note.harmonic_support); json_bool(voice, "stable", v->stable);
        json_bool(voice, "actual_partial_support", v->actual_partial_support);
        text(voice, "source", v->actual_partial_support ? "causal_model_actual_partial" : "sparse_template");
        num(voice, "observed_host_seconds", v->observed_host_seconds);
        num(voice, "window_ms", v->window_ms);
        num(voice, "source_end_frame", (double)v->source_end_frame);
        cJSON_AddItemToArray(notes, voice);
    }
    for (int i = 0; i < p->active_count && i < PROBE_POLY_NOTES; ++i) cJSON_AddItemToArray(active, cJSON_CreateNumber(p->active_midis[i]));
    for (int i = 0; i < p->onset_count && i < PROBE_POLY_CANDIDATES; ++i) cJSON_AddItemToArray(onsets, cJSON_CreateNumber(p->onset_notes[i]));
    num(o, "polyphony_count", p->note_count);
    if (p->tuning_enabled) {
        cJSON *t = cJSON_AddObjectToObject(o, "tuning");
        if (t) { json_bool(t, "stable", p->tuning.stable); num(t, "midi", p->tuning.midi); num(t, "frequency", p->tuning.frequency);
                 num(t, "cents", p->tuning.cents); num(t, "clarity", p->tuning.clarity); num(t, "sample_host_seconds", p->tuning.sample_host_seconds);
                 num(t, "window_ms", p->tuning.window_ms); num(t, "dsp_ms", p->tuning.dsp_ms); }
    }
    return o;
}
static void emit_onset(void *ctx, int onset_id, const PortableOnset *onset) {
    LaneContext *lane = ctx; Server *s = lane->server;
    cJSON *msg = cJSON_CreateObject(), *e = cJSON_CreateObject();
    if (!msg || !e) { cJSON_Delete(msg); cJSON_Delete(e); s->send_error = 1; return; }
    text(msg, "type", "onset"); num(msg, "lane", lane->lane); text(msg, "session_id", s->session); json_bool(msg, "simulation", s->simulation);
    num(e, "onset_id", onset_id); text(e, "session_id", s->session);
    num(e, "sample_host_seconds", onset->time); num(e, "available_host_seconds", onset->available_time); num(e, "strength", onset->strength);
    num(e, "band", onset->band); num(e, "energy_db", onset->energy_db); num(e, "threshold_db", onset->gate_db); num(e, "novelty", onset->novelty);
    text(e, "reason", portable_onset_reason_name(onset->reason));
    cJSON_AddItemToObject(msg, "onset", e);
    if (win_control_send_event(s->control, msg)) s->send_error = 1;
    if (lane->lane == 0 && s->events_path && !s->recording_failure_pending) {
        // Keep the established sidecar schema used by offline analysis: onset
        // evidence is flat, while transport wraps it in an onset object.
        cJSON *recorded = cJSON_Duplicate(e, 1);
        int32_t error = E_OUTOFMEMORY;
        if (recorded) { text(recorded, "type", "onset"); json_bool(recorded, "simulation", s->simulation); error = recording_event(s, recorded); cJSON_Delete(recorded); }
        if (error) defer_recording_failure(s, error);
    }
    cJSON_Delete(msg);
}
static void emit_score_points(void *ctx, int revision, int discontinuities, double onset, double sample,
                              double available, double decision, const ScorePointEvidence *e) {
    LaneContext *lane = ctx; Server *s = lane->server;
    cJSON *msg = reply("score_points");
    if (!msg) { s->send_error = 1; return; }
    text(msg, "session_id", s->session); num(msg, "lane", lane->lane); num(msg, "revision", revision);
    num(msg, "discontinuities", discontinuities); num(msg, "onset_host_seconds", onset);
    num(msg, "sample_host_seconds", sample); num(msg, "available_host_seconds", available);
    num(msg, "decision_host_seconds", decision); num(msg, "matched", e->matched); num(msg, "points", e->points);
    num(msg, "coverage", e->coverage); num(msg, "strength", e->strength); num(msg, "competing", e->competing);
    num(msg, "attack", e->attack); num(msg, "fraction", e->fraction);
    num(msg, "reference_similarity", e->reference_similarity); json_bool(msg, "used", e->used);
    send_lane_event(lane, msg);
    cJSON_Delete(msg);
}

static void emit_voicing(void *ctx, int revision, int discontinuities, double onset, double sample,
                         double available, double decision, const char *path, const AcousticVoicingHit *hit) {
    LaneContext *lane = ctx;
    Server *s = lane->server;
    cJSON *msg = reply("score_points");
    if (!msg) { s->send_error = 1; return; }
    text(msg, "session_id", s->session); text(msg, "recognition_path", path);
    num(msg, "lane", lane->lane); num(msg, "revision", revision); num(msg, "discontinuities", discontinuities);
    num(msg, "onset_id", hit->onset_id); num(msg, "onset_host_seconds", onset); num(msg, "sample_host_seconds", sample);
    num(msg, "available_host_seconds", available); num(msg, "decision_host_seconds", decision);
    num(msg, "wave_score", hit->score); json_bool(msg, "used", 1);
    cJSON_AddItemToObject(msg, "midis", cJSON_CreateIntArray(hit->midis, hit->count));
    send_lane_event(lane, msg);
    cJSON_Delete(msg);
}

static void emit_joint_dyad(void *ctx, int revision, int discontinuities, double onset, double sample,
                            double available, double decision, const JointDyadHit *hit) {
    LaneContext *lane = ctx;
    Server *s = lane->server;
    cJSON *msg = reply("score_points");
    if (!msg) { s->send_error = 1; return; }
    text(msg, "session_id", s->session); text(msg, "recognition_path", "joint_dyad");
    num(msg, "lane", lane->lane); num(msg, "revision", revision); num(msg, "discontinuities", discontinuities);
    num(msg, "onset_id", hit->onset_id); num(msg, "onset_host_seconds", onset); num(msg, "sample_host_seconds", sample);
    num(msg, "available_host_seconds", available); num(msg, "decision_host_seconds", decision);
    num(msg, "window_ms", hit->window_ms); num(msg, "joint_score", hit->joint_score); num(msg, "joint_raw", hit->raw_score);
    json_bool(msg, "used", 1);
    send_lane_event(lane, msg);
    cJSON_Delete(msg);
}

static cJSON *points_ack(int applied) {
    cJSON *o = reply("score_points_updated");
    if (o) json_bool(o, "applied", applied);
    return o;
}

static void emit_public_onset(void *ctx, int discontinuities, int midi, float onset, float presence, double estimate, double observed,
                              double available, double decision) {
    LaneContext *lane = ctx; Server *s = lane->server;
    cJSON *msg = reply("public_onset_voice");
    if (!msg) return;
    text(msg, "session_id", s->session); num(msg, "lane", lane->lane); num(msg, "midi", midi);
    num(msg, "discontinuities", discontinuities);
    const PortableNoiseGate *gate = streaming_analyzer_gate(s->lanes[lane->lane]);
    json_bool(msg, "gate_open", gate && gate->is_open && !gate->calibrating);
    num(msg, "onset_logit", onset); num(msg, "presence_logit", presence);
    num(msg, "estimated_host_seconds", estimate); num(msg, "source_host_seconds", observed);
    num(msg, "available_host_seconds", available); num(msg, "decision_host_seconds", decision);
    send_lane_event(lane, msg);
    cJSON_Delete(msg);
}

static int query_integer(const cJSON *value) {
    return cJSON_IsNumber(value) && value->valuedouble == value->valueint;
}

static cJSON *set_bend_pair(Server *s, const cJSON *message) {
    const cJSON *session = cJSON_GetObjectItemCaseSensitive(message, "session_id");
    const cJSON *revision = cJSON_GetObjectItemCaseSensitive(message, "revision");
    const cJSON *list = cJSON_GetObjectItemCaseSensitive(message, "bases");
    cJSON *ack = reply("bend_pair_updated");
    if (!ack) return NULL;
    bool applied = false;
    if (s->lanes[0] && s->session[0] && cJSON_IsString(session) && !strcmp(session->valuestring, s->session) &&
        query_integer(revision) && revision->valueint > 0 && cJSON_IsArray(list)) {
        int count = cJSON_GetArraySize(list);
        const cJSON *lower = cJSON_GetArrayItem(list, 0), *upper = cJSON_GetArrayItem(list, 1);
        if (count == 0) {
            applied = streaming_analyzer_set_bend_pair(s->lanes[0], revision->valueint, NULL, 0);
        } else if (count == 2 && query_integer(lower) && query_integer(upper)) {
            int bases[] = {lower->valueint, upper->valueint};
            applied = streaming_analyzer_set_bend_pair(s->lanes[0], revision->valueint, bases, count);
        }
        if (count == 0 || count == 2) num(ack, "revision", revision->valueint);
    }
    json_bool(ack, "applied", applied);
    return ack;
}

static cJSON *set_group_queries(Server *s, const cJSON *message) {
    const cJSON *session = cJSON_GetObjectItemCaseSensitive(message, "session_id");
    const cJSON *revision = cJSON_GetObjectItemCaseSensitive(message, "revision");
    const cJSON *targets = cJSON_GetObjectItemCaseSensitive(message, "targets");
    cJSON *ack = reply("group_queries_updated");
    if (!ack) return NULL;
    int applied = 0;
    if (s->polyphonic_witness && s->session[0] && cJSON_IsString(session) && !strcmp(session->valuestring, s->session) &&
        query_integer(revision) && revision->valueint > 0 && cJSON_IsArray(targets) &&
        cJSON_GetArraySize(targets) <= POLYPHONIC_GROUP_QUERY_LIMIT) {
        PolyphonicGroupQuery rows[POLYPHONIC_GROUP_QUERY_LIMIT];
        int count = 0;
        const cJSON *target = NULL;
        cJSON_ArrayForEach(target, targets) {
            const cJSON *group = cJSON_GetObjectItemCaseSensitive(target, "group");
            const cJSON *due = cJSON_GetObjectItemCaseSensitive(target, "due_host_seconds");
            const cJSON *previous = cJSON_GetObjectItemCaseSensitive(target, "previous_due_host_seconds");
            const cJSON *midis = cJSON_GetObjectItemCaseSensitive(target, "midis");
            int n = cJSON_GetArraySize(midis);
            const cJSON *m0 = cJSON_GetArrayItem(midis, 0), *m1 = cJSON_GetArrayItem(midis, 1);
            if (!query_integer(group) || !cJSON_IsNumber(due) || !cJSON_IsNumber(previous) ||
                !cJSON_IsArray(midis) || n < 1 || n > 2 || !query_integer(m0) || (n == 2 && !query_integer(m1))) break;
            rows[count++] = (PolyphonicGroupQuery){group->valueint, n, m0->valueint, n == 2 ? m1->valueint : 0,
                                                  previous->valuedouble, due->valuedouble};
        }
        if (count == cJSON_GetArraySize(targets))
            applied = polyphonic_witness_set_queries(s->polyphonic_witness, revision->valueint, rows, (size_t)count);
        num(ack, "revision", revision->valueint);
    }
    json_bool(ack, "applied", applied);
    return ack;
}

static void poll_polyphonic_witness(Server *s) {
    if (!s->polyphonic_witness) return;
    PolyphonicWitnessEvent event;
    for (int i = 0; i < 16 && polyphonic_witness_poll(s->polyphonic_witness, clock_now(NULL), &event); ++i) {
        const char *kind = "polyphonic_witness";
        if (event.presence_snapshot || event.joint_pitch_mask) kind = "joint_pitch_set";
        else if (event.roll_count > 0) kind = "slow_roll_witness";
        else if (event.is_group) kind = "group_query_witness";
        cJSON *msg = reply(kind);
        if (!msg) return;
        text(msg, "session_id", s->session); num(msg, "lane", 0);
        num(msg, "discontinuities", event.epoch); json_bool(msg, "gate_open", 1);
        num(msg, "source_host_seconds", event.sample_host_seconds);
        if (event.wave_midi) {
            num(msg, "wave_midi", event.wave_midi);
            num(msg, "wave_pick", event.wave_pick);
            if (event.wave_repeat) json_bool(msg, "wave_repeat", 1);
            event.available_host_seconds = clock_now(NULL);
        }
        num(msg, "available_host_seconds", event.available_host_seconds); num(msg, "decision_host_seconds", event.available_host_seconds);
        if (event.presence_snapshot || event.joint_pitch_mask) {
            if (event.presence_snapshot) {
                json_bool(msg, "presence_snapshot", 1);
                if (event.corroborated_midi) cJSON_AddNumberToObject(msg, "corroborated_midi", event.corroborated_midi);
            }
            if (event.stream_expert) json_bool(msg, "stream_expert", 1);
            if (event.rival_inside) num(msg, "rival_inside", event.rival_inside);
            int midis[54], count = 0;
            for (int i = 0; i < 54; ++i)
                if (event.joint_pitch_mask & (UINT64_C(1) << i)) midis[count++] = 35+i;
            cJSON_AddItemToObject(msg, event.presence_snapshot ? "present_midis" : "onset_notes", cJSON_CreateIntArray(midis, count));
            num(msg, "onset_host_seconds", event.estimated_host_seconds);
            num(msg, "sample_host_seconds", event.sample_host_seconds);
            num(msg, "pcm_available_host_seconds", event.pcm_available_host_seconds);
        } else if (event.roll_count > 0) {
            int midis[POLYPHONIC_ROLL_VOICE_LIMIT];
            double sample_times[POLYPHONIC_ROLL_VOICE_LIMIT];
            for (int voice = 0; voice < event.roll_count; ++voice) {
                midis[voice] = event.roll_voices[voice].midi;
                sample_times[voice] = event.roll_voices[voice].source_host_seconds;
            }
            cJSON_AddItemToObject(msg, "midis", cJSON_CreateIntArray(midis, event.roll_count));
            cJSON_AddItemToObject(msg, "voice_sample_host_seconds", cJSON_CreateDoubleArray(sample_times, event.roll_count));
            num(msg, "sample_host_seconds", event.sample_host_seconds);
            num(msg, "pcm_available_host_seconds", event.pcm_available_host_seconds);
        } else if (event.is_group) {
            int midis[2] = {event.midi0, event.midi1};
            double origins[2] = {event.origin0, event.origin1};
            cJSON_AddItemToObject(msg, "midis", cJSON_CreateIntArray(midis, event.count));
            cJSON_AddItemToObject(msg, "origin_host_seconds", cJSON_CreateDoubleArray(origins, event.count));
            num(msg, "group", event.group); num(msg, "revision", event.revision);
            num(msg, "sample_host_seconds", event.sample_host_seconds);
            num(msg, "pcm_available_host_seconds", event.pcm_available_host_seconds);
            num(msg, "deadline_host_seconds", event.deadline_host_seconds);
            num(msg, "probability", event.probability); num(msg, "horizon_ms", event.horizon_ms);
        } else {
            num(msg, "midi", event.midi);
            num(msg, "start_probability", event.start_probability); num(msg, "sounding_probability", event.sounding_probability);
            num(msg, "estimated_host_seconds", event.estimated_host_seconds);
            if (event.is_voice_attack) text(msg, "detector", "voice_attack");
        }
        send_lane_event(&s->contexts[0], msg);
        cJSON_Delete(msg);
    }
}

#ifdef GUGU_INTEGRATED
#include "../integrated/events.inc"
#endif

static void emit_pitch(void *ctx, const StreamingPitch *pitch) {
    LaneContext *lane = ctx; Server *s = lane->server;
    // The recording writer borrows the serialized UDP body. Preserve that
    // single serialization and the full vector when it is also being saved.
    bool include_logits = !s->compact_pitch || (lane->lane == 0 && s->events_path);
    cJSON *msg = cJSON_CreateObject(), *p = pitch_json(pitch, s->session, include_logits);
    if (!msg || !p) { cJSON_Delete(msg); cJSON_Delete(p); s->send_error = 1; return; }
#ifdef GUGU_INTEGRATED
    const IntegratedFrame *voices = streaming_integrated_frame(s->lanes[lane->lane]);
    if (voices) integrated_evidence(p, voices, s->rate, true);
#endif
    if (!pitch->attack_revision_only && pitch->bend_pair_revision > 0) {
        const BendPairObservation *row = &pitch->bend_pair;
        cJSON *pair = cJSON_AddObjectToObject(p, "bend_pair");
        cJSON *linked = pair && row->linked_count ? cJSON_AddObjectToObject(pair, "linked") : NULL;
        if (!pair || (row->linked_count && !linked)) { cJSON_Delete(msg); cJSON_Delete(p); s->send_error = 1; return; }
        cJSON *bases = cJSON_CreateIntArray(row->bases, 2), *pitches = cJSON_CreateDoubleArray(row->pitches, 2);
        if (!cJSON_AddItemToObject(pair, "bases", bases)) cJSON_Delete(bases);
        if (!cJSON_AddItemToObject(pair, "pitches", pitches)) cJSON_Delete(pitches);
        if (row->explained_count > 0 && row->explained_count <= BEND_PAIR_EXPLAINED_LIMIT) {
            cJSON *explained = cJSON_CreateIntArray(row->explained_midis, (int)row->explained_count);
            if (!cJSON_AddItemToObject(pair, "explained_midis", explained)) cJSON_Delete(explained);
        }
        num(pair, "revision", pitch->bend_pair_revision);
        num(pair, "onset_id", pitch->onset_id);
        if (linked && row->linked_count <= BEND_PAIR_EXPLAINED_LIMIT) {
            if (row->linked_only) json_bool(pair, "linked_only", 1);
            num(linked, "prior_onset_id", row->linked_prior);
            num(linked, "prior_base", row->linked_base);
            cJSON *midis = cJSON_CreateIntArray(row->linked_midis, (int)row->linked_count);
            if (!cJSON_AddItemToObject(linked, "explained_midis", midis)) cJSON_Delete(midis);
        }
        if (row->moving_sideband) {
            num(pair, "moving_sideband", row->moving_sideband);
            if (row->moving_octave) num(pair, "moving_octave", row->moving_octave);
            if (row->sideband_only) json_bool(pair, "sideband_only", 1);
        }
        if (row->quick_rise) json_bool(pair, "quick_rise", 1);
        if (row->base_attack) json_bool(pair, "base_attack", 1);
        if (row->paired_octave) num(pair, "paired_octave", row->paired_octave);
        if (row->difference_midi) num(pair, "difference_midi", row->difference_midi);
        if (row->prior_onset_id > 0) {
            num(pair, "prior_onset_id", row->prior_onset_id);
            num(pair, "prior_base", row->prior_base);
            if (row->delayed_lead) json_bool(pair, "delayed_lead", 1);
            if (row->isolated_split) json_bool(pair, "isolated_split", 1);
        }
        num(pair, "sample_host_seconds", pitch->bend_pair_sample_host_seconds);
    }
    if (!pitch->attack_revision_only && pitch->phase_legato_available) {
        cJSON *phase = cJSON_AddObjectToObject(p, "phase_legato");
        if (!phase) { cJSON_Delete(msg); cJSON_Delete(p); s->send_error = 1; return; }
        const PhaseHarmonicObservation *row = &pitch->phase_legato;
        num(phase, "midi", row->fit.midi);
        num(phase, "fine_midi", row->fit.fine_midi);
        num(phase, "votes", row->fit.votes);
        num(phase, "margin", row->fit.margin);
        num(phase, "onset", pitch->onset_id);
        num(phase, "epoch", pitch->discontinuities);
        num(phase, "origin", pitch->onset_notes[0]);
        num(phase, "frame", (double)row->end_frame);
        num(phase, "start_host", pitch->phase_legato_start_host);
        num(phase, "end_host", pitch->phase_legato_end_host);
        num(phase, "span_ms", row->span_ms);
        json_bool(phase, "joint", true);
    }
    if (!pitch->attack_revision_only && pitch->low_legato_epoch)
        num(p, "low_legato_epoch", (double)pitch->low_legato_epoch);
    if (!pitch->attack_revision_only && pitch->low_legato_observation_count > 0) {
        cJSON *observations = cJSON_AddArrayToObject(p, "low_legato_observations");
        if (!observations) { cJSON_Delete(msg); cJSON_Delete(p); s->send_error = 1; return; }
        for (int i = 0; i < pitch->low_legato_observation_count; ++i) {
            const StreamingLowLegatoObservation *row = &pitch->low_legato_observations[i];
            cJSON *observation = cJSON_CreateObject();
            if (!observation) { cJSON_Delete(msg); cJSON_Delete(p); s->send_error = 1; return; }
            num(observation, "midi", row->midi);
            num(observation, "source_begin_host_seconds", row->source_begin_host_seconds);
            num(observation, "source_end_host_seconds", row->source_end_host_seconds);
            num(observation, "support", row->support);
            num(observation, "margin", row->margin);
            num(observation, "periodicity", row->periodicity);
            num(observation, "odd_partials", row->odd_partials);
            cJSON_AddItemToArray(observations, observation);
        }
    }
    text(msg, "type", "pitch"); num(msg, "lane", lane->lane); text(msg, "session_id", s->session); json_bool(msg, "simulation", s->simulation);
    json_bool(p, "simulation", s->simulation);
    cJSON_AddItemToObject(msg, "pitch", p);
    send_lane_event(lane, msg);
    cJSON_Delete(msg);
}
static void stop_demo(Server *s) {
    stop_monitor(s);
    polyphonic_witness_destroy(s->polyphonic_witness);
    s->polyphonic_witness = NULL;
    s->polyphonic_witness_port = 0;
    finish_recording(s, "capture_stopped", 0, 1);
    if (s->worker) { win_capture_worker_close(s->worker); s->worker = NULL; }
    if (s->capture_consumer_mmcss) {
        AvRevertMmThreadCharacteristics(s->capture_consumer_mmcss);
        s->capture_consumer_mmcss = NULL;
    }
    gg_monitor_destroy(s->native_monitor); s->native_monitor = NULL;
    join_mode_prepare(s);
    for (int i = 0; i < 2; ++i) { streaming_analyzer_destroy(s->lanes[i]); s->lanes[i] = NULL; }
    s->pending_modes = 0;
    InterlockedExchange(&s->prepare_result, 0);
    free(s->capture_samples); free(s->sample_times); free(s->available_times);
    s->capture_samples = NULL; s->sample_times = s->available_times = NULL;
    s->last_packet_frames = 0;
    s->score_point_revision = 0;
    s->frames = 0; s->session[0] = 0; s->device_uid[0] = 0; s->lane_count = 0; s->simulation = 0;
    cJSON_Delete(s->active_config); s->active_config = NULL;
}
static void make_session(char out[40]) {
    GUID g;
    if (FAILED(CoCreateGuid(&g))) { out[0] = 0; return; }
    snprintf(out, 40, "%08lx-%04x-%04x-%02x%02x-%02x%02x%02x%02x%02x%02x", (unsigned long)g.Data1,
        g.Data2, g.Data3, g.Data4[0], g.Data4[1], g.Data4[2], g.Data4[3], g.Data4[4], g.Data4[5], g.Data4[6], g.Data4[7]);
}
typedef struct { cJSON *devices; } DeviceList;
static int add_device(const WinCaptureDeviceInfo *info, void *context) {
    const wchar_t *id = info->id, *name = info->name;
    DeviceList *list = context; WinCaptureFormat format;
    if (win_capture_inspect(id, &format) < 0) return 1;
    char utf8_id[4096], utf8_name[1024];
    if (!WideCharToMultiByte(CP_UTF8, 0, id, -1, utf8_id, sizeof(utf8_id), NULL, NULL) ||
        !WideCharToMultiByte(CP_UTF8, 0, name, -1, utf8_name, sizeof(utf8_name), NULL, NULL)) return 1;
    cJSON *device = cJSON_CreateObject(); if (!device) return 0;
    text(device, "uid", utf8_id); text(device, "name", utf8_name);
    // MMDevice endpoint IDs/names do not reliably expose the physical bus.
    text(device, "transport", "unknown");
    text(device, "input_kind", win_capture_input_kind(info->form_factor));
    if (info->form_factor < 0) cJSON_AddNullToObject(device, "form_factor");
    else num(device, "form_factor", info->form_factor);
    if (info->is_default_input < 0) cJSON_AddNullToObject(device, "is_default_input");
    else json_bool(device, "is_default_input", info->is_default_input);
    num(device, "channels", format.channels); num(device, "rate", format.sample_rate);
    num(device, "buffer_frames", 0); json_bool(device, "rate_settable", 0);
    cJSON_AddNullToObject(device, "reported_input_ms");
    cJSON *rates = cJSON_AddArrayToObject(device, "rates");
    if (rates) cJSON_AddItemToArray(rates, cJSON_CreateNumber(format.sample_rate));
    cJSON_AddItemToArray(list->devices, device); return 1;
}
static cJSON *devices_json(Server *s) {
    cJSON *o = reply("devices"); if (!o) return NULL;
    num(o, "port", win_control_port(s->control)); text(o, "permission", "not_determined");
    cJSON *devices = cJSON_AddArrayToObject(o, "devices"); if (!devices) { cJSON_Delete(o); return NULL; }
    DeviceList list = {devices};
    if (win_capture_enumerate_info(add_device, &list) < 0) { cJSON_Delete(o); return fail("Unable to enumerate Windows input devices."); }
    return o;
}
typedef struct { const wchar_t *id; char *name; size_t capacity; } DeviceName;
static int find_device_name(const wchar_t *id, const wchar_t *name, void *context) {
    DeviceName *result = context;
    if (wcscmp(id, result->id)) return 1;
    WideCharToMultiByte(CP_UTF8, 0, name, -1, result->name, (int)result->capacity, NULL, NULL);
    return 0;
}
static cJSON *lane_json(Server *s, int i) {
    const StreamingPitch *p = streaming_analyzer_latest(s->lanes[i]);
    cJSON *lane = pitch_json(p, s->session, true); if (!lane) return NULL;
    StreamingFrame frame;
    json_bool(lane, "simulation", s->simulation); num(lane, "channel", s->channel + 1);
    if (i == 0 && s->events_path && !s->simulation) {
        const PolyphonicWitnessStats stats = polyphonic_witness_stats(s->polyphonic_witness);
        cJSON *link = cJSON_AddObjectToObject(lane, "witness_link_v1");
        if (link) {
            json_bool(link, "receiver", s->polyphonic_witness != NULL);
            num(link, "open_frames", (double)stats.open_frames);
            num(link, "sent_frames", (double)stats.sent_frames);
            num(link, "replies", (double)stats.replies);
            num(link, "snapshots", (double)stats.snapshots);
        }
    }
    if (streaming_analyzer_low_legato_witness_enabled(s->lanes[i])) json_bool(lane, "low_legato_witness", 1);
    if (streaming_analyzer_phase_legato_witness_enabled(s->lanes[i])) json_bool(lane, "phase_legato_witness", 1);
    if (!s->simulation) text(lane, "uid", s->device_uid);
    text(lane, "device", s->simulation ? (i ? "Synthetic B (+25ms)" : "Synthetic A") : s->device_name);
    num(lane, "rate", s->rate); num(lane, "requested_rate", s->requested_rate);
    num(lane, "requested_buffer_frames", s->requested_buffer); num(lane, "analysis_window", s->analysis_window);
    int buffer = s->simulation ? 128 : (int)s->format.engine_period_frames;
    num(lane, "buffer_frames", buffer); num(lane, "buffer_ms", 1000.0 * buffer / s->rate);
    if (!s->simulation) {
        num(lane, "endpoint_buffer_capacity_frames", s->format.buffer_frames);
        num(lane, "engine_period_frames", s->format.engine_period_frames);
        num(lane, "default_period_frames", s->format.default_period_frames);
        num(lane, "minimum_period_frames", s->format.minimum_period_frames);
        num(lane, "maximum_period_frames", s->format.maximum_period_frames);
        num(lane, "fundamental_period_frames", s->format.fundamental_period_frames);
        json_bool(lane, "capture_exclusive", s->format.exclusive);
        json_bool(lane, "low_period", s->format.low_period); num(lane, "low_period_error", s->format.low_period_error);
        num(lane, "stream_latency_ms", s->format.stream_latency_ms);
    }
    num(lane, "received_frames", (double)s->frames);
    // Neither WASAPI's shared buffer size nor its raw QPC is a physical
    // end-to-end latency measurement. Unknown values remain unknown.
    cJSON_AddNullToObject(lane, "reported_input_ms");
    if (!s->simulation) {
        text(lane, "sample_time_method", "device_frame_qpc_continuous_estimate");
        json_bool(lane, "sample_time_estimated", 1); json_bool(lane, "clock_rate_estimated", s->clock_rate_estimated);
        nullable_num(lane, "sample_period_seconds", s->sample_period);
        nullable_num(lane, "raw_qpc_residual_seconds", s->clock_residual);
        capture_health_json(lane, s);
    }
    cJSON_ReplaceItemInObjectCaseSensitive(lane, "noise_gate", gate_json(streaming_analyzer_gate(s->lanes[i])));
    cJSON *stats = cJSON_AddObjectToObject(lane, "recognition_stats");
    if (stats) { num(stats, "count", p->recognition_count); nullable_num(stats, "median_ms", p->recognition_count ? p->recognition_median_ms : NAN); nullable_num(stats, "p95_ms", p->recognition_count ? p->recognition_p95_ms : NAN); }
    if (streaming_analyzer_frame(s->lanes[i], &frame)) {
        if (frame.has_input_spectrum) {
            if (frame.input_bin_count > 0) {
                num(lane, "input_fft_size", PROBE_LINE_FFT);
                cJSON_AddItemToObject(lane, "input_bins", cJSON_CreateIntArray(frame.input_bins, frame.input_bin_count));
            }
            cJSON_AddItemToObject(lane, "input_spectrum", cJSON_CreateDoubleArray(frame.input_spectrum, PROBE_INPUT_BANDS));
            char name[32] = "";
            if (frame.gate->is_open && !frame.gate->calibrating && p->active_count >= 2) {
                uint16_t mask = 0;
                for (int n = 0; n < p->active_count; ++n) mask |= 1u << (p->active_midis[n] % 12);
                int root;
                const char *quality = probe_input_chord(mask, &root);
                if (quality) snprintf(name, sizeof(name), "%s%s", pitch_names[root], quality);
            }
            text(lane, "input_chord", name);
        }
        cJSON_ReplaceItemInObjectCaseSensitive(lane, "chord", chord_json(frame.chords_enabled, &frame.chord));
        cJSON *poly = cJSON_AddObjectToObject(lane, "polyphony");
        if (poly) {
            const cJSON *notes = cJSON_GetObjectItemCaseSensitive(lane, "notes");
            if (notes) cJSON_AddItemToObject(poly, "notes", cJSON_Duplicate(notes, 1));
            num(poly, "window_ms", 4096.0 * 1000 / s->rate); num(poly, "dsp_ms", frame.polyphonic_dsp_ms);
            num(poly, "fast_dsp_ms", frame.fast_polyphonic_dsp_ms); text(poly, "method", "sparse_harmonic_nnls");
            json_bool(poly, "experimental", 1); num(poly, "midi_min", frame.poly_midi_min);
            num(poly, "candidate_count", frame.poly_candidate_count); num(poly, "max_voices", frame.max_voices);
        }
        const PortableOnsetDetector *d = frame.onset;
        cJSON *onset = cJSON_AddObjectToObject(lane, "onset_detector");
        if (onset && d) {
            num(onset, "threshold_db", d->configured_gate_db); num(onset, "energy_db", 10 * log10(fmax(d->current[0], 1e-12)));
            num(onset, "last_band", d->selected_band); num(onset, "novelty", d->last_rise); text(onset, "reason", d->last_reason);
            json_bool(onset, "quiet_armed", d->quiet_armed); json_bool(onset, "rise_armed", d->rise_armed);
            num(onset, "zero_crossing_rate", d->zero_crossing_rate); num(onset, "energy_smoothing_ms", PORTABLE_ONSET_BINS);
            num(onset, "analysis_hop_ms", 1); num(onset, "minimum_interval_ms", d->minimum_interval * 1000);
            num(onset, "events", (double)d->events); num(onset, "below_gate_bins", (double)d->below_gate_bins);
            num(onset, "refractory_bins", (double)d->suppressed_bins); num(onset, "invalid_bins", (double)d->invalid_bins);
            text(onset, "method", "shared_gate_multiband_periodic");
        }
        if (s->input_waveform && frame.has_input_spectrum) {
            int points[PROBE_SCOPE_POINTS];
            streaming_analyzer_scope(s->lanes[i], points);
            cJSON_AddItemToObject(lane, "waveform_pcm16", cJSON_CreateIntArray(points, PROBE_SCOPE_POINTS));
        } else {
            cJSON *wave = cJSON_AddArrayToObject(lane, "waveform");
            if (wave) for (size_t j = 0; j < frame.waveform_count; ++j) cJSON_AddItemToArray(wave, cJSON_CreateNumber(frame.waveform[j]));
        }
    }
    return lane;
}
static wchar_t *canonical_path(const char *path) {
    int count = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, path, -1, NULL, 0);
    if (!count || count > 32767) return NULL;
    wchar_t *wide = malloc((size_t)count * sizeof(*wide)); if (!wide) return NULL;
    if (!MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, path, -1, wide, count) ||
        !((count > 3 && wide[1] == L':' && (wide[2] == L'/' || wide[2] == L'\\')) ||
          (count > 3 && wide[0] == L'\\' && wide[1] == L'\\'))) { free(wide); return NULL; }
    DWORD needed = GetFullPathNameW(wide, 0, NULL, NULL);
    wchar_t *result = needed ? malloc((size_t)needed * sizeof(*result)) : NULL;
    if (result && !GetFullPathNameW(wide, needed, result, NULL)) { free(result); result = NULL; }
    free(wide); return result;
}
static cJSON *recording_failure(Server *s, const char *path, const char *error) {
    cJSON *o = reply("recording"); if (!o) return NULL;
    json_bool(o, "active", 0); json_bool(o, "finalized", 0); json_bool(o, "ok", 0);
    text(o, "wav_path", path); text(o, "error", error);
    if (s->recording) text(o, "active_wav_path", s->wav_path);
    return o;
}
static cJSON *record_start(Server *s, const cJSON *message, bool force_audio_only) {
    const cJSON *path = cJSON_GetObjectItemCaseSensitive(message, "path");
    const char *value = cJSON_IsString(path) ? path->valuestring : "";
    bool audio_only = force_audio_only || cJSON_IsTrue(cJSON_GetObjectItemCaseSensitive(message, "audio_only"));
    if (s->recording) return recording_failure(s, value, "A recording is already active.");
    if (!s->lanes[0] || !value[0]) return recording_failure(s, value, "Start input before recording and provide an absolute WAV path.");
    wchar_t *identity = canonical_path(value);
    if (!identity) return recording_failure(s, value, "The recording path must be an absolute Windows WAV path.");
    size_t length = strlen(value);
    char *wav = malloc(length + 1), *events = !audio_only && length >= 4 ? malloc(length + 10) : NULL;
    if (!wav || (!audio_only && !events)) { free(identity); free(wav); free(events); return recording_failure(s, value, "Unable to allocate recording metadata."); }
    memcpy(wav, value, length + 1);
    if (events) { memcpy(events, value, length - 4); strcpy(events + length - 4, ".events.jsonl"); }
    int32_t error = 0;
    s->recording = win_recording_open(identity, (uint32_t)s->rate, audio_only, &error);
    if (!s->recording) { free(identity); free(wav); free(events); return recording_failure(s, value, "Unable to create recording files, or a file with that name already exists."); }
    s->wav_path = wav; s->events_path = events; s->path_identity = identity;
    s->recording_start = clock_now(NULL); s->recording_rate = s->rate;
    s->recording_first = s->recording_last = NAN; s->recording_discontinuities = 0;
    s->recording_frames_accepted = 0;
    if (!audio_only) {
        cJSON *event = reply("recording_start"), *metadata = cJSON_GetObjectItemCaseSensitive(message, "metadata");
        metadata = cJSON_IsObject(metadata) ? cJSON_Duplicate(metadata, 1) : cJSON_CreateObject();
        if (!event || !metadata) { cJSON_Delete(event); cJSON_Delete(metadata); finish_recording(s, "write_error", E_OUTOFMEMORY, 0); return cJSON_Duplicate(s->last_recording, 1); }
        num(event, "host_seconds", s->recording_start); num(event, "sample_rate", s->rate); num(event, "channels", 1);
        text(event, "sample_format", "float32_le"); text(event, "audio_processing", "raw_before_gate_and_dsp");
        cJSON_DeleteItemFromObjectCaseSensitive(metadata, "session_id"); text(metadata, "session_id", s->session);
        cJSON_DeleteItemFromObjectCaseSensitive(metadata, "simulation"); json_bool(metadata, "simulation", s->simulation);
        cJSON_DeleteItemFromObjectCaseSensitive(metadata, "input"); cJSON_AddItemToObject(metadata, "input", lane_json(s, 0));
        if (s->active_config) { cJSON_DeleteItemFromObjectCaseSensitive(metadata, "config"); cJSON_AddItemToObject(metadata, "config", cJSON_Duplicate(s->active_config, 1)); }
        cJSON_AddItemToObject(event, "metadata", metadata);
        error = recording_event(s, event); cJSON_Delete(event);
        if (error) { finish_recording(s, "write_error", error, 0); return cJSON_Duplicate(s->last_recording, 1); }
    }
    cJSON *status = recording_status(s, 0); if (status) json_bool(status, "ok", 1);
    return status;
}
static cJSON *record_stop(Server *s, const cJSON *message) {
    const cJSON *path = cJSON_GetObjectItemCaseSensitive(message, "path"), *reason = cJSON_GetObjectItemCaseSensitive(message, "reason");
    const char *value = cJSON_IsString(path) ? path->valuestring : "";
    if (value[0]) {
        wchar_t *identity = canonical_path(value), *last_identity = NULL;
        const wchar_t *expected = s->path_identity;
        if (!expected && s->last_recording) {
            const cJSON *last = cJSON_GetObjectItemCaseSensitive(s->last_recording, "wav_path");
            if (cJSON_IsString(last)) expected = last_identity = canonical_path(last->valuestring);
        }
        int matches = identity && expected && !_wcsicmp(identity, expected);
        free(identity); free(last_identity);
        if (!matches) return recording_failure(s, value, "No recording with this path is active or finalized.");
    }
    if (s->recording) finish_recording(s, cJSON_IsString(reason) ? reason->valuestring : "complete", 0, 0);
    if (s->last_recording) return cJSON_Duplicate(s->last_recording, 1);
    return recording_failure(s, value, "There is no active recording.");
}
static cJSON *handler(const char *command, const cJSON *message, void *context) {
    Server *s = context;
    if (!strcmp(command, "quit")) { s->quit = 1; return NULL; }
    if (!strcmp(command, "scan")) return devices_json(s);
    if (!strcmp(command, "effects")) return configure_effects(s, message);
    if (!strcmp(command, "monitor")) return configure_monitor(s, message);
    if (!strcmp(command, "start")) {
        const cJSON *lanes = cJSON_GetObjectItemCaseSensitive(message, "lanes"), *window = cJSON_GetObjectItemCaseSensitive(message, "window"),
                    *requested_rate = cJSON_GetObjectItemCaseSensitive(message, "rate"), *buffer = cJSON_GetObjectItemCaseSensitive(message, "buffer"),
                    *chords = cJSON_GetObjectItemCaseSensitive(message, "chords"), *tuning = cJSON_GetObjectItemCaseSensitive(message, "tuning"),
                    *extended = cJSON_GetObjectItemCaseSensitive(message, "extended_guitar");
        if (!cJSON_IsArray(lanes) || cJSON_GetArraySize(lanes) != 1 || !cJSON_IsNumber(window) ||
            !(window->valueint == 1024 || window->valueint == 2048 || window->valueint == 4096)) return fail("Select one input and a valid analysis window.");
        const cJSON *lane = cJSON_GetArrayItem(lanes, 0), *uid = cJSON_GetObjectItemCaseSensitive(lane, "uid"),
                    *channel = cJSON_GetObjectItemCaseSensitive(lane, "channel"), *gate = cJSON_GetObjectItemCaseSensitive(lane, "gate_db"),
                    *automatic = cJSON_GetObjectItemCaseSensitive(lane, "auto_gate"), *margin = cJSON_GetObjectItemCaseSensitive(lane, "gate_margin_db");
        double gate_db = cJSON_IsNumber(gate) ? gate->valuedouble : -48, margin_db = cJSON_IsNumber(margin) ? margin->valuedouble : 10;
        if (!cJSON_IsString(uid) || !cJSON_IsNumber(channel) || channel->valuedouble < 0 || channel->valuedouble != channel->valueint ||
            !isfinite(gate_db) || gate_db < -80 || gate_db > 0 || !isfinite(margin_db) || margin_db < 3 || margin_db > 24) return fail("Invalid input device or gate settings.");
        wchar_t endpoint[2048];
        if (strlen(uid->valuestring) >= sizeof(s->device_uid) ||
            !MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, uid->valuestring, -1, endpoint, 2048)) return fail("Input device ID is invalid.");
        stop_demo(s);
        s->compact_pitch = cJSON_IsTrue(cJSON_GetObjectItemCaseSensitive(message, "compact_pitch"));
        s->input_waveform = cJSON_IsTrue(cJSON_GetObjectItemCaseSensitive(message, "input_waveform"));
        strcpy(s->device_uid, uid->valuestring);
        strcpy(s->device_name, "Windows input"); DeviceName device = {endpoint, s->device_name, sizeof(s->device_name)};
        win_capture_enumerate(find_device_name, &device);
        int32_t error = 0;
        uint32_t wanted = cJSON_IsNumber(buffer) && buffer->valueint > 0 ? (uint32_t)buffer->valueint : 128;
        s->worker = win_capture_worker_open_requested(endpoint, (uint32_t)channel->valueint, wanted, &s->format, &error);
        if (!s->worker) return capture_start_failure(error, true);
        s->native_monitor = gg_monitor_create(s->format.sample_rate);
        s->native_effects_stale = 0;
        char effects_error[256];
        if (s->native_monitor && s->effects_json && !gg_monitor_configure_json(s->native_monitor, s->effects_json, effects_error, sizeof(effects_error))) {
            gg_monitor_destroy(s->native_monitor); s->native_monitor = NULL;
        }
        // Monitoring capability must not decide whether raw capture, scoring
        // and recording can use the device's actual format.
        win_capture_worker_set_monitor(s->worker, s->native_monitor);
        s->rate = s->format.sample_rate; s->chords = cJSON_IsTrue(chords); s->tuning = cJSON_IsTrue(tuning); s->extended = cJSON_IsTrue(extended);
        s->channel = channel->valueint; s->analysis_window = window->valueint;
        s->requested_rate = cJSON_IsNumber(requested_rate) ? requested_rate->valuedouble : s->rate;
        s->requested_buffer = cJSON_IsNumber(buffer) ? buffer->valueint : (int)s->format.buffer_frames;
        s->lane_count = 1; s->simulation = 0; s->contexts[0].server = s; s->contexts[0].lane = 0;
        s->lanes[0] = streaming_analyzer_create(s->rate, window->valueint, gate_db, cJSON_IsTrue(automatic), margin_db,
                                                s->chords, s->tuning, s->extended, clock_now, NULL);
        s->capture_samples = calloc(s->format.buffer_frames, sizeof(float));
        s->sample_times = calloc(s->format.buffer_frames, sizeof(double)); s->available_times = calloc(s->format.buffer_frames, sizeof(double));
        if (!s->lanes[0] || !s->capture_samples || !s->sample_times || !s->available_times) { stop_demo(s); return fail("Unable to prepare input analysis."); }
        streaming_analyzer_set_input_display(s->lanes[0], cJSON_IsTrue(cJSON_GetObjectItemCaseSensitive(message, "input_display")),
                cJSON_IsTrue(cJSON_GetObjectItemCaseSensitive(message, "input_bins")));
        bool wants_low_legato = cJSON_IsTrue(cJSON_GetObjectItemCaseSensitive(message, "low_legato_witness"));
        bool wants_phase_legato = cJSON_IsTrue(cJSON_GetObjectItemCaseSensitive(message, "phase_legato_witness"));
        bool low_legato_unavailable = wants_low_legato && !streaming_analyzer_set_low_legato_witness(s->lanes[0], true);
        bool phase_legato_unavailable = wants_phase_legato && !streaming_analyzer_set_phase_legato_witness(s->lanes[0], true);
        // Do not pre-build the alternate range profile synchronously here. Its
        // scalar Gram preparation can exceed the client's 8s startup watchdog;
        // build it off-thread once capture is running instead.
        make_session(s->session); s->last_sample = s->sample_period = s->clock_residual = NAN; s->clock_rate_estimated = 0;
        s->active_config = cJSON_Duplicate(message, 1);
        if (s->active_config) {
            cJSON_DeleteItemFromObjectCaseSensitive(s->active_config, "token"); cJSON_DeleteItemFromObjectCaseSensitive(s->active_config, "request_id");
            if (wants_low_legato) {
                cJSON_DeleteItemFromObjectCaseSensitive(s->active_config, "low_legato_witness");
                json_bool(s->active_config, "low_legato_witness", !low_legato_unavailable);
            }
            if (wants_phase_legato) {
                cJSON_DeleteItemFromObjectCaseSensitive(s->active_config, "phase_legato_witness");
                json_bool(s->active_config, "phase_legato_witness", !phase_legato_unavailable);
            }
        }
        s->capture_timing = (CaptureTiming){.max_analyze_packet_cpu_ms = NAN};
        // The producer already uses Audio MMCSS. Give its time-sensitive
        // consumer the corresponding priority while real capture is active.
        DWORD task = 0;
        s->capture_consumer_mmcss = AvSetMmThreadCharacteristicsW(L"Audio", &task);
        if (s->capture_consumer_mmcss)
            AvSetMmThreadPriority(s->capture_consumer_mmcss, AVRT_PRIORITY_LOW);
        error = s->session[0] ? win_capture_worker_start(s->worker) : E_FAIL;
        if (error < 0) { stop_demo(s); return capture_start_failure(error, false); }
        begin_mode_prepare(s);
        cJSON *o = reply("started"); if (!o) { stop_demo(s); return NULL; }
        json_bool(o, "simulation", 0); text(o, "session_id", s->session);
        cJSON *actual_lanes = cJSON_AddArrayToObject(o, "lanes"); if (actual_lanes) cJSON_AddItemToArray(actual_lanes, lane_json(s, 0));
        cJSON *warnings = cJSON_AddArrayToObject(o, "warnings");
        if (warnings) {
            if (low_legato_unavailable) cJSON_AddItemToArray(warnings, cJSON_CreateString("Unable to prepare the optional low-register legato witness."));
            if (phase_legato_unavailable) cJSON_AddItemToArray(warnings, cJSON_CreateString("Unable to prepare the optional phase legato witness."));
            if (cJSON_IsNumber(requested_rate) && requested_rate->valuedouble != s->rate) cJSON_AddItemToArray(warnings, cJSON_CreateString("Using the actual Windows capture sample rate."));
            if (cJSON_IsNumber(buffer) && buffer->valueint != (int)s->format.engine_period_frames) cJSON_AddItemToArray(warnings, cJSON_CreateString("Using the negotiated Windows capture period."));
        }
        return o;
    }
    if (!strcmp(command, "record_start")) return record_start(s, message, false);
    if (!strcmp(command, "record_audio_only")) return record_start(s, message, true);
    if (!strcmp(command, "record_stop")) return record_stop(s, message);
    if (!strcmp(command, "stop")) { stop_demo(s); return reply("stopped"); }
    if (!strcmp(command, "reset")) return reply("reset");
    if (!strcmp(command, "demo")) {
        stop_demo(s);
        s->compact_pitch = cJSON_IsTrue(cJSON_GetObjectItemCaseSensitive(message, "compact_pitch"));
        s->input_waveform = cJSON_IsTrue(cJSON_GetObjectItemCaseSensitive(message, "input_waveform"));
        const cJSON *rate = cJSON_GetObjectItemCaseSensitive(message, "rate"), *tuning = cJSON_GetObjectItemCaseSensitive(message, "tuning");
        bool wants_low_legato = cJSON_IsTrue(cJSON_GetObjectItemCaseSensitive(message, "low_legato_witness"));
        bool wants_phase_legato = cJSON_IsTrue(cJSON_GetObjectItemCaseSensitive(message, "phase_legato_witness"));
        bool low_legato_unavailable = false, phase_legato_unavailable = false;
        s->rate = cJSON_IsNumber(rate) && rate->valuedouble == 48000 ? 48000 : 44100;
        s->lane_count = cJSON_IsTrue(cJSON_GetObjectItemCaseSensitive(message, "single_lane")) ? 1 : 2;
        for (int i = 0; i < s->lane_count; ++i) {
            s->contexts[i].server = s; s->contexts[i].lane = i;
            s->lanes[i] = streaming_analyzer_create(s->rate, 2048, -48, false, 10, false,
                                                    cJSON_IsTrue(tuning), false, clock_now, NULL);
            if (!s->lanes[i]) { stop_demo(s); return fail("Synthetic analyzer initialization failed."); }
            streaming_analyzer_set_input_display(s->lanes[i], cJSON_IsTrue(cJSON_GetObjectItemCaseSensitive(message, "input_display")),
                cJSON_IsTrue(cJSON_GetObjectItemCaseSensitive(message, "input_bins")));
            if (wants_low_legato && !streaming_analyzer_set_low_legato_witness(s->lanes[i], true)) low_legato_unavailable = true;
            if (wants_phase_legato && !streaming_analyzer_set_phase_legato_witness(s->lanes[i], true)) phase_legato_unavailable = true;
        }
        s->simulation = 1; s->chords = 0; s->tuning = cJSON_IsTrue(tuning); s->extended = 0;
        s->analysis_window = 2048; s->requested_rate = s->rate; s->requested_buffer = 128;
        make_session(s->session);
        if (!s->session[0]) { stop_demo(s); return fail("Synthetic session creation failed."); }
        s->start = clock_now(NULL); s->frames = 0; s->last_frame = s->start;
        begin_mode_prepare(s);
        cJSON *o = reply("started"); if (!o) { stop_demo(s); return NULL; }
        json_bool(o, "simulation", 1); text(o, "session_id", s->session);
        cJSON *warnings = cJSON_AddArrayToObject(o, "warnings");
        if (warnings && low_legato_unavailable) cJSON_AddItemToArray(warnings, cJSON_CreateString("Unable to prepare the optional low-register legato witness."));
        if (warnings && phase_legato_unavailable) cJSON_AddItemToArray(warnings, cJSON_CreateString("Unable to prepare the optional phase legato witness."));
        return o;
    }
    if (!strcmp(command, "set_group_queries")) return set_group_queries(s, message);
    if (!strcmp(command, "set_bend_pair")) return set_bend_pair(s, message);
    if (!strcmp(command, "set_score_points")) {
        cJSON *session = cJSON_GetObjectItemCaseSensitive(message, "session_id");
        if (!s->lanes[0] || !s->session[0] || !cJSON_IsString(session) || strcmp(s->session, session->valuestring))
            return points_ack(0);
        cJSON *rev = cJSON_GetObjectItemCaseSensitive(message, "revision");
        if (!cJSON_IsNumber(rev) || rev->valueint <= 0 || rev->valuedouble != rev->valueint)
            return fail("Invalid score points revision.");
        if (rev->valueint <= s->score_point_revision) return points_ack(0);
        cJSON *list = cJSON_GetObjectItemCaseSensitive(message, "midis");
        int midis[6], count = cJSON_GetArraySize(list);
        if (!cJSON_IsArray(list) || count > 6) return fail("Invalid score point targets.");
        for (int i = 0; i < count; ++i) {
            cJSON *m = cJSON_GetArrayItem(list, i);
            if (!cJSON_IsNumber(m) || m->valuedouble != m->valueint || m->valueint < 35 || m->valueint > 95)
                return fail("Invalid score point pitches.");
            for (int j = 0; j < i; ++j) if (midis[j] == m->valueint) return fail("Duplicate score point pitches.");
            midis[i] = m->valueint;
        }
        cJSON *root = cJSON_GetObjectItemCaseSensitive(message, "root_pc");
        if (root && (!cJSON_IsNumber(root) || root->valuedouble != root->valueint ||
                     root->valueint < -1 || root->valueint > 11)) return fail("Invalid score root.");
        int strict_count = score_point_game_uses_strict(midis, count) ? count : 0;
        cJSON *upper = cJSON_GetObjectItemCaseSensitive(message, "upper_string_expert");
        if (upper && (!cJSON_IsBool(upper) || (cJSON_IsTrue(upper) && count != 1)))
            return fail("Invalid upper-string expert selection.");
        const cJSON *slide = cJSON_GetObjectItemCaseSensitive(message, "slide_pair_span");
        if (slide && (!cJSON_IsNumber(slide) || slide->valuedouble != slide->valueint ||
                      (slide->valueint && (slide->valueint < 3 || slide->valueint > 12 || slide->valueint == 11))))
            return fail("Invalid slide pair selection.");
        for (int lane = 0; lane < s->lane_count; ++lane) {
            if (!streaming_analyzer_set_score_points(s->lanes[lane], rev->valueint, midis, strict_count,
                                                     emit_score_points, &s->contexts[lane]) ||
                !streaming_analyzer_set_voicing(s->lanes[lane], midis, count, root ? root->valueint : -1, emit_voicing) ||
                !streaming_analyzer_set_upper_string_expert(s->lanes[lane], midis, count, cJSON_IsTrue(upper)))
                return fail("Score point tracker is unavailable.");
            streaming_analyzer_set_joint_dyad(s->lanes[lane], midis, count, emit_joint_dyad);
            streaming_analyzer_set_slide_pair_span(s->lanes[lane], slide ? slide->valueint : 0);
        }
        s->score_point_revision = rev->valueint;
        return points_ack(1);
    }
    if (!strcmp(command, "observe_public_onsets")) {
        const cJSON *enabled = cJSON_GetObjectItemCaseSensitive(message, "enabled");
        if (!s->lanes[0] || !cJSON_IsBool(enabled)) return fail("No active input or invalid public onset setting.");
        for (int i = 0; i < s->lane_count; ++i) {
            if (!streaming_analyzer_observe_public_onsets(s->lanes[i], cJSON_IsTrue(enabled) ? emit_public_onset : NULL, &s->contexts[i]))
                return fail("Public onset model is unavailable.");
#ifdef GUGU_INTEGRATED
            streaming_integrated_listen(s->lanes[i], cJSON_IsTrue(enabled) ? emit_integrated : NULL);
#endif
        }
#ifndef GUGU_INTEGRATED
        const cJSON *port_value = cJSON_GetObjectItemCaseSensitive(message, "polyphonic_witness_port");
        uint16_t port = 0;
        if (!s->simulation && s->lane_count == 1 && cJSON_IsTrue(enabled) && cJSON_IsNumber(port_value) &&
            port_value->valueint > 0 && port_value->valueint <= UINT16_MAX && port_value->valuedouble == port_value->valueint) {
            port = (uint16_t)port_value->valueint;
        }
        if (port != s->polyphonic_witness_port) {
            polyphonic_witness_destroy(s->polyphonic_witness);
            s->polyphonic_witness = port ? polyphonic_witness_create(s->rate, port) : NULL;
            s->polyphonic_witness_port = s->polyphonic_witness ? port : 0;
        }
#endif
        return reply("public_onsets_updated");
    }
    if (!strcmp(command, "set_analysis_modes")) {
        const cJSON *chords = cJSON_GetObjectItemCaseSensitive(message, "chords"), *tuning = cJSON_GetObjectItemCaseSensitive(message, "tuning"), *extended = cJSON_GetObjectItemCaseSensitive(message, "extended_guitar");
        if (!s->lanes[0] || !cJSON_IsBool(chords) || !cJSON_IsBool(tuning) || (extended && !cJSON_IsBool(extended))) return fail("No active input or invalid analysis modes.");
        int want_chords = cJSON_IsTrue(chords), want_tuning = cJSON_IsTrue(tuning);
        int ext = extended ? cJSON_IsTrue(extended) : s->extended;
        // Chords and tuning allocate little or nothing; the extended profile is
        // prepared in the background and published only after it is ready.
        for (int i = 0; i < s->lane_count; ++i)
            if (!streaming_analyzer_set_modes(s->lanes[i], want_chords, want_tuning, s->extended)) return fail("Mode allocation failed.");
        s->chords = want_chords; s->tuning = want_tuning;
        const cJSON *display = cJSON_GetObjectItemCaseSensitive(message, "input_display");
        const cJSON *scope = cJSON_GetObjectItemCaseSensitive(message, "input_waveform");
        if (cJSON_IsBool(scope)) s->input_waveform = cJSON_IsTrue(scope);
        if (cJSON_IsBool(display)) for (int i = 0; i < s->lane_count; ++i)
            streaming_analyzer_set_input_display(s->lanes[i], cJSON_IsTrue(display),
                cJSON_IsTrue(cJSON_GetObjectItemCaseSensitive(message, "input_bins")));
        if (ext != s->extended) {
            int ok = 0;
            if (modes_prepared(s)) {
                ok = 1;
                for (int i = 0; i < s->lane_count; ++i)
                    if (!streaming_analyzer_set_modes(s->lanes[i], want_chords, want_tuning, ext)) { ok = 0; break; }
            }
            if (ok) { s->extended = ext; s->pending_modes = 0; }
            else {
                s->pending_modes = 1; s->pending_chords = want_chords;
                s->pending_tuning = want_tuning; s->pending_extended = ext;
                begin_mode_prepare(s);
            }
        } else s->pending_modes = 0;
        cJSON *o = reply("analysis_modes_updated");
        if (o) {
            json_bool(o, "chords", s->chords); json_bool(o, "tuning", s->tuning);
            json_bool(o, "extended_guitar", s->extended);
            if (s->pending_modes) json_bool(o, "preparing", 1);
        }
        return o;
    }
    if (!strcmp(command, "gates")) {
        const cJSON *gates = cJSON_GetObjectItemCaseSensitive(message, "gates"), *recal = cJSON_GetObjectItemCaseSensitive(message, "recalibrate_lane");
        if (!s->lanes[0] || !cJSON_IsArray(gates) || cJSON_GetArraySize(gates) != s->lane_count) return fail("Gate settings must match active input lanes.");
        double db[2], margin[2]; int automatic[2];
        for (int i = 0; i < s->lane_count; ++i) {
            const cJSON *g = cJSON_GetArrayItem(gates, i), *d = cJSON_GetObjectItemCaseSensitive(g, "gate_db"),
                        *m = cJSON_GetObjectItemCaseSensitive(g, "margin_db"), *a = cJSON_GetObjectItemCaseSensitive(g, "automatic");
            db[i] = cJSON_IsNumber(d) ? d->valuedouble : -48; margin[i] = cJSON_IsNumber(m) ? m->valuedouble : 10; automatic[i] = cJSON_IsTrue(a);
            if (!isfinite(db[i]) || !isfinite(margin[i]) || db[i] < -80 || db[i] > 0 || margin[i] < 3 || margin[i] > 24) return fail("Invalid gate settings.");
        }
        for (int i = 0; i < s->lane_count; ++i) streaming_analyzer_set_gate(s->lanes[i], db[i], automatic[i], margin[i], cJSON_IsNumber(recal) && recal->valueint == i);
        return reply("gates_updated");
    }
    return fail("Unknown input command.");
}
static void publish_frame(Server *s, double now) {
    cJSON *msg = reply("frame"), *lanes = cJSON_CreateArray(), *warnings = cJSON_CreateArray(), *latency = cJSON_CreateObject();
    if (!msg || !lanes || !warnings || !latency) { cJSON_Delete(msg); cJSON_Delete(lanes); cJSON_Delete(warnings); cJSON_Delete(latency); s->send_error = 1; return; }
    json_bool(msg, "active", s->lanes[0] != NULL); json_bool(msg, "simulation", s->simulation);
    text(msg, "session_id", s->session); num(msg, "host_seconds", now);
    if (s->lanes[0]) for (int i = 0; i < s->lane_count; ++i) {
        cJSON *lane = lane_json(s, i);
        if (!lane) { s->send_error = 1; break; }
        cJSON_AddItemToArray(lanes, lane);
    }
    if (s->native_output) {
        WinMonitorOutputInfo info = win_monitor_output_info(s->native_output);
        if (info.error < 0 && s->native_stream) {
            cJSON *event = native_monitor_reply(s, s->native_stream, "The native monitor output stopped.");
            gg_monitor_set_active(s->native_monitor, 0, .5f); s->native_stream = 0;
            if (event) { win_control_send_event(s->control, event); cJSON_Delete(event); }
        }
        cJSON_AddItemToObject(msg, "monitor", native_monitor_reply(s, s->native_stream, info.error < 0 ? "The native monitor output stopped." : NULL));
    }
    num(latency, "count", 0); // Pair matching not implemented; do not invent the 25ms measurement.
    cJSON_AddItemToObject(msg, "lanes", lanes); cJSON_AddItemToObject(msg, "warnings", warnings); cJSON_AddItemToObject(msg, "latency", latency);
    if (win_control_send_event(s->control, msg)) s->send_error = 1;
    cJSON_Delete(msg);
}
static void feed_demo(Server *s, double now) {
    if (!s->simulation || !s->lanes[0] || now < s->start) return;
    uint64_t target = (uint64_t)((now - s->start) * s->rate);
    for (int pass = 0; pass < 4 && s->frames < target; ++pass) {
        unsigned count = (unsigned)(target - s->frames); if (count > DEMO_BLOCK_FRAMES) count = DEMO_BLOCK_FRAMES;
        float samples[DEMO_BLOCK_FRAMES]; double times[DEMO_BLOCK_FRAMES], available[DEMO_BLOCK_FRAMES];
        for (int lane = 0; lane < s->lane_count; ++lane) {
            for (unsigned i = 0; i < count; ++i) {
                double t = (s->frames + i) / s->rate, shifted = t - 0.4 - (lane ? 0.025 : 0);
                double phase = shifted >= 0 ? fmod(shifted, 1.4) : -1, value = 0;
                if (s->lane_count == 1 && phase >= 0 && phase < 1.2) {
                    // Single-input demo: decaying upper partials.
                    // The original two-lane oscillator below is a calibration signal.
                    double angle = 2 * M_PI * 82.406889 * phase;
                    for (int k = 0; k < 12; ++k)
                        value += sin((k + 1) * angle + .17 * k) * exp(-phase * (2 + .65 * k)) / (k + 1);
                    value *= .24 * fmin(1, phase / .003) * fmin(1, (1.2 - phase) / .025);
                } else if (phase >= 0 && phase < 0.65) {
                    double env = fmin(1, phase / 0.001) * exp(-phase * 7);
                    value = env * (0.35 * sin(2 * M_PI * 82.406889 * phase) + 0.16 * sin(2 * M_PI * 164.813778 * phase) + 0.07 * sin(2 * M_PI * 247.220667 * phase));
                    if (lane) value *= 0.75;
                }
                samples[i] = (float)value; times[i] = s->start + t; available[i] = now;
            }
            if (lane == 0) {
                monitor_block(s, samples, times, count, s->frames, now);
                record_block(s, samples, times, available, count, NULL);
            }
            if (!streaming_analyzer_feed(s->lanes[lane], samples, times, available, count, emit_onset, emit_pitch, &s->contexts[lane])) { s->send_error = 1; return; }
        }
        s->frames += count;
    }
}
static void stop_with_error(Server *s, const char *reason) {
    stop_demo(s);
    cJSON *message = fail(reason);
    if (!message || win_control_send_event(s->control, message)) s->send_error = 1;
    cJSON_Delete(message);
}
static void stop_with_input_error(Server *s, const char *reason, const char *message,
                                  int32_t error, const WinCapturePacket *packet) {
    // Preserve the rejected packet before closing the worker/recording. A clock
    // warning, a position gap and a device failure require different repairs.
    WinCapturePacket pending;
    uint32_t queued = s->worker ? win_capture_worker_pending_packet(s->worker, &pending) : 0;
    if (!packet && queued) packet = &pending;
    cJSON *event = fail(message), *details = cJSON_CreateObject();
    if (event && details) {
        text(details, "reason", reason); num(details, "hresult", (double)(uint32_t)error);
        num(details, "queued_packets", queued);
        capture_health_json(details, s);
        text(details, "session_id", s->session); num(details, "received_frames", (double)s->frames);
        num(details, "expected_device_frame", (double)s->next_device_frame);
        nullable_num(details, "previous_last_sample_seconds", s->last_sample);
        nullable_num(details, "previous_sample_period_seconds", s->sample_period);
        if (packet) {
            num(details, "device_frame", (double)packet->device_frame);
            num(details, "raw_device_frame", (double)packet->raw_device_frame);
            num(details, "frames", packet->frames); num(details, "capture_flags", packet->flags);
            json_bool(details, "timestamp_recovered", packet->timestamp_recovered);
            text(details, "clock_failure_reason", packet->clock_failure_reason);
            nullable_num(details, "raw_qpc_seconds", packet->driver_qpc_seconds);
            if (s->format.exclusive) nullable_num(details, "capture_first_frame_qpc_seconds", packet->raw_sample_seconds);
            nullable_num(details, "available_seconds", packet->available_seconds);
            nullable_num(details, "mapped_sample_seconds", packet->sample_seconds);
            nullable_num(details, "mapped_period_seconds", packet->sample_period_seconds);
            nullable_num(details, "raw_residual_seconds", packet->clock_residual_seconds);
            nullable_num(details, "mapped_boundary_gap_seconds", s->frames ?
                packet->sample_seconds - s->last_sample - s->sample_period : NAN);
        }
        cJSON_AddItemToObject(event, "diagnostics", details); details = NULL;
        if (s->events_path && !s->recording_failure_pending) {
            cJSON *record = cJSON_Duplicate(event, 1);
            if (record) {
                cJSON_ReplaceItemInObjectCaseSensitive(record, "type", cJSON_CreateString("input_error"));
                int32_t saved = recording_event(s, record); cJSON_Delete(record);
                if (saved) defer_recording_failure(s, saved);
            }
        }
    }
    cJSON_Delete(details);
    stop_demo(s);
    if (!event || win_control_send_event(s->control, event)) s->send_error = 1;
    cJSON_Delete(event);
}
// Return 1 on exhausting the per-turn drain budget so queued packets can continue immediately.
static int feed_real(Server *s) {
    if (s->simulation || !s->worker || !s->lanes[0]) return 0;
    for (int j = 0; j < 16; ++j) {
        WinCapturePacket packet;
        int32_t status = win_capture_worker_read(s->worker, s->capture_samples, s->format.buffer_frames, &packet);
        if (status < 0) {
            const char *reason = status == HRESULT_FROM_WIN32(ERROR_BUFFER_OVERFLOW) ? "capture_queue_overflow" :
                (status == AUDCLNT_E_DEVICE_INVALIDATED || status == HRESULT_FROM_WIN32(ERROR_DEVICE_NOT_CONNECTED)) ?
                "device_invalidated" : "capture_read_failed";
            stop_with_input_error(s, reason, "吉他输入设备读取失败，采集已停止。请在设置中刷新设备并重试采集。", status, NULL); return 0;
        }
        if (!status) return 0;
        const char *reason = packet.clock_failure_reason;
        if (!reason && s->frames && packet.device_frame != s->next_device_frame) reason = "device_position_gap";
        if (!reason && s->frames && (packet.flags & AUDCLNT_BUFFERFLAGS_DATA_DISCONTINUITY)) reason = "driver_discontinuity";
        if (!reason && (packet.flags & AUDCLNT_BUFFERFLAGS_TIMESTAMP_ERROR) && !packet.timestamp_recovered) reason = "timestamp_unverified";
        if (!reason && (!isfinite(packet.sample_seconds) || !isfinite(packet.sample_period_seconds) ||
                       packet.sample_period_seconds <= 0 || packet.clock_discontinuity)) reason = "clock_mapping_failed";
        if (!reason && s->frames && fabs(packet.sample_seconds - s->last_sample - s->sample_period) > 0.001) reason = "mapped_boundary_gap";
        if (reason) {
            stop_with_input_error(s, reason, "吉他输入的样本或时间信息无法确认连续，采集已停止。请在设置中刷新设备并重试采集。", 0, &packet); return 0;
        }
        CaptureTiming *timing = &s->capture_timing;
        double now = clock_now(NULL);
        if (timing->last_packet_started > 0)
            timing->max_packet_start_gap_ms = fmax(timing->max_packet_start_gap_ms,
                (now - timing->last_packet_started) * 1000);
        timing->last_packet_started = now;
        for (uint32_t i = 0; i < packet.frames; ++i) {
            s->sample_times[i] = packet.sample_seconds + i * packet.sample_period_seconds;
            s->available_times[i] = packet.available_seconds;
        }
        s->last_sample = s->sample_times[packet.frames - 1];
        s->next_device_frame = packet.device_frame + packet.frames;
        s->sample_period = packet.sample_period_seconds; s->clock_residual = packet.clock_residual_seconds;
        s->clock_rate_estimated = packet.clock_rate_estimated;
        s->last_packet_frames = packet.frames;
        monitor_block(s, s->capture_samples, s->sample_times, packet.frames, packet.device_frame, packet.available_seconds);
        if (s->recording) {
            double start = clock_now(NULL);
            record_block(s, s->capture_samples, s->sample_times, s->available_times, packet.frames, &packet);
            timing->max_record_block_ms = fmax(timing->max_record_block_ms, (clock_now(NULL) - start) * 1000);
        }
        double analysis_cpu_start = thread_cpu_ms();
        double analysis_start = clock_now(NULL);
        // Bound gate observations to less than one analysis hop while a score query is pending.
        uint32_t stride = polyphonic_witness_has_queries(s->polyphonic_witness) ? 128 : packet.frames;
        for (uint32_t offset = 0; offset < packet.frames; offset += stride) {
            uint32_t n = packet.frames - offset < stride ? packet.frames - offset : stride;
            if (!streaming_analyzer_feed(s->lanes[0], s->capture_samples + offset, s->sample_times + offset,
                                         s->available_times + offset, n, emit_onset, emit_pitch, &s->contexts[0])) {
                stop_with_error(s, "Windows input analysis failed."); return 0;
            }
            if (s->polyphonic_witness) {
                const StreamingPitch *pitch = streaming_analyzer_latest(s->lanes[0]);
                const PortableNoiseGate *gate = streaming_analyzer_gate(s->lanes[0]);
                if (pitch && gate) {
                    polyphonic_witness_feed(s->polyphonic_witness, s->capture_samples + offset,
                        s->sample_times + offset, s->available_times + offset, n, pitch->discontinuities,
                        gate->is_open && !gate->calibrating);
                    polyphonic_witness_send_onset(s->polyphonic_witness, pitch->onset_id, pitch->onset_host_seconds);
                }
            }
        }
        double analysis_elapsed = (clock_now(NULL) - analysis_start) * 1000;
        if (analysis_elapsed > timing->max_analyze_packet_ms) {
            timing->max_analyze_packet_ms = analysis_elapsed;
            // Sample CPU only for the same packet as the wall-clock maximum.
            // Windows thread accounting is coarse for short packets.
            timing->max_analyze_packet_cpu_ms = analysis_elapsed >= 20 ? thread_cpu_ms() - analysis_cpu_start : NAN;
        }
        s->frames += packet.frames;
    }
    return 1;
}
int main(int argc, char **argv) {
    uint16_t port = 0; uint32_t parent = 0; const char *token = NULL;
    for (int i = 1; i + 1 < argc; ++i) {
        if (!strcmp(argv[i], "--client-port")) port = (uint16_t)strtoul(argv[++i], NULL, 10);
        else if (!strcmp(argv[i], "--token")) token = argv[++i];
        else if (!strcmp(argv[i], "--parent-pid")) parent = (uint32_t)strtoul(argv[++i], NULL, 10);
    }
    HRESULT com = CoInitializeEx(NULL, COINIT_MULTITHREADED);
    if (FAILED(com)) return 1;
    Server s = {.monitor_socket = INVALID_SOCKET}; int32_t error = 0;
    s.effects = gg_effects_create();
    s.control = win_control_open(port, token, parent, handler, &s, clock_now, NULL, &error);
    if (!s.control) { fprintf(stderr, "control open failed 0x%08lx\n", (unsigned long)error); CoUninitialize(); return 1; }
    cJSON *hello = devices_json(&s);
    if (!hello) { win_control_close(s.control); CoUninitialize(); return 1; }
    if (win_control_send_event(s.control, hello)) { cJSON_Delete(hello); win_control_close(s.control); CoUninitialize(); return 1; }
    cJSON_Delete(hello);
    while (!s.quit && !s.send_error && win_control_state(s.control) == WIN_CONTROL_RUNNING) {
        double control_start = clock_now(NULL);
        for (int i = 0; i < 32; ++i) {
            int32_t result = win_control_poll(s.control);
            if (result < 0) { s.send_error = 1; break; }
            // Several knob edits can already be waiting in the control socket.
            // Drain arrived audio between edits, instead of after the whole batch.
            if (!result || win_capture_worker_pending_packet(s.worker, NULL)) break;
        }
        double now = clock_now(NULL); feed_demo(&s, now);
        if (s.worker && s.capture_timing.last_packet_started > 0)
            s.capture_timing.max_control_ms = fmax(s.capture_timing.max_control_ms, (now - control_start) * 1000);
        int drain_again = feed_real(&s);
        double maintenance_start = clock_now(NULL);
        poll_recording(&s);
        poll_polyphonic_witness(&s);
        apply_pending_modes(&s);
        if (now - s.last_frame >= 1.0 / 30) { s.last_frame = now; publish_frame(&s, now); }
        if (s.worker)
            s.capture_timing.max_maintenance_ms = fmax(s.capture_timing.max_maintenance_ms,
                (clock_now(NULL) - maintenance_start) * 1000);
        if (drain_again) continue;
        if (!s.worker) {
            // Windows may stretch a 1 ms sleep beyond the duration of a
            // complete demo batch. Drain due samples before sleeping.
            if (s.simulation && s.lane_count == 1 &&
                (clock_now(NULL) - s.start) * s.rate >= s.frames + DEMO_BLOCK_FRAMES) continue;
            Sleep(1);
            continue;
        }
        int32_t waited = win_capture_worker_wait(s.worker, 1);
        if (waited < 0) stop_with_input_error(&s, "capture_wait_failed", "吉他输入队列等待失败，请重新启动采集。", waited, NULL);
    }
    stop_demo(&s); cJSON_free(s.effects_json); gg_effects_destroy(s.effects); cJSON_Delete(s.last_recording); win_control_close(s.control); CoUninitialize(); return s.send_error ? 1 : 0;
}
