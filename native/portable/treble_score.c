#include "treble_score.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

enum { MAX_N = 256, FREQUENCIES = 81 };
static const double tau = 6.2831853071795864769;
typedef struct {
    float cosine[MAX_N], sine[MAX_N];
    double cc, ss, cs;
} Sinusoid;
struct TrebleScore {
    double rate, frequency, sum_window;
    int stride, length, hop, midi, native_id, last_native_id, innovation_id, confirmations, last_best;
    uint64_t clean, target_start, native_origin, next;
    float window[MAX_N];
    Sinusoid plan[FREQUENCIES], lower[3];
};

static void prepare_sinusoid(TrebleScore *d, Sinusoid *p, double frequency) {
    double step = tau * frequency * d->stride / d->rate;
    double c = 1, s = 0, dc = cos(step), ds = sin(step);
    double mean_cosine = 0, mean_sine = 0;
    p->cc = p->ss = p->cs = 0;
    for (int j = 0; j < d->length; j++) {
        double w = d->window[j];
        p->cosine[j] = (float)(w * c);
        p->sine[j] = (float)(w * s);
        p->cc += w * c * c;
        p->ss += w * s * s;
        p->cs += w * c * s;
        mean_cosine += w * c;
        mean_sine += w * s;
        double next = c * dc - s * ds;
        s = s * dc + c * ds;
        c = next;
    }
    // The fitted intercept and quadratures must use the same centering as PCM.
    p->cc -= mean_cosine * mean_cosine / d->sum_window;
    p->ss -= mean_sine * mean_sine / d->sum_window;
    p->cs -= mean_cosine * mean_sine / d->sum_window;
}

TrebleScore *treble_score_create(double rate) {
    if (!isfinite(rate) || rate < 8000 || rate > 192000) return NULL;
    TrebleScore *d = calloc(1, sizeof(*d));
    if (!d) return NULL;
    d->rate = rate;
    d->stride = (int)ceil(rate / 8000.0);
    d->length = (int)lround(.024 * rate / d->stride);
    d->hop = (int)lround(.004 * rate);
    d->midi = -1;
    for (int j = 0; j < d->length; j++) {
        d->window[j] = (float)(.5 - .5 * cos(tau * j / (d->length - 1)));
        d->sum_window += d->window[j];
    }
    return d;
}

void treble_score_destroy(TrebleScore *d) { free(d); }

void treble_score_reset(TrebleScore *d, uint64_t clean) {
    if (!d) return;
    d->clean = d->target_start = clean;
    d->native_id = d->last_native_id = d->innovation_id = d->confirmations = 0;
    d->native_origin = d->next = 0;
}

void treble_score_target(TrebleScore *d, const int *midis, int count,
                         const float *ring, int capacity, uint64_t total) {
    (void)ring;
    (void)capacity;
    if (!d) return;
    int midi = midis && count == 1 ? midis[0] : -1;
    if (midi < 52 || midi > 95) midi = -1;
    bool changed = midi != d->midi;
    d->target_start = total;
    d->native_id = d->innovation_id = d->confirmations = 0;
    if (!changed) return;
    d->midi = midi;
    if (midi < 0) return;
    d->frequency = 440.0 * exp2((midi - 69) / 12.0);
    for (int i = 0; i < FREQUENCIES; i++)
        prepare_sinusoid(d, &d->plan[i], d->frequency * exp2((i - 40) * .05 / 12.0));
    for (int i = 0; i < 3; i++) prepare_sinusoid(d, &d->lower[i], d->frequency / (i + 2));
}

void treble_score_attack(TrebleScore *d, int id, uint64_t origin) {
    if (!d || id <= 0 || origin < d->target_start) return;
    if (d->native_id != id || d->native_origin != origin) d->innovation_id = d->confirmations = 0;
    d->native_id = id;
    d->native_origin = origin;
}

