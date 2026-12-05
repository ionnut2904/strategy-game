extends Control

# Handles the HUD UI logic (Leaderboard, Speed Controls, Text updates)

# UI Elements
@onready var country_info_label: Label = $TopBar/MarginContainer/VBoxContainer/CountryInfo
@onready var faction_info_label: Label = $TopBar/MarginContainer/VBoxContainer/FactionInfo
@onready var game_status_label: Label = $BottomBar/MarginContainer/HBoxContainer/GameStatus
@onready var action_button: Button = $BottomBar/MarginContainer/HBoxContainer/ActionButton
@onready var fps_label: Label = $FPSLabel

# Speed control UI
var game_speed := 1.0
var speed_buttons := {} # speed_val -> Button
var top_speed_buttons := {} # speed_val -> Button (top-right corner)

# Minimap toggle state
var minimap_visible := false
var minimap_tween: Tween = null
var minimap_toggle_btn: Button = null

# Leaderboard UI
var leaderboard_panel: PanelContainer
var leaderboard_vbox: VBoxContainer

# Country Info Panel (flavor)
var country_panel: PanelContainer
var cp_name_lbl: Label
var cp_owner_lbl: Label
var cp_troops_lbl: Label
var cp_maint_lbl: Label
var cp_state_maint_lbl: Label
var cp_pop_lbl: Label
var cp_gdp_lbl: Label

# Target Info Panel
var target_panel: PanelContainer
var tp_name_lbl: Label
var tp_owner_lbl: Label
var tp_troops_lbl: Label
var tp_gdp_lbl: Label

# Upgrade controls
var cp_upgrade_vbox: VBoxContainer
var cp_fortify_btn: Button
var cp_industrialize_btn: Button
var cp_mobilize_btn: Button
var current_selected_code: String = ""

# Minimap UI
var minimap_panel: PanelContainer
var minimap_rect: TextureRect
var minimap_indicator: Control = null
var bottom_hud: Control

# Buildings Panel UI
var buildings_panel: PanelContainer
var buildings_vbox: VBoxContainer
var buildings_region_lbl: Label
var buildings_visible := false
var buildings_tween: Tween = null

signal speed_changed(new_speed: float)

func _ready() -> void:
	_setup_speed_control_ui()
	_setup_leaderboard_ui()
	_setup_blitzkrieg_toggle_ui()
	_setup_subnational_toggle_ui()
	_setup_country_panel_ui()
	_setup_target_panel_ui()
	_setup_minimap_ui()
	_setup_top_right_controls()
	_setup_buildings_panel_ui()
	
	# Initialize the new BottomHUD capsule component
	bottom_hud = load("res://ui/bottom_hud.gd").new()
	add_child(bottom_hud)
	
	# Hide old BottomBar layout
	var old_bottom_bar = get_node_or_null("BottomBar")
	if old_bottom_bar:
		old_bottom_bar.hide()
		
	# Connect signals from BottomHUD
	bottom_hud.speed_requested.connect(func(speed_val):
		_set_game_speed(speed_val)
	)
	bottom_hud.action_requested.connect(func(action_name):
		match action_name:
			"toggle_buildings": toggle_buildings_menu()
			"fortify": _on_fortify_pressed()
			"industrialize": _on_industrialize_pressed()
			"mobilize": _on_mobilize_pressed()
			"radar": _on_radar_pressed()
			"supply_depot": _on_supply_depot_pressed()
	)

func set_fps(fps: int) -> void:
	fps_label.text = "FPS: %d" % fps

func set_status_text(text: String) -> void:
	game_status_label.text = text
	if bottom_hud:
		bottom_hud._update_status_and_action_button(GameState.current_phase)

func show_action_button(text_val: String) -> void:
	action_button.text = text_val
	action_button.show()
	if bottom_hud:
		bottom_hud._update_status_and_action_button(GameState.current_phase)

func hide_action_button() -> void:
	action_button.hide()
	if bottom_hud:
		bottom_hud._update_status_and_action_button(GameState.current_phase)

func is_action_button_visible() -> bool:
	return action_button.visible

func get_action_button_text() -> String:
	return action_button.text

func set_speed_controls_visible(visible_state: bool) -> void:
	var speed_container = $BottomBar/MarginContainer/HBoxContainer/SpeedControls
	if speed_container:
		speed_container.visible = visible_state
	var blitz_btn = $BottomBar/MarginContainer/HBoxContainer.get_node_or_null("BlitzkriegToggle")
	if blitz_btn:
		blitz_btn.visible = visible_state
	var sub_btn = $BottomBar/MarginContainer/HBoxContainer.get_node_or_null("SubnationalToggle")
	if sub_btn:
		sub_btn.visible = visible_state
	# Show/hide the top-right speed + minimap control group
	var top_controls = get_node_or_null("TopBar/MarginContainer/VBoxContainer/TopRightControls")
	if top_controls:
		top_controls.visible = visible_state
	if bottom_hud:
		bottom_hud.set_speed_controls_visible(visible_state)

func _setup_speed_control_ui() -> void:
	# Speed buttons are now in the top-right corner (_setup_top_right_controls).
	# The old BottomBar speed container is kept for compatibility but remains hidden.
	var bottom_hbox = $BottomBar/MarginContainer/HBoxContainer
	
	var speed_container = HBoxContainer.new()
	speed_container.name = "SpeedControls"
	speed_container.add_theme_constant_override("separation", 4)
	
	var speeds = [
		{"label": "⏸", "value": 0.0},
		{"label": "1×", "value": 1.0},
		{"label": "2×", "value": 2.0},
		{"label": "4×", "value": 4.0}
	]
	
	for speed in speeds:
		var btn = Button.new()
		btn.text = speed["label"]
		btn.custom_minimum_size = Vector2(36, 30)
		btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		btn.add_theme_font_size_override("font_size", 13)
		btn.tooltip_text = "Set game speed to " + speed["label"]
		btn.pressed.connect(func(): _set_game_speed(speed["value"]))
		speed_container.add_child(btn)
		speed_buttons[speed["value"]] = btn
		
	bottom_hbox.add_child(speed_container)
	_update_speed_button_styles()
	set_speed_controls_visible(false)

func _setup_top_right_controls() -> void:
	# Adds speed buttons + minimap toggle beside HUDSettingsButton in the TopBar.
	var top_hbox = get_node_or_null("TopBar/MarginContainer/VBoxContainer")
	if not top_hbox:
		return
	
	# Wrapper: put it before the Settings button
	var ctrl_hbox = HBoxContainer.new()
	ctrl_hbox.name = "TopRightControls"
	ctrl_hbox.add_theme_constant_override("separation", 4)
	ctrl_hbox.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	top_hbox.add_child(ctrl_hbox)
	# Move before the settings button (last child)
	top_hbox.move_child(ctrl_hbox, top_hbox.get_child_count() - 2)
	
	# Speed buttons
	var speed_defs = [
		{"label": "⏸", "value": 0.0, "tip": "Pause"},
		{"label": "1×", "value": 1.0, "tip": "Normal speed"},
		{"label": "2×", "value": 2.0, "tip": "Fast speed"},
		{"label": "4×", "value": 4.0, "tip": "Max speed"}
	]
	for sp in speed_defs:
		var btn = Button.new()
		btn.text = sp["label"]
		btn.custom_minimum_size = Vector2(36, 32)
		btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		btn.add_theme_font_size_override("font_size", 13)
		btn.tooltip_text = sp["tip"]
		var spv = sp["value"]
		btn.pressed.connect(func(): _set_game_speed(spv))
		ctrl_hbox.add_child(btn)
		top_speed_buttons[sp["value"]] = btn
	
	# Separator
	var sep = VSeparator.new()
	sep.custom_minimum_size = Vector2(1, 20)
	sep.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	ctrl_hbox.add_child(sep)
	
	# Minimap toggle button
	minimap_toggle_btn = Button.new()
	minimap_toggle_btn.name = "MinimapToggleBtn"
	minimap_toggle_btn.text = "🗺️"
	minimap_toggle_btn.custom_minimum_size = Vector2(36, 32)
	minimap_toggle_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	minimap_toggle_btn.add_theme_font_size_override("font_size", 16)
	minimap_toggle_btn.tooltip_text = "Toggle Tactical Minimap"
	minimap_toggle_btn.pressed.connect(toggle_minimap)
	ctrl_hbox.add_child(minimap_toggle_btn)
	
	# Initially hide controls (shown when game starts)
	ctrl_hbox.visible = false
	_update_top_speed_button_styles()

