#include "voice_innovation.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>

#if defined(GUGU_PORTABLE_DSP)
#define GUGU_FFT_ONLY
#include "accelerate_compat.h"
#else
#include <Accelerate/Accelerate.h>
#endif

enum {
    FFT_LOG = 12, FFT_SIZE = 1 << FFT_LOG, BINS = FFT_SIZE / 2 + 1,
    SHORT_WINDOW = 768, LONG_WINDOW = 1536, WINDOW_COUNT = 2, PARTIAL_COUNT = 8,
    PCM_RING = 2048, HISTORY = 32,
    PITCH_COUNT = VOICE_INNOVATION_PITCHES,
    POSTERIOR_WIDTH = 24, MAGNITUDE_WIDTH = 11, PHASE_WIDTH = 10,
    PHASE_OFFSET = POSTERIOR_WIDTH + WINDOW_COUNT * MAGNITUDE_WIDTH,
};
static const double tau = 6.2831853071795864769;
static const int widths[WINDOW_COUNT] = {SHORT_WINDOW, LONG_WINDOW};
static const int neighbors[] = {12, 7, 1, -1, -7, -12};
_Static_assert(PHASE_OFFSET + WINDOW_COUNT * PHASE_WIDTH == VOICE_INNOVATION_FEATURES, "Voice feature layout");

typedef struct { float real, imag; } Complex;
typedef struct { Complex value; float db; } Partial;
typedef struct {
    uint64_t end;
    float posterior[2 * PITCH_COUNT];
    float peak_db[WINDOW_COUNT];
    Partial partial[WINDOW_COUNT][PITCH_COUNT][PARTIAL_COUNT];
} Frame;
typedef struct {
    int bin, below, above;
    float fraction, weight;
    Complex upper[WINDOW_COUNT];
} PartialTemplate;
typedef struct {
    uint64_t samples;
    Complex turn[PITCH_COUNT][PARTIAL_COUNT];
} PhaseRotation;

struct VoiceInnovation {
    FFTSetup fft;
    float hann[WINDOW_COUNT][LONG_WINDOW];
    double radians[PITCH_COUNT];
    PartialTemplate harmonic[PITCH_COUNT][PARTIAL_COUNT];
    PhaseRotation forward, backward;
    float ring[PCM_RING];
    float fft_real[FFT_SIZE], fft_imag[FFT_SIZE];
    Complex spectrum[WINDOW_COUNT][BINS];
    Frame frames[HISTORY];
    float values[PITCH_COUNT][VOICE_INNOVATION_FEATURES];
    uint64_t samples;
    uint64_t observations;
};

static Complex multiply(Complex a, Complex b) {
    return (Complex){a.real * b.real - a.imag * b.imag, a.real * b.imag + a.imag * b.real};
}

static float power(Complex value) {
    return value.real * value.real + value.imag * value.imag;
}

static float db(float energy) { return 10.f * log10f(fmaxf(energy, 1e-10f)); }
static float clip(float value, float low, float high) { return fminf(high, fmaxf(low, value)); }

VoiceInnovation *voice_innovation_create(void) {
    VoiceInnovation *state = calloc(1, sizeof(*state));
    if (!state) return NULL;
    state->fft = vDSP_create_fftsetup(FFT_LOG, kFFTRadix2);
    if (!state->fft) {
        free(state);
        return NULL;
    }
    Complex center[WINDOW_COUNT];
    for (int w = 0; w < WINDOW_COUNT; ++w) {
        int width = widths[w];
        double phase = tau * (width - 1) / (2 * FFT_SIZE);
        center[w] = (Complex){(float)cos(phase), (float)sin(phase)};
        for (int i = 0; i < width; ++i)
            state->hann[w][i] = (float)(.5 - .5 * cos(tau * i / (width - 1)));
    }
    for (int p = 0; p < PITCH_COUNT; ++p) {
        double fundamental = 440 * exp2((VOICE_INNOVATION_FIRST_MIDI + p - 69) / 12.0);
        state->radians[p] = tau / VOICE_INNOVATION_RATE * fundamental;
        float weight_sum = 0;
        for (int h = 0; h < PARTIAL_COUNT; ++h) {
            PartialTemplate *t = &state->harmonic[p][h];
            double frequency = fundamental * (h + 1);
            double bin = frequency * FFT_SIZE / VOICE_INNOVATION_RATE;
            t->bin = (int)bin;
            t->above = t->bin + 4;
            t->below = t->bin > 4 ? t->bin - 3 : 1;
            t->fraction = (float)(bin - t->bin);
            t->weight = frequency < 9000 ? (float)(1 / sqrt(h + 1.0)) : 0;
            weight_sum += t->weight;
            for (int w = 0; w < WINDOW_COUNT; ++w)
                t->upper[w] = (Complex){center[w].real * t->fraction, center[w].imag * t->fraction};
        }
        for (int h = 0; h < PARTIAL_COUNT; ++h) state->harmonic[p][h].weight /= weight_sum;
    }
    state->forward.samples = state->backward.samples = UINT64_MAX;
    return state;
}

