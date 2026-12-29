/** Add and remove native GP3–5 track records without rewriting other parts. */
import { blankTrackBar } from './legacy_gp_measures.mjs';

const invalid = () => Error('LEGACY_GP_STRUCTURE');
const nameWidth = 40;
const guitarProgram = 24;
const highToLow = [64, 59, 55, 50, 45, 40];

export function legacyTrackRoom(bytes, model) {
    const { measureLayout: layout, score } = model;
    if (!layout || score.tracks.length >= 100 || layout.playback === undefined) return [];
    const used = new Set();
    for (const span of layout.tracks) {
        used.add(bytes.readInt32LE(span.from + 78));
        used.add(bytes.readInt32LE(span.from + 82));
    }
    for (let port = 0; port < 4; port++) {
        const slots = Array.from({ length: 16 }, (_, channel) => port * 16 + channel + 1)
            .filter((slot, channel) => channel !== 9 && !used.has(slot));
        if (slots.length < 2) continue;
        const primary = slots.find(slot => bytes.readInt32LE(layout.playback + (slot - 1) * 12) === guitarProgram) ?? slots[0];
        return [port + 1, primary, slots.find(slot => slot !== primary)];
    }
    return [];
}

export function bindLegacyTrackClocks(reader, bytes, major) {
    const beats = new WeakMap();
    const readBeat = reader.readBeat;
    const readMix = reader.readMixTableChange;
    reader.readBeat = function(track, bar, voice) {
        const from = this.data.position;
        const index = voice.beats.length;
        const result = readBeat.call(this, track, bar, voice);
        const beat = voice.beats[index];
        if (beat) {
            const fields = beats.get(beat) ?? {};
            const flags = bytes[from];
            fields.flagsOffset = from;
            // A beat with no chord, text, effects or prior mix automation has
            // a fixed prefix before the string mask. Its notation is untouched.
            if ((flags & 30) === 0) {
                fields.mixAt = from + 2 + Number(Boolean(flags & 64)) + ((flags & 32) ? 4 : 0);
            }
            beats.set(beat, fields);
        }
        return result;
    };
    reader.readMixTableChange = function(beat) {
        const from = this.data.position;
        const result = readMix.call(this, beat);
        const label = from + 23;
        const labelLength = major === 5 ? 4 + bytes.readInt32LE(label) : 0;
        const tempoAt = from + (major === 5 ? 23 + labelLength : 7);
        const value = bytes.readInt32LE(tempoAt);
        if (value > 0 && beat.automations.some(automation => automation.type === 0 && automation.value === value)) {
            const primaryFields = from + (major === 5 ? 17 : 1);
            const otherDurationCount = bytes.subarray(primaryFields, primaryFields + 6).filter(byte => byte < 128).length;
            const durationAt = tempoAt + 4 + otherDurationCount;
            const versions = reader._versionNumber >= 510;
            beats.set(beat, { tempo: value, tempoAt, durationAt, label: bytes.subarray(label, label + labelLength),
                timing: bytes.subarray(durationAt, durationAt + (versions ? 2 : 1)) });
        }
        return result;
    };
    return beats;
}

function clockPatches(bytes, model, remove) {
    const { score, clocks, major, version } = model;
    const removedPart = score.tracks[remove];
    const steps = [];
    const assigned = new Set();
    const beatsAt = (track, bar) => track.staves.flatMap(staff => staff.bars[bar].voices.flatMap(voice => voice.beats));
    for (let bar = 0; bar < score.masterBars.length; bar++) {
        const local = beatsAt(removedPart, bar).filter(beat => clocks.get(beat)?.tempo);
        if (!local.length) continue;
        const choices = score.tracks.flatMap(track => track === removedPart ? [] : beatsAt(track, bar));
        for (const removed of local) {
            const source = clocks.get(removed);
            const compatible = choices.filter(beat => !beat.isEmpty && beat.displayStart === removed.displayStart &&
                beat.playbackStart === removed.playbackStart);
            if (compatible.some(beat => clocks.get(beat)?.tempo === source.tempo)) continue;
            const selected = compatible.find(beat => clocks.get(beat)?.mixAt !== undefined && !assigned.has(beat));
            if (!selected) throw invalid();
            assigned.add(selected);
            const target = clocks.get(selected);
            const fields = Buffer.alloc(major === 5 ? 23 : 7, 255);
            const trailing = major === 3 ? Buffer.alloc(0) : Buffer.from(major === 5 ? [0, 255] : [0]);
            const emptyNames = version < 510 ? Buffer.alloc(0) : Buffer.from([1, 0, 0, 0, 0, 1, 0, 0, 0, 0]);
            steps.push({ from: target.flagsOffset, to: target.flagsOffset + 1,
                value: Buffer.from([bytes[target.flagsOffset] | 16]) });
            steps.push({ from: target.mixAt, to: target.mixAt,
                value: Buffer.concat([fields, source.label, int32(source.tempo), source.timing, trailing, emptyNames]) });
        }
    }
    return steps;
}

function int32(value) {
    const result = Buffer.alloc(4);
    result.writeInt32LE(value);
    return result;
}

