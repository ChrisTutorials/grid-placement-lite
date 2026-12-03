## Scene-free manipulation service.
## Makes move/rotate/flip/demolish logic directly
## unit-testable without a scene tree.

## Handles the full manipulation lifecycle: move copy creation, rule
## validation, completion/placement, cancellation, rotation/flip/scale
## transforms, physics-layer management, and demolish.

## Signal emission and indicator signals (move_indicators_ready) stay on
## the hosting Node — the service emits them through injected callbacks.

## Usage:
## var service := ManipulationService2D.new()
## service.configure(states, manipulation_settings, actions,
## indicator_context, logger)
## var data := service.try_move(some_node)
class_name ManipulationService2D
# 6.0.0-211: satisfies register_manipulation(ManipulationServiceContract).
# Shared dependency storage and lifecycle live in the contract base.
extends ManipulationServiceContract

signal move_indicators_ready(indicators: Array[RuleCheckIndicator2D])

#region 2D-only state

## Objects with physics layers disabled during move operations.
var _physics_disabled_objects: Array[CollisionObject2D] = []

#endregion


func supported_dimensions() -> int:
	return Dimensions.DIMENSIONS_2D


#region Public API

## Sets up the move rules and validates the carried target. A failed rule
## setup reports its issues without settling the move; a failed validation
## marks it FAILED.
func _validate_move(p_move: ManipulationData) -> ValidationResults:
	# Rule validation (setup + validate_placement on every path) is the
	# commit authority: without a manager the move fails closed here.
	var manager := _move_indicator_manager()
	if manager == null:
		return _reject_invalid_move_data_shared(p_move, "Move validation requires an IndicatorManager; move was not applied.")
	var move_rules: Array[PlacementRule] = []
	move_rules.assign(p_move.source.get_move_rules())
	var ignore_base: bool = false
	if p_move.source.settings:
		ignore_base = p_move.source.settings.ignore_base_rules
	var invalid_message := _manipulation_settings.failed_placement_invalid % PlacementObjectUtils.get_display_name(p_move.source.root)
	if not (move_rules.is_empty() and ignore_base):
		var setup_report: PlacementReport = manager.try_setup(move_rules, _states.targeting, ignore_base)
		if not setup_report.is_successful():
			PlacementLogger.debug("try_placement setup failed: %s" % str(setup_report.get_issues()))
			p_move.message = invalid_message
			if setup_report.indicators_report == null:
				return ValidationResults.new(false, "Placement setup failed", {})
			var issues := setup_report.indicators_report.issues
			var setup_results := ValidationResults.new(
				setup_report.indicators_report.is_successful(),
				"Placement setup failed with %d issues" % issues.size(),
				{})
			for issue in issues:
				setup_results.add_error(issue)
			return setup_results
	# Threaded physics lets indicators' _physics_process lag behind
	# input-driven placement attempts; force a refresh so rules see the
	# current state.
	manager.ensure_fresh_collision_state()
	var results := manager.validate_placement()
	p_move.results = results
	if not results.is_successful():
		# A refused seat is not the end of the carry. Terminalising here made
		# the next click treat the in-flight move as disposed and free its
		# ghost, so an invalid drop deleted the preview instead of letting the
		# player retarget. The caller reports the refusal; the carry stays
		# STARTED until it commits or is canceled.
		p_move.message = invalid_message
	return results


## Moves the source root onto the carried target's position, keeping the
## carried facing, and reports a position the physics body refused.
func _commit_move_transform(p_move: ManipulationData) -> void:
	var target_root := p_move.target.root
	var old_transform: Transform2D = p_move.source.root.global_transform
	var manipulation_parent: Node2D = _states.manipulation.parent
	var final_position: Vector2 = target_root.global_position
	p_move.source.complete_manipulation(
		final_position,
		manipulation_parent.rotation,
		manipulation_parent.scale,
		old_transform,
		p_move
	)
	# Directional-facing carry-over: the move-copy renders the parent's
	# logical cardinal while carried, but the commit above only repositions
	# the source transform — a rotation applied mid-carry would die with
	# the freed copy. Mirror the build commit's transfer so the placed
	# object keeps the carried facing. Must run before _finish() frees the
	# copy (and before any parent reset clears the logical cardinal).
	PlacementInstantiatorService.transfer_preview_facing(p_move.source.root, target_root)

	var root_node: Node = p_move.source.root
	if root_node is RigidBody2D:
		var body := root_node as RigidBody2D
		body.freeze = true
		body.global_position = final_position
		body.linear_velocity = Vector2.ZERO
		body.angular_velocity = 0.0
		body.freeze = false
		body.sleeping = false
	elif root_node is Node2D:
		(root_node as Node2D).global_position = final_position

	_check_applied_position(p_move, final_position,
		(root_node as Node2D).global_position if root_node is Node2D else final_position)


