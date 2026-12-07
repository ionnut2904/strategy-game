extends BaseRule

# ─── Milestone A1 — Diplomacy v1 engine ─────────────────────────────────────
# Owns everything diplomacy does over time: opinion drift, the continuous
# modifiers (military threat, shared enemies), the aggression meter, defensive
# coalitions, AI war declarations, AI proposal logic, and white peace (ending
# a war at the status quo instead of total-or-death).
#
# Immediate reactions (attacks, donations, signings, sanctions) arrive through
# the GameRules action APIs and notify_attack_launched(), which call the
# helpers below. Data lives in GameState.diplomacy_*; tuning constants live in
# GameRules.DIPLOMACY_CONFIG (AGENTS.md §6 — no magic numbers at call sites).
#
# Hybrid war rules (ROADMAP A1): only the four factions are diplomatic actors;
# neutral countries stay free targets and never appear in opinions/statuses.

var proposal_timer: float = 0.0
var proposal_cooldowns: Dictionary = {}   # "a|b" -> remaining seconds (player->AI spam guard)
var _peace_cooldowns: Dictionary = {}     # "peace|a|b" -> remaining seconds (AI peace-ask spam guard)
var _declaration_timers: Dictionary = {}  # faction -> seconds since last AI declaration attempt
var _eliminated_factions: Dictionary = {} # faction -> true (elimination event fired once)
var _proposal_id_counter: int = 0

func get_dependencies() -> Array[String]:
	return ["countries"]

# Runtime state reset (GameRules.clear_rules_state on new game / load).
func reset_runtime_state() -> void:
	proposal_timer = 0.0
	proposal_cooldowns.clear()
	_peace_cooldowns.clear()
	_declaration_timers.clear()
	_eliminated_factions.clear()
	_proposal_id_counter = 0

func execute(context: RuleDataContext, delta: float, _tick_result: Dictionary) -> void:
	_update_eliminations(context)
	_update_opinion_drift(delta)
	_apply_continuous_modifiers(context, delta)
	_update_aggression(delta)
	_update_coalitions()
	_tick_cooldowns(delta)
	proposal_timer += delta
	if proposal_timer >= GameRules.DIPLOMACY_CONFIG["ai_proposal_interval"]:
		proposal_timer = 0.0
		_run_ai_proposals()
	_check_ai_war_declarations(delta)

# ─── Faction bookkeeping ─────────────────────────────────────────────────────

func is_faction_eliminated(faction: String) -> bool:
	return _eliminated_factions.has(faction)

func _update_eliminations(context: RuleDataContext) -> void:
	# A faction that owns no countries is out of the game: fire the event once
	# and tear down every diplomatic tie involving it.
	var provinces: Dictionary = context.get_faction_province_counts()
	for f in GameState.DIPLOMACY_FACTIONS:
		if _eliminated_factions.has(f):
			continue
		if int(provinces.get(f, 0)) == 0:
			_eliminated_factions[f] = true
			GameState.log_diplomacy_event("eliminated", GameState.FACTIONS[f]["name"] + " has been eliminated!")
			_cleanup_faction_diplomacy(f)

