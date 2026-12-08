extends Node

# Signal when peer list or state updates
signal lobby_updated
signal connection_failed
signal server_disconnected

var is_multiplayer_active := false
var is_server := false
var local_faction := "player" # Default for local singleplayer
var local_player_name := "Player"

# Player dictionary: peer_id -> { name, faction, ready }
var players = {}
var server_claims_completed = {} # peer_id -> bool

func _ready():
	# Connect signals
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.connected_to_server.connect(_on_connected_to_server)
	multiplayer.connection_failed.connect(_on_connection_failed)
	multiplayer.server_disconnected.connect(_on_server_disconnected)

func host_game(port: int, player_name: String, faction: String) -> Error:
	var peer = ENetMultiplayerPeer.new()
	var err = peer.create_server(port, 4)
	if err != OK:
		return err
		
	multiplayer.multiplayer_peer = peer
	is_multiplayer_active = true
	is_server = true
	local_player_name = player_name
	local_faction = faction
	
	players[1] = {
		"name": player_name,
		"faction": faction,
		"ready": true
	}
	
	lobby_updated.emit()
	return OK

func join_game(ip: String, port: int, player_name: String) -> Error:
	var peer = ENetMultiplayerPeer.new()
	var err = peer.create_client(ip, port)
	if err != OK:
		return err
		
	multiplayer.multiplayer_peer = peer
	is_multiplayer_active = true
	is_server = false
	local_player_name = player_name
	
	# Clear previous players
	players.clear()
	return OK

func disconnect_game():
	if multiplayer.multiplayer_peer:
		multiplayer.multiplayer_peer.close()
		multiplayer.multiplayer_peer = null
	
	is_multiplayer_active = false
	is_server = false
	local_faction = "player"
	players.clear()
	
	var main = get_node_or_null("/root/Main")
	if main:
		main.show_menu()
		
	server_disconnected.emit()

func is_faction_human(faction: String) -> bool:
	if not is_multiplayer_active:
		return faction == "player"
		
	for p_id in players.keys():
		if players[p_id]["faction"] == faction:
			return true
	return false

# --- RPC Server Requests ---

@rpc("any_peer", "call_local", "reliable")
func server_request_register(p_name: String, faction: String):
	if not is_server:
		return
	var peer_id = multiplayer.get_remote_sender_id()
	if peer_id == 0:
		peer_id = multiplayer.get_unique_id()
	
	# Find first available faction if requested one is taken
	var chosen_faction = faction
	if _is_faction_taken(chosen_faction):
		chosen_faction = _get_first_available_faction()
		
	players[peer_id] = {
		"name": p_name,
		"faction": chosen_faction,
		"ready": false
	}
	
	# Broadcast updated lobby players to all clients
	_broadcast_lobby_state()
	lobby_updated.emit()

@rpc("any_peer", "call_local", "reliable")
func server_request_faction(faction: String):
	if not is_server:
		return
	var peer_id = multiplayer.get_remote_sender_id()
	if peer_id == 0:
		peer_id = multiplayer.get_unique_id()
	if not players.has(peer_id):
		return
		
	if not _is_faction_taken(faction) or players[peer_id]["faction"] == faction:
		players[peer_id]["faction"] = faction
		_broadcast_lobby_state()
		lobby_updated.emit()

@rpc("any_peer", "call_local", "reliable")
func server_request_ready(ready_state: bool):
	if not is_server:
		return
	var peer_id = multiplayer.get_remote_sender_id()
	if peer_id == 0:
		peer_id = multiplayer.get_unique_id()
	if not players.has(peer_id):
		return
		
	players[peer_id]["ready"] = ready_state
	_broadcast_lobby_state()
	lobby_updated.emit()

@rpc("any_peer", "call_local", "reliable")
func server_request_action(sources: Array, target_code: String):
	if not is_server:
		return
	var peer_id = multiplayer.get_remote_sender_id()
	if peer_id == 0:
		peer_id = multiplayer.get_unique_id()
	if not players.has(peer_id):
		return
		
	var sender_faction = players[peer_id]["faction"]
	
	# Validate that all sources belong to the sender's faction
	for src_code in sources:
		if not GameState.countries.has(src_code) or GameState.countries[src_code]["owner"] != sender_faction:
			return # Hack or invalid request
			
	var error = GameRules.validate_multi_attack(sources, target_code)
	if error != "":
		return # Invalid action according to rules
		
	var op = GameRules.start_multi_operation(sources, target_code)
	
	# Visual sync
	broadcast_operation_started(op["sources"], target_code, op)
	broadcast_game_state()

