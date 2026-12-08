extends Control
## SettingsPanel — in-game video settings overlay.
## Shows FPS cap options, VSync toggle, and a close button.

# Preference keys stored in a local config file.
const PREFS_PATH = "user://video_prefs.cfg"

@onready var rows_vbox: VBoxContainer = $Background/OuterMargin/VBox/SettingsScroll/RowsVBox
@onready var vsync_toggle: CheckButton = $Background/OuterMargin/VBox/SettingsScroll/RowsVBox/VSync/CheckButton
@onready var fps_option: OptionButton = $Background/OuterMargin/VBox/SettingsScroll/RowsVBox/FPSRow/OptionButton
@onready var close_btn: Button = $Background/OuterMargin/VBox/CloseButton

var troop_label_option: OptionButton
var difficulty_option: OptionButton
var volume_slider: HSlider
var volume_value_label: Label

var window_mode_option: OptionButton
var resolution_option: OptionButton
const RESOLUTIONS = [Vector2i(1280, 720), Vector2i(1600, 900), Vector2i(1920, 1080), Vector2i(2560, 1440)]
const RESOLUTION_LABELS  = ["1280 × 720", "1600 × 900", "1920 × 1080", "2560 × 1440"]

var msaa_option: OptionButton
# Maps OptionButton index → Viewport.MSAA enum (0=MSAA_0X, 1=MSAA_2X, 2=MSAA_4X, 3=MSAA_8X)
const MSAA_LABELS = ["Disabled", "2x", "4x", "8x"]

var save_game_btn: Button
var load_game_btn: Button
var quit_menu_btn: Button

# Maps OptionButton index → actual Engine.max_fps value (0 = unlimited)
const FPS_OPTIONS = [30, 60, 120, 144, 240, 0]
const FPS_LABELS  = ["30", "60", "120", "144", "240", "Unlimited"]

func _ready():
	hide()
	# Populate FPS option button
	fps_option.clear()
	for lbl in FPS_LABELS:
		fps_option.add_item(lbl)

	# Setup options programmatically
	_create_window_mode_setting_ui()
	_create_resolution_setting_ui()
	_create_msaa_setting_ui()
	_create_troop_label_setting_ui()
	_create_difficulty_setting_ui()
	_create_volume_setting_ui()

	# Load and apply saved prefs
	_load_and_apply()

	# Wire up signals
	vsync_toggle.toggled.connect(_on_vsync_toggled)
	fps_option.item_selected.connect(_on_fps_selected)
	close_btn.pressed.connect(_on_close_pressed)
	
	_create_pause_menu_buttons_ui()

func _create_troop_label_setting_ui():
	var row = HBoxContainer.new()
	row.name = "TroopLabelRow"
	row.add_theme_constant_override("separation", 12)

	var label = Label.new()
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.text = "Troop Labels"
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(label)

	troop_label_option = OptionButton.new()
	troop_label_option.custom_minimum_size = Vector2(140, 34)
	troop_label_option.add_item("3D Billboards") # Index 0
	troop_label_option.add_item("2D Flat Map")   # Index 1
	troop_label_option.add_item("Disabled")      # Index 2

	troop_label_option.item_selected.connect(_on_troop_label_selected)
	row.add_child(troop_label_option)

	rows_vbox.add_child(row)

func _create_difficulty_setting_ui():
	var row = HBoxContainer.new()
	row.name = "DifficultyRow"
	row.add_theme_constant_override("separation", 12)

	var label = Label.new()
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.text = "Difficulty"
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(label)

	difficulty_option = OptionButton.new()
	difficulty_option.custom_minimum_size = Vector2(140, 34)
	difficulty_option.add_item("Easy")   # Index 0
	difficulty_option.add_item("Normal") # Index 1
	difficulty_option.add_item("Hard")   # Index 2

	difficulty_option.item_selected.connect(_on_difficulty_selected)
	row.add_child(difficulty_option)

	rows_vbox.add_child(row)

func _on_difficulty_selected(idx: int):
	var diff = "normal"
	if idx == 0:
		diff = "easy"
	elif idx == 2:
		diff = "hard"
	GameState.difficulty = diff
	_save_prefs()