func _cleanup_faction_diplomacy(faction: String) -> void:
	# Cancel every deal / sanction / proposal involving the eliminated faction.
	var keep_deals := []
	for deal in GameState.diplomacy_trade_deals:
		if deal["from"] != faction and deal["to"] != faction:
			keep_deals.append(deal)
	if keep_deals.size() != GameState.diplomacy_trade_deals.size():
		GameState.diplomacy_trade_deals = keep_deals
	var keep_sanctions := {}
	for san_key in GameState.diplomacy_sanctions:
		var parts: Array = String(san_key).split("|")
		if parts.size() == 2 and parts[0] != faction and parts[1] != faction:
			keep_sanctions[san_key] = true
	if keep_sanctions.size() != GameState.diplomacy_sanctions.size():
		GameState.diplomacy_sanctions = keep_sanctions
	var keep_proposals := []
	for p in GameState.diplomacy_pending_proposals:
		if p["from"] != faction and p["to"] != faction:
			keep_proposals.append(p)
	if keep_proposals.size() != GameState.diplomacy_pending_proposals.size():
		GameState.diplomacy_pending_proposals = keep_proposals
	# Coalitions: drop as aggressor or as member, unlocking their opinion locks.
	if GameState.diplomacy_coalitions.has(faction):
		GameState.diplomacy_coalitions.erase(faction)
	for aggressor in GameState.diplomacy_coalitions.keys():
		var members: Array = GameState.diplomacy_coalitions[aggressor]
		if members.has(faction):
			members.erase(faction)
			GameState.unlock_diplomacy_opinion(faction, aggressor)
			if members.is_empty():
				GameState.diplomacy_coalitions.erase(aggressor)
	# Reset the eliminated faction's own rows so panels and logs stay clean.
	for other in GameState.DIPLOMACY_FACTIONS:
		GameState.set_diplomacy_opinion(faction, other, 0.0)
		GameState.set_diplomacy_opinion(other, faction, 0.0)
		GameState.diplomacy_statuses[faction][other] = "neutral"
		GameState.diplomacy_statuses[other][faction] = "neutral"
	GameState.diplomacy_aggression[faction] = 0.0
	GameState.update_faction_incomes()

# ─── Opinion engine ──────────────────────────────────────────────────────────

func _update_opinion_drift(delta: float) -> void:
	# Every unordered opinion drifts toward 0; coalition-locked pairs are skipped.
	var cfg: Dictionary = GameRules.DIPLOMACY_CONFIG
	var step: float = cfg["opinion_drift_rate"] * delta
	for a in GameState.DIPLOMACY_FACTIONS:
		if _eliminated_factions.has(a):
			continue
		for b in GameState.DIPLOMACY_FACTIONS:
			if a == b or _eliminated_factions.has(b):
				continue
			if GameState.is_diplomacy_pair_locked(a, b):
				continue
			var op: float = GameState.get_diplomacy_opinion(a, b)
			if op > 0.0:
				op = maxf(0.0, op - step)
			elif op < 0.0:
				op = minf(0.0, op + step)
			GameState.set_diplomacy_opinion(a, b, op)

func _apply_continuous_modifiers(context: RuleDataContext, delta: float) -> void:
	var cfg: Dictionary = GameRules.DIPLOMACY_CONFIG
	var troops: Dictionary = context.get_faction_troop_counts()
	for a in GameState.DIPLOMACY_FACTIONS:
		if _eliminated_factions.has(a):
			continue
		for b in GameState.DIPLOMACY_FACTIONS:
			if a == b or _eliminated_factions.has(b):
				continue
			# 1. Military threat: the stronger faction earns negative opinion
			#    from the weaker one, proportional to the troop gap.
			var troop_diff: int = int(troops.get(b, 0)) - int(troops.get(a, 0))
			if troop_diff > 0:
				var threat: float = clampf(float(troop_diff) / cfg["threat_scale"], 0.0, cfg["threat_cap"])
				GameState.adjust_diplomacy_opinion(a, b, -threat * cfg["threat_pressure_rate"] * delta)
			# 2. Shared enemy: factions fighting the same foe drift toward each
			#    other, capped so it cannot manufacture friendships from nothing.
			#    Coalition locks block the member->aggressor direction.
			if _shares_enemy(a, b) and not GameState.is_diplomacy_pair_locked(a, b):
				var op: float = GameState.get_diplomacy_opinion(a, b)
				if op < cfg["shared_enemy_cap"]:
					GameState.adjust_diplomacy_opinion(a, b, cfg["shared_enemy_drift_rate"] * delta)

func _shares_enemy(a: String, b: String) -> bool:
	for c in GameState.DIPLOMACY_FACTIONS:
		if c == a or c == b or _eliminated_factions.has(c):
			continue
		if GameRules.is_at_war(a, c) and GameRules.is_at_war(b, c):
			return true
	return false

# ─── Aggression meter & defensive coalitions ─────────────────────────────────

