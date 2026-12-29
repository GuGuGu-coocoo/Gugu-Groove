#include "bend_pair.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>

#if defined(GUGU_PORTABLE_DSP)
#define GUGU_FFT_ONLY
#include "accelerate_compat.h"
#else
#include <Accelerate/Accelerate.h>
#endif

enum { UNCHECKED, CLEAR_BAND, FIXED_TONE };
enum { BASS_FIRST = 36, BASS_NOTES = 84 - BASS_FIRST };
enum { FFT_LOG = 13, FFT_SIZE = 1 << FFT_LOG, MAX_WINDOW = 3600, MAX_PEAKS = 320, PARTIALS = 6 };
static const double bend_pi = 3.14159265358979323846;

typedef struct {
    double hz, amplitude;
    int bin;
} Peak;

typedef struct {
    Peak peaks[MAX_PEAKS];
    unsigned count, harmonic_count;
} Spectrum;

enum {
    PHASE_HISTORY = 12,
    DIFFERENCE = 0, DOUBLE_DIFFERENCE = 1, CUBIC_DIFFERENCE = 3, CUBIC_SUM_HIGH = 4, CUBIC_SUM_LOW = 5,
    QUARTIC_SUM_LOW = 6, DOUBLE_SUM = 7, QUARTIC_SUM_HIGH = 8,
    UPPER_SECOND = 9, LOWER_SECOND = 12, PRODUCT_COUNT = 14
};

typedef struct {
    int lower, upper;
    bool mixed;
} PhaseProduct;

// Quadratic difference, independent cubic products, and partial references.
static const PhaseProduct products[PRODUCT_COUNT] = {
    {-1, 1, true}, {-2, 2, true}, {1, 1, true}, {2, -1, true},
    {1, 2, true}, {2, 1, true}, {3, 1, true}, {2, 2, true}, {1, 3, true},
    {0, 2, false}, {0, 3, false}, {0, 4, false}, {2, 0, false}, {3, 0, false}
};

typedef struct {
    double real, imaginary;
    int midi;
} PhaseVote;

typedef struct {
    PhaseVote votes[PHASE_HISTORY][PRODUCT_COUNT];
    unsigned count, cursor;
    double previous_hz[2];
    int rival_count;
    double rival_hz;
    bool independent_rival;
    int difference;
    double initial_difference;
    bool restricted, competing;
    // Recheck the long spectrum on all subsequent revisions.
    bool divergent;
    PhaseVote octave[PHASE_HISTORY];
} PhaseTrack;

typedef struct {
    double hz, amplitude, support;
    int peaks[PARTIALS];
    int count;
} Voice;

typedef struct {
    int onset_id, voice;
    double hz, amplitude, other_floor;
    uint64_t delayed_end;
} FirstPluck;

// The low ridge can be coupled to the two strings while its own
// octave follows that measured ridge more closely than 2 * (H - L).
enum {
    LINK_DELTA, LINK_OCTAVE, LINK_LOW_SUM, LINK_HIGH_SUM, LINK_LOW_SIDE, LINK_HIGH_SIDE,
    LINK_LOW_REF, LINK_HIGH_REF, LINK_SUM_REF, LINK_THIRD, LINK_TERMS
};
// LINK_OCTAVE uses the actual low peak as a reference in observe_link.
static const PhaseProduct link_terms[LINK_TERMS] = {
    {-1, 1, true}, {-2, 2, true}, {2, 1, true}, {1, 2, true}, {2, -1, true}, {-1, 2, true},
    {2, 0, false}, {0, 2, false}, {2, 2, true}, {0, 3, false}
};

typedef struct {
    FirstPluck lead, prior;
    unsigned lead_count, cursor, count, missed;
    double hz[2];
    PhaseVote votes[PHASE_HISTORY][LINK_TERMS];
    PhaseVote early_side[PHASE_HISTORY];
    unsigned side_count;
    bool third_voice;
} LinkTrack;

typedef struct {
    double real[3], imaginary[3], hz[2];
    double second;
    double amplitude;
    int midi;
} Sideband;

typedef struct {
    uint64_t last_age, verified_age;
    uint8_t product;
    Sideband history[PHASE_HISTORY];
    unsigned count, cursor;
} SideTrack;

enum { UPPER_WINDOWS = 6, UPPER_PARTIALS = 5 };
typedef struct {
    double lower[UPPER_WINDOWS], upper[UPPER_WINDOWS];
    PhaseVote votes[UPPER_WINDOWS][UPPER_PARTIALS];
    unsigned count, cursor;
} UpperStack;

struct BendPair {
    UpperStack upper_stack;
    uint64_t quick_end;
    double quick_low[2], quick_last[2];
    FFTSetup fft;
    float real[FFT_SIZE], imaginary[FFT_SIZE], hann[MAX_WINDOW];
    float long_hann[2 * MAX_WINDOW];
    double power[FFT_SIZE / 2];
    double scale, bin_hz;
    unsigned rate, window, hop;
    int bases[2];
    double low[2], high[2];
    uint64_t floor, previous_end, onset_frame;
    int onset_id, consecutive;
    double previous_hz[2], rival_hz;
    int rival_count;
    Spectrum before, current;
    BendPairObservation proof;
    PhaseTrack phase_track, split_track;
    LinkTrack link;
    SideTrack motion;
    FirstPluck lead, prior;
    bool earlier_sounding;
    bool checked_bass;
    double weak_attack;
    bool checked_late_bass, early_rival;
    uint8_t product_check[128];
    double bass_coefficient[BASS_NOTES];
};

static double frequency(double midi) { return 440 * exp2((midi - 69) / 12); }
static double pitch(double hz) { return 69 + 12 * log2(hz / 440); }

BendPair *bend_pair_create(unsigned rate) {
    if (rate < 32000 || rate > 96000) return NULL;
    BendPair *detector = calloc(1, sizeof(*detector));
    if (!detector) return NULL;
    detector->fft = vDSP_create_fftsetup(FFT_LOG, kFFTRadix2);
    if (!detector->fft) {
        free(detector);
        return NULL;
    }
    detector->rate = rate;
    detector->window = (unsigned)round(.034 * rate);
    detector->hop = (unsigned)round(.008 * rate);
    detector->bin_hz = (double)rate / FFT_SIZE;
    for (int i = 0; i < BASS_NOTES; ++i)
        detector->bass_coefficient[i] = 2 * cos(2 * bend_pi * frequency(BASS_FIRST + i) / rate);
    double sum = 0;
    for (unsigned i = 0; i < detector->window; ++i) {
        detector->hann[i] = (float)(.5 - .5 * cos(2 * bend_pi * i / (detector->window - 1)));
        sum += detector->hann[i];
    }
    detector->scale = 2 / sum;
    for (unsigned i = 0; i < 2 * detector->window; ++i)
        detector->long_hann[i] = (float)(.5 - .5 * cos(2 * bend_pi * i / (2 * detector->window - 1)));
    return detector;
}

void bend_pair_destroy(BendPair *detector) {
    if (!detector) return;
    vDSP_destroy_fftsetup(detector->fft);
    free(detector);
}

static void clear_attack(BendPair *detector) {
    detector->link = (LinkTrack){0};
    detector->onset_id = 0;
    detector->previous_end = 0;
    detector->quick_end = 0;
    detector->consecutive = 0;
    detector->rival_count = 0;
    detector->before.count = 0;
    detector->before.harmonic_count = 0;
    detector->proof.end_frame = 0;
    detector->motion = (SideTrack){0};
    detector->upper_stack = (UpperStack){0};
    detector->phase_track = (PhaseTrack){0};
    detector->split_track = (PhaseTrack){0};
    detector->lead = detector->prior = (FirstPluck){0};
    detector->earlier_sounding = false;
    detector->checked_bass = false;
    detector->weak_attack = 0;
    detector->checked_late_bass = detector->early_rival = false;
    memset(detector->product_check, 0, sizeof(detector->product_check));
}

bool bend_pair_supports(int lower, int upper) {
    return (lower == 0 && upper == 0) ||
        (lower >= 60 && lower < upper && upper <= 84 && upper - lower >= 2 && upper - lower <= 8);
}

void bend_pair_target(BendPair *detector, int lower, int upper) {
    if (!detector) return;
    if (!bend_pair_supports(lower, upper)) {
        lower = upper = 0;
    }
    if (lower == detector->bases[0] && upper == detector->bases[1]) return;
    detector->bases[0] = lower;
    detector->bases[1] = upper;
    for (int i = 0; i < 2; ++i) {
        detector->low[i] = frequency(detector->bases[i] - .36);
        detector->high[i] = frequency(detector->bases[i] + 3.0);
    }
    clear_attack(detector);
}

void bend_pair_interrupt(BendPair *detector, uint64_t first_frame) {
    if (!detector) return;
    detector->floor = first_frame;
    clear_attack(detector);
}

static void window_spectrum(BendPair *detector, const float *ring, unsigned capacity,
                            uint64_t end, Spectrum *result, unsigned window, const float *hann, double scale) {
    unsigned index = (unsigned)((end - window) % capacity);
    for (unsigned i = 0; i < window; ++i) {
        detector->real[i] = ring[index] * hann[i];
        if (++index == capacity) index = 0;
    }
    memset(detector->real + window, 0, (FFT_SIZE - window) * sizeof(float));
    memset(detector->imaginary, 0, sizeof(detector->imaginary));
    DSPSplitComplex data = {detector->real, detector->imaginary};
    vDSP_fft_zip(detector->fft, &data, 1, FFT_LOG, FFT_FORWARD);
    int first = (int)ceil(54 / detector->bin_hz);
    int harmonic_last = (int)(5500 / detector->bin_hz);
    // High coupled products can share a fundamental with a real extra voice.
    // Keep its third partial in range so independent_partials can detect it.
    int last = (int)(6700 / detector->bin_hz);
    for (int k = first - 1; k <= last + 1; ++k) {
        double x = detector->real[k], y = detector->imaginary[k];
        detector->power[k] = x * x + y * y;
    }
    result->count = 0;
    result->harmonic_count = 0;
    double limit = .00028 / scale;
    for (int k = first; k <= last && result->count < MAX_PEAKS; ++k) {
        double peak = detector->power[k];
        if (peak < limit * limit || peak <= detector->power[k - 1] || peak < detector->power[k + 1]) continue;
        double left = log(fmax(detector->power[k - 1], 1e-20));
        double center = log(peak);
        double right = log(fmax(detector->power[k + 1], 1e-20));
        double offset = .5 * (left - right) / (left - 2 * center + right);
        result->peaks[result->count++] = (Peak){
            (k + offset) * detector->bin_hz,
            scale * exp(.5 * (center - .25 * (left - right) * offset)),
            k
        };
        if (k <= harmonic_last && result->harmonic_count < 256) ++result->harmonic_count;
    }
}

static void spectrum(BendPair *detector, const float *ring, unsigned capacity,
                     uint64_t end, Spectrum *result) {
    window_spectrum(detector, ring, capacity, end, result, detector->window, detector->hann, detector->scale);
}

static double peak_phase(const BendPair *detector, const Peak *peak) {
    int bin = peak->bin;
    return atan2(detector->imaginary[bin], detector->real[bin]) +
        bend_pi * bin * (detector->window - 1) / FFT_SIZE;
}

static int peak_near(const Spectrum *data, double hz, double radius) {
    int found = -1;
    for (unsigned i = 0; i < data->count; ++i) {
        const Peak *peak = &data->peaks[i];
        if (peak->hz > hz + radius) break;
        if (peak->hz >= hz - radius && (found < 0 || peak->amplitude > data->peaks[found].amplitude)) found = (int)i;
    }
    return found;
}

static double prior_amplitude(const BendPair *detector, double hz) {
    int previous = peak_near(&detector->before, hz, fmax(10, hz * .023));
    return previous >= 0 ? detector->before.peaks[previous].amplitude : 0;
}

static Voice measure_voice(const Spectrum *data, unsigned index) {
    const Peak *fundamental = &data->peaks[index];
    Voice voice = {.hz = fundamental->hz, .amplitude = fundamental->amplitude};
    voice.peaks[0] = (int)index;
    voice.count = 1;
    voice.support = voice.amplitude;
    for (int n = 2; n <= PARTIALS; ++n) {
        double hz = n * voice.hz;
        int k = peak_near(data, hz, fmax(9, hz * .012));
        if (k < 0 || data->peaks[k].amplitude < fmax(.0009, .07 * voice.amplitude)) continue;
        voice.peaks[voice.count++] = k;
        voice.support += data->peaks[k].amplitude / sqrt(n);
    }
    return voice;
}

static bool contains_peak(const Voice *voice, int peak) {
    for (int i = 0; i < voice->count; ++i) {
        if (voice->peaks[i] == peak) return true;
    }
    return false;
}

static bool separate(const Voice *first, const Voice *second) {
    if (second->hz - first->hz < 24 || contains_peak(first, second->peaks[0])) return false;
    int independent = second->count;
    for (int i = 1; i < second->count; ++i) {
        if (contains_peak(first, second->peaks[i])) --independent;
    }
    return independent >= 3;
}

