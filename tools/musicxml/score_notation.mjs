/** Preserve MusicXML display instructions that the playback reader normalizes. */
import { writtenPosition } from '../guitar_pro/score_notation.mjs';

const child = (node, name) => node.findChildElement(name);
const value = (node, name, fallback = '') => child(node, name)?.innerText.trim() ?? fallback;
const visible = node => node.getAttribute('print-object', 'yes') !== 'no';
const voiceIndex = node => /^\d+$/.test(value(node, 'voice')) ? Number(value(node, 'voice')) - 1 : -1;
const staffIndex = node => Math.max(0, Number(value(node, 'staff', '1')) - 1);
const placementOf = node => {
    const placement = node.getAttribute('placement', '');
    return ['above', 'below'].includes(placement) ? { placement } : {};
};
const textPosition = node => {
    const fields = {};
    const align = node.getAttribute('halign', '');
    if (['left', 'center', 'right'].includes(align)) fields.align = align;
    for (const axis of ['x', 'y']) {
        const offset = Number(node.getAttribute('relative-' + axis, '0'));
        if (Number.isFinite(offset) && offset !== 0) fields['offset_' + axis] = offset / 10;
    }
    const anchor = Number(node.getAttribute('default-x', ''));
    if (node.attributes.has('default-x') && Number.isFinite(anchor)) fields.measure_x = anchor / 10;
    return fields;
};
const navigationText = text => text.replaceAll('𝄌', '').trim();
const navigationKind = source => {
    const text = navigationText(source);
    if (/^(?:D\.?\s*[CS](?:\.?\s*S)?\.?|Da Capo|Dal Segno|(?:To|al) (?:Double )?Coda)(?:\s|$)/i.test(text)) return 'jump';
    return /^(?:Fine|(?:Double )?Coda|Segno(?: Segno)?)$/i.test(text) ? 'marker' : 'text';
};

function harmonyFrame(element, bookHeldFrameFingering) {
    const frame = child(element, 'frame');
    if (!frame || !visible(frame) || element.getAttribute('print-frame', 'yes') === 'no') return;
    const strings = Number(value(frame, 'frame-strings'));
    const frets = Number(value(frame, 'frame-frets'));
    const first_fret = Number(value(frame, 'first-fret', '1'));
    if (![strings, frets, first_fret].every(Number.isInteger) ||
        strings < 2 || strings > 12 || frets < 1 || frets > 36 || first_fret < 1 || first_fret > 36) return;
    const notes = [];
    for (const row of frame.childElements()) {
        if (row.localName !== 'frame-note') continue;
        const string = Number(value(row, 'string', 'NaN'));
        const fret = Number(value(row, 'fret', 'NaN'));
        if (!Number.isInteger(string) || string < 1 || string > strings || !Number.isInteger(fret) ||
            (fret !== 0 && (fret < first_fret || fret >= first_fret + frets))) continue;
        const fingering = child(row, 'fingering');
        const finger = fingering?.innerText.trim();
        const alternate = fingering?.getAttribute('alternate', 'no') === 'yes';
        const barre = child(row, 'barre')?.getAttribute('type', '');
        // The collection conversion uses the alternate flag for a pressed but
        // unstruck string. In other MusicXML it marks an alternative finger.
        notes.push({ string, fret, ...(finger ? { finger } : {}),
            ...(alternate ? (bookHeldFrameFingering ? { unplayed: true } : { alternate: true }) : {}),
            ...(['start', 'stop'].includes(barre) ? { barre } : {}) });
    }
    if (!notes.length) return;
    const rootStep = child(child(element, 'root'), 'root-step');
    return { strings, frets, first_fret, notes, show_name: rootStep?.getAttribute('text', 'show') !== '',
        unplayed_label: frame.getAttribute('unplayed', '') };
}

