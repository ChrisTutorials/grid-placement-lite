## Coordinates placement validation and indicator visualization.
##
## Creates and displays rule-check indicators, integrates with rule-based
## validation, and re-emits indicator changes for UI listeners.
## This node is the 2D rule/validation host; consumers read placement validity through [PlacementReport]/service results, and this node never decides game-world consequences.
class_name IndicatorManager
extends PlacementNode2D

## Emitted when the active placement indicators change.
signal indicators_changed(indicators: Array[RuleCheckIndicator2D])

const DEFAULT_NAME = "IndicatorManager"

## True after [method initialize] completes.
var initialized : bool = false

# Injected dependencies.
var _indicator_context: IndicatorContext = null
var _owner_context : PlacementOwnerProvider

var _indicator_template: PackedScene = null
var _targeting_state: GridTargetingState = null
var _manipulation_state: ManipulationState = null

#region Subsystem Components
var _indicator_service: IndicatorService2D
var _placement_validator: PlacementValidator = null
var _last_setup_test_object: Node = null
## Tile-check rules of the last setup, so a suppressed-transform preview can
## re-derive its claimed cells when its logical rotation advances.
var _last_tile_check_rules: Array[TileCheckRule] = []
#endregion

## Returns dependency validation issues (empty when valid).
func get_runtime_issues() -> Array[String]:
	var issues: Array[String] = []

	if _indicator_context == null:
		issues.append("IndicatorContext is not set")
	if _indicator_template == null:
		issues.append("Indicator template (rule_check_indicator) not set")
	if _targeting_state == null:
		issues.append("GridTargetingState is not set")
	else:
		issues.append_array(_targeting_state.get_runtime_issues())

	if _placement_validator == null:
		issues.append("PlacementValidator not initialized")
	if _indicator_service == null:
		issues.append("IndicatorService2D not initialized")
	return issues

func _init() -> void:
	name = DEFAULT_NAME

## Resolves dependencies from [param p_container].
func resolve_placement_dependencies(p_container: PlacementSession) -> void:
	var context := p_container.get_contexts().indicator
	var owner_context := p_container.get_contexts().owner
	var indicator_template := p_container.get_templates().rule_check_indicator
	var targeting_state := p_container.get_states().targeting
	var manipulation_state := p_container.get_states().manipulation
	var rules := p_container.get_placement_rules()
	initialize(context, owner_context, indicator_template, targeting_state, manipulation_state, rules)

## Initializes the manager from the session's contexts, states, and rules.
func initialize(
	p_indicator_context: IndicatorContext,
	p_owner_context: PlacementOwnerProvider,
	p_indicator_template: PackedScene,
	p_targeting_state: GridTargetingState,
	p_manipulation_state: ManipulationState,
	p_rules: Array[PlacementRule]
) -> void:
	_indicator_context = p_indicator_context
	_owner_context = p_owner_context
	_indicator_template = p_indicator_template
	_targeting_state = p_targeting_state
	_manipulation_state = p_manipulation_state

	if p_indicator_template == null:
		var error_msg := "CRITICAL: Indicator template is not set. Cannot generate placement indicators. "
		error_msg += "Check GridPlacementBundle.templates configuration."
		PlacementLogger.error(error_msg)
		return

	assert(_indicator_context != null, "IndicatorContext is null in IndicatorManager")
	_indicator_context.set_manager(self)

	_placement_validator = PlacementValidator.new(p_rules)
	_indicator_service = IndicatorService2D.new(self, p_targeting_state, p_indicator_template)
	# Forward changes so UI updates on signals instead of polling every frame.
	if not _indicator_service.indicators_changed.is_connected(_on_service_indicators_changed):
		_indicator_service.indicators_changed.connect(_on_service_indicators_changed)

	# Clean up indicators on manipulation cancellation; guard duplicate
	# connections in tests.
	if _manipulation_state != null:
		if not _manipulation_state.action_performed.is_connected(_on_manipulation_action_performed):
			_manipulation_state.action_performed.connect(_on_manipulation_action_performed)

	# Keep 2D overlays axis-aligned as the preview rotates/flips.
	_connect_preview_transform_signals()

	initialized = true

