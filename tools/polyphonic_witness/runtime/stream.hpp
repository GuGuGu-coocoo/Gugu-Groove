#pragma once
#include <algorithm>
#include <array>
#include <cmath>
#include "dsp/PolyNoteDetector.h"

namespace experts {
using Detector = guitarfx::PolyNoteDetector;
constexpr int pitches = Detector::kNotes;
static_assert(pitches == 54 && Detector::kLowestNote == 35);
struct Node { double value; int left, right, feature; };
using Vector = std::array<double,103>;
struct Forest {
    const Node* nodes;
    const int* roots;
    int count, classes;
    std::array<double,4> bias;
    auto predict(const auto& x) const {
        auto result = bias;
        for (int i=0; i<count; ++i) {
            int j=roots[i];
            while (nodes[j].feature>=0) {
                const Node& n=nodes[j];
                j=x[n.feature]<=n.value ? n.left : n.right;
            }
            result[i%classes]+=nodes[j].value;
        }
        return result;
    }
    double probability(const auto& x) const {
        return 1/(1+std::exp(-predict(x)[0]));
    }
};
#include "weights.inc"
} // namespace experts
#if RESIDUAL
#include "harmonic.hpp"
#endif
namespace experts {

struct Decision { int midi, route, age; long long origin, observed; double probability; };
#if IDENTITY
#include "identity.hpp"
#endif
class Stream {
    using Row=std::array<float,4>;
    using Frame=std::array<Row,pitches>;
    static constexpr int depth=GUARD?27:18;
    std::array<Frame,depth> history{};
#if !RESIDUAL
    std::array<int,pitches> age{};
    std::array<bool,pitches> emitted{},high{};
#endif
    int tick=-1;
    const Frame& past(int d) const { return history[std::max(0,tick-d)%depth]; }
    static float half(float f) {
        // Traces use binary16 for detector features. Round using the same mantissa width.
        if(f==0) return 0;
        const int shift=std::max(-24,std::ilogb(std::abs(f))-10);
        return std::ldexp(std::nearbyint(std::ldexp(f,-shift)),shift);
    }
    Vector features(int m, int a) const {
        Vector x{};
        int i=0;
        x[i++]=m;
        x[i++]=a;
        for(int d:{0,1,3,6,10,17})
            for(float z:past(d)[m]) x[i++]=z;
        for(int shift:{0,4}) {
            Row peak=past(shift)[m];
            std::array<float,pitches> context{};
            for(int d=shift;d<shift+5;++d) {
                auto& frame=past(d);
                for(int k=0;k<4;++k) peak[k]=std::max(peak[k],frame[m][k]);
                for(int n=0;n<pitches;++n) context[n]=std::max(context[n],frame[n][1]);
            }
            for(float v:peak) x[i++]=v;
            context[m]=0;
            auto sorted=context;
            std::sort(sorted.begin(),sorted.end());
            for(int n=pitches-5;n<pitches;++n) x[i++]=sorted[n];
            for(int offset:{-19,-12,-7,-1,1,7,12,19}) {
                int n=m+offset;
                x[i++]=n>=0 && n<pitches ? context[n] : 0;
            }
        }
        for(float v:past(a)[m]) x[i++]=v;
        return x;
    }
#if FUSION
#include "dense.hpp"
#endif
#if RESIDUAL
    int anchor=-100;
    bool strong=false;
    std::array<bool,pitches> sent{};
public:
#if IDENTITY
    ChordIdentity identity;
#endif
    HarmonicFit harmonic;
#if GUARD
#include "recent.hpp"
#endif
    int candidateAge() const {return tick-anchor;}
    bool ranked=false;
    struct Set { unsigned long long mask; long long origin, observed; };
    std::array<Set,6> groups{};
    int groupCount=0;
#endif
public:
    Stream() {
#if !RESIDUAL
        age.fill(100);
#endif
#if FUSION
        published.fill(-100);
#endif
    }
    // Called once per detector hop. Construct a fresh stream at each capture discontinuity.
    template<class Sink>
    void update(const Detector& detector, const std::array<bool,pitches>& starts, int rate, Sink sink) {
        Frame& frame=history[++tick%depth];
        const int hop=detector.HopSamples();
        for(int m=0;m<pitches;++m) {
            int n=m+35;
            frame[m]={float(starts[m]),half(detector.StartProbability(n)),
                      half(detector.SoundingProbability(n)),half(float(detector.Pitch(n)-n))};
        }
#if FUSION || RESIDUAL
        bool now=false,attack=false;
        for(int m=3;m<pitches;++m) {
            attack|=starts[m];
            now|=frame[m][1]>=.72f || starts[m];
        }
        if(now && tick-anchor>=10 && (!strong||attack)) anchor=tick;
        strong=now;
#endif
#if RESIDUAL
        (void)rate;
        int a=tick-anchor;
        groupCount=0;
#if IDENTITY
        identity.code=0;
        if(a==0) identity.delivered=false;
#endif
        if(a==0) sent.fill(false);
        if(a!=5 && a!=9) return;
        harmonic.fit(a,hop);
        std::array<std::pair<double,int>,pitches> scores{};
        for(int m=3;m<pitches;++m) {
            if(!ranked && sent[m]) continue;
            float peak=0;
            for(int i=0;i<=a;++i) peak=std::max(peak,past(i)[m][1]);
            if(peak<=.012f && frame[m][2]<=.12f && harmonic.weight(m)<=.014f) continue;
            auto x=features(m,a);
            x[64]=peak;
            x[65]=frame[m][2]-past(a+5)[m][2];
            harmonic.append(m,x);
            double p=model.probability(x);
            // An offline observer may inspect the score before prefix pruning.
            if constexpr (requires { sink.candidate(m,p); }) sink.candidate(m,p);
            if(ranked) scores[m]={p,m};
            if(sent[m] || p<residualCut) continue;
            sent[m]=true;
            sink(Decision{m+35,0,a,(anchor+1LL)*hop-1,(tick+1LL)*hop,p});
        }
#if IDENTITY
#if GUARD
        rememberStrong(scores,a);
#endif
        identity.update(scores,(anchor+1LL)*hop-1,(tick+1LL)*hop);
#endif
        if(ranked) {
            std::sort(scores.rbegin(),scores.rend());
            if(scores[0].first<.63) return;
            unsigned long long mask=0;
            for(int i=0;i<6 && scores[i].first>=.15;++i) {
                mask|=1ULL<<scores[i].second;
                const auto competitor=scores[i+1].first;
                if(competitor>.35 || competitor>.65*scores[i].first) continue;
                groups[groupCount++]={mask,(anchor+1LL)*hop-1,(tick+1LL)*hop};
            }
        }
#else
        for(int m=3;m<pitches;++m) {
            age[m]=std::min(100,age[m]+1);
            bool up=frame[m][1]>=.38f || frame[m][2]>=.67f;
            if(((up&&!high[m])||starts[m]) && (age[m]>=10 || (starts[m]&&age[m]>=6))) {
                age[m]=0;
                emitted[m]=false;
            }
            high[m]=up;
        }
        for(int a:{5,2,0}) {
#if FUSION
            if(a && tick-anchor==a) group(a,hop,sink);
#endif
            for(int m=3;m<pitches;++m) {
            if(age[m]!=a) continue;
            if(emitted[m]) continue;
            auto x=features(m,a);
            [[maybe_unused]] double lag=0;
#if HAS_AUX
            lag=std::clamp(alignment.predict(x)[0],0.,40.);
            x[64]=prior.probability(x);
#endif
            auto logits=router.predict(x);
            double total=0, score=0;
            int route=0;
            const Forest* heads[]={&head0,&head1,&head2};
            for(int j=0;j<router.classes;++j) {
                const double w=std::exp(logits[j]);
                total+=w;
                int k=j-(router.classes-3);
                if(k<0) continue;
                if(logits[j]>logits[route+router.classes-3]) route=k;
                score+=w*heads[k]->probability(x);
            }
            score=blend*score/total+(1-blend)*common.probability(x);
#if FUSION
            (void)rate;
            merge(m,a,route+1,score,hop,sink);
#else
            const double cut=a==0 ? (route==0?.78:.91) : a==2 ? (route<2?.62:.73) : threshold;
            if(score<std::max(cut,threshold)) continue;
            emitted[m]=true;
            long long end=(tick+1LL)*hop;
            long long origin=end-a*hop-1-std::llrint(correction*lag*rate/1000.);
            sink(Decision{m+35,route+1,a,std::max(0LL,origin),end,score});
#endif
            }
        }
#endif
    }
};
} // namespace experts
