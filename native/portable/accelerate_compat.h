// Portable split-complex DSP for Windows. macOS uses Accelerate.
#pragma once
#include "vector_dispatch.h"
#include <math.h>
#include <stdint.h>
#include <stdlib.h>

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif
#ifndef M_SQRT2
#define M_SQRT2 1.41421356237309504880
#endif

typedef struct { float *realp, *imagp; } DSPSplitComplex;
typedef struct { uint32_t log_n, wide; uint32_t *reverse; float *cosines, *sines; } *FFTSetup;
enum { kFFTRadix2 = 0, vDSP_HANN_NORM = 0, FFT_FORWARD = 1, FFT_INVERSE = -1 };
enum { CblasRowMajor = 101, CblasNoTrans = 111, CblasTrans = 112 };

static FFTSetup vDSP_create_fftsetup(uint32_t log_n, int radix) {
    (void)radix;
    if (log_n == 0 || log_n >= 31) return NULL;
    FFTSetup setup = calloc(1, sizeof(*setup));
    if (!setup) return NULL;
    uint32_t n = 1u << log_n;
    setup->log_n = log_n;
#ifdef GG_AVX2
    setup->wide = gg_has_avx2();
#endif
    setup->reverse = malloc(n * sizeof(uint32_t));
    setup->cosines = malloc(n * sizeof(float));
    setup->sines = malloc(n * sizeof(float));
    if (!setup->reverse || !setup->cosines || !setup->sines) {
        free(setup->reverse); free(setup->cosines); free(setup->sines); free(setup); return NULL;
    }
    setup->reverse[0] = 0;
    for (uint32_t k = 1; k < n; ++k)
        setup->reverse[k] = (setup->reverse[k >> 1] >> 1) | ((k & 1) << (log_n - 1));
    // Each stage has a contiguous row [half, 2*half). Smaller transforms
    // reuse the same rows and the high bits of the same reversal table.
    for (uint32_t k = 0; k < n / 2; ++k) {
        double phase = 2.0 * M_PI * k / n;
        setup->cosines[n / 2 + k] = (float)cos(phase);
        setup->sines[n / 2 + k] = (float)sin(phase);
    }
    for (uint32_t k = n / 2 - 1; k > 0; --k) {
        setup->cosines[k] = setup->cosines[2 * k];
        setup->sines[k] = setup->sines[2 * k];
    }
    return setup;
}
static void vDSP_destroy_fftsetup(FFTSetup s) {
    if (!s) return;
    free(s->reverse); free(s->cosines); free(s->sines); free(s);
}
GG_INLINE void fft_stages(FFTSetup s, float *restrict real, float *restrict imag,
                           uint32_t n, int stride, float sign, uint32_t first) {
    for (uint32_t len = first; len <= n; len <<= 1) {
        uint32_t half = len >> 1;
        for (uint32_t start = 0; start < n; start += len) {
            GG_WIDE_LOOP
            for (uint32_t k = 0; k < half; ++k) {
                float co = s->cosines[half + k], si = s->sines[half + k] * sign;
                uint32_t a = (start + k) * stride, b = (start + k + half) * stride;
                float re = real[b] * co - imag[b] * si;
                float im = real[b] * si + imag[b] * co;
                float ar = real[a], ai = imag[a];
                real[a] = ar + re; imag[a] = ai + im;
                real[b] = ar - re; imag[b] = ai - im;
            }
        }
    }
}

// Complex forward and inverse transforms are unnormalised, like vDSP_fft_zip.
GG_INLINE void fft_zip(FFTSetup s, DSPSplitComplex *z, int stride, uint32_t log_n, int direction) {
    float *restrict real = z->realp, *restrict imag = z->imagp;
    uint32_t n = 1u << log_n;
    for (uint32_t i = 1; i < n; ++i) {
        uint32_t j = s->reverse[i] >> (s->log_n - log_n);
        if (i < j) {
            float tmp = real[i * stride]; real[i * stride] = real[j * stride]; real[j * stride] = tmp;
            tmp = imag[i * stride]; imag[i * stride] = imag[j * stride]; imag[j * stride] = tmp;
        }
    }
    const float sign = direction == FFT_FORWARD ? -1.0f : 1.0f;
    // The first butterfly always has twiddle 1. Split it out of the
    // general loop to avoid per-pair stage setup on the hot stride-1 path.
    if (stride == 1 && n >= 2) {
        for (uint32_t i = 0; i < n; i += 2) {
            float ar = real[i], ai = imag[i];
            real[i] = ar + real[i+1]; imag[i] = ai + imag[i+1];
            real[i+1] = ar - real[i+1]; imag[i+1] = ai - imag[i+1];
        }
    }
    fft_stages(s, real, imag, n, stride, sign, stride == 1 ? 4 : 2);
}

