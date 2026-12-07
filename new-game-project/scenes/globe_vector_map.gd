extends Node3D
class_name GlobeVectorMap

## Subpixel-perfect 3D vector map renderer mounted directly onto GlobeMeshInstance.
## Uses shared-vertex indexed spherical land meshes, tangent-free shader-expanded border ribbons,
## micro-segment coalescing, subnational shared-edge deduplication, and delta palette updates.

const R_LAND: float = 1.0018
const R_SUB_BORDER: float = 1.0022
const R_COUNTRY_BORDER: float = 1.0025
const R_HIGHLIGHT_BORDER: float = 1.0031

const MAX_TRI_EDGE_DEG: float = 4.8
## Canonical edge subdivision: splitting is gated purely by edge length so every triangle
## sharing an edge makes the identical split decision (same midpoints -> welded vertices).
## A path-depth cap makes subdivision depend on recursion history: neighbours that stop at
## different depths leave chord-vs-arc T-junction wedges (hairline holes across the land,
## most visible over dense coastlines like Russia). The cap only exists as a recursion
## safety net; real edges need at most ~6 halvings (180 deg / 4.8 deg), so it never binds.
const MAX_TRI_SUBDIV_DEPTH: int = 12
const MAX_SEG_DEG: float = 3.2
const MIN_BORDER_STEP_DEG_SQ: float = 0.0009 # ~0.03 deg (~3.3 km) coalescing threshold
const PALETTE_SIZE: int = 512

var _main_node: Node = null
var _map_2d: Node2D = null
var _game_rules: Node = null

var _land_mi: MeshInstance3D = null
var _sub_borders_mi: MeshInstance3D = null
var _country_borders_mi: MeshInstance3D = null
var _hover_sub_mi: MeshInstance3D = null
var _hover_border_mi: MeshInstance3D = null
var _select_border_pool: Array[MeshInstance3D] = []

var _palette_image: Image = null
var _palette_tex: ImageTexture = null
var _base_colors: PackedColorArray = PackedColorArray()
var _prev_flash_codes: Array[String] = []
var _land_mat: ShaderMaterial = null
var _country_border_mat: ShaderMaterial = null
var _sub_border_mat: ShaderMaterial = null
var _hover_sub_mat: ShaderMaterial = null
var _hover_mat: ShaderMaterial = null
var _select_mat: ShaderMaterial = null
var _border_shader: Shader = null

var _country_palette_ids: Dictionary = {}
var _country_border_meshes: Dictionary = {}
var _sub_border_meshes: Dictionary = {}

## Per-country geometry chunk cache for incremental rebuilds (RENDER_PROFILE.md source 1).
## A split / merge-back changes only two countries' polygons; caching each country's land +
## border chunks lets a rebuild recompute just the changed countries and re-assemble the
## cached rest (~1.33 s full rebuild -> ~50-80 ms). Entry: {"polys": deep copy for change
## detection, "pid": palette id the chunk was baked with, "land"/"border": local-index arrays}.
var _geo_cache: Dictionary = {}

## Streamed rebuild state (profiling pass 2026-12-07). The cached rebuild still costs
## ~100 ms because the single batched mesh must be re-assembled for all 201 countries
## (index rebasing + array appends + mesh upload). Doing that in one frame froze the
## game for ~140 ms on every conquest — including AI-vs-AI conquests, which is the
## "random FPS drop" symptom. The rebuild now streams within this per-frame budget.
const BUILD_BUDGET_US: int = 10_000
var _building: bool = false
var _build_restart: bool = false
var _build_codes: Array = []          # GameState.countries.keys() snapshot (insertion order)
var _build_idx: int = 0
var _build_pid: int = 0
var _build_palette_ids: Dictionary = {}
var _build_land_verts := PackedVector3Array()
var _build_land_normals := PackedVector3Array()
var _build_land_uvs := PackedVector2Array()
var _build_land_uv2s := PackedVector2Array()
var _build_land_indices := PackedInt32Array()
var _build_border_verts := PackedVector3Array()
var _build_border_normals := PackedVector3Array()
var _build_border_cols := PackedColorArray()
var _build_border_uvs := PackedVector2Array()
var _build_border_indices := PackedInt32Array()
var _build_land_base: int = 0
var _build_border_base: int = 0

var _geometry_dirty: bool = true
var _sub_built: bool = false
var _colors_dirty: bool = true
var _flash_only_dirty: bool = false
var _highlights_dirty: bool = true
var _last_show_sub: bool = false
var _last_hover_country: String = ""
var _last_hover_sub: String = ""
var _last_sel_count: int = -1
var _last_sel_first: String = ""

## Converts geographic (lon, lat) degrees to globe_mesh local 3D coordinates at radius.
static func lon_lat_to_sphere(lon_deg: float, lat_deg: float, radius: float = 1.0) -> Vector3:
	var lon_r := deg_to_rad(lon_deg)
	var lat_r := deg_to_rad(lat_deg)
	var cos_lat := cos(lat_r)
	return Vector3(
		-cos_lat * sin(lon_r) * radius,
		sin(lat_r) * radius,
		-cos_lat * cos(lon_r) * radius
	)

