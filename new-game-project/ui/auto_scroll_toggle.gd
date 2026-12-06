extends Button
class_name AutoScrollToggle

## Tiny theme-styled toggle switch used as the "Auto" radio inside the 2D Plan slot
## button. Toggling it enables/disables scroll-based auto switching between the 3D
## globe and the 2D Plan (GameState.auto_2d_on_scroll). The big slot button itself
## remains the manual toggle (as does the [M] key).
##
## The switch is custom-drawn (track + sliding knob) so it stays small and on-theme:
## dark pill with a grey knob when off, gold pill with a dark knob when on.

const TRACK_SIZE := Vector2(24.0, 11.0)
const PILL_RADIUS := TRACK_SIZE.y / 2.0
const KNOB_RADIUS := 3.5

const COL_OFF := Color(0.043, 0.067, 0.094, 0.95) # dark slate pill
const COL_HOVER := Color(0.161, 0.220, 0.271, 0.95) # slot hover tint
const COL_ON := Color(0.949, 0.780, 0.220, 0.95) # gold = enabled

var _hovered := false

func _ready() -> void:
	toggle_mode = true
	custom_minimum_size = TRACK_SIZE + Vector2(2.0, 2.0)
	size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	size_flags_vertical = Control.SIZE_SHRINK_CENTER
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	tooltip_text = "Auto 2D/3D on scroll: zoom into the globe to enter the 2D Plan, zoom out in the plan to return. When off, the big button (or [M]) is the only way to switch modes."
	mouse_entered.connect(_on_mouse_entered)
	mouse_exited.connect(_on_mouse_exited)
	set_pressed_no_signal(GameState.auto_2d_on_scroll)
	toggled.connect(_on_toggled)

func _on_mouse_entered() -> void:
	_hovered = true
	queue_redraw()

func _on_mouse_exited() -> void:
	_hovered = false
	queue_redraw()

func _on_toggled(pressed: bool) -> void:
	GameState.auto_2d_on_scroll = pressed
	var sm := get_node_or_null("/root/SoundManager")
	if sm and sm.has_method("play_click_sound"):
		sm.play_click_sound()
	queue_redraw()

## Sync visual state from GameState without emitting toggled (e.g. after a save load).
func sync_from_state() -> void:
	if button_pressed != GameState.auto_2d_on_scroll:
		set_pressed_no_signal(GameState.auto_2d_on_scroll)
	queue_redraw()

func _draw() -> void:
	var on := button_pressed
	var pad := 1.0
	var cy := pad + PILL_RADIUS

	# Pill track: two end circles + middle rect
	var fill: Color = COL_ON if on else (COL_HOVER if _hovered else COL_OFF)
	draw_circle(Vector2(pad + PILL_RADIUS, cy), PILL_RADIUS, fill)
	draw_circle(Vector2(pad + TRACK_SIZE.x - PILL_RADIUS, cy), PILL_RADIUS, fill)
	draw_rect(Rect2(pad + PILL_RADIUS, pad, TRACK_SIZE.x - 2.0 * PILL_RADIUS, TRACK_SIZE.y), fill, true)

	# Sliding knob
	var knob_col: Color = UITheme.COLOR_ANCHOR_SLATE if on else UITheme.COLOR_TEXT_MUTED
	var knob_x := lerpf(pad + PILL_RADIUS, pad + TRACK_SIZE.x - PILL_RADIUS, 1.0 if on else 0.0)
	draw_circle(Vector2(knob_x, cy), KNOB_RADIUS, knob_col)