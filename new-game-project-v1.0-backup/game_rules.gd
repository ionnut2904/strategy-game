extends Node

# Constant Game Rules Configuration
const ATTACK_COOLDOWN = 3.0
const CONQUER_COOLDOWN = 3.0
const DEFENDED_COOLDOWN = 3.0
const GROWTH_INTERVAL = 5.0
const GROWTH_AMOUNT = 5
const ATTACK_FORCE_RATIO = 0.5
const AI_ATTACK_FORCE_RATIO = 0.6
const AI_MIN_ATTACK_STRENGTH = 15
const AI_ATTACK_STRENGTH_ADVANTAGE = 5
const MAX_TROOPS = 100
const AI_DECISION_INTERVAL = 0.4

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
var growth_timer = 0.0
var ai_decision_timer = 0.0
var active_operations = []

# Neighbor Cache managed within the rules system
var neighbor_cache = {}

# Signals for state changes
signal cooldown_expired(country_code)
signal cooldown_started(country_code, duration)
signal defense_multiplier_changed(country_code, new_multiplier)

func _ready():
	if GameState.countries.is_empty():
		await get_tree().process_frame
	build_neighbor_cache()

func _process(delta: float):
	if GameState.current_phase == "playing":
		var decay = delta
		if get_node_or_null("/root/Main"):
			decay *= get_node("/root/Main").game_speed
			
		# Cooldowns decay
		if not cooldowns.is_empty():
			var to_remove = []
			for code in cooldowns.keys():
				cooldowns[code] -= decay
				if cooldowns[code] <= 0:
					to_remove.append(code)
			for code in to_remove:
				cooldowns.erase(code)
				cooldown_expired.emit(code)
				
		# Entrenchment decay
		if not entrenched_countries.is_empty():
			var to_remove_entrench = []
			for code in entrenched_countries.keys():
				entrenched_countries[code] -= decay
				if entrenched_countries[code] <= 0:
					to_remove_entrench.append(code)
			for code in to_remove_entrench:
				entrenched_countries.erase(code)
				var new_mult = get_defense_multiplier(code)
				defense_multiplier_changed.emit(code, new_mult)

func build_neighbor_cache():
	var start_time = Time.get_ticks_msec()
	neighbor_cache.clear()
	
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
	growth_timer = 0.0
	ai_decision_timer = 0.0

func are_neighbors(code1: String, code2: String) -> bool:
	if neighbor_cache.has(code1):
		return code2 in neighbor_cache[code1]
	# Fallback distance calculation
	if GameState.countries.has(code1) and GameState.countries.has(code2):
		return GameState.countries[code1]["center_2d"].distance_to(GameState.countries[code2]["center_2d"]) < 35.0
	return false

func get_neighbors(code: String) -> Array:
	return neighbor_cache.get(code, [])

# Finds the shortest path of friendly-owned regions connecting start_code to end_code.
# Returns Array of country codes representing the path (including start and end), or empty array if no path.
func find_friendly_path(start_code: String, end_code: String, owner_faction: String) -> Array:
	if start_code == end_code:
		return [start_code]
		
	var queue = [[start_code]]
	var visited = {start_code: true}
	
	while not queue.is_empty():
		var path = queue.pop_front()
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
	
	if entrenched_countries.has(code):
		return ENTRENCHED_DEFENSE_MULTIPLIER * faction_bonus
	
	if target_owner == "neutral":
		return BASE_DEFENSE_MULTIPLIER
		
	# Check if under active attack (has active non-reinforcement operation targeting it)
	for op in active_operations:
		if op["target_code"] == code and not op.get("canceled", false) and not op["is_reinforcement"]:
			return BASE_DEFENSE_MULTIPLIER * faction_bonus
			
	return faction_bonus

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
		
	if source["army_strength"] <= 1:
		return "Not enough troops to attack."
		
	var is_reinf = (target["owner"] == source["owner"])
	if is_reinf and target["army_strength"] >= 200:
		return "Target region is already at maximum capacity (200 troops)."
		
	return ""