func _ready() -> void:
	_palette_image = Image.create(PALETTE_SIZE, 1, false, Image.FORMAT_RGBA8)
	_palette_tex = ImageTexture.create_from_image(_palette_image)
	_base_colors.resize(PALETTE_SIZE)

	var land_shader := Shader.new()
	land_shader.code = """shader_type spatial;
render_mode cull_back, depth_draw_opaque;

uniform sampler2D palette_tex : filter_nearest;
uniform sampler2D overlay_texture : filter_linear_mipmap_anisotropic;
uniform vec3 light_direction = vec3(0.5, 0.7, 0.5);
uniform vec3 night_color : source_color = vec3(0.015, 0.025, 0.045);
uniform vec3 city_lights_color : source_color = vec3(1.0, 0.7, 0.2);

varying vec3 v_world_normal;

float hash2(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453123);
}

float noise2(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash2(i + vec2(0.0, 0.0)), hash2(i + vec2(1.0, 0.0)), u.x),
			   mix(hash2(i + vec2(0.0, 1.0)), hash2(i + vec2(1.0, 1.0)), u.x), u.y);
}

void vertex() {
	v_world_normal = MODEL_NORMAL_MATRIX * NORMAL;
}

void fragment() {
	vec3 day_col = texture(palette_tex, UV).rgb;
	vec4 ov = texture(overlay_texture, UV2, -0.35);
	day_col = day_col * (1.0 - ov.a) + ov.rgb;

	vec3 l_dir = normalize(light_direction);
	float l_dot = dot(normalize(v_world_normal), l_dir);
	float day_fraction = smoothstep(-0.18, 0.18, l_dot);

	float view_rim = pow(1.0 - max(dot(normalize(NORMAL), normalize(VIEW)), 0.0), 3.4);
	float sunset_band = pow(clamp(1.0 - abs(l_dot) * 4.2, 0.0, 1.0), 2.0);
	vec3 rayleigh_col = mix(vec3(0.06, 0.14, 0.34), vec3(0.28, 0.58, 1.0), day_fraction);
	rayleigh_col += vec3(0.55, 0.26, 0.10) * sunset_band * 0.45;

	float lights = 0.0;
	if (day_fraction < 0.99) {
		vec2 city_uv = UV2 * 420.0;
		float n1 = noise2(city_uv);
		float n2 = noise2(city_uv * 2.4);
		if (n1 * n2 > 0.47) {
			lights = smoothstep(0.47, 0.62, n1 * n2);
		}
		lights *= (0.75 + 0.25 * sin(UV2.x * 950.0 + UV2.y * 950.0));
	}

	vec3 night_land = night_color + city_lights_color * lights * 1.35;
	vec3 final_col = mix(night_land, day_col, day_fraction);
	final_col = mix(final_col, rayleigh_col, view_rim * mix(0.28, 0.56, day_fraction));
	ALBEDO = final_col;
	EMISSION = city_lights_color * lights * 1.75 * (1.0 - day_fraction) + rayleigh_col * view_rim * 0.14;
	METALLIC = 0.03;
	ROUGHNESS = 0.72;
	SPECULAR = 0.16;
}
"""
	_land_mat = ShaderMaterial.new()
	_land_mat.shader = land_shader
	_land_mat.set_shader_parameter("palette_tex", _palette_tex)

	# Border shader stores perpendicular side vector in NORMAL (saving 16 floats/quad of TANGENT)
	# and derives sphere lighting normal analytically via normalize(VERTEX).
	_border_shader = Shader.new()
	_border_shader.code = """shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_back;

uniform vec4 line_color : source_color = vec4(0.05, 0.06, 0.09, 0.94);
uniform float px_width_factor = 0.00125;
uniform float min_world_w = 0.00045;
uniform float max_world_w = 0.0026;
uniform vec3 light_direction = vec3(0.5, 0.7, 0.5);
uniform bool apply_lighting = true;

varying float v_edge;
varying vec3 v_world_normal;

void vertex() {
	vec3 sphere_n = normalize(VERTEX);
	vec3 world_v = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float cam_dist = length(CAMERA_POSITION_WORLD - world_v);
	float half_w = clamp(px_width_factor * cam_dist, min_world_w, max_world_w);
	float s_side = UV.y * 2.0 - 1.0;
	float end_sign = COLOR.a * 2.0 - 1.0;
	vec3 dir_vec = normalize(COLOR.rgb * 2.0 - 1.0);
	VERTEX += NORMAL * (s_side * half_w) + dir_vec * (end_sign * 0.32 * half_w);
	v_edge = UV.y;
	v_world_normal = MODEL_NORMAL_MATRIX * sphere_n;
}

void fragment() {
	float edge = 1.0 - abs(v_edge * 2.0 - 1.0);
	float fw = max(fwidth(edge), 0.03);
	float aa = smoothstep(0.0, fw * 1.25, edge);
	vec3 col = line_color.rgb;
	if (apply_lighting) {
		float l_dot = dot(normalize(v_world_normal), normalize(light_direction));
		float day_fraction = smoothstep(-0.15, 0.15, l_dot);
		col = mix(vec3(0.01, 0.015, 0.025), col, day_fraction);
	}
	ALBEDO = col;
	ALPHA = line_color.a * aa;
	ROUGHNESS = 0.85;
	SPECULAR = 0.05;
}
"""

	_country_border_mat = _create_border_mat(Color(0.05, 0.06, 0.09, 0.94), 0.00125, 0.00014, 0.0028, true)
	_sub_border_mat = _create_border_mat(Color(0.11, 0.14, 0.19, 0.76), 0.00085, 0.00009, 0.0018, true)
	_hover_sub_mat = _create_border_mat(Color(1.0, 1.0, 1.0, 0.90), 0.00145, 0.00016, 0.0032, false)
	_hover_mat = _create_border_mat(Color(1.0, 1.0, 1.0, 0.96), 0.00180, 0.00020, 0.0038, false)
	_select_mat = _create_border_mat(Color(1.0, 0.85, 0.12, 0.98), 0.00220, 0.00025, 0.0046, false)

	_land_mi = MeshInstance3D.new()
	_land_mi.name = "CountryVectorFills3D"
	_land_mi.material_override = _land_mat
	_land_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_land_mi.sorting_offset = 0.0
	add_child(_land_mi)

	_sub_borders_mi = MeshInstance3D.new()
	_sub_borders_mi.name = "SubVectorBorders3D"
	_sub_borders_mi.material_override = _sub_border_mat
	_sub_borders_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_sub_borders_mi.sorting_offset = 1.0
	_sub_borders_mi.visible = false
	add_child(_sub_borders_mi)

	_country_borders_mi = MeshInstance3D.new()
	_country_borders_mi.name = "CountryVectorBorders3D"
	_country_borders_mi.material_override = _country_border_mat
	_country_borders_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_country_borders_mi.sorting_offset = 2.0
	add_child(_country_borders_mi)

	_hover_sub_mi = MeshInstance3D.new()
	_hover_sub_mi.name = "HoverSubVectorBorder3D"
	_hover_sub_mi.material_override = _hover_sub_mat
	_hover_sub_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_hover_sub_mi.sorting_offset = 3.0
	_hover_sub_mi.visible = false
	add_child(_hover_sub_mi)

	_hover_border_mi = MeshInstance3D.new()
	_hover_border_mi.name = "HoverVectorBorder3D"
	_hover_border_mi.material_override = _hover_mat
	_hover_border_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_hover_border_mi.sorting_offset = 4.0
	_hover_border_mi.visible = false
	add_child(_hover_border_mi)

