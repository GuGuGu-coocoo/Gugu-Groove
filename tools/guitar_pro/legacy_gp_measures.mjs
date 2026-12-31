/** Structural splices over byte ranges verified by the pinned GP3–5 decoder. */
import { model } from '../../runtime/alphatab/alphaTab.mjs';
const unsupported = () => Error('LEGACY_GP_STRUCTURE');

export function bindLegacyMeasures(reader) {
    const layout = { masters: [], bars: [], directions: [], trackNames: [], tracks: [], trackBars: [] };
    observe(reader, 'readMasterBars', function(before) {
        layout.countOffset = before - 8;
    });
    observe(reader, 'readMasterBar', function(from, to) {
        layout.masters.push({ from, to });
    });
    observe(reader, 'readBar', function(from, to, [track]) {
        const bar = track.staves[0].bars.length - 1;
        (layout.trackBars[bar] ??= []).push({ from, to });
        if (track.index === 0) layout.bars.push({ from, to });
        else if (layout.bars[bar]?.to === from) layout.bars[bar].to = to;
        else throw unsupported();
    });
    observe(reader, 'readTrack', function(from, to) {
        if (to - from < 42) throw unsupported();
        layout.trackNames.push(from + 1);
        layout.tracks.push({ from, to });
    });
    observe(reader, 'readPlaybackInfos', function(from, to) {
        if (to - from !== 64 * 12) throw unsupported();
        layout.playback = from;
    });
    observe(reader, '_readDirection', function(from, to, [type]) {
        if (to - from !== 2) throw unsupported();
        layout.directions.push({ from, type });
    });
    observe(reader, 'readLyrics', function(from, to) {
        layout.lyrics = { track: from, from: from + 4, to, lines: this._lyrics };
    });
    return layout;
}

function observe(reader, name, capture) {
    const original = reader[name];
    reader[name] = function(...args) {
        const from = this.data.position;
        const result = original.apply(this, args);
        capture.call(this, from, this.data.position, args);
        return result;
    };
}

function bytes16(value) {
    const bytes = Buffer.alloc(2);
    bytes.writeInt16LE(value);
    return bytes;
}

function bytes32(value) {
    const bytes = Buffer.alloc(4);
    bytes.writeInt32LE(value);
    return bytes;
}

export function remapMeasure(index, measure, insert) {
    if (!insert && index === measure) return -1;
    return index < measure ? index : index + (insert ? 1 : -1);
}

export function validateMeasureOperation(score, bar, insert) {
    if (!Number.isInteger(bar) || bar < 0 || bar >= score.masterBars.length || (!insert && score.masterBars.length === 1) ||
            (insert && score.masterBars.length >= 1000)) throw unsupported();
}

export function measureRests(master, respectPickup = false) {
    let units = respectPickup && master.isAnacrusis ? master.calculateDuration() / 60
        : 64 * master.timeSignatureNumerator / master.timeSignatureDenominator;
    if (!Number.isInteger(units) || units < 1 || units > 64 * 16) throw unsupported();
    const rests = [];
    while (units > 0) {
        const power = Math.min(6, Math.floor(Math.log2(units)));
        rests.push(4 - power);
        units -= 2 ** power;
    }
    return rests;
}

export function blankTrackBar(major, master, respectPickup = false) {
    const rests = measureRests(master, respectPickup);
    const beats = rests.map(code => Buffer.from(major === 5 ? [64, 2, code, 0, 0, 0] : [64, 2, code, 0]));
    const voice = Buffer.concat([bytes32(beats.length), ...beats]);
    // GP5 stores an explicit empty beat in voice two so its adjacent
    // nonempty second voices still have a voice to chain to.
    const emptyVoice = Buffer.from([1, 0, 0, 0, 64, 0, 0, 0, 0, 0]);
    return major === 5 ? Buffer.concat([Buffer.from([0]), voice, emptyVoice]) : voice;
}

