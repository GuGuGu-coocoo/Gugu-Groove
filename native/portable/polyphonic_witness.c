#if defined(_WIN32)
#define _CRT_RAND_S
#include <winsock2.h>
#else
#include <arpa/inet.h>
#include <fcntl.h>
#include <unistd.h>
#endif

#include "polyphonic_witness.h"
#include "voice_innovation.h"
#include "held_wave.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>

enum {
    AUDIO_HEADER_SIZE = 32,
    ONSET_SIZE = 40,
    VOICE_ATTACK_SIZE = 48,
    GROUP_RESULT_SIZE = 80,
    ROLL_HEADER_SIZE = 32,
    ROLL_VOICE_SIZE = 12,
    ROLL_RESULT_LIMIT = ROLL_HEADER_SIZE + ROLL_VOICE_SIZE * POLYPHONIC_ROLL_VOICE_LIMIT,
    MAX_FRAMES = 128,
    SAMPLE_HISTORY = 32768,
    WAVE_HISTORY = 16384,
    PACKET_HISTORY = 1024,
    MAX_POLLED_DATAGRAMS = 4
};

// The wire uses explicitly serialized IEEE Float32 and little-endian integers.
_Static_assert(sizeof(float) == 4, "Polyphonic witness transport expects Float32 samples");

#ifdef _WIN32
typedef SOCKET WitnessSocket;
#define INVALID_WITNESS_SOCKET INVALID_SOCKET
#else
typedef int WitnessSocket;
#define INVALID_WITNESS_SOCKET (-1)
#endif

typedef struct {
    uint64_t first_frame, end_frame;
    double available;
    bool gate_open, group_gate_open, audio_valid;
} SentPacket;

typedef struct {
    uint64_t frame, notes[2];
    bool valid;
} OnsetReports;

struct PolyphonicWitness {
    WitnessSocket socket;
    PolyphonicWitnessStats stats;
    uint32_t rate;
    int epoch;
    uint64_t token, next_frame, next_packet;
    OnsetReports onsets[2];
    uint64_t presence_end, gate_start, expert_end, expert_sizes, rival_notes;
    uint64_t blind_end, expert_masks[7];
    uint64_t last_roll_end, last_set_end, last_set_masks[2];
    int last_anchor_id;
    uint64_t anchor_frame;
    bool wave_enabled;
    float wave[2 * WAVE_HISTORY]; /* mirrored, for a contiguous causal suffix */
    int32_t revision;
    size_t query_count;
    PolyphonicGroupQuery queries[POLYPHONIC_GROUP_QUERY_LIMIT];
    int64_t due_frames[POLYPHONIC_GROUP_QUERY_LIMIT], prev_frames[POLYPHONIC_GROUP_QUERY_LIMIT];
    uint64_t consent_frames[POLYPHONIC_GROUP_QUERY_LIMIT];
    uint8_t reported_horizons[POLYPHONIC_GROUP_QUERY_LIMIT];
    unsigned clear_sends;
    bool query_sent, gate_open;
    uint64_t last_query_send;
    double sample_times[SAMPLE_HISTORY];
    SentPacket packets[PACKET_HISTORY];
};

static void write_u32(unsigned char *bytes, uint32_t value) {
    for (int i = 0; i < 4; ++i) bytes[i] = (unsigned char)(value >> (8 * i));
}

static void write_u64(unsigned char *bytes, uint64_t value) {
    write_u32(bytes, (uint32_t)value);
    write_u32(bytes + 4, (uint32_t)(value >> 32));
}

static uint32_t read_u32(const unsigned char *bytes) {
    uint32_t value = 0;
    for (int i = 0; i < 4; ++i) value |= (uint32_t)bytes[i] << (8 * i);
    return value;
}

static uint64_t read_u64(const unsigned char *bytes) {
    return read_u32(bytes) | (uint64_t)read_u32(bytes + 4) << 32;
}

static float read_float(const unsigned char *bytes) {
    uint32_t bits = read_u32(bytes);
    float value;
    memcpy(&value, &bits, sizeof(value));
    return value;
}

static bool random_token(uint64_t *token) {
#ifdef _WIN32
    unsigned int low, high;
    if (rand_s(&low) != 0 || rand_s(&high) != 0) return false;
    *token = (uint64_t)high << 32 | low;
#else
    arc4random_buf(token, sizeof(*token));
#endif
    if (!*token) *token = 1;
    return true;
}

