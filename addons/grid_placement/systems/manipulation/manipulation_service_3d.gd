class_name ManipulationService3D
# 6.0.0-211: satisfies register_manipulation(ManipulationServiceContract).
# Shared dependency storage and lifecycle live in the contract base.
extends ManipulationServiceContract

## Explicit validation authority for 3D move rules. Wired by the host;
## try_placement fails closed without it instead of auto-validating.
var _move_validator_3d: MoveValidation3D

func supported_dimensions() -> int:
	return Dimensions.DIMENSIONS_3D


## Installs the explicit 3D move-rule validation authority. The host
## wires this during configure; try_placement fails closed when it is absent
## instead of taking the removed pre-Wave-C auto-valid path.
func set_move_validator_3d(p_validator: MoveValidation3D) -> void:
	_move_validator_3d = p_validator


## Returns the installed validation authority, or null when the host has not
## wired one (try_placement fails closed in that state).
func get_move_validator_3d() -> MoveValidation3D:
	return _move_validator_3d

func _validate_move(p_move: ManipulationData) -> ValidationResults:
	var move_rules: Array[PlacementRule] = []
	move_rules.assign(p_move.source.get_move_rules())
	var ignore_base: bool = false
	if p_move.source.settings:
		ignore_base = p_move.source.settings.ignore_base_rules

	# Explicit validation authority: the pre-Wave-C auto-valid branch
	# ("No indicator manager") is gone. Without a wired authority the move
	# fails closed — mirroring the 3D demolish projection gate — so a move
	# can never succeed without running rule validation.
	if _move_validator_3d == null:
		return _reject_invalid_move_data_shared(
			p_move,
			"3D move validation authority is not configured; move was not applied.")

	var validation_results: ValidationResults = _move_validator_3d.validate_move_rules(
		move_rules, ignore_base, _states.targeting)
	p_move.results = validation_results
	if not validation_results.is_successful():
		# A refused seat is not the end of the carry (see the 2D twin): the
		# caller reports the refusal and the ghost survives for a retarget.
		p_move.message = _manipulation_settings.failed_placement_invalid % PlacementObjectUtils.get_display_name(p_move.source.root)
	return validation_results


func _commit_move_transform(p_move: ManipulationData) -> void:
	var old_transform: Transform3D = (p_move.source.root as Node3D).global_transform
	var manipulation_parent: ManipulationParent3D = _states.manipulation.parent_3d
	var target_root: Node3D = p_move.target.root as Node3D
	var final_position: Vector3 = target_root.global_position
	var root_node: Node3D = p_move.source.root as Node3D
	# The required move contract is declared on [Manipulatable] itself and
	# [member ManipulationData.source] is statically typed as it, so the call
	# is direct and statically checkable by any analyzer that resolves the
	# contract — no string key that a rename can silently break.
	p_move.source.complete_manipulation_3d(
		final_position,
		manipulation_parent.basis,
		manipulation_parent.scale,
		old_transform,
		p_move
	)
	if root_node != null:
		root_node.global_position = final_position
	_check_applied_position(p_move, final_position,
		root_node.global_position if root_node != null else final_position)

func _manipulation_parent() -> Node:
	return _states.manipulation.parent_3d if _has_manipulation_states() else null


## Applies a gated rotation as 90° yaw steps (degrees convert through
## [method PlacementGridRotationUtils3D.degrees_to_increment]). Flips are not
## supported in 3D: mirroring inverts mesh winding, so 3D builders rotate
## instead, and a flip ends in an honest denial after the shared gates.
func _apply_transform(p_action: PlacementEnums.Action, p_target: Node, p_degrees: float = 0.0) -> bool:
	if p_action != PlacementEnums.Action.ROTATE:
		if not p_target is Node3D:
			PlacementLogger.error(_manipulation_settings.unsupported_node_type % p_target.get_class())
			return false
		return _deny_transform(p_action, "%s flip is not supported in 3D." % (
			"Horizontal" if p_action == PlacementEnums.Action.FLIP_H else "Vertical"))
	if not is_instance_valid(_states.manipulation.parent_3d):
		return _deny_transform(p_action, "Manipulation parent is no longer available.")
	if not p_target is Node3D:
		PlacementLogger.error(_manipulation_settings.unsupported_node_type % p_target.get_class())
		return false
	var manipulation_parent: ManipulationParent3D = _states.manipulation.parent_3d
	manipulation_parent.apply_rotation_clockwise(
		PlacementGridRotationUtils3D.degrees_to_increment(p_degrees))
	_emit_transform_finished(PlacementEnums.Action.ROTATE,
		_manipulation_settings.rotate_success % _transform_display_name(p_target))
	return true

