import fs from 'node:fs';
import { openGpx } from './gpx_container.mjs';

// Read only GP6's score title. The normal importer still owns full conversion.
const titles = JSON.parse(fs.readFileSync(process.argv[2], 'utf8')).map(file => {
    try {
        if (fs.statSync(file).size > 16 * 1024 * 1024) return '';
        const archive = openGpx(fs.readFileSync(file));
        const xml = archive.entries.get('score.gpif').content.toString('utf8');
        const score = /<Score(?:\s[^>]*)?>([\s\S]*?)<\/Score>/.exec(xml)?.[1];
        // Return a small XML fragment so the same parser handles XML entities and CDATA.
        return score?.match(/<Title(?:\s[^>]*)?>[\s\S]*?<\/Title>/)?.[0] ?? '';
    } catch {
        return '';
    }
});
process.stdout.write(JSON.stringify(titles));
