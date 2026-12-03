## PlacementPositioning3DUtils
## Static utility functions for 3D grid-based positioning and tile movement operations.
##
## 6.0.0-3D-Surface (Wave B1.1): 3D mirror of [PlacementPositioning2DUtils].
## Covers the math the [GridPositioner3D] needs; the 2D viewport-center
## + screen-to-world helpers are NOT mirrored because 3D uses
## [Camera3D] ray-casts (via [GridCellRaycaster3D]'s math) instead of
## 2D's [Camera2D] canvas-transform projection.
##
## Differences from 2D:
## - [Vector2] / [Vector2i] → [Vector3] / [Vector3i]
## - [Node2D] / [TileMapLayer] → [Node3D] / [GridMap]
## - [Rect2i] (map bounds) → [AABB] (GridMap does not expose Rect2i;
##   the 3D utils use [method GridMap.get_used_cells] to derive bounds
##   when needed, or callers pass a precomputed bounds)
## - No 8-direction tile delta: 3D is 6-direction (or 26-direction
##   with diagonals); the 3D manipulation service provides
##   direction-to-tile mapping in Wave B2.
##
## The data layer ([PlacementSession], [PlacementSession],
## [PlacementRule] base, [ValidationResults]) is already
## dimension-agnostic; this file is the engine-facing math layer.
class_name PlacementPositioning3DUtils
extends RefCounted

## Convert a global position to tile coordinates on the given grid.
## [param global_position] The world position to convert (e.g.,
## camera-ray hit point, node's global_position).
## [param grid] The [GridMap] providing map<->local coordinate conversions.
## [return] The tile coordinate as [Vector3i], or [code]Vector3i.ZERO[/code]
## if the grid is null.
static func get_tile_from_global_position(global_position: Vector3, grid: GridMap) -> Vector3i:
	if grid == null:
		return Vector3i.ZERO
	var map_position := grid.to_local(global_position)
	return grid.local_to_map(map_position)

## Move the given node to a specific tile position on the grid (centered).
## Positions the node at the exact center of the specified tile for
## precise 3D alignment.
## [param node] The [Node3D] to position.
## [param tile] The target tile coordinate as [Vector3i].
## [param grid] The [GridMap] providing coordinate conversions + cell size.
## [return] The [Vector3i] tile coordinate that the node was moved to
## (should match input tile).
static func move_to_tile_center(node: Node3D, tile: Vector3i, grid: GridMap) -> Vector3i:
	# GridMap.map_to_local() returns tile CENTER, not corner. No
	# extra offset needed (parallel to the 2D lesson in
	# placement_positioning_2d_utils.gd:39-42).
	var tile_center_local := grid.map_to_local(tile)
	var tile_center_global := grid.to_global(tile_center_local)
	node.global_position = tile_center_global
	return tile

## Convert a node's global position to its tile coordinate.
## [param node] The [Node3D] whose position to convert.
## [param grid] The [GridMap] providing coordinate conversions.
## [return] The tile coordinate as [Vector3i], or [code]Vector3i.ZERO[/code]
## if inputs are invalid.
static func get_tile_from_node_position(node: Node3D, grid: GridMap) -> Vector3i:
	if node == null or grid == null:
		return Vector3i.ZERO
	var local := grid.to_local(node.global_position)
	return grid.local_to_map(local)

## Snap a tile coordinate into the used-bounds of a grid. The 3D
## analog of [code]PlacementPositioning2DUtils.snap_tile_to_region[/code].
##
## Computes the cell-coordinate range directly from
## [method GridMap.get_used_cells] so discrete snapping never depends on
## converting a continuous local-space AABB back into cell coordinates.
## [param tile] The tile coordinate to snap.
## [param grid] The [GridMap] providing the cell range.
## [return] The snapped tile coordinate, or the original tile if the
## grid is null or empty.
static func snap_tile_to_bounds(tile: Vector3i, grid: GridMap) -> Vector3i:
	if grid == null:
		return tile
	var cells: Array[Vector3i] = grid.get_used_cells()
	if cells.is_empty():
		return tile
	var min_tile: Vector3i = cells[0]
	var max_tile: Vector3i = cells[0]
	for cell in cells:
		min_tile = Vector3i(
			min(min_tile.x, cell.x),
			min(min_tile.y, cell.y),
			min(min_tile.z, cell.z)
		)
		max_tile = Vector3i(
			max(max_tile.x, cell.x),
			max(max_tile.y, cell.y),
			max(max_tile.z, cell.z)
		)
	return Vector3i(
		clamp(tile.x, min_tile.x, max_tile.x),
		clamp(tile.y, min_tile.y, max_tile.y),
		clamp(tile.z, min_tile.z, max_tile.z)
	)

