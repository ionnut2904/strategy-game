extends SceneTree

## Generates clean, non-overlapping, size-controlled subnational regions directly from
## assets/world_regions.json so both the global map and the Borders / 2D Plan regions
## share 100% identical base coastlines and outer country boundaries.

const INPUT_PATH := "res://assets/world_regions.json"
const OUTPUT_PATH := "res://assets/world_regions_subnational.json"

# Consolidation / sizing parameters (in cos(lat)-corrected square degrees)
const SPLIT_MIN_TRUE_AREA := 5.5       # Countries/landmasses smaller than this stay 1 whole region
const TARGET_REGION_TRUE_AREA := 6.0   # Ideal size per region (~3-5 regions for ROU/POL/DEU)
const MIN_SLIVER_TRUE_AREA := 1.6      # Any coastal sliver smaller than this merges into its neighbor
const MAX_REGIONS_PER_LANDMASS := 12   # Cap per landmass
const MAX_REGIONS_PER_COUNTRY := 14    # Cap for mega-countries (RUS/USA/CHN/CAN/BRA)
const MIN_STANDALONE_ISLAND_AREA := 1.5 # Islands smaller than this attach to nearest region
const ISLAND_ATTACH_DIST := 6.0        # Max distance (deg) to attach small islands (< 1.5 deg^2)
const LLOYD_ITERATIONS := 5
const CLIP_SCALE := 1000.0