function annotateLegacyFrames(marks) {
    const position = mark => `${mark.bar}/${Math.round(mark.beat * 960)}/${mark.staff}`;
    const frames = new Map();
    for (const mark of marks) if (mark.frame) {
        const key = position(mark);
        frames.set(key, frames.has(key) ? null : mark.frame);
    }
    for (const mark of marks) {
        if (mark.kind !== 'text') continue;
        const frame = frames.get(position(mark));
        if (!frame) continue;
        // Some previously authored books also represented the frame as
        // aligned box-drawing text. Keep that text for the scrolling staff.
        const grid = /^([┼╋●⊙]+)(?: \d+)?$/u.exec(mark.text.replaceAll('\u0305', ''))?.[1];
        if (!grid || grid.length !== frame.strings) continue;
        mark.legacy_frame_caption = true;
        for (const note of frame.notes) if (grid[frame.strings - note.string] === '⊙') note.unplayed = true;
    }
}

function slurSpans(groups, resolve) {
    const spans = [];
    const compare = (a, b) => a.bar - b.bar || a.beat - b.beat || (b.grace_before ?? 0) - (a.grace_before ?? 0);
    const append = (first, last) => spans.push({ kind: 'slur', staff: first.staff, voice: first.voice,
        start: first.point, end: last.point, placement: first.placement });
    for (const group of groups.values()) {
        const endpoints = group.map(endpoint => ({ ...endpoint, point: resolve(endpoint.point) }));
        const pairs = [];
        // MusicXML scopes slur numbers to document order. Backups between
        // voices can put a stop before its start without changing the pair.
        for (let i = 0; i + 1 < endpoints.length; i += 2) {
            let first = endpoints[i], last = endpoints[i + 1];
            if (first.type === 'stop') [first, last] = [last, first];
            if (first.type !== 'start' || last.type !== 'stop' || compare(first.point, last.point) > 0) break;
            pairs.push([first, last]);
        }
        if (pairs.length * 2 === endpoints.length) {
            for (const [first, last] of pairs) append(first, last);
            continue;
        }
        // Some exporters reuse a number by voice or put a same-note restart
        // before its stop. Pair those endpoints in written time instead.
        const pending = [];
        endpoints.sort((a, b) => compare(a.point, b.point) || Number(a.type === 'start') - Number(b.type === 'start'));
        for (const endpoint of endpoints) {
            if (endpoint.type === 'start') pending.push(endpoint);
            else if (pending.length) {
                const sameVoice = pending.findIndex(first => first.staff === endpoint.staff && first.voice === endpoint.voice);
                const [first] = pending.splice(Math.max(0, sameVoice), 1);
                append(first, endpoint);
            }
        }
    }
    return spans;
}

export class MusicXmlNotation {
    tracks = new Map();
    open = new Map();
    grace = new WeakMap();
    fingerings = new WeakMap();
    noteStyles = new WeakMap();
    rhythmBeamStarts = new WeakMap();
    directionTranslations = new Map();
    bookHeldFrameFingering = false;
    current = null;

    readDirectionTranslations(source) {
        let directions;
        try { directions = JSON.parse(source); }
        catch { return; }
        if (!directions || typeof directions !== 'object' || Array.isArray(directions)) return;
        for (const [id, translations] of Object.entries(directions)) {
            if (!translations || typeof translations !== 'object' || Array.isArray(translations)) continue;
            const entries = Object.entries(translations)
                .filter(([locale, text]) => locale && typeof text === 'string' && text.trim());
            if (entries.length) this.directionTranslations.set(id, Object.fromEntries(entries));
        }
    }

    track(track) {
        if (!this.tracks.has(track.index)) this.tracks.set(track.index, { marks: [], spans: [], slurs: new Map() });
        return this.tracks.get(track.index);
    }
    mark(track, position, kind, fields) { this.track(track).marks.push({ ...position, kind, ...fields }); }
    point(beat, note = null) { return { source_beat: beat, ...(note ? { source_note_id: note.id } : {}) }; }
    begin(track, key, span) { this.open.set(`${track.index}/${key}`, span); }
    finish(track, key, end, extra = {}) {
        const id = `${track.index}/${key}`, span = this.open.get(id);
        if (!span) return;
        this.track(track).spans.push({ ...span, end, ...extra });
        this.open.delete(id);
    }

