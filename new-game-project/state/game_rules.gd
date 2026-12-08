extends Node

# Constant Game Rules Configuration
const ATTACK_COOLDOWN = 3.0
const CONQUER_COOLDOWN = 3.0
const DEFENDED_COOLDOWN = 3.0
const GROWTH_INTERVAL = 1.0
const GROWTH_AMOUNT = 5
const ATTACK_FORCE_RATIO = 0.5
const AI_ATTACK_FORCE_RATIO = 0.6
const AI_MIN_ATTACK_STRENGTH = 15
const AI_ATTACK_STRENGTH_ADVANTAGE = 5
const MAX_TROOPS = 200
const TROOP_MAINTENANCE_COST = 0.05
const STATE_MAINTENANCE_COST = 0.2
const AI_DECISION_INTERVAL = 0.4

# ─── B1 economy: population, manpower, endowments (D7/D8) ──────────────────
# All tuning lives here (AGENTS.md §6). Real population/endowment data comes
# from assets/world_stats.json; these constants turn it into per-second game
# rates and bound the manpower pool.
const TAX_PER_CAPITA_PER_SEC = 2.5e-8      # money/sec per person (40M ≈ 1.0/s)
const BASE_ADMIN_INCOME_PER_SEC = 0.5      # floor per owned country (microstates stay playable)
const OCCUPATION_EFFICIENCY = 0.6          # output of a country owned by a non-home faction
const INDUSTRY_TAX_BONUS = 0.3             # tax multiplier: 1 + 0.3 * industry_index
const RESOURCE_TOP_YIELD_PER_SEC = 10.0    # the world's top producer yields this much per second
const INDUSTRIAL_YIELD_BONUS = 0.5         # per factory level, same convention as before
const MANPOWER_PER_TROOP = 10000           # people represented by one troop unit
const MANPOWER_INITIAL_SHARE = 0.02        # recruitable share of population
const MANPOWER_MIN_POOL = 100000.0         # at least one full mobilize for microstates
const MANPOWER_REGEN_SHARE_PER_SEC = 1e-5  # population share regenerated per second
const MOBILIZE_TROOPS = 10                 # troops added by one mobilize action

const DIFFICULTY_CONFIG = {
	"easy": {
		"decision_interval": 0.8,
		"min_attack_strength": 20,
		"attack_advantage": 10,
		"aggression_chance": 0.5
	},
	"normal": {
		"decision_interval": 0.4,
		"min_attack_strength": 15,
		"attack_advantage": 5,
		"aggression_chance": 1.0
	},
	"hard": {
		"decision_interval": 0.2,
		"min_attack_strength": 10,
		"attack_advantage": 2,
		"aggression_chance": 1.0
	}
}

# ─── Diplomacy v1 tuning (Milestone A1) ─────────────────────────────────────
# All diplomacy numbers live here (AGENTS.md §6 — no magic numbers at call
# sites). Structural values (the -100..+100 opinion range, the faction list,
# the event-log cap) live in GameState; this dict is pure tuning.
const DIPLOMACY_CONFIG = {
	"opinion_drift_rate": 0.1,               # opinion/s every pair drifts toward 0 (slow — actions must be able to matter)
	"hostile_threshold": -50.0,              # derived "Hostile" display status below this
	"war_declaration_opinion": -60.0,        # AI declares war at/below this opinion
	"war_declaration_opinion_hit": -45.0,    # victim's opinion of the declarer (a declaration is itself aggression)
	"aggression_per_war_declaration": 15.0,  # declarer's aggression meter on a plain declaration
	"unprovoked_attack_opinion_hit": -20.0,  # victim -> attacker on a surprise attack
	"third_party_attack_opinion_hit": -5.0,  # every bystander -> attacker
	"ally_attack_opinion_hit": -40.0,        # attacking a NAP/allied partner (base)
	"nap_break_extra_hit": -15.0,            # extra on top for a broken NAP
	"allied_break_extra_hit": -20.0,         # extra on top for a broken alliance
	"pact_break_opinion_hit": -40.0,         # base hit when war is declared on a partner
	"aggression_per_unprovoked_attack": 15.0,
	"aggression_per_nap_break": 25.0,
	"aggression_per_allied_break": 40.0,
	"aggression_decay_rate": 1.0,            # meter/s back toward 0
	"coalition_aggression_threshold": 50.0,
	"coalition_opinion_bound": -20.0,        # factions below this opinion join a coalition
	"threat_scale": 400.0,                   # troop gap per threat point
	"threat_pressure_rate": 0.05,            # opinion/s per threat point (softened so donations can offset it)
	"threat_cap": 10.0,
	"shared_enemy_drift_rate": 0.15,         # opinion/s toward a common foe
	"shared_enemy_cap": 20.0,
	"donation_opinion_per_money": 0.05,      # +1 opinion per $20 sent
	"donation_opinion_cap": 25.0,
	"trade_income_bonus": 0.10,              # gross money income per active deal
	"trade_sign_opinion": 15.0,
	"nap_sign_opinion": 10.0,
	"alliance_sign_opinion": 20.0,
	"sanctions_income_penalty": 0.25,        # gross money income cut while sanctioned
	"sanctions_opinion_hit": -20.0,
	"ai_accept_nap_opinion": 20.0,
	"ai_accept_alliance_opinion": 40.0,
	"ai_accept_trade_opinion": 10.0,
	"ai_proposal_interval": 8.0,             # seconds between AI proposal waves
	"ai_proposal_chance": 0.15,              # per eligible AI pair per wave
	"ai_player_proposal_chance": 0.10,       # per eligible AI-vs-human pair per wave
	"ai_war_declaration_cooldown": 30.0,     # seconds between AI declarations
	"player_proposal_cooldown": 10.0,        # spam guard per player->AI pair
	# White peace (ends a war without conquest: status quo, back to Neutral)
	"white_peace_opinion_recovery": 5.0,     # both ways on signing — a small reconciliation
	"ai_accept_peace_opinion": 10.0,         # AI also accepts peace at/above this opinion (even when winning)
	"ai_peace_proposal_chance": 0.2,         # per losing AI faction per proposal wave
	"ai_peace_proposal_cooldown": 45.0,      # seconds between peace asks from the same AI pair
	"white_peace_retry_cooldown": 20.0       # spam guard per player->AI pair after a refusal
}

func get_difficulty_setting(key: String, default_value):
	var diff = "normal"
	if GameState and "difficulty" in GameState:
		diff = GameState.difficulty
	if DIFFICULTY_CONFIG.has(diff) and DIFFICULTY_CONFIG[diff].has(key):
		return DIFFICULTY_CONFIG[diff][key]
	return default_value

