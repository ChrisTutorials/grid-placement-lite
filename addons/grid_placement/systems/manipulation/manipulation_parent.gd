## Transform container for preview objects during manipulation.
##
## Applies rotation and scale; children inherit the transform through the scene
## tree. This is the canonical transform parent used by GridPositioner2D and the
## GridPlacementHost pattern.
##
## 2D rule indicators stay axis-aligned: IndicatorManager keeps per-cell
## overlays free of this parent's transform so overlay art stays readable while
## the preview object itself inherits it (or frame-swaps).
##
## Isometric placement guides and docs/systems/parent_node_architecture.md
## cover parenting decisions.
class_name ManipulationParent
extends PlacementNode2D

## Emitted after a rotation transform is applied, for every rotation path
## (grid clockwise/counter-clockwise and [method apply_rotation]), from both
## input-driven and programmatic ([ManipulationService2D]) callers.
##
## Consumers may swap a directional sprite instead of spinning the texture;
## that choice is entirely theirs (see the manipulation guide).
##
## [param new_rotation_degrees] Resulting [member Node2D.global_rotation_degrees].
## [param cardinal] Best-effort nearest cardinal facing; most meaningful for
## 90-degree grid increments.
signal rotated(new_rotation_degrees: float, cardinal: PlacementGridRotationUtils.CardinalDirection)

## Emitted after a flip transform is applied. One signal for both axes; branch
## on [param axis] ([enum PlacementEnums.FlipAxis]). Mirrors the
## signal-consolidation direction of [signal ManipulationState.action_performed].
signal flipped(axis: PlacementEnums.FlipAxis)

## When set, input handling delegates to the host so there is one
## _unhandled_input entry point.
var _host: GridPlacementHost

## Wires the host into this node; called by [method GridPlacementHost.bind_scene_consumers].
func set_host(p_host: GridPlacementHost) -> void:
	_host = p_host

## Binds the host at scene-bind time so transform input defers to the
## host's single _unhandled_input entry point. Without this, every R/T/F/G
## press rotates twice — the host branch plus this node's own
## _unhandled_input — and for logical-only (sprite-facing) objects the two
## opposite steps net to zero, so the carried ghost visibly never turns.
## Standalone (host-less) parents keep self-handling.
func resolve_placement_runtime(p_host: GridPlacementHost, _p_session: PlacementSession) -> void:
	set_host(p_host)

#region Dependencies
## State this node registers itself as the parent of at runtime.
var _manipulation_state : ManipulationState:
	set(value):
		if _manipulation_state:
			# Only clear a binding this node still owns, so unbinding
			# never breaks a rig that has since been rebound elsewhere.
			if _manipulation_state.parent == self:
				_manipulation_state.parent = null
			if _manipulation_state.action_performed.is_connected(_on_manipulation_action_performed):
				_manipulation_state.action_performed.disconnect(_on_manipulation_action_performed)

		_manipulation_state = value

		if _manipulation_state:
			_manipulation_state.parent = self
			_manipulation_state.action_performed.connect(_on_manipulation_action_performed)

## Used to check reset_transform_on_manipulation.
var _manipulation_settings: ManipulationSettings

## Rotation independent of the node transform for
## [member ManipulatableSettings.disable_rotation_transform] sprite-swap
## workflows; keeps [signal rotated] payloads meaningful at identity.
var _logical_rotation_degrees: float = 0.0

## Session providing dependencies.
var _container: PlacementSession
#endregion

## Resets the transform to identity (called at start, end, and cancel to avoid
## accumulation).
func reset() -> void:
	transform = Transform2D.IDENTITY
	_logical_rotation_degrees = 0.0

#region Telemetry (read-only)
## Logical facing in degrees even when
## [member ManipulatableSettings.disable_rotation_transform] suppresses the
## transform. Equivalent to the [signal rotated] payload value.
func get_logical_rotation_degrees() -> float:
	return _logical_rotation_degrees

