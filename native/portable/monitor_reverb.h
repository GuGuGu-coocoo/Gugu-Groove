#ifndef GG_MONITOR_REVERB_H
#define GG_MONITOR_REVERB_H

/* Mono adaptation of the original public-domain Freeverb by Jezar at
 * Dreampoint (June 2000). Original notice and pinned sources are retained in
 * native/third_party/freeverb/. This is not the later Freeverb3 library.
 *
 * The consumer thread owns this object. Create/prepare/destroy may allocate;
 * process/reset do not. Process returns wet sound only: the monitoring chain
 * owns its existing dry/wet and bypass ramps. room and damp are normalized
 * 0..1 parameters validated by that chain. No recognition PCM is modified. */

#include <math.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>

enum { GG_REVERB_COMBS = 8, GG_REVERB_DIFFUSERS = 4, GG_REVERB_LINES = 12 };

typedef struct GGReverb {
    float *storage;
    size_t storage_length;
    double sample_rate;
    size_t offset[GG_REVERB_LINES];
    unsigned int length[GG_REVERB_LINES], cursor[GG_REVERB_LINES];
    double damp_history[GG_REVERB_COMBS];
} GGReverb;

static inline void gg_reverb_reset(GGReverb *reverb) {
    if (!reverb) return;
    if (reverb->storage) memset(reverb->storage, 0, reverb->storage_length * sizeof(float));
    memset(reverb->cursor, 0, sizeof(reverb->cursor));
    memset(reverb->damp_history, 0, sizeof(reverb->damp_history));
}

/* Rate preparation has a bounded size (under 220 KiB at 192 kHz). If an
 * allocation fails, the previous usable object is retained unchanged. */
static inline int gg_reverb_prepare(GGReverb *reverb, double sample_rate) {
    static const unsigned int tuning[GG_REVERB_LINES] = {
        1116, 1188, 1277, 1356, 1422, 1491, 1557, 1617, 556, 441, 341, 225
    };
    if (!reverb || !isfinite(sample_rate) || sample_rate < 8000 || sample_rate > 192000) return 0;
    if (reverb->storage && reverb->sample_rate == sample_rate) {
        gg_reverb_reset(reverb);
        return 1;
    }
    unsigned int lengths[GG_REVERB_LINES];
    size_t offsets[GG_REVERB_LINES], count = 0;
    for (int i = 0; i < GG_REVERB_LINES; ++i) {
        unsigned int length = (unsigned int)lround(tuning[i] * sample_rate / 44100.0);
        lengths[i] = length > 0 ? length : 1;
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

static inline double gg_reverb_process(GGReverb *reverb, double input, double room, double damp) {
    if (!reverb || !reverb->storage) return 0;
    const double feedback = 0.7 + 0.28 * room;
    const double damping = 0.4 * damp;
    const double excitation = input * 0.015;
    double output = 0;
    for (int i = 0; i < GG_REVERB_COMBS; ++i) {
        float *line = reverb->storage + reverb->offset[i];
        const unsigned int cursor = reverb->cursor[i];
        const double delayed = gg_reverb_flush(line[cursor]);
        const double filtered = gg_reverb_flush(delayed * (1.0 - damping) + reverb->damp_history[i] * damping);
        reverb->damp_history[i] = filtered;
        line[cursor] = (float)gg_reverb_flush(excitation + feedback * filtered);
        reverb->cursor[i] = cursor + 1 < reverb->length[i] ? cursor + 1 : 0;
        output += delayed;
    }
    /* Preserve the original four Freeverb diffuser recurrences and their
     * 0.5 feedback. These are the original allpass-like sections, rather than
     * a claim that their optimized transfer function is a unity-gain allpass. */
    for (int i = GG_REVERB_COMBS; i < GG_REVERB_LINES; ++i) {
        float *line = reverb->storage + reverb->offset[i];
        const unsigned int cursor = reverb->cursor[i];
        const double delayed = gg_reverb_flush(line[cursor]);
        line[cursor] = (float)gg_reverb_flush(output + delayed * 0.5);
        output = delayed - output;
        reverb->cursor[i] = cursor + 1 < reverb->length[i] ? cursor + 1 : 0;
    }
    return output;
}

#endif