func setup(main_node: Node, map_2d: Node2D, light_dir: Vector3, overlay_tex: Texture2D) -> void:
	_main_node = main_node
	_map_2d = map_2d
	_game_rules = get_node_or_null("/root/GameRules")
	_land_mat.set_shader_parameter("light_direction", light_dir)
	if overlay_tex:
		_land_mat.set_shader_parameter("overlay_texture", overlay_tex)
	_country_border_mat.set_shader_parameter("light_direction", light_dir)
	_sub_border_mat.set_shader_parameter("light_direction", light_dir)
	mark_geometry_dirty()
	rebuild_if_needed()

func _create_border_mat(col: Color, px_factor: float, min_w: float, max_w: float, lighting: bool) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = _border_shader
	mat.set_shader_parameter("line_color", col)
	mat.set_shader_parameter("px_width_factor", px_factor)
	mat.set_shader_parameter("min_world_w", min_w)
	mat.set_shader_parameter("max_world_w", max_w)
	mat.set_shader_parameter("apply_lighting", lighting)
	return mat

func mark_geometry_dirty() -> void:
	_geometry_dirty = true
	_colors_dirty = true
	_highlights_dirty = true
	# A second change while a rebuild is streaming: discard the partial assembly
	# and restart from the new country set on the next frame.
	if _building:
		_build_restart = true

func mark_colors_dirty() -> void:
	_colors_dirty = true

func mark_highlights_dirty() -> void:
	_colors_dirty = true
	_highlights_dirty = true

func rebuild_if_needed() -> void:
	if _geometry_dirty:
		if _building and _build_restart:
			_start_build()
		elif not _building:
			_start_build()
			# First-ever build (boot): drain immediately. It is a one-time startup
			# cost with no gameplay running; streaming it would pop the globe in
			# progressively behind the main menu. In-play rebuilds stream instead.
			if _geo_cache.is_empty():
				var guard := 0
				while _building and guard < 10000:
					_build_step(0)
					guard += 1
		if _building:
			_build_step(BUILD_BUDGET_US)
		# Still streaming: defer palette/highlight work until the geometry lands.
		if _geometry_dirty:
			return
	if _colors_dirty:
		_refresh_palette()
		_colors_dirty = false
		_flash_only_dirty = false
	elif _flash_only_dirty:
		_refresh_flashes_only()
		_flash_only_dirty = false
	if _highlights_dirty:
		_sync_highlights()
		_highlights_dirty = false

func _process(_delta: float) -> void:
	if not visible:
		return

	if _map_2d:
		var cur_sub: bool = bool(_map_2d.get("show_subdivisions"))
		if cur_sub != _last_show_sub:
			_last_show_sub = cur_sub
			if cur_sub:
				_ensure_subnational_built()
			_sub_borders_mi.visible = cur_sub
			_highlights_dirty = true

		var hc: String = str(_map_2d.get("hovered_country_id"))
		var hs: String = str(_map_2d.get("hovered_subnational_id"))
		var sel_arr: Array = _map_2d.get("selected_countries_ids")
		var sel_count := sel_arr.size()
		var sel_first: String = str(sel_arr[0]) if sel_count > 0 else ""
		if hc != _last_hover_country or hs != _last_hover_sub or sel_count != _last_sel_count or sel_first != _last_sel_first:
			_last_hover_country = hc
			_last_hover_sub = hs
			_last_sel_count = sel_count
			_last_sel_first = sel_first
			_colors_dirty = true
			_highlights_dirty = true

		var flashes_dict: Dictionary = _map_2d.get("active_flashes")
		if not flashes_dict.is_empty() or not _prev_flash_codes.is_empty():
			_flash_only_dirty = true

	if _geometry_dirty or _colors_dirty or _flash_only_dirty or _highlights_dirty:
		rebuild_if_needed()

## Synchronous full rebuild (tools, and the first boot build). In-play rebuilds go
## through the streamed path in rebuild_if_needed(); this drains that same state
## machine immediately so callers still see a finished mesh when it returns.
func _build_all_country_geometry() -> void:
	_start_build()
	var guard := 0
	while _building and guard < 10000:
		_build_step(0)
		guard += 1

func _start_build() -> void:
	_building = true
	_build_restart = false
	_build_codes = GameState.countries.keys()
	_build_idx = 0
	_build_pid = 0
	_build_palette_ids = {}
	_build_land_verts = PackedVector3Array()
	_build_land_normals = PackedVector3Array()
	_build_land_uvs = PackedVector2Array()
	_build_land_uv2s = PackedVector2Array()
	_build_land_indices = PackedInt32Array()
	_build_border_verts = PackedVector3Array()
	_build_border_normals = PackedVector3Array()
	_build_border_cols = PackedColorArray()
	_build_border_uvs = PackedVector2Array()
	_build_border_indices = PackedInt32Array()
	_build_land_base = 0
	_build_border_base = 0
	_geometry_dirty = true

## Processes whole countries until the frame budget is exhausted. Chunk builds for
## changed countries are inside the budget too (they are the expensive ones on a
## split), so one country may overshoot slightly — never more than one chunk.
func _build_step(budget_us: int) -> void:
	var t0 := Time.get_ticks_usec()
	while _build_idx < _build_codes.size():
		var code: String = _build_codes[_build_idx]
		if not GameState.countries.has(code):
			# Country vanished mid-stream (merge-back): restart with the new set.
			_start_build()
			return
		_build_country(code)
		_build_idx += 1
		if Time.get_ticks_usec() - t0 >= budget_us:
			break
	if _build_idx >= _build_codes.size():
		_finish_build()

