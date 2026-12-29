#pragma once

// Waveform-only impact expert, on a completed PCM window.
// All windows share the same right edge. No stream allocation, score or clock.
#include <math.h>
#include <stddef.h>

enum { GG_VIBRATION_INPUT = 2048, GG_VIBRATION_STRIDE = 4, GG_VIBRATION_FEATURES = 54 };

static inline void gg_vibration_view(const float *x, int n, int rate, float *f) {
    float z[GG_VIBRATION_INPUT / GG_VIBRATION_STRIDE];
    float e = 1e-14f, first = 0, max_power = 0, diff = 0, curve = 0, l1 = 0;
    int crossings = 0;
    float p = x[0], d = 0;
    for (int i = 0; i < n; ++i) {
        const float u = x[i], v = u - p, w = v - d;
        const float square = u * u;
        e += square;
        if (i < n / 2) first += square;
        max_power = fmaxf(max_power, square);
        diff += v * v;
        curve += w * w;
        l1 += fabsf(u);
        crossings += u * p < 0;
        p = u;
        d = v;
        if (i % GG_VIBRATION_STRIDE == GG_VIBRATION_STRIDE - 1)
            z[i/GG_VIBRATION_STRIDE] = .25f * (x[i-3] + x[i-2] + x[i-1] + x[i]);
    }
    f[0] = first / e;
    f[1] = n * max_power / e;
    f[2] = diff / e;
    f[3] = curve / (diff + 1e-14f);
    f[4] = l1 / sqrtf(n * e);
    f[5] = (float)crossings / n;
    const int pts = n / GG_VIBRATION_STRIDE, sr = rate / GG_VIBRATION_STRIDE;
    float high[4] = {0}, low[4] = {0};
    float dc = 0;
    for (int i = 0; i < pts; ++i) dc += z[i];
    dc /= pts;
    for (int i = 0; i < pts; ++i) z[i] -= dc;
    int count = 0;
    float best = 0, contrast = 0, abs_sum = 0, total = 0;
    for (int lag = sr / 1400; lag <= sr / 65 && lag <= pts * 2 / 3; ++lag) {
        float dot = 0, norm = 1e-14f;
        for (int i = lag; i < pts; ++i) {
            dot += z[i] * z[i-lag];
            norm += z[i] * z[i] + z[i-lag] * z[i-lag];
        }
        const float v = 2 * dot / norm;
        const int band = (lag >= sr/600) + (lag >= sr/300) + (lag >= sr/150);
        high[band] = fmaxf(high[band], v);
        low[band] = fminf(low[band], v);
        if (v > best) {
            best = v;
            contrast = lag * 1000.f / sr;
        }
        abs_sum += fabsf(v);
        total += v*v;
        count++;
    }
    for (int j = 0; j < 4; ++j) {
        f[6+j] = high[j];
        f[10+j] = low[j];
    }
    f[14] = best;
    f[15] = contrast;
    f[16] = abs_sum / count;
    f[17] = total / count;
}

static inline void gg_impact_features(const float *x, int rate, float *f) {
    for (int k = 0; k < 3; ++k) {
        const int w = 512 << k;
        gg_vibration_view(x + GG_VIBRATION_INPUT - w, w, rate, f + k*18);
    }
}



enum { GG_VIBRATION_CELLS = 16, GG_VIBRATION_BANDS = 7, GG_VIBRATION_HALF = 128, GG_VIBRATION_DAMPING = GG_VIBRATION_FEATURES + 8*GG_VIBRATION_BANDS + 4*8 };

static inline void gg_damping_features(const float *x,float *out) {
    float energy[GG_VIBRATION_CELLS][GG_VIBRATION_BANDS]={0};
    for(int j=0;j<GG_VIBRATION_CELLS;++j) {
        const float *a=x+j*GG_VIBRATION_HALF;
        float total=0;
        for(int t=0;t<GG_VIBRATION_HALF;++t) total+=a[t]*a[t];
        energy[j][0]=total;
        // A bank of successively longer first differences. No high-Q
        // response tied to one instrument, pickup or percussive resonance.
        for(int k=1;k<GG_VIBRATION_BANDS;++k) {
            const int lag=1<<(k-1);
            float value=0;
            for(int i=lag;i<GG_VIBRATION_HALF;++i) {
                const float d=a[i]-a[i-lag];
                value+=d*d;
            }
            energy[j][k]=value;
        }
    }
    for(int k=0;k<GG_VIBRATION_BANDS;++k) {
        float block[8]={0}, peak=0, total=0, first=0, mid=0;
        for(int i=0;i<8;++i) {
            block[i]=energy[2*i][k]+energy[2*i+1][k];
            total+=block[i];
            if(i<4) first+=block[i];
            else if(i<6) mid+=block[i];
            peak=fmaxf(peak,block[i]);
        }
        const float floor=1e-15f+total*.00001f;
        float max_earlier=floor, rise=0, fall=0, final=0;
        for(int i=0;i<8;++i) {
            const float z=block[i];
            if(i>=4) {
                rise=fmaxf(rise,z-max_earlier);
                fall=fmaxf(fall,max_earlier-z);
            }
            if(i>=6)final+=z;
            max_earlier=fmaxf(z,max_earlier);
        }
        *out++=first/(total+floor);
        *out++=mid/(total+floor);
        *out++=final/(total+floor);
        *out++=block[7]/(peak+floor);
        *out++=peak/(total+floor);
        *out++=rise/(peak+floor);
        *out++=fall/(peak+floor);
        *out++=(block[7]-block[6])/(final+floor);
    }
    for (int j=0;j<8;++j) {
        float scale=energy[2*j][0]+energy[2*j+1][0]+1e-14f;
        for(int k=1;k<=4;k++) {
            int band=k==4?6:k;
            *out++=log1pf((energy[2*j][band]+energy[2*j+1][band])/scale);
        }
    }
}
