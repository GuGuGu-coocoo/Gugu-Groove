// Per-lane pitch evidence. All clocks count real input samples.
#pragma once
#include "../portable/causal_pitch_tracker.h"
#ifdef __cplusplus
extern "C" {
#endif
typedef struct {
    uint64_t view[5], held, starts, absent, support, forecast, renewed, extra;
    int edge, owner[51], age[51], pairs[15], pair_count, offset;
    bool measured, blocked, previous_blocked, have_view;
} IntegratedFrame;
const IntegratedFrame *integrated_frame(const CausalPitchTracker *tracker);
typedef void (*IntegratedCallback)(void *ctx, const IntegratedFrame *view, int epoch,
                            double sample, double available, double decision, double rate);
#ifdef __cplusplus
}
namespace experts {
struct Companion;
struct Prediction {float edge,midi,held,attack,age;};
Companion *create(int rate);
void destroy(Companion *stream);
void reset(Companion *stream,int rate);
int update(Companion *stream,int rate,int edge,const float *x,Prediction *out);
}
extern "C" {
size_t gg52_state_size(void);
void gg52_reset(void*);
int gg52_step(void*,const void*,const float*,float,int,float*);
}
#endif
