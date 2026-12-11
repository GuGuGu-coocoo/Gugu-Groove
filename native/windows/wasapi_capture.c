#define COBJMACROS
#include <windows.h>
#include <initguid.h>
#include <mmdeviceapi.h>
#include <audioclient.h>
#include <functiondiscoverykeys_devpkey.h>
#include <propsys.h>
#include <mmreg.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include "wasapi_capture.h"
#include "wasapi_shared.h"

struct WinCapture {
    IMMDevice *device;
    IAudioClient *client;
    IAudioCaptureClient *reader;
    WAVEFORMATEX *wave;
    WinCaptureFormat format;
    uint32_t channel;
    HANDLE samples_ready;
    int started;
    int exclusive_packet_ready;
};
static HRESULT describe_wave(const WAVEFORMATEX *w, WinCaptureFormat *format) {
    WORD tag = w->wFormatTag;
    if (tag == WAVE_FORMAT_EXTENSIBLE && w->cbSize >= 22) {
        const GUID *sub = &((const WAVEFORMATEXTENSIBLE *)w)->SubFormat;
        static const GUID pcm = {1, 0, 0x0010, {0x80,0,0,0xaa,0,0x38,0x9b,0x71}};
        static const GUID ieee = {3, 0, 0x0010, {0x80,0,0,0xaa,0,0x38,0x9b,0x71}};
        tag = IsEqualGUID(sub, &pcm) ? WAVE_FORMAT_PCM : IsEqualGUID(sub, &ieee) ? WAVE_FORMAT_IEEE_FLOAT : 0;
    }
    if (!w->nChannels || !w->nSamplesPerSec || w->nBlockAlign != w->nChannels * (w->wBitsPerSample / 8) ||
        !((tag == WAVE_FORMAT_PCM && (w->wBitsPerSample == 16 || w->wBitsPerSample == 24 || w->wBitsPerSample == 32)) ||
          (tag == WAVE_FORMAT_IEEE_FLOAT && w->wBitsPerSample == 32))) return AUDCLNT_E_UNSUPPORTED_FORMAT;
    memset(format, 0, sizeof(*format)); format->sample_rate = w->nSamplesPerSec;
    format->channels = w->nChannels; format->bits_per_sample = w->wBitsPerSample;
    format->is_float = tag == WAVE_FORMAT_IEEE_FLOAT; return 0;
}

double win_capture_host_seconds(void) {
    LARGE_INTEGER now, frequency;
    if (!QueryPerformanceCounter(&now) || !QueryPerformanceFrequency(&frequency) || !frequency.QuadPart) return NAN;
    return (double)now.QuadPart / (double)frequency.QuadPart;
}

const char *win_capture_input_kind(int form_factor) {
    switch (form_factor) {
        case LineLevel: return "line";
        case Microphone: case Headset: case Handset: return "microphone";
        default: return "unknown";
    }
}

