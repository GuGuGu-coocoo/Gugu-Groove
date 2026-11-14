#include <windows.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>
#include <wctype.h>
#include "recording_writer.h"

struct WinRecording {
    HANDLE wav, events;
    uint32_t rate;
    uint64_t frames;
    int32_t failure;
    int finished, audio_finished;
};
static int32_t failure_code(void) {
    DWORD error = GetLastError();
    return HRESULT_FROM_WIN32(error ? error : ERROR_WRITE_FAULT);
}
static void put16(uint8_t *p, uint16_t value) { p[0] = value & 255; p[1] = value >> 8; }
static void put32(uint8_t *p, uint32_t value) {
    p[0] = value & 255; p[1] = (value >> 8) & 255; p[2] = (value >> 16) & 255; p[3] = value >> 24;
}
static void header(uint8_t out[56], uint32_t rate, uint32_t frames) {
    memset(out, 0, 56);
    memcpy(out, "RIFF", 4); put32(out + 4, 48 + frames * 4);
    memcpy(out + 8, "WAVEfmt ", 8); put32(out + 16, 16);
    put16(out + 20, 3); put16(out + 22, 1); put32(out + 24, rate); put32(out + 28, rate * 4);
    put16(out + 32, 4); put16(out + 34, 32);
    memcpy(out + 36, "fact", 4); put32(out + 40, 4); put32(out + 44, frames);
    memcpy(out + 48, "data", 4); put32(out + 52, frames * 4);
}
static int32_t write_all(HANDLE file, const void *data, uint32_t bytes) {
    const uint8_t *next = data;
    while (bytes) {
        DWORD written = 0;
        if (!WriteFile(file, next, bytes, &written, NULL) || !written) return failure_code();
        next += written; bytes -= written;
    }
    return 0;
}
static int32_t delete_created_handle(HANDLE h) {
    if (h == INVALID_HANDLE_VALUE) return 0;
    FILE_DISPOSITION_INFO disposition = {TRUE};
    // This targets the exact newly created handle, not a path that could be replaced.
    return SetFileInformationByHandle(h, FileDispositionInfo, &disposition, sizeof(disposition)) ? 0 : failure_code();
}
static int absolute_wav_path(const wchar_t *path, size_t length) {
    int drive = length >= 3 && iswalpha(path[0]) && path[1] == L':' && (path[2] == L'\\' || path[2] == L'/');
    int unc = length >= 3 && path[0] == L'\\' && path[1] == L'\\';
    return (drive || unc) && length >= 5 && path[length - 4] == L'.' &&
           towlower(path[length - 3]) == L'w' && towlower(path[length - 2]) == L'a' && towlower(path[length - 1]) == L'v';
}
WinRecording *win_recording_open(const wchar_t *wav_path, uint32_t rate, int32_t *error) {
    if (error) *error = E_INVALIDARG;
    if (!wav_path || !error || rate < 8000 || rate > 192000 || sizeof(float) != 4) return NULL;
    size_t length = wcslen(wav_path);
    if (!absolute_wav_path(wav_path, length) || length > SIZE_MAX / sizeof(wchar_t) - 14) return NULL;
    // Replace only the terminal extension and leave the requested wav path unchanged.
    const wchar_t suffix[] = L".events.jsonl";
    wchar_t *events_path = malloc((length - 4 + sizeof(suffix) / sizeof(wchar_t)) * sizeof(wchar_t));
    WinRecording *r = calloc(1, sizeof(*r));
    if (!events_path || !r) { free(events_path); free(r); *error = E_OUTOFMEMORY; return NULL; }
    memcpy(events_path, wav_path, (length - 4) * sizeof(wchar_t));
    memcpy(events_path + length - 4, suffix, sizeof(suffix));
    r->wav = r->events = INVALID_HANDLE_VALUE; r->rate = rate;
    r->wav = CreateFileW(wav_path, GENERIC_WRITE | DELETE, FILE_SHARE_READ, NULL, CREATE_NEW, FILE_ATTRIBUTE_NORMAL, NULL);
    if (r->wav == INVALID_HANDLE_VALUE) { *error = failure_code(); free(events_path); free(r); return NULL; }
    r->events = CreateFileW(events_path, GENERIC_WRITE | DELETE, FILE_SHARE_READ, NULL, CREATE_NEW, FILE_ATTRIBUTE_NORMAL, NULL);
    free(events_path);
    if (r->events == INVALID_HANDLE_VALUE) {
        *error = failure_code();
        int32_t cleanup_error = delete_created_handle(r->wav);
        if (cleanup_error) *error = cleanup_error;
        CloseHandle(r->wav); free(r); return NULL;
    }
    uint8_t bytes[56]; header(bytes, rate, 0);
    *error = write_all(r->wav, bytes, sizeof(bytes));
    if (*error) {
        int32_t wav_cleanup = delete_created_handle(r->wav), event_cleanup = delete_created_handle(r->events);
        if (wav_cleanup) *error = wav_cleanup;
        else if (event_cleanup) *error = event_cleanup;
        CloseHandle(r->wav); CloseHandle(r->events); free(r); return NULL;
    }
    *error = 0; return r;
}
int32_t win_recording_append(WinRecording *r, const float *samples, uint32_t count) {
    if (!r || (!samples && count) || r->audio_finished || r->finished) return E_INVALIDARG;
    if (r->failure) return r->failure;
    if (r->frames + count > (UINT32_MAX - 48u) / 4u) return r->failure = HRESULT_FROM_WIN32(ERROR_FILE_TOO_LARGE);
    if (!count) return 0;
    r->failure = write_all(r->wav, samples, count * sizeof(*samples));
    if (!r->failure) r->frames += count;
    return r->failure;
}
int32_t win_recording_event(WinRecording *r, const char *json, uint32_t length) {
    if (!r || !json || !length || r->finished) return E_INVALIDARG;
    if (r->failure) return r->failure;
    // Each call must contain a single complete JSON line; caller validates JSON.
    if (memchr(json, '\n', length) || memchr(json, '\r', length)) return E_INVALIDARG;
    r->failure = write_all(r->events, json, length);
    if (!r->failure) r->failure = write_all(r->events, "\n", 1);
    return r->failure;
}
int32_t win_recording_finish_audio(WinRecording *r) {
    if (!r) return E_INVALIDARG;
    if (r->audio_finished) return r->failure;
    // A sidecar or partial data failure must not prevent recovery of the WAV
    // header for the previously confirmed complete blocks. Keep the first
    // failure and never claim that an uncertain partial block was committed.
    LARGE_INTEGER zero = {0}; uint8_t bytes[56]; header(bytes, r->rate, (uint32_t)r->frames);
    int32_t header_error = 0;
    if (!SetFilePointerEx(r->wav, zero, NULL, FILE_BEGIN)) header_error = failure_code();
    else header_error = write_all(r->wav, bytes, sizeof(bytes));
    if (!header_error && !FlushFileBuffers(r->wav)) header_error = failure_code();
    if (!r->failure && header_error) r->failure = header_error;
    if (r->wav != INVALID_HANDLE_VALUE && !CloseHandle(r->wav) && !r->failure) r->failure = failure_code();
    r->wav = INVALID_HANDLE_VALUE; r->audio_finished = 1;
    return r->failure;
}
int32_t win_recording_finish(WinRecording *r) {
    if (!r) return E_INVALIDARG;
    if (r->finished) return r->failure;
    win_recording_finish_audio(r);
    if (r->events != INVALID_HANDLE_VALUE && !FlushFileBuffers(r->events) && !r->failure) r->failure = failure_code();
    if (r->events != INVALID_HANDLE_VALUE && !CloseHandle(r->events) && !r->failure) r->failure = failure_code();
    r->wav = r->events = INVALID_HANDLE_VALUE; r->finished = 1;
    return r->failure;
}
uint64_t win_recording_frames(const WinRecording *r) { return r ? r->frames : 0; }
void win_recording_destroy(WinRecording *r) {
    if (!r) return;
    if (r->wav != INVALID_HANDLE_VALUE) CloseHandle(r->wav);
    if (r->events != INVALID_HANDLE_VALUE) CloseHandle(r->events);
    free(r);
}
#ifdef WIN_RECORDING_TEST_HOOKS
void win_recording_test_break_event_stream(WinRecording *r) {
    if (r && r->events != INVALID_HANDLE_VALUE) { CloseHandle(r->events); r->events = INVALID_HANDLE_VALUE; }
}
#endif