const BASE_DEFENSE_MULTIPLIER = 1.2
const ENTRENCHED_DEFENSE_MULTIPLIER = 1.5
const ENTRENCH_DURATION = 120.0

# Cooldown state storage: country_code -> remaining_cooldown (float)
var cooldowns = {}
# Entrenchment state storage: country_code -> remaining_entrench_duration (float)
var entrenched_countries = {}
var money_tick_timer = 0.0
var active_operations = []

# Neighbor Cache managed within the rules system
var neighbor_cache = {}
var compiled_neighbors_cache = {}
var vision_cache = {}
var vision_cache_dirty = true

func invalidate_vision_cache():
	vision_cache.clear()
	vision_cache_dirty = true

func invalidate_neighbors_cache():
	compiled_neighbors_cache.clear()
	invalidate_vision_cache()

# Signals for state changes
signal cooldown_expired(country_code)
signal cooldown_started(country_code, duration)
signal defense_multiplier_changed(country_code, new_multiplier)

# Diplomacy signals (Milestone A1)
signal diplomacy_status_changed(faction_a: String, faction_b: String, new_status: String)
signal diplomacy_proposal_received(proposal: Dictionary)
signal diplomacy_event(kind: String, text: String)

# The Rules Pipeline instance
var pipeline: RulesPipeline

const EconomyRuleScript = preload("res://state/rules/economy_rule.gd")
const AIDecisionRuleScript = preload("res://state/rules/ai_decision_rule.gd")
const DiplomacyRuleScript = preload("res://state/rules/diplomacy_rule.gd")

var growth_timer: float:
	get:
		if pipeline:
			var rule = pipeline.get_rule(EconomyRuleScript)
			if rule:
				return rule.growth_timer
		return 0.0
	set(value):
		if pipeline:
			var rule = pipeline.get_rule(EconomyRuleScript)
			if rule:
				rule.growth_timer = value

var ai_decision_timer: float:
	get:
		if pipeline:
			var rule = pipeline.get_rule(AIDecisionRuleScript)
			if rule:
				return rule.ai_decision_timer
		return 0.0
	set(value):
		if pipeline:
			var rule = pipeline.get_rule(AIDecisionRuleScript)
			if rule:
				rule.ai_decision_timer = value

func _ready():
	if GameState.countries.is_empty():
		await get_tree().process_frame
	build_neighbor_cache()
	pipeline = RulesPipeline.new()
	# B1: population/endowment rates need the tuning constants above, which are
	# only available once this autoload is ready. GameState called its first
	# income pass during its own _ready; refresh it with the real data now.
	GameState.initialize_b1_manpower()
	GameState.refresh_endowment_yields()
	GameState.update_faction_incomes()

func build_neighbor_cache():
	var start_time = Time.get_ticks_msec()
	neighbor_cache.clear()
	invalidate_neighbors_cache()
	
	var file_path = "res://assets/world_adjacency.json"
	if not FileAccess.file_exists(file_path):
		printerr("GameRules: world_adjacency.json not found!")
		return
		
	var file = FileAccess.open(file_path, FileAccess.READ)
	var content = file.get_as_text()
	file.close()
	
	var json = JSON.new()
	var error = json.parse(content)
	if error != OK:
		printerr("GameRules: Failed to parse world_adjacency.json: ", json.get_error_message())
		return
		
	var data = json.get_data()
	for code in data.keys():
		neighbor_cache[code] = []
		for neighbor_code in data[code]:
			neighbor_cache[code].append(neighbor_code)
				
	var end_time = Time.get_ticks_msec()
	print("GameRules: Neighbor cache loaded from JSON with ", neighbor_cache.size(), " entries in ", end_time - start_time, " ms.")

func is_on_cooldown(code: String) -> bool:
	return cooldowns.has(code)

func get_cooldown_time(code: String) -> float:
	return cooldowns.get(code, 0.0)

func set_cooldown(code: String, duration: float):
	cooldowns[code] = duration
	cooldown_started.emit(code, duration)

func clear_rules_state():
	cooldowns.clear()
	active_operations.clear()
	entrenched_countries.clear()
	money_tick_timer = 0.0
	invalidate_neighbors_cache()
	if pipeline:
		var econ = pipeline.get_rule(EconomyRuleScript)
		if econ:
			econ.growth_timer = 0.0
		var ai = pipeline.get_rule(AIDecisionRuleScript)
		if ai:
			ai.ai_decision_timer = 0.0
		var diplo = pipeline.get_rule(DiplomacyRuleScript)
		if diplo:
			diplo.reset_runtime_state()

## Rewrites active-operation references from a country code that is about to be erased (a split
## child merged back into its parent). Operations launched from a child store only {code, force}
## sources on the AI path, and paths/targets/staged waiting entries can name it too, so every
## reference must follow the territory into the parent — otherwise the next rules tick reads a
## deleted GameState.countries key (alpha.51: 'TWN_ai_red' at operations_rule.gd:35).
func remap_active_operation_country(old_code: String, new_code: String) -> void:
	if old_code == new_code:
		return
	for op in active_operations:
		if String(op.get("target_code", "")) == old_code:
			op["target_code"] = new_code

		var sources: Array = op.get("sources", [])
		for src in sources:
			if String(src.get("code", "")) == old_code:
				src["code"] = new_code
			var path: Array = src.get("path", [])
			for i in range(path.size()):
				if String(path[i]) == old_code:
					path[i] = new_code
		_dedupe_operation_sources(op)

		var waiting: Array = op.get("waiting_for_sources", [])
		if not waiting.is_empty():
			var remapped_waiting: Array = []
			for code in waiting:
				var mapped := new_code if String(code) == old_code else String(code)
				if not remapped_waiting.has(mapped):
					remapped_waiting.append(mapped)
			op["waiting_for_sources"] = remapped_waiting

## Merges source rows made identical by remap_active_operation_country() (the parent and its
## child can both be sources of a joint attack) so force accounting does not see duplicates.
func _dedupe_operation_sources(op: Dictionary) -> void:
	var sources: Array = op.get("sources", [])
	if sources.size() < 2:
		return
	var by_code := {}
	var deduped: Array = []
	for src in sources:
		var code := String(src.get("code", ""))
		if not by_code.has(code):
			by_code[code] = src
			deduped.append(src)
			continue
		var existing: Dictionary = by_code[code]
		existing["force"] = int(existing.get("force", 0)) + int(src.get("force", 0))
		if not existing.has("path") and src.has("path"):
			existing["path"] = src["path"]
	if deduped.size() != sources.size():
		op["sources"] = deduped

