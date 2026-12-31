"""Conservative, cached, offline GP/recording alignment. No third-party modules.

Positive offset means source recording time = score time + offset. This never
changes original media or removes written rests from the score. Internal MIDI
stems already share a score clock and never need this acoustic matching.
"""
from array import array
import bisect
import hashlib
import json
import math
import os
from pathlib import Path
import re
import statistics
import struct
import subprocess
import sys
import time
from backing_dependencies import preferred_tool, INPUTS, alignment_output_fingerprint, build_tool, digest

VERSION = 2
ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / INPUTS["alignment"]["source"]
MAX_SECONDS = 240


def feature_build():
    directory = ROOT / 'build/backing-tools'
    binary = directory / ('alignment-features.exe' if os.name == 'nt' else 'alignment-features')
    return preferred_tool(binary, directory / 'alignment.sha256', digest([SOURCE]))


def _build_features(*, low_priority=False):
    return build_tool(ROOT, feature_build(), SOURCE, '-O3', 'Optional alignment feature tool',
                      low_priority=low_priority, timeout=30)


def _seconds(beat, tempos):
    result = 0.0
    for index, entry in enumerate(tempos):
        end = min(beat, float(tempos[index + 1]['beat'])) if index + 1 < len(tempos) else beat
        result += max(0, end - float(entry['beat'])) * 60 / float(entry['bpm'])
        if end >= beat: break
    return result


def _chord(label):
    # Both common C# / Bb spelling and Guitar Pro's prefix spelling bB occur.
    value = label.strip().replace('♭', 'b').replace('♯', '#')
    match = re.match(r'^([b#]?)([A-G])([b#]?)(.*)$', value)
    if not match: return None
    before, letter, after, suffix = match.groups()
    root = ({'C': 0, 'D': 2, 'E': 4, 'F': 5, 'G': 7, 'A': 9, 'B': 11}[letter]
            + before.count('#') + after.count('#') - before.count('b') - after.count('b')) % 12
    lower = suffix.lower()
    minor = (suffix.startswith('m') and not lower.startswith('maj')) or suffix.startswith('-')
    third = 3 if minor or lower.startswith('dim') else 4
    if 'sus2' in lower: third = 2
    elif 'sus' in lower: third = 5
    fifth = 6 if any(word in lower for word in ('b5', '-5', 'dim', 'ø')) else 8 if 'aug' in lower or '#5' in lower else 7
    values = [0.0] * 12
    for degree, weight in [(0, 1), (third, .8), (fifth, .5)]: values[(root + degree) % 12] = weight
    if any(token in lower for token in ('7', '9', '11', '13', 'ø', 'Δ')):
        seventh = 11 if 'maj' in lower or suffix.startswith('M') or 'Δ' in suffix else 9 if 'dim7' in lower else 10
        values[(root + seventh) % 12] = .8
    bass = [0.0] * 12
    slash = re.search(r'/([b#]?[A-G][b#]?)', suffix)
    bass_root = _chord(slash.group(1))[2] if slash else root
    bass[bass_root] = 1
    return values, bass, root


def _whiten(rows):
    result = []
    for row in rows:
        values = [math.log1p(max(0, x)) for x in row]
        mean = sum(values) / 12
        deviation = max(.01, math.sqrt(sum((x - mean) ** 2 for x in values) / 12))
        result.append([(x - mean) / deviation for x in values])
    if not result: return []
    average = [sum(row[pc] for row in result) / len(result) for pc in range(12)]
    return [[value - average[pc] for pc, value in enumerate(row)] for row in result]


def _reference(song):
    backing = song['backing']
    source = backing.get('alignment_reference', {})
    tempos = backing.get('tempo_map') or [{'beat': 0, 'bpm': backing['bpm']}]
    length = float(backing['length_beats'])
    changes = []
    for entry in source.get('chords', []):
        chord = _chord(entry['label'])
        if chord: changes.append((float(entry['beat']), chord))
    changes.sort()
    if len(changes) >= 6 and len({entry[1][2] for entry in changes}) >= 4:
        points = []
        index = 0
        for quarter in range(math.ceil(length * 2)):
            beat = quarter * .5 + .25
            seconds = _seconds(beat, tempos)
            if seconds > MAX_SECONDS - 2: break
            while index + 1 < len(changes) and changes[index + 1][0] <= beat: index += 1
            if beat < changes[index][0]: continue
            chord = changes[index][1]
            points.append((seconds, chord[0], chord[1]))
        mode = 'chord_symbols'
    else:
        # Written pitched notes also work for recordings containing those parts,
        # but confidence must come from varying pitch content, not a beat grid.
        notes = source.get('notes', [])
        if len(notes) < 16: return [], tempos, 'insufficient_reference'
        notes = [(float(n['beat']), float(n['beat']) + float(n['duration_beats']),
                  int(n['midi']), bool(n.get('bass', False))) for n in notes]
        notes.sort()
        active = []; index = 0; points = []
        for quarter in range(math.ceil(length * 4)):
            beat = quarter * .25 + .125
            seconds = _seconds(beat, tempos)
            if seconds > MAX_SECONDS - 2: break
            while index < len(notes) and notes[index][0] <= beat:
                active.append(notes[index]); index += 1
            active = [note for note in active if note[1] > beat]
            if not active: continue
            values, bass = [0.0] * 12, [0.0] * 12
            for _, _, midi, is_bass in active:
                values[midi % 12] += 1
                if is_bass or midi <= 52: bass[midi % 12] += 1
            points.append((seconds, values, bass))
        mode = 'written_notes'
    if len(points) < 32 or points[-1][0] - points[0][0] < 10:
        return [], tempos, 'insufficient_reference'
    chroma = _whiten([point[1] for point in points]); bass = _whiten([point[2] for point in points])
    return [(point[0], chroma[index], bass[index]) for index, point in enumerate(points)], tempos, mode