static bool set_nonblocking(WitnessSocket socket) {
#ifdef _WIN32
    u_long mode = 1;
    return ioctlsocket(socket, FIONBIO, &mode) == 0;
#else
    return fcntl(socket, F_SETFD, FD_CLOEXEC) == 0 && fcntl(socket, F_SETFL, O_NONBLOCK) == 0;
#endif
}

void polyphonic_witness_destroy(PolyphonicWitness *witness) {
    if (!witness) return;
    if (witness->socket != INVALID_WITNESS_SOCKET) {
#ifdef _WIN32
        closesocket(witness->socket);
#else
        close(witness->socket);
#endif
    }
#ifdef _WIN32
    WSACleanup();
#endif
    free(witness);
}

PolyphonicWitness *polyphonic_witness_create(double rate, uint16_t port) {
    if (!port || !isfinite(rate) || rate < 8000 || rate > 192000 || rate != floor(rate)) return NULL;
    uint64_t token;
    if (!random_token(&token)) return NULL;
#ifdef _WIN32
    WSADATA winsock;
    if (WSAStartup(MAKEWORD(2, 2), &winsock) != 0) return NULL;
#endif
    PolyphonicWitness *witness = calloc(1, sizeof(*witness));
    if (!witness) {
#ifdef _WIN32
        WSACleanup();
#endif
        return NULL;
    }
    witness->wave_enabled = 1;
    witness->socket = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
    witness->rate = (uint32_t)rate;
    witness->token = token;
    struct sockaddr_in peer = {0};
    peer.sin_family = AF_INET;
    peer.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    peer.sin_port = htons(port);
    if (witness->socket == INVALID_WITNESS_SOCKET || !set_nonblocking(witness->socket) ||
        connect(witness->socket, (const struct sockaddr *)&peer, sizeof(peer)) != 0) {
        polyphonic_witness_destroy(witness);
        return NULL;
    }
    return witness;
}

PolyphonicWitnessStats polyphonic_witness_stats(const PolyphonicWitness *witness) {
    return witness ? witness->stats : (PolyphonicWitnessStats){0};
}

static void change_epoch(PolyphonicWitness *witness, int epoch) {
    witness->epoch = epoch;
    if (++witness->token == 0) ++witness->token;
    witness->next_frame = 0;
    witness->next_packet = 0;
    memset(witness->onsets, 0, sizeof(witness->onsets));
    witness->last_roll_end = 0;
    witness->presence_end = 0;
    witness->last_set_end = 0;
    witness->expert_end = witness->blind_end = 0;
    witness->last_anchor_id = 0;
    witness->query_count = 0;
    witness->revision = 0;
    witness->query_sent = false;
    witness->gate_open = false;
}

static bool host_to_frame(const SentPacket *latest, uint32_t rate, double host, double latest_host, int64_t *result) {
    // Host clocks are monotonic seconds. The anchor is the last delivered PCM
    // sample, whose zero-based index is end_frame - 1.
    double frame = (double)(latest->end_frame - 1) + (host - latest_host) * rate;
    if (!isfinite(frame) || frame <= (double)INT64_MIN || frame >= (double)INT64_MAX) return false;
    *result = (int64_t)llround(frame);
    return true;
}

void polyphonic_witness_send_onset(PolyphonicWitness *witness, int onset_id, double origin) {
    if (!witness || (witness->rate != 44100 && witness->rate != 48000) || !witness->gate_open || !witness->next_packet ||
        onset_id <= witness->last_anchor_id || !isfinite(origin)) return;
    const SentPacket *latest = &witness->packets[(witness->next_packet-1) % PACKET_HISTORY];
    double last = witness->sample_times[(latest->end_frame-1) % SAMPLE_HISTORY];
    int64_t frame;
    if (origin > last || last-origin > .075 || !host_to_frame(latest, witness->rate, origin, last, &frame) || frame < 0) return;
    unsigned char wire[24] = {0};
    memcpy(wire, "PGN1", 4);
    write_u64(wire+8, witness->token);
    write_u64(wire+16, (uint64_t)frame + 1);
    if (send(witness->socket, (const char *)wire, sizeof(wire), 0) == (int)sizeof(wire)) {
        witness->last_anchor_id = onset_id;
        witness->anchor_frame = (uint64_t)frame;
    }
}

