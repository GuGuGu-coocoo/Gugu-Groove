/** Guitar Pro → finite gameplay charts and full, per-track SMF backing.
 * Parsing and repeat/effect playback belong to alphaTab (MPL-2.0), not this tool.
 * Node runs only while importing a changed file; Godot consumes the cache.
 */
import fs from 'node:fs';
import path from 'node:path';
import { createHash } from 'node:crypto';
import { fileURLToPath } from 'node:url';
import * as alphaTab from '../../runtime/alphatab/alphaTab.mjs';
import { modelNotation, attachNotation, modelLeftHandFingering } from './score_notation.mjs';

export const IMPORT_VERSION = 'gp-1.8.4-v17';
export const PPQN = 960;
const MAX_EVENTS = 500000;
const MAX_PLAYBACK_BARS = 16000;
const MAX_BYTES = 16 * 1024 * 1024;
const MT = alphaTab.midi.MidiEventType;
const { ArpeggioDown, ArpeggioUp, BrushDown, BrushUp } = alphaTab.model.BrushType;

class BoundedGenerator extends alphaTab.midi.MidiFileGenerator {
    playedBars = 0;
    sourceNotes = [];
    currentBarStart = 0;
    noteDurationTicks = null;
    letRingDurationTicks = null;
    releaseDurationTicks = null;
    performedDurationTicks = null;
    // Resolve ties before emitting MIDI, using the same bounded repeat/jump
    // traversal as generation. Most scores have no ties into alternate endings.
    prepareEndingTies(score, ties) {
        if (!ties?.size) return;
        this.endingTies = ties;
        this.order = [];
        alphaTab.midi.MidiFileGenerator._playThroughSong(score, [], false, bar => {
            if (this.order.length >= MAX_PLAYBACK_BARS) throw new Error('TOO_MANY_EVENTS');
            this.order.push(bar.index);
        }, () => {}, () => {});
    }
    _tieDestination(note) {
        const endings = this.endingTies?.get(note);
        if (!endings) return note.tieDestination;
        // Recursive duration queries can start earlier in the tied chain.
        const offset = note.beat.voice.bar.index - this.order[this.playedBars - 1];
        return endings.get(this.order[this.playedBars + offset]) ?? null;
    }
    _notePlayDuration(note, beatDuration) {
        const duration = this.noteDurationTicks?.(note);
        if (duration === undefined || duration === null || note.beat.playbackDuration <= 0) return beatDuration;
        // MusicXML permits different releases inside a chord. Keep each
        // source duration while applying the generator's swing timing ratio.
        return duration * beatDuration / note.beat.playbackDuration;
    }
    _swingTiming(beat) {
        if (!this.noteDurationTicks || !this._settings.player.playTripletFeel ||
            beat.voice.bar.masterBar.tripletFeel === alphaTab.model.TripletFeel.NoTripletFeel) return null;
        const timing = alphaTab.midi.MidiFileGenerator._calculateTripletFeelInfo;
        const first = timing(beat.playbackStart, beat.playbackDuration, beat);
        if (first) return { offset: 0, duration: first.firstBeatDuration };
        const prev = beat.previousBeat;
        const pair = prev && timing(prev.playbackStart, prev.playbackDuration, prev);
        return pair ? { offset: -pair.secondBeatStartOffset, duration: pair.secondBeatDuration } : null;
    }
    _getNoteDuration(note, beatDuration, tempo) {
        // Recursive tie calls receive straight durations, even though the
        // actual MusicXML attacks have already been swung by the generator.
        const timing = note.isTieDestination || note.isTieOrigin ? this._swingTiming(note.beat) : null;
        const played = this._notePlayDuration(note, timing?.duration ?? beatDuration);
        const result = super._getNoteDuration(note, played, tempo);
        if (this.endingTies?.has(note)) {
            // Written offsets include skipped endings. Count just the actual
            // continuation, or end at the barline for an untied alternative.
            const end = this._tieDestination(note);
            const tail = end ? this._getNoteDuration(end, end.beat.playbackDuration, tempo).untilTieOrSlideEnd : 0;
            result.letRingEnd = result.untilTieOrSlideEnd = result.noteOnly + tail;
        } else if (note.tieDestination && !note.isDead && !note.isPalmMute && !note.isStaccato) {
            // alphaTab subtracts written beat starts. Include the change in
            // swing offset between these two heads without closing written gaps.
            const end = this._swingTiming(note.tieDestination.beat);
            const offset = (end?.offset ?? 0) - (timing?.offset ?? 0);
            result.untilTieOrSlideEnd += offset;
            result.letRingEnd += offset;
        }
        const ringTicks = this.letRingDurationTicks?.(note);
        if (ringTicks !== undefined && ringTicks !== null) {
            // MusicXML can explicitly bound a ringing passage. Extend its
            // sound/target together; _notePlayDuration remains written rhythm.
            const duration = ringTicks * beatDuration / note.beat.playbackDuration;
            result.noteOnly = duration;
            result.untilTieOrSlideEnd = Math.max(result.untilTieOrSlideEnd, duration);
            result.letRingEnd = duration;
        }
        const performedTicks = this.performedDurationTicks?.(note);
        if (performedTicks !== undefined && note.beat.playbackDuration > 0) {
            // A held finger can be silent once that string plays a new fret.
            // Keep the source rhythm and ties for engraving, but bound both
            // the MIDI note and the duration graded by the game.
            const duration = performedTicks * beatDuration / note.beat.playbackDuration;
            result.noteOnly = duration;
            result.untilTieOrSlideEnd = duration;
            result.letRingEnd = duration;
        }
        const releaseTicks = this.releaseDurationTicks?.(note);
        if (releaseTicks !== undefined && note.beat.playbackDuration > 0) {
            // MusicXML release changes backing NoteOff without extending the practice target.
            const duration = releaseTicks * beatDuration / note.beat.playbackDuration;
            result.letRingEnd = Math.max(result.letRingEnd, duration);
        }
        return result;
    }
    _generateMasterBar(...args) {
        if (++this.playedBars > MAX_PLAYBACK_BARS) throw new Error('TOO_MANY_EVENTS');
        this.currentBarStart = args[2];
        super._generateMasterBar(...args);
    }
    _generateBeat(beat, ...args) {
        // Whammy and beat vibrato affect the entire chord, while per-note
        // bends remain attached to their own source note.
        const shared = [];
        const first = this.sourceNotes.length;
        this._handler.beatBends = shared;
        try { super._generateBeat(beat, ...args); }
        finally { this._handler.beatBends = null; }
        for (let index = first; index < this.sourceNotes.length; index++) {
            const entry = this.sourceNotes[index];
            entry.curves.push(...shared.map(point => ({ tick: point.tick, midi: entry.midi + point.semitones })));
        }
    }
    _generateDeadSlap(beat, beatStart) {
        const staff = beat.voice.bar.staff;
        if (!staff.isPercussion && staff.tuning.length > 0 && staff.tuning.length <= 8) {
            // A dead slap has no pitched Note in GP. Represent the single
            // gesture as one unpitched rhythm target, not six open strings.
            const source = new alphaTab.model.Note();
            source.beat = beat;
            source.string = 1;
            source.fret = 0;
            source.isDead = true;
            if (this.sourceNotes.length >= MAX_EVENTS) throw new Error('TOO_MANY_EVENTS');
            this.sourceNotes.push({ source, start: beatStart + this._handler.tickShift,
                duration: PPQN / 16, beatDuration: beat.playbackDuration,
                group: `gp-track-${staff.track.index}@${beatStart + this._handler.tickShift}`,
                playbackBar: this.playedBars - 1, barStart: this.currentBarStart,
                curves: [], midi: source.calculateRealValue(true, true), generated: 'dead_slap' });
        }
        super._generateDeadSlap(beat, beatStart);
    }
    _generateNote(note, beatStart, beatDuration, tempo, brushInfo, rasgueadoInfo) {
        const brushOffset = !rasgueadoInfo && note.isStringed && note.string <= brushInfo.length ? brushInfo[note.string - 1] : 0;
        const duration = this._getNoteDuration(note, beatDuration, tempo).noteOnly;
        const entry = { source: note, tieDestination: this._tieDestination(note), start: beatStart + brushOffset + this._handler.tickShift,
            duration: Math.max(1, duration - brushOffset), beatDuration: this._notePlayDuration(note, beatDuration),
            group: `gp-track-${note.beat.voice.bar.staff.track.index}@${beatStart + this._handler.tickShift}`,
            playbackBar: this.playedBars - 1, barStart: this.currentBarStart,
            curves: [], midi: note.calculateRealValue(true, true) };
        if (this.sourceNotes.length >= MAX_EVENTS) throw new Error('TOO_MANY_EVENTS');
        this.sourceNotes.push(entry);
        this._handler.currentNote = entry;
        try { super._generateNote(note, beatStart, beatDuration, tempo, brushInfo, rasgueadoInfo); }
        finally { this._handler.currentNote = null; }
    }
}

