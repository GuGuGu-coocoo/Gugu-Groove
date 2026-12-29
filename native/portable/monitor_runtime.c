#include "monitor_runtime.h"
#include "monitor_effects.h"
#include <math.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#ifdef _WIN32
#include <windows.h>
#include <avrt.h>
#else
#include <pthread.h>
#include <mach/mach.h>
#include <mach/mach_time.h>
#include <mach/thread_policy.h>
#endif

enum { RING = 65536, BLOCK = 256 };
enum { CLOCK_POINTS = 128 };
/* Device-rate validation in create/set_output_rate bounds the largest
 * downsampling ratio at 24. This worker-owned FIR adds no queue or callback
 * work. Its linear-phase delay is separate from scheduling/device delay. */
enum {
    MONITOR_MIN_RATE = 8000,
    MONITOR_MAX_RATE = 192000,
    LOWPASS_HALF_TAPS_PER_RATIO = 32,
    LOWPASS_MAX_HALF_TAPS = LOWPASS_HALF_TAPS_PER_RATIO * MONITOR_MAX_RATE / MONITOR_MIN_RATE,
    LOWPASS_MAX_TAPS = 2 * LOWPASS_MAX_HALF_TAPS + 1
};
typedef struct {
    double weights[LOWPASS_MAX_TAPS];
    float samples[LOWPASS_MAX_TAPS];
    uint32_t taps;
    uint32_t next;
} MonitorLowpass;

static void lowpass_prepare(MonitorLowpass *filter, double input_rate, double output_rate) {
    filter->taps = 0;
    filter->next = 0;
    /* Preserve common 48 -> 44.1 kHz routing exactly: its first fold cannot
     * enter the 0..20 kHz reference band (44.1k - 48k/2 = 20.1 kHz).
     * Both finite rates have already passed the public API's 8..192 kHz check. */
    const double lowest_folded_frequency = output_rate - input_rate * .5;
    if (input_rate <= output_rate || lowest_folded_frequency >= 20000) {
        return;
    }
    const uint32_t half_taps = (uint32_t)ceil(LOWPASS_HALF_TAPS_PER_RATIO * input_rate / output_rate);
    filter->taps = 2 * half_taps + 1;
    const double pi = 3.14159265358979323846;
    const double cutoff = .45 * output_rate / input_rate;
    double weight_sum = 0;
    for (uint32_t i = 0; i < filter->taps; i++) {
        const double distance = (double)i - half_taps;
        const double sinc = distance == 0 ? 2 * cutoff : sin(2 * pi * cutoff * distance) / (pi * distance);
        const double window_phase = 2 * pi * i / (filter->taps - 1);
        const double window = .42 - .5 * cos(window_phase) + .08 * cos(2 * window_phase);
        filter->weights[i] = sinc * window;
        weight_sum += filter->weights[i];
    }
    for (uint32_t i = 0; i < filter->taps; i++) {
        filter->weights[i] /= weight_sum;
    }
}

static void lowpass_push(MonitorLowpass *filter, float value, int first) {
    if (!filter->taps) {
        return;
    }
    if (first) {
        for (uint32_t i = 0; i < filter->taps; i++) {
            filter->samples[i] = value;
        }
    }
    filter->samples[filter->next] = value;
    if (++filter->next == filter->taps) {
        filter->next = 0;
    }
}

static float lowpass_sample(const MonitorLowpass *filter) {
    double sum = 0;
    uint32_t tap = 0;
    /* Traverse two contiguous spans instead of taking a modulus per tap. */
    for (uint32_t i = filter->next; i < filter->taps; i++) {
        sum += filter->weights[tap++] * filter->samples[i];
    }
    for (uint32_t i = 0; i < filter->next; i++) {
        sum += filter->weights[tap++] * filter->samples[i];
    }
    return (float)sum;
}

/* Device-clocked streams can require fractional conversion even at equal
 * nominal rates. Prepare the fractional-delay phases on the control thread.
 * Limit lookahead to half a millisecond (rounded up) or 24 source frames. */
enum { SINC_HALF = 24, SINC_PHASES = 128, HISTORY_SIZE = 64 };
typedef struct {
    unsigned half;
    float weights[SINC_PHASES + 1][2 * SINC_HALF];
} MonitorInterpolator;

static void prepare_interpolator(MonitorInterpolator *kernel, double input_rate) {
    const double pi = 3.14159265358979323846;
    /* Size the Kaiser window by normalized transition width. The measured
     * 20 kHz passband takes 21 future frames at 44.1 kHz and 13 at 48 kHz. */
    const double passband = fmin(20000, .46 * input_rate);
    const double transition = 1 - 2 * passband / input_rate;
    const double half = 1 + ceil(1.85 / transition);
    kernel->half = (unsigned)fmin(half, fmin(SINC_HALF, ceil(input_rate * .0005)));
    for (unsigned p = 0; p <= SINC_PHASES; ++p) {
        double sum = 0;
        for (unsigned i = 0; i < 2 * kernel->half; ++i) {
            double x = (double)i + 1 - kernel->half - (double)p / SINC_PHASES;
            double sinc = x == 0 ? 1 : sin(pi * x) / (pi * x);
            /* Kaiser beta 6: I0(6 sqrt(1 - r^2)). I0(6) divides out
             * in the phase normalization. This runs only during creation. */
            double radius = x / kernel->half;
            double argument = 9 * (1 - radius * radius);
            double window = 1, term = 1;
            for (unsigned k = 1; term > 1e-12; ++k) {
                term *= argument / (k * k);
                window += term;
            }
            double weight = sinc * window;
            kernel->weights[p][i] = (float)weight;
            sum += weight;
        }
        for (unsigned i = 0; i < 2 * kernel->half; ++i)
            kernel->weights[p][i] = (float)(kernel->weights[p][i] / sum);
    }
}

static double interpolate_device(const MonitorInterpolator *kernel, const float *history,
                                 uint64_t center, double fraction) {
    if (fraction == 0)
        return history[center & (HISTORY_SIZE - 1)];
    double phase = fraction * SINC_PHASES;
    unsigned row = (unsigned)phase;
    const float *input = history + ((center + 1 - kernel->half) & (HISTORY_SIZE - 1));
    double lower = 0, upper = 0;
    for (unsigned i = 0; i < 2 * kernel->half; ++i) {
        lower += input[i] * kernel->weights[row][i];
        upper += input[i] * kernel->weights[row + 1][i];
    }
    return lower + (phase - row) * (upper - lower);
}

