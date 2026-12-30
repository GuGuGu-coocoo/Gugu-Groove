#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

const char *causal_pitch_model_version(void);
typedef struct CausalPitchTracker CausalPitchTracker;
typedef struct {
    uint64_t rows;
    double source_end_frame, rms_db;
    float logits[88];
    bool silent;
    uint64_t source_last_frame;
} CausalPitchResult;
typedef void (*CausalOnsetVoiceCallback)(void *context, int midi, float onset_logit, float presence_logit,
                                         uint64_t estimate_frame, uint64_t source_last_frame);
void causal_pitch_tracker_observe_onsets(CausalPitchTracker *tracker, CausalOnsetVoiceCallback observer, void *context);
CausalPitchTracker *causal_pitch_tracker_create(double sample_rate);
void causal_pitch_tracker_destroy(CausalPitchTracker *tracker);
void causal_pitch_tracker_reset(CausalPitchTracker *tracker);
unsigned causal_pitch_tracker_feed(CausalPitchTracker *tracker, const float *mono, size_t count);
const CausalPitchResult *causal_pitch_tracker_result(const CausalPitchTracker *tracker);
const float *causal_pitch_tracker_features(const CausalPitchTracker *tracker);

#ifdef __cplusplus
}
#endif
