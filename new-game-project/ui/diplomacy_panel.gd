extends PanelContainer

# ─── Diplomacy Panel (Milestone A1) ──────────────────────────────────────────
# Faction relations at a glance: per-faction status + opinion bars, the player
# action set (send money, trade, NAP, alliance, declare war, sanctions), and
# the diplomatic event log. All state lives in GameState.diplomacy_* and is
# mutated only through GameRules APIs / the DiplomacyRule — this panel is a
# pure view (AGENTS.md §6). Opened from the HUD top bar; see main.gd.

signal notice(text: String) # routed to the HUD status line by main.gd

const MONEY_PRESETS: Array[float] = [100.0, 250.0, 500.0]

var _faction_rows: Dictionary = {} # faction -> { status_lbl, opinion_bar, opinion_lbl, pact_btns: Array, war_btn, sanction_btn }
var _event_log_vbox: VBoxContainer
var _aggression_bar: Control
var _money_popup: PanelContainer
var _money_popup_target: String = ""
var _money_popup_lbl: Label
var _refresh_timer: float = 0.0
# Two-step confirm on the peace button (misclick protection): the faction
# currently armed, and how long it has been armed (auto-disarms after 3 s).
var _peace_confirm_faction: String = ""
var _peace_confirm_age: float = 0.0

# Bipolar opinion bar (-range..+range around a centre tick) or a unipolar
# meter (0..range) when bipolar == false. Drawn from theme tokens only.
class DiploBar extends Control:
	var value: float = 0.0
	var range_value: float = 100.0
	var bipolar: bool = true
	var fill_color: Color = UITheme.COLOR_JUNGLE_GREEN

	func set_value(new_value: float, new_range: float = -1.0, new_color: Color = Color(0, 0, 0, 0)) -> void:
		value = new_value
		if new_range > 0.0:
			range_value = new_range
		if new_color.a > 0.0:
			fill_color = new_color
		queue_redraw()

	func _draw() -> void:
		var w: float = size.x
		var h: float = size.y
		var track := Rect2(Vector2.ZERO, Vector2(w, h))
		draw_rect(track, UITheme.COLOR_BG_DEEP)
		draw_rect(track, UITheme.COLOR_BORDER_SUBTLE, false, 1.0)
		if bipolar:
			var cx: float = w * 0.5
			draw_rect(Rect2(Vector2(cx - 1.0, 0), Vector2(2.0, h)), UITheme.COLOR_BORDER_SUBTLE)
			var frac: float = clampf(value / range_value, -1.0, 1.0)
			var half_w: float = w * 0.5
			var col: Color = UITheme.COLOR_JUNGLE_GREEN if value >= 0.0 else UITheme.COLOR_CHERRY_ROSE
			if frac >= 0.0:
				draw_rect(Rect2(Vector2(cx, h * 0.2), Vector2(half_w * frac, h * 0.6)), col)
			else:
				draw_rect(Rect2(Vector2(cx + half_w * frac, h * 0.2), Vector2(-half_w * frac, h * 0.6)), col)
		else:
			var frac_u: float = clampf(value / range_value, 0.0, 1.0)
			draw_rect(Rect2(Vector2.ZERO, Vector2(w * frac_u, h)), fill_color)

func _ready() -> void:
	custom_minimum_size = Vector2(430, 560)
	# Right-side placement under the TopBar, leftward growth (matches the HUD).
	anchor_left = 1.0
	anchor_right = 1.0
	anchor_top = 0.0
	anchor_bottom = 0.0
	offset_left = -446.0
	offset_right = -16.0
	offset_top = 96.0
	offset_bottom = 660.0
	grow_horizontal = Control.GROW_DIRECTION_BEGIN
	
	name = "DiplomacyPanel"
	theme_type_variation = &"GlassPanel"
	mouse_filter = Control.MOUSE_FILTER_STOP
	_build_ui()
	
	GameRules.diplomacy_status_changed.connect(_on_diplomacy_signal)
	GameRules.diplomacy_event.connect(_on_diplomacy_signal)
	GameRules.diplomacy_proposal_received.connect(_on_diplomacy_signal)

