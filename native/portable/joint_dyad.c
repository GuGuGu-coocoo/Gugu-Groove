// Score-conditioned joint pitch head, frozen at the archive SHA in the exporter.
#include "joint_dyad.h"
#include "joint_dyad_weights.h"
#include <stdlib.h>
#include <string.h>
#include <math.h>

#define FFT_SIZE 2048
#define TONES 61
#define PI 3.14159265358979323846
#define FEATURE_WIDTH 138

typedef struct JointPlan {
    float hann[2][768], re[FFT_SIZE], im[FFT_SIZE], cosine[FFT_SIZE / 2], sine[FFT_SIZE / 2];
    int reverse[FFT_SIZE], bins[TONES];
    double frac[TONES];
    int tones[2], count, masks[TONES], near[TONES], outside[TONES];
    float reference[FEATURE_WIDTH], ref_embedding[24], symbolic[26];
} JointPlan;

static float clampf(float x, float low, float high) { return x < low ? low : (x > high ? high : x); }

static JointPlan *joint_create(void) {
    JointPlan *p = calloc(1, sizeof(*p));
    if (!p)
        return NULL;
    for (int i = 0; i < FFT_SIZE; ++i) {
        int k = i, r = 0;
        for (int j = 0; j < 11; ++j) {
            r = (r << 1) | (k & 1);
            k >>= 1;
        }
        p->reverse[i] = r;
    }
    for (int i = 0; i < FFT_SIZE / 2; ++i) {
        p->cosine[i] = (float)cos(2 * PI * i / FFT_SIZE);
        p->sine[i] = (float)-sin(2 * PI * i / FFT_SIZE);
    }
    for (int s = 0; s < 2; ++s) {
        int len = 384 << s;
        for (int i = 0; i < len; ++i)
            p->hann[s][i] = (float)(.5 - .5 * cos(2 * PI * i / (len - 1)));
    }
    for (int j = 0; j < TONES; ++j) {
        double bin = 440. * pow(2., (j + 35 - 69) / 12.) * FFT_SIZE / 11025.;
        p->bins[j] = (int)bin;
        p->frac[j] = bin - p->bins[j];
    }
    return p;
}

static void joint_destroy(JointPlan *p) { free(p); }

static void spectrum(JointPlan *p) {
    for (int width = 2; width <= FFT_SIZE; width *= 2) {
        int half = width / 2, step = FFT_SIZE / width;
        for (int base = 0; base < FFT_SIZE; base += width) {
            for (int j = 0; j < half; ++j) {
                int a = base + j, b = a + half;
                float c = p->cosine[j * step], s = p->sine[j * step];
                float u = c * p->re[b] - s * p->im[b], v = c * p->im[b] + s * p->re[b];
                p->re[b] = p->re[a] - u;
                p->im[b] = p->im[a] - v;
                p->re[a] += u;
                p->im[a] += v;
            }
        }
    }
}

static int embed(JointPlan *p, const float *x, int history, float *out, float *energy) {
    for (int s = 0; s < 2; ++s) {
        const int len = 384 << s;
        double power = 0.;
        memset(p->re, 0, sizeof(p->re));
        memset(p->im, 0, sizeof(p->im));
        for (int i = 0; i < len; ++i) {
            int idx = history - len + i;
            float a = idx < 0 ? 0.f : x[idx];
            if (!isfinite(a))
                return 0;
            power += a * a;
            p->re[p->reverse[i]] = a * p->hann[s][i];
        }
        energy[s] = (float)sqrt(power / len);
        spectrum(p);
        float m[TONES], peak = 1e-6f;
        for (int j = 0; j < TONES; ++j) {
            int b = p->bins[j];
            double lo = hypot(p->re[b], p->im[b]), hi = hypot(p->re[b + 1], p->im[b + 1]);
            m[j] = (float)(lo + (hi - lo) * p->frac[j]);
            peak = fmaxf(peak, m[j]);
        }
        float lo = 1.f, hi = 0.f, near = 0.f, outside = 0.f;
        double targ_sum = 0., out_power = 0.;
        int nout = 0, nin = 0;
        for (int j = 0; j < TONES; ++j) {
            m[j] /= peak;
            out[j] = sqrtf(m[j]);
            if (p->masks[j]) {
                lo = fminf(lo, m[j]);
                hi = fmaxf(hi, m[j]);
                targ_sum += m[j];
                ++nin;
            } else if (p->near[j])
                near = fmaxf(near, m[j]);
            if (p->outside[j]) {
                outside = fmaxf(outside, m[j]);
                out_power += m[j] * m[j];
                ++nout;
            }
        }
        if (!nin)
            lo = 0.f;
        out[61] = lo;
        out[62] = nin ? (float)(targ_sum / nin) : 0;
        out[63] = hi;
        out[64] = near;
        out[65] = outside;
        out[66] = nout ? (float)(out_power / nout) : 0;
        out[67] = lo - near;
        out[68] = lo - outside;
        out += 69;
    }
    return 1;
}

