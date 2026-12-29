#include "ProbeCore.h"
#ifdef GUGU_PORTABLE_DSP
#include "../portable/accelerate_compat.h"
#else
#include <Accelerate/Accelerate.h>
#endif
#include <math.h>
#include <stdlib.h>
#include <string.h>

#define POLY_PROFILES 8
#define POLY_TUNINGS 3
#define POLY_VARIANTS (POLY_PROFILES * POLY_TUNINGS)
enum { POLY_WEAK_FUNDAMENTAL = 6, POLY_ODD_PARTIALS = 7 };

#define CHORD_PC(n) (1u << (n))
typedef struct { const char *name; uint16_t required, optional; } ChordPattern;
static const ChordPattern chord_patterns[] = {
    {"", CHORD_PC(0)|CHORD_PC(4)|CHORD_PC(7), 0},
    {"m", CHORD_PC(0)|CHORD_PC(3)|CHORD_PC(7), 0},
    {"5", CHORD_PC(0)|CHORD_PC(7), 0},
    {"sus2", CHORD_PC(0)|CHORD_PC(2)|CHORD_PC(7), 0},
    {"sus4", CHORD_PC(0)|CHORD_PC(5)|CHORD_PC(7), 0},
    {"dim", CHORD_PC(0)|CHORD_PC(3)|CHORD_PC(6), 0},
    {"7", CHORD_PC(0)|CHORD_PC(4)|CHORD_PC(10), CHORD_PC(7)},
    {"maj7", CHORD_PC(0)|CHORD_PC(4)|CHORD_PC(11), CHORD_PC(7)},
    {"m7", CHORD_PC(0)|CHORD_PC(3)|CHORD_PC(10), CHORD_PC(7)},
    {"m7b5", CHORD_PC(0)|CHORD_PC(3)|CHORD_PC(6)|CHORD_PC(10), 0},
    {"dim7", CHORD_PC(0)|CHORD_PC(3)|CHORD_PC(6)|CHORD_PC(9), 0},
    {"mMaj7", CHORD_PC(0)|CHORD_PC(3)|CHORD_PC(11), CHORD_PC(7)},
    {"9", CHORD_PC(0)|CHORD_PC(4)|CHORD_PC(10)|CHORD_PC(2), CHORD_PC(7)},
    {"maj9", CHORD_PC(0)|CHORD_PC(4)|CHORD_PC(11)|CHORD_PC(2), CHORD_PC(7)},
    {"m9", CHORD_PC(0)|CHORD_PC(3)|CHORD_PC(10)|CHORD_PC(2), CHORD_PC(7)},
    {"11", CHORD_PC(0)|CHORD_PC(4)|CHORD_PC(10)|CHORD_PC(5), CHORD_PC(7)|CHORD_PC(2)},
    {"maj11", CHORD_PC(0)|CHORD_PC(4)|CHORD_PC(11)|CHORD_PC(5), CHORD_PC(7)|CHORD_PC(2)},
    {"m11", CHORD_PC(0)|CHORD_PC(3)|CHORD_PC(10)|CHORD_PC(5), CHORD_PC(7)|CHORD_PC(2)},
    {"13", CHORD_PC(0)|CHORD_PC(4)|CHORD_PC(10)|CHORD_PC(9), CHORD_PC(7)|CHORD_PC(2)|CHORD_PC(5)},
    {"maj13", CHORD_PC(0)|CHORD_PC(4)|CHORD_PC(11)|CHORD_PC(9), CHORD_PC(7)|CHORD_PC(2)|CHORD_PC(5)},
    {"m13", CHORD_PC(0)|CHORD_PC(3)|CHORD_PC(10)|CHORD_PC(9), CHORD_PC(7)|CHORD_PC(2)|CHORD_PC(5)},
    // These ordinary alternatives expose real same-pitch-set ambiguities.
    {"6", CHORD_PC(0)|CHORD_PC(4)|CHORD_PC(9), CHORD_PC(7)},
    {"m6", CHORD_PC(0)|CHORD_PC(3)|CHORD_PC(9), CHORD_PC(7)}
};
#undef CHORD_PC
_Static_assert(sizeof(chord_patterns) / sizeof(chord_patterns[0]) <= 32, "quality bit capacity");

const char *probe_chord_quality_name(int quality) {
    return quality >= 0 && (size_t)quality < sizeof(chord_patterns) / sizeof(chord_patterns[0])
        ? chord_patterns[quality].name : NULL;
}

const char *probe_chord_take_alternative(ProbeChordAlternatives *remaining, int *root) {
    for (int pc = 0; pc < 12; ++pc) {
        uint32_t qualities = remaining->qualities[pc];
        if (!qualities) continue;
        *root = pc;
        remaining->qualities[pc] &= qualities - 1;
        return chord_patterns[__builtin_ctz(qualities)].name;
    }
    return NULL;
}

static int chord_pitch_count(uint16_t mask) {
    int count = 0;
    for (; mask; mask &= mask - 1) ++count;
    return count;
}

static uint16_t chord_transpose(uint16_t mask, int root) {
    return (uint16_t)(((mask << root) | (mask >> (12 - root))) & 0xfff);
}

ProbeChord probe_chord_classify(uint16_t pitch_mask, int bass_midi) {
    ProbeChord result = {.root = -1, .quality = -1};
    pitch_mask &= 0xfff;
    int count = chord_pitch_count(pitch_mask);
    if (count < 2) return result;
    double best = -INFINITY;
    int candidates = 0;
    int bass = bass_midi >= 0 ? bass_midi % 12 : -1;
    for (int root = 0; root < 12; ++root) if (pitch_mask & (1u << root)) {
        for (size_t q = 0; q < sizeof(chord_patterns) / sizeof(chord_patterns[0]); ++q) {
            uint16_t required = chord_transpose(chord_patterns[q].required, root);
            uint16_t optional = chord_transpose(chord_patterns[q].optional, root);
            if ((pitch_mask & required) != required || (pitch_mask & ~(required | optional))) continue;
            // Only the explicit power-chord quality can name a two-class dyad.
            if (count < 3 && q != 2) continue;
            double score = 1.0 - 0.015 * chord_pitch_count(optional & ~pitch_mask);
            ++candidates;
            result.alternatives.qualities[root] |= 1u << q;
            // Bass orders the displayed interpretation; it is not evidence
            // that resolves C6/Am7, dim7 inversions or omitted extensions.
            if (result.root < 0 || (root == bass && result.root != bass) ||
                ((root == bass) == (result.root == bass) && score > best + 1e-9)) {
                best = score; result.root = root; result.quality = (int)q;
            }
        }
    }
    if (result.root < 0) return result;
    result.alternatives.qualities[result.root] &= ~(1u << result.quality);
    result.score = best;
    result.margin = candidates > 1 ? 0.0 : best;
    for (int pc = 0; pc < 12; ++pc) result.chroma[pc] = (pitch_mask >> pc) & 1u;
    return result;
}

const char *probe_input_chord(uint16_t pitch_mask, int *root) {
    // Without a bass preference the classifier ranks a complete voicing
    // first. E-G-B can display Em despite G6(no5), but C6/Am7 stays unnamed.
    ProbeChord result = probe_chord_classify(pitch_mask, -1);
    if (result.root < 0) return NULL;
    if (result.margin == 0) {
        if (result.score < 1) return NULL;
        for (int pc = 0; pc < 12; ++pc) {
            uint32_t remaining = result.alternatives.qualities[pc];
            for (; remaining; remaining &= remaining - 1) {
                const ChordPattern *other = &chord_patterns[__builtin_ctz(remaining)];
                if (chord_transpose(other->required | other->optional, pc) == pitch_mask) return NULL;
            }
        }
    }
    *root = result.root;
    return probe_chord_quality_name(result.quality);
}

enum { POLY_SUPPORT_FREQUENCIES = PROBE_POLY_CANDIDATES * 3 };
// Window/frequency geometry only: no PCM, onset, level or voice identity.
typedef struct {
    double frequency, cc, ss, cs, sc, sn;
    bool ready;
} SupportToneGram;

typedef struct { double magnitude, frequency, cents; uint64_t generation; } CachedPartialPeak;
_Static_assert(PROBE_FEATURE_CANDIDATES == PROBE_POLY_CANDIDATES, "feature dictionary range capacity");

typedef struct { uint32_t note; float coefficients[POLY_VARIANTS]; } ResearchProtectedNote;
#if defined(_WIN32) && defined(GUGU_PORTABLE_DSP)
typedef struct { uint32_t bin; float values[POLY_PROFILES]; } WindowsPolyEntry;
#endif

struct ProbeDSP {
    uint32_t n, fft_n, log_n;
    FFTSetup fft;
    float *real, *imag, *work, *prefix, *nsdf, *window, *residual;
    float *templates;
    double template_rate;
    SupportToneGram support_grams[POLY_SUPPORT_FREQUENCIES];
    uint32_t support_gram_count;
    double support_gram_rate;
    float *poly_templates, *poly_gram, *poly_spectrum, *poly_weight;
    float *poly_norm, *poly_projection, *poly_coefficients, *poly_gradient;
    uint32_t *poly_gram_first, *poly_gram_count;
#if defined(_WIN32) && defined(GUGU_PORTABLE_DSP)
    WindowsPolyEntry *poly_sparse_entries;
    uint32_t *poly_sparse_offsets, poly_sparse_columns, poly_sparse_count;
#endif
    double poly_rate, window_sum;
    uint32_t poly_bins, poly_capacity;
    uint32_t poly_columns, poly_column_capacity, poly_candidates, poly_max_notes;
    int poly_midi_min;
    double pitch_min_frequency, pitch_max_frequency, poly_spectral_limit;
    bool research_raw_ready, research_frame_active;
    const float *research_raw_source;
    double research_raw_rate, research_raw_gate;
    bool feature_cache_enabled, poly_frame_active, spectrum_cached, spectrum_accepted;
    bool projected;
    float projection_max;
    const float *spectrum_source;
    double spectrum_rate, spectrum_gate_db;
    ProbePoly spectrum_observation;
    ProbeAcousticFeatureDictionary features;
    CachedPartialPeak partial_peaks[PROBE_FEATURE_CANDIDATES][PROBE_FEATURE_PARTIALS];
    ProbeFeatureCacheStats feature_stats;
    uint64_t dictionary_generation, peak_generation;
};

ProbeDSP *probe_dsp_create(uint32_t n) {
    if (n < 512 || n > 16384 || (n & (n - 1))) return NULL;
    ProbeDSP *d = calloc(1, sizeof(*d));
    if (!d) return NULL;
    d->n = n; d->fft_n = n * 2;
    d->feature_cache_enabled = 1;
    d->poly_midi_min = 40; d->poly_candidates = 49; d->poly_max_notes = 6;
    d->poly_columns = 49 * POLY_VARIANTS;
    d->pitch_min_frequency = 55; d->pitch_max_frequency = 1400; d->poly_spectral_limit = 5000;
    d->log_n = (uint32_t)log2(d->fft_n);
    d->fft = vDSP_create_fftsetup(d->log_n, kFFTRadix2);
    d->real = calloc(d->fft_n, sizeof(float));
    d->imag = calloc(d->fft_n, sizeof(float));
    d->work = calloc(d->fft_n, sizeof(float));
    d->prefix = calloc(n + 1, sizeof(float));
    d->nsdf = calloc(n, sizeof(float));
    d->window = calloc(n, sizeof(float));
    d->residual = calloc(n, sizeof(float));
    if (!d->fft || !d->real || !d->imag || !d->work || !d->prefix ||
        !d->nsdf || !d->window || !d->residual) {
        probe_dsp_destroy(d); return NULL;
    }
    vDSP_hann_window(d->window, n, vDSP_HANN_NORM);
    float sum = 0;
    vDSP_sve(d->window, 1, &sum, n);
    d->window_sum = sum;
    return d;
}

void probe_dsp_destroy(ProbeDSP *d) {
    if (!d) return;
    if (d->fft) vDSP_destroy_fftsetup(d->fft);
    free(d->real); free(d->imag); free(d->work); free(d->prefix);
    free(d->nsdf); free(d->window); free(d->residual); free(d->templates);
    free(d->poly_templates); free(d->poly_gram); free(d->poly_spectrum); free(d->poly_weight);
    free(d->poly_norm); free(d->poly_projection); free(d->poly_coefficients); free(d->poly_gradient);
#if defined(_WIN32) && defined(GUGU_PORTABLE_DSP)
    free(d->poly_sparse_entries); free(d->poly_sparse_offsets);
#endif
    free(d->poly_gram_first); free(d->poly_gram_count); free(d);
}

