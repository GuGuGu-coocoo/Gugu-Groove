#include "roll_bass_witness.h"
#include "roll_bass_projection.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>

enum {
    SAMPLE_RATE = 44100,
    DECIMATION = 4,
    RATE = SAMPLE_RATE / DECIMATION,
    WINDOW = 508,
    HOP = 64,
    RING_SIZE = 512,
    FFT_SIZE = 4096,
    DETUNINGS = 7,
    MAX_QUERIES = 24,
    MAX_VOICES = 6,
    LEVEL_HISTORY = 16
};

static const double PI = 3.14159265358979323846;

typedef struct {
    int32_t midi;
    size_t queries;
    double fundamental;
    double frequency[DETUNINGS];
    double shift_real[DETUNINGS], shift_imag[DETUNINGS];
    float *taps;
} Candidate;

struct GGRollBassBank {
    Candidate candidates[MAX_VOICES];
    size_t count;
    size_t bytes;
};

struct GGRollBassFilter {
    double z[3][2];
    float ring[RING_SIZE * 2];
    size_t samples;
};

typedef struct {
    float levels[LEVEL_HISTORY][DETUNINGS];
    float background[DETUNINGS];
    float last_real[DETUNINGS], last_imag[DETUNINGS];
    float cents[3][DETUNINGS];
    int birth[DETUNINGS];
    int consecutive[DETUNINGS];
    bool matured;
} VoiceHistory;

struct GGRollBassGroup {
    const GGRollBassBank *bank;
    uint64_t anchor_frame;
    uint64_t activation_frame;
    int iteration;
    VoiceHistory voice[MAX_VOICES];
};

GGRollBassWindow gg_roll_bass_window(uint64_t anchor_frame) {
    const int64_t anchor = (int64_t)llrint((double)anchor_frame / DECIMATION);
    int64_t first = anchor - llrint(.255 * RATE);
    if (first < WINDOW + HOP - 1) first = WINDOW + HOP - 1;
    return (GGRollBassWindow){
        .first_frame = (uint64_t)(first / HOP * HOP * DECIMATION),
        .final_frame = (uint64_t)((anchor + llrint(.650 * RATE)) * DECIMATION),
        .anchor_frame = (uint64_t)(anchor * DECIMATION)
    };
}

static double midi_hz(int32_t midi) {
    return 440 * exp2((midi - 69) / 12.0);
}

static bool make_candidate(GGRollBassBank *bank, const int32_t *midis, size_t count, size_t index) {
    const int32_t midi = midis[index];
    const double fundamental = midi_hz(midi);
    double harmonics[10 * (MAX_VOICES - 1)];
    size_t harmonic_count = 0;
    for (size_t peer = 0; peer < count; ++peer) {
        if (peer == index) continue;
        const double frequency = midi_hz(midis[peer]);
        for (int harmonic = 1; harmonic <= 10 && harmonic * frequency < 830; ++harmonic) {
            const double partial = harmonic * frequency;
            if (fabs(fundamental - partial) <= fmax(11, fundamental * .018)) return true;
            harmonics[harmonic_count++] = partial;
        }
    }

    Candidate *candidate = &bank->candidates[bank->count];
    candidate->midi = midi;
    candidate->fundamental = fundamental;
    double bins[MAX_QUERIES];
    for (int detune = 0; detune < DETUNINGS; ++detune) {
        const double frequency = fundamental * exp2((8 * detune - 24) / 1200.0);
        const double shift = -2 * PI * frequency * HOP / RATE;
        candidate->frequency[detune] = frequency;
        candidate->shift_real[detune] = cos(shift);
        candidate->shift_imag[detune] = sin(shift);
        bins[detune] = frequency * FFT_SIZE / RATE;
    }
    const int low = (int)lrint((fundamental - 21) * FFT_SIZE / RATE);
    const int high = (int)lrint((fundamental + 21) * FFT_SIZE / RATE);
    size_t queries = DETUNINGS;
    for (int bin = low; bin < high; ++bin) bins[queries++] = bin;
    const size_t bytes = 2 * queries * WINDOW * sizeof(float);
    candidate->taps = malloc(bytes);
    if (!candidate->taps) return false;
    if (!gg_roll_bass_make_taps(WINDOW, FFT_SIZE, RATE, harmonics, harmonic_count, bins, queries, candidate->taps)) {
        free(candidate->taps);
        return false;
    }
    candidate->queries = queries;
    bank->count++;
    bank->bytes += bytes;
    return true;
}

