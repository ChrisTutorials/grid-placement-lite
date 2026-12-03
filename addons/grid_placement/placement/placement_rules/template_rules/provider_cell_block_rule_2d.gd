## Blocks placement and painting on cells your game reports as blocked.
##
## Your game answers through a [PlacementWorldFactsProvider2D], so you can use
## Godot physics, another physics engine, or your own simulation.
class_name ProviderCellBlockRule2D
extends TilePaintRule

## Message shown when the rule fails. The first [code]%s[/code] is replaced
## with the cell and the second with the reason from the provider.
@export var error_message: String = "Placement blocked at cell %s: %s"


func get_supported_actions() -> Array[int]:
	return [
		PlacementValidationContext.ActionType.PLACE_OBJECT,
		PlacementValidationContext.ActionType.PAINT_TILE,
	]


func validate_cell(p_context: PlacementValidationContext) -> Array[String]:
	if p_context == null:
		return ["ProviderCellBlockRule2D: validation context is missing."]
	if not get_supported_actions().has(p_context.action_type):
		return []
	if p_context.world_facts_provider_2d == null:
		return ["ProviderCellBlockRule2D: world_facts_provider_2d is missing."]

	var provider: PlacementWorldFactsProvider2D = p_context.world_facts_provider_2d
	if not provider.is_cell_blocked(p_context.cell):
		return []

	var reason: String = provider.get_block_reason(p_context.cell)
	if reason.is_empty():
		reason = "world facts provider"
	return [error_message % [str(p_context.cell), reason]]


func validate_placement() -> RuleResult:
	if _grid_targeting_state == null or _grid_targeting_state.positioner == null:
		return RuleResult.build(self, ["ProviderCellBlockRule2D: targeting state or positioner is missing."])

	var ctx := PlacementValidationContext.for_object(
		_grid_targeting_state.positioner as RuleCheckIndicator2D,
		null,
		_grid_targeting_state.target_map,
		_grid_targeting_state,
	)
	ctx.world_facts_provider_2d = _grid_targeting_state.world_facts_provider_2d
	return RuleResult.build(self, validate_cell(ctx))
