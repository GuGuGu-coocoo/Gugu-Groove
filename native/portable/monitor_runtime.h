#pragma once
#include <stddef.h>
#include <stdint.h>

typedef struct GGMonitor GGMonitor;
enum {
    GG_MONITOR_CLOCK_SAMPLE_TIME_VALID = 1u,
    GG_MONITOR_CLOCK_RATE_HINT_VALID = 2u,
    GG_MONITOR_CLOCK_DISCONTINUITY = 4u
};
typedef struct {
    /* Device sample position normalized to client PCM frames, paired with its
     * original device/host timestamp. Never substitute a request counter. */
    double sample_frame, sample_host_seconds;
    /* Capture availability / render request on the same monotonic host clock. */
    double callback_host_seconds;
    /* Advisory frames/second, e.g. nominal / valid Core Audio rate scalar.
     * A valid hint can still have startup model error; it is not authoritative. */
    double effective_rate_hint;
    /* Actual capture packet / render engine cycle, not endpoint capacity or a
     * variable WASAPI padding top-up count. */
    uint32_t period_frames, flags;
} GGMonitorClockObservation;
typedef struct {
    uint64_t input_frames, output_frames, dropped_input_frames, dropped_output_frames;
    uint64_t underrun_frames, input_queue_frames, output_queue_frames, processed_frames;
    double input_rate, output_rate, correction_ppm, max_process_ms;
    uint32_t active, realtime_scheduling;
    /* Startup silence remains included in underrun_frames. */
    uint64_t requested_frames, startup_silent_frames;
    double input_effective_rate, output_effective_rate, clock_uncertainty_ppm;
    double reserve_frames, max_ready_delay_ms;
    uint32_t clock_ready;
    /* Worker filter delay: anti-alias FIR group delay or device-clocked
     * fractional interpolation lookahead. Excludes device/queue latency. */
    double resampling_filter_delay_ms;
} GGMonitorStats;

/* One capture producer, one output consumer, and one control thread. Lifetime
 * encloses both device callbacks: stop devices before destroying the runtime.
 * Callbacks only copy/count/wake; DSP and rate matching run on its worker. */
GGMonitor *gg_monitor_create(double input_rate);
void gg_monitor_destroy(GGMonitor *monitor);
void gg_monitor_push(GGMonitor *monitor, const float *samples, uint32_t count);
/* One producer per direction. Callbacks only publish numeric observations;
 * the worker estimates clocks and scheduling margins. Publish capture clocks
 * even while monitoring is inactive, without queuing muted-page PCM. */
void gg_monitor_observe_input_clock(GGMonitor *monitor, const GGMonitorClockObservation *observation);
void gg_monitor_observe_output_clock(GGMonitor *monitor, const GGMonitorClockObservation *observation);
/* output_rate is the actual negotiated render rate, never a requested rate.
 * Device-clocked fractional conversion uses a short windowed sinc. Its
 * fixed lookahead keeps integer and fractional positions on one timeline.
 * Untimed cross-rate PCM retains its two-sample-lookahead cubic response.
 * Downsampling that can alias into the 0..20 kHz reference band applies a
 * causal anti-alias FIR followed by cubic interpolation.
 * Untimed locked same-rate audio retains in-range samples without this lookahead;
 * timed routes adapt scheduling reserve and fade in once per new stream.
 * The worker bounds physical PCM only after effects, gain and conversion. */
void gg_monitor_render(GGMonitor *monitor, float *mono, uint32_t frames, double output_rate);
void gg_monitor_set_output_rate(GGMonitor *monitor, double output_rate);
/* Map the normalized fader to an amplitude multiplier before applying it. */
float gg_monitor_gain_for_level(float level);
void gg_monitor_set_active(GGMonitor *monitor, int active, float gain);
/* Apply validated 0..1 output attenuation without reconfiguring the route. */
void gg_monitor_set_master_volume(GGMonitor *monitor, float volume);
int gg_monitor_configure_json(GGMonitor *monitor, const char *json, char *error, size_t capacity);
GGMonitorStats gg_monitor_stats(GGMonitor *monitor);
