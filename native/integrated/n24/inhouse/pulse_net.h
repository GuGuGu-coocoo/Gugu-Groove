#pragma once
#include "pulse.h"
#include "strike_detector.h"

namespace stroke::pulse {
struct Memory {
    int cursor;
    float early[4][P][16],context[3][P][16];
    void reset(){std::memset(this,0,sizeof(*this));}
};
#ifdef GG_FORECAST
constexpr int outputs=14;
#else
constexpr int outputs=10;
#endif
struct Beliefs {
    float note[P][outputs],count[7];
};
struct Net {
    groove::Affine<width,64> local;
    groove::Affine<112,48> change;
    groove::Affine<120,64> contrast;
    static constexpr int span=128, extra=0;
    groove::Affine<span,48> stability;
    groove::Affine<48,outputs> note;
    groove::Affine<32,7> count;
    static constexpr size_t bytes=((width+1)*64+113*48+121*64+(span+1)*48+49*outputs+33*7+extra)*sizeof(float)+4;
    bool roles;
    bool init(const uint8_t* src,size_t n) {
        if(!src||n!=bytes||!finite_weights(src+4,n-4))return false;
        roles=!std::memcmp(src,"GGP2",4);
        if(!roles && std::memcmp(src,"GGP1",4))return false;
        src+=4;
        local.load(src);change.load(src);contrast.load(src);
        stability.load(src);note.load(src);count.load(src);
        return true;
    }
    void unfold(Beliefs& z)const{
        if(!roles)return;
        auto logit=[](float p){
            return std::log(std::max(1.e-10f,p)/std::max(1.e-10f,1.f-p));
        };
        for(auto& b:z.note){
            float sound=sigmoid(b[3]);
            float new_pluck=sound*sigmoid(b[2]);
            b[0]=logit(new_pluck*sigmoid(b[0]));
            b[2]=logit(new_pluck);
        }
    }
    void evaluate(const Frame& x, Memory& past_state,Beliefs& out)const{
        const int k=past_state.cursor;
        float a[P][64],b[P][48],c[P][64],d[P][48],g[32];
        for(int p=0;p<P;++p){
            local.apply(x[p],a[p]);
            float r[112];
            std::memcpy(r,a[p],64*sizeof(float));
            auto& e=past_state.early;
            std::memcpy(r+64,e[(k+3)%4][p],16*sizeof(float));
            std::memcpy(r+80,e[(k+2)%4][p],16*sizeof(float));
            std::memcpy(r+96,e[k%4][p],16*sizeof(float));
            change.apply(r,b[p]);
            std::memcpy(e[k%4][p],a[p],16*sizeof(float));
        }
        summary<8>(b,g);
        for(int p=0;p<P;++p){
            constexpr int links[]={-24,-19,-12,-7,-5,-2,-1,1,2,5,7,12,19,24};
            float r[120];
            std::memcpy(r,b[p],48*sizeof(float));
            for(int j=0;j<14;++j){
                int q=p+links[j];
                if(q<0||q>=P)std::memset(r+48+j*4,0,4*sizeof(float));
                else std::memcpy(r+48+j*4,b[q],4*sizeof(float));
            }
            std::memcpy(r+104,g,16*sizeof(float));
            contrast.apply(r,c[p]);
        }
        summary<8>(c,g);
        for(int p=0;p<P;++p){
            float r[span];
            auto& ctx=past_state.context;
            std::memcpy(r,c[p],64*sizeof(float));
            std::memcpy(r+64,ctx[(k+2)%3][p],16*sizeof(float));
            std::memcpy(r+80,ctx[k%3][p],16*sizeof(float));
            std::memcpy(r+96,a[p],16*sizeof(float));
            std::memcpy(r+112,g,16*sizeof(float));
            stability.apply(r,d[p]);
            note.apply(d[p],out.note[p]);
            std::memcpy(ctx[k%3][p],c[p],16*sizeof(float));
        }
        summary<16>(d,g);
        count.apply(g,out.count);
        past_state.cursor=(k+1)%12;
    }
};

struct Event {
    Field field;
    Memory memory;
    int i;
    uint64_t issued;
    float prior[P],recent[P];
    void begin(int64_t start){
        field.begin(start);memory.reset();
        i=0;issued=0;
        std::fill(prior,prior+P,0.f);
        std::fill(recent,recent+P,0.f);
    }
    static int age(const float* x,int rate){
        float t[6];
        float peak=*std::max_element(x,x+6);
        float total=0;
        for(int j=0;j<6;++j)total+=t[j]=std::exp(x[j]-peak);
        int k=0;
        float cdf=t[k];
        while(k<5 && cdf<.5f*total)cdf+=t[++k];
        constexpr float ms[]={1,13,24,37,53,70};
        return int(ms[k]*(rate*.001f));
    }
};

struct Listener {
    Input input;
    Event pulse;
    uint64_t held;
    int64_t released_at,starts[P];
    int offsets[P];
    void clear(){
        input.reset();
        pulse.i=views;
        held=0;released_at=0;
        std::fill(starts,starts+P,-1000000);
        std::fill(offsets,offsets+P,0);
    }
    template<typename Scorer>
    Packet push(const Grid& g,const Scorer& net,const float* pcm){
        return advance(g,net,input.accept(pcm,step,g.rate,released_at));
    }
    template<typename Scorer>
    Packet advance(const Grid& g,const Scorer& net,int64_t hit){
        Packet out{};
        if(hit>=0){
            pulse.begin(hit);
            released_at=hit+int(.044f*g.rate);
        }
        const int i=pulse.i;
        if(i<views && input.edge-pulse.field.start>=g.needed(i)){
            pulse.field.extend(g,input,i);
            Frame row;Beliefs b;
            pulse.field.observe(g,i,row);
            net.evaluate(row,pulse.memory,b);
            net.unfold(b);
            Posterior z;
            for(int p=0;p<P;++p)z.pitch[p]=b.note[p][0];
            std::copy(b.count,b.count+7,z.count);
            Selection vote;
            vote.choose(z);
            out.elapsed=int(input.edge-pulse.field.start);
            for(int p=0;p<P;++p){
                auto flag=bit(p);
                float v=vote.voice[p],any=sigmoid(b.note[p][2]);
                bool strong=v>.86f && any>.69f;
                bool consistent=(flag&vote.mask) && v>.43f && v+pulse.prior[p]>1.05f;
                bool first=vote.empty<.48f && (strong||consistent||(i>=4 && v>.56f));
                int dt=Event::age(b.note[p]+4,g.rate);
                bool late=dt>g.rate*.03f && any>.59f && any+pulse.recent[p]>1.22f;
                if((first||late) && !(pulse.issued&flag)){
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
                if((held&flag)&&!(out.attack&flag)&&i>=4&&
                   input.edge-starts[p]>.090f*g.rate&&sigmoid(b.note[p][3])<.05f){
                    held&=~flag;out.off|=flag;
                }
                pulse.prior[p]=v;pulse.recent[p]=any;
            }
            ++pulse.i;
        }
        if(input.quiet>.024f*g.rate){
            out.off|=held&~out.attack;
            held&=out.attack;
            pulse.i=views;
        }
        out.present=held;
        return out;
    }
};
} // namespace stroke::pulse