int32_t win_capture_enumerate_info(WinCaptureDeviceInfoCallback callback, void *context) {
    if (!callback) return E_INVALIDARG;
    IMMDeviceEnumerator *enumerator = NULL;
    IMMDeviceCollection *devices = NULL;
    HRESULT hr = CoCreateInstance(&CLSID_MMDeviceEnumerator, NULL, CLSCTX_ALL,
                                  &IID_IMMDeviceEnumerator, (void **)&enumerator);
    if (FAILED(hr)) return hr;
    IMMDevice *default_device = NULL;
    LPWSTR default_id = NULL;
    if (SUCCEEDED(IMMDeviceEnumerator_GetDefaultAudioEndpoint(enumerator, eCapture, eConsole, &default_device))) {
        IMMDevice_GetId(default_device, &default_id);
        IMMDevice_Release(default_device);
    }
    hr = IMMDeviceEnumerator_EnumAudioEndpoints(enumerator, eCapture, DEVICE_STATE_ACTIVE, &devices);
    if (SUCCEEDED(hr)) {
        UINT count = 0;
        hr = IMMDeviceCollection_GetCount(devices, &count);
        for (UINT i = 0; SUCCEEDED(hr) && i < count; ++i) {
            IMMDevice *device = NULL;
            IPropertyStore *properties = NULL;
            LPWSTR id = NULL;
            PROPVARIANT name, form;
            PropVariantInit(&name);
            PropVariantInit(&form);
            // An endpoint can disappear while its properties are being read.
            // Keep the collection status separate so other endpoints still appear.
            HRESULT endpoint_status = IMMDeviceCollection_Item(devices, i, &device);
            if (SUCCEEDED(endpoint_status)) endpoint_status = IMMDevice_GetId(device, &id);
            if (SUCCEEDED(endpoint_status)) endpoint_status = IMMDevice_OpenPropertyStore(device, STGM_READ, &properties);
            if (SUCCEEDED(endpoint_status)) endpoint_status = IPropertyStore_GetValue(properties, &PKEY_Device_FriendlyName, &name);
            int keep_going = 1;
            if (SUCCEEDED(endpoint_status) && id && name.vt == VT_LPWSTR && name.pwszVal) {
                // An optional property failure must not hide an otherwise valid input.
                IPropertyStore_GetValue(properties, &PKEY_AudioEndpoint_FormFactor, &form);
                WinCaptureDeviceInfo info = {id, name.pwszVal, form.vt == VT_UI4 ? (int)form.ulVal : -1,
                    default_id ? (wcscmp(id, default_id) == 0) : -1};
                keep_going = callback(&info, context);
            }
            PropVariantClear(&form);
            PropVariantClear(&name);
            CoTaskMemFree(id);
            if (properties) IPropertyStore_Release(properties);
            if (device) IMMDevice_Release(device);
            if (!keep_going) break;
        }
    }
    if (devices) IMMDeviceCollection_Release(devices);
    CoTaskMemFree(default_id);
    IMMDeviceEnumerator_Release(enumerator);
    return hr;
}

typedef struct { WinCaptureDeviceCallback callback; void *context; } LegacyEnumeration;
static int legacy_device(const WinCaptureDeviceInfo *device, void *context) {
    LegacyEnumeration *legacy = context;
    return legacy->callback(device->id, device->name, legacy->context);
}
int32_t win_capture_enumerate(WinCaptureDeviceCallback callback, void *context) {
    if (!callback) return E_INVALIDARG;
    LegacyEnumeration legacy = {callback, context};
    return win_capture_enumerate_info(legacy_device, &legacy);
}
int32_t win_capture_inspect(const wchar_t *endpoint_id, WinCaptureFormat *format) {
    if (!endpoint_id || !format) return E_INVALIDARG;
    IMMDeviceEnumerator *enumerator = NULL; IMMDevice *device = NULL; IAudioClient *client = NULL; WAVEFORMATEX *wave = NULL;
    HRESULT hr = CoCreateInstance(&CLSID_MMDeviceEnumerator, NULL, CLSCTX_ALL, &IID_IMMDeviceEnumerator, (void **)&enumerator);
    if (SUCCEEDED(hr)) hr = IMMDeviceEnumerator_GetDevice(enumerator, endpoint_id, &device);
    if (SUCCEEDED(hr)) hr = IMMDevice_Activate(device, &IID_IAudioClient, CLSCTX_ALL, NULL, (void **)&client);
    if (SUCCEEDED(hr)) hr = IAudioClient_GetMixFormat(client, &wave);
    if (SUCCEEDED(hr)) hr = describe_wave(wave, format);
    if (wave) CoTaskMemFree(wave); if (client) IAudioClient_Release(client);
    if (device) IMMDevice_Release(device); if (enumerator) IMMDeviceEnumerator_Release(enumerator);
    return hr;
}

