"""Map a recording's original performed bars onto an edited score.

Only offline stem preparation uses this map. The source media, player clock
and real-time input path are never rewritten or resampled during playback.
"""
from array import array
from bisect import bisect_right
from collections import defaultdict
import math
import subprocess

RATE = 48000
FRAME = 8  # two float32 channels
MAX_BARS = 16000


class Clock:
    def __init__(self, score, route, starts):
        self.ends = [float(b) for b in starts] + [float(score["length_beats"])]
        if not (0 < len(route) <= MAX_BARS and len(route) == len(starts) and self.ends[0] == 0
                and all(0 <= a < b <= 160000 for a, b in zip(self.ends, self.ends[1:]))):
            raise ValueError("Invalid playback bar addresses")
        self.beats, self.seconds, self.rates = [0.], [0.], [60 / float(score["bpm"])]
        for event in score.get("tempo_map", []):
            beat, bpm = float(event["beat"]), float(event["bpm"])
            if not (self.beats[-1] <= beat < math.inf and 0 < bpm < math.inf):
                raise ValueError("Invalid playback tempo")
            if beat > self.beats[-1]:
                self.seconds.append(self.seconds[-1] + (beat - self.beats[-1]) * self.rates[-1])
                self.beats.append(beat)
                self.rates.append(60 / bpm)
            else:
                self.rates[-1] = 60 / bpm
        if not 0 < self.at(self.ends[-1]) <= 72000:
            raise ValueError("Invalid recording duration")

    def at(self, beat):
        i = bisect_right(self.beats, beat) - 1
        return self.seconds[i] + (beat - self.beats[i]) * self.rates[i]

    def changes(self, start, length):
        return [beat - start for beat in self.beats[bisect_right(self.beats, start):bisect_right(self.beats, start + length)]
                if beat < start + length]


def plan(backing, speed):
    """Produce source/destination frame intervals. Gaps are explicit silence."""
    origin = backing.get("audio_timeline")
    if not origin:
        return None
    source = Clock(origin, origin["route"], origin["bar_starts"])
    target = Clock(backing, backing["audio_route"], backing["audio_starts"])
    occurrences, used = defaultdict(list), defaultdict(int)
    for i, number in enumerate(origin["route"]):
        occurrences[int(number)].append(i)
    spans = []
    for i, written in enumerate(backing["audio_route"]):
        if not 0 <= int(written) < len(origin["bars"]):
            raise ValueError("Recording no longer matches this score")
        number = int(origin["bars"][int(written)])
        visits = occurrences.get(number)
        if number < 0 or not visits:
            continue
        # Added repeats reuse the last available take of that written bar.
        j = visits[min(used[number], len(visits) - 1)]
        used[number] += 1
        a, b = source.ends[j], target.ends[i]
        length = min(source.ends[j+1] - a, target.ends[i+1] - b)
        cuts = sorted({0., length, *source.changes(a, length), *target.changes(b, length)})
        for left, right in zip(cuts, cuts[1:]):
            x, y = source.at(a + left), source.at(a + right)
            t, u = target.at(b + left) / speed, target.at(b + right) / speed
            if min(y-x, u-t) < .5 / RATE:
                continue
            ratio = (y-x) / (u-t)
            span = [round(v * RATE) for v in (x, y, t, u)]
            if span[0] == span[1] or span[2] == span[3]:
                continue
            if (spans and spans[-1][1] == span[0] and spans[-1][3] == span[2]
                    and math.isclose(spans[-1][4], ratio, rel_tol=1e-6)):
                spans[-1][1], spans[-1][3] = span[1], span[3]
            else:
                spans.append(span + [ratio])
    if (len(spans) == 1 and spans[0][0] == spans[0][2] == 0
            and spans[0][1] == round(source.at(source.ends[-1]) * RATE)
            and spans[0][3] == round(target.at(target.ends[-1]) * RATE / speed)
            and math.isclose(spans[0][4], speed, rel_tol=1e-6)):
        return None  # Undoing all timeline edits restores the ordinary renderer.
    return spans


def _ramp(file, boundary, frames, fade_in):
    # A 2 ms ramp at splices only. Never fade ordinary bar lines.
    count = min(frames // 2, 96)
    if count < 2:
        return
    offset = (boundary if fade_in else boundary - count) * FRAME
    file.seek(offset)
    values = array("f", file.read(count * FRAME))
    for i in range(count):
        gain = i / (count - 1) if fade_in else 1 - i / (count - 1)
        values[2*i] *= gain
        values[2*i+1] *= gain
    file.seek(offset)
    file.write(values.tobytes())


def splice(decoded, output, spans, minimum_seconds, ffmpeg, tempo_filters):
    """Read non-contiguous PCM ranges from disk, bounding memory for long songs."""
    size = math.ceil((minimum_seconds + .5) * RATE)
    with decoded.open("rb") as original, output.open("w+b") as result:
        result.truncate(size * FRAME)
        for start, end, dest, stop, ratio in spans:
            if not 0 <= dest < stop <= size or not .001 <= ratio <= 1000:
                raise ValueError("Invalid audio edit interval")
            frames = stop - dest
            result.seek(dest * FRAME)
            if math.isclose(ratio, 1, rel_tol=1e-6):
                original.seek(start * FRAME)
                remaining = min(end - start, frames) * FRAME
                while remaining:
                    chunk = original.read(min(remaining, 1024 * 1024))
                    if not chunk:
                        break
                    result.write(chunk)
                    remaining -= len(chunk)
            else:
                # Keep the pitch and trim at the exact next attack. Atempo's
                # output length alone can be off by several hundred frames.
                filters = [f"atrim=end_sample={end-start}", "asetpts=PTS-STARTPTS",
                           *tempo_filters(ratio), f"apad=whole_len={frames}", f"atrim=end_sample={frames}"]
                process = subprocess.run([ffmpeg, "-nostdin", "-loglevel", "error", "-f", "f32le",
                    "-ar", str(RATE), "-ac", "2", "-ss", f"{start/RATE:.12f}", "-i", str(decoded),
                    "-af", ",".join(filters), "-f", "f32le", "pipe:1"], stdout=result, stderr=subprocess.PIPE)
                if process.returncode:
                    raise ValueError("Cannot stretch recorded segment: " + process.stderr.decode(errors="replace")[-500:])
            if dest > 0:
                _ramp(result, dest, frames, True)
            _ramp(result, stop, frames, False)
