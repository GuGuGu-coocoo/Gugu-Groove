#include "score_point_tracker.h"
#if defined(__APPLE__) && !defined(GUGU_PORTABLE_DSP)
#include <Accelerate/Accelerate.h>
#else
#include "accelerate_compat.h"
#endif
#include <math.h>
#include <stdlib.h>
#include <string.h>

// One causal spectrum per hop. Only target point locations and their local
// competitors enter the decision; no pitch list or generic onset is required.
enum { FFT_N=4096, LOG_N=12, HISTORY=8, PARTIALS=6, VOICES=6, HOP=256, ATTACK_ROWS=96 };
enum { REF_LENGTH=288, REF_PARTIALS=5, REF_COMPONENTS=2*REF_PARTIALS*VOICES };
typedef struct { int bin, low, high; float weight; } ScoreFrequencyPoint;
typedef struct { uint64_t frame; float bass, fundamentals[VOICES]; } AttackEnergy;
struct ScorePointTracker {
    double rate; int length, write, hop, voices, cursor, rows, low_bin, high_bin;
    uint64_t total, last_attack, plan_start, rise_start;
    bool armed, candidate_sent, confirmed, pending;
    uint64_t inspection, pending_origin; ScorePointEvidence pending_evidence;
    float window[FFT_N], ring[FFT_N], real[FFT_N], imag[FFT_N];
    float power[HISTORY][FFT_N/2], gain, residual[FFT_N/2];
    AttackEnergy attack_energy[ATTACK_ROWS];
    int bass_start, bass_end, energy_write;
    ScoreFrequencyPoint plan[VOICES][PARTIALS]; float midi_hz[VOICES]; FFTSetup fft;
    int ref_stride,ref_length,ref_components;
    float ref_window[REF_LENGTH],ref[REF_COMPONENTS][REF_LENGTH],inv_norm[REF_COMPONENTS];
};

bool score_point_game_uses_strict(const int *midis, int count) {
    return midis && (count == 1 || (count == 2 && midis[0] >= 67 && midis[1] >= 67));
}

ScorePointTracker *score_point_create(double rate) {
    if (!isfinite(rate) || rate<8000 || rate>192000) return NULL;
    ScorePointTracker *t=calloc(1,sizeof(*t)); if (!t) return NULL;
    t->fft=vDSP_create_fftsetup(LOG_N,kFFTRadix2); if (!t->fft) { free(t); return NULL; }
    t->rate=rate; t->length=(int)fmin(FFT_N,lround(.041*rate));
    t->ref_stride=(int)fmax(1,lround(rate/9000.));
    t->ref_length=(int)fmin(REF_LENGTH,fmin(FFT_N/t->ref_stride,lround(.029*rate/t->ref_stride)));
    for(int j=0;j<t->ref_length;j++) t->ref_window[j]=sinf(3.14159265f*(j+.5f)/t->ref_length);
    for(int j=0;j<t->length;j++) t->window[j]=.5f-.5f*cosf(6.28318530718f*j/(t->length-1));
    t->gain=2.f/t->length;t->low_bin=(int)fmax(2,70*FFT_N/rate);
    t->high_bin=(int)fmin(FFT_N/2-2,2700*FFT_N/rate); score_point_reset(t);return t;
}

// A family of score-synthesized waveforms. Each target partial has two
// quadratures so the player is free to choose phase, loudness and timbre.
static void synthesize_reference(ScorePointTracker *t) {
    t->ref_components=0;
    for(int h=1;h<=REF_PARTIALS;h++) for(int v=0;v<t->voices;v++) {
        double hz=t->midi_hz[v]*h,step=6.283185307179586*hz*t->ref_stride/t->rate;
        if(step>=.9*3.141592653589793) continue;
        int i=t->ref_components;t->ref_components+=2;
        double c=1,s=0,cs=cos(step),sn=sin(step),nc=0,ns=0;
        for(int j=0;j<t->ref_length;j++) {
            float cw=(float)c*t->ref_window[j],sw=(float)s*t->ref_window[j];
            t->ref[i][j]=cw;t->ref[i+1][j]=sw;nc+=cw*cw;ns+=sw*sw;
            double next=c*cs-s*sn;s=s*cs+c*sn;c=next;
        }
        t->inv_norm[i]=(float)(1./nc);t->inv_norm[i+1]=(float)(1./ns);
    }
}

