## Static utility functions for indicator setup: collision test setup, testing
## indicator creation, indicator counting, and tile positioning.
##
## Extracted from [IndicatorService2D] so the logic is unit-testable.
class_name IndicatorSetupUtils
extends RefCounted

## Creates the testing indicator used for collision probing. Suppresses
## rule-ready logs and names it "_TestingIndicator" for identification.
static func create_testing_indicator(indicator_template: PackedScene, parent_node: Node) -> RuleCheckIndicator2D:
	if not indicator_template or not parent_node:
		return null

	var testing_indicator := IndicatorFactory2D.create_indicator(Vector2i.ZERO, [], indicator_template, parent_node)
	if testing_indicator:
		testing_indicator.name = "_TestingIndicator"
	return testing_indicator

## Returns how many indicators setup would create, or -1 when the collision
## mapper is unavailable. Runs the same analysis without creating indicators.
static func calculate_indicator_count(
	test_object: Node2D,
	tile_check_rules: Array[TileCheckRule],
	collision_mapper: CollisionMapper2D,
	indicator_template: PackedScene,
	parent_node: Node
) -> int:
	if not test_object or not is_instance_valid(test_object):
		return 0

	if tile_check_rules.is_empty():
		return 0

	if not collision_mapper:
		return -1

	var owner_shapes := PlacementGeometryUtils.get_all_collision_shapes_by_owner(test_object)

	if owner_shapes.is_empty():
		return 0

	var indicator_test_setups := build_collision_test_setups_with_factory(owner_shapes, collision_mapper._targeting_state)
	var setups_array := extract_valid_test_setups(indicator_test_setups)

	var testing_indicator := create_testing_indicator(indicator_template, parent_node)
	if not testing_indicator:
		return -1

	collision_mapper.setup(testing_indicator, setups_array)

	var position_rules_map: Dictionary = collision_mapper.map_collision_positions_to_rules(owner_shapes.keys(), tile_check_rules)

	return position_rules_map.size()

## Configures [param collision_mapper] when all inputs are present.
static func setup_collision_mapper(
	collision_mapper: CollisionMapper2D,
	testing_indicator: RuleCheckIndicator2D,
	test_setups: Array[CollisionTestSetup2D]
) -> void:
	if collision_mapper and testing_indicator and not test_setups.is_empty():
		collision_mapper.setup(testing_indicator, test_setups)

## Factory variant that uses [param targeting_state] for tile sizes.
static func build_collision_test_setups_with_factory(
	owner_shapes: Dictionary,
	targeting_state: GridTargetingState
) -> Dictionary:
	return CollisionTestSetup2D.create_test_setups_for_collision_owners(owner_shapes, targeting_state)

## Filters [param setups_dict] down to valid [CollisionTestSetup2D] objects.
static func extract_valid_test_setups(setups_dict: Dictionary) -> Array[CollisionTestSetup2D]:
	var valid_setups: Array[CollisionTestSetup2D] = []
	for setup in setups_dict.values():
		if setup is CollisionTestSetup2D:
			valid_setups.append(setup)
	return valid_setups


## Rotates [param p_offset] about the positioner tile by [param p_degrees].
##
## Needed when the preview does not carry its facing in the node transform
## ([member ManipulatableSettings.disable_rotation_transform] sprite-swap
## workflow): the mapper reads transforms, so claimed cells would never turn.
## Zero rotation is a strict no-op.
static func rotate_footprint_offset(p_offset: Vector2i, p_degrees: float) -> Vector2i:
	if is_zero_approx(p_degrees):
		return p_offset
	return Vector2(p_offset).rotated(deg_to_rad(p_degrees)).round()

