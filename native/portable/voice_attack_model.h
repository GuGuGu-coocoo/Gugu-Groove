#ifndef GUGU_VOICE_ATTACK_MODEL_H
#define GUGU_VOICE_ATTACK_MODEL_H

#include "voice_innovation.h"

#ifdef __cplusplus
extern "C" {
#endif

enum { VOICE_ATTACK_MODEL_MAX_BYTES = 600000 };
typedef struct VoiceAttackModel VoiceAttackModel;

/* The versioned little-endian tree table is validated and copied on load. */
VoiceAttackModel *voice_attack_model_load(const void *bytes, size_t size);
/* The joint-set classifier uses the same packed forest with a distinct
   magic and feature count. All tree indices are validated at load time. */
VoiceAttackModel *joint_pitch_model_load(const void *bytes, size_t size);
float gg_forest_probability(const VoiceAttackModel *model, const float *features);
void voice_attack_model_destroy(VoiceAttackModel *model);
size_t voice_attack_model_bytes(const VoiceAttackModel *model);
float voice_attack_probability(const VoiceAttackModel *model, const float features[VOICE_INNOVATION_FEATURES]);

#ifdef __cplusplus
}
#endif

#endif
