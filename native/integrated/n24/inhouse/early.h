#pragma once
#include "pulse_net.h"

namespace stroke::early {
// Versioned wrapper prevents running a model trained on 12 views with the
// 10-view schedule. The predictor never sees a target or a timing label.
struct Network : pulse::Net {
    bool init(const uint8_t* p,size_t n){
#if defined(GG_FORECAST) || defined(GG_AFFINITY)
        return pulse::Net::init(p,n);
#else
#ifdef GG_CLOSURE
        constexpr char id[]="GGL1";
#else
        constexpr char id[]="GGE1";
#endif
        return p&&n==pulse::Net::bytes+4&&!std::memcmp(p,id,4)
              &&pulse::Net::init(p+4,n-4)&&!roles;
#endif
    }
};

struct Listener {
    pulse::Input input;
    pulse::Event pulse;
    uint64_t held;
    int64_t released_at,starts[P];
    int offsets[P];
    float integral[P];
    void clear(){
        input.reset();
        pulse.i=pulse::views;
        held=0;released_at=0;
        std::fill(starts,starts+P,-1000000);
        std::fill(offsets,offsets+P,0);
    }
    Packet push(const pulse::Grid& g,const Network& net,const float* pcm){
        Packet out{};
        int64_t hit=input.accept(pcm,step,g.rate,released_at);
        if(hit>=0){
            pulse.begin(hit);
            released_at=hit+int(.042f*g.rate);
            std::fill(integral,integral+P,0.f);
        }
        const int i=pulse.i;
        if(i<pulse::views && input.edge-pulse.field.start>=g.needed(i)){
            pulse.field.extend(g,input,i);
            pulse::Frame row;pulse::Beliefs b;
            pulse.field.observe(g,i,row);
            net.evaluate(row,pulse.memory,b);
            out.elapsed=int(input.edge-pulse.field.start);
            for(int p=0;p<P;++p){
                auto flag=bit(p);
                float* h=b.note[p];
#ifdef GG_FORECAST
                for(int k=0;k<4;++k)h[k]=.65f*h[k]+.35f*h[k+10];
#endif
                float rate=std::clamp(2.55f*(h[0]-.55f),-24.f,24.f);
                integral[p]+=std::log1p(std::exp(rate));
                bool report=integral[p]>.69314718f&&h[0]>-.4f;
                int dt=pulse::Event::age(h+4,g.rate);
                float fresh=sigmoid(h[2]);
                bool late=dt>g.rate*.030f&&fresh>.59f&&fresh+pulse.recent[p]>1.22f;
                if((report||late)&&!(pulse.issued&flag)){
                    int off=std::min(dt,out.elapsed-1);
                    int64_t at=pulse.field.start+off;
                    if(at-starts[p]>.042f*g.rate){
                        offsets[p]=off;
                        starts[p]=at;
                        if(held&flag)out.off|=flag;
                        out.attack|=flag;held|=flag;
                        pulse.issued|=flag;
                    }
                }
                if((held&flag)&&!(out.attack&flag)&&i>=5&&
                   input.edge-starts[p]>.09f*g.rate&&sigmoid(h[3])<.05f){
                    held&=~flag;out.off|=flag;
                }
                pulse.recent[p]=fresh;
            }
            ++pulse.i;
        }
        if(input.quiet>.024f*g.rate){
            out.off|=held&~out.attack;
            held&=out.attack;
            pulse.i=pulse::views;
        }
        out.present=held;
        return out;
    }
};
} // namespace stroke::early
