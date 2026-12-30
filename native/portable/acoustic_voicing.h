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
void acoustic_voicing_target(AcousticVoicing *voice, const int *midis, int count, int root_pc, uint64_t frame);
void acoustic_voicing_reset(AcousticVoicing *voice, uint64_t first_clean_frame);
void acoustic_voicing_attack(AcousticVoicing *voice, int id, uint64_t origin);
void acoustic_voicing_recovery(AcousticVoicing *voice, int id, uint64_t origin);
bool acoustic_voicing_poll(AcousticVoicing *voice, const float *ring, int capacity, uint64_t total,
                           bool gate_open, AcousticVoicingHit *hit);

bool acoustic_voicing_poll_game(AcousticVoicing *voice, const float *ring, int capacity, uint64_t total,
                                bool gate_open, AcousticVoicingHit *hit);

int acoustic_voicing_last_route(const AcousticVoicing *voice);