func _process(delta: float) -> void:
	# Cheap 2 Hz refresh while open (opinions drift continuously); immediate
	# refreshes happen through the GameRules signals.
	if not visible:
		return
	# The peace confirmation disarms itself after 3 s so a stray first click
	# can never end a war much later.
	if _peace_confirm_faction != "":
		_peace_confirm_age += delta
		if _peace_confirm_age >= 3.0:
			_peace_confirm_faction = ""
			_peace_confirm_age = 0.0
			refresh()
	_refresh_timer += delta
	if _refresh_timer >= 0.5:
		_refresh_timer = 0.0
		refresh()

func _on_diplomacy_signal(_arg1 = null, _arg2 = null, _arg3 = null) -> void:
	if visible:
		refresh()

# ─── UI construction ─────────────────────────────────────────────────────────

func _build_ui() -> void:
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 14)
	margin.add_theme_constant_override("margin_right", 14)
	margin.add_theme_constant_override("margin_top", 12)
	margin.add_theme_constant_override("margin_bottom", 12)
	add_child(margin)
	
	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 8)
	margin.add_child(vbox)
	
	# Header: title + close button
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 8)
	vbox.add_child(header)
	var title := Label.new()
	title.text = "Diplomacy"
	title.theme_type_variation = &"TitleLabel"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title)
	var close_btn := Button.new()
	close_btn.text = "✕"
	close_btn.theme_type_variation = &"IconButton"
	close_btn.tooltip_text = "Close"
	close_btn.pressed.connect(func(): visible = false)
	header.add_child(close_btn)
	
	# Aggression meter (player)
	var agg_row := HBoxContainer.new()
	agg_row.add_theme_constant_override("separation", 8)
	vbox.add_child(agg_row)
	var agg_lbl := Label.new()
	agg_lbl.text = "Aggression"
	agg_lbl.theme_type_variation = &"MutedLabel"
	agg_lbl.tooltip_text = "Unprovoked attacks and pact breaks raise it. At 50+, defensive coalitions form against you. It decays over time."
	agg_row.add_child(agg_lbl)
	_aggression_bar = DiploBar.new()
	_aggression_bar.bipolar = false
	_aggression_bar.fill_color = UITheme.COLOR_GOLD
	_aggression_bar.custom_minimum_size = Vector2(180, 10)
	_aggression_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	agg_row.add_child(_aggression_bar)
	var agg_val := Label.new()
	agg_val.theme_type_variation = &"MutedLabel"
	agg_val.name = "AggressionValue"
	agg_row.add_child(agg_val)

	# Direction hint: every player action moves the AI's opinion of YOU (that
	# is the direction the acceptance model reads), so that is what the bars
	# show — 2026-12-07 playtest feedback: the old player->AI direction made
	# every action look like it changed nothing.
	var hint_lbl := Label.new()
	hint_lbl.text = "Bars show each faction's opinion of you — it drives their decisions."
	hint_lbl.theme_type_variation = &"MutedLabel"
	hint_lbl.add_theme_font_size_override("font_size", UITheme.FONT_SMALL)
	hint_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vbox.add_child(hint_lbl)

	# Faction rows
	for f in GameState.DIPLOMACY_FACTIONS:
		if f == MultiplayerManager.local_faction:
			continue
		_faction_rows[f] = _build_faction_row(f, vbox)
	
	# Event log
	var log_header := Label.new()
	log_header.text = "Event Log"
	log_header.theme_type_variation = &"SectionLabel"
	vbox.add_child(log_header)
	var log_scroll := ScrollContainer.new()
	log_scroll.custom_minimum_size = Vector2(0, 150)
	log_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vbox.add_child(log_scroll)
	_event_log_vbox = VBoxContainer.new()
	_event_log_vbox.add_theme_constant_override("separation", 4)
	_event_log_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	log_scroll.add_child(_event_log_vbox)
	
	# Money popup (shared, re-targeted per faction). Added to the panel root
	# (not the VBox) so its center anchors actually apply.
	_build_money_popup()
	
	refresh()

