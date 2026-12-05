extends Control
class_name BottomHUD

# Signals for system integration
signal speed_requested(speed_val: float)
signal action_requested(action_name: String)

# UI element references
var action_bar: PanelContainer
var slot_container: HBoxContainer
var flag_badge: PentagonBadge
var tooltip_bubble: TooltipBubble
var status_label: Label
var main_action_button: Button

# Action slots array
var slots: Array[Button] = []

func _ready() -> void:
	# Stretch full width across the bottom of the screen
	custom_minimum_size = Vector2(0, 140)
	set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE, Control.PRESET_MODE_MINSIZE, 0)
	grow_horizontal = Control.GROW_DIRECTION_BOTH
	grow_vertical = Control.GROW_DIRECTION_BEGIN
	mouse_filter = Control.MOUSE_FILTER_PASS
	
	# Listen to resize events for responsive positioning
	resized.connect(_on_resized)
	
	# 1. Create Capsule Action Bar
	action_bar = PanelContainer.new()
	action_bar.name = "ActionBar"
	
	var cap_style = StyleBoxFlat.new()
	cap_style.bg_color = Color(0.04, 0.06, 0.1, 0.85) # Semi-translucent dark slate
	cap_style.border_width_left = 2
	cap_style.border_width_right = 2
	cap_style.border_width_top = 2
	cap_style.border_width_bottom = 2
	cap_style.border_color = Color(0.15, 0.25, 0.45, 0.6) # Sleek blue-metallic border
	cap_style.corner_radius_top_left = 30
	cap_style.corner_radius_bottom_left = 30
	cap_style.corner_radius_top_right = 30
	cap_style.corner_radius_bottom_right = 30
	cap_style.content_margin_left = 24
	cap_style.content_margin_right = 24
	cap_style.content_margin_top = 6
	cap_style.content_margin_bottom = 6
	action_bar.add_theme_stylebox_override("panel", cap_style)
	add_child(action_bar)
	
	# 2. Add HBoxContainer inside Action Bar for the slots
	slot_container = HBoxContainer.new()
	slot_container.name = "SlotContainer"
	slot_container.add_theme_constant_override("separation", 8)
	slot_container.alignment = BoxContainer.ALIGNMENT_CENTER
	action_bar.add_child(slot_container)
	
	# 3. Create the slots
	_setup_slots()
	
	# 4. Create Status Label (above left side of Action Bar)
	status_label = Label.new()
	status_label.name = "StatusLabel"
	status_label.add_theme_font_size_override("font_size", 12)
	status_label.add_theme_color_override("font_color", Color(0.7, 0.8, 0.95))
	status_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	add_child(status_label)
	
	# 5. Create Main Action Button (above right side of Action Bar)
	main_action_button = Button.new()
	main_action_button.name = "MainActionButton"
	main_action_button.add_theme_font_size_override("font_size", 13)
	main_action_button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	main_action_button.pressed.connect(_on_main_action_button_pressed)
	
	# Style the action button to look premium
	var act_style = StyleBoxFlat.new()
	act_style.bg_color = Color(0.12, 0.35, 0.7, 0.9)
	act_style.border_width_bottom = 2
	act_style.border_color = Color(0.2, 0.5, 0.9)
	act_style.corner_radius_top_left = 6
	act_style.corner_radius_bottom_left = 6
	act_style.corner_radius_top_right = 6
	act_style.corner_radius_bottom_right = 6
	main_action_button.add_theme_stylebox_override("normal", act_style)
	
	var act_style_hov = act_style.duplicate()
	act_style_hov.bg_color = Color(0.15, 0.45, 0.85, 0.9)
	main_action_button.add_theme_stylebox_override("hover", act_style_hov)
	
	add_child(main_action_button)
	
	# 6. Create Central Flag Badge
	flag_badge = PentagonBadge.new()
	flag_badge.name = "FlagBadge"
	add_child(flag_badge)
	
	# 7. Create Tooltip Bubble
	tooltip_bubble = TooltipBubble.new()
	tooltip_bubble.name = "TooltipBubble"
	add_child(tooltip_bubble)
	tooltip_bubble.hide()
	
	# Connect badge to tooltip
	flag_badge.tooltip = tooltip_bubble
	
	# Force initial layout update
	_on_resized()

