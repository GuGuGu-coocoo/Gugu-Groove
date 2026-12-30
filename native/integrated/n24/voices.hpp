// N17, 0.17.0. Fixed storage per input. Never consult the future part of a clip.
#pragma once
#include "ear.hpp"
#if defined(__AVX2__) && defined(__FMA__)
#include <immintrin.h>
#endif

namespace n17 {
struct Head {
    groove::Affine<input,96> local;
    groove::Affine<96,64> hidden;
    groove::Affine<64,8> message;
    groove::Affine<192,64> mix;
    groove::Affine<64,8> head;
    bool init(const uint8_t* bytes,size_t n){
        if(!bytes||n!=4+68848*4||std::memcmp(bytes,"GN17",4)||!finite_weights(bytes+4,n-4))
            return false;
        bytes+=4;
        local.load(bytes);hidden.load(bytes);message.load(bytes);mix.load(bytes);head.load(bytes);
        return true;
    }
};
using Scores=float[P][8];
// Three pitches share one load of 32 consecutive weights. The summation
// order on every pitch is unchanged. This is not a reduction over time.
template<int N,int M>
inline void dense3(const groove::Affine<N,M>& layer,const float (&x)[3][N],float (&y)[3][M]){
#if defined(__AVX2__) && defined(__FMA__)
    static_assert(M%32==0);
    for(int j=0;j<M;j+=32){
        __m256 h[3][4];
        for(int r=0;r<3;++r)for(int c=0;c<4;++c)
            h[r][c]=_mm256_loadu_ps(layer.b+j+8*c);
        for(int k=0;k<N;++k){
            __m256 a[3];
            for(int r=0;r<3;++r)a[r]=_mm256_set1_ps(x[r][k]);
            for(int c=0;c<4;++c){
                __m256 w=_mm256_loadu_ps(layer.w[k]+j+8*c);
                for(int r=0;r<3;++r)h[r][c]=_mm256_fmadd_ps(a[r],w,h[r][c]);
            }
        }
        for(int r=0;r<3;++r)for(int c=0;c<4;++c)
            _mm256_storeu_ps(y[r]+j+8*c,_mm256_max_ps(h[r][c],_mm256_setzero_ps()));
    }
#else
    for(int r=0;r<3;++r)layer.apply(x[r],y[r]);
#endif
}
struct Timeline {
    Row history[pad];
    int pos;
    void reset(){pos=0;std::memset(history,0,sizeof history);}
    void infer(const Plan& g,const Head& m,Scores& out){
        float hidden[P][64],msg[P][8],global[16];
        const Row& here=history[pos];
        static_assert(P%3==0);
        for(int start=0;start<P;start+=3){
            float x[3][input],h[3][96],h2[3][64];
            for(int r=0;r<3;++r){
                const int p=start+r;
                int n=0;
                for(int lag:taps){
                    const Row& source=history[(pos+pad-lag)%pad];
                    for(auto k:g.lookup[p])x[r][n++]=(k==packed?0.f:source[k])*(1.f/255);
                }
                for(int j=0;j<side;++j)x[r][n++]=here[pitch_start+p*side+j]*(1.f/255);
            }
            dense3(m.local,x,h);
            dense3(m.hidden,h,h2);
            std::memcpy(hidden+start,h2,sizeof h2);
        }
        for(int p=0;p<P;++p){
            m.message.apply(hidden[p],msg[p]);
            for(float& v:msg[p])v=std::tanh(v);
        }
        summary<8>(hidden,global);
        for(int start=0;start<P;start+=3){
            float mixed[3][192],h[3][64];
            for(int r=0;r<3;++r){
                const int p=start+r;
                std::memcpy(mixed[r],hidden[p],64*sizeof(float));
                float* q=mixed[r]+64;
                for(int k:links){
                    if(p+k>=0&&p+k<P)std::memcpy(q,msg[p+k],8*sizeof(float));
                    else std::memset(q,0,8*sizeof(float));
                    q+=8;
                }
                std::memcpy(q,global,sizeof global);
            }
            dense3(m.mix,mixed,h);
            for(int r=0;r<3;++r)m.head.apply(h[r],out[start+r]);
        }
        pos=(pos+1)%pad;
    }
};

struct Tick {
    int edge;
    bool audible;
    struct Pitch {float ring,attack,early,old,age;};
    Pitch voice[P];
};
inline float age_ms(const float* z){
    // Conditional expected lag of a recent onset. This is the estimated
    // start, never the time at which a player can get feedback.
    constexpr float center[]={6,18,30,44};
    const float top=*std::max_element(z,z+4);
    float w=0,sum=0;
    for(int j=0;j<4;++j){
        float p=std::exp(z[j]-top);
        sum+=center[j]*p;w+=p;
    }
    return sum/w;
}
struct Front {
    Ear ear;
    Timeline ctx;
    int gate;
    void reset(){ear.reset();ctx.reset();gate=0;}
    bool feed(const Plan& g,const Head& head,const float* pcm,Tick& t){
        Row& r=ctx.history[ctx.pos];
        if(!ear.next(g,pcm,r))return false;
        // The 4-ms RMS head crosses -50 dBFS at code 138. Hold a short
        // decaying attack long enough to finish classification.
        gate=r[4*width]>=138?10:std::max(0,gate-1);
        t.audible=gate>0;
        t.edge=int(ear.prior.in.edge);
        // Decisions while closed depend only on the dark/low timer. The
        // next open frame still reads the complete preceding observations.
        if(!t.audible){
            ctx.pos=(ctx.pos+1)%pad;
            std::memset(t.voice,0,sizeof t.voice);
            return true;
        }
        Scores z;
        ctx.infer(g,head,z);
        for(int p=0;p<P;++p){
            const float* v=z[p];
            t.voice[p]={sigmoid(v[0]),sigmoid(v[1]),sigmoid(v[2]),sigmoid(v[3]),age_ms(v+4)};
        }
        return true;
    }
};
struct Settings {
    float cutoff,release_margin,weak,old;
};
struct Event {int midi,on,estimated,available;};
struct Sink {
    Event* data;
    int count,limit;
    void post(int p,int on,int at,int edge){
        if(count<limit)data[count]={p+lo,on,at,edge};
        ++count;
    }
};
struct Ledger {
    struct Voice {
        int previous,at,high,low,dark;
        bool sounding,armed;
    };
    Voice voices[P];
    void reset(){
        for(auto& v:voices)v={-1000000,0,0,0,0,false,true};
    }
    void decide(const Tick& t,const Settings& policy,int sr,Sink& sink){
        for(int p=0;p<P;++p){
            const auto& y=t.voice[p];
            auto& v=voices[p];
            if(y.ring<.27f||!t.audible)++v.dark;
            else v.dark=0;
            if(v.sounding&&v.dark>=5){
                sink.post(p,0,t.edge-1,t.edge);v.sounding=false;
            }
            if(y.attack<policy.cutoff*.46f||!t.audible){
                if(++v.low>=3)v.armed=true;
            }else v.low=0;
            float score=y.attack-policy.old*y.old*(1.f-y.early);
            bool rising=t.audible&&y.ring>.36f&&score>=policy.cutoff-policy.weak;
            if(!rising){v.high=0;continue;}
            ++v.high;
            if(!v.armed||t.edge-v.previous<.048f*sr)continue;
            // A weaker voice can accumulate three consecutive observations.
            // A strongly supported pitch can be sent on its very first one.
            bool immediate=score>=policy.cutoff+policy.release_margin;
            bool stable=score>=policy.cutoff&&v.high>=2;
            bool quiet=policy.weak>0&&v.high>=3&&y.ring>=.74f&&y.old<.52f;
            if(!(immediate||stable||quiet))continue;
            int at=std::max(0,t.edge-int(y.age*sr*.001f+.5f));
            at=std::max(v.at+int(v.previous>=0),at);
            if(v.sounding)sink.post(p,0,std::max(at,v.at+1),t.edge);
            sink.post(p,1,at,t.edge);
            v.at=at;v.previous=t.edge;v.armed=false;v.sounding=true;v.dark=0;
        }
    }
};
struct Live {
    const Plan* g;
    const Head* net;
    Settings policy;
    Front front;
    Ledger ledger;
    void reset(){front.reset();ledger.reset();}
    void push(const float* pcm,Sink& sink){
        Tick tick;
        if(front.feed(*g,*net,pcm,tick))ledger.decide(tick,policy,g->bank.rate,sink);
    }
};
} // namespace n17