def _extract(source, ffmpeg):
    decoded = subprocess.run([str(ffmpeg), '-hide_banner', '-loglevel', 'error', '-nostdin', '-i', str(source),
                              '-t', str(MAX_SECONDS), '-ac', '1', '-ar', '11025', '-f', 'f32le', 'pipe:1'],
                             capture_output=True, timeout=30)
    if decoded.returncode: raise RuntimeError('Recording could not be decoded for optional alignment')
    result = subprocess.run([str(_build_features())], input=decoded.stdout, capture_output=True, timeout=20)
    if result.returncode: raise RuntimeError('Recording has insufficient valid samples for alignment')
    return json.loads(result.stdout)


def _native_coarse_scores(points, chroma, bass, start, hop, midpoint):
    """Compute all 601 candidates in the offline feature process."""
    # Python 3.12 and later use compensated accumulation for float sum().
    header = struct.pack('=IIIddd', len(points), len(chroma), sys.version_info >= (3, 12), start, hop, midpoint)
    reference = array('d', (value for at, c, b in points for value in (at, *c, *b)))
    features = array('d', (value for c, b in zip(chroma, bass) for value in (*c, *b)))
    try:
        result = subprocess.run([str(_build_features()), '--coarse'],
                                input=header + reference.tobytes() + features.tobytes(),
                                capture_output=True, timeout=5)
        if result.returncode == 0 and len(result.stdout) == 601 * 3 * 8:
            return struct.iter_unpack('=ddd', result.stdout)
    except (OSError, RuntimeError, subprocess.TimeoutExpired):
        pass
    return None


def _match(points, features):
    chroma = _whiten(features['chroma']); bass = _whiten(features['bass'])
    start, hop = features['harmony_start'], features['harmony_hop']
    duration = features['duration_seconds']
    usable = [point for point in points if 3 < point[0] < duration - 3]
    if len(usable) < 32: return None
    midpoint = (usable[0][0] + usable[-1][0]) / 2
    first_size = sum(seconds < midpoint for seconds, _, _ in usable)
    second_size = len(usable) - first_size

    def scores(offset, selected, scale):
        total = first_total = second_total = 0.0
        count = first_count = second_count = 0
        for seconds, expected, expected_bass in selected:
            index = round((seconds * scale + offset - start) / hop)
            if index < 0 or index >= len(chroma): continue
            actual, actual_bass = chroma[index], bass[index]
            value = sum(a * b for a, b in zip(actual, expected)) + .4 * sum(a * b for a, b in zip(actual_bass, expected_bass))
            # Independent accumulators preserve the original per-segment sum
            # order and avoid evaluating the same chroma and bass products twice.
            total += value
            count += 1
            if seconds < midpoint:
                first_total += value
                first_count += 1
            else:
                second_total += value
                second_count += 1
        return (total / count if count >= max(24, len(selected) * .75) else -100,
                first_total / first_count if first_count >= max(24, first_size * .75) else -100,
                second_total / second_count if second_count >= max(24, second_size * .75) else -100)

    def score(offset, selected=usable, scale=1.0):
        return scores(offset, selected, scale)[0]

    coarse = []
    first_coarse = []
    second_coarse = []
    native = _native_coarse_scores(usable, chroma, bass, start, hop, midpoint)
    offsets = [step / 10 for step in range(-300, 301)]
    matches = native if native is not None else (scores(offset, usable, 1.0) for offset in offsets)
    for offset, (whole, first, second) in zip(offsets, matches):
        coarse.append((whole, offset))
        first_coarse.append((first, offset))
        second_coarse.append((second, offset))
    zero_score = coarse[300][0]
    coarse.sort(reverse=True)
    best_score, offset = coarse[0]
    # Exclude the same broad local peak; compare musically distinct alignments.
    rivals = [value for value, candidate in coarse if abs(candidate - offset) > .8]
    rival = max(rivals, default=-100)
    segments = [max(first_coarse)[1], max(second_coarse)[1]]
    return {'offset': offset, 'score': best_score, 'zero_score': zero_score, 'rival_score': rival,
            'margin': best_score - rival, 'segment_offsets': segments, 'points': len(usable), 'score_at': score}


