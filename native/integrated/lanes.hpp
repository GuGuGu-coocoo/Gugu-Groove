#pragma once
#if defined(__AVX2__) && defined(__FMA__)
#include <immintrin.h>
#else
#include <cstring>
using __m256 = float __attribute__((ext_vector_type(8)));
using GGInt8 = int __attribute__((ext_vector_type(8)));
inline __m256 _mm256_setzero_ps() { return {}; }
inline __m256 _mm256_set1_ps(float x) { return (__m256)x; }
inline __m256 _mm256_loadu_ps(const float *x) {
    __m256 v;
    std::memcpy(&v,x,sizeof v);
    return v;
}
inline void _mm256_storeu_ps(float *x,__m256 v) { std::memcpy(x,&v,sizeof v); }
inline void _mm256_store_ps(float *x,__m256 v) { _mm256_storeu_ps(x,v); }
inline __m256 _mm256_add_ps(__m256 a,__m256 b) { return a+b; }
inline __m256 _mm256_sub_ps(__m256 a,__m256 b) { return a-b; }
inline __m256 _mm256_mul_ps(__m256 a,__m256 b) { return a*b; }
inline __m256 _mm256_div_ps(__m256 a,__m256 b) { return a/b; }
inline __m256 _mm256_fmadd_ps(__m256 a,__m256 b,__m256 c) { return __builtin_elementwise_fma(a,b,c); }
inline __m256 _mm256_fnmadd_ps(__m256 a,__m256 b,__m256 c) { return __builtin_elementwise_fma(-a,b,c); }
inline __m256 _mm256_min_ps(__m256 a,__m256 b) { return __builtin_elementwise_min(a,b); }
inline __m256 _mm256_max_ps(__m256 a,__m256 b) { return __builtin_elementwise_max(a,b); }
#endif