func _setup_blitzkrieg_toggle_ui() -> void:
	var bottom_hbox = $BottomBar/MarginContainer/HBoxContainer
	
	var blitz_btn = CheckButton.new()
	blitz_btn.name = "BlitzkriegToggle"
	blitz_btn.text = "⚡ Blitz Attack"
	blitz_btn.tooltip_text = "If enabled, coordinated attacks strike immediately (Option 3). Otherwise they stage at the border first (Option 2)."
	blitz_btn.button_pressed = GameState.blitzkrieg_mode
	blitz_btn.toggled.connect(func(pressed):
		GameState.blitzkrieg_mode = pressed
		SoundManager.play_click_sound()
	)
	
	# Add custom theme overrides to make it look premium
	blitz_btn.add_theme_font_size_override("font_size", 13)
	blitz_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	blitz_btn.visible = false # starts hidden in main menu
	
	bottom_hbox.add_child(blitz_btn)

func _setup_subnational_toggle_ui() -> void:
	var bottom_hbox = $BottomBar/MarginContainer/HBoxContainer
	
	var sub_btn = CheckButton.new()
	sub_btn.name = "SubnationalToggle"
	sub_btn.text = "🌐 Region Borders"
	sub_btn.tooltip_text = "Toggle visibility of subnational administrative boundaries on the globe."
	
	var main_node = get_node_or_null("/root/Main")
	if main_node and main_node.map_2d:
		sub_btn.button_pressed = main_node.map_2d.show_subdivisions
		
	sub_btn.toggled.connect(func(pressed):
		SoundManager.play_click_sound()
		var m_node = get_node_or_null("/root/Main")
		if m_node and m_node.map_2d:
			m_node.map_2d.show_subdivisions = pressed
	)
	
	sub_btn.add_theme_font_size_override("font_size", 13)
	sub_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	sub_btn.visible = false # starts hidden in main menu
	
	bottom_hbox.add_child(sub_btn)

func _set_game_speed(speed_val: float) -> void:
	game_speed = speed_val
	SoundManager.play_click_sound()
	_update_speed_button_styles()
	
	if game_speed == 0.0:
		game_status_label.text = "Game Paused."
	else:
		game_status_label.text = "Game running at " + str(game_speed) + "x speed."
	
	speed_changed.emit(game_speed)

func force_set_game_speed(speed_val: float) -> void:
	game_speed = speed_val
	_update_speed_button_styles()
	if game_speed == 0.0:
		game_status_label.text = "Game Paused."
	else:
		game_status_label.text = "Game running at " + str(game_speed) + "x speed."

func _update_speed_button_styles() -> void:
	for speed_val in speed_buttons.keys():
		var btn = speed_buttons[speed_val]
		if speed_val == game_speed:
			btn.add_theme_color_override("font_color", Color(1.0, 0.85, 0.1))
			var active_style = StyleBoxFlat.new()
			active_style.bg_color = Color(0.1, 0.25, 0.5, 0.9)
			active_style.border_width_bottom = 2
			active_style.border_color = Color(1.0, 0.85, 0.1)
			btn.add_theme_stylebox_override("normal", active_style)
		else:
			btn.remove_theme_color_override("font_color")
			btn.remove_theme_stylebox_override("normal")
	_update_top_speed_button_styles()
	if bottom_hud:
		bottom_hud.update_hud(current_selected_code, game_speed, GameState.current_phase)

func _update_top_speed_button_styles() -> void:
	for speed_val in top_speed_buttons.keys():
		var btn = top_speed_buttons[speed_val]
		if speed_val == game_speed:
			btn.add_theme_color_override("font_color", Color(1.0, 0.85, 0.1))
			var active_style = StyleBoxFlat.new()
			active_style.bg_color = Color(0.1, 0.25, 0.5, 0.9)
			active_style.border_width_bottom = 2
			active_style.border_color = Color(1.0, 0.85, 0.1)
			btn.add_theme_stylebox_override("normal", active_style)
		else:
			btn.remove_theme_color_override("font_color")
			btn.remove_theme_stylebox_override("normal")

func _setup_leaderboard_ui() -> void:
	leaderboard_panel = PanelContainer.new()
	leaderboard_panel.name = "LeaderboardPanel"
	
	var style = StyleBoxFlat.new()
	style.bg_color = Color(0.08, 0.12, 0.2, 0.85) # Sleek glassmorphic dark background
	style.border_width_bottom = 2
	style.border_width_top = 2
	style.border_width_left = 2
	style.border_width_right = 2
	style.border_color = Color(0.1, 0.4, 0.9, 0.4)
	style.corner_radius_top_left = 8
	style.corner_radius_top_right = 8
	style.corner_radius_bottom_left = 8
	style.corner_radius_bottom_right = 8
	style.content_margin_left = 12
	style.content_margin_right = 12
	style.content_margin_top = 10
	style.content_margin_bottom = 10
	
	leaderboard_panel.add_theme_stylebox_override("panel", style)
	
	add_child(leaderboard_panel)
	# Layout settings (anchor top-right, grow left, offset under TopBar)
	leaderboard_panel.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT, Control.PRESET_MODE_MINSIZE, 0)
	leaderboard_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	leaderboard_panel.grow_vertical = Control.GROW_DIRECTION_END
	
	leaderboard_panel.offset_left = -220
	leaderboard_panel.offset_right = -15
	leaderboard_panel.offset_top = 95
	
	leaderboard_vbox = VBoxContainer.new()
	leaderboard_vbox.add_theme_constant_override("separation", 6)
	leaderboard_panel.add_child(leaderboard_vbox)
	
	# Title
	var title = Label.new()
	title.text = "FACTION LEADERBOARD"
	title.add_theme_font_size_override("font_size", 12)
	title.add_theme_color_override("font_color", Color(0.6, 0.7, 0.8))
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	leaderboard_vbox.add_child(title)
	
	# Add a divider
	var hs = HSeparator.new()
	leaderboard_vbox.add_child(hs)
	
	update_leaderboard()

func update_leaderboard() -> void:
	if not leaderboard_vbox:
		return
		
	# Clear old children except title and separator
	while leaderboard_vbox.get_child_count() > 2:
		var child = leaderboard_vbox.get_child(2)
		leaderboard_vbox.remove_child(child)
		child.queue_free()
		
	# Calculate stats for all factions
	var stats = {}
	for f_key in GameState.FACTIONS.keys():
		stats[f_key] = {
			"troops": 0,
			"countries": 0,
			"color": GameState.FACTIONS[f_key]["color"],
			"name": GameState.FACTIONS[f_key]["name"]
		}
		
	for code in GameState.countries.keys():
		var c = GameState.countries[code]
		var country_owner = c["owner"]
		if stats.has(country_owner):
			stats[country_owner]["troops"] += c["army_strength"]
			stats[country_owner]["countries"] += 1
			
	# Sort factions by troop count desc, neutral always last
	var sorted_factions = stats.keys()
	sorted_factions.sort_custom(func(a, b):
		if a == "neutral": return false
		if b == "neutral": return true
		return stats[a]["troops"] > stats[b]["troops"]
	)
	
	for f_key in sorted_factions:
		var f_data = stats[f_key]
		if f_key == "neutral" and f_data["countries"] == 0:
			continue
			
		var hbox = HBoxContainer.new()
		hbox.add_theme_constant_override("separation", 15)
		
		# Name Label
		var name_lbl = Label.new()
		name_lbl.text = f_data["name"]
		name_lbl.add_theme_font_size_override("font_size", 13)
		name_lbl.add_theme_color_override("font_color", f_data["color"])
		hbox.add_child(name_lbl)
		
		# Spacer to push stats to the right
		var spacer = Control.new()
		spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		hbox.add_child(spacer)
		
		# Stats Label
		var stats_lbl = Label.new()
		stats_lbl.text = "%d reg | %d tr" % [int(f_data["countries"]), int(f_data["troops"])]
		stats_lbl.add_theme_font_size_override("font_size", 13)
		stats_lbl.add_theme_color_override("font_color", Color(0.9, 0.9, 0.9))
		hbox.add_child(stats_lbl)
		
		leaderboard_vbox.add_child(hbox)

