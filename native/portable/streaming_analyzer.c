#include "streaming_analyzer.h"
#include "low_legato_witness.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

enum { RING_SIZE = 16384, HOP = 256, TUNING_WINDOW = 8192 };
static const int attack_sizes[] = {512, 1024, 2048};

// At 60 ms minimum onset spacing, at most two preceding attacks remain in
// the unchanged 160 ms confirmation horizon. These contexts retain only
// growth already established before the next attack; no later candidate can
// enter them and no old component is relabeled with the current onset ID.
typedef struct {
    bool valid, changed, emitted;
    int onset_id, revision, primary;
    double onset, available, first_recognition, recognition_host, pitch_after_onset;
    const char *method;
    bool eligible[PROBE_POLY_CANDIDATES], attacked[PROBE_POLY_CANDIDATES];
    double baseline[PROBE_POLY_CANDIDATES];
    StreamingAttackEvidence evidence[PROBE_POLY_CANDIDATES];
    StreamingAttackEvidence partial_evidence[PROBE_POLY_CANDIDATES];
    double observed_until;
    PortableTechniqueResult technique;
    const char *profile;
    bool model_supported[PROBE_POLY_CANDIDATES], model_available;
    bool shared_qualified[PROBE_POLY_CANDIDATES];
    int model_base;
    CausalPitchResult model;
    double model_source_host;
    int model_rejected_midis[PROBE_POLY_NOTES], model_rejected_count;
    int explanatory_midis[PROBE_POLY_NOTES], explanatory_count;
    StreamingModelRefinement model_refinement;
} PendingAttack;

struct StreamingAnalyzer {
    bool protected_refit_enabled, early_poly_confirm_enabled;
    double rate;
    int causal_midi, causal_frames;
    double causal_cents;
    const char *last_onset_method;
    int window, cursor, since_pitch, pitch_counter, discontinuities;
    uint64_t total, causal_epoch;
    LowLegatoStream *low_legato;
    PhaseHarmonic *phase_legato;
    BendPair *bend_pair;
    bool bend_pair_armed;
    int bend_pair_revision;
    uint64_t low_legato_fed, low_legato_epoch;
    GuitarAttackBank *guitar_bank;
    uint64_t bank_epoch, bank_fed_total;
    double bank_threshold;
    ScorePointTracker *score_points;
    AcousticVoicing *voicing;
    StreamingVoicingCallback voicing_callback;
    JointDyad *joint_dyad;
    FreshDyad *fresh_dyad;
    TrebleScore *treble_score;
    StreamingJointDyadCallback joint_callback;
    uint64_t score_epoch, score_fed;
    int score_revision;
    StreamingScorePointCallback score_callback;
    void *score_context;
    StreamingPublicOnsetCallback public_callback;
    void *public_context;
    StreamingGuitarAttackCallback bank_callback;
    void *bank_context;
    float ring[RING_SIZE], scratch[RING_SIZE];
    double sample_times[RING_SIZE], available_times[RING_SIZE];
    ProbeDSP *pitch_dsp, *tuning_dsp, *attack_dsp[3], *fast_dsp, *poly_dsp;
    ProbeDSP *alternate_fast_dsp, *alternate_poly_dsp;
    PortableNoiseGate gate;
    PortableOnsetDetector onset;
    StreamingClock clock;
    void *clock_context;
    bool chords_enabled, tuning_enabled, extended, awaiting_pitch, has_pitch;
    double last_time, last_onset, last_available, recognition_latency, sample_latency;
    double recognition_host, first_recognition_host, pitch_after_onset;
    double recognition_times[100];
    int recognition_ids[100];
    int recognition_count;
    int onset_id, recognition_revision, recognition_midi, valid_frames, last_midi, gate_midi;
    int foreground_midi, foreground_frames, previous_foreground, pre_attack_midi, periodic_midi;
    double fast_levels[PROBE_POLY_CANDIDATES], baseline[PROBE_POLY_CANDIDATES];
    double long_levels[PROBE_POLY_CANDIDATES], long_baseline[PROBE_POLY_CANDIDATES];
    int growth_frames[PROBE_POLY_CANDIDATES], long_growth_frames[PROBE_POLY_CANDIDATES];
    int poly_frames[PROBE_POLY_CANDIDATES];
    bool attacked[PROBE_POLY_CANDIDATES];
    int attack_notes[PROBE_POLY_CANDIDATES], attack_count;
    StreamingVoice voices[PROBE_POLY_NOTES];
    StreamingVoice recovered_output[PROBE_POLY_NOTES];
    int recovered_output_count;
    int voice_count, active[PROBE_POLY_NOTES], active_count;
    ProbePoly fast_poly;
    bool input_display, bins_enabled;
    ProbeLineSpectrum *line_spectrum;
    double fast_ms, poly_ms;
    double fast_observed_host;
    uint64_t fast_source_end_frame;
    int slide_pair_span;
    bool has_slide_pair;
    ProbeSlidePair slide_pair;
    int actual_window, tuning_frames, tuning_midi, tuning_stable_frames;
    double tuning_cents;
    StreamingTuning tuning;
    StreamingChord chord;
    StreamingPitch latest;
    PendingAttack pending[2];
    StreamingAttackEvidence evidence[PROBE_POLY_CANDIDATES];
    StreamingAttackEvidence partial_evidence[PROBE_POLY_CANDIDATES];
    double partial_baseline[PROBE_POLY_CANDIDATES];
    uint64_t partial_onset_frame;
    bool partial_onset_valid;
    double evidence_observed_until, high_attack_frequency;
    double fast_motion_frequency, fast_motion_time;
    bool polyphonic_attack;
    const char *analysis_profile;
    PortableTechniqueDetector technique;
    uint64_t technique_fed_total;
    CausalPitchTracker *model;
    CausalPitchResult model_result;
    uint64_t model_epoch, model_fed_total, model_end_total;
    double model_source_host;
    int model_positive_rows[88], model_negative_rows[88], attack_model_rows[88];
    int model_rejected_midis[PROBE_POLY_NOTES], model_rejected_count;
    double model_raw_first_seen[PROBE_POLY_CANDIDATES];
    int raw_poly_frames[PROBE_POLY_CANDIDATES];
    int stable_support_frames[PROBE_POLY_CANDIDATES];
    GGVoiceReliability output_reliability;
    GGVibrationState vibration;
    bool verify_vibration;
    bool output_suppressed[88];
    StreamingModelRefinement model_refinement;
};

static int minimum(const StreamingAnalyzer *a) { return a->extended ? 24 : 40; }
static int candidates(const StreamingAnalyzer *a) { return a->extended ? 77 : 49; }
static bool in_range(const StreamingAnalyzer *a, int midi) {
    return midi >= minimum(a) && midi < minimum(a) + candidates(a);
}
static double now(const StreamingAnalyzer *a) { return a->clock(a->clock_context); }
static void reset_low_legato(StreamingAnalyzer *a) {
    if (!a->low_legato) return;
    low_legato_stream_reset(a->low_legato, a->total);
    a->low_legato_fed = a->total;
    ++a->low_legato_epoch;
    a->latest.low_legato_observation_count = 0;
}

typedef struct {
    const StreamingAnalyzer *analyzer;
    StreamingLowLegatoObservation observations[STREAMING_LOW_LEGATO_ROWS];
    int count;
} LowLegatoBatch;

static void record_low_legato(void *context, uint64_t begin, uint64_t end,
                              const LowLegatoObservation *value, bool qualified) {
    LowLegatoBatch *batch = context;
    const StreamingAnalyzer *a = batch->analyzer;
    if (!qualified || begin >= end || end > a->total || a->total - begin > RING_SIZE) return;
    // Frame frontiers are exclusive. As for other observations, use the
    // actual capture time of their last sample, never the delivery clock.
    double first = a->sample_times[begin % RING_SIZE], last = a->sample_times[(end - 1) % RING_SIZE];
    if (!isfinite(first) || !isfinite(last) || first <= 0 || first >= last || last > a->last_time) return;
    if (batch->count == STREAMING_LOW_LEGATO_ROWS) {
        --batch->count;
        memmove(batch->observations, batch->observations + 1, batch->count * sizeof(*batch->observations));
    }
    batch->observations[batch->count++] = (StreamingLowLegatoObservation){
        value->midi, value->odd_partials, first, last, value->support, value->margin, value->periodicity
    };
}

static void feed_low_legato(StreamingAnalyzer *a, LowLegatoBatch *batch, bool previously_open) {
    bool listening = a->gate.is_open && !a->gate.calibrating;
    if (!previously_open || !listening) {
        // On opening, the preceding block was still behind the closed gate.
        if (listening != previously_open) reset_low_legato(a);
        return;
    }
    while (a->low_legato_fed < a->total) {
        size_t cursor = a->low_legato_fed % RING_SIZE;
        size_t count = a->total - a->low_legato_fed;
        if (count > RING_SIZE - cursor) count = RING_SIZE - cursor;
        low_legato_stream_push(a->low_legato, a->ring + cursor, (unsigned)count,
                               a->low_legato_fed, record_low_legato, batch);
        a->low_legato_fed += count;
    }
}

static void clear_refinement(StreamingModelRefinement *r) {
    memset(r, 0, sizeof(*r)); r->fit = r->raw_coverage = r->coverage = -1; r->veto_midi = -1;
}
static void reset_tuning(StreamingAnalyzer *a) {
    a->tuning_frames = 0; a->tuning_midi = -1; a->tuning_stable_frames = 0;
    a->tuning_cents = 0; memset(&a->tuning, 0, sizeof(a->tuning));
}
static void clear_chord(StreamingAnalyzer *a) {
    memset(&a->chord, 0, sizeof(a->chord)); a->chord.root = -1;
}
static void clear_spectral(StreamingAnalyzer *a) {
    gg_voice_reliability_reset(&a->output_reliability);
    memset(a->output_suppressed, 0, sizeof(a->output_suppressed));
    a->recovered_output_count = 0;
    memset(a->partial_evidence, 0, sizeof(a->partial_evidence)); a->partial_onset_valid = false;
    memset(a->attack_model_rows, 0, sizeof(a->attack_model_rows)); a->model_rejected_count = 0;
    for (int i = 0; i < PROBE_POLY_CANDIDATES; ++i) a->model_raw_first_seen[i] = NAN;
    clear_refinement(&a->model_refinement);
    memset(a->raw_poly_frames, 0, sizeof(a->raw_poly_frames));
    memset(a->stable_support_frames, 0, sizeof(a->stable_support_frames));
    a->fast_motion_frequency = 0; a->fast_motion_time = -INFINITY;
    a->fast_observed_host = 0; a->fast_source_end_frame = 0;
    memset(&a->latest.lead_observation, 0, sizeof(a->latest.lead_observation));
    a->latest.lead_observation.source = "none";
    memset(a->pending, 0, sizeof(a->pending));
    a->foreground_midi = -1; a->foreground_frames = 0; a->previous_foreground = -1;
    a->attack_count = a->voice_count = a->active_count = 0;
    for (int i = 0; i < PROBE_POLY_CANDIDATES; ++i) {
        a->growth_frames[i] = a->long_growth_frames[i] = a->poly_frames[i] = 0;
        a->attacked[i] = false;
        a->fast_levels[i] = a->baseline[i] = a->long_levels[i] = a->long_baseline[i] = -120;
    }
    memset(&a->fast_poly, 0, sizeof(a->fast_poly));
    memset(a->evidence, 0, sizeof(a->evidence));
    a->evidence_observed_until = 0; a->high_attack_frequency = 0;
    a->polyphonic_attack = false; a->analysis_profile = "balanced";
    a->fast_poly.midi_min = minimum(a); a->fast_poly.candidate_count = candidates(a);
}
static void reset_model(StreamingAnalyzer *a, uint64_t frame) {
    causal_pitch_tracker_reset(a->model);
    a->model_epoch = a->model_fed_total = a->model_end_total = frame; a->model_source_host = NAN;
    memset(&a->model_result, 0, sizeof(a->model_result)); a->model_result.silent = true;
    memset(a->model_positive_rows, 0, sizeof(a->model_positive_rows));
    memset(a->model_negative_rows, 0, sizeof(a->model_negative_rows));
    memset(a->attack_model_rows, 0, sizeof(a->attack_model_rows));
    a->model_rejected_count = 0;
    for (int i = 0; i < PROBE_POLY_CANDIDATES; ++i) a->model_raw_first_seen[i] = NAN;
    a->latest.causal_model = a->model_result; a->latest.model_available = false;
    a->latest.model_source_host_seconds = 0; a->latest.model_row_age_ms = -1; a->latest.model_rejected_count = 0;
    clear_refinement(&a->model_refinement); a->latest.model_refinement = a->model_refinement;
}
static void reset_recognition(StreamingAnalyzer *a) {
    reset_low_legato(a);
    phase_harmonic_interrupt(a->phase_legato, a->total);
    bend_pair_interrupt(a->bend_pair, a->total);
    guitar_attack_bank_reset(a->guitar_bank);
    a->bank_epoch = a->bank_fed_total = a->total;
    a->causal_midi = -1;
    a->causal_frames = 0;
    a->causal_cents = 0;
    a->causal_epoch = a->total;
    a->last_onset_method = "none";
    a->last_onset = a->last_available = NAN; a->awaiting_pitch = false;
    a->pitch_after_onset = 0; a->valid_frames = 0; a->last_midi = -1;
    a->recognition_latency = a->sample_latency = -1; a->recognition_midi = -1;
    a->recognition_host = a->first_recognition_host = 0; a->recognition_revision = 0;
    a->gate_midi = a->foreground_midi = a->previous_foreground = a->pre_attack_midi = a->periodic_midi = -1;
    a->foreground_frames = 0; clear_spectral(a);
    reset_model(a, a->total);
    technique_detector_reset(&a->technique, 0); a->technique_fed_total = a->total;
}
static void reset_score_history(StreamingAnalyzer *a) {
    score_point_reset(a->score_points);
    acoustic_voicing_reset(a->voicing, a->total);
    joint_dyad_reset(a->joint_dyad, a->total);
    fresh_dyad_reset(a->fresh_dyad, a->total);
    treble_score_reset(a->treble_score, a->total);
    a->score_epoch = a->score_fed = a->total;
}

static void reset_history(StreamingAnalyzer *a) {
    a->total = 0; a->cursor = a->since_pitch = a->pitch_counter = 0;
    reset_score_history(a);
    portable_onset_init(&a->onset); memset(&a->latest, 0, sizeof(a->latest)); a->has_pitch = false;
    reset_recognition(a); reset_tuning(a); clear_chord(a);
}
static void copy_ring(const StreamingAnalyzer *a, size_t start, size_t count, float *destination) {
    size_t first = count < RING_SIZE - start ? count : RING_SIZE - start;
    memcpy(destination, a->ring + start, first * sizeof(*destination));
    if (first < count)
        memcpy(destination + first, a->ring, (count - first) * sizeof(*destination));
}

static void copy_window(StreamingAnalyzer *a, int count) {
    int available = a->total < (uint64_t)count ? (int)a->total : count;
    int zeros = count - available;
    if (zeros > 0) memset(a->scratch, 0, zeros * sizeof(*a->scratch));
    copy_ring(a, (a->cursor - available + RING_SIZE) % RING_SIZE, available, a->scratch + zeros);
}
static void feed_model(StreamingAnalyzer *a) {
    if (!a->model) { a->model_fed_total = a->total; return; }
    uint64_t clean_start = a->model_fed_total;
    for (uint64_t frame = a->model_fed_total; frame < a->total; ++frame)
        if (!isfinite(a->sample_times[frame % RING_SIZE]) || !isfinite(a->available_times[frame % RING_SIZE])) clean_start = frame + 1;
    if (clean_start > a->model_fed_total) reset_model(a, clean_start);
    while (a->model_fed_total < a->total) {
        size_t position = a->model_fed_total % RING_SIZE, count = a->total - a->model_fed_total;
        if (count > RING_SIZE - position) count = RING_SIZE - position;
        causal_pitch_tracker_feed(a->model, a->ring + position, count); a->model_fed_total += count;
    }
    const CausalPitchResult *row = causal_pitch_tracker_result(a->model);
    if (!row || row->rows <= a->model_result.rows) return;
    uint64_t end = a->model_epoch + row->source_last_frame + 1;
    if (end <= a->model_epoch || end > a->total || a->total - end >= RING_SIZE) { a->model_source_host = NAN; return; }
    a->model_result = *row; a->model_end_total = end; a->model_source_host = a->sample_times[(end - 1) % RING_SIZE];
    for (int i = 0; i < 88; ++i) {
        bool positive = !row->silent && row->logits[i] >= 0;
        a->model_positive_rows[i] = positive ? (a->model_positive_rows[i] < 100 ? a->model_positive_rows[i] + 1 : 100) : 0;
        a->model_negative_rows[i] = positive ? 0 : (a->model_negative_rows[i] < 100 ? a->model_negative_rows[i] + 1 : 100);
        if (a->model_source_host >= a->last_onset)
            a->attack_model_rows[i] = positive ? (a->attack_model_rows[i] < 100 ? a->attack_model_rows[i] + 1 : 100) : 0;
    }
}

