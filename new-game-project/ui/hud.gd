extends Control

# Handles the HUD UI logic (Leaderboard, Speed Controls, Sidebars, Buildings, Minimap, Resources)

# UI Elements (from main.tscn)
@onready var top_bar: PanelContainer = $TopBar
@onready var country_info_label: Label = $TopBar/MarginContainer/TopVBox/TopRow/RegionInfoBox/CountryInfo
@onready var faction_info_label: Label = $TopBar/MarginContainer/TopVBox/TopRow/RegionInfoBox/FactionInfo
@onready var top_right_controls: HBoxContainer = $TopBar/MarginContainer/TopVBox/TopRow/TopRightControls
@onready var hud_settings_button: Button = $TopBar/MarginContainer/TopVBox/TopRow/HUDSettingsButton
@onready var fps_label: Label = $TopBar/MarginContainer/TopVBox/TopRow/FPSPill/FPSLabel
@onready var resources_row: PanelContainer = $TopBar/MarginContainer/TopVBox/ResourcesRow
@onready var resources_label: Label = $TopBar/MarginContainer/TopVBox/ResourcesRow/ResourcesInfo

@onready var game_status_label: Label = $BottomBar/MarginContainer/HBoxContainer/GameStatus
@onready var action_button: Button = $BottomBar/MarginContainer/HBoxContainer/ActionButton

# Speed control UI
var game_speed := 1.0
var speed_buttons := {} # speed_val -> Button (legacy compatibility)
var top_speed_buttons := {} # speed_val -> Button (top-right corner)

# Minimap toggle state
var minimap_visible := false
var minimap_tween: Tween = null
var minimap_toggle_btn: Button = null

# Diplomacy UI (Milestone A1)
var diplomacy_toggle_btn: Button = null
var _diplomacy_status_icons: Dictionary = {} # faction -> Label (top-bar relation icons)
var proposal_popup: Control = null
var _proposal_body_lbl: Label = null
var _active_proposal: Dictionary = {}

# Sidebars & Panels
var left_sidebar: VBoxContainer
var leaderboard_panel: PanelContainer
var leaderboard_vbox: VBoxContainer
var _leaderboard_rows: Dictionary = {} # faction_key -> { hbox, name_lbl, stats_lbl }
var _leaderboard_restore_visible: bool = true # visibility to restore after the diplomacy panel closes

# Country Info Panel
var country_panel: PanelContainer
var cp_name_lbl: Label
var cp_owner_lbl: Label
var cp_troops_lbl: Label
var cp_maint_lbl: Label
var cp_state_maint_lbl: Label
var cp_pop_lbl: Label
var cp_manpower_lbl: Label
var cp_gdp_lbl: Label

# Target Info Panel
var target_panel: PanelContainer
var tp_name_lbl: Label
var tp_owner_lbl: Label
var tp_troops_lbl: Label
var tp_gdp_lbl: Label

# Upgrade controls inside Country Info Panel
var cp_upgrade_vbox: VBoxContainer
var cp_fortify_btn: Button
var cp_industrialize_btn: Button
var cp_mobilize_btn: Button
var current_selected_code: String = ""
# Subnational region code that build actions target (regional buildings).
# Set by Main on click; falls back to the selected country's primary region.
var build_target_code: String = ""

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
var _last_buildings_state: Array = []

const SIDEBAR_LEFT_WIDTH := 244.0
const SIDEBAR_RIGHT_WIDTH := 232.0
const MINIMAP_PANEL_H := 158.0
const MINIMAP_BOTTOM_CLEARANCE := 112.0
const BUILDINGS_BOTTOM_CLEARANCE := 156.0

signal speed_changed(new_speed: float)
signal diplomacy_opened # Milestone A1 — main.gd toggles the Diplomacy panel

func _ready() -> void:
	_setup_speed_control_ui()
	_setup_left_sidebar()
	_setup_leaderboard_ui()
	_setup_country_panel_ui()
	_setup_target_panel_ui()
	_setup_minimap_ui()
	_setup_top_right_controls()
	_setup_buildings_panel_ui()
	_setup_proposal_popup()

	# FPS counter uses the palette success color (no hardcoded green in the scene)
	if fps_label:
		fps_label.add_theme_color_override("font_color", UITheme.COLOR_TEXT_SUCCESS)

	if top_bar:
		top_bar.resized.connect(_relayout_sidebars)
	resized.connect(_on_hud_resized)

	# Initialize the BottomHUD capsule component
	bottom_hud = load("res://ui/bottom_hud.gd").new()
	add_child(bottom_hud)

	# Hide legacy BottomBar layout (kept as data/signal bridge)
	var old_bottom_bar := get_node_or_null("BottomBar")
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
	set_process(false) # Enabled only while minimap is visible

	update_resources_hud()
	_relayout_sidebars()

func _relayout_sidebars() -> void:
	var top_offset := 92.0
	if top_bar:
		top_offset = max(60.0, top_bar.size.y + 12.0)

	if left_sidebar:
		left_sidebar.offset_top = top_offset
	if leaderboard_panel:
		leaderboard_panel.offset_top = top_offset

func _on_hud_resized() -> void:
	_relayout_sidebars()
	if buildings_visible and buildings_panel and (not buildings_tween or not buildings_tween.is_valid()):
		var panel_h := _get_buildings_panel_height()
		buildings_panel.custom_minimum_size = Vector2(540.0, panel_h)
		buildings_panel.offset_top = -BUILDINGS_BOTTOM_CLEARANCE - panel_h
		buildings_panel.offset_bottom = -BUILDINGS_BOTTOM_CLEARANCE

func _get_buildings_panel_height() -> float:
	var top_h := top_bar.size.y if top_bar else 84.0
	var avail: float = max(240.0, size.y - top_h - BUILDINGS_BOTTOM_CLEARANCE - 24.0)
	return clamp(avail, 240.0, 380.0)

func set_fps(fps: int) -> void:
	if fps_label:
		fps_label.text = "%d FPS" % fps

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
	var speed_container := $BottomBar/MarginContainer/HBoxContainer.get_node_or_null("SpeedControls")
	if speed_container:
		speed_container.visible = visible_state
	if top_right_controls:
		top_right_controls.visible = visible_state
	if resources_row:
		resources_row.visible = visible_state
	if bottom_hud:
		bottom_hud.set_speed_controls_visible(visible_state)
	call_deferred("_relayout_sidebars")

func _setup_speed_control_ui() -> void:
	# Kept on hidden BottomBar for compatibility
	var bottom_hbox := $BottomBar/MarginContainer/HBoxContainer
	var speed_container := HBoxContainer.new()
	speed_container.name = "SpeedControls"
	speed_container.add_theme_constant_override("separation", 4)

	var speeds := [
		{"label": "⏸", "value": 0.0},
		{"label": "1×", "value": 1.0},
		{"label": "2×", "value": 2.0},
		{"label": "4×", "value": 4.0}
	]

	for speed in speeds:
		var btn := Button.new()
		btn.text = speed["label"]
		btn.custom_minimum_size = Vector2(36, 30)
		btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		btn.pressed.connect(func(): _set_game_speed(speed["value"]))
		speed_container.add_child(btn)
		speed_buttons[speed["value"]] = btn

	bottom_hbox.add_child(speed_container)
	_update_speed_button_styles()
	set_speed_controls_visible(false)

