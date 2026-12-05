const fs = require('fs');
const path = require('path');

const svgPath = path.join(__dirname, 'assets', 'world_blank.svg');
const outputPath = path.join(__dirname, 'assets', 'world_regions.json');

console.log('Reading SVG file...');
const svgContent = fs.readFileSync(svgPath, 'utf8');

// FIX 1: Use <g[^>]+class= instead of <g\s+class= so we match groups where
//         other attributes (like id=) come BEFORE class= on the opening <g tag.
// FIX 2: Collect ALL <g> groups with the same country code and merge their paths,
//         because countries like France (overseas territories), USA (island states),
//         and China (islands) have multiple separate <g class="country XXX"> groups.
const countryRegex = /<g[^>]+class="country\s+([A-Z0-9]{3})"[^>]*>([\s\S]*?)<\/g>/g;
const pathRegex = /<path\s+d="([^"]+)"/g;

const countries = {};

let match;
let totalGroups = 0;

while ((match = countryRegex.exec(svgContent)) !== null) {
    const code = match[1];
    const gContent = match[2];
    totalGroups++;

    // Extract paths within this group
    let pathMatch;
    const polygons = [];

    pathRegex.lastIndex = 0; // reset for each group
    while ((pathMatch = pathRegex.exec(gContent)) !== null) {
        const d = pathMatch[1];
        const polys = parsePathD(d);
        if (polys.length > 0) {
            polygons.push(...polys);
        }
    }

    if (polygons.length > 0) {
        if (countries[code]) {
            // Merge polygons from multiple groups (overseas territories, island chains, etc.)
            countries[code].polygons.push(...polygons);
        } else {
            countries[code] = {
                id: code,
                polygons: polygons
            };
        }
    }
}

const count = Object.keys(countries).length;
console.log(`Processed ${totalGroups} SVG groups → ${count} unique countries. Saving JSON...`);
fs.writeFileSync(outputPath, JSON.stringify(countries, null, 2), 'utf8');
console.log('Done!');

function parsePathD(d) {
    // Tokenize the SVG path d attribute: match numbers (including scientific notation) and command letters
    const tokens = d.match(/(?:[+-]?\d+(?:\.\d+)?(?:e[+-]?\d+)?|[+-]?\.\d+(?:e[+-]?\d+)?)|[a-df-z]/gi);
    if (!tokens) return [];
    const filtered = tokens.filter(t => t && t.trim().length > 0);

    const polygons = [];
    let currentPolygon = [];

    let cx = 0;
    let cy = 0;
    let startX = 0;
    let startY = 0;

    let i = 0;
    let currentCommand = '';

    while (i < filtered.length) {
        const token = filtered[i];

        if (/^[a-df-z]$/i.test(token)) {
            currentCommand = token;
            i++;
            if (currentCommand === 'z' || currentCommand === 'Z') {
                if (currentPolygon.length >= 3) {
                    polygons.push(currentPolygon);
                }
                currentPolygon = [];
                cx = startX;
                cy = startY;
            }
        } else {
            if (currentCommand === 'm') {
                const x = parseFloat(token);
                const y = parseFloat(filtered[i + 1]);
                cx += x;
                cy += y;
                startX = cx;
                startY = cy;
                currentPolygon = [[cx, cy]];
                currentCommand = 'l';
                i += 2;
            } else if (currentCommand === 'M') {
                const x = parseFloat(token);
                const y = parseFloat(filtered[i + 1]);
                cx = x;
                cy = y;
                startX = cx;
                startY = cy;
                currentPolygon = [[cx, cy]];
                currentCommand = 'L';
                i += 2;
            } else if (currentCommand === 'l') {
                const dx = parseFloat(token);
                const dy = parseFloat(filtered[i + 1]);
                cx += dx;
                cy += dy;
                currentPolygon.push([cx, cy]);
                i += 2;
            } else if (currentCommand === 'L') {
                const x = parseFloat(token);
                const y = parseFloat(filtered[i + 1]);
                cx = x;
                cy = y;
                currentPolygon.push([cx, cy]);
                i += 2;
            } else if (currentCommand === 'h') {
                const dx = parseFloat(token);
                cx += dx;
                currentPolygon.push([cx, cy]);
                i++;
            } else if (currentCommand === 'H') {
                const x = parseFloat(token);
                cx = x;
                currentPolygon.push([cx, cy]);
                i++;
            } else if (currentCommand === 'v') {
                const dy = parseFloat(token);
                cy += dy;
                currentPolygon.push([cx, cy]);
                i++;
            } else if (currentCommand === 'V') {
                const y = parseFloat(token);
                cy = y;
                currentPolygon.push([cx, cy]);
                i++;
            } else {
                // Implicit repeat of current command
                const dx = parseFloat(token);
                const dy = parseFloat(filtered[i + 1]);
                cx += dx;
                cy += dy;
                currentPolygon.push([cx, cy]);
                i += 2;
            }
        }
    }

    // Push any unclosed polygon (path without explicit Z)
    if (currentPolygon.length >= 3) {
        polygons.push(currentPolygon);
    }

    return polygons;
}