static void emit_public_onset(void *ctx, int midi, float onset, float presence, uint64_t estimate, uint64_t last) {
    StreamingAnalyzer *a = ctx;
    uint64_t origin = a->model_epoch + estimate, observed = a->model_epoch + last;
    if (observed >= a->total || origin > observed || a->total - origin > RING_SIZE) return;
    a->public_callback(a->public_context, a->discontinuities, midi, onset, presence, a->sample_times[origin % RING_SIZE],
                       a->sample_times[observed % RING_SIZE], a->available_times[observed % RING_SIZE], now(a));
}

// A target change may arrive between hops. Deliver pending input against its original target.
static void feed_score_points(StreamingAnalyzer *a, bool publish) {
    while (a->score_fed < a->total) {
        int cursor = (int)(a->score_fed % RING_SIZE);
        int count = (int)(a->total - a->score_fed);
        if (count > RING_SIZE - cursor) count = RING_SIZE - cursor;
        if (count > 256) count = 256;
        ScorePointEvidence e;
        bool emitted = score_point_feed(a->score_points, a->ring + cursor, count,
                                        publish && a->gate.is_open && !a->gate.calibrating, &e);
        a->score_fed += count;
        if (!publish || !emitted) continue;
        uint64_t observed = a->score_epoch + e.last_frame;
        if (e.age_frames < 0 || (uint64_t)e.age_frames > e.last_frame || observed >= a->total ||
            a->total - (observed - (uint64_t)e.age_frames) > RING_SIZE) continue;
        int origin = (int)((observed - (uint64_t)e.age_frames) % RING_SIZE);
        a->score_callback(a->score_context, a->score_revision, a->discontinuities, a->sample_times[origin],
                          a->sample_times[observed % RING_SIZE], a->available_times[observed % RING_SIZE], now(a), &e);
    }
}

void streaming_analyzer_set_slide_pair_span(StreamingAnalyzer *a, int span) {
    if (a) a->slide_pair_span = span;
}

bool streaming_analyzer_set_score_points(StreamingAnalyzer *a, int revision, const int *midis, int count,
                                        StreamingScorePointCallback cb, void *ctx) {
    if (!a || revision <= a->score_revision) return a != NULL;
    if (count && !a->score_points && !(a->score_points = score_point_create(a->rate))) return false;
    if (a->score_callback) feed_score_points(a, true);
    a->voicing_callback = NULL;
    a->joint_callback = NULL;
    if (!a->score_callback || !count) {
        score_point_reset(a->score_points);
        a->score_epoch = a->score_fed = a->total;
    }
    if (!a->score_callback && count) {
        // Pre-roll the actual signal through the complete analysis window and eight
        // prior hops. The following target call places the admission boundary after it.
        const uint64_t history = 4096 + 8 * 256;
        a->score_epoch = a->score_fed = a->total > history ? a->total - history : 0;
        score_point_target(a->score_points, midis, count);
        feed_score_points(a, false);
    }
    score_point_target(a->score_points, midis, count);
    a->score_revision = revision; a->score_callback = count ? cb : NULL; a->score_context = ctx;
    return true;
}

bool streaming_analyzer_set_voicing(StreamingAnalyzer *a, const int *midis, int count, int root_pc,
                                    StreamingVoicingCallback callback) {
    if (!a) return false;
    if (count >= 1 && !a->voicing) a->voicing = acoustic_voicing_create(a->rate);
    acoustic_voicing_target(a->voicing, midis, count, root_pc, a->total);
    if (count == 2 && !a->fresh_dyad) a->fresh_dyad = fresh_dyad_create(a->rate);
    fresh_dyad_target(a->fresh_dyad, midis, count, a->ring, RING_SIZE, a->total);
    treble_score_target(a->treble_score, NULL, 0, a->ring, RING_SIZE, a->total);
    a->voicing_callback = count >= 1 ? callback : NULL;
    return count < 1 || a->voicing != NULL;
}

bool streaming_analyzer_set_upper_string_expert(StreamingAnalyzer *a, const int *midis, int count, bool enabled) {
    if (!a) return false;
    if (enabled && count == 1 && !a->treble_score) a->treble_score = treble_score_create(a->rate);
    treble_score_target(a->treble_score, midis, enabled ? count : 0, a->ring, RING_SIZE, a->total);
    return !enabled || count != 1 || a->treble_score != NULL;
}

void streaming_analyzer_set_joint_dyad(StreamingAnalyzer *a, const int *midis, int count,
                                       StreamingJointDyadCallback callback) {
    if (!a) return;
    if (count == 2 && !a->joint_dyad) a->joint_dyad = joint_dyad_create(a->rate);
    joint_dyad_target(a->joint_dyad, midis, count, a->total);
    a->joint_callback = count == 2 && a->joint_dyad ? callback : NULL;
}

static void publish_joint_dyad(StreamingAnalyzer *a) {
    JointDyadHit hit;
    if (!joint_dyad_poll(a->joint_dyad, a->ring, RING_SIZE, a->total,
                         a->gate.is_open && !a->gate.calibrating, &hit)) return;
    int last = (int)(hit.last_frame % RING_SIZE);
    a->joint_callback(a->score_context, a->score_revision, a->discontinuities,
        a->sample_times[hit.origin % RING_SIZE], a->sample_times[last], a->available_times[last], now(a), &hit);
}

static void publish_voicing_hit(StreamingAnalyzer *a, const AcousticVoicingHit *hit, const char *path) {
    int last = (int)(hit->last_frame % RING_SIZE);
    a->voicing_callback(a->score_context, a->score_revision, a->discontinuities,
        a->sample_times[hit->origin % RING_SIZE], a->sample_times[last], a->available_times[last], now(a), path, hit);
}

static void publish_voicing(StreamingAnalyzer *a) {
    AcousticVoicingHit hit;
    bool gate = a->gate.is_open && !a->gate.calibrating;
    if (acoustic_voicing_poll_game(a->voicing, a->ring, RING_SIZE, a->total, gate, &hit)) {
        int route = acoustic_voicing_last_route(a->voicing);
        const char *path = route == 5 ? "recovered_dyad" : route == 4 ? "harmonic_attack" :
                           route == 3 ? "single_change" : route == 2 ? "voicing_change" :
                           (hit.onset_id == 0 ? "spectral_repick" : "acoustic_soft");
        publish_voicing_hit(a, &hit, path);
    }
    if (fresh_dyad_poll(a->fresh_dyad, a->ring, RING_SIZE, a->total, gate, &hit))
        publish_voicing_hit(a, &hit, "fresh_dyad");
    if (treble_score_poll(a->treble_score, a->ring, RING_SIZE, a->total, gate, &hit))
        publish_voicing_hit(a, &hit, "treble_single");
}

bool streaming_analyzer_observe_public_onsets(StreamingAnalyzer *a, StreamingPublicOnsetCallback cb, void *ctx) {
    if (!a || !a->model) return false;
    a->public_callback = cb; a->public_context = ctx;
    causal_pitch_tracker_observe_onsets(a->model, cb ? emit_public_onset : NULL, cb ? a : NULL);
    return true;
}

static void emit_guitar_bank_attack(void *ctx, const GuitarBankAttack *event) {
    StreamingAnalyzer *a = ctx;
    uint64_t origin = a->bank_epoch + event->estimate_frame;
    uint64_t observed = a->bank_epoch + event->source_last_frame;
    if (observed >= a->total || origin > observed || a->total - origin > RING_SIZE) return;
    a->bank_callback(a->bank_context, event->midi, event->confidence, a->sample_times[origin % RING_SIZE],
                     a->sample_times[observed % RING_SIZE], a->available_times[observed % RING_SIZE]);
}

static void feed_guitar_bank(StreamingAnalyzer *a) {
    uint64_t clean = a->bank_fed_total;
    for (uint64_t i = a->bank_fed_total; i < a->total; ++i)
        if (!isfinite(a->sample_times[i % RING_SIZE]) || !isfinite(a->available_times[i % RING_SIZE])) clean = i + 1;
    if (clean != a->bank_fed_total) {
        a->bank_epoch = a->bank_fed_total = clean;
        guitar_attack_bank_reset(a->guitar_bank);
    }
    while (a->bank_fed_total < a->total) {
        size_t offset = a->bank_fed_total % RING_SIZE, count = a->total - a->bank_fed_total;
        if (count > RING_SIZE - offset) count = RING_SIZE - offset;
        guitar_attack_bank_feed(a->guitar_bank, a->ring + offset, count, a->bank_threshold, emit_guitar_bank_attack, a);
        a->bank_fed_total += count;
    }
}

bool streaming_analyzer_observe_guitar_attacks(StreamingAnalyzer *a, double confidence,
    StreamingGuitarAttackCallback callback, void *context) {
    if (!a || (callback && (!isfinite(confidence) || confidence < 0 || confidence > 1))) return false;
    GuitarAttackBank *replacement = callback ? guitar_attack_bank_create(a->rate) : NULL;
    if (callback && !replacement) return false;
    guitar_attack_bank_destroy(a->guitar_bank);
    a->guitar_bank = replacement; a->bank_epoch = a->bank_fed_total = a->total;
    a->bank_threshold = confidence; a->bank_callback = callback; a->bank_context = context;
    return true;
}
static bool model_available(const StreamingAnalyzer *a, double time) {
    return a->model_result.rows > 0 && isfinite(a->model_source_host) && isfinite(time) &&
        a->model_source_host <= time && time - a->model_source_host <= .040;
}
static bool model_supports_attack(const StreamingAnalyzer *a, int midi, double time) {
    return midi >= 21 && midi <= 108 && model_available(a, time) && !a->model_result.silent &&
        a->model_source_host >= a->last_onset && a->attack_model_rows[midi - 21] >= 2 && a->model_result.logits[midi - 21] >= 0;
}
static bool model_supports_upper(StreamingAnalyzer *a, int midi, int base, double time) {
    if (!(midi > base && in_range(a, base) && model_supports_attack(a, midi, time) && model_supports_attack(a, base, time) &&
        a->model_end_total >= 2048 && a->total >= a->model_end_total && a->total - a->model_end_total + 2048 <= RING_SIZE &&
        a->model_source_host - a->last_onset >= 2048 / a->rate)) return false;
    // Model positivity alone also splits dominant even partials. Preserve the
    // ambiguity when the lower f0 is >6 dB below the shared upper frequency.
    // This acoustic check ends at the same model row, including for pending IDs.
    int begin = (int)((a->model_end_total - 2048) % RING_SIZE);
    copy_ring(a, begin, 2048, a->scratch);
    double lower = probe_tone_amplitude(a->scratch, 2048, a->rate, 440 * pow(2, (base - 69) / 12.0));
    double upper = probe_tone_amplitude(a->scratch, 2048, a->rate, 440 * pow(2, (midi - 69) / 12.0));
    return lower >= .0003 && lower >= upper * .5;
}
static bool model_rejects_harmonic(const StreamingAnalyzer *a, ProbePolyNote voice, const ProbePoly *poly, double time) {
    int midi = voice.midi;
    if (midi < 21 || midi > 108 || !in_range(a, midi) ||
        !(time - a->model_raw_first_seen[midi - minimum(a)] >= .080) || !model_available(a, time) || a->model_result.silent ||
        a->model_negative_rows[midi - 21] < 3) return false;
    for (int j = 0; j < poly->count; ++j) {
        int base = poly->notes[j].midi;
        if (base >= midi || base < 21 || base > 108 || a->model_positive_rows[base - 21] < 2) continue;
        double ratio = pow(2, (midi - base) / 12.0), harmonic = round(ratio);
        if (harmonic >= 2 && harmonic <= 12 && fabs(1200 * log2(ratio / harmonic)) < 35) return true;
    }
    return false;
}
static ProbePoly refine_polyphony(StreamingAnalyzer *a, ProbePoly raw, int count, double time) {
    StreamingModelRefinement *r = &a->model_refinement;
    clear_refinement(r); r->raw_fit = raw.explained_ratio; r->source_host_seconds = time; r->window_ms = 1000.0 * count / a->rate;
    for (int i = 0; i < candidates(a); ++i) {
        bool present = false;
        for (int j = 0; j < raw.count; ++j) if (raw.notes[j].midi == i + minimum(a)) present = true;
        if (!present) { a->model_raw_first_seen[i] = NAN; a->raw_poly_frames[i] = 0; }
        else {
            if (!isfinite(a->model_raw_first_seen[i])) a->model_raw_first_seen[i] = time;
            ++a->raw_poly_frames[i];
        }
    }
    if (!model_available(a, time) || a->model_result.silent) return raw;
    double age = time - a->last_onset;
    bool attack = age >= 0 && age <= (a->extended ? .160 : .080);
    int32_t prior[PROBE_POLY_NOTES]; int prior_count = 0;
    int32_t protected_midis[PROBE_POLY_NOTES]; int protected_count = 0;
    for (int midi = minimum(a); midi < minimum(a) + candidates(a); ++midi)
        if (a->model_positive_rows[midi - 21] >= 2 && (!attack || a->attack_model_rows[midi - 21] >= 2)) {
            if (prior_count == PROBE_POLY_NOTES) return raw;
            prior[prior_count++] = midi;
        }
    if (!prior_count) return raw;
    r->prior_count = prior_count;
    for (int i = 0; i < prior_count; ++i) r->prior_midis[i] = prior[i];
    // Raw and hypothesis always see the same current, fully consumed PCM.
    copy_window(a, count);
    for (int j = 0; j < raw.count; ++j) {
        ProbePolyNote v = raw.notes[j]; bool included = false, shadow = false;
        for (int k = 0; k < prior_count; ++k) {
            if (v.midi == prior[k]) included = true;
            double ratio = pow(2, (v.midi - prior[k]) / 12.0), harmonic = round(ratio);
            if (harmonic >= 2 && harmonic <= 8 && fabs(1200 * log2(ratio / harmonic)) < 35) shadow = true;
        }
        if (included || shadow || v.confidence < .5 || v.level_db < portable_gate_effective_db(&a->gate) - 3 || v.harmonic_support < 2) continue;
        double center = probe_tone_amplitude(a->scratch, (uint32_t)count, a->rate, v.frequency), half_bin = a->rate / count * .5;
        double left = probe_tone_amplitude(a->scratch, (uint32_t)count, a->rate, v.frequency - half_bin);
        double right = probe_tone_amplitude(a->scratch, (uint32_t)count, a->rate, v.frequency + half_bin);
        if (center > fmax(.0003, pow(10, raw.rms_db / 20) * .035) && center > fmax(left, right)) {
            // Keep the first old veto on every raw fallback; only an accepted
            // hypothesis below is allowed to clear this consumer permission.
            if (r->veto_midi < 0) r->veto_midi = v.midi;
            // Existing periodic growth requires real samples before the onset.
            if (attack && a->total < (uint64_t)(age * a->rate) + 2048) { return raw; }
            if (!a->protected_refit_enabled) { return raw; }
            if (prior_count == PROBE_POLY_NOTES) { return raw; }
            protected_midis[protected_count++] = v.midi;
            prior[prior_count++] = v.midi;
        }
    }
    // Only the former whole-raw veto opens additional raw-voice protection.
    if (protected_count) for (int j = 0; j < raw.count; ++j) {
        ProbePolyNote v = raw.notes[j]; bool included = false, shadow = false;
        for (int k = 0; k < prior_count; ++k) {
            if (v.midi == prior[k]) included = true;
            double ratio = pow(2, (v.midi - prior[k]) / 12.0), harmonic = round(ratio);
            if (harmonic >= 2 && harmonic <= 8 && fabs(1200 * log2(ratio / harmonic)) < 35) shadow = true;
        }
        if (included) continue;
        bool preserve = v.midi >= 21 && v.midi <= 108 && a->model_result.logits[v.midi - 21] >= 0 &&
            (!attack || a->model_source_host >= a->last_onset);
        if (!preserve && v.harmonic_support == 1 && v.level_db >= portable_gate_effective_db(&a->gate) - 3 && !shadow) {
            double center = probe_tone_amplitude(a->scratch, (uint32_t)count, a->rate, v.frequency), half_bin = a->rate / count * .5;
            double left = probe_tone_amplitude(a->scratch, (uint32_t)count, a->rate, v.frequency - half_bin);
            double right = probe_tone_amplitude(a->scratch, (uint32_t)count, a->rate, v.frequency + half_bin);
            preserve = center > fmax(.0003, pow(10, raw.rms_db / 20) * .035) && center > fmax(left, right);
        }
        if (preserve) {
            if (prior_count == PROBE_POLY_NOTES) { return raw; }
            protected_midis[protected_count++] = v.midi; prior[prior_count++] = v.midi;
        }
    }
    // Swift sorts the final union before fitting/recovery.
    for (int i = 1; i < prior_count; ++i) {
        int32_t value = prior[i]; int j = i;
        while (j > 0 && prior[j - 1] > value) { prior[j] = prior[j - 1]; --j; }
        prior[j] = value;
    }
    r->prior_count = prior_count;
    for (int i = 0; i < prior_count; ++i) r->prior_midis[i] = prior[i];
    ProbePoly hypothesis = probe_polyphonic_refine_protected(a->poly_dsp, a->scratch, a->rate,
        portable_gate_analysis_threshold_db(&a->gate), prior, (uint32_t)prior_count, protected_midis, (uint32_t)protected_count);
    for (int i = 0; i < protected_count; ++i) {
        const ProbePolyNote *before = NULL, *after = NULL;
        for (int j = 0; j < raw.count; ++j) if (raw.notes[j].midi == protected_midis[i]) before = raw.notes + j;
        for (int j = 0; j < hypothesis.count; ++j) if (hypothesis.notes[j].midi == protected_midis[i]) after = hypothesis.notes + j;
        if (!before || !after || after->amplitude < before->amplitude * (1 - 1e-12) ||
            after->confidence < fmin(before->confidence, .7)) { return raw; }
    }
    int counter_veto = probe_polyphonic_counter_veto(&raw, &hypothesis, protected_midis, (uint32_t)protected_count);
    if (counter_veto >= 0) { return raw; }
    r->fit = hypothesis.explained_ratio;
    bool fixed = r->fit >= .90 && r->raw_fit - r->fit <= .03;
    if (!fixed) {
        int32_t raw_midis[PROBE_POLY_NOTES];
        if (!raw.count) return raw;
        for (int j = 0; j < raw.count; ++j) raw_midis[j] = raw.notes[j].midi;
        r->coverage = probe_polyphonic_coverage(a->poly_dsp, a->scratch, a->rate, portable_gate_analysis_threshold_db(&a->gate), prior, (uint32_t)prior_count);
        r->raw_coverage = probe_polyphonic_coverage(a->poly_dsp, a->scratch, a->rate, portable_gate_analysis_threshold_db(&a->gate), raw_midis, (uint32_t)raw.count);
        if (!(r->coverage >= .90 && r->raw_coverage - r->coverage <= .03)) return raw;
        r->coverage_used = true;
    }
    if (!hypothesis.count) return raw;
    r->veto_midi = -1;
    r->applied = true;
    return hypothesis;
}
static void recover_stable_voices(StreamingAnalyzer *a, const ProbePoly *original, double time) {
    probe_poly_frame_begin(a->poly_dsp);
    a->recovered_output_count = 0;
    bool observed[PROBE_POLY_CANDIDATES] = {0};
    for (int j = 0; j < a->voice_count; ++j) {
        int index = a->voices[j].note.midi - minimum(a);
        observed[index] = true; ++a->stable_support_frames[index];
    }
    StreamingModelRefinement *r = &a->model_refinement;
    if (!r->applied || !r->prior_count || !model_available(a, time) || a->model_result.silent) goto finish;
    int32_t prior[PROBE_POLY_NOTES], raw[PROBE_POLY_NOTES];
    for (int j = 0; j < r->prior_count; ++j) prior[j] = r->prior_midis[j];
    for (int j = 0; j < original->count; ++j) raw[j] = original->notes[j].midi;
    copy_window(a, 4096);
    if (r->coverage < 0 && original->count) {
        r->coverage = probe_polyphonic_coverage(a->poly_dsp, a->scratch, a->rate, portable_gate_analysis_threshold_db(&a->gate), prior, r->prior_count);
        r->raw_coverage = probe_polyphonic_coverage(a->poly_dsp, a->scratch, a->rate, portable_gate_analysis_threshold_db(&a->gate), raw, original->count);
    }
    if (r->coverage < .90 || r->raw_coverage < 0 || r->raw_coverage - r->coverage > .03) goto finish;
    ProbePartialSupport support[PROBE_POLY_NOTES];
    uint32_t length = probe_polyphonic_support(a->poly_dsp, a->scratch, a->rate, portable_gate_analysis_threshold_db(&a->gate), prior, r->prior_count, support, PROBE_POLY_NOTES);
    for (uint32_t j = 0; j < length; ++j) {
        ProbePartialSupport v = support[j]; int index = v.midi - minimum(a);
        bool present = false;
        for (int k = 0; k < a->voice_count; ++k) if (a->voices[k].note.midi == v.midi) present = true;
        if (present || !in_range(a, v.midi) || !v.amplitude_measured || !v.local_peak || !v.spectral_peak ||
            v.harmonic_support < 2 || v.relative_rms_amplitude < .035 ||
            v.level_db < portable_gate_effective_db(&a->gate) - 3 || a->model_positive_rows[v.midi - 21] < 2) continue;
        // A physical partial is insufficient to split an octave stack. Keep
        // the same conservative lower-f0 observation used by attack fusion,
        // here on the complete current stable window and global model rows.
        bool ambiguous = false;
        for (int k = 0; k < r->prior_count; ++k) {
            int other = prior[k]; if (other == v.midi) continue;
            int lower = other < v.midi ? other : v.midi, upper = other > v.midi ? other : v.midi;
            double ratio = pow(2, (upper - lower) / 12.0), harmonic = round(ratio);
            if (harmonic < 2 || harmonic > 12 || fabs(1200 * log2(ratio / harmonic)) >= 35) continue;
            double low = probe_tone_amplitude(a->scratch, 4096, a->rate, 440 * pow(2, (lower - 69) / 12.0));
            double high = probe_tone_amplitude(a->scratch, 4096, a->rate, 440 * pow(2, (upper - 69) / 12.0));
            if (low < .0003 || low < high * .5) ambiguous = true;
        }
        if (ambiguous) continue;
        observed[index] = true; ++a->stable_support_frames[index];
        if (a->voice_count + a->recovered_output_count < PROBE_POLY_NOTES) {
            ProbePolyNote note = {0}; note.midi = v.midi; note.frequency = v.frequency; note.cents = v.cents;
            note.amplitude = v.amplitude; note.level_db = v.level_db; note.harmonic_support = v.harmonic_support;
            a->recovered_output[a->recovered_output_count++] = (StreamingVoice){note, a->stable_support_frames[index] >= 2, true,
                isfinite(time) ? time : 0, 1000.0 * 4096 / a->rate, a->total};
        }
    }
finish:
    probe_poly_frame_end(a->poly_dsp);
    for (int i = 0; i < candidates(a); ++i) if (!observed[i]) a->stable_support_frames[i] = 0;

}