    note(element, track, beat, note, denominatorOf) {
        if (!beat || !visible(element) || child(element, 'cue')) return;
        const notations = child(element, 'notations');
        if (note) {
            const notehead = value(element, 'notehead');
            const stem = value(element, 'stem');
            const style = {};
            const mutedCross = notehead === 'x' && note.isDead;
            if (mutedCross || ['slash', 'diamond', 'none'].includes(notehead)) style.written_notehead = notehead;
            if (['none', 'up', 'down'].includes(stem)) style.written_stem = stem;
            const beam = [...element.childElements()].find(node => node.localName === 'beam' &&
                node.getAttribute('number', '1') === '1')?.innerText.trim();
            if (beam === 'begin') this.rhythmBeamStarts.set(beat.voice, beat.id);
            if (['begin', 'continue', 'end'].includes(beam) && this.rhythmBeamStarts.has(beat.voice))
                style.written_rhythm_beam = this.rhythmBeamStarts.get(beat.voice);
            if (beam === 'end') this.rhythmBeamStarts.delete(beat.voice);
            for (const notation of notations && visible(notations) ? notations.childElements() : []) {
                if (notation.localName === 'tied' && visible(notation)) {
                    const type = notation.getAttribute('type', '');
                    const side = placementOf(notation).placement;
                    if (side && type === 'start') style.tie_out_placement = side;
                    if (side && type === 'stop') style.tie_in_placement = side;
                }
                if (notation.localName !== 'other-notation') continue;
                if (notation.innerText.trim() === 'gugu-groove-isolated-eighth') {
                    style.written_rhythm_beam = beat.id;
                    continue;
                }
                if (!visible(notation)) continue;
                const shared = /^gugu-groove-shared-beam:([1-9]\d{0,3}):(up|down)$/.exec(notation.innerText.trim());
                if (!shared) continue;
                style.written_shared_beam = { group: Number(shared[1]), stem: shared[2] };
            }
            if (notehead === 'diamond' && Number(element.getAttribute('default-y', '')) === -20) style.written_staff_middle = true;
            const arpeggio = notations && visible(notations) && child(notations, 'arpeggiate');
            if (arpeggio && visible(arpeggio)) style.written_arpeggio = true;
            if (Object.keys(style).length) this.noteStyles.set(note, style);
        }
        if (note && notations && visible(notations)) {
            // Preserve the MusicXML digit itself: alphaTab maps MusicXML 1 to
            // its GP thumb enum. Missing digits must remain missing, including
            // when the source has a separate completed-fingerings knowledge table.
            const technical = [...notations.childElements()]
                .filter(node => node.localName === 'technical' && visible(node))
                .flatMap(node => [...node.childElements()].filter(visible));
            const finger = technical.find(node => node.localName === 'fingering' && /^[0-4T]$/.test(node.innerText.trim()));
            const openString = technical.find(node => node.localName === 'open-string');
            const text = finger?.innerText.trim() ?? (openString ? '0' : '');
            const placement = (finger ?? openString)?.getAttribute('placement', '');
            if (text) this.fingerings.set(note, { left_hand_finger: text, left_hand_finger_source: 'printed',
                ...(['above', 'below'].includes(placement) ? { left_hand_finger_placement: placement } : {}) });
        }
        const staff = beat.voice.bar.staff.index, voice = beat.voice.index;
        const position = { ...this.point(beat, note), staff, voice };
        if (note) for (const technical of notations?.childElements() ?? []) {
            if (technical.localName !== 'technical' || !visible(technical)) continue;
            for (const label of technical.childElements()) {
                const text = label.innerText.trim();
                if (label.localName === 'other-technical' && visible(label) && /^[①②③④⑤⑥]$/.test(text))
                    this.mark(track, position, 'circled_string', { text, placement: 'below', align: 'center', ...placementOf(label) });
            }
        }
        if (!child(element, 'chord')) {
            const technical = child(notations ?? element, 'technical');
            const stroke = child(technical ?? element, 'down-bow') ?? child(technical ?? element, 'up-bow');
            if (stroke && visible(stroke)) this.mark(track, position, 'text', {
                text: stroke.localName === 'down-bow' ? 'Π' : 'V', ...placementOf(stroke)
            });
        }
        const grace = child(element, 'grace');
        if (grace) {
            const type = child(element, 'type');
            this.grace.set(beat, { grace_type: beat.graceType,
                grace_slash: grace.getAttribute('slash', 'no') === 'yes',
                ...(type ? { written_grace_denominator: denominatorOf(type),
                    written_grace_dots: [...element.childElements()].filter(node => node.localName === 'dot').length } : {}) });
        }
        for (const notation of notations?.childElements() ?? []) {
            if (!visible(notation)) continue;
            const type = notation.getAttribute('type', ''), number = notation.getAttribute('number', '1');
            const key = `${notation.localName}/${staff}/${voice}/${number}`;
            if (notation.localName === 'slur') {
                if (type !== 'start' && type !== 'stop') continue;
                const { slurs } = this.track(track);
                if (!slurs.has(number)) slurs.set(number, []);
                slurs.get(number).push({ type, staff, voice, point: this.point(beat, note),
                    placement: notation.getAttribute('placement', 'above') });
            } else if (notation.localName === 'tuplet') {
                if (type === 'start') {
                    const modification = child(element, 'time-modification');
                    const actual = child(notation, 'tuplet-actual'), normal = child(notation, 'tuplet-normal');
                    const count = Number(actual ? value(actual, 'tuplet-number') : modification ? value(modification, 'actual-notes') : beat.tupletNumerator);
                    const normalCount = Number(normal ? value(normal, 'tuplet-number') : modification ? value(modification, 'normal-notes') : beat.tupletDenominator);
                    const level = [...this.open.keys()].filter(id => id.startsWith(`${track.index}/tuplet/${staff}/${voice}/`)).length;
                    this.begin(track, key, { kind: 'tuplet', staff, voice, start: this.point(beat),
                        number: count, normal: normalCount, level, bracket: notation.getAttribute('bracket', 'yes') !== 'no',
                        ...(notation.getAttribute('line-shape', '') === 'curved' ? { line_shape: 'curved' } : {}),
                        show_number: notation.getAttribute('show-number', 'actual'), placement: notation.getAttribute('placement', 'above') });
                } else if (type === 'stop') this.finish(track, key, this.point(beat));
            } else if (notation.localName === 'fermata') {
                const shape = notation.innerText.trim();
                this.mark(track, position, 'fermata', { style: shape === 'angled' ? 'short' : shape === 'square' ? 'long' : 'normal',
                    placement: type === 'inverted' ? 'below' : 'above' });
            } else if (notation.localName === 'articulations') {
                for (const articulation of notation.childElements()) {
                    if (!visible(articulation)) continue;
                    if (articulation.localName === 'breath-mark' && articulation.innerText.trim() === 'comma' &&
                        articulation.getAttribute('placement', '') === 'below')
                        this.mark(track, position, 'text', { text: ',', placement: 'below', align: 'right' });
                    const rhythmStaccato = articulation.localName === 'staccato' &&
                        this.noteStyles.get(note)?.written_notehead === 'slash';
                    const style = rhythmStaccato ? 'staccato' :
                        { accent: 'accent', 'strong-accent': 'marcato', tenuto: 'tenuto',
                            staccatissimo: 'staccatissimo' }[articulation.localName];
                    if (style) this.mark(track, position, 'accent', { style, ...placementOf(articulation) });
                }
            }
        }
        for (const lyric of element.childElements()) if (lyric.localName === 'lyric' && visible(lyric)) {
            const text = [...lyric.childElements()].filter(node => ['text', 'elision'].includes(node.localName)).map(node => node.innerText).join('');
            const verse = lyric.getAttribute('number', '1'), extend = child(lyric, 'extend')?.getAttribute('type', 'start') ?? '';
            if (text) this.mark(track, position, 'lyric', { text, verse,
                syllabic: value(lyric, 'syllabic', 'single'), extend });
            const key = `lyric_extend/${staff}/${voice}/${verse}`;
            if (extend === 'start') this.begin(track, key, { kind: 'lyric_extend', staff, voice, verse, start: this.point(beat) });
            else if (extend === 'stop') this.finish(track, key, { ...this.point(beat), duration_end: true });
        }
    }