static void send_queries(PolyphonicWitness *witness) {
    if (witness->rate != 44100 || witness->revision <= 0 || !witness->next_packet) return;
    const SentPacket *latest = &witness->packets[(witness->next_packet - 1) % PACKET_HISTORY];
    if (witness->query_sent && ((!witness->query_count && witness->clear_sends >= 3) ||
        latest->end_frame - witness->last_query_send < 1024)) return;
    unsigned char wire[24 + 32 * POLYPHONIC_GROUP_QUERY_LIMIT];
    memcpy(wire, "PGQ1", 4);
    write_u32(wire + 4, witness->rate);
    write_u64(wire + 8, witness->token);
    write_u32(wire + 16, (uint32_t)witness->revision);
    write_u32(wire + 20, (uint32_t)witness->query_count);
    double host = witness->sample_times[(latest->end_frame - 1) % SAMPLE_HISTORY];
    for (size_t i = 0; i < witness->query_count; ++i) {
        const PolyphonicGroupQuery *q = &witness->queries[i];
        int64_t prev = -1, due;
        if (!host_to_frame(latest, witness->rate, q->due_host_seconds, host, &due) ||
            (q->previous_due_host_seconds >= 0 && !host_to_frame(latest, witness->rate, q->previous_due_host_seconds, host, &prev))) return;
        // Retransmit exactly the same plan for this revision even when input
        // clock calibration drifts between packets.
        if (!witness->query_sent) {
            witness->due_frames[i] = due;
            witness->prev_frames[i] = prev;
        }
        unsigned char *row = wire + 24 + 32 * i;
        write_u32(row, (uint32_t)q->group);
        write_u32(row + 4, (uint32_t)q->count);
        write_u32(row + 8, (uint32_t)q->midi0);
        write_u32(row + 12, (uint32_t)q->midi1);
        write_u64(row + 16, (uint64_t)witness->prev_frames[i]);
        write_u64(row + 24, (uint64_t)witness->due_frames[i]);
    }
    int size = (int)(24 + 32 * witness->query_count);
    if (send(witness->socket, (const char *)wire, size, 0) == size) {
        witness->query_sent = true;
        if (!witness->query_count) ++witness->clear_sends;
        witness->last_query_send = latest->end_frame;
    }
}

bool polyphonic_witness_set_queries(PolyphonicWitness *witness, int32_t revision,
                                    const PolyphonicGroupQuery *queries, size_t count) {
    if (!witness || witness->rate != 44100 || revision <= witness->revision ||
        count > POLYPHONIC_GROUP_QUERY_LIMIT || (count && !queries)) return false;
    for (size_t i = 0; i < count; ++i) {
        const PolyphonicGroupQuery *q = &queries[i];
        if (q->group < 0 || q->count < 1 || q->count > 2 || q->midi0 < 35 || q->midi0 > 88 ||
            (q->count == 1 ? q->midi1 != 0 : (q->midi1 <= q->midi0 || q->midi1 > 88)) ||
            !isfinite(q->due_host_seconds) || q->due_host_seconds <= 0 ||
            !isfinite(q->previous_due_host_seconds) || q->previous_due_host_seconds > q->due_host_seconds ||
            (q->previous_due_host_seconds < 0 && q->previous_due_host_seconds != -1)) return false;
        for (size_t j = 0; j < i; ++j) if (queries[j].group == q->group) return false;
    }
    uint64_t consent[POLYPHONIC_GROUP_QUERY_LIMIT];
    uint8_t reported[POLYPHONIC_GROUP_QUERY_LIMIT] = {0};
    for (size_t i = 0; i < count; ++i) {
        consent[i] = witness->next_frame;
        for (size_t j = 0; j < witness->query_count; ++j) {
            const PolyphonicGroupQuery *a = &queries[i], *b = &witness->queries[j];
            if (a->group == b->group && a->count == b->count && a->midi0 == b->midi0 && a->midi1 == b->midi1 &&
                a->previous_due_host_seconds == b->previous_due_host_seconds && a->due_host_seconds == b->due_host_seconds) {
                consent[i] = witness->consent_frames[j];
                reported[i] = witness->reported_horizons[j];
            }
        }
    }
    witness->revision = revision;
    witness->query_count = count;
    if (count) {
        memcpy(witness->queries, queries, count * sizeof(*queries));
        memcpy(witness->consent_frames, consent, count * sizeof(*consent));
    }
    memcpy(witness->reported_horizons, reported, sizeof(reported));
    witness->clear_sends = 0;
    witness->query_sent = false;
    send_queries(witness);
    return true;
}

