#include "noise_gate.h"
#include <math.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

void portable_gate_calibrate(PortableNoiseGate *g) {
    ++g->calibration_id;
    g->elapsed = 0; g->level_count = 0; g->calibrating = true;
    g->calibrated = false; g->is_open = false; g->below_close_seconds = 0;
    g->unvoiced_seconds = 0; g->has_last_unvoiced = false;
}
void portable_gate_init(PortableNoiseGate *g, double manual_db, bool automatic, double margin_db) {
    memset(g, 0, sizeof(*g));
    g->manual_db = manual_db; g->automatic = automatic; g->margin_db = margin_db; g->floor_db = -80;
    if (automatic) portable_gate_calibrate(g);
}
void portable_gate_destroy(PortableNoiseGate *g) { free(g->levels); g->levels = NULL; g->level_count = g->level_capacity = 0; }
void portable_gate_configure(PortableNoiseGate *g, double manual_db, bool automatic,
                             double margin_db, bool recalibrate) {
    bool newly_automatic = automatic && !g->automatic;
    g->manual_db = manual_db; g->automatic = automatic; g->margin_db = margin_db;
    g->is_open = false; g->below_close_seconds = 0; g->unvoiced_seconds = 0; g->has_last_unvoiced = false;
    if (newly_automatic || recalibrate) portable_gate_calibrate(g);
    else if (!automatic) { g->calibrating = false; g->level_count = 0; }
}
double portable_gate_effective_db(const PortableNoiseGate *g) {
    return g->automatic ? fmin(-12, fmax(-80, g->floor_db + g->margin_db)) : g->manual_db;
}
double portable_gate_closing_db(const PortableNoiseGate *g) {
    double effective = portable_gate_effective_db(g);
    return g->automatic && g->calibrated ? fmin(effective, fmax(g->floor_db + 1.5, effective - 6)) : fmax(-96, effective - 6);
}
double portable_gate_analysis_threshold_db(const PortableNoiseGate *g) { return g->is_open ? -120 : portable_gate_effective_db(g); }
static int compare_levels(const void *a, const void *b) {
    double x = *(const double *)a, y = *(const double *)b;
    return (x > y) - (x < y);
}
bool portable_gate_observe(PortableNoiseGate *g, double db, bool voiced, double duration) {
    if (!isfinite(db)) return true;
    double bounded = fmin(0, fmax(-120, db));
    if (g->calibrating) {
        if (g->level_count == g->level_capacity) {
            size_t capacity = g->level_capacity ? g->level_capacity * 2 : 128;
            if (capacity < g->level_capacity || capacity > SIZE_MAX / sizeof(double)) return false;
            double *levels = realloc(g->levels, capacity * sizeof(double));
            if (!levels) return false;
            g->levels = levels; g->level_capacity = capacity;
        }
        g->levels[g->level_count++] = bounded;
        g->elapsed += duration;
        if (g->elapsed >= 2) {
            qsort(g->levels, g->level_count, sizeof(double), compare_levels);
            double position = (g->level_count - 1) * 0.2;
            size_t lower = (size_t)position, upper = lower + 1 < g->level_count ? lower + 1 : lower;
            g->floor_db = g->levels[lower] + (g->levels[upper] - g->levels[lower]) * (position - lower);
            g->level_count = 0; g->calibrating = false; g->calibrated = true;
            if (!g->automatic) g->manual_db = fmin(-12, fmax(-80, g->floor_db + g->margin_db));
        }
    } else if (g->automatic && g->calibrated) {
        if (voiced) { g->unvoiced_seconds = 0; g->has_last_unvoiced = false; }
        else {
            if (g->has_last_unvoiced && fabs(bounded - g->last_unvoiced_db) <= 3)
                g->unvoiced_seconds = fmin(1, g->unvoiced_seconds + duration);
            else g->unvoiced_seconds = 0;
            g->last_unvoiced_db = bounded; g->has_last_unvoiced = true;
            if (bounded <= g->floor_db) g->floor_db += (bounded - g->floor_db) * (1 - exp(-duration / 3));
            else if (g->unvoiced_seconds >= 0.5) g->floor_db += (bounded - g->floor_db) * (1 - exp(-duration / 0.8));
        }
    }
    if (g->calibrating) { g->is_open = false; return true; }
    if (!g->is_open) {
        if (bounded >= portable_gate_effective_db(g)) { g->is_open = true; g->below_close_seconds = 0; }
    } else if (bounded >= portable_gate_closing_db(g)) g->below_close_seconds = 0;
    else {
        g->below_close_seconds += duration;
        if (g->below_close_seconds >= 0.12) { g->is_open = false; g->below_close_seconds = 0; }
    }
    return true;
}