## Resets the 3D manipulation parent after a canceled move.
func _reset_manipulation_parent() -> void:
	if is_instance_valid(_states.manipulation.parent_3d):
		_states.manipulation.parent_3d.basis = Basis.IDENTITY
		_states.manipulation.parent_3d.scale = Vector3.ONE

## Dimensional indicator-teardown path for the shared lifecycle seam.
## 3D has no indicator manager: move verdicts come from [_move_validator_3d].
func _tear_down_indicators() -> void:
	pass

func _start_move(p_data: ManipulationData) -> bool:
	_ensure_manipulation_settings()

	# The carry anchor reads the session's 3D positioner. A session without
	# one (headless, or a second session that never bound a positioner)
	# fails closed here — before the manipulation copy exists — instead of
	# script-erroring on a null positioner mid-start.
	if _states.targeting == null or _states.targeting.positioner_3d == null:
		PlacementLogger.error("ManipulationService3D: cannot start move; no 3D positioner is bound to the session's targeting state.")
		return false
	# try_placement always rejects data without a manipulator (is_valid),
	# so starting the carry would only strand a ghost that can never
	# commit. Refuse the grab instead.
	if p_data.manipulator == null:
		PlacementLogger.error("ManipulationService3D: cannot start move; the session has no manipulator (acting owner).")
		return false
	# The ghost parents under the session rig, which rides the positioner:
	# a teardown may free it (or a rebuild may not have rebound it yet).
	# Refuse before the copy exists instead of erroring mid-start.
	if _states.manipulation == null or not is_instance_valid(_states.manipulation.parent_3d):
		PlacementLogger.error("ManipulationService3D: cannot start move; the session has no live 3D manipulation parent.")
		return false

	p_data.target = p_data.source.create_copy(_manipulation_settings.move_suffix)
	if p_data.target == null:
		PlacementLogger.error("ManipulationService3D: move copy failed; source root is not configured for manipulation.")
		return false
	var root: Node3D = p_data.target.root as Node3D
	if root == null:
		return false
	root.set_meta(PlacementEnums.PlacementMeta.PREVIEW, true)

	if root.get_parent() == null:
		_states.manipulation.parent_3d.add_child(root)
	else:
		root.reparent(_states.manipulation.parent_3d)

	set_targeted(root)
	_states.targeting.set_manual_target_3d(root)

	var kept_script_types: Array[String] = ["Manipulatable"]
	PlacementManipulationCopyUtils.prepare_manipulation_copy(root, kept_script_types)

	var source_basis: Basis = (p_data.source.root as Node3D).global_transform.basis
	var source_position: Vector3 = (p_data.source.root as Node3D).global_position

	_states.manipulation.data = p_data
	_states.targeting.target_3d = root
	_states.targeting.collision_exclusions = [p_data.source.root]

	p_data.message = _manipulation_settings.move_started % PlacementObjectUtils.get_display_name(p_data.source.root)
	_states.manipulation.data.status = PlacementEnums.Status.STARTED

	# The grab pose lands AFTER the STARTED emission: the emission can
	# reset the rig (unconfigured rigs self-reset; the reset-on-manipulation
	# setting opts in), and a reset between the basis and ghost sets would
	# strand a socket-mounted ghost with a flipped mount offset. Post
	# emission the basis and ghost land together with nothing left to
	# disturb them until the drop. The source transform is kept whole
	# (mount offset included): the ghost rides positioner deltas 1:1 from
	# the grabbed pose, so a wall carries along its edge line like
	# placement previews it instead of jumping half a cell to the cursor
	# column on grab.
	_states.manipulation.parent_3d.basis = source_basis
	_states.manipulation.parent_3d.scale = Vector3.ONE
	(p_data.target.root as Node3D).global_transform = Transform3D(source_basis, source_position)

	return true