// Fit relative amplitudes and phases against the direct PCM attack. The
// squared residual after fitting is normalized by the player's own energy.
// Two coordinate sweeps accommodate nonorthogonal partials in short chords.
static float reference_similarity(const ScorePointTracker *t) {
    float residual[REF_LENGTH];
    double input=0;int index=t->write-t->ref_length*t->ref_stride+FFT_N;
    for(int j=0;j<t->ref_length;j++) {
        double sum=0;
        for(int k=0;k<t->ref_stride;k++) sum+=t->ring[index++%FFT_N];
        float x=(float)(sum/t->ref_stride)*t->ref_window[j];
        residual[j]=x;input+=x*x;
    }
    if(input<=1e-12) return 0;
    for(int pass=0;pass<2;pass++) for(int i=0;i<t->ref_components;i++) {
        const float *component=t->ref[i];float dot=0;
        for(int j=0;j<t->ref_length;j++) dot+=component[j]*residual[j];
        float weight=dot*t->inv_norm[i];
        for(int j=0;j<t->ref_length;j++) residual[j]-=weight*component[j];
    }
    double unexplained=0;
    for(int j=0;j<t->ref_length;j++) unexplained+=residual[j]*residual[j];
    return (float)fmax(0,1.-unexplained/input);
}
void score_point_destroy(ScorePointTracker *t) {
    if (t) { vDSP_destroy_fftsetup(t->fft);free(t); }
}
void score_point_reset(ScorePointTracker *t) {
    if (!t) return;
    memset(t->ring,0,sizeof(t->ring));memset(t->power,0,sizeof(t->power));
    t->write=t->hop=t->rows=t->cursor=0; t->total=t->last_attack=t->plan_start=t->rise_start=0;
    t->armed=true;t->candidate_sent=t->confirmed=t->pending=false;
    t->energy_write=0;memset(t->attack_energy,0,sizeof(t->attack_energy));
}
void score_point_target(ScorePointTracker *t,const int *midis,int n) {
    if (!t) return;
    t->plan_start=t->total;t->candidate_sent=t->confirmed=t->pending=false;t->rise_start=0;t->voices=0;
    if (!midis || n<1 || n>VOICES) return;
    float lowest=INFINITY;
    for (int i=0;i<n;i++) {
        if (midis[i]<35 || midis[i]>95) return;
        for (int j=0;j<i;j++) if (midis[j]==midis[i]) return;
        t->midi_hz[i]=440.f*powf(2.f,(midis[i]-69)/12.f);
        lowest=fminf(lowest,t->midi_hz[i]);
    }
    t->voices=n;synthesize_reference(t);double df=t->rate/FFT_N;
    t->bass_start=(int)ceil(60/df);t->bass_end=(int)floor(.78*lowest/df);
    // Precompute which spectral peaks the intended voicing could explain.
    // Aperture follows Hann resolution at low frequency and tuning at high frequency.
    for (int b=t->low_bin;b<=t->high_bin;b++) {
        float hz=(float)(b*df);t->residual[b]=1;
        for(int i=0;i<n;i++) {
            float f=t->midi_hz[i],h=roundf(hz/f);
            if (h>=1 && h<=18 && fabsf(hz-h*f)<fmaxf((float)(1.4*t->rate/t->length),hz*.022f)) t->residual[b]=0;
        }
    }
    for(int i=0;i<n;i++) for(int h=1;h<=PARTIALS;h++) {
        float f=t->midi_hz[i]*h;
        int b=(int)lround(f/df);int delta=(int)ceil(fmax(1.45*t->rate/t->length,f*.051)/df);
        ScoreFrequencyPoint p={b,b-delta,b+delta,1.f/sqrtf(h)};
        if (p.low<1 || p.high>=FFT_N/2-1) p.weight=0;
        for(int j=0;j<n;j++) if(j!=i) {
            int k=(int)lround(f/t->midi_hz[j]);
            if(k>=1 && k<=12 && fabsf(f-k*t->midi_hz[j])<fmaxf((float)(t->rate/t->length),f*.020f)) p.weight=0;
        }
        t->plan[i][h-1]=p;
    }
}

