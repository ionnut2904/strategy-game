extends SceneTree
## Theme preview showcase. Builds a representative menu screen using the live
## theme (loaded via project gui/theme/custom) and captures a PNG so the design
## can be reviewed without opening the editor.
## Run: godot --path <project> --resolution 1080x680 -s res://tools/preview.gd
## Output path from env PREVIEW_OUT (default E:/Projects/idk-demo/preview.png).

var _frames := 0

func _initialize() -> void:
	# Use the live token source directly so the preview reflects ui_theme.gd
	# without needing the project .tres copied yet.
	root.theme = UITheme.build_theme()

	# Simulated map backdrop with variation so frosted translucency is visible.
	var grad := Gradient.new()
	grad.colors = PackedColorArray([Color(0.05, 0.09, 0.14), Color(0.09, 0.15, 0.21), Color(0.06, 0.11, 0.16)])
	grad.offsets = PackedFloat32Array([0.0, 0.5, 1.0])
	var gtex := GradientTexture2D.new()
	gtex.gradient = grad
	gtex.fill = GradientTexture2D.FILL_LINEAR
	gtex.fill_from = Vector2(0, 0)
	gtex.fill_to = Vector2(1, 1)
	var bg := TextureRect.new()
	bg.texture = gtex
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_child(bg)

	# Soft "landmass" patches to show the scene reading through the glass.
	var patches := [
		[Vector2(120, 320), Vector2(420, 300), Color(0.11, 0.21, 0.27, 0.45)],
		[Vector2(620, 90), Vector2(380, 260), Color(0.09, 0.17, 0.23, 0.40)],
		[Vector2(760, 430), Vector2(300, 220), Color(0.12, 0.22, 0.28, 0.35)],
	]
	for p in patches:
		var c := ColorRect.new()
		c.color = p[2]
		c.position = p[0]
		c.size = p[1]
		root.add_child(c)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_child(center)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 24)
	center.add_child(row)

	# ---- Left: main menu card ----
	var menu := PanelContainer.new()
	menu.theme_type_variation = &"ModalPanel"
	menu.custom_minimum_size = Vector2(400, 0)
	row.add_child(menu)
	var mv := VBoxContainer.new()
	mv.add_theme_constant_override("separation", 12)
	menu.add_child(mv)

	var title := Label.new()
	title.text = "CONQUEST GLOBE"
	title.theme_type_variation = &"TitleLabel"
	title.add_theme_font_size_override("font_size", 30)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	mv.add_child(title)

	var sub := Label.new()
	sub.text = "Alternate History Grand Strategy"
	sub.theme_type_variation = &"MutedLabel"
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	mv.add_child(sub)

	mv.add_child(HSeparator.new())

	var sec_player := Label.new()
	sec_player.text = "COMMANDER"
	sec_player.theme_type_variation = &"SectionLabel"
	mv.add_child(sec_player)

	var name_edit := LineEdit.new()
	name_edit.text = "Player"
	mv.add_child(name_edit)

	var sec_audio := Label.new()
	sec_audio.text = "AUDIO"
	sec_audio.theme_type_variation = &"SectionLabel"
	mv.add_child(sec_audio)

	var vol := HSlider.new()
	vol.min_value = 0
	vol.max_value = 1
	vol.value = 0.7
	vol.custom_minimum_size = Vector2(0, 24)
	mv.add_child(vol)

	var chk := CheckButton.new()
	chk.text = "VSync"
	chk.button_pressed = true
	mv.add_child(chk)

	mv.add_child(HSeparator.new())

	var cta := Button.new()
	cta.text = "Start Alternate Campaign"
	cta.theme_type_variation = &"AccentButton"
	cta.custom_minimum_size = Vector2(0, 46)
	cta.add_theme_font_size_override("font_size", 16)
	mv.add_child(cta)

	var load_btn := Button.new()
	load_btn.text = "Load Campaign"
	load_btn.custom_minimum_size = Vector2(0, 38)
	mv.add_child(load_btn)

	var settings_btn := Button.new()
	settings_btn.text = "Settings"
	settings_btn.custom_minimum_size = Vector2(0, 38)
	mv.add_child(settings_btn)

	var quit_btn := Button.new()
	quit_btn.text = "Quit"
	quit_btn.theme_type_variation = &"DangerButton"
	quit_btn.custom_minimum_size = Vector2(0, 38)
	mv.add_child(quit_btn)

	# ---- Right: component column ----
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 16)
	col.custom_minimum_size = Vector2(320, 0)
	row.add_child(col)

	# Glass panel (leaderboard-like)
	var glass := PanelContainer.new()
	glass.theme_type_variation = &"GlassPanel"
	col.add_child(glass)
	var gv := VBoxContainer.new()
	gv.add_theme_constant_override("separation", 6)
	glass.add_child(gv)
	var gtitle := Label.new()
	gtitle.text = "STANDINGS"
	gtitle.theme_type_variation = &"SectionLabel"
	gv.add_child(gtitle)
	for i in range(3):
		var h := HBoxContainer.new()
		h.add_theme_constant_override("separation", 10)
		gv.add_child(h)
		var nm := Label.new()
		nm.text = ["Blue Coalition", "Rose Pact", "Green Accord"][i]
		nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		h.add_child(nm)
		var pts := Label.new()
		pts.text = ["120", "98", "74"][i]
		pts.theme_type_variation = &"GoldLabel"
		pts.add_theme_font_size_override("font_size", 13)
		h.add_child(pts)
	var gold_note := Label.new()
	gold_note.text = "Command Points: 12"
	gold_note.theme_type_variation = &"GoldLabel"
	gv.add_child(gold_note)

	# Button row: icon / slot / active slot
	var brow := HBoxContainer.new()
	brow.add_theme_constant_override("separation", 8)
	col.add_child(brow)
	var ib := Button.new()
	ib.text = "⚙"
	ib.theme_type_variation = &"IconButton"
	ib.custom_minimum_size = Vector2(40, 40)
	brow.add_child(ib)
	var sb := Button.new()
	sb.text = "Pause"
	sb.theme_type_variation = &"SlotButton"
	sb.custom_minimum_size = Vector2(70, 40)
	brow.add_child(sb)
	var sa := Button.new()
	sa.text = "Play"
	sa.theme_type_variation = &"SlotActiveButton"
	sa.custom_minimum_size = Vector2(70, 40)
	brow.add_child(sa)

	# Pill + toast + gold card
	var pill := PanelContainer.new()
	pill.theme_type_variation = &"PillPanel"
	col.add_child(pill)
	var pl := Label.new()
	pl.text = "Turn 14 — Logistics phase"
	pl.theme_type_variation = &"MutedLabel"
	pl.add_theme_font_size_override("font_size", 12)
	pill.add_child(pl)

	var toast := PanelContainer.new()
	toast.theme_type_variation = &"ToastPanel"
	col.add_child(toast)
	var tl := Label.new()
	tl.text = "Factory built in Paris"
	tl.theme_type_variation = &"MutedLabel"
	toast.add_child(tl)

	var gcard := PanelContainer.new()
	gcard.theme_type_variation = &"GoldCardPanel"
	col.add_child(gcard)
	var gcv := VBoxContainer.new()
	gcv.add_theme_constant_override("separation", 2)
	gcard.add_child(gcv)
	var gt := Label.new()
	gt.text = "Achievement Unlocked"
	gt.theme_type_variation = &"GoldLabel"
	gt.add_theme_font_size_override("font_size", 14)
	gcv.add_child(gt)
	var gd := Label.new()
	gd.text = "Conquer a continent"
	gd.theme_type_variation = &"MutedLabel"
	gd.add_theme_font_size_override("font_size", 12)
	gcv.add_child(gd)

func _process(_delta: float) -> bool:
	_frames += 1
	if _frames >= 4:
		var out := OS.get_environment("PREVIEW_OUT")
		if out == "":
			out = "E:/Projects/idk-demo/preview.png"
		var img := root.get_texture().get_image()
		var err := img.save_png(out)
		print("PREVIEW_SAVED err=", err, " size=", img.get_size(), " out=", out)
		quit(0)
	return false