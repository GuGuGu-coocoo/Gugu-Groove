// Portable streaming analyzer shared by the Windows input service and checks.
// All methods are called by one consumer thread, never a hardware callback.
#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include "../Sources/ProbeCore.h"
#include "noise_gate.h"
#include "onset_detector.h"
#include "technique_detector.h"

typedef struct StreamingAnalyzer StreamingAnalyzer;
typedef double (*StreamingClock)(void *context);
typedef void (*StreamingPublicOnsetCallback)(void *context, int discontinuities, int midi, float onset_logit, float presence_logit,
    double estimated_host_seconds, double observed_host_seconds, double available_host_seconds, double decision_host_seconds);
bool streaming_analyzer_observe_public_onsets(StreamingAnalyzer *a, StreamingPublicOnsetCallback callback, void *context);
typedef void (*StreamingScorePointCallback)(void *context, int revision, int discontinuities,
    double onset, double sample, double available, double decision, const ScorePointEvidence *evidence);
bool streaming_analyzer_set_score_points(StreamingAnalyzer *a, int revision, const int *midis, int count,
    StreamingScorePointCallback callback, void *context);
typedef void (*StreamingVoicingCallback)(void *context, int revision, int discontinuities,
    double onset, double sample, double available, double decision, const char *path, const AcousticVoicingHit *hit);
// Schedule on the consumer, in the same target revision as score points.
bool streaming_analyzer_set_voicing(StreamingAnalyzer *a, const int *midis, int count, int root_pc,
                                    StreamingVoicingCallback callback);
// Selected only by a single fixed-pitch upper-string score position.
bool streaming_analyzer_set_upper_string_expert(StreamingAnalyzer *a, const int *midis, int count, bool enabled);
typedef void (*StreamingJointDyadCallback)(void *context, int revision, int discontinuities,
    double onset, double sample, double available, double decision, const JointDyadHit *hit);
// Optional dyad-only model. Unsupported device rates leave the other routes available.
void streaming_analyzer_set_joint_dyad(StreamingAnalyzer *a, const int *midis, int count,
                                       StreamingJointDyadCallback callback);
typedef void (*StreamingGuitarAttackCallback)(void *context, int midi, double confidence,
    double estimated_host_seconds, double observed_host_seconds, double available_host_seconds);

typedef struct {
    bool stable;
    int midi;
    double frequency, cents, clarity, sample_host_seconds, window_ms, dsp_ms;
} StreamingTuning;

typedef struct {
    ProbePolyNote note;
    bool stable;
    bool actual_partial_support;
    // Actual PCM observation frontier, retained when the voice is cached.
    // source_end_frame is exclusive; observed_host_seconds belongs to frame end-1.
    double observed_host_seconds, window_ms;
    uint64_t source_end_frame;
} StreamingVoice;

typedef struct {
    const char *source; // mpm, fast_polyphonic_foreground, or none
    double frequency, observed_host_seconds, window_ms;
    uint64_t source_end_frame;
} StreamingLeadObservation;

// A 256-sample pitch hop can span 32 ms at the minimum 8 kHz rate.
enum { STREAMING_LOW_LEGATO_ROWS = 7 };
typedef struct {
    int midi, odd_partials;
    double source_begin_host_seconds, source_end_host_seconds;
    double support, margin, periodicity;
} StreamingLowLegatoObservation;

// Bound to one attack, not the continuous notes array. Peak fields never decay.
// support_ms counts supported analysis hops, not physical note duration.
typedef struct {
    int onset_id, midi;
    double level_db, amplitude, peak_level_db, peak_amplitude, relative_energy;
    double confidence, first_observed_host_seconds, last_observed_host_seconds;
    double window_ms, support_ms;
    double last_growth_host_seconds;
    uint32_t harmonic_support, flags, growth_hops, spectral_support_hops;
    bool fundamental_growth;
    // Counter-only direct PCM evidence; confidence remains unassigned (zero).
    bool actual_partial_support, spectral_peak;
} StreamingAttackEvidence;