func are_neighbors(code1: String, code2: String) -> bool:
	return code2 in get_neighbors(code1)

func get_neighbors(code: String) -> Array:
	if compiled_neighbors_cache.has(code):
		return compiled_neighbors_cache[code]
		
	var list = []
	
	# 1. Base neighbors from cache
	var base_code = code
	var is_split = false
	if "_" in code:
		base_code = code.split("_")[0]
		is_split = true
		
	var cached = neighbor_cache.get(base_code, [])
	for n in cached:
		list.append(n)
		
	# 2. Add split relationships
	if is_split:
		# A split country always borders its parent
		if not list.has(base_code):
			list.append(base_code)
			
		# And it borders any other split countries from the same parent
		for other in GameState.countries.keys():
			if other != code and other.begins_with(base_code + "_"):
				if not list.has(other):
					list.append(other)
	else:
		# Parent country borders all its child splits
		for other in GameState.countries.keys():
			if other.begins_with(code + "_"):
				if not list.has(other):
					list.append(other)
					
	# 3. If neighbor N has child splits, we border those child splits too
	var extra = []
	for n in list:
		if not "_" in n:
			for other in GameState.countries.keys():
				if other.begins_with(n + "_") and not list.has(other) and not extra.has(other):
					extra.append(other)
	for e in extra:
		list.append(e)
		
	compiled_neighbors_cache[code] = list
	return list

# --- Fog of War & Radar Station Vision Intelligence ---

func get_visible_countries(faction_key: String) -> Dictionary:
	if not vision_cache_dirty and vision_cache.has(faction_key):
		return vision_cache[faction_key]
		
	var visible = {}
	var owned_codes = []
	
	for code in GameState.countries.keys():
		if GameState.countries[code]["owner"] == faction_key:
			visible[code] = true
			owned_codes.append(code)
			
	# 1. Base 1-hop border adjacency vision for all owned territories
	for code in owned_codes:
		for n in get_neighbors(code):
			visible[n] = true
			
	# 2. Radar Station Extended Vision (Lvl 1 = +2 borders, Lvl 2 = +3 borders)
	# Radar levels are regional; the country's strongest regional radar sets its vision range.
	for code in owned_codes:
		var radar_agg = GameState.get_country_building_levels(code)
		var radar_lvl = int(radar_agg.get("radar_max", 0.0))
		if radar_lvl > 0:
			var max_hops = 1 + radar_lvl # Lvl 1 = 2 hops, Lvl 2 = 3 hops
			var queue = [{"code": code, "hops": 0}]
			var visited = {code: true}
			while not queue.is_empty():
				var curr = queue.pop_front()
				var curr_code = curr["code"]
				var curr_hops = curr["hops"]
				visible[curr_code] = true
				if curr_hops < max_hops:
					for n in get_neighbors(curr_code):
						if not visited.has(n):
							visited[n] = true
							queue.append({"code": n, "hops": curr_hops + 1})
							
	vision_cache[faction_key] = visible
	vision_cache_dirty = false
	return visible

func is_country_visible(country_code: String, faction_key: String) -> bool:
	if GameState.current_phase == "menu" or GameState.current_phase == "starting_selection":
		return true
	var vis = get_visible_countries(faction_key)
	return vis.has(country_code)

# Finds the shortest path of friendly-owned regions connecting start_code to end_code.
func find_friendly_path(start_code: String, end_code: String, owner_faction: String) -> Array:
	if start_code == end_code:
		return [start_code]
		
	var queue = [[start_code]]
	var head = 0
	var visited = {start_code: true}
	
	while head < queue.size():
		var path = queue[head]
		head += 1
		var current = path[-1]
		
		if current == end_code:
			return path
			
		for neighbor in get_neighbors(current):
			if not visited.has(neighbor):
				var n_owner = GameState.countries[neighbor]["owner"]
				# Neighbor must be owned by the same faction, or be the final target
				if n_owner == owner_faction or neighbor == end_code:
					visited[neighbor] = true
					var new_path = path.duplicate()
					new_path.append(neighbor)
					queue.append(new_path)
					
	return []

func get_defense_multiplier(code: String) -> float:
	if not GameState.countries.has(code):
		return 1.0
	
	var target = GameState.countries[code]
	var target_owner = target["owner"]
	
	# Faction strategy: Yellow Empire has heavy defense (+25% bonus)
	var faction_bonus = 1.25 if target_owner == "ai_yellow" else 1.0
	
	# Fortification bonus (+0.5 per level), aggregated from the country's regional bunkers
	var building_agg = GameState.get_country_building_levels(code)
	var fort_lvl = building_agg.get("fortification", 0.0)
	var fort_bonus = fort_lvl * 0.5

	# Radar Station bonus (+0.2 per level), aggregated from the country's regional radars
	var radar_lvl = building_agg.get("radar", 0.0)
	var radar_bonus = radar_lvl * 0.2

	var total_def_bonus = fort_bonus + radar_bonus
	
	if entrenched_countries.has(code):
		return (ENTRENCHED_DEFENSE_MULTIPLIER + total_def_bonus) * faction_bonus
	
	if target_owner == "neutral":
		return (BASE_DEFENSE_MULTIPLIER + total_def_bonus) * faction_bonus
		
	# Check if under active attack (has active non-reinforcement operation targeting it)
	for op in active_operations:
		if op["target_code"] == code and not op.get("canceled", false) and not op["is_reinforcement"]:
			return (BASE_DEFENSE_MULTIPLIER + total_def_bonus) * faction_bonus
			
	return (1.0 + total_def_bonus) * faction_bonus

# Validates if an attack action request is allowed under the rules
func validate_attack(source_code: String, target_code: String) -> String:
	if GameState.current_phase != "playing" and GameState.current_phase != "waiting_for_first_move":
		return "Game is not in progress."
		
	if not GameState.countries.has(source_code) or not GameState.countries.has(target_code):
		return "Invalid region codes."
		
	var source = GameState.countries[source_code]
	var target = GameState.countries[target_code]
	
	if source["owner"] != "player":
		return "You do not own the source region."
		
	if is_on_cooldown(source_code):
		return "Source region is on cooldown."
		
	if is_on_cooldown(target_code) and target["owner"] != source["owner"]:
		return "Target region is on cooldown."
		
	if not are_neighbors(source_code, target_code):
		return "Regions are not neighbors."
		
	# Hybrid war rules (Milestone A1): faction-vs-faction attacks require a
	# declared war. Neutral countries remain free targets.
	if target["owner"] != source["owner"] and target["owner"] != "neutral":
		if not is_at_war(source["owner"], target["owner"]):
			return "Not at war with " + GameState.FACTIONS[target["owner"]]["name"] + " — declare war first."
		
	if source["army_strength"] <= 1:
		return "Not enough troops to attack."
		
	var is_reinf = (target["owner"] == source["owner"])
	if is_reinf and target["army_strength"] >= MAX_TROOPS:
		return "Target region is already at maximum capacity (%d troops)." % MAX_TROOPS
		
	return ""

