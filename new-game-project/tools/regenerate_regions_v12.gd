extends SceneTree

## regenerate_regions_v12.gd — D16 Leg 2e candidate / Leg 2g raw-adoption entry point.
##
## The heavy geometry (topology-preserving simplify, dissolve, keyhole bridge) runs in
## tools/regenerate_regions_v12.py with shapely + the repo's parse_ne_admin1 bridge. This
## SceneTree tool is the Godot-side entry point and validator:
##
##   godot --headless --path new-game-project -s res://tools/regenerate_regions_v12.gd
##       -> Python dry run (no files written)
##   ... -s res://tools/regenerate_regions_v12.gd -- --write-candidate
##       -> writes ONLY d16_v12_candidate/ at the repo root
##   ... -s res://tools/regenerate_regions_v12.gd -- --keep-all
##       -> Leg 2g raw dry run (4,591 regions; no files written)
##   ... -s res://tools/regenerate_regions_v12.gd -- --keep-all --write-staging
##       -> writes ONLY d16_leg2g_out/ at the repo root
##   ... -s res://tools/regenerate_regions_v12.gd -- --seal-staging
##       -> verifies d16_leg2g_out/ and writes its install manifest
##   ... -- --check
##       -> validates the default candidate; no writes
##   ... -- --check --candidate=E:\path\to\candidate.json
##
## The validator checks: 201-country coverage, exact region schema, id/key match, non-empty
## polygons, center_2d inside its rings (even-odd), and every parser keyholed enclave test
## point excluded. Triangulation/keyhole-ring probes remain in diag_ne_admin1_keyhole.gd.

const DEFAULT_CANDIDATE := "E:\\Projects\\idk-demo\\d16_v12_candidate\\world_regions_subnational_v12_candidate.json"
const RAW_CANDIDATE := "E:\\Projects\\idk-demo\\d16_leg2g_out\\world_regions_subnational.json"
const COUNTRY_PATH := "res://assets/world_regions.json"
const KEYHOLE_PATH := "res://assets/data_sources/provisional/ne_admin1_keyhole_report.json"
const ALLOWED_KEYS := ["id", "name", "parent_country", "center_2d", "polygons", "tags", "logistics_penalty"]


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var check := false
	var write_candidate := false
	var keep_all := false
	var write_staging := false
	var seal_staging := false
	var install_authoritative := false
	var candidate_path := DEFAULT_CANDIDATE
	for arg in args:
		if arg == "--check":
			check = true
		elif arg == "--write-candidate":
			write_candidate = true
		elif arg == "--keep-all":
			keep_all = true
		elif arg == "--write-staging":
			write_staging = true
		elif arg == "--seal-staging":
			seal_staging = true
		elif arg == "--install-authoritative":
			install_authoritative = true
		elif arg.begins_with("--candidate="):
			candidate_path = arg.substr("--candidate=".length())
		elif arg == "--help" or arg == "-h":
			_print_usage()
			quit(0)
			return
	if keep_all and check and candidate_path == DEFAULT_CANDIDATE:
		candidate_path = RAW_CANDIDATE
	if check:
		quit(_check_candidate(candidate_path))
		return
	quit(_run_python(write_candidate, keep_all, write_staging, seal_staging, install_authoritative))


func _print_usage() -> void:
	print("REGEN_V12|USAGE|default=dry-run|--write-candidate|--keep-all [--write-staging]|--seal-staging|--install-authoritative|--check [--candidate=PATH]")


func _run_python(write_candidate: bool, keep_all: bool, write_staging: bool,
		seal_staging: bool, install_authoritative: bool) -> int:
	var script := ProjectSettings.globalize_path("res://tools/regenerate_regions_v12.py")
	var args: Array = [script]
	if write_candidate:
		args.append("--write-candidate")
	if keep_all:
		args.append("--keep-all")
	if write_staging:
		args.append("--write-staging")
	if seal_staging:
		args.append("--seal-staging")
	if install_authoritative:
		args.append("--install-authoritative")
	var output: Array = []
	var code := OS.execute("python", args, output, true)
	for line in output:
		print(String(line))
	return int(code)


