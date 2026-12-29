#include "clock_fit.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

void win_clock_fit_init(WinClockFit *fit, uint32_t actual_rate) {
    memset(fit, 0, sizeof(*fit)); fit->rate = actual_rate;
}
static int compare_double(const void *a, const void *b) {
    double x = *(const double *)a, y = *(const double *)b;
    return (x > y) - (x < y);
}
static bool regress(const WinClockFit *f, const bool *use, double *offset, double *slope, unsigned *included) {
    double mx = 0, my = 0; unsigned n = 0;
    for (unsigned i = 0; i < f->count; ++i) if (!use || use[i]) { mx += f->x[i]; my += f->y[i]; ++n; }
    if (n < 2) return false;
    mx /= n; my /= n;
    double xx = 0, xy = 0;
    for (unsigned i = 0; i < f->count; ++i) if (!use || use[i]) {
        double x = f->x[i] - mx; xx += x * x; xy += x * (f->y[i] - my);
    }
    if (xx <= 1e-16) return false;
    *slope = xy / xx; *offset = my - *slope * mx; *included = n;
    return isfinite(*offset) && isfinite(*slope);
}
bool win_clock_fit_add(WinClockFit *f, uint64_t device_frame, uint32_t frame_count,
                       double qpc, bool timestamp_valid, bool discontinuity, WinClockEstimate *out) {
    if (!f || !out) return false;
    memset(out, 0, sizeof(*out));
    out->estimated_qpc_seconds = out->slope = out->rms_residual_seconds = NAN;
    if (!f->rate || !frame_count || !timestamp_valid || discontinuity || !isfinite(qpc) ||
        UINT64_MAX - device_frame < frame_count || (f->anchored && device_frame != f->expected_next_frame)) {
        uint32_t rate = f->rate; win_clock_fit_init(f, rate); return false;
    }
    if (!f->anchored) { f->anchored = true; f->anchor_frame = device_frame; f->anchor_qpc = qpc; }
    double x = (double)(device_frame - f->anchor_frame) / f->rate;
    double y = qpc - f->anchor_qpc;
    f->x[f->next] = x; f->y[f->next] = y;
    f->next = (f->next + 1) % WIN_CLOCK_FIT_CAPACITY;
    if (f->count < WIN_CLOCK_FIT_CAPACITY) ++f->count;
    f->expected_next_frame = device_frame + frame_count;
    out->anchors = f->count;
    if (f->count < 30) return true;
    double offset = 0, slope = 0, residuals[WIN_CLOCK_FIT_CAPACITY]; unsigned n = 0;
    if (!regress(f, NULL, &offset, &slope, &n)) return true;
    if (slope <= 0) { uint32_t rate = f->rate; win_clock_fit_init(f, rate); return false; }
    for (unsigned i = 0; i < f->count; ++i) residuals[i] = fabs(f->y[i] - offset - slope * f->x[i]);
    qsort(residuals, f->count, sizeof(double), compare_double);
    double median = residuals[f->count / 2];
    // A research heuristic: report both fitted residual and inlier count.
    double cutoff = fmax(0.002, 4 * median);
    bool use[WIN_CLOCK_FIT_CAPACITY];
    for (unsigned i = 0; i < f->count; ++i) use[i] = fabs(f->y[i] - offset - slope * f->x[i]) <= cutoff;
    if (!regress(f, use, &offset, &slope, &n)) return true;
    if (slope <= 0) { uint32_t rate = f->rate; win_clock_fit_init(f, rate); return false; }
    double residual_sq = 0, min_x = INFINITY, max_x = -INFINITY;
    for (unsigned i = 0; i < f->count; ++i) if (use[i]) {
        double residual = f->y[i] - offset - slope * f->x[i];
        residual_sq += residual * residual; min_x = fmin(min_x, f->x[i]); max_x = fmax(max_x, f->x[i]);
    }
    if (n < 24 || max_x - min_x < 0.25) return true;
    out->ready = true; out->inliers = n; out->slope = slope;
    out->rms_residual_seconds = sqrt(residual_sq / n);
    out->estimated_qpc_seconds = f->anchor_qpc + offset + slope * x;
    return true;
}

