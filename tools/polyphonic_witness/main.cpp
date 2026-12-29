// SPDX-License-Identifier: AGPL-3.0-only

#ifdef __APPLE__
#define ACCELERATE_NEW_LAPACK
#endif
#ifdef _WIN32
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <winsock2.h>
#include <windows.h>
#else
#include <arpa/inet.h>
#include <cerrno>
#include <signal.h>
#include <sys/socket.h>
#include <unistd.h>
#endif

#include "dsp/PolyNoteDetector.h"
#include "group_queries.hpp"
#include "joint_pitch_sets.hpp"
#include "slow_roll_evidence.hpp"
#include "voice_attacks.hpp"
#include "runtime/repeat.hpp"
#include "runtime/compete.hpp"
#include <cstdlib>
#include "runtime/cycle.hpp"
#include "runtime/convert.hpp"
#include "string_entry.hpp"
#include "runtime/second_view.hpp"
#include <filesystem>

#include <array>
#include <bit>
#include <charconv>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <limits>
#include <string_view>

namespace
{
using guitarfx::PolyNoteDetector;

constexpr std::size_t kInputHeaderSize = 32;
constexpr std::size_t kMaxSamples = 128;
constexpr std::size_t kReplySize = 40;
constexpr std::size_t kVoiceReplySize = 48;
constexpr double kThresholdDb = -50.0;
constexpr int kLowestMidi = 38;
constexpr std::uint32_t kGateOpen = 1;

static_assert(std::endian::native == std::endian::little);
static_assert(sizeof(float) == 4 && std::numeric_limits<float>::is_iec559);
static_assert(PolyNoteDetector::kLowestNote == VOICE_INNOVATION_FIRST_MIDI &&
              PolyNoteDetector::kNotes == VOICE_INNOVATION_PITCHES &&
              PolyNoteDetector::kLowestNote == slow_roll::lowestMidi && PolyNoteDetector::kNotes == slow_roll::pitchCount);

template <typename Value> Value Read(const char* bytes)
{
    Value value;
    std::memcpy(&value, bytes, sizeof(value));
    return value;
}

template <typename Value> void Write(char* bytes, Value value)
{
    std::memcpy(bytes, &value, sizeof(value));
}

#ifdef _WIN32
using SocketHandle = SOCKET;
using SocketLength = int;
constexpr SocketHandle kInvalidSocket = INVALID_SOCKET;

int SocketError() { return WSAGetLastError(); }
bool RetryReceive(int error) { return error == WSAEINTR || error == WSAEMSGSIZE || error == WSAECONNRESET; }
bool ReceiveTimedOut(int error) { return error == WSAETIMEDOUT; }
#else
using SocketHandle = int;
using SocketLength = socklen_t;
constexpr SocketHandle kInvalidSocket = -1;

int SocketError() { return errno; }
bool RetryReceive(int error) { return error == EINTR; }
bool ReceiveTimedOut(int error) { return error == EAGAIN || error == EWOULDBLOCK; }
#endif

class ParentProcess
{
public:
    explicit ParentProcess(unsigned int id)
    {
#ifdef _WIN32
        if (id != 0)
            process = OpenProcess(SYNCHRONIZE, FALSE, id);
#else
        if (id <= static_cast<unsigned int>(std::numeric_limits<pid_t>::max()))
            pid = static_cast<pid_t>(id);
#endif
    }

    ParentProcess(const ParentProcess&) = delete;
    ParentProcess& operator=(const ParentProcess&) = delete;

    ~ParentProcess()
    {
#ifdef _WIN32
        if (process != nullptr)
            CloseHandle(process);
#endif
    }

    bool Alive() const
    {
#ifdef _WIN32
        return process != nullptr && WaitForSingleObject(process, 0) == WAIT_TIMEOUT;
#else
        return pid > 0 && (kill(pid, 0) == 0 || errno == EPERM);
#endif
    }

private:
#ifdef _WIN32
    HANDLE process = nullptr;
#else
    pid_t pid = 0;
#endif
};

class LocalSocket
{
public:
    LocalSocket() = default;
    LocalSocket(const LocalSocket&) = delete;
    LocalSocket& operator=(const LocalSocket&) = delete;

    ~LocalSocket()
    {
#ifdef _WIN32
        if (handle != kInvalidSocket)
            closesocket(handle);
        if (started)
            WSACleanup();
#else
        if (handle != kInvalidSocket)
            close(handle);
#endif
    }

