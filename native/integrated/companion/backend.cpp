#include "packed.hpp"
// This translation unit is compiled with the original N24 flags.
#include "port.h"
#include "route24.hpp"
#include <memory>
#include <cstring>
#include <cstdlib>

namespace n24port {
using namespace n24;
static_assert(P==51 && step==128 && sizeof(n24::Policy)==16);
static const auto& package=weights::n24;
static_assert(sizeof package==973024);

struct Resources {
    n24::Network net;
    n24::Policy policy;
    Resources(){
        std::memcpy(&policy,package+8,16);
        if(policy.aux!=0 || !net.init(package+32+113356,859604))std::abort();
    }
};

template<int rate> static const n24::Grid* table(){
    static auto g=[](){
        auto grid=std::make_unique<n24::Grid>();
        if(!grid->prior.init(package+32,113356))std::abort();
        grid->init(rate);
        return grid;
    }();
    return g.get();
}
struct State {
    n24::Session decoder;
    int samples;
};
State* create(int rate){
    if(rate!=44100 && rate!=48000)std::abort();
    static const Resources weights;
    auto state=std::make_unique<State>();
    state->decoder.g=rate==44100?table<44100>():table<48000>();
    state->decoder.net=&weights.net;
    state->decoder.policy=weights.policy;
    reset(state.get());
    return state.release();
}
void reset(State* self){
    self->decoder.reset();
    self->samples=0;
}
void destroy(State* self){delete self;}
int push(State* self,const float* x,View& out){
    Event raw[2*P];
    Sink sink{raw,0,2*P};
    auto& decoder=self->decoder;
    decoder.push(x,sink);
    self->samples+=step;
    if(sink.count>2*P)std::abort();
    for(int j=0;j<sink.count;++j){
        const auto& v=raw[j];
        if(v.midi<38 || v.midi>88 || v.available!=self->samples)std::abort();
        out.events[j]={v.midi,v.on};
    }
    for(int i=0;i<P;++i){
        const auto& v=decoder.state.evidence[i];
        out.attack[i]=v.attack;
        out.ring[i]=v.ring;
        out.sounding[i]=decoder.ledger.v[i].sounding;
    }
    return sink.count;
}
}
