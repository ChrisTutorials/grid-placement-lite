## Headless programmatic entry point for placement lifecycle commands.
##
## A backend (e.g. an external game's simulation host) calls [method execute]
## with a
## [PlacementCommand] and receives a [HostDispatchResult] whose inner
## [PlacementReport] carries one canonical, terminalized
## [PlacementLifecycleResult]. This path does NOT require an active UI
## session, a positioner node, or any preview — it drives the host-owned
## services directly so backend placement is deterministic and testable.
##
## The runtime resolves the session from the command or from the host's
## active/default session, then dispatches strictly on that session's
## [member PlacementSession.placement_coordinate_mode] and dimension.
## Correlation context is passed through opaquely. Commit targets per mode:
## [codeblock]
## lane      target  command pose (radians)   supported GRID increments
## 2D SMOOTH Vector2  rotation about +Z        any finite value
## 2D GRID   Vector2i rotation about +Z        multiples of the session's
##                                              ManipulationSettings.
##                                              rotate_increment_degrees
## 3D SMOOTH Vector3  yaw about +Y             any finite value
## 3D GRID   Vector3i yaw about +Y             multiples of 90 degrees
## [/codeblock]
## [member PlacementCommand.rotation] is AUTHORITATIVE: it alone determines
## validation, the committed rotation, the rectangular footprint geometry, and
## the lifecycle geometry on every lane. The live UI preview pose is never
## inherited by a command. A non-finite angle, or a GRID angle the lane
## cannot represent, is rejected with
## [constant PlacementLifecycleResult.REASON_INVALID_DEFINITION] and a
## discriminating [code]pose_error[/code] diagnostic BEFORE any occupancy,
## transform, or lifecycle state is touched.
## [codeblock]
## 2D GRID  Vector2i  cell; runs the session's GRID rule pipeline, which
##                      seats on the session's GridPositioner2D and target
##                      map (scene required, no input or UI)
## 3D GRID  Vector3i  cell; positioner-free (ObjectPlacementService3D)
## [/codeblock]
## A target of the wrong type, or a mode whose service is not configured,
## fails closed with a typed rejection; a command is never re-routed to the
## other coordinate mode.
class_name PlacementRuntime
extends RefCounted

var _host: GridPlacementHost

func _init(p_host: GridPlacementHost) -> void:
	_host = p_host


## Executes a placement command and returns a dispatch result carrying the
## canonical [PlacementLifecycleResult]. The result is always terminalized
## (committed / rejected / cancelled) — never left in a started state.
##
## This method does not publish the result to the host. A programmatic or
## headless caller that wants bus, recorder, and structured-log evidence must
## pass the returned result to [method GridPlacementHost.record_external_dispatch_result]
## exactly once. Host-owned input dispatch already publishes its own result.
func execute(p_command: PlacementCommand) -> HostDispatchResult:
	if p_command == null:
		return HostDispatchResult.from_report(_host._failure_report(
			"PlacementRuntime: command is null", PlacementEnums.Action.PLACE, {}, PlacementLifecycleResult.REASON_INVALID_DEFINITION))
	if p_command.operation == PlacementLifecycleResult.OP_COMMIT:
		return _execute_commit(p_command)
	if p_command.operation == PlacementLifecycleResult.OP_CANCEL:
		return _execute_cancel(p_command)
	if p_command.operation == PlacementLifecycleResult.OP_REMOVE:
		return _execute_remove(p_command)
	return HostDispatchResult.from_report(_host._failure_report(
		"PlacementRuntime: unsupported operation '%s'" % [str(p_command.operation)],
		PlacementEnums.Action.PLACE,
		p_command.correlation_context,
		PlacementLifecycleResult.REASON_UNSUPPORTED_OPERATION))


func _resolve_session(p_command: PlacementCommand) -> PlacementSession:
	if p_command.session != null:
		return p_command.session
	return _host.get_session()


