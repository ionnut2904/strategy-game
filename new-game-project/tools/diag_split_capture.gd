extends SceneTree
## Reproduces the split-country colour bug on the 3D globe.
## Adds a synthetic country owned by the player, then captures the globe twice:
##  - split_before.png: only colours marked dirty (what split_country_state does today)
##                      -> the new country is NOT emitted, so no colour patch appears
##  - split_after.png:  geometry also marked dirty (the proposed fix)
##                      -> the new country is emitted and palette-coloured with the owner colour
## Run (no --headless; needs a real RHI to capture):
##   godot --path new-game-project --resolution 1000x700 -s res://tools/diag_split_capture.gd

class FakeMap2D extends Node2D:
	var show_subdivisions := false
	var hovered_country_id := ""
	var hovered_subnational_id := ""
	var selected_countries_ids: Array = []
	var active_flashes := {}

static func ll_to_sphere(lon_deg: float, lat_deg: float, radius: float) -> Vector3:
	var lon_r := deg_to_rad(lon_deg)
	var lat_r := deg_to_rad(lat_deg)
	var cos_lat := cos(lat_r)
	return Vector3(-cos_lat * sin(lon_r) * radius, sin(lat_r) * radius, -cos_lat * cos(lon_r) * radius)

var _frames := 0
var _phase := 0
var _wait := 0
var _gvm: Node = null
var _cam: Camera3D = null
var _fake: Node2D = null
var _ov_tex: Texture2D = null
var _test_code := "ATL_test"

func _initialize() -> void:
	var ocean := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 1.0
	sm.height = 2.0
	sm.radial_segments = 128
	sm.rings = 64
	ocean.mesh = sm
	var ocean_mat := StandardMaterial3D.new()
	ocean_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ocean_mat.albedo_color = Color(0.045, 0.075, 0.13)
	ocean_mat.roughness = 0.9
	ocean.material_override = ocean_mat
	root.add_child(ocean)

	_cam = Camera3D.new()
	_cam.name = "CapCam"
	_cam.far = 100.0
	root.add_child(_cam)

	var gvm_node := Node3D.new()
	gvm_node.name = "GlobeVectorMap"
	gvm_node.set_script(load("res://scenes/globe_vector_map.gd"))
	root.add_child(gvm_node)
	_gvm = gvm_node

	_fake = FakeMap2D.new()
	root.add_child(_fake)

	var ov_img := Image.create(2, 2, false, Image.FORMAT_RGBA8)
	ov_img.fill(Color(0, 0, 0, 0))
	_ov_tex = ImageTexture.create_from_image(ov_img)

func _add_test_country():
	var gs: Node = root.get_node_or_null("GameState")
	# A 10x10 degree rectangle in the mid-Atlantic where no real country overlaps.
	var poly := PackedVector2Array([
		Vector2(-33.0, 27.0), Vector2(-23.0, 27.0), Vector2(-23.0, 37.0), Vector2(-33.0, 37.0)
	])
	gs.countries[_test_code] = {
		"id": _test_code,
		"name": "Atlantic Test",
		"owner": "player",
		"army_strength": 1,
		"polygons": [poly],
		"bounds": [],
		"center_2d": Vector2(-28.0, 32.0),
	}

func _process(_delta: float) -> bool:
	_frames += 1
	if _phase == 0:
		var gs: Node = root.get_node_or_null("GameState")
		if gs == null or gs.get("countries").is_empty():
			return false
		var main_node := Node.new()
		root.add_child(main_node)
		_gvm.call("setup", main_node, _fake, Vector3(0.5, 0.7, 0.5).normalized(), _ov_tex)
		_add_test_country()
		_cam.position = ll_to_sphere(-28.0, 32.0, 1.35)
		_cam.look_at(Vector3.ZERO, Vector3.UP)
		# Current behaviour: colours only, geometry NOT rebuilt.
		_gvm.call("mark_colors_dirty")
		_phase = 1
		_wait = 8
		return false
	if _phase == 1:
		if _wait > 0:
			_wait -= 1
			return false
		var img1 := root.get_texture().get_image()
		img1.save_png("E:/Projects/idk-demo/split_before.png")
		print("CAP_SAVED split_before.png colors_only=true")
		# The fix: also rebuild geometry so the new country is emitted + coloured.
		_gvm.call("mark_geometry_dirty")
		_phase = 2
		_wait = 8
		return false
	if _phase == 2:
		if _wait > 0:
			_wait -= 1
			return false
		var img2 := root.get_texture().get_image()
		img2.save_png("E:/Projects/idk-demo/split_after.png")
		print("CAP_SAVED split_after.png geometry_rebuilt=true")
		quit(0)
		return false
	return false