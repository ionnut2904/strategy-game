extends Node2D
class_name VectorMap2D

## Subpixel-perfect native vector 2D map renderer and Camera2D controller for 2D Plan Mode.
## Uses Web Mercator projection so countries and consolidated subnational regions keep their
## true local proportions and render with batched GPU ArrayMeshes and shader-expanded
## screen-space-constant borders at any zoom level.

signal exit_to_3d_requested(center_lon_lat: Vector2)

const WORLD_SCALE: float = 100.0 # 1° longitude = 100 world units (36,000 units full width)
const WORLD_WIDTH: float = 360.0 * WORLD_SCALE
const HALF_WORLD_WIDTH: float = 180.0 * WORLD_SCALE
const MERCATOR_MAX_LAT: float = 85.05112878
const WRAP_BAND_LON: float = 105.0 # Countries beyond +-105° also get edge-wrap copies

const MIN_ZOOM: float = 0.055
const MAX_ZOOM: float = 40.0
const ZOOM_FACTOR: float = 1.18
const PAN_KEY_SPEED: float = 750.0 # Screen pixels per second
const PALETTE_SIZE: int = 512
## Source-geometry points processed per frame when streaming the subnational border build
## (RENDER_PROFILE.md source 2). The fixed region chunk below is superseded: the point budget
## bounds each frame and a region's remaining rings continue next frame. The same budget is used
## as the pixel path's, so one number describes the per-frame invariant for both builders.
const SUBNATIONAL_FRAME_POINT_BUDGET: int = 22000
## Legacy regions-per-frame chunk, superseded by SUBNATIONAL_FRAME_POINT_BUDGET. Retained because
## tools/render_profile read and report it; the actual per-frame limiter is the point budget.
const SUBNATIONAL_BUILD_CHUNK: int = 24
## Viewport chunk-culling of the batched border meshes (2026-12-08 FPS work). Ribbon segments
## are self-contained 4-vert quads, so each segment is clipped at chunk boundaries and assigned
## to exactly one chunk; each chunk is a MeshInstance2D toggled visible against the visible
## world rect. The sub mesh carries 7.5x the country-border vertices, hence the finer cell.
const SUBNATIONAL_BORDER_CHUNK_SIZE: float = 2000.0
const COUNTRY_BORDER_CHUNK_SIZE: float = 4000.0
## Fallback point cap for 2D country geometry that is not in the offline full-detail cache
## (dynamic split/merge children, or a stale/missing cache). The 201 base countries use
## assets/world_country_2d.bin, so their fill, picking and hover/selection rings are full
## detail; this cap only protects the frame budget on dynamically generated geometry.
const COUNTRY_2D_TOTAL_POINT_CAP: int = 3600
## The offline fill cache makes the country fill/pick/hover rings full detail. The always-on
## dark base border is drawn under the full-detail admin-1 border at a narrower width (0.70 vs
## the state border's 0.78 screen-relative half-width), so it cannot form a dark fringe around
## the state line. Its per-country budget is 60k: RUS/USA/GBR/UKR are full; CAN (67.8k) is
## 60k. The visible country border (hover/selection) is full detail.
const COUNTRY_BORDER_LIVE_TOTAL_CAP: int = 60000
## Per-frame budget for the streamed 2D country build; at least one country is always
## processed. With the full-detail fill cache and the 20k base-border budget, every measured
## step (stream max ~70 ms, assembly max ~67 ms) stays below the 120 ms gate.
const COUNTRY_STREAM_FRAME_BUDGET_US: int = 8000
## Extra world-space margin on the cull rect for the screen-constant ribbon half-width and the
## shader end cap at MIN_ZOOM (2.4 / 0.055 ~= 44 world units), plus slack for the rect edges.
const BORDER_CHUNK_CULL_PAD: float = 128.0
## Below this zoom the subnational border mesh is hidden entirely (LOD-lite): its lines are
## screen-constant ~1.5 px and collapse into sub-pixel noise at world view, where the mesh is
## pure vertex load. Design threshold pending lead sign-off; one constant to tune.
const SUBNATIONAL_MIN_VISIBLE_ZOOM: float = 0.5
## The screen-space text overlay only redraws after the camera moved this many screen pixels
## or the zoom changed by this fraction. Sub-pixel redraws only burn CPU (measured 3-6 ms).
const OVERLAY_REDRAW_MIN_PX: float = 3.0
const OVERLAY_REDRAW_ZOOM_REL: float = 0.002

var is_active: bool = false
var _transitioning_out: bool = false
var _entry_handoff_zoom: float = MIN_ZOOM + 0.008
var camera_2d: Camera2D = null

var _ocean_layer: CanvasLayer = null
var _ocean_rect: ColorRect = null
var _world_ocean_rect: ColorRect = null
var _mesh_root: Node2D = null
var _fill_mesh_instance: MeshInstance2D = null
var _country_borders_mesh_instance: MeshInstance2D = null
var _sub_borders_mesh_instance: MeshInstance2D = null
var _static_borders_node: Node2D = null
var _highlights_root: Node2D = null
var _highlight_node: Node2D = null
var _hover_border_mi: MeshInstance2D = null
var _hover_sub_border_mi: MeshInstance2D = null
var _select_border_pool: Array[MeshInstance2D] = []
var _combat_root: Node2D = null
var _combat_node: Node2D = null
var _combat_border_pool: Array[MeshInstance2D] = []
var _overlay_layer: CanvasLayer = null
var _overlay_control: Control = null

# Shared shaders & GPU materials
var _palette_image: Image = null
var _palette_tex: ImageTexture = null
var _fill_shader: Shader = null
var _border_shader: Shader = null
var _country_border_mat: ShaderMaterial = null
var _sub_border_mat: ShaderMaterial = null
var _low_zoom_region_mat: ShaderMaterial = null
var _hover_border_mat: ShaderMaterial = null
var _hover_sub_border_mat: ShaderMaterial = null
var _select_border_mat: ShaderMaterial = null

# Camera smoothing state
var target_pos: Vector2 = Vector2.ZERO
var target_zoom: float = 1.5
var _dragging: bool = false
var _exit_scroll_cooldown: float = 0.0

# Precomputed Mercator geometry
var country_merc_polys: Dictionary = {}
var country_merc_closed: Dictionary = {}
var country_merc_bounds: Dictionary = {}
var _country_total_bounds: Dictionary = {}
var country_merc_center: Dictionary = {}
var _country_palette_ids: Dictionary = {}
var _country_border_meshes: Dictionary = {}

# Subnational Mercator geometry
var sub_merc_polys: Dictionary = {}
var sub_merc_closed: Dictionary = {}
var sub_merc_bounds: Dictionary = {}
var _sub_total_bounds: Dictionary = {}
var sub_merc_center: Dictionary = {}
var sub_by_parent: Dictionary = {}
var _sub_tri_cache: Dictionary = {}
var _sub_border_meshes: Dictionary = {}
## Low-zoom region overlay: when the full chunk layer is LOD-hidden, these per-country region
## border meshes are shown for the player's faction plus Shift-pinned foreign countries. They
## let the player see buildable regions at world view without drawing all 1,086 regions.
## Session state: the Regions HUD button toggles `show_owned_regions_at_low_zoom` (default on);
## opening the Regional Construction Hub force-enables the owned set (build mode).
var show_owned_regions_at_low_zoom: bool = true
var _pinned_region_countries: Dictionary = {}
var _low_zoom_region_root: Node2D = null
var _low_zoom_region_meshes: Dictionary = {} # country code -> MeshInstance2D
## Chunked border meshes (see *_BORDER_CHUNK_SIZE): chunk key -> MeshInstance2D child of the
## parent border node. The parent owns no mesh; its visible flag gates all chunk children.
var _country_border_chunks: Dictionary = {}
var _sub_border_chunks: Dictionary = {}
var _country_chunk_keys: Array[Vector2i] = []
var _sub_chunk_keys: Array[Vector2i] = []
## Last visible rect the chunk visibility pass ran for; a still camera then does no work.
var _last_chunk_view_rect: Rect2 = Rect2()
var _last_chunk_zoom: float = -1.0
## Sub-region label spatial index (filled in _commit_subnational_region): chunk key -> codes.
var _sub_label_chunks: Dictionary = {}

# Precomputed capital Mercator coords
var _capital_merc_cache: Dictionary = {}

# Edge wrap offsets used for seamless horizontal scrolling across +-180°
var _country_wrap_offsets: Dictionary = {}
## Per-country cached 2D geometry (fills, border ribbons, pick arrays). A conquest
## changes two countries, so the rebuild only recomputes those entries instead of all
## 201 (2026-12-07 live-test report: 2D conquest hitch ~360 ms). Entry: {pid, polys
## (deep copy for change detection), merc/closed/bounds/total/center/wrap pick arrays,
## fill_* and border_* packed arrays with wrap copies baked in}.
var _country_geo_cache: Dictionary = {}
var _sub_wrap_offsets: Dictionary = {}

# Lazy geometry & dirty state tracking
var _geometry_dirty: bool = true
var _subnational_built: bool = false
## Static region dataset revision the committed sub caches were built from. A change means the
## polygons themselves were reloaded (dataset load / regeneration), the only event allowed to
## tear down and restream the sub layer; conquests only rebuild countries (alpha.48).
var _sub_dataset_revision_seen: int = -1
## Streamed subnational build state (see SUBNATIONAL_FRAME_POINT_BUDGET). The static
## 1,086-region border mesh streams across frames instead of building in one synchronous freeze.
var _sub_building: bool = false
var _sub_queue: Array = []
var _sub_queue_idx: int = 0
## Streamed sub build accumulator: chunk key -> {verts, uvs, cols, indices} with chunk-local
## indices. Finalized into one ArrayMesh per chunk; never kept as a second full-world mesh.
var _sub_chunk_accum: Dictionary = {}
## Ring cursor for the region currently streaming: geometry rings first, then their border
## ribbons. Both phases obey the per-frame point budget and resume on the next frame.
var _sub_ring_idx: int = 0
var _sub_ribbons_started: bool = false
var _sub_ribbon_offset_idx: int = 0
var _sub_ribbon_ring_idx: int = 0
## Geometry accumulated for the in-flight region, committed atomically once its ribbons are
## built so a cancelled build can never leave a half-populated pick cache behind.
var _sub_pending_merc: Array = []
var _sub_pending_closed: Array = []
var _sub_pending_bounds: Array = []
var _sub_pending_min_lon: float = 999.0
var _sub_pending_max_lon: float = -999.0
var _sub_pending_total: Rect2 = Rect2()
var _sub_pending_has_total: bool = false
var _sub_pending_wrap_offsets: Array = []
## Points/rings consumed by the most recent streamed call (read by the gate harness).
var _sub_last_frame_points: int = 0
var _sub_last_frame_rings: int = 0
var _built_country_count: int = -1
## Streamed country build state (startup / 2D entry / dataset reload / conquest). The 201
## countries are built one or more per frame, then assembled once; the previous country meshes
## stay visible until the swap. The per-country LOD (COUNTRY_2D_TOTAL_POINT_CAP) keeps each
## step under the 120 ms frame budget.
var _country_stream_active: bool = false
var _country_stream_codes: Array = []
var _country_stream_idx: int = 0
## Full-detail static country fill/pick cache built offline by tools/build_country_2d_cache.gd.
## Keyed by country code: {src_points, src_rings, fill_verts, fill_indices, merc_polys,
## wrap_offsets}. The runtime still builds the full border ribbons from the cached rings; only
## the superlinear triangulation is precomputed. Dynamic split children are not in the cache
## and fall back to the capped live path.
var _country_2d_cache: Dictionary = {}
var _country_2d_cache_loaded: bool = false
## Tool-only override: 0 = no country LOD (used by the full-detail fill-cache builder);
## negative = use COUNTRY_2D_TOTAL_POINT_CAP.
var country_point_cap_override: int = -1
## A conquest/dataset change that arrives while the country build is streaming is replayed
## once the current stream + assembly finish, so no change is silently dropped.
var _country_rebuild_pending: bool = false
## Two-phase assembly swap (fill caches, then border meshes) so even the final swap stays
## under the 120 ms frame budget instead of one ~110-120 ms burst.
var _assembly_active: bool = false
var _assembly_phase: int = 0
var _assembly_border_idx: int = 0
var _assembly_fill_verts := PackedVector2Array()
var _assembly_fill_uvs := PackedVector2Array()
var _assembly_fill_indices := PackedInt32Array()
var _assembly_border_accum: Dictionary = {}
var _colors_dirty: bool = true
var _grid_dirty: bool = true
var _highlights_dirty: bool = true
var _last_grid_zoom: float = -1.0
var _last_grid_rect: Rect2 = Rect2()
var _last_overlay_zoom: float = -1.0
var _last_overlay_pos: Vector2 = Vector2(1e9, 1e9)
var _last_hover_world: Vector2 = Vector2(1e9, 1e9)
var _last_hover_country: String = ""
var _last_hover_sub: String = ""
var _last_pick_country: String = ""
var _last_pick_sub: String = ""
var _last_show_subdivisions: bool = false
var _last_border_zoom: float = -1.0

var _main_node: Node = null
var _map_2d: Node2D = null
var _game_rules: Node = null

static func lon_lat_to_mercator(lon: float, lat: float) -> Vector2:
	var clamped_lat := clampf(lat, -MERCATOR_MAX_LAT, MERCATOR_MAX_LAT)
	var lat_rad := deg_to_rad(clamped_lat)
	var merc_y := rad_to_deg(log(tan(PI * 0.25 + lat_rad * 0.5)))
	return Vector2(lon * WORLD_SCALE, -merc_y * WORLD_SCALE)

static func mercator_to_lon_lat(pos: Vector2) -> Vector2:
	var lon := wrapf(pos.x / WORLD_SCALE + 180.0, 0.0, 360.0) - 180.0
	var merc_y_rad := deg_to_rad(-pos.y / WORLD_SCALE)
	var lat := rad_to_deg(2.0 * atan(exp(merc_y_rad)) - PI * 0.5)
	return Vector2(lon, clampf(lat, -90.0, 90.0))

