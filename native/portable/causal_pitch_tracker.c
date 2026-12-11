#include "causal_pitch_tracker.h"
#include "causal_pitch_model.h"
#if defined(__APPLE__) && !defined(GUGU_PORTABLE_DSP)
#include <Accelerate/Accelerate.h>
#else
#include "accelerate_compat.h"
#endif
#include <math.h>
#include <stdlib.h>
#include <string.h>

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif
enum { RATE = 44100, HOP = 882, RING = 16384, BANDS = 300, MAX_BAND_BINS = 128 };
typedef struct { int first, count; float weights[MAX_BAND_BINS]; } PitchBand;
struct CausalPitchTracker {
    double source_rate;
    uint64_t source_frames, output_frames;
    float previous, ring[RING], windows[2][15053], real[RING], imag[RING], magnitudes[RING / 2 + 1];
    float features[600];
    PitchBand bands[2][BANDS];
    FFTSetup fft;
    CausalPitchModel *model;
    CausalPitchResult result;
    CausalOnsetVoiceCallback onset_observer;
    void *onset_context;
    bool onset_seed, onset_positive[88];
    uint64_t last_edge_row[88];
    int magnitude_begin[2], magnitude_end[2];
};

static const int lengths[2] = {3763, 15053};
static const int fft_lengths[2] = {4096, 16384};

static bool prepare(CausalPitchTracker *t) {
    for (int channel = 0; channel < 2; ++channel) {
        int length = lengths[channel], fall = channel ? 882 : 441, rise = length - fall;
        double sum = 0;
        for (int i = 0; i < length; ++i) {
            double value = i < rise ? .5 * (1 - cos(M_PI * (i + .5) / rise))
                                   : .5 * (1 + cos(M_PI * (i - rise + .5) / fall));
            sum += value;
        }
        for (int i = 0; i < length; ++i) {
            double value = i < rise ? .5 * (1 - cos(M_PI * (i + .5) / rise))
                                   : .5 * (1 + cos(M_PI * (i - rise + .5) / fall));
            t->windows[channel][i] = (float)(value / sum);
        }
        double df = (double)RATE / fft_lengths[channel];
        int magnitude_begin = fft_lengths[channel] / 2 + 1, magnitude_end = 0;
        for (int band = 0; band < BANDS; ++band) {
            PitchBand *b = &t->bands[channel][band];
            double midi = 21 + (band - 1) / 3.0;
            double center = 440 * pow(2, (midi - 69) / 12);
            double low = center * pow(2, -1.0 / 36), high = center * pow(2, 1.0 / 36);
            if ((high - low) / (2 * df) > 1) {
                b->first = (int)ceil(low / df);
                b->count = (int)floor(high / df) - b->first + 1;
                if (b->count < 1 || b->count > MAX_BAND_BINS) return false;
                double total = 0;
                for (int j = 0; j < b->count; ++j) {
                    double frequency = (b->first + j) * df;
                    total += fmax(0, fmin((frequency - low) / (center - low), (high - frequency) / (high - center)));
                }
                for (int j = 0; j < b->count; ++j) {
                    double frequency = (b->first + j) * df;
                    b->weights[j] = (float)(fmax(0, fmin((frequency - low) / (center - low), (high - frequency) / (high - center))) / total);
                }
            } else {
                double index = center / df;
                b->first = (int)floor(index); b->count = 2;
                b->weights[0] = (float)(1 - (index - b->first));
                b->weights[1] = (float)(index - b->first);
            }
            int end = b->first + b->count;
            if (b->first < 0 || end > fft_lengths[channel] / 2 + 1) return false;
            if (b->first < magnitude_begin) magnitude_begin = b->first;
            if (end > magnitude_end) magnitude_end = end;
        }
        t->magnitude_begin[channel] = magnitude_begin;
        t->magnitude_end[channel] = magnitude_end;
    }
    return true;
}

CausalPitchTracker *causal_pitch_tracker_create(double rate) {
    if (!isfinite(rate) || rate < 8000 || rate > 192000) return NULL;
    CausalPitchTracker *t = calloc(1, sizeof(*t));
    if (!t) return NULL;
    t->source_rate = rate;
    t->fft = vDSP_create_fftsetup(14, kFFTRadix2);
    t->model = causal_pitch_model_create();
    if (!t->fft || !t->model || !prepare(t)) { causal_pitch_tracker_destroy(t); return NULL; }
    return t;
}
void causal_pitch_tracker_destroy(CausalPitchTracker *t) {
    if (!t) return;
    if (t->fft) vDSP_destroy_fftsetup(t->fft);
    causal_pitch_model_destroy(t->model);
    free(t);
}
static void reset_onset_edges(CausalPitchTracker *t) {
    memset(t->onset_positive, 0, sizeof(t->onset_positive));
    memset(t->last_edge_row, 0, sizeof(t->last_edge_row));
    t->onset_seed = t->result.rows > 0;
}