func _setup_top_right_controls() -> void:
	if not top_right_controls:
		return

	# Populate speed buttons inside TopBar's TopRightControls container
	var speed_defs := [
		{"label": "⏸", "value": 0.0, "tip": "Pause"},
		{"label": "1×", "value": 1.0, "tip": "Normal speed"},
		{"label": "2×", "value": 2.0, "tip": "Fast speed"},
		{"label": "4×", "value": 4.0, "tip": "Max speed"}
	]
	for sp in speed_defs:
		var btn := Button.new()
		btn.text = sp["label"]
		btn.theme_type_variation = &"IconButton"
		btn.custom_minimum_size = Vector2(34, 30)
		btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		btn.add_theme_font_size_override("font_size", UITheme.FONT_BODY)
		btn.tooltip_text = sp["tip"]
		var spv: float = sp["value"]
		btn.pressed.connect(func(): _set_game_speed(spv))
		top_right_controls.add_child(btn)
		top_speed_buttons[sp["value"]] = btn

	var sep := VSeparator.new()
	sep.custom_minimum_size = Vector2(1, 20)
	sep.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	top_right_controls.add_child(sep)

	# Minimap toggle button
	minimap_toggle_btn = Button.new()
	minimap_toggle_btn.name = "MinimapToggleBtn"
	minimap_toggle_btn.theme_type_variation = &"IconButton"
	minimap_toggle_btn.text = "🗺️"
	minimap_toggle_btn.custom_minimum_size = Vector2(34, 30)
	minimap_toggle_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	minimap_toggle_btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	minimap_toggle_btn.add_theme_font_size_override("font_size", 15)
	minimap_toggle_btn.tooltip_text = "Toggle Tactical Minimap"
	minimap_toggle_btn.pressed.connect(toggle_minimap)
	top_right_controls.add_child(minimap_toggle_btn)

	# Diplomacy toggle + per-faction relation icons (Milestone A1)
	diplomacy_toggle_btn = Button.new()
	diplomacy_toggle_btn.name = "DiplomacyToggleBtn"
	diplomacy_toggle_btn.theme_type_variation = &"IconButton"
	diplomacy_toggle_btn.text = "🕊️"
	diplomacy_toggle_btn.custom_minimum_size = Vector2(34, 30)
	diplomacy_toggle_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	diplomacy_toggle_btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	diplomacy_toggle_btn.add_theme_font_size_override("font_size", 15)
	diplomacy_toggle_btn.tooltip_text = "Diplomacy Panel"
	diplomacy_toggle_btn.pressed.connect(func(): diplomacy_opened.emit())
	top_right_controls.add_child(diplomacy_toggle_btn)

	var status_box := HBoxContainer.new()
	status_box.name = "DiplomacyStatusBox"
	status_box.add_theme_constant_override("separation", 4)
	status_box.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	for f in GameState.DIPLOMACY_FACTIONS:
		if f == MultiplayerManager.local_faction:
			continue
		var icon_lbl := Label.new()
		icon_lbl.name = "DiploIcon_" + f
		icon_lbl.add_theme_font_size_override("font_size", UITheme.FONT_SUBHEADING)
		icon_lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		status_box.add_child(icon_lbl)
		_diplomacy_status_icons[f] = icon_lbl
	top_right_controls.add_child(status_box)
	GameRules.diplomacy_status_changed.connect(func(_a, _b, _c): update_diplomacy_status_icons())
	update_diplomacy_status_icons()

	top_right_controls.visible = false
	_update_top_speed_button_styles()

func update_diplomacy_status_icons() -> void:
	# Top-bar relation icons from the local faction's perspective:
	# ⚔ at war, 🤝 allied, 📜 NAP, 😠 hostile, nothing when neutral.
	if _diplomacy_status_icons.is_empty():
		return
	var local: String = MultiplayerManager.local_faction
	for f in _diplomacy_status_icons:
		var lbl: Label = _diplomacy_status_icons[f]
		var st: String = GameState.get_display_status(local, f)
		var icon := ""
		match st:
			"war":
				icon = "⚔"
			"allied":
				icon = "🤝"
			"nap":
				icon = "📜"
			"hostile":
				icon = "😠"
		lbl.text = icon
		lbl.visible = icon != ""
		lbl.tooltip_text = GameState.FACTIONS[f]["name"] + " — " + st.capitalize() + " (their view of you: " + str(int(GameState.get_diplomacy_opinion(f, local))) + ")"

# ─── Diplomacy proposal popup (Milestone A1) ─────────────────────────────────
# Fullscreen scrim + centered modal, shown when an AI faction proposes a pact
# to a human faction. Accept/Decline route through GameRules (or the server
# RPC in multiplayer). Only one popup at a time — the newest proposal wins.

func _setup_proposal_popup() -> void:
	proposal_popup = Control.new()
	proposal_popup.name = "DiplomacyProposalPopup"
	proposal_popup.set_anchors_preset(Control.PRESET_FULL_RECT)
	proposal_popup.mouse_filter = Control.MOUSE_FILTER_STOP
	proposal_popup.z_index = 60
	proposal_popup.visible = false
	add_child(proposal_popup)

	var scrim := ColorRect.new()
	scrim.color = UITheme.COLOR_BG_BACKDROP
	scrim.set_anchors_preset(Control.PRESET_FULL_RECT)
	scrim.mouse_filter = Control.MOUSE_FILTER_STOP
	proposal_popup.add_child(scrim)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	proposal_popup.add_child(center)

	var modal := PanelContainer.new()
	modal.theme_type_variation = &"ModalPanel"
	modal.custom_minimum_size = Vector2(360, 0)
	center.add_child(modal)

	var mvbox := VBoxContainer.new()
	mvbox.add_theme_constant_override("separation", 12)
	modal.add_child(mvbox)

	var title := Label.new()
	title.text = "Diplomatic Proposal"
	title.theme_type_variation = &"HeadingLabel"
	mvbox.add_child(title)

	_proposal_body_lbl = Label.new()
	_proposal_body_lbl.theme_type_variation = &"MutedLabel"
	_proposal_body_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_proposal_body_lbl.custom_minimum_size = Vector2(320, 0)
	mvbox.add_child(_proposal_body_lbl)

	var btn_row := HBoxContainer.new()
	btn_row.add_theme_constant_override("separation", 8)
	btn_row.alignment = BoxContainer.ALIGNMENT_CENTER
	mvbox.add_child(btn_row)

	var accept_btn := Button.new()
	accept_btn.text = "Accept"
	accept_btn.theme_type_variation = &"AccentButton"
	accept_btn.pressed.connect(_on_proposal_accept)
	btn_row.add_child(accept_btn)

	var decline_btn := Button.new()
	decline_btn.text = "Decline"
	decline_btn.theme_type_variation = &"DangerButton"
	decline_btn.pressed.connect(_on_proposal_decline)
	btn_row.add_child(decline_btn)

	GameRules.diplomacy_proposal_received.connect(_on_diplomacy_proposal_received)

func _on_diplomacy_proposal_received(proposal: Dictionary) -> void:
	if proposal.get("to", "") != MultiplayerManager.local_faction:
		return
	_active_proposal = proposal
	var from_name: String = GameState.FACTIONS[proposal["from"]]["name"]
	var body := ""
	match proposal["type"]:
		"nap":
			body = from_name + " proposes a Non-Aggression Pact with you. They will not attack you while it holds."
		"alliance":
			body = from_name + " proposes a full Alliance. Attacking either member declares war on both."
		"trade":
			body = from_name + " proposes a Trade Deal. Both sides gain +money income until war or sanctions."
		"peace":
			body = from_name + " proposes a White Peace. The war ends immediately — no territory changes, and relations return to Neutral."
	_proposal_body_lbl.text = body
	SoundManager.play_synth_beep(440.0, 0.08, 0.0, "sine")
	proposal_popup.show()

func _on_proposal_accept() -> void:
	_respond_to_active_proposal(true)

func _on_proposal_decline() -> void:
	_respond_to_active_proposal(false)

