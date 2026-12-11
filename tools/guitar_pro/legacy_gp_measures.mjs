/** Structural splices over byte ranges verified by the pinned GP3–5 decoder. */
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
    observe(reader, '_readDirection', function(from, to) {
        if (to - from !== 2) throw unsupported();
        layout.directions.push(from);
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
    if (!Number.isInteger(bar) || bar < 1 || bar >= score.masterBars.length ||
            (insert && score.masterBars.length >= 1000)) throw unsupported();
    for (const master of score.masterBars) {
        if (master.syncPoints?.length || score.backingTrack) throw unsupported();
    }
    if (!insert) {
        const target = score.masterBars[bar];
        const previous = score.masterBars[bar - 1];
        if (target.hasChanges || target.isDoubleBar || target.keySignature !== previous.keySignature ||
                target.keySignatureType !== previous.keySignatureType) throw unsupported();
        if (score.tracks.some(track => track.staves.some(staff =>
            staff.bars[bar].voices.some(voice => voice.beats.some(beat =>
                beat.lyrics?.some(Boolean) || beat.automations.length))))) throw unsupported();
    }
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

function shiftLyrics(bytes, lyrics, remap) {
    const edits = [];
    if (!lyrics) return edits;
    let from = lyrics.from;
    for (let line = 0; line < 5; line++) {
        if (from < 0 || from + 8 > lyrics.to) throw unsupported();
        const original = bytes.readInt32LE(from);
        const length = bytes.readInt32LE(from + 4);
        if (length < 0 || from + 8 + length > lyrics.to) throw unsupported();
        if (length && original > 0) {
            const next = remap(original - 1);
            if (next < 0) throw unsupported();
            if (next !== original - 1) edits.push({ from, to: from + 4, value: bytes32(next + 1) });
        }
        from += 8 + length;
    }
    if (from !== lyrics.to) throw unsupported();
    return edits;
}

export function spliceLegacyMeasure(bytes, score, layout, major, bar, insert) {
    validateMeasureOperation(score, bar, insert);
    const count = score.masterBars.length;
    if (layout.countOffset < 0 || bytes.readInt32LE(layout.countOffset) !== count ||
            layout.masters.length !== count || layout.bars.length !== count ||
            bytes.subarray(layout.end).some(value => value !== 0)) throw unsupported();
    const remap = index => remapMeasure(index, bar, insert);
    const edits = shiftLyrics(bytes, layout.lyrics, remap);
    const blank = Buffer.alloc(0);
    const master = layout.masters[bar];
    const parts = layout.bars[bar];
    const previous = score.masterBars[bar - 1];
    const previousFeel = bytes[layout.masters[bar - 1].to - 2];
    if (insert && major === 5 && previousFeel > 2) throw unsupported();
    const blankMaster = major === 5 ? Buffer.from([0, 0, previousFeel, 0]) : Buffer.from([0]);
    const blankParts = insert ? Buffer.concat(score.tracks.map(() => blankTrackBar(major, previous))) : blank;
    edits.push(
        { from: layout.countOffset, to: layout.countOffset + 4, value: bytes32(count + (insert ? 1 : -1)) },
        { from: master.from, to: insert ? master.from : master.to, value: insert ? blankMaster : blank },
        { from: parts.from, to: insert ? parts.from : parts.to, value: blankParts },
    );
    for (const from of layout.directions) {
        const index = bytes.readInt16LE(from) - 1;
        if (index < 0) continue;
        const next = remap(index);
        if (next < 0 || index >= count) throw unsupported();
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

export function validateMeasureRoundtrip(before, after, bar, insert) {
    if (after.score.masterBars.length !== before.score.masterBars.length + (insert ? 1 : -1) ||
            before.bpm !== after.bpm || before.score.tracks.length !== after.score.tracks.length) throw unsupported();
    const remap = index => remapMeasure(index, bar, insert);
    const expectedMasters = before.score.masterBars.filter(master => remap(master.index) >= 0).map(masterSignature);
    const actualMasters = after.score.masterBars.filter(master => !insert || master.index !== bar).map(masterSignature);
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
                beat.displayDuration, beat.playbackDuration, beat.lyrics ?? [],
                beat.notes.map(note => noteSignature(note, map)),
            ]);
        }));
    })]);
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
