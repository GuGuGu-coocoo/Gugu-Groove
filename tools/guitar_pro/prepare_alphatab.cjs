/** Targeted correction for the pinned alphaTab 1.8.4 playback controller.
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
if (patched !== original) {
    // Import workers can start independently; publish the complete module in one rename.
    const temporary = `${core}.${process.pid}.tmp`;
    fs.writeFileSync(temporary, patched);
    fs.renameSync(temporary, core);
}
