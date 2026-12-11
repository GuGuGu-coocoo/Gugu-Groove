// Bounded recording queue with a dedicated Windows disk writer.
// The caller is responsible for valid JSONL event content, session metadata,
// sample clock mapping and explicit failure acknowledgements.
#pragma once
#include <stdbool.h>
#include <stdint.h>
#include <wchar.h>
typedef struct WinRecording WinRecording;

// The absolute *.wav must not already exist. A sibling *.events.jsonl is
// created exclusively for diagnostic recordings.
// HRESULT: 0 success; negative values are failures.
WinRecording *win_recording_open(const wchar_t *wav_path, uint32_t rate, bool audio_only, int32_t *error);
int32_t win_recording_append(WinRecording *recording, const float *samples, uint32_t frames);
int32_t win_recording_event(WinRecording *recording, const char *json, uint32_t length);
// Seal and flush WAV before writing the final sidecar status. Further sample
// appends are rejected; event appends remain possible until finish.
int32_t win_recording_finish_audio(WinRecording *recording);
int32_t win_recording_finish(WinRecording *recording);
// Live failure can seal the accepted prefix without blocking recognition.
void win_recording_request_finish(WinRecording *recording, int32_t failure);
bool win_recording_is_finished(WinRecording *recording);
int32_t win_recording_error(WinRecording *recording);
// Returns accepted frames for live offsets, committed frames once WAV is sealed.
uint64_t win_recording_frames(WinRecording *recording);
void win_recording_destroy(WinRecording *recording);

#ifdef WIN_RECORDING_TEST_HOOKS
// Fault and saturation injection for the synthetic test only.
void win_recording_test_pause_writer(WinRecording *recording, bool paused);
void win_recording_test_wait_queue(WinRecording *recording);
void win_recording_test_break_event_stream(WinRecording *recording);
#endif
