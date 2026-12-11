#include "phase_harmonic.h"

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
    FFT_LOG = 13, FFT = 1 << FFT_LOG, BINS = 1160,
    MAX_WINDOW = 2240, PARTIALS = 10,
    MIDI_MIN = 36, MIDI_MAX = 84, LOCAL_RADIUS = 12, LOCAL_NOTES = 2 * LOCAL_RADIUS + 1,
};
static const double tau = 6.2831853071795864769;

typedef struct { int width; float hann[MAX_WINDOW]; double peak_normalizer; } Window;
typedef struct { double amp; float xr, xi, yr, yi; } Bin;
typedef struct { double strength, pitch_error; } Vote;

struct PhaseHarmonic {
    unsigned rate;
    int shift, first_bin, last_bin;
    FFTSetup fft;
    Window window[2];
    float real[FFT], imag[FFT];
    Bin bin[BINS];
    float cosine[BINS], sine[BINS];
    double partial_midi[PARTIALS], weights[PARTIALS];
    float contiguous[MAX_WINDOW + 220];
    uint64_t floor_frame, origin_floor, last_frame, first_vote;
    int onset_id, origin_midi, candidate, prior_midi;
    double prior_strength;
    double masking_hz;
    float prior_spectrum[2][BINS];
    unsigned hop, startup_frames, vote_span, vote_timeout, leakage_guard;
};

PhaseHarmonic *phase_harmonic_create(unsigned rate) {
    if (rate < 32000 || rate > 96000) return NULL;
    PhaseHarmonic *detector = calloc(1, sizeof(*detector));
    if (!detector) return NULL;
    detector->fft = vDSP_create_fftsetup(FFT_LOG, kFFTRadix2);
    if (!detector->fft) {
        free(detector);
        return NULL;
    }
    detector->rate = rate;
    detector->hop = (unsigned)llround(128.0 * rate / 44100.0);
    detector->startup_frames = (unsigned)llround(.045 * rate);
    detector->vote_span = (unsigned)ceil(.0055 * rate);
    detector->vote_timeout = (unsigned)llround(.040 * rate);
    detector->leakage_guard = (unsigned)llround(.012 * rate);
    phase_harmonic_reset(detector, 0);
    detector->shift = (int)llround(96.0 * rate / 44100.0);
    detector->first_bin = (int)llround(12.0 * 44100.0 / rate);
    detector->last_bin = (int)llround(840.0 * 44100.0 / rate);
    for (int mode = 0; mode < 2; ++mode) {
        Window *window = &detector->window[mode];
        window->width = (int)llround((mode ? 1024.0 : 704.0) * rate / 44100.0);
        double sum = 0;
        for (int i = 0; i < window->width; ++i) {
            double taper = .5 * (1 - cos(tau * i / (window->width - 1)));
            window->hann[i] = (float)taper;
            sum += taper;
        }
        window->peak_normalizer = 2.0 / sum;
    }
    for (int i = detector->first_bin; i <= detector->last_bin; ++i) {
        double rotation = -tau * i * detector->shift / FFT;
        detector->cosine[i] = (float)cos(rotation);
        detector->sine[i] = (float)sin(rotation);
    }
    for (int i = 0; i < PARTIALS; ++i) {
        detector->partial_midi[i] = 12 * log2(i + 1);
        detector->weights[i] = pow(i + 1, -.40);
    }
    return detector;
}

void phase_harmonic_destroy(PhaseHarmonic *detector) {
    if (!detector) return;
    vDSP_destroy_fftsetup(detector->fft);
    free(detector);
}

size_t phase_harmonic_state_bytes(void) { return sizeof(PhaseHarmonic); }

unsigned phase_harmonic_required(const PhaseHarmonic *detector, bool wide) {
    return detector ? detector->window[wide].width + detector->shift : 0;
}