// Recovery is an output projection. No core reader can borrow its identity,
// stability or membership; observation timestamps remain those of its long FFT.
static int unfiltered_stable_notes(const StreamingAnalyzer *a, StreamingVoice *notes) {
    int count = a->voice_count;
    memcpy(notes, a->voices, sizeof(a->voices));
    for (int j = 0; j < count; ++j)
        notes[j].stable = a->stable_support_frames[notes[j].note.midi - minimum(a)] >= 2;
    for (int j = 0; j < a->recovered_output_count && count < PROBE_POLY_NOTES; ++j)
        notes[count++] = a->recovered_output[j];
    return count;
}
// Identity evidence belongs only to the public projection. Never lend this
// output suppression to core growth, repick or pending attack explanations.
static void update_output_reliability(StreamingAnalyzer *a, double time) {
    StreamingVoice voices[PROBE_POLY_NOTES];
    int count = unfiltered_stable_notes(a, voices);
    GGVoiceReliabilityObservation observations[PROBE_POLY_NOTES];
    for (int j = 0; j < count; ++j) {
        StreamingVoice v = voices[j]; int midi = v.note.midi;
        bool protected_attack = a->attacked[midi - minimum(a)];
        for (int k = 0; k < a->attack_count; ++k) if (a->attack_notes[k] == midi) protected_attack = true;
        observations[j] = (GGVoiceReliabilityObservation){midi, a->model_positive_rows[midi - 21],
            a->model_negative_rows[midi - 21], v.stable, protected_attack,
            v.observed_host_seconds, v.source_end_frame};
    }
    uint8_t mask = gg_voice_reliability_mask(&a->output_reliability, a->model_epoch,
        observations, count, model_available(a, time), a->model_result.silent,
        a->onset_id, time - a->last_onset);
    memset(a->output_suppressed, 0, sizeof(a->output_suppressed));
    for (int j = 0; j < count; ++j) if (mask & (1U << j))
        a->output_suppressed[voices[j].note.midi - 21] = true;
}
static int project_stable_notes(const StreamingAnalyzer *a, StreamingVoice *notes) {
    int count = unfiltered_stable_notes(a, notes), written = 0;
    for (int j = 0; j < count; ++j)
        if (!a->output_suppressed[notes[j].note.midi - 21]) notes[written++] = notes[j];
    return written;
}
static int project_active_midis(const StreamingAnalyzer *a, const StreamingVoice *notes, int count, int *active) {
    int written = 0;
    for (int midi = minimum(a); midi < minimum(a) + candidates(a); ++midi)
        for (int j = 0; j < count; ++j)
            if (notes[j].note.midi == midi && notes[j].stable) active[written++] = midi;
    return written;
}

static void prepare(StreamingAnalyzer *a) {
    probe_poly_prepare(a->fast_dsp, a->rate); probe_poly_prepare(a->poly_dsp, a->rate);
}
StreamingAnalyzer *streaming_analyzer_create(double rate, int window, double gate_db,
    bool automatic, double margin_db, bool chords, bool tuning, bool extended,
    StreamingClock clock, void *clock_context) {
    if (!isfinite(rate) || rate <= 0 || !isfinite(gate_db) || !isfinite(margin_db) || !clock ||
        !(window == 1024 || window == 2048 || window == 4096)) return NULL;
    StreamingAnalyzer *a = calloc(1, sizeof(*a));
    if (!a) return NULL;
    a->protected_refit_enabled = 1;
    a->early_poly_confirm_enabled = 1;
    a->rate = rate; a->window = window; a->clock = clock; a->clock_context = clock_context;
    a->chords_enabled = chords; a->tuning_enabled = tuning; a->extended = extended; a->last_time = NAN;
    a->verify_vibration = 1;
    if (!technique_detector_init(&a->technique, rate)) { free(a); return NULL; }
    portable_gate_init(&a->gate, gate_db, automatic, margin_db); portable_onset_init(&a->onset);
    a->line_spectrum = probe_line_create();
    a->pitch_dsp = probe_dsp_create((uint32_t)window);
    for (int i = 0; i < 3; ++i) a->attack_dsp[i] = probe_dsp_create((uint32_t)attack_sizes[i]);
    a->fast_dsp = probe_dsp_create(2048); a->poly_dsp = probe_dsp_create(4096);
    a->model = causal_pitch_tracker_create(rate); // Allocation failure keeps the original DSP path available.
    if (tuning) a->tuning_dsp = probe_dsp_create(TUNING_WINDOW);
    if (!a->pitch_dsp || !a->attack_dsp[0] || !a->attack_dsp[1] || !a->attack_dsp[2] ||
        !a->fast_dsp || !a->poly_dsp || (tuning && !a->tuning_dsp)) { streaming_analyzer_destroy(a); return NULL; }
    probe_dsp_set_extended_guitar(a->pitch_dsp, extended);
    for (int i = 0; i < 3; ++i) probe_dsp_set_extended_guitar(a->attack_dsp[i], extended);
    probe_dsp_set_extended_guitar(a->fast_dsp, extended); probe_dsp_set_extended_guitar(a->poly_dsp, extended);
    if (a->tuning_dsp) probe_dsp_set_extended_guitar(a->tuning_dsp, extended);
    prepare(a); reset_recognition(a); reset_tuning(a); clear_chord(a);
    return a;
}
void streaming_analyzer_destroy(StreamingAnalyzer *a) {
    if (!a) return;
    low_legato_stream_destroy(a->low_legato);
    phase_harmonic_destroy(a->phase_legato);
    bend_pair_destroy(a->bend_pair);
    score_point_destroy(a->score_points);
    acoustic_voicing_destroy(a->voicing);
    joint_dyad_destroy(a->joint_dyad);
    fresh_dyad_destroy(a->fresh_dyad);
    treble_score_destroy(a->treble_score);
    guitar_attack_bank_destroy(a->guitar_bank);
    causal_pitch_tracker_destroy(a->model);
    probe_line_destroy(a->line_spectrum);
    if (a->pitch_dsp) probe_dsp_destroy(a->pitch_dsp);
    if (a->tuning_dsp) probe_dsp_destroy(a->tuning_dsp);
    for (int i = 0; i < 3; ++i) if (a->attack_dsp[i]) probe_dsp_destroy(a->attack_dsp[i]);
    if (a->fast_dsp) probe_dsp_destroy(a->fast_dsp);
    if (a->poly_dsp) probe_dsp_destroy(a->poly_dsp);
    if (a->alternate_fast_dsp) probe_dsp_destroy(a->alternate_fast_dsp);
    if (a->alternate_poly_dsp) probe_dsp_destroy(a->alternate_poly_dsp);
    portable_gate_destroy(&a->gate); free(a);
}
bool streaming_analyzer_set_low_legato_witness(StreamingAnalyzer *a, bool enabled) {
    if (!a) return false;
    if (!enabled) {
        low_legato_stream_destroy(a->low_legato);
        a->low_legato = NULL;
        a->latest.low_legato_epoch = 0;
        a->latest.low_legato_observation_count = 0;
        return true;
    }
    if (a->low_legato) return true;
    if (a->rate < 8000 || a->rate > 384000 || floor(a->rate) != a->rate) return false;
    a->low_legato = low_legato_stream_create((unsigned)a->rate);
    if (!a->low_legato) return false;
    reset_low_legato(a);
    return true;
}
bool streaming_analyzer_low_legato_witness_enabled(const StreamingAnalyzer *a) {
    return a && a->low_legato;
}

bool streaming_analyzer_set_phase_legato_witness(StreamingAnalyzer *a, bool enabled) {
    if (!a) return false;
    if (!enabled) {
        phase_harmonic_destroy(a->phase_legato);
        a->phase_legato = NULL;
        a->latest.phase_legato_available = false;
        return true;
    }
    if (a->phase_legato) return true;
    if (!isfinite(a->rate) || a->rate < 32000 || a->rate > 96000 || floor(a->rate) != a->rate) return false;
    a->phase_legato = phase_harmonic_create((unsigned)a->rate);
    phase_harmonic_interrupt(a->phase_legato, a->total);
    return a->phase_legato != NULL;
}
bool streaming_analyzer_phase_legato_witness_enabled(const StreamingAnalyzer *a) {
    return a && a->phase_legato;
}