void win_sample_clock_init(WinSampleClock *clock, uint32_t nominal_rate) {
    memset(clock, 0, sizeof(*clock)); win_clock_fit_init(&clock->fit, nominal_rate);
}
bool win_clock_raw_packet_available(uint32_t rate, uint32_t frames, double raw, double available) {
    return rate && frames && isfinite(raw) && raw > 0 && isfinite(available) &&
        raw + (frames - 1.0) / rate <= available;
}
static void clear_sample_time(WinSampleTime *out) {
    memset(out, 0, sizeof(*out));
    out->first_seconds = out->period_seconds = out->raw_residual_seconds = NAN;
}
static bool sample_failure(WinSampleClock *clock, WinSampleTime *out, const char *reason) {
    uint32_t rate = clock->fit.rate; win_sample_clock_init(clock, rate);
    out->failure_reason = reason; return false;
}
bool win_sample_clock_add(WinSampleClock *clock, uint64_t frame, uint32_t frames,
                          double raw, double available, bool valid,
                          bool discontinuity, WinSampleTime *out) {
    clear_sample_time(out);
    if (!clock->fit.rate || !frames || UINT64_MAX - frame < frames)
        return sample_failure(clock, out, "clock_invalid_frame_count");
    if (!isfinite(available)) return sample_failure(clock, out, "clock_invalid_availability");
    if (clock->anchored && frame != clock->expected_next_frame)
        return sample_failure(clock, out, "device_frame_gap");
    if (clock->anchored && discontinuity)
        return sample_failure(clock, out, "driver_data_discontinuity");
    if (!valid || !isfinite(raw) || raw <= 0)
        return sample_failure(clock, out, "clock_timestamp_unavailable");
    double period = 1.0 / clock->fit.rate;
    // A future raw packet is not an independent clock anchor. In particular,
    // clamping its startup tail to availability makes the next queued packet
    // appear discontinuous when GetBuffer returns within one sample period.
    if (!win_clock_raw_packet_available(clock->fit.rate, frames, raw, available))
        return sample_failure(clock, out, "clock_waiting_for_anchor");
    WinClockEstimate estimate;
    if (!win_clock_fit_add(&clock->fit, frame, frames, raw,
            valid && raw > 0, discontinuity && clock->anchored, &estimate)) {
        return sample_failure(clock, out, "clock_fit_invalid");
    }
    if (!clock->anchored) {
        clock->next_seconds = raw;
        clock->anchored = true;
    }
    double first = clock->next_seconds;
    if (estimate.ready) {
        // Rate follows the rolling device/QPC regression. Phase approaches it
        // over two seconds, without re-anchoring or jumping packet boundaries.
        period *= estimate.slope + (estimate.estimated_qpc_seconds - first) / 2.0;
    }
    if (frames > 1) period = fmin(period, (available - first) / (frames - 1.0));
    if (!isfinite(period) || period <= 0 || first > available) {
        return sample_failure(clock, out, "clock_availability_conflict");
    }
    out->first_seconds = first; out->period_seconds = period;
    out->raw_residual_seconds = raw - first; out->rate_estimated = estimate.ready;
    clock->next_seconds = first + frames * period;
    clock->period_seconds = period; clock->expected_next_frame = frame + frames;
    clock->rate_estimated = estimate.ready;
    return true;
}
bool win_sample_clock_add_recovered(WinSampleClock *clock, uint64_t frame, uint32_t frames,
                                    double recovered_first, double available, double period_limit,
                                    WinSampleTime *out) {
    clear_sample_time(out);
    if (!clock->fit.rate || !frames || UINT64_MAX - frame < frames)
        return sample_failure(clock, out, "clock_invalid_frame_count");
    if (clock->anchored && frame != clock->expected_next_frame)
        return sample_failure(clock, out, "device_frame_gap");
    double period = fmin(clock->anchored ? clock->period_seconds : 1.0 / clock->fit.rate, period_limit);
    double first = clock->anchored ? clock->next_seconds : recovered_first;
    // Recovery has the same independent availability constraint as ordinary
    // packets. A small phase lead must slew this packet's positive period,
    // rather than leave already-received PCM waiting forever for a later QPC.
    if (frames > 1 && isfinite(first) && isfinite(available))
        period = fmin(period, (available - first) / (frames - 1.0));
    if (isnan(period_limit) || period_limit <= 0 || !isfinite(first) || !isfinite(period) || period <= 0 || !isfinite(available) || first > available ||
        first + (frames - 1.0) * period > available)
        return sample_failure(clock, out, "clock_availability_conflict");
    out->first_seconds = first; out->period_seconds = period;
    out->rate_estimated = clock->rate_estimated;
    clock->anchored = true; clock->next_seconds = first + frames * period;
    clock->period_seconds = period; clock->expected_next_frame = frame + frames;
    // The next independent anchor must account for every received PCM frame,
    // but these back-validated times are not new independent QPC observations.
    if (clock->fit.anchored) clock->fit.expected_next_frame = frame + frames;
    return true;
}
