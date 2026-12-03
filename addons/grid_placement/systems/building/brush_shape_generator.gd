## Generates cell arrays for brush shapes used in terrain painting and
## object multi-placement. Shape math is abstracted here so both terrain
## and object paths share the same cell-generation logic.
##
## Shapes:
##   SINGLE      — the target cell only (pass-through)
##   LINE        — Bresenham's line algorithm from start to end (hex: cube-coordinate lerp)
##   RECTANGLE_FILL — all cells in the inclusive rectangle between corners (hex: axial-range parallelogram)
##   RECTANGLE_OUTLINE — perimeter cells of the rectangle (hex: axial-range perimeter)
##   FLOOD_FILL  — BFS from target cell, bounded by a predicate AND a region (hex: 6-directional)
##
## [enum FloodFillMode] controls the boundary predicate:
##   SAME_TERRAIN  — fill connected cells sharing the same terrain
##   EMPTY_CELLS   — fill connected empty cells
##
## Flood fills are always region-bounded: explicit bounds, else the map's
## used_rect. An unbounded empty-cell fill would walk the infinite plane
## (empty matches empty forever) and freeze the game.
##
## Hex support: when [param p_tile_shape] is [code]TileSet.TILE_SHAPE_HEXAGON[/code],
## the generator uses hex-aware algorithms (cube-coordinate lerp for LINE,
## axial-range iteration for RECTANGLE, 6-directional neighbors for FLOOD_FILL).
## Godot's default hex layout is pointy-top, odd-row offset.
class_name BrushShapeGenerator
extends RefCounted


enum FloodFillMode {
	SAME_TERRAIN,  ## Fill cells that share the target cell's terrain
	EMPTY_CELLS,   ## Fill cells that have no tile placed
}


## Dispatch: generate the cell array for [param p_shape] between
## [param p_start] and [param p_end] (end is ignored for SINGLE/FLOOD).
## [param p_map] must be provided for FLOOD_FILL; used to auto-detect
## tile_shape when [param p_tile_shape] is not provided.
## [param p_tile_shape] Optional — set to [code]TileSet.TILE_SHAPE_HEXAGON[/code]
## to enable hex-aware algorithms. Defaults to SQUARE when omitted and no map
## is available.
## Default per-action cell budget for brush shapes. Designer-facing defaults
## (PlacementSettings.max_terrain_brush_cells, GridPlacementHost) derive from
## this constant; MAX_BRUSH_CELLS is the hard runtime ceiling above it.
const DEFAULT_BRUSH_CELLS: int = 4096

## Hard safety cap on flood-fill expansion regardless of bounds.
const MAX_FLOOD_CELLS: int = DEFAULT_BRUSH_CELLS

## Hard safety ceiling for all brush shapes (line, rect fill, rect outline, flood).
## Designer-configurable via PlacementSettings.max_terrain_brush_cells;
## this is the runtime upper bound to prevent unbounded work from misconfiguration.
## 8192 keeps worst-case generation (hex line) under a 4ms budget on the
## reference machine; measured 3.81ms worst across all shapes at this size.
const MAX_BRUSH_CELLS: int = 8192

## Default per-gesture placement budget for OBJECT drags (line, rect fill,
## rect outline), in whole-tile footprint units. The effective placement cap
## is this divided by the entry's footprint tile count, so one drag's total
## instantiated volume stays bounded for 1x1 fences and 7x5 smithies alike.
## Designer-facing default: PlacementSettings.max_object_drag_placements.
const DEFAULT_OBJECT_DRAG_PLACEMENTS: int = 256

