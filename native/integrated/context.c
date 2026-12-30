#include "projection.h"

enum { FFT52=2048, ROWS52=P*H*3, SIDE52=9, NEW52=H*SIDE52 };
typedef struct {
    Model base;
    float explain[65*48], bg[49*H];
    float extra_local[(SIDE52+2)*16], extra_time[NEW52*32];
    float window[FFT52], twiddle[FFT52/2][2];
    /* Immutable sparse band sums. Adjacent pairs are (bin,weight). */
    float row[ROWS52+1], pair[];
} Model52;
typedef struct {
    Stream base;
    float audio[FFT52], power[BLOCKS][ROWS52];
} Stream52;

size_t gg52_state_size(void) { return sizeof(Stream52); }
void gg52_reset(Stream52 *s) { memset(s,0,sizeof(*s)); }

static void advance(Stream52 *s,const Model52 *w,const float *pcm) {
    float re[FFT52],im[FFT52]={0};
    unsigned idx=s->base.next;
    gg51_step(&s->base,&w->base,pcm,0.f,0,NULL);
    memmove(s->audio,s->audio+STEP,(FFT52-STEP)*sizeof(float));
    memcpy(s->audio+FFT52-STEP,pcm,STEP*sizeof(float));
    if(s->base.filled<FFT52/STEP) return;
    unsigned rev=0;
    for(unsigned i=0;i<FFT52;++i) {
        re[rev]=s->audio[i]*w->window[i];
        unsigned d=FFT52/2;
        while(d && (rev&d)) { rev^=d; d>>=1; }
        rev|=d;
    }
    for(int half=1;half<FFT52;half*=2) {
        int step=FFT52/(half*2);
        for(int start=0;start<FFT52;start+=2*half) {
            for(int r=0;r<half;++r) {
                int a=start+r,b=a+half;
                const float *phase=w->twiddle[r*step];
                float x=re[b]*phase[0]-im[b]*phase[1];
                float y=im[b]*phase[0]+re[b]*phase[1];
                re[b]=re[a]-x; im[b]=im[a]-y;
                re[a]+=x; im[a]+=y;
            }
        }
    }
    for(int j=0;j<=FFT52/2;++j) re[j]=re[j]*re[j]+im[j]*im[j];
    for(int r=0;r<ROWS52;++r) {
        float value=0.f;
        int stop=(int)w->row[r+1];
        for(int j=(int)w->row[r];j<stop;++j)
            value+=re[(int)w->pair[2*j]]*w->pair[2*j+1];
        s->power[idx][r]=.25f*log1pf(1.e7f*value);
    }
}

static void add_channels(const float *restrict x,int n,const float *restrict w,
                         float *restrict y,int out) {
    for(int j=0;j<n;++j,w+=out)
        for(int k=0;k<out;++k) y[k]+=x[j]*w[k];
}

static int classify(const Stream52 *s,const Model52 *w,int m,const float *inv,
                    const float *floor,const float *extra,float cut,int prune,float *out) {
    float x[DIM+64],in[MIX],state[3],timing[32],obs[NEW52],masked[64],latent[48],pred[H];
    const Model *base=&w->base;
    int at=0;
    for(int j=0;j<H*3;++j) for(int k=0;k<3;++k) {
        unsigned index=(s->base.next+15+8*k)&31;
        float v=s->power[index][m*H*3+j];
        obs[3*j+k]=v;
        if(j%3 || k!=2) masked[at++]=v;
    }
    affine(masked,64,w->explain,latent,48);
    for(int k=0;k<48;++k) latent[k]=gg48_tanh(base->table,latent[k]);
    affine(latent,48,w->bg,pred,H);
    for(int h=0;h<H;++h) {
        float *channel=x+h*PER;
        float ext[SIDE52+2];
        encode(&s->base,base,m*H+h,inv,floor,channel);
        memcpy(ext,obs+h*SIDE52,SIDE52*sizeof(float));
        ext[SIDE52]=logadd(0.f,pred[h]);
        ext[SIDE52+1]=ext[2]-ext[SIDE52];
        affine(channel,PER,base->band,in+h*16,16);
        add_channels(ext,SIDE52+2,w->extra_local,in+h*16,16);
    }
    for(int k=0;k<16*H;++k) in[k]=gg48_tanh(base->table,in[k]);
    memcpy(in+16*H,extra,EXTRA*sizeof(float));
    in[H*16+8]=m/50.f;
    float *hidden=x+DIM;
    affine(in,MIX,base->mix,hidden,64);
    for(int k=0;k<64;++k) hidden[k]=gg48_tanh(base->table,hidden[k]);
    affine(hidden,64,base->state,state,3);
    float a=state[2]-logadd(state[0],state[1]);
    if(prune && a<=cut) { *out=cut; return 0; }
    memcpy(x+H*PER,in+16*H,EXTRA*sizeof(float));
    affine(x,DIM+64,base->time,timing,32);
    add_channels(obs,NEW52,w->extra_time,timing,32);
    float b=base->commit[0];
    for(int k=0;k<32;++k) b+=base->commit[k+1]*gg48_tanh(base->table,timing[k]);
    *out=a-logadd(0.f,logadd(0.f,a)-b);
    return 1;
}

int gg52_step(Stream52 *s,const Model52 *model,const float *pcm,float cut,
                  int prune,float *scores) {
    advance(s,model,pcm);
    if(!scores || s->base.filled<BLOCKS) return -1;
    float e[T],inv[8],extra[EXTRA]={0},floor[T-1],mean=0.f;
    for(int j=0;j<T;++j) {
        e[j]=s->base.energy[position(s->base.next,j)];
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
        for(int j=0;j<=i;++j) sum+=model->base.history[i][j]*e[j];
        floor[i]=.002f*sum+1.e-9f;
    }
    int count=0;
    for(int m=0;m<P;++m) count+=classify(s,model,m,inv,floor,extra,cut,prune,scores+m);
    return count;
}