# Resolves combat/reinforcement between regions (legacy / fallback)
func resolve_attack(source_code: String, target_code: String) -> Dictionary:
	# Convert single attack to operation format and run it
	var op = start_multi_operation([source_code], target_code)
	if op.is_empty():
		return {}
	return resolve_operation(op)

# Validates a multi-source attack action request
func validate_multi_attack(source_codes: Array, target_code: String) -> String:
	if GameState.current_phase != "playing" and GameState.current_phase != "waiting_for_first_move":
		return "Game is not in progress."
		
	if source_codes.is_empty():
		return "No source regions selected."
		
	if not GameState.countries.has(target_code):
		return "Invalid target region code."
		
	var target = GameState.countries[target_code]
	var first_src_code = source_codes[0]
	var attacker_faction = GameState.countries[first_src_code]["owner"]
	var is_reinforcement = (target["owner"] == attacker_faction)
	
	if is_on_cooldown(target_code) and not is_reinforcement:
		return "Target region is on cooldown."
		
	# Validate each source
	for src_code in source_codes:
		if not GameState.countries.has(src_code):
			return "Invalid source region code: " + src_code
		var source = GameState.countries[src_code]
		if source["owner"] != attacker_faction:
			return "All sources must belong to the same faction."
		if is_on_cooldown(src_code):
			return "Region " + source["name"] + " is on cooldown."
		if source["army_strength"] <= 1:
			return "Not enough troops in " + source["name"] + " (needs at least 2)."
			
	if is_reinforcement:
		if target["army_strength"] >= MAX_TROOPS:
			return "Target region is already at maximum capacity (%d troops)." % MAX_TROOPS
		for src_code in source_codes:
			var path = find_friendly_path(src_code, target_code, attacker_faction)
			if path.is_empty():
				return "No connected friendly path found from " + GameState.countries[src_code]["name"] + " to target."
	else:
		# Hybrid war rules (Milestone A1): faction-vs-faction attacks require a
		# declared war. Neutral countries remain free targets.
		var target_owner: String = target["owner"]
		if target_owner != "neutral" and not is_at_war(attacker_faction, target_owner):
			return "Not at war with " + GameState.FACTIONS[target_owner]["name"] + " — declare war first."
		var direct_sources = []
		var indirect_sources = []
		for src_code in source_codes:
			if are_neighbors(src_code, target_code):
				direct_sources.append(src_code)
			else:
				indirect_sources.append(src_code)
				
		if direct_sources.is_empty():
			return "None of the selected regions border " + target["name"] + "."
			
		for ind_code in indirect_sources:
			var borders_direct = false
			for dir_code in direct_sources:
				if are_neighbors(ind_code, dir_code):
					borders_direct = true
					break
			if not borders_direct:
				return "Region " + GameState.countries[ind_code]["name"] + " is not adjacent to any region bordering the target."
				
	return ""

func _deduct_source_troops(src_code: String, force: int) -> void:
	var source = GameState.countries[src_code]
	source["army_strength"] -= force
	var owner: String = source["owner"]
	if owner != "neutral" and GameState.faction_troop_counts.has(owner):
		GameState.faction_troop_counts[owner] = max(0, GameState.faction_troop_counts[owner] - force)

