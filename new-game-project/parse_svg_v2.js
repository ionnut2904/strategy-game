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
    "MA": "MAR", "VE": "VEN", "VN": "VNM", "VG": "VGB", "VI": "VIR", "WF": "WLF", "EH": "SAH", "YE": "YEM", "ZM": "ZMB", "ZW": "ZWE",
    "XK": "KOS"
};

// Map of country codes to full country names (matches world_regions.json)
const COUNTRY_NAMES = {
    "AFG": "Afghanistan", "AGO": "Angola", "ALB": "Albania", "AND": "Andorra", "ARE": "United Arab Emirates",
    "ARG": "Argentina", "ARM": "Armenia", "ATA": "Antarctica", "ATG": "Antigua and Barbuda",
    "AUS": "Australia", "AUT": "Austria", "AZE": "Azerbaijan", "BDI": "Burundi", "BEL": "Belgium",
    "BEN": "Benin", "BFA": "Burkina Faso", "BGD": "Bangladesh", "BGR": "Bulgaria", "BHR": "Bahrain", "BHS": "Bahamas",
    "BIH": "Bosnia and Herzegovina", "BLR": "Belarus", "BLZ": "Belize", "BOL": "Bolivia",
    "BRA": "Brazil", "BRB": "Barbados", "BRN": "Brunei", "BTN": "Bhutan", "BWA": "Botswana", "CAF": "Central African Republic",
    "CAN": "Canada", "CHE": "Switzerland", "CHL": "Chile", "CHN": "China", "CIV": "Ivory Coast",
    "CMR": "Cameroon", "COD": "Democratic Republic of the Congo", "COG": "Republic of the Congo",
    "COL": "Colombia", "COM": "Comoros", "CPV": "Cabo Verde", "CRI": "Costa Rica", "CUB": "Cuba", "CYP": "Cyprus", "CZE": "Czech Republic",
    "DEU": "Germany", "DJI": "Djibouti", "DMA": "Dominica", "DNK": "Denmark", "DOM": "Dominican Republic",
    "DZA": "Algeria", "ECU": "Ecuador", "EGY": "Egypt", "ERI": "Eritrea", "ESP": "Spain",
    "EST": "Estonia", "ETH": "Ethiopia", "FIN": "Finland", "FJI": "Fiji",
    "FRA": "France", "FSM": "Micronesia", "GAB": "Gabon", "GBR": "United Kingdom", "GEO": "Georgia", "GHA": "Ghana",
    "GIN": "Guinea", "GMB": "Gambia", "GNB": "Guinea-Bissau", "GNQ": "Equatorial Guinea",
    "GRC": "Greece", "GRD": "Grenada", "GTM": "Guatemala", "GUY": "Guyana", "HND": "Honduras",
    "HRV": "Croatia", "HTI": "Haiti", "HUN": "Hungary", "IDN": "Indonesia", "IND": "India",
    "IRL": "Ireland", "IRN": "Iran", "IRQ": "Iraq", "ISL": "Iceland", "ISR": "Israel",
    "ITA": "Italy", "JAM": "Jamaica", "JOR": "Jordan", "JPN": "Japan", "KAZ": "Kazakhstan",
    "KEN": "Kenya", "KGZ": "Kyrgyzstan", "KHM": "Cambodia", "KIR": "Kiribati", "KNA": "Saint Kitts and Nevis",
    "KOR": "South Korea", "KOS": "Kosovo", "KWT": "Kuwait",
    "LAO": "Laos", "LBN": "Lebanon", "LBR": "Liberia", "LBY": "Libya", "LCA": "Saint Lucia", "LIE": "Liechtenstein", "LKA": "Sri Lanka",
    "LSO": "Lesotho", "LTU": "Lithuania", "LUX": "Luxembourg", "LVA": "Latvia", "MAR": "Morocco", "MCO": "Monaco",
    "MDA": "Moldova", "MDG": "Madagascar", "MDV": "Maldives", "MEX": "Mexico", "MHL": "Marshall Islands", "MKD": "Macedonia", "MLI": "Mali",
    "MLT": "Malta", "MMR": "Myanmar", "MNE": "Montenegro", "MNG": "Mongolia", "MOZ": "Mozambique", "MRT": "Mauritania",
    "MUS": "Mauritius", "MWI": "Malawi", "MYS": "Malaysia", "NAM": "Namibia", "NER": "Niger",
    "NGA": "Nigeria", "NIC": "Nicaragua", "NLD": "Netherlands", "NOR": "Norway", "NPL": "Nepal", "NRU": "Nauru",
    "NZL": "New Zealand", "OMN": "Oman", "PAK": "Pakistan", "PAN": "Panama", "PER": "Peru",
    "PHL": "Philippines", "PLW": "Palau", "PNG": "Papua New Guinea", "POL": "Poland",
    "PRK": "North Korea", "PRT": "Portugal", "PRY": "Paraguay", "PSE": "Palestine", "QAT": "Qatar", "ROU": "Romania",
    "RUS": "Russia", "RWA": "Rwanda", "SAH": "Western Sahara", "SAU": "Saudi Arabia", "SDN": "Sudan",
    "SEN": "Senegal", "SGP": "Singapore", "SLB": "Solomon Islands", "SLE": "Sierra Leone",
    "SLV": "El Salvador", "SMR": "San Marino", "SOM": "Somalia", "SRB": "Serbia", "SSD": "South Sudan", "STP": "Sao Tome and Principe", "SUR": "Suriname",
    "SVK": "Slovakia", "SVN": "Slovenia", "SWE": "Sweden", "SWZ": "Eswatini", "SYC": "Seychelles", "SYR": "Syria",
    "TCD": "Chad", "TGO": "Togo", "THA": "Thailand", "TJK": "Tajikistan", "TKM": "Turkmenistan",
    "TLS": "East Timor", "TON": "Tonga", "TTO": "Trinidad and Tobago", "TUN": "Tunisia", "TUR": "Turkey",
    "TWN": "Taiwan", "TZA": "Tanzania", "UGA": "Uganda", "UKR": "Ukraine", "URY": "Uruguay",
    "USA": "United States of America", "UZB": "Uzbekistan", "VAT": "Vatican City", "VCT": "Saint Vincent and the Grenadines",
    "VEN": "Venezuela", "VNM": "Vietnam", "VUT": "Vanuatu", "WSM": "Samoa", "YEM": "Yemen", "ZAF": "South Africa", "ZMB": "Zambia", "ZWE": "Zimbabwe"
};