# Resolves combat/reinforcement between regions and applies state mutations
func resolve_attack(source_code: String, target_code: String) -> Dictionary:
	var source = GameState.countries[source_code]
	var target = GameState.countries[target_code]
	
	var is_reinforcement = (target["owner"] == source["owner"])
	var attack_force = int(source["army_strength"] * ATTACK_FORCE_RATIO)
	source["army_strength"] -= attack_force
	
	# Apply attack cooldown
	set_cooldown(source_code, ATTACK_COOLDOWN)
	
	var outcome = {
		"source_code": source_code,
		"target_code": target_code,
		"attacker_faction": source["owner"],
		"defender_faction": target["owner"],
		"is_reinforcement": is_reinforcement,
		"attack_force": attack_force,
		"conquered": false,
		"defender_remaining": 0,
		"success": false
	}
	
	if is_reinforcement:
		target["army_strength"] = min(target["army_strength"] + attack_force, 200)
		outcome["defender_remaining"] = target["army_strength"]
		outcome["success"] = true
	else:
		var multiplier = get_defense_multiplier(target_code)
		var effective_strength = ceil(target["army_strength"] * multiplier)
		var diff = attack_force - effective_strength
		if diff > 0:
			# Conquered!
			target["owner"] = source["owner"]
			target["army_strength"] = int(diff)
			set_cooldown(target_code, CONQUER_COOLDOWN)
			
			if entrenched_countries.has(target_code):
				entrenched_countries.erase(target_code)
				
			outcome["conquered"] = true
			outcome["defender_remaining"] = diff
			outcome["success"] = true
			
			defense_multiplier_changed.emit(target_code, get_defense_multiplier(target_code))
		else:
			# Defended
			target["army_strength"] = int(ceil(float(effective_strength - attack_force) / multiplier))
			
			entrenched_countries[target_code] = ENTRENCH_DURATION
			set_cooldown(target_code, DEFENDED_COOLDOWN)
			
			outcome["defender_remaining"] = target["army_strength"]
			outcome["success"] = false
			
			defense_multiplier_changed.emit(target_code, ENTRENCHED_DEFENSE_MULTIPLIER)
			
	return outcome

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
		if target["army_strength"] >= 200:
			return "Target region is already at maximum capacity (200 troops)."
		# Reinforcement Path Validation:
		# For each source, there must be a friendly path to the target.
		for src_code in source_codes:
			var path = find_friendly_path(src_code, target_code, attacker_faction)
			if path.is_empty():
				return "No connected friendly path found from " + GameState.countries[src_code]["name"] + " to target."
	else:
		# Attack Path Validation (Direct + Indirect):
		# 1. Identify which sources directly border the target.
		var direct_sources = []
		var indirect_sources = []
		for src_code in source_codes:
			if are_neighbors(src_code, target_code):
				direct_sources.append(src_code)
			else:
				indirect_sources.append(src_code)
				
		if direct_sources.is_empty():
			return "None of the selected regions border " + target["name"] + "."
			
		# 2. Each indirect source must border at least one direct source.
		for ind_code in indirect_sources:
			var borders_direct = false
			for dir_code in direct_sources:
				if are_neighbors(ind_code, dir_code):
					borders_direct = true
					break
			if not borders_direct:
				return "Region " + GameState.countries[ind_code]["name"] + " is not adjacent to any region bordering the target."
				
	return ""

