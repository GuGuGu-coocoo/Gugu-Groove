# libspecbleach source snapshot

Upstream: https://github.com/lucianodato/libspecbleach

Fixed commit: `f63b64b660086bc6436753353edffe705599bff8` (0.4.1).

The game's builds use the pinned runtime C sources, public headers and vendored PFFFT, with the two local patches below. The files in the source checkout already incorporate these patches. The full upstream snapshot is available at the fixed commit above. The project's Mac and Windows library build scripts work without network access or CMake.

The library is LGPL-2.1-or-later. PFFFT carries its own notice in `thirdparty/pffft/LICENSE.txt`. Gugu Groove links the denoiser as a replaceable shared library. Binary distributions must preserve these notices, provide corresponding library source and build instructions, and retain the ability to rebuild and replace the library under the terms of the LGPL.

Builds: `scripts/build_denoiser.sh` (Mac) and `scripts/build_denoiser_windows.ps1` (Windows with the existing Zig toolchain). Both preserve ordinary SIMD support and compile the optional x86 AVX translation unit separately, without globally requiring AVX.

Local modification (2026-11-12). `patches/0001-low-latency-skip-unused-2d-initialization.patch` sets the permanent low-latency flag before filter setup and skips unused NLM/BM3D/DFTT allocation and worker pools in that temporal-only mode. The non-low-latency mode and denoising equations remain unchanged.

Local modification (2026-11-12). `patches/0002-windows-avx-feature-query.patch` uses the Windows processor-feature API for x86 AVX dispatch, avoiding the unresolved compiler-runtime `__cpu_model` reference in the Zig-built DLL. AVX remains confined to its separately compiled translation unit. If the feature constant is unavailable or the OS reports it unsupported, dispatch remains generic. Other platforms keep their upstream detection. Processing equations and the library ABI are unchanged.
