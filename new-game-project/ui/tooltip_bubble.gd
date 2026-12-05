extends Control
class_name TooltipBubble

@onready var label: Label

var bg_color = Color(0.04, 0.06, 0.1, 0.95)
var border_color = Color(0.9, 0.75, 0.15) # Gold border
var border_thickness = 1.5
var corner_radius = 8.0

func _ready() -> void:
	# Create label programmatically
	label = Label.new()
	label.name = "Label"
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.autowrap_mode = TextServer.AUTOWRAP_OFF
	label.add_theme_font_size_override("font_size", 13)
	label.add_theme_color_override("font_color", Color(0.9, 0.95, 1.0))
	add_child(label)
	
	# Default size constraints
	custom_minimum_size = Vector2(120, 36)
	mouse_filter = Control.MOUSE_FILTER_IGNORE # Don't block mouse input

func set_text(text_val: String):
	if not label:
		return
	label.text = text_val
	
	# Calculate text bounds using theme font
	var font = label.get_theme_font("font")
	var font_size = label.get_theme_font_size("font_size")
	var text_size = font.get_string_size(text_val, HORIZONTAL_ALIGNMENT_CENTER, -1, font_size)
	
	# Add padding
	var padding_x = 24.0
	var padding_y = 12.0
	var new_size = text_size + Vector2(padding_x, padding_y)
	size = new_size
	
	# Center the label inside the bubble (leaving room for bottom arrow)
	label.size = text_size
	label.position = (size - text_size) / 2.0
	
	queue_redraw()

func _draw() -> void:
	var w = size.x
	var h = size.y
	
	# 1. Draw rounded rectangle speech bubble body
	var rect = Rect2(0, 0, w, h)
	var style = StyleBoxFlat.new()
	style.bg_color = bg_color
	style.border_color = border_color
	style.border_width_left = int(border_thickness)
	style.border_width_right = int(border_thickness)
	style.border_width_top = int(border_thickness)
	style.border_width_bottom = int(border_thickness)
	style.corner_radius_top_left = int(corner_radius)
	style.corner_radius_top_right = int(corner_radius)
	style.corner_radius_bottom_left = int(corner_radius)
	style.corner_radius_bottom_right = int(corner_radius)
	draw_style_box(style, rect)
	
	# 2. Draw small downward arrow at the bottom center
	var arrow_points = PackedVector2Array([
		Vector2(w / 2.0 - 8.0, h - 1.0),
		Vector2(w / 2.0 + 8.0, h - 1.0),
		Vector2(w / 2.0, h + 8.0)
	])
	
	# Fill arrow with background color
	draw_polygon(arrow_points, [bg_color])
	
	# Outline the left and right diagonal sides of the arrow
	draw_line(arrow_points[0], arrow_points[2], border_color, border_thickness)
	draw_line(arrow_points[1], arrow_points[2], border_color, border_thickness)