class EventHandler extends alphaTab.midi.AlphaSynthMidiFileHandler {
    count = 0;
    currentNote = null;
    beatBends = null;
    playedNotes = [];
    check() {
        if (++this.count > MAX_EVENTS) throw new Error('TOO_MANY_EVENTS');
    }
    addNote(track, start, length, key, velocity, channel) {
        this.check();
        if (this.currentNote) this.playedNotes.push({ source: this.currentNote.source, occurrence: this.currentNote, track,
            start: start + this.tickShift, end: start + length + this.tickShift, midi: key });
        super.addNote(track, start, length, key, velocity, channel);
    }
    addRest(...args) { this.check(); super.addRest(...args); }
    addControlChange(...args) { this.check(); super.addControlChange(...args); }
    recordPitch(tick, key, value) {
        if (this.currentNote) this.currentNote.curves.push({ tick: tick + this.tickShift,
            midi: key + (value - 8192) / 512 }); // alphaTab uses a 16-semitone bend range.
    }
    addNoteBend(track, tick, channel, key, value) {
        this.check();
        this.recordPitch(tick, key, value);
        // SMF1 mode is always used. Calling its base addNoteBend would apply
        // tickShift twice to grace-note scores in alphaTab 1.8.4.
        super.addBend(track, tick, channel, value);
    }
    addBend(track, tick, channel, value) {
        this.check();
        if (this.currentNote) this.recordPitch(tick, this.currentNote.midi, value);
        if (this.beatBends) this.beatBends.push({ tick: tick + this.tickShift, semitones: (value - 8192) / 512 });
        super.addBend(track, tick, channel, value);
    }
}

function techniqueFlags(note, tieDestination) {
    const beat = note.beat;
    const flags = [];
    const add = (value, name) => { if (value) flags.push(name); };
    add(note.hasBend, 'bend');
    add(note.slideInType, 'slide_in');
    add(note.slideOutType, 'slide_out');
    add(note.slideOutType === 2 || note.slideOrigin?.slideOutType === 2, 'legato_slide');
    add(note.slideOutType === 1 || note.slideOrigin?.slideOutType === 1, 'shift_slide');
    if (note.hammerPullOrigin) {
        flags.push(note.realValue >= note.hammerPullOrigin.realValue ? 'hammer_on' : 'pull_off');
    }
    if (note.hammerPullDestination) {
        const outgoing = note.hammerPullDestination.realValue >= note.realValue ? 'hammer_on' : 'pull_off';
        if (!flags.includes(outgoing)) flags.push(outgoing);
    }
    add(note.isTieDestination || tieDestination, 'tie');
    add(note.vibrato || beat.vibrato, 'vibrato');
    add(note.isPalmMute, 'palm_mute');
    add(note.isDead || beat.deadSlapped, 'dead_note');
    add(beat.deadSlapped, 'dead_slap');
    add(note.isHarmonic, 'harmonic');
    add(note.isLetRing, 'let_ring');
    add(note.isStaccato, 'staccato');
    add(note.isTrill, 'trill');
    add(beat.isTremolo, 'tremolo');
    add(note.isLeftHandTapped || beat.tap, 'tap');
    add(beat.slap, 'slap');
    add(beat.pop, 'pop');
    add(beat.hasRasgueado, 'rasgueado');
    add(beat.graceType, 'grace');
    add(beat.hasWhammyBar, 'whammy');
    add(note.ornament, 'ornament');
    return flags;
}

function sampleCurve(points, tick, fallback) {
    if (points.length === 0) return fallback;
    if (tick <= points[0].tick) return points[0].midi;
    for (let index = 1; index < points.length; index++) {
        if (tick <= points[index].tick) {
            const first = points[index - 1], second = points[index];
            const ratio = second.tick === first.tick ? 1 : (tick - first.tick) / (second.tick - first.tick);
            return first.midi + (second.midi - first.midi) * ratio;
        }
    }
    return points.at(-1).midi;
}

