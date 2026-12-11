/** Bounded GP6 filesystem editing. Unrelated sectors and entries remain byte-exact. */
const sectorBytes = 4096;
const maxArchiveBytes = 16 * 1024 * 1024;
const maxExpandedBytes = 64 * 1024 * 1024;
const maxEntries = 256;
const sizeField = 140;
const firstBlockField = 148;
const capacity = () => Error('LEGACY_GPX_CAPACITY');
const corrupt = () => Error('LEGACY_GP_UNSUPPORTED');

class BitReader {
    constructor(bytes) {
        this.bytes = bytes;
        this.position = 0;
    }
    read(count, leastFirst = false) {
        if (this.position + count > this.bytes.length * 8) throw corrupt();
        let value = 0;
        for (let i = 0; i < count; i++, this.position++) {
            const bit = (this.bytes[this.position >> 3] >> (7 - (this.position & 7))) & 1;
            value |= bit << (leastFirst ? i : count - i - 1);
        }
        return value;
    }
}

function expand(input) {
    const kind = input.subarray(0, 4).toString('ascii');
    if (kind === 'BCFS') return input;
    if (kind !== 'BCFZ' || input.length < 8) throw corrupt();
    const size = input.readUInt32LE(4);
    if (size < 4 || size > maxExpandedBytes) throw corrupt();
    const output = Buffer.allocUnsafe(size);
    const bits = new BitReader(input.subarray(8));
    let pos = 0;
    while (pos < size) {
        if (bits.read(1)) {
            const width = bits.read(4);
            const distance = bits.read(width, true);
            const count = Math.min(distance, bits.read(width, true));
            if (!distance || distance > pos || !count || count > size - pos) throw corrupt();
            output.copy(output, pos, pos - distance, pos - distance + count);
            pos += count;
        } else {
            const count = bits.read(2, true);
            if (!count || count > size - pos) throw corrupt();
            for (let i = 0; i < count; i++) output[pos++] = bits.read(8);
        }
    }
    return output;
}

function compress(raw) {
    // Back-references to recent identical runs keep resource-heavy or mostly
    // empty sectors compact. Literal packets remain valid for any source.
    const target = Buffer.alloc(8 + Math.ceil(raw.length * 11 / 8));
    target.write('BCFZ', 0, 'ascii');
    target.writeUInt32LE(raw.length, 4);
    let cursor = 64;
    function write(value, width, leastFirst = false) {
        for (let i = 0; i < width; i++, cursor++) {
            target[cursor >> 3] |= ((value >> (leastFirst ? i : width - i - 1)) & 1) << (7 - (cursor & 7));
        }
    }
    const positions = new Int32Array(65536).fill(-1);
    function key(at) {
        return ((raw[at] * 251 + raw[at + 1]) * 251 + raw[at + 2]) & 65535;
    }
    let pos = 0;
    while (pos < raw.length) {
        let distance = 0;
        let count = 0;
        if (pos + 2 < raw.length) {
            const last = positions[key(pos)];
            distance = pos - last;
            if (last >= 0 && distance >= 3 && distance <= 32767) {
                const limit = Math.min(distance, raw.length - pos);
                while (count < limit && raw[pos + count] === raw[last + count]) count++;
            }
        }
        const width = count >= 3 ? 32 - Math.clz32(distance) : 0;
        if (width && 5 + 2 * width < 9 * count) {
            write(1, 1);
            write(width, 4);
            write(distance, width, true);
            write(count, width, true);
        } else {
            count = Math.min(3, raw.length - pos);
            write(0, 1);
            write(count, 2, true);
            for (let i = 0; i < count; i++) write(raw[pos + i], 8);
        }
        for (let i = 0; i < count && pos + i + 2 < raw.length; i++) {
            const slot = key(pos + i);
            if (positions[slot] < 0 || pos + i - positions[slot] >= 3) positions[slot] = pos + i;
        }
        pos += count;
    }
    return target.subarray(0, Math.ceil(cursor / 8));
}

function sectorOffset(sector) {
    return 4 + sector * sectorBytes;
}

