// SPDX-License-Identifier: AGPL-3.0-only
#pragma once
#include "stream.hpp"
#include <cstdint>

namespace experts {
#include "current.inc"

// One aligned hypothesis per 512 frames. The short and long windows have the
// same right edge; old rows are predictors only, never a union of pitch sets.
class Current {
    using Row=std::array<float,pitches>;
    struct State {
        Row active{},peak{},sound{},edge{},amp{},gain{};
        std::array<std::array<float,16>,pitches> spectral{};
    };
    std::array<State,15> history{};
    HarmonicFit fit;
    std::array<float,1024> taper{};
    int cursor=0, validRows=0;
    const State& past(int lag) const {
        return history[(cursor+15-std::min(lag,validRows))%15];
    }
    // Mirror the compressed float16 training traces without an F16C dependency.
    static float half(float value) {
        if(!value) return 0;
        const int exponent=std::max(-24,std::ilogb(std::abs(value))-10);
        return std::ldexp(std::nearbyint(std::ldexp(value,-exponent)),exponent);
    }
public:
    struct Estimate { Row present{}, picked{}, peak{}, edge{}; };
    Current() {
        for(int i=0;i<1024;++i) taper[i]=.5-.5*std::cos(2*std::acos(-1.)*i/1023);
    }
    // After finish(), cursor already points to the next (empty) row.
    const auto& completed(int lag) const { return past(lag+1); }
    bool valid() const {return fit.valid();}
    void clear() {
        validRows=cursor=0;
        history[0]={};
        fit.reset();
    }
    void push(const float* samples,int count) { fit.push(samples,count); }
    void attack(int midi) {
        if(midi>=38 && midi<=88) history[cursor].edge[midi-35]=1;
    }
    void observe(const Detector& d) {
        auto& peak=history[cursor].peak;
        for(int i=3;i<pitches;++i) peak[i]=std::max(peak[i],d.StartProbability(i+35));
    }
    Estimate finish(const Detector& d,bool includePicks) {
        auto& now=history[cursor];
        fit.current(taper,[&](int m,auto& values) {
            now.active[m]=d.IsSounding(m+35);
            now.sound[m]=d.SoundingProbability(m+35);
            now.amp[m]=half(values[0])+half(values[1]);
            now.gain[m]=half(values[2]);
            for(int j=0;j<16;++j) now.spectral[m][j]=half(values[3+j]);
        });
        Row amp=now.amp, sound=now.sound;
        std::sort(amp.begin(),amp.end());
        std::sort(sound.begin(),sound.end());
        Estimate out;
        for(int m=3;m<pitches;++m) {
            if(!(now.active[m] || now.peak[m]>.008f || now.sound[m]>.05f ||
                 now.amp[m]>.018f || now.edge[m])) continue;
            std::array<double,105> x{};
            int col=0;
            x[col++]=m;
            for(int lag:{0,1,2,3,5,8,14}) {
                const auto& row=past(lag);
                for(float v:{row.active[m],row.peak[m],row.sound[m],row.edge[m],row.amp[m],row.gain[m]})
                    x[col++]=v;
            }
            for(int lag:{0,2})
                for(float v:past(lag).spectral[m]) x[col++]=v;
            for(bool isAmp:{true,false}) {
                const Row& top=isAmp?amp:sound;
                const Row& row=isAmp?now.amp:now.sound;
                for(int i=pitches-5;i<pitches;++i) x[col++]=top[i];
                for(int shift:{-24,-19,-12,-7,-1,1,7,12,19,24}) {
                    int j=m+shift;
                    x[col++]=j>=0 && j<pitches ? row[j] : 0;
                }
            }
            out.present[m]=heldModel.probability(x);
            if(includePicks) out.picked[m]=pickedModel.probability(x);
        }
        out.peak=now.peak;
        out.edge=now.edge;
        validRows=std::min(14,validRows+1);
        cursor=(cursor+1)%15;
        history[cursor]={};
        return out;
    }
};
}
