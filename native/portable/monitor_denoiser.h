#pragma once
/* Gugu Groove's monitor-only integration of the separately linked,
 * LGPL-2.1-or-later libspecbleach. No recognition or recording input is changed.
 * Setup/destroy allocate; configure/process/clear_stream do not allocate after
 * setup. A single effects consumer owns this instance, including parameter
 * loads. The library's general reset_dsp_state API rebuilds its engines and
 * must never be used by this wrapper on that consumer thread. */
#include "../third_party/libspecbleach/include/specbleach_denoiser.h"
#include <math.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

enum { GG_DENOISER_FRAME = 512 };
typedef struct {
 specbleach_denoiser *engine;
 SpecbleachDenoiserParameters parameters;
 uint32_t rate, latency, hop, learn_serial;
 uint64_t learn_remaining;
 float delayed[GG_DENOISER_FRAME];
 uint32_t cursor;
 double reduction_db, sensitivity_db, protection;
 double noise_power, learning_energy, input_power, power_alpha, power_gain, quiet_threshold;
 uint32_t quiet_samples, quiet_hold;
 int adaptive, has_profile, tracking;
} GGDenoiser;

static inline void gg_denoiser_load(GGDenoiser *s) {
 /* SPP-MMSE is allocated once in create. Curve and geometry stay fixed, so
  * the audited load path only copies scalars and updates existing filters. */
 s->parameters.learn_noise=s->learn_remaining?SPECBLEACH_LEARN_ALL:SPECBLEACH_LEARN_OFF;
 s->parameters.adaptive_noise=s->adaptive&&s->has_profile&&s->tracking&&!s->learn_remaining;
 (void)specbleach_denoiser_load_parameters(s->engine,&s->parameters,sizeof(s->parameters));
}