## Restores the logical facing to [param p_degrees] without rotating the node
## or emitting [signal rotated].
##
## The restore half of a temporary rotation: a caller that rotated the rig for
## one headless commit (see [method ObjectPlacementService.try_build]) must
## put the facing back exactly as it found it, and must not announce that
## bookkeeping as a player-facing rotation.
func restore_logical_rotation_degrees(p_degrees: float) -> void:
	_logical_rotation_degrees = wrapf(p_degrees, 0.0, 360.0)

## Nearest cardinal facing from the logical rotation, same mapping as the
## [signal rotated] payload.
func get_cardinal() -> PlacementGridRotationUtils.CardinalDirection:
	return PlacementGridRotationUtils.degrees_to_cardinal(_logical_rotation_degrees)

## True when [code]scale.x[/code] is negative.
func is_flipped_horizontally() -> bool:
	return scale.x < 0.0

## True when [code]scale.y[/code] is negative.
func is_flipped_vertically() -> bool:
	return scale.y < 0.0
#endregion

## Applies [param degrees] of rotation; children inherit it through the tree.
## Non-finite degrees are rejected loudly: NaN would otherwise poison the
## rotation permanently and spread to committed nodes.
func apply_rotation(degrees: float) -> void:
	_rotate(degrees, func() -> float:
		global_rotation_degrees += degrees
		return global_rotation_degrees)

## Applies a clockwise grid rotation around [param target_map] by
## [param increment_degrees] (default 90 for four directions). Returns the new
## angle (0-360).
func apply_grid_rotation_clockwise(target_map: TileMapLayer, increment_degrees: float = 90.0) -> float:
	return _rotate(increment_degrees, func() -> float:
		return PlacementGridRotationUtils.rotate_node_clockwise(self, target_map, increment_degrees))

## Applies a counter-clockwise grid rotation around [param target_map] by
## [param increment_degrees] (45 for 8-direction, 30 for 12-direction, and so
## on). Returns the new angle (0-360).
func apply_grid_rotation_counter_clockwise(target_map: TileMapLayer, increment_degrees: float = 90.0) -> float:
	return _rotate(-increment_degrees, func() -> float:
		return PlacementGridRotationUtils.rotate_node_counter_clockwise(self, target_map, increment_degrees))

## Shared rotation path. Rejects a non-finite step loudly; when the target
## suppresses its rotation transform only the logical facing advances by
## [param p_delta_degrees], otherwise [param p_turn] rotates this node and
## returns its resulting angle. Emits [signal rotated] and returns the facing.
func _rotate(p_delta_degrees: float, p_turn: Callable) -> float:
	if not is_finite(p_delta_degrees):
		PlacementLogger.error("ManipulationParent: non-finite rotation %s rejected; keeping %.2f." % [str(p_delta_degrees), _logical_rotation_degrees])
		return _logical_rotation_degrees
	if _should_disable_rotation_transform():
		_logical_rotation_degrees = wrapf(_logical_rotation_degrees + p_delta_degrees, 0.0, 360.0)
	else:
		_logical_rotation_degrees = float(p_turn.call())
	_emit_rotated(_logical_rotation_degrees)
	return _logical_rotation_degrees

## Flips horizontally; children inherit the scale change.
func apply_horizontal_flip() -> void:
	scale.x *= -1
	flipped.emit(PlacementEnums.FlipAxis.HORIZONTAL)

## Flips vertically; children inherit the scale change.
func apply_vertical_flip() -> void:
	scale.y *= -1
	flipped.emit(PlacementEnums.FlipAxis.VERTICAL)

## True when the active target suppresses its rotation transform. Public so the
## indicator layer can tell whether the node transform still carries facing.
func is_rotation_transform_disabled() -> bool:
	return _should_disable_rotation_transform()

## True when the active target enables
## [member ManipulatableSettings.disable_rotation_transform].
##
## In MOVE mode the manipulation data's target is authoritative. In PLACE mode
## no data exists yet, so the flag comes from the preview object parented here;
## that lets a ghost swap its authored N/E/S/W frame instead of spinning.
func _should_disable_rotation_transform() -> bool:
	if _manipulation_state and _manipulation_state.data and _manipulation_state.data.target:
		var settings: ManipulatableSettings = _manipulation_state.data.target.settings
		if settings:
			return settings.disable_rotation_transform
	var preview_settings := _preview_swap_settings()
	if preview_settings != null:
		return preview_settings.disable_rotation_transform
	return false