func _ready() -> void:
	visible = false
	process_mode = Node.PROCESS_MODE_DISABLED
	set_process(false)
	set_process_unhandled_input(false)
	# setup() may run before or after _ready; if it already started the country prebuild,
	# re-enable processing (the line above disabled it), otherwise start it here if setup ran.
	if _country_stream_active:
		process_mode = Node.PROCESS_MODE_INHERIT
		set_process(true)
	elif _main_node != null and _geometry_dirty:
		_start_vector_geometry(true)

	# Layer -1: Ocean background quad (never needs redrawing on pan/zoom)
	_ocean_layer = CanvasLayer.new()
	_ocean_layer.name = "VectorOceanLayer"
	_ocean_layer.layer = -1
	_ocean_layer.visible = false
	add_child(_ocean_layer)

	_ocean_rect = ColorRect.new()
	_ocean_rect.color = Color(0.06, 0.10, 0.16)
	_ocean_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_ocean_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ocean_layer.add_child(_ocean_rect)

	# World-space ocean backdrop at z_index = 0 so modulate.a fades ocean + vectors together cleanly
	_world_ocean_rect = ColorRect.new()
	_world_ocean_rect.name = "WorldOceanBackdrop"
	_world_ocean_rect.color = Color(0.06, 0.10, 0.16)
	_world_ocean_rect.position = Vector2(-60000.0, -35000.0)
	_world_ocean_rect.size = Vector2(120000.0, 70000.0)
	_world_ocean_rect.z_index = 0
	_world_ocean_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_world_ocean_rect)

	# Shared palette texture & shaders
	_palette_image = Image.create(PALETTE_SIZE, 1, false, Image.FORMAT_RGBA8)
	_palette_tex = ImageTexture.create_from_image(_palette_image)

	_fill_shader = Shader.new()
	_fill_shader.code = """shader_type canvas_item;
uniform sampler2D palette_tex : filter_nearest;
void fragment() {
	COLOR = texture(palette_tex, UV);
}
"""

	_border_shader = Shader.new()
	_border_shader.code = """shader_type canvas_item;
uniform float half_width_world = 0.7;
uniform vec4 line_color : source_color = vec4(0.05, 0.06, 0.09, 0.92);
varying float v_edge;
void vertex() {
	vec2 dir = UV;
	vec2 perp = vec2(-dir.y, dir.x);
	float s_end = COLOR.r * 2.0 - 1.0;
	float s_side = COLOR.g * 2.0 - 1.0;
	float cap = 0.25 * half_width_world;
	VERTEX += dir * (s_end * cap) + perp * (s_side * half_width_world);
	v_edge = COLOR.g;
}
void fragment() {
	float edge = 1.0 - abs(v_edge * 2.0 - 1.0);
	float aa = smoothstep(0.0, 0.26, edge);
	COLOR = vec4(line_color.rgb, line_color.a * aa);
}
"""

	# z_index = 1: Single batched ArrayMesh for all countries + wrap copies
	_mesh_root = Node2D.new()
	_mesh_root.name = "CountryMeshes"
	_mesh_root.z_index = 1
	add_child(_mesh_root)

	var fill_mat := ShaderMaterial.new()
	fill_mat.shader = _fill_shader
	fill_mat.set_shader_parameter("palette_tex", _palette_tex)

	_fill_mesh_instance = MeshInstance2D.new()
	_fill_mesh_instance.name = "CountryFillsMesh"
	_fill_mesh_instance.material = fill_mat
	_mesh_root.add_child(_fill_mesh_instance)

	# z_index = 2: Culled lat/lon graticule + batched zoom-invariant country/subdivision border meshes
	_static_borders_node = Node2D.new()
	_static_borders_node.name = "StaticVectorBorders"
	_static_borders_node.z_index = 2
	_static_borders_node.draw.connect(_draw_static_borders)
	add_child(_static_borders_node)

	_sub_border_mat = _create_border_material(0.45, Color(0.14, 0.17, 0.22, 0.55))
	_sub_borders_mesh_instance = MeshInstance2D.new()
	_sub_borders_mesh_instance.name = "SubdivisionBordersMesh"
	_sub_borders_mesh_instance.z_index = 2
	_sub_borders_mesh_instance.material = _sub_border_mat
	_sub_borders_mesh_instance.visible = false
	add_child(_sub_borders_mesh_instance)

	_country_border_mat = _create_border_material(0.70, Color(0.06, 0.08, 0.11, 0.88))
	_country_borders_mesh_instance = MeshInstance2D.new()
	_country_borders_mesh_instance.name = "CountryBordersMesh"
	_country_borders_mesh_instance.z_index = 2
	_country_borders_mesh_instance.material = _country_border_mat
	add_child(_country_borders_mesh_instance)

	# Low-zoom owned/pinned region overlay. Only used while the full subnational chunk layer is
	# hidden by the LOD gate; a country's whole region set is one draw (built lazily and cached).
	_low_zoom_region_mat = _create_border_material(1.0, Color(0.55, 0.65, 0.78, 0.90))
	_low_zoom_region_root = Node2D.new()
	_low_zoom_region_root.name = "LowZoomRegionBorders"
	_low_zoom_region_root.z_index = 2
	_low_zoom_region_root.visible = false
	add_child(_low_zoom_region_root)

	# z_index = 3: Hovered & selected country/subnational highlights (GPU border meshes + fill cache)
	_highlights_root = Node2D.new()
	_highlights_root.name = "VectorHighlightsRoot"
	_highlights_root.z_index = 3
	add_child(_highlights_root)

	_highlight_node = Node2D.new()
	_highlight_node.name = "VectorHighlights"
	_highlight_node.draw.connect(_draw_highlights)
	_highlights_root.add_child(_highlight_node)

	_hover_sub_border_mat = _create_border_material(1.0, Color(1.0, 1.0, 1.0, 0.85))
	_hover_sub_border_mi = MeshInstance2D.new()
	_hover_sub_border_mi.name = "HoverSubBorder"
	_hover_sub_border_mi.material = _hover_sub_border_mat
	_hover_sub_border_mi.visible = false
	_highlights_root.add_child(_hover_sub_border_mi)

	_hover_border_mat = _create_border_material(1.25, Color(1.0, 1.0, 1.0, 0.95))
	_hover_border_mi = MeshInstance2D.new()
	_hover_border_mi.name = "HoverCountryBorder"
	_hover_border_mi.material = _hover_border_mat
	_hover_border_mi.visible = false
	_highlights_root.add_child(_hover_border_mi)

	_select_border_mat = _create_border_material(1.80, Color(1.0, 0.85, 0.1, 1.0))

	# z_index = 4: Active combat arrows & conflict pulses
	_combat_root = Node2D.new()
	_combat_root.name = "VectorCombatRoot"
	_combat_root.z_index = 4
	add_child(_combat_root)

	_combat_node = Node2D.new()
	_combat_node.name = "VectorCombat"
	_combat_node.draw.connect(_draw_combat)
	_combat_root.add_child(_combat_node)

	camera_2d = Camera2D.new()
	camera_2d.name = "PlanCamera2D"
	camera_2d.enabled = false
	camera_2d.position_smoothing_enabled = false
	add_child(camera_2d)

	# Layer 0: Screen-space crisp troop numbers, capitals, and granular region names
	_overlay_layer = CanvasLayer.new()
	_overlay_layer.name = "VectorPlanOverlayLayer"
	_overlay_layer.layer = 0
	_overlay_layer.visible = false
	add_child(_overlay_layer)

	_overlay_control = _VectorPlanTextOverlay.new(self)
	_overlay_control.name = "VectorPlanTextOverlay"
	_overlay_control.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_overlay_control.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_overlay_layer.add_child(_overlay_control)

func _create_border_material(half_width: float, color: Color) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = _border_shader
	mat.set_shader_parameter("half_width_world", half_width)
	mat.set_shader_parameter("line_color", color)
	return mat

func setup(main_node: Node, map_2d: Node2D) -> void:
	_main_node = main_node
	_map_2d = map_2d
	_game_rules = get_node_or_null("/root/GameRules")
	_geometry_dirty = true
	_load_country_2d_cache()
	# Prebuild the country layer during the main menu so the first 2D Plan entry does not pay
	# for it. The stream is frame-budgeted and leaves the map untouched until assembly.
	_start_vector_geometry(true)

## Loads the offline full-detail country fill/pick cache (see build_country_2d_cache.gd).
## A missing/mismatched cache is not fatal: the capped live fallback still renders.
func _load_country_2d_cache() -> void:
	_country_2d_cache.clear()
	_country_2d_cache_loaded = false
	var file := FileAccess.open("res://assets/world_country_2d.bin", FileAccess.READ)
	if file == null:
		print("COUNTRY2D|CACHE_MISS|assets/world_country_2d.bin not found; using capped fallback")
		return
	var t0 := Time.get_ticks_usec()
	var header = file.get_var(false)
	if typeof(header) != TYPE_DICTIONARY or String(header.get("magic", "")) != "C2D1" \
		or int(header.get("version", 0)) != 1:
		print("COUNTRY2D|CACHE_BAD|unexpected header")
		return
	while file.get_position() < file.get_length():
		var payload = file.get_var(false)
		if typeof(payload) != TYPE_DICTIONARY:
			print("COUNTRY2D|CACHE_BAD|non-dictionary payload")
			_country_2d_cache.clear()
			return
		var code := String(payload.get("code", ""))
		if code != "":
			_country_2d_cache[code] = payload
	file.close()
	_country_2d_cache_loaded = not _country_2d_cache.is_empty()
	var load_ms := float(Time.get_ticks_usec() - t0) / 1000.0
	print("COUNTRY2D|CACHE|countries=", _country_2d_cache.size(),
		"|ms=", snappedf(load_ms, 0.1), "|expected=", int(header.get("countries", 0)))

func mark_geometry_dirty() -> void:
	_geometry_dirty = true
	if is_active:
		_ensure_geometry_built()

func _ensure_geometry_built() -> void:
	# A changed region dataset must always reset the sub layer, even if the startup country
	# stream is still running: force-restart the country stream instead of dropping the change.
	if _sub_dataset_revision_seen != int(GameState.subnational_dataset_revision):
		_start_vector_geometry(true, true)
		# A live 2D Plan must not be left blank after a dataset reload: restart the stream
		# immediately. At startup is_active is still false here; the zoom sync starts it.
		if is_active and _map_2d != null and bool(_map_2d.get("show_subdivisions")):
			_ensure_subnational_built()
		return
	if _country_stream_active or _assembly_active:
		if _geometry_dirty or _built_country_count != GameState.countries.size():
			if is_active:
				# A live conquest must update immediately; abandon the in-flight startup/
				# reload stream and rebuild synchronously (cache hits make it cheap).
				_country_stream_active = false
				_assembly_active = false
				_assembly_phase = 0
				_country_rebuild_pending = false
				_rebuild_country_geometry()
			else:
				_country_rebuild_pending = true
		return
	if _geometry_dirty or _built_country_count != GameState.countries.size():
		if is_active:
			# Live conquest/split/merge: rebuild the touched countries now (the per-country
			# cache and 3.6k LOD keep this under the frame gate; the previous mesh stays valid
			# until the swap). Startup and dataset reloads still use the streamed path.
			_rebuild_country_geometry()
		else:
			_start_vector_geometry(false)

## Synchronous full build for tools/diagnostics (never used by the live game path).
func build_vector_geometry() -> void:
	_rebuild_vector_geometry(true)

## Synchronous country-only rebuild used by diagnostics and the live conquest path (immediate
## palette/fill swap; only touched countries miss the cache, so it stays under the frame gate).
func _rebuild_country_geometry() -> void:
	_rebuild_vector_geometry(false)

## Processes the streamed country build: at least one country per frame, then more until the
## budget is exhausted; the expensive assembly/swap happens once when every country is done.
func _process_country_stream() -> void:
	if not _country_stream_active:
		return
	var debug_stream := OS.get_environment("COUNTRY_STREAM_DEBUG") == "1"
	var t0 := Time.get_ticks_usec()
	var first_code := ""
	var processed := 0
	while _country_stream_idx < _country_stream_codes.size():
		var code := String(_country_stream_codes[_country_stream_idx])
		if first_code == "":
			first_code = code
		if GameState.countries.has(code):
			var palette_id: int = mini(_country_stream_idx, PALETTE_SIZE - 1)
			_ensure_country_geo_2d(code, palette_id)
		_country_stream_idx += 1
		processed += 1
		if processed >= 1 and Time.get_ticks_usec() - t0 >= COUNTRY_STREAM_FRAME_BUDGET_US:
			break
	if debug_stream:
		print("COUNTRY_STREAM|ms=", snappedf(float(Time.get_ticks_usec() - t0) / 1000.0, 0.1),
			"|countries=", processed, "|idx=", _country_stream_idx, "|first=", first_code)
	if _country_stream_idx >= _country_stream_codes.size():
		_country_stream_active = false
		_assembly_active = true
		_assembly_phase = 0

func _rebuild_vector_geometry(rebuild_subnational: bool) -> void:
	# Synchronous path for tools/diagnostics. The live game uses _start_vector_geometry()
	# so the 201-country build is spread across frames instead of one multi-second freeze.
	_prepare_vector_rebuild(rebuild_subnational)
	var next_palette_id := 0
	for code: String in GameState.countries.keys():
		var palette_id: int = mini(next_palette_id, PALETTE_SIZE - 1)
		next_palette_id += 1
		_ensure_country_geo_2d(code, palette_id)
	_assemble_vector_caches()

## Kicks off the streamed country build used by the live game (startup / 2D entry / reload).
## The previous finished country meshes stay on screen until the stream completes and
## _assemble_vector_caches() swaps them in.
func _start_vector_geometry(rebuild_subnational: bool, force: bool = false) -> void:
	if (_country_stream_active or _assembly_active) and not force:
		return
	if force and (_country_stream_active or _assembly_active):
		# A forced restart (dataset reload) abandons the in-flight stream/assembly; the
		# per-country cache keeps completed entries, so the replacement stream is cheap.
		_country_stream_active = false
		_assembly_active = false
		_assembly_phase = 0
	_country_rebuild_pending = false
	_prepare_vector_rebuild(rebuild_subnational)
	_country_stream_codes = GameState.countries.keys()
	_country_stream_idx = 0
	_country_stream_active = true
	process_mode = Node.PROCESS_MODE_INHERIT
	set_process(true)

func _prepare_vector_rebuild(rebuild_subnational: bool) -> void:
	_geometry_dirty = false
	_built_country_count = GameState.countries.size()
	_last_pick_country = ""
	_last_pick_sub = ""
	_last_hover_country = ""
	_last_hover_sub = ""
	if rebuild_subnational:
		_reset_subnational_geometry()
	else:
		# Region polygons are static: keep the committed caches/mesh and only re-derive the
		# parent -> region pick index from them (cheap; no stream restart).
		_reindex_sub_by_parent()
	if _overlay_control and _overlay_control.has_method("clear_text_caches"):
		_overlay_control.clear_text_caches()

## Builds the batched fill/border meshes and the pick caches from the per-country entries
## already present in _country_geo_cache. Synchronous wrapper for tools; the live stream uses
## the two phases separately so neither frame exceeds the 120 ms gate.
func _assemble_vector_caches() -> void:
	_assemble_begin()
	_assemble_fill_pass()
	_assemble_border_begin()
	_assemble_border_step(1_000_000_000)
	_assemble_finish()

func _assemble_begin() -> void:
	country_merc_polys.clear()
	country_merc_closed.clear()
	country_merc_bounds.clear()
	_country_total_bounds.clear()
	country_merc_center.clear()
	_country_palette_ids.clear()
	_country_border_meshes.clear()
	_country_wrap_offsets.clear()
	_capital_merc_cache.clear()
	_assembly_fill_verts = PackedVector2Array()
	_assembly_fill_uvs = PackedVector2Array()
	_assembly_fill_indices = PackedInt32Array()
	_assembly_border_accum = {}

## Phase 1: pick caches + the batched country fill mesh arrays.
func _assemble_fill_pass() -> void:
	var next_palette_id: int = 0
	for code: String in GameState.countries.keys():
		var palette_id: int = mini(next_palette_id, PALETTE_SIZE - 1)
		next_palette_id += 1
		_country_palette_ids[code] = palette_id
		var entry: Dictionary = _ensure_country_geo_2d(code, palette_id)

		# Pick / hover data (shared cached arrays — unchanged countries keep their objects).
		country_merc_polys[code] = entry["merc_polys"]
		country_merc_closed[code] = entry["closed_polys"]
		country_merc_bounds[code] = entry["bounds_list"]
		_country_total_bounds[code] = entry["total_bounds"]
		country_merc_center[code] = entry["center_merc"]
		_country_wrap_offsets[code] = entry["wrap_offsets"]

		# Assemble fills into the unified CountryFillsMesh (rebase local indices).
		var fv: PackedVector2Array = entry["fill_verts"]
		var fuv: PackedVector2Array = entry["fill_uvs"]
		var fi: PackedInt32Array = entry["fill_indices"]
		var fill_base := _assembly_fill_verts.size()
		_assembly_fill_verts.append_array(fv)
		_assembly_fill_uvs.append_array(fuv)
		for idx: int in fi:
			_assembly_fill_indices.append(fill_base + idx)

## Phase 2: per-chunk country border arrays (streamed by country), then the mesh upload and
## final caches. The full-detail 2.65M fill indices make the final mesh upload the one heavy
## step; the border append loop itself is split across frames to stay under 120 ms.
func _assemble_border_begin() -> void:
	_assembly_border_idx = 0

