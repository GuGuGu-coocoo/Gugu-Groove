#include "fresh_dyad.h"
#include "score_target_v2_weights.h"
#include <stdlib.h>

struct FreshDyad {
    ScoreTargetVerifier *verifier;
    ScoreTargetPlan *plan;
    double rate;
    uint64_t clean, base, fed, revision;
};

FreshDyad *fresh_dyad_create(double rate) {
    FreshDyad *d = calloc(1, sizeof(*d));
    if (!d) return NULL;
    d->rate = rate;
    d->verifier = score_target_create(rate);
    if (!d->verifier) { free(d); return NULL; }
    return d;
}

void fresh_dyad_destroy(FreshDyad *d) {
    if (!d) return;
    score_target_destroy(d->verifier);
    score_target_plan_destroy(d->plan);
    free(d);
}

void fresh_dyad_reset(FreshDyad *d, uint64_t frame) {
    if (!d) return;
    d->clean = d->base = d->fed = frame;
    score_target_reset(d->verifier);
    // A discontinuity clears acoustic ownership, but keeps the current score.
    if (d->plan) {
        ScoreTargetPolicy policy = score_target_default_policy();
        policy.presence_threshold = score_target_v2_presence_threshold;
        policy.fresh_threshold = score_target_v2_fresh_threshold;
        score_target_bind(d->verifier, d->plan, ++d->revision, 2, &score_target_v2_heads, &policy);
    }
}

static bool feed(FreshDyad *d, const float *ring, int cap, uint64_t end, bool gate,
                 ScoreTargetFrameCallback callback, void *ctx) {
    if (end < d->fed || end - d->fed > (uint64_t)cap) return false;
    while (d->fed < end) {
        size_t start = d->fed % cap;
        uint64_t n = end - d->fed;
        if (n > cap-start) n = cap-start;
        if (!score_target_feed(d->verifier, ring + start, n, gate, callback, ctx)) return false;
        d->fed += n;
    }
    return true;
}

void fresh_dyad_target(FreshDyad *d, const int *midis, int count, const float *ring, int cap, uint64_t total) {
    if (!d) return;
    ScoreTargetPlan *next = count == 2 ? score_target_plan_create(d->rate, midis, 2, true) : NULL;
    if (!next) {
        score_target_reset(d->verifier);
        score_target_plan_destroy(d->plan);
        d->plan = NULL;
        return;
    }
    if (!d->plan || total < d->fed || total - d->fed > (uint64_t)cap) {
        score_target_reset(d->verifier);
        // Warm up the source FFT and pre-attack snapshots with real, already
        // available samples. The revision binds only after this history.
        uint64_t history = cap < 6144 ? (uint64_t)cap : 6144;
        uint64_t start = total > history ? total-history : 0;
        d->base = d->fed = start < d->clean ? d->clean : start;
    }
    bool ready = feed(d, ring, cap, total, false, NULL, NULL);
    ScoreTargetPolicy policy = score_target_default_policy();
    policy.presence_threshold = score_target_v2_presence_threshold;
    policy.fresh_threshold = score_target_v2_fresh_threshold;
    if (!ready || !score_target_bind(d->verifier, next, ++d->revision, 2, &score_target_v2_heads, &policy)) {
        score_target_reset(d->verifier);
        score_target_plan_destroy(next);
        next = NULL;
    }
    score_target_plan_destroy(d->plan);
    d->plan = next;
}

typedef struct { FreshDyad *detector; AcousticVoicingHit *hit; } Publication;
static void observe(void *ctx, ScoreTargetVerifier *verifier, uint64_t frontier) {
    Publication *p = ctx;
    if (p->hit->count) return;
    ScoreTargetReadout result;
    if (!score_target_readout(verifier, &result) || !result.attack) return;
    AcousticVoicingHit *hit = p->hit;
    const int32_t *midis = score_target_plan_midis(p->detector->plan);
    for (unsigned i=0; i<2; ++i) {
        // A whole-dyad posterior alone cannot earn either string. Only credit
        // voices that grew on this attack and contributed independently.
        if (result.features.voice_onset_support[i] >= .03f && result.features.voice_loo_delta[i] > .0025f)
            hit->midis[hit->count++] = midis[i];
    }
    hit->origin = p->detector->base + result.attack_source_frame;
    hit->last_frame = p->detector->base + frontier - 1;
    hit->score = result.fresh_probability;
}

bool fresh_dyad_poll(FreshDyad *d, const float *ring, int cap, uint64_t total, bool gate, AcousticVoicingHit *hit) {
    if (!d || !d->plan || !hit || !ring || cap <= 0) return false;
    *hit = (AcousticVoicingHit){0};
    Publication publication = {d, hit};
    return feed(d, ring, cap, total, gate, observe, &publication) && hit->count > 0;
}
