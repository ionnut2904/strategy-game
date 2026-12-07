extends SceneTree
## Diplomacy v1 diagnostic probe (Milestone A1).
##
## Sections:
##   1.  Initial state — every faction pair Neutral at 0 opinion, aggression 0.
##   2.  Opinion drift — pairs drift toward 0 each tick; coalition locks block drift.
##   3.  Donations — send_money transfers funds and grants capped opinion.
##   4.  Unprovoked attack — victim tanks, aggressor gains aggression, bystanders sour.
##   5.  NAP break — attack on a NAP partner: war, big hit, aggression spike, deals die.
##   6.  Alliance drag-in — attacking a member declares war on both members' allies.
##   7.  Coalitions — aggression threshold forms/locks a coalition; decay dissolves it.
##   8.  AI acceptance — opinion thresholds; the AI never allies the military leader.
##   9.  Trade income — deals boost money income; war cancels them.
##   10. Sanctions — income cut + opinion hit; lifting restores income.
##   11. War gating — validate_attack/validate_multi_attack refuse undeclared faction
##       attacks; neutral targets stay free; declared war unlocks the attack.
##   12. AI war declarations — opinion <= -60 triggers a declaration on cooldown.
##   13. AI->AI proposals — pact forms through the proposal waves.
##   14. AI->player proposals — pending proposal + Accept via respond_to_proposal.
##   15. White peace — player-proposed (accept when losing, refuse when winning)
##       and AI-sued peace via the proposal popup; status quo, back to Neutral.
##   16. Elimination — a faction with no countries is cleaned up once.
##   17. Performance — 1000 diplomacy-only ticks, ms/tick report.
##
## Determinism notes: the pipeline is isolated to the DiplomacyRule (no economy/AI
## noise); randomized proposal waves are retried in bounded loops; save/load and
## UI are NOT covered here (smoke test covers the full pipeline boot).
##
## Run: godot --headless --path new-game-project --log-file out.log -s res://tools/diag_diplomacy.gd
## Prints DIPLPASS or DIPLFAIL (exit 0 / 1).

const EPS := 0.001

var _frames := 0
var _failures := 0
var _gs: Node = null
var _gr: Node = null
var _diplo_rule = null

# Controlled world: one country per faction, all others neutral.
var _src := ""        # player home
var _tgt_red := ""    # ai_red home (neighbor of _src)
var _tgt_green := ""  # ai_green home
var _tgt_yellow := "" # ai_yellow home

func _initialize() -> void:
	print("DIPL_START")

func _process(_delta: float) -> bool:
	_frames += 1
	if _gs == null:
		_gs = root.get_node_or_null("GameState")
		if _gs == null or _gs.get("countries").is_empty():
			return false
		_gr = root.get_node_or_null("GameRules")
		if _gr == null:
			_failures += 1
			print("FAIL  GameRules autoload missing")
			_finish()
			return true
		_isolate_pipeline()
		_setup_world()
		_run_all()
		_finish()
		return true
	return false

func _check(label: String, cond: bool) -> void:
	if cond:
		print("PASS  ", label)
	else:
		_failures += 1
		print("FAIL  ", label)

func _finish() -> void:
	print("DIPL", "PASS" if _failures == 0 else "FAIL", " failures=", _failures)
	quit(0 if _failures == 0 else 1)

# Keep only the DiplomacyRule in the pipeline so ticks are deterministic.
# (pipeline.rules is a typed Array[BaseRule] — remove_rule is the safe path.)
func _isolate_pipeline() -> void:
	var pipeline = _gr.get("pipeline")
	for r in pipeline.get("rules").duplicate():
		if r.get_script().resource_path == "res://state/rules/diplomacy_rule.gd":
			_diplo_rule = r
		else:
			pipeline.call("remove_rule", r)
	_check("diplomacy rule found in pipeline", _diplo_rule != null)
	_check("pipeline isolated to diplomacy rule", pipeline.get("rules").size() == 1)