func _respond_to_active_proposal(accept: bool) -> void:
	var proposal_id := int(_active_proposal.get("id", 0))
	proposal_popup.hide()
	_active_proposal = {}
	if MultiplayerManager.is_multiplayer_active and not MultiplayerManager.is_server:
		MultiplayerManager.rpc_id(1, "server_request_diplomacy_action", "respond_proposal", "", 0.0, {"id": proposal_id, "accept": accept})
		return
	var err := GameRules.respond_to_proposal(proposal_id, accept)
	if err != "":
		set_status_text(err)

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
		var btn: Button = speed_buttons[speed_val]
		btn.theme_type_variation = &"SlotActiveButton" if speed_val == game_speed else &"IconButton"
	_update_top_speed_button_styles()
	if bottom_hud:
		bottom_hud.update_hud(current_selected_code, game_speed, GameState.current_phase)

func _update_top_speed_button_styles() -> void:
	for speed_val in top_speed_buttons.keys():
		var btn: Button = top_speed_buttons[speed_val]
		btn.theme_type_variation = &"SlotActiveButton" if speed_val == game_speed else &"IconButton"

func _setup_left_sidebar() -> void:
	left_sidebar = VBoxContainer.new()
	left_sidebar.name = "LeftSidebar"
	left_sidebar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	left_sidebar.add_theme_constant_override("separation", 10)
	add_child(left_sidebar)

	left_sidebar.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT, Control.PRESET_MODE_MINSIZE, 0)
	left_sidebar.grow_horizontal = Control.GROW_DIRECTION_END
	left_sidebar.grow_vertical = Control.GROW_DIRECTION_END
	left_sidebar.offset_left = 14
	left_sidebar.offset_right = 14 + SIDEBAR_LEFT_WIDTH
	left_sidebar.offset_top = 92

func _setup_leaderboard_ui() -> void:
	leaderboard_panel = PanelContainer.new()
	leaderboard_panel.name = "LeaderboardPanel"
	leaderboard_panel.theme_type_variation = &"GlassPanel"
	add_child(leaderboard_panel)

	leaderboard_panel.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT, Control.PRESET_MODE_MINSIZE, 0)
	leaderboard_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	leaderboard_panel.grow_vertical = Control.GROW_DIRECTION_END

	leaderboard_panel.offset_left = -(14 + SIDEBAR_RIGHT_WIDTH)
	leaderboard_panel.offset_right = -14
	leaderboard_panel.offset_top = 92

	leaderboard_vbox = VBoxContainer.new()
	leaderboard_vbox.add_theme_constant_override("separation", 6)
	leaderboard_panel.add_child(leaderboard_vbox)

	var title := Label.new()
	title.text = "FACTION LEADERBOARD"
	title.theme_type_variation = &"SectionLabel"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	leaderboard_vbox.add_child(title)

	var hs := HSeparator.new()
	leaderboard_vbox.add_child(hs)

	for f_key in GameState.FACTIONS.keys():
		var hbox := HBoxContainer.new()
		hbox.add_theme_constant_override("separation", 10)

		var name_lbl := Label.new()
		name_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		name_lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		name_lbl.clip_text = true
		name_lbl.add_theme_font_size_override("font_size", UITheme.FONT_BODY)
		hbox.add_child(name_lbl)

		var stats_lbl := Label.new()
		stats_lbl.add_theme_font_size_override("font_size", UITheme.FONT_SMALL)
		stats_lbl.add_theme_color_override("font_color", UITheme.COLOR_TEXT_PRIMARY)
		hbox.add_child(stats_lbl)

		leaderboard_vbox.add_child(hbox)
		_leaderboard_rows[f_key] = {
			"hbox": hbox,
			"name_lbl": name_lbl,
			"stats_lbl": stats_lbl
		}

	update_leaderboard()

# The diplomacy panel occupies the same right-side space as the leaderboard;
# hide the leaderboard while it is open so the two texts do not bleed through,
# and restore whatever its previous visibility was when it closes.
func set_leaderboard_obscured(obscured: bool) -> void:
	if leaderboard_panel == null:
		return
	if obscured:
		_leaderboard_restore_visible = leaderboard_panel.visible
		leaderboard_panel.visible = false
	else:
		leaderboard_panel.visible = _leaderboard_restore_visible

func update_leaderboard() -> void:
	if not leaderboard_vbox:
		return
	var stats := {}
	for f_key in GameState.FACTIONS.keys():
		stats[f_key] = {
			"troops": 0,
			"countries": 0,
			"color": GameState.FACTIONS[f_key]["color"],
			"name": GameState.FACTIONS[f_key]["name"]
		}

	for code in GameState.countries.keys():
		var c: Dictionary = GameState.countries[code]
		var country_owner: String = c["owner"]
		if stats.has(country_owner):
			stats[country_owner]["troops"] += c["army_strength"]
			stats[country_owner]["countries"] += 1

	var sorted_factions := stats.keys()
	sorted_factions.sort_custom(func(a, b):
		if a == "neutral": return false
		if b == "neutral": return true
		return stats[a]["troops"] > stats[b]["troops"]
	)

	var child_idx := 2
	for f_key in sorted_factions:
		var f_data: Dictionary = stats[f_key]
		var row: Dictionary = _leaderboard_rows.get(f_key, {})
		if row.is_empty():
			continue
		var hbox: HBoxContainer = row["hbox"]
		if f_key == "neutral" and f_data["countries"] == 0:
			hbox.hide()
			continue
		hbox.show()
		var name_lbl: Label = row["name_lbl"]
		name_lbl.text = f_data["name"]
		name_lbl.add_theme_color_override("font_color", f_data["color"])
		var stats_lbl: Label = row["stats_lbl"]
		stats_lbl.text = "%d reg | %d tr" % [int(f_data["countries"]), int(f_data["troops"])]
		leaderboard_vbox.move_child(hbox, child_idx)
		child_idx += 1