static bool measure_strength(PhaseHarmonic *detector, const float *samples_end,
                             int origin_midi, bool wide, PhaseHarmonicFit *out, double *strength) {
    if (!detector || !samples_end || !out || origin_midi < MIDI_MIN || origin_midi > MIDI_MAX) return false;
    const Window *window = &detector->window[wide];
    const float *latest = samples_end - window->width;
    const float *earlier = latest - detector->shift;
    // FFT(latest + i*earlier) carries both real spectra. For bin k,
    // use symmetry at N-k to demultiplex their independent phases.
    for (int i = 0; i < window->width; ++i) {
        detector->real[i] = latest[i] * window->hann[i];
        detector->imag[i] = earlier[i] * window->hann[i];
    }
    memset(detector->real + window->width, 0, (FFT - window->width) * sizeof(float));
    memset(detector->imag + window->width, 0, (FFT - window->width) * sizeof(float));
    DSPSplitComplex packed = {detector->real, detector->imag};
    vDSP_fft_zip(detector->fft, &packed, 1, FFT_LOG, FFT_FORWARD);
    for (int k = detector->first_bin - 1; k <= detector->last_bin + 1; ++k) {
        double forward_real = detector->real[k];
        double mirror_real = detector->real[FFT - k];
        double forward_imag = detector->imag[k];
        double mirror_imag = detector->imag[FFT - k];
        Bin *value = &detector->bin[k];
        value->xr = (float)(.5 * (forward_real + mirror_real));
        value->xi = (float)(.5 * (forward_imag - mirror_imag));
        value->yr = (float)(.5 * (forward_imag + mirror_imag));
        value->yi = (float)(.5 * (mirror_real - forward_real));
        value->amp = value->xr * (double)value->xr + value->xi * (double)value->xi;
    }
    double peak = 0;
    for (int k = detector->first_bin; k <= detector->last_bin; ++k) {
        double amp = detector->bin[k].amp;
        if (amp >= detector->bin[k - 1].amp && amp > detector->bin[k + 1].amp && amp > peak) peak = amp;
    }
    double limit = .0002 / window->peak_normalizer;
    limit = fmax(limit * limit, peak * .028 * .028);
    Vote all[LOCAL_NOTES][PARTIALS] = {0};
    double unique[LOCAL_NOTES][PARTIALS] = {0};
    int lowest = origin_midi - LOCAL_RADIUS;
    if (lowest < MIDI_MIN) lowest = MIDI_MIN;
    int highest = origin_midi + LOCAL_RADIUS;
    if (highest > MIDI_MAX) highest = MIDI_MAX;
    const int count = highest - lowest + 1;
    double strongest = 0;
    for (int k = detector->first_bin; k <= detector->last_bin; ++k) {
        const Bin *value = &detector->bin[k];
        double norm2 = value->amp;
        if (norm2 < limit || norm2 < detector->bin[k - 1].amp || norm2 <= detector->bin[k + 1].amp) continue;
        if (value->yr * (double)value->yr + value->yi * (double)value->yi <= .42 * .42 * norm2) continue;
        double real = value->xr * (double)value->yr + value->xi * (double)value->yi;
        double imag = value->xi * (double)value->yr - value->xr * (double)value->yi;
        double delta = atan2(imag * detector->cosine[k] + real * detector->sine[k],
                             real * detector->cosine[k] - imag * detector->sine[k]) * detector->rate / (tau * detector->shift);
        double hz = k * (double)detector->rate / FFT + delta;
        if (fabs(delta) >= .38 * detector->rate / window->width || hz <= 70.) continue;
        double midi = 69 + 12 * log2(hz / 440);
        double amp = sqrt(norm2);
        if (amp > strongest) strongest = amp;
        bool exclusive = true;
        for (int order = 0; order < PARTIALS; ++order) {
            if (fabs(midi - origin_midi - detector->partial_midi[order]) < .36) {
                exclusive = false;
                break;
            }
        }
        for (int order = 0; order < PARTIALS; ++order) {
            double estimate = midi - detector->partial_midi[order];
            int note = (int)round(estimate);
            double offset = estimate - note;
            if (note < lowest || note > highest || fabs(offset) >= .34) continue;
            int index = note - lowest;
            double strength = (1 - fabs(offset) / .34) * amp;
            if (strength > all[index][order].strength) all[index][order] = (Vote){strength, offset};
            if (exclusive && strength > unique[index][order]) unique[index][order] = strength;
        }
    }

    double scores[LOCAL_NOTES] = {0}, exclusive_scores[LOCAL_NOTES] = {0};
    int winner = 0, projected = -1;
    int origin_index = origin_midi - lowest;
    for (int i = 0; i < count; ++i) {
        for (int p = 0; p < PARTIALS; ++p) {
            scores[i] += all[i][p].strength * detector->weights[p];
            exclusive_scores[i] += unique[i][p] * detector->weights[p];
        }
        if (scores[i] > scores[winner]) winner = i;
        if (i != origin_index && (projected < 0 || exclusive_scores[i] > exclusive_scores[projected])) projected = i;
    }
    if (winner == origin_index || projected != winner || scores[winner] <= 0) return false;
    double rival = 1e-7 / window->peak_normalizer;
    for (int i = 0; i < count; ++i) {
        if (i != winner && scores[i] > rival) rival = scores[i];
    }
    if (scores[winner] < fmax(1.18 * scores[origin_index], 1.13 * rival)) return false;
    double threshold = strongest * .045, weighted_error = 0, weight = 0;
    int votes = 0, owned = 0;
    for (int p = 0; p < PARTIALS; ++p) {
        if (unique[winner][p] > threshold) ++owned;
        if (all[winner][p].strength <= threshold) continue;
        weighted_error += all[winner][p].strength * all[winner][p].pitch_error;
        weight += all[winner][p].strength;
        ++votes;
    }
    if (votes < 2 || owned < 2) return false;
    *out = (PhaseHarmonicFit){lowest + winner, votes, lowest + winner + weighted_error / weight, scores[winner] / rival};
    if (strength) *strength = scores[winner] * window->peak_normalizer;
    return true;
}

