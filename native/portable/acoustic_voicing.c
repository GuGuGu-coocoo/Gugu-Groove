// W1 acoustic_soft. Fit the current and preceding PCM windows using the same
// normalization. Each claimed voice must add energy after conditioning on the others.
#include "acoustic_voicing.h"
#define GUGU_FFT_ONLY
#include "accelerate_compat.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include "harmonic_attack_weights.h"

enum {
    LOW = 35,
    HIGH = 93,
    PITCHES = HIGH - LOW + 1,
    PARTIALS = 4,
    PAIRS = 8,
    DIM = PITCHES * PAIRS,
    MAX_VOICES = 6,
    TARGET_COLUMNS = MAX_VOICES * PAIRS,
    MAX_FIT = TARGET_COLUMNS + PAIRS,
    WINDOWS = 3,
    FOLLOW_UP_WINDOWS = 2,
    MAX_N = 920
};
static const double tau = 6.2831853071795864769;
static const int window_ms[WINDOWS] = {25, 40, 60};
#ifdef GUGU_DISABLE_VOICING_FOLLOW_UP
static const bool follow_up_enabled = false;
#else
static const bool follow_up_enabled = true;
#endif

typedef struct {
    int n;
    float window[MAX_N], basis[DIM][MAX_N], gram[DIM][DIM], window_norm;
} Geometry;
typedef struct {
    int count, ids[MAX_FIT];
    double coef[MAX_FIT][2], gain[2];
} Fit;
typedef struct {
    double lower[MAX_FIT][MAX_FIT], forward[MAX_FIT][2];
} FitFactor;
typedef struct {
    bool valid;
    // Cached fits contain only written voices. Rival fits remain uncached.
    double lower[TARGET_COLUMNS * (TARGET_COLUMNS + 1) / 2];
} FactorCache;
enum { REPICK_FFT = 1024, REPICK_LOG = 10, RISE_ROWS = 5 };
typedef struct {
    FFTSetup fft;
    int stride, hop, first_bin, end_bin, rows, cursor, window_index;
    uint64_t next_frame, last_edge, origin;
    uint64_t reported_voices;
    float taper[REPICK_FFT], real[REPICK_FFT], imag[REPICK_FFT], previous[REPICK_FFT / 2];
    float levels[RISE_ROWS], last_rise;
} Repick;
enum { CHANGE_FFT = 1024, CHANGE_LOG = 10, CHANGE_HISTORY = 5 };
typedef struct {
    int stride, n, hop, cursor, rows, native_id;
    uint64_t next, native_origin, claimed_origin, pick_origin;
    uint64_t reported_voices;
    float taper[CHANGE_FFT], real[CHANGE_FFT], imag[CHANGE_FFT];
    float mags[CHANGE_HISTORY][PITCHES][PARTIALS], highband[CHANGE_HISTORY], power[CHANGE_HISTORY];
    bool pick_rising;
} PickChange;
enum { HARMONIC_LOG = 11, HARMONIC_FFT = 1 << HARMONIC_LOG, HARMONIC_BINS = HARMONIC_FFT / 2 + 1,
       HARMONIC_FEATURES = 40, HARMONIC_TAPS = 1024 };
typedef struct { int index; float mix; } HarmonicBin;
typedef struct {
    int onset_id, next_step, stride, window_length[3];
    uint64_t origin, background_end, observation_end;
    float observation_peak;
    float taper[3][HARMONIC_TAPS], window_sum[3];
    float real[HARMONIC_FFT], imag[HARMONIC_FFT], magnitude[4][HARMONIC_BINS];
    float pitch_scores[PITCHES];
    HarmonicBin bins[PITCHES][HARMONIC_FEATURES];
} HarmonicAttack;

struct AcousticVoicing {
    HarmonicAttack harmonic_attack;
    Repick repick;
    PickChange change;
    int last_route, recovery_id;
    double rate;
    int stride, pitches[MAX_VOICES], voices, onset_id, next_window;
    uint64_t origin, target_start, clean_start;
    uint64_t reported_voices;
    uint64_t follow_up_shift[FOLLOW_UP_WINDOWS];
    double weights[MAX_VOICES];
    Geometry windows[WINDOWS];
    FactorCache factors[WINDOWS][MAX_VOICES + 1];
};

// Exact finite Hann inner product of two sinusoids. This avoids constructing a
// full dictionary product by a cubic-sized loop when a device first opens.
static double dirichlet(double w, int n) {
    double s = sin(w * .5);
    if (fabs(s) < 1e-10) return n * cos(w * .5 * (n - 1));
    return sin(n * w * .5) / s;
}
static void hann_transform(double w, int n, double *re, double *im) {
    double step = tau / (n - 1), mid = .5 * (n - 1);
    double value = .5 * dirichlet(w, n) + .25 * (dirichlet(w - step, n) + dirichlet(w + step, n));
    *re = value * cos(w * mid);
    *im = value * sin(w * mid);
}
static bool prepare(Geometry *g, int n, double rate) {
    if (n < 2 || n > MAX_N) return false;
    g->n = n;
    double freq[DIM / 2], norm[DIM];
    for (int j = 0; j < n; j++) g->window[j] = (float)sin(.5 * tau * j / (n - 1));
    g->window_norm = (float)sqrt(.5 * (n - 1));
    for (int h = 0; h < DIM / 2; h++) {
        double hz = 440. * exp2((LOW + h / PARTIALS - 69) / 12.) * (1 + h % PARTIALS);
        freq[h] = tau * hz / rate;
        if (hz >= .45 * rate) {
            norm[2 * h] = norm[2 * h + 1] = 0;
            continue;
        }
        double real, imag;
        hann_transform(2 * freq[h], n, &real, &imag);
        norm[2 * h] = 1 / sqrt(.25 * (n - 1) + .5 * real);
        norm[2 * h + 1] = 1 / sqrt(.25 * (n - 1) - .5 * real);
        double c = 1, s = 0, cs = cos(freq[h]), sn = sin(freq[h]);
        for (int j = 0; j < n; j++) {
            g->basis[2 * h][j] = (float)(c * g->window[j] * norm[2 * h]);
            g->basis[2 * h + 1][j] = (float)(s * g->window[j] * norm[2 * h + 1]);
            double next = c * cs - s * sn;
            s = s * cs + c * sn;
            c = next;
        }
    }
    for (int a = 0; a < DIM / 2; a++)
        for (int b = 0; b <= a; b++) {
            double dr, di, sr, si;
            hann_transform(freq[a] - freq[b], n, &dr, &di);
            hann_transform(freq[a] + freq[b], n, &sr, &si);
            double pair[2][2] = {{dr + sr, si - di}, {si + di, dr - sr}};
            for (int i = 0; i < 2; i++)
                for (int j = 0; j < 2; j++) {
                    int u = 2 * a + i, v = 2 * b + j;
                    g->gram[u][v] = g->gram[v][u] = (float)(.5 * pair[i][j] * norm[u] * norm[v]);
                }
        }
    return true;
}

