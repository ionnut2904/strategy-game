extends SceneTree
## Core game-logic test suite — the "most important parts" not yet covered by a probe.
##
## Sections:
##   1. Loading / data structure — 201 countries, 1086 subnational regions, 174 capitals,
##      5 factions, every country's required fields + valid owner, subnational parent index.
##   2. Adjacency graph — neighbor cache loaded (201), get_neighbors returns only known
##      country codes and never the country itself, are_neighbors agrees with membership.
##   3. Coordinate lookup — get_country_at maps interior centroids back to the right country;
##      open-ocean points return "".
##   4. Combat validation — validate_attack gating: phase, ownership, cooldown, neighbor,
##      troop minimum, and the 200-troop reinforcement cap (every rejection message).
##   5. Cooldowns — set_cooldown / is_on_cooldown / get_cooldown_time round-trip.
##   6. Economy — update_faction_incomes derives province/troop counts + resource income from
##      owned countries; get_mobilize_cost matches its formula.
##
## NOT covered here (already have dedicated probes):
##   - Regional buildings, aggregation, caps, defense multiplier, save/load: tools/diag_regional_buildings.gd
##   - Render-performance fixes: diag_globe_cache_verify / diag_subnational_*_verify / diag_split_cleanup_fix
##
## Run: godot --headless --path new-game-project --log-file out.log -s res://tools/test_game_core.gd
## Prints TESTCORE_PASS or TESTCORE_FAIL (exit 0 / 1).

# D16 Checkpoint 2 locked region count (authoritative dataset + hooks).
const EXPECTED_REGIONS := 1086

var _frames := 0
var _failures := 0
var _gs: Node = null
var _gr: Node = null

func _initialize() -> void:
	print("TESTCORE_START")

func _process(_delta: float) -> bool:
	_frames += 1
	if _gs == null:
		_gs = root.get_node_or_null("GameState")
		if _gs == null or _gs.get("countries").is_empty():
			return false
		_gr = root.get_node_or_null("GameRules")
		if _gr == null:
			_failures += 1
			print("FAIL  GameRules autoload missing")
			_finish()
			return true
		_run_all()
		_finish()
		return true
	return false

func _check(label: String, cond: bool) -> void:
	if cond:
		print("PASS  ", label)
	else:
		_failures += 1
		print("FAIL  ", label)

func _finish() -> void:
	print("TESTCORE_", "PASS" if _failures == 0 else "FAIL", " failures=", _failures)
	quit(0 if _failures == 0 else 1)

func _run_all() -> void:
	_test_loading()
	_test_adjacency()
	_test_coordinate_lookup()
	_test_combat_validation()
	_test_cooldowns()
	_test_economy()

# --- 1. Loading / data structure ---
func _test_loading() -> void:
	print("--- Loading / structure ---")
	var countries: Dictionary = _gs.get("countries")
	var regions: Dictionary = _gs.get("subnational_regions")
	var capitals: Dictionary = _gs.get("capital_cities")
	var factions: Dictionary = _gs.get("FACTIONS")
	_check("201 countries loaded", countries.size() == 201)
	_check("1086 subnational regions loaded", regions.size() == EXPECTED_REGIONS)
	_check("174 capital cities loaded", capitals.size() == 174)
	_check("5 factions defined", factions.size() == 5)
	_check("factions are player/neutral/ai_red/ai_green/ai_yellow",
		factions.has("player") and factions.has("neutral") and factions.has("ai_red")
		and factions.has("ai_green") and factions.has("ai_yellow"))

	var fields_ok := true
	var owner_ok := true
	for code in countries.keys():
		var c: Dictionary = countries[code]
		for field in ["owner", "army_strength", "polygons", "bounds", "center_2d", "population"]:
			if not c.has(field):
				fields_ok = false
		if not factions.has(String(c.get("owner", ""))):
			owner_ok = false
	_check("every country has owner/army_strength/polygons/bounds/center_2d/population", fields_ok)
	_check("every country owner is a known faction", owner_ok)

	# Subnational parent index must agree with each region's parent_country
	var by_parent: Dictionary = _gs.get("subnational_by_parent")
	var parent_ok := true
	var indexed := 0
	for parent in by_parent.keys():
		for rc in by_parent[parent]:
			indexed += 1
			if not regions.has(rc) or String(regions[rc].get("parent_country", "")) != String(parent):
				parent_ok = false
	_check("subnational_by_parent matches region parent_country (" + str(indexed) + " indexed)", parent_ok and indexed == regions.size())

# --- 2. Adjacency graph ---
func _test_adjacency() -> void:
	print("--- Adjacency graph ---")
	var nc: Dictionary = _gr.get("neighbor_cache")
	_check("neighbor cache has 201 entries", nc.size() == 201)
	var countries: Dictionary = _gs.get("countries")
	var valid_codes := true
	var no_self := true
	var consistent := true
	for code in countries.keys():
		var neighbors: Array = _gr.call("get_neighbors", code)
		if neighbors.has(code):
			no_self = false
		for n in neighbors:
			if not countries.has(n):
				valid_codes = false
			if not bool(_gr.call("are_neighbors", code, n)):
				consistent = false
	_check("get_neighbors returns only known country codes", valid_codes)
	_check("get_neighbors never returns the country itself", no_self)
	_check("are_neighbors agrees with get_neighbors membership", consistent)
	# A concrete pair: first country with neighbors, and one of its neighbors
	var src := ""
	for code in countries.keys():
		var nb: Array = _gr.call("get_neighbors", code)
		if nb.size() > 0:
			src = code
			break
	_check("at least one country has neighbors", src != "")
	if src != "":
		var nb2: Array = _gr.call("get_neighbors", src)
		var first := String(nb2[0])
		_check("are_neighbors(" + src + ", " + first + ") is true", bool(_gr.call("are_neighbors", src, first)))