function shiftLyrics(bytes, lyrics, remap, score, bar, insert) {
    const edits = [];
    if (!lyrics) return edits;
    const staff = score.tracks[bytes.readInt32LE(lyrics.track) - 1]?.staves[0];
    let from = lyrics.from;
    for (let line = 0; line < 5; line++) {
        if (from < 0 || from + 8 > lyrics.to) throw unsupported();
        const original = bytes.readInt32LE(from);
        const length = bytes.readInt32LE(from + 4);
        if (length < 0 || from + 8 + length > lyrics.to) throw unsupported();
        if (length && original > 0) {
            const next = remap(original - 1);
            if (!insert && original - 1 <= bar && staff) {
                // Keep the original encoding, line breaks and every untouched
                // syllable. Re-read validation compares the assigned lyrics.
                const assigned = part => part.voices[0].beats.filter(beat => beat.lyrics?.[line]).length;
                const removed = assigned(staff.bars[bar]);
                if (removed) {
                    const first = staff.bars.slice(original - 1, bar).reduce((sum, part) => sum + assigned(part), 0);
                    const raw = bytes.subarray(from + 8, from + 8 + length);
                    const words = [...raw.toString('latin1').matchAll(/[^ \r\n\t]+/g)];
                    if (words.length !== lyrics.lines[line].chunks.length || first + removed > words.length) throw unsupported();
                    const content = Buffer.concat([raw.subarray(0, words[first].index),
                        raw.subarray(words[first + removed]?.index ?? raw.length)]);
                    edits.push({ from: from + 4, to: from + 8 + length, value: Buffer.concat([bytes32(content.length), content]) });
                }
            }
            if (next >= 0 && next !== original - 1) edits.push({ from, to: from + 4, value: bytes32(next + 1) });
        }
        from += 8 + length;
    }
    if (from !== lyrics.to) throw unsupported();
    return edits;
}

// Keep the positions and type of all unrelated signs. A deleted start
// moves forward, a closing mark moves back, a one-bar loop disappears.
export function navigationAfterDelete(score, bar) {
    const bars = score.masterBars;
    const current = bars[bar];
    const before = bars[bar - 1], after = bars[bar + 1];
    const relocated = new Map();
    function assign(owner, key, value) {
        if (!owner || !value || owner[key]) return;
        if (!relocated.has(owner.index)) relocated.set(owner.index, {});
        relocated.get(owner.index)[key] = value;
    }
    if (!current.repeatCount) {
        assign(after, 'isRepeatStart', current.isRepeatStart);
        if (!after?.isRepeatStart) assign(after, 'alternateEndings', current.alternateEndings);
    } else if (!current.isRepeatStart) assign(before, 'repeatCount', current.repeatCount);
    assign(after, 'section', current.section);
    assign(before, 'isDoubleBar', current.isDoubleBar);
    const jump = type => type >= model.Direction.JumpDaCapo && type <= model.Direction.JumpDalSegnoSegnoAlFine;
    const removed = new Set();
    for (const type of current.directions ?? []) {
        const owner = type >= model.Direction.TargetSegno && type <= model.Direction.TargetDoubleCoda ? after : before;
        if (!owner || (jump(type) && [...owner.directions ?? []].some(jump))) {
            if (!bars.some(b => b !== current && b.directions?.has(type))) removed.add(model.Direction[type]);
            continue;
        }
        if (!relocated.has(owner.index)) relocated.set(owner.index, {});
        const change = relocated.get(owner.index);
        (change.directions ??= new Set(owner.directions)).add(type);
    }
    if (removed.size) {
        for (const master of bars) {
            if (master === current) continue;
            const signs = relocated.get(master.index)?.directions ?? master.directions;
            if (!signs) continue;
            const retained = [...signs].filter(type => {
                const name = model.Direction[type];
                if (!name.startsWith('Jump')) return true;
                const [home, end] = name.replace(/^JumpDal?/, '').split('Al');
                return !removed.has('Target' + home) && !removed.has('Target' + end) && !removed.has('JumpDa' + end);
            });
            if (retained.length !== signs.size) relocated.set(master.index, { ...relocated.get(master.index),
                directions: retained.length ? new Set(retained) : null });
        }
    }
    return relocated;
}

// GP3–5 headers omit fields inherited from the previous bar. Reassemble only
// neighbouring headers, carrying the original section bytes and GP5 beaming.
function masterFields(bytes, span, major) {
    let pos = span.from;
    const flags = bytes[pos++];
    const fields = new Map();
    for (const [flag, length] of [[1, 1], [2, 1], [4, 0], [8, 1], [16, major < 5 ? 1 : 0],
            [32, null], [64, 2], [128, 0]]) {
        if (!(flags & flag)) continue;
        const start = pos;
        pos += length ?? (8 + bytes.readInt32LE(pos));
        if (pos < start || pos > span.to) throw unsupported();
        fields.set(flag, bytes.subarray(start, pos));
    }
    const beams = major === 5 && (flags & 3) ? bytes.subarray(pos, pos + 4) : null;
    if (beams) pos += 4;
    if (span.to - pos !== (major === 5 ? 3 : 0)) throw unsupported();
    return { fields, beams, tail: Buffer.from(bytes.subarray(pos, span.to)) };
}

function encodeMaster({ fields, beams, tail }) {
    const flags = [...fields.keys()].sort((a, b) => a - b);
    return Buffer.concat([Buffer.from([flags.reduce((mask, flag) => mask | flag, 0)]),
        ...flags.map(flag => fields.get(flag)), beams ?? Buffer.alloc(0), tail]);
}