func _update_aggression(delta: float) -> void:
	var cfg: Dictionary = GameRules.DIPLOMACY_CONFIG
	for f in GameState.DIPLOMACY_FACTIONS:
		var agg: float = float(GameState.diplomacy_aggression.get(f, 0.0))
		if agg > 0.0:
			GameState.diplomacy_aggression[f] = maxf(0.0, agg - cfg["aggression_decay_rate"] * delta)

func _update_coalitions() -> void:
	# ROADMAP A1: unprovoked aggression, at a threshold, triggers defensive
	# coalitions against the aggressor. Coalition = opinion lock + AI targeting
	# priority (banding only — no automatic war declarations).
	var cfg: Dictionary = GameRules.DIPLOMACY_CONFIG
	for aggressor in GameState.DIPLOMACY_FACTIONS:
		if _eliminated_factions.has(aggressor):
			continue
		var agg: float = float(GameState.diplomacy_aggression.get(aggressor, 0.0))
		var has_coalition: bool = GameState.diplomacy_coalitions.has(aggressor)
		if agg >= cfg["coalition_aggression_threshold"] and not has_coalition:
			var members := []
			for f in GameState.DIPLOMACY_FACTIONS:
				if f == aggressor or _eliminated_factions.has(f):
					continue
				if GameState.get_diplomacy_opinion(f, aggressor) < cfg["coalition_opinion_bound"]:
					members.append(f)
					GameState.lock_diplomacy_opinion(f, aggressor)
			if not members.is_empty():
				GameState.diplomacy_coalitions[aggressor] = members
				GameState.log_diplomacy_event("coalition", "Defensive coalition formed against " + GameState.FACTIONS[aggressor]["name"] + "!")
		elif has_coalition and agg < cfg["coalition_aggression_threshold"]:
			for m in GameState.diplomacy_coalitions[aggressor]:
				GameState.unlock_diplomacy_opinion(m, aggressor)
			GameState.diplomacy_coalitions.erase(aggressor)
			GameState.log_diplomacy_event("coalition_end", "The coalition against " + GameState.FACTIONS[aggressor]["name"] + " dissolves.")

func _tick_cooldowns(delta: float) -> void:
	for key in proposal_cooldowns.keys():
		var remaining: float = float(proposal_cooldowns[key]) - delta
		if remaining <= 0.0:
			proposal_cooldowns.erase(key)
		else:
			proposal_cooldowns[key] = remaining
	for key in _peace_cooldowns.keys():
		var remaining: float = float(_peace_cooldowns[key]) - delta
		if remaining <= 0.0:
			_peace_cooldowns.erase(key)
		else:
			_peace_cooldowns[key] = remaining
	for f in _declaration_timers.keys():
		_declaration_timers[f] = float(_declaration_timers[f]) + delta

# ─── Immediate event reactions (called by GameRules APIs) ───────────────────