# --- Diplomacy RPCs (Milestone A1) ---
# Server-authoritative: clients request actions, the server validates them for
# the requesting peer's faction and syncs the result back.

@rpc("any_peer", "call_local", "reliable")
func server_request_diplomacy_action(kind: String, faction: String, amount: float, payload: Dictionary = {}):
	if not is_server:
		return
	var peer_id = multiplayer.get_remote_sender_id()
	if peer_id == 0:
		peer_id = multiplayer.get_unique_id()
	if not players.has(peer_id):
		return
		
	var actor_faction = players[peer_id]["faction"]
	var err := ""
	match kind:
		"declare_war":
			err = GameRules.declare_war(faction, actor_faction)
		"propose_white_peace":
			err = GameRules.propose_white_peace(faction, actor_faction)
		"send_money":
			err = GameRules.send_money(faction, amount, actor_faction)
		"propose_nap":
			err = GameRules.propose_nap(faction, actor_faction)
		"propose_alliance":
			err = GameRules.propose_alliance(faction, actor_faction)
		"propose_trade":
			err = GameRules.propose_trade(faction, actor_faction)
		"impose_sanctions":
			err = GameRules.impose_sanctions(faction, actor_faction)
		"lift_sanctions":
			err = GameRules.lift_sanctions(faction, actor_faction)
		"respond_proposal":
			err = GameRules.respond_to_proposal(int(payload.get("id", 0)), bool(payload.get("accept", false)), actor_faction)
	if err != "":
		# Tell the requesting peer why the action failed.
		rpc_id(peer_id, "client_diplomacy_error", err)
	broadcast_game_state()

@rpc("authority", "call_local", "reliable")
func client_diplomacy_error(message: String):
	var main = get_node_or_null("/root/Main")
	if main and main.hud:
		main.hud.set_status_text(message)

# Single chokepoint for proposal delivery: local UI first (server's own HUD),
# then peers whose faction the proposal is addressed to.
func broadcast_diplomacy_proposal(proposal: Dictionary):
	GameRules.diplomacy_proposal_received.emit(proposal)
	if is_multiplayer_active and is_server:
		rpc("client_receive_diplomacy_proposal", proposal)

@rpc("authority", "call_local", "reliable")
func client_receive_diplomacy_proposal(proposal: Dictionary):
	GameRules.diplomacy_proposal_received.emit(proposal)

# --- RPC Server Broadcasts ---

@rpc("authority", "call_local", "reliable")
func client_receive_lobby_state(server_players: Dictionary):
	players = server_players
	lobby_updated.emit()
	
	# Update local faction from what server assigned us
	var my_id = multiplayer.get_unique_id()
	if players.has(my_id):
		local_faction = players[my_id]["faction"]

@rpc("authority", "reliable")
func client_start_game(_scenario_name: String):
	var main = get_node_or_null("/root/Main")
	if not main:
		return
		
	# Setup standard map scenario locally
	GameRules.clear_rules_state()
	GameState.clear_game_state()
	# clear_game_state() -> restore_base_countries() erases conquest children from
	# GameState.countries without touching their Label3D nodes; resync now so a stale
	# key can never reach the label flush.
	main._sync_split_map_cleanup()
	for code in GameState.countries.keys():
		GameState.countries[code]["owner"] = "neutral"
		GameState.countries[code]["army_strength"] = randi_range(5, 20)
	GameState.current_phase = "starting_selection"
	
	main.main_menu.hide()
	main.hud.show()
	main.hud.set_status_text("Choose your starting region on the Globe.")
	main.hud.hide_action_button()
	main.selected_countries.clear()
	main.map_2d.set_selected_countries([])
	main.map_2d.trigger_redraw()
	main.can_select_yet = true

