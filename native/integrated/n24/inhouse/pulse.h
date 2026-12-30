// Device-clock-independent contrast between a sustained partial and a new
// excitation. The grid is local to each detected attack. A view is only
// available after the last tap of its sample-rate converter has arrived.
#pragma once
#include "strike_net.h"

namespace stroke::pulse {
constexpr int octaves=12, bins=P*octaves, length=24, past=12;
constexpr int hop_ms=2;
#if defined(GG_EARLY)
constexpr int views=12, times[views]={4,6,8,10,12,14,16,18,21,26,34,46};
#else
constexpr int views=10, times[views]={6,9,12,15,18,22,26,32,39,46};
#endif
constexpr int width=128;
constexpr int last=times[views-1], ring=8192;
using Frame=float[P][width];

struct Grid {
    int rate;
    struct Local {int start;float tap[32];};
    Local sample[(past+last)*length];
    struct Basis {Bin tap[length];Bin rotate;float freq;};
    Basis basis[bins];
    float taper[views][last],slope[views][last],history_window[past];
    void init(int sr){
        rate=sr;
        for(int j=0;j<(past+last)*length;++j){
            auto& s=sample[j];
            double t=(j-past*length)*double(rate)/12000;
            s.start=int(std::floor(t))-15;
            double sum=0;
            for(int i=0;i<32;++i){
                double u=pi*(s.start+i-t);
                const double q=10500./rate;
                s.tap[i]=float((std::abs(u)<1.e-9?q:std::sin(q*u)/u)*(.5+.5*std::cos(u/16)));
                sum+=s.tap[i];
            }
            for(float& v:s.tap)v/=float(sum);
        }
        for(int p=0;p<P;++p)for(int h=0;h<octaves;++h){
            auto& z=basis[p*octaves+h];
            z.freq=440.f*std::exp2((p+lo-69)/12.f)*(h+1);
            float theta=-2*pi*z.freq/12000;
            for(int j=0;j<length;++j)
                z.tap[j]=z.freq<5300?Bin{std::cos(theta*j)/length,std::sin(theta*j)/length}:Bin{};
            z.rotate={std::cos(theta*length),std::sin(theta*length)};
        }
        // The 24 ms context is independent of the new-note view schedule.
        for(int j=0;j<past;++j)
            history_window[j]=1.f-std::cos((j+.5f)/past*2*pi);
        for(int i=0;i<views;++i)for(int j=0;j<times[i];++j){
            float u=(j+.5f)/times[i]*2*pi;
            taper[i][j]=1.f-std::cos(u);slope[i][j]=std::sin(u);
        }
    }
    int needed(int i)const{return sample[(times[i]+past)*length-1].start+32;}
};

struct Input {
    float x[ring*2];
    int pos;
    int64_t edge;
    float energy,hf;
    int quiet;
    void reset(){std::memset(this,0,sizeof(*this));}
    // Track the crossing per sample instead of assuming it occurs at the
    // boundary of a device block. The caller owns retrigger suppression.
    int64_t accept(const float* src,int count,int rate,int64_t next){
        const float alpha=80.f/rate;
        int64_t hit=-1;
        for(int i=0;i<count;++i){
            float v=src[i],d=v-x[pos+ring-1],e=v*v,k=d*d;
            if(hit<0 && edge>=next && e>6.4e-7f &&
               (e>30*energy+2.e-7f || (k>58*hf+4.e-7f && e>energy*.20f)))hit=edge;
            energy+=alpha*(e-energy);hf+=alpha*(k-hf);
            if(e>=4.e-8f)quiet=0;else quiet=std::min(100000,quiet+1);
            x[pos+ring]=x[pos]=v;
            pos=(pos+1)&(ring-1);
            ++edge;
        }
        return hit;
    }
    const float* at(int64_t origin,int offset)const{
        return x+((pos-int(edge-origin)+offset)&(ring-1));
    }
};

struct Slice {
    Bin z[bins];
    float power,attack,peak;
};
struct Field {
    Slice s[past+last];
#ifdef GG_CYCLE
    float wave[length*last];
#endif
    int count;
    int64_t start;
    void begin(int64_t time){count=0;start=time;}
    void extend(const Grid& g,const Input& in,int view){
        const int end=past+times[view];
        for(;count<end;++count){
            auto& b=s[count];
            float x[length];
            b.power=b.attack=b.peak=0.f;
            for(int i=0;i<length;++i){
                auto& table=g.sample[count*length+i];
                const float* v=in.at(start,table.start);
                float a=0,b1=0,c=0,d=0;
                for(int j=0;j<32;j+=4){
                    a+=v[j]*table.tap[j];b1+=v[j+1]*table.tap[j+1];
                    c+=v[j+2]*table.tap[j+2];d+=v[j+3]*table.tap[j+3];
                }
                x[i]=(a+b1)+(c+d);
                b.power+=square(x[i])/length;
                b.peak=std::max(b.peak,std::abs(x[i]));
                if(i)b.attack+=square(x[i]-x[i-1])/length;
            }
#ifdef GG_CYCLE
            if(count>=past)std::memcpy(wave+(count-past)*length,x,sizeof x);
#endif
            for(int k=0;k<bins;++k){
                auto* z=g.basis[k].tap;
                Bin a{},b1{},c{},d{};
                for(int j=0;j<length;j+=4){
                    a=a+z[j]*x[j];b1=b1+z[j+1]*x[j+1];
                    c=c+z[j+2]*x[j+2];d=d+z[j+3]*x[j+3];
                }
                b.z[k]=(a+b1)+(c+d);
            }
        }
    }
    void observe(const Grid& g,int i,Frame& out)const{
        const int n=times[i];
        float power=0,delta=0,on=0,pre=0,prev=0;
        for(int j=0;j<past;++j){pre+=s[j].power;prev+=s[j].attack;}
        for(int j=0;j<n;++j){
            auto& q=s[past+j];power+=q.power;delta+=q.attack;
            if(j<n/2)on+=q.power;
        }
        float norm=1.f/(power*n+1.e-11f);
        for(int p=0;p<P;++p){
            float* y=out[p];
            y[120]=p/50.f;
            y[121]=n*.02f;
            y[122]=db(power/n);
            y[123]=ratio(pre*n,power*past);
            y[124]=ratio(prev*n,delta*past);
            y[125]=ratio(on,power-on);
            y[126]=ratio(s[past].power*n,power);
            y[127]=ratio(s[past].attack*n,delta);
            for(int h=0;h<octaves;++h){
                int k=p*octaves+h;
                const auto& t=g.basis[k];
                float* z=y+10*h;
                if(t.freq>=5300){std::fill(z,z+10,0.f);continue;}
                Bin phase{1,0},before{},center{},slope{},early{},late{},ramp{};
                for(int j=0;j<past;++j){
                    before=before+s[j].z[k]*phase*g.history_window[j];
                    phase=phase*t.rotate;
                }
                before=before*(float(n)/past);
                for(int j=0;j<n;++j){
                    Bin q=s[past+j].z[k]*phase;
                    phase=phase*t.rotate;
                    center=center+q*g.taper[i][j];
                    slope=slope+q*g.slope[i][j];
                    // First moment of the tapered signal cancels a stationary
                    // component at the bin centre, even without pre-roll.
                    ramp=ramp+q*(g.taper[i][j]*((2*j+1.f)/n-1.f));
                    if(j<n/2)early=early+q;else late=late+q;
                }
                const float e=dot(center,center),a=dot(early,early),b=dot(late,late);
                const float scale=1.f/(e+power*n*.000006f+1.e-12f);
                const float amp=logscale(e*norm);
                const float phase_drift=(slope.r*center.i-slope.i*center.r)*scale;
                const float change=dot(center,ramp)*scale;
                z[0]=amp;
                z[1]=amp/(1+square(phase_drift/(.10f+.000023f*t.freq*n)));
                z[2]=amp*(.5f+.5f*std::clamp(phase_drift,-1.f,1.f));
                z[3]=amp*(.5f+.5f*std::clamp(change*4.f,-1.f,1.f));
                z[4]=logscale(dot(ramp,ramp)*norm*10.f);
                z[5]=logscale(dot(before,before)*norm);
                z[6]=logscale(dot(center-before,center-before)*norm);
                z[7]=logscale(a*norm*4.f);
                z[8]=logscale(b*norm*4.f);
                z[9]=std::max(0.f,amp*(.5f+dot(early,late)/(a+b+1.e-12f)));
            }
            for(int j=0;j<width;++j)y[j]=std::round(std::clamp(y[j],0.f,1.7f)*150.f)/150.f;
        }
    }
};
} // namespace stroke::pulse