func _setup_world() -> void:
	var countries: Dictionary = _gs.get("countries")
	for code in countries.keys():
		if _gr.call("get_neighbors", code).size() > 0:
			_src = String(code)
			break
	var nb: Array = _gr.call("get_neighbors", _src)
	_tgt_red = String(nb[0])
	_tgt_green = ""
	_tgt_yellow = ""
	for n in nb:
		if String(n) != _tgt_red and _tgt_green == "":
			_tgt_green = String(n)
	for code in countries.keys():
		var c := String(code)
		if c != _src and c != _tgt_red and c != _tgt_green:
			_tgt_yellow = c
			break
	_assign_owners()
	_gs.set("current_phase", "playing")

func _assign_owners() -> void:
	var countries: Dictionary = _gs.get("countries")
	for code in countries.keys():
		countries[code]["owner"] = "neutral"
	countries[_src]["owner"] = "player"
	countries[_src]["army_strength"] = 60 # player is the military leader
	countries[_tgt_red]["owner"] = "ai_red"
	countries[_tgt_red]["army_strength"] = 50
	countries[_tgt_green]["owner"] = "ai_green"
	countries[_tgt_green]["army_strength"] = 50
	countries[_tgt_yellow]["owner"] = "ai_yellow"
	countries[_tgt_yellow]["army_strength"] = 50
	_gs.call("update_faction_incomes")

func _reset_world() -> void:
	_gs.call("reset_diplomacy")
	_gr.call("clear_rules_state") # cooldowns + all rule runtime timers
	_assign_owners()
	_gs.set("current_phase", "playing")
	var stockpiles: Dictionary = _gs.get("faction_stockpiles")
	stockpiles["player"]["money"] = 1000.0
	stockpiles["ai_red"]["money"] = 100.0
	stockpiles["ai_green"]["money"] = 100.0
	stockpiles["ai_yellow"]["money"] = 100.0

func _tick(delta: float) -> void:
	_gr.call("process_game_tick", delta)

func _op(fa: String, fb: String) -> float:
	return float(_gs.call("get_diplomacy_opinion", fa, fb))

func _st(fa: String, fb: String) -> String:
	return String(_gs.call("get_diplomacy_status", fa, fb))

func _run_all() -> void:
	_test_initial_state()
	_test_drift_and_locks()
	_test_donation()
	_test_unprovoked_attack()
	_test_nap_break()
	_test_alliance_drag_in()
	_test_coalition()
	_test_ai_acceptance()
	_test_trade_income()
	_test_sanctions()
	_test_war_gating()
	_test_ai_war_declaration()
	_test_ai_to_ai_proposal()
	_test_ai_to_player_proposal()
	_test_white_peace()
	_test_elimination()
	_test_performance()

# --- 1. Initial state ---
func _test_initial_state() -> void:
	print("--- 1. Initial state ---")
	_reset_world()
	var all_zero := true
	var all_neutral := true
	for a in _gs.get("DIPLOMACY_FACTIONS"):
		for b in _gs.get("DIPLOMACY_FACTIONS"):
			if a == b:
				continue
			if _op(String(a), String(b)) != 0.0:
				all_zero = false
			if _st(String(a), String(b)) != "neutral":
				all_neutral = false
	_check("all 12 ordered pairs start at opinion 0", all_zero)
	_check("all pairs start Neutral", all_neutral)
	var agg_zero := true
	for f in _gs.get("DIPLOMACY_FACTIONS"):
		if float(_gs.get("diplomacy_aggression").get(f, -1.0)) != 0.0:
			agg_zero = false
	_check("all aggression meters start at 0", agg_zero)
	_check("no trade deals / sanctions / proposals / coalitions",
		(_gs.get("diplomacy_trade_deals") as Array).is_empty()
		and (_gs.get("diplomacy_sanctions") as Dictionary).is_empty()
		and (_gs.get("diplomacy_pending_proposals") as Array).is_empty()
		and (_gs.get("diplomacy_coalitions") as Dictionary).is_empty())