bool polyphonic_witness_has_queries(const PolyphonicWitness *witness) {
    return witness && witness->query_count > 0;
}

static void send_audio(PolyphonicWitness *witness, const float *samples, const double *times,
                       const double *available_times, size_t count, bool gate_open, bool group_gate_open) {
    const uint64_t first = witness->next_frame;
    witness->next_frame += count;
    unsigned char wire[AUDIO_HEADER_SIZE + MAX_FRAMES * sizeof(float)];
    memcpy(wire, "PWA1", 4);
    write_u32(wire + 4, witness->rate);
    write_u64(wire + 8, witness->token);
    write_u64(wire + 16, first);
    write_u32(wire + 24, (uint32_t)count);
    write_u32(wire + 28, gate_open ? 1u : 0u);

    double available = 0;
    bool audio_valid = true;
    for (size_t i = 0; i < count; ++i) {
        if (!isfinite(times[i]) || times[i] <= 0 || !isfinite(available_times[i])) return;
        if (!isfinite(samples[i]) || available_times[i] + .000001 < times[i]) audio_valid = false;
        witness->sample_times[(first + i) % SAMPLE_HISTORY] = times[i];
        available = fmax(available, fmax(times[i], available_times[i]));
        float sample = isfinite(samples[i]) ? samples[i] : 0;
        if (witness->wave_enabled) {
            size_t pos = (first + i) % WAVE_HISTORY;
            witness->wave[pos] = witness->wave[pos + WAVE_HISTORY] = sample;
        }
        uint32_t bits;
        memcpy(&bits, &sample, sizeof(bits));
        write_u32(wire + AUDIO_HEADER_SIZE + i * sizeof(float), bits);
    }

    const int size = (int)(AUDIO_HEADER_SIZE + count * sizeof(float));
    if (send(witness->socket, (const char *)wire, size, 0) != size) return;
    if (gate_open) witness->stats.sent_frames += count;
    witness->packets[witness->next_packet++ % PACKET_HISTORY] =
        (SentPacket){first, first + count, available, gate_open, group_gate_open && audio_valid, audio_valid};
}

void polyphonic_witness_feed(PolyphonicWitness *witness, const float *samples,
                             const double *times, const double *available_times,
                             size_t count, int epoch, bool gate_open) {
    if (!witness || !samples || !times || !available_times || !count) return;
    if (epoch != witness->epoch) change_epoch(witness, epoch);
    if (gate_open) witness->stats.open_frames += count;
    const bool group_gate_open = witness->query_count > 0 && witness->gate_open && gate_open;
    if (gate_open && !witness->gate_open) witness->gate_start = witness->next_frame;
    // A native onset is dated inside the analysis block, before the gate
    // decision. Accept only anchors reported during this opening.
    if (!gate_open) witness->anchor_frame = UINT64_MAX;
    witness->gate_open = gate_open;
    for (size_t offset = 0; offset < count;) {
        size_t chunk = count - offset > MAX_FRAMES ? MAX_FRAMES : count - offset;
        const size_t remaining = 512 - witness->next_frame % 512;
        if (chunk > remaining) chunk = remaining;
        send_audio(witness, samples + offset, times + offset, available_times + offset, chunk, gate_open, group_gate_open);
        offset += chunk;
    }
    send_queries(witness);
}

static const SentPacket *find_packet(const PolyphonicWitness *witness, uint64_t end_frame) {
    uint64_t last = witness->next_packet;
    uint64_t first = last > PACKET_HISTORY ? last - PACKET_HISTORY : 0;
    while (first < last) {
        uint64_t middle = first + (last - first) / 2;
        const SentPacket *packet = &witness->packets[middle % PACKET_HISTORY];
        if (packet->end_frame == end_frame) return packet;
        if (packet->end_frame < end_frame) first = middle + 1;
        else last = middle;
    }
    return NULL;
}

