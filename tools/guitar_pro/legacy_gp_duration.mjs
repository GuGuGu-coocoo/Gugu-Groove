/** Verified GP3–5 beat and rest reallocation using the pinned decoder. */
const ppqn = 960;
const ordinaryNoteFlags = 16 | 32 | 128;
const ordinaryBeatFlags = 1 | 64;
const baseTicks = [3840, 1920, 960, 480, 240, 120, 60];
const rhythmByTicks = new Map(baseTicks.flatMap((ticks, index) => [
    [ticks, { code: index - 2, dotted: false }],
    [ticks * 1.5, { code: index - 2, dotted: true }],
]));
const descendingTicks = [...rhythmByTicks.keys()].sort((left, right) => right - left);

export function ordinaryRhythm(ticks) {
    return rhythmByTicks.get(ticks);
}

export function ordinaryRestSplit(ticks) {
    if (ticks < 0 || ticks % 30 || ticks === 30) return null;
    const result = [];
    while (ticks > 0) {
        const next = descendingTicks.find(value => value <= ticks && ticks - value !== 30);
        if (!next) return null;
        result.push(next);
        ticks -= next;
    }
    return result;
}

export function resizeOptions(duration, followingRests, preferExistingRest = false) {
    const choices = new Map();
    for (const ticks of descendingTicks) {
        if (ticks === duration) continue;
        let remaining = duration - ticks;
        // Where one existing rest already absorbs the change, preserve the
        // traditional two-beat spelling as well as the untouched following onsets.
        if (preferExistingRest && followingRests.length && rhythmByTicks.has(remaining + followingRests[0].ticks)) {
            choices.set(ticks / ppqn, { used: 1, rests: [remaining + followingRests[0].ticks] });
            continue;
        }
        for (let used = 0; used <= followingRests.length; used++) {
            if (used) remaining += followingRests[used - 1].ticks;
            const rests = ordinaryRestSplit(remaining);
            if (!rests) continue;
            choices.set(ticks / ppqn, { used, rests });
            break;
        }
    }
    if (!choices.size) return choices;
    choices.set(duration / ppqn, { used: 0, rests: [] });
    return choices;
}

export function bindLegacyDurations(reader, bytes, major) {
    const beats = new WeakMap();
    const notes = new WeakMap();
    const targets = new WeakMap();
    const voices = new WeakMap();
    const readVoice = reader.readVoice;
    reader.readVoice = function(track, bar) {
        const offset = this.data.position;
        const index = bar.voices.length;
        const output = readVoice.call(this, track, bar);
        if (bar.voices.length === index + 1) voices.set(bar.voices[index], offset);
        return output;
    };
    const readNote = reader.readNote;
    reader.readNote = function(...args) {
        const from = this.data.position;
        const flags = bytes[from];
        const note = readNote.apply(this, args);
        // Dynamics and printed fingering leave the timing ordinary. Effects,
        // accent/ghost flags and per-note duration overrides are outside this edit.
        if ((flags & ~ordinaryNoteFlags) === 0 && (flags & 32) !== 0 && bytes[from + 1] === 1) {
            notes.set(note, { from, end: this.data.position });
        }
        return note;
    };
    const readBeat = reader.readBeat;
    reader.readBeat = function(track, bar, voice) {
        const from = this.data.position;
        const index = voice.beats.length;
        const output = readBeat.call(this, track, bar, voice);
        if (voice.beats.length === index + 1) {
            const beat = voice.beats[index];
            const rhythm = originalRhythm(bytes, major, from, this.data.position, beat, notes);
            if (rhythm) beats.set(beat, rhythm);
        }
        return output;
    };
    const duration = beat => {
        if (!targets.has(beat)) targets.set(beat, durationTarget(beat, beats, voices, bytes));
        return targets.get(beat);
    };
    return { duration, structure: beat => beats.get(beat), voiceCountAt: voice => voices.get(voice) };
}

function originalRhythm(bytes, major, from, end, beat, notes) {
    const flags = bytes[from];
    if ((flags & ~ordinaryBeatFlags) !== 0 || ((flags & 64) !== 0 && bytes[from + 1] !== 2)) return null;
    const durationOffset = from + ((flags & 64) !== 0 ? 2 : 1);
    const stringOffset = durationOffset + 1;
    if (stringOffset >= end) return null;
    const code = bytes.readInt8(durationOffset);
    const whole = baseTicks[code + 2];
    if (!whole) return null;
    const strings = bytes[stringOffset];
    if (strings >= 128 || countBits(strings) !== beat.notes.length) return null;
    let cursor = stringOffset + 1;
    for (const note of beat.notes) {
        const raw = notes.get(note);
        if (!raw || raw.from !== cursor) return null;
        cursor = raw.end;
    }
    if (major === 5) {
        if (cursor + 2 !== end || bytes.readUInt16LE(cursor) !== 0) return null;
    } else if (cursor !== end) return null;
    const ticks = (flags & 1) !== 0 ? whole * 1.5 : whole;
    return { flagsOffset: from, durationOffset, flags, ticks, end, stringOffset,
        notes: beat.notes.map(note => ({ string: note.string - 1, ...notes.get(note) })), notesEnd: cursor };
}

function countBits(mask) {
    let count = 0;
    while (mask) {
        mask &= mask - 1;
        count++;
    }
    return count;
}

