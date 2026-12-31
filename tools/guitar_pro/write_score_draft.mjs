/** Write the score editor's independently named tracks as a Guitar Pro 7 file. */
import fs from 'node:fs';
import * as alphaTab from '../../runtime/alphatab/alphaTab.mjs';

const { Score, Track, MasterBar, Bar, Voice, Beat, Note, Chord, Automation, Clef, InstrumentArticulation, MusicFontSymbol,
    BendPoint, BrushType, HarmonicType, KeySignatureType, SlideInType, SlideOutType, VibratoType } = alphaTab.model;
// Binary duration table uses sixteenths of a quarter. Serialized beat units are 1/48 quarter.
const durations = new Map([[96, 1], [64, 1], [48, 2], [32, 2], [24, 4], [16, 4], [12, 8], [8, 8],
    [6, 16], [4, 16], [3, 32], [2, 32], [1, 64]]);
const dottedDurations = new Set([96, 48, 24, 12, 6, 3]);
const naturalHarmonicFrets = new Set([5, 7, 12, 19, 24]);
const sustainedTechniques = new Set(['palm_mute', 'let_ring', 'natural_harmonic']);

function buildScore(draft) {
    const score = new Score();
    score.title = draft.title;
    score.music = draft.credits.composer;
    score.artist = draft.credits.artist;
    score.subTitle = draft.credits.subtitle;
    for (let index = 0; index < draft.measure_count; index++) {
        const master = new MasterBar();
        const header = draft.measures[index];
        master.timeSignatureNumerator = header.numerator;
        master.timeSignatureDenominator = header.denominator;
        const mark = draft.repeat_marks?.[index];
        if (mark) {
            master.isRepeatStart = Boolean(mark.start);
            master.repeatCount = mark.end ? 2 : 0;
            master.alternateEndings = mark.ending ?? 0;
        }
        if (index === 0) master.isAnacrusis = draft.pickup_units > 0;
        if (index === 0 || Object.hasOwn(header.change, 'bpm')) {
            // AlphaTab's tempo unit 2 represents a quarter note.
            master.tempoAutomations.push(Automation.buildTempoAutomation(false, 0, header.bpm, 2));
        }
        score.addMasterBar(master);
    }
    for (const source of draft.tracks) addTrack(score, source, draft.measures);
    score.finish(new alphaTab.Settings());
    return score;
}

function addTrack(score, source, headers) {
    const track = new Track();
    track.name = source.name;
    track.playbackInfo.program = source.program;
    track.playbackInfo.primaryChannel = source.channel;
    track.playbackInfo.secondaryChannel = source.channel;
    track.ensureStaveCount(1);
    score.addTrack(track);

    const staff = track.staves[0];
    staff.stringTuning.tunings = [...source.tuning].reverse();
    staff.showStandardNotation = true;
    staff.showTablature = source.tuning.length > 0;
    staff.isPercussion = source.instrument === 'drums';
    const drumArticulations = staff.isPercussion ? addDrumArticulations(track, source.lanes.flat()) : new Map();
    const heldByLane = source.lanes.map(() => new Map());
    for (const [index, header] of headers.entries()) {
        const bar = new Bar();
        bar.clef = staff.isPercussion ? Clef.Neutral : source.instrument === 'bass' ? Clef.F4 : Clef.G2;
        bar.keySignature = header.key_fifths;
        bar.keySignatureType = header.key_minor ? KeySignatureType.Minor : KeySignatureType.Major;
        staff.addBar(bar);
        for (const [lane, measures] of source.lanes.entries()) {
            heldByLane[lane] = addVoiceToBar(bar, staff, drumArticulations, measures[index], heldByLane[lane]);
        }
    }
}