func _build_faction_row(faction: String, parent: VBoxContainer) -> Dictionary:
	var card := PanelContainer.new()
	card.theme_type_variation = &"CardPanel"
	parent.add_child(card)
	
	var cvbox := VBoxContainer.new()
	cvbox.add_theme_constant_override("separation", 6)
	card.add_child(cvbox)
	
	# Top line: name + status + opinion bar
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 8)
	cvbox.add_child(top)
	var name_lbl := Label.new()
	name_lbl.text = GameState.FACTIONS[faction]["name"]
	name_lbl.theme_type_variation = &"HeadingLabel"
	name_lbl.add_theme_color_override("font_color", GameState.FACTIONS[faction]["color"])
	name_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(name_lbl)
	var status_lbl := Label.new()
	status_lbl.theme_type_variation = &"MutedLabel"
	top.add_child(status_lbl)
	var opinion_bar := DiploBar.new()
	opinion_bar.bipolar = true
	opinion_bar.custom_minimum_size = Vector2(110, 10)
	opinion_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	opinion_bar.tooltip_text = "Their opinion of you (−100…+100) — donations, pacts, and your actions move it"
	top.add_child(opinion_bar)
	var opinion_lbl := Label.new()
	opinion_lbl.theme_type_variation = &"MutedLabel"
	opinion_lbl.custom_minimum_size = Vector2(34, 0)
	top.add_child(opinion_lbl)
	
	# Detail line: pact extras (trade deal / sanctioned)
	var detail_lbl := Label.new()
	detail_lbl.theme_type_variation = &"MutedLabel"
	detail_lbl.name = "DetailLabel"
	cvbox.add_child(detail_lbl)
	
	# Action buttons
	var btn_row := HBoxContainer.new()
	btn_row.add_theme_constant_override("separation", 6)
	cvbox.add_child(btn_row)
	
	var money_btn := _make_row_button("$")
	money_btn.tooltip_text = "Send money to improve opinion"
	money_btn.pressed.connect(func(): _open_money_popup(faction))
	btn_row.add_child(money_btn)
	
	var trade_btn := _make_row_button("Trade")
	trade_btn.tooltip_text = "Propose a trade deal (+income for both)"
	trade_btn.pressed.connect(func(): _do_action("propose_trade", faction))
	btn_row.add_child(trade_btn)
	
	var nap_btn := _make_row_button("NAP")
	nap_btn.tooltip_text = "Propose a Non-Aggression Pact"
	nap_btn.pressed.connect(func(): _do_action("propose_nap", faction))
	btn_row.add_child(nap_btn)
	
	var ally_btn := _make_row_button("Ally")
	ally_btn.tooltip_text = "Propose an alliance (defense pact)"
	ally_btn.pressed.connect(func(): _do_action("propose_alliance", faction))
	btn_row.add_child(ally_btn)
	
	var war_btn := _make_row_button("Declare War")
	war_btn.theme_type_variation = &"DangerButton"
	war_btn.tooltip_text = "Declare war — required before attacking this faction"
	war_btn.pressed.connect(_on_war_button_pressed.bind(faction))
	btn_row.add_child(war_btn)
	
	var sanction_btn := _make_row_button("Sanctions")
	sanction_btn.tooltip_text = "Impose sanctions (income penalty)"
	# Toggle: imposes when clean, lifts when the player already sanctions them.
	sanction_btn.pressed.connect(func():
		if GameState.diplomacy_sanctions.has(MultiplayerManager.local_faction + "|" + faction):
			_do_action("lift_sanctions", faction)
		else:
			_do_action("impose_sanctions", faction))
	btn_row.add_child(sanction_btn)
	
	return {
		"name_lbl": name_lbl,
		"status_lbl": status_lbl,
		"detail_lbl": detail_lbl,
		"opinion_bar": opinion_bar,
		"opinion_lbl": opinion_lbl,
		"money_btn": money_btn,
		"trade_btn": trade_btn,
		"nap_btn": nap_btn,
		"ally_btn": ally_btn,
		"war_btn": war_btn,
		"sanction_btn": sanction_btn,
	}

func _make_row_button(text_val: String) -> Button:
	var btn := Button.new()
	btn.text = text_val
	btn.theme_type_variation = &"IconButton"
	btn.add_theme_font_size_override("font_size", UITheme.FONT_SMALL)
	btn.custom_minimum_size = Vector2(0, 26)
	btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return btn

