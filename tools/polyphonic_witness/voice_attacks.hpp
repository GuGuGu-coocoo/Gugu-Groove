// SPDX-License-Identifier: AGPL-3.0-only
#pragma once

#include "voice_attack_model.h"
#include <array>
#include <cstdint>
#include <cstdio>
#include <filesystem>
#include <fstream>
#include <memory>
#include <vector>

class VoiceAttacks {
    static constexpr float cutoff = .83f, resetCutoff = .70f, presenceCutoff = .45f;
    static constexpr uint64_t refractoryFrames = 1279, originLookback = 292;
    struct Pitch {
        uint64_t released{};
        bool above{}, rearmed = true;
    };

    std::unique_ptr<VoiceAttackModel, decltype(&voice_attack_model_destroy)> model{nullptr, voice_attack_model_destroy};
    std::unique_ptr<VoiceInnovation, decltype(&voice_innovation_destroy)> state{nullptr, voice_innovation_destroy};
    std::array<Pitch, VOICE_INNOVATION_PITCHES> pitches{};
    uint64_t firstFrame{};

public:
    using Posterior = std::array<float, 2 * VOICE_INNOVATION_PITCHES>;

    VoiceAttacks(const std::filesystem::path& path, bool enabled) {
        if (!enabled) return;
        std::ifstream file(path, std::ios::binary | std::ios::ate);
        const auto length = file.tellg();
        if (length > 0 && length <= VOICE_ATTACK_MODEL_MAX_BYTES) {
            std::vector<char> bytes(static_cast<std::size_t>(length));
            if (file.seekg(0).read(bytes.data(), length))
                model.reset(voice_attack_model_load(bytes.data(), bytes.size()));
        }
        if (model) state.reset(voice_innovation_create());
        if (!state) std::fputs("Optional voice attack model unavailable\n", stderr);
    }

    bool active(uint32_t rate) const { return state && rate == VOICE_INNOVATION_RATE; }

    void reset(uint64_t first) {
        voice_innovation_reset(state.get());
        pitches.fill(Pitch{});
        firstFrame = first;
    }

    void feed(const float* samples, std::size_t count) {
        voice_innovation_feed(state.get(), samples, count);
    }

    template<class Emit>
    void observe(const Posterior& posterior, uint64_t end, bool gate, Emit emit) {
        if (!voice_innovation_observe(state.get(), posterior.data())) return;
        for (int i = 0; i < VOICE_INNOVATION_PITCHES; ++i) {
            const int midi = VOICE_INNOVATION_FIRST_MIDI + i;
            float features[VOICE_INNOVATION_FEATURES];
            if (!voice_innovation_features(state.get(), midi, features)) continue;
            const float score = voice_attack_probability(model.get(), features);
            auto& pitch = pitches[i];
            if (score < resetCutoff) pitch.rearmed = true;
            const bool rising = !pitch.above && score >= cutoff;
            pitch.above = score >= cutoff;
            if (!rising || !pitch.rearmed || (pitch.released && end - pitch.released < refractoryFrames)) continue;
            pitch.released = end;
            pitch.rearmed = false;
            const float presence = posterior[2 * i + 1];
            if (gate && presence >= presenceCutoff && end - firstFrame >= originLookback)
                emit(midi, end - originLookback, score, presence);
        }
    }
};
