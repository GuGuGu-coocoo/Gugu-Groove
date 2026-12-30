// A causal prefix observer for the first attack after low-energy history.
// N17 and I29 are evaluated once. No trigger offset, reference, song ID or
// packet count is a feature. The alignment clock is entirely acoustic.
#pragma once
#include "voices.hpp"
#include <cstdlib>

namespace n23 {
using namespace stroke;

constexpr int views=11, channels=320;
using Frame=uint8_t[P][channels];
static_assert(views<=pulse::views && pulse::times[views-1]==34);

// Analytical real-sinusoid fit on each available prefix. Collapse exactly
// shared partials before peeling. All frequency and window tables are shared
// by the streams. No dynamic allocation or trigonometry in the callback.
constexpr int orders=8, maxbins=256, spans=2*views;
struct Dictionary {
    struct Key { float hz; int raw; };
    struct Projection {
        Bin phase[maxbins];
        float cs[maxbins][maxbins],sn[maxbins][maxbins];
        float inv_cos[maxbins],inv_sin[maxbins];
    } tab[spans];
    float proximity[maxbins][maxbins];
    Key keys[maxbins];
    int size,addr[P][orders],slot[views][2];
    static double sinc(double hz,int len){
        const double a=3.141592653589793*hz/12000.;
        return std::abs(a)<1.e-10?1.:std::sin(len*a)/(len*std::sin(a));
    }
    void make(Projection& b,int slices){
        const int len=slices*pulse::length;
        for(int j=0;j<size;++j){
            const double w=keys[j].hz;
            const double angle=3.141592653589793*w*(len-1)/12000.;
            b.phase[j]={float(std::cos(angle)/slices),float(std::sin(angle)/slices)};
            for(int k=0;k<size;++k){
                const double diff=sinc(w-keys[k].hz,len),sum=sinc(w+keys[k].hz,len);
                b.cs[j][k]=float(diff+sum);
                b.sn[j][k]=float(diff-sum);
            }
            b.inv_cos[j]=1.f/b.cs[j][j]; b.inv_sin[j]=1.f/b.sn[j][j];
        }
    }
    void init(const pulse::Grid& g){
        size=0;
        for(int p=0;p<P;++p)for(int h=0;h<orders;++h){
            int i=p*pulse::octaves+h;
            float hz=g.basis[i].freq;
            int& id=addr[p][h];
            id=-1;
            if(hz>=5300)continue;
            for(int j=0;j<size;++j)if(std::abs(keys[j].hz-hz)<.003f){id=j;break;}
            if(id<0){
                if(size>=maxbins)std::abort();
                keys[size]={hz,i};
                id=size++;
            }
        }
        for(int j=0;j<size;++j)for(int k=0;k<size;++k){
            float cents=1200*std::log2(keys[j].hz/keys[k].hz);
            proximity[j][k]=1.f/square(1.f+square(cents/42.f));
        }
        int at[pulse::last+1]={},next=0;
        for(int i=0;i<views;++i)for(int seg=0;seg<2;++seg){
            const int n=pulse::times[i]>>seg;
            if(!at[n]){
                make(tab[next],n);
                at[n]=++next;
            }
            slot[i][seg]=at[n]-1;
        }
    }
    struct Fit {
        float peak[maxbins],after[maxbins],middle[maxbins],final[maxbins];
        float left[4];
    };
    void solve(const Projection& b,const Bin* integrated,float power,int steps,Fit& fit)const{
        float re[maxbins],im[maxbins],e[maxbins];
        const float scale=2.f/(power+1.e-12f);
        for(int j=0;j<size;++j){
            Bin x=integrated[j]*b.phase[j];
            re[j]=x.r;im[j]=x.i;
            fit.peak[j]=0;
        }
        float residual=1.f;
        for(int i=0;i<=steps;++i){
            for(int j=0;j<size;++j)
                e[j]=(square(re[j])*b.inv_cos[j]+square(im[j])*b.inv_sin[j])*scale;
            if(i==1||i==3||i==7||i==steps){
                fit.left[i==1?0:i==3?1:i==7?2:3]=residual;
                if(i!=1)std::memcpy(i==3?fit.after:i==7?fit.middle:fit.final,e,sizeof(float)*size);
            }
            if(i==steps)break;
            int top=0;
            for(int j=1;j<size;++j)if(e[j]>e[top])top=j;
            residual-=e[top];
            const float u=re[top]*b.inv_cos[top],v=im[top]*b.inv_sin[top];
            const float peak=e[top];
            for(int k=0;k<size;++k){
                fit.peak[k]=std::max(fit.peak[k],peak*proximity[top][k]);
                re[k]-=u*b.cs[top][k];
                im[k]-=v*b.sn[top][k];
            }
        }
    }
    void augment(const pulse::Grid& g,const pulse::Slice* z,int view,float power,Frame& row)const{
        const int n=pulse::times[view],m=n/2;
        float recent=0;
        for(int i=n-m;i<n;++i)recent+=z[i].power;
        Bin x[maxbins],y[maxbins];
        for(int k=0;k<size;++k){
            int j=keys[k].raw;
            Bin a{},b{},phase{1,0};
            const Bin rot=g.basis[j].rotate;
            for(int i=0;i<m;++i){
                a=a+z[i].z[j]*phase;
                b=b+z[n-m+i].z[j]*phase;
                phase=phase*rot;
            }
            if(n&1){a=a+z[m].z[j]*phase;phase=phase*rot;}
            x[k]=a+b*phase;
            y[k]=b;
        }
        Fit all,tail;
        solve(tab[slot[view][0]],x,power/n,14,all);
        solve(tab[slot[view][1]],y,recent/m,9,tail);
        for(int p=0;p<P;++p){
            auto* dst=row[p]+192;
            for(int h=0;h<orders;++h){
                int k=addr[p][h];
                if(k<0){std::memset(dst,0,7);dst+=7;continue;}
                for(float v:{all.peak[k],all.after[k],all.middle[k],all.final[k],
                             tail.peak[k],tail.after[k],tail.final[k]})
                    *dst++=n17::encode(.85f*logscale(v));
            }
            for(float r:all.left)*dst++=n17::encode(r);
            for(float r:tail.left)*dst++=n17::encode(r);
        }
    }
};
// A complex step is compared with an arbitrary affine complex envelope.
// Precompute the residualized unit step on each available acoustic prefix.
struct Changes {
    struct Split {float mean,slope,scale;};
    Split table[views][35];
    float inverse[views];
    void init(){
        for(int i=0;i<views;++i){
            int n=pulse::times[i];
            double inv=3./(n*(n*n-1));
            inverse[i]=float(inv);
            for(int k=2;k<=n-2;++k){
                double l=n-k,kl=k*l;
                table[i][k]={float(l/n),float(kl*inv),float(1./(kl/n-kl*kl*inv))};
            }
        }
    }
    struct Result {float gain,residual,position,rise;};
    Result fit(const Bin* series,int view,Bin sum,Bin slope,float energy,float floor)const{
        const int n=pulse::times[view];
        const float residual=std::max(0.f,energy-dot(sum,sum)/n-dot(slope,slope)*inverse[view]);
        Bin b=series[n-1],chosen{};
        float best=0.f;
        int at=0;
        for(int k=n-2;k>=2;--k){
            b=b+series[k];
            const auto& h=table[view][k];
            Bin v=b-sum*h.mean-slope*h.slope;
            float score=dot(v,v)*h.scale;
            if(score>best){best=score;at=k;chosen=b;}
        }
        if(best<=floor)return {best,residual,0.f,0.f};
        Bin start=sum-chosen;
        const float x=dot(start,start)/float(at*at);
        const float y=dot(chosen,chosen)/float((n-at)*(n-at));
        return {best,residual,float(at)/n,y/(x+y+floor/n)};
    }
};
struct Plan : n17::Plan {
    Changes changes;
    Dictionary dict;
    void init(int sr){
        n17::Plan::init(sr);
        dict.init(attacks);changes.init();
    }
};

struct Prefix {
    n17::Front live;
    n17::Tick last;
    int start,view;
    bool routed,has_tick,fresh;
    float pre;
    void reset(){
        live.reset();start=-1000000;view=-1;
        routed=has_tick=fresh=false;pre=0;
        std::memset(&last,0,sizeof last);
    }