void causal_pitch_tracker_observe_onsets(CausalPitchTracker *t, CausalOnsetVoiceCallback observer, void *context) {
    if (!t || (observer == t->onset_observer && context == t->onset_context)) return;
    t->onset_observer = observer; t->onset_context = context;
    reset_onset_edges(t);
}

static void emit_onset_edges(CausalPitchTracker *t) {
    float onset[88];
    causal_pitch_model_onset_logits(t->model, onset);
    uint64_t row = t->result.rows;
    for (int midi = 35; midi <= 93; ++midi) {
        int i = midi - 21;
        bool present = !t->result.silent && onset[i] >= .5f && t->result.logits[i] >= 0.f;
        if (present && !t->onset_positive[i] && !t->onset_seed &&
            (!t->last_edge_row[i] || row - t->last_edge_row[i] >= 3)) {
            double origin = ((double)row - 2.5) * .020 * t->source_rate;
            if (origin >= 0) {
                t->last_edge_row[i] = row;
                t->onset_observer(t->onset_context, midi, onset[i], t->result.logits[i],
                                  (uint64_t)llround(origin), t->result.source_last_frame);
            }
        }
        t->onset_positive[i] = present;
    }
    t->onset_seed = false;
}

void causal_pitch_tracker_reset(CausalPitchTracker *t) {
    if (!t) return;
    t->source_frames = t->output_frames = 0; t->previous = 0;
    memset(t->ring, 0, sizeof(t->ring));
    memset(t->features, 0, sizeof(t->features));
    memset(&t->result, 0, sizeof(t->result));
    reset_onset_edges(t);
    causal_pitch_model_reset(t->model);
}

static void analyse(CausalPitchTracker *t) {
    double square_sum = 0, sample_sum = 0;
    for (int channel = 0; channel < 2; ++channel) {
        int length = lengths[channel], nfft = fft_lengths[channel];
        for (int i = 0; i < length; ++i) {
            float sample = t->ring[(t->output_frames - length + i) & (RING - 1)];
            t->real[i] = sample * t->windows[channel][i];
            if (!channel) { sample_sum += sample; square_sum += (double)sample * sample; }
        }
        memset(t->real + length, 0, (nfft - length) * sizeof(float));
        memset(t->imag, 0, nfft * sizeof(float));
        DSPSplitComplex split = {t->real, t->imag};
        vDSP_fft_zip(t->fft, &split, 1, channel ? 14 : 12, FFT_FORWARD);
        // Only bins reached by the precomputed pitch bands need magnitudes.
        for (int i = t->magnitude_begin[channel]; i < t->magnitude_end[channel]; ++i)
            t->magnitudes[i] = sqrtf(t->real[i] * t->real[i] + t->imag[i] * t->imag[i]);
        for (int band = 0; band < BANDS; ++band) {
            const PitchBand *b = &t->bands[channel][band];
            float sum = 0;
            for (int i = 0; i < b->count; ++i) sum += t->magnitudes[b->first + i] * b->weights[i];
            t->features[channel * BANDS + band] = log1pf(10000 * sum);
        }
    }
    double variance = square_sum / lengths[0] - pow(sample_sum / lengths[0], 2);
    t->result.silent = variance < 2.511886431509582e-10;
    t->result.rms_db = 10 * log10(fmax(1e-12, square_sum / lengths[0]));
    causal_pitch_model_step(t->model, t->features, t->result.logits);
    if (t->result.silent) for (int i = 0; i < 88; ++i) t->result.logits[i] = -120;
    ++t->result.rows;
    t->result.source_end_frame = (double)t->output_frames * t->source_rate / RATE;
    t->result.source_last_frame = t->source_frames;
    if (t->onset_observer) emit_onset_edges(t);
}

unsigned causal_pitch_tracker_feed(CausalPitchTracker *t, const float *mono, size_t count) {
    if (!t || !mono) return 0;
    unsigned rows = 0;
    for (size_t i = 0; i < count; ++i) {
        double source_position = (double)t->source_frames;
        float current = mono[i];
        // Interpolation uses only the current source sample and its predecessor.
        // The next model row needs at most one source-sample acquisition delay.
        while ((double)t->output_frames * t->source_rate / RATE <= source_position + 1e-9) {
            double position = (double)t->output_frames * t->source_rate / RATE;
            double mix = position - source_position + 1;
            float value = t->source_frames && mix < 1 - 1e-9
                ? (float)(t->previous + mix * ((double)current - t->previous)) : current;
            t->ring[t->output_frames & (RING - 1)] = value;
            ++t->output_frames;
            if (t->output_frames % HOP == 0) { analyse(t); ++rows; }
        }
        t->previous = current;
        ++t->source_frames;
    }
    return rows;
}
const CausalPitchResult *causal_pitch_tracker_result(const CausalPitchTracker *t) { return t ? &t->result : NULL; }
const float *causal_pitch_tracker_features(const CausalPitchTracker *t) { return t ? t->features : NULL; }
