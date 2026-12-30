// Causal set model. Implements exactly the taps from network23.py.
#pragma once
#include "attack23.hpp"
#include "action23.hpp"
#include "motion20.hpp"
#include "renew23.hpp"

namespace n23 {
constexpr int params=91879,base_size=275396,
              head_size=4+4*(params+action23::weights+motion20::parameters+renew23::parameters);
constexpr int links[]={-24,-19,-12,-7,-5,-4,-2,-1,1,2,4,5,7,12,19,24};
// Shared read-only during callbacks. Frequencies in Hz are built once,
// never inferred from the tuning, incoming sample rate or musical score.
struct Neighbours {
    uint8_t n,q[8];
    float weight[8];
    bool prepare(int p,int h){
        n=0;
        const double target=440.*std::exp2((p+38-69)/12.)*h;
        if(target>=5300.)return true;
        for(int r=0;r<P;++r)if(p!=r)for(int j=1;j<=8;++j){
            const double rival=440.*std::exp2((r+38-69)/12.)*j;
            if(rival>=5300.)continue;
            const double d=(1200./18.)*std::log2(target/rival);
            if(std::abs(d)>=1.)continue;
            if(n==8)return false;
            q[n]=uint8_t(r);
            weight[n++]=float((1.-d*d)*(1.-d*d)/std::sqrt(double(j)));
        }
        return true;
    }
    float privacy(const float* active)const{
        float sum=0.f;
        for(int j=0;j<n;++j)sum+=active[q[j]]*weight[j];
        return 1.f/(1.f+2.f*sum);
    }
};

struct Head {
    n17::Head base;
    groove::Affine<channels,96> local;
    groove::Affine<160,64> change;
    groove::Affine<192,96> fuse;
    groove::Affine<96,64> context;
    groove::Affine<64,11> notes;
    groove::Affine<40,32> pool;
    groove::Affine<32,8> count;
    groove::Affine<64,16> send;
    groove::Affine<80,32> correct;
    groove::Affine<32,4> delta;
    float windows[2*P-1][16];
    groove::Affine<19,8> partial;
    groove::Affine<112,48> decide;
    groove::Affine<48,5> ownership;
    groove::Affine<72,32> split;
    groove::Affine<32,4> rebalance;
    groove::Affine<112,32> observe;
    groove::Affine<96,32> nearby,spaced;
    groove::Affine<32,7> track;
    Neighbours graph[P][8];
    action23::Head valid;
    motion20::Head follow;
    renew23::Head renew;
    bool init(const uint8_t* src,size_t n){
        if(!src || n!=base_size+head_size || !base.init(src,base_size))return false;
        const auto* end=src+n;
        src+=base_size;
        if(std::memcmp(src,"GN23",4)||!finite_weights(src+4,head_size-4))return false;
        src+=4;
        local.load(src);change.load(src);fuse.load(src);context.load(src);
        notes.load(src);pool.load(src);count.load(src);
        send.load(src);correct.load(src);delta.load(src);
        std::memcpy(windows,src,sizeof(windows));src+=sizeof(windows);
        partial.load(src);decide.load(src);ownership.load(src);
        split.load(src);rebalance.load(src);
        observe.load(src);nearby.load(src);spaced.load(src);track.load(src);
        for(int p=0;p<P;++p)for(int h=0;h<8;++h)
            if(!graph[p][h].prepare(p,h+1))return false;
        valid.load(src);follow.load(src);renew.load(src);
        return src==end;
    }
};

struct Scores {float voice[P][16],count[8];};
static_assert(sizeof(Scores)==(16*P+8)*sizeof(float));
struct Memory {
    float a[6][P][16],h[3][P][8],short_history[6][P][4];
    float features1[3][P][32],features2[6][P][32];
    int i;
    void reset(){std::memset(this,0,sizeof(*this));}
    void infer(const Head& net,const Frame& input,Scores& z,bool masked=false){
        float x[P][96],y[P][64],msg[P][6],v[P][64],g[40],sent[P][16];
        for(int p=0;p<P;p+=3){
            float m[3][channels],b[3][96];
            for(int j=0;j<3;++j)for(int k=0;k<channels;++k)m[j][k]=input[p+j][k]*(1.f/255);
            n17::dense3(net.local,m,b);
            std::memcpy(x+p,b,sizeof b);
        }
        summary<8>(x,g);
        for(int p=0;p<P;p+=3){
            float m[3][160],b[3][64];
            for(int j=0;j<3;++j){
                int k=p+j;
                float* q=m[j];
                std::memcpy(q,x[k],96*sizeof(float));
                q+=96;
                for(int lag:{1,3,6}){
                    std::memcpy(q,a[(i+6-lag)%6][k],16*sizeof(float));
                    q+=16;
                }
                std::memcpy(q,g,16*sizeof(float));
                std::memcpy(a[i%6][k],x[k],16*sizeof(float));
            }
            n17::dense3(net.change,m,b);
            std::memcpy(y+p,b,sizeof b);
        }
        for(int p=0;p<P;++p)for(int j=0;j<6;++j)msg[p][j]=std::tanh(y[p][j]);
        summary<8>(y,g);
        for(int p=0;p<P;p+=3){
            float m[3][192],b[3][96],c[3][64];
            for(int j=0;j<3;++j){
                int k=p+j;
                float* q=m[j];
                std::memcpy(q,y[k],64*sizeof(float));
                q+=64;
                for(int lag:links){
                    if(k+lag>=0&&k+lag<P)std::memcpy(q,msg[k+lag],6*sizeof(float));
                    else std::memset(q,0,6*sizeof(float));
                    q+=6;
                }
                for(int lag:{1,3}){
                    std::memcpy(q,h[(i+3-lag)%3][k],8*sizeof(float));
                    q+=8;
                }
                std::memcpy(q,g,16*sizeof(float));
                std::memcpy(h[i%3][k],y[k],8*sizeof(float));
            }
            n17::dense3(net.fuse,m,b);
            n17::dense3(net.context,b,c);
            std::memcpy(v+p,c,sizeof c);
        }
        summary<16>(v,g);
        std::fill(g+32,g+40,-1.e30f);
        for(int p=0;p<P;++p){
            net.notes.apply(v[p],z.voice[p]);
            net.send.apply(v[p],sent[p]);
            float level=.82f*sigmoid(z.voice[p][0]-.43825493f)+.18f*sigmoid(z.voice[p][1]);
            for(auto& a:sent[p])a=std::tanh(a)*level;
        }
        for(int p=0;p<P;++p){
            float input[80],layer[32],delta[4];
            std::memcpy(input,v[p],64*sizeof(float));
            std::fill(input+64,input+80,0.f);
            for(int j=0;j<P;++j)if(j!=p){
                const auto* w=net.windows[P-1+j-p];
                for(int k=0;k<16;++k)input[64+k]+=w[k]*sent[j][k];
            }
            net.correct.apply(input,layer);
            net.delta.apply(layer,delta);
            for(int j=0;j<4;++j)z.voice[p][j]+=delta[j];
            float val=z.voice[p][0];
            for(int j=32;j<40;++j)if(val>g[j])std::swap(val,g[j]);
        }
        float t[32];
        net.pool.apply(g,t);net.count.apply(t,z.count);
        float preliminary[P];
        for(int p=0;p<P;++p)preliminary[p]=sigmoid(.72f*z.voice[p][0]+.28f*z.voice[p][1]-.30f);
        float all=0,dense=0;
        const float mx=*std::max_element(z.count,z.count+7);
        for(int k=0;k<7;++k){
            const float w=std::exp(z.count[k]-mx);
            all+=w;
            if(k>=3)dense+=w;
        }
        dense/=all;
        float ambient[16];
        for(int j=0;j<8;++j){
            ambient[j]=std::tanh(g[j+32]*.25f);
            ambient[j+8]=std::tanh(z.count[j]*.25f);
        }
        for(int p=0;p<P;++p){
            float features[112],u[48],r[5];
            std::memcpy(features,v[p],64*sizeof(float));
            for(int j=0;j<4;++j)features[64+j]=std::tanh(z.voice[p][j]*.25f);
            int o=68;
            for(int gap:{1,3,6}){
                std::memcpy(features+o,short_history[(i+6-gap)%6][p],4*sizeof(float));
                o+=4;
            }
            std::memcpy(short_history[i][p],features+64,4*sizeof(float));
            std::memcpy(features+80,ambient,sizeof ambient);
            // All partials share the same small encoder. Max and mean
            // summaries give a lone reliable upper partial a direct path.
            std::fill(features+96,features+112,0.f);
            float parts[72]={};
            std::memcpy(parts+32,v[p],16*sizeof(float));
            std::memcpy(parts+48,ambient,sizeof ambient);
            std::memcpy(parts+64,features+64,4*sizeof(float));
            parts[69]=1.f;
            const auto* x0=input[p];
            for(int h=0;h<8;++h){
                float q[19],a8[8];
                int n=0;
                for(int j=0;j<4;++j)q[n++]=x0[152+4*h+j]*(1.f/255);
                for(int j=0;j<7;++j)q[n++]=x0[192+7*h+j]*(1.f/255);
                for(int j=0;j<4;++j)q[n++]=x0[256+4*h+j]*(1.f/255);
                for(int j=0;j<4;++j)q[n++]=x0[288+4*h+j]*(1.f/255);
                net.partial.apply(q,a8);
                const float d=net.graph[p][h].privacy(preliminary);
                parts[68]+=.125f*d;
                parts[69]=std::min(parts[69],d);
                parts[70]=std::max(parts[70],d);
                if(!h)parts[71]=d;
                for(int j=0;j<8;++j){
                    float f=std::max(0.f,a8[j]);
                    parts[j]+=.125f*(d*f);
                    parts[8+j]=std::max(parts[8+j],d*f);
                    parts[16+j]+=.125f*((1.f-d)*f);
                    parts[24+j]=std::max(parts[24+j],(1.f-d)*f);
                    features[96+j]+=.125f*f;
                    features[104+j]=std::max(features[104+j],f);
                }
            }
            net.decide.apply(features,u);
            float adj[5];
            net.ownership.apply(u,adj);
            std::memcpy(r,adj,sizeof adj);
            if(!masked){
                float mid[32],change[4];
                net.split.apply(parts,mid);
                net.rebalance.apply(mid,change);
                r[0]+=(1.f-dense)*change[0]+dense*change[2];
                r[2]+=(1.f-dense)*change[1]+dense*change[3];
            }
            z.voice[p][0]+=r[0];
            // The same 112 fields and causal delays as the training network.
            float link[112];
            std::memcpy(link,v[p],64*sizeof(float));
            std::memcpy(link+64,features+96,16*sizeof(float));
            std::memcpy(link+80,ambient,16*sizeof(float));
            std::memcpy(link+96,features+64,4*sizeof(float));
            // Preserve separate pre- and post-sharing adjustments.
            for(int k=0;k<5;++k)link[100+k]=std::tanh(adj[k]*.25f);
            link[105]=std::tanh((r[0]-adj[0])*.25f);
            link[106]=std::tanh((r[2]-adj[2])*.25f);
            for(int k=0;k<5;++k)link[107+k]=input[p][134+k]*(1.f/255);
            float near[96],far[96],a32[32],diff[7];
            net.observe.apply(link,features1[i%3][p]);
            for(int k=0;k<3;++k)
                std::memcpy(near+32*k,features1[(i+3-k)%3][p],32*sizeof(float));
            net.nearby.apply(near,features2[i][p]);
            for(int k=0;k<3;++k)
                std::memcpy(far+32*k,features2[(i+6-2*k)%6][p],32*sizeof(float));
            net.spaced.apply(far,a32);
            for(int k=0;k<32;++k)a32[k]+=features1[i%3][p][k];
            net.track.apply(a32,diff);
            auto* vp=z.voice[p];
            vp[0]+=diff[0];vp[1]+=diff[1];
            for(int k=0;k<4;++k)vp[11+k]=r[1+k]+diff[2+k];
            vp[15]=vp[12]-std::max(vp[13],vp[14])-std::log1p(std::exp(-std::abs(vp[13]-vp[14])))+diff[6];
        }
        i=(i+1)%6;
    }
};

// Compare the best set containing each pitch to the best set without it.
// Ranking is shared with b because tanh is monotone. The exchange margin
// also preserves ordering. No combinatorial enumeration or per-frame heap.
inline void exchange(const float* count,const float* b,float* logits,int* best){
    double norm[7]={1.};
    float top[7],z[P];
    std::fill(top,top+7,-1.e30f);
    for(int p=0;p<P;++p){
        z[p]=6.f*std::tanh(b[p]*(1.f/6));
        const double w=std::exp(double(z[p]));
        for(int k=6;k>0;--k)norm[k]+=norm[k-1]*w;
        int id=p;
        float key=b[p];
        for(int k=0;k<7;++k)if(key>top[k]){
            std::swap(key,top[k]);std::swap(id,best[k]);
        }
    }
    float prefix=0,peak[7]={count[0]};
    for(int k=1;k<=6;++k){
        prefix+=z[best[k-1]];
        peak[k]=count[k]+prefix-float(std::log(norm[k]));
    }
    for(int p=0;p<P;++p){
        float has=-1.e30f,lacks=peak[0];
        for(int k=1;k<=6;++k){
            has=std::max(has,peak[k]-std::max(0.f,z[best[k-1]]-z[p]));
            lacks=std::max(lacks,peak[k]-std::max(0.f,z[p]-z[best[k]]));
        }
        logits[p]=b[p]+.68f*std::clamp((has-lacks)-b[p],-2.2f,2.2f);
    }
}
struct Posterior {
    float prob[P],unadjusted[P],instant[P],phase[P],ring[P],delay[P],playing;
    float previous[P],earlier[P],main_only[P],verified[P],repeat[P];
    int best[7],ordinary[7],unconstrained[7];
    const int* order(float mode)const{
        return mode==0.f?unconstrained:((mode==2.f||mode==4.f)?ordinary:best);
    }
    void read(const Scores& v,bool first){
        float b[P];
        std::fill(best,best+7,-1);
        const float valid=v.count[7];
        playing=sigmoid(valid);
        const float log_valid=std::min(valid,0.f)-std::log1p(std::exp(-std::abs(valid)));
        for(int p=0;p<P;++p){
            const auto* a=v.voice[p];
            const float m=std::max({a[11],a[13],a[14]});
            const float log_odds=a[12]-m-std::log(std::exp(a[11]-m)+std::exp(a[13]-m)+std::exp(a[14]-m));
            const float x=.72f*(a[0]-.43825493f)+.28f*log_odds+log_valid;
            const float y=first?x-1.15f:std::max(x-1.15f,std::min(x+.40f,.68f*x+.32f*phase[p]));
            phase[p]=x;
            instant[p]=sigmoid(x);
            b[p]=y;
            unadjusted[p]=sigmoid(y);
            ring[p]=sigmoid(a[1]);
            // Joint log odds for a newly excited sounding voice, with the
            // scene validity factor. Adjacent frames never vote independently.
            const float m0=std::max({-a[1],-a[15],-a[1]-a[15]});
            const float odds=log_valid-m0-std::log(std::exp(-a[1]-m0)+std::exp(-a[15]-m0)
                                                   +std::exp(-a[1]-a[15]-m0));
            if(first)previous[p]=earlier[p]=-80.f;
            repeat[p]=std::min(odds,std::max(previous[p],earlier[p]));
            earlier[p]=previous[p];previous[p]=odds;
            constexpr float centers[]={1.f,7.f,13.f,19.f,25.f,32.f,43.f};
            float mx=*std::max_element(a+4,a+11),mass=0,u=0;
            for(int j=0;j<7;++j){
                float b=std::exp(a[j+4]-mx);
                mass+=b;u+=centers[j]*b;
            }
            delay[p]=u/mass;
        }
        float logits[P];
        exchange(v.count,b,logits,best);
        std::memcpy(ordinary,best,sizeof ordinary);
        float flat[7];std::fill(flat,flat+7,-1.e30f);
        std::fill(unconstrained,unconstrained+7,-1);
        float top[7];std::fill(top,top+7,-1.e30f);
        std::fill(best,best+7,-1);
        for(int p=0;p<P;++p){
            auto verified_value=[&](float value){
                return value+std::clamp(.58f*(repeat[p]-value)-.20f,0.f,1.55f);};
            const float score=verified_value(logits[p]);
            main_only[p]=sigmoid(logits[p]);
            float alt=verified_value(b[p]);
            unadjusted[p]=sigmoid(alt);
            int spare=p;
            for(int k=0;k<7;++k)if(alt>flat[k]){
                std::swap(alt,flat[k]);std::swap(spare,unconstrained[k]);
            }
            prob[p]=sigmoid(score);verified[p]=score-logits[p];
            float key=score;int id=p;
            for(int k=0;k<7;++k)if(key>top[k]){
                std::swap(key,top[k]);std::swap(id,best[k]);
            }
        }
    }
};
} // namespace n23
