#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct PhaseHarmonic PhaseHarmonic;
typedef struct {
    int midi, votes;
    double fine_midi, margin;
} PhaseHarmonicFit;

// Initialize plans and all scratch storage outside analysis callbacks.
PhaseHarmonic *phase_harmonic_create(unsigned rate);
void phase_harmonic_destroy(PhaseHarmonic *detector);
size_t phase_harmonic_state_bytes(void);
// Use 704/1024 samples at 44.1k, scaled to the actual sample rate plus
// the earlier phase-comparison shift. A single native origin anchors the
// contest; callers retain gate, continuity, freshness and onset authority.
unsigned phase_harmonic_required(const PhaseHarmonic *detector, bool wide);
bool phase_harmonic_measure(PhaseHarmonic *detector, const float *samples_end,
                           int origin_midi, bool wide, PhaseHarmonicFit *out);

typedef struct {
    PhaseHarmonicFit fit;
    uint64_t begin_frame, end_frame;
    double span_ms;
} PhaseHarmonicObservation;

// Reset the available PCM floor when the normal input gate opens.
// No observation may draw data from before first_frame in the raw PCM ring.
void phase_harmonic_reset(PhaseHarmonic *detector, uint64_t first_frame);
// Unlike opening, a gap or close also invalidates any attack before it.
void phase_harmonic_interrupt(PhaseHarmonic *detector, uint64_t first_frame);
// ring stores actual capture PCM at index frame % capacity. frontier is the
// latest observed sample index. The observation uses an exclusive end frame.
bool phase_harmonic_observe(PhaseHarmonic *detector, const float *ring, unsigned capacity,
                            uint64_t frontier, uint64_t origin_frame, int onset_id, int origin_midi,
                            PhaseHarmonicObservation *out);