# Starts an overtime operation for the player
func start_multi_operation(source_codes: Array, target_code: String) -> Dictionary:
	var target = GameState.countries[target_code]
	var first_source_owner = GameState.countries[source_codes[0]]["owner"]
	var is_reinforcement = (target["owner"] == first_source_owner)
	
	if is_reinforcement:
		var total_force = 0
		var sources_info = []
		var total_dist = 0.0
		
		for src_code in source_codes:
			var source = GameState.countries[src_code]
			var force = int(source["army_strength"] * ATTACK_FORCE_RATIO)
			source["army_strength"] -= force
			set_cooldown(src_code, ATTACK_COOLDOWN)
			
			total_force += force
			var path = find_friendly_path(src_code, target_code, first_source_owner)
			
			sources_info.append({
				"code": src_code,
				"force": force,
				"path": path
			})
			
			# Calculate path distance
			var dist = 0.0
			for i in range(path.size() - 1):
				var p1 = GameState.countries[path[i]]["center_2d"]
				var p2 = GameState.countries[path[i+1]]["center_2d"]
				dist += p1.distance_to(p2)
			total_dist += dist
			
		var avg_dist = total_dist / source_codes.size()
		# Speed: approx 8 degrees per second. Duration scaled by path length
		var duration = clamp(avg_dist / 8.0, 1.5, 6.0)
		
		# Faction strategy: Green Republic reinforcements move 50% faster (approx 33% reduction in duration)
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
		# Attack: separate direct and indirect
		var direct_sources = []
		var indirect_sources = []
		for src_code in source_codes:
			if are_neighbors(src_code, target_code):
				direct_sources.append(src_code)
			else:
				indirect_sources.append(src_code)
				
		# Determine if we should bypass staging (Blitzkrieg mode)
		var is_blitz = false
		if first_source_owner == "player":
			is_blitz = GameState.blitzkrieg_mode
		elif first_source_owner == "ai_red":
			is_blitz = true
			
		if is_blitz:
			# Option 3: Combined Launch (Blitzkrieg)
			var total_force = 0
			var sources_info = []
			var total_dist = 0.0
			
			# 1. Direct sources
			for src_code in direct_sources:
				var source = GameState.countries[src_code]
				var force = int(source["army_strength"] * ATTACK_FORCE_RATIO)
				source["army_strength"] -= force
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
				
			# 2. Indirect sources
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
					source["army_strength"] -= force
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
					
			var avg_dist = total_dist / source_codes.size()
			var duration = clamp(avg_dist / 8.0, 1.5, 5.0)
			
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
				"waiting_for_sources": []
			}
			active_operations.append(attack_op)
			defense_multiplier_changed.emit(target_code, get_defense_multiplier(target_code))
			return attack_op
			
		else:
			# Option 2: Staged Coordination (Default)
			# Launch reinforcement operations for indirect sources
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
					source["army_strength"] -= force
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
					
			# Launch the main attack operation for direct sources
			var total_force = 0
			var sources_info = []
			var total_dist = 0.0
			for src_code in direct_sources:
				var source = GameState.countries[src_code]
				var force = int(source["army_strength"] * ATTACK_FORCE_RATIO)
				source["army_strength"] -= force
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
				
			var avg_dist = total_dist / direct_sources.size()
			var duration = clamp(avg_dist / 8.0, 1.5, 4.0)
			
			# Build waiting list from indirect source codes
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
				"waiting_for_sources": waiting_list
			}
			active_operations.append(attack_op)
			
			defense_multiplier_changed.emit(target_code, get_defense_multiplier(target_code))
			return attack_op

