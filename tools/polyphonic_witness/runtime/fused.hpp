// SPDX-License-Identifier: AGPL-3.0-only
#pragma once
#include "../live_stream.hpp"
#include "current.hpp"
#include <bit>

namespace experts {
// 0.63. Fixed-size working storage, used by the companion worker only.
// No score, target, future frames, or game mode enter this classifier.
struct FusedPresence {
    using Row = std::array<float,pitches>;
    Current head;
    LiveStream::Evidence residual;

    void clear() {
        head.clear();
        residual={};
    }

    std::uint64_t finish(const Detector& detector, std::uint64_t ranked, Current::Estimate* snapshot=nullptr, Row* posterior=nullptr) {
        const auto estimate=head.finish(detector,true);
        if (snapshot) *snapshot=estimate;
        const Row& p=estimate.present;
        const Row& pick=estimate.picked;
        Row sound{},start{},active{},selected{};
        auto stock=ranked;
        for(int m=3;m<pitches;++m) {
            const auto bit=UINT64_C(1)<<m;
            sound[m]=detector.SoundingProbability(m+35);
            start[m]=detector.StartProbability(m+35);
            active[m]=detector.IsSounding(m+35);
            selected[m]=(ranked&bit)!=0;
            if(active[m]) stock|=bit;
        }
        const Row& raw=residual.scores;
        const std::array<const Row*,4> signals{&p,&pick,&sound,&raw};
        std::array<Row,4> sorted;
        for(int i=0;i<4;++i) {
            sorted[i]=*signals[i];
            std::sort(sorted[i].begin(),sorted[i].end());
        }
        std::uint64_t mask=0;
        for(int m=3;m<pitches;++m) {
            const auto bit=UINT64_C(1)<<m;
            if (!(stock&bit) && p[m]<.015f && pick[m]<.04f) continue;
            std::array<double,80> x{static_cast<double>(m),p[m],pick[m],
                active[m],start[m],sound[m],selected[m],raw[m],residual.weights[m],
                estimate.peak[m],estimate.edge[m]};
            int col=11;
            for(int i=0;i<4;++i) {
                const auto& rankedValues=sorted[i];
                const auto& a=*signals[i];
                for(int j=pitches-6;j<pitches;++j) x[col++]=rankedValues[j];
                x[col++]=rankedValues.end()-std::upper_bound(rankedValues.begin(),rankedValues.end(),a[m]);
                for(int shift:{-24,-19,-12,-7,-1,1,7,12,19,24}) {
                    int j=m+shift;
                    x[col++]=(j>=0 && j<pitches) ? a[j] : 0;
                }
            }
            x[col]=std::popcount(stock);
            const double confidence=fusionModel.probability(x);
            if(posterior) (*posterior)[m]=float(confidence);
            if(confidence>=.15) mask|=bit;
        }
        return mask;
    }
};
}