# --- 2. Opinion drift + locks ---
func _test_drift_and_locks() -> void:
	print("--- 2. Opinion drift and coalition locks ---")
	_reset_world()
	_gs.call("set_diplomacy_opinion", "player", "ai_red", -30.0)
	_gs.call("set_diplomacy_opinion", "player", "ai_green", -30.0)
	_gs.call("lock_diplomacy_opinion", "player", "ai_green")
	_tick(1.0)
	var drifted: float = _op("player", "ai_red")
	var expected: float = -30.0 + float(_gr.get("DIPLOMACY_CONFIG")["opinion_drift_rate"]) * 1.0
	_check("unlocked opinion drifts toward 0 (-30 -> %.1f)" % expected, abs(drifted - expected) < EPS)
	_check("locked opinion does not drift", _op("player", "ai_green") == -30.0)
	_gs.call("unlock_diplomacy_opinion", "player", "ai_green")
	_tick(1.0)
	_check("unlocked opinion drifts again after unlock", _op("player", "ai_green") > -30.0)

# --- 3. Donations ---
func _test_donation() -> void:
	print("--- 3. Donations (send_money) ---")
	_reset_world()
	var p_money_before: float = float(_gs.get("faction_stockpiles")["player"]["money"])
	var r_money_before: float = float(_gs.get("faction_stockpiles")["ai_red"]["money"])
	var err := String(_gr.call("send_money", "ai_red", 200.0))
	_check("send_money returns success", err == "")
	_check("sender money deducted", abs(float(_gs.get("faction_stockpiles")["player"]["money"]) - (p_money_before - 200.0)) < EPS)
	_check("receiver money credited", abs(float(_gs.get("faction_stockpiles")["ai_red"]["money"]) - (r_money_before + 200.0)) < EPS)
	_check("opinion gain = 200 * 0.05 = 10", abs(_op("ai_red", "player") - 10.0) < EPS)
	# Cap: 600 * 0.05 = 30 would overflow the 25 cap (player can afford it)
	var err2 := String(_gr.call("send_money", "ai_red", 600.0))
	_check("second donation succeeds", err2 == "")
	_check("opinion gain is capped at 25 (total 35)", abs(_op("ai_red", "player") - 35.0) < EPS)
	var err3 := String(_gr.call("send_money", "ai_red", 99999.0))
	_check("overdraft is rejected", err3 == "Not enough money.")
	var err4 := String(_gr.call("send_money", "player", 100.0))
	_check("self-send is rejected", err4 == "You cannot send money to yourself.")
	_check("donation event logged", _event_kinds().has("donation"))

func _event_kinds() -> Array:
	var kinds := []
	for e in _gs.get("diplomacy_event_log"):
		kinds.append(String(e["kind"]))
	return kinds

# --- 4. Unprovoked attack ---
func _test_unprovoked_attack() -> void:
	print("--- 4. Unprovoked attack reaction ---")
	_reset_world()
	_gr.call("notify_attack_launched", "ai_red", "player", _src)
	_check("victim opinion -20", abs(_op("player", "ai_red") - (-20.0)) < EPS)
	_check("aggressor aggression +15", abs(float(_gs.get("diplomacy_aggression")["ai_red"]) - 15.0) < EPS)
	_check("bystander ai_green sour -5", abs(_op("ai_green", "ai_red") - (-5.0)) < EPS)
	_check("bystander ai_yellow sour -5", abs(_op("ai_yellow", "ai_red") - (-5.0)) < EPS)
	_check("unprovoked event logged", _event_kinds().has("unprovoked"))
	# Neutral targets carry no diplomatic weight
	_gr.call("notify_attack_launched", "ai_red", "neutral", _tgt_yellow)
	_check("attack on neutral changes nothing", _op("player", "ai_red") == -20.0 and float(_gs.get("diplomacy_aggression")["ai_red"]) == 15.0)