bool phase_harmonic_measure(PhaseHarmonic *detector, const float *samples_end,
                           int origin_midi, bool wide, PhaseHarmonicFit *out) {
    return measure_strength(detector, samples_end, origin_midi, wide, out, NULL);
}

void phase_harmonic_reset(PhaseHarmonic *detector, uint64_t first_frame) {
    if (!detector) return;
    detector->floor_frame = first_frame;
    detector->last_frame = 0;
    detector->first_vote = 0;
    detector->onset_id = 0;
    detector->origin_midi = -1;
    detector->candidate = -1;
    detector->prior_midi = -1;
    detector->prior_strength = 0;
    detector->masking_hz = 0;
}

void phase_harmonic_interrupt(PhaseHarmonic *detector, uint64_t first_frame) {
    if (!detector) return;
    phase_harmonic_reset(detector, first_frame);
    detector->origin_floor = first_frame;
}

static const float *window_end(PhaseHarmonic *detector, const float *ring, unsigned capacity,
                               uint64_t end, unsigned width) {
    unsigned offset = (unsigned)((end - width) % capacity);
    unsigned before_wrap = capacity - offset;
    if (before_wrap >= width) return ring + offset + width;
    memcpy(detector->contiguous, ring + offset, before_wrap * sizeof(float));
    memcpy(detector->contiguous + before_wrap, ring, (width - before_wrap) * sizeof(float));
    return detector->contiguous + width;
}

static void capture_prior_spectrum(PhaseHarmonic *detector, bool wide) {
    const Window *window = &detector->window[wide];
    float *saved = detector->prior_spectrum[wide];
    for (int k = detector->first_bin - 1; k <= detector->last_bin + 1; ++k) {
        saved[k] = (float)(sqrt(detector->bin[k].amp) * window->peak_normalizer);
    }
}