static void invalidate_spectral_cache(ProbeDSP *d) {
    d->research_raw_ready = false;
    ++d->feature_stats.invalidations;
    d->spectrum_cached = false;
    d->projected = false;
    // Generation tags invalidate cached measurements without clearing ~30 KB
    // at each MPM transform or explicit scope boundary.
    ++d->peak_generation;
}

void probe_dsp_set_feature_cache(ProbeDSP *d, bool enabled) {
    if (!d) return;
    d->feature_cache_enabled = enabled;
    d->research_frame_active = false;
    d->poly_frame_active = false;
    invalidate_spectral_cache(d);
}

void probe_poly_frame_begin(ProbeDSP *d) {
    if (!d) return;
    invalidate_spectral_cache(d);
    d->poly_frame_active = d->feature_cache_enabled;
    d->research_frame_active = true;
}
void probe_poly_frame_end(ProbeDSP *d) {
    if (!d) return;
    invalidate_spectral_cache(d);
    d->poly_frame_active = false;
    d->research_frame_active = false;
}
void probe_dsp_reset_feature_cache_stats(ProbeDSP *d) {
    if (d) memset(&d->feature_stats, 0, sizeof(d->feature_stats));
}
ProbeFeatureCacheStats probe_dsp_feature_cache_stats(const ProbeDSP *d) {
    ProbeFeatureCacheStats stats = {0};
    if (!d) return stats;
    stats = d->feature_stats;
    stats.enabled = d->feature_cache_enabled; stats.frame_active = d->poly_frame_active;
    stats.struct_bytes = sizeof(*d);
    stats.geometry_bytes = sizeof(d->features);
    stats.peak_cache_bytes = sizeof(d->partial_peaks) + sizeof(d->spectrum_observation);
    stats.support_gram_bytes = sizeof(d->support_grams);
    if (d->templates) stats.legacy_template_bytes = (size_t)49 * d->n * sizeof(float);
    if (d->poly_templates) stats.legacy_template_bytes += (size_t)d->poly_column_capacity * d->poly_capacity * sizeof(float);
#if defined(_WIN32) && defined(GUGU_PORTABLE_DSP)
    if (d->poly_sparse_entries) stats.legacy_template_bytes += (size_t)d->poly_sparse_count * sizeof(WindowsPolyEntry);
    if (d->poly_sparse_offsets) stats.legacy_template_bytes += (size_t)(d->poly_sparse_columns + 1) * sizeof(uint32_t);
#endif
    if (d->poly_gram) stats.gram_bytes = (size_t)d->poly_column_capacity * d->poly_column_capacity * sizeof(float);
    stats.scratch_bytes = (size_t)(3 * d->fft_n + 4 * d->n + 1) * sizeof(float);
    if (d->poly_spectrum) stats.scratch_bytes += (size_t)d->n * sizeof(float);
    if (d->poly_weight) stats.scratch_bytes += (size_t)d->n * sizeof(float);
    if (d->poly_norm) stats.scratch_bytes += (size_t)d->poly_column_capacity * sizeof(float);
    if (d->poly_projection) stats.scratch_bytes += (size_t)d->poly_column_capacity * sizeof(float);
    if (d->poly_coefficients) stats.scratch_bytes += (size_t)d->poly_column_capacity * sizeof(float);
    if (d->poly_gradient) stats.scratch_bytes += (size_t)d->poly_column_capacity * sizeof(float);
    if (d->poly_gram_first) stats.scratch_bytes += (size_t)d->poly_column_capacity * sizeof(uint32_t);
    if (d->poly_gram_count) stats.scratch_bytes += (size_t)d->poly_column_capacity * sizeof(uint32_t);
#ifdef GUGU_PORTABLE_DSP
    stats.fft_setup_bytes_known = true;
    stats.fft_setup_bytes = sizeof(*d->fft) + (size_t)d->fft_n * (2 * sizeof(float) + sizeof(uint32_t));
#endif
    stats.allocated_bytes_known = stats.struct_bytes + stats.legacy_template_bytes +
        stats.gram_bytes + stats.scratch_bytes + stats.fft_setup_bytes;
    return stats;
}
const ProbeAcousticFeatureDictionary *probe_dsp_feature_dictionary(const ProbeDSP *d) {
    return d && d->feature_cache_enabled && d->features.version &&
        d->features.rate == d->poly_rate && d->features.midi_min == d->poly_midi_min ? &d->features : NULL;
}

void probe_dsp_set_extended_guitar(ProbeDSP *d, bool enabled) {
    if (!d) return;
    const int minimum = enabled ? 24 : 40;
    if (d->poly_midi_min == minimum) return;
    d->poly_midi_min = minimum; d->poly_candidates = enabled ? 77 : 49;
    d->poly_columns = d->poly_candidates * POLY_VARIANTS;
    d->poly_max_notes = enabled ? 8 : 6;
    d->pitch_min_frequency = enabled ? 30 : 55;
    d->pitch_max_frequency = enabled ? 3000 : 1400;
    d->poly_spectral_limit = enabled ? 8000 : 5000;
    d->poly_rate = 0;
    d->features.rate = 0;
    invalidate_spectral_cache(d);
}

static float transform_count(ProbeDSP *d, const float *x, uint32_t count, bool window) {
    invalidate_spectral_cache(d);
    ++d->feature_stats.transforms;
    float mean = 0;
    vDSP_meanv(x, 1, &mean, count);
    float negative = -mean;
    DSPSplitComplex split = {d->real, d->imag};
#ifdef GG_AVX2
    if (d->fft->wide) {
        vDSP_vsadd(x, 1, &negative, d->work, 1, count);
        if (window) vDSP_vmul(d->work, 1, d->window, 1, d->work, 1, count);
        memset(d->work + count, 0, (d->n - count) * sizeof(float));
        fft_padded_real(d->fft, d->work, d->real, d->imag);
    } else
#endif
    {
        memset(d->real + count, 0, (d->fft_n - count) * sizeof(float));
        memset(d->imag, 0, d->fft_n * sizeof(float));
        vDSP_vsadd(x, 1, &negative, d->real, 1, count);
        if (window) vDSP_vmul(d->real, 1, d->window, 1, d->real, 1, count);
        vDSP_fft_zip(d->fft, &split, 1, d->log_n, FFT_FORWARD);
    }
    // Autocorrelation needs both halves. Windowed spectral readers only use
    // nonnegative frequencies, including the Nyquist bin.
    vDSP_zvmags(&split, 1, d->work, 1, window ? d->n + 1 : d->fft_n);
    return mean;
}

ProbePitch probe_pitch(ProbeDSP *d, const float *x, double rate, double gate_db) {
    return probe_pitch_count(d, x, d ? d->n : 0, rate, gate_db);
}

ProbePitch probe_pitch_count(ProbeDSP *d, const float *x, uint32_t sample_count,
                             double rate, double gate_db) {
    ProbePitch p = {0, 0, -120, 0};
    if (!d || !x || sample_count < 128 || sample_count > d->n || rate <= 0) return p;
    float rms = 0, peak = 0;
    vDSP_rmsqv(x, 1, &rms, sample_count);
    vDSP_maxmgv(x, 1, &peak, sample_count);
    p.rms_db = fmax(-120, 20 * log10(fmax(rms, 1e-6)));
    p.peak = peak;
    if (p.rms_db < gate_db) return p;
    float mean = transform_count(d, x, sample_count, false);
    // FFT capacity remains 2N, giving a linear autocorrelation of the valid
    // samples. Padding contributes neither mean/RMS nor NSDF overlap energy.
    memset(d->imag, 0, d->fft_n * sizeof(float));
    DSPSplitComplex split = {d->work, d->imag};
    vDSP_fft_zip(d->fft, &split, 1, d->log_n, FFT_INVERSE);
    d->prefix[0] = 0;
    for (uint32_t i = 0; i < sample_count; i++) {
        float value = x[i] - mean;
        d->prefix[i + 1] = d->prefix[i] + value * value;
    }
    uint32_t min_lag = (uint32_t)fmax(2, floor(rate / d->pitch_max_frequency));
    // Require at least two periods; short mode intentionally cannot cover low B.
    uint32_t max_lag = (uint32_t)fmin(sample_count / 2, ceil(rate / d->pitch_min_frequency));
    float scale = 1.0f / d->fft_n;
    vDSP_vsmul(d->work, 1, &scale, d->work, 1, max_lag + 2);
    for (uint32_t lag = 0; lag <= max_lag + 1; lag++) {
        float energy = d->prefix[sample_count - lag] + d->prefix[sample_count] - d->prefix[lag];
        d->nsdf[lag] = energy > 1e-12 ? 2 * d->work[lag] / energy : 0;
    }
    // McLeod peak selection: only maxima of positive lobes AFTER first zero crossing.
    uint32_t peaks[1024], count = 0;
    bool negative_seen = false;
    float best = 0;
    uint32_t lobe_best = 0;
    for (uint32_t lag = 1; lag <= max_lag; lag++) {
        if (d->nsdf[lag] <= 0) {
            negative_seen = true;
            if (lobe_best) {
                peaks[count++] = lobe_best;
                best = fmaxf(best, d->nsdf[lobe_best]);
                lobe_best = 0;
            }
        } else if (negative_seen && lag >= min_lag &&
                   d->nsdf[lag] > d->nsdf[lag - 1] && d->nsdf[lag] >= d->nsdf[lag + 1]) {
            if (!lobe_best || d->nsdf[lag] > d->nsdf[lobe_best]) lobe_best = lag;
        }
    }
    if (lobe_best) { peaks[count++] = lobe_best; best = fmaxf(best, d->nsdf[lobe_best]); }
    p.clarity = fmin(1, best);
    if (best < 0.75) return p;
    for (uint32_t i = 0; i < count; i++) {
        uint32_t lag = peaks[i];
        if (d->nsdf[lag] < fmaxf(0.75f, best * 0.93f)) continue;
        double a = d->nsdf[lag - 1], b = d->nsdf[lag], c = d->nsdf[lag + 1];
        double denominator = a - 2 * b + c;
        double shift = fabs(denominator) > 1e-12 ? 0.5 * (a - c) / denominator : 0;
        double frequency = rate / (lag + fmax(-0.5, fmin(0.5, shift)));
        if (frequency < d->pitch_min_frequency || frequency > d->pitch_max_frequency) return p;
        p.frequency = frequency; p.clarity = fmin(1, b); return p;
    }
    return p;
}

// Hann-weighted sine/cosine/DC fit, used only in the bounded attack interval.
// Unlike a raw FFT bin, this compares exactly the same candidate frequency
// before/after the onset without allocating or changing the shared noise gate.
double probe_tone_amplitude(const float *samples, uint32_t count, double rate, double frequency) {
    if (!samples || count < 128 || rate <= 0 || frequency <= 0) return 0;
    double omega = 2 * M_PI * frequency / rate;
    double co = cos(omega), si = sin(omega), c = 1, s = 0;
    double win_step = 2 * M_PI / (count - 1);
    double wc = 1, ws = 0, wco = cos(win_step), wsi = sin(win_step);
    double cc = 0, ss = 0, cs = 0, xc = 0, xs = 0, sc = 0, sn = 0, sx = 0, sumw = 0;
    for (uint32_t i = 0; i < count; i++) {
        double x = samples[i], w = (1 - wc) * 0.5;
        cc += w*c*c; ss += w*s*s; cs += w*c*s; xc += w*x*c; xs += w*x*s;
        sc += w*c; sn += w*s; sx += w*x; sumw += w;
        double next = c*co - s*si;
        s = s*co + c*si; c = next;
        next = wc*wco - ws*wsi;
        ws = ws*wco + wc*wsi; wc = next;
    }
    cc -= sc*sc/sumw; ss -= sn*sn/sumw; cs -= sc*sn/sumw;
    xc -= sx*sc/sumw; xs -= sx*sn/sumw;
    double determinant = cc*ss - cs*cs;
    if (determinant <= 1e-12) return 0;
    double a = (xc*ss - xs*cs) / determinant;
    double b = (xs*cc - xc*cs) / determinant;
    return sqrt(a*a + b*b);
}