# --- 5. NAP break ---
func _test_nap_break() -> void:
	print("--- 5. NAP broken by attack ---")
	_reset_world()
	_gs.call("set_diplomacy_status", "player", "ai_green", "nap")
	_gs.call("set_diplomacy_status", "ai_green", "player", "nap")
	_gs.get("diplomacy_trade_deals").append({"from": "player", "to": "ai_green"})
	_gr.call("notify_attack_launched", "player", "ai_green", _tgt_green)
	_check("status becomes war (both ways)", _st("player", "ai_green") == "war" and _st("ai_green", "player") == "war")
	_check("victim opinion -55 (ally hit + NAP extra)", abs(_op("ai_green", "player") - (-55.0)) < EPS)
	_check("aggressor aggression +25", abs(float(_gs.get("diplomacy_aggression")["player"]) - 25.0) < EPS)
	_check("bystander ai_red sour -5", abs(_op("ai_red", "player") - (-5.0)) < EPS)
	_check("trade deal between the pair cancelled", (_gs.get("diplomacy_trade_deals") as Array).is_empty())
	_check("pact_broken event logged", _event_kinds().has("pact_broken"))

# --- 6. Alliance drag-in ---
func _test_alliance_drag_in() -> void:
	print("--- 6. Alliance defense (drag-in) ---")
	# A. Pact-breaking attack: the attacker is allied with the victim.
	_reset_world()
	_gs.call("set_diplomacy_status", "ai_yellow", "ai_red", "allied")
	_gs.call("set_diplomacy_status", "ai_red", "ai_yellow", "allied")
	_gs.call("set_diplomacy_status", "player", "ai_red", "allied")
	_gs.call("set_diplomacy_status", "ai_red", "player", "allied")
	_gr.call("notify_attack_launched", "ai_yellow", "ai_red", _tgt_red)
	_check("pact break sets war (both ways)", _st("ai_yellow", "ai_red") == "war" and _st("ai_red", "ai_yellow") == "war")
	_check("victim opinion -60 (ally hit + alliance extra)", abs(_op("ai_red", "ai_yellow") - (-60.0)) < EPS)
	_check("aggressor aggression +40", abs(float(_gs.get("diplomacy_aggression")["ai_yellow"]) - 40.0) < EPS)
	_check("victim ally player dragged into war", _st("player", "ai_yellow") == "war" and _st("ai_yellow", "player") == "war")
	_check("dragged ally opinion -45 (-5 bystander, -40 drag)", abs(_op("player", "ai_yellow") - (-45.0)) < EPS)
	_check("drag-in war event logged", _event_kinds().has("war_declared"))
	# B. Attack during an ongoing war: drag-in only, no pact-break penalties.
	_reset_world()
	_gs.call("set_diplomacy_status", "player", "ai_green", "allied")
	_gs.call("set_diplomacy_status", "ai_green", "player", "allied")
	_gs.call("set_diplomacy_status", "ai_yellow", "ai_green", "war")
	_gs.call("set_diplomacy_status", "ai_green", "ai_yellow", "war")
	_gr.call("notify_attack_launched", "ai_yellow", "ai_green", _tgt_green)
	_check("ongoing war: no extra opinion/aggression penalty", _op("ai_green", "ai_yellow") == 0.0 and float(_gs.get("diplomacy_aggression")["ai_yellow"]) == 0.0)
	_check("victim ally player dragged into war", _st("player", "ai_yellow") == "war")

# --- 7. Coalitions ---
func _test_coalition() -> void:
	print("--- 7. Defensive coalitions ---")
	_reset_world()
	_gs.get("diplomacy_aggression")["ai_red"] = 60.0
	_gs.call("set_diplomacy_opinion", "ai_green", "ai_red", -30.0) # below the bound -> joins
	_gs.call("set_diplomacy_opinion", "player", "ai_red", 5.0)     # above the bound -> stays out
	_tick(1.0)
	var coalitions: Dictionary = _gs.get("diplomacy_coalitions")
	_check("coalition formed against aggressor", coalitions.has("ai_red"))
	if coalitions.has("ai_red"):
		var members: Array = coalitions["ai_red"]
		_check("only low-opinion factions join", members.size() == 1 and members[0] == "ai_green")
	_check("member opinion locked", bool(_gs.call("is_diplomacy_pair_locked", "ai_green", "ai_red")))
	_check("coalition event logged", _event_kinds().has("coalition"))
	# Decay below the threshold dissolves it
	_gs.get("diplomacy_aggression")["ai_red"] = 10.0
	_tick(1.0)
	_check("coalition dissolved below threshold", not _gs.get("diplomacy_coalitions").has("ai_red"))
	_check("lock released on dissolve", not bool(_gs.call("is_diplomacy_pair_locked", "ai_green", "ai_red")))
	_check("coalition_end event logged", _event_kinds().has("coalition_end"))