static void measure(ScorePointTracker *t,ScorePointEvidence *e) {
    int pos=(t->write-t->length+FFT_N)%FFT_N;
    for (int i=0;i<t->length;i++) t->real[i]=t->ring[(pos+i)%FFT_N]*t->window[i];
    memset(t->real+t->length,0,(FFT_N-t->length)*sizeof(float));memset(t->imag,0,sizeof(t->imag));
    DSPSplitComplex z={t->real,t->imag};vDSP_fft_zip(t->fft,&z,1,LOG_N,FFT_FORWARD);
    int ix=t->cursor,lag=(int)fmin(HISTORY-1,fmax(1,lround(.030*t->rate/HOP)));
    float *now=t->power[ix],*prev=t->power[(ix+HISTORY-lag)%HISTORY];t->cursor=(ix+1)%HISTORY;
    for(int b=0;b<FFT_N/2;b++) now[b]=hypotf(t->real[b],t->imag[b])*t->gain;
    AttackEnergy *energy=&t->attack_energy[t->energy_write];
    energy->frame=t->total;energy->bass=0;
    for(int b=t->bass_start;b<=t->bass_end;b++) energy->bass=fmaxf(energy->bass,now[b]);
    for(int v=0;v<t->voices;v++) {
        double index=t->midi_hz[v]*FFT_N/t->rate;
        int b=(int)index;float frac=(float)(index-b);
        energy->fundamentals[v]=(1-frac)*now[b]+frac*now[b+1];
    }
    t->energy_write=(t->energy_write+1)%ATTACK_ROWS;
    if(t->rows<HISTORY) t->rows++;
    float expected=0, competitor=0; const float floor=0.00004f;
    e->coverage=e->strength=e->attack=1; int usable=0;
    for(int v=0;v<t->voices;v++) {
        float weights=0,supported=0,level=0,fresh=0;int hits=0,count=0;
        for(int k=0;k<PARTIALS;k++) {
            ScoreFrequencyPoint p=t->plan[v][k]; if(p.weight<=0) continue;
            float a=now[p.bin],border=fmaxf(now[p.low],now[p.high]),old=prev[p.bin];
            float separation=(a-border)/(a+border+floor),growth=(a-old)/(a+old+floor);
            bool match=a>floor && separation>.12f && growth>.09f;
            count++;weights+=p.weight;expected=fmaxf(expected,a);
            if(match) {hits++;supported+=p.weight;level+=p.weight*fmaxf(0,separation);fresh+=p.weight*fmaxf(0,growth);}
        }
        if (count>=2 && hits>=2) usable++;
        e->points+=count;e->matched+=hits;
        e->coverage=fminf(e->coverage,supported/(weights+1e-10f));
        e->strength=fminf(e->strength,level/(supported+1e-10f));e->attack=fminf(e->attack,fresh/(supported+1e-10f));
    }
    for(int b=t->low_bin;b<=t->high_bin;b++) if(t->residual[b] && now[b]>now[b-1] && now[b]>=now[b+1])
        competitor=fmaxf(competitor,fminf(now[b],2*fmaxf(0,now[b]-prev[b])));
    e->fraction=e->points ? (float)e->matched/e->points : 0;
    e->competing=competitor/(expected+floor);
    e->used=usable==t->voices && e->coverage>=.53f && e->strength>=.39f && e->attack>=.26f && e->competing<=.43f;
}

// Disjoint low-frequency energy cannot come from any intended harmonic.
// Compare its largest observed amplitude with the weakest intended fundamental
// during *this* attack. A short extra string must not disappear from the veto
// when the target chord is still ringing at the eventual decision.
static float bass_conflict(const ScorePointTracker *t,uint64_t origin) {
    float bass=0,peaks[VOICES]={0},weakest=INFINITY;
    int index=t->energy_write;
    for(int j=0;j<ATTACK_ROWS;j++) {
        index=(index+ATTACK_ROWS-1)%ATTACK_ROWS;
        const AttackEnergy *e=&t->attack_energy[index];
        if(e->frame<=origin || e->frame<=t->plan_start) break;
        bass=fmaxf(bass,e->bass);
        for(int v=0;v<t->voices;v++) peaks[v]=fmaxf(peaks[v],e->fundamentals[v]);
    }
    for(int v=0;v<t->voices;v++) weakest=fminf(weakest,peaks[v]);
    return bass/fmaxf(weakest,1.e-8f);
}

// A single pitched string repeats at its period. A sustained competing string
// introduces nonperiodic energy relative to that period, even when a loud
// target was detected first. Evaluate on later PCM, without backdating arrival.
static float periodic_support(const ScorePointTracker *t) {
    int length=(int)fmin(FFT_N/2,lround(t->rate*.021));
    int lo=(int)fmax(1,lround(t->rate/t->midi_hz[0]*.98));
    int hi=(int)fmin(FFT_N-length-1,lround(t->rate/t->midi_hz[0]*1.02));
    float best=0;int start=t->write-length+2*FFT_N;
    for(int lag=lo;lag<=hi;lag++) {
        double a=0,b=0,c=0;
        for(int j=0;j<length;j++) {
            float cur=t->ring[(start+j)%FFT_N],old=t->ring[(start+j-lag)%FFT_N];
            a+=cur*cur;b+=old*old;c+=cur*old;
        }
        float v=(float)(c/sqrt(fmax(a*b,1e-18)));best=fmaxf(best,v);
    }
    return best;
}