function carryMasterFields(source, target, change, inherit, major) {
    if (inherit) {
        for (const flag of [1, 2, 64]) {
            if (source.fields.has(flag) && !target.fields.has(flag)) target.fields.set(flag, source.fields.get(flag));
        }
        target.beams ??= source.beams;
    }
    for (const [field, flag] of [['isRepeatStart', 4], ['repeatCount', 8], ['alternateEndings', 16],
            ['section', 32], ['isDoubleBar', 128]]) {
        if (!change[field]) continue;
        if (source.fields.has(flag)) target.fields.set(flag, source.fields.get(flag));
        if (flag === 16 && major === 5) target.tail[0] = source.tail[0];
    }
    return encodeMaster(target);
}

export function spliceLegacyMeasure(bytes, score, layout, major, bar, insert) {
    validateMeasureOperation(score, bar, insert);
    const count = score.masterBars.length;
    if (layout.countOffset < 0 || bytes.readInt32LE(layout.countOffset) !== count ||
            layout.masters.length !== count || layout.bars.length !== count ||
            bytes.subarray(layout.end).some(value => value !== 0)) throw unsupported();
    const remap = index => remapMeasure(index, bar, insert);
    const edits = shiftLyrics(bytes, layout.lyrics, remap, score, bar, insert);
    const blank = Buffer.alloc(0);
    const master = layout.masters[bar];
    const parts = layout.bars[bar];
    const previous = score.masterBars[Math.max(0, bar - 1)];
    const previousFeel = bytes[layout.masters[previous.index].to - 2];
    if (insert && major === 5 && previousFeel > 2) throw unsupported();
    const source = masterFields(bytes, master, major);
    const moved = insert ? new Map() : navigationAfterDelete(score, bar);
    const empty = { fields: new Map(), beams: null, tail: major === 5 ? Buffer.from([0, previousFeel, 0]) : Buffer.alloc(0) };
    const blankMaster = carryMasterFields(source, empty, {}, bar === 0, major);
    if (!insert) {
        for (const at of [bar - 1, bar + 1]) {
            if (at < 0 || at >= count) continue;
            const span = layout.masters[at];
            const target = masterFields(bytes, span, major);
            const value = carryMasterFields(source, target, moved.get(at) ?? {}, at > bar, major);
            edits.push({ ...span, value });
        }
    }
    const blankParts = insert ? Buffer.concat(score.tracks.map(() => blankTrackBar(major, previous))) : blank;
    edits.push(
        { from: layout.countOffset, to: layout.countOffset + 4, value: bytes32(count + (insert ? 1 : -1)) },
        { from: master.from, to: insert ? master.from : master.to, value: insert ? blankMaster : blank },
        { from: parts.from, to: insert ? parts.from : parts.to, value: blankParts },
    );
    for (const { from, type } of layout.directions) {
        const index = bytes.readInt16LE(from) - 1;
        if (index < 0) continue;
        if (index >= count) throw unsupported();
        let next = remap(index);
        if (moved.has(index) && 'directions' in moved.get(index) && !moved.get(index).directions?.has(type)) {
            next = -2;
        } else if (next < 0) {
            const owner = [...moved].find(([, change]) => change.directions?.has(type));
            next = owner ? remap(owner[0]) : -2; // -1 is the native GP5 sentinel
        }
        if (next !== index) edits.push({ from, to: from + 2, value: bytes16(next + 1) });
    }
    const chunks = [];
    let cursor = 0;
    for (const edit of edits.sort((left, right) => left.from - right.from)) {
        if (edit.from < cursor || edit.to < edit.from || edit.to > bytes.length) throw unsupported();
        chunks.push(bytes.subarray(cursor, edit.from), edit.value);
        cursor = edit.to;
    }
    return Buffer.concat([...chunks, bytes.subarray(cursor)]);
}

