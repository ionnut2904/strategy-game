extends SceneTree
## Headless probe: verifies StyleBoxFlat shadow property types and theme loading.
## Run: godot --headless --path <project> -s res://tools/theme_probe.gd

func _initialize() -> void:
	print("GODOT_VERSION=", Engine.get_version_info())

	var sb := StyleBoxFlat.new()
	sb.shadow_size = 10
	sb.shadow_offset = Vector2i(0, 4)
	print("PROBE_SHADOW_OK size=", sb.shadow_size, " offset=", sb.shadow_offset, " offset_type=", typeof(sb.shadow_offset))

	var th: Theme = load("res://ui/theme/game_theme.tres")
	if th == null:
		print("THEME_LOAD=FAILED")
	else:
		print("THEME_LOAD=OK default_font_size=", th.default_font_size)
		var sb2: StyleBoxFlat = th.get_stylebox("normal", "Button")
		print("BUTTON_NORMAL_BG=", sb2.bg_color, " radius=", sb2.corner_radius_top_left, " shadow=", sb2.shadow_size)
	quit(0)