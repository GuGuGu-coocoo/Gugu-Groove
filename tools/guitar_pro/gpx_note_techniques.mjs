/** Native GP6 GPIF note changes; retain XML for every unedited property and occurrence. */

const slideMarks = [['slide_in_from_below', 16], ['slide_in_from_above', 32], ['slide_out_up', 8], ['slide_out_down', 4]];
const bendFields = ['BendOriginOffset', 'BendOriginValue', 'BendMiddleOffset1', 'BendMiddleOffset2',
    'BendMiddleValue', 'BendDestinationOffset', 'BendDestinationValue'];
const bendNames = ['bend', 'prebend', 'bend_release', 'prebend_release']
    .flatMap(prefix => ['half', 'full'].map(suffix => `${prefix}_${suffix}`));
const harmonicFrets = [5, 7, 12];
const harmonicTypes = ['Natural', 'Artificial', 'Pinch', 'Tap', 'Semi', 'Feedback'];
const invalid = () => Error('LEGACY_GP_TECHNIQUE');

const span = (node, value = '') => ({ start: node.start, end: node.end, value });
const insert = (node, value) => ({ start: node.close, end: node.close, value });
const property = (name, content) => `<Property name="${name}">${content}</Property>`;

function bendForMark(mark) {
    const amount = mark.endsWith('_half') ? 50 : 100;
    const first = mark.startsWith('prebend_') ? amount : 0;
    const last = mark.includes('_release_') ? 0 : amount;
    const middle = first === 0 && last === 0 ? amount : (first + last) * 0.5;
    return Object.fromEntries(bendFields.map((field, index) => [field, [0, first, 50, 50, middle, 100, last][index]]));
}

function validCurve(curve) {
    if (!curve || Array.isArray(curve) || Object.keys(curve).length !== bendFields.length ||
            bendFields.some(key => !Number.isFinite(curve[key]) || (key.endsWith('Value') ? Math.abs(curve[key]) > 1200 :
                curve[key] < 0 || curve[key] > 100))) return false;
    const offsets = bendFields.filter(key => key.includes('Offset')).map(key => curve[key]);
    return offsets.every((offset, i) => i === 0 || offset >= offsets[i - 1]);
}

function validHarmonic(value) {
    return value && Object.keys(value).length === 2 && harmonicTypes.includes(value.HarmonicType) &&
        Number.isFinite(value.HarmonicFret) && value.HarmonicFret > 0 && value.HarmonicFret <= 36;
}

export function gpxTechniqueState(plan, note, target, helpers) {
    if (!target || note.isDead || note.beat.graceType) return undefined;
    const { child, attribute, plainText } = helpers;
    const { text } = plan;
    const record = target.routes.at(-1).record;
    const properties = child(record, 'Properties');
    if (!properties || properties.close === properties.open) return undefined;
    const fields = new Map();
    for (const field of properties.children) {
        if (field.name !== 'Property') continue;
        const name = attribute(text, field, 'name')?.value;
        if (fields.has(name)) return undefined;
        fields.set(name, field);
    }
    const read = (key, tag) => plainText(text, child(fields.get(key), tag));
    const letRing = child(record, 'LetRing');
    const vibrato = child(record, 'Vibrato');
    const rawSlide = read('Slide', 'Flags');
    const slides = rawSlide === undefined ? 0 : Number(rawSlide);
    if (!Number.isInteger(slides) || slides < 0 || slides > 255 || (rawSlide === undefined && fields.has('Slide'))) return undefined;
    const rawHarmonic = read('HarmonicType', 'HType')?.toLowerCase();
    const harmonicType = harmonicTypes.find(value => value.toLowerCase() === rawHarmonic);
    const harmonicFret = Number(read('HarmonicFret', 'HFret'));
    const harmonicSpec = { HarmonicType: harmonicType, HarmonicFret: harmonicFret };
    const harmonicFound = fields.has('HarmonicType') || fields.has('HarmonicFret');
    const harmonic = validHarmonic(harmonicSpec) ? harmonicSpec : {};
    const marks = [letRing ? 'let_ring' : '', fields.has('PalmMuted') ? 'palm_mute' : '',
        plainText(text, vibrato) === 'Slight' ? 'vibrato' : ''].filter(Boolean);
    const unavailable = [];
    if (vibrato && !marks.includes('vibrato')) unavailable.push('vibrato');
    for (const [mark, bit] of slideMarks) if (slides & bit) marks.push(mark);
    if (slides & 3) unavailable.push('slide_out_up', 'slide_out_down');
    if (note.fret === 0) unavailable.push('slide_in_from_below', 'slide_out_down');
    if (harmonicType === 'Natural' && harmonicFret === note.fret && harmonicFrets.includes(note.fret)) marks.push('natural_harmonic');
    else if ((harmonicFound && rawHarmonic !== 'noharmonic') || !harmonicFrets.includes(note.fret)) unavailable.push('natural_harmonic');
    const bend = Object.fromEntries(bendFields.filter(key => fields.has(key)).map(key => [key, Number(read(key, 'Float'))]));
    const bendFound = fields.has('Bended') || Object.keys(bend).length > 0;
    if (bendFound && (!fields.has('Bended') || !validCurve(bend))) unavailable.push(...bendNames);
    const preset = bendNames.find(mark => bendFields.every(key => bend[key] === bendForMark(mark)[key]));
    if (preset) marks.push(preset);
    const next = note.beat.nextBeat?.notes.find(candidate => candidate.string === note.string);
    const nextTarget = next && plan.techniqueTarget(next);
    const nextRecord = nextTarget?.routes.at(-1).record;
    const nextProperties = child(nextRecord, 'Properties');
    const nextHopo = nextProperties?.children.filter(field => attribute(text, field, 'name')?.value === 'HopoDestination') ?? [];
    const connection = { active: '', options: [] };
    const hammer = fields.has('HopoOrigin');
    if (nextRecord && nextProperties?.open !== nextProperties?.close && next.fret !== note.fret && !next.isDead && !next.isTieDestination &&
            !note.tieDestination && !next.beat.graceType && next.beat.voice.index === note.beat.voice.index &&
            next.beat.voice.bar.staff === note.beat.voice.bar.staff && nextHopo.length <= 1 && !(slides & 12) &&
            (slides & 3) !== 3 && !((slides & 3) && hammer) && (nextHopo.length === 0 || hammer)) {
        const hopo = next.fret > note.fret ? 'hammer_on' : 'pull_off';
        connection.options = [hopo, 'shift_slide', 'legato_slide'];
        connection.active = hammer ? hopo : slides & 1 ? 'shift_slide' : slides & 2 ? 'legato_slide' : '';
    }
    return { fields, record, properties, letRing, vibrato, slides, next, nextTarget, nextProperties, nextHopo, bendFound,
        context: { marks: marks.sort(), unavailable, connection, editable: true, bends: validCurve(bend) ? bend : {},
            harmonic, harmonic_editable: !harmonicFound || rawHarmonic === 'noharmonic' || validHarmonic(harmonicSpec),
            curve_editable: !bendFound || validCurve(bend), custom_bend: !preset && validCurve(bend) } };
}

