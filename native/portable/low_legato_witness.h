#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct LowLegato LowLegato;
typedef struct LowLegatoStream LowLegatoStream;

typedef struct {
    int midi;
    int odd_partials;
    double pitch;
    double support;
    double margin;
    double periodicity;
    double rms;
} LowLegatoObservation;

LowLegato *low_legato_create(void);
void low_legato_destroy(LowLegato *detector);
size_t low_legato_state_bytes(void);
bool low_legato_analyze(LowLegato *detector, const float *samples, LowLegatoObservation *out);

typedef void (*LowLegatoResult)(void *context, uint64_t first_source_frame,
                                uint64_t source_frontier, const LowLegatoObservation *value,
                                bool qualified);
LowLegatoStream *low_legato_stream_create(unsigned capture_rate);
void low_legato_stream_destroy(LowLegatoStream *stream);
void low_legato_stream_reset(LowLegatoStream *stream, uint64_t first_source_frame);
size_t low_legato_stream_state_bytes(void);
void low_legato_stream_push(LowLegatoStream *stream, const float *samples, unsigned count,
                            uint64_t first_source_frame, LowLegatoResult callback, void *context);
