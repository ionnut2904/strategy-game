extends Node3D

@onready var globe_mesh = $GlobeMeshInstance
@onready var camera_controller = $CameraGimbalY
@onready var click_area = $GlobeMeshInstance/GlobeClickArea
@onready var map_viewport = $MapViewport
@onready var map_2d = $MapViewport/Map2D

# UI Nodes
@onready var main_menu = $UI/MainMenu
@onready var hud = $UI/HUD
@onready var settings_panel = $UI/SettingsPanel

# Raycasting / Hover state
var last_hovered_country = ""
var selected_countries: Array[String] = []
var can_select_yet = false
var pending_target_code = ""

var save_load_dialog: PanelContainer
var save_load_vbox: VBoxContainer
var dialog_title: Label
var dialog_mode_is_save := false

var credits_overlay: Control
var achievements_overlay: Control
var achievements_vbox: VBoxContainer
var multiplayer_lobby: Control
var toast_container: VBoxContainer

# --- Performance: Hover throttling ---
# Only re-check which country the mouse is over when it moves at least this many pixels
const HOVER_PIXEL_THRESHOLD = 4.0
var _last_hover_screen_pos: Vector2 = Vector2(-9999, -9999)
var _last_hover_uv: Vector2 = Vector2(-9999, -9999)
const HOVER_UV_THRESHOLD = 0.0005 # ~0.18 degrees

# --- v0.2: Speed, Visual Labels, Leaderboard and Cooldowns ---
var game_speed = 1.0
var country_labels = {} # code -> Label3D
var leaderboard_timer = 0.0 # Time since last leaderboard update

# --- v0.4: Starting Scenarios ---
var current_scenario = "standard"

# Performance: Caching nodes & reactive labels visible updates
var _atmosphere_node: MeshInstance3D = null
var _starfield_node: MeshInstance3D = null
var _camera_node: Camera3D = null
var dirty_country_labels = {}
var _dirty_labels_pending_flush: bool = false
var _label_normals: Dictionary = {} # code -> Vector3 unit sphere local normal
var _last_label_cam_local_pos: Vector3 = Vector3(9999, 9999, 9999)
var _cooldown_hud_timer: float = 0.0
const FLOATING_LABEL_POOL_SIZE: int = 20
var _floating_label_pool: Array[Label3D] = []
var _floating_label_tweens: Array[Tween] = []
var _floating_pool_cursor: int = 0
var _defer_leaderboard_update: bool = false
var _leaderboard_dirty: bool = false
var vector_map_2d: VectorMap2D = null
var _plan_transition_tween: Tween = null

func _ready():
	# Setup atmospheric glow, starfield background, and globe night shader
	_setup_v05_visuals()
	
	# Connect collision shape inputs
	click_area.input_event.connect(_on_globe_input_event)
	click_area.mouse_entered.connect(_on_globe_mouse_entered)
	click_area.mouse_exited.connect(_on_globe_mouse_exited)
	
	# Apply saved video settings (or defaults)
	_apply_video_settings()
	
	# Rotate the globe by 180 degrees (PI) to center on GMT 0
	globe_mesh.rotation.y = PI
	
	# Create visual pins for N, S, GMT 0, 90E, 90W
	_create_debug_pins()
	
	# Setup v0.2 features
	_create_country_labels()
	_create_floating_label_pool()
	
	# Setup 2D Vector Plan Mode renderer (subpixel-perfect native vector view)
	vector_map_2d = VectorMap2D.new()
	vector_map_2d.name = "VectorMap2D"
	add_child(vector_map_2d)
	vector_map_2d.setup(self, map_2d)
	vector_map_2d.exit_to_3d_requested.connect(_on_exit_2d_plan_requested)
	camera_controller.zoom_in_to_2d_requested.connect(_on_zoom_in_to_2d_requested)

	# Connect camera drag ended to reset hover pos
	camera_controller.drag_ended.connect(func():
		_last_hover_screen_pos = Vector2(-9999, -9999)
		_last_hover_uv = Vector2(-9999, -9999)
	)
	
	# Connect HUD speed changed signal
	hud.speed_changed.connect(func(new_speed):
		game_speed = new_speed
	)
	
	# Connect to GameRules signals
	GameRules.cooldown_expired.connect(func(code):
		update_country_label(code)
	)
	GameRules.defense_multiplier_changed.connect(func(code, _new_multiplier):
		update_country_label(code)
		if last_hovered_country == code or (not selected_countries.is_empty() and selected_countries[0] == code):
			update_hud()
	)
	
	# Initial UI state
	show_menu()
	
	var btn_load = main_menu.get_node_or_null("MenuCard/VBoxContainer/LoadGameButton")
	if btn_load:
		btn_load.pressed.connect(func():
			_on_load_campaign_pressed()
		)
		
	var btn_ach = main_menu.get_node_or_null("MenuCard/VBoxContainer/AchievementsButton")
	if btn_ach:
		btn_ach.pressed.connect(func():
			SoundManager.play_click_sound()
			show_achievements_dialog()
		)
		
	var btn_credits = main_menu.get_node_or_null("MenuCard/VBoxContainer/CreditsButton")
	if btn_credits:
		btn_credits.pressed.connect(func():
			SoundManager.play_click_sound()
			if credits_overlay:
				credits_overlay.show()
		)
		
	GameState.achievement_unlocked.connect(_on_achievement_unlocked)
		
	_create_save_load_dialog_ui()
	_create_achievements_ui()
	_create_credits_ui()
	_create_toast_container_ui()
	
	# Instantiate Multiplayer Lobby UI
	var lobby_script = load("res://ui/multiplayer_lobby_ui.gd")
	multiplayer_lobby = Control.new()
	multiplayer_lobby.set_script(lobby_script)
	$UI.add_child(multiplayer_lobby)
	
	var btn_multi = Button.new()
	btn_multi.name = "MultiplayerButton"
	btn_multi.text = "Host / Join Multiplayer"
	btn_multi.custom_minimum_size = Vector2(0, 38)
	btn_multi.add_theme_font_size_override("font_size", 14)
	var menu_vbox = main_menu.get_node_or_null("MenuCard/VBoxContainer")
	if menu_vbox:
		menu_vbox.add_child(btn_multi)
		menu_vbox.move_child(btn_multi, 5)
		btn_multi.pressed.connect(func():
			SoundManager.play_click_sound()
			main_menu.hide()
			multiplayer_lobby.show_lobby()
		)

func _process(delta):
	# Update FPS label every frame
	hud.set_fps(Engine.get_frames_per_second())
		
	# Update HUD for ticking cooldowns (throttled to 0.1s to match %.1fs display precision)
	if GameState.current_phase == "playing" and (last_hovered_country != "" or not selected_countries.is_empty()):
		var target_code = last_hovered_country if last_hovered_country != "" else selected_countries[0]
		if GameRules.is_on_cooldown(target_code):
			_cooldown_hud_timer += delta
			if _cooldown_hud_timer >= 0.1:
				_cooldown_hud_timer = 0.0
				update_hud()
		else:
			_cooldown_hud_timer = 0.0
	else:
		_cooldown_hud_timer = 0.0
			
	# Leaderboard periodic update
	if GameState.current_phase == "playing":
		leaderboard_timer += delta * game_speed
		if leaderboard_timer >= 10.0:
			leaderboard_timer = 0.0
			hud.update_leaderboard()
			
	# Game loop processing (delegated to GameRules)
	if GameState.current_phase == "playing":
		process_game_loop(delta * game_speed)
		
	# Rotate the globe slowly for a cinematic main menu background
	if GameState.current_phase == "menu":
		globe_mesh.rotate_y(0.04 * delta)

	if not is_2d_plan_active():
		# Update starfield position and light uniforms
		_update_v05_visuals()

		# Dynamic reactive visibility culling & update of visible 3D troop labels
		_update_labels_and_dirty()

func process_game_loop(delta: float):
	if MultiplayerManager.is_multiplayer_active and not MultiplayerManager.is_server:
		return
		
	var tick = GameRules.process_game_tick(delta)
	
	if tick["growth_occurred"]:
		for code in tick["grown_regions"]:
			update_country_label(code)
		if is_2d_plan_active():
			vector_map_2d.mark_state_dirty()
		hud.update_leaderboard()
		update_hud()
		if MultiplayerManager.is_multiplayer_active and MultiplayerManager.is_server:
			MultiplayerManager.broadcast_game_state()
		
	# 1. Visualize active operation updates (only animate 3D SubViewport when in 3D mode)
	if not GameRules.active_operations.is_empty() and not is_2d_plan_active():
		map_2d.set_process(true)
		
	# 2. Visualize newly started AI operations (supports Joint Attacks)
	for attack in tick["ai_attacks"]:
		var tgt_code = attack["target_code"]
		var force = attack["attack_force"]
		var faction_id = attack["attacker_faction"]
		var is_reinf = attack.get("is_reinforcement", false)
		
		# Retrieve participating sources
		var sources = attack.get("sources", [{"code": attack["source_code"], "force": force}])
		for src in sources:
			var s_code = src["code"]
			var s_force = src["force"]
			update_country_label(s_code)
			spawn_floating_text(s_code, "-" + str(s_force), Color(1.0, 0.3, 0.3))
		
		var tgt_name = GameState.countries[tgt_code]["name"]
		var faction_name = GameState.FACTIONS[faction_id]["name"]
		if is_reinf:
			hud.set_status_text(faction_name + " dispatched reinforcements to " + tgt_name + ".")
			SoundManager.play_synth_beep(330.0, 0.1, -15.0, "sine")
		else:
			hud.set_status_text(faction_name + " launched an invasion of " + tgt_name + "!")
			SoundManager.play_synth_beep(220.0, 0.15, -12.0, "sawtooth")
			
		if MultiplayerManager.is_multiplayer_active and MultiplayerManager.is_server:
			MultiplayerManager.broadcast_operation_started(sources, tgt_code, { "attacker_faction": faction_id, "is_reinforcement": is_reinf, "total_force": force })
			MultiplayerManager.broadcast_game_state()
	if not tick["ai_attacks"].is_empty() and is_2d_plan_active():
		vector_map_2d.mark_state_dirty()
		
	# 3. Visualize finished operations (combats resolved)
	_defer_leaderboard_update = true
	_leaderboard_dirty = false
	for outcome in tick["finished_operations"]:
		_visualize_multi_combat_event(outcome)
		if MultiplayerManager.is_multiplayer_active and MultiplayerManager.is_server:
			MultiplayerManager.broadcast_combat_event(outcome)
			MultiplayerManager.broadcast_game_state()
	_defer_leaderboard_update = false
	if _leaderboard_dirty:
		_leaderboard_dirty = false
		hud.update_leaderboard()
		
	# 4. Visualize canceled/interrupted operations
	for op in tick["canceled_operations"]:
		var tgt_name = GameState.countries[op["target_code"]]["name"]
		var faction_name = GameState.FACTIONS[op["attacker_faction"]]["name"]
		hud.set_status_text(faction_name + "'s invasion of " + tgt_name + " was interrupted!")
		if MultiplayerManager.is_multiplayer_active and MultiplayerManager.is_server:
			MultiplayerManager.broadcast_operation_canceled(op)
			MultiplayerManager.broadcast_game_state()