func update_hud(last_hovered_country: String, selected_countries: Array[String], current_phase: String, hovered_subnational: String = "", pending_target: String = "", build_target = null) -> void:
	update_resources_hud()

	# Main passes the regional build target explicitly; internal refreshes omit it (null)
	# so the current target is preserved across in-HUD rebuilds.
	if build_target != null:
		build_target_code = str(build_target)

	var is_playing_phase := (current_phase == "playing" or current_phase == "waiting_for_first_move")
	if resources_row:
		resources_row.visible = is_playing_phase

	var target_code := ""
	if not selected_countries.is_empty():
		target_code = selected_countries[0]
	elif last_hovered_country != "":
		target_code = last_hovered_country

	# 1. Update main Country Profile Panel (Selected/Hovered)
	if selected_countries.size() > 1:
		var total_troops := 0
		var total_pop := 0.0
		var total_manpower := 0.0
		var total_manpower_max := 0.0
		var player_money: float = GameState.faction_stockpiles[MultiplayerManager.local_faction]["money"]

		for code in selected_countries:
			if GameState.countries.has(code):
				var c: Dictionary = GameState.countries[code]
				total_troops += int(c["army_strength"])
				total_pop += c.get("population", 0.0)
				total_manpower += float(c.get("manpower", 0.0))
				total_manpower_max += float(c.get("manpower_max", 0.0))

		country_info_label.text = "Combined Forces (%d Regions)" % selected_countries.size()
		faction_info_label.text = "Total Troops: %d | Faction Money: $%d" % [total_troops, int(player_money)]

		if country_panel:
			cp_name_lbl.text = "Combined Forces (%d regions)" % selected_countries.size()
			cp_owner_lbl.text = "Owner: " + GameState.FACTIONS[MultiplayerManager.local_faction]["name"]
			cp_owner_lbl.add_theme_color_override("font_color", GameState.FACTIONS[MultiplayerManager.local_faction]["color"])
			cp_troops_lbl.text = "Forces: %d reg" % total_troops
			var maintenance_rate := 0.05
			var state_maint_rate := 0.20
			if GameRules:
				maintenance_rate = GameRules.TROOP_MAINTENANCE_COST / GameRules.GROWTH_INTERVAL
				if "STATE_MAINTENANCE_COST" in GameRules:
					state_maint_rate = GameRules.STATE_MAINTENANCE_COST / GameRules.GROWTH_INTERVAL
			var total_maint := total_troops * maintenance_rate
			var total_state_maint := selected_countries.size() * state_maint_rate
			cp_maint_lbl.text = "Troop Maint: -$%.2f/s" % total_maint
			cp_state_maint_lbl.text = "State Maint: -$%.2f/s" % total_state_maint
			cp_pop_lbl.text = "Population: " + _format_population(total_pop)
			cp_manpower_lbl.text = "Manpower: " + _format_population(total_manpower) + " / " + _format_population(total_manpower_max)
			cp_gdp_lbl.text = "Treasury: $%d" % int(player_money)

			if cp_upgrade_vbox:
				cp_upgrade_vbox.hide()

			country_panel.show()
	elif target_code != "" and GameState.countries.has(target_code):
		var c: Dictionary = GameState.countries[target_code]
		var f: Dictionary = GameState.FACTIONS[c["owner"]]
		var local_f := MultiplayerManager.local_faction
		var is_target_visible := GameRules.is_country_visible(target_code, local_f)

		var displayName: String = c["name"]
		if hovered_subnational != "" and GameState.subnational_regions.has(hovered_subnational):
			displayName = GameState.subnational_regions[hovered_subnational]["name"]

		country_info_label.text = displayName + " (" + target_code + ")"

		var cooldown_text := ""
		if GameRules.is_on_cooldown(target_code):
			cooldown_text = " (Cooldown: %.1fs)" % GameRules.get_cooldown_time(target_code)

		var mult := GameRules.get_defense_multiplier(target_code)
		var defense_text := ""
		if mult > 1.0:
			if mult >= GameRules.ENTRENCHED_DEFENSE_MULTIPLIER:
				defense_text = " | 🛡️ Defense: %.1fx (Entrenched)" % mult
			else:
				defense_text = " | Defense: %.1fx" % mult

		if is_target_visible:
			faction_info_label.text = "Owner: " + f["name"] + " | Troops: " + str(c["army_strength"]) + defense_text + cooldown_text
		else:
			faction_info_label.text = "Owner: " + f["name"] + " | Troops: ??? (Fog of War)" + cooldown_text

		if not selected_countries.is_empty() and target_code != "" and not selected_countries.has(target_code):
			var first_selected := selected_countries[0]
			if GameRules.are_neighbors(first_selected, target_code):
				if GameRules.is_on_cooldown(first_selected):
					game_status_label.text = "Source region " + GameState.countries[first_selected]["name"] + " is on cooldown!"
				else:
					game_status_label.text = "Click to launch attack/reinforce from selected regions!"

		if country_panel:
			cp_name_lbl.text = "Region: " + displayName + " (" + target_code + ")"
			cp_owner_lbl.text = "Owner: " + f["name"]
			cp_owner_lbl.add_theme_color_override("font_color", f["color"])

			if is_target_visible:
				cp_troops_lbl.text = "Forces: %d reg" % int(c["army_strength"])
			else:
				cp_troops_lbl.text = "Forces: ??? (Fog of War)"

			var owner_key: String = c["owner"]
			var country_maint := 0.0
			var country_state_maint := 0.0
			if owner_key != "neutral" and is_target_visible:
				var maintenance_rate := 0.05
				var state_maint_rate := 0.20
				if GameRules:
					maintenance_rate = GameRules.TROOP_MAINTENANCE_COST / GameRules.GROWTH_INTERVAL
					if "STATE_MAINTENANCE_COST" in GameRules:
						state_maint_rate = GameRules.STATE_MAINTENANCE_COST / GameRules.GROWTH_INTERVAL
				country_maint = int(c["army_strength"]) * maintenance_rate
				country_state_maint = state_maint_rate
			cp_maint_lbl.text = ("Troop Maint: -$%.2f/s" % country_maint) if country_maint > 0.0 else "Troop Maint: $0.00/s"
			cp_state_maint_lbl.text = ("State Maint: -$%.2f/s" % country_state_maint) if country_state_maint > 0.0 else "State Maint: $0.00/s"

			var pop_val: float = c.get("population", 0.0)
			var faction_money: float = GameState.faction_stockpiles[owner_key]["money"]
			cp_pop_lbl.text = "Population: " + _format_population(pop_val)
			if is_target_visible:
				var manpower_val := float(c.get("manpower", 0.0))
				var manpower_max := float(c.get("manpower_max", 0.0))
				cp_manpower_lbl.text = "Manpower: " + _format_population(manpower_val) + " / " + _format_population(manpower_max)
				cp_gdp_lbl.text = "Treasury: $%d" % int(faction_money)
			else:
				cp_manpower_lbl.text = "Manpower: ??? (Intel Needed)"
				cp_gdp_lbl.text = "Treasury: ??? (Intel Needed)"

			if cp_upgrade_vbox:
				if c["owner"] == MultiplayerManager.local_faction:
					cp_upgrade_vbox.show()
					current_selected_code = target_code

					# Buildings are regional: show the targeted region's facility levels when it
					# belongs to this country, otherwise the country-wide aggregate across regions.
					var agg: Dictionary = GameState.get_country_building_levels(target_code)
					var fort_lvl: float = agg.get("fortification", 0.0)
					var ind_lvl: float = agg.get("industrial", 0.0)
					var bt_parent := ""
					if build_target_code != "" and GameState.subnational_regions.has(build_target_code):
						bt_parent = GameState.subnational_regions[build_target_code].get("parent_country", "")
					if bt_parent == target_code:
						fort_lvl = GameState.get_region_building_level(build_target_code, "fortification")
						ind_lvl = GameState.get_region_building_level(build_target_code, "industrial")

					cp_fortify_btn.text = "🛡️ Fortify Lvl %d ($150, 50 Fe)" % int(fort_lvl)
					if fort_lvl >= 4.0:
						cp_fortify_btn.text = "🛡️ Fortify (Max Level)"

					cp_industrialize_btn.text = "🏭 Industrialize Lvl %d ($200, 50 C, 50 Fe)" % int(ind_lvl)

					var stock: Dictionary = GameState.faction_stockpiles[MultiplayerManager.local_faction]
					var mob_cost := GameRules.get_mobilize_cost(MultiplayerManager.local_faction)
					var mob_mp := GameRules.get_mobilize_manpower_cost()
					var mob_check := GameRules.can_mobilize_country(target_code, MultiplayerManager.local_faction)
					cp_mobilize_btn.text = "⚔️ Mobilize ($%d, %s MP)" % [mob_cost, _format_population(mob_mp)]
					cp_mobilize_btn.tooltip_text = "Call up reserve units. Costs $%d Money and %s Manpower. Instantly adds +%d troops." % [mob_cost, _format_population(mob_mp), GameRules.MOBILIZE_TROOPS]
					if not mob_check["ok"]:
						cp_mobilize_btn.tooltip_text += " (" + str(mob_check["reason"]) + ")"

					cp_fortify_btn.disabled = (fort_lvl >= 4.0 or stock["money"] < 150.0 or stock["iron"] < 50.0)
					cp_industrialize_btn.disabled = (stock["money"] < 200.0 or stock["coal"] < 50.0 or stock["iron"] < 50.0)
					cp_mobilize_btn.disabled = not bool(mob_check["ok"])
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
			faction_info_label.text = "Hover or click a territory on the globe"

		current_selected_code = ""
		if country_panel:
			country_panel.hide()

	# 2. Update secondary Target Info Panel (stacked cleanly below CountryInfoPanel in LeftSidebar)
	if target_panel:
		if pending_target != "" and GameState.countries.has(pending_target) and not selected_countries.has(pending_target):
			var tc: Dictionary = GameState.countries[pending_target]
			var tf: Dictionary = GameState.FACTIONS[tc["owner"]]
			var local_f := MultiplayerManager.local_faction
			var is_pending_visible := GameRules.is_country_visible(pending_target, local_f)

			tp_name_lbl.text = "Region: " + tc["name"] + " (" + pending_target + ")"
			tp_owner_lbl.text = "Owner: " + tf["name"]
			tp_owner_lbl.add_theme_color_override("font_color", tf["color"])

			if is_pending_visible:
				var tfaction_money: float = GameState.faction_stockpiles[tc["owner"]]["money"]
				tp_troops_lbl.text = "Forces: %d reg" % int(tc["army_strength"])
				tp_gdp_lbl.text = "Treasury: $%d" % int(tfaction_money)
			else:
				tp_troops_lbl.text = "Forces: ??? (Fog of War)"
				tp_gdp_lbl.text = "Treasury: ??? (Intel Needed)"

			target_panel.show()
		else:
			target_panel.hide()

	if bottom_hud:
		var selected_code := ""
		if not selected_countries.is_empty():
			selected_code = selected_countries[0]
		bottom_hud.update_hud(selected_code, game_speed, current_phase)

	if buildings_visible:
		update_buildings_menu(true)