static bool ingest_onset(PolyphonicWitness *witness, const unsigned char *wire, int size, double now,
                         PolyphonicWitnessEvent *event) {
    const bool voice = size == VOICE_ATTACK_SIZE;
    if (memcmp(wire, voice ? "PWF1" : "PWE1", 4) || read_u64(wire + 8) != witness->token) return false;
    OnsetReports *reports = &witness->onsets[voice];
    const uint32_t midi = read_u32(wire + 4);
    const uint64_t frame = read_u64(wire + 16);
    const uint64_t end_frame = read_u64(wire + 24);
    const uint64_t origin = voice ? read_u64(wire + 40) : frame;
    if (midi > 127 || frame >= end_frame || end_frame > witness->next_frame ||
        origin > frame || witness->next_frame - origin > SAMPLE_HISTORY ||
        (reports->valid && frame < reports->frame)) return false;
    if (voice && (witness->rate != VOICE_INNOVATION_RATE || midi < VOICE_INNOVATION_FIRST_MIDI ||
        midi >= VOICE_INNOVATION_FIRST_MIDI + VOICE_INNOVATION_PITCHES || frame - origin > 1024)) return false;
    const SentPacket *packet = find_packet(witness, end_frame);
    if (!packet || frame < packet->first_frame || !packet->gate_open || packet->available > now ||
        (voice && !packet->audio_valid)) return false;

    const float start = read_float(wire + 32), sounding = read_float(wire + 36);
    if (!isfinite(start) || !isfinite(sounding) || start < 0 || start > 1 || sounding < 0 || sounding > 1) return false;
    const double sample = witness->sample_times[frame % SAMPLE_HISTORY];
    const double estimate = witness->sample_times[origin % SAMPLE_HISTORY];
    if (now - sample > .090 || (voice && (estimate <= 0 || sample <= estimate || sample - estimate > .025))) return false;
    if (!reports->valid || frame != reports->frame) *reports = (OnsetReports){.frame = frame, .valid = true};
    const uint64_t mask = UINT64_C(1) << (midi % 64);
    if (reports->notes[midi / 64] & mask) return false;
    reports->notes[midi / 64] |= mask;
    *event = (PolyphonicWitnessEvent){.midi = (int)midi, .epoch = witness->epoch, .start_probability = start,
        .sounding_probability = sounding, .sample_host_seconds = sample, .available_host_seconds = now,
        .is_voice_attack = voice, .estimated_host_seconds = estimate};
    return true;
}

static bool gated_interval(const PolyphonicWitness *witness, uint64_t begin, const SentPacket *last, double now,
                           bool score_query) {
    const SentPacket *packet = last;
    while (packet && packet->available <= now &&
           (score_query ? packet->group_gate_open : (packet->gate_open && packet->audio_valid))) {
        if (begin >= packet->first_frame) return true;
        packet = find_packet(witness, packet->first_frame);
    }
    return false;
}

static bool ingest_group(PolyphonicWitness *witness, const unsigned char *wire, double now,
                         PolyphonicWitnessEvent *event) {
    if (!witness->query_count || !witness->query_sent || !witness->gate_open || memcmp(wire, "PGR1", 4) ||
        read_u64(wire + 8) != witness->token || read_u32(wire + 4) != (uint32_t)witness->revision) return false;
    size_t i = 0;
    while (i < witness->query_count && (uint32_t)witness->queries[i].group != read_u32(wire + 16)) ++i;
    if (i == witness->query_count) return false;
    const PolyphonicGroupQuery *q = &witness->queries[i];
    if (read_u32(wire + 20) != (uint32_t)q->count || read_u32(wire + 24) != (uint32_t)q->midi0 ||
        read_u32(wire + 28) != (uint32_t)q->midi1) return false;
    const uint64_t origin0 = read_u64(wire + 32), origin1 = read_u64(wire + 40);
    uint64_t begin = read_u64(wire + 48);
    const uint64_t end = read_u64(wire + 56), packet_end = read_u64(wire + 64);
    const float probability = read_float(wire + 72);
    const uint32_t horizon = read_u32(wire + 76);
    if (!isfinite(probability) || probability < 0 || probability > 1 || horizon < 8 || horizon > 104 ||
        (horizon - 8) % 16 || !end || end > packet_end || packet_end > witness->next_frame ||
        begin >= end || origin0 >= end || (q->count == 1 ? origin1 != 0 : origin1 >= end)) return false;
    const uint8_t horizon_bit = (uint8_t)(1u << ((horizon - 8) / 16));
    if (witness->reported_horizons[i] & horizon_bit) return false;
    if (origin0 < begin) begin = origin0;
    if (q->count == 2 && origin1 < begin) begin = origin1;
    if (witness->next_frame - begin > SAMPLE_HISTORY) return false;
    const SentPacket *packet = find_packet(witness, packet_end);
    if (!packet || !gated_interval(witness, begin, packet, now, true)) return false;
    int64_t offset = (int64_t)((44100 * horizon + 999) / 1000);
    int64_t due = witness->due_frames[i];
    if (due > INT64_MAX - offset || due < -offset) return false;
    uint64_t deadline = (uint64_t)(due + offset);
    if (deadline < witness->consent_frames[i] || end > deadline || deadline > packet_end ||
        deadline <= packet->first_frame) return false;
    double sample = witness->sample_times[(end - 1) % SAMPLE_HISTORY];
    if (now - sample > .150) return false;
    *event = (PolyphonicWitnessEvent){.is_group = true, .epoch = witness->epoch, .revision = witness->revision,
        .group = q->group, .count = q->count, .midi0 = q->midi0, .midi1 = q->midi1, .horizon_ms = (int32_t)horizon,
        .origin0 = witness->sample_times[origin0 % SAMPLE_HISTORY],
        .origin1 = q->count == 2 ? witness->sample_times[origin1 % SAMPLE_HISTORY] : 0,
        .sample_host_seconds = sample, .pcm_available_host_seconds = packet->available,
        .deadline_host_seconds = q->due_host_seconds + horizon / 1000.,
        .available_host_seconds = now, .probability = probability};
    witness->reported_horizons[i] |= horizon_bit;
    return true;
}