typedef struct {
    _Atomic uint64_t serial, generation, expected_epoch, published_epoch;
    _Atomic double first_frame, first_sample, first_callback;
    _Atomic uint64_t client_frames;
    _Atomic double frame, sample, callback, hint;
    _Atomic uint32_t flags, period;
    /* Only the corresponding device callback touches this writer state. */
    uint64_t writer_epoch, writer_generation;
    int initialized;
    GGMonitorClockObservation first, checkpoint;
} ClockMailbox;
typedef struct {
    double frame, sample, callback, hint;
    double first_frame, first_sample, first_callback;
    uint64_t serial, generation, epoch, client_frames;
    uint32_t flags, period;
} ClockSnapshot;
typedef struct { double frame, sample, callback; } ClockPoint;
typedef struct {
    ClockPoint points[CLOCK_POINTS];
    uint32_t count;
    uint64_t serial, generation, epoch;
    double first_callback, last_frame, last_sample, last_callback;
    double rate, delivery_rate, uncertainty, residual, delivery_residual;
    double min_transport, max_transport;
    int ready, initialized;
} ClockTracker;

static void publish_clock(ClockMailbox *box,const GGMonitorClockObservation *point,uint64_t client_frames) {
    GGMonitorClockObservation checked=*point;
    if(!isfinite(checked.sample_frame)||!isfinite(checked.sample_host_seconds)||!isfinite(checked.callback_host_seconds))
        checked.flags&=~GG_MONITOR_CLOCK_SAMPLE_TIME_VALID;
    point=&checked;
    uint64_t epoch=atomic_load_explicit(&box->expected_epoch,memory_order_acquire);
    if(!box->initialized||box->writer_epoch!=epoch||(point->flags&GG_MONITOR_CLOCK_DISCONTINUITY)) {
        box->initialized=1;box->writer_epoch=epoch;box->writer_generation++;
        box->first=*point;box->checkpoint=*point;
    } else if((point->flags&GG_MONITOR_CLOCK_SAMPLE_TIME_VALID)&&!(box->first.flags&GG_MONITOR_CLOCK_SAMPLE_TIME_VALID)) {
        box->first=*point;box->checkpoint=*point;
    } else if((point->flags&GG_MONITOR_CLOCK_SAMPLE_TIME_VALID)&&point->callback_host_seconds-box->checkpoint.callback_host_seconds>=1) {
        if(box->checkpoint.flags&GG_MONITOR_CLOCK_SAMPLE_TIME_VALID)box->first=box->checkpoint;
        box->checkpoint=*point;
    }
    atomic_fetch_add_explicit(&box->serial,1,memory_order_acq_rel);
    atomic_store_explicit(&box->published_epoch,epoch,memory_order_relaxed);
    atomic_store_explicit(&box->generation,box->writer_generation,memory_order_relaxed);
    atomic_store_explicit(&box->first_frame,box->first.sample_frame,memory_order_relaxed);
    atomic_store_explicit(&box->first_sample,box->first.sample_host_seconds,memory_order_relaxed);
    atomic_store_explicit(&box->first_callback,box->first.callback_host_seconds,memory_order_relaxed);
    atomic_store_explicit(&box->client_frames,client_frames,memory_order_relaxed);
    atomic_store_explicit(&box->frame,point->sample_frame,memory_order_relaxed);
    atomic_store_explicit(&box->sample,point->sample_host_seconds,memory_order_relaxed);
    atomic_store_explicit(&box->callback,point->callback_host_seconds,memory_order_relaxed);
    atomic_store_explicit(&box->hint,point->effective_rate_hint,memory_order_relaxed);
    atomic_store_explicit(&box->flags,point->flags,memory_order_relaxed);
    atomic_store_explicit(&box->period,point->period_frames,memory_order_relaxed);
    atomic_fetch_add_explicit(&box->serial,1,memory_order_release);
}
static int read_clock(ClockMailbox *box,ClockSnapshot *point) {
    for(int attempt=0;attempt<2;attempt++) {
        uint64_t serial=atomic_load_explicit(&box->serial,memory_order_acquire);
        if(!serial||(serial&1))continue;
#define CLOCK_READ(field,source) point->field=atomic_load_explicit(&box->source,memory_order_relaxed)
        CLOCK_READ(generation,generation);CLOCK_READ(first_frame,first_frame);
        CLOCK_READ(first_sample,first_sample);CLOCK_READ(first_callback,first_callback);
        CLOCK_READ(client_frames,client_frames);
        CLOCK_READ(frame,frame);CLOCK_READ(sample,sample);CLOCK_READ(callback,callback);
        CLOCK_READ(hint,hint);CLOCK_READ(flags,flags);CLOCK_READ(period,period);
#undef CLOCK_READ
        point->serial=serial;
        point->epoch=atomic_load_explicit(&box->published_epoch,memory_order_relaxed);
        atomic_thread_fence(memory_order_acquire);
        if(serial==atomic_load_explicit(&box->serial,memory_order_acquire)&&
           point->epoch==atomic_load_explicit(&box->expected_epoch,memory_order_acquire))return 1;
    }
    return 0;
}
static int clock_regression(const ClockPoint *points,uint32_t count,int delivery,double *rate,double *uncertainty,double *residual) {
    if(count<4)return 0;
    double mx=0,my=0;
    for(uint32_t i=0;i<count;i++) {
        mx+=points[i].frame-points[0].frame;
        my+=(delivery?points[i].callback:points[i].sample)-(delivery?points[0].callback:points[0].sample);
    }
    mx/=count;my/=count;
    double xx=0,xy=0,yy=0;
    for(uint32_t i=0;i<count;i++) {
        double x=points[i].frame-points[0].frame-mx;
        double y=(delivery?points[i].callback:points[i].sample)-(delivery?points[0].callback:points[0].sample)-my;
        xx+=x*x;xy+=x*y;yy+=y*y;
    }
    if(xx<=0||xy<=0)return 0;
    double slope=xy/xx;
    double variance=fmax(0,yy-xy*xy/xx)/(count-2);
    *rate=1/slope;*residual=sqrt(variance);
    /* Three standard errors plus one frame of endpoint quantization. */
    *uncertainty=3*sqrt(variance/xx)/(slope*slope)+*rate/(fmax(1,points[count-1].frame-points[0].frame)*sqrt(count));
    return isfinite(*rate)&&*rate>0;
}
/* Some drivers report a consistent position/time slope which differs from
 * the PCM they actually deliver. Measure the two client streams separately:
 * pairing individual capture and render callbacks would alias their periods. */
typedef struct {
    ClockPoint points[CLOCK_POINTS];
    uint32_t count;
    uint64_t generation;
    double rate, uncertainty, last_fit;
} ClientClock;

static void track_client(ClientClock *clock, const ClockSnapshot *point) {
    if (!isfinite(point->callback)) return;
    if (clock->generation != point->generation) {
        *clock = (ClientClock){.generation = point->generation};
    }
    ClockPoint *points = clock->points;
    if (clock->count && point->callback - points[clock->count-1].callback < .015) return;
    if (clock->count == CLOCK_POINTS)
        memmove(points, points+1, (--clock->count)*sizeof(*points));
    points[clock->count++] = (ClockPoint){.frame=point->client_frames, .callback=point->callback};
    if (point->callback - points[0].callback < 1 || point->callback - clock->last_fit < .125) return;
    clock->last_fit = point->callback;
    double residual;
    if (!clock_regression(points, clock->count, 1, &clock->rate, &clock->uncertainty, &residual))
        clock->rate = 0;
}