@rpc("authority", "call_local", "reliable")
func client_receive_sync(data: Dictionary):
	# Apply synchronized state
	for code in data["countries"].keys():
		if not GameState.countries.has(code):
			continue
		var c_data = data["countries"][code] # [owner, army_strength, manpower, home_faction]
		var c = GameState.countries[code]
		var owner_val := String(c_data[0])
		GameState.set_country_owner(code, owner_val)
		c["owner"] = owner_val
		c["army_strength"] = c_data[1]
		if c_data.size() >= 4:
			c["manpower"] = float(c_data[2])
			c["home_faction"] = String(c_data[3])
		GameState.recompute_manpower_max(code)
		if c_data.size() < 4:
			c["manpower"] = c["manpower_max"]
		c["manpower"] = minf(float(c["manpower"]), float(c["manpower_max"]))

	# Apply regional buildings: region_code -> [fortification, industrial, radar, logistics]
	if data.has("regions"):
		for region_code in data["regions"].keys():
			if not GameState.subnational_regions.has(region_code):
				continue
			var r_data = data["regions"][region_code]
			var rb = GameState.get_region_buildings(region_code)
			if rb.is_empty() or r_data.size() < 4:
				continue
			rb["fortification"] = float(r_data[0])
			rb["industrial"] = float(r_data[1])
			rb["radar"] = float(r_data[2])
			rb["logistics"] = float(r_data[3])
		GameState.mark_buildings_dirty()

	GameState.faction_stockpiles = data["stockpiles"]
	GameState.faction_incomes = data["incomes"]
	GameRules.cooldowns = data["cooldowns"]
	GameRules.entrenched_countries = data["entrenched"]
	GameRules.active_operations = data["operations"]
	GameState.current_phase = data["current_phase"]
	# Apply synchronized diplomacy state (Milestone A1) before incomes are
	# recomputed so trade-deal/sanction modifiers take effect immediately.
	if data.has("diplomacy"):
		var diplo: Dictionary = data["diplomacy"]
		if diplo.has("opinions"):
			GameState.diplomacy_opinions = diplo["opinions"]
		if diplo.has("statuses"):
			GameState.diplomacy_statuses = diplo["statuses"]
		if diplo.has("aggression"):
			GameState.diplomacy_aggression = diplo["aggression"]
		if diplo.has("trade_deals"):
			GameState.diplomacy_trade_deals = diplo["trade_deals"]
		if diplo.has("sanctions"):
			GameState.diplomacy_sanctions = diplo["sanctions"]
		if diplo.has("pending_proposals"):
			GameState.diplomacy_pending_proposals = diplo["pending_proposals"]
		if diplo.has("event_log"):
			GameState.diplomacy_event_log = diplo["event_log"]
		if diplo.has("coalitions"):
			GameState.diplomacy_coalitions = diplo["coalitions"]
		if diplo.has("locked_pairs"):
			GameState.diplomacy_locked_pairs = diplo["locked_pairs"]
	GameState.update_faction_incomes()
	GameRules.invalidate_vision_cache()

	if data.has("faction_names"):
		for f in data["faction_names"].keys():
			GameState.FACTIONS[f]["name"] = data["faction_names"][f]

	var main = get_node_or_null("/root/Main")
	if main:
		main.update_all_country_labels()
		if main.has_method("refresh_building_labels"):
			main.refresh_building_labels()
		main.update_hud()
		if main.map_2d:
			main.map_2d.trigger_redraw()
			main.map_2d.queue_highlight_redraw()

@rpc("authority", "call_local", "reliable")
func client_visualize_operation_started(sources: Array, target_code: String, attacker_faction: String, is_reinforcement: bool, total_force: int):
	var main = get_node_or_null("/root/Main")
	if not main: return
	
	var target_name = GameState.countries[target_code]["name"]
	var faction_name = GameState.FACTIONS[attacker_faction]["name"]
	
	if is_reinforcement:
		main.hud.set_status_text(faction_name + " dispatched " + str(total_force) + " reinforcements to " + target_name + ".")
		SoundManager.play_synth_beep(330.0, 0.1, -15.0, "sine")
	else:
		main.hud.set_status_text(faction_name + " launched an invasion of " + target_name + " with " + str(total_force) + " troops!")
		SoundManager.play_synth_beep(220.0, 0.15, -12.0, "sawtooth")
		
	for src in sources:
		var code = src["code"]
		var force = src["force"]
		main.update_country_label(code)
		main.spawn_floating_text(code, "-" + str(force), UITheme.COLOR_FEEDBACK_LOSS)
		
	SoundManager.play_attack_sound()
	
	if main.map_2d:
		main.map_2d.set_process(true)
		main.map_2d.queue_highlight_redraw()

@rpc("authority", "call_local", "reliable")
func client_visualize_combat_event(outcome: Dictionary):
	var main = get_node_or_null("/root/Main")
	if not main: return
	main._visualize_multi_combat_event(outcome)