// Packet loss, a gate reset or missing history falls back to standard
// confirmation. This check runs on poll, outside the device callback.
static void check_wave(PolyphonicWitness *w, const SentPacket *packet, uint64_t end,
                       uint64_t mask, double now, PolyphonicWitnessEvent *event) {
    if (!w->wave_enabled || !w->last_anchor_id || !mask || w->anchor_frame >= end ||
        w->anchor_frame + 512 < w->gate_start || !event->stream_expert) return;
    uint64_t age = end - w->anchor_frame;
    if (age * 1000 < 18 * w->rate || age * 1000 > 80 * w->rate) return;
    int candidates[4], count = 0;
    for (int i = 3; i < 54; ++i) {
        if (!(mask & (UINT64_C(1) << i))) continue;
        if (count == 4) return;
        candidates[count++] = i + 35;
    }
    // The reference tail may predate gate opening. Never inspect samples
    // after this packet, even if another capture buffer has arrived.
    int length = (int)age + (int)((19 * w->rate + 500) / 1000);
    if (!count || end < (uint64_t)length || w->next_frame-end+length > WAVE_HISTORY) return;
    uint64_t start = end - length;
    for (const SentPacket *p = packet; ; p = find_packet(w, p->first_frame)) {
        if (!p || !p->audio_valid || p->available > now) return;
        if (p->first_frame <= start) break;
    }
    const float *x = w->wave + start % WAVE_HISTORY;
    int midi = gg_held_wave(x, length, (int)w->rate, (int)age, candidates, count);
    if (midi > 0) {
        event->wave_midi = (uint8_t)midi;
        event->wave_pick = w->last_anchor_id;
        event->wave_repeat = gg_wave_repeat(x + length, (int)age, (int)w->rate, midi);
    }
}

static bool ingest_presence(PolyphonicWitness *witness, const unsigned char *wire, double now,
                            PolyphonicWitnessEvent *event) {
    if (!witness->gate_open || memcmp(wire, "PWP2", 4) || read_u64(wire+8) != witness->token) return false;
    const uint32_t fused = read_u32(wire+4);
    if (fused > 1 || (fused && witness->rate != 44100 && witness->rate != 48000)) return false;
    const uint64_t end = read_u64(wire+16), mask = read_u64(wire+40);
    if (!end || end % 512 || end <= witness->presence_end || end <= witness->gate_start ||
        end > witness->next_frame || witness->next_frame-end >= SAMPLE_HISTORY || (mask >> 54)) return false;
    const SentPacket *packet = find_packet(witness, end);
    if (!packet || !packet->gate_open || !packet->audio_valid || packet->available > now) return false;
    const double sample = witness->sample_times[(end-1) % SAMPLE_HISTORY];
    if (!(sample > 0 && sample <= packet->available && now-sample <= .090)) return false;
    const uint64_t midi = read_u64(wire+24);
    const bool verified = fused && midi >= 38 && midi <= 88 && (mask & (UINT64_C(1) << (midi-35)));
    witness->presence_end = end;
    ++witness->stats.snapshots;
    *event = (PolyphonicWitnessEvent){.epoch=witness->epoch, .joint_pitch_mask=mask, .presence_snapshot=true,
        .stream_expert=fused != 0, .corroborated_midi=verified ? (uint8_t)midi : 0,
        .sample_host_seconds=sample, .pcm_available_host_seconds=packet->available, .available_host_seconds=now};
    check_wave(witness, packet, end, mask, now, event);
    return true;
}

