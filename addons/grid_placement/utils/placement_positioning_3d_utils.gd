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

## Move the given node to the tile's GridMap anchor.
##
## The anchor is [method GridMap.map_to_local]: the cell centre on every axis
## whose [code]cell_center_*[/code] flag is on (GridMap's default), and the
## cell's MIN face on an axis whose flag is off — the same spot GridMap draws
## that cell's mesh item at. Placement, the 3D positioner and every placed
## object use this point, so it is kept as is: moving it to the geometric
## centre would shift existing placements by half a cell on non-centred grids
## (#2086). Read the tile back with [method get_tile_from_node_position],
## which resolves a node sitting on that boundary to the cell it was moved to.
## [param node] The [Node3D] to position.
## [param tile] The target tile coordinate as [Vector3i].
## [param grid] The [GridMap] providing coordinate conversions + cell size.
## [return] The [Vector3i] tile coordinate that the node was moved to.
static func move_to_tile_center(node: Node3D, tile: Vector3i, grid: GridMap) -> Vector3i:
	node.global_position = grid.to_global(grid.map_to_local(tile))
	return tile

## Fraction of a cell a node is read "upward" on each non-centred axis, so a
## node parked on its anchor (the cell's min face) by [method move_to_tile_center]
## reads back as that cell despite float error from a rotated/scaled grid.
## Only points within this fraction of a cell below a boundary are affected.
const ANCHOR_READ_BIAS := 0.01

## Convert a node's global position to its tile coordinate. The inverse of
## [method move_to_tile_center] on centred and non-centred grids alike (#2086),
## including rotated and non-uniformly scaled grids, for nodes up to 10,000 of
## the grid's smallest world-space cell edges from the world origin. Further
## out, 32-bit float error can exceed [constant ANCHOR_READ_BIAS] and a node on
## a non-centred axis may read one cell low. A node within 1% of a cell below
## a boundary on a non-centred axis reads as the cell above it; ray picking
## ([method get_tile_from_global_position]) applies no bias.
## [param node] The [Node3D] whose position to convert.
## [param grid] The [GridMap] providing coordinate conversions.
## [return] The tile coordinate as [Vector3i], or [code]Vector3i.ZERO[/code]
## if inputs are invalid.
static func get_tile_from_node_position(node: Node3D, grid: GridMap) -> Vector3i:
	if node == null or grid == null:
		return Vector3i.ZERO
	var local := grid.to_local(node.global_position)
	var centred := [grid.cell_center_x, grid.cell_center_y, grid.cell_center_z]
	for axis: int in 3:
		if not centred[axis]:
			local[axis] += grid.cell_size[axis] * ANCHOR_READ_BIAS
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

