#pragma once

#include <stdbool.h>
#include <stddef.h>

// Prepare real and imaginary Float32 tap rows in query order. Setup allocates
// scratch space and belongs outside audio delivery.
bool gg_roll_bass_make_taps(size_t rows, size_t fft_size, double rate,
                           const double *harmonics_hz, size_t harmonic_count,
                           const double *bins, size_t query_count, float *taps);