#ifdef GG_AVX2
GG_AVX2 static void fft_contiguous(FFTSetup s, DSPSplitComplex *z, uint32_t log_n, int direction) {
    fft_zip(s, z, 1, log_n, direction);
}
#endif
static void vDSP_fft_zip(FFTSetup s, DSPSplitComplex *z, int stride, uint32_t log_n, int direction) {
#ifdef GG_AVX2
    if (stride == 1 && s->wide) {
        fft_contiguous(s, z, log_n, direction);
        return;
    }
#endif
    fft_zip(s, z, stride, log_n, direction);
}
#ifndef GUGU_FFT_ONLY
#ifdef GG_AVX2
// A 2N forward transform with real N-sample input always pairs a sample
// with zero after bit reversal. Emit the first two stages directly from
// the input, without loading, clearing or permuting the padding.
GG_AVX2 static inline void fft_padded_real(FFTSetup s, const float *restrict input,
                                    float *restrict real, float *restrict imag) {
    uint32_t n = 1u << s->log_n;
    for (uint32_t i = 0; i < n; i += 4) {
        uint32_t j = s->reverse[i];
        float a = input[j], b = input[j + n/4];
        float re = b * s->cosines[3], im = b * -s->sines[3];
        real[i] = a + b; real[i+2] = a - b;
        real[i+1] = a + re; real[i+3] = a - re;
        imag[i] = imag[i+2] = 0;
        imag[i+1] = im; imag[i+3] = -im;
    }
    fft_stages(s, real, imag, n, 1, -1, 8);
}
#endif
static void vDSP_hann_window(float *out, uint32_t n, int flags) {
    (void)flags;
    // Apple's documented normalised Hann uses 0.8165, not the conventional 0.5.
    for (uint32_t i = 0; i < n; ++i) out[i] = (float)(0.8165 * (1.0 - cos(2.0 * M_PI * i / n)));
}
static void vDSP_sve(const float *a, int ia, float *out, uint32_t n) {
    float sum = 0; for (uint32_t i = 0; i < n; ++i) sum += a[i * ia]; *out = sum;
}
static void vDSP_svesq(const float *a, int ia, float *out, uint32_t n) {
    float sum = 0; for (uint32_t i = 0; i < n; ++i) { float v = a[i * ia]; sum += v * v; } *out = sum;
}
static void vDSP_meanv(const float *a, int ia, float *out, uint32_t n) {
    vDSP_sve(a, ia, out, n); *out /= n;
}
static void vDSP_rmsqv(const float *a, int ia, float *out, uint32_t n) {
    vDSP_svesq(a, ia, out, n); *out = sqrtf(*out / n);
}
static void vDSP_maxmgv(const float *a, int ia, float *out, uint32_t n) {
    float value = 0; for (uint32_t i = 0; i < n; ++i) value = fmaxf(value, fabsf(a[i * ia])); *out = value;
}
static void vDSP_maxv(const float *a, int ia, float *out, uint32_t n) {
    float value = n ? a[0] : 0; for (uint32_t i = 1; i < n; ++i) value = fmaxf(value, a[i * ia]); *out = value;
}
static void vDSP_vsadd(const float *a, int ia, const float *b, float *c, int ic, uint32_t n) {
    for (uint32_t i = 0; i < n; ++i) c[i * ic] = a[i * ia] + *b;
}
static void vDSP_vmul(const float *a, int ia, const float *b, int ib, float *c, int ic, uint32_t n) {
    for (uint32_t i = 0; i < n; ++i) c[i * ic] = a[i * ia] * b[i * ib];
}
static void vDSP_vsmul(const float *a, int ia, const float *b, float *c, int ic, uint32_t n) {
    for (uint32_t i = 0; i < n; ++i) c[i * ic] = a[i * ia] * *b;
}
static void vDSP_vsma(const float *a, int ia, const float *b, const float *c, int ic, float *d, int id, uint32_t n) {
    for (uint32_t i = 0; i < n; ++i) d[i * id] = a[i * ia] * *b + c[i * ic];
}
static void vDSP_zvmags(const DSPSplitComplex *a, int ia, float *out, int io, uint32_t n) {
    for (uint32_t i = 0; i < n; ++i) { float re = a->realp[i * ia], im = a->imagp[i * ia]; out[i * io] = re * re + im * im; }
}
static void vDSP_dotpr(const float *a, int ia, const float *b, int ib, float *out, uint32_t n) {
    float sum = 0; for (uint32_t i = 0; i < n; ++i) sum += a[i * ia] * b[i * ib]; *out = sum;
}
// DSP.c uses only row-major A * B-transpose, and row-major A/x or A-transpose/x.
static void cblas_sgemm(int order, int trans_a, int trans_b, int m, int n, int k,
                        float alpha, const float *a, int lda, const float *b, int ldb,
                        float beta, float *c, int ldc) {
    (void)order; (void)trans_a; (void)trans_b;
    for (int i = 0; i < m; ++i) for (int j = 0; j < n; ++j) {
        float sum = 0;
        for (int h = 0; h < k; ++h) sum += a[i * lda + h] * b[j * ldb + h];
        c[i * ldc + j] = alpha * sum + (beta == 0 ? 0 : beta * c[i * ldc + j]);
    }
}
static void cblas_sgemv(int order, int trans, int m, int n, float alpha,
                        const float *a, int lda, const float *x, int incx,
                        float beta, float *y, int incy) {
    (void)order;
    if (trans == CblasNoTrans) {
        for (int i = 0; i < m; ++i) {
            float sum = 0; for (int j = 0; j < n; ++j) sum += a[i * lda + j] * x[j * incx];
            y[i * incy] = alpha * sum + (beta == 0 ? 0 : beta * y[i * incy]);
        }
    } else {
        for (int j = 0; j < n; ++j) y[j * incy] = beta == 0 ? 0 : beta * y[j * incy];
        for (int i = 0; i < m; ++i) {
            float value = alpha * x[i * incx];
            for (int j = 0; j < n; ++j) y[j * incy] += a[i * lda + j] * value;
        }
    }
}

#endif // GUGU_FFT_ONLY
