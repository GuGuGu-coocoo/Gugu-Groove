// Independent causal pitch verification at the end of a 512-frame hop.
#pragma once

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>

namespace cycle {
struct Lag {
    int whole;
    float part;
    Lag() = default;
    explicit Lag(double delay) : whole(static_cast<int>(delay)),
        part(static_cast<float>(delay - whole)) {}
};

struct Bank {
    std::array<Lag, 110> lag{};
    int width;
    explicit Bank(int rate) : width(static_cast<int>(std::lround(rate * .010))) {
        for (int m=26; m<=100; ++m)
            lag[m] = Lag(rate/(440.*std::exp2((m-69)/12.)));
    }
    // At most 480 + 1308 + 1 samples. Never read before this stream.
    float score(const float* end, int available, int m, bool fractional) const {
        auto [k,r] = lag[m];
        if (!fractional) {
            if (r >= .5f) ++k;
            r=0;
        }
        if (available < width+k+1) return 0;
        const float *x=end-width, *y=x-k;
        float a=0, b=0, sum=0, cross=0;
        for (int i=0; i<width; ++i) {
            float u=x[i], v=y[i]+r*(y[i-1]-y[i]);
            a+=u;
            b+=v;
            sum+=u*u+v*v;
            cross+=u*v;
        }
        const float power=sum-(a*a+b*b)/width;
        return power>1.e-9f ? 2*(cross-a*b/width)/power : 0;
    }
    bool accept(const float* end, int available, int midi, bool strict) const {
        if (midi<38 || midi>88) return false;
        auto value=[&](int m){return score(end,available,m,strict);};
        const float target=value(midi);
        if (target < .60f || target <= value(midi-1) || target <= value(midi+1)) return false;
        // At 2T a stationary voice is also periodic. A clearly stronger 2T
        // suggests an octave below; a similarly strong T/2 suggests one above.
        return !strict || (target > value(midi+12)+.05f && target+.05f > value(midi-12));
    }
};

using Mask = std::uint64_t;
constexpr int pitches = 54;
struct Track {
    std::int64_t last = -100000;
    int prior = 0;
    int pick = 0;
    bool armed = true;
};

struct Tracker {
    std::array<Track,pitches> voice{};
    Mask previous = 0;
    std::int64_t frame = 0;
    int rate;

    void step(Mask raw, const std::uint8_t* live, const std::uint8_t* pick,
              Mask& attacks, Mask& checked) {
        attacks = checked = 0;
        frame += 512;
        for (int j=3; j<pitches; ++j) {
            auto& v = voice[j];
            const Mask bit = Mask{1} << j;
            const int a = live[j], b = pick[j];
            // A strong joint peak can enter immediately. Two successive
            // moderate frames can also establish a new string. Scores are
            // evidence weights, not calibrated independent probabilities.
            const int joint = a*b;
            const bool fresh = joint >= 160*160 ||
                (joint >= 80*80 && joint + v.prior*v.pick >= 160*160);
            if (b < 32 && v.pick < 32) v.armed = true;
            if (v.armed && fresh && (frame-v.last)*1LL*1000 >= rate*55) {
                attacks |= bit;
                v.armed = false;
                v.last = frame;
            }
            // Occupancy is independent of a new action. Require current
            // acoustic evidence even when a previous observation agrees.
            if ((raw & bit) && (fresh || a >= 128 || (previous & bit)))
                checked |= bit;
            v.prior = a;
            v.pick = b;
        }
        previous = raw;
    }
};

// Input is native-rate PCM, even when the spectral head is resampled.
// The history is mirrored so all five delayed windows are contiguous.
struct Stream {
    static constexpr int capacity = 2048;
    std::array<float, 2*capacity> history{};
    int cursor = 0, available = 0;
    Bank bank{44100};
    Tracker tracker{{}, 0, 0, 44100};

    void reset(int rate) {
        cursor = available = 0;
        bank = Bank(rate);
        tracker = Tracker{{}, 0, 0, rate};
    }
    void push(const float* samples, int count) {
        for (int i = 0; i < count; ++i) {
            history[cursor] = history[cursor+capacity] = samples[i];
            cursor = (cursor+1) % capacity;
        }
        available = std::min(capacity, available+count);
    }
    int finish(Mask raw, const auto& present, const auto& picked) {
        std::array<std::uint8_t, pitches> live{}, pick{};
        auto encode = [](float v) { return std::lround(255*std::clamp(v, 0.f, 1.f)); };
        int sum = 0, peak = 0, lead = 0;
        for (int j = 0; j < pitches; ++j) {
            live[j] = encode(present[j]);
            pick[j] = encode(picked[j]);
            const int score = live[j]*pick[j];
            sum += score;
            if (score > peak) {
                peak = score;
                lead = j;
            }
        }
        Mask attacks, checked;
        tracker.step(raw, live.data(), pick.data(), attacks, checked);
        if (2*(2*peak-sum) <= 255*255 || !(raw & attacks & (Mask{1} << lead))) return 0;
        const int midi = lead+35;
        return bank.accept(history.data()+capacity+cursor, available, midi, true) ? midi : 0;
    }
};
} // namespace cycle