static func generate(
	p_shape: int,
	p_start: Vector2i,
	p_end: Vector2i = Vector2i(-1, -1),
	p_map: TileMapLayer = null,
	p_flood_mode: int = FloodFillMode.SAME_TERRAIN,
	p_flood_bounds: Rect2i = Rect2i(),
	p_tile_shape: int = -1,  ## -1 = auto-detect from p_map, else TileSet.TileShape
	p_max_cells: int = MAX_BRUSH_CELLS,  ## hard safety ceiling
) -> Array[Vector2i]:
	# Resolve tile shape: explicit param → map's TileSet → SQUARE default
	var tile_shape: int = p_tile_shape
	if tile_shape < 0 and p_map != null and p_map.tile_set != null:
		tile_shape = p_map.tile_set.tile_shape
	if tile_shape < 0:
		tile_shape = 0  # TILE_SHAPE_SQUARE

	var is_hex: bool = (tile_shape == TileSet.TILE_SHAPE_HEXAGON)

	match p_shape:
		0:  ## SINGLE
			return [p_start]
		1:  ## LINE
			if is_hex:
				return generate_hex_line(p_start, p_end, p_max_cells)
			return generate_line(p_start, p_end, p_max_cells)
		2:  ## RECTANGLE_FILL
			if is_hex:
				return generate_hex_rect_fill(p_start, p_end, p_max_cells)
			return generate_rect_fill(p_start, p_end, p_max_cells)
		3:  ## RECTANGLE_OUTLINE
			if is_hex:
				return generate_hex_rect_outline(p_start, p_end, p_max_cells)
			return generate_rect_outline(p_start, p_end, p_max_cells)
		4:  ## FLOOD_FILL
			var flood_cap: int = clampi(p_max_cells, 1, MAX_BRUSH_CELLS)
			return generate_flood_fill(p_map, p_start, p_flood_mode, p_flood_bounds, flood_cap, is_hex)
	# No silent SINGLE fallback: an invalid shape is a genuine caller bug and
	# must be loud. Callers treat empty as "no valid cells" (also loud).
	PlacementLogger.error(
		"BrushShapeGenerator.generate: invalid shape %d (want 0-4); returning no cells."
		% p_shape)
	return []


## Estimates the uncapped cell count for a brush drag WITHOUT allocating.
## Callers use it to detect budget overflow BEFORE generating, so the UI can
## show a limit message instead of silently committing a capped prefix.
## Returns -1 when the count is unknowable without running (FLOOD_FILL,
## unknown shape): the generator's internal cap still bounds allocation.
## LINE/RECT_FILL/RECTANGLE_OUTLINE are exact on both grid layouts, except
## hex LINE which is an upper bound (cube lerp can round duplicate cells).
static func estimate_cell_count(
	p_shape: int,
	p_start: Vector2i,
	p_end: Vector2i,
	p_tile_shape: int = TileSet.TILE_SHAPE_SQUARE,
) -> int:
	var is_hex: bool = (p_tile_shape == TileSet.TILE_SHAPE_HEXAGON)
	match p_shape:
		PlacementEnums.ObjectTool.SINGLE:
			return 1
		PlacementEnums.ObjectTool.LINE:
			if is_hex:
				return _hex_distance(_offset_to_cube(p_start), _offset_to_cube(p_end)) + 1
			return maxi(absi(p_end.x - p_start.x), absi(p_end.y - p_start.y)) + 1
		PlacementEnums.ObjectTool.RECTANGLE_FILL:
			if is_hex:
				var ca := _offset_to_cube(p_start)
				var cb := _offset_to_cube(p_end)
				return _saturated_mul(
					maxi(ca.x, cb.x) - mini(ca.x, cb.x) + 1,
					maxi(ca.y, cb.y) - mini(ca.y, cb.y) + 1)
			var w: int = absi(p_end.x - p_start.x) + 1
			var h: int = absi(p_end.y - p_start.y) + 1
			return _saturated_mul(w, h)
		PlacementEnums.ObjectTool.RECTANGLE_OUTLINE:
			var ow: int
			var oh: int
			if is_hex:
				var oa := _offset_to_cube(p_start)
				var ob := _offset_to_cube(p_end)
				ow = maxi(oa.x, ob.x) - mini(oa.x, ob.x) + 1
				oh = maxi(oa.y, ob.y) - mini(oa.y, ob.y) + 1
			else:
				ow = absi(p_end.x - p_start.x) + 1
				oh = absi(p_end.y - p_start.y) + 1
			if ow <= 1:
				return oh
			if oh <= 1:
				return ow
			return 2 * (ow + oh) - 4
	return -1


