// Two independent, interleaved U17 histories. The 256-sample phase lag
// belongs to each track, while posterior observations arrive every 128.
#pragma once
#include "packed.hpp"
#include <algorithm>
#include <cmath>
#include <cstring>
#include <memory>
#include <immintrin.h>
namespace live {
constexpr int P=51, H=8;
constexpr double pi=3.14159265358979323846;
inline double hz(int m) {return 440.*std::exp2((m+38-69)/12.);}
inline float sq(float x){return x*x;}
inline void activate(float* x,const float* skip=nullptr){
    for(int j=0;j<64;j+=8){
        __m256 a=_mm256_loadu_ps(x+j);
        if(skip)a=_mm256_add_ps(a,_mm256_loadu_ps(skip+j));
        _mm256_storeu_ps(x+j,_mm256_mul_ps(a,n24::probability(a)));
    }
}
// Four pitches use the same coefficient vectors. Keep all eight accumulators
// in registers instead of walking the weight matrix once per pitch.
template<int N> void mix(float (&in)[52][N],const float *w,const float *bias,float (&out)[52][64]){
    for(int j=0;j<64;j+=16)for(int m=0;m<52;m+=4){
        __m256 a[4],b[4];
        for(int k=0;k<4;++k){
            a[k]=_mm256_loadu_ps(bias+j);b[k]=_mm256_loadu_ps(bias+j+8);
        }
        for(int i=0;i<N;++i){
            __m256 u=_mm256_loadu_ps(w+64*i+j),v=_mm256_loadu_ps(w+64*i+j+8);
            for(int k=0;k<4;++k){
                auto z=_mm256_set1_ps(in[m+k][i]);
                a[k]=_mm256_fmadd_ps(u,z,a[k]); b[k]=_mm256_fmadd_ps(v,z,b[k]);
            }
        }
        for(int k=0;k<4;++k){
            _mm256_storeu_ps(out[m+k]+j,a[k]); _mm256_storeu_ps(out[m+k]+j+8,b[k]);
        }
    }
}
inline float quant(float x){return std::nearbyint(x*4095.f)/4095.f;}
inline float norm2(const float* x,int n){
    float s=0;
    for(int j=0;j<n;++j) s+=sq(x[j]);
    return s;
}
template<int N> inline void add(float *y,const float* w,float a){
    for(int j=0;j<N;j+=8){
        auto z=_mm256_fmadd_ps(_mm256_set1_ps(a),_mm256_loadu_ps(w+j),_mm256_loadu_ps(y+j));
        _mm256_storeu_ps(y+j,z);
    }
}
template<int N> void dense(const float *x,int count,const float *w,const float *b,float *out){
    std::copy_n(b,N,out);
    for(int i=0;i<count;++i) add<N>(out,w+i*N,x[i]);
}
struct Filters {
    static constexpr int Q=P*H*2;
    alignas(64) float wave[3584][Q], window[3584], phase[Q];
    explicit Filters(int sr){
        for(int k=0;k<Q;k+=2){
            double f=2*pi*hz(k/16)*(k/2%8+1)/sr;
            phase[k]=std::cos(f*256); phase[k+1]=std::sin(f*256);
            for(int n=512;n<=2048;n*=2) for(int t=0;t<n;++t){
                int i=n-512+t;
                double a=std::sin(pi*(t+.5)/n),w=2*a*a/n;
                window[i]=w;
                wave[i][k]=w*std::cos(f*(n-t)); wave[i][k+1]=w*std::sin(f*(n-t));
            }
        }
    }
};
struct PitchNet {
    using Matrix=float[52][64];
    struct Layer {
        Matrix history[4];
        void run(Matrix& x,int step,int lag,const float *kernel,const float *bias,
                 const float *projection,const float *offset){
            Matrix y,z;
            const auto& prior=history[step%lag];
            float patch[52][384];
            for(int m=0;m<52;++m) for(int j=0;j<6;++j){
                int p=m+j%3-1;
                float *dst=patch[m]+j*64;
                if(p<0||p>=P)std::fill_n(dst,64,0.f);
                else std::copy_n(j<3?prior[p]:x[p],64,dst);
            }
            mix(patch,kernel,bias,y);
            for(auto& p:y)activate(p);
            mix(y,projection,offset,z);
            std::memcpy(history[step%lag],x,sizeof(Matrix));
            for(int m=0;m<P;++m)activate(x[m],z[m]);
        }
    };
    Layer layers[4];
    float past[3][Filters::Q];
    void step(const Filters& f,const float *end,int row,float y[P][12]){
        using namespace weights;
        float features[52][100]={};
        for(int scale=0;scale<3;++scale){
            int n=512<<scale;
            alignas(32) float a[Filters::Q]={};
            float energy=0;
            for(int t=0;t<n;++t){
                float v=end[t-n];
                int j=n-512+t;
                energy+=v*v*f.window[j];
                add<Filters::Q>(a,f.wave[j],v);
            }
            float gain=.08f*std::log1p(energy*1.e8f);
            for(int m=0;m<P;++m){
                float* z=features[m]+33*scale;
                z[32]=gain;
                for(int h=0;h<H;++h){
                    int j=(m*H+h)*2;
                    auto *p=past[scale]+j;
                    float r=p[0]*f.phase[j]-p[1]*f.phase[j+1];
                    float i=p[0]*f.phase[j+1]+p[1]*f.phase[j];
                    float u=p[0]=a[j],v=p[1]=a[j+1];
                    float power=sq(u)+sq(v),old=sq(r)+sq(i);
                    float d=power+old+.001f*energy+1.e-11f;
                    z[h]=.4f*std::log1p(1000*power/(energy+1.e-10f));
                    z[8+h]=2*(u*r+v*i)/d;
                    z[16+h]=2*(v*r-u*i)/d;
                    z[24+h]=(power-old)/d;
                }
            }
        }
        Matrix x;
        for(int m=0;m<P;++m)features[m][99]=float(m)/P;
        mix(features,entry_0_w,entry_0_b,x);
        for(auto& p:x)activate(p);
        layers[0].run(x,row,1,first_0_op_0_w,first_0_op_0_b,first_0_op_3_w,first_0_op_3_b);
        layers[1].run(x,row,2,first_1_op_0_w,first_1_op_0_b,first_1_op_3_w,first_1_op_3_b);
        float rival[P+38][16]={};
        for(int m=0;m<P;++m) dense<16>(x[m],64,rivals_w,rivals_b,rival[m+19]);
        float mix_in[52][160]={};
        Matrix out;
        for(int m=0;m<P;++m){
            auto mixed=mix_in[m];
            std::copy_n(x[m],64,mixed);
            int at=64;
            for(int k:{-19,-12,-7,7,12,19}){
                std::copy_n(rival[m+19+k],16,mixed+at);at+=16;
            }
        }
        mix(mix_in,combine_0_w,combine_0_b,out);
        for(int m=0;m<P;++m)activate(x[m],out[m]);
        layers[2].run(x,row,4,last_0_op_0_w,last_0_op_0_b,last_0_op_3_w,last_0_op_3_b);
        layers[3].run(x,row,1,last_1_op_0_w,last_1_op_0_b,last_1_op_3_w,last_1_op_3_b);
        for(int m=0;m<P;++m){
            float a[4];std::copy_n(head_b,4,a);
            for(int j=0;j<64;++j) for(int k=0;k<4;++k)a[k]+=head_w[j*4+k]*x[m][j];
            float top=std::max({a[0],a[1],a[2]});
            for(int j=0;j<3;++j)a[j]=std::exp(a[j]-top);
            float sum=a[0]+a[1]+a[2];
            y[m][0]=quant(1-a[0]/sum);
            y[m][1]=quant(a[2]/sum);
            y[m][2]=quant(1/(1+std::exp(-a[3])));
        }
    }
};
}
