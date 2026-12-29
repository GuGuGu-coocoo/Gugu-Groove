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
    // Nonzero only when the two acoustic attacks need separate owners.
    int prior_onset_id, prior_base;
    uint8_t moving_sideband;  // fourth upper partial minus the other root, not a voice
    uint8_t moving_octave;
    bool sideband_only;
    uint8_t paired_octave;  // measured octave of a coupled low ridge, one attack only
    uint8_t difference_midi;  // measured decaying low product, never a played voice
    bool delayed_lead;  // confirmed growth after a weak first analysis window
    bool quick_rise;  // independent rising roots before the generic attack set settles
    bool isolated_split;  // both plucks have settled without a competing peak
    // A second explanation can accompany the same measured pitches.
    // If linked_only is set, the ordinary path supplied no observation.
    bool linked_only;
    bool base_attack;  // two independently plucked starting pitches, no motion inferred
    int linked_prior, linked_base, linked_midis[BEND_PAIR_EXPLAINED_LIMIT];
    unsigned linked_count;
} BendPairObservation;

BendPair *bend_pair_create(unsigned rate);
void bend_pair_destroy(BendPair *detector);
bool bend_pair_supports(int lower, int upper);
void bend_pair_target(BendPair *detector, int lower, int upper);
void bend_pair_interrupt(BendPair *detector, uint64_t first_frame);
// Ring indices are absolute frame modulo capacity. end_frame is exclusive.
bool bend_pair_observe(BendPair *detector, const float *ring, unsigned capacity,
                       uint64_t end_frame, uint64_t onset_frame, int onset_id,
                       BendPairObservation *out);
