#pragma once
#include <math.h>
#include <stdint.h>
#include <string.h>

/* WASAPI PCM is little-endian. Integer samples are left-aligned in their
 * containers when WAVEFORMATEXTENSIBLE reports fewer valid bits. */
static inline void win_monitor_interleave(uint8_t *data, const float *mono, uint32_t frames,
                                         unsigned channels, unsigned container_bits,
                                         unsigned valid_bits, int floating_point) {
    const unsigned bytes = container_bits / 8;
    if (channels > 2) memset(data, 0, (size_t)frames * channels * bytes);
    if (floating_point) {
        for (uint32_t i = 0; i < frames; ++i) {
            float value = isfinite(mono[i]) ? mono[i] : 0.f;
            uint8_t *frame = data + (size_t)i * channels * sizeof(value);
            memcpy(frame, &value, sizeof(value));
            if (channels > 1) memcpy(frame + sizeof(value), &value, sizeof(value));
        }
        return;
    }

    const int64_t scale = INT64_C(1) << (valid_bits - 1);
    for (uint32_t i = 0; i < frames; ++i) {
        float value = isfinite(mono[i]) ? mono[i] : 0.f;
        int64_t sample = llround(fmax(-1.0, fmin(1.0, value)) * scale);
        if (sample == scale) --sample;
        uint32_t word = (uint32_t)sample << (container_bits - valid_bits);
        uint8_t *frame = data + (size_t)i * channels * bytes;
        for (unsigned ch = 0; ch < channels && ch < 2; ++ch) {
            uint8_t *p = frame + ch * bytes;
            if (bytes == 4) memcpy(p, &word, 4);
            else if (bytes == 2) memcpy(p, &word, 2);
            else {
                p[0] = (uint8_t)word;
                p[1] = (uint8_t)(word >> 8);
                p[2] = (uint8_t)(word >> 16);
            }
        }
    }
}