func update_hud(last_hovered_country: String, selected_countries: Array[String], current_phase: String, hovered_subnational: String = "", pending_target: String = "") -> void:
	update_resources_hud()
	
	# Determine target_code for main panel:
	# Locked to selected country if selected, else falls back to hovered country
	var target_code = ""
	if not selected_countries.is_empty():
		target_code = selected_countries[0]
	elif last_hovered_country != "":
		target_code = last_hovered_country
		
	# 1. Update main Country Profile Panel (Selected/Hovered)
	if selected_countries.size() > 1:
		# Combined Forces View
		var total_troops = 0
		var total_pop = 0.0
		var player_money = GameState.faction_stockpiles[MultiplayerManager.local_faction]["money"]
		
		for code in selected_countries:
			if GameState.countries.has(code):
				var c = GameState.countries[code]
				total_troops += int(c["army_strength"])
				total_pop += c.get("population", 0.0)
				
		country_info_label.text = "Combined Forces (%d Regions)" % selected_countries.size()
		faction_info_label.text = "Total Troops: %d | Faction Money: $%d" % [total_troops, int(player_money)]
		
		if country_panel:
			cp_name_lbl.text = "Combined Forces (%d regions)" % selected_countries.size()
			cp_owner_lbl.text = "Owner: " + GameState.FACTIONS[MultiplayerManager.local_faction]["name"]
			cp_owner_lbl.add_theme_color_override("font_color", GameState.FACTIONS[MultiplayerManager.local_faction]["color"])
			cp_troops_lbl.text = "Forces: %d reg" % total_troops
			var maintenance_rate = 0.05
			var state_maint_rate = 0.20
			if GameRules:
				maintenance_rate = GameRules.TROOP_MAINTENANCE_COST / GameRules.GROWTH_INTERVAL
				if "STATE_MAINTENANCE_COST" in GameRules:
					state_maint_rate = GameRules.STATE_MAINTENANCE_COST / GameRules.GROWTH_INTERVAL
			var total_maint = total_troops * maintenance_rate
			var total_state_maint = selected_countries.size() * state_maint_rate
			cp_maint_lbl.text = "Troop Maint: -$%.2f/s" % total_maint
			cp_state_maint_lbl.text = "State Maint: -$%.2f/s" % total_state_maint
			cp_pop_lbl.text = "Population: " + _format_population(total_pop)
			cp_gdp_lbl.text = "GDP: $%d" % int(player_money)
			
			if cp_upgrade_vbox:
				cp_upgrade_vbox.hide()
				
			country_panel.show()
	elif target_code != "" and GameState.countries.has(target_code):
		var c = GameState.countries[target_code]
		var f = GameState.FACTIONS[c["owner"]]
		var local_f = MultiplayerManager.local_faction
		var is_target_visible = GameRules.is_country_visible(target_code, local_f)
		
		var displayName = c["name"]
		if hovered_subnational != "" and GameState.subnational_regions.has(hovered_subnational):
			displayName = GameState.subnational_regions[hovered_subnational]["name"]
			
		country_info_label.text = displayName + " (" + target_code + ")"
		
		var cooldown_text = ""
		if GameRules.is_on_cooldown(target_code):
			cooldown_text = " (Cooldown: %.1fs)" % GameRules.get_cooldown_time(target_code)
			
		var mult = GameRules.get_defense_multiplier(target_code)
		var defense_text = ""
		if mult > 1.0:
			if mult >= GameRules.ENTRENCHED_DEFENSE_MULTIPLIER:
				defense_text = " | 🛡️ Defense: %.1fx (Entrenched)" % mult
			else:
				defense_text = " | Defense: %.1fx" % mult
				
		if is_target_visible:
			faction_info_label.text = "Owner: " + f["name"] + " | Troops: " + str(c["army_strength"]) + defense_text + cooldown_text
		else:
			faction_info_label.text = "Owner: " + f["name"] + " | Troops: ??? (Fog of War)" + cooldown_text
		
		# Show border/adjacency hints
		if not selected_countries.is_empty() and target_code != "" and not selected_countries.has(target_code):
			var first_selected = selected_countries[0]
			if GameRules.are_neighbors(first_selected, target_code):
				if GameRules.is_on_cooldown(first_selected):
					game_status_label.text = "Source region " + GameState.countries[first_selected]["name"] + " is on cooldown!"
				else:
					game_status_label.text = "Click to launch attack/reinforce from selected regions!"
					
		# Update cosmetic panel
		if country_panel:
			cp_name_lbl.text = "Region: " + displayName + " (" + target_code + ")"
			cp_owner_lbl.text = "Owner: " + f["name"]
			cp_owner_lbl.add_theme_color_override("font_color", f["color"])
			
			if is_target_visible:
				cp_troops_lbl.text = "Forces: %d reg" % int(c["army_strength"])
			else:
				cp_troops_lbl.text = "Forces: ??? (Fog of War)"
				
			var owner_key = c["owner"]
			var country_maint = 0.0
			var country_state_maint = 0.0
			if owner_key != "neutral" and is_target_visible:
				var maintenance_rate = 0.05
				var state_maint_rate = 0.20
				if GameRules:
					maintenance_rate = GameRules.TROOP_MAINTENANCE_COST / GameRules.GROWTH_INTERVAL
					if "STATE_MAINTENANCE_COST" in GameRules:
						state_maint_rate = GameRules.STATE_MAINTENANCE_COST / GameRules.GROWTH_INTERVAL
				country_maint = int(c["army_strength"]) * maintenance_rate
				country_state_maint = state_maint_rate
			if country_maint > 0.0:
				cp_maint_lbl.text = "Troop Maint: -$%.2f/s" % country_maint
			else:
				cp_maint_lbl.text = "Troop Maint: $0.00/s"
			if country_state_maint > 0.0:
				cp_state_maint_lbl.text = "State Maint: -$%.2f/s" % country_state_maint
			else:
				cp_state_maint_lbl.text = "State Maint: $0.00/s"
			
			var pop_val = c.get("population", 0.0)
			var owner_key_val = c["owner"]
			var faction_money = GameState.faction_stockpiles[owner_key_val]["money"]
			cp_pop_lbl.text = "Population: " + _format_population(pop_val)
			if is_target_visible:
				cp_gdp_lbl.text = "GDP: $%d" % int(faction_money)
			else:
				cp_gdp_lbl.text = "GDP: ??? (Intel Needed)"
			
			# Configure upgrade panel actions
			if cp_upgrade_vbox:
				if c["owner"] == MultiplayerManager.local_faction:
					cp_upgrade_vbox.show()
					current_selected_code = target_code
					
					# Dynamic button text reflecting active levels
					var fort_lvl = c.get("fortification_level", 0.0)
					cp_fortify_btn.text = "🛡️ Fortify Lvl %d ($150, 50 Fe)" % int(fort_lvl)
					if fort_lvl >= 4.0:
						cp_fortify_btn.text = "🛡️ Fortify (Max Level)"
						
					var ind_lvl = c.get("industrial_level", 0.0)
					cp_industrialize_btn.text = "🏭 Industrialize Lvl %d ($200, 50 C, 50 Fe)" % int(ind_lvl)
					
					# Update active disable status based on player stockpiles
					var stock = GameState.faction_stockpiles[MultiplayerManager.local_faction]
					var mob_cost = GameRules.get_mobilize_cost(MultiplayerManager.local_faction)
					cp_mobilize_btn.text = "⚔️ Mobilize ($%d)" % mob_cost
					cp_mobilize_btn.tooltip_text = "Call up reserve units. Costs $%d Money. Instantly adds +10 troops." % mob_cost
					
					cp_fortify_btn.disabled = (fort_lvl >= 4.0 or stock["money"] < 150.0 or stock["iron"] < 50.0)
					cp_industrialize_btn.disabled = (stock["money"] < 200.0 or stock["coal"] < 50.0 or stock["iron"] < 50.0)
					cp_mobilize_btn.disabled = (stock["money"] < mob_cost)
				else:
					cp_upgrade_vbox.hide()
					current_selected_code = ""
					
			country_panel.show()
	else:
		if current_phase == "starting_selection":
			country_info_label.text = "Select Starting Region"
			faction_info_label.text = "Click any neutral region to begin"
		else:
			country_info_label.text = "Select a region"
			faction_info_label.text = ""
			
		current_selected_code = ""
		if country_panel:
			country_panel.hide()

	# 2. Update secondary Target Info Panel
	if target_panel:
		if pending_target != "" and GameState.countries.has(pending_target) and not selected_countries.has(pending_target):
			var tc = GameState.countries[pending_target]
			var tf = GameState.FACTIONS[tc["owner"]]
			var local_f = MultiplayerManager.local_faction
			var is_pending_visible = GameRules.is_country_visible(pending_target, local_f)
			
			tp_name_lbl.text = "Region: " + tc["name"] + " (" + pending_target + ")"
			tp_owner_lbl.text = "Owner: " + tf["name"]
			tp_owner_lbl.add_theme_color_override("font_color", tf["color"])
			
			if is_pending_visible:
				var tfaction_money = GameState.faction_stockpiles[tc["owner"]]["money"]
				tp_troops_lbl.text = "Forces: %d reg" % int(tc["army_strength"])
				tp_gdp_lbl.text = "GDP: $%d" % int(tfaction_money)
			else:
				tp_troops_lbl.text = "Forces: ??? (Fog of War)"
				tp_gdp_lbl.text = "GDP: ??? (Intel Needed)"
			
			target_panel.show()
		else:
			target_panel.hide()
			
	if bottom_hud:
		var selected_code = ""
		if not selected_countries.is_empty():
			selected_code = selected_countries[0]
		bottom_hud.update_hud(selected_code, game_speed, current_phase)
		
	if buildings_visible:
		update_buildings_menu()

