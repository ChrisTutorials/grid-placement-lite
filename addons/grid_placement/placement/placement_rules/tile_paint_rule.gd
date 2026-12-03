## Base class for rules that validate tile painting actions (terrain or atlas tiles).
class_name TilePaintRule
extends PlacementRule

func get_supported_actions() -> Array[int]:
	return [PlacementValidationContext.ActionType.PAINT_TILE]

## Whether this rule evaluates 3D terrain paints. Defaults to false so
## 2D-authored rules never observe 3D coordinates they cannot interpret;
## override to true in rules written against the 3D context fields
## ([member PlacementValidationContext.cell_3d],
## [member PlacementValidationContext.target_map_3d]).
## The plugin consumes game-authored rules here; it defines no game rules
## about how terrains behave.
func supports_3d_terrain() -> bool:
	return false

## Abstract method to validate a single cell in the context of a tile paint action.
## Returns an array of error messages (empty if valid).
func validate_cell(p_context: PlacementValidationContext) -> Array[String]:
	return []

## Override from PlacementRule to support unified validation.
func validate_placement() -> RuleResult:
	# Tile paint rules primarily use validate_cell.
	# Return a successful result by default so it doesn't fail the base validation.
	return RuleResult.new(self)