func _setup_country_panel_ui() -> void:
	country_panel = PanelContainer.new()
	country_panel.name = "CountryInfoPanel"
	country_panel.theme_type_variation = &"GlassPanel"
	country_panel.custom_minimum_size = Vector2(SIDEBAR_LEFT_WIDTH, 0)
	left_sidebar.add_child(country_panel)

	var country_panel_vbox := VBoxContainer.new()
	country_panel_vbox.add_theme_constant_override("separation", 4)
	country_panel.add_child(country_panel_vbox)

	var title := Label.new()
	title.text = "REGIONAL PROFILE"
	title.theme_type_variation = &"SectionLabel"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	country_panel_vbox.add_child(title)

	country_panel_vbox.add_child(HSeparator.new())

	cp_name_lbl = Label.new()
	cp_name_lbl.text = "Region: ---"
	cp_name_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	country_panel_vbox.add_child(cp_name_lbl)

	cp_owner_lbl = Label.new()
	cp_owner_lbl.text = "Owner: ---"
	country_panel_vbox.add_child(cp_owner_lbl)

	cp_troops_lbl = Label.new()
	cp_troops_lbl.text = "Forces: ---"
	country_panel_vbox.add_child(cp_troops_lbl)

	cp_maint_lbl = Label.new()
	cp_maint_lbl.text = "Maintenance: ---"
	cp_maint_lbl.add_theme_font_size_override("font_size", UITheme.FONT_SMALL)
	cp_maint_lbl.add_theme_color_override("font_color", UITheme.COLOR_TEXT_SECONDARY)
	country_panel_vbox.add_child(cp_maint_lbl)

	cp_state_maint_lbl = Label.new()
	cp_state_maint_lbl.text = "State Maint: ---"
	cp_state_maint_lbl.add_theme_font_size_override("font_size", UITheme.FONT_SMALL)
	cp_state_maint_lbl.add_theme_color_override("font_color", UITheme.COLOR_TEXT_SECONDARY)
	country_panel_vbox.add_child(cp_state_maint_lbl)

	cp_pop_lbl = Label.new()
	cp_pop_lbl.text = "Population: ---"
	cp_pop_lbl.add_theme_font_size_override("font_size", UITheme.FONT_SMALL)
	country_panel_vbox.add_child(cp_pop_lbl)

	cp_manpower_lbl = Label.new()
	cp_manpower_lbl.text = "Manpower: ---"
	cp_manpower_lbl.add_theme_font_size_override("font_size", UITheme.FONT_SMALL)
	cp_manpower_lbl.add_theme_color_override("font_color", UITheme.COLOR_TEXT_SECONDARY)
	country_panel_vbox.add_child(cp_manpower_lbl)

	cp_gdp_lbl = Label.new()
	cp_gdp_lbl.text = "Treasury: ---"
	cp_gdp_lbl.add_theme_font_size_override("font_size", UITheme.FONT_SMALL)
	country_panel_vbox.add_child(cp_gdp_lbl)

	# Dynamic Upgrade Actions Section
	cp_upgrade_vbox = VBoxContainer.new()
	cp_upgrade_vbox.name = "UpgradeActions"
	cp_upgrade_vbox.add_theme_constant_override("separation", 4)
	country_panel_vbox.add_child(cp_upgrade_vbox)

	var sp := Control.new()
	sp.custom_minimum_size = Vector2(0, 3)
	cp_upgrade_vbox.add_child(sp)

	var act_title := Label.new()
	act_title.text = "REGIONAL ACTIONS"
	act_title.theme_type_variation = &"SectionLabel"
	act_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	cp_upgrade_vbox.add_child(act_title)

	cp_upgrade_vbox.add_child(HSeparator.new())

	cp_fortify_btn = Button.new()
	cp_fortify_btn.text = "🛡️ Fortify ($150, 50 Fe)"
	cp_fortify_btn.tooltip_text = "Build fortifications. Costs $150 Money and 50 Iron. Increases defense multiplier by +0.5."
	cp_fortify_btn.add_theme_font_size_override("font_size", UITheme.FONT_SMALL)
	cp_fortify_btn.clip_text = true
	cp_fortify_btn.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	cp_fortify_btn.pressed.connect(_on_fortify_pressed)
	cp_upgrade_vbox.add_child(cp_fortify_btn)

	cp_industrialize_btn = Button.new()
	cp_industrialize_btn.text = "🏭 Industrialize ($200, 50 C, 50 Fe)"
	cp_industrialize_btn.tooltip_text = "Develop regional industries. Costs $200 Money, 50 Coal, and 50 Iron. Boosts resource production rates by +50%."
	cp_industrialize_btn.add_theme_font_size_override("font_size", UITheme.FONT_SMALL)
	cp_industrialize_btn.clip_text = true
	cp_industrialize_btn.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	cp_industrialize_btn.pressed.connect(_on_industrialize_pressed)
	cp_upgrade_vbox.add_child(cp_industrialize_btn)

	cp_mobilize_btn = Button.new()
	cp_mobilize_btn.text = "⚔️ Mobilize ($50)"
	cp_mobilize_btn.tooltip_text = "Call up reserve units. Costs dynamic Money. Instantly adds +10 troops."
	cp_mobilize_btn.add_theme_font_size_override("font_size", UITheme.FONT_SMALL)
	cp_mobilize_btn.clip_text = true
	cp_mobilize_btn.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	cp_mobilize_btn.pressed.connect(_on_mobilize_pressed)
	cp_upgrade_vbox.add_child(cp_mobilize_btn)

	country_panel.hide()

