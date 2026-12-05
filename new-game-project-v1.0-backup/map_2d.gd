extends Node2D

# Texture dimensions for the SubViewport
const MAP_WIDTH = 2048.0
const MAP_HEIGHT = 1024.0

# Scale factor: data is lon/lat degrees, lon range=360, lat range=180
const SCALE_X = MAP_WIDTH / 360.0   # pixels per degree of longitude
const SCALE_Y = MAP_HEIGHT / 180.0  # pixels per degree of latitude

var hovered_country_id: String = ""
var selected_countries_ids: Array = []

# Cache scaled polygons to avoid recalculating every frame
var country_polygons_scaled = {}
# Cache bounding boxes of scaled polygons for high performance picking
var country_polygons_bounds = {}
# Cache closed outline loops to avoid heap allocations in _draw
var country_polygons_closed = {}

var highlight_node: Node2D
var _last_query_pixel: Vector2 = Vector2(-9999, -9999)
var _last_query_result: String = ""

# Flash overlays for combat feedback (code -> { timer, max_duration, color })
var active_flashes = {}

func _ready():
	# Configure SubViewport resolution dynamically
	var parent = get_parent()
	if parent is SubViewport:
		parent.size = Vector2i(int(MAP_WIDTH), int(MAP_HEIGHT))
		parent.msaa_2d = Viewport.MSAA_DISABLED
		
	# Instantiate highlight layer on top of base map
	highlight_node = Node2D.new()
	highlight_node.name = "Highlight2D"
	highlight_node.draw.connect(_draw_highlights)
	add_child(highlight_node)
		
	scale_polygons()
	GameState.connect("ready", scale_polygons) # Re-scale if data updates
	
	set_process(false) # Start paused, only process when flashing

func flash_country(code: String, color: Color, duration: float = 0.5):
	active_flashes[code] = {
		"timer": duration,
		"max_duration": duration,
		"color": color
	}
	set_process(true)
	if highlight_node:
		highlight_node.queue_redraw()

func _process(delta):
	var has_operations = false
	var game_rules = get_node_or_null("/root/GameRules")
	if game_rules:
		has_operations = not game_rules.active_operations.is_empty()
		
	if active_flashes.is_empty() and not has_operations:
		set_process(false)
		return
		
	var to_remove = []
	for code in active_flashes.keys():
		var flash = active_flashes[code]
		flash["timer"] -= delta
		if flash["timer"] <= 0:
			to_remove.append(code)
			
	for code in to_remove:
		active_flashes.erase(code)
		
	if highlight_node:
		highlight_node.queue_redraw()

func clean_polygon(poly: PackedVector2Array) -> PackedVector2Array:
	var cleaned = PackedVector2Array()
	if poly.size() < 3:
		return cleaned
	
	# Remove consecutive duplicate vertices
	var last_pt = poly[0]
	cleaned.append(last_pt)
	for i in range(1, poly.size()):
		var pt = poly[i]
		if pt.distance_to(last_pt) > 0.001:
			cleaned.append(pt)
			last_pt = pt
			
	# Remove trailing duplicate of the first point
	while cleaned.size() > 2 and cleaned[cleaned.size() - 1].distance_to(cleaned[0]) < 0.001:
		cleaned.remove_at(cleaned.size() - 1)
		
	if cleaned.size() < 3:
		return PackedVector2Array()
	return cleaned

func clean_pixel_polygon(poly: PackedVector2Array) -> PackedVector2Array:
	var cleaned = PackedVector2Array()
	if poly.size() < 3:
		return cleaned
	
	# Remove consecutive duplicate vertices in pixel space (closer than 0.2 pixels)
	var last_pt = poly[0]
	cleaned.append(last_pt)
	for i in range(1, poly.size()):
		var pt = poly[i]
		if pt.distance_to(last_pt) > 0.2:
			cleaned.append(pt)
			last_pt = pt
			
	# Remove trailing duplicate of the first point
	while cleaned.size() > 2 and cleaned[cleaned.size() - 1].distance_to(cleaned[0]) < 0.2:
		cleaned.remove_at(cleaned.size() - 1)
		
	if cleaned.size() < 3:
		return PackedVector2Array()
	return cleaned