# Resolves combat/reinforcement from an active operation at the end of its duration
func resolve_operation(op: Dictionary) -> Dictionary:
	var target = GameState.countries[op["target_code"]]
	var current_owner = target["owner"]
	var is_reinforcement = (current_owner == op["attacker_faction"])
	
	var outcome = {
		"sources": op["sources"],
		"target_code": op["target_code"],
		"attacker_faction": op["attacker_faction"],
		"defender_faction": current_owner,
		"is_reinforcement": is_reinforcement,
		"attack_force": op["total_force"],
		"conquered": false,
		"defender_remaining": 0,
		"success": false
	}
	
	if is_reinforcement:
		# Check if the target is currently staging an attack that is waiting for this source
		var staging_op = null
		for active_op in active_operations:
			if not active_op["is_reinforcement"] and active_op.get("is_staged", false):
				# The staging operation must contain this target as a source
				var contains_target = false
				for src in active_op["sources"]:
					if src["code"] == op["target_code"]:
						contains_target = true
						break
				if contains_target:
					# And it must be waiting for one of our source codes
					for src in op["sources"]:
						if src["code"] in active_op.get("waiting_for_sources", []):
							staging_op = active_op
							break
					if staging_op:
						break
						
		if staging_op:
			# Divert the reinforcement troops directly into the staging attack
			for src in op["sources"]:
				staging_op["waiting_for_sources"].erase(src["code"])
				staging_op["total_force"] += src["force"]
				
				# Find the direct source in staging_op["sources"] that this reinforcement target corresponds to,
				# and add the force to it to avoid duplicate campaign arrows.
				var merged = false
				for staging_src in staging_op["sources"]:
					if staging_src["code"] == op["target_code"]:
						staging_src["force"] += src["force"]
						merged = true
						break
				if not merged:
					staging_op["sources"].append({
						"code": src["code"],
						"force": src["force"],
						"path": [op["target_code"], staging_op["target_code"]]
					})
			if staging_op["waiting_for_sources"].is_empty():
				staging_op["is_staged"] = false
			
			outcome["defender_remaining"] = GameState.countries[op["target_code"]]["army_strength"]
			outcome["success"] = true
		else:
			target["army_strength"] = min(target["army_strength"] + op["total_force"], 200)
			outcome["defender_remaining"] = target["army_strength"]
			outcome["success"] = true
	else:
		var multiplier = get_defense_multiplier(op["target_code"])
		var effective_strength = ceil(target["army_strength"] * multiplier)
		var diff = op["total_force"] - effective_strength
		if diff > 0:
			# Conquered!
			target["owner"] = op["attacker_faction"]
			target["army_strength"] = int(diff)
			set_cooldown(op["target_code"], CONQUER_COOLDOWN)
			
			if entrenched_countries.has(op["target_code"]):
				entrenched_countries.erase(op["target_code"])
				
			outcome["conquered"] = true
			outcome["defender_remaining"] = diff
			outcome["success"] = true
			
			defense_multiplier_changed.emit(op["target_code"], get_defense_multiplier(op["target_code"]))
		else:
			# Defended
			target["army_strength"] = int(ceil(float(effective_strength - op["total_force"]) / multiplier))
			
			entrenched_countries[op["target_code"]] = ENTRENCH_DURATION
			set_cooldown(op["target_code"], DEFENDED_COOLDOWN)
			
			outcome["defender_remaining"] = target["army_strength"]
			outcome["success"] = false
			
			defense_multiplier_changed.emit(op["target_code"], ENTRENCHED_DEFENSE_MULTIPLIER)
			
	return outcome

# Performs the periodic game tick (active operations + troop growth + AI turns)
func process_game_tick(delta: float) -> Dictionary:
	var result = {
		"growth_occurred": false,
		"grown_regions": [],
		"ai_attacks": [],
		"finished_operations": [],
		"canceled_operations": []
	}
	
	if GameState.current_phase != "playing":
		return result
		
	# 1. Update Active Operations
	var still_active = []
	for op in active_operations:
		# Check for invasion interruption (source conquered by enemy)
		var active_sources = []
		var new_total_force = 0
		var canceled_sources = []
		for src in op["sources"]:
			var path_valid = true
			if src.has("path") and src["path"].size() > 1:
				for node_code in src["path"]:
					# If it's a reinforcement, all nodes in path must remain owned by the attacker
					if op["is_reinforcement"]:
						if GameState.countries[node_code]["owner"] != op["attacker_faction"]:
							path_valid = false
							break
					else:
						# If it's an attack, all nodes except the last one (the enemy target) must remain friendly
						if node_code != op["target_code"] and GameState.countries[node_code]["owner"] != op["attacker_faction"]:
							path_valid = false
							break
			else:
				# Fallback: check source owner
				if GameState.countries[src["code"]]["owner"] != op["attacker_faction"]:
					path_valid = false

			if path_valid:
				active_sources.append(src)
				new_total_force += src["force"]
			else:
				canceled_sources.append(src["code"])
		
		op["sources"] = active_sources
		op["total_force"] = new_total_force
		
		if op["sources"].is_empty():
			op["canceled"] = true
			result["canceled_operations"].append(op)
			if not op["is_reinforcement"]:
				defense_multiplier_changed.emit(op["target_code"], get_defense_multiplier(op["target_code"]))
				
			# If this was a reinforcement, notify any staging operations that were waiting for these sources
			if op["is_reinforcement"]:
				for active_op in active_operations:
					if not active_op["is_reinforcement"] and active_op.get("is_staged", false):
						var contains_target = false
						for staging_src in active_op["sources"]:
							if staging_src["code"] == op["target_code"]:
								contains_target = true
								break
						if contains_target:
							for c_src in canceled_sources:
								active_op["waiting_for_sources"].erase(c_src)
							if active_op["waiting_for_sources"].is_empty():
								active_op["is_staged"] = false
			continue
			
		# If the operation is staged and still waiting for reinforcements, do not progress it
		if op.get("is_staged", false) and not op.get("waiting_for_sources", []).is_empty():
			still_active.append(op)
			continue
			
		op["progress"] += delta
		if op["progress"] >= op["duration"]:
			var outcome = resolve_operation(op)
			result["finished_operations"].append(outcome)
		else:
			still_active.append(op)
			
	active_operations = still_active
		
	# 2. Passive Troop Growth (capped at MAX_TROOPS)
	growth_timer += delta
	if growth_timer >= GROWTH_INTERVAL:
		growth_timer = 0.0
		result["growth_occurred"] = true
		for code in GameState.countries.keys():
			var c = GameState.countries[code]
			if c["owner"] != "neutral":
				if c["army_strength"] < MAX_TROOPS:
					c["army_strength"] = min(c["army_strength"] + GROWTH_AMOUNT, MAX_TROOPS)
					result["grown_regions"].append(code)
				
	# 3. Distributed AI turns (one decision checked every interval)
	ai_decision_timer += delta
	var interval = get_difficulty_setting("decision_interval", 0.4)
	if ai_decision_timer >= interval:
		ai_decision_timer = 0.0
		var ai_res = _run_single_ai_decision()
		if not ai_res.is_empty():
			result["ai_attacks"].append(ai_res)
		
	return result