function pitchCurve(entry) {
    const note = entry.source;
    const inherited = note.bendOrigin?.bendPoints?.at(-1)?.value ?? 0;
    const fallback = entry.midi + inherited / 2;
    if (!entry.curves.length) return [{ beat: 0, midi: fallback }, { beat: entry.duration / PPQN, midi: fallback }];
    // Initial wheel reset and first bend/slide point may share a tick: the
    // final event at that tick is the audible/expected pitch.
    const atTick = new Map(entry.curves.map(point => [point.tick, point]));
    const points = [...atTick.values()].sort((a, b) => a.tick - b.tick);
    const curve = [{ beat: 0, midi: sampleCurve(points, entry.start, fallback) }];
    for (const point of points) {
        if (point.tick > entry.start && point.tick < entry.start + entry.duration) {
            const item = { beat: (point.tick - entry.start) / PPQN, midi: point.midi };
            if (curve.at(-1).beat === item.beat) curve[curve.length - 1] = item;
            else curve.push(item);
        }
    }
    curve.push({ beat: entry.duration / PPQN, midi: sampleCurve(points, entry.start + entry.duration, fallback) });
    return curve;
}

function sourceNote(entry, index, leftHandFingering, alternateFrets) {
    const note = entry.source, staff = note.beat.voice.bar.staff, beat = note.beat;
    const valid = !staff.isPercussion && note.isStringed && staff.tuning.length >= 1 && staff.tuning.length <= 8 &&
        note.string >= 1 && note.string <= staff.tuning.length && note.fret >= 0 && note.fret <= 36;
    const frets = valid && alternateFrets?.(note);
    const alternateMidis = frets ? Array.from(frets, fret => entry.midi + fret - note.fret)
        .filter(midi => midi >= 0 && midi <= 127) : null;
    // Build the common shape once. A spread in the middle of this large
    // literal turns every note into a dictionary, even without fingerings.
    const head = {
        id: `gp-track-${staff.track.index}-note-${index}`, source_note_id: note.id, staff_id: staff.index,
        source_bar_index: beat.voice.bar.index, playback_bar_index: entry.playbackBar,
        source_beat_index: beat.index, source_voice_index: beat.voice.index,
        attack_group: entry.group, beat: entry.start / PPQN,
        duration_beats: entry.duration / PPQN, source_duration_beats: entry.beatDuration / PPQN,
        midi: entry.midi, string: note.string - 1, fret: note.fret,
        open_midi: note.isStringed ? note.stringTuning - staff.transpositionPitch : null,
        capo: staff.capo, string_count: staff.tuning.length,
        attack_required: !note.isTieDestination && !note.isHammerPullDestination && note.slideOrigin?.slideOutType !== 2,
        tie_continuation: note.isTieDestination,
        pitch_required: !note.isDead && !beat.deadSlapped,
        judgeable: valid, techniques: techniqueFlags(note, entry.tieDestination), pitch_curve: pitchCurve(entry),
        pitch_curve_source: 'alphatab_playback',
        tie_origin_id: note.tieOrigin?.id ?? null, tie_destination_id: entry.tieDestination?.id ?? null,
        hammer_origin_id: note.hammerPullOrigin?.id ?? null, hammer_destination_id: note.hammerPullDestination?.id ?? null,
        slide_origin_id: note.slideOrigin?.id ?? null, slide_target_id: note.slideTarget?.id ?? null,
        slide_target_midi: note.slideTarget?.realValue ?? null,
        bend_points: (note.bendPoints || []).map(point => ({ offset: point.offset, semitones: point.value / 2 })),
        bend_type: note.bendType, bend_style: note.bendStyle,
        slide_in_type: note.slideInType, slide_out_type: note.slideOutType,
        harmonic_type: note.harmonicType, harmonic_value: note.harmonicValue,
        vibrato_type: note.vibrato || beat.vibrato,
        trill_midi: note.isTrill ? note.trillValue : null,
        chord_name: beat.chord?.name ?? '', chord_id: beat.chordId,
        grace_type: beat.graceType, brush_type: beat.brushType,
        whammy_points: (beat.whammyBarPoints || []).map(point => ({ offset: point.offset, semitones: point.value / 2 }))
    };
    if (alternateMidis?.length) head.alternate_midis = alternateMidis;
    Object.assign(head, leftHandFingering(note));
    if (entry.generated) head.generated_from = entry.generated;
    return head;
}

function instrumentMetadata(track) {
    const program = track.playbackInfo.program;
    const percussion = track.staves.some(staff => staff.isPercussion);
    const families = ['piano', 'chromatic_percussion', 'organ', 'guitar', 'bass', 'strings', 'ensemble', 'brass',
        'reed', 'pipe', 'synth_lead', 'synth_pad', 'synth_effects', 'ethnic', 'percussive', 'sound_effects'];
    return { program, percussion, family: percussion ? 'drums' : families[Math.floor(program / 8)] || 'unknown' };
}

function primaryStaff(staves) {
    return staves.filter(staff => staff.practice_note_count > 0)
        .sort((a, b) => b.string_count - a.string_count || b.practice_note_count - a.practice_note_count)[0] || staves[0];
}

function crossesWrittenRest(from, to, isWrittenRest) {
    let found = false;
    for (let beat = from.nextBeat; beat; beat = beat.nextBeat) {
        if (beat === to) return found;
        if (isWrittenRest(beat)) found = true;
    }
    return false;
}

