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

# Leaderboard UI
var leaderboard_panel: PanelContainer
var leaderboard_vbox: VBoxContainer

# Country Info Panel (flavor)
var country_panel: PanelContainer
var cp_name_lbl: Label
var cp_owner_lbl: Label
var cp_troops_lbl: Label
var cp_pop_lbl: Label
var cp_gdp_lbl: Label

# Minimap UI
var minimap_panel: PanelContainer
var minimap_rect: TextureRect

signal speed_changed(new_speed: float)

func _ready() -> void:
	_setup_speed_control_ui()
	_setup_leaderboard_ui()
	_setup_blitzkrieg_toggle_ui()
	_setup_country_panel_ui()
	_setup_minimap_ui()

func set_fps(fps: int) -> void:
	fps_label.text = "FPS: %d" % fps

func set_status_text(text: String) -> void:
	game_status_label.text = text

func show_action_button(text_val: String) -> void:
	action_button.text = text_val
	action_button.show()

func hide_action_button() -> void:
	action_button.hide()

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

func _setup_speed_control_ui() -> void:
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

func update_hud(last_hovered_country: String, selected_countries: Array[String], current_phase: String) -> void:
	var target_code = last_hovered_country if last_hovered_country != "" else (selected_countries[0] if not selected_countries.is_empty() else "")
	if target_code != "" and GameState.countries.has(target_code):
		var c = GameState.countries[target_code]
		var f = GameState.FACTIONS[c["owner"]]
		country_info_label.text = c["name"] + " (" + target_code + ")"
		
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
				
		faction_info_label.text = "Owner: " + f["name"] + " | Troops: " + str(c["army_strength"]) + defense_text + cooldown_text
		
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
			cp_name_lbl.text = "Region: " + c["name"] + " (" + target_code + ")"
			cp_owner_lbl.text = "Owner: " + f["name"]
			cp_owner_lbl.add_theme_color_override("font_color", f["color"])
			cp_troops_lbl.text = "Forces: %d reg" % int(c["army_strength"])
			
			var pop_val = c.get("population", 0.0)
			var gdp_val = c.get("gdp", 0.0)
			cp_pop_lbl.text = "Population: " + _format_population(pop_val)
			cp_gdp_lbl.text = "GDP: " + _format_gdp(gdp_val)
			country_panel.show()
	else:
		if current_phase == "starting_selection":
			country_info_label.text = "Select Starting Region"
			faction_info_label.text = "Click any neutral region to begin"
		else:
			country_info_label.text = "Select a region"
			faction_info_label.text = ""
			
		if country_panel:
			country_panel.hide()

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
	
	country_panel.hide()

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
	
	minimap_panel.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT, Control.PRESET_MODE_MINSIZE, 0)
	minimap_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	minimap_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	
	# Position above bottom bar, width ~256, height ~160
	minimap_panel.offset_left = -266
	minimap_panel.offset_right = -10
	minimap_panel.offset_top = -230
	minimap_panel.offset_bottom = -70
	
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
	
	var main_node = get_parent().get_parent()
	var viewport = main_node.get_node_or_null("MapViewport")
	if viewport:
		minimap_rect.texture = viewport.get_texture()
		
	vbox.add_child(minimap_rect)
