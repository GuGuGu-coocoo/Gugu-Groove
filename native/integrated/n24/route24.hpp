// Acoustic events alone. The grid, sample clock and every threshold are
// independent of song identity, questions, reference width and clip end.
#pragma once
#include "temporal24.hpp"

namespace n24 {
struct Policy {
    // Normal continuous decision, first attack, weak member, optional RC.
    float fire,first,member,aux;
};
struct Front24 : n23::Prefix {
    void step_audio(const Grid& g,const Network& m,const float* pcm){
        constexpr int views=n23::views;
        auto& a=live.ear.prior;
        int old=a.ev.i;
        auto& ctx=live.ctx;
        auto& r=ctx.history[ctx.pos];
        has_tick=live.ear.next(g,pcm,r);
        const int hit=int(a.ev.field.start);
        fresh=false;
        if(start!=hit){
            start=hit;view=-1;old=0;
            // Use the real signal immediately before this per-sample crossing.
            // The ring is zero only for samples that genuinely predate capture.
            const int span=int(.018f*g.bank.rate);
            auto* past=a.in.at(hit,-span);
            float e=0;
            for(int j=0;j<span;++j)e+=square(past[j]);
            pre=e/span;
            routed=pre<2.8e-6f;
        }
        if(a.ev.i>old){
            view=a.ev.i-1;
            fresh=routed&&view<views;
        }

        if(!has_tick)return;
        live.gate=r[4*width]>=138?10:std::max(0,live.gate-1);
        last.audible=live.gate>0;
        last.edge=edge();
        // N17 is just a feature of the unchanged N23 attack expert.
        // Never use it to decide a continuous onset or release.
        if(!last.audible||!routed||(view>=views-1&&!fresh)||edge()-start>.096f*g.bank.rate){
            ctx.pos=(ctx.pos+1)%pad;
            std::memset(last.voice,0,sizeof last.voice);
            return;
        }
        n17::Scores z;
        ctx.infer(g,m.prefix.base,z);
        for(int p=0;p<P;++p){
            const float* v=z[p];
            last.voice[p]={sigmoid(v[0]),sigmoid(v[1]),sigmoid(v[2]),sigmoid(v[3]),age_ms(v+4)};
        }
    }
};
struct Observation {
    float ring,attack,early,old,repeat,cohort,other_ring,other_attack;
};
struct Observer {
    Front24 input;
    n23::Memory memory;
    n23::Posterior posterior;
    Stream net;
    Estimates logits;
    Innovation innovation;
    uint8_t phase[phase_bytes];
    Observation evidence[P];
    float tap,prev_tap,extra_action;
    bool support;
    void reset(){
        input.reset();memory.reset();net.clear();innovation.clear();
        tap=prev_tap=extra_action=0.f;
        support=false;
        std::memset(&posterior,0,sizeof posterior);std::memset(evidence,0,sizeof evidence);
    }
    void push(const Grid& g,const Network& m,const float* pcm,bool extra){
        const int old_start=input.start,old_view=input.view;
        input.step_audio(g,m,pcm);
        if(input.has_tick){
            const auto& ctx=input.live.ctx;
            const Row& r=ctx.history[(ctx.pos+pad-1)%pad];
            innovation.step_frame(g.phase,input.live.ear.samples,phase);
            support=m.trained_extra&&extra;
            net.infer(g,m,r,phase,support,logits);
            extra_action=0.f;
            for(int p=0;p<P;++p){
                const auto* y=logits.z[p];
                auto& v=evidence[p];
                alignas(32) float quick[8];
                _mm256_store_ps(quick,probability(_mm256_loadu_ps(y)));
                v={quick[0],quick[1],quick[2],quick[3],quick[4],quick[5],.5f,.5f};
                if(support){
                    const auto* a=logits.extra[p];
                    v.other_ring=sigmoid(a[0]);v.other_attack=sigmoid(a[1]);
                    extra_action+=a[3]/P;
                }
            }
            extra_action=sigmoid(extra_action);
        }
        if(old_start!=input.start)tap=prev_tap=0;
        if(input.view>=0&&input.view<n23::views&&(input.view!=old_view||old_start!=input.start)){
            action23::Evidence y;
            y.measure(g.attacks,input.live.ear.prior.ev.field,input.live.ear.prior.in,input.view);
            prev_tap=tap;
            tap=m.prefix.valid.risk(y);
        }
        if(!input.fresh)return;
        if(input.view==0)memory.reset();
        n23::Frame row;
        input.encode_frame(g,row);
        n23::Scores z;
        memory.infer(m.prefix,row,z);
        posterior.read(z,input.view==0);
    }