func _build_country(code: String) -> void:
	var c_data: Dictionary = GameState.countries[code]
	var pid: int = mini(_build_pid, PALETTE_SIZE - 1)
	_build_pid += 1
	_build_palette_ids[code] = pid
	var pal_u := (float(pid) + 0.5) / float(PALETTE_SIZE)

	# Reuse the cached chunk when the palette id (baked into the UVs) and the polygon
	# content are unchanged; otherwise recompute just this country's chunk.
	var entry: Dictionary = _geo_cache.get(code, {})
	var reusable := not entry.is_empty() \
		and int(entry.get("pid", -1)) == pid \
		and _polys_match(entry.get("polys", []), c_data.get("polygons", []))
	if not reusable:
		entry = _build_country_chunk(c_data, code, pal_u)
		entry["pid"] = pid
		_geo_cache[code] = entry

	var land: Dictionary = entry["land"]
	_build_land_verts.append_array(land["verts"])
	_build_land_normals.append_array(land["normals"])
	_build_land_uvs.append_array(land["uvs"])
	_build_land_uv2s.append_array(land["uv2s"])
	for idx in land["indices"]:
		_build_land_indices.append(idx + _build_land_base)
	_build_land_base += (land["verts"] as PackedVector3Array).size()

	var border: Dictionary = entry["border"]
	_build_border_verts.append_array(border["verts"])
	_build_border_normals.append_array(border["normals"])
	_build_border_cols.append_array(border["cols"])
	_build_border_uvs.append_array(border["uvs"])
	for idx in border["indices"]:
		_build_border_indices.append(idx + _build_border_base)
	_build_border_base += (border["verts"] as PackedVector3Array).size()

func _finish_build() -> void:
	# Drop cache entries for countries that no longer exist (merge-back / new-game restore).
	for code in _geo_cache.keys():
		if not GameState.countries.has(code):
			_geo_cache.erase(code)

	var land_mesh := ArrayMesh.new()
	if not _build_land_indices.is_empty():
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = _build_land_verts
		arrays[Mesh.ARRAY_NORMAL] = _build_land_normals
		arrays[Mesh.ARRAY_TEX_UV] = _build_land_uvs
		arrays[Mesh.ARRAY_TEX_UV2] = _build_land_uv2s
		arrays[Mesh.ARRAY_INDEX] = _build_land_indices
		land_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	_land_mi.mesh = land_mesh

	_country_borders_mi.mesh = _pack_border_mesh(
		_build_border_verts, _build_border_normals, _build_border_cols, _build_border_uvs, _build_border_indices)

	_country_palette_ids = _build_palette_ids
	_country_border_meshes.clear()
	_sub_border_meshes.clear()
	_sub_built = false
	_sub_borders_mi.mesh = null
	_sub_borders_mi.visible = false
	if _map_2d and bool(_map_2d.get("show_subdivisions")):
		_ensure_subnational_built()
		_sub_borders_mi.visible = true

	_building = false
	_build_restart = false
	_geometry_dirty = false
	_colors_dirty = true
	_highlights_dirty = true

## Computes one country's land + border geometry chunks (local indices) — the unit cached in
## _geo_cache. Same math as the old monolithic per-country loop, so a fresh chunk is
## byte-identical to what the inline build produced.
func _build_country_chunk(c_data: Dictionary, code: String, pal_u: float) -> Dictionary:
	var vmap: Dictionary = {} # Vector2i -> vertex index for shared-vertex indexing per country
	# Interior border seams: edges shared by 2+ polygons of this country (e.g. a country merged
	# back from a partial-conquest split keeps its two halves as adjacent polygons). They are
	# interior to the country, so drawing them would leave the old "split" line visible inside the
	# unified country. Single-polygon countries have no interior seams, so the scan is skipped.
	var interior_edges := {}
	var polys: Array = c_data.get("polygons", [])
	if polys.size() > 1:
		interior_edges = _collect_interior_border_edges(polys, code)

	var land_verts := PackedVector3Array()
	var land_normals := PackedVector3Array()
	var land_uvs := PackedVector2Array()
	var land_uv2s := PackedVector2Array()
	var land_indices := PackedInt32Array()

	var b_verts := PackedVector3Array()
	var b_normals := PackedVector3Array()
	var b_cols := PackedColorArray()
	var b_uvs := PackedVector2Array()
	var b_indices := PackedInt32Array()

	for raw_poly: PackedVector2Array in polys:
		if raw_poly.size() < 3:
			continue
		for poly: PackedVector2Array in _split_at_meridian(raw_poly, code):
			if poly.size() < 3:
				continue
			var tris := Geometry2D.triangulate_polygon(poly)
			if tris.is_empty():
				var offset_polys := Geometry2D.offset_polygon(poly, 0.02)
				for op: PackedVector2Array in offset_polys:
					var o_tris := Geometry2D.triangulate_polygon(op)
					if not o_tris.is_empty():
						_append_spherical_triangles(op, o_tris, pal_u, vmap, land_verts, land_normals, land_uvs, land_uv2s, land_indices)
			else:
				_append_spherical_triangles(poly, tris, pal_u, vmap, land_verts, land_normals, land_uvs, land_uv2s, land_indices)

			_append_spherical_border_loop(poly, R_COUNTRY_BORDER, pal_u, null, b_verts, b_normals, b_cols, b_uvs, b_indices, interior_edges)

	# Deep copy of the source polygons for exact change detection on future rebuilds.
	var polys_copy: Array = []
	for p: PackedVector2Array in polys:
		polys_copy.append(p.duplicate())

	return {
		"polys": polys_copy,
		"land": {"verts": land_verts, "normals": land_normals, "uvs": land_uvs, "uv2s": land_uv2s, "indices": land_indices},
		"border": {"verts": b_verts, "normals": b_normals, "cols": b_cols, "uvs": b_uvs, "indices": b_indices},
	}

