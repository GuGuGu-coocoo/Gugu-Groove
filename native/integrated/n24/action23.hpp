// Independent RC-1 action classifier. Only deterministic, normalized measurements
// of the current excitation are shared.
#pragma once
#include "inhouse/early.h"

namespace action23 {
using namespace stroke;
constexpr int dim=160, layers=11, weights=(dim+1)*32+33*3;
struct Evidence {
    float x[dim];
    void measure(const pulse::Grid& g,const pulse::Field& field,const pulse::Input& in,int view){
        const auto* z=field.s+pulse::past;
        const int n=pulse::times[view];
        float level[4]={},diff[4]={},peak[4]={},total=0,hf=0,high=0;
        for(int j=0;j<n;++j){
            int t=4*j/n;
            level[t]+=z[j].power;
            diff[t]+=z[j].attack;
            peak[t]=std::max(peak[t],square(z[j].peak));
            total+=z[j].power;hf+=z[j].attack;
            high=std::max(high,z[j].power);
        }
        const float norm=1/(n*total+1.e-14f);
        int k=0;
        for(int j=0;j<4;++j){
            x[k++]=ratio(level[j]*4,total);
            x[k++]=ratio(diff[j]*4,hf);
            x[k++]=ratio(diff[j],level[j]*.14f);
            x[k++]=ratio(peak[j]*n,level[j]*32);
        }
        float power[8]={},maxima[8]={},totalTail[8]={},totalFront[8]={};
        float aligned[8]={},overlap[8]={},cloud[8]={},coherent[8]={};
        int bins[8]={};
        float overtone[4]={},maximum[4]={},pair[4]={};
        float contrast=0,primary=0;
        float group[4][8]={};
        for(int p=0;p<P;++p){
            float first=0,later=0,harmonic=0,second=0;
            Bin ref{},predicted{},octave{};
            float fund=0,lock=0,residual=0,bilateral=0,absent=0;
            float higher=0,octweight=0,tail=0,front=0;
            for(int h=0;h<6;++h){
                const int addr=p*pulse::octaves+h;
                const auto& basis=g.basis[addr];
                if(basis.freq>=5300)continue;
                Bin a{},b{},rot{1,0};
                float local=0;
                for(int j=0;j<n;++j){
                    Bin u=z[j].z[addr]*rot;
                    local+=dot(u,u);
                    if(2*j<n)a=a+u;
                    else b=b+u;
                    rot=rot*basis.rotate;
                }
                const Bin all=a+b;
                float v=dot(all,all)*norm;
                float hz=basis.freq;
                int band=(hz>=100)+(hz>=160)+(hz>=250)+(hz>=400)
                        +(hz>=670)+(hz>=1100)+(hz>=2000);
                // Phase persistence, jointly supported partials, frequency
                // spread, and coherent energy relative to all local slices.
                const float left=dot(a,a)*norm,right=dot(b,b)*norm;
                // Unit phasor of the cross spectrum. In a detuned tonal
                // source, the residual rotation of harmonic k is k*theta.
                const Bin cross=Bin{a.r,-a.i}*b;
                const Bin unit=cross*(norm/std::sqrt(left*right+1.e-15f));
                const float support=2*std::sqrt(left*right);
                if(h==0){
                    ref=predicted=unit;
                    fund=support;
                }else{
                    predicted=predicted*ref;
                    const float weight=std::min(fund,support);
                    const float agreement=std::clamp(.5f*(1.f+dot(unit,predicted)),0.f,1.f);
                    lock+=weight*agreement;
                    residual+=weight*(1.f-agreement);
                    bilateral+=weight;
                    // A weak fundamental may still be backed by 2f and 4f.
                    if(h==1){octave=unit;octweight=support;}
                    if(h==3)higher=std::min(support,octweight)*std::clamp(.5f+.5f*dot(unit,octave*octave),0.f,1.f);
                    absent+=std::max(support-fund,0.f);
                }
                tail+=right;
                front+=left;
                aligned[band]+=dot(a,b)*norm;
                overlap[band]+=std::min(left,right);
                cloud[band]+=v*v;
                coherent[band]+=n*local*norm;
                ++bins[band];
                power[band]+=v;
                maxima[band]=std::max(v,maxima[band]);
                totalFront[band]+=dot(a,a)*norm;
                totalTail[band]+=dot(b,b)*norm;
                if(!h)first=v;
                else later+=v;
                if(v>harmonic){second=harmonic;harmonic=v;}
                else second=std::max(second,v);
            }
            int j=p*4/P;
            auto& stats=group[j];
            stats[0]+=lock;
            stats[1]+=residual;
            stats[2]=std::max(stats[2],lock);
            stats[3]=std::max(stats[3],bilateral);
            stats[4]=std::max(stats[4],higher);
            stats[5]+=absent;
            stats[6]+=std::min(front,tail);
            stats[7]+=front+tail;
            overtone[j]+=first;
            maximum[j]=std::max(maximum[j],first);
            pair[j]=std::max(pair[j],second);
            primary=std::max(primary,harmonic);
            contrast=std::max(contrast,std::min(first,later));
        }
        for(int j=0;j<8;++j){
            x[k++]=logscale(power[j]*.1f);
            x[k++]=logscale(maxima[j]);
            x[k++]=ratio(maxima[j]*8,power[j]);
            x[k++]=ratio(totalTail[j],totalFront[j]);
        }
        for(int j=0;j<4;++j){
            x[k++]=logscale(overtone[j]*.25f);
            x[k++]=logscale(maximum[j]);
            x[k++]=logscale(pair[j]);
        }
        x[k++]=logscale(primary);
        x[k++]=logscale(contrast);
        x[k++]=ratio(high*n,3*total);
        x[k++]=ratio(hf,.12f*total);
        for(int j=0;j<8;++j){
            const float extent=totalFront[j]+totalTail[j]+1.e-9f;
            x[k++]=.5f+aligned[j]/extent;
            x[k++]=2*overlap[j]/extent;
            x[k++]=square(power[j])/(bins[j]*cloud[j]+1.e-12f);
            x[k++]=power[j]/(coherent[j]+1.e-9f);
        }
        for(auto& s:group){
            x[k++]=ratio(s[0],s[1]);
            x[k++]=logscale(s[0]*.1f);
            x[k++]=logscale(s[2]);
            x[k++]=logscale(s[3]);
            x[k++]=logscale(s[4]);
            x[k++]=ratio(s[2]*3.f,s[0]);
            x[k++]=ratio(s[5],s[7]);
            x[k++]=2.f*s[6]/(s[7]+1.e-9f);
        }
        // Use the native waveform, including transients lost above 6 kHz.
        // The right endpoint never exceeds the last FIR sample already read.
        const int count=std::min(g.needed(view),int(n*(g.rate/500.0)));
        const float* a=in.at(field.start,0);
        const float fs=g.rate*(1.f/44100);
        for(int j=0;j<4;++j){
            const int lo=count*j/4,hi=count*(j+1)/4;
            float aa=0,bb=0,cc=0,ad=0,ab=0,ac=0,peak=0,zig=0;
            int flips=0;
            for(int i=lo+2;i<hi;++i){
                const float x0=a[i],d1=(x0-a[i-1])*fs;
                const float d2=(d1-(a[i-1]-a[i-2])*fs)*fs;
                aa+=square(x0); bb+=square(d1); cc+=square(d2);
                ab+=std::abs(x0);ad+=std::abs(d1);ac+=std::abs(d2);
                peak=std::max(peak,square(d2));
                zig+=d2*(a[i-1]-a[i-2])*fs;
                flips+=(x0*a[i-1]<0);
            }
            const float len=hi-lo-2;
            x[k++]=square(ab)/(aa*len+1.e-14f);
            x[k++]=square(ad)/(bb*len+1.e-14f);
            x[k++]=square(ac)/(cc*len+1.e-14f);
            x[k++]=ratio(bb,.05f*aa);
            x[k++]=ratio(cc,.14f*bb);
            x[k++]=ratio(peak*len,12.f*cc);
            x[k++]=float(flips)*fs/len;
            x[k++]=.5f+.5f*zig/std::sqrt((cc+1.e-12f)*(bb+square((a[lo+1]-a[lo])*fs)+1.e-12f));
        }
    }
};
struct Head {
    groove::Affine<dim,32> hidden;
    groove::Affine<32,3> out;
    void load(const uint8_t*& p){hidden.load(p);out.load(p);}
    // Channel 2 (muted sweep) never counts as evidence of a knock.
    float risk(const Evidence& e)const{
        float h[32],v[3];hidden.apply(e.x,h);out.apply(h,v);
        const float mx=std::max({v[0],v[1],v[2]});
        for(float& x:v)x=std::exp(x-mx);
        return v[1]/(v[0]+v[1]+v[2]);
    }
};
} // namespace action23