    direction(element, bar, track, ticks, ticksOf, denominatorOf) {
        if (!visible(element)) return;
        const position = { bar: bar.index, beat: (ticks + ticksOf(Number(value(element, 'offset', '0')))) / 960,
            staff: staffIndex(element), voice: voiceIndex(element) };
        const side = placementOf(element);
        const types = [...element.childElements()].filter(node => node.localName === 'direction-type').flatMap(node => [...node.childElements()]);
        const printedTempo = types.some(node => node.localName === 'metronome');
        // An explicitly unprinted metronome still sets playback tempo. The paper
        // needs the hidden first mark to suppress its fallback tempo label.
        if (position.bar === 0 && position.beat === 0 && printedTempo &&
            !types.some(node => node.localName === 'metronome' && visible(node))) {
            const bpm = Number(child(element, 'sound')?.getAttribute('tempo') ?? 0);
            if (bpm > 0) this.mark(track, position, 'tempo', { bpm, unit: 4, dots: 0, quarter_bpm: bpm, printed: false });
        }
        const navigationWords = types.some(node => node.localName === 'words' && navigationKind(node.innerText) !== 'text');
        const words = types.filter(node => node.localName === 'words' && visible(node));
        const translations = words.length === 1 ? this.directionTranslations.get(element.getAttribute('id', '')) : undefined;
        for (const node of types) {
            if (!visible(node)) continue;
            switch (node.localName) {
                case 'words': {
                    const kind = navigationKind(node.innerText);
                    this.mark(track, position, kind, { text: node.innerText.trim(), ...side, ...textPosition(node),
                        ...(translations ? { translations } : {}) });
                    break;
                }
                case 'other-direction': {
                    const symbol = node.getAttribute('smufl', '');
                    if (symbol === 'repeat1Bar') {
                        this.mark(track, position, 'text', { text: '𝄍', explicit_repeat: true });
                        break;
                    }
                    if (['noteheadSlashVerticalEnds', 'noteheadDiamondWhole', 'noteheadDiamondHalf', 'restQuarter'].includes(symbol)) {
                        const signs = node.innerText.trim().split(/\s+/);
                        const optional = signs.includes('optional');
                        const fields = { text: symbol, dotted: signs.includes('dotted'),
                            stem_up: signs.includes('stem-up') || symbol === 'noteheadDiamondHalf',
                            ...(optional ? { optional_rhythm: true } : {}), ...side, ...textPosition(node) };
                        this.mark(track, position, 'rhythm_symbol', fields);
                        if (optional) for (const [kind, startSign, endSign] of [
                            ['rhythm_beam', 'beam-begin', 'beam-end'],
                            ['rhythm_tie', 'tie-start', 'tie-stop']
                        ]) {
                            const key = `${kind}/${position.bar}/${position.staff}/${position.voice}/${side.placement ?? ''}`;
                            const point = { ...position, kind: 'rhythm_symbol', ...fields };
                            if (signs.includes(endSign)) this.finish(track, key, point);
                            if (signs.includes(startSign)) this.begin(track, key, { kind, start: point, ...side });
                        }
                    }
                    break;
                }
                case 'rehearsal': this.mark(track, position, 'rehearsal', { text: node.innerText.trim(), ...side }); break;
                case 'segno': case 'coda': this.mark(track, position, 'marker', { text: node.localName === 'segno' ? 'Segno' : 'Coda' }); break;
                case 'dynamics': {
                    const text = [...node.childElements()].map(d => d.localName === 'other-dynamics' ? d.innerText.trim() : d.localName).join(' ');
                    if (text) this.mark(track, position, 'dynamic', { text, ...side });
                    break;
                }
                case 'metronome': {
                    const unitNode = child(node, 'beat-unit'), bpm = Number(value(node, 'per-minute'));
                    if (!unitNode || !(bpm > 0)) break;
                    const unit = denominatorOf(unitNode), dots = [...node.childElements()].filter(c => c.localName === 'beat-unit-dot').length;
                    this.mark(track, position, 'tempo', { bpm, unit, dots, quarter_bpm: bpm * 4 / unit * (2 - 2 ** -dots) });
                    break;
                }
                case 'wedge': {
                    const type = node.getAttribute('type', ''), key = `hairpin/${position.staff}/${position.voice}/${node.getAttribute('number', '1')}`;
                    if (['crescendo', 'diminuendo'].includes(type)) this.begin(track, key, { kind: 'hairpin', staff: position.staff, voice: position.voice,
                        start: { bar: position.bar, beat: position.beat }, direction: type, ...side });
                    else if (type === 'stop') this.finish(track, key, { bar: position.bar, beat: position.beat });
                    break;
                }
                case 'bracket': {
                    const type = node.getAttribute('type', '');
                    const key = `bracket/${position.staff}/${position.voice}/${node.getAttribute('number', '1')}`;
                    const point = { bar: position.bar, beat: position.beat };
                    if (type === 'start') this.begin(track, key, { kind: 'bracket', staff: position.staff, voice: position.voice,
                        start: point, start_hook: node.getAttribute('line-end', 'none'), ...side });
                    else if (type === 'stop') this.finish(track, key, point, { end_hook: node.getAttribute('line-end', 'none') });
                    break;
                }
            }
        }
        const sound = child(element, 'sound');
        const printedMarkers = new Set(types.filter(visible)
            .map(node => node.localName === 'words' ? navigationText(node.innerText).toLowerCase() : node.localName));
        if (sound) this.sound(sound, bar, track, position, { tempo: !printedTempo, navigation: !navigationWords, printedMarkers });
    }

