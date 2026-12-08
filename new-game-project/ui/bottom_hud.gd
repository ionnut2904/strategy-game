extends Control
class_name BottomHUD

# Signals for system integration
signal speed_requested(speed_val: float)
signal action_requested(action_name: String)

const BAR_MAX_WIDTH := 820.0
const BAR_MIN_WIDTH := 480.0
const BAR_HEIGHT := 56.0
const BADGE_SIZE := 84.0
const BADGE_GAP_WIDTH := 98.0

# UI element references
var action_bar: PanelContainer
var slot_container: HBoxContainer
var left_slots_box: HBoxContainer
var right_slots_box: HBoxContainer
var badge_spacer: Control
var flag_badge: PentagonBadge
var tooltip_bubble: TooltipBubble
var status_pill: PanelContainer
var status_label: Label
var main_action_button: Button

# Action slots array (indexed 0..6: Blitz, Buildings, Map, Capitals, Labels, 2D Plan, Regions)
# Note: subdivision borders are enabled exclusively in 2D Plan mode; the Regions slot is hidden
# outside the 2D Plan and controls the owned/pinned low-zoom region overlay.
var slots: Array[Button] = []

func _ready() -> void:
	# Stretch full width across the bottom of the screen
	custom_minimum_size = Vector2(0, 150)
	set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE, Control.PRESET_MODE_MINSIZE, 0)
	grow_horizontal = Control.GROW_DIRECTION_BOTH
	grow_vertical = Control.GROW_DIRECTION_BEGIN
	mouse_filter = Control.MOUSE_FILTER_IGNORE

	# Listen to resize events for responsive positioning
	resized.connect(_on_resized)

	# 1. Create Capsule Action Bar
	action_bar = PanelContainer.new()
	action_bar.name = "ActionBar"
	action_bar.theme_type_variation = &"CapsulePanel"
	action_bar.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(action_bar)

	# 2. Add HBoxContainer inside Action Bar with symmetrical left/right groups flanking the central badge gap
	slot_container = HBoxContainer.new()
	slot_container.name = "SlotContainer"
	slot_container.add_theme_constant_override("separation", 8)
	slot_container.alignment = BoxContainer.ALIGNMENT_CENTER
	action_bar.add_child(slot_container)

	left_slots_box = HBoxContainer.new()
	left_slots_box.name = "LeftSlots"
	left_slots_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left_slots_box.size_flags_stretch_ratio = 1.0
	left_slots_box.add_theme_constant_override("separation", 6)
	slot_container.add_child(left_slots_box)

	badge_spacer = Control.new()
	badge_spacer.name = "BadgeSpacer"
	badge_spacer.custom_minimum_size = Vector2(BADGE_GAP_WIDTH, 0)
	badge_spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	slot_container.add_child(badge_spacer)

	right_slots_box = HBoxContainer.new()
	right_slots_box.name = "RightSlots"
	right_slots_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right_slots_box.size_flags_stretch_ratio = 1.0
	right_slots_box.add_theme_constant_override("separation", 6)
	slot_container.add_child(right_slots_box)

	# 3. Create the slots
	_setup_slots()

	# 4. Create Status Pill (above left side of Action Bar, clear of center badge)
	status_pill = PanelContainer.new()
	status_pill.name = "StatusPill"
	status_pill.theme_type_variation = &"PillPanel"
	status_pill.mouse_filter = Control.MOUSE_FILTER_PASS
	add_child(status_pill)

	status_label = Label.new()
	status_label.name = "StatusLabel"
	status_label.add_theme_font_size_override("font_size", UITheme.FONT_SMALL)
	status_label.add_theme_color_override("font_color", UITheme.COLOR_TEXT_SECONDARY)
	status_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	status_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	status_label.clip_text = true
	status_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	status_pill.add_child(status_label)

	# 5. Create Main Action Button (above right side of Action Bar, clear of center badge)
	main_action_button = Button.new()
	main_action_button.name = "MainActionButton"
	main_action_button.theme_type_variation = &"AccentButton"
	main_action_button.add_theme_font_size_override("font_size", UITheme.FONT_BODY)
	main_action_button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	main_action_button.pressed.connect(_on_main_action_button_pressed)
	main_action_button.hide()
	add_child(main_action_button)

	# 6. Create Central Flag Badge (sits in the dedicated central BadgeSpacer gap)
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
	# Visual order: Left = [Blitz(0), Labels(4)] | Badge | Right = [Buildings(1), Map(2), Capitals(3), 2D Plan(5)]
	var slots_def := [
		{"idx": 0, "group": "left", "emoji": "⚡", "label": "Blitz", "tooltip": "Toggle Blitzkrieg Coordinated Attack Mode"},
		{"idx": 1, "group": "right", "emoji": "🏗️", "label": "Buildings", "tooltip": "Open Construction & Regional Upgrades Hub"},
		{"idx": 6, "group": "right", "emoji": "🔳", "label": "Regions", "tooltip": "2D Plan: show your faction's regions when zoomed out. Shift+click a country to pin/unpin its regions in the zoomed-out view."},
		{"idx": 2, "group": "right", "emoji": "🗺️", "label": "Map", "tooltip": "Toggle the tactical minimap"},
		{"idx": 3, "group": "right", "emoji": "★", "label": "Capitals", "tooltip": "Show capital cities on the map"},
		{"idx": 4, "group": "left", "emoji": "🏷️", "label": "Labels", "tooltip": "Cycle troop label mode (3D / 2D / Off)"},
		{"idx": 5, "group": "right", "emoji": "📐", "label": "2D Plan", "tooltip": "Manual toggle between 3D Globe and subpixel-perfect 2D Vector Plan [M]. The small Auto radio enables scroll-based switching."}
	]

	slots.resize(slots_def.size())
	for def in slots_def:
		var idx: int = def["idx"]
		var btn := _create_slot_button(idx, def["emoji"], def["label"], def["tooltip"])
		if idx == 5:
			_attach_auto_scroll_radio(btn)
		if def["group"] == "left":
			left_slots_box.add_child(btn)
		else:
			right_slots_box.add_child(btn)
		slots[idx] = btn