# Called when an attack operation launches (player or AI). Reinforcements and
# attacks on neutrals carry no diplomatic weight.
func notify_attack_launched(attacker: String, victim: String, target_code: String) -> void:
	if victim == "neutral" or attacker == victim:
		return
	if _eliminated_factions.has(attacker) or _eliminated_factions.has(victim):
		return
	var cfg: Dictionary = GameRules.DIPLOMACY_CONFIG
	var v_status: String = GameState.get_diplomacy_status(attacker, victim)
	var attacker_name: String = GameState.FACTIONS[attacker]["name"]
	var victim_name: String = GameState.FACTIONS[victim]["name"]
	var target_name: String = target_code
	if GameState.countries.has(target_code):
		target_name = GameState.countries[target_code]["name"]

	if v_status == "nap":
		# NAP broken by attack: war + large opinion hit + aggression spike.
		GameState.set_diplomacy_status(attacker, victim, "war")
		GameState.set_diplomacy_status(victim, attacker, "war")
		GameState.adjust_diplomacy_opinion(victim, attacker, cfg["ally_attack_opinion_hit"] + cfg["nap_break_extra_hit"])
		GameState.diplomacy_aggression[attacker] = float(GameState.diplomacy_aggression.get(attacker, 0.0)) + cfg["aggression_per_nap_break"]
		GameState.cancel_trade_deals_between(attacker, victim)
		_apply_third_party_reaction(attacker, victim)
		GameState.log_diplomacy_event("pact_broken", attacker_name + " broke its Non-Aggression Pact by attacking " + victim_name + " (" + target_name + ")!")
	elif v_status == "allied":
		# Alliance attacked: war + drag every ally of the victim into the war.
		GameState.set_diplomacy_status(attacker, victim, "war")
		GameState.set_diplomacy_status(victim, attacker, "war")
		GameState.adjust_diplomacy_opinion(victim, attacker, cfg["ally_attack_opinion_hit"] + cfg["allied_break_extra_hit"])
		GameState.diplomacy_aggression[attacker] = float(GameState.diplomacy_aggression.get(attacker, 0.0)) + cfg["aggression_per_allied_break"]
		GameState.cancel_trade_deals_between(attacker, victim)
		_apply_third_party_reaction(attacker, victim)
		GameState.log_diplomacy_event("pact_broken", attacker_name + " attacked " + victim_name + " — the alliance is broken!")
		_drag_allies_into_war(attacker, victim)
	elif v_status == "war":
		# Legitimate war aim: no opinion/aggression penalty, but the victim's
		# allies still get dragged in ("attacking a member declares war on both").
		_drag_allies_into_war(attacker, victim)
	else:
		# Unprovoked attack on a faction with no pact (safety net — validation
		# normally blocks this): opinion tanks, aggression rises, bystanders react.
		GameState.adjust_diplomacy_opinion(victim, attacker, cfg["unprovoked_attack_opinion_hit"])
		GameState.diplomacy_aggression[attacker] = float(GameState.diplomacy_aggression.get(attacker, 0.0)) + cfg["aggression_per_unprovoked_attack"]
		_apply_third_party_reaction(attacker, victim)
		GameState.log_diplomacy_event("unprovoked", attacker_name + " attacked " + victim_name + " (" + target_name + ") without a declared war!")

func _drag_allies_into_war(attacker: String, victim: String) -> void:
	# Defense pact: attacking a member declares war on both members. Factions
	# already allied to the attacker are skipped (one pact break per event).
	var cfg: Dictionary = GameRules.DIPLOMACY_CONFIG
	for ally in GameState.DIPLOMACY_FACTIONS:
		if ally == attacker or ally == victim or _eliminated_factions.has(ally):
			continue
		if GameState.get_diplomacy_status(victim, ally) != "allied":
			continue
		if GameState.get_diplomacy_status(attacker, ally) == "allied":
			continue
		if GameRules.is_at_war(attacker, ally):
			continue
		GameState.set_diplomacy_status(attacker, ally, "war")
		GameState.set_diplomacy_status(ally, attacker, "war")
		GameState.adjust_diplomacy_opinion(ally, attacker, cfg["ally_attack_opinion_hit"])
		GameState.cancel_trade_deals_between(attacker, ally)
		GameState.log_diplomacy_event("war_declared", GameState.FACTIONS[ally]["name"] + " joins the war against " + GameState.FACTIONS[attacker]["name"] + " (defense pact).")

func _apply_third_party_reaction(attacker: String, victim: String) -> void:
	# Bystander factions sour on an aggressor (skipping those already at war
	# with it — they are already hostile).
	var cfg: Dictionary = GameRules.DIPLOMACY_CONFIG
	for d in GameState.DIPLOMACY_FACTIONS:
		if d == attacker or d == victim or _eliminated_factions.has(d):
			continue
		if GameRules.is_at_war(d, attacker):
			continue
		GameState.adjust_diplomacy_opinion(d, attacker, cfg["third_party_attack_opinion_hit"])

# ─── AI proposal logic ───────────────────────────────────────────────────────