func _visualize_combat_event(event: Dictionary):
	var src_code = event["source_code"]
	var tgt_code = event["target_code"]
	var attacker_faction = event["attacker_faction"]
	var is_reinforcement = event.get("is_reinforcement", false)
	var attack_force = event["attack_force"]
	var conquered = event["conquered"]
	
	# Update labels
	update_country_label(src_code)
	update_country_label(tgt_code)
	
	if is_reinforcement:
		SoundManager.play_attack_sound()
		map_2d.flash_country(tgt_code, Color.BLUE, 0.4)
		spawn_floating_text(tgt_code, "+" + str(attack_force), Color(0.2, 0.6, 1.0))
		if is_2d_plan_active():
			vector_map_2d.mark_state_dirty()
		if attacker_faction == MultiplayerManager.local_faction:
			hud.set_status_text("Reinforced " + GameState.countries[tgt_code]["name"] + " with " + str(attack_force) + " troops.")
		else:
			var faction_name = GameState.FACTIONS[attacker_faction]["name"]
			hud.set_status_text(faction_name + " reinforced " + GameState.countries[tgt_code]["name"] + " with " + str(attack_force) + " troops.")
	else:
		SoundManager.play_attack_sound()
		if conquered:
			var faction_color = GameState.FACTIONS[attacker_faction]["color"]
			map_2d.flash_country(tgt_code, faction_color, 0.6)
			spawn_floating_text(tgt_code, "Conquered!", faction_color)
			spawn_floating_text(src_code, "-" + str(attack_force), Color(1.0, 0.3, 0.3))
			SoundManager.play_capture_sound()
			
			if attacker_faction == MultiplayerManager.local_faction:
				hud.set_status_text("Conquered " + GameState.countries[tgt_code]["name"] + "!")
			else:
				var f_name = GameState.FACTIONS[attacker_faction]["name"]
				hud.set_status_text(f_name + " conquered " + GameState.countries[tgt_code]["name"] + "!")
				
			check_win_conditions()
			map_2d.trigger_redraw()
			if _defer_leaderboard_update:
				_leaderboard_dirty = true
			else:
				hud.update_leaderboard()
		else:
			map_2d.flash_country(tgt_code, Color.RED, 0.4)
			spawn_floating_text(tgt_code, "-" + str(attack_force), Color(1.0, 0.3, 0.3))
			if is_2d_plan_active():
				vector_map_2d.mark_state_dirty()
			if attacker_faction == MultiplayerManager.local_faction:
				hud.set_status_text("Attack failed on " + GameState.countries[tgt_code]["name"] + ".")

func _visualize_multi_combat_event(event: Dictionary):
	var sources = event["sources"]
	var tgt_code = event["target_code"]
	var attacker_faction = event["attacker_faction"]
	var is_reinforcement = event.get("is_reinforcement", false)
	var attack_force = event["attack_force"]
	var conquered = event["conquered"]
	
	# Update target label and all source labels
	update_country_label(tgt_code)
	for src in sources:
		update_country_label(src["code"])
		
	if is_reinforcement:
		SoundManager.play_attack_sound()
		map_2d.flash_country(tgt_code, Color.BLUE, 0.4)
		spawn_floating_text(tgt_code, "+" + str(attack_force), Color(0.2, 0.6, 1.0))
		if is_2d_plan_active():
			vector_map_2d.mark_state_dirty()
		if attacker_faction == MultiplayerManager.local_faction:
			hud.set_status_text("Reinforced " + GameState.countries[tgt_code]["name"] + " with " + str(attack_force) + " troops.")
		else:
			var faction_name = GameState.FACTIONS[attacker_faction]["name"]
			hud.set_status_text(faction_name + " reinforced " + GameState.countries[tgt_code]["name"] + " with " + str(attack_force) + " troops.")
	else:
		if conquered:
			GameRules.invalidate_vision_cache()
			var faction_color = GameState.FACTIONS[attacker_faction]["color"]
			map_2d.flash_country(tgt_code, faction_color, 0.6)
			spawn_floating_text(tgt_code, "Conquered!", faction_color)
			SoundManager.play_capture_sound()
			
			if attacker_faction == MultiplayerManager.local_faction:
				hud.set_status_text("Conquered " + GameState.countries[tgt_code]["name"] + "!")
				
				# Achievements
				GameState.unlock_achievement("first_conquest")
				
				var player_count = 0
				for code in GameState.countries.keys():
					if GameState.countries[code]["owner"] == MultiplayerManager.local_faction:
						player_count += 1
				if player_count >= 5:
					GameState.unlock_achievement("rising_power")
				if player_count >= 50:
					GameState.unlock_achievement("continental_power")
					
				if GameState.blitzkrieg_mode:
					GameState.unlock_achievement("blitzkrieg_win")
			else:
				var f_name = GameState.FACTIONS[attacker_faction]["name"]
				hud.set_status_text(f_name + " conquered " + GameState.countries[tgt_code]["name"] + "!")
				
			check_win_conditions()
			map_2d.trigger_redraw()
			if _defer_leaderboard_update:
				_leaderboard_dirty = true
			else:
				hud.update_leaderboard()
		else:
			SoundManager.play_attack_sound()
			map_2d.flash_country(tgt_code, Color.RED, 0.4)
			if is_2d_plan_active():
				vector_map_2d.mark_state_dirty()
			spawn_floating_text(tgt_code, "-" + str(attack_force), Color(1.0, 0.3, 0.3))
			if attacker_faction == MultiplayerManager.local_faction:
				hud.set_status_text("Attack failed on " + GameState.countries[tgt_code]["name"] + ".")
			else:
				var defender_faction = GameState.countries[tgt_code]["owner"]
				if defender_faction == MultiplayerManager.local_faction:
					var mult = GameRules.get_defense_multiplier(tgt_code)
					if mult >= GameRules.ENTRENCHED_DEFENSE_MULTIPLIER:
						GameState.unlock_achievement("entrenched_fortress")

# --- 3D Globe Visual Setup (Labels & Pins) ---

func _create_country_labels():
	# Container for the 3D Label3Ds
	var container = Node3D.new()
	container.name = "CountryLabels"
	globe_mesh.add_child(container)
	
	for code in GameState.countries.keys():
		var c = GameState.countries[code]
		var pos = lat_lon_to_point(c["center_2d"].x, c["center_2d"].y)
		
		var label = Label3D.new()
		label.text = str(c["army_strength"])
		label.position = pos * 1.02 # Slightly above the globe surface to avoid clipping
		label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		label.font_size = 12
		label.pixel_size = 0.0015 # Make labels much smaller and cleaner!
		label.outline_size = 3
		label.outline_modulate = Color.BLACK
		
		var faction = GameState.FACTIONS[c["owner"]]
		label.modulate = faction["color"].lightened(0.25)
		
		container.add_child(label)
		country_labels[code] = label
		_label_normals[code] = pos
		
	update_troop_labels_mode()

func update_country_label(code: String):
	dirty_country_labels[code] = true
	_dirty_labels_pending_flush = true

func _real_update_country_label(code: String):
	if not country_labels.has(code):
		return
	var label = country_labels[code]
	var c = GameState.countries[code]
	
	var local_f = MultiplayerManager.local_faction
	var is_code_visible = GameRules.is_country_visible(code, local_f)
	
	var mult = GameRules.get_defense_multiplier(code)
	var new_text = ""
	if is_code_visible:
		if mult >= GameRules.ENTRENCHED_DEFENSE_MULTIPLIER:
			new_text = str(c["army_strength"]) + " 🛡️"
		else:
			new_text = str(c["army_strength"])
	else:
		new_text = "???"
		
	if label.text != new_text:
		label.text = new_text
		
	var faction = GameState.FACTIONS[c["owner"]]
	var target_modulate = Color.WHITE
	if not is_code_visible:
		target_modulate = Color(0.4, 0.45, 0.55, 0.7) # Fog of war shrouded label tint
	elif GameRules.is_on_cooldown(code):
		target_modulate = faction["color"].darkened(0.3)
		target_modulate.a = 0.6
	else:
		target_modulate = faction["color"].lightened(0.25)
		
	if label.modulate != target_modulate:
		label.modulate = target_modulate

func spawn_labels_for_new_country(code: String):
	if not GameState.countries.has(code):
		return
	if country_labels.has(code):
		update_country_label(code)
		return
		
	var c = GameState.countries[code]
	var pos = lat_lon_to_point(c["center_2d"].x, c["center_2d"].y)
	
	var container = globe_mesh.get_node_or_null("CountryLabels")
	if container:
		var label = Label3D.new()
		label.text = str(c["army_strength"])
		label.position = pos * 1.02 # Slightly above the globe surface
		label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		label.font_size = 12
		label.pixel_size = 0.0015
		label.outline_size = 3
		label.outline_modulate = Color.BLACK
		
		var faction = GameState.FACTIONS[c["owner"]]
		label.modulate = faction["color"].lightened(0.25)
		
		container.add_child(label)
		country_labels[code] = label
		_label_normals[code] = pos
		
	dirty_country_labels[code] = true
	_dirty_labels_pending_flush = true
	_last_label_cam_local_pos = Vector3(9999, 9999, 9999)
	update_troop_labels_mode()

func remove_labels_for_deleted_country(code: String):
	if country_labels.has(code):
		var label = country_labels[code]
		if is_instance_valid(label):
			label.queue_free()
		country_labels.erase(code)
	_label_normals.erase(code)
	if dirty_country_labels.has(code):
		dirty_country_labels.erase(code)

