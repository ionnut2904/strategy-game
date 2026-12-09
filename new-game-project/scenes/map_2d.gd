extends Node2D

const MAP_WIDTH = 8192.0
const MAP_HEIGHT = 4096.0
const LINE_SCALE = MAP_WIDTH / 4096.0
## Texture-country LOD: the 8,192 x 4,096 layer cannot resolve more than a few thousand
## points per country, and Godot's triangulator is superlinear. Countries above the cap are
## decimated proportionally; small ones (Croatia, Bosnia, Ukraine, ...) are untouched.
const COUNTRY_TEXTURE_POINT_CAP: int = 2000

# Scale factor: data is lon/lat degrees, lon range=360, lat range=180
const SCALE_X = MAP_WIDTH / 360.0   # pixels per degree of longitude
const SCALE_Y = MAP_HEIGHT / 180.0  # pixels per degree of latitude

var hovered_country_id: String = ""
var selected_countries_ids: Array = []

var show_subdivisions: bool = false:
	set(val):
		if show_subdivisions != val:
			show_subdivisions = val
			if show_subdivisions:
				_ensure_subnational_scaled()
			if _subdivision_mesh_instance:
				_subdivision_mesh_instance.visible = show_subdivisions
			trigger_redraw()
			queue_highlight_redraw()

var show_all_capitals: bool = false:
	set(val):
		if show_all_capitals != val:
			show_all_capitals = val
			trigger_redraw()
			var main_node = get_parent().get_parent() if get_parent() else null
			if main_node and "_cap_overlay_dirty" in main_node:
				main_node._cap_overlay_dirty = true

var hovered_subnational_id: String = ""
var capital_icon: Texture2D = null

# Subnational picking cache (threshold + last result, mirrors get_country_at_pixel)
var _last_sub_query_pixel: Vector2 = Vector2(-9999, -9999)
var _last_sub_query_result: String = ""

# Cache scaled polygons to avoid recalculating every frame
var country_polygons_scaled = {}
# Cache bounding boxes of scaled polygons for high performance picking
var country_polygons_bounds = {}
# Cache closed outline loops to avoid heap allocations in _draw
var country_polygons_closed = {}
# Cache pre-triangulated index arrays so _draw() / overlays never re-run CPU ear-clipping
var country_polygons_triangles = {}

# --- Performance: per-frame state caches (avoid redundant recomputation) ---
# code -> bool: is the country under an active attack?
var _under_attack_cache = {}
# code -> bool: is the country visible to the camera?
var _visible_cache = {}
# Precomputed unit-sphere local position per country (avoids per-call sin/cos)
var _local_pos_cache = {}

var subnational_polygons_scaled = {}
var subnational_polygons_bounds = {}
var subnational_polygons_closed = {}
var subnational_by_parent = {}
var _subnational_scaled_ready: bool = false
## Streamed subnational pixel-build state (see SUBNATIONAL_FRAME_POINT_BUDGET). Streams the
## 1,086-region pick cache + border mesh across frames instead of one ~1 s synchronous freeze.
var _sub_scaled_building: bool = false
var _sub_scaled_queue: Array = []
var _sub_scaled_queue_idx: int = 0
var _sub_scaled_verts := PackedVector2Array()
var _sub_scaled_uvs := PackedVector2Array()
var _sub_scaled_indices := PackedInt32Array()
## Ring cursor for the region currently streaming (ring-level continuation): a region heavier
## than one frame's point budget finishes its remaining rings on later frames.
var _sub_scaled_ring_idx: int = 0
## Scaled geometry accumulated for the in-flight region, committed atomically when its last ring
## is processed so a cancelled build can never leave a half-populated pick cache behind.
var _sub_scaled_pending_polys: Array = []
var _sub_scaled_pending_bounds: Array = []
var _sub_scaled_pending_closed: Array = []
## Points/rings consumed by the most recent streamed call (read by the gate harness).
var _sub_scaled_last_frame_points: int = 0
var _sub_scaled_last_frame_rings: int = 0

var highlight_node: Node2D
var _last_query_pixel: Vector2 = Vector2(-9999, -9999)
var _last_query_result: String = ""

# Flash overlays for combat feedback (code -> { timer, max_duration, color })
var active_flashes = {}

# Performance: Throttle SubViewport redraw rate during continuous combat animations
var update_timer: float = 0.0
const UPDATE_FPS: float = 60.0
const UPDATE_INTERVAL: float = 1.0 / UPDATE_FPS
## Source-geometry points processed per frame when streaming the subnational pixel build
## (RENDER_PROFILE.md sources 2-3). The fixed region chunk below cannot bound a frame once one
## Natural Earth region costs more than the gate by itself (CAN-5: 38,303 points ~144 ms); the
## point budget bounds the frame instead, and a heavy region's remaining rings continue next
## frame. 22k points ~= 75-94 ms at the measured 3.4-4.2 us/point (120 ms gate, real margin).
const SUBNATIONAL_FRAME_POINT_BUDGET: int = 22000
## Legacy regions-per-frame chunk, superseded by SUBNATIONAL_FRAME_POINT_BUDGET. Retained because
## tools/render_profile read and report it; the actual per-frame limiter is the point budget.
const SUBNATIONAL_SCALED_CHUNK: int = 24
var _last_under_attack_countries = []
var attack_renderers: Array[Node2D] = []
var attack_renderer_targets: Array = ["", "", "", ""]
var attack_renderer_polygons: Array = [[], [], [], []]
var attack_renderer_triangles: Array = [[], [], [], []]
var _viewport: SubViewport = null
var overlay_viewport: SubViewport = null
var overlay_root: Node2D = null
const OVERLAY_SCALE: float = 0.5
var _last_drawn_renderer_targets: Array = ["", "", "", ""]
var _last_drawn_renderer_poly_counts: Array = [0, 0, 0, 0]
var _overlay_dirty: bool = false
var _had_visible_overlays: bool = false
var _cached_game_rules: Node = null

# --- Batched GPU Map Rendering (Godot 4 standard: 1 fill mesh + 1 border mesh + 512x2 palette texture) ---
const PALETTE_SIZE: int = 512
var _palette_image: Image = null
var _palette_tex: ImageTexture = null
var _country_palette_ids: Dictionary = {} # code -> int index (0..511)
var _next_palette_id: int = 0
var _free_palette_ids: Array[int] = []
var _country_border_ribbons: Dictionary = {} # code -> { verts, uvs_y, indices }
var _fallback_fill_codes: Array[String] = []
var _fill_mesh_instance: MeshInstance2D = null
var _border_mesh_instance: MeshInstance2D = null
var _subdivision_mesh_instance: MeshInstance2D = null
var _map_labels_layer: Node2D = null
var _static_meshes_dirty: bool = true

func _ready():
	_cached_game_rules = get_node_or_null("/root/GameRules")
	# Configure SubViewport resolution dynamically (static base map, updated only on demand)
	var parent = get_parent()
	if parent is SubViewport:
		_viewport = parent
		_viewport.size = Vector2i(int(MAP_WIDTH), int(MAP_HEIGHT))
		_viewport.msaa_2d = Viewport.MSAA_4X
		_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
		
	# Initialize batched static map layers inside MapViewport (Ocean on Map2D -> Fills -> Borders -> Subdivisions -> Capitals/2D Labels)
	_palette_image = Image.create(PALETTE_SIZE, 2, false, Image.FORMAT_RGBA8)
	_palette_tex = ImageTexture.create_from_image(_palette_image)

	var fill_shader = Shader.new()
	fill_shader.code = """shader_type canvas_item;
uniform sampler2D palette_tex : filter_nearest;
void fragment() {
	COLOR = texture(palette_tex, UV);
}
"""
	var fill_mat = ShaderMaterial.new()
	fill_mat.shader = fill_shader
	fill_mat.set_shader_parameter("palette_tex", _palette_tex)

	_fill_mesh_instance = MeshInstance2D.new()
	_fill_mesh_instance.name = "CountryFillsMesh"
	_fill_mesh_instance.z_index = 0
	_fill_mesh_instance.material = fill_mat
	add_child(_fill_mesh_instance)

	var border_shader = Shader.new()
	border_shader.code = """shader_type canvas_item;
uniform sampler2D palette_tex : filter_nearest;
void fragment() {
	vec4 col = texture(palette_tex, vec2(UV.x, 0.75));
	float edge = 1.0 - abs(UV.y * 2.0 - 1.0);
	float aa = smoothstep(0.0, 0.22, edge);
	COLOR = vec4(col.rgb, col.a * aa);
}
"""
	var border_mat = ShaderMaterial.new()
	border_mat.shader = border_shader
	border_mat.set_shader_parameter("palette_tex", _palette_tex)

	_border_mesh_instance = MeshInstance2D.new()
	_border_mesh_instance.name = "CountryBordersMesh"
	_border_mesh_instance.z_index = 1
	_border_mesh_instance.material = border_mat
	add_child(_border_mesh_instance)

	var sub_shader = Shader.new()
	sub_shader.code = """shader_type canvas_item;
uniform vec4 line_color = vec4(0.13, 0.16, 0.22, 0.76);
void fragment() {
	float edge = 1.0 - abs(UV.y * 2.0 - 1.0);
	float aa = smoothstep(0.0, 0.24, edge);
	COLOR = vec4(line_color.rgb, line_color.a * aa);
}
"""
	var sub_mat = ShaderMaterial.new()
	sub_mat.shader = sub_shader
	_subdivision_mesh_instance = MeshInstance2D.new()
	_subdivision_mesh_instance.name = "SubdivisionBordersMesh"
	_subdivision_mesh_instance.z_index = 2
	_subdivision_mesh_instance.material = sub_mat
	_subdivision_mesh_instance.visible = show_subdivisions
	add_child(_subdivision_mesh_instance)

	_map_labels_layer = Node2D.new()
	_map_labels_layer.name = "MapLabels2D"
	_map_labels_layer.z_index = 3
	_map_labels_layer.draw.connect(_draw_map_labels_layer)
	add_child(_map_labels_layer)

	# Create separate lightweight SubViewport for dynamic overlays (combat sweeps, highlights, arrows)
	overlay_viewport = SubViewport.new()
	overlay_viewport.name = "OverlayViewport"
	overlay_viewport.disable_3d = true
	overlay_viewport.transparent_bg = true
	overlay_viewport.size = Vector2i(int(MAP_WIDTH * OVERLAY_SCALE), int(MAP_HEIGHT * OVERLAY_SCALE))
	overlay_viewport.msaa_2d = Viewport.MSAA_DISABLED
	overlay_viewport.render_target_clear_mode = SubViewport.CLEAR_MODE_ALWAYS
	overlay_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	add_child(overlay_viewport)
	
	overlay_root = Node2D.new()
	overlay_root.name = "OverlayRoot"
	overlay_root.scale = Vector2(OVERLAY_SCALE, OVERLAY_SCALE)
	overlay_viewport.add_child(overlay_root)
		
	# Initialize attack renderers inside the lightweight overlay viewport
	for i in range(4):
		var r = Node2D.new()
		r.name = "AttackRenderer_" + str(i)
		r.draw.connect(_draw_attack_renderer.bind(i))
		
		var mat = ShaderMaterial.new()
		var shader = Shader.new()
		shader.code = """shader_type canvas_item;
varying vec2 local_pos;
uniform vec2 dir;
uniform float split_proj;
uniform vec4 attacker_color;
uniform vec4 defender_color;
uniform vec4 frontline_color;
uniform float frontline_width;

void vertex() {
	local_pos = VERTEX;
}

void fragment() {
	float proj = dot(local_pos, dir);
	if (proj < split_proj - frontline_width * 0.5) {
		COLOR = attacker_color;
	} else if (proj > split_proj + frontline_width * 0.5) {
		COLOR = defender_color;
	} else {
		COLOR = frontline_color;
	}
}
"""
		mat.shader = shader
		r.material = mat
		r.visible = false
		overlay_root.add_child(r)
		attack_renderers.append(r)
		
	# Instantiate highlight layer on top of attack renderers inside overlay viewport
	highlight_node = Node2D.new()
	highlight_node.name = "Highlight2D"
	highlight_node.draw.connect(_draw_highlights)
	overlay_root.add_child(highlight_node)
		
	scale_polygons()
	# NOTE: no GameState "ready" connection here — that signal fires during autoload
	# startup, before this node exists, so it never fired. Re-scaling is handled by the
	# count-mismatch path in main._sync_split_map_cleanup() and the incremental cache
	# updates in split_country_state()/merge_back_split_countries().
	
	_load_and_process_capital_icon()
	
	set_process(false) # Start paused, only process when flashing or operations are active