const COUNTRY_NAMES := {
	"AFG": "Afghanistan", "AGO": "Angola", "ALB": "Albania", "AND": "Andorra", "ARE": "United Arab Emirates",
	"ARG": "Argentina", "ARM": "Armenia", "ATA": "Antarctica", "ATG": "Antigua and Barbuda",
	"AUS": "Australia", "AUT": "Austria", "AZE": "Azerbaijan", "BDI": "Burundi", "BEL": "Belgium",
	"BEN": "Benin", "BFA": "Burkina Faso", "BGD": "Bangladesh", "BGR": "Bulgaria", "BHR": "Bahrain", "BHS": "Bahamas",
	"BIH": "Bosnia and Herzegovina", "BLR": "Belarus", "BLZ": "Belize", "BOL": "Bolivia",
	"BRA": "Brazil", "BRB": "Barbados", "BRN": "Brunei", "BTN": "Bhutan", "BWA": "Botswana", "CAF": "Central African Republic",
	"CAN": "Canada", "CHE": "Switzerland", "CHL": "Chile", "CHN": "China", "CIV": "Ivory Coast",
	"CMR": "Cameroon", "COD": "DR Congo", "COG": "Congo", "COL": "Colombia", "COM": "Comoros", "CPV": "Cabo Verde",
	"CRI": "Costa Rica", "CUB": "Cuba", "CYN": "Northern Cyprus", "CYP": "Cyprus", "CZE": "Czech Republic",
	"DEU": "Germany", "DJI": "Djibouti", "DMA": "Dominica", "DNK": "Denmark", "DOM": "Dominican Republic",
	"DZA": "Algeria", "ECU": "Ecuador", "EGY": "Egypt", "ERI": "Eritrea", "ESP": "Spain",
	"EST": "Estonia", "ETH": "Ethiopia", "FIN": "Finland", "FJI": "Fiji", "FRA": "France",
	"FSM": "Micronesia", "GAB": "Gabon", "GBR": "United Kingdom", "GEO": "Georgia", "GHA": "Ghana",
	"GIN": "Guinea", "GMB": "Gambia", "GNB": "Guinea-Bissau", "GNQ": "Equatorial Guinea",
	"GRC": "Greece", "GRD": "Grenada", "GTM": "Guatemala", "GUY": "Guyana", "HND": "Honduras",
	"HRV": "Croatia", "HTI": "Haiti", "HUN": "Hungary", "IDN": "Indonesia", "IND": "India",
	"IRL": "Ireland", "IRN": "Iran", "IRQ": "Iraq", "ISL": "Iceland", "ISR": "Israel",
	"ITA": "Italy", "JAM": "Jamaica", "JOR": "Jordan", "JPN": "Japan", "KAS": "Siachen Glacier", "KAZ": "Kazakhstan",
	"KEN": "Kenya", "KGZ": "Kyrgyzstan", "KHM": "Cambodia", "KIR": "Kiribati", "KNA": "Saint Kitts and Nevis",
	"KOR": "South Korea", "KOS": "Kosovo", "KWT": "Kuwait", "LAO": "Laos", "LBN": "Lebanon",
	"LBR": "Liberia", "LBY": "Libya", "LCA": "Saint Lucia", "LIE": "Liechtenstein", "LKA": "Sri Lanka",
	"LSO": "Lesotho", "LTU": "Lithuania", "LUX": "Luxembourg", "LVA": "Latvia", "MAR": "Morocco", "MCO": "Monaco",
	"MDA": "Moldova", "MDG": "Madagascar", "MDV": "Maldives", "MEX": "Mexico", "MHL": "Marshall Islands",
	"MKD": "North Macedonia", "MLI": "Mali", "MLT": "Malta", "MMR": "Myanmar", "MNE": "Montenegro", "MNG": "Mongolia",
	"MOZ": "Mozambique", "MRT": "Mauritania", "MUS": "Mauritius", "MWI": "Malawi", "MYS": "Malaysia", "NAM": "Namibia",
	"NER": "Niger", "NGA": "Nigeria", "NIC": "Nicaragua", "NLD": "Netherlands", "NOR": "Norway", "NPL": "Nepal", "NRU": "Nauru",
	"NZL": "New Zealand", "OMN": "Oman", "PAK": "Pakistan", "PAN": "Panama", "PER": "Peru", "PHL": "Philippines",
	"PLW": "Palau", "PNG": "Papua New Guinea", "POL": "Poland", "PRK": "North Korea", "PRT": "Portugal", "PRY": "Paraguay",
	"PSE": "Palestine", "QAT": "Qatar", "ROU": "Romania", "RUS": "Russia", "RWA": "Rwanda", "SAH": "Western Sahara",
	"SAU": "Saudi Arabia", "SDN": "Sudan", "SEN": "Senegal", "SGP": "Singapore", "SLB": "Solomon Islands",
	"SLE": "Sierra Leone", "SLV": "El Salvador", "SMR": "San Marino", "SOL": "Somaliland", "SOM": "Somalia",
	"SRB": "Serbia", "SSD": "South Sudan", "STP": "Sao Tome and Principe", "SUR": "Suriname", "SVK": "Slovakia",
	"SVN": "Slovenia", "SWE": "Sweden", "SWZ": "Eswatini", "SYC": "Seychelles", "SYR": "Syria", "TCD": "Chad",
	"TGO": "Togo", "THA": "Thailand", "TJK": "Tajikistan", "TKM": "Turkmenistan", "TLS": "East Timor", "TON": "Tonga",
	"TTO": "Trinidad and Tobago", "TUN": "Tunisia", "TUR": "Turkey", "TWN": "Taiwan", "TZA": "Tanzania",
	"UGA": "Uganda", "UKR": "Ukraine", "URY": "Uruguay", "USA": "United States", "UZB": "Uzbekistan",
	"VAT": "Vatican City", "VCT": "Saint Vincent", "VEN": "Venezuela", "VNM": "Vietnam", "VUT": "Vanuatu",
	"WSM": "Samoa", "YEM": "Yemen", "ZAF": "South Africa", "ZMB": "Zambia", "ZWE": "Zimbabwe"
}

