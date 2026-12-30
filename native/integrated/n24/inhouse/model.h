// GGI1. A state instance owns the entire history of exactly one input stream.
#pragma once
#include "frontend.h"

namespace groove {
constexpr int hidden = 40, link = 8, joined = hidden + 8 * link;
constexpr int depth = 3, ring = 6, heads = 3;
using Output = float[pitches][heads];
using Level = float[pitches][hidden];

template<int N,int M> struct Affine {
    float b[M], w[N][M];
    void load(const uint8_t*& src) {
        std::memcpy(b,src,sizeof b);src+=sizeof b;
        std::memcpy(w,src,sizeof w);src+=sizeof w;
    }
    inline void apply(const float* x, float* y) const {
        std::memcpy(y,b,sizeof b);
        for(int i=0;i<N;++i){
            if(x[i]==0)continue;
            for(int j=0;j<M;++j)y[j]+=w[i][j]*x[i];
        }
        if constexpr(M>=32)for(int j=0;j<M;++j)y[j]=std::max(0.f,y[j]);
    }
};

struct Model {
    static constexpr size_t bytes=4+(hidden*(features+1+depth*(joined+1))+(hidden+1)*heads)*sizeof(float);
    Affine<features,hidden> input;
    Affine<joined,hidden> layers[depth];
    Affine<hidden,heads> head;
    bool init(const uint8_t* blob,size_t n) {
        const uint16_t endian=1;
        if(!blob || n!=bytes || std::memcmp(blob,"GGI1",4) ||
           *reinterpret_cast<const uint8_t*>(&endian)!=1)return false;
        for(size_t i=4;i<n;i+=sizeof(float)){
            float a;
            std::memcpy(&a,blob+i,sizeof a);
            if(!std::isfinite(a) || std::abs(a)>10000)return false;
        }
        blob+=4;
        input.load(blob);
        for(auto& layer:layers)layer.load(blob);
        head.load(blob);
        return true;
    }
};

struct State {
    int cursor;
    float past[depth][ring][pitches][2*link];
    void clear(){cursor=0;std::memset(past,0,sizeof past);}
    void evaluate(const Model& model,const Frame& signal,Output& out) {
        constexpr int shifts[3][4]={{-1,1,-12,12},{-7,7,-19,19},{-1,1,-12,12}};
        constexpr int lags[3][2]={{1,3},{2,5},{1,4}};
        Level work[2];
        for(int p=0;p<pitches;++p)model.input.apply(signal[p],work[0][p]);
        for(int k=0;k<depth;++k){
            const auto& a=work[k%2];
            auto& b=work[1-k%2];
            for(int p=0;p<pitches;++p){
                float x[joined];
                std::memcpy(x,a[p],sizeof a[p]);
                auto& dst=past[k][cursor][p];
                std::memcpy(dst,a[p],sizeof dst);
                for(int v=0;v<4;++v){
                    const int q=p+shifts[k][v];
                    float* d=x+hidden+v*link;
                    if(q>=0 && q<pitches)std::memcpy(d,a[q],link*sizeof(float));
                    else std::memset(d,0,link*sizeof(float));
                }
                for(int v=0;v<2;++v)
                    std::memcpy(x+hidden+(4+2*v)*link,past[k][(cursor+ring-lags[k][v])%ring][p],sizeof dst);
                model.layers[k].apply(x,b[p]);
            }
        }
        for(int p=0;p<pitches;++p){
            model.head.apply(work[depth%2][p],out[p]);
            for(float& z:out[p])z-=1.0986122886681098f; // ln(positive BCE weight)
        }
        cursor=(cursor+1)%ring;
    }
};

inline void normalize(Frame& f){
    for(auto& row:f){
        row[60]=row[60]*.5f+.5f;
        for(auto& v:row)v=float(int(std::clamp(v,0.f,1.7f)*150+.5f))*(1.f/150);
    }
}

struct Stream {
    Frontend filters;
    State state;
    void clear(){filters.clear();state.clear();}
    void init(int rate){filters.init(rate);state.clear();}
    void process(const Model& model,const float* pcm,Output& out){
        Frame in;
        filters.push(pcm,in);
        normalize(in);
        state.evaluate(model,in,out);
    }
};
} // namespace groove
