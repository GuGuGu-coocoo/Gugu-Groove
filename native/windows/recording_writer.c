#include <windows.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>
#include <wctype.h>
#include "recording_writer.h"

enum { QUEUE_ITEMS = 512, QUEUE_BYTES = 4 * 1024 * 1024 };
typedef struct { uint32_t bytes, frames; } WriteChunk;

struct WinRecording {
    HANDLE wav, events, thread;
    SRWLOCK lock;
    CONDITION_VARIABLE changed;
    WriteChunk chunks[QUEUE_ITEMS];
    uint8_t *payloads;
    uint64_t written_items, read_items, written_bytes, read_bytes;
    uint32_t rate;
    uint64_t accepted_frames, saved_frames, saved_event_bytes;
    int32_t failure;
    bool audio_only, writing_failed;
    bool seal_audio, audio_finished, finish_requested, finished;
#ifdef WIN_RECORDING_TEST_HOOKS
    bool test_paused;
#endif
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

static void save_failure(WinRecording *r, int32_t error) {
    if (!r->failure && error) r->failure = error;
}

static int32_t write_chunk(WinRecording *r, WriteChunk chunk, size_t offset) {
    HANDLE file = chunk.frames ? r->wav : r->events;
    size_t contiguous = QUEUE_BYTES - offset;
    uint32_t first = chunk.bytes < contiguous ? chunk.bytes : (uint32_t)contiguous;
    int32_t error = write_all(file, r->payloads + offset, first);
    if (!error && first < chunk.bytes) error = write_all(file, r->payloads, chunk.bytes - first);
    return error;
}

static int32_t truncate_to(HANDLE file, uint64_t length) {
    LARGE_INTEGER end; end.QuadPart = (LONGLONG)length;
    if (!SetFilePointerEx(file, end, NULL, FILE_BEGIN) || !SetEndOfFile(file)) return failure_code();
    return 0;
}

static int32_t seal_wav(WinRecording *r) {
    uint8_t bytes[56]; header(bytes, r->rate, (uint32_t)r->saved_frames);
    int32_t error = truncate_to(r->wav, sizeof(bytes) + r->saved_frames * sizeof(float));
    LARGE_INTEGER zero = {0};
    int32_t header_error = !SetFilePointerEx(r->wav, zero, NULL, FILE_BEGIN) ? failure_code() :
        write_all(r->wav, bytes, sizeof(bytes));
    if (!error) error = header_error;
    if (!FlushFileBuffers(r->wav) && !error) error = failure_code();
    if (!CloseHandle(r->wav) && !error) error = failure_code();
    r->wav = INVALID_HANDLE_VALUE;
    return error;
}

static int32_t seal_events(WinRecording *r) {
    if (r->events == INVALID_HANDLE_VALUE) return 0;
    int32_t error = truncate_to(r->events, r->saved_event_bytes);
    if (!FlushFileBuffers(r->events) && !error) error = failure_code();
    if (!CloseHandle(r->events) && !error) error = failure_code();
    r->events = INVALID_HANDLE_VALUE;
    return error;
}

static DWORD WINAPI write_recording(void *context) {
    WinRecording *r = context;
    AcquireSRWLockExclusive(&r->lock);
    for (;;) {
#ifdef WIN_RECORDING_TEST_HOOKS
        if (r->test_paused) {
            SleepConditionVariableSRW(&r->changed, &r->lock, INFINITE, 0);
            continue;
        }
#endif
        if (r->read_items < r->written_items) {
            if (r->writing_failed) {
                r->read_items = r->written_items;
                r->read_bytes = r->written_bytes;
                continue;
            }
            WriteChunk chunk = r->chunks[r->read_items % QUEUE_ITEMS];
            size_t offset = (size_t)(r->read_bytes % QUEUE_BYTES);
            // Do not release this slot until the disk call has finished. The
            // producer can still reserve any remaining space without waiting on I/O.
            ReleaseSRWLockExclusive(&r->lock);
            int32_t error = write_chunk(r, chunk, offset);
            AcquireSRWLockExclusive(&r->lock);
            r->read_items++;
            r->read_bytes += chunk.bytes;
            if (error) {
                save_failure(r, error);
                r->writing_failed = true;
            } else if (chunk.frames) {
                r->saved_frames += chunk.frames;
            } else {
                r->saved_event_bytes += chunk.bytes;
            }
            WakeAllConditionVariable(&r->changed);
            continue;
        }
        if (r->seal_audio && !r->audio_finished) {
            ReleaseSRWLockExclusive(&r->lock);
            int32_t error = seal_wav(r);
            AcquireSRWLockExclusive(&r->lock);
            save_failure(r, error);
            r->audio_finished = true;
            WakeAllConditionVariable(&r->changed);
            continue;
        }
        if (r->finish_requested) break;
        SleepConditionVariableSRW(&r->changed, &r->lock, INFINITE, 0);
    }
    ReleaseSRWLockExclusive(&r->lock);
    int32_t error = seal_events(r);
    AcquireSRWLockExclusive(&r->lock);
    save_failure(r, error);
    r->finished = true;
    WakeAllConditionVariable(&r->changed);
    ReleaseSRWLockExclusive(&r->lock);
    return 0;
}

static void cleanup_failed_open(WinRecording *r, int32_t *error) {
    int32_t wav_cleanup = delete_created_handle(r->wav), event_cleanup = delete_created_handle(r->events);
    if (wav_cleanup) *error = wav_cleanup;
    else if (event_cleanup) *error = event_cleanup;
    if (r->wav != INVALID_HANDLE_VALUE) CloseHandle(r->wav);
    if (r->events != INVALID_HANDLE_VALUE) CloseHandle(r->events);
    free(r->payloads);
    free(r);
}

static int absolute_wav_path(const wchar_t *path, size_t length) {
    int drive = length >= 3 && iswalpha(path[0]) && path[1] == L':' && (path[2] == L'\\' || path[2] == L'/');
    int unc = length >= 3 && path[0] == L'\\' && path[1] == L'\\';
    return (drive || unc) && length >= 5 && path[length - 4] == L'.' &&
           towlower(path[length - 3]) == L'w' && towlower(path[length - 2]) == L'a' && towlower(path[length - 1]) == L'v';
}
WinRecording *win_recording_open(const wchar_t *wav_path, uint32_t rate, bool audio_only, int32_t *error) {
    if (error) *error = E_INVALIDARG;
    if (!wav_path || !error || rate < 8000 || rate > 192000 || sizeof(float) != 4) return NULL;
    size_t length = wcslen(wav_path);
    if (!absolute_wav_path(wav_path, length) || length > SIZE_MAX / sizeof(wchar_t) - 14) return NULL;
    // Replace only the terminal extension and leave the requested wav path unchanged.
    const wchar_t suffix[] = L".events.jsonl";
    wchar_t *events_path = audio_only ? NULL : malloc((length - 4 + sizeof(suffix) / sizeof(wchar_t)) * sizeof(wchar_t));
    WinRecording *r = calloc(1, sizeof(*r));
    if ((!audio_only && !events_path) || !r) { free(events_path); free(r); *error = E_OUTOFMEMORY; return NULL; }
    if (events_path) {
        memcpy(events_path, wav_path, (length - 4) * sizeof(wchar_t));
        memcpy(events_path + length - 4, suffix, sizeof(suffix));
    }
    r->wav = r->events = INVALID_HANDLE_VALUE; r->rate = rate;
    r->payloads = malloc(QUEUE_BYTES);
    if (!r->payloads) { free(events_path); free(r); *error = E_OUTOFMEMORY; return NULL; }
    InitializeSRWLock(&r->lock);
    InitializeConditionVariable(&r->changed);
    r->audio_only = audio_only;
    r->wav = CreateFileW(wav_path, GENERIC_WRITE | DELETE, FILE_SHARE_READ, NULL, CREATE_NEW, FILE_ATTRIBUTE_NORMAL, NULL);
    if (r->wav == INVALID_HANDLE_VALUE) { *error = failure_code(); free(events_path); cleanup_failed_open(r, error); return NULL; }
    if (events_path) {
        r->events = CreateFileW(events_path, GENERIC_WRITE | DELETE, FILE_SHARE_READ, NULL, CREATE_NEW, FILE_ATTRIBUTE_NORMAL, NULL);
        free(events_path);
        if (r->events == INVALID_HANDLE_VALUE) {
            *error = failure_code();
            cleanup_failed_open(r, error);
            return NULL;
        }
    }
    uint8_t bytes[56]; header(bytes, rate, 0);
    *error = write_all(r->wav, bytes, sizeof(bytes));
    if (*error) { cleanup_failed_open(r, error); return NULL; }
    r->thread = CreateThread(NULL, 0, write_recording, r, 0, NULL);
    if (!r->thread) { *error = failure_code(); cleanup_failed_open(r, error); return NULL; }
    *error = 0; return r;
}

// Called with the lock held. A complete payload is reserved or rejected as a
// unit, so queue exhaustion never publishes a partial PCM block or JSON line.
static int32_t enqueue(WinRecording *r, const void *data, uint32_t length, uint32_t frames) {
    uint64_t bytes = (uint64_t)length + (frames ? 0 : 1);
    if (r->written_items - r->read_items >= QUEUE_ITEMS ||
            bytes > QUEUE_BYTES - (r->written_bytes - r->read_bytes)) {
        save_failure(r, HRESULT_FROM_WIN32(ERROR_BUFFER_OVERFLOW));
        return r->failure;
    }
    size_t offset = (size_t)(r->written_bytes % QUEUE_BYTES);
    size_t to_end = QUEUE_BYTES - offset;
    size_t first = length < to_end ? length : to_end;
    memcpy(r->payloads + offset, data, first);
    if (first < length) memcpy(r->payloads, (const uint8_t *)data + first, length - first);
    if (!frames) r->payloads[(offset + length) % QUEUE_BYTES] = '\n';
    r->chunks[r->written_items % QUEUE_ITEMS] = (WriteChunk){(uint32_t)bytes, frames};
    r->written_items++;
    r->written_bytes += bytes;
    r->accepted_frames += frames;
    WakeAllConditionVariable(&r->changed);
    return 0;
}

int32_t win_recording_append(WinRecording *r, const float *samples, uint32_t count) {
    if (!r || (!samples && count)) return E_INVALIDARG;
    AcquireSRWLockExclusive(&r->lock);
    int32_t result = r->failure;
    if (r->seal_audio || r->finish_requested) result = E_INVALIDARG;
    else if (!result && r->accepted_frames + count > (UINT32_MAX - 48u) / 4u) {
        save_failure(r, HRESULT_FROM_WIN32(ERROR_FILE_TOO_LARGE));
        result = r->failure;
    } else if (!result && count) {
        result = enqueue(r, samples, count * sizeof(*samples), count);
    }
    ReleaseSRWLockExclusive(&r->lock);
    return result;
}
int32_t win_recording_event(WinRecording *r, const char *json, uint32_t length) {
    if (!r || !json || !length) return E_INVALIDARG;
    // Each call must contain a single complete JSON line; caller validates JSON.
    if (!r->audio_only && (memchr(json, '\n', length) || memchr(json, '\r', length))) return E_INVALIDARG;
    AcquireSRWLockExclusive(&r->lock);
    int32_t result = r->failure;
    if (r->finish_requested) result = E_INVALIDARG;
    else if (!result && !r->audio_only) result = enqueue(r, json, length, 0);
    ReleaseSRWLockExclusive(&r->lock);
    return result;
}
int32_t win_recording_finish_audio(WinRecording *r) {
    if (!r) return E_INVALIDARG;
    AcquireSRWLockExclusive(&r->lock);
    r->seal_audio = true;
    WakeAllConditionVariable(&r->changed);
    while (!r->audio_finished) SleepConditionVariableSRW(&r->changed, &r->lock, INFINITE, 0);
    int32_t result = r->failure;
    ReleaseSRWLockExclusive(&r->lock);
    return result;
}
int32_t win_recording_finish(WinRecording *r) {
    if (!r) return E_INVALIDARG;
    win_recording_request_finish(r, 0);
    WaitForSingleObject(r->thread, INFINITE);
    return win_recording_error(r);
}

void win_recording_request_finish(WinRecording *r, int32_t failure) {
    AcquireSRWLockExclusive(&r->lock);
    save_failure(r, failure);
    r->seal_audio = true;
    r->finish_requested = true;
    WakeAllConditionVariable(&r->changed);
    ReleaseSRWLockExclusive(&r->lock);
}

bool win_recording_is_finished(WinRecording *r) {
    AcquireSRWLockExclusive(&r->lock);
    bool finished = r->finished;
    ReleaseSRWLockExclusive(&r->lock);
    return finished;
}

int32_t win_recording_error(WinRecording *r) {
    AcquireSRWLockExclusive(&r->lock);
    int32_t error = r->failure;
    ReleaseSRWLockExclusive(&r->lock);
    return error;
}

uint64_t win_recording_frames(WinRecording *r) {
    if (!r) return 0;
    AcquireSRWLockExclusive(&r->lock);
    uint64_t frames = r->audio_finished ? r->saved_frames : r->accepted_frames;
    ReleaseSRWLockExclusive(&r->lock);
    return frames;
}
void win_recording_destroy(WinRecording *r) {
    if (!r) return;
    win_recording_finish(r);
    CloseHandle(r->thread);
    free(r->payloads);
    free(r);
}
#ifdef WIN_RECORDING_TEST_HOOKS
void win_recording_test_pause_writer(WinRecording *r, bool paused) {
    AcquireSRWLockExclusive(&r->lock);
    r->test_paused = paused;
    WakeAllConditionVariable(&r->changed);
    ReleaseSRWLockExclusive(&r->lock);
}

void win_recording_test_wait_queue(WinRecording *r) {
    AcquireSRWLockExclusive(&r->lock);
    while (r->read_items < r->written_items) SleepConditionVariableSRW(&r->changed, &r->lock, INFINITE, 0);
    ReleaseSRWLockExclusive(&r->lock);
}

void win_recording_test_break_event_stream(WinRecording *r) {
    win_recording_test_wait_queue(r);
    AcquireSRWLockExclusive(&r->lock);
    if (r->events != INVALID_HANDLE_VALUE) { CloseHandle(r->events); r->events = INVALID_HANDLE_VALUE; }
    ReleaseSRWLockExclusive(&r->lock);
}
#endif
