#pragma once
/* SERENE: causal, mono guitar monitor denoiser. All state belongs to one pedal.
 * Only control-side create/destroy may allocate. The audio consumer handles
 * parameter changes, capture, processing and clearing the stream. */
#if defined(__APPLE__) && !defined(GUGU_PORTABLE_DSP)
#include <Accelerate/Accelerate.h>
#else
#include "accelerate_compat.h"
#endif
#include <math.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

enum {
    GG_DENOISER_LOG = 9,
    GG_DENOISER_FRAME = 1 << GG_DENOISER_LOG,
    GG_DENOISER_BINS = GG_DENOISER_FRAME / 2 + 1,
    GG_DENOISER_HOP = GG_DENOISER_FRAME / 8
};

typedef struct {
    uint32_t rate, latency, hop, learn_serial;
    uint64_t learn_remaining;
    int adaptive, has_profile, tracking;
    double reduction_db, sensitivity_db, protection;
    double noise_power, learning_energy, input_power, meter_step, quiet_threshold;
    uint32_t quiet_samples, profile_frames;
    float floor_gain, noise_scale, average_step, release_step, tracking_step;
    FFTSetup fft;
    uint32_t cursor;
    float window[GG_DENOISER_FRAME];
    float input[GG_DENOISER_FRAME], output[GG_DENOISER_FRAME];
    float real[GG_DENOISER_FRAME], imag[GG_DENOISER_FRAME];
    float profile[GG_DENOISER_BINS], power[GG_DENOISER_BINS];
    float average[GG_DENOISER_BINS], presence[GG_DENOISER_BINS];
} GGDenoiser;

static inline void gg_denoiser_load(GGDenoiser *s) {
    s->floor_gain = (float)pow(10.0, -s->reduction_db / 20.0);
    s->noise_scale = (float)pow(10.0, s->sensitivity_db / 10.0);
    const double hop_time = (double)s->hop / s->rate;
    s->release_step = (float)(1.0 - exp(-hop_time / (0.006 + 0.027 * s->protection)));
}

static inline GGDenoiser *gg_denoiser_create(double rate) {
    if (!isfinite(rate) || rate < 8000 || rate > 192000 || rate != floor(rate)) return NULL;
    GGDenoiser *s = (GGDenoiser *)calloc(1, sizeof(*s));
    if (!s) return NULL;
    s->fft = vDSP_create_fftsetup(GG_DENOISER_LOG, kFFTRadix2);
    if (!s->fft) { free(s); return NULL; }
    s->rate = (uint32_t)rate;
    s->latency = GG_DENOISER_FRAME;
    s->hop = GG_DENOISER_HOP;
    s->meter_step = 1.0 - exp(-1.0 / (0.020 * rate));
    s->average_step = (float)(1.0 - exp(-(double)s->hop / (0.018 * rate)));
    s->tracking_step = (float)(1.0 - exp(-(double)s->hop / (1.5 * rate)));
    s->reduction_db = 18;
    s->protection = 0.75;
    gg_denoiser_load(s);
    for (int i = 0; i < GG_DENOISER_FRAME; ++i)
        s->window[i] = (float)(0.5 - 0.5 * cos(6.283185307179586 * i / GG_DENOISER_FRAME));
    return s;
}

static inline void gg_denoiser_destroy(GGDenoiser *s) {
    if (!s) return;
    vDSP_destroy_fftsetup(s->fft);
    free(s);
}

static inline void gg_denoiser_forget(GGDenoiser *s) {
    s->has_profile = s->tracking = 0;
    s->learn_remaining = s->quiet_samples = s->profile_frames = 0;
    s->learning_energy = s->noise_power = 0;
    memset(s->profile, 0, sizeof(s->profile));
}

static inline void gg_denoiser_clear_stream(GGDenoiser *s) {
    if (!s) return;
    if (s->learn_remaining) gg_denoiser_forget(s);
    s->tracking = 0;
    s->cursor = s->quiet_samples = 0;
    s->input_power = 0;
    memset(s->input, 0, sizeof(s->input));
    memset(s->output, 0, sizeof(s->output));
    memset(s->average, 0, sizeof(s->average));
    memset(s->presence, 0, sizeof(s->presence));
}

static inline void gg_denoiser_configure(GGDenoiser *s, double reduction_db,
        double sensitivity_db, double protection, int adaptive, uint32_t learn_serial) {
    if (!s) return;
    if (s->reduction_db != reduction_db || s->sensitivity_db != sensitivity_db ||
            s->protection != protection) {
        s->reduction_db = reduction_db;
        s->sensitivity_db = sensitivity_db;
        s->protection = protection;
        gg_denoiser_load(s);
    }
    s->adaptive = adaptive;
    if (!adaptive) s->tracking = s->quiet_samples = 0;
    if (s->learn_serial == learn_serial) return;
    s->learn_serial = learn_serial;
    if (!learn_serial) return; /* Presets carry no capture request. */
    gg_denoiser_forget(s);
    s->learn_remaining = 2u * s->rate;
}

/* A short peak opens the pick immediately. Sustained harmonics keep their bins
 * open with less evidence. Release follows protection, never a note timer. */
static inline float gg_denoiser_open(float ratio, float threshold) {
    float residual = threshold / fmaxf(threshold, ratio);
    return 1.0f - residual * residual * residual;
}

