extends Node3D

# Handles dragging (Right Click), zoom (Mouse Wheel), and rotation/zoom smoothing.

@export var rotate_speed := 0.005
@export var zoom_speed := 0.1
@export var min_zoom := 1.18
@export var max_zoom := 5.0
@export var min_zoom_rotation_scale := 0.3
const ZOOM_STEP := 1.18

# Camera smoothing targets
var target_rotation_y: float = 0.0
var target_rotation_x: float = 0.0
var target_zoom: float = 3.0

var dragging_camera := false

@onready var camera_gimbal_x: Node3D = $CameraGimbalX
@onready var camera: Camera3D = $CameraGimbalX/Camera3D

signal drag_started
signal drag_ended
signal zoom_in_to_2d_requested

var _zoom_transition_cooldown: float = 0.0

func _ready() -> void:
	target_rotation_y = rotation.y
	target_rotation_x = camera_gimbal_x.rotation.x
	target_zoom = camera.position.z

func _unhandled_input(event: InputEvent) -> void:
	# Camera rotation with Right Click dragging
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_RIGHT:
			if event.pressed:
				dragging_camera = true
				drag_started.emit()
			else:
				dragging_camera = false
				drag_ended.emit()
				
		elif event.button_index == MOUSE_BUTTON_WHEEL_UP and event.pressed:
			var dist_to_surf := maxf(0.02, target_zoom - 1.0)
			# Auto-switch to the 2D Plan only when the Auto radio is enabled; otherwise just zoom in
			if GameState.auto_2d_on_scroll and target_zoom <= min_zoom + 0.025 and _zoom_transition_cooldown <= 0.0:
				_zoom_transition_cooldown = 0.35
				zoom_in_to_2d_requested.emit()
			else:
				target_zoom = clampf(1.0 + dist_to_surf / ZOOM_STEP, min_zoom, max_zoom)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN and event.pressed:
			var dist_to_surf := maxf(0.02, target_zoom - 1.0)
			target_zoom = clampf(1.0 + dist_to_surf * ZOOM_STEP, min_zoom, max_zoom)
			
	elif event is InputEventMouseMotion and dragging_camera:
		var t = (camera.position.z - min_zoom) / (max_zoom - min_zoom)
		var dynamic_rotate_speed = rotate_speed * lerp(min_zoom_rotation_scale, 1.0, clamp(t, 0.0, 1.0))
		target_rotation_y += -event.relative.x * dynamic_rotate_speed
		target_rotation_y = wrapf(target_rotation_y, -PI, PI)
		target_rotation_x += -event.relative.y * dynamic_rotate_speed
		target_rotation_x = clamp(target_rotation_x, -PI/2.5, PI/2.5)

func _process(delta: float) -> void:
	if _zoom_transition_cooldown > 0.0:
		_zoom_transition_cooldown = maxf(0.0, _zoom_transition_cooldown - delta)
	# Smooth camera rotation and zoom (frame-rate independent exponential smoothing)
	var weight = 1.0 - exp(-10.0 * delta)
	rotation.y = lerp_angle(rotation.y, target_rotation_y, weight)
	camera_gimbal_x.rotation.x = lerp(camera_gimbal_x.rotation.x, target_rotation_x, weight)
	camera.position.z = lerp(camera.position.z, target_zoom, weight)
	
	# Force Y and Z rotations of camera_gimbal_x to be 0 to completely prevent roll
	camera_gimbal_x.rotation.y = 0.0
	camera_gimbal_x.rotation.z = 0.0
	rotation.x = 0.0
	rotation.z = 0.0
