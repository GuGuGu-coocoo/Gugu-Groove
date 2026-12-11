#include "onset_detector.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif
static const double frequencies[PORTABLE_ONSET_BANDS] = {75,110,165,247,370,555,832,1248,1872,2808};
void portable_onset_init(PortableOnsetDetector *d) {
    memset(d, 0, sizeof(*d));
    for (int i = 0; i < PORTABLE_ONSET_CHANNELS; ++i) {
        d->baselines[i] = d->peaks[i] = 1e-12;
        for (int j = 0; j < 6; ++j) d->delayed[i * 6 + j] = 1e-12;
    }
    d->target_count = 44; d->configured_gate_db = NAN; d->bin_time = NAN;
    d->last_onset = d->damping_at = d->notch_since = d->notch_at = d->quiet_since = d->settled_since = -INFINITY;
    d->damping_low = INFINITY; d->quiet_armed = d->rise_armed = true;
    d->selected_band = -1; d->minimum_interval = 0.060; d->last_reason = "warming_up";
    const char *rapid_switch = getenv("GUGU_GROOVE_RAPID_ONSET");
    d->rapid_attack_enabled = !rapid_switch || strcmp(rapid_switch, "0") != 0;
}
static void configure_band(PortableOnsetBand *b, double frequency, double rate) {
    double omega = 2 * M_PI * frequency / rate, alpha = sin(omega) / 4, denom = 1 + alpha;
    b->b0 = alpha / denom; b->b2 = -b->b0; b->a1 = -2 * cos(omega) / denom; b->a2 = (1 - alpha) / denom;
    b->x1 = b->x2 = b->y1 = b->y2 = 0;
}
static double feed_band(PortableOnsetBand *b, double x) {
    double y = b->b0 * x + b->b2 * b->x2 - b->a1 * b->y1 - b->a2 * b->y2;
    b->x2 = b->x1; b->x1 = x; b->y2 = b->y1; b->y1 = y; return y;
}

