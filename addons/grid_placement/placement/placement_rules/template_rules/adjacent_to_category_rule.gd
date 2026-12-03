## Object rule: the object must be placed next to an object that has
## [member required_profile].
##
## Example: a fence piece with a "Fence" profile must be placed next to
## another fence.
class_name AdjacentToCategoryRule
extends TileCheckRule

## Profile a neighboring object must have.
@export var required_profile: PlacementProfile

## Fewest neighboring cells that must hold a matching object.
@export_range(1, 8) var min_neighbors: int = 1

## When on, diagonal neighbors also count.
@export var include_diagonal: bool = false

## Message shown when the rule fails.
@export var error_message: String = "Must be placed adjacent to an existing object of the same category."


func validate_placement() -> RuleResult:
	var result := RuleResult.new(self)

	if required_profile == null:
		result.add_issue("AdjacentToCategoryRule: required_profile is not set.")
		return result

	if not _grid_targeting_state:
		result.add_issue("AdjacentToCategoryRule: GridTargetingState not available.")
		return result

	var target_map := _grid_targeting_state.target_map
	if target_map == null:
		result.add_issue("AdjacentToCategoryRule: No target TileMapLayer available.")
		return result

	var dirs := AdjacencyEvaluator.neighbor_dirs(include_diagonal)

	# Get the footprint cells from indicators
	var footprint_cells: Array[Vector2i] = get_tile_positions()
	if footprint_cells.is_empty():
		return result  # No indicators yet — pass by default

	# Check each footprint cell's neighbors for matching objects
	var total_matches := 0
	var checked_cells: Dictionary = {}  # avoid double-counting

	for cell in footprint_cells:
		for dir in dirs:
			var neighbor := cell + dir
			if checked_cells.has(neighbor):
				continue
			checked_cells[neighbor] = true

			if _cell_has_matching_object(neighbor, target_map):
				total_matches += 1
				if total_matches >= min_neighbors:
					return result  # Early exit: requirement met

	if total_matches < min_neighbors:
		result.add_issue(error_message)

	return result


## Returns true if the cell at [param p_cell] contains a placed object
## whose [ScenePlacementEntry.profiles] include the [member required_profile].
func _cell_has_matching_object(p_cell: Vector2i, p_map: TileMapLayer) -> bool:
	if required_profile == null or p_map == null:
		return false

	var global_pos := p_map.to_global(p_map.map_to_local(p_cell))
	var world_2d := p_map.get_world_2d()
	if world_2d == null:
		return false

	var space_state := world_2d.direct_space_state
	if space_state == null:
		return false

	var query := PhysicsPointQueryParameters2D.new()
	query.position = global_pos
	query.collide_with_areas = true
	query.collide_with_bodies = true

	var results := space_state.intersect_point(query)
	for res in results:
		var collider := res.get("collider")
		if collider == null:
			continue

		# Recursively search for a SceneEntryInstance component on or under this node
		var scene_entry_instance: SceneEntryInstance = PlacementSearchUtils.find_first(collider, SceneEntryInstance)
		if scene_entry_instance != null:
			var ppath_value: Variant = scene_entry_instance.get("entry_path")
			var ppath: String = ppath_value if ppath_value != null else ""
			if not ppath.is_empty():
				var scene_entry: ScenePlacementEntry = load(ppath) as ScenePlacementEntry
				if scene_entry and required_profile in scene_entry.profiles:
					return true

	return false


