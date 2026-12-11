#include "roll_bass_projection.h"

#include <math.h>
#include <stdlib.h>

static const double PI = 3.14159265358979323846;

static unsigned diagonalize(double *matrix, double *vectors, size_t count) {
    for (size_t i = 0; i < count; ++i) vectors[i * count + i] = 1;
    for (unsigned sweep = 0; sweep < 30; ++sweep) {
        double maximum = 0;
        for (size_t p = 0; p < count - 1; ++p) {
            for (size_t q = p + 1; q < count; ++q) {
                const double off = matrix[p * count + q];
                maximum = fmax(maximum, fabs(off));
                if (fabs(off) < 1e-11) continue;
                const double app = matrix[p * count + p];
                const double aqq = matrix[q * count + q];
                const double tau = (aqq - app) / (2 * off);
                const double tangent = copysign(1 / (fabs(tau) + hypot(1, tau)), tau);
                const double cosine = 1 / hypot(1, tangent);
                const double sine = tangent * cosine;
                for (size_t r = 0; r < count; ++r) {
                    if (r != p && r != q) {
                        const double x = matrix[r * count + p];
                        const double y = matrix[r * count + q];
                        matrix[r * count + p] = matrix[p * count + r] = cosine * x - sine * y;
                        matrix[r * count + q] = matrix[q * count + r] = sine * x + cosine * y;
                    }
                    const double x = vectors[r * count + p];
                    const double y = vectors[r * count + q];
                    vectors[r * count + p] = cosine * x - sine * y;
                    vectors[r * count + q] = sine * x + cosine * y;
                }
                matrix[p * count + p] = app - tangent * off;
                matrix[q * count + q] = aqq + tangent * off;
                matrix[p * count + q] = matrix[q * count + p] = 0;
            }
        }
        if (maximum < 1e-9) return sweep + 1;
    }
    return 0;
}

static double dot(const double *a, const double *b, size_t count) {
    double result = 0;
    for (size_t i = 0; i < count; ++i) result += a[i] * b[i];
    return result;
}

static bool normalize(double *column, size_t rows) {
    const double norm = sqrt(dot(column, column, rows));
    if (norm == 0 || !isfinite(norm)) return false;
    const double inverse_norm = 1 / norm;
    for (size_t i = 0; i < rows; ++i) column[i] *= inverse_norm;
    return true;
}

static void columns(const double *frequency, double rate, size_t harmonics, const double *weight,
                    double *x, size_t rows) {
    for (size_t i = 0; i < rows; ++i) {
        const double t = ((double)i - rows) / rate;
        x[i] = weight[i];
        x[rows + i] = t * weight[i];
        for (size_t j = 0; j < harmonics; ++j) {
            const double theta = 2 * PI * frequency[j] * t;
            double c = weight[i] * cos(theta), s = weight[i] * sin(theta);
            x[(2 + j) * rows + i] = c;
            x[(2 + harmonics + j) * rows + i] = s;
            x[(2 + harmonics * 2 + j) * rows + i] = t * c;
            x[(2 + harmonics * 3 + j) * rows + i] = t * s;
        }
    }
}

bool gg_roll_bass_make_taps(size_t rows, size_t fft_size, double rate,
                           const double *frequency, size_t harmonics,
                           const double *bins, size_t queries, float *taps) {
    if (rows < 3 || rows > 1024 || fft_size < rows || !isfinite(rate) || rate <= 0 ||
        harmonics > 60 || queries < 1 || queries > 100) return false;
    for (size_t i = 0; i < harmonics; ++i)
        if (!isfinite(frequency[i]) || frequency[i] <= 0 || frequency[i] >= rate / 2) return false;
    for (size_t i = 0; i < queries; ++i)
        if (!isfinite(bins[i]) || bins[i] < 0 || bins[i] > (double)fft_size / 2) return false;
    const size_t count = 2 + 4 * harmonics;
    double *x = calloc(rows * count, sizeof(double));
    double *gram = calloc(count * count, sizeof(double));
    double *v = calloc(count * count, sizeof(double));
    double *u = calloc(rows * count, sizeof(double));
    double *weight = calloc(rows, sizeof(double));
    double *query = calloc(rows, sizeof(double));
    double *projected = calloc(rows, sizeof(double));
    bool success = false;
    if (!x || !gram || !v || !u || !weight || !query || !projected) goto done;

    for (size_t i = 0; i < rows; ++i) weight[i] = sqrt(.5 - .5 * cos(2 * PI * i / (rows - 1)));
    columns(frequency, rate, harmonics, weight, x, rows);
    for (size_t c = 0; c < count; ++c) if (!normalize(x + c * rows, rows)) goto done;
    for (size_t c = 0; c < count; ++c) for (size_t d = 0; d <= c; ++d)
        gram[c * count + d] = gram[d * count + c] = dot(x + c * rows, x + d * rows, rows);
    const unsigned sweeps = diagonalize(gram, v, count);
    if (!sweeps) goto done;
    size_t rank = 0;
    for (size_t c = 0; c < count; ++c) {
        const double eigenvalue = gram[c * count + c];
        if (eigenvalue <= .065 * .065) continue;
        double *destination = u + rank++ * rows;
        const double inverse_scale = 1 / sqrt(eigenvalue);
        for (size_t d = 0; d < count; ++d) {
            const double coefficient = v[d * count + c] * inverse_scale;
            const double *column = x + d * rows;
            for (size_t i = 0; i < rows; ++i) destination[i] += coefficient * column[i];
        }
    }
    const double normalization = 2 / dot(weight, weight, rows);
    // Project each dual FFT atom once. Its dot product on any later window
    // equals projecting that window and then reading the interpolated bin.
    for (size_t k = 0; k < queries; ++k) {
        const double bin = floor(bins[k]), fraction = bins[k] - bin;
        for (size_t imag = 0; imag < 2; ++imag) {
            for (size_t i = 0; i < rows; ++i) {
                const double a = -2 * PI * bin * i / fft_size;
                const double b = -2 * PI * (bin + 1) * i / fft_size;
                query[i] = weight[i] * ((1 - fraction) * (imag ? sin(a) : cos(a)) + fraction * (imag ? sin(b) : cos(b)));
                projected[i] = query[i];
            }
            for (size_t c = 0; c < rank; ++c) {
                const double *column = u + c * rows;
                const double amount = dot(query, column, rows);
                for (size_t i = 0; i < rows; ++i) projected[i] -= amount * column[i];
            }
            float *response = taps + (2 * k + imag) * rows;
            for (size_t i = 0; i < rows; ++i) response[i] = (float)(normalization * projected[i] * weight[i]);
        }
    }
    success = true;

done:
    free(x);
    free(gram);
    free(v);
    free(u);
    free(weight);
    free(query);
    free(projected);
    return success;
}
