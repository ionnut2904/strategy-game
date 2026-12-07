extends BaseRule

var ai_decision_timer: float = 0.0

func get_dependencies() -> Array[String]:
	return ["countries", "stockpiles", "operations", "cooldowns", "entrenched"]

func execute(context: RuleDataContext, delta: float, tick_result: Dictionary) -> void:
	ai_decision_timer += delta
	var interval = GameRules.get_difficulty_setting("decision_interval", 0.4)
	if ai_decision_timer >= interval:
		ai_decision_timer = 0.0
		var ai_res = _run_single_ai_decision(context)
		if not ai_res.is_empty():
			tick_result["ai_attacks"].append(ai_res)

func is_interior_province(code: String, faction_owner: String, context: RuleDataContext) -> bool:
	var neighbors = GameRules.get_neighbors(code)
	if neighbors.is_empty():
		return false
	var countries = context.get_countries()
	for n_code in neighbors:
		if countries.has(n_code) and countries[n_code]["owner"] != faction_owner:
			return false
	return true

# Milestone A1 — opinion-driven attack targeting: prefer foes the faction
# dislikes, favour coalition targets against an aggressor, and coordinate with
# pact partners that are already at war with the target's owner.
func _diplomacy_score_bonus(attacker_faction: String, target_owner: String) -> float:
	if target_owner == "neutral":
		return 0.0
	var bonus: float = 0.0
	# Disliking the target adds up to +10; liking it subtracts up to -10.
	var opinion: float = GameState.get_diplomacy_opinion(attacker_faction, target_owner)
	bonus += -opinion * 0.2
	# Coalition members get a priority bonus against their aggressor.
	if GameState.diplomacy_coalitions.has(target_owner):
		if GameState.diplomacy_coalitions[target_owner].has(attacker_faction):
			bonus += 15.0
	# Alliance/NAP coordination: a partner already at war with the target's owner.
	for partner in GameState.DIPLOMACY_FACTIONS:
		if partner == attacker_faction:
			continue
		var partner_status: String = GameState.get_diplomacy_status(attacker_faction, partner)
		if partner_status == "nap" or partner_status == "allied":
			if GameRules.is_at_war(partner, target_owner):
				bonus += 8.0
				break
	return bonus

func _compute_faction_graph_dist_map(faction_owner: String, context: RuleDataContext) -> Dictionary:
	var countries = context.get_countries()
	var dist_map = {}
	var queue = []
	
	# Seed multi-source BFS with all border provinces of faction_owner (distance = 1 to enemy/neutral)
	for code in countries.keys():
		if countries[code]["owner"] == faction_owner:
			var neighbors = GameRules.get_neighbors(code)
			for n_code in neighbors:
				if countries.has(n_code) and countries[n_code]["owner"] != faction_owner:
					dist_map[code] = 1
					queue.append(code)
					break
					
	var head = 0
	while head < queue.size():
		var curr_code = queue[head]
		head += 1
		var next_dist = dist_map[curr_code] + 1
		for n_code in GameRules.get_neighbors(curr_code):
			if countries.has(n_code) and countries[n_code]["owner"] == faction_owner and not dist_map.has(n_code):
				dist_map[n_code] = next_dist
				queue.append(n_code)
				
	return dist_map

func find_best_reinforce_target_fast(source_code: String, faction_owner: String, context: RuleDataContext, dist_map: Dictionary, geo_dist_cache: Dictionary) -> String:
	var neighbors = GameRules.get_neighbors(source_code)
	if neighbors.is_empty():
		return ""
		
	var countries = context.get_countries()
	var best_target = ""
	var min_graph_dist = 999999
	var min_geo_dist = 999999.0
	
	for n_code in neighbors:
		if not countries.has(n_code) or countries[n_code]["army_strength"] >= 200:
			continue
		var graph_dist = 0 if countries[n_code]["owner"] != faction_owner else dist_map.get(n_code, 999999)
		if graph_dist == 999999:
			continue
		if graph_dist < min_graph_dist:
			min_graph_dist = graph_dist
			best_target = n_code
			min_geo_dist = -1.0 # Lazy compute only if needed for tie-break
		elif graph_dist == min_graph_dist:
			if min_geo_dist < 0.0:
				if not geo_dist_cache.has(best_target):
					geo_dist_cache[best_target] = get_min_distance_to_enemy(best_target, faction_owner, context)
				min_geo_dist = geo_dist_cache[best_target]
			if not geo_dist_cache.has(n_code):
				geo_dist_cache[n_code] = get_min_distance_to_enemy(n_code, faction_owner, context)
			var geo_dist = geo_dist_cache[n_code]
			if geo_dist < min_geo_dist:
				min_geo_dist = geo_dist
				best_target = n_code
				
	return best_target