func get_overlay_texture() -> Texture2D:
	if overlay_viewport:
		return overlay_viewport.get_texture()
	return null

func trigger_redraw():
	var main_node = get_parent().get_parent() if get_parent() else null
	if main_node and "vector_map_2d" in main_node and main_node.vector_map_2d:
		main_node.vector_map_2d.mark_state_dirty()
		if main_node.vector_map_2d.is_active:
			return
	if main_node and "globe_vector_map" in main_node and main_node.globe_vector_map:
		main_node.globe_vector_map.mark_colors_dirty()
		# GlobeVectorMap renders crisp 3D vectors directly; skip expensive 8K MapViewport redraw
		return
	if _static_meshes_dirty:
		_rebuild_static_map_meshes()
	_update_palette_colors()
	super.queue_redraw()
	if _map_labels_layer:
		_map_labels_layer.queue_redraw()
	if _viewport:
		_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE

func queue_highlight_redraw():
	var main_node = get_parent().get_parent() if get_parent() else null
	if main_node and "vector_map_2d" in main_node and main_node.vector_map_2d:
		main_node.vector_map_2d.mark_highlights_dirty()
		if main_node.vector_map_2d.is_active:
			return
	if main_node and "globe_vector_map" in main_node and main_node.globe_vector_map:
		main_node.globe_vector_map.mark_highlights_dirty()
		var game_rules = _cached_game_rules if _cached_game_rules else get_node_or_null("/root/GameRules")
		var need_overlay: bool = (game_rules != null and not game_rules.active_operations.is_empty()) or not active_flashes.is_empty()
		if not need_overlay and not _had_visible_overlays:
			return
	if highlight_node:
		highlight_node.queue_redraw()
	if overlay_viewport:
		overlay_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE

func flash_country(code: String, color: Color, duration: float = 0.5):
	active_flashes[code] = {
		"timer": duration,
		"max_duration": duration,
		"color": color
	}
	var main_node = get_parent().get_parent() if get_parent() else null
	if main_node and "vector_map_2d" in main_node and main_node.vector_map_2d and main_node.vector_map_2d.is_active:
		main_node.vector_map_2d.mark_highlights_dirty()
		return
	_overlay_dirty = true
	set_process(true)
	queue_highlight_redraw()

func is_country_under_active_attack(code: String) -> bool:
	var game_rules = get_node_or_null("/root/GameRules")
	if not game_rules:
		return false
	for op in game_rules.active_operations:
		if op.get("canceled", false) or op.get("is_reinforcement", false):
			continue
		if op.get("is_staged", false) and not op.get("waiting_for_sources", []).is_empty():
			continue
			
		var tgt = op["target_code"]
		if tgt == code:
			return true
		if code.begins_with(tgt + "_"):
			var c_data = GameState.countries.get(code)
			if c_data and c_data["owner"] == op["attacker_faction"]:
				return true
	return false

func _get_current_under_attack_countries() -> Array:
	var list = []
	var game_rules = get_node_or_null("/root/GameRules")
	if game_rules:
		for op in game_rules.active_operations:
			if op.get("canceled", false):
				continue
			if op.get("is_reinforcement", false):
				continue
			if op.get("is_staged", false) and not op.get("waiting_for_sources", []).is_empty():
				continue
			var code = op["target_code"]
			if not list.has(code):
				list.append(code)
	list.sort()
	return list

func get_operation_direction(op: Dictionary, target_code: String) -> Vector2:
	if op["sources"].is_empty():
		return Vector2.RIGHT
	var first_src_code = op["sources"][0]["code"]
	return get_pixel_direction(first_src_code, target_code)

func get_pixel_direction(src_code: String, tgt_code: String) -> Vector2:
	if not GameState.countries.has(src_code) or not GameState.countries.has(tgt_code):
		return Vector2.RIGHT
	var src_center = GameState.countries[src_code]["center_2d"]
	var tgt_center = GameState.countries[tgt_code]["center_2d"]
	var diff_lon = tgt_center.x - src_center.x
	if diff_lon > 180.0:
		src_center.x += 360.0
	elif diff_lon < -180.0:
		src_center.x -= 360.0
	var src_pixel = to_pixel(src_center)
	var tgt_pixel = to_pixel(tgt_center)
	var dir = (tgt_pixel - src_pixel).normalized()
	if dir.length_squared() < 0.001:
		return Vector2.RIGHT
	return dir

func _draw_cached_polygon(canvas_item: RID, poly: PackedVector2Array, tris: PackedInt32Array, color: Color, fallback_node: CanvasItem = null) -> void:
	if not tris.is_empty():
		RenderingServer.canvas_item_add_triangle_array(canvas_item, tris, poly, PackedColorArray([color]))
	elif fallback_node:
		fallback_node.draw_polygon(poly, [color])

func _draw_attack_renderer(index: int):
	var code = attack_renderer_targets[index]
	if code == "":
		return
	var r = attack_renderers[index]
	var ci = r.get_canvas_item()
	var polys = attack_renderer_polygons[index]
	var tris_list = attack_renderer_triangles[index]
	var white_cols = PackedColorArray([Color.WHITE])
	for i in range(polys.size()):
		var poly = polys[i]
		if poly.size() < 3:
			continue
		var tris: PackedInt32Array = tris_list[i] if i < tris_list.size() else PackedInt32Array()
		if not tris.is_empty():
			RenderingServer.canvas_item_add_triangle_array(ci, tris, poly, white_cols)
		else:
			r.draw_polygon(poly, [Color.WHITE])

func _process(delta):
	# Drive the chunked subnational pixel build (streams across frames instead of one ~1 s
	# freeze — RENDER_PROFILE.md sources 2-3). No-op unless a build is in progress.
	if _sub_scaled_building:
		_sub_scaled_process_chunk()
	# Rebuild per-frame state caches once (avoid redundant recomputation downstream)
	_refresh_state_caches()
	var game_rules = _cached_game_rules
	if not game_rules:
		game_rules = get_node_or_null("/root/GameRules")
		_cached_game_rules = game_rules
	var has_operations = game_rules != null and not game_rules.active_operations.is_empty()
		
	# Update active attack renderers
	var was_visible_mask = 0
	for i in range(attack_renderers.size()):
		if attack_renderers[i].visible:
			was_visible_mask |= (1 << i)
		attack_renderers[i].visible = false
		attack_renderer_targets[i] = ""
		
	if game_rules:
		var idx = 0
		var processed_targets = {}
		for op in game_rules.active_operations:
			if op.get("canceled", false) or op.get("is_reinforcement", false):
				continue
			if op.get("is_staged", false) and not op.get("waiting_for_sources", []).is_empty():
				continue
			var tgt_code = op["target_code"]
			if not GameState.countries.has(tgt_code):
				continue
			if not _visible_cache.get(tgt_code, false):
				continue
			if processed_targets.has(tgt_code):
				continue
				
			processed_targets[tgt_code] = true
			
			if idx < attack_renderers.size():
				var r = attack_renderers[idx]
				attack_renderer_targets[idx] = tgt_code
				
				# Retrieve or calculate combined polys + cached triangles
				var attacker_faction = op["attacker_faction"]
				var combined_polys = []
				var combined_tris = []
				if op.has("_cached_combined_polys"):
					combined_polys = op["_cached_combined_polys"]
					combined_tris = op.get("_cached_combined_tris", [])
				else:
					var temp_polys = []
					var temp_tris = []
					if country_polygons_scaled.has(tgt_code):
						var tgt_polys = country_polygons_scaled[tgt_code]
						var tgt_tris = country_polygons_triangles.get(tgt_code, [])
						for pi in range(tgt_polys.size()):
							temp_polys.append(tgt_polys[pi])
							temp_tris.append(tgt_tris[pi] if pi < tgt_tris.size() else PackedInt32Array())
					for other_code in country_polygons_scaled.keys():
						if other_code.begins_with(tgt_code + "_"):
							var c_data = GameState.countries.get(other_code)
							if c_data and c_data["owner"] == attacker_faction:
								var o_polys = country_polygons_scaled[other_code]
								var o_tris = country_polygons_triangles.get(other_code, [])
								for pi in range(o_polys.size()):
									temp_polys.append(o_polys[pi])
									temp_tris.append(o_tris[pi] if pi < o_tris.size() else PackedInt32Array())
					combined_polys = temp_polys
					combined_tris = temp_tris
					op["_cached_combined_polys"] = combined_polys
					op["_cached_combined_tris"] = combined_tris
					
				attack_renderer_polygons[idx] = combined_polys
				attack_renderer_triangles[idx] = combined_tris
				
				# Update uniforms
				var ratio = clamp(op["progress"] / op["duration"], 0.0, 1.0) * op.get("max_ratio", 1.0)
				var defender_faction = op["defender_faction"]
				
				var attacker_color = GameState.FACTIONS.get(attacker_faction, GameState.FACTIONS["neutral"])["color"]
				var defender_color = GameState.FACTIONS.get(defender_faction, GameState.FACTIONS["neutral"])["color"]
				
				var dir = Vector2.RIGHT
				if op.has("_cached_dir"):
					dir = op["_cached_dir"]
				else:
					dir = get_operation_direction(op, tgt_code)
					op["_cached_dir"] = dir
					
				var min_proj = 0.0
				var max_proj = 0.0
				if op.has("_cached_min_proj"):
					min_proj = op["_cached_min_proj"]
					max_proj = op["_cached_max_proj"]
				else:
					min_proj = 9999999.0
					max_proj = -9999999.0
					if country_polygons_scaled.has(tgt_code):
						for poly in country_polygons_scaled[tgt_code]:
							for pt in poly:
								var p = pt.dot(dir)
								if p < min_proj: min_proj = p
								if p > max_proj: max_proj = p
					op["_cached_min_proj"] = min_proj
					op["_cached_max_proj"] = max_proj
					
				var split_proj = min_proj + ratio * (max_proj - min_proj)
				
				var time_sec = Time.get_ticks_msec() / 1000.0
				var pulse = 0.5 + 0.5 * sin(time_sec * 12.0)
				var frontline_color = Color(1.0, 0.95, 0.4).lerp(Color(1.0, 0.4, 0.15), pulse)
				
				var mat = r.material as ShaderMaterial
				mat.set_shader_parameter("dir", dir)
				mat.set_shader_parameter("split_proj", split_proj)
				mat.set_shader_parameter("attacker_color", attacker_color)
				mat.set_shader_parameter("defender_color", defender_color)
				mat.set_shader_parameter("frontline_color", frontline_color)
				mat.set_shader_parameter("frontline_width", 3.0)
				
				r.visible = true
				# Only re-triangulate/redraw the CanvasItem if its target country or geometry changed
				if _last_drawn_renderer_targets[idx] != tgt_code or _last_drawn_renderer_poly_counts[idx] != combined_polys.size():
					_last_drawn_renderer_targets[idx] = tgt_code
					_last_drawn_renderer_poly_counts[idx] = combined_polys.size()
					r.queue_redraw()
				idx += 1
				
	var now_visible_mask = 0
	for i in range(attack_renderers.size()):
		if attack_renderers[i].visible:
			now_visible_mask |= (1 << i)
	if now_visible_mask != was_visible_mask:
		_overlay_dirty = true
				
	var has_visible_operations = false
	var has_visible_flashes = false
	if game_rules:
		for op in game_rules.active_operations:
			if op.get("canceled", false):
				continue
			if op.get("is_staged", false) and not op.get("waiting_for_sources", []).is_empty():
				continue
			var tgt_code = op["target_code"]
			if _visible_cache.get(tgt_code, false):
				has_visible_operations = true
				break
				
	for code in active_flashes.keys():
		if _visible_cache.get(code, false):
			has_visible_flashes = true
			break
			
	# Don't self-pause while the chunked subnational build is streaming (it is driven from
	# _process); once it completes, the normal idle re-pause resumes on the next frame.
	if active_flashes.is_empty() and not has_operations and not _sub_scaled_building:
		set_process(false)
		update_timer = 0.0
		_overlay_dirty = false
		_had_visible_overlays = false
		queue_highlight_redraw()
		return
		
	var to_remove = []
	for code in active_flashes.keys():
		var flash = active_flashes[code]
		flash["timer"] -= delta
		if flash["timer"] <= 0:
			to_remove.append(code)
			
	for code in to_remove:
		active_flashes.erase(code)
		
	var has_visible_overlays = has_visible_flashes or has_visible_operations
	var visibility_transition = (has_visible_overlays != _had_visible_overlays)
	_had_visible_overlays = has_visible_overlays
		
	# Only redraw the lightweight OverlayViewport at the throttled framerate when something visible is animating
	if has_visible_overlays or not to_remove.is_empty() or _overlay_dirty or visibility_transition:
		update_timer += delta
		if update_timer >= UPDATE_INTERVAL or not to_remove.is_empty() or _overlay_dirty or visibility_transition:
			update_timer = fmod(update_timer, UPDATE_INTERVAL)
			_overlay_dirty = false
			queue_highlight_redraw()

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

