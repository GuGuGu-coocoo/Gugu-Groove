// SPDX-License-Identifier: AGPL-3.0-only
#pragma once
#include "models/score_query.hpp"

#include <filesystem>
#include <memory>
#include <cstdio>

// Optional known-score observer in the independent SoundShed companion.
// Onset callbacks and their original transport operate with or without a model.
class GroupQueries {
    struct Target {
        std::int32_t id{};
        std::array<int, 2> midi{};
        int count{};
        std::int64_t previous{}, due{};
        std::size_t next{};
    };
    static constexpr std::array<unsigned, 7> horizons{8, 24, 40, 56, 72, 88, 104};
    std::array<Target, 8> targets{};
    std::size_t count{};
    std::uint32_t revision{};
    std::int64_t first{};
    std::unique_ptr<small_group::Model> model;
    std::unique_ptr<small_group::Features> features;

    template<class T> static T get(const char* data) {
        T value;
        std::memcpy(&value, data, sizeof(T));
        return value;
    }
    template<class T> static void put(char* data, T value) {
        std::memcpy(data, &value, sizeof(T));
    }

public:
    explicit GroupQueries(const std::filesystem::path& model_path) {
        try {
            model = std::make_unique<small_group::Model>(model_path);
        } catch (const std::exception& error) {
            std::fprintf(stderr, "Optional score queries unavailable: %s\n", error.what());
        }
    }
    void reset() {
        count = 0;
        revision = 0;
        features.reset();
    }
    bool active() const { return features != nullptr; }

    void replace(const char* data, std::size_t bytes, std::uint64_t token, std::uint64_t next_frame) {
        if (!model || !token || bytes < 24 || get<std::uint32_t>(data + 4) != small_group::rate ||
            get<std::uint64_t>(data + 8) != token) return;
        const auto serial = get<std::uint32_t>(data + 16);
        const auto size = get<std::uint32_t>(data + 20);
        if (!serial || serial <= revision || size > targets.size() || bytes != 24 + 32 * size) return;
        std::array<Target, 8> proposed{};
        for (unsigned i = 0; i < size; ++i) {
            const char* raw = data + 24 + 32 * i;
            auto& q = proposed[i];
            q.id = get<std::int32_t>(raw);
            q.count = get<std::uint32_t>(raw + 4);
            q.midi = {get<std::int32_t>(raw + 8), get<std::int32_t>(raw + 12)};
            q.previous = get<std::int64_t>(raw + 16);
            q.due = get<std::int64_t>(raw + 24);
            const auto frame = static_cast<std::int64_t>(next_frame);
            if (q.id < 0 || (q.count != 1 && q.count != 2) || q.midi[0] < 35 || q.midi[0] > 88 ||
                (q.count == 2 && (q.midi[1] <= q.midi[0] || q.midi[1] > 88)) ||
                q.due < frame - small_group::rate || q.due > frame + 2 * small_group::rate ||
                (q.previous >= 0 && q.previous > q.due)) return;
            // Overlapping requests retain their progress even when the chart window moves.
            for (std::size_t j = 0; j < count; ++j) {
                const auto& old = targets[j];
                if (old.id == q.id && old.midi == q.midi && old.count == q.count &&
                    std::abs(old.due - q.due) <= 2) q.next = old.next;
            }
        }
        revision = serial;
        targets = proposed;
        count = size;
        if (count == 0) {
            features.reset();
        } else if (!features) {
            first = static_cast<std::int64_t>(next_frame);
            features = std::make_unique<small_group::Features>();
        }
    }

    void push(float sample) { features->push(sample); }
    template<class Detector> void finish_frame(const Detector& detector) { features->finish_frame(detector); }

    template<class Send>
    void evaluate(std::uint64_t token, std::uint64_t packet_first, std::uint64_t end, bool gate, Send send) {
        if (!features) return;
        for (std::size_t i = 0; i < count; ++i) {
            auto& q = targets[i];
            while (q.next < horizons.size()) {
                const auto horizon = horizons[q.next];
                const double at = double(q.due - first) / small_group::rate + horizon * .001;
                const auto deadline = q.due + (small_group::rate * horizon + 999) / 1000;
                if (deadline > static_cast<std::int64_t>(end)) break;
                ++q.next;
                // Do not score late or discontinuous packets using an unprepared spectral history.
                if (!gate || q.due - first < small_group::rate * .15 ||
                    deadline <= static_cast<std::int64_t>(packet_first)) continue;
                small_group::Evidence evidence{};
                auto pitches = std::span<const int>(q.midi.data(), q.count);
                const double previous = q.previous < 0 ? -1. : double(q.previous - first) / small_group::rate;
                if (!features->query(previous, double(q.due - first) / small_group::rate, at, pitches, evidence) ||
                    evidence.rise[0] < .035f || (q.count == 2 && evidence.rise[1] < .035f)) continue;
                const double probability = model->probability(evidence.x);
                if (probability < (q.count == 1 ? model->single_threshold : model->dyad_threshold)) continue;
                constexpr auto analysis_delay = static_cast<std::int64_t>(.016 * small_group::rate + .5);
                if (evidence.source[0] <= analysis_delay ||
                    (q.count == 2 && evidence.source[1] <= analysis_delay)) continue;
                const std::uint64_t a = first + evidence.source[0] - analysis_delay;
                const std::uint64_t b = q.count == 2 ? first + evidence.source[1] - analysis_delay : 0;
                std::array<char, 80> reply{};
                std::memcpy(reply.data(), "PGR1", 4);
                put(reply.data()+4, revision);
                put(reply.data()+8, token);
                put(reply.data()+16, q.id);
                put(reply.data()+20, static_cast<std::uint32_t>(q.count));
                put(reply.data()+24, static_cast<std::uint32_t>(q.midi[0]));
                put(reply.data()+28, static_cast<std::uint32_t>(q.midi[1]));
                put(reply.data()+32, a);
                put(reply.data()+40, b);
                put(reply.data()+48, q.count == 2 ? std::min(a,b) : a);
                put(reply.data()+56, static_cast<std::uint64_t>(first + evidence.frontier));
                put(reply.data()+64, end);
                put(reply.data()+72, static_cast<float>(probability));
                put(reply.data()+76, horizon);
                send(reply);
            }
        }
    }
};