static void make_templates(ProbeDSP *d, double rate) {
    memset(d->templates, 0, 49 * d->n * sizeof(float));
    for (int note = 0; note < 49; note++) {
        double f = 440 * pow(2, (40 + note - 69) / 12.0);
        float *t = d->templates + note * d->n;
        for (int h = 1; h <= 6; h++) {
            double center = f * h * d->fft_n / rate;
            if (center >= d->n - 4) break;
            int radius = 5;
            for (int bin = (int)center - radius; bin <= (int)center + radius; bin++) {
                if (bin < 1 || bin >= (int)d->n) continue;
                double offset = (bin - center) / 1.5;
                t[bin] += (float)(exp(-0.5 * offset * offset) / pow(h, 0.85));
            }
        }
        float norm = 0;
        vDSP_svesq(t, 1, &norm, d->n);
        float factor = 1.0f / sqrtf(fmaxf(norm, 1e-12f));
        vDSP_vsmul(t, 1, &factor, t, 1, d->n);
    }
    d->template_rate = rate;
}

ProbeChord probe_chord(ProbeDSP *d, const float *x, double rate, double gate_db) {
    ProbeChord result = {.root = -1, .quality = -1};
    if (!d || rate <= 0) return result;
    float rms;
    vDSP_rmsqv(x, 1, &rms, d->n);
    if (20 * log10(fmax(rms, 1e-6)) < gate_db) return result;
    // Only the standalone legacy chord self-test needs this dense table.
    // Live chord naming uses probe_chord_classify on already separated voices.
    if (!d->templates) {
        d->templates = malloc((size_t)49 * d->n * sizeof(float));
        if (!d->templates) return result;
    }
    transform_count(d, x, d->n, true);
    if (d->template_rate != rate) make_templates(d, rate);
    for (uint32_t bin = 0; bin < d->n; bin++)
        d->residual[bin] = sqrtf(fmaxf(0, d->work[bin]));
    double notes[49] = {0};
    // Sparse nonnegative spectral matching pursuit. A note template explains its
    // own harmonics before remaining spectral energy is assigned to other notes.
    for (int iteration = 0; iteration < 14; iteration++) {
        float best = 0; int winner = 0;
        for (int note = 0; note < 49; note++) {
            float dot = 0;
            vDSP_dotpr(d->residual, 1, d->templates + note * d->n, 1, &dot, d->n);
            if (dot > best) { best = dot; winner = note; }
        }
        if (best <= 1e-6) break;
        notes[winner] += best * 0.8;
        const float *t = d->templates + winner * d->n;
        for (uint32_t bin = 0; bin < d->n; bin++)
            d->residual[bin] = fmaxf(0, d->residual[bin] - best * 0.8f * t[bin]);
    }
    for (int note = 0; note < 49; note++) result.chroma[(40 + note) % 12] += notes[note];
    double maximum = 0, total_sq = 0;
    for (int pc = 0; pc < 12; pc++) maximum = fmax(maximum, result.chroma[pc]);
    if (maximum <= 0) return result;
    int active = 0;
    for (int pc = 0; pc < 12; pc++) {
        result.chroma[pc] /= maximum;
        if (result.chroma[pc] >= 0.22) active++;
        total_sq += result.chroma[pc] * result.chroma[pc];
    }
    if (active < 2 || active > 6) return result;
    // major, minor, power, sus2, sus4, diminished, dominant7, major7, minor7.
    static const int intervals[9][5] = {
        {0,4,7,-1,-1}, {0,3,7,-1,-1}, {0,7,-1,-1,-1},
        {0,2,7,-1,-1}, {0,5,7,-1,-1}, {0,3,6,-1,-1},
        {0,4,7,10,-1}, {0,4,7,11,-1}, {0,3,7,10,-1}};
    double best = 0, second = 0;
    int best_root = -1, best_quality = -1;
    for (int root = 0; root < 12; root++) for (int q = 0; q < 9; q++) {
        double dot = 0; int count = 0; bool supported = true;
        for (int i = 0; i < 5 && intervals[q][i] >= 0; i++) {
            double energy = result.chroma[(root + intervals[q][i]) % 12];
            if (energy < 0.18) supported = false;
            dot += energy; count++;
        }
        // A clearly present third rules out a two-note power-chord candidate.
        if (!supported || active > count + 1 || (q == 2 && active > 2)) continue;
        double score = dot / sqrt(count * total_sq);
        if (score > best) {
            second = best; best = score; best_root = root; best_quality = q;
        } else second = fmax(second, score);
    }
    result.score = best; result.margin = best - second;
    if (best >= 0.82 && best - second >= 0.035) {
        result.root = best_root; result.quality = best_quality;
    }
    return result;
}

// The multi-F0 path fits a small nonnegative harmonic dictionary to one Hann
// spectrum. A Gram matrix is cached, so sparse coordinate updates avoid the old
// chord detector's repeated full-spectrum scan/subtraction. Mild fixed spectral
// emphasis reduces domination by low-string tails; it is not another noise gate.
// Cached -20/0/+20 cent variants merge into the same MIDI component: small
// guitar tuning deviations must not become adjacent independently played notes.
// Harmonic summation/cancellation follows the family described by Klapuri,
// ISMIR 2006, https://archives.ismir.net/ismir2006/paper/000125.pdf .
static float hann_response(double cycles) {
    cycles = fabs(cycles);
    if (cycles < 1e-7) return 1;
    if (fabs(cycles - 1) < 1e-7) return 0.5f;
    return (float)fabs(sin(M_PI * cycles) / (M_PI * cycles * (1 - cycles * cycles)));
}

static bool allocate_poly_buffers(ProbeDSP *d, uint32_t bins) {
    if (d->poly_templates && bins <= d->poly_capacity && d->poly_columns <= d->poly_column_capacity) return true;
    free(d->poly_templates); free(d->poly_gram); free(d->poly_spectrum); free(d->poly_weight);
    free(d->poly_norm); free(d->poly_projection); free(d->poly_coefficients); free(d->poly_gradient);
    free(d->poly_gram_first); free(d->poly_gram_count);
    const uint32_t columns = d->poly_columns;
    d->poly_templates = calloc(columns * bins, sizeof(float));
    d->poly_gram = calloc(columns * columns, sizeof(float));
    d->poly_spectrum = calloc(d->n, sizeof(float));
    d->poly_weight = calloc(d->n, sizeof(float));
    d->poly_norm = calloc(columns, sizeof(float));
    d->poly_projection = calloc(columns, sizeof(float));
    d->poly_coefficients = calloc(columns, sizeof(float));
    d->poly_gradient = calloc(columns, sizeof(float));
    d->poly_gram_first = calloc(columns, sizeof(uint32_t));
    d->poly_gram_count = calloc(columns, sizeof(uint32_t));
    if (d->poly_templates && d->poly_gram && d->poly_spectrum && d->poly_weight &&
        d->poly_norm && d->poly_projection && d->poly_coefficients && d->poly_gradient &&
        d->poly_gram_first && d->poly_gram_count) {
        d->poly_capacity = bins; d->poly_column_capacity = columns; return true;
    }
    free(d->poly_templates); free(d->poly_gram); free(d->poly_spectrum); free(d->poly_weight);
    free(d->poly_norm); free(d->poly_projection); free(d->poly_coefficients); free(d->poly_gradient);
    free(d->poly_gram_first); free(d->poly_gram_count);
    d->poly_templates = NULL; d->poly_gram = NULL; d->poly_spectrum = NULL; d->poly_weight = NULL;
    d->poly_norm = NULL; d->poly_projection = NULL; d->poly_coefficients = NULL; d->poly_gradient = NULL;
    d->poly_gram_first = NULL; d->poly_gram_count = NULL;
    return false;
}

#ifdef GUGU_PORTABLE_DSP
static bool prepare_portable_poly_gram(ProbeDSP *d, uint32_t bins) {
    const uint32_t columns = d->poly_columns;
    // Templates have compact frequency support. Accumulate the upper triangle
    // in increasing bin order, visiting only columns present in that bin.
    uint32_t *indices = malloc(columns * sizeof(*indices));
    float *values = malloc(columns * sizeof(*values));
    if (!indices || !values) {
        free(indices);
        free(values);
        return false;
    }
    memset(d->poly_gram, 0, (size_t)columns * columns * sizeof(float));
    const uint32_t bulk = bins - bins % 32;
    for (uint32_t bin = 0; bin < bulk; ++bin) {
        uint32_t count = 0;
        for (uint32_t col = 0; col < columns; ++col) {
            float value = d->poly_templates[col * bins + bin];
            if (value != 0) {
                indices[count] = col;
                values[count++] = value;
            }
        }
        for (uint32_t i = 0; i < count; ++i) {
            float *row = d->poly_gram + indices[i] * columns;
            for (uint32_t j = i; j < count; ++j) {
                // The dense reference rounds each float product before adding.
                // Avoid a fused outer product with different rounding on ARM.
#if defined(__clang__)
#pragma clang fp contract(off)
#endif
                row[indices[j]] += values[i] * values[j];
            }
        }
    }
    // The original dense dot's final scalar iterations may fuse on ARM.
    // Use the same dot loop for templates present in the last partial group.
    uint32_t tail_count = 0;
    for (uint32_t i = 0; i < columns; ++i) {
        for (uint32_t bin = bulk; bin < bins; ++bin) {
            if (d->poly_templates[i * bins + bin] != 0) {
                indices[tail_count++] = i;
                break;
            }
        }
    }
    for (uint32_t i = 0; i < tail_count; ++i) {
        const float *left = d->poly_templates + indices[i] * bins;
        float *row = d->poly_gram + indices[i] * columns;
        for (uint32_t j = i; j < tail_count; ++j) {
            const float *right = d->poly_templates + indices[j] * bins;
            float sum = row[indices[j]];
            for (uint32_t bin = bulk; bin < bins; ++bin) sum += left[bin] * right[bin];
            row[indices[j]] = sum;
        }
    }
    for (uint32_t i = 0; i < columns; ++i)
        for (uint32_t j = i + 1; j < columns; ++j)
            d->poly_gram[j * columns + i] = d->poly_gram[i * columns + j];
    free(values);
    free(indices);
    return true;
}
#endif

static void prepare_acoustic_features(ProbeDSP *d, double rate) {
    if (!d->feature_cache_enabled) return;
    ProbeAcousticFeatureDictionary *f = &d->features;
    if (f->rate == rate && f->midi_min == d->poly_midi_min && f->count == d->poly_candidates) return;
    memset(f, 0, sizeof(*f));
    f->version = PROBE_FEATURE_DICTIONARY_VERSION;
    f->window_size = d->n; f->fft_size = d->fft_n; f->bins = d->poly_bins;
    f->midi_min = d->poly_midi_min; f->count = d->poly_candidates;
    f->rate = rate; f->spectral_limit = d->poly_spectral_limit;
    for (uint32_t note = 0; note < f->count; ++note) {
        ProbeAcousticNote *n = f->note + note;
        n->frequency = 440 * pow(2, (f->midi_min + (int)note - 69) / 12.0);
        n->semitone_below = note ? (int)note - 1 : -1;
        n->semitone_above = note + 1 < f->count ? (int)note + 1 : -1;
        n->octave_below = note >= 12 ? (int)note - 12 : -1;
        n->octave_above = note + 12 < f->count ? (int)note + 12 : -1;
        for (uint32_t h = 1; h <= PROBE_FEATURE_PARTIALS; ++h) {
            ProbeAcousticPartial *p = n->partial + h - 1;
            p->frequency = n->frequency * h;
            p->center = p->frequency * d->fft_n / rate;
            p->fraction = p->center - floor(p->center);
            double radius = fmax(1.3, p->center * 0.021);
            p->first_bin = (int32_t)floor(p->center - radius);
            p->last_bin = (int32_t)ceil(p->center + radius);
            p->tolerance_cents = fmax(35, 1200 * log2(1 + (rate / d->fft_n) * 0.65 / p->frequency));
            p->inverse_root = 1 / sqrt(h);
        }
    }
    for (uint32_t note = 0; note < f->count; ++note) {
        for (uint32_t lower = 0; lower < note; ++lower) {
            double ratio = f->note[note].frequency / f->note[lower].frequency;
            int h = (int)round(ratio);
            if (h >= 2 && h <= 8 && fabs(1200 * log2(ratio / h)) < 28)
                f->harmonic_relation[note][lower] = (uint8_t)h;
        }
    }
    for (uint32_t note = 0; note < f->count; ++note) {
        for (uint32_t other = 0; other < f->count; ++other) {
            int distance = abs((int)note - (int)other);
            if (distance == 1 || distance == 12 || f->harmonic_relation[note][other] || f->harmonic_relation[other][note])
                f->note[note].competitors[other / 64] |= UINT64_C(1) << (other % 64);
        }
    }
    ++d->feature_stats.geometry_generations;
    ++d->dictionary_generation;
}