# --- 8. AI acceptance model ---
func _test_ai_acceptance() -> void:
	print("--- 8. AI acceptance model ---")
	_reset_world()
	# NAP accepted at opinion >= 20
	_gs.call("set_diplomacy_opinion", "ai_green", "player", 25.0)
	var err := String(_gr.call("propose_nap", "ai_green"))
	_check("NAP accepted at opinion 25", err == "" and _st("player", "ai_green") == "nap")
	# NAP rejected at opinion 15, with a retry cooldown
	_reset_world()
	_gs.call("set_diplomacy_opinion", "ai_green", "player", 15.0)
	err = String(_gr.call("propose_nap", "ai_green"))
	_check("NAP rejected at opinion 15", err == "" and _st("player", "ai_green") == "neutral")
	_check("rejection event logged", _event_kinds().has("proposal_declined"))
	err = String(_gr.call("propose_nap", "ai_green"))
	_check("immediate retry hits the spam cooldown", err == "They need time to think — try again shortly.")
	# The AI never allies the military leader (player holds the biggest army)
	_reset_world()
	_gs.call("set_diplomacy_opinion", "ai_yellow", "player", 50.0)
	err = String(_gr.call("propose_alliance", "ai_yellow"))
	_check("alliance with the military leader refused", err == "" and _st("player", "ai_yellow") == "neutral")
	# ...and the refusal says why (leader rule), not a generic "declined"
	var leader_log := ""
	for e in _gs.get("diplomacy_event_log"):
		if String(e["kind"]) == "proposal_declined":
			leader_log = String(e["text"])
	_check("leader refusal explains itself", leader_log.contains("strongest military power"))
	# Trade accepted at opinion >= 10
	_reset_world()
	_gs.call("set_diplomacy_opinion", "ai_green", "player", 15.0)
	err = String(_gr.call("propose_trade", "ai_green"))
	_check("trade accepted at opinion 15", err == "" and (_gs.get("diplomacy_trade_deals") as Array).size() == 1)
	# War blocks proposals
	_reset_world()
	_gs.call("set_diplomacy_status", "player", "ai_red", "war")
	_gs.call("set_diplomacy_status", "ai_red", "player", "war")
	_gs.call("set_diplomacy_opinion", "ai_red", "player", 50.0)
	err = String(_gr.call("propose_nap", "ai_red"))
	_check("proposal to a war target is rejected", err.contains("at war"))

# --- 9. Trade income ---
func _test_trade_income() -> void:
	print("--- 9. Trade deal income ---")
	_reset_world()
	var incomes: Dictionary = _gs.get("faction_incomes")
	var before: float = float(incomes["player"]["money"])
	_gs.call("set_diplomacy_opinion", "ai_red", "player", 15.0)
	var err := String(_gr.call("propose_trade", "ai_red"))
	_check("trade signed", err == "" and (_gs.get("diplomacy_trade_deals") as Array).size() == 1)
	var after: float = float(_gs.get("faction_incomes")["player"]["money"])
	_check("trade deal boosts money income", after > before)
	# War cancels the deal and restores the baseline
	err = String(_gr.call("declare_war", "ai_red"))
	_check("war declared", err == "")
	_check("deal cancelled by war", (_gs.get("diplomacy_trade_deals") as Array).is_empty())
	var restored: float = float(_gs.get("faction_incomes")["player"]["money"])
	_check("income restored after cancellation", abs(restored - before) < EPS)