static void layer(const float *x, int nx, const float *w, const float *bias, int ny, float *y, int activate) {
    memcpy(y, bias, sizeof(float) * ny);
    for (int i = 0; i < nx; ++i)
        for (int j = 0; j < ny; ++j)
            y[j] += x[i] * w[i * ny + j];
    if (activate)
        for (int j = 0; j < ny; ++j)
            y[j] = tanhf(y[j]);
}

static void standardize(float *x, int base, int n) {
    for (int i = 0; i < n; ++i)
        x[i] = clampf((x[i] - ej_mean[base + i]) / ej_scale[base + i], -8, 8);
}

// Fixed production context from the held-out dyad comparison: previous=(), technique="plain".
static void prepare_reference(JointPlan *p, const int *midis) {
    int target[128] = {0};
    p->count = 2;
    p->tones[0] = midis[0] < midis[1] ? midis[0] : midis[1];
    p->tones[1] = midis[0] < midis[1] ? midis[1] : midis[0];
    memset(p->symbolic, 0, sizeof(p->symbolic));
    for (int i = 0; i < 2; ++i) {
        target[midis[i]] = 1;
        p->symbolic[6 + midis[i] % 12] = 1.f;
    }
    p->symbolic[0] = 2.f / 6.f;
    p->symbolic[1] = p->tones[0] / 96.f;
    p->symbolic[2] = p->tones[1] / 96.f;
    p->symbolic[3] = (p->tones[1] - p->tones[0]) / 24.f;
    for (int j = 0; j < TONES; ++j) {
        int m = j + 35;
        p->masks[j] = target[m];
        p->near[j] = !target[m] && (target[m - 1] || target[m + 1]);
        p->outside[j] = 1;
        for (int t = 0; t < p->count; ++t)
            for (int h = 1; h <= 10; ++h)
                if (fabs(m - (p->tones[t] + 12. * log2(h))) <= 1.)
                    p->outside[j] = 0;
    }
    double reference[768] = {0};
    for (int t = 0; t < p->count; ++t)
        for (int h = 1; h < 10; ++h) {
            double hz = 440. * pow(2., (p->tones[t] - 69) / 12.) * h;
            if (hz >= .47 * 11025.)
                break;
            double amp = sin(.22 * PI * h) / pow(h, 1.35), phase = t * .7 + h * .19;
            for (int i = 0; i < 768; ++i) {
                double time = i / 11025.;
                reference[i] += amp * exp(-time * (2.3 + h * 1.2)) * sin(2 * PI * hz * time + phase);
            }
        }
    float wave[768], energy[2], norm[FEATURE_WIDTH];
    for (int i = 0; i < 768; ++i)
        wave[i] = (float)reference[i];
    embed(p, wave, 768, p->reference, energy);
    memcpy(norm, p->reference, sizeof(norm));
    standardize(norm, FEATURE_WIDTH, FEATURE_WIDTH);
    layer(norm, FEATURE_WIDTH, ej_ref_w, ej_ref_b, 24, p->ref_embedding, 1);
}

static float calibrate(const float *x, const float *y, int n, float v) {
    if (v <= x[0])
        return y[0];
    for (int i = 1; i < n; ++i)
        if (v <= x[i])
            return y[i - 1] + (y[i] - y[i - 1]) * (v - x[i - 1]) / (x[i] - x[i - 1]);
    return y[n - 1];
}

