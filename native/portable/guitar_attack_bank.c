// Original two-resolution harmonic measurements and a compact causal, pitch-shared classifier.
#include "guitar_attack_bank.h"
#include "guitar_attack_bank_weights.h"
#include <math.h>
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>

enum { RATE = 11025, HOP = 110, N = 1024, PITCHES = 59, FEATURES = 20, HISTORY = 7 };
static const double tau = 6.2831853071795864769;
struct GuitarAttackBank {
    unsigned input_rate, filled, window_index, hop;
    uint64_t samples, rows;
    double area;
    float audio[512], windows[2][512], cosine[N/2], sine[N/2];
    unsigned bins[PITCHES][5], reverse[N];
    float fractions[PITCHES][5];
    float history[HISTORY][PITCHES][FEATURES], real[N], imag[N], mag[N/2+1];
    bool active[PITCHES], published[PITCHES];
    int64_t start[PITCHES], last[PITCHES];
};

void guitar_attack_bank_reset(GuitarAttackBank *b) {
    if (!b) return;
    b->filled = b->window_index = b->hop = 0;
    b->samples = b->rows = 0;
    b->area = 0;
    memset(b->audio, 0, sizeof(b->audio));
    memset(b->history, 0, sizeof(b->history));
    memset(b->active, 0, sizeof(b->active));
    memset(b->published, 0, sizeof(b->published));
    for (int p = 0; p < PITCHES; ++p) b->last[p] = b->start[p] = -100;
}

GuitarAttackBank *guitar_attack_bank_create(double rate) {
    if (!isfinite(rate) || rate < RATE || rate > 192000 || round(rate) != rate) return NULL;
    GuitarAttackBank *b = calloc(1, sizeof(*b));
    if (!b) return NULL;
    b->input_rate = (unsigned)rate;
    for (unsigned i = 0; i < N; ++i) {
        unsigned x = i, r = 0;
        for (unsigned j = 1; j < N; j *= 2) { r = 2*r + (x & 1); x >>= 1; }
        b->reverse[i] = r;
        if (i < N/2) { b->cosine[i] = cos(tau*i/N); b->sine[i] = -sin(tau*i/N); }
    }
    for (int k = 0; k < 2; ++k) {
        int n = 256 << k;
        for (int i = 0; i < n; ++i) b->windows[k][i] = (1-cos(tau*i/(n-1)))*2/(n-1);
    }
    for (int p = 0; p < PITCHES; ++p) for (int h = 0; h < 5; ++h) {
        double x = fmin(511.999, 440.*exp2((35+p-69)/12.)*(h+1)*N/RATE);
        b->bins[p][h] = (unsigned)x;
        b->fractions[p][h] = x - (unsigned)x;
    }
    guitar_attack_bank_reset(b);
    return b;
}
void guitar_attack_bank_destroy(GuitarAttackBank *b) { free(b); }

static void measure(GuitarAttackBank *b, unsigned row, int k) {
    int n = 256 << k, offset = k*10;
    memset(b->real, 0, sizeof(b->real));
    memset(b->imag, 0, sizeof(b->imag));
    for (int i = 0; i < n; ++i)
        b->real[b->reverse[i]] = b->audio[(b->window_index+512-n+i)%512] * b->windows[k][i];
    for (unsigned half = 1; half < N; half *= 2) {
        unsigned stride = N/(2*half);
        for (unsigned start = 0; start < N; start += 2*half) for (unsigned j = 0; j < half; ++j) {
            unsigned l = start+j, r = l+half, t = j*stride;
            float re = b->cosine[t]*b->real[r] - b->sine[t]*b->imag[r];
            float im = b->sine[t]*b->real[r] + b->cosine[t]*b->imag[r];
            b->real[r] = b->real[l]-re; b->imag[r] = b->imag[l]-im;
            b->real[l] += re; b->imag[l] += im;
        }
    }
    for (unsigned i = 0; i <= N/2; ++i)
        b->mag[i] = sqrtf(b->real[i]*b->real[i] + b->imag[i]*b->imag[i]);
    unsigned previous = b->rows < 3 ? 0 : (row+HISTORY-3)%HISTORY;
    for (int p = 0; p < PITCHES; ++p) for (int h = 0; h < 5; ++h) {
        unsigned i = b->bins[p][h];
        float a = b->mag[i] + b->fractions[p][h]*(b->mag[i+1]-b->mag[i]);
        float value = (fmaxf(-90,20*log10f(fmaxf(a,1e-7f)))+45)/25;
        b->history[row][p][offset+h] = value;
        b->history[row][p][offset+5+h] = 1.25f*(value-b->history[previous][p][offset+h]);
    }
}

