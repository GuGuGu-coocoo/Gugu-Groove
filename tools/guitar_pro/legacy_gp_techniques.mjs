/** Native GP3–5 note effects. Byte spans come from the pinned reader, so unedited effect payloads stay intact. */
const payloads = [
    ['readBend', 0, 1], ['readGrace', 0, 16], ['readTremoloPicking', 1, 4],
    ['readSlide', 1, 8], ['readArtificialHarmonic', 1, 16], ['readTrill', 1, 32]
];
const simpleMarks = [['let_ring', 0, 8], ['palm_mute', 1, 2], ['vibrato', 1, 64]];
const slideMarks = [['slide_in_from_below', 16], ['slide_in_from_above', 32], ['slide_out_up', 8], ['slide_out_down', 4]];
const harmonicFrets = [5, 7, 12];
const harmonicNames = ['None', 'Natural', 'Artificial', 'Pinch', 'Tap', 'Semi'];
const maxBendPoints = 60 * 4;
const harmonicNodeByFret = new Map([[2, 2.4], [3, 3.2], [4, 4], [5, 5], [7, 7], [8, 8.2], [9, 9],
    [10, 9.6], [12, 12], [14, 14.7], [16, 16], [17, 17], [19, 19], [21, 21.7], [24, 24]]);
const invalid = () => Error('LEGACY_GP_TECHNIQUE');

export function bindLegacyTechniques(reader, bytes, major) {
    const records = new WeakMap();
    const gracePartners = new WeakMap();
    const beatEffects = new WeakMap();
    const mixes = new WeakMap();
    let effects;
    if (major === 3) {
        const readBeatEffects = reader.readBeatEffects;
        reader.readBeatEffects = function(beat) {
            beatEffects.set(beat, this.data.position);
            return readBeatEffects.call(this, beat);
        };
        const readMix = reader.readMixTableChange;
        reader.readMixTableChange = function(beat) {
            mixes.set(beat, this.data.position);
            return readMix.call(this, beat);
        };
        const readBeat = reader.readBeat;
        reader.readBeat = function(...args) {
            const start = this.data.position;
            const voice = args[2];
            const index = voice.beats.length;
            const result = readBeat.apply(this, args);
            const beat = voice.beats[index];
            if (!beat || voice.beats.length !== index + 1 || beat.notes.length !== 1) return result;
            const record = records.get(beat.notes[0]);
            if (!record) return result;
            const effectAt = beatEffects.get(beat);
            // GP3 stores these harmonic flags for the complete beat only.
            record.beatHarmonic = { start, present: effectAt !== undefined,
                position: effectAt ?? mixes.get(beat) ?? record.noteStart - 1 };
            return result;
        };
    }
    for (const [name] of payloads) {
        const read = reader[name];
        reader[name] = function(...args) {
            const start = this.data.position;
            const result = read.apply(this, args);
            effects?.payload.set(name, bytes.subarray(start, this.data.position));
            return result;
        };
    }
    const readGrace = reader.readGrace;
    reader.readGrace = function(voice, tone) {
        const result = readGrace.call(this, voice, tone);
        const graceBeat = voice.beats.at(-2);
        const grace = graceBeat?.notes[0];
        const payload = effects?.payload.get('readGrace');
        if (voice.beats.at(-1) === tone.beat && graceBeat?.graceType && graceBeat.notes.length === 1 &&
                grace.string === tone.string && payload?.length === (major === 5 ? 5 : 4) &&
                grace.fret === payload.readInt8(0)) {
            gracePartners.set(tone, grace);
            gracePartners.set(grace, tone);
        }
        return result;
    };
    const readEffects = reader.readNoteEffects;
    reader.readNoteEffects = function(...args) {
        const start = this.data.position;
        effects = { start, flags: [bytes[start], major > 3 ? bytes[start + 1] : 0], payload: new Map() };
        readEffects.apply(this, args);
        effects.end = this.data.position;
    };
    const readNote = reader.readNote;
    reader.readNote = function(...args) {
        const start = this.data.position;
        effects = undefined;
        const note = readNote.apply(this, args);
        if (!note.isStringed) return note;
        const end = this.data.position;
        const effect = effects ?? { start: end, end, flags: [0, 0], payload: new Map() };
        const reconstructedLength = Number(Boolean(bytes[start] & 8)) * (major > 3 ? 2 : 1) +
            [...effect.payload.values()].reduce((sum, data) => sum + data.length, 0);
        if (effect.end === end && end - effect.start === reconstructedLength) records.set(note, { ...effect, noteStart: start });
        return note;
    };
    return { records, gracePartners };
}