    sound(element, bar, track, position, include = { tempo: true, navigation: true }) {
        if (include.tempo && element.attributes.has('tempo')) {
            const bpm = Number(element.attributes.get('tempo'));
            if (bpm > 0) this.mark(track, position, 'tempo', { bpm, unit: 4, dots: 0, quarter_bpm: bpm });
        }
        const has = name => element.attributes.has(name) && element.attributes.get(name) !== 'no';
        for (const kind of ['segno', 'coda']) if (has(kind) && !include.printedMarkers?.has(kind)) {
            this.mark(track, position, 'marker', { text: kind === 'segno' ? 'Segno' : 'Coda' });
        }
        if (!include.navigation) return;
        if (has('dacapo') || has('dalsegno')) this.mark(track, position, 'jump', {
            text: (has('dacapo') ? 'D.C.' : 'D.S.') + (has('tocoda') ? ' al Coda' : has('fine') ? ' al Fine' : '') });
        else if (has('tocoda')) this.mark(track, position, 'jump', { text: 'To Coda' });
        else if (has('fine')) this.mark(track, position, 'marker', { text: 'Fine' });
    }

    barline(element, bar, track) {
        const beat = element.getAttribute('location', 'right') === 'left' ? 0 : bar.calculateDuration(true) / 960;
        for (const ending of element.childElements()) if (ending.localName === 'ending' && visible(ending)) {
            const number = ending.getAttribute('number', '1'), type = ending.getAttribute('type', '');
            const key = `ending/${number}`;
            if (type === 'start') this.begin(track, key, { kind: 'ending', staff: -1, voice: -1,
                start: { bar: bar.index, beat }, text: number.split(',').map(n => `${n.trim()}.`).join(', ') });
            else if (['stop', 'discontinue'].includes(type)) this.finish(track, key, { bar: bar.index, beat }, { closed: type === 'stop' });
        }
    }