GGRollBassBank *gg_roll_bass_bank_create(const int32_t *midis, size_t count) {
    if (count < 2 || count > MAX_VOICES) return NULL;
    for (size_t i = 0; i < count; ++i) {
        if (midis[i] < 0 || midis[i] > 127 || (i > 0 && midis[i - 1] >= midis[i])) return NULL;
    }
    GGRollBassBank *bank = calloc(1, sizeof(*bank));
    if (!bank) return NULL;
    bank->bytes = sizeof(*bank);
    for (size_t index = 0; index < count; ++index) {
        if (midis[index] < 38 || midis[index] > 52) continue;
        if (!make_candidate(bank, midis, count, index)) {
            gg_roll_bass_bank_destroy(bank);
            return NULL;
        }
    }
    return bank;
}

void gg_roll_bass_bank_destroy(GGRollBassBank *bank) {
    if (!bank) return;
    for (size_t index = 0; index < bank->count; ++index) free(bank->candidates[index].taps);
    free(bank);
}

size_t gg_roll_bass_bank_bytes(const GGRollBassBank *bank) { return bank->bytes; }
size_t gg_roll_bass_bank_candidates(const GGRollBassBank *bank) { return bank->count; }

GGRollBassFilter *gg_roll_bass_filter_create(void) {
    return calloc(1, sizeof(GGRollBassFilter));
}

void gg_roll_bass_filter_destroy(GGRollBassFilter *filter) { free(filter); }
void gg_roll_bass_filter_reset(GGRollBassFilter *filter) { memset(filter, 0, sizeof(*filter)); }

const float *gg_roll_bass_filter_push(GGRollBassFilter *filter, uint64_t frame, float sample) {
    // Fifth-order Butterworth, 1050 Hz cutoff at 44.1 kHz. Keep the
    // decimation grid fixed in recorder-frame space across stream gaps.
    static const double sos[][5] = {
        {1.8548656636301305e-6, 3.709731327260261e-6, 1.8548656636301305e-6, -0.8605695850647832, 0},
        {1, 2, 1, -1.7648589706733546, 0.7847936410019914},
        {1, 1, 0, -1.8905876273246167, 0.9119424447374418}
    };
    double value = sample;
    for (size_t section = 0; section < 3; ++section) {
        const double *row = sos[section];
        double *z = filter->z[section];
        const double out = row[0] * value + z[0];
        z[0] = row[1] * value - row[3] * out + z[1];
        z[1] = row[2] * value - row[4] * out;
        value = out;
    }
    if (frame % DECIMATION == 0) {
        const size_t cursor = (frame / DECIMATION) % RING_SIZE;
        filter->ring[cursor] = filter->ring[cursor + RING_SIZE] = (float)value;
        if (filter->samples < WINDOW) filter->samples++;
    }
    const uint64_t end = frame + 1;
    if (end % (HOP * DECIMATION) != 0 || filter->samples < WINDOW) return NULL;
    return filter->ring + (end / DECIMATION + RING_SIZE - WINDOW) % RING_SIZE;
}

GGRollBassGroup *gg_roll_bass_group_create(const GGRollBassBank *bank, uint64_t anchor_frame,
                                          uint64_t activation_frame) {
    GGRollBassGroup *group = calloc(1, sizeof(*group));
    if (!group) return NULL;
    group->bank = bank;
    group->anchor_frame = anchor_frame;
    group->activation_frame = activation_frame;
    for (size_t voice = 0; voice < bank->count; ++voice) {
        for (int detune = 0; detune < DETUNINGS; ++detune) group->voice[voice].birth[detune] = -100;
    }
    return group;
}

void gg_roll_bass_group_destroy(GGRollBassGroup *group) { free(group); }

static float quantile80(const VoiceHistory *voice, int first, int count, int detune) {
    float sorted[10];
    for (int i = 0; i < count; ++i) {
        const float level = voice->levels[(first + i) % LEVEL_HISTORY][detune];
        int position = i;
        while (position > 0 && sorted[position - 1] > level) {
            sorted[position] = sorted[position - 1];
            position--;
        }
        sorted[position] = level;
    }
    const double position = .8 * (count - 1);
    const int lower = (int)position;
    return (float)(sorted[lower] + (position - lower) * (sorted[lower + 1] - sorted[lower]));
}