## Exact content comparison of stored vs. current polygons (packed arrays compare by value).
func _polys_match(stored: Array, current: Array) -> bool:
	if stored.size() != current.size():
		return false
	for i in range(stored.size()):
		if stored[i] != current[i]:
			return false
	return true

func _ensure_subnational_built() -> void:
	if _sub_built:
		return
	_sub_built = true

	var s_verts := PackedVector3Array()
	var s_normals := PackedVector3Array()
	var s_cols := PackedColorArray()
	var s_uvs := PackedVector2Array()
	var s_indices := PackedInt32Array()
	var edge_seen: Dictionary = {} # Symmetrical deduplication of shared subnational seam edges

	for code: String in GameState.subnational_regions.keys():
		var r_data: Dictionary = GameState.subnational_regions[code]
		for raw_poly: PackedVector2Array in r_data.get("polygons", []):
			if raw_poly.size() < 3:
				continue
			for poly: PackedVector2Array in _split_at_meridian(raw_poly, code):
				if poly.size() >= 3:
					_append_spherical_border_loop(poly, R_SUB_BORDER, 0.5, edge_seen, s_verts, s_normals, s_cols, s_uvs, s_indices)

	_sub_borders_mi.mesh = _pack_border_mesh(s_verts, s_normals, s_cols, s_uvs, s_indices)

## Builds a border ArrayMesh. The globe path passes already-expanded (non-indexed)
## vertices and no indices; the subnational path still passes its own index list.
func _pack_border_mesh(verts: PackedVector3Array, normals: PackedVector3Array, cols: PackedColorArray, uvs: PackedVector2Array, indices: PackedInt32Array = PackedInt32Array()) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	var has_geometry := not verts.is_empty()
	if has_geometry:
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = verts
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_COLOR] = cols
		arrays[Mesh.ARRAY_TEX_UV] = uvs
		if not indices.is_empty():
			arrays[Mesh.ARRAY_INDEX] = indices
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

func _get_or_emit_land_vertex(pt: Vector2, uv_pt: Vector2, vmap: Dictionary, out_verts: PackedVector3Array, out_normals: PackedVector3Array, out_uvs: PackedVector2Array, out_uv2s: PackedVector2Array) -> int:
	var key := Vector2i(roundi(pt.x * 10000.0), roundi(pt.y * 10000.0))
	if vmap.has(key):
		return vmap[key]
	var lon_r := pt.x * 0.017453292519943295
	var lat_r := pt.y * 0.017453292519943295
	var cos_lat := cos(lat_r)
	var n := Vector3(-cos_lat * sin(lon_r), sin(lat_r), -cos_lat * cos(lon_r))
	var idx := out_verts.size()
	out_verts.append(n * R_LAND)
	out_normals.append(n)
	out_uvs.append(uv_pt)
	out_uv2s.append(Vector2((pt.x + 180.0) * 0.002777777777777778, (90.0 - pt.y) * 0.005555555555555556))
	vmap[key] = idx
	return idx

func _append_spherical_triangles(poly: PackedVector2Array, tris: PackedInt32Array, pal_u: float, vmap: Dictionary, out_verts: PackedVector3Array, out_normals: PackedVector3Array, out_uvs: PackedVector2Array, out_uv2s: PackedVector2Array, out_indices: PackedInt32Array) -> void:
	var uv_pt := Vector2(pal_u, 0.5)
	for i in range(0, tris.size(), 3):
		var a := poly[tris[i]]
		var b := poly[tris[i + 1]]
		var c := poly[tris[i + 2]]
		_emit_subdivided_tri(a, b, c, 0, uv_pt, vmap, out_verts, out_normals, out_uvs, out_uv2s, out_indices)

static func _edge_needs_split(p0: Vector2, p1: Vector2) -> bool:
	return maxf(absf(p1.x - p0.x), absf(p1.y - p0.y)) > MAX_TRI_EDGE_DEG

