## Adapter/contract interface for the manipulation service (6.0.0-S).
##
## 6.0.0-211 and 6.0.0-210: the 2D and 3D manipulation services answer
## the same capability surface so the host and the service group never
## branch on concrete type. The 3D service is dimension-scoped and the
## factory wires it accordingly.
##
## Shared dependency storage and the move-precondition / demolish
## lifecycle live here so both services stay consistent without
## copy-paste drift. Dimension-specific operations (transform math,
## indicator wiring, physics-layer management) remain in the concrete
## services.
class_name ManipulationServiceContract
extends RefCounted

#region Shared Dependencies (set by configure)

## Shared states (manipulation, targeting, building, mode).
var _states: PlacementStates

## Settings for manipulation behavior and messages.
var _manipulation_settings: ManipulationSettings

## Input actions configuration.
var _actions: PlacementActions

## Indicator context for rule validation.
var _indicator_context: IndicatorContext

## Placement settings (2D move rules read preview options from it).
var _building_settings: PlacementSettings = null

## 3D committed-placement cleanup. The host invokes this before queue_free so
## a projection failure can veto demolition while the root is still live.
var _demolish_projection_callback: Callable

## Live-dependent gate for 3D move/rotate. The host installs a callback that
## returns false when the target root hosts live socket dependents (face art,
## top mounts); move-start and rotate refuse so the dependents are never
## stranded as floaters. Unset (2D, headless) means no gate: allowed.
var _dependent_gate_callback: Callable

## Last permission-denial message from rotate/flip helpers. Empty when the
## most recent transform call was applied or silently blocked (global disable).
var _last_transform_denial: String = ""

#endregion


## Fail-closed readiness probe: true only when configure() has supplied live
## states. Every shared entry point checks this before touching
## [code]_states.manipulation[/code] so an unconfigured service returns an
## honest failure instead of null-dereferencing.
func _has_manipulation_states() -> bool:
	return _states != null and _states.manipulation != null


## Bitmask of dimensions this manipulation implementation supports.
func supported_dimensions() -> int:
	return 0

## Wires the concrete service to runtime state.
func configure(
	p_states: PlacementStates,
	p_manip_settings: ManipulationSettings,
	p_actions: PlacementActions,
	p_indicator_ctx: IndicatorContext,
	p_logger: PlacementLogger = null,
	p_building_settings: PlacementSettings = null,
) -> void:
	_states = p_states
	_manipulation_settings = p_manip_settings
	_actions = p_actions
	_indicator_context = p_indicator_ctx
	_building_settings = p_building_settings

## Rebinds runtime state for multi-session dispatch
## ([method PlacementServiceGroup.swap_active_states]). Ignores null: every
## entry point assumes [member _states] is non-null once configured.
func set_states(p_states: PlacementStates) -> void:
	if p_states == null:
		return
	_states = p_states

## Returns the root node of the current targeted object.
func get_targeted() -> Node:
	if not _has_manipulation_states():
		return null
	return _states.manipulation.active_target_node

## Sets the manipulation root to be the object root.
func set_targeted(p_obj_root: Node) -> void:
	if not _has_manipulation_states():
		PlacementLogger.error("%s: set_targeted() before configure(); no states." % _service_name())
		return
	_states.manipulation.active_target_node = p_obj_root

func _service_name() -> String:
	return get_script().get_global_name()

## Installs the authority-owned cleanup transaction used by 3D demolition.
## 2D callers may leave this unset; 3D callers fail closed without it.
func set_demolish_projection_callback(p_callback: Callable) -> void:
	_demolish_projection_callback = p_callback

## Installs the authority-owned live-dependent gate used by 3D move-start
## and rotate. The callback takes the target root and returns false when
## live socket dependents block the mutation. 2D callers may leave this
## unset; an unset gate never blocks.
func set_dependent_gate_callback(p_callback: Callable) -> void:
	_dependent_gate_callback = p_callback