static double nominal_frequency(ProbeDSP *d, uint32_t note) {
    if (d->feature_cache_enabled) {
        ++d->feature_stats.geometry_lookups;
        return d->features.note[note].frequency;
    }
    return 440 * pow(2, (d->poly_midi_min + (int)note - 69) / 12.0);
}

#if defined(_WIN32) && defined(GUGU_PORTABLE_DSP)
static void prepare_windows_poly_projection(ProbeDSP *d) {
    free(d->poly_sparse_entries); free(d->poly_sparse_offsets);
    d->poly_sparse_entries = NULL; d->poly_sparse_offsets = NULL;
    d->poly_sparse_columns = d->poly_sparse_count = 0;
    // Group the eight timbre profiles of one note/tuning. Profile 3 has
    // all 12 partials and the same bin support as the other long profiles.
    // Build the union explicitly so zero/underflow cannot discard a product.
    uint32_t groups = d->poly_candidates * POLY_TUNINGS;
    uint32_t *offsets = malloc((size_t)(groups + 1) * sizeof(*offsets));
    if (!offsets) return;
    uint32_t count = 0;
    for (uint32_t group = 0; group < groups; ++group) {
        offsets[group] = count;
        uint32_t col = group / POLY_TUNINGS * POLY_VARIANTS + group % POLY_TUNINGS;
        const float *row = d->poly_templates + col * d->poly_bins;
        for (uint32_t bin = 0; bin < d->poly_bins; ++bin)
            for (unsigned p = 0; p < POLY_PROFILES; ++p)
                if (row[p * POLY_TUNINGS * d->poly_bins + bin] != 0) { ++count; break; }
    }
    offsets[groups] = count;
    WindowsPolyEntry *entries = count ? malloc((size_t)count * sizeof(*entries)) : NULL;
    if (!entries) { free(offsets); return; }
    for (uint32_t group = 0; group < groups; ++group) {
        uint32_t next = offsets[group];
        uint32_t col = group / POLY_TUNINGS * POLY_VARIANTS + group % POLY_TUNINGS;
        const float *row = d->poly_templates + col * d->poly_bins;
        for (uint32_t bin = 0; bin < d->poly_bins; ++bin) {
            WindowsPolyEntry entry = {.bin = bin};
            bool used = false;
            for (unsigned p = 0; p < POLY_PROFILES; ++p) {
                entry.values[p] = row[p * POLY_TUNINGS * d->poly_bins + bin];
                used |= entry.values[p] != 0;
            }
            if (used) entries[next++] = entry;
        }
    }
    d->poly_sparse_entries = entries; d->poly_sparse_offsets = offsets;
    d->poly_sparse_columns = groups; d->poly_sparse_count = count;
}
#endif

static void project_poly_spectrum(ProbeDSP *d) {
#if defined(_WIN32) && defined(GUGU_PORTABLE_DSP)
    bool use_sparse = d->poly_sparse_entries != NULL;
    if (use_sparse) for (uint32_t bin = 0; bin < d->poly_bins; ++bin)
        if (!isfinite(d->poly_spectrum[bin])) { use_sparse = false; break; }
    if (use_sparse) {
        // One independent dot product per lane, still in ascending bin order.
        for (uint32_t group = 0; group < d->poly_sparse_columns; ++group) {
            float sum[POLY_PROFILES] = {0};
            for (uint32_t i = d->poly_sparse_offsets[group]; i < d->poly_sparse_offsets[group + 1]; ++i) {
                const WindowsPolyEntry *entry = d->poly_sparse_entries + i;
                float magnitude = d->poly_spectrum[entry->bin];
                for (unsigned p = 0; p < POLY_PROFILES; ++p) sum[p] += entry->values[p] * magnitude;
            }
            uint32_t col = group / POLY_TUNINGS * POLY_VARIANTS + group % POLY_TUNINGS;
            for (unsigned p = 0; p < POLY_PROFILES; ++p) d->poly_projection[col + p * POLY_TUNINGS] = sum[p];
        }
        return;
    }
#endif
    cblas_sgemv(CblasRowMajor, CblasNoTrans, d->poly_columns, (int)d->poly_bins, 1,
                d->poly_templates, (int)d->poly_bins, d->poly_spectrum, 1, 0, d->poly_projection, 1);
}

void probe_poly_prepare(ProbeDSP *d, double rate) {
    if (!d || !isfinite(rate) || rate < 8000) return;
    if (d->poly_rate == rate) { prepare_acoustic_features(d, rate); return; }
    invalidate_spectral_cache(d);
    const uint32_t bins = (uint32_t)fmin(d->n, ceil(d->poly_spectral_limit * d->fft_n / rate) + 1);
    if (!allocate_poly_buffers(d, bins)) return;
    d->poly_bins = bins;
    prepare_acoustic_features(d, rate);
    const double slopes[POLY_PROFILES] = {1.0, 1.2, 1.0, 0.75, 1.8, 0.0, 1.3, 1.3};
    const int cutoffs[POLY_PROFILES] = {1, 3, 6, 12, 12, 12, 12, 12};
    const double rolloffs[POLY_PROFILES] = {0, 0, 0, 0, 0, 0.4, 0, 0};
    memset(d->poly_templates, 0, d->poly_columns * bins * sizeof(float));
    for (uint32_t bin = 0; bin < bins; bin++) {
        double f = bin * rate / d->fft_n;
        d->poly_weight[bin] = (float)pow(fmax(f, 80) / 200, 0.35);
    }
    for (int note = 0; note < (int)d->poly_candidates; note++) {
        double fundamental = nominal_frequency(d, (uint32_t)note);
        for (int profile = 0; profile < POLY_PROFILES; profile++) {
            for (int tuning = 0; tuning < POLY_TUNINGS; tuning++) {
                const int column = note * POLY_VARIANTS + profile * POLY_TUNINGS + tuning;
                const double tuned = fundamental * pow(2, (tuning - 1) * 20.0 / 1200);
                float *t = d->poly_templates + column * bins;
                for (int harmonic = 1; harmonic <= cutoffs[profile]; harmonic++) {
                    double center = tuned * harmonic * d->fft_n / rate;
                    if (center >= bins - 1) break;
                    double amplitude = exp(-rolloffs[profile] * (harmonic - 1)) / pow(harmonic, slopes[profile]);
                    if ((profile == POLY_WEAK_FUNDAMENTAL && harmonic == 1) ||
                        (profile == POLY_ODD_PARTIALS && !(harmonic % 2))) amplitude *= 0.1;
                    int first = (int)ceil(center - 6), last = (int)floor(center + 6);
                    for (int bin = first; bin <= last; bin++) {
                        if (bin < 1 || bin >= (int)bins) continue;
                        t[bin] += (float)(amplitude * hann_response((bin - center) * 0.5) * d->poly_weight[bin]);
                    }
                }
                float norm = 0;
                vDSP_svesq(t, 1, &norm, bins);
                d->poly_norm[column] = sqrtf(fmaxf(norm, 1e-12f));
                float inverse = 1 / d->poly_norm[column];
                vDSP_vsmul(t, 1, &inverse, t, 1, bins);
            }
        }
    }
#ifdef GUGU_PORTABLE_DSP
    if (!prepare_portable_poly_gram(d, bins))
#endif
    {
        cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasTrans, d->poly_columns, d->poly_columns,
                    (int)bins, 1, d->poly_templates, (int)bins, d->poly_templates, (int)bins,
                    0, d->poly_gram, d->poly_columns);
    }
    // Compact-support Hann templates have exact zero correlations outside
    // their overlapping harmonic bands. Cache each row's nonzero extent so
    // coordinate updates need not multiply those zero edges on every pass.
    for (uint32_t column = 0; column < d->poly_columns; ++column) {
        const float *row = d->poly_gram + column * d->poly_columns;
        uint32_t first = 0, last = d->poly_columns;
        while (first < last && row[first] == 0) ++first;
        while (last > first && row[last - 1] == 0) --last;
        d->poly_gram_first[column] = first;
        d->poly_gram_count[column] = last - first;
    }
#if defined(_WIN32) && defined(GUGU_PORTABLE_DSP)
    prepare_windows_poly_projection(d);
#endif
    d->poly_rate = rate;
}

static double poly_peak_bins(const ProbeDSP *d, double expected, double rate, int first, int last,
                             double *frequency, double *cents) {
    float best = 0; int winner = -1;
    for (int bin = first; bin <= last; bin++) {
        if (bin < 2 || bin + 2 >= (int)d->poly_bins) continue;
        if (d->work[bin] >= d->work[bin - 1] && d->work[bin] > d->work[bin + 1] && d->work[bin] > best) {
            best = d->work[bin]; winner = bin;
        }
    }
    if (winner < 0) return 0;
    // Log-spectrum parabolic interpolation is markedly less biased for a Hann
    // lobe than interpolation of its raw magnitude.
    double a = log(fmax(1e-24, d->work[winner - 1]));
    double b = log(fmax(1e-24, d->work[winner]));
    double c = log(fmax(1e-24, d->work[winner + 1]));
    double denominator = a - 2 * b + c;
    double shift = fabs(denominator) > 1e-12 ? 0.5 * (a - c) / denominator : 0;
    *frequency = (winner + fmax(-0.5, fmin(0.5, shift))) * rate / d->fft_n;
    *cents = 1200 * log2(*frequency / expected);
    return sqrt(best) * 2 / d->window_sum;
}

static double poly_peak_note(ProbeDSP *d, uint32_t note, uint32_t harmonic, double rate,
                             double *frequency, double *cents) {
    if (d->feature_cache_enabled) {
        CachedPartialPeak *cached = &d->partial_peaks[note][harmonic - 1];
        if (cached->generation == d->peak_generation) {
            ++d->feature_stats.peak_hits;
            *frequency = cached->frequency; *cents = cached->cents;
            return cached->magnitude;
        }
        const ProbeAcousticPartial *p = &d->features.note[note].partial[harmonic - 1];
        ++d->feature_stats.geometry_lookups;
        ++d->feature_stats.peak_misses;
        cached->frequency = cached->cents = 0;
        cached->magnitude = poly_peak_bins(d, p->frequency, rate, p->first_bin, p->last_bin,
                                           &cached->frequency, &cached->cents);
        cached->generation = d->peak_generation;
        *frequency = cached->frequency; *cents = cached->cents;
        return cached->magnitude;
    }
    double expected = nominal_frequency(d, note) * harmonic;
    double center = expected * d->fft_n / rate, radius = fmax(1.3, center * 0.021);
    return poly_peak_bins(d, expected, rate, (int)floor(center - radius), (int)ceil(center + radius), frequency, cents);
}

static bool polyphonic_spectrum(ProbeDSP *d, const float *x, double rate, double gate_db,
                                 ProbePoly *result) {
    ++d->feature_stats.spectrum_requests;
    if (d->poly_frame_active && d->spectrum_cached && d->spectrum_source == x &&
        d->spectrum_rate == rate && d->spectrum_gate_db == gate_db) {
        ++d->feature_stats.spectrum_hits;
        result->rms_db = d->spectrum_observation.rms_db; result->peak = d->spectrum_observation.peak;
        result->window_ms = d->spectrum_observation.window_ms; result->noise_db = d->spectrum_observation.noise_db;
        result->tonality = d->spectrum_observation.tonality;
        return d->spectrum_accepted;
    }
    float rms = 0, peak = 0;
    vDSP_rmsqv(x, 1, &rms, d->n); vDSP_maxmgv(x, 1, &peak, d->n);
    if (!isfinite(rms) || !isfinite(peak)) return false;
    result->rms_db = fmax(-120, 20 * log10(fmax(rms, 1e-6)));
    result->peak = peak; result->window_ms = 1000 * d->n / rate;
    if (result->rms_db < gate_db) return false;
    probe_poly_prepare(d, rate);
    if (d->poly_rate != rate) return false;
    transform_count(d, x, d->n, true);
    const uint32_t bins = d->poly_bins;
    float spectrum_scale = (float)(2 / d->window_sum);
    double logarithms = 0, power_sum = 0;
    uint32_t histogram[128] = {0}, measured = 0;
    for (uint32_t bin = 0; bin < bins; bin++) {
        double power = fmax(0, d->work[bin]);
        float magnitude = (float)(sqrt(power) * spectrum_scale);
        d->poly_spectrum[bin] = magnitude * d->poly_weight[bin];
        if (bin > 2) {
            double normalized = fmax(1e-24, power * spectrum_scale * spectrum_scale);
            logarithms += log(normalized); power_sum += normalized; measured++;
            int bucket = (int)floor(10 * log10(normalized)) + 120;
            histogram[bucket < 0 ? 0 : bucket > 127 ? 127 : bucket]++;
        }
    }
    if (!measured || power_sum <= 1e-16) return false;
    result->tonality = fmax(0, fmin(1, 1 - exp(logarithms / measured) / (power_sum / measured)));
    uint32_t accumulated = 0;
    for (int i = 0; i < 128; i++) {
        accumulated += histogram[i];
        if (accumulated >= measured / 5) { result->noise_db = i - 119.5; break; }
    }
    // Noise can cross a user-selected gate. Periodic/sparse spectral support is
    // independent evidence; it does not silently raise that gate's threshold.
    bool accepted = result->tonality >= 0.70;
    if (d->poly_frame_active) {
        d->spectrum_cached = true; d->spectrum_accepted = accepted;
        d->spectrum_source = x; d->spectrum_rate = rate; d->spectrum_gate_db = gate_db;
        d->spectrum_observation = *result;
    }
    return accepted;
}