// Measure the first attack before the second can contaminate its baseline.
// Both orders are possible. An old sustain cannot be the leading pluck.
static FirstPluck first_pluck(const BendPair *detector, bool distinct) {
    const Spectrum *data = &detector->current;
    int best[2] = {-1, -1};
    double levels[2] = {0};
    for (unsigned k = 0; k < data->count; ++k) {
        const Peak *peak = &data->peaks[k];
        if (peak->hz > detector->high[1]) break;
        for (int i = 0; i < 2; ++i) {
            // A single upper starting pitch can also be the limit of a
            // full bend on the lower string. Count it once in this
            // tentative first attack. Only a later, independent lower
            // attack and two rising roots may validate that hypothesis.
            if (distinct && i == 0 && peak->hz >= detector->low[1]) continue;
            if (peak->hz < detector->low[i] || peak->hz > detector->high[i] || peak->amplitude <= levels[i]) continue;
            best[i] = (int)k;
            levels[i] = peak->amplitude;
        }
    }
    const int i = levels[1] > levels[0];
    if (best[i] < 0 || levels[i] < fmax(.009, 2 * levels[1 - i])) return (FirstPluck){0};
    const Voice lead = measure_voice(data, (unsigned)best[i]);
    if (lead.count < 2 || lead.amplitude < 2 * prior_amplitude(detector, lead.hz)) return (FirstPluck){0};
    return (FirstPluck){detector->onset_id, i, lead.hz, lead.amplitude, levels[1 - i], 0};
}

// A provisional first pluck may already include an extra string. It would
// look like background if we tested growth only against the second pluck.
static bool lead_rival(const BendPair *detector) {
    const Spectrum *data = &detector->current;
    int i = peak_near(data, detector->lead.hz, detector->lead.hz * .03);
    if (i < 0) return true;
    const Voice lead = measure_voice(data, (unsigned)i);
    for (unsigned p = 0; p < data->count; ++p) {
        const Peak *peak = &data->peaks[p];
        if (peak->hz > 2700) break;
        if (contains_peak(&lead, (int)p) ||
            (peak->hz >= detector->low[0] && peak->hz <= detector->high[0]) ||
            (peak->hz >= detector->low[1] && peak->hz <= detector->high[1]) ||
            peak->amplitude < fmax(.003, .05 * lead.amplitude) ||
            peak->amplitude < 2 * prior_amplitude(detector, peak->hz)) continue;
        const Voice rival = measure_voice(data, p);
        for (int k = 1; k < rival.count; ++k) {
            if (!contains_peak(&lead, rival.peaks[k]) &&
                data->peaks[rival.peaks[k]].amplitude >= .14 * rival.amplitude) return true;
        }
    }
    return false;
}

static bool voices_for_bends(const BendPair *detector, Voice voices[2], bool phase_mode, bool split) {
    const Spectrum *data = &detector->current;
    const PhaseTrack *track = &detector->split_track;
    const FirstPluck *prior = &detector->prior;
    double best = 0;
    for (unsigned lo = 0; lo < data->count; ++lo) {
        const Peak *lower = &data->peaks[lo];
        if (lower->hz > detector->high[0]) break;
        if (lower->hz < detector->low[0] || lower->amplitude < .003 ||
            (!split && lower->amplitude < 2 * prior_amplitude(detector, lower->hz))) continue;
        Voice first = measure_voice(data, lo);
        if (!phase_mode && first.count < 3) continue;
        for (unsigned hi = lo + 1; hi < data->count; ++hi) {
            const Peak *upper = &data->peaks[hi];
            if (upper->hz > detector->high[1]) break;
            if (upper->hz < detector->low[1] || upper->amplitude < .003 ||
                (!split && upper->amplitude < 2 * prior_amplitude(detector, upper->hz))) continue;
            Voice second = measure_voice(data, hi);
            if (phase_mode) {
                if (split && !track->count) {
                    const Voice *early = prior->voice ? &second : &first;
                    const Voice *late = prior->voice ? &first : &second;
                    if (fabs(pitch(early->hz) - pitch(prior->hz)) > 1.0 ||
                        late->amplitude < 2 * prior->other_floor || late->count < 2) continue;
                }
                const double weakest = fmin(first.amplitude, second.amplitude);
                const double ratio = split && track->count >= 7 ? .125 : .19;
                if (second.hz - first.hz < 25 || weakest < fmax(.009, ratio * fmax(first.amplitude, second.amplitude))) continue;
                // Track the later pluck from its base during a slow bend.
                // Both strings still have to rise before publishing.
                if (!split && (pitch(first.hz) < detector->bases[0] + .12 ||
                               pitch(second.hz) < detector->bases[1] + .12)) continue;
            } else if (!separate(&first, &second) || fmin(first.support, second.support) < .12 * fmax(first.support, second.support)) {
                continue;
            }
            double score = phase_mode ? first.amplitude * second.amplitude : first.support * second.support;
            if (score <= best) continue;
            best = score;
            voices[0] = first;
            voices[1] = second;
        }
    }
    return best > 0;
}

static double extra_voice(const BendPair *detector, const Voice voices[2], const bool *covered) {
    const Spectrum *data = &detector->current;
    double weakest = fmin(voices[0].amplitude, voices[1].amplitude);
    double limit = fmax(.0016, .21 * weakest);
    double score = 0, hz = 0;
    for (unsigned i = 0; i < data->count; ++i) {
        const Peak *peak = &data->peaks[i];
        if (peak->hz > 2000) break;
        if (peak->amplitude < fmax(limit, 2 * prior_amplitude(detector, peak->hz)) ||
            contains_peak(&voices[0], (int)i) || contains_peak(&voices[1], (int)i)) continue;
        Voice rival = measure_voice(data, i);
        double evidence = 0;
        int independent = 0;
        for (int p = 1; p < rival.count; ++p) {
            int partial = rival.peaks[p];
            if ((covered && covered[partial]) || contains_peak(&voices[0], partial) || contains_peak(&voices[1], partial)) continue;
            ++independent;
            evidence = fmax(evidence, fmin(peak->amplitude, 3 * data->peaks[partial].amplitude));
        }
        // High spectral peaks often come from the bend's distorted partials.
        const bool explained_root = covered && covered[i];
        if ((peak->hz > 800 || explained_root) && independent < 2) continue;
        if (evidence < fmax(.0012, .18 * weakest) || evidence <= score) continue;
        score = evidence;
        hz = peak->hz;
    }
    return hz;
}

// Audit independent partials on the nominal string frequency as well as a
// nearby product. The measured product peak can be dominated by a louder
// nonlinear component and shift away from the distinct string's frequency.
static bool independent_partials(const BendPair *detector, const Voice voices[2],
                                 const bool *covered, int midi) {
    if (midi < 36 || midi > 96) return false;
    const Spectrum *data = &detector->current;
    const double weakest = fmin(voices[0].amplitude, voices[1].amplitude);
    const double need = midi < 90 ? fmax(.0018, .033 * weakest) : fmax(.00085, .011 * weakest);
    const double f0 = frequency(midi);
    int count = 0;
    int last = -1;
    for (int h = 2; h <= 6; ++h) {
        const double target = h * f0;
        const int p = peak_near(data, target, fmax(7, .008 * target));
        if (p < 0 || p == last || covered[p] ||
            contains_peak(&voices[0], p) || contains_peak(&voices[1], p)) continue;
        const Peak *peak = &data->peaks[p];
        if (peak->amplitude >= fmax(need, 2.1 * prior_amplitude(detector, peak->hz))) {
            if (++count >= 2) return true;
            last = p;
        }
    }
    return false;
}

// A projected mixed component need not be a standalone FFT maximum:
// nearby stronger peaks can hide it. Measure it at its measured phase path.
static void project_tone(const BendPair *detector, const float *ring, unsigned capacity,
                         uint64_t end, double hz, double *amplitude, double *phase) {
    double arg = 2 * bend_pi * hz / detector->rate;
    const double cosine = cos(arg), sine = sin(arg);
    double c = cos(arg * (detector->window - 1) / 2);
    double s = sin(arg * (detector->window - 1) / 2);
    double re = 0, im = 0;
    unsigned index = (unsigned)((end - detector->window) % capacity);
    for (unsigned j = 0; j < detector->window; ++j) {
        const double sample = ring[index] * detector->hann[j];
        re += sample * c;
        im += sample * s;
        const double nc = c * cosine + s * sine;
        s = s * cosine - c * sine;
        c = nc;
        if (++index == capacity) index = 0;
    }
    *amplitude = detector->scale * hypot(re, im);
    *phase = atan2(im, re);
}

// A third string can share a strong difference tone's fundamental. Its
// higher partials survive at the actual string frequency. A longer direct
// projection resolves them even when 34-ms FFT peaks merge.
static double narrow_projection(const BendPair *detector, const float *ring, unsigned capacity,
                                uint64_t end, unsigned window, double hz, double *phase) {
    const double arg = 2 * bend_pi * hz / detector->rate;
    const double c1 = cos(arg), s1 = sin(arg);
    const double aw = 2 * bend_pi / (window - 1);
    const double cw = cos(aw), sw = sin(aw);
    double real = 0, imaginary = 0;
    double c = 1, s = 0, w = 1, z = 0;
    unsigned index = (unsigned)((end - window) % capacity);
    for (unsigned i = 0; i < window; ++i) {
        const double sample = ring[index] * (.5 - .5 * w);
        real += sample * c;
        imaginary += sample * s;
        const double dc = c * c1 - s * s1;
        s = s * c1 + c * s1;
        c = dc;
        const double dw = w * cw - z * sw;
        z = z * cw + w * sw;
        w = dw;
        if (++index == capacity) index = 0;
    }
    if (phase) *phase = atan2(-imaginary, real);
    return 4 * hypot(real, imaginary) / (window - 1);
}

static double narrow_amplitude(const BendPair *detector, const float *ring, unsigned capacity,
                               uint64_t end, unsigned window, double hz) {
    return narrow_projection(detector, ring, capacity, end, window, hz, NULL);
}

// Estimate each partial's implied fundamental from the phase advance
// between two overlapping Hann windows. A true low note's upper
// partials should agree even while it is being bent.
static double partial_root(const BendPair *detector, const float *ring, unsigned capacity,
                           uint64_t end, unsigned window, double hz, int order) {
    const unsigned shift = detector->hop * 2;
    if (window + shift > capacity || end < detector->onset_frame + window + shift) return 0;
    const double turn = 2 * bend_pi * shift / detector->rate;
    double now, past;
    if (narrow_projection(detector, ring, capacity, end, window, hz * order, &now) < .001 ||
        narrow_projection(detector, ring, capacity, end - shift, window, hz * order, &past) < .001) return 0;
    return hz + remainder(now - past - turn * hz * order, 2 * bend_pi) / (turn * order);
}

static bool divergent_partials(const BendPair *detector, const float *ring, unsigned capacity,
                               uint64_t end, unsigned window, double hz) {
    const double root = partial_root(detector, ring, capacity, end, window, hz, 1);
    const double third = partial_root(detector, ring, capacity, end, window, hz, 3);
    const double fourth = partial_root(detector, ring, capacity, end, window, hz, 4);
    return root > 0 && third > 0 && fourth > 0 && fabs(third - fourth) > .02 * hz &&
        fabs(third - root) > .04 * hz && fabs(fourth - root) > .04 * hz;
}

static bool independent_low_partial(const BendPair *detector, const float *ring, unsigned capacity,
                                    uint64_t end, const Voice voices[2], int midi, bool *divergent) {
    if (midi < 36 || midi > 51) return false;
    const unsigned window = 2 * detector->window;
    if (end < detector->onset_frame + window || window > capacity) return false;
    const double f0 = frequency(midi);
    const double weakest = fmin(voices[0].amplitude, voices[1].amplitude);
    const double need = fmax(.0021, .019 * weakest);
    const unsigned lookback = detector->hop * 2;
    bool current_diverges = false;
    for (unsigned at = 0; at <= lookback; at += lookback) {
        if (window + at > capacity || end - at < detector->onset_frame + window) break;
        int count = 0;
        for (int n = 3; n <= 4; ++n) {
            const double hz = n * f0;
            if (narrow_amplitude(detector, ring, capacity, end - at, window, hz) < fmax(need, 2 * prior_amplitude(detector, hz)))
                continue;
            if (++count < 2) continue;
            // The current phase advance also measured the preceding
            // interval. An earlier comparison is only possible if the
            // third window belongs to this onset and is still available.
            if (window + at + lookback > capacity || end - at < detector->onset_frame + window + lookback)
                return !current_diverges;
            if (!divergent || !divergent_partials(detector, ring, capacity, end - at, window, f0)) return true;
            *divergent = true;
            current_diverges = true;
        }
    }
    return false;
}

// A new attack can still be in the taper of the trailing 68 ms window.
// Listen to its last 17 ms separately for renewed energy at the beat,
// its subharmonic or nearby partials. Only the optional early path uses this.
static bool quiet_tail(const BendPair *detector, const float *ring, unsigned capacity,
                       uint64_t end, double delta) {
    const unsigned n = detector->window / 2;
    if (narrow_amplitude(detector, ring, capacity, end, n, delta) >=
        narrow_amplitude(detector, ring, capacity, end, 2 * detector->window, delta)) return false;
    for (int j = 1; j <= 6; ++j) {
        if (j == 2) continue;
        if (narrow_amplitude(detector, ring, capacity, end, n, j * .5 * delta) >= .006) return false;
    }
    return true;
}