## Shared dependent-gate verdict. Resolves the mutation root — the active
## move's source when a carry is in flight, else the manipulatable root of
## [param p_target] — and asks the host-installed gate. Returns false
## (allowed) when no gate is installed or the root cannot be resolved.
func _dependent_gate_blocks(p_target: Node) -> bool:
	if not _dependent_gate_callback.is_valid():
		return false
	var root: Node = null
	var move_data: ManipulationData = _states.manipulation.data if _states and _states.manipulation else null
	if move_data != null and move_data.source != null and move_data.source.root != null:
		root = move_data.source.root
	elif p_target != null:
		var manipulatable: Manipulatable = PlacementSearchUtils.find_first(p_target, Manipulatable)
		root = manipulatable.root if manipulatable != null and manipulatable.root != null else p_target
	if root == null or not is_instance_valid(root):
		return false
	return not bool(_dependent_gate_callback.call(root))

## Cancels the active manipulation action: tears down indicators, releases
## the move copy, and clears targeting state. Concrete services supply the
## dimensional parts through [method _reset_manipulation_parent] and
## [method _restore_after_cancel].
func cancel() -> void:
	if not _has_manipulation_states() or _states.targeting == null:
		PlacementLogger.error("%s: cancel() before configure(); no states." % _service_name())
		return
	var data: ManipulationData = _states.manipulation.data
	if data:
		data.status = PlacementEnums.Status.CANCELED
		_tear_down_indicators()
		if data.action == PlacementEnums.Action.MOVE:
			data.cleanup_manipulation_objects()
			_reset_manipulation_parent()
		_states.targeting.clear_collision_exclusions()
		_states.manipulation.data = null
		_restore_after_cancel()
		_states.targeting.clear_manual_target()
		_states.manipulation.active_target_node = null

## Resets the dimensional manipulation parent's transform after a canceled move.
func _reset_manipulation_parent() -> void:
	pass

## Restores dimensional state (such as 2D physics layers) after a cancel.
func _restore_after_cancel() -> void:
	pass

## Retires the manipulation/targeting bookkeeping for a finished move and
## releases the carry ghost, WITHOUT terminalizing [param p_data].
##
## [method try_placement] applies the move transforms here but leaves the
## status at [constant PlacementEnums.Status.STARTED]: the host still has to
## advance the world record and the coordinate-mode-specific occupancy
## projection, and that work can still fail (or be rolled back). A MOVE's
## single user-facing terminal event therefore belongs to the host, emitted
## once after the whole transaction commits — see
## [method ManipulationState.finalize_move]. The ghost is released here
## because the service owns the carry; the host only owns the verdict.
func _retire_move_session(p_data: ManipulationData) -> void:
	_tear_down_indicators()
	p_data.cleanup_manipulation_objects()

	if _states.manipulation.data == p_data:
		_states.manipulation.data = null

	_states.targeting.clear_manual_target()
	_states.targeting.clear_collision_exclusions()
	_states.manipulation.active_target_node = null

## Marks [param p_data] finished and clears the manipulation and targeting state.
func _finish(p_data: ManipulationData) -> void:
	p_data.status = PlacementEnums.Status.FINISHED
	_retire_move_session(p_data)

## Starts a validated move: creates the manipulation copy, reparents it under
## the dimensional manipulation parent, and arms rule validation. All scene
## mutation in the move lifecycle funnels through here. Concrete services
## implement; [method try_move] orchestrates.
func _start_move(p_data: ManipulationData) -> bool:
	PlacementLogger.error("ManipulationServiceContract: _start_move() not implemented")
	return false


## Tears down live rule-validation indicators. The access path is
## dimensional (2D resolves through the indicator context, 3D through its
## nullable manager member), so concrete services implement; shared
## lifecycle calls this instead of reaching for either path directly.
func _tear_down_indicators() -> void:
	PlacementLogger.error("ManipulationServiceContract: _tear_down_indicators() not implemented")

#region Shared Manipulation Lifecycle

