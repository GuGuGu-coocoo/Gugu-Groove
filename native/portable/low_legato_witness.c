#include "low_legato_witness.h"

#include <math.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#if defined(GUGU_PORTABLE_DSP)
#define GUGU_FFT_ONLY 1
#include "accelerate_compat.h"
#else
#include <Accelerate/Accelerate.h>
#endif

enum {
    OBSERVATION_RATE = 8000, HOP = 40, WINDOW = 384,
    FFT_LOG = 12, FFT = 1 << FFT_LOG,
    HARMONICS = 9, MIN_MIDI = 38, MAX_MIDI = 57,
    STEPS = (MAX_MIDI - MIN_MIDI) * 10 + 1
};

typedef struct {
    uint16_t bin[HARMONICS];
    float fraction[HARMONICS];
    int lag;
    float lag_fraction;
} Candidate;

struct LowLegato {
    FFTSetup fft;
    Candidate candidate[STEPS];
    float taper[WINDOW];
    float real[FFT], imaginary[FFT];
    float spectrum[1025], scores[STEPS];
};

static const float weights[HARMONICS] = {
    .08f, .25f, .22f, .14f, .12f, .06f, .045f, .045f, .04f
};

LowLegato *low_legato_create(void) {
    LowLegato *detector = calloc(1, sizeof(*detector));
    if (!detector) return NULL;
    detector->fft = vDSP_create_fftsetup(FFT_LOG, kFFTRadix2);
    if (!detector->fft) {
        free(detector);
        return NULL;
    }
    for (int i = 0; i < WINDOW; i++) {
        detector->taper[i] = (float)(.5 * (1 - cos(2 * M_PI * i / (WINDOW - 1))));
    }
    for (int i = 0; i < STEPS; i++) {
        double midi = MIN_MIDI + i / 10.0;
        double frequency = 440 * exp2((midi - 69) / 12.0);
        Candidate *candidate = &detector->candidate[i];
        for (int partial = 0; partial < HARMONICS; partial++) {
            double bin = frequency * (partial + 1) * FFT / (double)OBSERVATION_RATE;
            candidate->bin[partial] = (uint16_t)bin;
            candidate->fraction[partial] = (float)(bin - candidate->bin[partial]);
        }
        double lag = OBSERVATION_RATE / frequency;
        candidate->lag = (int)lag;
        candidate->lag_fraction = (float)(lag - candidate->lag);
    }
    return detector;
}

void low_legato_destroy(LowLegato *detector) {
    if (!detector) return;
    vDSP_destroy_fftsetup(detector->fft);
    free(detector);
}

size_t low_legato_state_bytes(void) {
    return sizeof(LowLegato);
}

static float magnitude(const LowLegato *detector, const Candidate *candidate, int partial) {
    uint16_t bin = candidate->bin[partial];
    float ratio = candidate->fraction[partial];
    return detector->spectrum[bin] + ratio * (detector->spectrum[bin + 1] - detector->spectrum[bin]);
}

static double normalized_period(const float *samples, int lag, float fraction) {
    double cumulative = 0, first = 0, second = 0;
    for (int d = 1; d <= lag + 1; d++) {
        double error = 0;
        for (int i = 0; i < WINDOW - d; i++) {
            double difference = samples[i] - samples[i + d];
            error += difference * difference;
        }
        cumulative += error;
        double normalized = error * d / fmax(cumulative, 1e-12);
        if (d == lag) first = normalized;
        if (d == lag + 1) second = normalized;
    }
    return 1 - (first + fraction * (second - first));
}