func _create_volume_setting_ui():
	var row = HBoxContainer.new()
	row.name = "VolumeRow"
	row.add_theme_constant_override("separation", 12)

	var label = Label.new()
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.text = "Sound Volume"
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(label)

	var control_box = HBoxContainer.new()
	control_box.add_theme_constant_override("separation", 8)

	volume_slider = HSlider.new()
	volume_slider.custom_minimum_size = Vector2(120, 24)
	volume_slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	volume_slider.min_value = 0.0
	volume_slider.max_value = 1.0
	volume_slider.step = 0.05
	volume_slider.value = 0.8
	control_box.add_child(volume_slider)

	volume_value_label = Label.new()
	volume_value_label.custom_minimum_size = Vector2(40, 0)
	volume_value_label.text = "80%"
	volume_value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	volume_value_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	control_box.add_child(volume_value_label)

	row.add_child(control_box)
	rows_vbox.add_child(row)

	volume_slider.value_changed.connect(_on_volume_value_changed)
	volume_slider.drag_ended.connect(_on_volume_drag_ended)

func _on_volume_value_changed(value: float):
	if volume_value_label:
		volume_value_label.text = str(round(value * 100)) + "%"
	var bus_index = AudioServer.get_bus_index("Master")
	if value <= 0.01:
		AudioServer.set_bus_mute(bus_index, true)
	else:
		AudioServer.set_bus_mute(bus_index, false)
		AudioServer.set_bus_volume_db(bus_index, linear_to_db(value))
	_save_prefs()

func _on_volume_drag_ended(value_changed: bool):
	if value_changed:
		var main = get_tree().current_scene
		if main and main.has_method("play_click_sound"):
			main.play_click_sound()

func show_settings():
	# Sync UI state with live Engine values before showing
	_sync_ui_to_current()
	
	# Update pause menu buttons visibility based on current phase
	var in_game = (GameState.current_phase == "playing" or GameState.current_phase == "waiting_for_first_move")
	if save_game_btn: save_game_btn.visible = in_game
	if load_game_btn: load_game_btn.visible = in_game
	if quit_menu_btn: quit_menu_btn.visible = in_game
	
	show()

func _sync_ui_to_current():
	# VSync
	var vmode = DisplayServer.window_get_vsync_mode()
	vsync_toggle.set_pressed_no_signal(vmode == DisplayServer.VSYNC_ENABLED)

	# FPS cap
	var current_fps = Engine.max_fps
	var idx = FPS_OPTIONS.find(current_fps)
	if idx == -1:
		idx = 1  # default to 60
	fps_option.select(idx)
	
	# Window Mode
	var current_mode = DisplayServer.window_get_mode()
	var is_borderless = DisplayServer.window_get_flag(DisplayServer.WINDOW_FLAG_BORDERLESS)
	var mode_idx = 0
	if current_mode == DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN or current_mode == DisplayServer.WINDOW_MODE_FULLSCREEN:
		mode_idx = 2
	elif is_borderless:
		mode_idx = 1
	if window_mode_option:
		window_mode_option.select(mode_idx)
		_update_resolution_dropdown_state(mode_idx)
		
	# Resolution
	var current_size = DisplayServer.window_get_size()
	var res_idx = RESOLUTIONS.find(current_size)
	if res_idx == -1:
		var min_dist = 999999
		res_idx = 2 # default fallback 1920x1080
		for i in range(RESOLUTIONS.size()):
			var dist = abs(RESOLUTIONS[i].x - current_size.x) + abs(RESOLUTIONS[i].y - current_size.y)
			if dist < min_dist:
				min_dist = dist
				res_idx = i
	if resolution_option:
		resolution_option.select(res_idx)

	# Map MSAA (read current SubViewport setting)
	var main = get_tree().current_scene
	var msaa_idx = 2 # default fallback 4x
	if main:
		var vp = main.get_node_or_null("MapViewport")
		if vp is SubViewport:
			var enum_vals = [Viewport.MSAA_DISABLED, Viewport.MSAA_2X, Viewport.MSAA_4X, Viewport.MSAA_8X]
			for i in range(enum_vals.size()):
				if vp.msaa_2d == enum_vals[i]:
					msaa_idx = i
					break
	if msaa_option:
		msaa_option.select(msaa_idx)

	# Troop labels
	var mode = GameState.show_troop_labels
	var troop_idx = 0
	if mode == "2d":
		troop_idx = 1
	elif mode == "none":
		troop_idx = 2
	if troop_label_option:
		troop_label_option.select(troop_idx)

	# Difficulty
	var diff = GameState.difficulty
	var diff_idx = 1 # default to normal
	if diff == "easy":
		diff_idx = 0
	elif diff == "hard":
		diff_idx = 2
	if difficulty_option:
		difficulty_option.select(diff_idx)

	# Volume
	var bus_index = AudioServer.get_bus_index("Master")
	var current_vol = 0.0
	if not AudioServer.is_bus_mute(bus_index):
		current_vol = db_to_linear(AudioServer.get_bus_volume_db(bus_index))
	if volume_slider:
		volume_slider.value = current_vol
	if volume_value_label:
		volume_value_label.text = str(round(current_vol * 100)) + "%"