## Shared move-precondition validation used by both 2D and 3D services.
##
## Returns an error message string (empty = pass). Checks:
## - manipulation state setup is valid
## - root node is non-null
## - source Manipulatable is non-null
## - source root is non-null
## - source is movable
##
## Both services call this so fixes land once, not twice.
func _validate_move_preconditions(p_root: Node, p_move_data: ManipulationData) -> String:
	if not _has_manipulation_states():
		return "ManipulationService used before configure(): no manipulation states."
	if not _states.manipulation.validate_setup():
		return _manipulation_settings.failed_manipulation_state_invalid
	elif p_root == null:
		return _manipulation_settings.failed_no_target_object
	elif p_move_data.source == null:
		return _manipulation_settings.failed_object_not_manipulatable % PlacementObjectUtils.get_display_name(p_root)
	elif p_move_data.source.root == null:
		return _manipulation_settings.failed_no_target_object
	elif not p_move_data.source.is_movable():
		return _manipulation_settings.failed_object_not_movable % PlacementObjectUtils.get_display_name(p_root)
	return ""

## Shared demolish lifecycle used by both 2D and 3D services.
##
## The entire enable/target/veto/free/status flow is dimension-agnostic;
## both services previously had byte-for-byte identical implementations.
## Concrete services delegate here to eliminate duplication.
## Retires the data slot before a new demolish: live data cancels (a
## carry in flight must tear down), terminal data drops silently (a
## finished/canceled/failed action is history). Terminal MOVE data keeps
## the host confirm path's ghost cleanup so a rejected carry never leaks
## its copy when a demolish lands on top of it.
func _drop_or_cancel_existing_shared() -> void:
	var existing: ManipulationData = _states.manipulation.data
	if existing == null:
		return
	if existing.status == PlacementEnums.Status.FINISHED \
		or existing.status == PlacementEnums.Status.FAILED \
		or existing.status == PlacementEnums.Status.CANCELED:
		if existing.action == PlacementEnums.Action.MOVE:
			existing.cleanup_manipulation_objects()
		_states.manipulation.data = null
		return
	cancel()


func try_demolish(p_manipulatable: Manipulatable) -> ManipulationData:
	_ensure_manipulation_settings()
	if not _has_manipulation_states():
		PlacementLogger.error("ManipulationServiceContract: try_demolish() before configure(); no states.")
		var unconfigured := DemolishData.new(null, p_manipulatable, p_manipulatable, PlacementEnums.Action.DEMOLISH)
		unconfigured.message = _manipulation_settings.failed_manipulation_state_invalid
		unconfigured.status = PlacementEnums.Status.FAILED
		return unconfigured
	# Cancel any LIVE manipulation before starting a new one (mirrors
	# try_move): overwriting the data slot would orphan an
	# in-flight carry's ghost, which no later path cleans up. Terminal
	# data is history, not a carry: dropping it silently keeps a
	# multi-demolish from "canceling" each already-demolished victim
	# (one stale CANCELED log line per object).
	_drop_or_cancel_existing_shared()
	var target: Manipulatable = p_manipulatable if p_manipulatable != null else _states.manipulation.active_manipulatable
	if target != null and not is_instance_valid(target):
		target = null
		_states.manipulation.active_manipulatable = null
	var demolish_data := DemolishData.new(
		_states.manipulation.get_manipulator(),
		target,
		target,
		PlacementEnums.Action.DEMOLISH
	)
	_states.manipulation.data = demolish_data

	if not _manipulation_settings.enable_demolish:
		demolish_data.message = _manipulation_settings.failed_not_demolishable % _get_demolish_display_name_shared(target)
		demolish_data.status = PlacementEnums.Status.FAILED
		return demolish_data

	if target == null:
		demolish_data.message = _manipulation_settings.failed_no_target_object
		demolish_data.status = PlacementEnums.Status.FAILED
		return demolish_data

	if not target.is_demolishable():
		demolish_data.message = _manipulation_settings.failed_not_demolishable % _get_demolish_display_name_shared(target)
		demolish_data.status = PlacementEnums.Status.FAILED
		return demolish_data

	var root: Node = target.root
	var display_name: String = _get_demolish_display_name_shared(target)

	# Queued-for-deletion counts as already deleted: the node is valid
	# until frame end, so without this a same-frame second demolish
	# would re-emit pre_demolish (double refund) and report FINISHED
	# for an object that is already gone.
	if root == null or not is_instance_valid(root) or root.is_queued_for_deletion():
		demolish_data.message = _manipulation_settings.demolish_already_deleted % display_name
		demolish_data.status = PlacementEnums.Status.FAILED
		return demolish_data

	demolish_data.status = PlacementEnums.Status.STARTED
	_states.manipulation.pre_demolish.emit(demolish_data)
	if demolish_data.vetoed:
		demolish_data.message = _manipulation_settings.demolish_canceled % display_name
		demolish_data.status = PlacementEnums.Status.CANCELED
		_states.manipulation.active_manipulatable = null
		return demolish_data
	# Re-validate after the listener emit: a pre_demolish listener may have
	# freed (or queued) the target root mid-flow. Failing here keeps the
	# abort honest instead of crashing on `root is Node3D` / queue_free of
	# a freed node, or confirming a demolish a listener already killed.
	if root == null or not is_instance_valid(root) or root.is_queued_for_deletion():
		demolish_data.message = _manipulation_settings.demolish_already_deleted % display_name
		demolish_data.status = PlacementEnums.Status.FAILED
		return demolish_data
	if root is Node3D and not _demolish_projection_callback.is_valid():
		PlacementLogger.error("[ManipulationServiceContract] 3D demolition authority is not configured; object was not removed.")
		demolish_data.message = "This object can't be removed right now."
		demolish_data.status = PlacementEnums.Status.FAILED
		return demolish_data
	if _demolish_projection_callback.is_valid() \
		and not bool(_demolish_projection_callback.call(root)):
		PlacementLogger.warn("[ManipulationServiceContract] Committed placement projection cleanup failed; object was not removed.")
		demolish_data.message = "This object can't be removed right now."
		demolish_data.status = PlacementEnums.Status.FAILED
		return demolish_data
	root.queue_free()
	demolish_data.message = _manipulation_settings.demolish_success % display_name
	demolish_data.status = PlacementEnums.Status.FINISHED
	_states.manipulation.active_manipulatable = null
	return demolish_data

