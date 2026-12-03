## Vertical placement rule for stacked 3D terrain blocks. It validates the cell
## [TerrainStacking3D] climbs to: a block above the base row must rest on a
## full-height block, stay within the stack height the cursor can still aim at,
## and not overlap a placed object. Runs inside the plugin's terrain rule
## pipeline, so hover previews, single paints, and drag commits all share the
## same verdict. Author it on a stacking terrain's rule list.
class_name TerrainStackRule3D
extends TilePaintRule

## Lowest row of the terrain. Blocks here sit on the ground layer and need no
## support beneath them.
@export var base_row: int = 0
## Highest row a block may occupy. Keep it at or below
## [member ObjectPlacementSettings3D.surface_scan_max_y], or the cursor and
## objects could not find the stack's top.
@export var max_row: int = 7
@export var unsupported_message: String = "A block at %s needs a block underneath it."
@export var too_high_message: String = "A block at %s would stack above the height limit."
@export var blocked_message: String = "A placed object is in the way at %s."


func supports_3d_terrain() -> bool:
	return true


func validate_cell(p_context: PlacementValidationContext) -> Array[String]:
	if p_context == null or not p_context.is_3d:
		return []
	var grid := p_context.target_map_3d
	if grid == null:
		return []
	var cell := p_context.cell_3d
	if cell.y > max_row:
		return [too_high_message % str(cell)]
	if cell.y > base_row and not TerrainStacking3D.is_block(grid, cell + Vector3i.DOWN):
		return [unsupported_message % str(cell)]
	if _placed_object_overlaps(grid, cell):
		return [blocked_message % str(cell)]
	return []


func _placed_object_overlaps(p_grid: GridMap, p_cell: Vector3i) -> bool:
	if not p_grid.is_inside_tree():
		return false
	var host := GridPlacementHost.find_host_from(p_grid)
	if host == null:
		return false
	var service := host.get_object_placement_service_3d()
	if service != null and service.is_cell_occupied(p_cell):
		return true
	var registry := host.get_placement_world_registry_3d()
	if registry == null:
		return false
	var local_box := AABB(p_grid.map_to_local(p_cell) - p_grid.cell_size * 0.5, p_grid.cell_size)
	return registry.find_conflict_3d(p_grid.global_transform * local_box) != null