func split_polygon_at_meridian(poly: PackedVector2Array, code: String) -> Array:
	if code == "ATA" or poly.size() < 3:
		return [poly]
		
	var crosses = false
	for i in range(poly.size()):
		var pt1 = poly[i]
		var pt2 = poly[(i + 1) % poly.size()]
		if abs(pt1.x - pt2.x) > 180.0:
			crosses = true
			break
	if not crosses:
		return [poly]
		
	# Unroll longitude to make it continuous
	var unrolled = PackedVector2Array()
	unrolled.append(poly[0])
	var offset = 0.0
	for i in range(1, poly.size()):
		var prev = poly[i - 1].x
		var curr = poly[i].x
		var diff = curr - prev
		if diff > 180.0:
			offset -= 360.0
		elif diff < -180.0:
			offset += 360.0
		unrolled.append(Vector2(curr + offset, poly[i].y))
		
	# Find bounds of unrolled polygon to decide where to shift it
	var min_x = 9999.0
	var max_x = -9999.0
	for pt in unrolled:
		if pt.x < min_x: min_x = pt.x
		if pt.x > max_x: max_x = pt.x
		
	var center_x = (min_x + max_x) / 2.0
	var shift_to_center = 180.0 - center_x
	var grid_shift = round(shift_to_center / 360.0) * 360.0
	
	var shifted_poly = PackedVector2Array()
	for pt in unrolled:
		shifted_poly.append(Vector2(pt.x + grid_shift, pt.y))
		
	var box1 = PackedVector2Array([
		Vector2(0.001, -100),
		Vector2(180, -100),
		Vector2(180, 100),
		Vector2(0.001, 100)
	])
	var box2 = PackedVector2Array([
		Vector2(180, -100),
		Vector2(359.999, -100),
		Vector2(359.999, 100),
		Vector2(180, 100)
	])
	
	var intersect1 = Geometry2D.intersect_polygons(shifted_poly, box1)
	var intersect2 = Geometry2D.intersect_polygons(shifted_poly, box2)
	
	var results = []
	
	for p in intersect1:
		if p.size() >= 3:
			var mapped_p = PackedVector2Array()
			for pt in p:
				mapped_p.append(Vector2(pt.x - grid_shift, pt.y))
			mapped_p = normalize_polygon_longitude(mapped_p)
			results.append(mapped_p)
			
	for p in intersect2:
		if p.size() >= 3:
			var mapped_p = PackedVector2Array()
			for pt in p:
				mapped_p.append(Vector2(pt.x - grid_shift, pt.y))
			mapped_p = normalize_polygon_longitude(mapped_p)
			results.append(mapped_p)
			
	return results

func normalize_polygon_longitude(poly: PackedVector2Array) -> PackedVector2Array:
	if poly.size() == 0:
		return poly
	var sum_x = 0.0
	for pt in poly:
		sum_x += pt.x
	var avg_x = sum_x / poly.size()
	
	var shift = 0.0
	if avg_x < -180.0:
		shift = 360.0
	elif avg_x > 180.0:
		shift = -360.0
		
	if shift != 0.0:
		var shifted = PackedVector2Array()
		for pt in poly:
			shifted.append(Vector2(pt.x + shift, pt.y))
		return shifted
	return poly