func _update_labels_and_dirty():
	if GameState.show_troop_labels != "3d" or GameState.current_phase == "menu":
		if _dirty_labels_pending_flush and not dirty_country_labels.is_empty():
			for code in dirty_country_labels.keys():
				_real_update_country_label(code)
			dirty_country_labels.clear()
		_dirty_labels_pending_flush = false
		return

	if not _camera_node:
		_camera_node = get_viewport().get_camera_3d()
	if not _camera_node:
		if _dirty_labels_pending_flush and not dirty_country_labels.is_empty():
			for code in dirty_country_labels.keys():
				_real_update_country_label(code)
			dirty_country_labels.clear()
		_dirty_labels_pending_flush = false
		return

	var cam_local_pos = globe_mesh.to_local(_camera_node.global_position)
	var cam_moved = cam_local_pos.distance_squared_to(_last_label_cam_local_pos) > 0.0001
	if not cam_moved and not _dirty_labels_pending_flush:
		return

	if cam_moved:
		_last_label_cam_local_pos = cam_local_pos
		var cam_dist = cam_local_pos.length()
		var cam_dir = cam_local_pos / max(cam_dist, 0.001)
		var min_dot = clamp((1.0 / max(cam_dist, 1.05)) - 0.30, -0.25, 0.50)

		for code in country_labels.keys():
			var label = country_labels[code]
			var normal: Vector3 = _label_normals.get(code, Vector3.ZERO)
			var is_vis = normal.dot(cam_dir) >= min_dot
			if label.visible != is_vis:
				label.visible = is_vis
			if is_vis and dirty_country_labels.has(code):
				_real_update_country_label(code)
				dirty_country_labels.erase(code)
		_dirty_labels_pending_flush = false
	elif _dirty_labels_pending_flush:
		if not dirty_country_labels.is_empty():
			var still_dirty = {}
			for code in dirty_country_labels.keys():
				if not country_labels.has(code):
					continue
				if country_labels[code].visible:
					_real_update_country_label(code)
				else:
					still_dirty[code] = true
			dirty_country_labels = still_dirty
		_dirty_labels_pending_flush = false

func _process_dirty_labels():
	_dirty_labels_pending_flush = true
	_update_labels_and_dirty()

func update_all_country_labels():
	for code in GameState.countries.keys():
		update_country_label(code)

func update_troop_labels_mode():
	var mode = GameState.show_troop_labels
	
	# Toggle 3D Labels visibility (hidden while 2D Plan Mode is active)
	var labels_visible = (mode == "3d" and GameState.current_phase != "menu" and not is_2d_plan_active())
	set_country_labels_visible(labels_visible)
	
	# Redraw the 2D map to apply/remove flat labels
	map_2d.trigger_redraw()
	if vector_map_2d:
		vector_map_2d.mark_state_dirty()

func set_country_labels_visible(visible_state: bool):
	var container = globe_mesh.get_node_or_null("CountryLabels")
	if container:
		container.visible = visible_state
		if visible_state:
			# Mark all country labels as dirty and reset cam cache so visibility & text update immediately
			for code in GameState.countries.keys():
				dirty_country_labels[code] = true
			_dirty_labels_pending_flush = true
			_last_label_cam_local_pos = Vector3(9999, 9999, 9999)

func _create_floating_label_pool():
	var container = Node3D.new()
	container.name = "FloatingLabels"
	globe_mesh.add_child(container)
	
	for i in range(FLOATING_LABEL_POOL_SIZE):
		var label = Label3D.new()
		label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		label.font_size = 16
		label.pixel_size = 0.002
		label.outline_size = 4
		label.outline_modulate = Color.BLACK
		label.visible = false
		container.add_child(label)
		_floating_label_pool.append(label)
		_floating_label_tweens.append(null)
		
	# Pre-warm font & emoji glyphs at startup so first capture/defense never stalls FreeType/Windows emoji font
	if not _floating_label_pool.is_empty():
		var warm_lbl = _floating_label_pool[0]
		warm_lbl.text = "0123456789+-Conquered!TroopsFactoryBuiltFortifiedRadarSupplyDepot🛡️🏆"
		warm_lbl.position = Vector3(0, 0, 1.05)
		warm_lbl.modulate = Color(1, 1, 1, 0.004)
		warm_lbl.visible = true
		get_tree().process_frame.connect(func():
			if is_instance_valid(warm_lbl) and warm_lbl.modulate.a < 0.01:
				warm_lbl.visible = false
		, CONNECT_ONE_SHOT)

func spawn_floating_text(code: String, text_val: String, color: Color):
	if is_2d_plan_active():
		return
	if GameState.current_phase == "menu" or not GameState.countries.has(code):
		return
	# Skip floating text for territories shrouded by Fog of War
	if not GameRules.is_country_visible(code, MultiplayerManager.local_faction):
		return
	var c = GameState.countries[code]
	var pos = _label_normals.get(code, lat_lon_to_point(c["center_2d"].x, c["center_2d"].y))
	# Skip spawning 3D nodes on the back side of the globe away from the camera
	if not _camera_node:
		_camera_node = get_viewport().get_camera_3d()
	if _camera_node:
		var cam_local_dir = globe_mesh.to_local(_camera_node.global_position).normalized()
		if pos.dot(cam_local_dir) < -0.15:
			return
	
	if _floating_label_pool.is_empty():
		return
		
	# Reuse an idle Label3D from the pool (or recycle oldest active slot)
	var chosen_idx = -1
	for i in range(_floating_label_pool.size()):
		if not _floating_label_pool[i].visible:
			chosen_idx = i
			break
	if chosen_idx == -1:
		chosen_idx = _floating_pool_cursor
		_floating_pool_cursor = (_floating_pool_cursor + 1) % _floating_label_pool.size()
		
	var old_tween = _floating_label_tweens[chosen_idx]
	if old_tween and old_tween.is_valid():
		old_tween.kill()
		
	var label = _floating_label_pool[chosen_idx]
	label.text = text_val
	label.position = pos * 1.04
	label.modulate = Color(color.r, color.g, color.b, 1.0)
	label.visible = true
	
	var tween = create_tween()
	_floating_label_tweens[chosen_idx] = tween
	tween.set_parallel(true)
	tween.tween_property(label, "position", pos * 1.15, 0.8)
	tween.tween_property(label, "modulate:a", 0.0, 0.8)
	tween.chain().tween_callback(func():
		if is_instance_valid(label):
			label.visible = false
	)

# Convert a 3D point on the unit sphere surface to geographic Lon/Lat (degrees).
# Standard un-mirrored SphereMesh UV formula: U = atan2(x, z) / (2*PI) + 0.5
# Inverting: lon = atan2(p.x, p.z) degrees
#   lon= 0° at +Z (front, facing camera) | lon=+90°E at +X | lon=-90°W at -X | lon=±180° at -Z (back seam)
# V = 0.5 - asin(y) / PI  → lat = asin(y) degrees
func get_lat_lon_from_point(p: Vector3) -> Vector2:
	var lat = rad_to_deg(asin(clamp(p.y, -1.0, 1.0)))
	var lon = rad_to_deg(atan2(p.z, p.x))
	return Vector2(lon, lat)

func _on_globe_input_event(_camera, event, click_position, _normal, _shape_idx):
	# Performance: skip all expensive hit-testing while the camera is being dragged
	if camera_controller.dragging_camera:
		return

	if event is InputEventMouseMotion:
		# 1. Screen-space pixel threshold check
		var screen_pos = event.position
		if screen_pos.distance_to(_last_hover_screen_pos) < HOVER_PIXEL_THRESHOLD:
			return
		_last_hover_screen_pos = screen_pos

	if event is InputEventMouseMotion or (event is InputEventMouseButton and event.pressed):
		# Convert the 3D hit point to the globe's local unit-sphere surface
		var local_pos = globe_mesh.to_local(click_position).normalized()

		# Compute UV using the same formula as Godot's SphereMesh:
		#   U = atan2(-x, -z) / (2π) + 0.5 → corrected horizontal mirror and globe rotation
		#   V = 0.5 - asin(y) / π           → V=0 at north pole, V=1 at south pole
		var u = atan2(-local_pos.x, -local_pos.z) / (2.0 * PI) + 0.5
		
		if u < 0.0:
			u += 1.0
		elif u >= 1.0:
			u -= 1.0
			
		var v = 0.5 - asin(clamp(local_pos.y, -1.0, 1.0)) / PI
		v = clamp(v, 0.0, 1.0)
		
		var current_uv = Vector2(u, v)

		# 2. UV coordinate threshold check (skip if moved less than ~0.18 degrees)
		if event is InputEventMouseMotion:
			if current_uv.distance_to(_last_hover_uv) < HOVER_UV_THRESHOLD:
				return
			_last_hover_uv = current_uv

		# Map UV to texture pixel space, matching map_2d.gd's coordinate system
		var pixel_pos = Vector2(u * map_2d.MAP_WIDTH, v * map_2d.MAP_HEIGHT)

		# Look up the country in the same scaled-polygon space used for rendering
		var country_code = map_2d.get_country_at_pixel(pixel_pos)

		if event is InputEventMouseMotion:
			var redraw_needed = false
			if country_code != last_hovered_country:
				last_hovered_country = country_code
				map_2d.set_hovered_country(country_code)
				redraw_needed = true
			
			if map_2d.show_subdivisions:
				var sub_code = map_2d.get_subnational_region_at_pixel(pixel_pos)
				if sub_code != map_2d.hovered_subnational_id:
					map_2d.hovered_subnational_id = sub_code
					redraw_needed = true
			else:
				if map_2d.hovered_subnational_id != "":
					map_2d.hovered_subnational_id = ""
					redraw_needed = true
					
			if redraw_needed:
				map_2d.queue_highlight_redraw()
				update_hud()

		elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
			select_country(country_code)

func _on_globe_mouse_entered():
	pass

func _on_globe_mouse_exited():
	if last_hovered_country != "" or map_2d.hovered_subnational_id != "":
		last_hovered_country = ""
		_last_hover_screen_pos = Vector2(-9999, -9999)
		_last_hover_uv = Vector2(-9999, -9999)
		map_2d.set_hovered_country("")
		map_2d.hovered_subnational_id = ""
		map_2d.queue_highlight_redraw()
		update_hud()