func _setup_slots() -> void:
	# Slots: Blitz(0), Borders(1), Buildings(2), Map(3), Capitals(4)
	# Speed buttons and Settings have been moved to the top-right corner HUD.
	var slots_def = [
		{"emoji": "⚡", "label": "Blitz", "tooltip": "Toggle Blitzkrieg Coordinated Attack Mode"},
		{"emoji": "🌐", "label": "Borders", "tooltip": "Toggle regional subdivisions borders"},
		{"emoji": "🏗️", "label": "Buildings", "tooltip": "Open Construction & Regional Upgrades Hub"},
		{"emoji": "🗺️", "label": "Map", "tooltip": "Toggle the tactical minimap"},
		{"emoji": "★", "label": "Capitals", "tooltip": "Show capital cities on the map"}
	]
	
	for i in range(slots_def.size()):
		var def = slots_def[i]
		var btn = _create_slot_button(i, def["emoji"], def["label"], def["tooltip"])
		slot_container.add_child(btn)
		slots.append(btn)

func _create_slot_button(index: int, emoji: String, text: String, tip_text: String) -> Button:
	var btn = Button.new()
	btn.name = "SlotButton_%d" % index
	btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn.size_flags_vertical = Control.SIZE_EXPAND_FILL
	btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	btn.pressed.connect(func(): _on_slot_pressed(index))
	
	# VBox layout inside the button to display Emoji & Text
	var vbox = VBoxContainer.new()
	vbox.name = "VBox"
	vbox.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	vbox.alignment = BoxContainer.ALIGNMENT_CENTER
	vbox.add_theme_constant_override("separation", 2)
	vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	btn.add_child(vbox)
	
	var emoji_lbl = Label.new()
	emoji_lbl.name = "Emoji"
	emoji_lbl.text = emoji
	emoji_lbl.add_theme_font_size_override("font_size", 16)
	emoji_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox.add_child(emoji_lbl)
	
	var text_lbl = Label.new()
	text_lbl.name = "Label"
	text_lbl.text = text
	text_lbl.add_theme_font_size_override("font_size", 9)
	text_lbl.add_theme_color_override("font_color", Color(0.65, 0.72, 0.8))
	text_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox.add_child(text_lbl)
	
	# Styles
	var normal_style = StyleBoxFlat.new()
	normal_style.bg_color = Color(0.06, 0.1, 0.16, 0.5)
	normal_style.border_width_left = 1
	normal_style.border_width_right = 1
	normal_style.border_width_top = 1
	normal_style.border_width_bottom = 1
	normal_style.border_color = Color(0.18, 0.28, 0.45, 0.4)
	normal_style.corner_radius_top_left = 4
	normal_style.corner_radius_bottom_left = 4
	normal_style.corner_radius_top_right = 4
	normal_style.corner_radius_bottom_right = 4
	
	var hover_style = StyleBoxFlat.new()
	hover_style.bg_color = Color(0.1, 0.16, 0.26, 0.75)
	hover_style.border_width_left = 1
	hover_style.border_width_right = 1
	hover_style.border_width_top = 1
	hover_style.border_width_bottom = 1
	hover_style.border_color = Color(0.35, 0.55, 0.85, 0.8)
	hover_style.corner_radius_top_left = 4
	hover_style.corner_radius_bottom_left = 4
	hover_style.corner_radius_top_right = 4
	hover_style.corner_radius_bottom_right = 4
	
	var pressed_style = StyleBoxFlat.new()
	pressed_style.bg_color = Color(0.12, 0.28, 0.55, 0.9)
	pressed_style.border_width_left = 1
	pressed_style.border_width_right = 1
	pressed_style.border_width_top = 1
	pressed_style.border_width_bottom = 1
	pressed_style.border_color = Color(1.0, 0.85, 0.15, 0.9)
	pressed_style.corner_radius_top_left = 4
	pressed_style.corner_radius_bottom_left = 4
	pressed_style.corner_radius_top_right = 4
	pressed_style.corner_radius_bottom_right = 4
	
	var disabled_style = StyleBoxFlat.new()
	disabled_style.bg_color = Color(0.04, 0.04, 0.05, 0.15)
	disabled_style.border_width_left = 1
	disabled_style.border_width_right = 1
	disabled_style.border_width_top = 1
	disabled_style.border_width_bottom = 1
	disabled_style.border_color = Color(0.12, 0.15, 0.18, 0.15)
	disabled_style.corner_radius_top_left = 4
	disabled_style.corner_radius_bottom_left = 4
	disabled_style.corner_radius_top_right = 4
	disabled_style.corner_radius_bottom_right = 4
	
	btn.add_theme_stylebox_override("normal", normal_style)
	btn.add_theme_stylebox_override("hover", hover_style)
	btn.add_theme_stylebox_override("pressed", pressed_style)
	btn.add_theme_stylebox_override("disabled", disabled_style)
	
	btn.tooltip_text = tip_text
	return btn

