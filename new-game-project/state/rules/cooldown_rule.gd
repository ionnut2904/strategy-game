extends BaseRule

func get_dependencies() -> Array[String]:
	return ["cooldowns"]

func execute(context: RuleDataContext, delta: float, _tick_result: Dictionary) -> void:
	var cooldowns = context.get_cooldowns()
	if cooldowns.is_empty():
		return
		
	var to_remove = []
	for code in cooldowns.keys():
		cooldowns[code] -= delta
		if cooldowns[code] <= 0:
			to_remove.append(code)
			
	for code in to_remove:
		context.remove_cooldown(code)
