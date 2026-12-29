#pragma once
#include "string_vibration_features.h"
#include "string_vibration_weights.h"
#include <stdbool.h>
#include <string.h>

// Log odds from a causal, gain-normalised waveform. All callers use the same
// 2048-sample right edge, padding *only* before stream startup/reset.
static inline double gg_vibration_logit(const float *ring, int size, int next, uint64_t used, int rate) {
    if (!ring || size < GG_VIBRATION_INPUT || next < 0 || next >= size ||
        used < 512 || (rate != 44100 && rate != 48000)) return gg_vibration_strong;
    float x[GG_VIBRATION_INPUT], f[GG_VIBRATION_DAMPING];
    const int n = used < GG_VIBRATION_INPUT ? (int)used : GG_VIBRATION_INPUT;
    const int start = (next + size - n) % size;
    const int first = n < size - start ? n : size - start;
    float *dst = x + GG_VIBRATION_INPUT - n;
    if (n < GG_VIBRATION_INPUT) memset(x, 0, (GG_VIBRATION_INPUT - n) * sizeof(float));
    memcpy(dst, ring + start, first * sizeof(float));
    if (first < n) memcpy(dst + first, ring, (n - first) * sizeof(float));
    gg_impact_features(x, rate, f);
    gg_damping_features(x, f + GG_VIBRATION_FEATURES);
    double value = gg_vibration_bias;
    for (size_t i = 0; i < sizeof(gg_vibration_roots)/sizeof(gg_vibration_roots[0]); ++i) {
        const GGVibrationNode *node = &gg_vibration_nodes[gg_vibration_roots[i]];
        while (node->column >= 0)
            node = &gg_vibration_nodes[f[node->column] <= node->value ? node->left : node->right];
        value += node->value;
    }
    return value;
}

// The companion covers D2..E6. The independent native pitch estimates
// outside this band must also survive a transient before becoming stable.
static inline bool gg_vibration_outside(int midi) {
    return midi >= 0 && (midi < 38 || midi > 88);
}

static inline bool gg_vibration_clear(const float *ring, int size, int next, uint64_t used, int rate) {
    return gg_vibration_logit(ring, size, next, used, rate) >= gg_vibration_strong;
}

// Remember only consecutive evidence for the same note on this onset. A
// decaying, admitted string need not produce another attack to remain stable.
typedef struct {
    uint64_t lo, hi;
} GGVibrationVoices;

typedef struct {
    GGVibrationVoices accepted, withheld;
    uint64_t end;
    int onset;
} GGVibrationState;

static inline void gg_vibration_add(GGVibrationVoices *v, int midi) {
    if (!gg_vibration_outside(midi) || midi > 127) return;
    if (midi < 64) v->lo |= UINT64_C(1) << midi;
    else v->hi |= UINT64_C(1) << (midi - 64);
}

static inline bool gg_vibration_blocked(const GGVibrationState *s, int midi) {
    if (!gg_vibration_outside(midi) || midi > 127) return false;
    return ((midi < 64 ? s->withheld.lo : s->withheld.hi) >> (midi & 63)) & 1;
}

static inline void gg_vibration_project(GGVibrationState *s, GGVibrationVoices voices,
                                        const float *ring, int size, int next, uint64_t used,
                                        int rate, int onset, bool active) {
    const GGVibrationVoices none = {0, 0};
    if (!active || used != s->end + 256 || s->onset != onset) s->accepted = none;
    s->end = used;
    s->onset = onset;
    s->withheld = none;
    if (!active) return;
    const GGVibrationVoices fresh = {voices.lo & ~s->accepted.lo, voices.hi & ~s->accepted.hi};
    if ((fresh.lo || fresh.hi) && !gg_vibration_clear(ring, size, next, used, rate))
        s->withheld = fresh;
    s->accepted.lo = voices.lo & ~s->withheld.lo;
    s->accepted.hi = voices.hi & ~s->withheld.hi;
}