# --- 10. Sanctions ---
func _test_sanctions() -> void:
	print("--- 10. Sanctions ---")
	_reset_world()
	var before: float = float(_gs.get("faction_incomes")["ai_red"]["money"])
	var err := String(_gr.call("impose_sanctions", "ai_red"))
	_check("sanctions imposed", err == "")
	_check("sanction key recorded", (_gs.get("diplomacy_sanctions") as Dictionary).has("player|ai_red"))
	_check("target opinion -20", abs(_op("ai_red", "player") - (-20.0)) < EPS)
	var after: float = float(_gs.get("faction_incomes")["ai_red"]["money"])
	_check("sanctions cut income", after < before)
	err = String(_gr.call("impose_sanctions", "ai_red"))
	_check("double sanction is rejected", err == "Sanctions are already in place.")
	err = String(_gr.call("lift_sanctions", "ai_red"))
	_check("sanctions lifted", err == "")
	var restored: float = float(_gs.get("faction_incomes")["ai_red"]["money"])
	_check("income restored after lifting", abs(restored - before) < EPS)
	# Sanctions kill an existing deal between the pair
	_reset_world()
	_gs.get("diplomacy_trade_deals").append({"from": "player", "to": "ai_red"})
	_gs.call("update_faction_incomes")
	err = String(_gr.call("impose_sanctions", "ai_red"))
	_check("sanctions cancel the trade deal", err == "" and (_gs.get("diplomacy_trade_deals") as Array).is_empty())
# --- 11. War gating ---
func _test_war_gating() -> void:
	print("--- 11. Hybrid war gating ---")
	_reset_world()
	# Undeclared faction attack is refused by both validators
	var err_multi := String(_gr.call("validate_multi_attack", [_src], _tgt_red))
	_check("multi-attack refuses undeclared faction war", err_multi.contains("declare war first"))
	var err_single := String(_gr.call("validate_attack", _src, _tgt_red))
	_check("single attack refuses undeclared faction war", err_single.contains("declare war first"))
	# Neutral targets stay free — find a neutral neighbor of the player home
	var countries: Dictionary = _gs.get("countries")
	var neutral_nb := ""
	for n in _gr.call("get_neighbors", _src):
		if countries.has(n) and countries[n]["owner"] == "neutral":
			neutral_nb = String(n)
			break
	if neutral_nb != "":
		_check("neutral targets need no war declaration",
			String(_gr.call("validate_multi_attack", [_src], neutral_nb)) == "")
	# Declare war, then the attack validates
	var err_war := String(_gr.call("declare_war", "ai_red"))
	_check("declare_war succeeds", err_war == "")
	_check("war status set both ways", _st("player", "ai_red") == "war" and _st("ai_red", "player") == "war")
	_check("declaration hits target opinion -45", abs(_op("ai_red", "player") - (-45.0)) < EPS)
	_check("declaration adds +15 aggression to the declarer", abs(float(_gs.get("diplomacy_aggression")["player"]) - 15.0) < EPS)
	err_multi = String(_gr.call("validate_multi_attack", [_src], _tgt_red))
	_check("attack validates after declaration", err_multi == "")
	_check("declaration event logged", _event_kinds().has("war_declared"))
	# Declaring again is rejected
	err_war = String(_gr.call("declare_war", "ai_red"))
	_check("double declaration is rejected", err_war.contains("already at war"))
	# Neutral free-target path in validate_attack still works (regression guard)
	if neutral_nb != "":
		_check("validate_attack on a neutral neighbor still validates",
			String(_gr.call("validate_attack", _src, neutral_nb)) == "")