## Shared null-safe display name for demolish. Returns empty string
## when the target is null — the UI layer decides how to present that.
func _get_demolish_display_name_shared(p_manipulatable: Manipulatable) -> String:
	if p_manipulatable == null:
		return ""
	var node: Node = p_manipulatable.root if p_manipulatable.root != null else p_manipulatable
	return PlacementObjectUtils.get_display_name(node, "")


## Returns the denial message from the most recent rotate/flip call, or
## empty when the call applied or was silently blocked.
func get_last_transform_denial() -> String:
	return _last_transform_denial


## Shared transform-permission policy: resolves the manipulatable
## settings governing a rotate/flip target. Dimension-independent — 2D
## and 3D services gate on the same verdict and only the transform
## mechanics stay dimensional.
func _transform_manipulatable_settings(p_target: Node = null) -> ManipulatableSettings:
	var move_data: ManipulationData = _states.manipulation.data if _states and _states.manipulation else null
	if move_data != null and move_data.target != null:
		return move_data.target.settings
	if _has_manipulation_states() and _states.manipulation.active_manipulatable != null:
		return _states.manipulation.active_manipulatable.settings
	if p_target != null:
		var manipulatable: Manipulatable = PlacementSearchUtils.find_first(p_target, Manipulatable)
		if manipulatable != null:
			return manipulatable.settings
	return null


## Shared null-safe display name for transform denials.
func _transform_display_name(p_target: Node = null) -> String:
	var move_data: ManipulationData = _states.manipulation.data if _states and _states.manipulation else null
	if move_data != null and move_data.source != null and move_data.source.root != null:
		return PlacementObjectUtils.get_display_name(move_data.source.root)
	if _has_manipulation_states() and _states.manipulation.active_manipulatable != null and _states.manipulation.active_manipulatable.root != null:
		return PlacementObjectUtils.get_display_name(_states.manipulation.active_manipulatable.root)
	if p_target != null:
		return PlacementObjectUtils.get_display_name(p_target)
	return "object"