static bool ingest_joint_set(PolyphonicWitness *witness, const unsigned char *wire, double now,
                             PolyphonicWitnessEvent *event) {
    const bool rival = !memcmp(wire, "PWC2", 4);
    const bool early = !memcmp(wire, "PWU1", 4);
    const bool blind = early || !memcmp(wire, "PWD2", 4);
    const bool expert = blind || rival || !memcmp(wire, "PWS2", 4);
    if ((expert ? (!blind && witness->rate != 44100) : memcmp(wire, "PWB1", 4)) || (witness->rate != 44100 && witness->rate != 48000) || !witness->gate_open ||
        read_u64(wire+8) != witness->token) return false;
    const uint64_t end = read_u64(wire+16), packet_end = read_u64(wire+24);
    const uint64_t origin = read_u64(wire+32), mask = read_u64(wire+40);
    const unsigned count = read_u32(wire+4);
    if (rival) {
        if (count < 38 || count > 88 || (mask & (UINT64_C(1) << (count-35)))) return false;
    } else if (count < (expert ? 1u : 3u) || count > 6) return false;
    if (!mask || (mask >> 54) || !origin || origin > end || (!rival && origin == end) ||
        (expert && origin <= witness->gate_start) ||
        end-origin > (witness->rate * 75u + 999u) / 1000u ||
        end < (expert ? witness->expert_end : witness->last_set_end) || end > packet_end ||
        packet_end > witness->next_frame || witness->next_frame-origin >= SAMPLE_HISTORY) return false;
    if (blind) {
        // Both deadlines use the device clock, rounded to a single sample.
        const uint64_t span = (end-origin)*44100;
        if (end <= witness->blind_end || (mask & 7)) return false;
        if (early) {
            // The single-voice estimate is issued only on the current
            // 512-frame boundary, strictly before the 5-hop deadline.
            if (count != 1 || end != packet_end || end % 512 ||
                span >= 1180ULL*witness->rate) return false;
        } else if (fabs((double)span - 1180.0*witness->rate) >= 44100 &&
                   fabs((double)span - 2124.0*witness->rate) >= 44100) return false;
    }
    unsigned members = 0;
    for (uint64_t bits=mask; bits; bits &= bits-1) ++members;
    if (!rival && members != count) return false;
    const SentPacket *packet = find_packet(witness, packet_end);
    if (!packet || end <= packet->first_frame || !packet->gate_open || !packet->audio_valid ||
        packet->available > now) return false;
    const double sample = witness->sample_times[(end-1) % SAMPLE_HISTORY];
    const double onset = witness->sample_times[(origin-1) % SAMPLE_HISTORY];
    if (!(onset > 0 && (rival ? onset <= sample : onset < sample) &&
          sample <= packet->available && now-sample <= .090)) return false;
    if (expert) {
        if (end != witness->expert_end) {
            witness->expert_end = end;
            witness->expert_sizes = witness->rival_notes = 0;
        }
        const uint64_t bit = UINT64_C(1) << (rival ? count-35 : count);
        if (blind) {
            witness->blind_end = end;
            // A ranked proposal may already have delivered this exact set.
            if ((witness->expert_sizes & bit) && witness->expert_masks[count] == mask) return false;
        } else {
            uint64_t *seen = rival ? &witness->rival_notes : &witness->expert_sizes;
            if (*seen & bit) return false;
            *seen |= bit;
            if (!rival) witness->expert_masks[count] = mask;
        }
    } else if (end != witness->last_set_end) {
        witness->last_set_end=end; witness->last_set_masks[0]=mask; witness->last_set_masks[1]=0;
    } else {
        if (witness->last_set_masks[0]==mask || witness->last_set_masks[1]) return false;
        witness->last_set_masks[1]=mask;
    }
    *event = (PolyphonicWitnessEvent){.epoch=witness->epoch, .joint_pitch_mask=mask, .count=(int32_t)members,
        .stream_expert=expert, .rival_inside=rival ? (int32_t)count : 0,
        .sample_host_seconds=sample, .estimated_host_seconds=onset, .pcm_available_host_seconds=packet->available,
        .available_host_seconds=now};
    return true;
}

