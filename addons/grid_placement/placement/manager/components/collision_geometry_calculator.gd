## Stateless collision geometry math: Sutherland-Hodgman polygon clipping for
## polygon-rectangle overlap, plus shoelace area and point/intersection tests.
## Clipping handles both convex and concave polygons.
##
## The polygon clips against the four rectangle boundaries in turn; the area of
## the result decides whether the overlap meets the threshold. Default
## thresholds: 0.01 edge epsilon and 0.05 minimum overlap ratio, so sub-5%
## micro-overlaps are ignored.
##
## All clipping methods are public for unit testing.
class_name CollisionGeometryCalculator
extends RefCounted

# Diagnostic toggle for per-tile overlap logging; tests enable it at runtime.
# Prints stay gated to near-threshold cases.
static var debug_polygon_overlap: bool = false

# Relative area tolerance: tolerance = tile_area * AREA_REL_EPS. Absorbs
# floating-point and sanitization error on rotated/skewed clips so valid
# overlaps just below the threshold are not missed.

const AREA_REL_EPS: float = 0.01  # 1% of tile area as relative tolerance

# Absolute area tolerance in square units, independent of tile size. Covers
# thin slivers at steep angles (45, 60) that lose a few square units during
# clipping and sanitization. Combined tolerance =
# (tile_area * AREA_REL_EPS) + AREA_ABS_EPS.
const AREA_ABS_EPS: float = 1.0   # 1.0 square units as absolute tolerance

## Tile coordinates overlapping [param polygon]. Isometric tiles require
## [param tile_map_layer] for coordinate transforms.
static func calculate_tile_overlap(
	polygon: PackedVector2Array,
	tile_size: Vector2,
	tile_type: TileSet.TileShape,
	tile_map_layer: TileMapLayer,
	epsilon: float = 0.01,
	min_overlap_ratio: float = 0.05
) -> Array[Vector2i]:

	if polygon.is_empty():
		return []

	if tile_map_layer != null:
		# Prefer map-aware calculation (square, iso, hex) when a layer is present.
		if tile_type == TileSet.TILE_SHAPE_ISOMETRIC:
			return _calculate_isometric_tile_overlap(polygon, tile_map_layer, epsilon, min_overlap_ratio)
		if tile_type == TileSet.TILE_SHAPE_HEXAGON:
			return _calculate_hex_tile_overlap(polygon, tile_map_layer, epsilon, min_overlap_ratio)
		return _calculate_square_tile_overlap(polygon, tile_size, epsilon, min_overlap_ratio, tile_map_layer)

	# No layer: numeric-only implementation.
	return calculate_tile_overlap_numeric(polygon, tile_size, tile_type, epsilon, min_overlap_ratio)

## Numeric-only tile overlap, for unit tests and callers that manage map
## transforms themselves.
static func calculate_tile_overlap_numeric(
	polygon: PackedVector2Array,
	tile_size: Vector2,
	tile_type: TileSet.TileShape,
	epsilon: float = 0.01,
	min_overlap_ratio: float = 0.05
) -> Array[Vector2i]:
	var overlapped_tiles: Array[Vector2i] = []
	if polygon.is_empty():
		return overlapped_tiles

	if tile_type == TileSet.TILE_SHAPE_ISOMETRIC:
		# Isometric needs a TileMapLayer; fail closed.
		return overlapped_tiles

	# Square tiles: iterate world-space bounds divided by tile_size.
	var bounds := _get_polygon_bounds(polygon)
	var start_tile := Vector2i(floor(bounds.position.x / tile_size.x), floor(bounds.position.y / tile_size.y))
	var end_tile := Vector2i(ceil((bounds.position.x + bounds.size.x) / tile_size.x), ceil((bounds.position.y + bounds.size.y) / tile_size.y))

	for x in range(start_tile.x, end_tile.x):
		for y in range(start_tile.y, end_tile.y):
			var tile_pos := Vector2i(x, y)
			var tile_world_center := Vector2(tile_pos.x * tile_size.x + tile_size.x * 0.5, tile_pos.y * tile_size.y + tile_size.y * 0.5)
			var tile_rect := Rect2(tile_world_center - tile_size * 0.5, tile_size)
			if polygon_overlaps_rect(polygon, tile_rect, epsilon, min_overlap_ratio):
				overlapped_tiles.append(tile_pos)

	return overlapped_tiles

