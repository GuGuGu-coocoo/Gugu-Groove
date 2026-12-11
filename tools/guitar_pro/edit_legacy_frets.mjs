/** Patch frets, timing and verified measure structures in legacy tablature. */
import fs from 'node:fs';
import path from 'node:path';
import { createHash } from 'node:crypto';
import { Environment, Settings, importer, io, meta } from '@coderline/alphatab';
import { openGpx, writeGpxScore, writeGpxMember } from './gpx_container.mjs';
import { readGpxTargets, applyGpxTargets, spliceGpxMeasure, renameGpxTracks, replaceGpxBeatNote,
    spliceGpxTrack, splitGpxRestNote, applyGpxTechnique, gpxTechniqueContext, rawGpxTechnique, gpxDurationTarget,
    gpxGracePartners, moveGpxFingering } from './gpx_note_targets.mjs';
import { editGpxTrackViews } from './gpx_track_views.mjs';
import { bindLegacyDurations, ordinaryRestSplit, ordinaryRhythm, writeLegacyDuration, writeLegacyBeatNote,
    writeLegacyRestNote } from './legacy_gp_duration.mjs';
import { bindLegacyMeasures, masterSignature, spliceLegacyMeasure, validateMeasureRoundtrip } from './legacy_gp_measures.mjs';
import { applyTrackSplices, bindLegacyTrackClocks, legacyTrackRoom, spliceLegacyTrack } from './legacy_gp_tracks.mjs';
import { applyLegacyTechnique, bindLegacyTechniques, legacyTechniqueContext, rawLegacyTechnique } from './legacy_gp_techniques.mjs';
import { legacyFingeringPlanner, nativeBinaryFingering, nativeBinaryFingeringTarget, nativeNoteBytes, ringingDuration,
    preservesBinaryGraceOrder, stringRelations } from './legacy_gp_fingering.mjs';

const maxBytes = 16 * 1024 * 1024;
const maxNotes = 150_000;
const ppqn = 960;
const extensions = new Map([['.gp3', 3], ['.gp4', 4], ['.gp5', 5], ['.gpx', 6]]);
const digest = bytes => createHash('sha256').update(bytes).digest('hex');

function readBytes(file) {
    const size = fs.statSync(file).size;
    if (size <= 0 || size > maxBytes) throw Error('LEGACY_GP_SIZE');
    const bytes = fs.readFileSync(file);
    if (bytes.length !== size) throw Error('LEGACY_GP_SOURCE_CHANGED');
    return bytes;
}

function readModel(bytes, major) {
    if (meta.version !== '1.8.4') throw Error('LEGACY_GP_UNSUPPORTED');
    if (major === 6) {
        const archive = openGpx(bytes);
        const score = importer.ScoreLoader.loadScoreFromBytes(new Uint8Array(bytes), new Settings());
        const plan = readGpxTargets(archive.entries.get('score.gpif').content, score);
        const fingering = legacyFingeringPlanner(score, plan.techniqueTarget, gpxGracePartners);
        const durations = new WeakMap();
        const durationTarget = beat => {
            if (!durations.has(beat)) durations.set(beat, gpxDurationTarget(plan, beat));
            return durations.get(beat);
        };
        const getBeatEncoding = beat => {
            // GPIF adds the track's starting instrument to the first rendered
            // beat even when the underlying beat contains only a plain rest.
            const startingProgram = automation => automation.type === 2 && beat.index === 0 &&
                beat.voice.bar.index === 0 && automation.value === beat.voice.bar.staff.track.playbackInfo.program;
            if (!plan.beatTarget(beat) || beat.automations.some(automation => !startingProgram(automation)) ||
                    beat.lyrics?.some(Boolean) || beat.text ||
                    beat.whammyBarType || beat.tupletNumerator > 1 || beat.tremoloSpeed) return null;
            return { ticks: beat.displayDuration };
        };
        return { ...projectModel(score, note => plan.target(note), durationTarget, getBeatEncoding,
            note => gpxTechniqueContext(plan, note), fingering),
            major, archive, plan, score, fingering, getBeatEncoding, tempoFields: plan.tempos, canAddTrack: Boolean(plan.trackRoom.length) };
    }
    return readBinaryModel(bytes, major);
}