// Only a decaying beat within half a bin can qualify. A third partial
// tracking the fundamental to within 1/16 cycle keeps the bass veto.
static bool fading_sideband(const BendPair *detector, const float *ring, unsigned capacity,
                             uint64_t end, unsigned window, double hz) {
    const PhaseTrack *track = &detector->split_track;
    const double delta = track->previous_hz[1] - track->previous_hz[0];
    if (fabs(hz - delta) > .5 * detector->rate / window) return false;
    const unsigned shift = 2 * detector->hop;
    if (capacity < window + shift || end - detector->onset_frame < window + shift) return false;
    const double last = narrow_amplitude(detector, ring, capacity, end, window, hz);
    const double before = narrow_amplitude(detector, ring, capacity, end - shift, window, hz);
    if (last >= .85 * before) return false;
    const double one = partial_root(detector, ring, capacity, end, window, hz, 1);
    const double three = partial_root(detector, ring, capacity, end, window, hz, 3);
    if (one <= 0 || three <= 0 || fabs(one - delta) > .5 * detector->rate / window) return false;
    const double phase_slip = fabs(three - one) * 3 * shift / detector->rate;
    return phase_slip > 1.0 / 16;
}

// Share each 68 ms window across low-note projections.
// Each Goertzel lane has its own real resonator.
static bool split_bass(const BendPair *detector, const float *ring, unsigned capacity,
                       uint64_t end, unsigned window, double limit, PhaseTrack *track, bool fading) {
    const double angle = 2 * bend_pi / (window - 1);
    const double cw = cos(angle), sw = sin(angle);
    double w = 1, z = 0;
    double q1[BASS_NOTES] = {0}, q2[BASS_NOTES] = {0};
    unsigned index = (unsigned)((end - window) % capacity);
    for (unsigned j = 0; j < window; ++j) {
        const double x = ring[index] * (.5 - .5 * w);
        for (int i = 0; i < BASS_NOTES; ++i) {
            double next = detector->bass_coefficient[i] * q1[i] + x - q2[i];
            q2[i] = q1[i];
            q1[i] = next;
        }
        const double next = w * cw - z * sw;
        z = z * cw + w * sw;
        w = next;
        if (++index == capacity) index = 0;
    }
    const double threshold = limit * (window - 1) / 4;
    const double below_beat = detector->split_track.previous_hz[1] - detector->split_track.previous_hz[0]
                            - 2.0 * detector->rate / window;
    for (int i = 0; i < detector->bases[0] - BASS_FIRST; ++i) {
        const double power = q1[i] * q1[i] + q2[i] * q2[i] - detector->bass_coefficient[i] * q1[i] * q2[i];
        // A low pluck can share the beat while a separate transient is
        // emerging below its main lobe. Defer even before harmonics settle.
        if (fading && power >= .09 * threshold * threshold && frequency(BASS_FIRST + i) < below_beat) return true;
        if (power < threshold * threshold) continue;
        const double hz = frequency(BASS_FIRST + i);
        if (narrow_amplitude(detector, ring, capacity, end, window, 2 * hz) >= .30 * limit &&
            narrow_amplitude(detector, ring, capacity, end, window, 3 * hz) >= .15 * limit) {
            if (fading && fading_sideband(detector, ring, capacity, end, window, hz)) continue;
            if (!track || !track->difference) return true;
            // The 68 ms window cannot resolve adjacent bins around the
            // coherent difference and its octave. Any other root is a veto.
            const double delta = frequency(track->difference);
            const double radius = (double)detector->rate / window;
            if (fabs(hz - delta) > radius && fabs(hz - 2 * delta) > radius) return true;
            track->restricted = true;
        }
    }
    return false;
}

// Inspect a fixed interval after the second attack, once per pair. A
// moving peak can cross a stationary note without resolving it in 34 ms.
// The close of this interval precedes the complete native pitch packet.
static bool split_rival(BendPair *detector, const float *ring, unsigned capacity,
                        uint64_t end, const unsigned *labels, const unsigned *locked) {
    const unsigned window = 2 * detector->window;
    const uint64_t until = detector->onset_frame + detector->window + window;
    if (end < until || end - until + window > capacity) return true;
    const double limit = fmax(.003, .025 * detector->prior.amplitude);
    if (!detector->checked_bass) {
        if (split_bass(detector, ring, capacity, until, window, limit, &detector->split_track, false)) return true;
        detector->checked_bass = true;
    }
    for (int midi = detector->bases[1] + 12; midi < 128; ++midi) {
        if (labels[midi] < 2) continue;
        if (detector->product_check[midi] == UNCHECKED) {
            const double hz = frequency(midi);
            if (3 * hz >= .5 * detector->rate ||
                (narrow_amplitude(detector, ring, capacity, until, window, 2 * hz) >= .00085 &&
                 narrow_amplitude(detector, ring, capacity, until, window, 3 * hz) >= .00085)) return true;
            detector->product_check[midi] = narrow_amplitude(detector, ring, capacity, until, window, hz) >= limit
                ? FIXED_TONE : CLEAR_BAND;
        }
        // With a fading difference the game separately checks every high
        // attack for growth and independent partials in the complete packet.
        // A product can itself remain stationary at the written pitch.
        // With tight phase locking, require separate partials for a rival.
        if (detector->product_check[midi] == FIXED_TONE && locked[midi] < 2 &&
            !detector->split_track.restricted) return true;
    }
    return false;
}

static bool mixed_frequency(double hz, double low, double high, double radius) {
    for (int i = -5; i <= 5; ++i) {
        const int j = (int)round((hz - i * low) / high);
        if (abs(i) + abs(j) <= 5 && fabs(hz - i * low - j * high) <= radius) return true;
    }
    return false;
}

// An extra fundamental can hide under a moving voice or an octave.
// Look for two residual partials of the same root. Below the bent
// voices a separate fundamental can also corroborate its 2nd or 3rd.
static bool competing_partials(const BendPair *detector, double low, double high, double limit,
                                const float *ring, unsigned capacity, uint64_t end) {
    const Spectrum *data = &detector->current;
    const double resolution = (double)detector->rate / detector->window;
    const double floor_hz = .5 * detector->low[0];
    const Peak *residual[MAX_PEAKS];
    unsigned count = 0;
    for (unsigned k = 0; k < data->count; ++k) {
        const Peak *peak = &data->peaks[k];
        const double hz = peak->hz;
        if (hz < floor_hz || peak->amplitude < .75 * limit) continue;
        const double radius = fmax(.60 * resolution, .01 * hz);
        if (fabs(hz - round(hz / low) * low) <= radius || fabs(hz - round(hz / high) * high) <= radius ||
            mixed_frequency(hz, low, high, radius)) continue;
        // A strong independent peak in the playable register is enough
        // to withhold the low-frequency exception, even if its octave
        // merges with a product. Keep the main lobes of both voices.
        if (hz <= 2 * detector->high[1] && peak->amplitude >= 2 * limit &&
            fabs(hz - low) > 2.7 * resolution && fabs(hz - high) > 2.7 * resolution &&
            !mixed_frequency(hz, low, high, resolution)) return true;
        for (int n = 2; n <= PARTIALS; ++n) {
            const double root = hz / n;
            if (root < floor_hz || root > 2 * detector->high[1]) continue;
            for (unsigned i = 0; i < count; ++i) {
                const Peak *other = residual[i];
                const int m = (int)round(other->hz / root);
                if (m < 1 || m >= n || (m == 1 && (n > 3 || root >= detector->low[0]))) continue;
                if (fmin(peak->amplitude, other->amplitude) < limit &&
                    fmax(peak->amplitude, other->amplitude) < 2 * limit) continue;
                const double tolerance = fmax(.25 * resolution, .007 * other->hz);
                if (fabs(other->hz - m * root) > tolerance) continue;
                // Two high-order peaks can momentarily line up as a harmonic stack.
                // Keep the veto unless their phases disagree AND both low orders
                // are absent. This extra check only applies to a verified sideband.
                if (ring && m >= 3 &&
                    narrow_amplitude(detector, ring, capacity, end, detector->window, root) < .3 * limit &&
                    narrow_amplitude(detector, ring, capacity, end, detector->window, 2 * root) < .4 * limit) {
                    const double a = partial_root(detector, ring, capacity, end, detector->window, root, m);
                    const double b = partial_root(detector, ring, capacity, end, detector->window, root, n);
                    if (a > 0 && b > 0 && fabs(a - b) > .008 * root) continue;
                }
                return true;
            }
        }
        residual[count++] = peak;
    }
    return false;
}

// A second pluck one octave above a bent string can share its
// even partials. Recheck the measured 2:4:6 stack for a new attack
// behind the rising bend. A strong but decaying stack is not enough.
static bool rising_octave(const BendPair *detector, const Voice voices[2], const float *ring,
                          unsigned capacity, uint64_t end) {
    const Spectrum *data = &detector->current;
    const unsigned width = detector->window;
    const double resolution = (double)detector->rate / width;
    for (int i = 0; i < 2; ++i) {
        const int six = peak_near(data, 6 * voices[i].hz, 2 * resolution);
        if (six < 0 || data->peaks[six].amplitude < .0017) continue;
        const double hz = data->peaks[six].hz;
        const int four = peak_near(data, hz * 2 / 3, .75 * resolution);
        const int two = peak_near(data, hz / 3, .75 * resolution);
        if (two < 0 || four < 0 || data->peaks[two].amplitude < .009 || data->peaks[four].amplitude < .004)
            continue;
        if (end < detector->onset_frame + 3 * width || capacity < 3 * width) return true;
        const double old = narrow_amplitude(detector, ring, capacity, end - 2 * width, width, hz);
        if (data->peaks[six].amplitude > 1.5 * old) return true;
    }
    return false;
}

// Recheck for a new attack after the fixed bass interval. A strong
// off-model peak is sufficient to keep waiting for the final packet.
// Only the early decision uses this conservative test.
static bool isolated_split(const BendPair *detector, const Voice voices[2]) {
    const Spectrum *data = &detector->current;
    const double low = voices[0].hz, high = voices[1].hz;
    const double resolution = (double)detector->rate / detector->window;
    // A new string close to the first can hide under that fundamental.
    // Check for renewed energy at the ringing string's second partial.
    const int second = peak_near(data, 2 * voices[detector->prior.voice].hz, resolution);
    const int prior = peak_near(&detector->before, 2 * detector->prior.hz, resolution);
    if (prior >= 0 && second >= 0 && data->peaks[second].amplitude >
        fmax(.006, 1.25 * detector->before.peaks[prior].amplitude)) return false;
    double residual = 0;
    for (unsigned k = 0; k < data->count; ++k) {
        const double hz = data->peaks[k].hz;
        const double amplitude = data->peaks[k].amplitude;
        if (fabs(hz - low) < 2.7 * resolution || fabs(hz - high) < 2.7 * resolution) continue;
        // Allow a Hann main lobe at either root and a narrow band at
        // combinations i*f_low + j*f_high of total order up to five.
        const double radius = fmax(.60 * resolution, .01 * hz);
        if (mixed_frequency(hz, low, high, radius) || contains_peak(&voices[0], k) || contains_peak(&voices[1], k)) continue;
        residual += amplitude * amplitude;
        if (residual > .008 * .008) return false;
    }
    return true;
}

// A new bass attack can enter the taper of the residual spectrum.
// Defer this revision if the octave suddenly dominates both its own
// preceding level and the low component it was meant to corroborate.
static bool octave_surge(const BendPair *detector, const float *ring, unsigned capacity,
                         uint64_t end, int octave) {
    const unsigned width = detector->window;
    const double hz = frequency(octave);
    const double recent = narrow_amplitude(detector, ring, capacity, end, width / 2, hz);
    return recent >= .006 &&
        recent > 2 * narrow_amplitude(detector, ring, capacity, end, width / 2, hz / 2) &&
        recent > 2 * narrow_amplitude(detector, ring, capacity, end, width, hz);
}

// The difference component of two bent strings can
// land on an open string. Check two successive 68 ms windows for decay
// at that pitch and for a separate third partial at the string frequency.
static int fading_difference(const BendPair *detector, PhaseTrack *track,
                             const float *ring, unsigned capacity, uint64_t end) {
    const unsigned window = 2 * detector->window;
    const uint64_t start = detector->onset_frame;
    if (end < start + 2 * window || end - start > capacity) return 0;
    const int midi = track->difference;
    if (!midi || track->competing) return 0;
    const double hz = frequency(midi);
    if (!track->initial_difference) {
        const double level = narrow_amplitude(detector, ring, capacity, start + window, window, hz);
        if (level < .008 ||
            narrow_amplitude(detector, ring, capacity, start + window, window, 3 * hz) > .08 * level ||
            narrow_amplitude(detector, ring, capacity, start + window + detector->window, window, 3 * hz) > .08 * level) {
            track->competing = true;
            return 0;
        }
        track->initial_difference = level;
    }
    if (narrow_amplitude(detector, ring, capacity, end, window, hz) > .50 * track->initial_difference ||
        narrow_amplitude(detector, ring, capacity, end, window, 3 * hz) > .08 * track->initial_difference) return 0;
    return midi;
}