static inline void gg_denoiser_tone_controls(GGDenoiser *s) {
 s->parameters.reduction_gain=(float)pow(10,-s->reduction_db/20);
 s->parameters.tonal_reduction_gain=s->parameters.reduction_gain;
 s->parameters.noise_profile_scale=(float)pow(10,s->sensitivity_db/10);
 s->parameters.tonal_noise_profile_scale=s->parameters.noise_profile_scale;
 s->parameters.masking_depth=(float)s->protection;
 s->parameters.transient_protection_enable=s->protection>0;
}
static inline GGDenoiser *gg_denoiser_create(double rate) {
 if(!isfinite(rate)||rate<8000||rate>192000||rate!=floor(rate))return NULL;
 GGDenoiser *s=(GGDenoiser*)calloc(1,sizeof(*s));if(!s)return NULL;
 s->rate=(uint32_t)rate;s->power_alpha=exp(-1/(.020*rate));s->power_gain=1-s->power_alpha;
 s->quiet_hold=s->rate/2;s->quiet_threshold=1e-14;
 /* Tiny upward rounding prevents ms-to-sample truncation to511 at44.1k.
  * Both public latency and hop are queried and validated, never assumed. */
 float ms=nextafterf(512000.f/(float)s->rate,INFINITY);
 s->engine=specbleach_denoiser_initialize(s->rate,ms,SPECBLEACH_INIT_LOW_LATENCY);
 if(!s->engine){free(s);return NULL;}
 s->latency=specbleach_denoiser_get_latency(s->engine);
 s->hop=specbleach_denoiser_get_hop_size(s->engine);
 if(s->latency!=GG_DENOISER_FRAME||s->hop!=64){specbleach_denoiser_free(s->engine);free(s);return NULL;}
 s->parameters=specbleach_denoiser_get_default_parameters();
 s->parameters.smoothing_mode=SPECBLEACH_SMOOTHING_TEMPORAL;
 s->parameters.reduction_curve_enabled=false;
 s->parameters.reduction_curve_bias=NULL;
 s->parameters.noise_estimation_method=SPECBLEACH_NOISE_ESTIMATION_SPP_MMSE;
 /* Preallocate the optional estimator without sending it any guitar. */
 s->parameters.adaptive_noise=true;
 if(!specbleach_denoiser_load_parameters(s->engine,&s->parameters,sizeof(s->parameters))){specbleach_denoiser_free(s->engine);free(s);return NULL;}
 s->reduction_db=18;s->protection=.75;
 gg_denoiser_tone_controls(s);gg_denoiser_load(s);return s;
}
static inline void gg_denoiser_destroy(GGDenoiser *s) {
 if(s){specbleach_denoiser_free(s->engine);free(s);}
}
static inline void gg_denoiser_configure(GGDenoiser *s,double reduction_db,
 double sensitivity_db,double protection,int adaptive,uint32_t learn_serial) {
 if(!s)return;
 if(s->reduction_db==reduction_db&&s->sensitivity_db==sensitivity_db&&
    s->protection==protection&&s->adaptive==adaptive&&s->learn_serial==learn_serial)return;
 if(s->reduction_db!=reduction_db||s->sensitivity_db!=sensitivity_db||s->protection!=protection){
  s->reduction_db=reduction_db;s->sensitivity_db=sensitivity_db;s->protection=protection;
  gg_denoiser_tone_controls(s);
 }
 s->adaptive=adaptive;
 if(!adaptive){s->tracking=0;s->quiet_samples=0;}
 if(learn_serial!=s->learn_serial){
  s->learn_serial=learn_serial;
  if(learn_serial){ /* Zero acknowledges no request (e.g. a preset reload). */
   specbleach_denoiser_reset_noise_profile(s->engine); /* Existing arrays only. */
   s->has_profile=0;s->learn_remaining=(uint64_t)s->rate*2;
   s->learning_energy=0;s->tracking=0;s->quiet_samples=0;
  }
 }
 gg_denoiser_load(s);
}
static inline double gg_denoiser_process(GGDenoiser *s,double sample) {
 if(!s)return sample;
 float input=(float)sample,output=0,delayed=s->delayed[s->cursor];
 s->delayed[s->cursor]=input;s->cursor=(s->cursor+1)&(GG_DENOISER_FRAME-1);
 s->input_power=s->power_alpha*s->input_power+s->power_gain*sample*sample;
 if(s->adaptive&&s->has_profile&&!s->learn_remaining){
  /* A speech-oriented adaptive estimator demonstrably absorbs held guitar
   * chords. Only let it update in a settled, low-level noise-only interval.
   * Loud/uncertain changes freeze estimation instead of learning a note.
   * A large change in the actual noise needs an explicit new capture. */
  if(s->input_power>s->quiet_threshold)s->quiet_samples=0;
  else if(s->quiet_samples<s->rate)s->quiet_samples++;
  int tracking=s->quiet_samples>=s->quiet_hold;
  if(tracking!=s->tracking){s->tracking=tracking;gg_denoiser_load(s);}
 }
 (void)specbleach_denoiser_process(s->engine,1,&input,&output);
 if(s->learn_remaining){
  s->learning_energy+=sample*sample;
  if(--s->learn_remaining==0){
   s->noise_power=s->learning_energy/(2*s->rate);
   s->quiet_threshold=fmax(s->noise_power*4,1e-14);gg_denoiser_load(s);
  }
  return delayed;
 }
 if(!s->has_profile&&specbleach_denoiser_has_any_profile(s->engine)){
  s->has_profile=1;gg_denoiser_load(s);
 }
 /* No profile must never classify the first played note as background.
  * Amount0 is sample-exact aligned dry, even with a stored/adaptive profile. */
 return !s->has_profile||s->reduction_db<=0?delayed:output;
}
/* Process an already-available monitor block without accumulating another
 * block. Double intermediates preserve the surrounding effect chain; the
 * spectral library sees the same float conversion as the sample API. Split
 * only where a real capture/tracking transition changes its parameters. */