static void samples(const TrebleScore *d, const float *ring, int capacity, uint64_t end, float *x) {
    uint64_t start = end - (uint64_t)d->length * d->stride;
    double mean = 0;
    for (int i = 0; i < d->length; i++) {
        double value = 0;
        for (int k = 0; k < d->stride; k++) value += ring[(start++) % capacity];
        x[i] = (float)(value / d->stride);
        mean += x[i] * d->window[i];
    }
    mean /= d->sum_window;
    for (int i = 0; i < d->length; i++) x[i] -= (float)mean;
}

// Weighted least squares accommodates nonorthogonal quadratures in a short
// window. The score is energy, so a change of phase cannot fake a new pluck.
static double energy(const TrebleScore *d, const Sinusoid *p, const float *x, double *coefficients) {
    double c = 0, s = 0;
    for (int i = 0; i < d->length; i++) {
        c += p->cosine[i] * x[i];
        s += p->sine[i] * x[i];
    }
    double determinant = p->cc * p->ss - p->cs * p->cs;
    if (determinant < 1e-12) return 0;
    if (coefficients) {
        coefficients[0] = (p->ss * c - p->cs * s) / determinant;
        coefficients[1] = (p->cc * s - p->cs * c) / determinant;
    }
    return fmax(0, (p->ss * c * c + p->cc * s * s - 2 * p->cs * c * s) /
                       (determinant * d->sum_window));
}

static double envelope_innovation(const TrebleScore *d, const Sinusoid *plan, double hz,
                                  const float *current, const float *prior, const float *older,
                                  const float *oldest, uint64_t age, uint64_t lookback) {
    double current_fit[2], prior_fit[2], older_fit[2], oldest_fit[2];
    energy(d, plan, current, current_fit);
    energy(d, plan, prior, prior_fit);
    energy(d, plan, older, older_fit);
    energy(d, plan, oldest, oldest_fit);
    double phase = tau * hz * age / d->rate;
    double older_phase = tau * hz * (age + lookback) / d->rate;
    double oldest_phase = tau * hz * (age + 2 * lookback) / d->rate;
    double c = cos(phase), s = sin(phase), c2 = cos(older_phase), s2 = sin(older_phase);
    double c3 = cos(oldest_phase), s3 = sin(oldest_phase);
    double u = (double)age / lookback;
    double a = (u + 1) * (u + 2) * .5, b = -u * (u + 2), e = u * (u + 1) * .5;
    double predicted_c = a * (prior_fit[0] * c + prior_fit[1] * s) +
                           b * (older_fit[0] * c2 + older_fit[1] * s2) +
                           e * (oldest_fit[0] * c3 + oldest_fit[1] * s3);
    double predicted_s = a * (-prior_fit[0] * s + prior_fit[1] * c) +
                           b * (-older_fit[0] * s2 + older_fit[1] * c2) +
                           e * (-oldest_fit[0] * s3 + oldest_fit[1] * c3);
    double scale = fmax(current_fit[0] * current_fit[0] + current_fit[1] * current_fit[1],
                        fmax(prior_fit[0] * prior_fit[0] + prior_fit[1] * prior_fit[1],
                             fmax(older_fit[0] * older_fit[0] + older_fit[1] * older_fit[1],
                                  oldest_fit[0] * oldest_fit[0] + oldest_fit[1] * oldest_fit[1])));
    double dc = current_fit[0] - predicted_c, ds = current_fit[1] - predicted_s;
    return (dc * dc + ds * ds) / fmax(1e-15, scale);
}

// Equal-power opposite phases can conceal a newly struck low note. Treat
// phase innovation as a veto only when the preceding frames independently
// establish that particular subharmonic rather than a nearby low note.
static bool tracked_lower(const TrebleScore *d, const Sinusoid *plan, const float *prior,
                          const float *older, uint64_t lookback, double hz) {
    double recent[2], previous[2];
    energy(d, plan, prior, recent);
    energy(d, plan, older, previous);
    double phase = tau * hz * lookback / d->rate;
    double c = cos(phase), s = sin(phase);
    double predicted_c = previous[0] * c + previous[1] * s;
    double predicted_s = -previous[0] * s + previous[1] * c;
    double align = recent[0] * predicted_c + recent[1] * predicted_s;
    double product = (recent[0] * recent[0] + recent[1] * recent[1]) *
                     (predicted_c * predicted_c + predicted_s * predicted_s);
    return product > 1e-18 && align >= .85 * sqrt(product);
}