func select_country(code: String):
	SoundManager.play_click_sound()
	
	if GameState.current_phase == "starting_selection":
		if not can_select_yet:
			return
		if code != "" and GameState.countries[code]["owner"] == "neutral":
			if MultiplayerManager.is_multiplayer_active:
				MultiplayerManager.rpc_id(1, "server_request_starting_claim", code)
			else:
				claim_starting_country(code)
	elif GameState.current_phase == "waiting_for_first_move" or GameState.current_phase == "playing":
		var shift_held = Input.is_key_pressed(KEY_SHIFT)
		
		# Decide if we should select the clicked friendly country or target it for reinforcement.
		var should_select = true
		if code != "" and GameState.countries[code]["owner"] == MultiplayerManager.local_faction:
			# If we already have a selection, Shift is not held, and there exists a friendly path
			# to the clicked friendly country, treat it as a target for reinforcement instead of a selection source.
			if not selected_countries.is_empty() and not shift_held and not selected_countries.has(code):
				var has_path = false
				for src in selected_countries:
					var path = GameRules.find_friendly_path(src, code, MultiplayerManager.local_faction)
					if not path.is_empty():
						has_path = true
						break
				if has_path:
					should_select = false
					
		# If clicking a country owned by the player, handle selection
		if should_select and code != "" and GameState.countries[code]["owner"] == MultiplayerManager.local_faction:
			pending_target_code = ""
			hud.hide_action_button()
			
			if shift_held:
				if selected_countries.has(code):
					selected_countries.erase(code)
				else:
					selected_countries.append(code)
			else:
				selected_countries.clear()
				selected_countries.append(code)
				
			map_2d.set_selected_countries(selected_countries)
			
		# Else if clicking another country (neutral, enemy, or friendly neighbor reinforcement target), show action button
		elif not selected_countries.is_empty() and code != "":
			if game_speed == 0.0:
				hud.set_status_text("Game is paused! Unpause to attack.")
				return
				
			# Validate multi-attack
			var error = GameRules.validate_multi_attack(selected_countries, code)
			if error != "":
				if error.contains("cooldown"):
					if GameRules.is_on_cooldown(code) and GameState.countries[code]["owner"] != GameState.countries[selected_countries[0]]["owner"]:
						hud.set_status_text("Target region %s is on cooldown!" % GameState.countries[code]["name"])
					else:
						# Find the specific region on cooldown
						var cooldown_region = ""
						for src in selected_countries:
							if GameRules.is_on_cooldown(src):
								cooldown_region = GameState.countries[src]["name"]
								break
						if cooldown_region != "":
							hud.set_status_text("%s is on cooldown!" % cooldown_region)
						else:
							hud.set_status_text(error)
				else:
					hud.set_status_text(error)
				return
				
			pending_target_code = code
			var target_country = GameState.countries[code]
			var action_text = ""
			if target_country["owner"] == "neutral":
				action_text = "Colonise"
			elif target_country["owner"] == MultiplayerManager.local_faction:
				action_text = "Reinforce"
			else:
				action_text = "Declare War"
			hud.show_action_button(action_text)
				
		else:
			# Clicked empty space or ocean - clear selection
			selected_countries.clear()
			map_2d.set_selected_countries([])
			pending_target_code = ""
			hud.hide_action_button()
			
	update_hud()

func are_neighbors(code1: String, code2: String) -> bool:
	return GameRules.are_neighbors(code1, code2)

func get_neighbors(code: String) -> Array:
	return GameRules.get_neighbors(code)

func launch_attack(source_code: String, target_code: String):
	# Wraps single attack into the multi-attack pipeline for AI compatibility
	launch_multi_attack([source_code], target_code)

func launch_multi_attack(source_codes: Array, target_code: String):
	var outcome = GameRules.resolve_multi_attack(source_codes, target_code)
	_visualize_multi_combat_event(outcome)

func claim_starting_country(code: String):
	SoundManager.play_capture_sound()
	var c = GameState.countries[code]
	c["owner"] = MultiplayerManager.local_faction
	c["army_strength"] = 50 # Give player strong starting army
	
	# Dynamic renaming for the player's starting country
	GameState.FACTIONS[MultiplayerManager.local_faction]["name"] = c["name"]
	
	# Spawn AIs randomly on neutral countries
	var neutral_countries = []
	for k in GameState.countries.keys():
		if GameState.countries[k]["owner"] == "neutral" and k != code:
			neutral_countries.append(k)
			
	var all_factions = ["player", "ai_red", "ai_green", "ai_yellow"]
	var ai_factions = []
	for f in all_factions:
		if f != MultiplayerManager.local_faction:
			ai_factions.append(f)
			
	for ai in ai_factions:
		if neutral_countries.size() > 0:
			var idx = randi() % neutral_countries.size()
			var ai_code = neutral_countries[idx]
			neutral_countries.remove_at(idx)
			
			var ai_country = GameState.countries[ai_code]
			ai_country["owner"] = ai
			ai_country["army_strength"] = 40
			
			# Dynamic renaming for AI factions based on their starting countries
			GameState.FACTIONS[ai]["name"] = ai_country["name"]
			
	GameState.update_faction_incomes()
	GameRules.invalidate_vision_cache()
	update_all_country_labels()
	update_troop_labels_mode()
			
	# Transition to waiting_for_first_move phase
	GameState.current_phase = "waiting_for_first_move"
	hud.set_speed_controls_visible(true)
	hud.force_set_game_speed(1.0)
	game_speed = 1.0
	
	hud.set_status_text("Starting region claimed! Click an adjacent region to make your first move.")
	
	selected_countries.clear()
	selected_countries.append(code)
	map_2d.set_selected_countries(selected_countries)
	
	hud.show()
	main_menu.hide()
	map_2d.trigger_redraw()
	hud.update_leaderboard()

func check_win_conditions():
	var counts = {"player": 0, "ai_red": 0, "ai_green": 0, "ai_yellow": 0, "neutral": 0}
	for code in GameState.countries.keys():
		var country_owner = GameState.countries[code]["owner"]
		if country_owner in counts:
			counts[country_owner] += 1
			
	var local_f = MultiplayerManager.local_faction
	if counts[local_f] == GameState.countries.size():
		GameState.current_phase = "game_over"
		hud.set_status_text("VICTORY! You have conquered the world!")
		hud.show_action_button("Play Again")
		SoundManager.play_victory_sound()
		hud.set_speed_controls_visible(false)
		
		GameState.unlock_achievement("world_conqueror")
	elif counts[local_f] == 0:
		GameState.current_phase = "game_over"
		hud.set_status_text("DEFEAT! Your faction has been eliminated.")
		hud.show_action_button("Try Again")
		SoundManager.play_defeat_sound()
		hud.set_speed_controls_visible(false)

# UI Control functions
func show_menu():
	if vector_map_2d and vector_map_2d.is_active:
		exit_2d_plan_mode(Vector2(0.0, 20.0), false, true)
	GameState.current_phase = "menu"
	main_menu.show()
	hud.hide()
	if multiplayer_lobby:
		multiplayer_lobby.hide()
	selected_countries.clear()
	map_2d.set_selected_countries([])
	map_2d.set_hovered_country("")
	update_troop_labels_mode()
	hud.set_speed_controls_visible(false)
	GameRules.clear_rules_state()

	var main_vbox = main_menu.get_node_or_null("MenuCard/VBoxContainer")
	if main_vbox:
		main_vbox.show()

func start_selection_phase():
	SoundManager.play_click_sound()
	GameRules.clear_rules_state()
	GameState.clear_game_state()
	
	# Reset all countries to neutral
	for code in GameState.countries.keys():
		GameState.countries[code]["owner"] = "neutral"
		GameState.countries[code]["army_strength"] = randi_range(5, 20)
	GameState.update_faction_incomes()
	_sync_split_map_cleanup()
	update_all_country_labels()
	update_troop_labels_mode()
	
	# Smoothly tween globe Y rotation back to center Prime Meridian (GMT 0 facing camera)
	var tween = create_tween()
	tween.set_ease(Tween.EASE_OUT)
	tween.set_trans(Tween.TRANS_CUBIC)
	var current_rot = globe_mesh.rotation.y
	current_rot = fmod(current_rot, 2.0 * PI)
	if current_rot < 0.0:
		current_rot += 2.0 * PI
	globe_mesh.rotation.y = current_rot
	tween.tween_property(globe_mesh, "rotation:y", PI, 1.5)
		
	GameState.current_phase = "starting_selection"
	can_select_yet = false
	
	# Hide menu first
	main_menu.hide()
	hud.show()
	hud.set_status_text("Choose your starting region on the Globe.")
	hud.hide_action_button()
	map_2d.trigger_redraw()
	
	# Delay selection slightly to prevent UI click propagation
	await get_tree().create_timer(0.15).timeout
	can_select_yet = true

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_M and GameState.current_phase != "menu":
			if not (settings_panel and settings_panel.visible) and not (save_load_dialog and save_load_dialog.visible):
				toggle_2d_plan_mode()
				get_viewport().set_input_as_handled()

func is_2d_plan_active() -> bool:
	return vector_map_2d != null and vector_map_2d.is_active and not vector_map_2d._transitioning_out

func _kill_plan_transition_tween() -> void:
	if _plan_transition_tween != null and _plan_transition_tween.is_valid():
		_plan_transition_tween.kill()
	_plan_transition_tween = null

func _get_zoom_sync_k(lat_deg: float) -> float:
	if not camera_controller or not camera_controller.camera:
		return 0.14
	var fov_rad: float = deg_to_rad(camera_controller.camera.fov)
	var tan_half := tan(fov_rad * 0.5)
	var vp_h := maxf(240.0, get_viewport().get_visible_rect().size.y)
	var cos_lat := maxf(0.20, cos(deg_to_rad(lat_deg)))
	return (vp_h * cos_lat) / (VectorMap2D.WORLD_SCALE * 2.0 * tan_half * (180.0 / PI))

func _3d_dist_to_2d_zoom(dist_3d: float, lat_deg: float) -> float:
	var k := _get_zoom_sync_k(lat_deg)
	return clampf(k / maxf(0.05, dist_3d - 1.0), VectorMap2D.MIN_ZOOM, VectorMap2D.MAX_ZOOM)

func _2d_zoom_to_3d_dist(zoom_2d: float, lat_deg: float) -> float:
	var k := _get_zoom_sync_k(lat_deg)
	return clampf(1.0 + k / maxf(0.03, zoom_2d), camera_controller.min_zoom, camera_controller.max_zoom)