## Commits a scene_entry at the command's target through the service that owns
## the session's coordinate mode (see the class description).
##
## The command's pose is validated FIRST, before any session, selection,
## positioner, or service state is touched. That ordering is what makes "a
## malformed pose changes no occupancy" true by construction: a NaN angle can
## never reach the occupancy registry or a committed transform.
func _execute_commit(p_command: PlacementCommand) -> HostDispatchResult:
	var attempt_id := _host._allocate_attempt_id()
	var session := _resolve_session(p_command)
	if session == null:
		return HostDispatchResult.from_report(_host._failure_report(
			"PlacementRuntime: no session for commit", PlacementEnums.Action.PLACE,
			p_command.correlation_context, PlacementLifecycleResult.REASON_MISSING_DEPENDENCY), attempt_id, p_command.correlation_context)
	if p_command.scene_entry == null:
		return HostDispatchResult.from_report(_host._failure_report(
			"PlacementRuntime: commit command has no scene_entry", PlacementEnums.Action.PLACE,
			p_command.correlation_context, PlacementLifecycleResult.REASON_INVALID_DEFINITION), attempt_id, p_command.correlation_context)
	var pose_rejection := _validate_commit_pose(p_command, session)
	if pose_rejection != null:
		return HostDispatchResult.from_report(pose_rejection, attempt_id, p_command.correlation_context)
	var smooth := session.placement_coordinate_mode == PlacementEnums.PlacementCoordinateMode.SMOOTH
	var report: PlacementReport
	if _host._is_3d_session(session):
		report = _commit_3d_smooth(p_command, session) if smooth else _commit_3d_grid(p_command, session)
	else:
		report = _commit_2d_smooth(p_command, session) if smooth else _commit_2d_grid(p_command, session, attempt_id)
	return HostDispatchResult.from_report(report, attempt_id, p_command.correlation_context)


## Fails a command whose [member PlacementCommand.rotation] cannot be posed,
## or null when the pose is acceptable.
##
## The single pose gate for all four adapters — it runs before the mode and
## dimension dispatch, so every lane shares one implementation and the
## message names the lane that would have committed.
##
## Two classes of fault, both [constant PlacementLifecycleResult.REASON_INVALID_DEFINITION]
## (a malformed command field, the same class as a missing scene_entry or a
## wrong-typed target) and both carrying a discriminating [code]pose_error[/code]
## diagnostic so a consumer never has to string-match the message:
## [codeblock]
## pose_error="non_finite"          the angle is NaN or infinite
## pose_error="unsupported_increment"  a GRID lane cannot represent the angle
## pose_error="missing_increment"   the 2D GRID increment could not be resolved
## [/codeblock]
func _validate_commit_pose(p_command: PlacementCommand, p_session: PlacementSession) -> PlacementReport:
	var requested := p_command.rotation
	if not is_finite(requested):
		return _pose_rejection(p_command,
			"PlacementRuntime: commit rotation is not finite (%s)" % str(requested),
			&"non_finite", {}, requested)
	var smooth := p_session.placement_coordinate_mode == PlacementEnums.PlacementCoordinateMode.SMOOTH
	if smooth:
		# SMOOTH accepts any finite yaw/rotation: rotate_preview takes
		# arbitrary degrees and _resolve_pose takes a raw float, so there is
		# no lattice to sit on.
		return null
	if _host._is_3d_session(p_session):
		# The 3D GRID lattice is whatever ObjectPlacementGeometry3D can
		# represent; the geometry authority owns that answer, so ask it.
		if ObjectPlacementGeometry3D.is_supported_yaw_pose(requested):
			return null
		return _pose_rejection(p_command,
			("PlacementRuntime: 3D GRID commit rotation %s rad is not a multiple of the %s-degree GRID increment"
				% [str(requested), str(ObjectPlacementGeometry3D.YAW_STEP_DEGREES)]),
			&"unsupported_increment",
			{&"pose_allowed_increment": deg_to_rad(ObjectPlacementGeometry3D.YAW_STEP_DEGREES)},
			requested)
	# 2D GRID accepts the SESSION's rotation increment, never a hardcoded 90:
	# a 45-degree isometric or 60-degree hex project must accept its own steps.
	# Unresolvable means fail closed, not "assume 90".
	#
	# Read from the SESSION (which owns its own settings) rather than through
	# the host: reaching a new host private for this would widen the runtime's
	# declared collaborator surface, and the session is the authority for its
	# own increment anyway.
	var session_settings := p_session.get_settings() if p_session != null else null
	var manipulation_settings: ManipulationSettings = \
		session_settings.manipulation if session_settings != null else null
	var increment_degrees: float = \
		manipulation_settings.rotate_increment_degrees if manipulation_settings != null else 0.0
	if not is_finite(increment_degrees) or increment_degrees <= 0.0:
		return _pose_rejection(p_command,
			"PlacementRuntime: 2D GRID rotation increment is not configured (expected a positive ManipulationSettings.rotate_increment_degrees)",
			&"missing_increment", {}, requested)
	if _is_on_rotation_lattice(requested, deg_to_rad(increment_degrees)):
		return null
	return _pose_rejection(p_command,
		("PlacementRuntime: 2D GRID commit rotation %s rad is not a multiple of the %s-degree session increment"
			% [str(requested), str(increment_degrees)]),
		&"unsupported_increment", {&"pose_allowed_increment": deg_to_rad(increment_degrees)},
		requested)


