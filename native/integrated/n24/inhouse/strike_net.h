#pragma once
#include "stroke.h"
#include "model.h"

namespace stroke {
struct Posterior {
    float pitch[P];
    float count[7];
};

template<int W,int K> inline void summary(const float (&x)[P][K],float* y){
    std::fill(y,y+W*2,0.f);
    for(const auto& row:x)for(int i=0;i<W;++i){
        y[i]=std::max(y[i],row[i]);
        y[W+i]+=row[i]*(1.f/P);
    }
}

struct Encoding {
    float local[P][48],edge[P][40],pooled[32];
    void join(int p,float* joined) const {
        std::memcpy(joined,edge[p],40*sizeof(float));
        std::memcpy(joined+40,pooled,8*sizeof(float));
        std::memcpy(joined+48,pooled+16,8*sizeof(float));
        std::memcpy(joined+56,local[p],8*sizeof(float));
    }
};

inline bool finite_weights(const uint8_t* src,size_t n){
    const uint16_t endian=1;
    if(*reinterpret_cast<const uint8_t*>(&endian)!=1 || n%sizeof(float))return false;
    for(size_t i=0;i<n;i+=sizeof(float)){
        float a;
        std::memcpy(&a,src+i,sizeof a);
        if(!std::isfinite(a)||std::abs(a)>10000)return false;
    }
    return true;
}

struct Encoder {
    groove::Affine<80,48> inp;
    groove::Affine<48,40> local;
    groove::Affine<104,40> edges;
    static constexpr size_t parameters=81*48+49*40+105*40;
    void load(const uint8_t*& src){inp.load(src);local.load(src);edges.load(src);}
    void encode(const Features& in,Encoding& out) const{
        float z[P][40],g[16];
        auto& h=out.local;auto& y=out.edge;
        for(int p=0;p<P;++p){
            inp.apply(in[p],h[p]);
            local.apply(h[p],z[p]);
        }
        summary<8>(z,g);
        constexpr int offsets[]={-19,-12,-7,-1,1,7,12,19};
        for(int p=0;p<P;++p){
            float joined[104];
            std::memcpy(joined,z[p],40*sizeof(float));
            for(int j=0;j<8;++j){
                int q=p+offsets[j];
                float* dst=joined+40+j*6;
                if(q>=0&&q<P)std::memcpy(dst,z[q],6*sizeof(float));
                else std::memset(dst,0,6*sizeof(float));
            }
            std::memcpy(joined+88,g,sizeof g);
            edges.apply(joined,y[p]);
        }
        summary<16>(y,out.pooled);
    }
};

struct Network: Encoder {
    groove::Affine<64,32> fuse;
    groove::Affine<32,1> pick;
    groove::Affine<32,32> card;
    groove::Affine<32,7> num;
    static constexpr size_t bytes=4+(parameters+65*32+33+33*32+33*7)*sizeof(float);

    bool init(const uint8_t* src,size_t n){
        if(!src || n!=bytes || std::memcmp(src,"GGS1",4) || !finite_weights(src+4,n-4))return false;
        src+=4;
        load(src);fuse.load(src);pick.load(src);card.load(src);num.load(src);
        return true;
    }
    void evaluate(const Features& in,Posterior& result) const {
        Encoding h;
        encode(in,h);
        for(int p=0;p<P;++p){
            float joined[64],u[32];
            h.join(p,joined);
            fuse.apply(joined,u);
            pick.apply(u,result.pitch+p);
        }
        float b[32];
        card.apply(h.pooled,b);
        num.apply(b,result.count);
    }
};
} // namespace stroke
