#pragma once

#include <stddef.h>
#include <stdint.h>

typedef struct GGRollBassBank GGRollBassBank;
typedef struct GGRollBassFilter GGRollBassFilter;
typedef struct GGRollBassGroup GGRollBassGroup;

typedef struct {
    int32_t midi;
    double estimated_frame;
    float level;
    float cents;
} GGRollBassEdge;

typedef struct {
    uint64_t first_frame;
    uint64_t final_frame;
    uint64_t anchor_frame;
} GGRollBassWindow;

GGRollBassWindow gg_roll_bass_window(uint64_t anchor_frame);

// This replay-only calibration uses 44.1 kHz mono. Bank memory is immutable
// while any score group borrows it. One bank may be shared by overlapping groups.
GGRollBassBank *gg_roll_bass_bank_create(const int32_t *midis, size_t count);
void gg_roll_bass_bank_destroy(GGRollBassBank *bank);
size_t gg_roll_bass_bank_bytes(const GGRollBassBank *bank);
size_t gg_roll_bass_bank_candidates(const GGRollBassBank *bank);

GGRollBassFilter *gg_roll_bass_filter_create(void);
void gg_roll_bass_filter_destroy(GGRollBassFilter *filter);
void gg_roll_bass_filter_reset(GGRollBassFilter *filter);

// Called in raw frame order. The returned view uses the prefix ending at
// frame + 1 (exclusive) and remains valid until the next push.
const float *gg_roll_bass_filter_push(GGRollBassFilter *filter, uint64_t frame, float sample);

GGRollBassGroup *gg_roll_bass_group_create(const GGRollBassBank *bank, uint64_t anchor_frame,
                                          uint64_t activation_frame);
void gg_roll_bass_group_destroy(GGRollBassGroup *group);
// Output capacity is at least gg_roll_bass_bank_candidates(bank).
size_t gg_roll_bass_group_observe(GGRollBassGroup *group, uint64_t end_frame,
                                 const float *history, GGRollBassEdge *edges);