## Runs the full setup: validate, gather shapes, map collisions, generate
## indicators, and free temporary testing nodes.
static func execute_indicator_setup(
	test_object: Node2D,
	tile_check_rules: Array[TileCheckRule],
	collision_mapper: CollisionMapper2D,
	indicator_template: PackedScene,
	parent_node: Node,
	targeting_state: GridTargetingState,
	testing_indicator: RuleCheckIndicator2D = null,
	indicator_z_index: int = IndicatorFactory2D.DEFAULT_Z_INDEX,
	p_footprint_rotation_degrees: float = 0.0
) -> SetupResult:
	var result := SetupResult.new()

	var validation_issues := validate_setup_preconditions(test_object, tile_check_rules, collision_mapper)
	if not validation_issues.is_empty():
		result.issues.append_array(validation_issues)
		return result

	# Gather all shapes; TileCheckRules filter by collision_mask.
	var owner_shapes: Dictionary[Node2D, Array] = PlacementGeometryUtils.get_all_collision_shapes_by_owner(test_object)

	# Empty shapes are a valid scenario for simple test objects.
	if owner_shapes.is_empty():
		result.owner_shapes = owner_shapes # Set empty dictionary
		return result

	var should_free_testing_indicator: bool = false
	if testing_indicator == null or not is_instance_valid(testing_indicator):
		testing_indicator = create_testing_indicator(indicator_template, parent_node)
		should_free_testing_indicator = true

	if not testing_indicator:
		result.issues.append("Failed to create testing indicator")
		return result

	testing_indicator.clear()

	var test_setups := CollisionTestSetup2D.create_test_setups_for_collision_owners(owner_shapes, targeting_state)
	var setups_array := extract_valid_test_setups(test_setups)

	setup_collision_mapper(collision_mapper, testing_indicator, setups_array)

	var position_rules_map: Dictionary[Vector2i, Array] = collision_mapper.map_collision_positions_to_rules(owner_shapes.keys(), tile_check_rules)

	# CollisionMapper publishes ABSOLUTE tile keys; generate_indicators()
	# expects RELATIVE offsets from the positioner tile.
	var normalized_map: Dictionary[Vector2i, Array] = {}
	if not position_rules_map.is_empty():
		var map_layer: TileMapLayer = targeting_state.target_map
		var positioner_tile: Vector2i = map_layer.local_to_map(map_layer.to_local(targeting_state.positioner.global_position))
		for abs_tile in position_rules_map.keys():
			var rel_off: Vector2i = abs_tile - positioner_tile
			rel_off = rotate_footprint_offset(rel_off, p_footprint_rotation_degrees)
			normalized_map[rel_off] = position_rules_map[abs_tile]
		position_rules_map = normalized_map

	var indicators := IndicatorFactory2D.generate_indicators(
		position_rules_map,
		indicator_template,
		parent_node,
		targeting_state,
		test_object,
		indicator_z_index
	)

	# Free temporary Area2D/CollisionShape2D helpers; keep the setup objects
	# for the report.
	for ts in setups_array:
		if ts != null:
			ts.free_testing_nodes()

	# Free the probing indicator only when created here.
	if should_free_testing_indicator and is_instance_valid(testing_indicator):
		testing_indicator.free()

	result.indicators = indicators
	result.owner_shapes = owner_shapes
	result.position_rules_map = position_rules_map
	result.test_setups = setups_array

	return result

## Returns precondition issues for indicator generation (empty when valid).
static func validate_setup_preconditions(
	test_object: Node2D,
	tile_check_rules: Array[TileCheckRule],
	collision_mapper: CollisionMapper2D
) -> Array[String]:
	var issues: Array[String] = []

	if not test_object or not is_instance_valid(test_object):
		issues.append("Test object is null or invalid")

	if tile_check_rules.is_empty():
		issues.append("No tile check rules provided")

	if not collision_mapper:
		issues.append("Collision mapper is not available")

	return issues

## Result class for indicator setup operations
class SetupResult extends RefCounted:
	var indicators: Array[RuleCheckIndicator2D] = []
	var owner_shapes: Dictionary[Node2D, Array] = {}
	var position_rules_map: Dictionary[Vector2i, Array] = {}
	var test_setups: Array[CollisionTestSetup2D] = []
	var issues: Array[String] = []

	func has_issues() -> bool:
		return not issues.is_empty()

	func is_successful() -> bool:
		return not has_issues() and not indicators.is_empty()
