const fs = require('fs');
const path = require('path');

const svgPath = path.join(__dirname, 'assets', 'world_subdivisions.svg');
const outputPath = path.join(__dirname, 'assets', 'world_regions_subnational.json');

// ISO 3166-1 alpha-2 to alpha-3 mapping
const ISO_MAP = {
    "AF": "AFG", "AX": "ALA", "AL": "ALB", "DZ": "DZA", "AS": "ASM", "AD": "AND", "AO": "AGO", "AI": "AIA", "AQ": "ATA", "AG": "ATG",
    "AR": "ARG", "AM": "ARM", "AW": "ABW", "AU": "AUS", "AT": "AUT", "AZ": "AZE", "BS": "BHS", "BH": "BHR", "BD": "BGD", "BB": "BRB",
    "BY": "BLR", "BE": "BEL", "BZ": "BLZ", "BJ": "BEN", "BM": "BMU", "BT": "BTN", "BO": "BOL", "BQ": "BES", "BA": "BIH", "BW": "BWA",
    "BV": "BVT", "BR": "BRA", "IO": "IOT", "BN": "BRN", "BG": "BGR", "BF": "BFA", "BI": "BDI", "CV": "CPV", "KH": "KHM", "CM": "CMR",
    "CA": "CAN", "KY": "CYM", "CF": "CAF", "TD": "TCD", "CL": "CHL", "CN": "CHN", "CX": "CXR", "CC": "CCK", "CO": "COL", "KM": "COM",
    "CD": "COD", "CG": "COG", "CK": "COK", "CR": "CRI", "CI": "CIV", "HR": "HRV", "CU": "CUB", "CW": "CUW", "CY": "CYP", "CZ": "CZE",
    "DK": "DNK", "DJ": "DJI", "DM": "DMA", "DO": "DOM", "EC": "ECU", "EG": "EGY", "SV": "SLV", "GQ": "GNQ", "ER": "ERI", "EE": "EST",
    "SZ": "SWZ", "ET": "ETH", "FK": "FLK", "FO": "FRO", "FJ": "FJI", "FI": "FIN", "FR": "FRA", "GF": "GUF", "PF": "PYF", "TF": "ATF",
    "GA": "GAB", "GM": "GMB", "GE": "GEO", "DE": "DEU", "GH": "GHA", "GI": "GIB", "GR": "GRC", "GL": "GRL", "GD": "GRD", "GP": "GLP",
    "GU": "GUM", "GT": "GTM", "GG": "GGY", "GN": "GIN", "GW": "GNB", "GY": "GUY", "HT": "HTI", "HM": "HMD", "VA": "VAT", "HN": "HND",
    "HK": "HKG", "HU": "HUN", "IS": "ISL", "IN": "IND", "ID": "IDN", "IR": "IRN", "IQ": "IRQ", "IE": "IRL", "IM": "IMN", "IL": "ISR",
    "IT": "ITA", "JM": "JAM", "JP": "JPN", "JE": "JEY", "JO": "JOR", "KZ": "KAZ", "KE": "KEN", "KI": "KIR", "KP": "PRK", "KR": "KOR",
    "KW": "KWT", "KG": "KGZ", "LA": "LAO", "LV": "LVA", "LB": "LBN", "LS": "LSO", "LR": "LBR", "LY": "LBY", "LI": "LIE", "LT": "LTU",
    "LU": "LUX", "MO": "MAC", "MG": "MDG", "MW": "MWI", "MY": "MYS", "MV": "MDV", "ML": "MLI", "MT": "MLT", "MH": "MHL", "MQ": "MTQ",
    "MR": "MRT", "MU": "MUS", "YT": "MYT", "MX": "MEX", "FM": "FSM", "MD": "MDA", "MC": "MCO", "MN": "MNG", "ME": "MNE", "MS": "MSR",
    "MA": "MAR", "MZ": "MOZ", "MM": "MMR", "NA": "NAM", "NR": "NRU", "NP": "NPL", "NL": "NLD", "NC": "NCL", "NZ": "NZL", "NI": "NIC",
    "NE": "NER", "NG": "NGA", "NU": "NIU", "NF": "NFK", "MK": "MKD", "MP": "MNP", "NO": "NOR", "OM": "OMN", "PK": "PAK", "PW": "PLW",
    "PS": "PSE", "PA": "PAN", "PG": "PNG", "PY": "PRY", "PE": "PER", "PH": "PHL", "PN": "PCN", "PL": "POL", "PT": "PRT", "PR": "PRI",
    "QA": "QAT", "RE": "REU", "RO": "ROU", "RU": "RUS", "RW": "RWA", "BL": "BLM", "SH": "SHN", "KN": "KNA", "LC": "LCA", "MF": "MAF",
    "PM": "SPM", "VC": "VCT", "WS": "WSM", "SM": "SMR", "ST": "STP", "SA": "SAU", "SN": "SEN", "RS": "SRB", "SC": "SYC", "SL": "SLE",
    "SG": "SGP", "SX": "SXM", "SK": "SVK", "SI": "SVN", "SB": "SLB", "SO": "SOM", "ZA": "ZAF", "GS": "SGS", "SS": "SSD", "ES": "ESP",
    "LK": "LKA", "SD": "SDN", "SR": "SUR", "SJ": "SJM", "SE": "SWE", "CH": "CHE", "SY": "SYR", "TW": "TWN", "TJ": "TJK", "TZ": "TZA",
    "TH": "THA", "TL": "TLS", "TG": "TGO", "TK": "TKL", "TO": "TON", "TT": "TTO", "TN": "TUN", "TR": "TUR", "TM": "TKM", "TC": "TCA",
    "TV": "TUV", "UG": "UGA", "UA": "UKR", "AE": "ARE", "GB": "GBR", "UM": "UMI", "US": "USA", "UY": "URY", "UZ": "UZB", "VU": "VUT",
    "MA": "MAR", "VE": "VEN", "VN": "VNM", "VG": "VGB", "VI": "VIR", "WF": "WLF", "EH": "ESH", "YE": "YEM", "ZM": "ZMB", "ZW": "ZWE"
};