// Annihilate each expected period in the mixture. In a double stop each
// target overlaps the other, so single-period correlation alone is ambiguous.
// The cascade suppresses components periodic at either target, leaving the
// energy of unexplained strings. Use fractional sample delays at both pitches.
static float dyad_residual(const ScorePointTracker *t) {
    int length=(int)fmin(FFT_N/3,lround(t->rate*.018));
    double d0=t->rate/t->midi_hz[0],d1=t->rate/t->midi_hz[1];
    int a=(int)d0,b=(int)d1;float u=(float)(d0-a),v=(float)(d1-b);
    if(a+b+length+2>=FFT_N) return 1;
    double power=0,remaining=0;
    for(int i=t->write-length+2*FFT_N;i<t->write+2*FFT_N;i++) {
        float sample=t->ring[i%FFT_N];
        float at_a=(1-u)*t->ring[(i-a)%FFT_N]+u*t->ring[(i-a-1)%FFT_N];
        float at_b=(1-v)*t->ring[(i-b)%FFT_N]+v*t->ring[(i-b-1)%FFT_N];
        float both=(1-v)*((1-u)*t->ring[(i-a-b)%FFT_N]+u*t->ring[(i-a-b-1)%FFT_N])+
                    v*((1-u)*t->ring[(i-a-b-1)%FFT_N]+u*t->ring[(i-a-b-2)%FFT_N]);
        float delta=sample-at_a-at_b+both;power+=sample*sample;remaining+=delta*delta;
    }
    return (float)sqrt(remaining/fmax(1e-12,power));
}

bool score_point_feed(ScorePointTracker *t,const float *pcm,int n,bool gate_open,ScorePointEvidence *out) {
    if(!t || !pcm || !out || n<1 || n>HOP) return false;
    bool emitted=false;
    for(int i=0;i<n;i++) {
        if(!isfinite(pcm[i])) {score_point_reset(t);continue;}
        t->ring[t->write]=pcm[i];t->write=(t->write+1)%FFT_N;t->total++;
        if(++t->hop<HOP) continue;
        t->hop=0;if(!t->voices) {t->rows=0;continue;}
        ScorePointEvidence e={0};measure(t,&e);
        // Initial zeros or stale pre-target spectra cannot manufacture a rise.
        if(t->rows<HISTORY || t->total<(uint64_t)t->length+(HISTORY-1)*HOP || !gate_open) {t->rise_start=0;t->pending=false;continue;}
        if(t->pending) {
            if(t->total<t->inspection) continue;
            t->pending=false; float residual=t->voices==1 ? 1.f-periodic_support(t) : dyad_residual(t);
            float limit=t->voices==1 ? .16f : .30f;
            float bass=bass_conflict(t,t->pending_origin);
            *out=t->pending_evidence;out->reference_similarity=reference_similarity(t);
            out->used=residual<=limit && bass<=.20f && out->reference_similarity>=.85f;
            out->last_frame=t->total-1;out->age_frames=(int)(out->last_frame-t->pending_origin);
            out->competing=fmaxf(fmaxf(out->competing,residual),bass);
            if(out->used) t->last_attack=t->pending_origin;
            emitted=true;
            t->armed=false;t->confirmed=true;continue;
        }
        bool rise=e.coverage>=.25f && e.attack>=.18f;
        if (!rise) {t->armed=true;t->rise_start=0;t->candidate_sent=t->confirmed=false;continue;}
        if(!t->rise_start) t->rise_start=t->total;
        uint64_t origin=t->rise_start>(unsigned)t->length/2?t->rise_start-t->length/2:0;
        if(origin<t->plan_start || (t->last_attack && origin<=t->last_attack+(uint64_t)(.032*t->rate))) continue;
        if(!t->armed || t->confirmed || (t->candidate_sent && !e.used)) continue;
        e.last_frame=t->total-1;e.age_frames=(int)(e.last_frame-origin);
        e.reference_similarity=reference_similarity(t);
        if(e.used && t->voices>2 && (bass_conflict(t,origin)>.20f || e.reference_similarity<.85f)) e.used=false;
        if(e.used && t->voices<=2) {
            t->pending=true;t->pending_origin=origin;t->pending_evidence=e;
            t->inspection=t->total+(uint64_t)llround((t->voices==1 ? .034 : .022)*t->rate);e.used=false;
        }
        *out=e;emitted=true;t->candidate_sent=true;
        if(e.used) {t->last_attack=origin;t->confirmed=true;t->armed=false;}
    }
    return emitted;
}