func _assemble_border_step(budget_us: int) -> bool:
	var codes: Array = GameState.countries.keys()
	var t0 := Time.get_ticks_usec()
	var processed := 0
	while _assembly_border_idx < codes.size():
		var code := String(codes[_assembly_border_idx])
		var entry: Dictionary = _country_geo_cache.get(code, {})
		var border_chunks: Dictionary = entry.get("border_chunks", {})
		for chunk_key: Vector2i in border_chunks.keys():
			_append_chunk_arrays(_assembly_border_accum, chunk_key, border_chunks[chunk_key])
		_assembly_border_idx += 1
		processed += 1
		if processed >= 1 and Time.get_ticks_usec() - t0 >= budget_us:
			break
	return _assembly_border_idx >= codes.size()

func _assemble_finish() -> void:
	# Drop cached chunks for countries that no longer exist (merge-back removes children).
	for code in _country_geo_cache.keys():
		if not GameState.countries.has(code):
			_country_geo_cache.erase(code)

	if _assembly_fill_verts.size() >= 3 and _assembly_fill_indices.size() >= 3:
		var fill_mesh := ArrayMesh.new()
		var f_arrays := []
		f_arrays.resize(Mesh.ARRAY_MAX)
		f_arrays[Mesh.ARRAY_VERTEX] = _assembly_fill_verts
		f_arrays[Mesh.ARRAY_TEX_UV] = _assembly_fill_uvs
		f_arrays[Mesh.ARRAY_INDEX] = _assembly_fill_indices
		fill_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, f_arrays)
		_fill_mesh_instance.mesh = fill_mesh
	else:
		_fill_mesh_instance.mesh = null

	_finalize_country_border_chunks(_assembly_border_accum)

	# Precompute capital Mercator coordinates
	for code: String in GameState.capital_cities.keys():
		var cap: Dictionary = GameState.capital_cities[code]
		if cap.get("city", "N/A") != "N/A":
			_capital_merc_cache[code] = lon_lat_to_mercator(float(cap["lon"]), float(cap["lat"]))

	_colors_dirty = true
	_grid_dirty = true
	_highlights_dirty = true

## Advances the streamed assembly: fill arrays, then border chunks by country, then the swap.
func _process_assembly_step() -> void:
	if not _assembly_active:
		return
	var debug_stream := OS.get_environment("COUNTRY_STREAM_DEBUG") == "1"
	var t0 := Time.get_ticks_usec()
	if _assembly_phase == 0:
		_assemble_begin()
		_assemble_fill_pass()
		_assemble_border_begin()
		_assembly_phase = 1
	elif _assembly_phase == 1:
		if _assemble_border_step(8000):
			_assemble_finish()
			_assembly_phase = 2
	else:
		_assembly_phase = 2
	if debug_stream:
		print("COUNTRY_STREAM|ASSEMBLY_PHASE|", _assembly_phase,
			"|ms=", snappedf(float(Time.get_ticks_usec() - t0) / 1000.0, 0.1))
	if _assembly_phase >= 2:
		_assembly_active = false
		if _country_rebuild_pending:
			# A conquest/dataset change landed during the build: replay it now instead of
			# leaving the swapped meshes stale until some later event.
			_country_rebuild_pending = false
			_start_vector_geometry(false)
		elif not is_active:
			process_mode = Node.PROCESS_MODE_DISABLED
			set_process(false)

## Uniform decimation for the 2D Plan country LOD. Dropping vertices in order keeps the ring
## simple for ordinary coastlines (no chord is moved across a concavity) and is O(n).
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


## Returns the cached per-country 2D geometry entry, rebuilding it only when its
## palette id (baked into the fill UVs) or polygon content changed. The compute part
## (meridian split, Mercator conversion, triangulation, ribbon generation) is the
## expensive one — a conquest now pays it for two countries instead of all 201.
func _ensure_country_geo_2d(code: String, palette_id: int) -> Dictionary:
	var c_data: Dictionary = GameState.countries[code]
	var entry: Dictionary = _country_geo_cache.get(code, {})
	if not entry.is_empty() \
		and int(entry.get("pid", -1)) == palette_id \
		and _polys_content_match(entry.get("polys", []), c_data.get("polygons", [])):
		return entry

	var uv_pt := Vector2((float(palette_id) + 0.5) / float(PALETTE_SIZE), 0.5)
	# Full-detail base countries come from the offline cache; only dynamic split children and
	# a missing/stale cache hit the capped live triangulation below.
	var src_points := 0
	for raw_poly: PackedVector2Array in c_data["polygons"]:
		src_points += raw_poly.size()
	var cached: Dictionary = _country_2d_cache.get(code, {})
	if _country_2d_cache_loaded and not cached.is_empty() \
		and int(cached.get("src_points", -1)) == src_points \
		and int(cached.get("src_rings", -1)) == (c_data["polygons"] as Array).size() \
		and String(cached.get("src_sha", "")) == _country_source_sha(c_data):
		return _build_cached_country_geo(code, c_data, cached, palette_id, uv_pt)
	var merc_polys: Array = []
	var closed_polys: Array = []
	var bounds_list: Array = []
	var c_verts := PackedVector2Array()
	var c_indices := PackedInt32Array()

	var min_lon := 999.0
	var max_lon := -999.0
	var total_bounds := Rect2()
	var has_total := false

	var total_points := 0
	for poly: PackedVector2Array in c_data["polygons"]:
		total_points += poly.size()
	# 2D Plan country LOD: Godot's triangulator is superlinear, so a 20k+ point country ring
	# costs ~1 s alone. Full-detail base countries use the precomputed fill cache and bypass
	# this path entirely; the cap is kept as the fallback for dynamic split children whose
	# geometry is not in the static cache.
	var point_cap := COUNTRY_2D_TOTAL_POINT_CAP
	if country_point_cap_override >= 0:
		point_cap = country_point_cap_override
	var cap_ratio := 1.0
	if point_cap > 0 and total_points > point_cap:
		cap_ratio = float(point_cap) / float(total_points)

	for raw_poly: PackedVector2Array in c_data["polygons"]:
		var source_poly := raw_poly
		if cap_ratio < 1.0 and raw_poly.size() > 16:
			var ring_cap := maxi(16, int(round(float(raw_poly.size()) * cap_ratio)))
			source_poly = _decimate_ring(raw_poly, ring_cap)
		var split_list := _split_at_meridian(source_poly, code)
		for sub_poly: PackedVector2Array in split_list:
			if sub_poly.size() < 3:
				continue
			var conv := _convert_poly_to_mercator(sub_poly)
			var poly_min_lon: float = conv["min_lon"]
			var poly_max_lon: float = conv["max_lon"]
			if poly_min_lon < min_lon: min_lon = poly_min_lon
			if poly_max_lon > max_lon: max_lon = poly_max_lon
			var merc: PackedVector2Array = conv["merc"]
			if merc.size() < 3:
				continue
			var b: Rect2 = conv["bounds"]
			if b.size.x < 0.01 or b.size.y < 0.01:
				continue

			if not has_total:
				total_bounds = b
				has_total = true
			else:
				total_bounds = total_bounds.merge(b)

			merc_polys.append(merc)
			var closed := PackedVector2Array(merc)
			closed.append(merc[0])
			closed_polys.append(closed)
			bounds_list.append(b)

			var tris := Geometry2D.triangulate_polygon(merc)
			if tris.is_empty():
				var offset_polys := Geometry2D.offset_polygon(merc, 0.25)
				for op: PackedVector2Array in offset_polys:
					var o_tris := Geometry2D.triangulate_polygon(op)
					if not o_tris.is_empty():
						_append_triangulated(c_verts, c_indices, op, o_tris)
			else:
				_append_triangulated(c_verts, c_indices, merc, tris)

	var center_ll: Vector2 = c_data["center_2d"]
	var wrap_offsets: Array = [0.0]
	if min_lon < -WRAP_BAND_LON:
		wrap_offsets.append(WORLD_WIDTH)
	if max_lon > WRAP_BAND_LON:
		wrap_offsets.append(-WORLD_WIDTH)

	# Bake this country's fills and border ribbons (wrap copies included) into local
	# packed arrays, ready for a pure append_array assembly.
	var fill_verts := PackedVector2Array()
	var fill_uvs := PackedVector2Array()
	var fill_indices := PackedInt32Array()
	if c_verts.size() >= 3 and c_indices.size() >= 3:
		for offset_x: float in wrap_offsets:
			var base_v := fill_verts.size()
			if is_zero_approx(offset_x):
				fill_verts.append_array(c_verts)
			else:
				for v: Vector2 in c_verts:
					fill_verts.append(Vector2(v.x + offset_x, v.y))
			for _i in range(c_verts.size()):
				fill_uvs.append(uv_pt)
			for idx: int in c_indices:
				fill_indices.append(base_v + idx)

	# Partition this country's border ribbons (wrap copies included) into the border chunk
	# grid while emitting them; each segment is clipped at chunk boundaries and belongs to
	# exactly one chunk, so the chunk meshes are seam-free with no overdraw.
	var border_chunks: Dictionary = {}
	for offset_x: float in wrap_offsets:
		for cp: PackedVector2Array in closed_polys:
			_append_ribbon_polyline_chunked(cp, offset_x, COUNTRY_BORDER_CHUNK_SIZE, border_chunks)

	# Deep copy of the source polygons for exact change detection on future rebuilds.
	var polys_copy: Array = []
	for p: PackedVector2Array in c_data["polygons"]:
		polys_copy.append(p.duplicate())

	entry = {
		"pid": palette_id,
		"polys": polys_copy,
		"merc_polys": merc_polys,
		"closed_polys": closed_polys,
		"bounds_list": bounds_list,
		"total_bounds": total_bounds,
		"center_merc": lon_lat_to_mercator(center_ll.x, center_ll.y),
		"wrap_offsets": wrap_offsets,
		"fill_verts": fill_verts,
		"fill_uvs": fill_uvs,
		"fill_indices": fill_indices,
		"border_chunks": border_chunks,
	}
	_country_geo_cache[code] = entry
	return entry

## Exact source-content signature for the full-detail cache. A conquest/split (or a diagnostic
## change) must not silently reuse the cached base geometry; counts alone are not enough.
func _country_source_sha(c_data: Dictionary) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	for poly: PackedVector2Array in c_data["polygons"]:
		ctx.update(poly.to_byte_array())
	return ctx.finish().hex_encode()

## Builds the per-country entry from the offline full-detail cache: no triangulation and no
## point cap for the fill/pick rings; the visible border ribbons are still built here at full
## detail (O(n), chunked) and the hover/selection outline uses the same full rings.
func _build_cached_country_geo(code: String, c_data: Dictionary, payload: Dictionary,
		palette_id: int, uv_pt: Vector2) -> Dictionary:
	var merc_polys: Array = payload["merc_polys"]
	var wrap_offsets: Array = payload.get("wrap_offsets", [0.0])
	var closed_polys: Array = []
	var bounds_list: Array = []
	var total_bounds := Rect2()
	var has_total := false
	for merc: PackedVector2Array in merc_polys:
		var closed := PackedVector2Array(merc)
		closed.append(merc[0])
		closed_polys.append(closed)
		var min_pt := merc[0]
		var max_pt := merc[0]
		for v: Vector2 in merc:
			if v.x < min_pt.x: min_pt.x = v.x
			elif v.x > max_pt.x: max_pt.x = v.x
			if v.y < min_pt.y: min_pt.y = v.y
			elif v.y > max_pt.y: max_pt.y = v.y
		var b := Rect2(min_pt, max_pt - min_pt)
		bounds_list.append(b)
		if not has_total:
			total_bounds = b
			has_total = true
		else:
			total_bounds = total_bounds.merge(b)

	var fill_verts: PackedVector2Array = payload["fill_verts"]
	var fill_uvs := PackedVector2Array()
	fill_uvs.resize(fill_verts.size())
	fill_uvs.fill(uv_pt)
	var fill_indices: PackedInt32Array = payload["fill_indices"]

	# The base dark country border is an always-on design line under the full-detail admin-1
	# border; keep it under a much larger 20k budget so the stream/assembly stay under 120 ms.
	# The fill, pick rings and hover/selection outline above remain full detail.
	var total_merc_points := 0
	for merc: PackedVector2Array in merc_polys:
		total_merc_points += merc.size()
	var border_ratio := 1.0
	if total_merc_points > COUNTRY_BORDER_LIVE_TOTAL_CAP:
		border_ratio = float(COUNTRY_BORDER_LIVE_TOTAL_CAP) / float(total_merc_points)
	var border_chunks: Dictionary = {}
	for offset_x: float in wrap_offsets:
		for merc: PackedVector2Array in merc_polys:
			var border_ring := merc
			if border_ratio < 1.0 and merc.size() > 16:
				var ring_cap := maxi(16, int(round(float(merc.size()) * border_ratio)))
				border_ring = _decimate_ring(merc, ring_cap)
			var border_closed := PackedVector2Array(border_ring)
			border_closed.append(border_ring[0])
			_append_ribbon_polyline_chunked(border_closed, offset_x, COUNTRY_BORDER_CHUNK_SIZE, border_chunks)

	var polys_copy: Array = []
	for p: PackedVector2Array in c_data["polygons"]:
		polys_copy.append(p.duplicate())
	var center_ll: Vector2 = c_data["center_2d"]
	var entry := {
		"pid": palette_id,
		"polys": polys_copy,
		"merc_polys": merc_polys,
		"closed_polys": closed_polys,
		"bounds_list": bounds_list,
		"total_bounds": total_bounds,
		"center_merc": lon_lat_to_mercator(center_ll.x, center_ll.y),
		"wrap_offsets": wrap_offsets,
		"fill_verts": fill_verts,
		"fill_uvs": fill_uvs,
		"fill_indices": fill_indices,
		"border_chunks": border_chunks,
	}
	_country_geo_cache[code] = entry
	return entry

## Exact content comparison of stored vs. current polygons (packed arrays compare by value).
func _polys_content_match(stored: Array, current: Array) -> bool:
	if stored.size() != current.size():
		return false
	for i in range(stored.size()):
		if stored[i] != current[i]:
			return false
	return true

## Drops the static subnational layer so it can be restreamed from a changed dataset. Called
## only when GameState.subnational_dataset_revision changed (dataset load / regeneration), never
## from a conquest (alpha.48).
func _reset_subnational_geometry() -> void:
	_sub_dataset_revision_seen = int(GameState.subnational_dataset_revision)
	sub_merc_polys.clear()
	sub_merc_closed.clear()
	sub_merc_bounds.clear()
	_sub_total_bounds.clear()
	sub_merc_center.clear()
	sub_by_parent.clear()
	_sub_tri_cache.clear()
	_sub_border_meshes.clear()
	_sub_wrap_offsets.clear()
	_sub_label_chunks.clear()
	_subnational_built = false
	_sub_building = false
	_sub_queue.clear()
	_sub_queue_idx = 0
	_reset_sub_region_cursor()
	_sub_chunk_accum.clear()
	_clear_chunk_instances(_sub_border_chunks)
	_sub_chunk_keys.clear()
	_clear_chunk_instances(_low_zoom_region_meshes)
	_low_zoom_region_root.visible = false
	_sub_borders_mesh_instance.mesh = null
	_sub_borders_mesh_instance.visible = false

func _ensure_subnational_built() -> void:
	# Never stream stale polygons after a dataset reload; this is the only place the layer is
	# invalidated lazily (a full build_vector_geometry() already did it eagerly).
	if _sub_dataset_revision_seen != int(GameState.subnational_dataset_revision):
		_reset_subnational_geometry()
	if _subnational_built or _sub_building:
		return
	# Kick off the streamed build; _process drives _sub_process_chunk() each frame until done.
	_sub_building = true
	_sub_queue = GameState.subnational_regions.keys()
	_sub_queue_idx = 0
	_reset_sub_region_cursor()
	_sub_chunk_accum.clear()