// The input is a complete 48 ms window of normalized 8 kHz mono PCM.
bool low_legato_analyze(LowLegato *detector, const float *samples, LowLegatoObservation *out) {
    double sum = 0;
    for (int i = 0; i < WINDOW; i++) {
        sum += (double)samples[i] * samples[i];
        detector->real[i] = samples[i] * detector->taper[i];
    }
    memset(detector->real + WINDOW, 0, (FFT - WINDOW) * sizeof(float));
    memset(detector->imaginary, 0, FFT * sizeof(float));
    DSPSplitComplex split = {detector->real, detector->imaginary};
    vDSP_fft_zip(detector->fft, &split, 1, FFT_LOG, FFT_FORWARD);
    float peak = 0;
    for (int i = 0; i <= 1024; i++) {
        double re = detector->real[i], im = detector->imaginary[i];
        detector->spectrum[i] = (float)sqrt(re * re + im * im);
        if (i >= 38 && i < 1024) peak = fmaxf(peak, detector->spectrum[i]);
    }
    float noise = fmaxf(peak * .07f, .015f);
    int winner = 0;
    for (int i = 0; i < STEPS; i++) {
        float energy = 0;
        for (int partial = 0; partial < HARMONICS; partial++) {
            energy += weights[partial] * log1pf(magnitude(detector, &detector->candidate[i], partial) / noise);
        }
        detector->scores[i] = energy;
        if (energy > detector->scores[winner]) winner = i;
    }
    int midi = MIN_MIDI + (winner + 5) / 10;
    float rival = -INFINITY;
    for (int i = 0; i < STEPS; i++) {
        if (abs(10 * (midi - MIN_MIDI) - i) >= 8) rival = fmaxf(rival, detector->scores[i]);
    }
    const Candidate *candidate = &detector->candidate[winner];
    int odd = 0;
    for (int partial = 0; partial < HARMONICS; partial += 2) {
        odd += magnitude(detector, candidate, partial) >= noise * 1.30f;
    }
    double pitch = MIN_MIDI + winner * .10;
    *out = (LowLegatoObservation){
        .midi = fabs(pitch - midi) < .37 ? midi : -1,
        .odd_partials = odd,
        .pitch = pitch,
        .support = detector->scores[winner],
        .margin = detector->scores[winner] - rival,
        .periodicity = normalized_period(samples, candidate->lag, candidate->lag_fraction),
        .rms = sqrt(sum / WINDOW)
    };
    return out->midi >= 0 && out->support >= 1.0 && out->margin >= .04
        && out->periodicity >= .53 && out->odd_partials >= 2 && out->rms >= .0025;
}

// Input samples occupy OBSERVATION_RATE time units. A decimated sample occupies
// capture_rate units. This integer phase accumulator averages only intervals
// for which the corresponding hardware sample has already arrived.
struct LowLegatoStream {
    LowLegato *pitch;
    float window[WINDOW], contiguous[WINDOW];
    unsigned capture_rate, occupied, cursor;
    double integral;
    uint64_t capture_start, source_frontier, decimated_frontier;
};

LowLegatoStream *low_legato_stream_create(unsigned capture_rate) {
    if (capture_rate < OBSERVATION_RATE || capture_rate > 384000) return NULL;
    LowLegatoStream *stream = calloc(1, sizeof(*stream));
    if (!stream) return NULL;
    stream->capture_rate = capture_rate;
    stream->pitch = low_legato_create();
    if (!stream->pitch) {
        free(stream);
        return NULL;
    }
    return stream;
}

void low_legato_stream_destroy(LowLegatoStream *stream) {
    if (!stream) return;
    low_legato_destroy(stream->pitch);
    free(stream);
}

void low_legato_stream_reset(LowLegatoStream *stream, uint64_t first_source_frame) {
    stream->source_frontier = first_source_frame;
    stream->decimated_frontier = 0;
    stream->capture_start = first_source_frame;
    stream->integral = 0;
    stream->occupied = stream->cursor = 0;
}

size_t low_legato_stream_state_bytes(void) {
    return sizeof(LowLegatoStream) + sizeof(LowLegato);
}

// Frame values are zero-based and source_frontier is exclusive. Skipping
// frames discards the partial downsample and all pre-gap history.
void low_legato_stream_push(LowLegatoStream *stream, const float *samples, unsigned count,
                            uint64_t first_source_frame, LowLegatoResult callback, void *context) {
    if (first_source_frame != stream->source_frontier) low_legato_stream_reset(stream, first_source_frame);
    for (unsigned i = 0; i < count; i++) {
        float sample = samples[i];
        ++stream->source_frontier;
        unsigned input_left = OBSERVATION_RATE;
        unsigned output_left = stream->capture_rate - stream->occupied;
        if (input_left < output_left) {
            stream->integral += (double)sample * input_left;
            stream->occupied += input_left;
            continue;
        }
        stream->integral += (double)sample * output_left;
        stream->window[stream->cursor] = (float)(stream->integral / stream->capture_rate);
        stream->cursor = (stream->cursor + 1) % WINDOW;
        stream->occupied = input_left - output_left;
        stream->integral = (double)sample * stream->occupied;
        ++stream->decimated_frontier;
        if (stream->decimated_frontier < WINDOW || (stream->decimated_frontier - WINDOW) % HOP) continue;
        unsigned leading = WINDOW - stream->cursor;
        memcpy(stream->contiguous, stream->window + stream->cursor, leading * sizeof(float));
        memcpy(stream->contiguous + leading, stream->window, stream->cursor * sizeof(float));
        LowLegatoObservation value;
        bool qualified = low_legato_analyze(stream->pitch, stream->contiguous, &value);
        uint64_t start = stream->capture_start + (stream->decimated_frontier - WINDOW) * stream->capture_rate / OBSERVATION_RATE;
        if (callback) callback(context, start, stream->source_frontier, &value, qualified);
    }
}