static void track_clock(ClockTracker *track,const ClockSnapshot *point,double nominal) {
    if(point->serial==track->serial)return;
    track->serial=point->serial;
    if(!track->initialized||track->generation!=point->generation||track->epoch!=point->epoch) {
        memset(track,0,sizeof(*track));track->initialized=1;track->generation=point->generation;
        track->serial=point->serial;track->epoch=point->epoch;track->first_callback=point->first_callback;
        track->min_transport=INFINITY;track->max_transport=-INFINITY;
        if((point->flags&GG_MONITOR_CLOCK_SAMPLE_TIME_VALID)&&isfinite(point->first_frame)&&
           isfinite(point->first_sample)&&point->callback-point->first_callback>.03) {
            track->points[track->count++]=(ClockPoint){point->first_frame,point->first_sample,point->first_callback};
        }
    }
    if(!(point->flags&GG_MONITOR_CLOCK_SAMPLE_TIME_VALID)||!isfinite(point->frame)||
       !isfinite(point->sample)||!isfinite(point->callback))return;
    double transport=point->callback-point->sample;
    if(transport<track->min_transport)track->min_transport=transport;
    if(transport>track->max_transport)track->max_transport=transport;
    if(track->count&&(point->frame<=track->last_frame||point->sample<=track->last_sample))return;
    if(track->count) {
        double dt=point->sample-track->last_sample;
        double expected=(point->frame-track->last_frame)/(track->ready?track->rate:nominal);
        double sample_jump=dt-expected;
        double bound=fmax(8*track->residual,expected*.01);
        /* A correlated host/sample phase adjustment is not a frequency step.
         * Preserve the previous frequency while collecting a new intercept. */
        if(track->count>=4&&fabs(sample_jump)>bound) {
            track->count=0;track->ready=0;
        }
    }
    track->last_frame=point->frame;track->last_sample=point->sample;track->last_callback=point->callback;
    if(track->count&&point->callback-track->points[track->count-1].callback<.01)return;
    while(track->count&&point->callback-track->points[0].callback>2) {
        memmove(track->points,track->points+1,(--track->count)*sizeof(*track->points));
    }
    if(track->count==CLOCK_POINTS)memmove(track->points,track->points+1,(--track->count)*sizeof(*track->points));
    track->points[track->count++]=(ClockPoint){point->frame,point->sample,point->callback};
    if(track->count<4||point->callback-track->points[0].callback<.03)return;
    track->min_transport=INFINITY;track->max_transport=-INFINITY;
    for(uint32_t i=0;i<track->count;i++) {
        double transport=track->points[i].callback-track->points[i].sample;
        if(transport<track->min_transport)track->min_transport=transport;
        if(transport>track->max_transport)track->max_transport=transport;
    }
    double rate,delivery,uncertainty,delivery_uncertainty,residual,delivery_residual;
    if(!clock_regression(track->points,track->count,0,&rate,&uncertainty,&residual)||
       !clock_regression(track->points,track->count,1,&delivery,&delivery_uncertainty,&delivery_residual))return;
    track->residual=residual;track->delivery_residual=delivery_residual;
    track->rate=rate;track->delivery_rate=delivery;
    track->uncertainty=uncertainty+delivery_uncertainty+fabs(rate-delivery);
    track->ready=fabs(rate-delivery)<=uncertainty+delivery_uncertainty;
}
typedef struct Configuration { GGEffects *effects; struct Configuration *next; } Configuration;
struct GGMonitor {
    double input_rate;
    MonitorInterpolator interpolator;
    _Atomic double output_rate;
    _Atomic float gain;
    _Atomic float master_volume;
    _Atomic uint64_t state;
    _Atomic int stopping;
    float input[RING], output[RING];
    uint64_t input_epoch[RING], output_epoch[RING];
    /* Zero on interior samples, original capture count at each packet end. */
    uint32_t input_packet_end[RING];
    _Atomic uint64_t input_write, input_read, output_write, output_read;
    _Atomic uint64_t input_frames, output_frames, processed_frames;
    _Atomic uint64_t dropped_input_frames, dropped_output_frames, underrun_frames;
    _Atomic uint32_t input_block, output_block,maximum_input_block;
    uint64_t producer_epoch;
    _Atomic uint32_t realtime_scheduling;
    _Atomic double correction_ppm, max_process_ms;
    _Atomic(Configuration *) pending, retired;
    Configuration *current;
    /* Only the control thread owns this retired/prepared resource cache. */
    Configuration *spare;
    ClockMailbox input_clock,output_clock;
    ClockTracker input_tracker,output_tracker;
    ClientClock capture_pcm, render_pcm;
    _Atomic uint32_t timed,clock_ready;
    _Atomic double input_effective_rate,output_effective_rate,clock_uncertainty_ppm;
    _Atomic double reserve_frames,max_ready_delay_ms,resampling_filter_delay_ms;
    _Atomic uint64_t requested_frames,startup_silent_frames;
    _Atomic int64_t minimum_lowwater;
    double input_available[RING];
    uint64_t render_epoch;
    uint32_t startup_remaining;
    int render_started;
#ifdef _WIN32
    HANDLE wake, thread;
#else
    semaphore_t wake;
    pthread_t thread;
#endif
};