static float window_dot(const float *history, const float *taps) {
    // Multiple accumulators allow vector loads without changing the Float32 cache.
    float sum[4] = {0};
    for (size_t i = 0; i < WINDOW; i += 4) {
        for (size_t lane = 0; lane < 4; ++lane) sum[lane] += history[i + lane] * taps[i + lane];
    }
    return (sum[0] + sum[1]) + (sum[2] + sum[3]);
}

static bool observe_voice(const Candidate *candidate, VoiceHistory *voice, const float *history,
                          float rms, int row, uint64_t end_frame, uint64_t anchor_frame,
                          uint64_t activation_frame, GGRollBassEdge *edge) {
    float real[MAX_QUERIES], imag[MAX_QUERIES];
    for (size_t k = 0; k < candidate->queries; ++k) {
        real[k] = window_dot(history, candidate->taps + 2 * k * WINDOW);
        imag[k] = window_dot(history, candidate->taps + (2 * k + 1) * WINDOW);
    }
    float mass = 0;
    for (size_t k = DETUNINGS; k < candidate->queries; ++k) mass += real[k] * real[k] + imag[k] * imag[k];
    mass /= 8.5f;

    int best = -1;
    float best_level = 0, best_cents = 0;
    double best_estimate = 0;
    for (int d = 0; d < DETUNINGS; ++d) {
        const double z_real = real[d] * voice->last_real[d] + imag[d] * voice->last_imag[d];
        const double z_imag = imag[d] * voice->last_real[d] - real[d] * voice->last_imag[d];
        const double phase = atan2(z_imag * candidate->shift_real[d] + z_real * candidate->shift_imag[d],
                                   z_real * candidate->shift_real[d] - z_imag * candidate->shift_imag[d]);
        const double frequency = candidate->frequency[d] + phase * RATE / (2 * PI * HOP);
        const float cents = (float)(1200 * log2(fmax(1e-9, frequency) / candidate->fundamental));
        voice->last_real[d] = real[d];
        voice->last_imag[d] = imag[d];
        voice->cents[row % 3][d] = cents;
        const float level = hypotf(real[d], imag[d]);
        voice->levels[row % LEVEL_HISTORY][d] = level;
        if (row == 9) voice->background[d] = quantile80(voice, 0, 10, d);
        if (row < 16 || end_frame + (uint64_t)(llrint(.065 * RATE) * DECIMATION) < anchor_frame) continue;
        const float recent = fmaxf(voice->background[d], quantile80(voice, row - 15, 5, d));
        if (level >= 2.6 * fmax(.0012, recent) && level >= fmax(.008, .11 * rms)
            && row - voice->birth[d] > 13) voice->birth[d] = row;
        const int age = row - voice->birth[d];
        const float a = voice->cents[0][d], b = voice->cents[1][d], c = voice->cents[2][d];
        const float low = fminf(a, fminf(b, c)), high = fmaxf(a, fmaxf(b, c));
        const float center = a + b + c - low - high;
        const bool steady = fabsf(center) <= 31 && high - low <= 30;
        const bool shape = level * level >= .38 * mass && level >= fmax(.008, .10 * rms);
        voice->consecutive[d] = steady && age >= 2 && age <= 13 && shape ? voice->consecutive[d] + 1 : 0;
        if (voice->consecutive[d] >= 2 && level > best_level) {
            const double estimated = (double)end_frame - age * HOP * DECIMATION - .023 * SAMPLE_RATE;
            if (estimated < activation_frame) continue;
            best = d;
            best_level = level;
            best_cents = center;
            best_estimate = estimated;
        }
    }
    if (best < 0) return false;
    voice->matured = true;
    *edge = (GGRollBassEdge){
        .midi = candidate->midi,
        .estimated_frame = best_estimate,
        .level = best_level,
        .cents = best_cents
    };
    return true;
}

size_t gg_roll_bass_group_observe(GGRollBassGroup *group, uint64_t end_frame,
                                 const float *history, GGRollBassEdge *edges) {
    float power = 0;
    for (size_t i = 0; i < WINDOW; ++i) power += history[i] * history[i];
    const float rms = sqrtf(power / WINDOW);
    size_t written = 0;
    for (size_t i = 0; i < group->bank->count; ++i) {
        VoiceHistory *voice = &group->voice[i];
        if (!voice->matured && observe_voice(&group->bank->candidates[i], voice, history, rms,
                                             group->iteration, end_frame, group->anchor_frame,
                                             group->activation_frame, &edges[written]))
            written++;
    }
    group->iteration++;
    return written;
}
