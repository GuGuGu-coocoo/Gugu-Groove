// Independent streaming guitar filter bank. No run-time tables, FFT plan
// creation or memory allocation in push(). Only completed PCM hops are read.
#pragma once
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <cstring>

namespace groove {
constexpr int hop = 256, lo = 38, pitches = 51, features = 64;
constexpr float pi = 3.14159265358979323846f;
using Frame = float[pitches][features];

struct Bin { float r, i; };
inline Bin operator+(Bin a, Bin b) { return {a.r+b.r,a.i+b.i}; }
inline Bin operator-(Bin a, Bin b) { return {a.r-b.r,a.i-b.i}; }
inline Bin operator*(Bin a, Bin b) { return {a.r*b.r-a.i*b.i,a.i*b.r+a.r*b.i}; }
inline Bin operator*(Bin a, float s) { return {a.r*s,a.i*s}; }
inline float dot(Bin a, Bin b) { return a.r*b.r+a.i*b.i; }

// The unpadded part of each view ends at the same input sample. Adjacent
// transform bins synthesize both a Hann window and its time derivative.
template<int N> struct View {
    static constexpr int F = N*2;
    Bin roots[F/2];
    int reversed[F];
    struct Probe { int k; float mix, width; };
    Probe probe[pitches][9];
    void init(int rate) {
        for(int k=0;k<N;++k) {
            const double w=-2.*3.141592653589793*k/F;
            roots[k]={float(std::cos(w)),float(std::sin(w))};
        }
        for(int i=0;i<F;++i) {
            int j=0;
            for(int b=1;b<F;b*=2) j=2*j+!!(i&b);
            reversed[i]=j;
        }
        for(int p=0;p<pitches;++p) for(int h=0;h<9;++h) {
            const float center=440.f*std::exp2(float(p+lo-69)/12)*(h+1)*4*F/rate;
            probe[p][h]={int(center),center-int(center),std::sqrt(.115f+center*center*.00041f)};
        }
    }
    void analyze(const float* s, Frame& frame, int offset) const {
        Bin x[F];
        float power=0;
        for(int i=0;i<N;++i) {
            x[reversed[i]]={s[i],0};
            x[reversed[i+N]]={0,0};
            power+=s[i]*s[i];
        }
        for(int half=1;half<F;half*=2) {
            const int step=N/half;
            for(int b=0;b<F;b+=half*2) for(int j=0;j<half;++j) {
                Bin a=x[b+j], t=x[b+j+half]*roots[j*step];
                x[b+j]=a+t;
                x[b+j+half]=a-t;
            }
        }
        float amp[N], shift[N], maximum=0;
        const float scale=1.f/(power*N+N*N*1.e-12f);
        for(int i=2;i<N-2;++i) {
            Bin z=x[i]-(x[i-2]+x[i+2])*.5f;
            float e=dot(z,z);
            amp[i]=e*scale;
            maximum=std::max(amp[i],maximum);
            shift[i]=dot(x[i-2]-x[i+2],z)/(e+1.e-14f);
        }
        // Interpolate unwrapped instantaneous frequencies relative to each
        // harmonic. A strong nearby sinusoid produces power but scores poorly
        // on agreement, especially at high overtones.
        const float level=std::log2(1.f+power*(1.e10f/N))*.05f;
        for(int p=0;p<pitches;++p) {
            float* row=frame[p]+offset;
            for(int h=0;h<9;++h) {
                const auto b=probe[p][h];
                const int k=b.k;
                if(k<2 || k+1>=N-2){row[2*h]=row[2*h+1]=0;continue;}
                float a=amp[k]*(1-b.mix), c=amp[k+1]*b.mix;
                float residual=((shift[k]-b.mix)*a+(shift[k+1]+1-b.mix)*c)
                    / ((a+c+1.e-10f)*b.width);
                float mag=std::log2(1+32768*(a+c))*(1.f/12.f);
                row[2*h]=mag;
                row[2*h+1]=mag/(1+residual*residual);
            }
            row[18]=level;
            row[19]=maximum;
        }
    }
};

struct Frontend {
    View<256> shortView;
    View<512> midView;
    View<1024> longView;
    float tone[pitches], coeff[24];
    float buffer[1024], history[24+hop];
    void clear() {
        std::memset(buffer,0,sizeof buffer);
        std::memset(history,0,sizeof history);
    }
    void init(int rate) {
        clear();
        shortView.init(rate);midView.init(rate);longView.init(rate);
        for(int p=0;p<pitches;++p) tone[p]=(p-24)/24.f;
        float sum=0;
        for(int i=0;i<24;++i) {
            float d=pi*(i-11.5f);
            coeff[i]=std::sin(.212f*d)/d*(.54f+.46f*std::cos(d/12));
            sum+=coeff[i];
        }
        for(float& a:coeff) a/=sum;
    }
    void push(const float* pcm, Frame& row) {
        std::memmove(buffer,buffer+hop/4,(1024-hop/4)*sizeof(float));
        std::memmove(history,history+hop,24*sizeof(float));
        std::memcpy(history+24,pcm,hop*sizeof(float));
        float power=0, diff=0, peak=0;
        for(int i=0;i<hop;++i) {
            float s=pcm[i], d=s-history[23+i];
            power+=s*s;diff+=d*d;peak=std::max(peak,std::abs(s));
        }
        for(int i=0;i<hop;i+=4) {
            float even=0,odd=0;
            for(int j=0;j<24;j+=2) {
                even+=history[i+4+j]*coeff[j];
                odd+=history[i+5+j]*coeff[j+1];
            }
            buffer[1024-hop/4+i/4]=even+odd;
        }
        shortView.analyze(buffer+768,row,0);
        midView.analyze(buffer+512,row,20);
        longView.analyze(buffer,row,40);
        float level=std::log2(1+power*(1.e10f/hop))*.05f;
        for(int p=0;p<pitches;++p){
            row[p][60]=tone[p];row[p][61]=level;
            row[p][62]=std::sqrt(diff/(power+1.e-8f));row[p][63]=peak/std::sqrt(power+1.e-8f);
        }
    }
};
} // namespace groove
