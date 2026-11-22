#pragma once
#include <stddef.h>
#include <stdint.h>

/* Single consumer thread owns configuration and processing. Never call from the
 * capture callback. Processing is allocation-free and never mutates source PCM. */
typedef struct GGEffects GGEffects;
GGEffects *gg_effects_create(void);
void gg_effects_destroy(GGEffects *chain);
int gg_effects_configure_json(GGEffects *chain, const char *json, char *error, size_t capacity);
/* Control thread only, with exclusive ownership of an unpublished chain.
 * Reuse allocated storage/Gram caches but clear tails, capture state and all
 * smoothing to the same initial state as a fresh configured chain. Parsing
 * and allocations finish before cached state is changed. Never call while a
 * worker may process this chain; live changes keep configure_json semantics. */
int gg_effects_configure_prepared_json(GGEffects *chain, const char *json,
 char *error, size_t capacity);
int gg_effects_prepare(GGEffects *chain, double sample_rate);
void gg_effects_reset(GGEffects *chain);
/* Float output can exceed full scale. Apply playback/encoding bounds after
 * the caller's own gain and rate conversion. */
void gg_effects_process(GGEffects *chain, const float *input, float *output, size_t count);
/* Block-boundary ownership transfer, with no allocation or freeing. Prepared
 * has already been configured at the same rate on the control thread. Reuse
 * matching live nodes so smoothing and tails follow configure_json semantics;
 * previous then owns the displaced allocations for off-worker destruction. */
void gg_effects_adopt_state(GGEffects *previous, GGEffects *prepared);
/* Read on the same consumer that processes the chain; no locks/allocations.
 * remaining_samples counts actual processed input, not elapsed wall time. */
typedef struct {
 uint32_t learn_serial, latency_samples;
 uint64_t remaining_samples;
 int profile_available, adaptive_tracking;
} GGDenoiserStatus;
int gg_effects_denoiser_status(const GGEffects *chain, const char *node_id,
 GGDenoiserStatus *status);