func find_best_reinforce_target(source_code: String, faction_owner: String, context: RuleDataContext) -> String:
	var neighbors = GameRules.get_neighbors(source_code)
	if neighbors.is_empty():
		return ""
		
	var best_target = ""
	var min_graph_dist = 999999
	var min_geo_dist = 999999.0
	
	var countries = context.get_countries()
	var valid_candidates = []
	for n_code in neighbors:
		if countries.has(n_code) and countries[n_code]["army_strength"] < 200:
			valid_candidates.append(n_code)
			
	if valid_candidates.is_empty():
		return ""
	
	for n_code in valid_candidates:
		var graph_dist = get_graph_distance_to_enemy(n_code, faction_owner, context)
		if graph_dist < min_graph_dist:
			min_graph_dist = graph_dist
			min_geo_dist = get_min_distance_to_enemy(n_code, faction_owner, context)
			best_target = n_code
		elif graph_dist == min_graph_dist and graph_dist != 999999:
			var geo_dist = get_min_distance_to_enemy(n_code, faction_owner, context)
			if geo_dist < min_geo_dist:
				min_geo_dist = geo_dist
				best_target = n_code
				
	if min_graph_dist == 999999:
		return ""
		
	return best_target

func get_graph_distance_to_enemy(start_code: String, faction_owner: String, context: RuleDataContext) -> int:
	var queue = []
	var visited = {}
	
	queue.append({"code": start_code, "dist": 0})
	visited[start_code] = true
	
	var countries = context.get_countries()
	while not queue.is_empty():
		var current = queue.pop_front()
		var curr_code = current["code"]
		var curr_dist = current["dist"]
		
		if not countries.has(curr_code):
			continue
		if countries[curr_code]["owner"] != faction_owner:
			return curr_dist
			
		var neighbors = GameRules.get_neighbors(curr_code)
		for n_code in neighbors:
			if countries.has(n_code) and not visited.has(n_code):
				visited[n_code] = true
				queue.append({"code": n_code, "dist": curr_dist + 1})
				
	return 999999

func get_min_distance_to_enemy(code: String, faction_owner: String, context: RuleDataContext) -> float:
	var countries = context.get_countries()
	var center = countries[code]["center_2d"]
	var min_dist = 999999.0
	for other_code in countries.keys():
		var other = countries[other_code]
		if other["owner"] != faction_owner:
			var dist = center.distance_to(other["center_2d"])
			if dist < min_dist:
				min_dist = dist
	return min_dist

