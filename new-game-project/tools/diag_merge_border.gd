extends SceneTree
## Reproduces the "split line persists after full conquest" bug.
## A merged-back country is stored as two ADJACENT polygons sharing the old split edge.
## The globe country-border pass draws each polygon's outline with no edge dedup, so the
## shared internal edge is drawn twice -> a visible line inside one country.
## Also adds a neighbouring country to confirm true international borders are unaffected.
## Run (no --headless): godot --path new-game-project --resolution 1000x700 -s res://tools/diag_merge_border.gd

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

static func rect(x0: float, y0: float, x1: float, y1: float) -> PackedVector2Array:
	return PackedVector2Array([Vector2(x0, y0), Vector2(x1, y0), Vector2(x1, y1), Vector2(x0, y1)])

var _phase := 0
var _wait := 0
var _gvm: Node = null
var _cam: Camera3D = null
var _fake: Node2D = null
var _ov_tex: Texture2D = null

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

func _add_countries():
	var gs: Node = root.get_node_or_null("GameState")
	# Player country stored as TWO adjacent rectangles sharing the edge at x=-27 (a merged-back split).
	gs.countries["TEST_merge"] = {
		"id": "TEST_merge", "name": "Merge Test", "owner": "player", "army_strength": 1,
		"polygons": [rect(-32.0, 28.0, -27.0, 36.0), rect(-27.0, 28.0, -22.0, 36.0)],
		"bounds": [], "center_2d": Vector2(-27.0, 32.0),
	}
	# A neighbouring country (ai_red) sharing the edge at x=-22 -> a true international border.
	gs.countries["TEST_neighbor"] = {
		"id": "TEST_neighbor", "name": "Neighbor Test", "owner": "ai_red", "army_strength": 1,
		"polygons": [rect(-22.0, 28.0, -17.0, 36.0)],
		"bounds": [], "center_2d": Vector2(-19.5, 32.0),
	}

func _process(_delta: float) -> bool:
	if _phase == 0:
		var gs: Node = root.get_node_or_null("GameState")
		if gs == null or gs.get("countries").is_empty():
			return false
		var main_node := Node.new()
		root.add_child(main_node)
		_gvm.call("setup", main_node, _fake, Vector3(0.5, 0.7, 0.5).normalized(), _ov_tex)
		_add_countries()
		_cam.position = ll_to_sphere(-24.5, 32.0, 1.30)
		_cam.look_at(Vector3.ZERO, Vector3.UP)
		_gvm.call("mark_geometry_dirty")
		_phase = 1
		_wait = 8
		return false
	if _phase == 1:
		if _wait > 0:
			_wait -= 1
			return false
		var img := root.get_texture().get_image()
		img.save_png("E:/Projects/idk-demo/merge_border.png")
		print("CAP_SAVED merge_border.png")
		quit(0)
		return false
	return false