function readBinaryModel(bytes, major) {
    // These offsets mirror readNote in the pinned reader. The byte must match
    // the returned model note before it is exposed as an edit target.
    const importer = Environment.buildImporters().find(candidate => candidate.name === 'Guitar Pro 3-5');
    if (!importer || typeof importer.readNote !== 'function') throw Error('LEGACY_GP_UNSUPPORTED');
    const notesByObject = new WeakMap();
    const tempoFields = bindBinaryTempoOffsets(importer, bytes, major);
    const measureLayout = bindLegacyMeasures(importer);
    const clocks = bindLegacyTrackClocks(importer, bytes, major);
    const readNote = importer.readNote;
    importer.readNote = function(track, bar, voice, beat, stringIndex) {
        const start = this.data.position;
        const flags = bytes[start];
        const recorded = (flags & 32) !== 0;
        const noteType = recorded ? bytes[start + 1] : 0;
        const durationBytes = (flags & 1) !== 0 && major < 5 ? 2 : 0;
        const dynamicsBytes = (flags & 16) !== 0 ? 1 : 0;
        const fretOffset = recorded ? start + 2 + durationBytes + dynamicsBytes : -1;
        const note = readNote.call(this, track, bar, voice, beat, stringIndex);
        if (noteType === 1 && (flags & 8) === 0 && fretOffset >= 0 &&
                fretOffset < this.data.position && bytes[fretOffset] === note.fret) {
            notesByObject.set(note, fretOffset);
        }
        return note;
    };
    const rhythms = bindLegacyDurations(importer, bytes, major);
    const { records: techniqueRecords, gracePartners } = bindLegacyTechniques(importer, bytes, major);
    const contents = /^FICHIER GUITAR PRO v([345])\.\d+$/.exec(bytes.subarray(1, 1 + bytes[0]).toString('ascii'));
    if (!contents || Number(contents[1]) !== major) throw Error('LEGACY_GP_UNSUPPORTED');
    importer.init(io.ByteBuffer.fromBuffer(new Uint8Array(bytes)), new Settings());
    const score = importer.readScore();
    measureLayout.end = importer.data.position;
    if (Math.floor(importer._versionNumber / 100) !== major || !score.tracks.length || !score.masterBars.length) {
        throw Error('LEGACY_GP_UNSUPPORTED');
    }
    const nativeFingeringTarget = nativeBinaryFingeringTarget(bytes, techniqueRecords, gracePartners, major);
    const fingering = legacyFingeringPlanner(score, nativeFingeringTarget,
        note => gracePartners.has(note) ? [gracePartners.get(note)] : [],
        targets => preservesBinaryGraceOrder(targets, gracePartners));
    const model = projectModel(score, note => notesByObject.get(note), rhythms.duration, rhythms.structure,
        note => legacyTechniqueContext(note, techniqueRecords, major), fingering);
    return { ...model, score, major, version: importer._versionNumber, measureLayout, clocks, techniqueRecords, gracePartners, fingering,
        nativeFingeringTarget, getBeatEncoding: rhythms.structure,
        voiceCountAt: rhythms.voiceCountAt,
        tempoFields: tempoFields[0]?.value === model.bpm ? tempoFields : [], canAddTrack: Boolean(legacyTrackRoom(bytes, { score, measureLayout }).length) };
}

function bindBinaryTempoOffsets(importer, bytes, major) {
    const fields = [];
    const readValue = offset => offset >= 0 && offset + 4 <= bytes.length ? bytes.readInt32LE(offset) : 0;
    const afterLabel = offset => {
        const length = readValue(offset);
        return length > 0 ? offset + 4 + length : -1;
    };
    const opening = major === 3 ? 'readScoreInformation' : major === 4 ? 'readLyrics' : 'readPageSetup';
    const readOpening = importer[opening];
    importer[opening] = function(...args) {
        const output = readOpening.apply(this, args);
        const offset = this.data.position;
        const start = major === 3 ? offset + 1 : major === 5 ? afterLabel(offset) : offset;
        fields.push({ start, value: readValue(start) });
        return output;
    };
    const readMix = importer.readMixTableChange;
    importer.readMixTableChange = function(beat) {
        const offset = this.data.position + (major === 5 ? 23 : 7);
        const start = major === 5 ? afterLabel(offset) : offset;
        const value = readValue(start);
        const previous = beat.automations.length;
        const result = readMix.call(this, beat);
        if (value > 0 && beat.automations.slice(previous).some(a => a.type === 0 && a.value === value)) fields.push({ start, value });
        return result;
    };
    return fields;
}

function projectModel(score, targetForNote, rhythmForBeat, structureForBeat, techniqueForNote, fingering) {
    const rows = [];
    const comparable = [];
    const targets = [];
    const rhythmTargets = [];
    const modelNotes = [];
    for (const track of score.tracks) for (const staff of track.staves) for (const bar of staff.bars) {
        for (const voice of bar.voices) for (const beat of voice.beats) for (const note of beat.notes) {
            if (comparable.length >= maxNotes) throw Error('LEGACY_GP_SIZE');
            const address = [bar.index, staff.index, voice.index, beat.index];
            const midi = note.realValue;
            const string = note.string - 1;
            const duration = beat.displayDuration / ppqn;
            const target = targetForNote(note);
            const rhythm = rhythmForBeat(beat);
            const linked = Boolean(note.tieOrigin || note.tieDestination || note.isTieDestination ||
                note.hammerPullOrigin || note.hammerPullDestination || note.isHammerPullOrigin ||
                note.slideTarget || note.slideOrigin || note.slideInType || note.slideOutType);
            const effected = Boolean(note.isDead || note.harmonicType || note.bendPoints?.length ||
                note.vibrato || beat.graceType || beat.whammyBarType || beat.deadSlapped);
            comparable.push({ address, track: track.index, midi, string, fret: note.fret, duration,
                displayStart: beat.displayStart, playbackStart: beat.playbackStart, playbackDuration: beat.playbackDuration,
                linked, effected });
            targets.push(target);
            rhythmTargets.push(rhythm);
            modelNotes.push(note);
            if (staff.isPercussion || !note.isStringed || string < 0 || string >= staff.tuning.length ||
                    midi < 0 || midi > 127 || note.fret < 0 || note.fret > 36) continue;
            rows.push({ address, track: track.index, midi, string, fret: note.fret, duration,
                beat: (bar.masterBar.start + beat.displayStart) / ppqn,
                modelIndex: comparable.length - 1, editable: target !== undefined && !linked && !effected,
                structuralEditable: target !== undefined && !linked && !effected && Boolean(structureForBeat(beat)),
                durationValues: rhythm?.values ?? [], technique: techniqueForNote(note), fingering: fingering.alternatives(note),
                fingeringGroupSize: fingering.size(note) });
        }
    }
    const tempos = score.masterBars.flatMap(bar => bar.tempoAutomations.map(tempo =>
        [bar.index, tempo.ratioPosition, tempo.value]));
    return { rows, comparable, targets, rhythmTargets, modelNotes, total: comparable.length, bpm: score.tempo, tempos };
}

