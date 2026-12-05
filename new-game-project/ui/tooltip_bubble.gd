extends Control
class_name TooltipBubble

@onready var label: Label

var bg_color: Color = UITheme.COLOR_BG_DEEP
var border_color: Color = UITheme.COLOR_BORDER_GOLD
var border_thickness: float = 1.5
var corner_radius: float = 8.0
var _bubble_style: StyleBoxFlat = null

func _ready() -> void:
	_bubble_style = UITheme.make_stylebox(bg_color, border_color, int(ceil(border_thickness)), int(corner_radius))
	# Create label programmatically
	label = Label.new()
	label.name = "Label"
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.autowrap_mode = TextServer.AUTOWRAP_OFF
	label.add_theme_font_size_override("font_size", UITheme.FONT_BODY)
	label.add_theme_color_override("font_color", UITheme.COLOR_TEXT_PRIMARY)
	add_child(label)

	# Default size constraints
	custom_minimum_size = Vector2(120, 34)
	mouse_filter = Control.MOUSE_FILTER_IGNORE # Don't block mouse input

func set_text(text_val: String) -> void:
	if not label:
		return
	label.text = text_val

	# Calculate text bounds using theme font
	var font := label.get_theme_font("font")
	var font_size := label.get_theme_font_size("font_size")
	var text_size := font.get_string_size(text_val, HORIZONTAL_ALIGNMENT_CENTER, -1, font_size)

	# Add padding
	var padding_x := 24.0
	var padding_y := 12.0
	var new_size := Vector2(max(120.0, text_size.x + padding_x), max(32.0, text_size.y + padding_y))
	size = new_size

	# Center the label inside the bubble
	label.size = size
	label.position = Vector2.ZERO

	queue_redraw()

func _draw() -> void:
	var w := size.x
	var h := size.y

	# 1. Draw rounded rectangle speech bubble body
	var rect := Rect2(0, 0, w, h)
	draw_style_box(_bubble_style, rect)

	# 2. Draw small downward arrow at the bottom center
	var arrow_points := PackedVector2Array([
		Vector2(w / 2.0 - 7.0, h - 1.0),
		Vector2(w / 2.0 + 7.0, h - 1.0),
		Vector2(w / 2.0, h + 7.0)
	])

	# Fill arrow with background color
	draw_polygon(arrow_points, [bg_color])

	# Outline the left and right diagonal sides of the arrow
	draw_line(arrow_points[0], arrow_points[2], border_color, border_thickness, true)
	draw_line(arrow_points[1], arrow_points[2], border_color, border_thickness, true)
