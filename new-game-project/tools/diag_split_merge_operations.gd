extends SceneTree

## Regression probe for the split-child merge / stale-operation crash
## (`Invalid access to property or key 'TWN_ai_red'` at operations_rule.gd:35).
##
## A partial conquest creates `{country}_{attacker}`. AI operations launched from that child
## store only `{code, force}` sources (no path), so operations_rule's fallback reads
## `countries[src["code"]]`. When the parent is fully conquered and
## map_2d.merge_back_split_countries() erases the child, those operations keep the deleted key
## and the next tick crashes.
##
## Verifies:
##  1. a split child exists and operations reference it as source / path node / target /
##     staged waiting source;
##  2. merging the child back remaps every reference to the parent (no erased keys survive);
##  3. a full rules tick runs with those remapped operations;
##  4. a defensive operation with an unknown source is canceled instead of crashing;
##  5. an operation whose target was erased is dropped instead of reaching resolution.
##
## Run: godot --headless --path new-game-project --log-file out.log -s res://tools/diag_split_merge_operations.gd
## Prints SPLITOPS_PASS / SPLITOPS_FAIL (exit 0 / 1).

const MAX_FRAMES := 600
const CONQUEST_FACTION := "ai_red"

var _main: Node = null
var _gs: Node = null
var _gr: Node = null
var _m2d: Node = null
var _frames := 0
var _checks := 0
var _failures := 0
var _ran := false


func _process(_delta: float) -> bool:
	_frames += 1
	if _frames > MAX_FRAMES:
		print("SPLITOPS|TIMEOUT|frame=", _frames)
		quit(1)
		return true
	if _main == null:
		if _frames < 2:
			return false
		var scene: PackedScene = load("res://scenes/main.tscn")
		_main = scene.instantiate()
		root.add_child(_main)
		current_scene = _main
		return false
	if _gs == null:
		_gs = root.get_node_or_null("GameState")
		if _gs == null or (_gs.get("countries") as Dictionary).is_empty():
			return false
	if _gr == null:
		_gr = root.get_node_or_null("GameRules")
		if _gr == null:
			return false
	if _m2d == null:
		_m2d = _main.get("map_2d")
		if _m2d == null:
			_expect(false, "main exposes map_2d")
			_finish()
			return true
		_run()
		_finish()
		return true
	return false


func _run() -> void:
	if _ran:
		return
	_ran = true
	_gs.set("current_phase", "playing")
	_gr.call("clear_rules_state")
	_m2d.call("scale_polygons")

	var pair := _pick_split_pair()
	var parent_code: String = pair[0]
	var source_code: String = pair[1]
	_expect(parent_code != "" and source_code != "", "found a country pair for the split")
	if parent_code == "" or source_code == "":
		return

	_m2d.call("split_country_state", parent_code, source_code, 0.50, CONQUEST_FACTION)
	var child := parent_code + "_" + CONQUEST_FACTION
	var countries: Dictionary = _gs.get("countries")
	_expect(countries.has(child), "split created the conquest child " + child)
	if not countries.has(child):
		print("SPLITOPS|setup failed: split_country_state did not create ", child)
		return
	print("SPLITOPS|split|parent=", parent_code, "|child=", child)

	# 1. Four operation shapes, all pointing at the child that is about to disappear.
	var target_country := _other_country(child)
	var source_op := _make_op([{"code": child, "force": 5}], parent_code, CONQUEST_FACTION)
	var path_op := _make_op([{"code": parent_code, "force": 3, "path": [parent_code, child]}],
		target_country, CONQUEST_FACTION)
	var target_op := _make_op([{"code": parent_code, "force": 2}], child, "ai_green")
	var staged_op := _make_op([{"code": parent_code, "force": 4, "path": [parent_code, target_country]}],
		target_country, CONQUEST_FACTION)
	staged_op["is_staged"] = true
	staged_op["waiting_for_sources"] = [child]
	var ops: Array = _gr.get("active_operations")
	ops.append(source_op)
	ops.append(path_op)
	ops.append(target_op)
	ops.append(staged_op)

	# Full conquest by the child's faction: the parent now owns the child's territory, so the
	# merge-back erases the child key.
	_gs.call("set_country_owner", parent_code, CONQUEST_FACTION)
	_m2d.call("merge_back_split_countries", parent_code, CONQUEST_FACTION)
	_expect(not countries.has(child), "merge-back erased the conquest child")
	_expect(not _has_missing_operation_refs(), "merge-back left no operation referencing an erased key")

	# 2. Every reference must now resolve to the parent.
	_expect(_first_source_code(source_op) == parent_code,
		"AI-style source (no path) remapped to the parent")
	_expect(_path_has(path_op, parent_code) and not _path_has(path_op, child),
		"path node remapped to the parent")
	_expect(String(target_op["target_code"]) == parent_code, "operation target remapped to the parent")
	_expect((staged_op["waiting_for_sources"] as Array).has(parent_code)
		and not (staged_op["waiting_for_sources"] as Array).has(child),
		"staged waiting source remapped to the parent")
	print("SPLITOPS|remap|source=", _first_source_code(source_op),
		"|path=", (path_op["sources"][0].get("path", [])),
		"|target=", target_op["target_code"],
		"|waiting=", staged_op["waiting_for_sources"])

	# 3. A real rules tick must run cleanly with the remapped operations.
	_gr.call("process_game_tick", 0.01)
	_expect(not _has_missing_operation_refs(),
		"rules tick left no operation referencing an erased key")

	# 4. Defensive net: an unknown source is canceled, not read from countries.
	var bad_source_op := _make_op([{"code": "ZZZ_missing_source", "force": 1}],
		target_country, "ai_green")
	ops.append(bad_source_op)
	_gr.call("process_game_tick", 0.01)
	_expect(not (ops as Array).has(bad_source_op),
		"operation with an unknown source was canceled by the rules tick")

	# 5. Defensive net: an erased target is dropped before resolution can index it.
	var bad_target_op := _make_op([{"code": parent_code, "force": 1}],
		"ZZZ_missing_target", CONQUEST_FACTION)
	ops.append(bad_target_op)
	_gr.call("process_game_tick", 0.01)
	_expect(not (ops as Array).has(bad_target_op),
		"operation with an unknown target was dropped by the rules tick")
	_expect(not _has_missing_operation_refs(),
		"defensive tick left no operation referencing an erased key")

	# 6. End-to-end: a real conquest resolved through main.process_game_loop() must merge the
	#    child, remap the resolving operation and visualize without touching an erased key.
	_gr.call("clear_rules_state")
	var pair2 := _pick_split_pair()
	_expect(pair2[0] != "" and pair2[1] != "", "found a country pair for the resolved conquest")
	if pair2[0] == "" or pair2[1] == "":
		return
	var conquer_parent: String = pair2[0]
	_m2d.call("split_country_state", conquer_parent, pair2[1], 0.40, "ai_green")
	var conquer_child := conquer_parent + "_ai_green"
	_expect(countries.has(conquer_child), "second split created " + conquer_child)
	if not countries.has(conquer_child):
		return
	countries[conquer_child]["army_strength"] = 500
	_gs.call("set_country_owner", conquer_parent, "neutral")
	countries[conquer_parent]["army_strength"] = 5
	var finish_op := _make_op([{"code": conquer_child, "force": 500}], conquer_parent, "ai_green")
	finish_op["total_force"] = 500
	finish_op["duration"] = 0.01
	ops.append(finish_op)
	_main.call("process_game_loop", 0.01)
	_expect(not countries.has(conquer_child),
		"resolved conquest merged the child through the real game loop")
	_expect(String(countries.get(conquer_parent, {}).get("owner", "")) == "ai_green",
		"resolved conquest changed the parent owner")
	_expect(not (ops as Array).has(finish_op), "resolved operation left the active list")
	_expect(not _has_missing_operation_refs(),
		"resolved conquest left no operation referencing an erased key")
	print("SPLITOPS|resolved|parent=", conquer_parent, "|owner=",
		countries.get(conquer_parent, {}).get("owner", ""), "|ops=", (ops as Array).size())


