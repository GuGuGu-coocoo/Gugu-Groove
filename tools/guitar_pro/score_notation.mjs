/** Written notation only. Never changes alphaTab's playback model or game targets. */
import * as alphaTab from '../../runtime/alphatab/alphaTab.mjs';

const PPQN = 960;
const DIRECTIONS = ['Fine', 'Segno', 'Segno Segno', 'Coda', 'Double Coda', 'D.C.',
    'D.C. al Coda', 'D.C. al Double Coda', 'D.C. al Fine', 'D.S.', 'D.S. al Coda',
    'D.S. al Double Coda', 'D.S. al Fine', 'D.S.S.', 'D.S.S. al Coda',
    'D.S.S. al Double Coda', 'D.S.S. al Fine', 'To Coda', 'To Double Coda'];

export function modelLeftHandFingering(note) {
    const finger = note.leftHandFinger, F = alphaTab.model.Fingers;
    const text = finger === F.NoOrDead ? '0' : finger === F.Thumb ? 'T'
        : finger >= F.IndexFinger && finger <= F.LittleFinger ? String(finger) : '';
    return text ? { left_hand_finger: text, left_hand_finger_source: 'printed' } : {};
}

export function writtenPosition(beat) {
    const position = { bar: beat.voice.bar.index, beat: beat.displayStart / PPQN };
    if (beat.graceType && beat.graceGroup) position.grace_before = beat.graceGroup.beats.length - beat.graceIndex;
    return position;
}

export function modelNotation(track) {
    const marks = [], spans = [], tuplets = new Set(), slurs = new Set();
    const mark = (beat, kind, fields) => marks.push({ ...writtenPosition(beat),
        staff: beat.voice.bar.staff.index, voice: beat.voice.index, kind, ...fields });
    const span = (first, last, kind, fields = {}) => spans.push({ kind,
        staff: first.voice.bar.staff.index, voice: first.voice.index,
        start: writtenPosition(first), end: writtenPosition(last), ...fields });
    for (const master of track.score.masterBars) {
        const global = { bar: master.index, beat: 0, staff: -1, voice: -1 };
        for (const tempo of master.tempoAutomations) if (tempo.isVisible !== false) {
            marks.push({ ...global, beat: tempo.ratioPosition * master.calculateDuration(false) / PPQN,
                kind: 'tempo', bpm: tempo.value, unit: 4, dots: 0, ...(tempo.text ? { text: tempo.text } : {}) });
        }
        if (master.section) marks.push({ ...global, kind: 'rehearsal',
            text: [master.section.marker, master.section.text].filter(Boolean).join(' — ') });
        for (const direction of master.directions ?? []) if (DIRECTIONS[direction]) {
            marks.push({ ...global, beat: direction === 0 || direction >= 5 ? master.calculateDuration(true) / PPQN : 0,
                kind: direction < 5 ? 'marker' : 'jump', text: DIRECTIONS[direction] });
        }
    }
    let ending = null;
    for (const bar of track.score.masterBars) {
        const mask = bar.alternateEndings;
        if (ending && ending.mask !== mask) { delete ending.mask; ending = null; }
        if (!mask) continue;
        if (!ending) {
            ending = { kind: 'ending', staff: -1, voice: -1, mask, start: { bar: bar.index, beat: 0 },
                text: Array.from({ length: 8 }, (_, i) => mask & 1 << i ? `${i + 1}.` : '').filter(Boolean).join(', '), closed: true };
            spans.push(ending);
        }
        ending.end = { bar: bar.index, beat: bar.calculateDuration(true) / PPQN };
    }
    if (ending) delete ending.mask;
    for (const staff of track.staves) {
        const voices = new Map();
        for (const bar of staff.bars) for (const voice of bar.voices) {
            if (!voices.has(voice.index)) voices.set(voice.index, []);
            voices.get(voice.index).push(...voice.beats.filter(beat => !beat.isEmpty));
        }
        for (const beats of voices.values()) {
            // The model starts with F even when no dynamic was authored. Only
            // explicit non-default values and subsequent changes are printed.
            let previousDynamic = alphaTab.model.DynamicValue.F, hairpin = null;
            for (const beat of beats) {
                if (beat.dynamics !== previousDynamic) {
                    const text = alphaTab.model.DynamicValue[beat.dynamics]?.toLowerCase();
                    if (text) mark(beat, 'dynamic', { text });
                    previousDynamic = beat.dynamics;
                }
                if (beat.chord?.name) mark(beat, 'chord', { text: beat.chord.name });
                if (beat.text) mark(beat, 'text', { text: beat.text });
                for (const [verse, text] of (beat.lyrics ?? []).entries()) if (text) mark(beat, 'lyric', { text, verse: verse + 1 });
                if (beat.fermata) mark(beat, 'fermata', { style: ['short', 'normal', 'long'][beat.fermata.type] ?? 'normal' });
                if (beat.crescendo !== hairpin?.source) {
                    hairpin = null;
                    if (beat.crescendo) {
                        hairpin = { kind: 'hairpin', staff: staff.index, voice: beat.voice.index,
                            start: writtenPosition(beat), end: writtenPosition(beat),
                            direction: beat.crescendo === 1 ? 'crescendo' : 'diminuendo', source: beat.crescendo };
                        spans.push(hairpin);
                    }
                }
                if (hairpin) hairpin.end = { ...writtenPosition(beat), beat: (beat.displayStart + beat.displayDuration) / PPQN };
                const group = beat.tupletGroup;
                if (beat.hasTuplet && group && !tuplets.has(group) && group.beats.length) {
                    tuplets.add(group);
                    span(group.beats[0], group.beats.at(-1), 'tuplet', {
                        number: beat.tupletNumerator, normal: beat.tupletDenominator, bracket: true, show_number: 'actual', level: 0 });
                }
                if (beat.isLegatoOrigin && beat.nextBeat) span(beat, beat.nextBeat, 'slur');
                for (const note of beat.notes) {
                    if (note.accentuated) mark(beat, 'accent', { style: ['', 'accent', 'marcato', 'tenuto'][note.accentuated], source_note_id: note.id });
                    if (note.slurDestination && !slurs.has(note)) {
                        slurs.add(note);
                        span(beat, note.slurDestination.beat, 'slur');
                    }
                }
            }
        }
    }
    for (const item of spans) delete item.source;
    return { marks, spans };
}

export function attachNotation(game, notation) {
    const firstNotes = new Map();
    for (const bar of game.score_bars) for (const event of bar.events) for (const note of event.notes) {
        const source = (game.playable === false ? game.source_notes : game.notes)[note.note_index];
        const key = `${bar.number - 1}/${source.source_note_id}`;
        if (!firstNotes.has(key)) firstNotes.set(key, note.note_index);
    }
    game.score_marks = notation.marks.map(item => {
        const result = { ...item };
        if (item.source_note_id !== undefined) {
            const index = firstNotes.get(`${item.bar}/${item.source_note_id}`);
            if (index !== undefined) result.note_index = index;
            delete result.source_note_id;
        }
        return result;
    }).sort((a, b) => a.bar - b.bar || a.beat - b.beat);
    const endpoint = point => {
        const { source_note_id, ...result } = point;
        const index = firstNotes.get(`${point.bar}/${source_note_id}`);
        if (index !== undefined) result.note_index = index;
        return result;
    };
    game.score_spans = notation.spans.map(span => ({ ...span, start: endpoint(span.start), end: endpoint(span.end) }));
}
