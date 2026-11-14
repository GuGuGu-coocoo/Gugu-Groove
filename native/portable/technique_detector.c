// Reuse onset-local measurements only; model, precision and thresholds are unchanged.
#include "technique_detector.h"
#if defined(TECHNIQUE_DETECTOR_FIXED_BASELINE) || defined(TECHNIQUE_DETECTOR_LINEAR_MODEL) || defined(TECHNIQUE_DETECTOR_MIXTURE_MODEL) || defined(TECHNIQUE_DETECTOR_META_MODEL)
#error "Compare rejected research candidates using their frozen classifier-source snapshots; production is the selected v5 only"
#endif
#include <math.h>
#include <string.h>
#include "technique_forest_model.h"
#ifndef TECHNIQUE_FOREST_HARMONIC
#error "Production requires the selected aligned-harmonic model; compare older candidates from their frozen source snapshots"
#endif

// Selected experimental v5. Exported provenance records all reviewed training
// sources and limitations. No device identity or target MIDI enters inference.
#define MIN_PEAK 0.0001

static double clamp(double value, double lo, double hi) {
    return value < lo ? lo : value > hi ? hi : value;
}

bool technique_detector_init(PortableTechniqueDetector *d, double rate) {
    if (!d) return false;
    memset(d, 0, sizeof(*d));
    if (!isfinite(rate) || rate < 4000 || rate > 384000) return false;
    d->sample_rate = rate;
    d->reduction_factor = (unsigned)ceil(rate / 12000.0);
    d->reduced_rate = rate / d->reduction_factor;
    d->frames_80 = (size_t)ceil(rate * .080);
    d->frames_120 = (size_t)ceil(rate * .120);
    d->bin_frames = (size_t)lround(rate * .010);
    return true;
}

void technique_detector_reset(PortableTechniqueDetector *d, uint64_t onset_id) {
    if (!d) return;
    double rate = d->sample_rate;
    if (!technique_detector_init(d, rate)) return;
    d->result.onset_id = onset_id;
}

static double periodicity(const PortableTechniqueDetector *d, double *fundamental) {
    // Normalized autocorrelation on a bounded box-filtered prefix. Mean removal
    // avoids turning DC or handling noise into evidence of a pitched note.
    size_t n = d->reduced_count;
    if (fundamental) *fundamental = 0;
    if (n < 32) return 0;
    double mean = 0;
    for (size_t i = 0; i < n; i++) mean += d->reduced[i];
    mean /= n;
    double correlation[512] = {0};
    size_t first = (size_t)fmax(2, floor(d->reduced_rate / 1600.0));
    size_t last = (size_t)fmin(510, fmin(n / 2, ceil(d->reduced_rate / 40.0)));
    for (size_t lag = first - 1; lag <= last + 1; lag++) {
        double product = 0, a2 = 0, b2 = 0;
        for (size_t i = 0; i + lag < n; i++) {
            double a = d->reduced[i] - mean, b = d->reduced[i + lag] - mean;
            product += a * b;
            a2 += a * a;
            b2 += b * b;
        }
        correlation[lag] = product / sqrt(fmax(a2 * b2, 1e-30));
    }
    double best = 0;
    for (size_t lag = first; lag <= last; lag++)
        if (correlation[lag] > correlation[lag - 1] && correlation[lag] >= correlation[lag + 1])
            best = fmax(best, correlation[lag]);
    if (fundamental) {
        // The first strong peak estimates a fundamental period; the largest
        // later multiple alone can make inharmonic body ringing look pitched.
        for (size_t lag = first; lag <= last; lag++) {
            if (correlation[lag] > correlation[lag - 1] && correlation[lag] >= correlation[lag + 1]
                && correlation[lag] >= fmax(.6, best * .85)) {
                double denominator = correlation[lag - 1] - 2 * correlation[lag] + correlation[lag + 1];
                double delta = fabs(denominator) > 1e-12
                    ? clamp(.5 * (correlation[lag - 1] - correlation[lag + 1]) / denominator, -.5, .5) : 0;
                *fundamental = d->reduced_rate / (lag + delta);
                break;
            }
        }
    }
    return clamp(best, 0, 1);
}