static int joint_infer(JointPlan *p, const float *pcm, int history, int ends_minus_due, float *raw,
                       float *calibrated) {
    if (!p || !pcm || history < 1 || !p->count || !raw || !calibrated)
        return 0;
    float audio[FEATURE_WIDTH], energy[2], score_features[32];
    float audio_embedding[24], score_embedding[12], fused[84], hidden[24], logits[6];
    if (!embed(p, pcm, history, audio, energy))
        return 0;
    memcpy(score_features, p->symbolic, sizeof(p->symbolic));
    // Last six chart features describe age, temporal energy and reference agreement.
    score_features[26] = clampf(ends_minus_due / (11025.f * .16f), -1, 1);
    score_features[27] = clampf(logf((energy[0] + 1e-6f) / (energy[1] + 1e-6f)), -3, 3);
    score_features[28] = clampf(logf(energy[0] + 1e-6f), -12, 0) / 12.f;
    score_features[29] = clampf(logf(energy[1] + 1e-6f), -12, 0) / 12.f;
    double dot = 0, audio_power = 0, reference_power = 0, absolute_difference = 0;
    for (int i = 0; i < FEATURE_WIDTH; ++i) {
        dot += audio[i] * p->reference[i];
        audio_power += audio[i] * audio[i];
        reference_power += p->reference[i] * p->reference[i];
        absolute_difference += fabsf(audio[i] - p->reference[i]);
    }
    score_features[30] = (float)(dot / fmax(sqrt(audio_power * reference_power), 1e-7));
    score_features[31] = (float)(absolute_difference / FEATURE_WIDTH);
    standardize(audio, 0, FEATURE_WIDTH);
    standardize(score_features, 2 * FEATURE_WIDTH, 32);
    layer(audio, FEATURE_WIDTH, ej_audio_w, ej_audio_b, 24, audio_embedding, 1);
    layer(score_features, 32, ej_score_w, ej_score_b, 12, score_embedding, 1);
    memcpy(fused, audio_embedding, sizeof(audio_embedding));
    memcpy(fused + 24, p->ref_embedding, sizeof(audio_embedding));
    for (int i = 0; i < 24; ++i)
        fused[48 + i] = audio_embedding[i] * fused[24 + i];
    memcpy(fused + 72, score_embedding, sizeof(score_embedding));
    layer(fused, 84, ej_fusion_w, ej_fusion_b, 24, hidden, 1);
    layer(hidden, 24, ej_readout_w, ej_readout_b, 6, logits, 0);
    float peak = logits[0], sum = 0;
    for (int i = 1; i < 6; ++i)
        peak = fmaxf(peak, logits[i]);
    for (int i = 0; i < 6; ++i) {
        logits[i] = expf(logits[i] - peak);
        sum += logits[i];
    }
    // Archived readout order places match after the five mutually exclusive errors.
    *raw = logits[5] / sum;
    *calibrated = calibrate(ej_x_dyad, ej_y_dyad, sizeof(ej_x_dyad) / sizeof(float), *raw);
    return 1;
}

// Causal rate conversion from the archived experiment. Retain one 11025 Hz
// history per armed detector, including PCM preceding the attack. An activation
// can pre-roll the existing engine ring; discontinuities never bridge histories.
enum { MODEL_RATE = 11025, MODEL_RING = 2048, MAX_INTEGER_RATE_RATIO = 32 };

struct JointDyad {
    JointPlan *model;
    double rate;
    int step, taps, active, direct_id, next_window;
    uint64_t first_clean, armed, origin, input_count, output_count;
    bool running;
    double fir[10 * MAX_INTEGER_RATE_RATIO + 1], sos[3][5], delay[3][2];
    float history[MODEL_RING], window[768];
};

JointDyad *joint_dyad_create(double rate) {
    // At 192 kHz the engine's 16384 native frames still contain all five attack windows.
    if (!isfinite(rate) || rate < MODEL_RATE || rate > 192000)
        return NULL;
    JointDyad *p = calloc(1, sizeof(*p));
    if (!p)
        return NULL;
    p->model = joint_create();
    if (!p->model) {
        free(p);
        return NULL;
    }
    p->rate = rate;
    int multiple = (int)llround(rate / MODEL_RATE);
    if (multiple <= MAX_INTEGER_RATE_RATIO && fabs(rate - multiple * MODEL_RATE) < 1e-6) {
        p->step = multiple;
        p->taps = multiple == 1 ? 1 : 10 * multiple + 1;
        if (multiple == 1)
            p->fir[0] = 1.;
        else {
            const double cutoff = .9 / multiple;
            double sum = 0.;
            for (int i = 0; i < p->taps; ++i) {
                double n = i - (p->taps - 1) * .5;
                double window = .54 - .46 * cos(2 * PI * i / (p->taps - 1));
                p->fir[i] = (n == 0 ? cutoff : sin(PI * cutoff * n) / (PI * n)) * window;
                sum += p->fir[i];
            }
            for (int i = 0; i < p->taps; ++i)
                p->fir[i] /= sum;
        }
    } else {
        // Bilinear transform of the sixth-order Butterworth poles, in the
        // same low-Q to high-Q order as scipy.signal.butter(...,output='sos').
        double k = tan(PI * fmin(4900., rate * .42) / rate), gain = 1.;
        for (int s = 0; s < 3; ++s) {
            double damping = 2 * cos((2 * s + 1) * PI / 12.);
            double den = 1. + damping * k + k * k;
            p->sos[s][0] = 1.;
            p->sos[s][1] = 2.;
            p->sos[s][2] = 1.;
            p->sos[s][3] = 2. * (k * k - 1.) / den;
            p->sos[s][4] = (1. - damping * k + k * k) / den;
            gain *= k * k / den;
        }
        for (int i = 0; i < 3; ++i)
            p->sos[0][i] *= gain;
    }
    return p;
}