# Helper to check if a country is completely surrounded by friendly countries (no danger of conquest)
func is_interior_province(code: String, faction_owner: String) -> bool:
	var neighbors = get_neighbors(code)
	if neighbors.is_empty():
		return false
	for n_code in neighbors:
		if GameState.countries[n_code]["owner"] != faction_owner:
			return false
	return true

# Helper to find the best friendly neighbor to reinforce
func find_best_reinforce_target(source_code: String, faction_owner: String) -> String:
	var neighbors = get_neighbors(source_code)
	if neighbors.is_empty():
		return ""
		
	var best_target = ""
	var min_graph_dist = 999999
	var min_geo_dist = 999999.0
	
	# Strict limit: never reinforce a province if it already has >= 200 troops
	var valid_candidates = []
	for n_code in neighbors:
		if GameState.countries[n_code]["army_strength"] < 200:
			valid_candidates.append(n_code)
			
	if valid_candidates.is_empty():
		return "" # All targets are at capacity, do not reinforce
	
	for n_code in valid_candidates:
		var graph_dist = get_graph_distance_to_enemy(n_code, faction_owner)
		if graph_dist < min_graph_dist:
			min_graph_dist = graph_dist
			min_geo_dist = get_min_distance_to_enemy(n_code, faction_owner)
			best_target = n_code
		elif graph_dist == min_graph_dist and graph_dist != 999999:
			# Tie-breaker: use geographic distance to break ties among reachable targets
			var geo_dist = get_min_distance_to_enemy(n_code, faction_owner)
			if geo_dist < min_geo_dist:
				min_geo_dist = geo_dist
				best_target = n_code
				
	if min_graph_dist == 999999:
		return "" # No reachable enemies, do not reinforce
		
	return best_target

# Helper to calculate the shortest path distance (number of hops) to the nearest non-friendly province
func get_graph_distance_to_enemy(start_code: String, faction_owner: String) -> int:
	var queue = []
	var visited = {}
	
	queue.append({"code": start_code, "dist": 0})
	visited[start_code] = true
	
	while not queue.is_empty():
		var current = queue.pop_front()
		var curr_code = current["code"]
		var curr_dist = current["dist"]
		
		# If this country is not owned by the faction, we found the nearest non-friendly!
		if GameState.countries[curr_code]["owner"] != faction_owner:
			return curr_dist
			
		var neighbors = get_neighbors(curr_code)
		for n_code in neighbors:
			if not visited.has(n_code):
				visited[n_code] = true
				queue.append({"code": n_code, "dist": curr_dist + 1})
				
	return 999999 # Unreachable

# Helper to calculate geographic distance from a province to the nearest non-friendly province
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