// Map of country codes to full country names
const COUNTRY_NAMES = {
    "AFG": "Afghanistan", "AGO": "Angola", "ALB": "Albania", "ARE": "United Arab Emirates", 
    "ARG": "Argentina", "ARM": "Armenia", "ATA": "Antarctica", "ATF": "French Southern Territories", 
    "AUS": "Australia", "AUT": "Austria", "AZE": "Azerbaijan", "BDI": "Burundi", "BEL": "Belgium", 
    "BEN": "Benin", "BFA": "Burkina Faso", "BGD": "Bangladesh", "BGR": "Bulgaria", "BHS": "Bahamas", 
    "BIH": "Bosnia and Herzegovina", "BLR": "Belarus", "BLZ": "Belize", "BOL": "Bolivia", 
    "BRA": "Brazil", "BRN": "Brunei", "BTN": "Bhutan", "BWA": "Botswana", "CAF": "Central African Republic", 
    "CAN": "Canada", "CHE": "Switzerland", "CHL": "Chile", "CHN": "China", "CIV": "Ivory Coast", 
    "CMR": "Cameroon", "COD": "Democratic Republic of the Congo", "COG": "Republic of the Congo", 
    "COL": "Colombia", "CRI": "Costa Rica", "CUB": "Cuba", "CYP": "Cyprus", "CZE": "Czech Republic", 
    "DEU": "Germany", "DJI": "Djibouti", "DNK": "Denmark", "DOM": "Dominican Republic", 
    "DZA": "Algeria", "ECU": "Ecuador", "EGY": "Egypt", "ERI": "Eritrea", "ESP": "Spain", 
    "EST": "Estonia", "ETH": "Ethiopia", "FIN": "Finland", "FJI": "Fiji", "FLK": "Falkland Islands", 
    "FRA": "France", "GAB": "Gabon", "GBR": "United Kingdom", "GEO": "Georgia", "GHA": "Ghana", 
    "GIN": "Guinea", "GMB": "Gambia", "GNB": "Guinea-Bissau", "GNQ": "Equatorial Guinea", 
    "GRC": "Greece", "GRL": "Greenland", "GTM": "Guatemala", "GUY": "Guyana", "HND": "Honduras", 
    "HRV": "Croatia", "HTI": "Haiti", "HUN": "Hungary", "IDN": "Indonesia", "IND": "India", 
    "IRL": "Ireland", "IRN": "Iran", "IRQ": "Iraq", "ISL": "Iceland", "ISR": "Israel", 
    "ITA": "Italy", "JAM": "Jamaica", "JOR": "Jordan", "JPN": "Japan", "KAZ": "Kazakhstan", 
    "KEN": "Kenya", "KGZ": "Kyrgyzstan", "KHM": "Cambodia", "KOR": "South Korea", "KWT": "Kuwait", 
    "LAO": "Laos", "LBN": "Lebanon", "LBR": "Liberia", "LBY": "Libya", "LKA": "Sri Lanka", 
    "LSO": "Lesotho", "LTU": "Lithuania", "LUX": "Luxembourg", "LVA": "Latvia", "MAR": "Morocco", 
    "MDA": "Moldova", "MDG": "Madagascar", "MEX": "Mexico", "MKD": "Macedonia", "MLI": "Mali", 
    "MMR": "Myanmar", "MNE": "Montenegro", "MNG": "Mongolia", "MOZ": "Mozambique", "MRT": "Mauritania", 
    "MWI": "Malawi", "MYS": "Malaysia", "NAM": "Namibia", "NCL": "New Caledonia", "NER": "Niger", 
    "NGA": "Nigeria", "NIC": "Nicaragua", "NLD": "Netherlands", "NOR": "Norway", "NPL": "Nepal", 
    "NZL": "New Zealand", "OMN": "Oman", "PAK": "Pakistan", "PAN": "Panama", "PER": "Peru", 
    "PHL": "Philippines", "PNG": "Papua New Guinea", "POL": "Poland", "PRI": "Puerto Rico", 
    "PRK": "North Korea", "PRT": "Portugal", "PRY": "Paraguay", "QAT": "Qatar", "ROU": "Romania", 
    "RUS": "Russia", "RWA": "Rwanda", "ESH": "Western Sahara", "SAU": "Saudi Arabia", "SDN": "Sudan", 
    "SEN": "Senegal", "SGP": "Singapore", "SLB": "Solomon Islands", "SLE": "Sierra Leone", 
    "SLV": "El Salvador", "SOM": "Somalia", "SRB": "Serbia", "SSD": "South Sudan", "SUR": "Suriname", 
    "SVK": "Slovakia", "SVN": "Slovenia", "SWE": "Sweden", "SWZ": "Swaziland", "SYR": "Syria", 
    "TCD": "Chad", "TGO": "Togo", "THA": "Thailand", "TJK": "Tajikistan", "TKM": "Turkmenistan", 
    "TLS": "East Timor", "TTO": "Trinidad and Tobago", "TUN": "Tunisia", "TUR": "Turkey", 
    "TWN": "Taiwan", "TZA": "Tanzania", "UGA": "Uganda", "UKR": "Ukraine", "URY": "Uruguay", 
    "USA": "United States of America", "UZB": "Uzbekistan", "VEN": "Venezuela", "VNM": "Vietnam", 
    "VUT": "Vanuatu", "YEM": "Yemen", "ZAF": "South Africa", "ZMB": "Zambia", "ZWE": "Zimbabwe"
};

