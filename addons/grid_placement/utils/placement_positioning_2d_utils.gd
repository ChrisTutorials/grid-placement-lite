## Static 2D grid positioning helpers: world/viewport/tile conversion, tile-
## center movement, viewport-center snapping, distance-limited movement, and
## direction-to-tile-delta. Pure functions, extracted from GridPositioner2D.
##
## [b]Camera2D required[/b] for screen-to-world projection: without a current
## enabled Camera2D, projection returns a non-finite position.
class_name PlacementPositioning2DUtils
extends RefCounted

## Invalid-tile sentinel for failed paths; real coordinates never alias it.
const _INVALID_TILE := Vector2i(-2147483648, -2147483648)
const _PROJECTION_OK := &""
const _PROJECTION_VIEWPORT_MISSING := &"viewport_missing"
const _PROJECTION_CAMERA_MISSING := &"camera_missing"
const _PROJECTION_CAMERA_DISABLED := &"camera_disabled"
const _PROJECTION_CAMERA_NOT_CURRENT := &"camera_not_current"

## Projection result with explicit success/error; world origin stays a normal value.
class _ProjectionResult extends RefCounted:
	var success: bool
	var world_position: Vector2
	var error: StringName

	func _init(p_success: bool, p_world_position: Vector2, p_error: StringName = _PROJECTION_OK) -> void:
		success = p_success
		world_position = p_world_position
		error = p_error

## Converts a world position to tile coordinates on [param map].
## [return] The tile coordinate, or the invalid sentinel for non-finite input or
## a surface with no [TileSet] yet — a fresh rig is enabled before the buyer
## paints, and Godot errors on map<>local conversions without a TileSet (#1954).
static func get_tile_from_global_position(global_position: Vector2, map: TileMapLayer) -> Vector2i:
	if not _is_valid_world_position(global_position) or map == null or map.tile_set == null:
		return _INVALID_TILE
	var map_position := map.to_local(global_position)
	return map.local_to_map(map_position)

## Centers [param node] on [param tile] using [param map] conversions.
## [return] The tile the node was moved to, or the invalid sentinel when there is
## no tile to seat on (an unpainted surface) — the node is left where it is.
static func move_to_tile_center(node: Node2D, tile: Vector2i, map: TileMapLayer) -> Vector2i:
	if tile == _INVALID_TILE or map == null or map.tile_set == null:
		return _INVALID_TILE
	# Godot 4.x map_to_local() returns the tile CENTER, not top-left. Adding a
	# tile_size * 0.5 offset caused 17 grid_positioner_input_test failures; do not
	# modify without running the coordinate regression tests.
	var tile_center_local := map.map_to_local(tile)
	var tile_center_global := map.to_global(tile_center_local)
	node.global_position = tile_center_global
	return tile

## Seats an object root on [param p_tile] per [param p_anchor_mode] (see
## [enum ScenePlacementEntry.CellAnchorMode]), using the same independent-axis
## seat as preview/manipulation. [param p_anchor_mode] must already be resolved
## from entry/settings INHERIT. [return] The tile seated on.
static func seat_object_on_cell(
	node: Node2D,
	tile: Vector2i,
	p_map: TileMapLayer,
	p_anchor_mode: ScenePlacementEntry.CellAnchorMode,
) -> Vector2i:
	move_to_tile_center(node, tile, p_map)
	node.global_position += ScenePlacementEntry.cell_anchor_offset(p_anchor_mode, p_map.tile_set.tile_size)
	return tile

## Moves [param node] to the closest valid tile, constraining to adjacency
## distance when settings.limit_to_adjacent. [param source] anchors the
## adjacency query. [return] The tile moved to.
static func move_to_closest_valid_tile_center(node: Node2D, target_tile: Vector2i, source: Node2D, map: TileMapLayer, settings: GridTargetingSettings) -> Vector2i:
	if target_tile == _INVALID_TILE:
		return _INVALID_TILE
	var used_rect: Rect2i = map.get_used_rect()
	var resolved_tile: Vector2i = target_tile

	if settings != null and settings.limit_to_adjacent and is_instance_valid(source):
		resolved_tile = limit_tile_to_max_distance(source, target_tile, map, settings, used_rect)
	else:
		resolved_tile = snap_tile_to_region(target_tile, used_rect)

	move_to_tile_center(node, resolved_tile, map)
	return resolved_tile

