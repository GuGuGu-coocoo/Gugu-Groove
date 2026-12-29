#pragma once
// The cache writer publishes immutable PCM16 stems by rename. Keep the opened
// generation alive while a playback is fading out, even after changing songs.
#include <algorithm>
#include <cstdint>
#include <string>
#ifdef _WIN32
#ifndef _WIN32_WINNT
#define _WIN32_WINNT 0x0602
#endif
#define NOMINMAX
#include <windows.h>
#else
#include <fcntl.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>
#endif

class MappedStem {
    static constexpr int64_t header = 44;
    static constexpr int stride = 4;
    void *view = nullptr;
    int64_t bytes = 0;
public:
    static constexpr int rate = 48000;
    MappedStem(const MappedStem &) = delete;
    MappedStem &operator=(const MappedStem &) = delete;

    explicit MappedStem(const std::string &path) {
#ifdef _WIN32
        int count = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, path.c_str(), -1, nullptr, 0);
        if (!count) return;
        std::wstring wide(count, L'\0');
        MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, path.c_str(), -1, wide.data(), count);
        HANDLE file = CreateFileW(wide.c_str(), GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_DELETE,
                                  nullptr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
        if (file == INVALID_HANDLE_VALUE) return;
        LARGE_INTEGER size;
        if (GetFileSizeEx(file, &size) && size.QuadPart > header) {
            bytes = size.QuadPart;
            HANDLE mapping = CreateFileMappingW(file, nullptr, PAGE_READONLY, 0, 0, nullptr);
            if (mapping) {
                view = MapViewOfFile(mapping, FILE_MAP_READ, 0, 0, 0);
                CloseHandle(mapping);
            }
        }
        CloseHandle(file);
#else
        int file = open(path.c_str(), O_RDONLY);
        if (file < 0) return;
        struct stat info;
        if (fstat(file, &info) == 0 && info.st_size > header) {
            bytes = info.st_size;
            view = mmap(nullptr, bytes, PROT_READ, MAP_PRIVATE, file, 0);
            if (view == MAP_FAILED) view = nullptr;
        }
        close(file);
#endif
    }

    ~MappedStem() {
        if (!view) return;
#ifdef _WIN32
        UnmapViewOfFile(view);
#else
        munmap(view, bytes);
#endif
    }

    int64_t frames() const { return view ? (bytes - header) / stride : 0; }
    const int16_t *samples(int64_t index) const {
        return reinterpret_cast<const int16_t *>(static_cast<const char *>(view) + header + index * stride);
    }

    // Only called on the transport thread, never by the mixer. Ask the OS
    // for the next window of the selected passage, not the entire score.
    void prefetch(int64_t index) const {
        if (index < 0 || index >= frames()) return;
        auto offset = header + index * stride;
        auto end = std::min(bytes, offset + rate * stride * 4);
#ifdef _WIN32
        WIN32_MEMORY_RANGE_ENTRY chunk{static_cast<char *>(view) + offset, SIZE_T(end - offset)};
        PrefetchVirtualMemory(GetCurrentProcess(), 1, &chunk, 0);
#else
        static const long page = sysconf(_SC_PAGESIZE);
        offset -= offset % page;
        madvise(static_cast<char *>(view) + offset, end - offset, MADV_WILLNEED);
#endif
    }
};