    void advance(const Plan& g,const n17::Head& head,const float* pcm){
        auto& a=live.ear.prior;
        int old=a.ev.i;
        has_tick=live.feed(g,head,pcm,last);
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
    }
    int edge()const{return int(live.ear.prior.in.edge);}
    void encode_frame(const Plan& g,Frame& row)const{
        const auto& a=live.ear.prior;
        const auto& event=a.ev.field;
        const auto& b=a.belief;
        const int n=pulse::times[view];
        const auto* z=event.s+pulse::past;
        float power=0,hf=0,early=0,end=0,peak=0;
        for(int i=0;i<n;++i){
            power+=z[i].power;hf+=z[i].attack;
            peak=std::max(peak,z[i].peak);
            if(i<2)early+=z[i].power;
            if(i>=n-2)end+=z[i].power;
        }
        const float maxc=*std::max_element(b.count,b.count+7);
        float total=0,weight[7];
        for(int j=0;j<7;++j)total+=weight[j]=std::exp(b.count[j]-maxc);
        const float common[]={ratio(early*n,power*2),ratio(end*n,power*2),ratio(hf,power),
                ratio(peak*peak*n,8.f*power),ratio(pre*n,power),db(power/n)*.65f};
        for(int p=0;p<P;++p){
            uint8_t* y=row[p];
            for(int j=0;j<128;++j)y[j]=n17::encode(a.row[p][j]/1.7f);
            int pos=128;
            for(int j=0;j<4;++j)y[pos++]=a.evidence[p][j];
            y[pos++]=a.evidence[p][4];y[pos++]=a.evidence[p][6];
            auto v=last.voice[p];
            for(float u:{v.ring,v.attack,v.early,v.old,v.age*.02f})y[pos++]=n17::encode(u);
            for(float x:weight)y[pos++]=n17::encode(x/total);
            for(float x:common)y[pos++]=n17::encode(x);
            // Compare the first 4 ms, the rest, and the last 4 ms after
            // demodulation. A decaying partial can be strong at the cut,
            // whereas a new excitation often builds after that boundary.
            for(int h=0;h<10;++h){
                int k=p*pulse::octaves+h;
                const auto& basis=g.attacks.basis[k];
                Bin front{},back{},all{},phase{1,0};
                // A phase coherent change of complex amplitude is evidence
                // for an excitation. A loud stationary string can be predicted
                // from the samples before a candidate division.
                const int split=n/2;
                Bin early_sum{},late_sum{},trend{},slope{},series[34];
                float incoherent=0;
                for(int i=0;i<n;++i){
                    const Bin q=z[i].z[k]*phase;
                    phase=phase*basis.rotate;all=all+q;
                    if(i<2)front=front+q;
                    if(i>=n-2)back=back+q;
                    incoherent+=dot(q,q);
                    if(h<8){
                        series[i]=q;
                        slope=slope+q*float(2*i+1-n);
                        if(i<split)early_sum=early_sum+q;
                        else late_sum=late_sum+q;
                        trend=trend+q*(float(2*i+1-n)/n);
                    }
                }
                const float f=dot(front,front),r=dot(back,back),s=dot(all,all);
                const float floor=power*n*.000025f+1.e-14f;
                y[pos++]=n17::encode(s/(n*incoherent+floor));
                y[pos++]=n17::encode((n*n*f)/(n*n*f+4*s+floor));
                y[pos++]=n17::encode((n*n*r)/(n*n*r+4*s+floor));
                y[pos++]=n17::encode(.5f+dot(front,back)/(f+r+floor));
                if(h<8){
                    const Bin a=early_sum*(1.f/split),b=late_sum*(1.f/(n-split));
                    const float aa=dot(a,a),bb=dot(b,b),noise=power*(.00012f/n)+1.e-14f;
                    const float err=dot(b-a,b-a);
                    const float cost=aa+bb+noise;
                    uint8_t* dst=y+256+4*h;
                    dst[0]=n17::encode(bb/cost);
                    dst[1]=n17::encode(.5f*err/cost);
                    dst[2]=n17::encode(.5f+dot(all,trend)/(s+dot(trend,trend)+floor));
                    dst[3]=n17::encode(.5f+(a.r*b.i-a.i*b.r)/cost);
                    uint8_t* change=row[p]+288+4*h;
                    if(basis.freq>=5300.f){std::memset(change,0,4);continue;}
                    const float background=power*2.e-6f+1.e-14f;
                    const auto f=g.changes.fit(series,view,all,slope,incoherent,background);
                    change[0]=n17::encode(.85f*logscale(f.gain/(power+1.e-14f)));
                    change[1]=n17::encode(f.gain/(f.residual+background));
                    change[2]=n17::encode(f.position);
                    change[3]=n17::encode(f.rise);
                }
            }
        }
        g.dict.augment(g.attacks,z,view,power,row);
    }
};
} // namespace n23
