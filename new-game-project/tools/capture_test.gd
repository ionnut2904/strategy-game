extends SceneTree
## Feasibility test: can we render windowed and capture a PNG?
## Run: godot --path <project> -s res://tools/capture_test.gd

var _frames := 0

func _initialize() -> void:
	var bg := ColorRect.new()
	bg.color = Color(0.1, 0.2, 0.35)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_child(bg)
	var lbl := Label.new()
	lbl.text = "CAPTURE OK"
	lbl.add_theme_font_size_override("font_size", 32)
	root.add_child(lbl)

func _process(_delta: float) -> bool:
	_frames += 1
	if _frames >= 3:
		var img := root.get_texture().get_image()
		var err := img.save_png("E:/Projects/idk-demo/capture_test.png")
		print("CAPTURE_SAVED err=", err, " size=", img.get_size())
		quit(0)
	return false