bool streaming_analyzer_set_bend_pair(StreamingAnalyzer *a, int revision, const int *bases, int count) {
    if (!a || revision <= a->bend_pair_revision || !(count == 0 || count == 2)) return false;
    if (count == 2) {
        if (!bases || bases[0] >= bases[1] || !bend_pair_supports(bases[0], bases[1])) return false;
        if (!a->bend_pair && a->rate >= 32000 && a->rate <= 96000 && a->rate == (unsigned)a->rate)
            a->bend_pair = bend_pair_create((unsigned)a->rate);
        if (!a->bend_pair) return false;
        bend_pair_target(a->bend_pair, bases[0], bases[1]);
    }
    a->bend_pair_armed = count == 2;
    a->bend_pair_revision = revision;
    a->latest.bend_pair_revision = 0;
    bend_pair_interrupt(a->bend_pair, a->total);
    return true;
}
bool streaming_analyzer_prepare_modes(StreamingAnalyzer *a) {
    if (!a) return false;
    if (a->alternate_fast_dsp && a->alternate_poly_dsp) return true;
    ProbeDSP *fast = probe_dsp_create(2048), *poly = probe_dsp_create(4096);
    if (!fast || !poly) {
        if (fast) probe_dsp_destroy(fast);
        if (poly) probe_dsp_destroy(poly);
        return false;
    }
    probe_dsp_set_extended_guitar(fast, !a->extended);
    probe_dsp_set_extended_guitar(poly, !a->extended);
    probe_poly_prepare(fast, a->rate); probe_poly_prepare(poly, a->rate);
    a->alternate_fast_dsp = fast; a->alternate_poly_dsp = poly;
    return true;
}
bool streaming_analyzer_modes_ready(const StreamingAnalyzer *a) {
    return a && a->alternate_fast_dsp && a->alternate_poly_dsp;
}
bool streaming_analyzer_set_modes(StreamingAnalyzer *a, bool chords, bool tuning, bool extended) {
    if (!a) return false;
    bool context_changed = a->chords_enabled != chords || a->tuning_enabled != tuning || a->extended != extended;
    if (tuning && !a->tuning_dsp) {
        a->tuning_dsp = probe_dsp_create(TUNING_WINDOW);
        if (!a->tuning_dsp) return false;
        probe_dsp_set_extended_guitar(a->tuning_dsp, extended);
    }
    if (a->extended != extended) {
        if (!streaming_analyzer_prepare_modes(a)) return false;
        ProbeDSP *fast = a->fast_dsp, *poly = a->poly_dsp;
        a->fast_dsp = a->alternate_fast_dsp; a->poly_dsp = a->alternate_poly_dsp;
        a->alternate_fast_dsp = fast; a->alternate_poly_dsp = poly;
        a->extended = extended;
        probe_dsp_set_extended_guitar(a->pitch_dsp, extended);
        for (int i = 0; i < 3; ++i) probe_dsp_set_extended_guitar(a->attack_dsp[i], extended);
        if (a->tuning_dsp) probe_dsp_set_extended_guitar(a->tuning_dsp, extended);
        clear_spectral(a); clear_chord(a);
    }
    if (a->chords_enabled != chords) clear_chord(a);
    a->chords_enabled = chords;
    if (a->tuning_enabled != tuning) { a->tuning_enabled = tuning; reset_tuning(a); }
    // The Swift status getter exposes the new mode immediately, even before
    // the next 256-sample pitch update arrives.
    a->latest.chords_enabled = chords; a->latest.chord = a->chord;
    a->latest.tuning_enabled = tuning; a->latest.tuning = a->tuning;
    a->latest.extended_guitar = extended;
    a->latest.poly_midi_min = minimum(a); a->latest.poly_candidate_count = candidates(a);
    if (context_changed) reset_low_legato(a);
    return true;
}
void streaming_analyzer_set_input_display(StreamingAnalyzer *a, bool enabled, bool bins) {
    a->bins_enabled = enabled && bins;
    a->input_display = enabled;
}
void streaming_analyzer_set_gate(StreamingAnalyzer *a, double gate_db, bool automatic,
    double margin_db, bool recalibrate) {
    if (!a) return;
    if (a->gate.manual_db == gate_db && a->gate.automatic == automatic &&
        a->gate.margin_db == margin_db && !recalibrate) return;
    portable_gate_configure(&a->gate, gate_db, automatic, margin_db, recalibrate);
    portable_onset_init(&a->onset); reset_recognition(a); reset_tuning(a); clear_chord(a);
    a->recognition_count = 0;
    a->latest.gate = a->gate;
}
const StreamingPitch *streaming_analyzer_latest(const StreamingAnalyzer *a) { return a ? &a->latest : NULL; }
const PortableNoiseGate *streaming_analyzer_gate(const StreamingAnalyzer *a) { return a ? &a->gate : NULL; }
const PortableOnsetDetector *streaming_analyzer_onset_diagnostics(const StreamingAnalyzer *a) { return a ? &a->onset : NULL; }
void streaming_analyzer_scope(const StreamingAnalyzer *a, int out[PROBE_SCOPE_POINTS]) {
    probe_input_scope(a->ring, RING_SIZE, a->cursor, a->total, a->rate, out);
}
size_t streaming_analyzer_waveform(const StreamingAnalyzer *a, float *out, size_t capacity) {
    if (!a || !out || a->total < (uint64_t)a->window) return 0;
    int start = (a->cursor - a->window + RING_SIZE) % RING_SIZE;
    int stride = a->window / 180; if (stride < 1) stride = 1;
    size_t count = 0;
    for (int i = 0; i < a->window && count < capacity; i += stride) out[count++] = a->ring[(start + i) % RING_SIZE];
    return count;
}
bool streaming_analyzer_frame(const StreamingAnalyzer *a, StreamingFrame *frame) {
    if (!a || !frame) return false;
    memset(frame, 0, sizeof(*frame));
    frame->rate = a->rate; frame->polyphonic_dsp_ms = a->poly_ms; frame->fast_polyphonic_dsp_ms = a->fast_ms;
    frame->has_pitch = a->has_pitch; frame->chords_enabled = a->chords_enabled; frame->extended_guitar = a->extended;
    frame->poly_midi_min = minimum(a); frame->poly_candidate_count = candidates(a); frame->max_voices = a->extended ? 8 : 6;
    frame->pitch = a->latest; frame->chord = a->chord; frame->gate = &a->gate; frame->onset = &a->onset;
    if (a->input_display) {
        frame->has_input_spectrum = true;
        if (a->gate.is_open && !a->gate.calibrating) {
            int count = probe_input_bins(a->line_spectrum, a->ring, RING_SIZE, a->cursor,
                                         a->total, a->rate, frame->input_bins);
            probe_input_bands(frame->input_bins, count, a->rate, frame->input_spectrum);
            if (a->bins_enabled) frame->input_bin_count = count;
        }
    }
    frame->polyphony_count = project_stable_notes(a, frame->polyphony);
    for (int j = 0; j < frame->polyphony_count; ++j)
        if (gg_vibration_blocked(&a->vibration, frame->polyphony[j].note.midi)) frame->polyphony[j].stable = false;
    frame->waveform_count = streaming_analyzer_waveform(a, frame->waveform, 256);
    return true;
}
int streaming_analyzer_onset_id(const StreamingAnalyzer *a) { return a ? a->onset_id : 0; }
#ifdef STREAMING_TESTING
void streaming_analyzer_test_set_onset_interval(StreamingAnalyzer *a, double seconds) { if (a) a->onset.minimum_interval = seconds; }
#endif

static void record_latency(StreamingAnalyzer *a, double latency, int onset_id) {
    // A preceding onset can first become measurable after the current one.
    // Correct the matching identity, never whichever statistic was appended last.
    for (int i = a->recognition_count - 1; i >= 0; --i)
        if (a->recognition_ids[i] == onset_id) { a->recognition_times[i] = latency; return; }
    if (a->recognition_count == 100) {
        memmove(a->recognition_times, a->recognition_times + 1, 99 * sizeof(double));
        memmove(a->recognition_ids, a->recognition_ids + 1, 99 * sizeof(int));
        --a->recognition_count;
    }
    a->recognition_ids[a->recognition_count] = onset_id;
    a->recognition_times[a->recognition_count++] = latency;
}
static int compare_double(const void *p, const void *q) {
    double a = *(const double *)p, b = *(const double *)q;
    return (a > b) - (a < b);
}
static double percentile(const double *values, int count, double q) {
    if (!count) return 0;
    double position = (count - 1) * q; int lower = (int)position, upper = lower + 1 < count ? lower + 1 : lower;
    return values[lower] + (values[upper] - values[lower]) * (position - lower);
}

static void recognition_stats(const StreamingAnalyzer *a, StreamingPitch *p) {
    double sorted[100]; memcpy(sorted, a->recognition_times, a->recognition_count * sizeof(double));
    qsort(sorted, a->recognition_count, sizeof(double), compare_double);
    p->recognition_count = a->recognition_count;
    p->recognition_median_ms = percentile(sorted, a->recognition_count, 0.5);
    p->recognition_p95_ms = percentile(sorted, a->recognition_count, 0.95);
}

static bool periodic_component_growth(StreamingAnalyzer *a, ProbePolyNote voice, double age) {
    double frequency = voice.frequency;
    int count = 2048, onset_samples = (int)(age * a->rate);
    if (!(frequency > 0 && age >= 0 && age <= 0.160 && onset_samples >= count &&
          a->total >= (uint64_t)(onset_samples + count))) return false;
    int before = (a->cursor - onset_samples - count + RING_SIZE * 2) % RING_SIZE;
    int after = (a->cursor - count + RING_SIZE) % RING_SIZE;
    copy_ring(a, before, count, a->scratch);
    copy_ring(a, after, count, a->scratch + count);
    double old = probe_tone_amplitude(a->scratch, count, a->rate, frequency);
    double fresh = probe_tone_amplitude(a->scratch + count, count, a->rate, frequency);
    if (fresh <= fmax(0.0003, old * 1.25)) return false;
    // A newly assigned shared template coefficient is not itself a new voice.
    // Its second partial must independently grow over the same onset baseline.
    if (voice.flags & PROBE_POLY_SHARED_HARMONICS) {
        double old_second = probe_tone_amplitude(a->scratch, count, a->rate, frequency * 2);
        double fresh_second = probe_tone_amplitude(a->scratch + count, count, a->rate, frequency * 2);
        return fresh_second > fmax(0.0003, old_second * 1.25);
    }
    return true;
}
static bool harmonic_of(int midi, int fundamental, int lower);
static bool partial_grew(const StreamingAnalyzer *a, double frequency, double rms, int count) {
    const float *current_window = a->scratch + count;
    double prior = probe_tone_amplitude(a->scratch, count, a->rate, frequency);
    double current = probe_tone_amplitude(current_window, count, a->rate, frequency);
    if (current <= fmax(0.0003, prior * 1.25) || current <= rms * 0.005) return false;
    double half_bin = a->rate / count * 0.5;
    double lower = probe_tone_amplitude(current_window, count, a->rate, frequency - half_bin);
    double upper = probe_tone_amplitude(current_window, count, a->rate, frequency + half_bin);
    return current > fmax(lower, upper);
}