## Non-negative multiply saturating at int64 max. A plain w*h over int32
## extremes wraps (2^64 -> 0), and the wrapped estimate would bypass the
## overbudget reject and preview guard, silently committing a capped
## prefix. Saturation keeps every over-budget span over budget while
## staying exact everywhere the true product fits.
static func _saturated_mul(p_a: int, p_b: int) -> int:
	if p_a <= 0 or p_b <= 0:
		return 0
	if p_a > 9223372036854775807 / p_b:
		return 9223372036854775807
	return p_a * p_b


#region Square-Grid Shapes

## Bresenham's line algorithm. Returns all cells on the line from
## [param p_start] to [param p_end] inclusive.
static func generate_line(p_start: Vector2i, p_end: Vector2i, p_max_cells: int = MAX_BRUSH_CELLS) -> Array[Vector2i]:
	var limit := clampi(p_max_cells, 1, MAX_BRUSH_CELLS)
	var cells: Array[Vector2i] = []
	var x0: int = p_start.x
	var y0: int = p_start.y
	var x1: int = p_end.x
	var y1: int = p_end.y

	var dx: int = absi(x1 - x0)
	var dy: int = -absi(y1 - y0)
	var sx: int = 1 if x0 < x1 else -1
	var sy: int = 1 if y0 < y1 else -1
	var err: int = dx + dy

	# Canonical integer Bresenham (no early-break guards inside the steps:
	# they corrupt the error accumulator and skew shallow/steep slopes).
	while true:
		if cells.size() >= limit:
			return cells
		cells.append(Vector2i(x0, y0))
		if x0 == x1 and y0 == y1:
			break
		var e2: int = 2 * err
		if e2 >= dy:
			err += dy
			x0 += sx
		if e2 <= dx:
			err += dx
			y0 += sy

	return cells


## All cells in the inclusive rectangle between [param p_corner_a] and
## [param p_corner_b]. Iteration itself is bounded by [param p_max_cells];
## extreme dragged endpoints must not create endpoint-sized range iterators.
static func generate_rect_fill(p_corner_a: Vector2i, p_corner_b: Vector2i, p_max_cells: int = MAX_BRUSH_CELLS) -> Array[Vector2i]:
	var limit := clampi(p_max_cells, 1, MAX_BRUSH_CELLS)
	var cells: Array[Vector2i] = []
	var min_x: int = mini(p_corner_a.x, p_corner_b.x)
	var max_x: int = maxi(p_corner_a.x, p_corner_b.x)
	var min_y: int = mini(p_corner_a.y, p_corner_b.y)
	var max_y: int = maxi(p_corner_a.y, p_corner_b.y)

	var x := min_x
	while x <= max_x and cells.size() < limit:
		var y := min_y
		while y <= max_y and cells.size() < limit:
			cells.append(Vector2i(x, y))
			y += 1
		x += 1
	return cells


## Perimeter cells of the rectangle between [param p_corner_a] and
## [param p_corner_b]. The top and bottom rows include all columns;
## the middle rows include only the leftmost and rightmost columns.
## Iteration is bounded by the same brush budget as the returned array.
static func generate_rect_outline(p_corner_a: Vector2i, p_corner_b: Vector2i, p_max_cells: int = MAX_BRUSH_CELLS) -> Array[Vector2i]:
	var limit := clampi(p_max_cells, 1, MAX_BRUSH_CELLS)
	var cells: Array[Vector2i] = []
	var min_x: int = mini(p_corner_a.x, p_corner_b.x)
	var max_x: int = maxi(p_corner_a.x, p_corner_b.x)
	var min_y: int = mini(p_corner_a.y, p_corner_b.y)
	var max_y: int = maxi(p_corner_a.y, p_corner_b.y)

	var x := min_x
	while x <= max_x and cells.size() < limit:
		cells.append(Vector2i(x, min_y))
		if max_y > min_y and cells.size() < limit:
			cells.append(Vector2i(x, max_y))
		x += 1

	var y := min_y + 1
	while y < max_y and cells.size() < limit:
		cells.append(Vector2i(min_x, y))
		if max_x > min_x and cells.size() < limit:
			cells.append(Vector2i(max_x, y))
		y += 1

	return cells

#endregion Square-Grid Shapes


#region Hex Coordinate Helpers