func _on_resized() -> void:
	if not action_bar or not flag_badge:
		return
		
	var W = size.x
	var H = size.y
	if W <= 100.0 or H <= 50.0:
		return # Early return if viewport size is not initialized yet
		
	# 1. Main Action Bar Capsule Positioning
	var bar_width = max(400.0, min(900.0, W - 40.0))
	var bar_height = 56.0
	var bar_x = (W - bar_width) / 2.0
	var bar_y = H - bar_height - 12.0 # Grounded near bottom
	
	action_bar.position = Vector2(bar_x, bar_y)
	action_bar.size = Vector2(bar_width, bar_height)
	
	# 2. Flag Badge positioning (overlaps and sits higher than action slots)
	var badge_size = 84.0
	var badge_x = W / 2.0 - badge_size / 2.0
	# Shift vertical alignment so it sits higher than the top of action bar (bar_y)
	var badge_y = bar_y - badge_size / 2.0 + 8.0
	
	flag_badge.position = Vector2(badge_x, badge_y)
	flag_badge.size = Vector2(badge_size, badge_size)
	
	# 3. Status text and Action Button positioning
	status_label.position = Vector2(bar_x + 12.0, bar_y - 32.0)
	status_label.size = Vector2(350.0, 24.0)
	
	main_action_button.position = Vector2(bar_x + bar_width - 192.0, bar_y - 32.0)
	main_action_button.size = Vector2(180.0, 24.0)
	
	# Update tooltip position if needed
	flag_badge._update_tooltip_position()
	
	# Trigger redrawing of Visual Anchors
	queue_redraw()

func _draw() -> void:
	var W = size.x
	var H = size.y
	if W <= 100.0 or H <= 50.0:
		return # Wait for valid size
		
	var bar_width = max(400.0, min(900.0, W - 40.0))
	var bar_x = (W - bar_width) / 2.0
	var bar_y = H - 56.0 - 12.0 # Capsule top Y coordinates
	
	# Draw Left Grounding Accent Panel (stylized diagonal)
	# Connects bottom left corner (0, H) with outer-left edge of Action Bar
	var left_poly = PackedVector2Array([
		Vector2(0, H),
		Vector2(0, H - 45.0),
		Vector2(bar_x + 40.0, bar_y),
		Vector2(bar_x, H)
	])
	
	# Draw Right Grounding Accent Panel (stylized diagonal)
	# Connects bottom right corner (W, H) with outer-right edge of Action Bar
	var right_poly = PackedVector2Array([
		Vector2(W, H),
		Vector2(W, H - 45.0),
		Vector2(bar_x + bar_width - 40.0, bar_y),
		Vector2(bar_x + bar_width, H)
	])
	
	var anchor_color = Color(0.04, 0.04, 0.05, 0.95) # Deep black accent panels
	draw_polygon(left_poly, [anchor_color])
	draw_polygon(right_poly, [anchor_color])
	
	# Draw high-end golden highlighting along top diagonal edge
	var gold_line_color = Color(0.9, 0.75, 0.15, 0.8) # Gold
	var border_width = 2.0
	
	draw_line(Vector2(0, H - 45.0), Vector2(bar_x + 40.0, bar_y), gold_line_color, border_width)
	draw_line(Vector2(W, H - 45.0), Vector2(bar_x + bar_width - 40.0, bar_y), gold_line_color, border_width)

