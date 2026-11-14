#pragma once
#include <stdbool.h>
#include <stdint.h>
#include <math.h>
#include <string.h>

enum { GG_VOICE_RELIABILITY_NOTES = 88, GG_VOICE_RELIABILITY_CAPACITY = 8 };
typedef struct {
    int midi, positive_rows, negative_rows;
    bool stable, protected_attack;
    double observed_host_seconds;
    uint64_t source_end_frame;
} GGVoiceReliabilityObservation;
typedef struct {
    double first_seen[GG_VOICE_RELIABILITY_NOTES], last_seen[GG_VOICE_RELIABILITY_NOTES];
    uint64_t last_source_end[GG_VOICE_RELIABILITY_NOTES], epoch;
    bool initialized, anchored[GG_VOICE_RELIABILITY_NOTES];
    int onset_id;
} GGVoiceReliability;

static inline void gg_voice_reliability_reset(GGVoiceReliability *state) {
    memset(state, 0, sizeof(*state));
}
// Read only actual PCM observations; cached packets cannot advance the age.
// The returned mask applies only to this public projection, never attack state.
static inline uint8_t gg_voice_reliability_mask(GGVoiceReliability *state, uint64_t epoch,
    const GGVoiceReliabilityObservation *notes, int count, bool model_available, bool model_silent, int onset_id, double onset_age) {
    if (!state->initialized || state->epoch != epoch) {
        gg_voice_reliability_reset(state); state->epoch = epoch; state->initialized = true;
    }
    if (state->onset_id != onset_id) {
        for (int i = 0; i < GG_VOICE_RELIABILITY_NOTES; ++i)
            if (!state->anchored[i]) state->last_source_end[i] = 0;
        state->onset_id = onset_id;
    }
    for (int j = 0; j < count; ++j) {
        const GGVoiceReliabilityObservation *voice = notes + j; int index = voice->midi - 21;
        if (index < 0 || index >= GG_VOICE_RELIABILITY_NOTES || !voice->source_end_frame) continue;
        if (voice->source_end_frame == state->last_source_end[index]) continue;
        if (!state->last_source_end[index] || voice->observed_host_seconds - state->last_seen[index] > .080) {
            state->first_seen[index] = voice->observed_host_seconds; state->anchored[index] = false;
        }
        if (voice->protected_attack || (model_available && !model_silent && voice->positive_rows >= 2))
            state->anchored[index] = true;
        state->last_seen[index] = voice->observed_host_seconds;
        state->last_source_end[index] = voice->source_end_frame;
    }
    if (!model_available || model_silent || (onset_age >= 0 && onset_age <= .160)) return 0;
    uint8_t rejected = 0;
    for (int j = 0; j < count; ++j) {
        const GGVoiceReliabilityObservation *voice = notes + j; int index = voice->midi - 21;
        if (index < 0 || index >= GG_VOICE_RELIABILITY_NOTES || !voice->stable || voice->protected_attack || state->anchored[index] ||
            voice->negative_rows < 3 || !state->last_source_end[index] ||
            state->last_seen[index] - state->first_seen[index] < .080) continue;
        for (int k = 0; k < count; ++k) {
            const GGVoiceReliabilityObservation *lower = notes + k;
            if (!lower->stable || lower->midi >= voice->midi || lower->positive_rows < 2) continue;
            double ratio = pow(2, (voice->midi - lower->midi) / 12.0), harmonic = round(ratio);
            if (harmonic >= 2 && harmonic <= 12 && fabs(1200 * log2(ratio / harmonic)) < 35) {
                rejected |= (uint8_t)(1U << j); break;
            }
        }
    }
    return rejected;
}
