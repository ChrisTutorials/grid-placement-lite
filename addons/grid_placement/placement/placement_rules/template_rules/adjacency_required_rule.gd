## Terrain rule: a painted tile must be next to a tile of a matching terrain.
class_name AdjacencyRequiredRule
extends TilePaintRule

## Terrain the neighbors must have. Leave empty to match the terrain being
## painted.
@export var match_terrain_name: StringName = &""

## When on, a matching neighbor must be to the left or right.
@export var require_horizontal: bool = false

## When on, a matching neighbor must be above or below.
@export var require_vertical: bool = false

## Fewest matching neighbors needed. With [member require_horizontal] or
## [member require_vertical] on, only neighbors in that direction count. With
## both on, the tile needs a match in both directions, forming a corner.
@export_range(1, 8) var min_neighbors: int = 1

## When on, diagonal neighbors also count.
@export var include_diagonal: bool = false

## Message shown when the rule fails.
@export var error_message: String = "This tile must be placed adjacent to a matching neighbor."

func validate_cell(p_context: PlacementValidationContext) -> Array[String]:
	if p_context.action_type != PlacementValidationContext.ActionType.PAINT_TILE:
		return []

	var terrain_to_match := match_terrain_name
	if terrain_to_match.is_empty():
		terrain_to_match = p_context.terrain_name

	var horiz_count := AdjacencyEvaluator.count_matching_neighbors_in_dirs(
		p_context.cell, p_context.preview_cells, p_context.target_map, terrain_to_match, AdjacencyEvaluator.HORIZONTAL_DIRS
	)

	var vert_count := AdjacencyEvaluator.count_matching_neighbors_in_dirs(
		p_context.cell, p_context.preview_cells, p_context.target_map, terrain_to_match, AdjacencyEvaluator.VERTICAL_DIRS
	)

	var diag_count := 0
	if include_diagonal:
		diag_count = AdjacencyEvaluator.count_matching_neighbors_in_dirs(
			p_context.cell, p_context.preview_cells, p_context.target_map, terrain_to_match, AdjacencyEvaluator.DIAGONAL_DIRS
		)

	var total_count := horiz_count + vert_count + diag_count

	# Case 1: Both required (e.g. 2x2 logic)
	if require_horizontal and require_vertical:
		if horiz_count < 1 or vert_count < 1 or total_count < min_neighbors:
			return [error_message]

	# Case 2: Just horizontal
	elif require_horizontal:
		if horiz_count < min_neighbors:
			return [error_message]

	# Case 3: Just vertical
	elif require_vertical:
		if vert_count < min_neighbors:
			return [error_message]

	# Case 4: Any neighbor
	else:
		if total_count < min_neighbors:
			return [error_message]

	return []