static void harmonic_features(const PortableTechniqueDetector *d, double f0, double *fraction, double *brightness,
                              double *fundamental_fraction, double *spread) {
    *fraction = 0;
    *brightness = 0;
    if (fundamental_fraction) *fundamental_fraction = 0;
    if (spread) *spread = 0;
    size_t n = d->reduced_count;
    if (n < 32 || f0 <= 0) return;
    double mean = 0, energy = 0, difference = 0;
    for (size_t i = 0; i < n; i++) mean += d->reduced[i];
    mean /= n;
    for (size_t i = 0; i < n; i++) {
        double value = d->reduced[i] - mean;
        energy += value * value;
        if (i) { double delta = d->reduced[i] - d->reduced[i - 1]; difference += delta * delta; }
    }
    if (energy < 1e-16) return;
    double captured = 0, partials[8] = {0};
    int partial_count = 0;
    for (int harmonic = 1; harmonic <= 8 && f0 * harmonic < d->reduced_rate * .48; harmonic++) {
        double angle = 6.283185307179586 * f0 * harmonic / d->reduced_rate;
        double step_c = cos(angle), step_s = sin(angle), c = 1, s = 0, real = 0, imaginary = 0;
        for (size_t i = 0; i < n; i++) {
            double value = d->reduced[i] - mean;
            real += value * c;
            imaginary += value * s;
            double next_c = c * step_c - s * step_s;
            s = s * step_c + c * step_s;
            c = next_c;
        }
        partials[partial_count++] = 2 * (real * real + imaginary * imaginary) / n;
        captured += partials[partial_count - 1];
    }
    *fraction = clamp(captured / energy, 0, 1);
    double sine_difference = 2 * (1 - cos(6.283185307179586 * f0 / d->reduced_rate));
    *brightness = log10(fmax(1e-9, difference / energy / fmax(sine_difference, 1e-9)));
    if (captured > 1e-16) {
        if (fundamental_fraction) *fundamental_fraction = partials[0] / captured;
        if (spread && partial_count > 1) {
            for (int i = 0; i < partial_count; i++) {
                double probability = partials[i] / captured;
                if (probability > 0) *spread -= probability * log(probability);
            }
            *spread /= log(partial_count);
        }
    }
}

static void temporal_features(const PortableTechniqueDetector *d, double *out, double *early_reference) {
    // The first 40ms is immutable after the provisional head. The tail slice
    // advances with observed PCM and must always be measured again.
    PortableTechniqueDetector slice = *d;
    size_t count = (size_t)lround(d->reduced_rate * .040);
    if (count > d->reduced_count) count = d->reduced_count;
    slice.reduced_count = count;
    double early_f0 = 0, late_f0 = 0;
    if (d->cached_early_ready && d->cached_early_count == count) {
        early_f0 = d->cached_early_f0;
        out[0] = d->cached_early[0];
        out[1] = d->cached_early[1];
        out[2] = d->cached_early[2];
        out[6] = d->cached_early[6];
        out[7] = d->cached_early[7];
    } else {
        out[0] = periodicity(&slice, &early_f0);
        harmonic_features(&slice, early_f0, &out[1], &out[2], &out[6], &out[7]);
    }
    if (early_reference) *early_reference = early_f0;
    memcpy(slice.reduced, d->reduced + d->reduced_count - count, count * sizeof(float));
    out[3] = periodicity(&slice, &late_f0);
    double unused_brightness = 0;
    harmonic_features(&slice, late_f0, &out[4], &unused_brightness, NULL, NULL);
    out[5] = early_f0 > 0 && late_f0 > 0 ? fmin(4, fabs(log2(early_f0 / late_f0))) : 4;
}

static double windowed_samples(const PortableTechniqueDetector *d, size_t start, size_t count,
                               double *weighted, double *energy) {
    *energy = 0;
    double mean = 0, weight_sum = 0;
    for (size_t i = 0; i < count; i++) {
        double weight = .5 - .5 * cos(6.283185307179586 * i / (count - 1));
        mean += weight * d->reduced[start + i];
        weight_sum += weight;
    }
    mean /= weight_sum;
    for (size_t i = 0; i < count; i++) {
        double weight = .5 - .5 * cos(6.283185307179586 * i / (count - 1));
        double value = d->reduced[start + i] - mean;
        weighted[i] = value * weight;
        *energy += weight * value * value / weight_sum;
    }
    return weight_sum;
}