# Starts an overtime operation
func start_multi_operation(source_codes: Array, target_code: String) -> Dictionary:
	var target = GameState.countries[target_code]
	var first_source_owner = GameState.countries[source_codes[0]]["owner"]
	var is_reinforcement = (target["owner"] == first_source_owner)
	
	# Milestone A1: diplomacy reacts to every launched attack (defense pacts,
	# coalition scoring, aggression). Reinforcements carry no diplomatic weight.
	if not is_reinforcement:
		notify_attack_launched(first_source_owner, target["owner"], target_code)
	
	if is_reinforcement:
		var total_force = 0
		var sources_info = []
		var total_dist = 0.0
		
		for src_code in source_codes:
			var source = GameState.countries[src_code]
			var force = int(source["army_strength"] * ATTACK_FORCE_RATIO)
			_deduct_source_troops(src_code, force)
			set_cooldown(src_code, ATTACK_COOLDOWN)
			
			total_force += force
			var path = find_friendly_path(src_code, target_code, first_source_owner)
			
			sources_info.append({
				"code": src_code,
				"force": force,
				"path": path
			})
			
			var dist = 0.0
			for i in range(path.size() - 1):
				var p1 = GameState.countries[path[i]]["center_2d"]
				var p2 = GameState.countries[path[i+1]]["center_2d"]
				dist += p1.distance_to(p2)
			total_dist += dist
			
		var avg_dist = total_dist / source_codes.size()
		var duration = clamp(avg_dist / 8.0, 1.5, 6.0)
		
		if first_source_owner == "ai_green":
			duration *= 0.67
		
		var op = {
			"sources": sources_info,
			"target_code": target_code,
			"attacker_faction": first_source_owner,
			"defender_faction": target["owner"],
			"is_reinforcement": true,
			"total_force": total_force,
			"duration": duration,
			"progress": 0.0,
			"canceled": false
		}
		active_operations.append(op)
		return op
		
	else:
		var direct_sources = []
		var indirect_sources = []
		for src_code in source_codes:
			if are_neighbors(src_code, target_code):
				direct_sources.append(src_code)
			else:
				indirect_sources.append(src_code)
				
		var is_blitz = false
		if MultiplayerManager.is_faction_human(first_source_owner):
			is_blitz = GameState.blitzkrieg_mode
		elif first_source_owner == "ai_red":
			is_blitz = true
			
		if is_blitz:
			var total_force = 0
			var sources_info = []
			var total_dist = 0.0
			
			for src_code in direct_sources:
				var source = GameState.countries[src_code]
				var force = int(source["army_strength"] * ATTACK_FORCE_RATIO)
				_deduct_source_troops(src_code, force)
				set_cooldown(src_code, ATTACK_COOLDOWN)
				
				total_force += force
				sources_info.append({
					"code": src_code,
					"force": force,
					"path": [src_code, target_code]
				})
				
				var p1 = source["center_2d"]
				var p2 = target["center_2d"]
				total_dist += p1.distance_to(p2)
				
			for ind_code in indirect_sources:
				var best_dir = ""
				var min_strength = 999999
				for dir_code in direct_sources:
					if are_neighbors(ind_code, dir_code):
						var str_val = GameState.countries[dir_code]["army_strength"]
						if str_val < min_strength:
							min_strength = str_val
							best_dir = dir_code
							
				if best_dir != "":
					var source = GameState.countries[ind_code]
					var force = int(source["army_strength"] * ATTACK_FORCE_RATIO)
					_deduct_source_troops(ind_code, force)
					set_cooldown(ind_code, ATTACK_COOLDOWN)
					
					total_force += force
					sources_info.append({
						"code": ind_code,
						"force": force,
						"path": [ind_code, best_dir, target_code]
					})
					
					var p1 = source["center_2d"]
					var p2 = GameState.countries[best_dir]["center_2d"]
					var p3 = target["center_2d"]
					total_dist += p1.distance_to(p2) + p2.distance_to(p3)
					
			var multiplier = get_defense_multiplier(target_code)
			var effective_strength = ceil(target["army_strength"] * multiplier)
			var max_ratio = clamp(float(total_force) / float(effective_strength), 0.0, 1.0)
			
			var avg_dist = total_dist / source_codes.size()
			var base_duration = clamp(avg_dist / 8.0, 1.5, 5.0)
			var duration = clamp(base_duration * max_ratio, 1.5, 5.0)
			
			var attack_op = {
				"sources": sources_info,
				"target_code": target_code,
				"attacker_faction": first_source_owner,
				"defender_faction": target["owner"],
				"is_reinforcement": false,
				"total_force": total_force,
				"duration": duration,
				"progress": 0.0,
				"canceled": false,
				"is_staged": false,
				"waiting_for_sources": [],
				"max_ratio": max_ratio
			}
			active_operations.append(attack_op)
			defense_multiplier_changed.emit(target_code, get_defense_multiplier(target_code))
			return attack_op
			
		else:
			for ind_code in indirect_sources:
				var best_dir = ""
				var min_strength = 999999
				for dir_code in direct_sources:
					if are_neighbors(ind_code, dir_code):
						var str_val = GameState.countries[dir_code]["army_strength"]
						if str_val < min_strength:
							min_strength = str_val
							best_dir = dir_code
							
				if best_dir != "":
					var source = GameState.countries[ind_code]
					var force = int(source["army_strength"] * ATTACK_FORCE_RATIO)
					_deduct_source_troops(ind_code, force)
					set_cooldown(ind_code, ATTACK_COOLDOWN)
					
					var path = [ind_code, best_dir]
					var p1 = source["center_2d"]
					var p2 = GameState.countries[best_dir]["center_2d"]
					var dist = p1.distance_to(p2)
					var reinf_duration = clamp(dist / 8.0, 1.5, 4.0)
					
					var reinf_op = {
						"sources": [{
							"code": ind_code,
							"force": force,
							"path": path
						}],
						"target_code": best_dir,
						"attacker_faction": first_source_owner,
						"defender_faction": first_source_owner,
						"is_reinforcement": true,
						"total_force": force,
						"duration": reinf_duration,
						"progress": 0.0,
						"canceled": false
					}
					active_operations.append(reinf_op)
					
			var total_force = 0
			var sources_info = []
			var total_dist = 0.0
			for src_code in direct_sources:
				var source = GameState.countries[src_code]
				var force = int(source["army_strength"] * ATTACK_FORCE_RATIO)
				_deduct_source_troops(src_code, force)
				set_cooldown(src_code, ATTACK_COOLDOWN)
				
				total_force += force
				sources_info.append({
					"code": src_code,
					"force": force,
					"path": [src_code, target_code]
				})
				
				var p1 = source["center_2d"]
				var p2 = target["center_2d"]
				total_dist += p1.distance_to(p2)
				
			var multiplier = get_defense_multiplier(target_code)
			var effective_strength = ceil(target["army_strength"] * multiplier)
			var max_ratio = clamp(float(total_force) / float(effective_strength), 0.0, 1.0)
			
			var avg_dist = total_dist / direct_sources.size()
			var base_duration = clamp(avg_dist / 8.0, 1.5, 4.0)
			var duration = clamp(base_duration * max_ratio, 1.5, 4.0)
			
			var waiting_list = []
			for ind in indirect_sources:
				waiting_list.append(ind)
				
			var attack_op = {
				"sources": sources_info,
				"target_code": target_code,
				"attacker_faction": first_source_owner,
				"defender_faction": target["owner"],
				"is_reinforcement": false,
				"total_force": total_force,
				"duration": duration,
				"progress": 0.0,
				"canceled": false,
				"is_staged": not waiting_list.is_empty(),
				"waiting_for_sources": waiting_list,
				"max_ratio": max_ratio
			}
			active_operations.append(attack_op)
			
			defense_multiplier_changed.emit(target_code, get_defense_multiplier(target_code))
			return attack_op

# Compatibility wrapper for resolve_multi_attack
func resolve_multi_attack(source_codes: Array, target_code: String) -> Dictionary:
	var op = start_multi_operation(source_codes, target_code)
	if op.is_empty():
		return {}
	return resolve_operation(op)

# Compatibility wrapper for resolve_operation
func resolve_operation(op: Dictionary) -> Dictionary:
	var op_rule = pipeline.get_rule(preload("res://state/rules/operations_rule.gd"))
	if op_rule:
		var context = RuleDataContext.new(
			GameState.countries,
			GameState.faction_stockpiles,
			GameState.faction_incomes,
			cooldowns,
			entrenched_countries,
			active_operations
		)
		context.active_dependencies = op_rule.get_dependencies()
		return op_rule.resolve_operation(op, context)
	return {}

# ─── Diplomacy v1 action APIs (Milestone A1) ─────────────────────────────────
# Each API returns "" on success (the outcome is announced via the GameState
# event log / diplomacy_event signal) or a human-readable rejection message.
# `actor` defaults to the local faction; multiplayer passes the requesting
# peer's faction instead (server-side authority). Event log texts use faction
# names (not "you") so they stay correct for every synced client.

func get_diplomacy_rule():
	if pipeline:
		return pipeline.get_rule(DiplomacyRuleScript)
	return null

func is_at_war(faction_a: String, faction_b: String) -> bool:
	return GameState.get_diplomacy_status(faction_a, faction_b) == "war"