static bool periodic_growth(StreamingAnalyzer *a, ProbePitch p, double age) {
    if (!(p.frequency > 0 && p.clarity >= 0.90 && age >= 0 && age < 0.080 &&
          age * a->rate >= a->actual_window && (double)a->actual_window / a->rate >= 3 / p.frequency)) return false;
    int count = a->actual_window, onset_samples = (int)(age * a->rate);
    if (a->total < (uint64_t)(onset_samples + count)) return false;
    int before = (a->cursor - onset_samples - count + RING_SIZE * 2) % RING_SIZE;
    int after = (a->cursor - count + RING_SIZE) % RING_SIZE;
    copy_ring(a, before, count, a->scratch);
    copy_ring(a, after, count, a->scratch + count);
    double old = probe_tone_amplitude(a->scratch, count, a->rate, p.frequency);
    double fresh = probe_tone_amplitude(a->scratch + count, count, a->rate, p.frequency);
    double rms = pow(10, p.rms_db / 20);
    int midi = (int)round(69 + 12 * log2(p.frequency / 440));
    // A separately detected pluck can re-articulate the principal without
    // first muting it. Its own dominant fundamental must grow, rather than
    // borrowing the rise of a newly picked upper harmonic string.
    if (midi == a->pre_attack_midi && p.clarity >= .98 && fresh > rms * .35 &&
        fresh > fmax(.0003, old * 1.25) && strcmp(a->last_onset_method, "periodic_recovery")) {
        double half_bin = a->rate / count * .5;
        double lower = probe_tone_amplitude(a->scratch + count, count, a->rate, p.frequency - half_bin);
        double upper = probe_tone_amplitude(a->scratch + count, count, a->rate, p.frequency + half_bin);
        if (fresh > fmax(lower, upper)) return true;
    }
    // Modest growth of a ringing old fundamental can accompany a newly picked
    // harmonic voice. Require this old component's partial/damping evidence.
    if (midi != a->pre_attack_midi && fresh > rms * 0.10 && fresh > fmax(0.0003, old * 1.25)) {
        if (p.clarity >= 0.95) return true;
        // A less periodic new fundamental needs its own local peak as well as
        // independent growth. Leakage from another voice is insufficient.
        double half_bin = a->rate / count * 0.5;
        double lower = probe_tone_amplitude(a->scratch + count, count, a->rate, p.frequency - half_bin);
        double upper = probe_tone_amplitude(a->scratch + count, count, a->rate, p.frequency + half_bin);
        return fresh > fmax(lower, upper);
    }
    if (p.clarity < 0.95) return false;
    if (partial_grew(a, p.frequency * 3, rms, count)) {
        // A new pick can cancel its fifth partial against the old tail. The
        // seventh is independent of upper strings at 2f/3f as well.
        if (partial_grew(a, p.frequency * 5, rms, count) || partial_grew(a, p.frequency * 7, rms, count)) return true;
        // New upper strings at 2f and 3f also generate 4f. Recover a damped
        // single-string repick only if f itself fell and is now growing again.
        if (!a->extended && strcmp(a->last_onset_method, "damped_recovery") == 0 &&
            midi == a->pre_attack_midi && count >= (int)ceil(8 * a->rate / p.frequency) &&
            partial_grew(a, p.frequency * 2, rms, count) && partial_grew(a, p.frequency * 4, rms, count)) {
            int half = count / 2;
            double early = probe_tone_amplitude(a->scratch + count, half, a->rate, p.frequency);
            double late = probe_tone_amplitude(a->scratch + 2 * count - half, half, a->rate, p.frequency);
            if (early < old * 0.70 && late > fmax(0.0003, early * 1.18) && late > rms * 0.035) return true;
        }
    }
    if (fresh <= rms * 0.10) return false;
    // A softer same-note repick can recover from a short damping trough without
    // exceeding the older ringing note. Require the independently detected onset,
    // fresh periodic evidence and an actual fall/recovery of this fundamental.
    int short_count = (int)ceil(3 * a->rate / p.frequency);
    if (short_count < 512) short_count = 512;
    int step = (int)round(0.008 * a->rate), lookback = 6 * step;
    int needed = onset_samples + lookback + short_count;
    bool same_component = midi == a->pre_attack_midi || harmonic_of(a->pre_attack_midi, midi, 2);
    if (!same_component || short_count > 2048 || needed > RING_SIZE || a->total < (uint64_t)needed) return false;
    double trough = INFINITY, prior = 0; int trough_offset = 1;
    for (int offset = 1; offset <= 6; ++offset) {
        if (offset == 5) continue;
        int begin = (a->cursor - onset_samples - offset * step - short_count + RING_SIZE * 2) % RING_SIZE;
        copy_ring(a, begin, short_count, a->scratch);
        double amplitude = probe_tone_amplitude(a->scratch, short_count, a->rate, p.frequency);
        if (offset == 6) prior = amplitude;
        else if (amplitude < trough) { trough = amplitude; trough_offset = offset; }
    }
    if (trough < prior * 0.60 && fresh > fmax(0.0003, trough * 1.25)) return true;
    // An onset can move a few samples when its broadband attack is clearer.
    // Refine the existing past trough instead of missing a narrow fundamental
    // dip between the 8ms grid points. No later samples or deadline extension.
    int refinement = (int)round(0.002 * a->rate);
    for (int side = -1; side <= 1; side += 2) {
        int distance = trough_offset * step + side * refinement;
        int begin = (a->cursor - onset_samples - distance - short_count + RING_SIZE * 2) % RING_SIZE;
        copy_ring(a, begin, short_count, a->scratch);
        trough = fmin(trough, probe_tone_amplitude(a->scratch, short_count, a->rate, p.frequency));
    }
    return trough < prior * 0.60 && fresh > fmax(0.0003, trough * 1.25);
}
static bool active_contains(const StreamingAnalyzer *a, int midi) {
    for (int i = 0; i < a->active_count; ++i) if (a->active[i] == midi) return true;
    return false;
}
static void collect_attacked(StreamingAnalyzer *a) {
    a->attack_count = 0;
    for (int i = 0; i < candidates(a); ++i)
        if (a->attacked[i]) a->attack_notes[a->attack_count++] = i + minimum(a);
}
static void observe_attack_voice(StreamingAnalyzer *a, ProbePolyNote voice, double time, double window_ms, bool growing) {
    int index = voice.midi - minimum(a);
    if (!in_range(a, voice.midi) || !isfinite(a->last_onset) || time < a->last_onset ||
        time - a->last_onset > (a->extended ? .160 : .080) + 2.0 * HOP / a->rate) return;
    if (time - a->last_onset > (a->extended ? .160 : .080)) growing = false;
    StreamingAttackEvidence *e = &a->evidence[index];
    if (!growing && e->onset_id != a->onset_id) return;
    if (e->onset_id != a->onset_id) {
        memset(e, 0, sizeof(*e)); e->onset_id = a->onset_id; e->midi = voice.midi;
        e->first_observed_host_seconds = time; e->peak_level_db = -120;
    }
    if (time > e->last_observed_host_seconds) e->support_ms += 1000.0 * HOP / a->rate;
    if (growing && time > e->last_growth_host_seconds) { ++e->growth_hops; e->last_growth_host_seconds = time; }
    e->last_observed_host_seconds = time; e->window_ms = window_ms;
    e->level_db = voice.level_db; e->amplitude = voice.amplitude;
    if (voice.amplitude > e->peak_amplitude) {
        e->peak_amplitude = voice.amplitude; e->peak_level_db = voice.level_db;
    }
    e->confidence = fmax(e->confidence, voice.confidence);
    if (voice.harmonic_support > e->harmonic_support) e->harmonic_support = voice.harmonic_support;
    e->flags |= voice.flags;
    if (!e->fundamental_growth && growing && e->growth_hops >= 3 && e->confidence >= .7 && e->harmonic_support >= 2) {
        ProbePolyNote independent = voice; independent.flags |= e->flags;
        if (periodic_component_growth(a, independent, time - a->last_onset)) {
            const int count = 2048;
            double fresh = probe_tone_amplitude(a->scratch + count, count, a->rate, voice.frequency);
            double half_bin = a->rate / count * .5;
            double lower = probe_tone_amplitude(a->scratch + count, count, a->rate, voice.frequency - half_bin);
            double upper = probe_tone_amplitude(a->scratch + count, count, a->rate, voice.frequency + half_bin);
            e->fundamental_growth = fresh > fmax(lower, upper) && fresh > pow(10, a->fast_poly.rms_db / 20) * .035;
        }
    }
}
static void observe_partial_counterevidence(StreamingAnalyzer *a, double time) {
    double age = time - a->last_onset;
    const uint64_t count = 2048;
    if (!a->extended || !a->partial_onset_valid || age < .010 || age > .160 ||
        a->partial_onset_frame < a->causal_epoch + count ||
        a->total - a->partial_onset_frame + count > RING_SIZE) return;
    ProbePartialSupport support[PROBE_POLY_CANDIDATES];
    uint32_t length = probe_polyphonic_support(a->fast_dsp, a->scratch, a->rate,
        portable_gate_analysis_threshold_db(&a->gate), NULL, 0, support, PROBE_POLY_CANDIDATES);
    probe_poly_frame_end(a->fast_dsp); // Baseline extraction below rewrites scratch.
    for (uint32_t j = 0; j < length; ++j) {
        ProbePartialSupport v = support[j]; int index = v.midi - minimum(a);
        if (!in_range(a, v.midi) || !v.amplitude_measured || !v.local_peak || v.harmonic_support < 2 ||
            v.relative_rms_amplitude < .035 || v.level_db < portable_gate_effective_db(&a->gate) - 3) continue;
        // Compare coherent amplitudes at exactly the nominal f0, using a
        // fixed complete window strictly before this onset. Sparse dictionary
        // coefficients never participate in this growth comparison.
        if (!isfinite(a->partial_baseline[index])) {
            int begin = (int)((a->partial_onset_frame - count) % RING_SIZE);
            copy_ring(a, begin, count, a->scratch);
            a->partial_baseline[index] = probe_tone_amplitude(a->scratch, (uint32_t)count, a->rate, v.reference_frequency);
        }
        double old = a->partial_baseline[index];
        if (v.amplitude - old <= fmax(.0003, old * .16)) continue;
        StreamingAttackEvidence *e = &a->partial_evidence[index];
        if (e->onset_id != a->onset_id) {
            memset(e, 0, sizeof(*e)); e->onset_id = a->onset_id; e->midi = v.midi;
            e->first_observed_host_seconds = time; e->peak_level_db = -120;
        }
        if (time > e->last_observed_host_seconds) { ++e->growth_hops; e->support_ms += 1000.0 * HOP / a->rate; }
        e->last_observed_host_seconds = e->last_growth_host_seconds = time;
        e->window_ms = 1000.0 * count / a->rate; e->amplitude = v.amplitude; e->level_db = v.level_db;
        if (v.amplitude > e->peak_amplitude) { e->peak_amplitude = v.amplitude; e->peak_level_db = v.level_db; }
        if (v.harmonic_support > e->harmonic_support) e->harmonic_support = v.harmonic_support;
        if (v.spectral_peak) ++e->spectral_support_hops;
        e->spectral_peak |= v.spectral_peak;
        // Coherent sidelobes can persist between two true fundamentals.
        // Require repeated resolved f0 peaks as well as three coherent hops;
        // the final supported hop may no longer have its own FFT maximum.
        e->actual_partial_support = e->growth_hops >= 3 && e->spectral_support_hops >= 2;
        e->fundamental_growth = e->actual_partial_support;
        // This creates neither confidence, target pitch nor a new onset.
    }
}
static void copy_attack_evidence(StreamingPitch *p, const StreamingAttackEvidence *evidence,
    const StreamingAttackEvidence *partial,
    const int *explanatory, int explanatory_count,
    int minimum_midi, int candidate_count, double rate, double observed_until, bool complete) {
    double strongest = 0;
    for (int k = 0; k < candidate_count; ++k) if (evidence[k].onset_id == p->onset_id)
        strongest = fmax(strongest, evidence[k].peak_amplitude);
    // Match Swift: choose the evidence source before applying its shadow
    // rules. A weaker direct observation must not widen a sufficient ordinary
    // observation's shadow from one bin/eight harmonics to two bins/twelve.
    StreamingAttackEvidence combined[PROBE_POLY_CANDIDATES];
    memcpy(combined, evidence, sizeof(combined));
    for (int k = 0; k < candidate_count; ++k) {
        bool confirmed = false;
        for (int i = 0; i < p->onset_count; ++i) if (p->onset_notes[i] == k + minimum_midi) confirmed = true;
        if (partial[k].onset_id != p->onset_id || !partial[k].actual_partial_support || confirmed) continue;
        StreamingAttackEvidence old = combined[k];
        if (!(old.peak_amplitude >= partial[k].peak_amplitude && old.fundamental_growth)) combined[k] = partial[k];
        if (old.onset_id == p->onset_id && old.fundamental_growth) {
            // Choosing a stronger peak/source must not erase the other
            // qualified observation's longer support or observation bounds.
            combined[k].support_ms = fmax(old.support_ms, partial[k].support_ms);
            combined[k].first_observed_host_seconds = fmin(old.first_observed_host_seconds, partial[k].first_observed_host_seconds);
            combined[k].last_observed_host_seconds = fmax(old.last_observed_host_seconds, partial[k].last_observed_host_seconds);
        }
    }
    double candidate_strongest = 0;
    for (int k = 0; k < candidate_count; ++k) if (combined[k].onset_id == p->onset_id)
        candidate_strongest = fmax(candidate_strongest, combined[k].peak_amplitude);
    p->onset_evidence_count = 0;
    p->onset_candidate_count = 0;
    for (int k = 0; k < candidate_count; ++k) {
        StreamingAttackEvidence e = combined[k];
        if (e.onset_id != p->onset_id || e.peak_amplitude <= 0) continue;
        bool confirmed = false, shadow = false;
        if (e.actual_partial_support) for (int j = 0; j < explanatory_count; ++j) {
            if (explanatory[j] == e.midi) continue;
            double f = 440 * pow(2, (e.midi - 69) / 12.0), g = 440 * pow(2, (explanatory[j] - 69) / 12.0);
            for (int h = 1; h <= 12; ++h) if (fabs(f - g * h) < 2 * rate / 2048) shadow = true;
        }
        for (int i = 0; i < p->onset_count; ++i) {
            int other = p->onset_notes[i];
            if (other == e.midi) confirmed = true;
            double frequency = 440 * pow(2, (e.midi - 69) / 12.0);
            double other_frequency = 440 * pow(2, (other - 69) / 12.0);
            int harmonics = e.actual_partial_support ? 12 : 8;
            double main_lobe = rate / 2048 * (e.actual_partial_support ? 2 : 1);
            for (int h = 1; h <= harmonics; ++h)
                if (fabs(frequency - other_frequency * h) < main_lobe) shadow = true;
            if (other < e.midi) {
                double ratio = pow(2, (e.midi - other) / 12.0), harmonic = round(ratio);
                if (harmonic >= 2 && harmonic <= 8 && fabs(1200 * log2(ratio / harmonic)) < 35) shadow = true;
            }
        }
        if (!confirmed && (e.growth_hops < 3 || (e.confidence < .7 && !e.actual_partial_support) ||
            e.harmonic_support < 2 || !e.fundamental_growth || shadow)) continue;
        e.relative_energy = candidate_strongest > 0 ? pow(e.peak_amplitude / candidate_strongest, 2) : 0;
        p->onset_candidates[p->onset_candidate_count++] = e;
    }
    for (int i = 0; i < p->onset_count; ++i) {
        int k = p->onset_notes[i] - minimum_midi;
        if (k < 0 || k >= candidate_count || evidence[k].onset_id != p->onset_id) continue;
        StreamingAttackEvidence e = evidence[k];
        e.relative_energy = strongest > 0 ? pow(e.peak_amplitude / strongest, 2) : 0;
        p->onset_evidence[p->onset_evidence_count++] = e;
    }
    p->onset_evidence_observed_until_host_seconds = observed_until;
    p->onset_evidence_complete = complete;
}
static bool harmonic_of(int midi, int fundamental, int lower) {
    double ratio = pow(2, (double)(midi - fundamental) / 12), harmonic = round(ratio);
    return harmonic >= lower && harmonic <= 8 && fabs(1200 * log2(ratio / harmonic)) < 35;
}
static int continuous_explanations(const StreamingAnalyzer *a, double time, int *out) {
    if (!model_available(a, time) || a->model_result.silent) return 0;
    int count = 0;
    for (int j = 0; j < a->active_count; ++j) {
        int midi = a->active[j];
        if (midi >= 21 && midi <= 108 && a->model_positive_rows[midi - 21] >= 2) out[count++] = midi;
    }
    return count;
}
static bool shared_component_qualified(StreamingAnalyzer *a, int midi, uint32_t flags, const bool *candidate_set, double time) {
    int index = midi - minimum(a);
    if (!(flags & PROBE_POLY_SHARED_HARMONICS) || a->attacked[index]) return true;
    bool lower = false, supported = false;
    for (int i = 0; i < candidates(a); ++i) {
        int base = i + minimum(a);
        if (base >= midi || (!candidate_set[i] && !a->attacked[i]) ||
            !(base == a->recognition_midi || base == a->periodic_midi || a->attacked[i] || a->evidence[i].fundamental_growth) ||
            !harmonic_of(midi, base, 2)) continue;
        lower = true;
        if (model_supports_upper(a, midi, base, time)) supported = true;
    }
    return !lower || supported;
}
static void retain_pending_attack(StreamingAnalyzer *a, double time) {
    if (!a->extended || !a->gate.is_open || a->gate.calibrating || !isfinite(a->last_onset) || !isfinite(a->last_available) ||
        time - a->last_onset <= 0 || time - a->last_onset > .160) return;
    bool eligible[PROBE_POLY_CANDIDATES] = {0}; bool any = false;
    for (int i = 0; i < candidates(a); ++i) {
        eligible[i] = !a->attacked[i] && (a->growth_frames[i] >= 3 || a->long_growth_frames[i] >= 3);
        any |= eligible[i];
    }
    if (!any) return;
    int slot = !a->pending[0].valid ? 0 : !a->pending[1].valid ? 1 :
               a->pending[0].onset < a->pending[1].onset ? 0 : 1;
    PendingAttack *p = &a->pending[slot]; memset(p, 0, sizeof(*p)); p->valid = true;
    p->onset_id = a->onset_id; p->revision = a->recognition_revision;
    p->onset = a->last_onset; p->available = a->last_available;
    p->first_recognition = a->first_recognition_host; p->recognition_host = a->recognition_host;
    p->pitch_after_onset = a->pitch_after_onset; p->method = a->last_onset_method;
    p->primary = a->recognition_midi == a->periodic_midi ? a->recognition_midi : -1;
    memcpy(p->eligible, eligible, sizeof(eligible)); memcpy(p->attacked, a->attacked, sizeof(p->attacked));
    memcpy(p->baseline, a->long_baseline, sizeof(p->baseline));
    memcpy(p->evidence, a->evidence, sizeof(p->evidence)); p->observed_until = a->evidence_observed_until;
    memcpy(p->partial_evidence, a->partial_evidence, sizeof(p->partial_evidence));
    p->explanatory_count = continuous_explanations(a, time, p->explanatory_midis);
    p->technique = *technique_detector_result(&a->technique); p->profile = a->analysis_profile;
    p->model_base = p->primary;
    if (p->model_base < 0) for (int i = 0; i < candidates(a); ++i) if (eligible[i] || a->attacked[i]) { p->model_base = minimum(a) + i; break; }
    for (int i = 0; i < candidates(a); ++i) p->model_supported[i] = model_supports_upper(a, minimum(a) + i, p->model_base, time);
    for (int i = 0; i < candidates(a); ++i)
        p->shared_qualified[i] = shared_component_qualified(a, minimum(a) + i, PROBE_POLY_SHARED_HARMONICS, eligible, time);
    p->model = a->model_result; p->model_source_host = a->model_source_host; p->model_available = model_available(a, time);
    p->model_rejected_count = a->model_rejected_count;
    memcpy(p->model_rejected_midis, a->model_rejected_midis, sizeof(p->model_rejected_midis));
    p->model_refinement = a->model_refinement;
    if (a->pending[0].valid && a->pending[1].valid && a->pending[0].onset > a->pending[1].onset) {
        PendingAttack older = a->pending[1]; a->pending[1] = a->pending[0]; a->pending[0] = older;
    }
}
// Reuse the independent long-window observation and the original thresholds.
// The old candidate list is closed: a new attack cannot introduce a member.
static void confirm_pending_attacks(StreamingAnalyzer *a, const ProbePoly *poly, double time) {
    for (int slot = 0; slot < 2; ++slot) {
        PendingAttack *p = &a->pending[slot]; double age = time - p->onset;
        if (!p->valid || age < 4096 / a->rate || age > .160) continue;
        bool confirmed[PROBE_POLY_CANDIDATES] = {0}; int base = p->primary;
        for (int j = 0; j < poly->count; ++j) {
            ProbePolyNote v = poly->notes[j]; int index = v.midi - minimum(a);
            if (index < 0 || index >= candidates(a) || !p->eligible[index] || p->attacked[index] ||
                a->raw_poly_frames[index] < 2 || v.confidence < .5 || v.level_db < portable_gate_effective_db(&a->gate) - 3) continue;
            if ((v.flags & PROBE_POLY_SHARED_HARMONICS) && !p->shared_qualified[index]) continue;
            double old = pow(10, p->baseline[index] / 20) * sqrt(2);
            if (v.amplitude - old <= fmax(.0003, old * .16) ||
                ((p->baseline[index] >= portable_gate_closing_db(&a->gate) || (v.flags & PROBE_POLY_SHARED_HARMONICS)) &&
                 !periodic_component_growth(a, v, age))) continue;
            confirmed[index] = true;
            if (p->primary < 0 && (base < 0 || v.midi < base)) base = v.midi;
        }
        if (base >= 0) {
            bool all_harmonic = true;
            for (int i = 0; i < candidates(a); ++i) if ((confirmed[i] || p->attacked[i]) && !harmonic_of(i + minimum(a), base, 1)) all_harmonic = false;
            if (all_harmonic) for (int i = 0; i < candidates(a); ++i)
                if (i + minimum(a) != base && !(p->model_base == base && p->model_supported[i])) confirmed[i] = false;
        }
        for (int i = 0; i < candidates(a); ++i) if (confirmed[i]) { p->attacked[i] = true; p->changed = true; }
    }
}
static void emit_pending_attacks(StreamingAnalyzer *a, double time, StreamingPitchCallback callback, void *context) {
    for (int slot = 0; slot < 2; ++slot) {
        PendingAttack *p = &a->pending[slot];
        if (!p->valid) continue;
        bool final = time - p->onset >= .160;
        if (p->changed || (final && p->emitted)) {
            if (p->first_recognition == 0 && (!isfinite(a->latest.decision_host_seconds) ||
                a->latest.decision_host_seconds < p->available)) {
                if (final) p->valid = false;
                continue;
            }
            StreamingPitch revised = a->latest;
            revised.slide_pair_end_frame = 0;
            revised.frequency = 0; revised.midi = -1; revised.cents = 0; revised.clarity = 0; revised.pitch_stable = false;
            revised.raw_frequency = revised.raw_cents = revised.motion_prediction_cents = 0;
            revised.raw_midi = -1; revised.pitch_estimation_method = "none";
            memset(&revised.lead_observation, 0, sizeof(revised.lead_observation));
            revised.lead_observation.source = "none";
            revised.onset_id = p->onset_id; revised.onset_host_seconds = p->onset;
            revised.onset_available_host_seconds = p->available; revised.onset_method = p->method;
            revised.onset_count = 0;
            for (int i = 0; i < candidates(a); ++i) if (p->attacked[i]) revised.onset_notes[revised.onset_count++] = minimum(a) + i;
            if (p->changed) ++p->revision;
            revised.recognition_revision = p->revision;
            revised.recognition_final = final; revised.recognition_measured = true; revised.polyphonic_attack_measured = true;
            revised.attack_revision_only = true;
            revised.phase_legato_available = false;
            revised.bend_pair_revision = 0;
            revised.low_legato_epoch = 0;
            revised.low_legato_observation_count = 0;
            revised.technique = p->technique; revised.analysis_profile = p->profile;
            revised.causal_model = p->model; revised.model_available = p->model_available;
            revised.model_source_host_seconds = p->model_available ? p->model_source_host : 0;
            revised.model_row_age_ms = p->model_available ? fmax(0, (time - p->model_source_host) * 1000) : -1;
            revised.model_rejected_count = p->model_rejected_count;
            memcpy(revised.model_rejected_midis, p->model_rejected_midis, sizeof(p->model_rejected_midis));
            revised.model_refinement = p->model_refinement;
            copy_attack_evidence(&revised, p->evidence, p->partial_evidence, p->explanatory_midis, p->explanatory_count, minimum(a), candidates(a), a->rate, p->observed_until, false);
            if (p->first_recognition == 0) {
                p->first_recognition = p->recognition_host = revised.decision_host_seconds;
                p->pitch_after_onset = (time - p->onset) * 1000;
                record_latency(a, (p->recognition_host - p->available) * 1000, p->onset_id);
            }
            revised.first_recognition_host_seconds = p->first_recognition;
            revised.recognition_host_seconds = p->recognition_host;
            revised.recognition_latency_ms = (p->recognition_host - p->available) * 1000;
            revised.sample_to_recognition_ms = (p->recognition_host - p->onset) * 1000;
            revised.pitch_after_onset_ms = p->pitch_after_onset;
            recognition_stats(a, &revised);
            if (callback) callback(context, &revised);
            p->changed = false; p->emitted = true;
        }
        if (final) p->valid = false;
    }
}
static void analyze_chord(StreamingAnalyzer *a);
static void update_polyphony(StreamingAnalyzer *a, double time, int preferred, double clarity, bool direct) {
    a->has_slide_pair = false;
    int n = candidates(a), min_midi = minimum(a);
    double close_db = portable_gate_closing_db(&a->gate);
    double gate_db = portable_gate_effective_db(&a->gate);
    if (a->gate.calibrating || !a->gate.is_open) {
        gg_voice_reliability_reset(&a->output_reliability);
        memset(a->output_suppressed, 0, sizeof(a->output_suppressed));
        memset(a->pending, 0, sizeof(a->pending));
        a->voice_count = a->active_count = a->recovered_output_count = 0;
        memset(a->stable_support_frames, 0, sizeof(a->stable_support_frames));
        for (int i = 0; i < n; ++i) {
            a->poly_frames[i] = 0; a->fast_levels[i] = -120;
            if (a->extended) {
                a->growth_frames[i] = a->long_growth_frames[i] = 0;
                a->long_levels[i] = -120; a->attacked[i] = false;
            }
        }
        if (a->extended) a->attack_count = 0;
        return;
    }
    double age = time - a->last_onset, horizon = a->extended ? 0.160 : 0.080;
    bool fast_attack = age >= 0 && age <= horizon;
    if (a->total >= 2048 && (fast_attack || a->pitch_counter % 2 == 0)) {
        copy_window(a, 2048);
        double start = now(a);
        probe_poly_frame_begin(a->fast_dsp);
        a->fast_poly = probe_polyphonic(a->fast_dsp, a->scratch, a->rate, portable_gate_analysis_threshold_db(&a->gate));
        a->fast_observed_host = isfinite(time) ? time : 0; a->fast_source_end_frame = a->total;
        if (a->slide_pair_span) a->has_slide_pair = probe_poly_slide_pair(a->fast_dsp, a->slide_pair_span == 12, &a->slide_pair);
        if (fast_attack) observe_partial_counterevidence(a, time);
        probe_poly_frame_end(a->fast_dsp);
        a->fast_ms = (now(a) - start) * 1000;
        for (int i = 0; i < n; ++i) a->fast_levels[i] = a->fast_poly.note_levels[i];
        if (isfinite(a->last_onset) && time >= a->last_onset) {
            a->evidence_observed_until = time;
            for (int j = 0; j < a->fast_poly.count; ++j)
                observe_attack_voice(a, a->fast_poly.notes[j], time, 1000.0 * 2048 / a->rate, false);
        }
        if (age >= 0.010 && age <= horizon) {
            int best = -1; double best_growth = 0, preferred_growth = 0;
            bool growing[PROBE_POLY_CANDIDATES] = {0};
            for (int j = 0; j < a->fast_poly.count; ++j) {
                ProbePolyNote voice = a->fast_poly.notes[j];
                int midi = voice.midi, index = midi - a->fast_poly.midi_min;
                if (index < 0 || index >= a->fast_poly.candidate_count || voice.level_db < gate_db - 3 || voice.confidence < 0.5) continue;
                double old = pow(10, a->baseline[index] / 20) * sqrt(2);
                double growth = fmax(0, voice.amplitude - old);
                if (growth > fmax(0.0003, old * 0.16)) {
                    if (a->extended && (a->baseline[index] >= close_db || (voice.flags & PROBE_POLY_SHARED_HARMONICS)) &&
                        !periodic_component_growth(a, voice, age)) continue;
                    if (a->extended) growing[index] = true;
                    if (midi == preferred) preferred_growth = growth;
                    if (growth > best_growth) { best_growth = growth; best = midi; }
                }
                observe_attack_voice(a, voice, time, 1000.0 * 2048 / a->rate, growing[index] || (!a->extended && growth > fmax(0.0003, old * .16)));
            }
            if (a->extended) for (int i = 0; i < n; ++i) if (growing[i] && a->growth_frames[i] >= 2 && a->evidence[i].fundamental_growth)
                for (int j = i + 2; j < n; ++j) if (growing[j] && a->growth_frames[j] >= 2 && a->evidence[j].fundamental_growth &&
                    !harmonic_of(j + min_midi, i + min_midi, 2)) a->polyphonic_attack = true;
            if (a->extended) for (int i = 0; i < n; ++i) a->growth_frames[i] = growing[i] ? a->growth_frames[i] + 1 : 0;
            if (in_range(a, preferred) && best > preferred && preferred_growth >= best_growth * 0.20 && preferred_growth > 0 &&
                harmonic_of(best, preferred, 2)) best = preferred;
            if (in_range(a, preferred) && abs(best - preferred) == 1 && clarity >= 0.95 && !active_contains(a, best)) best = -1;
            if (direct && in_range(a, preferred)) best = preferred;
            a->foreground_frames = best >= 0 && best == a->previous_foreground ? a->foreground_frames + 1 : (best >= 0 ? 1 : 0);
            a->previous_foreground = best;
            if (a->foreground_frames >= 3) {
                a->foreground_midi = best;
                if (!a->extended) { a->attack_count = 1; a->attack_notes[0] = best; }
            }
        }
        if (a->foreground_midi >= 0) {
            bool present = false;
            for (int i = 0; i < a->fast_poly.count; ++i) {
                ProbePolyNote v = a->fast_poly.notes[i];
                if (v.midi == a->foreground_midi && v.level_db >= close_db && v.confidence >= 0.5) present = true;
            }
            if (!present) { a->foreground_midi = -1; if (!a->extended) a->attack_count = 0; }
        }
    }
    int long_stride = a->polyphonic_attack && fast_attack ? 2 : 4;
    if (a->total >= 4096 && a->pitch_counter % long_stride == 0) {
        copy_window(a, 4096);
        double start = now(a);
        probe_poly_frame_begin(a->poly_dsp);
        ProbePoly original = probe_polyphonic(a->poly_dsp, a->scratch, a->rate, portable_gate_analysis_threshold_db(&a->gate));
        ProbePoly poly = refine_polyphony(a, original, 4096, time);
        probe_poly_frame_end(a->poly_dsp);
        a->poly_ms = (now(a) - start) * 1000;
        // Keep model-negative filtering out of attack growth/confirmation.
        // Only the continuous public voice set consumes the filtered set.
        bool present[PROBE_POLY_CANDIDATES] = {0}, growing[PROBE_POLY_CANDIDATES] = {0};
        if (a->extended) for (int i = 0; i < n; ++i) a->long_levels[i] = original.note_levels[i];
        for (int j = 0; j < poly.count; ++j) {
            ProbePolyNote v = poly.notes[j]; int index = v.midi - poly.midi_min;
            if (index < 0 || index >= poly.candidate_count) continue;
            present[index] = true;
            if (a->extended && fast_attack && v.confidence >= 0.5 && v.level_db >= gate_db - 3) {
                double old = pow(10, a->long_baseline[index] / 20) * sqrt(2);
                if (v.amplitude - old > fmax(0.0003, old * 0.16) &&
                    (!a->model_refinement.applied || periodic_component_growth(a, v, age)) &&
                    ((a->long_baseline[index] < close_db && !(v.flags & PROBE_POLY_SHARED_HARMONICS)) || periodic_component_growth(a, v, age))) growing[index] = true;
            }
            observe_attack_voice(a, v, time, 1000.0 * 4096 / a->rate, growing[index]);
        }
        if (a->extended) for (int i = 0; i < n; ++i) a->long_growth_frames[i] = growing[i] ? a->long_growth_frames[i] + 1 : 0;
        for (int i = 0; i < poly.candidate_count; ++i) a->poly_frames[i] = present[i] ? a->poly_frames[i] + 1 : 0;
        // Core stability uses only consecutive dictionary observations.
        bool previous_core[PROBE_POLY_CANDIDATES] = {0};
        for (int j = 0; j < a->voice_count; ++j)
            previous_core[a->voices[j].note.midi - min_midi] = true;
        a->voice_count = a->active_count = a->model_rejected_count = 0;
        for (int j = 0; j < poly.count && a->voice_count < PROBE_POLY_NOTES; ++j) {
            ProbePolyNote v = poly.notes[j]; int index = v.midi - poly.midi_min;
            if (index < 0 || index >= poly.candidate_count) continue;
            if (model_rejects_harmonic(a, v, &poly, time)) {
                a->model_rejected_midis[a->model_rejected_count++] = v.midi;
                continue;
            }
            bool stable = previous_core[index];
            a->voices[a->voice_count++] = (StreamingVoice){v, stable, false,
                isfinite(time) ? time : 0, 1000.0 * 4096 / a->rate, a->total};
        }
        recover_stable_voices(a, &original, time);
        // Swift's activeMIDIs are sorted independently of spectral note order.
        for (int i = 0; i < n && a->active_count < PROBE_POLY_NOTES; ++i)
            for (int j = 0; j < a->voice_count; ++j)
                if (a->voices[j].note.midi == i + min_midi && a->voices[j].stable)
                    a->active[a->active_count++] = i + min_midi;
        if (a->extended && fast_attack && age >= 4096 / a->rate) {
            bool confirmed[PROBE_POLY_CANDIDATES] = {0}; int base = -1;
            for (int j = 0; j < poly.count; ++j) {
                ProbePolyNote v = poly.notes[j]; int index = v.midi - min_midi;
                if (index >= 0 && index < n && (a->growth_frames[index] >= 3 || a->long_growth_frames[index] >= 3) &&
                    (a->poly_frames[index] >= 2 || (a->early_poly_confirm_enabled && a->poly_frames[index] >= 1 && a->growth_frames[index] >= 3 &&
                        model_supports_attack(a, v.midi, time) && a->evidence[index].fundamental_growth && v.frequency > 0 &&
                        (int)round(69 + 12 * log2(v.frequency / 440)) == v.midi)) &&
                    v.confidence >= 0.5 && v.level_db >= gate_db - 3 &&
                    (!a->model_refinement.applied || periodic_component_growth(a, v, age))) {
                    confirmed[index] = true; if (base < 0 || v.midi < base) base = v.midi;
                }
            }
            bool preliminary[PROBE_POLY_CANDIDATES]; memcpy(preliminary, confirmed, sizeof(preliminary));
            for (int j = 0; j < poly.count; ++j) {
                ProbePolyNote v = poly.notes[j]; int index = v.midi - min_midi;
                if (index >= 0 && index < n && confirmed[index] && !shared_component_qualified(a, v.midi, v.flags, preliminary, time)) confirmed[index] = false;
            }
            base = -1;
            for (int i = 0; i < n; ++i) if (confirmed[i]) { base = i + min_midi; break; }
            if (direct && clarity >= 0.90 && in_range(a, preferred)) base = preferred;
            if (base >= 0) {
                bool all_harmonic = true;
                for (int i = 0; i < n; ++i) if (confirmed[i] && !harmonic_of(i + min_midi, base, 1)) all_harmonic = false;
                if (all_harmonic) for (int i = 0; i < n; ++i)
                    if (i + min_midi != base && !model_supports_upper(a, i + min_midi, base, time)) confirmed[i] = false;
            }
            for (int i = 0; i < n; ++i) if (confirmed[i]) { a->attacked[i] = true; }
            collect_attacked(a);
        }
        confirm_pending_attacks(a, &original, time);
        a->poly_ms = (now(a) - start) * 1000;
    }
    update_output_reliability(a, time);
    if (a->chords_enabled && a->total >= 4096 && a->pitch_counter % long_stride == 0) analyze_chord(a);
}