func _init() -> void:
	var countries := _load_json(INPUT_PATH)
	if countries.is_empty():
		printerr("Failed to load ", INPUT_PATH)
		quit(1)
		return

	print("Loaded ", countries.size(), " base countries from ", INPUT_PATH)
	var out_regions: Dictionary = {}
	var total_regions := 0

	for code: String in countries.keys():
		var c_data: Dictionary = countries[code]
		var c_name: String = COUNTRY_NAMES.get(code, code)

		# 1. Split meridian-crossing polygons into clean planar landmasses
		var landmasses: Array = []
		for poly_arr in c_data.get("polygons", []):
			var raw := PackedVector2Array()
			for pt in poly_arr:
				raw.append(Vector2(float(pt[0]), float(pt[1])))
			if raw.size() < 3:
				continue
			for split_poly: PackedVector2Array in _split_at_meridian(raw, code):
				var clean := _dedupe_poly(split_poly)
				if clean.size() < 3:
					continue
				var center := _poly_centroid(clean)
				var true_a := _poly_true_area(clean, center.y)
				if true_a < 0.005:
					continue
				landmasses.append({
					"poly": clean,
					"center": center,
					"true_area": true_a
				})

		if landmasses.is_empty():
			continue

		# Deduplicate/merge any overlapping polygons within the same country (e.g. NZL duplicates or ZAF enclave hole ring)
		landmasses = _dedupe_overlapping_landmasses(landmasses)

		# Sort landmasses largest first
		landmasses.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			return a["true_area"] > b["true_area"]
		)

		# Compute total country split area to respect per-country cap
		var total_splittable_area := 0.0
		for lm: Dictionary in landmasses:
			if lm["true_area"] >= SPLIT_MIN_TRUE_AREA:
				total_splittable_area += lm["true_area"]

		# 2. Partition large landmasses and collect small islands
		var country_regions: Array = [] # Array of { "polys": Array[PackedVector2Array], "center": Vector2, "true_area": float }
		var small_islands: Array = []

		for lm: Dictionary in landmasses:
			var lm_area: float = lm["true_area"]
			if lm_area < SPLIT_MIN_TRUE_AREA or code == "ATA":
				if code == "ATA" and lm_area >= 40.0:
					# Split Antarctica gently into 6 clean sectors
					var ata_parts := _partition_landmass(code, lm["poly"], 6)
					country_regions.append_array(ata_parts)
				else:
					small_islands.append(lm)
			else:
				var raw_k := roundi(lm_area / TARGET_REGION_TRUE_AREA)
				if total_splittable_area > TARGET_REGION_TRUE_AREA * float(MAX_REGIONS_PER_COUNTRY):
					raw_k = roundi((lm_area / total_splittable_area) * float(MAX_REGIONS_PER_COUNTRY))
				var k := clampi(raw_k, 2, MAX_REGIONS_PER_LANDMASS)
				var parts := _partition_landmass(code, lm["poly"], k)
				country_regions.append_array(parts)

		# 3. Attach small islands to nearest region (or keep standalone if country has no large landmass / far island)
		if country_regions.is_empty() and not small_islands.is_empty():
			# Country is entirely small islands/landmass: keep largest island as seed region
			var first: Dictionary = small_islands[0]
			country_regions.append({
				"polys": [first["poly"]],
				"center": first["center"],
				"true_area": first["true_area"]
			})
			small_islands.remove_at(0)

		for isl: Dictionary in small_islands:
			var best_idx := -1
			var max_attach := 12.0 if isl["true_area"] < 0.5 else ISLAND_ATTACH_DIST
			var best_dist := max_attach
			for r_idx in range(country_regions.size()):
				var d: float = isl["center"].distance_to(country_regions[r_idx]["center"])
				if d < best_dist:
					best_dist = d
					best_idx = r_idx
			if best_idx != -1:
				country_regions[best_idx]["polys"].append(isl["poly"])
				country_regions[best_idx]["true_area"] += isl["true_area"]
			elif isl["true_area"] >= MIN_STANDALONE_ISLAND_AREA:
				country_regions.append({
					"polys": [isl["poly"]],
					"center": isl["center"],
					"true_area": isl["true_area"]
				})
			elif not country_regions.is_empty():
				# Attach remaining micro-islands to closest region of same country
				var closest_idx := 0
				var closest_d: float = isl["center"].distance_to(country_regions[0]["center"])
				for r_idx in range(1, country_regions.size()):
					var d: float = isl["center"].distance_to(country_regions[r_idx]["center"])
					if d < closest_d:
						closest_d = d
						closest_idx = r_idx
				country_regions[closest_idx]["polys"].append(isl["poly"])
				country_regions[closest_idx]["true_area"] += isl["true_area"]

		# 4. Name regions cleanly by cardinal direction relative to country center
		var country_center := _compute_multi_center(country_regions)
		var used_labels := {}
		for r_idx in range(country_regions.size()):
			var reg: Dictionary = country_regions[r_idx]
			var reg_id := "%s-R%d" % [code, r_idx + 1]
			var reg_name := c_name
			if country_regions.size() > 1:
				var dir_name := _cardinal_label(reg["center"] - country_center)
				if used_labels.has(dir_name):
					used_labels[dir_name] += 1
					reg_name = "%s (%s %d)" % [c_name, dir_name, used_labels[dir_name]]
				else:
					used_labels[dir_name] = 1
					reg_name = "%s (%s)" % [c_name, dir_name]

			var out_polys: Array = []
			for pv: PackedVector2Array in reg["polys"]:
				var arr: Array = []
				for pt in pv:
					arr.append([snappedf(pt.x, 0.00001), snappedf(pt.y, 0.00001)])
				if arr.size() >= 3:
					out_polys.append(arr)
			if out_polys.is_empty():
				continue

			var rc := _poly_centroid(reg["polys"][0])
			out_regions[reg_id] = {
				"id": reg_id,
				"name": reg_name,
				"parent_country": code,
				"center_2d": [snappedf(rc.x, 0.00001), snappedf(rc.y, 0.00001)],
				"polygons": out_polys
			}
			total_regions += 1

	print("Generated ", total_regions, " clean subnational regions from ", countries.size(), " base countries.")
	_save_json(OUTPUT_PATH, out_regions)
	print("Saved to ", OUTPUT_PATH)
	quit(0)

