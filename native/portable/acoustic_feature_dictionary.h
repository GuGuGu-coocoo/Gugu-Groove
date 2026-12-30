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
    int32_t semitone_below, semitone_above, octave_below, octave_above;
    uint64_t competitors[2];
} ProbeAcousticNote;

typedef struct {
    uint32_t version, window_size, fft_size, bins, count;
    int32_t midi_min;
    double rate, spectral_limit;
    ProbeAcousticNote note[PROBE_FEATURE_CANDIDATES];
    uint8_t harmonic_relation[PROBE_FEATURE_CANDIDATES][PROBE_FEATURE_CANDIDATES];
} ProbeAcousticFeatureDictionary;
