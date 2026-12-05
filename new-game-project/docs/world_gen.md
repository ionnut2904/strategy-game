# World Map Generation

This document describes the full pipeline for how world map data flows from the source SVG
into the Godot 3D globe renderer, including coordinate systems, key decisions, and known pitfalls.

---

## Pipeline Overview

```
world_blank.svg
      │
      ▼  parse_svg.js (Node.js)
world_regions.json
      │
      ▼  game_state.gd  (GameState autoload — loads at startup)
GameState.countries  { code → { polygons: [[lon,lat]…], … } }
      │
      ├──▶  map_2d.gd  (Map2D Node2D inside SubViewport)
      │       Renders the flat equirectangular texture (4096×2048 px)
      │
      └──▶  main.gd  (globe raycasting → lon/lat → get_country_at)
              Picks which country the cursor is hovering over on the 3D sphere
```

---

## Source Asset: `assets/world_blank.svg`

| Property | Value |
|---|---|
| File | `assets/world_blank.svg` |
| SVG dimensions | `width="360" height="180"` |
| ViewBox | `0 0 360 180` |
| Source | Wikimedia BlankMap-Equirectangular (Inkscape 1.4.2) |

**Important:** Although the SVG viewBox is `360×180`, the **path coordinates are in true geographic degrees**, not SVG pixel units. This is because the Inkscape document has a root transform that maps the equirectangular projection to degree space.

- X axis = **Longitude**: range `-180` to `+180` (degrees East)
- Y axis = **Latitude**: range `-90` to `+83` (degrees North, Y increases northward)

### SVG Group Structure

Each country is one or more `<g>` elements with `class="country XXX"` (3-letter ISO code):

```xml
<g
   id="FR1"
   class="country FRA"
   style="fill:#a8a8a8;fill-opacity:1">
  <path d="m -138.506,-20.857 ..." />
</g>
<g
   id="FR2"
   class="country FRA"
   style="fill:#a8a8a8;fill-opacity:1">
  <path d="M 2.556,51.097 ..." />
</g>
```

**Countries with multiple groups** (overseas territories, island chains, etc.):

| Country | # Groups | Reason |
|---|---|---|
| France (FRA) | 8 | Mainland + Guiana, Martinique, Réunion, Guadeloupe, etc. |
| USA (USA) | 6 | Mainland + Alaska, Hawaii, Puerto Rico, etc. |
| China (CHN) | 3 | Mainland + Hainan + South China Sea islands |
| Denmark (DNK) | 34 | Greenland + Faroe Islands + Danish islands |
| United Kingdom (GBR) | 50 | Mainland + overseas territories |
| Netherlands (NLD) | 15 | Mainland + Caribbean Netherlands |
| Australia (AUS) | 48 | Mainland + island territories |
| New Zealand (NZL) | 28 | North Island + South Island + territories |
| Finland (FIN) | 11 | Mainland + archipelago |

---

## Step 1 — SVG Parser: `parse_svg.js`

Run with Node.js to regenerate `world_regions.json` after modifying the SVG:

```bash
node parse_svg.js
# Output: Processed 243 SVG groups → 201 unique countries.
```

### Output format: `assets/world_regions.json`

```json
{
  "FRA": {
    "id": "FRA",
    "polygons": [
      [ [-138.506, -20.857], [-138.535, -20.876] ],
      [ [2.556, 51.097],     [2.512, 51.100]     ]
    ]
  }
}
```

- Each polygon is an array of `[longitude, latitude]` pairs (geographic degrees).
- A country can have **many polygons** (one per contiguous land mass or island group).
- Polygons with fewer than 3 points are invalid and skipped at render time.

### Known Bugs Fixed

#### Bug 1: Inkscape multiline `<g>` tags

Inkscape writes `<g>` opening tags across multiple lines, placing `id=` **before** `class=`:

```xml
<!-- Inkscape format — id comes first, class is NOT the first attribute -->
<g
   id="FR1"
   class="country FRA"
   style="...">
```

**Old (broken) regex** — required `class=` to be the first attribute after `<g`:
```js
/<g\s+class="country\s+([A-Z0-9]{3})"[^>]*>([\s\S]*?)<\/g>/g
```

**Fixed regex** — allows any attributes before `class=`:
```js
/<g[^>]+class="country\s+([A-Z0-9]{3})"[^>]*>([\s\S]*?)<\/g>/g
//  ^^^^^ key change
```

This fixed 9 missing countries: AUS, CHN, DNK, FIN, FRA, GBR, NLD, NZL, USA.

#### Bug 2: Multiple groups per country not merged

Countries with overseas territories have several separate `<g class="country FRA">` groups.
The old parser only captured the first match per code (the regex loop overwrote each entry).

**Fix:** All groups with the same code are iterated and their polygons **merged** into a single entry:

```js
if (countries[code]) {
    countries[code].polygons.push(...polygons); // merge
} else {
    countries[code] = { id: code, polygons };   // first group
}
```

---

## Step 2 — Game State: `game_state.gd`

An **autoload singleton** (`GameState`) that loads `world_regions.json` at startup.

### `GameState.countries` dictionary

```gdscript
# Key:   ISO 3-letter code (String)
# Value: Dictionary
{
    "id":            "FRA",
    "name":          "France",       # from COUNTRY_NAMES const lookup table
    "owner":         "neutral",      # "neutral" / "player" / "ai_red" / "ai_green" / "ai_yellow"
    "army_strength": 12,
    "polygons":      [ PackedVector2Array, ... ],  # in geographic lon/lat degrees
    "center_2d":     Vector2(lon, lat)             # centroid of the largest polygon
}
```

### `get_country_at(lon, lat)` — Point-in-Polygon Hit Test