func get_military_leader() -> String:
	# Faction with the largest total army — the diplomacy AI refuses to ally it
	# (self-preservation, ROADMAP A1).
	var best_faction := ""
	var best_troops := -1
	for f in GameState.DIPLOMACY_FACTIONS:
		var troops := int(GameState.faction_troop_counts.get(f, 0))
		if troops > best_troops:
			best_troops = troops
			best_faction = f
	return best_faction

func pact_label(pact_type: String) -> String:
	match pact_type:
		"nap":
			return "Non-Aggression Pact"
		"alliance":
			return "Alliance"
		"trade":
			return "Trade Deal"
		"peace":
			return "White Peace"
	return pact_type

func has_trade_deal_between(faction_a: String, faction_b: String) -> bool:
	for deal in GameState.diplomacy_trade_deals:
		if (deal["from"] == faction_a and deal["to"] == faction_b) or (deal["from"] == faction_b and deal["to"] == faction_a):
			return true
	return false

func cancel_pending_proposals_between(faction_a: String, faction_b: String) -> void:
	var keep := []
	for p in GameState.diplomacy_pending_proposals:
		if (p["from"] == faction_a and p["to"] == faction_b) or (p["from"] == faction_b and p["to"] == faction_a):
			continue
		keep.append(p)
	GameState.diplomacy_pending_proposals = keep

func notify_attack_launched(attacker_faction: String, victim_faction: String, target_code: String) -> void:
	var rule = get_diplomacy_rule()
	if rule:
		rule.notify_attack_launched(attacker_faction, victim_faction, target_code)

func send_money(target_faction: String, amount: float, actor: String = "") -> String:
	var actor_faction: String = actor if actor != "" else MultiplayerManager.local_faction
	if GameState.current_phase != "playing":
		return "Game is not in progress."
	if not GameState.FACTIONS.has(target_faction) or target_faction == "neutral":
		return "Invalid faction."
	if target_faction == actor_faction:
		return "You cannot send money to yourself."
	if amount <= 0.0:
		return "Invalid amount."
	if GameState.faction_is_eliminated(actor_faction) or GameState.faction_is_eliminated(target_faction):
		return "That faction no longer exists."
	var stockpile: Dictionary = GameState.faction_stockpiles[actor_faction]
	if stockpile["money"] < amount:
		return "Not enough money."
	var context := RuleDataContext.new(
		GameState.countries, GameState.faction_stockpiles, GameState.faction_incomes,
		cooldowns, entrenched_countries, active_operations)
	context.active_dependencies = ["stockpiles"]
	context.modify_stockpile(actor_faction, "money", -amount)
	context.modify_stockpile(target_faction, "money", amount)
	var cfg: Dictionary = DIPLOMACY_CONFIG
	var opinion_gain: float = clampf(amount * cfg["donation_opinion_per_money"], 0.0, cfg["donation_opinion_cap"])
	GameState.adjust_diplomacy_opinion(target_faction, actor_faction, opinion_gain)
	GameState.log_diplomacy_event("donation", GameState.FACTIONS[actor_faction]["name"] + " sent $" + str(int(amount)) + " to " + GameState.FACTIONS[target_faction]["name"] + " (opinion +" + str(int(opinion_gain)) + ").")
	return ""

func propose_nap(target_faction: String, actor: String = "") -> String:
	return _propose_pact(target_faction, "nap", actor)

func propose_alliance(target_faction: String, actor: String = "") -> String:
	return _propose_pact(target_faction, "alliance", actor)

func propose_trade(target_faction: String, actor: String = "") -> String:
	return _propose_pact(target_faction, "trade", actor)

func _propose_pact(target_faction: String, pact_type: String, actor: String) -> String:
	var actor_faction: String = actor if actor != "" else MultiplayerManager.local_faction
	if GameState.current_phase != "playing" and GameState.current_phase != "waiting_for_first_move":
		return "Game is not in progress."
	if not GameState.FACTIONS.has(target_faction) or target_faction == "neutral":
		return "Invalid faction."
	if target_faction == actor_faction:
		return "You cannot propose this to yourself."
	if GameState.faction_is_eliminated(actor_faction) or GameState.faction_is_eliminated(target_faction):
		return "That faction no longer exists."
	var current_status: String = GameState.get_diplomacy_status(actor_faction, target_faction)
	if current_status == "war":
		return "You are at war with " + GameState.FACTIONS[target_faction]["name"] + "."
	if current_status == "nap" or current_status == "allied":
		return "You already have a pact with " + GameState.FACTIONS[target_faction]["name"] + "."
	if pact_type == "trade" and has_trade_deal_between(actor_faction, target_faction):
		return "You already have a trade deal with " + GameState.FACTIONS[target_faction]["name"] + "."
	var rule = get_diplomacy_rule()
	if rule == null:
		return "Diplomacy engine unavailable."
	# Spam guard: a declined proposal needs time before the same pair retries.
	var pair_key: String = actor_faction + "|" + target_faction
	if rule.proposal_cooldowns.has(pair_key):
		return "They need time to think — try again shortly."
	# Declines carry a reason (opinion band, leader rule, …) so the player
	# knows what to fix instead of guessing (2026-12-07 playtest feedback).
	var refusal: String = rule.acceptance_refusal_reason(target_faction, actor_faction, pact_type)
	if refusal != "":
		rule.proposal_cooldowns[pair_key] = DIPLOMACY_CONFIG["player_proposal_cooldown"]
		GameState.log_diplomacy_event("proposal_declined", GameState.FACTIONS[target_faction]["name"] + " declined " + GameState.FACTIONS[actor_faction]["name"] + "'s " + pact_label(pact_type) + " — " + refusal + ".")
		return ""
	rule.proposal_cooldowns[pair_key] = DIPLOMACY_CONFIG["player_proposal_cooldown"]
	rule.apply_signed_pact(actor_faction, target_faction, pact_type)
	return ""