func _setup_target_panel_ui() -> void:
	target_panel = PanelContainer.new()
	target_panel.name = "TargetInfoPanel"
	target_panel.theme_type_variation = &"DangerPanel"
	target_panel.custom_minimum_size = Vector2(SIDEBAR_LEFT_WIDTH, 0)
	left_sidebar.add_child(target_panel)

	var target_panel_vbox := VBoxContainer.new()
	target_panel_vbox.add_theme_constant_override("separation", 4)
	target_panel.add_child(target_panel_vbox)

	var title := Label.new()
	title.text = "🎯 TARGET REGION"
	title.theme_type_variation = &"DangerLabel"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	target_panel_vbox.add_child(title)

	target_panel_vbox.add_child(HSeparator.new())

	tp_name_lbl = Label.new()
	tp_name_lbl.text = "Region: ---"
	tp_name_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	target_panel_vbox.add_child(tp_name_lbl)

	tp_owner_lbl = Label.new()
	tp_owner_lbl.text = "Owner: ---"
	target_panel_vbox.add_child(tp_owner_lbl)

	tp_troops_lbl = Label.new()
	tp_troops_lbl.text = "Forces: ---"
	target_panel_vbox.add_child(tp_troops_lbl)

	tp_gdp_lbl = Label.new()
	tp_gdp_lbl.text = "Treasury: ---"
	tp_gdp_lbl.add_theme_font_size_override("font_size", UITheme.FONT_SMALL)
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
	minimap_panel.theme_type_variation = &"GlassPanel"
	add_child(minimap_panel)

	# Anchor to bottom-right, positioned right of BottomHUD and above the bottom edge
	minimap_panel.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT, Control.PRESET_MODE_MINSIZE, 0)
	minimap_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	minimap_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN

	minimap_panel.offset_left = -264
	minimap_panel.offset_right = -14
	minimap_panel.offset_top = 0
	minimap_panel.offset_bottom = MINIMAP_PANEL_H
	minimap_panel.hide()

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 4)
	minimap_panel.add_child(vbox)

	var title := Label.new()
	title.text = "TACTICAL MONITOR"
	title.theme_type_variation = &"SectionLabel"
	title.add_theme_font_size_override("font_size", UITheme.FONT_TINY)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox.add_child(title)

	minimap_rect = TextureRect.new()
	minimap_rect.custom_minimum_size = Vector2(226, 113)
	minimap_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	minimap_rect.stretch_mode = TextureRect.STRETCH_SCALE
	minimap_rect.mouse_filter = Control.MOUSE_FILTER_STOP
	minimap_rect.gui_input.connect(_on_minimap_gui_input)

	var main_node := get_parent().get_parent()
	var viewport := main_node.get_node_or_null("MapViewport")
	if viewport:
		minimap_rect.texture = viewport.get_texture()

	vbox.add_child(minimap_rect)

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

	if minimap_tween and minimap_tween.is_valid():
		minimap_tween.kill()

	var visible_top := -MINIMAP_BOTTOM_CLEARANCE - MINIMAP_PANEL_H
	var hidden_top := 0.0

	minimap_tween = create_tween()
	minimap_tween.set_trans(Tween.TRANS_CUBIC)
	minimap_tween.set_ease(Tween.EASE_OUT)

	if minimap_visible:
		set_process(true)
		minimap_panel.offset_top = hidden_top
		minimap_panel.offset_bottom = hidden_top + MINIMAP_PANEL_H
		minimap_panel.show()
		_update_minimap_indicator()
		minimap_tween.tween_property(minimap_panel, "offset_top", visible_top, 0.35)
		minimap_tween.parallel().tween_property(minimap_panel, "offset_bottom", visible_top + MINIMAP_PANEL_H, 0.35)
	else:
		set_process(false)
		minimap_tween.tween_property(minimap_panel, "offset_top", hidden_top, 0.3)
		minimap_tween.parallel().tween_property(minimap_panel, "offset_bottom", hidden_top + MINIMAP_PANEL_H, 0.3)
		minimap_tween.tween_callback(minimap_panel.hide)

	if minimap_toggle_btn:
		minimap_toggle_btn.theme_type_variation = &"SlotActiveButton" if minimap_visible else &"IconButton"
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
	var rect_size := minimap_rect.size
	if rect_size.x <= 0.0 or rect_size.y <= 0.0:
		return

	var mx := clampf(local_pos.x, 0.0, rect_size.x)
	var my := clampf(local_pos.y, 0.0, rect_size.y)

	var u := mx / rect_size.x
	var v := my / rect_size.y

	var lon := u * 360.0 - 180.0
	var lat := 90.0 - v * 180.0

	var main_node := get_parent().get_parent()
	if main_node:
		if main_node.has_method("is_2d_plan_active") and main_node.is_2d_plan_active() and main_node.vector_map_2d:
			main_node.vector_map_2d.focus_on_lon_lat(lon, lat)
		var camera_ctrl := main_node.get_node_or_null("CameraGimbalY")
		if camera_ctrl:
			var target_ry := deg_to_rad(lon)
			var target_rx := -deg_to_rad(lat)
			camera_ctrl.target_rotation_y = wrapf(target_ry, -PI, PI)
			camera_ctrl.target_rotation_x = clamp(target_rx, -PI / 2.5, PI / 2.5)

func _update_minimap_indicator() -> void:
	if not minimap_visible or not minimap_rect or not minimap_indicator:
		return

	var main_node := get_parent().get_parent()
	if not main_node:
		return

	var lon := 0.0
	var lat := 0.0
	if main_node.has_method("is_2d_plan_active") and main_node.is_2d_plan_active() and main_node.vector_map_2d:
		var center_ll: Vector2 = main_node.vector_map_2d.get_center_lon_lat()
		lon = center_ll.x
		lat = center_ll.y
	else:
		var camera_ctrl := main_node.get_node_or_null("CameraGimbalY")
		if not camera_ctrl:
			return
		var ry := wrapf(camera_ctrl.rotation.y, -PI, PI)
		var rx: float = camera_ctrl.camera_gimbal_x.rotation.x
		lon = rad_to_deg(ry)
		lat = rad_to_deg(-rx)

	var u := clampf((lon + 180.0) / 360.0, 0.0, 1.0)
	var v := clampf((90.0 - lat) / 180.0, 0.0, 1.0)

	var rect_size := minimap_rect.size
	var indicator_pos := Vector2(u * rect_size.x, v * rect_size.y)
	minimap_indicator.position = indicator_pos - minimap_indicator.size / 2.0

func update_resources_hud() -> void:
	if not resources_label:
		return
	var stock: Dictionary = GameState.faction_stockpiles[MultiplayerManager.local_faction]
	var inc: Dictionary = GameState.faction_incomes[MultiplayerManager.local_faction]

	var faction := MultiplayerManager.local_faction
	resources_label.text = "💰 Treasury: $%d (+%.1f/s)   •   🪨 Iron: %.1f (+%.1f/s)   •   🪵 Coal: %.1f (+%.1f/s)   •   🛢️ Oil: %.1f (+%.1f/s)   •   👥 Manpower: %s / %s" % [
		int(stock["money"]), inc["money"],
		stock["iron"], inc["iron"],
		stock["coal"], inc["coal"],
		stock["oil"], inc["oil"],
		_format_population(GameState.faction_manpower.get(faction, 0.0)),
		_format_population(GameState.faction_manpower_max.get(faction, 0.0))
	]

# Resolves the subnational region a build action should target:
# the explicit build target set by Main, or the selected country's primary region.
func _resolve_build_target_code() -> String:
	if build_target_code != "" and GameState.subnational_regions.has(build_target_code):
		return build_target_code
	if current_selected_code != "" and GameState.countries.has(current_selected_code):
		return GameState.resolve_build_target(current_selected_code)
	return ""

# Returns { region, region_data, country_code, country } for the resolved build target, or {} if invalid.
func _get_build_target_context() -> Dictionary:
	var region_code := _resolve_build_target_code()
	if region_code == "":
		return {}
	var region_data: Dictionary = GameState.subnational_regions[region_code]
	var parent_code: String = region_data.get("parent_country", "")
	if not GameState.countries.has(parent_code):
		return {}
	return {
		"region": region_code,
		"region_data": region_data,
		"country_code": parent_code,
		"country": GameState.countries[parent_code]
	}