// A tie holds one pitch. The conflict is an actual rest inside that written
// voice, independent of swing, another voice, or the expanded playback clock.
function assistedTieTargets(entries, eventsByHead, isWrittenRest, endingTies) {
    const assisted = new Map(), continuations = new Map();
    for (const entry of entries) {
        const note = entry.source;
        if (!note.tieOrigin && !entry.tieDestination) continue;
        const sounds = eventsByHead.get(entry) || [];
        let chain;
        if (note.tieOrigin) {
            chain = continuations.get(note);
            continuations.delete(note);
            // A new attack (including an ornament) interrupts the held sound.
            if (!chain || sounds.length || entry.midi !== chain.sound.midi) continue;
            const prior = chain.members.at(-1), previous = prior.source.beat;
            if (note.beat.voice.index !== previous.voice.index || note.beat.voice.bar.staff !== previous.voice.bar.staff) continue;
            // Rests in a skipped volta do not interrupt the played tie.
            const skippedEnding = endingTies?.has(prior.source) && entry.playbackBar === prior.playbackBar + 1 &&
                note.beat.voice.bar.index > previous.voice.bar.index + 1;
            if (!skippedEnding) chain.conflict ||= crossesWrittenRest(previous, note.beat, isWrittenRest);
        } else {
            if (sounds.length !== 1 || sounds[0].midi !== entry.midi) continue;
            chain = { members: [], sound: sounds[0], conflict: false };
        }
        chain.members.push(entry);
        if (entry.tieDestination) {
            continuations.set(entry.tieDestination, chain);
        } else if (chain.conflict && chain.sound.end >= entry.start + entry.duration) {
            for (const member of chain.members) assisted.set(member, { score_assist: true });
            assisted.get(chain.members[0]).score_assist_end_beat = chain.sound.end / PPQN;
        }
    }
    return assisted;
}

function gameTrack(track, barStarts, tempoMap, meterMap, lengthBeats, entries, eventsByHead,
    { isWrittenRest = beat => beat.isRest && !beat.isEmpty, leftHandFingering = modelLeftHandFingering, alternateFrets, endingTies }) {
    const latest = new Map();
    for (const entry of entries) {
        if (entry.source.isTieDestination && entry.curves.length === 0) {
            const origin = latest.get(entry.source.tieOrigin);
            if (origin) entry.curves = [...origin.curves];
        }
        latest.set(entry.source, entry);
    }
    const raw = entries.map((entry, index) => sourceNote(entry, index, leftHandFingering, alternateFrets));
    const assisted = assistedTieTargets(entries, eventsByHead, isWrittenRest, endingTies);
    const notes = [];
    let omittedSubdivisions = 0;
    for (let index = 0; index < entries.length; index++) {
        const entry = entries[index], source = entry.source;
        if (!raw[index].judgeable) {
            // GP drum numbers can be articulation indices. Use the actual GM key.
            if (source.beat.voice.bar.staff.isPercussion) {
                const articulation = track.percussionArticulations[source.percussionArticulation];
                raw[index].midi = articulation?.outputMidiNumber ?? eventsByHead.get(entry)?.[0]?.midi ?? raw[index].midi;
            }
            continue;
        }
        const head = assisted.has(entry) ? { ...raw[index], ...assisted.get(entry) } : raw[index];
        if (!source.isTrill && !source.beat.isTremolo && !source.beat.hasRasgueado && source.ornament === 0) { notes.push(head); continue; }
        const subdivisions = eventsByHead.get(entry) || [];
        if (!subdivisions.length) { notes.push(head); continue; }
        for (let subIndex = 0; subIndex < subdivisions.length; subIndex++) {
            const event = subdivisions[subIndex], duration = (event.end - event.start) / PPQN;
            const fret = head.fret + event.midi - head.midi;
            // Playback may generate a trill pitch outside the source string's
            // supported range. Do not feed an impossible fret to the game.
            if (fret < 0 || fret > 36) { omittedSubdivisions++; continue; }
            const subdivision = { ...head, id: `${head.id}-sub-${subIndex}`, source_head_id: head.id,
                beat: event.start / PPQN, duration_beats: duration, midi: event.midi,
                fret,
                attack_group: source.beat.hasRasgueado ? `${head.attack_group}-stroke-${subIndex}` : `gp-track-${track.index}@${event.start}`,
                attack_required: source.beat.isTremolo || source.beat.hasRasgueado || (subIndex === 0 && head.attack_required),
                tie_continuation: false,
                pitch_curve: [{ beat: 0, midi: event.midi }, { beat: duration, midi: event.midi }] };
            // One printed label belongs to the written head, not each sound
            // generated by a trill, tremolo or other playback ornament.
            if (subIndex > 0) {
                delete subdivision.left_hand_finger;
                delete subdivision.left_hand_finger_source;
                delete subdivision.left_hand_finger_placement;
            }
            notes.push(subdivision);
        }
    }
    raw.sort((a, b) => a.beat - b.beat || a.staff_id - b.staff_id || a.string - b.string);
    notes.sort((a, b) => a.beat - b.beat || a.staff_id - b.staff_id || a.string - b.string);
    const staves = track.staves.map(staff => {
        const own = raw.filter(note => note.staff_id === staff.index);
        return { staff_id: staff.index, string_count: staff.tuning.length,
            tuning: [...staff.tuning].reverse(), source_tuning: [...staff.tuning], capo: staff.capo,
            transposition_pitch: staff.transpositionPitch, percussion: staff.isPercussion,
            max_fret: own.reduce((maximum, note) => Math.max(maximum, note.fret), 0),
            source_note_count: own.length, practice_note_count: own.filter(note => note.judgeable).length };
    });
    const primary = primaryStaff(staves);
    const instrument = instrumentMetadata(track);
    const hasFingering = raw.some(note => note.string >= 0 && note.fret >= 0);
    const reason = notes.length ? '' : instrument.percussion ? 'PERCUSSION' : !hasFingering ? 'NO_FINGERING' : 'EMPTY';
    const groups = new Map();
    for (const note of notes) {
        const key = note.attack_group;
        if (!groups.has(key)) groups.set(key, []);
        groups.get(key).push(note);
    }
    const chords = [];
    for (const [id, members] of groups) {
        if (members.length > 1) chords.push({ id, beat: Math.min(...members.map(note => note.beat)),
            note_ids: members.map(note => note.id), midis: members.map(note => note.midi),
            name: members.find(note => note.chord_name)?.chord_name || '' });
    }
    const warnings = [];
    if (omittedSubdivisions) warnings.push({ code: 'OUTSIDE_FRETTED_RANGE', note_count: omittedSubdivisions,
        message: 'Generated ornament notes outside 0–36 frets remain in the backing; source heads remain in source_notes.' });
    const omitted = raw.filter(note => !note.judgeable && note.string >= 0 && note.fret >= 0);
    if (omitted.length) warnings.push({ code: 'OUTSIDE_FRETTED_RANGE', note_count: omitted.length,
        message: 'Notes outside 1–8 strings / 0–36 frets remain in source_notes and backing.' });
    return {
        id: `gp-track-${track.index}`, source_track_index: track.index,
        name: track.name || `Track ${track.index + 1}`, program: track.playbackInfo.program,
        instrument, percussion: instrument.percussion,
        role: notes.length ? 'practice' : 'backing', notes, source_notes: raw, chords,
        bpm: tempoMap[0].bpm, tempo_map: tempoMap, meter_map: meterMap, bar_starts: barStarts,
        beats_per_bar: meterMap[0].numerator,
        quarter_beats_per_bar: meterMap[0].numerator * 4 / meterMap[0].denominator,
        length_beats: lengthBeats, note_count: notes.length, source_note_count: raw.length,
        playable: notes.length > 0, reason_code: reason, reason,
        techniques: [...new Set(notes.flatMap(note => note.techniques))],
        string_count: Math.max(0, ...staves.filter(staff => staff.practice_note_count > 0).map(staff => staff.string_count)),
        tuning: primary?.tuning ?? [], source_tuning: primary?.source_tuning ?? [], capo: primary?.capo ?? 0,
        max_fret: notes.reduce((maximum, note) => Math.max(maximum, note.fret), 0), staves, warnings,
        first_note_beat: notes[0]?.beat ?? -1,
        preview_start_beat: Math.max(0, (notes[0]?.beat ?? 0) - 4)
    };
}

