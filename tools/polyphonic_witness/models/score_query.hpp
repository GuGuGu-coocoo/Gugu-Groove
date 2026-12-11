// SPDX-License-Identifier: AGPL-3.0-only
#pragma once
#include <algorithm>
#include <array>
#include <bit>
#include <cmath>
#include <complex>
#include <cstdint>
#include <cstring>
#include <fstream>
#include <filesystem>
#include <limits>
#include <numbers>
#include <span>
#include <stdexcept>
#include <vector>
#include <utility>

namespace small_group {
constexpr int rate = 44100, pitch_count = 54, width = 114;
using Feature = std::array<float, width>;

class Model {
    struct Node {
        double split_or_value;
        std::uint16_t left, right;
        std::uint8_t feature;
    };
    std::vector<Node> nodes;
    std::vector<std::size_t> roots;
    double bias{};
    template <class T> static T read(std::istream &in) {
        T v{};
        if (!in.read(reinterpret_cast<char *>(&v), sizeof(v)))
            throw std::runtime_error("truncated model");
        return v;
    }

  public:
    double single_threshold{}, dyad_threshold{};
    explicit Model(const std::filesystem::path &path) {
        static_assert(std::endian::native == std::endian::little);
        std::ifstream in(path, std::ios::binary);
        if (!in)
            throw std::runtime_error("cannot open score-query model");
        if (read<std::uint32_t>(in) != 0x51534747 || read<std::uint16_t>(in) != 1 ||
            read<std::uint16_t>(in) != width)
            throw std::runtime_error("unsupported model header");
        const auto trees = read<std::uint32_t>(in), bytes = read<std::uint32_t>(in);
        bias = read<double>(in);
        single_threshold = read<double>(in);
        dyad_threshold = read<double>(in);
        const auto expected_crc = read<std::uint32_t>(in);
        if (trees != 135 || bytes < trees * 15 || bytes > 1024 * 1024 || !std::isfinite(bias) ||
            !(single_threshold > 0 && single_threshold < 1 && dyad_threshold > 0 && dyad_threshold < 1))
            throw std::runtime_error("invalid model metadata");
        const auto start = in.tellg();
        std::uint32_t crc = ~0U;
        for (std::uint32_t k = 0; k < bytes; ++k) {
            crc ^= read<std::uint8_t>(in);
            for (int i = 0; i < 8; ++i)
                crc = (crc >> 1) ^ ((0U - (crc & 1U)) & 0xedb88320U);
        }
        if (~crc != expected_crc || in.peek() != EOF)
            throw std::runtime_error("model size/checksum mismatch");
        in.clear();
        in.seekg(start);
        nodes.reserve((bytes - 2 * trees) / 13);
        roots.reserve(trees);
        for (std::uint32_t tr = 0; tr < trees; ++tr) {
            roots.push_back(nodes.size());
            const int count = read<std::uint16_t>(in);
            if (count < 1 || count > 37)
                throw std::runtime_error("unsupported tree shape");
            for (int i = 0; i < count; ++i) {
                Node n{};
                n.feature = read<std::uint8_t>(in);
                n.left = read<std::uint16_t>(in);
                n.right = read<std::uint16_t>(in);
                n.split_or_value = read<double>(in);
                if (!std::isfinite(n.split_or_value) ||
                    (n.feature != 255 && (n.feature >= width || n.left <= i || n.right <= i ||
                                          n.left >= count || n.right >= count)))
                    throw std::runtime_error("invalid model node");
                nodes.push_back(n);
            }
        }
        if (in.peek() != EOF)
            throw std::runtime_error("inconsistent tree payload");
    }
    double probability(const Feature &x) const {
        double score = bias;
        for (const auto root : roots) {
            const Node *node = &nodes[root];
            while (node->feature != 255)
                node = &nodes[root + (x[node->feature] <= node->split_or_value ? node->left : node->right)];
            score += node->split_or_value;
        }
        return 1.0 / (1.0 + std::exp(-score));
    }
    std::size_t table_bytes() const {
        return nodes.capacity() * sizeof(Node) + roots.capacity() * sizeof(std::size_t);
    }
};

// Reproduce the archived float16 feature boundary, ties to even, without requiring a half type.
inline float half_precision(float x) {
    const auto bits = std::bit_cast<std::uint32_t>(x);
    const auto mag = bits & 0x7fffffff;
    if (mag < 0x38800000)
        return std::ldexp(std::nearbyint(std::ldexp(x, 24)), -24);
    const auto rounded = (mag + 0xfff + ((mag >> 13) & 1)) & ~0x1fffU;
    return std::bit_cast<float>((bits & 0x80000000U) | rounded);
}

using Channels = std::array<float, 14>;
using Pitches = std::array<Channels, pitch_count>;
struct Frame {
    std::int64_t sample{};
    Pitches pitch{};
};
struct Evidence {
    Feature x{};
    std::int64_t frontier{}, source[2]{};
    float rise[2]{};
};

class Features {
    static constexpr int nfft = 4096, ring_count = 64;
    using Complex = std::complex<double>;
    std::array<float, 2048> pcm{};
    std::array<double, 1024> win_short{};
    std::array<double, 2048> win_long{};
    std::array<int, nfft> reverse{};
    std::array<Complex, nfft / 2> twiddle{};
    std::array<Complex, nfft> scratch{};
    std::array<std::array<float, nfft / 2 + 1>, 2> magnitude{};
    std::array<std::array<std::array<int, 3>, 6>, pitch_count> bins{};
    std::array<Frame, ring_count> frames{};
    std::int64_t total{}, frame_count{};
    const Frame &frame(std::int64_t i) const { return frames[i % ring_count]; }

