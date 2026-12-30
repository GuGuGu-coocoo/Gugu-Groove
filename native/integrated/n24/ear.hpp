// N17. I28's four-window reassignment runs continuously. I29 proposes
// short-lived per-pitch attacks without controlling the spectral clock.
#pragma once
#define GG_EARLY 1
#include "inhouse/early.h"
#include "inhouse/dyadic.h"

namespace n17 {
using namespace stroke;
constexpr int bands=13, width=320, base=32, common=8;
constexpr int side=20, pitch_start=4*width+common;
constexpr int packed=pitch_start+side*P, stride=164, input=512;
constexpr int taps[]={0,4,11};
constexpr int links[]={-24,-19,-12,-7,-5,-4,-1,1,4,5,7,12,19,24};
constexpr int pad=12;
static_assert(packed==2308 && 3*stride+side==input);
using Row=uint8_t[packed];
inline uint8_t encode(float z){
    return uint8_t(std::clamp(z*255.f+.5f,0.f,255.f));
}
struct Plan {
    dyadic::Grid bank;
    pulse::Grid attacks;
    early::Network prior;
    // An additional all-zero slot represents out-of-band energy.
    uint16_t lookup[P][stride];
    void init(int rate){
        bank.init(rate);
        attacks.init(rate);
        constexpr float factors[bands]={1.f,2.f,3.f,4.f,5.f,6.f,7.f,8.f,
                                        .5f,1.f/3,2.f/3,1.5f,2.5f};
        for(int p=0;p<P;++p){
            auto* q=lookup[p];
            for(int l=0;l<4;++l)for(float h:factors){
                int k=4*(lo+p-base)+int(std::lround(48.f*std::log2(h)));
                for(int j=k-1;j<=k+1;++j)*q++=(j>=0&&j<width)?l*width+j:packed;
            }
            for(int j=0;j<common;++j)*q++=4*width+j;
        }
    }
};
struct Attacks {
    pulse::Input in;
    pulse::Event ev;
    int64_t limit;
    uint8_t evidence[P][7];
    pulse::Frame row;
    pulse::Beliefs belief;
    void reset(){in.reset();ev.i=pulse::views;ev.field.start=-1000000;limit=0;
                 std::memset(evidence,0,sizeof evidence);}
    void block128(const Plan& g,const float* pcm){
        int sr=g.bank.rate;
        int64_t hit=in.accept(pcm,step,sr,limit);
        if(hit>=0){
            ev.begin(hit);
            limit=hit+int(.042f*sr);
            std::memset(evidence,0,sizeof evidence);
        }
        int i=ev.i;
        if(i==pulse::views||in.edge-ev.field.start<g.attacks.needed(i))return;
        ev.field.extend(g.attacks,in,i);
        auto& x=row;
        auto& y=belief;
        ev.field.observe(g.attacks,i,x);
        g.prior.evaluate(x,ev.memory,y);
        for(int p=0;p<P;++p){
            float* v=y.note[p];
            auto* e=evidence[p];
            for(int j=0;j<4;++j)e[j]=encode(sigmoid(v[j]));
            e[4]=encode(pulse::Event::age(v+4,sr)/(.078f*sr));
            e[5]=encode((i+1.f)/pulse::views);
            e[6]=std::max(e[0],e[6]);
        }
        ++ev.i;
    }
};
struct Ear {
    dyadic::Extractor samples;
    Attacks prior;
    void reset(){samples.reset();prior.reset();}
    bool next(const Plan& g,const float* block,Row& dst){
        prior.block128(g,block);
        bool ready=false;
        for(int j=0;j<step;++j)ready|=samples.push(g.bank,block[j]);
        if(!ready)return false;
        // 4 ms > one input packet. The newest complete observation is
        // available at the end of this packet, including I29.
        auto* end=samples.audio+samples.pos+dyadic::extent;
        float rms=0,noise=0,strongest=0;
        for(int j=-dyadic::hop;j<0;++j){
            rms+=square(end[j])/dyadic::hop;
            noise+=square(end[j]-end[j-1])/dyadic::hop;
        }
        dyadic::Density spec[4];
        for(int l=0;l<4;++l){
            spec[l].add(g.bank,l,end-(dyadic::finest<<l));
            strongest=std::max(strongest,spec[l].maximum);
        }
        samples.peak=std::max(samples.peak*.982f,strongest);
        const float norm=1.f/std::max(1.e-10f,samples.peak);
        constexpr int offset=4*(base-dyadic::first);
        for(int l=0;l<4;++l){
            auto* e=spec[l].energy+offset;
            for(int k=0;k<width;++k){
                float energy=(e[k]+.23f*(e[k-1]+e[k+1]))*norm;
                dst[l*width+k]=energy<1.e-6f?0:encode(1.f+.050171666f*std::log2(energy));
            }
        }
        const float context[]={.65f*db(rms),.65f*db(samples.peak),.65f*db(strongest),
                               ratio(rms,samples.previous),ratio(noise,samples.high),
                               ratio(rms,samples.envelope),ratio(noise,rms),ratio(strongest,samples.peak)};
        for(int j=0;j<common;++j)dst[4*width+j]=encode(context[j]);
        samples.previous=rms;samples.high=noise;samples.envelope+=.18f*(rms-samples.envelope);
        const bool fresh=prior.in.edge-prior.ev.field.start<.097*g.bank.rate;
        for(int p=0;p<P;++p){
            auto* y=dst+pitch_start+p*side;
            y[0]=encode(p/50.f);
            if(fresh)std::memcpy(y+1,prior.evidence[p],7);
            else std::memset(y+1,0,7);
            for(int l=0;l<4;++l)for(int h=0;h<3;++h){
                int k=g.bank.center[p][h];
                float e=0,d=0;
                for(int j=k-1;j<=k+1;++j){
                    e+=spec[l].energy[j];d+=spec[l].movement[j];
                }
                y[8+l*3+h]=encode(.5f+.5f*d/(e+samples.peak*1.e-4f+1.e-11f));
            }
        }
        return true;
    }
};
} // namespace n17
