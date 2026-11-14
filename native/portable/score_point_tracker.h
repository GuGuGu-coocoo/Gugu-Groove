#pragma once
#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct ScorePointTracker ScorePointTracker;
typedef struct {
    int matched, points, age_frames;
    float coverage, strength, competing, attack, fraction;
    uint64_t last_frame; // zero-based since create or discontinuity reset
    bool used; // passed the direct point-identity, extra-voice and new-attack conditions
    float reference_similarity; // normalized similarity to the fitted score-synthesized waveform
} ScorePointEvidence;

// Low double stops and larger voicings only use the attack-conditioned waveform
// branch in gameplay. Avoid running the strict per-hop FFT for those targets.
bool score_point_game_uses_strict(const int *midis, int count);
ScorePointTracker *score_point_create(double rate);
void score_point_destroy(ScorePointTracker *tracker);
void score_point_reset(ScorePointTracker *tracker);
// A new chart group, even if its pitches are identical. Consumed attacks remain consumed.
void score_point_target(ScorePointTracker *tracker, const int *midis, int count);
// Supply no more than 256 samples per call. A true return is a new target-supported
// attack observation. Its source frontier is last_frame. See used for admission.
bool score_point_feed(ScorePointTracker *tracker, const float *pcm, int n, bool gate_open, ScorePointEvidence *out);

#ifdef __cplusplus
}
#endif