## True when [param p_rotation] is an exact multiple of [param p_increment]
## within float tolerance. Angles are compared after wrapping into
## [code][0, increment)[/code], so -90 on a 90 lattice is accepted.
func _is_on_rotation_lattice(p_rotation: float, p_increment: float) -> bool:
	if p_increment <= 0.0:
		return false
	var steps := p_rotation / p_increment
	return is_equal_approx(steps, roundf(steps))


## Builds the typed pose rejection with its discriminating diagnostics.
func _pose_rejection(
	p_command: PlacementCommand,
	p_message: String,
	p_pose_error: StringName,
	p_extra: Dictionary,
	p_requested: float,
) -> PlacementReport:
	var report := _host._failure_report(
		p_message, PlacementEnums.Action.PLACE, p_command.correlation_context,
		PlacementLifecycleResult.REASON_INVALID_DEFINITION)
	var lifecycle := report.get_lifecycle_result() if report != null else null
	if lifecycle != null:
		lifecycle.add_diagnostic(&"pose_error", p_pose_error)
		lifecycle.add_diagnostic(&"pose_requested", p_requested)
		for key: StringName in p_extra:
			lifecycle.add_diagnostic(key, p_extra[key])
	return report


## Typed rejection for a target that does not match the session's mode.
func _wrong_target(p_command: PlacementCommand, p_mode: String, p_want: String) -> PlacementReport:
	return _host._failure_report(
		"PlacementRuntime: %s commit needs a %s target, got %s" % [p_mode, p_want, type_string(typeof(p_command.target))],
		PlacementEnums.Action.PLACE, p_command.correlation_context, PlacementLifecycleResult.REASON_INVALID_DEFINITION)


func _missing(p_command: PlacementCommand, p_message: String) -> PlacementReport:
	return _host._failure_report("PlacementRuntime: " + p_message, PlacementEnums.Action.PLACE,
		p_command.correlation_context, PlacementLifecycleResult.REASON_MISSING_DEPENDENCY)


func _commit_2d_smooth(p_command: PlacementCommand, p_session: PlacementSession) -> PlacementReport:
	if not p_command.target is Vector2:
		return _wrong_target(p_command, "2D SMOOTH", "Vector2 world position")
	var smooth_svc := _host._smooth_placement_service_for_session(p_session)
	if smooth_svc == null:
		return _missing(p_command, "2D SMOOTH service not configured")
	return smooth_svc.try_place(
		p_command.scene_entry, p_command.target as Vector2, p_command.correlation_context,
		p_command.rotation)