static void analyze_chord(StreamingAnalyzer *a) {
    if (a->gate.calibrating || !a->gate.is_open) { clear_chord(a); return; }
    StreamingVoice notes[PROBE_POLY_NOTES]; int active[PROBE_POLY_NOTES];
    int count = project_stable_notes(a, notes);
    int active_count = project_active_midis(a, notes, count, active);
    uint16_t mask = 0;
    for (int i = 0; i < active_count; ++i) mask |= 1u << (active[i] % 12);
    ProbeChord result = probe_chord_classify(mask, active_count ? active[0] : -1);
    if (result.root < 0) { clear_chord(a); return; }
    clear_chord(a); a->chord.root = result.root; a->chord.quality = result.quality;
    a->chord.score = result.score; a->chord.margin = result.margin;
    a->chord.alternatives = result.alternatives;
    for (int i = 0; i < count; ++i) if (notes[i].stable)
        a->chord.chroma[notes[i].note.midi % 12] += notes[i].note.confidence;
    double maximum = 0;
    for (int i = 0; i < 12; ++i) maximum = fmax(maximum, a->chord.chroma[i]);
    if (maximum > 0) for (int i = 0; i < 12; ++i) a->chord.chroma[i] /= maximum;
    a->chord.window_ms = 1000 * 4096 / a->rate; a->chord.dsp_ms = a->poly_ms;
}

static void update_tuning(StreamingAnalyzer *a, double time) {
    if (!a->tuning_enabled || !a->tuning_dsp) return;
    if (!a->gate.is_open || a->gate.calibrating) { reset_tuning(a); return; }
    a->tuning_frames += HOP;
    if (a->total < TUNING_WINDOW || a->tuning_frames < TUNING_WINDOW || a->pitch_counter % 4) return;
    copy_window(a, TUNING_WINDOW);
    double start = now(a);
    ProbePitch result = probe_pitch(a->tuning_dsp, a->scratch, a->rate, portable_gate_analysis_threshold_db(&a->gate));
    bool valid = result.frequency > 0 && result.clarity >= 0.90;
    double fractional = valid ? 69 + 12 * log2(result.frequency / 440) : -1;
    int midi = valid ? (int)round(fractional) : -1;
    double cents = valid ? (fractional - midi) * 100 : 0;
    a->tuning_stable_frames = valid && midi == a->tuning_midi && fabs(cents - a->tuning_cents) <= 3 ?
        a->tuning_stable_frames + 1 : (valid ? 1 : 0);
    a->tuning_midi = midi; a->tuning_cents = cents;
    a->tuning = (StreamingTuning){valid && a->tuning_stable_frames >= 3, midi,
        valid ? result.frequency : 0, cents, result.clarity, time,
        (double)TUNING_WINDOW / a->rate * 1000, (now(a) - start) * 1000};
}


static void register_onset(StreamingAnalyzer *a, const PortableOnset *event,
    StreamingOnsetCallback onset_callback, void *context) {
    retain_pending_attack(a, event->time);
    a->last_onset_method = portable_onset_reason_name(event->reason);
    a->last_onset = event->time; a->last_available = event->available_time; a->awaiting_pitch = true; ++a->onset_id;
    a->recognition_latency = a->sample_latency = -1; a->recognition_midi = -1;
    a->first_recognition_host = a->recognition_host = 0; a->recognition_revision = 0;
    a->pre_attack_midi = a->last_midi; a->periodic_midi = -1; a->pitch_after_onset = 0;
    memset(a->evidence, 0, sizeof(a->evidence)); a->evidence_observed_until = event->time;
    memset(a->partial_evidence, 0, sizeof(a->partial_evidence));
    for (int k = 0; k < candidates(a); ++k) a->partial_baseline[k] = NAN;
    a->high_attack_frequency = 0; a->polyphonic_attack = false;
    a->fast_motion_frequency = 0; a->fast_motion_time = -INFINITY;
    memset(a->attack_model_rows, 0, sizeof(a->attack_model_rows));
    a->model_rejected_count = 0;
    clear_refinement(&a->model_refinement);
    technique_detector_reset(&a->technique, (uint64_t)a->onset_id);
    double current_time = a->sample_times[(a->cursor - 1 + RING_SIZE) % RING_SIZE];
    uint64_t shift = (uint64_t)fmax(0, round((current_time - event->time) * a->rate));
    a->partial_onset_valid = a->total > shift;
    a->partial_onset_frame = a->partial_onset_valid ? a->total - shift - 1 : 0;
    if ((a->voicing_callback || a->joint_callback) && a->partial_onset_valid) {
        bool direct = event->reason == PORTABLE_ONSET_ENERGY || event->reason == PORTABLE_ONSET_BAND;
        if (event->reason == PORTABLE_ONSET_DAMPED)
            acoustic_voicing_recovery(a->voicing, a->onset_id, a->partial_onset_frame);
        else
            acoustic_voicing_attack(a->voicing, direct ? a->onset_id : 0, a->partial_onset_frame);
        treble_score_attack(a->treble_score, a->onset_id, a->partial_onset_frame);
        joint_dyad_attack(a->joint_dyad, direct ? a->onset_id : 0, a->partial_onset_frame);
    }
    uint64_t back = (uint64_t)fmax(1, floor((current_time - event->time) * a->rate + 1.5));
    if (back > a->total) back = a->total;
    if (back > RING_SIZE) back = RING_SIZE;
    a->technique_fed_total = a->total - back;
    a->foreground_midi = a->previous_foreground = -1; a->foreground_frames = 0; a->attack_count = 0;
    for (int k = 0; k < candidates(a); ++k) {
        a->growth_frames[k] = 0; a->attacked[k] = false;
        if (a->extended) { a->long_growth_frames[k] = 0; a->long_baseline[k] = a->long_levels[k]; }
        a->baseline[k] = a->fast_levels[k];
    }
    if (onset_callback) onset_callback(context, a->onset_id, event);
}