static int is_spark_mini_usb(IMMDevice *device) {
    IPropertyStore *properties = NULL;
    if (FAILED(IMMDevice_OpenPropertyStore(device, STGM_READ, &properties))) return 0;
    PROPVARIANT name;
    PropVariantInit(&name);
    HRESULT hr = IPropertyStore_GetValue(properties, &PKEY_Device_FriendlyName, &name);
    int found = 0;
    if (SUCCEEDED(hr) && name.vt == VT_LPWSTR && name.pwszVal) {
        // The endpoint name may wrap the device model in a localized prefix.
        static const wchar_t model[] = L"Spark MINI USB";
        const size_t length = sizeof(model) / sizeof(*model) - 1;
        for (const wchar_t *suffix = name.pwszVal; *suffix; ++suffix) {
            if (_wcsnicmp(suffix, model, length) == 0 &&
                (suffix[length] == L')' || suffix[length] == L'\0')) {
                found = 1;
                break;
            }
        }
    }
    PropVariantClear(&name);
    IPropertyStore_Release(properties);
    return found;
}

static HRESULT prepare_capture_reader(IAudioClient *client, HANDLE event,
                                      UINT32 *capacity, IAudioCaptureClient **reader) {
    HRESULT hr = IAudioClient_SetEventHandle(client, event);
    if (SUCCEEDED(hr)) hr = IAudioClient_GetBufferSize(client, capacity);
    if (SUCCEEDED(hr)) hr = IAudioClient_GetService(client, &IID_IAudioCaptureClient, (void **)reader);
    return hr;
}

static void try_spark_exclusive(WinCapture *capture, UINT32 requested_frames) {
    const WAVEFORMATEX pcm = {WAVE_FORMAT_PCM, 1, 44100, 88200, 2, 16, 0};
    if (!requested_frames || capture->format.sample_rate != pcm.nSamplesPerSec ||
        capture->format.channels != pcm.nChannels || !is_spark_mini_usb(capture->device)) return;

    REFERENCE_TIME shared_time = 0, minimum_time = 0;
    HRESULT hr = IAudioClient_GetDevicePeriod(capture->client, &shared_time, &minimum_time);
    if (FAILED(hr) || minimum_time <= 0 || shared_time <= minimum_time) return;
    const UINT32 shared_default = (UINT32)llround(shared_time * pcm.nSamplesPerSec / 10000000.0);
    UINT32 shared_limit = shared_default;
    IAudioClient3 *client3 = NULL;
    if (SUCCEEDED(IAudioClient_QueryInterface(capture->client, &IID_IAudioClient3, (void **)&client3))) {
        UINT32 default_period, fundamental_period, minimum_period, maximum_period;
        if (SUCCEEDED(IAudioClient3_GetSharedModeEnginePeriod(client3, capture->wave,
                       &default_period, &fundamental_period, &minimum_period, &maximum_period)) && minimum_period)
            shared_limit = minimum_period;
        IAudioClient3_Release(client3);
    }
    if (requested_frames >= shared_limit) return;
    REFERENCE_TIME duration = (REFERENCE_TIME)llround(requested_frames * 10000000.0 / pcm.nSamplesPerSec);
    if (duration < minimum_time) duration = minimum_time;

    // Negotiate with a separate COM client. If exclusivity is blocked or the
    // driver rejects this format, the untouched client can still start shared.
    IAudioClient *client = NULL;
    hr = IMMDevice_Activate(capture->device, &IID_IAudioClient, CLSCTX_ALL, NULL, (void **)&client);
    if (FAILED(hr)) return;
    hr = IAudioClient_IsFormatSupported(client, AUDCLNT_SHAREMODE_EXCLUSIVE, &pcm, NULL);
    if (hr == S_OK) {
        hr = IAudioClient_Initialize(client, AUDCLNT_SHAREMODE_EXCLUSIVE,
                                     AUDCLNT_STREAMFLAGS_EVENTCALLBACK, duration, duration, &pcm, NULL);
        if (hr == AUDCLNT_E_BUFFER_SIZE_NOT_ALIGNED) {
            UINT32 aligned_frames = 0;
            hr = IAudioClient_GetBufferSize(client, &aligned_frames);
            if (SUCCEEDED(hr) && aligned_frames && aligned_frames < shared_limit) {
                duration = (REFERENCE_TIME)llround(aligned_frames * 10000000.0 / pcm.nSamplesPerSec);
                IAudioClient_Release(client);
                client = NULL;
                hr = IMMDevice_Activate(capture->device, &IID_IAudioClient, CLSCTX_ALL, NULL, (void **)&client);
                if (SUCCEEDED(hr)) hr = IAudioClient_Initialize(client, AUDCLNT_SHAREMODE_EXCLUSIVE,
                    AUDCLNT_STREAMFLAGS_EVENTCALLBACK, duration, duration, &pcm, NULL);
            } else if (SUCCEEDED(hr)) {
                hr = AUDCLNT_E_BUFFER_SIZE_NOT_ALIGNED;
            }
        }
    } else if (SUCCEEDED(hr)) {
        hr = AUDCLNT_E_UNSUPPORTED_FORMAT;
    }

    WinCaptureFormat format;
    IAudioCaptureClient *reader = NULL;
    if (SUCCEEDED(hr)) hr = describe_wave(&pcm, &format);
    if (SUCCEEDED(hr)) hr = prepare_capture_reader(client, capture->samples_ready, &format.buffer_frames, &reader);
    WAVEFORMATEX *wave = NULL;
    if (SUCCEEDED(hr) && format.buffer_frames && format.buffer_frames < shared_limit)
        wave = CoTaskMemAlloc(sizeof(*wave));
    if (!wave) {
        if (reader) IAudioCaptureClient_Release(reader);
        if (client) IAudioClient_Release(client);
        return;
    }
    *wave = pcm;
    format.exclusive = 1;
    format.low_period = 1;
    format.engine_period_frames = format.buffer_frames;
    format.default_period_frames = shared_default;
    format.minimum_period_frames = (UINT32)llround(minimum_time * pcm.nSamplesPerSec / 10000000.0);
    REFERENCE_TIME latency = 0;
    if (SUCCEEDED(IAudioClient_GetStreamLatency(client, &latency))) format.stream_latency_ms = latency / 10000.0;
    CoTaskMemFree(capture->wave);
    IAudioClient_Release(capture->client);
    capture->wave = wave;
    capture->client = client;
    capture->reader = reader;
    capture->format = format;
}

