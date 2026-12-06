extends Control
class_name MultiplayerLobbyUI

# Nodes
var backdrop: ColorRect
var main_panel: PanelContainer
var outer_margin: MarginContainer
var main_vbox: VBoxContainer

# Setup Panel (Host/Join)
var setup_vbox: VBoxContainer
var name_input: LineEdit
var host_port_input: LineEdit
var join_ip_input: LineEdit
var join_port_input: LineEdit
var host_btn: Button
var join_btn: Button
var back_btn: Button

# Lobby Panel
var lobby_vbox: VBoxContainer
var players_list_vbox: VBoxContainer
var start_btn: Button
var leave_btn: Button
var error_label: Label

func _ready():
	name = "MultiplayerLobbyUI"
	z_index = 20
	hide()

	# Fill parent size
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP

	# Backdrop
	backdrop = ColorRect.new()
	backdrop.name = "Backdrop"
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	backdrop.color = UITheme.COLOR_BG_BACKDROP
	backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(backdrop)

	# Main Panel
	main_panel = PanelContainer.new()
	main_panel.name = "MainPanel"
	main_panel.theme_type_variation = &"ModalPanel"
	add_child(main_panel)

	# Set size & layout
	main_panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER, Control.PRESET_MODE_MINSIZE)
	main_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	main_panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	main_panel.custom_minimum_size = Vector2(440, 0)

	# Margin
	outer_margin = MarginContainer.new()
	outer_margin.add_theme_constant_override("margin_left", 4)
	outer_margin.add_theme_constant_override("margin_top", 2)
	outer_margin.add_theme_constant_override("margin_right", 4)
	outer_margin.add_theme_constant_override("margin_bottom", 2)
	main_panel.add_child(outer_margin)

	# Main VBox
	main_vbox = VBoxContainer.new()
	main_vbox.add_theme_constant_override("separation", 12)
	outer_margin.add_child(main_vbox)

	# Title
	var title = Label.new()
	title.text = "MULTIPLAYER"
	title.theme_type_variation = &"TitleLabel"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	main_vbox.add_child(title)

	var separator = HSeparator.new()
	main_vbox.add_child(separator)

	error_label = Label.new()
	error_label.name = "ErrorLabel"
	error_label.theme_type_variation = &"DangerLabel"
	error_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	error_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	error_label.hide()
	main_vbox.add_child(error_label)

	# Create Setup and Lobby VBoxes
	_create_setup_ui()
	_create_lobby_ui()

	# Connect to MultiplayerManager signals
	MultiplayerManager.lobby_updated.connect(_update_lobby_screen)
	MultiplayerManager.connection_failed.connect(_on_connection_failed)
	MultiplayerManager.server_disconnected.connect(_on_server_disconnected)

	# Show setup by default
	_show_setup()