## Square-tile overlap.
static func _calculate_square_tile_overlap(
	polygon: PackedVector2Array,
	tile_size: Vector2,
	epsilon: float,
	min_overlap_ratio: float,
	tile_map_layer: TileMapLayer
) -> Array[Vector2i]:
	var overlapped_tiles: Array[Vector2i] = []

	var bounds := _get_polygon_bounds(polygon)

	# Iteration range respects map transforms.
	var tile_range := CollisionGeometryUtils.compute_tile_iteration_range(bounds, tile_map_layer)
	var start_tile := tile_range.position
	var end_exclusive := tile_range.end

	for x in range(start_tile.x, end_exclusive.x):
		for y in range(start_tile.y, end_exclusive.y):
			var tile_pos := Vector2i(x, y)
			var tile_world_center := tile_map_layer.to_global(tile_map_layer.map_to_local(tile_pos))
			var tile_size_vec: Vector2 = Vector2(tile_map_layer.tile_set.tile_size) if tile_map_layer.tile_set else tile_size
			var tile_rect := Rect2(tile_world_center - tile_size_vec * 0.5, tile_size_vec)

			if polygon_overlaps_rect(polygon, tile_rect, epsilon, min_overlap_ratio):
				overlapped_tiles.append(tile_pos)

	return overlapped_tiles

## Tile span covering a world-space bounds rect through the layer transform.
## Shared by the isometric and hex overlap calculators.
static func _tile_span_for_world_bounds(bounds: Rect2, tile_map_layer: TileMapLayer) -> Rect2i:
	var top_left_world := bounds.position
	var bottom_right_world := bounds.position + bounds.size
	var top_right_world := Vector2(bottom_right_world.x, top_left_world.y)
	var bottom_left_world := Vector2(top_left_world.x, bottom_right_world.y)
	var corners_tile: Array[Vector2i] = [
		tile_map_layer.local_to_map(tile_map_layer.to_local(top_left_world)),
		tile_map_layer.local_to_map(tile_map_layer.to_local(top_right_world)),
		tile_map_layer.local_to_map(tile_map_layer.to_local(bottom_left_world)),
		tile_map_layer.local_to_map(tile_map_layer.to_local(bottom_right_world))
	]
	var min_tile_x := corners_tile[0].x
	var max_tile_x := corners_tile[0].x
	var min_tile_y := corners_tile[0].y
	var max_tile_y := corners_tile[0].y
	for corner in corners_tile:
		min_tile_x = min(min_tile_x, corner.x)
		max_tile_x = max(max_tile_x, corner.x)
		min_tile_y = min(min_tile_y, corner.y)
		max_tile_y = max(max_tile_y, corner.y)
	return Rect2i(min_tile_x, min_tile_y, max_tile_x - min_tile_x + 1, max_tile_y - min_tile_y + 1)

## Isometric-tile overlap via TileMapLayer coordinate transforms.
static func _calculate_isometric_tile_overlap(
	polygon: PackedVector2Array,
	tile_map_layer: TileMapLayer,
	epsilon: float,
	min_overlap_ratio: float
) -> Array[Vector2i]:
	var overlapped_tiles: Array[Vector2i] = []

	var bounds := _get_polygon_bounds(polygon)
	var span := _tile_span_for_world_bounds(bounds, tile_map_layer)

	# No padding: the previous one-tile pad caused false positives on single-tile
	# diamond buildings, and the 5% threshold handles edge cases.

	for x in range(span.position.x, span.end.x):
		for y in range(span.position.y, span.end.y):
			var tile_pos := Vector2i(x, y)

			var tile_world_center := tile_map_layer.to_global(tile_map_layer.map_to_local(tile_pos))
			var tile_size := Vector2(tile_map_layer.tile_set.tile_size) if tile_map_layer.tile_set else Vector2(16, 16)

			# Diamond polygon (top/right/bottom/left) approximates the iso cell.

			var half_width := tile_size.x * 0.5
			var half_height := tile_size.y * 0.5
			var tile_diamond := PackedVector2Array([
				tile_world_center + Vector2(0, -half_height),      # Top
				tile_world_center + Vector2(half_width, 0),        # Right
				tile_world_center + Vector2(0, half_height),       # Bottom
				tile_world_center + Vector2(-half_width, 0)        # Left
			])

			if polygons_overlap(polygon, tile_diamond, min_overlap_ratio, tile_size.x * tile_size.y):
				overlapped_tiles.append(tile_pos)

	return overlapped_tiles

