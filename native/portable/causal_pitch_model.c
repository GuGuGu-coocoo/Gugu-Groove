// Native implementation of the reviewed MIT JIT-MPE S causal head-0 graph.
// Weight provenance and attribution are retained beside the generated artifact.
#include "causal_pitch_model.h"
#include "vector_dispatch.h"
#include "causal_pitch_weights.h"
#include "causal_onset_weights.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>
#if defined(__APPLE__) && !defined(GUGU_PORTABLE_DSP)
#include <Accelerate/Accelerate.h>
#endif

enum { BANDS = 300, CHANNELS = 24, NOTES = 88, WIDTH = 64, LAYERS = 8, ROWS = 2 * LAYERS + 1 };
struct CausalPitchModel {
    // Two complete history frames plus one working row. After the temporal
    // convolution, its oldest input can hold the next layer's output.
    float rows[ROWS][CHANNELS * BANDS];
    float hidden[NOTES][WIDTH];
    float depth[CHANNELS * BANDS];
    float gathered[NOTES][WIDTH], rank[NOTES][16];
    float encoded[NOTES][WIDTH];
#if defined(__APPLE__) && !defined(GUGU_PORTABLE_DSP)
    float input_gates[NOTES][3 * WIDTH], hidden_gates[NOTES][3 * WIDTH];
#endif
    unsigned cursor;
};

static float sigmoid(float x) { return 1.0f / (1.0f + expf(-x)); }
static float dot(const float *a, const float *b, size_t count) {
    float sum = 0;
    for (size_t i = 0; i < count; ++i) sum += a[i] * b[i];
    return sum;
}

CausalPitchModel *causal_pitch_model_create(void) { return calloc(1, sizeof(CausalPitchModel)); }
void causal_pitch_model_destroy(CausalPitchModel *m) { free(m); }
void causal_pitch_model_reset(CausalPitchModel *m) { if (m) memset(m, 0, sizeof(*m)); }
const char *causal_pitch_model_version(void) { return "jit-mpe-S-s3-native-head0-v1"; }

