// SPDX-License-Identifier: AGPL-3.0-only
#pragma once

#include "voice_attack_model.h"
#include <algorithm>
#include <array>
#include <bit>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <filesystem>
#include <fstream>
#include <limits>
#include <memory>
#include <vector>

namespace joint_pitch {
constexpr int pitches = 54, firstMidi = 35, ranks = 9;
using Posterior = std::array<float, 2 * pitches>;
using Attributes = std::array<float, 8>;

struct Candidate {
    uint64_t mask = 0;
    double merit = -2.0, origin = 0.0;
};

struct Rankings {
    Candidate all, chord;
};

// Enumerate exactly the frozen model's alternatives in its training tie order.
constexpr auto makePatterns() {
    std::array<unsigned, 63> result{};
    size_t i = 0;
    for (unsigned n = 1; n <= 6; ++n) {
        const unsigned prefix = (1u << n) - 1;
        result[i++] = prefix;
        for (unsigned lost = n > 3 ? n-3 : 0; lost < n; ++lost)
            for (unsigned spare = n; spare < n+3; ++spare)
                result[i++] = (prefix ^ (1u << lost)) | (1u << spare);
        if (n >= 3)
            for (unsigned a = n; a < n+3; ++a)
                for (unsigned b = a+1; b < n+3; ++b)
                    result[i++] = ((1u << (n-2))-1) | (1u << a) | (1u << b);
    }
    return result;
}
inline constexpr auto patterns = makePatterns();

class Detector {
    struct Frame { double time; Posterior p; };
    struct Pitch { int index=0; Attributes attr{}; float prior=0; };
    struct Anchor { double origin; bool native; };
    struct Release {
        uint64_t pending=0, released=0;
        double start=-1., pendingOrigin=-1., previous=-1., lastAt=-1., lastOrigin=-1.;
        unsigned runs=0;
    };

    std::unique_ptr<VoiceAttackModel, decltype(&voice_attack_model_destroy)> model{nullptr, voice_attack_model_destroy};
    std::array<Frame, 32> history{};
    unsigned head=0, size=0;
    std::array<Anchor,4> anchors{};
    unsigned count=0;
    uint64_t lastRise=0;
    Release fast, persistent;
    bool recovery;

    const Frame& frame(unsigned i) const { return history[(head+i)%history.size()]; }
    unsigned lower(double time, unsigned last) const {
        unsigned i=0;
        while (i<last && frame(i).time<time) ++i;
        return i;
    }
    void anchor(double origin, bool native) {
        if (origin < 0.) return;
        for (unsigned j=0; j<count; ++j)
            if (std::abs(anchors[j].origin-origin)<.009) return;
        if (count==anchors.size()) {
            std::move(anchors.begin()+1,anchors.end(),anchors.begin());
            --count;
        }
        anchors[count++]={origin,native};
    }

    Rankings rank(double origin, bool native) const {
        const unsigned last=size-1;
        const auto& current=frame(last);
        unsigned before=0;
        while (before<last && frame(before+1).time<=origin-.012) ++before;
        const unsigned older=lower(origin-.052,before);
        const unsigned start=lower(origin-.010,last);
        const unsigned recent=std::max(start,lower(current.time-.012,last));
        std::array<Pitch,ranks> top;
        for (auto& pitch:top) pitch.attr[7]=-1.f;
        float total=0;
        unsigned active=0;
        for (int i=0; i<pitches; ++i) {
            float old=1, prior=0, attack=0, sound=0, joint=0, fresh=0;
            for (unsigned j=older; j<=before; ++j) {
                float s=frame(j).p[2*i+1];
                old=std::min(old,s); prior=std::max(prior,s);
            }
            for (unsigned j=start; j<=last; ++j) {
                const auto& row=frame(j).p;
                float a=row[2*i], s=row[2*i+1];
                attack=std::max(attack,a); sound=std::max(sound,s);
                joint=std::max(joint,a*s);
                if (j>=recent) fresh=std::max(fresh,a);
            }
            float s=current.p[2*i+1], change=std::max(0.f,s-old);
            float support=std::max(.44f*joint+.29f*fresh*s+.27f*attack*sound,
                                   .58f*change+.30f*joint+.12f*current.p[2*i]);
            total+=support;
            active+=s>.5f;
            int k=ranks-1;
            if (support<=top[k].attr[7]) continue;
            while (k>0 && support>top[k-1].attr[7]) { top[k]=top[k-1]; --k; }
            top[k]={i,{s,attack,joint,old,fresh,sound,change,support},prior};
        }

        Rankings out;
        for (unsigned pattern:patterns) {
            std::array<float,43> features{};
            std::fill_n(features.begin(),8,1.f);
            unsigned n=std::popcount(pattern), classes=0, attackCount=0, soundCount=0;
            int bass=pitches, highest=-1;
            float bassPrior=0;
            uint64_t mask=0;
            for (int k=0; k<ranks; ++k) {
                const auto& p=top[k];
                if (!(pattern & (1u<<k))) {
                    for (unsigned j=0;j<8;++j) features[24+j]=std::max(features[24+j],p.attr[j]);
                    continue;
                }
                mask|=UINT64_C(1)<<p.index;
                classes|=1u<<((p.index+firstMidi)%12);
                if (p.index<bass) {bass=p.index; bassPrior=p.prior;}
                highest=std::max(highest,p.index);
                attackCount+=p.attr[4]>=.60f; soundCount+=p.attr[0]>=.50f;
                for (unsigned j=0;j<8;++j) {
                    features[j]=std::min(features[j],p.attr[j]);
                    features[8+j]+=p.attr[j];
                    features[16+j]=std::max(features[16+j],p.attr[j]);
                }
            }
            features[39]=total-features[15];
            for (unsigned j=8;j<16;++j) features[j]/=static_cast<float>(n);
            features[32]=static_cast<float>(n);
            features[33]=static_cast<float>(std::popcount(classes));
            features[34]=static_cast<float>(attackCount);
            features[35]=static_cast<float>(soundCount);
            features[36]=static_cast<float>((highest-bass)/27.);
            features[37]=static_cast<float>((current.time-origin)/.075);
            features[38]=static_cast<float>(active);
            features[40]=features[31]-features[7];
            features[41]=bassPrior; features[42]=native?1.f:0.f;
            const double merit=gg_forest_probability(model.get(),features.data())+.025*(n-1);
            if (merit>out.all.merit) out.all={mask,merit,origin};
            if (n>=3 && merit>out.chord.merit) out.chord={mask,merit,origin};
        }
        return out;
    }

