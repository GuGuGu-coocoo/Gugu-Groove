#pragma once
#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>
#include "../portable/acoustic_feature_dictionary.h"
#include "../portable/monitor_pcm.h"
#include "../portable/monitor_effects.h"
#include "../portable/monitor_runtime.h"
#include "../portable/technique_detector.h"
#include "../portable/causal_pitch_tracker.h"
#include "../portable/causal_pitch_model.h"
#include "../portable/guitar_attack_bank.h"
#include "../portable/low_legato_witness.h"
#include "../portable/phase_harmonic.h"
#include "../portable/bend_pair.h"
#include "../portable/polyphonic_witness.h"
#ifdef ROLL_BASS_REPLAY
#include "../portable/roll_bass_witness.h"
#endif
#include "../portable/score_point_tracker.h"
#include "../portable/acoustic_voicing.h"
#include "../portable/fresh_dyad.h"
#include "../portable/treble_score.h"
#include "../portable/joint_dyad.h"
#include "../portable/voice_reliability.h"
#include "../portable/string_vibration.h"

typedef struct ProbeCapture ProbeCapture;
typedef struct {
    double sample_rate;
    uint32_t buffer_frames;
    uint64_t dropped_frames;
    uint64_t render_errors;
    uint64_t invalid_timestamps;
    uint64_t received_frames;
    double last_callback_seconds;
} ProbeCaptureInfo;

// One producer (Core Audio) and one consumer. The callback only renders and copies.
ProbeCapture *probe_capture_open(uint32_t device, uint32_t channel, uint32_t buffer_frames,
                                int32_t *error);
void probe_capture_close(ProbeCapture *capture);
uint32_t probe_capture_read(ProbeCapture *capture, float *samples, double *times,
                            double *available_times, uint64_t *frame_positions, uint32_t capacity);
ProbeCaptureInfo probe_capture_info(ProbeCapture *capture);
// Borrowed for the capture lifetime. Stop the monitor output before capture close.
GGMonitor *probe_capture_monitor(ProbeCapture *capture);
double probe_host_seconds(void);

typedef struct ProbeMonitorOutput ProbeMonitorOutput;
typedef struct {
    double sample_rate;
    uint32_t buffer_frames, channels, device_id;
    uint32_t device_latency_frames, stream_latency_frames, safety_offset_frames;
    double unit_latency_seconds;
    uint64_t rendered_frames, render_errors;
    double last_callback_seconds;
    uint32_t device_alive;
} ProbeMonitorOutputInfo;

// Control-thread only. Output callbacks consume preprocessed mono samples; the
// runtime's worker owns DSP and rate conversion. No device sample-rate changes.
ProbeMonitorOutput *probe_monitor_output_open(GGMonitor *monitor, uint32_t device,
                                             uint32_t requested_buffer, int32_t *error);
void probe_monitor_output_close(ProbeMonitorOutput *output);
ProbeMonitorOutputInfo probe_monitor_output_info(ProbeMonitorOutput *output);

typedef struct ProbeDSP ProbeDSP;
typedef struct {
    double frequency;
    double clarity;
    double rms_db;
    double peak;
} ProbePitch;
typedef struct {
    uint32_t qualities[12]; // each root's other matching quality IDs, as bits
} ProbeChordAlternatives;
typedef struct {
    int root;
    int quality;
    double score;
    double margin;
    double chroma[12];
    ProbeChordAlternatives alternatives;
} ProbeChord;
#define PROBE_POLY_NOTES 8
#define PROBE_POLY_CANDIDATES 77
#define PROBE_POLY_SHARED_HARMONICS 1u
typedef struct {
    int midi;
    double frequency;
    double cents;
    double confidence; // spectral support, not a calibrated probability
    double level_db;
    double amplitude; // estimated fundamental peak amplitude, linear input units
    uint32_t harmonic_support;
    uint32_t flags; // PROBE_POLY_SHARED_HARMONICS: overlaps a fitted lower note
} ProbePolyNote;
typedef struct {
    int count;
    int midi_min, candidate_count;
    ProbePolyNote notes[PROBE_POLY_NOTES];
    // All candidates remain available to the streaming foreground detector.
    // Index i is MIDI midi_min+i, for candidate_count active slots. Ordinary
    // mode keeps 40..88 / six voices; extended guitar uses 24..100 / eight.
    double salience[PROBE_POLY_CANDIDATES]; // relative amplitude, maximum = 1
    double note_levels[PROBE_POLY_CANDIDATES];
    double frequencies[PROBE_POLY_CANDIDATES]; // spectral estimate; mono MPM is more precise
    double rms_db, peak, noise_db, tonality, explained_ratio, window_ms;
} ProbePoly;
// Direct PCM observations, independent of sparse-template selection. These
// do not establish independent strings, note identities or a new attack.
typedef struct {
    int32_t midi;
    uint32_t harmonic_support;
    bool local_peak, spectral_peak, amplitude_measured;
    // frequency/cents are the resolved FFT peak when spectral_peak is true;
    // otherwise frequency is the fixed nominal reference and cents is zero.
    double frequency, reference_frequency, cents;
    // Coherent sinusoid peak amplitude at reference_frequency. level_db is
    // 20*log10(amplitude/sqrt(2)), matching ProbePolyNote's amplitude units.
    double amplitude, level_db, relative_rms_amplitude;
} ProbePartialSupport;
ProbeDSP *probe_dsp_create(uint32_t size);
void probe_dsp_destroy(ProbeDSP *dsp);
// Consumer-thread configuration only; prepare poly templates after switching.
// Does not touch capture, noise gates, streaming samples or onset identity.
void probe_dsp_set_extended_guitar(ProbeDSP *dsp, bool enabled);
ProbePitch probe_pitch(ProbeDSP *dsp, const float *samples, double rate, double gate_db);
// Read exactly count contiguous real samples (128..the DSP's capacity). count
// need not be a power of two. FFT padding is excluded from RMS/mean and NSDF;
// this is useful for fresh attack windows without waiting for a full capacity.
ProbePitch probe_pitch_count(ProbeDSP *dsp, const float *samples, uint32_t count,
                             double rate, double gate_db);
