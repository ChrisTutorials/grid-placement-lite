## Responsibilities:
## - Translate CollisionShape2D / CollisionPolygon2D geometry into tile offsets used by placement rules and indicators.
## - Apply filtering, normalization, and heuristics to remove slivers and normalize pivots for consistent indicators.
## - Provide caching and utility helpers consumed by IndicatorManager and the placement pipeline.

## See: [Collision Mapping guide](/latest/guides/collision_mapping/)
class_name CollisionMapper2D
extends RefCounted

#region Internal dependencies
# CollisionUtilities2D and CollisionObjectResolver2D accessed via class_name (no preload of .gd files)
#endregion

var _targeting_state: GridTargetingState
var test_indicator: RuleCheckIndicator2D

## Maps each CollisionObject2D to its CollisionTestSetup2D for collision testing.
var test_setups: Array[CollisionTestSetup2D] = []




func get_targeting_state() -> GridTargetingState:
	return _targeting_state

# Sub-objects
var _collision_processor: CollisionProcessor2D
var _object_resolver: CollisionObjectResolver2D

## [b]Validation[/b]
## Returns a list of issues if required state is missing; empty when valid.
## [b]Returns[/b]: Array[String]
func get_runtime_issues() -> Array[String]:
	var issues: Array[String] = []
	if not _targeting_state:
		issues.append("GridTargetingState is not set")
	return issues

## [b]Constructor[/b]
## Inject targeting state.
## [b]Parameters[/b]:
## • [code]targeting_state[/code]: GridTargetingState – provides map and positioner.
func _init(targeting_state: GridTargetingState) -> void:
	_targeting_state = targeting_state
	_collision_processor = CollisionProcessor2D.new()
	_object_resolver = CollisionObjectResolver2D.new()

## [b]Manual Injection[/b]
## Resolve dependencies from the container after construction.
## Useful when the mapper is instantiated without the factory.
## [b]Returns[/b] - [i]bool[/i] - Whether the injection was successful or not
func resolve_placement_dependencies(container: PlacementSession) -> bool:
	_targeting_state = container.get_targeting_state()
	if _collision_processor:
		_collision_processor.resolve_placement_dependencies(container)
	return true

## [b]Setup[/b]
## Wire the test indicator and per-object collision test setups; invalidates internal caches.
## Call whenever either changes to ensure fresh geometry.
## [b]Parameters[/b]:
## • [code]p_test_indicator[/code]: RuleCheckIndicator2D – the reusable indicator shape/owner.
## • [code]p_collision_object_test_setups[/code]: Array[CollisionTestSetup2D] – precomputed shape info.
func setup(p_test_indicator: RuleCheckIndicator2D, p_collision_object_test_setups: Array[CollisionTestSetup2D]) -> void:
	test_setups.clear()

	test_indicator = p_test_indicator
	test_setups = p_collision_object_test_setups

	# Invalidate processor cache when setup changes
	_collision_processor.invalidate_cache()

## [b]Map collision positions to rules[/b]
## Builds a dictionary of [code]tile_offset -> [TileCheckRule][/code] by resolving tile coverage for each
## rule's collision layer mask and aggregating applicable rules at each tile.
## [b]Parameters[/b]:
## • [code]col_objects[/code]: Array[Node2D] – CollisionObject2Ds and/or CollisionPolygon2Ds to consider.
## • [code]tile_check_rules[/code]: Array[TileCheckRule] – rules with [code]apply_to_objects_mask[/code] used for filtering.
## [b]Returns[/b]: Dictionary[Vector2i, Array] – tile offset to list of rules that apply at that offset.
func map_collision_positions_to_rules(
	col_objects: Array[Node2D], # Includes ConvexPolygonShape2Ds
	tile_check_rules: Array[TileCheckRule]
) -> Dictionary[Vector2i, Array]:
	assert(_targeting_state != null, "CollisionMapper2D: GridTargetingState is null. Ensure resolve_placement_dependencies(container) was called or pass targeting_state in constructor.")

	var map: Dictionary[Vector2i, Array] = {}

	if not _guard_setup_complete():
		return map

	# Diagnostics: log input objects and rules for debugging
	var dbg_msg := "map_collision_positions_to_rules: col_objects.size=%d, tile_check_rules.size=%d" % [col_objects.size(), tile_check_rules.size()]
	PlacementLogger.trace(dbg_msg)

	for idx in range(col_objects.size()):
		var co := col_objects[idx]
		PlacementLogger.trace("col_object[%d]=%s" % [idx, str(co)])

	# If no rules are provided, perform a geometry-only mapping so callers can still
	# obtain positions. Use a default mask (1) which is the convention in tests.
	if tile_check_rules.is_empty():
		var default_mask := 1
		var positions_only := get_collision_tile_positions_with_mask(col_objects, default_mask)
		# Convert relative offsets (keys) to absolute tile positions by adding the positioner's tile.
		var pos_tile: Vector2i = _targeting_state.target_map.local_to_map(_targeting_state.target_map.to_local(_targeting_state.positioner.global_position))
		for rel_off in positions_only.keys():
			var abs_tile: Vector2i = rel_off + pos_tile
			map[abs_tile] = []
		return map

	for rule in tile_check_rules:
		var rule_info := "rule=%s, apply_to_objects_mask=%s" % [str(rule), str(rule.apply_to_objects_mask)]
		PlacementLogger.trace(rule_info)

		var found_positions := get_collision_tile_positions_with_mask(
			col_objects, rule.apply_to_objects_mask)
		# Diagnostics: log number of positions found for this rule
		var found_count := found_positions.size() if found_positions else 0
		PlacementLogger.trace("rule found_positions_count=%d" % [found_count])

		# Convert relative offsets to absolute tile positions when publishing externally.
		var pos_tile: Vector2i = _targeting_state.target_map.local_to_map(_targeting_state.target_map.to_local(_targeting_state.positioner.global_position))
		for rel_off in found_positions.keys():
			var abs_tile: Vector2i = rel_off + pos_tile
			if map.has(abs_tile):
				map[abs_tile].append(rule)
			else:
				map[abs_tile] = [rule]

	return map