func _set_3d_world_active(active: bool) -> void:
	var p_mode := Node.PROCESS_MODE_INHERIT if active else Node.PROCESS_MODE_DISABLED
	if map_viewport:
		map_viewport.process_mode = p_mode
		if not active:
			map_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	if map_2d and map_2d.overlay_viewport:
		map_2d.overlay_viewport.process_mode = p_mode
		if not active:
			map_2d.overlay_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	var labels_container: Node = globe_mesh.get_node_or_null("CountryLabels")
	if labels_container:
		labels_container.process_mode = p_mode
	set_country_labels_visible(active)
	var float_container: Node = globe_mesh.get_node_or_null("FloatingLabels")
	if float_container:
		float_container.process_mode = p_mode
		float_container.visible = active
	globe_mesh.process_mode = p_mode
	globe_mesh.visible = active
	var dir_light := get_node_or_null("DirectionalLight3D")
	if dir_light:
		dir_light.process_mode = p_mode
		dir_light.visible = active
	if _atmosphere_node:
		_atmosphere_node.process_mode = p_mode
		_atmosphere_node.visible = active
	if _starfield_node:
		_starfield_node.process_mode = p_mode
		_starfield_node.visible = active
	click_area.process_mode = p_mode
	click_area.input_ray_pickable = active
	camera_controller.process_mode = p_mode
	camera_controller.set_process_unhandled_input(active)
	camera_controller.set_process(active)
	if active and camera_controller.camera:
		camera_controller.camera.make_current()
	elif camera_controller.camera:
		camera_controller.camera.current = false
	if map_2d:
		if active:
			map_2d.trigger_redraw()
			map_2d.queue_highlight_redraw()
			map_2d.set_process(not GameRules.active_operations.is_empty())
		else:
			map_2d.set_process(false)

func toggle_2d_plan_mode() -> void:
	if is_2d_plan_active():
		exit_2d_plan_mode()
	else:
		var center_ll := _get_3d_camera_lon_lat()
		var cam_z: float = camera_controller.camera.position.z
		var match_zoom := _3d_dist_to_2d_zoom(cam_z, center_ll.y)
		enter_2d_plan_mode(center_ll, match_zoom, match_zoom, VectorMap2D.MIN_ZOOM + 0.008)

func enter_2d_plan_mode(center_lon_lat: Vector2, target_2d_zoom: float = -1.0, start_zoom: float = -1.0, handoff_zoom: float = VectorMap2D.MIN_ZOOM + 0.008, cursor_screen_pos: Vector2 = Vector2(-1.0, -1.0)) -> void:
	if not vector_map_2d or GameState.current_phase == "menu":
		return
	var was_fading := vector_map_2d.is_active
	var start_alpha := vector_map_2d.modulate.a if was_fading else 0.0
	_kill_plan_transition_tween()

	camera_controller.dragging_camera = false
	camera_controller.set_process_unhandled_input(false)
	camera_controller.set_process(false)
	click_area.input_ray_pickable = false

	var cam_z: float = camera_controller.camera.position.z
	var resolved_start := start_zoom if start_zoom > 0.0 else _3d_dist_to_2d_zoom(cam_z, center_lon_lat.y)
	var resolved_target := target_2d_zoom if target_2d_zoom > 0.0 else resolved_start

	vector_map_2d.enter_mode(center_lon_lat, resolved_target, resolved_start, handoff_zoom, cursor_screen_pos)
	vector_map_2d.set_transition_alpha(start_alpha)

	_plan_transition_tween = create_tween()
	_plan_transition_tween.set_trans(Tween.TRANS_CUBIC)
	_plan_transition_tween.set_ease(Tween.EASE_OUT)
	_plan_transition_tween.tween_method(vector_map_2d.set_transition_alpha, start_alpha, 1.0, 0.20)
	_plan_transition_tween.finished.connect(func():
		_plan_transition_tween = null
		if is_2d_plan_active():
			vector_map_2d.set_transition_alpha(1.0)
			_set_3d_world_active(false)
	)

	if hud and hud.bottom_hud and hud.bottom_hud.has_method("_update_toggle_visuals"):
		hud.bottom_hud._update_toggle_visuals()

func exit_2d_plan_mode(override_lon_lat: Vector2 = Vector2(999.0, 999.0), pull_out_zoom: bool = false, instant: bool = false) -> void:
	if not vector_map_2d or not vector_map_2d.is_active:
		return
	_kill_plan_transition_tween()

	var cur_2d_zoom: float = vector_map_2d.camera_2d.zoom.x if vector_map_2d.camera_2d else 0.7
	var start_alpha: float = vector_map_2d.modulate.a
	var center_ll := vector_map_2d.begin_exit_fade()
	if absf(override_lon_lat.x) <= 180.0 and absf(override_lon_lat.y) <= 90.0:
		center_ll = override_lon_lat

	_set_3d_world_active(true)
	camera_controller._zoom_transition_cooldown = 0.35

	var globe_rot_offset := wrapf(globe_mesh.rotation.y - PI, -PI, PI) if globe_mesh else 0.0
	var ry := wrapf(deg_to_rad(center_ll.x) + globe_rot_offset, -PI, PI)
	var rx := clampf(-deg_to_rad(center_ll.y), -PI / 2.5, PI / 2.5)
	camera_controller.rotation.y = ry
	camera_controller.target_rotation_y = ry
	camera_controller.camera_gimbal_x.rotation.x = rx
	camera_controller.target_rotation_x = rx

	var match_dist := _2d_zoom_to_3d_dist(cur_2d_zoom, center_ll.y)
	camera_controller.camera.position.z = match_dist
	if pull_out_zoom:
		var dist_to_surf := maxf(0.04, match_dist - 1.0)
		camera_controller.target_zoom = clampf(1.0 + dist_to_surf * camera_controller.ZOOM_STEP, camera_controller.min_zoom, camera_controller.max_zoom)
	else:
		camera_controller.target_zoom = match_dist

	update_all_country_labels()
	update_troop_labels_mode()
	if hud and hud.bottom_hud and hud.bottom_hud.has_method("_update_toggle_visuals"):
		hud.bottom_hud._update_toggle_visuals()

	if instant or start_alpha <= 0.02:
		vector_map_2d.exit_mode()
		return

	_plan_transition_tween = create_tween()
	_plan_transition_tween.set_trans(Tween.TRANS_CUBIC)
	_plan_transition_tween.set_ease(Tween.EASE_OUT)
	_plan_transition_tween.tween_method(vector_map_2d.set_transition_alpha, start_alpha, 0.0, 0.20)
	_plan_transition_tween.finished.connect(func():
		_plan_transition_tween = null
		if vector_map_2d and vector_map_2d._transitioning_out:
			vector_map_2d.exit_mode()
	)

func _get_3d_camera_lon_lat() -> Vector2:
	if globe_mesh and camera_controller and camera_controller.camera:
		var local_pos: Vector3 = globe_mesh.to_local(camera_controller.camera.global_position).normalized()
		var u := wrapf(atan2(-local_pos.x, -local_pos.z) / (2.0 * PI) + 0.5, 0.0, 1.0)
		var lon := (u - 0.5) * 360.0
		var lat := rad_to_deg(asin(clampf(local_pos.y, -1.0, 1.0)))
		return Vector2(lon, lat)
	var ry: float = wrapf(camera_controller.rotation.y, -PI, PI)
	var rx: float = camera_controller.camera_gimbal_x.rotation.x
	return Vector2(rad_to_deg(ry), rad_to_deg(-rx))

func _on_zoom_in_to_2d_requested() -> void:
	if GameState.current_phase == "menu" or is_2d_plan_active():
		return
	var target_ll := _get_3d_camera_lon_lat()
	var cam_z: float = camera_controller.camera.position.z
	var match_zoom := _3d_dist_to_2d_zoom(cam_z, target_ll.y)
	var next_zoom := clampf(match_zoom * VectorMap2D.ZOOM_FACTOR, VectorMap2D.MIN_ZOOM, VectorMap2D.MAX_ZOOM)
	var mouse_pos := get_viewport().get_mouse_position()
	enter_2d_plan_mode(target_ll, next_zoom, match_zoom, match_zoom * 0.88, mouse_pos)

func _on_exit_2d_plan_requested(center_lon_lat: Vector2) -> void:
	exit_2d_plan_mode(center_lon_lat, true)

func update_hud():
	hud.update_hud(last_hovered_country, selected_countries, GameState.current_phase, map_2d.hovered_subnational_id, pending_target_code)

func _on_action_button_pressed():
	SoundManager.play_click_sound()
	if GameState.current_phase == "game_over":
		show_menu()
	elif (GameState.current_phase == "waiting_for_first_move" or GameState.current_phase == "playing") and pending_target_code != "":
		# Start overtime operation
		if MultiplayerManager.is_multiplayer_active:
			MultiplayerManager.rpc_id(1, "server_request_action", selected_countries.duplicate(), pending_target_code)
		else:
			start_operation(selected_countries.duplicate(), pending_target_code)
		
		# Move from first-move selection to playing phase
		if GameState.current_phase == "waiting_for_first_move":
			GameState.current_phase = "playing"
			
		# Clear selection and hide button
		selected_countries.clear()
		map_2d.set_selected_countries([])
		pending_target_code = ""
		hud.hide_action_button()

func start_operation(sources: Array, target_code: String):
	var op = GameRules.start_multi_operation(sources, target_code)
	
	# Update source labels and spawn floating deduction text instantly
	for src in op["sources"]:
		update_country_label(src["code"])
		spawn_floating_text(src["code"], "-" + str(src["force"]), Color(1.0, 0.3, 0.3))
	if is_2d_plan_active():
		vector_map_2d.mark_state_dirty()
		
	var target_name = GameState.countries[target_code]["name"]
	var target_owner = GameState.countries[target_code]["owner"]
	if target_owner == "neutral":
		hud.set_status_text("Colonisation of " + target_name + " started!")
	elif target_owner == MultiplayerManager.local_faction:
		hud.set_status_text("Reinforcements dispatched to " + target_name + ".")
	else:
		hud.set_status_text("Invasion of " + target_name + " launched!")
		
	SoundManager.play_attack_sound()

func _on_start_game_pressed():
	start_selection_phase()



# ─── Settings ────────────────────────────────────────────────────────────────

func _on_settings_button_pressed():
	SoundManager.play_click_sound()
	settings_panel.show_settings()

func _apply_video_settings():
	# Called on startup to restore saved settings (or sane defaults).
	var fps = ProjectSettings.get_setting("application/run/max_fps", 0)
	Engine.max_fps = fps
	var vsync_mode = DisplayServer.VSYNC_ENABLED
	DisplayServer.window_set_vsync_mode(vsync_mode)

# --- Coordinate Helpers & Debug Pins ---

