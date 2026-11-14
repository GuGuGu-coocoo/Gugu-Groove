#include "score_target_verifier.h"
#include "onset_detector.h"
#if defined(__APPLE__) && !defined(GUGU_PORTABLE_DSP)
#include <Accelerate/Accelerate.h>
#else
#include "accelerate_compat.h"
#endif
#include <float.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

enum { LONG_N=4096, SHORT_N=2048, FFT_N=8192, BINS=4096, RING=8192,
       PITCHES=61, PARTIALS=6, HISTORY=64, REF_N=256, REF_PARTIALS=5, COMPONENTS=60 };
typedef struct { double level, fundamental, support, contrast; } Voice;
typedef struct { uint64_t end; double rms; Voice long_voice[PITCHES],short_voice[PITCHES]; } HistoryRow;
typedef struct { int count,index[COMPONENTS]; double lower[COMPONENTS*COMPONENTS]; } Fit;
typedef struct { int bin,first,last,left,right; double weight; bool shared; } SpectralPoint;
struct ScoreTargetPlan {
    double rate;
    int32_t midis[SCORE_TARGET_MAX_VOICES];
    uint32_t count;
    SpectralPoint points[2][SCORE_TARGET_MAX_VOICES][PARTIALS];
    unsigned char explained[BINS];
    bool loo;
    int ref_stride,ref_count,components,owner[COMPONENTS];
    float *reference;
    Fit *fits;
};
struct ScoreTargetVerifier {
    double rate;
    uint64_t total,onset_id,onset_frame;
    bool gate,onset_ready;
    PortableOnsetDetector detector;
    FFTSetup fft_long,fft_short;
    float ring[RING],real[FFT_N],imag[FFT_N];
    float window_long[LONG_N],window_short[SHORT_N];
    float magnitude_long[BINS],magnitude_short[SHORT_N];
    float previous_long[BINS];
    double long_sum,short_sum,rms_long,rms_short,tonality,rms_growth;
    Voice current_long[PITCHES],current_short[PITCHES];
    SpectralPoint acoustic_points[2][PITCHES][PARTIALS];
    Voice baseline_long[PITCHES],baseline_short[PITCHES];
    float onset_support[PITCHES];
    HistoryRow history[HISTORY];
    uint32_t history_count,history_cursor;
    const ScoreTargetPlan *bound;
    const ScoreTargetHeads *heads;
    ScoreTargetPolicy policy;
    uint64_t revision,bound_frame,bound_onset,emitted_onset,rival_onset,candidate_onset,read_frame;
    uint32_t stage,confirmations;
    bool read_valid;
    ScoreTargetReadout cached;
};
static const char *names[SCORE_TARGET_FEATURES]={
    "target_count","lowest_midi","pitch_span","rms_db","tonality","short_long_rms_ratio",
    "partial_level_min","partial_level_mean","support_min","support_mean","contrast_min","contrast_mean",
    "fundamental_level_min","fundamental_level_mean","shared_partial_fraction","unexplained_power_fraction",
    "competitor_peak_ratio","foreign_positive_flux_fraction","target_positive_flux_fraction",
    "long_growth_min","long_growth_mean","fundamental_growth_min","fundamental_growth_mean",
    "short_growth_min","short_growth_mean","rms_growth","onset_support_min","onset_support_mean",
    "loo_delta_min","loo_delta_mean","full_wave_fit","loo_delta_max"};
static double clamp(double x,double lo,double hi) { return fmax(lo,fmin(hi,x)); }
static double hz(int midi) { return 440.*pow(2.,(midi-69)/12.); }
static double growth(double now,double old) { return (now-old)/(now+old+1e-7); }
const char *score_target_feature_name(uint32_t i) { return i<SCORE_TARGET_FEATURES?names[i]:NULL; }
uint32_t score_target_plan_count(const ScoreTargetPlan*p) { return p?p->count:0; }
const int32_t *score_target_plan_midis(const ScoreTargetPlan*p) { return p?p->midis:NULL; }