// Use the observed low ridge, not a rounded or score-derived pitch,
// as the reference for its second partial. A drifting ridge may cross
// several semitone labels within the same attack.
static int locked_octave(const PhaseTrack *track, const unsigned labels[128], unsigned octaves[128]) {
    double real = 0, imaginary = 0;
    unsigned votes = 0;
    int strongest = 0;
    for (unsigned i = 0; i < track->count; ++i) {
        const PhaseVote v = track->octave[i];
        if (v.midi < 48 || v.midi > 63) continue;
        real += v.real;
        imaginary += v.imaginary;
        ++votes;
        if (++octaves[v.midi] > octaves[strongest]) strongest = v.midi;
    }
    if (votes < 6 || real * real + imaginary * imaginary < .91 * .91 * votes * votes ||
        octaves[strongest] < 2 || labels[strongest - 12] < 2) return 0;
    return strongest;
}

static bool phase_pair(BendPair *detector, const float *ring, unsigned capacity,
                       uint64_t end, uint64_t age, bool split, BendPairObservation *out) {
    Voice voices[2];
    PhaseTrack *track = split ? &detector->split_track : &detector->phase_track;
    if (track->independent_rival) return false;
    if (split && !track->count && age > detector->window + 2 * detector->hop) return false;
    if (!voices_for_bends(detector, voices, true, split)) {
        track->count = track->cursor = 0;
        track->difference = 0;
        track->initial_difference = 0;
        return false;
    }
    double p0 = pitch(voices[0].hz), p1 = pitch(voices[1].hz);
    if (track->count && (fabs(p0 - pitch(track->previous_hz[0])) > .47 ||
                         fabs(p1 - pitch(track->previous_hz[1])) > .47)) {
        track->count = track->cursor = 0;
        track->difference = 0;
        track->initial_difference = 0;
        if (split) return false;
    }
    track->previous_hz[0] = voices[0].hz;
    track->previous_hz[1] = voices[1].hz;
    const Spectrum *data = &detector->current;
    const Peak *lo = &data->peaks[voices[0].peaks[0]];
    const Peak *hi = &data->peaks[voices[1].peaks[0]];
    const double limit = fmax(.006, .025 * fmin(lo->amplitude, hi->amplitude));
    if (!track->competing && competing_partials(detector, lo->hz, hi->hz, limit, NULL, 0, 0)) track->competing = true;
    const double lower_phase = peak_phase(detector, lo), upper_phase = peak_phase(detector, hi);
    int local[PRODUCT_COUNT];
    for (int i = 0; i < PRODUCT_COUNT; ++i) {
        PhaseVote *row = &track->votes[track->cursor][i];
        *row = (PhaseVote){0};
        const PhaseProduct term = products[i];
        const double expected = term.lower * lo->hz + term.upper * hi->hz;
        local[i] = -1;
        if (expected <= 54 || expected > 5480) continue;
        const int idx = peak_near(data, expected, fmax(8, .010 * expected));
        if (i == CUBIC_DIFFERENCE) {
            double amplitude, phase;
            project_tone(detector, ring, capacity, end, expected, &amplitude, &phase);
            if (amplitude < limit) continue;
            const double offset = phase - term.lower * lower_phase - term.upper * upper_phase;
            *row = (PhaseVote){cos(offset), sin(offset), (int)round(pitch(expected))};
            local[i] = idx;
            continue;
        }
        if (idx < 0 || data->peaks[idx].amplitude < limit) continue;
        const Peak *found = &data->peaks[idx];
        const double offset = peak_phase(detector, found) - term.lower * lower_phase - term.upper * upper_phase;
        *row = (PhaseVote){cos(offset), sin(offset), (int)round(pitch(found->hz))};
        local[i] = idx;
    }
    PhaseVote *octave = &track->octave[track->cursor];
    *octave = (PhaseVote){0};
    int doubled = -1;
    if (!split && local[DIFFERENCE] >= 0) {
        const Peak *ridge = &data->peaks[local[DIFFERENCE]];
        const int n = peak_near(data, 2 * ridge->hz, 14.);
        if (n >= 0 && data->peaks[n].amplitude >= .002) {
            const double relative = peak_phase(detector, &data->peaks[n]) - 2 * peak_phase(detector, ridge);
            *octave = (PhaseVote){cos(relative), sin(relative), (int)round(pitch(data->peaks[n].hz))};
            doubled = n;
        }
    }
    track->cursor = (track->cursor + 1) % PHASE_HISTORY;
    if (track->count < PHASE_HISTORY) ++track->count;
    if (age < (uint64_t)(.080 * detector->rate) || track->count < 7) return false;

    bool strong[PRODUCT_COUNT], coherent[PRODUCT_COUNT], tight[PRODUCT_COUNT];
    for (int i = 0; i < PRODUCT_COUNT; ++i) {
        double real = 0, imaginary = 0;
        unsigned count = 0;
        for (unsigned t = 0; t < track->count; ++t) {
            const PhaseVote v = track->votes[t][i];
            if (v.midi < 1) continue;
            real += v.real;
            imaginary += v.imaginary;
            ++count;
        }
        const double threshold = i == DIFFERENCE ? .91 : .79;
        const double length2 = real * real + imaginary * imaginary;
        coherent[i] = count >= 6 && length2 >= threshold * threshold * count * count;
        strong[i] = count >= 6 && length2 >= .93 * .93 * count * count;
        // Circular standard deviation below about 0.1 radian.
        tight[i] = count >= 6 && length2 >= .995 * .995 * count * count;
    }
    bool harmonic_reference = false;
    for (int i = UPPER_SECOND; i < PRODUCT_COUNT; ++i) harmonic_reference |= coherent[i];
    // A fading string can lose the low difference ridge. For separate
    // plucks require a fourth-order sum and two other phase references
    // in its place. Neither route can omit either of the two cubic sums.
    const bool references = coherent[DIFFERENCE] || (split && coherent[CUBIC_DIFFERENCE] &&
        ((coherent[QUARTIC_SUM_LOW] && coherent[LOWER_SECOND]) ||
         (coherent[QUARTIC_SUM_HIGH] && coherent[UPPER_SECOND])));
    if (!references || !coherent[CUBIC_SUM_HIGH] || !coherent[CUBIC_SUM_LOW] || !harmonic_reference)
        return false;
    // After the two cubic sums are established, a more recent direct
    // projection can track the weaker difference product as the strings move.
    if (!coherent[CUBIC_DIFFERENCE]) {
        double real = 0, imaginary = 0;
        unsigned count = 0;
        for (unsigned t = 0; t < 4; ++t) {
            const unsigned slot = (track->cursor + PHASE_HISTORY - 1 - t) % PHASE_HISTORY;
            const PhaseVote v = track->votes[slot][CUBIC_DIFFERENCE];
            if (v.midi < 1) continue;
            real += v.real;
            imaginary += v.imaginary;
            ++count;
        }
        coherent[CUBIC_DIFFERENCE] = count == 4 && real * real + imaginary * imaginary >= .93 * .93 * count * count;
    }
    if (!track->difference && coherent[DIFFERENCE] && (!split || age <= 4 * detector->window) &&
        (!split || (coherent[DOUBLE_DIFFERENCE] && coherent[DOUBLE_SUM] &&
                    coherent[LOWER_SECOND] && coherent[UPPER_SECOND]))) {
        // Select only a repeatedly measured low ridge, never its
        // theoretical MIDI value or a low harmonic of the written pair.
        int counts[16] = {0}, best = 3;
        for (unsigned t = 0; t < track->count; ++t) {
            int m = track->votes[t][DIFFERENCE].midi - BASS_FIRST;
            if (m < 0 || m >= 16 || ++counts[m] <= best) continue;
            best = counts[m];
            track->difference = m + BASS_FIRST;
        }
    }
    bool covered[MAX_PEAKS] = {false};
    unsigned labels[128] = {0};
    unsigned locked[128] = {0};
    for (int i = 0; i < PRODUCT_COUNT; ++i) {
        if (!products[i].mixed || !coherent[i]) continue;
        if (local[i] >= 0) covered[local[i]] = true;
        if (split && i != CUBIC_SUM_HIGH && i != CUBIC_SUM_LOW && i != QUARTIC_SUM_LOW && i != QUARTIC_SUM_HIGH)
            continue;
        for (unsigned t = 0; t < track->count; ++t) {
            unsigned midi = (unsigned)track->votes[t][i].midi;
            if (midi > 0 && midi < 128) {
                ++labels[midi];
                if (tight[i]) ++locked[midi];
            }
        }
    }
    double rival = extra_voice(detector, voices, covered);
    if (track->rival_count < 2) {
        track->rival_count = rival <= 0 ? 0 :
            (track->rival_count && fabs(pitch(rival) - pitch(track->rival_hz)) < .40 ? track->rival_count + 1 : 1);
        track->rival_hz = rival;
    }
    if (track->rival_count > 0) return false;
    if (p0 < detector->bases[0] + .18 || p1 < detector->bases[1] + .18) return false;
    if (split) {
        if (age < 3 * detector->window) return false;
        if (split_rival(detector, ring, capacity, end, labels, locked)) {
            track->independent_rival = true;
            return false;
        }
    }
    out->pitches[0] = p0;
    out->pitches[1] = p1;
    unsigned octaves[128] = {0};
    int octave_midi = 0;
    if (!split && !detector->earlier_sounding && !detector->link.prior.onset_id &&
        detector->onset_frame >= detector->floor + detector->window && age + detector->window <= capacity &&
        strong[DIFFERENCE] && strong[CUBIC_SUM_LOW] && strong[CUBIC_SUM_HIGH] &&
        coherent[LOWER_SECOND] && coherent[UPPER_SECOND]) {
        octave_midi = locked_octave(track, labels, octaves);
    }
    const bool joint = octave_midi != 0;
    const bool check_octave = joint && doubled >= 0 && !covered[doubled];
    for (int midi = 1; midi < 128 && out->explained_count < BEND_PAIR_EXPLAINED_LIMIT; ++midi) {
        if (labels[midi] < 2) continue;
        const bool beat = joint && midi >= 36 && midi <= 51 &&
            fabs(frequency(midi) - (hi->hz - lo->hz)) <= .5 * detector->rate / detector->window;
        bool rival = independent_partials(detector, voices, covered, midi);
        // Only recheck a veto from the original detector. A measured
        // octave of the low beat cannot count as a second independent
        // harmonic if its phase has been locked to that beat.
        if (rival && check_octave && beat) {
            covered[doubled] = true;
            rival = independent_partials(detector, voices, covered, midi);
            covered[doubled] = false;
            if (!rival) track->divergent = true;
        }
        if (rival || independent_low_partial(detector, ring, capacity, end, voices, midi,
                                             beat ? &track->divergent : NULL)) {
            // A separately measured string remains part of this attack as it fades.
            track->independent_rival = true;
            return false;
        }
        out->explained_midis[out->explained_count++] = midi;
    }
    if (track->divergent) {
        // Keep two full 68 ms intervals. A late third note may still
        // sit in the taper of the residual check on the preceding hop.
        if (!joint || age < 4 * detector->window || out->explained_count >= BEND_PAIR_EXPLAINED_LIMIT ||
            octave_surge(detector, ring, capacity, end, octave_midi) ||
            rising_octave(detector, voices, ring, capacity, end)) return false;
        for (int midi = 48; midi <= 63; ++midi) {
            if (!octaves[midi] || labels[midi] >= 2 || labels[midi - 12] < 2) continue;
            if (out->explained_count >= BEND_PAIR_EXPLAINED_LIMIT) return false;
            out->explained_midis[out->explained_count++] = midi;
        }
        out->paired_octave = (uint8_t)octave_midi;
    }
    if (track->restricted || (!split && !detector->earlier_sounding &&
                              track->difference && labels[track->difference] >= 2)) {
        const int low = fading_difference(detector, track, ring, capacity, end);
        if (track->restricted) {
            if (!low || !coherent[DOUBLE_SUM] || !coherent[DOUBLE_DIFFERENCE] ||
                independent_partials(detector, voices, covered, low) ||
                independent_low_partial(detector, ring, capacity, end, voices, low, NULL)) return false;
            // In the restricted path this sum can explain an active
            // spectral peak but must never erase an independent attack.
            uint8_t votes[128] = {0};
            for (unsigned t = 0; t < track->count; ++t) {
                int m = track->votes[t][DOUBLE_SUM].midi;
                if (m <= 0 || m >= 128 || labels[m] >= 2 || ++votes[m] != 2) continue;
                if (out->explained_count < BEND_PAIR_EXPLAINED_LIMIT) out->explained_midis[out->explained_count++] = m;
            }
            if (out->explained_count == BEND_PAIR_EXPLAINED_LIMIT) return false;
            out->explained_midis[out->explained_count++] = low;
        }
        out->difference_midi = low;
    }
    // After the fixed bass interval, require another half-window and
    // corroborating products before advancing the decision by one hop.
    // Failure here must leave the ordinary four-window test unchanged.
    if (split && !track->restricted && age >= 3 * detector->window + detector->window / 2 &&
        age < 4 * detector->window && out->explained_count &&
        coherent[CUBIC_DIFFERENCE] && coherent[LOWER_SECOND] &&
        coherent[CUBIC_SUM_HIGH] && coherent[CUBIC_SUM_LOW] &&
        (coherent[QUARTIC_SUM_LOW] || coherent[QUARTIC_SUM_HIGH]) &&
        isolated_split(detector, voices) &&
        !rising_octave(detector, voices, ring, capacity, end) &&
        quiet_tail(detector, ring, capacity, end, hi->hz - lo->hz) &&
        !split_bass(detector, ring, capacity, end, 2 * detector->window, .006, NULL, true)) {
        out->isolated_split = true;
    }
    if (split && !track->restricted && out->explained_count && !detector->early_rival &&
        age >= 4 * detector->window && age < 5 * detector->window) {
        // A late attack can hide in the taper of the first bass check.
        // A transient rival must not disappear into the ringing strings
        // and enable an early decision on the next analysis hop.
        if (!isolated_split(detector, voices) ||
            (!detector->checked_late_bass && split_bass(detector, ring, capacity, end, 2 * detector->window, .006, NULL, false))) {
            detector->early_rival = true;
        } else {
            detector->checked_late_bass = true;
            out->isolated_split = true;
        }
    }
    return out->explained_count > 0;
}

