const fs = require('fs');
const path = require('path');

const regionsPath = path.join(__dirname, 'assets', 'world_regions.json');
const outputPath = path.join(__dirname, 'assets', 'world_adjacency.json');

console.log('Reading world_regions.json...');
if (!fs.existsSync(regionsPath)) {
    console.error('Error: world_regions.json not found!');
    process.exit(1);
}

const regionsData = JSON.parse(fs.readFileSync(regionsPath, 'utf8'));
const countries = Object.keys(regionsData);

// 1. Define Naval Connections
const NAVAL_CONNECTIONS = {
    "GBR": ["FRA", "IRL", "ISL", "NOR", "BEL", "NLD"],
    "IRL": ["GBR"],
    "ISL": ["GRL", "GBR", "NOR"],
    "GRL": ["ISL", "CAN"],
    "MDG": ["MOZ", "ZAF", "TZA"],
    "JPN": ["KOR", "RUS", "CHN", "PRK", "TWN"],
    "PHL": ["TWN", "MYS", "IDN", "VNM", "CHN"],
    "IDN": ["MYS", "PNG", "TLS", "SGP", "PHL", "AUS"],
    "AUS": ["IDN", "PNG", "NZL", "NCL"],
    "NZL": ["AUS", "FJI"],
    "FJI": ["NZL", "VUT", "SLB"],
    "VUT": ["FJI", "SLB", "NCL"],
    "SLB": ["PNG", "VUT", "FJI"],
    "PNG": ["IDN", "AUS", "SLB"],
    "TWN": ["CHN", "JPN", "PHL"],
    "LKA": ["IND"],
    "CYP": ["TUR", "GRC", "SYR", "LBN", "ISR", "EGY"],
    "CUB": ["USA", "MEX", "HTI", "JAM", "BHS"],
    "HTI": ["DOM", "CUB", "JAM", "BHS"],
    "DOM": ["HTI", "PRI"],
    "PRI": ["DOM", "VEN"],
    "JAM": ["CUB", "HTI"],
    "BHS": ["USA", "CUB", "HTI"],
    "TTO": ["VEN"],
    "SGP": ["MYS", "IDN"],
    "BRN": ["MYS"],
    "FLK": ["ARG"],
    "NCL": ["AUS", "VUT", "NZL"],
    "ITA": ["HRV", "SVN", "GRC", "ALB"],
    "ESP": ["MAR"],
    "MAR": ["ESP"],
    "TUR": ["CYP", "GRC"],
    "GRC": ["TUR", "CYP", "ITA"]
};

// 2. Compute Bounding Boxes for fast filtering
const bounds = {};
for (const code of countries) {
    const polygons = regionsData[code].polygons;
    const codeBounds = [];
    for (const poly of polygons) {
        if (poly.length === 0) continue;
        let minX = poly[0][0], maxX = poly[0][0];
        let minY = poly[0][1], maxY = poly[0][1];
        for (const pt of poly) {
            if (pt[0] < minX) minX = pt[0];
            if (pt[0] > maxX) maxX = pt[0];
            if (pt[1] < minY) minY = pt[1];
            if (pt[1] > maxY) maxY = pt[1];
        }
        codeBounds.push({ minX, maxX, minY, maxY });
    }
    bounds[code] = codeBounds;
}

// 3. Compute Adjacency
const adjacency = {};
for (const code of countries) {
    adjacency[code] = new Set();
}

const PROXIMITY_THRESHOLD_SQ = 0.15 * 0.15; // 0.15 degrees squared

console.log('Calculating land borders based on exact vertices...');
const startTime = Date.now();

for (let i = 0; i < countries.length; i++) {
    const codeA = countries[i];
    const polysA = regionsData[codeA].polygons;
    const boundsA = bounds[codeA];

    for (let j = i + 1; j < countries.length; j++) {
        const codeB = countries[j];
        const polysB = regionsData[codeB].polygons;
        const boundsB = bounds[codeB];

        let adjacent = false;

        // Check if any polygon bounding box intersects (grown by 0.15 degrees)
        for (let pA = 0; pA < polysA.length; pA++) {
            const bA = boundsA[pA];
            if (!bA) continue;

            const bA_minX = bA.minX - 0.15;
            const bA_maxX = bA.maxX + 0.15;
            const bA_minY = bA.minY - 0.15;
            const bA_maxY = bA.maxY + 0.15;

            for (let pB = 0; pB < polysB.length; pB++) {
                const bB = boundsB[pB];
                if (!bB) continue;

                // Overlap check
                if (bA_maxX >= bB.minX - 0.15 && bB.maxX + 0.15 >= bA_minX &&
                    bA_maxY >= bB.minY - 0.15 && bB.maxY + 0.15 >= bA_minY) {
                    
                    // Bounding boxes intersect, check actual vertices
                    const ptsA = polysA[pA];
                    const ptsB = polysB[pB];

                    for (const ptA of ptsA) {
                        for (const ptB of ptsB) {
                            const dx = ptA[0] - ptB[0];
                            const dy = ptA[1] - ptB[1];
                            if (dx*dx + dy*dy < PROXIMITY_THRESHOLD_SQ) {
                                adjacent = true;
                                break;
                            }
                        }
                        if (adjacent) break;
                    }
                }
                if (adjacent) break;
            }
            if (adjacent) break;
        }

        if (adjacent) {
            adjacency[codeA].add(codeB);
            adjacency[codeB].add(codeA);
        }
    }
}

// 4. Merge Naval Connections
console.log('Merging naval connections...');
for (const codeA in NAVAL_CONNECTIONS) {
    if (!adjacency[codeA]) continue;
    for (const codeB of NAVAL_CONNECTIONS[codeA]) {
        if (!adjacency[codeB]) continue;
        adjacency[codeA].add(codeB);
        adjacency[codeB].add(codeA);
    }
}

// 5. Convert Sets to Arrays and sort for determinism
const finalAdjacency = {};
for (const code of countries) {
    finalAdjacency[code] = Array.from(adjacency[code]).sort();
}

const endTime = Date.now();
console.log(`Calculated adjacency for ${countries.length} countries in ${endTime - startTime}ms.`);

// 6. Save output
fs.writeFileSync(outputPath, JSON.stringify(finalAdjacency, null, 2), 'utf8');
console.log(`Saved adjacency database to ${outputPath}`);