func _after_move_committed() -> void:
	_enable_selected_physics()


## Resolves the 2D cell anchor mode for a placed object root: an explicit
## entry mode on its SceneEntryInstance wins; INHERIT (the entry default)
## falls back to the building settings' game-wide
## [member PlacementSettings.default_cell_anchor_mode], then CELL_CENTER
## when no entry identity or settings exist (external objects).
func _resolve_anchor_mode(p_root: Node) -> ScenePlacementEntry.CellAnchorMode:
	var pi := PlacementSearchUtils.find_first(p_root, SceneEntryInstance) as SceneEntryInstance
	if pi == null or pi.scene_entry == null:
		return ScenePlacementEntry.CellAnchorMode.CELL_CENTER
	return PlacementSettings.resolve_cell_anchor(pi.scene_entry, _building_settings)


#endregion


#region Private Helpers

func _manipulation_parent() -> Node:
	return _states.manipulation.parent if _has_manipulation_states() else null


## Applies a gated rotate or flip through the [ManipulationParent]; the
## preview and its children inherit the transform.
func _apply_transform(p_action: PlacementEnums.Action, p_target: Node, p_degrees: float = 0.0) -> bool:
	if not is_instance_valid(_states.manipulation.parent):
		return _deny_transform(p_action, "Manipulation parent is no longer available.")
	if not p_target is Node2D:
		PlacementLogger.error(_manipulation_settings.unsupported_node_type % p_target.get_class())
		return false
	var manipulation_parent: ManipulationParent = _states.manipulation.parent
	match p_action:
		PlacementEnums.Action.ROTATE:
			manipulation_parent.apply_rotation(p_degrees)
		PlacementEnums.Action.FLIP_H:
			manipulation_parent.apply_horizontal_flip()
		PlacementEnums.Action.FLIP_V:
			manipulation_parent.apply_vertical_flip()
	var message := ""
	match p_action:
		PlacementEnums.Action.ROTATE:
			message = _manipulation_settings.rotate_success
		PlacementEnums.Action.FLIP_H:
			message = _manipulation_settings.flip_horizontal_success
		PlacementEnums.Action.FLIP_V:
			message = _manipulation_settings.flip_vertical_success
	_emit_transform_finished(p_action, message % _transform_display_name(p_target))
	return true


## Resets the 2D manipulation parent after a canceled move.
func _reset_manipulation_parent() -> void:
	if is_instance_valid(_states.manipulation.parent):
		_states.manipulation.parent.rotation = 0.0
		_states.manipulation.parent.scale = Vector2.ONE

## Re-enables the selected object's physics layers after a cancel.
func _restore_after_cancel() -> void:
	_enable_selected_physics()

## Dimensional indicator-teardown path for the shared lifecycle seam.
## Null-safe like the 3D seam: cancel/dispose paths must complete (clearing
## data, exclusions, and physics) even when no manager was ever wired.
func _tear_down_indicators() -> void:
	if _indicator_context != null and _indicator_context.has_manager():
		_indicator_context.get_manager().tear_down()


## Returns the indicator manager for move validation, or null (with a loud
## error) when the chain is unwired. Rule validation is the 2D commit
## authority, so callers fail the move closed on null — never crash.
func _move_indicator_manager() -> IndicatorManager:
	if _indicator_context == null or not _indicator_context.has_manager():
		PlacementLogger.error("ManipulationService2D: move validation requires an IndicatorManager in the IndicatorContext.")
		return null
	return _indicator_context.get_manager()