@rpc("authority", "call_local", "reliable")
func client_visualize_operation_canceled(op: Dictionary):
	var main = get_node_or_null("/root/Main")
	if not main: return
	var target_name = GameState.countries[op["target_code"]]["name"]
	var faction_name = GameState.FACTIONS[op["attacker_faction"]]["name"]
	main.hud.set_status_text(faction_name + "'s invasion of " + target_name + " was interrupted!")

@rpc("authority", "call_local", "reliable")
func client_visualize_economic_action(target_code: String, text: String, color: Color):
	var main = get_node_or_null("/root/Main")
	if not main: return
	main.spawn_floating_text(target_code, text, color)
	if "Radar" in text:
		main.update_all_country_labels()

# --- Lobby helper functions ---

func _is_faction_taken(faction: String) -> bool:
	for p_id in players.keys():
		if players[p_id]["faction"] == faction:
			return true
	return false

func _get_first_available_faction() -> String:
	var factions_list = ["player", "ai_red", "ai_green", "ai_yellow"]
	for f in factions_list:
		if not _is_faction_taken(f):
			return f
	return "player"

func _broadcast_lobby_state():
	rpc("client_receive_lobby_state", players)

# --- Server gameplay helper functions ---

func start_game_from_lobby(_scenario_name: String):
	if not is_server:
		return
		
	var main = get_node_or_null("/root/Main")
	if not main:
		return
		
	# Reset all
	GameRules.clear_rules_state()
	GameState.clear_game_state()
	# Same teardown as client_start_game: wipe stale conquest labels before the map
	# reset so no orphaned key survives into the label flush.
	main._sync_split_map_cleanup()
	for code in GameState.countries.keys():
		GameState.countries[code]["owner"] = "neutral"
		GameState.countries[code]["army_strength"] = randi_range(5, 20)
		
	server_claims_completed.clear()
	GameState.current_phase = "starting_selection"
	
	main.main_menu.hide()
	main.hud.show()
	main.hud.set_status_text("Choose your starting region on the Globe.")
	main.hud.hide_action_button()
	main.selected_countries.clear()
	main.map_2d.set_selected_countries([])
	main.map_2d.trigger_redraw()
	main.can_select_yet = true
	
	# Notify clients to load standard scenario on their end
	rpc("client_start_game", "standard")
		
	# Sync initial map state
	broadcast_game_state()

func broadcast_game_state():
	if not is_multiplayer_active or not is_server:
		return
		
	var countries_sync = {}
	for code in GameState.countries.keys():
		var c = GameState.countries[code]
		countries_sync[code] = [c["owner"], c["army_strength"], c.get("manpower", 0.0), c.get("home_faction", "")]

	# Regional buildings sync: region_code -> [fortification, industrial, radar, logistics]
	var regions_sync = {}
	for region_code in GameState.subnational_regions.keys():
		var b = GameState.subnational_regions[region_code].get("buildings", {})
		if b.get("fortification", 0.0) > 0.0 or b.get("industrial", 0.0) > 0.0 or b.get("radar", 0.0) > 0.0 or b.get("logistics", 0.0) > 0.0:
			regions_sync[region_code] = [b.get("fortification", 0.0), b.get("industrial", 0.0), b.get("radar", 0.0), b.get("logistics", 0.0)]

	var faction_names = {}
	for f in GameState.FACTIONS.keys():
		faction_names[f] = GameState.FACTIONS[f]["name"]

	var sync_data = {
		"countries": countries_sync,
		"regions": regions_sync,
		"stockpiles": GameState.faction_stockpiles,
		"incomes": GameState.faction_incomes,
		"cooldowns": GameRules.cooldowns,
		"entrenched": GameRules.entrenched_countries,
		"operations": GameRules.active_operations,
		"current_phase": GameState.current_phase,
		"faction_names": faction_names,
		"diplomacy": {
			"opinions": GameState.diplomacy_opinions,
			"statuses": GameState.diplomacy_statuses,
			"aggression": GameState.diplomacy_aggression,
			"trade_deals": GameState.diplomacy_trade_deals,
			"sanctions": GameState.diplomacy_sanctions,
			"pending_proposals": GameState.diplomacy_pending_proposals,
			"event_log": GameState.diplomacy_event_log,
			"coalitions": GameState.diplomacy_coalitions,
			"locked_pairs": GameState.diplomacy_locked_pairs
		}
	}
	
	rpc("client_receive_sync", sync_data)

