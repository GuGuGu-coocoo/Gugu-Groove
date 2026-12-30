#ifndef GG_MONITOR_REVERB_H
#define GG_MONITOR_REVERB_H

/* Mono diffused feedback delay network. Householder mixing background:
 * https://signalsmith-audio.com/writing/2021/lets-write-a-reverb/
 *
 * The consumer thread owns this object. Create/prepare/destroy may allocate;
 * process/reset do not. Process returns wet sound only: the monitoring chain
 * owns its existing dry/wet and bypass ramps. room and damp are normalized
 * 0..1 parameters validated by that chain. No recognition PCM is modified. */

#include <math.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>

enum { GG_REVERB_TANK = 8, GG_REVERB_LINES = 12 };

typedef struct GGReverb {
    float *storage;
    size_t storage_length;
    double sample_rate;
    size_t offset[GG_REVERB_LINES];
    unsigned int length[GG_REVERB_LINES], cursor[GG_REVERB_LINES];
    double damp_history[GG_REVERB_TANK];
    double short_gain[GG_REVERB_TANK], gain_range[GG_REVERB_TANK];
    double gain[GG_REVERB_TANK], gain_room;
} GGReverb;

static inline void gg_reverb_reset(GGReverb *reverb) {
    if (!reverb) return;
    if (reverb->storage) memset(reverb->storage, 0, reverb->storage_length * sizeof(float));
    memset(reverb->cursor, 0, sizeof(reverb->cursor));
    memset(reverb->damp_history, 0, sizeof(reverb->damp_history));
}

/* Derive the scatter paths in seconds. The eight late paths span the room
 * with slightly staggered spacing. A geometric cascade makes the four
 * early reflections progressively closer. Round to distinct prime lengths
 * at the actual device rate to avoid short common echo periods. */
static inline unsigned int gg_reverb_path_samples(int line, double rate) {
    double ms;
    if (line < GG_REVERB_TANK) {
        double scatter = fmod((line + 1) * 0.61803398875, 1.0) - 0.5;
        ms = 23.65 + 2.1 * line + 1.1 * scatter;
    } else {
        ms = 12.5 * pow(0.74, line - GG_REVERB_TANK);
    }
    unsigned int length = (unsigned int)(ms * 0.001 * rate) | 1u;
    for (;; length += 2) {
        unsigned int divisor = 3;
        while (divisor * divisor <= length && length % divisor != 0) divisor += 2;
        if (divisor * divisor > length) return length;
    }
}

/* Rate preparation has a bounded size (under 220 KiB at 192 kHz). If an
 * allocation fails, the previous usable object is retained unchanged. */
static inline int gg_reverb_prepare(GGReverb *reverb, double sample_rate) {
    if (!reverb || !isfinite(sample_rate) || sample_rate < 8000 || sample_rate > 192000) return 0;
    if (reverb->storage && reverb->sample_rate == sample_rate) {
        gg_reverb_reset(reverb);
        return 1;
    }
    unsigned int lengths[GG_REVERB_LINES];
    size_t offsets[GG_REVERB_LINES], count = 0;
    for (int i = 0; i < GG_REVERB_LINES; ++i) {
        lengths[i] = gg_reverb_path_samples(i, sample_rate);
        offsets[i] = count;
        count += lengths[i];
    }
    float *storage = (float *)calloc(count, sizeof(float));
    if (!storage) return 0;
    free(reverb->storage);
    reverb->storage = storage;
    reverb->storage_length = count;
    reverb->sample_rate = sample_rate;
    memcpy(reverb->length, lengths, sizeof(lengths));
    memcpy(reverb->offset, offsets, sizeof(offsets));
    for (int i = 0; i < GG_REVERB_TANK; ++i) {
        double traversal = lengths[i] / sample_rate;
        /* Convert the two decay times to per-traversal feedback. Interpolate
         * between the gains while moving the room control. */
        reverb->short_gain[i] = pow(0.001, traversal / 0.64);
        reverb->gain_range[i] = pow(0.001, traversal / 5.5) - reverb->short_gain[i];
    }
    reverb->gain_room = -1;
    gg_reverb_reset(reverb);
    return 1;
}

static inline GGReverb *gg_reverb_create(double sample_rate) {
    GGReverb *reverb = (GGReverb *)calloc(1, sizeof(*reverb));
    if (reverb && !gg_reverb_prepare(reverb, sample_rate)) {
        free(reverb);
        return NULL;
    }
    return reverb;
}

static inline void gg_reverb_destroy(GGReverb *reverb) {
    if (!reverb) return;
    free(reverb->storage);
    free(reverb);
}

/* Flush values well below audibility instead of relying on an aliasing-based
 * float-bit denormal macro from the old C++ implementation. */
static inline double gg_reverb_flush(double value) {
    return fabs(value) < 1e-20 ? 0.0 : value;
}

static inline double gg_reverb_read(const GGReverb *reverb, int line) {
    return reverb->storage[reverb->offset[line] + reverb->cursor[line]];
}

static inline void gg_reverb_write(GGReverb *reverb, int line, double value) {
    unsigned int cursor = reverb->cursor[line];
    /* Ring writes already flush below the numerical noise floor. */
    reverb->storage[reverb->offset[line] + cursor] = (float)gg_reverb_flush(value);
    reverb->cursor[line] = cursor + 1 < reverb->length[line] ? cursor + 1 : 0;
}

static inline double gg_reverb_process(GGReverb *reverb, double input, double room, double damp) {
    if (!reverb || !reverb->storage) return 0;
    if (reverb->gain_room != room) {
        for (int i = 0; i < GG_REVERB_TANK; ++i)
            reverb->gain[i] = reverb->short_gain[i] + room * reverb->gain_range[i];
        reverb->gain_room = room;
    }
    static const double early_weights[] = {0.018, -0.012, 0.010, -0.006};
    static const int input_sign[GG_REVERB_TANK] = {1, 1, -1, 1, -1, -1, 1, -1};
    static const int output_sign[GG_REVERB_TANK] = {1, -1, 1, -1, 1, 1, -1, -1};
    double early = 0;
    for (int i = GG_REVERB_TANK; i < GG_REVERB_LINES; ++i) {
        double delayed = gg_reverb_read(reverb, i);
        double diffused = delayed - 0.5 * input;
        gg_reverb_write(reverb, i, input + 0.5 * diffused);
        early += delayed * early_weights[i - GG_REVERB_TANK];
        input = diffused;
    }

    const double damping = 0.45 * damp;
    double filtered[GG_REVERB_TANK], sum = 0;
    double output = 0;
    for (int i = 0; i < GG_REVERB_TANK; ++i) {
        double delayed = gg_reverb_read(reverb, i);
        filtered[i] = gg_reverb_flush(delayed + damping * (reverb->damp_history[i] - delayed));
        reverb->damp_history[i] = filtered[i];
        sum += filtered[i];
        output += delayed * output_sign[i];
    }
    /* Householder reflection couples all the delay lines with a shared sum.
     * The matrix preserves energy before the separate damping and decay. */
    double coupling = sum * (2.0 / GG_REVERB_TANK);
    double excitation = input * 0.10;
    for (int i = 0; i < GG_REVERB_TANK; ++i) {
        gg_reverb_write(reverb, i, excitation * input_sign[i] + reverb->gain[i] * (filtered[i] - coupling));
    }
    return early + output * 0.353553390593274; /* Mono projection with unit energy. */
}

#endif