## Shared transform-permission verdict. Empty means allowed. A null
## settings resolution allows rotation but denies either flip.
func _transform_denial_message(p_action: PlacementEnums.Action, p_target: Node) -> String:
	var obj_settings := _transform_manipulatable_settings(p_target)
	match p_action:
		PlacementEnums.Action.ROTATE:
			if obj_settings != null and not obj_settings.rotatable:
				return _manipulation_settings.target_not_rotatable % _transform_display_name(p_target)
		PlacementEnums.Action.FLIP_H:
			if obj_settings == null or not obj_settings.flip_horizontal:
				return _manipulation_settings.target_not_flippable_horizontally % _transform_display_name(p_target)
		PlacementEnums.Action.FLIP_V:
			if obj_settings == null or not obj_settings.flip_vertical:
				return _manipulation_settings.target_not_flippable_vertically % _transform_display_name(p_target)
	return ""


## Global feature flag for [param p_action]. A disabled transform returns
## false silently: no denial event, no recorded message.
func _transform_enabled(p_action: PlacementEnums.Action) -> bool:
	match p_action:
		PlacementEnums.Action.ROTATE:
			return _manipulation_settings.enable_rotate
		PlacementEnums.Action.FLIP_H:
			return _manipulation_settings.enable_flip_horizontal
		PlacementEnums.Action.FLIP_V:
			return _manipulation_settings.enable_flip_vertical
	return false


## Public method names of the gated transforms, for configure-order errors.
const _TRANSFORM_METHODS: Dictionary[int, String] = {
	PlacementEnums.Action.ROTATE: "rotate",
	PlacementEnums.Action.FLIP_H: "flip_horizontal",
	PlacementEnums.Action.FLIP_V: "flip_vertical",
}


## Rotates the target by [param degrees] on the dimensional manipulation
## parent. Both dimensions run the same gates first (see
## [method _gate_transform]); denials emit a FAILED event and record
## [method get_last_transform_denial] without mutating. Returns false when
## the rotation is blocked or unsupported.
func rotate(p_target: Node, degrees: float) -> bool:
	return _gate_transform(PlacementEnums.Action.ROTATE, p_target, degrees) \
		and _apply_transform(PlacementEnums.Action.ROTATE, p_target, degrees)


## Flips the target horizontally. Same gates as [method rotate].
func flip_horizontal(p_target: Node) -> bool:
	return _gate_transform(PlacementEnums.Action.FLIP_H, p_target) \
		and _apply_transform(PlacementEnums.Action.FLIP_H, p_target)


## Flips the target vertically. Same gates as [method rotate].
func flip_vertical(p_target: Node) -> bool:
	return _gate_transform(PlacementEnums.Action.FLIP_V, p_target) \
		and _apply_transform(PlacementEnums.Action.FLIP_V, p_target)


## Shared transform gates, in order: the global feature flag (silent),
## finite degrees, a live target, the permission verdict, the live-dependent
## gate for rotation, and the configure check. Returns true when the
## dimensional [method _apply_transform] may run.
func _gate_transform(p_action: PlacementEnums.Action, p_target: Node, p_degrees: float = 0.0) -> bool:
	_last_transform_denial = ""
	_ensure_manipulation_settings()
	if not _transform_enabled(p_action):
		return false
	if not is_finite(p_degrees):
		return _deny_transform(p_action, "Non-finite rotation degrees rejected.")
	if p_target == null or not is_instance_valid(p_target):
		return _deny_transform(p_action, _manipulation_settings.failed_no_target_object)
	var denial := _transform_denial_message(p_action, p_target)
	if not denial.is_empty():
		return _deny_transform(p_action, denial)
	# Live-dependent veto, mirroring move-start: rotating a provider would
	# swing its socket dependents off their mount. Unset gate never blocks.
	if p_action == PlacementEnums.Action.ROTATE and _dependent_gate_blocks(p_target):
		return _deny_transform(p_action,
			_manipulation_settings.failed_object_has_dependents % _transform_display_name(p_target))
	if not _has_manipulation_states():
		_last_transform_denial = "%s used before configure()." % _service_name()
		PlacementLogger.error("%s: %s() before configure(); no states." % [
			_service_name(), _TRANSFORM_METHODS.get(p_action, "transform")])
		return false
	return true