# Embed the "Auto" radio in the 2D Plan slot: it controls scroll-based auto switching
# between the 3D globe and the 2D Plan. The big button area remains the manual toggle
# (as does the [M] key).
# The top row keeps the slot's own design: [📐][toggle] side by side — the toggle is
# a small custom-drawn switch (no text), so the row fits inside the narrow button and
# the button keeps its two-row vertical layout like its siblings:
#   [ 📐  ◐ ]
#   [ 3D Globe / 2D Plan ]
func _attach_auto_scroll_radio(btn: Button) -> void:
	var vbox := btn.get_node_or_null("VBox")
	if not vbox:
		return

	var row := HBoxContainer.new()
	row.name = "IconRow"
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 4)
	row.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	row.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var emoji_lbl := vbox.get_node_or_null("Emoji")
	if emoji_lbl:
		vbox.remove_child(emoji_lbl)
		row.add_child(emoji_lbl)

	var auto_toggle := AutoScrollToggle.new()
	auto_toggle.name = "AutoToggle"
	row.add_child(auto_toggle)

	vbox.add_child(row)
	vbox.move_child(row, 0)

func _create_slot_button(index: int, emoji: String, text: String, tip_text: String) -> Button:
	var btn := Button.new()
	btn.name = "SlotButton_%d" % index
	btn.theme_type_variation = &"SlotButton"
	btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn.size_flags_vertical = Control.SIZE_EXPAND_FILL
	btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	btn.pressed.connect(func(): _on_slot_pressed(index))

	# VBox layout inside the button to display Emoji & Text
	var vbox := VBoxContainer.new()
	vbox.name = "VBox"
	vbox.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	vbox.alignment = BoxContainer.ALIGNMENT_CENTER
	vbox.add_theme_constant_override("separation", 1)
	vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	btn.add_child(vbox)

	var emoji_lbl := Label.new()
	emoji_lbl.name = "Emoji"
	emoji_lbl.text = emoji
	emoji_lbl.add_theme_font_size_override("font_size", 15)
	emoji_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox.add_child(emoji_lbl)

	var text_lbl := Label.new()
	text_lbl.name = "Label"
	text_lbl.text = text
	text_lbl.add_theme_font_size_override("font_size", UITheme.FONT_TINY)
	text_lbl.add_theme_color_override("font_color", UITheme.COLOR_TEXT_SECONDARY)
	text_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox.add_child(text_lbl)

	btn.tooltip_text = tip_text
	return btn

func _get_bar_width(viewport_w: float) -> float:
	return clamp(viewport_w - 40.0, BAR_MIN_WIDTH, BAR_MAX_WIDTH)