export function gpxTechniquePlan(state, edit) {
    const { context, fields, record, properties, nextProperties, nextHopo } = state;
    const origin = [];
    const target = [];
    const replaceProperty = (name, content) => {
        const original = fields.get(name);
        if (original) origin.push(span(original));
        if (content) origin.push(insert(properties, property(name, content)));
    };
    const writeBend = curve => {
        replaceProperty('Bended', curve ? '<Enable/>' : '');
        for (const key of bendFields) replaceProperty(key, curve ? `<Float>${curve[key]}</Float>` : '');
    };
    const writeSlide = flags => replaceProperty('Slide', flags ? `<Flags>${flags}</Flags>` : '');
    const writeTag = (prior, content) => {
        if (prior) origin.push(span(prior));
        if (content) origin.push(insert(record, content));
    };
    if (edit.action === 'curve') {
        if (!context.curve_editable || !edit.bends || (Object.keys(edit.bends).length && !validCurve(edit.bends))) throw invalid();
        writeBend(validCurve(edit.bends) ? edit.bends : null);
    } else if (edit.action === 'harmonic') {
        const specification = edit.harmonic;
        if (!context.harmonic_editable || !specification || (Object.keys(specification).length && !validHarmonic(specification))) throw invalid();
        replaceProperty('HarmonicType', specification.HarmonicType ? `<HType>${specification.HarmonicType}</HType>` : '');
        replaceProperty('HarmonicFret', specification.HarmonicType ? `<HFret>${specification.HarmonicFret}</HFret>` : '');
    } else if (edit.action === 'connection') {
        if (!context.connection.options.includes(edit.mark) && !(edit.mark === '' && context.connection.active)) throw invalid();
        const hammer = ['hammer_on', 'pull_off'].includes(edit.mark);
        replaceProperty('HopoOrigin', hammer ? '<Enable/>' : '');
        const linkFlag = edit.mark === 'shift_slide' ? 1 : edit.mark === 'legato_slide' ? 2 : 0;
        writeSlide((state.slides & ~3) | linkFlag);
        if (nextHopo[0]) target.push(span(nextHopo[0]));
        if (hammer) target.push(insert(nextProperties, property('HopoDestination', '<Enable/>')));
    } else if (edit.action === 'marks') {
        if (!Array.isArray(edit.marks)) throw invalid();
        const after = new Set(edit.marks);
        const before = new Set(context.marks);
        const represented = ['let_ring', 'palm_mute', 'vibrato', 'natural_harmonic', ...bendNames, ...slideMarks.map(([name]) => name)];
        const hasAny = values => values.filter(mark => after.has(mark)).length > 1;
        if (after.size !== edit.marks.length || [...after].some(name => !represented.includes(name) ||
            (!before.has(name) && context.unavailable.includes(name))) || hasAny(bendNames) || hasAny(['let_ring', 'palm_mute']) ||
            hasAny(['slide_in_from_below', 'slide_in_from_above']) || hasAny(['slide_out_up', 'slide_out_down'])) throw invalid();
        const changed = name => before.has(name) !== after.has(name);
        if (changed('let_ring')) writeTag(state.letRing, after.has('let_ring') ? '<LetRing/>' : '');
        if (changed('vibrato')) writeTag(state.vibrato, after.has('vibrato') ? '<Vibrato>Slight</Vibrato>' : '');
        if (changed('palm_mute')) replaceProperty('PalmMuted', after.has('palm_mute') ? '<Enable/>' : '');
        if (changed('natural_harmonic')) {
            const fret = edit.fret;
            replaceProperty('HarmonicType', after.has('natural_harmonic') ? '<HType>Natural</HType>' : '');
            replaceProperty('HarmonicFret', after.has('natural_harmonic') ? `<HFret>${fret}</HFret>` : '');
        }
        const slides = slideMarks.reduce((flags, [name, bit]) => changed(name) ? (flags & ~bit) | (after.has(name) ? bit : 0) : flags,
            state.slides);
        if (slides !== state.slides) writeSlide(slides);
        const beforeBend = bendNames.find(mark => before.has(mark));
        const afterBend = bendNames.find(mark => after.has(mark));
        if (beforeBend !== afterBend) writeBend(afterBend ? bendForMark(afterBend) : null);
    } else throw invalid();
    return { origin, target };
}