# Simplifies a polyline using the Ramer-Douglas-Peucker algorithm.
func simplify_polyline(points: PackedVector2Array, epsilon: float) -> PackedVector2Array:
	if points.size() < 3:
		return points
		
	var dmax = 0.0
	var index = 0
	var end = points.size() - 1
	
	# Line segment line formula parameters: ax + by + c = 0
	var p1 = points[0]
	var p2 = points[end]
	
	var line_vec = p2 - p1
	var line_len = line_vec.length()
	
	for i in range(1, end):
		var p = points[i]
		var d = 0.0
		if line_len > 0.0001:
			# Perpendicular distance from point p to line segment p1-p2
			d = abs(line_vec.x * (p1.y - p.y) - (p1.x - p.x) * line_vec.y) / line_len
		else:
			d = p1.distance_to(p)
			
		if d > dmax:
			index = i
			dmax = d
			
	if dmax > epsilon:
		# Recursive call
		var results1 = simplify_polyline(points.slice(0, index + 1), epsilon)
		var results2 = simplify_polyline(points.slice(index), epsilon)
		
		# Merge results
		var final_points = PackedVector2Array()
		final_points.append_array(results1.slice(0, results1.size() - 1))
		final_points.append_array(results2)
		return final_points
	else:
		return PackedVector2Array([p1, p2])

## Uniform decimation for the texture-country LOD (keeps vertex order; O(n)).
func _decimate_ring(points: PackedVector2Array, cap: int) -> PackedVector2Array:
	if points.size() <= cap:
		return points
	var stride := int(ceil(float(points.size()) / float(cap)))
	if stride < 2:
		stride = 2
	var out := PackedVector2Array()
	var i := 0
	while i < points.size():
		out.append(points[i])
		i += stride
	return points if out.size() < 3 else out

func scale_polygons():
	country_polygons_scaled.clear()
	country_polygons_bounds.clear()
	country_polygons_closed.clear()
	country_polygons_triangles.clear()
	var texture_tri_skipped := 0
	for code in GameState.countries.keys():
		var scaled_polys = []
		var scaled_bounds = []
		var closed_polys = []
		var tri_polys = []
		var country_total_points := 0
		for poly: PackedVector2Array in GameState.countries[code]["polygons"]:
			country_total_points += poly.size()
		var cap_ratio := 1.0
		if country_total_points > COUNTRY_TEXTURE_POINT_CAP:
			cap_ratio = float(COUNTRY_TEXTURE_POINT_CAP) / float(country_total_points)
		for poly: PackedVector2Array in GameState.countries[code]["polygons"]:
			var source_poly := poly
			if cap_ratio < 1.0 and poly.size() > 16:
				var ring_cap := maxi(16, int(round(float(poly.size()) * cap_ratio)))
				source_poly = _decimate_ring(poly, ring_cap)
			var split_polys = split_polygon_at_meridian(source_poly, code)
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
				var triangles = PackedInt32Array()
				if scaled_poly.size() >= 3:
					var simplified = simplify_polyline(scaled_poly, 0.15)
					var simp_tris = Geometry2D.triangulate_polygon(simplified)
					if not simp_tris.is_empty():
						scaled_poly = simplified
						triangles = simp_tris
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
				
				# Verify triangulation viability in pixel space (reuse simp_tris if already computed)
				if triangles.is_empty():
					triangles = Geometry2D.triangulate_polygon(scaled_poly)
				if triangles.is_empty():
					# Try adding a tiny offset to clean self-intersections or colinear segments
					var offset_polys = Geometry2D.offset_polygon(scaled_poly, 0.1)
					if not offset_polys.is_empty():
						for opoly in offset_polys:
							var o_tris: PackedInt32Array = Geometry2D.triangulate_polygon(opoly)
							if o_tris.is_empty():
								# Offset ring still unfillable: keep its outline only.
								texture_tri_skipped += 1
								var closed_skip = PackedVector2Array(opoly)
								closed_skip.append(opoly[0])
								closed_polys.append(closed_skip)
								continue
							scaled_polys.append(opoly)
							tri_polys.append(o_tris)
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
						# Degenerate ring that neither triangulates nor offsets: keep its
						# outline for the country border, but never add an unfillable polygon
						# to the fill mesh (canvas_add_polygon would error every redraw).
						texture_tri_skipped += 1
						var closed_loop = PackedVector2Array(scaled_poly)
						closed_loop.append(scaled_poly[0])
						closed_polys.append(closed_loop)
				else:
					scaled_polys.append(scaled_poly)
					tri_polys.append(triangles)
					# Create closed loop
					var closed_loop = PackedVector2Array(scaled_poly)
					closed_loop.append(scaled_poly[0])
					closed_polys.append(closed_loop)
					scaled_bounds.append(Rect2(min_pt, max_pt - min_pt))
		country_polygons_scaled[code] = scaled_polys
		country_polygons_bounds[code] = scaled_bounds
		country_polygons_closed[code] = closed_polys
		country_polygons_triangles[code] = tri_polys
		_build_country_ribbon_cache(code)
		# Precompute unit-sphere local position for visibility checks (avoids per-call sin/cos)
		var lat_rad = deg_to_rad(GameState.countries[code]["center_2d"].y)
		var lon_rad = deg_to_rad(GameState.countries[code]["center_2d"].x)
		_local_pos_cache[code] = Vector3(
			-sin(lon_rad) * cos(lat_rad),
			sin(lat_rad),
			-cos(lon_rad) * cos(lat_rad)
		)

	_static_meshes_dirty = true
	if texture_tri_skipped > 0:
		print("TEXTURE_TRI_SKIP|rings=", texture_tri_skipped, " (outline kept, fill skipped)")
	# Pre-populate subnational_by_parent index lazily on demand; avoid triangulating 2,515 regions at startup when subdivision borders are off
	_subnational_scaled_ready = false
	_sub_scaled_building = false
	_sub_scaled_queue.clear()
	_sub_scaled_queue_idx = 0
	_sub_scaled_reset_region_cursor()
	subnational_polygons_scaled.clear()
	subnational_polygons_bounds.clear()
	subnational_polygons_closed.clear()
	subnational_by_parent.clear()
	if _subdivision_mesh_instance:
		_subdivision_mesh_instance.mesh = null
	if show_subdivisions:
		_ensure_subnational_scaled()
	trigger_redraw()

func _build_polyline_ribbon_into(closed_poly: PackedVector2Array, half_width: float, out_verts: PackedVector2Array, out_uvs: PackedVector2Array, out_indices: PackedInt32Array, uv_x: float) -> void:
	if closed_poly.size() < 2:
		return
	var cap: float = 0.25 * half_width
	var base_v: int = out_verts.size()
	for i in range(closed_poly.size() - 1):
		var p0: Vector2 = closed_poly[i]
		var p1: Vector2 = closed_poly[i + 1]
		var seg: Vector2 = p1 - p0
		var len_sq: float = seg.length_squared()
		if len_sq < 0.0001:
			continue
		var dir_norm: Vector2 = seg / sqrt(len_sq)
		var p0e: Vector2 = p0 - dir_norm * cap
		var p1e: Vector2 = p1 + dir_norm * cap
		var perp: Vector2 = Vector2(-dir_norm.y, dir_norm.x) * half_width
		out_verts.append(p0e - perp)
		out_verts.append(p0e + perp)
		out_verts.append(p1e + perp)
		out_verts.append(p1e - perp)
		out_uvs.append(Vector2(uv_x, 0.0))
		out_uvs.append(Vector2(uv_x, 1.0))
		out_uvs.append(Vector2(uv_x, 1.0))
		out_uvs.append(Vector2(uv_x, 0.0))
		out_indices.append(base_v)
		out_indices.append(base_v + 1)
		out_indices.append(base_v + 2)
		out_indices.append(base_v)
		out_indices.append(base_v + 2)
		out_indices.append(base_v + 3)
		base_v += 4

func _get_or_alloc_palette_id(code: String) -> int:
	if _country_palette_ids.has(code):
		return _country_palette_ids[code]
	var id: int = 0
	if not _free_palette_ids.is_empty():
		id = _free_palette_ids.pop_back()
	else:
		id = min(_next_palette_id, PALETTE_SIZE - 1)
		_next_palette_id += 1
	_country_palette_ids[code] = id
	return id

func _build_country_ribbon_cache(code: String) -> void:
	var verts := PackedVector2Array()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()
	var closed_polys = country_polygons_closed.get(code, [])
	var hw: float = 2.1 * LINE_SCALE
	for closed_poly in closed_polys:
		_build_polyline_ribbon_into(closed_poly, hw, verts, uvs, indices, 0.0)
	_country_border_ribbons[code] = {
		"verts": verts,
		"indices": indices
	}

func _rebuild_static_map_meshes() -> void:
	_static_meshes_dirty = false
	_fallback_fill_codes.clear()
	if not _fill_mesh_instance or not _border_mesh_instance:
		return

	var fill_verts := PackedVector2Array()
	var fill_uvs := PackedVector2Array()
	var fill_indices := PackedInt32Array()

	var border_verts := PackedVector2Array()
	var border_uvs := PackedVector2Array()
	var border_indices := PackedInt32Array()
	var border_hw: float = 1.65 * LINE_SCALE

	for code in country_polygons_scaled.keys():
		var pid: int = _get_or_alloc_palette_id(code)
		var uv_x: float = (float(pid) + 0.5) / float(PALETTE_SIZE)
		var fill_uv := Vector2(uv_x, 0.25)

		var polys = country_polygons_scaled[code]
		var tris_list = country_polygons_triangles.get(code, [])
		var has_fallback := false
		for i in range(polys.size()):
			var poly: PackedVector2Array = polys[i]
			if poly.size() < 3:
				continue
			var tris: PackedInt32Array = tris_list[i] if i < tris_list.size() else PackedInt32Array()
			if tris.is_empty():
				has_fallback = true
				continue
			var base_v: int = fill_verts.size()
			fill_verts.append_array(poly)
			for _k in range(poly.size()):
				fill_uvs.append(fill_uv)
			for idx in tris:
				fill_indices.append(base_v + idx)
		if has_fallback:
			_fallback_fill_codes.append(code)

		for closed_poly in country_polygons_closed.get(code, []):
			_build_polyline_ribbon_into(closed_poly, border_hw, border_verts, border_uvs, border_indices, uv_x)

	var fill_mesh := ArrayMesh.new()
	if not fill_indices.is_empty():
		var f_arrays := []
		f_arrays.resize(Mesh.ARRAY_MAX)
		f_arrays[Mesh.ARRAY_VERTEX] = fill_verts
		f_arrays[Mesh.ARRAY_TEX_UV] = fill_uvs
		f_arrays[Mesh.ARRAY_INDEX] = fill_indices
		fill_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, f_arrays)
	_fill_mesh_instance.mesh = fill_mesh

	var border_mesh := ArrayMesh.new()
	if not border_indices.is_empty():
		var b_arrays := []
		b_arrays.resize(Mesh.ARRAY_MAX)
		b_arrays[Mesh.ARRAY_VERTEX] = border_verts
		b_arrays[Mesh.ARRAY_TEX_UV] = border_uvs
		b_arrays[Mesh.ARRAY_INDEX] = border_indices
		border_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, b_arrays)
	_border_mesh_instance.mesh = border_mesh