void probe_input_scope(const float *ring, int capacity, int cursor, uint64_t total,
                       double rate, int out[PROBE_SCOPE_POINTS]) {
    // Show the latest 80 ms, including the newest sample. Average each short
    // interval instead of picking one arbitrary sample out of every 5-22.
    int length = (int)lround(rate * 0.080);
    if (length > capacity) length = capacity;
    int first = (cursor + capacity - length) % capacity;
    int missing = total < (uint64_t)length ? length - (int)total : 0;
    for (int i = 0; i < PROBE_SCOPE_POINTS; ++i) {
        int begin = i * length / PROBE_SCOPE_POINTS;
        int end = (i + 1) * length / PROBE_SCOPE_POINTS;
        float sum = 0;
        for (int j = begin; j < end; ++j)
            if (j >= missing) sum += ring[(first + j) % capacity];
        float value = end > begin ? sum / (end - begin) : 0;
        out[i] = (int)lrintf(fminf(1, fmaxf(-1, value)) * 32767);
    }
}

struct ProbeLineSpectrum {
    FFTSetup fft;
    float window[PROBE_LINE_FFT], real[PROBE_LINE_FFT], imag[PROBE_LINE_FFT];
};

ProbeLineSpectrum *probe_line_create(void) {
    ProbeLineSpectrum *line = calloc(1, sizeof(*line));
    if (!line) return NULL;
    line->fft = vDSP_create_fftsetup(PROBE_LINE_LOG, kFFTRadix2);
    if (!line->fft) { free(line); return NULL; }
    // A shorter falling half brings new attacks into view promptly. Keep both
    // ends tapered so a discontinuity at the edge doesn't create false peaks.
    const int last = PROBE_LINE_FFT - 1, peak = last - 2048;
    double sum = 0;
    for (int i = 0; i <= last; ++i) {
        double t = i < peak ? (double)i / peak : (double)(last - i) / (last - peak);
        line->window[i] = (float)(0.5 - 0.5 * cos(M_PI * t));
        sum += line->window[i];
    }
    for (int i = 0; i <= last; ++i) line->window[i] *= (float)(2.0 / sum);
    return line;
}

void probe_line_destroy(ProbeLineSpectrum *line) {
    if (!line) return;
    vDSP_destroy_fftsetup(line->fft);
    free(line);
}

int probe_input_bins(ProbeLineSpectrum *line, const float *ring, int capacity, int cursor,
                     uint64_t total, double rate, int levels[PROBE_LINE_CAPACITY]) {
    if (!line || !total || capacity < PROBE_LINE_FFT || !(rate >= 40000)) return 0;
    const int count = (int)ceil((double)PROBE_DISPLAY_MAX_HZ * PROBE_LINE_FFT / rate) + 1;
    if (count > PROBE_LINE_CAPACITY) return 0;
    const int used = total < PROBE_LINE_FFT ? (int)total : PROBE_LINE_FFT;
    const int start = (cursor + capacity - used) % capacity;
    const int first = used < capacity - start ? used : capacity - start;
    float *pcm = line->real + PROBE_LINE_FFT - used;
    memset(line->real, 0, (PROBE_LINE_FFT - used) * sizeof(float));
    memcpy(pcm, ring + start, first * sizeof(float));
    memcpy(pcm + first, ring, (used - first) * sizeof(float));
    memset(line->imag, 0, sizeof(line->imag));
    vDSP_vmul(line->real, 1, line->window, 1, line->real, 1, PROBE_LINE_FFT);
    DSPSplitComplex split = {line->real, line->imag};
    vDSP_fft_zip(line->fft, &split, 1, PROBE_LINE_LOG, FFT_FORWARD);
    for (int i = 0; i < count; ++i) {
        double re = line->real[i], im = line->imag[i];
        double power = re * re + im * im;
        double level = power <= 1e-9 ? 0 : 1.0 + log10(power) / 9.0;
        levels[i] = (int)lrint(1000 * fmin(1.0, level));
    }
    return count;
}

void probe_input_bands(const int *bins, int count, double rate, double levels[PROBE_INPUT_BANDS]) {
    memset(levels, 0, PROBE_INPUT_BANDS * sizeof(*levels));
    if (count < 2 || rate <= 0) return;
    const double ratio = pow((double)PROBE_DISPLAY_MAX_HZ / PROBE_DISPLAY_MIN_HZ, 1.0 / PROBE_INPUT_BANDS);
    double low = PROBE_DISPLAY_MIN_HZ * PROBE_LINE_FFT / rate;
    for (int i = 0; i < PROBE_INPUT_BANDS; ++i) {
        double high = low * ratio;
        // Below ~55 Hz a column is narrower than a bin. Interpolate its
        // centre. At high frequencies keep narrow peaks even in wide bands.
        double center = sqrt(low * high);
        int left = (int)center;
        if (left + 1 >= count) break;
        double peak = bins[left] + (center - left) * (bins[left + 1] - bins[left]);
        int end = i == PROBE_INPUT_BANDS - 1 ? count : (int)ceil(high);
        for (int j = (int)ceil(low); j < end && j < count; ++j)
            peak = fmax(peak, bins[j]);
        // Keep the bars' existing -72..0 dB scale. The line reaches -90 dB.
        // As before, avoid filling a whole row of bass bars with one lobe.
        levels[i] = fmax(0, (peak - 200) / 800) * fmin(1, (high - low) / 4);
        low = high;
    }
    // Restore each resolved bass maximum at its interpolated log position.
    double first = PROBE_DISPLAY_MIN_HZ * PROBE_LINE_FFT / rate;
    for (int i = (int)first; i + 1 < count && i * (ratio - 1) < 4; ++i) {
        if (i < 1 || bins[i] <= 200 || bins[i] < bins[i - 1] || bins[i] <= bins[i + 1]) continue;
        double shift = 0.5 * (bins[i + 1] - bins[i - 1]) / (2 * bins[i] - bins[i - 1] - bins[i + 1]);
        double center = log((i + shift) / first) / log(ratio) - 0.5;
        if (center < -1) continue;
        center = fmax(0, center);
        int nearest = (int)round(center);
        for (int j = nearest - 2; j <= nearest + 2; ++j) {
            if (j < 0 || j >= PROBE_INPUT_BANDS) continue;
            double distance = (j - center) / 2.5;
            levels[j] = fmax(levels[j], (bins[i] - 200) / 800.0 * (1 - distance * distance));
        }
    }
    for (int i = 0; i < PROBE_INPUT_BANDS; ++i) levels[i] = round(levels[i] * 1000) / 1000;
}

bool probe_poly_spectrum_view(ProbeDSP *d, const float *x, double rate, double gate_db, ProbeSpectrumView *view) {
    if (view) memset(view, 0, sizeof(*view));
    if (!d || !x || !view || !isfinite(rate) || rate < 8000) return false;
    ProbePoly observation = {0};
    if (!polyphonic_spectrum(d, x, rate, gate_db, &observation)) return false;
    *view = (ProbeSpectrumView){.power = d->work, .weighted_magnitude = d->poly_spectrum,
        .weight = d->poly_weight, .template_rows = d->poly_templates, .gram = d->poly_gram,
        .template_norm = d->poly_norm, .bins = d->poly_bins, .fft_size = d->fft_n, .window_size = d->n,
        .columns = d->poly_columns, .variants = POLY_VARIANTS, .candidate_count = d->poly_candidates,
        .midi_min = d->poly_midi_min, .dictionary_generation = d->dictionary_generation,
        .rate = rate, .gate_db = gate_db, .window_sum = d->window_sum,
        .rms_db = observation.rms_db, .noise_db = observation.noise_db,
        .tonality = observation.tonality, .window_ms = observation.window_ms};
    return true;
}

// A pair of resolved roots from the *current* fast frame. Never launch a
// transform or read the scratch window after the polyphonic frame has ended.
bool probe_poly_slide_pair(const ProbeDSP *d, bool octave, ProbeSlidePair *out) {
    if (!out) return false;
    *out = (ProbeSlidePair){0};
    if (!d || d->n != 2048 || !d->poly_frame_active || !d->spectrum_cached ||
        !d->spectrum_accepted || d->spectrum_rate < 32000 || d->spectrum_rate > 96000 ||
        d->spectrum_observation.rms_db < d->spectrum_gate_db ||
        d->spectrum_observation.tonality < .86) return false;

    const double bin = d->spectrum_rate / d->fft_n, scale = 2.0 / d->window_sum;
    const double rms = pow(10, d->spectrum_observation.rms_db / 20);
    const double threshold = rms * .026 / scale;
    const float *power = d->work;
    struct { double hz, amp; unsigned bin; } peaks[96];
    int count = 0;
    for (unsigned i = 2; i + 1 < d->poly_bins && i * bin < 5000; ++i) {
        double p = power[i];
        if (p < threshold * threshold || p <= power[i+1] || p < power[i-1] || i * bin < 60) continue;
        if (count == 96) return false;
        double l = log(fmax(power[i-1], 1e-24)), y = log(p), r = log(fmax(power[i+1], 1e-24));
        double offset = .5 * (r - l) / (2*y - l - r);
        double hz = (i + offset) * bin, amp = scale * exp(.5 * (y + .25 * offset * (r - l)));
        if (!isfinite(hz) || !isfinite(amp)) return false;
        peaks[count].hz = hz;
        peaks[count].bin = i;
        peaks[count++].amp = amp;
    }

    double best = 0;
    for (int i = 0; i < count && peaks[i].hz < 990; ++i) {
        double lo = peaks[i].hz;
        if (lo < (octave ? 76 : 180) || peaks[i].amp < rms * .075) continue;
        for (int j = i + 1; j < count && peaks[j].hz < 1320; ++j) {
            double hi = peaks[j].hz;
            if (hi - lo < 3.15 * bin || peaks[j].amp < rms * .075) continue;
            if (octave ? (hi < lo * 1.92 || hi > lo * 2.08) : (hi < lo * 1.14 || hi > lo * 1.83)) continue;
            double energy = 0, foreign = 0, rival_hz = 0, weight[2] = {0}, freq[2] = {0};
            unsigned partial[2] = {0};
            int support[2] = {0};
            for (int k = 0; k < count; ++k) {
                double tone = peaks[k].hz, amp = peaks[k].amp;
                unsigned a = (unsigned)(tone / lo + .5), b = (unsigned)(tone / hi + .5);
                double tol = fmax(bin * 1.1, tone * .018);
                bool low = a >= 1 && a <= 14 && fabs(tone - a * lo) < tol;
                bool high = b >= 1 && b <= 14 && fabs(tone - b * hi) < tol;
                if (octave && a % 2 == 0) low = false;
                if (!low && !high) {
                    if (amp > foreign) { foreign = amp; rival_hz = tone; }
                    continue;
                }
                energy += amp * amp;
                // Outside octave mode, shared peaks support neither voice.
                if (low && high) continue;
                int z = high ? 1 : 0;
                unsigned m = high ? b : a;
                if (m > 10 || (partial[z] & (1u << m))) continue;
                partial[z] |= 1u << m;
                if (amp >= fmax(rms * .036, peaks[high ? j : i].amp * .04)) ++support[z];
                if (m > 7) continue;
                double w = amp * (m <= 4 ? 1 : .5);
                freq[z] += w * tone / m;
                weight[z] += w;
            }
            if (weight[0] <= 0 || weight[1] <= 0) continue;
            double score = energy + 1.5 * (peaks[i].amp * peaks[i].amp + peaks[j].amp * peaks[j].amp);
            if (score <= best) continue;
            best = score;
            for (int z = 0; z < 2; ++z) {
                out->midi[z] = 69 + 12 * log2(freq[z] / weight[z] / 440);
                out->support[z] = support[z];
            }
            out->rival = foreign / fmin(peaks[i].amp, peaks[j].amp);
            out->rival_midi = rival_hz > 0 ? 69 + 12 * log2(rival_hz / 440) : -1;
            out->phase_voice = 0;
            out->phase = 0;
            int root = i, upper = octave ? j : -1;
            if (!octave) {
                // A third string at either octave can fit the same magnitude
                // template. Test the phase of a prominent second partial too.
                double loudest = .80 * fmin(peaks[i].amp, peaks[j].amp);
                for (int k = j + 1; k < count && peaks[k].hz < 2.06 * hi; ++k) {
                    if (peaks[k].amp < loudest) continue;
                    if (fabs(peaks[k].hz - 2 * lo) < .05 * lo) root = i;
                    else if (fabs(peaks[k].hz - 2 * hi) < .05 * hi) root = j;
                    else continue;
                    upper = k;
                    loudest = peaks[k].amp;
                }
            }
            if (upper >= 0) {
                // Phase at the window centre, not the bin origin.
                unsigned u = peaks[root].bin, v = peaks[upper].bin;
                double angle = atan2(d->imag[v], d->real[v]) - 2 * atan2(d->imag[u], d->real[u]);
                angle += ((int)v - 2 * (int)u) * M_PI * (d->n - 1) / d->fft_n;
                out->phase = remainder(angle, 2 * M_PI);
                out->phase_voice = root == i ? 1 : 2;
            }
        }
    }
    return best > 0;
}