func _on_resized() -> void:
	if not action_bar or not flag_badge:
		return

	var W := size.x
	var H := size.y
	if W <= 100.0 or H <= 50.0:
		return

	# 1. Main Action Bar Capsule Positioning
	var bar_width := _get_bar_width(W)
	var bar_x := (W - bar_width) / 2.0
	var bar_y := H - BAR_HEIGHT - 12.0

	action_bar.position = Vector2(bar_x, bar_y)
	action_bar.size = Vector2(bar_width, BAR_HEIGHT)

	# 2. Flag Badge positioning (centered in the dedicated BadgeSpacer gap)
	var badge_x := W / 2.0 - BADGE_SIZE / 2.0
	var badge_y := bar_y - BADGE_SIZE / 2.0 + 8.0

	flag_badge.position = Vector2(badge_x, badge_y)
	flag_badge.size = Vector2(BADGE_SIZE, BADGE_SIZE)

	# 3. Status Pill (strictly left of FlagBadge) & Main Action Button (strictly right of FlagBadge)
	var left_start := bar_x + 12.0
	var left_end := badge_x - 12.0
	var status_w: float = max(120.0, left_end - left_start)
	status_pill.position = Vector2(left_start, bar_y - 34.0)
	status_pill.size = Vector2(status_w, 26.0)

	var right_start := badge_x + BADGE_SIZE + 12.0
	var right_end := bar_x + bar_width - 12.0
	var action_w: float = clamp(right_end - right_start, 110.0, 200.0)
	main_action_button.position = Vector2(right_end - action_w, bar_y - 36.0)
	main_action_button.size = Vector2(action_w, 28.0)

	# Update tooltip position above FlagBadge
	flag_badge._update_tooltip_position()

	# Trigger redrawing of Visual Anchors
	queue_redraw()

func _draw() -> void:
	var W := size.x
	var H := size.y
	if W <= 100.0 or H <= 50.0:
		return

	var bar_width := _get_bar_width(W)
	var bar_x := (W - bar_width) / 2.0
	var bar_y := H - BAR_HEIGHT - 12.0

	# Draw Left & Right Grounding Accent Panels connecting bottom corners to Action Bar
	var left_poly := PackedVector2Array([
		Vector2(0, H),
		Vector2(0, H - 38.0),
		Vector2(bar_x + 32.0, bar_y + 10.0),
		Vector2(bar_x + 12.0, H)
	])

	var right_poly := PackedVector2Array([
		Vector2(W, H),
		Vector2(W, H - 38.0),
		Vector2(bar_x + bar_width - 32.0, bar_y + 10.0),
		Vector2(bar_x + bar_width - 12.0, H)
	])

	draw_polygon(left_poly, [UITheme.COLOR_ANCHOR_SLATE])
	draw_polygon(right_poly, [UITheme.COLOR_ANCHOR_SLATE])

	# Subtle gold trim along top diagonal edges
	var gold_trim := Color(UITheme.COLOR_BORDER_GOLD.r, UITheme.COLOR_BORDER_GOLD.g, UITheme.COLOR_BORDER_GOLD.b, 0.65)
	draw_line(Vector2(0, H - 38.0), Vector2(bar_x + 32.0, bar_y + 10.0), gold_trim, 1.5, true)
	draw_line(Vector2(W, H - 38.0), Vector2(bar_x + bar_width - 32.0, bar_y + 10.0), gold_trim, 1.5, true)

func _on_slot_pressed(index: int) -> void:
	var sm := get_node_or_null("/root/SoundManager")
	if sm and sm.has_method("play_click_sound"):
		sm.play_click_sound()

	match index:
		0:
			GameState.blitzkrieg_mode = not GameState.blitzkrieg_mode
			_update_toggle_visuals()
		1:
			action_requested.emit("toggle_buildings")
		2:
			var hud := get_parent()
			if hud and hud.has_method("toggle_minimap"):
				hud.toggle_minimap()
			_update_map_button_visual()
		3:
			var main := get_node_or_null("/root/Main")
			if main and main.map_2d:
				main.map_2d.show_all_capitals = not main.map_2d.show_all_capitals
				_update_toggle_visuals()
		4:
			var modes := ["3d", "2d", "none"]
			var cur_idx := modes.find(GameState.show_troop_labels)
			var next_mode: String = modes[(cur_idx + 1) % modes.size()]
			GameState.show_troop_labels = next_mode
			var main := get_node_or_null("/root/Main")
			if main and main.has_method("update_troop_labels_mode"):
				main.update_troop_labels_mode()
			_update_toggle_visuals()
		5:
			var main := get_node_or_null("/root/Main")
			if main and main.has_method("toggle_2d_plan_mode"):
				main.toggle_2d_plan_mode()
			_update_toggle_visuals()
		6:
			var main := get_node_or_null("/root/Main")
			if main:
				var vm = main.get("vector_map_2d")
				if vm and vm.has_method("set_show_owned_regions_at_low_zoom"):
					vm.call("set_show_owned_regions_at_low_zoom",
						not bool(vm.get("show_owned_regions_at_low_zoom")))
					_update_toggle_visuals()

