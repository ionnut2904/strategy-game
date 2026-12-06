extends SceneTree
## Regenerates res://ui/theme/game_theme.tres from UITheme.build_theme() so the
## runtime theme (project gui/theme/custom) always matches the token source.
## Run: godot --headless --log-file <log> --path <project> -s res://tools/regen_theme.gd

func _initialize() -> void:
	var theme := UITheme.build_theme()
	# Default output is the workspace root (sandbox-writable); the file is then
	# placed into the project via the editor/file tooling.
	var out := OS.get_environment("REGEN_OUT")
	if out == "":
		out = "E:/Projects/idk-demo/out_game_theme.tres"
	var err := ResourceSaver.save(theme, out)
	print("REGEN_THEME err=", err, " out=", out)
	quit(0)