func _setup_country_panel_ui() -> void:
	country_panel = PanelContainer.new()
	country_panel.name = "CountryInfoPanel"
	
	var style = StyleBoxFlat.new()
	style.bg_color = Color(0.08, 0.12, 0.2, 0.85) # Sleek glassmorphic dark background
	style.border_width_bottom = 2
	style.border_width_top = 2
	style.border_width_left = 2
	style.border_width_right = 2
	style.border_color = Color(0.1, 0.4, 0.9, 0.4)
	style.corner_radius_top_left = 8
	style.corner_radius_top_right = 8
	style.corner_radius_bottom_left = 8
	style.corner_radius_bottom_right = 8
	style.content_margin_left = 12
	style.content_margin_right = 12
	style.content_margin_top = 10
	style.content_margin_bottom = 10
	
	country_panel.add_theme_stylebox_override("panel", style)
	
	add_child(country_panel)
	
	country_panel.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT, Control.PRESET_MODE_MINSIZE, 0)
	country_panel.grow_horizontal = Control.GROW_DIRECTION_END
	country_panel.grow_vertical = Control.GROW_DIRECTION_END
	
	country_panel.offset_left = 15
	country_panel.offset_right = 235
	country_panel.offset_top = 95
	
	var country_panel_vbox = VBoxContainer.new()
	country_panel_vbox.add_theme_constant_override("separation", 6)
	country_panel.add_child(country_panel_vbox)
	
	# Title
	var title = Label.new()
	title.text = "REGIONAL PROFILE"
	title.add_theme_font_size_override("font_size", 12)
	title.add_theme_color_override("font_color", Color(0.6, 0.7, 0.8))
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	country_panel_vbox.add_child(title)
	
	# Divider
	var hs = HSeparator.new()
	country_panel_vbox.add_child(hs)
	
	# Name Label
	cp_name_lbl = Label.new()
	cp_name_lbl.text = "Region: ---"
	cp_name_lbl.add_theme_font_size_override("font_size", 13)
	cp_name_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	country_panel_vbox.add_child(cp_name_lbl)
	
	# Owner Label
	cp_owner_lbl = Label.new()
	cp_owner_lbl.text = "Owner: ---"
	cp_owner_lbl.add_theme_font_size_override("font_size", 13)
	country_panel_vbox.add_child(cp_owner_lbl)
	
	# Troops Label
	cp_troops_lbl = Label.new()
	cp_troops_lbl.text = "Forces: ---"
	cp_troops_lbl.add_theme_font_size_override("font_size", 13)
	country_panel_vbox.add_child(cp_troops_lbl)
	
	# Maintenance Label
	cp_maint_lbl = Label.new()
	cp_maint_lbl.text = "Maintenance: ---"
	cp_maint_lbl.add_theme_font_size_override("font_size", 13)
	country_panel_vbox.add_child(cp_maint_lbl)
	
	# State Maintenance Label
	cp_state_maint_lbl = Label.new()
	cp_state_maint_lbl.text = "State Maint: ---"
	cp_state_maint_lbl.add_theme_font_size_override("font_size", 13)
	country_panel_vbox.add_child(cp_state_maint_lbl)
	
	# Population Label
	cp_pop_lbl = Label.new()
	cp_pop_lbl.text = "Population: ---"
	cp_pop_lbl.add_theme_font_size_override("font_size", 13)
	country_panel_vbox.add_child(cp_pop_lbl)
	
	# GDP Label
	cp_gdp_lbl = Label.new()
	cp_gdp_lbl.text = "GDP: ---"
	cp_gdp_lbl.add_theme_font_size_override("font_size", 13)
	country_panel_vbox.add_child(cp_gdp_lbl)
	
	# Dynamic Upgrade Actions Section
	cp_upgrade_vbox = VBoxContainer.new()
	cp_upgrade_vbox.name = "UpgradeActions"
	cp_upgrade_vbox.add_theme_constant_override("separation", 5)
	country_panel_vbox.add_child(cp_upgrade_vbox)
	
	var sp = Control.new()
	sp.custom_minimum_size = Vector2(0, 5)
	cp_upgrade_vbox.add_child(sp)
	
	var act_title = Label.new()
	act_title.text = "REGIONAL ACTIONS"
	act_title.add_theme_font_size_override("font_size", 11)
	act_title.add_theme_color_override("font_color", Color(0.6, 0.7, 0.8))
	act_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	cp_upgrade_vbox.add_child(act_title)
	
	var hs_up = HSeparator.new()
	cp_upgrade_vbox.add_child(hs_up)
	
	cp_fortify_btn = Button.new()
	cp_fortify_btn.text = "🛡️ Fortify ($150, 50 Fe)"
	cp_fortify_btn.tooltip_text = "Build fortifications. Costs $150 Money and 50 Iron. Increases defense multiplier by +0.5."
	cp_fortify_btn.add_theme_font_size_override("font_size", 12)
	cp_fortify_btn.pressed.connect(_on_fortify_pressed)
	cp_upgrade_vbox.add_child(cp_fortify_btn)
	
	cp_industrialize_btn = Button.new()
	cp_industrialize_btn.text = "🏭 Industrialize ($200, 50 C, 50 Fe)"
	cp_industrialize_btn.tooltip_text = "Develop regional industries. Costs $200 Money, 50 Coal, and 50 Iron. Boosts resource production rates by +50%."
	cp_industrialize_btn.add_theme_font_size_override("font_size", 12)
	cp_industrialize_btn.pressed.connect(_on_industrialize_pressed)
	cp_upgrade_vbox.add_child(cp_industrialize_btn)
	
	cp_mobilize_btn = Button.new()
	cp_mobilize_btn.text = "⚔️ Mobilize ($50)"
	cp_mobilize_btn.tooltip_text = "Call up reserve units. Costs dynamic Money. Instantly adds +10 troops."
	cp_mobilize_btn.add_theme_font_size_override("font_size", 12)
	cp_mobilize_btn.pressed.connect(_on_mobilize_pressed)
	cp_upgrade_vbox.add_child(cp_mobilize_btn)
	
	country_panel.hide()

