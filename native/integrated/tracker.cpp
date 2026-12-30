// 1.2.12. Live pitch readout on the portable analyzer's causal model port.
#define NOMINMAX
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#undef near
#undef far
#include <atomic>
#include "live.h"
#include "n24/route24.hpp"
#include "arrival.hpp"

namespace live {
struct Prepared {
    Filters filters;
    Forecast forecast;
    Onset onset;
    n24::Grid grid;
    n24::Network net;
    n24::Policy policy;
    bool valid;
    explicit Prepared(int rate):filters(rate),forecast(rate),onset(rate){
        const auto *blob=weights::n24;
        std::memcpy(&policy,blob+8,16);
        valid=policy.aux==0&&grid.prior.init(blob+32,113356)&&net.init(blob+32+113356,859604);
        grid.init(rate);
    }
};
template<int rate> const Prepared& prepared(){
    static const auto p=std::make_unique<Prepared>(rate);
    return *p;
}
struct Voice {
    int span,rise,birth,confirmed,music,owner,started,proof;
    int64_t limit;
    int associate(int edge,int sr,const float* z,bool audible){
        if(!audible){owner=0;return 0;}
        bool recent=z[1]>0&&z[1]>z[3],stale=z[3]>0&&z[3]>z[1]&&z[0]>0;
        if(z[0]<=0&&!recent)owner=0;
        if(recent){
            double total=0,mass[6],peak=*std::max_element(z+6,z+12);
            for(int i=0;i<6;++i)total+=(mass[i]=std::exp(z[i+6]-peak));
            double sum=0;int young=0,distant=8;
            for(double v:mass){sum+=v/total;young+=8*(sum<.1);distant+=8*(sum<.9);}
            int64_t at=int64_t(edge)*1000;
            if(!owner||(at-distant*sr>limit&&(z[4]>0||z[2]>0))){
                owner=edge;limit=at-young*sr;
            }
        }
        return stale?-owner:owner;
    }
};
struct Memory {
    PitchNet pitch[2];
    History history;
    Voice voice[P];
    float pcm[4096];
    IntegratedFrame packet;
    bool alarm;
    int contact,clear,edge,filled;
    double tick_db;
    CausalPitchResult out;
    bool periodic(int m,int sr) const {
        int n=int(std::nearbyint(sr/hz(m)));
        if(edge<2*n)return false;
        auto b=pcm+4096-n,a=b-n;
        float energy=norm2(a,n)+norm2(b,n);
        return energy>0&&2*dot(a,b,n)>=.75f*energy;
    }
};
inline float logodds(float p){
    float x=std::clamp(p,.00001f,.99999f);return std::log(x/(1.f-x));
}
}
struct CausalPitchTracker {
    using Frame=IntegratedFrame;
    n24::Session net{};
    live::Memory mem{};
    live::Spectrum fft;
    const live::Prepared& bank;
    experts::Companion *worker;
    std::unique_ptr<unsigned char[]> context;
    CausalOnsetVoiceCallback notify=nullptr;
    void *ctx=nullptr;
    int sr;
    // A single bounded job on the analysis side. No queue, no input lookahead.
    // The capture worker never calls this code. No new job is allowed until
    // the matching sample edge has consumed both results.
    HANDLE ready=nullptr,done=nullptr,thread=nullptr;
    std::atomic<int> pending{0};
    live::History::Row decoded{};
    static DWORD WINAPI decode_pitch(void* ptr){
        auto* t=static_cast<CausalPitchTracker*>(ptr);
        while(WaitForSingleObject(t->ready,INFINITE)==WAIT_OBJECT_0){
            int id=t->pending.load(std::memory_order_acquire);
            if(id<0)break;
            t->mem.pitch[id%2].step(t->bank.filters,t->mem.pcm+4096,id/2,t->decoded);
            t->pending.store(0,std::memory_order_release);
            SetEvent(t->done);
        }
        return 0;
    }
    bool seed=false;
    float block[128];
    explicit CausalPitchTracker(int rate):fft(rate),
        bank(rate==44100?live::prepared<44100>():live::prepared<48000>()),
        worker(experts::create(rate)),context(new unsigned char[gg52_state_size()]),sr(rate) {
        fft.prepare_third();
        net.g=&bank.grid;net.net=&bank.net;net.policy=bank.policy;
        ready=CreateEventW(nullptr,FALSE,FALSE,nullptr);
        done=CreateEventW(nullptr,FALSE,FALSE,nullptr);
        if(ready&&done)thread=CreateThread(nullptr,0,decode_pitch,this,0,nullptr);
    }
    ~CausalPitchTracker(){
        if(thread){
            pending.store(-1,std::memory_order_release);
            SetEvent(ready);
            WaitForSingleObject(thread,INFINITE);
            CloseHandle(thread);
        }
        if(ready)CloseHandle(ready);
        if(done)CloseHandle(done);
        experts::destroy(worker);
    }
    void evidence(){
        using namespace live;
        auto& f=mem.packet;
        auto& h=mem.history;
        auto& y=h.advance();
        int edge=mem.edge,step=edge/128;
        auto end=mem.pcm+4096;
        if(!thread)mem.pitch[(step-1)%2].step(bank.filters,end,(step-1)/2,y);
        experts::Prediction rows[54];
        int n=experts::update(worker,sr,edge,block,rows);
        f.edge=edge;
        f.held=f.starts=f.support=f.renewed=f.extra=f.absent=0;
        f.pair_count=f.offset=0;
        // Each companion call replaces its entire sparse row. A previously
        // proposed voice may have disappeared since the last observation.
        if (edge%512==0) for(auto& voice:y) std::fill_n(voice+9,3,0.f);
        for(int i=0;i<n;++i){
            const auto& v=rows[i];
            int m=int(v.midi)-38;
            if(m<0||m>=P)continue;
            y[m][9]=v.held;y[m][10]=v.attack;y[m][11]=v.age;
            if(v.held<.5f)continue;
            f.held|=uint64_t(1)<<m;
            if(v.attack>=.75f){
                f.starts|=uint64_t(1)<<m;
                f.offset=std::max(f.offset,std::min(edge,std::max(1,int(std::nearbyint(v.age*.032*sr)))));
            }
        }
        const auto& state=net.state;
        bool tick=state.input.has_tick;
        bool audible=tick&&state.input.last.audible;
        bool alarm=fft.impact(end,sr);
        if(thread){
            WaitForSingleObject(done,INFINITE);
            (void)pending.load(std::memory_order_acquire);
            for(int i=0;i<P;++i)std::copy_n(decoded[i],3,y[i]);
        }
        if(mem.alarm&&alarm)mem.contact=edge;
        mem.alarm=alarm;
        bool suspect=mem.contact>0&&edge-mem.contact<.160*sr;
        bool release=false,clear=false,scored=false;
        int strong=0;
        float scores[P];
        uint64_t forecast=0;
        f.measured=tick;
        f.have_view=tick||(f.have_view&&!f.blocked);
        if(tick){
            std::fill_n(f.view,5,0);
            mem.tick_db=10.*std::log10(norm2(block,128)/128+1.e-16);
        }
        for(int m=0;m<P;++m){
            auto& v=mem.voice[m];
            if(!tick){v.birth=v.confirmed=v.music=0;continue;}
            auto z=state.logits.z[m];
            std::copy_n(z,5,y[m]+3);y[m][8]=audible;
            f.owner[m]=v.associate(edge,sr,z,audible);
            float ring=z[0],attack=z[1],old=z[3],p=y[m][0],q=y[m][1];
            float rival=std::max(m?state.logits.z[m-1][0]:-100.f,m+1<P?state.logits.z[m+1][0]:-100.f);
            bool peak=p>std::max(h.prob(m-1),h.prob(m+1));
            bool live=audible&&ring>0,rise=live&&attack>0&&attack>old;
            v.span=live?v.span+1:0;v.rise=rise?v.rise+1:0;
            v.birth=rise&&peak&&q>=.5f?v.birth+1:0;
            v.music=rise&&peak&&q>=.8f&&ring>=1&&attack>=1?v.music+1:0;
            release|=v.music>=3;
            bool strike=v.birth&&(v.birth>=2||(q>=.90f&&ring>=1));
            bool firm=rise&&ring>=1.4f&&attack>=1&&rival<ring&&(v.rise>=2||(ring>=3&&attack>=2));
            bool backed=firm||(v.rise>=3&&ring>=.7f&&old<0&&rival<ring);
            bool visible=audible&&peak&&(p>=.8f||(ring>=-1&&p>=.5f));
            v.confirmed=visible?v.confirmed+1:0;
            uint64_t bit=uint64_t(1)<<m;
            if(firm||strike)f.view[0]|=bit;
            if(backed||strike)f.view[1]|=bit;
            if(v.span>=3)f.view[2]|=bit;
            if(v.span>=4)f.view[3]|=bit;
            if(audible&&rival>1&&rival>ring+2&&ring<.5f)f.view[4]|=bit;
            if(visible&&(v.confirmed>=2||strike))f.held|=bit;
            if(suspect&&v.rise>=3&&ring>2&&attack>1&&old<0){
                ++strong;clear|=mem.periodic(m,sr);
            }
            if(!(audible&&peak&&(p>=.5f||ring>0)))v.started=v.proof=0;
            if(v.birth){
                if(!v.started)v.started=step;
                if(!v.proof&&edge>=2048){
                    if(!scored){bank.forecast.compete(end,fft,scores);scored=true;}
                    if(bank.forecast.proof(end,m,scores))v.proof=step;
                }
            }
            int age=step-v.started;
            if(v.started&&age>0&&p>=.5f){
                f.age[m]=age;
                forecast|=bit;
                if(v.proof&&v.proof<step&&q>=.5f)f.renewed|=bit;
                if(age*128<=.095*sr)f.support|=bit;
            }
        }
        if(clear||strong>=3)mem.clear=edge;
        f.previous_blocked=f.blocked;
        f.blocked=!release&&(alarm||(suspect&&mem.contact>mem.clear));
        if(!f.renewed||!(forecast&(forecast-1)))f.renewed=0;
        f.forecast=f.renewed?forecast:0;
        bool pulse=(step%2)&&tick&&f.view[1]&&!f.previous_blocked;
        bool need=!f.blocked&&(step%2==0||pulse||f.held);
        if(need){
            f.absent=fft.veto(end,h);
            bank.onset.pairs(end,h,f);
        }
        float proposal[P];
        int count=gg52_step(context.get(),sr==44100?weights::context44100:weights::context48000,
                            block,weights::cuts[3],1,need&&f.support?proposal:nullptr);
        if(count>=0){
            for(int i=0;i<P;++i)if(proposal[i]>weights::cuts[3]&&
                (!i||proposal[i]>proposal[i-1])&&(i+1==P||proposal[i]>proposal[i+1]))
                f.extra|=uint64_t(1)<<i;
            if(f.extra==f.support&&!(f.extra&(f.extra-1)))f.extra=0;
        }
    }
    void advance(){
        n24::Event events[102];
        n24::Sink sink{events,0,102};
        mem.edge+=128;
        std::memmove(mem.pcm,mem.pcm+128,3968*sizeof(float));
        std::copy_n(block,128,mem.pcm+3968);
        if(thread){
            pending.store(mem.edge/128-1,std::memory_order_release);
            SetEvent(ready);
        }
        net.push(block,sink);
        evidence();
        const auto& state=net.state;
        if(notify&&!seed&&!mem.packet.blocked)for(int i=0;i<sink.count&&i<sink.limit;++i){
            const auto& e=events[i];
            if(!e.on||e.midi<38||e.midi>88||e.estimated<0||e.estimated>=mem.edge)continue;
            const auto& y=state.evidence[e.midi-38];
            notify(ctx,e.midi,live::logodds(y.attack),live::logodds(y.ring),e.estimated,mem.edge-1);
        }
        seed=false;
        auto& out=mem.out;
        if(uint64_t(mem.edge)*50<(out.rows+1)*sr)return;
        int observed=state.input.last.edge;
        if(observed<=0||observed>mem.edge||mem.edge-observed>128)return;
        out.rows++;
        out.source_end_frame=double(mem.edge);
        out.source_last_frame=observed-1;
        out.rms_db=mem.tick_db;
        out.silent=!state.input.last.audible;
        std::fill_n(out.logits,88,-120.f);
        if(!out.silent)for(int i=0;i<51;++i)
            out.logits[38-21+i]=live::logodds(state.evidence[i].ring);
    }
};
extern "C" {
const char* causal_pitch_model_version(){return "integrated-1.2.12";}
const IntegratedFrame* integrated_frame(const CausalPitchTracker* t){return t?&t->mem.packet:nullptr;}
void causal_pitch_tracker_reset(CausalPitchTracker* t){
    if(!t)return;
    t->net.reset();
    std::memset(&t->mem,0,sizeof(t->mem));
    t->mem.out.silent=true;t->seed=false;
    gg52_reset(t->context.get());
    experts::reset(t->worker,t->sr);
}
CausalPitchTracker* causal_pitch_tracker_create(double rate){
    if(rate!=44100&&rate!=48000)return nullptr;
    auto t=std::make_unique<CausalPitchTracker>(int(rate));
    if(!t->bank.valid)return nullptr;
    causal_pitch_tracker_reset(t.get());
    return t.release();
}
void causal_pitch_tracker_destroy(CausalPitchTracker* t){delete t;}
void causal_pitch_tracker_observe_onsets(CausalPitchTracker* t,CausalOnsetVoiceCallback cb,void* ctx){
    if(!t)return;
    if(cb&&!t->notify)t->seed=t->mem.edge!=0||t->mem.filled!=0;
    t->notify=cb;t->ctx=ctx;
}
unsigned causal_pitch_tracker_feed(CausalPitchTracker* t,const float* x,size_t n){
    if(!t||!x)return 0;
    auto before=t->mem.out.rows;
    while(n){
        int size=int(std::min(n,size_t(128-t->mem.filled)));
        std::copy_n(x,size,t->block+t->mem.filled);
        x+=size;n-=size;t->mem.filled+=size;
        if(t->mem.filled==128){t->advance();t->mem.filled=0;}
    }
    return unsigned(t->mem.out.rows-before);
}
const CausalPitchResult* causal_pitch_tracker_result(const CausalPitchTracker* t){return t?&t->mem.out:nullptr;}
const float* causal_pitch_tracker_features(const CausalPitchTracker*){return nullptr;}
}
