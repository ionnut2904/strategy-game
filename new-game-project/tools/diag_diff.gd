extends SceneTree
## Diffs two PNGs pixel-wise and saves a red-marked diff image + counts.
## Run: godot --headless -s res://tools/diag_diff.gd -- A.png B.png
## Env DIFF_OUT for output path.

var _done := false

func _process(_d: float) -> bool:
	if _done:
		return false
	_done = true
	var args := OS.get_cmdline_user_args()
	var pa := args[0] if args.size() > 0 else "E:/Projects/idk-demo/globe_cullon__1.png"
	var pb := args[1] if args.size() > 1 else "E:/Projects/idk-demo/globe_nocull__1.png"
	var out_path := OS.get_environment("DIFF_OUT")
	if out_path == "":
		out_path = "E:/Projects/idk-demo/diff_cull.png"
	var ia := Image.load_from_file(pa)
	var ib := Image.load_from_file(pb)
	if ia == null or ib == null:
		print("DIFF_LOAD_FAIL ", ia == null, " ", ib == null)
		quit(1)
		return false
	var w := ia.get_width()
	var h := ia.get_height()
	var diff := Image.create(w, h, false, Image.FORMAT_RGBA8)
	var count := 0
	var first := Vector2i(-1, -1)
	for y in range(h):
		for x in range(w):
			var ca := ia.get_pixel(x, y)
			var cb := ib.get_pixel(x, y)
			var d := absf(ca.r - cb.r) + absf(ca.g - cb.g) + absf(ca.b - cb.b)
			if d > 0.05:
				count += 1
				diff.set_pixel(x, y, Color(1, 0, 0, 1))
				if first.x < 0:
					first = Vector2i(x, y)
			else:
				diff.set_pixel(x, y, Color(0, 0, 0, 1))
	diff.save_png(out_path)
	print("DIFF pixels=", count, " of ", w * h, " first=", first, " out=", out_path)
	quit(0)
	return false