func _run_ai_economy_decisions(faction: String, context: RuleDataContext) -> void:
	var stockpiles = context.get_stockpiles()
	var countries = context.get_countries()
	var stockpile = stockpiles[faction]
	
	# 1. Mobilization
	var cost = GameRules.get_mobilize_cost(faction)
	if stockpile["money"] >= cost:
		var mobilize_candidates = []
		for code in countries.keys():
			var c = countries[code]
			if c["owner"] == faction and c["army_strength"] < 25:
				var neighbors = GameRules.get_neighbors(code)
				var is_border = false
				for n_code in neighbors:
					if countries.has(n_code) and countries[n_code]["owner"] != faction:
						is_border = true
						break
				if is_border:
					mobilize_candidates.append(code)
					
		if not mobilize_candidates.is_empty():
			var target_code = mobilize_candidates.pick_random()
			if not GameRules.can_mobilize_country(target_code, faction)["ok"]:
				return
			context.modify_stockpile(faction, "money", -cost)
			var c = countries[target_code]
			c["manpower"] = maxf(0.0, float(c.get("manpower", 0.0)) - GameRules.get_mobilize_manpower_cost())
			var added := mini(GameRules.MOBILIZE_TROOPS, GameRules.MAX_TROOPS - int(c["army_strength"]))
			context.modify_country_army_strength(target_code, added)
			
			var main = GameRules.get_node_or_null("/root/Main")
			if main:
				if main.has_method("update_country_label"):
					main.update_country_label(target_code)
				if main.has_method("spawn_floating_text"):
					main.spawn_floating_text(target_code, "+10 Troops", GameState.FACTIONS[faction]["color"])
			if MultiplayerManager.is_multiplayer_active and MultiplayerManager.is_server:
				MultiplayerManager.broadcast_economic_action(target_code, "+10 Troops", GameState.FACTIONS[faction]["color"])
				MultiplayerManager.broadcast_game_state()
			return

	# 2. Fortification: Cost: $150 Money, 50 Iron — constructed inside a border region
	if stockpile["money"] >= 150.0 and stockpile["iron"] >= 50.0:
		var fortify_options = []
		for code in countries.keys():
			var c = countries[code]
			if c["owner"] != faction:
				continue
			var neighbors = GameRules.get_neighbors(code)
			var is_border = false
			for n_code in neighbors:
				if countries.has(n_code) and countries[n_code]["owner"] != faction:
					is_border = true
					break
			if not is_border:
				continue
			for region_code in GameState.subnational_by_parent.get(code, []):
				if GameState.get_region_building_level(region_code, "fortification") < 4.0:
					fortify_options.append({"country": code, "region": region_code})

		if not fortify_options.is_empty():
			var pick = fortify_options.pick_random()
			var target_code = pick["country"]
			var target_region = pick["region"]
			context.modify_stockpile(faction, "money", -150.0)
			context.modify_stockpile(faction, "iron", -50.0)
			GameState.increment_region_building(target_region, "fortification")

			var lvl = int(GameState.get_region_building_level(target_region, "fortification"))
			var main = GameRules.get_node_or_null("/root/Main")
			if main:
				if main.has_method("spawn_floating_text"):
					main.spawn_floating_text(target_code, "🛡️ Fortified Lvl %d" % lvl, UITheme.COLOR_FEEDBACK_REINFORCE)
				if main.has_method("on_building_constructed"):
					main.on_building_constructed(target_region)
			if MultiplayerManager.is_multiplayer_active and MultiplayerManager.is_server:
				# Floating text is positioned by country, so broadcast the parent country code
				MultiplayerManager.broadcast_economic_action(target_code, "🛡️ Fortified Lvl %d" % lvl, UITheme.COLOR_FEEDBACK_REINFORCE)
				MultiplayerManager.broadcast_game_state()
			return

	# 3. Industrialization: Cost: $200 Money, 50 Coal, 50 Iron — constructed inside an interior region
	if stockpile["money"] >= 200.0 and stockpile["coal"] >= 50.0 and stockpile["iron"] >= 50.0:
		var ind_options = []
		for code in countries.keys():
			var c = countries[code]
			if c["owner"] != faction:
				continue
			var neighbors = GameRules.get_neighbors(code)
			var is_interior = true
			for n_code in neighbors:
				if countries.has(n_code) and countries[n_code]["owner"] != faction:
					is_interior = false
					break
			if not is_interior:
				continue
			for region_code in GameState.subnational_by_parent.get(code, []):
				ind_options.append({"country": code, "region": region_code})

		if not ind_options.is_empty():
			var pick = ind_options.pick_random()
			var target_code = pick["country"]
			var target_region = pick["region"]
			context.modify_stockpile(faction, "money", -200.0)
			context.modify_stockpile(faction, "coal", -50.0)
			context.modify_stockpile(faction, "iron", -50.0)
			GameState.increment_region_building(target_region, "industrial")

			var main = GameRules.get_node_or_null("/root/Main")
			if main:
				if main.has_method("spawn_floating_text"):
					main.spawn_floating_text(target_code, "🏭 Factory Built", UITheme.COLOR_FEEDBACK_BUILD)
				if main.has_method("on_building_constructed"):
					main.on_building_constructed(target_region)
			if MultiplayerManager.is_multiplayer_active and MultiplayerManager.is_server:
				# Floating text is positioned by country, so broadcast the parent country code
				MultiplayerManager.broadcast_economic_action(target_code, "🏭 Factory Built", UITheme.COLOR_FEEDBACK_BUILD)
				MultiplayerManager.broadcast_game_state()
			return

