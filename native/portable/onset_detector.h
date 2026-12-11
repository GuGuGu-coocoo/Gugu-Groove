// Portable counterpart of native/Sources/Onset.swift. No allocation in feed.
#pragma once
#include <stdbool.h>
#include <stdint.h>

enum { PORTABLE_ONSET_BANDS = 10, PORTABLE_ONSET_CHANNELS = 11,
       PORTABLE_ONSET_BINS = 20, PORTABLE_ONSET_FALL_BINS = 128,
       PORTABLE_ONSET_FALL_BLOCK = 16,
       PORTABLE_ONSET_FALL_BLOCKS = PORTABLE_ONSET_FALL_BINS / PORTABLE_ONSET_FALL_BLOCK };
typedef enum { PORTABLE_ONSET_ENERGY, PORTABLE_ONSET_BAND, PORTABLE_ONSET_DAMPED, PORTABLE_ONSET_PERIODIC } PortableOnsetReason;
typedef struct {
    double time, available_time, strength, energy_db, gate_db, novelty;
    int band;
    PortableOnsetReason reason;
} PortableOnset;
typedef struct { double b0, b2, a1, a2, x1, x2, y1, y2; } PortableOnsetBand;
typedef struct {
    PortableOnsetBand filters[PORTABLE_ONSET_BANDS];
    double sums[PORTABLE_ONSET_CHANNELS], energies[PORTABLE_ONSET_CHANNELS * PORTABLE_ONSET_BINS];
    double energy_sums[PORTABLE_ONSET_CHANNELS], baselines[PORTABLE_ONSET_CHANNELS], peaks[PORTABLE_ONSET_CHANNELS];
    double delayed[PORTABLE_ONSET_CHANNELS * 6], current[PORTABLE_ONSET_CHANNELS];
    double recent_falls[PORTABLE_ONSET_CHANNELS * PORTABLE_ONSET_FALL_BINS];
    double fall_block_peaks[PORTABLE_ONSET_CHANNELS * PORTABLE_ONSET_FALL_BLOCKS];
    double crossing_history[PORTABLE_ONSET_BINS], crossing_sum, zero_crossing_rate, previous_sample;
    int fall_cursor, crossings, cursor, delay_cursor, count, target_count;
    double fractional_bin, configured_rate, configured_gate_db, gate_energy, bin_time;
    double last_onset, damping_at, damping_low, notch_since, notch_at, quiet_since, settled_since;
    double minimum_interval, last_rise;
    bool quiet_armed, rise_armed, rapid_attack_enabled;
    int selected_band;
    const char *last_reason;
    uint64_t events, below_gate_bins, suppressed_bins, invalid_bins;
} PortableOnsetDetector;

void portable_onset_init(PortableOnsetDetector *detector);
bool portable_onset_feed(PortableOnsetDetector *detector, float sample, double sample_time,
                         double available_time, double rate, double gate_db, PortableOnset *onset);

const char *portable_onset_reason_name(PortableOnsetReason reason);