func _on_vsync_toggled(pressed: bool):
	var mode = DisplayServer.VSYNC_ENABLED if pressed else DisplayServer.VSYNC_DISABLED
	DisplayServer.window_set_vsync_mode(mode)
	_save_prefs()

func _on_fps_selected(idx: int):
	Engine.max_fps = FPS_OPTIONS[idx]
	_save_prefs()

func _on_troop_label_selected(idx: int):
	var mode = "3d"
	if idx == 1:
		mode = "2d"
	elif idx == 2:
		mode = "none"
		
	GameState.show_troop_labels = mode
	
	var main = get_tree().current_scene
	if main.has_method("update_troop_labels_mode"):
		main.update_troop_labels_mode()
	_save_prefs()

func _on_close_pressed():
	hide()

func _save_prefs():
	var cfg = ConfigFile.new()
	cfg.set_value("video", "vsync", vsync_toggle.button_pressed)
	cfg.set_value("video", "max_fps_index", fps_option.selected)
	if window_mode_option:
		cfg.set_value("video", "window_mode", window_mode_option.selected)
	if resolution_option:
		cfg.set_value("video", "resolution_index", resolution_option.selected)
	if msaa_option:
		cfg.set_value("video", "msaa_index", msaa_option.selected)
	cfg.set_value("game", "show_troop_labels", GameState.show_troop_labels)
	cfg.set_value("game", "difficulty", GameState.difficulty)
	if volume_slider:
		cfg.set_value("sound", "volume", volume_slider.value)
	cfg.save(PREFS_PATH)

