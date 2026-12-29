// SPDX-License-Identifier: AGPL-3.0-only
#pragma once
#include <bit>
#include <cstddef>
#include <cstdint>
#include <memory>
#include <type_traits>
#include "runtime/stream.hpp"

namespace experts {
// Only the external worker owns this stream. The stock detector keeps its
// original low-note limit and does not need to enable pitch following.
class LiveStream {
    static constexpr int rate = 44100, hop = 236;
    Detector detector;
    Stream stream;
    std::array<float, hop> block{};
    int filled = 0;
    std::uint64_t base=0, end=0;
    bool active=false;
    std::uint64_t currentMask=0;
public:
    struct Evidence {
        std::array<float,pitches> scores{},weights{};
    };
    // A native packet is shorter than one detector hop.
    struct Deadline { std::uint64_t origin=0,end=0; int age=0; };
    struct Inspect {
        Evidence& data;
        Stream& owner;
        void candidate(int m,double score) const {
            data.scores[m]=static_cast<float>(score);
            data.weights[m]=owner.harmonic.weight(m);
        }
        void operator()(Decision) const {}
    };
    LiveStream() {
        detector.Prepare(rate,guitarfx::poly_note_model::Model());
        detector.SetThresholdDb(-50);
        detector.SetFollowPitch(true);
        stream.ranked = true;
    }
    std::uint64_t currentSet() const { return currentMask; }
    void close() {
        currentMask=0;
        if (!active) return;
        detector.Reset();
        stream.resetGuard();
        filled=0;
        active=false;
    }
    template<class Emit>
    void push(std::uint64_t first, const float* x, unsigned count, Emit emit, Evidence* evidence=nullptr, Deadline* deadline=nullptr) {
        if (!active) {
            base=end=first;
            active=true;
        }
        if (!stream.harmonic.valid() || detector.HopSamples()!=hop) return;
        for (unsigned i=0; i<count; ++i) {
            block[filled++] = x[i];
            if (filled<hop) continue;
            filled=0;
            end+=hop;
            std::array<bool,pitches> starts{};
            detector.Process(block.data(),hop,[&](const Detector::Event& e) {
                if (e.type==Detector::Event::Type::Start) starts[e.note-35]=true;
            });
            stream.harmonic.push(block.data(),hop);
            if (evidence) {
                *evidence={};
                stream.update(detector,starts,rate,Inspect{*evidence,stream});
            } else {
                stream.update(detector,starts,rate,[](Decision){});
            }
            // Offline diagnostics can see empty decisions before the score cutoff.
            if constexpr (requires { emit.checkpoint(end, stream.candidateAge()); })
                emit.checkpoint(end, stream.candidateAge());
            if (deadline && evidence) {
                for (float score:evidence->scores) if (score>=.015f) {
                    int age=stream.candidateAge();
                    *deadline={end-age*hop,end,age};
                    break;
                }
            }
            // A second grid consumes only evidence and deadlines. Its pair
            // scores and proposal packets have no readers.
            if constexpr (!std::is_same_v<Emit,std::nullptr_t>) {
                stream.assessPairs();
                currentMask=0;
                for (int m=3; m<pitches; ++m)
                    if (stream.rivals[m])
                        emit("PWC2",m+35,end,base+(stream.latest[m]+1ULL)*hop,stream.rivals[m]);
                for (int j=0; j<stream.groupCount; ++j) {
                    const auto& g=stream.groups[j];
                    currentMask |= g.mask; // nested proposals, valid only until next hop
                    emit("PWS2",std::popcount(g.mask),end,base+g.origin+1,g.mask);
                }
            }
        }
    }
};
}
