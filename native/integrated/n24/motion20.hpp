// A causal transition classifier for the warm path. Its inputs are discretized
// observations, never accepted event IDs, labels, score or a look-ahead buffer.
#pragma once
#include "voices.hpp"

namespace motion20 {
using n17::Tick;
using stroke::P;
constexpr int width=80, length=30, parameters=(1+width)*32+(1+32)*32+(1+32)*3;
struct Sample {uint8_t code[width];};
struct Context {
    uint8_t taps[length][P][6];
    int slot;
    void reset(){std::memset(this,0,sizeof(*this));}
    static bool candidate(const Tick::Pitch& y){
        return y.attack>.07f&&y.ring>.135f;
    }
    void update(const Tick& t){
        slot=(slot+1)%length;
        for(int p=0;p<P;++p){
            auto& h=taps[slot][p];
            auto& y=t.voice[p];
            h[0]=n17::encode(y.attack);
            h[1]=n17::encode(y.ring);
            h[2]=n17::encode(y.old);
            h[3]=n17::encode(y.early);
            h[4]=n17::encode(y.age*.02f);
            h[5]=n17::encode(y.attack*y.ring*(1.f-y.old));
        }
    }
    void inspect(const n17::Front& in,int pitch,Sample& s)const{
        uint8_t* p=s.code;
        for(int gap:{0,1,2,4,7,12,18,28}){
            std::memcpy(p,taps[(slot+length-gap)%length][pitch],6);
            p+=6;
        }
        const auto& current=in.ctx.history[(in.ctx.pos+n17::pad-1)%n17::pad];
        std::memcpy(p,current+n17::pitch_start+pitch*n17::side,20);p+=20;
        std::memcpy(p,current+4*n17::width,8);p+=8;
        for(int offset:{-12,-1,1,12}){
            int j=pitch+offset;
            *p++=j<0||j>=P?0:taps[slot][j][0];
        }
    }
};
struct Head {
    groove::Affine<width,32> input;
    groove::Affine<32,32> hidden;
    groove::Affine<32,3> out;
    void load(const uint8_t*& p){input.load(p);hidden.load(p);out.load(p);}
    float infer(const Sample& src)const{
        float x[width],y[32],z[32],v[3];
        for(int k=0;k<width;++k)x[k]=src.code[k]*(1.f/255);
        input.apply(x,y);hidden.apply(y,z);out.apply(z,v);
        const float mx=std::max({v[0],v[1],v[2]});
        for(float& s:v)s=std::exp(s-mx);
        return v[1]/(v[0]+v[1]+v[2]);
    }
};
} // namespace motion20
