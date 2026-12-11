#ifndef GUGU_VOICE_INNOVATION_H
#define GUGU_VOICE_INNOVATION_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

enum {
    VOICE_INNOVATION_RATE = 44100,
    VOICE_INNOVATION_FIRST_MIDI = 35,
    VOICE_INNOVATION_PITCHES = 54,
    VOICE_INNOVATION_FEATURES = 66,
};

typedef struct VoiceInnovation VoiceInnovation;

VoiceInnovation *voice_innovation_create(void);
void voice_innovation_destroy(VoiceInnovation *state);
void voice_innovation_reset(VoiceInnovation *state);
size_t voice_innovation_state_bytes(void);

/* Feed consecutive 44.1 kHz mono PCM and observe at each model sample frontier.
 * The interleaved probabilities are attack and presence for each MIDI pitch.
 * A repeated observation without new samples leaves the evidence untouched. */
void voice_innovation_feed(VoiceInnovation *state, const float *pcm, size_t frames);
bool voice_innovation_observe(VoiceInnovation *state,
                              const float probabilities[2 * VOICE_INNOVATION_PITCHES]);
bool voice_innovation_features(const VoiceInnovation *state, int midi,
                               float out[VOICE_INNOVATION_FEATURES]);

#ifdef __cplusplus
}
#endif

#endif
