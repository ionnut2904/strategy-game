extends Node

# Faction information
var FACTIONS = {
	"neutral": {
		"name": "Neutral",
		"color": Color(0.3, 0.3, 0.3)
	},
	"player": {
		"name": "Player Faction",
		"color": Color(0.1, 0.4, 0.9) # Beautiful Blue
	},
	"ai_red": {
		"name": "Red Alliance",
		"color": Color(0.9, 0.2, 0.2)
	},
	"ai_green": {
		"name": "Green Republic",
		"color": Color(0.2, 0.8, 0.3)
	},
	"ai_yellow": {
		"name": "Yellow Empire",
		"color": Color(0.9, 0.7, 0.1)
	}
}

# Country data: code -> { name, owner, army_strength, neighbors, polygons, center_2d }
var countries = {}
var _base_country_geometry: Dictionary = {}
# Capital cities: code -> { city, lon, lat }
var capital_cities = {}
# Subnational regions: code -> { id, name, parent_country, polygons, bounds, center_2d, buildings }
var subnational_regions = {}
# Parent country -> [region codes] index, used to aggregate regional buildings up to countries
var subnational_by_parent = {}

# --- Regional Buildings ---
# Buildings are regional: every facility is constructed inside one subnational region
# (e.g. "AFG-1") and rendered as an icon on that region in both the 2D Plan and the 3D globe.
# Country-level effects (income, defense, radar vision) aggregate these regional levels.
const BUILDING_KEYS = ["fortification", "industrial", "radar", "logistics"]
const BUILDING_MAX_LEVELS = {"fortification": 4.0, "industrial": 99.0, "radar": 2.0, "logistics": 2.0}

# Lazily rebuilt country aggregates: country_code -> { fortification, industrial, radar, logistics, radar_max }
var _country_building_cache = {}
var _country_building_cache_dirty = true

# Faction resource stockpiles: faction -> resource -> balance
var faction_stockpiles = {
	"player": {"money": 0.0, "coal": 100.0, "iron": 100.0, "oil": 50.0},
	"ai_red": {"money": 0.0, "coal": 100.0, "iron": 100.0, "oil": 50.0},
	"ai_green": {"money": 0.0, "coal": 100.0, "iron": 100.0, "oil": 50.0},
	"ai_yellow": {"money": 0.0, "coal": 100.0, "iron": 100.0, "oil": 50.0},
	"neutral": {"money": 0.0, "coal": 0.0, "iron": 0.0, "oil": 0.0}
}

# Net incomes per second: faction -> resource -> rate
var faction_incomes = {
	"player": {"money": 0.0, "coal": 0.0, "iron": 0.0, "oil": 0.0},
	"ai_red": {"money": 0.0, "coal": 0.0, "iron": 0.0, "oil": 0.0},
	"ai_green": {"money": 0.0, "coal": 0.0, "iron": 0.0, "oil": 0.0},
	"ai_yellow": {"money": 0.0, "coal": 0.0, "iron": 0.0, "oil": 0.0},
	"neutral": {"money": 0.0, "coal": 0.0, "iron": 0.0, "oil": 0.0}
}
var faction_province_counts: Dictionary = {}
var faction_troop_counts: Dictionary = {}

# --- Diplomacy v1 state (Milestone A1) ---
# Data only: every mutation goes through the GameRules action APIs or the
# DiplomacyRule in the pipeline (AGENTS.md §6 — no rules executed here).
# Opinions are ordered faction pairs in -100..+100 and drift toward 0 each tick.
var diplomacy_opinions = {}           # faction -> { faction -> float }
var diplomacy_statuses = {}           # faction -> { faction -> "neutral"|"war"|"nap"|"allied" }
var diplomacy_aggression = {}         # faction -> float meter (0..100)
var diplomacy_trade_deals = []        # [{ "from": faction, "to": faction }] — permanent until war/sanctions
var diplomacy_sanctions = {}          # "imposer|sanctioned" -> true (income penalty on the sanctioned side)
var diplomacy_pending_proposals = []  # [{ "id": int, "type": String, "from": String, "to": String }]
var diplomacy_event_log = []          # [{ "kind": String, "text": String }] — capped, newest last
var diplomacy_coalitions = {}         # aggressor faction -> [member factions]
var diplomacy_locked_pairs = {}       # "a|b" -> true — coalition opinion locks (no upward drift)

# The four factions that participate in diplomacy. Neutral countries are never
# diplomatic actors in A1 (ROADMAP Milestone A1).
const DIPLOMACY_FACTIONS: Array[String] = ["player", "ai_red", "ai_green", "ai_yellow"]
# Structural opinion bounds (ROADMAP: -100..+100); tuning values live in
# GameRules.DIPLOMACY_CONFIG.
const DIPLOMACY_OPINION_MIN := -100.0
const DIPLOMACY_OPINION_MAX := 100.0
const DIPLOMACY_EVENT_LOG_CAP := 50

# Game phase: "menu", "starting_selection", "playing", "game_over"
var current_phase = "menu"

# Configuration settings
var show_troop_labels = "3d" # "3d" | "2d" | "none"
var difficulty = "normal"   # "easy" | "normal" | "hard"
var blitzkrieg_mode = false # If true, coordinated attacks strike immediately (Option 3)
# If true, scroll zoom auto-switches between the 3D globe and the 2D Plan (Auto radio in the 2D Plan button)
var auto_2d_on_scroll = true

