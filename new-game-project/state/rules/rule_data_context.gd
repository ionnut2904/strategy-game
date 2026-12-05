class_name RuleDataContext
extends RefCounted

var _countries: Dictionary
var _stockpiles: Dictionary
var _incomes: Dictionary
var _cooldowns: Dictionary
var _entrenched: Dictionary
var _operations: Array

# Cached metrics for single pass optimization
var faction_province_counts = {}
var faction_troop_counts = {}
var ai_eligible_sources = {}
var _ai_sources_computed = false

var active_dependencies: Array[String] = []

func _init(countries: Dictionary, stockpiles: Dictionary, incomes: Dictionary, cooldowns: Dictionary, entrenched: Dictionary, operations: Array):
	_countries = countries
	_stockpiles = stockpiles
	_incomes = incomes
	_cooldowns = cooldowns
	_entrenched = entrenched
	_operations = operations
	_precompute_metrics()

func _precompute_metrics():
	# Single pass over countries to populate province and troop count caches
	for code in _countries.keys():
		var c = _countries[code]
		var owner = c["owner"]
		if owner != "neutral":
			faction_province_counts[owner] = faction_province_counts.get(owner, 0) + 1
			faction_troop_counts[owner] = faction_troop_counts.get(owner, 0) + c["army_strength"]

func _check_dependency(dep: String) -> bool:
	if not dep in active_dependencies:
		push_error("Rule violation: Attempted to access '" + dep + "' without declaring it as a dependency.")
		return false
	return true

# Getters
func get_countries() -> Dictionary:
	if not _check_dependency("countries"):
		return {}
	return _countries

func get_stockpiles() -> Dictionary:
	if not _check_dependency("stockpiles"):
		return {}
	return _stockpiles

func get_incomes() -> Dictionary:
	if not _check_dependency("incomes"):
		return {}
	return _incomes

func get_cooldowns() -> Dictionary:
	if not _check_dependency("cooldowns"):
		return {}
	return _cooldowns

func get_entrenched() -> Dictionary:
	if not _check_dependency("entrenched"):
		return {}
	return _entrenched

func get_operations() -> Array:
	if not _check_dependency("operations"):
		return []
	return _operations

# Optimized getters for cached metrics
func get_faction_province_counts() -> Dictionary:
	if not _check_dependency("countries"):
		return {}
	return faction_province_counts

func get_faction_troop_counts() -> Dictionary:
	if not _check_dependency("countries"):
		return {}
	return faction_troop_counts

func get_ai_eligible_sources(faction: String) -> Array:
	if not _check_dependency("countries"):
		return []
		
	if not _ai_sources_computed:
		ai_eligible_sources.clear()
		var min_strength = GameRules.get_difficulty_setting("min_attack_strength", 15)
		for code in _countries.keys():
			var c = _countries[code]
			var owner = c["owner"]
			if owner != "neutral" and not MultiplayerManager.is_faction_human(owner):
				if not _cooldowns.has(code) and c["army_strength"] > min_strength:
					var neighbors = GameRules.get_neighbors(code)
					if not neighbors.is_empty():
						if not ai_eligible_sources.has(owner):
							ai_eligible_sources[owner] = []
						ai_eligible_sources[owner].append(c)
		_ai_sources_computed = true
		
	return ai_eligible_sources.get(faction, [])

# Mutation API
func set_cooldown(code: String, duration: float):
	if not _check_dependency("cooldowns"):
		return
	_cooldowns[code] = duration
	if GameRules:
		GameRules.cooldown_started.emit(code, duration)

func remove_cooldown(code: String) -> bool:
	if not _check_dependency("cooldowns"):
		return false
	var erased = _cooldowns.erase(code)
	if erased and GameRules:
		GameRules.cooldown_expired.emit(code)
	return erased

func set_entrenched(code: String, duration: float):
	if not _check_dependency("entrenched"):
		return
	_entrenched[code] = duration
	if GameRules:
		var mult = GameRules.get_defense_multiplier(code)
		GameRules.defense_multiplier_changed.emit(code, mult)

func remove_entrenched(code: String) -> bool:
	if not _check_dependency("entrenched"):
		return false
	var erased = _entrenched.erase(code)
	if erased and GameRules:
		var mult = GameRules.get_defense_multiplier(code)
		GameRules.defense_multiplier_changed.emit(code, mult)
	return erased

func modify_country_army_strength(code: String, delta_strength: int):
	if not _check_dependency("countries"):
		return
	if _countries.has(code):
		var old_strength = _countries[code]["army_strength"]
		var new_strength = max(1, old_strength + delta_strength)
		var actual_delta = new_strength - old_strength
		_countries[code]["army_strength"] = new_strength
		
		# Update cached troop counts
		var owner = _countries[code]["owner"]
		if owner != "neutral":
			faction_troop_counts[owner] = max(0, faction_troop_counts.get(owner, 0) + actual_delta)

func set_country_owner(code: String, new_owner: String):
	if not _check_dependency("countries"):
		return
	if _countries.has(code):
		var old_owner = _countries[code]["owner"]
		_countries[code]["owner"] = new_owner
		
		# Update cached province counts
		if old_owner != "neutral":
			faction_province_counts[old_owner] = max(0, faction_province_counts.get(old_owner, 0) - 1)
		if new_owner != "neutral":
			faction_province_counts[new_owner] = faction_province_counts.get(new_owner, 0) + 1
			
		# Update cached troop counts (transfer troops to new owner)
		var strength = _countries[code]["army_strength"]
		if old_owner != "neutral":
			faction_troop_counts[old_owner] = max(0, faction_troop_counts.get(old_owner, 0) - strength)
		if new_owner != "neutral":
			faction_troop_counts[new_owner] = faction_troop_counts.get(new_owner, 0) + strength
			
		GameState.update_faction_incomes()

func modify_stockpile(faction: String, resource: String, amount: float):
	if not _check_dependency("stockpiles"):
		return
	if _stockpiles.has(faction) and _stockpiles[faction].has(resource):
		_stockpiles[faction][resource] = max(0.0, _stockpiles[faction][resource] + amount)
		_stockpiles[faction][resource] = snapped(_stockpiles[faction][resource], 0.1)

func increment_fortification_level(code: String):
	if not _check_dependency("countries"):
		return
	if _countries.has(code):
		_countries[code]["fortification_level"] = _countries[code].get("fortification_level", 0.0) + 1.0

func increment_industrial_level(code: String):
	if not _check_dependency("countries"):
		return
	if _countries.has(code):
		_countries[code]["industrial_level"] = _countries[code].get("industrial_level", 0.0) + 1.0
		GameState.update_faction_incomes()

func add_operation(op: Dictionary):
	if not _check_dependency("operations"):
		return
	_operations.append(op)

func remove_operation(op: Dictionary):
	if not _check_dependency("operations"):
		return
	_operations.erase(op)