// The coupled product does not explain a second low attack or an
// off-axis peak between the first two partials of either voice.
static bool sideband_rival(const BendPair *detector, const float *ring, unsigned capacity,
                           const BendPairObservation *proof) {
    const double low = frequency(proof->pitches[0]), high = frequency(proof->pitches[1]);
    const Spectrum *s = &detector->current;
    const double resolution = (double)detector->rate / detector->window;
    const int a = peak_near(s, low, .5 * resolution), b = peak_near(s, high, .5 * resolution);
    if (a < 0) return true;
    const double level = fmin(s->peaks[a].amplitude, b >= 0 ? s->peaks[b].amplitude :
        narrow_amplitude(detector, ring, capacity, proof->end_frame, detector->window, high));
    if (competing_partials(detector, low, high, fmax(.009, .5 * level),
                           ring, capacity, proof->end_frame)) return true;
    // A prominent octave can hide a second attack. Require a stable
    // phase relation to the lower root, even for an unlabelled octave.
    const int octave = peak_near(s, 2 * low, resolution);
    if (octave >= 0 && s->peaks[octave].amplitude > .32 * s->peaks[a].amplitude &&
        !proof->moving_octave) return true;
    // A third string can sit almost an octave above the upper bend.
    // Reject a prominent peak there if both its instantaneous frequency
    // and its phase advance diverge from the measured third partial.
    const int second = peak_near(s, 2 * high, resolution);
    const int third = peak_near(s, 3 * high, resolution);
    if (second >= 0 && third >= 0 && s->peaks[second].amplitude > .5 * level &&
        fabs(s->peaks[second].hz - 2 * s->peaks[third].hz / 3) > resolution / 6) {
        const double two = partial_root(detector, ring, capacity, proof->end_frame, detector->window, high, 2);
        const double three = partial_root(detector, ring, capacity, proof->end_frame, detector->window, high, 3);
        if (two <= 0 || three <= 0 || fabs(two - three) * 4 * detector->hop / detector->rate > 1.0 / 16)
            return true;
    }
    // A played high note may coincide with a moving second or third
    // partial. Check its own upper harmonics and an earlier window.
    const double floor = fmax(.003, .20 * level);
    for (unsigned i = 0; i < s->count; ++i) {
        const Peak *peak = &s->peaks[i];
        const double root = .5 * peak->hz;
        if (root < high + resolution || root > 3.5 * low || peak->amplitude < 2 * floor) continue;
        const int one = peak_near(s, root, .5 * resolution);
        const int three = peak_near(s, 3 * root, .20 * resolution);
        if (one < 0 || three < 0 || s->peaks[one].amplitude < 2 * floor || s->peaks[three].amplitude < floor)
            continue;
        const unsigned width = detector->window;
        const uint64_t before = proof->end_frame - width;
        const double previous = partial_root(detector, ring, capacity, before, width, root, 2);
        const double third_root = partial_root(detector, ring, capacity, proof->end_frame, width, root, 3);
        if (fabs(2 * (previous - root)) <= .125 * resolution && fabs(3 * (third_root - root)) <= .125 * resolution &&
            narrow_amplitude(detector, ring, capacity, before, width, 2 * root) >= 2 * floor &&
            narrow_amplitude(detector, ring, capacity, before, width, 3 * root) >= floor) return true;
    }
    const double limit = fmax(.006, .38 * level);
    double bass = 0;
    for (unsigned i = 0; i < s->count; ++i) {
        const Peak *peak = &s->peaks[i];
        const double hz = peak->hz;
        if (hz < 65) continue;
        if (hz > 2.5 * high) break;
        if (hz < .70 * low) bass = fmax(bass, peak->amplitude);
        if (hz < high + 2 * resolution || peak->amplitude < limit) continue;
        if (fabs(hz - 2 * high) < resolution || fabs(hz - 2 * low) < resolution ||
            fabs(hz - 3 * low) < 1.55 * resolution) continue;
        return true;
    }
    if (bass > fmax(.009, .70 * level)) return true;
    if (bass < .002) return false;
    for (int i = BASS_FIRST; i < detector->bases[0] - 7; i += 2) {
        const double recent = narrow_amplitude(detector, ring, capacity,
            proof->end_frame, detector->window / 2, frequency(i));
        if (recent > fmax(.006, 1.55 * bass)) return true;
    }
    return false;
}

// A nonlinear sideband can follow the measured fourth partial of the
// higher string even when its fundamental is biased by overlapping peaks.
// Cross-check both 4H-L and 3H+H-L in phase, using the measured partials.
static void observe_sideband(BendPair *detector, const Voice voices[2], uint64_t age, BendPairObservation *out) {
    SideTrack *track = &detector->motion;
    const Spectrum *s = &detector->current;
    const double lo = voices[0].hz, hi = voices[1].hz;
    const double resolution = (double)detector->rate / detector->window;
    const double level = fmin(voices[0].amplitude, voices[1].amplitude);
    // Bound the history even if the roots remain detectable but too
    // weak or too close to support a phase measurement for several hops.
    if (track->count) {
        const Sideband *last = &track->history[(track->cursor + PHASE_HISTORY - 1) % PHASE_HISTORY];
        if (age - track->last_age > 3 * detector->hop || fabs(pitch(lo) - pitch(last->hz[0])) > .55 ||
            fabs(pitch(hi) - pitch(last->hz[1])) > .55) *track = (SideTrack){0};
    }
    if (detector->prior.onset_id || detector->link.prior.onset_id || detector->earlier_sounding ||
        hi - lo < 2 * resolution || level < .009) return;
    track->last_age = age;
    Sideband *now = &track->history[track->cursor];
    *now = (Sideband){.hz = {lo, hi}};
    if (++track->cursor == PHASE_HISTORY) track->cursor = 0;
    if (track->count < PHASE_HISTORY) ++track->count;
    const int lower_second = peak_near(s, 2 * lo, .25 * resolution);
    if (lower_second >= 0 && s->peaks[lower_second].amplitude >= .006) {
        const double angle = peak_phase(detector, &s->peaks[lower_second]) -
            2 * peak_phase(detector, &s->peaks[voices[0].peaks[0]]);
        now->real[2] = cos(angle);
        now->imaginary[2] = sin(angle);
        now->second = s->peaks[lower_second].amplitude;
    }
    const int three = peak_near(s, 3 * hi, resolution);
    const int four = peak_near(s, 4 * hi, resolution);
    if (three >= 0 && four >= 0 && s->peaks[three].amplitude >= .003 && s->peaks[four].amplitude >= .003) {
        const double target = s->peaks[four].hz - lo;
        const int k = peak_near(s, target, .5 * resolution);
        if (k >= 0 && !contains_peak(&voices[0], k) && !contains_peak(&voices[1], k) &&
            s->peaks[k].amplitude >= .003 && fabs(s->peaks[three].hz + hi - lo - s->peaks[k].hz) < resolution) {
            const double lifted = peak_phase(detector, &s->peaks[k]) +
                                  peak_phase(detector, &s->peaks[voices[0].peaks[0]]);
            const double p[2] = {lifted - peak_phase(detector, &s->peaks[four]),
                lifted - peak_phase(detector, &s->peaks[three]) - peak_phase(detector, &s->peaks[voices[1].peaks[0]])};
            for (int j = 0; j < 2; ++j) {
                now->real[j] = cos(p[j]);
                now->imaginary[j] = sin(p[j]);
            }
            now->midi = (int)round(pitch(s->peaks[k].hz));
            now->amplitude = s->peaks[k].amplitude;
        }
    }
    // The two loud upper partials independently constrain a slightly
    // displaced local maximum. They cannot substitute for a root.
    double upper = hi;
    if (three >= 0 && four >= 0 && s->peaks[three].amplitude >= .5 * level &&
        s->peaks[four].amplitude >= .5 * level) {
        const double a = s->peaks[three].hz / 3;
        const double b = s->peaks[four].hz / 4;
        if (fabs(a - b) < .003 * hi && fabs(b - hi) < .25 * resolution)
            upper = (a + b) / 2;
    }
    if (age < 3 * detector->window || track->count < 6 ||
        pitch(lo) <= detector->bases[0] + .18 || pitch(upper) <= detector->bases[1] + .18) return;
    // The octave must follow the lower voice over five observations,
    // without a new increase relative to the first three.
    if (now->second > 0) {
        double x = 0, y = 0, previous = 0;
        for (unsigned i = 0; i < 5; ++i) {
            const Sideband *v = &track->history[(track->cursor + PHASE_HISTORY - 1 - i) % PHASE_HISTORY];
            x += v->real[2];
            y += v->imaginary[2];
            if (i >= 2) previous += v->second;
        }
        if (x * x + y * y > 4.88 * 4.88 && now->second <= 1.08 * (previous / 3))
            out->moving_octave = (uint8_t)round(pitch(s->peaks[lower_second].hz));
    }
    double re[2] = {0}, im[2] = {0}, peak = 0, early = lo;
    unsigned labels[128] = {0}, votes = 0;
    int midi = 0;
    for (unsigned i = 0; i < track->count; ++i) {
        const Sideband *v = &track->history[i];
        if (v->midi < 88 || v->midi >= 128) continue;
        if (++labels[v->midi] > labels[midi]) midi = v->midi;
        peak = fmax(peak, v->amplitude);
        early = fmin(early, v->hz[0]);
        ++votes;
        for (int j = 0; j < 2; ++j) {
            re[j] += v->real[j];
            im[j] += v->imaginary[j];
        }
    }
    if (votes < 5 || labels[midi] < 4 || now->amplitude >= .75 * peak || pitch(lo) - pitch(early) < .20) return;
    for (int j = 0; j < 2; ++j)
        if (re[j] * re[j] + im[j] * im[j] < .92 * .92 * votes * votes) return;
    track->verified_age = age;
    track->product = (uint8_t)midi;
    now->hz[1] = upper;
    out->moving_sideband = track->product;
    out->pitches[0] = pitch(lo);
    out->pitches[1] = pitch(upper);
}

// One local maximum may disappear between two loud moving peaks.
// Check that both fundamentals are still present in the raw window.
static void continuing_sideband(BendPair *detector, const float *ring, unsigned capacity,
                                uint64_t end, uint64_t age, BendPairObservation *out) {
    const SideTrack *track = &detector->motion;
    if (!track->count || !track->product || age <= track->verified_age ||
        age - track->verified_age > 3 * detector->hop || !detector->consecutive) return;
    const Sideband *last = &track->history[(track->cursor + PHASE_HISTORY - 1) % PHASE_HISTORY];
    const double resolution = (double)detector->rate / detector->window;
    const Spectrum *s = &detector->current;
    const int k = peak_near(s, last->hz[0], .5 * resolution);
    if (k < 0) return;
    Voice lower = measure_voice(s, k);
    if (lower.count < 3 || lower.amplitude < fmax(.009, 2 * prior_amplitude(detector, lower.hz))) return;
    double roots[3];
    for (int i = 0; i < 3; ++i) {
        const int order = i + 2;
        const int j = peak_near(s, order * last->hz[1], order * .35 * resolution);
        if (j < 0 || contains_peak(&lower, j) || s->peaks[j].amplitude < .009) return;
        roots[i] = s->peaks[j].hz / order;
    }
    const double upper = (roots[1] + roots[2]) * .5;
    const double hz = lower.hz;
    if (fabs(roots[1] - roots[2]) >= .003 * upper || fabs(upper - roots[0]) > .008 * upper ||
        upper - hz < 2 * resolution || pitch(hz) <= detector->bases[0] + .18 ||
        pitch(upper) <= detector->bases[1] + .18) return;
    double level = narrow_amplitude(detector, ring, capacity, end, detector->window, upper);
    if (level < fmax(.009, fmax(.15 * lower.amplitude, 2 * prior_amplitude(detector, upper)))) return;
    out->moving_sideband = track->product;
    out->pitches[0] = pitch(hz);
    out->pitches[1] = pitch(upper);
}