## Applies a gated transform through the dimensional manipulation parent.
## Returns false, after a denial or a logged error, when it cannot run.
func _apply_transform(p_action: PlacementEnums.Action, p_target: Node, p_degrees: float = 0.0) -> bool:
	PlacementLogger.error("ManipulationServiceContract: _apply_transform() not implemented")
	return false


## The session's dimensional manipulation parent, or null when unbound.
func _manipulation_parent() -> Node:
	return null


## Checks if the manipulation service is ready for operations.
func is_ready() -> bool:
	if not _has_manipulation_states():
		return false
	if _manipulation_parent() == null:
		PlacementLogger.warn("%s: no manipulation parent set on the manipulation state %s" % [
			_service_name(), _states.manipulation.resource_path])
		return false
	return true


## Shared denial lifecycle: records a FAILED manipulation event so hosts
## and telemetry observe transform denials identically on both dimensions.
## Denies a transform: emits the denial and records it as the last denial.
## Returns false so a gate can read [code]return _deny_transform(...)[/code].
func _deny_transform(p_action: int, p_message: String) -> bool:
	_emit_transform_denied(p_action, p_message)
	_last_transform_denial = p_message
	return false


func _emit_transform_denied(p_action: int, p_message: String) -> void:
	if not _has_manipulation_states():
		PlacementLogger.error("ManipulationServiceContract: transform denied with no states (unconfigured service): %s" % p_message)
		return
	var failed := ManipulationData.new(
		_states.manipulation.get_manipulator(),
		_transform_event_source(),
		null,
		p_action
	)
	failed.message = p_message
	failed.status = PlacementEnums.Status.FAILED
	_states.manipulation.action_performed.emit(failed)


## Shared success lifecycle: records a FINISHED transform event so every
## accepted rotate/flip reaches telemetry/activity-log consumers exactly
## once, mirroring the denial path. Standalone data (never installed in
## the state slot): a mid-carry transform must not disturb the in-flight
## MOVE data, and lifecycle consumers (carry rig, highlight, tracking)
## ignore non-lifecycle actions (see [method ManipulationData.is_lifecycle_action]).
func _emit_transform_finished(p_action: int, p_message: String) -> void:
	if not _has_manipulation_states():
		PlacementLogger.error("ManipulationServiceContract: transform finished with no states (unconfigured service): %s" % p_message)
		return
	var finished := ManipulationData.new(
		_states.manipulation.get_manipulator(),
		_transform_event_source(),
		null,
		p_action
	)
	finished.message = p_message
	finished.status = PlacementEnums.Status.FINISHED
	_states.manipulation.action_performed.emit(finished)


## Shared transform-event source: the in-flight move's source while a carry
## runs, else the active manipulatable. Denial and success events resolve
## the same subject so hosts and telemetry observe identical identity.
func _transform_event_source() -> Manipulatable:
	var move_data: ManipulationData = _states.manipulation.data if _states and _states.manipulation else null
	if move_data != null and move_data.source != null:
		return move_data.source
	if _states.manipulation.active_manipulatable != null:
		return _states.manipulation.active_manipulatable
	return null

## Shared lazy-init for manipulation settings.
func _ensure_manipulation_settings() -> void:
	if _manipulation_settings == null:
		_manipulation_settings = ManipulationSettings.new()