func _build_money_popup() -> void:
	_money_popup = PanelContainer.new()
	_money_popup.theme_type_variation = &"ModalPanel"
	_money_popup.visible = false
	# Centered over the panel
	_money_popup.anchor_left = 0.5
	_money_popup.anchor_right = 0.5
	_money_popup.anchor_top = 0.5
	_money_popup.anchor_bottom = 0.5
	_money_popup.offset_left = -130.0
	_money_popup.offset_right = 130.0
	_money_popup.offset_top = -70.0
	_money_popup.offset_bottom = 70.0
	_money_popup.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_money_popup.grow_vertical = Control.GROW_DIRECTION_BOTH
	add_child(_money_popup)
	
	var pvbox := VBoxContainer.new()
	pvbox.add_theme_constant_override("separation", 8)
	_money_popup.add_child(pvbox)
	_money_popup_lbl = Label.new()
	_money_popup_lbl.theme_type_variation = &"HeadingLabel"
	pvbox.add_child(_money_popup_lbl)
	
	var preset_row := HBoxContainer.new()
	preset_row.add_theme_constant_override("separation", 6)
	pvbox.add_child(preset_row)
	for amount in MONEY_PRESETS:
		var btn := Button.new()
		btn.text = "$" + str(int(amount))
		btn.theme_type_variation = &"AccentButton"
		btn.add_theme_font_size_override("font_size", UITheme.FONT_SMALL)
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var amt: float = amount
		btn.pressed.connect(func():
			_send_money(_money_popup_target, amt)
			_money_popup.visible = false)
		preset_row.add_child(btn)
	
	var cancel_btn := Button.new()
	cancel_btn.text = "Cancel"
	cancel_btn.theme_type_variation = &"IconButton"
	cancel_btn.add_theme_font_size_override("font_size", UITheme.FONT_SMALL)
	cancel_btn.pressed.connect(func(): _money_popup.visible = false)
	pvbox.add_child(cancel_btn)

func _open_money_popup(faction: String) -> void:
	SoundManager.play_click_sound()
	_money_popup_target = faction
	_money_popup_lbl.text = "Send money to " + GameState.FACTIONS[faction]["name"] + ":"
	_money_popup.visible = true

func _send_money(faction: String, amount: float) -> void:
	_do_action("send_money", faction, amount)

# The war button doubles as the peace button: "Declare War" when the pair is
# neutral, "Propose Peace" when at war — with a two-step confirm so ending a
# war can't happen on a stray click.
func _on_war_button_pressed(faction: String) -> void:
	if GameRules.is_at_war(MultiplayerManager.local_faction, faction):
		if _peace_confirm_faction != faction:
			SoundManager.play_click_sound()
			_peace_confirm_faction = faction
			_peace_confirm_age = 0.0
			refresh()
			return
		_peace_confirm_faction = ""
		_peace_confirm_age = 0.0
		_do_action("propose_white_peace", faction)
	else:
		_do_action("declare_war", faction)

# ─── Actions (routed through GameRules; MP goes via the server RPC) ─────────

func _do_action(kind: String, faction: String, amount: float = 0.0) -> void:
	SoundManager.play_click_sound()
	if MultiplayerManager.is_multiplayer_active and not MultiplayerManager.is_server:
		MultiplayerManager.rpc_id(1, "server_request_diplomacy_action", kind, faction, amount, {})
		return
	var err := ""
	match kind:
		"declare_war":
			err = GameRules.declare_war(faction)
		"propose_white_peace":
			err = GameRules.propose_white_peace(faction)
		"send_money":
			err = GameRules.send_money(faction, amount)
		"propose_nap":
			err = GameRules.propose_nap(faction)
		"propose_alliance":
			err = GameRules.propose_alliance(faction)
		"propose_trade":
			err = GameRules.propose_trade(faction)
		"impose_sanctions":
			err = GameRules.impose_sanctions(faction)
		"lift_sanctions":
			err = GameRules.lift_sanctions(faction)
	if err != "":
		notice.emit(err)
	refresh()

# ─── Refresh ─────────────────────────────────────────────────────────────────

