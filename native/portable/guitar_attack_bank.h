// Causal, from-scratch, per-pitch attack detector. Frame offsets are relative
// to reset, zero-based, in the caller's input sample rate.
#pragma once
#include <stddef.h>
#include <stdint.h>

typedef struct GuitarAttackBank GuitarAttackBank;
typedef struct {
    int midi;
    double confidence;
    uint64_t estimate_frame;
    uint64_t source_last_frame;
} GuitarBankAttack;
typedef void (*GuitarBankCallback)(void *context, const GuitarBankAttack *attack);

GuitarAttackBank *guitar_attack_bank_create(double sample_rate);
void guitar_attack_bank_destroy(GuitarAttackBank *bank);
void guitar_attack_bank_reset(GuitarAttackBank *bank);
// Publishes the first threshold crossing once per attack. No allocations in feed.
void guitar_attack_bank_feed(GuitarAttackBank *bank, const float *mono, size_t count,
                            double threshold, GuitarBankCallback callback, void *context);
