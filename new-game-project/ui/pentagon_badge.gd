extends Control
class_name PentagonBadge

# Selected country details
var country_code: String = ""
var flag_texture: Texture2D = null
var _flag_cache: Dictionary = {}

# Visual settings (standardized from UITheme)
var border_color: Color = UITheme.COLOR_BORDER_GOLD
var border_thickness: float = 4.0
var hover_scale: float = 1.08

# Animation states
var is_hovered: bool = false
var current_scale: float = 1.0

# Reference to the tooltip bubble node
var tooltip: Control = null

func _ready() -> void:
	# Set cursor to pointer hand
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	mouse_entered.connect(_on_mouse_entered)
	mouse_exited.connect(_on_mouse_exited)
	set_process(false) # Only process during hover scale transition

func set_country(code: String) -> void:
	if country_code == code:
		return
	country_code = code
	if code == "":
		flag_texture = null
		if tooltip:
			tooltip.hide()
	else:
		if _flag_cache.has(code):
			flag_texture = _flag_cache[code]
		else:
			var path := "res://assets/flags/" + code.to_lower() + ".png"
			if ResourceLoader.exists(path):
				flag_texture = load(path)
			else:
				flag_texture = null
			_flag_cache[code] = flag_texture

		# Show tooltip persistently when a country is selected
		if tooltip:
			tooltip.show()

	queue_redraw()
	_update_tooltip_text()
	_update_tooltip_position()

func _process(delta: float) -> void:
	# Smoothly scale on hover
	var target_scale := hover_scale if is_hovered else 1.0
	if abs(current_scale - target_scale) > 0.001:
		current_scale = lerp(current_scale, target_scale, 15.0 * delta)
		queue_redraw()
		_update_tooltip_position()
	else:
		current_scale = target_scale
		queue_redraw()
		_update_tooltip_position()
		set_process(false)

func _draw() -> void:
	var center := size / 2.0
	var base_radius := minf(size.x, size.y) * 0.5 - 6.0
	var radius := base_radius * current_scale

	# Generate points of a regular pentagon pointing upwards
	var points := PackedVector2Array()
	var uvs := PackedVector2Array()
	for i in range(5):
		var angle := -PI / 2.0 + i * (2.0 * PI / 5.0)
		var pt := center + Vector2(cos(angle), sin(angle)) * radius
		points.append(pt)

		# Map the pentagon points into [0, 1] range UV space
		var uv := Vector2(cos(angle), sin(angle)) * 0.5 + Vector2(0.5, 0.5)
		uvs.append(uv)

	# 1. Fill background (Flag texture or fallback faction color)
	if flag_texture:
		draw_polygon(points, [Color.WHITE], uvs, flag_texture)
	else:
		var faction_color := UITheme.COLOR_FACTION_FALLBACK
		if GameState.countries.has(country_code):
			var country_owner: String = GameState.countries[country_code]["owner"]
			if GameState.FACTIONS.has(country_owner):
				faction_color = GameState.FACTIONS[country_owner]["color"]

		# Draw solid color shield
		draw_polygon(points, [faction_color])

		# Draw the ISO3 code in the center of the badge. Split countries have codes like
		# "BLR_player" — show only the country part (the tooltip carries the full name),
		# and shrink to fit so a long code cannot spill outside the pentagon
		# (2026-12-07 live-test report: raw "BLR_player" overlapped the icon).
		if country_code != "":
			var display_code: String = country_code.get_slice("_", 0)
			var font := get_theme_font("font")
			var font_size := int(16 * current_scale)
			var text_size := font.get_string_size(display_code, HORIZONTAL_ALIGNMENT_CENTER, -1, font_size)
			while font_size > 8 and text_size.x > radius * 1.3:
				font_size -= 1
				text_size = font.get_string_size(display_code, HORIZONTAL_ALIGNMENT_CENTER, -1, font_size)
			var text_pos := center + Vector2(-text_size.x / 2.0, font.get_ascent(font_size) - text_size.y / 2.0)
			draw_string(font, text_pos, display_code, HORIZONTAL_ALIGNMENT_CENTER, -1, font_size, UITheme.COLOR_TEXT_PRIMARY)

	# 2. Draw outer 3D golden border outline
	var border_points := points.duplicate()
	border_points.append(points[0]) # Connect back to first vertex to close path

	# Dark border drop shadow
	draw_polyline(border_points, UITheme.COLOR_ANCHOR_SLATE, border_thickness + 2.0, true)

	# Gold border
	draw_polyline(border_points, border_color, border_thickness, true)

	# Bright gold highlight line
	draw_polyline(border_points, UITheme.COLOR_BORDER_GOLD_HIGHLIGHT, border_thickness * 0.4, true)

func _on_mouse_entered() -> void:
	is_hovered = true
	set_process(true)
	var sm := get_node_or_null("/root/SoundManager")
	if sm and sm.has_method("play_click_sound"):
		sm.play_click_sound()

	if tooltip:
		_update_tooltip_text()
		tooltip.show()
		_update_tooltip_position()

func _on_mouse_exited() -> void:
	is_hovered = false
	set_process(true)
	# Only hide tooltip if no country is currently selected
	if tooltip and country_code == "":
		tooltip.hide()

func _update_tooltip_text() -> void:
	if not tooltip:
		return
	if country_code == "":
		tooltip.set_text("No Region Selected")
	else:
		if GameState.countries.has(country_code):
			var c_name: String = GameState.countries[country_code]["name"]
			tooltip.set_text(c_name)
		else:
			tooltip.set_text(country_code)

func _update_tooltip_position() -> void:
	if not tooltip or not is_inside_tree():
		return
	# Align tooltip bottom center with badge top center
	tooltip.position.x = (position.x + size.x / 2.0) - tooltip.size.x / 2.0
	tooltip.position.y = position.y - tooltip.size.y - 10.0