function bendPoints(data) {
    if (!data || data.length < 9 || data.readInt32LE(5) * 9 + 9 !== data.length) return [];
    const result = [];
    for (let i = 9; i < data.length; i += 9)
        result.push([data.readInt32LE(i), data.readInt32LE(i + 4), data[i + 8] !== 0]);
    return result;
}

function bendsOfMark(mark) {
    const up = mark.endsWith('_half') ? 50 : 100;
    const first = mark.startsWith('prebend_') ? up : 0;
    const last = mark.includes('_release_') ? 0 : up;
    return first === 0 && last === 0 ? [[0, first, false], [30, up, false], [60, last, false]]
        : [[0, first, false], [60, last, false]];
}

const bendMarks = ['bend', 'prebend', 'bend_release', 'prebend_release']
    .flatMap(kind => ['half', 'full'].map(amount => `${kind}_${amount}`));
const same = (left, right) => JSON.stringify(left) === JSON.stringify(right);

function slideFlags(record, major) {
    if (major === 3) return (record.flags[0] & 4) !== 0 ? 1 : 0;
    const entry = record.payload.get('readSlide');
    if (!entry) return 0;
    if (major === 5) return entry[0];
    return ({ 1: 1, 2: 2, 3: 4, 4: 8, 255: 16, 254: 32 })[entry[0]] ?? -1;
}

function adjacentNote(note) {
    const candidate = note.beat.nextBeat?.notes.find(next => next.string === note.string);
    if (!candidate || candidate.isTieDestination || candidate.isDead || candidate.beat.graceType ||
        candidate.beat.voice.index !== note.beat.voice.index || candidate.beat.voice.bar.staff !== note.beat.voice.bar.staff)
        return null;
    return candidate;
}