# Acceptance model (ROADMAP A1): opinion thresholds + threat assessment +
# self-preservation — the AI never allies the military leader.
func evaluate_ai_acceptance(responder: String, proposer: String, pact_type: String) -> bool:
	if pact_type == "peace":
		return white_peace_refusal_reason(responder, proposer) == ""
	return acceptance_refusal_reason(responder, proposer, pact_type) == ""

# Same decisions as evaluate_ai_acceptance, but returns the human-readable
# refusal reason ("" = would accept) so declines can explain themselves in the
# event log (2026-12-07: generic "declined" left players guessing).
func acceptance_refusal_reason(responder: String, proposer: String, pact_type: String) -> String:
	var cfg: Dictionary = GameRules.DIPLOMACY_CONFIG
	if _eliminated_factions.has(responder) or _eliminated_factions.has(proposer):
		return "they no longer exist"
	if responder == proposer:
		return "that is you"
	if GameRules.is_at_war(responder, proposer):
		return "you are at war with each other"
	var st: String = GameState.get_diplomacy_status(responder, proposer)
	if st == "nap" or st == "allied":
		return "you already have a pact"
	var opinion_rp: float = GameState.get_diplomacy_opinion(responder, proposer)
	match pact_type:
		"nap":
			if opinion_rp < cfg["ai_accept_nap_opinion"]:
				return "they don't trust you enough yet (opinion %d, need %d)" % [int(opinion_rp), int(cfg["ai_accept_nap_opinion"])]
		"alliance":
			# Self-preservation: never ally the military leader.
			if proposer == GameRules.get_military_leader():
				return "they refuse to ally the strongest military power"
			if opinion_rp < cfg["ai_accept_alliance_opinion"]:
				return "they don't trust you enough yet (opinion %d, need %d)" % [int(opinion_rp), int(cfg["ai_accept_alliance_opinion"])]
		"trade":
			if opinion_rp < cfg["ai_accept_trade_opinion"]:
				return "they don't see enough benefit yet (opinion %d, need %d)" % [int(opinion_rp), int(cfg["ai_accept_trade_opinion"])]
	return ""

# ─── White peace (2026-12-07) ────────────────────────────────────────────────
# Wars no longer have to be total-or-death: either side can end one at the
# status quo — no territory changes, both sides back to Neutral, small opinion
# recovery. The AI accepts when it is at a military disadvantage (self-
# preservation) or simply doesn't hate the proposer; otherwise it keeps
# fighting ("they believe they are winning").

func white_peace_refusal_reason(responder: String, proposer: String) -> String:
	var cfg: Dictionary = GameRules.DIPLOMACY_CONFIG
	if _eliminated_factions.has(responder) or _eliminated_factions.has(proposer):
		return "they no longer exist"
	if not GameRules.is_at_war(responder, proposer):
		return "you are not at war"
	# Self-preservation: a faction at a disadvantage wants out of the war.
	var troops_r: int = int(GameState.faction_troop_counts.get(responder, 0))
	var troops_p: int = int(GameState.faction_troop_counts.get(proposer, 0))
	if troops_r <= troops_p:
		return ""
	# Otherwise they only stop fighting if they don't hate the proposer.
	if GameState.get_diplomacy_opinion(responder, proposer) >= cfg["ai_accept_peace_opinion"]:
		return ""
	return "they believe they are winning"

# Ends one war pair. Called for signed pacts (player accepted, AI accepted,
# AI->AI instant resolve) and for the player's propose_white_peace.
func apply_white_peace(faction_a: String, faction_b: String) -> void:
	var cfg: Dictionary = GameRules.DIPLOMACY_CONFIG
	GameState.set_diplomacy_status(faction_a, faction_b, "neutral")
	GameState.set_diplomacy_status(faction_b, faction_a, "neutral")
	GameState.adjust_diplomacy_opinion(faction_a, faction_b, cfg["white_peace_opinion_recovery"])
	GameState.adjust_diplomacy_opinion(faction_b, faction_a, cfg["white_peace_opinion_recovery"])
	GameState.log_diplomacy_event("peace_signed", GameState.FACTIONS[faction_a]["name"] + " and " + GameState.FACTIONS[faction_b]["name"] + " signed a White Peace — the war is over, borders unchanged.")