function fileBlocks(raw, sector, sectorCount) {
    const offset = sectorOffset(sector);
    const blocks = [];
    let last = sector;
    for (let at = offset + firstBlockField; at + 4 <= offset + sectorBytes; at += 4) {
        const block = raw.readUInt32LE(at);
        if (!block) return blocks;
        // The original reader resumes scanning after the last payload sector.
        if (block <= last || block >= sectorCount) throw corrupt();
        blocks.push(block);
        last = block;
    }
    throw corrupt();
}

export function openGpx(input) {
    const compressed = input.subarray(0, 4).toString('ascii') === 'BCFZ';
    if (input.length > maxArchiveBytes) throw Error('LEGACY_GP_SIZE');
    const raw = expand(input);
    if (raw.subarray(0, 4).toString('ascii') !== 'BCFS' || raw.length < sectorOffset(2) ||
            (raw.length - 4) % sectorBytes) throw corrupt();
    const sectorCount = (raw.length - 4) / sectorBytes;
    const entries = new Map();
    for (let sector = 1; sector < sectorCount; sector++) {
        const offset = sectorOffset(sector);
        if (raw.readUInt32LE(offset) !== 2) continue;
        if (entries.size >= maxEntries) throw corrupt();
        const nameBytes = raw.subarray(offset + 4, offset + 131);
        const end = nameBytes.indexOf(0);
        const name = nameBytes.subarray(0, end < 0 ? undefined : end).toString('latin1');
        if (!name || entries.has(name) || /[\x00-\x1f]/.test(name)) throw corrupt();
        const sizeOffset = offset + sizeField;
        const length = raw.readUInt32LE(sizeOffset);
        const blocks = fileBlocks(raw, sector, sectorCount);
        if (length > blocks.length * sectorBytes) throw corrupt();
        const content = Buffer.concat(blocks.map(block =>
            raw.subarray(sectorOffset(block), sectorOffset(block + 1)))).subarray(0, length);
        entries.set(name, { content, sizeOffset, blocks, directory: sector });
        sector = blocks.at(-1) ?? sector;
    }
    if (!entries.get('score.gpif')?.content.length) throw corrupt();
    return { input, raw, compressed, entries };
}

function allocationBit(sector) {
    // Sector zero is the bitmap. Each following sector has one free (1) bit.
    const index = sector - 1;
    return [sectorOffset(0) + Math.floor(index / 8), 1 << (index % 8)];
}

function isFree(raw, sector) {
    const [at, mask] = allocationBit(sector);
    return Boolean(raw[at] & mask);
}

function setFree(raw, sector, free) {
    const [at, mask] = allocationBit(sector);
    if (free) raw[at] |= mask;
    else raw[at] &= ~mask;
}

function flatDirectory(archive) {
    // Verify the directory format before moving any extents. The normal loader
    // can read other layouts in place without interpreting this allocation map.
    const { raw, entries } = archive;
    const root = sectorOffset(1);
    const sectorCount = (raw.length - 4) / sectorBytes;
    if (raw.readUInt32LE(root) !== 1 || raw.toString('ascii', root + 4, root + 6) !== '/\0' ||
            raw.readUInt32LE(root + 136) !== 1 ||
            raw.readUInt32LE(root + sizeField) !== entries.size * 4) throw capacity();
    const rootBlocks = fileBlocks(raw, 1, sectorCount);
    // The bounded member list fits in one sector.
    if (rootBlocks.length !== 1) throw capacity();
    const used = new Set();
    function reserve(sector) {
        if (used.has(sector) || isFree(raw, sector)) throw capacity();
        used.add(sector);
    }
    reserve(1);
    const rootBlock = rootBlocks[0];
    reserve(rootBlock);
    for (const entry of entries.values()) {
        if (raw.readUInt32LE(sectorOffset(entry.directory) + 136) !== 1) throw capacity();
        reserve(entry.directory);
        for (const block of entry.blocks) reserve(block);
    }
    const slots = new Map();
    for (let i = 0; i < entries.size; i++) {
        const offset = sectorOffset(rootBlock) + i * 4;
        const directory = raw.readUInt32LE(offset);
        if (slots.has(directory)) throw capacity();
        slots.set(directory, offset);
    }
    for (const entry of entries.values()) if (!slots.has(entry.directory)) throw capacity();
    return slots;
}