func _load_and_apply():
	var bus_index = AudioServer.get_bus_index("Master")
	var cfg = ConfigFile.new()
	if cfg.load(PREFS_PATH) != OK:
		# First launch — sensible defaults: 120 fps, VSync off, Windowed, 1920x1080, 3D labels, 80% volume, normal difficulty
		Engine.max_fps = 120
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
		fps_option.select(2)         # index 2 = 120
		vsync_toggle.set_pressed_no_signal(false)
		
		# Set size and center
		DisplayServer.window_set_size(Vector2i(1920, 1080))
		var screen = DisplayServer.window_get_current_screen()
		var screen_size = DisplayServer.screen_get_size(screen)
		DisplayServer.window_set_position(Vector2i(Vector2(screen_size - Vector2i(1920, 1080)) * 0.5))
		
		if window_mode_option:
			window_mode_option.select(0)
		if resolution_option:
			resolution_option.select(2) # index 2 = 1920x1080
			_update_resolution_dropdown_state(0)
			
		GameState.show_troop_labels = "3d"
		GameState.difficulty = "normal"
		if troop_label_option:
			troop_label_option.select(0)
		if difficulty_option:
			difficulty_option.select(1)
		AudioServer.set_bus_mute(bus_index, false)
		AudioServer.set_bus_volume_db(bus_index, linear_to_db(0.8))
		if volume_slider:
			volume_slider.value = 0.8
		if volume_value_label:
			volume_value_label.text = "80%"
		# Default Map MSAA: 4x (index 2) — no quality reduction
		if msaa_option:
			msaa_option.select(2)
			_apply_msaa_to_map_viewport(2)
		_save_prefs()
		return

	var use_vsync: bool = cfg.get_value("video", "vsync", false)
	var fps_idx: int    = cfg.get_value("video", "max_fps_index", 2)
	var show_labels: String = cfg.get_value("game", "show_troop_labels", "3d")
	var saved_diff: String  = cfg.get_value("game", "difficulty", "normal")
	var volume: float   = cfg.get_value("sound", "volume", 0.8)

	var mode_idx: int   = cfg.get_value("video", "window_mode", 0)
	var res_idx: int    = cfg.get_value("video", "resolution_index", 2) # default to 1920x1080
	var msaa_idx: int   = cfg.get_value("video", "msaa_index", 2) # default to 4x

	# Clamp to valid range in case the saved config is stale
	fps_idx = clamp(fps_idx, 0, FPS_OPTIONS.size() - 1)
	res_idx = clamp(res_idx, 0, RESOLUTIONS.size() - 1)
	msaa_idx = clamp(msaa_idx, 0, MSAA_LABELS.size() - 1)

	Engine.max_fps = FPS_OPTIONS[fps_idx]
	var vsync_enum = DisplayServer.VSYNC_ENABLED if use_vsync else DisplayServer.VSYNC_DISABLED
	DisplayServer.window_set_vsync_mode(vsync_enum)

	# Apply resolution first if in Windowed mode
	if mode_idx == 0:
		DisplayServer.window_set_size(RESOLUTIONS[res_idx])
		var screen = DisplayServer.window_get_current_screen()
		var screen_size = DisplayServer.screen_get_size(screen)
		DisplayServer.window_set_position(Vector2i(Vector2(screen_size - RESOLUTIONS[res_idx]) * 0.5))
		
	# Apply window mode
	if mode_idx == 0:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
		DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_BORDERLESS, false)
	elif mode_idx == 1:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
		DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_BORDERLESS, true)
	elif mode_idx == 2:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN)

	if window_mode_option:
		window_mode_option.select(mode_idx)
	if resolution_option:
		resolution_option.select(res_idx)
		_update_resolution_dropdown_state(mode_idx)

	# Apply saved Map MSAA
	if msaa_option:
		msaa_option.select(msaa_idx)
		_apply_msaa_to_map_viewport(msaa_idx)

	GameState.show_troop_labels = show_labels

	fps_option.select(fps_idx)
	vsync_toggle.set_pressed_no_signal(use_vsync)
	
	var troop_idx = 0
	if show_labels == "2d":
		troop_idx = 1
	elif show_labels == "none":
		troop_idx = 2
	if troop_label_option:
		troop_label_option.select(troop_idx)

	GameState.difficulty = saved_diff
	var diff_idx = 1
	if saved_diff == "easy":
		diff_idx = 0
	elif saved_diff == "hard":
		diff_idx = 2
	if difficulty_option:
		difficulty_option.select(diff_idx)

	# Apply loaded volume
	if volume <= 0.01:
		AudioServer.set_bus_mute(bus_index, true)
	else:
		AudioServer.set_bus_mute(bus_index, false)
		AudioServer.set_bus_volume_db(bus_index, linear_to_db(volume))
		
	if volume_slider:
		volume_slider.value = volume
	if volume_value_label:
		volume_value_label.text = str(round(volume * 100)) + "%"

# --- Programmatic Pause Menu Button UI ---

func _create_pause_menu_buttons_ui():
	if not rows_vbox:
		return

	# Separator above pause menu buttons
	var separator3 = HSeparator.new()
	separator3.name = "Separator3"
	rows_vbox.add_child(separator3)

	save_game_btn = Button.new()
	save_game_btn.name = "SaveGameButton"
	save_game_btn.custom_minimum_size = Vector2(0, 38)
	save_game_btn.text = "Save Campaign"
	save_game_btn.pressed.connect(_on_save_campaign_pressed)
	rows_vbox.add_child(save_game_btn)

	load_game_btn = Button.new()
	load_game_btn.name = "LoadGameButton"
	load_game_btn.custom_minimum_size = Vector2(0, 38)
	load_game_btn.text = "Load Campaign"
	load_game_btn.pressed.connect(_on_load_campaign_pressed)
	rows_vbox.add_child(load_game_btn)

	quit_menu_btn = Button.new()
	quit_menu_btn.name = "QuitMenuButton"
	quit_menu_btn.theme_type_variation = &"DangerButton"
	quit_menu_btn.custom_minimum_size = Vector2(0, 38)
	quit_menu_btn.text = "Quit to Main Menu"
	quit_menu_btn.pressed.connect(_on_quit_menu_pressed)
	rows_vbox.add_child(quit_menu_btn)

	# Default hide them until checked
	save_game_btn.hide()
	load_game_btn.hide()
	quit_menu_btn.hide()
	separator3.hide()

	# Connect visibility of Separator3 to the buttons
	save_game_btn.visibility_changed.connect(func():
		separator3.visible = save_game_btn.visible
	)

func _on_save_campaign_pressed():
	SoundManager.play_click_sound()
	hide()
	var main = get_tree().current_scene
	if main and main.has_method("show_save_load_dialog"):
		main.show_save_load_dialog(true)