function patchNotes(bytes, before, edits, rhythms, major, requestedBpm) {
    let output = Buffer.from(bytes);
    const changes = new Map();
    for (const edit of edits) {
        if (!Array.isArray(edit) || edit.length !== 3 || !edit.every(Number.isInteger)) throw Error('LEGACY_GP_PITCH');
        const [index, fret, midi] = edit;
        const row = before.rows[index];
        if (!row?.editable || fret < 0 || fret > 36 || midi !== row.midi + fret - row.fret ||
                midi < 0 || midi > 127 || changes.has(row.modelIndex)) throw Error('LEGACY_GP_PITCH');
        changes.set(row.modelIndex, { fret, midi });
    }
    const rhythmChanges = new Map();
    const restWrites = [];
    const gpxRhythms = [];
    const voiceCounts = new Map();
    const beatDeltas = new Map();
    for (const edit of rhythms) {
        if (!Array.isArray(edit) || edit.length !== 2 || !Number.isInteger(edit[0]) || !Number.isFinite(edit[1]))
            throw Error('LEGACY_GP_RHYTHM');
        const reference = before.rows[edit[0]];
        const target = before.rhythmTargets[reference?.modelIndex];
        const resize = target?.choices.get(edit[1]);
        if (!resize || rhythmChanges.has(target)) throw Error('LEGACY_GP_RHYTHM');
        if (major === 6) gpxRhythms.push({ target, beats: edit[1] });
        else {
            const written = writeLegacyDuration(output, target, edit[1], major);
            restWrites.push(written);
            voiceCounts.set(written.countOffset, (voiceCounts.get(written.countOffset) ?? 0) + written.delta);
        }
        const beat = before.modelNotes[reference.modelIndex].beat;
        beatDeltas.set(beat, resize.rests.length - resize.used);
        rhythmChanges.set(target, { duration: edit[1], rests: resize.rests });
    }
    const tempoScale = requestedBpm === undefined ? 1 : requestedBpm / before.bpm;
    if (tempoScale !== 1 && (!before.tempoFields.length || !Number.isInteger(requestedBpm) ||
            requestedBpm < 30 || requestedBpm > 999)) throw Error('LEGACY_GP_TEMPO');
    if (major === 6 && (changes.size || tempoScale !== 1 || gpxRhythms.length)) {
        const editsByOccurrence = [...changes].map(([index, pitch]) => ({ target: before.targets[index], fret: pitch.fret }));
        const score = applyGpxTargets(before.plan, editsByOccurrence, tempoScale, gpxRhythms);
        output = writeGpxScore(before.archive, score);
    } else if (major !== 6) {
        for (const [index, pitch] of changes) output[before.targets[index]] = pitch.fret;
        if (tempoScale !== 1) {
            for (const field of before.tempoFields) {
                const bpm = Math.round(field.value * tempoScale);
                if (bpm <= 0 || bpm > 10000) throw Error('LEGACY_GP_TEMPO');
                output.writeInt32LE(bpm, field.start);
            }
        }
        for (const [offset, delta] of voiceCounts) output.writeInt32LE(output.readInt32LE(offset) + delta, offset);
        if (restWrites.length) {
            const spans = [];
            let cursor = 0;
            for (const rest of restWrites.sort((left, right) => left.from - right.from)) {
                if (rest.from < cursor) throw Error('LEGACY_GP_RHYTHM');
                spans.push(output.subarray(cursor, rest.from), rest.value);
                cursor = rest.to;
            }
            output = Buffer.concat([...spans, output.subarray(cursor)]);
        }
    }
    const after = readModel(output, major);
    const expectedBpm = requestedBpm ?? before.bpm;
    if (before.comparable.length !== after.comparable.length || before.rows.length !== after.rows.length ||
            Math.abs(expectedBpm - after.bpm) > 0.001 || before.tempos.length !== after.tempos.length) throw Error('LEGACY_GP_ROUNDTRIP');
    for (const [index, [bar, at, tempo]] of before.tempos.entries()) {
        const result = after.tempos[index];
        if (bar !== result[0] || at !== result[1] || Math.abs(tempo * tempoScale - result[2]) > (major === 6 ? 0.001 : 0.501))
            throw Error('LEGACY_GP_ROUNDTRIP');
    }
    const voiceShifts = new WeakMap();
    function readShifts(voice) {
        if (!voiceShifts.has(voice)) {
            let delta = 0;
            voiceShifts.set(voice, voice.beats.map(beat => {
                const current = delta;
                delta += beatDeltas.get(beat) ?? 0;
                return current;
            }));
        }
        return voiceShifts.get(voice);
    }
    for (const [index, row] of before.comparable.entries()) {
        const expected = changes.has(index) ? { ...row, ...changes.get(index) } : row;
        const rhythm = rhythmChanges.get(before.rhythmTargets[index]);
        const actual = after.comparable[index];
        const beat = before.modelNotes[index].beat;
        const shiftedIndex = beat.index + (rhythmChanges.size ? readShifts(beat.voice)[beat.index] : 0);
        if (rhythm) {
            const restoredBeat = after.modelNotes[index].beat;
            const rests = restoredBeat.voice.beats.slice(restoredBeat.index + 1, restoredBeat.index + 1 + rhythm.rests.length);
            if (rests.length !== rhythm.rests.length || rests.some((rest, index) =>
                !rest.isRest || rest.displayDuration !== rhythm.rests[index] || rest.playbackDuration !== rhythm.rests[index]))
                throw Error('LEGACY_GP_ROUNDTRIP');
        }
        const requested = { ...expected, address: [...expected.address.slice(0, 3), shiftedIndex] };
        if (rhythm) {
            requested.duration = rhythm.duration;
            requested.playbackDuration = rhythm.duration * ppqn;
        }
        if (JSON.stringify(requested) !== JSON.stringify(actual)) throw Error('LEGACY_GP_ROUNDTRIP');
        if (major !== 6 && !restWrites.length && before.targets[index] !== after.targets[index]) throw Error('LEGACY_GP_ROUNDTRIP');
    }
    return { after, output };
}