    // Pack two real Hann windows into one complex FFT. They end on exactly the same PCM sample.
    void spectra() {
        for (int i = 0; i < nfft; ++i) {
            double a = i < 1024 ? pcm[(total + 2048 - 1024 + i) % 2048] * win_short[i] : 0;
            double b = i < 2048 ? pcm[(total + i) % 2048] * win_long[i] : 0;
            scratch[reverse[i]] = {a, b};
        }
        for (int length = 2; length <= nfft; length *= 2) {
            const int half = length / 2, step = nfft / length;
            for (int base = 0; base < nfft; base += length)
                for (int j = 0; j < half; ++j) {
                    auto a = scratch[base + j], b = scratch[base + j + half] * twiddle[j * step];
                    scratch[base + j] = a + b;
                    scratch[base + j + half] = a - b;
                }
        }
        for (int i = 0; i <= nfft / 2; ++i) {
            auto a = scratch[i], b = std::conj(scratch[(nfft - i) % nfft]);
            auto mag = [](Complex z) { return static_cast<float>(.5 * std::sqrt(std::norm(z))); };
            magnitude[0][i] = mag(a + b);
            magnitude[1][i] = mag(a - b);
        }
    }

  public:
    Features() {
        auto hann = [](auto &w) {
            for (std::size_t i = 0; i < w.size(); ++i)
                w[i] = .5 - .5 * std::cos(2 * std::numbers::pi * i / (w.size() - 1));
        };
        hann(win_short);
        hann(win_long);
        for (int i = 1; i < nfft; ++i)
            reverse[i] = (reverse[i / 2] >> 1) | ((i & 1) * (nfft / 2));
        for (int i = 0; i < nfft / 2; ++i)
            twiddle[i] = std::polar(1.0, -2 * std::numbers::pi * i / nfft);
        for (int p = 0; p < pitch_count; ++p)
            for (int k = 0; k < 6; ++k) {
                double center = 440 * std::exp2((p + 35 - 69) / 12.) * (k + 1) * nfft / rate;
                double delta = std::exp2(.7 / 12);
                bins[p][k] = {int(std::nearbyint(center)), int(std::nearbyint(center / delta)),
                              int(std::nearbyint(center * delta))};
            }
    }
    // Keep the lookup tables and FFT plan when the capture epoch changes.
    void reset(std::int64_t first_sample = 0) {
        pcm.fill(0);
        total = first_sample;
        frame_count = 0;
    }
    void push(float value) {
        pcm[total % 2048] = std::isfinite(value) ? value : 0.f;
        ++total;
    }
    template <class Detector> const Frame &finish_frame(const Detector &detector) {
        spectra();
        auto &out = frames[frame_count++ % ring_count];
        out.sample = total;
        for (int p = 0; p < pitch_count; ++p) {
            out.pitch[p][0] = half_precision(detector.StartProbability(35 + p));
            out.pitch[p][1] = half_precision(detector.SoundingProbability(35 + p));
        }
        for (int w = 0; w < 2; ++w) {
            const auto &sp = magnitude[w];
            const float scale = std::max(.02f, *std::max_element(sp.begin(), sp.end()));
            for (int p = 0; p < pitch_count; ++p) {
                auto *v = out.pitch[p].data() + 2 + 6 * w;
                float norm_sum = 0, harm_sum = 0;
                for (int h = 0; h < 6; ++h) {
                    auto idx = bins[p][h];
                    float harm = sp[idx[0]];
                    float norm = std::log1p(32.f * harm / scale);
                    norm_sum += norm;
                    harm_sum += harm;
                    if (h == 0 || h == 2) {
                        float bg = .5f * (sp[idx[1]] + sp[idx[2]]);
                        v[h / 2] = half_precision(norm);
                        v[3 + h / 2] =
                            half_precision(std::clamp(std::log((.015f + harm) / (.015f + bg)), -4.f, 4.f));
                    }
                }
                v[2] = half_precision(norm_sum / 6);
                v[5] = half_precision(std::log1p(harm_sum / 6));
            }
        }
        return out;
    }
    // 'at' is score-clock request time. The host may dispatch later; never borrow a later frame.
    bool query(double prev, double due, double at, std::span<const int> midi, Evidence &out) const {
        const double border = std::max(due - .055, prev < 0 ? due - .055 : (due + prev) * .5);
        const auto oldest = std::max<std::int64_t>(0, frame_count - ring_count);
        auto lookup = [&](double time) {
            auto i = frame_count;
            while (i > oldest && double(frame(i - 1).sample) / rate > time)
                --i;
            return i - 1;
        };
        const auto k = lookup(at);
        if (k < 0 || (oldest > 0 && double(frame(oldest).sample) / rate > border - .095))
            return false;
        const auto start = std::max(oldest, std::min(k, lookup(border)) + 1);
        if (start > k)
            return false;
        const auto p0 = std::max(oldest, std::min(k, lookup(border - .095)));
        const auto p1 = std::max(p0 + 1, start);
        std::array<std::array<float, 36>, pitch_count> z{};
        std::array<std::array<float, 5>, pitch_count> strength{};
        for (int p = 0; p < pitch_count; ++p) {
            Channels a = frame(start).pitch[p], old = frame(p0).pitch[p], avg{}, prior{};
            for (auto i = p0; i < p1; ++i)
                for (int j = 0; j < 14; ++j) {
                    float v = frame(i).pitch[p][j];
                    old[j] = std::max(old[j], v);
                    prior[j] += v;
                }
            for (auto i = start; i <= k; ++i)
                for (int j = 0; j < 14; ++j) {
                    float v = frame(i).pitch[p][j];
                    a[j] = std::max(a[j], v);
                    avg[j] += v;
                }
            for (int j = 0; j < 14; ++j) {
                prior[j] /= float(p1 - p0);
                avg[j] /= float(k - start + 1);
            }
            const auto &last = frame(k).pitch[p];
            auto &v = z[p];
            int pos = 0;
            for (auto *row : {&last, &std::as_const(a), &std::as_const(avg), &std::as_const(old)})
                for (int j : {0, 1})
                    v[pos++] = (*row)[j];
            for (int j : {0, 1})
                v[pos++] = a[j] - prior[j];
            for (int j : {2, 3, 4, 5, 8, 9, 10, 11, 13})
                v[pos++] = a[j];
            for (int j : {2, 3, 4, 8, 9, 10})
                v[pos++] = avg[j];
            for (int j : {2, 3, 4, 8, 9, 10, 13})
                v[pos++] = a[j] - prior[j];
            for (int j : {2, 4, 8, 10})
                v[pos++] = last[j] - old[j];
            strength[p] = {a[0], a[1] - old[1], a[2] - old[2], a[8] - old[8], a[4] - prior[4]};
        }
        const int count = int(midi.size()), lo = midi.front() - 35, hi = midi.back() - 35;
        auto &x = out.x;
        int pos = 0;
        for (int j = 0; j < 36; ++j)
            x[pos++] = std::min(z[lo][j], z[hi][j]);
        for (int j = 0; j < 36; ++j)
            x[pos++] = std::max(z[lo][j], z[hi][j]);
        std::array<float, 5> rival{}, second{};
        rival.fill(-std::numeric_limits<float>::infinity());
        second = rival;
        for (int p = 0; p < pitch_count; ++p)
            if (p != lo && p != hi)
                for (int j = 0; j < 5; ++j) {
                    float val = strength[p][j];
                    if (val >= rival[j]) {
                        second[j] = rival[j];
                        rival[j] = val;
                    } else
                        second[j] = std::max(second[j], val);
                }
        for (int j = 0; j < 5; ++j)
            x[pos++] = std::min(strength[lo][j], strength[hi][j]) - rival[j];
        for (float val : rival)
            x[pos++] = val;
        for (float val : second)
            x[pos++] = val;
        for (int delta : {-19, -12, -7, -1, 1, 7, 12, 19})
            for (int j = 0; j < 3; ++j) {
                float best = 20;
                for (int m : midi) {
                    int p = m - 35, neighbor = p + delta;
                    if (neighbor >= 0 && neighbor < pitch_count)
                        best = std::min(best, strength[p][j] - strength[neighbor][j]);
                }
                x[pos++] = best;
            }
        x[pos++] = float(count);
        x[pos++] = float(hi - lo);
        x[pos++] = float(lo / 54.);
        out.frontier = frame(k).sample;
        // As in numpy.searchsorted(...,side='left'), include a frame exactly on the border.
        auto first = start;
        if (first > oldest && double(frame(first - 1).sample) / rate == border)
            --first;
        first = std::max<std::int64_t>(1, first);
        for (int n = 0; n < count; ++n) {
            int p = midi[n] - 35;
            float best = -1;
            out.source[n] = 0;
            for (auto i = first; i <= k; ++i) {
                auto &v = frame(i).pitch[p];
                auto &old = frame(std::max<std::int64_t>(0, i - 3)).pitch[p];
                auto rise = [&](int j) { return std::max(0.f, v[j] - old[j]); };
                float value = 2.f * rise(0) + .32f * rise(8) + .65f * rise(4);
                if (value > best) {
                    best = value;
                    out.source[n] = frame(i).sample;
                }
            }
            out.rise[n] = std::max(0.f, best);
        }
        return true;
    }
};
} // namespace small_group