// Keep the written bar order while using the actual practice targets (including
// ornament subdivisions). Playback timing can swing or brush a notated chord.
function scoreBars(track, playbackBars, game, { writtenSignatures = guitarProSignatures, writtenPitch,
    noteDurationTicks, writtenGrace, restStep, isHiddenRest = () => false }, sourceEntries) {
    const primary = primaryStaff(game.staves);
    if (!primary) return [];
    // Keep written accompaniment independent of guitar target eligibility.
    const printedNotes = game.playable ? game.notes : game.source_notes;
    const firstPass = new Map();
    playbackBars.forEach(({ masterBar }, index) => {
        if (!firstPass.has(masterBar.index)) firstPass.set(masterBar.index, index);
    });
    const notationStaff = track.staves[primary.staff_id];
    const written = track.score.masterBars.map(bar => ({
        number: bar.index + 1, length_beats: bar.calculateDuration(true) / PPQN,
        ...(bar.isAnacrusis ? { pickup: true } : {}),
        numerator: bar.timeSignatureNumerator, denominator: bar.timeSignatureDenominator,
        repeat_start: bar.isRepeatStart, repeat_count: bar.repeatCount,
        alternate_endings: bar.alternateEndings, events: []
    }));
    const sourceNotes = new Map();
    for (const staff of track.staves) for (const bar of staff.bars) for (const voice of bar.voices) {
        for (const beat of voice.beats) for (const note of beat.notes) sourceNotes.set(note.id, note);
    }
    for (const entry of sourceEntries) if (entry.generated) sourceNotes.set(entry.source.id, entry.source);
    const heads = new Map(game.source_notes.map(note => [note.id, note]));
    const chords = written.map(() => new Map());
    const sourceStaves = written.map(() => new Map());
    function rhythm(beat) {
        return { denominator: beat.duration, dots: beat.dots,
            tuplet_numerator: beat.tupletNumerator, tuplet_denominator: beat.tupletDenominator };
    }
    for (const [noteIndex, note] of printedNotes.entries()) {
        const barIndex = playbackBars[note.playback_bar_index].masterBar.index;
        if (firstPass.get(barIndex) !== note.playback_bar_index) continue;
        const source = sourceNotes.get(note.source_note_id), beat = source.beat;
        const voice = beat.voice, bar = voice.bar;
        // A simile bar borrows the indicated source measure's notes and rests.
        sourceStaves[barIndex].set(bar.staff.index, bar);
        const sourceDuration = noteDurationTicks?.(source) ?? beat.displayDuration;
        let position = beat.displayStart / PPQN, duration = sourceDuration / PPQN;
        if (note.source_head_id) {
            const head = heads.get(note.source_head_id);
            const scale = duration / head.source_duration_beats;
            position += (note.beat - head.beat) * scale;
            duration = note.duration_beats * scale;
        }
        const key = `${beat.id}@${position}/${duration}`;
        let event = chords[barIndex].get(key);
        if (!event) {
            event = { beat: position, duration_beats: duration, voice: voice.index,
                staff: bar.staff.index, notes: [] };
            if (!note.source_head_id && sourceDuration === beat.displayDuration) Object.assign(event, rhythm(beat));
            if (beat.graceType && beat.graceGroup) event.grace_before = beat.graceGroup.beats.length - beat.graceIndex;
            if (beat.graceType) {
                Object.assign(event, writtenGrace?.(beat) ?? { grace_type: beat.graceType,
                    grace_slash: beat.graceType === alphaTab.model.GraceType.BeforeBeat });
                const first = beat.graceGroup?.beats[0] ?? beat;
                event.grace_group = `${bar.staff.index}/${voice.index}/${first.voice.bar.index}/${first.index}`;
            }
            chords[barIndex].set(key, event);
            written[barIndex].events.push(event);
        }
        // MusicXML supplies the actual printed mark (including hidden marks) separately.
        const nativeBrush = !writtenPitch && !note.source_head_id && beat.notes.length > 1;
        const nativeArpeggio = nativeBrush && (beat.brushType === ArpeggioUp || beat.brushType === ArpeggioDown);
        const nativeStrum = nativeBrush && (beat.brushType === BrushDown || beat.brushType === BrushUp);
        event.notes.push({ note_index: noteIndex, midi: note.midi, string: note.string, fret: note.fret,
            pitch_required: note.pitch_required, techniques: note.techniques,
            ...(source.guguAuthoredBend ? { bend_points: note.bend_points } : {}),
            ...(nativeArpeggio ? { written_arpeggio: true } : {}),
            ...(nativeStrum ? { written_strum: beat.brushType === BrushDown ? 'down' : 'up' } : {}),
            ...(note.left_hand_finger !== undefined ? { left_hand_finger: note.left_hand_finger,
                left_hand_finger_source: note.left_hand_finger_source } : {}),
            ...(note.left_hand_finger_placement ? { left_hand_finger_placement: note.left_hand_finger_placement } : {}),
            ...writtenPitch?.(source, note.midi),
            tie_in: source.isTieDestination, tie_out: source.isTieOrigin });
    }
    for (const [index, measure] of written.entries()) {
        let hasHiddenRest = false;
        for (const staff of track.staves) {
            if (game.playable && (staff.isPercussion || !staff.tuning.length)) continue;
            const bar = sourceStaves[index].get(staff.index) ?? staff.bars[index];
            for (const voice of bar?.voices ?? []) {
                if (voice.isEmpty) continue;
                for (const beat of voice.beats) {
                    if (isHiddenRest(beat)) {
                        hasHiddenRest = true;
                        continue;
                    }
                    if (!beat.isRest || beat.isEmpty) continue;
                    const position = restStep?.(beat);
                    measure.events.push({ beat: beat.displayStart / PPQN, duration_beats: beat.displayDuration / PPQN,
                        ...rhythm(beat), voice: voice.index, staff: staff.index, notes: [],
                        ...(position === undefined ? {} : { rest_step: position }) });
                }
            }
        }
        // A merged fretted part can outlast its primary staff.
        const notationBar = notationStaff.bars[index] ?? track.staves[measure.events[0]?.staff]?.bars[index];
        if (notationBar) {
            Object.assign(measure, writtenSignatures(notationBar));
            // A combined part can have an independently written second staff.
            const isRepeat = bar => bar?.simileMark === alphaTab.model.SimileMark.Simple || bar?.paperRepeat;
            if (isRepeat(notationBar) && measure.events.every(event => isRepeat(track.staves[event.staff]?.bars[index])))
                measure.paper_repeat = true;
        }
        if (!measure.events.length) {
            if (hasHiddenRest) measure.hide_default_rest = true;
            else measure.events.push({ beat: 0, duration_beats: measure.length_beats, voice: 0, notes: [] });
        }
        measure.events.sort((a, b) => a.beat - b.beat || (b.grace_before || 0) - (a.grace_before || 0) || a.voice - b.voice);
    }
    return written;
}