static void capture_masking_pitch(PhaseHarmonic *detector, const float *ring, unsigned capacity,
                                  uint64_t floor, uint64_t onset, int midi, unsigned narrow, unsigned broad) {
    detector->masking_hz = 0;
    // Allow the onset estimate to follow the actual attack by several ms.
    if (onset < floor + broad + detector->leakage_guard) return;
    const uint64_t prior_end = onset - detector->leakage_guard;
    PhaseHarmonicFit prior_long, prior_short;
    if (!phase_harmonic_measure(detector, window_end(detector, ring, capacity, prior_end, broad),
                                 midi, true, &prior_long)) return;
    capture_prior_spectrum(detector, true);
    if (phase_harmonic_measure(detector, window_end(detector, ring, capacity, prior_end, narrow),
                                midi, false, &prior_short) && prior_short.midi != prior_long.midi) return;
    capture_prior_spectrum(detector, false);
    detector->masking_hz = 440 * exp2((prior_long.fine_midi - 69) / 12);
}

static double amplitude_at(const PhaseHarmonic *detector, double hz, bool wide, bool previous) {
    const double bin = hz * FFT / detector->rate;
    const int left = (int)bin;
    if (left < detector->first_bin - 1 || left > detector->last_bin) return 0;
    const double offset = bin - left;
    if (previous) {
        const float *saved = detector->prior_spectrum[wide];
        return saved[left] + (saved[left + 1] - saved[left]) * offset;
    }
    const double a = sqrt(detector->bin[left].amp), b = sqrt(detector->bin[left + 1].amp);
    return (a + (b - a) * offset) * detector->window[wide].peak_normalizer;
}

// Magnitude response of a normalized Hann window at a fractional bin offset
// of the unpadded window. The limits at DC and at the adjacent bins
// avoid division by zero. Zero padding does not narrow this response.
static double hann_leakage(double offset) {
    const double x = fabs(offset);
    if (x < 1e-6) return 1;
    if (fabs(x - 1) < .001) return .5;
    const double radians = .5 * tau * x;
    return fabs(sin(radians) / (radians * (1 - x * x)));
}

static double residual_support(const PhaseHarmonic *detector, double hz, bool wide, bool previous, int *votes) {
    const double upper_hz = 840.0 * 44100 / FFT;
    const double semitone_ratio = 1.0210121257071934; // 0.36 semitones
    const double span = detector->window[wide].width / (double)detector->rate;
    double rival_amplitude[PARTIALS];
    int rival_count = 0;
    for (int h = 1; h <= PARTIALS && h * detector->masking_hz < upper_hz; ++h) {
        rival_amplitude[rival_count++] = amplitude_at(detector, h * detector->masking_hz, wide, previous);
    }
    double score = 0;
    *votes = 0;
    for (int h = 1; h <= PARTIALS && h * hz < upper_hz; ++h) {
        const double f = h * hz;
        double amplitude = amplitude_at(detector, f, wide, previous);
        if (amplitude <= 0) continue;
        const double low = f / semitone_ratio, high = f * semitone_ratio;
        double leakage = 0;
        bool overlapped = false;
        for (int j = 0; j < rival_count; ++j) {
            const double rival = (j + 1) * detector->masking_hz;
            if (rival > low && rival < high) {
                overlapped = true;
                break;
            }
            leakage += hann_leakage((f - rival) * span) * rival_amplitude[j];
        }
        if (overlapped) continue;
        amplitude = fmax(0, amplitude - 1.25 * leakage);
        if (amplitude >= .00035) ++*votes;
        score += amplitude * detector->weights[h - 1];
    }
    return score;
}

static bool has_masked_tail(const PhaseHarmonic *detector, double midi) {
    if (detector->masking_hz <= 0) return false;
    const double hz = 440 * exp2((midi - 69) / 12);
    const double min_ratio = 1.023373891996775; // 0.4 semitones
    const double ratio = hz / detector->masking_hz;
    if (ratio > 1 / min_ratio && ratio < min_ratio) return false;
    int votes;
    const double previous = residual_support(detector, hz, true, true, &votes);
    if (votes < 2) return false;
    residual_support(detector, hz, false, true, &votes);
    return votes >= 2 && residual_support(detector, hz, true, false, &votes) <= 1.25 * previous;
}