func scale_polygons():
	country_polygons_scaled.clear()
	country_polygons_bounds.clear()
	country_polygons_closed.clear()
	for code in GameState.countries.keys():
		var scaled_polys = []
		var scaled_bounds = []
		var closed_polys = []
		for poly in GameState.countries[code]["polygons"]:
			var split_polys = split_polygon_at_meridian(poly, code)
			for sub_poly in split_polys:
				if sub_poly.size() < 3:
					continue
				
				var cleaned_poly = clean_polygon(sub_poly)
				if cleaned_poly.size() < 3:
					continue
					
				var scaled_poly = PackedVector2Array()
				for pt in cleaned_poly:
					scaled_poly.append(to_pixel(pt))
					
				scaled_poly = clean_pixel_polygon(scaled_poly)
				if scaled_poly.size() < 3:
					continue
					
				# Initialize bounding box coordinates
				var min_pt = scaled_poly[0]
				var max_pt = scaled_poly[0]
				for pt in scaled_poly:
					if pt.x < min_pt.x: min_pt.x = pt.x
					elif pt.x > max_pt.x: max_pt.x = pt.x
					if pt.y < min_pt.y: min_pt.y = pt.y
					elif pt.y > max_pt.y: max_pt.y = pt.y
				
				# Skip extremely tiny sub-pixel polygons to avoid triangulation errors
				var bounds_size = max_pt - min_pt
				if bounds_size.x < 0.5 or bounds_size.y < 0.5:
					continue
				
				# Verify triangulation viability in pixel space
				var triangles = Geometry2D.triangulate_polygon(scaled_poly)
				if triangles.is_empty():
					# Try adding a tiny offset to clean self-intersections or colinear segments
					var offset_polys = Geometry2D.offset_polygon(scaled_poly, 0.01)
					if not offset_polys.is_empty():
						for opoly in offset_polys:
							scaled_polys.append(opoly)
							# Create closed loop for the offset poly
							var closed_opoly = PackedVector2Array(opoly)
							closed_opoly.append(opoly[0])
							closed_polys.append(closed_opoly)
							# Update bounds for the offset polygon
							var omin = opoly[0]
							var omax = opoly[0]
							for opt in opoly:
								if opt.x < omin.x: omin.x = opt.x
								elif opt.x > omax.x: omax.x = opt.x
								if opt.y < omin.y: omin.y = opt.y
								elif opt.y > omax.y: omax.y = opt.y
							scaled_bounds.append(Rect2(omin, omax - omin))
					else:
						print("TRIANGULATION_FAILED: ", code, " size: ", scaled_poly.size())
						scaled_polys.append(scaled_poly)
						# Create closed loop
						var closed_loop = PackedVector2Array(scaled_poly)
						closed_loop.append(scaled_poly[0])
						closed_polys.append(closed_loop)
						scaled_bounds.append(Rect2(min_pt, max_pt - min_pt))
				else:
					scaled_polys.append(scaled_poly)
					# Create closed loop
					var closed_loop = PackedVector2Array(scaled_poly)
					closed_loop.append(scaled_poly[0])
					closed_polys.append(closed_loop)
					scaled_bounds.append(Rect2(min_pt, max_pt - min_pt))
		country_polygons_scaled[code] = scaled_polys
		country_polygons_bounds[code] = scaled_bounds
		country_polygons_closed[code] = closed_polys
	queue_redraw()

# Converts geographic lon/lat coords to texture pixel coordinates.
# Data range: lon x ∈ [-180, 180], lat y ∈ [-90, 90] (Y increases northward).
# Texture: pixel (0,0) = top-left = NW corner. Y must be flipped.
# The SubViewport renders Y-down; uv1_scale=(1,-1,1) in main.gd flips it on the globe.
func to_pixel(pt: Vector2) -> Vector2:
	return Vector2(
		(pt.x + 180.0) * SCALE_X,
		(90.0 - pt.y) * SCALE_Y
	)

# Find which country contains a given texture-space pixel position.
# Uses country_polygons_scaled (same coords as _draw), so rendering and picking
# are always in sync — no lon/lat calibration needed.
func get_country_at_pixel(pixel_pos: Vector2) -> String:
	if pixel_pos.distance_to(_last_query_pixel) < 2.0:
		return _last_query_result
		
	_last_query_pixel = pixel_pos
	for code in country_polygons_scaled.keys():
		var bounds_list = country_polygons_bounds.get(code, [])
		var polys = country_polygons_scaled[code]
		for i in range(polys.size()):
			if i < bounds_list.size():
				if not bounds_list[i].has_point(pixel_pos):
					continue
			if Geometry2D.is_point_in_polygon(pixel_pos, polys[i]):
				_last_query_result = code
				return code
	_last_query_result = ""
	return ""

