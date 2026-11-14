// Consumer-thread causal pitch evidence. No capture callback or score ownership.
#pragma once
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct CausalPitchModel CausalPitchModel;
CausalPitchModel *causal_pitch_model_create(void);
void causal_pitch_model_destroy(CausalPitchModel *model);
void causal_pitch_model_reset(CausalPitchModel *model);
// One 20ms row: the official asymmetric short/long frontend, 2 x 300 bands.
// Output is head-0 calibrated logits, MIDI 21..108. Positive means present.
// State sees this row and preceding rows only; caller owns PCM/sample timing.
void causal_pitch_model_step(CausalPitchModel *model, const float features[600], float logits[88]);
// Read the optional auxiliary projection after stepping the shared GRU.
void causal_pitch_model_onset_logits(const CausalPitchModel *model, float logits[88]);
const char *causal_pitch_model_version(void);

#ifdef __cplusplus
}
#endif
