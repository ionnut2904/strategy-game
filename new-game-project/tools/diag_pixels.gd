extends SceneTree
## Prints pixel colors of two images at given coords: godot --path . --headless -s res://tools/diag_pixels.gd -- A.png B.png x,y x,y
var _done := false

func _process(_d: float) -> bool:
	if _done:
		return false
	_done = true
	var args := OS.get_cmdline_user_args()
	var ia := Image.load_from_file(args[0])
	var ib := Image.load_from_file(args[1])
	for i in range(2, args.size()):
		var parts := args[i].split(",")
		var x := int(parts[0])
		var y := int(parts[1])
		var ca := ia.get_pixel(x, y)
		var cb := ib.get_pixel(x, y)
		print("pixel %d,%d  A=(%.3f,%.3f,%.3f)  B=(%.3f,%.3f,%.3f)" % [x, y, ca.r, ca.g, ca.b, cb.r, cb.g, cb.b])
	quit(0)
	return false