static void logits(const GuitarAttackBank *b, unsigned row, int p, float out[2]) {
    static const int lags[] = {0,1,3,6}, neighbors[] = {-12,-7,-1,1,7,12};
    static const int dimensions[] = {0,1,5,6,10,11,15,16};
    float x[129], h[64], g[32]; int at = 0;
    for (int k = 0; k < 4; ++k) {
        unsigned i = b->rows < (unsigned)lags[k] ? 0 : (row+HISTORY-lags[k])%HISTORY;
        memcpy(x+at, b->history[i][p], FEATURES*sizeof(float)); at += FEATURES;
    }
    for (int k = 0; k < 6; ++k) {
        int q = p+neighbors[k];
        for (int s = 0; s < 8; ++s) {
            int d = dimensions[s];
            x[at++] = q < 0 || q >= PITCHES ? 0 : b->history[row][p][d]-b->history[row][q][d];
        }
    }
    x[at] = (p-29)/29.f;
    memcpy(h, bank_b0, sizeof(h)); memcpy(g, bank_b1, sizeof(g)); memcpy(out, bank_b2, 2*sizeof(float));
    for (int i = 0; i < 129; ++i) {
        float v = (x[i]-bank_mean[i])/bank_sd[i];
        for (int j = 0; j < 64; ++j) h[j] += v*bank_w0[i*64+j];
    }
    for (int i = 0; i < 64; ++i) if (h[i] > 0)
        for (int j = 0; j < 32; ++j) g[j] += h[i]*bank_w1[i*32+j];
    for (int i = 0; i < 32; ++i) if (g[i] > 0) {
        out[0] += g[i]*bank_w2[i*2]; out[1] += g[i]*bank_w2[i*2+1];
    }
}

static void analyze(GuitarAttackBank *b, double threshold, GuitarBankCallback callback, void *ctx) {
    unsigned row = b->rows%HISTORY;
    measure(b,row,0); measure(b,row,1);
    for (int p = 0; p < PITCHES; ++p) {
        float y[2];
        logits(b,row,p,y);
        bool active = y[0] >= -2.5f && y[1] >= -.5f;
        if (active && !b->active[p]) {
            b->start[p] = (int64_t)b->rows;
            bool eligible = b->rows >= 4 && b->start[p]-b->last[p]>=4;
            b->published[p] = !eligible;
            if (eligible) b->last[p] = b->start[p];
        }
        b->active[p] = active;
        if (!active || b->published[p] || (int64_t)b->rows-b->start[p]>=4) continue;
        const size_t count = sizeof(bank_cutoff)/sizeof(bank_cutoff[0]);
        size_t j = 0;
        while (j < count && y[0] >= bank_cutoff[j]) ++j;
        if (!j || bank_reliability[j-1] < threshold) continue;
        b->published[p] = true;
        uint64_t origin = (uint64_t)(b->start[p]+1-4)*HOP*b->input_rate/RATE;
        GuitarBankAttack event = {35+p, bank_reliability[j-1], origin, b->samples-1};
        if (callback) callback(ctx,&event);
    }
    ++b->rows;
}

void guitar_attack_bank_feed(GuitarAttackBank *b, const float *mono, size_t count,
                            double threshold, GuitarBankCallback callback, void *ctx) {
    if (!b || !mono || !isfinite(threshold) || threshold<0 || threshold>1) return;
    for (size_t i = 0; i < count; ++i) {
        if (!isfinite(mono[i])) { guitar_attack_bank_reset(b); continue; }
        ++b->samples;
        unsigned units = RATE;
        // Integrate over exact fractional source samples. At 44.1 kHz this
        // reduces to the four-sample box mean used to train the classifier.
        while (units) {
            unsigned left = b->input_rate-b->filled, n = units < left ? units : left;
            b->area += mono[i]*(double)n; b->filled += n; units -= n;
            if (b->filled != b->input_rate) continue;
            b->audio[b->window_index] = b->area/b->input_rate;
            b->filled = 0; b->area = 0; b->window_index = (b->window_index+1)%512;
            if (++b->hop == HOP) { b->hop = 0; analyze(b,threshold,callback,ctx); }
        }
    }
}
