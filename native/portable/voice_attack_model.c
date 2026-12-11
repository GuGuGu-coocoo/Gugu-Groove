#include "voice_attack_model.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>

enum { HEADER_BYTES = 24, NODE_BYTES = 9, MAX_TREES = 128 };
_Static_assert(sizeof(float) == 4 && sizeof(double) == 8, "Voice attack table uses IEEE Float32 and Float64");

typedef struct {
    float value;
    uint16_t left, right;
    uint8_t feature;
} Node;

struct VoiceAttackModel {
    double bias;
    uint16_t root_count, node_count;
    uint16_t roots[MAX_TREES];
    Node nodes[];
};

static uint16_t read_u16(const uint8_t *p) {
    return (uint16_t)((uint16_t)p[1] << 8 | p[0]);
}

static uint32_t read_u32(const uint8_t *p) {
    return (uint32_t)read_u16(p + 2) << 16 | read_u16(p);
}

static uint32_t crc32(const uint8_t *p, size_t size) {
    uint32_t crc = UINT32_MAX;
    for (size_t i = 0; i < size; ++i) {
        crc ^= p[i];
        for (int bit = 0; bit < 8; ++bit)
            crc = (crc >> 1) ^ ((0u - (crc & 1u)) & UINT32_C(0xedb88320));
    }
    return ~crc;
}

static VoiceAttackModel *load_forest(const void *bytes, size_t size, const char magic[4], unsigned features) {
    if (!bytes || size < HEADER_BYTES || size > VOICE_ATTACK_MODEL_MAX_BYTES) return NULL;
    const uint8_t *header = bytes;
    if (memcmp(header, magic, 4) || read_u16(header + 4) != 1 ||
        read_u16(header + 6) != features) return NULL;
    uint16_t root_count = read_u16(header + 8), node_count = read_u16(header + 10);
    uint64_t bias_bits = (uint64_t)read_u32(header + 16) << 32 | read_u32(header + 12);
    double bias;
    memcpy(&bias, &bias_bits, sizeof(bias));
    const uint8_t *body = header + HEADER_BYTES;
    if (!root_count || root_count > MAX_TREES || node_count < root_count || !isfinite(bias) ||
        size != HEADER_BYTES + 2u * root_count + (size_t)node_count * NODE_BYTES ||
        crc32(body, size - HEADER_BYTES) != read_u32(header + 20)) return NULL;
    VoiceAttackModel *model = malloc(sizeof(*model) + node_count * sizeof(Node));
    if (!model) return NULL;
    model->bias = bias;
    model->root_count = root_count;
    model->node_count = node_count;
    for (int t = 0; t < root_count; ++t) model->roots[t] = read_u16(body + 2 * t);
    if (model->roots[0] != 0) {
        free(model);
        return NULL;
    }
    const uint8_t *p = body + 2 * root_count;
    for (int t = 0; t < root_count; ++t) {
        uint16_t first = model->roots[t], end = t + 1 < root_count ? model->roots[t + 1] : node_count;
        if (end <= first || end > node_count) {
            free(model);
            return NULL;
        }
        for (uint16_t i = first; i < end; ++i, p += NODE_BYTES) {
            uint32_t bits = read_u32(p);
            Node n = {.left = read_u16(p + 4), .right = read_u16(p + 6), .feature = p[8]};
            memcpy(&n.value, &bits, sizeof(n.value));
            if (!isfinite(n.value) || (n.feature != UINT8_MAX &&
                (n.feature >= features || n.left <= i || n.right <= i ||
                 n.left >= end || n.right >= end))) {
                free(model);
                return NULL;
            }
            model->nodes[i] = n;
        }
    }
    return model;
}

VoiceAttackModel *voice_attack_model_load(const void *bytes, size_t size) {
    return load_forest(bytes, size, "GGVA", VOICE_INNOVATION_FEATURES);
}

VoiceAttackModel *joint_pitch_model_load(const void *bytes, size_t size) {
    return load_forest(bytes, size, "GGPS", 43);
}

void voice_attack_model_destroy(VoiceAttackModel *model) { free(model); }

size_t voice_attack_model_bytes(const VoiceAttackModel *model) {
    return model ? sizeof(*model) + model->node_count * sizeof(Node) : 0;
}

float gg_forest_probability(const VoiceAttackModel *model, const float *features) {
    double score = model->bias;
    for (int t = 0; t < model->root_count; ++t) {
        const Node *node = &model->nodes[model->roots[t]];
        while (node->feature != UINT8_MAX)
            node = &model->nodes[features[node->feature] <= node->value ? node->left : node->right];
        score += node->value;
    }
    return (float)(1.0 / (1.0 + exp(-score)));
}

float voice_attack_probability(const VoiceAttackModel *model, const float features[VOICE_INNOVATION_FEATURES]) {
    return gg_forest_probability(model, features);
}