func _update_palette_colors() -> void:
	if not _palette_image or not _palette_tex:
		return
	var use_fow := false
	var visible_dict := {}
	if GameState.current_phase == "playing" or GameState.current_phase == "waiting_for_first_move":
		var game_rules = _cached_game_rules
		if not game_rules:
			game_rules = get_node_or_null("/root/GameRules")
			_cached_game_rules = game_rules
		if game_rules and game_rules.has_method("get_visible_countries"):
			visible_dict = game_rules.get_visible_countries(MultiplayerManager.local_faction)
			use_fow = true

	var fog_tint := Color(0.05, 0.07, 0.12)
	var normal_border := Color(0.05, 0.06, 0.09, 0.90)
	var fog_border := Color(0.02, 0.03, 0.05, 0.92)

	for code in _country_palette_ids.keys():
		if not GameState.countries.has(code):
			continue
		var pid: int = _country_palette_ids[code]
		var c_data = GameState.countries[code]
		var faction_id = c_data["owner"]
		var faction = GameState.FACTIONS.get(faction_id, GameState.FACTIONS["neutral"])
		var base_color: Color = faction["color"]
		var is_revealed := (not use_fow) or visible_dict.has(code)
		if not is_revealed:
			base_color = base_color.lerp(fog_tint, 0.62)
		_palette_image.set_pixel(pid, 0, base_color)
		_palette_image.set_pixel(pid, 1, normal_border if is_revealed else fog_border)

	_palette_tex.update(_palette_image)

func _ensure_subnational_scaled() -> void:
	if _subnational_scaled_ready or _sub_scaled_building:
		return
	# Kick off the streamed build; _process drives _sub_scaled_process_chunk() each frame until done.
	_sub_scaled_building = true
	_sub_scaled_queue = GameState.subnational_regions.keys()
	_sub_scaled_queue_idx = 0
	_sub_scaled_reset_region_cursor()
	_sub_scaled_verts = PackedVector2Array()
	_sub_scaled_uvs = PackedVector2Array()
	_sub_scaled_indices = PackedInt32Array()
	subnational_polygons_scaled.clear()
	subnational_polygons_bounds.clear()
	subnational_polygons_closed.clear()
	subnational_by_parent.clear()
	# map_2d self-pauses when idle (set_process(false) at _ready; re-paused by the
	# no-flashes/no-operations check in _process). Force processing so the streamed build
	# runs to completion; the _process self-pause skips pausing while _sub_scaled_building,
	# then resumes pausing once the build finishes. Without this the build stalls after one frame.
	set_process(true)

## Clears the in-flight region's ring cursor and accumulated scaled geometry. Called when a
## build starts and when scale_polygons() cancels one mid-stream, so no half-built region can
## leak into the next build.
func _sub_scaled_reset_region_cursor() -> void:
	_sub_scaled_ring_idx = 0
	_sub_scaled_pending_polys = []
	_sub_scaled_pending_bounds = []
	_sub_scaled_pending_closed = []

## Processes subnational pixel geometry until SUBNATIONAL_FRAME_POINT_BUDGET source points have
## been consumed, then yields; the region/ring cursor resumes on the next frame. Fills the pick
## caches and appends each ring's border ribbons to the persistent build arrays, then finalizes
## the border mesh once the queue is drained.
func _sub_scaled_process_chunk() -> void:
	if not _sub_scaled_building:
		return
	var frame_points := 0
	var frame_rings := 0
	while _sub_scaled_queue_idx < _sub_scaled_queue.size():
		var code: String = _sub_scaled_queue[_sub_scaled_queue_idx]
		var rings: Array = GameState.subnational_regions[code]["polygons"]
		while _sub_scaled_ring_idx < rings.size():
			var ring: PackedVector2Array = rings[_sub_scaled_ring_idx]
			var ring_points := ring.size()
			# Fit whole rings: stop before a ring that would overshoot the budget. A lone ring
			# heavier than the whole budget still runs (it cannot be split further) so the build
			# always makes progress, but no second ring is ever stacked on top of it.
			if frame_points > 0 and frame_points + ring_points > SUBNATIONAL_FRAME_POINT_BUDGET:
				break
			_append_subnational_scaled_ring(code, ring, _sub_scaled_pending_polys,
				_sub_scaled_pending_bounds, _sub_scaled_pending_closed)
			_sub_scaled_ring_idx += 1
			frame_points += ring_points
			frame_rings += 1
			if frame_points >= SUBNATIONAL_FRAME_POINT_BUDGET:
				break
		if _sub_scaled_ring_idx < rings.size():
			break
		_store_subnational_scaled_region(code, _sub_scaled_pending_polys,
			_sub_scaled_pending_bounds, _sub_scaled_pending_closed)
		_sub_scaled_queue_idx += 1
		_sub_scaled_reset_region_cursor()
		if frame_points >= SUBNATIONAL_FRAME_POINT_BUDGET:
			break
	if _sub_scaled_queue_idx >= _sub_scaled_queue.size():
		_finalize_subnational_scaled_mesh()
		_sub_scaled_building = false
		_subnational_scaled_ready = true
	_sub_scaled_last_frame_points = frame_points
	_sub_scaled_last_frame_rings = frame_rings

## Builds one subnational region's pixel-space pick cache and appends its border ribbons to the
## persistent build arrays. Kept for whole-region callers/diagnostics; the streaming path above
## feeds the same ring helper so a heavy region can span frames.
func _build_subnational_scaled_region(code: String) -> void:
	# One-shot diagnostics only; the streamed path owns the accumulators while a build runs.
	if _sub_scaled_building:
		return
	var scaled_polys: Array = []
	var scaled_bounds: Array = []
	var closed_polys: Array = []
	for poly in GameState.subnational_regions[code]["polygons"]:
		_append_subnational_scaled_ring(code, poly, scaled_polys, scaled_bounds, closed_polys)
	_store_subnational_scaled_region(code, scaled_polys, scaled_bounds, closed_polys)

## Converts one source ring to pixel space, appends its scaled polys/bounds/closed loops to the
## per-region accumulators, and appends its border ribbons to the persistent build arrays.
## Extracted from the old monolithic _build_subnational_scaled_region, now ring-granular.
func _append_subnational_scaled_ring(code: String, poly: PackedVector2Array, out_polys: Array,
		out_bounds: Array, out_closed: Array) -> void:
	var ring_closed: Array = []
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
		if scaled_poly.size() >= 3:
			var simplified = simplify_polyline(scaled_poly, 0.15)
			if simplified.size() >= 3:
				scaled_poly = simplified
		if scaled_poly.size() < 3:
			continue
		var min_pt = scaled_poly[0]
		var max_pt = scaled_poly[0]
		for pt in scaled_poly:
			if pt.x < min_pt.x: min_pt.x = pt.x
			elif pt.x > max_pt.x: max_pt.x = pt.x
			if pt.y < min_pt.y: min_pt.y = pt.y
			elif pt.y > max_pt.y: max_pt.y = pt.y
		var bounds_size = max_pt - min_pt
		if bounds_size.x < 0.5 or bounds_size.y < 0.5:
			continue
		out_polys.append(scaled_poly)
		var closed_loop = PackedVector2Array(scaled_poly)
		closed_loop.append(scaled_poly[0])
		out_closed.append(closed_loop)
		out_bounds.append(Rect2(min_pt, bounds_size))
		ring_closed.append(closed_loop)
	# Append this ring's border ribbons to the persistent build arrays; the batched mesh is
	# assembled once in _finalize_subnational_scaled_mesh (RENDER_PROFILE.md sources 2-3).
	var s_hw: float = 1.10 * LINE_SCALE
	for closed_poly in ring_closed:
		_build_polyline_ribbon_into(closed_poly, s_hw, _sub_scaled_verts, _sub_scaled_uvs, _sub_scaled_indices, 0.5)

## Commits one region's scaled pick/render caches and registers it under its parent country.
func _store_subnational_scaled_region(code: String, scaled_polys: Array, scaled_bounds: Array,
		closed_polys: Array) -> void:
	subnational_polygons_scaled[code] = scaled_polys
	subnational_polygons_bounds[code] = scaled_bounds
	subnational_polygons_closed[code] = closed_polys
	var parent_code = GameState.subnational_regions[code].get("parent_country", "")
	if parent_code != "":
		if not subnational_by_parent.has(parent_code):
			subnational_by_parent[parent_code] = []
		subnational_by_parent[parent_code].append(code)

func _finalize_subnational_scaled_mesh() -> void:
	if not _subdivision_mesh_instance:
		return
	var s_mesh := ArrayMesh.new()
	if not _sub_scaled_indices.is_empty():
		var s_arrays := []
		s_arrays.resize(Mesh.ARRAY_MAX)
		s_arrays[Mesh.ARRAY_VERTEX] = _sub_scaled_verts
		s_arrays[Mesh.ARRAY_TEX_UV] = _sub_scaled_uvs
		s_arrays[Mesh.ARRAY_INDEX] = _sub_scaled_indices
		s_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, s_arrays)
	_subdivision_mesh_instance.mesh = s_mesh
	_subdivision_mesh_instance.visible = show_subdivisions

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
	# Fast path: re-check the previously hovered country first before scanning all 201 countries
	if _last_query_result != "" and country_polygons_scaled.has(_last_query_result):
		var cached_bounds = country_polygons_bounds.get(_last_query_result, [])
		var cached_polys = country_polygons_scaled[_last_query_result]
		for i in range(cached_polys.size()):
			if i < cached_bounds.size() and not cached_bounds[i].has_point(pixel_pos):
				continue
			if Geometry2D.is_point_in_polygon(pixel_pos, cached_polys[i]):
				return _last_query_result

	for code in country_polygons_scaled.keys():
		if code == _last_query_result:
			continue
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

# Find which subnational region contains a given texture-space pixel position.
# Uses a pixel-distance threshold + last-result cache (mirrors get_country_at_pixel)
# to avoid redundant full scans on every mouse motion.
func get_subnational_region_at_pixel(pixel_pos: Vector2) -> String:
	if pixel_pos.distance_to(_last_sub_query_pixel) < 2.0:
		return _last_sub_query_result
		
	_ensure_subnational_scaled()
	_last_sub_query_pixel = pixel_pos
	
	# 1. Fast path: re-check last hovered subnational region
	if _last_sub_query_result != "" and subnational_polygons_scaled.has(_last_sub_query_result):
		var c_bounds = subnational_polygons_bounds.get(_last_sub_query_result, [])
		var c_polys = subnational_polygons_scaled[_last_sub_query_result]
		for i in range(c_polys.size()):
			if i < c_bounds.size() and not c_bounds[i].has_point(pixel_pos):
				continue
			if Geometry2D.is_point_in_polygon(pixel_pos, c_polys[i]):
				return _last_sub_query_result
	
	# 2. Parent-country scoped search (10-50 regions instead of all 2,515)
	if hovered_country_id != "":
		var parent_base = hovered_country_id.split("_")[0]
		for code in subnational_by_parent.get(parent_base, []):
			if code == _last_sub_query_result:
				continue
			var bounds_list = subnational_polygons_bounds.get(code, [])
			var polys = subnational_polygons_scaled[code]
			for i in range(polys.size()):
				if i < bounds_list.size() and not bounds_list[i].has_point(pixel_pos):
					continue
				if Geometry2D.is_point_in_polygon(pixel_pos, polys[i]):
					_last_sub_query_result = code
					return code
					
	# 3. Global fallback (only if outside hovered country bounds)
	for code in subnational_polygons_scaled.keys():
		if code == _last_sub_query_result:
			continue
		var bounds_list = subnational_polygons_bounds.get(code, [])
		var polys = subnational_polygons_scaled[code]
		for i in range(polys.size()):
			if i < bounds_list.size():
				if not bounds_list[i].has_point(pixel_pos):
					continue
			if Geometry2D.is_point_in_polygon(pixel_pos, polys[i]):
				_last_sub_query_result = code
				return code
	_last_sub_query_result = ""
	return ""

func set_hovered_country(code: String):
	if hovered_country_id != code:
		hovered_country_id = code
		queue_highlight_redraw()

func set_selected_country(code: String):
	if code == "":
		selected_countries_ids.clear()
	else:
		selected_countries_ids = [code]
	queue_highlight_redraw()