## Hex-tile overlap using a pointy-top hexagon (area = 3/4 * w * h).
static func _calculate_hex_tile_overlap(
	polygon: PackedVector2Array,
	tile_map_layer: TileMapLayer,
	epsilon: float,
	min_overlap_ratio: float
) -> Array[Vector2i]:
	var overlapped_tiles: Array[Vector2i] = []

	var bounds := _get_polygon_bounds(polygon)
	var span := _tile_span_for_world_bounds(bounds, tile_map_layer)

	# Pad one cell: interlocking hexes can overlap a neighbor centered outside
	# the polygon bounds.
	for x in range(span.position.x - 1, span.end.x + 1):
		for y in range(span.position.y - 1, span.end.y + 1):
			var tile_pos := Vector2i(x, y)
			var tile_world_center := tile_map_layer.to_global(tile_map_layer.map_to_local(tile_pos))
			var tile_size := Vector2(tile_map_layer.tile_set.tile_size) if tile_map_layer.tile_set else Vector2(16, 16)
			# Pointy-top hexagon centered on the cell.
			var half_w := tile_size.x * 0.5
			var quarter_h := tile_size.y * 0.25
			var half_h := tile_size.y * 0.5
			var tile_hex := PackedVector2Array([
				tile_world_center + Vector2(0.0, -half_h),       # top
				tile_world_center + Vector2(half_w, -quarter_h), # upper-right
				tile_world_center + Vector2(half_w, quarter_h),  # lower-right
				tile_world_center + Vector2(0.0, half_h),        # bottom
				tile_world_center + Vector2(-half_w, quarter_h), # lower-left
				tile_world_center + Vector2(-half_w, -quarter_h) # upper-left
			])

			if polygons_overlap(polygon, tile_hex, min_overlap_ratio, tile_size.x * tile_size.y * 0.75):
				overlapped_tiles.append(tile_pos)

	return overlapped_tiles

## Axis-aligned bounds of a polygon.
static func _get_polygon_bounds(polygon: PackedVector2Array) -> Rect2:
	if polygon.is_empty():
		return Rect2()

	var min_x := polygon[0].x
	var min_y := polygon[0].y
	var max_x := polygon[0].x
	var max_y := polygon[0].y

	for point in polygon:
		min_x = min(min_x, point.x)
		min_y = min(min_y, point.y)
		max_x = max(max_x, point.x)
		max_y = max(max_y, point.y)

	return Rect2(min_x, min_y, max_x - min_x, max_y - min_y)

## Clips a polygon against one edge, for polygon-to-polygon clipping.
## Public for testing.
static func _clip_polygon_to_edge(polygon: PackedVector2Array, edge_start: Vector2, edge_end: Vector2) -> PackedVector2Array:
	if polygon.size() < 3:
		return PackedVector2Array()

	var output: PackedVector2Array = PackedVector2Array()
	var edge_vec := edge_end - edge_start
	var edge_normal := Vector2(-edge_vec.y, edge_vec.x).normalized()  # Left-hand normal.

	var prev := polygon[polygon.size() - 1]
	var prev_inside := (prev - edge_start).dot(edge_normal) >= -0.0001

	for curr in polygon:
		var curr_inside := (curr - edge_start).dot(edge_normal) >= -0.0001

		if curr_inside:
			if not prev_inside:
				# Entering: add the intersection point.
				var intersection := _line_intersection(prev, curr, edge_start, edge_end)
				if intersection != Vector2.INF:
					output.append(intersection)
			output.append(curr)
		elif prev_inside:
			# Leaving: add the intersection point.
			var intersection := _line_intersection(prev, curr, edge_start, edge_end)
			if intersection != Vector2.INF:
				output.append(intersection)

		prev = curr
		prev_inside = curr_inside

	return output

## Intersection of two segments, or Vector2.INF when parallel.
static func _line_intersection(p1: Vector2, p2: Vector2, p3: Vector2, p4: Vector2) -> Vector2:
	var denominator := (p4.y - p3.y) * (p2.x - p1.x) - (p4.x - p3.x) * (p2.y - p1.y)
	if abs(denominator) < 0.0001:
		return Vector2.INF  # Parallel.

	var ua := ((p4.x - p3.x) * (p1.y - p3.y) - (p4.y - p3.y) * (p1.x - p3.x)) / denominator
	var intersection := p1 + ua * (p2 - p1)
	return intersection