typedef struct {
    int root, quality;
    double score, margin, chroma[12], window_ms, dsp_ms;
    ProbeChordAlternatives alternatives;
} StreamingChord;

typedef struct {
    bool applied, coverage_used;
    double raw_fit, fit, raw_coverage, coverage, source_host_seconds, window_ms;
    int prior_midis[PROBE_POLY_NOTES], prior_count;
    int veto_midi;
} StreamingModelRefinement;

typedef struct {
    double frequency, cents, clarity, rms_db, peak, dsp_ms, window_ms, hop_ms;
    double raw_frequency, raw_cents, motion_prediction_cents;
    int raw_midi;
    StreamingLeadObservation lead_observation;
    // Independent continuity marker. Zero denotes a disabled or historical packet.
    uint64_t low_legato_epoch;
    StreamingLowLegatoObservation low_legato_observations[STREAMING_LOW_LEGATO_ROWS];
    int low_legato_observation_count;
    bool phase_legato_available;
    PhaseHarmonicObservation phase_legato;
    double phase_legato_start_host, phase_legato_end_host;
    uint64_t slide_pair_end_frame;
    double slide_pair_window_ms;
    ProbeSlidePair slide_pair;
    int bend_pair_revision;
    BendPairObservation bend_pair;
    double bend_pair_sample_host_seconds;
    const char *pitch_estimation_method;
    double periodic_recovery_dsp_ms;
    double analysis_age_ms, sample_host_seconds, available_host_seconds;
    double pitch_after_onset_ms, recognition_latency_ms, sample_to_recognition_ms;
    double recognition_host_seconds, first_recognition_host_seconds, decision_host_seconds;
    double onset_host_seconds, onset_available_host_seconds, polyphonic_dsp_ms, fast_polyphonic_dsp_ms;
    double recognition_median_ms, recognition_p95_ms;
    int midi, onset_id, recognition_revision, discontinuities;
    int recognition_count;
    bool clipping, pitch_stable, recognition_final, recognition_measured;
    bool attack_revision_only;
    bool polyphonic_attack_measured, timestamp_valid, extended_guitar;
    const char *pitch_rejection, *onset_method;
    PortableNoiseGate gate; // Snapshot: levels pointer is analyzer-owned and may change on the next feed.
    int poly_midi_min, poly_candidate_count;
    StreamingVoice notes[PROBE_POLY_NOTES];
    int note_count, active_midis[PROBE_POLY_NOTES], active_count;
    int onset_notes[PROBE_POLY_CANDIDATES], onset_count;
    StreamingAttackEvidence onset_evidence[PROBE_POLY_CANDIDATES];
    int onset_evidence_count;
    // Independent short-window growth is useful counterevidence even when a
    // brief voice ends before long-window attack confirmation. Never score it.
    StreamingAttackEvidence onset_candidates[PROBE_POLY_CANDIDATES];
    int onset_candidate_count;
    bool onset_evidence_complete;
    double onset_evidence_observed_until_host_seconds;
    const char *analysis_profile;
    PortableTechniqueResult technique;
    // Same-epoch causal observation. Historical revisions carry the old
    // onset's frozen model result; age still uses the packet's sample time.
    CausalPitchResult causal_model;
    double model_source_host_seconds, model_row_age_ms;
    bool model_available;
    int model_rejected_midis[PROBE_POLY_NOTES], model_rejected_count;
    StreamingModelRefinement model_refinement;
    bool chords_enabled;
    StreamingChord chord;
    bool tuning_enabled;
    StreamingTuning tuning;
} StreamingPitch;

typedef void (*StreamingOnsetCallback)(void *context, int onset_id, const PortableOnset *onset);
typedef void (*StreamingPitchCallback)(void *context, const StreamingPitch *pitch);