function writeNewFile(destination, bytes) {
    const fd = fs.openSync(destination, 'wx');
    try {
        fs.writeFileSync(fd, bytes);
        fs.closeSync(fd);
    } catch (error) {
        try { fs.closeSync(fd); } catch { /* File may already be closed. */ }
        fs.rmSync(destination, { force: true });
        throw error;
    }
}

function renameTracks(bytes, before, edits, major) {
    if (!Array.isArray(edits) || edits.length > before.score.tracks.length) throw Error('LEGACY_GP_STRUCTURE');
    const names = new Map();
    for (const edit of edits) {
        if (!Array.isArray(edit) || edit.length !== 2) throw Error('LEGACY_GP_STRUCTURE');
        const [index, raw] = edit;
        if (!Number.isInteger(index) || index < 0 || index >= before.score.tracks.length || names.has(index) ||
                typeof raw !== 'string' || !raw.trim() || /[\u0000-\u001f\u007f]/u.test(raw) ||
                (major === 6 ? [...raw].length > 120 : Buffer.byteLength(raw, 'utf8') > 40)) throw Error('LEGACY_GP_STRUCTURE');
        names.set(index, raw);
    }
    if (major === 6) return writeGpxScore(before.archive, renameGpxTracks(before.plan.text, names));
    const result = Buffer.from(bytes);
    for (const [index, name] of names) {
        const field = before.measureLayout.trackNames[index];
        if (!Number.isInteger(field) || result[field] > 40) throw Error('LEGACY_GP_STRUCTURE');
        const value = Buffer.from(name);
        result[field] = value.length;
        value.copy(result, field + 1);
    }
    return result;
}

const invalidStructure = () => Error('LEGACY_GP_STRUCTURE');
const legacyNoteRelations = ['tieOrigin', 'tieDestination', 'hammerPullOrigin', 'hammerPullDestination',
    'slideOrigin', 'slideTarget', 'effectSlurOrigin', 'effectSlurDestination'];

const unchangedBeat = beat => beat.index;

function noteLocation(beat, string, map = unchangedBeat) {
    const { voice } = beat;
    const { bar } = voice;
    return [bar.staff.track.index, bar.index, bar.staff.index, voice.index, map(beat), string].join('/');
}

function compareWrittenNotes(model, map = unchangedBeat) {
    const result = new Map();
    for (let index = 0; index < model.comparable.length; index++) {
        const note = model.modelNotes[index];
        const key = noteLocation(note.beat, model.comparable[index].string, map);
        if (result.has(key)) {
            // Percussion can legitimately include several drums at one beat.
            // Their native stored offsets are untouched by a string note edit.
            result.get(key).push(noteFingerprint(model, index, map));
        } else result.set(key, [noteFingerprint(model, index, map)]);
    }
    return result;
}

function noteFingerprint(model, index, map = unchangedBeat) {
    const note = model.modelNotes[index];
    const links = legacyNoteRelations.map(field => note[field] ? noteLocation(note[field].beat, note[field].string - 1, map) : null);
    const row = model.comparable[index];
    const address = [...row.address.slice(0, 3), map(note.beat)];
    return [{ ...row, address }, note.dynamics, note.accidentalMode, note.leftHandFinger, note.rightHandFinger, links];
}