AcousticVoicing *acoustic_voicing_create(double rate) {
    if (!isfinite(rate) || rate < 8000 || rate > 192000) return NULL;
    AcousticVoicing *v = calloc(1, sizeof(*v));
    if (!v) return NULL;
    v->stride = (int)fmax(1, nearbyint(rate / 10000.));
    v->rate = rate;
    v->follow_up_shift[0] = (uint64_t)lround(rate * .015);
    v->follow_up_shift[1] = (uint64_t)lround(rate * .030);
    v->change.stride = (int)fmax(1, lround(rate / 11025.));
    v->change.hop = (int)fmax(1, lround(rate * .0058));
    Repick *r = &v->repick;
    r->stride = (int)fmax(1, nearbyint(rate / 44100.));
    double reduced = rate / r->stride;
    r->hop = (int)lround(rate * .004);
    r->first_bin = (int)ceil(2200. * REPICK_FFT / reduced);
    r->end_bin = (int)fmin(REPICK_FFT / 2, ceil(9000. * REPICK_FFT / reduced));
    r->fft = vDSP_create_fftsetup(HARMONIC_LOG, kFFTRadix2);
    if (!r->fft) { free(v); return NULL; }
    for (int j = 0; j < REPICK_FFT; j++) r->taper[j] = (float)(.5 - .5 * cos(tau * j / (REPICK_FFT - 1)));
    HarmonicAttack *a = &v->harmonic_attack;
    a->stride = (int)fmax(1, lround(rate / 11025.));
    double harmonic_rate = rate / a->stride;
    const int lengths[] = {24, 40, 56};
    for (int w = 0; w < 3; w++) {
        int n = (int)lround(harmonic_rate * lengths[w] / 1000.);
        a->window_length[w] = n;
        for (int j = 0; j < n; j++) {
            a->taper[w][j] = (float)(.5 - .5 * cos(tau * j / (n - 1)));
            a->window_sum[w] += a->taper[w][j];
        }
    }
    for (int midi = LOW; midi <= HIGH; midi++) {
        for (int harmonic = 1; harmonic <= 8; harmonic++) {
            for (int i = 0; i < 5; i++) {
                double hz = 440 * exp2((midi - 69 + (i - 2) * .5) / 12.) * harmonic;
                double bin = fmin(hz * HARMONIC_FFT / harmonic_rate, HARMONIC_BINS - 1);
                int k = (int)fmin(floor(bin), HARMONIC_BINS - 2);
                a->bins[midi - LOW][(harmonic - 1) * 5 + i] = (HarmonicBin){k, (float)(bin - k)};
            }
        }
    }
    return v;
}
void acoustic_voicing_destroy(AcousticVoicing *v) {
    if (v) { vDSP_destroy_fftsetup(v->repick.fft); free(v); }
}
void acoustic_voicing_reset(AcousticVoicing *v, uint64_t clean) {
    if (v) {
        v->recovery_id = 0;
        v->onset_id = v->change.native_id = v->harmonic_attack.onset_id = 0;
        v->harmonic_attack.background_end = v->harmonic_attack.observation_end = 0;
        v->change.next = v->change.claimed_origin = 0;
        v->repick.rows = v->repick.cursor = 0;
        v->repick.next_frame = v->repick.last_edge = v->repick.origin = 0;
        v->clean_start = v->target_start = clean;
    }
}
void acoustic_voicing_target(AcousticVoicing *v, const int *midis, int n, int root, uint64_t frame) {
    if (!v) return;
    int previous_n = v->voices;
    int previous_pitches[MAX_VOICES];
    memcpy(previous_pitches, v->pitches, sizeof(previous_pitches));
    v->recovery_id = 0;
    v->voices = 0;
    v->onset_id = v->harmonic_attack.onset_id = 0;
    v->target_start = frame;
    v->change.native_id = 0;
    v->repick.origin = 0;
    if (!midis || n < 1 || n > MAX_VOICES) return;
    for (int i = 0; i < n; i++) {
        int j = i;
        if (midis[i] < LOW || midis[i] > HIGH) return;
        while (j && v->pitches[j - 1] > midis[i]) {
            v->pitches[j] = v->pitches[j - 1];
            j--;
        }
        if (j && v->pitches[j - 1] == midis[i]) return;
        v->pitches[j] = midis[i];
    }
    if (previous_n != n || memcmp(previous_pitches, v->pitches, (size_t)n * sizeof(v->pitches[0])))
        for (int w = 0; w < WINDOWS; ++w)
            for (int i = 0; i <= MAX_VOICES; ++i) v->factors[w][i].valid = false;
    // Single-string periods use only the small FFT. Preparing the joint
    // chord bases on the first single would stall the capture consumer.
    if (n >= 2 && !v->windows[0].n) {
        for (int w = 0; w < WINDOWS; ++w) {
            int samples = (int)nearbyint(window_ms[w] * v->rate / 1000.) / v->stride;
            if (!prepare(&v->windows[w], samples, v->rate / v->stride)) return;
        }
    }
    double total = 0;
    for (int i = 0; i < n; i++) {
        int pc = v->pitches[i] % 12, role = root < 0 ? -1 : (pc + 12 - root) % 12, copies = 0;
        for (int j = 0; j < n; j++) copies += pc == v->pitches[j] % 12;
        double weight = .9;
        if (role == 0) weight = .8;
        if (role == 3 || role == 4) weight = 1.25;
        if (role == 7) weight = .25;
        if (role == 10 || role == 11) weight = 1.1;
        v->weights[i] = n == 2 ? (i ? .48 : .52) : weight / copies + (i == 0 ? .65 : 0);
        total += v->weights[i];
    }
    for (int i = 0; i < n; i++) v->weights[i] /= total;
    v->voices = n;
    PickChange *c = &v->change;
    // Upper-string intervals can resolve separate peaks sooner. Lower guitar
    // notes need more cycles before a semitone can be identified.
    int window = (int)lround((v->pitches[0] >= 65 ? .023 : .041) * v->rate / c->stride);
    if (window != c->n) {
        c->n = window;
        c->next = 0;
        for (int j = 0; j < window; j++) c->taper[j] = (float)(.5 - .5 * cos(tau * j / (window - 1)));
    }
}
void acoustic_voicing_attack(AcousticVoicing *v, int id, uint64_t origin) {
    if (!v) return;
    v->recovery_id = 0;
    v->onset_id = v->voices && id > 0 && origin >= v->target_start ? id : 0;
    v->origin = origin;
    v->change.native_id = v->onset_id;
    v->change.native_origin = origin;
    v->next_window = 0;
    v->reported_voices = 0;
    v->harmonic_attack.onset_id = v->onset_id;
    v->harmonic_attack.origin = origin;
    v->harmonic_attack.next_step = 0;
}

void acoustic_voicing_recovery(AcousticVoicing *v, int id, uint64_t origin) {
    acoustic_voicing_attack(v, 0, origin);
    if (v && v->voices == 2 && id > 0 && origin >= v->target_start) v->recovery_id = id;
}

// Keep the box's addition order at a ring wrap so the samples used by the
// detectors match a contiguous buffer exactly.
static void pcm_group_sums(const float *ring, int capacity, int start, int stride, float *sums, int count) {
    if ((capacity - start) / stride >= count) {
        const float *sample = ring + start;
        for (int i = 0; i < count; i++, sample += stride) {
            float sum = 0;
            for (int k = 0; k < stride; k++) sum += sample[k];
            sums[i] = sum;
        }
        return;
    }
    for (int i = 0; i < count; i++) {
        float sum = 0;
        for (int k = 0; k < stride; k++) {
            sum += ring[start];
            if (++start == capacity) start = 0;
        }
        sums[i] = sum;
    }
}