    bool Open(std::uint16_t port)
    {
#ifdef _WIN32
        WSADATA data;
        const int startup = WSAStartup(MAKEWORD(2, 2), &data);
        if (startup != 0)
        {
            std::fprintf(stderr, "Could not initialize Winsock (%d)\n", startup);
            return false;
        }
        started = true;
#endif
        handle = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
        if (handle == kInvalidSocket)
        {
            std::fprintf(stderr, "Could not open the UDP socket (%d)\n", SocketError());
            return false;
        }
        sockaddr_in local{};
        local.sin_family = AF_INET;
        local.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
        local.sin_port = htons(port);
        if (bind(handle, reinterpret_cast<const sockaddr*>(&local), sizeof(local)) != 0)
        {
            std::fprintf(stderr, "Could not bind 127.0.0.1:%u (%d)\n", static_cast<unsigned int>(port), SocketError());
            return false;
        }
        return true;
    }

    bool SetReceiveTimeout() const
    {
#ifdef _WIN32
        const DWORD timeout = 500;
#else
        const timeval timeout{0, 500000};
#endif
        return setsockopt(handle, SOL_SOCKET, SO_RCVTIMEO,
                          reinterpret_cast<const char*>(&timeout), sizeof(timeout)) == 0;
    }

    SocketHandle handle = kInvalidSocket;

private:
#ifdef _WIN32
    bool started = false;
#endif
};

class Witness
{
public:
    Witness(const std::filesystem::path& folder, bool emitSlowRoll, bool emitVoice, bool emitSets, bool recoverSets, bool enableExperts, bool enableFusion, bool enableBlind)
        : expert(enableExperts && emitSets ? std::make_unique<experts::LiveStream>() : nullptr),
          fusion(expert && enableFusion ? std::make_unique<experts::FusedPresence>() : nullptr),
          blind(fusion && enableBlind ? std::make_unique<experts::BlindSets>() : nullptr),
          queries(folder / "group_query_v1.ggsq"), attacks(folder / "voice_attack_v1.ggva", emitVoice),
          sets(folder / "joint_set_v1.ggps", emitSets, recoverSets),
          observeSlowRoll(emitSlowRoll) {}
    void Receive(const char* data, std::size_t size, SocketHandle socket, const sockaddr_in& sender,
                 SocketLength senderSize)
    {
        if (size >= 4 && std::memcmp(data, "PGQ1", 4) == 0) {
            if (sampleRate == small_group::rate) queries.replace(data, size, streamToken, nextFrame);
            return;
        }
        if (size == 24 && std::memcmp(data, "PGN1", 4) == 0) {
            const auto end = Read<std::uint64_t>(data + 16);
            if (sets.active(sampleRate) && Read<std::uint64_t>(data + 8) == streamToken &&
                end > 0 && end <= nextFrame && nextFrame-end <= (sampleRate * 75u + 999u) / 1000u)
                sets.nativeAnchor(static_cast<double>(end)/sampleRate);
            return;
        }
        if (size < kInputHeaderSize || std::memcmp(data, "PWA1", 4) != 0)
            return;

        const auto rate = Read<std::uint32_t>(data + 4);
        const auto stream = Read<std::uint64_t>(data + 8);
        const auto first = Read<std::uint64_t>(data + 16);
        const auto count = Read<std::uint32_t>(data + 24);
        const bool gateOpen = (Read<std::uint32_t>(data + 28) & kGateOpen) != 0;
        if (rate < 8000 || rate > 192000 || stream == 0 || count == 0 || count > kMaxSamples ||
            size != kInputHeaderSize + count * sizeof(float) || first > UINT64_MAX - count)
            return;
        if (stream == streamToken && first < nextFrame)
            return;

        if (rate != sampleRate || stream != streamToken || first != nextFrame) {
            queries.reset();
            attacks.reset(first);
            sets.reset();
            if (fusion) {
                fusion->clear();
                if (rate == 44100 || rate == 48000) cycles.reset(rate);
            }
            competition={};
            if (blind) blind->reset();
            if (second) second->close();
            early.reset();
            entry.reset();
            converter.reset();
            convertedFrames = 0;
            conversionBase = first;
            if (expert) expert->close();
        }
        if (rate != sampleRate)
        {
            detector.Prepare(rate, guitarfx::poly_note_model::Model());
            detector.SetThresholdDb(kThresholdDb);
            detector.SetLowestNote(kLowestMidi);
            slowRoll = slow_roll::Detector(rate);
            sampleRate = rate;
        }
        else if (stream != streamToken || first != nextFrame)
        {
            detector.Reset();
            slowRoll.Reset();
        }
        streamToken = stream;
        nextFrame = first + count;

        std::array<float, kMaxSamples> samples;
        std::memcpy(samples.data(), data + kInputHeaderSize, count * sizeof(float));
        const bool pitchSets = sets.active(rate);
        const bool fused = fusion && pitchSets && fusion->head.valid();
        const bool convert = fused && rate == 48000;
        // Keep the input clock, stock detector and all attack events at their native rate.
        // Only the two trained spectral paths run on the converted samples.
        std::array<float, kMaxSamples> converted;
        const int acousticCount = convert ? converter.push(samples.data(), count, converted.data())
                                          : static_cast<int>(count);
        const float* acoustic = convert ? converted.data() : samples.data();
        if (fused) {
            fusion->head.push(acoustic, acousticCount);
            cycles.push(samples.data(), count);
            if (screenEntries) entry.push(samples.data(), count);
        }
        std::uint32_t offset = 0;
        auto stock = [&](const PolyNoteDetector::Event& event) {
            if (fused && event.type == PolyNoteDetector::Event::Type::Start) fusion->head.attack(event.note);
            if (!gateOpen || event.type != PolyNoteDetector::Event::Type::Start)
                return;

            std::array<char, kReplySize> reply;
            std::memcpy(reply.data(), "PWE1", 4);
            Write(reply.data() + 4, static_cast<std::uint32_t>(event.note));
            Write(reply.data() + 8, stream);
            Write(reply.data() + 16, first + offset + static_cast<std::uint64_t>(event.sampleOffset));
            Write(reply.data() + 24, nextFrame);
            Write(reply.data() + 32, detector.StartProbability(event.note));
            Write(reply.data() + 36, detector.SoundingProbability(event.note));
            sendto(socket, reply.data(), reply.size(), 0, reinterpret_cast<const sockaddr*>(&sender), senderSize);
        };
        const bool scoreQueries = queries.active();
        const bool voiceAttacks = attacks.active(rate);
        experts::LiveStream::Deadline deadline;
        if (!gateOpen || !pitchSets || (rate != 44100 && !convert)) {
            competition={};
            if (blind) blind->reset();
            if (second) second->close();
            early.reset();
            entry.close();
            if (fused) fusion->residual={};
            if (expert) expert->close();
        } else if (convert) {
            // Legacy proposals stay internal. Map blind decisions back to the input clock below.
            expert->push(convertedFrames, acoustic, acousticCount, early.clock.observe([](auto...){}), &fusion->residual, blind ? &deadline : nullptr);
        } else if (expert) {
            expert->push(first, samples.data(), count, early.clock.observe([&](const char* magic, std::uint32_t value,
                         std::uint64_t end, std::uint64_t origin, std::uint64_t mask) {
                std::array<char, 48> reply{};
                std::memcpy(reply.data(), magic, 4);
                Write(reply.data()+4, value);
                Write(reply.data()+8, stream);
                Write(reply.data()+16, end);
                Write(reply.data()+24, nextFrame);
                Write(reply.data()+32, origin);
                Write(reply.data()+40, mask);
                sendto(socket, reply.data(), reply.size(), 0, reinterpret_cast<const sockaddr*>(&sender), senderSize);
            }), fused ? &fusion->residual : nullptr, blind ? &deadline : nullptr);
        }
        if (convert) convertedFrames += acousticCount;
        if (!scoreQueries && !observeSlowRoll && !voiceAttacks && !pitchSets) {
            detector.Process(samples.data(), static_cast<int>(count), stock);
            return;
        }
        std::uint32_t fed = 0;
        for (; offset < count; ++offset) {
            if (scoreQueries) queries.push(samples[offset]);
            auto frame = detector.FrameCount();
            detector.Process(samples.data()+offset, 1, stock);
            // Match the training grid even when native packets are split differently.
            if (fused && (first+offset+1)%128 == 0) fusion->head.observe(detector);
            if (frame == detector.FrameCount()) continue;
            if (scoreQueries) queries.finish_frame(detector);
            if (observeSlowRoll || voiceAttacks || pitchSets) {
                VoiceAttacks::Posterior posterior;
                for (int pitch = 0; pitch < VOICE_INNOVATION_PITCHES; ++pitch) {
                    const int midi = VOICE_INNOVATION_FIRST_MIDI + pitch;
                    posterior[2 * pitch] = detector.StartProbability(midi);
                    posterior[2 * pitch + 1] = detector.SoundingProbability(midi);
                }
                const auto end = first + offset + 1;
                if (observeSlowRoll) SendSlowRoll(end, posterior, gateOpen, socket, sender, senderSize);
                if (pitchSets) sets.observe(static_cast<double>(end) / rate, posterior, gateOpen, [&](const joint_pitch::Candidate& choice) {
                    std::array<char, 48> reply{};
                    std::memcpy(reply.data(), "PWB1", 4);
                    Write(reply.data()+4, static_cast<std::uint32_t>(std::popcount(choice.mask)));
                    Write(reply.data()+8, stream);
                    Write(reply.data()+16, end);
                    Write(reply.data()+24, nextFrame);
                    Write(reply.data()+32, static_cast<std::uint64_t>(std::llround(choice.origin*rate)));
                    Write(reply.data()+40, choice.mask);
                    sendto(socket, reply.data(), reply.size(), 0, reinterpret_cast<const sockaddr*>(&sender), senderSize);
                });
                if (voiceAttacks) {
                    attacks.feed(samples.data() + fed, offset + 1 - fed);
                    fed = offset + 1;
                    attacks.observe(posterior, end, gateOpen, [&](int midi, uint64_t origin, float score, float sounding) {
                        std::array<char, kVoiceReplySize> reply;
                        std::memcpy(reply.data(), "PWF1", 4);
                        Write(reply.data() + 4, static_cast<std::uint32_t>(midi));
                        Write(reply.data() + 8, stream);
                        Write(reply.data() + 16, end - 1);
                        Write(reply.data() + 24, nextFrame);
                        Write(reply.data() + 32, score);
                        Write(reply.data() + 36, sounding);
                        Write(reply.data() + 40, origin);
                        sendto(socket, reply.data(), reply.size(), 0, reinterpret_cast<const sockaddr*>(&sender), senderSize);
                    });
                }
            }
        }
        // Native packets end exactly at each 512-frame frontier. Include
        // empty sets so a quiet frame cannot inherit an earlier chord.
        // Advance the acoustic context through silence but never emit a closed-gate hit.
        std::uint64_t fusedMask=0, corroborated=0;
        if (fused && nextFrame % 512 == 0) {
            experts::Current::Estimate snapshot;
            experts::FusedPresence::Row confidence{};
            fusedMask=fusion->finish(detector,expert->currentSet(),&snapshot,refineVoices?&confidence:nullptr);
            if (gateOpen && refineVoices) fusedMask=competition.refine(fusedMask,confidence);
            corroborated=cycles.finish(fusedMask,snapshot.present,snapshot.picked);
            if (blind && gateOpen) blind->observe(nextFrame,snapshot.present,snapshot.picked);
            if (second && gateOpen) second->observe(nextFrame,snapshot.present,snapshot.picked);
            if (blind && gateOpen && (anticipate || screenEntries)) {
                auto claim=early.finish(nextFrame,rate,conversionBase,fusedMask,snapshot,confidence,*fusion);
                if (screenEntries)
                    fusedMask=entry.finish(early,nextFrame,rate,conversionBase,fusedMask,fusion->head.completed(0).spectral);
                if (anticipate && claim.mask) {
                    std::array<char,48> reply{};
                    std::memcpy(reply.data(),"PWU1",4);
                    Write(reply.data()+4,std::uint32_t{1});
                    Write(reply.data()+8,stream);
                    Write(reply.data()+16,nextFrame);
                    Write(reply.data()+24,nextFrame);
                    Write(reply.data()+32,claim.start);
                    Write(reply.data()+40,claim.mask);
                    sendto(socket,reply.data(),reply.size(),0,reinterpret_cast<const sockaddr*>(&sender),senderSize);
                }
            }
        }
        // Only a blind deadline can consume this packet's second-grid result.
        // Otherwise send the entire reply sequence first, including queries.
        auto advanceSecond = [&] {
            if (second && gateOpen && fused && (rate==44100 || convert))
                second->push(convert ? convertedFrames-acousticCount : first,acoustic,acousticCount,conversionBase,rate);
        };
        if (blind && deadline.end) {
            advanceSecond();
            // Output i of Convert48 is available at input floor(i*160/147).
            auto nativeFrame=[&](std::uint64_t edge) {
                return convert ? conversionBase+(edge-1)*160/147+1 : edge;
            };
            const auto origin=nativeFrame(deadline.origin), end=nativeFrame(deadline.end);
            auto mask=blind->classify(fusion->residual.scores,origin,end,deadline.age,rate);
            if (refineVoices) {
                const auto proposal=competition.pair(fusion->residual.scores,origin,deadline.age,mask);
                if (!mask && proposal && blind->claimPair(proposal,origin,rate))
                    mask=proposal;
            }

            if (second)
                mask=second->resolve(*blind,fusion->residual.scores,origin,deadline.age,rate,mask);
            if (anticipate) mask=early.remainder(origin,mask);
            if (mask) {
                std::array<char,48> reply{};
                std::memcpy(reply.data(),"PWD2",4);
                Write(reply.data()+4,static_cast<std::uint32_t>(std::popcount(mask)));
                Write(reply.data()+8,stream);
                Write(reply.data()+16,end);
                Write(reply.data()+24,nextFrame);
                Write(reply.data()+32,origin);
                Write(reply.data()+40,mask);
                sendto(socket,reply.data(),reply.size(),0,reinterpret_cast<const sockaddr*>(&sender),senderSize);
            }
        }
        if (pitchSets && gateOpen && nextFrame % 512 == 0) {
            std::uint64_t mask = expert ? expert->currentSet() : 0;
            for (int midi = kLowestMidi; midi <= PolyNoteDetector::kHighestNote; ++midi)
                if (detector.IsSounding(midi)) mask |= UINT64_C(1) << (midi - PolyNoteDetector::kLowestNote);
            std::array<char, 48> reply{};
            std::memcpy(reply.data(), "PWP2", 4);
            if (fused) {
                Write(reply.data()+4, std::uint32_t{1});
                Write(reply.data()+24, corroborated);
                mask=fusedMask;
            }
            Write(reply.data()+8, stream);
            Write(reply.data()+16, nextFrame);
            Write(reply.data()+40, mask);
            sendto(socket, reply.data(), reply.size(), 0, reinterpret_cast<const sockaddr*>(&sender), senderSize);
        }
        if (voiceAttacks && fed < count) attacks.feed(samples.data() + fed, count - fed);
        if (scoreQueries) {
            queries.evaluate(stream, first, nextFrame, gateOpen, [&](const auto& reply) {
                sendto(socket, reply.data(), reply.size(), 0, reinterpret_cast<const sockaddr*>(&sender), senderSize);
            });
        }
        if (!deadline.end) advanceSecond();
    }

private:
    void SendSlowRoll(std::uint64_t frame, const VoiceAttacks::Posterior& probabilities, bool gateOpen, SocketHandle socket,
                      const sockaddr_in& sender, SocketLength senderSize)
    {
        slow_roll::Evidence evidence;
        if (!slowRoll.Observe(frame, probabilities, gateOpen, evidence)) return;
        std::array<char, 32 + 12 * slow_roll::maxVoices> reply;
        std::memcpy(reply.data(), "PWR1", 4);
        Write(reply.data() + 4, static_cast<std::uint32_t>(evidence.count));
        Write(reply.data() + 8, streamToken);
        Write(reply.data() + 16, evidence.observedFrame);
        Write(reply.data() + 24, nextFrame);
        for (std::size_t index = 0; index < evidence.count; ++index) {
            char* voice = reply.data() + 32 + 12 * index;
            Write(voice, static_cast<std::uint32_t>(evidence.voices[index].midi));
            Write(voice + 4, evidence.voices[index].observedFrame);
        }
        sendto(socket, reply.data(), static_cast<int>(32 + 12 * evidence.count), 0,
               reinterpret_cast<const sockaddr*>(&sender), senderSize);
    }