static inline void gg_denoiser_render_span(GGDenoiser *s,const float *input,
 float *scratch,double *output,size_t count) {
 if(!count)return;
 (void)specbleach_denoiser_process(s->engine,(uint32_t)count,input,scratch);
 if(s->has_profile&&s->reduction_db>0)
  for(size_t i=0;i<count;i++)output[i]=scratch[i];
}
static inline void gg_denoiser_process_block(GGDenoiser *s,const double *input,
 double *output,size_t count) {
 if(!s){memmove(output,input,count*sizeof(*output));return;}
 enum { BLOCK=128 };
 float converted[BLOCK],scratch[BLOCK];
 while(count){
  size_t n=count<BLOCK?count:BLOCK,begin=0;
  if(s->has_profile&&!s->adaptive&&!s->learn_remaining&&s->reduction_db>0){
   /* In the steady wet path only the FFT result is returned. Still record
    * the dry history and input power for an immediate amount/tracking edit. */
   uint32_t cursor=s->cursor;
   double input_power=s->input_power;
   for(size_t i=0;i<n;i++){
    double sample=input[i];
    float value=(float)sample;
    converted[i]=value;s->delayed[cursor]=value;
    cursor=(cursor+1)&(GG_DENOISER_FRAME-1);
    input_power=s->power_alpha*input_power+s->power_gain*sample*sample;
   }
   s->cursor=cursor;s->input_power=input_power;
   gg_denoiser_render_span(s,converted,scratch,output,n);
   input+=n;output+=n;count-=n;
   continue;
  }
  int check_profile=!s->has_profile&&!s->learn_remaining;
  for(size_t i=0;i<n;i++){
   double sample=input[i];
   float value=(float)sample,delayed=s->delayed[s->cursor];
   s->delayed[s->cursor]=value;s->cursor=(s->cursor+1)&(GG_DENOISER_FRAME-1);
   s->input_power=s->power_alpha*s->input_power+s->power_gain*sample*sample;
   if(s->adaptive&&s->has_profile&&!s->learn_remaining){
    if(s->input_power>s->quiet_threshold)s->quiet_samples=0;
    else if(s->quiet_samples<s->rate)s->quiet_samples++;
    int tracking=s->quiet_samples>=s->quiet_hold;
    if(tracking!=s->tracking){
     gg_denoiser_render_span(s,converted+begin,scratch+begin,output+begin,i-begin);
     begin=i;s->tracking=tracking;gg_denoiser_load(s);
    }
   }
   converted[i]=value;output[i]=delayed;
   if(check_profile){
    /* A completed capture becomes audible on the same first subsequent
     * sample as the single-sample API, including the library's profile flag. */
    gg_denoiser_render_span(s,converted+begin,scratch+begin,output+begin,i+1-begin);
    if(specbleach_denoiser_has_any_profile(s->engine)){
     s->has_profile=1;gg_denoiser_load(s);
     if(s->reduction_db>0)output[i]=scratch[i];
    }
    begin=i+1;check_profile=0;
   }
   if(s->learn_remaining){
    s->learning_energy+=sample*sample;
    if(--s->learn_remaining==0){
     gg_denoiser_render_span(s,converted+begin,scratch+begin,output+begin,i+1-begin);
     begin=i+1;s->noise_power=s->learning_energy/(2*s->rate);
     s->quiet_threshold=fmax(s->noise_power*4,1e-14);
     gg_denoiser_load(s);check_profile=1;
    }
   }
  }
  gg_denoiser_render_span(s,converted+begin,scratch+begin,output+begin,n-begin);
  input+=n;output+=n;count-=n;
 }
}
static inline void gg_denoiser_clear_stream(GGDenoiser *s) {
 if(!s)return;
 int interrupted=s->learn_remaining>0;
 s->learn_remaining=0;s->tracking=0;s->quiet_samples=0;s->input_power=0;
 s->parameters.learn_noise=SPECBLEACH_LEARN_OFF;
 s->parameters.adaptive_noise=false;
 (void)specbleach_denoiser_load_parameters(s->engine,&s->parameters,sizeof(s->parameters));
 /* Flush input and overlap-add audio, retaining the learned spectrum. This
  * uses the existing processor and stack storage, not allocating reset(). */
 const float zero[GG_DENOISER_FRAME]={0};float discard[GG_DENOISER_FRAME];
 for(int i=0;i<2;i++)(void)specbleach_denoiser_process(s->engine,GG_DENOISER_FRAME,zero,discard);
 /* Switching away during capture cancels it. Finalizing the STFT above must
  * not accidentally turn a partial capture into an accepted noise profile. */
 if(interrupted){specbleach_denoiser_reset_noise_profile(s->engine);s->noise_power=0;s->learning_energy=0;s->quiet_threshold=1e-14;}
 s->has_profile=specbleach_denoiser_has_any_profile(s->engine);
 memset(s->delayed,0,sizeof(s->delayed));s->cursor=0;gg_denoiser_load(s);
}
