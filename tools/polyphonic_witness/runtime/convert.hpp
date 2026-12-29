// SPDX-License-Identifier: AGPL-3.0-only
#pragma once
#include <array>
#include <cmath>

namespace experts {
// 48 kHz input -> 44.1 kHz acoustic branch only. Integer phase in 1/147 sample
// units, causal low-pass filter with eight input samples of nominal delay.
class Convert48 {
    static constexpr int taps=17;
    std::array<std::array<float,taps>,147> bank{};
    std::array<float,taps> history{};
    int cursor=0, phase=0;
public:
    Convert48() {
        const double pi=std::acos(-1.);
        for (int q=0;q<147;++q) {
            double sum=0;
            for (int i=0;i<taps;++i) {
                const double t=i-8.+q/147.;
                const double sinc=t==0 ? .72 : std::sin(.72*pi*t)/(pi*t);
                bank[q][i]=static_cast<float>(sinc*(.5-.5*std::cos(2*pi*i/(taps-1))));
                sum+=bank[q][i];
            }
            for (float& value:bank[q]) value=static_cast<float>(value/sum);
        }
    }
    void reset() {cursor=phase=0;history={};}
    int push(const float* in,int n,float* out) {
        int count=0;
        for(int k=0;k<n;++k) {
            cursor=(cursor+taps-1)%taps;
            history[cursor]=in[k];
            if (phase<147) {
                float v=0;
                for (int j=0;j<taps;++j) v+=bank[phase][j]*history[(cursor+j)%taps];
                out[count++]=v;
                phase+=160;
            }
            phase-=147;
        }
        return count;
    }
};
}
