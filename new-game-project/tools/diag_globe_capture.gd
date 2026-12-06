extends SceneTree
## Renders the live GlobeVectorMap land mesh focused on lon/lat targets and saves PNGs.
## NOTE: no compile-time references to autoload singletons or GlobeVectorMap, because
## -s scripts compile before autoloads register. Everything is runtime-loaded/dynamic.
## Run: godot --path new-game-project --resolution 1280x720 -s res://tools/diag_globe_capture.gd
## Env: CAP_TARGETS="lon,lat,dist;lon,lat,dist"  CAP_OUT=path prefix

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
var _targets: Array = []
var _cap_index := 0
var _phase := 0 # 0=wait gs, 1=setup done wait, 2=position cam, 3=capture
var _out_base := "E:/Projects/idk-demo/globe_cap"
var _gvm: Node = null
var _cam: Camera3D = null
var _fake: Node2D = null
var _ov_tex: Texture2D = null

func _initialize() -> void:
	var env_targets := OS.get_environment("CAP_TARGETS")
	if env_targets == "":
		_targets = [
			[95.0, 58.0, 2.55],   # Russia overview
			[100.0, 66.0, 1.75],  # Siberia zoom
			[179.0, 68.0, 1.75],  # antimeridian seam zoom
			[20.0, 20.0, 3.4],    # whole-globe-ish view
		]
	else:
		for part: String in env_targets.split(";"):
			var nums := part.split(",")
			if nums.size() == 3:
				_targets.append([float(nums[0]), float(nums[1]), float(nums[2])])
	var env_out := OS.get_environment("CAP_OUT")
	if env_out != "":
		_out_base = env_out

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

func _process(_delta: float) -> bool:
	_frames += 1

	if _phase == 0:
		var gs: Node = root.get_node_or_null("GameState")
		if gs == null or gs.get("countries").is_empty():
			return false
		var main_node := Node.new()
		root.add_child(main_node)
		_gvm.call("setup", main_node, _fake, Vector3(0.5, 0.7, 0.5).normalized(), _ov_tex)
		# Optional experiment: swap land shader cull_back -> cull_disabled
		if OS.get_environment("CAP_CULL") == "off":
			var lm: ShaderMaterial = _gvm.get("_land_mat")
			if lm and lm.shader:
				var sh := Shader.new()
				sh.code = (lm.shader as Shader).code.replace("cull_back", "cull_disabled")
				lm.shader = sh
		# Unshaded white land so geometry holes are visible without lighting confusion
		if OS.get_environment("CAP_UNSHADED") != "off":
			var land_mi: MeshInstance3D = _gvm.get("_land_mi")
			if land_mi:
				var dbg_mat := StandardMaterial3D.new()
				dbg_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
				dbg_mat.albedo_color = Color(0.92, 0.92, 0.88)
				land_mi.material_override = dbg_mat
		_phase = 1
		return false

	if _phase == 1:
		_phase = 2
		return false

	if _cap_index >= _targets.size():
		quit(0)
		return false

	if _phase == 2:
		var t: Array = _targets[_cap_index]
		var pos := ll_to_sphere(float(t[0]), float(t[1]), float(t[2]))
		_cam.position = pos
		_cam.look_at(Vector3.ZERO, Vector3.UP)
		var land_mat: ShaderMaterial = _gvm.get("_land_mat")
		if land_mat:
			land_mat.set_shader_parameter("light_direction", pos.normalized())
		_phase = 3
		return false

	# phase 3: capture
	var img := root.get_texture().get_image()
	var out := "%s_%d.png" % [_out_base, _cap_index]
	var err := img.save_png(out)
	print("CAP_SAVED ", out, " err=", err, " target=(", _targets[_cap_index], ")")
	_cap_index += 1
	_phase = 2
	return false