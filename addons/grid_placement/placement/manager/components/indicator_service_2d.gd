## Service component that IndicatorManager uses to create, position, and
## destroy [RuleCheckIndicator2D] instances.
##
## Encapsulates indicator setup, collision mapping, and diagnostic reporting;
## static creation lives in [IndicatorFactory2D] and [IndicatorSetupUtils].
##
## See guides/placement-workflow.md and guides/custom-placement-rules.md.
class_name IndicatorService2D
extends RefCounted

## Player-facing reason when the preview cannot be set up. Developer detail is logged.
const MSG_SETUP_NOT_READY := "Placement isn't ready yet."

## Emitted when the managed indicators change, including on reset.
signal indicators_changed(_indicators: Array[RuleCheckIndicator2D])

var _indicators: Array[RuleCheckIndicator2D] = []
var _collision_mapper : CollisionMapper2D
var _testing_indicator: RuleCheckIndicator2D
var _indicator_template: PackedScene
var _targeting_state: GridTargetingState
var _indicators_parent : Node
var _indicator_z_index: int = IndicatorFactory2D.DEFAULT_Z_INDEX

func _init(p_indicators_parent : Node, p_targeting_state: GridTargetingState, p_indicator_template : PackedScene) -> void:
	_indicators_parent = p_indicators_parent
	_indicator_template = p_indicator_template
	_targeting_state = p_targeting_state
	_collision_mapper = CollisionMapper2D.new(_targeting_state)

## Frees the cached testing indicator. It may be detached from the tree, so
## scene-tree cleanup alone would leave an orphan.
func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		if _testing_indicator != null and is_instance_valid(_testing_indicator):
			# Remove from parent just in case (free() rejects nodes with parents)
			var p := _testing_indicator.get_parent()
			if p != null:
				p.remove_child(_testing_indicator)
			_testing_indicator.free()
			_testing_indicator = null

## Injects dependencies into the collision mapper and reads the indicator
## z_index from the bundle settings. Returns true when injection succeeded.
func resolve_placement_dependencies(container: PlacementSession) -> bool:
	var collision_mapper_injected : bool = _collision_mapper.resolve_placement_dependencies(container)
	if container.grid_placement_bundle != null and container.grid_placement_bundle.settings != null and container.grid_placement_bundle.settings.building != null:
		_indicator_z_index = container.grid_placement_bundle.settings.building.indicator_z_index
	return collision_mapper_injected

## Forces every managed indicator to refresh its shapecast collision state.
func force_update() -> void:
	for indicator in _indicators:
		if is_instance_valid(indicator):
			# call(), not a typed call: the native name binds the engine method (#1858).
			indicator.call(&"force_shapecast_update")

## Returns validation issues for the service's dependencies (empty when valid).
## Non-mutating, so safe to call often.
func get_runtime_issues() -> Array[String]:
	var issues: Array[String] = []

	if not _indicators_parent:
		issues.append("Indicators parent node is not set")
	elif not is_instance_valid(_indicators_parent):
		issues.append("Indicators parent node is not valid")

	if not _indicator_template:
		issues.append("Indicator template is not set")
	elif not is_instance_valid(_indicator_template):
		issues.append("Indicator template is not valid")

	if not _targeting_state:
		issues.append("GridTargetingState is not set")

	if _collision_mapper:
		issues.append_array(_collision_mapper.get_runtime_issues())

	return issues

