/** Import MusicXML through the pinned alphaTab reader and existing GP playback contract. */
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { inflateRawSync } from 'node:zlib';
import { createHash } from 'node:crypto';
import * as alphaTab from '../guitar_pro/node_modules/@coderline/alphatab/dist/alphaTab.mjs';
import { convertScore, PPQN } from '../guitar_pro/import_guitar_pro.mjs';
import { MusicXmlNotation } from './score_notation.mjs';

export const IMPORT_VERSION = 'musicxml-v24';
const MAX_INPUT = 16 * 1024 * 1024;
const MAX_EXPANDED = 64 * 1024 * 1024;
const MAX_ENTRIES = 256;

function extractMxl(data) {
    // Read the central directory, validate every member before handing the XML
    // to alphaTab; never extract paths to disk or trust archive sizes unchecked.
    let end = -1;
    for (let i = data.length - 22; i >= Math.max(0, data.length - 65557); i--) {
        if (data.readUInt32LE(i) === 0x06054b50 && i + 22 + data.readUInt16LE(i + 20) === data.length) { end = i; break; }
    }
    if (end < 0) throw Error('INVALID_MXL');
    const count = data.readUInt16LE(end + 10), offset = data.readUInt32LE(end + 16), centralSize = data.readUInt32LE(end + 12);
    if (data.readUInt16LE(end + 4) || data.readUInt16LE(end + 6) || count !== data.readUInt16LE(end + 8) || count > MAX_ENTRIES || offset + centralSize > end) throw Error('UNSUPPORTED_MXL');
    const files = new Map(); let total = 0, pos = offset;
    for (let i = 0; i < count; i++) {
        if (pos + 46 > end || data.readUInt32LE(pos) !== 0x02014b50) throw Error('INVALID_MXL');
        const flags = data.readUInt16LE(pos + 8), method = data.readUInt16LE(pos + 10), packed = data.readUInt32LE(pos + 20), size = data.readUInt32LE(pos + 24);
        const nameLen = data.readUInt16LE(pos + 28), extra = data.readUInt16LE(pos + 30), comment = data.readUInt16LE(pos + 32), local = data.readUInt32LE(pos + 42);
        if (pos + 46 + nameLen + extra + comment > end || local + 30 > offset || data.readUInt32LE(local) !== 0x04034b50 || flags & 1 || ![0, 8].includes(method)) throw Error('UNSUPPORTED_MXL');
        const name = data.subarray(pos + 46, pos + 46 + nameLen).toString('utf8');
        if (name.startsWith('/') || name.includes('\\') || name.split('/').includes('..') || files.has(name)) throw Error('INVALID_MXL_PATH');
        total += size;
        if (size > MAX_EXPANDED || total > MAX_EXPANDED) throw Error('MXL_TOO_LARGE');
        const start = local + 30 + data.readUInt16LE(local + 26) + data.readUInt16LE(local + 28);
        if (start + packed > offset) throw Error('INVALID_MXL');
        const compressed = data.subarray(start, start + packed);
        const bytes = method === 0 ? compressed : inflateRawSync(compressed, { maxOutputLength: MAX_EXPANDED });
        if (bytes.length !== size) throw Error('INVALID_MXL_SIZE');
        files.set(name, bytes);
        pos += 46 + nameLen + extra + comment;
    }
    if (pos !== offset + centralSize) throw Error('INVALID_MXL');
    const container = files.get('META-INF/container.xml');
    if (!container) throw Error('MISSING_MXL_CONTAINER');
    const text = container.toString('utf8');
    if (/<!ENTITY/i.test(text)) throw Error('UNSUPPORTED_XML_ENTITY');
    const rootfile = text.match(/<(?:[\w.-]+:)?rootfile\b[^>]*\bfull-path\s*=\s*(["'])(.*?)\1/i);
    if (!rootfile) throw Error('MISSING_MXL_ROOT');
    const root = rootfile[2].replace(/&amp;/g, '&').replace(/&quot;/g, '"').replace(/&apos;/g, "'").replace(/&lt;/g, '<').replace(/&gt;/g, '>');
    const xml = files.get(root);
    if (!xml) throw Error('MISSING_MXL_SCORE');
    return xml;
}

function readSongCredits(root, partSettings, readDirectionTranslations) {
    const creators = {}, printed = {}, info = {};
    for (const element of root.childElements()) {
        if (element.localName === 'identification') {
            for (const child of element.childElements()) {
                if (child.localName === 'creator') {
                    const role = child.getAttribute('type', '');
                    if (['composer', 'arranger', 'performer', 'artist'].includes(role) && child.innerText.trim()) {
                        creators[role] = [creators[role], child.innerText.trim()].filter(Boolean).join(', ');
                    }
                } else if (child.localName === 'miscellaneous') {
                    for (const field of child.childElements()) {
                        if (field.localName !== 'miscellaneous-field') continue;
                        const name = field.getAttribute('name', '').toLowerCase();
                        const value = field.innerText.trim();
                        const parts = partSettings.get(name);
                        if (parts) {
                            for (const id of value.split(',').map(id => id.trim()).filter(Boolean)) parts.add(id);
                        } else if (name === 'gugu-groove-direction-translations') readDirectionTranslations(value);
                        else if (['album', 'genre', 'description'].includes(name)) info[name] = value;
                    }
                }
            }
        } else if (element.localName === 'credit' && element.getAttribute('page', '1') === '1') {
            const fields = [...element.childElements()];
            const text = fields.filter(field => field.localName === 'credit-words').map(field => field.innerText).join('').trim();
            for (const field of fields.filter(field => field.localName === 'credit-type')) {
                const role = field.innerText.trim();
                if (['composer', 'arranger', 'performer', 'artist'].includes(role) && text) printed[role] = text;
            }
        }
    }
    return { ...info, composer: creators.composer || printed.composer || creators.arranger || printed.arranger,
        artist: creators.performer || creators.artist || printed.performer || printed.artist || '' };
}

// MusicXML's sound attributes encode the jump and its stop/forward destination
// separately. alphaTab 1.8.4 reads only a plain D.C./D.S., which ignores Fine and
// To Coda on the return pass. Resolve that intent before the shared MIDI/game
// generator runs; keep its existing repeat traversal and event generation.
function resolvePlaybackJumps(score, writtenJumps) {
    const D = alphaTab.model.Direction;
    for (const bar of score.masterBars) {
        const written = writtenJumps.get(bar.index);
        for (const kind of ['JumpDaCapo', 'JumpDalSegno', 'JumpDalSegnoSegno']) {
            if (written && written.kind !== kind) {
                bar.directions?.delete(D[kind]);
                continue;
            }
            if (written?.kind !== kind && !bar.directions?.has(D[kind])) continue;
            let target = 0;
            if (kind !== 'JumpDaCapo') {
                const marker = D[kind === 'JumpDalSegno' ? 'TargetSegno' : 'TargetSegnoSegno'];
                target = score.masterBars.slice(0, bar.index + 1).findLastIndex(candidate => candidate.directions?.has(marker));
                if (target < 0) continue;
            }
            const returning = score.masterBars.slice(target, bar.index + 1);
            let ending = written?.kind === kind ? written.ending : '';
            if (!ending) {
                const has = direction => returning.some(candidate => candidate.directions?.has(direction));
                if (has(D.JumpDaDoubleCoda) && score.masterBars.some(candidate => candidate.directions?.has(D.TargetDoubleCoda))) ending = 'AlDoubleCoda';
                else if (has(D.JumpDaCoda) && score.masterBars.some(candidate => candidate.directions?.has(D.TargetCoda))) ending = 'AlCoda';
                else if (has(D.TargetFine)) ending = 'AlFine';
            }
            // The generic jump is tested first by the controller, so it must
            // be replaced, not left alongside the more specific direction.
            bar.directions?.delete(D[kind]);
            bar.addDirection(D[kind + ending]);
        }
    }
}

function readNavigationWords(element, bar, writtenJumps) {
    const words = [...element.childElements()].filter(node => node.localName === 'direction-type')
        .flatMap(node => [...node.childElements()].filter(child => child.localName === 'words'))
        .map(node => node.innerText.trim()).join(' ').toLowerCase().replace(/[.\s]/g, '');
    const D = alphaTab.model.Direction;
    const marker = { fine: D.TargetFine, segno: D.TargetSegno, segnosegno: D.TargetSegnoSegno,
        coda: D.TargetCoda, doublecoda: D.TargetDoubleCoda, tocoda: D.JumpDaCoda, todoublecoda: D.JumpDaDoubleCoda }[words];
    if (marker !== undefined) bar.addDirection(marker);
    const jump = /^(dc|dacapo|ds|dalsegno|dss|dalsegnosegno)(?:al(fine|coda|doublecoda))?$/.exec(words);
    if (!jump) return;
    const kind = { dc: 'JumpDaCapo', dacapo: 'JumpDaCapo', ds: 'JumpDalSegno', dalsegno: 'JumpDalSegno',
        dss: 'JumpDalSegnoSegno', dalsegnosegno: 'JumpDalSegnoSegno' }[jump[1]];
    const ending = { fine: 'AlFine', coda: 'AlCoda', doublecoda: 'AlDoubleCoda' }[jump[2]] ?? '';
    writtenJumps.set(bar.index, { kind, ending });
}

function resolveArpeggioBrushes(arpeggios, noteDurationTicks) {
    const { ArpeggioDown, ArpeggioUp } = alphaTab.model.BrushType;
    for (const [beat, direction] of arpeggios) {
        const attacks = beat.notes.filter(note => !note.isTieDestination);
        const intervals = attacks.length - 1;
        if (intervals < 1 || !attacks.every(note => note.isStringed)) continue;
        if (new Set(attacks.map(note => note.string)).size !== attacks.length) continue;

        // The source supplies a roll direction but no speed. Use a short
        // spread, limited to a sixteenth of a quarter beat and at most a
        // quarter of the shortest written note. AlphaTab staggers both MIDI
        // and game targets while keeping their release and attack group.
        const shortest = Math.min(...attacks.map(note => noteDurationTicks(note) ?? beat.playbackDuration));
        const spread = Math.floor(Math.min(intervals * PPQN / 64, PPQN / 16, shortest / 4));
        if (spread < intervals) continue;
        beat.brushDuration = spread;
        // A downward guitar brush starts on the lower strings, so it realizes
        // MusicXML's upward, low-to-high arpeggio. Use that order by default.
        beat.brushType = direction === 'down' ? ArpeggioUp : ArpeggioDown;
    }
}

function writtenTimeGroups(element) {
    const groups = [];
    let beats = null;
    for (const child of element.childElements()) {
        const value = child.innerText.trim();
        if (child.localName === 'beats' && !beats && /^\d+(?:\s*\+\s*\d+)*$/.test(value)) {
            beats = value.split('+').map(Number);
            if (beats.some(quantity => !Number.isSafeInteger(quantity) || quantity < 1 || quantity > 128)) return [];
        } else if (child.localName === 'beat-type' && beats && [1, 2, 4, 8, 16, 32, 64].includes(Number(value))) {
            groups.push({ beats, unit: Number(value) });
            beats = null;
        } else return [];
    }
    return beats ? [] : groups;
}

// alphaTab's general XML reader builds a node, child array and attribute map
// even for indentation. Keep just element ranges for ordinary large scores.
// Uncommon XML syntax falls through to the stock reader before any score
// state has been changed. Both paths share the same MusicXML interpretation.
function compactDocument(xml) {
    if (xml.includes('<!') || /&(?!(?:amp|lt|gt|quot|apos);)/.test(xml)) return null;
    const escapes = { amp: '&', lt: '<', gt: '>', quot: '"', apos: "'" };
    const decode = xml.includes('&')
        ? value => value.replace(/&(amp|lt|gt|quot|apos);/g, (_, key) => escapes[key])
        : value => value;
    const empty = [];
    class Element {
        constructor(name, attributes, start) {
            this.localName = name;
            this.attrs = attributes;
            this.children = null;
            this.start = this.end = start;
        }
        childElements() { return this.children ?? empty; }
        // alphaTab 1.8.4 assigns firstElement on every addChild.
        get firstElement() { return this.children?.at(-1) ?? null; }
        get attributes() { return this.attrs ??= new Map(); }
        getAttribute(key, fallback = '') { return this.attrs?.get(key) ?? fallback; }
        findChildElement(name) {
            if (this.children) for (const child of this.children) if (child.localName === name) return child;
            return null;
        }
        get innerText() {
            if (!this.children) return decode(xml.slice(this.start, this.end)).trim();
            // Preserve text between nested elements, including lyric spacing.
            let value = '', from = this.start;
            for (const child of this.children) {
                value += decode(xml.slice(from, xml.indexOf('<', from))) + child.innerText;
                from = xml.indexOf('>', child.end) + 1;
            }
            return (value + decode(xml.slice(from, this.end))).trim();
        }
    }
    const tag = /<([a-zA-Z_][\w.-]*)/y;
    const attribute = /[ \t\r\n]+([\w.:-]+)[ \t\r\n]*=[ \t\r\n]*(?:"([^"<]*)"|'([^'<]*)')/y;
    const closeTag = /[ \t\r\n]*(\/?)>/y;
    const stack = [];
    let root, cursor = 0;
    if (xml.startsWith('<?xml ')) {
        const end = xml.indexOf('?>');
        if (end < 0) return null;
        cursor = end + 2;
    }
    while (cursor < xml.length) {
        const open = xml.indexOf('<', cursor);
        if (open < 0) break;
        if (xml[open + 1] === '/') {
            const node = stack.pop();
            if (!node || !xml.startsWith(node.localName, open + 2)) return null;
            cursor = open + 2 + node.localName.length;
            if (xml[cursor++] !== '>') return null;
            node.end = open;
            continue;
        }
        tag.lastIndex = open;
        const match = tag.exec(xml);
        if (!match) return null;
        cursor = tag.lastIndex;
        let attrs = null, single = false;
        if (xml[cursor] !== '>') {
            attribute.lastIndex = cursor;
            for (let pair; (pair = attribute.exec(xml));) {
                attrs ??= new Map();
                if (attrs.has(pair[1])) return null;
                attrs.set(pair[1], decode(pair[2] ?? pair[3]));
                cursor = attribute.lastIndex;
            }
            closeTag.lastIndex = cursor;
            const close = closeTag.exec(xml);
            if (!close) return null;
            single = !!close[1];
            cursor = closeTag.lastIndex - 1;
        }
        const node = new Element(match[1], attrs, single ? cursor : cursor + 1);
        cursor++;
        if (stack.length) (stack.at(-1).children ??= []).push(node);
        else if (root) return null;
        else root = node;
        if (!single) stack.push(node);
    }
    return root && !stack.length ? { firstElement: root } : null;
}

// Standard measure-repeat is handled by alphaTab. Older exports used a
// standalone one-bar repeat glyph plus either hidden notes or a placeholder.
function expandTextRepeats(track, preview, hiddenRests) {
    const data = preview.tracks.get(track.index);
    if (!data) return;
    const expanded = new Set();
    for (const mark of data.marks) {
        if (mark.kind !== 'text' || mark.text !== '𝄍' || !(mark.bar > 0)) continue;
        const staff = track.staves[mark.staff], bar = staff?.bars[mark.bar];
        if (!bar || !bar.previousBar) continue;
        const notes = bar.voices.flatMap(voice => voice.beats.flatMap(beat => beat.notes));
        if (notes.length && !mark.explicit_repeat) {
            // A visible part may carry a separate optional rhythm above it.
            if (!notes.every(note => preview.noteStyles.get(note)?.written_notehead === 'none')) continue;
            for (const voice of bar.voices) for (const beat of voice.beats) {
                const previous = bar.previousBar.voices[voice.index]?.beats[beat.index];
                const sameSlot = previous && previous.displayStart === beat.displayStart &&
                    previous.displayDuration === beat.displayDuration;
                if (sameSlot && previous.isRest && !hiddenRests.has(previous)) hiddenRests.delete(beat);
                for (const note of beat.notes) {
                    const style = preview.noteStyles.get(note);
                    delete style.written_notehead;
                    if (style.written_stem !== 'none') continue;
                    delete style.written_stem;
                    const stem = sameSlot && preview.noteStyles.get(previous.notes[0])?.written_stem;
                    if (stem === 'up' || stem === 'down') style.written_stem = stem;
                }
            }
        } else if (!notes.length) {
            if (bar.masterBar.calculateDuration() !== bar.previousBar.masterBar.calculateDuration()) continue;
            bar.simileMark = alphaTab.model.SimileMark.Simple;
        }
        bar.paperRepeat = true;
        expanded.add(mark);
    }
    data.marks = data.marks.filter(mark => !expanded.has(mark));
    for (const mark of data.marks) {
        if (mark.kind !== 'text') continue;
        const bar = track.staves[mark.staff]?.bars[mark.bar];
        if (mark.text === '𝄍') mark.paper_only = true;
        if ((bar?.paperRepeat || bar?.simileMark === alphaTab.model.SimileMark.Simple) &&
            /^(?:重复前一(?:个)?小节\s*↘?|↘)$/.test(mark.text)) mark.paper_only = true;
    }
}

// A written tie has one origin but may have a separate stop at the start
// of each volta. Keep the first link for engraving and attach only explicit
// stops to the shared bar. A matching pitch alone never suppresses an attack.
function endingTieTargets(starts, stops, durations) {
    const origins = new Map(), targets = new Map();
    for (const [note, key] of starts) {
        const { beat } = note, bar = beat.voice.bar.masterBar;
        if (bar.alternateEndings || !bar.nextMasterBar?.alternateEndings) continue;
        if (beat.playbackStart + (durations.get(note) ?? beat.playbackDuration) !== bar.calculateDuration(true)) continue;
        origins.set(`${bar.index}:${key}`, note);
    }
    if (!origins.size) return targets;
    for (const [note, key] of stops) {
        const bar = note.beat.voice.bar.masterBar;
        if (!bar.alternateEndings || note.beat.playbackStart !== 0) continue;
        let prior = bar.previousMasterBar;
        if (prior?.alternateEndings && !prior.isRepeatEnd) continue;
        while (prior?.alternateEndings) prior = prior.previousMasterBar;
        const origin = origins.get(`${prior?.index}:${key}`);
        if (!origin || (note.tieOrigin && note.tieOrigin !== origin)) continue;
        if (note.isStringed && origin.isStringed && note.string !== origin.string) continue;
        note.isTieDestination = true;
        note.tieOrigin = origin;
        if (!targets.has(origin)) targets.set(origin, new Map());
        targets.get(origin).set(bar.index, note);
    }
    return targets;
}

function readWrittenScore(xml, allowCompact = true) {
    // alphaTab 1.8.4's Bar defaults to C major even without a <key>, and
    // retains only measure-start keys. Capture the source marks on the same pass.
    const reader = alphaTab.Environment.buildImporters().find(importer => importer.name === 'MusicXML');
    const preview = new MusicXmlNotation();
    const writtenJumps = new Map(), arpeggios = new Map();
    reader._parseArpeggiate = (element, beat) => {
        const direction = element.getAttribute('direction', '');
        if (direction || !arpeggios.has(beat)) arpeggios.set(beat, direction);
    };
    // Only a declared complete set of system breaks overrides automatic wrapping.
    const systemBreaks = new Set();
    let completeSystems = false;
    const parseMeasure = reader._parsePartMeasure.bind(reader);
    reader._parsePartMeasure = (element, bar, track, ...args) => {
        preview.current = bar;
        if (completeSystems) {
            const print = element.findChildElement('print');
            if (bar.index === 0 || print?.getAttribute('new-system', '') === 'yes' || print?.getAttribute('new-page', '') === 'yes')
                systemBreaks.add(bar.index);
        }
        if (completeSystems && !marks.has(track)) marks.set(track, new Map());
        parseMeasure(element, bar, track, ...args);
    };
    const parseBarLine = reader._parseBarLine.bind(reader);
    reader._parseBarLine = (element, bar, track) => {
        parseBarLine(element, bar, track);
        preview.barline(element, bar, track);
    };
    const parseHarmony = reader._parseHarmony.bind(reader);
    reader._parseHarmony = (element, track) => {
        preview.harmony(element, track, reader._musicalPosition, reader);
        if (element.findChildElement('kind')?.innerText.trim() !== 'none') parseHarmony(element, track);
    };
    // alphaTab puts both printed composer and arranger in score.artist.
    // Read their explicit roles on the same XML pass before they are collapsed.
    let credits;
    const mutedParts = new Set(), backingOnlyParts = new Set(), backingOnlyTracks = new Set();
    const partSettings = new Map([
        ['gugu-groove-muted-parts', mutedParts],
        ['gugu-groove-backing-only-parts', backingOnlyParts]
    ]);
    const parseDom = reader._parseDom.bind(reader);
    reader._parseDom = dom => {
        const root = dom.firstElement;
        credits = readSongCredits(root, partSettings, text => preview.readDirectionTranslations(text));
        const identification = root.findChildElement('identification');
        const encoding = identification?.findChildElement('encoding');
        completeSystems = [...(encoding?.childElements() ?? [])].some(item =>
            item.localName === 'supports' && item.getAttribute('type', '') === 'yes' &&
            item.getAttribute('element', '') === 'print' && item.getAttribute('attribute', '') === 'new-system' &&
            item.getAttribute('value', '') === 'yes');
        const miscellaneous = identification?.findChildElement('miscellaneous');
        preview.bookHeldFrameFingering = credits.album === 'Custom Collection' &&
            [...(miscellaneous?.childElements() ?? [])].some(field =>
                field.localName === 'miscellaneous-field' && field.getAttribute('name', '') === 'book-pages' && field.innerText.trim());
        parseDom(dom);
    };
    const marks = new Map(), pitches = new WeakMap(), durations = new WeakMap(), ties = new Map(), instruments = new Map();
    const tieStarts = [], tieStops = [];
    const sourcePartIds = new Map(), alternateFrets = new WeakMap();
    const phraseStarts = new Map(), phrases = [], phraseOrigins = new Map(), phraseTargets = new Map();
    const ringStarts = new Map(), ringSpans = [], releases = new WeakMap(), performedDurations = new WeakMap();
    const parsePart = reader._parseScorePart.bind(reader);
    reader._parseScorePart = element => {
        parsePart(element);
        const id = element.getAttribute('id');
        const track = reader._idToTrackInfo.get(id).track;
        sourcePartIds.set(track.index, id);
        if (mutedParts.has(id)) track.playbackInfo.isMute = true;
        if (backingOnlyParts.has(id)) backingOnlyTracks.add(track.index);
        const parts = [...element.childElements()].filter(c => c.localName === 'score-instrument');
        const name = parts.map(c => c.findChildElement('instrument-name')?.innerText.trim()).filter(Boolean).join(' / ');
        const sound = parts[0]?.findChildElement('instrument-sound')?.innerText.trim() ?? '';
        const programDefined = [...element.childElements()].some(c => c.localName === 'midi-instrument' && c.findChildElement('midi-program'));
        let mapped = false;
        if (!programDefined) {
            const guitarPrograms = new Map([['pluck.guitar.nylon-string', 24], ['pluck.guitar.steel-string', 25],
                ['pluck.guitar.electric', 27], ['pluck.bass.acoustic', 32], ['pluck.bass.electric', 33]]);
            if (guitarPrograms.has(sound)) { track.playbackInfo.program = guitarPrograms.get(sound); mapped = true; }
        }
        instruments.set(track.index, { source_name: name, source_sound: sound, playback_fallback: !programDefined && !mapped });
    };
    const defaultTuningStaves = new WeakSet();
    const parseStaffDetails = reader._parseStaffDetails.bind(reader);
    reader._parseStaffDetails = (element, staff) => {
        parseStaffDetails(element, staff);
        if (element.findChildElement('staff-tuning')) defaultTuningStaves.delete(staff);
    };
    const parseTechnical = reader._parseTechnical.bind(reader);
    reader._parseTechnical = (element, note, beat) => {
        const staff = beat.voice.bar.staff, program = staff.track.playbackInfo.program;
        // A five-line guitar staff can specify strings/frets without a TAB
        // tuning declaration. Seed six strings before alphaTab reverses the
        // source string number; otherwise it discards the author's fingering.
        if (note && !staff.isPercussion && !staff.tuning.length && program >= 24 && program <= 31 &&
            element.findChildElement('string') && element.findChildElement('fret')) {
            staff.stringTuning.tunings = [64, 59, 55, 50, 45, 40];
            defaultTuningStaves.add(staff);
        }
        parseTechnical(element, note, beat);
        if (!note || staff.isPercussion) return;
        for (const mark of element.childElements()) {
            if (mark.localName === 'other-technical') {
                // Require an explicit label. Bare wavy lines may extend trills.
                const label = mark.innerText.trim().toLowerCase().replace(/[.\s]+/g, '');
                if (label === 'vibrato' || label === 'vib') note.vibrato = alphaTab.model.VibratoType.Slight;
                if (label === 'palmmute' || label === 'pm') note.isPalmMute = true;
                if (label === 'slideinfrombelow') note.slideInType = alphaTab.model.SlideInType.IntoFromBelow;
                if (label === 'slideinfromabove') note.slideInType = alphaTab.model.SlideInType.IntoFromAbove;
                if (label === 'slideoutup') note.slideOutType = alphaTab.model.SlideOutType.OutUp;
                if (label === 'slideoutdown') note.slideOutType = alphaTab.model.SlideOutType.OutDown;
            } else if (mark.localName === 'harmonic' && mark.findChildElement('natural') &&
                    mark.findChildElement('touching-pitch') && note.string >= 1 && note.string <= staff.tuning.length &&
                    [5, 7, 12].includes(note.fret)) {
                // The sounding pitch is derived from the touched fret and the written tuning.
                note.harmonicType = alphaTab.model.HarmonicType.Natural;
                note.harmonicValue = note.fret;
            }
        }
    };
    const importedNotes = [], instrumentNotes = [], writtenRests = new Map(), hiddenRests = new Set();
    const writtenOrdinals = new WeakMap(), trackOrdinals = new WeakMap();
    let sourceMutedGuitarStroke = false;
    const finalizeNote = reader._finalizeImportedNote.bind(reader);
    reader._finalizeImportedNote = (note, track, instrumentId, pitched, visible) => {
        const staff = note.beat.voice.bar.staff;
        // The default tuning must not replace a written pitch (for example a
        // low D with an omitted drop-D tuning). Check every note after source
        // transposition; incompatible fingering uses the existing inference.
        // A cross on an unpitched guitar beat is a released-string stroke.
        // Other unpitched notes retain their original percussion mapping.
        const program = staff.track.playbackInfo.program;
        if (sourceMutedGuitarStroke && instrumentId === null && !staff.isPercussion &&
            (staff.tuning.length > 0 || (program >= 24 && program <= 31))) {
            if (!staff.tuning.length) {
                staff.stringTuning.tunings = [64, 59, 55, 50, 45, 40];
                defaultTuningStaves.add(staff);
            }
            // The existing percussive target uses one lane as its anchor.
            // No string or fret is prescribed by the unpitched source.
            note.string = staff.tuning.length;
            note.fret = 0;
            note.isDead = true;
            note.isVisible = visible;
            importedNotes.push(note);
            return;
        }
        if (pitched && defaultTuningStaves.has(staff) && note.isStringed &&
            note.fret + note.stringTuning !== note.octave * 12 + note.tone) {
            if (note.beat.noteStringLookup.get(note.string) === note) note.beat.noteStringLookup.delete(note.string);
            note.string = -1;
            note.fret = -1;
        }
        if (pitched && !note.beat.voice.bar.staff.isPercussion && instrumentId !== null) {
            const info = reader._indexToTrackInfo.get(track.index);
            const instrument = info.instruments.get(instrumentId);
            if (!instrument) throw Error('UNKNOWN_NOTE_INSTRUMENT');
            const first = info.firstArticulation;
            // Pitched IDs identify an instrument, not a drum key. Distinct
            // per-note timbres need separate voices/channels and remain explicit.
            for (const field of ['outputMidiProgram', 'outputMidiBank', 'outputMidiChannel'])
                if (instrument[field] !== first[field]) throw Error('UNSUPPORTED_NOTE_INSTRUMENT_MAPPING');
            instrumentNotes.push(note);
            instrumentId = null;
        }
        finalizeNote(note, track, instrumentId, pitched, visible);
        importedNotes.push(note);
    };
    // Resolve the written tie after transposition, with voice and pitch as
    // identity. alphaTab resolves it before transposition and can choose an
    // unrelated voice/octave, then overwrite the destination's sounding pitch.
    reader._parseTied = () => {};
    const parseNote = reader._parseNote.bind(reader);
    reader._parseNote = (element, measure, track) => {
        const ordinal = trackOrdinals.get(track) ?? 0;
        trackOrdinals.set(track, ordinal + 1);
        const count = importedNotes.length;
        sourceMutedGuitarStroke = Boolean(element.findChildElement('unpitched')) &&
            element.findChildElement('notehead')?.innerText.trim() === 'x';
        try {
            parseNote(element, measure, track);
        } finally {
            sourceMutedGuitarStroke = false;
        }
        const rest = element.findChildElement('rest');
        if (rest) {
            // Rest positions are already written in the clef, with no guitar octave shift.
            const letter = rest.findChildElement('display-step')?.innerText.trim();
            const octave = rest.findChildElement('display-octave')?.innerText.trim();
            const degree = letter?.length === 1 ? 'CDEFGAB'.indexOf(letter) : -1;
            writtenRests.set(reader._lastBeat, degree >= 0 && /^[0-9]$/.test(octave) ?
                (Number(octave) + 1) * 7 + degree : undefined);
            if (element.getAttribute('print-object', 'yes') === 'no') hiddenRests.add(reader._lastBeat);
        }
        preview.note(element, track, reader._lastBeat, importedNotes.length === count ? null : importedNotes.at(-1),
            type => reader._parseBeatDuration(type));
        if (importedNotes.length === count) return;
        const note = importedNotes.at(-1), staff = note.beat.voice.bar.staff;
        writtenOrdinals.set(note, ordinal);
        const duration = element.findChildElement('duration');
        if (duration) durations.set(note, reader._parseDuration(duration));
        const release = Number(element.getAttribute('release', '0'));
        if (duration && Number.isFinite(release) && release !== 0) {
            const end = durations.get(note) + reader._musicXmlDivisionsToAlphaTabTicks(release);
            if (Number.isFinite(end)) {
                if (release < 0) performedDurations.set(note, Math.max(1, end));
                else releases.set(note, end);
            }
        }
        const playMarks = [...(element.findChildElement('play')?.childElements() ?? [])];
        const sustain = playMarks.find(mark =>
            mark.localName === 'other-play' && mark.getAttribute('type', '') === 'gugu-groove-sustain-divisions');
        if (duration && sustain) {
            const length = reader._musicXmlDivisionsToAlphaTabTicks(Number(sustain.innerText));
            if (Number.isFinite(length) && length > 0) performedDurations.set(note, length);
        }
        for (const mark of playMarks) {
            if (!note.isStringed || mark.localName !== 'other-play' ||
                mark.getAttribute('type', '') !== 'gugu-groove-alternate-fret') continue;
            const text = mark.innerText.trim(), fret = Number(text);
            if (!/^\d+$/.test(text) || fret > 36 || fret === note.fret) continue;
            if (!alternateFrets.has(note)) alternateFrets.set(note, new Set());
            alternateFrets.get(note).add(fret);
        }
        const accidental = element.findChildElement('accidental');
        const accidentalSign = accidental?.innerText.trim();
        const written = pitches.get(note);
        if (written && accidental?.getAttribute('print-object', 'yes') !== 'no' &&
            ['flat', 'natural', 'sharp', 'double-sharp', 'flat-flat', 'natural-sharp', 'natural-flat'].includes(accidentalSign)) {
            written.written_accidental = true;
            if (accidentalSign.startsWith('natural-')) written.accidental_sign = accidentalSign;
            if (accidental.getAttribute('parentheses', 'no') === 'yes') written.accidental_parentheses = true;
        }
        const notations = element.findChildElement('notations');
        for (const technical of notations?.childElements() ?? []) if (technical.localName === 'technical') {
            for (const mark of technical.childElements()) if (['hammer-on', 'pull-off'].includes(mark.localName)) {
                // Source start/stop is authoritative. alphaTab marks both ends
                // as a new origin and can continue a hammer into the next note.
                note.isHammerPullOrigin = false;
                const key = `${track.index}:${staff.index}:${note.beat.voice.index}:${mark.localName}:${mark.getAttribute('number', '1')}`;
                if (mark.getAttribute('type') === 'start') phraseStarts.set(key, note);
                else if (mark.getAttribute('type') === 'stop') {
                    const origin = phraseStarts.get(key);
                    if (origin) {
                        phrases.push({ origin, target: note }); phraseOrigins.set(note, origin); phraseTargets.set(origin, note);
                        phraseStarts.delete(key);
                    }
                }
            }
        }
        const writtenTies = notations ? [...notations.childElements()].filter(c => c.localName === 'tied') : [];
        if (writtenTies.some(mark => mark.getAttribute('type') === 'let-ring')) note.isLetRing = true;
        const playbackTies = [...element.childElements()].filter(c => c.localName === 'tie');
        const sourceTies = (playbackTies.length ? playbackTies : writtenTies).map(mark => ({
            type: mark.getAttribute('type'),
            number: mark.getAttribute('number', '') || writtenTies.find(written =>
                written.getAttribute('type') === mark.getAttribute('type'))?.getAttribute('number', '') || ''
        }));
        const pitch = note.octave * 12 + note.tone;
        const key = mark => `${track.index}:${staff.index}:${note.beat.voice.index}:${pitch}:${mark.number}`;
        for (const mark of sourceTies) if (['stop', 'continue'].includes(mark.type)) {
            tieStops.push([note, key(mark)]);
            let originKey = key(mark), origin = ties.get(originKey);
            if (!origin) {
                // Real Sibelius guitar exports change voice number across a
                // tie. Allow that only when the same staff/pitch/number has a
                // single open origin, never choose an arbitrary other voice.
                const suffix = `:${pitch}:${mark.number}`;
                const candidates = [...ties].filter(([id]) => id.startsWith(`${track.index}:${staff.index}:`) && id.endsWith(suffix));
                if (candidates.length === 1) [originKey, origin] = candidates[0];
            }
            if (origin) {
                note.isTieDestination = true; note.tieOrigin = origin; origin.tieDestination = note; ties.delete(originKey);
                // A tied harmonic sustains the sounding overtone across bars.
                if (origin.harmonicType === alphaTab.model.HarmonicType.Natural && note.string === origin.string && note.fret === origin.fret) {
                    note.harmonicType = origin.harmonicType;
                    note.harmonicValue = origin.harmonicValue;
                }
            }
        }
        for (const mark of sourceTies) if (['start', 'continue'].includes(mark.type)) {
            ties.set(key(mark), note);
            tieStarts.push([note, key(mark)]);
        }
    };
    const addTempo = (bar, bpm, ticks) => {
        if (!(bpm > 0) || !Number.isFinite(bpm)) return;
        const automation = new alphaTab.model.Automation();
        automation.type = alphaTab.model.AutomationType.Tempo;
        automation.value = bpm;
        automation.ratioPosition = ticks / bar.calculateDuration(false);
        if (!reader._hasSameTempo(bar, automation)) bar.tempoAutomations.push(automation);
    };
    reader._parseMetronome = (element, bar, ratio) => {
        const unit = element.findChildElement('beat-unit');
        const perMinute = Number(element.findChildElement('per-minute')?.innerText);
        if (!unit) return; // Metric-modulation equations have no literal BPM.
        const denominator = reader._parseBeatDuration(unit);
        const dots = [...element.childElements()].filter(c => c.localName === 'beat-unit-dot').length;
        addTempo(bar, perMinute * 4 / denominator * (2 - 2 ** -dots), ratio * bar.calculateDuration(false));
    };
    const parseSound = reader._parseSound.bind(reader);
    reader._parseSound = (element, bar, track) => {
        parseSound(element, bar, track);
        if (!preview.inDirection) preview.sound(element, bar, track, { bar: bar.index,
            beat: (reader._musicalPosition + reader._musicXmlDivisionsToAlphaTabTicks(Number(element.findChildElement('offset')?.innerText ?? 0))) / PPQN,
            staff: -1, voice: -1 });
        // Standalone <sound tempo> must be a BPM automation, not alphaTab's
        // percent-volume interpolation attached to whichever voice comes next.
        if (element.attributes.has('tempo')) {
            reader._nextBeatAutomations = reader._nextBeatAutomations?.filter(a => a.type !== alphaTab.model.AutomationType.Tempo) ?? null;
            const offset = Number(element.findChildElement('offset')?.innerText ?? 0);
            addTempo(bar, Number(element.attributes.get('tempo')),
                reader._musicalPosition + reader._musicXmlDivisionsToAlphaTabTicks(offset));
        }
    };
    const parseDirection = reader._parseDirection.bind(reader);
    reader._parseDirection = (element, bar, track) => {
        readNavigationWords(element, bar, writtenJumps);
        // A bracket alone has no playback meaning. Keep its explicit limits
        // only for notes that independently carry a standard let-ring mark.
        for (const group of element.childElements()) if (group.localName === 'direction-type') {
            for (const bracket of group.childElements()) if (bracket.localName === 'bracket') {
                const staff = Number(element.findChildElement('staff')?.innerText ?? 0) - 1;
                const voice = Number(element.findChildElement('voice')?.innerText ?? 0) - 1;
                const key = `${track.index}:${staff}:${voice}:${bracket.getAttribute('number', '1')}`;
                const point = { bar: bar.index, tick: reader._musicalPosition +
                    reader._musicXmlDivisionsToAlphaTabTicks(Number(element.findChildElement('offset')?.innerText ?? 0)) };
                if (bracket.getAttribute('type') === 'start') ringStarts.set(key, point);
                else if (bracket.getAttribute('type') === 'stop' && ringStarts.has(key)) {
                    ringSpans.push({ track: track.index, staff, voice, start: ringStarts.get(key), end: point });
                    ringStarts.delete(key);
                }
            }
        }
        preview.direction(element, bar, track, reader._musicalPosition,
            divisions => reader._musicXmlDivisionsToAlphaTabTicks(divisions), unit => reader._parseBeatDuration(unit));
        preview.inDirection = true;
        const offset = element.findChildElement('offset'), sound = element.findChildElement('sound');
        const existing = new Set(bar.tempoAutomations);
        parseDirection(element, bar, track);
        const visualOffset = Number(offset?.innerText ?? 0);
        const soundOffset = sound?.findChildElement('offset');
        const playbackOffset = soundOffset ? Number(soundOffset.innerText) : offset?.getAttribute('sound', 'no') === 'yes' ? visualOffset : 0;
        // alphaTab treats MusicXML divisions as ticks. Convert offsets to PPQN,
        // and let an explicit sound tempo override a printed metronome marking.
        if (sound?.attributes.has('tempo')) {
            bar.tempoAutomations = bar.tempoAutomations.filter(a => existing.has(a));
            addTempo(bar, Number(sound.attributes.get('tempo')), reader._musicalPosition + reader._musicXmlDivisionsToAlphaTabTicks(playbackOffset));
        } else for (const automation of bar.tempoAutomations) if (!existing.has(automation))
            automation.ratioPosition = (reader._musicalPosition + reader._musicXmlDivisionsToAlphaTabTicks(visualOffset)) / bar.calculateDuration(false);
        if (sound) {
            // Other playback directions inside <direction><sound> were ignored.
            const tempo = sound.attributes.get('tempo');
            sound.attributes.delete('tempo');
            reader._parseSound(sound, bar, track);
            if (tempo !== undefined) sound.attributes.set('tempo', tempo);
        }
        preview.inDirection = false;
    };
    const parsePitch = reader._parsePitch.bind(reader);
    reader._parsePitch = element => {
        const note = parsePitch(element);
        const step = ['C', 'D', 'E', 'F', 'G', 'A', 'B'].indexOf(element.findChildElement('step')?.innerText.trim());
        const alter = Number(element.findChildElement('alter')?.innerText ?? 0);
        const octave = Number(element.findChildElement('octave')?.innerText);
        if (!Number.isInteger(alter)) throw Error('UNSUPPORTED_MICROTONAL_PITCH');
        if (step >= 0 && Number.isInteger(alter) && Math.abs(alter) <= 2) {
            pitches.set(note, { written_step: step, written_alter: alter,
                ...(Number.isInteger(octave) && octave >= 0 && octave <= 9 ? { written_octave: octave } : {}) });
        }
        return note;
    };
    const parseAttributes = reader._parseAttributes.bind(reader);
    reader._parseAttributes = (element, measure, track) => {
        let playbackMeter = null;
        for (const attribute of element.childElements()) {
            const mark = { staff: Number(attribute.getAttribute('number', '0')) - 1,
                beat: reader._musicalPosition / PPQN };
            if (attribute.localName === 'key') {
                const fifths = attribute.findChildElement('fifths')?.innerText.trim();
                mark.signature = {};
                if (/^[+-]?[0-7]$/.test(fifths)) {
                    mark.signature.key_fifths = Number(fifths);
                    const mode = attribute.findChildElement('mode')?.innerText.trim();
                    if (mode && mode !== 'none') mark.signature.key_mode = mode;
                }
            } else if (attribute.localName === 'time' && mark.beat === 0) {
                const symbol = attribute.getAttribute('symbol', '');
                mark.timeSymbol = ['common', 'cut'].includes(symbol) ? symbol : '';
                const groups = writtenTimeGroups(attribute);
                mark.timeGroups = groups.length > 1 || groups[0]?.beats.length > 1 ? groups : [];
                if (groups.length && mark.staff <= 0) {
                    const unit = Math.max(...groups.map(group => group.unit));
                    const numerator = groups.reduce((sum, group) =>
                        sum + group.beats.reduce((count, beat) => count + beat, 0) * unit / group.unit, 0);
                    if (numerator <= 128) playbackMeter = { numerator, unit };
                }
            } else continue;
            if (!marks.has(track)) marks.set(track, new Map());
            const measures = marks.get(track);
            if (!measures.has(measure.index)) measures.set(measure.index, []);
            measures.get(measure.index).push(mark);
        }
        parseAttributes(element, measure, track);
        if (playbackMeter) {
            // alphaTab handles additive numerators but only reads the first
            // beats/beat-type pair. Playback needs the full written measure.
            measure.timeSignatureNumerator = playbackMeter.numerator;
            measure.timeSignatureDenominator = playbackMeter.unit;
        }
    };
    const document = allowCompact && reader.readScoreFromDom && xml.length >= 256 * 1024 ? compactDocument(xml) : null;
    reader.init(document ? alphaTab.io.ByteBuffer.empty() : alphaTab.io.ByteBuffer.fromBuffer(new TextEncoder().encode(xml)), new alphaTab.Settings());
    let score;
    try {
        score = document ? reader.readScoreFromDom(document) : reader.readScore();
    } catch (error) {
        // A rare notation may require XML node features beyond the compact
        // reader. Retry with a fresh importer and fresh notation collectors.
        if (document) return readWrittenScore(xml, false);
        throw error;
    }
    for (const track of score.tracks) expandTextRepeats(track, preview, hiddenRests);
    const signatures = new Map();
    resolvePlaybackJumps(score, writtenJumps);
    for (const [track, measures] of marks) for (const staff of track.staves) {
        let current = {}, timeSymbol = '', timeGroups = [];
        for (const bar of staff.bars) {
            let opening = current;
            const changes = [];
            for (const mark of (measures.get(bar.index) ?? []).sort((a, b) => a.beat - b.beat)) {
                if (mark.staff >= 0 && mark.staff !== staff.index) continue;
                if (mark.timeSymbol !== undefined) {
                    timeSymbol = mark.timeSymbol;
                    timeGroups = mark.timeGroups;
                    continue;
                }
                current = mark.signature;
                if (mark.beat === 0) opening = current;
                else changes.push({ beat: mark.beat, ...current });
            }
            const signature = { ...opening };
            if (systemBreaks.has(bar.index)) signature.new_system = true;
            const line = alphaTab.model.BarLineStyle;
            if (bar.barLineLeft === line.LightLight) signature.start_barline = 'light-light';
            if (bar.barLineRight === line.LightLight) signature.end_barline = 'light-light';
            if (bar.barLineRight === line.LightHeavy) signature.end_barline = 'light-heavy';
            if (changes.length) signature.key_changes = changes;
            if (timeSymbol) signature.time_symbol = timeSymbol;
            if (timeGroups.length) signature.time_groups = timeGroups;
            signatures.set(bar, signature);
        }
    }
    function writtenScoreNote(note, midi) {
        const { written_octave, ...pitch } = pitches.get(note) ?? {};
        // A natural harmonic may be printed at its touching pitch while the
        // practice target and backing still use the sounding overtone.
        const writtenHarmonic = note.harmonicType === alphaTab.model.HarmonicType.Natural && written_octave !== undefined;
        const agreesWithSound = ([0, 2, 4, 5, 7, 9, 11][pitch.written_step] + pitch.written_alter + 12) % 12 === midi % 12;
        const spelling = writtenHarmonic ? { ...pitch, written_octave } : agreesWithSound ? pitch : undefined;
        const style = preview.noteStyles.get(note);
        // Use written anchors for the paper preview, independent of the first
        // playback pass. Some held notes change voice or end in two voltas.
        const link = {};
        if (note.tieOrigin) {
            link.written_tie_from = note.tieOrigin.id;
            const side = preview.noteStyles.get(note.tieOrigin)?.tie_out_placement;
            if (side) link.tie_in_placement = side;
        }
        if (note.tieDestination) link.written_tie_id = note.id;
        const ordinal = writtenOrdinals.get(note);
        return { ...spelling, ...link, ...style, ...(ordinal === undefined ? {} : { editor_source_ordinal: ordinal }) };
    }
    return { score, credits, instruments, sourcePartIds, backingOnlyTracks, phrases, phraseOrigins, phraseTargets, ringSpans, arpeggios, instrumentNoteCount: instrumentNotes.length,
        // The converter's writtenPitch hook supplies display fields only in score_bars.
        notation: { endingTies: endingTieTargets(tieStarts, tieStops, durations),
            writtenSignatures: bar => signatures.get(bar), writtenPitch: writtenScoreNote,
            isWrittenRest: beat => writtenRests.has(beat), isHiddenRest: beat => hiddenRests.has(beat),
            noteDurationTicks: note => durations.get(note), releaseDurationTicks: note => releases.get(note),
            performedDurationTicks: note => performedDurations.get(note),
            restStep: beat => writtenRests.get(beat), writtenGrace: beat => preview.grace.get(beat),
            alternateFrets: note => alternateFrets.get(note),
            leftHandFingering: note => preview.fingerings.get(note) ?? {},
            trackNotation: (track, fallback) => preview.result(track, fallback) } };
}

function letRingDurations(score, spans, writtenDuration) {
    const durations = new WeakMap();
    if (!spans.length || !score.masterBars.length) return durations;
    const end = score.masterBars.at(-1).start + score.masterBars.at(-1).calculateDuration(true);
    const ranges = spans.map(span => ({ ...span,
        start: score.masterBars[span.start.bar].start + span.start.tick,
        end: Math.min(end, score.masterBars[span.end.bar].start + span.end.tick) }));
    for (const track of score.tracks) for (const staff of track.staves) {
        const notes = staff.bars.flatMap(bar => bar.voices.flatMap(voice => voice.beats.flatMap(beat => beat.notes)))
            .sort((a, b) => a.beat.absolutePlaybackStart - b.beat.absolutePlaybackStart);
        for (let i = 0; i < notes.length; i++) {
            const note = notes[i], start = note.beat.absolutePlaybackStart;
            if (!note.isLetRing || !note.isStringed) continue;
            const span = ranges.findLast(range => range.track === track.index &&
                (range.staff < 0 || range.staff === staff.index) &&
                (range.voice < 0 || range.voice === note.beat.voice.index) && start >= range.start && start < range.end);
            if (!span) continue;
            const next = notes.slice(i + 1).find(candidate => candidate.string === note.string &&
                candidate.beat.absolutePlaybackStart > start && !candidate.isTieDestination);
            const stop = Math.min(span.end, next?.beat.absolutePlaybackStart ?? end);
            durations.set(note, Math.max(writtenDuration(note) ?? note.beat.playbackDuration, stop - start));
        }
    }
    return durations;
}

function inferFingering(score, durationOf, phraseOrigins, phraseTargets) {
    const summaries = new Map();
    for (const track of score.tracks) {
        const entries = [];
        for (const staff of track.staves) {
            if (staff.isPercussion) continue;
            const notes = staff.bars.flatMap(bar => bar.voices.flatMap(voice => voice.beats.flatMap(beat => beat.notes)));
            if (!notes.some(note => !note.isStringed && note.isPiano)) continue;
            if (!staff.tuning.length) staff.stringTuning.tunings = [64, 59, 55, 50, 45, 40];
            for (const note of notes) {
                const beat = note.beat;
                const start = beat.voice.bar.masterBar.start + beat.playbackStart;
                let root = note, last = note;
                while (root.tieOrigin || phraseOrigins.has(root)) root = root.tieOrigin || phraseOrigins.get(root);
                while (last.tieDestination || phraseTargets.has(last)) last = last.tieDestination || phraseTargets.get(last);
                const end = last.beat.voice.bar.masterBar.start + last.beat.playbackStart + (durationOf(last) ?? last.beat.playbackDuration);
                const entry = { note, root: root.id, start, end, midi: note.realValue, inferred: !note.isStringed, choices: [] };
                if (!entry.inferred) entry.choices.push({ string: note.string, fret: note.fret });
                else if (!note.isHarmonic) for (let string = 1; string <= staff.tuning.length; string++) {
                    const fret = entry.midi - (staff.tuning.at(-string) + staff.capo - staff.transpositionPitch);
                    if (Number.isInteger(fret) && fret >= 0 && fret <= 36) entry.choices.push({ string, fret });
                }
                entries.push(entry);
            }
        }
        entries.sort((a, b) => a.start - b.start || a.midi - b.midi);
        let states = [{ active: new Map(), position: 1, cost: 0, previous: null, assignments: [] }];
        for (let index = 0; index < entries.length;) {
            const start = entries[index].start, group = [];
            while (index < entries.length && entries[index].start === start) group.push(entries[index++]);
            const next = new Map();
            for (const state of states) {
                const held = new Map([...state.active].filter(([, item]) => item.end > start));
                const groupRoots = new Set(group.map(e => e.root));
                const heldFrets = [...held.values()].filter(e => !groupRoots.has(e.root) && e.fret > 0).map(e => e.fret);
                const candidates = []; let visited = 0;
                function choose(i, used, frets, assignments, cost) {
                    if (++visited > 20000) return;
                    if (i === group.length) { candidates.push({ assignments, cost }); return; }
                    const entry = group[i];
                    const tiedString = [...held].find(([, item]) => item.root === entry.root)?.[0];
                    for (const option of entry.choices) {
                        if (used.has(option.string) || (tiedString !== undefined && option.string !== tiedString)) continue;
                        const occupied = held.get(option.string);
                        if (occupied && occupied.root !== entry.root) continue;
                        const span = option.fret ? [...frets, option.fret] : frets;
                        if (entry.inferred && span.length && Math.max(...span) - Math.min(...span) > 5) continue;
                        const movement = option.fret ? Math.abs(option.fret - state.position) : 0;
                        choose(i + 1, new Set([...used, option.string]), span, [...assignments, option],
                            cost + movement + option.fret * 0.15);
                    }
                    // An out-of-range/unassignable note stays in the backing;
                    // never shift its octave to manufacture a playable target.
                    choose(i + 1, used, frets, [...assignments, null], cost + 10000);
                }
                choose(0, new Set(), heldFrets, [], 0);
                candidates.sort((a, b) => a.cost - b.cost);
                for (const candidate of candidates.slice(0, 16)) {
                    const active = new Map(held), positions = [];
                    for (let i = 0; i < group.length; i++) {
                        const option = candidate.assignments[i];
                        if (!option) continue;
                        active.set(option.string, { root: group[i].root, end: group[i].end, fret: option.fret });
                        if (option.fret) positions.push(option.fret);
                    }
                    const position = positions.length ? Math.min(...positions) : state.position;
                    const key = `${position}|${[...active].sort((a,b) => a[0]-b[0]).map(([string,item]) => `${string}:${item.root}:${item.fret}`).join(',')}`;
                    const cost = state.cost + candidate.cost;
                    if (!next.has(key) || cost < next.get(key).cost)
                        next.set(key, { active, position, cost, previous: state, assignments: group.map((entry,i) => [entry,candidate.assignments[i]]) });
                }
            }
            // Retain alternate positions until later voices/sustains determine
            // feasibility; greedy lowest-fret choices lose real guitar notes.
            states = [...next.values()].sort((a,b) => a.cost-b.cost).slice(0, 96);
        }
        let inferredCount = 0, omitted = 0;
        for (let state = states[0]; state; state = state.previous) for (const [entry, option] of state.assignments) {
            if (!entry.inferred) continue;
            if (!option) { omitted++; continue; }
            entry.note.string = option.string; entry.note.fret = option.fret;
            entry.note.beat.noteStringLookup.set(option.string, entry.note);
            inferredCount++;
        }
        summaries.set(track.index, { inferredCount, omitted });
    }
    return summaries;
}

export function importMusicXml(inputPath, outputDirectory) {
    if (fs.statSync(inputPath).size > MAX_INPUT) throw Error('FILE_TOO_LARGE');
    const source = fs.readFileSync(inputPath);
    if (source.length > MAX_INPUT) throw Error('FILE_TOO_LARGE');
    const ext = path.extname(inputPath).toLowerCase();
    if (!['.xml', '.musicxml', '.mxl'].includes(ext)) throw Error('UNSUPPORTED_EXTENSION');
    const xml = ext === '.mxl' ? extractMxl(source) : source;
    if (xml.length > MAX_EXPANDED) throw Error('XML_TOO_LARGE');
    const text = xml.toString('utf8');
    if (/<!ENTITY/i.test(text)) throw Error('UNSUPPORTED_XML_ENTITY');
    if (!/<(?:[\w.-]+:)?score-(?:partwise|timewise)\b/i.test(text)) throw Error('NOT_MUSICXML_SCORE');
    const { score, credits, notation, instruments, sourcePartIds, backingOnlyTracks, phrases, phraseOrigins, phraseTargets, ringSpans, arpeggios, instrumentNoteCount } = readWrittenScore(text);
    // Guard against other alphaTab paths generating percussion articulation
    // on a non-percussion staff without an unambiguous source mapping.
    for (const track of score.tracks) for (const staff of track.staves) {
        if (staff.isPercussion) continue;
        for (const bar of staff.bars) for (const voice of bar.voices) for (const beat of voice.beats) for (const note of beat.notes)
            if (note.percussionArticulation >= 0) throw Error('UNSUPPORTED_NOTE_INSTRUMENT_MAPPING');
    }
    const fingering = inferFingering(score, notation.noteDurationTicks, phraseOrigins, phraseTargets);
    resolveArpeggioBrushes(arpeggios, notation.noteDurationTicks);
    const ringDurations = letRingDurations(score, ringSpans, notation.noteDurationTicks);
    notation.letRingDurationTicks = note => ringDurations.get(note);
    for (const { origin, target } of phrases) {
        if (!origin.isStringed || origin.string !== target.string) continue;
        origin.isHammerPullOrigin = true; origin.hammerPullDestination = target; target.hammerPullOrigin = origin;
    }
    const result = convertScore(score, path.resolve(inputPath), path.resolve(outputDirectory), notation, { publishManifest: false });
    for (const track of result.tracks) {
        const summary = fingering.get(track.source_track_index);
        track.editor_source_part_id = sourcePartIds.get(track.source_track_index);
        Object.assign(track.instrument, instruments.get(track.source_track_index));
        track.fingering_inferred = summary.inferredCount > 0;
        if (backingOnlyTracks.has(track.source_track_index)) {
            track.playable = false;
            track.role = 'backing';
        }
        if (summary.omitted) track.warnings.push({ code: 'UNASSIGNABLE_FINGERING', note_count: summary.omitted,
            message: 'Notes without a feasible guitar fingering remain in the source score and backing.' });
    }
    for (const track of result.backing.tracks) {
        const gameTrack = result.tracks.find(candidate => candidate.id === track.id);
        if (!gameTrack) continue;
        Object.assign(track.instrument, instruments.get(gameTrack.source_track_index));
        if (backingOnlyTracks.has(gameTrack.source_track_index)) track.role = 'backing';
    }
    Object.assign(result, credits);
    result.composer = credits.composer || score.artist || score.music || '';
    result.musicxml_normalized_instrument_note_count = instrumentNoteCount;
    result.importer_version = IMPORT_VERSION;
    result.source_sha256 = createHash('sha256').update(source).digest('hex');
    result.format = 'musicxml';
    result.backing.warnings.push('MusicXML import preserves supported notation; not every technique or playback direction is guaranteed.');
    // convertScore already wrote each track's notes and notation. Publish the
    // XML metadata without embedding those arrays a second time. Source heads
    // are for full-document consumers only, never on the playback path.
    const tracks = result.tracks.map(({ notes, source_notes, score_bars, score_marks, chords, ...track }, index) => {
        track.chart_file = `track_${index}.notes.json`;
        track.score_file = `track_${index}.score.json`;
        // Ordinary notes are the same objects in both arrays. Ornamentation,
        // omitted pitches and assisted fingerings can change that relationship.
        if (notes.length === source_notes.length && notes.every((head, i) => head === source_notes[i])) {
            track.source_file = track.chart_file;
        } else {
            track.source_file = `track_${index}.source.json`;
            fs.writeFileSync(path.join(outputDirectory, track.source_file), JSON.stringify(source_notes));
        }
        if (chords.length) {
            track.chords_file = `track_${index}.chords.json`;
            track.chord_count = chords.length;
            fs.writeFileSync(path.join(outputDirectory, track.chords_file), JSON.stringify(chords));
        } else track.chords = [];
        return track;
    });
    // Alignment can exceed the size of all track summaries combined. MIDI
    // stems use the original clock and never need these external-audio cues.
    const { alignment_reference, ...backing } = result.backing;
    backing.alignment_file = 'alignment.json';
    fs.writeFileSync(path.join(outputDirectory, backing.alignment_file), JSON.stringify(alignment_reference));
    const manifest = { ...result, cache_directory: path.resolve(outputDirectory), tracks, backing };
    fs.writeFileSync(path.join(outputDirectory, 'song.json'), JSON.stringify(manifest));
    return result;
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
    try {
        if (process.argv.length !== 4) throw Error('USAGE: node import_musicxml.mjs INPUT OUTPUT_DIRECTORY');
        const result = importMusicXml(process.argv[2], process.argv[3]);
        console.log(JSON.stringify({ ok: true, title: result.title, tracks: result.tracks.length, playable_tracks: result.tracks.filter(t => t.playable).length }));
    } catch (error) { console.error(error?.message || String(error)); process.exitCode = 1; }
}