void joint_dyad_destroy(JointDyad *p) {
    if (p) {
        joint_destroy(p->model);
        free(p);
    }
}

void joint_dyad_reset(JointDyad *p, uint64_t frame) {
    if (!p)
        return;
    p->first_clean = frame;
    p->armed = frame;
    p->direct_id = 0;
    p->running = false;
}

void joint_dyad_target(JointDyad *p, const int *m, int n, uint64_t frame) {
    if (!p)
        return;
    p->direct_id = 0;
    p->armed = frame;
    p->active = m && n == 2 && m[0] != m[1] && m[0] >= 35 && m[1] >= 35 && m[0] <= 95 && m[1] <= 95;
    if (!p->active) {
        p->running = false;
        return;
    }
    // Repeated dyads can reuse the reference while still requiring a new attack.
    if (p->model->count == 2 && ((m[0] == p->model->tones[0] && m[1] == p->model->tones[1]) ||
                                 (m[1] == p->model->tones[0] && m[0] == p->model->tones[1])))
        return;
    prepare_reference(p->model, m);
}

void joint_dyad_attack(JointDyad *p, int id, uint64_t origin) {
    if (!p)
        return;
    p->direct_id = (p->active && id > 0 && origin >= p->armed && origin >= p->first_clean) ? id : 0;
    p->origin = origin;
    p->next_window = 0;
}

static uint64_t input_index(JointDyad *p, uint64_t output) {
    if (p->step)
        return output * p->step;
    return (uint64_t)floor(output * p->rate / MODEL_RATE);
}

static void convert(JointDyad *p, const float *ring, int capacity, uint64_t total) {
    uint64_t oldest = total > (uint64_t)capacity ? total - capacity : 0;
    if (oldest < p->first_clean)
        oldest = p->first_clean;
    if (!p->running || p->input_count < oldest || p->input_count > total) {
        // The longest analysis window spans 70 ms. An extra 30 ms
        // establishes causal filter history when a dyad is newly armed.
        uint64_t warmup = (uint64_t)ceil(p->rate * .1);
        if (total > warmup && oldest < total - warmup)
            oldest = total - warmup;
        p->input_count = oldest;
        p->output_count = (uint64_t)ceil(oldest * (double)MODEL_RATE / p->rate);
        memset(p->delay, 0, sizeof(p->delay));
        memset(p->history, 0, sizeof(p->history));
        p->running = true;
    }
    if (p->step) {
        uint64_t index;
        while ((index = input_index(p, p->output_count)) < total) {
            double y = 0.;
            for (int j = 0; j < p->taps && (uint64_t)j <= index - oldest; ++j)
                y += p->fir[j] * ring[(index - j) % (uint64_t)capacity];
            p->history[p->output_count++ % MODEL_RING] = (float)y;
        }
    } else {
        uint64_t next = input_index(p, p->output_count);
        for (uint64_t i = p->input_count; i < total; ++i) {
            double x = ring[i % (uint64_t)capacity];
            for (int s = 0; s < 3; ++s) {
                const double *c = p->sos[s];
                double *z = p->delay[s];
                double y = c[0] * x + z[0];
                z[0] = c[1] * x - c[3] * y + z[1];
                z[1] = c[2] * x - c[4] * y;
                x = y;
            }
            if (i == next) {
                p->history[p->output_count++ % MODEL_RING] = (float)x;
                next = input_index(p, p->output_count);
            }
        }
    }
    p->input_count = total;
}

bool joint_dyad_poll(JointDyad *p, const float *ring, int capacity, uint64_t total, bool gate,
                     JointDyadHit *result) {
    if (!p || !p->active || !ring || capacity < 768 || !total || !result)
        return false;
    convert(p, ring, capacity, total);
    if (!p->direct_id || p->origin >= total || total - p->origin > (uint64_t)capacity)
        return false;
    const int ms[] = {20, 30, 40, 50, 60};
    uint64_t due = (uint64_t)nearbyint(p->origin * (double)MODEL_RATE / p->rate);
    while (p->next_window < 5) {
        int window = ms[p->next_window];
        // Match the archived round-to-nearest-even model frame grid.
        int age = (int)nearbyint(window * .001 * MODEL_RATE);
        uint64_t end = due + age;
        if (end > p->output_count)
            return false;
        ++p->next_window;
        if (!gate || p->output_count - end + 768 > MODEL_RING)
            continue;
        int n = end < 768 ? (int)end : 768;
        for (int j = 0; j < n; ++j)
            p->window[j] = p->history[(end - n + j) % MODEL_RING];
        float raw, score;
        if (joint_infer(p->model, p->window, n, age, &raw, &score) && score >= .2f) {
            *result = (JointDyadHit){p->direct_id, window, p->origin, total - 1, score, raw};
            return true;
        }
    }
    return false;
}