## True when the clipped overlap area meets [param min_overlap_ratio].
static func polygons_overlap(poly1: PackedVector2Array, poly2: PackedVector2Array, min_overlap_ratio: float, reference_area: float) -> bool:
	if poly1.size() < 3 or poly2.size() < 3:
		return false

	# Clip poly1 against poly2 with Sutherland-Hodgman.
	var clipped := poly1
	for i in range(poly2.size()):
		var edge_start := poly2[i]
		var edge_end := poly2[(i + 1) % poly2.size()]
		clipped = _clip_polygon_to_edge(clipped, edge_start, edge_end)
		if clipped.size() < 3:
			return false

	# Sanitize, then measure area.
	clipped = _sanitize_polygon(clipped)
	if clipped.size() < 3:
		return false

	var overlap_area := polygon_area(clipped)
	var min_area := reference_area * clampf(min_overlap_ratio, 0.0, 1.0)

	# Epsilon tolerance applies only to small overlaps.
	var area_eps: float = 0.0
	if min_overlap_ratio <= 0.05:
		area_eps = reference_area * AREA_REL_EPS + AREA_ABS_EPS
	var adjusted_min_area := max(0.0, min_area - area_eps)

	return overlap_area >= adjusted_min_area

## True when the polygon covers enough of [param rect] to count as overlap:
## bounding-box reject, Sutherland-Hodgman clip, shoelace area, then threshold
## ([param min_overlap_ratio] * rect area). Handles convex and concave shapes.
static func polygon_overlaps_rect(polygon: PackedVector2Array, rect: Rect2, epsilon: float, min_overlap_ratio: float) -> bool:
	# Bounds reject first.
	var poly_bounds := _get_polygon_bounds(polygon)
	if not poly_bounds.intersects(rect, true):
		return false

	var clipped := clip_polygon_to_rect(polygon, rect)
	# Remove duplicate and collinear points before measuring.
	clipped = _sanitize_polygon(clipped)
	if clipped.size() < 3:
		return false
	var area := polygon_area(clipped)
	var rect_area := rect.size.x * rect.size.y
	var min_area: float = rect_area * clamp(min_overlap_ratio, 0.0, 1.0)

	# Epsilon tolerates clip/sanitize rounding on tiny slivers, but only for
	# thresholds <= 5%; stricter callers keep an exact comparison.
	var area_eps: float = 0.0
	if min_overlap_ratio <= 0.05:
		area_eps = rect_area * AREA_REL_EPS + AREA_ABS_EPS
	var adjusted_min_area: float = max(0.0, min_area - area_eps)

	# Print only near-threshold cases, keeping output focused on borderline slivers.

	var debug_near_threshold := false
	if area_eps > 0.0:
		debug_near_threshold = abs(area - min_area) <= (area_eps * 2.0)
	var debug_condition := debug_polygon_overlap and debug_near_threshold
	if debug_condition:
		PlacementLogger.verbose("[DBG] polygon_overlaps_rect: rect=%s poly_bounds=%s clipped_size=%s clipped=%s area=%s min_area=%s area_eps=%s adjusted_min_area=%s" % [str(rect), str(poly_bounds), str(clipped.size()), str(clipped), str(area), str(min_area), str(area_eps), str(adjusted_min_area)])
	var result := area >= adjusted_min_area
	if debug_condition:
		PlacementLogger.verbose("[DBG] polygon_overlaps_rect result=%s" % str(result))
	return result

## Removes duplicate consecutive and collinear middle points.
static func _sanitize_polygon(polygon: PackedVector2Array) -> PackedVector2Array:
	var out: PackedVector2Array = PackedVector2Array()
	var n := polygon.size()
	if n == 0:
		return out

	# Consecutive duplicates within epsilon.
	var eps := 0.0001
	var last: Vector2 = polygon[0]
	out.append(last)
	for i in range(1, n):
		var p: Vector2 = polygon[i]
		if (p - last).length() > eps:
			out.append(p)
			last = p

	if out.size() < 3:
		return PackedVector2Array()

	# Collinear middle points.
	var cleaned: PackedVector2Array = PackedVector2Array()
	var m := out.size()
	for i in range(m):
		var a := out[(i - 1 + m) % m]
		var b := out[i]
		var c := out[(i + 1) % m]
		var cross := (b - a).cross(c - b)
		if abs(cross) > eps:
			cleaned.append(b)

	return cleaned

