#include <cstring>
#include "packed.hpp"
#include "../live.h"
// SPDX-License-Identifier: AGPL-3.0-only
// State belongs to one reader, not the audio callback.
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <memory>
#include "PolyNoteDetector.h"
#include "fft.hpp"
#include "convert.hpp"

namespace experts {
constexpr int pitches=54, dim=105+37+80;
using Detector=guitarfx::PolyNoteDetector;
using Vector=std::array<double,103>;
struct LiveStream {
    struct Evidence {std::array<float,pitches> scores{}, weights{};};
};
using weights::bank;
using weights::gram;
using weights::atoms;
inline const float stepSize=weights::stepSize[0];
}
#include "harmonic.hpp"

namespace experts {
struct Candidate {
    float edge, midi;
    std::array<float,dim> x;
};

static_assert(sizeof(Candidate)==(dim+2)*4 && sizeof(Prediction)==20);

template<int inputs,int outputs> struct Layer {
    float w[outputs][inputs], b[outputs];
    void apply(const float* x, float* y, bool relu) const {
        for(int j=0;j<outputs;++j) {
            float a[8]{};
            static_assert(inputs%8==0);
            for(int i=0;i<inputs;++i) a[i%8]+=w[j][i]*x[i];
            float s=b[j];
            for(float v:a) s+=v;
            y[j]=relu?std::max(s,0.f):s;
        }
    }
};
struct Model {
    float mean[dim], scale[dim];
    Layer<224,64> first;
    Layer<64,32> second;
    Layer<32,3> last;
    Prediction predict(const Candidate& r) const {
        float z[224]{},a[64],b[32],y[3];
        for(int j=0;j<dim;++j) z[j]=std::clamp((r.x[j]-mean[j])*scale[j],-6.f,6.f);
        first.apply(z,a,true);
        second.apply(a,b,true);
        last.apply(b,y,false);
        for(auto& p:y) p=1.f/(1.f+std::exp(-p));
        return {r.edge,r.midi,y[0],y[1],y[2]};
    }
};

// Hooks at the old head interfaces. No historical posterior weights are loaded.
// The independent delayed N24 and the two fits enter the new joint network.
struct Rows {
    std::array<Candidate,pitches> rows;
    Model model;

    Prediction* results;
    int count=0;
    unsigned end=0;
};
thread_local Rows* active=nullptr;
struct Hold {
    double probability(const std::array<double,105>& x) const {
        auto& row=active->rows[int(x[0])];
        std::copy(x.begin(),x.end(),row.x.begin());
        return std::max({x[2],x[3],x[5]});
    }
};
struct Pick {
    double probability(const std::array<double,105>& x) const { return std::max(x[2],x[4]); }
};
struct Combine {
    double probability(const std::array<double,80>& x) const {
        auto& r=active->rows[int(x[0])];
        r.midi=float(x[0]+35);
        r.edge=float(active->end);
        std::copy(x.begin(),x.end(),r.x.begin()+142);
        const int k=active->count++;

        active->results[k]=active->model.predict(r);
        return active->results[k].held;
    }
};
constexpr Hold heldModel{};
constexpr Pick pickedModel{};
constexpr Combine fusionModel{};
}
#include "fused.hpp"

namespace experts {
struct Companion {
    Convert48 convert;
    Detector detector;
    HarmonicFit delta;
    FusedPresence fusion;
    Rows sink;
    explicit Companion(int sr) {
        static_assert(sizeof(Model)==sizeof(weights::fusion));
        std::memcpy(&sink.model,weights::fusion,sizeof(Model));
        detector.Prepare(sr,guitarfx::poly_note_model::Model());
    }
    void consume(const float* pcm,int edge,int sr) {
        float zeros[64]{}, converted[128];
        auto attack=[&](Detector::Event e) {
            if(e.type==Detector::Event::Type::Start) fusion.head.attack(e.note);
        };
        // Half-block phase offset. The last completed detector frame ends
        // 64 samples behind the spectra, never beyond the delivery clock.
        if (edge==128) detector.Process(zeros,64,attack);
        {
            detector.Process(pcm,128,attack);
            fusion.head.observe(detector);
            const int n=sr==44100?128:convert.push(pcm,128,converted);
            const auto* x=sr==44100?pcm:converted;
            fusion.head.push(x,n);
            delta.push(x,n);
            if (edge%512) return;
            sink.end=edge;
            delta.fit(2,236);
            std::uint64_t ranked=0;
            for(int m=3;m<pitches;++m) {
                auto& r=sink.rows[m].x;
                r.fill(0);
                Vector v{};
                delta.append(m,v);
                std::copy(v.begin()+66,v.end(),r.begin()+105);
                fusion.residual.scores[m]=float(v[70]);
                fusion.residual.weights[m]=float(v[66]);
                if(v[66]>.018 && v[70]>.12) ranked|=UINT64_C(1)<<m;
            }
            // The legacy mask is deliberately discarded. New thresholds
            // operate on the exported per-voice probabilities.
            fusion.finish(detector,ranked);
        }
    }
};
}
namespace experts {
Companion *create(int rate) {return new Companion(rate);}
void destroy(Companion *s) {delete s;}
void reset(Companion *s,int) {
    s->convert=Convert48{};
    s->detector.Reset();
    s->delta.~HarmonicFit();
    new (&s->delta) HarmonicFit();
    s->fusion.~FusedPresence(); new (&s->fusion) FusedPresence();
    s->sink.rows={};
}
int update(Companion *s,int sr,int edge,const float *x,Prediction *out) {
    active=&s->sink;
    active->count=0;
    active->results=out;
    s->consume(x,edge,sr);
    active=nullptr;
    return s->sink.count;
}
}