export function legacyTechniqueContext(note, records, major) {
    const record = records.get(note);
    if (!record || note.isDead || note.beat.graceType || note.isTieDestination) return undefined;
    const slides = slideFlags(record, major);
    const marks = simpleMarks.filter(([, byte, bit]) => record.flags[byte] & bit).map(([mark]) => mark);
    marks.push(...slideMarks.filter(([, bit]) => slides > 0 && (slides & bit)).map(([mark]) => mark));
    const points = bendPoints(record.payload.get('readBend'));
    const bend = bendMarks.find(mark => same(bendsOfMark(mark), points));
    if (bend) marks.push(bend);
    const harmonic = record.payload.get('readArtificialHarmonic');
    if (harmonic?.[0] === 1 && harmonicFrets.includes(note.fret)) marks.push('natural_harmonic');
    const harmonicSpec = note.harmonicType && harmonicNames[note.harmonicType] ?
        { HarmonicType: harmonicNames[note.harmonicType], HarmonicFret: note.harmonicValue } : {};
    const nativeNodes = [...harmonicNodeByFret.values()];
    const nativePosition = harmonicNodeByFret.get(note.fret) ?? 12;
    const harmonicOptions = major === 3 ? { Natural: [nativePosition], Artificial: [nativePosition] } : { Natural: [nativePosition],
        Artificial: major === 4 ? [5, 7, 12] : nativeNodes, Pinch: [12], Tap: major === 4 ? [12] : nativeNodes, Semi: [12] };
    const unavailable = [];
    if (major === 3) unavailable.push('palm_mute', 'vibrato', 'natural_harmonic', ...slideMarks.map(([mark]) => mark));
    if (slides < 0 || slides & ~63) unavailable.push(...slideMarks.map(([mark]) => mark));
    if (major === 4 && slides > 0) {
        // GP4 has one signed enum, so an existing entry cannot silently become a different family.
        unavailable.push(...slideMarks.filter(([, bit]) => Boolean(bit & 48) !== Boolean(slides & 48)).map(([mark]) => mark));
    }
    if (slides & 3) unavailable.push('slide_out_up', 'slide_out_down');
    if (harmonic && !marks.includes('natural_harmonic')) unavailable.push('natural_harmonic');
    if (note.fret === 0) unavailable.push('slide_in_from_below', 'slide_out_down');
    if (!harmonicFrets.includes(note.fret)) unavailable.push('natural_harmonic');
    const connection = { options: [], active: '' };
    const next = adjacentNote(note);
    const hammer = Boolean(record.flags[0] & 2);
    const existingOutgoing = slides & 3;
    if (next && !note.tieDestination && next.fret !== note.fret && slides >= 0 &&
            !((existingOutgoing === 3) || (hammer && existingOutgoing) || (slides & 12))) {
        const hopo = next.fret > note.fret ? 'hammer_on' : 'pull_off';
        connection.options = [hopo, 'shift_slide'];
        if (major > 3) connection.options.push('legato_slide');
        if (major === 4 && slides & 48) connection.options = [hopo];
        connection.active = hammer ? hopo : existingOutgoing === 1 ? 'shift_slide' : existingOutgoing === 2 ? 'legato_slide' : '';
    }
    return { editable: true, marks: marks.sort(), unavailable: [...new Set(unavailable)], points, custom_bend: points.length > 0 && !bend,
        connection, harmonic: harmonicSpec, harmonic_options: harmonicOptions,
        harmonic_editable: (major > 3 || Boolean(record.beatHarmonic)) &&
            (!harmonic || Boolean(harmonicOptions[harmonicSpec.HarmonicType]?.includes(harmonicSpec.HarmonicFret))) };
}

function harmonicBytes(note, context, type, position, major) {
    if (!context.harmonic_options[type]?.includes(position)) throw invalid();
    switch (type) {
        case 'Natural': return Buffer.from([1]);
        case 'Pinch': return Buffer.from([4]);
        case 'Semi': return Buffer.from([5]);
        case 'Tap':
            return Buffer.from(major === 4 ? [3] : [3, [...harmonicNodeByFret].find(([, node]) => node === position)[0]]);
        case 'Artificial': {
            if (major === 4) return Buffer.from([10 + position]);
            const distance = [...harmonicNodeByFret].find(([, node]) => node === position)[0];
            const pitch = (note.fret + note.stringTuning) % 12 + distance;
            return Buffer.from([2, pitch % 12, 0, Math.floor(pitch / 12)]);
        }
        default: throw invalid();
    }
}

function writeBend(original, points, preset) {
    if (!Array.isArray(points) || points.length < 1 || points.length > maxBendPoints || points.some((point, index) =>
        !Array.isArray(point) || point.length !== 3 || !Number.isInteger(point[0]) || point[0] < 0 || point[0] > 60 ||
        !Number.isInteger(point[1]) || Math.abs(point[1]) > 1200 || (index > 0 && point[0] < points[index - 1][0]) ||
        typeof point[2] !== 'boolean')) throw invalid();
    const data = Buffer.alloc(9 + 9 * points.length);
    if (!preset && original) data[0] = original[0];
    else {
        const [first, last] = [points[0][1], points.at(-1)[1]];
        data[0] = first === 0 ? last === 0 ? 3 : 1 : last === 0 ? 5 : 4;
    }
    data.writeInt32LE(Math.max(...points.map(point => Math.abs(point[1]))), 1);
    data.writeInt32LE(points.length, 5);
    for (const [index, point] of points.entries()) {
        data.writeInt32LE(point[0], 9 + index * 9);
        data.writeInt32LE(point[1], 13 + index * 9);
        data[17 + index * 9] = Number(point[2]);
    }
    return data;
}

