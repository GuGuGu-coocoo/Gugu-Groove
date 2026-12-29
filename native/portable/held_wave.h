#ifndef GG_HELD_WAVE_H
#define GG_HELD_WAVE_H

#include <math.h>

/* A fit uses DC plus six quadratures centered on the fit window.
   Rotating these sine/cosine pairs preserves the isotropic ridge penalty.
   On this grid the even and odd columns are orthogonal, so the 13x13
   problem splits into two independent 7x7 and 6x6 systems. */
typedef struct {
    double even[7], odd[6], step;
} GGHeldTone;

static inline double gg_held_solve(const double *sum, int odd, double *b) {
    const int n = 7 - odd;
    double lower[7][7];
    double explained = 0;
    for (int i = 0; i < n; ++i) {
        for (int j = 0; j <= i; ++j) {
            /* cos(i)cos(j) and sin(i)sin(j) by product-to-sum. */
            double cross = sum[i + j + 2 * odd];
            double v = 0.5 * (sum[i - j] + (odd ? -cross : cross));
            for (int k = 0; k < j; ++k) v -= lower[i][k] * lower[j][k];
            if (i == j) {
                lower[i][j] = 1.0 / sqrt(v + 0.018 * sum[0]);
            } else {
                lower[i][j] = v * lower[j][j];
                b[i] -= lower[i][j] * b[j];
            }
        }
        b[i] *= lower[i][i];
        explained += b[i] * b[i];
    }
    /* ||L^-1 X'y||^2 above ranks the three ridge fits. */
    for (int i = n - 1; i >= 0; --i) {
        for (int j = i + 1; j < n; ++j) b[i] -= lower[j][i] * b[j];
        b[i] *= lower[i][i];
    }
    return explained;
}

static inline double gg_held_fit_at(const float *x, int n, double step, GGHeldTone *tone) {
    double sums[13], drive[6], a[6] = {0}, b[6] = {0};
    double dc = 0.0;
    tone->step = step;
    sums[0] = n;
    /* Centered sums of cos(k*w*t) are the real Dirichlet kernel.
       All k=1..12 are below one cycle/sample even for MIDI 88+12. */
    const double sh = sin(0.5 * step), ch = cos(0.5 * step);
    const double sw = sin(0.5 * n * step), cw = cos(0.5 * n * step);
    double hs = sh, hc = ch, ws = sw, wc = cw;
    for (int k = 1; k <= 12; ++k) {
        sums[k] = ws / hs;
        if (k <= 6) drive[k - 1] = 2.0 * (hc * hc - hs * hs);
        const double old_hs = hs, old_ws = ws;
        hs = hs * ch + hc * sh;
        hc = hc * ch - old_hs * sh;
        ws = ws * cw + wc * sw;
        wc = wc * cw - old_ws * sw;
    }
    /* Six Goertzel recurrences, with no per-sample trig or basis storage. */
    for (int i = 0; i < n; ++i) {
        const double v = x[i];
        dc += v;
        for (int h = 0; h < 6; ++h) {
            double next = v + drive[h] * a[h] - b[h];
            b[h] = a[h];
            a[h] = next;
        }
    }
    tone->even[0] = dc;
    hs = sh;
    hc = ch;
    ws = sw;
    wc = cw;
    for (int h = 0; h < 6; ++h) {
        /* Rotate the endpoint back to the window center. */
        double diff = a[h] - b[h], add = a[h] + b[h];
        tone->even[h + 1] = diff * wc * hc + add * ws * hs;
        tone->odd[h] = diff * ws * hc - add * wc * hs;
        const double old_hs = hs, old_ws = ws;
        hs = hs * ch + hc * sh;
        hc = hc * ch - old_hs * sh;
        ws = ws * cw + wc * sw;
        wc = wc * cw - old_ws * sw;
    }
    return gg_held_solve(sums, 0, tone->even) + gg_held_solve(sums, 1, tone->odd);
}