static void partial_powers(const double *weighted, size_t count, double rate, double weight_sum,
                           double f0, double *powers) {
    memset(powers, 0, 8 * sizeof(double));
    if (count < 16 || f0 <= 0) return;
    for (int harmonic = 1; harmonic <= 8 && f0 * harmonic < rate * .45; harmonic++) {
        double angle = 6.283185307179586 * f0 * harmonic / rate;
        double step_c = cos(angle), step_s = sin(angle), c = 1, s = 0, real = 0, imaginary = 0;
        for (size_t i = 0; i < count; i++) {
            double value = weighted[i];
            real += value * c; imaginary += value * s;
            double next_c = c * step_c - s * step_s;
            s = s * step_c + c * step_s; c = next_c;
        }
        powers[harmonic - 1] = 2 * (real * real + imaginary * imaginary) / (weight_sum * weight_sum);
    }
}

static void aligned_harmonic_features(const PortableTechniqueDetector *d, double *out,
                                      double known_whole_f0, PortableTechniqueDetector *cache) {
    memset(out, 0, 14 * sizeof(double));
    // Establish the reference pitch from the same first 80ms in both heads;
    // a dying tail must not retune the reference to an unrelated body mode.
    PortableTechniqueDetector prefix = *d;
    prefix.reduced_count = (size_t)fmin(d->reduced_count, floor(d->reduced_rate * .080));
    double f0 = 0;
    // Capture the old key before updating it. Rate and the first prefix are
    // fixed within an onset; reset clears every cache. At fractional rates
    // whole and prefix may differ by one sample, so equality is required.
    bool same_prefix = d->cached_prefix_ready && d->cached_prefix_count == prefix.reduced_count;
    if (prefix.reduced_count == d->reduced_count) f0 = known_whole_f0;
    else if (same_prefix) f0 = d->cached_prefix_f0;
    else periodicity(&prefix, &f0);
    if (cache) {
        cache->cached_prefix_count = prefix.reduced_count;
        cache->cached_prefix_f0 = f0;
        cache->cached_prefix_ready = true;
    }
    if (f0 <= 0) return;
    size_t start = (size_t)lround(d->reduced_rate * .005);
    // The research exporter can run before an aligned window exists. Avoid
    // unsigned subtraction and leave its powers unset until 16 samples fit.
    // Production heads have already observed 80/120ms and pass this guard.
    if (prefix.reduced_count < start + 16) return;
    // Four cycles for low notes, at least 25ms for high notes, at most 60ms.
    size_t count = (size_t)lround(d->reduced_rate * clamp(4 / f0, .025, .060));
    if (start + count > prefix.reduced_count) count = prefix.reduced_count - start;
    double attack[8], tail[8], attack_energy, tail_energy, weight_sum, best_f0;
    double attack_window[768], tail_window[768];
    // At <=12kHz, the longest 60ms adaptive window contains <=720 samples.
    // Matching prefix and adaptive count identify the same immutable attack.
    if (d->cached_attack_ready && same_prefix && d->cached_attack_count == count) {
        memcpy(attack, d->cached_attack, sizeof attack);
        best_f0 = d->cached_best_f0;
        attack_energy = d->cached_attack_energy;
        weight_sum = d->cached_weight_sum;
    } else {
        weight_sum = windowed_samples(d, start, count, attack_window, &attack_energy);
        best_f0 = f0;
        double best_energy = -1;
        // Preserve the original scan and recomputation arithmetic exactly.
        for (int offset = -4; offset <= 4; offset++) {
            double candidate = f0 * (1 + offset * .005), energy = 0;
            partial_powers(attack_window, count, d->reduced_rate, weight_sum, candidate, attack);
            for (int h = 0; h < 8; h++) energy += attack[h];
            if (energy > best_energy) { best_energy = energy; best_f0 = candidate; }
        }
        partial_powers(attack_window, count, d->reduced_rate, weight_sum, best_f0, attack);
        if (cache) {
            memcpy(cache->cached_attack, attack, sizeof attack);
            cache->cached_best_f0 = best_f0;
            cache->cached_attack_energy = attack_energy;
            cache->cached_weight_sum = weight_sum;
            cache->cached_attack_count = count;
            cache->cached_attack_ready = true;
        }
    }
    // The tail is current evidence, never an attack-cache substitute.
    windowed_samples(d, d->reduced_count - count, count, tail_window, &tail_energy);
    partial_powers(tail_window, count, d->reduced_rate, weight_sum, best_f0, tail);
    double attack_sum = 0, tail_sum = 0, attack_high = 0, tail_high = 0;
    for (int h = 0; h < 8; h++) {
        attack_sum += attack[h]; tail_sum += tail[h];
        if (h >= 3) { attack_high += attack[h]; tail_high += tail[h]; }
    }
    out[0] = clamp(attack_sum / fmax(attack_energy, 1e-20), 0, 1);
    out[1] = clamp(tail_sum / fmax(tail_energy, 1e-20), 0, 1);
    out[2] = clamp(log10((attack[1] + 1e-20) / (attack[0] + 1e-20)), -6, 6);
    out[3] = clamp(log10((attack[2] + 1e-20) / (attack[0] + 1e-20)), -6, 6);
    out[4] = attack_high / fmax(attack_sum, 1e-20);
    out[5] = tail_high / fmax(tail_sum, 1e-20);
    out[6] = clamp(10 * log10((tail[0] + 1e-20) / (attack[0] + 1e-20)), -80, 40);
    out[7] = clamp(10 * log10((tail_high + 1e-20) / (attack_high + 1e-20)), -80, 40);
    // Damping per oscillation (related to inverse Q), rather than a fixed
    // absolute decay, reduces the natural pitch-register/decay confound.
    double whole_cycles = f0 * (d->bin_count - 1) * d->bin_frames / d->sample_rate;
    double segment_cycles = f0 * (d->reduced_count - count - start) / d->reduced_rate;
    out[8] = clamp(d->result.decay_db / fmax(whole_cycles, .1), -20, 20);
    out[9] = clamp(out[6] / fmax(segment_cycles, .1), -20, 20);
    out[10] = clamp(out[7] / fmax(segment_cycles, .1), -20, 20);
    out[11] = clamp((out[6] - out[7]) / fmax(segment_cycles, .1), -20, 20);
    out[12] = clamp(log10((out[5] + 1e-9) / (out[4] + 1e-9)), -6, 6);
    out[13] = out[1] - out[0];
}

