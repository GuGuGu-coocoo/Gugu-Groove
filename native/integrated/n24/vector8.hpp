#pragma once
#if !defined(__aarch64__)
#include <immintrin.h>
#else
#include <cstring>

// Clang splits each eight-lane expression into two NEON vectors.
using __m256 = float __attribute__((ext_vector_type(8)));
using Int8x32 = int __attribute__((ext_vector_type(8)));
inline __m256 _mm256_loadu_ps(const float *p){__m256 v; std::memcpy(&v,p,sizeof v); return v;}
inline void _mm256_storeu_ps(float *p,__m256 v){std::memcpy(p,&v,sizeof v);}
inline void _mm256_store_ps(float *p,__m256 v){_mm256_storeu_ps(p,v);}
inline __m256 _mm256_set1_ps(float x){return (__m256)x;}
inline __m256 _mm256_setzero_ps(){return (__m256)0.f;}
inline __m256 _mm256_add_ps(__m256 a,__m256 b){return a+b;}
inline __m256 _mm256_sub_ps(__m256 a,__m256 b){return a-b;}
inline __m256 _mm256_mul_ps(__m256 a,__m256 b){return a*b;}
inline __m256 _mm256_div_ps(__m256 a,__m256 b){return a/b;}
inline __m256 _mm256_max_ps(__m256 a,__m256 b){return __builtin_elementwise_max(a,b);}
inline __m256 _mm256_min_ps(__m256 a,__m256 b){return __builtin_elementwise_min(a,b);}
inline __m256 _mm256_fmadd_ps(__m256 a,__m256 b,__m256 c){return __builtin_elementwise_fma(a,b,c);}
inline __m256 _mm256_fnmadd_ps(__m256 a,__m256 b,__m256 c){return __builtin_elementwise_fma(-a,b,c);}
constexpr int _MM_FROUND_TO_NEAREST_INT=0, _MM_FROUND_NO_EXC=8;
inline __m256 _mm256_round_ps(__m256 a,int){return __builtin_elementwise_roundeven(a);}
inline Int8x32 _mm256_cvtps_epi32(__m256 a){return __builtin_convertvector(_mm256_round_ps(a,0),Int8x32);}
inline Int8x32 _mm256_set1_epi32(int x){return (Int8x32)x;}
inline Int8x32 _mm256_add_epi32(Int8x32 a,Int8x32 b){return a+b;}
inline Int8x32 _mm256_slli_epi32(Int8x32 a,int n){return a<<n;}
inline __m256 _mm256_castsi256_ps(Int8x32 a){return __builtin_bit_cast(__m256,a);}
#endif