    harmony(element, track, ticks, reader) {
        if (!visible(element) || !this.current) return;
        const root = child(element, 'root'), kind = child(element, 'kind'), bass = child(element, 'bass');
        if (!root) return;
        const frame = harmonyFrame(element, this.bookHeldFrameFingering);
        const at = { bar: this.current.index, beat: (ticks + reader._musicXmlDivisionsToAlphaTabTicks(Number(value(element, 'offset', '0')))) / 960,
            staff: staffIndex(element), voice: -1 };
        if (value(element, 'kind') === 'none') {
            const text = kind.getAttribute('text', '');
            if (text || frame) this.mark(track, at, 'chord', { text, ...(frame ? { frame, ...placementOf(element) } : {}) });
            return;
        }
        const name = reader._parseHarmonyRoot(root).replaceAll('b', '♭').replaceAll('#', '♯');
        let text = name + (kind ? reader._parseHarmonyKind(kind) : '');
        for (const degree of element.childElements()) if (degree.localName === 'degree' && visible(degree)) text += reader._parseDegree(degree);
        if (bass) {
            const alter = Number(value(bass, 'bass-alter', '0'));
            text += '/' + value(bass, 'bass-step') + ({ '-2': '♭♭', '-1': '♭', 1: '♯', 2: '♯♯' }[alter] ?? '');
        }
        this.mark(track, at, 'chord', { text, ...(frame ? { frame, ...placementOf(element) } : {}) });
    }

