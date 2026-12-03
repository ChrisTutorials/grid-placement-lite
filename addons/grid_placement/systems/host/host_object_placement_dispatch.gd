## Host object-placement dispatch: preconditions, coordinate-mode routing, and
## the attempt-id lifetime around the build.
##
## Extracted from GridPlacementHost (#1472). [method GridPlacementHost.
## _dispatch_object_placement] was a 67-line ladder over five missing-
## dependency guards plus a SMOOTH/GRID split; those are one cohesive unit
## that reads session state and nothing else, so they move together with the
## ordering that makes them observable.
##
## The collaborator holds no session state and reaches no host private: the
## acting session, the missing-dependency reporter, the smooth and GRID
## placement entry points, and the attempt-id minter are all passed in as
## arguments and closures by the host.
##
## Contracts preserved from the original ladder, in order:
##   1. The five guards are evaluated in their original order (session,
##      placement state, selected scene_entry, owner, placed parent) and each
##      one returns immediately after reporting, so the reported dependency
##      is the first missing one and never a later one.
##   2. The attempt id is minted ONCE, before the ladder runs, and threaded
##      into every lane (SMOOTH, 3D GRID, 2D GRID). The report, the bus
##      emission, the telemetry envelopes and the console therefore agree on
##      one id per placement, and the id is the correlation key for the log
##      lines the attempt emits.
##   3. The GRID branch passes the attempt id into the build, so the report's
##      own lifecycle carries identity through the result signal rather than
##      only after the host wraps it.
extends RefCounted

## Object placement always reports under PLACE, regardless of the missing
## dependency. Kept as a constant so the five guards cannot drift apart.
const _ACTION: int = PlacementEnums.Action.PLACE


## Reports a missing dependency and is expected to terminate the dispatch.
## Signature: (PlacementSession, StringName, String, int) -> void.
var _fail_missing_dep: Callable

## Dispatches a SMOOTH-coordinate-mode placement. Signature:
## (PlacementSession, StringName) -> PlacementReport. The attempt id is
## threaded in, so the smooth service uses the id this lane minted.
var _dispatch_smooth_placement: Callable

## Returns the host-owned [ObjectPlacementService] for a session. Signature:
## (PlacementSession) -> ObjectPlacementService.
var _resolve_object_service: Callable
## Resolves the host's 3D object service for a 3D session. Injected as a
## Callable so this bridge stays scene-free; an invalid Callable means the host
## owns no 3D service and the 2D ladder runs unchanged.
var _resolve_object_service_3d: Callable = Callable()
## The grid cell a 3D object click resolves to, for the same reason.
var _target_cell_3d: Callable = Callable()

## Mints the plugin-owned attempt id. Signature: () -> StringName.
var _allocate_attempt_id: Callable

## True when a placement owner and its owner root are live. Signature:
## (PlacementSession) -> bool.
var _owner_is_present: Callable


func _init(
	p_fail_missing_dep: Callable,
	p_dispatch_smooth_placement: Callable,
	p_resolve_object_service: Callable,
	p_allocate_attempt_id: Callable,
	p_owner_is_present: Callable,
	p_resolve_object_service_3d: Callable = Callable(),
	p_target_cell_3d: Callable = Callable(),
) -> void:
	_fail_missing_dep = p_fail_missing_dep
	_dispatch_smooth_placement = p_dispatch_smooth_placement
	_resolve_object_service = p_resolve_object_service
	_allocate_attempt_id = p_allocate_attempt_id
	_owner_is_present = p_owner_is_present
	_resolve_object_service_3d = p_resolve_object_service_3d
	_target_cell_3d = p_target_cell_3d