# White peace (2026-12-07): ends a war without conquest — status quo, both
# sides back to Neutral, small opinion recovery. Player->AI resolves instantly
# with the same acceptance model the AI proposals use; refusals set a retry
# cooldown so the button can't be spammed.
func propose_white_peace(target_faction: String, actor: String = "") -> String:
	var actor_faction: String = actor if actor != "" else MultiplayerManager.local_faction
	if GameState.current_phase != "playing" and GameState.current_phase != "waiting_for_first_move":
		return "Game is not in progress."
	if not GameState.FACTIONS.has(target_faction) or target_faction == "neutral":
		return "Invalid faction."
	if target_faction == actor_faction:
		return "Invalid faction."
	if GameState.faction_is_eliminated(actor_faction) or GameState.faction_is_eliminated(target_faction):
		return "That faction no longer exists."
	if not is_at_war(actor_faction, target_faction):
		return "You are not at war with " + GameState.FACTIONS[target_faction]["name"] + "."
	var rule = get_diplomacy_rule()
	if rule == null:
		return "Diplomacy engine unavailable."
	var pair_key: String = actor_faction + "|" + target_faction
	if rule.proposal_cooldowns.has(pair_key):
		return "They need time to think — try again shortly."
	var refusal: String = rule.white_peace_refusal_reason(target_faction, actor_faction)
	rule.proposal_cooldowns[pair_key] = DIPLOMACY_CONFIG["white_peace_retry_cooldown"]
	if refusal != "":
		GameState.log_diplomacy_event("proposal_declined", GameState.FACTIONS[target_faction]["name"] + " refused " + GameState.FACTIONS[actor_faction]["name"] + "'s white peace — " + refusal + ".")
		return ""
	rule.apply_white_peace(actor_faction, target_faction)
	return ""

func declare_war(target_faction: String, actor: String = "") -> String:
	return declare_war_between(actor if actor != "" else MultiplayerManager.local_faction, target_faction)

func declare_war_between(declarer: String, target_faction: String) -> String:
	if GameState.current_phase != "playing" and GameState.current_phase != "waiting_for_first_move":
		return "Game is not in progress."
	if not GameState.FACTIONS.has(target_faction) or target_faction == "neutral":
		return "Invalid faction."
	if declarer == target_faction:
		return "Invalid faction."
	if GameState.faction_is_eliminated(declarer) or GameState.faction_is_eliminated(target_faction):
		return "That faction no longer exists."
	if is_at_war(declarer, target_faction):
		return "You are already at war with " + GameState.FACTIONS[target_faction]["name"] + "."
	var cfg: Dictionary = DIPLOMACY_CONFIG
	var declarer_name: String = GameState.FACTIONS[declarer]["name"]
	var target_name: String = GameState.FACTIONS[target_faction]["name"]
	var prior_status: String = GameState.get_diplomacy_status(declarer, target_faction)
	if prior_status == "nap" or prior_status == "allied":
		# Formal pact break: large opinion hit + aggression spike (ROADMAP A1).
		var hit: float = cfg["pact_break_opinion_hit"]
		hit += cfg["nap_break_extra_hit"] if prior_status == "nap" else cfg["allied_break_extra_hit"]
		GameState.adjust_diplomacy_opinion(target_faction, declarer, hit)
		var aggression_add: float = cfg["aggression_per_nap_break"] if prior_status == "nap" else cfg["aggression_per_allied_break"]
		GameState.diplomacy_aggression[declarer] = float(GameState.diplomacy_aggression.get(declarer, 0.0)) + aggression_add
		GameState.log_diplomacy_event("pact_broken", declarer_name + " broke its " + pact_label(prior_status) + " and declared war on " + target_name + "!")
	else:
		# A declaration is itself an act of aggression: the target's opinion of
		# the declarer tanks, and the declarer's aggression meter rises at once
		# (2026-12-07 polish — declarations used to cost nothing).
		GameState.adjust_diplomacy_opinion(target_faction, declarer, cfg["war_declaration_opinion_hit"])
		GameState.diplomacy_aggression[declarer] = float(GameState.diplomacy_aggression.get(declarer, 0.0)) + cfg["aggression_per_war_declaration"]
		GameState.log_diplomacy_event("war_declared", declarer_name + " declared war on " + target_name + "!")
	# War kills any trade deal between the pair — deals are permanent
	# relationship markers, not timers (ROADMAP A1).
	GameState.cancel_trade_deals_between(declarer, target_faction)
	GameState.set_diplomacy_status(declarer, target_faction, "war")
	GameState.set_diplomacy_status(target_faction, declarer, "war")
	cancel_pending_proposals_between(declarer, target_faction)
	return ""

func impose_sanctions(target_faction: String, actor: String = "") -> String:
	var actor_faction: String = actor if actor != "" else MultiplayerManager.local_faction
	if GameState.current_phase != "playing":
		return "Game is not in progress."
	if not GameState.FACTIONS.has(target_faction) or target_faction == "neutral":
		return "Invalid faction."
	if target_faction == actor_faction:
		return "You cannot sanction yourself."
	if GameState.faction_is_eliminated(target_faction):
		return "That faction no longer exists."
	var pair_key: String = actor_faction + "|" + target_faction
	if GameState.diplomacy_sanctions.has(pair_key):
		return "Sanctions are already in place."
	GameState.diplomacy_sanctions[pair_key] = true
	GameState.adjust_diplomacy_opinion(target_faction, actor_faction, DIPLOMACY_CONFIG["sanctions_opinion_hit"])
	# Sanctions are relationship breakdown: any trade deal between the pair dies.
	GameState.cancel_trade_deals_between(actor_faction, target_faction)
	GameState.update_faction_incomes()
	GameState.log_diplomacy_event("sanctions", GameState.FACTIONS[actor_faction]["name"] + " imposed sanctions on " + GameState.FACTIONS[target_faction]["name"] + " (income -" + str(int(DIPLOMACY_CONFIG["sanctions_income_penalty"] * 100.0)) + "%).")
	return ""

func lift_sanctions(target_faction: String, actor: String = "") -> String:
	var actor_faction: String = actor if actor != "" else MultiplayerManager.local_faction
	var pair_key: String = actor_faction + "|" + target_faction
	if not GameState.diplomacy_sanctions.has(pair_key):
		return "No sanctions are in place."
	GameState.diplomacy_sanctions.erase(pair_key)
	GameState.update_faction_incomes()
	GameState.log_diplomacy_event("sanctions_lifted", GameState.FACTIONS[actor_faction]["name"] + " lifted sanctions on " + GameState.FACTIONS[target_faction]["name"] + ".")
	return ""