## Shared move-start workflow: cancels any in-flight manipulation, resolves
## the source Manipulatable, validates preconditions, and starts the move.
## Concrete services keep the typed [method try_move] entry point and
## delegate here; [method _start_move] stays dimensional (copy creation,
## reparenting, transform seeding, indicator arming).
##
## Both services call this so start-flow fixes land once, not twice.
func try_move(p_root: Node) -> ManipulationData:
	_ensure_manipulation_settings()

	# Cancel any existing manipulation before starting a new one.
	if _states != null and _states.manipulation != null and _states.manipulation.data != null:
		cancel()

	var source: Manipulatable = PlacementSearchUtils.find_first(p_root, Manipulatable)
	if not _has_manipulation_states():
		PlacementLogger.error("ManipulationServiceContract: try_move() before configure(); no states.")
		var unconfigured := ManipulationData.new(null, source, null, PlacementEnums.Action.MOVE)
		unconfigured.message = _manipulation_settings.failed_manipulation_state_invalid
		unconfigured.status = PlacementEnums.Status.FAILED
		return unconfigured
	var move_data := ManipulationData.new(
		_states.manipulation.get_manipulator(),
		source,
		null,
		PlacementEnums.Action.MOVE
	)
	_states.manipulation.data = move_data

	var failed_reason: String = _validate_move_preconditions(p_root, move_data)
	if not failed_reason.is_empty():
		move_data.message = failed_reason
		_states.manipulation.data.status = PlacementEnums.Status.FAILED
		return move_data

	# Live-dependent veto, mirroring the demolish gate: moving a provider
	# would strand its socket dependents as floaters on a vacated mount.
	if _dependent_gate_blocks(p_root):
		move_data.message = _manipulation_settings.failed_object_has_dependents \
			% PlacementObjectUtils.get_display_name(p_root)
		_states.manipulation.data.status = PlacementEnums.Status.FAILED
		return move_data

	var started: bool = _start_move(move_data)
	if not started:
		failed_reason = _manipulation_settings.failed_to_start_move % PlacementObjectUtils.get_display_name(p_root)
		move_data.message = failed_reason
		# Terminal: without this the data sits in CREATED with a failure
		# message, and dispatch reads the next click as a drop of a move
		# that never started instead of acquiring fresh.
		_states.manipulation.data.status = PlacementEnums.Status.FAILED
		return move_data

	return move_data


## Builds honest failure results: the message plus a recorded error. The
## error record matters because [method ValidationResults.is_successful]
## derives only from the construction verdict, recorded errors, and failing
## rules — the message alone never fails a result. Delegates to the shared
## [method ValidationResults.failed] factory so the honesty shape lives once.
func _move_failure_results(p_message: String) -> ValidationResults:
	return ValidationResults.failed(p_message)


## Attempts to place a manipulated object at the carried target. Validates
## the move through the dimension's authority, opens the pre_move veto
## window, then commits the transform. The carry is retired WITHOUT reporting
## success: the host still has to advance the world record and the
## occupancy projection, and that work can fail and roll the transform
## back. The single user-facing FINISHED/FAILED event is emitted by the host
## afterwards (ManipulationState.finalize_move), so the activity log can
## never claim a move the host then rolls back. See [method _retire_move_session].
func try_placement(p_move: ManipulationData) -> ValidationResults:
	_ensure_manipulation_settings()
	if p_move == null or not p_move.is_valid():
		return _reject_invalid_move_data_shared(p_move)
	var validation_results := _validate_move(p_move)
	if not validation_results.is_successful():
		return validation_results
	# Game-authority veto window: runs after rule validation passed and before
	# any transform mutation, so a veto leaves the node untouched.
	if _apply_move_veto(p_move):
		return _move_vetoed_results(p_move)
	# pre_move listeners run arbitrary game code: re-validate endpoints before
	# touching transforms, or a listener-freed root crashes the commit.
	var endpoints_failure := _move_endpoints_failure_shared(p_move)
	if not endpoints_failure.is_empty():
		p_move.message = endpoints_failure
		p_move.status = PlacementEnums.Status.FAILED
		return _move_failure_results(p_move.message)
	# Commit invariants: rule validation passed and no veto fired. Fail fast
	# here rather than debugging a mystery transform three layers up.
	assert(validation_results.is_successful())
	assert(not p_move.vetoed)
	p_move.message = _manipulation_settings.move_success % PlacementObjectUtils.get_display_name(p_move.source.root)
	_commit_move_transform(p_move)
	_retire_move_session(p_move)
	_after_move_committed()
	return validation_results


## Runs the dimension's move validation authority. On a failed validation
## it records the results and marks the move FAILED.
func _validate_move(p_move: ManipulationData) -> ValidationResults:
	PlacementLogger.error("ManipulationServiceContract: _validate_move() not implemented")
	return _move_failure_results("Move validation is not implemented.")


