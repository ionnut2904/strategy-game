extends BaseRule

var growth_timer: float = 0.0

func get_dependencies() -> Array[String]:
	return ["countries", "stockpiles", "incomes"]

func execute(context: RuleDataContext, delta: float, tick_result: Dictionary) -> void:
	var countries = context.get_countries()
	if countries.is_empty():
		return

	# Accumulate real time and run whole GROWTH_INTERVAL steps, preserving the
	# remainder so 4x speed does not drift.
	growth_timer += delta
	if growth_timer < GameRules.GROWTH_INTERVAL:
		return
	var steps := int(growth_timer / GameRules.GROWTH_INTERVAL)
	growth_timer -= float(steps) * GameRules.GROWTH_INTERVAL
	var interval := float(steps) * GameRules.GROWTH_INTERVAL
	tick_result["growth_occurred"] = true

	var stockpiles = context.get_stockpiles()
	var incomes = context.get_incomes()

	# 1. Resource accrual. The per-second rates already include real endowments
	# (D8), factories, and the occupation discount; this is the single place
	# stockpiles are credited.
	for faction in stockpiles.keys():
		if faction == "neutral":
			continue
		var income: Dictionary = incomes.get(faction, {})
		context.modify_stockpile(faction, "coal", float(income.get("coal", 0.0)) * interval)
		context.modify_stockpile(faction, "iron", float(income.get("iron", 0.0)) * interval)
		context.modify_stockpile(faction, "oil", float(income.get("oil", 0.0)) * interval)

	# 2. Money, desertion, and manpower regeneration.
	var owned_provinces = context.get_faction_province_counts()
	var faction_troops = context.get_faction_troop_counts()
	for faction in stockpiles.keys():
		if faction == "neutral":
			continue
		var count := int(owned_provinces.get(faction, 0))
		if count <= 0:
			continue
		var stockpile: Dictionary = stockpiles[faction]
		var income: Dictionary = incomes.get(faction, {})
		var net_change := float(income.get("money", 0.0)) * interval
		var new_val := float(stockpile["money"]) + net_change

		if new_val < 0.0:
			var deficit := -new_val
			context.modify_stockpile(faction, "money", -float(stockpile["money"]))

			var desertions := int(ceil(deficit / 0.1))
			if desertions > 0:
				var faction_countries := []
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

		# Manpower regen: population share per second, reduced in occupied
		# territory, capped by the country's recruitable pool.
		for code in countries.keys():
			var c = countries[code]
			if c["owner"] != faction:
				continue
			var max_pool := float(c.get("manpower_max", 0.0))
			if max_pool <= 0.0:
				continue
			var occupation := GameState.get_occupation_factor(code)
			var regen := float(c.get("population", 0.0)) * GameRules.MANPOWER_REGEN_SHARE_PER_SEC * interval * occupation
			c["manpower"] = minf(max_pool, float(c.get("manpower", 0.0)) + regen)

		if MultiplayerManager.is_faction_human(faction):
			print("PLAYER_ECONOMY_TICK: faction=", faction, " provinces=", count,
				" money_rate=", income.get("money", 0.0),
				" coal_rate=", income.get("coal", 0.0),
				" iron_rate=", income.get("iron", 0.0),
				" oil_rate=", income.get("oil", 0.0),
				" troops=", faction_troops.get(faction, 0),
				" manpower=", str(GameState.faction_manpower.get(faction, 0.0)))

	# Recalculate the displayed/next-tick rates after ownership, factories, or
	# stockpile thresholds changed.
	GameState.update_faction_incomes()