func set_selected_countries(codes: Array):
	selected_countries_ids = codes
	queue_highlight_redraw()

# Draws a ★ glyph or capital icon + city name label on any CanvasItem at the given geographic lon/lat position.
# Used by both _draw() (base texture) and _draw_highlights() (hover layer).
func _draw_capital_marker(canvas: CanvasItem, geo: Vector2, city_name: String, star_color: Color, label_color: Color, star_size: int, label_size: int) -> void:
	var font = ThemeDB.fallback_font
	var px = to_pixel(geo)
	var icon_h = star_size
	
	if capital_icon:
		var icon_sz = Vector2(star_size, star_size) * 1.8 # Make the icon slightly larger for readability
		var icon_rect = Rect2(px - icon_sz / 2.0, icon_sz)
		# Modulate the icon color using the star_color/faction color
		canvas.draw_texture_rect(capital_icon, icon_rect, false, star_color)
		icon_h = icon_sz.y
	else:
		var star_str = "★"
		var star_sz = font.get_string_size(star_str, HORIZONTAL_ALIGNMENT_CENTER, -1, star_size)
		var star_pos = px - star_sz / 2.0
		star_pos.y += font.get_ascent(star_size)
		canvas.draw_string(font, star_pos + Vector2(1, 1), star_str, HORIZONTAL_ALIGNMENT_CENTER, -1, star_size, Color(0, 0, 0, 0.75))
		canvas.draw_string(font, star_pos, star_str, HORIZONTAL_ALIGNMENT_CENTER, -1, star_size, star_color)
		icon_h = star_sz.y

	var label_sz = font.get_string_size(city_name, HORIZONTAL_ALIGNMENT_CENTER, -1, label_size)
	var label_pos = px - label_sz / 2.0
	label_pos.y += font.get_ascent(label_size) + icon_h * 0.55
	canvas.draw_string(font, label_pos + Vector2(1, 1), city_name, HORIZONTAL_ALIGNMENT_CENTER, -1, label_size, Color(0, 0, 0, 0.75))
	canvas.draw_string(font, label_pos, city_name, HORIZONTAL_ALIGNMENT_CENTER, -1, label_size, label_color)

func _load_and_process_capital_icon():
	var png_path = "res://assets/capital_marker.png"
	var jpg_path = "res://assets/capital_marker.jpg"
	
	# Try to load the PNG as a resource first (works in both editor and exported builds)
	if ResourceLoader.exists(png_path):
		capital_icon = load(png_path)
		if capital_icon:
			print("Loaded capital_icon resource from PNG.")
			return
			
	# If resource load fails and we are in editor, try dynamic processing
	if OS.has_feature("editor"):
		if not FileAccess.file_exists(png_path) and FileAccess.file_exists(jpg_path):
			var img = Image.load_from_file(jpg_path)
			if img:
				img.convert(Image.FORMAT_RGBA8)
				for y in range(img.get_height()):
					for x in range(img.get_width()):
						var col = img.get_pixel(x, y)
						# Key out the dark background
						var brightness = col.r * 0.299 + col.g * 0.587 + col.b * 0.114
						if brightness < 0.15:
							img.set_pixel(x, y, Color(0, 0, 0, 0))
						else:
							# Blend smoothly based on brightness
							var alpha = clamp((brightness - 0.15) / 0.15, 0.0, 1.0)
							col.a = alpha
							img.set_pixel(x, y, col)
				var err = img.save_png(png_path)
				if err == OK:
					print("Processed capital_marker.jpg and saved as capital_marker.png")
				else:
					printerr("Failed to save processed capital_marker.png: ", err)
		
		# Now try loading it dynamically since the editor hasn't imported the new PNG yet
		if FileAccess.file_exists(png_path):
			var img = Image.load_from_file(png_path)
			if img:
				capital_icon = ImageTexture.create_from_image(img)
				print("Loaded capital_icon texture dynamically in editor.")
				return
				
	# Last resort: Try standard load on the JPG fallback if it exists
	if ResourceLoader.exists(jpg_path):
		capital_icon = load(jpg_path)
		if capital_icon:
			print("Loaded capital_icon resource from JPG fallback.")


func _calc_poly_bounds(poly: PackedVector2Array) -> Rect2:
	var min_pt = poly[0]
	var max_pt = poly[0]
	for pt in poly:
		if pt.x < min_pt.x: min_pt.x = pt.x
		elif pt.x > max_pt.x: max_pt.x = pt.x
		if pt.y < min_pt.y: min_pt.y = pt.y
		elif pt.y > max_pt.y: max_pt.y = pt.y
	return Rect2(min_pt, max_pt - min_pt)

func merge_polygon_list(polys: Array) -> Array:
	if polys.is_empty():
		return []
	if polys.size() == 1:
		return polys
		
	# Compute bounding boxes so isolated islands never run Clipper boolean ops
	var raw_polys = []
	var raw_bounds = []
	for poly in polys:
		if poly.size() >= 3:
			raw_polys.append(poly)
			raw_bounds.append(_calc_poly_bounds(poly).grow(0.5))
			
	if raw_polys.size() <= 1:
		return raw_polys
		
	var isolated = []
	var candidates = []
	var candidate_bounds = []
	for i in range(raw_polys.size()):
		var overlaps = false
		var bi: Rect2 = raw_bounds[i]
		for j in range(raw_polys.size()):
			if i != j and bi.intersects(raw_bounds[j]):
				overlaps = true
				break
		if overlaps:
			candidates.append(raw_polys[i])
			candidate_bounds.append(bi)
		else:
			isolated.append(raw_polys[i])
			
	if candidates.is_empty():
		return isolated
		
	# Direct Geometry2D.merge_polygons on intersecting polygons without morphological offset_polygon bloat
	var merged = []
	var merged_bounds = []
	for p_idx in range(candidates.size()):
		var current = candidates[p_idx]
		var current_rect: Rect2 = candidate_bounds[p_idx]
		var i = 0
		while i < merged.size():
			if current_rect.intersects(merged_bounds[i]):
				var res = Geometry2D.merge_polygons(merged[i], current)
				if res.size() == 1:
					current = res[0]
					current_rect = _calc_poly_bounds(current).grow(0.5)
					merged.remove_at(i)
					merged_bounds.remove_at(i)
					i = 0
					continue
			i += 1
		merged.append(current)
		merged_bounds.append(current_rect)
		
	var result_polys = isolated
	for poly in merged:
		if poly.size() >= 3:
			result_polys.append(poly)
	return result_polys

func is_subnational_visible_to_camera(sub_code: String) -> bool:
	var sub_info = GameState.subnational_regions.get(sub_code)
	if sub_info:
		var parent_code = sub_info.get("parent_country", "")
		if parent_code != "":
			return _visible_cache.get(parent_code, is_country_visible_to_camera(parent_code))
	var parts = sub_code.split("-")
	if parts.size() > 0:
		return _visible_cache.get(parts[0], is_country_visible_to_camera(parts[0]))
	return true

func _get_camera_visibility_params() -> Dictionary:
	var main_node = get_parent().get_parent()
	if not main_node or not ("camera_controller" in main_node) or not ("globe_mesh" in main_node):
		return {"valid": false}
	var camera_controller = main_node.camera_controller
	if not camera_controller or not camera_controller.camera:
		return {"valid": false}
	var camera = camera_controller.camera
	if not camera.is_inside_tree() or not camera.current:
		return {"valid": false}
	var globe = main_node.globe_mesh
	if not globe or not globe.is_inside_tree():
		return {"valid": false}
	var cam_local_pos = globe.to_local(camera.global_position)
	var cam_dist = cam_local_pos.length()
	if cam_dist < 0.001:
		return {"valid": false}
	var cam_local_dir = cam_local_pos / cam_dist
	# Horizon dot threshold on unit sphere with generous margin for large countries
	var min_dot = clamp((1.0 / max(cam_dist, 1.05)) - 0.45, -0.25, 0.40)
	return {"valid": true, "dir": cam_local_dir, "min_dot": min_dot}

func is_country_visible_to_camera(code: String) -> bool:
	var c_data = GameState.countries.get(code)
	if not c_data:
		return false
	var params = _get_camera_visibility_params()
	if not params["valid"]:
		return true
	var local_pos = _local_pos_cache.get(code, Vector3.ZERO)
	if local_pos == Vector3.ZERO:
		var center_lat_lon = c_data["center_2d"]
		var lat_rad = deg_to_rad(center_lat_lon.y)
		var lon_rad = deg_to_rad(center_lat_lon.x)
		local_pos = Vector3(
			-sin(lon_rad) * cos(lat_rad),
			sin(lat_rad),
			-cos(lon_rad) * cos(lat_rad)
		)
		_local_pos_cache[code] = local_pos
	return local_pos.dot(params["dir"]) >= params["min_dot"]

# Rebuild per-frame state caches once, so _draw/_draw_highlights/_process
# do O(countries) cache lookups instead of O(countries × ops) recomputation.
func _refresh_state_caches():
	var game_rules = _cached_game_rules
	if not game_rules:
		game_rules = get_node_or_null("/root/GameRules")
		_cached_game_rules = game_rules
	_under_attack_cache.clear()
	if game_rules:
		for op in game_rules.active_operations:
			if op.get("canceled", false) or op.get("is_reinforcement", false):
				continue
			if op.get("is_staged", false) and not op.get("waiting_for_sources", []).is_empty():
				continue
			var tgt = op["target_code"]
			_under_attack_cache[tgt] = true
			for other_code in GameState.countries.keys():
				if other_code.begins_with(tgt + "_"):
					var c_data = GameState.countries.get(other_code)
					if c_data and c_data["owner"] == op["attacker_faction"]:
						_under_attack_cache[other_code] = true
	
	_visible_cache.clear()
	var params = _get_camera_visibility_params()
	if not params["valid"]:
		for code in GameState.countries.keys():
			_visible_cache[code] = true
		return
	var cam_dir: Vector3 = params["dir"]
	var min_dot: float = params["min_dot"]
	for code in GameState.countries.keys():
		var local_pos = _local_pos_cache.get(code, Vector3.ZERO)
		if local_pos == Vector3.ZERO:
			var center_lat_lon = GameState.countries[code]["center_2d"]
			var lat_rad = deg_to_rad(center_lat_lon.y)
			var lon_rad = deg_to_rad(center_lat_lon.x)
			local_pos = Vector3(
				-sin(lon_rad) * cos(lat_rad),
				sin(lat_rad),
				-cos(lon_rad) * cos(lat_rad)
			)
			_local_pos_cache[code] = local_pos
		_visible_cache[code] = local_pos.dot(cam_dir) >= min_dot

func _draw():
	# 1. Fill background (Ocean matching VectorMap2D) + subtle 15 deg tactical graticule behind landmasses
	draw_rect(Rect2(0, 0, MAP_WIDTH, MAP_HEIGHT), Color(0.06, 0.10, 0.16))
	var grid_col := Color(0.11, 0.17, 0.26, 0.20)
	var grid_w := 1.1 * LINE_SCALE
	for lon_g in range(-165, 180, 15):
		var gx := (float(lon_g) + 180.0) * SCALE_X
		draw_line(Vector2(gx, 0.0), Vector2(gx, MAP_HEIGHT), grid_col, grid_w)
	for lat_g in range(-75, 90, 15):
		var gy := (90.0 - float(lat_g)) * SCALE_Y
		draw_line(Vector2(0.0, gy), Vector2(MAP_WIDTH, gy), grid_col, grid_w)

	# Fallback only for any rare self-intersecting polygon that failed ear-clipping triangulation
	if not _fallback_fill_codes.is_empty():
		for code in _fallback_fill_codes:
			if not _country_palette_ids.has(code):
				continue
			var col: Color = _palette_image.get_pixel(_country_palette_ids[code], 0)
			var polys = country_polygons_scaled.get(code, [])
			var tris_list = country_polygons_triangles.get(code, [])
			for i in range(polys.size()):
				var poly = polys[i]
				if poly.size() >= 3 and (i >= tris_list.size() or tris_list[i].is_empty()):
					draw_polygon(poly, [col])