func refresh() -> void:
	var local: String = MultiplayerManager.local_faction
	
	# Aggression meter
	var agg: float = float(GameState.diplomacy_aggression.get(local, 0.0))
	_aggression_bar.set_value(agg)
	var agg_val: Label = _aggression_bar.get_parent().get_node("AggressionValue")
	agg_val.text = str(int(agg)) + " / " + str(int(GameRules.DIPLOMACY_CONFIG["coalition_aggression_threshold"]))
	
	for faction in _faction_rows:
		var row: Dictionary = _faction_rows[faction]
		# Card title tracks the faction's CURRENT country/leader name — factions
		# are renamed to their starting country at claim time (e.g. "Croatia",
		# "KOS"), but the rows are built before the claim, so the label must be
		# refreshed here (matches the Event Log, which reads the live names).
		var name_lbl: Label = row["name_lbl"]
		name_lbl.text = String(GameState.FACTIONS[faction]["name"])
		name_lbl.add_theme_color_override("font_color", GameState.FACTIONS[faction]["color"])
		var eliminated: bool = GameState.faction_is_eliminated(faction)
		var status: String = GameState.get_display_status(local, faction)
		# Their opinion of YOU — the direction the AI acceptance model reads.
		var opinion: float = GameState.get_diplomacy_opinion(faction, local)
		var at_war: bool = GameRules.is_at_war(local, faction)
		var pact_status: String = GameState.get_diplomacy_status(local, faction)
		var sanctioned: bool = GameState.diplomacy_sanctions.has(local + "|" + faction)
		var has_deal: bool = GameRules.has_trade_deal_between(local, faction)
		
		# Status label + color
		var status_lbl: Label = row["status_lbl"]
		status_lbl.text = status.capitalize()
		var status_color: Color = UITheme.COLOR_TEXT_SECONDARY
		match status:
			"war", "hostile":
				status_color = UITheme.COLOR_TEXT_DANGER
			"allied", "nap":
				status_color = UITheme.COLOR_TEXT_SUCCESS
		status_lbl.add_theme_color_override("font_color", status_color)
		
		# Opinion bar + value
		row["opinion_bar"].set_value(opinion)
		row["opinion_lbl"].text = str(int(opinion))
		
		# Detail line
		var details := []
		if has_deal:
			details.append("Trade deal active")
		if sanctioned:
			details.append("Sanctioned (income -" + str(int(GameRules.DIPLOMACY_CONFIG["sanctions_income_penalty"] * 100.0)) + "%)")
		if eliminated:
			details.append("Eliminated")
		row["detail_lbl"].text = " · ".join(details) if not details.is_empty() else ""
		
		# Button states
		row["money_btn"].disabled = eliminated
		row["trade_btn"].disabled = eliminated or at_war or pact_status != "neutral" or has_deal
		row["nap_btn"].disabled = eliminated or at_war or pact_status != "neutral"
		row["ally_btn"].disabled = eliminated or at_war or pact_status != "neutral"
		var war_btn: Button = row["war_btn"]
		var sanction_btn: Button = row["sanction_btn"]
		if at_war:
			# Wars end by white peace (or elimination) — the button offers it.
			if _peace_confirm_faction == faction:
				war_btn.text = "Confirm Peace?"
				war_btn.tooltip_text = "Click again to end the war — status quo, borders unchanged"
			else:
				war_btn.text = "Propose Peace"
				war_btn.tooltip_text = "Propose a White Peace — ends the war, borders unchanged"
			war_btn.disabled = eliminated
		else:
			war_btn.text = "Declare War"
			war_btn.disabled = eliminated
			war_btn.tooltip_text = "Declare war — required before attacking this faction"
		if sanctioned:
			sanction_btn.text = "Lift Sanctions"
		else:
			sanction_btn.text = "Sanctions"
		sanction_btn.disabled = eliminated
	
	_rebuild_event_log()

func _rebuild_event_log() -> void:
	for child in _event_log_vbox.get_children():
		child.queue_free()
	var log_arr: Array = GameState.diplomacy_event_log
	var start_idx: int = maxi(0, log_arr.size() - 30)
	for i in range(log_arr.size() - 1, start_idx - 1, -1):
		var entry: Dictionary = log_arr[i]
		var lbl := Label.new()
		lbl.text = String(entry["text"])
		lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		lbl.add_theme_font_size_override("font_size", UITheme.FONT_SMALL)
		lbl.add_theme_color_override("font_color", _event_color(String(entry["kind"])))
		_event_log_vbox.add_child(lbl)

func _event_color(kind: String) -> Color:
	match kind:
		"war_declared", "pact_broken", "coalition", "coalition_end", "unprovoked", "eliminated", "sanctions", "proposal_declined":
			return UITheme.COLOR_TEXT_DANGER
		"nap_signed", "alliance_signed", "trade_signed", "sanctions_lifted", "peace_signed":
			return UITheme.COLOR_TEXT_SUCCESS
	return UITheme.COLOR_TEXT_SECONDARY