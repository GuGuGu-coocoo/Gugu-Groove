// SPDX-License-Identifier: AGPL-3.0-only
#pragma once

#include <algorithm>
#include <array>
#include <bit>
#include <cstdint>
#include <span>

namespace slow_roll
{
constexpr int lowestMidi = 35;
constexpr int pitchCount = 54;
constexpr std::size_t maxVoices = 6;

struct Voice
{
    int midi = 0;
    std::uint64_t observedFrame = 0;
};

struct Evidence
{
    std::uint64_t observedFrame = 0;
    std::array<Voice, maxVoices> voices{};
    std::size_t count = 0;
};

class Detector
{
public:
    explicit Detector(std::uint32_t sampleRate) : rate(sampleRate) {}

    // Each call supplies a new, available model frame. The host resets on a
    // capture discontinuity. Frame numbers are exclusive sample frontiers.
    void Reset()
    {
        *this = Detector(rate);
    }

    bool Observe(std::uint64_t frame, std::span<const float, 2 * pitchCount> probabilities,
                 bool gateOpen, Evidence& result)
    {
        if (frame <= previousFrame) return false;
        previousFrame = frame;
        std::uint64_t fresh = 0;
        std::uint64_t strong = 0;
        std::uint64_t audible = 0;
        for (int pitch = 0; pitch < pitchCount; ++pitch)
        {
            const auto bit = std::uint64_t{1} << pitch;
            const auto start = probabilities[2 * pitch];
            const auto sound = probabilities[2 * pitch + 1];
            if (start < .25f) armed |= bit;
            if (sound > .35f) audible |= bit;
            if (sound > .50f) strong |= bit;
            if ((armed & bit) && start >= .70f && sound >= .35f && pitch + lowestMidi >= 38)
                fresh |= bit;
        }
        armed &= ~fresh;
        std::uint64_t before = 0;
        // The next slot contains the ninth preceding frame. The first five
        // slots form the start-note absence check used by the Python replay.
        for (std::size_t back = 0; back < 5; ++back)
            before |= history[(cursor + back) % history.size()];
        const bool hasHistory = filled == history.size();
        history[cursor] = audible;
        cursor = (cursor + 1) % history.size();
        if (!hasHistory) ++filled;

        if (!gateOpen)
        {
            ClearCohort();
            return false;
        }
        if (count && (LongerThan(frame - voices[count - 1].observedFrame, 155) ||
                      LongerThan(frame - voices[0].observedFrame, 290)))
            ClearCohort();
        if (std::popcount(fresh) > 1)
            ClearCohort();
        else if (fresh)
        {
            const int midi = static_cast<int>(std::countr_zero(fresh)) + lowestMidi;
            if (count && !Continues(frame, midi, probabilities)) ClearCohort();
            if (count || (hasHistory && !(before & fresh)))
            {
                voices[count++] = Voice{midi, frame};
                owned |= fresh;
            }
        }

        if (count < 3 || ShorterThan(voices[count - 1].observedFrame - voices[0].observedFrame, 100) || strong != owned)
        {
            previousExact = 0;
            return false;
        }
        const bool ready = previousExact == owned && announced != owned &&
                           !LongerThan(frame - voices[count - 1].observedFrame, 46);
        previousExact = owned;
        if (!ready) return false;
        announced = owned;
        result = Evidence{frame, voices, count};
        return true;
    }

private:
    bool LongerThan(std::uint64_t frames, unsigned ms) const
    {
        return frames > std::uint64_t{rate} * ms / 1000;
    }

    bool ShorterThan(std::uint64_t frames, unsigned ms) const
    {
        return frames < (std::uint64_t{rate} * ms + 999) / 1000;
    }

    bool Continues(std::uint64_t frame, int midi, std::span<const float, 2 * pitchCount> probabilities) const
    {
        const auto& previous = voices[count - 1];
        const auto gap = frame - previous.observedFrame;
        if (ShorterThan(gap, 35) || LongerThan(gap, 140) ||
            LongerThan(frame - voices[0].observedFrame, 290) || count >= voices.size())
            return false;
        for (std::size_t index = 0; index < count; ++index)
        {
            const auto old = voices[index].midi;
            if (old == midi || probabilities[2 * (old - lowestMidi) + 1] <= .36f) return false;
        }
        if (count == 1) return true;
        if ((previous.midi - voices[count - 2].midi) * (midi - previous.midi) <= 0) return false;
        auto shortest = gap;
        auto longest = gap;
        for (std::size_t index = 1; index < count; ++index)
        {
            const auto interval = voices[index].observedFrame - voices[index - 1].observedFrame;
            shortest = std::min(shortest, interval);
            longest = std::max(longest, interval);
        }
        return 5 * longest <= 11 * shortest;
    }

    void ClearCohort()
    {
        count = 0;
        owned = previousExact = announced = 0;
    }

    std::uint32_t rate;
    std::array<std::uint64_t, 9> history{};
    std::array<Voice, maxVoices> voices{};
    std::size_t cursor = 0;
    std::size_t filled = 0;
    std::size_t count = 0;
    std::uint64_t armed = (std::uint64_t{1} << pitchCount) - 1;
    std::uint64_t owned = 0;
    std::uint64_t previousExact = 0;
    std::uint64_t announced = 0;
    std::uint64_t previousFrame = 0;
};
} // namespace slow_roll