func _draw_map_labels_layer():
	if not _map_labels_layer:
		return
	var use_fow = false
	var visible_dict = {}
	if GameState.current_phase == "playing" or GameState.current_phase == "waiting_for_first_move":
		var game_rules = _cached_game_rules
		if not game_rules:
			game_rules = get_node_or_null("/root/GameRules")
			_cached_game_rules = game_rules
		if game_rules and game_rules.has_method("get_visible_countries"):
			visible_dict = game_rules.get_visible_countries(MultiplayerManager.local_faction)
			use_fow = true

	# 5. Draw flat troop labels on the texture if 2D mode is active (UITheme pills)
	if GameState.show_troop_labels == "2d":
		var font = ThemeDB.fallback_font
		var font_size = int(24 * LINE_SCALE)
		var ascent = font.get_ascent(font_size)
			
		for code in country_polygons_scaled.keys():
			var c_data = GameState.countries[code]
			var center_pixel = to_pixel(c_data["center_2d"])
			
			var is_lbl_visible = (not use_fow) or visible_dict.has(code)
			var txt = str(c_data["army_strength"]) if is_lbl_visible else "???"
			var text_color = UITheme.COLOR_TEXT_PRIMARY if is_lbl_visible else Color(UITheme.COLOR_TEXT_MUTED.r, UITheme.COLOR_TEXT_MUTED.g, UITheme.COLOR_TEXT_MUTED.b, 0.8)
			
			var string_size = font.get_string_size(txt, HORIZONTAL_ALIGNMENT_CENTER, -1, font_size)
			var pad = Vector2(10.0 * LINE_SCALE, 4.0 * LINE_SCALE)
			var pill_sz = string_size + pad * 2.0
			var pill_rect = Rect2(center_pixel - pill_sz * 0.5, pill_sz)
			_map_labels_layer.draw_rect(pill_rect, Color(UITheme.COLOR_BG_DEEP.r, UITheme.COLOR_BG_DEEP.g, UITheme.COLOR_BG_DEEP.b, 0.78), true)
			_map_labels_layer.draw_rect(pill_rect, UITheme.COLOR_BORDER_SUBTLE, false, 1.0 * LINE_SCALE)
			var text_pos = Vector2(center_pixel.x - string_size.x * 0.5, pill_rect.position.y + pad.y + ascent * 0.92)
			_map_labels_layer.draw_string(font, text_pos, txt, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, text_color)

# Interpolates position and direction along a multi-segment pixel path using cached lengths.
func interpolate_path_pixels_cached(src: Dictionary, ratio: float) -> Dictionary:
	var path_pixels = src.get("_cached_path_pixels", [])
	if path_pixels.size() < 2:
		return {"position": Vector2.ZERO, "direction": Vector2.RIGHT}
	if path_pixels.size() == 2:
		var p = path_pixels[0].lerp(path_pixels[1], ratio)
		var d = (path_pixels[1] - path_pixels[0]).normalized()
		return {"position": p, "direction": d}
		
	var segment_lengths = src.get("_cached_segment_lengths", [])
	var total_length = src.get("_cached_total_length", 0.0)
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

func _draw_country_ribbon(ci: RID, code: String, color: Color) -> void:
	var rib = _country_border_ribbons.get(code)
	if rib and not rib["indices"].is_empty():
		RenderingServer.canvas_item_add_triangle_array(ci, rib["indices"], rib["verts"], PackedColorArray([color]))

func _draw_highlights():
	# Refresh visibility cache when _process is paused so hover/staged ops stay accurate
	if not is_processing():
		_refresh_state_caches()

	var hi_ci = highlight_node.get_canvas_item()
	var game_rules = _cached_game_rules
	if not game_rules:
		game_rules = get_node_or_null("/root/GameRules")
		_cached_game_rules = game_rules

	var main_node = get_parent().get_parent() if get_parent() else null
	var use_globe_vec: bool = main_node != null and "globe_vector_map" in main_node and main_node.globe_vector_map != null

	# Draw hover and selection overlays on top of the static base map unless GlobeVectorMap handles them crisply in 3D.
	if not use_globe_vec:
		# 1. Draw hovered country highlight fill (lightened base color)
		if hovered_country_id != "" and country_polygons_scaled.has(hovered_country_id):
			var polys = country_polygons_scaled[hovered_country_id]
			var tris_list = country_polygons_triangles.get(hovered_country_id, [])
			var c_data = GameState.countries[hovered_country_id]
			var faction_id = c_data["owner"]
			var faction = GameState.FACTIONS.get(faction_id, GameState.FACTIONS["neutral"])
			var draw_color = faction["color"].lightened(0.15)
			
			for i in range(polys.size()):
				var poly = polys[i]
				if poly.size() >= 3:
					var tris: PackedInt32Array = tris_list[i] if i < tris_list.size() else PackedInt32Array()
					_draw_cached_polygon(hi_ci, poly, tris, draw_color, highlight_node)

		# 2. Draw selected countries highlight fills (lightened base color)
		for selected_code in selected_countries_ids:
			if selected_code != "" and country_polygons_scaled.has(selected_code):
				var polys = country_polygons_scaled[selected_code]
				var tris_list = country_polygons_triangles.get(selected_code, [])
				var c_data = GameState.countries[selected_code]
				var faction_id = c_data["owner"]
				var faction = GameState.FACTIONS.get(faction_id, GameState.FACTIONS["neutral"])
				var draw_color = faction["color"].lightened(0.3)
				
				for i in range(polys.size()):
					var poly = polys[i]
					if poly.size() >= 3:
						var tris: PackedInt32Array = tris_list[i] if i < tris_list.size() else PackedInt32Array()
						_draw_cached_polygon(hi_ci, poly, tris, draw_color, highlight_node)

		# 2.5. Draw subnational borders over hovered/selected fills + hovered subnational region overlay
		if show_subdivisions:
			var highlighted_parents = []
			if hovered_country_id != "":
				highlighted_parents.append(hovered_country_id)
			for selected_code in selected_countries_ids:
				if selected_code != "" and not highlighted_parents.has(selected_code):
					highlighted_parents.append(selected_code)
			for parent_code in highlighted_parents:
				for sub_code in subnational_by_parent.get(parent_code, []):
					for closed_poly in subnational_polygons_closed.get(sub_code, []):
						highlight_node.draw_polyline(closed_poly, Color(0.25, 0.25, 0.25, 0.55), 1.0 * LINE_SCALE, true)

			if hovered_subnational_id != "" and subnational_polygons_scaled.has(hovered_subnational_id):
				var sub_polys = subnational_polygons_scaled[hovered_subnational_id]
				var sub_fill = Color(1.0, 1.0, 1.0, 0.2)
				for poly in sub_polys:
					if poly.size() >= 3:
						highlight_node.draw_polygon(poly, [sub_fill])
				var sub_closed = subnational_polygons_closed.get(hovered_subnational_id, [])
				for closed_poly in sub_closed:
					highlight_node.draw_polyline(closed_poly, Color(1.0, 1.0, 1.0, 0.8), 2.0 * LINE_SCALE, true)

		# 2.8. Draw hovered & selected country outlines (cached ribbon = 1 draw call per country)
		if hovered_country_id != "" and country_polygons_scaled.has(hovered_country_id):
			if not selected_countries_ids.has(hovered_country_id):
				_draw_country_ribbon(hi_ci, hovered_country_id, Color(1.0, 1.0, 1.0))

		for selected_code in selected_countries_ids:
			if selected_code != "" and country_polygons_scaled.has(selected_code):
				_draw_country_ribbon(hi_ci, selected_code, Color(1.0, 0.85, 0.1))

	# 3. Draw active country flashes
	for code in active_flashes.keys():
		if country_polygons_scaled.has(code):
			if not _visible_cache.get(code, false):
				continue
			var flash = active_flashes[code]
			var alpha = flash["timer"] / flash["max_duration"]
			var draw_color = Color(flash["color"], alpha * 0.6)
			
			var polys = country_polygons_scaled[code]
			var tris_list = country_polygons_triangles.get(code, [])
			for i in range(polys.size()):
				var poly = polys[i]
				if poly.size() >= 3:
					var tris: PackedInt32Array = tris_list[i] if i < tris_list.size() else PackedInt32Array()
					_draw_cached_polygon(hi_ci, poly, tris, draw_color, highlight_node)

	# 4 & 5. Process active operations in a single pass to gather conflict outlines and arrow graphics
	var conflict_countries = {} # code -> Color
	var arrows_to_draw = []
	
	if game_rules and not game_rules.active_operations.is_empty():
		var font = ThemeDB.fallback_font
		var font_size = int(14 * LINE_SCALE)
		for op in game_rules.active_operations:
			if op.get("canceled", false):
				continue
			var attacker_faction = op["attacker_faction"]
			var faction = GameState.FACTIONS.get(attacker_faction, GameState.FACTIONS["neutral"])
			var faction_color = faction["color"]
			
			var tgt_code = op["target_code"]
			if not GameState.countries.has(tgt_code):
				continue
				
			if not _visible_cache.get(tgt_code, false):
				continue
			
			conflict_countries[tgt_code] = faction_color
			
			var is_staged = op.get("is_staged", false)
			var ratio = 1.0 if is_staged else clamp(op["progress"] / op["duration"], 0.0, 1.0)
			
			var op_color = faction_color
			if is_staged:
				op_color.a = 0.45 # Ghost arrow for staged operations
				
			for src in op["sources"]:
				var src_code = src["code"]
				if not GameState.countries.has(src_code):
					continue
				
				conflict_countries[src_code] = faction_color
				
				# Pre-calculate path pixels & segment metrics on the source dictionary (cached on first access)
				var path_pixels = []
				if not src.has("_cached_path_pixels"):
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
					
					src["_cached_path_pixels"] = path_pixels
					
					# Pre-calculate segment distances
					var segment_lengths = []
					var total_length = 0.0
					if path_pixels.size() >= 2:
						for i in range(path_pixels.size() - 1):
							var l = path_pixels[i].distance_to(path_pixels[i + 1])
							segment_lengths.append(l)
							total_length += l
					src["_cached_segment_lengths"] = segment_lengths
					src["_cached_total_length"] = total_length
				else:
					path_pixels = src["_cached_path_pixels"]
				
				if path_pixels.size() < 2:
					continue
					
				# Calculate current position and direction along the path using cached lengths
				var interp = interpolate_path_pixels_cached(src, ratio)
				
				# Cache string and string size based on the current force
				if not src.has("_cached_force") or src["_cached_force"] != src["force"]:
					src["_cached_force"] = src["force"]
					src["_cached_force_string"] = str(src["force"])
					src["_cached_force_string_size"] = font.get_string_size(src["_cached_force_string"], HORIZONTAL_ALIGNMENT_CENTER, -1, font_size)
				
				arrows_to_draw.append({
					"path_pixels": path_pixels,
					"segment_lengths": src["_cached_segment_lengths"],
					"total_length": src["_cached_total_length"],
					"current_pixel": interp["position"],
					"direction": interp["direction"],
					"color": op_color,
					"ratio": ratio,
					"force_str": src["_cached_force_string"],
					"force_size": src["_cached_force_string_size"]
				})

	# Draw active conflict outlines using cached border ribbons (1 draw call per country)
	if not conflict_countries.is_empty():
		var time_sec = Time.get_ticks_msec() / 1000.0
		var pulse = 0.5 + 0.5 * sin(time_sec * 8.0) # fast pulse frequency
		for code in conflict_countries.keys():
			if not _visible_cache.get(code, false):
				continue
			var border_color = conflict_countries[code]
			var pulse_color = Color(border_color.r, border_color.g, border_color.b, 0.35 + 0.65 * pulse)
			_draw_country_ribbon(hi_ci, code, pulse_color)

	# Draw active operations campaign arrows & text labels (properly layered on top of outlines)
	if not arrows_to_draw.is_empty():
		var font = ThemeDB.fallback_font
		var font_size = int(14 * LINE_SCALE)
		for arr in arrows_to_draw:
			var path_pixels = arr["path_pixels"]
			var current_pixel = arr["current_pixel"]
			var op_color = arr["color"]
			var ratio = arr["ratio"]
			
			# Draw the arrow shaft along the path up to current_pixel using a single polyline
			var segment_lengths = arr["segment_lengths"]
			var total_length = arr["total_length"]
			var target_dist = ratio * total_length
			
			var shaft_pts = PackedVector2Array()
			var drawn_dist = 0.0
			for i in range(path_pixels.size() - 1):
				shaft_pts.append(path_pixels[i])
				var l = segment_lengths[i]
				if drawn_dist + l >= target_dist:
					shaft_pts.append(current_pixel)
					break
				drawn_dist += l
				
			if shaft_pts.size() >= 2:
				highlight_node.draw_polyline(shaft_pts, op_color, 4.0 * LINE_SCALE, true)
			
			# Draw the arrowhead pointing towards the target
			var direction = arr["direction"]
			if direction.length_squared() > 0.001:
				var angle = direction.angle()
				var size = 12.0 * LINE_SCALE
				var p1 = current_pixel + direction * size
				var p2 = current_pixel + Vector2.RIGHT.rotated(angle + 2.4) * (size * 0.8)
				var p3 = current_pixel + Vector2.RIGHT.rotated(angle - 2.4) * (size * 0.8)
				highlight_node.draw_polygon(PackedVector2Array([p1, p2, p3]), [op_color])
				
				# Draw the force value floating label at the arrowhead
				var txt = arr["force_str"]
				var string_size = arr["force_size"]
				
				# Offset text above/below the arrowhead to avoid overlap
				var offset_dir = Vector2(-direction.y, direction.x) # Perpendicular to direction
				if offset_dir.y > 0:
					offset_dir = -offset_dir
				var text_pos = current_pixel + offset_dir * (18.0 * LINE_SCALE) - string_size / 2.0
				text_pos.y += font.get_ascent(font_size)
				
				# Draw the force value floating label with shadow
				highlight_node.draw_string(font, text_pos + Vector2(1, 1), txt, HORIZONTAL_ALIGNMENT_CENTER, -1, font_size, Color.BLACK)
				highlight_node.draw_string(font, text_pos, txt, HORIZONTAL_ALIGNMENT_CENTER, -1, font_size, Color.WHITE)