## Applies the validated move's transform to the source root.
func _commit_move_transform(_p_move: ManipulationData) -> void:
	PlacementLogger.error("ManipulationServiceContract: _commit_move_transform() not implemented")


## Runs after a committed move retires its carry. Default no-op.
func _after_move_committed() -> void:
	pass


## Warns and annotates the move when the committed root did not land on
## [param p_expected] (a physics body can refuse the write).
func _check_applied_position(p_move: ManipulationData, p_expected: Variant, p_applied: Variant) -> void:
	if p_applied.distance_to(p_expected) > 0.001:
		PlacementLogger.warn(
			"Move success reported but position not applied. Expected %s got %s" % [
				str(p_expected),
				str(p_applied)
			]
		)
		p_move.message = _manipulation_settings.move_success + " (position correction applied)"


## Shared invalid-move-data rejection for try_placement heads: marks the
## stored data FAILED, tears down indicators through the dimensional seam,
## and releases the manipulation copy. Returns the failure results.
## [param p_message] overrides the default invalid-data message (used when
## the attempt fails before validation, e.g. a missing 3D authority).
func _reject_invalid_move_data_shared(p_move: ManipulationData, p_message: String = "") -> ValidationResults:
	_ensure_manipulation_settings()
	if p_move == null:
		if p_message.is_empty():
			p_message = "ManipulationService: null move data rejected."
		return _move_failure_results(p_message)
	if p_message.is_empty():
		# Name the object, never the data object: str(p_move) leaks a raw
		# RefCounted id ("<RefCounted#-…> is not valid") to the player.
		var culprit := "move data"
		if p_move.source != null and p_move.source.root != null:
			culprit = PlacementObjectUtils.get_display_name(p_move.source.root)
		p_message = _manipulation_settings.invalid_data % culprit
	p_move.message = p_message
	p_move.status = PlacementEnums.Status.FAILED
	if not _has_manipulation_states():
		return _move_failure_results(p_move.message)
	# The stored slot may be empty (hand-built data, never started): only
	# mark it when something is actually stored.
	if _states.manipulation.data != null:
		_states.manipulation.data.status = PlacementEnums.Status.FAILED
	_tear_down_indicators()
	p_move.cleanup_manipulation_objects()
	_states.targeting.clear_manual_target()
	return _move_failure_results(p_move.message)


## Re-validates move endpoints after a user-signal emit: pre_move listeners
## run arbitrary game code and may free the source/target mid-flow. Returns
## "" when both endpoints are live, else the failure message. Callers fail
## the move instead of crashing on a freed root's transform.
func _move_endpoints_failure_shared(p_move: ManipulationData) -> String:
	if p_move.source == null or not is_instance_valid(p_move.source):
		return _manipulation_settings.failed_no_target_object
	var source_root: Node = p_move.source.root
	if source_root == null or not is_instance_valid(source_root):
		return _manipulation_settings.failed_no_target_object
	if p_move.target == null or not is_instance_valid(p_move.target):
		return _manipulation_settings.failed_no_target_object
	var target_root: Node = p_move.target.root
	if target_root == null or not is_instance_valid(target_root):
		return _manipulation_settings.failed_no_target_object
	return ""


## Game-authority veto window: runs after rule validation passed and before
## any transform mutation, so a veto leaves the node untouched. Returns
## true when vetoed (message/status set; caller returns failure results).
func _apply_move_veto(p_move: ManipulationData) -> bool:
	_states.manipulation.pre_move.emit(p_move)
	if p_move.vetoed:
		p_move.message = "Move was vetoed by a pre_move listener."
		p_move.status = PlacementEnums.Status.CANCELED
		return true
	return false


## Builds honest failure results for a vetoed move: the veto message plus a
## recorded error, so dispatch reports REASON_CONSUMER_REJECTION instead of
## a vetoed move terminalizing as MOVED.
func _move_vetoed_results(p_move: ManipulationData) -> ValidationResults:
	return _move_failure_results(p_move.message)

#endregion
