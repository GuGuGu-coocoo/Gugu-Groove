// Shared, bounded streaming frontend and causal pitch-presence model.
#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct CausalPitchTracker CausalPitchTracker;
typedef struct {
    uint64_t rows;
    double source_end_frame, rms_db;
    float logits[88]; // calibrated head-0, MIDI 21..108; >=0 means present
    bool silent;
    // Last actual source-sample index used by this row. The model's exclusive
    // source_end_frame grid edge is NOT its sample acquisition/availability.
    // Both counters are relative to create/reset; valid only when rows > 0.
    uint64_t source_last_frame;
} CausalPitchResult;
// One independent physical attack candidate per threshold crossing (MIDI 35..93).
// frame indices are relative to the tracker reset. estimate_frame uses the
// midpoint of the target cell two rows behind; source_last_frame is causal.
typedef void (*CausalOnsetVoiceCallback)(void *context, int midi, float onset_logit, float presence_logit,
                                         uint64_t estimate_frame, uint64_t source_last_frame);
// Optional. Attach before the target; the first row after a midstream enable
// seeds edge state so an already sustaining tone cannot be announced as new.
void causal_pitch_tracker_observe_onsets(CausalPitchTracker *tracker, CausalOnsetVoiceCallback observer, void *context);
CausalPitchTracker *causal_pitch_tracker_create(double sample_rate);
void causal_pitch_tracker_destroy(CausalPitchTracker *tracker);
void causal_pitch_tracker_reset(CausalPitchTracker *tracker);
// Consumer only. No allocations, files, locks, or audio device calls in feed.
// Returns number of newly computed 20ms rows; result retains the latest row.
unsigned causal_pitch_tracker_feed(CausalPitchTracker *tracker, const float *mono, size_t count);
const CausalPitchResult *causal_pitch_tracker_result(const CausalPitchTracker *tracker);
const float *causal_pitch_tracker_features(const CausalPitchTracker *tracker);

#ifdef __cplusplus
}
#endif
