#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct PhaseHarmonic PhaseHarmonic;
typedef struct {
    int midi, votes;
    double fine_midi, margin;
} PhaseHarmonicFit;

PhaseHarmonic *phase_harmonic_create(unsigned rate);
void phase_harmonic_destroy(PhaseHarmonic *detector);
size_t phase_harmonic_state_bytes(void);
unsigned phase_harmonic_required(const PhaseHarmonic *detector, bool wide);
bool phase_harmonic_measure(PhaseHarmonic *detector, const float *samples_end,
                           int origin_midi, bool wide, PhaseHarmonicFit *out);

typedef struct {
    PhaseHarmonicFit fit;
    uint64_t begin_frame, end_frame;
    double span_ms;
} PhaseHarmonicObservation;

void phase_harmonic_reset(PhaseHarmonic *detector, uint64_t first_frame);
void phase_harmonic_interrupt(PhaseHarmonic *detector, uint64_t first_frame);
bool phase_harmonic_observe(PhaseHarmonic *detector, const float *ring, unsigned capacity,
                            uint64_t frontier, uint64_t origin_frame, int onset_id, int origin_midi,
                            PhaseHarmonicObservation *out);