function growMember(archive, current, required) {
    const slots = flatDirectory(archive);
    const sectorCount = (archive.raw.length - 4) / sectorBytes;
    const atTail = current.blocks.at(-1) === sectorCount - 1;
    const directory = atTail ? current.directory : sectorCount;
    const appended = atTail ? required - current.blocks.length : 1 + required;
    const end = sectorCount + appended;
    const rawSize = sectorOffset(end);
    if (rawSize > (archive.compressed ? maxExpandedBytes : maxArchiveBytes)) throw Error('LEGACY_GP_SIZE');

    const pointerStart = sectorOffset(current.directory) + firstBlockField;
    const firstNewPointer = pointerStart + 4 * current.blocks.length;
    const newPointerEnd = pointerStart + 4 * (required + 1);
    if (newPointerEnd > sectorOffset(current.directory + 1) ||
            archive.raw.subarray(firstNewPointer, newPointerEnd).some(value => value !== 0)) throw capacity();
    for (let sector = sectorCount; sector < end; sector++) {
        if (!isFree(archive.raw, sector)) throw capacity();
    }
    if (!atTail && current.blocks.some(block => archive.raw.readUInt32LE(sectorOffset(block)) === 2)) throw capacity();
    const raw = Buffer.alloc(rawSize);
    archive.raw.copy(raw);
    for (let sector = sectorCount; sector < end; sector++) setFree(raw, sector, false);
    const blocks = atTail ? [...current.blocks] : [];
    for (let sector = atTail ? sectorCount : directory + 1; sector < end; sector++) blocks.push(sector);
    if (!atTail) {
        // Point the original root slot at the replacement directory. Keeping the
        // score in its old slot with tail pointers would hide intervening files
        // from alphaTab's sequential scanner.
        raw.copy(raw, sectorOffset(directory), sectorOffset(current.directory), sectorOffset(current.directory + 1));
        raw.writeUInt32LE(directory, slots.get(current.directory));
        raw.writeUInt32LE(0, sectorOffset(current.directory));
        setFree(raw, current.directory, true);
        for (const block of current.blocks) setFree(raw, block, true);
    }
    for (const [i, block] of blocks.entries()) raw.writeUInt32LE(block, sectorOffset(directory) + firstBlockField + 4 * i);
    raw.writeUInt32LE(0, sectorOffset(directory) + firstBlockField + 4 * blocks.length);
    return { raw, blocks, directory };
}

export function writeGpxScore(archive, score) {
    return writeGpxMember(archive, 'score.gpif', score);
}

export function writeGpxMember(archive, member, content) {
    const current = archive.entries.get(member);
    if (!current) throw corrupt();
    if (content.equals(current.content)) return Buffer.from(archive.input);
    const required = Math.ceil(content.length / sectorBytes);
    const grew = required > current.blocks.length;
    const { raw, blocks, directory } = grew ? growMember(archive, current, required) : {
        raw: Buffer.from(archive.raw), blocks: current.blocks, directory: current.directory
    };
    raw.writeUInt32LE(content.length, sectorOffset(directory) + sizeField);
    for (const [index, sector] of blocks.entries()) {
        const from = index * sectorBytes;
        if (from >= content.length) break;
        content.copy(raw, sectorOffset(sector), from, Math.min(from + sectorBytes, content.length));
    }
    const output = archive.compressed ? compress(raw) : raw;
    if (output.length > maxArchiveBytes) throw Error('LEGACY_GP_SIZE');
    const reopened = openGpx(output);
    if (!reopened.raw.equals(raw) || reopened.entries.size !== archive.entries.size) throw corrupt();
    if (grew) flatDirectory(reopened);
    for (const [name, entry] of archive.entries) {
        const written = reopened.entries.get(name);
        if (!written?.content.equals(name === member ? content : entry.content) ||
                (name !== member && written.directory !== entry.directory)) throw corrupt();
    }
    return output;
}
