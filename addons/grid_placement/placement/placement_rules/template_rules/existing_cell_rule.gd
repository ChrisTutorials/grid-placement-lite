## Terrain rule: terrain can only be painted over cells that already have a
## tile, not into empty space.
class_name ExistingCellRule
extends TilePaintRule

## Message shown when the rule fails. [code]%s[/code] is replaced with the cell.
@export var error_message: String = "Terrain paint requires an existing cell at %s."

func validate_cell(p_context: PlacementValidationContext) -> Array[String]:
	if p_context == null:
		return ["ExistingCellRule: validation context is missing."]
	if p_context.action_type != PlacementValidationContext.ActionType.PAINT_TILE:
		return []

	if p_context.target_map == null:
		return ["ExistingCellRule: target_map is missing."]

	# Check if the cell exists in the tilemap layer (is not empty)
	if p_context.target_map.get_cell_source_id(p_context.cell) == -1:
		return [error_message % str(p_context.cell)]

	return []