## Sets up placement indicators for [param p_test_object] with
## [param p_tile_check_rules].
func setup_indicators(p_test_object: Node2D, p_tile_check_rules: Array[TileCheckRule]) -> IndicatorSetupReport:
	if p_tile_check_rules.is_empty():
		if _indicator_service != null:
			_indicator_service.reset(self)

		var empty_report := IndicatorSetupReport.new(p_tile_check_rules, _targeting_state, _indicator_template)
		empty_report.add_note("No tile check rules provided; indicator generation skipped.")
		return empty_report

	# Reset only when the preview changes; reuse across frames cuts allocations.
	if _indicator_service != null:
		if p_test_object != self._last_setup_test_object:
			_indicator_service.reset(self)
	queue_redraw()
	if _indicator_service == null:
		PlacementLogger.error("IndicatorService2D not assigned. Cannot setup indicators.")
		return null

	var report := _indicator_service.setup_indicators(p_test_object, p_tile_check_rules, _footprint_rotation_degrees())
	self._last_setup_test_object = p_test_object
	_last_tile_check_rules = p_tile_check_rules
	_connect_preview_transform_signals()
	align_indicators_axis_aligned()
	return report

## Logical rotation the mapper cannot see when the preview suppresses its
## transform ([member ManipulatableSettings.disable_rotation_transform]): the
## mapper reads node transforms, so a suppressed preview would claim the same
## cells at every facing. Transform-rotating previews return 0.0.
func _footprint_rotation_degrees() -> float:
	var parent := _preview_parent()
	if parent == null or not parent.is_rotation_transform_disabled():
		return 0.0
	return parent.get_logical_rotation_degrees()

func _preview_parent() -> ManipulationParent:
	if _manipulation_state == null:
		return null
	var parent: ManipulationParent = _manipulation_state.parent
	return parent if parent != null and is_instance_valid(parent) else null

## Keeps the 2D per-cell overlays axis-aligned.
##
## Indicators express which cells the object claims; the preview communicates
## facing. The mapper already positions the cells, so indicator nodes must not
## inherit the preview's rotation or flip; that would skew overlay art and
## probes. Public so tests can pin the contract.
static func align_nodes_axis_aligned(p_indicators: Array) -> void:
	for indicator in p_indicators:
		if not (indicator is Node2D) or not is_instance_valid(indicator):
			continue
		# Explicit transform is exact; setting rotation/scale separately is
		# ambiguous under a mirrored parent.
		var node := indicator as Node2D
		node.global_transform = Transform2D(0.0, node.global_position)

func align_indicators_axis_aligned() -> void:
	align_nodes_axis_aligned(get_indicators())

## Shifts every managed indicator by [param p_world_delta] without rebuilding
## the indicator set. The mapped set is translation-invariant — the collision
## mapper derives relative tile offsets from pure shape geometry, and rules
## read live indicator positions plus live ShapeCast queries — so a rigid
## shift of the same preview at a new seat validates identically to a fresh
## setup. Callers must re-query collision state
## ([method ensure_fresh_collision_state]) and re-validate after shifting.
## Only valid while the preview, rotation, and rules match the live setup;
## any of those changing requires a full [method try_setup].
func translate_indicators(p_world_delta: Vector2) -> void:
	if p_world_delta.is_zero_approx():
		return
	for indicator in get_indicators():
		if is_instance_valid(indicator):
			indicator.global_position += p_world_delta

func _connect_preview_transform_signals() -> void:
	var parent := _preview_parent()
	if parent == null:
		return
	if not parent.rotated.is_connected(_on_preview_rotated):
		parent.rotated.connect(_on_preview_rotated)
	if not parent.flipped.is_connected(_on_preview_flipped):
		parent.flipped.connect(_on_preview_flipped)

func _on_preview_rotated(_degrees: float, _cardinal: int) -> void:
	# Transform-rotating previews already carry the new facing, so only the
	# overlays need re-aligning. Suppressed transforms move nothing, so the
	# claimed cells must be recomputed from the logical rotation.
	if _should_recompute_rotated_cells():
		_reapply_setup_for_rotation()
	align_indicators_axis_aligned()

## True when the preview suppresses its transform AND a setup exists to redo.
func _should_recompute_rotated_cells() -> bool:
	if _last_setup_test_object == null or not is_instance_valid(_last_setup_test_object):
		return false
	if _last_tile_check_rules.is_empty():
		return false
	var parent := _preview_parent()
	return parent != null and parent.is_rotation_transform_disabled()