func _on_fortify_pressed() -> void:
	var ctx := _get_build_target_context()
	if ctx.is_empty():
		return
	var region_code: String = ctx["region"]
	var country: Dictionary = ctx["country"]
	if country["owner"] != MultiplayerManager.local_faction:
		return

	if MultiplayerManager.is_multiplayer_active:
		MultiplayerManager.rpc_id(1, "server_request_economic_action", "fortify", region_code)
		return

	var stock: Dictionary = GameState.faction_stockpiles[MultiplayerManager.local_faction]
	if stock["money"] < 150.0 or stock["iron"] < 50.0:
		return
	if GameState.get_region_building_level(region_code, "fortification") >= 4.0:
		return

	stock["money"] -= 150.0
	stock["iron"] -= 50.0
	GameState.increment_region_building(region_code, "fortification")

	var lvl := int(GameState.get_region_building_level(region_code, "fortification"))
	SoundManager.play_capture_sound()
	var main := get_tree().current_scene
	if main and main.has_method("spawn_floating_text"):
		main.spawn_floating_text(ctx["country_code"], "🛡️ Fortified Lvl %d" % lvl, UITheme.COLOR_FEEDBACK_REINFORCE)
	if main and main.has_method("on_building_constructed"):
		main.on_building_constructed(region_code)
	update_hud("", [ctx["country_code"]], GameState.current_phase)

func _on_industrialize_pressed() -> void:
	var ctx := _get_build_target_context()
	if ctx.is_empty():
		return
	var region_code: String = ctx["region"]
	var country: Dictionary = ctx["country"]
	if country["owner"] != MultiplayerManager.local_faction:
		return

	if MultiplayerManager.is_multiplayer_active:
		MultiplayerManager.rpc_id(1, "server_request_economic_action", "industrialize", region_code)
		return

	var stock: Dictionary = GameState.faction_stockpiles[MultiplayerManager.local_faction]
	if stock["money"] < 200.0 or stock["coal"] < 50.0 or stock["iron"] < 50.0:
		return

	stock["money"] -= 200.0
	stock["coal"] -= 50.0
	stock["iron"] -= 50.0
	GameState.increment_region_building(region_code, "industrial")

	SoundManager.play_capture_sound()
	var main := get_tree().current_scene
	if main and main.has_method("spawn_floating_text"):
		main.spawn_floating_text(ctx["country_code"], "🏭 Factory Built", UITheme.COLOR_FEEDBACK_BUILD)
	if main and main.has_method("on_building_constructed"):
		main.on_building_constructed(region_code)
	update_hud("", [ctx["country_code"]], GameState.current_phase)

func _on_mobilize_pressed() -> void:
	var ctx := _get_build_target_context()
	if ctx.is_empty():
		return
	var country_code: String = ctx["country_code"]
	var country: Dictionary = ctx["country"]
	if country["owner"] != MultiplayerManager.local_faction:
		return

	if MultiplayerManager.is_multiplayer_active:
		MultiplayerManager.rpc_id(1, "server_request_economic_action", "mobilize", country_code)
		return

	var result := GameRules.mobilize_country(country_code, MultiplayerManager.local_faction)
	if not result["ok"]:
		set_status_text("Cannot mobilize: " + str(result["reason"]))
		return

	var main := get_tree().current_scene
	if main and main.has_method("update_country_label"):
		main.update_country_label(country_code)

	SoundManager.play_capture_sound()
	if main and main.has_method("spawn_floating_text"):
		main.spawn_floating_text(country_code, "+%d Troops" % int(result["troops_added"]), UITheme.COLOR_FEEDBACK_GAIN)
	update_hud("", [country_code], GameState.current_phase)

func _on_radar_pressed() -> void:
	var ctx := _get_build_target_context()
	if ctx.is_empty():
		return
	var region_code: String = ctx["region"]
	var country: Dictionary = ctx["country"]
	if country["owner"] != MultiplayerManager.local_faction:
		return

	if MultiplayerManager.is_multiplayer_active:
		MultiplayerManager.rpc_id(1, "server_request_economic_action", "radar", region_code)
		return

	var stock: Dictionary = GameState.faction_stockpiles[MultiplayerManager.local_faction]
	if GameState.get_region_building_level(region_code, "radar") >= 2.0 or stock["money"] < 120.0 or stock["iron"] < 30.0 or stock["oil"] < 30.0:
		return

	stock["money"] -= 120.0
	stock["iron"] -= 30.0
	stock["oil"] -= 30.0
	GameState.increment_region_building(region_code, "radar")

	SoundManager.play_capture_sound()
	var main := get_tree().current_scene
	if main:
		if main.has_method("spawn_floating_text"):
			main.spawn_floating_text(ctx["country_code"], "📡 Radar Lvl %d" % int(GameState.get_region_building_level(region_code, "radar")), UITheme.COLOR_FEEDBACK_TECH)
		if main.has_method("update_all_country_labels"):
			main.update_all_country_labels()
		if main.has_method("on_building_constructed"):
			main.on_building_constructed(region_code)
	update_hud("", [ctx["country_code"]], GameState.current_phase)

func _on_supply_depot_pressed() -> void:
	var ctx := _get_build_target_context()
	if ctx.is_empty():
		return
	var region_code: String = ctx["region"]
	var country: Dictionary = ctx["country"]
	if country["owner"] != MultiplayerManager.local_faction:
		return

	if MultiplayerManager.is_multiplayer_active:
		MultiplayerManager.rpc_id(1, "server_request_economic_action", "supply_depot", region_code)
		return

	var stock: Dictionary = GameState.faction_stockpiles[MultiplayerManager.local_faction]
	if GameState.get_region_building_level(region_code, "logistics") >= 2.0 or stock["money"] < 150.0 or stock["coal"] < 40.0:
		return

	stock["money"] -= 150.0
	stock["coal"] -= 40.0
	GameState.increment_region_building(region_code, "logistics")

	SoundManager.play_capture_sound()
	var main := get_tree().current_scene
	if main and main.has_method("spawn_floating_text"):
		main.spawn_floating_text(ctx["country_code"], "📦 Supply Depot Lvl %d" % int(GameState.get_region_building_level(region_code, "logistics")), UITheme.COLOR_FEEDBACK_SUPPLY)
	if main and main.has_method("on_building_constructed"):
		main.on_building_constructed(region_code)
	update_hud("", [ctx["country_code"]], GameState.current_phase)

func _setup_buildings_panel_ui() -> void:
	buildings_panel = PanelContainer.new()
	buildings_panel.name = "BuildingsPanel"
	buildings_panel.theme_type_variation = &"ModalPanel"
	buildings_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	buildings_panel.gui_input.connect(func(event):
		if event is InputEventMouseButton:
			get_viewport().set_input_as_handled()
	)
	add_child(buildings_panel)

	buildings_panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM, Control.PRESET_MODE_MINSIZE, 0)
	buildings_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	buildings_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN

	buildings_panel.custom_minimum_size = Vector2(540, 360)
	buildings_panel.offset_left = -270
	buildings_panel.offset_right = 270
	buildings_panel.offset_top = 0
	buildings_panel.offset_bottom = 360
	buildings_panel.hide()

	var main_vbox := VBoxContainer.new()
	main_vbox.add_theme_constant_override("separation", 8)
	buildings_panel.add_child(main_vbox)

	var header_hbox := HBoxContainer.new()
	var header_title := Label.new()
	header_title.text = "🏗️ REGIONAL CONSTRUCTION HUB"
	header_title.theme_type_variation = &"GoldLabel"
	header_hbox.add_child(header_title)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header_hbox.add_child(spacer)

	var close_btn := Button.new()
	close_btn.theme_type_variation = &"IconButton"
	close_btn.text = "✖"
	close_btn.custom_minimum_size = Vector2(28, 28)
	close_btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	close_btn.pressed.connect(toggle_buildings_menu)
	header_hbox.add_child(close_btn)

	main_vbox.add_child(header_hbox)

	buildings_region_lbl = Label.new()
	buildings_region_lbl.text = "Select a region owned by your faction to construct upgrades."
	buildings_region_lbl.theme_type_variation = &"MutedLabel"
	buildings_region_lbl.add_theme_font_size_override("font_size", UITheme.FONT_SMALL)
	main_vbox.add_child(buildings_region_lbl)

	main_vbox.add_child(HSeparator.new())

	var scroll := ScrollContainer.new()
	scroll.mouse_filter = Control.MOUSE_FILTER_STOP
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

	var panel_h := _get_buildings_panel_height()
	buildings_panel.custom_minimum_size = Vector2(540.0, panel_h)
	var visible_y := -BUILDINGS_BOTTOM_CLEARANCE - panel_h
	var hidden_y := 0.0

	buildings_tween = create_tween()
	buildings_tween.set_trans(Tween.TRANS_CUBIC)
	buildings_tween.set_ease(Tween.EASE_OUT)

	if buildings_visible:
		update_buildings_menu(true)
		buildings_panel.offset_top = hidden_y
		buildings_panel.offset_bottom = hidden_y + panel_h
		buildings_panel.show()
		buildings_tween.tween_property(buildings_panel, "offset_top", visible_y, 0.35)
		buildings_tween.parallel().tween_property(buildings_panel, "offset_bottom", visible_y + panel_h, 0.35)
	else:
		buildings_tween.tween_property(buildings_panel, "offset_top", hidden_y, 0.3)
		buildings_tween.parallel().tween_property(buildings_panel, "offset_bottom", hidden_y + panel_h, 0.3)
		buildings_tween.tween_callback(buildings_panel.hide)

	if bottom_hud and bottom_hud.has_method("_update_buildings_button_visual"):
		bottom_hud._update_buildings_button_visual()

