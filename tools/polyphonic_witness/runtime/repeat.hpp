// SPDX-License-Identifier: AGPL-3.0-only
#pragma once
#include "fused.hpp"

namespace experts {
#include "repeat.inc"

// Online equivalent of sets.choices + repeat.context. Everything is local to
// one capture epoch. All timestamps here are exclusive native sample indices.
class BlindSets {
    using Mask = std::uint64_t;
    using Row = std::array<float,pitches>;
    struct Snapshot { Mask end; Row present, pick; };
    struct Shape { Mask origin, mask; };
    std::array<Snapshot,8> frames{};
    std::array<Shape,24> history{};
    std::array<Mask,pitches> last{};
    int used=0;
    static Mask bit(int m) {return UINT64_C(1)<<m;}

    double probability(const std::array<Row,3>& signals, Mask mask, Mask pool,
                       int age, Mask origin) const {
        const int n=std::popcount(mask), low=std::countr_zero(mask), high=63-std::countl_zero(mask);
        unsigned classes=0;
        for (Mask v=mask;v;v&=v-1) classes|=1u<<(std::countr_zero(v)%12);
        std::array<double,65> x{};
        int i=0;
        x[i++]=age; x[i++]=n; x[i++]=low+35; x[i++]=high-low; x[i++]=std::popcount(classes);
        for (const Row& a:signals) {
            double lo=1,hi=0,sum=0,prod=1,rival=0,out=0;
            int strong=0;
            for (int m=0;m<pitches;++m) {
                double v=a[m];
                strong+=v>.4;
                if (mask&bit(m)) {
                    lo=std::min(lo,v); hi=std::max(hi,v); sum+=v; prod*=v;
                } else {
                    out+=v;
                    if (pool&bit(m)) rival=std::max(rival,v);
                }
            }
            x[i++]=lo; x[i++]=sum/n; x[i++]=hi; x[i++]=rival;
            x[i++]=lo-rival; x[i++]=strong; x[i++]=prod; x[i++]=out;
        }
        for (int limit:{1,4,20}) {
            int same=0,size=0,total=0,count=0;
            double match=0;
            for(int j=used-1;j>=0 && count<limit;--j) {
                if(history[j].origin>=origin) continue;
                Mask v=history[j].mask;
                ++count; same+=v==mask; size+=std::popcount(v)==n; total+=std::popcount(v);
                match=std::max(match,double(std::popcount(mask&v))/std::popcount(mask|v));
            }
            x[i++]=same; x[i++]=size; x[i++]=match; x[i++]=double(total)/std::max(count,1);
        }
        for(const Row& a:signals) {
            Row outside=a;
            for(Mask v=mask;v;v&=v-1) outside[std::countr_zero(v)]=0;
            for(int m:{low,high}) {
                float rival=0;
                for(int d:{-12,-1,1,12})
                    if(m+d>=0 && m+d<pitches) rival=std::max(rival,outside[m+d]);
                x[i++]=a[m]; x[i++]=rival;
            }
            std::sort(outside.begin(),outside.end());
            for(int j=pitches-4;j<pitches;++j) x[i++]=outside[j];
        }
        return repeatModel.probability(x);
    }
public:
    bool claimPair(Mask mask, Mask origin, unsigned rate) {
        for (Mask v=mask;v;v&=v-1) {
            const auto previous=last[std::countr_zero(v)];
            if (previous && (origin<=previous || origin-previous < 2360ULL*rate/44100)) return false;
        }
        for (Mask v=mask;v;v&=v-1)
            last[std::countr_zero(v)]=origin;
        return true;
    }
    void reset() {used=0; last={}; frames={};}
    void observe(Mask end,const Row& present,const Row& pick) {
        frames[(end/512)%frames.size()]={end,present,pick};
    }
    template<class Inspect = std::nullptr_t>
    Mask classify(const Row& scores,Mask origin,Mask end,int age,unsigned rate,Inspect inspect=nullptr) {
        std::array<Row,3> a{};
        bool ready=false;
        for(const auto& frame:frames) {
            if(!frame.end || frame.end>end || frame.end/512<origin/512) continue;
            ready=true;
            for(int m=0;m<pitches;++m) {
                a[1][m]=std::max(a[1][m],frame.present[m]);
                a[2][m]=std::max(a[2][m],frame.pick[m]);
            }
        }
        if(!ready) return 0;
        Mask strong=0,winner=0;
        double best=-1;
        for(int m=3;m<pitches;++m) {
            if(scores[m]>=.015f) a[0][m]=scores[m];
            if(scores[m]>=.5f) strong|=bit(m);
        }
        std::array<Mask,6> seen{};
        for(bool mixed:{false,true}) {
            std::array<std::pair<double,int>,pitches> order{};
            int count=0;
            for(int m=3;m<pitches;++m) if(a[0][m]>0) {
                double score=mixed ? .6*a[0][m]+.2*a[1][m]+.2*a[2][m] : a[0][m];
                order[count++]={-score,m};
            }
            std::sort(order.begin(),order.begin()+count);
            count=std::min(count,7);
            Mask pool=0,mask=0;
            for(int i=0;i<count;++i) pool|=bit(order[i].second);
            for(int i=0;i<std::min(count,6);++i) {
                mask|=bit(order[i].second);
                if(seen[i]==mask) continue;
                seen[i]=mask;
                double p=probability(a,mask,pool,age,origin);
                if constexpr (requires { inspect(mask,p); }) inspect(mask,p);
                if(p>best) {winner=mask; best=p;}
            }
        }
        if(!seen[0]) return 0;
        if(used && history[used-1].origin==origin) --used;
        if(strong) {
            if(used==int(history.size())) {
                std::move(history.begin()+1,history.end(),history.begin());
                --used;
            }
            history[used++]={origin,strong};
        }
        if(best<.28 || (age==5 && std::popcount(winner)>1 && best<.45)) return 0;
        Mask fresh=0;
        for(Mask v=winner;v;v&=v-1) {
            auto& previous=last[std::countr_zero(v)];
            if(previous && origin-previous < 2360ULL*rate/44100) continue;
            previous=origin; fresh|=v&-v;
        }
        return fresh;
    }
};
}