## 2D GRID runs the same rule pipeline as a player's confirm: the session
## positioner is seated on the target cell (as the host's drag commit does)
## and [method ObjectPlacementService.try_build] validates and commits at the
## command's pose.
##
## A transaction, not a best-effort cleanup. The command is not asked to
## become the session's selection — [method ObjectPlacementService.try_build]
## receives the entry directly and never reads
## [member PlacementSession.selected_entry], so the old swap-to-entry and
## swap-back existed only to make the session agree with what the service
## already had. They cost seven [signal entry_selected] emissions per three
## commands, each driving UI/HUD rebuilds no player asked for. They are gone.
##
## Order: capture, mutate, then restore in reverse — unconditionally, on
## commit and rejection alike, from a single exit path:
## [codeblock]
## 1. capture the host's active session
## 2. capture whether a preview already existed
## 3. capture the positioner's global position
## 4. activate the command's session (only if it was not already active)
## 5. seat the positioner on the target cell
## 6. try_build at the command's pose
## 7. restore: positioner, then any preview this call created, then the
##    previously active session
## [/codeblock]
## Step 7's session restore matters: without it a command against a
## non-active session left the host's input handler, place machine, brush
## coordinator, drag service, and refund service all rebound to it.
func _commit_2d_grid(p_command: PlacementCommand, p_session: PlacementSession, p_attempt_id: StringName) -> PlacementReport:
	if not p_command.target is Vector2i:
		return _wrong_target(p_command, "2D GRID", "Vector2i cell")
	var targeting: GridTargetingState = p_session.states.targeting if p_session.states != null else null
	var positioner: Node2D = targeting.positioner if targeting != null else null
	var map: TileMapLayer = targeting.target_map if targeting != null else null
	if not is_instance_valid(positioner) or not is_instance_valid(map):
		return _missing(p_command, "2D GRID commit needs the session's GridPositioner2D and target map (use SMOOTH for scene-free placement)")
	var object_service := _host._object_placement_service_for_session(p_session)
	if object_service == null:
		return _missing(p_command, "2D GRID object placement service not configured")
	var previous_active_session := _host.get_session()
	var had_preview := is_instance_valid(object_service.get_preview())
	var previous_position := positioner.global_position
	var activated := previous_active_session != p_session
	if activated:
		_host._activate_session(p_session)
	positioner.global_position = map.to_global(map.map_to_local(p_command.target as Vector2i))
	var report := object_service.try_build(p_command.scene_entry, PlacementEnums.PlacementType.SINGLE,
		p_attempt_id, p_command.correlation_context, p_command.rotation)
	# Reverse-order restore, unconditional.
	positioner.global_position = previous_position
	if not had_preview:
		var preview_now := object_service.get_preview()
		if is_instance_valid(preview_now):
			object_service.clear_preview()
	if activated and previous_active_session != null:
		_host._activate_session(previous_active_session)
	return report


func _commit_3d_smooth(p_command: PlacementCommand, p_session: PlacementSession) -> PlacementReport:
	if not p_command.target is Vector3:
		return _wrong_target(p_command, "3D SMOOTH", "Vector3 world position")
	var smooth_svc := _host._smooth_placement_service_3d_for_session(p_session)
	if smooth_svc == null:
		return _missing(p_command, "3D SMOOTH service not configured")
	return smooth_svc.try_place(
		p_command.scene_entry, p_command.target as Vector3, p_command.correlation_context,
		p_command.rotation)


