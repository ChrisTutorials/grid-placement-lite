## Column stacking for 3D terrain. A stacking terrain (an authored
## [member TilePlacementEntry.stacks_on_occupied_cells]) climbs full-height
## blocks to the first free cell above that column. It also climbs a thin pad
## when [param p_climb_occupied] is set. Callers take that flag from
## [method TilePlacementEntry.builds_on_thin_tiles], so an iso block builds
## on a pad and a block with a [TerrainStackRule3D] still replaces a slab. Terrains
## with stacking off paint in place. Validation of the stacked cell stays
## with the rule pipeline.
class_name TerrainStacking3D
extends RefCounted


## True when [param p_item] fills its whole cell vertically, so another block
## can rest on its top face.
static func _is_full_height(p_grid: GridMap, p_item: int) -> bool:
	if p_grid == null or p_grid.mesh_library == null or p_item == GridMap.INVALID_CELL_ITEM:
		return false
	var mesh: Mesh = p_grid.mesh_library.get_item_mesh(p_item)
	if mesh == null:
		return false
	return mesh.get_aabb().size.y >= p_grid.cell_size.y - 0.01


## True when [param p_cell] holds a full-height block.
static func is_block(p_grid: GridMap, p_cell: Vector3i) -> bool:
	return p_grid != null and _is_full_height(p_grid, p_grid.get_cell_item(p_cell))


## True when [param p_cell] is a block with another block resting on it.
## Replacing or erasing that cell would leave the upper block floating.
static func holds_stack(p_grid: GridMap, p_cell: Vector3i) -> bool:
	return is_block(p_grid, p_cell) and is_block(p_grid, p_cell + Vector3i.UP)


## True when erasing [param p_cells] would leave a block standing over erased
## space: every block directly above an erased cell must be erased too. Erasing
## a whole stack in one stroke is allowed.
static func erase_leaves_floating(p_grid: GridMap, p_cells: Array[Vector3i]) -> bool:
	if p_grid == null:
		return false
	for cell: Vector3i in p_cells:
		var above := cell + Vector3i.UP
		if is_block(p_grid, above) and not p_cells.has(above):
			return true
	return false


## True when [param p_cell] already holds a tile.
static func _is_occupied(p_grid: GridMap, p_cell: Vector3i) -> bool:
	return p_grid != null and p_grid.get_cell_item(p_cell) != GridMap.INVALID_CELL_ITEM


## True when a stacking paint should leave [param p_cell] and step up.
## [param p_climb_occupied] climbs any tile, thin pad included. Otherwise
## only a full-height block is climbed, and a thin slab stays the target.
static func _climbs_cell(p_grid: GridMap, p_cell: Vector3i, p_climb_occupied: bool) -> bool:
	if p_climb_occupied:
		return _is_occupied(p_grid, p_cell)
	return is_block(p_grid, p_cell)


## The cell a paint aimed at [param p_cell] targets. [param p_stacks] is the
## terrain's authored stacking flag. [param p_climb_occupied] is its ground
## requirement: on, a thin pad is climbed so the block builds on it; off, a
## thin slab stays the target and the paint replaces it. Full-height blocks
## are climbed either way. Anything else paints [param p_cell] unchanged.
## The climb stops at [param p_max_row], so the result never leaves the rows
## the cursor and the surface scan can see. The rule pipeline rejects a
## stack that reaches it.
static func stacked_cell(
	p_grid: GridMap,
	p_stacks: bool,
	p_cell: Vector3i,
	p_max_row: int,
	p_climb_occupied: bool = false,
) -> Vector3i:
	if p_cell == GridPositioner3D.MISS or not p_stacks:
		return p_cell
	var cell := p_cell
	while _climbs_cell(p_grid, cell, p_climb_occupied) and cell.y <= p_max_row:
		cell += Vector3i.UP
	return cell


## Paint targets for a brush stroke over [param p_cells]. A stacking terrain
## first resolves each cell on its own column's top tile (scanning rows
## [param p_min_row] to [param p_max_row]), so a line or rectangle across
## columns of different heights stacks each column instead of floating on one
## plane. [param p_climb_occupied] is forwarded to [method stacked_cell].
## Targets are unique, in first-seen order.
static func stacked_targets(
	p_grid: GridMap,
	p_stacks: bool,
	p_cells: Array[Vector3i],
	p_min_row: int,
	p_max_row: int,
	p_climb_occupied: bool = false,
) -> Array[Vector3i]:
	var targets: Array[Vector3i] = []
	for cell: Vector3i in p_cells:
		var surface := cell
		if p_stacks:
			var top := _column_top(p_grid, cell, p_min_row, p_max_row)
			if top != GridPositioner3D.MISS:
				surface = top
		var target := stacked_cell(p_grid, p_stacks, surface, p_max_row, p_climb_occupied)
		if target != GridPositioner3D.MISS and not targets.has(target):
			targets.append(target)
	return targets


## The highest occupied cell of the column at [param p_cell] within the scan
## window, or [constant GridPositioner3D.MISS] when the column is empty.
static func _column_top(p_grid: GridMap, p_cell: Vector3i, p_min_row: int, p_max_row: int) -> Vector3i:
	if p_grid == null:
		return GridPositioner3D.MISS
	for y: int in range(p_max_row, p_min_row - 1, -1):
		var probe := Vector3i(p_cell.x, y, p_cell.z)
		if p_grid.get_cell_item(probe) != GridMap.INVALID_CELL_ITEM:
			return probe
	return GridPositioner3D.MISS