# --- 12. AI war declarations ---
func _test_ai_war_declaration() -> void:
	print("--- 12. AI war declarations ---")
	_reset_world()
	_gs.call("set_diplomacy_opinion", "ai_green", "player", -70.0)
	_diplo_rule.call("_check_ai_war_declarations", 31.0) # past the declaration cooldown
	_check("deeply disliked faction gets declared on", _st("ai_green", "player") == "war" and _st("player", "ai_green") == "war")
	_check("victim opinion takes the declaration hit -45", abs(_op("player", "ai_green") - (-45.0)) < EPS)
	_check("AI declarer gains +15 aggression", abs(float(_gs.get("diplomacy_aggression")["ai_green"]) - 15.0) < EPS)
	# Pacts are respected: ai_red will not declare on an NAP partner
	_reset_world()
	_gs.call("set_diplomacy_status", "ai_red", "ai_green", "nap")
	_gs.call("set_diplomacy_status", "ai_green", "ai_red", "nap")
	_gs.call("set_diplomacy_opinion", "ai_red", "ai_green", -70.0)
	_diplo_rule.call("_check_ai_war_declarations", 31.0)
	_check("AI respects its NAP when declaring war", _st("ai_red", "ai_green") == "nap")

# --- 13. AI -> AI proposals ---
func _test_ai_to_ai_proposal() -> void:
	print("--- 13. AI-to-AI proposals ---")
	_reset_world()
	_gs.call("set_diplomacy_opinion", "ai_red", "ai_green", 50.0)
	_gs.call("set_diplomacy_opinion", "ai_green", "ai_red", 50.0)
	var formed := false
	for i in range(300):
		_diplo_rule.call("_run_ai_proposals")
		if _st("ai_red", "ai_green") != "neutral":
			formed = true
			break
	_check("AI-to-AI pact forms through proposal waves", formed)
	if formed:
		_check("signed pact event logged", _event_kinds().has("nap_signed") or _event_kinds().has("alliance_signed") or _event_kinds().has("trade_signed"))

# --- 14. AI -> player proposals ---
func _test_ai_to_player_proposal() -> void:
	print("--- 14. AI-to-player proposals ---")
	_reset_world()
	_gs.call("set_diplomacy_opinion", "ai_green", "player", 25.0) # NAP band
	var found := false
	var proposal_id := 0
	for i in range(400):
		_diplo_rule.call("_run_ai_proposals")
		for p in _gs.get("diplomacy_pending_proposals"):
			if String(p["to"]) == "player":
				found = true
				proposal_id = int(p["id"])
				break
		if found:
			break
	_check("AI proposal addressed to the player appears", found)
	if found:
		var err := String(_gr.call("respond_to_proposal", proposal_id, true))
		_check("accepting the proposal signs the pact", err == "" and _st("player", "ai_green") == "nap")
		_check("proposal removed after response", (_gs.get("diplomacy_pending_proposals") as Array).is_empty())
	# Declining works too
	_reset_world()
	_gs.call("set_diplomacy_opinion", "ai_green", "player", 25.0)
	found = false
	proposal_id = 0
	for i in range(400):
		_diplo_rule.call("_run_ai_proposals")
		for p in _gs.get("diplomacy_pending_proposals"):
			if String(p["to"]) == "player":
				found = true
				proposal_id = int(p["id"])
				break
		if found:
			break
	if found:
		var err := String(_gr.call("respond_to_proposal", proposal_id, false))
		_check("declining the proposal keeps relations neutral", err == "" and _st("player", "ai_green") == "neutral")
		_check("decline event logged", _event_kinds().has("proposal_declined"))