def _refine_beats(offset, features, tempos, length_beats):
    raw = features['flux']; hop = features['onset_hop']; origin = features['onset_start']
    flux = [max(0, value - sum(raw[max(0, index - 10):index + 11]) / len(raw[max(0, index - 10):index + 11]))
            for index, value in enumerate(raw)]
    beat_times = [_seconds(beat, tempos) for beat in range(math.ceil(length_beats))]
    beat_times = [value for value in beat_times if 3 < value < features['duration_seconds'] - 2]
    def phase_score(candidate):
        total = 0.0; count = 0
        for seconds in beat_times:
            center = round((seconds + candidate - origin) / hop)
            if 2 <= center < len(flux) - 2:
                total += max(flux[center-1:center+2]); count += 1
        return total / max(1, count)
    offset = max((phase_score(offset + index * .01), offset + index * .01) for index in range(-25, 26))[1]
    positives = sorted(value for value in flux if value > 0)
    if not positives: return offset, 0, 0
    threshold = positives[int((len(positives) - 1) * .6)]
    estimates = []
    for beat in range(math.ceil(length_beats)):
        seconds = _seconds(beat, tempos)
        if seconds < 3 or seconds + offset > features['duration_seconds'] - 1: continue
        center = seconds + offset
        first = max(1, round((center - .085 - origin) / hop))
        last = min(len(flux) - 2, round((center + .085 - origin) / hop))
        peaks = [(flux[index], index) for index in range(first, last + 1)
                 if flux[index] >= threshold and flux[index] >= flux[index - 1] and flux[index] > flux[index + 1]]
        if not peaks: continue
        strength, index = max(peaks)
        estimates.append((origin + index * hop - seconds, strength))
    if len(estimates) < 16: return offset, len(estimates), 1
    ordered = sorted(value for value, _ in estimates)
    middle = statistics.median(ordered)
    spread = ordered[int((len(ordered) - 1) * .9)] - ordered[int((len(ordered) - 1) * .1)]
    return middle, len(estimates), spread


def resolve_alignment(song, source_path, ffmpeg_path, cache_directory):
    """Return cached evidence; an unproved recording stays at source offset zero."""
    started = time.monotonic()
    points, tempos, mode = _reference(song)
    if not points:
        return {'offset_seconds': 0.0, 'status': 'uncertain', 'confidence': 0.0, 'reason': mode}
    reference = {"chords_and_notes": song["backing"].get("alignment_reference", {}),
                 "tempo_map": tempos, "length_beats": song["backing"]["length_beats"]}
    signature = hashlib.sha256((str(VERSION) + alignment_output_fingerprint(ROOT) +
                               digest([source_path]) + json.dumps(reference, sort_keys=True)).encode()).hexdigest()
    directory = Path(cache_directory); directory.mkdir(parents=True, exist_ok=True)
    cache = directory / ('alignment-' + signature + '.json')
    if cache.exists():
        try:
            value = json.loads(cache.read_text())
            if value.get('signature') == signature:
                return {**value, 'cache_hit': True, 'elapsed_seconds': time.monotonic() - started}
        except (ValueError, OSError): pass
    result = {'offset_seconds': 0.0, 'status': 'uncertain', 'confidence': 0.0, 'reason': 'no_unique_harmonic_match',
              'signature': signature, 'reference': mode}
    try:
        features = _extract(source_path, ffmpeg_path)
        match = _match(points, features)
        if match:
            result['evidence'] = {key: value for key, value in match.items() if key != 'score_at'}
            # Silence or a repeating one-chord/drum track has no unique harmonic
            # evidence. Agreement in two halves prevents trimming to a random beat.
            consistent = abs(match['segment_offsets'][0] - match['segment_offsets'][1]) <= .65
            accepted = match['score'] >= 1.6 and match['margin'] >= .25 and consistent
            if accepted:
                offset, attacks, spread = _refine_beats(match['offset'], features, tempos, float(song['backing']['length_beats']))
                refined_score = match['score_at'](offset)
                if attacks < 16 or spread > .14 or refined_score < match['score'] - .7:
                    # Harmony identifies the bar, but cannot claim millisecond
                    # synchronization without a stable attack phase.
                    result['reason'] = 'harmonic_match_without_stable_attack_phase'
                else:
                    result.update(offset_seconds=round(offset, 3), status='aligned', confidence=min(1.0, .7 + match['margin'] / 10),
                                  reason='harmonic_match_and_stable_beats')
                result['evidence'].update(beat_attacks=attacks, beat_spread_seconds=spread, refined_offset_seconds=offset)
    except (OSError, ValueError, RuntimeError, subprocess.TimeoutExpired) as error:
        result['reason'] = str(error)
    result['elapsed_seconds'] = time.monotonic() - started
    temporary = cache.with_suffix('.tmp')
    temporary.write_text(json.dumps(result, ensure_ascii=False))
    temporary.replace(cache)
    return result