void voice_innovation_destroy(VoiceInnovation *state) {
    if (!state) return;
    vDSP_destroy_fftsetup(state->fft);
    free(state);
}

void voice_innovation_reset(VoiceInnovation *state) {
    if (!state) return;
    state->samples = state->observations = 0;
    memset(state->ring, 0, sizeof(state->ring));
}

size_t voice_innovation_state_bytes(void) { return sizeof(VoiceInnovation); }

void voice_innovation_feed(VoiceInnovation *state, const float *pcm, size_t frames) {
    if (!state || !pcm) return;
    // Older samples cannot contribute to either window at the next frontier.
    if (frames > PCM_RING) {
        size_t skip = frames - PCM_RING;
        state->samples += skip;
        pcm += skip;
        frames -= skip;
    }
    size_t index = state->samples & (PCM_RING - 1);
    size_t length = PCM_RING - index;
    if (length > frames) length = frames;
    memcpy(state->ring + index, pcm, length * sizeof(float));
    memcpy(state->ring, pcm + length, (frames - length) * sizeof(float));
    state->samples += frames;
}

static const Frame *past(const VoiceInnovation *state, uint64_t end, unsigned delay) {
    static const Frame missing = {0};
    if (end <= delay) return &missing;
    uint64_t first = state->observations > HISTORY ? state->observations - HISTORY : 0;
    for (uint64_t i = state->observations - 1; i > first;) {
        const Frame *frame = &state->frames[--i & (HISTORY - 1)];
        if (frame->end <= end - delay) return frame;
    }
    return &missing;
}

static void transform(VoiceInnovation *state, Frame *frame) {
    size_t short_start = (state->samples - SHORT_WINDOW) & (PCM_RING - 1);
    size_t long_start = (state->samples - LONG_WINDOW) & (PCM_RING - 1);
    for (int i = 0; i < SHORT_WINDOW; ++i)
        state->fft_real[i] = state->ring[(short_start + i) & (PCM_RING - 1)] * state->hann[0][i];
    for (int i = 0; i < LONG_WINDOW; ++i)
        state->fft_imag[i] = state->ring[(long_start + i) & (PCM_RING - 1)] * state->hann[1][i];
    memset(state->fft_real + SHORT_WINDOW, 0, (FFT_SIZE - SHORT_WINDOW) * sizeof(float));
    memset(state->fft_imag + LONG_WINDOW, 0, (FFT_SIZE - LONG_WINDOW) * sizeof(float));
    DSPSplitComplex packed = {state->fft_real, state->fft_imag};
    vDSP_fft_zip(state->fft, &packed, 1, FFT_LOG, FFT_FORWARD);

    // Split two tapered real spectra from one complex transform.
    float peak[WINDOW_COUNT] = {0};
    for (int k = 0; k < BINS; ++k) {
        int mirror = (FFT_SIZE - k) & (FFT_SIZE - 1);
        float ar = state->fft_real[k], ai = state->fft_imag[k];
        float br = state->fft_real[mirror], bi = state->fft_imag[mirror];
        Complex short_bin = {.5f * (ar + br), .5f * (ai - bi)};
        Complex long_bin = {.5f * (ai + bi), .5f * (br - ar)};
        state->spectrum[0][k] = short_bin;
        state->spectrum[1][k] = long_bin;
        peak[0] = fmaxf(peak[0], power(short_bin));
        peak[1] = fmaxf(peak[1], power(long_bin));
    }
    for (int w = 0; w < WINDOW_COUNT; ++w) {
        frame->peak_db[w] = db(peak[w]);
        for (int p = 0; p < PITCH_COUNT; ++p) {
            for (int h = 0; h < PARTIAL_COUNT; ++h) {
                const PartialTemplate *t = &state->harmonic[p][h];
                Complex low = state->spectrum[w][t->bin];
                Complex upper = multiply(state->spectrum[w][t->bin + 1], t->upper[w]);
                Complex z = {low.real * (1.f - t->fraction) + upper.real,
                             low.imag * (1.f - t->fraction) + upper.imag};
                frame->partial[w][p][h] = (Partial){z, db(power(z))};
            }
        }
    }
}