## Frees all managed indicators and collision test setups, clears the testing
## indicator, and sweeps orphaned testing indicators from [param parent_node]
## and the indicators parent. Emits [signal indicators_changed].
func reset(parent_node: Node = null) -> void:
	# Clear first to prevent stale references.
	free_indicators(_indicators)

	# Force-clear if free_indicators left residue.
	if not _indicators.is_empty():
		PlacementLogger.warn( "Indicators array not properly cleared after free_indicators. Forcing clear.")
		_indicators.clear()
		indicators_changed.emit(_indicators)

	if _collision_mapper != null and not _collision_mapper.test_setups.is_empty():
		for test_setup: CollisionTestSetup2D in _collision_mapper.test_setups:
			if test_setup != null:
				test_setup.free_testing_nodes()
		_collision_mapper.test_setups.clear()

	if _testing_indicator != null:
		if is_instance_valid(_testing_indicator):
			# Godot 4 rejects free() on parented nodes; remove first.
			var p := _testing_indicator.get_parent()
			if p != null:
				p.remove_child(_testing_indicator)
			# Immediate free; queue_free() is deferred and breaks test isolation.
			_testing_indicator.free()
		_testing_indicator = null

	# Sweep leftover testing indicators from both parents.
	var cleanup_parents: Array = []
	if _indicators_parent != null:
		cleanup_parents.append(_indicators_parent)
	if parent_node != null and parent_node != _indicators_parent:
		cleanup_parents.append(parent_node)
	for cleanup_parent in cleanup_parents:
		var children: Array[Node] = cleanup_parent.get_children()
		for child in children:
			# Name match also catches "@_TestingIndicator" scene variants.
			if child.name.contains("_TestingIndicator"):
				if is_instance_valid(child):
					# Godot 4 rejects free() on parented nodes; remove first.
					var p: Node = child.get_parent()
					if p != null:
						p.remove_child(child)
					child.free()

## Returns a copy of the managed indicators.
func get_indicators() -> Array[RuleCheckIndicator2D]:
	return _indicators.duplicate()
## Returns the collision mapper.
func get_collision_mapper() -> CollisionMapper2D:
	return _collision_mapper
# @leaky-allowlist: state resource whose setter is the public mutation API; indicators_changed is that contract
func set_indicators(value: Array[RuleCheckIndicator2D]) -> void:
	if value == _indicators:
		return
	_indicators = value
	indicators_changed.emit(_indicators)

## Creates and positions indicators for [param p_test_object].
##
## CONTRACT: when the preview has no collision shapes, report.indicators is
## empty. [CollisionsCheckRule] then fails explicitly, while
## [TileCheckRule.get_failing_indicators] receives no indicators and returns []
## (pass by design). Add an Area2D + CollisionShape2D to previews that need
## visual feedback from a custom rule.
func setup_indicators(p_test_object: Node2D, p_tile_check_rules: Array[TileCheckRule], p_footprint_rotation_degrees: float = 0.0) -> IndicatorSetupReport:
	var report := IndicatorSetupReport.new(p_tile_check_rules, _targeting_state, _indicator_template)
	if not report.validate_setup_environment(p_test_object):
		return _player_setup_failure(report, "guard prevented indicator setup; report issues=" + str(report.issues))
	if _is_centered_preview(p_test_object):
		report.add_note("preview_centered")

	# Add null validation for critical dependencies
	if _collision_mapper == null:
		return _player_setup_failure(report, "Collision mapper is not available")
	if _indicator_template == null:
		return _player_setup_failure(report, "Indicator template is not available")
	if _indicators_parent == null:
		return _player_setup_failure(report, "Indicators parent is not available")

	PlacementLogger.verbose("setup_indicators: p_test_object=%s, rules_count=%d, template=%s, parent=%s" % [
		p_test_object.name if p_test_object else "null",
		p_tile_check_rules.size(),
		_indicator_template.resource_path if _indicator_template else "null",
		_indicators_parent.name if _indicators_parent else "null"
	])

	# Use static utility to execute the core setup logic while keeping a shared testing indicator
	var testing_indicator := get_or_create_testing_indicator(_indicators_parent)
	if not is_instance_valid(testing_indicator):
		return _player_setup_failure(report, "failed to obtain testing indicator")
	testing_indicator.clear()
	var setup_result := IndicatorSetupUtils.execute_indicator_setup(
		p_test_object, p_tile_check_rules, _collision_mapper, _indicator_template,
		_indicators_parent, _targeting_state, testing_indicator, _indicator_z_index,
		p_footprint_rotation_degrees
	)

	# Free the testing indicator: it is a collision probe, not visual feedback.
	# Lazy creation in get_or_create_testing_indicator() makes this safe.
	if is_instance_valid(testing_indicator):
		var testing_parent := testing_indicator.get_parent()
		if testing_parent != null:
			testing_parent.remove_child(testing_indicator)
		testing_indicator.free()
		_testing_indicator = null

	PlacementLogger.verbose("setup_indicators: setup_result has_issues=%s, indicators_count=%d, position_rules_map_size=%d" % [
		setup_result.has_issues(),
		setup_result.indicators.size(),
		setup_result.position_rules_map.size()
	])
	if setup_result.has_issues():
		for issue in setup_result.issues:
			PlacementLogger.warn("setup_indicators issue: %s" % issue)

	if setup_result.has_issues():
		return _player_setup_failure(report, ", ".join(setup_result.issues))

	report.owner_shapes = setup_result.owner_shapes
	var test_setups: Array[CollisionTestSetup2D] = setup_result.test_setups
	report.set_test_setups(test_setups)

	# Reuse managed indicators that match by tile position and free the rest.
	var reconciled: Array[RuleCheckIndicator2D] = _reconcile_indicators(setup_result.indicators)
	report.indicators = reconciled
	report.position_rules_map = setup_result.position_rules_map
	report.tile_positions = setup_result.position_rules_map.keys()

	set_indicators(report.indicators)

	report.add_note("setup_indicators: computed position_rules_map with %d entries" % setup_result.position_rules_map.size())
	report.add_note("setup_indicators: completed")

	report.finalize()
	_log_summary(report)
	return report