# Full names mapping for country codes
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
	"PRK": "North Korea", "PRT": "Portugal", "PRY": "Paraguay", "QAT": "Qatar", "ROU": "Republic of Romania", 
	"RUS": "Russian Federation", "RWA": "Rwanda", "ESH": "Western Sahara", "SAU": "Saudi Arabia", "SDN": "Sudan", 
	"SEN": "Senegal", "SGP": "Singapore", "SLB": "Solomon Islands", "SLE": "Sierra Leone", 
	"SLV": "El Salvador", "SOM": "Somalia", "SRB": "Serbia", "SSD": "South Sudan", "SUR": "Suriname", 
	"SVK": "Slovakia", "SVN": "Slovenia", "SWE": "Sweden", "SWZ": "Swaziland", "SYR": "Syria", 
	"TCD": "Chad", "TGO": "Togo", "THA": "Thailand", "TJK": "Tajikistan", "TKM": "Turkmenistan", 
	"TLS": "East Timor", "TTO": "Trinidad and Tobago", "TUN": "Tunisia", "TUR": "Turkey", 
	"TWN": "Taiwan", "TZA": "Tanzania", "UGA": "Uganda", "UKR": "Ukraine", "URY": "Uruguay", 
	"USA": "United States of America", "UZB": "Uzbekistan", "VEN": "Venezuela", "VNM": "Vietnam", 
	"VUT": "Vanuatu", "YEM": "Yemen", "ZAF": "South Africa", "ZMB": "Zambia", "ZWE": "Zimbabwe"
}

func _ready():
	load_regions()
	load_subnational_regions()
	load_capital_cities()
	reset_diplomacy()
	load_achievements()

func load_capital_cities():
	var file_path = "res://assets/capital_cities.json"
	if not FileAccess.file_exists(file_path):
		printerr("capital_cities.json not found!")
		return
	var file = FileAccess.open(file_path, FileAccess.READ)
	var content = file.get_as_text()
	file.close()
	var json = JSON.new()
	if json.parse(content) != OK:
		printerr("Failed to parse capital_cities.json: ", json.get_error_message())
		return
	capital_cities = json.get_data()
	print("Loaded ", capital_cities.size(), " capital cities.")

func load_regions():
	var file_path = "res://assets/world_regions.json"
	if not FileAccess.file_exists(file_path):
		printerr("world_regions.json not found!")
		return
		
	var file = FileAccess.open(file_path, FileAccess.READ)
	var content = file.get_as_text()
	file.close()
	
	var json = JSON.new()
	var error = json.parse(content)
	if error != OK:
		printerr("Failed to parse JSON: ", json.get_error_message())
		return
		
	var data = json.get_data()
	for code in data.keys():
		var country_info = data[code]
		var polygons = []
		var bounds = []
		
		# Convert raw JSON arrays to PackedVector2Array and calculate bounds
		for poly_data in country_info["polygons"]:
			var points = PackedVector2Array()
			if poly_data.size() == 0:
				continue
			var min_pt = Vector2(poly_data[0][0], poly_data[0][1])
			var max_pt = min_pt
			for pt in poly_data:
				var v = Vector2(pt[0], pt[1])
				points.append(v)
				if v.x < min_pt.x: min_pt.x = v.x
				elif v.x > max_pt.x: max_pt.x = v.x
				if v.y < min_pt.y: min_pt.y = v.y
				elif v.y > max_pt.y: max_pt.y = v.y
			polygons.append(points)
			bounds.append(Rect2(min_pt, max_pt - min_pt))
			
		var c_name = COUNTRY_NAMES.get(code, code)
		var stats = _get_cosmetic_stats(code, bounds)
		
		var base_money = stats["gdp"] * 0.005 # Base money tax rate per second
		var base_coal = 1.0 + randf_range(0.0, 1.5)
		var base_iron = 1.0 + randf_range(0.0, 1.5)
		var base_oil = 0.5 + randf_range(0.0, 0.8)
		
		# Oil major producers multipliers
		if code in ["SAU", "IRQ", "IRN", "ARE", "KWT", "LBY", "VEN", "QAT", "OMN"]:
			base_oil *= 10.0
		elif code in ["USA", "RUS", "CAN", "MEX", "NGA", "NOR", "GBR"]:
			base_oil *= 4.0
			
		# Iron major producers multipliers
		if code in ["CHN", "AUS", "BRA", "IND", "SWE", "ZAF", "UKR"]:
			base_iron *= 7.0
		elif code in ["USA", "RUS", "CAN", "DEU", "FRA", "JPN"]:
			base_iron *= 3.0
			
		# Coal major producers multipliers
		if code in ["CHN", "USA", "IND", "AUS", "IDN", "DEU", "POL", "ZAF"]:
			base_coal *= 7.0
		elif code in ["RUS", "UKR", "CAN", "GBR", "COL"]:
			base_coal *= 3.0
		
		var centroid := calculate_centroid(polygons)
		_base_country_geometry[code] = {
			"polygons": polygons.duplicate(),
			"bounds": bounds.duplicate(),
			"center_2d": centroid
		}
		countries[code] = {
			"id": code,
			"name": c_name,
			"owner": "neutral",
			"army_strength": randi_range(5, 20),
			"polygons": polygons,
			"bounds": bounds,
			"center_2d": centroid,
			"population": stats["population"],
			"gdp": stats["gdp"],
			"money_production": snapped(base_money, 0.01),
			"coal_production": snapped(base_coal, 0.1),
			"iron_production": snapped(base_iron, 0.1),
			"oil_production": snapped(base_oil, 0.1)
		}
	
	update_faction_incomes()
	print("Loaded ", countries.size(), " countries into GameState.")