function writeSlide(flags, payload, major, slides) {
    if (major === 3) {
        if (slides & ~1) throw invalid();
        flags[0] = (flags[0] & ~4) | (slides ? 4 : 0);
    } else if (!slides) payload.delete('readSlide');
    else if (major === 5) payload.set('readSlide', Buffer.from([slides]));
    else {
        const code = ({ 1: 1, 2: 2, 4: 3, 8: 4, 16: 255, 32: 254 })[slides];
        if (!code) throw invalid();
        payload.set('readSlide', Buffer.from([code]));
    }
}

export function applyLegacyTechnique(bytes, note, records, major, edit) {
    const record = records.get(note);
    const context = legacyTechniqueContext(note, records, major);
    if (!context) throw invalid();
    if (major === 3 && edit.action === 'harmonic') {
        const span = record.beatHarmonic;
        const requested = edit.harmonic;
        if (!context.harmonic_editable || !requested || Array.isArray(requested)) throw invalid();
        const active = Object.keys(requested).length > 0;
        if (active && !context.harmonic_options[requested.HarmonicType]?.includes(requested.HarmonicFret)) throw invalid();
        const harmonicBits = requested.HarmonicType === 'Natural' ? 4 : requested.HarmonicType === 'Artificial' ? 8 : 0;
        if (!span.present && !active) return bytes;
        const other = span.present ? bytes[span.position] & ~12 : 0;
        const live = (other | harmonicBits) !== 0;
        const header = Buffer.from([bytes[span.start] & ~8 | (live ? 8 : 0)]);
        return Buffer.concat([bytes.subarray(0, span.start), header, bytes.subarray(span.start + 1, span.position),
            live ? Buffer.from([other | harmonicBits]) : Buffer.alloc(0), bytes.subarray(span.position + Number(span.present))]);
    }
    const flags = [...record.flags];
    const payload = new Map(record.payload);
    if (edit.action === 'marks') {
        const next = new Set(edit.marks);
        const previous = new Set(context.marks);
        const represented = [...simpleMarks.map(([mark]) => mark), ...slideMarks.map(([mark]) => mark),
            'natural_harmonic', ...bendMarks];
        const hasAny = list => list.filter(mark => next.has(mark)).length > 1;
        if (!Array.isArray(edit.marks) || next.size !== edit.marks.length || [...next].some(mark => !represented.includes(mark) ||
            (context.unavailable.includes(mark) && !previous.has(mark))) || hasAny(bendMarks) || hasAny(['palm_mute', 'let_ring']) ||
            hasAny(['slide_in_from_below', 'slide_in_from_above']) || hasAny(['slide_out_up', 'slide_out_down'])) throw invalid();
        for (const [mark, byte, bit] of simpleMarks) {
            if (previous.has(mark) !== next.has(mark)) flags[byte] = (flags[byte] & ~bit) | (next.has(mark) ? bit : 0);
        }
        const previousSlides = slideFlags(record, major);
        const slides = slideMarks.reduce((mask, [mark, bit]) => previous.has(mark) === next.has(mark) ? mask :
            (mask & ~bit) | (next.has(mark) ? bit : 0), previousSlides);
        if (slides !== previousSlides) writeSlide(flags, payload, major, slides);
        if (next.has('natural_harmonic')) payload.set('readArtificialHarmonic', Buffer.from([1]));
        else if (previous.has('natural_harmonic')) payload.delete('readArtificialHarmonic');
        const before = bendMarks.find(mark => previous.has(mark));
        const after = bendMarks.find(mark => next.has(mark));
        if (after !== before) {
            if (after) payload.set('readBend', writeBend(null, bendsOfMark(after), true));
            else payload.delete('readBend');
        }
    } else if (edit.action === 'curve') {
        if (!Array.isArray(edit.points)) throw invalid();
        if (edit.points.length === 0) payload.delete('readBend');
        else if (!same(edit.points, context.points)) payload.set('readBend', writeBend(payload.get('readBend'), edit.points, false));
    } else if (edit.action === 'harmonic') {
        if (!context.harmonic_editable || !edit.harmonic || Array.isArray(edit.harmonic)) throw invalid();
        if (!Object.keys(edit.harmonic).length) payload.delete('readArtificialHarmonic');
        else payload.set('readArtificialHarmonic', harmonicBytes(note, context, edit.harmonic.HarmonicType,
            edit.harmonic.HarmonicFret, major));
    } else if (edit.action === 'connection') {
        if (!context.connection.options.includes(edit.mark) && !(edit.mark === '' && context.connection.active)) throw invalid();
        const hammer = ['hammer_on', 'pull_off'].includes(edit.mark);
        flags[0] = (flags[0] & ~2) | (hammer ? 2 : 0);
        const linkFlag = edit.mark === 'shift_slide' ? 1 : edit.mark === 'legato_slide' ? 2 : 0;
        writeSlide(flags, payload, major, (slideFlags(record, major) & ~3) | linkFlag);
    } else throw invalid();
    return replaceEffects(bytes, record, flags, payload, major);
}