func _setup_target_panel_ui() -> void:
	target_panel = PanelContainer.new()
	target_panel.name = "TargetInfoPanel"
	
	var style = StyleBoxFlat.new()
	style.bg_color = Color(0.14, 0.07, 0.07, 0.85) # Reddish-dark glass background
	style.border_width_left = 2
	style.border_width_top = 2
	style.border_width_right = 2
	style.border_width_bottom = 2
	style.border_color = Color(0.9, 0.3, 0.3, 0.6) # Sleek red border
	style.corner_radius_top_left = 6
	style.corner_radius_top_right = 6
	style.corner_radius_bottom_left = 6
	style.corner_radius_bottom_right = 6
	target_panel.add_theme_stylebox_override("panel", style)
	add_child(target_panel)
	
	target_panel.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT, Control.PRESET_MODE_MINSIZE, 0)
	target_panel.grow_horizontal = Control.GROW_DIRECTION_END
	target_panel.grow_vertical = Control.GROW_DIRECTION_END
	
	target_panel.offset_left = 15
	target_panel.offset_right = 235
	target_panel.offset_top = 450 # 95 (main panel) + 325 (main height) + 30 (gap)
	
	var target_panel_vbox = VBoxContainer.new()
	target_panel_vbox.add_theme_constant_override("separation", 5)
	target_panel.add_child(target_panel_vbox)
	
	var title = Label.new()
	title.text = "🎯 TARGET REGION"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_override("font", get_theme_font("font"))
	title.add_theme_font_size_override("font_size", 12)
	title.add_theme_color_override("font_color", Color(1.0, 0.4, 0.4))
	target_panel_vbox.add_child(title)
	
	var hs = HSeparator.new()
	target_panel_vbox.add_child(hs)
	
	tp_name_lbl = Label.new()
	tp_name_lbl.text = "Region: ---"
	tp_name_lbl.add_theme_font_size_override("font_size", 13)
	target_panel_vbox.add_child(tp_name_lbl)
	
	tp_owner_lbl = Label.new()
	tp_owner_lbl.text = "Owner: ---"
	tp_owner_lbl.add_theme_font_size_override("font_size", 13)
	target_panel_vbox.add_child(tp_owner_lbl)
	
	tp_troops_lbl = Label.new()
	tp_troops_lbl.text = "Forces: ---"
	tp_troops_lbl.add_theme_font_size_override("font_size", 13)
	target_panel_vbox.add_child(tp_troops_lbl)
	
	tp_gdp_lbl = Label.new()
	tp_gdp_lbl.text = "GDP: ---"
	tp_gdp_lbl.add_theme_font_size_override("font_size", 13)
	target_panel_vbox.add_child(tp_gdp_lbl)
	
	target_panel.hide()

func _format_population(val: float) -> String:
	if val >= 1_000_000_000.0:
		return "%.2f B" % (val / 1_000_000_000.0)
	elif val >= 1_000_000.0:
		return "%.2f M" % (val / 1_000_000.0)
	elif val >= 1_000.0:
		return "%.1f K" % (val / 1_000.0)
	else:
		return "%d" % int(val)

func _format_gdp(val: float) -> String:
	if val >= 1_000_000_000_000.0:
		return "$%.2f T" % (val / 1_000_000_000_000.0)
	elif val >= 1_000_000_000.0:
		return "$%.2f B" % (val / 1_000_000_000.0)
	elif val >= 1_000_000.0:
		return "$%.2f M" % (val / 1_000_000.0)
	else:
		return "$%d" % int(val)

func _setup_minimap_ui() -> void:
	minimap_panel = PanelContainer.new()
	minimap_panel.name = "MinimapPanel"
	
	var style = StyleBoxFlat.new()
	style.bg_color = Color(0.08, 0.12, 0.2, 0.85) # Sleek glassmorphic background
	style.border_width_bottom = 2
	style.border_width_top = 2
	style.border_width_left = 2
	style.border_width_right = 2
	style.border_color = Color(0.1, 0.4, 0.9, 0.4)
	style.corner_radius_top_left = 8
	style.corner_radius_top_right = 8
	style.corner_radius_bottom_left = 8
	style.corner_radius_bottom_right = 8
	style.content_margin_left = 8
	style.content_margin_right = 8
	style.content_margin_top = 6
	style.content_margin_bottom = 8
	
	minimap_panel.add_theme_stylebox_override("panel", style)
	add_child(minimap_panel)
	
	# Anchor to bottom-right; start fully off-screen below the bottom bar
	minimap_panel.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT, Control.PRESET_MODE_MINSIZE, 0)
	minimap_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	minimap_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	
	# Collapsed (hidden) position — panel sits just below the visible area
	minimap_panel.offset_left = -266
	minimap_panel.offset_right = -10
	minimap_panel.offset_top = 0    # off-screen below
	minimap_panel.offset_bottom = 160 # panel height
	minimap_panel.hide()
	
	var vbox = VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 4)
	minimap_panel.add_child(vbox)
	
	var title = Label.new()
	title.text = "TACTICAL MONITOR"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 10)
	title.add_theme_color_override("font_color", Color(0.6, 0.7, 0.8))
	vbox.add_child(title)
	
	minimap_rect = TextureRect.new()
	minimap_rect.custom_minimum_size = Vector2(240, 120)
	minimap_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	minimap_rect.stretch_mode = TextureRect.STRETCH_SCALE
	minimap_rect.mouse_filter = Control.MOUSE_FILTER_STOP
	minimap_rect.gui_input.connect(_on_minimap_gui_input)
	
	var main_node = get_parent().get_parent()
	var viewport = main_node.get_node_or_null("MapViewport")
	if viewport:
		minimap_rect.texture = viewport.get_texture()
		
	vbox.add_child(minimap_rect)
	
	# Add the camera target/focus indicator
	minimap_indicator = MinimapIndicator.new()
	minimap_indicator.name = "MinimapIndicator"
	minimap_indicator.custom_minimum_size = Vector2(16, 16)
	minimap_indicator.size = Vector2(16, 16)
	minimap_indicator.mouse_filter = Control.MOUSE_FILTER_IGNORE
	minimap_rect.add_child(minimap_indicator)

func toggle_minimap() -> void:
	if not minimap_panel:
		return
	
	minimap_visible = not minimap_visible
	
	# Kill any running tween
	if minimap_tween and minimap_tween.is_valid():
		minimap_tween.kill()
	
	# Panel height (title ~16 + map 120 + margins ~14 = ~160)
	const PANEL_H = 160.0
	# Bottom bar occupies roughly 70 px; slide the map just above it
	const VISIBLE_BOTTOM = -70.0 - PANEL_H  # offset_top when visible
	const HIDDEN_BOTTOM  = 0.0              # offset_top when hidden (below screen)
	
	minimap_tween = create_tween()
	minimap_tween.set_trans(Tween.TRANS_CUBIC)
	minimap_tween.set_ease(Tween.EASE_OUT)
	
	if minimap_visible:
		# Slide in from below
		minimap_panel.offset_top = HIDDEN_BOTTOM
		minimap_panel.offset_bottom = HIDDEN_BOTTOM + PANEL_H
		minimap_panel.show()
		_update_minimap_indicator()
		minimap_tween.tween_property(minimap_panel, "offset_top", VISIBLE_BOTTOM, 0.35)
		minimap_tween.parallel().tween_property(minimap_panel, "offset_bottom", VISIBLE_BOTTOM + PANEL_H, 0.35)
	else:
		# Slide out downward
		minimap_tween.tween_property(minimap_panel, "offset_top", HIDDEN_BOTTOM, 0.3)
		minimap_tween.parallel().tween_property(minimap_panel, "offset_bottom", HIDDEN_BOTTOM + PANEL_H, 0.3)
		minimap_tween.tween_callback(minimap_panel.hide)
	
	# Update the map button highlight in the bottom HUD
	if bottom_hud and bottom_hud.has_method("_update_map_button_visual"):
		bottom_hud._update_map_button_visual()

