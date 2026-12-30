// Continuous branch. Inputs come only from the state preceding this callback
// and N17's newly finished observation. No previous accepted-note labels.
#pragma once
#include "motion20.hpp"

namespace renew23 {
using n17::Tick;
using stroke::P;
constexpr int width=112, parameters=(1+width)*48+49*32+33*4;
struct Sample {
    motion20::Sample core;
    uint8_t rival[32];
};
static_assert(sizeof(Sample)==width);
inline bool candidate(const Tick::Pitch& y){
    return y.attack>.031f && y.ring>.11f;
}
inline void inspect(const motion20::Context& c,const n17::Front& in,int pitch,Sample& s){
    c.inspect(in,pitch,s.core);
    uint8_t* dst=s.rival;
    for(int gap:{0,3}){
        auto& tap=c.taps[(c.slot+motion20::length-gap)%motion20::length];
        for(int offset:{-19,-12,-7,-1,1,7,12,19}){
            int r=pitch+offset;
            bool ok=r>=0 && r<P;
            *dst++=ok?tap[r][0]:0;
            *dst++=ok?tap[r][1]:0;
        }
    }
}
struct Head {
    groove::Affine<width,48> input;
    groove::Affine<48,32> hidden;
    groove::Affine<32,4> out;
    void load(const uint8_t*& p){input.load(p);hidden.load(p);out.load(p);}
    float infer(const Sample& x)const{
        float y[width],a[48],b[32],v[4];
        for(int i=0;i<80;++i)y[i]=x.core.code[i]*(1.f/255);
        for(int i=0;i<32;++i)y[i+80]=x.rival[i]*(1.f/255);
        input.apply(y,a);hidden.apply(a,b);out.apply(b,v);
        const float peak=*std::max_element(v,v+4);
        for(float& z:v)z=std::exp(z-peak);
        return (v[1]+v[2])/(v[0]+v[1]+v[2]+v[3]);
    }
};
} // namespace renew23