    std::unique_ptr<experts::LiveStream> expert;
    std::unique_ptr<experts::FusedPresence> fusion;
    std::unique_ptr<experts::BlindSets> blind;
    experts::anticipation::Early early;
    experts::admission::StringEntry entry;
    const bool enableAdmissions = true;
    const bool anticipate = enableAdmissions;
    const bool screenEntries = enableAdmissions;
    std::unique_ptr<experts::SecondView> second =
        blind && enableAdmissions ?
        std::make_unique<experts::SecondView>() : nullptr;
    std::uint64_t conversionBase=0;
    experts::Convert48 converter;
    cycle::Stream cycles;
    experts::VoiceCompetition competition;
    const bool refineVoices = true;
    std::uint64_t convertedFrames = 0;
    GroupQueries queries;
    VoiceAttacks attacks;
    joint_pitch::Detector sets;
    PolyNoteDetector detector;
    slow_roll::Detector slowRoll{0};
    const bool observeSlowRoll;
    std::uint64_t streamToken = 0;
    std::uint64_t nextFrame = 0;
    std::uint32_t sampleRate = 0;
};
} // namespace

int main(int argc, char** argv)
{
    bool enableExperts = false, enableFusion = false, enableBlind = false;
    bool observeSlowRoll = false, observeVoiceAttacks = false, observeSets = false, recoverSets = true;
    while (argc >= 4) {
        const std::string_view flag(argv[argc - 1]);
        if (flag == "--slow-roll" && !observeSlowRoll) observeSlowRoll = true;
        else if (flag == "--voice-attacks" && !observeVoiceAttacks) observeVoiceAttacks = true;
        else if (flag == "--joint-pitch-sets" && !observeSets) observeSets = true;
        else if (flag == "--stream-experts" && !enableExperts) enableExperts = true;
        else if (flag == "--blind-sets" && !enableBlind) enableBlind = true;
        else if (flag == "--current-fusion" && !enableFusion) enableFusion = true;
        else if (flag == "--joint-fast-only" && recoverSets) recoverSets = false;
        else break;
        --argc;
    }
    if ((argc != 3 && argc != 5) || std::string_view(argv[1]) != "--port" ||
        (argc == 5 && std::string_view(argv[3]) != "--parent-pid"))
    {
        std::fputs("Usage: gg-polyphonic-witness --port PORT [--parent-pid PID] [--slow-roll] [--voice-attacks] [--joint-pitch-sets] [--joint-fast-only] [--stream-experts] [--current-fusion] [--blind-sets]\n", stderr);
        return 2;
    }
    const std::string_view portArg(argv[2]);
    const char* end = portArg.data() + portArg.size();
    unsigned int port = 0;
    const auto parsed = std::from_chars(portArg.data(), end, port);
    if (parsed.ec != std::errc{} || parsed.ptr != end || port == 0 || port > UINT16_MAX)
    {
        std::fputs("PORT must be an integer in 1..65535\n", stderr);
        return 2;
    }

    unsigned int parentId = 0;
    if (argc == 5)
    {
        const std::string_view pidArg(argv[4]);
        end = pidArg.data() + pidArg.size();
        const auto pid = std::from_chars(pidArg.data(), end, parentId);
        if (pid.ec != std::errc{} || pid.ptr != end || parentId == 0)
        {
            std::fputs("PID must be a positive integer\n", stderr);
            return 2;
        }
    }
    const ParentProcess parent(parentId);
    if (parentId != 0 && !parent.Alive())
        return 0;

    LocalSocket socket;
    if (!socket.Open(static_cast<std::uint16_t>(port)))
        return 1;
    if (parentId != 0 && !socket.SetReceiveTimeout())
    {
        std::fprintf(stderr, "Could not set the UDP receive timeout (%d)\n", SocketError());
        return 1;
    }
    std::fprintf(stderr, "Listening on 127.0.0.1:%u\n", port);
    std::fflush(stderr);

    Witness witness(std::filesystem::path(argv[0]).parent_path(), observeSlowRoll, observeVoiceAttacks,
                    observeSets, recoverSets, enableExperts, enableFusion, enableBlind);
    // One extra byte makes a truncated oversized datagram fail the wire-length check.
    std::array<char, kInputHeaderSize + kMaxSamples * sizeof(float) + 1> bytes;
    for (;;)
    {
        sockaddr_in sender{};
        SocketLength senderSize = sizeof(sender);
        const auto received = recvfrom(socket.handle, bytes.data(), bytes.size(), 0,
                                       reinterpret_cast<sockaddr*>(&sender), &senderSize);
        if (received < 0)
        {
            const auto error = SocketError();
            if (RetryReceive(error))
                continue;
            if (parentId != 0 && ReceiveTimedOut(error))
            {
                if (!parent.Alive())
                    return 0;
                continue;
            }
            std::fprintf(stderr, "Could not receive a UDP datagram (%d)\n", error);
            return 1;
        }
        if (sender.sin_family == AF_INET && sender.sin_addr.s_addr == htonl(INADDR_LOOPBACK))
            witness.Receive(bytes.data(), static_cast<std::size_t>(received), socket.handle, sender, senderSize);
    }
}
