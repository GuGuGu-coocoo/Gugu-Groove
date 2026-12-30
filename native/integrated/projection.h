#include <math.h>
#include <stddef.h>
#include <string.h>
#include "lookup.h"
enum { P=51, H=8, Q=2*H*P, T=11, W=512, STEP=128, BLOCKS=32,
       PER=104, EXTRA=20, DIM=PER*H+EXTRA, MIX=H*16+EXTRA };
typedef struct {
    float kernel[W][Q], rotate[P*H][T][2], history[T-1][T];
    float band[(PER+1)*16], mix[(MIX+1)*64], state[65*3];
    float time[(DIM+64+1)*32], commit[33];
    float table[GG48_A+GG48_T];
} Model;
typedef struct {
    float samples[W], ph[BLOCKS][Q], energy[BLOCKS];
    unsigned next,filled;
} Stream;

static inline unsigned position(unsigned next,int i) {
    /* At the last hop the just-written slot is next-1. */
    return (next+(i<7?3+4*i:21+i))&31;
}

static inline float logadd(float a,float b) {
    return fmaxf(a,b)+log1pf(expf(-fabsf(a-b)));
}

static inline void affine(const float *restrict x,int n,const float *restrict w,
                          float *restrict y,int out) {
    memcpy(y,w,out*sizeof(float));
    w+=out;
    for(int j=0;j<n;++j,w+=out)
        for(int k=0;k<out;++k) y[k]+=x[j]*w[k];
}

static void encode(const Stream *s,const Model *model,int idx,const float *inv,
                   const float *floor,float *v) {
    float re[T],im[T],e[T],a[8],b[8];
    for(int i=0;i<T;++i) {
        const float *p=s->ph[position(s->next,i)]+2*idx;
        const float *r=model->rotate[idx][i];
        re[i]=p[0]*r[0]-p[1]*r[1];
        im[i]=p[0]*r[1]+p[1]*r[0];
        e[i]=re[i]*re[i]+im[i]*im[i];
    }
    for(int i=0;i<8;++i) {
        int j=i==7?10:i;
        a[i]=re[j]*inv[i]; b[i]=im[j]*inv[i];
        v[i]=a[i]*a[i]+b[i]*b[i];
    }
    int k=8;
    for(int i=0;i<8;++i) for(int j=i+1;j<8;++j,++k) {
        v[k]=a[i]*a[j]+b[i]*b[j];
        v[k+28]=b[i]*a[j]-a[i]*b[j];
    }
    for(int i=0;i<64;++i) v[i]=gg48_asinh(model->table,50.f*v[i]);
    for(int j=0;j<T-1;++j) {
        int i=j+1;
        float bg=0.f;
        for(int l=0;l<=j;++l) bg+=model->history[j][l]*e[l];
        float scale=1.f/(bg+floor[j]);
        float dr=re[i]-re[j],di=im[i]-im[j];
        v[64+j]=log1pf(e[i]*scale);
        v[74+j]=log1pf((dr*dr+di*di)*scale);
        v[84+j]=gg48_asinh(model->table,(re[i]*re[j]+im[i]*im[j])*scale);
        v[94+j]=gg48_asinh(model->table,(im[i]*re[j]-re[i]*im[j])*scale);
    }
}

/* Fused log odds = a - log(1 + (1 + exp(a)) exp(-b)) <= a.
 * The pruned interface only promises decisions above cut, not raw logits
 * below cut. Below-threshold neighbours cannot suppress an accepted peak. */
static int pitch(const Stream *s,const Model *model,int m,const float *inv,
                 const float *floor,const float *extra,float cut,int prune,float *out) {
    float x[DIM+64],in[MIX],state[3],timing[32];
    for(int h=0;h<H;++h) {
        float *channel=x+h*PER;
        encode(s,model,m*H+h,inv,floor,channel);
        affine(channel,PER,model->band,in+h*16,16);
    }
    for(int k=0;k<16*H;++k) in[k]=gg48_tanh(model->table,in[k]);
    memcpy(in+16*H,extra,EXTRA*sizeof(float));
    in[H*16+8]=m/50.f;
    float *hidden=x+DIM;
    affine(in,MIX,model->mix,hidden,64);
    for(int k=0;k<64;++k) hidden[k]=gg48_tanh(model->table,hidden[k]);
    affine(hidden,64,model->state,state,3);
    float a=state[2]-logadd(state[0],state[1]);
    if(prune && a<=cut) { *out=cut; return 0; }
    memcpy(x+H*PER,in+16*H,EXTRA*sizeof(float));
    affine(x,DIM+64,model->time,timing,32);
    float b=model->commit[0];
    for(int k=0;k<32;++k) b+=model->commit[k+1]*gg48_tanh(model->table,timing[k]);
    *out=a-logadd(0.f,logadd(0.f,a)-b);
    return 1;
}

/* -1 when only analysis was done. Otherwise return the number of timing
 * evaluations, including zero for a fully pruned but valid score vector. */
static int gg51_step(Stream *s,const Model *model,const float *pcm,float cut,int prune,float *scores) {
    memmove(s->samples,s->samples+STEP,(W-STEP)*sizeof(float));
    memcpy(s->samples+W-STEP,pcm,STEP*sizeof(float));
    float power=0.f,*dest=s->ph[s->next];
    memset(dest,0,Q*sizeof(float));
    for(int i=0;i<W;++i) {
        float value=s->samples[i];
        power+=value*value;
        for(int j=0;j<Q;++j) dest[j]+=value*model->kernel[i][j];
    }
    s->energy[s->next]=power/W;
    s->next=(s->next+1)&31;
    if(s->filled<BLOCKS) ++s->filled;
    if(!scores || s->filled<BLOCKS) return -1;
    float e[T],inv[8],extra[EXTRA]={0},floor[T-1],mean=0.f;
    for(int j=0;j<T;++j) {
        e[j]=s->energy[position(s->next,j)];
        extra[9+j]=.2f*log1pf(1.e6f*e[j]);
        if(j<7 || j==10) mean+=e[j];
    }
    mean=mean/8+1.e-11f;
    for(int j=0;j<8;++j) {
        float r=e[j==7?10:j];
        inv[j]=1.f/sqrtf(r+.04f*mean);
        extra[j]=log1pf(r/mean*20.f);
    }
    for(int i=0;i<T-1;++i) {
        float sum=0.f;
        for(int j=0;j<=i;++j) sum+=model->history[i][j]*e[j];
        floor[i]=.002f*sum+1.e-9f;
    }
    int count=0;
    for(int m=0;m<P;++m) count+=pitch(s,model,m,inv,floor,extra,cut,prune,scores+m);
    return count;
}