static SpectralPoint point(double rate,int window,double frequency) {
    int fft=window*2,bins=window;
    double center=frequency*fft/rate;
    int radius=(int)ceil(fmax(1.,frequency*.018*fft/rate));
    int aperture=(int)ceil(fmax(1.5*rate/window,frequency*.035)*fft/rate);
    SpectralPoint p={(int)lround(center),(int)floor(center)-radius,(int)ceil(center)+radius,
             (int)lround(center)-aperture,(int)lround(center)+aperture,1,false};
    if(p.bin<2||p.bin>=bins-2) {p.weight=0;return p;}
    p.first=p.first<1?1:p.first;p.last=p.last>=bins?bins-1:p.last;
    p.left=p.left<1?1:p.left;p.right=p.right>=bins?bins-1:p.right;
    return p;
}
static double peak(const float*m,SpectralPoint p) {
    double value=0;for(int i=p.first;i<=p.last;++i)value=fmax(value,m[i]);return value;
}
static Voice voice(const float*m,double rate,int window,int midi,const SpectralPoint*prepared) {
    Voice v={0};double weights=0;
    for(int h=1;h<=PARTIALS;++h) {
        SpectralPoint p=prepared?prepared[h-1]:point(rate,window,hz(midi)*h);
        if(!p.weight)continue;
        double w=1./sqrt(h),a=peak(m,p),border=fmax(m[p.left],m[p.right]);
        double contrast=(a-border)/(a+border+1e-7);
        v.level+=a*w;v.contrast+=contrast*w;
        // This is an acoustic feature, not a decision or a fitted probability.
        v.support+=clamp(contrast,0,1)*w;weights+=w;
        if(h==1)v.fundamental=a;
    }
    if(weights>0){v.level/=weights;v.support/=weights;v.contrast/=weights;}
    return v;
}
static bool prepare_fit(ScoreTargetPlan*p) {
    p->ref_stride=(int)fmax(1,lround(p->rate/9000.));
    p->ref_count=LONG_N/p->ref_stride;if(p->ref_count>REF_N)p->ref_count=REF_N;
    p->reference=calloc(COMPONENTS*REF_N,sizeof(float));
    p->fits=calloc(p->count+1,sizeof(Fit));
    if(!p->reference||!p->fits)return false;
    for(uint32_t v=0;v<p->count;++v)for(int h=1;h<=REF_PARTIALS;++h) {
        double step=6.283185307179586*hz(p->midis[v])*h*p->ref_stride/p->rate;
        if(step>=.9*3.141592653589793)continue;
        for(int phase=0;phase<2;++phase) {
            int c=p->components++;p->owner[c]=(int)v;double norm=0;
            for(int j=0;j<p->ref_count;++j) {
                double w=sin(3.141592653589793*(j+.5)/p->ref_count);
                double x=w*(phase?sin(step*j):cos(step*j));
                p->reference[c*REF_N+j]=(float)x;norm+=x*x;
            }
            norm=sqrt(fmax(norm,1e-12));
            for(int j=0;j<p->ref_count;++j)p->reference[c*REF_N+j]/=(float)norm;
        }
    }
    double gram[COMPONENTS*COMPONENTS]={0};
    for(int i=0;i<p->components;++i)for(int j=0;j<=i;++j) {
        double dot=0;for(int k=0;k<p->ref_count;++k)dot+=(double)p->reference[i*REF_N+k]*p->reference[j*REF_N+k];
        gram[i*COMPONENTS+j]=gram[j*COMPONENTS+i]=dot;
    }
    // Ridge handles duplicated harmonics without claiming they identify strings.
    for(uint32_t omitted=0;omitted<=p->count;++omitted) {
        Fit*f=p->fits+omitted;
        for(int c=0;c<p->components;++c)if(!omitted||p->owner[c]!=(int)omitted-1)f->index[f->count++]=c;
        for(int i=0;i<f->count;++i)for(int j=0;j<=i;++j) {
            double x=gram[f->index[i]*COMPONENTS+f->index[j]]+(i==j?1e-5:0);
            for(int k=0;k<j;++k)x-=f->lower[i*COMPONENTS+k]*f->lower[j*COMPONENTS+k];
            if(i==j)f->lower[i*COMPONENTS+j]=sqrt(fmax(x,1e-10));
            else f->lower[i*COMPONENTS+j]=x/f->lower[j*COMPONENTS+j];
        }
    }
    return true;
}
ScoreTargetPlan *score_target_plan_create(double rate,const int32_t*midis,uint32_t count,bool loo) {
    if(!midis||!count||count>SCORE_TARGET_MAX_VOICES||!isfinite(rate)||rate<8000||rate>192000)return NULL;
    ScoreTargetPlan*p=calloc(1,sizeof(*p));if(!p)return NULL;p->rate=rate;p->count=count;p->loo=loo;
    for(uint32_t i=0;i<count;++i) {
        if(midis[i]<SCORE_TARGET_MIDI_MIN||midis[i]>SCORE_TARGET_MIDI_MAX){score_target_plan_destroy(p);return NULL;}
        for(uint32_t j=0;j<i;++j)if(midis[i]==midis[j]){score_target_plan_destroy(p);return NULL;}
        p->midis[i]=midis[i];
    }
    for(uint32_t i=1;i<count;++i){int32_t x=p->midis[i];uint32_t j=i;while(j&&p->midis[j-1]>x){p->midis[j]=p->midis[j-1];--j;}p->midis[j]=x;}
    for(int w=0;w<2;++w)for(uint32_t i=0;i<count;++i)for(int h=1;h<=PARTIALS;++h) {
        int n=w?LONG_N:SHORT_N;double f=hz(p->midis[i])*h;SpectralPoint q=point(rate,n,f);
        for(uint32_t j=0;j<count;++j)if(j!=i)for(int k=1;k<=PARTIALS;++k)
            if(fabs(f-hz(p->midis[j])*k)<fmax(rate/n,f*.020))q.shared=true;
        p->points[w][i][h-1]=q;
    }
    for(int b=1;b<BINS;++b) {
        double f=(double)b*rate/FFT_N;
        for(uint32_t i=0;i<count;++i) {
            double fundamental=hz(p->midis[i]),h=round(f/fundamental);
            if(h>=1&&h<=12&&fabs(f-h*fundamental)<fmax(1.5*rate/LONG_N,f*.022))p->explained[b]=1;
        }
    }
    if(loo&&!prepare_fit(p)){score_target_plan_destroy(p);return NULL;}return p;
}
void score_target_plan_destroy(ScoreTargetPlan*p){if(p){free(p->reference);free(p->fits);free(p);}}