func is_minimap_visible() -> bool:
	return minimap_visible

func _process(_delta: float) -> void:
	_update_minimap_indicator()

func _on_minimap_gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
			_handle_minimap_click(event.position)
	elif event is InputEventMouseMotion:
		if event.button_mask & MOUSE_BUTTON_MASK_LEFT:
			_handle_minimap_click(event.position)

func _handle_minimap_click(local_pos: Vector2) -> void:
	if not minimap_rect:
		return
	var rect_size = minimap_rect.size
	if rect_size.x <= 0.0 or rect_size.y <= 0.0:
		return
		
	var mx = clamp(local_pos.x, 0.0, rect_size.x)
	var my = clamp(local_pos.y, 0.0, rect_size.y)
	
	var u = mx / rect_size.x
	var v = my / rect_size.y
	
	var lon = u * 360.0 - 180.0
	var lat = 90.0 - v * 180.0
	
	var main_node = get_parent().get_parent()
	if main_node:
		var camera_ctrl = main_node.get_node_or_null("CameraGimbalY")
		if camera_ctrl:
			var target_ry = deg_to_rad(lon)
			var target_rx = -deg_to_rad(lat)
			
			camera_ctrl.target_rotation_y = wrapf(target_ry, -PI, PI)
			camera_ctrl.target_rotation_x = clamp(target_rx, -PI/2.5, PI/2.5)

func _update_minimap_indicator() -> void:
	if not minimap_visible or not minimap_rect or not minimap_indicator:
		return
		
	var main_node = get_parent().get_parent()
	if not main_node:
		return
		
	var camera_ctrl = main_node.get_node_or_null("CameraGimbalY")
	if not camera_ctrl:
		return
		
	var ry = wrapf(camera_ctrl.rotation.y, -PI, PI)
	var rx = camera_ctrl.camera_gimbal_x.rotation.x
	
	var lon = rad_to_deg(ry)
	var lat = rad_to_deg(-rx)
	
	var u = (lon + 180.0) / 360.0
	var v = (90.0 - lat) / 180.0
	
	u = clamp(u, 0.0, 1.0)
	v = clamp(v, 0.0, 1.0)
	
	var rect_size = minimap_rect.size
	var indicator_pos = Vector2(u * rect_size.x, v * rect_size.y)
	
	minimap_indicator.position = indicator_pos - minimap_indicator.size / 2.0

var resources_label: Label

func _setup_resources_ui() -> void:
	var top_vbox = $TopBar/MarginContainer/VBoxContainer
	resources_label = Label.new()
	resources_label.name = "ResourcesInfo"
	resources_label.add_theme_font_size_override("font_size", 13)
	resources_label.add_theme_color_override("font_color", Color(0.9, 0.9, 0.9))
	resources_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	top_vbox.add_child(resources_label)
	top_vbox.move_child(resources_label, 0)
	update_resources_hud()

func update_resources_hud() -> void:
	if not resources_label:
		return
	GameState.update_faction_incomes()
	var stock = GameState.faction_stockpiles[MultiplayerManager.local_faction]
	var inc = GameState.faction_incomes[MultiplayerManager.local_faction]
	
	resources_label.text = "💰 Treasury: $%d (+%.1f/s)  |  🪨 Iron: %.1f (+%.1f/s)  |  🪵 Coal: %.1f (+%.1f/s)  |  🛢️ Oil: %.1f (+%.1f/s)" % [
		int(stock["money"]), inc["money"],
		stock["iron"], inc["iron"],
		stock["coal"], inc["coal"],
		stock["oil"], inc["oil"]
	]

func _on_fortify_pressed() -> void:
	if current_selected_code == "" or not GameState.countries.has(current_selected_code):
		return
	var c = GameState.countries[current_selected_code]
	if c["owner"] != MultiplayerManager.local_faction:
		return
		
	if MultiplayerManager.is_multiplayer_active:
		MultiplayerManager.rpc_id(1, "server_request_economic_action", "fortify", current_selected_code)
		return
		
	var stock = GameState.faction_stockpiles[MultiplayerManager.local_faction]
	if stock["money"] < 150.0 or stock["iron"] < 50.0:
		return
		
	stock["money"] -= 150.0
	stock["iron"] -= 50.0
	
	var fort_lvl = c.get("fortification_level", 0.0)
	c["fortification_level"] = min(fort_lvl + 1.0, 4.0)
	
	SoundManager.play_capture_sound()
	var main = get_tree().current_scene
	if main and main.has_method("spawn_floating_text"):
		main.spawn_floating_text(current_selected_code, "🛡️ Fortified Lvl %d" % int(c["fortification_level"]), Color(0.4, 0.7, 1.0))
	update_hud("", [current_selected_code], GameState.current_phase)

func _on_industrialize_pressed() -> void:
	if current_selected_code == "" or not GameState.countries.has(current_selected_code):
		return
	var c = GameState.countries[current_selected_code]
	if c["owner"] != MultiplayerManager.local_faction:
		return
		
	if MultiplayerManager.is_multiplayer_active:
		MultiplayerManager.rpc_id(1, "server_request_economic_action", "industrialize", current_selected_code)
		return
		
	var stock = GameState.faction_stockpiles[MultiplayerManager.local_faction]
	if stock["money"] < 200.0 or stock["coal"] < 50.0 or stock["iron"] < 50.0:
		return
		
	stock["money"] -= 200.0
	stock["coal"] -= 50.0
	stock["iron"] -= 50.0
	
	var ind_lvl = c.get("industrial_level", 0.0)
	c["industrial_level"] = ind_lvl + 1.0
	
	GameState.update_faction_incomes()
	
	SoundManager.play_capture_sound()
	var main = get_tree().current_scene
	if main and main.has_method("spawn_floating_text"):
		main.spawn_floating_text(current_selected_code, "🏭 Factory Built", Color(1.0, 0.8, 0.2))
	update_hud("", [current_selected_code], GameState.current_phase)

func _on_mobilize_pressed() -> void:
	if current_selected_code == "" or not GameState.countries.has(current_selected_code):
		return
	var c = GameState.countries[current_selected_code]
	if c["owner"] != MultiplayerManager.local_faction:
		return
		
	if MultiplayerManager.is_multiplayer_active:
		MultiplayerManager.rpc_id(1, "server_request_economic_action", "mobilize", current_selected_code)
		return
		
	var stock = GameState.faction_stockpiles[MultiplayerManager.local_faction]
	var cost = GameRules.get_mobilize_cost(MultiplayerManager.local_faction)
	if stock["money"] < cost:
		return
		
	stock["money"] -= cost
	
	var max_troops = 200 # GameRules.MAX_TROOPS is 200
	c["army_strength"] = min(c["army_strength"] + 10, max_troops)
	
	var main = get_tree().current_scene
	if main and main.has_method("update_country_label"):
		main.update_country_label(current_selected_code)
		
	SoundManager.play_capture_sound()
	if main and main.has_method("spawn_floating_text"):
		main.spawn_floating_text(current_selected_code, "+10 Troops", Color(0.2, 1.0, 0.4))
	update_hud("", [current_selected_code], GameState.current_phase)