func load_subnational_regions():
	var file_path = "res://assets/world_regions_subnational.json"
	if not FileAccess.file_exists(file_path):
		printerr("world_regions_subnational.json not found!")
		return
		
	var file = FileAccess.open(file_path, FileAccess.READ)
	var content = file.get_as_text()
	file.close()
	
	var json = JSON.new()
	var error = json.parse(content)
	if error != OK:
		printerr("Failed to parse subnational JSON: ", json.get_error_message())
		return
		
	var data = json.get_data()
	for code in data.keys():
		var region_info = data[code]
		var polygons = []
		var bounds = []
		
		for poly_data in region_info["polygons"]:
			var points = PackedVector2Array()
			if poly_data.size() == 0:
				continue
			var min_pt = Vector2(poly_data[0][0], poly_data[0][1])
			var max_pt = min_pt
			for pt in poly_data:
				var v = Vector2(pt[0], pt[1])
				points.append(v)
				if v.x < min_pt.x: min_pt.x = v.x
				elif v.x > max_pt.x: max_pt.x = v.x
				if v.y < min_pt.y: min_pt.y = v.y
				elif v.y > max_pt.y: max_pt.y = v.y
			polygons.append(points)
			bounds.append(Rect2(min_pt, max_pt - min_pt))
			
		subnational_regions[code] = {
			"id": code,
			"name": region_info["name"],
			"parent_country": region_info["parent_country"],
			"polygons": polygons,
			"bounds": bounds,
			"center_2d": Vector2(region_info["center_2d"][0], region_info["center_2d"][1]),
			"buildings": _make_empty_buildings()
		}
		var parent_code: String = region_info["parent_country"]
		if parent_code != "":
			if not subnational_by_parent.has(parent_code):
				subnational_by_parent[parent_code] = []
			subnational_by_parent[parent_code].append(code)

	print("Loaded ", subnational_regions.size(), " subnational regions into GameState.")

# --- Regional Buildings API ---

func _make_empty_buildings() -> Dictionary:
	return {"fortification": 0.0, "industrial": 0.0, "radar": 0.0, "logistics": 0.0}

func get_region_buildings(region_code: String) -> Dictionary:
	if subnational_regions.has(region_code):
		var r = subnational_regions[region_code]
		if not r.has("buildings"):
			r["buildings"] = _make_empty_buildings()
		return r["buildings"]
	return {}

func get_region_building_level(region_code: String, building: String) -> float:
	var b = get_region_buildings(region_code)
	return b.get(building, 0.0)

# Total number of facility levels built in a region (used for icon rendering).
func get_region_building_total(region_code: String) -> int:
	var b = get_region_buildings(region_code)
	var total := 0
	for key in BUILDING_KEYS:
		total += int(b.get(key, 0.0))
	return total

# Adds one level of a facility to a region, respecting per-building caps.
# Returns false when the region is unknown or the facility is already maxed.
func increment_region_building(region_code: String, building: String) -> bool:
	var b = get_region_buildings(region_code)
	if b.is_empty() or not b.has(building):
		return false
	var cap = BUILDING_MAX_LEVELS.get(building, 99.0)
	var cur = b.get(building, 0.0)
	if cur >= cap:
		return false
	b[building] = cur + 1.0
	mark_buildings_dirty()
	if building == "radar":
		var gr = get_node_or_null("/root/GameRules")
		if gr:
			gr.invalidate_vision_cache()
	if building == "industrial":
		update_faction_incomes()
	return true

func mark_buildings_dirty() -> void:
	_country_building_cache_dirty = true

# Rebuilds country aggregates from regional building levels.
# fortification/industrial/logistics are summed; radar keeps both the sum and the max
# (vision uses the max so stacked radars do not blow up the fog-of-war BFS).
func _rebuild_country_building_cache() -> void:
	_country_building_cache.clear()
	for region_code in subnational_regions.keys():
		var r = subnational_regions[region_code]
		var parent = r.get("parent_country", "")
		if parent == "":
			continue
		var b = r.get("buildings", {})
		if not _country_building_cache.has(parent):
			_country_building_cache[parent] = {"fortification": 0.0, "industrial": 0.0, "radar": 0.0, "logistics": 0.0, "radar_max": 0.0}
		var agg = _country_building_cache[parent]
		agg["fortification"] += b.get("fortification", 0.0)
		agg["industrial"] += b.get("industrial", 0.0)
		agg["radar"] += b.get("radar", 0.0)
		agg["logistics"] += b.get("logistics", 0.0)
		agg["radar_max"] = maxf(agg["radar_max"], b.get("radar", 0.0))

func get_country_building_levels(country_code: String) -> Dictionary:
	if _country_building_cache_dirty:
		_rebuild_country_building_cache()
		_country_building_cache_dirty = false
	return _country_building_cache.get(country_code, {"fortification": 0.0, "industrial": 0.0, "radar": 0.0, "logistics": 0.0, "radar_max": 0.0})

# Resolves the subnational region a build action should target.
# Prefers an explicit region (e.g. the one clicked in the 2D Plan); otherwise falls back
# to the country's primary (largest-area) region so building always has a concrete target.
func resolve_build_target(country_code: String, sub_code: String = "") -> String:
	if sub_code != "" and subnational_regions.has(sub_code):
		return sub_code
	if country_code == "":
		return ""
	var regions = subnational_by_parent.get(country_code, [])
	if regions.is_empty():
		return ""
	var best := ""
	var best_area := -1.0
	for rc in regions:
		var area := 0.0
		var bounds_list = subnational_regions[rc].get("bounds", [])
		for b in bounds_list:
			area += b.size.x * b.size.y
		if area > best_area:
			best_area = area
			best = rc
	return best

# --- Diplomacy v1 API (data accessors/mutators; policy lives in the rules) ---