static double recent_fall_peak(const PortableOnsetDetector *d, int channel, int writing_block) {
    const double *bins = d->recent_falls + channel * PORTABLE_ONSET_FALL_BINS;
    const double *peaks = d->fall_block_peaks + channel * PORTABLE_ONSET_FALL_BLOCKS;
    const double *writing = bins + writing_block * PORTABLE_ONSET_FALL_BLOCK;
    double peak = 0;
    // The block being overwritten includes both old and new bins until its
    // last bin is written. Every other block already has its exact maximum.
    for (int i = 0; i < PORTABLE_ONSET_FALL_BLOCK; ++i) peak = fmax(peak, writing[i]);
    for (int i = 0; i < PORTABLE_ONSET_FALL_BLOCKS; ++i) {
        if (i != writing_block) peak = fmax(peak, peaks[i]);
    }
    return peak;
}
// Compare upper-band energy share over two causal 5 ms windows. A rise of
// the same spectral blend (e.g. beating) cannot on its own end the hold.
static bool rapid_attack_brightness(const PortableOnsetDetector *d, double recent_energy, double prior_energy) {
    double recent_bands = 0, prior_bands = 0;
    for (int channel = 5; channel < PORTABLE_ONSET_CHANNELS; ++channel) {
        for (int back = 1; back <= 5; ++back) {
            int recent = (d->cursor - back + PORTABLE_ONSET_BINS) % PORTABLE_ONSET_BINS;
            int prior = (d->cursor - back - 10 + PORTABLE_ONSET_BINS) % PORTABLE_ONSET_BINS;
            recent_bands += d->energies[channel * PORTABLE_ONSET_BINS + recent];
            prior_bands += d->energies[channel * PORTABLE_ONSET_BINS + prior];
        }
    }
    return recent_bands * prior_energy > 1.6 * prior_bands * recent_energy && recent_bands > 0.015 * recent_energy;
}
bool portable_onset_feed(PortableOnsetDetector *d, float sample, double sample_time,
                         double available_time, double rate, double gate_db, PortableOnset *out) {
    if (!isfinite(rate) || rate <= 0 || !isfinite(gate_db) || !out) return false;
    if (d->configured_rate != rate) {
        d->configured_rate = rate;
        for (int i = 0; i < PORTABLE_ONSET_BANDS; ++i) configure_band(&d->filters[i], frequencies[i], rate);
        d->fractional_bin = rate / 1000;
        d->target_count = (int)fmax(1, (int)d->fractional_bin); d->fractional_bin -= d->target_count;
    }
    if (d->configured_gate_db != gate_db) { d->configured_gate_db = gate_db; d->gate_energy = pow(10, gate_db / 10); }
    if (!d->count) d->bin_time = sample_time;
    double value = isfinite(sample) ? sample : 0;
    if (!isfinite(sample_time) || !isfinite(available_time) || !isfinite(sample)) d->bin_time = NAN;
    if ((value > 0 && d->previous_sample < 0) || (value < 0 && d->previous_sample > 0)) ++d->crossings;
    d->previous_sample = value; d->sums[0] += value * value;
    for (int i = 0; i < PORTABLE_ONSET_BANDS; ++i) {
        double filtered = feed_band(&d->filters[i], value); d->sums[i + 1] += filtered * filtered;
    }
    if (++d->count < d->target_count) return false;
    for (int ch = 0; ch < PORTABLE_ONSET_CHANNELS; ++ch) {
        int offset = ch * PORTABLE_ONSET_BINS + d->cursor;
        double bin_energy = d->sums[ch] / d->count;
        d->energy_sums[ch] += bin_energy - d->energies[offset];
        d->energies[offset] = bin_energy; d->sums[ch] = 0;
        d->current[ch] = fmax(0, d->energy_sums[ch] / PORTABLE_ONSET_BINS);
    }
    double crossing = (double)d->crossings / d->count;
    d->crossing_sum += crossing - d->crossing_history[d->cursor];
    d->crossing_history[d->cursor] = crossing;
    d->zero_crossing_rate = fmax(0, d->crossing_sum / PORTABLE_ONSET_BINS); d->crossings = 0;
    d->count = 0; d->cursor = (d->cursor + 1) % PORTABLE_ONSET_BINS;
    d->fractional_bin += rate / 1000;
    d->target_count = (int)fmax(1, (int)d->fractional_bin); d->fractional_bin -= d->target_count;

    double energy = d->current[0], short_energy = 0, prior_short = 0;
    for (int back = 1; back <= 5; ++back) {
        short_energy += d->energies[(d->cursor - back + PORTABLE_ONSET_BINS) % PORTABLE_ONSET_BINS];
        prior_short += d->energies[(d->cursor - back - 10 + PORTABLE_ONSET_BINS) % PORTABLE_ONSET_BINS];
    }
    short_energy /= 5; prior_short /= 5;
    if (short_energy < d->peaks[0] * 0.035) {
        if (!isfinite(d->notch_since) && prior_short > d->peaks[0] * 0.30) d->notch_since = d->bin_time;
        if (isfinite(d->notch_since) && d->bin_time - d->notch_since >= 0.008) d->notch_at = d->bin_time;
    } else d->notch_since = -INFINITY;
    if (d->bin_time - d->notch_at > 0.040) d->notch_at = -INFINITY;
    double rise = energy / fmax(d->baselines[0], d->gate_energy * 0.1);
    if (energy < d->gate_energy * 0.55) {
        if (!isfinite(d->quiet_since)) d->quiet_since = d->bin_time;
        if (d->bin_time - d->quiet_since >= 0.010) d->quiet_armed = true;
    } else d->quiet_since = -INFINITY;
    if (rise < 1.10) {
        if (!isfinite(d->settled_since)) d->settled_since = d->bin_time;
        if (d->bin_time - d->settled_since >= 0.012) d->rise_armed = true;
    } else d->settled_since = -INFINITY;
    int band_winner = -1; double band_novelty = 0;
    for (int ch = 1; ch < PORTABLE_ONSET_CHANNELS; ++ch) {
        double level = d->current[ch], ref = fmax(d->baselines[ch], d->gate_energy * 0.0004);
        double fast = level / fmax(d->delayed[ch * 6 + d->delay_cursor], d->gate_energy * 0.0004);
        double novelty = level / ref;
        // Lower novelty is accepted only with faster independent growth and
        // the stronger band rise/fall evidence checked below.
        bool novel_band = (novelty > 2.2 && fast > 1.35) || (novelty > 2.0 && fast > 1.5);
        if (level > fmax(d->gate_energy * 0.01, energy * 0.002) && novel_band &&
            level - d->delayed[ch * 6 + d->delay_cursor] > d->peaks[ch] * 0.12 && novelty > band_novelty) {
            band_winner = ch - 1; band_novelty = novelty;
        }
    }
    double dot = 0, current_sq = 0, baseline_sq = 0; int strongest = 1;
    for (int ch = 1; ch < PORTABLE_ONSET_CHANNELS; ++ch) {
        dot += d->current[ch] * d->baselines[ch]; current_sq += d->current[ch] * d->current[ch];
        baseline_sq += d->baselines[ch] * d->baselines[ch];
        if (d->current[ch] > d->current[strongest]) strongest = ch;
    }
    bool changed_shape = dot * dot < current_sq * baseline_sq * 0.9801;
    double fast_rise = energy - d->delayed[d->delay_cursor];
    int writing_block = d->fall_cursor / PORTABLE_ONSET_FALL_BLOCK;
    bool starts_block = d->fall_cursor % PORTABLE_ONSET_FALL_BLOCK == 0;
    for (int ch = 0; ch < PORTABLE_ONSET_CHANNELS; ++ch) {
        double delta = d->current[ch] - d->delayed[ch * 6 + d->delay_cursor];
        double fall = fmax(0, -delta);
        int block_index = ch * PORTABLE_ONSET_FALL_BLOCKS + writing_block;
        d->recent_falls[ch * PORTABLE_ONSET_FALL_BINS + d->fall_cursor] = fall;
        d->fall_block_peaks[block_index] = starts_block ? fall : fmax(d->fall_block_peaks[block_index], fall);
    }
    d->fall_cursor = (d->fall_cursor + 1) % PORTABLE_ONSET_FALL_BINS;
    double recent_fall = recent_fall_peak(d, 0, writing_block);
    // Harmonic beating can rise ~30% faster than its last local fall.
    // Require a distinct new attack, rather than that smooth recovery.
    bool abrupt_rise = fast_rise > recent_fall * 1.5;
    // Overlapping picks can keep the slow reference high. A smaller rise over
    // that reference needs a larger, more asymmetric short rise, not merely
    // another smooth maximum of the ringing string. The separate 5 ms jump
    // rejects a slow cancellation release hidden by the 20 ms envelope.
    bool rearticulation = rise > 1.25 && fast_rise > d->peaks[0] * 0.20 && fast_rise > recent_fall * 1.7 &&
        short_energy > prior_short * 3;
    bool full_attack = d->quiet_armed || (d->rise_armed &&
        ((rise > 1.5 && fast_rise > d->peaks[0] * 0.12 && abrupt_rise) || rearticulation));
    if (energy < d->delayed[d->delay_cursor] * 0.55 && energy < d->peaks[0] * 0.4 && d->bin_time - d->last_onset >= d->minimum_interval) {
        if (!isfinite(d->damping_at)) { d->damping_at = d->bin_time; d->damping_low = energy; }
    }
    if (isfinite(d->damping_at)) {
        // A falling/settling tail can reach its trough well after the initial
        // drop. Bound recovery from that trough, not from the first fall.
        if (energy < d->damping_low) { d->damping_low = energy; d->damping_at = d->bin_time; }
        // Low residual ringing is still part of the damping trough. Keep its
        // recovery evidence current while it stays far below the older note.
        if (energy <= d->damping_low * 4 && energy <= d->peaks[0] * 0.05) d->damping_at = d->bin_time;
        if (d->bin_time - d->damping_at > 0.060) { d->damping_at = -INFINITY; d->damping_low = INFINITY; }
    }
    int tail = strongest + 3 < PORTABLE_ONSET_CHANNELS - 2 ? strongest + 3 : PORTABLE_ONSET_CHANNELS - 2;
    bool harmonic_recovery = d->current[tail] * d->current[tail] > d->current[tail - 1] * d->current[tail + 1] * 1.02;
    double damping_rise = d->peaks[0] * 0.08;
    // A deep mute followed by a softer pick need not regain a fixed share of
    // the older loud note. Require an abrupt rise relative to that actual trough.
    if (d->damping_low < d->peaks[0] * 0.035) damping_rise = fmin(damping_rise, d->damping_low * 2);
    bool damped = (changed_shape || harmonic_recovery || isfinite(d->notch_at)) && isfinite(d->damping_at) &&
        d->bin_time - d->damping_at >= 0.004 && energy > d->damping_low * 3 && fast_rise > damping_rise && d->zero_crossing_rate < 0.30;
    bool abrupt_band = false;
    if (band_winner >= 0) {
        int ch = band_winner + 1;
        double fall = recent_fall_peak(d, ch, writing_block);
        double asymmetry = band_novelty > 2.2 ? 1.25 : 1.5;
        abrupt_band = d->current[ch] - d->delayed[ch * 6 + d->delay_cursor] > fall * asymmetry;
    }
    // A sustained chord changes broad-band shape as partials beat.
    // The winning band must itself rise abruptly against its own history.
    bool spectral = band_winner >= 0 && d->zero_crossing_rate < 0.30 && abrupt_band;
    d->selected_band = spectral ? band_winner : -1; d->last_rise = spectral ? band_novelty : rise;
    bool valid = isfinite(d->bin_time) && isfinite(available_time), above = energy > d->gate_energy;
    double age = d->bin_time - d->last_onset;
    // Earlier separation needs a trough in the preceding window. A bright
    // swell in the previous pick can otherwise steal the next attack's ID.
    bool separated = age >= 0.049 || prior_short < d->peaks[0] * 0.10;
    bool ready = age >= d->minimum_interval ||
        (d->rapid_attack_enabled && d->minimum_interval == 0.060 && age >= 0.042 && separated && above && spectral &&
         rise > 2.0 && short_energy > prior_short * 1.9 && abrupt_rise && fast_rise > d->peaks[0] * 0.18 &&
         rapid_attack_brightness(d, short_energy, prior_short));
    bool emitted = valid && above && ready && (full_attack || spectral || damped);
    if (emitted) {
        d->last_onset = d->bin_time; d->quiet_armed = d->rise_armed = false;
        d->damping_at = d->notch_at = d->notch_since = d->settled_since = -INFINITY;
        d->damping_low = INFINITY; ++d->events;
        d->last_reason = full_attack ? "energy_rise" : spectral ? "band_novelty" : "damped_recovery";
        *out = (PortableOnset){d->bin_time, available_time, fmin(100, energy / fmax(d->gate_energy, 1e-12)),
            10 * log10(fmax(energy, 1e-12)), gate_db, d->last_rise, d->selected_band,
            full_attack ? PORTABLE_ONSET_ENERGY : spectral ? PORTABLE_ONSET_BAND : PORTABLE_ONSET_DAMPED};
    } else if (!valid) { ++d->invalid_bins; d->last_reason = "invalid_timestamp"; }
    else if (!above) { ++d->below_gate_bins; d->last_reason = "below_shared_gate"; }
    else if (!ready) { ++d->suppressed_bins; d->last_reason = "refractory"; }
    else d->last_reason = "no_new_attack";
    for (int ch = 0; ch < PORTABLE_ONSET_CHANNELS; ++ch) {
        d->baselines[ch] += (d->current[ch] - d->baselines[ch]) * 0.02;
        d->peaks[ch] = fmax(d->current[ch], d->peaks[ch] * 0.998);
        d->delayed[ch * 6 + d->delay_cursor] = d->current[ch];
    }
    d->delay_cursor = (d->delay_cursor + 1) % 6;
    return emitted;
}

const char *portable_onset_reason_name(PortableOnsetReason reason) {
    switch (reason) {
        case PORTABLE_ONSET_ENERGY: return "energy_rise";
        case PORTABLE_ONSET_BAND: return "band_novelty";
        case PORTABLE_ONSET_DAMPED: return "damped_recovery";
        case PORTABLE_ONSET_PERIODIC: return "periodic_recovery";
    }
    return "unknown";
}
