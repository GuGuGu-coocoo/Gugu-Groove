// Consumer-thread recording file primitive.
// The caller is responsible for valid JSONL event content, session metadata,
// sample clock mapping and explicit failure acknowledgements.
#pragma once
#include <stdint.h>
#include <wchar.h>
typedef struct WinRecording WinRecording;

// Both absolute *.wav and sibling *.events.jsonl must not already exist.
// HRESULT: 0 success; negative values are failures.
WinRecording *win_recording_open(const wchar_t *wav_path, uint32_t rate, int32_t *error);
int32_t win_recording_append(WinRecording *recording, const float *samples, uint32_t frames);
int32_t win_recording_event(WinRecording *recording, const char *json, uint32_t length);
// Seal and flush WAV before writing the final sidecar status. Further sample
// appends are rejected; event appends remain possible until finish.
int32_t win_recording_finish_audio(WinRecording *recording);
int32_t win_recording_finish(WinRecording *recording);
uint64_t win_recording_frames(const WinRecording *recording);
void win_recording_destroy(WinRecording *recording);

#ifdef WIN_RECORDING_TEST_HOOKS
// Fault injection for the synthetic test; never enabled in a production build.
void win_recording_test_break_event_stream(WinRecording *recording);
#endif