# --- 3. Coordinate lookup ---
func _test_coordinate_lookup() -> void:
	print("--- Coordinate lookup (get_country_at) ---")
	var countries: Dictionary = _gs.get("countries")
	for code in ["USA", "BRA", "AUS", "RUS"]:
		if not countries.has(code):
			_check("country " + code + " exists", false)
			continue
		var c: Dictionary = countries[code]
		var center: Vector2 = c["center_2d"]
		var hit := String(_gs.call("get_country_at", center.x, center.y))
		_check("get_country_at(centroid " + code + ") == " + code, hit == code)
	_check("open ocean (0,0) maps to no country", String(_gs.call("get_country_at", 0.0, 0.0)) == "")
	_check("open ocean (-30,-30) maps to no country", String(_gs.call("get_country_at", -30.0, -30.0)) == "")

# --- 4. Combat validation ---
func _test_combat_validation() -> void:
	print("--- Combat validation (validate_attack) ---")
	var countries: Dictionary = _gs.get("countries")
	var source := ""
	for code in countries.keys():
		var nb: Array = _gr.call("get_neighbors", code)
		if nb.size() > 0:
			source = code
			break
	_check("found a source country with neighbors", source != "")
	if source == "":
		return
	var neighbors: Array = _gr.call("get_neighbors", source)
	var target := ""
	for n in neighbors:
		if countries.has(n) and String(n) != source:
			target = String(n)
			break
	_check("found a neighbor target", target != "")
	var far := ""
	for code in countries.keys():
		if String(code) != source and not neighbors.has(code):
			far = String(code)
			break

	_gs.set("current_phase", "playing")
	countries[source]["owner"] = "player"
	countries[source]["army_strength"] = 10

	_check("valid conquest of a neutral neighbor returns empty",
		String(_gr.call("validate_attack", source, target)) == "")
	_check("attack on a non-neighbor is rejected",
		String(_gr.call("validate_attack", source, far)) == "Regions are not neighbors.")

	countries[source]["owner"] = "neutral"
	_check("attack from a non-player source is rejected",
		String(_gr.call("validate_attack", source, target)) == "You do not own the source region.")
	countries[source]["owner"] = "player"

	countries[source]["army_strength"] = 1
	_check("attack with <= 1 troops is rejected",
		String(_gr.call("validate_attack", source, target)) == "Not enough troops to attack.")
	countries[source]["army_strength"] = 10

	_gr.call("set_cooldown", source, 5.0)
	_check("attack from a source on cooldown is rejected",
		String(_gr.call("validate_attack", source, target)) == "Source region is on cooldown.")
	var cds: Dictionary = _gr.get("cooldowns")
	cds.erase(source)

	_gs.set("current_phase", "menu")
	_check("attack outside the playing phase is rejected",
		String(_gr.call("validate_attack", source, target)) == "Game is not in progress.")
	_gs.set("current_phase", "playing")

	# Reinforcement into an own region: valid under the cap, refused at 200
	countries[target]["owner"] = "player"
	countries[target]["army_strength"] = 50
	_check("reinforcement into an own region is valid",
		String(_gr.call("validate_attack", source, target)) == "")
	countries[target]["army_strength"] = 200
	_check("reinforcement at the 200-troop cap is refused",
		String(_gr.call("validate_attack", source, target)) == "Target region is already at maximum capacity (200 troops).")

# --- 5. Cooldowns ---
func _test_cooldowns() -> void:
	print("--- Cooldowns ---")
	var countries: Dictionary = _gs.get("countries")
	var code := String(countries.keys()[0])
	var cds: Dictionary = _gr.get("cooldowns")
	cds.erase(code)
	_check("is_on_cooldown false before set", not bool(_gr.call("is_on_cooldown", code)))
	_gr.call("set_cooldown", code, 7.5)
	_check("is_on_cooldown true after set_cooldown", bool(_gr.call("is_on_cooldown", code)))
	_check("get_cooldown_time == 7.5", float(_gr.call("get_cooldown_time", code)) == 7.5)
	cds.erase(code)
	_check("is_on_cooldown false after erase", not bool(_gr.call("is_on_cooldown", code)))

# --- 6. Economy ---
func _test_economy() -> void:
	print("--- Economy ---")
	var countries: Dictionary = _gs.get("countries")
	# Clean slate: reset every owner, then hand exactly three countries to the player
	for code in countries.keys():
		countries[code]["owner"] = "neutral"
	var expected_troops := 0
	var owned := 0
	# Real endowments (B1): pick countries that actually produce all three resources.
	for code in ["USA", "CHN", "AUS"]:
		countries[code]["owner"] = "player"
		expected_troops += int(countries[code]["army_strength"])
		owned += 1
	_gs.call("update_faction_incomes")
	_check("faction_province_counts player == 3", int(_gs.get("faction_province_counts").get("player", 0)) == 3)
	_check("faction_troop_counts player == sum of owned armies",
		int(_gs.get("faction_troop_counts").get("player", 0)) == expected_troops)
	var incomes: Dictionary = _gs.get("faction_incomes")
	_check("player coal income > 0", float(incomes["player"]["coal"]) > 0.0)
	_check("player iron income > 0", float(incomes["player"]["iron"]) > 0.0)
	_check("player oil income > 0", float(incomes["player"]["oil"]) > 0.0)
	# Mobilize cost = base 50 + (provinces - 1) * 5; three countries (< 500 troops) add no army penalty
	_check("get_mobilize_cost(player) == 60 for 3 provinces", int(_gr.call("get_mobilize_cost", "player")) == 60)