## 3D GRID commits the command's entry (not whatever the player has selected)
## on the target cell as the command's session, at the command's pose.
##
## A transaction over the shared 3D service's per-session preview slots, not a
## selection swap. [method ObjectPlacementService3D.set_active_entry]
## hard-resets the yaw steps and frees the ghost on every call, so swapping the
## entry in and back destroys a parked rotated preview (measured 2 quarter
## turns to 0 across one command). Saving only the selected entry — the old
## behavior — is exactly that bug. [code]previous_slot[/code] therefore
## snapshots the whole slot, and
## [code]use_session[/code] parks the outgoing session itself, so both the
## incoming session's state and the outgoing one are owed back.
##
## Order: capture, mutate, restore in reverse, unconditionally:
## [codeblock]
## 1. capture the outgoing session id and its full slot
## 2. use_session(command session)  — parks the outgoing slot internally
## 3. capture the command session's slot, which we owe back
## 4. set the command entry (only when it differs)
## 5. try_place_report at the command's pose
## 6. restore the command session's slot
## 7. use_session(outgoing) and restore its slot
## [/codeblock]
## Steps 6 and 7 are the same tail on rejection: try_place_report mutates no
## session state beyond what step 4 set, so this fully unwinds.
func _commit_3d_grid(p_command: PlacementCommand, p_session: PlacementSession) -> PlacementReport:
	if not p_command.target is Vector3i:
		return _wrong_target(p_command, "3D GRID", "Vector3i cell")
	var grid_svc := _host._object_placement_service_3d as ObjectPlacementService3D
	if grid_svc == null:
		return _missing(p_command, "3D GRID object placement service not configured")
	var previous_session := grid_svc.get_session_id()
	var previous_slot := grid_svc.capture_preview_slot()
	grid_svc.use_session(_host._session_id_for(p_session))
	var command_slot := grid_svc.capture_preview_slot()
	if command_slot.entry != p_command.scene_entry:
		grid_svc.set_active_entry(p_command.scene_entry)
	var report := grid_svc.try_place_report(
		p_command.target as Vector3i, p_command.correlation_context, p_command.rotation)
	# Reverse-order restore, unconditional.
	grid_svc.restore_preview_slot(command_slot)
	grid_svc.use_session(previous_session)
	grid_svc.restore_preview_slot(previous_slot)
	return report


## Cancels a pending placement attempt for the resolved session. Produces a
## terminalized CANCELLED lifecycle result (the canonical "no-op terminal
## event": nothing is committed, occupancy is untouched).
##
## Scoped to that one session (#1452). The session's preview, carry and
## gesture state are retired so a subsequent commit starts clean, and nothing
## else is touched: sibling sessions keep their previews, committed world
## records survive, and BOTH shared smooth occupancy projections are left
## intact — cancelling A must never be observable in B's view of the world.
## Full-world clearing belongs to disposal and world reset, and is reached
## only through [method GridPlacementHost._clear_all_smooth_services].
##
## Dispatched on the session's dimension, so a 2D cancel never reaches the 3D
## GRID projection and a 3D cancel never reaches a 2D object service. No
## matching pending action is a truthful no-op, still reported as the terminal
## CANCELLED event: no reset happens, so none is reported.
func _execute_cancel(p_command: PlacementCommand) -> HostDispatchResult:
	var session := _resolve_session(p_command)
	if session == null:
		return HostDispatchResult.from_report(_host._failure_report(
			"PlacementRuntime: no session for cancel", PlacementEnums.Action.PLACE,
			p_command.correlation_context, PlacementLifecycleResult.REASON_MISSING_DEPENDENCY))
	_cancel_pending_action(session)
	var report := PlacementReport.new(null, null, null, PlacementEnums.Action.PLACE)
	var lifecycle := PlacementLifecycleResult.new(
		PlacementLifecycleResult.OP_CANCEL,
		_host.get_lifecycle_allocator().reserve_attempt_id(),
		p_command.correlation_context.duplicate(true))
	lifecycle.set_identity(
		_host.get_lifecycle_allocator().reserve_reservation_id(),
		&"",
		_host.get_placement_world_id(),
		_host._session_id_for(session))
	lifecycle.cancel()
	report.set_lifecycle_result(lifecycle)
	return HostDispatchResult.from_report(report)