## [ManipulatableSettings] of the preview under this node, or null when an
## active manipulation owns the parent.
func _preview_swap_settings() -> ManipulatableSettings:
	if _manipulation_state != null and _manipulation_state.data != null:
		return null
	for child in get_children():
		if child is Node and child.has_meta(PlacementEnums.PlacementMeta.PREVIEW):
			var manipulatable: Manipulatable = PlacementSearchUtils.find_first(child, Manipulatable)
			if manipulatable != null:
				return manipulatable.settings
	return null

## Emits [signal rotated] with the angle and nearest cardinal facing.
func _emit_rotated(new_rotation_degrees: float) -> void:
	var cardinal: PlacementGridRotationUtils.CardinalDirection = PlacementGridRotationUtils.degrees_to_cardinal(new_rotation_degrees)
	rotated.emit(new_rotation_degrees, cardinal)

## Processes rotation and flip input, applying transforms at their definition
## site so transform logic stays centralized here.
func handle_transform_input(
	event: InputEvent,
	manipulation_settings: ManipulationSettings,
	actions: PlacementActions,
	manipulatable_settings: ManipulatableSettings,
	states: PlacementStates
) -> void:
	if manipulation_settings.enable_rotate:
		for left: bool in [true, false]:
			if not _is_pressed(event, actions.rotate_left if left else actions.rotate_right):
				continue
			if manipulatable_settings and not manipulatable_settings.rotatable:
				_emit_denied(states, PlacementEnums.Action.ROTATE, manipulation_settings.target_not_rotatable)
				continue
			var step: float = manipulation_settings.rotate_increment_degrees
			var target_map := _get_target_map_from_states(states)
			if target_map and left:
				apply_grid_rotation_counter_clockwise(target_map, step)
			elif target_map:
				apply_grid_rotation_clockwise(target_map, step)
			else:
				# 2D uses clockwise-negative degrees: left (CCW) is positive.
				apply_rotation(step if left else -step)
			_emit_transform_finished(states, PlacementEnums.Action.ROTATE,
				manipulation_settings.rotate_success % PlacementObjectUtils.get_display_name(states.manipulation.data.source.root))

	if manipulation_settings.enable_flip_horizontal and _is_pressed(event, actions.flip_horizontal):
		if manipulatable_settings and manipulatable_settings.flip_horizontal:
			apply_horizontal_flip()
			_emit_transform_finished(states, PlacementEnums.Action.FLIP_H,
				manipulation_settings.flip_horizontal_success % PlacementObjectUtils.get_display_name(states.manipulation.data.source.root))
		else:
			_emit_denied(states, PlacementEnums.Action.FLIP_H, manipulation_settings.target_not_flippable_horizontally)

	if manipulation_settings.enable_flip_vertical and _is_pressed(event, actions.flip_vertical):
		if manipulatable_settings and manipulatable_settings.flip_vertical:
			apply_vertical_flip()
			_emit_transform_finished(states, PlacementEnums.Action.FLIP_V,
				manipulation_settings.flip_vertical_success % PlacementObjectUtils.get_display_name(states.manipulation.data.source.root))
		else:
			_emit_denied(states, PlacementEnums.Action.FLIP_V, manipulation_settings.target_not_flippable_vertically)

static func _is_pressed(event: InputEvent, action: StringName) -> bool:
	return InputMap.has_action(action) and event.is_action_pressed(action)

## Emits a FAILED [ManipulationData] for a denied input transform, naming the
## carried source in [param p_template].
func _emit_denied(states: PlacementStates, p_action: PlacementEnums.Action, p_template: String) -> void:
	var source := states.manipulation.data.source
	var failed := ManipulationData.new(states.manipulation.get_manipulator(), source, null, p_action)
	failed.message = p_template % PlacementObjectUtils.get_display_name(source.root)
	failed.status = PlacementEnums.Status.FAILED
	states.manipulation.action_performed.emit(failed)

