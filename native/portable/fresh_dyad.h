// Optional score-conditioned fallback for two distinct written pitches.
#pragma once
#include "acoustic_voicing.h"

typedef struct FreshDyad FreshDyad;
FreshDyad *fresh_dyad_create(double rate);
void fresh_dyad_destroy(FreshDyad *detector);
void fresh_dyad_reset(FreshDyad *detector, uint64_t clean_frame);
void fresh_dyad_target(FreshDyad *detector, const int *midis, int count,
                       const float *ring, int capacity, uint64_t total);
bool fresh_dyad_poll(FreshDyad *detector, const float *ring, int capacity, uint64_t total,
                     bool gate_open, AcousticVoicingHit *hit);