## Re-derives claimed cells at the current logical rotation through the
## manager's setup path.
func _reapply_setup_for_rotation() -> void:
	setup_indicators(_last_setup_test_object, _last_tile_check_rules)

func _on_preview_flipped(_axis: int) -> void:
	align_indicators_axis_aligned()

## Returns the number of indicators setup would create, or -1 on failure.
func get_indicator_count(p_test_object: Node2D, p_tile_check_rules: Array[TileCheckRule]) -> int:
	if p_tile_check_rules.is_empty():
		return 0

	if _indicator_service == null:
		PlacementLogger.error("IndicatorService2D not assigned. Cannot calculate indicator count.")
		return -1

	return _indicator_service.calculate_indicator_count(p_test_object, p_tile_check_rules)

## Returns the current active placement indicators.
func get_indicators() -> Array[RuleCheckIndicator2D]:
	if _indicator_service == null:
		return []
	return _indicator_service.get_indicators()

## Returns indicators in collision.
func get_colliding_indicators() -> Array[RuleCheckIndicator2D]:
	if _indicator_service:
		return _indicator_service.get_colliding_indicators()
	var empty_indicators : Array[RuleCheckIndicator2D] = []
	return empty_indicators

## Returns nodes colliding with any indicators.
func get_colliding_nodes() -> Array[Node2D]:
	if _indicator_service:
		return _indicator_service.get_colliding_nodes()
	var empty_nodes : Array[Node2D] = []
	return empty_nodes

## Re-emits service indicator changes through [signal indicators_changed].
func _on_service_indicators_changed(p_indicators: Array[RuleCheckIndicator2D]) -> void:
	indicators_changed.emit(p_indicators)

## Attempts a placement setup and returns a report with indicators and issues.
func try_setup(p_entry_rules: Array[PlacementRule], p_gts : GridTargetingState, p_ignore_base := false, p_category_rules: Array[PlacementRule] = [], p_profile_ignore := false) -> PlacementReport:
	if not initialized or _placement_validator == null:
		PlacementLogger.error("IndicatorManager: try_setup() before initialize(); failing closed.")
		return _build_failed_report({}, null)
	if p_gts == null:
		PlacementLogger.error("IndicatorManager: try_setup() with null GridTargetingState; failing closed.")
		return _build_failed_report({}, null)
	tear_down()
	var combined_rules := _placement_validator.get_combined_rules(p_entry_rules, p_category_rules, p_ignore_base, p_profile_ignore)
	PlacementLogger.verbose("try_setup: Combined rules count: %d" % combined_rules.size())
	var validator_issues := _placement_validator.setup(combined_rules, p_gts)
	var target : Node = p_gts.target # The validated target is the node being placed.

	_log_target_diagnostics(target)

	# Once per placement start: log preview and rules for mask-mismatch debugging.
	_log_placement_start_diagnostics(target, combined_rules)

	if not validator_issues.is_empty():
		PlacementLogger.verbose("try_setup: Validation failed with issues: %s" % str(validator_issues))
		return _build_failed_report(validator_issues, target)

	var tile_check_rules: Array[TileCheckRule] = []
	for rule : PlacementRule in combined_rules:
		if rule is TileCheckRule:
			tile_check_rules.append(rule)

	PlacementLogger.verbose("try_setup: Setting up indicators for target %s with %d tile_check_rules" % [str(target), tile_check_rules.size()])
	var indicators_report: IndicatorSetupReport = null
	if target != null:
		indicators_report = setup_indicators(target, tile_check_rules)
	else:
		# No target, no indicators, no validation: fail the report so
		# callers cannot proceed as if setup succeeded.
		PlacementLogger.error("try_setup: Cannot setup indicators, target must be set on the GridTargetingState before calling try_setup.")
		return _build_failed_report({"target": ["Validation target must be set on the GridTargetingState before try_setup."]}, target)
	var report := PlacementReport.new(p_gts.get_owner(), target, indicators_report, PlacementEnums.Action.PLACE)
	report.placer_root = p_gts.get_owner_root()

	_log_indicator_report(indicators_report)
	return report