func to_geo(pt: Vector2) -> Vector2:
	return Vector2(
		(pt.x / SCALE_X) - 180.0,
		90.0 - (pt.y / SCALE_Y)
	)

func get_adjective_for_faction_name(faction_name: String) -> String:
	var overrides = {
		"Germany": "German",
		"France": "French",
		"Spain": "Spanish",
		"United Kingdom": "British",
		"United States": "American",
		"China": "Chinese",
		"Japan": "Japanese",
		"Greece": "Greek",
		"Poland": "Polish",
		"Turkey": "Turkish",
		"Canada": "Canadian",
		"Brazil": "Brazilian",
		"Mexico": "Mexican",
		"Egypt": "Egyptian",
		"Sweden": "Swedish",
		"Norway": "Norwegian",
		"Denmark": "Danish",
		"Netherlands": "Dutch",
		"Portugal": "Portuguese",
		"Philippines": "Filipino",
		"South Korea": "Korean",
		"North Korea": "Korean",
		"Vietnam": "Vietnamese",
		"Thailand": "Thai",
		"Malaysia": "Malaysian",
		"Indonesia": "Indonesian",
		"Australia": "Australian",
		"New Zealand": "New Zealand",
		"South Africa": "South African",
		"Nigeria": "Nigerian",
		"Kenya": "Kenyan",
		"Argentina": "Argentinian",
		"Chile": "Chilean",
		"Colombia": "Colombian",
		"Peru": "Peruvian",
		"Ukraine": "Ukrainian",
		"Finland": "Finnish",
		"Switzerland": "Swiss",
		"Austria": "Austrian",
		"Belgium": "Belgian",
		"Czech Republic": "Czech",
		"Hungary": "Hungarian",
		"Romania": "Romanian",
		"Saudi Arabia": "Saudi",
		"Iran": "Iranian",
		"Iraq": "Iraqi",
		"Israel": "Israeli",
		"Pakistan": "Pakistani",
		"Bangladesh": "Bangladeshi",
		"Ireland": "Irish",
		"Italy": "Italian",
		"Russia": "Russian",
		"India": "Indian"
	}
	if overrides.has(faction_name):
		return overrides[faction_name]
	
	if faction_name.ends_with("land"):
		return faction_name.replace("land", "ish")
	if faction_name.ends_with("ia"):
		return faction_name + "n"
	if faction_name.ends_with("a"):
		return faction_name + "n"
	if faction_name.ends_with("y"):
		return faction_name.substr(0, faction_name.length() - 1) + "ish"
	return faction_name

func _finalize_scaled_cache_for_country(code: String, scaled_polys: Array) -> void:
	# Merge adjacent split segments of the country in pixel space
	var merged_polys = merge_polygon_list(scaled_polys)
	
	var final_polys = []
	var scaled_bounds = []
	var closed_polys = []
	var tri_polys = []
	for poly in merged_polys:
		if poly.size() < 3:
			continue
		if poly.size() > 400:
			var simp = simplify_polyline(poly, 0.45)
			if simp.size() >= 3:
				poly = simp
		var min_pt = poly[0]
		var max_pt = poly[0]
		for pt in poly:
			if pt.x < min_pt.x: min_pt.x = pt.x
			elif pt.x > max_pt.x: max_pt.x = pt.x
			if pt.y < min_pt.y: min_pt.y = pt.y
			elif pt.y > max_pt.y: max_pt.y = pt.y
			
		var bounds_size = max_pt - min_pt
		if bounds_size.x < 0.5 or bounds_size.y < 0.5:
			continue
			
		final_polys.append(poly)
		tri_polys.append(Geometry2D.triangulate_polygon(poly))
		var closed_loop = PackedVector2Array(poly)
		closed_loop.append(poly[0])
		closed_polys.append(closed_loop)
		scaled_bounds.append(Rect2(min_pt, bounds_size))
		
	country_polygons_scaled[code] = final_polys
	country_polygons_bounds[code] = scaled_bounds
	country_polygons_closed[code] = closed_polys
	country_polygons_triangles[code] = tri_polys
	_build_country_ribbon_cache(code)
	_static_meshes_dirty = true

func _build_scaled_cache_for_country(code: String):
	if not GameState.countries.has(code):
		return
	var scaled_polys = []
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
			if scaled_poly.size() >= 3:
				scaled_poly = simplify_polyline(scaled_poly, 0.15)
			if scaled_poly.size() >= 3:
				scaled_polys.append(scaled_poly)
	_finalize_scaled_cache_for_country(code, scaled_polys)

## Unions polygons that touch/overlap into combined outlines, so internal cut lines
## (repeated partial captures into the same split country, merge-back after a full
## conquest) never render as borders. Godot's boolean union is robust to the vertex
## subdivision differences that defeat the globe's exact edge-key seam scan
## (2026-12-07 live-test report: an interior border line stayed drawn after conquest).
func _union_adjacent_polygons(polys: Array) -> Array:
	var out: Array = []
	for p in polys:
		var poly: PackedVector2Array = p
		if poly.size() < 3:
			continue
		var merged := false
		for i in range(out.size()):
			if not _can_union_polys(out[i], poly):
				continue
			var res := Geometry2D.merge_polygons(out[i], poly)
			if res.size() == 1:
				out[i] = res[0]
				merged = true
				break
		if not merged:
			out.append(poly)
	# A result may now touch an earlier entry; repeat until stable (lists are small).
	var changed := true
	while changed:
		changed = false
		for i in range(out.size()):
			for j in range(i + 1, out.size()):
				if not _can_union_polys(out[i], out[j]):
					continue
				var res2 := Geometry2D.merge_polygons(out[i], out[j])
				if res2.size() == 1:
					out[i] = res2[0]
					out.remove_at(j)
					changed = true
					break
			if changed:
				break
	return out

## Boolean ops treat lon/lat as plain 2D: a polygon that wraps the antimeridian spans
## the whole map, so unioning it would produce garbage. Such pairs stay separate (the
## pre-existing behaviour — no union, but no corruption either).
func _can_union_polys(a: PackedVector2Array, b: PackedVector2Array) -> bool:
	return _lon_span(a) <= 180.0 and _lon_span(b) <= 180.0

func _lon_span(poly: PackedVector2Array) -> float:
	var min_lon := 999.0
	var max_lon := -999.0
	for pt in poly:
		if pt.x < min_lon: min_lon = pt.x
		if pt.x > max_lon: max_lon = pt.x
	return max_lon - min_lon

func _poly_area_sum(polys: Array) -> float:
	var total := 0.0
	for poly in polys:
		if poly.size() < 3:
			continue
		var s := 0.0
		for i in poly.size():
			var a: Vector2 = poly[i]
			var b: Vector2 = poly[(i + 1) % poly.size()]
			s += a.x * b.y - b.x * a.y
		total += absf(s) * 0.5
	return total