function addVoiceToBar(bar, staff, drumArticulations, segment, previousTechniques) {
    const voice = new Voice();
    bar.addVoice(voice);
    for (const entry of segment) {
        const beat = new Beat();
        if (entry.triplet_index) {
            beat.duration = ({ 8: 16, 16: 8, 32: 4 })[entry.written_units];
            beat.tupletNumerator = 3;
            beat.tupletDenominator = 2;
        } else {
            beat.duration = durations.get(entry.written_units / 3);
            if (dottedDurations.has(entry.written_units / 3)) beat.dots = 1;
            if (entry.tuplet_stack) {
                const [group] = entry.tuplet_stack;
                beat.tupletNumerator = group.actual;
                beat.tupletDenominator = group.normal;
            }
        }
        voice.addBeat(beat);
        if (entry.harmony) {
            const symbol = new Chord();
            symbol.name = entry.harmony;
            symbol.showDiagram = false;
            symbol.showFingering = false;
            beat.chordId = symbol.uniqueId;
            if (!staff.hasChord(beat.chordId)) staff.addChord(beat.chordId, symbol);
        }
        const techniques = new Map();
        for (const pitch of entry.voices) {
            const note = new Note();
            if (staff.isPercussion) {
                note.percussionArticulation = drumArticulations.get(pitch.midi);
            } else if (staff.showTablature) {
                note.string = pitch.string + 1;
                note.fret = pitch.fret;
                // GP stores the connection on its origin; score.finish links the next note on the string.
                if (pitch.connection_out === 'hammer_on' || pitch.connection_out === 'pull_off') note.isHammerPullOrigin = true;
                else if (pitch.connection_out === 'shift_slide') note.slideOutType = SlideOutType.Shift;
                const marks = pitch.techniques ?? [];
                const held = entry.tie_in ? previousTechniques.get(pitch.string) ?? []
                    : marks.filter(mark => sustainedTechniques.has(mark));
                techniques.set(pitch.string, held);
                for (const mark of entry.tie_in ? [...held, ...marks] : marks)
                    addTechnique(note, mark, pitch.harmonic_value ?? note.fret);
                // AlphaTab measures bend values in quarter tones, and position in 1/60ths.
                for (const point of pitch.bend_points ?? [])
                    note.addBendPoint(new BendPoint(point.offset, point.semitones * 2));
            } else {
                note.octave = Math.floor(pitch.midi / 12);
                note.tone = pitch.midi % 12;
            }
            note.isTieDestination = entry.tie_in || Boolean(pitch.written_tie_in);
            if (pitch.gp_legato) beat.isLegatoOrigin = true;
            beat.addNote(note);
        }
        if (entry.strum) {
            beat.brushType = entry.strum === 'down' ? BrushType.BrushDown : BrushType.BrushUp;
            beat.updateDurations();
            // The brush sweeps over a short part of the written beat, even in long chords.
            const intervals = beat.notes.length - 1;
            beat.brushDuration = Math.max(intervals, Math.floor(Math.min(intervals * 15, 60, beat.playbackDuration / 4)));
        }
        previousTechniques = techniques;
    }
    return previousTechniques;
}

function addTechnique(note, technique, harmonicFret) {
    switch (technique) {
        case 'palm_mute':
            note.isPalmMute = true;
            break;
        case 'let_ring':
            note.isLetRing = true;
            break;
        case 'vibrato':
            note.vibrato = VibratoType.Slight;
            break;
        case 'slide_in_from_below':
            note.slideInType = SlideInType.IntoFromBelow;
            break;
        case 'slide_in_from_above':
            note.slideInType = SlideInType.IntoFromAbove;
            break;
        case 'slide_out_up':
            note.slideOutType = SlideOutType.OutUp;
            break;
        case 'slide_out_down':
            note.slideOutType = SlideOutType.OutDown;
            break;
        case 'natural_harmonic':
            if (harmonicFret !== note.fret || !naturalHarmonicFrets.has(harmonicFret)) {
                throw new Error(`Invalid natural harmonic fret: ${harmonicFret}`);
            }
            note.harmonicType = HarmonicType.Natural;
            note.harmonicValue = harmonicFret;
            break;
        default:
            if (/^(?:prebend|bend)(?:_release)?_(?:half|full)$/.test(technique)) break;
            throw new Error(`Unsupported guitar technique: ${technique}`);
    }
}

function addDrumArticulations(track, bars) {
    const keys = new Map();
    const staffLines = new Map([[35, 8], [36, 7], [38, 3], [41, 6], [42, -1], [43, 6], [44, 9], [45, 5],
        [46, -1], [47, 4], [48, 2], [49, -2], [50, 1], [51, 0], [52, -3], [53, 0], [55, -2], [57, -2], [59, 0]]);
    const cymbals = new Set([42, 44, 46, 49, 51, 52, 53, 55, 57, 59]);
    for (const bar of bars) for (const beat of bar) for (const note of beat.voices) {
        const key = note.midi;
        if (key < 0 || keys.has(key)) continue;
        const symbol = cymbals.has(key) ? MusicFontSymbol.NoteheadXBlack : MusicFontSymbol.NoteheadBlack;
        keys.set(key, track.percussionArticulations.length);
        // Explicit output keys avoid confusing GP articulation IDs with GM keys.
        track.percussionArticulations.push(InstrumentArticulation.create(key, `Drum ${key}`, staffLines.get(key) ?? 3, key, symbol));
    }
    return keys;
}

const [, , source, destination] = process.argv;
const draft = JSON.parse(fs.readFileSync(source, 'utf8'));
fs.writeFileSync(destination, new alphaTab.exporter.Gp7Exporter().export(buildScore(draft)));