static bool harmonic_pair(BendPair *detector, uint64_t age, BendPairObservation *out,
                          const float *ring, unsigned capacity) {
    Voice voices[2];
    if (!voices_for_bends(detector, voices, false, false)) {
        continuing_sideband(detector, ring, capacity, out->end_frame, age, out);
        if (!detector->consecutive) detector->motion = (SideTrack){0};
        detector->consecutive = 0;
        return false;
    }
    double hz = extra_voice(detector, voices, NULL);
    if (detector->rival_count < 2) {
        detector->rival_count = hz <= 0 ? 0 :
            (detector->rival_count && fabs(pitch(hz) - pitch(detector->rival_hz)) < .40 ? detector->rival_count + 1 : 1);
        detector->rival_hz = hz;
    }
    double first = pitch(voices[0].hz), second = pitch(voices[1].hz);
    if (detector->consecutive && (fabs(first - pitch(detector->previous_hz[0])) > .52 ||
                                 fabs(second - pitch(detector->previous_hz[1])) > .52)) {
        detector->consecutive = 0;
    }
    detector->previous_hz[0] = voices[0].hz;
    detector->previous_hz[1] = voices[1].hz;
    ++detector->consecutive;
    observe_sideband(detector, voices, age, out);
    if (age < (uint64_t)(.080 * detector->rate) || detector->consecutive < 3 ||
        detector->rival_count || first <= detector->bases[0] + .18 || second <= detector->bases[1] + .18) return false;
    // A fresh, independent harmonic proof can outlive the retired sideband.
    if (!out->moving_sideband && detector->motion.product && age >= detector->motion.verified_age &&
        age - detector->motion.verified_age <= 2 * detector->window)
        out->moving_sideband = detector->motion.product;
    out->pitches[0] = first;
    out->pitches[1] = second;
    return true;
}

// A late onset estimate can put the second string into the nominal
// pre-attack window. Keep two independent observations of the first
// string and the other register's level, both ending before pluck two.
static void remember_lead(LinkTrack *track, FirstPluck next, uint64_t end) {
    if (track->lead_count == 2 || !next.onset_id || next.amplitude < 3 * next.other_floor) return;
    if (track->lead_count) {
        if (next.voice != track->lead.voice || fabs(pitch(next.hz) - pitch(track->lead.hz)) > .50) return;
        track->lead.other_floor = fmax(track->lead.other_floor, next.other_floor);
    } else {
        track->lead = next;
    }
    track->lead.delayed_end = end;
    ++track->lead_count;
}

// A strong stationary partial can temporarily merge with a moving one.
// One positive sum or harmonic can account for at most one resolved peak.
static double outside_ridge(const Spectrum *data, double low, double high, double level, double resolution) {
    const double limit = fmax(.007, .037 * level);
    const double span = high - low;
    for (int order = 2; order <= 4; ++order) {
        double prior[5] = {0};
        for (unsigned k = 0; k < data->count; ++k) {
            const Peak *peak = &data->peaks[k];
            const double hz = peak->hz;
            if (hz > order * high + span + resolution) break;
            if (hz < order * low - span - resolution || peak->amplitude < limit) continue;
            const int upper = (int)round((hz - order * low) / span);
            if (upper < 0 || upper > order) return peak->amplitude;
            if (prior[upper] && hz - prior[upper] >= 2 * resolution) return peak->amplitude;
            const double expected = (order - upper) * low + upper * high;
            if (fabs(hz - expected) > fmax(1.5 * resolution, .012 * hz)) return peak->amplitude;
            prior[upper] = hz;
        }
    }
    return 0;
}

// Inspect the intervals in which two strings may be temporarily
// unresolved. A visibly separate second harmonic before the second
// attack cannot have been generated by the later intermodulation.
static bool prior_partial(const BendPair *detector, const float *ring, unsigned capacity) {
    const FirstPluck *first = &detector->link.prior;
    const Spectrum *data = &detector->before;
    int k = peak_near(data, first->hz, .06 * first->hz);
    if (k < 0) return true;
    const Peak *lead = &data->peaks[k];
    const double second = 2 * lead->hz;
    const int other = 1 - first->voice;
    for (unsigned i = 0; i < data->count; ++i) {
        const Peak *peak = &data->peaks[i];
        if (fabs(peak->hz - second) <= 1.55 * detector->rate / detector->window) continue;
        if (peak->hz >= 2 * detector->low[other] && peak->hz <= 2 * detector->high[other]) {
            // A slightly late timestamp can already expose the second
            // bend. A second partial present a full hop earlier, with
            // its own fundamental, conflicts with an isolated lead.
            const uint64_t end = detector->onset_frame - detector->hop;
            if (peak->amplitude > .009 &&
                narrow_amplitude(detector, ring, capacity, end, detector->window, peak->hz) > .009 &&
                narrow_amplitude(detector, ring, capacity, end, detector->window, .5 * peak->hz) > .012)
                return true;
            continue;
        }
        if (peak->hz >= .89 * second && peak->hz <= 1.12 * second &&
            peak->amplitude > fmax(.012, .04 * lead->amplitude)) return true;
    }
    return false;
}

// A strong octave of one of the high sums is also consistent with
// another note in that register. Do not excuse the putative sum.
static bool ambiguous_sum(const Spectrum *data, double low, double high, double limit) {
    double octaves[] = {4 * low + 2 * high, 2 * low + 4 * high, 4 * (low + high)};
    for (int i = 0; i < 3; ++i) {
        int k = peak_near(data, octaves[i], .03 * octaves[i]);
        if (k >= 0 && data->peaks[k].amplitude > fmax(.009, 3 * limit)) return true;
    }
    return false;
}

static bool parallel_partials(const BendPair *detector, const float *ring, unsigned capacity,
                              uint64_t end, double low, double high, double resolution, double level) {
    const Spectrum *data = &detector->current;
    const unsigned width = 2 * detector->window;
    const double limit = fmax(.010, .10 * level);
    for (unsigned k = 0; k < data->count; ++k) {
        const Peak *peak = &data->peaks[k];
        // A real third root can put its second partial near the sum L+H.
        if (peak->hz > low + 2 * resolution && peak->hz < high - 2 * resolution && peak->amplitude >= limit) {
            int octave = peak_near(data, 2 * peak->hz, .7 * resolution);
            if (octave >= 0 && data->peaks[octave].amplitude >= limit) return true;
        }
        // Treat this peak as a possible fifth partial. Look for a
        // separate fourth, or for the same root in partials two and six.
        if (peak->amplitude < .002 || peak->hz < 4.5 * low || peak->hz > 5.5 * high) continue;
        const double root = peak->hz / 5;
        const double distance = fmin(fabs(root - low), fabs(root - high));

        int fourth = peak_near(data, 4 * root, .45 * resolution);
        int sixth = peak_near(data, 6 * root, .45 * resolution);
        if (5 * distance >= resolution && fourth >= 0 && data->peaks[fourth].amplitude >= .002 &&
            fmax(peak->amplitude, data->peaks[fourth].amplitude) > .0025) {
            double nearest = fabs(root - low) < fabs(root - high) ? low : high;
            int main = peak_near(data, 4 * nearest, resolution);
            if (main >= 0 && main != fourth && data->peaks[main].amplitude >= 2 * data->peaks[fourth].amplitude) return true;
        }
        if (sixth >= 0 && data->peaks[sixth].amplitude >= .0017 && peak->amplitude > .0025) {
            int second = peak_near(data, 2 * root, .6 * resolution);
            if (second >= 0 && data->peaks[second].amplitude > .009) {
                if (5 * distance >= resolution) return true;
                // Compare a second non-overlapping span at the same high frequencies.
                if (2 * width <= capacity && end >= detector->onset_frame + 2 * width &&
                    narrow_amplitude(detector, ring, capacity, end - width, width, 5 * root) >= .0025 &&
                    narrow_amplitude(detector, ring, capacity, end - width, width, 6 * root) >= .0017) return true;
            }
        }
    }
    return false;
}

// Reuse the FFT scratch only after all short-window decisions. In the
// 68 ms window a competing root may still be hidden under either bend,
// so check for two residual partials even without a distinct fundamental.
static bool clear_linked_spectrum(BendPair *detector, const float *ring, unsigned capacity,
                                  uint64_t end, double low, double high) {
    const unsigned width = 2 * detector->window;
    if (width > capacity) return false;
    Spectrum *data = &detector->current;
    window_spectrum(detector, ring, capacity, end, data, width, detector->long_hann, 4.0 / (width - 1));
    const double resolution = (double)detector->rate / width;
    const int lower = peak_near(data, low, 2 * resolution);
    const int upper = peak_near(data, high, 2 * resolution);
    if (lower < 0 || upper <= lower) return false;
    low = data->peaks[lower].hz;
    high = data->peaks[upper].hz;
    const double level = fmin(data->peaks[lower].amplitude, data->peaks[upper].amplitude);
    if (level < .009 || high - low < 2 * resolution) return false;
    if (detector->proof.paired_octave) {
        const Spectrum *baseline = &detector->before;
        for (unsigned i = 0; i < baseline->count; ++i) {
            const Peak *p = &baseline->peaks[i];
            if (p->hz < detector->low[0] || p->hz > detector->high[1] ||
                p->amplitude < .006) continue;
            const int j = peak_near(baseline, 2 * p->hz, 2 * resolution);
            if (j >= 0 && baseline->peaks[j].amplitude > .006) return false;
        }
    }
    const double outside = outside_ridge(data, low, high, level, resolution);
    if (outside > 0) {
        detector->link.third_voice = outside >= .012;
        return false;
    }

    const double limit = fmax(.002, .018 * level);
    if (ambiguous_sum(data, low, high, limit) || parallel_partials(detector, ring, capacity, end, low, high, resolution, level)) {
        detector->link.third_voice = true;
        return false;
    }
    const Peak *residual[MAX_PEAKS];
    unsigned count = 0;
    for (unsigned k = 0; k < data->count; ++k) {
        const Peak *peak = &data->peaks[k];
        const double hz = peak->hz;
        if (peak->amplitude < .8 * limit || fabs(hz - low) <= 3.8 * resolution ||
            fabs(hz - high) <= 3.8 * resolution) continue;
        const double radius = fmax(resolution, .012 * hz);
        const double product_radius = (detector->proof.paired_octave ? 1.0 : 1.6) * resolution;
        if (mixed_frequency(hz, low, high, fmax(product_radius, .007 * hz)) ||
            fabs(hz - round(hz / low) * low) <= radius ||
            fabs(hz - round(hz / high) * high) <= radius) continue;
        if (peak->amplitude >= 3 * limit && (hz < detector->low[0] - 2 * resolution ||
            (hz > high + 4 * resolution && hz < 2 * detector->high[1]))) {
            if (peak->amplitude >= .012) detector->link.third_voice = true;
            return false;
        }
        for (int n = 2; n <= PARTIALS; ++n) {
            const double root = hz / n;
            if (root < 60 || root > 2 * detector->high[1]) continue;
            for (unsigned i = 0; i < count; ++i) {
                const Peak *other = residual[i];
                const int m = (int)round(other->hz / root);
                if (m < 1 || m >= n || fmax(peak->amplitude, other->amplitude) < 2 * limit) continue;
                if (fabs(m * root - other->hz) <= fmax(.40 * resolution, .004 * other->hz)) return false;
            }
        }
        residual[count++] = peak;
    }
    return true;
}

// Samples are separated by one analysis hop. Only the most recent
// PHASE_HISTORY observations can establish a current phase relation.
static void advance_link(LinkTrack *track) {
    track->cursor = (track->cursor + 1) % PHASE_HISTORY;
    if (track->count < PHASE_HISTORY) ++track->count;
}

static bool linked_roots(const BendPair *detector, const Peak **roots) {
    const FirstPluck *first = &detector->link.prior;
    for (unsigned k = 0; k < detector->current.count; ++k) {
        const Peak *peak = &detector->current.peaks[k];
        if (peak->hz > detector->high[1]) break;
        // Assign an overlapping pitch bin to just one voice.
        int i = peak->hz >= detector->low[1];
        if (peak->hz < detector->low[i] || peak->hz > detector->high[i] || peak->amplitude < .009) continue;
        if (!roots[i] || peak->amplitude >= roots[i]->amplitude) roots[i] = peak;
    }
    if (!roots[0] || !roots[1] || roots[1]->hz - roots[0]->hz < 46) return false;
    const double a = roots[0]->amplitude, b = roots[1]->amplitude;
    return fmin(a, b) >= .17 * fmax(a, b) && roots[1 - first->voice]->amplitude >= 3 * first->other_floor &&
        fabs(pitch(roots[first->voice]->hz) - pitch(first->hz)) <= 1.65;
}

static PhaseVote phase_vote(const BendPair *detector, const Peak *peak, double predicted) {
    const double offset = peak_phase(detector, peak) - predicted;
    return (PhaseVote){cos(offset), sin(offset), (int)round(pitch(peak->hz))};
}

