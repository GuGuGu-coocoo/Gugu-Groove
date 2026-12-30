// SPDX-License-Identifier: AGPL-3.0-only
#pragma once
#include <array>
#include <complex>
#include <cstdlib>

// Radix-2 DIT with a precomputed bit reversal and negative-exponent roots.
// HarmonicFit provides the first and second halves of a real time series.
namespace guitarfx {
class RealFFT {
    using C = std::complex<float>;
    static constexpr unsigned n = 4096;
    std::array<C,n> work{};
    std::array<C,n/2> root{};
    std::array<unsigned,n> rev{};
public:
    explicit RealFFT(unsigned size) {
        if (size != n) std::abort();
        for (unsigned j=1; j<n; ++j) rev[j]=(rev[j>>1]>>1) | ((j&1)*(n/2));
        for (unsigned j=0; j<n/2; ++j)
            root[j]=std::polar(1.f, float(-2.*std::acos(-1.)*j/n));
    }
    void Forward(C* out, const float* a, const float* b) {
        for (unsigned j=0; j<n/2; ++j) {
            work[rev[j]]=a[j];
            work[rev[j+n/2]]=b[j];
        }
        for (unsigned h=1; h<n; h*=2) {
            const unsigned step=n/(2*h);
            for (unsigned i=0; i<n; i+=2*h) for (unsigned j=0; j<h; ++j) {
                C u=work[i+j], v=work[i+j+h]*root[j*step];
                work[i+j]=u+v;
                work[i+j+h]=u-v;
            }
        }
        std::copy_n(work.begin(),n/2,out);
    }
};
}