## Replaces setup issues on [param p_report] with one player-facing reason.
## The developer detail goes to the developer log, never the action log.
func _player_setup_failure(p_report: IndicatorSetupReport, p_detail: String) -> IndicatorSetupReport:
	PlacementLogger.warn("[IndicatorService2D] setup_indicators: " + p_detail)
	p_report.issues.clear()
	p_report.add_issue(MSG_SETUP_NOT_READY)
	return p_report

## Records whether the preview is centered on the active positioner.
func _is_centered_preview(p_test_object: Node2D) -> bool:
	if _targeting_state == null or _targeting_state.positioner == null:
		return false
	return p_test_object.get_parent() == _targeting_state.positioner and p_test_object.position.is_zero_approx()

## Returns how many indicators setup would create, or -1 on failure. Runs the
## same collision analysis without creating indicators.
func calculate_indicator_count(p_test_object: Node2D, p_tile_check_rules: Array[TileCheckRule]) -> int:
	return IndicatorSetupUtils.calculate_indicator_count(
		p_test_object,
		p_tile_check_rules,
		_collision_mapper,
		_indicator_template,
		_indicators_parent
	)

## Returns the shared testing indicator, creating it lazily when missing.
func get_or_create_testing_indicator(parent_node: Node) -> RuleCheckIndicator2D:
	if _testing_indicator == null or not is_instance_valid(_testing_indicator):
		_testing_indicator = IndicatorSetupUtils.create_testing_indicator(_indicator_template, parent_node)
	# Re-attach if a previous setup removed it from the tree.
	if is_instance_valid(_testing_indicator):
		if _testing_indicator.get_parent() == null:
			parent_node.add_child(_testing_indicator)
	return _testing_indicator

## Returns managed indicators in collision. Uses the cached collision
## state when threaded physics is enabled to avoid DirectSpaceState errors.
func get_colliding_indicators() -> Array[RuleCheckIndicator2D]:
	var colliding_indicators : Array[RuleCheckIndicator2D] = []
	for indicator in _indicators:
		if not is_instance_valid(indicator):
			continue
		var use_cache := false
		if ProjectSettings.get_setting("physics/2d/run_on_separate_thread", false):
			if not indicator.is_in_physics_process():
				use_cache = true
		var is_col: bool = indicator.cached_is_colliding if use_cache else indicator.is_colliding()
		if is_col:
			colliding_indicators.append(indicator)
	return colliding_indicators

## Returns unique nodes colliding with any managed indicator. Uses the cached
## state when threaded physics is enabled to avoid DirectSpaceState errors.
func get_colliding_nodes() -> Array[Node2D]:
	var colliding_nodes: Array[Node2D] = []
	for indicator in _indicators:
		if not is_instance_valid(indicator):
			continue
		var use_cache := false
		if ProjectSettings.get_setting("physics/2d/run_on_separate_thread", false):
			if not indicator.is_in_physics_process():
				use_cache = true
		var is_col: bool = indicator.cached_is_colliding if use_cache else indicator.is_colliding()
		if not is_col:
			continue
		var colliders: Array[Node] = []
		if use_cache:
			colliders = indicator.cached_colliders
		else:
			var count: int = indicator.get_collision_count()
			for i in range(count):
				var collider := indicator.get_collider(i)
				if collider:
					colliders.append(collider)
		for collider in colliders:
			if collider != null and not colliding_nodes.has(collider):
				colliding_nodes.append(collider)
	return colliding_nodes