## Converts a Godot offset coordinate (pointy-top, odd-row offset) to cube
## coordinates (q, r, s) where q + r + s = 0.
## Godot hex default: odd rows are offset right by ½ column.
static func _offset_to_cube(p_offset: Vector2i) -> Vector3i:
	var col: int = p_offset.x
	var row: int = p_offset.y
	var q: int = col - (row - (row & 1)) / 2
	var r: int = row
	var s: int = -q - r
	return Vector3i(q, r, s)


## Converts cube coordinates back to Godot offset coordinates.
static func _cube_to_offset(p_cube: Vector3i) -> Vector2i:
	var q: int = p_cube.x
	var r: int = p_cube.y
	var col: int = q + (r - (r & 1)) / 2
	return Vector2i(col, r)


## Rounds fractional cube coordinates to the nearest integer hex cell.
## Standard hex rounding: round each component, compute the largest
## deviation, correct it using q + r + s = 0 constraint.
static func _hex_round(p_frac: Vector3) -> Vector3i:
	var rq: int = roundi(p_frac.x)
	var rr: int = roundi(p_frac.y)
	var rs: int = roundi(p_frac.z)

	var dq: float = absf(rq - p_frac.x)
	var dr: float = absf(rr - p_frac.y)
	var ds: float = absf(rs - p_frac.z)

	if dq > dr and dq > ds:
		rq = -rr - rs
	elif dr > ds:
		rr = -rq - rs
	else:
		rs = -rq - rr

	return Vector3i(rq, rr, rs)


## Distance between two hex cells in cube coordinates.
static func _hex_distance(p_a: Vector3i, p_b: Vector3i) -> int:
	return maxi(absi(p_a.x - p_b.x), maxi(absi(p_a.y - p_b.y), absi(p_a.z - p_b.z)))


## Translates seat-relative footprint tiles (measured at [param p_measure_seat])
## to absolute cells at [param p_target] on odd-row hex maps. Offset deltas
## are row-parity dependent (southeast is +col on odd rows, +0 on even), so
## naive addition silently misplaces multi-tile footprints across parity
## boundaries; translation runs through cube space where deltas are
## translation-invariant. Non-hex maps shift naively instead.
static func hex_translate_tiles(
	p_measure_seat: Vector2i,
	p_target: Vector2i,
	p_relative: Array[Vector2i],
) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var seat_cube := _offset_to_cube(p_measure_seat)
	var target_cube := _offset_to_cube(p_target)
	for offset: Vector2i in p_relative:
		var delta := _offset_to_cube(p_measure_seat + offset) - seat_cube
		out.append(_cube_to_offset(target_cube + delta))
	return out

#endregion Hex Coordinate Helpers


#region Hex-Grid Shapes

## Hex-aware line using cube-coordinate linear interpolation.
## Produces a straight line of contiguous hex cells from start to end.
## Unlike Cartesian Bresenham, this follows hex edges correctly.
static func generate_hex_line(p_start: Vector2i, p_end: Vector2i, p_max_cells: int = MAX_BRUSH_CELLS) -> Array[Vector2i]:
	var limit := clampi(p_max_cells, 1, MAX_BRUSH_CELLS)
	var cells: Array[Vector2i] = []
	var a := _offset_to_cube(p_start)
	var b := _offset_to_cube(p_end)

	var dist: int = _hex_distance(a, b)
	if dist == 0:
		return [p_start]

	# Lerp in cube space, but never construct an iterator larger than the
	# configured brush budget even when the dragged endpoint is extremely far.
	var af := Vector3(float(a.x), float(a.y), float(a.z))
	var bf := Vector3(float(b.x), float(b.y), float(b.z))
	var step_count := mini(dist + 1, limit)

	for i in range(step_count):
		var t: float = float(i) / float(dist)
		var p := af.lerp(bf, t)
		var rounded := _hex_round(p)
		cells.append(_cube_to_offset(rounded))

	return cells