double probe_tone_amplitude(const float *samples, uint32_t count, double rate, double frequency);
// Offline spectral diagnostic, allocates its template table on first use.
ProbeChord probe_chord(ProbeDSP *dsp, const float *samples, double rate, double gate_db);
// Name existing stable separated pitch classes; no FFT, allocation or new wait.
// Root must be present. Score is template fit, not an acoustic probability;
// margin == 0 retains equal-fit ambiguities (e.g. C6/Am7 or dim7 inversions).
ProbeChord probe_chord_classify(uint16_t pitch_mask, int bass_midi);
// Display only. Returns a unique quality suffix and its root, or NULL when
// multiple complete spellings fit. The lab keeps all alternative spellings.
const char *probe_input_chord(uint16_t pitch_mask, int *root);
// Original quality IDs 0..8 are preserved. NULL means an unknown quality ID.
const char *probe_chord_quality_name(int quality);
// Iterate a copy of the alternatives. Returns a quality suffix or NULL at end.
const char *probe_chord_take_alternative(ProbeChordAlternatives *remaining, int *root);
// Allocate/warm cached templates/Gram outside the capture callback. Rebuilds
// only when the sample rate changes. After prepare, steady-state analysis does
// not allocate. An unprepared call prepares lazily; allocation failure is silent.
void probe_poly_prepare(ProbeDSP *dsp, double rate);
// Consumer-thread only. Geometry/peak caching is enabled by default.
// This never changes the dictionary model, thresholds, sample or event clocks.
void probe_dsp_set_feature_cache(ProbeDSP *dsp, bool enabled);
// Explicit synchronous transaction over immutable PCM. Begin a new scope
// before filling/using one window, end before rewriting its samples. Reuse is
// only allowed for identical pointer/rate/gate within that scope. Any other
// transform, range change or cache toggle invalidates it. Never share a DSP
// between threads. Nested scopes are not supported; begin always invalidates.
void probe_poly_frame_begin(ProbeDSP *dsp);
void probe_poly_frame_end(ProbeDSP *dsp);
typedef struct {
    // Component bytes are disjoint except geometry/peak/support, which are
    // included in struct_bytes. allocated_bytes_known excludes opaque Apple
    // FFT setup storage; portable FFT setup storage is known and included.
    size_t geometry_bytes, peak_cache_bytes, support_gram_bytes, struct_bytes;
    size_t legacy_template_bytes, gram_bytes, scratch_bytes, fft_setup_bytes, allocated_bytes_known;
    uint64_t geometry_generations, geometry_lookups, peak_hits, peak_misses, spectrum_hits, spectrum_requests, transforms, invalidations;
    bool enabled, frame_active, fft_setup_bytes_known;
} ProbeFeatureCacheStats;
ProbeFeatureCacheStats probe_dsp_feature_cache_stats(const ProbeDSP *dsp);
void probe_dsp_reset_feature_cache_stats(ProbeDSP *dsp);
// Borrowed immutable geometry after prepare; NULL when disabled/unprepared.
const ProbeAcousticFeatureDictionary *probe_dsp_feature_dictionary(const ProbeDSP *dsp);
typedef struct {
    const float *power, *weighted_magnitude, *weight;
    const float *template_rows, *gram, *template_norm;
    uint32_t bins, fft_size, window_size, columns, variants, candidate_count;
    int32_t midi_min;
    uint64_t dictionary_generation;
    double rate, gate_db, window_sum, rms_db, noise_db, tonality, window_ms;
} ProbeSpectrumView;

// Continuous pitches, in ascending order. Support counts distinct partials
// per candidate including its root. In octave mode even partials are assigned
// to the upper candidate and require a separate phase test in the tracker.
// Rival is the largest unexplained peak divided by the weaker root.
typedef struct {
    double midi[2], rival, rival_midi, phase;
    int support[2], phase_voice;
} ProbeSlidePair;