// A stable separated pitch needs independent past fundamental attack evidence.
// Do not reassign a ringing previous principal: its ordinary same-note picks
// remain the responsibility of the envelope / deep-damping detector.
static bool causal_repick(StreamingAnalyzer *a, ProbePitch pitch, double time,
    int *sample_offset, double *recovery_ratio) {
    int midi = pitch.frequency > 0 ? (int)round(69 + 12 * log2(pitch.frequency / 440)) : -1;
    double cents = pitch.frequency > 0 ? (69 + 12 * log2(pitch.frequency / 440) - midi) * 100 : 0;
    bool steady = pitch.clarity >= 0.90 && midi == a->causal_midi && fabs(cents - a->causal_cents) <= 8;
    a->causal_frames = pitch.clarity >= 0.90 ? (steady ? a->causal_frames + 1 : 1) : 0;
    a->causal_midi = midi;
    a->causal_cents = cents;
    if (midi == a->recognition_midi || !isfinite(time) || !active_contains(a, midi) ||
        midi < 0 || pitch.clarity < 0.90 || a->causal_frames < 2 || !a->gate.is_open ||
        a->gate.calibrating || !isfinite(a->last_onset) ||
        time - a->last_onset <= a->onset.minimum_interval + 0.008) return false;

    int count = (int)ceil(3 * a->rate / pitch.frequency);
    if (count < 512) count = 512;
    if (count > 2048) return false;
    int needed = count + (int)ceil(0.120 * a->rate);
    if (needed > RING_SIZE || a->total - a->causal_epoch < (uint64_t)needed) return false;
    static const int offsets[] = {0,8,16,24,32,40,48,56,64,72,80,88,96,104,112,120};
    double amplitudes[16], old = 0, trough = INFINITY;
    int trough_index = 0;
    for (int k = 0; k < 16; ++k) {
        int shift = (int)round(offsets[k] * a->rate / 1000);
        int begin = (a->cursor - shift - count + RING_SIZE * 2) % RING_SIZE;
        copy_ring(a, begin, count, a->scratch);
        amplitudes[k] = probe_tone_amplitude(a->scratch, count, a->rate, pitch.frequency);
        if (k == 0 && amplitudes[k] <= 0.0003) return false;
        if (k >= 12) old = fmax(old, amplitudes[k]);
        else if (k > 0 && k <= 10 && time - offsets[k] / 1000.0 > a->last_onset + a->onset.minimum_interval &&
                 amplitudes[k] < trough) {
            trough = amplitudes[k];
            trough_index = k;
        }
    }
    if (!(trough < old * 0.60 && amplitudes[0] > fmax(0.0003, trough * 1.25)) || trough_index == 0) return false;
    double rise = 0;
    int rise_index = -1;
    for (int k = 0; k < trough_index; ++k) {
        double gain = amplitudes[k] - amplitudes[k + 1];
        if (gain > rise) { rise = gain; rise_index = k; }
    }
    if (rise_index < 0) return false;
    double fall = 0;
    for (int k = rise_index + 1; k < 15; ++k) fall = fmax(fall, amplitudes[k + 1] - amplitudes[k]);
    if (!(rise > fall * 1.25)) return false;
    int begin = (a->cursor - count + RING_SIZE) % RING_SIZE;
    copy_ring(a, begin, count, a->scratch);
    double half_bin = a->rate / count * 0.5;
    double lower = probe_tone_amplitude(a->scratch, count, a->rate, pitch.frequency - half_bin);
    double upper = probe_tone_amplitude(a->scratch, count, a->rate, pitch.frequency + half_bin);
    if (amplitudes[0] <= fmax(lower, upper)) return false;

    // Infer a source sample from the largest past 8ms rise. Its actual saved
    // callback availability keeps all retrospective evidence waiting measured.
    *sample_offset = (int)round(offsets[rise_index] * a->rate / 1000);
    *recovery_ratio = amplitudes[0] / fmax(trough, 1e-12);
    int evidence_index = (a->cursor - *sample_offset - 1 + RING_SIZE) % RING_SIZE;
    return isfinite(a->sample_times[evidence_index]) && isfinite(a->available_times[evidence_index]);
}

static ProbePitch motion_pitch(StreamingAnalyzer *a, int *count) {
    ProbePitch result = {0};
    for (int attempt = 0; attempt < 2; ++attempt) {
        if (*count > 2048 || a->total < (uint64_t)*count) break;
        for (int i = 0; i < 3; ++i) if (attack_sizes[i] >= *count) {
            copy_window(a, *count);
            result = probe_pitch_count(a->attack_dsp[i], a->scratch, (uint32_t)*count, a->rate,
                                       portable_gate_analysis_threshold_db(&a->gate));
            break;
        }
        if (!(result.frequency > 0 && result.clarity >= .95)) break;
        if (*count / a->rate >= 2.5 / result.frequency) return result;
        if (!attempt) *count = (int)fmax(*count + 1, ceil(2.5 * a->rate / result.frequency));
    }
    result.frequency = 0;
    return result;
}