## Clears the in-flight region's ring/ribbon cursor and accumulated geometry. Called when a
## build starts and when build_vector_geometry() cancels one mid-stream, so no half-built
## region can leak into the next build.
func _reset_sub_region_cursor() -> void:
	_sub_ring_idx = 0
	_sub_ribbons_started = false
	_sub_ribbon_offset_idx = 0
	_sub_ribbon_ring_idx = 0
	_sub_pending_merc = []
	_sub_pending_closed = []
	_sub_pending_bounds = []
	_sub_pending_min_lon = 999.0
	_sub_pending_max_lon = -999.0
	_sub_pending_total = Rect2()
	_sub_pending_has_total = false
	_sub_pending_wrap_offsets = []

## Processes subnational geometry until SUBNATIONAL_FRAME_POINT_BUDGET source points have been
## consumed, then yields; the region/ring cursor resumes on the next frame. Converts rings to
## Mercator space first, then emits their border ribbons (both phases share the budget), and
## finalizes the border mesh once the queue is drained.
func _sub_process_chunk() -> void:
	if not _sub_building:
		return
	var frame_points := 0
	var frame_rings := 0
	while _sub_queue_idx < _sub_queue.size():
		var code: String = _sub_queue[_sub_queue_idx]
		var r_data: Dictionary = GameState.subnational_regions[code]
		var rings: Array = r_data["polygons"]

		# Phase 1: Mercator-convert the region's source rings, one whole ring per work unit.
		while not _sub_ribbons_started and _sub_ring_idx < rings.size():
			var ring: PackedVector2Array = rings[_sub_ring_idx]
			var ring_points := ring.size()
			if frame_points > 0 and frame_points + ring_points > SUBNATIONAL_FRAME_POINT_BUDGET:
				break
			_append_subnational_mercator_ring(code, ring)
			_sub_ring_idx += 1
			frame_points += ring_points
			frame_rings += 1
			if frame_points >= SUBNATIONAL_FRAME_POINT_BUDGET:
				break
		if not _sub_ribbons_started:
			if _sub_ring_idx < rings.size():
				break
			_begin_subnational_ribbons()

		# Phase 2: emit border ribbon triangles, one ring x wrap-offset per work unit.
		while _sub_ribbon_offset_idx < _sub_pending_wrap_offsets.size():
			var offset_x: float = _sub_pending_wrap_offsets[_sub_ribbon_offset_idx]
			while _sub_ribbon_ring_idx < _sub_pending_closed.size():
				var closed: PackedVector2Array = _sub_pending_closed[_sub_ribbon_ring_idx]
				var ring_points := closed.size()
				if frame_points > 0 and frame_points + ring_points > SUBNATIONAL_FRAME_POINT_BUDGET:
					break
				_append_ribbon_polyline_chunked(closed, offset_x,
					SUBNATIONAL_BORDER_CHUNK_SIZE, _sub_chunk_accum)
				_sub_ribbon_ring_idx += 1
				frame_points += ring_points
				frame_rings += 1
				if frame_points >= SUBNATIONAL_FRAME_POINT_BUDGET:
					break
			if _sub_ribbon_ring_idx < _sub_pending_closed.size():
				break
			_sub_ribbon_offset_idx += 1
			_sub_ribbon_ring_idx = 0
			if frame_points >= SUBNATIONAL_FRAME_POINT_BUDGET:
				break
		if _sub_ribbon_offset_idx < _sub_pending_wrap_offsets.size():
			break
		_commit_subnational_region(code, r_data)
		_sub_queue_idx += 1
		_reset_sub_region_cursor()
		if frame_points >= SUBNATIONAL_FRAME_POINT_BUDGET:
			break
	if _sub_queue_idx >= _sub_queue.size():
		_finalize_subnational_mesh()
		_sub_building = false
		_subnational_built = true
	_sub_last_frame_points = frame_points
	_sub_last_frame_rings = frame_rings

## Builds one subnational region in a single call: Mercator conversion plus ribbons, then the
## pick/render caches. Kept for whole-region callers/diagnostics; the streaming path above uses
## the ring helpers so a heavy region can span frames.
func _build_subnational_region(code: String) -> void:
	# One-shot diagnostics only; the streamed path owns the accumulators while a build runs.
	if _sub_building:
		return
	var r_data: Dictionary = GameState.subnational_regions[code]
	_reset_sub_region_cursor()
	for raw_poly: PackedVector2Array in r_data["polygons"]:
		_append_subnational_mercator_ring(code, raw_poly)
	_begin_subnational_ribbons()
	for offset_x: float in _sub_pending_wrap_offsets:
		for cp: PackedVector2Array in _sub_pending_closed:
			_append_ribbon_polyline_chunked(cp, offset_x,
				SUBNATIONAL_BORDER_CHUNK_SIZE, _sub_chunk_accum)
	_commit_subnational_region(code, r_data)
	_reset_sub_region_cursor()

## Mercator-converts one source ring, accumulating the region's pick arrays and bounds/centre
## inputs. Ring-level so a heavy region can span frames.
func _append_subnational_mercator_ring(code: String, raw_poly: PackedVector2Array) -> void:
	var split_list := _split_at_meridian(raw_poly, code)
	for sub_poly: PackedVector2Array in split_list:
		if sub_poly.size() < 3:
			continue
		var conv := _convert_poly_to_mercator(sub_poly)
		var poly_min_lon: float = conv["min_lon"]
		var poly_max_lon: float = conv["max_lon"]
		if poly_min_lon < _sub_pending_min_lon: _sub_pending_min_lon = poly_min_lon
		if poly_max_lon > _sub_pending_max_lon: _sub_pending_max_lon = poly_max_lon
		var merc: PackedVector2Array = conv["merc"]
		if merc.size() < 3:
			continue
		var b: Rect2 = conv["bounds"]
		if b.size.x < 0.01 or b.size.y < 0.01:
			continue
		if not _sub_pending_has_total:
			_sub_pending_total = b
			_sub_pending_has_total = true
		else:
			_sub_pending_total = _sub_pending_total.merge(b)
		_sub_pending_merc.append(merc)
		var closed := PackedVector2Array(merc)
		closed.append(merc[0])
		_sub_pending_closed.append(closed)
		_sub_pending_bounds.append(b)

## Computes the region's edge-wrap copies from its finished rings and switches the cursor to
## ribbon emission.
func _begin_subnational_ribbons() -> void:
	var wrap_offsets: Array = [0.0]
	if _sub_pending_min_lon < -WRAP_BAND_LON:
		wrap_offsets.append(WORLD_WIDTH)
	if _sub_pending_max_lon > WRAP_BAND_LON:
		wrap_offsets.append(-WORLD_WIDTH)
	_sub_pending_wrap_offsets = wrap_offsets
	_sub_ribbons_started = true

## Commits one region's Mercator pick/render caches and registers it under its parent country.
func _commit_subnational_region(code: String, r_data: Dictionary) -> void:
	sub_merc_polys[code] = _sub_pending_merc
	sub_merc_closed[code] = _sub_pending_closed
	sub_merc_bounds[code] = _sub_pending_bounds
	_sub_total_bounds[code] = _sub_pending_total
	var center_ll: Vector2 = r_data["center_2d"]
	sub_merc_center[code] = lon_lat_to_mercator(center_ll.x, center_ll.y)
	_sub_wrap_offsets[code] = _sub_pending_wrap_offsets
	# Spatial index for the text overlay: only buckets near the viewport are walked per redraw.
	var label_key := _chunk_key(sub_merc_center[code], SUBNATIONAL_BORDER_CHUNK_SIZE)
	if not _sub_label_chunks.has(label_key):
		_sub_label_chunks[label_key] = []
	_sub_label_chunks[label_key].append(code)

	var parent_code: String = r_data.get("parent_country", "")
	if parent_code != "":
		if not sub_by_parent.has(parent_code):
			sub_by_parent[parent_code] = []
		sub_by_parent[parent_code].append(code)

## Rebuilds the parent-country -> region pick index from the committed region caches. Region
## polygons do not depend on country ownership, so a split/merge/conquest only re-indexes this
## cheap dictionary (one pass over the committed set) instead of restreaming the geometry.
func _reindex_sub_by_parent() -> void:
	sub_by_parent.clear()
	for code: String in sub_merc_polys.keys():
		var r_data: Dictionary = GameState.subnational_regions.get(code, {})
		var parent_code: String = String(r_data.get("parent_country", ""))
		if parent_code == "":
			continue
		if not sub_by_parent.has(parent_code):
			sub_by_parent[parent_code] = []
		sub_by_parent[parent_code].append(code)

func _finalize_subnational_mesh() -> void:
	_clear_chunk_instances(_sub_border_chunks)
	_sub_chunk_keys.clear()
	for key: Vector2i in _sub_chunk_accum.keys():
		var data: Dictionary = _sub_chunk_accum[key]
		var chunk_indices: PackedInt32Array = data["indices"]
		if chunk_indices.is_empty():
			continue
		var mi := _create_chunk_mesh_instance(data, _sub_border_mat,
			"SubBorder_%d_%d" % [key.x, key.y])
		_sub_borders_mesh_instance.add_child(mi)
		_sub_border_chunks[key] = mi
		_sub_chunk_keys.append(key)
	_sub_chunk_accum.clear()
	_sub_borders_mesh_instance.mesh = null
	# A finished build must never stay hidden: visibility otherwise changes only on a zoom
	# change (_update_zoom_shader_uniforms), so a still camera let a completed build render
	# nothing until the next zoom/hover (alpha.48). The chunk children are then culled by
	# the next visibility pass, which this calls directly.
	_apply_border_visibility(camera_2d.zoom.x if camera_2d != null else 1.0)

func _convert_poly_to_mercator(sub_poly: PackedVector2Array) -> Dictionary:
	var merc := PackedVector2Array()
	var min_lon := 999.0
	var max_lon := -999.0
	var min_x := 1e12
	var max_x := -1e12
	var min_y := 1e12
	var max_y := -1e12
	var last_pt := Vector2(1e12, 1e12)
	var has_last := false
	const RAD_TO_DEG_SCALE: float = -WORLD_SCALE * (180.0 / PI)
	const HALF_DEG_TO_RAD: float = PI / 360.0

	for pt in sub_poly:
		if pt.x < min_lon: min_lon = pt.x
		if pt.x > max_lon: max_lon = pt.x
		var clamped_lat := clampf(pt.y, -MERCATOR_MAX_LAT, MERCATOR_MAX_LAT)
		var m := Vector2(pt.x * WORLD_SCALE, log(tan(PI * 0.25 + clamped_lat * HALF_DEG_TO_RAD)) * RAD_TO_DEG_SCALE)
		if has_last and last_pt.distance_squared_to(m) <= 0.0001:
			continue
		merc.append(m)
		last_pt = m
		has_last = true
		if m.x < min_x: min_x = m.x
		if m.x > max_x: max_x = m.x
		if m.y < min_y: min_y = m.y
		if m.y > max_y: max_y = m.y

	if merc.size() >= 2 and merc[0].distance_squared_to(merc[merc.size() - 1]) <= 0.0001:
		merc.remove_at(merc.size() - 1)

	return {
		"merc": merc,
		"bounds": Rect2(min_x, min_y, max_x - min_x, max_y - min_y) if merc.size() >= 3 else Rect2(),
		"min_lon": min_lon,
		"max_lon": max_lon
	}

func enter_mode(center_lon_lat: Vector2, initial_zoom: float = 1.6, start_zoom: float = -1.0, handoff_zoom: float = MIN_ZOOM + 0.008, cursor_screen_pos: Vector2 = Vector2(-1.0, -1.0)) -> void:
	process_mode = Node.PROCESS_MODE_INHERIT
	_ensure_geometry_built()

	is_active = true
	_transitioning_out = false
	_entry_handoff_zoom = clampf(handoff_zoom, MIN_ZOOM + 0.008, MAX_ZOOM * 0.5)
	visible = true
	_overlay_layer.visible = true
	set_process(true)
	set_process_unhandled_input(true)

	var merc := lon_lat_to_mercator(center_lon_lat.x, center_lon_lat.y)
	var start_pos := Vector2(merc.x, clampf(merc.y, -15500.0, 15500.0))
	var init_z := clampf(initial_zoom if start_zoom <= 0.0 else start_zoom, MIN_ZOOM, MAX_ZOOM)
	target_pos = start_pos
	target_zoom = init_z
	if cursor_screen_pos.x >= 0.0 and cursor_screen_pos.y >= 0.0 and initial_zoom > init_z:
		_zoom_at_screen_pos(cursor_screen_pos, initial_zoom)
	else:
		target_zoom = clampf(initial_zoom, MIN_ZOOM, MAX_ZOOM)

	camera_2d.position = start_pos
	camera_2d.zoom = Vector2(init_z, init_z)
	camera_2d.enabled = true
	camera_2d.make_current()

	_dragging = false
	_exit_scroll_cooldown = 0.22
	_last_hover_world = Vector2(1e9, 1e9)
	_last_grid_zoom = -1.0
	_last_grid_rect = Rect2()
	_last_border_zoom = -1.0
	_last_overlay_zoom = -1.0
	_last_chunk_zoom = -1.0
	_last_chunk_view_rect = Rect2()
	_colors_dirty = true
	_grid_dirty = true
	_highlights_dirty = true

	_refresh_colors()
	_update_zoom_shader_uniforms(init_z)
	_update_low_zoom_region_overlay(init_z)
	_static_borders_node.queue_redraw()
	_sync_highlight_meshes(init_z)
	_highlight_node.queue_redraw()
	_combat_node.queue_redraw()
	if _overlay_control:
		_overlay_control.queue_redraw()

func set_transition_alpha(a: float) -> void:
	var alpha := clampf(a, 0.0, 1.0)
	modulate.a = alpha
	if _overlay_control:
		_overlay_control.modulate.a = alpha
	if _ocean_layer:
		_ocean_layer.visible = is_active and alpha >= 0.999

func begin_exit_fade() -> Vector2:
	var center_ll := mercator_to_lon_lat(camera_2d.position)
	_transitioning_out = true
	_dragging = false
	set_process_unhandled_input(false)
	if _ocean_layer:
		_ocean_layer.visible = false
	return center_ll

func exit_mode() -> Vector2:
	var center_ll := mercator_to_lon_lat(camera_2d.position)
	is_active = false
	_transitioning_out = false
	_dragging = false
	visible = false
	if _ocean_layer:
		_ocean_layer.visible = false
	_overlay_layer.visible = false
	modulate.a = 1.0
	if _overlay_control:
		_overlay_control.modulate.a = 1.0
	camera_2d.enabled = false
	set_process(false)
	set_process_unhandled_input(false)
	if _country_stream_active or _assembly_active:
		# Let an in-flight country build finish in the background; it restores DISABLED
		# itself when it completes (is_active is already false here).
		process_mode = Node.PROCESS_MODE_INHERIT
		set_process(true)
	else:
		process_mode = Node.PROCESS_MODE_DISABLED
	return center_ll

func focus_on_lon_lat(lon: float, lat: float) -> void:
	var merc := lon_lat_to_mercator(lon, lat)
	target_pos = Vector2(merc.x, clampf(merc.y, -15500.0, 15500.0))

func mark_state_dirty() -> void:
	_colors_dirty = true
	_highlights_dirty = true
	if is_active and _overlay_control:
		_overlay_control.queue_redraw()

func mark_highlights_dirty() -> void:
	_colors_dirty = true
	_highlights_dirty = true

## Regions HUD toggle: keep showing the player's regions when the full subnational layer is
## LOD-hidden. Safe to call at any time; only active in the 2D Plan.
func set_show_owned_regions_at_low_zoom(enabled: bool) -> void:
	show_owned_regions_at_low_zoom = enabled
	if is_active and camera_2d != null:
		_update_low_zoom_region_overlay(camera_2d.zoom.x)

## Shift+click pin toggle for a foreign country's low-zoom regions. Returns the new pinned state.
func toggle_pinned_region_country(code: String) -> bool:
	if code == "" or not GameState.countries.has(code):
		return false
	if _pinned_region_countries.has(code):
		_pinned_region_countries.erase(code)
	else:
		_pinned_region_countries[code] = true
	if is_active and camera_2d != null:
		_update_low_zoom_region_overlay(camera_2d.zoom.x)
	return _pinned_region_countries.has(code)