func respond_to_proposal(proposal_id: int, accept: bool, actor: String = "") -> String:
	var actor_faction: String = actor if actor != "" else MultiplayerManager.local_faction
	if GameState.current_phase != "playing" and GameState.current_phase != "waiting_for_first_move":
		return "Game is not in progress."
	var proposal: Dictionary = {}
	var found := false
	for p in GameState.diplomacy_pending_proposals:
		if int(p["id"]) == proposal_id:
			proposal = p
			found = true
			break
	if not found:
		return "That proposal is no longer available."
	if proposal["to"] != actor_faction:
		return "That proposal is not addressed to you."
	GameState.diplomacy_pending_proposals.erase(proposal)
	if not accept:
		GameState.log_diplomacy_event("proposal_declined", GameState.FACTIONS[actor_faction]["name"] + " declined " + GameState.FACTIONS[proposal["from"]]["name"] + "'s proposal.")
		return ""
	var rule = get_diplomacy_rule()
	if rule == null:
		return "Diplomacy engine unavailable."
	rule.apply_signed_pact(proposal["from"], proposal["to"], proposal["type"])
	return ""

# Performs the periodic game tick (delegated to pipeline)
func process_game_tick(delta: float) -> Dictionary:
	if GameState.current_phase != "playing":
		return {
			"growth_occurred": false,
			"grown_regions": [],
			"ai_attacks": [],
			"finished_operations": [],
			"canceled_operations": []
		}
	return pipeline.execute(delta)

# Helper to calculate mobilization cost (O(1) via cached counts when available)
func get_mobilize_cost(faction: String) -> int:
	var owned_provinces = 0
	var total_army = 0
	if not GameState.faction_province_counts.is_empty():
		owned_provinces = GameState.faction_province_counts.get(faction, 0)
		total_army = GameState.faction_troop_counts.get(faction, 0)
	else:
		for code in GameState.countries.keys():
			var c = GameState.countries[code]
			if c["owner"] == faction:
				owned_provinces += 1
				total_army += c["army_strength"]
			
	var conquered_provinces = max(0, owned_provinces - 1)
	var base_cost = 50
	var province_cost = conquered_provinces * 5
	var army_penalty = 0
	if total_army > 500:
		army_penalty = 5
		
	return base_cost + province_cost + army_penalty

func get_mobilize_manpower_cost() -> float:
	return float(MOBILIZE_TROOPS) * float(MANPOWER_PER_TROOP)

# Single authoritative mobilize path (HUD, AI, multiplayer server all use it).
# Returns { ok, reason, troops_added, money_spent, manpower_spent }.
func can_mobilize_country(code: String, faction: String) -> Dictionary:
	if not GameState.countries.has(code):
		return {"ok": false, "reason": "Invalid country."}
	var c: Dictionary = GameState.countries[code]
	if c["owner"] != faction:
		return {"ok": false, "reason": "Not owned by this faction."}
	if int(c["army_strength"]) >= MAX_TROOPS:
		return {"ok": false, "reason": "At maximum troop capacity."}
	if float(c.get("manpower", 0.0)) < get_mobilize_manpower_cost():
		return {"ok": false, "reason": "Not enough manpower."}
	var stock: Dictionary = GameState.faction_stockpiles.get(faction, {})
	if float(stock.get("money", 0.0)) < float(get_mobilize_cost(faction)):
		return {"ok": false, "reason": "Not enough money."}
	return {"ok": true, "reason": ""}

func mobilize_country(code: String, faction: String) -> Dictionary:
	var check := can_mobilize_country(code, faction)
	if not check["ok"]:
		return check
	var c: Dictionary = GameState.countries[code]
	var money_cost := get_mobilize_cost(faction)
	var manpower_cost := get_mobilize_manpower_cost()
	var stock: Dictionary = GameState.faction_stockpiles[faction]
	stock["money"] = max(0.0, float(stock["money"]) - float(money_cost))
	c["manpower"] = max(0.0, float(c.get("manpower", 0.0)) - manpower_cost)
	var added := mini(MOBILIZE_TROOPS, MAX_TROOPS - int(c["army_strength"]))
	c["army_strength"] = int(c["army_strength"]) + added
	GameState.update_faction_incomes()
	return {
		"ok": true,
		"reason": "",
		"troops_added": added,
		"money_spent": money_cost,
		"manpower_spent": manpower_cost,
	}

# General helper functions (kept for backward compatibility)
func is_interior_province(code: String, faction_owner: String) -> bool:
	var neighbors = get_neighbors(code)
	if neighbors.is_empty():
		return false
	for n_code in neighbors:
		if GameState.countries.has(n_code) and GameState.countries[n_code]["owner"] != faction_owner:
			return false
	return true

func find_best_reinforce_target(source_code: String, faction_owner: String) -> String:
	var neighbors = get_neighbors(source_code)
	if neighbors.is_empty():
		return ""
		
	var best_target = ""
	var min_graph_dist = 999999
	var min_geo_dist = 999999.0
	
	var valid_candidates = []
	for n_code in neighbors:
		if GameState.countries.has(n_code) and GameState.countries[n_code]["army_strength"] < MAX_TROOPS:
			valid_candidates.append(n_code)
			
	if valid_candidates.is_empty():
		return ""
	
	for n_code in valid_candidates:
		var graph_dist = get_graph_distance_to_enemy(n_code, faction_owner)
		if graph_dist < min_graph_dist:
			min_graph_dist = graph_dist
			min_geo_dist = get_min_distance_to_enemy(n_code, faction_owner)
			best_target = n_code
		elif graph_dist == min_graph_dist and graph_dist != 999999:
			var geo_dist = get_min_distance_to_enemy(n_code, faction_owner)
			if geo_dist < min_geo_dist:
				min_geo_dist = geo_dist
				best_target = n_code
				
	if min_graph_dist == 999999:
		return ""
		
	return best_target

func get_graph_distance_to_enemy(start_code: String, faction_owner: String) -> int:
	var queue = []
	var head = 0
	var visited = {}
	
	queue.append({"code": start_code, "dist": 0})
	visited[start_code] = true
	
	while head < queue.size():
		var current = queue[head]
		head += 1
		var curr_code = current["code"]
		var curr_dist = current["dist"]
		
		if not GameState.countries.has(curr_code):
			continue
		if GameState.countries[curr_code]["owner"] != faction_owner:
			return curr_dist
			
		var neighbors = get_neighbors(curr_code)
		for n_code in neighbors:
			if GameState.countries.has(n_code) and not visited.has(n_code):
				visited[n_code] = true
				queue.append({"code": n_code, "dist": curr_dist + 1})
				
	return 999999

func get_min_distance_to_enemy(code: String, faction_owner: String) -> float:
	var center = GameState.countries[code]["center_2d"]
	var min_dist = 999999.0
	for other_code in GameState.countries.keys():
		var other = GameState.countries[other_code]
		if other["owner"] != faction_owner:
			var dist = center.distance_to(other["center_2d"])
			if dist < min_dist:
				min_dist = dist
	return min_dist