// Lane status sampled by the consumer at its chosen frame rate. Pointers
// are borrowed from the analyzer. Consume before its next update.
typedef struct {
    double rate, polyphonic_dsp_ms, fast_polyphonic_dsp_ms;
    bool has_pitch, chords_enabled, extended_guitar;
    int poly_midi_min, poly_candidate_count, max_voices;
    StreamingPitch pitch;
    StreamingChord chord;
    const PortableNoiseGate *gate;
    const PortableOnsetDetector *onset;
    int input_bins[PROBE_LINE_CAPACITY];
    int input_bin_count;
    bool has_input_spectrum;
    double input_spectrum[PROBE_INPUT_BANDS];
    StreamingVoice polyphony[PROBE_POLY_NOTES];
    int polyphony_count;
    float waveform[256];
    size_t waveform_count;
} StreamingFrame;

StreamingAnalyzer *streaming_analyzer_create(double rate, int window, double gate_db,
    bool automatic, double margin_db, bool chords, bool tuning, bool extended,
    StreamingClock clock, void *clock_context);
void streaming_analyzer_destroy(StreamingAnalyzer *a);
// Optional continuous evidence, independent of attack identity. Allocate only
// on the consumer's configuration path, before feeding capture samples.
bool streaming_analyzer_set_low_legato_witness(StreamingAnalyzer *a, bool enabled);
bool streaming_analyzer_low_legato_witness_enabled(const StreamingAnalyzer *a);
bool streaming_analyzer_set_phase_legato_witness(StreamingAnalyzer *a, bool enabled);
bool streaming_analyzer_phase_legato_witness_enabled(const StreamingAnalyzer *a);
// Arm two ascending score bases for this revision, or disarm with no bases.
void streaming_analyzer_set_slide_pair_span(StreamingAnalyzer *a, int span);
bool streaming_analyzer_set_bend_pair(StreamingAnalyzer *a, int revision, const int *bases, int count);
// Development observer, independent of ordinary pitch/score decisions. NULL
// disables it, releasing its state. Creation is on the consumer thread only.
bool streaming_analyzer_observe_guitar_attacks(StreamingAnalyzer *a, double confidence,
    StreamingGuitarAttackCallback callback, void *context);
// Prepare both pitch ranges before a live capture producer starts. This keeps
// later normal/extended switches from rebuilding the polyphonic Gram matrices
// while audio is queued. Does not reset gate or onset state.
bool streaming_analyzer_prepare_modes(StreamingAnalyzer *a);
// Non-blocking check for an already prepared alternate range profile.
bool streaming_analyzer_modes_ready(const StreamingAnalyzer *a);
// Configuration is consumer-thread only. Returns false on DSP allocation failure.
bool streaming_analyzer_set_modes(StreamingAnalyzer *a, bool chords, bool tuning, bool extended);
void streaming_analyzer_set_input_display(StreamingAnalyzer *a, bool enabled, bool bins);
void streaming_analyzer_set_gate(StreamingAnalyzer *a, double gate_db, bool automatic,
    double margin_db, bool recalibrate);
// Returns false on allocation failure (e.g. during automatic calibration).
bool streaming_analyzer_feed(StreamingAnalyzer *a, const float *samples, const double *times,
    const double *available_times, size_t count, StreamingOnsetCallback onset_callback,
    StreamingPitchCallback pitch_callback, void *context);
const StreamingPitch *streaming_analyzer_latest(const StreamingAnalyzer *a);
const PortableNoiseGate *streaming_analyzer_gate(const StreamingAnalyzer *a);
// Read-only consumer-thread diagnostics. Pointer remains analyzer-owned.
const PortableOnsetDetector *streaming_analyzer_onset_diagnostics(const StreamingAnalyzer *a);
// Returns number written, following Swift window/180 stride. Zero when the
// first window is not yet available; the caller supplies room for 256 floats.
size_t streaming_analyzer_waveform(const StreamingAnalyzer *a, float *out, size_t capacity);
void streaming_analyzer_scope(const StreamingAnalyzer *a, int out[PROBE_SCOPE_POINTS]);
bool streaming_analyzer_frame(const StreamingAnalyzer *a, StreamingFrame *frame);
int streaming_analyzer_onset_id(const StreamingAnalyzer *a);
#ifdef STREAMING_TESTING
void streaming_analyzer_test_set_onset_interval(StreamingAnalyzer *a, double seconds);
#endif