function selectedBeat(before, track, start, duration) {
    if (!Number.isInteger(track) || !Number.isFinite(start) || !Number.isFinite(duration)) throw invalidStructure();
    const scoreTrack = before.score.tracks[track];
    if (!scoreTrack || start < 0 || duration <= 0) throw invalidStructure();
    const ticks = start * ppqn;
    const length = Math.round(duration * ppqn);
    const master = before.score.masterBars.findLast(bar => bar.start <= ticks + 0.0001);
    if (!master || ticks >= master.start + master.calculateDuration()) throw invalidStructure();
    const candidates = scoreTrack.staves.flatMap(staff => staff.bars[master.index].voices.flatMap(voice =>
        voice.beats.filter(beat => !beat.isEmpty && !beat.graceType && before.getBeatEncoding(beat))));
    const matches = candidates.filter(beat => Math.abs(master.start + beat.displayStart - ticks) < 0.0001 &&
        Math.abs(beat.displayDuration - duration * ppqn) < 0.0001);
    if (matches.length === 1) return { beat: matches[0] };
    if (matches.length || Math.abs(length - duration * ppqn) > 0.0001 || !ordinaryRhythm(length)) throw invalidStructure();
    const allowed = candidates.flatMap(beat => {
        if (!beat.isRest || beat.displayDuration !== beat.playbackDuration) return [];
        const offset = ticks - master.start - beat.displayStart;
        const onGrid = Math.round(offset);
        if (Math.abs(offset - onGrid) > 0.0001 || onGrid < 0 || onGrid + length > beat.displayDuration) return [];
        const prefix = ordinaryRestSplit(onGrid);
        const suffix = ordinaryRestSplit(beat.displayDuration - onGrid - length);
        return prefix && suffix ? [{ beat, partition: { ticks: [...prefix, length, ...suffix], noteIndex: prefix.length } }] : [];
    });
    if (allowed.length !== 1) throw invalidStructure();
    return allowed[0];
}

function insertedFingering(beat, requested) {
    const { staff } = beat.voice.bar;
    if (staff.isPercussion || !staff.tuning.length || staff.tuning.length > 7 || !Number.isInteger(requested.midi) ||
            requested.midi < 0 || requested.midi > 127) throw invalidStructure();
    const occupied = new Set(beat.notes.map(note => note.string - 1));
    const candidates = [];
    for (let string = 0; string < staff.tuning.length; string++) {
        if (occupied.has(string)) continue;
        const fret = requested.midi - staff.tuning[staff.tuning.length - 1 - string] - staff.capo + staff.transpositionPitch;
        if (!Number.isInteger(fret) || fret < 0 || fret > 36) continue;
        if (requested.string < 0 || (requested.string === string && requested.fret === fret)) candidates.push({ string, fret });
    }
    candidates.sort((left, right) => left.fret - right.fret);
    if (!candidates.length) throw invalidStructure();
    return candidates[0];
}

function replaceWrittenNote(bytes, before, edit, major) {
    if (!edit) throw invalidStructure();
    const inserting = edit.action === 'insert';
    let beat, string, fret, partition;
    if (inserting) {
        ({ beat, partition } = selectedBeat(before, edit.track, edit.beat, edit.duration));
        ({ string, fret } = insertedFingering(beat, edit));
    } else {
        if (edit.action !== 'remove' || !Number.isInteger(edit.index)) throw invalidStructure();
        const row = before.rows[edit.index];
        if (!row?.editable) throw invalidStructure();
        const note = before.modelNotes[row.modelIndex];
        beat = note.beat;
        string = row.string;
        fret = null;
    }
    const target = before.getBeatEncoding(beat);
    if (!target || target.ticks !== beat.displayDuration || target.ticks !== beat.playbackDuration ||
            beat.fermata || beat.isLegatoOrigin || beat.isLegatoDestination || beat.graceType) throw invalidStructure();
    let output;
    if (partition) {
        output = major === 6 ? writeGpxScore(before.archive, splitGpxRestNote(before.plan, beat, partition, string, fret))
            : writeLegacyRestNote(bytes, target, beat.voice, before.voiceCountAt(beat.voice), partition, string, fret, major);
    } else {
        output = major === 6 ? writeGpxScore(before.archive, replaceGpxBeatNote(before.plan, beat, string, fret))
            : writeLegacyBeatNote(bytes, target, beat.voice.bar.staff, string, fret, major);
    }
    const after = readModel(output, major);
    const moved = partition ? partition.ticks.length - 1 : 0;
    const map = original => original.index + (original.voice === beat.voice && original.index > beat.index ? moved : 0);
    const key = noteLocation(beat, string, original => original.index + (partition?.noteIndex ?? 0));
    const previous = compareWrittenNotes(before, map);
    const next = compareWrittenNotes(after);
    const affected = inserting ? next.get(key) : previous.get(key);
    if (affected?.length !== 1 || after.score.masterBars.length !== before.score.masterBars.length ||
            JSON.stringify(after.tempos) !== JSON.stringify(before.tempos)) throw invalidStructure();
    if (inserting) {
        const [added, , , , , links] = affected[0];
        if (added.midi !== edit.midi || added.fret !== fret || added.duration !== edit.duration ||
                added.linked || added.effected || links.some(Boolean))
            throw invalidStructure();
        next.delete(key);
    } else previous.delete(key);
    if (previous.size !== next.size || [...previous].some(([where, old]) => JSON.stringify(old) !== JSON.stringify(next.get(where))))
        throw invalidStructure();
    const index = inserting ? after.rows.findIndex(row => noteLocation(after.modelNotes[row.modelIndex].beat, row.string) === key) : -1;
    if (inserting && index < 0) throw invalidStructure();
    const movedBeats = moved ? [...noteLocation(beat, 0).split('/').slice(0, 5).map(Number), moved] : [];
    return { after, output, index, movedBeats };
}