static void rotate(PhaseRotation *table, const double radians[PITCH_COUNT], uint64_t samples, double direction) {
    if (table->samples == samples) return;
    table->samples = samples;
    for (int p = 0; p < PITCH_COUNT; ++p) {
        double theta = radians[p] * (double)samples * direction;
        double c = cos(theta), s = sin(theta);
        double re = c, im = s;
        for (int h = 0; h < PARTIAL_COUNT; ++h) {
            table->turn[p][h] = (Complex){(float)re, (float)im};
            double next = re * c - im * s;
            im = im * c + re * s;
            re = next;
        }
    }
}

static float posterior_at(const Frame *frame, int pitch, int channel) {
    return pitch >= 0 && pitch < PITCH_COUNT ? frame->posterior[pitch * 2 + channel] : 0;
}

static void posterior_features(VoiceInnovation *state, const Frame *now, const Frame *p5, const Frame *p12,
                               const Frame *p25, const Frame *p48) {
    int voices = 0;
    for (int p = 0; p < PITCH_COUNT; ++p) voices += posterior_at(now, p, 1) > .48f;
    for (int p = 0; p < PITCH_COUNT; ++p) {
        float *values = state->values[p];
        values[0] = posterior_at(now, p, 0);
        values[1] = posterior_at(now, p, 1);
        values[2] = posterior_at(p5, p, 1);
        values[3] = posterior_at(p12, p, 1);
        values[4] = posterior_at(p25, p, 1);
        values[5] = posterior_at(p48, p, 1);
        values[6] = posterior_at(p5, p, 0);
        values[7] = posterior_at(p12, p, 0);
        values[8] = posterior_at(p25, p, 0);
        for (int i = 0; i < 3; ++i) values[9 + i] = values[1] - values[2 + i];
        for (int i = 0; i < 2; ++i) values[12 + i] = values[0] - values[6 + i];
        values[14] = voices / 6.f;
        values[15] = (VOICE_INNOVATION_FIRST_MIDI + p - 62) / 27.f;
        for (int i = 0; i < 6; ++i) values[16 + i] = posterior_at(now, p + neighbors[i], 1);
        values[22] = fmaxf(posterior_at(now, p - 1, 0), posterior_at(now, p + 1, 0));
        values[23] = fmaxf(posterior_at(now, p - 12, 0), posterior_at(now, p + 12, 0));
    }
}

static float residual_db(Complex current, Complex last, Complex previous, Complex forward,
                         Complex backward, double scale) {
    float last_power = power(last);
    if (last_power == 0) return db(power(current));
    Complex cross = multiply(multiply(last, (Complex){previous.real, -previous.imag}), backward);
    double correction = (double)atan2f(cross.imag, cross.real) * scale;
    float damping = clip(sqrtf(sqrtf(last_power) / fmaxf(sqrtf(power(previous)), 1e-7f)), .70f, 1.05f);
    double c = cos(correction), s = sin(correction);
    Complex advanced = multiply(last, forward);
    double real = current.real - damping * (advanced.real * c - advanced.imag * s);
    double imag = current.imag - damping * (advanced.real * s + advanced.imag * c);
    return (float)(10 * log10(fmax(real * real + imag * imag, 1e-10)));
}

static float phase_neighbor(const VoiceInnovation *state, int pitch, int col) {
    return pitch >= 0 && pitch < PITCH_COUNT ? state->values[pitch][col] : 0;
}