func split_country_state(target_code: String, source_code: String, ratio: float, attacker_faction: String):
	if not GameState.countries.has(target_code) or not GameState.countries.has(source_code):
		return
		
	var target_country = GameState.countries[target_code]
	var faction_name = GameState.FACTIONS.get(attacker_faction, {}).get("name", "Neutral")
	var adjective = get_adjective_for_faction_name(faction_name)
	var new_code = target_code + "_" + attacker_faction
	
	var dir = get_pixel_direction(source_code, target_code)
	var perp = Vector2(-dir.y, dir.x)
	
	var min_proj = 9999999.0
	var max_proj = -9999999.0
	var polys = country_polygons_scaled.get(target_code, [])
	for poly in polys:
		for pt in poly:
			var p = pt.dot(dir)
			if p < min_proj: min_proj = p
			if p > max_proj: max_proj = p
			
	if max_proj - min_proj < 0.5:
		return
		
	var split_proj = min_proj + ratio * (max_proj - min_proj)
	var split_pt = dir * split_proj
	
	var L = 10000.0
	var attacker_rect = PackedVector2Array([
		split_pt + perp * L,
		split_pt - perp * L,
		split_pt - perp * L - dir * L,
		split_pt + perp * L - dir * L
	])
	var defender_rect = PackedVector2Array([
		split_pt + perp * L,
		split_pt - perp * L,
		split_pt - perp * L + dir * L,
		split_pt + perp * L + dir * L
	])
	
	var attacker_pixel_polys = []
	var defender_pixel_polys = []
	
	for poly in polys:
		var apolys = Geometry2D.intersect_polygons(poly, attacker_rect)
		var dpolys = Geometry2D.intersect_polygons(poly, defender_rect)
		for ap in apolys:
			if ap.size() >= 3:
				attacker_pixel_polys.append(ap)
		for dp in dpolys:
			if dp.size() >= 3:
				defender_pixel_polys.append(dp)
				
	if attacker_pixel_polys.is_empty() or defender_pixel_polys.is_empty():
		return
		
	var attacker_geo_polys = []
	for poly in attacker_pixel_polys:
		var geo_poly = PackedVector2Array()
		for pt in poly:
			geo_poly.append(to_geo(pt))
		attacker_geo_polys.append(geo_poly)
		
	var defender_geo_polys = []
	for poly in defender_pixel_polys:
		var geo_poly = PackedVector2Array()
		for pt in poly:
			geo_poly.append(to_geo(pt))
		defender_geo_polys.append(geo_poly)

	# B1: apportion population, endowments, and manpower by the actual split
	# area so a partial conquest cannot create a free tax province or a
	# population-less zone. Shares are captured before the parent is mutated.
	var attacker_area := _poly_area_sum(attacker_pixel_polys)
	var defender_area := _poly_area_sum(defender_pixel_polys)
	var total_split_area := attacker_area + defender_area
	var attack_share := (attacker_area / total_split_area) if total_split_area > 0.0 else ratio
	var defend_share := 1.0 - attack_share
	var old_pop := float(target_country.get("population", 0.0))
	var old_oil := float(target_country.get("oil_production_bbl_per_year", 0.0))
	var old_coal := float(target_country.get("coal_production_tonnes_per_year", 0.0))
	var old_iron := float(target_country.get("iron_ore_production_tonnes_per_year", 0.0))
	var old_manpower := float(target_country.get("manpower", 0.0))
	var old_mva = target_country.get("manufacturing_value_added_usd", null)

	target_country["population"] = old_pop * defend_share
	target_country["oil_production_bbl_per_year"] = old_oil * defend_share
	target_country["coal_production_tonnes_per_year"] = old_coal * defend_share
	target_country["iron_ore_production_tonnes_per_year"] = old_iron * defend_share
	target_country["manpower"] = old_manpower * defend_share
	target_country["manpower_max"] = GameState.get_manpower_max_for_population(target_country["population"])
	target_country["manpower"] = minf(float(target_country["manpower"]), float(target_country["manpower_max"]))
	if old_mva != null:
		target_country["manufacturing_value_added_usd"] = float(old_mva) * defend_share
		
	target_country["polygons"] = defender_geo_polys
	target_country["center_2d"] = GameState.calculate_centroid(defender_geo_polys)
	# Update precomputed local position for visibility checks
	var lat_rad = deg_to_rad(target_country["center_2d"].y)
	var lon_rad = deg_to_rad(target_country["center_2d"].x)
	_local_pos_cache[target_code] = Vector3(-sin(lon_rad) * cos(lat_rad), sin(lat_rad), -cos(lon_rad) * cos(lat_rad))
	var target_bounds = []
	for poly in defender_geo_polys:
		var min_pt = poly[0]
		var max_pt = poly[0]
		for pt in poly:
			if pt.x < min_pt.x: min_pt.x = pt.x
			elif pt.x > max_pt.x: max_pt.x = pt.x
			if pt.y < min_pt.y: min_pt.y = pt.y
			elif pt.y > max_pt.y: max_pt.y = pt.y
		target_bounds.append(Rect2(min_pt, max_pt - min_pt))
	target_country["bounds"] = target_bounds
	
	var new_country = null
	var is_new = false
	if GameState.countries.has(new_code):
		new_country = GameState.countries[new_code]
		var existing_geos = new_country["polygons"]
		for gp in attacker_geo_polys:
			existing_geos.append(gp)
		var merged_geos: Array = _union_adjacent_polygons(existing_geos)
		new_country["polygons"] = merged_geos
		new_country["center_2d"] = GameState.calculate_centroid(merged_geos)
		new_country["population"] = float(new_country.get("population", 0.0)) + old_pop * attack_share
		new_country["oil_production_bbl_per_year"] = float(new_country.get("oil_production_bbl_per_year", 0.0)) + old_oil * attack_share
		new_country["coal_production_tonnes_per_year"] = float(new_country.get("coal_production_tonnes_per_year", 0.0)) + old_coal * attack_share
		new_country["iron_ore_production_tonnes_per_year"] = float(new_country.get("iron_ore_production_tonnes_per_year", 0.0)) + old_iron * attack_share
		new_country["manpower"] = float(new_country.get("manpower", 0.0)) + old_manpower * attack_share
		new_country["manpower_max"] = GameState.get_manpower_max_for_population(new_country["population"])
		new_country["manpower"] = minf(float(new_country["manpower"]), float(new_country["manpower_max"]))
		
		var new_bounds = []
		for poly in merged_geos:
			var min_pt = poly[0]
			var max_pt = poly[0]
			for pt in poly:
				if pt.x < min_pt.x: min_pt.x = pt.x
				elif pt.x > max_pt.x: max_pt.x = pt.x
				if pt.y < min_pt.y: min_pt.y = pt.y
				elif pt.y > max_pt.y: max_pt.y = pt.y
			new_bounds.append(Rect2(min_pt, max_pt - min_pt))
		new_country["bounds"] = new_bounds
	else:
		is_new = true
		var merged_attack: Array = _union_adjacent_polygons(attacker_geo_polys)
		var new_bounds = []
		for poly in merged_attack:
			var min_pt = poly[0]
			var max_pt = poly[0]
			for pt in poly:
				if pt.x < min_pt.x: min_pt.x = pt.x
				elif pt.x > max_pt.x: max_pt.x = pt.x
				if pt.y < min_pt.y: min_pt.y = pt.y
				elif pt.y > max_pt.y: max_pt.y = pt.y
			new_bounds.append(Rect2(min_pt, max_pt - min_pt))
			
		new_country = {
			"id": new_code,
			"name": adjective + " " + target_country["name"],
			"owner": attacker_faction,
			"home_faction": String(target_country.get("home_faction", attacker_faction)),
			"army_strength": 1,
			"population": old_pop * attack_share,
			"oil_production_bbl_per_year": old_oil * attack_share,
			"coal_production_tonnes_per_year": old_coal * attack_share,
			"iron_ore_production_tonnes_per_year": old_iron * attack_share,
			"manufacturing_value_added_usd": (float(old_mva) * attack_share) if old_mva != null else null,
			"industry_index": float(target_country.get("industry_index", 0.0)),
			"manpower": old_manpower * attack_share,
			"manpower_max": GameState.get_manpower_max_for_population(old_pop * attack_share),
			"tax_income_base": 0.0,
			"oil_yield": 0.0,
			"coal_yield": 0.0,
			"iron_yield": 0.0,
			"money_production": 0.0,
			"coal_production": 0.0,
			"iron_production": 0.0,
			"oil_production": 0.0,
			"polygons": merged_attack,
			"bounds": new_bounds,
			"center_2d": GameState.calculate_centroid(merged_attack)
		}
		new_country["manpower"] = minf(float(new_country["manpower"]), float(new_country["manpower_max"]))
		GameState.countries[new_code] = new_country
		# Update precomputed local position for the new/split country
		var n_lat = deg_to_rad(new_country["center_2d"].y)
		var n_lon = deg_to_rad(new_country["center_2d"].x)
		_local_pos_cache[new_code] = Vector3(-sin(n_lon) * cos(n_lat), sin(n_lat), -cos(n_lon) * cos(n_lat))
		
	# Build pixel caches directly from already-split pixel polygons (avoids geo round-trip & re-simplification)
	_finalize_scaled_cache_for_country(target_code, defender_pixel_polys)
	if is_new:
		_finalize_scaled_cache_for_country(new_code, attacker_pixel_polys)
	else:
		var combined_attacker_polys = []
		for ep in country_polygons_scaled.get(new_code, []):
			combined_attacker_polys.append(ep)
		for ap in attacker_pixel_polys:
			combined_attacker_polys.append(ap)
		_finalize_scaled_cache_for_country(new_code, combined_attacker_polys)
	GameState.refresh_endowment_yields()
	GameState.update_faction_incomes()
	_last_drawn_renderer_targets = ["", "", "", ""]
	_last_drawn_renderer_poly_counts = [0, 0, 0, 0]
	
	var main_loop = Engine.get_main_loop()
	if main_loop:
		var main_node = main_loop.current_scene
		if main_node:
			if main_node.has_method("update_country_label"):
				main_node.update_country_label(target_code)
			if is_new:
				main_node.call_deferred("spawn_labels_for_new_country", new_code)
			else:
				if main_node.has_method("update_country_label"):
					main_node.update_country_label(new_code)
			if "vector_map_2d" in main_node and main_node.vector_map_2d:
				main_node.vector_map_2d.mark_geometry_dirty()
			# The 3D globe renders its own land geometry + palette; without a geometry rebuild the
			# freshly split country is never emitted, so its territory never takes the attacker colour.
			if "globe_vector_map" in main_node and main_node.globe_vector_map:
				main_node.globe_vector_map.mark_geometry_dirty()
	GameRules.invalidate_neighbors_cache()
	GameRules.invalidate_vision_cache()
	trigger_redraw()

func merge_back_split_countries(parent_code: String, faction_owner: String):
	if not GameState.countries.has(parent_code):
		return
		
	var parent_country = GameState.countries[parent_code]
	var to_delete = []
	
	for code in GameState.countries.keys():
		if code.begins_with(parent_code + "_"):
			var child = GameState.countries[code]
			if child["owner"] == faction_owner:
				for poly in child["polygons"]:
					parent_country["polygons"].append(poly)
				parent_country["population"] = float(parent_country.get("population", 0.0)) + float(child.get("population", 0.0))
				parent_country["oil_production_bbl_per_year"] = float(parent_country.get("oil_production_bbl_per_year", 0.0)) + float(child.get("oil_production_bbl_per_year", 0.0))
				parent_country["coal_production_tonnes_per_year"] = float(parent_country.get("coal_production_tonnes_per_year", 0.0)) + float(child.get("coal_production_tonnes_per_year", 0.0))
				parent_country["iron_ore_production_tonnes_per_year"] = float(parent_country.get("iron_ore_production_tonnes_per_year", 0.0)) + float(child.get("iron_ore_production_tonnes_per_year", 0.0))
				parent_country["manpower"] = float(parent_country.get("manpower", 0.0)) + float(child.get("manpower", 0.0))
				if child.get("manufacturing_value_added_usd") != null:
					parent_country["manufacturing_value_added_usd"] = float(parent_country.get("manufacturing_value_added_usd", 0.0)) + float(child["manufacturing_value_added_usd"])
				to_delete.append(code)
				
	if not to_delete.is_empty():
		# Dissolve the split cut lines: appending the child polygons leaves interior seams
		# whose vertex subdivision differs on each side (T-junctions), which the globe's
		# exact edge-key seam scan cannot match — the old border line stayed drawn after a
		# full conquest (2026-12-07 live-test report). The native boolean union merges the
		# adjacent halves into one outline and removes the seam geometry entirely.
		parent_country["polygons"] = _union_adjacent_polygons(parent_country["polygons"])
		var parent_bounds = []
		for poly in parent_country["polygons"]:
			var min_pt = poly[0]
			var max_pt = poly[0]
			for pt in poly:
				if pt.x < min_pt.x: min_pt.x = pt.x
				elif pt.x > max_pt.x: max_pt.x = pt.x
				if pt.y < min_pt.y: min_pt.y = pt.y
				elif pt.y > max_pt.y: max_pt.y = pt.y
			parent_bounds.append(Rect2(min_pt, max_pt - min_pt))
		parent_country["bounds"] = parent_bounds
		parent_country["center_2d"] = GameState.calculate_centroid(parent_country["polygons"])
		parent_country["manpower_max"] = GameState.get_manpower_max_for_population(float(parent_country.get("population", 0.0)))
		parent_country["manpower"] = minf(float(parent_country.get("manpower", 0.0)), float(parent_country["manpower_max"]))
		GameState.refresh_endowment_yields()
		GameState.update_faction_incomes()
		# Update precomputed local position for the merged parent
		var p_lat = deg_to_rad(parent_country["center_2d"].y)
		var p_lon = deg_to_rad(parent_country["center_2d"].x)
		_local_pos_cache[parent_code] = Vector3(-sin(p_lon) * cos(p_lat), sin(p_lat), -cos(p_lon) * cos(p_lat))
		
		for code in to_delete:
			# Active operations can name this child as source, path node, target or staged
			# waiting source. Follow the merged territory into the parent BEFORE the key
			# disappears, or the next rules tick reads an erased country (alpha.51).
			GameRules.remap_active_operation_country(code, parent_code)
			GameState.countries.erase(code)
			_local_pos_cache.erase(code)
			if hovered_country_id == code:
				hovered_country_id = parent_code
			selected_countries_ids.erase(code)
			if country_polygons_scaled.has(code):
				country_polygons_scaled.erase(code)
				country_polygons_bounds.erase(code)
				country_polygons_closed.erase(code)
				country_polygons_triangles.erase(code)
				_country_border_ribbons.erase(code)
			if _country_palette_ids.has(code):
				_free_palette_ids.append(_country_palette_ids[code])
				_country_palette_ids.erase(code)
				
			var main_loop = Engine.get_main_loop()
			if main_loop:
				var main_node = main_loop.current_scene
				if main_node and main_node.has_method("remove_labels_for_deleted_country"):
					main_node.remove_labels_for_deleted_country(code)
					
		_build_scaled_cache_for_country(parent_code)
		_last_drawn_renderer_targets = ["", "", "", ""]
		_last_drawn_renderer_poly_counts = [0, 0, 0, 0]
		var ml := Engine.get_main_loop()
		if ml and ml.current_scene and "vector_map_2d" in ml.current_scene and ml.current_scene.vector_map_2d:
			ml.current_scene.vector_map_2d.mark_geometry_dirty()
		# Rebuild the globe's land geometry too so merged-back territory re-renders under the parent.
		if ml and ml.current_scene and "globe_vector_map" in ml.current_scene and ml.current_scene.globe_vector_map:
			ml.current_scene.globe_vector_map.mark_geometry_dirty()
		GameRules.invalidate_neighbors_cache()
		GameRules.invalidate_vision_cache()
		trigger_redraw()