typedef struct {
    float x[2][MAX_N];
    double level;
} FitSignal;

static bool fit_signal(const Geometry *g, const AcousticVoicing *v, uint64_t origin, uint64_t foreground,
                       const float *ring, int capacity, FitSignal *signal) {
    float (*x)[MAX_N] = signal->x;
    double level = 0;
    for (int side = 0; side < 2; side++) {
        uint64_t first = side ? origin - g->n * v->stride : foreground;
        int start = (int)(first % capacity);
        double mean = 0;
        pcm_group_sums(ring, capacity, start, v->stride, x[side], g->n);
        for (int j = 0; j < g->n; j++) {
            x[side][j] /= v->stride;
            mean += x[side][j];
        }
        mean /= g->n;
        for (int j = 0; j < g->n; j++) {
            x[side][j] = (float)((x[side][j] - mean) * g->window[j]);
            if (!side) level += x[side][j] * x[side][j];
        }
    }
    signal->level = sqrt(level);
    if (signal->level <= .0007 * g->window_norm) return false;
    return true;
}

static void correlations(const Geometry *g, const FitSignal *signal, uint64_t wanted, float b[DIM][2]) {
    const float (*x)[MAX_N] = signal->x;
    const double level = signal->level;
    for (int i = 0; i < DIM; i++) {
        if ((wanted & (UINT64_C(1) << (i / PAIRS))) == 0) continue;
        float now = 0, old = 0;
        for (int j = 0; j < g->n; j++) {
            now += g->basis[i][j] * x[0][j];
            old += g->basis[i][j] * x[1][j];
        }
        b[i][0] = (float)(now / level);
        b[i][1] = (float)(old / level);
    }
}

// A neighboring pitch adds its columns after the retained voices. Reuse
// their factor and forward solve, then back-substitute the current model.
static void fit(const Geometry *g, const float b[DIM][2], const int *pitches, int count, int skip, int extra,
                FitFactor *factor, int prefix, Fit *f, FactorCache *cache) {
    int n = 0;
    for (int i = 0; i <= count; i++) {
        int pitch = i == count ? extra : pitches[i];
        if (i == skip || pitch < LOW) continue;
        for (int k = 0; k < PAIRS; k++) f->ids[n++] = (pitch - LOW) * PAIRS + k;
    }
    f->count = n;
    double (*l)[MAX_FIT] = factor->lower;
    double (*y)[2] = factor->forward;
    for (int i = prefix; i < n; i++) {
        const int a = f->ids[i];
        size_t row_offset = (size_t)i * (i + 1) / 2;
        if (cache && cache->valid) {
            memcpy(l[i], &cache->lower[row_offset], (i + 1) * sizeof(l[i][0]));
        } else {
            const float *gram = g->gram[a];
            for (int j = 0; j <= i; j++) {
                double val = gram[f->ids[j]];
                for (int k = 0; k < j; k++) val -= l[i][k] * l[j][k];
                l[i][j] = i == j ? sqrt(val + .04) : val / l[j][j];
            }
            if (cache) memcpy(&cache->lower[row_offset], l[i], (i + 1) * sizeof(l[i][0]));
        }
        for (int side = 0; side < 2; side++) {
            double val = b[a][side];
            for (int j = 0; j < i; j++) val -= l[i][j] * y[j][side];
            y[i][side] = val / l[i][i];
        }
    }
    if (cache) cache->valid = true;
    f->gain[0] = f->gain[1] = 0;
    for (int i = n - 1; i >= 0; i--)
        for (int side = 0; side < 2; side++) {
            double val = y[i][side];
            for (int j = i + 1; j < n; j++) val -= l[j][i] * f->coef[j][side];
            f->coef[i][side] = val / l[i][i];
            f->gain[side] += f->coef[i][side] * b[f->ids[i]][side];
        }
}
static double growth(const Fit *with, const Fit *without) {
    return fmax(0, sqrt(fmax(0, with->gain[0] - without->gain[0])) -
                       .8 * sqrt(fmax(0, with->gain[1] - without->gain[1])));
}
static double partial_growth(const Geometry *g, const float b[DIM][2], const Fit *f, int row) {
    double mag[2] = {0};
    for (int side = 0; side < 2; side++)
        for (int j = 0; j < 2; j++) {
            double dot = b[row + j][side];
            for (int k = 0; k < f->count; k++) dot -= g->gram[row + j][f->ids[k]] * f->coef[k][side];
            mag[side] += dot * dot;
        }
    return fmax(0, sqrt(mag[0]) - .8 * sqrt(mag[1]));
}
static uint64_t neighbor_mask(const AcousticVoicing *v) {
    uint64_t pitches = 0;
    for (int i = 0; i < v->voices; i++) pitches |= UINT64_C(1) << (v->pitches[i] - LOW);
    return (pitches << 1) | (pitches >> 1) | pitches;
}