static void harmonic_features(VoiceInnovation *state, const Frame *now, const Frame *p5,
                              const Frame *p12, const Frame *p25, const Frame *p24) {
    uint64_t delta = now->end - p12->end, history = p12->end - p24->end;
    double scale = (double)delta / (history ? (double)history : 1.0);
    rotate(&state->forward, state->radians, delta, 1.);
    rotate(&state->backward, state->radians, history, -1.);
    for (int w = 0; w < WINDOW_COUNT; ++w) {
        int phase_col = PHASE_OFFSET + w * PHASE_WIDTH;
        for (int p = 0; p < PITCH_COUNT; ++p) {
            float *mag = state->values[p] + POSTERIOR_WIDTH + w * MAGNITUDE_WIDTH;
            float *phase = state->values[p] + phase_col;
            memset(mag, 0, MAGNITUDE_WIDTH * sizeof(float));
            memset(phase, 0, PHASE_WIDTH * sizeof(float));
            for (int h = 0; h < PARTIAL_COUNT; ++h) {
                const PartialTemplate *t = &state->harmonic[p][h];
                const Partial *partial = &now->partial[w][p][h];
                float absolute = partial->db;
                float rel = clip(absolute - now->peak_db[w], -66, 0);
                float shoulder = .5f * (power(state->spectrum[w][t->below]) + power(state->spectrum[w][t->above]));
                float contrast = clip(absolute - db(shoulder), -26, 26);
                float quick = clip(absolute - p5->partial[w][p][h].db, -36, 36);
                float fresh = clip(absolute - p25->partial[w][p][h].db, -40, 40);
                mag[0] += rel * t->weight;
                mag[1] += quick * t->weight;
                mag[2] += fresh * t->weight;
                mag[3] += contrast * t->weight;
                mag[4] += fresh > 7 && rel > -30 && contrast > 0 && t->weight > 0;
                float residual = residual_db(partial->value, p12->partial[w][p][h].value,
                                             p24->partial[w][p][h].value, state->forward.turn[p][h],
                                             state->backward.turn[p][h], scale);
                float novel = clip(residual - absolute, -36, 12);
                float phase_error = clip(residual - now->peak_db[w], -66, 0);
                phase[0] += novel * t->weight;
                phase[1] += phase_error * t->weight;
                phase[2] += novel > -4 && fresh > 6 && rel > -26 && t->weight > 0;
                if (h < 3) {
                    mag[5 + h] = rel;
                    mag[8 + h] = fresh;
                    phase[3 + h] = novel;
                }
                if (h < 2) phase[6 + h] = phase_error;
            }
        }
        for (int p = 0; p < PITCH_COUNT; ++p) {
            float *phase = state->values[p] + phase_col;
            phase[8] = phase[0] - fmaxf(phase_neighbor(state, p - 1, phase_col), phase_neighbor(state, p + 1, phase_col));
            phase[9] = phase[0] - fmaxf(phase_neighbor(state, p - 12, phase_col), phase_neighbor(state, p + 12, phase_col));
        }
    }
}

bool voice_innovation_observe(VoiceInnovation *state, const float probabilities[2 * PITCH_COUNT]) {
    if (!state || !probabilities || !state->samples) return false;
    uint64_t write = state->observations;
    if (write && state->frames[(write - 1) & (HISTORY - 1)].end == state->samples) return false;
    Frame *frame = &state->frames[write & (HISTORY - 1)];
    ++state->observations;
    frame->end = state->samples;
    memcpy(frame->posterior, probabilities, sizeof(frame->posterior));
    transform(state, frame);
    // Round the four time offsets at 44.1 kHz exactly as the reference.
    const Frame *p5 = past(state, frame->end, 220), *p12 = past(state, frame->end, 529);
    const Frame *p25 = past(state, frame->end, 1102), *p48 = past(state, frame->end, 2117);
    const Frame *p24 = past(state, p12->end, 529);
    posterior_features(state, frame, p5, p12, p25, p48);
    harmonic_features(state, frame, p5, p12, p25, p24);
    return true;
}

bool voice_innovation_features(const VoiceInnovation *state, int midi, float out[VOICE_INNOVATION_FEATURES]) {
    if (!state || !state->observations || !out ||
        midi < VOICE_INNOVATION_FIRST_MIDI || midi >= VOICE_INNOVATION_FIRST_MIDI + PITCH_COUNT) return false;
    int pitch = midi - VOICE_INNOVATION_FIRST_MIDI;
    memcpy(out, state->values[pitch], sizeof(state->values[0]));
    return true;
}