func _run_single_ai_decision(context: RuleDataContext) -> Dictionary:
	# Run economic upgrades checks for each active AI faction (25% chance per tick to save CPU)
	for ai_faction in ["player", "ai_red", "ai_green", "ai_yellow"]:
		if MultiplayerManager.is_faction_human(ai_faction):
			continue
		if randf() < 0.25:
			_run_ai_economy_decisions(ai_faction, context)

	var aggression_chance = GameRules.get_difficulty_setting("aggression_chance", 1.0)
	if randf() > aggression_chance:
		return {}
		
	var advantage = GameRules.get_difficulty_setting("attack_advantage", 5)
	var countries = context.get_countries()
	
	# Fetch pre-filtered candidate countries for all active AI factions
	var active_ai_factions = ["ai_red", "ai_green", "ai_yellow"]
	if not MultiplayerManager.is_faction_human("player"):
		active_ai_factions.append("player")
		
	var candidates = []
	for faction in active_ai_factions:
		candidates.append_array(context.get_ai_eligible_sources(faction))
	
	var valid_actions = []
	var evaluated_targets = {}
	var faction_dist_maps = {} # faction -> { code -> graph_dist }
	var faction_geo_caches = {} # faction -> { code -> min_geo_dist }
	
	for c in candidates:
		var code = c["id"]
		var attacker_faction = c["owner"]
		var neighbors = GameRules.get_neighbors(code)
		var is_interior = is_interior_province(code, attacker_faction, context)
				
		if is_interior:
			# Lazily compute single O(V+E) multi-source BFS distance map per faction
			if not faction_dist_maps.has(attacker_faction):
				faction_dist_maps[attacker_faction] = _compute_faction_graph_dist_map(attacker_faction, context)
				faction_geo_caches[attacker_faction] = {}
			# Reinforcement Candidate (Single Source)
			var reinf_target_code = find_best_reinforce_target_fast(
				code,
				attacker_faction,
				context,
				faction_dist_maps[attacker_faction],
				faction_geo_caches[attacker_faction]
			)
			if reinf_target_code != "" and not GameRules.is_on_cooldown(reinf_target_code):
				var attack_force = int(c["army_strength"] * GameRules.AI_ATTACK_FORCE_RATIO)
				var score = attack_force * 0.4
				if faction_dist_maps[attacker_faction].get(reinf_target_code, 999999) == 1:
					score += 20.0
				score += randf_range(-1.0, 1.0)
				
				valid_actions.append({
					"sources": [{"code": code, "force": attack_force}],
					"tgt": reinf_target_code,
					"score": score,
					"is_reinforcement": true
				})
		else:
			# Attack Candidate (evaluating target to support Joint Attacks)
			var local_advantage = advantage
				
			for target_code in neighbors:
				if not countries.has(target_code):
					continue
				var target = countries[target_code]
				if target["owner"] == attacker_faction or GameRules.is_on_cooldown(target_code):
					continue
				# Hybrid war rules (Milestone A1): the AI only attacks factions it
				# is actually at war with; neutral countries stay free targets.
				var target_owner: String = target["owner"]
				if target_owner != "neutral" and not GameRules.is_at_war(attacker_faction, target_owner):
					continue
					
				var eval_key = target_code + "_" + attacker_faction
				if evaluated_targets.has(eval_key):
					continue
				evaluated_targets[eval_key] = true
				
				# Gather all adjacent friendly eligible sources for this target
				var allies = []
				var target_neighbors = GameRules.get_neighbors(target_code)
				var min_strength = GameRules.get_difficulty_setting("min_attack_strength", 15)
				for tn_code in target_neighbors:
					if countries.has(tn_code):
						var tn_country = countries[tn_code]
						if tn_country["owner"] == attacker_faction and not GameRules.is_on_cooldown(tn_code) and tn_country["army_strength"] > min_strength:
							allies.append(tn_code)
							
				if allies.is_empty():
					continue
					
				var mult = GameRules.get_defense_multiplier(target_code)
				if mult < GameRules.BASE_DEFENSE_MULTIPLIER:
					mult = GameRules.BASE_DEFENSE_MULTIPLIER
				var eff_strength = ceil(target["army_strength"] * mult)
				
				# Check if Single or Joint Attack
				if allies.size() == 1:
					var src_code = allies[0]
					var src_country = countries[src_code]
					if src_country["army_strength"] > eff_strength + local_advantage:
						var attack_force = int(src_country["army_strength"] * GameRules.AI_ATTACK_FORCE_RATIO)
						var score = (attack_force - eff_strength) * 0.5
						score += _diplomacy_score_bonus(attacker_faction, target["owner"])
						
						var other_enemy_threat = 0.0
						var src_neighbors = GameRules.get_neighbors(src_code)
						for sn_code in src_neighbors:
							if sn_code == target_code or not countries.has(sn_code):
								continue
							var sn_country = countries[sn_code]
							if sn_country["owner"] != attacker_faction and sn_country["owner"] != "neutral":
								other_enemy_threat = max(other_enemy_threat, sn_country["army_strength"])
						
						var remaining_troops = src_country["army_strength"] - attack_force
						if other_enemy_threat > remaining_troops:
							score -= (other_enemy_threat - remaining_troops) * 1.2
							
						var same_faction_neighbors = 0
						var neighbors_tgt = GameRules.get_neighbors(target_code)
						for n_code in neighbors_tgt:
							if n_code != src_code and countries.has(n_code):
								if countries[n_code]["owner"] == attacker_faction:
									same_faction_neighbors += 1
						score += same_faction_neighbors * 6.0
						
						var diff = GameState.difficulty if "difficulty" in GameState else "normal"
						if diff == "hard" and MultiplayerManager.is_faction_human(target["owner"]):
							score += 25.0
						elif diff == "easy" and MultiplayerManager.is_faction_human(target["owner"]):
							score -= 40.0
						elif diff == "easy" and target["owner"] == "neutral":
							score += 15.0
							
						score += randf_range(-1.0, 1.0)
						
						valid_actions.append({
							"sources": [{"code": src_code, "force": attack_force}],
							"tgt": target_code,
							"score": score,
							"is_reinforcement": false
						})
				else:
					var sources_array = []
					var combined_force = 0
					for s_code in allies:
						var s_country = countries[s_code]
						var s_force = int(s_country["army_strength"] * GameRules.AI_ATTACK_FORCE_RATIO)
						sources_array.append({"code": s_code, "force": s_force})
						combined_force += s_force
						
					if combined_force > eff_strength + local_advantage:
						var score = (combined_force - eff_strength) * 0.5
						score += 18.0
						score += _diplomacy_score_bonus(attacker_faction, target["owner"])
						
						var same_faction_neighbors = 0
						var neighbors_tgt = GameRules.get_neighbors(target_code)
						for n_code in neighbors_tgt:
							if not n_code in allies and countries.has(n_code):
								if countries[n_code]["owner"] == attacker_faction:
									same_faction_neighbors += 1
						score += same_faction_neighbors * 6.0
						
						var diff = GameState.difficulty if "difficulty" in GameState else "normal"
						if diff == "hard" and MultiplayerManager.is_faction_human(target["owner"]):
							score += 25.0
						elif diff == "easy" and MultiplayerManager.is_faction_human(target["owner"]):
							score -= 40.0
						elif diff == "easy" and target["owner"] == "neutral":
							score += 15.0
							
						score += randf_range(-1.0, 1.0)
						
						valid_actions.append({
							"sources": sources_array,
							"tgt": target_code,
							"score": score,
							"is_reinforcement": false
						})
						
	if valid_actions.is_empty():
		return {}
		
	# Linear O(N) max scan instead of O(N log N) custom-callable sort
	var best_action = valid_actions[0]
	var best_score: float = best_action["score"]
	for i in range(1, valid_actions.size()):
		if valid_actions[i]["score"] > best_score:
			best_score = valid_actions[i]["score"]
			best_action = valid_actions[i]
	var target_code = best_action["tgt"]
	var is_reinf = best_action.get("is_reinforcement", false)
	var sources = best_action["sources"]
	
	var tgt_country = countries[target_code]
	var primary_src_code = sources[0]["code"]
	var op_attacker_faction = countries[primary_src_code]["owner"]
	
	var total_force_amount = 0
	var max_dist = 0.0
	for src_entry in sources:
		var s_code = src_entry["code"]
		var s_force = src_entry["force"]
		var s_country = countries[s_code]
		
		context.modify_country_army_strength(s_code, -s_force)
		context.set_cooldown(s_code, GameRules.ATTACK_COOLDOWN)
		total_force_amount += s_force
		
		var d = s_country["center_2d"].distance_to(tgt_country["center_2d"])
		if d > max_dist:
			max_dist = d
			
	var duration = clamp(max_dist / 8.0, 1.5, 4.0)
	
	if op_attacker_faction == "ai_red" and not is_reinf:
		duration *= 0.67
	elif op_attacker_faction == "ai_green" and is_reinf:
		duration *= 0.67
		
	var op = {
		"sources": sources,
		"target_code": target_code,
		"attacker_faction": op_attacker_faction,
		"defender_faction": tgt_country["owner"],
		"is_reinforcement": is_reinf,
		"total_force": total_force_amount,
		"duration": duration,
		"progress": 0.0,
		"canceled": false
	}
	context.add_operation(op)
	
	# Milestone A1: diplomacy reacts to this attack (defense pacts drag allies
	# in, coalitions score the aggressor). Reinforcements carry no diplomatic
	# weight.
	if not is_reinf:
		GameRules.notify_attack_launched(op_attacker_faction, tgt_country["owner"], target_code)
	
	if GameRules:
		GameRules.defense_multiplier_changed.emit(target_code, GameRules.get_defense_multiplier(target_code))
	
	return {
		"sources": sources,
		"source_code": primary_src_code,
		"target_code": target_code,
		"attacker_faction": op_attacker_faction,
		"defender_faction": tgt_country["owner"],
		"attack_force": total_force_amount,
		"is_reinforcement": is_reinf
	}