# Converts (lon, lat) to a 3D unit sphere local coordinate
func lat_lon_to_point(lon: float, lat: float) -> Vector3:
	var lat_rad = deg_to_rad(lat)
	var lon_rad = deg_to_rad(lon)
	# Match the sphere UV projection:
	# U = atan2(-x, -z) / (2*PI) + 0.5
	# V = 0.5 - asin(y) / PI
	return Vector3(
		-sin(lon_rad) * cos(lat_rad),
		sin(lat_rad),
		-cos(lon_rad) * cos(lat_rad)
	)

func _create_debug_pins():
	var pin_data = [
		{"name": "N", "coords": Vector2(0, 90), "color": Color(1, 0.2, 0.2)}, # Red
		{"name": "S", "coords": Vector2(0, -90), "color": Color(0.2, 0.2, 1)}, # Blue
		{"name": "GMT 0", "coords": Vector2(0, 0), "color": Color(0.2, 1, 0.2)}, # Green
		{"name": "90 E", "coords": Vector2(90, 0), "color": Color(1, 1, 0.2)}, # Yellow
		{"name": "90 W", "coords": Vector2(-90, 0), "color": Color(1, 0.2, 1)}, # Magenta
	]
	
	for data in pin_data:
		var pos = lat_lon_to_point(data["coords"].x, data["coords"].y)
		
		# Create sphere mesh for pin
		var mesh_instance = MeshInstance3D.new()
		var sphere_mesh = SphereMesh.new()
		sphere_mesh.radius = 0.03
		sphere_mesh.height = 0.06
		mesh_instance.mesh = sphere_mesh
		
		# Create material
		var mat = StandardMaterial3D.new()
		mat.albedo_color = data["color"]
		mat.emission_enabled = true
		mat.emission = data["color"]
		mat.emission_energy_multiplier = 1.0
		mesh_instance.material_override = mat
		
		# Place pin slightly above sphere surface
		mesh_instance.position = pos * 1.03
		globe_mesh.add_child(mesh_instance)
		
		# Create Label3D
		var label = Label3D.new()
		label.text = data["name"]
		label.position = pos * 1.12
		label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		label.font_size = 24
		label.outline_render_priority = 1
		label.modulate = data["color"]
		globe_mesh.add_child(label)

# --- v0.5 Visuals Setup & Update (Starfield, Atmosphere, Night Shader) ---

func _setup_v05_visuals():
	# 1. Custom Globe Shader (day albedo, night-time mask, and glowing gold city lights on land)
	var globe_shader = Shader.new()
	globe_shader.code = """
	shader_type spatial;

	uniform sampler2D albedo_texture : filter_linear_mipmap_anisotropic;
	uniform sampler2D overlay_texture : filter_linear_mipmap_anisotropic;
	uniform vec3 light_direction;
	uniform vec3 night_color : source_color = vec3(0.01, 0.02, 0.04);
	uniform vec3 city_lights_color : source_color = vec3(1.0, 0.7, 0.2);

	varying vec3 v_world_normal;
	varying vec3 v_world_tangent;
	varying vec3 v_world_binormal;

	// Simple procedural noise for city lights
	float hash2(vec2 p) {
		return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453123);
	}

	float noise2(vec2 p) {
		vec2 i = floor(p);
		vec2 f = fract(p);
		vec2 u = f * f * (3.0 - 2.0 * f);
		return mix(mix(hash2(i + vec2(0.0, 0.0)), hash2(i + vec2(1.0, 0.0)), u.x),
				   mix(hash2(i + vec2(0.0, 1.0)), hash2(i + vec2(1.0, 1.0)), u.x), u.y);
	}

	float get_height(vec2 uv, sampler2D tex) {
		vec4 color = texture(tex, uv, -0.55);
		vec3 ocean_color = vec3(0.06, 0.10, 0.16);
		
		// Smoothly fade height to 0 near the ocean to prevent coastal spikes
		float dist_to_ocean = distance(color.rgb, ocean_color);
		float ocean_mask = smoothstep(0.026, 0.040, dist_to_ocean);
		if (ocean_mask < 0.001) {
			return 0.0;
		}
		
		float l_curr = dot(color.rgb, vec3(0.299, 0.587, 0.114));
		float max_c = max(color.r, max(color.g, color.b));
		if (max_c < 0.01) {
			return 0.0;
		}
		vec3 base_color = color.rgb / max_c;
		float l_base = dot(base_color, vec3(0.299, 0.587, 0.114));
		if (l_base < 0.01) {
			return 0.0;
		}
		float factor = l_curr / l_base;
		return smoothstep(0.0, 1.0, factor) * ocean_mask;
	}

	void vertex() {
		v_world_normal = MODEL_NORMAL_MATRIX * NORMAL;
		v_world_tangent = MODEL_NORMAL_MATRIX * TANGENT;
		v_world_binormal = MODEL_NORMAL_MATRIX * BINORMAL;
	}

	void fragment() {
		// Tight 2.8px step keeps country relief beveled & crisp without muddy halos
		vec2 eps = vec2(2.8 / 8192.0, 2.8 / 4096.0);
		float h_left = get_height(UV - vec2(eps.x, 0.0), albedo_texture);
		float h_right = get_height(UV + vec2(eps.x, 0.0), albedo_texture);
		float h_top = get_height(UV - vec2(0.0, eps.y), albedo_texture);
		float h_bottom = get_height(UV + vec2(0.0, eps.y), albedo_texture);
		
		float dh_dx = h_right - h_left;
		float dh_dy = h_bottom - h_top;
		
		// Emboss strength for tactile, bulky country plates
		float bump_strength = 0.45;
		
		// Clamp gradient to prevent spikes on sharp UI elements and text
		float grad_len = length(vec2(dh_dx, dh_dy));
		if (grad_len > 0.30) {
			float scale = 0.30 / grad_len;
			dh_dx *= scale;
			dh_dy *= scale;
		}
		
		vec3 tangent_normal = normalize(vec3(-dh_dx * bump_strength, -dh_dy * bump_strength, 1.0));
		
		// Perturb view-space normal for Godot's built-in PBR shading and reflections
		NORMAL = normalize(TANGENT * tangent_normal.x + BINORMAL * tangent_normal.y + NORMAL * tangent_normal.z);
		
		// Perturb world-space normal for manual day/night transition lighting
		vec3 normal = normalize(
			normalize(v_world_tangent) * tangent_normal.x +
			normalize(v_world_binormal) * tangent_normal.y +
			normalize(v_world_normal) * tangent_normal.z
		);

		// Slight negative LOD bias (-0.55) keeps 8K borders tack-sharp at oblique globe angles
		vec4 day_color = texture(albedo_texture, UV, -0.55);
		
		// Detect land from static base map before compositing dynamic overlays
		vec3 ocean_color = vec3(0.06, 0.10, 0.16);
		float dist_to_ocean = distance(day_color.rgb, ocean_color);
		bool is_land = dist_to_ocean > 0.028;
		
		// Subtle border crease ambient occlusion on land for bulkier, crisp relief
		if (is_land) {
			day_color.rgb *= (1.0 - clamp(grad_len * 0.28, 0.0, 0.12));
		}
		
		// Composite dynamic overlay (premultiplied RGB + alpha from OverlayViewport)
		vec4 ov = texture(overlay_texture, UV, -0.35);
		day_color.rgb = day_color.rgb * (1.0 - ov.a) + ov.rgb;
		
		// Compute day/night transition factor (using light_direction vector)
		float l_dot = dot(normal, normalize(light_direction));
		
		// Smooth transition between day and night
		float day_fraction = smoothstep(-0.15, 0.15, l_dot);
		
		// Generate city lights on land (only on the night-side to maximize performance!)
		float lights = 0.0;
		if (is_land && day_fraction < 0.99) {
			vec2 city_uv = UV * 400.0;
			float n1 = noise2(city_uv);
			float n2 = noise2(city_uv * 2.5);
			if (n1 * n2 > 0.48) {
				lights = smoothstep(0.48, 0.6, n1 * n2);
			}
			// Twinkle variation
			lights *= (0.7 + 0.3 * sin(UV.x * 1000.0 + UV.y * 1000.0));
		}
		
		vec3 night_land_color = night_color;
		if (is_land && day_fraction < 0.99) {
			night_land_color += city_lights_color * lights * 1.5;
		}
		
		vec3 final_color = mix(night_land_color, day_color.rgb, day_fraction);
		
		ALBEDO = final_color;
		
		float night_fraction = 1.0 - day_fraction;
		if (is_land) {
			EMISSION = city_lights_color * lights * 2.0 * night_fraction;
		}
		
		METALLIC = 0.04;
		ROUGHNESS = is_land ? 0.58 : 0.24;
		SPECULAR = is_land ? 0.25 : 0.65;
	}
	"""
	
	var globe_mat = ShaderMaterial.new()
	globe_mat.shader = globe_shader
	globe_mat.set_shader_parameter("albedo_texture", map_viewport.get_texture())
	if map_2d and map_2d.has_method("get_overlay_texture"):
		var ov_tex = map_2d.get_overlay_texture()
		if ov_tex:
			globe_mat.set_shader_parameter("overlay_texture", ov_tex)
	
	var light_dir = $DirectionalLight3D.global_transform.basis.z.normalized()
	globe_mat.set_shader_parameter("light_direction", light_dir)
	globe_mesh.material_override = globe_mat

	# 2. Atmospheric Glow Mesh (slightly larger sphere, fresnel translucent glow)
	var atmosphere = MeshInstance3D.new()
	atmosphere.name = "AtmosphereGlow"
	var sphere_mesh_at = SphereMesh.new()
	sphere_mesh_at.radius = 1.025
	sphere_mesh_at.height = 2.05
	sphere_mesh_at.radial_segments = 64
	sphere_mesh_at.rings = 32
	atmosphere.mesh = sphere_mesh_at
	
	var at_shader = Shader.new()
	at_shader.code = """
	shader_type spatial;
	render_mode unshaded, blend_mix, depth_draw_never, cull_back;
	
	uniform vec4 glow_color : source_color = vec4(0.1, 0.35, 0.8, 1.0);
	uniform float glow_intensity : hint_range(0.0, 10.0) = 1.6;
	uniform float fresnel_power : hint_range(0.1, 10.0) = 4.5;
	uniform vec3 light_direction;
	
	varying vec3 v_world_normal;
	
	void vertex() {
		v_world_normal = MODEL_NORMAL_MATRIX * NORMAL;
	}
	
	void fragment() {
		vec3 normal = normalize(NORMAL);
		vec3 view_dir = normalize(VIEW);
		
		float fresnel = 1.0 - max(dot(normal, view_dir), 0.0);
		fresnel = pow(fresnel, fresnel_power);
		
		vec3 world_normal = normalize(v_world_normal);
		float l_dot = dot(world_normal, normalize(light_direction));
		float light_factor = smoothstep(-0.4, 0.4, l_dot);
		
		float final_glow = fresnel * glow_intensity * (0.2 + 0.8 * light_factor);
		
		ALBEDO = glow_color.rgb;
		ALPHA = final_glow * glow_color.a;
	}
	"""
	var at_mat = ShaderMaterial.new()
	at_mat.shader = at_shader
	at_mat.set_shader_parameter("light_direction", light_dir)
	atmosphere.material_override = at_mat
	atmosphere.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	globe_mesh.add_child(atmosphere)
	_atmosphere_node = atmosphere

	# 3. Starfield Skybox Background Mesh
	var starfield = MeshInstance3D.new()
	starfield.name = "Starfield"
	var sphere_sf = SphereMesh.new()
	sphere_sf.radius = 45.0
	sphere_sf.height = 90.0
	sphere_sf.radial_segments = 64
	sphere_sf.rings = 32
	starfield.mesh = sphere_sf
	
	var starfield_shader = Shader.new()
	starfield_shader.code = """
	shader_type spatial;
	render_mode unshaded, cull_front;
	
	float hash(vec3 p) {
		p = fract(p * vec3(443.8975, 397.2973, 491.1871));
		p += dot(p.xyz, p.yzx + 19.19);
		return fract(p.x * p.y * p.z);
	}
	
	void fragment() {
		vec3 pos = VERTEX * 2.5;
		float n = hash(floor(pos));
		vec3 color = vec3(0.0);
		if (n > 0.993) {
			float intensity = hash(floor(pos) + vec3(1.0));
			intensity *= (0.5 + 0.5 * sin(TIME * 1.5 + n * 10.0));
			color = vec3(intensity);
			float color_rand = hash(floor(pos) - vec3(2.0));
			if (color_rand < 0.25) {
				color *= vec3(0.8, 0.95, 1.25);
			} else if (color_rand > 0.75) {
				color *= vec3(1.25, 0.95, 0.8);
			}
		}
		ALBEDO = color;
	}
	"""
	var sf_mat = ShaderMaterial.new()
	sf_mat.shader = starfield_shader
	starfield.material_override = sf_mat
	starfield.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(starfield)
	_starfield_node = starfield