func get_center_lon_lat() -> Vector2:
	if camera_2d:
		return mercator_to_lon_lat(camera_2d.position)
	return Vector2.ZERO

func _process(delta: float) -> void:
	if _country_stream_active:
		_process_country_stream()
	if _assembly_active:
		_process_assembly_step()
	if not is_active:
		return

	if _transitioning_out:
		# Keep the fading 2D overlay lockstep-aligned with the live 3D globe camera
		if _main_node and _main_node.has_method("_get_3d_camera_lon_lat") and _main_node.has_method("_3d_dist_to_2d_zoom"):
			var cam_ll: Vector2 = _main_node._get_3d_camera_lon_lat()
			var merc := lon_lat_to_mercator(cam_ll.x, cam_ll.y)
			camera_2d.position = Vector2(merc.x, clampf(merc.y, -15500.0, 15500.0))
			var cam_dist: float = _main_node.camera_controller.camera.position.z
			var sync_z: float = clampf(_main_node._3d_dist_to_2d_zoom(cam_dist, cam_ll.y), MIN_ZOOM, MAX_ZOOM)
			camera_2d.zoom = Vector2(sync_z, sync_z)
			_update_zoom_shader_uniforms(sync_z)
			if _overlay_control:
				_overlay_control.queue_redraw()
		return

	# Drive the chunked subnational border build (streams across frames instead of one
	# ~1.1-1.6 s freeze — RENDER_PROFILE.md source 2). No-op unless a build is in progress.
	if _sub_building:
		_sub_process_chunk()

	if _exit_scroll_cooldown > 0.0:
		_exit_scroll_cooldown = maxf(0.0, _exit_scroll_cooldown - delta)

	# Keyboard panning (WASD / Arrow keys) when no modal blocks input
	if not _is_modal_blocking():
		var pan_dir := Vector2.ZERO
		if Input.is_key_pressed(KEY_A) or Input.is_key_pressed(KEY_LEFT):
			pan_dir.x -= 1.0
		if Input.is_key_pressed(KEY_D) or Input.is_key_pressed(KEY_RIGHT):
			pan_dir.x += 1.0
		if Input.is_key_pressed(KEY_W) or Input.is_key_pressed(KEY_UP):
			pan_dir.y -= 1.0
		if Input.is_key_pressed(KEY_S) or Input.is_key_pressed(KEY_DOWN):
			pan_dir.y += 1.0
		if pan_dir != Vector2.ZERO:
			target_pos += pan_dir.normalized() * (PAN_KEY_SPEED / maxf(0.05, camera_2d.zoom.x)) * delta

	# Horizontal wrap around +-18000 (keeps target_pos and camera_2d.position in sync)
	if target_pos.x > HALF_WORLD_WIDTH:
		target_pos.x -= WORLD_WIDTH
		camera_2d.position.x -= WORLD_WIDTH
	elif target_pos.x < -HALF_WORLD_WIDTH:
		target_pos.x += WORLD_WIDTH
		camera_2d.position.x += WORLD_WIDTH
	target_pos.y = clampf(target_pos.y, -15500.0, 15500.0)

	# Smooth camera damping
	var weight := 1.0 - exp(-14.0 * delta)
	camera_2d.position = camera_2d.position.lerp(target_pos, weight)
	var cur_z := lerpf(camera_2d.zoom.x, target_zoom, weight)
	camera_2d.zoom = Vector2(cur_z, cur_z)

	# Check if show_subdivisions changed (driven by 2D Plan entry/exit now, no HUD toggle)
	var cur_show_sub: bool = _map_2d != null and bool(_map_2d.get("show_subdivisions"))
	if cur_show_sub != _last_show_subdivisions:
		_last_show_subdivisions = cur_show_sub
		_last_border_zoom = -1.0
		_highlights_dirty = true

	# Tick & refresh batched palette texture (updates all 201 country colors in 1 GPU texture upload)
	if _map_2d and not _map_2d.active_flashes.is_empty():
		var expired_flashes: Array = []
		for f_code: String in _map_2d.active_flashes.keys():
			var flash: Dictionary = _map_2d.active_flashes[f_code]
			flash["timer"] -= delta
			if flash["timer"] <= 0.0:
				expired_flashes.append(f_code)
		for f_code: String in expired_flashes:
			_map_2d.active_flashes.erase(f_code)
		_colors_dirty = true
	if _colors_dirty:
		_refresh_colors()
		_colors_dirty = false

	# Update border shader uniforms with zero CPU redraws on zoom/pan!
	if absf(cur_z - _last_border_zoom) / maxf(0.01, _last_border_zoom) >= 0.005 or _last_border_zoom < 0.0:
		_last_border_zoom = cur_z
		_update_zoom_shader_uniforms(cur_z)

	# Viewport chunk culling of the batched border meshes (see *_BORDER_CHUNK_SIZE). No-op
	# on a still camera: the last cull rect/zoom comparison short-circuits.
	_update_border_chunk_visibility()

	# Owned/pinned country regions when the full subnational layer is LOD-hidden. Recomputes the
	# owned set each frame (cheap) so conquests and the build hub need no extra wiring.
	_update_low_zoom_region_overlay(cur_z)

	# Only redraw culled lat/lon graticule when camera pans out of cached rect or zoom crosses threshold
	var view_rect := _get_visible_world_rect(120.0)
	var zoom_rel_diff := absf(cur_z - _last_grid_zoom) / maxf(0.01, _last_grid_zoom)
	if _grid_dirty or _last_grid_zoom < 0.0 or zoom_rel_diff >= 0.08 or not _last_grid_rect.encloses(view_rect):
		_last_grid_zoom = cur_z
		_last_grid_rect = _get_visible_world_rect(800.0)
		_grid_dirty = false
		_static_borders_node.queue_redraw()

	if _highlights_dirty:
		_highlights_dirty = false
		_sync_highlight_meshes(cur_z)
		_highlight_node.queue_redraw()

	# Combat layer updates border pool & arrows only when active operations exist
	if _game_rules and not _game_rules.active_operations.is_empty():
		_combat_node.set_meta("_had_ops", true)
		_combat_node.queue_redraw()
	elif _combat_node.get_meta("_had_ops", false):
		_combat_node.set_meta("_had_ops", false)
		for mi in _combat_border_pool:
			mi.visible = false
		_combat_node.queue_redraw()

	# Screen-space text overlay updates when the camera moved/zoomed enough to matter.
	# Sub-pixel redraws only burn CPU: the overlay `_draw()` re-checks all visible labels.
	var overlay_px_moved := camera_2d.position.distance_to(_last_overlay_pos) * cur_z
	var overlay_zoom_rel := absf(cur_z - _last_overlay_zoom) / maxf(0.01, _last_overlay_zoom)
	if _last_overlay_zoom < 0.0 \
		or overlay_px_moved > OVERLAY_REDRAW_MIN_PX \
		or overlay_zoom_rel > OVERLAY_REDRAW_ZOOM_REL:
		_last_overlay_zoom = cur_z
		_last_overlay_pos = camera_2d.position
		if _overlay_control:
			_overlay_control.queue_redraw()

func _update_zoom_shader_uniforms(zoom: float) -> void:
	var inv_z := 1.0 / maxf(0.01, zoom)
	_country_border_mat.set_shader_parameter("half_width_world", 0.70 * inv_z)

	var show_sub := _map_2d != null and bool(_map_2d.get("show_subdivisions"))
	var sub_alpha := 0.74 if show_sub else 0.0
	if show_sub:
		# Build even when the LOD gate currently hides the mesh, so zooming in is instant.
		_ensure_subnational_built()
		_sub_border_mat.set_shader_parameter("half_width_world", 0.78 * inv_z)
		_sub_border_mat.set_shader_parameter("line_color", Color(0.12, 0.15, 0.21, sub_alpha))

	_hover_sub_border_mat.set_shader_parameter("half_width_world", 1.35 * inv_z)
	_hover_border_mat.set_shader_parameter("half_width_world", 1.75 * inv_z)
	_select_border_mat.set_shader_parameter("half_width_world", 2.40 * inv_z)
	_low_zoom_region_mat.set_shader_parameter("half_width_world", 1.0 * inv_z)
	_apply_border_visibility(zoom)

func _unhandled_input(event: InputEvent) -> void:
	if not is_active:
		return

	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_RIGHT or mb.button_index == MOUSE_BUTTON_MIDDLE:
			_dragging = mb.pressed
			get_viewport().set_input_as_handled()
		elif mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			_zoom_at_screen_pos(mb.position, target_zoom * ZOOM_FACTOR)
			get_viewport().set_input_as_handled()
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			# Auto-return to the 3D globe only when the Auto radio is enabled; otherwise just zoom out
			if GameState.auto_2d_on_scroll and target_zoom <= _entry_handoff_zoom and _exit_scroll_cooldown <= 0.0:
				exit_to_3d_requested.emit(mercator_to_lon_lat(camera_2d.position))
			else:
				_zoom_at_screen_pos(mb.position, target_zoom / ZOOM_FACTOR)
			get_viewport().set_input_as_handled()
		elif mb.button_index == MOUSE_BUTTON_LEFT and mb.pressed and not _dragging:
			var world_pos := _screen_to_world(mb.position)
			var c_code := get_country_at_mercator(world_pos)
			# Shift+click pins/unpins a country's regions in the zoomed-out overlay.
			if mb.shift_pressed and c_code != "":
				var pinned := toggle_pinned_region_country(c_code)
				var hud_node = _main_node.get("hud") if _main_node != null else null
				if hud_node != null and hud_node.has_method("set_status_text"):
					var cname := String(GameState.countries.get(c_code, {}).get("name", c_code))
					hud_node.set_status_text(
						("Regions pinned: " if pinned else "Regions unpinned: ") + cname)
				get_viewport().set_input_as_handled()
				return
			if _main_node and _main_node.has_method("select_country"):
				# When subdivision borders are on, target the clicked subnational region for building
				var click_sub_code := ""
				var click_show_sub: bool = _map_2d != null and bool(_map_2d.get("show_subdivisions"))
				if click_show_sub:
					click_sub_code = get_subnational_at_mercator(world_pos, c_code)
				_main_node.select_country(c_code, click_sub_code)
				_colors_dirty = true
				_highlights_dirty = true
				if _overlay_control:
					_overlay_control.queue_redraw()
			get_viewport().set_input_as_handled()

	elif event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		if _dragging:
			var inv_z := 1.0 / maxf(0.01, camera_2d.zoom.x)
			target_pos -= mm.relative * inv_z
			get_viewport().set_input_as_handled()
			return

		var world_pos := _screen_to_world(mm.position)
		if world_pos.distance_squared_to(_last_hover_world) < pow(1.5 / maxf(0.05, camera_2d.zoom.x), 2):
			return
		_last_hover_world = world_pos

		var c_code := get_country_at_mercator(world_pos)
		var show_sub: bool = _map_2d != null and bool(_map_2d.get("show_subdivisions"))
		var sub_code := get_subnational_at_mercator(world_pos, c_code) if show_sub else ""

		if c_code != _last_hover_country or sub_code != _last_hover_sub:
			_last_hover_country = c_code
			_last_hover_sub = sub_code
			if _main_node:
				_main_node.last_hovered_country = c_code
			if _map_2d:
				_map_2d.hovered_country_id = c_code
				_map_2d.hovered_subnational_id = sub_code
			_colors_dirty = true
			_highlights_dirty = true
			if _overlay_control:
				_overlay_control.queue_redraw()
			if _main_node and _main_node.has_method("update_hud"):
				_main_node.update_hud()

func _zoom_at_screen_pos(screen_pos: Vector2, new_zoom_raw: float) -> void:
	var new_zoom := clampf(new_zoom_raw, MIN_ZOOM, MAX_ZOOM)
	if is_equal_approx(new_zoom, target_zoom):
		return
	var vp_size := get_viewport().get_visible_rect().size
	var offset_from_center := screen_pos - vp_size * 0.5
	var world_before := target_pos + offset_from_center / target_zoom
	target_zoom = new_zoom
	var world_after := target_pos + offset_from_center / target_zoom
	target_pos += (world_before - world_after)
	target_pos.y = clampf(target_pos.y, -15500.0, 15500.0)

func _screen_to_world(screen_pos: Vector2) -> Vector2:
	var vp_size := get_viewport().get_visible_rect().size
	return camera_2d.position + (screen_pos - vp_size * 0.5) / maxf(0.01, camera_2d.zoom.x)

func _world_to_screen(world_pos: Vector2) -> Vector2:
	var vp_size := get_viewport().get_visible_rect().size
	return (world_pos - camera_2d.position) * camera_2d.zoom.x + vp_size * 0.5

func _get_visible_world_rect(pad: float = 200.0) -> Rect2:
	var vp_size := get_viewport().get_visible_rect().size
	var half_ext := (vp_size * 0.5) / maxf(0.01, camera_2d.zoom.x) + Vector2(pad, pad)
	return Rect2(camera_2d.position - half_ext, half_ext * 2.0)

func _point_in_country(wrapped: Vector2, code: String) -> bool:
	var total_b: Rect2 = _country_total_bounds.get(code, Rect2())
	if not total_b.has_point(wrapped):
		return false
	var b_list: Array = country_merc_bounds[code]
	var p_list: Array = country_merc_polys[code]
	for i in range(p_list.size()):
		if b_list[i].has_point(wrapped) and Geometry2D.is_point_in_polygon(wrapped, p_list[i]):
			return true
	return false

func _point_in_sub(wrapped: Vector2, code: String) -> bool:
	var total_b: Rect2 = _sub_total_bounds.get(code, Rect2())
	if not total_b.has_point(wrapped):
		return false
	var b_list: Array = sub_merc_bounds[code]
	var p_list: Array = sub_merc_polys[code]
	for i in range(p_list.size()):
		if b_list[i].has_point(wrapped) and Geometry2D.is_point_in_polygon(wrapped, p_list[i]):
			return true
	return false

func get_country_at_mercator(world_pos: Vector2) -> String:
	var wrapped := Vector2(wrapf(world_pos.x + HALF_WORLD_WIDTH, 0.0, WORLD_WIDTH) - HALF_WORLD_WIDTH, world_pos.y)
	if _last_pick_country != "" and country_merc_polys.has(_last_pick_country):
		if _point_in_country(wrapped, _last_pick_country):
			return _last_pick_country
	for code: String in country_merc_polys.keys():
		if code == _last_pick_country:
			continue
		if _point_in_country(wrapped, code):
			_last_pick_country = code
			return code
	_last_pick_country = ""
	return ""

func get_subnational_at_mercator(world_pos: Vector2, parent_hint: String = "") -> String:
	_ensure_subnational_built()
	var wrapped := Vector2(wrapf(world_pos.x + HALF_WORLD_WIDTH, 0.0, WORLD_WIDTH) - HALF_WORLD_WIDTH, world_pos.y)
	if _last_pick_sub != "" and sub_merc_polys.has(_last_pick_sub):
		if _point_in_sub(wrapped, _last_pick_sub):
			return _last_pick_sub
	var hint_code := parent_hint
	if hint_code == "":
		hint_code = get_country_at_mercator(world_pos)
	if hint_code != "" and sub_by_parent.has(hint_code):
		for code: String in sub_by_parent[hint_code]:
			if code == _last_pick_sub:
				continue
			if _point_in_sub(wrapped, code):
				_last_pick_sub = code
				return code
	for code: String in sub_merc_polys.keys():
		if code == _last_pick_sub:
			continue
		if _point_in_sub(wrapped, code):
			_last_pick_sub = code
			return code
	_last_pick_sub = ""
	return ""