function updateWrittenTechnique(bytes, before, request, major) {
    const index = request.index;
    if (!Number.isInteger(index) || !before.rows[index]?.technique || !request.edit) throw Error('LEGACY_GP_TECHNIQUE');
    const selected = before.rows[index].modelIndex;
    const original = before.modelNotes[selected];
    const adjacent = request.edit?.action === 'connection' ? original.beat.nextBeat?.notes.find(note => note.string === original.string) : null;
    const output = major === 6 ? writeGpxScore(before.archive, applyGpxTechnique(before.plan, original, request.edit)) :
        applyLegacyTechnique(bytes, original, before.techniqueRecords, major, request.edit);
    const after = readModel(output, major);
    if (before.modelNotes.length !== after.modelNotes.length || before.score.masterBars.length !== after.score.masterBars.length ||
        JSON.stringify(before.tempos) !== JSON.stringify(after.tempos)) throw Error('LEGACY_GP_ROUNDTRIP');
    const raw = (snapshot, note) => major === 6 ? rawGpxTechnique(snapshot.plan, note) :
        JSON.stringify(rawLegacyTechnique(note, snapshot.techniqueRecords));
    for (const [i, source] of before.modelNotes.entries()) {
        const result = after.modelNotes[i];
        const { linked: oldLink, effected: oldEffect, midi: oldMidi, ...start } = before.comparable[i];
        const { linked: newLink, effected: newEffect, midi: newMidi, ...end } = after.comparable[i];
        if (source.realValueWithoutHarmonic !== result.realValueWithoutHarmonic || JSON.stringify(start) !== JSON.stringify(end) ||
                source.isTieDestination !== result.isTieDestination || i !== selected && (oldMidi !== newMidi || oldEffect !== newEffect ||
                source !== adjacent && (oldLink !== newLink || raw(before, source) !== raw(after, result))))
            throw Error('LEGACY_GP_ROUNDTRIP');
    }
    const result = after.rows[index]?.technique;
    const edit = request.edit;
    const sameCurve = major === 6 && (Object.keys(result?.bends ?? {}).length === Object.keys(edit.bends ?? {}).length &&
        Object.entries(edit.bends ?? {}).every(([key, value]) => result?.bends?.[key] === value));
    if (!result || (edit.action === 'marks' && JSON.stringify(result.marks) !== JSON.stringify([...edit.marks].sort())) ||
        (edit.action === 'curve' && (major === 6 ? !sameCurve : JSON.stringify(result.points) !== JSON.stringify(edit.points))) ||
        (edit.action === 'harmonic' && ((result.harmonic.HarmonicType ?? '') !== (edit.harmonic.HarmonicType ?? '') ||
            (result.harmonic.HarmonicFret ?? 0) !== (edit.harmonic.HarmonicFret ?? 0))) ||
        (edit.action === 'connection' && result.connection.active !== edit.mark)) throw Error('LEGACY_GP_ROUNDTRIP');
    if (edit.action === 'connection') {
        const origin = after.modelNotes[selected];
        const target = after.modelNotes[before.modelNotes.indexOf(adjacent)];
        if ((['shift_slide', 'legato_slide'].includes(edit.mark) && origin.slideTarget !== target) ||
            (['hammer_on', 'pull_off'].includes(edit.mark) && origin.hammerPullDestination !== target))
            throw Error('LEGACY_GP_ROUNDTRIP');
    }
    return { after, output, index };
}