static double score(AcousticVoicing *v, const Geometry *g, const FitSignal *signal, bool follow_up,
                    AcousticVoicingHit *hit) {
    float b[DIM][2];
    // Most rejected windows only need the written pitches and neighboring frets.
    uint64_t nearby = neighbor_mask(v);
    correlations(g, signal, nearby, b);
    Fit full, base, other;
    FitFactor full_factor, excluded_factor;
    FactorCache *factors = v->factors[g - v->windows];
    fit(g, b, v->pitches, v->voices, -1, -1, &full_factor, 0, &full, &factors[0]);
    double now = sqrt(fmax(0, full.gain[0])), old = sqrt(fmax(0, full.gain[1]));
    if (now <= old) return 0;
    double fresh[MAX_VOICES], fund[MAX_VOICES], separate[MAX_VOICES], reference = 0;
    unsigned pcs = 0, independent = 0;
    for (int i = 0; i < v->voices; i++) {
        int pitch = v->pitches[i];
        pcs |= 1u << (pitch % 12);
        // Omitting one voice leaves all the earlier matrix rows intact.
        int prefix = i * PAIRS;
        if (prefix) {
            memcpy(excluded_factor.lower, full_factor.lower, prefix * sizeof(full_factor.lower[0]));
            memcpy(excluded_factor.forward, full_factor.forward, prefix * sizeof(full_factor.forward[0]));
        }
        fit(g, b, v->pitches, v->voices, i, -1, &excluded_factor, prefix, &base, &factors[i + 1]);
        fresh[i] = growth(&full, &base);
        reference += v->weights[i] * fresh[i] * fresh[i];
        fund[i] = partial_growth(g, b, &base, (pitch - LOW) * PAIRS);
        double strongest = 0;
        for (int d = -1; d <= 1; d += 2) {
            int p = pitch + d;
            if (p < LOW || p > HIGH || (i > 0 && p == v->pitches[i - 1]) ||
                (i + 1 < v->voices && p == v->pitches[i + 1]))
                continue;
            fit(g, b, v->pitches, v->voices, i, p, &excluded_factor, base.count, &other, NULL);
            strongest = fmax(strongest, growth(&other, &base));
        }
        separate[i] = fresh[i] / fmax(.015, fresh[i] + strongest);
    }
    reference = fmax(.035, sqrt(reference));
    double coverage = 0;
    hit->count = 0;
    for (int i = 0; i < v->voices; i++) {
        // A rolling window may pick up room response or another string's
        // leakage. Only use it for a complete voicing whose individual
        // growth, fundamental and fret separation all hold.
        if (follow_up && (fresh[i] < .16 * reference || fund[i] < fmax(.012, .12 * reference) || separate[i] < .52))
            return 0;
        coverage += v->weights[i] * fresh[i] / (fresh[i] + .18 * reference + 1e-8) * (.5 + .5 * separate[i]);
        if (fresh[i] > .015 * reference && fund[i] > .01 * reference) {
            int p = v->pitches[i];
            hit->midis[hit->count++] = p;
            independent |= 1u << (p % 12);
        }
    }
    if (hit->count < 2 || (v->voices > 2 && !(independent & (independent - 1)))) return 0;
    // Only a viable target requires the rest of the dictionary.
    correlations(g, signal, ~nearby, b);
    double top[3] = {0};
    int index[3] = {0};
    for (int p = LOW; p <= HIGH; p++) {
        if (pcs & (1u << (p % 12))) continue;
        int row = (p - LOW) * PAIRS;
        double low = partial_growth(g, b, &full, row), high = 0;
        for (int k = 1; k < PARTIALS; k++) high = fmax(high, partial_growth(g, b, &full, row + 2 * k));
        double s = sqrt(low * high);
        for (int k = 0; k < 3; k++)
            if (s > top[k]) {
                for (int m = 2; m > k; m--) {
                    top[m] = top[m - 1];
                    index[m] = index[m - 1];
                }
                top[k] = s;
                index[k] = p;
                break;
            }
    }
    double extra = 0;
    for (int k = 0; k < 3 && top[k] > 0; k++) {
        fit(g, b, v->pitches, v->voices, -1, index[k], &full_factor, full.count, &other, NULL);
        double gain = growth(&other, &full);
        extra += gain * gain * fmin(1, top[k] / fmax(.015, gain));
    }
    double excess = fmax(0, sqrt(extra) / reference - .15);
    double novelty = fmin(1, fmax(0, (now - .95 * old) / fmax(.035, now) / .25));
    return pow(coverage, 1.35) * (.25 + .75 * fmin(1, full.gain[0])) * (.5 + .5 * novelty) *
           exp(-4 * excess * excess);
}

// Keep successive estimates tied to one pick. Added voices must be supported
// together with the earlier ones in the new observation window.
static bool adds_voices(const AcousticVoicingHit *hit, uint64_t *reported) {
    uint64_t mask = 0;
    for (int i = 0; i < hit->count; i++)
        mask |= UINT64_C(1) << (hit->midis[i] - LOW);
    if ((mask & *reported) != *reported || mask == *reported) return false;
    *reported = mask;
    return true;
}

static bool rival_dominates(AcousticVoicing *v, const float *ring, int capacity, uint64_t end,
                           uint64_t origin, const AcousticVoicingHit *hit);

bool acoustic_voicing_poll(AcousticVoicing *v, const float *ring, int capacity, uint64_t total, bool gate_open,
                           AcousticVoicingHit *hit) {
    if (!v || v->voices < 2 || !v->onset_id || !ring || !hit || capacity <= 0) return false;
    const int attempts = follow_up_enabled && v->voices >= 3 ? WINDOWS + FOLLOW_UP_WINDOWS : WINDOWS;
    while (v->next_window < attempts) {
        const int attempt = v->next_window;
        const bool follow_up = attempt >= WINDOWS;
        const Geometry *g = &v->windows[follow_up ? WINDOWS - 1 : attempt];
        uint64_t count = (uint64_t)(g->n * v->stride);
        // Reuse the longest cached geometry. The background stays anchored
        // immediately before this pick while the foreground can follow a strum.
        uint64_t foreground = v->origin + (follow_up ? v->follow_up_shift[attempt - WINDOWS] : 0);
        if (total < foreground + count) return false;
        v->next_window++;
        if (!gate_open || v->origin - v->clean_start < count ||
            total - (v->origin - count) > (uint64_t)capacity)
            continue;
        FitSignal signal;
        if (!fit_signal(g, v, v->origin, foreground, ring, capacity, &signal)) continue;
        double result = score(v, g, &signal, follow_up, hit);
        uint64_t reported = v->reported_voices;
        if (result < .125 || !adds_voices(hit, &reported) ||
            rival_dominates(v, ring, capacity, total, v->origin, hit)) continue;
        v->reported_voices = reported;
        hit->score = (float)result;
        hit->onset_id = v->onset_id;
        hit->origin = v->origin;
        hit->last_frame = total - 1;
        if (v->voices < 3 || hit->count == v->voices) v->onset_id = 0;
        return true;
    }
    v->onset_id = 0;
    return false;
}

// Detect a new pick edge from the broadband high-frequency transient. The
// target has no influence on the onset. Verify its actual pitches separately.
static void repick_edge(AcousticVoicing *v, const float *ring, int capacity, uint64_t end, bool gate) {
    Repick *r = &v->repick;
    uint64_t start = end - r->stride * REPICK_FFT;
    int cursor = (int)(start % capacity);
    pcm_group_sums(ring, capacity, cursor, r->stride, r->real, REPICK_FFT);
    for (int i = 0; i < REPICK_FFT; i++) {
        r->real[i] = r->real[i] * r->taper[i] / r->stride;
        r->imag[i] = 0;
    }
    DSPSplitComplex z = {r->real, r->imag};
    vDSP_fft_zip(r->fft, &z, 1, REPICK_LOG, FFT_FORWARD);
    float flux = 0, level = 0;
    for (int k = r->first_bin; k < r->end_bin; k++) {
        float a = sqrtf(r->real[k] * r->real[k] + r->imag[k] * r->imag[k]);
        float compressed = log1pf(a * 50);
        flux += fmaxf(0, compressed - r->previous[k]);
        r->previous[k] = compressed;
        level += a;
    }
    float rise = level / fmaxf(1e-8f, r->levels[r->cursor]);
    bool edge = r->rows >= RISE_ROWS && gate && end >= v->target_start && level > .0794f &&
                flux > .12f * (r->end_bin - r->first_bin) && fmaxf(rise, r->last_rise) > 1.0352f &&
                end >= r->last_edge + 13u * r->hop;
    r->levels[r->cursor] = level;
    r->cursor = (r->cursor + 1) % RISE_ROWS;
    if (r->rows < RISE_ROWS) r->rows++;
    r->last_rise = rise;
    if (!edge) return;
    r->last_edge = end;
    // High-band friction precedes coherent vibration across the strings.
    r->origin = end + (uint64_t)lround(.008 * v->rate);
    r->window_index = 0;
    r->reported_voices = 0;
}