GG_INLINE void model_step(CausalPitchModel *m, const float features[600], float logits[88]) {
    if (!m || !features || !logits) return;
    float *current = m->rows[m->cursor];
    for (int i = 0; i < 600; ++i)
        current[i] = (features[i] - cmp_encoder_affine_mean[i]) / cmp_encoder_affine_std[i];
    const float *depth_weights[] = {NULL, cmp_encoder_layers_1_dw_weight, cmp_encoder_layers_2_dw_weight,
        cmp_encoder_layers_3_dw_weight, cmp_encoder_layers_4_dw_weight, cmp_encoder_layers_5_dw_weight,
        cmp_encoder_layers_6_dw_weight, cmp_encoder_layers_7_dw_weight};
    const float *depth_bias[] = {NULL, cmp_encoder_layers_1_dw_bias, cmp_encoder_layers_2_dw_bias,
        cmp_encoder_layers_3_dw_bias, cmp_encoder_layers_4_dw_bias, cmp_encoder_layers_5_dw_bias,
        cmp_encoder_layers_6_dw_bias, cmp_encoder_layers_7_dw_bias};
    const float *point_weights[] = {NULL, cmp_encoder_layers_1_pw_weight, cmp_encoder_layers_2_pw_weight,
        cmp_encoder_layers_3_pw_weight, cmp_encoder_layers_4_pw_weight, cmp_encoder_layers_5_pw_weight,
        cmp_encoder_layers_6_pw_weight, cmp_encoder_layers_7_pw_weight};
    const float *point_bias[] = {NULL, cmp_encoder_layers_1_pw_bias, cmp_encoder_layers_2_pw_bias,
        cmp_encoder_layers_3_pw_bias, cmp_encoder_layers_4_pw_bias, cmp_encoder_layers_5_pw_bias,
        cmp_encoder_layers_6_pw_bias, cmp_encoder_layers_7_pw_bias};
    for (int layer = 0; layer < LAYERS; ++layer) {
        int inputs = layer ? CHANNELS : 2;
        int dilation = layer < 2 ? 1 : 1 << (layer - 1);
        unsigned oldest = (m->cursor + 1) % ROWS; // cursor - 2 * LAYERS
        float *next = m->rows[oldest];
        const float *past[] = {next, m->rows[(m->cursor + ROWS - LAYERS) % ROWS], current};
        for (int channel = 0; channel < CHANNELS; ++channel) {
            float *depth = m->depth + channel * BANDS;
            for (int band = 0; band < BANDS; ++band)
                depth[band] = layer ? depth_bias[layer][channel] : cmp_encoder_layers_0_bias[channel];
            for (int input = layer ? channel : 0; input < (layer ? channel + 1 : inputs); ++input) {
                for (int time = 0; time < 3; ++time) for (int tap = 0; tap < 7; ++tap) {
                        int shift = (tap - 3) * dilation;
                        int first = shift < 0 ? -shift : 0, last = shift > 0 ? BANDS - shift : BANDS;
                        int weight = layer ? channel * 21 + time * 7 + tap
                                           : ((channel * 2 + input) * 3 + time) * 7 + tap;
                        float scale = layer ? depth_weights[layer][weight] : cmp_encoder_layers_0_weight[weight];
                        const float *values = past[time] + input * BANDS;
                        GG_WIDE_LOOP
                        for (int band = first; band < last; ++band) depth[band] += values[band + shift] * scale;
                }
            }
        }
        for (int channel = 0; channel < CHANNELS; ++channel) {
            float *output = next + channel * BANDS;
            if (layer) {
                for (int band = 0; band < BANDS; ++band) output[band] = point_bias[layer][channel];
                for (int input = 0; input < CHANNELS; ++input) {
                    float scale = point_weights[layer][channel * CHANNELS + input];
                    const float *values = m->depth + input * BANDS;
                    GG_WIDE_LOOP
                    for (int band = 0; band < BANDS; ++band) output[band] += scale * values[band];
                }
            }
            const float *values = layer ? output : m->depth + channel * BANDS;
            for (int band = 0; band < BANDS; ++band)
                output[band] = fmaxf(0, values[band]) + (layer ? current[channel * BANDS + band] : 0);
        }
        current = next;
        m->cursor = oldest;
    }
    for (int note = 0; note < NOTES; ++note) {
        float *gather = m->gathered[note];
        for (int feature = 0; feature < WIDTH; ++feature)
            gather[feature] = cmp_encoder_gather_bias[feature] + cmp_encoder_note_bias[note * WIDTH + feature];
        for (int harmonic = 0; harmonic < 18; ++harmonic) {
            int band = cmp_harmonic_bands[harmonic] + 3 * note;
            if (band < 0 || band >= BANDS) continue;
            for (int channel = 0; channel < CHANNELS; ++channel) {
                float scale = current[channel * BANDS + band];
                const float *weights = cmp_encoder_gather_weight + (harmonic * CHANNELS + channel) * WIDTH;
                GG_WIDE_LOOP
                for (int feature = 0; feature < WIDTH; ++feature) gather[feature] += scale * weights[feature];
            }
        }
        for (int feature = 0; feature < WIDTH; ++feature) gather[feature] = fmaxf(0, gather[feature]);
    }
    static const int offsets[15] = {0, 1, -1, 2, -2, 5, -5, 7, -7, 12, -12, 19, -19, 24, -24};
    for (int note = 0; note < NOTES; ++note) {
        for (int rank = 0; rank < 16; ++rank) m->rank[note][rank] = cmp_encoder_interval_bias[rank];
        for (int offset = 0; offset < 15; ++offset) {
            int other = note + offsets[offset];
            if (other < 0 || other >= NOTES) continue;
            for (int feature = 0; feature < WIDTH; ++feature) {
                const float *weights = cmp_encoder_interval_weight + (offset * WIDTH + feature) * 16;
                float scale = m->gathered[other][feature];
                for (int rank = 0; rank < 16; ++rank) m->rank[note][rank] += scale * weights[rank];
            }
        }
        for (int rank = 0; rank < 16; ++rank) m->rank[note][rank] = fmaxf(0, m->rank[note][rank]);
    }
    for (int note = 0; note < NOTES; ++note) {
        float *encoded = m->encoded[note], mean = 0, variance = 0;
        for (int feature = 0; feature < WIDTH; ++feature) {
            encoded[feature] = m->gathered[note][feature] + cmp_encoder_interval_out_bias[feature]
                + dot(cmp_encoder_interval_out_weight + feature * 16, m->rank[note], 16);
            mean += encoded[feature] / WIDTH;
        }
        for (int feature = 0; feature < WIDTH; ++feature) {
            float difference = encoded[feature] - mean;
            variance += difference * difference / WIDTH;
        }
        float inverse = 1 / sqrtf(variance + 1e-5f);
        for (int feature = 0; feature < WIDTH; ++feature)
            encoded[feature] = (encoded[feature] - mean) * inverse * cmp_encoder_norm_weight[feature] + cmp_encoder_norm_bias[feature];
    }
#if defined(__APPLE__) && !defined(GUGU_PORTABLE_DSP)
    cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasNoTrans, NOTES, 3 * WIDTH, WIDTH,
        1, m->encoded[0], WIDTH, cmp_gru_weight_ih_l0, 3 * WIDTH, 0, m->input_gates[0], 3 * WIDTH);
    cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasNoTrans, NOTES, 3 * WIDTH, WIDTH,
        1, m->hidden[0], WIDTH, cmp_gru_weight_hh_l0, 3 * WIDTH, 0, m->hidden_gates[0], 3 * WIDTH);