func _create_setup_ui():
	setup_vbox = VBoxContainer.new()
	setup_vbox.add_theme_constant_override("separation", 12)
	main_vbox.add_child(setup_vbox)
	
	# Player Name
	var name_lbl = Label.new()
	name_lbl.text = "Player Name:"
	setup_vbox.add_child(name_lbl)
	
	name_input = LineEdit.new()
	name_input.text = "Player"
	setup_vbox.add_child(name_input)
	
	# Separator
	setup_vbox.add_child(HSeparator.new())
	
	# HOST SECTION
	var host_title = Label.new()
	host_title.text = "HOST A NEW GAME"
	host_title.theme_type_variation = &"SectionLabel"
	setup_vbox.add_child(host_title)

	var host_h = HBoxContainer.new()
	host_h.add_theme_constant_override("separation", 8)
	setup_vbox.add_child(host_h)

	var port_lbl = Label.new()
	port_lbl.text = "Port:"
	port_lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	host_h.add_child(port_lbl)

	host_port_input = LineEdit.new()
	host_port_input.text = "7777"
	host_port_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	host_h.add_child(host_port_input)

	host_btn = Button.new()
	host_btn.theme_type_variation = &"AccentButton"
	host_btn.text = "Host"
	host_btn.custom_minimum_size = Vector2(90, 0)
	host_btn.pressed.connect(_on_host_pressed)
	host_h.add_child(host_btn)

	# Separator
	setup_vbox.add_child(HSeparator.new())

	# JOIN SECTION
	var join_title = Label.new()
	join_title.text = "JOIN EXISTING GAME"
	join_title.theme_type_variation = &"SectionLabel"
	setup_vbox.add_child(join_title)

	# IP
	var ip_lbl = Label.new()
	ip_lbl.text = "IP Address:"
	setup_vbox.add_child(ip_lbl)

	join_ip_input = LineEdit.new()
	join_ip_input.text = "127.0.0.1"
	setup_vbox.add_child(join_ip_input)

	# Port
	var join_h = HBoxContainer.new()
	join_h.add_theme_constant_override("separation", 8)
	setup_vbox.add_child(join_h)

	var j_port_lbl = Label.new()
	j_port_lbl.text = "Port:"
	j_port_lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	join_h.add_child(j_port_lbl)

	join_port_input = LineEdit.new()
	join_port_input.text = "7777"
	join_port_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	join_h.add_child(join_port_input)

	join_btn = Button.new()
	join_btn.theme_type_variation = &"AccentButton"
	join_btn.text = "Join"
	join_btn.custom_minimum_size = Vector2(90, 0)
	join_btn.pressed.connect(_on_join_pressed)
	join_h.add_child(join_btn)

	# Separator
	setup_vbox.add_child(HSeparator.new())

	# Back
	back_btn = Button.new()
	back_btn.text = "Back to Main Menu"
	back_btn.custom_minimum_size = Vector2(0, 38)
	back_btn.pressed.connect(hide_lobby)
	setup_vbox.add_child(back_btn)

func _create_lobby_ui():
	lobby_vbox = VBoxContainer.new()
	lobby_vbox.add_theme_constant_override("separation", 12)
	main_vbox.add_child(lobby_vbox)

	var list_title = Label.new()
	list_title.text = "PLAYERS IN LOBBY"
	list_title.theme_type_variation = &"SectionLabel"
	lobby_vbox.add_child(list_title)

	var list_scroll = ScrollContainer.new()
	list_scroll.custom_minimum_size = Vector2(0, 180)
	list_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	lobby_vbox.add_child(list_scroll)

	players_list_vbox = VBoxContainer.new()
	players_list_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	players_list_vbox.add_theme_constant_override("separation", 8)
	list_scroll.add_child(players_list_vbox)

	# Separator
	lobby_vbox.add_child(HSeparator.new())

	# Start Game Button
	start_btn = Button.new()
	start_btn.theme_type_variation = &"AccentButton"
	start_btn.text = "Start Game"
	start_btn.custom_minimum_size = Vector2(0, 42)
	start_btn.pressed.connect(_on_start_pressed)
	lobby_vbox.add_child(start_btn)

	# Leave Button
	leave_btn = Button.new()
	leave_btn.theme_type_variation = &"DangerButton"
	leave_btn.text = "Leave Lobby"
	leave_btn.custom_minimum_size = Vector2(0, 38)
	leave_btn.pressed.connect(_on_leave_pressed)
	lobby_vbox.add_child(leave_btn)

func _show_setup():
	if error_label:
		error_label.hide()
	setup_vbox.show()
	lobby_vbox.hide()

func _show_lobby():
	if error_label:
		error_label.hide()
	setup_vbox.hide()
	lobby_vbox.show()
	_update_lobby_screen()

func _on_host_pressed():
	SoundManager.play_click_sound()
	var port = int(host_port_input.text)
	var p_name = name_input.text.strip_edges()
	if p_name.is_empty():
		p_name = "Host"
		
	var err = MultiplayerManager.host_game(port, p_name, "player")
	if err == OK:
		_show_lobby()
	else:
		_show_error("Failed to host: " + str(err))

func _on_join_pressed():
	SoundManager.play_click_sound()
	var ip = join_ip_input.text.strip_edges()
	var port = int(join_port_input.text)
	var p_name = name_input.text.strip_edges()
	if p_name.is_empty():
		p_name = "Player"
		
	var err = MultiplayerManager.join_game(ip, port, p_name)
	if err == OK:
		_show_lobby()
	else:
		_show_error("Failed to join: " + str(err))

