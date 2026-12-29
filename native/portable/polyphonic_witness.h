// Optional loopback transport for an independently installed onset detector.
#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct PolyphonicWitness PolyphonicWitness;

enum { POLYPHONIC_GROUP_QUERY_LIMIT = 8, POLYPHONIC_ROLL_VOICE_LIMIT = 6 };
typedef struct {
    int32_t midi;
    double source_host_seconds;
} PolyphonicRollVoice;
typedef struct {
    int32_t group, count, midi0, midi1;
    double previous_due_host_seconds, due_host_seconds;
} PolyphonicGroupQuery;

typedef struct {
    int midi, epoch;
    float start_probability, sounding_probability;
    double sample_host_seconds, available_host_seconds;
    bool is_group, is_voice_attack;
    double estimated_host_seconds;
    int32_t revision, group, count, midi0, midi1, horizon_ms;
    float probability;
    double origin0, origin1, pcm_available_host_seconds, deadline_host_seconds;
    uint64_t joint_pitch_mask; /* set bit 0 = MIDI 35, common measured attack */
    bool presence_snapshot; /* current set, including silence; never an attack */
    bool stream_expert;
    uint8_t corroborated_midi; /* PWP2 only. Verified member of the current set, 0 if absent. */
    uint8_t wave_midi; /* Native suffix prediction, never an additional voice. */
    bool wave_repeat; /* Two complete post-attack cycles agree. */
    int32_t wave_pick;
    int32_t rival_inside; /* nonzero: mask describes competitors, never played notes */
    int32_t roll_count;
    PolyphonicRollVoice roll_voices[POLYPHONIC_ROLL_VOICE_LIMIT];
} PolyphonicWitnessEvent;

// Indexed access keeps the event's fixed C array convenient for Swift.
PolyphonicRollVoice polyphonic_witness_roll_voice(const PolyphonicWitnessEvent *event, size_t index);

// Diagnostic counters for one receiver lifetime, read only on its owner thread.
// No raw audio, socket address, stream token or interpretation as a game hit.
typedef struct {
    uint64_t open_frames, sent_frames, replies, snapshots;
} PolyphonicWitnessStats;
PolyphonicWitnessStats polyphonic_witness_stats(const PolyphonicWitness *witness);

// Ownership stays on one capture consumer. No hardware callback owns this socket.
// Unsupported rates, a disabled port or socket setup errors return NULL.
PolyphonicWitness *polyphonic_witness_create(double rate, uint16_t port);
void polyphonic_witness_destroy(PolyphonicWitness *witness);

// Replace the entire score query set on the capture consumer. Empty sets revoke
// consent immediately. A new capture or discontinuity needs a fresh revision.
bool polyphonic_witness_set_queries(PolyphonicWitness *witness, int32_t revision,
                                    const PolyphonicGroupQuery *queries, size_t count);
bool polyphonic_witness_has_queries(const PolyphonicWitness *witness);

// A changed epoch invalidates all outstanding evidence. A missing companion or
// a full send buffer does not hold up the capture consumer.
void polyphonic_witness_feed(PolyphonicWitness *witness, const float *samples,
                             const double *times, const double *available_times,
                             size_t count, int epoch, bool gate_open);
void polyphonic_witness_send_onset(PolyphonicWitness *witness, int onset_id, double origin_host_seconds);

// now is the current native host clock, in the same units as feed's clocks.
// Checks at most four datagrams; consumers also bound their drain loops.
bool polyphonic_witness_poll(PolyphonicWitness *witness, double now, PolyphonicWitnessEvent *event);