# Partitions a single landmass polygon into k compact, non-overlapping organic Voronoi regions
func _partition_landmass(code: String, poly: PackedVector2Array, k: int) -> Array:
	if k <= 1:
		var c := _poly_centroid(poly)
		return [{"polys": [poly], "center": c, "true_area": _poly_true_area(poly, c.y)}]

	var center := _poly_centroid(poly)
	var cos_lat := maxf(0.18, cos(deg_to_rad(center.y)))

	# Transform to locally isotropic aspect space (scaled by CLIP_SCALE)
	var iso_poly := PackedVector2Array()
	iso_poly.resize(poly.size())
	for i in range(poly.size()):
		iso_poly[i] = Vector2(poly[i].x * cos_lat * CLIP_SCALE, poly[i].y * CLIP_SCALE)

	var bbox := _compute_bbox(iso_poly)
	var bound_pad := maxf(bbox.size.x, bbox.size.y) * 0.6 + 500.0
	var domain := bbox.grow(bound_pad)

	# 1. Sample interior candidate points & pick k farthest-apart seeds
	var candidates := _sample_interior_points(iso_poly, bbox, maxi(24, k * 14))
	if candidates.size() < k:
		return [{"polys": [poly], "center": center, "true_area": _poly_true_area(poly, center.y)}]

	var seeds: Array[Vector2] = []
	# Pick deterministic first seed near top-left/centroid
	seeds.append(candidates[0])
	while seeds.size() < k:
		var best_pt := candidates[0]
		var best_min_d := -1.0
		for cand: Vector2 in candidates:
			var min_d := 1e18
			for s in seeds:
				var d := cand.distance_squared_to(s)
				if d < min_d:
					min_d = d
			if min_d > best_min_d:
				best_min_d = min_d
				best_pt = cand
		seeds.append(best_pt)

	# 2. Lloyd relaxation: move each seed to centroid of its clipped Voronoi cell inside iso_poly
	for _iter in range(LLOYD_ITERATIONS):
		var raw_cells := _build_voronoi_cells(seeds, domain)
		for i in range(k):
			var clipped := Geometry2D.intersect_polygons(raw_cells[i], iso_poly)
			if not clipped.is_empty():
				# Use largest piece centroid
				var best_p: PackedVector2Array = clipped[0]
				var best_a := _iso_area(best_p)
				for cp: PackedVector2Array in clipped:
					var a := _iso_area(cp)
					if a > best_a:
						best_a = a
						best_p = cp
				var c_pt := _poly_centroid(best_p)
				if Geometry2D.is_point_in_polygon(c_pt, iso_poly):
					seeds[i] = c_pt

	# 3. Build final Voronoi cells & apply deterministic organic border waviness along shared edges
	var final_cells := _build_voronoi_cells(seeds, domain)
	for i in range(k):
		final_cells[i] = _apply_organic_edges(final_cells[i], i, seeds, domain, code)

	# 4. Clip each cell strictly against remaining_iso (100% exact outer border, mathematically 0% overlap!)
	var region_pieces: Array = []
	var remaining_polys: Array = [iso_poly]
	for i in range(k):
		var cell_clips: Array = []
		for rem_p: PackedVector2Array in remaining_polys:
			for cp: PackedVector2Array in Geometry2D.intersect_polygons(final_cells[i], rem_p):
				if cp.size() >= 3:
					cell_clips.append(cp)
		if cell_clips.is_empty():
			continue

		# Subtract this cell from remaining_polys so adjacent regions can never overlap
		if i < k - 1:
			var next_rem: Array = []
			for rem_p: PackedVector2Array in remaining_polys:
				for diff_p: PackedVector2Array in Geometry2D.clip_polygons(rem_p, final_cells[i]):
					if diff_p.size() >= 3 and _iso_area(diff_p) > 10.0:
						next_rem.append(diff_p)
			remaining_polys = next_rem

		for cp: PackedVector2Array in cell_clips:
			var true_a := _iso_area(cp) / (cos_lat * CLIP_SCALE * CLIP_SCALE)
			if true_a < 0.01:
				continue
			region_pieces.append({
				"polys": [cp],
				"area": true_a,
				"center": _poly_centroid(cp)
			})

	# 5. Merge any tiny clipped coastal slivers (< MIN_SLIVER_TRUE_AREA) into touching neighbor
	var safety := 0
	while region_pieces.size() > 1 and safety < 200:
		safety += 1
		var tiny_idx := -1
		var min_a := MIN_SLIVER_TRUE_AREA
		for i in range(region_pieces.size()):
			if region_pieces[i]["area"] < min_a:
				min_a = region_pieces[i]["area"]
				tiny_idx = i
		if tiny_idx == -1:
			break

		var src: Dictionary = region_pieces[tiny_idx]
		var best_dst := -1
		var best_score := 1e18
		for j in range(region_pieces.size()):
			if j == tiny_idx:
				continue
			if _iso_lists_touch(src["polys"], region_pieces[j]["polys"]):
				var sc: float = region_pieces[j]["area"]
				if sc < best_score:
					best_score = sc
					best_dst = j
		if best_dst == -1:
			# Non-touching island sliver: attach to nearest piece in same landmass
			var best_d := 1e18
			for j in range(region_pieces.size()):
				if j == tiny_idx:
					continue
				var d: float = src["center"].distance_to(region_pieces[j]["center"])
				if d < best_d:
					best_d = d
					best_dst = j
			if best_dst == -1:
				break
			region_pieces[best_dst]["polys"].append_array(src["polys"])
			region_pieces[best_dst]["area"] += src["area"]
		else:
			var merged := _iso_union_lists(region_pieces[best_dst]["polys"], src["polys"])
			region_pieces[best_dst]["polys"] = merged
			region_pieces[best_dst]["area"] += src["area"]
			region_pieces[best_dst]["center"] = _poly_centroid(merged[0])

		region_pieces.remove_at(tiny_idx)

	# 6. Convert back from isotropic scaled coords to geographic (lon, lat)
	var out: Array = []
	for rp: Dictionary in region_pieces:
		var geo_polys: Array = []
		for ip: PackedVector2Array in rp["polys"]:
			var gp := PackedVector2Array()
			gp.resize(ip.size())
			for idx in range(ip.size()):
				gp[idx] = Vector2(ip[idx].x / (cos_lat * CLIP_SCALE), ip[idx].y / CLIP_SCALE)
			gp = _dedupe_poly(gp)
			if gp.size() >= 3:
				geo_polys.append(gp)
		if not geo_polys.is_empty():
			var gc := _poly_centroid(geo_polys[0])
			out.append({
				"polys": geo_polys,
				"center": gc,
				"true_area": rp["area"]
			})
	return out

