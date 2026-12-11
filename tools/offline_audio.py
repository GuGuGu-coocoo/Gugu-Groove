"""Independent, local monophonic review of the saved pre-gate audio.

A small YIN-style difference estimator is intentionally separate from the live
MPM detector. It supplies evidence, never ground truth or a player fault verdict.
"""
from __future__ import annotations

import bisect
from collections import Counter
import ctypes
import math
import statistics


try:
    _accelerate = ctypes.CDLL('/System/Library/Frameworks/Accelerate.framework/Accelerate')
    _dot = _accelerate.cblas_sdot
    _dot.argtypes = [ctypes.c_int, ctypes.POINTER(ctypes.c_float), ctypes.c_int,
                     ctypes.POINTER(ctypes.c_float), ctypes.c_int]
    _dot.restype = ctypes.c_float
except (OSError, AttributeError):
    _dot = None


def backend_name() -> str:
    return 'Accelerate cblas_sdot' if _dot is not None else 'Python dot product'


def _db(value: float) -> float:
    return 20 * math.log10(max(value, 1e-12))


def _percentile(values: list[float], fraction: float) -> float:
    ordered = sorted(values)
    return ordered[min(len(ordered) - 1, int((len(ordered) - 1) * fraction))] if ordered else 0.0


def _pitch(values: list[float], rate: float) -> dict:
    if len(values) < rate * .055:
        return {"clear": False}
    average = sum(values) / len(values)
    values = [value - average for value in values]
    energy = sum(value * value for value in values) / len(values)
    if energy < 1e-12:
        return {"clear": False}
    minimum = max(2, int(rate / 1400))
    maximum = min(int(rate / 65), len(values) // 3)
    usable = len(values) - maximum
    squared = [0.0]
    for value in values:
        squared.append(squared[-1] + value * value)
    data = (ctypes.c_float * len(values))(*values) if _dot is not None else None
    differences = [0.0] * (maximum + 1)
    running = 0.0
    normalized = [1.0] * (maximum + 1)
    for lag in range(1, maximum + 1):
        if _dot is not None:
            shifted = ctypes.cast(ctypes.byref(data, lag * 4), ctypes.POINTER(ctypes.c_float))
            product = float(_dot(usable, data, 1, shifted, 1))
        else:
            product = sum(values[index] * values[index + lag] for index in range(usable))
        difference = max(0.0, squared[usable] + squared[usable + lag] - squared[lag] - 2 * product)
        differences[lag] = difference
        running += difference
        normalized[lag] = difference * lag / running if running > 1e-15 else 1.0
    candidates = [lag for lag in range(minimum, maximum)
                  if normalized[lag] <= normalized[lag - 1] and normalized[lag] < normalized[lag + 1]]
    selected = next((lag for lag in candidates if normalized[lag] < .15), None)
    if selected is None:
        selected = min(candidates, key=lambda lag: normalized[lag], default=minimum)
    quality = 1 - normalized[selected]
    if quality < .8:
        return {"clear": False, "periodicity": quality}
    period = float(selected)
    if minimum < selected < maximum:
        left, center, right = normalized[selected - 1:selected + 2]
        denominator = left - 2 * center + right
        if abs(denominator) > 1e-10:
            period += max(-.5, min(.5, .5 * (left - right) / denominator))
    frequency = rate / period
    midi_float = 69 + 12 * math.log2(frequency / 440)
    midi = round(midi_float)
    return {"clear": quality >= .85, "frequency": frequency, "midi": midi,
            "cents": (midi_float - midi) * 100, "periodicity": quality}


class Timeline:
    """Use every recorded block, preserving capture gaps instead of flattening time."""
    @staticmethod
    def _sample_period(block: dict, rate: int) -> float:
        period = block.get('sample_period_seconds')
        if isinstance(period, (int, float)) and math.isfinite(period) and period > 0:
            return float(period)
        # sample_host_end is the inclusive last sample. Older sidecars may
        # carry the measured device period only through their two endpoints.
        count = int(block['frame_count'])
        span = float(block['sample_host_end']) - float(block['sample_host_start'])
        return span / (count - 1) if count > 1 and math.isfinite(span) and span > 0 else 1 / rate

    def __init__(self, blocks: list[dict], rate: int):
        self.rate = rate
        self.blocks = sorted((block for block in blocks
                              if isinstance(block.get('sample_host_start'), (int, float))
                              and isinstance(block.get('sample_host_end'), (int, float))),
                             key=lambda block: int(block['frame_offset']))
        self.frame_starts = [int(block['frame_offset']) for block in self.blocks]
        self.host_starts = [float(block['sample_host_start']) for block in self.blocks]
        self.periods = [self._sample_period(block, rate) for block in self.blocks]
        self.gaps = []
        for left, right, period in zip(self.blocks, self.blocks[1:], self.periods):
            end = float(left['sample_host_end']) + period
            start = float(right['sample_host_start'])
            if abs(start - end) > .001:
                self.gaps.append((min(end, start), max(end, start)))

    def host_at_frame(self, frame: int) -> float | None:
        index = bisect.bisect_right(self.frame_starts, frame) - 1
        if index < 0:
            return None
        block = self.blocks[index]
        local = frame - int(block['frame_offset'])
        if local >= int(block['frame_count']):
            return None
        return float(block['sample_host_start']) + local * self.periods[index]

    def frame_at_host(self, host: float) -> int | None:
        index = bisect.bisect_right(self.host_starts, host) - 1
        if index < 0:
            return None
        block = self.blocks[index]
        # A time between the last sample and the next block still belongs to
        # this block. Rounding created false holes for half a sample at each
        # otherwise continuous boundary.
        local = math.floor((host - float(block['sample_host_start'])) / self.periods[index])
        if local >= int(block['frame_count']) and index + 1 < len(self.blocks):
            following = self.blocks[index + 1]
            gap = float(following['sample_host_start']) - float(block['sample_host_end']) - self.periods[index]
            contiguous = int(following['frame_offset']) == int(block['frame_offset']) + int(block['frame_count'])
            # Device callback clocks can leave a few microseconds between
            # adjacent blocks. Use the previous saved sample in that interval;
            # genuine gaps at the diagnostic 1 ms threshold remain unmapped.
            if contiguous and abs(gap) <= .001 and host < float(following['sample_host_start']):
                return int(following['frame_offset']) - 1
        if local < 0 or local >= int(block['frame_count']):
            return None
        return int(block['frame_offset']) + local

    def has_gap(self, start: float, end: float) -> bool:
        return any(a <= end and b >= start for a, b in self.gaps)


def analyze(samples, rate: int, events: list[dict], session: dict) -> dict:
    # Block averaging gives a low-pass before decimation; analysis does not alter
    # the saved WAV. ~6 kHz is sufficient for the supported guitar note range.
    invalid_frames = [index for index, value in enumerate(samples) if not math.isfinite(value)]
    if invalid_frames:
        # Preserve the original file; zero only the review copy and mark affected
        # targets as unusable evidence rather than attributing them to the player.
        samples = [value if math.isfinite(value) else 0.0 for value in samples]
    factor = max(1, rate // 6000)
    reduced = [sum(samples[start:start + factor]) / factor
               for start in range(0, len(samples) - factor + 1, factor)]
    analysis_rate = rate / factor
    bin_frames = max(1, round(analysis_rate * .005))
    envelope = [math.sqrt(sum(value * value for value in reduced[start:start + bin_frames]) /
                          max(1, len(reduced[start:start + bin_frames])))
                for start in range(0, len(reduced), bin_frames)]
    # Guitar low E spans about 12 ms. Smooth energy over ~20 ms so the
    # waveform's own cycles are not mistaken for repeated plucks.
    energies = [value * value for value in envelope]
    envelope = [math.sqrt(sum(energies[max(0, index - 3):index + 1]) / min(4, index + 1))
                for index in range(len(energies))]
    noise = _percentile(envelope, .15)
    noise_db = _db(noise)
    threshold = max(10 ** (-65 / 20), min(noise, 10 ** (-45 / 20)) * 3.98)
    bins_per_second = analysis_rate / bin_frames
    attacks = []
    last = -1.0
    for index, value in enumerate(envelope):
        if value < threshold:
            continue
        recent = envelope[max(0, index - 5):index]
        baseline = statistics.median(recent) if recent else 0.0
        previous = envelope[index - 1] if index else 0.0
        # Both a short envelope change and a rise above the recent baseline.
        # This deliberately declines to invent attacks on a smooth ringing tail.
        if value > max(previous * 1.12, baseline * 1.3, threshold) and index / bins_per_second - last >= .09:
            frame = index * bin_frames * factor
            last = index / bins_per_second
            attacks.append({'frame': frame, 'audio_seconds': frame / rate,
                            'level_dbfs': _db(value), 'rise_db': _db(value / max(baseline, 1e-12))})
    timeline = Timeline([event for event in events if event.get('type') == 'audio_block'], rate)
    for attack_index, attack in enumerate(attacks):
        attack['host_seconds'] = timeline.host_at_frame(attack['frame'])
        # Independent pitch windows after the attack, including low E's periods.
        estimates = []
        next_frame = round((attacks[attack_index + 1]['audio_seconds'] - .005) * analysis_rate) if attack_index + 1 < len(attacks) else len(reduced)
        for shift in (.015, .055, .095):
            start = round((attack['audio_seconds'] + shift) * analysis_rate)
            values = reduced[start:min(start + round(.09 * analysis_rate), next_frame)]
            estimate = _pitch(values, analysis_rate)
            if estimate.get('clear'):
                estimates.append(estimate)
        counts = Counter(estimate['midi'] for estimate in estimates)
        if counts:
            midi, count = counts.most_common(1)[0]
            agreed = [estimate for estimate in estimates if estimate['midi'] == midi]
            attack['pitch'] = {'clear': count >= 2, 'midi': midi,
                               'cents': statistics.median(estimate['cents'] for estimate in agreed),
                               'frequency': statistics.median(estimate['frequency'] for estimate in agreed),
                               'periodicity': min(estimate['periodicity'] for estimate in agreed),
                               'agreeing_windows': count, 'tested_windows': 3}
        else:
            attack['pitch'] = {'clear': False, 'agreeing_windows': 0, 'tested_windows': 3}
    offset = float(session.get('clock_offset_seconds', 0))
    timing = float(session.get('timing_offset_ms', 0)) / 1000
    targets = sorted((target for target in session.get('targets', []) if not target.get('score_assist') and not target.get('chord_voice_omitted')),
                     key=lambda target: int(target['due_usec']))
    reviews = []
    for index, target in enumerate(targets):
        due = int(target['due_usec']) / 1e6 + offset + timing
        previous = (int(targets[index - 1]['due_usec']) / 1e6 + offset + timing) if index else due - 1.3
        following = (int(targets[index + 1]['due_usec']) / 1e6 + offset + timing) if index + 1 < len(targets) else due + 1.3
        left, right = max(due - .65, (previous + due) / 2), min(due + .65, (following + due) / 2)
        due_frame = timeline.frame_at_host(due)
        candidates = [attack for attack in attacks if attack['host_seconds'] is not None
                      and left <= attack['host_seconds'] < right]
        selected = min(candidates, key=lambda attack: abs(attack['host_seconds'] - due), default=None)
        context_start = timeline.frame_at_host(max(left, due - .2))
        context_end = timeline.frame_at_host(min(right - .0001, due + .2))
        levels = []
        if context_start is not None and context_end is not None:
            a = max(0, int(context_start / factor / bin_frames))
            b = min(len(envelope), int(context_end / factor / bin_frames) + 1)
            levels = envelope[a:b]
        peak_rms = max(levels, default=0)
        quiet = bool(levels) and noise_db < -45 and _db(peak_rms) < max(-65, noise_db + 8)
        invalid = False
        if context_start is not None and context_end is not None:
            invalid_index = bisect.bisect_left(invalid_frames, context_start)
            invalid = invalid_index < len(invalid_frames) and invalid_frames[invalid_index] <= context_end
        review = {'id': int(target.get('id', -1)), 'expected_midi': int(target.get('midi', -1)),
                  'available': due_frame is not None, 'clock_ready': bool(session.get('clock_ready')),
                  'audio_seconds': due_frame / rate if due_frame is not None else None,
                  'capture_gap': timeline.has_gap(left, right), 'invalid_audio': invalid, 'quiet_audio': quiet,
                  'nearby_peak_rms_dbfs': _db(peak_rms) if levels else None,
                  'onset_count': len(candidates), 'onset': selected,
                  'onset_delta_ms': (selected['host_seconds'] - due) * 1000 if selected else None}
        reviews.append(review)
    return {'method': 'Independent offline block-envelope + YIN difference review; evidence, not ground truth',
            'backend': backend_name(),
            'sample_rate': rate, 'analysis_rate': analysis_rate, 'noise_floor_dbfs': noise_db,
            'attack_threshold_dbfs': _db(threshold), 'onsets': attacks, 'targets': reviews,
            'limitations': ['单音离线复查不能作为演奏真值；谐波、噪声、失真和叠音可能导致音高或起音不确定。',
                           '录音安静表示输入中没有清楚琴声，不能区分未弹、硬件静音或输入路由问题。',
                           '未识别到新起音时，不把持续尾音自动当成本次拨弦。']}


ATTRIBUTION_TEXT = {
    'chord_voice_omitted': '和弦已通过，该声部未获确认，未计起音或延音分',
    'score_conflict': '谱面冲突段由游戏自动计为 PERFECT',
    'score_conflict_unconfirmed': '谱面冲突段缺少自动判定记录',
    'agreement': '游戏命中，独立音频复查也发现相符的新拨弦',
    'not_reached': '该音符尚未到达，本段不评价',
    'manual_skip': '玩家主动跳过，未完成；不作音频误判归因',
    'recording_gap': '附近录音缺失或不连续，无法归因',
    'invalid_audio': '附近原始音频含非有限数值，无法归因',
    'incomplete_recording': '目标时刻不在录音内，无法归因',
    'clock_unmapped': '时钟未同步，无法对齐原始音频',
    'quiet_input': '录音附近没有清楚琴声；可能未弹、静音或输入路由问题',
    'suspected_wrong_note': '独立音频复查发现清楚的新拨弦，但音高与谱面不同：疑似弹错音',
    'unmatched_audio': '附近录音有其他清楚音高，但起音在接受窗外，无法确认是否对应本目标',
    'octave_ambiguous': '离线音高与目标相差八度：可能是弹错八度，也可能是谐波误判，需试听',
    'suspected_timing': '独立复查音高相符，但新拨弦在接受窗口外：对谱面偏早或偏晚，需结合校准',
    'suspected_gate_rejection': '原始音频有相符新拨弦，实时门限未放行：疑似噪声门问题',
    'suspected_onset_miss': '原始音频有相符新拨弦，实时未记录对应起音：疑似起音漏识别',
    'suspected_pitch_mismatch': '原始音频复查与谱面相符，实时确认音高不同：疑似实时音高识别问题',
    'suspected_pitch_unconfirmed': '原始音频有相符新拨弦，实时未稳定确认：疑似音高确认问题',
    'late_confirmation': '原始音频有相符新拨弦，实时确认超过截止：需检查识别耗时',
    'late_delivery': '原始音频有相符新拨弦，正确确认递送过晚：需检查通信或帧调度',
    'suspected_judgment': '原始音频及实时音高相符，游戏仍漏判：疑似判定逻辑问题',
    'suspected_target_assignment': '原始音频及实时音高相符，但同次起音被游戏分给其他目标：疑似相邻音归属问题',
    'delivery_unobserved': '本次起音有原生确认，但缺少对应游戏接收记录，递送与判定原因尚不确定',
    'uncertain_target_assignment': '本次起音已确认，但历史记录存在多个接收候选，无法确定判定归属',
    'offline_live_disagree': '游戏命中但独立复查不一致，离线结果也可能有误，需试听',
    'inconclusive': '音频证据不足，暂不归因给演奏或识别',
    'continuation_unverified': '延续/连音目标需前驱与持续音高证据；不要求新拨弦，单音起音复查未验证该判定',
    'gp_evidence_unverified': 'GP复音、技巧或新攻击分量尚未独立验证；单音YIN/持续主音不能确定责任',
    'outside_input_window': '记录的原生起音可用时刻在接受窗外；该时刻含采集等待，不能单独归因玩家偏拍',
    'gp_judgment_unverified': '单音及显式新分量证据相符；尚未重放相邻目标归属和持续状态，不能认定游戏判定错误',
}


def match_native_onsets(attacks: list[dict], native_onsets: list[dict]) -> dict[int, dict]:
    """Nearest conservative attack pairs, with neither side reusable."""
    candidates = []
    for attack_index, attack in enumerate(attacks):
        host = attack.get('host_seconds')
        if host is None:
            continue
        for native_index, native in enumerate(native_onsets):
            delta = native['sample_host_seconds'] - host
            if -.04 <= delta <= .05:
                candidates.append((abs(delta), attack_index, native_index))
    used_attacks, used_native = set(), set()
    matched = {}
    for _, attack_index, native_index in sorted(candidates):
        if attack_index in used_attacks or native_index in used_native:
            continue
        used_attacks.add(attack_index)
        used_native.add(native_index)
        matched[attacks[attack_index]['frame']] = native_onsets[native_index]
    return matched


def attach_evidence(game: dict, offline: dict, hit_window_ms: float, reason_text: dict | None = None) -> None:
    reviews = {review['id']: review for review in offline.get('targets', [])}
    matched = match_native_onsets(offline.get('onsets', []), game.get('native_onset_evidence', []))
    continuation_ids = {note['id'] for note in game['notes'] if not note.get('attack_required', True)}
    counts = Counter()
    for note in game['notes']:
        if note.get('score_assist') or note['reason'] == 'chord_voice_omitted':
            attribution = note['reason']
            note['attribution'] = attribution
            note['attribution_evidence'] = ATTRIBUTION_TEXT[attribution]
            counts[attribution] += 1
            continue
        review = reviews.get(note['id'], {})
        note['offline'] = review
        reason = note['reason']
        onset = review.get('onset') or {}
        pitch = onset.get('pitch', {})
        correct = pitch.get('clear') and pitch.get('midi') == note['expected_midi']
        native = matched.get(onset.get('frame'))
        note['native_onset_match'] = native
        note['window_evidence'] = {key: note.get(key) for key in ('reason', 'nearby_onsets', 'confirmed_midi',
                                                               'first_correct_game_received_usec')}
        gp = bool(game.get('gp_extended'))
        confirmations = (native.get('attack_confirmations', []) if gp else native['confirmations']) if native else []
        note['confirmation_basis'] = 'explicit_onset_notes' if gp else 'stable_scalar'
        note['confirmed_midi'] = sorted(value['midi'] for value in confirmations
                                        if value.get('first_decision_host_seconds') is not None)
        confirmation = next((value for value in confirmations if value['midi'] == note['expected_midi']
                             and value.get('first_decision_host_seconds') is not None), {})
        decision = confirmation.get('first_decision_host_seconds')
        received = confirmation.get('first_game_received_usec')
        note['first_correct_game_received_usec'] = received
        note['first_correct_native_decision_host_seconds'] = decision
        note['nearby_onsets'] = int(native is not None)
        note['nearest_onset_delta_ms'] = (native['available_host_seconds'] - note['due_host_seconds']) * 1000 if native else None
        note['native_audio_delta_ms'] = (native['sample_host_seconds'] - onset['host_seconds']) * 1000 if native else None
        note['native_available_delta_ms'] = note['nearest_onset_delta_ms']
        assigned_elsewhere = [judge for judge in native['judgments'] if judge['id'] != note['id']
                              and judge.get('reason') != 'legato_pitch' and judge['id'] not in continuation_ids] if native else []
        continuation = not note.get('attack_required', True)
        gp_unverified = gp and (note.get('review_scope') in {'gp_polyphonic_unverified', 'gp_technique_unverified'}
                               or not native or not native.get('attack_evidence_explicit') or not confirmations)
        if reason not in {'hit', 'not_reached', 'manual_skip', 'clock_unmapped'}:
            if continuation:
                reason = 'continuation_requires_review'
            elif native and abs(note['native_available_delta_ms']) > hit_window_ms:
                reason = 'outside_input_window'
            elif gp_unverified:
                reason = 'gp_evidence_unverified'
            elif not onset:
                reason = 'audio_attack_unresolved'
            elif native is None:
                gates = [gate for gate in note.get('gate_observations', [])
                         if gate.get('sample_host_seconds') is not None
                         and -.04 <= gate['sample_host_seconds'] - onset['host_seconds'] <= .05]
                if any(gate.get('calibrating') for gate in gates):
                    reason = 'gate_calibrating_observed'
                elif gates and not any(gate.get('gate_open') for gate in gates):
                    reason = 'gate_closed_observed'
                else:
                    reason = 'no_onset_in_window'
            elif not note['confirmed_midi']:
                reason = 'onset_without_confirmed_pitch'
            elif not confirmation:
                reason = 'different_pitch_observed'
            elif decision > note['deadline_host_seconds']:
                reason = 'confirmation_after_deadline'
            elif received is None:
                reason = 'confirmation_delivery_unobserved'
            elif received > note['deadline_usec']:
                reason = 'delivery_after_deadline'
            elif assigned_elsewhere:
                reason = 'onset_assigned_other_target'
            elif native.get('unresolved_judgments'):
                reason = 'judgment_assignment_uncertain'
            elif gp:
                reason = 'gp_judgment_unverified'
            else:
                reason = 'confirmed_pitch_but_miss'
            note['reason'] = reason
            note['evidence'] = (reason_text or {}).get(reason, reason)
        if reason in {'not_reached', 'manual_skip'}:
            attribution = reason
        elif not review.get('clock_ready'):
            attribution = 'clock_unmapped'
        elif review.get('capture_gap'):
            attribution = 'recording_gap'
        elif review.get('invalid_audio'):
            attribution = 'invalid_audio'
        elif not review.get('available'):
            attribution = 'incomplete_recording'
        elif continuation:
            attribution = 'continuation_unverified'
        elif reason == 'outside_input_window' and (gp or onset and abs(review['onset_delta_ms']) <= hit_window_ms):
            attribution = 'outside_input_window'
        elif gp_unverified:
            attribution = 'gp_evidence_unverified'
        elif reason == 'gp_judgment_unverified':
            attribution = 'gp_judgment_unverified'
        elif reason == 'hit':
            attribution = 'agreement' if correct else 'offline_live_disagree'
        elif review.get('quiet_audio') and not onset:
            attribution = 'quiet_input'
        elif pitch.get('clear') and not correct and abs(review['onset_delta_ms']) > hit_window_ms:
            attribution = 'unmatched_audio'
        elif pitch.get('clear') and not correct:
            attribution = 'octave_ambiguous' if abs(pitch['midi'] - note['expected_midi']) % 12 == 0 else 'suspected_wrong_note'
        elif correct and abs(review['onset_delta_ms']) > hit_window_ms:
            attribution = 'suspected_timing'
        elif correct:
            attribution = {'gate_calibrating_observed': 'suspected_gate_rejection',
                           'gate_closed_observed': 'suspected_gate_rejection',
                           'no_pitch_telemetry': 'suspected_onset_miss',
                           'no_onset_in_window': 'suspected_onset_miss',
                           'onset_without_confirmed_pitch': 'suspected_pitch_unconfirmed',
                           'different_pitch_observed': 'suspected_pitch_mismatch',
                           'confirmation_after_deadline': 'late_confirmation',
                           'delivery_after_deadline': 'late_delivery',
                           'confirmation_delivery_unobserved': 'delivery_unobserved',
                           'onset_assigned_other_target': 'suspected_target_assignment',
                           'judgment_assignment_uncertain': 'uncertain_target_assignment',
                           'confirmed_pitch_but_miss': 'suspected_judgment'}.get(reason, 'inconclusive')
        else:
            attribution = 'inconclusive'
        note['attribution'] = attribution
        note['attribution_evidence'] = ATTRIBUTION_TEXT[attribution]
        if attribution == 'suspected_target_assignment':
            targets = ', '.join(str(judge['id'] + 1) for judge in assigned_elsewhere)
            inferred = any(judge['inferred'] for judge in assigned_elsewhere)
            note['attribution_evidence'] += f'（目标 {targets}；' + ('依据首次接收同批推断，非起音ID真值）' if inferred else '由记录中的起音身份关联）')
        counts[attribution] += 1
    game['attribution_counts'] = dict(counts)
    for rhythm, group in game['groups'].items():
        group['reasons'] = dict(Counter(note['reason'] for note in game['notes'] if note['rhythm'] == rhythm))