```gdscript
func get_country_at(lon: float, lat: float) -> String:
    var point = Vector2(lon, lat)  # geographic degrees — no conversion needed
    for code in countries.keys():
        for poly in countries[code]["polygons"]:
            if Geometry2D.is_point_in_polygon(point, poly):
                return code
    return ""
```

> **Coordinate note:** Polygon data is in geographic degrees, so the test point must also be
> in geographic degrees. Do NOT convert to pixel or SVG space before calling this function.

### `calculate_centroid(polygons)` — Country Center

Returns the average position of the **largest polygon** (by point count).
Used for country-to-country distance checks in `are_neighbors()` in `main.gd`.
Result is in geographic degrees (lon/lat).

---

## Step 3 — Flat Map Renderer: `map_2d.gd`

A `Node2D` inside a `SubViewport` that draws the equirectangular world map as a 2D texture.

### Texture Dimensions

| Property | Value |
|---|---|
| Texture width | 4096 px |
| Texture height | 2048 px |
| MSAA | 4× (configured in `_ready`) |

### Coordinate Conversion: `to_pixel(pt)`

Converts a geographic lon/lat point to a texture pixel position:

```gdscript
const SCALE_X = 4096.0 / 360.0  # ~11.38 px per degree of longitude
const SCALE_Y = 2048.0 / 180.0  # ~11.38 px per degree of latitude

func to_pixel(pt: Vector2) -> Vector2:
    return Vector2(
        (pt.x + 180.0) * SCALE_X,  # lon: -180 → px 0,   +180 → px 4096
        (90.0  - pt.y) * SCALE_Y   # lat:  +90 → px 0 (north=top)
    )                               #        -90 → px 2048 (south=bottom)
```

**Y is flipped** (`90 - lat`) because screen Y increases downward, but latitude increases northward.
The resulting texture is rendered **north-up**.

### Polygon Caching

`scale_polygons()` converts all geographic polygons to pixel coords once on startup and caches
them in `country_polygons_scaled`. Polygons with fewer than 3 points are skipped.

> [!CAUTION]
> Do **not** re-add `Geometry2D.offset_polygon(poly, 0.0)` here. It was previously used to
> "clean" self-intersecting polygons, but it silently returns an empty array for many valid
> country shapes, causing entire countries to disappear from the map.

---

## Step 4 — 3D Globe: `main.gd`

The globe is a `SphereMesh` (radius 1.0) with the SubViewport texture applied as an albedo map.

### Material Setup

```gdscript
var material = StandardMaterial3D.new()
material.albedo_texture = map_viewport.get_texture()
material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
globe_mesh.material_override = material
```

> [!WARNING]
> Do **not** add `uv1_scale = Vector3(1, -1, 1)` or `uv1_offset`. In Godot 4 with D3D12/Vulkan,
> SubViewport textures on 3D meshes are **not** automatically Y-flipped. Adding the flip causes
> the map to appear offset and stretched. The `to_pixel()` Y-flip already handles orientation.

### Godot SphereMesh UV Convention

```
U = atan2(point.z, point.x) / (2*PI) + 0.5
V = 0.5 - asin(point.y) / PI
```

| Sphere local position | U value | Longitude |
|---|---|---|
| `+X` (right side) | 0.5 | 0° — prime meridian |
| `+Z` (front, facing camera) | 0.75 | +90°E — Central Asia |
| `-X` (left side) | 0.0 / 1.0 | ±180° — seam |
| `-Z` (back) | 0.25 | -90°W — Americas |

> **Default camera view:** Camera starts at Z=+3 looking at the origin, so the front face of the
> sphere (+Z) shows **90°E longitude** (Indian Ocean / Central Asia). To start with Europe visible,
> rotate `GlobeMeshInstance` by **-90° on Y** in the scene.

### `get_lat_lon_from_point(p)` — Sphere Hit to Geographic Coords

Converts a normalized 3D sphere surface point (from `Area3D.input_event`) to lon/lat degrees.
The formula is the direct inverse of the SphereMesh UV formula above:

```gdscript
func get_lat_lon_from_point(p: Vector3) -> Vector2:
    var lat = rad_to_deg(asin(clamp(p.y, -1.0, 1.0)))
    var lon = rad_to_deg(atan2(p.z, p.x))  # inverse of: U = atan2(z, x)/(2PI) + 0.5
    return Vector2(lon, lat)
```

### Hit Detection Flow

```
Mouse moves over globe
  → Area3D.input_event fires with 3D world-space collision point
  → globe_mesh.to_local(position).normalized()   ← unit sphere surface point
  → get_lat_lon_from_point(local_pos)             ← (lon, lat) in degrees
  → GameState.get_country_at(lon, lat)            ← ISO code or ""
  → map_2d.set_hovered_country(code)              ← triggers queue_redraw()
  → _draw() redraws texture with highlight        ← visible on sphere
```

---

## Quick Reference: Coordinate Spaces

| Space | X range | Y range | Y direction | Used in |
|---|---|---|---|---|
| Geographic lon/lat | -180 to +180 | -90 to +90 | +Y = North | JSON, `get_country_at`, `get_lat_lon_from_point`, `center_2d` |
| Texture pixels | 0 to 4096 | 0 to 2048 | +Y = South | `to_pixel()`, `draw_polygon()` |
| Godot sphere UV | 0.0 to 1.0 | 0.0 to 1.0 | +V = South | `SphereMesh` internal |
| Godot 3D local | -1 to +1 | -1 to +1 | +Y = Up | `to_local(position)` |

---

## Regenerating `world_regions.json`

Run after editing the SVG (adding countries, fixing borders, etc.):

```bash
cd new-game-project
node parse_svg.js
# Expected output: Processed 243 SVG groups → 201 unique countries.
```

Reload the Godot project — `GameState._ready()` picks up the new file automatically.
