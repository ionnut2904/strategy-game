extends SceneTree

## diag_country_ring_tri.gd — per-ring Geometry2D.triangulate_polygon gate for the country
## layer. Prints every untriangulable ring (code/index/points/area) and ranks the slowest
## rings. Unset COUNTRY_CANDIDATE = shipped assets/world_regions.json; set it to test a staged
## candidate before install.

var _frames := 0


func _process(_delta: float) -> bool:
	_frames += 1
	if _frames < 2:
		return false
	var path := OS.get_environment("COUNTRY_CANDIDATE")
	if path == "":
		path = "res://assets/world_regions.json"
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		print("RINGTRI|FAIL|cannot open ", path)
		quit(1)
		return true
	var data = JSON.parse_string(file.get_as_text())
	file.close()
	if typeof(data) != TYPE_DICTIONARY:
		print("RINGTRI|FAIL|not a dict")
		quit(1)
		return true
	var ranked: Array = []
	var bad: Array = []
	var by_country: Dictionary = {}
	var empty := 0
	for code: String in (data as Dictionary).keys():
		var total_us := 0
		for ring_index in (data[code]["polygons"] as Array).size():
			var raw: Array = data[code]["polygons"][ring_index]
			var pts := PackedVector2Array()
			for pt in raw:
				pts.append(Vector2(float(pt[0]), float(pt[1])))
			if pts.size() < 3:
				continue
			var t0 := Time.get_ticks_usec()
			var tris := Geometry2D.triangulate_polygon(pts)
			var dt := Time.get_ticks_usec() - t0
			total_us += dt
			if tris.is_empty():
				empty += 1
				var area := 0.0
				for k in pts.size():
					var a := pts[k]
					var b := pts[(k + 1) % pts.size()]
					area += a.x * b.y - b.x * a.y
				bad.append([code, ring_index, pts.size(), absf(area) * 0.5])
			ranked.append([dt, code, ring_index, pts.size()])
		by_country[code] = total_us
	ranked.sort_custom(func(a, b) -> bool: return int(a[0]) > int(b[0]))
	print("RINGTRI|rings=", ranked.size(), "|empty=", empty)
	for row in bad:
		print("RINGTRI|EMPTY|", row[0], "|ring=", row[1], "|pts=", row[2], "|area=", snappedf(float(row[3]), 4))
	for i in mini(15, ranked.size()):
		print("RINGTRI|SLOW|rank=", i + 1, "|", ranked[i][1], "|ring=", ranked[i][2],
			"|pts=", ranked[i][3], "|ms=", snappedf(float(ranked[i][0]) / 1000.0, 0.1))
	var country_rows: Array = []
	for code: String in by_country.keys():
		country_rows.append([by_country[code], code])
	country_rows.sort_custom(func(a, b) -> bool: return int(a[0]) > int(b[0]))
	for i in mini(10, country_rows.size()):
		print("RINGTRI|COUNTRY|rank=", i + 1, "|", country_rows[i][1],
			"|ms=", snappedf(float(country_rows[i][0]) / 1000.0, 0.1))
	quit(0)
	return true
