## Object rule: every tile under the object must have a tile on the target
## map, so objects cannot be placed off the edge of the map.
##
## Add the rule to [member GridPlacementSettings.placement_rules] for every
## object, or to an entry's own rules.
class_name WithinTilemapBoundsRule
extends TileCheckRule

## Shown in the action log when the rule passes and
## [member ActionLogSettings.print_success_reasons] is on.
@export var success_message : String = "Placement is within map bounds"

## Shown when part of the object is off the map.
@export var failed_message : String = "Tried placing outside of valid map area"

## Shown when the object has no collision shapes, so there are no tiles to check.
@export var no_indicators_message = "No tile collision indicators to check for within tilemap bounds."

## Logs details for every tile checked. Very verbose; for debugging only.
@export var enable_debug_diagnostics: bool = false

## Issue keywords considered non-critical for bounds checking (cosmetic/setup)
const NON_CRITICAL_ISSUE_KEYWORDS: Array[String] = [
	"valid_settings",
	"invalid_settings",
	"validity_sprite",
	"show_indicators",
	"Logger not resolved",
	"has no rules to evaluate",
]

## Critical-issue snapshot per indicator instance id. Indicator setup
## (settings, sprite, shape, rules) cannot change between setup() and
## tear_down() — seats only translate the same nodes — so the verdict is
## snapshotted once per indicator instead of re-collected (with string
## formatting) on every seat of every bulk scan. Identical verdicts.
var _critical_issue_cache: Dictionary = {}


func setup(p_gts : GridTargetingState) -> Array[String]:
	# Correctly delegate to base PlacementRule.setup so _grid_targeting_state and _ready are initialized
	_critical_issue_cache.clear()
	return super.setup(p_gts)

func tear_down() -> void:
	# Clear local state then delegate to base tear_down implementation
	_critical_issue_cache.clear()
	super.tear_down()

## Bulk-scan verdict: first failing indicator ends the seat (no result
## assembly, no message strings). Agrees with [method validate_placement].
func validate_placement_fast() -> bool:
	if indicators.is_empty():
		return false
	var target_map: TileMapLayer = _grid_targeting_state.target_map if _grid_targeting_state != null else null
	if target_map == null:
		return false
	for indicator in indicators:
		if indicator == null or not is_instance_valid(indicator):
			continue
		if not _critical_issues_for(indicator).is_empty():
			return false
		var tile_under: Vector2i = target_map.local_to_map(target_map.to_local(indicator.global_position))
		if target_map.get_cell_tile_data(tile_under) == null:
			return false
	return true


## For each tilemap indicator, check the tilemap to see if the tile at its position is used on any layer or not.
func validate_placement() -> RuleResult:
	if indicators.size() == 0:
		return RuleResult.build(self, [no_indicators_message])

	var failing_indicators: Array[RuleCheckIndicator2D] = get_failing_indicators(indicators)

	if failing_indicators.size() > 0:
		return RuleResult.build(self, [failed_message])

	return RuleResult.build(self, [], success_message)

## Evaluates indicators against the rule and returns failing ones.
## Returns the failing indicators that are outside valid tilemap bounds.[br][br]
## [code]p_indicators[/code]: [i]Array[RuleCheckIndicator2D][/i] - Array of indicators to check against tilemap bounds
##
## CRITICAL: Overrides TileCheckRule.get_failing_indicators to avoid circular dependency
## where the base implementation checks indicator.valid, but indicator.valid depends on rule results
func get_failing_indicators(p_indicators : Array[RuleCheckIndicator2D]) -> Array[RuleCheckIndicator2D]:
	var failing_indicators : Array[RuleCheckIndicator2D] = []
	var target_map : TileMapLayer = _grid_targeting_state.target_map

	if target_map == null:
		return p_indicators # All fail because there is no target tile map

	for indicator in p_indicators:
		if not indicator: # Safety against null indicators
			continue

		var results : ValidationResults = _is_over_valid_tile(indicator, target_map)
		if not results.is_successful():
			failing_indicators.append(indicator)

	return failing_indicators

