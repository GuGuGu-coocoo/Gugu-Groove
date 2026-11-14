// Consumer-thread implementation of the existing shared NoiseGate contract.
// The capture callback/thread must not call this allocating calibration code.
#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct {
    double manual_db, margin_db, floor_db, elapsed;
    double below_close_seconds, unvoiced_seconds, last_unvoiced_db;
    bool automatic, calibrating, calibrated, is_open, has_last_unvoiced;
    uint64_t calibration_id;
    double *levels;
    size_t level_count, level_capacity;
} PortableNoiseGate;

void portable_gate_init(PortableNoiseGate *gate, double manual_db, bool automatic, double margin_db);
void portable_gate_destroy(PortableNoiseGate *gate);
void portable_gate_configure(PortableNoiseGate *gate, double manual_db, bool automatic,
                             double margin_db, bool recalibrate);
void portable_gate_calibrate(PortableNoiseGate *gate);
// Returns false only if recording calibration values fails to allocate.
bool portable_gate_observe(PortableNoiseGate *gate, double db, bool voiced, double duration);
double portable_gate_effective_db(const PortableNoiseGate *gate);
double portable_gate_closing_db(const PortableNoiseGate *gate);
double portable_gate_analysis_threshold_db(const PortableNoiseGate *gate);
