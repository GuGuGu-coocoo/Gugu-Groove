// Phase-referenced segments. One history of short complex projections is shared
// by the onset clock and all incomplete attacks. It sees exactly one channel.
#pragma once
#include "frontend.h"

namespace stroke {
using groove::Bin;
using groove::pi;
using groove::dot;
constexpr int lo=groove::lo,P=groove::pitches,partials=8,frequencies=P*partials;
constexpr int step=128,dec=4,block=step/dec,before=16,after=24;
constexpr int ticks[]={4,6,8,10,12,16,20,24};
constexpr int nt=8,channels=80;
using Features=float[P][channels];

struct Bank {
    int rate;
    float kernel[24];
    struct Wave { Bin taps[block]; Bin turn; float cycles; };
    Wave basis[frequencies];
    float win[nt][after],der[nt][after];
    void init(int sr){
        rate=sr;
        float sum=0;
        for(int i=0;i<24;++i){
            float d=pi*(i-11.5f);
            kernel[i]=std::sin(.218f*d)/d*(.54f+.46f*std::cos(d/12));
            sum+=kernel[i];
        }
        for(float& c:kernel)c/=sum;
        for(int p=0;p<P;++p)for(int h=0;h<partials;++h){
            auto& w=basis[p*partials+h];
            float f=440.f*std::exp2((p+lo-69)/12.f)*(h+1);
            w.cycles=f*step/sr;
            const float d=-2*pi*w.cycles/block;
            for(int i=0;i<block;++i)w.taps[i]=f<.113f*sr ? Bin{std::cos(d*i),std::sin(d*i)}:Bin{};
            w.turn={std::cos(d*block),std::sin(d*block)};
        }
        for(int t=0;t<nt;++t)for(int j=0;j<ticks[t];++j){
            float u=(j+.5f)/ticks[t]*2*pi;
            win[t][j]=1.f-std::cos(u);
            der[t][j]=-std::sin(u);
        }
    }
};
struct Tile {
    Bin band[frequencies];
    float power,diff,peak,bass,hf;
};
inline float square(float v){return v*v;}
inline float logscale(float e){return std::log2(1.f+e*16384)*(1.f/12);}
inline float db(float e){return std::log2(1.f+e*1.e10f)*.05f;}
inline float ratio(float a,float b){return a/(a+b+1.e-12f);}

struct History {
    static constexpr int capacity=before+after;
    Tile memory[capacity];
    int pos;
    float tail[24+step];
    void reset(){pos=0;std::memset(memory,0,sizeof memory);std::memset(tail,0,sizeof tail);}
    const Tile& age(int k) const{return memory[(pos+capacity-1-k)%capacity];}
    void update(const Bank& bank,const float* src){
        analyze(memory[pos],tail,bank,src);
        pos=(pos+1)%capacity;
    }
    static void analyze(Tile& curr,float* tail,const Bank& bank,const float* src){
        std::memmove(tail,tail+step,24*sizeof(float));
        std::memcpy(tail+24,src,step*sizeof(float));
        float power=0,high=0,peak=0,diff=0,low=0;
        for(int i=24;i<24+step;++i){
            float v=tail[i];
            power+=v*v;peak=std::max(peak,std::abs(v));
            diff+=square(v-tail[i-1]);
            high+=square(v-2*tail[i-1]+tail[i-2]);
            low+=square(v-tail[i-17]);
        }
        curr.power=power/step;curr.diff=diff/step;
        curr.hf=high/step;curr.bass=low/step;curr.peak=peak;
        float x[block];
        for(int i=0;i<block;++i){
            float a=0,b=0;
            for(int j=0;j<24;j+=2){
                a+=bank.kernel[j]*tail[i*4+4+j];b+=bank.kernel[j+1]*tail[i*4+5+j];
            }
            x[i]=(a+b)/block;
        }
        // Accumulate in four independent lanes. No runtime sine or cosine.
        for(int j=0;j<frequencies;++j){
            const Bin* t=bank.basis[j].taps;
            Bin a{},b{},c{},d{};
            for(int i=0;i<block;i+=4){
                a=a+t[i]*x[i];b=b+t[i+1]*x[i+1];c=c+t[i+2]*x[i+2];d=d+t[i+3]*x[i+3];
            }
            curr.band[j]=(a+b)+(c+d);
        }
    }
    void observe(const Bank& bank,int index,Features& dest) const {
        const int n=ticks[index];
        const Tile* z[after+before];
        for(int j=0;j<n+before;++j)z[j]=&age(n+before-1-j);
        const auto* a=z+before;
        float power=0,low=0,diff=0,hf=0,prior=0,preHF=0,preDiff=0,early=0,late=0,peak=0;
        for(int j=0;j<before;++j){
            prior+=z[j]->power;preDiff+=z[j]->diff;preHF+=z[j]->hf;
        }
        for(int j=0;j<n;++j){
            power+=a[j]->power;low+=a[j]->bass;diff+=a[j]->diff;hf+=a[j]->hf;
            peak=std::max(peak,a[j]->peak);
            if(j<n/2)early+=a[j]->power;else late+=a[j]->power;
        }
        const float norm=1.f/(power*n+1.e-12f);
        const float base=prior/before,level=power/n;
        const float global[15]={db(level),db(base),ratio(level,base),ratio(diff/n,preDiff/before),
            ratio(hf/n,preHF/before),ratio(early,late),ratio(low,power),ratio(diff,power),ratio(hf,diff),
            db(a[0]->diff),db(a[n-1]->diff),db(a[n-1]->power),ratio(peak*peak,8*level),
            n*step*(12.5f/bank.rate),ratio(early,base*n*.5f)};
        for(int p=0;p<P;++p){
            auto& row=dest[p];
            row[64]=p/50.f;
            std::copy(global,global+15,row+65);
            for(int h=0;h<partials;++h){
                int k=p*partials+h;
                const auto& wave=bank.basis[k];
                Bin phase{1,0},old{},newSum{},dh{},center{},first{},last{};
                for(int j=0;j<before;++j){
                    Bin v=z[j]->band[k]*phase;
                    old=old+v*bank.win[5][j];
                    phase=phase*wave.turn;
                }
                for(int j=0;j<n;++j){
                    Bin v=a[j]->band[k]*phase;
                    newSum=newSum+v;
                    center=center+v*bank.win[index][j];
                    dh=dh+v*bank.der[index][j];
                    if(j<n/2) first=first+v;else last=last+v;
                    phase=phase*wave.turn;
                }
                Bin prev=old*(float(n)/before);
                Bin novelty=center-prev;
                float e=dot(center,center),v=dot(newSum,newSum);
                float denom=1.f/(e+power*n*1.e-5f+1.e-12f);
                float delta=(center.r*dh.i-center.i*dh.r)*denom/(.165f+.016f*wave.cycles*n);
                float amp=logscale(e*norm);
                float* d=row+h*8;
                d[0]=amp;
                d[1]=amp/(1+delta*delta);
                d[2]=amp*(.5f+.5f*std::clamp(delta,-1.f,1.f));
                d[3]=amp*(.5f+.5f*std::clamp(dot(center,dh)*denom,-1.f,1.f));
                d[4]=logscale(v*norm);
                d[5]=logscale(dot(prev,prev)*norm);
                d[6]=logscale(dot(novelty,novelty)*norm);
                d[7]=ratio(dot(last,last),dot(first,first)+power*n*.00015f);
            }
        }
        for(auto& r:dest)for(auto& v:r)v=int(std::clamp(v,0.f,2.55f)*100+.5f)*.01f;
    }
};
} // namespace stroke