# Exact half-plane clipping for each seed against all other seeds inside domain Rect2
func _build_voronoi_cells(seeds: Array[Vector2], domain: Rect2) -> Array:
	var domain_poly := PackedVector2Array([
		domain.position,
		Vector2(domain.end.x, domain.position.y),
		domain.end,
		Vector2(domain.position.x, domain.end.y)
	])
	var cells: Array = []
	var n := seeds.size()
	for i in range(n):
		var cell := domain_poly
		var si := seeds[i]
		for j in range(n):
			if i == j:
				continue
			cell = _clip_poly_halfplane(cell, si, seeds[j])
			if cell.size() < 3:
				break
		cells.append(cell)
	return cells

# Sutherland-Hodgman clip of polygon to half-plane closer to site a than site b
func _clip_poly_halfplane(poly: PackedVector2Array, a: Vector2, b: Vector2) -> PackedVector2Array:
	if poly.size() < 3:
		return PackedVector2Array()
	var mid := (a + b) * 0.5
	var normal := (a - b) # points toward a (inside)
	var out := PackedVector2Array()
	var n := poly.size()
	for i in range(n):
		var curr := poly[i]
		var prev := poly[(i + n - 1) % n]
		var curr_d := (curr - mid).dot(normal)
		var prev_d := (prev - mid).dot(normal)
		var curr_in := curr_d >= 0.0
		var prev_in := prev_d >= 0.0
		if curr_in != prev_in:
			var t := prev_d / (prev_d - curr_d)
			out.append(prev.lerp(curr, t))
		if curr_in:
			out.append(curr)
	return out

