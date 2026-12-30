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
    uint64_t last_frame;
    bool used;
    float reference_similarity;
} ScorePointEvidence;

bool score_point_game_uses_strict(const int *midis, int count);
ScorePointTracker *score_point_create(double rate);
void score_point_destroy(ScorePointTracker *tracker);
void score_point_reset(ScorePointTracker *tracker);
void score_point_target(ScorePointTracker *tracker, const int *midis, int count);
bool score_point_feed(ScorePointTracker *tracker, const float *pcm, int n, bool gate_open, ScorePointEvidence *out);

#ifdef __cplusplus
}
#endif
