/** Edit verified GP6 occurrences without rewriting foreign XML records. */
import { model } from '../../runtime/alphatab/alphaTab.mjs';
import { measureRests, remapMeasure, validateMeasureOperation, navigationAfterDelete } from './legacy_gp_measures.mjs';
import { gpxTechniquePlan, gpxTechniqueState } from './gpx_note_techniques.mjs';
import { ordinaryRhythm, resizeOptions } from './legacy_gp_duration.mjs';
const sections = ['MasterBars', 'Bars', 'Voices', 'Beats', 'Notes'];
const recordNames = ['MasterBar', 'Bar', 'Voice', 'Beat', 'Note'];
const xmlToken = /<!--[\s\S]*?-->|<\?[\s\S]*?\?>|<!\[CDATA\[[\s\S]*?\]\]>|<\/([A-Za-z_][\w.-]*)\s*>|<([A-Za-z_][\w.-]*)(?:\s+(?:[^"'<>]|"[^"]*"|'[^']*')*)?\/?>/gy;
const invalid = () => Error('LEGACY_GP_UNSUPPORTED');

function readTree(text) {
    const stack = [];
    let root;
    let cursor = 0;
    let count = 0;
    while ((cursor = text.indexOf('<', cursor)) >= 0) {
        xmlToken.lastIndex = cursor;
        const token = xmlToken.exec(text);
        if (!token) throw invalid();
        const start = cursor;
        cursor = xmlToken.lastIndex;
        if (token[1]) {
            const node = stack.pop();
            if (node?.name !== token[1]) throw invalid();
            node.close = start;
            node.end = cursor;
        } else if (token[2]) {
            if (++count > 750_000 || stack.length > 120) throw invalid();
            const node = { name: token[2], start, open: cursor, close: cursor, end: cursor, children: [] };
            if (stack.length) stack.at(-1).children.push(node);
            else if (root) throw invalid();
            else root = node;
            if (!token[0].endsWith('/>')) stack.push(node);
        }
    }
    if (stack.length || root?.name !== 'GPIF') throw invalid();
    return root;
}

function child(node, name) {
    const matches = node?.children.filter(value => value.name === name);
    return matches?.length === 1 ? matches[0] : undefined;
}

function attribute(text, node, name) {
    const tags = /\s([\w.-]+)\s*=\s*(?:"([^"]*)"|'([^']*)')/g;
    let matched;
    for (const entry of text.slice(node.start, node.open).matchAll(tags)) {
        if (entry[1] !== name) continue;
        if (matched) return undefined;
        const value = entry[2] ?? entry[3];
        const end = node.start + entry.index + entry[0].length - 1;
        matched = { value, start: end - value.length, end };
    }
    return matched;
}

function plainText(text, node) {
    if (!node || node.children.length || node.close === node.open) return undefined;
    const value = text.slice(node.open, node.close);
    return value.includes('<') ? undefined : value.trim();
}

function referenceList(text, node, field) {
    const element = child(node, field);
    const value = plainText(text, element);
    if (!value || !/^(?:-1|\d+)(?:\s+(?:-1|\d+))*$/.test(value)) return [];
    return [...text.slice(element.open, element.close).matchAll(/-1|\d+/g)]
        .map(entry => ({ value: entry[0], start: element.open + entry.index, end: element.open + entry.index + entry[0].length }));
}

function fretTarget(text, record, note, strict = true) {
    const properties = child(record, 'Properties');
    if (!properties || (strict && record.children.some(element => !['Properties', 'Accidental'].includes(element.name)))) return undefined;
    const accidental = child(record, 'Accidental');
    if (strict && accidental && plainText(text, accidental) !== 'Natural') return undefined;
    const fields = properties.children.map(element => [attribute(text, element, 'name')?.value, element]);
    if (strict && (fields.length !== 2 || fields.some(([name, element]) => element.name !== 'Property' || !['Fret', 'String'].includes(name)))) return undefined;
    const selectField = name => {
        const matches = fields.filter(([id]) => id === name);
        return matches.length === 1 ? child(matches[0][1], name) : undefined;
    };
    const fret = selectField('Fret');
    const string = selectField('String');
    const value = plainText(text, fret);
    const stringValue = plainText(text, string);
    const tie = child(record, 'Tie');
    const nativeTie = tie && attribute(text, tie, 'destination')?.value.toLowerCase() === 'true';
    const inheritsFret = !strict && nativeTie && note.isTieDestination && Boolean(note.tieOrigin);
    if (!/^-?\d+$/.test(value ?? '') || !/^\d+$/.test(stringValue ?? '') ||
            (!inheritsFret && Number(value) !== note.fret) || Number(stringValue) !== note.string - 1) return undefined;
    const start = text.indexOf(value, fret.open);
    const stringStart = text.indexOf(stringValue, string.open);
    return { start, end: start + value.length, explicitFret: Number(value) === note.fret,
        stringField: { start: stringStart, end: stringStart + stringValue.length } };
}

export function readGpxTargets(source, score) {
    const text = new TextDecoder('utf-8', { fatal: true, ignoreBOM: true }).decode(source);
    if (!Buffer.from(text, 'utf8').equals(source)) throw invalid();
    const root = readTree(text);
    if (!/^6(?:\.\d+)*$/.test(plainText(text, child(root, 'GPVersion')) ?? '')) throw invalid();
    const collectionNodes = sections.map(name => child(root, name));
    if (collectionNodes.some(node => !node)) throw invalid();
    const masters = collectionNodes[0].children;
    if (masters.length !== score.masterBars.length || masters.some(bar => bar.name !== 'MasterBar')) throw invalid();
    const trackRefs = referenceList(text, child(root, 'MasterTrack'), 'Tracks');
    if (trackRefs.length !== score.tracks.length) throw invalid();
    const byId = collectionNodes.map(() => new Map());
    const usage = collectionNodes.map(() => new Map());
    const next = collectionNodes.map(() => 0);
    for (const [level, container] of collectionNodes.entries()) {
        for (const record of container.children) {
            if (record.name !== recordNames[level]) throw invalid();
            if (level > 0) {
                const id = attribute(text, record, 'id');
                if (!id || !/^\d+$/.test(id.value) || Number(id.value) >= 2 ** 31 - 1 || byId[level].has(id.value)) throw invalid();
                byId[level].set(id.value, record);
                next[level] = Math.max(next[level], Number(id.value) + 1);
            }
            if (level + 1 < sections.length) {
                for (const reference of referenceList(text, record, sections[level + 1])) {
                    const used = usage[level + 1];
                    used.set(reference.value, (used.get(reference.value) ?? 0) + 1);
                }
            }
        }
    }
    const staffs = score.tracks.flatMap(track => track.staves);
    const targetsByBeat = new WeakMap();
    function referenceChain(beat) {
        const voice = beat.voice;
        const bar = voice.bar;
        const staff = bar.staff;
        const staffOffset = staffs.indexOf(staff);
        const master = masters[bar.index];
        if (!master || staffOffset < 0 || staff.bars.length !== masters.length) return undefined;
        const bars = referenceList(text, master, 'Bars');
        if (bars.length !== staffs.length || bars.some(ref => ref.value === '-1')) return undefined;
        const barRef = bars[staffOffset];
        const barRecord = byId[1].get(barRef.value);
        const voices = referenceList(text, barRecord, 'Voices').filter(ref => ref.value !== '-1');
        // alphaTab pads omitted voice slots with empty voices at the end.
        if (voices.length > bar.voices.length ||
                bar.voices.slice(voices.length).some(extra => extra.beats.some(item => item.notes.length))) return undefined;
        const voiceRef = voices[voice.index];
        const voiceRecord = byId[2].get(voiceRef?.value);
        const beats = referenceList(text, voiceRecord, 'Beats').filter(ref => ref.value !== '-1');
        if (beats.length !== voice.beats.length) return undefined;
        const beatRef = beats[beat.index];
        const beatRecord = byId[3].get(beatRef?.value);
        const notes = referenceList(text, beatRecord, 'Notes').filter(ref => ref.value !== '-1');
        if (notes.length !== beat.notes.length) return undefined;
        return { master, routes: [{ ref: barRef, record: barRecord }, { ref: voiceRef, record: voiceRecord },
            { ref: beatRef, record: beatRecord }], notes };
    }
    function target(note, strict = true) {
        if (!targetsByBeat.has(note.beat)) targetsByBeat.set(note.beat, referenceChain(note.beat));
        const chain = targetsByBeat.get(note.beat);
        if (!chain) return undefined;
        const matches = chain.notes.flatMap(ref => {
            const record = byId[4].get(ref.value);
            if (!record) return [];
            const fret = fretTarget(text, record, note, strict);
            return fret ? [{ ref, record, fret }] : [];
        });
        if (matches.length !== 1) return undefined;
        return { master: chain.master, routes: [...chain.routes, matches[0]] };
    }
    function beatTarget(beat) {
        if (!targetsByBeat.has(beat)) targetsByBeat.set(beat, referenceChain(beat));
        return targetsByBeat.get(beat);
    }
    const rhythmContainer = child(root, 'Rhythms');
    const rhythms = rhythmContainer ? availableIds(text, rhythmContainer, 'Rhythm').ids : new Map();
    return { text, collectionNodes, usage, next, target, beatTarget, rhythmContainer, rhythms, trackRoom: gpxTrackRoom(text, root, score),
        techniqueTarget: note => target(note, false), tempos: readTempos(text, root) };
}

function readTempos(text, root) {
    const automations = child(child(root, 'MasterTrack'), 'Automations');
    const fields = [];
    let opensAtStart = false;
    for (const record of automations?.children ?? []) {
        const type = plainText(text, child(record, 'Type'));
        if (type !== 'Tempo') continue;
        const field = child(record, 'Value');
        const value = plainText(text, field);
        const match = /^(\d+(?:\.\d+)?)(?:\s+([1-5]))?$/.exec(value ?? '');
        const bar = plainText(text, child(record, 'Bar'));
        const position = plainText(text, child(record, 'Position')) ?? '0';
        if (!match || !/^\d+$/.test(bar ?? '') || !Number.isFinite(Number(position)) || Number(match[1]) <= 0) return [];
        const start = text.indexOf(match[1], field.open);
        fields.push({ start, end: start + match[1].length, value: Number(match[1]) });
        if (bar === '0' && Number(position) === 0) opensAtStart = true;
    }
    return opensAtStart ? fields : [];
}

function replaceText(text, start, end, patches) {
    let cursor = start;
    let output = '';
    for (const patch of patches.sort((a, b) => a.start - b.start)) {
        if (patch.start < cursor || patch.end > end) throw invalid();
        output += text.slice(cursor, patch.start) + patch.value;
        cursor = patch.end;
    }
    return output + text.slice(cursor, end);
}

export function detachGpxLinks(plan, affected) {
    const roots = new Map();
    for (const [note, edges] of affected) {
        const target = plan.techniqueTarget(note);
        if (!target) throw invalid();
        const { record, fret } = target.routes.at(-1);
        const patches = [];
        const tie = child(record, 'Tie');
        if (tie && (edges.has('tieIn') || edges.has('tieOut'))) {
            const origin = attribute(plan.text, tie, 'origin');
            const destination = attribute(plan.text, tie, 'destination');
            const keepOut = origin?.value === 'true' && !edges.has('tieOut');
            const keepIn = destination?.value === 'true' && !edges.has('tieIn');
            if (!keepIn && !keepOut) patches.push({ start: tie.start, end: tie.end, value: '' });
            else patches.push({ ...(keepIn ? origin : destination), value: 'false' });
            if (edges.has('tieIn') && !fret.explicitFret) patches.push({ ...fret, value: String(note.fret) });
        }
        for (const prop of child(record, 'Properties').children) {
            const name = attribute(plan.text, prop, 'name')?.value;
            if ((name === 'HopoOrigin' && edges.has('hammerOut')) || (name === 'HopoDestination' && edges.has('hammerIn')))
                patches.push({ start: prop.start, end: prop.end, value: '' });
            if (name === 'Slide' && edges.has('slideOut')) {
                const flags = child(prop, 'Flags');
                const value = Number(plainText(plan.text, flags));
                if (!Number.isInteger(value) || !(value & 3)) throw invalid();
                if (value & ~3) patches.push({ start: flags.open, end: flags.close, value: String(value & ~3) });
                else patches.push({ start: prop.start, end: prop.end, value: '' });
            }
        }
        if (patches.length) forkTarget(roots, target).patches.push(...patches);
    }
    return writeForkedTargets(plan, roots, [], sections.map(() => []));
}

export function applyGpxTargets(plan, edits, tempoScale = 1, rhythms = []) {
    const roots = new Map();
    const replacements = tempoScale === 1 ? [] : plan.tempos.map(field => {
        const value = Math.round(field.value * tempoScale * 1e6) / 1e6;
        if (value <= 0 || value > 10000) throw Error('LEGACY_GP_TEMPO');
        return { ...field, value: String(value) };
    });
    const additions = sections.map(() => []);
    for (const { target, fret } of edits) {
        const tree = forkTarget(roots, target);
        tree.patches.push({ ...target.routes.at(-1).fret, value: String(fret) });
    }
    if (rhythms.length) {
        const rhythmContainer = plan.rhythmContainer;
        const ids = availableIds(plan.text, rhythmContainer, 'Rhythm');
        const created = new Map();
        const records = [];
        function rhythmReference(ticks) {
            if (created.has(ticks)) return created.get(ticks);
            const base = [3840, 1920, 960, 480, 240, 120, 60];
            const index = base.findIndex(value => value === ticks || value * 1.5 === ticks);
            if (index < 0) throw structuralError();
            const id = String(ids.allocate());
            const dotted = base[index] === ticks ? '' : '<AugmentationDot count="1"/>';
            records.push(`<Rhythm id="${id}"><NoteValue>${restNames[index]}</NoteValue>${dotted}</Rhythm>`);
            created.set(ticks, id);
            return id;
        }
        for (const { target, beats } of rhythms) {
            const resize = target.choices.get(beats);
            if (!resize) throw Error('LEGACY_GP_RHYTHM');
            const beat = forkTarget(roots, target.chain);
            beat.patches.push({ ...target.rhythm, value: rhythmReference(beats * 960) });
            if (!resize.used && !resize.rests.length) continue;
            const ref = target.chain.routes.at(-1).ref;
            const voice = forkTarget(roots, { master: target.chain.master, routes: target.chain.routes.slice(0, -1) });
            const updated = resize.rests.map(ticks => {
                if (plan.next[3] >= 2 ** 31 - 1) throw structuralError();
                const id = String(plan.next[3]++);
                additions[3].push(`<Beat id="${id}"><Dynamic>MF</Dynamic><Rhythm ref="${rhythmReference(ticks)}"/></Beat>`);
                return id;
            });
            voice.patches.push({ start: ref.end, end: resize.used ? target.following[resize.used - 1].ref.end : ref.end,
                value: updated.length ? ' ' + updated.join(' ') : '' });
        }
        if (records.length) replacements.push(appendRecords(rhythmContainer, records.join('\n')));
    }
    return writeForkedTargets(plan, roots, replacements, additions);
}

export function gpxDurationTarget(plan, beat) {
    if (!beat.notes.length || !plainGpxDuration(beat) || !beat.notes.every(note => note.isStringed)) return null;
    const chain = plan.beatTarget(beat);
    const record = chain?.routes.at(-1).record;
    const rhythm = record && child(record, 'Rhythm');
    const reference = rhythm && attribute(plan.text, rhythm, 'ref');
    if (!reference || !/^\d+$/.test(reference.value)) return null;
    if (!plainGpxRhythm(plan, reference.value)) return null;
    const following = [];
    let display = beat.displayStart + beat.displayDuration;
    let playback = beat.playbackStart + beat.playbackDuration;
    for (const next of beat.voice.beats.slice(beat.index + 1)) {
        if (!next.isRest || next.isEmpty || !plainGpxDuration(next) || next.displayStart !== display || next.playbackStart !== playback) break;
        const route = plan.beatTarget(next)?.routes.at(-1);
        if (!route || route.record.children.some(field => !['Rhythm', 'Dynamic'].includes(field.name))) break;
        const nextRhythm = child(route.record, 'Rhythm');
        if (!nextRhythm || !plainGpxRhythm(plan, attribute(plan.text, nextRhythm, 'ref')?.value)) break;
        following.push({ ...route, ticks: next.displayDuration });
        display += next.displayDuration;
        playback += next.playbackDuration;
    }
    const choices = resizeOptions(beat.displayDuration, following, true);
    return choices.size ? { chain, rhythm: reference, following, choices, values: [...choices.keys()].sort((a, b) => a - b) } : null;
}

function plainGpxRhythm(plan, id) {
    const rhythm = plan.rhythms.get(id);
    return rhythm && rhythm.children.every(field => ['NoteValue', 'AugmentationDot'].includes(field.name));
}

function plainGpxDuration(beat) {
    return beat.tupletNumerator <= 1 && beat.dots <= 1 && beat.displayDuration === beat.playbackDuration &&
        !beat.fermata && !beat.isLegatoOrigin && !beat.isLegatoDestination && !beat.graceType && !beat.voice.bar.staff.isPercussion;
}

export function gpxTechniqueContext(plan, note) {
    return gpxTechniqueState(plan, note, plan.techniqueTarget(note), { child, attribute, plainText })?.context;
}

export function rawGpxTechnique(plan, note) {
    const record = plan.techniqueTarget(note)?.routes.at(-1).record;
    return record ? plan.text.slice(record.open, record.close) : null;
}

export function applyGpxTechnique(plan, note, edit) {
    const reference = plan.techniqueTarget(note);
    const state = gpxTechniqueState(plan, note, reference, { child, attribute, plainText });
    if (!state) throw Error('LEGACY_GP_TECHNIQUE');
    const { origin, target } = gpxTechniquePlan(state, { ...edit, fret: note.fret });
    const roots = new Map();
    if (origin.length) forkTarget(roots, reference).patches.push(...origin);
    if (target.length) forkTarget(roots, state.nextTarget).patches.push(...target);
    return writeForkedTargets(plan, roots, [], sections.map(() => []));
}

export function gpxGracePartners(note) {
    const group = note.beat.graceGroup;
    if (!group?.isComplete) return [];
    const owner = group.beats.at(-1)?.nextBeat;
    if (!owner || owner.graceType || !owner.hasNoteOnString(note.string)) return [];
    return [...group.beats, owner].map(beat => beat.getNoteOnString(note.string)).filter(other => other && other !== note);
}

export function moveGpxFingering(plan, moves) {
    const roots = new Map();
    for (const [note, { string, fret }] of moves) {
        const reference = plan.techniqueTarget(note);
        if (!reference) throw Error('LEGACY_GP_PITCH');
        const field = reference.routes.at(-1).fret;
        const patches = forkTarget(roots, reference).patches;
        patches.push({ ...field.stringField, value: String(string) });
        if (field.explicitFret) patches.push({ start: field.start, end: field.end, value: String(fret) });
    }
    return writeForkedTargets(plan, roots, [], sections.map(() => []));
}

function forkTarget(roots, target) {
    if (!roots.has(target.master)) roots.set(target.master, { record: target.master, children: new Map(), patches: [] });
    let tree = roots.get(target.master);
    for (const route of target.routes) {
        if (!tree.children.has(route.ref.start))
            tree.children.set(route.ref.start, { ...route, children: new Map(), patches: [] });
        tree = tree.children.get(route.ref.start);
    }
    return tree;
}

function writeForkedTargets(plan, roots, replacements, additions) {
    function visit(tree, level, inheritedFork) {
        const willFork = level > 0 && (inheritedFork || plan.usage[level].get(tree.ref.value) > 1);
        const patches = [...tree.patches];
        for (const branch of tree.children.values()) {
            const id = visit(branch, level + 1, willFork);
            if (id !== branch.ref.value) patches.push({ ...branch.ref, value: id });
        }
        if (!willFork) {
            replacements.push(...patches);
            return tree.ref?.value;
        }
        if (plan.next[level] >= 2 ** 31 - 1) throw invalid();
        const id = String(plan.next[level]++);
        patches.push({ ...attribute(plan.text, tree.record, 'id'), value: id });
        additions[level].push(replaceText(plan.text, tree.record.start, tree.record.end, patches));
        return id;
    }
    for (const tree of roots.values()) visit(tree, 0, false);
    for (const [level, records] of additions.entries()) {
        if (!records.length) continue;
        const at = plan.collectionNodes[level].close;
        replacements.push({ start: at, end: at, value: records.join('\n') + '\n' });
    }
    return Buffer.from(replaceText(plan.text, 0, plan.text.length, replacements), 'utf8');
}

function placedNoteId(plan, additions, string, fret, existing) {
    // Reuse an unchanged note. Clone a retuned occurrence so other beats
    // sharing the same GPIF record retain their own pitch and fingering.
    if (existing?.string === string && existing.fret === fret) return existing.route.ref.value;
    const id = plan.next[4]++;
    if (id >= 2 ** 31 - 1) throw structuralError();
    if (existing) {
        const { record, fret: field } = existing.route;
        additions[4].push(replaceText(existing.text, record.start, record.end, [
            { ...attribute(existing.text, record, 'id'), value: String(id) },
            { ...field, value: String(fret) }, { ...field.stringField, value: String(string) },
        ]));
        return String(id);
    }
    additions[4].push(`<Note id="${id}"><Properties><Property name="Fret"><Fret>${fret}</Fret></Property>` +
        `<Property name="String"><String>${string}</String></Property></Properties></Note>`);
    return String(id);
}

export function replaceGpxBeatNote(plan, beat, string, fret, existing) {
    const target = plan.beatTarget(beat);
    const hints = target?.routes.at(-1)?.record;
    if (!hints) throw structuralError();
    const fields = hints.children.filter(node => node.name === 'Notes');
    if (fields.length > 1 || fields[0]?.children.length) throw structuralError();
    const ids = referenceList(plan.text, hints, 'Notes');
    if (ids.length !== target.notes.length || ids.some(ref => ref.value === '-1')) throw structuralError();
    const references = ids.map(ref => ref.value);
    const additions = sections.map(() => []);
    if (fret !== null) {
        references.push(placedNoteId(plan, additions, string, fret, existing));
    } else {
        const note = beat.notes.find(candidate => candidate.string - 1 === string);
        const route = note ? plan.techniqueTarget(note)?.routes.at(-1)?.ref : undefined;
        const index = route ? ids.findIndex(ref => ref.start === route.start) : -1;
        if (index < 0) throw structuralError();
        references.splice(index, 1);
    }
    const roots = new Map();
    const tree = forkTarget(roots, target);
    const field = fields[0];
    const value = references.length ? `<Notes>${references.join(' ')}</Notes>` : '';
    const start = field?.start ?? hints.close;
    const end = field?.end ?? hints.close;
    tree.patches.push({ start, end, value });
    return writeForkedTargets(plan, roots, [], additions);
}

export function splitGpxRestNote(plan, beat, partition, string, fret, existing) {
    const chain = plan.beatTarget(beat);
    const part = chain?.routes.at(-1);
    const oldRhythm = child(part?.record, 'Rhythm');
    if (!part || !plainGpxDuration(beat) || part.record.children.some(field => !['Rhythm', 'Dynamic', 'Notes'].includes(field.name)) ||
            !oldRhythm || !plainGpxRhythm(plan, attribute(plan.text, oldRhythm, 'ref')?.value)) throw structuralError();
    const rhythmIds = availableIds(plan.text, plan.rhythmContainer, 'Rhythm');
    const additions = sections.map(() => []);
    const rhythms = [];
    const dynamic = child(part.record, 'Dynamic');
    const emphasis = dynamic ? plan.text.slice(dynamic.start, dynamic.end) : '';
    const note = placedNoteId(plan, additions, string, fret, existing);
    const events = partition.ticks.map((ticks, index) => {
        const beatId = plan.next[3]++;
        if (beatId >= 2 ** 31 - 1) throw structuralError();
        const rhythm = rhythmIds.allocate();
        const shape = ordinaryRhythm(ticks);
        rhythms.push(`<Rhythm id="${rhythm}"><NoteValue>${restNames[shape.code + 2]}</NoteValue>` +
            `${shape.dotted ? '<AugmentationDot count="1"/>' : ''}</Rhythm>`);
        const notes = index === partition.noteIndex ? `<Notes>${note}</Notes>` : '';
        additions[3].push(`<Beat id="${beatId}">${emphasis}<Rhythm ref="${rhythm}"/>${notes}</Beat>`);
        return beatId;
    });
    const roots = new Map();
    const voice = forkTarget(roots, { master: chain.master, routes: chain.routes.slice(0, 2) });
    voice.patches.push({ ...part.ref, value: events.join(' ') });
    return writeForkedTargets(plan, roots, [appendRecords(plan.rhythmContainer, rhythms.join('\n'))], additions);
}

const structuralError = () => Error('LEGACY_GP_STRUCTURE');
const restNames = ['Whole', 'Half', 'Quarter', 'Eighth', '16th', '32nd', '64th'];

function patchValue(node, value) {
    if (!node || node.open === node.close) throw structuralError();
    return { start: node.open, end: node.close, value: String(value) };
}

function appendRecords(node, value) {
    if (!node || node.open === node.close) throw structuralError();
    return { start: node.close, end: node.close, value: value + '\n' };
}

export function renameGpxTracks(text, names) {
    const root = readTree(text);
    const tracks = child(root, 'Tracks');
    const byId = availableIds(text, tracks, 'Track').ids;
    const order = referenceList(text, child(root, 'MasterTrack'), 'Tracks');
    const edits = [];
    for (const [index, name] of names) {
        const track = byId.get(order[index]?.value);
        if (!track) throw structuralError();
        edits.push(gpxTrackNameEdit(text, track, name));
    }
    return Buffer.from(replaceText(text, 0, text.length, edits), 'utf8');
}

function gpxTrackNameEdit(text, track, name) {
    const fields = track.children.filter(node => node.name === 'Name');
    if (fields.length > 1 || fields[0]?.children.length) throw structuralError();
    const escaped = name.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');
    const field = fields[0];
    if (!field) return appendRecords(track, `<Name>${escaped}</Name>`);
    if (text.slice(field.end - 2, field.end) === '/>') {
        return { start: field.end - 2, end: field.end, value: `>${escaped}</Name>` };
    }
    return patchValue(field, escaped);
}

function gpxTrackRoom(text, root, score) {
    const used = new Set(score.tracks.flatMap(track => [track.playbackInfo.primaryChannel, track.playbackInfo.secondaryChannel]));
    for (const track of child(root, 'Tracks')?.children ?? []) {
        const midi = child(track, 'GeneralMidi') ?? child(track, 'MidiConnection') ?? child(track, 'MIDISettings');
        for (const channel of ['PrimaryChannel', 'SecondaryChannel']) {
            const value = plainText(text, child(midi, channel));
            if (/^\d+$/.test(value ?? '')) used.add(Number(value));
        }
    }
    for (let port = 0; port < 4; port++) {
        const channels = Array.from({ length: 16 }, (_, channel) => port * 16 + channel)
            .filter((channel, index) => index !== 9 && !used.has(channel));
        if (channels.length >= 2) return [port, channels[0], channels[1]];
    }
    return [];
}

export function spliceGpxTrack(text, score, operation) {
    const root = readTree(text);
    const trackRoot = child(root, 'Tracks');
    const trackField = child(child(root, 'MasterTrack'), 'Tracks');
    const trackIds = availableIds(text, trackRoot, 'Track');
    const refs = referenceList(text, child(root, 'MasterTrack'), 'Tracks');
    const masters = child(root, 'MasterBars')?.children;
    if (!masters || masters.length !== score.masterBars.length || refs.length !== score.tracks.length ||
            new Set(refs.map(ref => ref.value)).size !== refs.length || refs.some(ref => !trackIds.ids.has(ref.value))) throw structuralError();
    const staves = score.tracks.reduce((count, track) => count + track.staves.length, 0);
    const patches = [];
    if (operation.action === 'remove') {
        const target = score.tracks[operation.track];
        if (!target || refs.length < 2) throw structuralError();
        const firstStaff = score.tracks.slice(0, operation.track).reduce((count, track) => count + track.staves.length, 0);
        const localTrack = trackIds.ids.get(refs[operation.track].value);
        patches.push({ start: localTrack.start, end: localTrack.end, value: '' });
        patches.push(patchValue(trackField, refs.filter((_, index) => index !== operation.track).map(ref => ref.value).join(' ')));
        for (const master of masters) {
            const bars = referenceList(text, master, 'Bars');
            if (bars.length !== staves) throw structuralError();
            bars.splice(firstStaff, target.staves.length);
            patches.push(patchValue(child(master, 'Bars'), bars.map(ref => ref.value).join(' ')));
        }
    } else {
        const room = gpxTrackRoom(text, root, score);
        if (!room.length || score.tracks.length >= 100) throw structuralError();
        const id = trackIds.allocate();
        patches.push(patchValue(trackField, [...refs.map(ref => ref.value), id].join(' ')));
        if (operation.action === 'duplicate') {
            const source = score.tracks[operation.track];
            const track = trackIds.ids.get(refs[operation.track]?.value);
            if (!source || !track) throw structuralError();
            const firstStaff = score.tracks.slice(0, operation.track).reduce((count, entry) => count + entry.staves.length, 0);
            patches.push(...copyGpxTrack(text, root, track, trackRoot, id, operation.name, room, masters,
                staves, firstStaff, source.staves.length));
            return Buffer.from(replaceText(text, 0, text.length, patches), 'utf8');
        }
        const [port, primary, secondary] = room;
        const name = operation.name.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');
        patches.push(appendRecords(trackRoot, `<Track id="${id}"><Name>${name}</Name><ShortName>Gtr.</ShortName>` +
            `<Color>235 152 125</Color><Instrument ref="a-gtr6"/><PartSounding><NominalKey>C</NominalKey>` +
            `<TranspositionPitch>-12</TranspositionPitch></PartSounding><GeneralMidi table="Instrument"><Program>24</Program>` +
            `<Port>${port}</Port><PrimaryChannel>${primary}</PrimaryChannel><SecondaryChannel>${secondary}</SecondaryChannel>` +
            `</GeneralMidi><PlaybackState>Default</PlaybackState><Properties><Property name="Tuning">` +
            `<Pitches>40 45 50 55 59 64</Pitches></Property></Properties></Track>`));
        const barRoot = child(root, 'Bars');
        const voiceRoot = child(root, 'Voices');
        const beatRoot = child(root, 'Beats');
        const rhythmRoot = child(root, 'Rhythms');
        const barIds = availableIds(text, barRoot, 'Bar');
        const voices = availableIds(text, voiceRoot, 'Voice');
        const beats = availableIds(text, beatRoot, 'Beat');
        const rhythms = availableIds(text, rhythmRoot, 'Rhythm');
        const restBeats = new Map();
        const partBars = [];
        const partVoices = [];
        const partBeats = [];
        const partRhythms = [];
        for (const [index, master] of masters.entries()) {
            const bars = referenceList(text, master, 'Bars');
            if (bars.length !== staves) throw structuralError();
            const rest = measureRests(score.masterBars[index], true).map(code => restNames[code + 2]);
            const key = rest.join('/');
            if (!restBeats.has(key)) {
                restBeats.set(key, rest.map(value => {
                    const beat = beats.allocate();
                    const rhythm = rhythms.allocate();
                    partRhythms.push(`<Rhythm id="${rhythm}"><NoteValue>${value}</NoteValue></Rhythm>`);
                    partBeats.push(`<Beat id="${beat}"><Dynamic>MF</Dynamic><Rhythm ref="${rhythm}"/></Beat>`);
                    return beat;
                }));
            }
            // The GPIF importer clones beat definitions but owns each voice
            // record only once. Reusing a voice would append multiple bars to it.
            const voice = voices.allocate();
            const bar = barIds.allocate();
            partVoices.push(`<Voice id="${voice}"><Beats>${restBeats.get(key).join(' ')}</Beats></Voice>`);
            partBars.push(`<Bar id="${bar}"><Clef>G2</Clef><Voices>${voice} -1 -1 -1</Voices></Bar>`);
            patches.push(patchValue(child(master, 'Bars'), [...bars.map(ref => ref.value), bar].join(' ')));
        }
        for (const [parent, records] of [[barRoot, partBars], [voiceRoot, partVoices], [beatRoot, partBeats], [rhythmRoot, partRhythms]]) {
            patches.push(appendRecords(parent, records.join('\n')));
        }
    }
    return Buffer.from(replaceText(text, 0, text.length, patches), 'utf8');
}

function copyGpxTrack(text, root, track, trackRoot, id, name, room, masters, staves, firstStaff, staffCount) {
    const connection = child(track, 'GeneralMidi') ?? child(track, 'MidiConnection') ?? child(track, 'MIDISettings');
    const primary = child(connection, 'PrimaryChannel');
    const secondary = child(connection, 'SecondaryChannel');
    const oldPrimary = plainText(text, primary);
    const oldSecondary = plainText(text, secondary);
    if (!/^\d+$/.test(oldPrimary ?? '') || !/^\d+$/.test(oldSecondary ?? '')) throw structuralError();
    const [port, newPrimary, newSecondary] = room;
    // Some GP6 percussion tracks use channel ten before the importer inspects
    // the staff settings. Keep that MIDI identity, and the equality of any pair.
    const copiedPrimary = oldPrimary === '9' ? 9 : newPrimary;
    const copiedSecondary = oldSecondary === oldPrimary ? copiedPrimary : oldSecondary === '9' ? 9 : newSecondary;
    const edits = [gpxTrackNameEdit(text, track, name), patchValue(primary, copiedPrimary), patchValue(secondary, copiedSecondary)];
    if (copiedPrimary !== 9 || copiedSecondary !== 9) edits.push(patchValue(child(connection, 'Port'), port));
    const copy = (record, newId, changes) => replaceText(text, record.start, record.end,
        [{ ...attribute(text, record, 'id'), value: String(newId) }, ...changes]);
    const patches = [appendRecords(trackRoot, copy(track, id, edits))];
    const barRoot = child(root, 'Bars');
    const voiceRoot = child(root, 'Voices');
    const bars = availableIds(text, barRoot, 'Bar');
    const voices = availableIds(text, voiceRoot, 'Voice');
    const newBars = [];
    const newVoices = [];
    for (const master of masters) {
        const oldBars = referenceList(text, master, 'Bars');
        if (oldBars.length !== staves) throw structuralError();
        const staffBars = oldBars.slice(firstStaff, firstStaff + staffCount).map(ref => {
            if (ref.value === '-1') return -1;
            const record = bars.ids.get(ref.value);
            if (!record) throw structuralError();
            const oldVoices = referenceList(text, record, 'Voices');
            const voiceIds = oldVoices.map(voice => {
                if (voice.value === '-1') return -1;
                const original = voices.ids.get(voice.value);
                if (!original) throw structuralError();
                const voiceId = voices.allocate();
                newVoices.push(copy(original, voiceId, []));
                return voiceId;
            });
            const barId = bars.allocate();
            newBars.push(copy(record, barId, [patchValue(child(record, 'Voices'), voiceIds.join(' '))]));
            return barId;
        });
        patches.push(patchValue(child(master, 'Bars'), [...oldBars.map(ref => ref.value), ...staffBars].join(' ')));
    }
    if (newBars.length) patches.push(appendRecords(barRoot, newBars.join('\n')));
    if (newVoices.length) patches.push(appendRecords(voiceRoot, newVoices.join('\n')));
    return patches;
}

function availableIds(text, node, name) {
    if (!node) throw structuralError();
    const ids = new Map();
    let next = 0;
    for (const record of node.children) {
        const raw = attribute(text, record, 'id')?.value;
        if (record.name !== name || !/^\d+$/.test(raw ?? '') || ids.has(raw) || Number(raw) >= 2 ** 31 - 1)
            throw structuralError();
        ids.set(raw, record);
        next = Math.max(next, Number(raw) + 1);
    }
    return { ids, allocate: () => {
        if (next >= 2 ** 31 - 1) throw structuralError();
        return next++;
    } };
}

// Timed state (tempo, sound, pedal) lasts until the next event of that
// type. Sync points, by contrast, identify a specific visit in a recording.
function shiftGpifAutomation(text, parent, count, selected, insert, edits) {
    const rows = [];
    const carry = new Map();
    const overrides = new Set();
    for (const entry of child(parent, 'Automations')?.children ?? []) {
        if (entry.name !== 'Automation') continue;
        const type = plainText(text, child(entry, 'Type'));
        const field = child(entry, 'Bar');
        const sync = type === 'SyncPoint';
        const nested = sync ? child(child(entry, 'Value'), 'BarIndex') : undefined;
        if (!field && !nested) continue; // Untimed metadata.
        const raw = plainText(text, nested ?? field);
        const position = child(entry, 'Position');
        const at = Number(plainText(text, position) ?? 0);
        if (!/^\d+$/.test(raw ?? '') || Number(raw) >= count || !Number.isFinite(at)) throw structuralError();
        const index = Number(raw);
        if (index < selected) continue;
        const row = { entry, type, index, at, position, field, nested, sync };
        rows.push(row);
        if (insert || sync || !type) continue;
        if (index === selected && selected + 1 < count && (!carry.has(type) || at >= carry.get(type).at))
            carry.set(type, row);
        if (index === selected + 1 && at === 0) overrides.add(type);
    }
    for (const row of rows) {
        const { entry, type, index, at, position, field, nested, sync } = row;
        if (!insert && index === selected) {
            if (carry.get(type) !== row || overrides.has(type)) {
                edits.push({ start: entry.start, end: entry.end, value: '' });
            } else if (at !== 0) edits.push(patchValue(position, 0));
            continue;
        }
        if (insert && index === 0 && at === 0 && !sync) continue;
        const next = remapMeasure(index, selected, insert);
        if (field) edits.push(patchValue(field, next));
        if (nested) edits.push(patchValue(nested, next));
    }
}

function shiftGpifLayout(text, layout, count, bar, insert, edits) {
    if (!layout || layout.open === layout.close) return;
    const raw = plainText(text, layout);
    // Some GP6 writers emit a partial layout or an opaque extension. Only
    // remap the systems with actual counts. Keep other payloads verbatim.
    if (!/^[1-9]\d*(?:\s+[1-9]\d*)*$/.test(raw ?? '')) return;
    const lengths = raw.split(/\s+/).map(Number);
    if (lengths.reduce((sum, length) => sum + length, 0) > count) return;
    let start = 0;
    const group = lengths.findIndex(length => {
        start += length;
        return start > bar;
    });
    if (group < 0) return;
    lengths[group] += insert ? 1 : -1;
    edits.push(patchValue(layout, lengths.filter(Boolean).join(' ')));
}

function shiftGpifLyrics(text, track, count, remap, edits) {
    for (const line of child(track, 'Lyrics')?.children ?? []) {
        const body = child(line, 'Text');
        if (!body || /^\s*(?:<!\[CDATA\[\s*\]\]>)?\s*$/.test(text.slice(body.open, body.close))) continue;
        const offset = child(line, 'Offset');
        const raw = plainText(text, offset);
        if (!/^\d+$/.test(raw ?? '') || Number(raw) >= count) throw structuralError();
        const mapped = remap(Number(raw));
        if (mapped < 0) throw structuralError();
        if (mapped !== Number(raw)) edits.push(patchValue(offset, mapped));
    }
}

function blankGpifMeasure(text, root, previous, master, expectedStaves, edits) {
    const bars = child(root, 'Bars');
    const voices = child(root, 'Voices');
    const beats = child(root, 'Beats');
    const rhythms = child(root, 'Rhythms');
    const barIds = availableIds(text, bars, 'Bar');
    const voiceIds = availableIds(text, voices, 'Voice');
    const beatIds = availableIds(text, beats, 'Beat');
    const rhythmIds = availableIds(text, rhythms, 'Rhythm');
    const previousRefs = referenceList(text, previous, 'Bars');
    if (previousRefs.length !== expectedStaves) throw structuralError();
    const rests = measureRests(master);
    const restRecords = rests.map(code => ({ beat: beatIds.allocate(), rhythm: rhythmIds.allocate(), name: restNames[code + 2] }));
    const barRecords = previousRefs.map(ref => {
        const source = barIds.ids.get(ref.value);
        const clef = plainText(text, child(source, 'Clef')) ?? 'G2';
        if (!/^(?:G2|F4|C3|C4|Neutral)$/.test(clef)) throw structuralError();
        const id = barIds.allocate();
        const voice = voiceIds.allocate();
        return { id, voice, xml: `<Bar id="${id}"><Clef>${clef}</Clef><Voices>${voice} -1 -1 -1</Voices></Bar>` };
    });
    const inherit = ['Key', 'Time', 'TripletFeel'].flatMap(name => {
        const field = child(previous, name);
        if (!field && name === 'Time') throw structuralError();
        return field ? [text.slice(field.start, field.end)] : [];
    });
    edits.push(
        appendRecords(bars, barRecords.map(record => record.xml).join('\n')),
        appendRecords(voices, barRecords.map(({ voice }) =>
            `<Voice id="${voice}"><Beats>${restRecords.map(record => record.beat).join(' ')}</Beats></Voice>`).join('\n')),
        appendRecords(beats, restRecords.map(record => `<Beat id="${record.beat}"><Dynamic>MF</Dynamic><Rhythm ref="${record.rhythm}"/></Beat>`).join('\n')),
        appendRecords(rhythms, restRecords.map(record => `<Rhythm id="${record.rhythm}"><NoteValue>${record.name}</NoteValue></Rhythm>`).join('\n')),
    );
    return `<MasterBar>${inherit.join('')}<Bars>${barRecords.map(record => record.id).join(' ')}</Bars></MasterBar>\n`;
}

export function spliceGpxMeasure(archive, score, bar, insert) {
    // writeGpxMember verifies every untouched archive member byte for byte.
    validateMeasureOperation(score, bar, insert);
    const source = archive.entries.get('score.gpif').content;
    const text = new TextDecoder('utf-8', { fatal: true, ignoreBOM: true }).decode(source);
    if (!Buffer.from(text, 'utf8').equals(source)) throw structuralError();
    const root = readTree(text);
    const masters = child(root, 'MasterBars')?.children;
    const tracks = child(root, 'Tracks')?.children;
    const count = score.masterBars.length;
    if (masters?.length !== count || tracks?.length !== score.tracks.length) throw structuralError();
    const current = masters[bar];
    const edits = [];
    const remap = index => remapMeasure(index, bar, insert);
    const masterTrack = child(root, 'MasterTrack');
    shiftGpifAutomation(text, masterTrack, count, bar, insert, edits);
    shiftGpifLayout(text, child(child(root, 'Score'), 'ScoreSystemsLayout'), count, bar, insert, edits);
    for (const track of tracks) {
        shiftGpifLayout(text, child(track, 'SystemsLayout'), count, bar, insert, edits);
        shiftGpifAutomation(text, track, count, bar, insert, edits);
        shiftGpifLyrics(text, track, count, remap, edits);
    }
    if (insert) {
        const staves = score.tracks.reduce((total, track) => total + track.staves.length, 0);
        const previous = Math.max(0, bar - 1);
        const value = blankGpifMeasure(text, root, masters[previous], score.masterBars[previous], staves, edits);
        edits.push({ start: current.start, end: current.start, value });
    } else {
        for (const [index, change] of navigationAfterDelete(score, bar)) {
            const owner = masters[index];
            let addition = '';
            for (const [key, tag] of [['section', 'Section'], ['isDoubleBar', 'DoubleBar'], ['alternateEndings', 'AlternateEndings']]) {
                if (!change[key]) continue;
                const node = child(current, tag);
                if (!node) throw structuralError();
                addition += text.slice(node.start, node.end);
            }
            if (change.isRepeatStart || change.repeatCount) {
                const prior = child(owner, 'Repeat');
                const opens = Boolean(change.isRepeatStart || score.masterBars[index].isRepeatStart);
                const passes = change.repeatCount ?? score.masterBars[index].repeatCount;
                const value = `<Repeat start="${opens}" end="${passes > 0}" count="${passes}"/>`;
                if (prior) edits.push({ start: prior.start, end: prior.end, value });
                else addition += value;
            }
            if ('directions' in change) {
                const previous = child(owner, 'Directions');
                const fresh = [...change.directions ?? []].filter(type => !score.masterBars[index].directions?.has(type));
                const value = fresh.map(type => {
                    const name = model.Direction[type];
                    const tag = name.startsWith('Target') ? 'Target' : 'Jump';
                    return `<${tag}>${name.slice(tag.length).replace('DalSegno', 'DaSegno')}</${tag}>`;
                }).join('');
                for (const item of previous?.children ?? []) {
                    const name = plainText(text, item);
                    if (!name) continue;
                    const type = model.Direction[item.name + name.replace(/^DaSegno/, 'DalSegno')];
                    if (typeof type === 'number' && !change.directions?.has(type))
                        edits.push({ start: item.start, end: item.end, value: '' });
                }
                if (value && previous && previous.open !== previous.end) edits.push({ start: previous.close, end: previous.close, value });
                else if (value) {
                    if (previous) edits.push({ start: previous.start, end: previous.end, value: '' });
                    addition += '<Directions>' + value + '</Directions>';
                }
            }
            if (addition) edits.push(appendRecords(owner, addition));
        }
        // IDs in the original tables can technically be shared, even for bars.
        // Keep their records in place and remove only this occurrence.
        edits.push({ start: current.start, end: current.end, value: '' });
    }
    return Buffer.from(replaceText(text, 0, text.length, edits), 'utf8');
}