func reset_diplomacy() -> void:
	# Fresh engine: every pair Neutral at 0 opinion, no meters, no ties.
	diplomacy_opinions.clear()
	diplomacy_statuses.clear()
	diplomacy_aggression.clear()
	diplomacy_trade_deals.clear()
	diplomacy_sanctions.clear()
	diplomacy_pending_proposals.clear()
	diplomacy_event_log.clear()
	diplomacy_coalitions.clear()
	diplomacy_locked_pairs.clear()
	for a in DIPLOMACY_FACTIONS:
		diplomacy_opinions[a] = {}
		diplomacy_statuses[a] = {}
		diplomacy_aggression[a] = 0.0
		for b in DIPLOMACY_FACTIONS:
			diplomacy_opinions[a][b] = 0.0
			diplomacy_statuses[a][b] = "neutral"

func get_diplomacy_opinion(faction_a: String, faction_b: String) -> float:
	if diplomacy_opinions.has(faction_a) and diplomacy_opinions[faction_a].has(faction_b):
		return float(diplomacy_opinions[faction_a][faction_b])
	return 0.0

func set_diplomacy_opinion(faction_a: String, faction_b: String, value: float) -> void:
	if not diplomacy_opinions.has(faction_a):
		diplomacy_opinions[faction_a] = {}
	diplomacy_opinions[faction_a][faction_b] = clampf(value, DIPLOMACY_OPINION_MIN, DIPLOMACY_OPINION_MAX)

func adjust_diplomacy_opinion(faction_a: String, faction_b: String, delta_amount: float) -> void:
	set_diplomacy_opinion(faction_a, faction_b, get_diplomacy_opinion(faction_a, faction_b) + delta_amount)

func get_diplomacy_status(faction_a: String, faction_b: String) -> String:
	if diplomacy_statuses.has(faction_a) and diplomacy_statuses[faction_a].has(faction_b):
		return String(diplomacy_statuses[faction_a][faction_b])
	return "neutral"

func set_diplomacy_status(faction_a: String, faction_b: String, new_status: String) -> void:
	if not diplomacy_statuses.has(faction_a):
		diplomacy_statuses[faction_a] = {}
	if String(diplomacy_statuses[faction_a].get(faction_b, "neutral")) == new_status:
		return
	diplomacy_statuses[faction_a][faction_b] = new_status
	var gr = get_node_or_null("/root/GameRules")
	if gr:
		gr.diplomacy_status_changed.emit(faction_a, faction_b, new_status)

func get_display_status(faction_a: String, faction_b: String) -> String:
	# Visible status: treaty states win; "Hostile" is derived from opinion alone.
	var st: String = get_diplomacy_status(faction_a, faction_b)
	if st == "neutral":
		var gr = get_node_or_null("/root/GameRules")
		if gr and get_diplomacy_opinion(faction_a, faction_b) < float(gr.DIPLOMACY_CONFIG["hostile_threshold"]):
			return "hostile"
	return st

func is_diplomacy_pair_locked(faction_a: String, faction_b: String) -> bool:
	return diplomacy_locked_pairs.has(faction_a + "|" + faction_b)

func lock_diplomacy_opinion(faction_a: String, faction_b: String) -> void:
	diplomacy_locked_pairs[faction_a + "|" + faction_b] = true

func unlock_diplomacy_opinion(faction_a: String, faction_b: String) -> void:
	diplomacy_locked_pairs.erase(faction_a + "|" + faction_b)

func log_diplomacy_event(kind: String, text_val: String) -> void:
	diplomacy_event_log.append({"kind": kind, "text": text_val})
	while diplomacy_event_log.size() > DIPLOMACY_EVENT_LOG_CAP:
		diplomacy_event_log.pop_front()
	var gr = get_node_or_null("/root/GameRules")
	if gr:
		gr.diplomacy_event.emit(kind, text_val)

func faction_is_eliminated(faction: String) -> bool:
	# A faction with no owned countries is out of the game; the DiplomacyRule
	# cleans up its diplomatic ties on the next tick.
	for code in countries.keys():
		if countries[code]["owner"] == faction:
			return false
	return true

func cancel_trade_deals_between(faction_a: String, faction_b: String) -> bool:
	# War/sanctions/elimination kill trade deals between the pair (they are
	# permanent relationship markers, not timers). Returns true if any died.
	var removed := false
	var keep := []
	for deal in diplomacy_trade_deals:
		if (deal["from"] == faction_a and deal["to"] == faction_b) or (deal["from"] == faction_b and deal["to"] == faction_a):
			removed = true
			continue
		keep.append(deal)
	if removed:
		diplomacy_trade_deals = keep
		update_faction_incomes()
	return removed