function updateWrittenFingering(bytes, before, request, major) {
    const row = before.rows[request.index];
    const tone = before.modelNotes[row?.modelIndex];
    const moves = tone && before.fingering.move(tone, request.string);
    if (!Number.isInteger(request.index) || !Number.isInteger(request.string) || !Number.isInteger(request.fret) ||
            !moves || moves.get(tone)?.fret !== request.fret) throw Error('LEGACY_GP_PITCH');
    const output = major === 6 ? writeGpxScore(before.archive, moveGpxFingering(before.plan, moves)) :
        nativeBinaryFingering(bytes, moves, before.nativeFingeringTarget, before.gracePartners);
    const after = readModel(output, major);
    const destinations = new Set([...moves].map(([note, change]) => noteLocation(note.beat, change.string)));
    const stored = (source, snapshot, planned) => {
        const notes = new Map();
        for (const [i, note] of snapshot.modelNotes.entries()) {
            const change = planned.get(note);
            const string = change?.string ?? note.string - 1;
            const fret = change?.fret ?? note.fret;
            const location = noteLocation(note.beat, string);
            if (!notes.has(location)) notes.set(location, []);
            let raw = major === 6 ? rawGpxTechnique(snapshot.plan, note) :
                nativeNoteBytes(source, note, snapshot.techniqueRecords, major, destinations.has(location));
            if (major === 6 && destinations.has(location) && raw !== null)
                raw = raw.replace(/(<(?:Fret|String)>)[\s\d+-]+(<\/(?:Fret|String)>)/g, '$1$2');
            const links = stringRelations.map(key => {
                const linked = note[key];
                return linked ? noteLocation(linked.beat, planned.get(linked)?.string ?? linked.string - 1) : null;
            });
            const grace = major === 6 ? gpxGracePartners(note) : [snapshot.gracePartners.get(note)].filter(Boolean);
            const ornamentOwners = grace.map(member => noteLocation(member.beat, planned.get(member)?.string ?? member.string - 1));
            notes.get(location).push([{ ...snapshot.comparable[i], string, fret }, note.dynamics, note.accidentalMode,
                note.leftHandFinger, note.rightHandFinger, links, note.isTieDestination, note.isHammerPullOrigin,
                note.slideOutType, note.slideInType, note.isLetRing, ringingDuration(note),
                note.beat.graceType, ornamentOwners, note.trillValue, note.trillSpeed, raw]);
        }
        return notes;
    };
    const original = stored(bytes, before, moves);
    const moved = stored(output, after, new Map());
    const afterIndices = new Map(after.rows.map((item, index) => [noteLocation(after.modelNotes[item.modelIndex].beat, item.string), index]));
    const index = afterIndices.get(noteLocation(tone.beat, request.string));
    if (!Number.isInteger(index) || original.size !== moved.size || JSON.stringify(before.tempos) !== JSON.stringify(after.tempos) ||
        [...original].some(([where, contents]) => JSON.stringify(contents) !== JSON.stringify(moved.get(where))))
        throw Error('LEGACY_GP_ROUNDTRIP');
    const fingeringMoves = before.rows.flatMap((item, prior) => {
        const note = before.modelNotes[item.modelIndex];
        const change = moves.get(note);
        return change ? [[prior, afterIndices.get(noteLocation(note.beat, change.string))]] : [];
    });
    if (fingeringMoves.length !== moves.size || fingeringMoves.some(entry => !Number.isInteger(entry[1])))
        throw Error('LEGACY_GP_ROUNDTRIP');
    return { after, output, index, fingeringMoves };
}

function editTracks(bytes, model, edit) {
    if (edit?.action === 'add') {
        if (!model.canAddTrack || typeof edit.name !== 'string' || !edit.name.trim() || /[\u0000-\u001f\u007f]/u.test(edit.name) ||
                (model.major === 6 ? [...edit.name].length > 120 : Buffer.byteLength(edit.name, 'utf8') > 40)) throw invalidStructure();
    } else if (edit?.action !== 'remove' || !Number.isInteger(edit.track) || !model.score.tracks[edit.track] ||
            model.score.tracks.length < 2) throw invalidStructure();
    if (model.major !== 6) return spliceLegacyTrack(bytes, model, edit);
    const members = editGpxTrackViews(model.archive, model.score.tracks.length, edit.track ?? -1);
    let output = writeGpxScore(model.archive, spliceGpxTrack(model.plan.text, model.score, edit));
    for (const [entry, content] of members) output = writeGpxMember(openGpx(output), entry, content);
    return { output, clocks: [] };
}

function validateTracks(before, after, edit, oldBytes, newBytes, clocks) {
    const added = edit.action === 'add';
    const original = before.score.tracks.filter((_, slot) => added || slot !== edit.track);
    if (after.score.tracks.length !== original.length + Number(added) || before.bpm !== after.bpm ||
            JSON.stringify(before.score.masterBars.map(masterSignature)) !== JSON.stringify(after.score.masterBars.map(masterSignature)))
        throw invalidStructure();
    function signature(track) {
        const audio = track.playbackInfo;
        return [track.name, track.shortName, track.isVisibleOnMultiTrack,
            audio.port, audio.program, audio.bank, audio.volume, audio.balance,
            audio.isMute, audio.isSolo, track.staves.map(staff => [staff.tuning, staff.capo, staff.showStandardNotation,
                staff.showTablature, staff.showSlash, staff.showNumbered, staff.isPercussion])];
    }
    for (const [slot, track] of original.entries()) {
        if (JSON.stringify(signature(track)) !== JSON.stringify(signature(after.score.tracks[slot]))) throw invalidStructure();
        if (before.major !== 6) {
            const span = before.measureLayout.tracks[track.index];
            const current = after.measureLayout.tracks[slot];
            if (!oldBytes.subarray(span.from, span.to).equals(newBytes.subarray(current.from, current.to))) throw invalidStructure();
            for (const [bar, spans] of before.measureLayout.trackBars.entries()) {
                const originalPart = spans[track.index];
                const survivingPart = after.measureLayout.trackBars[bar][slot];
                const intentional = clocks.filter(patch => patch.from >= originalPart.from && patch.to <= originalPart.to);
                const expected = intentional.length ? applyTrackSplices(oldBytes, intentional, originalPart.from, originalPart.to)
                    : oldBytes.subarray(originalPart.from, originalPart.to);
                if (!expected.equals(newBytes.subarray(survivingPart.from, survivingPart.to)))
                    throw invalidStructure();
            }
        }
    }
    const expected = before.comparable.flatMap(note => added || note.track !== edit.track ? [{ ...note,
        track: note.track - Number(!added && note.track > edit.track) }] : []);
    if (JSON.stringify(expected) !== JSON.stringify(after.comparable)) throw invalidStructure();
    if (added) {
        const last = after.score.tracks.at(-1);
        if (last.name !== edit.name || last.playbackInfo.program !== 24 || last.staves.length !== 1 ||
                String(last.staves[0].tuning) !== '64,59,55,50,45,40') throw invalidStructure();
        if (last.staves[0].bars.some(bar => bar.voices[0].beats.reduce((ticks, beat) => ticks + beat.displayDuration, 0) !==
                bar.masterBar.calculateDuration())) throw invalidStructure();
    }
}