# Replaces internal shared Voronoi edges with deterministic, matching organic curves
# Uses canonical (min(seed_i, seed_j), max(seed_i, seed_j)) so adjacent cells match identically.
func _apply_organic_edges(cell: PackedVector2Array, cell_idx: int, seeds: Array[Vector2], domain: Rect2, seed_key: String) -> PackedVector2Array:
	if cell.size() < 3:
		return cell
	var out := PackedVector2Array()
	var n := cell.size()
	var eps := 2.0
	var si := seeds[cell_idx]
	for i in range(n):
		var p0 := cell[i]
		var p1 := cell[(i + 1) % n]
		out.append(p0)

		var on_domain := (
			(absf(p0.x - domain.position.x) < eps and absf(p1.x - domain.position.x) < eps) or
			(absf(p0.x - domain.end.x) < eps and absf(p1.x - domain.end.x) < eps) or
			(absf(p0.y - domain.position.y) < eps and absf(p1.y - domain.position.y) < eps) or
			(absf(p0.y - domain.end.y) < eps and absf(p1.y - domain.end.y) < eps)
		)
		var edge_vec := p1 - p0
		var edge_len := edge_vec.length()
		if on_domain or edge_len < 120.0:
			continue

		# Identify exact Voronoi neighbor seed j across this perpendicular bisector edge
		var mid := (p0 + p1) * 0.5
		var di := mid.distance_to(si)
		var neighbor_idx := -1
		var best_bisector_err := 1e18
		for j in range(seeds.size()):
			if j == cell_idx:
				continue
			var err := absf(mid.distance_to(seeds[j]) - di)
			if err < best_bisector_err:
				best_bisector_err = err
				neighbor_idx = j
		if neighbor_idx == -1:
			continue

		var lo := mini(cell_idx, neighbor_idx)
		var hi := maxi(cell_idx, neighbor_idx)
		var q_dir := (seeds[hi] - seeds[lo]).normalized()
		# Canonical edge tangent perpendicular to (seeds[hi] - seeds[lo])
		var q_perp := q_dir
		var h1 := _hash_pair(seed_key, lo, hi, 1)
		var h2 := _hash_pair(seed_key, lo, hi, 2)
		var max_amp := minf(edge_len * 0.07, 200.0)
		var amp1 := (h1 * 2.0 - 1.0) * max_amp
		var amp2 := (h2 * 2.0 - 1.0) * (max_amp * 0.45)

		# Ensure harmonic 2 (sin(2*PI*t)) flips sign when edge direction p0->p1 is reversed relative to canonical orientation
		var canon_tangent := Vector2(-q_perp.y, q_perp.x)
		var rev := (edge_vec / edge_len).dot(canon_tangent) < 0.0

		var sub_steps := 4
		for s in range(1, sub_steps):
			var t := float(s) / float(sub_steps)
			var t_canon := (1.0 - t) if rev else t
			var disp := amp1 * sin(PI * t_canon) + amp2 * sin(2.0 * PI * t_canon)
			out.append(p0.lerp(p1, t) + q_perp * disp)
	return out

func _hash_pair(key: String, lo: int, hi: int, salt: int) -> float:
	var str_key := "%s:%d:%d:%d" % [key, lo, hi, salt]
	var h := str_key.hash()
	return float(abs(h) % 10000) / 10000.0