// Valid only between frame_begin and frame_end after a fast polyphonic FFT.
bool probe_poly_slide_pair(const ProbeDSP *dsp, bool octave, ProbeSlidePair *out);
// All styles use the same full-band FFT, separate from pitch analysis.
// Read the rolling PCM history at display publication, never in a pitch hop.
enum { PROBE_INPUT_BANDS = 128, PROBE_DISPLAY_MIN_HZ = 20, PROBE_DISPLAY_MAX_HZ = 8000 };
void probe_input_bands(const int *bins, int count, double rate, double levels[PROBE_INPUT_BANDS]);
typedef struct ProbeLineSpectrum ProbeLineSpectrum;
enum {
    PROBE_LINE_LOG = 14,
    PROBE_LINE_FFT = 1 << PROBE_LINE_LOG,
    PROBE_LINE_CAPACITY = 4096  // Includes the first bin at or above 8 kHz at either input rate.
};
ProbeLineSpectrum *probe_line_create(void);
void probe_line_destroy(ProbeLineSpectrum *line);
int probe_input_bins(ProbeLineSpectrum *line, const float *ring, int capacity, int cursor,
                     uint64_t total, double rate, int levels[PROBE_LINE_CAPACITY]);

// Display-only scope. Keep its time base independent of the pitch window.
#define PROBE_SCOPE_POINTS 1024
void probe_input_scope(const float *ring, int capacity, int cursor, uint64_t total,
                       double rate, int out[PROBE_SCOPE_POINTS]);
// No new FFT if an identical spectrum is already valid in the current scope.
// All pointers are owner-thread borrowed until the next DSP operation, frame
// begin/end, cache toggle or configuration change. No allocation after prepare.
// A view carries acoustic observations only; it cannot authorize an attack.
bool probe_poly_spectrum_view(ProbeDSP *dsp, const float *samples, double rate,
                              double gate_db, ProbeSpectrumView *view);
ProbePoly probe_polyphonic(ProbeDSP *dsp, const float *samples, double rate, double gate_db);
// Refit 1..PROBE_POLY_NOTES externally observed acoustic candidates against
// exactly these PCM samples. Does not read a score, invent missing peaks, or
// authorize an attack. The caller owns observation timing, rejects incomplete
// full-spectrum explanations and preserves strong ordinary extra-note evidence.
// Keeps the ordinary gate, regularization, peak and harmonic-support checks.
// Invalid/null or oversized hypotheses return no notes; no prior is retained.
// Research: only immediately after raw fitting in one immutable PCM scope.
ProbePoly probe_polyphonic_refine_protected(ProbeDSP *dsp, const float *samples, double rate, double gate_db,
    const int32_t *observed_midis, uint32_t count, const int32_t *protected_midis, uint32_t protected_count);
// Return a protected raw MIDI whose existing 18 dB counter boundary weakens.
// -1 means no same-frame crossing; this does not prove cross-frame peak ratios.
int32_t probe_polyphonic_counter_veto(const ProbePoly *raw, const ProbePoly *hypothesis,
    const int32_t *protected_midis, uint32_t protected_count);
ProbePoly probe_polyphonic_refine(ProbeDSP *dsp, const float *samples, double rate, double gate_db,
                                 const int32_t *observed_midis, uint32_t count);
// Separate full-spectrum coverage with free strengths of observed harmonics
// 1..12 at each candidate's actual peaks (within 35 cents). Same PCM, gate and
// bounded 1..PROBE_POLY_NOTES candidate contract; no allocation after prepare.
// This can reject incomplete sets despite unfamiliar timbre. High coverage
// cannot establish independent voices, correct notes or a new attack; preserve
// ordinary extra-note evidence and check the refit's actual notes separately.
// Does not change ProbePoly.explained_ratio, note amplitudes or confidence.
double probe_polyphonic_coverage(ProbeDSP *dsp, const float *samples, double rate, double gate_db,
                                const int32_t *observed_midis, uint32_t count);
// Observe the exact current PCM at 1..77 acoustic/model MIDI candidates;
// NULL + count 0 scans the current ordinary/extended range. Returns at most
// min(capacity,77) unique, in-range rows. A cheap PSD band check precedes tone
// fitting, with 12dB margin below the existing .035*RMS / .0003 strong-support
// floors. Skipped rows have amplitude_measured=false; measured amplitudes can
// retain a same-unit baseline. No confidence is made up.
// local_peak requires >=3 window cycles, noise SNR, the existing .035*RMS
// strong-support floor and amplitude above two half-window-bin neighbors.
// Weaker measured amplitudes remain available as baselines. harmonic_support counts
// this fundamental plus resolved actual upper partials 2..6 within 35 cents.
// Same ordinary RMS gate and tonality check; no template/salience threshold
// changes. Consumer only; no allocation after prepare, no retained candidate
// state. Counterevidence or stable-presence observations must never fill an
// unmeasured attack/score target. The caller owns epoch, growth and attribution.
uint32_t probe_polyphonic_support(ProbeDSP *dsp, const float *samples, double rate, double gate_db,
                                  const int32_t *observed_midis, uint32_t count,
                                  ProbePartialSupport *out, uint32_t capacity);