function processFile(action, source, destination, request) {
    const major = extensions.get(path.extname(source ?? '').toLowerCase());
    if (!major) throw Error('LEGACY_GP_UNSUPPORTED');
    const bytes = readBytes(source);
    const hash = digest(bytes);
    const before = readModel(bytes, major);
    if (action === 'inspect') return projectReport(before, hash);
    if (action !== 'compile' || !destination || !request) throw Error('LEGACY_GP_UNSUPPORTED');
    const patch = JSON.parse(readBytes(request).toString('utf8'));
    if (patch.hash !== hash) throw Error('LEGACY_GP_SOURCE_CHANGED');
    if (!Array.isArray(patch.edits) || patch.edits.length > before.rows.length) throw Error('LEGACY_GP_PITCH');
    const rhythms = patch.rhythms === undefined ? [] : patch.rhythms;
    if (!Array.isArray(rhythms) || rhythms.length > before.rows.length) throw Error('LEGACY_GP_RHYTHM');
    let { after, output } = patchNotes(bytes, before, patch.edits, rhythms, major, patch.bpm);
    if (patch.trackNames !== undefined) {
        const renamed = renameTracks(output, after, patch.trackNames, major);
        const reopened = readModel(renamed, major);
        const names = new Map(patch.trackNames);
        if (reopened.score.tracks.length !== after.score.tracks.length ||
                reopened.score.tracks.some((track, i) => track.name !== (names.get(i) ?? after.score.tracks[i].name)) ||
                JSON.stringify(after.comparable) !== JSON.stringify(reopened.comparable) ||
                JSON.stringify(after.tempos) !== JSON.stringify(reopened.tempos)) throw Error('LEGACY_GP_STRUCTURE');
        after = reopened;
        output = renamed;
    }
    if (patch.measure !== undefined) {
        if (!Array.isArray(patch.measure) || patch.measure.length !== 2 || typeof patch.measure[1] !== 'boolean')
            throw Error('LEGACY_GP_STRUCTURE');
        const [bar, insert] = patch.measure;
        const changed = major === 6
            ? writeGpxScore(after.archive, spliceGpxMeasure(after.archive, after.score, bar, insert))
            : spliceLegacyMeasure(output, after.score, after.measureLayout, major, bar, insert);
        const reopened = readModel(changed, major);
        validateMeasureRoundtrip(after, reopened, bar, insert);
        after = reopened;
        output = changed;
    }
    let editIndex = -1;
    let movedBeats = [];
    let fingeringMoves = [];
    if (patch.note !== undefined) {
        const edited = patch.note.action === 'technique' ? updateWrittenTechnique(output, after, patch.note, major) :
            patch.note.action === 'fingering' ? updateWrittenFingering(output, after, patch.note, major) :
                replaceWrittenNote(output, after, patch.note, major);
        ({ after, output, index: editIndex, movedBeats = [], fingeringMoves = [] } = edited);
    }
    if (patch.track !== undefined) {
        const { output: changed, clocks } = editTracks(output, after, patch.track);
        const reopened = readModel(changed, major);
        validateTracks(after, reopened, patch.track, output, changed, clocks);
        after = reopened;
        output = changed;
    }
    writeNewFile(destination, output);
    return { ...projectReport(after, digest(output)), editIndex, movedBeats, fingeringMoves };
}

function projectReport(model, hash) {
    return { rows: model.rows, total: model.total, bpm: model.bpm, hash, measures: model.score.masterBars.length,
        trackNames: model.score.tracks.map(track => track.name), tempoEditable: model.tempoFields.length > 0,
        canAddTrack: model.canAddTrack };
}

try {
    console.log(JSON.stringify({ ok: true, ...processFile(...process.argv.slice(2)) }));
} catch (error) {
    console.log(JSON.stringify({ ok: false, error: error.code ?? error.message }));
    process.exitCode = 1;
}