## Clamps [param target_tile] to [param settings].max_tile_distance from
## [param source]. [param region] is an optional precomputed map region;
## [param astar_grid] honours path constraints, falling back to a heuristic.
static func limit_tile_to_max_distance(source: Node2D, target_tile: Vector2i, map: TileMapLayer, settings: GridTargetingSettings, region: Rect2i = Rect2i(), astar_grid: AStarGrid2D = null) -> Vector2i:
	if target_tile == _INVALID_TILE:
		return _INVALID_TILE
	if map == null:
		return target_tile

	var effective_region := region
	if effective_region.size == Vector2i.ZERO:
		effective_region = map.get_used_rect()

	var snapped_target := snap_tile_to_region(target_tile, effective_region)
	if settings == null or not settings.limit_to_adjacent or not is_instance_valid(source):
		return snapped_target

	var max_steps := max(settings.max_tile_distance, 0)
	if max_steps == 0:
		return snap_tile_to_region(get_tile_from_node_position(source, map), effective_region)

	if astar_grid != null:
		var astar_result := _limit_using_astar(source, snapped_target, map, astar_grid, max_steps, effective_region)
		if astar_result != null:
			return astar_result

	return _limit_via_step(source, snapped_target, map, max_steps, settings.diagonal_mode, effective_region)

## True when [param region] is non-empty with positive size.
static func is_region_valid(region: Rect2i) -> bool:
	return region != Rect2i() and region.size.x > 0 and region.size.y > 0

## Clamps [param tile] into [param region] bounds.
## [return] The snapped tile, or the original when the region is invalid.
static func snap_tile_to_region(tile: Vector2i, region: Rect2i) -> Vector2i:
	if tile == _INVALID_TILE:
		return _INVALID_TILE
	if not is_region_valid(region):
		return tile
	var min_x := region.position.x
	var max_x := region.position.x + region.size.x - 1
	var min_y := region.position.y
	var max_y := region.position.y + region.size.y - 1
	var snapped := tile
	snapped.x = clamp(snapped.x, min_x, max_x)
	snapped.y = clamp(snapped.y, min_y, max_y)
	return snapped

## Converts [param node]'s global position to its tile coordinate.
## [return] The tile, or Vector2i.ZERO when inputs are invalid.
static func get_tile_from_node_position(node: Node2D, map: TileMapLayer) -> Vector2i:
	if node == null or map == null:
		return Vector2i.ZERO
	var local := map.to_local(node.global_position)
	return map.local_to_map(local)

static func _limit_using_astar(source: Node2D, target_tile: Vector2i, map: TileMapLayer, astar_grid: AStarGrid2D, max_steps: int, region: Rect2i) -> Variant:
	if astar_grid == null:
		return null
	var source_tile := get_tile_from_node_position(source, map)
	if not astar_grid.is_in_bounds(source_tile.x, source_tile.y):
		return null
	if not astar_grid.is_in_bounds(target_tile.x, target_tile.y):
		return null
	var path: PackedVector2Array = astar_grid.get_point_path(source_tile, target_tile)
	if path.is_empty():
		return snap_tile_to_region(source_tile, region)
	var index := clamp(max_steps, 0, path.size() - 1)
	var waypoint: Vector2 = path[index]
	var tile := Vector2i(int(round(waypoint.x)), int(round(waypoint.y)))
	return snap_tile_to_region(tile, region)

static func _limit_via_step(source: Node2D, target_tile: Vector2i, map: TileMapLayer, max_steps: int, diagonal_mode: int, region: Rect2i) -> Vector2i:
	var current := get_tile_from_node_position(source, map)
	if max_steps <= 0:
		return snap_tile_to_region(current, region)
	var steps := max_steps
	while steps > 0 and current != target_tile:
		var step := step_toward(current, target_tile, diagonal_mode)
		if step == Vector2i.ZERO:
			break
		current += step
		steps -= 1
	return snap_tile_to_region(current, region)