func set_hovered_country(code: String):
	if hovered_country_id != code:
		hovered_country_id = code
		if highlight_node:
			highlight_node.queue_redraw()

func set_selected_country(code: String):
	if code == "":
		selected_countries_ids.clear()
	else:
		selected_countries_ids = [code]
	if highlight_node:
		highlight_node.queue_redraw()

func set_selected_countries(codes: Array):
	selected_countries_ids = codes
	if highlight_node:
		highlight_node.queue_redraw()

func _draw():
	# Draw static base map: Ocean + Country base faction fills + dark borders.
	# This only redraws when country owners or map scale changes.
	
	# 1. Fill background (Ocean)
	draw_rect(Rect2(0, 0, MAP_WIDTH, MAP_HEIGHT), Color(0.08, 0.12, 0.18)) # Nice dark ocean blue
	
	# 2. Draw all fills (base faction colors)
	for code in country_polygons_scaled.keys():
		var polys = country_polygons_scaled[code]
		var c_data = GameState.countries[code]
		var faction_id = c_data["owner"]
		var faction = GameState.FACTIONS.get(faction_id, GameState.FACTIONS["neutral"])
		var base_color = faction["color"]
		
		for poly in polys:
			if poly.size() >= 3:
				draw_polygon(poly, [base_color])
				
	# 3. Draw all normal outlines
	for code in country_polygons_scaled.keys():
		var closed_polys = country_polygons_closed.get(code, [])
		for closed_poly in closed_polys:
			draw_polyline(closed_poly, Color(0.15, 0.15, 0.15), 1.0)

	# 4. Draw flat troop labels on the texture if 2D mode is active
	if GameState.show_troop_labels == "2d":
		var font = ThemeDB.fallback_font
		var font_size = 18
		for code in country_polygons_scaled.keys():
			var c_data = GameState.countries[code]
			var center_pixel = to_pixel(c_data["center_2d"])
			
			var txt = str(c_data["army_strength"])
			var string_size = font.get_string_size(txt, HORIZONTAL_ALIGNMENT_CENTER, -1, font_size)
			var text_pos = center_pixel - string_size / 2.0
			text_pos.y += font.get_ascent(font_size)
			
			# Draw shadow
			draw_string(font, text_pos + Vector2(1, 1), txt, HORIZONTAL_ALIGNMENT_CENTER, -1, font_size, Color.BLACK)
			# Draw text
			draw_string(font, text_pos, txt, HORIZONTAL_ALIGNMENT_CENTER, -1, font_size, Color.WHITE)

# Interpolates position and direction along a multi-segment pixel path based on ratio [0.0, 1.0].
func interpolate_path_pixels(path_pixels: Array, ratio: float) -> Dictionary:
	if path_pixels.size() < 2:
		return {"position": Vector2.ZERO, "direction": Vector2.RIGHT}
	if path_pixels.size() == 2:
		var p = path_pixels[0].lerp(path_pixels[1], ratio)
		var d = (path_pixels[1] - path_pixels[0]).normalized()
		return {"position": p, "direction": d}
		
	var segment_lengths = []
	var total_length = 0.0
	for i in range(path_pixels.size() - 1):
		var l = path_pixels[i].distance_to(path_pixels[i + 1])
		segment_lengths.append(l)
		total_length += l
		
	var target_dist = ratio * total_length
	var current_dist = 0.0
	
	for i in range(path_pixels.size() - 1):
		var l = segment_lengths[i]
		if current_dist + l >= target_dist or i == path_pixels.size() - 2:
			var segment_ratio = 0.0
			if l > 0.001:
				segment_ratio = (target_dist - current_dist) / l
			var p = path_pixels[i].lerp(path_pixels[i + 1], segment_ratio)
			var d = (path_pixels[i + 1] - path_pixels[i]).normalized()
			return {"position": p, "direction": d}
		current_dist += l
		
	return {"position": path_pixels[-1], "direction": Vector2.RIGHT}

