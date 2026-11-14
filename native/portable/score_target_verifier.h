// Causal, score-conditioned acoustic observations. Presence never authorizes
// an attack. Target changes and score times never reset the PCM onset clock.
#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define SCORE_TARGET_FEATURE_VERSION 1u
#define SCORE_TARGET_FEATURES 32u
#define SCORE_TARGET_V1_MASK UINT32_C(0x0fffffff)
#define SCORE_TARGET_V2_MASK UINT32_C(0xffffffff)
#define SCORE_TARGET_MAX_VOICES 6u
#define SCORE_TARGET_HOP 256u
#define SCORE_TARGET_MIDI_MIN 35
#define SCORE_TARGET_MIDI_MAX 95

typedef struct ScoreTargetVerifier ScoreTargetVerifier;
typedef struct ScoreTargetPlan ScoreTargetPlan;

typedef struct {
    uint64_t end_frame, onset_id, onset_frame;
    bool ready, onset_context_ready, gate_open;
} ScoreTargetContext;

typedef enum {
    ST_COUNT, ST_LOWEST_MIDI, ST_PITCH_SPAN, ST_RMS_DB, ST_TONALITY,
    ST_SHORT_LONG_RMS_RATIO, ST_PARTIAL_LEVEL_MIN, ST_PARTIAL_LEVEL_MEAN,
    ST_SUPPORT_MIN, ST_SUPPORT_MEAN, ST_CONTRAST_MIN, ST_CONTRAST_MEAN,
    ST_FUNDAMENTAL_LEVEL_MIN, ST_FUNDAMENTAL_LEVEL_MEAN, ST_SHARED_PARTIAL_FRACTION,
    ST_UNEXPLAINED_POWER_FRACTION, ST_COMPETITOR_PEAK_RATIO,
    ST_FOREIGN_POSITIVE_FLUX_FRACTION, ST_TARGET_POSITIVE_FLUX_FRACTION,
    ST_LONG_GROWTH_MIN, ST_LONG_GROWTH_MEAN, ST_FUNDAMENTAL_GROWTH_MIN,
    ST_FUNDAMENTAL_GROWTH_MEAN, ST_SHORT_GROWTH_MIN, ST_SHORT_GROWTH_MEAN,
    ST_RMS_GROWTH, ST_ONSET_SUPPORT_MIN, ST_ONSET_SUPPORT_MEAN,
    ST_LOO_DELTA_MIN, ST_LOO_DELTA_MEAN, ST_FULL_WAVE_FIT, ST_LOO_DELTA_MAX
} ScoreTargetFeature;

typedef struct {
    float values[SCORE_TARGET_FEATURES];
    float voice_support[SCORE_TARGET_MAX_VOICES];
    float voice_onset_support[SCORE_TARGET_MAX_VOICES];
    float voice_loo_delta[SCORE_TARGET_MAX_VOICES];
    uint64_t end_frame;       // Exclusive, actual PCM availability frontier.
    uint64_t last_frame;      // end_frame-1, never a score or estimate frontier.
    uint64_t onset_id;        // Independent portable_onset_detector identity.
    uint64_t onset_frame;     // Actual detector's source estimate, zero-based.
    uint32_t feature_version, feature_mask, target_count;
    bool ready, onset_context_ready, gate_open;
} ScoreTargetFeatures;

typedef struct {
    float bias;
    float weight[SCORE_TARGET_FEATURES];
    float mean[SCORE_TARGET_FEATURES];
    float inverse_std[SCORE_TARGET_FEATURES];
} ScoreTargetLinearHead;

typedef struct {
    uint32_t feature_version, feature_mask;
    ScoreTargetLinearHead presence, fresh;
} ScoreTargetHeads;

typedef struct {
    float presence_threshold, fresh_threshold;
    float competitor_limit, minimum_onset_support;
    uint32_t confirmation_hops, minimum_attack_samples;
    float early_presence_threshold, early_fresh_threshold;
    float early_competitor_limit, early_minimum_onset_support, early_minimum_loo;
} ScoreTargetPolicy;

typedef struct {
    ScoreTargetFeatures features;
    uint64_t target_revision, attack_id, attack_source_frame;
    float presence_probability, fresh_probability, presence_logit, fresh_logit;
    bool model_ready, presence, fresh, open_rival, candidate, pending;
    bool attack, early;       // attack is a once-only new independent identity.
    uint32_t stage;           // 1=V1, 2=V2(+LOO), 3=V3(conditional early).
} ScoreTargetReadout;

// Creation/plan preparation allocate; steady feed/query do not allocate.
// rate is the original PCM rate. Both windows are actual past 2048/4096 samples.
ScoreTargetVerifier *score_target_create(double rate);
void score_target_destroy(ScoreTargetVerifier *verifier);
void score_target_reset(ScoreTargetVerifier *verifier);
ScoreTargetPlan *score_target_plan_create(double rate, const int32_t *midis,
                                         uint32_t count, bool with_loo);
void score_target_plan_destroy(ScoreTargetPlan *plan);
uint32_t score_target_plan_count(const ScoreTargetPlan *plan);
const int32_t *score_target_plan_midis(const ScoreTargetPlan *plan);
const char *score_target_feature_name(uint32_t column);

typedef void (*ScoreTargetFrameCallback)(void *context, ScoreTargetVerifier *verifier,
                                        uint64_t exclusive_frontier);
// Every 256 real samples calls callback, regardless of gate. No teacher onset,
// due time, author offset, or expected-answer label is accepted by this API.
bool score_target_feed(ScoreTargetVerifier *verifier, const float *pcm, size_t count,
                       bool gate_open, ScoreTargetFrameCallback callback, void *context);
// Lightweight source-level detector journal; no target, FFT or fitted model.
bool score_target_context(const ScoreTargetVerifier *verifier, ScoreTargetContext *context);
// Read any prepared target against the current source snapshot. This does not
// change targets, detector state, event ownership or the independent onset clock.
bool score_target_features(ScoreTargetVerifier *verifier, const ScoreTargetPlan *plan,
                           ScoreTargetFeatures *features);

// plan/heads remain caller-owned and immutable while bound. A new revision
// cannot manufacture an attack from a preceding PCM onset or old target tail.
bool score_target_bind(ScoreTargetVerifier *verifier, const ScoreTargetPlan *plan,
                       uint64_t revision, uint32_t stage, const ScoreTargetHeads *heads,
                       const ScoreTargetPolicy *policy);
bool score_target_readout(ScoreTargetVerifier *verifier, ScoreTargetReadout *readout);
ScoreTargetPolicy score_target_default_policy(void);
float score_target_head_probability(const ScoreTargetLinearHead *head, uint32_t mask,
                                    const float features[SCORE_TARGET_FEATURES], float *logit);

#ifdef __cplusplus
}
#endif