## Frees [param to_free] and clears the managed list, emitting
## [signal indicators_changed]. Copies the input before clearing.
func free_indicators(to_free: Array[RuleCheckIndicator2D]) -> void:
	if to_free == null or to_free.is_empty():
		return

	# Copy before clearing to keep iteration safe.
	var indicators_to_free := to_free.duplicate()

	# Clear immediately to prevent stale references.
	_indicators.clear()
	indicators_changed.emit(_indicators)

	for indicator in indicators_to_free:
		if is_instance_valid(indicator):
			# Drop rule references before freeing.
			indicator.clear()

			# Godot 4 rejects free() on parented nodes; remove first.
			var parent: Node = indicator.get_parent()
			if parent != null:
				parent.remove_child(indicator)

			# Immediate free; queue_free() is deferred and breaks test isolation.
			indicator.free()
		else:
			PlacementLogger.warn( "Attempted to free invalid indicator: %s" % indicator)

	# Guard against residue.
	if not _indicators.is_empty():
		PlacementLogger.error( "CRITICAL: Indicators array should be empty after free_indicators but contains %d items" % _indicators.size())
		_indicators.clear()
		indicators_changed.emit(_indicators)

func clear_indicators() -> void:
	# Gate the debug line to keep test output quiet.
	if OS.get_environment("PLACEMENT_VERBOSE_INDICATORS") == "1":
		PlacementLogger.verbose("DEBUG: clear_indicators called")
	free_indicators(_indicators.duplicate())


func _log_summary(p_report : IndicatorSetupReport) -> void:
	PlacementLogger.verbose( "Indicator Setup Report Summary:")
	for note in p_report.notes:
		PlacementLogger.verbose( "%s" % note)

## Returns the tile position of [param indicator], or Vector2i.ZERO when unavailable.
func _get_indicator_tile_pos(indicator: RuleCheckIndicator2D) -> Vector2i:
	if indicator == null:
		return Vector2i.ZERO
	# target_map is a property; has_method() would always be false.
	var map_layer := _targeting_state.target_map if _targeting_state else null
	if map_layer == null:
		return Vector2i.ZERO
	return map_layer.local_to_map(map_layer.to_local(indicator.global_position))

## Reuses managed indicators that match new ones by tile position (clearing and
## re-adding rules), frees unmatched managed indicators and duplicate new ones,
## and returns the final managed list.
func _reconcile_indicators(new_indicators: Array[RuleCheckIndicator2D]) -> Array[RuleCheckIndicator2D]:
	var final_indicators: Array[RuleCheckIndicator2D] = []

	var existing_by_pos := {}
	for ind in _indicators:
		if not is_instance_valid(ind):
			continue
		var pos := _get_indicator_tile_pos(ind)
		if pos != null:
			existing_by_pos[pos] = ind

	var reused_existing := []

	for new_ind in new_indicators:
		if not is_instance_valid(new_ind):
			continue
		var new_pos := _get_indicator_tile_pos(new_ind)
		var used: RuleCheckIndicator2D = null
		if new_pos != null and existing_by_pos.has(new_pos):
			used = existing_by_pos[new_pos]
			# Consume the match.
			existing_by_pos.erase(new_pos)

		if used != null and is_instance_valid(used):
			used.clear()
			for r in new_ind.get_rules():
				used.add_rule(r)
			used.global_position = new_ind.global_position
			if is_instance_valid(new_ind):
				var p := new_ind.get_parent()
				if p != null:
					p.remove_child(new_ind)
				new_ind.free()
			final_indicators.append(used)
			reused_existing.append(used)
		else:
			final_indicators.append(new_ind)

	# Free unmatched managed indicators.
	for pos_key in existing_by_pos.keys():
		var leftover: Variant = existing_by_pos[pos_key]
		if is_instance_valid(leftover):
			leftover.clear()
			var p2: Node = leftover.get_parent()
			if p2 != null:
				p2.remove_child(leftover)
			leftover.free()

	return final_indicators