func _start_move(p_data: ManipulationData) -> bool:
	_ensure_manipulation_settings()

	# The ghost placement reads the session's 2D positioner. A session
	# without one fails closed here — before the manipulation copy exists —
	# instead of script-erroring on a null positioner mid-start.
	if _states.targeting == null or _states.targeting.positioner == null:
		PlacementLogger.error("ManipulationService2D: cannot start move; no 2D positioner is bound to the session's targeting state.")
		return false
	# try_placement always rejects data without a manipulator (is_valid),
	# so starting the carry would only strand a ghost that can never
	# commit. Refuse the grab instead.
	if p_data.manipulator == null:
		PlacementLogger.error("ManipulationService2D: cannot start move; the session has no manipulator (acting owner).")
		return false
	# 2D rule validation runs through the indicator manager (try_placement
	# rejects without one), so check before the manipulation copy exists:
	# refusing after parenting the ghost would strand it on every
	# manager-less grab.
	var start_manager := _move_indicator_manager()
	if start_manager == null:
		return false
	# The ghost parents under the session rig: refuse before the copy
	# exists when no live parent is bound (see the 3D twin).
	if _states.manipulation == null or not is_instance_valid(_states.manipulation.parent):
		PlacementLogger.error("ManipulationService2D: cannot start move; the session has no live 2D manipulation parent.")
		return false

	p_data.target = p_data.source.create_copy(_manipulation_settings.move_suffix)
	if p_data.target == null or p_data.target.root == null:
		PlacementLogger.error("ManipulationService2D: move copy failed; source root is not configured for manipulation.")
		return false
	var root: Node = p_data.target.root
	root.set_meta(PlacementEnums.PlacementMeta.PREVIEW, true)

	if root.get_parent() == null:
		_states.manipulation.parent.add_child(root)
	else:
		root.reparent(_states.manipulation.parent)

	set_targeted(root)
	_states.targeting.set_manual_target(root)

	var kept_script_types: Array[String] = ["Manipulatable"]
	PlacementManipulationCopyUtils.prepare_manipulation_copy(root, kept_script_types)

	var source_rotation: float = p_data.source.root.rotation
	var source_scale: Vector2 = p_data.source.root.scale
	p_data.target.root.rotation = 0.0
	p_data.target.root.scale = Vector2.ONE
	var move_tile_size := Vector2i.ZERO
	if _states.targeting.target_map != null and _states.targeting.target_map.tile_set != null:
		move_tile_size = _states.targeting.target_map.tile_set.tile_size
	p_data.target.root.global_position = _states.targeting.positioner.global_position + ScenePlacementEntry.cell_anchor_offset(_resolve_anchor_mode(p_data.source.root), move_tile_size)

	_states.manipulation.data = p_data
	_states.targeting.target = root
	_states.targeting.collision_exclusions = [p_data.source.root]

	var move_rules: Array[PlacementRule] = []
	move_rules.assign(p_data.source.get_move_rules())
	var ignore_base_rules := p_data.source.settings != null and p_data.source.settings.ignore_base_rules == true

	var report := start_manager.try_setup(move_rules, _states.targeting, ignore_base_rules)

	if not report.is_successful():
		for issue in report.get_issues():
			PlacementLogger.warn(issue)
		# The ghost is already parented: release it, or every refused
		# grab strands a copy under the manipulation parent.
		p_data.cleanup_manipulation_objects()
		return false

	_states.manipulation.parent.rotation = source_rotation
	_states.manipulation.parent.scale = source_scale

	p_data.message = _manipulation_settings.move_started % PlacementObjectUtils.get_display_name(p_data.source.root)
	_states.manipulation.data.status = PlacementEnums.Status.STARTED
	_disable_selected_physics(p_data.source.root)

	var indicators: Array[RuleCheckIndicator2D] = start_manager.get_indicators()
	PlacementLogger.debug(
		"[ManipulationService2D._start_move] Indicators setup complete: %d indicators created for %s" %
		[indicators.size(), PlacementObjectUtils.get_display_name(p_data.source.root)]
	)
	move_indicators_ready.emit(indicators)

	return true


func _disable_selected_physics(p_container: Node2D) -> void:
	_ensure_manipulation_settings()
	if _manipulation_settings.disable_layer_in_manipulation != true:
		return

	var physics_objects := PlacementSearchUtils.get_collision_object_2ds(p_container)
	for obj in physics_objects:
		if not is_instance_valid(obj):
			continue
		if obj.get_collision_layer_value(_manipulation_settings.disabled_physics_layer) == true:
			obj.set_collision_layer_value(_manipulation_settings.disabled_physics_layer, false)
			_physics_disabled_objects.append(obj)


func _enable_selected_physics() -> void:
	_ensure_manipulation_settings()
	for obj in _physics_disabled_objects:
		if not is_instance_valid(obj):
			continue
		obj.set_collision_layer_value(_manipulation_settings.disabled_physics_layer, true)
	_physics_disabled_objects = []


#endregion