// Standard US states name mapping (common subdivisions check)
const US_STATES = {
    "AL": "Alabama", "AK": "Alaska", "AZ": "Arizona", "AR": "Arkansas", "CA": "California",
    "CO": "Colorado", "CT": "Connecticut", "DE": "Delaware", "FL": "Florida", "GA": "Georgia",
    "HI": "Hawaii", "ID": "Idaho", "IL": "Illinois", "IN": "Indiana", "IA": "Iowa",
    "KS": "Kansas", "KY": "Kentucky", "LA": "Louisiana", "ME": "Maine", "MD": "Maryland",
    "MA": "Massachusetts", "MI": "Michigan", "MN": "Minnesota", "MS": "Mississippi", "MO": "Missouri",
    "MT": "Montana", "NE": "Nebraska", "NV": "Nevada", "NH": "New Hampshire", "NJ": "New Jersey",
    "NM": "New Mexico", "NY": "New York", "NC": "North Carolina", "ND": "North Dakota", "OH": "Ohio",
    "OK": "Oklahoma", "OR": "Oregon", "PA": "Pennsylvania", "RI": "Rhode Island", "SC": "South Carolina",
    "SD": "South Dakota", "TN": "Tennessee", "TX": "Texas", "UT": "Utah", "VT": "Vermont",
    "VA": "Virginia", "WA": "Washington", "WV": "West Virginia", "WI": "Wisconsin", "WY": "Wyoming"
};

console.log('Reading subdivisions SVG file...');
const svgContent = fs.readFileSync(svgPath, 'utf8');