func _on_load_campaign_pressed():
	SoundManager.play_click_sound()
	hide()
	var main = get_tree().current_scene
	if main and main.has_method("show_save_load_dialog"):
		main.show_save_load_dialog(false)

func _on_quit_menu_pressed():
	SoundManager.play_click_sound()
	hide()
	var main = get_tree().current_scene
	if main and main.has_method("show_menu"):
		main.show_menu()

# --- Programmatic Window Mode & Resolution Settings UI ---

func _create_window_mode_setting_ui():
	if not rows_vbox:
		return

	var row = HBoxContainer.new()
	row.name = "WindowModeRow"
	row.add_theme_constant_override("separation", 12)

	var label = Label.new()
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.text = "Window Mode"
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(label)

	window_mode_option = OptionButton.new()
	window_mode_option.custom_minimum_size = Vector2(140, 34)
	window_mode_option.add_item("Windowed")
	window_mode_option.add_item("Borderless")
	window_mode_option.add_item("Fullscreen")
	window_mode_option.item_selected.connect(_on_window_mode_selected)
	row.add_child(window_mode_option)

	rows_vbox.add_child(row)
	rows_vbox.move_child(row, 0)

func _create_resolution_setting_ui():
	if not rows_vbox:
		return

	var row = HBoxContainer.new()
	row.name = "ResolutionRow"
	row.add_theme_constant_override("separation", 12)

	var label = Label.new()
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.text = "Resolution"
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(label)

	resolution_option = OptionButton.new()
	resolution_option.custom_minimum_size = Vector2(140, 34)
	for lbl in RESOLUTION_LABELS:
		resolution_option.add_item(lbl)
	resolution_option.item_selected.connect(_on_resolution_selected)
	row.add_child(resolution_option)

	var w_row = rows_vbox.get_node_or_null("WindowModeRow")
	var insert_idx = w_row.get_index() + 1 if w_row else 1
	rows_vbox.add_child(row)
	rows_vbox.move_child(row, insert_idx)

func _on_window_mode_selected(idx: int):
	if idx == 0:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
		DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_BORDERLESS, false)
	elif idx == 1:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
		DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_BORDERLESS, true)
	elif idx == 2:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN)
		
	_update_resolution_dropdown_state(idx)
	_save_prefs()

func _on_resolution_selected(idx: int):
	var res = RESOLUTIONS[idx]
	DisplayServer.window_set_size(res)
	
	# Center window
	var screen = DisplayServer.window_get_current_screen()
	var screen_size = DisplayServer.screen_get_size(screen)
	DisplayServer.window_set_position(Vector2i(Vector2(screen_size - res) * 0.5))
	_save_prefs()

func _update_resolution_dropdown_state(mode_idx: int):
	if resolution_option:
		resolution_option.disabled = (mode_idx != 0)

# --- Configurable MapViewport MSAA (video quality, no asset reduction) ---

func _create_msaa_setting_ui():
	if not rows_vbox:
		return

	var row = HBoxContainer.new()
	row.name = "MSAARow"
	row.add_theme_constant_override("separation", 12)

	var label = Label.new()
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.text = "Map MSAA"
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(label)

	msaa_option = OptionButton.new()
	msaa_option.custom_minimum_size = Vector2(140, 34)
	for lbl in MSAA_LABELS:
		msaa_option.add_item(lbl)
	msaa_option.item_selected.connect(_on_msaa_selected)
	row.add_child(msaa_option)

	var res_row = rows_vbox.get_node_or_null("ResolutionRow")
	var insert_idx = res_row.get_index() + 1 if res_row else 2
	rows_vbox.add_child(row)
	rows_vbox.move_child(row, insert_idx)

func _apply_msaa_to_map_viewport(idx: int):
	var main = get_tree().current_scene
	if not main:
		return
	var vp = main.get_node_or_null("MapViewport")
	if vp is SubViewport:
		# Enum order: 0=MSAA_0X, 1=MSAA_2X, 2=MSAA_4X, 3=MSAA_8X
		var enum_vals = [Viewport.MSAA_DISABLED, Viewport.MSAA_2X, Viewport.MSAA_4X, Viewport.MSAA_8X]
		vp.msaa_2d = enum_vals[idx]

func _on_msaa_selected(idx: int):
	_apply_msaa_to_map_viewport(idx)
	_save_prefs()
