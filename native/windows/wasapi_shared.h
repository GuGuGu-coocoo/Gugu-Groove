#pragma once
#include <audioclient.h>

/* Shared capture/render negotiate the same legal-period rule. Capacity is not
 * the engine period. A rejected low-period request uses a fresh default client. */
typedef struct {
    UINT32 period, default_period, fundamental, minimum, maximum;
    HRESULT low_period_error;
    int low_period;
    double latency_ms;
} WinSharedTiming;
static HRESULT win_shared_initialize(IMMDevice *device, IAudioClient **client,
                                    const WAVEFORMATEX *wave, UINT32 wanted,
                                    WinSharedTiming *timing) {
    memset(timing, 0, sizeof(*timing));
    IAudioClient3 *client3 = NULL;
    HRESULT hr = IAudioClient_QueryInterface(*client, &IID_IAudioClient3, (void **)&client3);
    if (SUCCEEDED(hr)) {
        hr = IAudioClient3_GetSharedModeEnginePeriod(client3, wave, &timing->default_period,
            &timing->fundamental, &timing->minimum, &timing->maximum);
        if (SUCCEEDED(hr) && wanted && timing->fundamental) {
            UINT32 period = wanted < timing->minimum ? timing->minimum : wanted;
            period = ((period + timing->fundamental - 1) / timing->fundamental) * timing->fundamental;
            if (period > timing->maximum) period = timing->maximum;
            hr = IAudioClient3_InitializeSharedAudioStream(client3, AUDCLNT_STREAMFLAGS_EVENTCALLBACK,
                                                          period, wave, NULL);
            if (SUCCEEDED(hr)) { timing->period = period; timing->low_period = 1; }
        } else if (SUCCEEDED(hr)) hr = E_NOTIMPL;
        IAudioClient3_Release(client3);
    }
    timing->low_period_error = hr;
    if (!timing->low_period) {
        /* Failed initialization can leave client state unsuitable for a retry. */
        IAudioClient_Release(*client); *client = NULL;
        hr = IMMDevice_Activate(device, &IID_IAudioClient, CLSCTX_ALL, NULL, (void **)client);
        if (SUCCEEDED(hr)) hr = IAudioClient_Initialize(*client, AUDCLNT_SHAREMODE_SHARED,
            AUDCLNT_STREAMFLAGS_EVENTCALLBACK, 0, 0, wave, NULL);
        if (FAILED(hr)) return hr;
        REFERENCE_TIME period = 0;
        if (SUCCEEDED(IAudioClient_GetDevicePeriod(*client, &period, NULL)))
            timing->period = (UINT32)llround(period * wave->nSamplesPerSec / 10000000.0);
    }
    /* Another shared client can already have selected a non-default engine
     * period. Query that running period even when our request fell back. */
    client3 = NULL;
    if (SUCCEEDED(IAudioClient_QueryInterface(*client, &IID_IAudioClient3, (void **)&client3))) {
        WAVEFORMATEX *running_wave = NULL; UINT32 running_period = 0;
        if (SUCCEEDED(IAudioClient3_GetCurrentSharedModeEnginePeriod(client3, &running_wave, &running_period)) &&
            running_wave && running_wave->nSamplesPerSec)
            timing->period = (UINT32)llround((double)running_period * wave->nSamplesPerSec / running_wave->nSamplesPerSec);
        if (running_wave) CoTaskMemFree(running_wave);
        IAudioClient3_Release(client3);
    }
    REFERENCE_TIME latency = 0;
    if (SUCCEEDED(IAudioClient_GetStreamLatency(*client, &latency))) timing->latency_ms = latency / 10000.0;
    return S_OK;
}
