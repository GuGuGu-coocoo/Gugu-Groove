/** GP6 score and per-part display records, with original flags and tail data. */
const invalid = () => Error('LEGACY_GP_STRUCTURE');

function int32(value) {
    const result = Buffer.alloc(4);
    result.writeInt32BE(value);
    return result;
}

export function editGpxTrackViews(archive, trackCount, remove, copy = -1) {
    const parts = archive.entries.get('PartConfiguration')?.content;
    const layout = archive.entries.get('LayoutConfiguration')?.content;
    if (!parts && !layout) return new Map();
    if (!parts || !layout || parts.length < 9 || layout.length < 6 || parts.readInt32BE() !== trackCount + 1) throw invalid();
    let partOffset = 4;
    let layoutOffset = 6;
    const views = [];
    for (let index = 0; index <= trackCount; index++) {
        const width = index === 0 ? trackCount : 1;
        if (partOffset + 5 + width > parts.length || parts.readInt32BE(partOffset + 1) !== width ||
                layoutOffset + width > layout.length) throw invalid();
        views.push({ multiRest: parts[partOffset], flags: [...parts.subarray(partOffset + 5, partOffset + 5 + width)],
            visibility: [...layout.subarray(layoutOffset, layoutOffset + width)] });
        partOffset += 5 + width;
        layoutOffset += width;
    }
    const fullScore = views[0];
    if (remove >= 0) {
        fullScore.flags.splice(remove, 1);
        fullScore.visibility.splice(remove, 1);
        views.splice(remove + 1, 1);
    } else {
        fullScore.flags.push(copy < 0 ? 3 : fullScore.flags[copy]);
        fullScore.visibility.push(copy < 0 ? 255 : fullScore.visibility[copy]);
        views.push(copy < 0 ? { multiRest: 0, flags: [3], visibility: [255] } : views[copy + 1]);
    }
    return new Map([
        ['PartConfiguration', Buffer.concat([int32(views.length), ...views.map(view =>
            Buffer.concat([Buffer.from([view.multiRest]), int32(view.flags.length), Buffer.from(view.flags)])), parts.subarray(partOffset)])],
        ['LayoutConfiguration', Buffer.concat([layout.subarray(0, 6), ...views.map(view => Buffer.from(view.visibility)), layout.subarray(layoutOffset)])],
    ]);
}
