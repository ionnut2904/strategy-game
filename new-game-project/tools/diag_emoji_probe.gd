extends SceneTree
## Renders emoji + control strings with ThemeDB.fallback_font via draw_string and saves a PNG.
## Used to decide whether 2D map icons can use emoji glyphs or must be vector-drawn.
## NOTE: run WITHOUT --headless (dummy RHI has no textures):
## godot --path new-game-project --resolution 800x600 -s res://tools/diag_emoji_probe.gd

var _sv: SubViewport = null
var _phase := 0
var _frames := 0

func _process(_delta: float) -> bool:
	_frames += 1
	if _phase == 0:
		_sv = SubViewport.new()
		_sv.size = Vector2i(640, 160)
		_sv.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		var ci := Node2D.new()
		var font := ThemeDB.fallback_font
		ci.draw.connect(func():
			ci.draw_string(font, Vector2(10, 56), "🛡️ 🏭 📡 📦 ⚔️ 🏗️", HORIZONTAL_ALIGNMENT_LEFT, -1, 40, Color.WHITE)
			ci.draw_string(font, Vector2(10, 128), "ABC XYZ 123", HORIZONTAL_ALIGNMENT_LEFT, -1, 40, Color.WHITE)
		)
		_sv.add_child(ci)
		root.add_child(_sv)
		_phase = 1
		return false
	if _phase == 1 and _frames >= 4:
		var tex := _sv.get_texture()
		if tex == null:
			print("EMOJI_PROBE_NULL_TEXTURE")
			quit(0)
			return true
		var img := tex.get_image()
		if img == null:
			print("EMOJI_PROBE_NULL_IMAGE")
			quit(0)
			return true
		var err := img.save_png("E:/Projects/idk-demo/emoji_probe.png")
		print("EMOJI_PROBE_SAVED err=", err, " size=", img.get_size())
		quit(0)
		return true
	if _frames > 60:
		print("EMOJI_PROBE_TIMEOUT")
		quit(0)
		return true
	return false