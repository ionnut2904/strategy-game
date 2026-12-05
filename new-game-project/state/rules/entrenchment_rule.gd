extends BaseRule

func get_dependencies() -> Array[String]:
	return ["entrenched"]

func execute(context: RuleDataContext, delta: float, _tick_result: Dictionary) -> void:
	var entrenched = context.get_entrenched()
	if entrenched.is_empty():
		return
		
	var to_remove = []
	for code in entrenched.keys():
		entrenched[code] -= delta
		if entrenched[code] <= 0:
			to_remove.append(code)
			
	for code in to_remove:
		context.remove_entrenched(code)