func _check_candidate(path: String) -> int:
	var data = _load_json(path)
	if typeof(data) != TYPE_DICTIONARY or (data as Dictionary).is_empty():
		print("REGEN_V12|CHECK|FAIL|cannot load candidate: ", path)
		return 1
	var candidate: Dictionary = data
	var countries: Dictionary = _load_json(COUNTRY_PATH)
	if typeof(countries) != TYPE_DICTIONARY:
		print("REGEN_V12|CHECK|FAIL|cannot load countries")
		return 1
	var counts: Dictionary = {}
	var bad_schema := 0
	var bad_center := 0
	var ring_total := 0
	var point_total := 0
	for rid: String in candidate.keys():
		var entry = candidate[rid]
		if typeof(entry) != TYPE_DICTIONARY:
			bad_schema += 1
			continue
		if String(entry.get("id", "")) != rid:
			bad_schema += 1
		for key: String in entry.keys():
			if not ALLOWED_KEYS.has(key):
				bad_schema += 1
		var parent := String(entry.get("parent_country", ""))
		counts[parent] = int(counts.get(parent, 0)) + 1
		var polygons: Array = entry.get("polygons", [])
		if polygons.is_empty():
			bad_schema += 1
			continue
		ring_total += polygons.size()
		var inside := false
		var center = entry.get("center_2d", [])
		if typeof(center) == TYPE_ARRAY and (center as Array).size() >= 2:
			var p := Vector2(float(center[0]), float(center[1]))
			for ring in polygons:
				if typeof(ring) != TYPE_ARRAY:
					bad_schema += 1
					continue
				point_total += (ring as Array).size()
				if _point_in_ring(p, ring):
					inside = true
		if not inside:
			bad_center += 1
	var missing: Array = []
	for code: String in countries.keys():
		if int(counts.get(code, 0)) == 0:
			missing.append(code)
	var keyhole: Dictionary = _load_json(KEYHOLE_PATH).get("regions", {})
	var excluded := 0
	var keyholed := 0
	for rid: String in keyhole.keys():
		if not candidate.has(rid):
			continue
		var polygons: Array = candidate[rid].get("polygons", [])
		for poly: Dictionary in keyhole[rid]:
			for hole: Dictionary in poly.get("holes", []):
				if hole.get("action") != "keyholed":
					continue
				keyholed += 1
				var test = hole.get("test_point", [])
				if typeof(test) != TYPE_ARRAY or (test as Array).size() < 2:
					continue
				var p := Vector2(float(test[0]), float(test[1]))
				var inside := false
				for ring in polygons:
					if _point_in_ring(p, ring):
						inside = true
						break
				if not inside:
					excluded += 1
	print("REGEN_V12|CHECK|regions=%d|countries=%d|missing=%d|bad_schema=%d|bad_center=%d|rings=%d|points=%d|keyholed=%d|excluded=%d"
		% [candidate.size(), counts.size(), missing.size(), bad_schema, bad_center, ring_total, point_total,
			keyholed, excluded])
	if not missing.is_empty():
		print("REGEN_V12|CHECK|MISSING|", ",".join(missing))
	var ok := missing.is_empty() and bad_schema == 0 and bad_center == 0 and keyholed > 0 and excluded == keyholed
	print("REGEN_V12|CHECK|" + ("PASS" if ok else "FAIL"))
	return 0 if ok else 1


func _point_in_ring(p: Vector2, ring: Array) -> bool:
	var n := ring.size()
	if n < 3:
		return false
	var inside := false
	var j := n - 1
	for i: int in n:
		var a := Vector2(float(ring[i][0]), float(ring[i][1]))
		var b := Vector2(float(ring[j][0]), float(ring[j][1]))
		if (a.y > p.y) != (b.y > p.y):
			var x_cross := (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x
			if p.x < x_cross:
				inside = not inside
		j = i
	return inside


func _load_json(path: String) -> Variant:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {}
	var parsed = JSON.parse_string(file.get_as_text())
	return parsed if parsed != null else {}