static void classify(PortableTechniqueDetector *d, bool final) {
    PortableTechniqueResult *r = &d->result;
    r->observed_ms = d->frames * 1000.0 / d->sample_rate;
    r->final = final;
    r->revision++;
    r->label = PORTABLE_TECHNIQUE_UNKNOWN;
    r->confidence = 0;
    size_t bins = d->bin_count;
    if (bins < 2) return;
    r->decay_db = 10 * log10((d->power_bins[bins - 1] + 1e-20) / (d->power_bins[0] + 1e-20));
    if (!final) d->decay_80 = r->decay_db;
    r->abrupt_drop_db = 0;
    // Compare non-overlapping 20 ms powers: an abrupt dead stop is unknown,
    // rather than being labelled PM merely because its tail disappeared.
    for (size_t i = 3; i < bins; i += 2) {
        double before = d->power_bins[i - 3] + d->power_bins[i - 2];
        double after = d->power_bins[i - 1] + d->power_bins[i];
        r->abrupt_drop_db = fmax(r->abrupt_drop_db, 10 * log10((before + 1e-20) / (after + 1e-20)));
    }
    double f0 = 0;
    r->periodicity = periodicity(d, &f0);
    double temporal[8];
    temporal_features(d, temporal, &d->cached_early_f0);
    if (!d->cached_early_ready) {
        memcpy(d->cached_early, temporal, sizeof temporal);
        d->cached_early_count = (size_t)fmin(d->reduced_count, lround(d->reduced_rate * .040));
        d->cached_early_ready = true;
    }
    bool quality_rejected = d->invalid || d->peak < MIN_PEAK || fmax(r->periodicity, temporal[0]) < .55
        || r->abrupt_drop_db > 25;
    double harmonicity = 0, brightness = 0, fundamental_fraction = 0, spread = 0;
    harmonic_features(d, f0, &harmonicity, &brightness, &fundamental_fraction, &spread);
    double aligned[14];
    aligned_harmonic_features(d, aligned, f0, d);
    double features[60] = {
                               r->decay_db, r->periodicity, r->abrupt_drop_db, final ? d->decay_80 : 0,
                               harmonicity, brightness
                               , temporal[0], temporal[1], temporal[2], temporal[3], temporal[4], temporal[5],
                               fundamental_fraction, spread, temporal[6], temporal[7]
                               , aligned[0], aligned[1], aligned[2], aligned[3], aligned[4], aligned[5], aligned[6], aligned[7],
                               aligned[8], aligned[9], aligned[10], aligned[11], aligned[12], aligned[13]
    };
    if (final) memcpy(features + 30, d->harmonic_features_80, sizeof(d->harmonic_features_80));
    else memcpy(d->harmonic_features_80, features, sizeof(d->harmonic_features_80));
    if (quality_rejected) return;
    double evidence, pm_threshold, normal_threshold;
    evidence = 0;
    const size_t tree_count = sizeof(technique_forest_roots[0]) / sizeof(technique_forest_roots[0][0]);
    for (size_t tree = 0; tree < tree_count; tree++) {
        int index = technique_forest_roots[final ? 1 : 0][tree];
        const TechniqueForestNode *node = &technique_forest_nodes[index];
        while (node->feature >= 0) {
            index = features[node->feature] <= node->threshold ? node->left : node->right;
            node = &technique_forest_nodes[index];
        }
        evidence += node->value / tree_count;
    }
    pm_threshold = technique_forest_pm_threshold[final ? 1 : 0];
    if (!final) d->harmonic_evidence_80 = evidence;
    normal_threshold = technique_forest_normal_threshold[final ? 1 : 0];
    bool pm_evidence = evidence >= pm_threshold;
    bool prior_pm = final && d->harmonic_evidence_80 >= technique_forest_prior80_pm_threshold;
    pm_evidence = pm_evidence || prior_pm;
    if (pm_evidence) {
        if (harmonicity < technique_forest_pm_harmonicity[final ? 1 : 0]) return;
        r->label = PORTABLE_TECHNIQUE_PALM_MUTE;
        r->confidence = clamp(.5 + .45 * (evidence - pm_threshold) / fmax(1e-9, 1 - pm_threshold), .5, .95);
    } else if (evidence <= normal_threshold) {
        // A non-PM percussive counterexample is not a normal pitched note.
        if (r->periodicity < .8 || harmonicity < .5 || temporal[1] < .4) return;
        r->label = PORTABLE_TECHNIQUE_NORMAL;
        r->confidence = clamp(.5 + .45 * (normal_threshold - evidence) / fmax(1e-9, normal_threshold), .5, .95);
    }
}