bool phase_harmonic_observe(PhaseHarmonic *detector, const float *ring, unsigned capacity,
                            uint64_t frontier, uint64_t origin_frame, int onset_id, int origin_midi,
                            PhaseHarmonicObservation *out) {
    if (!detector || !ring || !out || onset_id <= 0 || origin_midi < MIDI_MIN || origin_midi > MIDI_MAX ||
        origin_frame < detector->origin_floor || origin_frame >= frontier || frontier <= detector->floor_frame) return false;
    unsigned narrow = phase_harmonic_required(detector, false);
    unsigned broad = phase_harmonic_required(detector, true);
    if (capacity <= broad) return false;
    uint64_t floor_frame = detector->floor_frame;
    if (frontier - floor_frame >= capacity) floor_frame = frontier - capacity + 1;
    if (onset_id != detector->onset_id || origin_midi != detector->origin_midi) {
        detector->onset_id = onset_id;
        detector->origin_midi = origin_midi;
        detector->candidate = -1;
        detector->first_vote = 0;
        detector->prior_midi = -1;
        detector->prior_strength = 0;
        // Cache an independently resolved pitch that was already ringing
        // before this attack. It can qualify a later fit, never support it.
        const unsigned onset_guard = (unsigned)llround(.006 * detector->rate);
        if (origin_frame >= floor_frame + broad + onset_guard) {
            const uint64_t prior_end = origin_frame - onset_guard;
            PhaseHarmonicFit prior_short, prior_long;
            if (phase_harmonic_measure(detector, window_end(detector, ring, capacity, prior_end, narrow),
                                       origin_midi, false, &prior_short) &&
                measure_strength(detector, window_end(detector, ring, capacity, prior_end, broad),
                                 origin_midi, true, &prior_long, &detector->prior_strength) &&
                prior_long.midi == prior_short.midi && fabs(prior_long.fine_midi - prior_short.fine_midi) <= .23) {
                detector->prior_midi = prior_long.midi;
            }
        }
        capture_masking_pitch(detector, ring, capacity, floor_frame, origin_frame, origin_midi, narrow, broad);
    }
    if (origin_frame > floor_frame) floor_frame = origin_frame;
    uint64_t head = frontier / detector->hop * detector->hop;
    uint64_t eligible = origin_frame + detector->startup_frames - detector->hop;
    if (eligible < floor_frame + broad - 1) eligible = floor_frame + broad - 1;
    if (eligible < detector->last_frame) eligible = detector->last_frame;
    // A late confirmation may examine its already available PCM. Bound the
    // work to the most recent 40 ms, never the full age of a sustained note.
    if (head > detector->vote_timeout && eligible < head - detector->vote_timeout)
        eligible = head - detector->vote_timeout;
    if (detector->first_vote && (head - detector->first_vote > detector->vote_timeout ||
        eligible >= detector->last_frame + detector->hop)) {
        detector->candidate = -1;
        detector->first_vote = 0;
    }
    bool published = false;
    for (uint64_t end = (eligible / detector->hop + 1) * detector->hop; end <= head; end += detector->hop) {
        PhaseHarmonicFit fast, slow;
        if (!phase_harmonic_measure(detector, window_end(detector, ring, capacity, end, narrow),
                                   origin_midi, false, &fast)) {
            detector->candidate = -1;
            detector->first_vote = 0;
            continue;
        }
        if (detector->candidate != fast.midi) {
            detector->candidate = fast.midi;
            detector->first_vote = end;
            continue;
        }
        if (end - detector->first_vote < detector->vote_span) continue;
        double strength;
        if (!measure_strength(detector, window_end(detector, ring, capacity, end, broad),
                              origin_midi, true, &slow, &strength) ||
            slow.midi != fast.midi || fabs(slow.fine_midi - fast.fine_midi) > .23 ||
            (slow.midi == detector->prior_midi && strength <= 1.25 * detector->prior_strength)) continue;
        if (has_masked_tail(detector, fast.fine_midi)) continue;
        uint64_t begin = detector->first_vote - narrow;
        if (end - broad < begin) begin = end - broad;
        *out = (PhaseHarmonicObservation){fast, begin, end, (end - detector->first_vote) * 1000.0 / detector->rate};
        published = true;
    }
    if (head > detector->last_frame) detector->last_frame = head;
    return published;
}
