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
#include "../portable/low_legato_witness.h"
#include "../portable/phase_harmonic.h"
#include "../portable/bend_pair.h"
#include "../integrated/live.h"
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

ProbeCapture *probe_capture_open(uint32_t device, uint32_t channel, uint32_t buffer_frames,
                                int32_t *error);
void probe_capture_close(ProbeCapture *capture);
uint32_t probe_capture_read(ProbeCapture *capture, float *samples, double *times,
                            double *available_times, uint64_t *frame_positions, uint32_t capacity);
ProbeCaptureInfo probe_capture_info(ProbeCapture *capture);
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
    uint32_t qualities[12];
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
    double confidence;
    double level_db;
    double amplitude;
    uint32_t harmonic_support;
    uint32_t flags;
} ProbePolyNote;
typedef struct {
    int count;
    int midi_min, candidate_count;
    ProbePolyNote notes[PROBE_POLY_NOTES];
    double salience[PROBE_POLY_CANDIDATES];
    double note_levels[PROBE_POLY_CANDIDATES];
    double frequencies[PROBE_POLY_CANDIDATES];
    double rms_db, peak, noise_db, tonality, explained_ratio, window_ms;
} ProbePoly;
typedef struct {
    int32_t midi;
    uint32_t harmonic_support;
    bool local_peak, spectral_peak, amplitude_measured;
    double frequency, reference_frequency, cents;
    double amplitude, level_db, relative_rms_amplitude;
} ProbePartialSupport;
ProbeDSP *probe_dsp_create(uint32_t size);
void probe_dsp_destroy(ProbeDSP *dsp);
void probe_dsp_set_extended_guitar(ProbeDSP *dsp, bool enabled);
ProbePitch probe_pitch(ProbeDSP *dsp, const float *samples, double rate, double gate_db);
ProbePitch probe_pitch_count(ProbeDSP *dsp, const float *samples, uint32_t count,
                             double rate, double gate_db);
double probe_tone_amplitude(const float *samples, uint32_t count, double rate, double frequency);
ProbeChord probe_chord(ProbeDSP *dsp, const float *samples, double rate, double gate_db);
ProbeChord probe_chord_classify(uint16_t pitch_mask, int bass_midi);
const char *probe_input_chord(uint16_t pitch_mask, int *root);
const char *probe_chord_quality_name(int quality);
const char *probe_chord_take_alternative(ProbeChordAlternatives *remaining, int *root);
void probe_poly_prepare(ProbeDSP *dsp, double rate);
void probe_dsp_set_feature_cache(ProbeDSP *dsp, bool enabled);
void probe_poly_frame_begin(ProbeDSP *dsp);
void probe_poly_frame_end(ProbeDSP *dsp);
typedef struct {
    size_t geometry_bytes, peak_cache_bytes, support_gram_bytes, struct_bytes;
    size_t legacy_template_bytes, gram_bytes, scratch_bytes, fft_setup_bytes, allocated_bytes_known;
    uint64_t geometry_generations, geometry_lookups, peak_hits, peak_misses, spectrum_hits, spectrum_requests, transforms, invalidations;
    bool enabled, frame_active, fft_setup_bytes_known;
} ProbeFeatureCacheStats;
ProbeFeatureCacheStats probe_dsp_feature_cache_stats(const ProbeDSP *dsp);
void probe_dsp_reset_feature_cache_stats(ProbeDSP *dsp);
const ProbeAcousticFeatureDictionary *probe_dsp_feature_dictionary(const ProbeDSP *dsp);
typedef struct {
    const float *power, *weighted_magnitude, *weight;
    const float *template_rows, *gram, *template_norm;
    uint32_t bins, fft_size, window_size, columns, variants, candidate_count;
    int32_t midi_min;
    uint64_t dictionary_generation;
    double rate, gate_db, window_sum, rms_db, noise_db, tonality, window_ms;
} ProbeSpectrumView;

typedef struct {
    double midi[2], rival, rival_midi, phase;
    int support[2], phase_voice;
} ProbeSlidePair;

bool probe_poly_slide_pair(const ProbeDSP *dsp, bool octave, ProbeSlidePair *out);
enum { PROBE_INPUT_BANDS = 128, PROBE_DISPLAY_MIN_HZ = 20, PROBE_DISPLAY_MAX_HZ = 8000 };
void probe_input_bands(const int *bins, int count, double rate, double levels[PROBE_INPUT_BANDS]);
typedef struct ProbeLineSpectrum ProbeLineSpectrum;
enum {
    PROBE_LINE_LOG = 14,
    PROBE_LINE_FFT = 1 << PROBE_LINE_LOG,
    PROBE_LINE_CAPACITY = 4096
};
ProbeLineSpectrum *probe_line_create(void);
void probe_line_destroy(ProbeLineSpectrum *line);
int probe_input_bins(ProbeLineSpectrum *line, const float *ring, int capacity, int cursor,
                     uint64_t total, double rate, int levels[PROBE_LINE_CAPACITY]);

#define PROBE_SCOPE_POINTS 1024
void probe_input_scope(const float *ring, int capacity, int cursor, uint64_t total,
                       double rate, int out[PROBE_SCOPE_POINTS]);
bool probe_poly_spectrum_view(ProbeDSP *dsp, const float *samples, double rate,
                              double gate_db, ProbeSpectrumView *view);
ProbePoly probe_polyphonic(ProbeDSP *dsp, const float *samples, double rate, double gate_db);
ProbePoly probe_polyphonic_refine_protected(ProbeDSP *dsp, const float *samples, double rate, double gate_db,
    const int32_t *observed_midis, uint32_t count, const int32_t *protected_midis, uint32_t protected_count);
int32_t probe_polyphonic_counter_veto(const ProbePoly *raw, const ProbePoly *hypothesis,
    const int32_t *protected_midis, uint32_t protected_count);
ProbePoly probe_polyphonic_refine(ProbeDSP *dsp, const float *samples, double rate, double gate_db,
                                 const int32_t *observed_midis, uint32_t count);
double probe_polyphonic_coverage(ProbeDSP *dsp, const float *samples, double rate, double gate_db,
                                const int32_t *observed_midis, uint32_t count);
uint32_t probe_polyphonic_support(ProbeDSP *dsp, const float *samples, double rate, double gate_db,
                                  const int32_t *observed_midis, uint32_t count,
                                  ProbePartialSupport *out, uint32_t capacity);
