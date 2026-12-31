/** Convert a legacy Guitar Pro file into a separate, validated Guitar Pro 7 copy. */
import fs from 'node:fs';
import path from 'node:path';
import * as alphaTab from '../../runtime/alphatab/alphaTab.mjs';

const maxBytes = 16 * 1024 * 1024;
const legacyExtensions = new Set(['.gp3', '.gp4', '.gp5', '.gpx']);
const cannotLink = new Set(['ENOSYS', 'ENOTSUP', 'EOPNOTSUPP', 'EPERM', 'EXDEV']);

function readScore(bytes) {
    try {
        return alphaTab.importer.ScoreLoader.loadScoreFromBytes(new Uint8Array(bytes), new alphaTab.Settings());
    } catch {
        throw new Error('GP_PARSE');
    }
}

function scoreSnapshot(score) {
    const staves = project => score.tracks.map(track => track.staves.map(project));
    const beats = project => staves(staff => staff.bars.map(bar => bar.voices.flatMap(voice =>
        voice.beats.flatMap(beat => project(beat, voice)))));
    const notes = project => beats((beat, voice) => beat.notes.map(note => project(note, beat, voice)));
    const layout = item => [item.defaultSystemsLayout, item.systemsLayout, [...(item.lineBreaks ?? [])]];
    return {
        notation: notes((note, beat, voice) => [voice.index, beat.displayStart, beat.displayDuration,
            note.string, note.fret, note.realValue, note.isTieDestination]),
        measures: score.masterBars.map(bar => [bar.timeSignatureNumerator, bar.timeSignatureDenominator, bar.isFreeTime,
            bar.isRepeatStart, bar.repeatCount, bar.alternateEndings,
            bar.tempoAutomations.map(tempo => [tempo.value, tempo.ratioPosition]), [...(bar.directions ?? [])]]),
        tuning: staves(staff => [staff.tuning, staff.capo, staff.transpositionPitch, staff.displayTranspositionPitch]),
        credits: ['title', 'subTitle', 'artist', 'album', 'copyright', 'music', 'words', 'tab', 'instructions', 'notices']
            .map(key => score[key]),
        tracks: score.tracks.map(track => [track.name, track.shortName]),
        layout: [layout(score), score.tracks.map(layout), score.stylesheet,
            staves(staff => [staff.showTablature, staff.showStandardNotation, staff.showSlash, staff.showNumbered])],
        written_marks: beats(beat => beat.text || beat.lyrics?.some(Boolean) ? [[beat.displayStart, beat.text, beat.lyrics]] : []),
        techniques: notes(note => [note.slideInType, note.slideOutType, note.vibrato, note.isPalmMute,
            note.isLetRing, note.isDead, note.isStaccato, note.isHammerPullOrigin, note.harmonicType,
            note.bendPoints?.map(point => [point.offset, point.value])]),
        mix: score.tracks.map(track => ({ ...track.playbackInfo })),
        embedded_audio: [score.backingTrack?.rawAudioFile?.length ?? 0, score.exportFlatSyncPoints()],
    };
}

function validateConversion(source, result) {
    const compare = value => JSON.stringify(value, (_key, member) => (member instanceof Map || member instanceof Set) ? [...member] : member);
    const unchanged = key => compare(source[key]) === compare(result[key]);
    if (!['notation', 'measures', 'tuning'].every(unchanged)) throw new Error('GP_ROUNDTRIP');
    return ['credits', 'tracks', 'layout', 'written_marks', 'techniques', 'mix', 'embedded_audio'].filter(key => !unchanged(key));
}

function publishCopy(source, sourceBytes, destination, converted) {
    // Stage in the target directory, then publish without replacing an existing file.
    const stage = fs.mkdtempSync(path.join(path.dirname(destination), '.gg-gp-'));
    try {
        const copy = path.join(stage, 'score.gp');
        fs.writeFileSync(copy, converted, { flag: 'wx' });
        if (!fs.readFileSync(source).equals(sourceBytes)) throw new Error('SOURCE_CHANGED');
        try {
            fs.linkSync(copy, destination);
        } catch (error) {
            // Some removable volumes cannot hard-link files. Copy exclusively there.
            if (!cannotLink.has(error.code)) throw error;
            fs.copyFileSync(copy, destination, fs.constants.COPYFILE_EXCL);
        }
    } finally {
        fs.rmSync(stage, { recursive: true, force: true });
    }
}

function convert(source, destination) {
    if (!source || !destination || !legacyExtensions.has(path.extname(source).toLowerCase()) ||
            path.extname(destination).toLowerCase() !== '.gp') throw new Error('GP_PARSE');
    const size = fs.statSync(source).size;
    if (size <= 0 || size > maxBytes) throw new Error('GP_PARSE');
    const bytes = fs.readFileSync(source);
    const model = readScore(bytes);
    if (!model.tracks.length || !model.masterBars.length) throw new Error('GP_PARSE');
    const before = scoreSnapshot(model);
    const converted = new alphaTab.exporter.Gp7Exporter().export(model);
    if (converted.length === 0 || converted.length > maxBytes) throw new Error('GP_ROUNDTRIP');
    const lostFields = validateConversion(before, scoreSnapshot(readScore(converted)));
    publishCopy(source, bytes, destination, converted);
    return { ok: true, lost_fields: lostFields };
}

try {
    console.log(JSON.stringify(convert(process.argv[2], process.argv[3])));
} catch (error) {
    console.error(JSON.stringify({ ok: false, error: String(error.code || error.message) }));
    process.exitCode = 1;
}
