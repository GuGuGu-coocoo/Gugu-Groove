// Version 1: analytic frequency geometry, never measured guitar timbre.
// Built by DSP.c for one immutable window/rate/range configuration. Every
// field uses the same double expressions as the uncached production path.
#pragma once
#include <stdint.h>
#include <stddef.h>

#define PROBE_FEATURE_DICTIONARY_VERSION 1u
#define PROBE_FEATURE_PARTIALS 12u
#define PROBE_FEATURE_CANDIDATES 77u

typedef struct {
    double frequency, center, fraction, tolerance_cents, inverse_root;
    int32_t first_bin, last_bin;
} ProbeAcousticPartial;

typedef struct {
    double frequency;
    ProbeAcousticPartial partial[PROBE_FEATURE_PARTIALS];
    // Indices in this dictionary, or -1 at the current supported range edge.
    int32_t semitone_below, semitone_above, octave_below, octave_above;
    uint64_t competitors[2];
} ProbeAcousticNote;

typedef struct {
    uint32_t version, window_size, fft_size, bins, count;
    int32_t midi_min;
    double rate, spectral_limit;
    ProbeAcousticNote note[PROBE_FEATURE_CANDIDATES];
    // [higher][lower]: 2..8 when the existing 28-cent nominal relation holds.
    // This describes ambiguity, not evidence that either note was played.
    uint8_t harmonic_relation[PROBE_FEATURE_CANDIDATES][PROBE_FEATURE_CANDIDATES];
} ProbeAcousticFeatureDictionary;
