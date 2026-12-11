/** Relocate written string positions without losing native note records or their links. */

import { model } from '@coderline/alphatab';

export const stringRelations = ['tieOrigin', 'tieDestination', 'hammerPullOrigin', 'hammerPullDestination',
    'slideOrigin', 'slideTarget', 'effectSlurOrigin', 'effectSlurDestination', 'letRingDestination', 'palmMuteDestination'];
const invalid = () => Error('LEGACY_GP_PITCH');
const maxFret = 36;

export function legacyFingeringPlanner(score, nativeTarget, gracePartners = () => [], preservesGraceOrder = () => true) {
    const adjacency = new WeakMap();
    function neighbors(note) {
        if (!adjacency.has(note)) adjacency.set(note, new Set());
        return adjacency.get(note);
    }
    for (const track of score.tracks) for (const staff of track.staves) for (const bar of staff.bars)
        for (const voice of bar.voices) for (const beat of voice.beats) for (const note of beat.notes)
            for (const linked of [...stringRelations.map(relation => note[relation]), ...gracePartners(note)]) {
                if (!linked || linked === note) continue;
                neighbors(note).add(linked);
                neighbors(linked).add(note);
            }

    const cached = new WeakMap();
    function component(note) {
        if (cached.has(note)) return cached.get(note);
        const members = new Set([note]);
        for (const member of members) for (const neighbor of adjacency.get(member) ?? []) members.add(neighbor);
        const group = { size: members.size, shifts: new Map() };
        for (const member of members) cached.set(member, group);
        const staff = note.beat.voice.bar.staff;
        if (staff.isPercussion || !staff.tuning.length || staff.tuning.length > 7 || [...members].some(candidate =>
            candidate.beat.voice.bar.staff !== staff || !candidate.isStringed || candidate.isDead ||
            (candidate.beat.graceType && !gracePartners(candidate).length) ||
            (candidate.isTieDestination && !candidate.tieOrigin) || !nativeTarget(candidate))) return group;
        for (let shift = 1 - staff.tuning.length; shift < staff.tuning.length; shift++) {
            const targets = new Map();
            for (const member of members) {
                const string = member.string - 1 + shift;
                const tuning = staff.tuning[staff.tuning.length - 1 - string];
                if (tuning === undefined) break;
                const fret = member.realValueWithoutHarmonic - tuning - staff.capo + staff.transpositionPitch;
                const trillFret = member.isTrill ? member.trillValue - tuning - staff.capo : null;
                // Natural harmonics are tied to a string's open pitch and its physical node.
                if (!onFretboard(fret) || (member.isTrill && !onFretboard(trillFret)) ||
                        (member.harmonicType === model.HarmonicType.Natural && fret !== member.fret)) break;
                const occupied = member.beat.voice.bar.voices.some(voice => voice.beats.some(beat =>
                    beat.displayStart === member.beat.displayStart && beat.notes.some(other =>
                        other.string - 1 === string && !members.has(other))));
                if (occupied) break;
                targets.set(member, { string, fret, trillFret });
            }
            if (targets.size === members.size && (!shift || (preservesGraceOrder(targets) && retainsNativeLinks(targets))))
                group.shifts.set(shift, targets);
        }
        return group;
    }
    return {
        alternatives(note) {
            return [...component(note).shifts.values()].map(targets => {
                const { string, fret } = targets.get(note);
                return { string, fret };
            });
        },
        size: note => component(note).size,
        move: (note, string) => component(note).shifts.get(string - (note.string - 1)),
    };
}

const onFretboard = fret => Number.isInteger(fret) && fret >= 0 && fret <= maxFret;

export function preservesBinaryGraceOrder(targets, gracePartners) {
    for (const note of targets.keys()) {
        if (note.beat.graceType) continue;
        // A binary grace is embedded in its owner's record. Its performed
        // position follows native chord record order if several are present.
        const gracedTones = note.beat.notes.filter(tone => gracePartners.has(tone));
        const position = tone => targets.has(tone) ? targets.get(tone).string + 1 : tone.string;
        if (gracedTones.some((tone, i) => i > 0 && position(gracedTones[i - 1]) <= position(tone))) return false;
    }
    return true;
}

function retainsNativeLinks(targets) {
    // Reuse the pinned native reader's tie, slide and hammer resolver against
    // the proposed string mapping so the fret chooser never offers a rebound link.
    const projected = new WeakMap();
    function at(beat) {
        if (!beat) return null;
        if (!projected.has(beat)) {
            const positions = new Map(beat.notes.map(note => [targets.has(note) ? targets.get(note).string + 1 : note.string, note]));
            projected.set(beat, {
                voice: beat.voice,
                isRest: beat.isRest,
                absolutePlaybackStart: beat.absolutePlaybackStart,
                playbackDuration: beat.playbackDuration,
                get nextBeat() { return at(beat.nextBeat); },
                get previousBeat() { return at(beat.previousBeat); },
                getNoteOnString: string => positions.get(string),
                hasNoteOnString: string => positions.has(string),
            });
        }
        return projected.get(beat);
    }
    for (const [member, { string }] of targets) {
        const view = { ...member, beat: at(member.beat), string: string + 1, isStringed: true };
        if ((member.tieOrigin && model.Note.findTieOrigin(view) !== member.tieOrigin) ||
            (member.hammerPullDestination && model.Note.findHammerPullDestination(view) !== member.hammerPullDestination)) return false;
        if (member.slideTarget || member.letRingDestination || member.palmMuteDestination) {
            const next = model.Note.nextNoteOnSameLine(view);
            if ((member.slideTarget && next !== member.slideTarget) ||
                (member.letRingDestination && (next?.isLetRing ? next : member) !== member.letRingDestination) ||
                (member.palmMuteDestination && (next?.isPalmMute ? next : member) !== member.palmMuteDestination)) return false;
        }
        if (member.isLetRing && ringingDuration(view) !== ringingDuration(member)) return false;
    }
    return true;
}