#ifdef TECHNIQUE_DETECTOR_RESEARCH_FEATURES
// Offline feature export only; no extra runtime packet fields or Swift ABI.
void technique_detector_research_features(const PortableTechniqueDetector *d, double *out);
void technique_detector_research_features(const PortableTechniqueDetector *d, double *out) {
    double f0 = 0;
    periodicity(d, &f0);
    harmonic_features(d, f0, &out[0], &out[1], &out[10], &out[11]);
    temporal_features(d, out + 2, NULL);
    aligned_harmonic_features(d, out + 12, f0, NULL);
    PortableTechniqueDetector prefix = *d;
    prefix.reduced_count = (size_t)fmin(d->reduced_count, floor(d->reduced_rate * .080));
    periodicity(&prefix, out + 26);
}
#endif

bool technique_detector_feed(PortableTechniqueDetector *d, const float *mono, size_t count) {
    if (!d || !mono || d->sample_rate <= 0 || !d->result.onset_id || d->result.final) return false;
    bool changed = false;
    for (size_t i = 0; i < count && d->frames < d->frames_120; i++) {
        double value = mono[i];
        if (!isfinite(value)) { d->invalid = true; value = 0; }
        if (fabs(value) >= .999) d->invalid = true;
        d->peak = fmax(d->peak, fabs(value));
        d->bin_sum += value * value;
        if (++d->bin_position == d->bin_frames) {
            if (d->bin_count < 12) d->power_bins[d->bin_count++] = d->bin_sum / d->bin_position;
            d->bin_position = 0;
            d->bin_sum = 0;
        }
        d->reduction_sum += value;
        if (++d->reduction_position == d->reduction_factor) {
            if (d->reduced_count < TECHNIQUE_DETECTOR_MAX_SAMPLES)
                d->reduced[d->reduced_count++] = (float)(d->reduction_sum / d->reduction_position);
            d->reduction_position = 0;
            d->reduction_sum = 0;
        }
        d->frames++;
        if (d->frames == d->frames_80 || d->frames == d->frames_120) {
            classify(d, d->frames == d->frames_120);
            changed = true;
        }
    }
    return changed;
}

const PortableTechniqueResult *technique_detector_result(const PortableTechniqueDetector *d) {
    return d ? &d->result : NULL;
}

const char *technique_detector_label(PortableTechniqueLabel label) {
    return label == PORTABLE_TECHNIQUE_PALM_MUTE ? "palm_mute"
        : label == PORTABLE_TECHNIQUE_NORMAL ? "normal" : "unknown";
}

const char *technique_detector_model_json(void) {
    return technique_forest_model_json;
}