func update_faction_incomes():
	for f in faction_incomes.keys():
		for res in faction_incomes[f].keys():
			faction_incomes[f][res] = 0.0
			
	var owned_provinces = {}
	var faction_troops = {}
	for code in countries.keys():
		var c = countries[code]
		var owner_key = c["owner"]
		if owner_key != "neutral" and faction_incomes.has(owner_key):
			owned_provinces[owner_key] = owned_provinces.get(owner_key, 0) + 1
			faction_troops[owner_key] = faction_troops.get(owner_key, 0) + c["army_strength"]
			
			# Base production for Coal, Iron, Oil
			var c_prod = c.get("coal_production", 0.0)
			var i_prod = c.get("iron_production", 0.0)
			var o_prod = c.get("oil_production", 0.0)
			
			# Apply industrialization multiplier aggregated from the country's regional factories
			# (each factory level adds +50% resource generation, summed across all regions).
			var ind_agg = get_country_building_levels(code)
			var multiplier = 1.0 + (ind_agg["industrial"] * 0.5)

			faction_incomes[owner_key]["coal"] += c_prod * multiplier
			faction_incomes[owner_key]["iron"] += i_prod * multiplier
			faction_incomes[owner_key]["oil"] += o_prod * multiplier
			
	# Set money income: base 1.0 per province per second, adjusted by coal bonus and troop maintenance
	for f in faction_incomes.keys():
		if f != "neutral" and owned_provinces.has(f):
			var base_income = owned_provinces[f] * 1.0
			
			var coal_bonus = 1.0
			if faction_stockpiles.has(f):
				var stockpile = faction_stockpiles[f]
				if stockpile["coal"] > 10.0:
					coal_bonus = 1.25
				elif stockpile["coal"] <= 0.0:
					coal_bonus = 0.5
					
			var money_earned = base_income * coal_bonus
			
			# Diplomacy modifiers (Milestone A1): active trade deals boost gross
			# money income (+10% each); sanctions cut it (-25%). Constants live in
			# GameRules.DIPLOMACY_CONFIG; skip cleanly when GameRules isn't loaded.
			var gr_diplo = get_node_or_null("/root/GameRules")
			if gr_diplo:
				var dcfg: Dictionary = gr_diplo.DIPLOMACY_CONFIG
				var deal_count = 0
				for deal in diplomacy_trade_deals:
					if deal["from"] == f or deal["to"] == f:
						deal_count += 1
				if deal_count > 0:
					money_earned *= 1.0 + float(dcfg["trade_income_bonus"]) * float(deal_count)
				var sanctioned = false
				for san_key in diplomacy_sanctions:
					if String(san_key).get_slice("|", 1) == f:
						sanctioned = true
						break
				if sanctioned:
					money_earned *= 1.0 - float(dcfg["sanctions_income_penalty"])
			
			# Troop and state maintenance rates
			var total_troops = faction_troops.get(f, 0)
			var maintenance_rate = 0.05
			var state_maint_rate = 0.2
			if get_node_or_null("/root/GameRules"):
				var gr = get_node("/root/GameRules")
				maintenance_rate = gr.TROOP_MAINTENANCE_COST / gr.GROWTH_INTERVAL
				if "STATE_MAINTENANCE_COST" in gr:
					state_maint_rate = gr.STATE_MAINTENANCE_COST / gr.GROWTH_INTERVAL
					
			var troop_maintenance = total_troops * maintenance_rate
			var state_maintenance = owned_provinces[f] * state_maint_rate
			
			faction_incomes[f]["money"] = money_earned - troop_maintenance - state_maintenance
			
	# Round incomes to 1 decimal place for UI neatness
	for f in faction_incomes.keys():
		for res in faction_incomes[f].keys():
			faction_incomes[f][res] = snapped(faction_incomes[f][res], 0.1)
			
	faction_province_counts = owned_provinces
	faction_troop_counts = faction_troops

func restore_base_countries() -> bool:
	var had_splits := false
	var split_codes: Array[String] = []
	for code in countries.keys():
		if "_" in code:
			split_codes.append(code)
	for code in split_codes:
		countries.erase(code)
		had_splits = true
	if had_splits:
		for code in _base_country_geometry.keys():
			if countries.has(code):
				var base: Dictionary = _base_country_geometry[code]
				countries[code]["polygons"] = (base["polygons"] as Array).duplicate()
				countries[code]["bounds"] = (base["bounds"] as Array).duplicate()
				countries[code]["center_2d"] = base["center_2d"]
	return had_splits

func clear_game_state():
	restore_base_countries()
	reset_diplomacy()
	# 1. Reset stockpiles to initial starting levels
	faction_stockpiles = {
		"player": {"money": 0.0, "coal": 100.0, "iron": 100.0, "oil": 50.0},
		"ai_red": {"money": 0.0, "coal": 100.0, "iron": 100.0, "oil": 50.0},
		"ai_green": {"money": 0.0, "coal": 100.0, "iron": 100.0, "oil": 50.0},
		"ai_yellow": {"money": 0.0, "coal": 100.0, "iron": 100.0, "oil": 50.0},
		"neutral": {"money": 0.0, "coal": 0.0, "iron": 0.0, "oil": 0.0}
	}
	
	# Reset faction names to default
	FACTIONS["player"]["name"] = "Player Faction"
	FACTIONS["ai_red"]["name"] = "Red Alliance"
	FACTIONS["ai_green"]["name"] = "Green Republic"
	FACTIONS["ai_yellow"]["name"] = "Yellow Empire"
	
	# 2. Reset regional building levels (buildings live on subnational regions now)
	for region_code in subnational_regions.keys():
		subnational_regions[region_code]["buildings"] = _make_empty_buildings()
	mark_buildings_dirty()

	# 3. Recalculate incomes
	update_faction_incomes()

