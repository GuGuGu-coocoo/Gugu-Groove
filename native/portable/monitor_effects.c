#include "monitor_effects.h"
#include "monitor_reverb.h"
#include "monitor_cabinet.h"
#include "monitor_chiptune.h"
#include "monitor_denoiser.h"
#include "../third_party/cjson/cJSON.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define NODES 15
#define PARAMS 8
#define FILTERS 6
#define OVERSAMPLE 4
#define PI 3.14159265358979323846

typedef enum { GATE, VOLUME, COMPRESSOR, OVERDRIVE, DISTORTION, FUZZ, DELAY, REVERB, CHORUS, AMP, EQ, CHIPTUNE, DENOISE, TYPES } Kind;
typedef struct { const char *name; double value, min, max; } Param;
typedef struct { const char *name; Param p[PARAMS]; } Definition;
static const Definition definitions[TYPES] = {
 {"gate", {{"threshold_db",-55,-80,-6},{"attack_ms",2,.1,30},{"release_ms",120,20,500}}},
 {"volume", {{"gain_db",0,-24,12}}},
 {"compressor", {{"threshold_db",-18,-48,0},{"ratio",4,1,10},{"attack_ms",10,1,50},{"release_ms",120,20,500},{"makeup_db",0,0,18}}},
 {"overdrive", {{"drive",.35,0,1},{"tone",.5,0,1},{"level_db",-6,-24,6}}},
 {"distortion", {{"drive",.45,0,1},{"tone",.5,0,1},{"level_db",-9,-24,6}}},
 {"fuzz", {{"drive",.5,0,1},{"tone",.5,0,1},{"level_db",-12,-24,6}}},
 {"delay", {{"time_ms",250,30,1000},{"feedback",.25,0,.85},{"mix",.2,0,1}}},
 {"reverb", {{"room",.5,0,1},{"damp",.5,0,1},{"mix",.15,0,1}}},
 {"chorus", {{"rate_hz",1.2,.1,5},{"depth_ms",4,0,10},{"mix",.3,0,1}}},
 {"amp", {{"gain_db",12,0,36},{"bass_db",0,-12,12},{"mid_db",0,-12,12},{"treble_db",0,-12,12},{"master_db",-6,-24,6},{"cabinet",1,0,2}}},
 {"eq", {{"low_db",0,-18,18},{"mid_db",0,-18,18},{"high_db",0,-18,18},{"mid_hz",1000,200,4000},{"highpass_hz",20,20,1000},{"lowpass_hz",18000,2000,20000}}},
 {"chiptune", {{"waveform",0,0,2},{"octave",0,-1,1},{"mix",1,0,1},{"level_db",-6,-24,6}}},
 {"denoise", {{"reduction_db",18,0,36},{"sensitivity_db",0,-12,12},{"protection",.75,0,1},{"adaptive",0,0,1}}}
};
typedef struct { double b0,b1,b2,a1,a2; } Coeff;
typedef struct { Coeff c,target; double z1,z2; int moving; } Filter;
typedef struct { Filter up[3],down[3]; } Oversampler;
typedef struct {
 char id[65]; Kind kind; int enabled, moving;
 double raw[PARAMS], p[PARAMS], target[PARAMS];
 double wet, env, gain, tone, previous, phase, dc_x, dc_y, cabinet_wet;
 double shape_input_drive, shape_drive, shape_normalization; int shape_ready;
 Filter filters[FILTERS];
 Oversampler oversampler;
 float *delay; size_t capacity, cursor;
 GGReverb *reverb;
 GGCabinet *cabinet;
 GGChiptune *chip;
 GGDenoiser *denoiser;
 uint32_t learn_serial;
} Node;
struct GGEffects { Node *nodes[NODES]; int count, bypass; double rate, smoothing; };
static double clamp(double x,double a,double b) { return x<a?a:(x>b?b:x); }
static double db(double x) { return pow(10.0,x*.05); }
static double pole(double ms,double rate) { return exp(-1.0/(ms*.001*rate)); }
static Coeff filter(int kind,double hz,double gain,double q,double rate) {
 hz=clamp(hz,10,rate*.45);
 double w=2*PI*hz/rate,c=cos(w),s=sin(w),alpha=s/(2*q),a=pow(10,gain/40),root=sqrt(a);
 double b0,b1,b2,a0,a1,a2;
 if(kind==0) { b0=(1-c)*.5;b1=1-c;b2=b0;a0=1+alpha;a1=-2*c;a2=1-alpha; }
 else if(kind==1) { b0=(1+c)*.5;b1=-(1+c);b2=b0;a0=1+alpha;a1=-2*c;a2=1-alpha; }
 else if(kind==2) { b0=1+alpha*a;b1=-2*c;b2=1-alpha*a;a0=1+alpha/a;a1=-2*c;a2=1-alpha/a; }
 else if(kind==3) { b0=a*((a+1)-(a-1)*c+2*root*alpha);b1=2*a*((a-1)-(a+1)*c);b2=a*((a+1)-(a-1)*c-2*root*alpha);a0=(a+1)+(a-1)*c+2*root*alpha;a1=-2*((a-1)+(a+1)*c);a2=(a+1)+(a-1)*c-2*root*alpha; }
 else { b0=a*((a+1)+(a-1)*c+2*root*alpha);b1=-2*a*((a-1)+(a+1)*c);b2=a*((a+1)+(a-1)*c-2*root*alpha);a0=(a+1)-(a-1)*c+2*root*alpha;a1=2*((a-1)-(a+1)*c);a2=(a+1)-(a-1)*c-2*root*alpha; }
 return (Coeff){b0/a0,b1/a0,b2/a0,a1/a0,a2/a0};
}
static double filter_tick(Filter *f,double x) {
 double y=f->c.b0*x+f->z1;
 f->z1=f->c.b1*x-f->c.a1*y+f->z2;f->z2=f->c.b2*x-f->c.a2*y;
 return y;
}
static double filtered(Filter *f,double x,double smoothing) {
 if(f->moving) {
  Coeff previous=f->c;
  f->c.b0+=smoothing*(f->target.b0-f->c.b0);
  f->c.b1+=smoothing*(f->target.b1-f->c.b1);
  f->c.b2+=smoothing*(f->target.b2-f->c.b2);
  f->c.a1+=smoothing*(f->target.a1-f->c.a1);
  f->c.a2+=smoothing*(f->target.a2-f->c.a2);
  /* Stop only when the original double operations themselves stop changing;
   * do not snap to the target or shorten a player's automation ramp. */
  f->moving=memcmp(&previous,&f->c,sizeof(previous))!=0;
 }
 return filter_tick(f,x);
}
static void configure_node(Node *n,double rate,int immediate) {
 memcpy(n->target,n->raw,sizeof(n->raw));
 double *p=n->target;
 if(n->kind==GATE) {p[0]=db(p[0]);p[1]=pole(p[1],rate);p[2]=pole(p[2],rate);}
 if(n->kind==VOLUME) p[0]=db(p[0]);
 if(n->kind==COMPRESSOR) {p[2]=pole(p[2],rate);p[3]=pole(p[3],rate);p[4]=db(p[4]);p[5]=pole(5,rate);}
 if(n->kind>=OVERDRIVE && n->kind<=FUZZ) {
  p[2]=db(p[2]);
  n->filters[0].target=filter(1,n->kind==OVERDRIVE?110:(n->kind==DISTORTION?80:40),0,.707,rate);
  n->filters[1].target=filter(0,n->kind==FUZZ?4200:6000,0,.707,rate);
  n->filters[2].target=filter(0,900+8000*p[1]*p[1],0,.707,rate);
  n->filters[3].target=filter(1,18,0,.707,rate);
 }
 if(n->kind==DELAY) {
  p[0]=p[0]*rate*.001;
  n->filters[0].target=filter(0,5500,0,.707,rate);
  n->filters[1].target=filter(1,100,0,.707,rate);
 }
 if(n->kind==CHORUS) {
  p[0]=p[0]*2*PI/rate;p[1]=p[1]*rate*.001;
  n->filters[0].target=filter(0,7000,0,.707,rate);
  n->filters[1].target=filter(1,90,0,.707,rate);
 }
 if(n->kind==CHIPTUNE) {p[1]=p[1]<0?.5:(p[1]>0?2:1);p[3]=db(p[3]);}
 if(n->kind==AMP) {
  p[0]=db(p[0]);p[4]=db(p[4]);p[6]=exp(-2*PI*18/rate);
  n->filters[0].target=filter(1,35,0,.707,rate);
  n->filters[1].target=filter(3,180,p[1],.707,rate);
  n->filters[2].target=filter(2,850,p[2],.8,rate);
  n->filters[3].target=filter(4,3000,p[3],.707,rate);
 }
 if(n->kind==EQ) {
  n->filters[0].target=filter(1,p[4],0,.707,rate);
  n->filters[1].target=filter(3,180,p[0],.707,rate);
  n->filters[2].target=filter(2,p[3],p[1],.8,rate);
  n->filters[3].target=filter(4,4000,p[2],.707,rate);
  n->filters[4].target=filter(0,p[5],0,.707,rate);
 }
 if(n->kind==DENOISE)gg_denoiser_configure(n->denoiser,n->raw[0],n->raw[1],n->raw[2],n->raw[3]>=.5,n->learn_serial);
 if(immediate) {memcpy(n->p,n->target,sizeof(n->p));for(int i=0;i<FILTERS;i++)n->filters[i].c=n->filters[i].target;}
 n->moving=memcmp(n->p,n->target,sizeof(n->p))!=0;
 for(int i=0;i<FILTERS;i++)n->filters[i].moving=memcmp(&n->filters[i].c,&n->filters[i].target,sizeof(Coeff))!=0;
}
static int prepare_node(Node *n,double rate,int chain_bypassed) {
 size_t needed=(n->kind==DELAY || n->kind==CHORUS)?(size_t)ceil(rate*1.05)+2:0;
 if(needed!=n->capacity) {
  float *data=needed?calloc(needed,sizeof(float)):NULL;
  if(needed && !data)return 0;
  free(n->delay);n->delay=data;n->capacity=needed;
 }
 if(n->kind==REVERB){
  if(!n->reverb)n->reverb=gg_reverb_create(rate);
  else if(!gg_reverb_prepare(n->reverb,rate))return 0;
  if(!n->reverb)return 0;
 }
 /* A new 8-bit pedal in bypass has no audio history. Prepare both windows
  * on the control thread when the pedal and its chain first become active. */
 if(n->kind==CHIPTUNE&&(n->chip||(n->enabled&&!chain_bypassed))){
  if(!n->chip)n->chip=gg_chiptune_create(rate);
  else if(!gg_chiptune_prepare(n->chip,rate))return 0;
  if(!n->chip)return 0;
 }
 if(n->kind==DENOISE){
  if(n->denoiser&&n->denoiser->rate!=(uint32_t)rate){gg_denoiser_destroy(n->denoiser);n->denoiser=NULL;}
  if(!n->denoiser){
   n->denoiser=gg_denoiser_create(rate);
   /* A rebuilt monitor must not replay a previous capture request. Only a
    * subsequent new serial on an existing node is an instruction to learn. */
   if(n->denoiser)n->denoiser->learn_serial=n->learn_serial;
  }
  if(!n->denoiser)return 0;
 }
 if(n->kind==AMP){
  if(!n->cabinet)n->cabinet=calloc(1,sizeof(*n->cabinet));
  if(!n->cabinet)return 0;
  gg_cabinet_prepare(n->cabinet,rate);
 }
 if((n->kind>=OVERDRIVE&&n->kind<=FUZZ)||n->kind==AMP){
  /* Original sixth-order Butterworth reconstruction/decimation stages. The
   * nonlinear stage runs at4x; no lookahead or output block is introduced.
   * Only the small causal IIR group delay is added to these wet sounds. */
  const double q[]={.5176380902050415,.7071067811865476,1.9318516525781366};
  for(int i=0;i<3;i++){
   n->oversampler.up[i].c=filter(0,fmin(rate*.43,18000),0,q[i],rate*OVERSAMPLE);
   n->oversampler.down[i].c=filter(0,fmin(rate*.38,14000),0,q[i],rate*OVERSAMPLE);
  }
 }
 configure_node(n,rate,1);return 1;
}
GGEffects *gg_effects_create(void) { GGEffects *c=calloc(1,sizeof(*c));if(c){c->rate=44100;c->smoothing=1-exp(-1/(.005*c->rate));}return c; }
static void destroy_node(Node *n) {if(n){free(n->delay);gg_reverb_destroy(n->reverb);gg_chiptune_destroy(n->chip);gg_denoiser_destroy(n->denoiser);free(n->cabinet);free(n);}}
void gg_effects_destroy(GGEffects *c) {if(!c)return;for(int i=0;i<c->count;i++)destroy_node(c->nodes[i]);free(c);}
static void reset_node(Node *n,double rate,int fade) {
 n->cursor=0;n->env=n->tone=n->previous=n->phase=n->dc_x=n->dc_y=0;n->gain=1;
 n->wet=fade?0:(n->enabled?1:0);n->cabinet_wet=n->raw[5]>=.5?1:0;
 gg_chiptune_reset(n->chip);
 gg_denoiser_clear_stream(n->denoiser);
 if(n->delay)memset(n->delay,0,n->capacity*sizeof(float));
 gg_reverb_reset(n->reverb);
 if(n->cabinet)gg_cabinet_reset(n->cabinet);
 for(int j=0;j<FILTERS;j++)n->filters[j].z1=n->filters[j].z2=0;
 for(int j=0;j<3;j++){
  n->oversampler.up[j].z1=n->oversampler.up[j].z2=0;
  n->oversampler.down[j].z1=n->oversampler.down[j].z2=0;
 }
 configure_node(n,rate,1);
}
void gg_effects_reset(GGEffects *c) {
 if(c)for(int i=0;i<c->count;i++)reset_node(c->nodes[i],c->rate,0);
}
int gg_effects_prepare(GGEffects *c,double rate) {
 if(!c || !isfinite(rate) || rate<8000 || rate>192000)return 0;
 if(rate==c->rate){gg_effects_reset(c);return 1;}
 for(int i=0;i<c->count;i++)if(!prepare_node(c->nodes[i],rate,c->bypass))return 0;
 c->rate=rate;c->smoothing=1-exp(-1/(.005*rate));gg_effects_reset(c);return 1;
}
static int failure(char *error,size_t capacity,const char *text) {if(error&&capacity)snprintf(error,capacity,"%s",text);return 0;}
static int configure_json(GGEffects *c,const char *json,char *error,size_t capacity,int fresh) {
 if(!c)return failure(error,capacity,"Effects engine unavailable.");
 cJSON *root=cJSON_Parse(json),*nodes=cJSON_GetObjectItemCaseSensitive(root,"nodes"),*bypass=cJSON_GetObjectItemCaseSensitive(root,"bypass");
 if(!cJSON_IsObject(root)||!cJSON_IsArray(nodes)||cJSON_GetArraySize(nodes)>NODES||!cJSON_IsBool(bypass)){cJSON_Delete(root);return failure(error,capacity,"Invalid effects chain.");}
 Node specs[NODES]={0};int count=cJSON_GetArraySize(nodes);
 for(int i=0;i<count;i++) {
  cJSON *item=cJSON_GetArrayItem(nodes,i),*id=cJSON_GetObjectItemCaseSensitive(item,"id"),*type=cJSON_GetObjectItemCaseSensitive(item,"type"),*enabled=cJSON_GetObjectItemCaseSensitive(item,"enabled"),*params=cJSON_GetObjectItemCaseSensitive(item,"params");
  if(!cJSON_IsString(id)||!id->valuestring[0]||strlen(id->valuestring)>64||!cJSON_IsString(type)||!cJSON_IsBool(enabled)||!cJSON_IsObject(params)) {cJSON_Delete(root);return failure(error,capacity,"Invalid effect node.");}
  Node *n=&specs[i];strcpy(n->id,id->valuestring);n->enabled=cJSON_IsTrue(enabled);n->kind=TYPES;
  for(int k=0;k<TYPES;k++)if(!strcmp(type->valuestring,definitions[k].name))n->kind=(Kind)k;
  for(int j=0;j<i;j++)if(!strcmp(n->id,specs[j].id))n->kind=TYPES;
  if(n->kind==TYPES){cJSON_Delete(root);return failure(error,capacity,"Unknown effect or duplicate node ID.");}
  cJSON *serial=cJSON_GetObjectItemCaseSensitive(item,"learn_serial");
  if(serial&&(!cJSON_IsNumber(serial)||!isfinite(serial->valuedouble)||serial->valuedouble<0||serial->valuedouble>2147483647||serial->valuedouble!=floor(serial->valuedouble))){cJSON_Delete(root);return failure(error,capacity,"Invalid noise learning serial.");}
  n->learn_serial=serial?(uint32_t)serial->valuedouble:0;
  for(int p=0;p<PARAMS&&definitions[n->kind].p[p].name;p++) {
   Param def=definitions[n->kind].p[p];cJSON *value=cJSON_GetObjectItemCaseSensitive(params,def.name);
   if(value&&(!cJSON_IsNumber(value)||!isfinite(value->valuedouble)||value->valuedouble<def.min||value->valuedouble>def.max)){cJSON_Delete(root);return failure(error,capacity,"Effect parameter is outside its range.");}
   if(n->kind==CHIPTUNE && p<2 && value && value->valuedouble!=round(value->valuedouble)){cJSON_Delete(root);return failure(error,capacity,"Chiptune waveform and octave must be whole-number choices.");}
   if(n->kind==DENOISE && p==3 && value && value->valuedouble!=floor(value->valuedouble)){cJSON_Delete(root);return failure(error,capacity,"Adaptive noise tracking must be off or on.");}
   n->raw[p]=value?value->valuedouble:def.value;
  }
 }
 int chain_bypassed=cJSON_IsTrue(bypass);
 Node *next[NODES]={0};int reused[NODES]={0},borrowed[NODES]={0};
 GGDenoiser *replacement[NODES]={0};
 for(int i=0;i<count;i++) {
  for(int j=0;j<c->count;j++) {
   Node *old=c->nodes[j];
   if(strcmp(specs[i].id,old->id)||specs[i].kind!=old->kind)continue;
   /* First enable of an unprepared pedal follows new-node allocation, so a
    * failed request can leave the old, accepted dry chain intact. */
   if(old->kind==CHIPTUNE&&specs[i].enabled&&!chain_bypassed&&!old->chip)break;
   next[i]=old;reused[j]=1;borrowed[i]=1;break;
  }
  if(!next[i]) {next[i]=calloc(1,sizeof(Node));if(next[i]){*next[i]=specs[i];next[i]->gain=1;next[i]->wet=0;if(!prepare_node(next[i],c->rate,chain_bypassed)){destroy_node(next[i]);next[i]=NULL;}}
   if(!next[i]){for(int k=0;k<i;k++){int old=0;for(int j=0;j<c->count;j++)if(next[k]==c->nodes[j])old=1;if(!old)destroy_node(next[k]);}cJSON_Delete(root);return failure(error,capacity,"Unable to allocate effect memory.");}}
 }
 /* A control-only recycled chain must be indistinguishable from fresh
  * preparation. Allocate replacement spectral instances before touching any
  * cached state, so a failed request can restore the accepted pending chain. */
 if(fresh)for(int i=0;i<count;i++)if(borrowed[i]&&next[i]->kind==DENOISE) {
  replacement[i]=gg_denoiser_create(c->rate);
  if(!replacement[i]) {
   for(int k=0;k<count;k++){if(!borrowed[k])destroy_node(next[k]);gg_denoiser_destroy(replacement[k]);}
   cJSON_Delete(root);return failure(error,capacity,"Unable to allocate effect memory.");
  }
  replacement[i]->learn_serial=specs[i].learn_serial;
 }
 for(int j=0;j<c->count;j++)if(!reused[j])destroy_node(c->nodes[j]);
 if(fresh)for(int i=0;i<count;i++)if(borrowed[i]) {
  Node *n=next[i];
  memcpy(n->raw,specs[i].raw,sizeof(n->raw));n->enabled=specs[i].enabled;n->learn_serial=specs[i].learn_serial;
  if(replacement[i]){gg_denoiser_destroy(n->denoiser);n->denoiser=replacement[i];}
  n->cursor=0;n->wet=n->env=n->tone=n->previous=n->phase=n->dc_x=n->dc_y=n->cabinet_wet=0;n->gain=1;
  memset(n->filters,0,sizeof(n->filters));
  for(int j=0;j<3;j++){
   n->oversampler.up[j].z1=n->oversampler.up[j].z2=0;
   n->oversampler.down[j].z1=n->oversampler.down[j].z2=0;
  }
  if(n->delay)memset(n->delay,0,n->capacity*sizeof(float));
  /* Same-rate storage and reconstruction coefficients already match a fresh
   * prepared node. Only audio state is cleared; no allocation can fail after
   * this point and the chip's read-only Gram caches remain warm. */
  gg_reverb_reset(n->reverb);gg_chiptune_reset(n->chip);
  if(n->cabinet)gg_cabinet_reset(n->cabinet);
  configure_node(n,c->rate,1);
 }
 /* Clear old audio before applying new commands, so an explicit capture in
  * this same configuration is not immediately cancelled by the reset. */
 if((fresh?0:c->bypass)!=chain_bypassed)for(int i=0;i<count;i++)reset_node(next[i],c->rate,0);
 for(int i=0;i<count;i++){
  int reenabled=!next[i]->enabled&&specs[i].enabled;
  memcpy(next[i]->raw,specs[i].raw,sizeof(specs[i].raw));next[i]->enabled=specs[i].enabled;
  if(reenabled)reset_node(next[i],c->rate,1);
  next[i]->learn_serial=specs[i].learn_serial;configure_node(next[i],c->rate,0);
  c->nodes[i]=next[i];
 }
 c->count=count;
 c->bypass=chain_bypassed;cJSON_Delete(root);if(error&&capacity)error[0]=0;return 1;
}
int gg_effects_configure_json(GGEffects *c,const char *json,char *error,size_t capacity) {
 return configure_json(c,json,error,capacity,0);
}
int gg_effects_configure_prepared_json(GGEffects *c,const char *json,char *error,size_t capacity) {
 return configure_json(c,json,error,capacity,1);
}
void gg_effects_adopt_state(GGEffects *previous,GGEffects *prepared) {
 int bypass_changed=previous->bypass!=prepared->bypass;
 if(bypass_changed)gg_effects_reset(prepared);
 for(int i=0;i<prepared->count;i++)for(int j=0;j<previous->count;j++) {
  Node *next=prepared->nodes[i],*live=previous->nodes[j];
  if(strcmp(next->id,live->id)||next->kind!=live->kind)continue;
  /* Other effects retain their existing reset-on-whole-chain-bypass rule.
   * Denoising must retain its captured spectrum across that same action. */
  if(bypass_changed&&live->kind!=DENOISE)continue;
  if(live->kind==CHIPTUNE&&!live->chip&&next->enabled)continue;
  int reenabled=!live->enabled&&next->enabled;
  memcpy(live->raw,next->raw,sizeof(live->raw));live->enabled=next->enabled;
  if(reenabled||bypass_changed)reset_node(live,prepared->rate,1);
  live->learn_serial=next->learn_serial;configure_node(live,prepared->rate,0);
  prepared->nodes[i]=live;previous->nodes[j]=next;
  break;
 }
}
int gg_effects_denoiser_status(const GGEffects *c,const char *id,GGDenoiserStatus *out) {
 if(!c||!id||!out)return 0;
 for(int i=0;i<c->count;i++)if(c->nodes[i]->kind==DENOISE&&!strcmp(c->nodes[i]->id,id)){
  const GGDenoiser *s=c->nodes[i]->denoiser;if(!s)return 0;
  *out=(GGDenoiserStatus){s->learn_serial,s->latency,s->learn_remaining,s->has_profile,s->tracking};return 1;
 }
 return 0;
}
static double tap(Node *n,double distance) {
 double pos=n->cursor-clamp(distance,1,n->capacity-2);while(pos<0)pos+=n->capacity;
 size_t a=(size_t)pos,b=(a+1)%n->capacity;return n->delay[a]+(n->delay[b]-n->delay[a])*(pos-a);
}
static double chorus_tap(Node *n,double distance) {
 double pos=n->cursor-clamp(distance,2,n->capacity-3);while(pos<0)pos+=n->capacity;
 size_t i=(size_t)pos;double u=pos-i;
 double a=n->delay[(i+n->capacity-1)%n->capacity],b=n->delay[i];
 double c=n->delay[(i+1)%n->capacity],d=n->delay[(i+2)%n->capacity];
 /* Four-point cubic interpolation reduces modulation's high-band dulling
  * and interpolation images compared with the former linear read head. */
 return b+.5*u*(c-a+u*(2*a-5*b+4*c-d+u*(3*(b-c)+d-a)));
}
static double shaped(Kind kind,double x,double drive,double normalization) {
 if(kind==AMP)return tanh(x*drive+.06)-tanh(.06);
 if(kind==OVERDRIVE)return tanh(x*drive)/normalization;
 if(kind==DISTORTION){double v=clamp(x*drive,-1,1);return .95*(1.5*v-.5*v*v*v);}
 /* Fuzz keeps asymmetric transistor-like saturation, without a discontinuous
  * dead zone chopping weak decays. DC rejection follows the nonlinear stage. */
 double v=x*drive;
 return v>0?1-exp(-v*2):-.78*(1-exp(v*3));
}
static double oversampled_shape(Node *n,double input,double drive) {
 /* All four reconstruction phases share the same smoothed drive. Once
  * that value stops moving, reuse this pure shaping configuration as well. */
 if(!n->shape_ready||n->shape_input_drive!=drive) {
  n->shape_input_drive=drive;n->shape_normalization=1;
  if(n->kind==OVERDRIVE){drive=1+22*drive*drive;n->shape_normalization=tanh(drive);}
  else if(n->kind==DISTORTION)drive=2+60*drive*drive;
  else if(n->kind==FUZZ)drive=8+110*drive*drive;
  n->shape_drive=drive;n->shape_ready=1;
 }
 drive=n->shape_drive;double normalization=n->shape_normalization;
 double output=0;
 for(int k=0;k<OVERSAMPLE;k++){
  double up=k==0?input*OVERSAMPLE:0;
  for(int j=0;j<3;j++)up=filter_tick(&n->oversampler.up[j],up);
  double down=shaped(n->kind,up,drive,normalization);
  for(int j=0;j<3;j++)down=filter_tick(&n->oversampler.down[j],down);
  output=down;
 }
 return output;
}
static inline __attribute__((always_inline)) double sample(Node *n,double x,double rate,double smoothing) {
 if(n->moving) {
  double previous[PARAMS];memcpy(previous,n->p,sizeof(previous));
  for(int i=0;i<PARAMS;i++)n->p[i]+=smoothing*(n->target[i]-n->p[i]);
  n->moving=memcmp(previous,n->p,sizeof(previous))!=0;
 }
 double *p=n->p,y=x;
 switch(n->kind){
  case GATE:{double a=fabs(x)>n->env?p[1]:p[2];n->env=a*n->env+(1-a)*fabs(x);double target=n->env>p[0]?1:0;double g=target>n->gain?p[1]:p[2];n->gain=g*n->gain+(1-g)*target;y=x*n->gain;break;}
  case VOLUME:y=x*p[0];break;
  case COMPRESSOR:{
   /* Giannoulis/Massberg/Reiss: causal IIR RMS level and6dB soft knee.
    * The gain reduction is smoothed in dB, without an analysis/lookahead buffer. */
   n->env=p[5]*n->env+(1-p[5])*x*x;
   double above=10*log10(fmax(n->env,1e-20))-p[0],slope=1/p[1]-1,target=0;
   if(above>3)target=slope*above;
   else if(above>-3)target=slope*(above+3)*(above+3)/12;
   double a=target<n->tone?p[2]:p[3];n->tone=a*n->tone+(1-a)*target;
   y=x*db(n->tone)*p[4];break;
  }
  case OVERDRIVE:case DISTORTION:case FUZZ:{
   double voiced=filtered(&n->filters[0],x,smoothing);
   voiced=filtered(&n->filters[1],voiced,smoothing);
   y=oversampled_shape(n,voiced,p[0]);
   y=filtered(&n->filters[2],y,smoothing);
   y=filtered(&n->filters[3],y,smoothing)*p[2];break;
  }
  case DELAY:{
   double echo=tap(n,p[0]);
   /* Keep the first repeat/time exact; each feedback pass loses excess low
    * rumble and treble instead of recirculating an indefinitely brittle copy. */
   double feedback=filtered(&n->filters[0],echo,smoothing);
   feedback=filtered(&n->filters[1],feedback,smoothing);
   n->delay[n->cursor]=(float)clamp(x+feedback*p[1],-4,4);n->cursor=(n->cursor+1)%n->capacity;
   y=x*(1-p[2])+echo*p[2];break;
  }
  case CHORUS:{
   double echo=chorus_tap(n,rate*.012+p[1]*(1+sin(n->phase))*.5);
   echo=filtered(&n->filters[0],echo,smoothing);echo=filtered(&n->filters[1],echo,smoothing);
   n->delay[n->cursor]=(float)x;n->cursor=(n->cursor+1)%n->capacity;
   n->phase+=p[0];if(n->phase>2*PI)n->phase-=2*PI;
   y=x*(1-p[2])+echo*p[2];break;
  }
  /* Freeverb's original wet control includes a3x scale. Keep that calibration
   * here (outside the wet-only network), while mix0 remains exact dry. */
  case REVERB:y=x*(1-p[2])+gg_reverb_process(n->reverb,x,p[0],p[1])*3*p[2];break;
  case AMP:{
   y=filtered(&n->filters[0],x,smoothing);y=oversampled_shape(n,y,p[0]);
   double dc=y-n->dc_x+p[6]*n->dc_y;n->dc_x=y;n->dc_y=dc;y=dc;
   for(int i=1;i<4;i++)y=filtered(&n->filters[i],y,smoothing);
   double cabinet=gg_cabinet_process(n->cabinet,y,clamp(p[5]-1,0,1));
   n->cabinet_wet+=smoothing*((n->raw[5]>=.5?1:0)-n->cabinet_wet);
   y+=(cabinet-y)*n->cabinet_wet;y*=p[4];break;
  }
  case EQ:for(int i=0;i<5;i++)y=filtered(&n->filters[i],y,smoothing);break;
  case DENOISE:
   /* Spectral output is already latency-aligned. A dry/wet bypass fade would
    * comb the undelayed input against it; bypass is exact original PCM. */
   n->wet=n->enabled?1:0;return n->enabled?gg_denoiser_process(n->denoiser,x):x;
  case CHIPTUNE:y=x*(1-p[2])+gg_chiptune_process(n->chip,x,p[0],p[1])*p[3]*p[2];break;
  default:break;
 }
 n->wet+=smoothing*((n->enabled?1:0)-n->wet);
 return x+(y-x)*n->wet;
}
void gg_effects_process(GGEffects *c,const float *input,float *output,size_t count) {
 if(!c || !input || !output)return;
 int active=0;for(int i=0;i<c->count;i++)if(c->nodes[i]->enabled||c->nodes[i]->wet>.00001)active=1;
 if(c->bypass||!active){memmove(output,input,count*sizeof(float));return;}
 /* A bounded working span is processed immediately, never accumulated.
  * Node-local histories are independent, so visiting each node over this
  * double buffer preserves the per-sample chain's numerical precision. */
 for(size_t offset=0;offset<count;offset+=128){
  size_t frames=count-offset<128?count-offset:128;
  double values[128];
  for(size_t k=0;k<frames;k++)values[k]=isfinite(input[offset+k])?input[offset+k]:0;
  for(int i=0;i<c->count;i++) {
   Node *n=c->nodes[i];
   if(n->kind==DENOISE) {
    n->wet=n->enabled?1:0;
    if(n->enabled)gg_denoiser_process_block(n->denoiser,values,values,frames);
   } else if(n->enabled) {
    for(size_t k=0;k<frames;k++)values[k]=sample(n,values[k],c->rate,c->smoothing);
   } else if(n->wet>.00001) {
    for(size_t k=0;k<frames&&n->wet>.00001;k++)values[k]=sample(n,values[k],c->rate,c->smoothing);
   }
  }
  for(size_t k=0;k<frames;k++)output[offset+k]=(float)(isfinite(values[k])?clamp(values[k],-1,1):0);
 }
}