// Recheck each note at its turn in every sweep. If all 24 coordinates
// are zero and no gradient is positive, not even the first coordinate
// can move. Every other note keeps the original sequential update order.
#ifdef GG_AVX2
#include <immintrin.h>
// A negative coordinate update may bring a later candidate back into play.
// Discard the mask after every accepted update, even within a vector.
GG_AVX2 static void solve_poly_wide(ProbeDSP *d, float strongest, const unsigned char *locked_note) {
    const __m256 zero = _mm256_setzero_ps(), limit = _mm256_set1_ps(strongest * .00001f);
    const __m256 sign = _mm256_set1_ps(-0.f);
    float *restrict coefficients = d->poly_coefficients;
    float *restrict gradient = d->poly_gradient;
    for (int iteration = 0; iteration < 48; ++iteration) {
        float maximum_change = 0;
        for (uint32_t note = 0; note < d->poly_candidates; ++note) {
            if (locked_note[note]) continue;
            uint32_t begin = note * POLY_VARIANTS;
            for (uint32_t i = begin; i < begin + POLY_VARIANTS; i += 8) {
                unsigned pending = 255;
                while (pending) {
                    __m256 previous = _mm256_loadu_ps(coefficients + i);
                    __m256 next = _mm256_max_ps(_mm256_add_ps(previous, _mm256_loadu_ps(gradient+i)), zero);
                    __m256 delta = _mm256_andnot_ps(sign, _mm256_sub_ps(next, previous));
                    unsigned mask = pending & _mm256_movemask_ps(_mm256_cmp_ps(delta, limit, _CMP_GE_OQ));
                    if (!mask) break;
                    unsigned lane = __builtin_ctz(mask);
                    pending = 255u & (0xffu << (lane+1));
                    uint32_t col = i + lane;
                    float value = fmaxf(0, coefficients[col] + gradient[col]);
                    float change = value - coefficients[col];
                    coefficients[col] = value;
                    uint32_t first = d->poly_gram_first[col], count = d->poly_gram_count[col];
                    const float *gram = d->poly_gram + col * d->poly_columns + first;
                    GG_WIDE_LOOP
                    for (uint32_t k = 0; k < count; ++k) gradient[first+k] += gram[k] * -change;
                    maximum_change = fmaxf(maximum_change, fabsf(change));
                }
            }
        }
        if (maximum_change < strongest * .0001f) break;
    }
}
_Static_assert(POLY_VARIANTS % 8 == 0, "full SIMD groups");
#endif

static void solve_poly_fit(ProbeDSP *d, float strongest, const unsigned char *locked_note) {
    const float tolerance = strongest * .00001f;
    if (strongest == 0) return;
#ifdef GG_AVX2
    if (d->fft->wide && isfinite(strongest)) {
        solve_poly_wide(d, strongest, locked_note);
        return;
    }
#endif
    float *restrict coefficients = d->poly_coefficients;
    float *restrict gradient = d->poly_gradient;
    for (int iteration = 0; iteration < 48; ++iteration) {
        float maximum_change = 0;
        for (uint32_t note = 0; note < d->poly_candidates; ++note) {
            if (locked_note[note]) continue;
            uint32_t begin = note * POLY_VARIANTS;
            unsigned active = 0;
            for (uint32_t j = 0; j < POLY_VARIANTS; ++j)
                active |= (coefficients[begin+j] != 0) | (gradient[begin+j] > 0);
            if (!active) continue;
            for (uint32_t col = begin; col < begin + POLY_VARIANTS; ++col) {
                float previous = coefficients[col];
                float next = fmaxf(0, previous + gradient[col]);
                float change = next - previous;
                if (fabsf(change) < tolerance) continue;
                coefficients[col] = next;
                float negative = -change;
                uint32_t first = d->poly_gram_first[col], count = d->poly_gram_count[col];
                vDSP_vsma(d->poly_gram + col * d->poly_columns + first, 1, &negative,
                          gradient + first, 1, gradient + first, 1, count);
                maximum_change = fmaxf(maximum_change, fabsf(change));
            }
        }
        if (maximum_change < strongest * .0001f) break;
    }
}

// A protected refit changes the allowed notes, not the input spectrum.
// Mask the private gradient below so the full projection stays reusable.
static float filtered_projection(ProbeDSP *d, double rate, double noise_db) {
    if (d->projected) return d->projection_max;
    project_poly_spectrum(d);
    float strongest = 0;
    vDSP_maxv(d->poly_projection, 1, &strongest, d->poly_columns);
    // A more flexible envelope must not invent a missing low note or absorb
    // a genuine octave. Enable these two shapes only when an actual resolved
    // fundamental and its measured partial balance support that hypothesis.
    // In particular, no even-dominant shape is added: static evidence cannot
    // reliably distinguish it from two independently sounding octave notes.
    const double profile_peak_floor = fmax(pow(10, noise_db / 20) * 4, strongest * 0.025);
    for (int note = 0; note < (int)d->poly_candidates; ++note) {
        double frequency = 0, cents = 0;
        double fundamental = nominal_frequency(d, (uint32_t)note);
        double first = poly_peak_note(d, (uint32_t)note, 1, rate, &frequency, &cents);
        bool resolved = first >= profile_peak_floor && fabs(cents) <= 35;
        double second = poly_peak_note(d, (uint32_t)note, 2, rate, &frequency, &cents);
        double third = poly_peak_note(d, (uint32_t)note, 3, rate, &frequency, &cents);
        // A short window can merge a 3:2 dyad into the second/third partials
        // of a nonexistent lower fundamental. Its apparent interpolated peak
        // is insufficient to open a missing-fundamental shape unless this
        // analysis window accommodates three cycles of that candidate f0.
        // The ordinary six shapes still compete.
        bool eligible[2] = {resolved && d->n * fundamental / rate >= 3 &&
                            first < fmax(second, third) * 0.60 && third > second * 0.10,
                            resolved && second < first * 0.15 && third > first * 0.10};
        for (int profile = POLY_WEAK_FUNDAMENTAL; profile < POLY_PROFILES; ++profile) {
            if (eligible[profile - POLY_WEAK_FUNDAMENTAL]) continue;
            for (int tuning = 0; tuning < POLY_TUNINGS; ++tuning)
                d->poly_projection[note * POLY_VARIANTS + profile * POLY_TUNINGS + tuning] = 0;
        }
    }
    vDSP_maxv(d->poly_projection, 1, &strongest, d->poly_columns);
    d->projected = d->spectrum_cached;
    d->projection_max = strongest;
    return strongest;
}

