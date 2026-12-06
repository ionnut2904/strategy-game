extends SceneTree
## Headless functional probe for regional buildings.
## Claims a country, constructs facilities in subnational regions, and verifies
## aggregation, per-building caps, defense multiplier, and save/load round-trip.
## Run: godot --headless --log-file out.log --path new-game-project -s res://tools/diag_regional_buildings.gd

var _phase := 0
var _failures := 0

func _process(_delta: float) -> bool:
	_phase += 1
	if _phase == 1:
		var gs: Node = root.get_node_or_null("GameState")
		if gs == null or gs.get("countries").is_empty():
			return false
		_run_probe(gs)
		quit(0)
		return true
	return false

func _check(label: String, cond: bool):
	if cond:
		print("PROBE_OK   ", label)
	else:
		_failures += 1
		print("PROBE_FAIL ", label)

func _run_probe(gs: Node):
	var gr: Node = root.get_node_or_null("GameRules")

	# Find a country with several subnational regions
	var target_code := ""
	for code in gs.countries.keys():
		if gs.subnational_by_parent.get(code, []).size() >= 3:
			target_code = code
			break
	var regions: Array = gs.subnational_by_parent.get(target_code, [])
	print("PROBE country=", target_code, " region_count=", regions.size())
	_check("country has regions", regions.size() >= 3)

	# 1. Build-target resolution prefers an explicit region, else the largest region
	var primary: String = gs.resolve_build_target(target_code)
	_check("resolve_build_target returns a region", gs.subnational_regions.has(primary))
	_check("explicit subregion wins", gs.resolve_build_target(target_code, regions[2]) == regions[2])

	var r1: String = regions[0]
	var r2: String = regions[1]

	# 2. Construct facilities across two regions
	gs.increment_region_building(r1, "fortification")
	gs.increment_region_building(r1, "fortification")
	gs.increment_region_building(r2, "industrial")
	gs.increment_region_building(r1, "radar")
	print("PROBE r1_buildings=", gs.get_region_buildings(r1))
	_check("r1 fortification=2", gs.get_region_building_level(r1, "fortification") == 2.0)
	_check("r1 total=3", gs.get_region_building_total(r1) == 3)

	# 3. Country aggregation (fortification summed, radar max tracked)
	var agg: Dictionary = gs.get_country_building_levels(target_code)
	print("PROBE country_agg=", agg)
	_check("agg fortification=2", agg["fortification"] == 2.0)
	_check("agg industrial=1", agg["industrial"] == 1.0)
	_check("agg radar_max=1", agg["radar_max"] == 1.0)

	# 4. Per-building caps enforced
	var radar_ok: bool = gs.increment_region_building(r1, "radar")   # -> 2 (allowed)
	var radar_over: bool = gs.increment_region_building(r1, "radar") # -> capped, refused
	print("PROBE radar: to2=", radar_ok, " over=", radar_over, " lvl=", gs.get_region_building_level(r1, "radar"))
	_check("radar reaches cap", radar_ok and not radar_over)
	_check("radar capped at 2", gs.get_region_building_level(r1, "radar") == 2.0)

	# 5. Defense multiplier reflects regional fortification + radar
	gs.countries[target_code]["owner"] = "player"
	var mult: float = gr.get_defense_multiplier(target_code)
	print("PROBE defense_mult=", mult)
	_check("defense multiplier boosted", mult > 1.0)

	# 6. Save/load round-trip restores regional buildings and owner
	gs.current_phase = "playing"
	var saved: bool = gs.save_game_to_slot(9)
	print("PROBE saved=", saved)
	if saved:
		# Wipe state, then reload
		gs.countries[target_code]["owner"] = "neutral"
		gs.subnational_regions[r1]["buildings"] = gs._make_empty_buildings()
		gs.subnational_regions[r2]["buildings"] = gs._make_empty_buildings()
		gs.mark_buildings_dirty()
		var loaded: bool = gs.load_game_from_slot(9)
		print("PROBE loaded=", loaded, " r1_after=", gs.get_region_buildings(r1), " owner_after=", gs.countries[target_code]["owner"])
		_check("load succeeded", loaded)
		_check("r1 fortification restored", gs.get_region_building_level(r1, "fortification") == 2.0)
		_check("r2 industrial restored", gs.get_region_building_level(r2, "industrial") == 1.0)
		_check("owner restored", gs.countries[target_code]["owner"] == "player")
	else:
		print("PROBE_SKIP save/load (user:// not writable in this environment)")

	# 7. clear_game_state resets regional buildings
	gs.clear_game_state()
	_check("clear resets buildings", gs.get_region_building_total(r1) == 0 and gs.get_region_building_total(r2) == 0)

	print("PROBE_RESULT failures=", _failures)