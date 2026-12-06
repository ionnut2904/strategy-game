extends Node
## TEMPORARY diagnostic autoload: aims the live game camera at lon/lat targets with the
## real render stack (real shaders, overlay texture, atmosphere) and captures window PNGs.
## Wired into project.godot as autoload DiagGameCapture; remove the autoload line after use.

var _t := 0.0
var _stage := 0
var _t_stage := 0.0
var _targets: Array = [[95.0, 58.0, 2.2], [100.0, 66.0, 1.6], [179.0, 66.0, 1.6]]

func _process(delta: float) -> void:
	_t += delta
	if _stage >= _targets.size() * 2:
		return
	var main: Node = get_tree().root.get_node_or_null("Main")
	if main == null:
		return
	if _stage == 0:
		if _t < 1.5:
			return
		main.get_node("UI").visible = false
		_aim(main, _targets[0])
		_t_stage = _t
		_stage = 1
		return
	if _stage % 2 == 1:
		if _t - _t_stage < 2.0:
			return
		var idx := int((_stage - 1) / 2)
		var img := get_viewport().get_texture().get_image()
		var out := "E:/Projects/idk-demo/game_cap_%d.png" % idx
		var err := img.save_png(out)
		print("GAME_CAP_SAVED ", out, " err=", err, " target=", _targets[idx])
		var next := idx + 1
		if next < _targets.size():
			_aim(main, _targets[next])
			_stage += 1
			_t_stage = _t
		else:
			_stage = _targets.size() * 2
			get_tree().quit(0)
		return
	# stage even: aiming already done, waiting handled above
	_stage += 1
	_t_stage = _t

func _aim(main: Node, t: Array) -> void:
	var lon_r := deg_to_rad(float(t[0]))
	var lat_r := deg_to_rad(float(t[1]))
	var dist := float(t[2])
	var ctrl := main.get_node("CameraGimbalY")
	ctrl.rotation.y = lon_r
	ctrl.target_rotation_y = lon_r
	var gx := ctrl.get_node("CameraGimbalX")
	gx.rotation.x = -lat_r
	ctrl.target_rotation_x = -lat_r
	var cam := gx.get_node("Camera3D")
	cam.position.z = dist
	ctrl.target_zoom = dist
	var cos_lat := cos(lat_r)
	var dir := Vector3(cos_lat * sin(lon_r), sin(lat_r), cos_lat * cos(lon_r))
	var gvm: Node = main.get_node("GlobeMeshInstance/GlobeVectorMap")
	if gvm:
		var lm: ShaderMaterial = gvm.get("_land_mat")
		if lm:
			lm.set_shader_parameter("light_direction", dir)
		var cm: ShaderMaterial = gvm.get("_country_border_mat")
		if cm:
			cm.set_shader_parameter("light_direction", dir)
		var sm: ShaderMaterial = gvm.get("_sub_border_mat")
		if sm:
			sm.set_shader_parameter("light_direction", dir)
	var gm := main.get_node("GlobeMeshInstance")
	if gm and gm.material_override is ShaderMaterial:
		(gm.material_override as ShaderMaterial).set_shader_parameter("light_direction", dir)