function guitarTrack(name, version, port, primary, effect) {
    const encoded = Buffer.from(name, 'utf8');
    if (encoded.length > nameWidth) throw invalid();
    const data = Buffer.alloc(version < 500 ? 98 : version < 510 ? 143 : 157);
    data[0] = version < 500 ? 128 : 136;
    data[1] = encoded.length;
    encoded.copy(data, 2);
    data.writeInt32LE(highToLow.length, 42);
    for (const [index, pitch] of highToLow.entries()) data.writeInt32LE(pitch, 46 + index * 4);
    data.writeInt32LE(port, 74);
    data.writeInt32LE(primary, 78);
    data.writeInt32LE(effect, 82);
    data.writeInt32LE(24, 86);
    data.set([235, 152, 125], 94);
    if (version >= 500) data[98] = 3;
    if (version >= 510) {
        data.writeInt32LE(1, 147);
        data.writeInt32LE(1, 152);
    }
    return data;
}

function copyTrack(bytes, layout, slot, name, room) {
    const span = layout.tracks[slot];
    if (!span) throw invalid();
    const source = Buffer.from(bytes.subarray(span.from, span.to));
    const primary = source.readInt32LE(78);
    const effect = source.readInt32LE(82);
    if (primary < 1 || primary > 64 || primary === 10 && !(source[0] & 1)) throw invalid();
    const [port, newPrimary, newEffect] = room;
    const title = Buffer.from(name, 'utf8');
    if (title.length > nameWidth) throw invalid();
    source[1] = title.length;
    source.fill(0, 2, 2 + nameWidth);
    title.copy(source, 2);
    source.writeInt32LE(port, 74);
    source.writeInt32LE(newPrimary, 78);
    source.writeInt32LE(effect === primary ? newPrimary : effect >= 1 && effect <= 64 ? newEffect : effect, 82);
    return { data: source, channels: effect >= 1 && effect <= 64 && effect !== primary ?
        [[primary, newPrimary], [effect, newEffect]] : [[primary, newPrimary]] };
}

export function spliceLegacyTrack(bytes, model, operation) {
    const { score, major, measureLayout: layout } = model;
    const count = score.tracks.length;
    const countAt = layout.countOffset + 4;
    if (countAt < 4 || bytes.readInt32LE(countAt) !== count || layout.tracks.length !== count ||
            layout.trackBars.length !== score.masterBars.length || layout.trackBars.some(parts => parts.length !== count)) throw invalid();
    const add = operation.action !== 'remove';
    const patches = [{ from: countAt, to: countAt + 4, value: int32(count + (add ? 1 : -1)) }];
    const blank = Buffer.alloc(0);
    let clocks = [];
    if (add) {
        const room = legacyTrackRoom(bytes, model);
        if (!room.length) throw invalid();
        const trackEnd = layout.tracks.at(-1).to;
        const copy = operation.action === 'duplicate';
        if (copy) {
            const copied = copyTrack(bytes, layout, operation.track, operation.name, room);
            patches.push({ from: trackEnd, to: trackEnd, value: copied.data });
            for (const [from, to] of copied.channels) {
                const source = layout.playback + (from - 1) * 12;
                const target = layout.playback + (to - 1) * 12;
                patches.push({ from: target, to: target + 12, value: bytes.subarray(source, source + 12) });
            }
        } else {
            patches.push({ from: trackEnd, to: trackEnd, value: guitarTrack(operation.name, model.version, ...room) });
            const programAt = layout.playback + (room[1] - 1) * 12;
            if (bytes.readInt32LE(programAt) !== guitarProgram) {
                const channel = Buffer.from(bytes.subarray(programAt, programAt + 12));
                channel.writeInt32LE(guitarProgram);
                channel[4] = 13;
                channel[5] = 8;
                patches.push({ from: programAt, to: programAt + channel.length, value: channel });
            }
        }
        for (const [bar, parts] of layout.trackBars.entries()) {
            const at = parts.at(-1).to;
            const source = parts[operation.track];
            const value = copy ? bytes.subarray(source.from, source.to) : blankTrackBar(major, score.masterBars[bar], true);
            patches.push({ from: at, to: at, value });
        }
    } else {
        if (count < 2 || !Number.isInteger(operation.track) || !layout.tracks[operation.track]) throw invalid();
        const drop = value => patches.push({ ...value, value: blank });
        drop(layout.tracks[operation.track]);
        for (const parts of layout.trackBars) drop(parts[operation.track]);
        if (layout.lyrics) {
            const lyricTrack = bytes.readInt32LE(layout.lyrics.track) - 1;
            if (lyricTrack === operation.track || lyricTrack > operation.track && lyricTrack < count) {
                const at = layout.lyrics.track;
                const nextTrack = lyricTrack === operation.track ? 0 : lyricTrack;
                patches.push({ from: at, to: at + 4, value: int32(nextTrack) });
            }
        }
        clocks = clockPatches(bytes, model, operation.track);
        patches.push(...clocks);
    }
    return { output: applyTrackSplices(bytes, patches), clocks };
}

export function applyTrackSplices(bytes, patches, begin = 0, end = bytes.length) {
    const chunks = [];
    let cursor = begin;
    for (const patch of patches.sort((left, right) => left.from - right.from)) {
        if (patch.from < cursor || patch.to < patch.from || patch.to > end) throw invalid();
        chunks.push(bytes.subarray(cursor, patch.from), patch.value);
        cursor = patch.to;
    }
    return Buffer.concat([...chunks, bytes.subarray(cursor, end)]);
}