# Cached last light direction — only push the shader uniform when it actually changes
var _last_light_dir: Vector3 = Vector3.ZERO

func _update_v05_visuals():
	var light_dir = $DirectionalLight3D.global_transform.basis.z.normalized()
	
	# Guard: only update light_direction uniforms when the direction changed
	if light_dir != _last_light_dir:
		_last_light_dir = light_dir
		if globe_mesh.material_override is ShaderMaterial:
			globe_mesh.material_override.set_shader_parameter("light_direction", light_dir)
			
		if _atmosphere_node and _atmosphere_node.material_override is ShaderMaterial:
			_atmosphere_node.material_override.set_shader_parameter("light_direction", light_dir)
		
	# Keep starfield centered on camera (always, camera moves per frame)
	if not _camera_node:
		_camera_node = get_viewport().get_camera_3d()
	if _camera_node and _starfield_node:
		_starfield_node.global_position = _camera_node.global_position

# --- Version 1.0: Save / Load UI and Dialog logic ---

func _on_load_campaign_pressed():
	SoundManager.play_click_sound()
	show_save_load_dialog(false)

func _create_save_load_dialog_ui():
	# 1. Overlay container (takes full screen)
	var overlay = Control.new()
	overlay.name = "SaveLoadOverlay"
	overlay.layout_mode = 3
	overlay.z_index = 20
	overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	overlay.hide()
	$UI.add_child(overlay)

	# Backdrop
	var backdrop = ColorRect.new()
	backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	backdrop.color = UITheme.COLOR_BG_BACKDROP
	backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	overlay.add_child(backdrop)

	# 2. Main dialog frame
	save_load_dialog = PanelContainer.new()
	save_load_dialog.theme_type_variation = &"ModalPanel"
	save_load_dialog.custom_minimum_size = Vector2(500, 0)
	overlay.add_child(save_load_dialog)
	save_load_dialog.set_anchors_and_offsets_preset(Control.PRESET_CENTER, Control.PRESET_MODE_MINSIZE)
	save_load_dialog.grow_horizontal = Control.GROW_DIRECTION_BOTH
	save_load_dialog.grow_vertical = Control.GROW_DIRECTION_BOTH

	var margin = MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 4)
	margin.add_theme_constant_override("margin_top", 2)
	margin.add_theme_constant_override("margin_right", 4)
	margin.add_theme_constant_override("margin_bottom", 2)
	save_load_dialog.add_child(margin)

	var main_vbox = VBoxContainer.new()
	main_vbox.add_theme_constant_override("separation", 12)
	margin.add_child(main_vbox)

	# Title
	dialog_title = Label.new()
	dialog_title.text = "SAVE CAMPAIGN"
	dialog_title.theme_type_variation = &"TitleLabel"
	dialog_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	main_vbox.add_child(dialog_title)

	main_vbox.add_child(HSeparator.new())

	# Scroll area for slots so it never overflows 720p
	var scroll = ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(0, 320)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	main_vbox.add_child(scroll)

	# Slots container
	save_load_vbox = VBoxContainer.new()
	save_load_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	save_load_vbox.add_theme_constant_override("separation", 8)
	scroll.add_child(save_load_vbox)

	main_vbox.add_child(HSeparator.new())

	# Cancel Button
	var btn_cancel = Button.new()
	btn_cancel.text = "Cancel"
	btn_cancel.custom_minimum_size = Vector2(0, 40)
	btn_cancel.pressed.connect(func():
		SoundManager.play_click_sound()
		overlay.hide()
		if GameState.current_phase == "playing" or GameState.current_phase == "waiting_for_first_move":
			if settings_panel:
				settings_panel.show_settings()
	)
	main_vbox.add_child(btn_cancel)

func show_save_load_dialog(is_save: bool):
	dialog_mode_is_save = is_save
	dialog_title.text = "SAVE CAMPAIGN" if is_save else "LOAD CAMPAIGN"

	# Clear old slot items
	for child in save_load_vbox.get_children():
		child.queue_free()

	# Populate slots 1 to 5
	for slot_idx in range(1, 6):
		var info = GameState.get_save_slot_info(slot_idx)

		var slot_panel = PanelContainer.new()
		slot_panel.theme_type_variation = &"CardPanel"
		save_load_vbox.add_child(slot_panel)

		var slot_hbox = HBoxContainer.new()
		slot_hbox.add_theme_constant_override("separation", 12)
		slot_panel.add_child(slot_hbox)

		# Left: Slot Info
		var info_vbox = VBoxContainer.new()
		info_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		slot_hbox.add_child(info_vbox)

		var slot_title = Label.new()
		slot_title.text = "Save Slot %d" % slot_idx
		slot_title.add_theme_font_size_override("font_size", UITheme.FONT_SUBHEADING)
		info_vbox.add_child(slot_title)

		var slot_desc = Label.new()
		slot_desc.theme_type_variation = &"MutedLabel"
		slot_desc.add_theme_font_size_override("font_size", UITheme.FONT_SMALL)
		if info["empty"]:
			slot_desc.text = "Empty Slot"
		else:
			slot_desc.text = "%s - %d regions | %d troops (%s)" % [
				info["scenario"],
				info["regions"],
				info["troops"],
				info["time"]
			]
		info_vbox.add_child(slot_desc)

		# Right: Actions
		var act_btn = Button.new()
		act_btn.theme_type_variation = &"AccentButton"
		act_btn.custom_minimum_size = Vector2(80, 32)
		act_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		if is_save:
			act_btn.text = "Save"
			act_btn.pressed.connect(func():
				_execute_save_to_slot(slot_idx)
			)
		else:
			act_btn.text = "Load"
			act_btn.disabled = info["empty"]
			act_btn.pressed.connect(func():
				_execute_load_from_slot(slot_idx)
			)
		slot_hbox.add_child(act_btn)

		var del_btn = Button.new()
		del_btn.theme_type_variation = &"DangerButton"
		del_btn.text = "Delete"
		del_btn.custom_minimum_size = Vector2(72, 32)
		del_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		del_btn.disabled = info["empty"]
		del_btn.pressed.connect(func():
			_execute_delete_slot(slot_idx)
		)
		slot_hbox.add_child(del_btn)

	var overlay = $UI/SaveLoadOverlay
	if overlay:
		overlay.show()

func _execute_save_to_slot(slot_idx: int):
	SoundManager.play_click_sound()
	var success = GameState.save_game_to_slot(slot_idx)
	if success:
		hud.set_status_text("Campaign saved successfully to Slot %d." % slot_idx)
		show_save_load_dialog(true)
	else:
		hud.set_status_text("Error: Failed to save campaign.")

func _execute_load_from_slot(slot_idx: int):
	SoundManager.play_click_sound()
	var success = GameState.load_game_from_slot(slot_idx)
	if success:
		hud.set_status_text("Campaign loaded successfully from Slot %d." % slot_idx)
		var overlay = $UI/SaveLoadOverlay
		if overlay:
			overlay.hide()
		if settings_panel:
			settings_panel.hide()
	else:
		hud.set_status_text("Error: Failed to load campaign.")

func _execute_delete_slot(slot_idx: int):
	SoundManager.play_click_sound()
	var success = GameState.delete_save_slot(slot_idx)
	if success:
		hud.set_status_text("Save slot %d deleted." % slot_idx)
		show_save_load_dialog(dialog_mode_is_save)
	else:
		hud.set_status_text("Error: Failed to delete save slot.")

func _sync_split_map_cleanup() -> void:
	var stale_labels: Array = []
	for code in country_labels.keys():
		if not GameState.countries.has(code):
			stale_labels.append(code)
	for code in stale_labels:
		remove_labels_for_deleted_country(code)
	if map_2d and map_2d.country_polygons_scaled.size() != GameState.countries.size():
		map_2d.scale_polygons()
	if vector_map_2d:
		vector_map_2d.mark_geometry_dirty()

func on_game_loaded():
	_sync_split_map_cleanup()
	update_all_country_labels()
	update_troop_labels_mode()
	
	map_2d.trigger_redraw()
	
	hud.show()
	main_menu.hide()
	hud.update_leaderboard()
	update_hud()
	
	# Clear active selections
	selected_countries.clear()
	map_2d.set_selected_countries([])
	pending_target_code = ""
	hud.hide_action_button()

# --- Version 1.0: Achievements and Credits Screen UI/Logic ---