static bool poll_repick(AcousticVoicing *v, const float *ring, int capacity, uint64_t total,
                                bool gate_open, AcousticVoicingHit *hit) {
    if (!v || !ring || !hit || capacity < 1) return false;

    // Repeated strumming is a polyphonic route. Short double stops and
    // singles already have independent attack experts.
    if (v->voices < 3) return false;
    Repick *r = &v->repick;
    uint64_t history = (uint64_t)r->stride * REPICK_FFT;
    if (total < history || total - history < v->clean_start || history > (uint64_t)capacity ||
        r->end_bin <= r->first_bin) return false;
    // The native backends poll every 256 samples, also on low-rate devices.
    uint64_t max_gap = (uint64_t)(2 * r->hop < 256 ? 256 : 2 * r->hop);
    if (!r->next_frame || (total >= r->next_frame && total - r->next_frame > max_gap)) {
        r->next_frame = total - total % r->hop;
        r->rows = r->cursor = 0;
        r->last_rise = 0;
        r->origin = 0;
    }
    while (r->next_frame <= total) {
        uint64_t end = r->next_frame;
        r->next_frame += r->hop;
        if (end >= history && end - history >= v->clean_start && total - (end - history) <= (uint64_t)capacity)
            repick_edge(v, ring, capacity, end, gate_open);
    }
    if (!r->origin || !gate_open) { r->origin = 0; return false; }
    while (r->window_index < WINDOWS) {
        const Geometry *g = &v->windows[r->window_index];
        uint64_t n = (uint64_t)g->n * v->stride;
        if (total < r->origin + n) return false;
        r->window_index++;
        if (r->origin < v->clean_start + n || total - (r->origin - n) > (uint64_t)capacity) continue;
        FitSignal signal;
        if (!fit_signal(g, v, r->origin, r->origin, ring, capacity, &signal)) continue;
        double evidence = score(v, g, &signal, false, hit);
        uint64_t reported = r->reported_voices;
        if (evidence < .125 || !adds_voices(hit, &reported) ||
            rival_dominates(v, ring, capacity, total, r->origin, hit)) continue;
        r->reported_voices = reported;
        hit->score = (float)evidence;
        hit->onset_id = 0;
        hit->origin = r->origin;
        hit->last_frame = total - 1;
        if (hit->count == v->voices) r->origin = 0;
        return true;
    }
    r->origin = 0;
    return false;
}

// Interpolate spectral maxima on log amplitude. Each physical peak belongs
// to a single closest MIDI within each harmonic, including adjacent frets.
static void change_spectrum(const AcousticVoicing *v, PickChange *c, const float *ring, int capacity, uint64_t end,
                            float mags[PITCHES][PARTIALS], float *highband, float *power) {
    memset(c->real + c->n, 0, (CHANGE_FFT - c->n) * sizeof(*c->real));
    memset(c->imag, 0, sizeof(c->imag));
    int pos = (int)((end - (uint64_t)c->n * c->stride) % capacity);
    pcm_group_sums(ring, capacity, pos, c->stride, c->real, c->n);
    for (int j = 0; j < c->n; j++) {
        c->real[j] = c->real[j] * c->taper[j] / c->stride;
    }
    DSPSplitComplex z = {c->real, c->imag};
    vDSP_fft_zip(v->repick.fft, &z, 1, CHANGE_LOG, FFT_FORWARD);
    float bins[CHANGE_FFT / 2];
    *highband = *power = 0;
    int upper = (int)ceil(2300 * c->stride * CHANGE_FFT / v->rate);
    for (int k = 0; k < CHANGE_FFT / 2; k++) {
        float energy = c->real[k] * c->real[k] + c->imag[k] * c->imag[k];
        bins[k] = sqrtf(energy);
        *power += energy;
        if (k >= upper) *highband += energy;
    }
    memset(mags, 0, sizeof(float) * PITCHES * PARTIALS);
    const double bin_hz = v->rate / (c->stride * CHANGE_FFT);
    const double harmonic_step[PARTIALS] = {0, 12, 19.019550008653875, 24};
    for (int k = 2; k < CHANGE_FFT / 2 - 1; k++) {
        float mag = bins[k];
        if (mag < .002f || mag <= bins[k - 1] || mag < bins[k + 1]) continue;
        double a = log(fmax(1e-12, bins[k - 1])), b = log(mag), d = log(fmax(1e-12, bins[k + 1]));
        double offset = fmax(-.5, fmin(.5, .5 * (a - d) / fmin(-1e-8, a + d - 2 * b)));
        double pitch = 69 + 12 * log2((k + offset) * bin_hz / 440);
        for (int h = 0; h < PARTIALS; h++) {
            double note = pitch - harmonic_step[h];
            int m = (int)lround(note);
            if (m < LOW || m > HIGH || fabs(note - m) >= .49) continue;
            float evidence = mag * (float)(1 - .75 * fabs(note - m));
            mags[m - LOW][h] = fmaxf(mags[m - LOW][h], evidence);
        }
    }
}

// A periodic octave can have a stronger second harmonic than its actual
// fundamental. Compare the normalized waveform mismatch at one and two
// hypothesized periods, and at each adjacent fret's own period.
static double mono_period_residual(const float *ring, int cap, uint64_t end, double delay, int length) {
    unsigned lag = (unsigned)delay;
    double fraction = delay - lag, current_power = 0, delayed_power = 0, product = 0;
    for (uint64_t t = end - length; t < end; t += 2) {
        double x = ring[t % cap];
        double y = ring[(t - lag) % cap] * (1 - fraction) + ring[(t - lag - 1) % cap] * fraction;
        current_power += x * x;
        delayed_power += y * y;
        product += x * y;
    }
    return 1 - product / sqrt(fmax(1e-18, current_power * delayed_power));
}