## Clips [param polygon] to an axis-aligned [param rect] with the
## Sutherland-Hodgman algorithm. Each boundary produces a polygon inside that
## boundary, so the final result is the intersection. Works for convex and
## concave input. Public for testing.
static func clip_polygon_to_rect(polygon: PackedVector2Array, rect: Rect2) -> PackedVector2Array:
	var output := polygon
	if output.is_empty():
		return output

	var left := rect.position.x
	var right := rect.position.x + rect.size.x
	var top := rect.position.y
	var bottom := rect.position.y + rect.size.y

	for boundary in [0,1,2,3]:
		if output.is_empty():
			break
		var result: PackedVector2Array = PackedVector2Array()
		var prev: Vector2 = output[output.size()-1]
		var prev_inside := point_inside_boundary(prev, boundary, left, right, top, bottom)
		for curr in output:
			var curr_inside := point_inside_boundary(curr, boundary, left, right, top, bottom)
			if curr_inside:
				if not prev_inside:
					result.append(_compute_intersection(prev, curr, boundary, left, right, top, bottom))
				result.append(curr)
			elif prev_inside:
				result.append(_compute_intersection(prev, curr, boundary, left, right, top, bottom))
			prev = curr
			prev_inside = curr_inside
		output = result
	return output

## True when [param p] is inside the clipping boundary. Boundary mapping:
## 0=left, 1=right, 2=top, 3=bottom. Small epsilon keeps checking inclusive.
## Public for testing.
static func point_inside_boundary(p: Vector2, boundary: int, left: float, right: float, top: float, bottom: float) -> bool:
	match boundary:
		0:
			return p.x >= left - 0.0001 # left.
		1:
			return p.x <= right + 0.0001 # right.
		2:
			return p.y >= top - 0.0001 # top.
		3:
			return p.y <= bottom + 0.0001 # bottom.
		_:
			return true

static func _compute_intersection(a: Vector2, b: Vector2, boundary: int, left: float, right: float, top: float, bottom: float) -> Vector2:
	var t := 0.0
	match boundary:
		0: # left
			if abs(b.x - a.x) < 0.0001:
				return Vector2(left, a.y)
			t = (left - a.x) / (b.x - a.x)
			return a + (b - a) * t
		1: # right
			if abs(b.x - a.x) < 0.0001:
				return Vector2(right, a.y)
			t = (right - a.x) / (b.x - a.x)
			return a + (b - a) * t
		2: # top
			if abs(b.y - a.y) < 0.0001:
				return Vector2(a.x, top)
			t = (top - a.y) / (b.y - a.y)
			return a + (b - a) * t
		3: # bottom
			if abs(b.y - a.y) < 0.0001:
				return Vector2(a.x, bottom)
			t = (bottom - a.y) / (b.y - a.y)
			return a + (b - a) * t
		_:
			return a

## Shoelace polygon area, returned as an absolute (positive) value. Public for
## testing.
static func polygon_area(polygon: PackedVector2Array) -> float:
	var n := polygon.size()
	if n < 3:
		return 0.0
	var sum := 0.0
	for i in range(n):
		var a: Vector2 = polygon[i]
		var b: Vector2 = polygon[(i + 1) % n]
		sum += a.x * b.y - b.x * a.y
	return abs(sum) * 0.5

## Ray-cast point-in-polygon test. Public for testing.
## NOTE: not Geometry2D.is_point_in_polygon — the native answers boundary
## centers differently and the concave filter (polygon_tile_mapper) depends
## on this exact behavior (pinned by test_concave_polygon_tile_distribution).
static func point_in_polygon(point: Vector2, polygon: PackedVector2Array) -> bool:
	if polygon.size() < 3:
		return false

	var inside := false
	var j := polygon.size() - 1

	for i in range(polygon.size()):
		if ((polygon[i].y > point.y) != (polygon[j].y > point.y)) and \
		   (point.x < (polygon[j].x - polygon[i].x) * (point.y - polygon[i].y) / (polygon[j].y - polygon[i].y) + polygon[i].x):
			inside = !inside
		j = i

	return inside
