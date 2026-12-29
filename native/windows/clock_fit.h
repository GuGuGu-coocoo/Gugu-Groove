// Device-frame/QPC estimates. These are not raw capture timestamps and do not
// measure physical input latency.
#pragma once
#include <stdbool.h>
#include <stdint.h>

enum { WIN_CLOCK_FIT_CAPACITY = 128 };
typedef struct {
    double x[WIN_CLOCK_FIT_CAPACITY], y[WIN_CLOCK_FIT_CAPACITY];
    unsigned count, next;
    uint32_t rate;
    uint64_t anchor_frame, expected_next_frame;
    double anchor_qpc;
    bool anchored;
} WinClockFit;
typedef struct {
    bool ready;
    unsigned anchors, inliers;
    double estimated_qpc_seconds, slope, rms_residual_seconds;
} WinClockEstimate;

void win_clock_fit_init(WinClockFit *fit, uint32_t actual_rate);
// Called on the consumer, not a capture callback. A flagged discontinuity,
// invalid timestamp or noncontiguous device position discards the old segment.
// False means this packet is unsuitable as an anchor; it is never silently fixed.
bool win_clock_fit_add(WinClockFit *fit, uint64_t device_frame, uint32_t frame_count,
                       double raw_qpc_seconds, bool timestamp_valid, bool discontinuity,
                       WinClockEstimate *estimate);

typedef struct {
    WinClockFit fit;
    bool anchored, rate_estimated;
    double next_seconds, period_seconds;
    uint64_t expected_next_frame;
} WinSampleClock;
typedef struct {
    double first_seconds, period_seconds, raw_residual_seconds;
    bool rate_estimated;
    const char *failure_reason;
} WinSampleTime;
void win_sample_clock_init(WinSampleClock *clock, uint32_t nominal_rate);
// Check raw timestamps at the negotiated rate. A slewing timeline must
// never veto the independent observations it needs to finish correcting.
bool win_clock_raw_packet_available(uint32_t rate, uint32_t frames, double raw_seconds, double available_seconds);
// Consumer-side only. Invalid or causally impossible raw timestamps are not
// independent anchors. A consumer may withhold complete PCM and back-validate
// it with add_recovered; true missing input is never interpolated. Contiguous
// mapped packets share one exact boundary while rate/phase follow the fit.
bool win_sample_clock_add(WinSampleClock *clock, uint64_t device_frame, uint32_t frames,
                          double raw_seconds, double available_seconds,
                          bool timestamp_valid, bool discontinuity, WinSampleTime *out);
// A later reliable packet must first verify the intervening PCM positions and
// causal availability. period_limit is the whole verified window's common
// upper bound (INFINITY for no extra bound). Recovery also limits its positive
// period to each packet's availability; impossible bounds fail explicitly.
// Estimated packets advance the timeline, not the raw-QPC regression. They
// never manufacture missing frames.
bool win_sample_clock_add_recovered(WinSampleClock *clock, uint64_t device_frame, uint32_t frames,
                                    double recovered_first_seconds, double available_seconds, double period_limit,
                                    WinSampleTime *out);