static ProbePoly polyphonic_impl(ProbeDSP *d, const float *x, double rate, double gate_db,
                                 const unsigned char *observed, const ResearchProtectedNote *locked, uint32_t locked_count) {
    ProbePoly result = {.rms_db = -120, .noise_db = -120,
        .midi_min = d ? d->poly_midi_min : 40, .candidate_count = d ? (int)d->poly_candidates : 49};
    for (int i = 0; i < PROBE_POLY_CANDIDATES; i++) result.note_levels[i] = -120;
    if (!d || !x || !isfinite(rate) || rate < 8000) return result;
    if (!polyphonic_spectrum(d, x, rate, gate_db, &result)) return result;
    const uint32_t bins = d->poly_bins;
    float strongest = filtered_projection(d, rate, result.noise_db);
    // A small acoustic candidate hypothesis can be jointly rechecked against
    // the full, unchanged PCM spectrum. Retain the unrestricted regularization
    // scale: restricting candidates does not relax the noise gate or penalty.
    const float penalty = strongest * 0.045f;
    memset(d->poly_coefficients, 0, d->poly_columns * sizeof(float));
    for (uint32_t column = 0; column < d->poly_columns; column++)
        d->poly_gradient[column] = d->poly_projection[column] - penalty;
    if (observed) for (uint32_t note = 0; note < d->poly_candidates; ++note)
        if (!observed[note]) for (unsigned j = 0; j < POLY_VARIANTS; ++j)
            d->poly_gradient[note * POLY_VARIANTS + j] = 0.0f - penalty;
    unsigned char locked_note[PROBE_POLY_CANDIDATES] = {0};
    for (uint32_t i = 0; i < locked_count; ++i) {
        uint32_t first = locked[i].note * POLY_VARIANTS;
        locked_note[locked[i].note] = 1;
        memcpy(d->poly_coefficients + first, locked[i].coefficients, sizeof(locked[i].coefficients));
    }
    // Conditional convex fit: gradient_U = b_U - lambda - G_UP*x_P_raw.
    // Fixed coefficients are copied before any refit modifies the same DSP.
    for (uint32_t column = 0; locked_count && column < d->poly_columns; ++column) {
        if (!locked_note[column / POLY_VARIANTS] || d->poly_coefficients[column] == 0) continue;
        float negative = -d->poly_coefficients[column];
        uint32_t first = d->poly_gram_first[column], count = d->poly_gram_count[column];
        vDSP_vsma(d->poly_gram + column * d->poly_columns + first, 1, &negative,
                  d->poly_gradient + first, 1, d->poly_gradient + first, 1, count);
    }
    solve_poly_fit(d, strongest, locked_note);
    double amplitudes[PROBE_POLY_CANDIDATES] = {0};
    double maximum_amplitude = 0;
    for (int note = 0; note < (int)d->poly_candidates; note++) {
        for (int profile = 0; profile < POLY_VARIANTS; profile++) {
            int column = note * POLY_VARIANTS + profile;
            amplitudes[note] += d->poly_coefficients[column] / d->poly_norm[column];
        }
        maximum_amplitude = fmax(maximum_amplitude, amplitudes[note]);
        result.note_levels[note] = fmax(-120, 20 * log10(fmax(amplitudes[note] / M_SQRT2, 1e-6)));
        result.frequencies[note] = nominal_frequency(d, (uint32_t)note);
    }
    float *predicted = d->residual;
    // The fitted dictionary is sparse even though its cached storage is dense.
    // Reconstruct only selected atoms, in the same column order; zero weights
    // contribute nothing and need no full-spectrum matrix row traversal.
    memset(predicted, 0, bins * sizeof(float));
    for (uint32_t column = 0; column < d->poly_columns; ++column) {
        float coefficient = d->poly_coefficients[column];
        if (coefficient != 0)
            vDSP_vsma(d->poly_templates + column * bins, 1, &coefficient, predicted, 1, predicted, 1, bins);
    }
    double error = 0, energy = 0;
    for (uint32_t bin = 1; bin < bins; bin++) {
        double delta = d->poly_spectrum[bin] - predicted[bin];
        error += delta * delta; energy += d->poly_spectrum[bin] * d->poly_spectrum[bin];
    }
    result.explained_ratio = fmax(0, fmin(1, 1 - error / fmax(energy, 1e-18)));
    if (maximum_amplitude <= 0) return result;
    const double noise_amplitude = pow(10, result.noise_db / 20);
    for (int note = 0; note < (int)d->poly_candidates; note++) {
        const double amplitude = amplitudes[note];
        result.salience[note] = amplitude / maximum_amplitude;
        if (amplitude < fmax(maximum_amplitude * 0.07, pow(10, gate_db / 20) * 0.35)) continue;
        const double fundamental = result.frequencies[note];
        uint32_t support = 0;
        double frequency_sum = 0, frequency_weight = 0;
        double nearest_cents = 0, fundamental_magnitude = 0, fundamental_frequency = 0;
        for (int harmonic = 1; harmonic <= 6 && fundamental * harmonic < d->poly_spectral_limit; harmonic++) {
            double frequency = 0, cents = 0;
            double magnitude = poly_peak_note(d, (uint32_t)note, (uint32_t)harmonic, rate, &frequency, &cents);
            if (magnitude < fmax(noise_amplitude * 4, amplitude * 0.035)) continue;
            double tolerance = d->feature_cache_enabled ? d->features.note[note].partial[harmonic - 1].tolerance_cents :
                fmax(35, 1200 * log2(1 + (rate / d->fft_n) * 0.65 / (fundamental * harmonic)));
            if (fabs(cents) > tolerance) continue;
            support++;
            double weight = magnitude / sqrt(harmonic);
            frequency_sum += frequency / harmonic * weight;
            frequency_weight += weight;
            if (harmonic == 1) {
                nearest_cents = cents;
                fundamental_magnitude = magnitude; fundamental_frequency = frequency;
            }
        }
        if (frequency_weight > 0) result.frequencies[note] = frequency_sum / frequency_weight;
        bool related = false;
        for (int lower = 0; lower < note; lower++) {
            if (amplitudes[lower] < maximum_amplitude * 0.12) continue;
            bool nominal_related;
            if (d->feature_cache_enabled) nominal_related = d->features.harmonic_relation[note][lower] != 0;
            else {
                double ratio = fundamental / nominal_frequency(d, (uint32_t)lower);
                int harmonic = (int)round(ratio);
                nominal_related = harmonic >= 2 && harmonic <= 8 && fabs(1200 * log2(ratio / harmonic)) < 28;
            }
            if (nominal_related) { related = true; break; }
        }
        // A weak but resolved fundamental need not have audible upper partials.
        // Require the existing peak/SNR checks and verify that other fitted
        // notes explain at most 20% of its observed peak. Relative loudness is
        // then not a second proxy for confidence. Shared harmonic families keep
        // their original conservative checks; no gate or amplitude floor moves.
        bool independent_fundamental = false;
        if (support && !related && fundamental_magnitude > 0 && fabs(nearest_cents) <= 35) {
            // A seventh partial is about 31 cents from its nearest MIDI note:
            // it lies outside the old 28-cent nominal-note relation but inside
            // peak support. Compare the measured frequencies before rescuing
            // such a weak candidate, rather than promoting that rounding gap.
            bool shared_peak = false;
            for (int lower = 0; lower < note; ++lower) {
                if (amplitudes[lower] < maximum_amplitude * 0.12) continue;
                double ratio = fundamental_frequency / result.frequencies[lower];
                int harmonic = (int)round(ratio);
                if (harmonic >= 2 && harmonic <= 12 && fabs(1200 * log2(ratio / harmonic)) < 20) {
                    shared_peak = true; break;
                }
            }
            int bin = (int)lround(fundamental_frequency * d->fft_n / rate);
            if (!shared_peak && bin > 0 && bin < (int)bins) {
                double own = 0;
                for (int variant = 0; variant < POLY_VARIANTS; ++variant) {
                    int column = note * POLY_VARIANTS + variant;
                    own += d->poly_templates[column * bins + bin] * d->poly_coefficients[column];
                }
                double observed = d->poly_spectrum[bin];
                double unexplained_by_others = observed - fmax(0, predicted[bin] - own);
                independent_fundamental = observed > 0 && unexplained_by_others >= observed * 0.80;
            }
        }
        // A lone partial related to a lower note is an overtone, not evidence
        // of an additional independently played note. Octaves with several
        // supported partials remain candidates, explicitly marked as shared.
        if (support < 2 && (related || (!independent_fundamental && amplitude < maximum_amplitude * 0.25) || fabs(nearest_cents) > 35)) continue;
        if (!support) continue;
        double confidence = result.explained_ratio * fmin(1, 0.48 + 0.14 * support) *
                            (independent_fundamental ? 1 : fmin(1, amplitude / (maximum_amplitude * 0.20)));
        if (related) confidence *= 0.88;
        if (confidence < 0.42) continue;
        ProbePolyNote candidate = {.midi = note + d->poly_midi_min, .frequency = result.frequencies[note],
            .cents = 1200 * log2(result.frequencies[note] / fundamental), .confidence = confidence,
            .level_db = result.note_levels[note], .amplitude = amplitude,
            .harmonic_support = support, .flags = related ? PROBE_POLY_SHARED_HARMONICS : 0};
        int position = result.count;
        if (position < (int)d->poly_max_notes) result.count++;
        else if (amplitude <= result.notes[position - 1].amplitude) continue;
        else position--;
        while (position > 0 && result.notes[position - 1].amplitude < amplitude) {
            if (position < (int)d->poly_max_notes) result.notes[position] = result.notes[position - 1];
            position--;
        }
        result.notes[position] = candidate;
    }
    return result;
}

ProbePoly probe_polyphonic(ProbeDSP *d, const float *x, double rate, double gate_db) {
    ProbePoly result = polyphonic_impl(d, x, rate, gate_db, NULL, NULL, 0);
    if (d) {
        d->research_raw_ready = result.count && d->research_frame_active;
        d->research_raw_source = x; d->research_raw_rate = rate; d->research_raw_gate = gate_db;
    }
    return result;
}

// Preserve the existing game counter-evidence boundary without changing
// fitted amplitudes or the score rule. Comparisons are from this same raw frame.
int32_t probe_polyphonic_counter_veto(const ProbePoly *raw, const ProbePoly *hypothesis,
    const int32_t *protected_midis, uint32_t protected_count) {
    if (!raw || !hypothesis || !protected_midis || !protected_count) return -1;
    const double boundary_db = 18, tolerance_db = 1e-9;
    for (uint32_t p = 0; p < protected_count; ++p) {
        const ProbePolyNote *before = NULL, *after = NULL;
        for (uint32_t i = 0; i < raw->count; ++i)
            if (raw->notes[i].midi == protected_midis[p]) before = raw->notes + i;
        for (uint32_t i = 0; i < hypothesis->count; ++i)
            if (hypothesis->notes[i].midi == protected_midis[p]) after = hypothesis->notes + i;
        if (!before || !after || before->amplitude <= 0 || after->amplitude <= 0) continue;
        for (uint32_t i = 0; i < raw->count; ++i) {
            const ProbePolyNote *target = raw->notes + i;
            bool protected = false;
            for (uint32_t j = 0; j < protected_count; ++j)
                if (target->midi == protected_midis[j]) protected = true;
            if (protected || target->amplitude <= 0) continue;
            for (uint32_t j = 0; j < hypothesis->count; ++j) {
                const ProbePolyNote *revised = hypothesis->notes + j;
                if (revised->midi != target->midi || revised->amplitude <= 0) continue;
                double raw_gap = 20 * log10(target->amplitude / before->amplitude);
                double revised_gap = 20 * log10(revised->amplitude / after->amplitude);
                // Conservative roundoff handling at the existing boundary.
                if (raw_gap < boundary_db + tolerance_db && revised_gap >= boundary_db - tolerance_db)
                    return protected_midis[p];
            }
        }
    }
    return -1;
}

ProbePoly probe_polyphonic_refine_protected(ProbeDSP *d, const float *x, double rate, double gate_db,
    const int32_t *midis, uint32_t count, const int32_t *protected_midis, uint32_t protected_count) {
    if (!protected_count) return probe_polyphonic_refine(d, x, rate, gate_db, midis, count);
    ProbePoly empty = {0};
    if (!d || !x || !midis || !protected_midis || !count || count > PROBE_POLY_NOTES ||
        protected_count > PROBE_POLY_NOTES || !d->research_raw_ready || !d->research_frame_active ||
        d->research_raw_source != x || d->research_raw_rate != rate || d->research_raw_gate != gate_db) return empty;
    unsigned char observed[PROBE_POLY_CANDIDATES] = {0};
    for (uint32_t i = 0; i < count; ++i) {
        int note = midis[i] - d->poly_midi_min;
        if (note < 0 || note >= (int)d->poly_candidates) return empty;
        observed[note] = 1;
    }
    ResearchProtectedNote locked[PROBE_POLY_NOTES];
    for (uint32_t i = 0; i < protected_count; ++i) {
        int note = protected_midis[i] - d->poly_midi_min;
        if (note < 0 || note >= (int)d->poly_candidates || !observed[note]) return empty;
        for (uint32_t j = 0; j < i; ++j) if (locked[j].note == (uint32_t)note) return empty;
        locked[i].note = (uint32_t)note;
        memcpy(locked[i].coefficients, d->poly_coefficients + note * POLY_VARIANTS, sizeof(locked[i].coefficients));
    }
    d->research_raw_ready = false;
    return polyphonic_impl(d, x, rate, gate_db, observed, locked, protected_count);
}

ProbePoly probe_polyphonic_refine(ProbeDSP *d, const float *x, double rate, double gate_db,
                                 const int32_t *observed_midis, uint32_t count) {
    if (d) d->research_raw_ready = false;
    if (!d || !observed_midis || !count || count > PROBE_POLY_NOTES)
        return polyphonic_impl(d, NULL, rate, gate_db, NULL, NULL, 0);
    unsigned char observed[PROBE_POLY_CANDIDATES] = {0};
    for (uint32_t i = 0; i < count; ++i) {
        if (observed_midis[i] >= d->poly_midi_min &&
            observed_midis[i] < d->poly_midi_min + (int32_t)d->poly_candidates)
            observed[observed_midis[i] - d->poly_midi_min] = 1;
    }
    return polyphonic_impl(d, x, rate, gate_db, observed, NULL, 0);
}

double probe_polyphonic_coverage(ProbeDSP *d, const float *x, double rate, double gate_db,
                                 const int32_t *observed_midis, uint32_t count) {
    if (!d || !x || !observed_midis || !count || count > PROBE_POLY_NOTES ||
        !isfinite(rate) || rate < 8000) return 0;
    ProbePoly spectrum = {0};
    if (!polyphonic_spectrum(d, x, rate, gate_db, &spectrum)) return 0;
    unsigned char observed[PROBE_POLY_CANDIDATES] = {0};
    for (uint32_t i = 0; i < count; ++i)
        if (observed_midis[i] >= d->poly_midi_min &&
            observed_midis[i] < d->poly_midi_min + (int32_t)d->poly_candidates)
            observed[observed_midis[i] - d->poly_midi_min] = 1;

    // This small, temporary dictionary measures whether a candidate set can
    // cover the spectrum with its actual partials. It does not allocate energy
    // to individual voices: shared harmonic lattices are inherently ambiguous.
    enum { PARTIALS = 12, ATOMS = PROBE_POLY_NOTES * PARTIALS, ATOM_BINS = 13 };
    struct { uint32_t first, count; float value[ATOM_BINS]; } atoms[ATOMS];
    float projection[ATOMS], coefficient[ATOMS] = {0}, gradient[ATOMS], gram[ATOMS * ATOMS];
    uint32_t atom_count = 0;
    const double noise_amplitude = pow(10, spectrum.noise_db / 20);
    for (uint32_t note = 0; note < d->poly_candidates; ++note) {
        if (!observed[note]) continue;
        for (int harmonic = 1; harmonic <= PARTIALS; ++harmonic) {
            double frequency = 0, cents = 0;
            double magnitude = poly_peak_note(d, (uint32_t)note, (uint32_t)harmonic, rate, &frequency, &cents);
            if (magnitude < noise_amplitude * 4 || fabs(cents) > 35) continue;
            double center = frequency * d->fft_n / rate;
            int first = (int)fmax(1, ceil(center - 6));
            int last = (int)fmin(d->poly_bins - 1, floor(center + 6));
            if (last < first) continue;
            uint32_t length = (uint32_t)(last - first + 1);
            float norm = 0, dot = 0;
            for (uint32_t k = 0; k < length; ++k) {
                float value = hann_response((first + k - center) * .5) * d->poly_weight[first + k];
                atoms[atom_count].value[k] = value;
                norm += value * value;
                dot += value * d->poly_spectrum[first + k];
            }
            if (norm <= 1e-12f) continue;
            float inverse = 1 / sqrtf(norm);
            for (uint32_t k = 0; k < length; ++k) atoms[atom_count].value[k] *= inverse;
            atoms[atom_count].first = (uint32_t)first;
            atoms[atom_count].count = length;
            projection[atom_count++] = dot * inverse;
        }
    }
    if (!atom_count) return 0;
    float strongest = 0;
    for (uint32_t a = 0; a < atom_count; ++a) {
        strongest = fmaxf(strongest, projection[a]);
        for (uint32_t b = 0; b <= a; ++b) {
            uint32_t first = atoms[a].first > atoms[b].first ? atoms[a].first : atoms[b].first;
            uint32_t last_a = atoms[a].first + atoms[a].count;
            uint32_t last_b = atoms[b].first + atoms[b].count;
            uint32_t last = last_a < last_b ? last_a : last_b;
            float dot = 0;
            for (uint32_t k = first; k < last; ++k)
                dot += atoms[a].value[k - atoms[a].first] * atoms[b].value[k - atoms[b].first];
            gram[a * atom_count + b] = gram[b * atom_count + a] = dot;
        }
    }
    // Keep the same relative regularization and convergence bounds as the
    // ordinary dictionary. Free partial strengths are a separate fit metric,
    // never a replacement for its note amplitudes or confidence.
    for (uint32_t a = 0; a < atom_count; ++a) gradient[a] = projection[a] - strongest * .045f;
    for (int iteration = 0; iteration < 48; ++iteration) {
        float maximum_change = 0;
        for (uint32_t a = 0; a < atom_count; ++a) {
            float next = fmaxf(0, coefficient[a] + gradient[a]);
            float change = next - coefficient[a];
            if (fabsf(change) < strongest * .00001f) continue;
            coefficient[a] = next;
            for (uint32_t b = 0; b < atom_count; ++b) gradient[b] -= change * gram[a * atom_count + b];
            maximum_change = fmaxf(maximum_change, fabsf(change));
        }
        if (maximum_change < strongest * .0001f) break;
    }
    memset(d->residual, 0, d->poly_bins * sizeof(float));
    for (uint32_t a = 0; a < atom_count; ++a) {
        if (coefficient[a] == 0) continue;
        for (uint32_t k = 0; k < atoms[a].count; ++k)
            d->residual[atoms[a].first + k] += coefficient[a] * atoms[a].value[k];
    }
    double error = 0, energy = 0;
    for (uint32_t bin = 1; bin < d->poly_bins; ++bin) {
        double delta = d->poly_spectrum[bin] - d->residual[bin];
        error += delta * delta; energy += d->poly_spectrum[bin] * d->poly_spectrum[bin];
    }
    return fmax(0, fmin(1, 1 - error / fmax(energy, 1e-18)));
}