    float age(int p)const{
        auto* x=logits.z[p]+6;
        float best=*std::max_element(x,x+6);
        float sum=0.f,expected=0.f;
        for(int k=0;k<6;++k){
            float a=std::exp(x[k]-best);
            sum+=a;expected+=a*(4+8*k);
        }
        return expected/sum;
    }
    bool impact()const{
        constexpr float risk=.36f;
        if(input.view<0)return false;
        if(input.view==0)return tap>=.65f*risk;
        const int key=posterior.best[0];
        const bool harmonic=input.view>=2&&key>=0&&posterior.prob[key]>.935f&&
                            posterior.ring[key]>.93f&&posterior.playing>.995f;
        const float paired=.64f*tap+.36f*prev_tap;
        return (paired>=risk||tap>.965f)&&(!harmonic||paired>.90f);
    }
};

inline uint64_t mark(int p){return uint64_t(1)<<p;}
struct Ledger24 {
    struct Voice {
        int previous,at,dark,low,rising,witness;
        bool sounding,armed;
        float last;
    } v[P];
    int origin,spent;
    uint64_t issued;
    float playing;
    bool barred;
    void begin(int at){
        origin=at;spent=0;issued=0;playing=0;barred=false;
    }
    void reset(){
        begin(-1000000);
        for(auto& a:v)a={-1000000,0,0,0,0,0,false,true,0.f};
    }
    void play(int p,int edge,int at,bool associate,Sink& sink){
        auto& a=v[p];
        at=std::clamp(at,0,edge-1);
        at=std::max(a.at+int(a.previous>=0),at);
        if(a.sounding)sink.post(p,0,at,edge);
        sink.post(p,1,at,edge);
        a={edge,at,0,0,0,0,true,false,0.f};
        if(associate&&!(issued&mark(p))){issued|=mark(p);++spent;}
    }
    void continuous(const Observer& node,const Policy& s,int sr,Sink& sink){
        const auto& f=node.input;
        if(!f.has_tick)return;
        const int edge=f.edge(),elapsed=edge-origin;
        const bool group=f.start==origin&&elapsed>=0&&elapsed<=.078f*sr;
        const bool likely_hit=f.start==origin&&elapsed<.119f*sr&&!issued&&
                               (barred||(f.view>=4&&playing<.61f));
        const bool hard_hit=!f.routed&&f.view>=1&&f.view<n23::views&&edge-f.start<.072f*sr&&
                            std::min(node.tap,node.prev_tap)>.71f;
        const float blend=s.aux>0.f?s.aux:0.f;
        for(int p=0;p<P;++p){
            auto& a=v[p];
            const auto& n=node.evidence[p];
            bool here=issued&mark(p);
            float ring=n.ring;
            if(group&&here&&f.last.audible&&elapsed<.066f*sr)ring=std::max(ring,.33f);
            a.dark=(ring<.23f||!f.last.audible)?a.dark+1:0;
            if(a.sounding&&a.dark>=6){
                sink.post(p,0,edge-1,edge);a.sounding=false;
            }
            if(n.attack<.28f||!f.last.audible){
                if(++a.low>=3)a.armed=true;
            }else a.low=0;
            float value=.56f*n.attack+.34f*n.cohort+.10f*n.ring-.22f*n.old*(1.f-n.early);
            if(blend>0.f)value+=blend*(.57f*n.other_attack+.43f*n.other_ring-.53f);
            const bool rising=f.last.audible&&n.ring>.25f&&n.old<.68f&&n.attack>.21f;
            a.rising=rising&&value>=s.fire-.13f?a.rising+1:0;
            a.witness=rising&&n.cohort>.33f&&n.ring>.66f?a.witness+1:0;
            const float twice=std::min(a.last,value);
            a.last=value;
            if(!rising||!a.armed||edge-a.previous<.048f*sr||likely_hit||
               (hard_hit&&!(n.attack>.96f&&n.ring>.88f)))continue;
            if(group&&(f.view<0||barred||(here&&elapsed<.056f*sr)))continue;
            // An already sounding pitch needs separate evidence of a new
            // excitation. A stable chord can otherwise self-trigger.
            if(a.sounding&&n.repeat<.32f&&n.early<.50f&&n.attack<.90f)continue;
            bool instant=value>=std::min(.966f,s.fire+.125f)&&n.ring>.67f;
            bool sustained=twice>=s.fire&&a.rising>=2;
            bool weaker=a.witness>=3&&value>=s.fire-.09f&&n.old<.40f&&n.ring>.74f;
            bool adopt=false;
            if(group){
                if(!here&&spent<6&&elapsed<=.067f*sr){
                    const auto& q=node.posterior;
                    // Recent excitation, supported ringing, and a pitch-specific
                    // acoustic posterior. No assumed chord size is supplied.
                    float fused=.35f*q.prob[p]+.40f*n.cohort+.15f*n.ring+.10f*n.attack;
                    fused+=blend*(.62f*n.other_ring+.38f*n.other_attack-.54f);
                    adopt=playing>.61f&&n.old<.59f&&s.member>=0.f&&
                          (fused>=s.member+.10f||(fused>=s.member&&a.witness>=2));
                }
                if(!adopt){
                    if(elapsed<.033f*sr||value<s.fire-.04f)continue;
                    if(elapsed-node.age(p)*sr*.001f<.025f*sr)continue;
                }
            }
            if(!(instant||sustained||weaker||adopt))continue;
            float onset=edge-node.age(p)*sr*.001f;
            if(adopt&&node.posterior.prob[p]>.16f){
                float prefix=origin+node.posterior.delay[p]*sr*.001f;
                onset=.48f*onset+.52f*prefix;
            }
            play(p,edge,int(onset+.5f),adopt,sink);
        }
    }
    void decide(const Observer& node,const Policy& s,int sr,Sink& sink){
        const auto& f=node.input;
        if(f.routed&&origin!=f.start)begin(f.start);
        if(f.fresh&&f.last.audible){
            playing=std::max(playing,node.posterior.playing);
            barred=node.impact();
        }
        continuous(node,s,sr,sink);
        if(!f.fresh||!f.last.audible||f.start!=origin||barred)return;
        const auto& q=node.posterior;
        for(int i=0;i<6&&spent<6;++i){
            const int p=q.best[i];
            if(p<0||issued&mark(p))continue;
            const auto& n=node.evidence[p];
            const int edge=f.edge();
            if(edge-v[p].previous<.048f*sr)continue;
            float value=q.prob[p];
            // Only mature evidence can modify the isolated N23 proposal.
            // Cap the correction in both directions. Negative aux encodes
            // the unmodified prefix ablation, never an advertised mode.
            if(s.aux>=0.f&&f.view>=2){
                float confirm=.54f*n.cohort+.25f*n.ring+.21f*n.attack;
                float alpha=std::min(.29f,.04f*(f.view-1));
                value+=alpha*(confirm-.46f);
                value+=s.aux*(.6f*n.other_ring+.4f*n.other_attack-.52f)*.64f;
            }
            if(value>=s.first)play(p,edge,origin+int(q.delay[p]*sr*.001f+.5f),true,sink);
        }
    }
};
struct Session {
    const Grid* g;
    const Network* net;
    Policy policy;
    Observer state;
    Ledger24 ledger;
    void reset(){state.reset();ledger.reset();}
    void push(const float* pcm,Sink& sink){
        state.push(*g,*net,pcm,policy.aux>0.f);
        ledger.decide(state,policy,g->bank.rate,sink);
    }
};
} // namespace n24