// A lagged reference distinguishes an actual new fundamental from an already
// ringing note. A semitone rival can disqualify a nominally omitted voice.
static bool change_frame(AcousticVoicing *v, const float *ring, int capacity, uint64_t end, bool gate,
                         AcousticVoicingHit *hit) {
    PickChange *c = &v->change;
    float cur[PITCHES][PARTIALS], rise[PITCHES];
    float highband, power;
    change_spectrum(v, c, ring, capacity, end, cur, &highband, &power);
    float previous_high = c->highband[c->cursor], previous_power = c->power[c->cursor];
    c->highband[c->cursor] = highband;
    c->power[c->cursor] = power;
    float (*prior)[PARTIALS] = c->mags[c->cursor];
    float ref = .01f, top = 0;
    bool treble = v->pitches[0] >= 65;
    uint64_t half = (uint64_t)c->n * c->stride / 2;
    bool ready = c->rows >= CHANGE_HISTORY;
    float supported_growth[PITCHES], weak_growth[PITCHES];
    float mono_growth = 0, mono_harmonic = 0;
    int mono_index = v->pitches[0] - LOW;
    if (v->voices == 1) {
        mono_growth = cur[mono_index][0] - 1.2f * prior[mono_index][0];
        for (int h = 1; h < PARTIALS; ++h)
            mono_harmonic = fmaxf(mono_harmonic, cur[mono_index][h] - 1.2f * prior[mono_index][h]);
    }
    for (int i = 0; i < PITCHES; i++) {
        ref = fmaxf(ref, cur[i][0]);
        float fund = fmaxf(0, cur[i][0] - 1.1f * prior[i][0]);
        float h2 = cur[i][1] - 1.1f * prior[i][1];
        float h3 = cur[i][2] - 1.1f * prior[i][2];
        float h4 = cur[i][3] - 1.1f * prior[i][3];
        float harmonics = fmaxf(0, fmaxf(h2, fmaxf(.8f * h3, .65f * h4)));
        rise[i] = .7f * fund + .3f * fminf(2 * fund, harmonics);
        if (v->voices > 1) {
            // A rival needs both a fundamental and an overtone. A weak
            // companion may instead have two independently rising overtones.
            supported_growth[i] = fminf(fund, 2.f * fmaxf(0, fmaxf(h2, fmaxf(h3, h4))));
            weak_growth[i] = fmaxf(fund, fminf(h2, h3));
        }
        // Discount a missing-fundamental octave of a stronger lower string.
        float upper = fmaxf(1.45f * fminf(h2, h3), fminf(.85f * h3, h4));
        if (!treble && (i < 12 || rise[i - 12] < 2.5f * upper)) rise[i] = fmaxf(rise[i], upper);
        if (i >= 12) rise[i] *= 1.f - fminf(.4f, .15f * cur[i - 12][0] / fmaxf(.00001f, cur[i][0]));
        top = fmaxf(top, rise[i]);
    }
    memcpy(prior, cur, sizeof(cur));
    c->cursor = (c->cursor + 1) % CHANGE_HISTORY;
    if (!ready) {
        c->rows++;
        return false;
    }
    // Close partials beat even on a strictly decaying held chord. A change in
    // the winning MIDI bin alone cannot own a new attack. Require a separate
    // broadband pick edge or the engine's measured direct attack.
    bool picking =
        power > .005f && (power > 7.f * fmaxf(.0001f, previous_power) ||
                          (highband > .003f && highband > 2.5f * previous_high && highband > .00012f * power));
    if (picking && !c->pick_rising && gate) c->pick_origin = end - half;
    c->pick_rising = picking;
    if (!gate || top < .020f) return false;
    float target_peak = 0, extra = .001f;
    bool target[PITCHES] = {false}, rival = false;
    for (int i = 0; i < v->voices; i++)
        target[v->pitches[i] - LOW] = true;
    for (int i = 0; i < PITCHES; i++) {
        if (target[i]) target_peak = fmaxf(target_peak, rise[i]);
        else if (v->voices != 1 || (i != mono_index + 12 && i != mono_index + 19 && i != mono_index + 24))
            extra = fmaxf(extra, rise[i]);
    }
    unsigned observed = 0;
    unsigned classes = 0;
    hit->count = 0;
    for (int j = 0; j < v->voices; j++) {
        int m = v->pitches[j], i = m - LOW;
        // The primary bass or a quiet written string can be displaced by one
        // or two frets while louder correct upper voices still match.
        if (v->voices > 1) {
            for (int delta = -2; delta <= 2; delta++) {
                int k = i + delta;
                if (!delta || k < 0 || k >= PITCHES || target[k]) continue;
                float floor = (abs(delta) == 1 ? .11f : .22f) * top;
                bool near_fret = supported_growth[k] > fmaxf(floor, 1.60f * supported_growth[i]) &&
                                 rise[k] > .12f * top;
                bool shifted_bass = j == 0 && rise[i] < .20f * top && cur[k][0] > .1f * ref &&
                                    rise[k] > fmaxf(.09f * top, 1.35f * rise[i]);
                if (near_fret || shifted_bass) return false;
            }
        }
        for (int k = i - 1; k <= i + 1; k += 2) {
            if (k >= 0 && k < PITCHES && !target[k] && rise[i] < .20f * top &&
                rise[k] > (treble ? fmaxf(2.f * rise[i], .38f * top) : fmaxf(1.45f * rise[i], .20f * top)))
                rival = true;
        }
        if (rise[i] < fmaxf(.014f, fmaxf(.17f * top, .065f * ref)) ||
            fmaxf(cur[i][0], fminf(cur[i][1], cur[i][2])) < .035f * ref)
            continue;
        // Upper octave and twelfth partials alone cannot establish a second
        // played string. Leave them for the residual joint-fit expert.
        bool shared = false;
        for (int k = 0; k < j; k++) {
            int d = m - v->pitches[k];
            if ((observed & (1u << k)) && (d == 12 || d == 19 || d == 24)) shared = true;
        }
        if (shared) continue;
        observed |= 1u << j;
        hit->midis[hit->count++] = m;
        classes |= 1u << (m % 12);
    }
    bool recent_native = c->native_id > 0 && end >= c->native_origin &&
                         end - c->native_origin <= (uint64_t)(v->rate * .075);
    if (v->voices > 1 && hit->count < v->voices) {
        for (int j = 0; j < v->voices; j++) {
            if ((observed & (1u << j)) || (recent_native && j != 0)) continue;
            int m = v->pitches[j];
            if (weak_growth[m - LOW] >= .045f * top) continue;
            // Shared octave/fifth harmonics cannot establish this string; the
            // earlier joint-fit expert handles those ambiguous duplicates.
            bool duplicate = false;
            for (int k = 0; k < j; k++) {
                int interval = m - v->pitches[k];
                if (interval == 12 || interval == 19 || interval == 24) duplicate = true;
            }
            if (!duplicate) return false;
        }
    }
    if (rival || !hit->count) return false;
    if (v->voices == 1) {
        // Interpret the target's second to fourth partials as one string.
        // The fundamental, adjacent frets, and period still have to agree.
        float octave_below = mono_index >= 12 ? cur[mono_index - 12][0] : 0;
        float neighbour = fmaxf(mono_index ? cur[mono_index - 1][0] : 0,
                                mono_index + 1 < PITCHES ? cur[mono_index + 1][0] : 0);
        if (mono_growth < 1.60f * extra || mono_growth < .45f * ref ||
            mono_growth < 5.f * octave_below || mono_growth < 2.5f * neighbour ||
            mono_harmonic < .12f * mono_growth || mono_growth < .55f * cur[mono_index][0]) return false;
    } else if (v->voices == 2) {
        if (hit->count == 1 && (target_peak < (treble ? 2.6f : 3.2f) * extra || target_peak < .17f * ref)) return false;
        if (target_peak < .85f * extra) return false;
    } else if (!(classes & (classes - 1)) || target_peak < .73f * extra) return false;
    bool native = recent_native && c->pick_origin <= c->native_origin + (uint64_t)(v->rate * .043);
    uint64_t origin = native ? c->native_origin : c->pick_origin;
    if (!origin || origin < v->target_start || end < origin || end - origin > (uint64_t)(v->rate * .075))
        return false;
    if (v->voices == 1) {
        double lag = v->rate / (440. * exp2((v->pitches[0] - 69) / 12.));
        int length = (int)(v->rate * .018);
        uint64_t required = (unsigned)length + (unsigned)ceil(2 * lag) + 1;
        if (end < v->clean_start + required || required > (uint64_t)capacity) return false;
        double expected = mono_period_residual(ring, capacity, end, lag, length);
        double octave = mono_period_residual(ring, capacity, end, 2 * lag, length);
        double neighbour = fmin(mono_period_residual(ring, capacity, end, lag * 1.05946, length),
                                mono_period_residual(ring, capacity, end, lag / 1.05946, length));
        if (expected > .24 || expected > octave * 1.22 + .02 || expected > .85 * neighbour) return false;
    }
    bool same = c->claimed_origin && origin <= c->claimed_origin + (uint64_t)(v->rate * .043);
    if (same && (origin != c->claimed_origin || v->voices == 1)) return false;
    uint64_t reported = same ? c->reported_voices : 0;
    if (!adds_voices(hit, &reported)) return false;
    if (v->voices > 1 && rival_dominates(v, ring, capacity, end, origin, hit)) return false;
    c->reported_voices = reported;
    c->claimed_origin = origin;
    hit->origin = origin;
    hit->onset_id = native ? c->native_id : 0;
    hit->score = target_peak / (target_peak + extra);
    return true;
}