void gg_monitor_observe_input_clock(GGMonitor *m,const GGMonitorClockObservation *point) {
    GGMonitorClockObservation checked=*point;
    if(checked.sample_host_seconds>checked.callback_host_seconds)checked.flags&=~GG_MONITOR_CLOCK_SAMPLE_TIME_VALID;
    publish_clock(&m->input_clock,&checked,atomic_load_explicit(&m->input_frames,memory_order_relaxed));
    atomic_store_explicit(&m->timed,1,memory_order_release);
}
void gg_monitor_observe_output_clock(GGMonitor *m,const GGMonitorClockObservation *point) {
    publish_clock(&m->output_clock,point,atomic_load_explicit(&m->requested_frames,memory_order_relaxed));
    atomic_store_explicit(&m->timed,1,memory_order_release);
}
static int update_clocks(GGMonitor *m,double *target,double *age) {
    ClockSnapshot input={0},output={0};
    int have_input=read_clock(&m->input_clock,&input),have_output=read_clock(&m->output_clock,&output);
    if(have_input) {
        /* A capture sample cannot be acquired after its availability time. */
        if(input.first_sample>input.first_callback)input.first_sample=NAN;
        if(!isfinite(input.sample)||input.sample>input.callback)input.flags&=~GG_MONITOR_CLOCK_SAMPLE_TIME_VALID;
        track_client(&m->capture_pcm,&input);
        track_clock(&m->input_tracker,&input,m->input_rate);
    }
    double output_rate=atomic_load_explicit(&m->output_rate,memory_order_relaxed);
    if(have_output) {
        track_client(&m->render_pcm,&output);
        track_clock(&m->output_tracker,&output,output_rate);
    }
    ClockTracker *in=&m->input_tracker,*out=&m->output_tracker;
    *age=have_input?fmax(0,input.callback-in->first_callback):0;
    int ready=have_input&&have_output&&in->ready&&out->ready;
    if(ready) {
        double ratio=(in->rate/m->input_rate)/(out->rate/output_rate)-1;
        double uncertainty=in->uncertainty/in->rate+out->uncertainty/out->rate;
        /* Remove only numerical near-zero noise. Statistical uncertainty is
         * not a zero-rate deadband: ordinary independent clocks may differ by
         * just a few ppm and must still be matched over long sessions. */
        if(fabs(ratio)<1e-9)ratio=0;
        if(!isfinite(ratio)||fabs(ratio)>.005)ready=0;
        else *target=ratio;
        atomic_store_explicit(&m->clock_uncertainty_ppm,isfinite(uncertainty)?uncertainty*1e6:0,memory_order_relaxed);
    }
    /* Check even a held estimate during timestamp outages. Keep device timing
     * for small drift and when callback jitter makes PCM counts inconclusive.
     * This changes only the target of the existing slew limiter. */
    const ClientClock *capture = &m->capture_pcm, *render = &m->render_pcm;
    if (capture->rate > 0 && render->rate > 0) {
        double flow = (capture->rate / m->input_rate) / (render->rate / output_rate) - 1;
        double tolerance = capture->uncertainty / capture->rate + render->uncertainty / render->rate;
        if (fabs(flow) <= .005 && fabs(flow - *target) > fmax(.0001, tolerance))
            *target = flow;
    }
    atomic_store_explicit(&m->input_effective_rate,have_input&&in->ready&&isfinite(in->rate)?in->rate:0,memory_order_relaxed);
    atomic_store_explicit(&m->output_effective_rate,have_output&&out->ready&&isfinite(out->rate)?out->rate:0,memory_order_relaxed);
    atomic_store_explicit(&m->clock_ready,ready,memory_order_release);
    return ready;
}

static double seconds(void) {
#ifdef _WIN32
    LARGE_INTEGER t,f; QueryPerformanceCounter(&t); QueryPerformanceFrequency(&f);
    return (double)t.QuadPart/f.QuadPart;
#else
    mach_timebase_info_data_t t; mach_timebase_info(&t);
    return (double)mach_absolute_time()*t.numer/t.denom/1e9;
#endif
}
static void wake_worker(GGMonitor *m) {
#ifdef _WIN32
    SetEvent(m->wake);
#else
    semaphore_signal(m->wake);
#endif
}
static void wait_worker(GGMonitor *m) {
#ifdef _WIN32
    WaitForSingleObject(m->wake, INFINITE);
#else
    semaphore_wait(m->wake);
#endif
}
static void dispose_configuration(Configuration *c) {
    while(c){Configuration *next=c->next;gg_effects_destroy(c->effects);free(c);c=next;}
}
static void retain_configuration(GGMonitor *m,Configuration *c) {
    if(c) {
        dispose_configuration(m->spare);
        m->spare=c;c=c->next;m->spare->next=NULL;
    }
    dispose_configuration(c);
}
static void collect_retired(GGMonitor *m) {
    /* The worker relinquished every object in this list before publishing it.
     * Keep one for the next control-side preparation; never inspect current. */
    retain_configuration(m,atomic_exchange_explicit(&m->retired,NULL,memory_order_acq_rel));
}
static void adopt_configuration(GGMonitor *m) {
    Configuration *next=atomic_exchange_explicit(&m->pending,NULL,memory_order_acq_rel);
    if(!next)return;
    Configuration *old=m->current;
    gg_effects_adopt_state(old->effects,next->effects);
    m->current=next;
    Configuration *head=atomic_load_explicit(&m->retired,memory_order_acquire);
    do {old->next=head;} while(!atomic_compare_exchange_weak_explicit(&m->retired,&head,old,memory_order_release,memory_order_acquire));
}
static float physical_pcm(double sample, int boosted) {
    if (!isfinite(sample)) return 0;
    if (boosted) {
        const double knee = .85;
        const double headroom = 1.0 - knee;
        double excess = fabs(sample) - knee;
        /* Unit slope at the knee. Loud boosted peaks approach full scale
         * smoothly, without inserting any samples into the monitor path. */
        if (excess > 0) sample = copysign(knee + headroom * (excess / (headroom + excess)), sample);
    }
    if (sample > 1) return 1;
    if (sample < -1) return -1;
    return (float)sample;
}

/* Catmull-Rom cubic expressed as polynomial coefficients. This is the standard
 * four-point cubic family also used by Godot AudioStreamPlaybackResampled:
 * https://github.com/godotengine/godot/blob/master/scene/resources/audio/audio_stream.cpp
 * The interpolation interval is b..c; a and d supply the endpoint slopes. */
static double cubic(double a,double b,double c,double d,double fraction) {
    double slope=(c-a)*.5;
    double quadratic=a-2.5*b+2*c-.5*d;
    double cubic_term=(d-a)*.5+1.5*(b-c);
    return b+fraction*(slope+fraction*(quadratic+fraction*cubic_term));
}
#ifndef _WIN32
static void request_realtime(GGMonitor *m,double period) {
    mach_timebase_info_data_t timebase;mach_timebase_info(&timebase);
    double ticks=1e9*timebase.denom/timebase.numer;
    /* A bounded preemptible computation reservation, leaving the remainder of
     * each device interval to Core Audio and the game's other work. */
    thread_time_constraint_policy_data_t policy={
        (uint32_t)(period*ticks),(uint32_t)(fmin(period*.5,.002)*ticks),
        (uint32_t)(period*.9*ticks),TRUE};
    kern_return_t result=thread_policy_set(pthread_mach_thread_np(pthread_self()),
        THREAD_TIME_CONSTRAINT_POLICY,(thread_policy_t)&policy,THREAD_TIME_CONSTRAINT_POLICY_COUNT);
    atomic_store_explicit(&m->realtime_scheduling,result==KERN_SUCCESS,memory_order_relaxed);
}
#endif
static void run_worker(GGMonitor *m) {
#ifdef _WIN32
    DWORD task=0;HANDLE scheduling=AvSetMmThreadCharacteristicsW(L"Pro Audio",&task);
    atomic_store_explicit(&m->realtime_scheduling,
        scheduling&&AvSetMmThreadPriority(scheduling,AVRT_PRIORITY_HIGH),memory_order_relaxed);
#else
    pthread_setname_np("Gugu monitoring DSP");
    /* Audio callbacks still own the device deadline. The worker performs no
     * file/network IO, and sleeps on an event rather than polling analysis. */
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE,0);
    double scheduling_period=0;