func _on_slot_pressed(index: int) -> void:
	# Trigger click sound
	var sm = get_node_or_null("/root/SoundManager")
	if sm and sm.has_method("play_click_sound"):
		sm.play_click_sound()
		
	# Slot indices: Blitz=0, Borders=1, Buildings=2, Map=3, Capitals=4
	match index:
		0:
			# Toggle blitz mode
			GameState.blitzkrieg_mode = not GameState.blitzkrieg_mode
			_update_toggle_visuals()
		1:
			# Toggle subdivisions
			var main = get_node_or_null("/root/Main")
			if main and main.map_2d:
				main.map_2d.show_subdivisions = not main.map_2d.show_subdivisions
				_update_toggle_visuals()
		2:
			# Toggle Buildings Construction Hub
			action_requested.emit("toggle_buildings")
		3:
			# Toggle minimap
			var hud = get_parent()
			if hud and hud.has_method("toggle_minimap"):
				hud.toggle_minimap()
			_update_map_button_visual()
		4:
			# Toggle capital cities on the map
			var main = get_node_or_null("/root/Main")
			if main and main.map_2d:
				main.map_2d.show_all_capitals = not main.map_2d.show_all_capitals
				_update_toggle_visuals()

func _on_main_action_button_pressed() -> void:
	var hud = get_parent()
	if hud and hud.action_button:
		hud.action_button.pressed.emit()

func update_hud(selected_code: String, _speed: float, phase: String) -> void:
	# 1. Update Flag Badge
	flag_badge.set_country(selected_code)
	
	# 2. Update Toggle Slots
	_update_toggle_visuals()
	
	# 3. Update Upgrades
	_update_upgrade_slots(selected_code)
	
	# 4. Mirror hud.gd status and Action Button
	_update_status_and_action_button(phase)

func _set_button_active(btn: Button, active: bool) -> void:
	if active:
		var active_style = StyleBoxFlat.new()
		active_style.bg_color = Color(0.12, 0.28, 0.55, 0.95) # Glowing deep blue
		active_style.border_width_left = 2
		active_style.border_width_right = 2
		active_style.border_width_top = 2
		active_style.border_width_bottom = 2
		active_style.border_color = Color(1.0, 0.85, 0.15, 0.95) # Metallic gold highlight
		active_style.corner_radius_top_left = 4
		active_style.corner_radius_bottom_left = 4
		active_style.corner_radius_top_right = 4
		active_style.corner_radius_bottom_right = 4
		btn.add_theme_stylebox_override("normal", active_style)
		btn.add_theme_stylebox_override("hover", active_style)
		btn.get_node("VBox/Label").add_theme_color_override("font_color", Color(1.0, 0.85, 0.15))
	else:
		btn.remove_theme_stylebox_override("normal")
		btn.remove_theme_stylebox_override("hover")
		btn.get_node("VBox/Label").remove_theme_color_override("font_color")

func _update_toggle_visuals() -> void:
	_set_button_active(slots[0], GameState.blitzkrieg_mode)
	
	var main = get_node_or_null("/root/Main")
	if main and main.map_2d:
		_set_button_active(slots[1], main.map_2d.show_subdivisions)
		_set_button_active(slots[4], main.map_2d.show_all_capitals)
	
	_update_map_button_visual()
	_update_buildings_button_visual()

func _update_map_button_visual() -> void:
	var hud = get_parent()
	if hud and hud.has_method("is_minimap_visible"):
		_set_button_active(slots[3], hud.is_minimap_visible())

func _update_buildings_button_visual() -> void:
	var hud = get_parent()
	if hud and hud.has_method("is_buildings_menu_visible"):
		_set_button_active(slots[2], hud.is_buildings_menu_visible())

func _update_upgrade_slots(_selected_code: String) -> void:
	_update_buildings_button_visual()

# Helper dict for resetting default texts (keyed by new slot indices)
var slots_label_defaults = {
	2: "Fortify",
	3: "Industry",
	4: "Mobilize"
}

func _update_status_and_action_button(_phase: String) -> void:
	var hud = get_parent()
	if not hud:
		return
		
	# Mirror status text
	status_label.text = hud.game_status_label.text
	
	# Mirror Action Button text and state
	if hud.action_button.visible:
		main_action_button.text = hud.action_button.text
		main_action_button.show()
	else:
		main_action_button.hide()

func set_speed_controls_visible(_visible_state: bool) -> void:
	# Speed controls are now in the top-right HUD corner; this is a no-op kept for compatibility.
	pass
