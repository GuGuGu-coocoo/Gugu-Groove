// Onset-local, bounded palm-mute evidence. Consumer-thread only, no allocation.
// This labels acoustic evidence; it never gates pitch or changes a score.
#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define TECHNIQUE_DETECTOR_MODEL_VERSION "pm-aligned-harmonic-forest-v5-2026-11-12"
#define TECHNIQUE_DETECTOR_MAX_SAMPLES 1536

typedef enum {
    PORTABLE_TECHNIQUE_UNKNOWN = 0,
    PORTABLE_TECHNIQUE_NORMAL = 1,
    PORTABLE_TECHNIQUE_PALM_MUTE = 2
} PortableTechniqueLabel;

typedef struct {
    uint64_t onset_id;
    PortableTechniqueLabel label;
    // An uncalibrated evidence margin, NOT a probability of a correct technique.
    double confidence, observed_ms, decay_db, periodicity, abrupt_drop_db;
    bool final;
    int revision;
} PortableTechniqueResult;

typedef struct {
    double sample_rate, reduced_rate, reduction_sum, bin_sum, peak;
    double power_bins[12];
    float reduced[TECHNIQUE_DETECTOR_MAX_SAMPLES];
    size_t frames, reduced_count, bin_position, bin_count;
    size_t frames_80, frames_120, bin_frames;
    unsigned reduction_factor, reduction_position;
    bool invalid;
    double decay_80;
    double harmonic_features_80[30];
    double harmonic_evidence_80;
    // Per-detector, onset-local measurements. init/reset clear these; mode
    // hot switches may retain them only with the same source/onset/rate.
    bool cached_early_ready, cached_prefix_ready, cached_attack_ready;
    size_t cached_early_count, cached_prefix_count, cached_attack_count;
    double cached_early[8], cached_early_f0, cached_prefix_f0;
    double cached_attack[8], cached_best_f0, cached_attack_energy, cached_weight_sum;
    PortableTechniqueResult result;
} PortableTechniqueDetector;

bool technique_detector_init(PortableTechniqueDetector *detector, double sample_rate);
// Reset at the source onset sample. A delayed onset needs caller-owned ring
// replay from that sample; do not pass old audio as if it followed a new onset.
void technique_detector_reset(PortableTechniqueDetector *detector, uint64_t onset_id);
// Returns true if 80/120 ms produced a new revision. Feed split/chunk size does
// not change results. Before 80 ms: UNKNOWN/revision 0. Stops after 120 ms.
bool technique_detector_feed(PortableTechniqueDetector *detector, const float *mono, size_t count);
const PortableTechniqueResult *technique_detector_result(const PortableTechniqueDetector *detector);
const char *technique_detector_label(PortableTechniqueLabel label);
const char *technique_detector_model_json(void);

#ifdef __cplusplus
}
#endif