func _refresh_colors() -> void:
	if _country_palette_ids.is_empty():
		return
	var use_fow := GameState.current_phase == "playing" or GameState.current_phase == "waiting_for_first_move"
	var visible_dict := {}
	if use_fow and _game_rules and _game_rules.has_method("get_visible_countries"):
		visible_dict = _game_rules.get_visible_countries(MultiplayerManager.local_faction)

	var hovered_c: String = str(_map_2d.get("hovered_country_id")) if _map_2d else _last_hover_country
	var selected_list: Array = _map_2d.get("selected_countries_ids") if _map_2d else []

	for code: String in _country_palette_ids.keys():
		var c_data: Dictionary = GameState.countries[code]
		var faction_id: String = c_data["owner"]
		var faction: Dictionary = GameState.FACTIONS.get(faction_id, GameState.FACTIONS["neutral"])
		var col: Color = faction["color"]

		if not visible_dict.is_empty() and not visible_dict.has(code):
			col = col.lerp(Color(0.05, 0.07, 0.12), 0.62)

		if selected_list.has(code):
			col = col.lightened(0.30)
		elif code == hovered_c:
			col = col.lightened(0.15)

		if _map_2d and _map_2d.active_flashes.has(code):
			var flash: Dictionary = _map_2d.active_flashes[code]
			var alpha: float = clampf(flash["timer"] / maxf(0.01, flash["max_duration"]), 0.0, 1.0)
			col = col.lerp(flash["color"], alpha * 0.6)

		var pid: int = _country_palette_ids[code]
		_palette_image.set_pixel(pid, 0, col)

	_palette_tex.update(_palette_image)

func _draw_static_borders() -> void:
	if not is_active or not camera_2d:
		return

	var zoom := maxf(0.01, camera_2d.zoom.x)
	var draw_rect := _last_grid_rect if _last_grid_rect.size.x > 0.0 else _get_visible_world_rect(800.0)

	# Culled world lat/lon graticule (only lines intersecting padded viewport)
	var grid_step := 15.0
	if zoom >= 4.0:
		grid_step = 2.0
	elif zoom >= 1.4:
		grid_step = 5.0
	var grid_color := Color(0.16, 0.25, 0.38, 0.22)
	var grid_w := 1.0 / zoom
	var abs_max_y := lon_lat_to_mercator(0.0, -82.0).y
	var abs_min_y := lon_lat_to_mercator(0.0, 82.0).y
	var draw_min_y := maxf(abs_min_y, draw_rect.position.y)
	var draw_max_y := minf(abs_max_y, draw_rect.end.y)
	var draw_min_x := maxf(-300.0 * WORLD_SCALE, draw_rect.position.x)
	var draw_max_x := minf(300.0 * WORLD_SCALE, draw_rect.end.x)

	if draw_max_y > draw_min_y and draw_max_x > draw_min_x:
		var start_lon := floorf(draw_min_x / (WORLD_SCALE * grid_step)) * grid_step
		var end_lon := ceilf(draw_max_x / (WORLD_SCALE * grid_step)) * grid_step
		var lon_g := clampf(start_lon, -300.0, 300.0)
		while lon_g <= end_lon and lon_g <= 300.0:
			var gx := lon_g * WORLD_SCALE
			_static_borders_node.draw_line(Vector2(gx, draw_min_y), Vector2(gx, draw_max_y), grid_color, grid_w)
			lon_g += grid_step

		var lat_g := -75.0
		while lat_g <= 80.0:
			var gy := lon_lat_to_mercator(0.0, lat_g).y
			if gy >= draw_min_y and gy <= draw_max_y:
				_static_borders_node.draw_line(Vector2(draw_min_x, gy), Vector2(draw_max_x, gy), grid_color, grid_w)
			lat_g += grid_step

func _sync_highlight_meshes(zoom: float) -> void:
	var sub_visible := _map_2d != null and bool(_map_2d.get("show_subdivisions")) \
		and zoom >= SUBNATIONAL_MIN_VISIBLE_ZOOM
	var hovered_sub: String = str(_map_2d.get("hovered_subnational_id")) if _map_2d else _last_hover_sub
	if hovered_sub != "" and sub_merc_closed.has(hovered_sub) and sub_visible:
		_hover_sub_border_mi.mesh = _get_or_build_sub_border_mesh(hovered_sub)
		_hover_sub_border_mi.visible = _hover_sub_border_mi.mesh != null
	else:
		_hover_sub_border_mi.visible = false

	var hovered_c: String = str(_map_2d.get("hovered_country_id")) if _map_2d else _last_hover_country
	var selected_list: Array = _map_2d.get("selected_countries_ids") if _map_2d else []

	if hovered_c != "" and country_merc_closed.has(hovered_c) and not selected_list.has(hovered_c):
		_hover_border_mi.mesh = _get_or_build_country_border_mesh(hovered_c)
		_hover_border_mi.visible = _hover_border_mi.mesh != null
	else:
		_hover_border_mi.visible = false

	var sel_idx: int = 0
	for sel_code: String in selected_list:
		if sel_code != "" and country_merc_closed.has(sel_code):
			var mi := _get_select_border_mi(sel_idx)
			mi.mesh = _get_or_build_country_border_mesh(sel_code)
			mi.visible = mi.mesh != null
			sel_idx += 1
	for i in range(sel_idx, _select_border_pool.size()):
		_select_border_pool[i].visible = false

func _get_select_border_mi(idx: int) -> MeshInstance2D:
	while _select_border_pool.size() <= idx:
		var mi := MeshInstance2D.new()
		mi.name = "SelectBorder_%d" % _select_border_pool.size()
		mi.material = _select_border_mat
		mi.visible = false
		_highlights_root.add_child(mi)
		_select_border_pool.append(mi)
	return _select_border_pool[idx]

func _get_combat_border_mi(idx: int) -> MeshInstance2D:
	while _combat_border_pool.size() <= idx:
		var mi := MeshInstance2D.new()
		mi.name = "CombatBorder_%d" % _combat_border_pool.size()
		mi.material = _create_border_material(1.5, Color.WHITE)
		mi.visible = false
		_combat_root.add_child(mi)
		_combat_border_pool.append(mi)
	return _combat_border_pool[idx]

func _get_or_build_country_border_mesh(code: String) -> ArrayMesh:
	if _country_border_meshes.has(code):
		return _country_border_meshes[code]
	var mesh := _build_single_border_mesh(country_merc_closed.get(code, []), _country_wrap_offsets.get(code, [0.0]))
	_country_border_meshes[code] = mesh
	return mesh

func _get_or_build_sub_border_mesh(code: String) -> ArrayMesh:
	if _sub_border_meshes.has(code):
		return _sub_border_meshes[code]
	var mesh := _build_single_border_mesh(sub_merc_closed.get(code, []), _sub_wrap_offsets.get(code, [0.0]))
	_sub_border_meshes[code] = mesh
	return mesh

func _build_single_border_mesh(closed_list: Array, offsets: Array) -> ArrayMesh:
	var verts := PackedVector2Array()
	var uvs := PackedVector2Array()
	var cols := PackedColorArray()
	var indices := PackedInt32Array()
	for offset_x: float in offsets:
		for cp: PackedVector2Array in closed_list:
			_append_ribbon_polyline(cp, offset_x, verts, uvs, cols, indices)
	if verts.size() < 3 or indices.is_empty():
		return null
	var mesh := ArrayMesh.new()
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_COLOR] = cols
	arrays[Mesh.ARRAY_INDEX] = indices
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

func _get_sub_tris(code: String) -> Array:
	if _sub_tri_cache.has(code):
		return _sub_tri_cache[code]
	var list: Array = []
	for poly: PackedVector2Array in sub_merc_polys.get(code, []):
		var tris := Geometry2D.triangulate_polygon(poly)
		if not tris.is_empty():
			list.append({ "verts": poly, "tris": tris })
	_sub_tri_cache[code] = list
	return list

func _draw_highlights() -> void:
	if not is_active or not camera_2d:
		return

	var zoom := maxf(0.01, camera_2d.zoom.x)
	var sub_visible := ((_map_2d != null and bool(_map_2d.get("show_subdivisions")))
		and zoom >= SUBNATIONAL_MIN_VISIBLE_ZOOM) or zoom >= 1.5

	# Draw translucent hovered subnational fill via cached triangulated arrays
	var hovered_sub: String = str(_map_2d.get("hovered_subnational_id")) if _map_2d else _last_hover_sub
	if hovered_sub != "" and sub_merc_polys.has(hovered_sub) and sub_visible:
		var tri_list := _get_sub_tris(hovered_sub)
		if not tri_list.is_empty():
			var ci := _highlight_node.get_canvas_item()
			var fill_colors := PackedColorArray([Color(1.0, 1.0, 1.0, 0.18)])
			for offset_x: float in _sub_wrap_offsets.get(hovered_sub, [0.0]):
				_highlight_node.draw_set_transform(Vector2(offset_x, 0.0), 0.0, Vector2.ONE)
				for item: Dictionary in tri_list:
					RenderingServer.canvas_item_add_triangle_array(ci, item["tris"], item["verts"], fill_colors)
			_highlight_node.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

func _draw_combat() -> void:
	if not is_active or not camera_2d:
		return
	if not _game_rules or _game_rules.active_operations.is_empty():
		return

	var zoom := maxf(0.01, camera_2d.zoom.x)
	var inv_z := 1.0 / zoom
	var view_rect := _get_visible_world_rect(400.0)
	var pulse := 0.5 + 0.5 * sin(Time.get_ticks_msec() * 0.008)

	var combat_idx: int = 0
	for op: Dictionary in _game_rules.active_operations:
		if op.get("canceled", false):
			continue
		var tgt_code: String = op["target_code"]
		if not country_merc_center.has(tgt_code):
			continue
		var faction: Dictionary = GameState.FACTIONS.get(op["attacker_faction"], GameState.FACTIONS["neutral"])
		var f_col: Color = faction["color"]
		var is_staged: bool = op.get("is_staged", false)
		var ratio := 1.0 if is_staged else clampf(op["progress"] / maxf(0.01, op["duration"]), 0.0, 1.0)
		var tgt_pos: Vector2 = country_merc_center[tgt_code]

		var border_mesh := _get_or_build_country_border_mesh(tgt_code)
		if border_mesh:
			var mi := _get_combat_border_mi(combat_idx)
			mi.mesh = border_mesh
			var c_mat := mi.material as ShaderMaterial
			c_mat.set_shader_parameter("half_width_world", 1.5 * inv_z)
			c_mat.set_shader_parameter("line_color", Color(f_col.r, f_col.g, f_col.b, 0.4 + 0.6 * pulse))
			mi.visible = true
			combat_idx += 1

		for src: Dictionary in op["sources"]:
			var src_code: String = src["code"]
			if not country_merc_center.has(src_code):
				continue
			var src_pos: Vector2 = country_merc_center[src_code]
			var end_pos := tgt_pos
			var dx := end_pos.x - src_pos.x
			if dx > HALF_WORLD_WIDTH:
				end_pos.x -= WORLD_WIDTH
			elif dx < -HALF_WORLD_WIDTH:
				end_pos.x += WORLD_WIDTH

			var cur_tip := src_pos.lerp(end_pos, ratio)
			var dir := (end_pos - src_pos).normalized()
			var arrow_col := f_col
			if is_staged:
				arrow_col.a = 0.45

			for wrap_shift: float in [-WORLD_WIDTH, 0.0, WORLD_WIDTH]:
				var p0 := src_pos + Vector2(wrap_shift, 0.0)
				var p1 := cur_tip + Vector2(wrap_shift, 0.0)
				if not view_rect.intersects(Rect2(p0, Vector2.ZERO).expand(p1)):
					continue
				_combat_node.draw_line(p0, p1, arrow_col, 3.5 * inv_z, false)
				if ratio > 0.08:
					var head_len := 14.0 * inv_z
					var perp := Vector2(-dir.y, dir.x)
					var tri := PackedVector2Array([
						p1 + dir * (head_len * 0.4),
						p1 - dir * head_len + perp * (head_len * 0.55),
						p1 - dir * head_len - perp * (head_len * 0.55)
					])
					_combat_node.draw_colored_polygon(tri, arrow_col)

	for i in range(combat_idx, _combat_border_pool.size()):
		_combat_border_pool[i].visible = false

func _is_modal_blocking() -> bool:
	if not _main_node:
		return false
	if _main_node.settings_panel and _main_node.settings_panel.visible:
		return true
	if _main_node.save_load_dialog and _main_node.save_load_dialog.visible:
		return true
	return false

func _split_at_meridian(poly: PackedVector2Array, code: String) -> Array:
	if _map_2d and _map_2d.has_method("split_polygon_at_meridian"):
		return _map_2d.split_polygon_at_meridian(poly, code)
	return [poly]

