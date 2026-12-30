// N24. Per-pitch phase innovations from the shared 12 kHz stream.
#pragma once
#include "ear.hpp"
#include "vector8.hpp"
namespace n24 {
using namespace n17;
constexpr int orders=6,win=144,nh=P*orders,phase_bytes=4*nh;
constexpr int span=packed+phase_bytes,inputs=224;
static_assert(span==3532 && stride+side+orders*4+16==inputs);
struct Sinusoids {
    struct Basis {
        float re[win],im[win];
        Bin advance;
        bool live;
    } b[nh];
    void init(){
        constexpr double tau=6.2831853071795864769;
        for(int k=0;k<nh;++k){
            auto& v=b[k];
            double f=440.*std::exp2((lo+k/orders-69)/12.)*(1+k%orders);
            v.live=f<5200.;
            if(!v.live)continue;
            double d=tau*f/dyadic::base;
            for(int j=0;j<win;++j){
                double amp=(1.-std::cos(tau*(j+.5)/win))/win;
                v.re[j]=float(amp*std::cos(d*j));
                v.im[j]=-float(amp*std::sin(d*j));
            }
            v.advance={float(std::cos(2*dyadic::hop*d)),float(std::sin(2*dyadic::hop*d))};
        }
    }
};
inline float reduce(__m256 x){
#if defined(__aarch64__)
    auto u=x.lo+x.hi;
    return (u[0]+u[2])+(u[1]+u[3]);
#else
    __m128 u=_mm_add_ps(_mm256_castps256_ps128(x),_mm256_extractf128_ps(x,1));
    __m128 v=_mm_add_ps(u,_mm_movehl_ps(u,u));
    return _mm_cvtss_f32(_mm_add_ss(v,_mm_shuffle_ps(v,v,1)));
#endif
}
inline Bin extract(const Sinusoids::Basis& b,const float* x){
    __m256 r=_mm256_setzero_ps(),i=r;
    for(int j=0;j<win;j+=8){
        const __m256 a=_mm256_loadu_ps(x+j);
        r=_mm256_fmadd_ps(a,_mm256_loadu_ps(b.re+j),r);
        i=_mm256_fmadd_ps(a,_mm256_loadu_ps(b.im+j),i);
    }
    return {reduce(r),reduce(i)};
}
struct Innovation {
    Bin hist[2][nh];
    int at;
    void clear(){std::memset(this,0,sizeof(*this));}
    void step_frame(const Sinusoids& basis,const dyadic::Extractor& s,uint8_t* row){
        const auto* x=s.audio+s.pos+dyadic::extent-win;
        float noise=1.e-12f+s.peak*2.e-5f;
        for(int k=0;k<nh;++k){
            const auto& v=basis.b[k];
            auto* p=row+4*k;
            if(!v.live){std::memset(p,0,4);continue;}
            Bin b=extract(v,x),a=hist[at][k]*v.advance;
            hist[at][k]=b;
            float aa=dot(a,a),bb=dot(b,b),cost=aa+bb+noise;
            p[0]=encode(bb/cost);
            p[1]=encode(.5f*dot(b-a,b-a)/cost);
            p[2]=encode(.5f+(a.r*b.i-a.i*b.r)/cost);
            p[3]=encode(.0625f*std::log2(1.f+bb/noise));
        }
        at^=1;
    }
};
// Finite difference of aligned center bins at the last 4-hop lag.
constexpr int point(int j){return (j/4)*39+(j%4)*3+1;}
struct History {
    uint8_t earlier[4][P][16];
    int slot;
    void clear(){std::memset(this,0,sizeof(*this));}
    void row(const n17::Plan& g,const Row& obs,const uint8_t* change,int p,float* out){
        const auto* m=g.lookup[p];
        for(int i=0;i<stride;++i)out[i]=(m[i]==packed?0.f:obs[m[i]])*(1.f/255);
        for(int k=0;k<side;++k)out[stride+k]=obs[pitch_start+p*side+k]*(1.f/255);
        for(int k=0;k<24;++k)out[184+k]=change[p*24+k]*(1.f/255);
        for(int j=0;j<16;++j){
            int k=m[point(j)];
            uint8_t v=k==packed?0:obs[k];
            auto& prev=earlier[slot][p][j];
            out[208+j]=(int(v)-int(prev))*(1.f/255);
            prev=v;
        }
    }
    void advance(){slot=(slot+1)%4;}
};
} // namespace n24