func _emit_subdivided_tri(a: Vector2, b: Vector2, c: Vector2, depth: int, uv_pt: Vector2, vmap: Dictionary, out_verts: PackedVector3Array, out_normals: PackedVector3Array, out_uvs: PackedVector2Array, out_uv2s: PackedVector2Array, out_indices: PackedInt32Array) -> void:
	if depth < MAX_TRI_SUBDIV_DEPTH:
		var s_ab := maxf(absf(b.x - a.x), absf(b.y - a.y)) > MAX_TRI_EDGE_DEG
		var s_bc := maxf(absf(c.x - b.x), absf(c.y - b.y)) > MAX_TRI_EDGE_DEG
		var s_ca := maxf(absf(a.x - c.x), absf(a.y - c.y)) > MAX_TRI_EDGE_DEG
		var count := int(s_ab) + int(s_bc) + int(s_ca)
		if count == 3:
			var mab := (a + b) * 0.5
			var mbc := (b + c) * 0.5
			var mca := (c + a) * 0.5
			_emit_subdivided_tri(a, mab, mca, depth + 1, uv_pt, vmap, out_verts, out_normals, out_uvs, out_uv2s, out_indices)
			_emit_subdivided_tri(mab, b, mbc, depth + 1, uv_pt, vmap, out_verts, out_normals, out_uvs, out_uv2s, out_indices)
			_emit_subdivided_tri(mca, mbc, c, depth + 1, uv_pt, vmap, out_verts, out_normals, out_uvs, out_uv2s, out_indices)
			_emit_subdivided_tri(mab, mbc, mca, depth + 1, uv_pt, vmap, out_verts, out_normals, out_uvs, out_uv2s, out_indices)
			return
		elif count == 2:
			var p0 := a; var p1 := b; var p2 := c
			if not s_ca:
				p0 = b; p1 = c; p2 = a
			elif not s_ab:
				p0 = c; p1 = a; p2 = b
			var m01 := (p0 + p1) * 0.5
			var m20 := (p2 + p0) * 0.5
			_emit_subdivided_tri(p0, m01, m20, depth + 1, uv_pt, vmap, out_verts, out_normals, out_uvs, out_uv2s, out_indices)
			if m01.distance_squared_to(p2) <= m20.distance_squared_to(p1):
				_emit_subdivided_tri(m01, p1, p2, depth + 1, uv_pt, vmap, out_verts, out_normals, out_uvs, out_uv2s, out_indices)
				_emit_subdivided_tri(m01, p2, m20, depth + 1, uv_pt, vmap, out_verts, out_normals, out_uvs, out_uv2s, out_indices)
			else:
				_emit_subdivided_tri(m01, p1, m20, depth + 1, uv_pt, vmap, out_verts, out_normals, out_uvs, out_uv2s, out_indices)
				_emit_subdivided_tri(m20, p1, p2, depth + 1, uv_pt, vmap, out_verts, out_normals, out_uvs, out_uv2s, out_indices)
			return
		elif count == 1:
			var p0 := a; var p1 := b; var p2 := c
			if s_bc:
				p0 = b; p1 = c; p2 = a
			elif s_ca:
				p0 = c; p1 = a; p2 = b
			var m01 := (p0 + p1) * 0.5
			_emit_subdivided_tri(p0, m01, p2, depth + 1, uv_pt, vmap, out_verts, out_normals, out_uvs, out_uv2s, out_indices)
			_emit_subdivided_tri(m01, p1, p2, depth + 1, uv_pt, vmap, out_verts, out_normals, out_uvs, out_uv2s, out_indices)
			return

	var ia := _get_or_emit_land_vertex(a, uv_pt, vmap, out_verts, out_normals, out_uvs, out_uv2s)
	var ib := _get_or_emit_land_vertex(b, uv_pt, vmap, out_verts, out_normals, out_uvs, out_uv2s)
	var ic := _get_or_emit_land_vertex(c, uv_pt, vmap, out_verts, out_normals, out_uvs, out_uv2s)
	if ia == ib or ib == ic or ic == ia:
		return

	var va := out_verts[ia]
	var vb := out_verts[ib]
	var vc := out_verts[ic]
	var face_n := (vb - va).cross(vc - va)
	if face_n.dot(va + vb + vc) > 0.0:
		out_indices.append(ia)
		out_indices.append(ic)
		out_indices.append(ib)
	else:
		out_indices.append(ia)
		out_indices.append(ib)
		out_indices.append(ic)

func _append_spherical_border_loop(poly: PackedVector2Array, radius: float, pal_u: float, edge_seen, out_verts: PackedVector3Array, out_normals: PackedVector3Array, out_cols: PackedColorArray, out_uvs: PackedVector2Array, out_indices: PackedInt32Array, interior_edges: Dictionary = {}) -> void:
	var n_pts := poly.size()
	if n_pts < 3:
		return

	# Coalesce sub-3km micro-segments so dense shorelines emit ~2x fewer border quads
	var simp := _coalesce_border_points(poly)

	var s_count := simp.size()
	for i in range(s_count):
		var a := simp[i]
		var b := simp[(i + 1) % s_count]
		var dlon := absf(b.x - a.x)
		var dlat := absf(b.y - a.y)
		if dlon > 180.0 or (dlon < 0.0001 and dlat < 0.0001):
			continue

		var ekey := _border_edge_key(a, b)
		# Skip interior seams: an edge shared by 2+ polygons of this country is not a border.
		if interior_edges.has(ekey):
			continue
		if edge_seen != null:
			if edge_seen.has(ekey):
				continue
			edge_seen[ekey] = true

		var seg_span := maxf(dlon, dlat)
		if seg_span <= MAX_SEG_DEG:
			_emit_spherical_segment_quad(a, b, radius, pal_u, out_verts, out_normals, out_cols, out_uvs, out_indices)
		else:
			var steps := int(ceilf(seg_span / MAX_SEG_DEG))
			var inv_steps := 1.0 / float(steps)
			var prev := a
			for s in range(1, steps + 1):
				var nxt := b if s == steps else a.lerp(b, float(s) * inv_steps)
				_emit_spherical_segment_quad(prev, nxt, radius, pal_u, out_verts, out_normals, out_cols, out_uvs, out_indices)
				prev = nxt

func _coalesce_border_points(poly: PackedVector2Array) -> PackedVector2Array:
	# Drop sub-3km micro-vertices so dense shorelines emit fewer border quads.
	var simp := PackedVector2Array()
	simp.append(poly[0])
	var last_kept := poly[0]
	for i in range(1, poly.size()):
		var pt := poly[i]
		if pt.distance_squared_to(last_kept) >= MIN_BORDER_STEP_DEG_SQ:
			simp.append(pt)
			last_kept = pt
	if simp.size() < 3:
		simp = poly
	return simp

static func _border_edge_key(a: Vector2, b: Vector2) -> Vector2i:
	# Symmetric, position-quantised key so an edge matches regardless of traversal direction.
	var ka := ((roundi(a.x * 5000.0) + 2000000) << 24) | (roundi(a.y * 5000.0) + 1000000)
	var kb := ((roundi(b.x * 5000.0) + 2000000) << 24) | (roundi(b.y * 5000.0) + 1000000)
	return Vector2i(mini(ka, kb), maxi(ka, kb))

func _collect_interior_border_edges(polys: Array, code: String) -> Dictionary:
	# Count how many of this country's polygons use each border edge. Edges used 2+ times are
	# interior seams (a merged-back split keeps both halves), not real borders, and are skipped.
	var counts := {}
	for raw_poly: PackedVector2Array in polys:
		if raw_poly.size() < 3:
			continue
		for poly: PackedVector2Array in _split_at_meridian(raw_poly, code):
			if poly.size() < 3:
				continue
			var simp := _coalesce_border_points(poly)
			var s_count := simp.size()
			for i in range(s_count):
				var a := simp[i]
				var b := simp[(i + 1) % s_count]
				var dlon := absf(b.x - a.x)
				var dlat := absf(b.y - a.y)
				if dlon > 180.0 or (dlon < 0.0001 and dlat < 0.0001):
					continue
				var ekey := _border_edge_key(a, b)
				counts[ekey] = int(counts.get(ekey, 0)) + 1
	var interior := {}
	for ekey in counts:
		if int(counts[ekey]) >= 2:
			interior[ekey] = true
	return interior

