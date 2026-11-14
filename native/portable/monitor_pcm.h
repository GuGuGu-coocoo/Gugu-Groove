#pragma once

#include <stddef.h>
#include <stdint.h>
#include <string.h>

// The Mac and Windows backends both use little-endian IEEE-754 PCM.
#if defined(__BYTE_ORDER__) && __BYTE_ORDER__ != __ORDER_LITTLE_ENDIAN__
#error "The monitor packet encoder requires little-endian samples"
#endif

enum { GG_MONITOR_HEADER_BYTES = 32, GG_MONITOR_MAX_FRAMES = 512,
       GG_MONITOR_MAX_PACKET = GG_MONITOR_HEADER_BYTES + 4 * GG_MONITOR_MAX_FRAMES };

// Write one loopback datagram into a GG_MONITOR_MAX_PACKET byte buffer.
// first_frame identifies the first mono sample. available_host_seconds is the
// native capture availability time of the last sample in this packet.
static inline size_t gg_monitor_encode(uint8_t *packet, uint32_t stream_id, uint32_t rate,
                                       uint64_t first_frame, double available_host_seconds,
                                       const float *samples, uint32_t count) {
    if (!packet || !samples || !stream_id || !rate || !count || count > GG_MONITOR_MAX_FRAMES)
        return 0;
    memcpy(packet, "GGMP", 4);
    memcpy(packet + 4, &stream_id, 4);
    memcpy(packet + 8, &rate, 4);
    memcpy(packet + 12, &count, 4);
    memcpy(packet + 16, &first_frame, 8);
    memcpy(packet + 24, &available_host_seconds, 8);
    memcpy(packet + GG_MONITOR_HEADER_BYTES, samples, count * sizeof(float));
    return GG_MONITOR_HEADER_BYTES + count * sizeof(float);
}