// Match <g id="XX"> groups (where XX is exactly 2 letters)
const groupRegex = /<g[^>]+id="([A-Z]{2})"[^>]*>([\s\S]*?)<\/g>/g;
// Match <path id="XXX" ... d="XXX" />
const pathRegex = /<path([^>]+)>/g;

const regions = {};
let match;
let totalGroups = 0;
let totalRegions = 0;

while ((match = groupRegex.exec(svgContent)) !== null) {
    const countryA2 = match[1];
    const gContent = match[2];
    totalGroups++;

    const countryA3 = ISO_MAP[countryA2];
    if (!countryA3 || !COUNTRY_NAMES[countryA3]) {
        // Skip unknown country codes or countries not in the original 201 list
        continue;
    }

    const countryName = COUNTRY_NAMES[countryA3] || countryA3;

    // Parse all paths inside this group
    let pathMatch;
    pathRegex.lastIndex = 0; // reset for this group

    const validPaths = [];

    while ((pathMatch = pathRegex.exec(gContent)) !== null) {
        const pathTag = pathMatch[0];
        
        // Extract id, fill, opacity, and d attributes
        const idAttr = getAttribute(pathTag, 'id');
        const fillAttr = getAttribute(pathTag, 'fill');
        const fillOpacityAttr = getAttribute(pathTag, 'fill-opacity');
        const opacityAttr = getAttribute(pathTag, 'opacity');
        const dAttr = getAttribute(pathTag, 'd');

        if (!idAttr || !dAttr) continue;

        // Skip border outlines and decorative lines
        if (fillAttr && fillAttr.toLowerCase() === 'none') continue;
        if (fillOpacityAttr && parseFloat(fillOpacityAttr) === 0) continue;
        if (opacityAttr && parseFloat(opacityAttr) === 0) continue;

        validPaths.push({
            id: idAttr,
            d: dAttr
        });
    }

    // Identify if the lowercase country code border path exists
    // (If there are other valid paths, we filter it out)
    const hasSubdivisions = validPaths.some(p => p.id.toLowerCase() !== countryA2.toLowerCase());
    const filteredPaths = validPaths.filter(p => {
        if (hasSubdivisions && p.id.toLowerCase() === countryA2.toLowerCase()) {
            return false; // skip border overlay path
        }
        return true;
    });

    // Parse geoPolygons and compute area for each candidate path
    const candidates = [];
    for (const p of filteredPaths) {
        const polygons = parsePathD(p.d);
        if (polygons.length === 0) continue;

        // Convert coordinates to geographic degree space
        const geoPolygons = polygons.map(poly => {
            return poly.map(pt => {
                const lon = (pt[0] / 1000.0) * 360.0 - 180.0;
                const lat = 90.0 - (pt[1] / 507.224) * 180.0;
                // Round to 5 decimal places for precision/file size optimization
                return [Math.round(lon * 100000) / 100000, Math.round(lat * 100000) / 100000];
            });
        });

        // Compute total area (in square degrees)
        let area = 0;
        for (const poly of geoPolygons) {
            area += getPolygonArea(poly);
        }

        candidates.push({
            p,
            geoPolygons,
            area
        });
    }

    if (candidates.length === 0) continue;

    // Sort by area descending so the biggest region is first
    candidates.sort((a, b) => b.area - a.area);

    // Keep the biggest region, plus any region >= 0.2 square degrees (to ignore tiny islands/cities)
    const AREA_THRESHOLD = 0.2;
    const keptCandidates = [candidates[0]];
    for (let cIdx = 1; cIdx < candidates.length; cIdx++) {
        if (candidates[cIdx].area >= AREA_THRESHOLD) {
            keptCandidates.push(candidates[cIdx]);
        }
    }

    let genericCounter = 1;

    for (const cand of keptCandidates) {
        const p = cand.p;
        const geoPolygons = cand.geoPolygons;

        // Determine regional ID and Name
        let regId = p.id;
        let regName = '';

        const isGeneric = p.id.startsWith('path') || p.id.toLowerCase() === countryA2.toLowerCase();
        
        if (isGeneric) {
            regId = `${countryA3}-${genericCounter}`;
            regName = `${countryName} - Region ${genericCounter}`;
            genericCounter++;
        } else {
            // Check if it follows standard A2-XX format
            const parts = p.id.split('-');
            if (parts.length === 2 && parts[0] === countryA2) {
                regId = `${countryA3}-${parts[1]}`;
                
                // Friendly name mapping for common subdivisions
                if (countryA3 === 'USA' && US_STATES[parts[1]]) {
                    regName = `${US_STATES[parts[1]]} (USA)`;
                } else {
                    regName = `${countryName} - ${parts[1]}`;
                }
            } else {
                regId = `${countryA3}-${p.id}`;
                regName = `${countryName} - ${p.id}`;
            }
        }

        const centroid = calculateCentroid(geoPolygons);

        regions[regId] = {
            id: regId,
            name: regName,
            parent_country: countryA3,
            center_2d: [Math.round(centroid[0] * 100000) / 100000, Math.round(centroid[1] * 100000) / 100000],
            polygons: geoPolygons
        };

        totalRegions++;
    }
}