func _emit_spherical_segment_quad(a: Vector2, b: Vector2, radius: float, pal_u: float, out_verts: PackedVector3Array, out_normals: PackedVector3Array, out_cols: PackedColorArray, out_uvs: PackedVector2Array, out_indices: PackedInt32Array) -> void:
	const D2R: float = 0.017453292519943295
	var alon := a.x * D2R
	var alat := a.y * D2R
	var cal := cos(alat)
	var na := Vector3(-cal * sin(alon), sin(alat), -cal * cos(alon))

	var blon := b.x * D2R
	var blat := b.y * D2R
	var cbl := cos(blat)
	var nb := Vector3(-cbl * sin(blon), sin(blat), -cbl * cos(blon))

	var va := na * radius
	var vb := nb * radius
	var chord := vb - va
	var chord_len_sq := chord.length_squared()
	if chord_len_sq < 1e-10:
		return

	var dir_t := chord / sqrt(chord_len_sq)
	var mid_n := (na + nb).normalized()
	var side_s := dir_t.cross(mid_n)
	var side_len_sq := side_s.length_squared()
	if side_len_sq < 1e-8:
		return
	side_s = side_s / sqrt(side_len_sq)

	var r := dir_t.x * 0.5 + 0.5
	var g := dir_t.y * 0.5 + 0.5
	var b_col := dir_t.z * 0.5 + 0.5
	var col_start := Color(r, g, b_col, 0.0)
	var col_end := Color(r, g, b_col, 1.0)

	var base := out_verts.size()
	out_verts.append(va)
	out_verts.append(va)
	out_verts.append(vb)
	out_verts.append(vb)

	# Pack side_s in NORMAL so vertex() expands without requiring ARRAY_TANGENT
	out_normals.append(side_s)
	out_normals.append(side_s)
	out_normals.append(side_s)
	out_normals.append(side_s)

	out_cols.append(col_start)
	out_cols.append(col_start)
	out_cols.append(col_end)
	out_cols.append(col_end)

	out_uvs.append(Vector2(pal_u, 0.0))
	out_uvs.append(Vector2(pal_u, 1.0))
	out_uvs.append(Vector2(pal_u, 1.0))
	out_uvs.append(Vector2(pal_u, 0.0))

	if side_s.cross(dir_t).dot(mid_n) > 0.0:
		out_indices.append(base)
		out_indices.append(base + 3)
		out_indices.append(base + 2)
		out_indices.append(base)
		out_indices.append(base + 2)
		out_indices.append(base + 1)
	else:
		out_indices.append(base)
		out_indices.append(base + 1)
		out_indices.append(base + 2)
		out_indices.append(base)
		out_indices.append(base + 2)
		out_indices.append(base + 3)

func _refresh_palette() -> void:
	if not _palette_image or not _palette_tex:
		return
	var use_fow := false
	var visible_dict := {}
	if GameState.current_phase == "playing" or GameState.current_phase == "waiting_for_first_move":
		if not _game_rules:
			_game_rules = get_node_or_null("/root/GameRules")
		if _game_rules and _game_rules.has_method("get_visible_countries"):
			visible_dict = _game_rules.get_visible_countries(MultiplayerManager.local_faction)
			use_fow = true

	var hovered_c: String = str(_map_2d.get("hovered_country_id")) if _map_2d else ""
	var selected_arr: Array = _map_2d.get("selected_countries_ids") if _map_2d else []
	var flashes: Dictionary = _map_2d.get("active_flashes") if _map_2d else {}
	var fog_tint := Color(0.05, 0.07, 0.12)

	_prev_flash_codes.clear()
	for code: String in _country_palette_ids.keys():
		if not GameState.countries.has(code):
			continue
		var pid: int = _country_palette_ids[code]
		var c_data: Dictionary = GameState.countries[code]
		var faction_id: String = c_data["owner"]
		var faction: Dictionary = GameState.FACTIONS.get(faction_id, GameState.FACTIONS["neutral"])
		var base_col: Color = faction["color"]

		if use_fow and not visible_dict.has(code):
			base_col = base_col.lerp(fog_tint, 0.62)
		if selected_arr.has(code):
			base_col = base_col.lightened(0.28)
		elif code == hovered_c:
			base_col = base_col.lightened(0.14)

		_base_colors[pid] = base_col
		var col := base_col
		if flashes.has(code):
			var fl: Dictionary = flashes[code]
			var a: float = clampf(fl["timer"] / maxf(0.01, fl["max_duration"]), 0.0, 1.0)
			col = base_col.lerp(fl["color"], a * 0.6)
			_prev_flash_codes.append(code)

		_palette_image.set_pixel(pid, 0, col)

	_palette_tex.update(_palette_image)

func _refresh_flashes_only() -> void:
	if not _palette_image or not _palette_tex or not _map_2d:
		return
	var flashes: Dictionary = _map_2d.get("active_flashes")
	for code in _prev_flash_codes:
		if not flashes.has(code) and _country_palette_ids.has(code):
			var pid: int = _country_palette_ids[code]
			_palette_image.set_pixel(pid, 0, _base_colors[pid])

	_prev_flash_codes.clear()
	for code in flashes.keys():
		if _country_palette_ids.has(code):
			var pid: int = _country_palette_ids[code]
			var fl: Dictionary = flashes[code]
			var a: float = clampf(fl["timer"] / maxf(0.01, fl["max_duration"]), 0.0, 1.0)
			_palette_image.set_pixel(pid, 0, _base_colors[pid].lerp(fl["color"], a * 0.6))
			_prev_flash_codes.append(code)

	_palette_tex.update(_palette_image)