## Runs the placement ladder for [param p_session]. Returns the
## [HostDispatchResult] the host should publish, or null when a missing
## dependency already reported and published one itself.
func dispatch(
	p_session: PlacementSession,
	p_build_type: int,
) -> HostDispatchResult:
	if not _preconditions_met(p_session):
		return null
	if p_session.placement_coordinate_mode == PlacementEnums.PlacementCoordinateMode.SMOOTH:
		# The SMOOTH lane mints its attempt id here and threads it into the
		# smooth service, so the report, the bus emission and every log line
		# the attempt emits carry one id.
		var smooth_attempt_id: StringName = _allocate_attempt_id.call()
		PlacementLogger.push_context({"attempt_id": String(smooth_attempt_id)})
		var smooth_report: PlacementReport = _dispatch_smooth_placement.call(p_session, smooth_attempt_id)
		# The smooth path commits without a build signal, so the action log and
		# every other listener would never hear about a smooth placement.
		var smooth_entry := p_session.selected_entry
		p_session.states.building.action_performed.emit(
			PlacementActionData.build_object_action(
				smooth_entry, smooth_report, p_build_type, smooth_entry,
				StringName(), PlacementActionData.INVALID_CELL, 0))
		PlacementLogger.pop_context()
		return HostDispatchResult.from_report(smooth_report, smooth_attempt_id)

	# 3D lane: the host mints the attempt id and threads it into the service,
	# so the report, the bus, the telemetry envelopes and the console agree on
	# one id per placement.
	if _resolve_object_service_3d.is_valid():
		var service_3d: ObjectPlacementService3D = _resolve_object_service_3d.call(p_session)
		if service_3d != null:
			var attempt_id: StringName = _allocate_attempt_id.call()
			return _dispatch_3d(p_session, p_build_type, service_3d, attempt_id)

	# Host-owned service; no scene node required.
	var object_service: ObjectPlacementService = _resolve_object_service.call(p_session)
	if object_service == null:
		_fail_missing_dep.call(
			p_session,
			HostDependencyHealth.MISSING_DEP_OBJECT_SERVICE,
			"No ObjectPlacementService available for host object placement.",
			_ACTION)
		return null
	# The plugin attempt id is minted before the service runs, so the report's
	# lifecycle carries identity through the result signal, not only after
	# the host wraps it.
	var attempt_id: StringName = _allocate_attempt_id.call()
	return _dispatch_2d(p_session, p_build_type, object_service, attempt_id)


## The 3D GRID lane, run under the attempt's correlation context.
func _dispatch_3d(
	p_session: PlacementSession,
	p_build_type: int,
	p_service: ObjectPlacementService3D,
	p_attempt_id: StringName,
) -> HostDispatchResult:
	PlacementLogger.push_context({"attempt_id": String(p_attempt_id)})
	var cell: Vector3i = (_target_cell_3d.call(p_session)
		if _target_cell_3d.is_valid() else Vector3i.ZERO)
	var entry := p_session.selected_entry
	var report := p_service.try_place_report(cell, {}, null, p_attempt_id)
	# The 3D service does not go through the 2D build orchestrator, so the placer
	# evidence is stamped here: one report shape for every lane.
	report.placer_root = p_session.get_placer_root()
	var result := HostDispatchResult.from_report(report, p_attempt_id)
	p_session.states.building.action_performed.emit(PlacementActionData.build_object_action(
		entry, report, p_build_type, entry,
		StringName(), PlacementActionData.INVALID_CELL, 0))
	PlacementLogger.pop_context()
	return result


## The 2D GRID lane, run under the attempt's correlation context.
func _dispatch_2d(
	p_session: PlacementSession,
	p_build_type: int,
	p_service: ObjectPlacementService,
	p_attempt_id: StringName,
) -> HostDispatchResult:
	PlacementLogger.push_context({"attempt_id": String(p_attempt_id)})
	var report: PlacementReport = p_service.try_build(
		p_session.selected_entry,
		p_build_type,
		p_attempt_id,
	)
	var result := HostDispatchResult.from_report(report, p_attempt_id)
	PlacementLogger.pop_context()
	return result


## Evaluates the five preconditions in their contract order, reporting and
## returning false at the first missing dependency.
func _preconditions_met(p_session: PlacementSession) -> bool:
	if p_session == null or p_session.states == null:
		return _report(
			p_session, HostDependencyHealth.MISSING_DEP_SESSION,
			"No active PlacementSession available for host object placement.")
	var building := p_session.states.building
	if building == null:
		return _report(
			p_session, HostDependencyHealth.MISSING_DEP_PLACEMENT_STATE,
			"No PlacementState available for host object placement.")
	if p_session.selected_entry == null:
		return _report(
			p_session, HostDependencyHealth.MISSING_DEP_SELECTED_ENTRY,
			"Select an object to place first.")
	if not bool(_owner_is_present.call(p_session)):
		return _report(
			p_session, HostDependencyHealth.MISSING_DEP_OWNER,
			HostDependencyHealth.missing_placer_message(p_session.placer_requirement()))
	if not is_instance_valid(building.placed_parent):
		return _report(
			p_session, HostDependencyHealth.MISSING_DEP_PLACED_PARENT,
			"No placed parent available for host object placement.")
	return true


## Reports one missing dependency; always false so a guard reads as
## `return _report(...)`.
func _report(
	p_session: PlacementSession,
	p_dep_kind: StringName,
	p_message: String,
) -> bool:
	_fail_missing_dep.call(p_session, p_dep_kind, p_message, _ACTION)
	return false