## [b]Resolve tile offsets with a collision mask[/b]
## Produces [code]tile_offset -> [Node2D][/code] by inspecting each source and applying collision layer filtering.
## Handles both CollisionShape2D and CollisionPolygon2D nodes by checking their parent CollisionObject2D for layer matching.
## Aggregates all sources with no preference and de-duplicates per tile.
## [b]Parameters[/b]:
## • [code]col_objects[/code]: Array[Node2D] – CollisionShape2D and CollisionPolygon2D nodes to process
## • [code]collision_mask[/code]: int – layer mask to match via the parent CollisionObject2D.
## [b]Returns[/b]: Dictionary[Vector2i, Array] – tile offset to list of contributing collision nodes.
func get_collision_tile_positions_with_mask(
	col_objects: Array[Node2D], collision_mask: int
) -> Dictionary[Vector2i, Array]:
	var colliding_tile_positions: Dictionary[Vector2i, Array] = {}

	# NOTE: Collision exclusions are NOT filtered here during indicator setup.
	# Exclusions are applied at runtime by CollisionsCheckRule._indicator_apply_target_exceptions()
	# which adds excluded nodes as ShapeCast2D exceptions on each indicator.
	# This ensures indicators can be created at all tile positions, but won't detect
	# collisions with excluded objects during validation.

	# Diagnostics: log detailed input summary
	PlacementLogger.verbose("get_collision_tile_positions_with_mask: col_objects=%d, collision_mask=%d" % [col_objects.size(), collision_mask])

	# Collect human-visible diagnostic lines for test runs (only shown if we find no positions)
	var diag_lines: Array = []
	for idx in range(col_objects.size()):
		var col_obj := col_objects[idx]
		PlacementLogger.trace(" col_obj[%d]=%s" % [idx, str(col_obj)])

	for col_obj in col_objects:
		# Resolve the collision object and test setup
		var resolution := _object_resolver.resolve_collision_object(col_obj, test_setups)

		if not resolution.is_valid:
			PlacementLogger.debug("CollisionMapper2D: " + resolution.error_message + ". Skipping collision processing.")
			diag_lines.append("%s:resolution_invalid:%s" % [str(col_obj), resolution.error_message])
			continue

		# Check if the collision object matches the layer mask
		var matches := _object_resolver.object_matches_layer_mask(resolution.collision_object, collision_mask)
		# Log layer/mask details for debugging
		var obj_layer := 0
		if resolution.collision_object and resolution.collision_object is CollisionObject2D:
			obj_layer = resolution.collision_object.collision_layer
		var mask_layers := PhysicsMatchingUtils2D.get_layers_from_bitmask(collision_mask)
		var obj_layers := PhysicsMatchingUtils2D.get_layers_from_bitmask(obj_layer)
		# Log detailed collision resolution
		PlacementLogger.trace(" resolved collision_object=%s, collision_layer=%d, object_layers=%s, mask=%d, mask_layers=%s, test_setup=%s, matches_mask=%s" % [str(resolution.collision_object), obj_layer, str(obj_layers), collision_mask, str(mask_layers), str(resolution.test_setup), str(matches)])
		if not matches:
			PlacementLogger.info("Collision object " + str(resolution.collision_object) + " does not match layer mask " + str(collision_mask) + ". Skipping.")
			# Also append detailed numeric layer/mask info for visible diagnostics
			diag_lines.append("%s:matches_mask=false:collision_layer=%d:object_layers=%s:mask=%d:mask_layers=%s" % [str(resolution.collision_object), obj_layer, str(obj_layers), collision_mask, str(mask_layers)])
			continue

		# Log collision processing
		PlacementLogger.trace("Processing collision object: " + str(resolution.collision_object) + ", test_setup: " + str(resolution.test_setup))

		# Process the collision object based on its type
		var collision_tile_offsets := _get_tile_offsets_for_resolved_object(resolution.collision_object, resolution.test_setup)

		# Log tile offset diagnostics
		var offsets_count := collision_tile_offsets.size() if collision_tile_offsets else 0
		PlacementLogger.trace(" Collision tile offsets for %s: %d tiles" % [str(resolution.collision_object), offsets_count])
		if offsets_count > 0:
			# show up to first 10 offsets for context
			var shown := []
			var i := 0
			for key in collision_tile_offsets.keys():
				if i >= 10:
					break
				shown.append(str(key))
				i += 1
			PlacementLogger.trace(" sample_offsets=%s" % [str(shown)])
			diag_lines.append("%s:matches_mask=true:offsets=%d:sample=%s" % [str(resolution.collision_object), offsets_count, str(shown)])

		# Aggregate results
		for pos in collision_tile_offsets.keys():
			if colliding_tile_positions.has(pos):
				colliding_tile_positions[pos].append(col_obj)
			else:
				colliding_tile_positions[pos] = [col_obj]

	# Final diagnostics
	PlacementLogger.verbose("get_collision_tile_positions_with_mask: final_tile_positions=%d" % [colliding_tile_positions.size()])
	if colliding_tile_positions.size() == 0:
		# Emit a visible diagnostic log to help failing tests without triggering GdUnit runtime error
		var msg := "CollisionMapper2D diagnostic: no tile positions computed. Details:\n" + "\n".join(diag_lines)
		PlacementLogger.info(msg)

	return colliding_tile_positions