func _draw_highlights():
	# Draw hover and selection overlays on top of the static base map.
	# This node redraws frequently when the mouse hovers over boundaries,
	# but only draws at most two countries (very low CPU/GPU cost).
	
	# 1. Draw hovered country highlight (lightened base color) and outline (crisp white)
	if hovered_country_id != "" and country_polygons_scaled.has(hovered_country_id):
		var polys = country_polygons_scaled[hovered_country_id]
		var c_data = GameState.countries[hovered_country_id]
		var faction_id = c_data["owner"]
		var faction = GameState.FACTIONS.get(faction_id, GameState.FACTIONS["neutral"])
		var draw_color = faction["color"].lightened(0.15)
		
		# Draw highlight fill
		for poly in polys:
			if poly.size() >= 3:
				highlight_node.draw_polygon(poly, [draw_color])
		
		# Draw outline outline on top (only if not also selected)
		if not selected_countries_ids.has(hovered_country_id):
			var closed_polys = country_polygons_closed.get(hovered_country_id, [])
			for closed_poly in closed_polys:
				highlight_node.draw_polyline(closed_poly, Color(1.0, 1.0, 1.0), 2.5)
				
	# 2. Draw selected countries highlights (lightened base color) and outlines (glowing gold)
	for selected_code in selected_countries_ids:
		if selected_code != "" and country_polygons_scaled.has(selected_code):
			var polys = country_polygons_scaled[selected_code]
			var c_data = GameState.countries[selected_code]
			var faction_id = c_data["owner"]
			var faction = GameState.FACTIONS.get(faction_id, GameState.FACTIONS["neutral"])
			var draw_color = faction["color"].lightened(0.3)
			
			# Draw highlight fill
			for poly in polys:
				if poly.size() >= 3:
					highlight_node.draw_polygon(poly, [draw_color])
			
			# Draw highlight outline on top
			var closed_polys = country_polygons_closed.get(selected_code, [])
			for closed_poly in closed_polys:
				highlight_node.draw_polyline(closed_poly, Color(1.0, 0.85, 0.1), 4.0)

	# 3. Draw active country flashes
	for code in active_flashes.keys():
		if country_polygons_scaled.has(code):
			var flash = active_flashes[code]
			var alpha = flash["timer"] / flash["max_duration"]
			var draw_color = Color(flash["color"], alpha * 0.6)
			
			var polys = country_polygons_scaled[code]
			for poly in polys:
				if poly.size() >= 3:
					highlight_node.draw_polygon(poly, [draw_color])

	# 4. Draw active conflict animated pulsing borders
	var conflict_countries = {} # code -> Color
	var game_rules = get_node_or_null("/root/GameRules")
	if game_rules and not game_rules.active_operations.is_empty():
		for op in game_rules.active_operations:
			if op.get("canceled", false):
				continue
			var attacker_faction = op["attacker_faction"]
			var faction = GameState.FACTIONS.get(attacker_faction, GameState.FACTIONS["neutral"])
			var faction_color = faction["color"]
			
			var tgt_code = op["target_code"]
			conflict_countries[tgt_code] = faction_color
			
			for src in op["sources"]:
				var src_code = src["code"]
				conflict_countries[src_code] = faction_color
				
	if not conflict_countries.is_empty():
		var time_sec = Time.get_ticks_msec() / 1000.0
		var pulse = 0.5 + 0.5 * sin(time_sec * 8.0) # fast pulse frequency
		for code in conflict_countries.keys():
			var border_color = conflict_countries[code]
			var pulse_color = Color(border_color.r, border_color.g, border_color.b, 0.35 + 0.65 * pulse)
			var thickness = 2.0 + 2.0 * pulse
			
			var closed_polys = country_polygons_closed.get(code, [])
			for closed_poly in closed_polys:
				highlight_node.draw_polyline(closed_poly, pulse_color, thickness)

	# 5. Draw active operations campaign arrows
	if game_rules and not game_rules.active_operations.is_empty():
		var font = ThemeDB.fallback_font
		var font_size = 14
		for op in game_rules.active_operations:
			if op.get("canceled", false):
				continue
			var attacker_faction = op["attacker_faction"]
			var faction = GameState.FACTIONS.get(attacker_faction, GameState.FACTIONS["neutral"])
			var faction_color = faction["color"]
			
			var tgt_code = op["target_code"]
			if not GameState.countries.has(tgt_code):
				continue
			
			var is_staged = op.get("is_staged", false)
			var ratio = 1.0 if is_staged else clamp(op["progress"] / op["duration"], 0.0, 1.0)
			
			var op_color = faction_color
			if is_staged:
				op_color.a = 0.45 # Ghost arrow for staged operations
				
			for src in op["sources"]:
				var src_code = src["code"]
				if not GameState.countries.has(src_code):
					continue
				
				# Get the path coordinates
				var path_pixels = []
				if src.has("path") and src["path"].size() >= 2:
					for node_code in src["path"]:
						if GameState.countries.has(node_code):
							var node_center = GameState.countries[node_code]["center_2d"]
							path_pixels.append(to_pixel(node_center))
				else:
					# Fallback to straight line
					var src_center = GameState.countries[src_code]["center_2d"]
					var tgt_center = GameState.countries[tgt_code]["center_2d"]
					path_pixels.append(to_pixel(src_center))
					path_pixels.append(to_pixel(tgt_center))
					
				if path_pixels.size() < 2:
					continue
					
				# Calculate current position and direction along the path
				var interp = interpolate_path_pixels(path_pixels, ratio)
				var current_pixel = interp["position"]
				
				# Draw the arrow shaft along the path up to current_pixel
				var segment_lengths = []
				var total_length = 0.0
				for i in range(path_pixels.size() - 1):
					var l = path_pixels[i].distance_to(path_pixels[i + 1])
					segment_lengths.append(l)
					total_length += l
				var target_dist = ratio * total_length
				
				var drawn_dist = 0.0
				for i in range(path_pixels.size() - 1):
					var l = segment_lengths[i]
					if drawn_dist + l >= target_dist:
						# Draw partial segment to current_pixel
						highlight_node.draw_line(path_pixels[i], current_pixel, op_color, 4.0)
						break
					else:
						# Draw full segment
						highlight_node.draw_line(path_pixels[i], path_pixels[i + 1], op_color, 4.0)
						drawn_dist += l
				
				# Draw the arrowhead pointing towards the target
				var direction = interp["direction"]
				if direction.length_squared() > 0.001:
					var angle = direction.angle()
					var size = 12.0
					var p1 = current_pixel + direction * size
					var p2 = current_pixel + Vector2.RIGHT.rotated(angle + 2.4) * (size * 0.8)
					var p3 = current_pixel + Vector2.RIGHT.rotated(angle - 2.4) * (size * 0.8)
					highlight_node.draw_polygon(PackedVector2Array([p1, p2, p3]), [op_color])
					
					# Draw the force value floating label at the arrowhead
					var txt = str(src["force"])
					var string_size = font.get_string_size(txt, HORIZONTAL_ALIGNMENT_CENTER, -1, font_size)
					# Offset text above/below the arrowhead to avoid overlap
					var offset_dir = Vector2(-direction.y, direction.x) # Perpendicular to direction
					if offset_dir.y > 0:
						offset_dir = -offset_dir
					var text_pos = current_pixel + offset_dir * 18.0 - string_size / 2.0
					text_pos.y += font.get_ascent(font_size)
					
					# Draw text background/shadow for extreme readability
					highlight_node.draw_string(font, text_pos + Vector2(1, 1), txt, HORIZONTAL_ALIGNMENT_CENTER, -1, font_size, Color.BLACK)
					highlight_node.draw_string(font, text_pos, txt, HORIZONTAL_ALIGNMENT_CENTER, -1, font_size, Color.WHITE)