typedef struct {
    double current, prior, product;
} Periodicity;

// A second difference reduces an old bass without selecting or removing the
// target sinusoid. Genuine string harmonics still repeat at the same period,
// whereas a coincidental spectral maximum in a noise burst does not.
static Periodicity detail_periodicity(const TrebleScore *d, const float *x, double frequency) {
    double delay = d->rate / (d->stride * frequency);
    int lag = (int)delay;
    double fraction = delay - lag, current = 0, prior = 0, product = 0;
    for (int j = lag + 3; j < d->length; j++) {
        double a = x[j] - 2 * x[j - 1] + x[j - 2];
        int k = j - lag;
        double b = (1 - fraction) * (x[k] - 2 * x[k - 1] + x[k - 2]) +
                   fraction * (x[k - 1] - 2 * x[k - 2] + x[k - 3]);
        current += a * a;
        prior += b * b;
        product += a * b;
    }
    return (Periodicity){current, prior, product};
}

static bool periodic_attack(const TrebleScore *d, const float *current, const float *before,
                            const float *older, double frequency, double age_in_lookbacks) {
    Periodicity live = detail_periodicity(d, current, frequency);
    if (live.product >= .30 * sqrt(fmax(1e-18, live.current * live.prior))) return true;

    // An older higher string can dominate the second differences and have
    // negative correlation at the new string's period. Subtract the lag
    // statistics of the decaying background only when both pre-attack
    // windows support a stable power estimate and the residual is substantial.
    // The residual needs enough cycles to distinguish a nearby lower pitch.
    if ((double)d->length * d->stride * frequency < 7 * d->rate) return false;
    Periodicity old = detail_periodicity(d, before, frequency);
    Periodicity previous = detail_periodicity(d, older, frequency);
    double power_decay = old.current / fmax(1e-18, previous.current);
    if (power_decay < .70 || power_decay > 1.06) return false;
    double carry = pow(fmin(power_decay, 1), age_in_lookbacks);
    double power = live.current - carry * old.current;
    double lagged = live.prior - carry * old.prior;
    return power > .12 * live.current && lagged > .12 * live.prior &&
           live.product - carry * old.product >= .48 * sqrt(power * lagged);
}

