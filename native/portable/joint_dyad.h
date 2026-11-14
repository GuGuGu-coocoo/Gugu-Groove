// A match supports a two-pitch chart hypothesis. It does not identify either
// voice independently. Ring frame counts and onsets share the analyzer clock.
#pragma once
#include <stdbool.h>
#include <stdint.h>

typedef struct JointDyad JointDyad;
typedef struct {
    int onset_id, window_ms;
    uint64_t origin, last_frame;
    float joint_score, raw_score;
} JointDyadHit;

JointDyad *joint_dyad_create(double sample_rate);
void joint_dyad_destroy(JointDyad *detector);
void joint_dyad_target(JointDyad *detector, const int *midis, int count, uint64_t frame);
void joint_dyad_reset(JointDyad *detector, uint64_t first_clean_frame);
void joint_dyad_attack(JointDyad *detector, int direct_onset_id, uint64_t source_frame);
// Call on the 256-sample publication grid. Return at most one qualified score
// for this hop; later windows may emit revisions for the same physical attack.
bool joint_dyad_poll(JointDyad *detector, const float *input_ring, int capacity, uint64_t total,
                     bool gate_open, JointDyadHit *result);
