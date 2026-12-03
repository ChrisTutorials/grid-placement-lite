## Object rule: every tile under the object must have the right TileSet
## custom data.
##
## Use it to allow building only on certain ground, such as "buildable"
## tiles. Set [member expected_tile_custom_data] to the custom data names and
## values each tile must have, for example
## [code]{ "type": "ground", "variant": "grass" }[/code]. Add the rule to
## [member GridPlacementSettings.placement_rules] for every object, or to an
## entry's own rules.
class_name ValidPlacementTileRule
extends TileCheckRule

## Custom data names and the values each tile must have.
@export var expected_tile_custom_data = {}

## Messages shown when the rule fails. Uses defaults when empty.
@export var settings : ValidPlacementRuleSettings

func _init(p_expected_tile_data : Dictionary = {}) -> void:
	expected_tile_custom_data = p_expected_tile_data

## Lazy initialization of settings - creates default settings if none are provided
func _ensure_settings() -> ValidPlacementRuleSettings:
	if settings == null:
		settings = ValidPlacementRuleSettings.new()
	return settings

## Creates tile indicators on matching layers to test that colliding tiles
## exist in shape spaces around the object to be placed
func setup(p_gts : GridTargetingState) -> Array[String]:
	# Delegate to base PlacementRule.setup for initializing _grid_targeting_state and readiness state
	return super.setup(p_gts)

# Add all indicators to positioner Node2D
## Check each tile indicator of this test to ensure that they collide with the tilemap
func validate_placement() -> RuleResult:
	var rule_settings := _ensure_settings()

	if indicators.size() == 0:
		return RuleResult.build(self, [rule_settings.no_indicators_message])

	var invalid_tile_count := _get_failing_indicators(indicators).size()

	if invalid_tile_count == 0:
		return RuleResult.build(self, [], rule_settings.success_message)
	else:
		return RuleResult.build(self, [rule_settings.failed_message])

## Runs the rule against an array of indicators and
## Returns the failing indicators
func _get_failing_indicators(p_indicators : Array[RuleCheckIndicator2D]) -> Array[RuleCheckIndicator2D]:

	var failing_indicators : Array[RuleCheckIndicator2D] = []

	for indicator in p_indicators:
		if not does_tile_have_valid_data(indicator, _grid_targeting_state.maps):
			# No collision means rule fails
			failing_indicators.append(indicator)

	return failing_indicators

## Frees tile indicators created for this test when the building system no longer
## is using this rule
func tear_down() -> void:
	super.tear_down()

## Validates if tile data contains all expected custom data across provided maps.
## Returns true only if all expected custom data keys match at least one layer in the tile data.[br][br]
## [code]p_indicator[/code]: [i]RuleCheckIndicator2D[/i] - The indicator object marking the tile position to check[br]
## [code]p_maps[/code]: [i]Array[TileMapLayer][/i] - Array of TileMapLayer or TileMap nodes to check against
func does_tile_have_valid_data(p_indicator: RuleCheckIndicator2D, p_maps: Array[TileMapLayer]) -> bool:
	# Validate input parameter
	if not p_indicator:
		return false  # Early return if indicator is null

	# Check if indicator itself is valid
	if not p_indicator.validate_runtime():
		return false  # Early return if indicator validation fails

	# There must be a match on the singular tile in the rule check indicator
	var required_matches := 1
	var match_count := 0

	# Check each map for matching tile data
	for map in p_maps:
		var tile_pos: Vector2i = _get_tile_position(map, p_indicator)
		if _tile_has_matching_data(map, tile_pos):
			match_count += 1

	# Return true only if all expected data was found
	return match_count == required_matches

## Helper function to convert indicator position to tile coordinates
func _get_tile_position(map: Node2D, indicator: RuleCheckIndicator2D) -> Vector2i:
	return map.local_to_map(map.to_local(indicator.global_position))

## Helper function to check if a tile contains any matching custom data
func _tile_has_matching_data(map: Node2D, tile_pos: Vector2i) -> bool:
	var tile_data : TileData
	var matched := false

	## Make sure the tile data has the custom_data requirements
	if map is TileMapLayer:
		tile_data = map.get_cell_tile_data(tile_pos)
		return _test_tile_data_for_all_matches(tile_data, expected_tile_custom_data)
	elif map is TileMap:
		var layer_count : int = map.get_layers_count()
		for layer in range(layer_count):
			tile_data = map.get_cell_tile_data(layer, tile_pos)

			if _test_tile_data_for_all_matches(tile_data, expected_tile_custom_data):
				return true

	return false

## Checks if the tile data meets all required custom data matches
func _test_tile_data_for_all_matches(p_tile_data : TileData, p_required_custom_data : Dictionary) -> bool:
	if p_tile_data == null: return false

	for requirement in p_required_custom_data:
		if not p_tile_data.get_custom_data(requirement) == p_required_custom_data[requirement]:
			return false

	return true