func broadcast_operation_started(sources: Array, target_code: String, op: Dictionary):
	rpc("client_visualize_operation_started", sources, target_code, op["attacker_faction"], op["is_reinforcement"], op["total_force"])

func broadcast_combat_event(outcome: Dictionary):
	rpc("client_visualize_combat_event", outcome)

func broadcast_operation_canceled(op: Dictionary):
	rpc("client_visualize_operation_canceled", op)

func broadcast_economic_action(target_code: String, text: String, color: Color):
	rpc("client_visualize_economic_action", target_code, text, color)

# --- Peer Connections Callbacks ---

func _on_peer_connected(id: int):
	print("Peer connected: ", id)
	if is_server:
		pass

func _on_peer_disconnected(id: int):
	print("Peer disconnected: ", id)
	if players.has(id):
		var p_name = players[id]["name"]
		players.erase(id)
		if is_server:
			_broadcast_lobby_state()
			lobby_updated.emit()
			
			var main = get_node_or_null("/root/Main")
			if main and main.hud:
				main.hud.set_status_text("Player " + p_name + " disconnected.")

func _on_connected_to_server():
	print("Connected to server successfully.")
	# Request registration
	rpc_id(1, "server_request_register", local_player_name, local_faction)

func _on_connection_failed():
	print("Connection failed.")
	connection_failed.emit()
	disconnect_game()

func _on_server_disconnected():
	print("Server disconnected.")
	disconnect_game()

@rpc("any_peer", "call_local", "reliable")
func server_request_economic_action(type: String, code: String):
	if not is_server:
		return
	var peer_id = multiplayer.get_remote_sender_id()
	if peer_id == 0:
		peer_id = multiplayer.get_unique_id()
	if not players.has(peer_id):
		return

	var faction = players[peer_id]["faction"]
	var stock = GameState.faction_stockpiles[faction]

	# Mobilize is a country-level troop action; every other facility is regional.
	if type == "mobilize":
		var result := GameRules.mobilize_country(code, faction)
		if result["ok"]:
			broadcast_economic_action(code, "+%d Troops" % int(result["troops_added"]), GameState.FACTIONS[faction]["color"])
			broadcast_game_state()
		return

	# Regional facility: `code` is a subnational region; ownership comes from its parent country.
	var region = GameState.subnational_regions.get(code)
	if not region:
		return
	var parent_code: String = region.get("parent_country", "")
	var c = GameState.countries.get(parent_code)
	if not c or c["owner"] != faction:
		return

	if type == "fortify":
		if GameState.get_region_building_level(code, "fortification") < 4.0 and stock["money"] >= 150.0 and stock["iron"] >= 50.0:
			stock["money"] -= 150.0
			stock["iron"] -= 50.0
			GameState.increment_region_building(code, "fortification")
			var lvl = int(GameState.get_region_building_level(code, "fortification"))
			broadcast_economic_action(parent_code, "🛡️ Fortified Lvl %d" % lvl, GameState.FACTIONS[faction]["color"])
			broadcast_game_state()
	elif type == "industrialize":
		if stock["money"] >= 200.0 and stock["coal"] >= 50.0 and stock["iron"] >= 50.0:
			stock["money"] -= 200.0
			stock["coal"] -= 50.0
			stock["iron"] -= 50.0
			GameState.increment_region_building(code, "industrial")
			broadcast_economic_action(parent_code, "🏭 Factory Built", GameState.FACTIONS[faction]["color"])
			broadcast_game_state()
	elif type == "radar":
		if GameState.get_region_building_level(code, "radar") < 2.0 and stock["money"] >= 120.0 and stock["iron"] >= 30.0 and stock["oil"] >= 30.0:
			stock["money"] -= 120.0
			stock["iron"] -= 30.0
			stock["oil"] -= 30.0
			GameState.increment_region_building(code, "radar")
			var lvl = int(GameState.get_region_building_level(code, "radar"))
			broadcast_economic_action(parent_code, "📡 Radar Lvl %d" % lvl, GameState.FACTIONS[faction]["color"])
			broadcast_game_state()
	elif type == "supply_depot":
		if GameState.get_region_building_level(code, "logistics") < 2.0 and stock["money"] >= 150.0 and stock["coal"] >= 40.0:
			stock["money"] -= 150.0
			stock["coal"] -= 40.0
			GameState.increment_region_building(code, "logistics")
			var lvl = int(GameState.get_region_building_level(code, "logistics"))
			broadcast_economic_action(parent_code, "📦 Supply Depot Lvl %d" % lvl, GameState.FACTIONS[faction]["color"])
			broadcast_game_state()