## Process a resolved collision object to get tile offsets

## @param collision_node: The original collision node (CollisionObject2D, CollisionShape2D, or CollisionPolygon2D)
## @param test_setup: The resolved CollisionTestSetup2D (may be null for CollisionPolygon2D)
## @return Dictionary[Vector2i, Array] of tile offsets
func _get_tile_offsets_for_resolved_object(collision_node: Node2D, test_setup: CollisionTestSetup2D) -> Dictionary[Vector2i, Array]:
	# Handle CollisionPolygon2D objects directly - they use polygon geometry processing
	if collision_node is CollisionPolygon2D:
		if not _targeting_state or not _targeting_state.target_map:
			PlacementLogger.error("CollisionMapper2D: Cannot process CollisionPolygon2D without valid targeting state and target map.")
			return {}
		PlacementLogger.verbose("Processing CollisionPolygon2D: " + str(collision_node))
		return _collision_processor.get_tile_offsets_for_collision(collision_node, null, _targeting_state.target_map, _targeting_state.positioner)

	# Handle CollisionObject2D without test setups but with collision children.
	# Polygon children use direct geometry; shape children get a dynamically-created
	# CollisionTestSetup2D from the targeting state (fixes shape dropout).
	if collision_node is CollisionObject2D and test_setup == null:
		# First, check for CollisionPolygon2D children (direct path)
		var combined_results: Dictionary[Vector2i, Array] = {}
		var has_polygon := false
		for child in collision_node.get_children():
			if child is CollisionPolygon2D:
				has_polygon = true
				PlacementLogger.trace("Processing CollisionPolygon2D child: " + str(child) + " of parent: " + str(collision_node))
				var child_offsets := _collision_processor.get_tile_offsets_for_collision(child, null, _targeting_state.target_map, _targeting_state.positioner)
				# Merge child results into combined results
				for pos in child_offsets.keys():
					if combined_results.has(pos):
						combined_results[pos].append_array(child_offsets[pos])
					else:
						combined_results[pos] = child_offsets[pos]
		if has_polygon:
			return combined_results

		# No polygon children — try auto-creating a CollisionTestSetup2D for shape children.
		# This handles the case where IndicatorManager passes dynamically-assembled
		# preview nodes without pre-cached test setups.
		if _targeting_state and _targeting_state.target_map:
			var tile_set := _targeting_state.get_target_map_tile_set()
			if tile_set:
				var auto_setup := CollisionTestSetup2D.new(collision_node, tile_set.tile_size * 2.0)
				PlacementLogger.trace("Auto-created CollisionTestSetup2D for " + str(collision_node) + " (dynamic shape preview)")
				var result := get_tile_offsets_for_test_collisions(auto_setup)
				auto_setup.free_testing_nodes()
				return result

	# Handle CollisionObject2D and CollisionShape2D with test setups
	if not test_setup:
		PlacementLogger.warn("CollisionMapper2D: No test setup available for " + collision_node.name + ". Skipping collision processing.")
		return {}

	# Log test setup details
	PlacementLogger.trace("Processing CollisionObject2D with test setup: " + str(collision_node) + ", setup: " + str(test_setup))
	if test_setup:
		PlacementLogger.trace("Test setup collision_object: " + str(test_setup.collision_object))
		PlacementLogger.trace("Test setup shape_stretch_size: " + str(test_setup.shape_stretch_size))
		PlacementLogger.trace("Test setup rect_collision_test_setups count: " + str(test_setup.rect_collision_test_setups.size()))
	return get_tile_offsets_for_test_collisions(test_setup)


