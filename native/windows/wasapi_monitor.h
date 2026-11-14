#pragma once
#include <stdint.h>
#include "../portable/monitor_runtime.h"

typedef struct WinMonitorOutput WinMonitorOutput;
typedef struct {
    uint32_t sample_rate, channels, buffer_frames, period_frames;
    uint32_t default_period_frames, minimum_period_frames, maximum_period_frames, fundamental_period_frames;
    int low_period;
    int32_t low_period_error, error;
    double stream_latency_ms;
    uint64_t rendered_frames;
    uint32_t padding_frames;
} WinMonitorOutputInfo;
/* Own COM/render on a dedicated event thread. Name is the same friendly output
 * name Godot supplies; Default uses eConsole without changing system settings. */
WinMonitorOutput *win_monitor_output_open(GGMonitor *runtime, const char *name,
                                         uint32_t requested_frames, int32_t *error);
WinMonitorOutputInfo win_monitor_output_info(WinMonitorOutput *output);
void win_monitor_output_close(WinMonitorOutput *output);