# Strongest proposal type the proposer's opinion supports (the responder's
# acceptance — including the leader rule — is checked separately).
func _best_proposal_type(opinion: float) -> String:
	var cfg: Dictionary = GameRules.DIPLOMACY_CONFIG
	if opinion >= cfg["ai_accept_alliance_opinion"]:
		return "alliance"
	if opinion >= cfg["ai_accept_nap_opinion"]:
		return "nap"
	if opinion >= cfg["ai_accept_trade_opinion"]:
		return "trade"
	return ""

func _run_ai_proposals() -> void:
	var cfg: Dictionary = GameRules.DIPLOMACY_CONFIG
	# AI -> AI: rare world texture, resolved instantly with the acceptance model.
	for a in GameState.DIPLOMACY_FACTIONS:
		if _eliminated_factions.has(a) or MultiplayerManager.is_faction_human(a):
			continue
		for b in GameState.DIPLOMACY_FACTIONS:
			if a == b or _eliminated_factions.has(b):
				continue
			if GameState.get_diplomacy_status(a, b) != "neutral":
				continue
			var pact_type: String = _best_proposal_type(GameState.get_diplomacy_opinion(a, b))
			if pact_type == "" or randf() > cfg["ai_proposal_chance"]:
				continue
			if evaluate_ai_acceptance(b, a, pact_type):
				apply_signed_pact(a, b, pact_type)
	# AI -> human factions: wait for the Accept/Decline popup.
	for a in GameState.DIPLOMACY_FACTIONS:
		if _eliminated_factions.has(a) or MultiplayerManager.is_faction_human(a):
			continue
		for human in GameState.DIPLOMACY_FACTIONS:
			if not MultiplayerManager.is_faction_human(human) or _eliminated_factions.has(human):
				continue
			if GameState.get_diplomacy_status(a, human) != "neutral":
				continue
			var pact_type_h: String = _best_proposal_type(GameState.get_diplomacy_opinion(a, human))
			if pact_type_h == "" or randf() > cfg["ai_player_proposal_chance"]:
				continue
			if _has_pending_proposal_between(a, human):
				continue
			_create_pending_proposal(a, human, pact_type_h)
	# Losing AIs sue for white peace (2026-12-07): only the side at a military
	# disadvantage asks. AI->human becomes an Accept/Decline popup; AI->AI
	# resolves instantly with the same acceptance model. Per-pair cooldown
	# keeps the popups from spamming the player.
	for a in GameState.DIPLOMACY_FACTIONS:
		if _eliminated_factions.has(a) or MultiplayerManager.is_faction_human(a):
			continue
		for b in GameState.DIPLOMACY_FACTIONS:
			if a == b or _eliminated_factions.has(b):
				continue
			if not GameRules.is_at_war(a, b):
				continue
			if int(GameState.faction_troop_counts.get(a, 0)) > int(GameState.faction_troop_counts.get(b, 0)):
				continue # only the losing side asks for peace
			var peace_key: String = "peace|" + a + "|" + b
			if _peace_cooldowns.has(peace_key):
				continue
			if randf() > cfg["ai_peace_proposal_chance"]:
				continue
			if MultiplayerManager.is_faction_human(b):
				if _has_pending_proposal_between(a, b):
					continue
				_peace_cooldowns[peace_key] = cfg["ai_peace_proposal_cooldown"]
				_create_pending_proposal(a, b, "peace")
			elif white_peace_refusal_reason(b, a) == "":
				_peace_cooldowns[peace_key] = cfg["ai_peace_proposal_cooldown"]
				apply_white_peace(a, b)

func _has_pending_proposal_between(faction_a: String, faction_b: String) -> bool:
	for p in GameState.diplomacy_pending_proposals:
		if (p["from"] == faction_a and p["to"] == faction_b) or (p["from"] == faction_b and p["to"] == faction_a):
			return true
	return false

