// Score-conditioned verification of a measured guitar attack, shared by both backends.
#pragma once
#include <stdbool.h>
#include <stdint.h>

typedef struct AcousticVoicing AcousticVoicing;
typedef struct {
    int onset_id, count, midis[6];
    uint64_t origin, last_frame;
    float score;
} AcousticVoicingHit;

AcousticVoicing *acoustic_voicing_create(double rate);
void acoustic_voicing_destroy(AcousticVoicing *voice);
// Absolute frame indices are relative to the owning analyzer's most recent reset.
void acoustic_voicing_target(AcousticVoicing *voice, const int *midis, int count, int root_pc, uint64_t frame);
void acoustic_voicing_reset(AcousticVoicing *voice, uint64_t first_clean_frame);
void acoustic_voicing_attack(AcousticVoicing *voice, int id, uint64_t origin);
// Verify a damped re-pick separately from broadband attacks.
void acoustic_voicing_recovery(AcousticVoicing *voice, int id, uint64_t origin);
// The caller owns the continuous PCM ring, total is the exclusive delivered frontier.
bool acoustic_voicing_poll(AcousticVoicing *voice, const float *ring, int capacity, uint64_t total,
                           bool gate_open, AcousticVoicingHit *hit);

// Gameplay adds an independent pick transient during polyphonic voicings.
// A zero onset_id identifies this source; origin is its monotonic acoustic key.
bool acoustic_voicing_poll_game(AcousticVoicing *voice, const float *ring, int capacity, uint64_t total,
                                bool gate_open, AcousticVoicingHit *hit);

// Last successful gameplay observation: 0 joint fit, 1 strum transient, 2 polyphonic
// change, 3 single-string change, 4 learned harmonic attack, 5 damped dyad.
int acoustic_voicing_last_route(const AcousticVoicing *voice);