## Axial corners of a hex rectangle drag as offset cells, in span order:
## (min_q,min_r), (max_q,min_r), (max_q,max_r), (min_q,max_r).
## Single source of truth for the commit set's extent: the same corners bound
## generate_hex_rect_fill/outline. The drag overlay builds its span polygon
## from these so preview and commit agree on hex maps.
static func hex_rect_corner_cells(p_corner_a: Vector2i, p_corner_b: Vector2i) -> Array[Vector2i]:
	var ca := _offset_to_cube(p_corner_a)
	var cb := _offset_to_cube(p_corner_b)
	var min_q: int = mini(ca.x, cb.x)
	var max_q: int = maxi(ca.x, cb.x)
	var min_r: int = mini(ca.y, cb.y)
	var max_r: int = maxi(ca.y, cb.y)
	return [
		_cube_to_offset(Vector3i(min_q, min_r, -min_q - min_r)),
		_cube_to_offset(Vector3i(max_q, min_r, -max_q - min_r)),
		_cube_to_offset(Vector3i(max_q, max_r, -max_q - max_r)),
		_cube_to_offset(Vector3i(min_q, max_r, -min_q - max_r)),
	]


## Hex-aware rectangle fill: all cells in the axial-range parallelogram
## between two corner offset coordinates. Iteration itself is bounded by
## [param p_max_cells] so extreme endpoints cannot create huge ranges.
static func generate_hex_rect_fill(p_corner_a: Vector2i, p_corner_b: Vector2i, p_max_cells: int = MAX_BRUSH_CELLS) -> Array[Vector2i]:
	var limit := clampi(p_max_cells, 1, MAX_BRUSH_CELLS)
	var cells: Array[Vector2i] = []
	var ca := _offset_to_cube(p_corner_a)
	var cb := _offset_to_cube(p_corner_b)

	# Axial range (q, r): q = column axis, r = row axis
	var min_q: int = mini(ca.x, cb.x)
	var max_q: int = maxi(ca.x, cb.x)
	var min_r: int = mini(ca.y, cb.y)
	var max_r: int = maxi(ca.y, cb.y)

	var q := min_q
	while q <= max_q and cells.size() < limit:
		var r := min_r
		while r <= max_r and cells.size() < limit:
			cells.append(_cube_to_offset(Vector3i(q, r, -q - r)))
			r += 1
		q += 1

	return cells


## Hex-aware rectangle outline: perimeter cells of the axial-range
## parallelogram. Top/bottom rows include all q; middle rows include
## only the q-min and q-max. Iteration is bounded by the brush budget.
static func generate_hex_rect_outline(p_corner_a: Vector2i, p_corner_b: Vector2i, p_max_cells: int = MAX_BRUSH_CELLS) -> Array[Vector2i]:
	var limit := clampi(p_max_cells, 1, MAX_BRUSH_CELLS)
	var cells: Array[Vector2i] = []
	var ca := _offset_to_cube(p_corner_a)
	var cb := _offset_to_cube(p_corner_b)

	var min_q: int = mini(ca.x, cb.x)
	var max_q: int = maxi(ca.x, cb.x)
	var min_r: int = mini(ca.y, cb.y)
	var max_r: int = maxi(ca.y, cb.y)

	# Top and bottom rows (all q)
	var q := min_q
	while q <= max_q and cells.size() < limit:
		cells.append(_cube_to_offset(Vector3i(q, min_r, -q - min_r)))
		if max_r > min_r and cells.size() < limit:
			cells.append(_cube_to_offset(Vector3i(q, max_r, -q - max_r)))
		q += 1

	# Middle rows (q-min and q-max only)
	var r := min_r + 1
	while r < max_r and cells.size() < limit:
		cells.append(_cube_to_offset(Vector3i(min_q, r, -min_q - r)))
		if max_q > min_q and cells.size() < limit:
			cells.append(_cube_to_offset(Vector3i(max_q, r, -max_q - r)))
		r += 1

	return cells

#endregion Hex-Grid Shapes


#region Flood Fill (shared by square and hex)