function cloneEvent(event, channelMap = null, track = 0) {
    const copy = Object.assign(Object.create(Object.getPrototypeOf(event)), event);
    copy.track = track;
    if (channelMap && typeof copy.channel === 'number') copy.channel = channelMap.get(copy.channel);
    return copy;
}

function writeMidi(file, filename) {
    // SMF stores integer delta ticks. Quantize absolute positions after sorting
    // so fractional sync points cannot accumulate truncation or reorder events.
    // These are export copies; gameplay and the author's sync map stay exact.
    for (const track of file.tracks) {
        for (const event of track.events) event.tick = Math.round(event.tick);
    }
    fs.writeFileSync(filename, file.toBinary());
}

function eventJson(event) {
    return { ...event, type_name: MT[event.type], beat: event.tick / PPQN };
}

function splitMidi(score, midi, endTick) {
    const parts = score.tracks.map(track => {
        const { primaryChannel, secondaryChannel } = track.playbackInfo;
        return {
            percussion: track.staves.some(staff => staff.isPercussion) || primaryChannel === 9,
            channels: new Set([primaryChannel, secondaryChannel]), events: []
        };
    });
    const clock = [];
    let lengthTicks = endTick, count = 0;
    // The generator maintains tick order within each track. Only clock
    // events from different tracks need to be merged on a common timeline.
    for (const track of midi.tracks) for (const event of track.events) {
        if (++count > MAX_EVENTS) throw new Error('TOO_MANY_EVENTS');
        if (event.type === MT.TimeSignature || event.type === MT.TempoChange) clock.push(event);
        else if (event.type !== MT.EndOfTrack) {
            if (event.type === MT.NoteOff) lengthTicks = Math.max(lengthTicks, event.tick);
            const part = parts[event.track];
            if (!part) continue;
            part.events.push(event);
            if (typeof event.channel === 'number') part.channels.add(event.channel);
        }
    }
    clock.sort((a, b) => a.tick - b.tick);
    return { parts, clock, lengthTicks };
}

function alignmentReference(score, bars, tickShift, playedNotes) {
    // Chord symbols may live on rests. Read the score, not just played notes,
    // and expand them in the exact same finite playback order as the MIDI.
    const chords = [];
    for (const bar of bars) {
        const changes = new Map();
        for (const track of score.tracks) {
            for (const staff of track.staves) {
                if (staff.isPercussion) continue;
                const sourceBar = staff.bars[bar.masterBar.index];
                for (const voice of sourceBar?.voices || []) {
                    for (const beat of voice.beats) {
                        if (!beat.chord?.name) continue;
                        const position = Math.max(0, beat.displayStart);
                        if (!changes.has(position)) changes.set(position, beat.chord.name);
                    }
                }
            }
        }
        for (const [position, label] of [...changes].sort((a, b) => a[0] - b[0])) {
            chords.push({ beat: (bar.start + tickShift + position) / PPQN, label });
        }
    }
    const notes = playedNotes.filter(event => !score.tracks[event.track].staves.some(staff => staff.isPercussion))
        .map(event => ({ beat: event.start / PPQN, duration_beats: (event.end - event.start) / PPQN,
            midi: event.midi, bass: Math.floor(score.tracks[event.track].playbackInfo.program / 8) === 4 }));
    return { version: 1, chords, notes };
}

function guitarProSignatures(bar) {
    const signature = { key_fifths: bar.keySignature, key_mode: bar.keySignatureType === alphaTab.model.KeySignatureType.Minor ? 'minor' : 'major' };
    const { timeSignatureCommon, timeSignatureNumerator: n, timeSignatureDenominator: d } = bar.masterBar;
    if (timeSignatureCommon && n === 4 && d === 4) signature.time_symbol = 'common';
    if (timeSignatureCommon && n === 2 && d === 2) signature.time_symbol = 'cut';
    return signature;
}