#endif
    float in[BLOCK],processed[BLOCK],converted[BLOCK*25+2];
    MonitorLowpass lowpass = {0};
    /* Mirror the ring so a fractional phase always sees a contiguous span. */
    float history[2 * HISTORY_SIZE] = {0};
    int device_kernel = 0;
    uint64_t epoch=0,position=0;
    double next_position=0,last_rate=0,level=0,correction=0;
    double phase_baseline=0,integral=0,healthy_level=0;
    uint64_t previous_underruns=0;
    int resampling=0,phase_learned=0,ignore_packet=0;
    uint64_t observation_frames=0;
    double feedforward=0,feedforward_target=0,clock_age=0;
    double reserve_applied=0,reserve_goal=0,ready_delay_peak=0;
    double ready_window_peak=0,margin_window_frames=0;
    int timed=0,clock_was_ready=0;
    uint32_t fade_position=0,fade_frames=(uint32_t)ceil(m->input_rate*.0005);
    for(;;) {
        wait_worker(m);
        if(atomic_load_explicit(&m->stopping,memory_order_acquire))break;
        adopt_configuration(m);
        for(;;) {
            uint64_t state=atomic_load_explicit(&m->state,memory_order_acquire);
            double rate=atomic_load_explicit(&m->output_rate,memory_order_relaxed);
            if(state!=epoch||rate!=last_rate) {
                gg_effects_reset(m->current->effects);
                m->capture_pcm=(ClientClock){0};
                m->render_pcm=(ClientClock){0};
                epoch=state;last_rate=rate;position=0;next_position=0;resampling=0;
                lowpass_prepare(&lowpass, m->input_rate, rate);
                const double filter_delay_ms = lowpass.taps ? 1000.0 * (lowpass.taps - 1) / (2 * m->input_rate) : 0;
                atomic_store_explicit(&m->resampling_filter_delay_ms, filter_delay_ms, memory_order_relaxed);
                level=0;correction=0;observation_frames=0;
                phase_baseline=0;integral=0;healthy_level=0;
                previous_underruns=atomic_load_explicit(&m->underrun_frames,memory_order_relaxed);
                phase_learned=0;ignore_packet=0;
                timed=atomic_load_explicit(&m->timed,memory_order_acquire)!=0;
                fade_position=0;
                feedforward=0;feedforward_target=0;clock_was_ready=0;ready_delay_peak=0;
                reserve_applied=reserve_goal=timed?ceil(rate*.002):0;
                ready_window_peak=0;margin_window_frames=0;
                atomic_store_explicit(&m->reserve_frames,reserve_goal,memory_order_relaxed);
                atomic_store_explicit(&m->minimum_lowwater,INT64_MAX,memory_order_relaxed);
                atomic_store_explicit(&m->correction_ppm,0,memory_order_relaxed);
            }
            uint64_t r=atomic_load_explicit(&m->input_read,memory_order_relaxed);
            uint64_t w=atomic_load_explicit(&m->input_write,memory_order_acquire);
            if(atomic_load_explicit(&m->state,memory_order_acquire)!=state)continue;
            if(r==w)break;
            /* Only this consumer discards obsolete monitor input. Raw recording
             * and recognition have independent queues and retain their facts. */
            uint32_t input_block=atomic_load_explicit(&m->input_block,memory_order_relaxed);
#ifndef _WIN32
            uint32_t render_block=atomic_load_explicit(&m->output_block,memory_order_relaxed);
            double period=fmin(input_block/m->input_rate,render_block/rate);
            if(period!=scheduling_period){request_realtime(m,period);scheduling_period=period;}
#endif
            uint32_t limit=input_block*4;if(limit<BLOCK*2)limit=BLOCK*2;
            uint64_t skipped=0;
            if(w-r>limit) {
                skipped=w-r-limit;r+=skipped;
                position=0;next_position=0;resampling=0;
                level=0;correction=0;observation_frames=0;
                phase_baseline=0;integral=0;healthy_level=0;
                previous_underruns=atomic_load_explicit(&m->underrun_frames,memory_order_relaxed);
                phase_learned=0;ignore_packet=1;
                atomic_store_explicit(&m->correction_ppm,0,memory_order_relaxed);
            }
            while(r<w&&m->input_epoch[r&(RING-1)]!=state)r++;
            uint32_t count=0,packet_frames=0;
            double block_available=r<w?m->input_available[r&(RING-1)]:NAN;
            while(r+count<w&&count<BLOCK&&m->input_epoch[(r+count)&(RING-1)]==state) {
                uint32_t slot=(uint32_t)(r+count)&(RING-1);
                in[count]=m->input[slot];packet_frames=m->input_packet_end[slot];count++;
                if(packet_frames)break;
            }
            if(skipped)atomic_fetch_add_explicit(&m->dropped_input_frames,skipped,memory_order_relaxed);
            atomic_store_explicit(&m->input_read,r+count,memory_order_release);
            if(!count)continue;
            if(!(state&1))continue;
            double start=seconds();
            if(!timed&&atomic_load_explicit(&m->timed,memory_order_acquire)) {
                timed=1;reserve_applied=reserve_goal=ceil(rate*.002);
                atomic_store_explicit(&m->reserve_frames,reserve_goal,memory_order_relaxed);
            }
            if (!position) {
                device_kernel = timed && !lowpass.taps;
                if (device_kernel)
                    atomic_store_explicit(&m->resampling_filter_delay_ms,
                        1000.0 * m->interpolator.half / m->input_rate, memory_order_relaxed);
            }
            int clock_ready=timed?update_clocks(m,&feedforward_target,&clock_age):0;
            if(timed&&(clock_ready||clock_was_ready)) {
                double change=.005*count/m->input_rate;
                if(clock_ready&&!clock_was_ready){feedforward=correction;integral=0;clock_was_ready=1;}
                if(!position&&clock_ready)feedforward=feedforward_target;
                else feedforward+=fmax(-change,fmin(change,feedforward_target-feedforward));
                double margin_error=reserve_goal-reserve_applied;
                double margin_correction=fmax(-.002,fmin(.002,-margin_error/(rate*.25)));
                correction=fmax(-.005,fmin(.005,feedforward+margin_correction));
                double base=m->input_rate/rate;
                reserve_applied+=count/(base*(1+correction))-count/(base*(1+feedforward_target));
            }
            gg_effects_process(m->current->effects,in,processed,count);
            float gain=atomic_load_explicit(&m->gain,memory_order_relaxed);
            int boosted = gain > 1.f;
            uint32_t produced=0;
            double step=m->input_rate/rate*(1+correction);
            unsigned lookahead = device_kernel ? m->interpolator.half : 2;
            for(uint32_t i=0;i<count;i++,position++) {
                double sample=processed[i]*gain;
                /* Once per timed stream only, after effects/gain. Preserve the
                 * original untimed PCM path and never gate individual notes. */
                if(timed&&fade_position<fade_frames)sample*=++fade_position/(double)fade_frames;
                lowpass_push(&lowpass, (float)sample, position == 0);
                /* At large conversion ratios only the four source neighbors
                 * of the next output can be consumed by cubic interpolation.
                 * Keep every input in FIR history, but avoid unused dot products. */
                if (lowpass.taps && (double)position >= floor(next_position) - 1) {
                    sample = lowpass_sample(&lowpass);
                }
                if (!position) {
                    for (unsigned j = 0; j < 2 * HISTORY_SIZE; ++j) history[j] = (float)sample;
                }
                unsigned slot = position & (HISTORY_SIZE - 1);
                history[slot] = history[slot + HISTORY_SIZE] = (float)sample;
                if(!device_kernel && step==1&&!resampling) {
                    converted[produced++]=physical_pcm(sample,boosted);next_position=(double)position+1;
                    continue;
                }
                resampling=1;
                while(next_position<(double)position + 1 - lookahead) {
                    uint64_t center=(uint64_t)next_position;
                    double fraction = next_position-center;
                    double value;
                    if (device_kernel) {
                        value = interpolate_device(&m->interpolator, history, center, fraction);
                    } else {
                        unsigned b = center & (HISTORY_SIZE - 1);
                        value = cubic(history[(b-1) & (HISTORY_SIZE-1)], history[b],
                                      history[b+1], history[b+2], fraction);
                    }
                    converted[produced++]=physical_pcm(value,boosted);
                    next_position+=step;
                }
            }
            double elapsed=(seconds()-start)*1000;
            if(elapsed>atomic_load_explicit(&m->max_process_ms,memory_order_relaxed))
                atomic_store_explicit(&m->max_process_ms,elapsed,memory_order_relaxed);
            uint64_t ow=atomic_load_explicit(&m->output_write,memory_order_relaxed);
            uint64_t or=atomic_load_explicit(&m->output_read,memory_order_acquire);
            double published_occupancy=(double)(ow-or);
            if(ow-or+produced<=RING) {
                for(uint32_t i=0;i<produced;i++) {
                    uint32_t slot=(uint32_t)(ow+i)&(RING-1);
                    m->output[slot]=converted[i];m->output_epoch[slot]=state;
                }
                or=atomic_load_explicit(&m->output_read,memory_order_acquire);
                published_occupancy=(double)(ow+produced-or);
                atomic_store_explicit(&m->output_write,ow+produced,memory_order_release);
            } else atomic_fetch_add_explicit(&m->dropped_output_frames,produced,memory_order_relaxed);
            if(timed) {
                double ready=seconds();
                double delay=isfinite(block_available)?fmax(0,ready-block_available):0;
                if(delay>ready_delay_peak)ready_delay_peak=delay;
                if(delay>ready_window_peak)ready_window_peak=delay;
                if(delay*1000>atomic_load_explicit(&m->max_ready_delay_ms,memory_order_relaxed))
                    atomic_store_explicit(&m->max_ready_delay_ms,delay*1000,memory_order_relaxed);
            }
            /* Observe occupancy once per original capture packet, after all of
             * its worker chunks have been published. Intermediate chunks are
             * processing boundaries, not independent hardware clock evidence.
             * Slow bounded rate correction compensates independent device
             * clocks; startup uses the exact rate ratio for two seconds. */
            if(packet_frames&&!ignore_packet&&timed&&clock_was_ready) {
                uint64_t underruns=atomic_load_explicit(&m->underrun_frames,memory_order_relaxed);
                uint64_t startup=atomic_load_explicit(&m->startup_silent_frames,memory_order_relaxed);
                uint64_t missing=underruns>previous_underruns?underruns-previous_underruns:0;
                previous_underruns=underruns;
                observation_frames+=packet_frames;
                margin_window_frames+=packet_frames;
                if(observation_frames>=m->input_rate*2) {
                    if(margin_window_frames>=m->input_rate*.5) {
                        margin_window_frames=0;
                        double source_jitter=fmax(0,m->input_tracker.max_transport-m->input_tracker.min_transport);
                        double output_jitter=fmax(0,m->output_tracker.max_transport-m->output_tracker.min_transport);
                        double measured=ceil((source_jitter+output_jitter+ready_window_peak)*rate)+2;
                        int64_t low=atomic_exchange_explicit(&m->minimum_lowwater,INT64_MAX,memory_order_acq_rel);
                        /* Anchor the controller to the real post-render inventory.
                         * A late first render can leave several packets queued. */
                        if(!phase_learned&&low!=INT64_MAX)reserve_applied=fmax(0,(double)low);
                        /* Measured low water includes fractional conversion and
                         * slowly migrating packet phases between device clocks. */
                        double minimum=ceil(2*rate/m->input_rate)+2;
                        /* Keep one real render cycle for a sub-cycle delivery
                         * delay; fitting windows may miss an isolated callback. */
                        minimum=fmax(minimum,atomic_load_explicit(&m->output_clock.period,memory_order_relaxed));
                        if(low<minimum&&low!=INT64_MAX)measured=fmax(measured,reserve_applied+minimum-low);
                        if(isfinite(measured)) {
                            if(!phase_learned||measured>reserve_goal)reserve_goal=measured;
                            else reserve_goal+=(measured-reserve_goal)*(1-exp(-.5/60));
                        }
                        ready_window_peak=0;
                        phase_learned=1;
                    }
                    /* Late delivery changes the reserve, never the clock rate. */
                    if(missing&&underruns>startup)reserve_goal+=missing+1;
                }
                atomic_store_explicit(&m->reserve_frames,fmax(reserve_goal,reserve_applied),memory_order_relaxed);
                atomic_store_explicit(&m->correction_ppm,correction*1e6,memory_order_relaxed);
            } else if(packet_frames&&!ignore_packet) {
                uint32_t output_block=atomic_load_explicit(&m->output_block,memory_order_relaxed);
                double converted_packet=packet_frames*rate/m->input_rate;
                double deadband=fmax(output_block,converted_packet)*.25;
                double prior_phase=published_occupancy-converted_packet;
                double alpha=fmin(1,(double)packet_frames/(m->input_rate*.5));
                healthy_level+=alpha*(prior_phase-healthy_level);
                level+=alpha*(prior_phase-level);
                uint64_t underruns=atomic_load_explicit(&m->underrun_frames,memory_order_relaxed);
                uint64_t missing=underruns-previous_underruns;previous_underruns=underruns;
                /* A FIFO cannot store negative frames. Preserve unmet render
                 * demand as an impulse in the existing 0.5-second observer,
                 * not as a permanent inventory debt to be filled later. */
                level-=missing;
                observation_frames+=packet_frames;
                if(!phase_learned&&observation_frames>=m->input_rate*2) {
                    /* Different device periods have different healthy FIFO
                     * phases. Learn the existing phase without filling/waiting
                     * for a target number of audio blocks. */
                    /* Startup losses are not a healthy FIFO phase. */
                    phase_baseline=healthy_level;
                    phase_learned=1;
                } else if(phase_learned) {
                    /* Fractional ASRC output packet lengths have a natural phase
                     * spanning a render interval. After observed starvation,
                     * retain half the smaller interval as the baseline floor.
                     * No prefill is performed; zero-underrun locked clocks
                     * keep their exact samples and original learned phase. */
                    if(missing)phase_baseline=fmax(phase_baseline,fmin(output_block,converted_packet)*.5);
                    double survival_floor=fmin(output_block,converted_packet)*.25-converted_packet;
                    double target=fmax(phase_baseline,survival_floor);
                    double error=level-target;
                    if(fabs(error)>deadband)integral+=error/(rate*20)*((double)packet_frames/m->input_rate);
                    /* Four seconds converts missing frames into a frequency
                     * integral recovery scale, without changing the observer
                     * window. Normal phase feedback releases excess recovery. */
                    integral-=missing/(rate*4);
                    /* Spark delivery deficit measured about 2280 ppm; the prior
                     * 2000 ppm ceiling could not match it. This bounded 5000 ppm
                     * correction is not a claim about every hardware clock. */
                    if(integral>.005)integral=.005;
                    if(integral<-.005)integral=-.005;
                    /* Damping reacts only to displacement beyond the existing
                     * deadband. The integral retains the measured clock offset
                     * once occupancy returns inside the healthy phase band. */
                    double beyond=error>deadband?error-deadband:(error<-deadband?error+deadband:0);
                    correction=integral+beyond/rate;
                    if(correction>.005)correction=.005;
                    if(correction<-.005)correction=-.005;
                    atomic_store_explicit(&m->correction_ppm,correction*1e6,memory_order_relaxed);
                }
            }
            if(packet_frames)ignore_packet=0;
            adopt_configuration(m);
            atomic_fetch_add_explicit(&m->processed_frames,count,memory_order_release);
        }
    }
