// SPDX-License-Identifier: AGPL-3.0-only
#pragma once
#include "fused.hpp"

namespace experts::anticipation {
#include "anticipation.inc"
using Mask=std::uint64_t;

// Uses LiveStream's actual trigger. The position is known at age zero,
// regardless of whether either future deadline ends up making a decision.
struct Clock {
    Mask start=0;
    int age=-1;
    template <typename Emit> struct Tap {
        Clock& clock;
        Emit downstream;
        void checkpoint(Mask t,int age) {
            if(age==0)clock.start=t;
            clock.age=age;
        }
        void operator()(const char* kind,unsigned value,Mask end,Mask origin,Mask notes) {
            downstream(kind,value,end,origin,notes);
        }
    };
    auto observe(auto emit) {return Tap<decltype(emit)>{*this,emit};}
};

struct Early {
    using Features=std::array<float,119>;
    using Frame=std::array<std::array<float,10>,51>;
    struct Claim { Mask start,mask; };
    Clock clock;
    std::array<Frame,4> history{};
    Mask last=0;
    Claim first{};
    int index=0,used=0;

    void reset() {
        clock={};
        last=0;
        used=index=0;
        first={};
    }
    // Match the float16 training features. The original live models and
    // their confidence estimates retain their existing precision.
    static float half(float v) {
        if(!v) return 0;
        int e=std::max(-24,std::ilogb(std::abs(v))-10);
        return std::ldexp(std::nearbyint(std::ldexp(v,-e)),e);
    }

    Features features(int m,Mask start,Mask end,int rate,const auto& partials) const {
        Features x{};
        x[0]=m;
        x[1]=clock.age;
        x[2]=static_cast<float>((end-start)*44100.0/rate/236.);
        int col=3;
        const Frame& frame=history[index];
        for(float value:frame[m]) x[col++]=value;
        for(float value:partials) x[col++]=value;
        for(int j=1;j<=3;++j) {
            if(j<used) for(float value:history[(index+4-j)%4][m]) x[col++]=value;
            else col+=10;
        }
        for(int c:{0,1,2,3,5,7}) {
            float a=-1.e20f,b=a,d=a,total=0;
            int strong=0,higher=0;
            for(const auto& row:frame) {
                const float f=row[c];
                if(f>a){d=b;b=a;a=f;}
                else if(f>b){d=b;b=f;}
                else if(f>d)d=f;
                total+=f;
                strong+=f>.5f;
                higher+=f>frame[m][c];
            }
            for(float v:{a,b,d,total-frame[m][c],float(strong),float(higher)}) x[col++]=v;
        }
        for(int step:{-19,-12,-7,-1,1,7,12,19}) {
            int j=m+step;
            for(int c:{0,1,7}) x[col++]=j>=0 && j<51 ? frame[j][c] : 0;
        }
        return x;
    }

    // Reuse the feature rows on the companion worker. No score, new FFT,
    // or capture-thread allocation is required.
    Claim finish(Mask end,int rate,Mask base,Mask stock,const Current::Estimate& snapshot,
                 const FusedPresence::Row& confidence,const auto& fusion) {
        if(last+512!=end)used=0;
        last=end;
        index=(index+1)%4;
        used=std::min(used+1,4);
        auto& h=history[index];
        const auto& f=fusion.head.completed(0);
        for(int j=3;j<pitches;++j) {
            h[j-3]={half(snapshot.present[j]),half(snapshot.picked[j]),half(f.peak[j]),
                    half(f.sound[j]),f.edge[j],f.amp[j],f.gain[j],half(confidence[j]),
                    half(fusion.residual.scores[j]),float((stock>>j)&1)};
        }
        if(!stock || !clock.start || clock.age<0 || clock.age>=5)return {};
        const Mask start=rate==48000 ? base+(clock.start-1)*160/147+1 : clock.start;
        if(start>=end || start==first.start)return {};
        Mask winner=0;
        for(Mask notes=stock; notes; notes&=notes-1) {
            int j=std::countr_zero(notes);
            int m=j-3;
            const auto& a=h[m];
            if(a[7]<.025f && a[1]<.12f && a[3]<.35f) continue;
            const auto x=features(m,start,end,rate,f.spectral[j]);
            if(early_alone.predict(x)[0]<alone_cut ||
               early_teacher.predict(x)[0]<teacher_cut ||
               early_pluck.predict(x)[0]<pluck_cut) continue;
            if(winner)return {};
            winner=Mask{1}<<j;
        }
        if(!winner)return {};
        first={start,winner};
        return first;
    }

    Mask remainder(Mask origin,Mask notes) const {
        return origin==first.start ? notes&~first.mask : notes;
    }
};
}