func _get_cosmetic_stats(code: String, bounds_list: Array) -> Dictionary:
	var area = 0.0
	for b in bounds_list:
		area += b.size.x * b.size.y
	
	var hash_val = code.hash()
	var rng = RandomNumberGenerator.new()
	rng.seed = hash_val
	
	# Explicit major country stats (Population in millions, GDP in billions USD)
	var major_stats = {
		"USA": {"pop": 334.8, "gdp": 25462},
		"CHN": {"pop": 1412.0, "gdp": 17963},
		"IND": {"pop": 1417.0, "gdp": 3417},
		"JPN": {"pop": 125.1, "gdp": 4231},
		"DEU": {"pop": 84.3, "gdp": 4072},
		"GBR": {"pop": 67.3, "gdp": 3070},
		"FRA": {"pop": 67.9, "gdp": 2782},
		"ITA": {"pop": 58.9, "gdp": 2010},
		"BRA": {"pop": 215.3, "gdp": 1920},
		"RUS": {"pop": 146.1, "gdp": 2240},
		"CAN": {"pop": 38.9, "gdp": 2140},
		"AUS": {"pop": 26.0, "gdp": 1675},
		"KOR": {"pop": 51.7, "gdp": 1665},
		"MEX": {"pop": 127.5, "gdp": 1414},
		"ESP": {"pop": 47.6, "gdp": 1398},
		"IDN": {"pop": 275.5, "gdp": 1319},
		"SAU": {"pop": 36.4, "gdp": 1108},
		"TUR": {"pop": 85.3, "gdp": 1029},
		"NLD": {"pop": 17.7, "gdp": 991},
		"CHE": {"pop": 8.8, "gdp": 807},
		"POL": {"pop": 37.8, "gdp": 688},
		"SWE": {"pop": 10.5, "gdp": 585},
		"BEL": {"pop": 11.7, "gdp": 578},
		"ARG": {"pop": 46.2, "gdp": 632},
		"NOR": {"pop": 5.4, "gdp": 579},
		"AUT": {"pop": 9.0, "gdp": 471},
		"ZAF": {"pop": 60.6, "gdp": 405},
		"EGY": {"pop": 110.9, "gdp": 476},
		"COL": {"pop": 51.8, "gdp": 343},
		"PHL": {"pop": 115.6, "gdp": 404},
		"VNM": {"pop": 98.2, "gdp": 408},
		"NGA": {"pop": 218.5, "gdp": 477},
		"PAK": {"pop": 235.8, "gdp": 376},
		"IRN": {"pop": 88.5, "gdp": 385},
		"IRQ": {"pop": 44.5, "gdp": 264},
		"THA": {"pop": 71.7, "gdp": 495},
		"MYS": {"pop": 33.9, "gdp": 406},
		"SGP": {"pop": 5.6, "gdp": 466},
		"NZL": {"pop": 5.1, "gdp": 247},
		"GRL": {"pop": 0.056, "gdp": 3.0}
	}
	
	if major_stats.has(code):
		return {
			"population": major_stats[code]["pop"] * 1000000.0,
			"gdp": major_stats[code]["gdp"] * 1000000000.0
		}
	
	# Generate realistic fallback values based on area
	var density = rng.randf_range(10.0, 150.0)
	var gdp_per_cap = rng.randf_range(1000.0, 60000.0)
	
	var population = max(50000.0, area * density * 200000.0)
	population = population * rng.randf_range(0.5, 2.0)
	
	var gdp = population * gdp_per_cap
	
	if population > 200000000.0:
		population = rng.randf_range(100000000.0, 200000000.0)
		gdp = population * gdp_per_cap
		
	return {
		"population": round(population),
		"gdp": round(gdp)
	}

func calculate_centroid(polygons: Array) -> Vector2:
	if polygons.size() == 0:
		return Vector2.ZERO
	# Find the largest polygon to place the center (handles islands/multi-polygons nicely)
	var max_poly = polygons[0]
	for poly in polygons:
		if poly.size() > max_poly.size():
			max_poly = poly
			
	var sum = Vector2.ZERO
	for pt in max_poly:
		sum += pt
	return sum / max_poly.size()

func get_country_at(lon: float, lat: float) -> String:
	var point = Vector2(lon, lat)
	for code in countries.keys():
		var c = countries[code]
		var bounds_list = c.get("bounds", [])
		var polys = c["polygons"]
		for i in range(polys.size()):
			# Fast path bounding box check
			if i < bounds_list.size():
				if not bounds_list[i].has_point(point):
					continue
			if Geometry2D.is_point_in_polygon(point, polys[i]):
				return code
	return ""

# --- Version 1.0: Save / Load Campaign System ---

func get_game_metadata() -> Dictionary:
	var player_countries = 0
	var player_troops = 0
	for code in countries.keys():
		var c = countries[code]
		if c["owner"] == MultiplayerManager.local_faction:
			player_countries += 1
			player_troops += c["army_strength"]
			
	var scenario_name = "Standard"
			
	var datetime = Time.get_datetime_dict_from_system()
	var time_str = "%04d-%02d-%02d %02d:%02d" % [datetime.year, datetime.month, datetime.day, datetime.hour, datetime.minute]
	
	return {
		"time": time_str,
		"scenario": scenario_name,
		"regions": player_countries,
		"troops": player_troops
	}

func get_save_slot_info(slot_idx: int) -> Dictionary:
	var file_path = "user://saves/slot_%d.json" % slot_idx
	if not FileAccess.file_exists(file_path):
		return {"empty": true}
		
	var file = FileAccess.open(file_path, FileAccess.READ)
	if not file:
		return {"empty": true}
		
	var content = file.get_as_text()
	file.close()
	
	var json = JSON.new()
	var error = json.parse(content)
	if error != OK:
		return {"empty": true}
		
	var data = json.get_data()
	var meta = data.get("metadata", {})
	if meta.is_empty():
		return {"empty": false, "time": "Unknown Date", "scenario": "Unknown", "regions": 0, "troops": 0}
		
	return {
		"empty": false,
		"time": meta.get("time", "Unknown Date"),
		"scenario": meta.get("scenario", "Unknown"),
		"regions": meta.get("regions", 0),
		"troops": meta.get("troops", 0)
	}