func _create_credits_ui():
	# Overlay container (takes full screen)
	credits_overlay = Control.new()
	credits_overlay.name = "CreditsOverlay"
	credits_overlay.z_index = 20
	credits_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	credits_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	credits_overlay.hide()
	$UI.add_child(credits_overlay)

	# Backdrop
	var backdrop = ColorRect.new()
	backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	backdrop.color = UITheme.COLOR_BG_BACKDROP
	backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	credits_overlay.add_child(backdrop)

	# Main frame
	var frame = PanelContainer.new()
	frame.theme_type_variation = &"ModalPanel"
	frame.custom_minimum_size = Vector2(460, 420)
	credits_overlay.add_child(frame)
	frame.set_anchors_and_offsets_preset(Control.PRESET_CENTER, Control.PRESET_MODE_MINSIZE)
	frame.grow_horizontal = Control.GROW_DIRECTION_BOTH
	frame.grow_vertical = Control.GROW_DIRECTION_BOTH

	var vbox = VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 14)
	frame.add_child(vbox)

	# Title
	var title = Label.new()
	title.text = "CREDITS"
	title.theme_type_variation = &"TitleLabel"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox.add_child(title)

	vbox.add_child(HSeparator.new())

	# Scroll area for credits content
	var scroll = ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	vbox.add_child(scroll)

	var content_vbox = VBoxContainer.new()
	content_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content_vbox.add_theme_constant_override("separation", 12)
	scroll.add_child(content_vbox)

	# Credits Text Elements
	var items = [
		{"role": "Lead Developer & Architect", "name": "DeepMind AI Pair"},
		{"role": "Game Engine", "name": "Godot Engine 4.7 (Forward+)"},
		{"role": "Physics Engine", "name": "Godot Jolt Physics 3D"},
		{"role": "Map Pipeline Parser", "name": "Inkscape & Node.js"},
		{"role": "Geographic World Database", "name": "Wikimedia Commons contributors"},
		{"role": "Procedural Starfield & Shaders", "name": "Google DeepMind team"},
		{"role": "Audio Synthesis & Sound Effects", "name": "SoundManager Synth Engine"},
		{"role": "Special Thanks", "name": "Godot Community, open-source contributors, and you for playing!"}
	]

	for item in items:
		var item_vbox = VBoxContainer.new()
		item_vbox.add_theme_constant_override("separation", 2)
		content_vbox.add_child(item_vbox)

		var lbl_role = Label.new()
		lbl_role.text = item["role"].to_upper()
		lbl_role.theme_type_variation = &"SectionLabel"
		lbl_role.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		item_vbox.add_child(lbl_role)

		var lbl_name = Label.new()
		lbl_name.text = item["name"]
		lbl_name.add_theme_font_size_override("font_size", UITheme.FONT_SUBHEADING)
		lbl_name.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		lbl_name.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		item_vbox.add_child(lbl_name)

	vbox.add_child(HSeparator.new())

	# Close Button
	var btn_close = Button.new()
	btn_close.theme_type_variation = &"AccentButton"
	btn_close.text = "Close"
	btn_close.custom_minimum_size = Vector2(0, 40)
	btn_close.pressed.connect(func():
		SoundManager.play_click_sound()
		credits_overlay.hide()
	)
	vbox.add_child(btn_close)

func _create_achievements_ui():
	# Overlay container (takes full screen)
	achievements_overlay = Control.new()
	achievements_overlay.name = "AchievementsOverlay"
	achievements_overlay.z_index = 20
	achievements_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	achievements_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	achievements_overlay.hide()
	$UI.add_child(achievements_overlay)

	# Backdrop
	var backdrop = ColorRect.new()
	backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	backdrop.color = UITheme.COLOR_BG_BACKDROP
	backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	achievements_overlay.add_child(backdrop)

	# Main frame
	var frame = PanelContainer.new()
	frame.theme_type_variation = &"ModalPanel"
	frame.custom_minimum_size = Vector2(520, 460)
	achievements_overlay.add_child(frame)
	frame.set_anchors_and_offsets_preset(Control.PRESET_CENTER, Control.PRESET_MODE_MINSIZE)
	frame.grow_horizontal = Control.GROW_DIRECTION_BOTH
	frame.grow_vertical = Control.GROW_DIRECTION_BOTH

	var vbox = VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 14)
	frame.add_child(vbox)

	# Title
	var title = Label.new()
	title.text = "ACHIEVEMENTS"
	title.theme_type_variation = &"TitleLabel"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox.add_child(title)

	vbox.add_child(HSeparator.new())

	# Scroll area
	var scroll = ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	vbox.add_child(scroll)

	achievements_vbox = VBoxContainer.new()
	achievements_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	achievements_vbox.add_theme_constant_override("separation", 8)
	scroll.add_child(achievements_vbox)

	vbox.add_child(HSeparator.new())

	# Close Button
	var btn_close = Button.new()
	btn_close.theme_type_variation = &"AccentButton"
	btn_close.text = "Close"
	btn_close.custom_minimum_size = Vector2(0, 40)
	btn_close.pressed.connect(func():
		SoundManager.play_click_sound()
		achievements_overlay.hide()
	)
	vbox.add_child(btn_close)

func show_achievements_dialog():
	for child in achievements_vbox.get_children():
		child.queue_free()

	for id in GameState.achievements.keys():
		var ach = GameState.achievements[id]
		var unlocked = ach["unlocked"]

		var ach_panel = PanelContainer.new()
		ach_panel.theme_type_variation = &"GoldCardPanel" if unlocked else &"CardPanel"
		achievements_vbox.add_child(ach_panel)

		var ach_hbox = HBoxContainer.new()
		ach_hbox.add_theme_constant_override("separation", 12)
		ach_panel.add_child(ach_hbox)

		var status_lbl = Label.new()
		status_lbl.text = "🏆" if unlocked else "🔒"
		status_lbl.add_theme_font_size_override("font_size", 22)
		status_lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		ach_hbox.add_child(status_lbl)

		var info_vbox = VBoxContainer.new()
		info_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		info_vbox.add_theme_constant_override("separation", 2)
		ach_hbox.add_child(info_vbox)

		var ach_title = Label.new()
		ach_title.text = ach["title"]
		ach_title.add_theme_font_size_override("font_size", UITheme.FONT_SUBHEADING)
		ach_title.add_theme_color_override("font_color", UITheme.COLOR_TEXT_GOLD if unlocked else UITheme.COLOR_TEXT_MUTED)
		info_vbox.add_child(ach_title)

		var ach_desc = Label.new()
		ach_desc.text = ach["description"]
		ach_desc.add_theme_font_size_override("font_size", UITheme.FONT_SMALL)
		ach_desc.add_theme_color_override("font_color", UITheme.COLOR_TEXT_SECONDARY if unlocked else UITheme.COLOR_TEXT_MUTED)
		info_vbox.add_child(ach_desc)

		var st_lbl = Label.new()
		st_lbl.text = "UNLOCKED" if unlocked else "LOCKED"
		st_lbl.add_theme_font_size_override("font_size", UITheme.FONT_SMALL)
		st_lbl.add_theme_color_override("font_color", UITheme.COLOR_TEXT_SUCCESS if unlocked else UITheme.COLOR_TEXT_MUTED)
		st_lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		ach_hbox.add_child(st_lbl)

	achievements_overlay.show()

func _create_toast_container_ui():
	toast_container = VBoxContainer.new()
	toast_container.name = "AchievementToastContainer"
	toast_container.z_index = 25
	toast_container.mouse_filter = Control.MOUSE_FILTER_IGNORE
	toast_container.add_theme_constant_override("separation", 8)
	$UI.add_child(toast_container)

	toast_container.anchor_left = 0.5
	toast_container.anchor_right = 0.5
	toast_container.anchor_top = 0.0
	toast_container.anchor_bottom = 0.0
	toast_container.offset_left = -180
	toast_container.offset_right = 180
	toast_container.offset_top = 96
	toast_container.offset_bottom = 96
	toast_container.grow_horizontal = Control.GROW_DIRECTION_BOTH
	toast_container.grow_vertical = Control.GROW_DIRECTION_END

func _on_achievement_unlocked(id: String, info: Dictionary):
	# Play victory synth chime
	SoundManager.play_synth_beep(523.25, 0.12, -10.0, "sine") # C5
	await get_tree().create_timer(0.08).timeout
	SoundManager.play_synth_beep(659.25, 0.12, -10.0, "sine") # E5
	await get_tree().create_timer(0.08).timeout
	SoundManager.play_synth_beep(783.99, 0.25, -8.0, "sine") # G5

	# Keep toast container strictly below TopBar so it never overlaps it
	if toast_container and hud and hud.top_bar:
		toast_container.offset_top = max(92.0, hud.top_bar.size.y + 12.0)

	var toast = PanelContainer.new()
	toast.name = "AchievementToast_" + id
	toast.theme_type_variation = &"ToastPanel"
	toast.custom_minimum_size = Vector2(360, 62)
	toast.mouse_filter = Control.MOUSE_FILTER_IGNORE
	toast.modulate.a = 0.0
	toast_container.add_child(toast)

	var hbox = HBoxContainer.new()
	hbox.add_theme_constant_override("separation", 12)
	hbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	toast.add_child(hbox)

	var icon = Label.new()
	icon.text = "🏆"
	icon.add_theme_font_size_override("font_size", 24)
	icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	hbox.add_child(icon)

	var vbox = VBoxContainer.new()
	vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vbox.add_theme_constant_override("separation", 2)
	hbox.add_child(vbox)

	var header = Label.new()
	header.text = "ACHIEVEMENT UNLOCKED!"
	header.add_theme_font_size_override("font_size", UITheme.FONT_TINY)
	header.add_theme_color_override("font_color", UITheme.COLOR_TEXT_GOLD)
	vbox.add_child(header)

	var title = Label.new()
	title.text = info["title"]
	title.add_theme_font_size_override("font_size", UITheme.FONT_SUBHEADING)
	vbox.add_child(title)

	var desc = Label.new()
	desc.text = info["description"]
	desc.theme_type_variation = &"MutedLabel"
	desc.add_theme_font_size_override("font_size", UITheme.FONT_SMALL)
	vbox.add_child(desc)

	var tween = create_tween()
	tween.tween_property(toast, "modulate:a", 1.0, 0.35)
	tween.tween_interval(6.0)
	tween.tween_property(toast, "modulate:a", 0.0, 0.45)
	tween.tween_callback(toast.queue_free)