export function validateMeasureRoundtrip(before, after, bar, insert, sourceBytes, resultBytes) {
    if (after.score.masterBars.length !== before.score.masterBars.length + (insert ? 1 : -1) ||
            before.score.tracks.length !== after.score.tracks.length) throw unsupported();
    const gpif = before.major === 6;
    if (before.bpm !== after.bpm && !(gpif && bar === 0 && !insert)) throw unsupported();
    const remap = index => remapMeasure(index, bar, insert);
    const moved = insert ? new Map() : navigationAfterDelete(before.score, bar);
    const expectedMasters = before.score.masterBars.filter(master => remap(master.index) >= 0).map(master => {
        const expected = Object.assign(Object.create(master), moved.get(master.index));
        return masterSignature(expected);
    });
    const actualMasters = after.score.masterBars.filter(master => !insert || master.index !== bar).map(masterSignature);
    if (gpif) {
        // Check embedded sync points independently via masterSignature. Only
        // lasting tempo changes can carry into the next surviving downbeat.
        const tempos = masterSignature(before.score.masterBars[bar]).at(-1);
        if (insert && bar === 0) {
            const intro = masterSignature(after.score.masterBars[0]).at(-1);
            if (JSON.stringify(intro) !== JSON.stringify(tempos.filter(t => t[0] === 0))) throw unsupported();
            expectedMasters[0].splice(-1, 1, tempos.filter(t => t[0] !== 0));
        } else if (!insert && tempos.length && bar < expectedMasters.length) {
            const inherited = expectedMasters[bar].at(-1);
            if (!inherited.some(t => t[0] === 0)) {
                const last = tempos.reduce((a, b) => a[0] > b[0] ? a : b);
                inherited.unshift([0, last[1], last[2]]);
            }
        }
    } else {
        // GP3–5 mix changes live inside the authored beats. The removed
        // measure loses its events. All surviving beats (including their mix
        // tables, timing bytes and instrument changes) must be byte-identical.
        for (const [index, original] of before.measureLayout.bars.entries()) {
            const next = remap(index);
            if (next < 0) continue;
            const output = after.measureLayout.bars[next];
            if (!output || !sourceBytes.subarray(original.from, original.to).equals(resultBytes.subarray(output.from, output.to)))
                throw unsupported();
        }
        // The importer adds global tempo entries to the first bar regardless
        // of its beat-local changes. The header BPM is checked above, and the
        // native events below it are covered by the byte comparison.
        if (bar === 0) {
            expectedMasters[0].pop();
            actualMasters[0].pop();
        }
    }
    if (JSON.stringify(expectedMasters) !== JSON.stringify(actualMasters)) throw unsupported();
    const expected = trackSignatures(before.score, remap);
    const actual = trackSignatures(after.score, index => insert && index === bar ? -1 : index);
    if (JSON.stringify(expected) !== JSON.stringify(actual)) throw unsupported();
    if (insert && after.score.tracks.some(track => track.staves.some(staff =>
        staff.bars[bar].voices.some(voice => voice.beats.some(beat => beat.notes.length))))) throw unsupported();
}

export function masterSignature(master) {
    return [
        master.calculateDuration(), master.timeSignatureNumerator, master.timeSignatureDenominator,
        master.keySignature, master.keySignatureType, master.tripletFeel, master.isRepeatStart,
        master.repeatCount, master.alternateEndings, master.isDoubleBar, master.section?.text, master.section?.marker,
        master.directions ? [...master.directions].sort() : null,
        master.syncPoints?.map(point => [point.ratioPosition, point.syncPointValue.barOccurence, point.syncPointValue.millisecondOffset]),
        master.tempoAutomations.map(automation => [automation.ratioPosition, automation.value, automation.text]),
    ];
}

function trackSignatures(score, map) {
    return score.tracks.map(track => [track.name, track.staves.map(staff => {
        const survivingBars = staff.bars.filter(part => map(part.index) >= 0);
        return survivingBars.map(part => part.voices.flatMap(voice => {
            const writtenBeats = voice.beats.filter(beat => beat.notes.length || beat.lyrics?.some(Boolean));
            return writtenBeats.map(beat => [
                map(part.index), part.clef, voice.index, beat.displayStart, beat.playbackStart,
                beat.displayDuration, unborrowedDuration(beat), beat.lyrics ?? [],
                beat.notes.map(note => noteSignature(note, map)),
            ]);
        }));
    })]);
}

// A before-beat grace group at the next bar borrows time from its new
// predecessor. Compare that predecessor's authored duration, but retain all
// grace timings and all same-bar timing in the signature.
function unborrowedDuration(beat) {
    const first = beat.nextBeat;
    if (!first || first.voice === beat.voice || first.graceType !== model.GraceType.BeforeBeat) return beat.playbackDuration;
    return beat.playbackDuration - first.playbackStart;
}

function noteSignature(note, map) {
    const relations = ['tieOrigin', 'tieDestination', 'hammerPullOrigin', 'hammerPullDestination', 'slideOrigin', 'slideTarget'];
    const endpoints = relations.map(field => {
        const linked = note[field];
        if (!linked) return null;
        const beat = linked.beat;
        return [map(beat.voice.bar.index), beat.voice.index, beat.index, linked.string];
    });
    return [note.string, note.fret, note.realValue, note.isTieDestination, note.isHammerPullOrigin,
        note.slideInType, note.slideOutType, ...endpoints];
}