func save_game_to_slot(slot_idx: int) -> bool:
	var metadata = get_game_metadata()
	var game_rules = get_node_or_null("/root/GameRules")
	if not game_rules:
		return false
		
	var save_data = {
		"version": "1.0",
		"metadata": metadata,
		"difficulty": difficulty,
		"blitzkrieg_mode": blitzkrieg_mode,
		"auto_2d_on_scroll": auto_2d_on_scroll,
		"show_troop_labels": show_troop_labels,
		"current_phase": current_phase,
		"growth_timer": game_rules.growth_timer,
		"ai_decision_timer": game_rules.ai_decision_timer,
		"money_tick_timer": game_rules.money_tick_timer,
		"faction_stockpiles": faction_stockpiles,
		"diplomacy": {
			"opinions": diplomacy_opinions,
			"statuses": diplomacy_statuses,
			"aggression": diplomacy_aggression,
			"trade_deals": diplomacy_trade_deals,
			"sanctions": diplomacy_sanctions,
			"pending_proposals": diplomacy_pending_proposals,
			"event_log": diplomacy_event_log,
			"coalitions": diplomacy_coalitions,
			"locked_pairs": diplomacy_locked_pairs
		},
		"countries": {},
		"subnational_buildings": {},
		"active_operations": game_rules.active_operations
	}
	
	var main = get_tree().current_scene
	if main:
		if "current_scenario" in main:
			save_data["scenario"] = main.current_scenario
		if "game_speed" in main:
			save_data["game_speed"] = main.game_speed
		
	for code in countries.keys():
		var c = countries[code]
		save_data["countries"][code] = {
			"owner": c["owner"],
			"army_strength": c["army_strength"],
			"cooldown": game_rules.get_cooldown_time(code),
			"money_production": c.get("money_production", 0.1),
			"coal_production": c.get("coal_production", 1.0),
			"iron_production": c.get("iron_production", 1.0),
			"oil_production": c.get("oil_production", 0.5)
		}

	# Persist regional buildings (only regions that actually have something built)
	for region_code in subnational_regions.keys():
		var b = subnational_regions[region_code].get("buildings", {})
		var has_build := false
		for key in BUILDING_KEYS:
			if b.get(key, 0.0) > 0.0:
				has_build = true
				break
		if has_build:
			save_data["subnational_buildings"][region_code] = {
				"fortification": b.get("fortification", 0.0),
				"industrial": b.get("industrial", 0.0),
				"radar": b.get("radar", 0.0),
				"logistics": b.get("logistics", 0.0)
			}

	var dir = DirAccess.open("user://")
	if not dir.dir_exists("saves"):
		dir.make_dir("saves")
		
	var file_path = "user://saves/slot_%d.json" % slot_idx
	var file = FileAccess.open(file_path, FileAccess.WRITE)
	if not file:
		return false
		
	var json_string = JSON.stringify(save_data)
	file.store_string(json_string)
	file.close()
	return true