func _dedupe_consecutive(poly: PackedVector2Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for pt in poly:
		if out.is_empty() or out[out.size() - 1].distance_squared_to(pt) > 0.0001:
			out.append(pt)
	if out.size() >= 2 and out[0].distance_squared_to(out[out.size() - 1]) <= 0.0001:
		out.remove_at(out.size() - 1)
	return out

func _compute_rect(poly: PackedVector2Array) -> Rect2:
	var min_pt := poly[0]
	var max_pt := poly[0]
	for pt in poly:
		if pt.x < min_pt.x: min_pt.x = pt.x
		elif pt.x > max_pt.x: max_pt.x = pt.x
		if pt.y < min_pt.y: min_pt.y = pt.y
		elif pt.y > max_pt.y: max_pt.y = pt.y
	return Rect2(min_pt, max_pt - min_pt)

func _append_triangulated(verts: PackedVector2Array, indices: PackedInt32Array, poly: PackedVector2Array, tris: PackedInt32Array) -> void:
	var base := verts.size()
	verts.append_array(poly)
	for idx in tris:
		indices.append(base + idx)

func _append_ribbon_polyline(closed_poly: PackedVector2Array, offset_x: float, out_verts: PackedVector2Array, out_uvs: PackedVector2Array, out_cols: PackedColorArray, out_indices: PackedInt32Array) -> void:
	if closed_poly.size() < 2:
		return
	var base_v := out_verts.size()
	var c0 := Color(0.0, 0.0, 0.0, 1.0)
	var c1 := Color(0.0, 1.0, 0.0, 1.0)
	var c2 := Color(1.0, 1.0, 0.0, 1.0)
	var c3 := Color(1.0, 0.0, 0.0, 1.0)
	for i in range(closed_poly.size() - 1):
		var p0 := closed_poly[i]
		var p1 := closed_poly[i + 1]
		var seg := p1 - p0
		var len_sq := seg.length_squared()
		if len_sq < 0.0001:
			continue
		var dir_norm := seg / sqrt(len_sq)
		var q0 := Vector2(p0.x + offset_x, p0.y)
		var q1 := Vector2(p1.x + offset_x, p1.y)
		out_verts.append(q0)
		out_verts.append(q0)
		out_verts.append(q1)
		out_verts.append(q1)
		out_uvs.append(dir_norm)
		out_uvs.append(dir_norm)
		out_uvs.append(dir_norm)
		out_uvs.append(dir_norm)
		out_cols.append(c0)
		out_cols.append(c1)
		out_cols.append(c2)
		out_cols.append(c3)
		out_indices.append(base_v)
		out_indices.append(base_v + 1)
		out_indices.append(base_v + 2)
		out_indices.append(base_v)
		out_indices.append(base_v + 2)
		out_indices.append(base_v + 3)
		base_v += 4

## Chunk key of a Mercator-space point for the given cell size.
func _chunk_key(pos: Vector2, cell_size: float) -> Vector2i:
	return Vector2i(floori(pos.x / cell_size), floori(pos.y / cell_size))

## Returns (creating on first use) the packed-array bucket for one chunk.
func _chunk_bucket(accum: Dictionary, key: Vector2i) -> Dictionary:
	var bucket: Dictionary = accum.get(key, {})
	if bucket.is_empty():
		bucket = {
			"verts": PackedVector2Array(),
			"uvs": PackedVector2Array(),
			"cols": PackedColorArray(),
			"indices": PackedInt32Array(),
		}
		accum[key] = bucket
	return bucket

## Appends a cached per-country chunk into the global accumulator, rebasing its local indices.
func _append_chunk_arrays(accum: Dictionary, key: Vector2i, src: Dictionary) -> void:
	var dst := _chunk_bucket(accum, key)
	var dst_verts: PackedVector2Array = dst["verts"]
	var base: int = dst_verts.size()
	dst_verts.append_array(src["verts"])
	dst["verts"] = dst_verts
	var dst_uvs: PackedVector2Array = dst["uvs"]
	dst_uvs.append_array(src["uvs"])
	dst["uvs"] = dst_uvs
	var dst_cols: PackedColorArray = dst["cols"]
	dst_cols.append_array(src["cols"])
	dst["cols"] = dst_cols
	var src_indices: PackedInt32Array = src["indices"]
	var dst_indices: PackedInt32Array = dst["indices"]
	if base == 0:
		dst_indices.append_array(src_indices)
	else:
		for idx: int in src_indices:
			dst_indices.append(base + idx)
	dst["indices"] = dst_indices

## Emits one border polyline's segments into the chunk accumulator. The common case (a segment
## wholly inside one cell) appends to run-local packed arrays; the dictionary is touched only
## when the target chunk changes. Crossing segments are flushed and clipped at the grid lines.
func _append_ribbon_polyline_chunked(closed_poly: PackedVector2Array, offset_x: float,
		cell_size: float, accum: Dictionary) -> void:
	if closed_poly.size() < 2:
		return
	var c0 := Color(0.0, 0.0, 0.0, 1.0)
	var c1 := Color(0.0, 1.0, 0.0, 1.0)
	var c2 := Color(1.0, 1.0, 0.0, 1.0)
	var c3 := Color(1.0, 0.0, 0.0, 1.0)
	var run_key := Vector2i(2147483647, 2147483647)
	var run_verts := PackedVector2Array()
	var run_uvs := PackedVector2Array()
	var run_cols := PackedColorArray()
	var run_indices := PackedInt32Array()
	for i in range(closed_poly.size() - 1):
		var p0 := closed_poly[i]
		var p1 := closed_poly[i + 1]
		var a := Vector2(p0.x + offset_x, p0.y)
		var b := Vector2(p1.x + offset_x, p1.y)
		var seg := b - a
		var len_sq := seg.length_squared()
		if len_sq < 0.0001:
			continue
		var dir_norm := seg / sqrt(len_sq)
		var cx := floori(a.x / cell_size)
		var cy := floori(a.y / cell_size)
		if cx == floori(b.x / cell_size) and cy == floori(b.y / cell_size):
			var key := Vector2i(cx, cy)
			if key != run_key:
				_flush_chunk_run(accum, run_key, run_verts, run_uvs, run_cols, run_indices)
				run_key = key
				run_verts = PackedVector2Array()
				run_uvs = PackedVector2Array()
				run_cols = PackedColorArray()
				run_indices = PackedInt32Array()
			var base_v := run_verts.size()
			run_verts.append(a)
			run_verts.append(a)
			run_verts.append(b)
			run_verts.append(b)
			run_uvs.append(dir_norm)
			run_uvs.append(dir_norm)
			run_uvs.append(dir_norm)
			run_uvs.append(dir_norm)
			run_cols.append(c0)
			run_cols.append(c1)
			run_cols.append(c2)
			run_cols.append(c3)
			run_indices.append(base_v)
			run_indices.append(base_v + 1)
			run_indices.append(base_v + 2)
			run_indices.append(base_v)
			run_indices.append(base_v + 2)
			run_indices.append(base_v + 3)
		else:
			_flush_chunk_run(accum, run_key, run_verts, run_uvs, run_cols, run_indices)
			run_key = Vector2i(2147483647, 2147483647)
			run_verts = PackedVector2Array()
			run_uvs = PackedVector2Array()
			run_cols = PackedColorArray()
			run_indices = PackedInt32Array()
			_emit_ribbon_segment_chunked(a, b, cell_size, accum)
	_flush_chunk_run(accum, run_key, run_verts, run_uvs, run_cols, run_indices)

## Writes one run of quads (same chunk) into the chunk accumulator, rebasing its local indices.
func _flush_chunk_run(accum: Dictionary, key: Vector2i, run_verts: PackedVector2Array,
		run_uvs: PackedVector2Array, run_cols: PackedColorArray,
		run_indices: PackedInt32Array) -> void:
	if run_indices.is_empty():
		return
	var bucket := _chunk_bucket(accum, key)
	var base_v: int = (bucket["verts"] as PackedVector2Array).size()
	var all_verts: PackedVector2Array = bucket["verts"]
	all_verts.append_array(run_verts)
	bucket["verts"] = all_verts
	var all_uvs: PackedVector2Array = bucket["uvs"]
	all_uvs.append_array(run_uvs)
	bucket["uvs"] = all_uvs
	var all_cols: PackedColorArray = bucket["cols"]
	all_cols.append_array(run_cols)
	bucket["cols"] = all_cols
	var all_indices: PackedInt32Array = bucket["indices"]
	for idx: int in run_indices:
		all_indices.append(base_v + idx)
	bucket["indices"] = all_indices

## Splits a ribbon segment that crosses chunk grid lines and appends each clipped piece to the
## chunk containing its midpoint. The common single-cell case is handled by the run fast path.
func _emit_ribbon_segment_chunked(a: Vector2, b: Vector2, cell_size: float,
		accum: Dictionary) -> void:
	var seg := b - a
	var len_sq := seg.length_squared()
	if len_sq < 0.0001:
		return
	var dir_norm := seg / sqrt(len_sq)
	var ts := PackedFloat32Array([0.0, 1.0])
	if absf(seg.x) > 0.0001 and floori(a.x / cell_size) != floori(b.x / cell_size):
		var x_min := minf(a.x, b.x)
		var x_max := maxf(a.x, b.x)
		var kx := floori(x_min / cell_size) + 1
		while float(kx) * cell_size < x_max:
			var tx := (float(kx) * cell_size - a.x) / seg.x
			if tx > 0.0001 and tx < 0.9999:
				ts.append(tx)
			kx += 1
	if absf(seg.y) > 0.0001 and floori(a.y / cell_size) != floori(b.y / cell_size):
		var y_min := minf(a.y, b.y)
		var y_max := maxf(a.y, b.y)
		var ky := floori(y_min / cell_size) + 1
		while float(ky) * cell_size < y_max:
			var ty := (float(ky) * cell_size - a.y) / seg.y
			if ty > 0.0001 and ty < 0.9999:
				ts.append(ty)
			ky += 1
	ts.sort()
	var unique := PackedFloat32Array()
	var last_t := -1.0
	for t: float in ts:
		if t - last_t > 0.0001:
			unique.append(t)
			last_t = t
	for i in range(unique.size() - 1):
		var t0 := unique[i]
		var t1 := unique[i + 1]
		var q0 := a.lerp(b, t0)
		var q1 := a.lerp(b, t1)
		var key := Vector2i(
			floori((q0.x + q1.x) * 0.5 / cell_size),
			floori((q0.y + q1.y) * 0.5 / cell_size))
		var start_r := 0.5 if t0 > 0.0001 else 0.0
		var end_r := 0.5 if t1 < 0.9999 else 1.0
		var c0 := Color(start_r, 0.0, 0.0, 1.0)
		var c1 := Color(start_r, 1.0, 0.0, 1.0)
		var c2 := Color(end_r, 1.0, 0.0, 1.0)
		var c3 := Color(end_r, 0.0, 0.0, 1.0)
		var bucket := _chunk_bucket(accum, key)
		var base_v: int = (bucket["verts"] as PackedVector2Array).size()
		var verts: PackedVector2Array = bucket["verts"]
		verts.append(q0)
		verts.append(q0)
		verts.append(q1)
		verts.append(q1)
		bucket["verts"] = verts
		var uvs: PackedVector2Array = bucket["uvs"]
		for _i in range(4):
			uvs.append(dir_norm)
		bucket["uvs"] = uvs
		var cols: PackedColorArray = bucket["cols"]
		cols.append(c0)
		cols.append(c1)
		cols.append(c2)
		cols.append(c3)
		bucket["cols"] = cols
		var indices: PackedInt32Array = bucket["indices"]
		indices.append(base_v)
		indices.append(base_v + 1)
		indices.append(base_v + 2)
		indices.append(base_v)
		indices.append(base_v + 2)
		indices.append(base_v + 3)
		bucket["indices"] = indices

func _create_chunk_mesh_instance(data: Dictionary, material: Material,
		node_name: String) -> MeshInstance2D:
	var mesh := ArrayMesh.new()
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = data["verts"]
	arrays[Mesh.ARRAY_TEX_UV] = data["uvs"]
	arrays[Mesh.ARRAY_COLOR] = data["cols"]
	arrays[Mesh.ARRAY_INDEX] = data["indices"]
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var mi := MeshInstance2D.new()
	mi.name = node_name
	mi.material = material
	mi.mesh = mesh
	mi.visible = false
	return mi

func _clear_chunk_instances(chunks: Dictionary) -> void:
	for key in chunks.keys():
		var mi = chunks[key]
		if is_instance_valid(mi):
			# Free immediately: a conquest rebuild must not draw the old + new chunk meshes
			# in the same frame (double alpha), and a restream must not leave stale nodes.
			mi.free()
	chunks.clear()

## Builds the country border chunk MeshInstance2Ds from the assembled accumulator.
func _finalize_country_border_chunks(accum: Dictionary) -> void:
	_clear_chunk_instances(_country_border_chunks)
	_country_chunk_keys.clear()
	for key in accum.keys():
		var data: Dictionary = accum[key]
		var chunk_indices: PackedInt32Array = data["indices"]
		if chunk_indices.is_empty():
			continue
		var mi := _create_chunk_mesh_instance(data, _country_border_mat,
			"CountryBorder_%d_%d" % [key.x, key.y])
		_country_borders_mesh_instance.add_child(mi)
		_country_border_chunks[key] = mi
		_country_chunk_keys.append(key)
	_country_borders_mesh_instance.mesh = null
	if is_active:
		_update_border_chunk_visibility(true)

## Applies the subnational LOD gate and updates both chunk layers for the current view.
func _apply_border_visibility(zoom: float) -> void:
	var show_sub := _map_2d != null and bool(_map_2d.get("show_subdivisions"))
	var sub_on := show_sub and zoom >= SUBNATIONAL_MIN_VISIBLE_ZOOM \
		and not _sub_border_chunks.is_empty()
	var sub_was_visible := _sub_borders_mesh_instance.visible
	_sub_borders_mesh_instance.visible = sub_on
	# Crossing the LOD threshold changes what hovered-sub outlines/fills may draw; resync.
	if sub_was_visible != sub_on:
		_highlights_dirty = true
	_country_borders_mesh_instance.visible = true
	_update_border_chunk_visibility(true)

## Toggles each chunk MeshInstance2D against the visible world rect. Skips the whole pass when
## neither the camera rect nor the zoom changed (idle frames pay nothing).
func _update_border_chunk_visibility(force: bool = false) -> void:
	if camera_2d == null:
		return
	var zoom := camera_2d.zoom.x
	var view_rect := _get_visible_world_rect(BORDER_CHUNK_CULL_PAD)
	if not force and is_equal_approx(zoom, _last_chunk_zoom) and view_rect == _last_chunk_view_rect:
		return
	_last_chunk_zoom = zoom
	_last_chunk_view_rect = view_rect
	_update_chunk_visibility(_country_border_chunks, _country_chunk_keys,
		COUNTRY_BORDER_CHUNK_SIZE, view_rect)
	if _sub_borders_mesh_instance.visible:
		_update_chunk_visibility(_sub_border_chunks, _sub_chunk_keys,
			SUBNATIONAL_BORDER_CHUNK_SIZE, view_rect)

func _update_chunk_visibility(chunks: Dictionary, keys: Array[Vector2i],
		cell_size: float, view_rect: Rect2) -> void:
	var cell_vec := Vector2(cell_size, cell_size)
	for key: Vector2i in keys:
		var mi: MeshInstance2D = chunks.get(key)
		if mi == null:
			continue
		var cell_rect := Rect2(Vector2(key.x, key.y) * cell_size, cell_vec)
		mi.visible = view_rect.intersects(cell_rect)

## Region codes whose label centres fall in chunks overlapping the view rect (plus the two
## horizontal wrap copies), so the overlay walks a handful of regions instead of all 1,086.
func _get_sub_label_codes_in_rect(view_rect: Rect2) -> Array:
	var codes: Array = []
	var seen: Dictionary = {}
	var cell := SUBNATIONAL_BORDER_CHUNK_SIZE
	for shift: float in [0.0, -WORLD_WIDTH, WORLD_WIDTH]:
		var shifted := Rect2(view_rect.position + Vector2(shift, 0.0), view_rect.size)
		var min_key := _chunk_key(shifted.position, cell)
		var max_key := _chunk_key(shifted.end - Vector2(0.001, 0.001), cell)
		for cx in range(min_key.x, max_key.x + 1):
			for cy in range(min_key.y, max_key.y + 1):
				var bucket: Array = _sub_label_chunks.get(Vector2i(cx, cy), [])
				for code: String in bucket:
					if not seen.has(code):
						seen[code] = true
						codes.append(code)
	return codes

## True while the Regional Construction Hub is open (the game's build mode).
func _is_build_mode_active() -> bool:
	if _main_node == null:
		return false
	var hud_node = _main_node.get("hud")
	return hud_node != null and hud_node.has_method("is_buildings_menu_visible") \
		and bool(hud_node.is_buildings_menu_visible())

## Shows per-country region borders for the player's faction and Shift-pinned countries while
## the full subnational chunk layer is LOD-hidden. The owned set is recomputed each frame so
## conquests and build-hub state need no extra signal wiring; meshes are built lazily and cached.
func _update_low_zoom_region_overlay(zoom: float) -> void:
	if _low_zoom_region_root == null:
		return
	var show_sub := _map_2d != null and bool(_map_2d.get("show_subdivisions"))
	var build_mode := _is_build_mode_active()
	var low_zoom := zoom < SUBNATIONAL_MIN_VISIBLE_ZOOM
	var reveal := low_zoom and show_sub and _subnational_built \
		and (show_owned_regions_at_low_zoom or build_mode or not _pinned_region_countries.is_empty())
	if not reveal:
		if _low_zoom_region_root.visible:
			_low_zoom_region_root.visible = false
			for code in _low_zoom_region_meshes.keys():
				var hidden_mi: MeshInstance2D = _low_zoom_region_meshes[code]
				if is_instance_valid(hidden_mi):
					hidden_mi.visible = false
		return
	_low_zoom_region_root.visible = true
	var wanted: Dictionary = {}
	if show_owned_regions_at_low_zoom or build_mode:
		var player_faction := MultiplayerManager.local_faction
		for code: String in GameState.countries.keys():
			if String(GameState.countries[code].get("owner", "")) == player_faction:
				wanted[code] = true
	for code in _pinned_region_countries.keys():
		if GameState.countries.has(code):
			wanted[code] = true
		else:
			_pinned_region_countries.erase(code)
	for code in _low_zoom_region_meshes.keys():
		var mi: MeshInstance2D = _low_zoom_region_meshes[code]
		if not is_instance_valid(mi):
			_low_zoom_region_meshes.erase(code)
			continue
		mi.visible = wanted.has(code)
	for code in wanted.keys():
		var mi := _ensure_low_zoom_region_mi(code)
		if mi != null:
			mi.visible = true

## Builds/returns the cached per-country region-border overlay mesh.
func _ensure_low_zoom_region_mi(code: String) -> MeshInstance2D:
	var existing: MeshInstance2D = _low_zoom_region_meshes.get(code)
	if existing != null and is_instance_valid(existing):
		return existing
	var mesh := _build_country_region_border_mesh(code)
	if mesh == null:
		return null
	var mi := MeshInstance2D.new()
	mi.name = "LowZoomRegions_" + code
	mi.material = _low_zoom_region_mat
	mi.mesh = mesh
	mi.visible = false
	_low_zoom_region_root.add_child(mi)
	_low_zoom_region_meshes[code] = mi
	return mi

## Merges every region of one country (wrap copies included) into one ArrayMesh. One draw per
## country keeps the low-zoom overlay cheap; region polygons are static so the mesh is cached.
func _build_country_region_border_mesh(code: String) -> ArrayMesh:
	var regions: Array = sub_by_parent.get(code, [])
	if regions.is_empty():
		return null
	var verts := PackedVector2Array()
	var uvs := PackedVector2Array()
	var cols := PackedColorArray()
	var indices := PackedInt32Array()
	for region_code: String in regions:
		var offsets: Array = _sub_wrap_offsets.get(region_code, [0.0])
		for offset_x: float in offsets:
			for closed: PackedVector2Array in sub_merc_closed.get(region_code, []):
				_append_ribbon_polyline(closed, offset_x, verts, uvs, cols, indices)
	if verts.size() < 3 or indices.is_empty():
		return null
	var mesh := ArrayMesh.new()
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_COLOR] = cols
	arrays[Mesh.ARRAY_INDEX] = indices
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