// Same sine/cosine/DC fit as probe_tone_amplitude. Independent frequencies
// share the window recurrence and run across contiguous arrays, so the compiler
// can vectorize them without changing each frequency's sample accumulation.
static void support_tone_amplitudes(ProbeDSP *d, const float *x, uint32_t count, double rate,
                                    const double *frequency, uint32_t frequencies, double *out) {
    if (!frequencies) return;
    // The DSP window size is immutable; a new rate invalidates its geometry.
    if (d->support_gram_rate != rate) {
        d->support_gram_count = 0;
        d->support_gram_rate = rate;
    }
    SupportToneGram *grams[POLY_SUPPORT_FREQUENCIES];
    bool all_cached = true;
    for (uint32_t j = 0; j < frequencies; ++j) {
        uint32_t slot = 0;
        while (slot < d->support_gram_count && d->support_grams[slot].frequency != frequency[j]) ++slot;
        if (slot == d->support_gram_count && slot < POLY_SUPPORT_FREQUENCIES) {
            d->support_grams[slot] = (SupportToneGram){.frequency = frequency[j]};
            ++d->support_gram_count;
        }
        grams[j] = slot < POLY_SUPPORT_FREQUENCIES ? d->support_grams + slot : NULL;
        if (!grams[j] || !grams[j]->ready) all_cached = false;
    }
    double c[POLY_SUPPORT_FREQUENCIES], s[POLY_SUPPORT_FREQUENCIES] = {0};
    double co[POLY_SUPPORT_FREQUENCIES], si[POLY_SUPPORT_FREQUENCIES];
    double cc[POLY_SUPPORT_FREQUENCIES] = {0}, ss[POLY_SUPPORT_FREQUENCIES] = {0};
    double cs[POLY_SUPPORT_FREQUENCIES] = {0}, xc[POLY_SUPPORT_FREQUENCIES] = {0}, xs[POLY_SUPPORT_FREQUENCIES] = {0};
    double sc[POLY_SUPPORT_FREQUENCIES] = {0}, sn[POLY_SUPPORT_FREQUENCIES] = {0};
    for (uint32_t j = 0; j < frequencies; ++j) {
        double omega = 2 * M_PI * frequency[j] / rate;
        co[j] = cos(omega); si[j] = sin(omega); c[j] = 1;
    }
    double step = 2 * M_PI / (count - 1), wc = 1, ws = 0, wco = cos(step), wsi = sin(step);
    double sx = 0, sumw = 0;
    // Cold calls retain the original joint geometry/PCM pass. Warm calls
    // still project every current sample; only signal-independent sums reuse.
    if (all_cached) {
        for (uint32_t j = 0; j < frequencies; ++j) {
            const SupportToneGram *g = grams[j];
            cc[j] = g->cc; ss[j] = g->ss; cs[j] = g->cs;
            sc[j] = g->sc; sn[j] = g->sn;
        }
        for (uint32_t i = 0; i < count; ++i) {
            double value = x[i], w = (1 - wc) * .5;
            sx += w * value; sumw += w;
            for (uint32_t j = 0; j < frequencies; ++j) {
                double a = c[j], b = s[j];
                xc[j] += w*value*a; xs[j] += w*value*b;
                c[j] = a*co[j] - b*si[j]; s[j] = b*co[j] + a*si[j];
            }
            double next = wc*wco - ws*wsi;
            ws = ws*wco + wc*wsi; wc = next;
        }
    } else {
        for (uint32_t i = 0; i < count; ++i) {
            double value = x[i], w = (1 - wc) * .5;
            sx += w * value; sumw += w;
            for (uint32_t j = 0; j < frequencies; ++j) {
                double a = c[j], b = s[j];
                cc[j] += w*a*a; ss[j] += w*b*b; cs[j] += w*a*b;
                xc[j] += w*value*a; xs[j] += w*value*b; sc[j] += w*a; sn[j] += w*b;
                c[j] = a*co[j] - b*si[j]; s[j] = b*co[j] + a*si[j];
            }
            double next = wc*wco - ws*wsi;
            ws = ws*wco + wc*wsi; wc = next;
        }
        for (uint32_t j = 0; j < frequencies; ++j) {
            if (grams[j]) {
                *grams[j] = (SupportToneGram){frequency[j], cc[j], ss[j], cs[j], sc[j], sn[j], true};
            }
        }
    }
    for (uint32_t j = 0; j < frequencies; ++j) {
        cc[j] -= sc[j]*sc[j]/sumw; ss[j] -= sn[j]*sn[j]/sumw; cs[j] -= sc[j]*sn[j]/sumw;
        xc[j] -= sx*sc[j]/sumw; xs[j] -= sx*sn[j]/sumw;
        double determinant = cc[j]*ss[j] - cs[j]*cs[j];
        out[j] = 0;
        if (frequency[j] <= 0 || determinant <= 1e-12) continue;
        double a = (xc[j]*ss[j] - xs[j]*cs[j]) / determinant;
        double b = (xs[j]*cc[j] - xc[j]*cs[j]) / determinant;
        out[j] = sqrt(a*a + b*b);
    }
}

uint32_t probe_polyphonic_support(ProbeDSP *d, const float *x, double rate, double gate_db,
                                  const int32_t *observed_midis, uint32_t count,
                                  ProbePartialSupport *out, uint32_t capacity) {
    if (!d || !x || !out || !capacity || !isfinite(rate) || rate < 8000 ||
        count > PROBE_POLY_CANDIDATES || (!observed_midis && count) ||
        (observed_midis && !count)) return 0;
    ProbePoly spectrum = {0};
    if (!polyphonic_spectrum(d, x, rate, gate_db, &spectrum)) return 0;
    unsigned char observed[PROBE_POLY_CANDIDATES] = {0};
    for (uint32_t i = 0; i < count; ++i)
        if (observed_midis[i] >= d->poly_midi_min &&
            observed_midis[i] < d->poly_midi_min + (int32_t)d->poly_candidates)
            observed[observed_midis[i] - d->poly_midi_min] = 1;
    uint32_t written = 0, frequencies = 0, offsets[PROBE_POLY_CANDIDATES];
    double tones[POLY_SUPPORT_FREQUENCIES], amplitudes[POLY_SUPPORT_FREQUENCIES];
    const double noise_amplitude = pow(10, spectrum.noise_db / 20);
    const double rms = pow(10, spectrum.rms_db / 20), half_bin = rate / d->n * .5;
    for (uint32_t note = 0; note < d->poly_candidates && written < capacity; ++note) {
        if (observed_midis && !observed[note]) continue;
        int midi = d->poly_midi_min + (int)note;
        double reference = nominal_frequency(d, note);
        out[written] = (ProbePartialSupport){.midi = midi, .frequency = reference,
            .reference_frequency = reference, .level_db = -120};
        // A conservative PSD-band screen, not just a strict FFT maximum:
        // overlapping transients can hide a real peak between bins. Keep
        // 12dB of headroom below the caller's existing strong-support floor.
        double center = reference * d->fft_n / rate, band_power = 0;
        int first = (int)fmax(2, floor(center) - 1);
        int last = (int)fmin(d->poly_bins - 2, ceil(center) + 1);
        for (int bin = first; bin <= last; ++bin) band_power = fmax(band_power, d->work[bin]);
        double band_amplitude = sqrt(band_power) * 2 / d->window_sum;
        if (band_amplitude >= fmax(noise_amplitude * 4, fmax(.0003, rms * .035)) * .25) {
            out[written].amplitude_measured = true;
            offsets[written] = frequencies;
            tones[frequencies++] = reference;
        }
        ++written;
    }
    support_tone_amplitudes(d, x, d->n, rate, tones, frequencies, amplitudes);
    frequencies = 0;
    for (uint32_t i = 0; i < written; ++i) {
        ProbePartialSupport *support = out + i;
        if (!support->amplitude_measured) continue;
        uint32_t offset = offsets[i];
        double amplitude = amplitudes[offset], reference = support->reference_frequency;
        double frequency = 0, cents = 0;
        double peak = poly_peak_note(d, (uint32_t)(support->midi - d->poly_midi_min), 1, rate, &frequency, &cents);
        bool enough_cycles = d->n * reference / rate >= 3;
        support->spectral_peak = enough_cycles && peak >= noise_amplitude * 4 && fabs(cents) <= 35;
        // Preserve every measured amplitude for a same-frequency baseline.
        // Only strong-support candidates need the two expensive neighbor fits;
        // the caller already requires this .035*RMS floor for counterevidence.
        offsets[i] = UINT32_MAX;
        if (enough_cycles && amplitude >= fmax(noise_amplitude * 4, rms * .035)) {
            offsets[i] = frequencies;
            tones[frequencies++] = reference - half_bin;
            tones[frequencies++] = reference + half_bin;
        }
        support->frequency = support->spectral_peak ? frequency : reference;
        support->cents = support->spectral_peak ? cents : 0;
        support->amplitude = amplitude;
        support->level_db = fmax(-120, 20 * log10(fmax(amplitude / M_SQRT2, 1e-6)));
        support->relative_rms_amplitude = amplitude / fmax(rms, 1e-6);
        for (int harmonic = 2; harmonic <= 6 && reference * harmonic < d->poly_spectral_limit; ++harmonic) {
            double h_frequency = 0, h_cents = 0;
            double h_peak = poly_peak_note(d, (uint32_t)(support->midi - d->poly_midi_min), (uint32_t)harmonic, rate, &h_frequency, &h_cents);
            if (h_peak >= fmax(noise_amplitude * 4, amplitude * .035) && fabs(h_cents) <= 35)
                ++support->harmonic_support;
        }
    }
    support_tone_amplitudes(d, x, d->n, rate, tones, frequencies, amplitudes);
    for (uint32_t i = 0; i < written; ++i) {
        if (!out[i].amplitude_measured || offsets[i] == UINT32_MAX) continue;
        uint32_t offset = offsets[i];
        out[i].local_peak = out[i].amplitude > fmax(amplitudes[offset], amplitudes[offset + 1]);
        if (out[i].local_peak) ++out[i].harmonic_support;
    }
    return written;
}
