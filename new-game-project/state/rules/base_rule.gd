extends RefCounted
class_name BaseRule

# Returns an array of keys representing data dependencies.
# Valid values: "countries", "stockpiles", "incomes", "cooldowns", "entrenched", "operations"
func get_dependencies() -> Array[String]:
	return []

# Executes the rule logic.
# context: RuleDataContext providing restricted state access.
# delta: Time elapsed.
# tick_result: Dictionary for compiling loop outcomes for main.gd visualization.
func execute(_context: RuleDataContext, _delta: float, _tick_result: Dictionary) -> void:
	pass