function durationTarget(beat, beats, voices, bytes) {
    const original = beats.get(beat);
    if (!original || beat.isRest || !beat.notes.every(detached) || !ordinary(beat, original)) return null;
    const voice = beat.voice;
    const countOffset = voices.get(voice);
    if (voice.bar.staff.isPercussion || countOffset === undefined || bytes.readUInt32LE(countOffset) !== voice.beats.length) return null;
    const followingRests = [];
    let expectedOffset = original.end;
    let expectedDisplay = beat.displayStart + original.ticks;
    let expectedPlayback = beat.playbackStart + original.ticks;
    for (const next of voice.beats.slice(beat.index + 1)) {
        const rest = beats.get(next);
        if (!rest || !next.isRest || next.isEmpty || !ordinary(next, rest) || rest.flagsOffset !== expectedOffset ||
                next.displayStart !== expectedDisplay || next.playbackStart !== expectedPlayback) break;
        followingRests.push(rest);
        expectedOffset = rest.end;
        expectedDisplay += rest.ticks;
        expectedPlayback += rest.ticks;
    }
    const choices = resizeOptions(original.ticks, followingRests, true);
    if (!choices.size) return null;
    return { original, followingRests, countOffset, choices, values: [...choices.keys()].sort((a, b) => a - b) };
}

function ordinary(beat, raw) {
    return beat.displayDuration === raw.ticks && beat.playbackDuration === raw.ticks && !beat.fermata &&
        !beat.isLegatoOrigin && !beat.isLegatoDestination && !beat.graceType && !beat.beamingMode;
}

function detached(note) {
    return note.isStringed && !note.isTieDestination && !note.tieOrigin && !note.tieDestination &&
        !note.hammerPullOrigin && !note.hammerPullDestination && !note.isHammerPullOrigin &&
        !note.slideOrigin && !note.slideTarget && !note.slideInType && !note.slideOutType;
}

export function writeLegacyDuration(output, target, beats, major) {
    const plan = target?.choices.get(beats);
    if (!plan) throw Error('LEGACY_GP_RHYTHM');
    const rhythm = rhythmByTicks.get(beats * ppqn);
    const changed = target.original;
    output[changed.flagsOffset] = (changed.flags & ~1) | Number(rhythm.dotted);
    output.writeInt8(rhythm.code, changed.durationOffset);
    const from = changed.end;
    const to = plan.used ? target.followingRests[plan.used - 1].end : from;
    const value = Buffer.concat(plan.rests.map(ticks => {
        const rest = rhythmByTicks.get(ticks);
        const fields = [64 | Number(rest.dotted), 2, rest.code & 255, 0];
        if (major === 5) fields.push(0, 0);
        return Buffer.from(fields);
    }));
    return { from, to, value, countOffset: target.countOffset, delta: plan.rests.length - plan.used };
}

export function writeLegacyBeatNote(source, target, staff, string, fret, major) {
    const affected = (target?.notes ?? []).find(note => note.string === string);
    if (!target || (fret === null) !== Boolean(affected)) throw Error('LEGACY_GP_STRUCTURE');
    const notes = target.notes.filter(note => note !== affected).map(note => ({
        string: note.string, data: source.subarray(note.from, note.end),
    }));
    if (fret !== null) notes.push({ string, data: Buffer.from(major === 5 ? [32, 1, fret, 0] : [32, 1, fret]) });
    notes.sort((left, right) => right.string - left.string);
    // The binary mask reserves seven bits and aligns the lowest readable
    // string to the staff's tuning width.
    const mask = notes.reduce((value, note) => value | (1 << (7 - staff.tuning.length + note.string)), 0);
    const code = source[target.durationOffset];
    const prefix = notes.length ? [target.flags & 1, code, mask] : [target.flags | 64, 2, code, 0];
    return Buffer.concat([source.subarray(0, target.flagsOffset), Buffer.from(prefix), ...notes.map(note => note.data),
        source.subarray(target.notesEnd)]);
}

export function writeLegacyRestNote(source, target, voice, countAt, partition, string, fret, major) {
    if (!target || target.notes.length || countAt === undefined || source.readUInt32LE(countAt) !== voice.beats.length ||
            countAt + 4 > target.flagsOffset) throw Error('LEGACY_GP_STRUCTURE');
    const records = partition.ticks.map((ticks, index) => {
        const rhythm = ordinaryRhythm(ticks);
        const mask = 1 << (7 - voice.bar.staff.tuning.length + string);
        const fields = index === partition.noteIndex ? [Number(rhythm.dotted), rhythm.code & 255, mask, 32, 1, fret]
            : [64 | Number(rhythm.dotted), 2, rhythm.code & 255, 0];
        if (major === 5) {
            if (index === partition.noteIndex) fields.push(0);
            fields.push(0, 0);
        }
        return Buffer.from(fields);
    });
    const count = voice.beats.length + records.length - 1;
    if (count > 100) throw Error('LEGACY_GP_STRUCTURE');
    const countField = Buffer.alloc(4);
    countField.writeUInt32LE(count);
    return Buffer.concat([source.subarray(0, countAt), countField, source.subarray(countAt + 4, target.flagsOffset),
        ...records, source.subarray(target.end)]);
}