// Overseas/dependent territories that are merged into a parent country in world_regions.json
const TERRITORY_PARENTS = {
    "GL": { parent: "DNK", name: "Greenland" },
    "FO": { parent: "DNK", name: "Faroe Islands" },
    "GF": { parent: "FRA", name: "French Guiana" },
    "NC": { parent: "FRA", name: "New Caledonia" },
    "PF": { parent: "FRA", name: "French Polynesia" },
    "TF": { parent: "FRA", name: "French Southern Territories" },
    "RE": { parent: "FRA", name: "Reunion" },
    "MQ": { parent: "FRA", name: "Martinique" },
    "GP": { parent: "FRA", name: "Guadeloupe" },
    "YT": { parent: "FRA", name: "Mayotte" },
    "BL": { parent: "FRA", name: "Saint Barthelemy" },
    "MF": { parent: "FRA", name: "Saint Martin" },
    "PM": { parent: "FRA", name: "Saint Pierre and Miquelon" },
    "WF": { parent: "FRA", name: "Wallis and Futuna" },
    "PR": { parent: "USA", name: "Puerto Rico" },
    "GU": { parent: "USA", name: "Guam" },
    "AS": { parent: "USA", name: "American Samoa" },
    "VI": { parent: "USA", name: "U.S. Virgin Islands" },
    "MP": { parent: "USA", name: "Northern Mariana Islands" },
    "FK": { parent: "GBR", name: "Falkland Islands" },
    "GS": { parent: "GBR", name: "South Georgia" },
    "GG": { parent: "GBR", name: "Guernsey" },
    "JE": { parent: "GBR", name: "Jersey" },
    "IM": { parent: "GBR", name: "Isle of Man" },
    "GI": { parent: "GBR", name: "Gibraltar" },
    "BM": { parent: "GBR", name: "Bermuda" },
    "KY": { parent: "GBR", name: "Cayman Islands" },
    "TC": { parent: "GBR", name: "Turks and Caicos Islands" },
    "VG": { parent: "GBR", name: "British Virgin Islands" },
    "AI": { parent: "GBR", name: "Anguilla" },
    "MS": { parent: "GBR", name: "Montserrat" },
    "SH": { parent: "GBR", name: "Saint Helena" },
    "PN": { parent: "GBR", name: "Pitcairn Islands" },
    "SJ": { parent: "NOR", name: "Svalbard and Jan Mayen" },
    "AW": { parent: "NLD", name: "Aruba" },
    "CW": { parent: "NLD", name: "Curacao" },
    "SX": { parent: "NLD", name: "Sint Maarten" },
    "BQ": { parent: "NLD", name: "Caribbean Netherlands" },
    "NF": { parent: "AUS", name: "Norfolk Island" },
    "CK": { parent: "NZL", name: "Cook Islands" },
    "NU": { parent: "NZL", name: "Niue" },
    "TK": { parent: "NZL", name: "Tokelau" },
    "HK": { parent: "CHN", name: "Hong Kong" },
    "MO": { parent: "CHN", name: "Macau" },
    "AX": { parent: "FIN", name: "Aland Islands" }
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

// Robinson projection lookup table (5-degree latitude intervals from 0° to 90°)
// world_subdivisions.svg is rendered in Robinson projection (1000 x 507.224, central meridian ~10.04°E).
const SVG_WIDTH = 1000.0;
const SVG_HEIGHT = 507.224;
const CENTRAL_MERIDIAN = 10.04;
const ROB_X = [1.0000, 0.9986, 0.9954, 0.9900, 0.9822, 0.9730, 0.9600, 0.9427, 0.9216, 0.8962, 0.8679, 0.8350, 0.7986, 0.7597, 0.7186, 0.6732, 0.6213, 0.5722, 0.5322];
const ROB_Y = [0.0000, 0.0620, 0.1240, 0.1860, 0.2480, 0.3100, 0.3720, 0.4340, 0.4958, 0.5571, 0.6176, 0.6769, 0.7346, 0.7903, 0.8435, 0.8936, 0.9394, 0.9761, 1.0000];

const topGroups = extractTopLevelCountryGroups(svgContent);

const regions = {};
let totalGroups = 0;
let totalRegions = 0;

for (const group of topGroups) {
    const countryA2 = group.id;
    const gContent = group.content;
    totalGroups++;

    const territoryInfo = TERRITORY_PARENTS[countryA2];
    const countryA3 = territoryInfo ? territoryInfo.parent : ISO_MAP[countryA2];
    if (!countryA3 || !COUNTRY_NAMES[countryA3]) {
        // Skip unknown country codes or countries not in the global map
        continue;
    }

    const countryName = COUNTRY_NAMES[countryA3] || countryA3;

    // Extract region items (either single paths or merged multi-island nested <g> groups)
    const rawItems = extractCountryRegionItems(gContent, countryA2);

    // Filter out the lowercase whole-country overlay path if subdivisions exist
    const hasSubdivisions = rawItems.some(item => item.id.toLowerCase() !== countryA2.toLowerCase());
    const filteredItems = rawItems.filter(item => {
        if (hasSubdivisions && item.id.toLowerCase() === countryA2.toLowerCase()) {
            return false;
        }
        return true;
    });

    // Parse geoPolygons and compute area for each candidate region
    const candidates = [];
    for (const item of filteredItems) {
        const polygons = [];
        for (const d of item.dList) {
            const parsed = parsePathD(d);
            if (parsed.length > 0) {
                polygons.push(...parsed);
            }
        }
        if (polygons.length === 0) continue;

        // Convert Robinson SVG coordinates to geographic degree space (lon, lat)
        const geoPolygons = polygons.map(poly => {
            return poly.map(pt => {
                const [lon, lat] = robinsonInverse(pt[0], pt[1]);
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
            id: item.id,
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
        const geoPolygons = cand.geoPolygons;

        // Determine regional ID and Name
        let regId = cand.id;
        let regName = '';

        const isGeneric = cand.id.startsWith('path') || /^g\d+$/i.test(cand.id) || cand.id.toLowerCase() === countryA2.toLowerCase();

        if (territoryInfo) {
            // Territory merged under a parent country in world_regions.json (e.g. Greenland -> DNK)
            if (keptCandidates.length === 1) {
                regId = `${countryA3}-${countryA2}`;
                regName = `${territoryInfo.name} (${countryName})`;
            } else {
                regId = `${countryA3}-${countryA2}-${genericCounter}`;
                regName = `${territoryInfo.name} - Region ${genericCounter} (${countryName})`;
                genericCounter++;
            }
        } else if (isGeneric) {
            regId = `${countryA3}-${genericCounter}`;
            regName = `${countryName} - Region ${genericCounter}`;
            genericCounter++;
        } else {
            // Check if it follows A2-XX format (including multi-hyphen names like PH-northern-mindanao)
            const prefix = `${countryA2}-`;
            if (cand.id.startsWith(prefix)) {
                const suffix = cand.id.slice(prefix.length);
                regId = `${countryA3}-${suffix}`;

                // Friendly name mapping for common subdivisions
                if (countryA3 === 'USA' && US_STATES[suffix]) {
                    regName = `${US_STATES[suffix]} (USA)`;
                } else {
                    regName = `${countryName} - ${suffix}`;
                }
            } else {
                regId = `${countryA3}-${cand.id}`;
                regName = `${countryName} - ${cand.id}`;
            }
        }

        // Deduplicate ID if an SVG path/group collided
        while (regions[regId]) {
            regId = `${countryA3}-${genericCounter}`;
            genericCounter++;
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

function robinsonInterp(table, absLatDeg) {
    const x = absLatDeg / 5.0;
    const k = Math.min(15, Math.max(0, Math.floor(x) - 1));
    const t = x - k;
    const p0 = table[k], p1 = table[k + 1], p2 = table[k + 2], p3 = table[k + 3];
    const l0 = ((t - 1) * (t - 2) * (t - 3)) / -6.0;
    const l1 = (t * (t - 2) * (t - 3)) / 2.0;
    const l2 = (t * (t - 1) * (t - 3)) / -2.0;
    const l3 = (t * (t - 1) * (t - 2)) / 6.0;
    return p0 * l0 + p1 * l1 + p2 * l2 + p3 * l3;
}

function robinsonInverse(x, y) {
    const ny = Math.max(-1.0, Math.min(1.0, 1.0 - 2.0 * (y / SVG_HEIGHT)));
    const absNy = Math.abs(ny);

    let lo = 0.0;
    let hi = 90.0;
    for (let it = 0; it < 28; it++) {
        const mid = 0.5 * (lo + hi);
        if (robinsonInterp(ROB_Y, mid) < absNy) {
            lo = mid;
        } else {
            hi = mid;
        }
    }
    const absLat = 0.5 * (lo + hi);
    const lat = ny >= 0.0 ? absLat : -absLat;

    const plen = robinsonInterp(ROB_X, absLat);
    const nx = Math.max(-1.0, Math.min(1.0, (2.0 * (x / SVG_WIDTH) - 1.0) / plen));
    let lon = CENTRAL_MERIDIAN + nx * 180.0;
    if (lon > 180.0) lon -= 360.0;
    if (lon < -180.0) lon += 360.0;
    return [lon, lat];
}

function extractTopLevelCountryGroups(svg) {
    const tagRe = /<\/?g\b[^>]*>/g;
    let depth = 0;
    let m;
    let startIdx = -1;
    let openTag = '';
    const groups = [];

    while ((m = tagRe.exec(svg)) !== null) {
        if (m[0].startsWith('</g')) {
            depth--;
            if (depth === 0 && startIdx !== -1) {
                const idAttr = getAttribute(openTag, 'id');
                if (idAttr && /^[A-Z]{2}$/.test(idAttr)) {
                    groups.push({
                        id: idAttr,
                        content: svg.slice(startIdx, m.index)
                    });
                }
                startIdx = -1;
            }
        } else {
            if (depth === 0) {
                openTag = m[0];
                startIdx = m.index + m[0].length;
            }
            depth++;
        }
    }
    return groups;
}

function isPathVisible(pathTag) {
    const fillAttr = getAttribute(pathTag, 'fill');
    const fillOpacityAttr = getAttribute(pathTag, 'fill-opacity');
    const opacityAttr = getAttribute(pathTag, 'opacity');
    if (fillAttr && fillAttr.toLowerCase() === 'none') return false;
    if (fillOpacityAttr && parseFloat(fillOpacityAttr) === 0) return false;
    if (opacityAttr && parseFloat(opacityAttr) === 0) return false;
    return true;
}

function extractCountryRegionItems(gContent, countryA2) {
    const tokenRe = /<\/?g\b[^>]*>|<path\b[^>]*>/g;
    const items = [];
    const groupStack = [];
    let match;

    while ((match = tokenRe.exec(gContent)) !== null) {
        const tag = match[0];
        if (tag.startsWith('</g')) {
            const popped = groupStack.pop();
            if (popped && !popped.skip && !popped.unpack && popped.dList.length > 0) {
                items.push({ id: popped.id, dList: popped.dList });
            }
        } else if (tag.startsWith('<g')) {
            const gid = getAttribute(tag, 'id') || '';
            const display = getAttribute(tag, 'display');
            const opacity = getAttribute(tag, 'opacity');
            const parentSkipped = groupStack.some(g => g.skip);
            const isLowerBorderGroup = gid.toLowerCase() === countryA2.toLowerCase();
            const isHidden = (display && display.toLowerCase() === 'none') || (opacity && parseFloat(opacity) === 0);
            // GB-NIR, GB-SCT, GB-WLS, GB-ENG are constituent countries containing individual county paths
            const isUkConstituent = countryA2 === 'GB' && /^GB-(NIR|SCT|WLS|ENG)$/.test(gid);
            groupStack.push({
                id: gid,
                skip: parentSkipped || isLowerBorderGroup || isHidden,
                unpack: isUkConstituent,
                dList: []
            });
        } else {
            if (groupStack.some(g => g.skip)) continue;
            if (!isPathVisible(tag)) continue;
            const idAttr = getAttribute(tag, 'id');
            const dAttr = getAttribute(tag, 'd');
            if (!idAttr || !dAttr) continue;

            // Find innermost non-unpacked group if inside a nested <g>
            let targetGroup = null;
            for (let idx = groupStack.length - 1; idx >= 0; idx--) {
                if (!groupStack[idx].unpack) {
                    targetGroup = groupStack[idx];
                    break;
                }
            }
            if (targetGroup) {
                targetGroup.dList.push(dAttr);
            } else {
                items.push({ id: idAttr, dList: [dAttr] });
            }
        }
    }
    return items;
}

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
                if (currentPolygon.length >= 3) {
                    polygons.push(currentPolygon);
                }
                const x = parseFloat(tokens[i]);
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
                if (currentPolygon.length >= 3) {
                    polygons.push(currentPolygon);
                }
                const x = parseFloat(tokens[i]);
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
