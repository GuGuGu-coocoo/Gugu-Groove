// A causal bank of nested windows. For a Hann on L samples zero-padded
// to 2L, two shifts in the same rectangular transform supply both the
// window and its derivative. Their complex ratio also measures growth.
// Reassignment background: Auger & Flandrin (1995), Fitz & Fulop (2009).
#pragma once
#include "stroke.h"

namespace stroke::dyadic {
constexpr int hop=48,bands=12,levels=4,layout=levels*bands*3+16,base=12000;
constexpr int finest=128,extent=finest<<(levels-1),sub=4,first=16,grid=400;
using Frame=float[P][layout];
struct Grid {
    int rate,advance;
    float taps[40][32];
    int permutation[extent*2],center[P][bands];
    Bin root[extent];
    float pitchmap[5302];
    void init(int sr){
        rate=sr;advance=sr/300;
        for(int a=0;a<40;++a){
            double total=0;
            for(int j=0;j<32;++j){
                double x=pi*(j-15-a/40.);
                double scale=10400./sr;
                taps[a][j]=float((std::abs(x)<1.e-9?scale:std::sin(scale*x)/x)*(.5+.5*std::cos(x/16)));
                total+=taps[a][j];
            }
            for(float& u:taps[a])u/=float(total);
        }
        for(int i=0;i<extent*2;++i){
            int v=0;
            for(int m=1;m<extent*2;m<<=1)v=2*v+!!(i&m);
            permutation[i]=v;
            if(i<extent){
                double angle=-pi*i/extent;
                root[i]={float(std::cos(angle)),float(std::sin(angle))};
            }
        }
        for(int k=1;k<=5301;++k)
            pitchmap[k]=float(sub*(69-first+12*std::log2(k/440.)));
        constexpr double ratio_by_h[bands]={1,2,3,4,5,6,7,8,.5,1./3,1.5,2.5};
        for(int p=0;p<P;++p)for(int h=0;h<bands;++h){
            double at=sub*(p+lo-first+12*std::log2(ratio_by_h[h]));
            center[p][h]=int(std::lround(at));
        }
    }
    void transform(int l,const float* x,Bin* z)const{
        int len=finest<<l;
        for(int i=0;i<2*len;++i){
            int k=permutation[i]>>(levels-1-l);
            z[i]=k<len?Bin{x[k],0.f}:Bin{};
        }
        for(int size=1;size<2*len;size*=2){
            int inc=extent/size;
            for(int i=0;i<2*len;i+=2*size)for(int j=0;j<size;++j){
                Bin a=z[i+j],b=z[i+j+size]*root[j*inc];
                z[i+j]=a+b;
                z[i+j+size]=a-b;
            }
        }
    }
};
struct Density {
    float energy[grid],movement[grid],maximum;
    // One FFT gives both location (real cross term) and rise (imaginary).
    // Keep the signed slope rather than declaring an onset at a local maximum.
    void add(const Grid& g,int l,const float* x){
        const int len=finest<<l;
        Bin z[extent*2];
        g.transform(l,x,z);
        std::memset(this,0,sizeof(*this));
        float scale=16.f/(3.f*len*len),step_hz=base/(2.f*len);
        for(int k=1;k<len-2;++k){
            const Bin left=z[k==1?2*len-1:k-2],right=z[k+2];
            Bin w=z[k]*.5f-(left+right)*.25f;
            Bin d=(left-right)*.5f;
            float e=dot(w,w);
            if(e<1.e-14f)continue;
            float shift=dot(d,w)/e;
            float freq=(k+shift)*step_hz;
            if(!(freq>=23.f && freq<=5240.f && std::abs(shift)<4.25f))continue;
            int hz=int(freq);
            float loc=g.pitchmap[hz]+(freq-hz)*(g.pitchmap[hz+1]-g.pitchmap[hz]);
            if(loc<2 || loc>=grid-3)continue;
            float slope=std::clamp((d.r*w.i-d.i*w.r)/e,-1.f,1.f);
            int bin=int(loc);
            float right_weight=loc-bin;
            float a=(1.f-right_weight)*scale*e,b=right_weight*scale*e;
            energy[bin]+=a;energy[bin+1]+=b;
            movement[bin]+=a*slope;movement[bin+1]+=b*slope;
        }
        for(int k=1;k<grid-1;++k)
            maximum=std::max(maximum,energy[k]+.75f*(energy[k-1]+energy[k+1]));
    }
    void read(int k,float norm,float* out)const{
        if(k<3||k>=grid-3){out[0]=out[1]=out[2]=0.f;return;}
        auto* e=energy+k;
        auto* d=movement+k;
        float core=e[0]+.68f*(e[-1]+e[1]);
        float area=e[0]+e[1]+e[-1]+.7f*(e[2]+e[-2]);
        float shift=d[0]+d[1]+d[-1]+.7f*(d[2]+d[-2]);
        float height=.0625f*std::log2(1.f+area*norm);
        float inverse=height/(area+1.e-14f);
        out[0]=height;
        out[1]=inverse*core;
        out[2]=.5f*height+.5f*inverse*shift;
    }
};
struct Extractor {
    float buffer[64],audio[extent*2],envelope,previous,peak,high;
    int write,delay,phase,index,pos;
    void reset(){std::memset(this,0,sizeof(*this));delay=16;}
    bool push(const Grid& g,float sample){
        buffer[write]=buffer[write+32]=sample;
        write=(write+1)&31;
        if(delay>0){--delay;return false;}
        const auto* v=g.taps[phase];
        const auto* s=buffer+write;
        float a=0,b=0,c=0,d=0;
        for(int j=0;j<32;j+=4){
            a+=v[j]*s[j];b+=v[j+1]*s[j+1];c+=v[j+2]*s[j+2];d+=v[j+3]*s[j+3];
        }
        audio[pos]=audio[pos+extent]=(a+b)+(c+d);
        pos=(pos+1)&(extent-1);
        phase+=g.advance;delay=phase/40-1;phase%=40;
        if(++index<hop)return false;
        index=0;return true;
    }
    void read(const Grid& g,Frame& y){
        auto* end=audio+pos+extent;
        float energy=0,noise=0,spike=0;
        for(int j=-hop;j<0;++j){
            energy+=square(end[j])/hop;
            noise+=square(end[j]-end[j-1])/hop;
            spike=std::max(spike,square(end[j]));
        }
        Density density[levels];
        float strongest=0;
        for(int l=0;l<levels;++l){
            density[l].add(g,l,end-(finest<<l));
            strongest=std::max(strongest,density[l].maximum);
        }
        peak=std::max(peak*.988f,strongest);
        float norm=65535.f/(peak+1.e-9f);
        float common[16]={0.f,db(energy),db(noise),db(strongest),ratio(energy,previous),
                 ratio(noise,high),ratio(energy,envelope),ratio(noise,energy),
                 ratio(spike,energy*6),ratio(strongest,peak),ratio(strongest,envelope),db(peak)};
        for(int l=0;l<levels;++l)common[12+l]=ratio(density[l].maximum,strongest);
        for(int p=0;p<P;++p){
            auto* out=y[p];
            for(int l=0;l<levels;++l)for(int h=0;h<bands;++h)
                density[l].read(g.center[p][h],norm,out+3*(l*bands+h));
            common[0]=p/50.f;
            std::memcpy(out+3*levels*bands,common,sizeof common);
            for(int k=0;k<layout;++k)out[k]=std::round(std::clamp(out[k],0.f,1.7f)*150.f)/150.f;
        }
        envelope+=.19f*(energy-envelope);
        high+=.24f*(noise-high);
        previous=energy;
    }
};
} // namespace stroke::dyadic