#region Logging Helpers
func _log_target_diagnostics(target: Node) -> void:
	if target != null:
		PlacementLogger.verbose("try_setup: target='%s' class='%s' children_count=%d" % [target.name, target.get_class(), target.get_child_count()])
	else:
		PlacementLogger.error("try_setup: target is null after validator setup!")
	var child_list := []
	if target != null:
		for c in target.get_children():
			child_list.append("%s:%s" % [c.get_class(), c.name])
			if c is CollisionPolygon2D or c is CollisionShape2D or c.get_class().find("Collision") != -1:
				PlacementLogger.verbose("try_setup: Found collision node under target -> %s:%s" % [c.get_class(), c.name])
	PlacementLogger.verbose("try_setup: target children = %s" % str(child_list))

## Logs preview and rule configuration for mask/layer mismatch debugging.
func _log_placement_start_diagnostics(p_preview: Node, p_rules: Array[PlacementRule]) -> void:
	PlacementLogger.debug("[PLACEMENT-START] Preview='%s' class='%s'" % [p_preview.name if p_preview else "null", p_preview.get_class() if p_preview else "null"])

	var collision_owners: Array[Node2D] = []
	if p_preview != null:
		for child in p_preview.get_children():
			if child is CollisionObject2D:
				collision_owners.append(child)
			for nested in child.get_children():
				if nested is CollisionObject2D:
					collision_owners.append(nested)

	if collision_owners.is_empty():
		PlacementLogger.debug("[PLACEMENT-START] WARNING: Preview has ZERO CollisionObject2D nodes. No indicators will be generated.")
	else:
		for owner in collision_owners:
			var layer: int = owner.collision_layer
			var layers_binary := String.num_int64(layer, 2).pad_zeros(20)
			PlacementLogger.debug("[PLACEMENT-START] CollisionOwner='%s' class='%s' collision_layer=%d (0b%s)" % [owner.name, owner.get_class(), layer, layers_binary])

	PlacementLogger.debug("[PLACEMENT-START] Rules count=%d" % p_rules.size())
	for i in range(p_rules.size()):
		var rule := p_rules[i]
		var rule_name := rule.resource_name if rule.resource_name else "<unnamed>"
		var rule_class := rule.get_class()
		var script_path: String = rule.get_script().resource_path if rule.get_script() else "<built-in>"

		if rule is TileCheckRule:
			var mask: int = rule.apply_to_objects_mask
			var mask_binary := String.num_int64(mask, 2).pad_zeros(20)
			PlacementLogger.debug("[PLACEMENT-START] Rule[%d] class='%s' name='%s' apply_to_objects_mask=%d (0b%s) script=%s" % [i, rule_class, rule_name, mask, mask_binary, script_path])

			# mask=0 never matches anything.
			if mask == 0:
				PlacementLogger.debug("[PLACEMENT-START] Rule[%d] WARNING: apply_to_objects_mask=0. This rule will NEVER match any collision object." % i)

			for owner in collision_owners:
				var matches: bool = (owner.collision_layer & mask) != 0
				var match_str := "MATCHES" if matches else "MISMATCH"
				PlacementLogger.debug("[PLACEMENT-START] Rule[%d] vs Owner='%s': %s (layer=%d & mask=%d = %d)" % [i, owner.name, match_str, owner.collision_layer, mask, owner.collision_layer & mask])
		else:
			PlacementLogger.debug("[PLACEMENT-START] Rule[%d] class='%s' name='%s' script=%s" % [i, rule_class, rule_name, script_path])

func _log_indicator_report(indicators_report: IndicatorSetupReport) -> void:
	if indicators_report != null:
		# Verbose only: the repeated summary trips the test runner's loop detector.
		PlacementLogger.verbose("Placement setup report: " + indicators_report.to_summary_string())
	else:
		PlacementLogger.error("try_setup: indicators_report is null!")
#endregion

func _build_failed_report(validator_issues: Dictionary, target: Node) -> PlacementReport:
	var owner: Node = _owner_context.get_effective_owner() if _owner_context != null else null
	return PlacementReport.from_failed_validation(validator_issues, owner, target)

func clear() -> void:
	tear_down()
	_indicator_service.free_indicators(get_indicators())

## Resets the manager, clearing indicators and validation state.
func tear_down() -> void:
	if _indicator_service != null:
		_indicator_service.reset(self)
	_last_setup_test_object = null
	queue_redraw()
	if _placement_validator != null:
		_placement_validator.tear_down()