func _on_radar_pressed() -> void:
	if current_selected_code == "" or not GameState.countries.has(current_selected_code):
		return
	var c = GameState.countries[current_selected_code]
	if c["owner"] != MultiplayerManager.local_faction:
		return
		
	if MultiplayerManager.is_multiplayer_active:
		MultiplayerManager.rpc_id(1, "server_request_economic_action", "radar", current_selected_code)
		return
		
	var stock = GameState.faction_stockpiles[MultiplayerManager.local_faction]
	var radar_lvl = c.get("radar_level", 0.0)
	if radar_lvl >= 2.0 or stock["money"] < 120.0 or stock["iron"] < 30.0 or stock["oil"] < 30.0:
		return
		
	stock["money"] -= 120.0
	stock["iron"] -= 30.0
	stock["oil"] -= 30.0
	c["radar_level"] = min(radar_lvl + 1.0, 2.0)
	GameRules.invalidate_vision_cache()
	
	SoundManager.play_capture_sound()
	var main = get_tree().current_scene
	if main:
		if main.has_method("spawn_floating_text"):
			main.spawn_floating_text(current_selected_code, "📡 Radar Lvl %d" % int(c["radar_level"]), Color(0.2, 0.9, 1.0))
		if main.has_method("update_all_country_labels"):
			main.update_all_country_labels()
	update_hud("", [current_selected_code], GameState.current_phase)

func _on_supply_depot_pressed() -> void:
	if current_selected_code == "" or not GameState.countries.has(current_selected_code):
		return
	var c = GameState.countries[current_selected_code]
	if c["owner"] != MultiplayerManager.local_faction:
		return
		
	if MultiplayerManager.is_multiplayer_active:
		MultiplayerManager.rpc_id(1, "server_request_economic_action", "supply_depot", current_selected_code)
		return
		
	var stock = GameState.faction_stockpiles[MultiplayerManager.local_faction]
	var log_lvl = c.get("logistics_level", 0.0)
	if log_lvl >= 2.0 or stock["money"] < 150.0 or stock["coal"] < 40.0:
		return
		
	stock["money"] -= 150.0
	stock["coal"] -= 40.0
	c["logistics_level"] = min(log_lvl + 1.0, 2.0)
	
	SoundManager.play_capture_sound()
	var main = get_tree().current_scene
	if main and main.has_method("spawn_floating_text"):
		main.spawn_floating_text(current_selected_code, "📦 Supply Depot Lvl %d" % int(c["logistics_level"]), Color(1.0, 0.7, 0.3))
	update_hud("", [current_selected_code], GameState.current_phase)

func _setup_buildings_panel_ui() -> void:
	buildings_panel = PanelContainer.new()
	buildings_panel.name = "BuildingsPanel"
	buildings_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	buildings_panel.gui_input.connect(func(event):
		if event is InputEventMouseButton:
			get_viewport().set_input_as_handled()
	)
	
	var style = StyleBoxFlat.new()
	style.bg_color = Color(0.05, 0.08, 0.15, 0.94) # Translucent dark slate blue
	style.border_width_left = 2
	style.border_width_right = 2
	style.border_width_top = 2
	style.border_width_bottom = 2
	style.border_color = Color(0.2, 0.5, 0.9, 0.8) # Glowing blue border
	style.corner_radius_top_left = 12
	style.corner_radius_top_right = 12
	style.corner_radius_bottom_left = 12
	style.corner_radius_bottom_right = 12
	style.content_margin_left = 16
	style.content_margin_right = 16
	style.content_margin_top = 12
	style.content_margin_bottom = 14
	buildings_panel.add_theme_stylebox_override("panel", style)
	add_child(buildings_panel)
	
	# Layout settings (anchor bottom center, hovering above bottom HUD bar)
	buildings_panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM, Control.PRESET_MODE_MINSIZE, 0)
	buildings_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	buildings_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	
	# Fixed dimensions when visible
	buildings_panel.custom_minimum_size = Vector2(560, 360)
	buildings_panel.offset_left = -280
	buildings_panel.offset_right = 280
	buildings_panel.offset_top = 0 # Off screen below
	buildings_panel.offset_bottom = 360
	buildings_panel.hide()
	
	var main_vbox = VBoxContainer.new()
	main_vbox.add_theme_constant_override("separation", 8)
	buildings_panel.add_child(main_vbox)
	
	# Header Row
	var header_hbox = HBoxContainer.new()
	var header_title = Label.new()
	header_title.text = "🏗️ REGIONAL CONSTRUCTION HUB"
	header_title.add_theme_font_size_override("font_size", 14)
	header_title.add_theme_color_override("font_color", Color(1.0, 0.85, 0.15))
	header_hbox.add_child(header_title)
	
	var spacer = Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header_hbox.add_child(spacer)
	
	var close_btn = Button.new()
	close_btn.text = "✖"
	close_btn.custom_minimum_size = Vector2(28, 28)
	close_btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	close_btn.pressed.connect(toggle_buildings_menu)
	header_hbox.add_child(close_btn)
	
	main_vbox.add_child(header_hbox)
	
	# Subtitle/Region Status
	buildings_region_lbl = Label.new()
	buildings_region_lbl.text = "Select a region owned by your faction to construct upgrades."
	buildings_region_lbl.add_theme_font_size_override("font_size", 11)
	buildings_region_lbl.add_theme_color_override("font_color", Color(0.7, 0.8, 0.9))
	main_vbox.add_child(buildings_region_lbl)
	
	var hs = HSeparator.new()
	main_vbox.add_child(hs)
	
	# Scroll area for building cards
	var scroll = ScrollContainer.new()
	scroll.mouse_filter = Control.MOUSE_FILTER_STOP
	scroll.custom_minimum_size = Vector2(0, 270)
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.gui_input.connect(func(event):
		if event is InputEventMouseButton:
			get_viewport().set_input_as_handled()
	)
	main_vbox.add_child(scroll)
	
	buildings_vbox = VBoxContainer.new()
	buildings_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	buildings_vbox.add_theme_constant_override("separation", 6)
	scroll.add_child(buildings_vbox)

func toggle_buildings_menu() -> void:
	if not buildings_panel:
		return
		
	buildings_visible = not buildings_visible
	SoundManager.play_click_sound()
	
	if buildings_tween and buildings_tween.is_valid():
		buildings_tween.kill()
		
	const PANEL_H = 370.0
	const VISIBLE_Y = -80.0 - PANEL_H # Sitting above bottom HUD
	const HIDDEN_Y = 0.0             # Sliding offscreen
	
	buildings_tween = create_tween()
	buildings_tween.set_trans(Tween.TRANS_CUBIC)
	buildings_tween.set_ease(Tween.EASE_OUT)
	
	if buildings_visible:
		update_buildings_menu()
		buildings_panel.offset_top = HIDDEN_Y
		buildings_panel.offset_bottom = HIDDEN_Y + PANEL_H
		buildings_panel.show()
		buildings_tween.tween_property(buildings_panel, "offset_top", VISIBLE_Y, 0.35)
		buildings_tween.parallel().tween_property(buildings_panel, "offset_bottom", VISIBLE_Y + PANEL_H, 0.35)
	else:
		buildings_tween.tween_property(buildings_panel, "offset_top", HIDDEN_Y, 0.3)
		buildings_tween.parallel().tween_property(buildings_panel, "offset_bottom", HIDDEN_Y + PANEL_H, 0.3)
		buildings_tween.tween_callback(buildings_panel.hide)
		
	if bottom_hud and bottom_hud.has_method("_update_buildings_button_visual"):
		bottom_hud._update_buildings_button_visual()

func is_buildings_menu_visible() -> bool:
	return buildings_visible