static bool ingest_roll(PolyphonicWitness *witness, const unsigned char *wire, int size, double now,
                        PolyphonicWitnessEvent *event) {
    if (!witness->gate_open || memcmp(wire, "PWR1", 4) || read_u64(wire + 8) != witness->token) return false;
    const uint32_t count = read_u32(wire + 4);
    const uint64_t end = read_u64(wire + 16), packet_end = read_u64(wire + 24);
    if (count < 3 || count > POLYPHONIC_ROLL_VOICE_LIMIT || size != ROLL_HEADER_SIZE + ROLL_VOICE_SIZE * (int)count ||
        end <= witness->last_roll_end || end > packet_end || packet_end > witness->next_frame) return false;
    const SentPacket *packet = find_packet(witness, packet_end);
    if (!packet || end <= packet->first_frame) return false;
    const uint64_t first = read_u64(wire + ROLL_HEADER_SIZE + 4);
    if (!first || first >= end || witness->next_frame - (first - 1) > SAMPLE_HISTORY ||
        !gated_interval(witness, first - 1, packet, now, false)) return false;
    const double sample = witness->sample_times[(end - 1) % SAMPLE_HISTORY];
    if (sample <= 0 || sample > packet->available || now - sample > .090) return false;
    PolyphonicWitnessEvent decoded = {.epoch = witness->epoch, .roll_count = (int32_t)count,
        .sample_host_seconds = sample, .available_host_seconds = now, .pcm_available_host_seconds = packet->available};
    uint64_t previous = 0, pitches = 0;
    double previous_time = 0;
    for (uint32_t i = 0; i < count; ++i) {
        const unsigned char *voice = wire + ROLL_HEADER_SIZE + ROLL_VOICE_SIZE * i;
        const uint32_t midi = read_u32(voice);
        const uint64_t origin = read_u64(voice + 4);
        if (midi < 38 || midi > 88 || origin <= previous || origin >= end) return false;
        if (i && ((origin - previous) * 1000 < 35 * witness->rate ||
                  (origin - previous) * 1000 > 140 * witness->rate)) return false;
        const uint64_t bit = UINT64_C(1) << (midi - 38);
        const double time = witness->sample_times[(origin - 1) % SAMPLE_HISTORY];
        if (pitches & bit || time <= previous_time || time >= sample) return false;
        pitches |= bit;
        previous = origin;
        previous_time = time;
        decoded.roll_voices[i] = (PolyphonicRollVoice){(int32_t)midi, time};
    }
    const uint64_t span = (previous - first) * 1000;
    if (span < 100 * witness->rate || span > 290 * witness->rate || (end - previous) * 1000 > 46 * witness->rate)
        return false;
    witness->last_roll_end = end;
    *event = decoded;
    return true;
}

PolyphonicRollVoice polyphonic_witness_roll_voice(const PolyphonicWitnessEvent *event, size_t index) {
    if (!event || index >= POLYPHONIC_ROLL_VOICE_LIMIT || event->roll_count <= 0 || index >= (size_t)event->roll_count)
        return (PolyphonicRollVoice){0};
    return event->roll_voices[index];
}

bool polyphonic_witness_poll(PolyphonicWitness *witness, double now, PolyphonicWitnessEvent *event) {
    if (!witness || !event || !isfinite(now) || now <= 0) return false;
    // The spare byte catches an overlong datagram on platforms that truncate it.
    unsigned char wire[ROLL_RESULT_LIMIT + 1];
    for (int i = 0; i < MAX_POLLED_DATAGRAMS; ++i) {
        const int size = (int)recv(witness->socket, (char *)wire, sizeof(wire), 0);
        if (size < 0) return false;
        ++witness->stats.replies;
        if (size == 48 && ingest_presence(witness, wire, now, event)) return true;
        if (size == 48 && ingest_joint_set(witness, wire, now, event)) return true;
        if ((size == ONSET_SIZE || size == VOICE_ATTACK_SIZE) && ingest_onset(witness, wire, size, now, event)) return true;
        if (size == GROUP_RESULT_SIZE && ingest_group(witness, wire, now, event)) return true;
        if (size >= ROLL_HEADER_SIZE + 3 * ROLL_VOICE_SIZE && size <= ROLL_RESULT_LIMIT &&
            ingest_roll(witness, wire, size, now, event)) return true;
    }
    return false;
}