bool treble_score_poll(TrebleScore *d, const float *ring, int capacity, uint64_t total,
                       bool gate, AcousticVoicingHit *hit) {
    if (!d || d->midi < 0 || !ring || !hit || capacity <= 0 || total < d->next) return false;
    d->next = total + d->hop;
    // Use the measured attack identity, including recovery attacks. Spectral
    // growth alone also occurs when old detuned strings beat against each other.
    bool native = d->native_id > 0 && d->native_id != d->last_native_id &&
                  d->native_origin >= d->target_start && total >= d->native_origin &&
                  total - d->native_origin <= (uint64_t)lround(.075 * d->rate);
    if (!native || !gate) {
        d->confirmations = 0;
        return false;
    }
    uint64_t window = (uint64_t)d->length * d->stride;
    uint64_t lookback = (uint64_t)lround(.032 * d->rate);
    uint64_t age = total - d->native_origin;
    uint64_t available = (uint64_t)capacity > window + age ? ((uint64_t)capacity - window - age) / 2 : 0;
    if (lookback > available) lookback = available;
    if (lookback < (uint64_t)lround(.012 * d->rate) || d->native_origin < d->clean + window + 2 * lookback) return false;
    // A truncated pick transient can look a semitone lower before one complete
    // coherent window has arrived. Waiting here keeps the measured source time.
    if (total < d->native_origin + window + (uint64_t)lround(.003 * d->rate)) return false;
    float current[MAX_N], prior[MAX_N], older[MAX_N], oldest[MAX_N];
    samples(d, ring, capacity, total, current);
    // Keep both reference snapshots before this attack. A late callback must
    // not turn the new note itself into the "old" spectral bed.
    samples(d, ring, capacity, d->native_origin, prior);
    samples(d, ring, capacity, d->native_origin - lookback, older);
    samples(d, ring, capacity, d->native_origin - 2 * lookback, oldest);
    if (d->innovation_id != d->native_id) {
        d->innovation_id = d->native_id;
        // Judge the attack when its first complete window arrives. A recovery
        // over predictable old tails cannot wait for a later beat to pass.
        if (envelope_innovation(d, &d->plan[40], d->frequency, current, prior, older, oldest, age, lookback) < .15) {
            d->last_native_id = d->native_id;
            return false;
        }
    }
    double fresh[FREQUENCIES], now[FREQUENCIES], before[FREQUENCIES];
    int best = 0;
    for (int i = 0; i < FREQUENCIES; i++) {
        now[i] = energy(d, &d->plan[i], current, NULL);
        before[i] = energy(d, &d->plan[i], prior, NULL);
        // Subtract the measured old spectral bed, retaining only newly grown
        // energy. An old loud bass therefore does not mask a quiet upper note.
        fresh[i] = fmax(0, now[i] - 1.10 * before[i]);
        if (fresh[i] > fresh[best]) best = i;
    }
    double novelty = fresh[best] / fmax(1e-15, now[best]);
    if (novelty < .45 || fresh[best] < 0.00000012 || abs(best - 40) > 8) {
        d->confirmations = 0;
        return false;
    }
    double competitor = 0;
    for (int i = 0; i < FREQUENCIES; i++)
        if (abs(i - 40) >= 13) competitor = fmax(competitor, fresh[i]);
    if (fresh[best] <= 1.01 * competitor) {
        d->confirmations = 0;
        return false;
    }
    // Extrapolate the pre-attack complex envelope, after rotating its prior
    // quadratures to the current frame. A slowly beating held pair is still
    // predictable even when its envelope happens to rise around a recovery event.
    double observed_frequency = d->frequency * exp2((best - 40) * .05 / 12.0);
    if (envelope_innovation(d, &d->plan[best], observed_frequency, current, prior, older, oldest, age, lookback) < .15) {
        d->confirmations = 0;
        return false;
    }
    if (!periodic_attack(d, current, prior, older, observed_frequency, (double)age / lookback)) {
        d->confirmations = 0;
        return false;
    }
    // A new lower string's octave/twelfth cannot earn a written upper note.
    // Use fresh lower energy or a phase change in a strong established lower
    // note. A steady old lower string remains eligible as background.
    for (int i = 0; i < 3; i++) {
        const Sinusoid *plan = &d->lower[i];
        double old_lower = energy(d, plan, prior, NULL);
        double live_lower = energy(d, plan, current, NULL);
        double frequency = d->frequency / (i + 2);
        if (live_lower - 1.10 * old_lower > .30 * fresh[best] ||
            (old_lower > 4.0 * fresh[best] && live_lower > .05 * fresh[best] &&
             tracked_lower(d, plan, prior, older, lookback, frequency) &&
             envelope_innovation(d, plan, frequency, current, prior, older, oldest, age, lookback) >= .15)) {
            d->confirmations = 0;
            return false;
        }
    }
    if (d->confirmations && abs(best - d->last_best) > 4) d->confirmations = 0;
    d->last_best = best;
    if (++d->confirmations < 2) return false;
    *hit = (AcousticVoicingHit){0};
    hit->count = 1;
    hit->midis[0] = d->midi;
    hit->onset_id = d->native_id;
    hit->origin = d->native_origin;
    hit->last_frame = total - 1;
    hit->score = (float)(novelty * fresh[best] / (fresh[best] + competitor));
    d->last_native_id = d->native_id;
    d->confirmations = 0;
    return true;
}
