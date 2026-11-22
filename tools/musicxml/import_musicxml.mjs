/** Import MusicXML through the pinned alphaTab reader and existing GP playback contract. */
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { inflateRawSync } from 'node:zlib';
import * as alphaTab from '../guitar_pro/node_modules/@coderline/alphatab/dist/alphaTab.mjs';
import { convertScore, PPQN } from '../guitar_pro/import_guitar_pro.mjs';
import { MusicXmlNotation } from './score_notation.mjs';

export const IMPORT_VERSION = 'musicxml-v13';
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

function readSongCredits(root) {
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
                        const name = field.getAttribute('name', '').toLowerCase();
                        if (field.localName === 'miscellaneous-field' && ['album', 'genre', 'description'].includes(name))
                            info[name] = field.innerText.trim();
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

function readWrittenScore(xml) {
    // alphaTab 1.8.4's Bar defaults to C major even without a <key>, and
    // retains only measure-start keys. Capture the source marks on the same pass.
    const reader = alphaTab.Environment.buildImporters().find(importer => importer.name === 'MusicXML');
    const preview = new MusicXmlNotation();
    const writtenJumps = new Map();
    const parseMeasure = reader._parsePartMeasure.bind(reader);
    reader._parsePartMeasure = (element, bar, track, ...args) => {
        preview.current = bar;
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
        parseHarmony(element, track);
    };
    // alphaTab puts both printed composer and arranger in score.artist.
    // Read their explicit roles on the same XML pass before they are collapsed.
    let credits;
    const parseDom = reader._parseDom.bind(reader);
    reader._parseDom = dom => {
        const root = dom.firstElement;
        credits = readSongCredits(root);
        parseDom(dom);
    };
    const marks = new Map(), pitches = new WeakMap(), durations = new WeakMap(), ties = new Map(), instruments = new Map();
    const phraseStarts = new Map(), phrases = [], phraseOrigins = new Map(), phraseTargets = new Map();
    const ringStarts = new Map(), ringSpans = [];
    const parsePart = reader._parseScorePart.bind(reader);
    reader._parseScorePart = element => {
        parsePart(element);
        const track = reader._idToTrackInfo.get(element.getAttribute('id')).track;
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
    };
    const importedNotes = [], instrumentNotes = [], writtenRests = new Set();
    const finalizeNote = reader._finalizeImportedNote.bind(reader);
    reader._finalizeImportedNote = (note, track, instrumentId, pitched, visible) => {
        const staff = note.beat.voice.bar.staff;
        // The default tuning must not replace a written pitch (for example a
        // low D with an omitted drop-D tuning). Check every note after source
        // transposition; incompatible fingering uses the existing inference.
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
        const count = importedNotes.length;
        parseNote(element, measure, track);
        if (element.findChildElement('rest')) writtenRests.add(reader._lastBeat);
        preview.note(element, track, reader._lastBeat, importedNotes.length === count ? null : importedNotes.at(-1),
            type => reader._parseBeatDuration(type));
        if (importedNotes.length === count) return;
        const note = importedNotes.at(-1), staff = note.beat.voice.bar.staff;
        const duration = element.findChildElement('duration');
        if (duration) durations.set(note, reader._parseDuration(duration));
        const accidental = element.findChildElement('accidental');
        const written = pitches.get(note);
        if (written && accidental?.getAttribute('print-object', 'yes') !== 'no' &&
            ['flat', 'natural', 'sharp', 'double-sharp', 'flat-flat'].includes(accidental?.innerText.trim())) {
            written.written_accidental = true;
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
            let originKey = key(mark), origin = ties.get(originKey);
            if (!origin) {
                // Real Sibelius guitar exports change voice number across a
                // tie. Allow that only when the same staff/pitch/number has a
                // single open origin, never choose an arbitrary other voice.
                const suffix = `:${pitch}:${mark.number}`;
                const candidates = [...ties].filter(([id]) => id.startsWith(`${track.index}:${staff.index}:`) && id.endsWith(suffix));
                if (candidates.length === 1) [originKey, origin] = candidates[0];
            }
            if (origin) { note.isTieDestination = true; note.tieOrigin = origin; origin.tieDestination = note; ties.delete(originKey); }
        }
        for (const mark of sourceTies) if (['start', 'continue'].includes(mark.type)) ties.set(key(mark), note);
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
        if (!Number.isInteger(alter)) throw Error('UNSUPPORTED_MICROTONAL_PITCH');
        if (step >= 0 && Number.isInteger(alter) && Math.abs(alter) <= 2) {
            pitches.set(note, { written_step: step, written_alter: alter });
        }
        return note;
    };
    const parseAttributes = reader._parseAttributes.bind(reader);
    reader._parseAttributes = (element, measure, track) => {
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
            } else continue;
            if (!marks.has(track)) marks.set(track, new Map());
            const measures = marks.get(track);
            if (!measures.has(measure.index)) measures.set(measure.index, []);
            measures.get(measure.index).push(mark);
        }
        parseAttributes(element, measure, track);
    };
    reader.init(alphaTab.io.ByteBuffer.fromBuffer(new TextEncoder().encode(xml)), new alphaTab.Settings());
    const score = reader.readScore(), signatures = new Map();
    resolvePlaybackJumps(score, writtenJumps);
    for (const [track, measures] of marks) for (const staff of track.staves) {
        let current = {}, timeSymbol = '';
        for (const bar of staff.bars) {
            let opening = current;
            const changes = [];
            for (const mark of (measures.get(bar.index) ?? []).sort((a, b) => a.beat - b.beat)) {
                if (mark.staff >= 0 && mark.staff !== staff.index) continue;
                if (mark.timeSymbol !== undefined) { timeSymbol = mark.timeSymbol; continue; }
                current = mark.signature;
                if (mark.beat === 0) opening = current;
                else changes.push({ beat: mark.beat, ...current });
            }
            const signature = { ...opening };
            if (changes.length) signature.key_changes = changes;
            if (timeSymbol) signature.time_symbol = timeSymbol;
            signatures.set(bar, signature);
        }
    }
    function writtenPitch(note, midi) {
        const pitch = pitches.get(note);
        if (pitch && ([0, 2, 4, 5, 7, 9, 11][pitch.written_step] + pitch.written_alter + 12) % 12 === midi % 12) return pitch;
    }
    return { score, credits, instruments, phrases, phraseOrigins, phraseTargets, ringSpans, instrumentNoteCount: instrumentNotes.length,
        notation: { writtenSignatures: bar => signatures.get(bar), writtenPitch,
            isWrittenRest: beat => writtenRests.has(beat),
            noteDurationTicks: note => durations.get(note), writtenGrace: beat => preview.grace.get(beat),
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
    const { score, credits, notation, instruments, phrases, phraseOrigins, phraseTargets, ringSpans, instrumentNoteCount } = readWrittenScore(text);
    // Guard against other alphaTab paths generating percussion articulation
    // on a non-percussion staff without an unambiguous source mapping.
    for (const track of score.tracks) for (const staff of track.staves) {
        if (staff.isPercussion) continue;
        for (const bar of staff.bars) for (const voice of bar.voices) for (const beat of voice.beats) for (const note of beat.notes)
            if (note.percussionArticulation >= 0) throw Error('UNSUPPORTED_NOTE_INSTRUMENT_MAPPING');
    }
    const fingering = inferFingering(score, notation.noteDurationTicks, phraseOrigins, phraseTargets);
    const ringDurations = letRingDurations(score, ringSpans, notation.noteDurationTicks);
    notation.letRingDurationTicks = note => ringDurations.get(note);
    for (const { origin, target } of phrases) {
        if (!origin.isStringed || origin.string !== target.string) continue;
        origin.isHammerPullOrigin = true; origin.hammerPullDestination = target; target.hammerPullOrigin = origin;
    }
    const result = convertScore(score, path.resolve(inputPath), path.resolve(outputDirectory), notation);
    for (const track of result.tracks) {
        const summary = fingering.get(track.source_track_index);
        Object.assign(track.instrument, instruments.get(track.source_track_index));
        track.fingering_inferred = summary.inferredCount > 0;
        if (summary.omitted) track.warnings.push({ code: 'UNASSIGNABLE_FINGERING', note_count: summary.omitted,
            message: 'Notes without a feasible guitar fingering remain in the source score and backing.' });
    }
    for (const track of result.backing.tracks) {
        const gameTrack = result.tracks.find(candidate => candidate.id === track.id);
        if (gameTrack) Object.assign(track.instrument, instruments.get(gameTrack.source_track_index));
    }
    Object.assign(result, credits);
    result.composer = credits.composer || score.artist || score.music || '';
    result.musicxml_normalized_instrument_note_count = instrumentNoteCount;
    result.importer_version = IMPORT_VERSION;
    result.format = 'musicxml';
    result.backing.warnings.push('MusicXML import preserves supported notation; not every technique or playback direction is guaranteed.');
    fs.writeFileSync(path.join(outputDirectory, 'song.json'), JSON.stringify(result));
    return result;
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
    try {
        if (process.argv.length !== 4) throw Error('USAGE: node import_musicxml.mjs INPUT OUTPUT_DIRECTORY');
        const result = importMusicXml(process.argv[2], process.argv[3]);
        console.log(JSON.stringify({ ok: true, title: result.title, tracks: result.tracks.length, playable_tracks: result.tracks.filter(t => t.playable).length }));
    } catch (error) { console.error(error?.message || String(error)); process.exitCode = 1; }
}