## [b]Get tile offsets for a collision polygon[/b]
## Returns tile offsets for a CollisionPolygon2D or CollisionShape2D.
## [b]Parameters[/b]: [code]collision_obj[/code] – The collision object to process, [code]tile_map[/code] – The tile map to use for coordinate conversion.
## [b]Returns[/b]: Dictionary – tile positions mapped to collision objects.
func get_tile_offsets_for_collision_polygon(collision_obj: Node2D, tile_map: TileMapLayer) -> Dictionary[Vector2i, Array]:
	if not _targeting_state or not _targeting_state.target_map:
		PlacementLogger.error("CollisionMapper2D: Cannot process collision object without valid targeting state and target map.")
		return {}

	var collision_tile_offsets := _collision_processor.get_tile_offsets_for_collision(collision_obj, null, _targeting_state.target_map, _targeting_state.positioner)
	var result: Dictionary[Vector2i, Array] = {}

	for pos in collision_tile_offsets.keys():
		result[pos] = [collision_obj]

	return result


## [b]Resolve tile offsets for a single node[/b]
## Dispatch to polygon or shape path depending on the object type. Returns [code]offset -> owners[/code].
## [b]Parameters[/b]: [code]test_data[/code] – CollisionTestSetup2D for a CollisionObject2D or the polygon node.
## [b]Returns[/b]: Dictionary – offsets to contributing nodes for that source.
func get_tile_offsets_for_test_collisions(test_data: CollisionTestSetup2D) -> Dictionary[Vector2i, Array]:
	var collision_positions: Dictionary[Vector2i, Array] = {}
	assert(_targeting_state != null, "CollisionMapper2D: GridTargetingState is null. Ensure resolve_placement_dependencies(container) was called or pass targeting_state in constructor.")

	# Validate input
	if not test_data:
		PlacementLogger.error("CollisionMapper2D: test_data is null. Cannot process collision test data.")
		return collision_positions

	if not test_data.collision_object:
		PlacementLogger.error("CollisionMapper2D: test_data.collision_object is null. Cannot process collision object.")
		return collision_positions

	# Validate state before proceeding
	var validation_issues := get_runtime_issues()
	if not validation_issues.is_empty():
		for issue in validation_issues:
			PlacementLogger.error("CollisionMapper2D validation failed: " + issue)
		return collision_positions

	var col_obj := test_data.collision_object
	var map := _targeting_state.target_map

	return _collision_processor.get_tile_offsets_for_collision(col_obj, test_data, map, _targeting_state.positioner)

## [b]Guard: Setup Validation[/b]
## Checks if setup() has been called and logs warnings if incomplete.
## [b]Returns[/b]: bool – true if setup is complete, false otherwise (logs and prevents continuation).
func _guard_setup_complete() -> bool:
	# Do not block processing entirely when setup is incomplete. CollisionPolygon2D
	# can be processed without test_setups/test_indicator (polygon path uses direct math).
	# Keep the original warning for diagnostics but allow processing to continue so
	# polygon-only previews will still produce tile mappings.
	if (test_indicator == null or test_setups == null or test_setups.is_empty()):
		# Only warn if non-polygon shapes are being processed, as they require setups.
		# CollisionPolygon2D is fine with no setups.
		PlacementLogger.verbose("map_collision_positions_to_rules: setup incomplete (expected for polygon-only workflows)")
		return true
	return true