console.log(`Processed ${totalGroups} SVG groups → Found ${totalRegions} valid subnational regions. Saving JSON...`);
fs.writeFileSync(outputPath, JSON.stringify(regions, null, 2), 'utf8');
console.log('Saved subnational database to ' + outputPath);

// --- Helpers ---

function getAttribute(tag, attrName) {
    const regex = new RegExp('(?:\\s|^)' + attrName + '="([^"]*)"', 'i');
    const m = tag.match(regex);
    return m ? m[1] : null;
}

function interpolateBezier(p0, p1, p2, p3, steps = 4) {
    const pts = [];
    for (let j = 1; j <= steps; j++) {
        const t = j / steps;
        const mt = 1 - t;
        const x = mt*mt*mt * p0[0] + 3 * mt*mt * t * p1[0] + 3 * mt * t*t * p2[0] + t*t*t * p3[0];
        const y = mt*mt*mt * p0[1] + 3 * mt*mt * t * p1[1] + 3 * mt * t*t * p2[1] + t*t*t * p3[1];
        pts.push([x, y]);
    }
    return pts;
}

function parsePathD(d) {
    // Tokenize the SVG path d attribute: match numbers and command letters
    const tokens = d.match(/(?:[+-]?\d+(?:\.\d+)?(?:e[+-]?\d+)?|[+-]?\.\d+(?:e[+-]?\d+)?)|[a-df-z]/gi);
    if (!tokens) return [];

    const polygons = [];
    let currentPolygon = [];

    let cx = 0;
    let cy = 0;
    let startX = 0;
    let startY = 0;
    let lastCurveC2 = null;

    let i = 0;
    let currentCommand = '';

    while (i < tokens.length) {
        const token = tokens[i];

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
                lastCurveC2 = null;
            }
        } else {
            // Implicit repeat of previous command
            if (currentCommand === 'm') currentCommand = 'l';
            if (currentCommand === 'M') currentCommand = 'L';

            if (currentCommand === 'l') {
                const dx = parseFloat(tokens[i]);
                const dy = parseFloat(tokens[i + 1]);
                cx += dx;
                cy += dy;
                currentPolygon.push([cx, cy]);
                i += 2;
                lastCurveC2 = null;
            } else if (currentCommand === 'L') {
                const x = parseFloat(tokens[i]);
                const y = parseFloat(tokens[i + 1]);
                cx = x;
                cy = y;
                currentPolygon.push([cx, cy]);
                i += 2;
                lastCurveC2 = null;
            } else if (currentCommand === 'h') {
                const dx = parseFloat(tokens[i]);
                cx += dx;
                currentPolygon.push([cx, cy]);
                i++;
                lastCurveC2 = null;
            } else if (currentCommand === 'H') {
                const x = parseFloat(tokens[i]);
                cx = x;
                currentPolygon.push([cx, cy]);
                i++;
                lastCurveC2 = null;
            } else if (currentCommand === 'v') {
                const dy = parseFloat(tokens[i]);
                cy += dy;
                currentPolygon.push([cx, cy]);
                i++;
                lastCurveC2 = null;
            } else if (currentCommand === 'V') {
                const y = parseFloat(tokens[i]);
                cy = y;
                currentPolygon.push([cx, cy]);
                i++;
                lastCurveC2 = null;
            } else if (currentCommand === 'c') {
                const dx1 = parseFloat(tokens[i]);
                const dy1 = parseFloat(tokens[i + 1]);
                const dx2 = parseFloat(tokens[i + 2]);
                const dy2 = parseFloat(tokens[i + 3]);
                const dx = parseFloat(tokens[i + 4]);
                const dy = parseFloat(tokens[i + 5]);

                const p0 = [cx, cy];
                const p1 = [cx + dx1, cy + dy1];
                const p2 = [cx + dx2, cy + dy2];
                const p3 = [cx + dx, cy + dy];

                const interpolated = interpolateBezier(p0, p1, p2, p3);
                currentPolygon.push(...interpolated);

                cx = p3[0];
                cy = p3[1];
                lastCurveC2 = { x: p2[0], y: p2[1] };
                i += 6;
            } else if (currentCommand === 'C') {
                const x1 = parseFloat(tokens[i]);
                const y1 = parseFloat(tokens[i + 1]);
                const x2 = parseFloat(tokens[i + 2]);
                const y2 = parseFloat(tokens[i + 3]);
                const x = parseFloat(tokens[i + 4]);
                const y = parseFloat(tokens[i + 5]);

                const p0 = [cx, cy];
                const p1 = [x1, y1];
                const p2 = [x2, y2];
                const p3 = [x, y];

                const interpolated = interpolateBezier(p0, p1, p2, p3);
                currentPolygon.push(...interpolated);

                cx = p3[0];
                cy = p3[1];
                lastCurveC2 = { x: p2[0], y: p2[1] };
                i += 6;
            } else if (currentCommand === 's') {
                const dx2 = parseFloat(tokens[i]);
                const dy2 = parseFloat(tokens[i + 1]);
                const dx = parseFloat(tokens[i + 2]);
                const dy = parseFloat(tokens[i + 3]);

                const p0 = [cx, cy];
                let p1;
                if (lastCurveC2) {
                    p1 = [cx + (cx - lastCurveC2.x), cy + (cy - lastCurveC2.y)];
                } else {
                    p1 = [cx, cy];
                }
                const p2 = [cx + dx2, cy + dy2];
                const p3 = [cx + dx, cy + dy];

                const interpolated = interpolateBezier(p0, p1, p2, p3);
                currentPolygon.push(...interpolated);

                cx = p3[0];
                cy = p3[1];
                lastCurveC2 = { x: p2[0], y: p2[1] };
                i += 4;
            } else if (currentCommand === 'S') {
                const x2 = parseFloat(tokens[i]);
                const y2 = parseFloat(tokens[i + 1]);
                const x = parseFloat(tokens[i + 2]);
                const y = parseFloat(tokens[i + 3]);

                const p0 = [cx, cy];
                let p1;
                if (lastCurveC2) {
                    p1 = [cx + (cx - lastCurveC2.x), cy + (cy - lastCurveC2.y)];
                } else {
                    p1 = [cx, cy];
                }
                const p2 = [x2, y2];
                const p3 = [x, y];

                const interpolated = interpolateBezier(p0, p1, p2, p3);
                currentPolygon.push(...interpolated);

                cx = p3[0];
                cy = p3[1];
                lastCurveC2 = { x: p2[0], y: p2[1] };
                i += 4;
            } else if (currentCommand === 'm') {
                const x = parseFloat(token);
                const y = parseFloat(tokens[i + 1]);
                cx += x;
                cy += y;
                startX = cx;
                startY = cy;
                currentPolygon = [[cx, cy]];
                currentCommand = 'l';
                i += 2;
                lastCurveC2 = null;
            } else if (currentCommand === 'M') {
                const x = parseFloat(token);
                const y = parseFloat(tokens[i + 1]);
                cx = x;
                cy = y;
                startX = cx;
                startY = cy;
                currentPolygon = [[cx, cy]];
                currentCommand = 'L';
                i += 2;
                lastCurveC2 = null;
            } else {
                // Unknown command fallback to prevent infinite loops
                i++;
            }
        }
    }

    if (currentPolygon.length >= 3) {
        polygons.push(currentPolygon);
    }

    return polygons;
}

function calculateCentroid(polygons) {
    if (polygons.length === 0) return [0, 0];
    
    let maxPoly = polygons[0];
    for (const poly of polygons) {
        if (poly.length > maxPoly.length) {
            maxPoly = poly;
        }
    }
    
    let sumX = 0, sumY = 0;
    for (const pt of maxPoly) {
        sumX += pt[0];
        sumY += pt[1];
    }
    return [sumX / maxPoly.length, sumY / maxPoly.length];
}

function getPolygonArea(poly) {
    if (poly.length < 3) return 0;
    let sum = 0;
    const n = poly.length;
    for (let j = 0; j < n; j++) {
        const p1 = poly[j];
        const p2 = poly[(j + 1) % n];
        sum += p1[0] * p2[1] - p2[0] * p1[1];
    }
    return Math.abs(sum) / 2.0;
}