func load_game_from_slot(slot_idx: int) -> bool:
	var file_path = "user://saves/slot_%d.json" % slot_idx
	if not FileAccess.file_exists(file_path):
		return false
		
	var file = FileAccess.open(file_path, FileAccess.READ)
	if not file:
		return false
		
	var content = file.get_as_text()
	file.close()
	
	var json = JSON.new()
	var error = json.parse(content)
	if error != OK:
		return false
		
	var save_data = json.get_data()
	var game_rules = get_node_or_null("/root/GameRules")
	if not game_rules:
		return false
		
	# 1. Clear current active operations, cooldowns, and split-country leftovers
	game_rules.clear_rules_state()
	restore_base_countries()
	
	# 2. Restore settings
	difficulty = save_data.get("difficulty", "normal")
	blitzkrieg_mode = save_data.get("blitzkrieg_mode", false)
	auto_2d_on_scroll = save_data.get("auto_2d_on_scroll", true)
	show_troop_labels = save_data.get("show_troop_labels", "3d")
	current_phase = save_data.get("current_phase", "playing")
	
	game_rules.growth_timer = save_data.get("growth_timer", 0.0)
	game_rules.ai_decision_timer = save_data.get("ai_decision_timer", 0.0)
	game_rules.money_tick_timer = save_data.get("money_tick_timer", 0.0)
	
	# 3. Restore main properties
	var main = get_tree().current_scene
	if main:
		if "current_scenario" in main:
			main.current_scenario = save_data.get("scenario", "standard")
		if "game_speed" in main:
			main.game_speed = save_data.get("game_speed", 1.0)
		
	# 4. Restore country owners and strengths
	var countries_data = save_data.get("countries", {})
	for code in countries_data.keys():
		if countries.has(code):
			var c = countries[code]
			var c_data = countries_data[code]
			c["owner"] = c_data["owner"]
			c["army_strength"] = c_data["army_strength"]

			c["money_production"] = c_data.get("money_production", c["money_production"])
			c["coal_production"] = c_data.get("coal_production", c["coal_production"])
			c["iron_production"] = c_data.get("iron_production", c["iron_production"])
			c["oil_production"] = c_data.get("oil_production", c["oil_production"])

			var cd = c_data.get("cooldown", 0.0)
			if cd > 0.0:
				game_rules.set_cooldown(code, cd)

	# 4.2 Restore regional buildings
	var regions_buildings_data = save_data.get("subnational_buildings", {})
	for region_code in regions_buildings_data.keys():
		if subnational_regions.has(region_code):
			var rb = regions_buildings_data[region_code]
			var region_buildings = subnational_regions[region_code].get("buildings", _make_empty_buildings())
			for key in BUILDING_KEYS:
				region_buildings[key] = float(rb.get(key, 0.0))

	# 4.3 Migrate legacy country-level buildings (pre-regional saves) into the country's primary region
	for code in countries_data.keys():
		if not countries.has(code):
			continue
		var c_data = countries_data[code]
		var legacy_fort = float(c_data.get("fortification_level", 0.0))
		var legacy_ind = float(c_data.get("industrial_level", 0.0))
		var legacy_radar = float(c_data.get("radar_level", 0.0))
		var legacy_log = float(c_data.get("logistics_level", 0.0))
		if legacy_fort <= 0.0 and legacy_ind <= 0.0 and legacy_radar <= 0.0 and legacy_log <= 0.0:
			continue
		var primary_region = resolve_build_target(code)
		if primary_region == "":
			continue
		var target_buildings = get_region_buildings(primary_region)
		if target_buildings.is_empty():
			continue
		# Only migrate when the region has nothing built yet (genuinely old-format save)
		var region_has_build := false
		for key in BUILDING_KEYS:
			if target_buildings.get(key, 0.0) > 0.0:
				region_has_build = true
				break
		if region_has_build:
			continue
		target_buildings["fortification"] = legacy_fort
		target_buildings["industrial"] = legacy_ind
		target_buildings["radar"] = legacy_radar
		target_buildings["logistics"] = legacy_log

	mark_buildings_dirty()

	# 4.5 Restore faction stockpiles
	faction_stockpiles = save_data.get("faction_stockpiles", faction_stockpiles)
				
	# 4.6 Restore diplomacy state (Milestone A1). Legacy saves without the
	# block fall back to a fresh engine — every pair Neutral at 0 opinion.
	reset_diplomacy()
	var diplo_data: Dictionary = save_data.get("diplomacy", {})
	if not diplo_data.is_empty():
		if diplo_data.has("opinions"):
			diplomacy_opinions = diplo_data["opinions"]
		if diplo_data.has("statuses"):
			diplomacy_statuses = diplo_data["statuses"]
		if diplo_data.has("aggression"):
			diplomacy_aggression = diplo_data["aggression"]
		if diplo_data.has("trade_deals"):
			diplomacy_trade_deals = diplo_data["trade_deals"]
		if diplo_data.has("sanctions"):
			diplomacy_sanctions = diplo_data["sanctions"]
		if diplo_data.has("pending_proposals"):
			diplomacy_pending_proposals = diplo_data["pending_proposals"]
		if diplo_data.has("event_log"):
			diplomacy_event_log = diplo_data["event_log"]
		if diplo_data.has("coalitions"):
			diplomacy_coalitions = diplo_data["coalitions"]
		if diplo_data.has("locked_pairs"):
			diplomacy_locked_pairs = diplo_data["locked_pairs"]
		# Ensure every faction pair exists even if the save predates a row.
		for a in DIPLOMACY_FACTIONS:
			if not diplomacy_opinions.has(a):
				diplomacy_opinions[a] = {}
			if not diplomacy_statuses.has(a):
				diplomacy_statuses[a] = {}
			if not diplomacy_aggression.has(a):
				diplomacy_aggression[a] = 0.0
			for b in DIPLOMACY_FACTIONS:
				if not diplomacy_opinions[a].has(b):
					diplomacy_opinions[a][b] = 0.0
				if not diplomacy_statuses[a].has(b):
					diplomacy_statuses[a][b] = "neutral"
	update_faction_incomes()
				
	# 5. Restore active operations & invalidate vision cache for restored radar/owners
	game_rules.active_operations = save_data.get("active_operations", [])
	game_rules.invalidate_vision_cache()
	
	# 6. Trigger main visual updates
	if main and main.has_method("on_game_loaded"):
		main.on_game_loaded()
		
	return true

func delete_save_slot(slot_idx: int) -> bool:
	var file_path = "user://saves/slot_%d.json" % slot_idx
	if not FileAccess.file_exists(file_path):
		return false
		
	var dir = DirAccess.open("user://saves")
	if dir:
		dir.remove("slot_%d.json" % slot_idx)
		return true
	return false

# --- Achievements System ---

const ACHIEVEMENTS_PATH = "user://achievements.cfg"

# Dictionary of achievements: id -> { title, description, unlocked }
var achievements = {
	"first_conquest": {
		"title": "First Conquest",
		"description": "Capture your first territory.",
		"unlocked": false
	},
	"rising_power": {
		"title": "Rising Power",
		"description": "Conquer 5 territories in a single campaign.",
		"unlocked": false
	},
	"continental_power": {
		"title": "Continental Power",
		"description": "Conquer 50 territories in a single campaign.",
		"unlocked": false
	},
	"blitzkrieg_win": {
		"title": "Lightning Strike",
		"description": "Win a battle in Blitzkrieg Mode.",
		"unlocked": false
	},
	"world_conqueror": {
		"title": "World Conqueror",
		"description": "Achieve total world domination (conquer all 201 countries).",
		"unlocked": false
	},
	"entrenched_fortress": {
		"title": "Entrenched Fortress",
		"description": "Successfully defend an entrenched region.",
		"unlocked": false
	}
}

signal achievement_unlocked(id: String, info: Dictionary)

func load_achievements():
	var cfg = ConfigFile.new()
	if cfg.load(ACHIEVEMENTS_PATH) == OK:
		for id in achievements.keys():
			achievements[id]["unlocked"] = cfg.get_value("achievements", id, false)

func save_achievements():
	var cfg = ConfigFile.new()
	for id in achievements.keys():
		cfg.set_value("achievements", id, achievements[id]["unlocked"])
	cfg.save(ACHIEVEMENTS_PATH)

func unlock_achievement(id: String):
	if achievements.has(id) and not achievements[id]["unlocked"]:
		achievements[id]["unlocked"] = true
		save_achievements()
		achievement_unlocked.emit(id, achievements[id])