func _on_main_action_button_pressed() -> void:
	var hud := get_parent()
	if hud and hud.action_button:
		hud.action_button.pressed.emit()

func update_hud(selected_code: String, _speed: float, phase: String) -> void:
	flag_badge.set_country(selected_code)
	_update_toggle_visuals()
	_update_upgrade_slots(selected_code)
	_update_status_and_action_button(phase)

func _set_button_active(btn: Button, active: bool) -> void:
	if btn.has_meta("_is_active") and btn.get_meta("_is_active") == active:
		return
	btn.set_meta("_is_active", active)
	btn.theme_type_variation = &"SlotActiveButton" if active else &"SlotButton"
	var text_lbl := btn.get_node_or_null("VBox/Label") as Label
	if text_lbl:
		if active:
			text_lbl.add_theme_color_override("font_color", UITheme.COLOR_TEXT_GOLD)
		else:
			text_lbl.add_theme_color_override("font_color", UITheme.COLOR_TEXT_SECONDARY)

func _update_toggle_visuals() -> void:
	if slots.size() < 5:
		return
	_set_button_active(slots[0], GameState.blitzkrieg_mode)

	var main := get_node_or_null("/root/Main")
	if main and main.map_2d:
		_set_button_active(slots[3], main.map_2d.show_all_capitals)

	var lbl_mode: String = GameState.show_troop_labels
	_set_button_active(slots[4], lbl_mode != "none")
	var label_node := slots[4].get_node_or_null("VBox/Label") as Label
	if label_node:
		match lbl_mode:
			"3d": label_node.text = "Labels 3D"
			"2d": label_node.text = "Labels 2D"
			_: label_node.text = "Labels Off"

	if slots.size() > 5 and main and main.has_method("is_2d_plan_active"):
		var in_2d: bool = main.is_2d_plan_active()
		_set_button_active(slots[5], in_2d)
		var plan_lbl := slots[5].get_node_or_null("VBox/Label") as Label
		if plan_lbl:
			plan_lbl.text = "3D Globe" if in_2d else "2D Plan"

	# Keep the Auto toggle in sync with GameState (e.g. after loading a save)
	if slots.size() > 5:
		var auto_toggle := slots[5].get_node_or_null("VBox/IconRow/AutoToggle") as AutoScrollToggle
		if auto_toggle:
			auto_toggle.sync_from_state()

	# Regions slot is a 2D-Plan-only layer toggle (owned/pinned region overlay when zoomed out).
	if slots.size() > 6:
		var in_2d: bool = main != null and main.has_method("is_2d_plan_active") and main.is_2d_plan_active()
		slots[6].visible = in_2d
		if in_2d:
			var vm = main.get("vector_map_2d")
			_set_button_active(slots[6], vm != null and bool(vm.get("show_owned_regions_at_low_zoom")))

	_update_map_button_visual()
	_update_buildings_button_visual()

func _update_map_button_visual() -> void:
	var hud := get_parent()
	if hud and hud.has_method("is_minimap_visible") and slots.size() > 2:
		_set_button_active(slots[2], hud.is_minimap_visible())

func _update_buildings_button_visual() -> void:
	var hud := get_parent()
	if hud and hud.has_method("is_buildings_menu_visible") and slots.size() > 1:
		_set_button_active(slots[1], hud.is_buildings_menu_visible())

func _update_upgrade_slots(_selected_code: String) -> void:
	_update_buildings_button_visual()

func _update_status_and_action_button(_phase: String) -> void:
	var hud := get_parent()
	if not hud:
		return

	status_label.text = hud.game_status_label.text
	status_pill.tooltip_text = hud.game_status_label.text

	if hud.action_button.visible:
		main_action_button.text = hud.action_button.text
		main_action_button.show()
	else:
		main_action_button.hide()

func set_speed_controls_visible(_visible_state: bool) -> void:
	# Speed controls are in the top-right HUD corner; kept for compatibility.
	pass
