// Keep the distributed x64 baseline. Only dispatch independent float lanes,
// never reassociate a reduction or fuse the multiply and add.
#pragma once
#if defined(_WIN32) && defined(__x86_64__) && defined(__clang__)
// Avoid winuser.h macros in pure signal-processing translation units.
#ifndef _WINDOWS_
__declspec(dllimport) int __stdcall IsProcessorFeaturePresent(unsigned long);
#endif
#ifndef PF_AVX2_INSTRUCTIONS_AVAILABLE
#define PF_AVX2_INSTRUCTIONS_AVAILABLE 40
#endif
static inline int gg_has_avx2(void) {
    // Older Windows versions return false for unknown processor features.
    return IsProcessorFeaturePresent(PF_AVX2_INSTRUCTIONS_AVAILABLE);
}
#define GG_AVX2 __attribute__((target("avx2,no-fma")))
#define GG_WIDE_LOOP _Pragma("clang loop vectorize_width(8)")
#define GG_INLINE static inline __attribute__((always_inline))
#else
#define GG_WIDE_LOOP
#define GG_INLINE static inline
#endif