WinCapture *win_capture_open_requested(const wchar_t *endpoint_id, uint32_t channel, uint32_t requested_frames,
                             WinCaptureFormat *format, int32_t *error) {
    if (error) *error = E_INVALIDARG;
    if (!endpoint_id || !format || !error) return NULL;
    WinCapture *capture = calloc(1, sizeof(*capture));
    if (!capture) { *error = E_OUTOFMEMORY; return NULL; }
    IMMDeviceEnumerator *enumerator = NULL;
    HRESULT hr = CoCreateInstance(&CLSID_MMDeviceEnumerator, NULL, CLSCTX_ALL,
                                  &IID_IMMDeviceEnumerator, (void **)&enumerator);
    if (SUCCEEDED(hr)) hr = IMMDeviceEnumerator_GetDevice(enumerator, endpoint_id, &capture->device);
    if (SUCCEEDED(hr)) hr = IMMDevice_Activate(capture->device, &IID_IAudioClient, CLSCTX_ALL, NULL, (void **)&capture->client);
    if (SUCCEEDED(hr)) hr = IAudioClient_GetMixFormat(capture->client, &capture->wave);
    if (SUCCEEDED(hr)) {
        WAVEFORMATEX *w = capture->wave;
        hr = describe_wave(w, &capture->format);
        if (SUCCEEDED(hr) && channel >= w->nChannels) hr = E_INVALIDARG;
        else if (SUCCEEDED(hr)) {
            capture->channel = channel;
        }
    }
    if (SUCCEEDED(hr)) {
        capture->samples_ready = CreateEventW(NULL, FALSE, FALSE, NULL);
        if (!capture->samples_ready) hr = HRESULT_FROM_WIN32(GetLastError());
    }
    if (SUCCEEDED(hr)) try_spark_exclusive(capture, requested_frames);
    if (SUCCEEDED(hr) && !capture->format.exclusive) {
        WinSharedTiming timing = {0};
        hr = win_shared_initialize(capture->device, &capture->client, capture->wave, requested_frames, &timing);
        capture->format.engine_period_frames = timing.period;
        capture->format.default_period_frames = timing.default_period;
        capture->format.minimum_period_frames = timing.minimum;
        capture->format.maximum_period_frames = timing.maximum;
        capture->format.fundamental_period_frames = timing.fundamental;
        capture->format.low_period = timing.low_period;
        capture->format.low_period_error = timing.low_period_error;
        capture->format.stream_latency_ms = timing.latency_ms;
        if (SUCCEEDED(hr)) hr = prepare_capture_reader(capture->client, capture->samples_ready,
                                                      &capture->format.buffer_frames, &capture->reader);
    }
    if (enumerator) IMMDeviceEnumerator_Release(enumerator);
    if (FAILED(hr)) { *error = hr; win_capture_close(capture); return NULL; }
    *format = capture->format;
    *error = 0;
    return capture;
}
WinCapture *win_capture_open_paused(const wchar_t *endpoint_id, uint32_t channel,
                                    WinCaptureFormat *format, int32_t *error) {
    return win_capture_open_requested(endpoint_id, channel, 0, format, error);
}
int32_t win_capture_start(WinCapture *capture) {
    if (!capture || capture->started) return E_INVALIDARG;
    HRESULT hr = IAudioClient_Start(capture->client);
    if (SUCCEEDED(hr)) capture->started = 1;
    return hr;
}
int32_t win_capture_wait(WinCapture *capture, void *stop_event) {
    if (!capture || !capture->started || !stop_event) return E_INVALIDARG;
    HANDLE events[2] = {(HANDLE)stop_event, capture->samples_ready};
    for (;;) {
        DWORD result = WaitForMultipleObjects(2, events, FALSE, 100);
        if (result == WAIT_OBJECT_0) return 0;
        if (result == WAIT_OBJECT_0 + 1 || (result == WAIT_TIMEOUT && capture->format.exclusive)) {
            // Exclusive event capture reads one entire buffer per signal.
            // A timeout also permits one read to detect a disconnected device.
            capture->exclusive_packet_ready = capture->format.exclusive;
            return 1;
        }
        if (result == WAIT_FAILED) return HRESULT_FROM_WIN32(GetLastError());
        if (result != WAIT_TIMEOUT) return E_UNEXPECTED;
        // A removed endpoint can stop signaling. Keep the existing device-error
        // reporting even when no new audio-ready event arrives.
        UINT32 pending = 0;
        HRESULT hr = IAudioCaptureClient_GetNextPacketSize(capture->reader, &pending);
        if (FAILED(hr)) return hr;
        if (pending) return 1;
    }
}
WinCapture *win_capture_open(const wchar_t *endpoint_id, uint32_t channel,
                             WinCaptureFormat *format, int32_t *error) {
    WinCapture *capture = win_capture_open_paused(endpoint_id, channel, format, error);
    if (!capture) return NULL;
    *error = win_capture_start(capture);
    if (*error < 0) { win_capture_close(capture); return NULL; }
    return capture;
}

