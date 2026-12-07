class_name RulesPipeline
extends RefCounted

var rules: Array[BaseRule] = []

func _init():
	# Standard order of execution
	rules = [
		preload("res://state/rules/cooldown_rule.gd").new(),
		preload("res://state/rules/entrenchment_rule.gd").new(),
		preload("res://state/rules/operations_rule.gd").new(),
		preload("res://state/rules/economy_rule.gd").new(),
		preload("res://state/rules/diplomacy_rule.gd").new(),
		preload("res://state/rules/ai_decision_rule.gd").new()
	]

# Executed every frame/tick
func execute(delta: float) -> Dictionary:
	var context = RuleDataContext.new(
		GameState.countries,
		GameState.faction_stockpiles,
		GameState.faction_incomes,
		GameRules.cooldowns,
		GameRules.entrenched_countries,
		GameRules.active_operations
	)
	
	var tick_result = {
		"growth_occurred": false,
		"grown_regions": [],
		"ai_attacks": [],
		"finished_operations": [],
		"canceled_operations": []
	}
	
	for rule in rules:
		context.active_dependencies = rule.get_dependencies()
		rule.execute(context, delta, tick_result)
		
	return tick_result

# Helper to find a rule by type
func get_rule(rule_script: Script) -> BaseRule:
	for rule in rules:
		if rule.get_script() == rule_script:
			return rule
	return null

# Dynamic modification API
func add_rule(rule: BaseRule):
	rules.append(rule)

func remove_rule(rule: BaseRule):
	rules.erase(rule)

func remove_rule_by_type(rule_script: Script):
	var to_remove = []
	for rule in rules:
		if rule.get_script() == rule_script:
			to_remove.append(rule)
	for rule in to_remove:
		rules.erase(rule)

func clear_rules():
	rules.clear()