class _VectorPlanTextOverlay extends Control:
	var _owner_map: VectorMap2D
	var _troop_cache: Dictionary = {} # code -> { "txt": String, "sz": Vector2 }
	var _cap_cache: Dictionary = {} # code -> Vector2
	var _sub_cache: Dictionary = {} # sub_code -> { "name": String, "sz": Vector2 }
	var _pill_cache: Dictionary = {} # zoom_str -> Vector2
	var _building_icon_cache: Dictionary = {} # sub_code -> { "txt": String, "sz": Vector2 }
	## Dense list of regions that currently have at least one facility, rebuilt only when
	## GameState.buildings_revision changes (instead of rescanning all 1,086 regions per draw).
	var _built_regions: Array = []
	var _built_regions_revision: int = -1
	var _sb_troop: StyleBoxFlat
	var _sb_cap: StyleBoxFlat
	var _sb_cap_active: StyleBoxFlat
	var _sb_info: StyleBoxFlat
	var _sb_building: StyleBoxFlat

	func _init(owner_map: VectorMap2D) -> void:
		_owner_map = owner_map
		_sb_troop = UITheme.make_stylebox(Color(UITheme.COLOR_BG_DEEP.r, UITheme.COLOR_BG_DEEP.g, UITheme.COLOR_BG_DEEP.b, 0.80), UITheme.COLOR_BORDER_SUBTLE, 1, UITheme.RADIUS_SM, 6, 2)
		_sb_cap = UITheme.make_stylebox(UITheme.COLOR_BG_DEEP, UITheme.COLOR_BORDER_SUBTLE, 1, UITheme.RADIUS_SM, 6, 2)
		_sb_cap_active = UITheme.make_stylebox(UITheme.COLOR_BG_DEEP, UITheme.COLOR_BORDER_GOLD, 1, UITheme.RADIUS_SM, 6, 2)
		_sb_info = UITheme.make_stylebox(UITheme.COLOR_BG_DEEP, UITheme.COLOR_BORDER_ACCENT, 1, UITheme.RADIUS_SM, 9, 4)
		_sb_building = UITheme.make_stylebox(Color(UITheme.COLOR_BG_DEEP.r, UITheme.COLOR_BG_DEEP.g, UITheme.COLOR_BG_DEEP.b, 0.72), UITheme.COLOR_BORDER_GOLD, 1, UITheme.RADIUS_SM, 6, 2)

	func clear_text_caches() -> void:
		_troop_cache.clear()
		_cap_cache.clear()
		_sub_cache.clear()
		_pill_cache.clear()
		_building_icon_cache.clear()
		_built_regions.clear()
		_built_regions_revision = -1

	# Builds the emoji string for a region's constructed facilities (order: fort, ind, radar, logistics).
	func _building_icon_string(sub_code: String) -> String:
		var b: Dictionary = GameState.get_region_buildings(sub_code)
		var txt := ""
		if b.get("fortification", 0.0) > 0.0:
			txt += "🛡️"
		if b.get("industrial", 0.0) > 0.0:
			txt += "🏭"
		if b.get("radar", 0.0) > 0.0:
			txt += "📡"
		if b.get("logistics", 0.0) > 0.0:
			txt += "📦"
		return txt

	func _draw() -> void:
		if not _owner_map or not _owner_map.is_active or not _owner_map.camera_2d:
			return

		var zoom := maxf(0.01, _owner_map.camera_2d.zoom.x)
		var vp_size := get_viewport().get_visible_rect().size
		var half_vp := vp_size * 0.5
		var cam_pos := _owner_map.camera_2d.position
		var half_ext := half_vp / zoom + Vector2(300.0, 300.0)
		var view_rect := Rect2(cam_pos - half_ext, half_ext * 2.0)

		var font := ThemeDB.fallback_font
		var use_fow := GameState.current_phase == "playing" or GameState.current_phase == "waiting_for_first_move"
		var visible_dict := {}
		if use_fow and _owner_map._game_rules and _owner_map._game_rules.has_method("get_visible_countries"):
			visible_dict = _owner_map._game_rules.get_visible_countries(MultiplayerManager.local_faction)

		var show_troops: bool = GameState.show_troop_labels != "none"
		var show_capitals: bool = _owner_map._map_2d != null and bool(_owner_map._map_2d.get("show_all_capitals"))
		var hovered_c: String = str(_owner_map._map_2d.get("hovered_country_id")) if _owner_map._map_2d else _owner_map._last_hover_country

		# 1. Subnational region names when subdivision borders are enabled (2D Plan) and zoomed in enough to read
		var show_sub_names: bool = _owner_map._map_2d != null and bool(_owner_map._map_2d.get("show_subdivisions")) and zoom >= 1.2
		if show_sub_names:
			var sub_font_size := UITheme.FONT_SMALL
			# Only regions whose label-centre chunk overlaps the viewport (plus wrap copies).
			for sub_code: String in _owner_map._get_sub_label_codes_in_rect(view_rect):
				var sub_info: Dictionary = GameState.subnational_regions.get(sub_code, {})
				var parent_c: String = sub_info.get("parent_country", "")
				if not visible_dict.is_empty() and parent_c != "" and not visible_dict.has(parent_c):
					continue
				var b_list: Array = _owner_map.sub_merc_bounds.get(sub_code, [])
				if b_list.is_empty():
					continue
				var main_b: Rect2 = b_list[0]
				if main_b.size.x * zoom < 48.0 and main_b.size.y * zoom < 36.0:
					continue

				var center_merc: Vector2 = _owner_map.sub_merc_center[sub_code]
				for offset_x: float in _owner_map._sub_wrap_offsets.get(sub_code, [0.0]):
					var wp := Vector2(center_merc.x + offset_x, center_merc.y)
					if not view_rect.has_point(wp):
						continue
					var sp := (wp - cam_pos) * zoom + half_vp + Vector2(0, 14)
					var cached_sub: Dictionary
					if _sub_cache.has(sub_code):
						cached_sub = _sub_cache[sub_code]
					else:
						var label_txt: String = sub_info.get("name", sub_code)
						var paren_idx := label_txt.find(" (")
						if paren_idx > 0:
							label_txt = label_txt.substr(0, paren_idx)
						var sub_sz := font.get_string_size(label_txt, HORIZONTAL_ALIGNMENT_CENTER, -1, sub_font_size)
						cached_sub = { "name": label_txt, "sz": sub_sz }
						_sub_cache[sub_code] = cached_sub
					var tp := sp - Vector2((cached_sub["sz"] as Vector2).x * 0.5, 0)
					draw_string(font, tp + Vector2(1, 1), cached_sub["name"], HORIZONTAL_ALIGNMENT_LEFT, -1, sub_font_size, Color(UITheme.COLOR_ANCHOR_SLATE.r, UITheme.COLOR_ANCHOR_SLATE.g, UITheme.COLOR_ANCHOR_SLATE.b, 0.85))
					draw_string(font, tp, cached_sub["name"], HORIZONTAL_ALIGNMENT_LEFT, -1, sub_font_size, UITheme.COLOR_TEXT_SECONDARY)

		# 1.5. Regional building icons — an emoji marker on every region where facilities were
		# constructed. Anchored from each region's geographic centre so icons render in both
		# subdivision modes (Borders on/off), culled by view rect and fog of war.
		var building_font_size := UITheme.FONT_BODY
		var building_ascent := font.get_ascent(building_font_size)
		if _built_regions_revision != int(GameState.buildings_revision):
			_built_regions_revision = int(GameState.buildings_revision)
			_built_regions.clear()
			for region_code in GameState.subnational_regions.keys():
				var rb: Dictionary = GameState.get_region_buildings(region_code)
				if rb.get("fortification", 0.0) > 0.0 or rb.get("industrial", 0.0) > 0.0 \
					or rb.get("radar", 0.0) > 0.0 or rb.get("logistics", 0.0) > 0.0:
					_built_regions.append(region_code)
		for sub_code: String in _built_regions:
			var icon_txt := _building_icon_string(sub_code)
			if icon_txt == "":
				continue
			var sub_info: Dictionary = GameState.subnational_regions[sub_code]
			var parent_c: String = sub_info.get("parent_country", "")
			if not visible_dict.is_empty() and parent_c != "" and not visible_dict.has(parent_c):
				continue
			var center_ll: Vector2 = sub_info.get("center_2d", Vector2.ZERO)
			var center_merc: Vector2 = VectorMap2D.lon_lat_to_mercator(center_ll.x, center_ll.y)
			var wrap_offsets: Array = [0.0]
			if center_ll.x < -VectorMap2D.WRAP_BAND_LON:
				wrap_offsets.append(VectorMap2D.WORLD_WIDTH)
			elif center_ll.x > VectorMap2D.WRAP_BAND_LON:
				wrap_offsets.append(-VectorMap2D.WORLD_WIDTH)
			for offset_x: float in wrap_offsets:
				var wp := Vector2(center_merc.x + offset_x, center_merc.y)
				if not view_rect.has_point(wp):
					continue
				var sp := (wp - cam_pos) * zoom + half_vp
				var cached_icon: Dictionary
				if _building_icon_cache.has(sub_code) and _building_icon_cache[sub_code]["txt"] == icon_txt:
					cached_icon = _building_icon_cache[sub_code]
				else:
					var isz := font.get_string_size(icon_txt, HORIZONTAL_ALIGNMENT_CENTER, -1, building_font_size)
					cached_icon = { "txt": icon_txt, "sz": isz }
					_building_icon_cache[sub_code] = cached_icon
				var isz: Vector2 = cached_icon["sz"]
				var pill_w := isz.x + 10.0
				var pill_h := isz.y + 5.0
				var pill := Rect2(sp - Vector2(pill_w * 0.5, pill_h * 0.5), Vector2(pill_w, pill_h))
				draw_style_box(_sb_building, pill)
				draw_string(font, Vector2(pill.position.x + 5.0, pill.position.y + 2.5 + building_ascent), icon_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, building_font_size, Color.WHITE)

		# 2. Country troop labels & capital markers (aligned to UITheme)
		var troop_font_size := UITheme.FONT_BODY
		var troop_ascent_off := font.get_ascent(troop_font_size) * 0.35
		var cap_font_size := UITheme.FONT_TINY
		var cap_ascent := font.get_ascent(cap_font_size)
		for code: String in _owner_map.country_merc_center.keys():
			var c_data: Dictionary = GameState.countries[code]
			var center_merc: Vector2 = _owner_map.country_merc_center[code]
			var is_vis := visible_dict.is_empty() or visible_dict.has(code)
			var b_list: Array = _owner_map.country_merc_bounds.get(code, [])
			var screen_w := 0.0
			if not b_list.is_empty():
				screen_w = (b_list[0] as Rect2).size.x * zoom

			var has_cap := (show_capitals or code == hovered_c) and is_vis and _owner_map._capital_merc_cache.has(code)
			var cap_merc: Vector2 = _owner_map._capital_merc_cache.get(code, Vector2.ZERO)

			for offset_x: float in _owner_map._country_wrap_offsets.get(code, [0.0]):
				var wp := Vector2(center_merc.x + offset_x, center_merc.y)
				if view_rect.has_point(wp):
					var sp := (wp - cam_pos) * zoom + half_vp
					if show_troops and (screen_w >= 16.0 or code == hovered_c):
						var txt := str(c_data["army_strength"]) if is_vis else "???"
						var sz: Vector2
						if _troop_cache.has(code) and _troop_cache[code]["txt"] == txt:
							sz = _troop_cache[code]["sz"]
						else:
							sz = font.get_string_size(txt, HORIZONTAL_ALIGNMENT_CENTER, -1, troop_font_size)
							_troop_cache[code] = { "txt": txt, "sz": sz }
						var pill := Rect2(sp - Vector2(sz.x * 0.5 + 6.0, sz.y * 0.5 + 2.0), Vector2(sz.x + 12.0, sz.y + 4.0))
						draw_style_box(_sb_troop, pill)
						var t_col := UITheme.COLOR_TEXT_PRIMARY if is_vis else Color(UITheme.COLOR_TEXT_MUTED.r, UITheme.COLOR_TEXT_MUTED.g, UITheme.COLOR_TEXT_MUTED.b, 0.8)
						draw_string(font, Vector2(sp.x - sz.x * 0.5, sp.y + troop_ascent_off), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, troop_font_size, t_col)

				if has_cap:
					var cap_wp := Vector2(cap_merc.x + offset_x, cap_merc.y)
					if view_rect.has_point(cap_wp):
						var cap_sp := (cap_wp - cam_pos) * zoom + half_vp
						var is_hov := (code == hovered_c)
						draw_circle(cap_sp, 4.4 if is_hov else 3.4, UITheme.COLOR_ANCHOR_SLATE)
						draw_circle(cap_sp, 3.0 if is_hov else 2.2, UITheme.COLOR_TEXT_GOLD)
						if zoom >= 0.65 or is_hov:
							var cname: String = GameState.capital_cities[code]["city"]
							var csz: Vector2
							if _cap_cache.has(code):
								csz = _cap_cache[code]
							else:
								csz = font.get_string_size(cname, HORIZONTAL_ALIGNMENT_LEFT, -1, cap_font_size)
								_cap_cache[code] = csz
							var pill_w := csz.x + 12.0
							var pill_h := csz.y + 4.0
							var cap_rect := Rect2(Vector2(cap_sp.x - pill_w * 0.5, cap_sp.y - pill_h - 6.0), Vector2(pill_w, pill_h))
							draw_style_box(_sb_cap_active if is_hov else _sb_cap, cap_rect)
							var cap_col := UITheme.COLOR_TEXT_GOLD if is_hov else UITheme.COLOR_TEXT_PRIMARY
							draw_string(font, Vector2(cap_rect.position.x + 6.0, cap_rect.position.y + 2.0 + cap_ascent), cname, HORIZONTAL_ALIGNMENT_LEFT, -1, cap_font_size, cap_col)

		# 3. Subtle 2D Plan mode indicator pill at top-left below TopBar
		var info_txt := "2D Vector Plan (Zoom: %.1fx) • Right-drag to pan • Scroll out or [M] for 3D Globe" % zoom
		var info_sz: Vector2
		if _pill_cache.has(info_txt):
			info_sz = _pill_cache[info_txt]
		else:
			info_sz = font.get_string_size(info_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, UITheme.FONT_SMALL)
			if _pill_cache.size() > 64:
				_pill_cache.clear()
			_pill_cache[info_txt] = info_sz
		var pill_rect := Rect2(Vector2(14, 100), Vector2(info_sz.x + 18, 22))
		draw_style_box(_sb_info, pill_rect)
		draw_string(font, Vector2(23, 115), info_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, UITheme.FONT_SMALL, UITheme.COLOR_TEXT_PRIMARY)