func _create_pending_proposal(from_faction: String, to_faction: String, pact_type: String) -> void:
	_proposal_id_counter += 1
	var proposal := {
		"id": _proposal_id_counter,
		"type": pact_type,
		"from": from_faction,
		"to": to_faction,
	}
	GameState.diplomacy_pending_proposals.append(proposal)
	GameState.log_diplomacy_event("proposal", GameState.FACTIONS[from_faction]["name"] + " proposes " + GameRules.pact_label(pact_type).to_lower() + " to " + GameState.FACTIONS[to_faction]["name"] + ".")
	# Local UI first (server's own HUD), then peers — single chokepoint.
	MultiplayerManager.broadcast_diplomacy_proposal(proposal)

# Applies a signed pact / trade deal (AI accepted, player accepted, or an
# AI-to-AI proposal that passed the acceptance model).
func apply_signed_pact(proposer: String, target: String, pact_type: String) -> void:
	var cfg: Dictionary = GameRules.DIPLOMACY_CONFIG
	var proposer_name: String = GameState.FACTIONS[proposer]["name"]
	var target_name: String = GameState.FACTIONS[target]["name"]
	match pact_type:
		"nap":
			GameState.set_diplomacy_status(proposer, target, "nap")
			GameState.set_diplomacy_status(target, proposer, "nap")
			GameState.adjust_diplomacy_opinion(proposer, target, cfg["nap_sign_opinion"])
			GameState.adjust_diplomacy_opinion(target, proposer, cfg["nap_sign_opinion"])
			GameState.log_diplomacy_event("nap_signed", proposer_name + " and " + target_name + " signed a Non-Aggression Pact.")
		"alliance":
			GameState.set_diplomacy_status(proposer, target, "allied")
			GameState.set_diplomacy_status(target, proposer, "allied")
			GameState.adjust_diplomacy_opinion(proposer, target, cfg["alliance_sign_opinion"])
			GameState.adjust_diplomacy_opinion(target, proposer, cfg["alliance_sign_opinion"])
			GameState.log_diplomacy_event("alliance_signed", proposer_name + " and " + target_name + " formed an Alliance!")
		"trade":
			if not GameRules.has_trade_deal_between(proposer, target):
				GameState.diplomacy_trade_deals.append({"from": proposer, "to": target})
			GameState.adjust_diplomacy_opinion(proposer, target, cfg["trade_sign_opinion"])
			GameState.adjust_diplomacy_opinion(target, proposer, cfg["trade_sign_opinion"])
			GameState.update_faction_incomes()
			GameState.log_diplomacy_event("trade_signed", proposer_name + " and " + target_name + " signed a Trade Deal (+income).")
		"peace":
			# Pending-proposal path (AI sues for peace, player accepts via popup).
			apply_white_peace(proposer, target)

# ─── AI war declarations ─────────────────────────────────────────────────────

func _check_ai_war_declarations(delta: float) -> void:
	# AI declares war on factions it deeply dislikes (opinion-driven targeting,
	# ROADMAP A1). Pacts are respected; at most one declaration per cooldown.
	var cfg: Dictionary = GameRules.DIPLOMACY_CONFIG
	for f in GameState.DIPLOMACY_FACTIONS:
		if _eliminated_factions.has(f) or MultiplayerManager.is_faction_human(f):
			continue
		var elapsed: float = float(_declaration_timers.get(f, 0.0)) + delta
		_declaration_timers[f] = elapsed
		if elapsed < cfg["ai_war_declaration_cooldown"]:
			continue
		_declaration_timers[f] = 0.0
		for target in GameState.DIPLOMACY_FACTIONS:
			if target == f or _eliminated_factions.has(target):
				continue
			if GameRules.is_at_war(f, target):
				continue
			var st: String = GameState.get_diplomacy_status(f, target)
			if st == "nap" or st == "allied":
				continue
			if GameState.get_diplomacy_opinion(f, target) <= cfg["war_declaration_opinion"]:
				GameRules.declare_war_between(f, target)
				break