## Applies placement rules through the validator. Returns the failing rule's
## issues, or an empty array when every rule applied.
func apply_rules() -> Array[String]:
	if _placement_validator != null:
		return _placement_validator.apply_rules()
	return []

## Validates placement using indicators and rules.
func validate_placement() -> ValidationResults:
	if _placement_validator == null:
		var error_result := ValidationResults.new(false, "PlacementValidator is not initialized")
		error_result.add_issue("PlacementValidator is null")
		return error_result
	return _placement_validator.validate_placement()


## Bulk-scan boolean verdict for the current seat: fail-fast, no logging.
## False when no validator is configured (matching the error result above).
func validate_placement_fast() -> bool:
	if _placement_validator == null:
		return false
	return _placement_validator.validate_placement_fast()

## Injects collision-mapper dependencies from [param container].
func inject_collision_mapper_dependencies(container: PlacementSession) -> bool:
	if _indicator_service == null:
		return false

	_indicator_service.resolve_placement_dependencies(container)
	var issues := _indicator_service.get_runtime_issues()
	if not issues.is_empty():
		PlacementLogger.warn("Dependency validation issues in IndicatorService2D: %s" % str(issues))
	return true

## Returns the shared testing indicator, creating it if needed.
func get_or_create_testing_indicator(parent_node: Node) -> RuleCheckIndicator2D:
	if _indicator_service != null:
		return _indicator_service.get_or_create_testing_indicator(parent_node)
	return null

## Returns the collision mapper from the indicator service.
func get_collision_mapper() -> CollisionMapper2D:
	if _indicator_service != null:
		return _indicator_service.get_collision_mapper()
	return null


## Forces every managed indicator to refresh its shapecast immediately, without
## waiting for physics frames. For validity evaluation too, use
## [method force_indicators_validity_evaluation].
func force_shapecast_update() -> void:
	if _indicator_service != null:
		_indicator_service.force_update()

## Refreshes every managed indicator's collision state synchronously so
## validation does not read stale ShapeCast results.
##
## Rapid mouse motion can outpace a physics frame: the cursor cell changes and
## confirm fires before indicators tick. Drives validity evaluation per
## indicator and returns the number updated. In threaded-physics mode a
## refresh outside _physics_process is a documented no-op (see
## TargetingShapeCast2D). Called by [method ObjectPlacementService.try_build]
## and [method ManipulationService2D.try_placement].
func ensure_fresh_collision_state() -> int:
	if _indicator_service == null:
		return 0

	var indicators := _indicator_service.get_indicators()
	var updated_count := 0
	for indicator in indicators:
		if is_instance_valid(indicator):
			indicator.force_validity_evaluation()
			updated_count += 1
	return updated_count

func force_indicators_validity_evaluation() -> int:
	if _indicator_service == null:
		return 0

	var indicators := _indicator_service.get_indicators()
	var updated_count := 0

	# First pass configures each indicator's collision_mask for _physics_process;
	# results are cold.
	for indicator in indicators:
		if is_instance_valid(indicator):
			indicator.force_validity_evaluation()

	# Yield for _physics_process to warm the cache with the correct mask
	# (2 ticks threaded, 1 single-threaded). max_iterations may become
	# tunable if a fixture reveals a third settling tick.
	var max_iterations := 2 if ProjectSettings.get_setting(
		"physics/2d/run_on_separate_thread", false) else 1
	for _i in range(max_iterations):
		await Engine.get_main_loop().physics_frame

	# Second pass reads the warm cache.
	for indicator in indicators:
		if is_instance_valid(indicator):
			indicator.force_validity_evaluation()
			updated_count += 1

	return updated_count

## Frees indicators when manipulation is canceled unexpectedly (source object
## deleted, user cancel).
func _on_manipulation_action_performed(p_data: ManipulationData) -> void:
	if p_data == null or p_data.status != PlacementEnums.Status.CANCELED:
		return
	if _indicator_service != null:
		_indicator_service.reset(self)
		_last_setup_test_object = null
		PlacementLogger.verbose("IndicatorManager: Cleared indicators due to manipulation cancellation")
	else:
		PlacementLogger.error("IndicatorManager: Cannot reset indicators - no indicator service initialized")
