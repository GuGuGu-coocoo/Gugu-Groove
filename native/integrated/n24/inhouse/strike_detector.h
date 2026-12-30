#pragma once
#include "strike_net.h"

namespace stroke {
inline uint64_t bit(int p){return uint64_t(1)<<p;}
inline float sigmoid(float z){return 1.f/(1.f+std::exp(-std::clamp(z,-24.f,24.f)));}

// Compare an independent-pitch posterior with the separately trained count
// head. Temper the count correction. Never fill a chord from a count alone.
struct Selection {
    uint64_t mask=0;
    float empty=0;
    int size=0;
    float voice[P];
    void choose(const Posterior& scores){
        int order[6]={-1,-1,-1,-1,-1,-1};
        double probability[7]={1};
        for(int p=0;p<P;++p){
            double v=1./(1.+std::exp(-double(std::clamp(scores.pitch[p],-30.f,30.f))));
            voice[p]=float(v);
            for(int n=6;n>=1;--n)probability[n]=probability[n]*(1-v)+probability[n-1]*v;
            probability[0]*=1-v;
            if(v<.20f)continue;
            for(int j=0;j<6;++j)if(order[j]<0||scores.pitch[p]>scores.pitch[order[j]]){
                for(int q=5;q>j;--q)order[q]=order[q-1];
                order[j]=p;break;
            }
        }
        double best=-1.e20,acc=0;
        int k=0;
        float peak=*std::max_element(scores.count,scores.count+7);
        double norm=0;
        for(float z:scores.count)norm+=std::exp(z-peak);
        empty=float(std::exp(scores.count[0]-peak)/norm);
        for(int n=0;n<=6;++n){
            if(n){
                int p=order[n-1];if(p<0)break;
                acc+=scores.pitch[p];
            }
            const double objective=acc+.44*(scores.count[n]-std::log(probability[n]+1.e-24));
            if(objective>best){best=objective;k=n;}
        }
        size=k;mask=0;
        for(int n=0;n<k;++n)mask|=bit(order[n]);
    }
};

struct Clock {
    int age;
    float ref,dref,href;
    void clear(){age=4096;ref=dref=href=0;}
    bool push(const History& x,int rate){
        auto& z=x.age(0);
        float e=z.power,d=z.diff,h=z.hf;
        bool first=e>7.e-7f && (ref<4.e-8f || e>5*ref || (d>dref*5+2.e-8f && e>1.24f*ref)
                   || (h>href*7+6.e-9f && d>dref*2.5f));
        bool separated=(age*step>rate*.032f);
        ref+=.165f*(e-ref);
        dref+=.185f*(d-dref);
        href+=.20f*(h-href);
        if(age<4096)++age;
        if(first && separated){age=0;return true;}
        return false;
    }
};

struct Packet {
    uint64_t present,attack,off;
    int elapsed;
};
struct Detector {
    History history;
    Clock clock;
    int age,index;
    uint64_t held,committed,prior;
    int absent[P],since[P];
    float confidence[P];
    void clear(){
        history.reset();clock.clear();
        age=after+1;index=nt;held=committed=prior=0;
        std::fill(absent,absent+P,0);
        std::fill(since,since+P,4096);
        std::fill(confidence,confidence+P,0.f);
    }
    void begin(){
        age=0;index=0;committed=prior=0;
        std::fill(confidence,confidence+P,0.f);
    }

    bool sustained(const Bank& bank,int p) const{
        float power=0;
        for(int j=0;j<12;++j)power+=history.age(j).power;
        if(power<12.e-9f)return false;
        float energy=0;
        for(int h=0;h<5;++h){
            int k=p*partials+h;
            Bin sum{};
            for(int j=0;j<12;++j)sum=sum*bank.basis[k].turn+history.age(j).band[k];
            energy+=dot(sum,sum)/(1.f+.5f*h);
        }
        return energy>12.f*power*.002f;
    }

    template<class Model>
    Packet push(const Bank& bank,const Model& model,const float* pcm){
        history.update(bank,pcm);
        if(clock.push(history,bank.rate))begin();
        Packet out{};
        for(int p=0;p<P;++p){
            if(since[p]<4096)++since[p];
            if((held&bit(p)) && since[p]>10){
                if(sustained(bank,p))absent[p]=0;
                else if(++absent[p]>8){held&=~bit(p);out.off|=bit(p);}
            }
        }
        if(index<nt && ++age==ticks[index]){
            Features f;
            history.observe(bank,index,f);
            Posterior raw;
            model.evaluate(f,raw);
            Selection s;
            s.choose(raw);
            // Delay borderline decisions, never delay a strong supported voice
            // until the final view. At most one claim per pitch and stroke.
            constexpr float now[nt]={.85f,.64f,.64f,.67f,.70f,.72f,.77f,.82f};
            for(int p=0;p<P;++p){
                float v=s.voice[p];
                bool agrees=(prior&bit(p)) && confidence[p]>=.31f && v>=.40f && v+confidence[p]>1.f;
                if((s.mask&bit(p)) && !(committed&bit(p)) && s.empty<.32f &&
                   (v>now[index] || agrees) && since[p]*step>=bank.rate*.040f){
                    if(held&bit(p))out.off|=bit(p);
                    held|=bit(p);committed|=bit(p);out.attack|=bit(p);
                    since[p]=absent[p]=0;
                }
                confidence[p]=v;
            }
            prior=s.mask;
            out.elapsed=age*step;
            ++index;
        }
        out.present=held;
        return out;
    }
};
} // namespace stroke
