/* Offline MIDI -> SoundFont PCM renderer. TinySoundFont is MIT; TinyMidiLoader zlib.
 * No input device is opened. See tools/vendor/tiny_soundfont/SOURCE.md. */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <math.h>
#include <string.h>
#ifdef _WIN32
#include <windows.h>
#include <shellapi.h>
#include <wchar.h>
#ifdef _MSC_VER
#pragma comment(lib, "shell32.lib")
#endif
typedef wchar_t argument_char;
#define ARG(text) L##text
#define open_path _wfopen
#define compare_arg wcscmp
#define parse_ulong wcstoul
#define parse_double wcstod
#else
typedef char argument_char;
#define ARG(text) text
#define open_path fopen
#define compare_arg strcmp
#define parse_ulong strtoul
#define parse_double strtod
#endif
#define TSF_NO_STDIO
#define TSF_IMPLEMENTATION
#include "vendor/tiny_soundfont/tsf.h"
#define TML_NO_STDIO
#define TML_IMPLEMENTATION
#include "vendor/tiny_soundfont/tml.h"

#define RATE 48000
#define BLOCK 256
/* Keep synthesis chunks on their established event/effect boundaries. Larger
 * I/O batches apply only to already rendered samples and file buffering. */
#define IO_BLOCK 4096
#define IO_BUFFER (256 * 1024)

static int read_bytes(void *file, void *destination, unsigned int count) {
    return (int)fread(destination, 1, count, file);
}

static int skip_bytes(void *file, unsigned int count) {
    return fseek(file, count, SEEK_CUR) == 0;
}

static tsf *load_soundfont(const argument_char *path) {
    FILE *file = open_path(path, ARG("rb"));
    if (!file) return NULL;
    struct tsf_stream stream = {file, read_bytes, skip_bytes};
    tsf *font = tsf_load(&stream);
    fclose(file);
    return font;
}

static tml_message *load_midi(const argument_char *path) {
    FILE *file = open_path(path, ARG("rb"));
    if (!file) return NULL;
    struct tml_stream stream = {file, read_bytes};
    tml_message *messages = tml_load(&stream);
    fclose(file);
    return messages;
}

static void u16(FILE *file, uint16_t value) {
    fputc(value & 255, file); fputc((value >> 8) & 255, file);
}
static void u32(FILE *file, uint32_t value) {
    u16(file, (uint16_t)value); u16(file, (uint16_t)(value >> 16));
}
static void wave_header(FILE *file, uint32_t frames) {
    fwrite("RIFF", 1, 4, file); u32(file, 36 + frames * 4);
    fwrite("WAVEfmt ", 1, 8, file); u32(file, 16); u16(file, 1);
    u16(file, 2); u32(file, RATE); u32(file, RATE * 4); u16(file, 4); u16(file, 16);
    fwrite("data", 1, 4, file); u32(file, frames * 4);
}
static void apply_message(tsf *font, const tml_message *message) {
    int channel = message->channel;
    switch (message->type) {
        case TML_PROGRAM_CHANGE: {
            int program = (unsigned char)message->program;
            /* Use clean electric guitar for synthesized acoustic guitar parts,
             * including later program changes. Source MIDI stays unchanged. */
            if (channel != 9 && (program == 24 || program == 25)) program = 27;
            tsf_channel_set_presetnumber(font, channel, program, channel == 9);
            break;
        }
        case TML_NOTE_ON:
            if (message->velocity) tsf_channel_note_on(font, channel, message->key, message->velocity / 127.0f);
            else tsf_channel_note_off(font, channel, message->key);
            break;
        case TML_NOTE_OFF: tsf_channel_note_off(font, channel, message->key); break;
        case TML_PITCH_BEND: tsf_channel_set_pitchwheel(font, channel, message->pitch_bend); break;
        case TML_CONTROL_CHANGE:
            tsf_channel_midi_control(font, channel, (unsigned char)message->control, (unsigned char)message->control_value);
            if ((unsigned char)message->control == 121) {
                /* TinySoundFont leaves these latched after Reset All Controllers. */
                tsf_channel_set_pitchwheel(font, channel, 8192);
                tsf_channel_set_sustain(font, channel, 0);
            }
            break;
    }
}
/* 100 ms windows report active RMS for diagnostics. They never set a track's
 * gain: written quiet/loud relationships are retained during preparation. */