# --- 15. White peace ---
func _test_white_peace() -> void:
	print("--- 15. White peace ---")
	# A. Player proposes peace; an AI at a military disadvantage accepts.
	_reset_world()
	_gr.call("declare_war", "ai_red")
	_check("war is on", _st("player", "ai_red") == "war")
	_set_troops(_tgt_red, 5) # ai_red now clearly losing
	var err := String(_gr.call("propose_white_peace", "ai_red"))
	_check("losing AI accepts white peace", err == "")
	_check("war ends, status Neutral both ways", _st("player", "ai_red") == "neutral" and _st("ai_red", "player") == "neutral")
	# ai_red -> player: -45 declaration hit + 5 recovery = -40; player -> ai_red: 0 + 5 = 5
	_check("opinion recovery +5 both ways", abs(_op("ai_red", "player") - (-40.0)) < EPS and abs(_op("player", "ai_red") - 5.0) < EPS)
	_check("peace event logged", _event_kinds().has("peace_signed"))
	# B. A winning, hostile AI refuses — and the retry hits the spam cooldown.
	_reset_world()
	_gr.call("declare_war", "ai_red")
	_set_troops(_tgt_red, 500) # ai_red now clearly winning
	_gs.call("set_diplomacy_opinion", "ai_red", "player", -30.0)
	err = String(_gr.call("propose_white_peace", "ai_red"))
	_check("winning hostile AI refuses white peace", err == "" and _st("player", "ai_red") == "war")
	_check("refusal event logged", _event_kinds().has("proposal_declined"))
	err = String(_gr.call("propose_white_peace", "ai_red"))
	_check("immediate retry hits the spam cooldown", err.contains("try again shortly"))
	# C. Peace requires an actual war.
	_reset_world()
	err = String(_gr.call("propose_white_peace", "ai_red"))
	_check("peace proposal outside war is rejected", err.contains("not at war"))
	# D. A losing AI sues for peace with the player (popup path).
	_reset_world()
	_gr.call("declare_war", "ai_red")
	_set_troops(_tgt_red, 5)
	var found := false
	var proposal_id := 0
	for i in range(400):
		_diplo_rule.call("_run_ai_proposals")
		for p in _gs.get("diplomacy_pending_proposals"):
			if String(p["to"]) == "player" and String(p["type"]) == "peace":
				found = true
				proposal_id = int(p["id"])
				break
		if found:
			break
	_check("losing AI proposes white peace to the player", found)
	if found:
		var err2 := String(_gr.call("respond_to_proposal", proposal_id, true))
		_check("accepting the AI's peace ends the war", err2 == "" and _st("player", "ai_red") == "neutral")
		_check("peace event logged (AI-sued)", _event_kinds().has("peace_signed"))

# Troop edits must go through update_faction_incomes so the cached
# faction_troop_counts (read by the peace/leader logic) stays truthful.
func _set_troops(code: String, value: int) -> void:
	var countries: Dictionary = _gs.get("countries")
	countries[code]["army_strength"] = value
	_gs.call("update_faction_incomes")

# --- 16. Elimination cleanup ---
func _test_elimination() -> void:
	print("--- 16. Faction elimination cleanup ---")
	_reset_world()
	_gs.get("diplomacy_trade_deals").append({"from": "player", "to": "ai_yellow"})
	_gs.call("set_diplomacy_opinion", "player", "ai_yellow", -40.0)
	var countries: Dictionary = _gs.get("countries")
	for code in countries.keys():
		if countries[code]["owner"] == "ai_yellow":
			countries[code]["owner"] = "neutral"
	_tick(0.1)
	_check("eliminated faction detected", bool(_diplo_rule.call("is_faction_eliminated", "ai_yellow")))
	_check("elimination event logged", _event_kinds().has("eliminated"))
	_check("deal with eliminated faction removed", (_gs.get("diplomacy_trade_deals") as Array).is_empty())
	_check("opinions toward eliminated faction reset", _op("player", "ai_yellow") == 0.0)
	_check("statuses toward eliminated faction reset", _st("player", "ai_yellow") == "neutral")

# --- 17. Performance ---
func _test_performance() -> void:
	print("--- 17. Performance (1000 diplomacy-only ticks) ---")
	_reset_world()
	var t0 := Time.get_ticks_msec()
	for i in range(1000):
		_tick(0.1)
	var elapsed := Time.get_ticks_msec() - t0
	print("ELAPSED=", elapsed, " ms for 1000 ticks (", float(elapsed) / 1000.0, " ms/tick)")
	_check("diplomacy tick stays cheap (< 0.5 ms/tick)", float(elapsed) / 1000.0 < 0.5)