static inline double gg_held_error(const float *x, int n, int rate, int midi,
                                   const float *check, int hold, int offset) {
    const double base = (6.2831853071795864769 * 440.0 / rate) * exp2((midi - 69) / 12.0);
    const double tuning[3] = {0.9885140203528962, 1.0, 1.0116194403019225}; /* +/-20 cents */
    GGHeldTone best, trial;
    double top = -1.0;
    for (int k = 0; k < 3; ++k) {
        double score = gg_held_fit_at(x, n, base * tuning[k], &trial);
        if (score > top) {
            top = score;
            best = trial;
        }
    }
    if (!(top >= 0.0)) return INFINITY;
    double a[6], b[6], drive[6];
    for (int h = 0; h < 6; ++h) {
        const double w = (h + 1) * best.step;
        const double angle = (0.5 * (n + 1) + offset) * w;
        const double c = best.even[h + 1], s = best.odd[h];
        a[h] = c * cos(angle) + s * sin(angle);
        b[h] = c * cos(angle - w) + s * sin(angle - w);
        drive[h] = 2.0 * cos(w);
    }
    double error = 0.0;
    for (int i = 0; i < hold; ++i) {
        double residual = check[i] - best.even[0];
        for (int h = 0; h < 6; ++h) {
            residual -= a[h];
            double next = drive[h] * a[h] - b[h];
            b[h] = a[h];
            a[h] = next;
        }
        error += residual * residual;
    }
    return error;
}

/* A pluck can grow during the observation. Compare the shape of
   two complete cycles after the pick, independent of gain and DC offset.
   Never pad a missing first period with pre-attack audio. */
static inline int gg_wave_repeat(const float *end, int age, int rate, int midi) {
    if (midi < 38 || midi > 88 || (rate != 44100 && rate != 48000)) return 0;
    const int n = (int)lround(rate / (440.0 * exp2((midi - 69) / 12.0)));
    if (age < 2 * n) return 0;
    const float *x = end - 2 * n;
    double a = 0, b = 0, xx = 0, yy = 0, xy = 0;
    for (int i = 0; i < n; ++i) {
        const double u = x[i], v = x[i + n];
        a += u;
        b += v;
        xx += u * u;
        yy += v * v;
        xy += u * v;
    }
    xx -= a * a / n;
    yy -= b * b / n;
    return xx > 1e-9 && yy > 1e-9 && xy - a * b / n > 0.90 * sqrt(xx * yy);
}

/* PCM ends immediately before index length; age = length - onset.
   Pass up to four distinct acoustic candidates, never score targets.
   Need age + 13 or 19 ms of contiguous samples, at most 4752 frames. */
static inline int gg_held_wave(const float *pcm, int length, int rate, int age,
                               const int *candidates, int count) {
    if (!pcm || !candidates || count < 1 || count > 4 ||
        (rate != 44100 && rate != 48000) || age < 0 || age > 3840 ||
        age * 1000 < 18 * rate || age * 1000 > 80 * rate) return -1;
    /* The Python reference rounds 220.5 to the nearest even integer. */
    const int hold = rate / 200;
    const int fit = (rate * (age * 1000 >= 24 * rate ? 19 : 13) + 500) / 1000;
    if (length < age + fit || age < fit + hold) return -1;
    const float *older = pcm + (length - age - fit);
    const float *check = pcm + (length - hold);
    const float *train = check - fit;
    double energy = 0.0, old = 0.0;
    for (int i = 0; i < hold; ++i) energy += (double)check[i] * check[i];
    for (int i = 0; i < fit; ++i) old += (double)older[i] * older[i];
    if (!(energy > hold * 1.584893192461114e-5 && energy > 2.0 * old * hold / fit)) return -1;

    int winner = -1;
    double score = INFINITY, second = INFINITY;
    for (int i = 0; i < count; ++i) {
        const int midi = candidates[i];
        if (midi < 38 || midi > 88) return -1;
        const double e = gg_held_error(train, fit, rate, midi, check, hold, 0);
        if (e < score) {
            second = score;
            score = e;
            winner = midi;
        } else if (e < second && midi != winner) {
            second = e;
        }
    }
    if (!(score <= 0.50 * energy) || second < score + 0.05 * energy) return -1;
    const int shifts[4] = {-12, -1, 1, 12};
    for (int k = 0; k < 4; ++k) {
        const int midi = winner + shifts[k];
        int seen = 0;
        for (int j = 0; j < count; ++j) seen |= candidates[j] == midi;
        if (!seen && gg_held_error(train, fit, rate, midi, check, hold, 0) < score + 0.05 * energy)
            return -1;
    }
    const double tail = gg_held_error(older, fit, rate, winner, check, hold, age - hold);
    return tail >= score + 0.10 * energy && isfinite(tail) ? winner : -1;
}

#endif