static void observe_link(BendPair *detector, uint64_t age, const Peak *lo, const Peak *hi) {
    LinkTrack *track = &detector->link;
    const Spectrum *data = &detector->current;
    const double a = peak_phase(detector, lo), b = peak_phase(detector, hi);
    // 2H-L sometimes fades before the final packet. Keep its early phase
    // only if the peak has no strong second harmonic of its own.
    if (age <= 3 * detector->window && track->side_count < PHASE_HISTORY) {
        const int j = peak_near(data, 2 * hi->hz - lo->hz, (double)detector->rate / detector->window);
        if (j >= 0 && data->peaks[j].amplitude >= .004) {
            const Peak *side = &data->peaks[j];
            const int second = peak_near(data, 2 * side->hz, 16);
            if (second < 0 || data->peaks[second].amplitude < .002)
                track->early_side[track->side_count++] = phase_vote(detector, side, 2 * b - a);
        }
    }

    const Peak *delta = NULL;
    PhaseVote *row = track->votes[track->cursor];
    for (int i = 0; i < LINK_TERMS; ++i) {
        row[i] = (PhaseVote){0};
        const PhaseProduct term = link_terms[i];
        double hz = term.lower * lo->hz + term.upper * hi->hz;
        double angle = term.lower * a + term.upper * b;
        if (i == LINK_OCTAVE) {
            if (!delta) continue;
            hz = 2 * delta->hz;
            angle = 2 * peak_phase(detector, delta);
        }
        const int j = peak_near(data, hz, fmax(i == LINK_DELTA ? 10 : 14, .01 * hz));
        if (j < 0) continue;
        const Peak *peak = &data->peaks[j];
        const bool weak = i == LINK_OCTAVE || i == LINK_HIGH_SIDE || i == LINK_LOW_SIDE;
        if (peak->amplitude < (weak ? .002 : .006)) continue;
        if (i == LINK_DELTA) delta = peak;
        row[i] = phase_vote(detector, peak, angle);
    }
    advance_link(track);
}

static bool linked_labels(const LinkTrack *track, BendPairObservation *out) {
    // The phase offset need not be zero. The magnitude of the mean
    // unit vector measures whether that offset stays consistent.
    unsigned labels[128] = {0};
    // The high third harmonic is only a reference for locked_sums.
    for (int i = 0; i < LINK_THIRD; ++i) {
        double real = 0, imaginary = 0;
        unsigned count = 0;
        for (unsigned t = 0; t < track->count; ++t) {
            const PhaseVote vote = track->votes[t][i];
            if (vote.midi <= 0) continue;
            real += vote.real;
            imaginary += vote.imaginary;
            ++count;
        }
        const double limit = i == LINK_DELTA ? .91 : i == LINK_OCTAVE ? .92 : i == LINK_HIGH_SIDE ? .86 : .79;
        if (count < 6 || real * real + imaginary * imaginary < limit * limit * count * count) {
            if (i == LINK_LOW_SIDE || i == LINK_HIGH_SIDE) continue;
            return false;
        }
        if (!link_terms[i].mixed) continue;
        for (unsigned t = 0; t < track->count; ++t) {
            const int midi = track->votes[t][i].midi;
            if (midi > 0 && midi < 128) ++labels[midi];
        }
    }
    if (track->side_count >= 5) {
        double real = 0, imaginary = 0;
        unsigned side[128] = {0};
        for (unsigned i = 0; i < track->side_count; ++i) {
            const PhaseVote vote = track->early_side[i];
            real += vote.real;
            imaginary += vote.imaginary;
            if (vote.midi > 0 && vote.midi < 128) ++side[vote.midi];
        }
        if (real * real + imaginary * imaginary >= .90 * .90 * track->side_count * track->side_count) {
            // The same frame may also be present in the rolling history.
            for (int midi = 1; midi < 128; ++midi)
                if (side[midi] > labels[midi]) labels[midi] = side[midi];
        }
    }
    for (int midi = 1; midi < 128; ++midi) {
        if (labels[midi] < 2) continue;
        if (out->linked_count == BEND_PAIR_EXPLAINED_LIMIT) return false;
        out->linked_midis[out->linked_count++] = midi;
    }
    return out->linked_count > 0;
}

// The high-partial fallback cannot explain a strong lower voice.
// Check below both fundamentals, including pitches below the residual
// search range. Do not exempt even an apparent difference frequency here.
static bool strong_lower_voice(const BendPair *detector, double root, double weak) {
    const double limit = root - 2 * (double)detector->rate / detector->window;
    for (unsigned i = 0; i < detector->current.count; ++i) {
        const Peak *p = &detector->current.peaks[i];
        if (p->hz >= limit) break;
        if (p->amplitude >= fmax(.008, .33 * weak)) return true;
    }
    return false;
}

// A fast bend smears its high harmonics across the long residual
// window. Use only the two moving cubic sums, and require both roots,
// their independent harmonics and the fourth-order sum to stay locked.
// This cannot explain a low note or a single stationary high peak.
static bool locked_sums(BendPair *detector, const Peak **roots, BendPairObservation *out) {
    const LinkTrack *track = &detector->link;
    if (track->count < 10) return false;
    const double weak = fmin(roots[0]->amplitude, roots[1]->amplitude);
    if (weak < .025 || weak < .35 * fmax(roots[0]->amplitude, roots[1]->amplitude)) return false;
    const double low = roots[0]->hz, high = roots[1]->hz;
    if (strong_lower_voice(detector, low, weak) ||
        competing_partials(detector, low, high, fmax(.006, weak * .10), NULL, 0, 0)) return false;
    Voice pair[2];
    for (int i = 0; i < 2; ++i) {
        pair[i] = measure_voice(&detector->current, (unsigned)(roots[i] - detector->current.peaks));
        if (pair[i].count < 3) return false;
    }
    if (!separate(&pair[0], &pair[1])) return false;
    static const int terms[] = {LINK_LOW_SUM, LINK_HIGH_SUM, LINK_LOW_REF, LINK_HIGH_REF, LINK_SUM_REF, LINK_THIRD};
    unsigned labels[128] = {0};
    for (unsigned k = 0; k < sizeof(terms) / sizeof(terms[0]); ++k) {
        const int term = terms[k];
        double real = 0, imaginary = 0;
        int count = 0, first = -1, last = -1;
        for (unsigned t = 0; t < track->count; ++t) {
            unsigned at = (track->cursor + PHASE_HISTORY - track->count + t) % PHASE_HISTORY;
            PhaseVote v = track->votes[at][term];
            if (v.midi <= 0 || v.midi >= 128) continue;
            if (first < 0) first = v.midi;
            last = v.midi;
            real += v.real;
            imaginary += v.imaginary;
            ++count;
            if (term == LINK_LOW_SUM || term == LINK_HIGH_SUM || term == LINK_THIRD) ++labels[v.midi];
        }
        // The third harmonic magnifies root phase error.
        const double limit = term == LINK_THIRD ? .85 : .90;
        if (count < 9 || real * real + imaginary * imaginary < limit * limit * count * count) return false;
        if (term == LINK_LOW_REF && last <= first) return false;
    }
    const bool covered[MAX_PEAKS] = {false};
    int accepted = 0;
    for (int m = 1; m < 128; ++m) {
        if (labels[m] < 3) continue;
        if (independent_partials(detector, pair, covered, m)) return false;
        if (accepted == BEND_PAIR_EXPLAINED_LIMIT) return false;
        out->linked_midis[accepted++] = m;
    }
    out->linked_count = accepted;
    return accepted != 0;
}

// Optional corroboration only. The primary observation wins at the same
// frontier, and the two interpretations must agree on both measured roots.
static void check_link(BendPair *detector, const float *ring, unsigned capacity, uint64_t end, uint64_t age) {
    LinkTrack *track = &detector->link;
    if (!track->prior.onset_id || track->third_voice) return;
    const Peak *voices[2] = {NULL, NULL};
    if (!linked_roots(detector, voices)) {
        // One unresolved spectrum counts as a blank vote, never as
        // evidence. Two break the track. Input gaps invalidate it outright.
        if (++track->missed >= 2) {
            track->cursor = track->count = track->side_count = 0;
        } else if (track->count) {
            memset(track->votes[track->cursor], 0, sizeof(track->votes[track->cursor]));
            advance_link(track);
        }
        return;
    }
    track->missed = 0;
    const double low = voices[0]->hz, high = voices[1]->hz;
    const double first = pitch(low), second = pitch(high);
    if (track->count && (fabs(first - pitch(track->hz[0])) > .47 || fabs(second - pitch(track->hz[1])) > .47))
        track->cursor = track->count = track->side_count = 0;
    track->hz[0] = low;
    track->hz[1] = high;
    observe_link(detector, age, voices[0], voices[1]);
    if (track->count < 8 || age < 4 * detector->window ||
        first < detector->bases[0] + .18 || second < detector->bases[1] + .18) return;
    BendPairObservation *proof = &detector->proof;
    if (proof->end_frame && (proof->pitches[0] != first || proof->pitches[1] != second)) return;
    if (linked_labels(track, proof)) {
        if (!clear_linked_spectrum(detector, ring, capacity, end, low, high)) {
            proof->linked_count = 0;
            return;
        }
    } else if (!locked_sums(detector, voices, proof)) {
        proof->linked_count = 0;
        return;
    }
    if (!proof->end_frame) {
        proof->end_frame = end;
        proof->linked_only = true;
        proof->bases[0] = detector->bases[0];
        proof->bases[1] = detector->bases[1];
        proof->pitches[0] = first;
        proof->pitches[1] = second;
    }
    proof->linked_prior = track->prior.onset_id;
    proof->linked_base = detector->bases[track->prior.voice];
}

// An upper string whose second harmonic is louder than its fundamental
// can be reported as a third attack, even with two distinct rising roots.
// Compare the relative phases over six successive analysis hops.
static bool locked_upper(BendPair *detector, uint64_t age, BendPairObservation *out) {
    UpperStack *track = &detector->upper_stack;
    const Spectrum *data = &detector->current;
    Voice voices[2];
    if (!voices_for_bends(detector, voices, false, false) ||
        voices[0].count < 4 || voices[1].count < 5 || voices[1].hz - voices[0].hz < 40) {
        track->count = 0;
        return false;
    }
    const double weak = fmin(voices[0].amplitude, voices[1].amplitude);
    if (weak < fmax(.010, .16 * fmax(voices[0].amplitude, voices[1].amplitude)) ||
        competing_partials(detector, voices[0].hz, voices[1].hz, fmax(.009, weak * .60), NULL, 0, 0)) {
        track->count = 0;
        return false;
    }
    static const int orders[UPPER_PARTIALS] = {4, 5, 2, 3, 4};
    double hertz[UPPER_PARTIALS];
    PhaseVote now[UPPER_PARTIALS];
    for (unsigned k = 0; k < UPPER_PARTIALS; ++k) {
        const unsigned v = k >= 2;
        const Voice *voice = &voices[v];
        const int h = orders[k];
        const int p = peak_near(data, h * voice->hz, fmax(14., h * voice->hz * .009));
        if (p < 0 || contains_peak(&voices[1 - v], p) ||
            data->peaks[p].amplitude < (v ? .28 : .08) * voice->amplitude) {
            track->count = 0;
            return false;
        }
        hertz[k] = data->peaks[p].hz / h;
        now[k] = phase_vote(detector, &data->peaks[p], h * peak_phase(detector, &data->peaks[voice->peaks[0]]));
    }
    const double lower = pitch(.5 * (hertz[0] + hertz[1]));
    const double upper = pitch((hertz[2] + hertz[3] + hertz[4]) / 3);
    if (fabs(hertz[0] - hertz[1]) > 3. || fabs(hertz[2] - hertz[3]) > 3. ||
        fabs(hertz[3] - hertz[4]) > 3. || fabs(hertz[2] - hertz[4]) > 3.) {
        track->count = 0;
        return false;
    }
    const unsigned slot = track->cursor;
    const unsigned prev = (slot + UPPER_WINDOWS - 1) % UPPER_WINDOWS;
    if (track->count && (fabs(lower - track->lower[prev]) > .36 || fabs(upper - track->upper[prev]) > .36))
        track->count = 0;
    track->lower[slot] = lower;
    track->upper[slot] = upper;
    memcpy(track->votes[slot], now, sizeof(now));
    track->cursor = (slot + 1) % UPPER_WINDOWS;
    if (track->count < UPPER_WINDOWS) ++track->count;
    if (track->count < UPPER_WINDOWS || age < (uint64_t)(.120 * detector->rate)) return false;
    // A short attack transient may have preceded a clean bend. The
    // observed spectrum must still be clear at confirmation.
    if (strong_lower_voice(detector, voices[0].hz, weak)) return false;
    unsigned old = track->cursor;
    if (lower <= detector->bases[0] + .22 || upper <= detector->bases[1] + .055 ||
        pitch(voices[0].hz) < detector->bases[0] + .12 || pitch(voices[1].hz) <= detector->bases[1] ||
        lower < track->lower[old] + .10 || upper < track->upper[old] + .035) return false;
    for (int k = 0; k < UPPER_PARTIALS; ++k) {
        double real = 0, imaginary = 0;
        for (int i = 0; i < UPPER_WINDOWS; ++i) {
            real += track->votes[i][k].real;
            imaginary += track->votes[i][k].imaginary;
        }
        const double minimum = k < 2 ? .83 : .90;
        if (real * real + imaginary * imaginary < minimum * minimum * UPPER_WINDOWS * UPPER_WINDOWS) return false;
    }
    bool covered[MAX_PEAKS] = {false};
    for (int k = 2; k < UPPER_PARTIALS; ++k) {
        int midi = now[k].midi;
        if (independent_partials(detector, voices, covered, midi)) return false;
        int count = 0;
        for (int i = 0; i < UPPER_WINDOWS; ++i) count += track->votes[i][k].midi == midi;
        if (count >= 4) out->explained_midis[out->explained_count++] = midi;
    }
    if (!out->explained_count) return false;
    out->pitches[0] = lower;
    out->pitches[1] = upper;
    return true;
}

