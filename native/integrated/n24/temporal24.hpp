// Packet-causal N24 inference. All weights and buffers have fixed sizes.
#pragma once
#include "net23.hpp"
#include "spectra24.hpp"
#include <memory>
namespace n24 {
using groove::Affine;
constexpr int nmain=48920,naux=13800;
constexpr size_t prefix_bytes=n23::base_size+4+4*(n23::params+action23::weights);
constexpr int hopdim=32;
struct Grid : n23::Plan {
    Sinusoids phase;
    void init(int sr){n23::Plan::init(sr);phase.init();}
};

// Evaluate exp(-x) with range reduction by nearest multiple of log(2).
// The residual has magnitude <=0.347. The next term of the Taylor series
// bounds the truncation error by 2e-7 there. Compare to the training library.
using V=__m256;
inline V val(float x){return _mm256_set1_ps(x);}
inline V probability(V x){
    V t=_mm256_min_ps(val(18.f),_mm256_max_ps(val(-18.f),_mm256_sub_ps(val(0),x)));
    V k=_mm256_round_ps(_mm256_mul_ps(t,val(1.44269504088896f)),_MM_FROUND_TO_NEAREST_INT|_MM_FROUND_NO_EXC);
    V u=_mm256_fnmadd_ps(k,val(.6931471805599453f),t);
    V y=val(1.f/720);
    y=_mm256_fmadd_ps(y,u,val(1.f/120));y=_mm256_fmadd_ps(y,u,val(1.f/24));
    y=_mm256_fmadd_ps(y,u,val(1.f/6));y=_mm256_fmadd_ps(y,u,val(.5f));
    y=_mm256_fmadd_ps(y,u,val(1));y=_mm256_fmadd_ps(y,u,val(1));
    V scale=_mm256_castsi256_ps(_mm256_slli_epi32(_mm256_add_epi32(_mm256_cvtps_epi32(k),
                                                   _mm256_set1_epi32(127)),23));
    return _mm256_div_ps(val(1),_mm256_fmadd_ps(y,scale,val(1)));
}
inline V squash(V x){
    return _mm256_fmadd_ps(probability(_mm256_add_ps(x,x)),val(2),val(-1));
}

// Three voices reuse the same 32 weights per input channel. GRU gate inputs
// must remain signed, so these affine maps do not apply a ReLU.
template<int N> inline void multiply(const Affine<N,96>& m,const float (*x)[N],float (*out)[96]){
    for(int j=0;j<96;j+=32){
        V y[3][4];
        for(int r=0;r<3;++r)for(int c=0;c<4;++c)y[r][c]=_mm256_loadu_ps(m.b+j+8*c);
        for(int k=0;k<N;++k){
            for(int c=0;c<4;++c){
                V w=_mm256_loadu_ps(m.w[k]+j+8*c);
                for(int r=0;r<3;++r)y[r][c]=_mm256_fmadd_ps(val(x[r][k]),w,y[r][c]);
            }
        }
        for(int r=0;r<3;++r)for(int c=0;c<4;++c)_mm256_storeu_ps(out[r]+j+8*c,y[r][c]);
    }
}
template<int N> struct Cell {
    Affine<N,96> input;
    Affine<32,96> previous;
    void load(const uint8_t*& raw){input.load(raw);previous.load(raw);}
    void apply(const float (*x)[N],float (*state)[32])const{
        float a[3][96],b[3][96];
        multiply(input,x,a);
        multiply(previous,state,b);
        for(int i=0;i<3;++i)for(int k=0;k<32;k+=8){
            V r=probability(_mm256_add_ps(_mm256_loadu_ps(a[i]+k),_mm256_loadu_ps(b[i]+k)));
            V z=probability(_mm256_add_ps(_mm256_loadu_ps(a[i]+k+32),_mm256_loadu_ps(b[i]+k+32)));
            V candidate=squash(_mm256_fmadd_ps(r,_mm256_loadu_ps(b[i]+k+64),_mm256_loadu_ps(a[i]+k+64)));
            V h=_mm256_loadu_ps(state[i]+k);
            _mm256_storeu_ps(state[i]+k,_mm256_fmadd_ps(z,_mm256_sub_ps(h,candidate),candidate));
        }
    }
};

struct Network {
    n23::Head prefix;
    Affine<224,64> local;
    Cell<64> first;
    Affine<32,8> send;
    Affine<224,64> shared;
    Cell<64> second;
    Affine<64,16> head;
    Affine<224,32> project;
    Cell<32> extra;
    Affine<32,8> support;
    bool trained_extra;
    bool init(const uint8_t* raw,size_t n){
        if(!raw||n<prefix_bytes+4||std::memcmp(raw+prefix_bytes,"GN24",4))return false;
        const uint8_t* end=raw+n;
        const size_t bytes=n-prefix_bytes-4;
        trained_extra=bytes==4*(nmain+naux);
        if((bytes!=nmain*4&&!trained_extra)||!finite_weights(raw+prefix_bytes+4,bytes))return false;
        // Reuse the checked N23 prefix loader. Neither of the superseded
        // continuous heads is serialized or consulted by N24.
        constexpr size_t all=n23::base_size+n23::head_size;
        auto temp=std::make_unique<uint8_t[]>(all);
        std::memcpy(temp.get(),raw,prefix_bytes);
        if(!prefix.init(temp.get(),all))return false;
        raw+=prefix_bytes+4;
        local.load(raw);first.load(raw);send.load(raw);
        shared.load(raw);second.load(raw);head.load(raw);
        if(trained_extra){project.load(raw);extra.load(raw);support.load(raw);}
        return raw==end;
    }
};

struct Estimates {
    float z[P][16],extra[P][8];
};
struct Stream {
    History lag;
    float h1[P][32],h2[P][32],other[P][32];
    void clear(){std::memset(this,0,sizeof(*this));}
    void infer(const Grid& g,const Network& net,const Row& obs,const uint8_t* phase,
               bool extra,Estimates& raw){
        static_assert(P%3==0);
        float messages[P+1][8],v[P][64];
        std::memset(messages[P],0,sizeof messages[P]);
        V sum=val(0.f),peak=val(-2.f);
        for(int i=0;i<P;i+=3){
            float x[3][224],local[3][64];
            for(int r=0;r<3;++r)lag.row(g,obs,phase,i+r,x[r]);
            dense3(net.local,x,local);
            std::memcpy(v+i,local,sizeof local);
            net.first.apply(local,h1+i);
            if(extra){
                float stem[3][32];
                for(auto& row:x)std::memset(row+165,0,7*sizeof(float));
                dense3(net.project,x,stem);
                net.extra.apply(stem,other+i);
                for(int p=i;p<i+3;++p)net.support.apply(other[p],raw.extra[p]);
            }
            for(int p=i;p<i+3;++p){
                net.send.apply(h1[p],messages[p]);
                V msg=squash(_mm256_loadu_ps(messages[p]));
                _mm256_storeu_ps(messages[p],msg);
                peak=_mm256_max_ps(peak,msg);sum=_mm256_add_ps(sum,msg);
            }
        }
        lag.advance();
        V avg=_mm256_mul_ps(sum,val(1.f/P));
        for(int i=0;i<P;i+=3){
            float mixed[3][224],coded[3][64];
            for(int r=0;r<3;++r){
                int p=i+r;
                auto* y=mixed[r];
                std::memcpy(y,v[p],sizeof v[p]);
                std::memcpy(y+64,h1[p],sizeof h1[p]);
                int offset=96;
                for(int k:n17::links){
                    int b=p+k;
                    std::memcpy(y+offset,messages[b>=0&&b<P?b:P],8*sizeof(float));
                    offset+=8;
                }
                _mm256_storeu_ps(y+208,avg);_mm256_storeu_ps(y+216,peak);
            }
            dense3(net.shared,mixed,coded);
            net.second.apply(coded,h2+i);
            for(int p=i;p<i+3;++p){
                float states[64];
                std::memcpy(states,h1[p],sizeof h1[p]);std::memcpy(states+32,h2[p],sizeof h2[p]);
                net.head.apply(states,raw.z[p]);
            }
        }
    }
};
} // namespace n24