static bool poll_change(AcousticVoicing *v, const float *ring, int capacity, uint64_t total, bool gate,
                        AcousticVoicingHit *hit) {
    PickChange *c = &v->change;
    uint64_t window = (uint64_t)c->n * c->stride;
    if (v->voices < 1 || capacity < 1 || total < window || total - window < v->clean_start ||
        window > (uint64_t)capacity)
        return false;
    uint64_t hop = (uint64_t)c->hop;
    if (!c->next || (total > c->next && total - c->next > 2 * hop + 256)) {
        uint64_t lookback = (CHANGE_HISTORY + 2) * hop;
        uint64_t oldest = total > (uint64_t)capacity ? total - capacity : 0;
        if (oldest < v->clean_start) oldest = v->clean_start;
        c->next = total - window - oldest >= lookback ? total - lookback : oldest + window;
        c->rows = c->cursor = 0;
        c->pick_rising = false;
        c->pick_origin = 0;
    }
    bool found = false;
    while (c->next <= total) {
        uint64_t end = c->next;
        c->next += hop;
        bool current = total - end < hop;
        if (change_frame(v, ring, capacity, end, gate && current, hit)) found = true;
    }
    if (found) hit->last_frame = total - 1;
    return found;
}

static float harmonic_spectrum(AcousticVoicing *v, const float *sums, int window, float magnitude[HARMONIC_BINS]) {
    HarmonicAttack *a = &v->harmonic_attack;
    int n = a->window_length[window], stride = a->stride;
    memset(a->real + n, 0, (HARMONIC_FFT - n) * sizeof(*a->real));
    memset(a->imag, 0, sizeof(a->imag));
    for (int j = 0; j < n; j++) {
        a->real[j] = sums[j] * a->taper[window][j] / stride;
    }
    DSPSplitComplex z = {a->real, a->imag};
    vDSP_fft_zip(v->repick.fft, &z, 1, HARMONIC_LOG, FFT_FORWARD);
    float top = 0.00007f;
    for (int i = 0; i < HARMONIC_BINS; i++) {
        float re = a->real[i], im = a->imag[i];
        magnitude[i] = sqrtf(re * re + im * im) / a->window_sum[window];
        top = fmaxf(top, magnitude[i]);
    }
    return top;
}

static void harmonic_hidden(const float *input, int width, const float *weight, const float *bias,
                            float *output, int count) {
    for (int i = 0; i < count; i++) {
        float sum = bias[i];
        for (int j = 0; j < width; j++) sum += weight[i * width + j] * input[j];
        output[i] = fmaxf(0.0f, sum);
    }
}

static float harmonic_score(const HarmonicAttack *a, int midi, float reference, float age) {
    const HarmonicBin *bins = a->bins[midi - LOW];
    float x[162], y[48], z[24];
    for (int row = 0; row < 4; row++) {
        for (int i = 0; i < HARMONIC_FEATURES; i++) {
            int k = bins[i].index;
            float mix = bins[i].mix, u = a->magnitude[row][k], v = a->magnitude[row][k + 1];
            x[row * HARMONIC_FEATURES + i] = logf(.004f + (u + mix * (v - u)) / reference);
        }
    }
    x[160] = (midi - 64) / 24.f;
    x[161] = age * 10;
    harmonic_hidden(x, 162, harmonic_w1, harmonic_b1, y, 48);
    harmonic_hidden(y, 48, harmonic_w2, harmonic_b2, z, 24);
    float score = harmonic_b3[0];
    for (int i = 0; i < 24; i++) score += harmonic_w3[i] * z[i];
    return 1 / (1 + expf(-score));
}

static float cached_harmonic_score(HarmonicAttack *a, int midi, float age) {
    float *score = &a->pitch_scores[midi - LOW];
    if (*score < 0) *score = harmonic_score(a, midi, a->observation_peak, age);
    return *score;
}

static bool harmonic_observe(AcousticVoicing *v, const float *ring, int capacity, uint64_t end,
                             uint64_t origin) {
    HarmonicAttack *a = &v->harmonic_attack;
    uint64_t pre = (uint64_t)llround(v->rate * .008);
    uint64_t before = (uint64_t)a->window_length[1] * a->stride;
    uint64_t latest = (uint64_t)a->window_length[2] * a->stride;
    if (origin < v->clean_start + pre + before || end < origin || end - v->clean_start < latest ||
        end - (origin - pre - before) > (uint64_t)capacity || latest > (uint64_t)capacity) return false;
    // Both the veto and confirmation can use the same model inputs. Pitch
    // results are reusable only when the attack and sample frontiers agree.
    if (a->background_end != origin - pre || a->observation_end != end)
        for (int i = 0; i < PITCHES; i++) a->pitch_scores[i] = -1.f;
    float sums[HARMONIC_TAPS];
    if (a->background_end != origin - pre) {
        a->background_end = origin - pre;
        int start = (int)((a->background_end - before) % capacity);
        pcm_group_sums(ring, capacity, start, a->stride, sums, a->window_length[1]);
        harmonic_spectrum(v, sums, 1, a->magnitude[0]);
    }
    if (a->observation_end != end) {
        a->observation_end = end;
        int count = a->window_length[2];
        int start = (int)((end - latest) % capacity);
        pcm_group_sums(ring, capacity, start, a->stride, sums, count);
        harmonic_spectrum(v, sums + count - a->window_length[0], 0, a->magnitude[1]);
        a->observation_peak = harmonic_spectrum(v, sums + count - a->window_length[1], 1, a->magnitude[2]);
        harmonic_spectrum(v, sums, 2, a->magnitude[3]);
    }
    return true;
}

// Use the exact same audio frontier as the fitting route. A short fit can
// explain the skirt of an adjacent fret; it cannot beat independent evidence
// of the actual fret. The detector may try its next causal window after a veto.
static bool rival_dominates(AcousticVoicing *v, const float *ring, int capacity, uint64_t end,
                           uint64_t origin, const AcousticVoicingHit *hit) {
    if (!harmonic_observe(v, ring, capacity, end, origin)) return false;
    HarmonicAttack *a = &v->harmonic_attack;
    float age = (float)((end - origin) / v->rate);
    float floor = v->voices == 2 ? .10f : .16f;
    float ratio = v->voices == 2 ? 2.25f : 1.75f;
    uint64_t written = 0, fitted = 0;
    for (int i = 0; i < v->voices; i++) written |= UINT64_C(1) << (v->pitches[i] - LOW);
    for (int i = 0; i < hit->count; i++) fitted |= UINT64_C(1) << (hit->midis[i] - LOW);
    for (int i = 0; i < v->voices; i++) {
        int midi = v->pitches[i];
        // A genuinely omitted upper string stays optional.
        if (i > 0 && !(fitted & (UINT64_C(1) << (midi - LOW)))) continue;
        float target = cached_harmonic_score(a, midi, age);
        for (int offset = -2; offset <= 2; offset++) {
            int rival = midi + offset;
            if (rival < LOW || rival > HIGH || (written & (UINT64_C(1) << (rival - LOW)))) continue;
            float competing = cached_harmonic_score(a, rival, age);
            bool adjacent = abs(offset) == 1;
            float minimum = adjacent ? floor : 2.f * floor;
            float margin = adjacent ? ratio : 1.3f * ratio;
            // Ratios alone hide a clear lead near the sigmoid ceiling.
            if (competing >= fmaxf(minimum, margin * target) ||
                (adjacent && competing >= .90f && competing - target >= .23f)) return true;
        }
    }
    return false;
}