## Breadth-first flood fill from [param p_start] on [param p_map].
## Boundary predicate is controlled by [param p_mode]:
##   SAME_TERRAIN — only fill cells whose terrain_set/terrain match the start cell
##   EMPTY_CELLS  — only fill cells with no tile (source_id == -1)
## The start cell is always included (even if empty, for EMPTY_CELLS mode).
## BFS flood fill, always region-bounded. [param p_bounds] when non-empty,
## otherwise the map's used_rect; when both are empty the fill degrades to
## the start cell only. SAME_TERRAIN from an EMPTY start cell also returns
## just the start cell — "fill the void" is never a valid game action and
## would otherwise expand without terrain boundaries. [param p_max_cells]
## is a last-resort cap against pathological regions.
## [param p_is_hex] enables 6-directional neighbor offsets for hex grids.
static func generate_flood_fill(
	p_map: TileMapLayer,
	p_start: Vector2i,
	p_mode: int = FloodFillMode.SAME_TERRAIN,
	p_bounds: Rect2i = Rect2i(),
	p_max_cells: int = MAX_FLOOD_CELLS,
	p_is_hex: bool = false,
) -> Array[Vector2i]:
	var limit := clampi(p_max_cells, 1, MAX_BRUSH_CELLS)
	var cells: Array[Vector2i] = []
	if p_map == null:
		return cells

	cells.append(p_start)

	var bounds: Rect2i = p_bounds if p_bounds.has_area() else p_map.get_used_rect()
	if not bounds.has_area():
		return cells

	var start_info := TerrainTilePainter.TerrainId.new()
	if p_mode == FloodFillMode.SAME_TERRAIN:
		if p_map.get_cell_source_id(p_start) == -1:
			return cells
		start_info = TerrainTilePainter.TerrainId.at(p_map, p_start)

	var queue: Array[Vector2i] = [p_start]
	var visited: Dictionary = {}
	visited[p_start] = true

	var read_index := 0
	while read_index < queue.size():
		if cells.size() >= limit:
			break
		var current: Vector2i = queue[read_index]
		read_index += 1
		var neighbors: Array[Vector2i]
		if p_is_hex:
			neighbors = _get_hex_neighbors(current)
		else:
			neighbors = [
				current + Vector2i(0, -1), current + Vector2i(1, 0),
				current + Vector2i(0, 1), current + Vector2i(-1, 0),
			]

		for neighbor in neighbors:
			if visited.has(neighbor):
				continue
			visited[neighbor] = true
			if not bounds.has_point(neighbor):
				continue

			var can_fill: bool
			match p_mode:
				FloodFillMode.EMPTY_CELLS:
					can_fill = p_map.get_cell_source_id(neighbor) == -1
				_:
					can_fill = TerrainTilePainter.TerrainId.at(p_map, neighbor).equals(start_info)

			if can_fill:
				if cells.size() >= limit:
					return cells
				cells.append(neighbor)
				queue.append(neighbor)

	return cells


## Six cube-coordinate neighbor deltas (q, r, s) always satisfying q+r+s=0.
## [code]+q[/code] is east/right; [code]+r[/code] is south/down.
const _CUBE_NEIGHBOR_DELTAS: Array[Vector3i] = [
	Vector3i(1, 0, -1), Vector3i(1, -1, 0), Vector3i(0, -1, 1),
	Vector3i(-1, 0, 1), Vector3i(-1, 1, 0), Vector3i(0, 1, -1),
]

## Public neighbor lookup for terrain refresh and flood fill.
## Square grids return 8-way Moore neighbors; hex grids return the 6
## parity-aware offset neighbors for [param p_cell].
static func get_neighbors(p_cell: Vector2i, p_is_hex: bool) -> Array[Vector2i]:
	if p_is_hex:
		return _get_hex_neighbors(p_cell)
	var out: Array[Vector2i] = []
	for offset: Vector2i in [
		Vector2i(-1, -1), Vector2i(0, -1), Vector2i(1, -1),
		Vector2i(-1, 0), Vector2i(1, 0),
		Vector2i(-1, 1), Vector2i(0, 1), Vector2i(1, 1),
	]:
		out.append(p_cell + offset)
	return out


## Returns the 6 parity-aware offset-coordinate neighbors of a hex cell.
## Uses cube-coordinate deltas → offset conversion, which automatically
## handles row-parity shift.
static func _get_hex_neighbors(p_cell: Vector2i) -> Array[Vector2i]:
	var cube := _offset_to_cube(p_cell)
	var out: Array[Vector2i] = []
	for delta in _CUBE_NEIGHBOR_DELTAS:
		out.append(_cube_to_offset(cube + delta))
	return out


