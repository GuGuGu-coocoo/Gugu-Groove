#define COBJMACROS
#include <windows.h>
#include <mmdeviceapi.h>
#include <functiondiscoverykeys_devpkey.h>
#include <propsys.h>
#include <mmreg.h>
#include <avrt.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <stdatomic.h>
#include "wasapi_monitor.h"
#include "wasapi_shared.h"
#include "wasapi_capture.h"

struct WinMonitorOutput {
    GGMonitor *runtime;
    char *name;
    wchar_t *endpoint_id;
    ULONGLONG last_default_check;
    uint32_t requested;
    HANDLE thread, opened, stop;
    WinMonitorOutputInfo info;
    _Atomic int32_t error;
    _Atomic uint64_t rendered;
    _Atomic uint32_t padding;
};
static HRESULT output_device(const char *name, IMMDevice **out) {
    IMMDeviceEnumerator *enumerator = NULL;
    HRESULT hr = CoCreateInstance(&CLSID_MMDeviceEnumerator, NULL, CLSCTX_ALL,
                                  &IID_IMMDeviceEnumerator, (void **)&enumerator);
    if (FAILED(hr)) return hr;
    if (!strcmp(name, "Default") || !name[0]) {
        hr = IMMDeviceEnumerator_GetDefaultAudioEndpoint(enumerator, eRender, eConsole, out);
    } else {
        wchar_t wanted[2048];
        if (!MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, name, -1, wanted, 2048)) hr = E_INVALIDARG;
        else {
            IMMDeviceCollection *devices = NULL;
            hr = IMMDeviceEnumerator_EnumAudioEndpoints(enumerator, eRender, DEVICE_STATE_ACTIVE, &devices);
            if (SUCCEEDED(hr)) {
                UINT count = 0; IMMDeviceCollection_GetCount(devices, &count); hr = HRESULT_FROM_WIN32(ERROR_NOT_FOUND);
                for (UINT i = 0; i < count; ++i) {
                    IMMDevice *device = NULL; IPropertyStore *properties = NULL;
                    PROPVARIANT value; PropVariantInit(&value);
                    if (SUCCEEDED(IMMDeviceCollection_Item(devices, i, &device)) &&
                        SUCCEEDED(IMMDevice_OpenPropertyStore(device, STGM_READ, &properties)) &&
                        SUCCEEDED(IPropertyStore_GetValue(properties, &PKEY_Device_FriendlyName, &value)) &&
                        value.vt == VT_LPWSTR && !wcscmp(wanted, value.pwszVal)) {
                        *out = device; device = NULL; hr = S_OK;
                    }
                    PropVariantClear(&value);
                    if (properties) IPropertyStore_Release(properties);
                    if (device) IMMDevice_Release(device);
                    if (SUCCEEDED(hr)) break;
                }
                IMMDeviceCollection_Release(devices);
            }
        }
    }
    IMMDeviceEnumerator_Release(enumerator); return hr;
}
static int output_configuration_changed(WinMonitorOutput *output) {
    IMMDeviceEnumerator *enumerator = NULL; IMMDevice *device = NULL; LPWSTR current = NULL;
    IAudioClient *client = NULL; WAVEFORMATEX *wave = NULL;
    HRESULT hr = CoCreateInstance(&CLSID_MMDeviceEnumerator, NULL, CLSCTX_ALL,
                                  &IID_IMMDeviceEnumerator, (void **)&enumerator);
    if (SUCCEEDED(hr)) {
        if (!output->name[0] || !strcmp(output->name, "Default"))
            hr = IMMDeviceEnumerator_GetDefaultAudioEndpoint(enumerator, eRender, eConsole, &device);
        else hr = IMMDeviceEnumerator_GetDevice(enumerator, output->endpoint_id, &device);
    }
    if (SUCCEEDED(hr)) hr = IMMDevice_GetId(device, &current);
    int changed = FAILED(hr) || !current || wcscmp(output->endpoint_id, current);
    if (!changed) {
        hr = IMMDevice_Activate(device, &IID_IAudioClient, CLSCTX_ALL, NULL, (void **)&client);
        if (SUCCEEDED(hr)) hr = IAudioClient_GetMixFormat(client, &wave);
        changed = FAILED(hr) || !wave || wave->nSamplesPerSec != output->info.sample_rate ||
                  wave->nChannels != output->info.channels;
    }
    CoTaskMemFree(wave); if (client) IAudioClient_Release(client);
    CoTaskMemFree(current); if (device) IMMDevice_Release(device);
    if (enumerator) IMMDeviceEnumerator_Release(enumerator); return changed;
}
static int wave_kind(const WAVEFORMATEX *wave) {
    int kind = wave->wFormatTag;
    if (kind == WAVE_FORMAT_EXTENSIBLE && wave->cbSize >= 22) {
        const GUID *sub = &((const WAVEFORMATEXTENSIBLE *)wave)->SubFormat;
        static const GUID pcm = {1, 0, 0x0010, {0x80,0,0,0xaa,0,0x38,0x9b,0x71}};
        static const GUID ieee = {3, 0, 0x0010, {0x80,0,0,0xaa,0,0x38,0x9b,0x71}};
        kind = IsEqualGUID(sub, &pcm) ? WAVE_FORMAT_PCM : IsEqualGUID(sub, &ieee) ? WAVE_FORMAT_IEEE_FLOAT : 0;
    }
    if (!wave->nChannels || !wave->nSamplesPerSec || wave->nBlockAlign != wave->nChannels * (wave->wBitsPerSample / 8)) return 0;
    if (kind == WAVE_FORMAT_IEEE_FLOAT && wave->wBitsPerSample == 32) return kind;
    if (kind == WAVE_FORMAT_PCM && (wave->wBitsPerSample == 16 || wave->wBitsPerSample == 24 || wave->wBitsPerSample == 32)) return kind;
    return 0;
}
static void interleave(BYTE *data, const float *mono, UINT32 frames, const WAVEFORMATEX *wave, int kind) {
    const uint32_t bytes = wave->wBitsPerSample / 8;
    memset(data, 0, (size_t)frames * wave->nBlockAlign);
    for (UINT32 i = 0; i < frames; ++i) {
        float value = isfinite(mono[i]) ? mono[i] : 0;
        for (UINT32 channel = 0; channel < wave->nChannels && channel < 2; ++channel) {
            BYTE *p = data + i * wave->nBlockAlign + channel * bytes;
            if (kind == WAVE_FORMAT_IEEE_FLOAT) memcpy(p, &value, sizeof(value));
            else {
                double clipped = fmax(-1.0, fmin(1.0, value));
                int32_t v = clipped <= -1 ? INT32_MIN : (int32_t)llround(clipped * 2147483647.0);
                if (bytes == 2) { int16_t pcm = (int16_t)(v >> 16); memcpy(p, &pcm, 2); }
                else if (bytes == 3) { p[0] = (BYTE)(v >> 8); p[1] = (BYTE)(v >> 16); p[2] = (BYTE)(v >> 24); }
                else memcpy(p, &v, 4);
            }
        }
    }
}
static DWORD WINAPI render_thread(void *context) {
    WinMonitorOutput *output = context;
    HRESULT hr = CoInitializeEx(NULL, COINIT_MULTITHREADED);
    if (FAILED(hr)) { output->info.error = hr; SetEvent(output->opened); return 1; }
    IMMDevice *device = NULL; IAudioClient *client = NULL; IAudioRenderClient *writer = NULL;
    IAudioClock *clock = NULL; UINT64 clock_frequency = 0;
    WAVEFORMATEX *wave = NULL; HANDLE ready = NULL; float *mono = NULL; int running = 0;
    DWORD task = 0; HANDLE mmcss = NULL; WinSharedTiming timing = {0}; UINT32 capacity = 0;
    hr = output_device(output->name, &device);
    if (SUCCEEDED(hr)) hr = IMMDevice_GetId(device, &output->endpoint_id);
    if (SUCCEEDED(hr)) hr = IMMDevice_Activate(device, &IID_IAudioClient, CLSCTX_ALL, NULL, (void **)&client);
    if (SUCCEEDED(hr)) hr = IAudioClient_GetMixFormat(client, &wave);
    int kind = SUCCEEDED(hr) ? wave_kind(wave) : 0;
    if (SUCCEEDED(hr) && (!kind || wave->nSamplesPerSec < 8000 || wave->nSamplesPerSec > 192000)) hr = AUDCLNT_E_UNSUPPORTED_FORMAT;
    if (SUCCEEDED(hr)) hr = win_shared_initialize(device, &client, wave, output->requested, &timing);
    if (SUCCEEDED(hr)) hr = IAudioClient_GetBufferSize(client, &capacity);
    if (SUCCEEDED(hr)) hr = IAudioClient_GetService(client, &IID_IAudioRenderClient, (void **)&writer);
    if (SUCCEEDED(hr) && SUCCEEDED(IAudioClient_GetService(client, &IID_IAudioClock, (void **)&clock))) {
        // Clock observability is optional; failure must not stop PCM output.
        if (FAILED(IAudioClock_GetFrequency(clock, &clock_frequency)) || !clock_frequency) {
            IAudioClock_Release(clock); clock = NULL;
        }
    }
    if (SUCCEEDED(hr)) {
        ready = CreateEventW(NULL, FALSE, FALSE, NULL);
        mono = calloc(capacity, sizeof(float));
        if (!ready || !mono) hr = E_OUTOFMEMORY;
    }
    if (SUCCEEDED(hr)) hr = IAudioClient_SetEventHandle(client, ready);
    if (SUCCEEDED(hr)) {
        output->info.sample_rate = wave->nSamplesPerSec; output->info.channels = wave->nChannels;
        output->info.buffer_frames = capacity; output->info.period_frames = timing.period;
        output->info.default_period_frames = timing.default_period; output->info.minimum_period_frames = timing.minimum;
        output->info.maximum_period_frames = timing.maximum; output->info.fundamental_period_frames = timing.fundamental;
        output->info.low_period = timing.low_period; output->info.low_period_error = timing.low_period_error;
        output->info.stream_latency_ms = timing.latency_ms;
        gg_monitor_set_output_rate(output->runtime, wave->nSamplesPerSec);
        /* Start with at most two actual periods of silence, not the endpoint capacity. */
        UINT32 first = timing.period && 2 * timing.period < capacity ? 2 * timing.period : capacity;
        BYTE *data = NULL; hr = IAudioRenderClient_GetBuffer(writer, first, &data);
        if (SUCCEEDED(hr)) hr = IAudioRenderClient_ReleaseBuffer(writer, first, AUDCLNT_BUFFERFLAGS_SILENT);
        if (SUCCEEDED(hr)) hr = IAudioClient_Start(client);
        if (SUCCEEDED(hr)) running = 1;
    }
    output->info.error = hr; atomic_store(&output->error, hr); SetEvent(output->opened);
    if (SUCCEEDED(hr)) {
        mmcss = AvSetMmThreadCharacteristicsW(L"Pro Audio", &task);
        HANDLE events[2] = {output->stop, ready};
        while (WaitForSingleObject(output->stop, 0) == WAIT_TIMEOUT) {
            DWORD waited = WaitForMultipleObjects(2, events, FALSE, 100);
            if (waited == WAIT_OBJECT_0) break;
            if (waited == WAIT_FAILED) { hr = HRESULT_FROM_WIN32(GetLastError()); break; }
            if (waited != WAIT_OBJECT_0 + 1 && waited != WAIT_TIMEOUT) { hr = E_UNEXPECTED; break; }
            UINT32 padding = 0; hr = IAudioClient_GetCurrentPadding(client, &padding);
            if (FAILED(hr)) break;
            atomic_store(&output->padding, padding);
            GGMonitorClockObservation observation = {
                .sample_frame = NAN,
                .sample_host_seconds = NAN,
                .period_frames = timing.period
            };
            UINT64 position = 0, qpc_100ns = 0;
            if (clock && IAudioClock_GetPosition(clock, &position, &qpc_100ns) == S_OK && qpc_100ns) {
                // GetPosition units need GetFrequency; hardware frames from
                // IAudioClock2 need not share the client's mix-format rate.
                observation.sample_frame = (double)position / clock_frequency * wave->nSamplesPerSec;
                observation.sample_host_seconds = qpc_100ns / 10000000.0;
                observation.flags = GG_MONITOR_CLOCK_SAMPLE_TIME_VALID;
            }
            observation.callback_host_seconds = win_capture_host_seconds();
            gg_monitor_observe_output_clock(output->runtime, &observation);
            /* Keep at most two engine periods ahead. The larger endpoint buffer is
             * available capacity, never an instruction to queue that much PCM. */
            UINT32 target = timing.period ? 2 * timing.period : capacity;
            if (target > capacity) target = capacity;
            if (padding >= target) continue;
            UINT32 count = target - padding;
            BYTE *data = NULL; hr = IAudioRenderClient_GetBuffer(writer, count, &data);
            if (FAILED(hr)) break;
            gg_monitor_render(output->runtime, mono, count, wave->nSamplesPerSec);
            interleave(data, mono, count, wave, kind);
            hr = IAudioRenderClient_ReleaseBuffer(writer, count, 0);
            if (FAILED(hr)) break;
            atomic_fetch_add(&output->rendered, count);
        }
    }
    if (FAILED(hr)) atomic_store(&output->error, hr);
    if (running) IAudioClient_Stop(client);
    if (mmcss) AvRevertMmThreadCharacteristics(mmcss);
    free(mono); if (ready) CloseHandle(ready);
    if (clock) IAudioClock_Release(clock);
    if (writer) IAudioRenderClient_Release(writer);
    if (wave) CoTaskMemFree(wave);
    if (client) IAudioClient_Release(client);
    if (device) IMMDevice_Release(device);
    CoUninitialize(); return FAILED(hr) ? 1 : 0;
}
WinMonitorOutput *win_monitor_output_open(GGMonitor *runtime, const char *name, uint32_t requested_frames, int32_t *error) {
    if (error) *error = E_INVALIDARG;
    if (!runtime || !name || !error) return NULL;
    WinMonitorOutput *output = calloc(1, sizeof(*output));
    if (!output) { *error = E_OUTOFMEMORY; return NULL; }
    output->runtime = runtime; output->requested = requested_frames; output->last_default_check = GetTickCount64();
    output->name = malloc(strlen(name) + 1);
    if (output->name) strcpy(output->name, name);
    output->opened = CreateEventW(NULL, TRUE, FALSE, NULL); output->stop = CreateEventW(NULL, TRUE, FALSE, NULL);
    if (!output->name || !output->opened || !output->stop) { *error = E_OUTOFMEMORY; win_monitor_output_close(output); return NULL; }
    output->thread = CreateThread(NULL, 0, render_thread, output, 0, NULL);
    if (!output->thread) { *error = HRESULT_FROM_WIN32(GetLastError()); win_monitor_output_close(output); return NULL; }
    WaitForSingleObject(output->opened, INFINITE); *error = output->info.error;
    if (*error < 0) { win_monitor_output_close(output); return NULL; }
    return output;
}
WinMonitorOutputInfo win_monitor_output_info(WinMonitorOutput *output) {
    /* Device enumeration is control work, never part of the render deadline. */
    if (GetTickCount64() - output->last_default_check >= 1000 && atomic_load(&output->error) >= 0) {
        output->last_default_check = GetTickCount64();
        if (output_configuration_changed(output)) {
            atomic_store(&output->error, AUDCLNT_E_DEVICE_INVALIDATED); SetEvent(output->stop);
        }
    }
    WinMonitorOutputInfo info = output->info;
    info.error = atomic_load(&output->error); info.rendered_frames = atomic_load(&output->rendered);
    info.padding_frames = atomic_load(&output->padding); return info;
}
void win_monitor_output_close(WinMonitorOutput *output) {
    if (!output) return;
    if (output->stop) SetEvent(output->stop);
    if (output->thread) { WaitForSingleObject(output->thread, INFINITE); CloseHandle(output->thread); }
    if (output->opened) CloseHandle(output->opened); if (output->stop) CloseHandle(output->stop);
    CoTaskMemFree(output->endpoint_id); free(output->name); free(output);
}