export function ringingDuration(note) {
    if (!note.isLetRing || note.isPalmMute || note.isDead || note.isStaccato) return 0;
    const { beat } = note;
    const limit = beat.voice.bar.masterBar.calculateDuration();
    let duration = beat.playbackDuration;
    for (let next = beat.nextBeat; next && !next.isRest && !next.hasNoteOnString(note.string); next = next.nextBeat) {
        duration = next.absolutePlaybackStart - beat.absolutePlaybackStart + next.playbackDuration;
        if (duration >= limit) return limit;
    }
    return duration;
}

function noteBytes(bytes, note, records, major) {
    const range = records.get(note);
    if (!range) return undefined;
    const flags = bytes[range.noteStart];
    if (!(flags & 32)) return undefined;
    const aux = (flags & 1) && major < 5 ? 2 : 0;
    const dynamics = (flags & 16) ? 1 : 0;
    const fret = range.noteStart + 2 + aux + dynamics;
    const nativeTie = bytes[range.noteStart + 1] === 2;
    if (fret >= range.end || nativeTie !== note.isTieDestination || (!nativeTie && bytes[fret] !== note.fret)) return undefined;
    // Some authors store a zero or -1 in a tie destination; that bit of
    // spelling is distinct from its inherited sounding fret.
    const trill = range.payload.get('readTrill');
    if (note.isTrill && (trill?.length !== 2 || trill[0] !== note.trillFret)) return undefined;
    const grace = range.payload.get('readGrace');
    return { start: range.noteStart, end: range.end, fret, explicitFret: !nativeTie || bytes[fret] === note.fret,
        trillOffset: trill ? trill.byteOffset - bytes.byteOffset : undefined,
        graceOffset: grace ? grace.byteOffset - bytes.byteOffset : undefined };
}

function chordRecords(bytes, note, records, major) {
    const width = note.beat.voice.bar.staff.tuning.length;
    const chord = note.beat.notes.map(tone => ({ tone, ...noteBytes(bytes, tone, records, major) }));
    if (!chord.length || chord.some(({ start }) => start === undefined)) return undefined;
    const first = chord[0].start;
    const mask = chord.reduce((value, { tone }) => value | (1 << (6 - width + tone.string)), 0);
    if (bytes[first - 1] !== mask || chord.some(({ start, tone }, i) => i > 0 &&
            (start !== chord[i - 1].end || tone.string >= chord[i - 1].tone.string))) return undefined;
    return { first, end: chord.at(-1).end, width, chord };
}

export function nativeBinaryFingeringTarget(bytes, records, gracePartners, major) {
    const beats = new WeakMap();
    function find(note) {
        if (note.beat.graceType) {
            const owner = gracePartners.get(note);
            return owner && !owner.beat.graceType ? find(owner) : undefined;
        }
        if (records.get(note)?.payload.has('readGrace') && !gracePartners.has(note)) return undefined;
        if (!beats.has(note.beat)) beats.set(note.beat, chordRecords(bytes, note, records, major));
        return beats.get(note.beat);
    }
    return find;
}

export function nativeBinaryFingering(bytes, entries, nativeTarget, gracePartners) {
    const beats = new Map();
    for (const note of entries.keys()) {
        const chord = nativeTarget(note);
        if (!chord) throw invalid();
        beats.set(chord.first, chord);
    }
    const fragments = [];
    let cursor = 0;
    for (const { first, end, width, chord } of [...beats.values()].sort((a, b) => a.first - b.first)) {
        if (first - 1 < cursor) throw invalid();
        const target = chord.map(item => ({ ...item, string: entries.get(item.tone)?.string ?? item.tone.string - 1 }));
        target.sort((a, b) => b.string - a.string);
        const mask = target.reduce((value, { string }) => value | (1 << (7 - width + string)), 0);
        fragments.push(bytes.subarray(cursor, first - 1), Buffer.from([mask]));
        for (const item of target) {
            const original = bytes.subarray(item.start, item.end);
            const changed = entries.get(item.tone);
            if (!changed) fragments.push(original);
            else {
                const updated = Buffer.from(original);
                if (item.explicitFret) updated[item.fret - item.start] = changed.fret;
                if (item.trillOffset !== undefined) updated[item.trillOffset - item.start] = changed.trillFret;
                if (item.graceOffset !== undefined) {
                    const grace = entries.get(gracePartners.get(item.tone));
                    if (!grace) throw invalid();
                    updated[item.graceOffset - item.start] = grace.fret;
                }
                fragments.push(updated);
            }
        }
        cursor = end;
    }
    return Buffer.concat([...fragments, bytes.subarray(cursor)]);
}

export function nativeNoteBytes(bytes, note, records, major, normalizeFret) {
    const layout = noteBytes(bytes, note, records, major);
    if (!layout) return null;
    const source = bytes.subarray(layout.start, layout.end);
    if (!normalizeFret) return source.toString('hex');
    const normalized = Buffer.from(source);
    for (const offset of [layout.fret, layout.trillOffset, layout.graceOffset]) {
        if (offset !== undefined) normalized[offset - layout.start] = 255;
    }
    return normalized.toString('hex');
}
