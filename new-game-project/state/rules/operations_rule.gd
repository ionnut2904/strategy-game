extends BaseRule

func get_dependencies() -> Array[String]:
	return ["countries", "operations", "cooldowns", "entrenched"]

func execute(context: RuleDataContext, delta: float, tick_result: Dictionary) -> void:
	var still_active = []
	var finished_ops_outcomes = []
	var canceled_ops = []
	
	var operations = context.get_operations()
	var countries = context.get_countries()
	
	for op in operations:
		# Defensive: an erased target (a split child merged away before its references were
		# remapped) must never reach resolution or visualization with a stale key.
		if not countries.has(String(op.get("target_code", ""))):
			continue
		# Check for invasion interruption (source conquered by enemy)
		var active_sources = []
		var new_total_force = 0
		var canceled_sources = []
		for src in op["sources"]:
			var path_valid = true
			if src.has("path") and src["path"].size() > 1:
				for node_code in src["path"]:
					if not countries.has(node_code):
						path_valid = false
						break
					# If it's a reinforcement, all nodes in path must remain owned by the attacker
					if op["is_reinforcement"]:
						if countries[node_code]["owner"] != op["attacker_faction"]:
							path_valid = false
							break
					else:
						# If it's an attack, all nodes except the last one (the enemy target) must remain friendly
						if node_code != op["target_code"] and countries[node_code]["owner"] != op["attacker_faction"]:
							path_valid = false
							break
			else:
				# Fallback: check source owner (the source itself may be an erased split child)
				if not countries.has(src["code"]) \
					or countries[src["code"]]["owner"] != op["attacker_faction"]:
					path_valid = false

			if path_valid:
				active_sources.append(src)
				new_total_force += src["force"]
			else:
				canceled_sources.append({"code": src["code"], "force": int(src["force"])})
		
		op["sources"] = active_sources
		op["total_force"] = new_total_force

		# B1: troops lost with a canceled branch are casualties. They were already
		# removed from army_strength at launch, so this is the only manpower charge.
		for canceled in canceled_sources:
			context.apply_manpower_losses(String(canceled["code"]), int(canceled["force"]))
		if not canceled_sources.is_empty():
			GameState.update_faction_incomes()
		
		if op["sources"].is_empty():
			op["canceled"] = true
			canceled_ops.append(op)
			if not op["is_reinforcement"]:
				if GameRules:
					GameRules.defense_multiplier_changed.emit(op["target_code"], GameRules.get_defense_multiplier(op["target_code"]))
				
			# If this was a reinforcement, notify any staging operations that were waiting for these sources
			if op["is_reinforcement"]:
				for active_op in operations:
					if not active_op["is_reinforcement"] and active_op.get("is_staged", false):
						var contains_target = false
						for staging_src in active_op["sources"]:
							if staging_src["code"] == op["target_code"]:
								contains_target = true
								break
						if contains_target:
							for c_src in canceled_sources:
								active_op["waiting_for_sources"].erase(c_src["code"])
							if active_op["waiting_for_sources"].is_empty():
								active_op["is_staged"] = false
			continue
			
		# If the operation is staged and still waiting for reinforcements, do not progress it
		if op.get("is_staged", false) and not op.get("waiting_for_sources", []).is_empty():
			still_active.append(op)
			continue
			
		op["progress"] += delta
		if op["progress"] >= op["duration"]:
			var outcome = resolve_operation(op, context)
			finished_ops_outcomes.append(outcome)
		else:
			still_active.append(op)
			
	# Update active operations array
	operations.clear()
	for op in still_active:
		operations.append(op)
		
	tick_result["finished_operations"] = finished_ops_outcomes
	tick_result["canceled_operations"] = canceled_ops