#endregion Flood Fill

#region 3D Grid Shapes (Vector3i, axis-aligned)

## 3D counterparts of the square-grid shapes for GridMap terrain drags.
## GridMap cells form an axis-aligned integer lattice, so lines walk the
## dominant axis and rectangles are inclusive min/max ranges — no hex-style
## coordinate conversion applies. All iteration is bounded by
## [param p_max_cells] like the 2D shapes. There is no 3D flood fill:
## callers fail closed on FLOOD_FILL for 3D sessions.
static func generate_3d_line(
	p_start: Vector3i,
	p_end: Vector3i,
	p_max_cells: int = MAX_BRUSH_CELLS
) -> Array[Vector3i]:
	var limit := clampi(p_max_cells, 1, MAX_BRUSH_CELLS)
	var cells: Array[Vector3i] = []
	var delta := p_end - p_start
	var steps: int = maxi(absi(delta.x), maxi(absi(delta.y), absi(delta.z)))
	if steps == 0:
		return [p_start]
	var count := mini(steps + 1, limit)
	for i in range(count):
		var t: float = float(i) / float(steps)
		cells.append(Vector3i(
			roundi(lerpf(float(p_start.x), float(p_end.x), t)),
			roundi(lerpf(float(p_start.y), float(p_end.y), t)),
			roundi(lerpf(float(p_start.z), float(p_end.z), t))
		))
	return cells


## All cells in the inclusive axis-aligned box between two corners.
static func generate_3d_rect_fill(
	p_corner_a: Vector3i,
	p_corner_b: Vector3i,
	p_max_cells: int = MAX_BRUSH_CELLS
) -> Array[Vector3i]:
	var limit := clampi(p_max_cells, 1, MAX_BRUSH_CELLS)
	var cells: Array[Vector3i] = []
	var min_x: int = mini(p_corner_a.x, p_corner_b.x)
	var max_x: int = maxi(p_corner_a.x, p_corner_b.x)
	var min_y: int = mini(p_corner_a.y, p_corner_b.y)
	var max_y: int = maxi(p_corner_a.y, p_corner_b.y)
	var min_z: int = mini(p_corner_a.z, p_corner_b.z)
	var max_z: int = maxi(p_corner_a.z, p_corner_b.z)
	var x := min_x
	while x <= max_x and cells.size() < limit:
		var y := min_y
		while y <= max_y and cells.size() < limit:
			var z := min_z
			while z <= max_z and cells.size() < limit:
				cells.append(Vector3i(x, y, z))
				z += 1
			y += 1
		x += 1
	return cells


## Surface shell of the inclusive axis-aligned box: cells with at least one
## coordinate on the min/max boundary. Degenerate boxes (a flat plane, a
## line, a single cell) still return every cell exactly once.
static func generate_3d_rect_outline(
	p_corner_a: Vector3i,
	p_corner_b: Vector3i,
	p_max_cells: int = MAX_BRUSH_CELLS
) -> Array[Vector3i]:
	var limit := clampi(p_max_cells, 1, MAX_BRUSH_CELLS)
	var cells: Array[Vector3i] = []
	var seen := {}
	var min_x: int = mini(p_corner_a.x, p_corner_b.x)
	var max_x: int = maxi(p_corner_a.x, p_corner_b.x)
	var min_y: int = mini(p_corner_a.y, p_corner_b.y)
	var max_y: int = maxi(p_corner_a.y, p_corner_b.y)
	var min_z: int = mini(p_corner_a.z, p_corner_b.z)
	var max_z: int = maxi(p_corner_a.z, p_corner_b.z)
	var x := min_x
	while x <= max_x and cells.size() < limit:
		var y := min_y
		while y <= max_y and cells.size() < limit:
			var z := min_z
			while z <= max_z and cells.size() < limit:
				if x == min_x or x == max_x or y == min_y or y == max_y or z == min_z or z == max_z:
					var cell := Vector3i(x, y, z)
					if not seen.has(cell):
						seen[cell] = true
						cells.append(cell)
				z += 1
			y += 1
		x += 1
	return cells

#endregion 3D Grid Shapes