## Retires ONLY [param p_session]'s pending placement action: its preview, its
## carry state and its in-flight gestures. Every other session, every committed
## world record, and both shared smooth occupancy projections are left exactly
## as they were.
##
## Per dimension, because the two dimensions own disjoint pending state: a 2D
## session's pending object preview lives on the 2D ObjectPlacementService,
## while a 3D session's lives in the shared ObjectPlacementService3D's slot for
## that session id. The smooth ghost is cleared on whichever dimension service
## the session owns, via the coordinator's session-scoped
## [method SmoothPlacementCoordinator.clear_previews] — which frees the ghost
## WITHOUT retiring the session's cached services and WITHOUT touching the
## shared occupancy registries or the GRID->SMOOTH bridge bookkeeping. That
## bookkeeping indexes providers already committed to the world, not the
## pending attempt, so it must survive.
##
## Idempotent by construction: with no pending preview, carry or gesture there
## is simply nothing to retire, which is the truthful no-op the caller reports
## as CANCELLED.
func _cancel_pending_action(p_session: PlacementSession) -> void:
	if p_session == null:
		return
	# In-flight gestures first: a stroke abandoned by the cancel must never
	# commit afterwards. Scoped to this session's brush state and drag data, so
	# a sibling session's live stroke is untouched.
	var brush := _host.get_brush_state_for_session(p_session)
	if brush != null:
		brush.cancel_all()
	var drags := _host.get_drag_service()
	if drags != null and drags.is_dragging() and drags.drag_data != null \
			and p_session.states != null \
			and drags.drag_data.targeting_state == p_session.states.targeting:
		drags.stop_drag()
	# Session-correct carry cancel. The shared manipulation service acts on
	# swapped states, so it must be pointed at this session for the cancel and
	# handed back the active binding afterwards; cancelling through the active
	# binding would kill the wrong session's carry in split-screen.
	_cancel_carry_for_session(p_session)
	# The pending ghost on this session's dimension only.
	if _host._is_3d_session(p_session):
		var grid_svc := _host._object_placement_service_3d
		if grid_svc != null:
			grid_svc.clear_session_preview(_host._session_id_for(p_session))
	else:
		var object_svc := _host._object_placement_service_for_session(p_session)
		if object_svc != null:
			object_svc.clear_preview()
	_host.get_smooth_coordinator().clear_previews(p_session)


## Cancels [param p_session]'s pending carry (a MOVE whose object is picked
## up). A no-op when the session has no live manipulation, or when the
## manipulation is not a carry — the direct field clear is the same retirement
## the session-aware branch performs, just without a service to route through.
func _cancel_carry_for_session(p_session: PlacementSession) -> void:
	if p_session.states == null or p_session.states.manipulation == null:
		return
	var data: ManipulationData = p_session.states.manipulation.data
	if data == null:
		return
	var svc := _host.get_manipulation_service()
	if data.action != PlacementEnums.Action.MOVE or svc == null:
		p_session.states.manipulation.data = null
		p_session.states.manipulation.active_target_node = null
		return
	var restore := _host.get_session()
	svc.set_states(p_session.get_states())
	svc.cancel()
	if restore != null and restore.get_states() != null:
		svc.set_states(restore.get_states())


## Removes a previously committed placement by its stable instance ID.
## Uses the world registry's authoritative unregister — atomic: on failure
## the registry is untouched and no inventory is consumed/refunded.
func _execute_remove(p_command: PlacementCommand) -> HostDispatchResult:
	var session := _resolve_session(p_command)
	var registry := _host.get_placement_world_registry_3d()
	var existed := registry.unregister(p_command._placed_instance_id)
	var report := PlacementReport.new(null, null, null, PlacementEnums.Action.DEMOLISH)
	var lifecycle := PlacementLifecycleResult.new(
		PlacementLifecycleResult.OP_REMOVE,
		_host.get_lifecycle_allocator().reserve_attempt_id(),
		p_command.correlation_context.duplicate(true))
	lifecycle.set_identity(
		_host.get_lifecycle_allocator().reserve_reservation_id(),
		p_command._placed_instance_id,
		_host.get_placement_world_id(),
		_host._session_id_for(session))
	lifecycle.placed_instance_id = p_command._placed_instance_id
	if existed:
		lifecycle.terminalize(PlacementLifecycleResult.OUTCOME_REMOVED)
		report.set_lifecycle_result(lifecycle)
	else:
		lifecycle.reject(PlacementLifecycleResult.REASON_MISSING_INSTANCE)
		report.set_lifecycle_result(lifecycle)
	return HostDispatchResult.from_report(report)
