#pragma once

#include <stdbool.h>
#include <stdint.h>

typedef struct BendPair BendPair;

enum { BEND_PAIR_EXPLAINED_LIMIT = 16 };

typedef struct {
    uint64_t end_frame;
    int bases[2];
    double pitches[2];
    int explained_midis[BEND_PAIR_EXPLAINED_LIMIT];
    unsigned explained_count;
    int prior_onset_id, prior_base;
    uint8_t moving_sideband;
    uint8_t moving_octave;
    bool sideband_only;
    uint8_t paired_octave;
    uint8_t difference_midi;
    bool delayed_lead;
    bool quick_rise;
    bool isolated_split;
    bool linked_only;
    bool base_attack;
    int linked_prior, linked_base, linked_midis[BEND_PAIR_EXPLAINED_LIMIT];
    unsigned linked_count;
} BendPairObservation;

BendPair *bend_pair_create(unsigned rate);
void bend_pair_destroy(BendPair *detector);
bool bend_pair_supports(int lower, int upper);
void bend_pair_target(BendPair *detector, int lower, int upper);
void bend_pair_interrupt(BendPair *detector, uint64_t first_frame);
bool bend_pair_observe(BendPair *detector, const float *ring, unsigned capacity,
                       uint64_t end_frame, uint64_t onset_frame, int onset_id,
                       BendPairObservation *out);
