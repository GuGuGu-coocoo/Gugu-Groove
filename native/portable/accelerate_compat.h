// Scalar, portable subset needed by DSP.c. The Mac build continues to use
// Accelerate. This experimental backend is not yet a real-time Windows engine.
#pragma once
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
typedef struct { uint32_t log_n; float *cosines, *sines; } *FFTSetup;
enum { kFFTRadix2 = 0, vDSP_HANN_NORM = 0, FFT_FORWARD = 1, FFT_INVERSE = -1 };
enum { CblasRowMajor = 101, CblasNoTrans = 111, CblasTrans = 112 };

static FFTSetup vDSP_create_fftsetup(uint32_t log_n, int radix) {
    (void)radix;
    FFTSetup setup = calloc(1, sizeof(*setup));
    if (!setup) return NULL;
    uint32_t n = 1u << log_n;
    setup->log_n = log_n;
    setup->cosines = malloc(n / 2 * sizeof(float));
    setup->sines = malloc(n / 2 * sizeof(float));
    if (!setup->cosines || !setup->sines) {
        free(setup->cosines); free(setup->sines); free(setup); return NULL;
    }
    for (uint32_t k = 0; k < n / 2; ++k) {
        double phase = 2.0 * M_PI * k / n;
        setup->cosines[k] = (float)cos(phase);
        setup->sines[k] = (float)sin(phase);
    }
    return setup;
}
static void vDSP_destroy_fftsetup(FFTSetup s) {
    if (!s) return;
    free(s->cosines); free(s->sines); free(s);
}
// Complex forward and inverse transforms are unnormalised, like vDSP_fft_zip.
static void vDSP_fft_zip(FFTSetup s, DSPSplitComplex *z, int stride, uint32_t log_n, int direction) {
    uint32_t n = 1u << log_n, j = 0;
    for (uint32_t i = 1; i < n; ++i) {
        uint32_t bit = n >> 1;
        for (; j & bit; bit >>= 1) j ^= bit;
        j ^= bit;
        if (i < j) {
            float tmp = z->realp[i * stride]; z->realp[i * stride] = z->realp[j * stride]; z->realp[j * stride] = tmp;
            tmp = z->imagp[i * stride]; z->imagp[i * stride] = z->imagp[j * stride]; z->imagp[j * stride] = tmp;
        }
    }
    const uint32_t table_n = 1u << s->log_n;
    for (uint32_t len = 2; len <= n; len <<= 1) {
        uint32_t half = len >> 1, step = table_n / len;
        for (uint32_t start = 0; start < n; start += len) {
            for (uint32_t k = 0; k < half; ++k) {
                float co = s->cosines[k * step], si = s->sines[k * step] * (direction == FFT_FORWARD ? -1.0f : 1.0f);
                uint32_t a = (start + k) * stride, b = (start + k + half) * stride;
                float re = z->realp[b] * co - z->imagp[b] * si;
                float im = z->realp[b] * si + z->imagp[b] * co;
                float ar = z->realp[a], ai = z->imagp[a];
                z->realp[a] = ar + re; z->imagp[a] = ai + im;
                z->realp[b] = ar - re; z->imagp[b] = ai - im;
            }
        }
    }
}
#ifndef GUGU_FFT_ONLY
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