int32_t win_capture_read(WinCapture *capture, float *samples, uint32_t capacity,
                         WinCapturePacket *packet) {
    if (!capture || !samples || !packet) return E_INVALIDARG;
    memset(packet, 0, sizeof(*packet));
    packet->sample_seconds = NAN;
    packet->raw_sample_seconds = NAN;
    packet->driver_qpc_seconds = NAN;
    packet->clock_residual_seconds = NAN;
    packet->available_seconds = NAN;
    UINT32 next = capture->format.buffer_frames;
    HRESULT hr = S_OK;
    if (capture->format.exclusive) {
        if (!capture->exclusive_packet_ready) return S_OK;
    } else {
        hr = IAudioCaptureClient_GetNextPacketSize(capture->reader, &next);
        if (FAILED(hr) || !next) return hr;
    }
    if (next > capacity) return HRESULT_FROM_WIN32(ERROR_INSUFFICIENT_BUFFER);
    capture->exclusive_packet_ready = 0;
    BYTE *data = NULL;
    UINT32 frames = 0;
    DWORD flags = 0;
    UINT64 position = 0, qpc_100ns = 0;
    hr = IAudioCaptureClient_GetBuffer(capture->reader, &data, &frames, &flags, &position, &qpc_100ns);
    if (hr == AUDCLNT_S_BUFFER_EMPTY || (capture->format.exclusive && hr == AUDCLNT_E_BUFFER_ERROR)) return S_OK;
    if (FAILED(hr)) return hr;
    if (frames > capacity) {
        IAudioCaptureClient_ReleaseBuffer(capture->reader, 0);
        return HRESULT_FROM_WIN32(ERROR_INSUFFICIENT_BUFFER);
    }
    packet->available_seconds = win_capture_host_seconds();
    packet->frames = frames;
    packet->flags = flags;
    packet->device_frame = position;
    packet->raw_device_frame = position;
    packet->sample_period_seconds = 1.0 / capture->format.sample_rate;
    int timestamp_valid = !(flags & AUDCLNT_BUFFERFLAGS_TIMESTAMP_ERROR) && qpc_100ns > 0;
    packet->clock_discontinuity = (flags & AUDCLNT_BUFFERFLAGS_DATA_DISCONTINUITY) || !timestamp_valid;
    if (!(flags & AUDCLNT_BUFFERFLAGS_TIMESTAMP_ERROR)) {
        packet->driver_qpc_seconds = qpc_100ns / 10000000.0;
        packet->raw_sample_seconds = packet->driver_qpc_seconds;
    }
    if (timestamp_valid) {
        // The Spark MINI USB driver stamps exclusive buffers on completion.
        // Convert that boundary to the first sample so the clock fitter and
        // monitor receive the same position/QPC contract as in shared mode.
        if (capture->format.exclusive) packet->raw_sample_seconds -= frames * packet->sample_period_seconds;
        packet->sample_seconds = packet->raw_sample_seconds;
        packet->clock_residual_seconds = 0;
    }
    if (flags & AUDCLNT_BUFFERFLAGS_SILENT) {
        memset(samples, 0, frames * sizeof(*samples));
    } else if (capture->format.is_float && capture->format.channels == 1) {
        // The selected mono channel already has the engine's PCM layout.
        memcpy(samples, data, frames * sizeof(*samples));
    } else {
        const uint32_t bytes = capture->format.bits_per_sample / 8;
        for (uint32_t i = 0; i < frames; ++i) {
            float value;
            const BYTE *p = data + i * capture->wave->nBlockAlign + capture->channel * bytes;
            if (capture->format.is_float) memcpy(&value, p, sizeof(value));
            else if (bytes == 2) { int16_t v; memcpy(&v, p, sizeof(v)); value = v / 32768.0f; }
            else if (bytes == 3) {
                int32_t v = p[0] | (p[1] << 8) | (p[2] << 16);
                if (v & 0x800000) v |= (int32_t)0xff000000;
                value = v / 8388608.0f;
            } else { int32_t v; memcpy(&v, p, sizeof(v)); value = (float)(v / 2147483648.0); }
            samples[i] = value;
        }
    }
    hr = IAudioCaptureClient_ReleaseBuffer(capture->reader, frames);
    return hr;
}

void win_capture_close(WinCapture *capture) {
    if (!capture) return;
    if (capture->started) IAudioClient_Stop(capture->client);
    if (capture->reader) IAudioCaptureClient_Release(capture->reader);
    if (capture->wave) CoTaskMemFree(capture->wave);
    if (capture->client) IAudioClient_Release(capture->client);
    if (capture->device) IMMDevice_Release(capture->device);
    if (capture->samples_ready) CloseHandle(capture->samples_ready);
    free(capture);
}