function replaceEffects(bytes, record, flags, payload, major) {
    for (const [name, byte, bit] of payloads) flags[byte] = (flags[byte] & ~bit) | (payload.has(name) ? bit : 0);
    const active = flags.some(Boolean);
    const flag = (bytes[record.noteStart] & ~8) | (active ? 8 : 0);
    const data = active ? [Buffer.from(flags.slice(0, major > 3 ? 2 : 1)),
        ...payloads.flatMap(([name]) => payload.has(name) ? [payload.get(name)] : [])] : [];
    return Buffer.concat([bytes.subarray(0, record.noteStart), Buffer.from([flag]),
        bytes.subarray(record.noteStart + 1, record.start), ...data, bytes.subarray(record.end)]);
}

// GP3–5 encode a tie on the receiving note, and slides/hammer-ons on the
// sending note. Materialize the inherited fret before clearing the tie bit.
export function detachBinaryLinks(source, model, affected) {
    let bytes = Buffer.from(source);
    const effects = new Map();
    for (const [note, edges] of affected) {
        const grace = Boolean(note.beat.graceType);
        const owner = grace ? model.gracePartners.get(note) : note;
        const record = model.techniqueRecords.get(owner);
        if (!record) throw invalid();
        if (edges.has('tieIn')) {
            const start = record.noteStart;
            const fret = start + 2 + (model.major < 5 && (bytes[start] & 1) ? 2 : 0) + (bytes[start] & 16 ? 1 : 0);
            if (grace || bytes[start + 1] !== 2 || fret >= record.start || note.fret < 0 || note.fret > 36) throw invalid();
            bytes[start + 1] = 1;
            bytes[fret] = note.fret;
        }
        if (!edges.has('hammerOut') && !edges.has('slideOut')) continue;
        if (!effects.has(record)) effects.set(record, { flags: [...record.flags], payload: new Map(record.payload) });
        const { flags, payload } = effects.get(record);
        if (grace) {
            const field = Buffer.from(payload.get('readGrace'));
            field[2] = 0;
            payload.set('readGrace', field);
        } else {
            if (edges.has('hammerOut')) flags[0] &= ~2;
            if (edges.has('slideOut')) writeSlide(flags, payload, model.major, slideFlags(record, model.major) & ~3);
        }
    }
    // Process right-to-left: removing an effect can shrink its record.
    for (const [record, { flags, payload }] of [...effects].sort(([a], [b]) => b.start - a.start))
        bytes = replaceEffects(bytes, record, flags, payload, model.major);
    return bytes;
}

export function rawLegacyTechnique(note, records) {
    const record = records.get(note);
    return record ? [record.flags, [...record.payload].map(([name, bytes]) => [name, bytes.toString('hex')])] : null;
}