static bool analyze_pitch(StreamingAnalyzer *a, double time, double available_time, StreamingPitchCallback callback, StreamingOnsetCallback onset_callback, void *context) {
    double start = now(a);
    if (a->guitar_bank) feed_guitar_bank(a);
    feed_model(a);
    ProbePitch result = {0};
    bool used_attack_window = false;
    bool pitch_motion = false;
    double motion_prediction_cents = 0;
    a->actual_window = a->window;
    double age = time - a->last_onset;
    if (age >= 0 && age < 0.10) {
        int count = (int)(age * a->rate); if (count > 2048) count = 2048;
        int original_count = count;
        if (a->high_attack_frequency >= 300) {
            int high_count = (int)ceil(4 * a->rate / a->high_attack_frequency);
            if (high_count < 512) high_count = 512;
            if (count > high_count) count = high_count;
        }
        if (count >= 256) for (int i = 0; i < 3; ++i) if (attack_sizes[i] >= count) {
            copy_window(a, count);
            ProbePitch attack = probe_pitch_count(a->attack_dsp[i], a->scratch, (uint32_t)count,
                                                   a->rate, portable_gate_analysis_threshold_db(&a->gate));
            if (attack.frequency > 0 && attack.clarity >= 0.90 && (double)count / a->rate >= 2.5 / attack.frequency) {
                if (count == original_count || fabs(1200 * log2(attack.frequency / a->high_attack_frequency)) < 35) {
                    result = attack; a->actual_window = count; used_attack_window = true;
                }
            }
            break;
        }
        if (!used_attack_window && count != original_count && original_count >= 256) for (int i = 0; i < 3; ++i) if (attack_sizes[i] >= original_count) {
            copy_window(a, original_count);
            ProbePitch attack = probe_pitch_count(a->attack_dsp[i], a->scratch, (uint32_t)original_count, a->rate, portable_gate_analysis_threshold_db(&a->gate));
            if (attack.frequency > 0 && attack.clarity >= .90 && original_count / a->rate >= 2.5 / attack.frequency) {
                result = attack; a->actual_window = original_count; used_attack_window = true;
            }
            break;
        }
    }
    if (!used_attack_window) {
        copy_window(a, a->window);
        result = probe_pitch(a->pitch_dsp, a->scratch, a->rate, portable_gate_analysis_threshold_db(&a->gate));
    }
    a->analysis_profile = used_attack_window && result.frequency >= 300 ? "high_frequency" : "balanced";
    if (age >= 0 && age < .10 && used_attack_window && result.frequency >= 300 && result.clarity >= .95 &&
        a->recognition_midi >= 64 && a->attack_count == 1 && a->attack_notes[0] == a->recognition_midi)
        a->high_attack_frequency = result.frequency;
    if (a->total >= 4096 && a->window < 4096 && a->active_count <= 1 && !a->polyphonic_attack &&
        (a->gate.is_open || result.rms_db >= portable_gate_effective_db(&a->gate)) &&
        (result.frequency <= 0 || result.frequency < 65)) {
        copy_window(a, 4096);
        ProbePitch low = probe_pitch(a->poly_dsp, a->scratch, a->rate, portable_gate_analysis_threshold_db(&a->gate));
        if (low.frequency > 0 && low.frequency < 110 && low.clarity >= .95) {
            result = low; a->actual_window = 4096; a->analysis_profile = "low_frequency";
        }
    }
    // A verified fast trajectory may bridge one estimator dropout. Its
    // reference expires after four hops; each output still requires new
    // agreeing raw short observations. The separately diagnosed output
    // prediction never feeds back into these references.
    bool fast_reference_fresh = a->fast_motion_frequency > 0 && a->fast_motion_time >= a->last_onset &&
        time >= a->fast_motion_time && time - a->fast_motion_time <= 4 * HOP / a->rate + 1e-9;
    double previous_motion = fast_reference_fresh ? a->fast_motion_frequency :
        a->latest.pitch_stable ? a->latest.raw_frequency : 0;
    if (age >= .10 && a->gate.is_open && a->attack_count <= 1 && !a->polyphonic_attack && previous_motion > 0) {
        double movement = result.frequency > 0 ? 1200 * log2(result.frequency / previous_motion) : 0;
        int reference_count = (int)ceil(4 * a->rate / previous_motion);
        if (reference_count < 512) reference_count = 512;
        int count = (int)ceil(2.5 * a->rate / previous_motion);
        if (count < 256) count = 256;
        if ((fabs(movement) > .5 || result.clarity < .90 || fast_reference_fresh) && reference_count <= 2048 && a->total >= (uint64_t)reference_count) {
            ProbePitch moving = motion_pitch(a, &count);
            if (moving.frequency <= 0) {
                count = (int)ceil(3 * a->rate / previous_motion); if (count < 512) count = 512;
                moving = motion_pitch(a, &count);
            }
            if (moving.frequency > 0) {
                double step = 1200 * log2(moving.frequency / previous_motion);
                for (int i = 0; i < 3; ++i) if (attack_sizes[i] >= reference_count) {
                    copy_window(a, reference_count);
                    ProbePitch reference = probe_pitch_count(a->attack_dsp[i], a->scratch, (uint32_t)reference_count,
                                                            a->rate, portable_gate_analysis_threshold_db(&a->gate));
                    double slope = reference.frequency > 0 ? 1200 * log2(moving.frequency / reference.frequency) : 0;
                    bool ordinary_agrees = result.clarity < .90 || (result.frequency > 0 && fabs(1200 * log2(moving.frequency / result.frequency)) < 300);
                    bool steep = fabs(step) > 30 && fabs(slope) > 20 && step * slope > 0;
                    if (reference.frequency > 0 && reference.clarity >= .90 && fabs(step) < 200 && fabs(slope) < 120 &&
                        (steep || fast_reference_fresh) && ordinary_agrees) {
                        if (steep) { a->fast_motion_frequency = moving.frequency; a->fast_motion_time = time; }
                        if (steep && reference_count > count)
                            motion_prediction_cents = fmax(-50, fmin(50, .75 * slope * count / (reference_count - count)));
                        result = moving; a->actual_window = count; a->analysis_profile = "pitch_motion"; pitch_motion = true;
                    }
                    break;
                }
            }
        }
    }
    // A coherent monophonic trajectory needs temporal resolution after the
    // attack, too. Require agreement with the independent ordinary window;
    // never let a short-window octave or a polyphonic tail replace the lead.
    if (!pitch_motion && age >= .10 && a->gate.is_open && a->attack_count <= 1 && !a->polyphonic_attack &&
        a->latest.pitch_stable && a->latest.raw_frequency > 0 && result.frequency > 0 && result.clarity >= .90) {
        double movement = 1200 * log2(result.frequency / a->latest.raw_frequency);
        int count = (int)ceil(4 * a->rate / result.frequency);
        if (count < 512) count = 512;
        if (fabs(movement) > .5 && fabs(movement) < 300 && count <= 2048 && a->total >= (uint64_t)count) {
            for (int i = 0; i < 3; ++i) if (attack_sizes[i] >= count) {
                copy_window(a, count);
                ProbePitch moving = probe_pitch_count(a->attack_dsp[i], a->scratch, (uint32_t)count, a->rate, portable_gate_analysis_threshold_db(&a->gate));
                if (moving.frequency > 0 && moving.clarity >= .95 && fabs(1200 * log2(moving.frequency / result.frequency)) < 300 &&
                    fabs(1200 * log2(moving.frequency / a->latest.raw_frequency)) < 160) {
                    result = moving; a->actual_window = count; a->analysis_profile = "pitch_motion";
                    pitch_motion = true;
                }
                break;
            }
        }
    }
    bool was_calibrating = a->gate.calibrating;
    bool low_legato_open = a->gate.is_open && !was_calibrating;
    // A chord can be aperiodic to the single-pitch estimator while its separated
    // voices remain stable. Do not learn that musical sustain as rising noise.
    // These voices are refreshed every four hops and cleared on gate/history
    // reset; they only protect learning, never open the gate or create attacks.
    bool poly_voiced = false;
    for (int i = 0; i < a->voice_count; ++i) {
        StreamingVoice v = a->voices[i];
        if (v.stable && v.note.confidence >= 0.5 && v.note.level_db >= portable_gate_closing_db(&a->gate)) {
            poly_voiced = true; break;
        }
    }
    if (!portable_gate_observe(&a->gate, result.rms_db, result.frequency > 0 || poly_voiced, (double)HOP / a->rate)) return false;
    double recovery_start = now(a);
    int sample_offset = 0;
    double recovery_ratio = 0;
    if (isfinite(available_time) && causal_repick(a, result, time, &sample_offset, &recovery_ratio)) {
        int evidence_index = (a->cursor - sample_offset - 1 + RING_SIZE) % RING_SIZE;
        PortableOnset event = {a->sample_times[evidence_index], a->available_times[evidence_index],
            1, result.rms_db, portable_gate_effective_db(&a->gate), recovery_ratio, -1, PORTABLE_ONSET_PERIODIC};
        a->onset.last_onset = event.time;
        a->onset.quiet_armed = a->onset.rise_armed = false;
        a->onset.damping_at = a->onset.notch_at = a->onset.notch_since = a->onset.settled_since = -INFINITY;
        a->onset.damping_low = INFINITY;
        ++a->onset.events;
        a->onset.selected_band = -1;
        a->onset.last_reason = "periodic_recovery";
        a->onset.last_rise = recovery_ratio;
        register_onset(a, &event, onset_callback, context);
        a->periodic_midi = a->causal_midi;
        age = time - event.time;
    }
    double recovery_elapsed = (now(a) - recovery_start) * 1000;
    double elapsed = (now(a) - start) * 1000;
    int mono = result.frequency > 0 && result.clarity >= 0.90 ? (int)round(69 + 12 * log2(result.frequency / 440)) : -1;
    bool growth = periodic_growth(a, result, age);
    // Keep independent growth evidence through the subsequent stability frames.
    if (growth) a->periodic_midi = mono;
    // Bridge stability of unconfirmed growth, not an already confirmed
    // subharmonic which needs to remain open to a later correction.
    double continuation_clarity = a->recognition_midi == a->periodic_midi ? 0.95 : 0.90;
    bool continuation = a->periodic_midi >= 0 && mono == a->periodic_midi && result.clarity >= continuation_clarity && age >= 0 && age < 0.25;
    bool direct = growth || continuation;
    ++a->pitch_counter;
    update_polyphony(a, time, mono, result.clarity, direct);
    if (a->polyphonic_attack && age >= 0 && age <= .160) a->analysis_profile = "polyphonic";
    if (a->onset_id > 0 && a->technique_fed_total < a->total) {
        while (a->technique_fed_total < a->total) {
            int position = (int)(a->technique_fed_total % RING_SIZE);
            size_t count = (size_t)(a->total - a->technique_fed_total);
            if (count > RING_SIZE - (size_t)position) count = RING_SIZE - (size_t)position;
            technique_detector_feed(&a->technique, a->ring + position, count);
            a->technique_fed_total += count;
        }
    }
    double f = was_calibrating || a->gate.calibrating || !a->gate.is_open ? 0 : result.frequency;
    bool foreground_lead = false;
    const char *rejection = a->gate.calibrating ? "calibrating" : (!a->gate.is_open ? "gate_closed" : "aperiodic");
    if (a->gate.calibrating || !a->gate.is_open) clear_chord(a);
    if (!a->gate.is_open) a->gate_midi = -1;
    if (a->gate.is_open && !a->gate.calibrating && in_range(a, a->foreground_midi) && age >= 0 && age < 0.25 && !direct && !pitch_motion) {
        int current = f > 0 ? (int)round(69 + 12 * log2(f / 440)) : -1;
        if (current != a->foreground_midi) {
            int index = a->foreground_midi - a->fast_poly.midi_min;
            if (index >= 0 && index < a->fast_poly.candidate_count && a->fast_poly.frequencies[index] > 0) {
                f = a->fast_poly.frequencies[index]; foreground_lead = true;
            }
        }
    }
    if (f > 0) {
        int candidate = (int)round(69 + 12 * log2(f / 440));
        if (result.rms_db >= portable_gate_effective_db(&a->gate) || a->gate_midi < 0) a->gate_midi = candidate;
        else if (candidate != a->gate_midi) { f = 0; rejection = "below_open_new_note"; }
    }
    if (f > 0) rejection = "none";
    double decision = now(a), cents = 0; int midi = -1;
    if (f > 0) {
        double fractional = 69 + 12 * log2(f / 440);
        midi = (int)round(fractional); cents = (fractional - midi) * 100;
        // Do not confirm a weak candidate merely because a moving pitch stays
        // inside one rounded semitone for two frames.
        bool steady = !a->awaiting_pitch || result.clarity >= 0.95 || fabs(cents - a->latest.raw_cents) <= 8;
        a->valid_frames = midi == a->last_midi && steady ? a->valid_frames + 1 : 1; a->last_midi = midi;
        bool stable = a->valid_frames >= 2 && age >= 2 / f;
        bool fresh = age * a->rate >= a->actual_window && (double)a->actual_window / a->rate >= 2 / f;
        bool new_component = a->foreground_midi == midi && a->foreground_frames >= 3;
        bool existed = midi == a->pre_attack_midi || (in_range(a, midi) && a->baseline[midi - minimum(a)] >= portable_gate_closing_db(&a->gate));
        bool evidence = (fresh && (!existed || direct)) || new_component;
        bool first = a->awaiting_pitch && stable && evidence && (a->extended || result.clarity >= 0.90);
        bool corrected = !a->awaiting_pitch && stable && evidence && a->recognition_midi != midi && age < 0.080;
        if ((first || corrected) && isfinite(a->last_available) && decision >= a->last_available) {
            a->pitch_after_onset = fmax(0, age * 1000); a->awaiting_pitch = false;
            a->recognition_latency = (decision - a->last_available) * 1000;
            a->sample_latency = (decision - a->last_onset) * 1000;
            a->recognition_host = decision; a->recognition_midi = midi; ++a->recognition_revision;
            if (growth) a->periodic_midi = midi;
            if (first) a->first_recognition_host = decision;
            record_latency(a, a->recognition_latency, a->onset_id);
        }
    } else { a->valid_frames = 0; a->last_midi = -1; }
    if (direct && midi == mono && a->recognition_midi == midi) {
        if (!a->extended) { a->attack_count = 1; a->attack_notes[0] = midi; }
        else if (in_range(a, midi)) {
            // Early nearby MPM estimates revise one voice. No fully post-attack
            // long window has yet confirmed them as independent chord members.
            if (age < fmin(0.080, 4096.0 / a->rate) && a->recognition_revision > 1) {
                for (int other = midi - 2; other <= midi + 2; ++other) {
                    if (other == midi || !in_range(a, other)) continue;
                    int index = other - minimum(a);
                    // Keep a rolled second voice with independent spectral support.
                    if (a->attacked[index] && (a->growth_frames[index] < 3 || !active_contains(a, other)))
                        a->attacked[index] = false;
                }
            }
            a->attacked[midi - minimum(a)] = true;
            collect_attacked(a);
        }
    }
    bool measured_components = a->extended && a->attack_count && a->onset_id > 0;
    if (measured_components && a->first_recognition_host == 0 && isfinite(a->last_available) && decision >= a->last_available) {
        a->pitch_after_onset = fmax(0, age * 1000); a->awaiting_pitch = false;
        a->recognition_latency = (decision - a->last_available) * 1000;
        a->sample_latency = (decision - a->last_onset) * 1000;
        a->recognition_host = a->first_recognition_host = decision;
        a->recognition_midi = a->attack_notes[0];
        for (int i = 0; i < a->attack_count; ++i) if (a->attack_notes[i] == midi) a->recognition_midi = midi;
        ++a->recognition_revision;
        record_latency(a, a->recognition_latency, a->onset_id);
    }
    if (a->tuning_enabled) update_tuning(a, time);
    StreamingPitch *p = &a->latest; memset(p, 0, sizeof(*p));
    if (a->has_slide_pair && a->fast_source_end_frame == a->total) {
        p->slide_pair = a->slide_pair;
        p->slide_pair_window_ms = a->fast_poly.window_ms;
        p->slide_pair_end_frame = a->total;
    }
    p->periodic_recovery_dsp_ms = recovery_elapsed; p->onset_method = a->last_onset_method;
    p->frequency = f; p->midi = midi; p->cents = cents; p->clarity = result.clarity; p->rms_db = result.rms_db; p->peak = result.peak;
    p->raw_frequency = f; p->raw_midi = midi; p->raw_cents = cents;
    p->lead_observation.source = "none";
    if (f > 0 && isfinite(time)) {
        p->lead_observation = (StreamingLeadObservation){foreground_lead ? "fast_polyphonic_foreground" : "mpm", f,
            foreground_lead ? a->fast_observed_host : time,
            1000.0 * (foreground_lead ? 2048 : a->actual_window) / a->rate,
            foreground_lead ? a->fast_source_end_frame : a->total};
    }
    p->motion_prediction_cents = f > 0 && pitch_motion ? motion_prediction_cents : 0;
    p->pitch_estimation_method = p->motion_prediction_cents != 0 ? "mpm_motion_endpoint_prediction" : "mpm";
    if (p->motion_prediction_cents != 0) {
        // Output-only endpoint prediction. All attack, growth, stability and
        // next-hop raw references above remain based on measured MPM f0.
        p->frequency *= pow(2, p->motion_prediction_cents / 1200);
        double fractional = 69 + 12 * log2(p->frequency / 440);
        p->midi = (int)round(fractional); p->cents = (fractional - p->midi) * 100;
    }
    p->clipping = result.peak >= 0.99; p->dsp_ms = elapsed; p->window_ms = 1000.0 * a->actual_window / a->rate; p->hop_ms = 1000.0 * HOP / a->rate;
    p->analysis_age_ms = isfinite(time) ? fmax(0, (decision - time) * 1000) : -1;
    p->sample_host_seconds = isfinite(time) ? time : 0; p->available_host_seconds = isfinite(available_time) ? available_time : 0;
    p->pitch_after_onset_ms = a->pitch_after_onset; p->pitch_stable = a->valid_frames >= 2 || pitch_motion; p->onset_id = a->onset_id;
    p->recognition_latency_ms = a->recognition_latency; p->sample_to_recognition_ms = a->sample_latency;
    p->recognition_host_seconds = a->recognition_host; p->first_recognition_host_seconds = a->first_recognition_host;
    p->recognition_revision = a->recognition_revision; p->recognition_final = age >= (a->extended ? 0.160 : 0.080);
    p->decision_host_seconds = decision; p->recognition_measured = a->recognition_latency >= 0 && (a->recognition_midi == midi || measured_components);
    p->polyphonic_attack_measured = measured_components; p->onset_host_seconds = isfinite(a->last_onset) ? a->last_onset : 0;
    p->onset_available_host_seconds = isfinite(a->last_available) ? a->last_available : 0;
    p->timestamp_valid = isfinite(time); p->discontinuities = a->discontinuities; p->pitch_rejection = rejection;
    p->gate = a->gate; p->polyphonic_dsp_ms = a->poly_ms; p->fast_polyphonic_dsp_ms = a->fast_ms; p->extended_guitar = a->extended;
    p->poly_midi_min = minimum(a); p->poly_candidate_count = candidates(a);
    p->note_count = project_stable_notes(a, p->notes);
    GGVibrationVoices candidates_now = {0, 0};
    if (p->pitch_stable) gg_vibration_add(&candidates_now, p->midi);
    for (int j = 0; j < p->note_count; ++j)
        if (p->notes[j].stable) gg_vibration_add(&candidates_now, p->notes[j].note.midi);
    gg_vibration_project(&a->vibration, candidates_now, a->ring, RING_SIZE, a->cursor,
                         a->total >= a->model_epoch ? a->total - a->model_epoch : 0, (int)a->rate, a->onset_id,
                         a->verify_vibration && a->extended && !a->tuning_enabled && a->gate.is_open && !a->gate.calibrating);
    if (gg_vibration_blocked(&a->vibration, p->midi)) p->pitch_stable = false;
    for (int j = 0; j < p->note_count; ++j)
        if (gg_vibration_blocked(&a->vibration, p->notes[j].note.midi)) p->notes[j].stable = false;
    p->active_count = project_active_midis(a, p->notes, p->note_count, p->active_midis);
    p->onset_count = a->attack_count; memcpy(p->onset_notes, a->attack_notes, sizeof(a->attack_notes));
    p->analysis_profile = a->analysis_profile;
    int explanatory[PROBE_POLY_NOTES], explanatory_count = continuous_explanations(a, time, explanatory);
    copy_attack_evidence(p, a->evidence, a->partial_evidence, explanatory, explanatory_count, minimum(a), candidates(a), a->rate, a->evidence_observed_until,
                        p->recognition_final && a->evidence_observed_until >= a->last_onset + (a->extended ? .160 : .080));
    p->technique = *technique_detector_result(&a->technique);
    p->causal_model = a->model_result; p->model_available = model_available(a, time);
    p->model_source_host_seconds = p->model_available ? a->model_source_host : 0;
    p->model_row_age_ms = p->model_available ? fmax(0, (time - a->model_source_host) * 1000) : -1;
    p->model_rejected_count = a->model_rejected_count;
    memcpy(p->model_rejected_midis, a->model_rejected_midis, sizeof(a->model_rejected_midis));
    p->model_refinement = a->model_refinement;
    p->tuning_enabled = a->tuning_enabled; p->tuning = a->tuning;
    p->chords_enabled = a->chords_enabled; p->chord = a->chord;
    a->has_pitch = true;
    // Historical attack revisions are separate evidence packets. Leave latest
    // on the current observation, and emit it last for live-state consumers.
    emit_pending_attacks(a, time, callback, context);
    recognition_stats(a, p);
    if (a->low_legato) {
        // The optional witness cannot change the primary DSP's decision clock.
        LowLegatoBatch low_legato = {.analyzer = a};
        feed_low_legato(a, &low_legato, low_legato_open);
        p->low_legato_epoch = a->low_legato_epoch;
        if (isfinite(decision) && time <= decision + 0.000001 && low_legato.count > 0) {
            p->low_legato_observation_count = low_legato.count;
            memcpy(p->low_legato_observations, low_legato.observations,
                   (size_t)low_legato.count * sizeof(*low_legato.observations));
        }
    }
    p->phase_legato_available = false;
    if (a->phase_legato) {
        const bool gate_open = a->gate.is_open && !a->gate.calibrating;
        if (low_legato_open && !gate_open) {
            phase_harmonic_interrupt(a->phase_legato, a->total);
        } else if (!low_legato_open && gate_open) {
            phase_harmonic_reset(a->phase_legato, a->total);
        } else if (gate_open && a->partial_onset_valid && p->onset_count == 1 && p->recognition_measured &&
                   isfinite(decision) && isfinite(available_time) && time <= decision + .000001 &&
                   phase_harmonic_observe(a->phase_legato, a->ring, RING_SIZE, a->total - 1, a->partial_onset_frame,
                                         p->onset_id, p->onset_notes[0], &p->phase_legato)) {
            double first = a->sample_times[p->phase_legato.begin_frame % RING_SIZE];
            double last = a->sample_times[(p->phase_legato.end_frame - 1) % RING_SIZE];
            if (isfinite(first) && isfinite(last) && first > 0 && first < last && last <= time) {
                p->phase_legato_available = true;
                p->phase_legato_start_host = first;
                p->phase_legato_end_host = last;
            }
        }
    }
    if (a->bend_pair_armed) {
        const bool gate_open = a->gate.is_open && !a->gate.calibrating;
        if (low_legato_open && !gate_open) {
            bend_pair_interrupt(a->bend_pair, a->total);
        } else if (gate_open && a->partial_onset_valid && p->onset_id > 0 && isfinite(p->onset_host_seconds) &&
                   p->onset_host_seconds > 0 && isfinite(decision) && isfinite(available_time) &&
                   time > 0 && time <= available_time + .000001 && available_time <= decision + .000001 &&
                   bend_pair_observe(a->bend_pair, a->ring, RING_SIZE, a->total, a->partial_onset_frame,
                                     p->onset_id, &p->bend_pair) &&
                   p->bend_pair.end_frame > 0 && p->bend_pair.end_frame <= a->total &&
                   a->total - p->bend_pair.end_frame < RING_SIZE) {
            double observed = a->sample_times[(p->bend_pair.end_frame - 1) % RING_SIZE];
            if (isfinite(observed) && observed >= p->onset_host_seconds && observed <= time) {
                p->bend_pair_revision = a->bend_pair_revision;
                p->bend_pair_sample_host_seconds = observed;
            }
        }
    }
    if (callback) callback(context, p);
    return true;
}

bool streaming_analyzer_feed(StreamingAnalyzer *a, const float *samples, const double *times,
    const double *available_times, size_t count, StreamingOnsetCallback onset_callback,
    StreamingPitchCallback pitch_callback, void *context) {
    if (!a || (!samples && count) || (!times && count)) return false;
    for (size_t i = 0; i < count; ++i) {
        double time = times[i], available = available_times ? available_times[i] : time;
        double previous_time = a->last_time;
        if (isfinite(previous_time) && isfinite(time) && fabs(time - previous_time - 1 / a->rate) > 0.001) {
            ++a->discontinuities; reset_history(a);
        } else if ((a->low_legato || a->phase_legato || a->bend_pair_armed) && isfinite(previous_time) &&
                   isfinite(time) && time - previous_time > 1.5 / a->rate) {
            // A small gap is insufficient to reset legacy pitch, but this
            // witness needs a complete, contiguous waveform window.
            reset_low_legato(a);
            phase_harmonic_interrupt(a->phase_legato, a->total);
            bend_pair_interrupt(a->bend_pair, a->total);
        }
        a->last_time = time;
        float value = isfinite(samples[i]) ? samples[i] : 0;
        a->sample_times[a->cursor] = time;
        a->available_times[a->cursor] = available;
        a->ring[a->cursor] = value; a->cursor = (a->cursor + 1) % RING_SIZE; ++a->total; ++a->since_pitch;
        if ((a->low_legato || a->phase_legato || a->bend_pair_armed) &&
            (!isfinite(samples[i]) || !isfinite(time) || !isfinite(available) || time <= 0 ||
             time > available + 0.000001 || (isfinite(previous_time) && time <= previous_time))) {
            reset_low_legato(a);
            phase_harmonic_interrupt(a->phase_legato, a->total);
            bend_pair_interrupt(a->bend_pair, a->total);
        }
        // The legacy lanes tolerate a nonfinite sample as silence. Independent
        // bank evidence must start a fresh epoch after that actual input gap.
        if (a->guitar_bank && !isfinite(samples[i])) {
            guitar_attack_bank_reset(a->guitar_bank);
            a->bank_epoch = a->bank_fed_total = a->total;
        }
        PortableOnset event;
        if (!a->gate.calibrating && portable_onset_feed(&a->onset, value, time, available, a->rate,
                                                       portable_gate_effective_db(&a->gate), &event)) {
            register_onset(a, &event, onset_callback, context);
        }
        if (a->total >= 512 && a->since_pitch >= HOP) {
            a->since_pitch = 0;
            if (!analyze_pitch(a, time, available, pitch_callback, onset_callback, context)) return false;
        }
        if (a->score_callback || a->voicing_callback || a->joint_callback) {
            if (!isfinite(samples[i]) || !isfinite(time) || !isfinite(available)) reset_score_history(a);
            else {
                if (a->voicing_callback && a->total % 256 == 0) publish_voicing(a);
                if (a->joint_callback && a->total % 256 == 0) publish_joint_dyad(a);
                if (a->score_callback && (a->total - a->score_epoch) % 256 == 0) feed_score_points(a, true);
            }
        }
    }
    return true;
}
