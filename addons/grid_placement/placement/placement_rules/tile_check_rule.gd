## Base class for object rules that check each tile the object covers.
class_name TileCheckRule
extends PlacementRule

func get_supported_actions() -> Array[int]:
	return [PlacementValidationContext.ActionType.PLACE_OBJECT]

## Which of the placed object's collision layers this rule uses. The tiles
## covered by the object's collision shapes on these layers are checked.
@export_flags_2d_physics() var apply_to_objects_mask : int = 1

## When several rules fail on a tile, the failing rule with the highest
## priority and a [member fail_visual_settings] decides the tile's look.
@export_range(0, 10, 1, "or_greater") var visual_priority : int = 0

## Optional look for tiles where this rule fails. See [member visual_priority].
@export var fail_visual_settings : IndicatorVisualSettings

## List of all indicators that are currently using the rule for evaluation.
var indicators : Array[RuleCheckIndicator2D] = []

## Runs the rule against an array of indicators.
## Returns the indicators that fail the test.
##
## TileCheckRule API contract:
## - validate_placement() → called by this method to determine pass/fail
## - get_runtime_issues() → NOT called automatically; must override this method to use it
##
## Override this method when:
## - You need per-indicator precision (some red, others green)
## - You want get_runtime_issues() to affect indicator state
##
## DEFAULT BEHAVIOR: Returns all provided indicators as failing when validate_placement() fails.
## This is sufficient for most custom rules that only override validate_placement().
##
## Empty indicators guard (nothing to test = pass by design):
## When the preview object has no collision shapes, IndicatorSetupUtils generates
## zero indicators. This method receives an empty p_indicators array and returns
## [] (pass). This is intentional — TileCheckRules evaluate per-indicator, and
## without indicators there is nothing to test. If you need visual feedback for a
## custom rule on a preview with no collision shapes, add an Area2D +
## CollisionShape2D to the preview so the indicator system creates at least one
## indicator to evaluate.
##
## To make get_runtime_issues() control indicator state, override this method:
##   func get_failing_indicators(p_indicators: Array[RuleCheckIndicator2D]) -> Array[RuleCheckIndicator2D]:
##       if p_indicators.is_empty():
##           return []
##       var issues: Array[String] = get_runtime_issues()  # NOW called
##       if issues.is_empty():
##           return []
##       return p_indicators.duplicate()
func get_failing_indicators(p_indicators : Array[RuleCheckIndicator2D]) -> Array[RuleCheckIndicator2D]:
	# CONTRACT: Empty indicators means the preview has no collision shapes.
	# Nothing to test = pass by design. Do not change this guard.
	if p_indicators.is_empty():
		return []

	var result := validate_placement()
	if result == null or result.is_successful():
		return []

	return p_indicators.duplicate()

## Returns the tile locations that the indicators are currently positioned over on the tilemap
## You can call this after the rules have been setup for the object being manipulated
func get_tile_positions() -> Array[Vector2i]:
	var positions : Array[Vector2i] = []
	var target_map : TileMapLayer = _grid_targeting_state.target_map

	for indicator in indicators:
		positions.append(indicator.get_tile_position(target_map))

	return positions

func tear_down() -> void:
	indicators = []
	_ready = false

## Returns an array of issues found during editor validation.
func get_editor_issues() -> Array[String]:
	var issues: Array[String] = []

	issues.append_array(super.get_editor_issues())

	if apply_to_objects_mask == 0:
		issues.append("TileCheckRule has no collision layers set in apply_to_objects_mask")

	return issues

## Returns setup and targeting-state issues for inspection.
## These issues affect indicator feedback only when an override of
## [method get_failing_indicators] checks them.
func get_runtime_issues() -> Array[String]:
	var issues: Array[String] = []

	issues.append_array(super.get_runtime_issues())

	return issues