func _pick_split_pair() -> Array:
	var countries: Dictionary = _gs.get("countries")
	var target := "TWN" if countries.has("TWN") else ""
	if target == "" or (countries[target]["polygons"] as Array).is_empty():
		for code in countries.keys():
			if (countries[code]["polygons"] as Array).size() > 0:
				target = String(code)
				break
	var source := ""
	if target != "":
		for n in countries[target].get("neighbors", []):
			source = String(n)
			break
	if source == "":
		for code in countries.keys():
			if String(code) != target:
				source = String(code)
				break
	return [target, source]


func _other_country(exclude: String) -> String:
	for code in (_gs.get("countries") as Dictionary).keys():
		if String(code) != exclude and not String(code).begins_with(exclude + "_"):
			return String(code)
	return exclude


func _make_op(sources: Array, target_code: String, attacker_faction: String) -> Dictionary:
	var target_owner := "neutral"
	var countries: Dictionary = _gs.get("countries")
	if countries.has(target_code):
		target_owner = String(countries[target_code]["owner"])
	return {
		"sources": sources,
		"target_code": target_code,
		"attacker_faction": attacker_faction,
		"defender_faction": target_owner,
		"is_reinforcement": false,
		"total_force": 1,
		"duration": 999.0,
		"progress": 0.0,
		"canceled": false,
		"is_staged": false,
		"waiting_for_sources": [],
	}


func _first_source_code(op: Dictionary) -> String:
	var sources: Array = op.get("sources", [])
	return String(sources[0].get("code", "")) if not sources.is_empty() else ""


func _path_has(op: Dictionary, code: String) -> bool:
	var sources: Array = op.get("sources", [])
	for src in sources:
		for node in src.get("path", []):
			if String(node) == code:
				return true
	return false


func _has_missing_operation_refs() -> bool:
	var countries: Dictionary = _gs.get("countries")
	for op in (_gr.get("active_operations") as Array):
		if not countries.has(String(op.get("target_code", ""))):
			return true
		for src in op.get("sources", []):
			if not countries.has(String(src.get("code", ""))):
				return true
			for node in src.get("path", []):
				if not countries.has(String(node)):
					return true
		for waiting in op.get("waiting_for_sources", []):
			if not countries.has(String(waiting)):
				return true
	return false


func _expect(cond: bool, what: String) -> void:
	_checks += 1
	if cond:
		print("SPLITOPS|PASS|", what)
	else:
		_failures += 1
		print("SPLITOPS|FAIL|", what)


func _finish() -> void:
	var ok := _failures == 0
	print("SPLITOPS|checks=", _checks, "|failures=", _failures)
	print("SPLITOPS_" + ("PASS" if ok else "FAIL"))
	quit(0 if ok else 1)