static func step_toward(current: Vector2i, target: Vector2i, diagonal_mode: int) -> Vector2i:
	var dx := target.x - current.x
	var dy := target.y - current.y
	if dx == 0 and dy == 0:
		return Vector2i.ZERO
	var step_x := 0
	var step_y := 0
	if dx > 0:
		step_x = 1
	elif dx < 0:
		step_x = -1
	if dy > 0:
		step_y = 1
	elif dy < 0:
		step_y = -1
	if diagonal_mode == AStarGrid2D.DiagonalMode.DIAGONAL_MODE_NEVER and step_x != 0 and step_y != 0:
		if abs(dx) >= abs(dy):
			step_y = 0
		else:
			step_x = 0
	return Vector2i(step_x, step_y)

## Converts screen coordinates to world coordinates via the viewport's canvas
## transform. Requires a present, enabled, current Camera2D for zoom/pan
## accuracy. [param screen_pos] Screen position (e.g.
## InputEventMouseMotion.position). [return] The world position; projection
## failure is a non-finite Vector2, never world origin.
static func convert_screen_to_world_position(screen_pos: Vector2, viewport: Viewport) -> Vector2:
	var projection := _try_convert_screen_to_world_position(screen_pos, viewport)
	return projection.world_position

## Shared explicit-success projection API; reports missing/disabled/non-current
## Camera2D while keeping world origin valid.
static func _try_convert_screen_to_world_position(screen_pos: Vector2, viewport: Viewport) -> _ProjectionResult:
	var error := _get_projection_error(viewport)
	if error != _PROJECTION_OK:
		PlacementLogger.error("PlacementPositioning2DUtils: projection failed (%s)." % String(error))
		return _ProjectionResult.new(false, Vector2(NAN, NAN), error)
	var canvas_transform: Transform2D = viewport.get_canvas_transform()
	return _ProjectionResult.new(true, canvas_transform.affine_inverse() * screen_pos)

## Returns an explicit dependency error, or an empty StringName when projection is ready.
static func _get_projection_error(viewport: Viewport) -> StringName:
	if viewport == null:
		return _PROJECTION_VIEWPORT_MISSING
	var camera: Camera2D = viewport.get_camera_2d()
	if camera != null:
		if not camera.enabled:
			return _PROJECTION_CAMERA_DISABLED
		if not camera.is_current():
			return _PROJECTION_CAMERA_NOT_CURRENT
		return _PROJECTION_OK

	# get_camera_2d() only returns the current camera; inspect authored cameras
	# to separate disabled/not-current from truly missing.
	var cameras := viewport.find_children("", "Camera2D", true, false)
	if cameras.is_empty():
		return _PROJECTION_CAMERA_MISSING
	var authored_camera := cameras[0] as Camera2D
	if authored_camera == null:
		return _PROJECTION_CAMERA_MISSING
	if not authored_camera.enabled:
		return _PROJECTION_CAMERA_DISABLED
	return _PROJECTION_CAMERA_NOT_CURRENT

static func _is_valid_world_position(p_position: Vector2) -> bool:
	return not is_nan(p_position.x) and not is_inf(p_position.x) \
		and not is_nan(p_position.y) and not is_inf(p_position.y)

## Converts the viewport center to world position via
## [method convert_screen_to_world_position].
## [return] The center world position; non-finite when Camera2D is missing.
static func viewport_center_to_world_position(viewport: Viewport) -> Vector2:
	var center_viewport: Vector2 = viewport.get_visible_rect().get_center()

	# Reuse the correct coordinate conversion logic from convert_screen_to_world_position
	return convert_screen_to_world_position(center_viewport, viewport)

## Moves [param node] to the viewport-center tile via [param map] conversions.
## Requires Camera2D through [method viewport_center_to_world_position].
## [return] The tile positioned at, or the invalid sentinel (without moving)
## when projection fails.
static func move_node_to_tile_at_viewport_center(node: Node2D, map: TileMapLayer, viewport: Viewport) -> Vector2i:
	var world_position: Vector2 = viewport_center_to_world_position(viewport)
	var tile := get_tile_from_global_position(world_position, map)
	return move_to_tile_center(node, tile, map)