## Standalone success lifecycle: records a FINISHED transform event with the
## same action/status/message semantics as the service path
## ([method ManipulationServiceContract._emit_transform_finished]) so
## host-owned and standalone input are indistinguishable to telemetry.
## Standalone data (never installed in the state slot): the in-flight MOVE
## data is untouched, and lifecycle consumers ignore non-lifecycle actions.
func _emit_transform_finished(p_states: PlacementStates, p_action: PlacementEnums.Action, p_message: String) -> void:
	var finished := ManipulationData.new(
		p_states.manipulation.get_manipulator(),
		p_states.manipulation.data.source,
		null,
		p_action
	)
	finished.message = p_message
	finished.status = PlacementEnums.Status.FINISHED
	p_states.manipulation.action_performed.emit(finished)

## Processes transform input when no host owns input; with a host wired, this
## node stops to avoid double dispatch.
func _unhandled_input(event: InputEvent) -> void:
	if _host != null:
		return
	if not _manipulation_state or not _manipulation_state.data:
		return

	var manipulation_data := _manipulation_state.data
	if not manipulation_data.target:
		return

	var manipulation_settings := _get_manipulation_settings()
	var actions := _get_actions()

	if not manipulation_settings or not actions:
		return

	var manipulatable_settings := manipulation_data.target.settings if manipulation_data.target else null

	var states := _container.get_states() if _container else null
	if not states:
		return

	handle_transform_input(
		event,
		manipulation_settings,
		actions,
		manipulatable_settings,
		states
	)

## Returns manipulation settings, defaulting when unavailable.
func _get_manipulation_settings() -> ManipulationSettings:
	if not _container:
		return ManipulationSettings.new()

	var settings := _container.get_settings()
	if not settings or not settings.manipulation:
		return ManipulationSettings.new()

	return settings.manipulation

## Returns actions from the session, or null.
func _get_actions() -> PlacementActions:
	if not _container:
		return null
	return _container.get_actions()

## Target map for grid-aware rotation, or null.
func _get_target_map_from_states(states: PlacementStates) -> TileMapLayer:
	if not states or not states.targeting:
		return null
	return states.targeting.target_map

func resolve_placement_dependencies(p_container : PlacementSession) -> void:
	if p_container == null or p_container.get_states() == null \
		or p_container.get_states().manipulation == null:
		return
	# No-steal bind (mirrors ManipulationParent3D): a late-arriving
	# parent must not hijack a session whose slot already holds a live
	# parent. Takeover is allowed only for an empty, freed, or
	# already-self slot; an explicit rig swap clears the slot first.
	var states := p_container.get_states()
	# Untyped fetch (mirrors ManipulationParent3D): the slot may hold a
	# freed rig, and a typed fetch can script-error.
	var current_raw := states.manipulation.parent
	if current_raw != null and current_raw != self and is_instance_valid(current_raw):
		PlacementLogger.warn(
			"ManipulationParent: refusing to steal the manipulation parent binding; the session already has a live parent.")
		return
	_container = p_container
	_manipulation_state = states.manipulation
	_manipulation_settings = p_container.get_manipulation_settings()

	var validation_issues := get_runtime_issues()
	if not validation_issues.is_empty():
		for issue in validation_issues:
			PlacementLogger.warn("ManipulationParent validation: " + issue)

## Returns validation issues (empty when valid).
func get_runtime_issues() -> Array[String]:
	var issues: Array[String] = []

	if _manipulation_state == null:
		issues.append("ManipulationState is not set. This node will not function as a transform parent.")
	elif _manipulation_state.parent != self:
		issues.append("ManipulationParent is not registered as the parent in its ManipulationState. Expected: self.")

	return issues

## Resets at finish and cancel. At start it resets only when configured, so
## the service can transfer the source rotation/scale onto this node first.
func _on_manipulation_action_performed(p_data : ManipulationData) -> void:
	if p_data == null:
		return
	if not p_data.is_lifecycle_action():
		return
	match p_data.status:
		PlacementEnums.Status.STARTED:
			if _manipulation_settings and _manipulation_settings.reset_transform_on_manipulation:
				reset()
		PlacementEnums.Status.FINISHED, PlacementEnums.Status.CANCELED:
			reset()
