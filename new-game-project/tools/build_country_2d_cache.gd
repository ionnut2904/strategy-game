extends SceneTree
## build_country_2d_cache.gd — offline builder for the full-detail 2D Plan country fill cache.
##
## The 2D Plan country layer is the union of the adopted admin-1 regions (520,913 points).
## Godot's ear-clipping triangulator is superlinear on the huge rings (RUS 22,915 pts ~1.5 s;
## CAN 20,059 ~1 s), so the live renderer used a per-country point cap. This tool runs the
## renderer's exact country path with the cap disabled and serializes the resulting fill
## geometry + full Mercator pick rings. The renderer loads the cache, skips triangulation for
## the 201 base countries (full detail), and only falls back to the capped path for dynamic
## split children.
##
## Run:
##   godot --headless --path new-game-project -s res://tools/build_country_2d_cache.gd
## Writes:
##   <repo>/d16_country_2d_out/world_country_2d.bin
##   <repo>/d16_country_2d_out/country_2d_cache_report.json
## Then copy the .bin into new-game-project/assets/ (gated install), commit both the asset and
## this tool. Re-run after any world_regions.json / projection change.

const OUT_SUBDIR := "d16_country_2d_out"
const MAGIC := "C2D1"
const FORMAT_VERSION := 1

var _vm: Node = null
var _gs: Node = null
var _done := false
var _frames := 0


func _process(_delta: float) -> bool:
	_frames += 1
	if _done:
		return true
	if _frames < 2:
		return false
	_gs = root.get_node_or_null("GameState")
	if _gs == null or (_gs.get("countries") as Dictionary).is_empty():
		return false
	_done = true
	_build()
	quit(0)
	return true


func _build() -> void:
	var t0 := Time.get_ticks_usec()
	var countries: Dictionary = _gs.get("countries")
	var codes: Array = countries.keys()
	codes.sort()
	var vm_script: Script = load("res://scenes/vector_map_2d.gd")
	_vm = vm_script.new()
	# 0 = full detail (no COUNTRY_2D_TOTAL_POINT_CAP decimation).
	_vm.set("country_point_cap_override", 0)

	var out_dir := ProjectSettings.globalize_path("res://").path_join("../" + OUT_SUBDIR).simplify_path()
	var out_bin := out_dir.path_join("world_country_2d.bin")
	var out_report := out_dir.path_join("country_2d_cache_report.json")
	DirAccess.make_dir_recursive_absolute(out_dir)
	var file := FileAccess.open(out_bin, FileAccess.WRITE)
	if file == null:
		push_error("cannot open " + out_bin)
		return
	file.store_var({"magic": MAGIC, "version": FORMAT_VERSION, "countries": codes.size()}, false)

	var total_src_points := 0
	var total_fill_verts := 0
	var total_fill_indices := 0
	var total_merc_points := 0
	var total_merc_polys := 0
	var report_countries: Array = []
	for index in codes.size():
		var code := String(codes[index])
		var src_total := 0
		var src_rings := 0
		var src_sha_ctx := HashingContext.new()
		src_sha_ctx.start(HashingContext.HASH_SHA256)
		for poly: PackedVector2Array in countries[code]["polygons"]:
			src_total += poly.size()
			src_rings += 1
			src_sha_ctx.update(poly.to_byte_array())
		var src_sha := src_sha_ctx.finish().hex_encode()
		(_vm.get("_country_geo_cache") as Dictionary).erase(code)
		var entry: Dictionary = _vm.call("_ensure_country_geo_2d", code, 0)
		var fill_verts: PackedVector2Array = entry.get("fill_verts", PackedVector2Array())
		var fill_indices: PackedInt32Array = entry.get("fill_indices", PackedInt32Array())
		var merc_polys: Array = entry.get("merc_polys", [])
		var wrap_offsets: Array = entry.get("wrap_offsets", [0.0])
		var merc_points := 0
		for poly: PackedVector2Array in merc_polys:
			merc_points += poly.size()
		var payload := {
			"code": code,
			"src_points": src_total,
			"src_rings": src_rings,
			"src_sha": src_sha,
			"fill_verts": fill_verts,
			"fill_indices": fill_indices,
			"merc_polys": merc_polys,
			"wrap_offsets": wrap_offsets,
		}
		file.store_var(payload, false)
		total_src_points += src_total
		total_fill_verts += fill_verts.size()
		total_fill_indices += fill_indices.size()
		total_merc_points += merc_points
		total_merc_polys += merc_polys.size()
		report_countries.append({
			"code": code,
			"src_points": src_total,
			"src_rings": src_rings,
			"fill_verts": fill_verts.size(),
			"fill_indices": fill_indices.size(),
			"merc_polys": merc_polys.size(),
			"merc_points": merc_points,
		})
		if index % 25 == 0:
			print("COUNTRY2D|PROGRESS|", index + 1, "/", codes.size(), "|", code,
				"|fill_verts=", fill_verts.size(), "|merc_points=", merc_points)
	file.close()
	var elapsed_ms := float(Time.get_ticks_usec() - t0) / 1000.0
	var report := {
		"magic": MAGIC,
		"version": FORMAT_VERSION,
		"countries": codes.size(),
		"total_src_points": total_src_points,
		"total_fill_verts": total_fill_verts,
		"total_fill_indices": total_fill_indices,
		"total_merc_polys": total_merc_polys,
		"total_merc_points": total_merc_points,
		"elapsed_ms": snappedf(elapsed_ms, 1.0),
		"bin_bytes": FileAccess.get_file_as_bytes(out_bin).size(),
		"countries_report": report_countries,
	}
	var rf := FileAccess.open(out_report, FileAccess.WRITE)
	if rf != null:
		rf.store_string(JSON.stringify(report, "  "))
		rf.close()
	print("COUNTRY2D|DONE|countries=", codes.size(), "|src_points=", total_src_points,
		"|fill_verts=", total_fill_verts, "|fill_indices=", total_fill_indices,
		"|merc_polys=", total_merc_polys, "|merc_points=", total_merc_points,
		"|bytes=", report["bin_bytes"], "|ms=", snappedf(elapsed_ms, 1.0))