// A third string can hide under a mixed peak or an octave. Its second
// and third partials reveal a root off both moving harmonic series.
static bool independent_stack(const Spectrum *s, const Peak *p, const Voice v[2], double weak) {
    if (p->amplitude < fmax(.018, .25 * weak)) return false;
    const int second = peak_near(s, 2 * p->hz, .026 * p->hz);
    if (second < 0 || s->peaks[second].amplitude < .10 * weak) return false;
    const double root = s->peaks[second].hz / 2;
    const int third = peak_near(s, 3 * root, .027 * root);
    if (third < 0 || s->peaks[third].amplitude < .08 * weak) return false;
    // A stiff string stretches upper partials upward. Remain strict on
    // the flat side, where a stationary octave trails an upward bend.
    for (int i = 0; i < 2; ++i) {
        const double offset = root - round(root / v[i].hz) * v[i].hz;
        if (offset >= -.004 * root && offset <= .008 * root) return false;
    }
    return true;
}

// A new root must bring at least one of its own partials with it. An
// already verified leading pluck may have started before this window.
static bool new_bend_partial(const BendPair *d, const Voice *voice) {
    for (int i = 1; i < voice->count; ++i) {
        const Peak *p = &d->current.peaks[voice->peaks[i]];
        if (p->amplitude >= 2 * prior_amplitude(d, p->hz)) return true;
    }
    return false;
}

// Two independent starting pitches already establish the attack. When
// they have moved away from the frets, retain the rising-track fallback.
// Both use the phase tracker's causal spectra and the same rival checks.
static bool quick_bend(BendPair *d, uint64_t end, BendPairObservation *out) {
    const Spectrum *s = &d->current;
    const FirstPluck *lead = d->link.prior.onset_id ? &d->link.prior : &d->prior;
    Voice v[2];
    double notes[2];
    for (int i = 0; i < 2; ++i) {
        const double low = frequency(d->bases[i] - .25);
        const double high = frequency(d->bases[i] + 2.5);
        const int k = peak_near(s, (low + high) / 2, (high - low) / 2);
        if (k < 0) return false;
        v[i] = measure_voice(s, k);
        notes[i] = pitch(v[i].hz);
        if (v[i].amplitude < .009 || v[i].count < 2) return false;
        if (lead->onset_id && lead->voice == i) {
            if (fabs(pitch(lead->hz) - notes[i]) > 1.5) return false;
        } else if (v[i].amplitude < 2 * (lead->onset_id ? lead->other_floor : prior_amplitude(d, v[i].hz))) {
            return false;
        }
    }
    const double weak = fmin(v[0].amplitude, v[1].amplitude);
    if (v[1].hz - v[0].hz < 1.5 * d->rate / d->window ||
        weak < .18 * fmax(v[0].amplitude, v[1].amplitude) || v[0].count + v[1].count < 5) return false;
    for (int k = 1; k < v[0].count; ++k)
        if (contains_peak(&v[1], v[0].peaks[k])) return false;
    const double dl = notes[0] - d->bases[0], dh = notes[1] - d->bases[1];
    const bool continuous = d->quick_end && end - d->quick_end <= 2 * d->hop &&
        fabs(notes[0] - d->quick_last[0]) < .45 && fabs(notes[1] - d->quick_last[1]) < .45;
    for (int i = 0; i < 2; ++i) {
        d->quick_low[i] = continuous ? fmin(d->quick_low[i], notes[i]) : notes[i];
        d->quick_last[i] = notes[i];
    }
    d->quick_end = end;
    const double rise_low = notes[0] - d->quick_low[0], rise_high = notes[1] - d->quick_low[1];
    const bool rising = continuous && dl >= .01 && dh >= .01 && fmax(dl, dh) >= .20 &&
        fmin(rise_low, rise_high) >= .02 && fmax(rise_low, rise_high) >= .04;
    if (!rising) {
        if (fabs(dl) > .45 || fabs(dh) > .45) return false;
        for (int i = 0; i < 2; ++i) {
            if (lead->onset_id && lead->voice == i) continue;
            if (!new_bend_partial(d, &v[i])) return false;
        }
    }
    if (competing_partials(d, v[0].hz, v[1].hz, fmax(.018, .16 * weak), NULL, 0, 0)) return false;
    // Check for a distinct string even under an apparent mixed product.
    for (unsigned i = 0; i < s->count; ++i) {
        const Peak *p = &s->peaks[i];
        if (p->hz > frequency(96.5)) break;  // last rival label checked by independent_partials
        if ((int)i == v[0].peaks[0] || (int)i == v[1].peaks[0]) continue;
        const bool partial = contains_peak(&v[0], i) || contains_peak(&v[1], i);
        // Beyond the ordinary 2 kHz rival band, test only residual peaks.
        if (p->hz > 2000 && partial) continue;
        if (independent_stack(s, p, v, weak)) return false;
        if (partial || p->hz > 2000 || p->amplitude < fmax(.014, .36 * weak)) continue;
        if (!mixed_frequency(p->hz, v[0].hz, v[1].hz, fmax(18., p->hz * .015))) return false;
    }
    *out = (BendPairObservation){.end_frame = end, .bases = {d->bases[0], d->bases[1]},
        .pitches = {notes[0], notes[1]}, .quick_rise = rising, .base_attack = !rising};
    if (!rising) {
        // A provisional high label can be the measured third harmonic.
        // Do not excuse a separate octave or an independently picked note.
        for (int i = 0; i < 2; ++i) {
            for (int j = 1; j < v[i].count; ++j) {
                const double hz = s->peaks[v[i].peaks[j]].hz;
                if (fabs(hz / v[i].hz - 3) < .036)
                    out->explained_midis[out->explained_count++] = (int)lround(pitch(hz));
            }
        }
    }
    if (lead->onset_id) {
        out->prior_onset_id = lead->onset_id;
        out->prior_base = d->bases[lead->voice];
    }
    return true;
}

bool bend_pair_observe(BendPair *detector, const float *ring, unsigned capacity,
                       uint64_t end_frame, uint64_t onset_frame, int onset_id,
                       BendPairObservation *out) {
    if (!detector || !ring || !out || capacity < detector->window || detector->bases[0] == 0 || onset_id <= 0 ||
        end_frame <= onset_frame || onset_frame < detector->floor || end_frame < detector->window) return false;
    uint64_t age = end_frame - onset_frame;
    if (age < detector->window || age > (uint64_t)(.200 * detector->rate)) return false;
    const bool have_reference = onset_frame >= detector->floor + detector->window && age + detector->window <= capacity;
    if (detector->onset_id != onset_id || detector->onset_frame != onset_frame) {
        const FirstPluck prior = detector->lead;
        const bool adjacent = prior.onset_id > 0 && onset_id - 1 == prior.onset_id &&
            onset_frame >= detector->onset_frame + detector->window &&
            prior.delayed_end <= onset_frame &&
            onset_frame - detector->onset_frame <= (uint64_t)(.075 * detector->rate) +
                (prior.delayed_end ? detector->hop : 0);
        const FirstPluck first = detector->link.lead;
        const bool staggered = first.onset_id > 0 && first.onset_id == onset_id - 1 &&
            detector->link.lead_count == 2 && first.delayed_end <= onset_frame &&
            onset_frame - detector->onset_frame <= (uint64_t)(.075 * detector->rate);
        clear_attack(detector);
        if (adjacent) detector->prior = prior;
        detector->onset_id = onset_id;
        detector->onset_frame = onset_frame;
        if (have_reference) {
            spectrum(detector, ring, capacity, onset_frame, &detector->before);
            if (staggered && age + detector->window + detector->hop <= capacity &&
                onset_frame >= detector->floor + detector->window + detector->hop) {
                detector->link.prior = first;
                if (prior_partial(detector, ring, capacity)) detector->link.prior.onset_id = 0;
            }
            detector->earlier_sounding = prior.onset_id && prior_amplitude(detector, prior.hz) >= .25 * prior.amplitude;
        }
    }
    if (end_frame < detector->previous_end) return false;
    if (detector->previous_end && end_frame - detector->previous_end < detector->hop) {
        if (!detector->proof.end_frame) return false;
        *out = detector->proof;
        return true;
    }
    if (detector->previous_end && end_frame - detector->previous_end > 2 * detector->hop) {
        detector->consecutive = 0;
        detector->motion = (SideTrack){0};
        detector->upper_stack.count = 0;
        detector->phase_track.count = 0;
        detector->phase_track.cursor = 0;
        detector->phase_track.difference = 0;
        detector->phase_track.initial_difference = 0;
        detector->prior.onset_id = 0;
        detector->link = (LinkTrack){0};
    }
    detector->previous_end = end_frame;
    detector->proof = (BendPairObservation){0};
    spectrum(detector, ring, capacity, end_frame, &detector->current);
    const bool early = age < detector->window + detector->hop;
    const bool delayed = age >= 2 * detector->window && age < 2 * detector->window + detector->hop;
    const bool primary = !detector->lead.onset_id && (early || (delayed && detector->weak_attack > 0));
    // The lead can emerge late. Its two windows must still end before
    // the next pluck and fit inside the original 75 ms pairing limit.
    const bool leading = detector->link.lead_count < 2 && age <= (uint64_t)(.075 * detector->rate);
    FirstPluck next = (FirstPluck){0};
    if (have_reference && (leading || primary)) next = first_pluck(detector, false);
    if (have_reference && leading) {
        FirstPluck lead = next;
        if (!lead.onset_id && detector->low[1] <= detector->high[0])
            lead = first_pluck(detector, true);
        remember_lead(&detector->link, lead, end_frame);
    }
    if (have_reference && primary) {
        if (early) {
            detector->lead = next;
            if (!next.onset_id) {
                for (unsigned k = 0; k < detector->current.count; ++k)
                    detector->weak_attack = fmax(detector->weak_attack, detector->current.peaks[k].amplitude);
            }
        } else if (next.onset_id && next.amplitude > 4 * detector->weak_attack) {
            // A transient triggered the onset before the fundamental grew.
            // Allow one hop of uncertainty only for a confirmed difference
            // product, without retiming either event or reusing its samples.
            next.delayed_end = end_frame;
            detector->lead = next;
        }
    }
    if (detector->lead.onset_id && (age < detector->window + 2 * detector->hop || detector->lead.delayed_end == end_frame) &&
        lead_rival(detector)) detector->lead.onset_id = 0;

    BendPairObservation phase = {.end_frame = end_frame, .bases = {detector->bases[0], detector->bases[1]}};
    BendPairObservation upper = {.end_frame = end_frame, .bases = {detector->bases[0], detector->bases[1]}};
    const bool stack = have_reference && !detector->prior.onset_id && locked_upper(detector, age, &upper);
    const bool phase_proof = phase_pair(detector, ring, capacity, end_frame, age, false, &phase);
    BendPairObservation harmonic = {.end_frame = end_frame, .bases = {detector->bases[0], detector->bases[1]}};
    // Preserve the original estimator's spectral span and capacity. The
    // wider spectrum supplies only the extra partials for product separation.
    const unsigned before_count = detector->before.count, current_count = detector->current.count;
    detector->before.count = detector->before.harmonic_count;
    detector->current.count = detector->current.harmonic_count;
    const bool harmonic_proof = harmonic_pair(detector, age, &harmonic, ring, capacity);
    if (!have_reference || !harmonic.moving_sideband || age < 3 * detector->window + detector->window / 2 ||
        sideband_rival(detector, ring, capacity, &harmonic)) {
        harmonic.moving_sideband = 0;
        harmonic.moving_octave = 0;
    }
    detector->before.count = before_count;
    detector->current.count = current_count;
    if (harmonic_proof) detector->proof = harmonic;
    else {
        if (phase_proof) detector->proof = phase;
        if ((!phase_proof || detector->earlier_sounding) && detector->prior.onset_id &&
            !detector->phase_track.independent_rival && !detector->phase_track.divergent &&
            detector->phase_track.rival_count < 2) {
            BendPairObservation split = {.end_frame = end_frame, .bases = {detector->bases[0], detector->bases[1]},
                .prior_onset_id = detector->prior.onset_id, .prior_base = detector->bases[detector->prior.voice]};
            if (phase_pair(detector, ring, capacity, end_frame, age, true, &split) &&
                (split.difference_midi || (!phase_proof && !detector->prior.delayed_end))) {
                split.delayed_lead = detector->prior.delayed_end != 0;
                detector->proof = split;
            }
        }
    }
    if (detector->proof.paired_octave) {
        const double *pitches = detector->proof.pitches;
        if (detector->link.third_voice ||
            !clear_linked_spectrum(detector, ring, capacity, end_frame, frequency(pitches[0]), frequency(pitches[1]))) {
            detector->proof = (BendPairObservation){0};
        }
    } else {
        check_link(detector, ring, capacity, end_frame, age);
    }
    if (stack && !detector->proof.end_frame && !harmonic.moving_sideband) detector->proof = upper;
    if (!detector->proof.end_frame && harmonic.moving_sideband) {
        detector->proof = harmonic;
        detector->proof.sideband_only = true;
    }
    if (have_reference && !detector->proof.end_frame && age <= (uint64_t)(.170 * detector->rate) &&
        !detector->link.third_voice && !detector->phase_track.independent_rival &&
        !detector->split_track.independent_rival)
        quick_bend(detector, end_frame, &detector->proof);
    if (!detector->proof.end_frame) return false;
    *out = detector->proof;
    return true;
}
