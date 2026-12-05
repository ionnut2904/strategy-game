extends BaseRule

var growth_timer: float = 0.0

func get_dependencies() -> Array[String]:
	return ["countries", "stockpiles", "incomes"]

func execute(context: RuleDataContext, delta: float, tick_result: Dictionary) -> void:
	var countries = context.get_countries()
	var stockpiles = context.get_stockpiles()
	
	growth_timer += delta
	if growth_timer >= GameRules.GROWTH_INTERVAL:
		growth_timer = 0.0
		tick_result["growth_occurred"] = true
		
		# 2.1 Accumulate passive resources (Coal, Iron, Oil) scaled by 5.0 seconds
		for faction in stockpiles.keys():
			if faction == "neutral":
				continue
			var income = GameState.faction_incomes[faction]
			
			context.modify_stockpile(faction, "coal", income["coal"] * 5.0)
			context.modify_stockpile(faction, "iron", income["iron"] * 5.0)
			context.modify_stockpile(faction, "oil", income["oil"] * 5.0)
			
		# 2.2 Passive Money Growth and Troop Maintenance (Optimized: O(1) cache access)
		var owned_provinces = context.get_faction_province_counts()
		var faction_troops = context.get_faction_troop_counts()
				
		for faction in stockpiles.keys():
			if faction == "neutral":
				continue
			var stockpile = stockpiles[faction]
			var count = owned_provinces.get(faction, 0)
			
			if count > 0:
				var coal_bonus = 1.0
				if stockpile["coal"] > 10.0:
					coal_bonus = 1.25
				elif stockpile["coal"] <= 0.0:
					coal_bonus = 0.5
					
				var base_money_growth = count * 1.0 * GameRules.GROWTH_INTERVAL
				var money_earned = base_money_growth * coal_bonus
				
				var total_troops = faction_troops.get(faction, 0)
				var troop_maintenance = total_troops * GameRules.TROOP_MAINTENANCE_COST
				
				var state_maintenance = count * GameRules.STATE_MAINTENANCE_COST
				
				var net_change = money_earned - troop_maintenance - state_maintenance
				var new_val = stockpile["money"] + net_change
				
				if new_val < 0.0:
					var deficit = -new_val
					context.modify_stockpile(faction, "money", -stockpile["money"])
					
					var desertions = int(ceil(deficit / 0.1))
					if desertions > 0:
						var faction_countries = []
						for code in countries.keys():
							var c = countries[code]
							if c["owner"] == faction and c["army_strength"] > 1:
								faction_countries.append(c)
								
						while desertions > 0 and not faction_countries.is_empty():
							faction_countries = faction_countries.filter(func(c): return c["army_strength"] > 1)
							if faction_countries.is_empty():
								break
							var target_c = faction_countries.pick_random()
							context.modify_country_army_strength(target_c["id"], -1)
							desertions -= 1
							if not target_c["id"] in tick_result["grown_regions"]:
								tick_result["grown_regions"].append(target_c["id"])
				else:
					context.modify_stockpile(faction, "money", net_change)
					
				if MultiplayerManager.is_faction_human(faction):
					print("PLAYER_ECONOMY_TICK: faction=", faction, " provinces=", count, " base_income=", base_money_growth, " coal_bonus=", coal_bonus, " troops=", total_troops, " troop_maint=", troop_maintenance, " state_maint=", state_maintenance, " money=", stockpile["money"])
		
		# Recalculate incomes after growth/maintenance changes
		GameState.update_faction_incomes()