# --- Starting country selection RPC handlers ---

@rpc("any_peer", "call_local", "reliable")
func server_request_starting_claim(code: String):
	if not is_server:
		return
		
	if GameState.current_phase != "starting_selection":
		return
		
	var peer_id = multiplayer.get_remote_sender_id()
	# When call_local fires on the server itself, get_remote_sender_id() returns 0.
	# Fall back to our own unique ID (peer 1 for the server/host).
	if peer_id == 0:
		peer_id = multiplayer.get_unique_id()
	if not players.has(peer_id):
		return
		
	var faction = players[peer_id]["faction"]
	
	# Check if this peer/faction has already claimed a country
	if server_claims_completed.has(peer_id):
		return
		
	# Check if country is neutral
	if not GameState.countries.has(code) or GameState.countries[code]["owner"] != "neutral":
		return
		
	# Claim country for the peer's faction
	var c = GameState.countries[code]
	GameState.set_country_owner(code, faction)
	c["army_strength"] = 50
	GameState.FACTIONS[faction]["name"] = c["name"]
	server_claims_completed[peer_id] = true
	GameState.update_faction_incomes()
	
	# Visual feedback beep and text on all clients
	rpc("client_visualize_starting_claim", code, faction, c["name"])
	
	# Sync updated state to all clients
	broadcast_game_state()
	
	# Check if all human players have claimed
	var all_claimed = true
	for p_id in players.keys():
		if not server_claims_completed.has(p_id):
			all_claimed = false
			break
			
	if all_claimed:
		# All human players claimed! Now spawn AIs on remaining neutral countries
		var neutral_countries = []
		for k in GameState.countries.keys():
			if GameState.countries[k]["owner"] == "neutral":
				neutral_countries.append(k)
		neutral_countries.shuffle()
		
		var all_factions = ["player", "ai_red", "ai_green", "ai_yellow"]
		var human_factions = []
		for p_id in players.keys():
			human_factions.append(players[p_id]["faction"])
			
		for fac in all_factions:
			if not fac in human_factions:
				# This is an AI faction! Assign a random country
				if not neutral_countries.is_empty():
					var ai_code = neutral_countries.pop_back()
					var ai_c = GameState.countries[ai_code]
					GameState.set_country_owner(ai_code, fac)
					ai_c["army_strength"] = 40
					GameState.FACTIONS[fac]["name"] = ai_c["name"]
					
		GameState.update_faction_incomes()
		
		# Transition phase
		GameState.current_phase = "waiting_for_first_move"
		
		# Sync final state to clients
		broadcast_game_state()
		
		# Transition client play screens
		rpc("client_transition_to_play")

@rpc("authority", "call_local", "reliable")
func client_visualize_starting_claim(code: String, faction: String, country_name: String):
	var main = get_node_or_null("/root/Main")
	if main:
		SoundManager.play_capture_sound()
		var fac_name = GameState.FACTIONS[faction]["name"]
		main.hud.set_status_text(fac_name + " claimed " + country_name + " as starting country.")
		main.spawn_floating_text(code, "Claimed!", GameState.FACTIONS[faction]["color"])

@rpc("authority", "call_local", "reliable")
func client_transition_to_play():
	var main = get_node_or_null("/root/Main")
	if not main:
		return
		
	GameState.current_phase = "waiting_for_first_move"
	main.hud.set_speed_controls_visible(is_server) # Only host can pause/speed up
	main.hud.force_set_game_speed(1.0)
	main.game_speed = 1.0
	
	main.hud.set_status_text("All players claimed starting regions! Make your first move.")
	main.update_all_country_labels()
	main.update_hud()
	
	# Clear local selected countries and select local player's starting country
	main.selected_countries.clear()
	
	var start_code = ""
	for code in GameState.countries.keys():
		if GameState.countries[code]["owner"] == local_faction:
			start_code = code
			break
			
	if start_code != "":
		main.selected_countries.append(start_code)
		main.map_2d.set_selected_countries(main.selected_countries)
		
	main.hud.show()
	main.main_menu.hide()
	GameRules.invalidate_vision_cache()
	GameState.update_faction_incomes()
	main.map_2d.trigger_redraw()
	main.hud.update_leaderboard()