func _on_start_pressed():
	SoundManager.play_click_sound()
	# Check if all players are ready
	for p_id in MultiplayerManager.players.keys():
		if not MultiplayerManager.players[p_id]["ready"]:
			_show_error("Cannot start: Not all players are ready.")
			return
			
	MultiplayerManager.start_game_from_lobby("standard")
	hide()

func _on_leave_pressed():
	SoundManager.play_click_sound()
	MultiplayerManager.disconnect_game()
	_show_setup()

func show_lobby():
	show()
	_show_setup()

func hide_lobby():
	SoundManager.play_click_sound()
	hide()
	var main = get_node_or_null("/root/Main")
	if main and main.main_menu:
		main.main_menu.show()

func _on_connection_failed():
	_show_error("Connection failed.")
	_show_setup()

func _on_server_disconnected():
	_show_error("Disconnected from server.")
	_show_setup()

func _update_lobby_screen():
	# Clear player rows
	for child in players_list_vbox.get_children():
		child.queue_free()
		
	# Populate rows
	var my_id = multiplayer.get_unique_id()
	var is_host = MultiplayerManager.is_server
	
	start_btn.visible = is_host
	
	# Update start button enabled based on players ready
	var all_ready = true
	
	for p_id in MultiplayerManager.players.keys():
		var p_data = MultiplayerManager.players[p_id]
		var is_me = (p_id == my_id or (p_id == 1 and is_host))
		
		if not p_data["ready"]:
			all_ready = false
			
		var row_panel = PanelContainer.new()
		row_panel.theme_type_variation = &"CardPanel"
		players_list_vbox.add_child(row_panel)

		var row = HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		row_panel.add_child(row)
		
		# Name Label
		var lbl_name = Label.new()
		lbl_name.text = p_data["name"] + (" (Host)" if p_id == 1 else "")
		lbl_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(lbl_name)
		
		# Faction Selection Dropdown
		var fac_select = OptionButton.new()
		fac_select.custom_minimum_size = Vector2(140, 32)
		fac_select.add_item("Blue", 0)
		fac_select.add_item("Red Alliance", 1)
		fac_select.add_item("Green Republic", 2)
		fac_select.add_item("Yellow Empire", 3)
		
		# Set selected item
		var f_key = p_data["faction"]
		var select_idx = 0
		if f_key == "ai_red": select_idx = 1
		elif f_key == "ai_green": select_idx = 2
		elif f_key == "ai_yellow": select_idx = 3
		fac_select.selected = select_idx
		
		# Disable dropdown if not representing this player
		fac_select.disabled = not is_me
		
		if is_me:
			fac_select.item_selected.connect(func(idx):
				var target_f = "player"
				if idx == 1: target_f = "ai_red"
				elif idx == 2: target_f = "ai_green"
				elif idx == 3: target_f = "ai_yellow"
				MultiplayerManager.rpc_id(1, "server_request_faction", target_f)
			)
			
		row.add_child(fac_select)
		
		# Ready CheckBox/Label
		if is_me:
			# Toggle CheckBox for our own ready status
			var chk_ready = CheckBox.new()
			chk_ready.text = "Ready"
			chk_ready.button_pressed = p_data["ready"]
			
			# Server host is always ready
			if p_id == 1 and is_host:
				chk_ready.button_pressed = true
				chk_ready.disabled = true
				
			chk_ready.toggled.connect(func(pressed):
				MultiplayerManager.rpc_id(1, "server_request_ready", pressed)
			)
			row.add_child(chk_ready)
		else:
			# Just show a status label for other players
			var lbl_status = Label.new()
			lbl_status.text = "Ready" if p_data["ready"] else "Not Ready"
			lbl_status.add_theme_color_override("font_color", UITheme.COLOR_TEXT_SUCCESS if p_data["ready"] else UITheme.COLOR_TEXT_DANGER)
			row.add_child(lbl_status)
			
	if is_host:
		start_btn.disabled = not all_ready

func _show_error(msg: String):
	print("Lobby Error: ", msg)
	if error_label:
		error_label.text = msg
		error_label.show()
	var main = get_node_or_null("/root/Main")
	if main and main.hud:
		main.hud.set_status_text("Multiplayer: " + msg)
