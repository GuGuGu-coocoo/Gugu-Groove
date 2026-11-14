// Score-conditioned single-string expert for the upper guitar strings.
#pragma once
#include "acoustic_voicing.h"

typedef struct TrebleScore TrebleScore;
TrebleScore *treble_score_create(double rate);
void treble_score_destroy(TrebleScore *detector);
void treble_score_reset(TrebleScore *detector, uint64_t first_clean_frame);
// count=0 disables this expert. The caller chooses eligible written strings.
void treble_score_target(TrebleScore *detector, const int *midis, int count,
                         const float *ring, int capacity, uint64_t total);
// All measured onset kinds are eligible. The measured lead pitch is not used.
void treble_score_attack(TrebleScore *detector, int id, uint64_t origin);
bool treble_score_poll(TrebleScore *detector, const float *ring, int capacity, uint64_t total,
                       bool gate_open, AcousticVoicingHit *hit);
