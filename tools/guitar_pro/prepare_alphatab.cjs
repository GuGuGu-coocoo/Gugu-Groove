/** Targeted corrections for pinned alphaTab 1.8.4 score parsing and playback.
 * alphaTab is MPL-2.0; its LICENSE and source copyright headers remain intact.
 * Run before importing alphaTab (Godot uses Node's --require preload).
 * Keep repeat traversal and MIDI generation in the upstream implementation.
 */
const fs = require('node:fs');
const path = require('node:path');

const core = path.join(__dirname, 'node_modules/@coderline/alphatab/dist/alphaTab.core.mjs');
const marker = '// Gugu Groove: choose the final ending on the D.C./D.S. return pass.';
const original = fs.readFileSync(core, 'utf8');
let patched = original;
if (!patched.includes(marker)) {
    const before = '\t\t} else this.shouldPlay = true;\n\t\tif (this.shouldPlay) this.currentTick += masterBar.calculateDuration();';
    const after = `\t\t} else {
\t\t\t${marker}
\t\t\tconst group = masterBar.repeatGroup;
\t\t\tif (masterBar === group.opening) this._previousAlternateEndings = 0;
\t\t\tconst endings = masterBar.alternateEndings || this._previousAlternateEndings;
\t\t\tconst finalPass = Math.max(1, ...group.closings.map(bar => bar.repeatCount));
\t\t\tthis.shouldPlay = !group.isClosed || endings === 0 || (endings & (1 << (finalPass - 1))) !== 0;
\t\t\tthis._previousAlternateEndings = masterBar.isRepeatEnd ? 0 : endings;
\t\t}
\t\tif (this.shouldPlay) this.currentTick += masterBar.calculateDuration();`;
    const moveBefore = '\t\tif (this._moveNextWithDirections()) return;';
    const moveAfter = '\t\tif (this.shouldPlay && this._moveNextWithDirections()) return;';
    if (patched.split(before).length !== 2 || patched.split(moveBefore).length !== 2)
        throw Error('ALPHATAB_PLAYBACK_PATCH_MISMATCH: expected the pinned alphaTab 1.8.4 controller');
    patched = patched.replace(before, after).replace(moveBefore, moveAfter);
}
const tieMarker = '// Gugu Groove: keep tied releases on the source timeline.';
if (!patched.includes(tieMarker)) {
    const before = `\t\t\tif (endNote) if (!note.isTieDestination) {
\t\t\t\tconst startTick = note.beat.absolutePlaybackStart;
\t\t\t\tconst tieDestinationDuration = this._getNoteDuration(endNote, endNote.beat.playbackDuration, tempoOnBeatStart);
\t\t\t\tdurationWithEffects.untilTieOrSlideEnd = endNote.beat.absolutePlaybackStart + tieDestinationDuration.untilTieOrSlideEnd - startTick;
\t\t\t} else durationWithEffects.untilTieOrSlideEnd = beatPlayDuration + this._getNoteDuration(endNote, endNote.beat.playbackDuration, tempoOnBeatStart).untilTieOrSlideEnd;`;
    // The first link already uses absolute positions. Apply that same rule to
    // later links so gaps in a tied chain cannot end playback before its target.
    const after = before.replace('if (endNote) if (!note.isTieDestination)', `${tieMarker}\n\t\t\tif (endNote)`)
        .replace(' else durationWithEffects.untilTieOrSlideEnd = beatPlayDuration + this._getNoteDuration(endNote, endNote.beat.playbackDuration, tempoOnBeatStart).untilTieOrSlideEnd;', '');
    if (patched.split(before).length !== 2)
        throw Error('ALPHATAB_PLAYBACK_PATCH_MISMATCH: expected the pinned alphaTab 1.8.4 tie duration');
    patched = patched.replace(before, after);
}
const bendMarker = '// Gugu Groove: honor authored GPIF bend anchors.';
if (!patched.includes(bendMarker)) {
    const before = `\t\tif (isBended) {
\t\t\tif (!bendOrigin) bendOrigin = new BendPoint(0, 0);`;
    const after = `\t\tif (isBended) {
\t\t\t${bendMarker}
\t\t\tconst names = ["BendOriginOffset", "BendMiddleOffset1", "BendMiddleOffset2", "BendDestinationOffset",
\t\t\t\t"BendOriginValue", "BendMiddleValue", "BendDestinationValue"];
\t\t\tconst fields = new Map();
\t\t\tfor (const property of node.childElements()) {
\t\t\t\tconst name = property.getAttribute("name");
\t\t\t\tif (property.localName !== "Property" || !names.includes(name)) continue;
\t\t\t\tconst text = property.findChildElement("Float")?.innerText?.trim();
\t\t\t\tfields.set(name, fields.has(name) || !text ? NaN : Number(text));
\t\t\t}
\t\t\tconst [start, middle1, middle2, end, from, peak, to] = names.map(name => fields.get(name));
\t\t\tconst valid = [start, middle1, middle2, end].every(Number.isFinite)
\t\t\t\t&& [from, peak, to].every(value => Number.isFinite(value) && Math.abs(value) <= 1200)
\t\t\t\t&& 0 <= start && start <= middle1 && middle1 <= middle2 && middle2 <= end && end <= 100;
\t\t\tconst defaultOffsets = start === 0 && middle1 === 50 && middle2 === 50 && end === 100;
\t\t\tconst defaultPitchShape = peak === (from + to) / 2 || (from === to && peak >= from);
\t\t\tconst fractional = [from, peak, to].some(value => value % 25 !== 0);
\t\t\tif (valid && (!defaultOffsets || !defaultPitchShape || fractional)) {
\t\t\t\tconst anchors = new Map([[start, from], [middle1, peak], [middle2, peak], [end, to]]);
\t\t\t\tif (anchors.size > 1) {
\t\t\t\t\tnote.guguAuthoredBend = true;
\t\t\t\t\tfor (const [offset, value] of anchors)
\t\t\t\t\t\tnote.addBendPoint(new BendPoint(this._toBendOffset(offset), value * GpifParser._bendPointValueFactor));
\t\t\t\t}
\t\t\t}
\t\t}
\t\tif (isBended && !note.guguAuthoredBend) {
\t\t\tif (!bendOrigin) bendOrigin = new BendPoint(0, 0);`;
    const classify = '\t\tif (hasBend && this.bendType === BendType.Custom) {';
    const preserve = '\t\tif (hasBend && this.bendType === BendType.Custom && !this.guguAuthoredBend) {';
    if (patched.split(before).length !== 2 || patched.split(classify).length !== 2)
        throw Error('ALPHATAB_PLAYBACK_PATCH_MISMATCH: expected the pinned alphaTab 1.8.4 GPIF bend parser');
    patched = patched.replace(before, after).replace(classify, preserve);
}
const authoredBendClone = '\t\tif (original.guguAuthoredBend) clone.guguAuthoredBend = true;';
if (!patched.includes(authoredBendClone)) {
    const anchor = '\t\tclone.bendStyle = original.bendStyle;';
    if (patched.split(anchor).length !== 2)
        throw Error('ALPHATAB_PLAYBACK_PATCH_MISMATCH: expected the pinned alphaTab 1.8.4 note cloning path');
    patched = patched.replace(anchor, `${anchor}\n${authoredBendClone}`);
}
const legacyBendMarker = '// Gugu Groove: preserve explicit legacy bend positions and fractional pitches.';
if (!patched.includes(legacyBendMarker)) {
    const before = `\t\t\tpoint.value = IOHelper.readInt32LE(this.data) / Gp3To5Importer._bendStep | 0;
\t\t\tGpBinaryHelpers.gpReadBool(this.data);
\t\t\tnote.addBendPoint(point);`;
    const after = `\t\t\t${legacyBendMarker}
\t\t\tpoint.value = IOHelper.readInt32LE(this.data) / Gp3To5Importer._bendStep;
\t\t\tconst pointVibrato = GpBinaryHelpers.gpReadBool(this.data);
\t\t\tconst unusualPosition = point.offset !== 0 && point.offset !== 30 && point.offset !== 60;
\t\t\tif (pointCount > 3 || !Number.isInteger(point.value) || unusualPosition || pointVibrato) note.guguAuthoredBend = true;
\t\t\tnote.addBendPoint(point);`;
    if (patched.split(before).length !== 2)
        throw Error('ALPHATAB_PLAYBACK_PATCH_MISMATCH: expected the pinned alphaTab 1.8.4 binary note bend');
    patched = patched.replace(before, after);
}
// Accept a pre-parsed MusicXML document without bypassing the importer’s
// score consolidation, finish and repeat handling (private in 1.8.4).
if (!patched.includes('readScoreFromDom(dom)')) {
    const before = '\t\tthis._score = new Score();\n\t\tthis._score.stylesheet.hideDynamics = true;\n\t\tthis._parseDom(dom);';
    if (patched.split(before).length !== 2)
        throw Error('ALPHATAB_MUSICXML_PATCH_MISMATCH: expected the pinned alphaTab 1.8.4 reader');
    patched = patched.replace(before, '\t\treturn this.readScoreFromDom(dom);\n\t}\n\treadScoreFromDom(dom) {\n' + before);
}
if (patched !== original) {
    // Import workers can start independently; publish the complete module in one rename.
    const temporary = `${core}.${process.pid}.tmp`;
    fs.writeFileSync(temporary, patched);
    fs.renameSync(temporary, core);
}