#endif
    for (int note = 0; note < NOTES; ++note) {
#if defined(__APPLE__) && !defined(GUGU_PORTABLE_DSP)
        float *input_gates = m->input_gates[note], *hidden_gates = m->hidden_gates[note];
#else
        const float *encoded = m->encoded[note];
        float input_gates[192], hidden_gates[192];
        memset(input_gates, 0, sizeof(input_gates));
        memset(hidden_gates, 0, sizeof(hidden_gates));
        for (int feature = 0; feature < WIDTH; ++feature) {
            const float *input_weights = cmp_gru_weight_ih_l0 + feature * 192;
            const float *hidden_weights = cmp_gru_weight_hh_l0 + feature * 192;
            GG_WIDE_LOOP
            for (int gate = 0; gate < 192; ++gate) {
                input_gates[gate] += input_weights[gate] * encoded[feature];
                hidden_gates[gate] += hidden_weights[gate] * m->hidden[note][feature];
            }
        }
#endif
        for (int gate = 0; gate < 192; ++gate) {
            input_gates[gate] += cmp_gru_bias_ih_l0[gate];
            hidden_gates[gate] += cmp_gru_bias_hh_l0[gate];
        }
        for (int feature = 0; feature < WIDTH; ++feature) {
            float reset = sigmoid(input_gates[feature] + hidden_gates[feature]);
            float update = sigmoid(input_gates[WIDTH + feature] + hidden_gates[WIDTH + feature]);
            float candidate = tanhf(input_gates[2 * WIDTH + feature] + reset * hidden_gates[2 * WIDTH + feature]);
            m->hidden[note][feature] = (1 - update) * candidate + update * m->hidden[note][feature];
        }
        logits[note] = dot(cmp_presence_weight, m->hidden[note], WIDTH) + cmp_presence_bias[0]
            + cmp_note_presence_bias[note] + cmp_calibration[note];
    }
}

#ifdef GG_AVX2
GG_AVX2 static void model_step_avx2(CausalPitchModel *m, const float *features, float *logits) {
    model_step(m, features, logits);
}
#endif

void causal_pitch_model_step(CausalPitchModel *m, const float features[600], float logits[88]) {
#ifdef GG_AVX2
    if (gg_has_avx2()) {
        model_step_avx2(m, features, logits);
        return;
    }
#endif
    model_step(m, features, logits);
}

void causal_pitch_model_onset_logits(const CausalPitchModel *model, float logits[88]) {
    for (int n = 0; n < NOTES; ++n) {
        float value = jit_onset_bias[n];
        for (int j = 0; j < WIDTH; ++j) value += jit_onset_weight[n * WIDTH + j] * model->hidden[n][j];
        logits[n] = value;
    }
}