    static bool fastDecision(Release& r,const Candidate& c,double now) {
        if (c.merit<.98) {r.pending=0;return false;}
        if (c.origin-r.lastOrigin<.031 || now-r.lastAt<.047) return false;
        if (r.pending!=c.mask || now-r.start>.026 || std::abs(c.origin-r.pendingOrigin)>.028) {
            r.pending=c.mask; r.start=now; r.pendingOrigin=c.origin;
        }
        if (now-r.start<.005) return false;
        r.lastOrigin=c.origin; r.lastAt=now; r.pending=0;
        return std::popcount(c.mask)>=3;
    }

    static bool persistentDecision(Release& r,const Candidate& c,double now) {
        if (c.merit<.55) {r.runs=0;return false;}
        if (r.pending!=c.mask || std::abs(c.origin-r.pendingOrigin)>.028 || now-r.previous>.014) r.runs=0;
        r.pending=c.mask; r.pendingOrigin=c.origin; r.previous=now;
        if (++r.runs<3) return false;
        const double since=c.origin-r.lastOrigin;
        const bool fresh=since>=.031 && now-r.lastAt>=.047;
        const bool extra=since>=0 && since<.031 && now-r.lastAt>=.005 &&
                         r.released!=c.mask && (r.released&c.mask)==r.released;
        if (!fresh && !extra) return false;
        r.lastOrigin=c.origin; r.lastAt=now; r.released=c.mask;
        return true;
    }

public:
    explicit Detector(const std::filesystem::path& path,bool enabled,bool recoveryEnabled=true) : recovery(recoveryEnabled) {
        if (!enabled) return;
        std::ifstream f(path,std::ios::binary|std::ios::ate);
        auto n=f.tellg();
        if (n>0 && n<=VOICE_ATTACK_MODEL_MAX_BYTES) {
            std::vector<char> bytes(static_cast<size_t>(n));
            if (f.seekg(0).read(bytes.data(),n)) model.reset(joint_pitch_model_load(bytes.data(),bytes.size()));
        }
        if (!model) std::fputs("Joint pitch-set model unavailable\n",stderr);
    }
    bool active(uint32_t rate) const {return model && (rate==44100 || rate==48000);}
    void reset() {head=size=count=0; lastRise=0; fast={}; persistent={};}
    void nativeAnchor(double origin) {anchor(origin,true);}

    template<class Emit> void observe(double now,const Posterior& p,bool gate,Emit emit) {
        uint64_t rising=0;
        for (int i=0;i<pitches;++i) {
            const float old=size>=2?frame(size-2).p[2*i]:0.f;
            if (p[2*i]>=.56f && p[2*i+1]>=.35f && p[2*i]-old>=.18f)
                rising|=UINT64_C(1)<<i;
        }
        if (size==history.size()) {head=(head+1)%history.size(); --size;}
        history[(head+size)%history.size()]={now,p}; ++size;
        if (!gate) {count=0;fast={};persistent={};lastRise=0;return;}
        if (rising&~lastRise) anchor(now-.008,false);
        lastRise=rising;
        unsigned keep=0;
        for (unsigned i=0;i<count;++i)
            if (now+.004-anchors[i].origin<=.075) anchors[keep++]=anchors[i];
        count=keep;
        Rankings best;
        for (unsigned i=0;i<count;++i) {
            if (anchors[i].origin>now) continue;
            auto r=rank(anchors[i].origin,anchors[i].native);
            if (r.all.merit>best.all.merit) best.all=r.all;
            if (r.chord.merit>best.chord.merit) best.chord=r.chord;
        }
        if (best.all.mask==0) return;
        const bool early=fastDecision(fast,best.all,now);
        const bool extra=recovery && persistentDecision(persistent,best.chord,now);
        if (early) emit(best.all);
        if (extra && (!early || best.all.mask!=best.chord.mask || best.all.origin!=best.chord.origin)) emit(best.chord);
    }
};
} // namespace joint_pitch