func _sample_interior_points(poly: PackedVector2Array, bbox: Rect2, min_pts: int) -> Array[Vector2]:
	var pts: Array[Vector2] = []
	var grid := 10
	while grid <= 28:
		pts.clear()
		for gx in range(grid):
			var fx := (float(gx) + 0.5) / float(grid)
			var x := bbox.position.x + fx * bbox.size.x
			for gy in range(grid):
				var fy := (float(gy) + 0.5) / float(grid)
				var y := bbox.position.y + fy * bbox.size.y
				var p := Vector2(x, y)
				if Geometry2D.is_point_in_polygon(p, poly):
					pts.append(p)
		if pts.size() >= min_pts:
			break
		grid += 6
	if pts.is_empty():
		pts.append(_poly_centroid(poly))
	return pts

func _dedupe_overlapping_landmasses(landmasses: Array) -> Array:
	# Sort largest first so enclave hole rings or smaller duplicates are absorbed into the outer/first landmass
	landmasses.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return a["true_area"] > b["true_area"]
	)
	var kept: Array = []
	for lm: Dictionary in landmasses:
		var poly_s := _scale_poly(lm["poly"], CLIP_SCALE)
		var lm_area_s := _iso_area(poly_s)
		var bbox_lm := _compute_bbox(lm["poly"])
		var absorbed := false
		for existing: Dictionary in kept:
			var bbox_ex := _compute_bbox(existing["poly"])
			if not bbox_lm.intersects(bbox_ex):
				continue
			var ex_s := _scale_poly(existing["poly"], CLIP_SCALE)
			var ix := Geometry2D.intersect_polygons(ex_s, poly_s)
			var ix_area := 0.0
			for ip: PackedVector2Array in ix:
				ix_area += _iso_area(ip)
			if ix_area > lm_area_s * 0.5:
				# Either duplicate polygon (NZL) or enclave hole ring (ZAF/LSO) — do not duplicate!
				absorbed = true
				break
		if not absorbed:
			kept.append(lm)
	return kept