typedef struct {
    float peak;
    uint64_t samples;
    uint64_t first_audible;
    uint64_t first_nonzero;
    double window_energy;
    unsigned int window_samples;
    double *energies;
    unsigned int count;
    int invalid;
} audio_stats;
static int stats_init(audio_stats *stats) {
    memset(stats, 0, sizeof(*stats));
    stats->first_audible = UINT64_MAX;
    stats->first_nonzero = UINT64_MAX;
    stats->energies = (double *)calloc(72001, sizeof(double));
    return stats->energies != NULL;
}
static void stats_add(audio_stats *stats, const float *samples, uint32_t count) {
    for (uint32_t index = 0; index < count; ++index) {
        float value = samples[index];
        if (!isfinite(value)) { stats->invalid = 1; continue; }
        uint64_t position = stats->samples++;
        if (value != 0 && stats->first_nonzero == UINT64_MAX) stats->first_nonzero = position;
        if (fabsf(value) >= 0.0001f && stats->first_audible == UINT64_MAX) stats->first_audible = position;
        if (fabsf(value) > stats->peak) stats->peak = fabsf(value);
        stats->window_energy += (double)value * value;
        if (++stats->window_samples == RATE / 5) { /* stereo, 100 ms */
            if (stats->count < 72001) stats->energies[stats->count++] = stats->window_energy / stats->window_samples;
            stats->window_energy = 0;
            stats->window_samples = 0;
        }
    }
}
static void stats_report(audio_stats *stats, uint32_t frames) {
    if (stats->window_samples && stats->count < 72001)
        stats->energies[stats->count++] = stats->window_energy / stats->window_samples;
    double sum = 0;
    unsigned int included = 0;
    for (unsigned int index = 0; index < stats->count; ++index) {
        if (stats->energies[index] >= 0.0000001) { sum += stats->energies[index]; ++included; }
    }
    /* Absolute -70 dBFS and relative -10 dB energy gates. This is an active
     * RMS estimate, not a claim of EBU R128 / perceptual LUFS compliance. */
    double gate = fmax(0.0000001, included ? sum / included * 0.1 : 0);
    sum = 0; included = 0;
    for (unsigned int index = 0; index < stats->count; ++index) {
        if (stats->energies[index] >= gate) { sum += stats->energies[index]; ++included; }
    }
    uint64_t first = stats->first_audible != UINT64_MAX ? stats->first_audible : stats->first_nonzero;
    printf("{\"frames\":%u,\"sample_rate\":%d,\"peak\":%.9g,\"active_rms\":%.9g,\"active_windows\":%u,\"first_audible_seconds\":%.9g}\n",
        frames, RATE, stats->peak, included ? sqrt(sum / included) : 0, included,
        first == UINT64_MAX ? 0 : (double)(first / 2) / RATE);
}
static int analyze_float(const argument_char *source) {
    FILE *file = open_path(source, ARG("rb"));
    if (!file) return 3;
    setvbuf(file, NULL, _IOFBF, IO_BUFFER);
    audio_stats stats;
    if (!stats_init(&stats)) { fclose(file); return 4; }
    float samples[IO_BLOCK * 2];
    size_t count;
    uint64_t total = 0;
    while ((count = fread(samples, sizeof(float), IO_BLOCK * 2, file))) {
        total += count;
        if (total > (uint64_t)RATE * 7200 * 2 || count % 2) { stats.invalid = 1; break; }
        stats_add(&stats, samples, (uint32_t)count);
    }
    int failed = ferror(file) || stats.invalid || total == 0;
    fclose(file);
    if (!failed) stats_report(&stats, (uint32_t)(total / 2));
    else fprintf(stderr, "Invalid or overlong floating-point audio\n");
    free(stats.energies);
    return failed ? 4 : 0;
}
/* Sample-aligned sum of absolute stem amplitudes bounds every 0..1 mix of
 * these stems, including mute/solo subsets that remove phase cancellation.
 * It is tighter than summing peaks that may occur at unrelated song times. */