func resolve_operation(op: Dictionary, context: RuleDataContext) -> Dictionary:
	var countries = context.get_countries()
	# Defensive: direct callers (GameRules.resolve_operation) bypass the execute() guard.
	if not countries.has(String(op.get("target_code", ""))):
		return {}
	var target = countries[op["target_code"]]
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
		"success": false,
		"attacker_losses": 0,
		"defender_losses": 0,
		"source_losses": {}
	}
	
	if is_reinforcement:
		# Check if the target is currently staging an attack that is waiting for this source
		var staging_op = null
		var operations = context.get_operations()
		for active_op in operations:
			if not active_op["is_reinforcement"] and active_op.get("is_staged", false):
				var contains_target = false
				for src in active_op["sources"]:
					if src["code"] == op["target_code"]:
						contains_target = true
						break
				if contains_target:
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
			
			outcome["defender_remaining"] = countries[op["target_code"]]["army_strength"]
			outcome["success"] = true
		else:
			var target_code = op["target_code"]
			var current_strength = countries[target_code]["army_strength"]
			var new_strength = min(current_strength + op["total_force"], 200)
			context.modify_country_army_strength(target_code, new_strength - current_strength)
			outcome["defender_remaining"] = new_strength
			outcome["success"] = true
	else:
		var target_code = op["target_code"]
		var old_defender_strength := int(countries[target_code]["army_strength"])
		var multiplier = GameRules.get_defense_multiplier(target_code)
		var effective_strength = ceil(countries[target_code]["army_strength"] * multiplier)
		var diff = op["total_force"] - effective_strength
		var attacker_losses := 0
		var defender_losses := 0
		if diff > 0:
			# Conquered!
			context.set_country_owner(target_code, op["attacker_faction"])
			var current_strength = countries[target_code]["army_strength"]
			context.modify_country_army_strength(target_code, int(diff) - current_strength)
			context.set_cooldown(target_code, GameRules.CONQUER_COOLDOWN)
			attacker_losses = int(effective_strength)
			defender_losses = old_defender_strength
			
			if GameRules.entrenched_countries.has(target_code):
				context.remove_entrenched(target_code)
				
			# Check if there are child split countries to merge back
			var main_loop = Engine.get_main_loop()
			if main_loop and main_loop.current_scene:
				var map_2d = main_loop.current_scene.get("map_2d")
				if not map_2d:
					map_2d = main_loop.root.find_child("Map2D", true, false)
				if map_2d and map_2d.has_method("merge_back_split_countries"):
					map_2d.merge_back_split_countries(target_code, op["attacker_faction"])
					
			outcome["conquered"] = true
			outcome["defender_remaining"] = diff
			outcome["success"] = true
			
			if GameRules:
				GameRules.defense_multiplier_changed.emit(target_code, GameRules.get_defense_multiplier(target_code))
		else:
			# Defended - partial conquest!
			var ratio = clamp(float(op["total_force"]) / float(effective_strength), 0.0, 1.0)
			var first_src_code = ""
			if not op["sources"].is_empty():
				first_src_code = op["sources"][0]["code"]
				
			if ratio >= 0.05 and first_src_code != "":
				var main_loop = Engine.get_main_loop()
				if main_loop and main_loop.current_scene:
					var map_2d = main_loop.current_scene.get("map_2d")
					if not map_2d:
						map_2d = main_loop.root.find_child("Map2D", true, false)
					if map_2d and map_2d.has_method("split_country_state"):
						map_2d.split_country_state(target_code, first_src_code, ratio, op["attacker_faction"])
						
			# Defended - remaining troops update
			var current_strength = countries[target_code]["army_strength"]
			var target_troops_new = int(ceil(float(effective_strength - op["total_force"]) / multiplier))
			target_troops_new = max(1, target_troops_new) # Ensure at least 1 defender remains
			context.modify_country_army_strength(target_code, target_troops_new - current_strength)
			attacker_losses = int(op["total_force"])
			defender_losses = maxi(0, old_defender_strength - target_troops_new)
			
			context.set_entrenched(target_code, GameRules.ENTRENCH_DURATION)
			context.set_cooldown(target_code, GameRules.DEFENDED_COOLDOWN)
			
			outcome["defender_remaining"] = target_troops_new
			outcome["success"] = false
			
			if GameRules:
				GameRules.defense_multiplier_changed.emit(target_code, GameRules.ENTRENCHED_DEFENSE_MULTIPLIER)

		# B1: real casualties deplete the manpower pools. Troops removed at
		# launch are not charged here; only troops destroyed in resolution are.
		if attacker_losses > 0 or defender_losses > 0:
			var source_losses := _distribute_attacker_losses(op, attacker_losses)
			outcome["attacker_losses"] = attacker_losses
			outcome["defender_losses"] = defender_losses
			outcome["source_losses"] = source_losses
			for src_code in source_losses.keys():
				context.apply_manpower_losses(String(src_code), int(source_losses[src_code]))
			context.apply_manpower_losses(target_code, defender_losses)
			GameState.update_faction_incomes()

	return outcome

func _distribute_attacker_losses(op: Dictionary, total_losses: int) -> Dictionary:
	var out := {}
	var total_force := int(op.get("total_force", 0))
	if total_losses <= 0 or total_force <= 0:
		return out
	var assigned := 0
	for src in op.get("sources", []):
		var force := int(src.get("force", 0))
		var share := int(float(total_losses) * float(force) / float(total_force))
		out[src["code"]] = share
		assigned += share
	var remainder := total_losses - assigned
	if remainder > 0:
		for src in op.get("sources", []):
			if int(src.get("force", 0)) > 0:
				out[src["code"]] = int(out.get(src["code"], 0)) + remainder
				break
	return out