func update_buildings_menu() -> void:
	if not buildings_vbox:
		return
		
	for child in buildings_vbox.get_children():
		child.queue_free()
		
	var player_faction = MultiplayerManager.local_faction
	var is_valid_region = (current_selected_code != "" and GameState.countries.has(current_selected_code))
	var is_owned = false
	var region_name = ""
	
	if is_valid_region:
		var c = GameState.countries[current_selected_code]
		region_name = c["name"]
		is_owned = (c["owner"] == player_faction)
		
	if is_owned:
		buildings_region_lbl.text = "Target Region: %s (%s) — Select a facility to upgrade:" % [region_name, current_selected_code]
		buildings_region_lbl.add_theme_color_override("font_color", Color(0.4, 0.9, 0.5))
	elif is_valid_region:
		buildings_region_lbl.text = "Target Region: %s (%s) — [🔒 Cannot build on foreign territory]" % [region_name, current_selected_code]
		buildings_region_lbl.add_theme_color_override("font_color", Color(0.9, 0.4, 0.4))
	else:
		buildings_region_lbl.text = "No region selected. Click one of your territories on the map to start building."
		buildings_region_lbl.add_theme_color_override("font_color", Color(0.8, 0.8, 0.8))
		
	var country_dict = GameState.countries.get(current_selected_code, {})
	var stock = GameState.faction_stockpiles.get(player_faction, {"money": 0.0, "coal": 0.0, "iron": 0.0, "oil": 0.0})
	
	# Define constructions list
	var fort_lvl = country_dict.get("fortification_level", 0.0) if is_owned else 0.0
	var ind_lvl = country_dict.get("industrial_level", 0.0) if is_owned else 0.0
	var radar_lvl = country_dict.get("radar_level", 0.0) if is_owned else 0.0
	var log_lvl = country_dict.get("logistics_level", 0.0) if is_owned else 0.0
	var mob_cost = GameRules.get_mobilize_cost(player_faction)
	
	var buildings_data = [
		{
			"title": "Fortification Bunker",
			"emoji": "🛡️",
			"desc": "Defensive emplacements (+0.5 defense mult per level).",
			"level_str": "Lvl %d / 4" % int(fort_lvl),
			"cost_str": "$150  •  50 Fe",
			"is_max": fort_lvl >= 4.0,
			"can_afford": (stock["money"] >= 150.0 and stock["iron"] >= 50.0),
			"action": _on_fortify_pressed
		},
		{
			"title": "Industrial Complex",
			"emoji": "🏭",
			"desc": "Regional factory output (+50% resource generation per level).",
			"level_str": "Lvl %d" % int(ind_lvl),
			"cost_str": "$200  •  50 Coal  •  50 Fe",
			"is_max": false,
			"can_afford": (stock["money"] >= 200.0 and stock["coal"] >= 50.0 and stock["iron"] >= 50.0),
			"action": _on_industrialize_pressed
		},
		{
			"title": "Reserve Barracks",
			"emoji": "⚔️",
			"desc": "Conscripts military reserves (+10 troops instantly).",
			"level_str": "Instant Troop Call-Up",
			"cost_str": "$%d Money" % int(mob_cost),
			"is_max": false,
			"can_afford": (stock["money"] >= mob_cost),
			"action": _on_mobilize_pressed
		},
		{
			"title": "Radar Station",
			"emoji": "📡",
			"desc": "Early warning surveillance (+0.2 defense mult per level).",
			"level_str": "Lvl %d / 2" % int(radar_lvl),
			"cost_str": "$120  •  30 Fe  •  30 Oil",
			"is_max": radar_lvl >= 2.0,
			"can_afford": (stock["money"] >= 120.0 and stock["iron"] >= 30.0 and stock["oil"] >= 30.0),
			"action": _on_radar_pressed
		},
		{
			"title": "Supply Depot",
			"emoji": "📦",
			"desc": "Logistics hub (-25% troop maintenance & +1 passive growth).",
			"level_str": "Lvl %d / 2" % int(log_lvl),
			"cost_str": "$150  •  40 Coal",
			"is_max": log_lvl >= 2.0,
			"can_afford": (stock["money"] >= 150.0 and stock["coal"] >= 40.0),
			"action": _on_supply_depot_pressed
		}
	]
	
	for b_data in buildings_data:
		var card = _create_building_card(b_data, is_owned)
		buildings_vbox.add_child(card)

func _create_building_card(b_data: Dictionary, is_owned: bool) -> PanelContainer:
	var panel = PanelContainer.new()
	var style = StyleBoxFlat.new()
	style.bg_color = Color(0.08, 0.12, 0.22, 0.75)
	style.border_width_left = 1
	style.border_width_right = 1
	style.border_width_top = 1
	style.border_width_bottom = 1
	style.border_color = Color(0.18, 0.32, 0.55, 0.5)
	style.corner_radius_top_left = 6
	style.corner_radius_top_right = 6
	style.corner_radius_bottom_left = 6
	style.corner_radius_bottom_right = 6
	style.content_margin_left = 10
	style.content_margin_right = 10
	style.content_margin_top = 8
	style.content_margin_bottom = 8
	panel.add_theme_stylebox_override("panel", style)
	
	var hbox = HBoxContainer.new()
	hbox.add_theme_constant_override("separation", 10)
	panel.add_child(hbox)
	
	# Icon badge
	var icon_lbl = Label.new()
	icon_lbl.text = b_data["emoji"]
	icon_lbl.add_theme_font_size_override("font_size", 20)
	icon_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	hbox.add_child(icon_lbl)
	
	# Text details VBox
	var vbox = VBoxContainer.new()
	vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vbox.add_theme_constant_override("separation", 2)
	
	var top_hbox = HBoxContainer.new()
	var title_lbl = Label.new()
	title_lbl.text = b_data["title"]
	title_lbl.add_theme_font_size_override("font_size", 12)
	title_lbl.add_theme_color_override("font_color", Color(0.9, 0.95, 1.0))
	top_hbox.add_child(title_lbl)
	
	var lvl_lbl = Label.new()
	lvl_lbl.text = " [%s]" % b_data["level_str"]
	lvl_lbl.add_theme_font_size_override("font_size", 11)
	lvl_lbl.add_theme_color_override("font_color", Color(1.0, 0.85, 0.3))
	top_hbox.add_child(lvl_lbl)
	
	vbox.add_child(top_hbox)
	
	var desc_lbl = Label.new()
	desc_lbl.text = b_data["desc"]
	desc_lbl.add_theme_font_size_override("font_size", 10)
	desc_lbl.add_theme_color_override("font_color", Color(0.65, 0.75, 0.85))
	vbox.add_child(desc_lbl)
	
	hbox.add_child(vbox)
	
	# Cost & Action VBox
	var right_vbox = VBoxContainer.new()
	right_vbox.alignment = BoxContainer.ALIGNMENT_CENTER
	right_vbox.add_theme_constant_override("separation", 4)
	
	var cost_lbl = Label.new()
	cost_lbl.text = b_data["cost_str"]
	cost_lbl.add_theme_font_size_override("font_size", 10)
	if b_data["can_afford"]:
		cost_lbl.add_theme_color_override("font_color", Color(0.4, 0.95, 0.5))
	else:
		cost_lbl.add_theme_color_override("font_color", Color(0.95, 0.45, 0.45))
	cost_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	right_vbox.add_child(cost_lbl)
	
	var build_btn = Button.new()
	build_btn.custom_minimum_size = Vector2(90, 26)
	build_btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	build_btn.add_theme_font_size_override("font_size", 11)
	
	if not is_owned:
		build_btn.text = "Locked"
		build_btn.disabled = true
	elif b_data["is_max"]:
		build_btn.text = "Max Level"
		build_btn.disabled = true
	else:
		build_btn.text = "Construct" if "Instant" in b_data["level_str"] or "Lvl 0" in b_data["level_str"] else "Upgrade"
		build_btn.disabled = not b_data["can_afford"]
		build_btn.pressed.connect(func():
			b_data["action"].call()
			update_buildings_menu()
		)
		
	right_vbox.add_child(build_btn)
	hbox.add_child(right_vbox)
	
	return panel


# Inner class for the camera position indicator on the minimap
class MinimapIndicator extends Control:
	func _draw() -> void:
		var center = size / 2.0
		# Outer glowing ring
		draw_arc(center, 7.0, 0.0, 2.0 * PI, 24, Color(1.0, 0.85, 0.1, 0.4), 3.0, true)
		# Inner sharp ring
		draw_arc(center, 5.0, 0.0, 2.0 * PI, 24, Color(1.0, 0.85, 0.1, 0.9), 1.5, true)
		# Center dot
		draw_circle(center, 1.5, Color(1.0, 0.85, 0.1, 1.0))