static bool poll_harmonic_attack(AcousticVoicing *v, const float *ring, int capacity, uint64_t total,
                                 bool gate_open, AcousticVoicingHit *hit) {
    static const int deadline_ms[] = {28, 40, 57, 73};
    HarmonicAttack *a = &v->harmonic_attack;
    if (v->voices < 3 || !a->onset_id) return false;
    if (!gate_open || total < a->origin || total - a->origin > (uint64_t)(v->rate * .090)) {
        a->onset_id = 0;
        return false;
    }
    if (a->next_step >= 4) return false;
    uint64_t age = total - a->origin;
    if (age < (uint64_t)llround(v->rate * deadline_ms[a->next_step] / 1000.)) return false;
    if (!harmonic_observe(v, ring, capacity, total, a->origin)) return false;
    while (a->next_step < 4 && age >= (uint64_t)llround(v->rate * deadline_ms[a->next_step] / 1000.))
        a->next_step++;
    float seconds = (float)(age / v->rate);
    uint64_t written = 0;
    int strong = 0;
    float minimum = 1, strongest = 0;
    hit->count = 0;
    for (int i = 0; i < v->voices; i++) {
        int midi = v->pitches[i];
        written |= UINT64_C(1) << (midi - LOW);
        float score = cached_harmonic_score(a, midi, seconds);
        strongest = fmaxf(strongest, score);
        if (score >= .45f) strong++;
        if (score >= .25f) {
            hit->midis[hit->count++] = midi;
            minimum = fminf(minimum, score);
        }
    }
    // A set of uniformly ambiguous matches cannot certify a voicing.
    if (strong < 2 || strongest < .70f) return false;
    int bass = v->pitches[0];
    if (a->pitch_scores[bass - LOW] <= .10f) return false;
    // A substituted bass changes the voicing even when the upper notes agree.
    // Require the neighboring frets to be quiet before using a learned fit.
    for (int d = -2; d <= 2; d++) {
        int rival = bass + d;
        if (rival < LOW || rival > HIGH || (written & (UINT64_C(1) << (rival - LOW)))) continue;
        if (cached_harmonic_score(a, rival, seconds) >= .12f) return false;
    }
    for (int i = 1; i < v->voices; i++) {
        int midi = v->pitches[i];
        for (int d = -2; d <= 2; d++) {
            int rival = midi + d;
            if (rival < LOW || rival > HIGH || (written & (UINT64_C(1) << (rival - LOW)))) continue;
            float competing = cached_harmonic_score(a, rival, seconds);
            // A quiet optional upper string may be omitted. A nearby voice
            // with enough evidence to compete with the written one may not.
            if (competing >= .10f && competing >= a->pitch_scores[midi - LOW]) return false;
        }
    }
    hit->onset_id = a->onset_id;
    hit->origin = a->origin;
    hit->last_frame = total - 1;
    hit->score = minimum;
    return true;
}

// A damped envelope can also arise from beating. Require joint, simultaneous
// growth on both pitches and check nearby alternatives before forwarding it.
static bool poll_recovered_dyad(AcousticVoicing *v, const float *ring, int capacity, uint64_t total,
                                bool gate, AcousticVoicingHit *hit) {
    if (!v->recovery_id || total <= v->origin) return false;
    double age = (total - v->origin) / v->rate;
    if (age > .048) v->recovery_id = 0;
    if (!gate || !v->recovery_id || age < .015) return false;
    const Geometry *g = &v->windows[0];
    uint64_t count = (uint64_t)g->n * v->stride;
    if (total < count * 2 || total - count * 2 < v->clean_start || count * 2 > (uint64_t)capacity) return false;
    FitSignal signal;
    if (!fit_signal(g, v, total - count, total - count, ring, capacity, &signal)) return false;
    float dots[DIM][2];
    correlations(g, &signal, neighbor_mask(v), dots);
    Fit full, other, competing;
    FitFactor factor;
    fit(g, dots, v->pitches, 2, -1, -1, &factor, 0, &full, NULL);
    float strength = 1;
    for (int voice = 0; voice < 2; voice++) {
        fit(g, dots, v->pitches, 2, voice, -1, &factor, 0, &other, NULL);
        float fresh = (float)growth(&full, &other);
        if (fresh < .10f) return false;
        int row = voice * PAIRS;
        int increasing_partials = 0;
        float strongest_harmonic = 0;
        for (int h = 0; h < PARTIALS; h++) {
            float current = hypotf(full.coef[row + 2 * h][0], full.coef[row + 2 * h + 1][0]);
            float previous = hypotf(full.coef[row + 2 * h][1], full.coef[row + 2 * h + 1][1]);
            if (h == 0 && current < .10f) return false;
            if (h > 0) strongest_harmonic = fmaxf(strongest_harmonic, current);
            if (current >= fmaxf(.013f, 1.40f * previous)) increasing_partials++;
        }
        if (increasing_partials < 3 || strongest_harmonic < .033f) return false;
        for (int delta = -1; delta <= 1; delta += 2) {
            int candidate = v->pitches[voice] + delta;
            if (candidate < LOW || candidate > HIGH || candidate == v->pitches[1 - voice]) continue;
            fit(g, dots, v->pitches, 2, voice, candidate, &factor, other.count, &competing, NULL);
            if (growth(&competing, &other) > fresh * 1.20f) return false;
        }
        strength = fminf(strength, fresh);
    }
    hit->onset_id = v->recovery_id;
    hit->origin = v->origin;
    hit->last_frame = total - 1;
    hit->count = 2;
    hit->midis[0] = v->pitches[0];
    hit->midis[1] = v->pitches[1];
    hit->score = strength;
    v->recovery_id = 0;
    return true;
}

int acoustic_voicing_last_route(const AcousticVoicing *v) { return v ? v->last_route : 0; }
bool acoustic_voicing_poll_game(AcousticVoicing *v, const float *ring, int capacity, uint64_t total,
                                bool gate_open, AcousticVoicingHit *hit) {
    if (!v || !ring || !hit || capacity < 1) return false;
    if (acoustic_voicing_poll(v, ring, capacity, total, gate_open, hit)) {
        v->last_route = 0;
        return true;
    }
    if (poll_change(v, ring, capacity, total, gate_open, hit)) {
        v->last_route = v->voices == 1 ? 3 : 2;
        return true;
    }
    if (poll_repick(v, ring, capacity, total, gate_open, hit)) {
        v->last_route = 1;
        return true;
    }
    if (poll_harmonic_attack(v, ring, capacity, total, gate_open, hit)) {
        v->last_route = 4;
        return true;
    }
    if (poll_recovered_dyad(v, ring, capacity, total, gate_open, hit)) {
        v->last_route = 5;
        return true;
    }
    return false;
}