static inline void gg_denoiser_mask(GGDenoiser *s) {
    const float protect = (float)s->protection;
    /* A single noisy bin is less convincing in an otherwise quiet frame.
     * Reduce the extra margin continuously as the instrument comes in. */
    float quiet = (float)fmax(0, 1.0 - s->input_power / s->quiet_threshold);
    float sustain_threshold = 4.5f - 2.2f * protect + 7.0f * quiet * quiet;
    float pick_threshold = 21.0f - 15.0f * protect + 35.0f * quiet * quiet;
    for (int k = 0; k < GG_DENOISER_BINS; ++k) {
        float p = s->power[k];
        float noise = s->profile[k];
        if (s->tracking) {
            /* Limit how much a quiet, narrow ringing note can teach one bin. */
            float observed = fminf(p, 6.0f * noise + 1e-16f);
            s->profile[k] += s->tracking_step * (observed - noise);
        }
        float scale = 1.0f / (noise * s->noise_scale + 1e-18f);
        s->average[k] += s->average_step * (p - s->average[k]);
        float tone = gg_denoiser_open(s->average[k] * scale, sustain_threshold);
        float attack = gg_denoiser_open(p * scale, pick_threshold);
        float voice = fmaxf(tone, attack);
        s->presence[k] = fmaxf(voice, s->presence[k] + s->release_step * (voice - s->presence[k]));
    }
    for (int k = 0; k < GG_DENOISER_BINS; ++k) {
        /* Preserve the skirts of a pitched peak between FFT bins. */
        float left = s->presence[k > 0 ? k - 1 : k];
        float right = s->presence[k + 1 < GG_DENOISER_BINS ? k + 1 : k];
        float presence = fmaxf(s->presence[k], 0.58f * protect * fmaxf(left, right));
        float gain = s->floor_gain + (1.0f - s->floor_gain) * presence;
        s->real[k] *= gain;
        s->imag[k] *= gain;
        if (k > 0 && k < GG_DENOISER_FRAME / 2) {
            s->real[GG_DENOISER_FRAME - k] = s->real[k];
            s->imag[GG_DENOISER_FRAME - k] = -s->imag[k];
        }
    }
}

static inline void gg_denoiser_frame(GGDenoiser *s) {
    enum { N = GG_DENOISER_FRAME };
    if (s->learn_remaining) {
        /* Never include samples from before the capture command. */
        if (2u * s->rate - s->learn_remaining < N) return;
    } else if (!s->has_profile) return;
    for (int i = 0; i < N; ++i)
        s->real[i] = s->input[(s->cursor + i) & (N - 1)] * s->window[i];
    memset(s->imag, 0, sizeof(s->imag));
    DSPSplitComplex z = {s->real, s->imag};
    vDSP_fft_zip(s->fft, &z, 1, GG_DENOISER_LOG, FFT_FORWARD);
    for (int k = 0; k < GG_DENOISER_BINS; ++k)
        s->power[k] = s->real[k] * s->real[k] + s->imag[k] * s->imag[k];
    if (s->learn_remaining) {
        const float step = 1.0f / ++s->profile_frames;
        for (int k = 0; k < GG_DENOISER_BINS; ++k)
            s->profile[k] += step * (s->power[k] - s->profile[k]);
        return;
    }
    gg_denoiser_mask(s);
    vDSP_fft_zip(s->fft, &z, 1, GG_DENOISER_LOG, FFT_INVERSE);
    /* Both FFTs are unnormalised. Eight squared periodic Hann windows sum
     * to three. Store only the residual so a new profile fades in from dry. */
    for (int i = 0; i < N; ++i) {
        uint32_t j = (s->cursor + i) & (N - 1);
        s->output[j] += (s->real[i] * (1.0f / N) - s->input[j] * s->window[i]) *
                        (s->window[i] / 3.0f);
    }
}

static inline double gg_denoiser_process(GGDenoiser *s, double sample) {
    if (!s) return sample;
    const float dry = s->input[s->cursor];
    const float residual = s->output[s->cursor];
    s->input[s->cursor] = (float)sample;
    s->output[s->cursor] = 0;
    s->cursor = (s->cursor + 1) & (GG_DENOISER_FRAME - 1);
    s->input_power += s->meter_step * (sample * sample - s->input_power);
    int learning = s->learn_remaining != 0;
    if (learning) {
        s->learning_energy += sample * sample;
        if (--s->learn_remaining == 0) {
            s->noise_power = s->learning_energy / (2.0 * s->rate);
            s->quiet_threshold = fmax(s->noise_power * 4, 1e-14);
            s->has_profile = s->profile_frames > 0;
            memset(s->average, 0, sizeof(s->average));
            memset(s->presence, 0, sizeof(s->presence));
        }
    } else if (s->adaptive && s->has_profile) {
        if (s->input_power > s->quiet_threshold) s->quiet_samples = 0;
        else if (s->quiet_samples < s->rate) ++s->quiet_samples;
        s->tracking = s->quiet_samples >= s->rate / 2;
    }
    if ((s->cursor & (GG_DENOISER_HOP - 1)) == 0) gg_denoiser_frame(s);
    return learning || !s->has_profile || s->reduction_db <= 0 ? dry : dry + residual;
}

static inline void gg_denoiser_process_block(GGDenoiser *s, const double *input,
                                              double *output, size_t count) {
    for (size_t i = 0; i < count; ++i) output[i] = gg_denoiser_process(s, input[i]);
}