static int mix_peak(int count, argument_char **sources) {
    if (count < 1 || count > 32) return 2;
    FILE *files[32] = {0};
    uint64_t totals[32] = {0};
    int failed = 0;
    double peak = 0;
    for (int index = 0; index < count; ++index) {
        files[index] = open_path(sources[index], ARG("rb"));
        if (!files[index]) { failed = 1; break; }
        setvbuf(files[index], NULL, _IOFBF, IO_BUFFER);
    }
    while (!failed) {
        double sum[IO_BLOCK * 2] = {0};
        size_t longest = 0;
        for (int index = 0; index < count; ++index) {
            float samples[IO_BLOCK * 2];
            size_t length = fread(samples, sizeof(float), IO_BLOCK * 2, files[index]);
            totals[index] += length;
            if (ferror(files[index]) || length % 2 || totals[index] > (uint64_t)RATE * 7200 * 2) {
                failed = 1; break;
            }
            if (length > longest) longest = length;
            for (size_t sample = 0; sample < length; ++sample) {
                if (!isfinite(samples[sample])) { failed = 1; break; }
                sum[sample] += fabs((double)samples[sample]);
            }
        }
        if (!longest) break;
        for (size_t sample = 0; sample < longest; ++sample)
            if (sum[sample] > peak) peak = sum[sample];
    }
    for (int index = 0; index < count; ++index)
        if (files[index]) fclose(files[index]);
    if (failed) fprintf(stderr, "Cannot measure the synchronized stem group\n");
    else printf("{\"peak\":%.9g}\n", peak);
    return failed ? 4 : 0;
}
static int convert_pcm(const argument_char *source, const argument_char *destination, uint32_t total, double gain) {
    if (!isfinite(gain) || gain < 0 || gain > 1) return 2;
    FILE *input = open_path(source, ARG("rb"));
    if (!input) return 3;
    FILE *output = open_path(destination, ARG("wb"));
    if (!output) { fclose(input); return 4; }
    setvbuf(input, NULL, _IOFBF, IO_BUFFER);
    setvbuf(output, NULL, _IOFBF, IO_BUFFER);
    wave_header(output, total);
    float samples[IO_BLOCK * 2];
    unsigned char pcm[IO_BLOCK * 4];
    uint32_t remaining = total;
    int failed = 0;
    while (remaining) {
        uint32_t count = remaining < IO_BLOCK ? remaining : IO_BLOCK;
        if (fread(samples, sizeof(float), count * 2, input) != count * 2) { failed = 1; break; }
        for (uint32_t index = 0; index < count * 2; ++index) {
            float value = fmaxf(-1.0f, fminf(1.0f, (float)(samples[index] * gain)));
            uint16_t encoded = (uint16_t)(int16_t)lrintf(value * 32767.0f);
            pcm[index * 2] = (unsigned char)(encoded & 255);
            pcm[index * 2 + 1] = (unsigned char)(encoded >> 8);
        }
        if (fwrite(pcm, 4, count, output) != count) { failed = 1; break; }
        remaining -= count;
    }
    if (ferror(input) || ferror(output)) failed = 1;
    fclose(input);
    if (fclose(output) != 0) failed = 1;
    return failed ? 4 : 0;
}
static int render_main(int argc, argument_char **argv) {
    if (argc == 3 && compare_arg(argv[1], ARG("--analyze")) == 0)
        return analyze_float(argv[2]);
    if (argc >= 3 && compare_arg(argv[1], ARG("--mix-peak")) == 0)
        return mix_peak(argc - 2, argv + 2);
    if (argc == 6 && compare_arg(argv[1], ARG("--pcm")) == 0)
        return convert_pcm(argv[2], argv[3], (uint32_t)parse_ulong(argv[4], NULL, 10), parse_double(argv[5], NULL));
    if (argc != 6) {
        fprintf(stderr, "Usage: backing-render soundfont.sf2 track.mid output.f32 speed minimum-seconds\n");
        return 2;
    }
    double speed = parse_double(argv[4], NULL), minimum = parse_double(argv[5], NULL);
    if (!isfinite(speed) || speed <= 0 || !isfinite(minimum) || minimum < 0 || minimum > 7200) {
        fprintf(stderr, "Invalid playback speed or duration\n"); return 2;
    }
    tsf *font = load_soundfont(argv[1]);
    if (!font) { fprintf(stderr, "Cannot read the SoundFont\n"); return 3; }
    tml_message *first = load_midi(argv[2]);
    if (!first) { fprintf(stderr, "Cannot read the track MIDI\n"); tsf_close(font); return 3; }
    unsigned int midi_ms = 0;
    tml_get_info(first, NULL, NULL, NULL, NULL, &midi_ms);
    double seconds = fmax(minimum, midi_ms / (1000.0 * speed)) + 0.5;
    if (seconds > 7200) { fprintf(stderr, "Track is longer than the render limit\n"); tml_free(first); tsf_close(font); return 2; }
    uint32_t total = (uint32_t)ceil(seconds * RATE);
    tsf_set_output(font, TSF_STEREO_INTERLEAVED, RATE, 0.0f);
    for (int channel = 0; channel < 16; ++channel)
        tsf_channel_set_presetnumber(font, channel, 0, channel == 9);
    FILE *file = open_path(argv[3], ARG("wb"));
    if (!file) { fprintf(stderr, "Cannot create the rendered audio\n"); tml_free(first); tsf_close(font); return 4; }
    setvbuf(file, NULL, _IOFBF, IO_BUFFER);
    /* Native floats are local preparation intermediates, never shipped assets.
     * Retain full headroom until the shared source-group attenuation is known. */
    float samples[BLOCK * 2];
    tml_message *message = first;
    uint32_t frame = 0;
    audio_stats stats;
    if (!stats_init(&stats)) { fclose(file); tml_free(first); tsf_close(font); return 4; }
    while (frame < total) {
        while (message && (uint64_t)llround((double)message->time * RATE / (1000.0 * speed)) <= frame) {
            apply_message(font, message); message = message->next;
        }
        uint32_t count = total - frame;
        if (count > BLOCK) count = BLOCK;
        if (message) {
            uint64_t next = (uint64_t)llround((double)message->time * RATE / (1000.0 * speed));
            if (next > frame && next - frame < count) count = (uint32_t)(next - frame);
        }
        tsf_render_float(font, samples, (int)count, 0);
        stats_add(&stats, samples, count * 2);
        if (fwrite(samples, sizeof(float), count * 2, file) != count * 2) break;
        frame += count;
    }
    int failed = ferror(file) || stats.invalid || frame != total;
    if (fclose(file) != 0) failed = 1;
    tml_free(first); tsf_close(font);
    if (failed) { fprintf(stderr, "Could not finish writing PCM audio\n"); free(stats.energies); return 4; }
    stats_report(&stats, total);
    free(stats.energies);
    return 0;
}

#ifdef _WIN32
int main(void) {
    /* Keep the paths supplied by Python intact on every Windows code page. */
    int argc = 0;
    wchar_t **argv = CommandLineToArgvW(GetCommandLineW(), &argc);
    if (!argv) {
        fprintf(stderr, "Cannot read the Windows command line\n");
        return 2;
    }
    int result = render_main(argc, argv);
    LocalFree(argv);
    return result;
}
#else
int main(int argc, char **argv) {
    return render_main(argc, argv);
}
#endif