func _sync_highlights() -> void:
	var show_sub: bool = _map_2d != null and bool(_map_2d.get("show_subdivisions"))
	var hs: String = str(_map_2d.get("hovered_subnational_id")) if _map_2d else ""
	if show_sub and hs != "" and GameState.subnational_regions.has(hs):
		_hover_sub_mi.mesh = _get_or_build_sub_outline(hs)
		_hover_sub_mi.visible = _hover_sub_mi.mesh != null
	else:
		_hover_sub_mi.visible = false

	var hc: String = str(_map_2d.get("hovered_country_id")) if _map_2d else ""
	var selected_arr: Array = _map_2d.get("selected_countries_ids") if _map_2d else []
	if hc != "" and GameState.countries.has(hc) and not selected_arr.has(hc):
		_hover_border_mi.mesh = _get_or_build_country_outline(hc)
		_hover_border_mi.visible = _hover_border_mi.mesh != null
	else:
		_hover_border_mi.visible = false

	var sel_idx: int = 0
	for sc: String in selected_arr:
		if sc != "" and GameState.countries.has(sc):
			var mi := _get_select_mi(sel_idx)
			mi.mesh = _get_or_build_country_outline(sc)
			mi.visible = mi.mesh != null
			sel_idx += 1
	for i in range(sel_idx, _select_border_pool.size()):
		_select_border_pool[i].visible = false

func _get_select_mi(idx: int) -> MeshInstance3D:
	while _select_border_pool.size() <= idx:
		var mi := MeshInstance3D.new()
		mi.name = "SelectVectorBorder3D_%d" % _select_border_pool.size()
		mi.material_override = _select_mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.sorting_offset = 5.0
		mi.visible = false
		add_child(mi)
		_select_border_pool.append(mi)
	return _select_border_pool[idx]

func _get_or_build_country_outline(code: String) -> ArrayMesh:
	if _country_border_meshes.has(code):
		return _country_border_meshes[code]
	var c_data: Dictionary = GameState.countries.get(code, {})
	var mesh := _build_single_outline_mesh(c_data.get("polygons", []), code, R_HIGHLIGHT_BORDER)
	_country_border_meshes[code] = mesh
	return mesh

func _get_or_build_sub_outline(code: String) -> ArrayMesh:
	if _sub_border_meshes.has(code):
		return _sub_border_meshes[code]
	var r_data: Dictionary = GameState.subnational_regions.get(code, {})
	var mesh := _build_single_outline_mesh(r_data.get("polygons", []), code, R_HIGHLIGHT_BORDER)
	_sub_border_meshes[code] = mesh
	return mesh

func _build_single_outline_mesh(polys: Array, code: String, radius: float) -> ArrayMesh:
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var cols := PackedColorArray()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()
	# Skip interior seams so a merged-back country's highlight doesn't trace the old split line.
	var interior := {}
	if polys.size() > 1:
		interior = _collect_interior_border_edges(polys, code)
	for raw_poly: PackedVector2Array in polys:
		if raw_poly.size() < 3:
			continue
		for poly: PackedVector2Array in _split_at_meridian(raw_poly, code):
			if poly.size() >= 3:
				_append_spherical_border_loop(poly, radius, 0.5, null, verts, normals, cols, uvs, indices, interior)
	return _pack_border_mesh(verts, normals, cols, uvs, indices)

func _split_at_meridian(poly: PackedVector2Array, code: String) -> Array:
	var has_wrap := false
	for i in range(poly.size()):
		if absf(poly[(i + 1) % poly.size()].x - poly[i].x) > 180.0:
			has_wrap = true
			break
	if not has_wrap:
		return [poly]
	if code.begins_with("ATA"):
		var max_diff := 0.0
		for i in range(poly.size() - 1):
			max_diff = maxf(max_diff, absf(poly[i + 1].x - poly[i].x))
		if max_diff < 180.0:
			var fixed := PackedVector2Array()
			for pt in poly:
				fixed.append(pt)
			fixed.append(Vector2(180.0, -90.0))
			fixed.append(Vector2(-180.0, -90.0))
			return [fixed]
	var unrolled := PackedVector2Array()
	unrolled.append(poly[0])
	var offset := 0.0
	for i in range(1, poly.size()):
		var diff := poly[i].x - poly[i - 1].x
		if diff > 180.0:
			offset -= 360.0
		elif diff < -180.0:
			offset += 360.0
		unrolled.append(Vector2(poly[i].x + offset, poly[i].y))
	var min_x := 9999.0
	var max_x := -9999.0
	for pt in unrolled:
		if pt.x < min_x: min_x = pt.x
		if pt.x > max_x: max_x = pt.x
	var grid_shift := roundf((180.0 - (min_x + max_x) * 0.5) / 360.0) * 360.0
	var shifted := PackedVector2Array()
	for pt in unrolled:
		shifted.append(Vector2(pt.x + grid_shift, pt.y))
	var box1 := PackedVector2Array([Vector2(0.001, -100), Vector2(180, -100), Vector2(180, 100), Vector2(0.001, 100)])
	var box2 := PackedVector2Array([Vector2(180, -100), Vector2(359.999, -100), Vector2(359.999, 100), Vector2(180, 100)])
	var results: Array = []
	for p: PackedVector2Array in Geometry2D.intersect_polygons(shifted, box1):
		if p.size() >= 3:
			results.append(_normalize_lon(p, grid_shift))
	for p: PackedVector2Array in Geometry2D.intersect_polygons(shifted, box2):
		if p.size() >= 3:
			results.append(_normalize_lon(p, grid_shift))
	return results

func _normalize_lon(poly: PackedVector2Array, grid_shift: float) -> PackedVector2Array:
	var mapped := PackedVector2Array()
	var sum_x := 0.0
	for pt in poly:
		var mx := pt.x - grid_shift
		mapped.append(Vector2(mx, pt.y))
		sum_x += mx
	var avg_x := sum_x / maxf(1.0, float(mapped.size()))
	var shift := 0.0
	if avg_x < -180.0:
		shift = 360.0
	elif avg_x > 180.0:
		shift = -360.0
	if shift == 0.0:
		return mapped
	var out := PackedVector2Array()
	for pt in mapped:
		out.append(Vector2(pt.x + shift, pt.y))
	return out
