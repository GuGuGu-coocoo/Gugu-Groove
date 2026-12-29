// SPDX-License-Identifier: AGPL-3.0-only
#pragma once
#include "fused.hpp"

namespace experts {
// A weak adjacent hypothesis needs a second frame. Only the raw
// probability from the immediately preceding hop can support a weak release.
struct VoiceCompetition {
    using Mask = std::uint64_t;
    using Row = FusedPresence::Row;
    Row previous{};
    Mask refine(Mask raw, const Row& p) {
        for (int m=3; m<pitches; ++m) {
            const auto bit=Mask{1}<<m;
            const float competitor=std::max(p[m-1],m+1<pitches ? p[m+1] : 0.f);
            if (competitor>.5f && p[m]<.5f && previous[m]<.15f) raw &= ~bit;
            if (competitor<.15f && p[m]>=.10f && previous[m]>=.15f) raw |= bit;
        }
        previous=p;
        return raw;
    }

    // Never change a delivered attack. When both blind deadlines abstain,
    // require the same two peaks and a clear separation from all other scores.
    Mask first=0;
    Mask stroke=0;
    bool delivered=false;
    Mask pair(const Row& scores, Mask origin, int age, Mask base) {
        Mask peaks=0;
        bool clear=true;
        for(int m=3;m<pitches;++m) {
            if(scores[m]>=.5f) peaks|=Mask{1}<<m;
            if(scores[m]>=.35f && scores[m]<.65f) clear=false;
        }
        if(age==5) {
            first=peaks; stroke=origin; delivered=base!=0;
        } else if(age==9 && !base && !delivered && stroke==origin &&
                  first==peaks && clear && std::popcount(peaks)==2) {
            delivered=true;
            return peaks;
        }
        return base;
    }
};
}
