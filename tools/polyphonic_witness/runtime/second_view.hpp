// SPDX-License-Identifier: AGPL-3.0-only
#pragma once
#include "compete.hpp"
#include "repeat.hpp"

namespace experts {
// A second time grid for blind decisions only. It has no independent clock
// on the wire and cannot issue an onset or change a published pitch.
class SecondView {
    using Mask=std::uint64_t;
    using Row=std::array<float,pitches>;
    LiveStream grid;
    BlindSets sets;
    VoiceCompetition pair;
    LiveStream::Evidence residual;
    Mask altStart=0, altMask=0, firstStart=0, firstMask=0;
    bool open=false;
public:
    void close() {
        if(!open)return;
        open=false;
        altStart=altMask=firstStart=firstMask=0;
        grid.close();
        sets.reset();
        pair={};
        residual={};
    }

    void observe(Mask end,const Row& present,const Row& picked) {
        sets.observe(end,present,picked);
    }

    void push(Mask first,const float* pcm,int n,Mask base,int rate) {
        if(!open) {
            constexpr std::array<float,118> zeros{};
            if(first>=zeros.size())
                grid.push(first-zeros.size(),zeros.data(),zeros.size(),nullptr,&residual);
            open=true;
        }
        LiveStream::Deadline d;
        grid.push(first,pcm,n,nullptr,&residual,&d);
        if(!d.end)return;
        auto native=[=](Mask t){return rate==48000 ? base+(t-1)*160/147+1 : t;};
        const Mask origin=native(d.origin);
        auto mask=sets.classify(residual.scores,origin,native(d.end),d.age,rate);
        const auto proposal=pair.pair(residual.scores,origin,d.age,mask);
        if(!mask && proposal && sets.claimPair(proposal,origin,rate))mask=proposal;
        if(origin!=altStart)altMask=0;
        altStart=origin;
        altMask|=mask;
    }

    Mask resolve(BlindSets& primary, const Row& scores, Mask origin, int age,
                 unsigned rate, Mask mask) {
        if(age==5){firstStart=origin;firstMask=mask;return mask;}
        const Mask delta=std::max(origin,altStart)-std::min(origin,altStart);
        const Mask group=firstMask|mask;
        if(age!=9 || firstStart!=origin || !altMask || delta*1000>15*rate ||
            (firstMask&~altMask) || altMask==group)return mask;
        const Mask difference=group^altMask;
        if(!group) {
            if(std::popcount(altMask)>2)return mask;
        } else if (std::popcount(difference)!=1 || std::popcount(altMask)>6) {
            return mask;
        }
        for(Mask k=difference;k;k&=k-1) {
            const int m=std::countr_zero(k);
            if((scores[m]>=.5f)!=bool(altMask&(Mask{1}<<m)))return mask;
        }
        const Mask add=altMask&~group;
        if(add && !primary.claimPair(add,origin,rate))return mask;
        return altMask&~firstMask;
    }
};
}