func _run_single_ai_decision() -> Dictionary:
	var aggression_chance = get_difficulty_setting("aggression_chance", 1.0)
	if randf() > aggression_chance:
		return {}
		
	var min_strength = get_difficulty_setting("min_attack_strength", 15)
	var advantage = get_difficulty_setting("attack_advantage", 5)
	
	# Calculate global territory counts for active factions
	var global_territory_counts = {}
	for code in GameState.countries.keys():
		var country_owner = GameState.countries[code]["owner"]
		if country_owner != "neutral":
			global_territory_counts[country_owner] = global_territory_counts.get(country_owner, 0) + 1
			
	var candidates = []
	for code in GameState.countries.keys():
		var c = GameState.countries[code]
		if c["owner"] != "neutral" and c["owner"] != "player":
			if not is_on_cooldown(code) and c["army_strength"] > min_strength:
				candidates.append(code)
				
	if candidates.is_empty():
		return {}
		
	var valid_actions = []
	
	for code in candidates:
		var c = GameState.countries[code]
		var neighbors = get_neighbors(code)
		if neighbors.is_empty():
			continue
			
		# Check if this is an interior province (not in danger of conquest)
		var is_interior = true
		for n_code in neighbors:
			if GameState.countries[n_code]["owner"] != c["owner"]:
				is_interior = false
				break
				
		if is_interior:
			# Reinforcement candidate
			var reinf_target_code = find_best_reinforce_target(code, c["owner"])
			if reinf_target_code != "" and not is_on_cooldown(reinf_target_code):
				var attack_force = int(c["army_strength"] * AI_ATTACK_FORCE_RATIO)
				
				# Scoring reinforcement action
				var score = 0.0
				# 1. Prioritize moving larger armies
				score += attack_force * 0.4
				# 2. Prioritize moving to targets that are close to the front line
				if not is_interior_province(reinf_target_code, c["owner"]):
					score += 20.0
				# Yellow Empire bonus: highly prefer reinforcing borders
				if c["owner"] == "ai_yellow":
					score += 15.0
				# Add slight random noise
				score += randf_range(-1.0, 1.0)
				
				valid_actions.append({
					"src": code,
					"tgt": reinf_target_code,
					"score": score,
					"force": attack_force,
					"is_reinforcement": true
				})
		else:
			# Standard attack candidate
			var attacker_faction = c["owner"]
			var local_advantage = advantage
			if attacker_faction == "ai_red":
				local_advantage = -2 # Red Alliance is reckless and attacks even with a slight disadvantage
			elif attacker_faction == "ai_yellow":
				local_advantage = 12 # Yellow Empire is extremely cautious and needs a large advantage
				
			# If this is Red Alliance, detect if they border multiple rival factions
			var weaker_rival_faction = ""
			if attacker_faction == "ai_red":
				var rival_factions = {}
				for n_code in neighbors:
					var n_owner = GameState.countries[n_code]["owner"]
					if n_owner != attacker_faction and n_owner != "neutral":
						rival_factions[n_owner] = true
				if rival_factions.size() > 1:
					# Find the globally weaker rival among those bordered
					var min_count = 999999
					for rival in rival_factions.keys():
						var count = global_territory_counts.get(rival, 0)
						if count < min_count:
							min_count = count
							weaker_rival_faction = rival
							
			for target_code in neighbors:
				var target = GameState.countries[target_code]
				if target["owner"] == c["owner"]:
					continue
					
				if is_on_cooldown(target_code):
					continue
					
				# AI respects the defense multiplier when making attack decisions
				var mult = get_defense_multiplier(target_code)
				if mult < BASE_DEFENSE_MULTIPLIER:
					mult = BASE_DEFENSE_MULTIPLIER # Assume target gets at least 1.2x when we attack it
				var eff_strength = ceil(target["army_strength"] * mult)
				
				if c["army_strength"] > eff_strength + local_advantage:
					var attack_force = int(c["army_strength"] * AI_ATTACK_FORCE_RATIO)
					
					# ─── Scoring Heuristic for Smarter AI Targeting ───
					var score = 0.0
					
					# 1. Prioritize weak neighbors (higher surplus force)
					var surplus = attack_force - eff_strength
					score += surplus * 0.5
					
					# 2. Avoid 2-front wars: evaluate adjacent threats to the source country (Red Alliance ignores this risk)
					var other_enemy_threat = 0.0
					if attacker_faction != "ai_red":
						for n_code in neighbors:
							if n_code == target_code:
								continue
							var n_country = GameState.countries[n_code]
							if n_country["owner"] != attacker_faction and n_country["owner"] != "neutral":
								other_enemy_threat = max(other_enemy_threat, n_country["army_strength"])
								
					var remaining_troops = c["army_strength"] - attack_force
					if other_enemy_threat > remaining_troops:
						# Penalty proportional to vulnerability
						score -= (other_enemy_threat - remaining_troops) * 1.2
						
					# 3. AI Blob Strategy: prefer targets adjacent to multiple regions we own
					var same_faction_neighbors = 0
					var neighbors_tgt = get_neighbors(target_code)
					for n_code in neighbors_tgt:
						if n_code != code and GameState.countries.has(n_code):
							if GameState.countries[n_code]["owner"] == attacker_faction:
								same_faction_neighbors += 1
					score += same_faction_neighbors * 6.0
					
					# 4. Difficulty Targeting bias
					var diff = GameState.difficulty if "difficulty" in GameState else "normal"
					var target_owner = target["owner"]
					if diff == "hard":
						if target_owner == "player":
							score += 25.0 # Prioritize player targets
					elif diff == "easy":
						if target_owner == "player":
							score -= 40.0 # Avoid targeting player
						elif target_owner == "neutral":
							score += 15.0 # Focus on colonising neutral targets first
							
					# Red Alliance bonus: highly aggressive, prefers attacking over reinforcing (prefers rival faction targets)
					if attacker_faction == "ai_red":
						score += 20.0
						if target_owner != "neutral":
							score += 15.0 # Actively seek conflict with rival factions!
							if target_owner == weaker_rival_faction:
								score += 25.0 # Concentrate fire on the weaker rival to eliminate them first!
						
					# Yellow Empire penalty: avoid aggressive attacks
					if attacker_faction == "ai_yellow":
						score -= 12.0
						
					# Add slight random noise to prevent completely deterministic patterns
					score += randf_range(-1.0, 1.0)
					
					valid_actions.append({
						"src": code,
						"tgt": target_code,
						"score": score,
						"force": attack_force,
						"is_reinforcement": false
					})
					
	if valid_actions.is_empty():
		return {}
		
	# Sort actions by score descending
	valid_actions.sort_custom(func(a, b):
		return a["score"] > b["score"]
	)
	
	# Execute the best action candidate
	var best_action = valid_actions[0]
	var src_code = best_action["src"]
	var target_code = best_action["tgt"]
	var force_amount = best_action["force"]
	var is_reinf = best_action.get("is_reinforcement", false)
	
	var src_country = GameState.countries[src_code]
	var tgt_country = GameState.countries[target_code]
	
	src_country["army_strength"] -= force_amount
	set_cooldown(src_code, ATTACK_COOLDOWN)
	
	var p1 = src_country["center_2d"]
	var p2 = tgt_country["center_2d"]
	var dist = p1.distance_to(p2)
	var duration = clamp(dist / 8.0, 1.5, 4.0)
	
	# Faction strategy: Red Alliance attacks and Green Republic reinforcements travel 50% faster (approx 33% duration reduction)
	if src_country["owner"] == "ai_red" and not is_reinf:
		duration *= 0.67
	elif src_country["owner"] == "ai_green" and is_reinf:
		duration *= 0.67
	
	var op = {
		"sources": [{
			"code": src_code,
			"force": force_amount
		}],
		"target_code": target_code,
		"attacker_faction": src_country["owner"],
		"defender_faction": tgt_country["owner"],
		"is_reinforcement": is_reinf,
		"total_force": force_amount,
		"duration": duration,
		"progress": 0.0,
		"canceled": false
	}
	active_operations.append(op)
	
	defense_multiplier_changed.emit(target_code, get_defense_multiplier(target_code))
	
	return {
		"source_code": src_code,
		"target_code": target_code,
		"attacker_faction": src_country["owner"],
		"defender_faction": tgt_country["owner"],
		"attack_force": force_amount,
		"is_reinforcement": is_reinf
	}