    result(track, fallback) {
        const source = this.track(track);
        const resolve = point => {
            const { source_beat, duration_end, ...rest } = point;
            if (!source_beat) return rest;
            const position = writtenPosition(source_beat);
            if (duration_end) position.beat += source_beat.displayDuration / 960;
            return { ...position, ...rest };
        };
        const marks = [
            ...source.marks.filter(mark => mark.kind === 'circled_string'),
            ...source.marks.filter(mark => mark.kind !== 'circled_string')
        ].map(resolve);
        annotateLegacyFrames(marks);
        const spans = source.spans.map(span => ({ ...span, start: resolve(span.start), end: resolve(span.end) }));
        spans.push(...slurSpans(source.slurs, resolve));
        // Tempo and navigation control the whole score. A selected part must
        // retain those directions even when the publisher printed them only
        // above another part. Performance markings remain strictly local.
        const globalKinds = new Set(['tempo', 'rehearsal', 'jump', 'marker']);
        const markKey = mark => `${mark.kind}/${mark.bar}/${mark.beat}`;
        const occupiedMarks = new Set(marks.filter(mark => globalKinds.has(mark.kind)).map(markKey));
        const spanKey = span => `${span.kind}/${span.start.bar}/${span.start.beat}/${span.end.bar}/${span.end.beat}`;
        const occupiedSpans = new Set(spans.filter(span => span.kind === 'ending').map(spanKey));
        for (const other of this.tracks.values()) {
            for (const sourceMark of other.marks) if (globalKinds.has(sourceMark.kind)) {
                const mark = resolve(sourceMark), key = markKey(mark);
                if (!occupiedMarks.has(key)) {
                    marks.push({ ...mark, staff: -1, voice: -1 });
                    occupiedMarks.add(key);
                }
            }
            for (const sourceSpan of other.spans) if (sourceSpan.kind === 'ending') {
                const item = { ...sourceSpan, start: resolve(sourceSpan.start), end: resolve(sourceSpan.end) }, key = spanKey(item);
                if (!occupiedSpans.has(key)) { spans.push(item); occupiedSpans.add(key); }
            }
        }
        // Time-modification without explicit start/stop still has the reader's
        // real group. Explicit XML groups take precedence, including nesting.
        const tuplets = spans.filter(span => span.kind === 'tuplet');
        const time = point => point.bar * 100000 + point.beat;
        for (const span of fallback.spans) if (span.kind === 'tuplet' && !tuplets.some(item =>
            item.staff === span.staff && item.voice === span.voice && time(item.start) <= time(span.start) && time(item.end) >= time(span.end))) spans.push(span);
        return { marks, spans };
    }
}