ScoreTargetVerifier *score_target_create(double rate) {
    if(!isfinite(rate)||rate<8000||rate>192000)return NULL;
    ScoreTargetVerifier*v=calloc(1,sizeof(*v));if(!v)return NULL;v->rate=rate;
    v->fft_long=vDSP_create_fftsetup(13,kFFTRadix2);v->fft_short=vDSP_create_fftsetup(12,kFFTRadix2);
    if(!v->fft_long||!v->fft_short){score_target_destroy(v);return NULL;}
    for(int i=0;i<LONG_N;++i){v->window_long[i]=(float)(.5-.5*cos(6.283185307179586*i/(LONG_N-1)));v->long_sum+=v->window_long[i];}
    for(int i=0;i<SHORT_N;++i){v->window_short[i]=(float)(.5-.5*cos(6.283185307179586*i/(SHORT_N-1)));v->short_sum+=v->window_short[i];}
    for(int w=0;w<2;++w)for(int i=0;i<PITCHES;++i)for(int h=1;h<=PARTIALS;++h)
        v->acoustic_points[w][i][h-1]=point(rate,w?LONG_N:SHORT_N,hz(i+SCORE_TARGET_MIDI_MIN)*h);
    portable_onset_init(&v->detector);return v;
}
void score_target_destroy(ScoreTargetVerifier*v){if(v){if(v->fft_long)vDSP_destroy_fftsetup(v->fft_long);if(v->fft_short)vDSP_destroy_fftsetup(v->fft_short);free(v);}}
void score_target_reset(ScoreTargetVerifier*v) {
    if(!v)return;
    v->total=v->onset_id=v->onset_frame=0;v->gate=v->onset_ready=false;
    v->history_count=v->history_cursor=0;v->bound=NULL;v->heads=NULL;v->revision=0;
    v->bound_frame=v->bound_onset=v->emitted_onset=v->rival_onset=v->candidate_onset=0;
    v->read_valid=false;v->confirmations=0;
    memset(v->ring,0,sizeof(v->ring));memset(v->history,0,sizeof(v->history));
    memset(v->onset_support,0,sizeof(v->onset_support));memset(v->previous_long,0,sizeof(v->previous_long));
    memset(v->magnitude_long,0,sizeof(v->magnitude_long));memset(v->magnitude_short,0,sizeof(v->magnitude_short));
    memset(v->current_long,0,sizeof(v->current_long));memset(v->current_short,0,sizeof(v->current_short));
    memset(v->baseline_long,0,sizeof(v->baseline_long));memset(v->baseline_short,0,sizeof(v->baseline_short));
    v->rms_long=v->rms_short=v->tonality=v->rms_growth=0;
    portable_onset_init(&v->detector);
}
static double spectrum(ScoreTargetVerifier*v,int n,float*magnitude) {
    int fft=n*2;double energy=0;const float*w=n==LONG_N?v->window_long:v->window_short;
    for(int i=0;i<n;++i){float x=v->ring[(v->total-n+i)%RING];energy+=(double)x*x;v->real[i]=x*w[i];}
    memset(v->real+n,0,n*sizeof(float));memset(v->imag,0,fft*sizeof(float));
    DSPSplitComplex z={v->real,v->imag};vDSP_fft_zip(n==LONG_N?v->fft_long:v->fft_short,&z,1,n==LONG_N?13:12,FFT_FORWARD);
    double gain=2/(n==LONG_N?v->long_sum:v->short_sum),sum=0,logs=0;
    for(int b=0;b<n;++b){double p=(double)v->real[b]*v->real[b]+(double)v->imag[b]*v->imag[b];magnitude[b]=(float)(sqrt(p)*gain);if(b>2){sum+=p*gain*gain;logs+=log(fmax(1e-24,p*gain*gain));}}
    if(n==LONG_N)v->tonality=sum>0?clamp(1-exp(logs/(n-3))/(sum/(n-3)),0,1):0;
    return sqrt(energy/n);
}
static void begin_onset(ScoreTargetVerifier*v,const PortableOnset*event) {
    ++v->onset_id;v->onset_frame=(uint64_t)fmax(0,llround(event->time*v->rate));
    v->onset_ready=false;uint64_t best=0;
    for(uint32_t i=0;i<v->history_count;++i) {
        const HistoryRow*h=v->history+i;
        if(h->end<=v->onset_frame&&h->end>=LONG_N&&h->end>=best) {
            best=h->end;memcpy(v->baseline_long,h->long_voice,sizeof(v->baseline_long));
            memcpy(v->baseline_short,h->short_voice,sizeof(v->baseline_short));v->onset_ready=true;
        }
    }
    memset(v->onset_support,0,sizeof(v->onset_support));
    v->rival_onset=0;v->confirmations=0;v->candidate_onset=0;v->read_valid=false;
}
static void analyze(ScoreTargetVerifier*v) {
    v->rms_long=spectrum(v,LONG_N,v->magnitude_long);v->rms_short=spectrum(v,SHORT_N,v->magnitude_short);
    int lag=(int)clamp(lround(.030*v->rate/SCORE_TARGET_HOP),1,HISTORY-1);
    double previous=v->history_count>=(uint32_t)lag?v->history[(v->history_cursor+HISTORY-lag)%HISTORY].rms:v->rms_long;
    v->rms_growth=growth(v->rms_long,previous);
    for(int i=0;i<PITCHES;++i) {
        v->current_long[i]=voice(v->magnitude_long,v->rate,LONG_N,i+SCORE_TARGET_MIDI_MIN,v->acoustic_points[1][i]);
        v->current_short[i]=voice(v->magnitude_short,v->rate,SHORT_N,i+SCORE_TARGET_MIDI_MIN,v->acoustic_points[0][i]);
        if(v->onset_ready&&v->total>=v->onset_frame&&v->total-v->onset_frame<=(uint64_t)(.180*v->rate)) {
            double g=clamp(growth(v->current_long[i].level,v->baseline_long[i].level),0,1);
            double f=clamp(growth(v->current_long[i].fundamental,v->baseline_long[i].fundamental),0,1);
            double support=g*(.5*v->current_long[i].support+.5*f);
            v->onset_support[i]=(float)fmax(v->onset_support[i],support);
        }
    }
    HistoryRow*h=v->history+v->history_cursor;h->end=v->total;h->rms=v->rms_long;
    memcpy(h->long_voice,v->current_long,sizeof(v->current_long));memcpy(h->short_voice,v->current_short,sizeof(v->current_short));
    v->history_cursor=(v->history_cursor+1)%HISTORY;if(v->history_count<HISTORY)++v->history_count;
    v->read_valid=false;
}
bool score_target_feed(ScoreTargetVerifier*v,const float*pcm,size_t count,bool gate,ScoreTargetFrameCallback callback,void*ctx) {
    if(!v||(!pcm&&count))return false;v->gate=gate;
    for(size_t i=0;i<count;++i) {
        if(!isfinite(pcm[i])){score_target_reset(v);return false;}
        v->ring[v->total%RING]=pcm[i];
        PortableOnset event;
        if(portable_onset_feed(&v->detector,pcm[i],v->total/v->rate,(v->total+1)/v->rate,v->rate,-48,&event))begin_onset(v,&event);
        ++v->total;
        if(v->total%SCORE_TARGET_HOP==0) {
            if(v->total>=LONG_N)analyze(v);
            if(callback)callback(ctx,v,v->total);
            memcpy(v->previous_long,v->magnitude_long,sizeof(v->previous_long));
        }
    }
    return true;
}
bool score_target_context(const ScoreTargetVerifier*v,ScoreTargetContext*c) {
    if(!v||!c)return false;
    *c=(ScoreTargetContext){.end_frame=v->total,.onset_id=v->onset_id,.onset_frame=v->onset_frame,
        .ready=v->total>=LONG_N&&v->total%SCORE_TARGET_HOP==0,
        .onset_context_ready=v->onset_ready,.gate_open=v->gate};return true;
}
static double fit_score(const Fit*f,const double*projection,double energy) {
    double y[COMPONENTS],score=0;
    for(int i=0;i<f->count;++i){double x=projection[f->index[i]];for(int j=0;j<i;++j)x-=f->lower[i*COMPONENTS+j]*y[j];y[i]=x/f->lower[i*COMPONENTS+i];score+=y[i]*y[i];}
    return clamp(score/fmax(energy,1e-12),0,1);
}
static void wave_fit(const ScoreTargetVerifier*v,const ScoreTargetPlan*p,ScoreTargetFeatures*f) {
    double input[REF_N],energy=0,projection[COMPONENTS]={0};
    uint64_t start=v->total-(uint64_t)p->ref_count*p->ref_stride;
    for(int j=0;j<p->ref_count;++j) {
        double x=0;for(int k=0;k<p->ref_stride;++k)x+=v->ring[(start+(uint64_t)j*p->ref_stride+k)%RING];
        input[j]=x/p->ref_stride*sin(3.141592653589793*(j+.5)/p->ref_count);energy+=input[j]*input[j];
    }
    for(int c=0;c<p->components;++c)for(int j=0;j<p->ref_count;++j)projection[c]+=input[j]*p->reference[c*REF_N+j];
    double full=fit_score(p->fits,projection,energy),minimum=1,sum=0,maximum=0;
    for(uint32_t i=0;i<p->count;++i){double delta=fmax(0,full-fit_score(p->fits+i+1,projection,energy));f->voice_loo_delta[i]=(float)delta;minimum=fmin(minimum,delta);sum+=delta;maximum=fmax(maximum,delta);}
    f->values[ST_LOO_DELTA_MIN]=(float)minimum;f->values[ST_LOO_DELTA_MEAN]=(float)(sum/p->count);
    f->values[ST_FULL_WAVE_FIT]=(float)full;f->values[ST_LOO_DELTA_MAX]=(float)maximum;
}
bool score_target_features(ScoreTargetVerifier*v,const ScoreTargetPlan*p,ScoreTargetFeatures*f) {
    if(!v||!p||!f||v->rate!=p->rate)return false;memset(f,0,sizeof(*f));
    f->feature_version=SCORE_TARGET_FEATURE_VERSION;f->feature_mask=p->loo?SCORE_TARGET_V2_MASK:SCORE_TARGET_V1_MASK;
    f->end_frame=v->total;f->last_frame=v->total?v->total-1:0;f->target_count=p->count;
    f->onset_id=v->onset_id;f->onset_frame=v->onset_frame;f->onset_context_ready=v->onset_ready;f->gate_open=v->gate;
    if(v->total<LONG_N||v->total%SCORE_TARGET_HOP)return true;f->ready=true;
    float*x=f->values;x[ST_COUNT]=p->count/6.f;x[ST_LOWEST_MIDI]=(p->midis[0]-35)/60.f;
    x[ST_PITCH_SPAN]=(p->midis[p->count-1]-p->midis[0])/60.f;
    x[ST_RMS_DB]=(float)fmax(-120,20*log10(fmax(v->rms_long,1e-6)));x[ST_TONALITY]=(float)v->tonality;
    x[ST_SHORT_LONG_RMS_RATIO]=(float)clamp(v->rms_short/(v->rms_long+1e-7),0,4);x[ST_RMS_GROWTH]=(float)v->rms_growth;
    int minimums[]={ST_PARTIAL_LEVEL_MIN,ST_SUPPORT_MIN,ST_CONTRAST_MIN,ST_FUNDAMENTAL_LEVEL_MIN,ST_LONG_GROWTH_MIN,ST_FUNDAMENTAL_GROWTH_MIN,ST_SHORT_GROWTH_MIN,ST_ONSET_SUPPORT_MIN};
    for(size_t i=0;i<sizeof(minimums)/sizeof(*minimums);++i)x[minimums[i]]=FLT_MAX;
    double shared=0,weight=0;
    for(uint32_t i=0;i<p->count;++i) {
        int note=p->midis[i]-35;Voice current=voice(v->magnitude_long,v->rate,LONG_N,p->midis[i],p->points[1][i]);
        double values[]={clamp(current.level/(v->rms_long+1e-7),0,4),current.support,current.contrast,
            clamp(current.fundamental/(v->rms_long+1e-7),0,4),
            v->onset_ready?growth(v->current_long[note].level,v->baseline_long[note].level):0,
            v->onset_ready?growth(v->current_long[note].fundamental,v->baseline_long[note].fundamental):0,
            v->onset_ready?growth(v->current_short[note].level,v->baseline_short[note].level):0,v->onset_support[note]};
        for(size_t k=0;k<sizeof(minimums)/sizeof(*minimums);++k){int c=minimums[k];x[c]=(float)fmin(x[c],values[k]);x[c+1]+=(float)(values[k]/p->count);}
        f->voice_support[i]=(float)current.support;f->voice_onset_support[i]=v->onset_support[note];
        for(int h=0;h<PARTIALS;++h)if(p->points[1][i][h].weight){double w=1./sqrt(h+1);weight+=w;if(p->points[1][i][h].shared)shared+=w;}
    }
    x[ST_SHARED_PARTIAL_FRACTION]=(float)(shared/fmax(weight,1e-12));
    double energy=0,unexplained=0,maxpeak=0,rival=0,targetflux=0,foreignflux=0;
    int limit=(int)fmin(BINS-1,ceil(6000*FFT_N/v->rate));
    for(int b=2;b<limit;++b) {
        double a=v->magnitude_long[b],e=a*a,flux=fmax(0,a-v->previous_long[b]);energy+=e;maxpeak=fmax(maxpeak,a);
        if(p->explained[b])targetflux+=flux;else {unexplained+=e;foreignflux+=flux;
            if(a>=v->magnitude_long[b-1]&&a>=v->magnitude_long[b+1])rival=fmax(rival,a);}
    }
    x[ST_UNEXPLAINED_POWER_FRACTION]=(float)(unexplained/fmax(energy,1e-12));
    x[ST_COMPETITOR_PEAK_RATIO]=(float)(rival/fmax(maxpeak,1e-7));
    x[ST_FOREIGN_POSITIVE_FLUX_FRACTION]=(float)(foreignflux/fmax(targetflux+foreignflux,1e-7));
    x[ST_TARGET_POSITIVE_FLUX_FRACTION]=(float)(targetflux/fmax(targetflux+foreignflux,1e-7));
    if(p->loo)wave_fit(v,p,f);return true;
}
float score_target_head_probability(const ScoreTargetLinearHead*h,uint32_t mask,const float*x,float*logit) {
    if(!h||!x)return 0;double z=h->bias;
    for(uint32_t i=0;i<SCORE_TARGET_FEATURES;++i)if(mask&(UINT32_C(1)<<i))z+=(double)h->weight[i]*(x[i]-h->mean[i])*h->inverse_std[i];
    if(logit)*logit=(float)z;if(!isfinite(z))return 0;
    return(float)(z>=0?1/(1+exp(-z)):exp(z)/(1+exp(z)));
}
ScoreTargetPolicy score_target_default_policy(void) {
    return(ScoreTargetPolicy){.presence_threshold=.85f,.fresh_threshold=.85f,.competitor_limit=.35f,
        .minimum_onset_support=.03f,.confirmation_hops=2,.minimum_attack_samples=SHORT_N,
        .early_presence_threshold=.95f,.early_fresh_threshold=.95f,
        .early_competitor_limit=.10f,.early_minimum_onset_support=.15f,.early_minimum_loo=.005f};
}
bool score_target_bind(ScoreTargetVerifier*v,const ScoreTargetPlan*p,uint64_t revision,uint32_t stage,const ScoreTargetHeads*h,const ScoreTargetPolicy*policy) {
    if(!v||!p||p->rate!=v->rate||!revision||revision<=v->revision||stage<1||stage>3||((stage>=2)!=p->loo))return false;
    if(h&&(h->feature_version!=SCORE_TARGET_FEATURE_VERSION||h->feature_mask!=(stage==1?SCORE_TARGET_V1_MASK:SCORE_TARGET_V2_MASK)))return false;
    ScoreTargetPolicy selected=policy?*policy:score_target_default_policy();
    const float probabilities[]={selected.presence_threshold,selected.fresh_threshold,selected.competitor_limit,
        selected.minimum_onset_support,selected.early_presence_threshold,selected.early_fresh_threshold,
        selected.early_competitor_limit,selected.early_minimum_onset_support,selected.early_minimum_loo};
    for(size_t i=0;i<sizeof(probabilities)/sizeof(*probabilities);++i)
        if(!isfinite(probabilities[i])||probabilities[i]<0||probabilities[i]>1)return false;
    if(!selected.confirmation_hops)return false;
    if(h)for(int head=0;head<2;++head){const ScoreTargetLinearHead*q=head?&h->fresh:&h->presence;
        if(!isfinite(q->bias))return false;
        for(uint32_t i=0;i<SCORE_TARGET_FEATURES;++i)if((h->feature_mask&(UINT32_C(1)<<i))&&
            (!isfinite(q->weight[i])||!isfinite(q->mean[i])||!isfinite(q->inverse_std[i])||q->inverse_std[i]<0))return false;
    }
    v->bound=p;v->heads=h;v->revision=revision;v->stage=stage;v->policy=selected;
    v->bound_frame=v->total;v->bound_onset=v->onset_id;v->confirmations=0;v->candidate_onset=0;v->rival_onset=0;v->read_valid=false;return true;
}
bool score_target_readout(ScoreTargetVerifier*v,ScoreTargetReadout*r) {
    if(!v||!r||!v->bound)return false;
    if(v->read_valid&&v->read_frame==v->total){*r=v->cached;r->attack=false;return true;}
    memset(r,0,sizeof(*r));r->target_revision=v->revision;r->stage=v->stage;
    if(!score_target_features(v,v->bound,&r->features))return false;
    r->attack_id=v->onset_id;r->attack_source_frame=v->onset_frame;
    r->model_ready=v->heads!=NULL;
    if(r->model_ready&&r->features.ready) {
        r->presence_probability=score_target_head_probability(&v->heads->presence,v->heads->feature_mask,r->features.values,&r->presence_logit);
        r->fresh_probability=score_target_head_probability(&v->heads->fresh,v->heads->feature_mask,r->features.values,&r->fresh_logit);
        r->presence=r->presence_probability>=v->policy.presence_threshold;
        r->fresh=r->fresh_probability>=v->policy.fresh_threshold;
        // A pre-existing unrelated tail is not evidence of a newly struck rival.
        // Actual off-target growth remains separate from both P/F task labels.
        float rival=r->features.values[ST_COMPETITOR_PEAK_RATIO]*r->features.values[ST_FOREIGN_POSITIVE_FLUX_FRACTION];
        bool observed=v->total>=v->onset_frame&&v->total-v->onset_frame>=v->policy.minimum_attack_samples;
        if(v->onset_id&&observed&&rival>v->policy.competitor_limit)v->rival_onset=v->onset_id;
        r->open_rival=v->rival_onset==v->onset_id&&v->onset_id;
        bool identity=observed&&v->onset_ready&&v->onset_id>v->bound_onset&&v->onset_frame>=v->bound_frame&&v->onset_id!=v->emitted_onset;
        r->candidate=r->presence&&r->fresh&&identity&&v->gate&&!r->open_rival&&r->features.values[ST_ONSET_SUPPORT_MIN]>=v->policy.minimum_onset_support;
        if(r->candidate) {
            if(v->candidate_onset!=v->onset_id){v->candidate_onset=v->onset_id;v->confirmations=0;}
            ++v->confirmations;
            bool early=v->stage==3&&r->presence_probability>=v->policy.early_presence_threshold&&r->fresh_probability>=v->policy.early_fresh_threshold&&
                rival<=v->policy.early_competitor_limit&&
                r->features.values[ST_ONSET_SUPPORT_MIN]>=v->policy.early_minimum_onset_support&&r->features.values[ST_LOO_DELTA_MIN]>=v->policy.early_minimum_loo;
            if(early||v->confirmations>=v->policy.confirmation_hops){r->attack=true;r->early=early;v->emitted_onset=v->onset_id;}
            else r->pending=true;
        }else {v->confirmations=0;v->candidate_onset=0;}
    }
    v->read_frame=v->total;v->read_valid=true;v->cached=*r;return true;
}