#ifdef _WIN32
    if(scheduling)AvRevertMmThreadCharacteristics(scheduling);
#endif
}
#ifdef _WIN32
static DWORD WINAPI worker_entry(void *m){run_worker(m);return 0;}
#else
static void *worker_entry(void *m){run_worker(m);return NULL;}
#endif

GGMonitor *gg_monitor_create(double input_rate) {
    if (!isfinite(input_rate) || input_rate < MONITOR_MIN_RATE || input_rate > MONITOR_MAX_RATE) {
        return NULL;
    }
    GGMonitor *m=calloc(1,sizeof(*m));if(!m)return NULL;
    prepare_interpolator(&m->interpolator, input_rate);
    m->input_rate=input_rate;atomic_init(&m->output_rate,input_rate);atomic_init(&m->gain,.5f);
    atomic_init(&m->master_volume,1.f);
    atomic_init(&m->input_block,BLOCK);atomic_init(&m->output_block,BLOCK);
    m->current=calloc(1,sizeof(*m->current));
    if(!m->current)goto fail;
    m->current->effects=gg_effects_create();
    if(!m->current->effects||!gg_effects_prepare(m->current->effects,input_rate))goto fail;
#ifdef _WIN32
    m->wake=CreateEventW(NULL,FALSE,FALSE,NULL);if(!m->wake)goto fail;
    m->thread=CreateThread(NULL,0,worker_entry,m,0,NULL);if(!m->thread)goto fail;
#else
    if(semaphore_create(mach_task_self(),&m->wake,SYNC_POLICY_FIFO,0)!=KERN_SUCCESS)goto fail;
    if(pthread_create(&m->thread,NULL,worker_entry,m))goto fail;
#endif
    return m;
fail:
#ifdef _WIN32
    if(m->wake)CloseHandle(m->wake);
#else
    if(m->wake)semaphore_destroy(mach_task_self(),m->wake);
#endif
    dispose_configuration(m->current);free(m);return NULL;
}
void gg_monitor_destroy(GGMonitor *m) {
    if(!m)return;
    atomic_store_explicit(&m->stopping,1,memory_order_release);wake_worker(m);
#ifdef _WIN32
    WaitForSingleObject(m->thread,INFINITE);CloseHandle(m->thread);CloseHandle(m->wake);
#else
    pthread_join(m->thread,NULL);semaphore_destroy(mach_task_self(),m->wake);
#endif
    dispose_configuration(atomic_load(&m->pending));collect_retired(m);
    dispose_configuration(m->spare);
    dispose_configuration(m->current);free(m);
}
void gg_monitor_push(GGMonitor *m,const float *samples,uint32_t count) {
    uint64_t state=atomic_load_explicit(&m->state,memory_order_acquire);
    if(!(state&1)||!count)return;
    atomic_fetch_add_explicit(&m->input_frames,count,memory_order_relaxed);
    atomic_store_explicit(&m->input_block,count,memory_order_relaxed);
    uint32_t largest=atomic_load_explicit(&m->maximum_input_block,memory_order_relaxed);
    if(m->producer_epoch!=state) {
        m->producer_epoch=state;atomic_store_explicit(&m->maximum_input_block,count,memory_order_relaxed);
    } else if(count>largest)atomic_store_explicit(&m->maximum_input_block,count,memory_order_relaxed);
    uint64_t w=atomic_load_explicit(&m->input_write,memory_order_relaxed);
    uint64_t r=atomic_load_explicit(&m->input_read,memory_order_acquire);
    if(w-r+count>RING){atomic_fetch_add_explicit(&m->dropped_input_frames,count,memory_order_relaxed);return;}
    double available=atomic_load_explicit(&m->input_clock.serial,memory_order_acquire)?
        atomic_load_explicit(&m->input_clock.callback,memory_order_relaxed):NAN;
    for(uint32_t i=0;i<count;i++) {
        uint32_t slot=(uint32_t)(w+i)&(RING-1);
        m->input[slot]=isfinite(samples[i])?samples[i]:0;m->input_epoch[slot]=state;
        m->input_packet_end[slot]=i+1==count?count:0;
        m->input_available[slot]=available;
    }
    atomic_store_explicit(&m->input_write,w+count,memory_order_release);
    wake_worker(m);
}
void gg_monitor_render(GGMonitor *m,float *mono,uint32_t frames,double output_rate) {
    (void)output_rate; /* configured outside the callback */
    memset(mono,0,(size_t)frames*sizeof(float));
    uint64_t state=atomic_load_explicit(&m->state,memory_order_acquire);
    if(!(state&1))return;
    atomic_fetch_add_explicit(&m->requested_frames,frames,memory_order_relaxed);
    atomic_store_explicit(&m->output_block,frames,memory_order_relaxed);
    uint64_t r=atomic_load_explicit(&m->output_read,memory_order_relaxed);
    uint64_t w=atomic_load_explicit(&m->output_write,memory_order_acquire);
    if(atomic_load_explicit(&m->state,memory_order_acquire)!=state)return;
    uint32_t largest=atomic_load_explicit(&m->maximum_input_block,memory_order_relaxed);
    double rate=atomic_load_explicit(&m->output_rate,memory_order_relaxed);
    uint32_t packet_reserve=(uint32_t)ceil(largest*rate/m->input_rate)+frames;
    uint32_t limit=frames*4;
    if(limit<packet_reserve)limit=packet_reserve;
    int timed=atomic_load_explicit(&m->timed,memory_order_acquire)!=0;
    if(timed)limit+=(uint32_t)ceil(atomic_load_explicit(&m->reserve_frames,memory_order_relaxed))+frames;
    uint64_t skipped=0;
    if(w-r>limit) {
        skipped=w-r-limit;r+=skipped;
    }
    uint32_t copied=0,prefix=0;
    if(timed&&m->render_epoch!=state) {
        m->render_epoch=state;m->render_started=0;m->startup_remaining=(uint32_t)ceil(rate*.002);
    }
    int was_started=m->render_started;
    if(timed) {
        while(r<w&&m->output_epoch[(uint32_t)r&(RING-1)]!=state)r++;
        if(r<w&&!m->render_started) {
            prefix=m->startup_remaining<frames?m->startup_remaining:frames;
            uint64_t guard=(uint64_t)ceil(atomic_load_explicit(&m->reserve_frames,memory_order_relaxed));
            /* A burst consumer (for example a WASAPI first padding top-up)
             * must not start with a partial real block followed by silence.
             * Keep the first PCM until this request and the guard both fit. */
            if(prefix<frames&&w-r<(uint64_t)(frames-prefix)+guard)prefix=frames;
            else m->startup_remaining-=prefix;
        } else if(r==w&&!m->render_started)prefix=frames;
        if(m->render_started) {
            int64_t low=(int64_t)(w-r)-(int64_t)(frames-prefix);
            int64_t before=atomic_load_explicit(&m->minimum_lowwater,memory_order_relaxed);
            if(low<before)atomic_store_explicit(&m->minimum_lowwater,low,memory_order_relaxed);
        }
    }
    while(r<w&&copied+prefix<frames) {
        uint32_t slot=(uint32_t)r&(RING-1);
        if(m->output_epoch[slot]==state)mono[prefix+copied++]=m->output[slot];
        r++;
    }
    /* Apply the app fader to the already limited PCM. Muting still drains
     * the ring, with no route restart or change to the effect chain. */
    float master_volume = atomic_load_explicit(&m->master_volume, memory_order_relaxed);
    if (master_volume == 0.f) {
        memset(mono + prefix, 0, (size_t)copied * sizeof(float));
    } else if (master_volume != 1.f) {
        for (uint32_t i = prefix; i < prefix + copied; i++) mono[i] *= master_volume;
    }
    if(atomic_load_explicit(&m->state,memory_order_acquire)!=state) {
        memset(mono,0,(size_t)frames*sizeof(float));return;
    }
    if(skipped)atomic_fetch_add_explicit(&m->dropped_output_frames,skipped,memory_order_relaxed);
    atomic_store_explicit(&m->output_read,r,memory_order_release);
    atomic_fetch_add_explicit(&m->output_frames,copied,memory_order_relaxed);
    atomic_fetch_add_explicit(&m->underrun_frames,frames-copied,memory_order_relaxed);
    if(timed&&!was_started)atomic_fetch_add_explicit(&m->startup_silent_frames,frames-copied,memory_order_relaxed);
    else if(prefix)atomic_fetch_add_explicit(&m->startup_silent_frames,prefix,memory_order_relaxed);
    if(copied)m->render_started=1;
}
void gg_monitor_set_output_rate(GGMonitor *m,double rate) {
    if (!isfinite(rate) || rate < MONITOR_MIN_RATE || rate > MONITOR_MAX_RATE) {
        return;
    }
    double previous=atomic_exchange_explicit(&m->output_rate,rate,memory_order_relaxed);
    atomic_fetch_add_explicit(&m->output_clock.expected_epoch,1,memory_order_release);
    if(previous!=rate||atomic_load_explicit(&m->timed,memory_order_acquire))atomic_fetch_add_explicit(&m->state,2,memory_order_release);
    wake_worker(m);
}
float gg_monitor_gain_for_level(float level) {
    if (!isfinite(level) || level <= 0) return 0;
    if (level <= .5f) return level;
    return .5f * exp2f(6.f * (fminf(level, 1.f) - .5f));
}
void gg_monitor_set_active(GGMonitor *m,int active,float gain) {
    atomic_store_explicit(&m->gain,gain,memory_order_relaxed);
    uint64_t state=atomic_load_explicit(&m->state,memory_order_relaxed);
    if((state&1)!=(active!=0))atomic_store_explicit(&m->state,((state&~UINT64_C(1))+2)|(active!=0),memory_order_release);
    collect_retired(m);wake_worker(m);
}
void gg_monitor_set_master_volume(GGMonitor *m, float volume) {
    atomic_store_explicit(&m->master_volume, volume, memory_order_relaxed);
}
int gg_monitor_configure_json(GGMonitor *m,const char *json,char *error,size_t capacity) {
    collect_retired(m);
    Configuration *c=m->spare;m->spare=NULL;
    if(!c) {
        c=calloc(1,sizeof(*c));
        if(c)c->effects=gg_effects_create();
        if(!c||!c->effects||!gg_effects_prepare(c->effects,m->input_rate)) {
            dispose_configuration(c);if(error&&capacity)snprintf(error,capacity,"Unable to prepare monitor effects.");return 0;
        }
    }
    /* c is control-owned, never live. Reuse allocations with fresh prepared
     * semantics; a failed request cannot replace the accepted pending one. */
    if(!gg_effects_configure_prepared_json(c->effects,json,error,capacity)){dispose_configuration(c);return 0;}
    retain_configuration(m,atomic_exchange_explicit(&m->pending,c,memory_order_acq_rel));
    wake_worker(m);return 1;
}
GGMonitorStats gg_monitor_stats(GGMonitor *m) {
    GGMonitorStats s={0};if(!m)return s;
#define READ(field) s.field=atomic_load_explicit(&m->field,memory_order_relaxed)
    READ(input_frames);READ(output_frames);READ(processed_frames);READ(dropped_input_frames);
    READ(dropped_output_frames);READ(underrun_frames);READ(output_rate);READ(correction_ppm);READ(max_process_ms);
    READ(realtime_scheduling);
    READ(requested_frames);READ(startup_silent_frames);READ(input_effective_rate);READ(output_effective_rate);
    READ(clock_uncertainty_ppm);READ(reserve_frames);READ(max_ready_delay_ms);READ(clock_ready);
    READ(resampling_filter_delay_ms);
#undef READ
    uint64_t r=atomic_load_explicit(&m->input_read,memory_order_acquire);
    uint64_t w=atomic_load_explicit(&m->input_write,memory_order_acquire);s.input_queue_frames=w>=r?w-r:0;
    r=atomic_load_explicit(&m->output_read,memory_order_acquire);
    w=atomic_load_explicit(&m->output_write,memory_order_acquire);s.output_queue_frames=w>=r?w-r:0;
    s.input_rate=m->input_rate;s.active=(uint32_t)(atomic_load_explicit(&m->state,memory_order_acquire)&1);
    return s;
}