func is_buildings_menu_visible() -> bool:
	return buildings_visible

func update_buildings_menu(force_rebuild: bool = false) -> void:
	if not buildings_vbox:
		return

	var player_faction := MultiplayerManager.local_faction
	var ctx := _get_build_target_context()
	var is_owned := false
	var region_name := ""
	var region_code := ""

	if not ctx.is_empty():
		region_code = ctx["region"]
		region_name = ctx["region_data"].get("name", region_code)
		is_owned = (ctx["country"]["owner"] == player_faction)

	var stock: Dictionary = GameState.faction_stockpiles.get(player_faction, {"money": 0.0, "coal": 0.0, "iron": 0.0, "oil": 0.0})

	var fort_lvl: float = GameState.get_region_building_level(region_code, "fortification") if is_owned else 0.0
	var ind_lvl: float = GameState.get_region_building_level(region_code, "industrial") if is_owned else 0.0
	var radar_lvl: float = GameState.get_region_building_level(region_code, "radar") if is_owned else 0.0
	var log_lvl: float = GameState.get_region_building_level(region_code, "logistics") if is_owned else 0.0
	var mob_cost := GameRules.get_mobilize_cost(player_faction)
	var mob_code := String(ctx.get("country_code", "")) if not ctx.is_empty() else ""
	var mob_check := GameRules.can_mobilize_country(mob_code, player_faction) if mob_code != "" else {"ok": false, "reason": "No country selected"}
	var mob_mp := GameRules.get_mobilize_manpower_cost()

	var state_sig := [
		region_code,
		is_owned,
		int(fort_lvl),
		int(ind_lvl),
		int(radar_lvl),
		int(log_lvl),
		stock["money"] >= 150.0,
		stock["money"] >= 200.0,
		stock["money"] >= 120.0,
		bool(mob_check["ok"]),
		stock["coal"] >= 50.0,
		stock["coal"] >= 40.0,
		stock["iron"] >= 50.0,
		stock["iron"] >= 30.0,
		stock["oil"] >= 30.0,
		mob_cost
	]
	if not force_rebuild and state_sig == _last_buildings_state:
		return
	_last_buildings_state = state_sig

	for child in buildings_vbox.get_children():
		child.queue_free()

	if is_owned:
		buildings_region_lbl.text = "Target Region: %s (%s) — Select a facility to construct:" % [region_name, region_code]
		buildings_region_lbl.add_theme_color_override("font_color", UITheme.COLOR_TEXT_SUCCESS)
	elif region_code != "":
		buildings_region_lbl.text = "Target Region: %s (%s) — [🔒 Cannot build on foreign territory]" % [region_name, region_code]
		buildings_region_lbl.add_theme_color_override("font_color", UITheme.COLOR_TEXT_DANGER)
	else:
		buildings_region_lbl.text = "No region selected. Click one of your territories on the map to start building."
		buildings_region_lbl.add_theme_color_override("font_color", UITheme.COLOR_TEXT_SECONDARY)

	var buildings_data := [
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
			"desc": "Conscripts military reserves (+%d troops instantly, %s manpower)." % [GameRules.MOBILIZE_TROOPS, _format_population(mob_mp)],
			"level_str": "Instant Troop Call-Up",
			"cost_str": "$%d Money  •  %s MP" % [int(mob_cost), _format_population(mob_mp)],
			"is_max": false,
			"can_afford": bool(mob_check["ok"]),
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
		buildings_vbox.add_child(_create_building_card(b_data, is_owned))

func _create_building_card(b_data: Dictionary, is_owned: bool) -> PanelContainer:
	var panel := PanelContainer.new()
	panel.theme_type_variation = &"CardPanel"

	var hbox := HBoxContainer.new()
	hbox.add_theme_constant_override("separation", 10)
	panel.add_child(hbox)

	var icon_lbl := Label.new()
	icon_lbl.text = b_data["emoji"]
	icon_lbl.add_theme_font_size_override("font_size", 20)
	icon_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	hbox.add_child(icon_lbl)

	var vbox := VBoxContainer.new()
	vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vbox.add_theme_constant_override("separation", 2)

	var top_hbox := HBoxContainer.new()
	var title_lbl := Label.new()
	title_lbl.text = b_data["title"]
	title_lbl.add_theme_font_size_override("font_size", UITheme.FONT_BODY)
	top_hbox.add_child(title_lbl)

	var lvl_lbl := Label.new()
	lvl_lbl.text = " [%s]" % b_data["level_str"]
	lvl_lbl.add_theme_font_size_override("font_size", UITheme.FONT_SMALL)
	lvl_lbl.add_theme_color_override("font_color", UITheme.COLOR_TEXT_GOLD)
	top_hbox.add_child(lvl_lbl)

	vbox.add_child(top_hbox)

	var desc_lbl := Label.new()
	desc_lbl.text = b_data["desc"]
	desc_lbl.theme_type_variation = &"MutedLabel"
	desc_lbl.add_theme_font_size_override("font_size", UITheme.FONT_SMALL)
	vbox.add_child(desc_lbl)

	hbox.add_child(vbox)

	var right_vbox := VBoxContainer.new()
	right_vbox.alignment = BoxContainer.ALIGNMENT_CENTER
	right_vbox.add_theme_constant_override("separation", 4)

	var cost_lbl := Label.new()
	cost_lbl.text = b_data["cost_str"]
	cost_lbl.add_theme_font_size_override("font_size", UITheme.FONT_TINY)
	cost_lbl.add_theme_color_override("font_color", UITheme.COLOR_TEXT_SUCCESS if b_data["can_afford"] else UITheme.COLOR_TEXT_DANGER)
	cost_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	right_vbox.add_child(cost_lbl)

	var build_btn := Button.new()
	build_btn.theme_type_variation = &"AccentButton"
	build_btn.custom_minimum_size = Vector2(90, 26)
	build_btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	build_btn.add_theme_font_size_override("font_size", UITheme.FONT_SMALL)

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
		var center := size / 2.0
		draw_arc(center, 7.0, 0.0, 2.0 * PI, 24, Color(UITheme.COLOR_BORDER_GOLD.r, UITheme.COLOR_BORDER_GOLD.g, UITheme.COLOR_BORDER_GOLD.b, 0.4), 3.0, true)
		draw_arc(center, 5.0, 0.0, 2.0 * PI, 24, UITheme.COLOR_BORDER_GOLD, 1.5, true)
		draw_circle(center, 1.5, UITheme.COLOR_TEXT_GOLD)