func _scale_poly(poly: PackedVector2Array, factor: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	out.resize(poly.size())
	for i in range(poly.size()):
		out[i] = poly[i] * factor
	return out

func _iso_lists_touch(a_list: Array, b_list: Array) -> bool:
	for pa: PackedVector2Array in a_list:
		for inf_a: PackedVector2Array in Geometry2D.offset_polygon(pa, 3.0):
			for pb: PackedVector2Array in b_list:
				if not Geometry2D.intersect_polygons(inf_a, pb).is_empty():
					return true
	return false

func _iso_union_lists(a_list: Array, b_list: Array) -> Array:
	var combined: Array = []
	for p: PackedVector2Array in a_list:
		combined.append(p)
	for p: PackedVector2Array in b_list:
		combined.append(p)

	var merged: Array = []
	for poly: PackedVector2Array in combined:
		var current := poly
		var idx := 0
		while idx < merged.size():
			var res := Geometry2D.merge_polygons(merged[idx], current)
			if res.size() == 1:
				current = res[0]
				merged.remove_at(idx)
				idx = 0
			else:
				idx += 1
		merged.append(current)
	return merged

func _split_at_meridian(poly: PackedVector2Array, code: String) -> Array:
	if code == "ATA" or poly.size() < 3:
		return [poly]
	var crosses := false
	for i in range(poly.size()):
		var p1 := poly[i]
		var p2 := poly[(i + 1) % poly.size()]
		if absf(p1.x - p2.x) > 180.0:
			crosses = true
			break
	if not crosses:
		return [poly]

	var unrolled := PackedVector2Array()
	unrolled.append(poly[0])
	var offset := 0.0
	for i in range(1, poly.size()):
		var diff := poly[i].x - poly[i - 1].x
		if diff > 180.0:
			offset -= 360.0
		elif diff < -180.0:
			offset += 360.0
		unrolled.append(Vector2(poly[i].x + offset, poly[i].y))

	var min_x := 9999.0
	var max_x := -9999.0
	for pt in unrolled:
		if pt.x < min_x: min_x = pt.x
		if pt.x > max_x: max_x = pt.x
	var center_x := (min_x + max_x) * 0.5
	var grid_shift := roundf((180.0 - center_x) / 360.0) * 360.0

	var shifted := PackedVector2Array()
	for pt in unrolled:
		shifted.append(Vector2(pt.x + grid_shift, pt.y))

	var box1 := PackedVector2Array([Vector2(0.001, -100), Vector2(180, -100), Vector2(180, 100), Vector2(0.001, 100)])
	var box2 := PackedVector2Array([Vector2(180, -100), Vector2(359.999, -100), Vector2(359.999, 100), Vector2(180, 100)])

	var results: Array = []
	for p: PackedVector2Array in Geometry2D.intersect_polygons(shifted, box1):
		if p.size() >= 3:
			results.append(_normalize_lon(p, grid_shift))
	for p: PackedVector2Array in Geometry2D.intersect_polygons(shifted, box2):
		if p.size() >= 3:
			results.append(_normalize_lon(p, grid_shift))
	return results

func _normalize_lon(poly: PackedVector2Array, grid_shift: float) -> PackedVector2Array:
	var mapped := PackedVector2Array()
	var sum_x := 0.0
	for pt in poly:
		var mx := pt.x - grid_shift
		mapped.append(Vector2(mx, pt.y))
		sum_x += mx
	var avg_x := sum_x / maxf(1.0, float(mapped.size()))
	var shift := 0.0
	if avg_x < -180.0:
		shift = 360.0
	elif avg_x > 180.0:
		shift = -360.0
	if shift == 0.0:
		return mapped
	var out := PackedVector2Array()
	for pt in mapped:
		out.append(Vector2(pt.x + shift, pt.y))
	return out

func _cardinal_label(delta: Vector2) -> String:
	if delta.length() < 0.8:
		return "Central"
	var angle := rad_to_deg(atan2(delta.y, delta.x))
	if angle >= -22.5 and angle < 22.5:
		return "East"
	elif angle >= 22.5 and angle < 67.5:
		return "Northeast"
	elif angle >= 67.5 and angle < 112.5:
		return "North"
	elif angle >= 112.5 and angle < 157.5:
		return "Northwest"
	elif angle >= 157.5 or angle < -157.5:
		return "West"
	elif angle >= -157.5 and angle < -112.5:
		return "Southwest"
	elif angle >= -112.5 and angle < -67.5:
		return "South"
	else:
		return "Southeast"

func _compute_multi_center(regs: Array) -> Vector2:
	var sum := Vector2.ZERO
	var total_a := 0.0
	for r: Dictionary in regs:
		sum += r["center"] * r["true_area"]
		total_a += r["true_area"]
	return sum / maxf(0.001, total_a)

func _dedupe_poly(poly: PackedVector2Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for pt in poly:
		if out.is_empty() or out[out.size() - 1].distance_squared_to(pt) > 0.0000001:
			out.append(pt)
	if out.size() >= 2 and out[0].distance_squared_to(out[out.size() - 1]) <= 0.0000001:
		out.remove_at(out.size() - 1)
	return out

func _poly_centroid(poly: PackedVector2Array) -> Vector2:
	var sum := Vector2.ZERO
	for pt in poly:
		sum += pt
	return sum / maxf(1.0, float(poly.size()))

func _iso_area(poly: PackedVector2Array) -> float:
	var s := 0.0
	var n := poly.size()
	for i in range(n):
		var p1 := poly[i]
		var p2 := poly[(i + 1) % n]
		s += p1.x * p2.y - p2.x * p1.y
	return absf(s) * 0.5

func _poly_true_area(poly: PackedVector2Array, lat_deg: float) -> float:
	var cos_lat := maxf(0.15, cos(deg_to_rad(lat_deg)))
	return _iso_area(poly) * cos_lat

func _compute_bbox(poly: PackedVector2Array) -> Rect2:
	var min_pt := poly[0]
	var max_pt := poly[0]
	for pt in poly:
		if pt.x < min_pt.x: min_pt.x = pt.x
		elif pt.x > max_pt.x: max_pt.x = pt.x
		if pt.y < min_pt.y: min_pt.y = pt.y
		elif pt.y > max_pt.y: max_pt.y = pt.y
	return Rect2(min_pt, max_pt - min_pt)

func _load_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var f := FileAccess.open(path, FileAccess.READ)
	var text := f.get_as_text()
	f.close()
	var json := JSON.new()
	if json.parse(text) != OK:
		return {}
	return json.get_data()

func _save_json(path: String, data: Dictionary) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(JSON.stringify(data, "\t"))
	f.close()