## Validates if an indicator is positioned over a valid tile.
## A tile with no tile data does not have a sprite set and is an unused tile.
## Returns true if TileData is found or false if not.[br][br]
## [code]p_indicator[/code]: [i]RuleCheckIndicator2D[/i] - The indicator to check position for[br]
## [code]p_target_map[/code]: [i]Node2D[/i] - The target map to validate against
func _is_over_valid_tile(p_indicator : RuleCheckIndicator2D, p_target_map : TileMapLayer) -> ValidationResults:
	var results: ValidationResults = ValidationResults.new()
	if p_indicator == null:
		results.add_error("Indicator is null - cannot validate tile position")
		results.message = "Indicator is null - cannot validate tile position"
		return results

	# Evaluating invalid indicators - only fail for critical issues, not cosmetic setup.
	# The critical set is snapshotted per setup (see _critical_issue_cache):
	# re-collecting it per seat is pure string-assembly overhead.
	var critical_issues: Array[String] = _critical_issues_for(p_indicator)
	if not critical_issues.is_empty():
		for issue in critical_issues:
			results.add_error(issue)
		results.message = "Critical indicator validation failed: " + ", ".join(critical_issues)
		return results
		# Otherwise, continue with tilemap bounds check despite cosmetic issues

	if p_target_map == null:
		results.add_error("No target map provided for validation")
		results.message = "There is no p_target_map to test against so _is_over_valid_tile automatically fails."
		return results

	var local_pos: Vector2 = p_target_map.to_local(p_indicator.global_position)
	var tile_under : Vector2i = p_target_map.local_to_map(local_pos)

	assert(p_target_map is TileMapLayer, "p_target_map is not TileMapLayer, only TileMapLayer is supported in Grid Builder.")

	var cell_data: TileData = p_target_map.get_cell_tile_data(tile_under)

	if cell_data == null:
		results.add_error("Indicator not over valid tile at position %s" % [tile_under])
		results.message = "The indicator is not over a tile that is within tilemap bounds at position %s" % [tile_under]
		# Gated at the call site: the message assembly above runs per failing
		# indicator per seat, and must not pay for diagnostics when disabled.
		if enable_debug_diagnostics:
			_debug_diagnostic("OUT_OF_BOUNDS: ind=%s map_cell=%s local_pos=%s global_pos=%s" % [
				p_indicator.name,
				str(tile_under),
				str(local_pos),
				str(p_indicator.global_position)
			])
		return results

	if enable_debug_diagnostics:
		_debug_diagnostic("IN_BOUNDS: ind=%s map_cell=%s local_pos=%s global_pos=%s" % [
			p_indicator.name,
			str(tile_under),
			str(local_pos),
			str(p_indicator.global_position)
		])

	# The tile is valid, so no errors are added. The result will be successful.
	return results

## Critical (non-cosmetic) setup issues for [param p_indicator],
## snapshotted on first use per setup/teardown cycle.
func _critical_issues_for(p_indicator: RuleCheckIndicator2D) -> Array[String]:
	var key := p_indicator.get_instance_id()
	if _critical_issue_cache.has(key):
		return _critical_issue_cache[key] as Array[String]
	var critical: Array[String] = _filter_critical_indicator_issues(p_indicator.get_runtime_issues())
	_critical_issue_cache[key] = critical
	return critical


## Filters indicator issues, returning only those considered critical for bounds checking
func _filter_critical_indicator_issues(issues: Array[String]) -> Array[String]:
	var critical: Array[String] = []
	for issue in issues:
		if _is_critical_indicator_issue(issue):
			critical.append(issue)
	return critical

## Determines if an issue string is critical (i.e., not cosmetic)
func _is_critical_indicator_issue(issue: String) -> bool:
	for keyword in NON_CRITICAL_ISSUE_KEYWORDS:
		if issue.contains(keyword):
			return false
	return true

## Emits gated diagnostics when debug diagnostics are enabled
func _debug_diagnostic(message: String) -> void:
	if not enable_debug_diagnostics:
		return
	# Use push_warning to avoid altering functional behavior; only visible when flag is set
	PlacementLogger.warn("WithinTilemapBoundsRule: " + message)