export function convertScore(score, inputPath, outputDirectory, notation = {}, { publishManifest = true } = {}) {
    if (score.tracks.length === 0 || score.masterBars.length === 0) throw new Error('EMPTY_SCORE');
    if (score.tracks.length > 128 || score.masterBars.length > MAX_PLAYBACK_BARS) throw new Error('TOO_MANY_EVENTS');
    const midi = new alphaTab.midi.MidiFile();
    midi.format = alphaTab.midi.MidiFileFormat.MultiTrack;
    const handler = new EventHandler(midi, true);
    const generator = new BoundedGenerator(score, new alphaTab.Settings(), handler);
    generator.noteDurationTicks = notation.noteDurationTicks ?? null;
    generator.letRingDurationTicks = notation.letRingDurationTicks ?? null;
    generator.releaseDurationTicks = notation.releaseDurationTicks ?? null;
    generator.performedDurationTicks = notation.performedDurationTicks ?? null;
    generator.prepareEndingTies(score, notation.endingTies);
    generator.generate();
    const bars = generator.tickLookup.masterBars;
    if (bars.length === 0) throw new Error('EMPTY_SCORE');
    // Do not use alphaTab 1.8.4 MidiFile.events for a multi-track file: its getter recurses.
    const { parts, clock, lengthTicks } = splitMidi(score, midi, bars.at(-1).end + midi.tickShift);
    let globalEvents = clock;
    const embedded = score.backingTrack?.rawAudioFile;
    // A structural edit can skip, revisit or insert time within one recording.
    // The editor retains its original clock separately. Do not re-time the
    // new score from the old GP sync points as well as moving the recording.
    const mapped = Number.isFinite(notation.nativeOffset);
    const nativeSync = embedded?.length && !mapped ? alphaTab.midi.MidiFileGenerator.generateSyncPoints(score) : [];
    const validSync = nativeSync.length > 1 && nativeSync[0].synthTick === 0 && nativeSync.every((point, index) =>
        Number.isFinite(point.syncTime) && Number.isFinite(point.syncBpm) && (point.syncBpm > 0 || index === nativeSync.length - 1) &&
        (!index || point.synthTick > nativeSync[index - 1].synthTick && point.syncTime > nativeSync[index - 1].syncTime));
    if (validSync) {
        // The author's embedded-audio map is stronger evidence than acoustic
        // matching. Put game notes and isolated MIDI on that exact same clock.
        globalEvents = globalEvents.filter(event => event.type !== MT.TempoChange);
        for (let index = 0; index < nativeSync.length; index++) {
            const point = nativeSync[index], next = nativeSync[index + 1];
            if (!next && point.syncBpm <= 0) continue; // End marker, not a tempo.
            const bpm = next ? 60000 * (next.synthTick - point.synthTick) / PPQN / (next.syncTime - point.syncTime) : point.syncBpm;
            globalEvents.push(new alphaTab.midi.TempoChangeEvent(point.synthTick, 60000000 / bpm));
        }
        globalEvents.sort((a, b) => a.tick - b.tick);
    }
    const tempoMap = [{ beat: 0, bpm: score.tempo }];
    for (const event of globalEvents) {
        if (event.type !== MT.TempoChange) continue;
        const entry = { beat: event.tick / PPQN, bpm: event.beatsPerMinute };
        if (tempoMap.at(-1).beat === entry.beat) tempoMap[tempoMap.length - 1] = entry;
        else if (tempoMap.at(-1).bpm !== entry.bpm) tempoMap.push(entry);
    }
    // The generator's playback order includes repeats, alternate endings, rests and
    // short pickup bars. Initial grace notes belong to the first playable measure.
    const barStarts = bars.map((bar, index) => index === 0 ? 0 : (bar.start + midi.tickShift) / PPQN);
    const meterMap = [];
    for (let index = 0; index < bars.length; index++) {
        const bar = bars[index];
        const entry = { beat: barStarts[index], numerator: bar.masterBar.timeSignatureNumerator,
            denominator: bar.masterBar.timeSignatureDenominator };
        if (!meterMap.length || meterMap.at(-1).numerator !== entry.numerator || meterMap.at(-1).denominator !== entry.denominator) meterMap.push(entry);
    }
    const lengthBeats = lengthTicks / PPQN;
    if (!Number.isFinite(lengthBeats) || lengthBeats <= 0) throw new Error('EMPTY_SCORE');
    // Keep generator order within a track (including repeated measures). A
    // played event belongs to one occurrence, not to every pass of its note.
    const sources = score.tracks.map(() => []);
    for (const entry of generator.sourceNotes) sources[entry.source.beat.voice.bar.staff.track.index].push(entry);
    const eventsByHead = new Map();
    for (const event of handler.playedNotes) {
        if (!eventsByHead.has(event.occurrence)) eventsByHead.set(event.occurrence, []);
        eventsByHead.get(event.occurrence).push(event);
    }
    const gameTracks = score.tracks.map(track => gameTrack(track, barStarts, tempoMap, meterMap, lengthBeats,
        sources[track.index], eventsByHead, notation));
    fs.mkdirSync(outputDirectory, { recursive: true });
    for (const track of score.tracks) {
        const game = gameTracks[track.index];
        // Display follows this exact playback route, including silent repeated
        // bars. Note-only source anchors cannot recover those occurrences.
        game.playback_bar_sources = bars.map(bar => bar.masterBar.index);
        game.score_bars = scoreBars(track, bars, game, notation, sources[track.index]);
        game.score_bpm = game.bpm;
        const written = modelNotation(track);
        attachNotation(game, notation.trackNotation?.(track, written) ?? written);
    }
    const backingTracks = [];
    const combined = new alphaTab.midi.MidiFile();
    combined.format = alphaTab.midi.MidiFileFormat.MultiTrack;
    for (const event of globalEvents) combined.addEvent(cloneEvent(event));
    const melodicChannels = Array.from({ length: 16 }, (_, i) => i).filter(i => i !== 9);
    let combinedChannelCount = 0;
    const combinedAvailable = parts.reduce((sum, part) => sum + (part.percussion ? 0 : part.channels.size), 0) <= melodicChannels.length;
    for (const track of score.tracks) {
        const info = track.playbackInfo;
        const { percussion, channels, events: ownEvents } = parts[track.index];
        const isolated = new alphaTab.midi.MidiFile();
        isolated.format = alphaTab.midi.MidiFileFormat.SingleTrack;
        const channelMap = new Map([...channels].map((channel, index) => [channel, percussion ? 9 : index]));
        // Generator suppresses repeated programs on shared channels. An isolated file
        // must still initialize its instrument even if another source track did it first.
        for (const channel of channels) {
            if (!ownEvents.some(event => event.type === MT.ProgramChange && event.tick === 0 && event.channel === channel)) {
                ownEvents.unshift(new alphaTab.midi.ProgramChangeEvent(track.index, 0, channel, info.program));
            }
        }
        for (const event of globalEvents) isolated.addEvent(cloneEvent(event, channelMap));
        for (const event of ownEvents) isolated.addEvent(cloneEvent(event, channelMap));
        isolated.addEvent(new alphaTab.midi.EndOfTrackEvent(0, lengthTicks));
        if (combinedAvailable) {
            const combinedMap = new Map();
            for (const channel of channels) combinedMap.set(channel, percussion ? 9 : melodicChannels[combinedChannelCount++]);
            for (const event of ownEvents) combined.addEvent(cloneEvent(event, combinedMap, track.index));
            combined.addEvent(new alphaTab.midi.EndOfTrackEvent(track.index, lengthTicks));
        }
        const midiPath = path.resolve(outputDirectory, `track_${track.index}.mid`);
        writeMidi(isolated, midiPath);
        const eventsPath = path.resolve(outputDirectory, `track_${track.index}.events.json`);
        fs.writeFileSync(eventsPath, JSON.stringify({ division: PPQN, length_beats: lengthBeats,
            tempo_map: tempoMap, events: isolated.tracks[0].events.map(eventJson) }));
        backingTracks.push({
            id: `gp-track-${track.index}`, source_track_index: track.index,
            name: track.name || `Track ${track.index + 1}`, program: info.program,
            instrument: gameTracks[track.index].instrument, role: gameTracks[track.index].role,
            string_count: gameTracks[track.index].string_count, max_fret: gameTracks[track.index].max_fret,
            capo: gameTracks[track.index].capo, staves: gameTracks[track.index].staves,
            channel: channelMap.get(info.primaryChannel), secondary_channel: channelMap.get(info.secondaryChannel),
            source_channel: info.primaryChannel, source_secondary_channel: info.secondaryChannel,
            percussion,
            volume: 1.0, pan: 0.5, source_volume: info.volume / 16, source_pan: info.balance / 16,
            muted: info.isMute, solo: info.isSolo, midi_path: midiPath, events_path: eventsPath,
            note_count: ownEvents.filter(event => event.type === MT.NoteOn).length,
            tuning: gameTracks[track.index].tuning, source_tuning: gameTracks[track.index].source_tuning
        });
    }
    const midiPath = combinedAvailable ? path.resolve(outputDirectory, 'all.mid') : '';
    if (combinedAvailable) writeMidi(combined, midiPath);
    const result = { ok: true, error: '', importer_version: IMPORT_VERSION, format: 'guitar_pro',
        path: inputPath, title: score.title || path.basename(inputPath, path.extname(inputPath)),
        artist: score.artist || '', copyright: score.copyright || '',
        composer: score.music || '', album: score.album || '', subtitle: score.subTitle || '',
        description: score.notices || '',
        tracks: gameTracks,
        backing: { tracks: backingTracks, midi_path: midiPath, bpm: tempoMap[0].bpm,
            tempo_map: tempoMap, meter_map: meterMap, length_beats: lengthBeats, division: PPQN,
            tick_shift: midi.tickShift, expanded_bar_count: bars.length,
            alignment_reference: alignmentReference(score, bars, midi.tickShift, handler.playedNotes),
            import_manifest: path.resolve(outputDirectory, 'song.json'),
            combined_midi_available: combinedAvailable,
            warnings: ['SMF1 pitch bends share MIDI channels; simultaneous independent bends may be approximated.',
                ...(!combinedAvailable ? ['Combined MIDI exceeds 16 channels; use the lossless per-track MIDI files.'] : [])] }
    };
    if (embedded?.length && (validSync || mapped)) {
        const audioPath = path.resolve(outputDirectory, 'embedded_backing.audio');
        fs.writeFileSync(audioPath, embedded);
        const offset = mapped ? notation.nativeOffset : nativeSync[0].syncTime / 1000;
        const sync = nativeSync.map(point => ({ beat: point.synthTick / PPQN, audio_seconds: point.syncTime / 1000 }));
        result.backing.external_audio = { path: audioPath, offset_seconds: offset, offset_mode: 'native',
            sha256: createHash('sha256').update(embedded).digest('hex'), sync_points: sync };
        for (const track of backingTracks) { track.muted = true; track.solo = false; }
        backingTracks.push({ id: 'embedded-audio', kind: 'audio_file', name: '音频伴奏', audio_path: audioPath,
            volume: 1, muted: false, solo: false, program: -1 });
    } else if (embedded?.length) {
        result.backing.warnings.push('Embedded recording has no valid author synchronization map; MIDI backing remains available.');
    }
    // Runtime cache is deliberately split: the manifest stays small enough to
    // scan/read at library time, while gameplay notes and notation are loaded
    // only for the selected track. source_notes stays in the import result for
    // notation but is not duplicated into the runtime cache.
    const trackSummaries = result.tracks.map((track, index) => {
        const chartFile = `track_${index}.notes.json`;
        const scoreFile = `track_${index}.score.json`;
        fs.writeFileSync(path.resolve(outputDirectory, chartFile), JSON.stringify(track.notes || []));
        fs.writeFileSync(path.resolve(outputDirectory, scoreFile), JSON.stringify({
            score_bars: track.score_bars || [],
            score_marks: track.score_marks || [],
            score_bpm: track.score_bpm ?? track.bpm
        }));
        const summary = { ...track };
        delete summary.notes;
        delete summary.source_notes;
        delete summary.score_bars;
        delete summary.score_marks;
        summary.chart_file = chartFile;
        summary.score_file = scoreFile;
        return summary;
    });
    if (publishManifest) {
        const manifest = { ...result, cache_directory: path.resolve(outputDirectory), tracks: trackSummaries };
        fs.writeFileSync(path.resolve(outputDirectory, 'song.json'), JSON.stringify(manifest));
    }
    return result;
}

export function importFile(inputPath, outputDirectory, nativeOffset = undefined) {
    if (fs.statSync(inputPath).size > MAX_BYTES) throw new Error('TOO_LARGE');
    const score = alphaTab.importer.ScoreLoader.loadScoreFromBytes(new Uint8Array(fs.readFileSync(inputPath)), new alphaTab.Settings());
    return convertScore(score, path.resolve(inputPath), path.resolve(outputDirectory), { nativeOffset });
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
    try {
        if (![4, 5].includes(process.argv.length)) throw new Error('USAGE: node import_guitar_pro.mjs INPUT OUTPUT_DIRECTORY');
        const result = importFile(process.argv[2], process.argv[3], Number(process.argv[4]));
        console.log(JSON.stringify({ ok: true, title: result.title, tracks: result.tracks.length,
            playable_tracks: result.tracks.filter(track => track.playable).length }));
    } catch (error) {
        console.error(JSON.stringify({ ok: false, error: String(error.message || error) }));
        process.exitCode = 1;
    }
}
