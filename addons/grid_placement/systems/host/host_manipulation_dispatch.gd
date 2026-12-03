## Host manipulation dispatch: MOVE/DEMOLISH confirm, rotate/flip input,
## and the object demolish box (press-drag-release multi-demolish).
##
## Extracted from GridPlacementHost to keep the host under its architecture
## ceiling. Owns no session state: every domain read/write goes through the
## host reference so the host stays the single input facade. The only
## member besides the host is the cached marquee Control, parented to the
## host and purely presentational.
extends RefCounted

const DemolishBoxMarquee = preload("res://addons/grid_placement/systems/host/demolish_box_marquee.gd")

## Marquee slop: a release this small (both axes, viewport pixels) counts
## as a click, not a box. The intent resolver owns the threshold (it is the
## one that decides click from drag); this is the same value.
const DEMOLISH_BOX_CLICK_SLOP_PX := PlacementInputHandler.DEMOLISH_BOX_CLICK_SLOP_PX

## Owning host (typed; GridPlacementHost is a global class, so the
## preload/class_name cycle resolves).
var _host: GridPlacementHost

var _demolish_marquee: DemolishBoxMarquee = null
## Canvas layer the marquee draws in, so it stays in viewport pixels.
const DEMOLISH_MARQUEE_LAYER := &"DemolishMarqueeLayer"
var _box_highlight_live: bool = false
var _last_box_highlight_rect: Rect2 = Rect2()
## 2D victims currently tinted by the box (CanvasItems, not roots: the hover
## highlighter already tints a CanvasItem, and both must agree on one node).
var _box_tinted_2d: Array[CanvasItem] = []


func _init(p_host: GridPlacementHost) -> void:
	_host = p_host


func confirm() -> void:
	var session := _host._current_session()
	if session == null or session.states == null:
		_host._fail_missing_dep(
			session,
			HostDependencyHealth.MISSING_DEP_SESSION,
			"No active PlacementSession available for host manipulation.",
			PlacementEnums.Action.MOVE)
		return
	var manipulation := session.states.manipulation
	if manipulation == null:
		_host._fail_missing_dep(
			session,
			HostDependencyHealth.MISSING_DEP_MANIPULATION,
			"No ManipulationState available for host manipulation.",
			PlacementEnums.Action.MOVE)
		return
	var mode: int = session.states.mode.current if session.states.mode else PlacementEnums.Mode.OFF
	# Click-time acquisition: hover targeting never arms the manipulation
	# state, so a confirm with no active target resolves from hover — 2D
	# physics targeting, or the 3D cell-column root under the positioner.
	if manipulation.data == null and manipulation.active_manipulatable == null:
		_acquire_manipulation_target(session)
	_reset_terminal_manipulation(session)
	var manip_data: ManipulationData = manipulation.data
	# Plugin-owned identity for this dispatch; consumer correlation (for
	# example a game entity id) rides alongside on the manipulation data.
	var attempt_id: StringName = _host._allocate_attempt_id()
	var correlation: Dictionary = manip_data.correlation_context if manip_data != null else {}
	match mode:
		PlacementEnums.Mode.MOVE:
			_confirm_move(session, attempt_id, correlation)
		PlacementEnums.Mode.DEMOLISH:
			_confirm_demolish(session, attempt_id, correlation)
		_:
			# Loud failure, never a stale result: a manipulation confirm outside
			# MOVE/DEMOLISH is a caller bug (the input layer only emits
			# CONFIRM_MANIPULATION in those modes). Report it instead of leaving
			# the previous dispatch's result standing as a fake success.
			_host._last_dispatch_result = HostDispatchResult.from_report(
				_host._failure_report(
					"Host manipulation confirm requires MOVE or DEMOLISH mode.",
					PlacementEnums.Action.MOVE
				),
				attempt_id,
				correlation)


## Terminal data is not an in-flight manipulation: a finished, canceled,
## or failed action must never block the next click (or repeat on it).
## Resets to a clean slate and acquires fresh from this click instead of
## requiring a mode toggle to recover.
func _reset_terminal_manipulation(p_session: PlacementSession) -> void:
	var manipulation := p_session.states.manipulation
	var data := manipulation.data
	if data == null or not (data.status == PlacementEnums.Status.FINISHED
			or data.status == PlacementEnums.Status.CANCELED
			or data.status == PlacementEnums.Status.FAILED):
		return
	# Release a rejected carry's ghost before dropping the reference:
	# try_placement leaves it parented on rule/veto/endpoint rejection
	# (service-level retry re-aims it), but dispatch never retries —
	# the next click acquires fresh, orphaning the ghost. MOVE only:
	# demolish data targets the live node, never a copy.
	if data.action == PlacementEnums.Action.MOVE:
		data.cleanup_manipulation_objects()
	manipulation.data = null
	manipulation.active_manipulatable = null
	manipulation.active_target_node = null
	_acquire_manipulation_target(p_session)


## MOVE confirm: grabs the hovered target, or drops the carried one.
func _confirm_move(p_session: PlacementSession, p_attempt_id: StringName, p_correlation: Dictionary) -> void:
	if not (_host._group and _host._group.manipulation_service):
		_host._fail_missing_dep(
			p_session,
			HostDependencyHealth.MISSING_DEP_MANIPULATION_SERVICE,
			"No ManipulationService2D available for host move confirmation.",
			PlacementEnums.Action.MOVE)
		return
	var manipulation := p_session.states.manipulation
	var manip_data := manipulation.data
	if manip_data != null and manip_data.action == PlacementEnums.Action.MOVE:
		_drop_move(p_session, manip_data, p_attempt_id, p_correlation)
	elif manip_data == null and manipulation.active_manipulatable != null:
		var grab_data: ManipulationData = _host._group.manipulation_service.try_move(
			manipulation.active_manipulatable.root)
		_host.begin_move_ground_carry(grab_data)
		_host._last_dispatch_result = HostDispatchResult.from_manipulation_data(
			grab_data,
			p_attempt_id,
			p_correlation)
	else:
		_fail_unmanipulable(
			p_session, PlacementEnums.Action.MOVE, "Nothing to move here.")


## DEMOLISH confirm on the hovered target. Projection cleanup for both
## dimensions is performed by the shared world-record callback before
## queue_free, so nothing is unregistered a second time here.
func _confirm_demolish(p_session: PlacementSession, p_attempt_id: StringName, p_correlation: Dictionary) -> void:
	if not (_host._group and _host._group.manipulation_service):
		_host._fail_missing_dep(
			p_session,
			HostDependencyHealth.MISSING_DEP_MANIPULATION_SERVICE,
			"No ManipulationService2D available for host demolish confirmation.",
			PlacementEnums.Action.DEMOLISH)
		return
	var manipulation := p_session.states.manipulation
	if manipulation.data != null or manipulation.active_manipulatable == null:
		_fail_unmanipulable(
			p_session, PlacementEnums.Action.DEMOLISH, "Nothing to demolish here.")
		return
	_host._last_dispatch_result = HostDispatchResult.from_manipulation_data(
		_host._group.manipulation_service.try_demolish(manipulation.active_manipulatable),
		p_attempt_id,
		p_correlation)


## Reports a confirm that found no manipulable, naming which of the two causes
## it was: nothing at the target ([param p_nothing_message], the player aimed at
## empty space) or a piece standing there with no [Manipulatable] component
## (an authoring gap in the piece's own scene). The second case used to report
## the first one's kind, which sent every reader into the aiming code.
func _fail_unmanipulable(
	p_session: PlacementSession, p_action: PlacementEnums.Action, p_nothing_message: String
) -> void:
	var piece := _target_without_manipulatable(p_session)
	if piece == null:
		_host._fail_missing_dep(
			p_session,
			HostDependencyHealth.MISSING_DEP_MANIPULATION_TARGET,
			p_nothing_message,
			p_action)
		return
	_host._fail_missing_dep(
		p_session,
		HostDependencyHealth.MISSING_DEP_TARGET_NOT_MANIPULABLE,
		_not_manipulable_message(piece, p_action),
		p_action)


## The piece standing at the confirm's target when it carries no
## [Manipulatable], else null. Resolves the target the same way acquisition
## does, so the two cannot disagree about what was aimed at.
func _target_without_manipulatable(p_session: PlacementSession) -> Node:
	var targeting: GridTargetingState = p_session.states.targeting if p_session.states else null
	if targeting == null:
		return null
	var target: Node = null
	if _host._is_3d_session(p_session):
		# A sky click aimed at nothing; it has no piece to name.
		if targeting.last_click_missed_3d:
			return null
		target = _host._resolve_3d_root_at_cell(p_session, _host.get_positioner_cell_3d())
	else:
		target = targeting.target
	if target == null or PlacementSearchUtils.find_first(target, Manipulatable) != null:
		return null
	return target


## Player-facing line for a piece that cannot be acted on. Reuses the
## manipulation settings' own sentence so a scene with no component and a scene
## with the operation switched off read the same to the player. The catalog
## name wins over the node name, exactly like the move failures.
func _not_manipulable_message(p_node: Node, p_action: PlacementEnums.Action) -> String:
	var settings := _host._get_manipulation_settings()
	var template := ""
	if settings != null:
		template = settings.failed_not_demolishable if p_action == PlacementEnums.Action.DEMOLISH \
			else settings.failed_to_start_move
	if String(template).is_empty():
		return "That piece is not manipulable."
	var entry: ScenePlacementEntry = _host._smooth_entry_for_node(p_node)
	var piece_name := PlacementObjectUtils.get_display_name(p_node)
	if entry != null and not String(entry.display_name).is_empty():
		piece_name = String(entry.display_name)
	return String(template) % piece_name


## Records a failed MOVE drop and cancels the carry. Wiring faults only: a
## refused *seat* keeps the carry (see [method _refuse_move_drop]).
func _fail_move_drop(p_message: String) -> void:
	_host._last_dispatch_result = HostDispatchResult.from_report(
		_host._failure_report(p_message, PlacementEnums.Action.MOVE))
	_host._group.manipulation_service.cancel()


## Records a refused MOVE seat and keeps the carry in flight, so the ghost and
## its indicators stay under the cursor and the next click retries the drop.
## Terminalising the carry instead is what destroyed the preview on an invalid
## seat: the next click read the failed data as disposed, freed the ghost, and
## re-grabbed from the unmoved source — which was no longer under the cursor.
func _refuse_move_drop(
	p_session: PlacementSession,
	p_data: ManipulationData,
	p_message: String,
	p_results: ValidationResults = null,
) -> void:
	_host._last_dispatch_result = HostDispatchResult.from_report(
		_host._failure_report(p_message, PlacementEnums.Action.MOVE))
	_announce_refused_move(p_session, p_data, p_message, p_results)


## Announces a refused MOVE attempt on the manipulation channel without
## touching the in-flight data's status. Same throwaway-data shape
## [HostDispatchFailureAnnouncer] uses for denials, so the log still names the
## reason and the carry keeps its STARTED lifecycle.
func _announce_refused_move(
	p_session: PlacementSession,
	p_data: ManipulationData,
	p_message: String,
	p_results: ValidationResults = null,
) -> void:
	var manipulation: ManipulationState \
		= p_session.states.manipulation if p_session != null and p_session.states != null else null
	if manipulation == null or p_data == null:
		return
	var refused := ManipulationData.new(
		manipulation.get_manipulator(), p_data.source, null, PlacementEnums.Action.MOVE)
	refused.message = p_message
	refused.results = p_results
	refused.status = PlacementEnums.Status.FAILED
	manipulation.action_performed.emit(refused)


## Records a failed MOVE projection update after the drop succeeded.
func _fail_move_projection(p_message: String) -> void:
	var pending := _host.get_last_dispatch_result().get_lifecycle_result()
	_host._last_dispatch_result_value = HostDispatchResult.from_report(
		_host._failure_report(p_message, PlacementEnums.Action.MOVE),
		pending.attempt_id, pending.correlation_context)


## Player-facing move failure: names the piece and the blocking reason in
## builder language. [param p_reason] is a bare clause ("that space is
## already taken"); the frame carries the action. The catalog entry names
## the piece when available (the name the player placed); otherwise the
## node display name fills in.
static func _move_failure_message(
	p_node: Node, p_reason: String, p_entry: ScenePlacementEntry = null
) -> String:
	var name := PlacementObjectUtils.get_display_name(p_node)
	if p_entry != null and not String(p_entry.display_name).is_empty():
		name = String(p_entry.display_name)
	return "Couldn't move %s: %s." % [name, p_reason]


## Player-facing failure for a 3D GRID drop: the reason renders from the
## service's last drop verdict, falling back to the generic clause when no
## verdict is available (never a bare pass/fail). A record that vanished
## mid-carry reports "removed" — the verdict can't know the pre-state.
func _grid_move_failure_message(p_node: Node3D, p_record: PlacementWorldRecord) -> String:
	var entry: ScenePlacementEntry = _host._smooth_entry_for_node(p_node)
	if _record_vanished_mid_carry(p_node, p_record):
		return _move_failure_message(p_node, "it was removed", entry)
	var verdict: PlacementValidation3D.Result = null
	if _host._object_placement_service_3d != null:
		verdict = _host._object_placement_service_3d.get_last_move_drop_result()
	return _move_failure_message(
		p_node, PlacementValidation3D.player_move_failure(verdict, entry), entry)


## Player-facing failure when a projection commit fails without a validator
## verdict (2D and 3D SMOOTH services expose no reasons): names the piece; a
## record that vanished mid-carry reports "removed", anything else the
## generic clause.
func _projection_failure_message(
	p_node: Node, p_record: PlacementWorldRecord, p_entry: ScenePlacementEntry
) -> String:
	if _record_vanished_mid_carry(p_node, p_record):
		return _move_failure_message(p_node, "it was removed", p_entry)
	return _move_failure_message(p_node, "it can't go there", p_entry)


## True when the drop carried a live record reference that its registry no
## longer holds: the record died mid-carry (external unregister, restore
## swap), so "removed" — not the drop verdict — is the honest reason.
func _record_vanished_mid_carry(p_node: Node, p_record: PlacementWorldRecord) -> bool:
	if p_record == null:
		return false
	if p_node is Node3D:
		if _host._placement_world_registry_3d == null:
			return false
		return _host._placement_world_registry_3d.get_record_for_root(p_node as Node3D) == null
	if p_node is Node2D:
		var registry := _host.get_placement_world_registry()
		if registry == null:
			return false
		return registry.get_record_for_root(p_node as Node2D) == null
	return false


## Drops a carried object: pre-validates the target, runs the move rules,
## then advances the projection owner the shared world record selects.
func _drop_move(
	p_session: PlacementSession,
	p_data: ManipulationData,
	p_attempt_id: StringName,
	p_correlation: Dictionary,
) -> void:
	var moved_node: Node = p_data.source.root if p_data.source else null
	var moved_entry: ScenePlacementEntry = _host._smooth_entry_for_node(moved_node)
	var record_2d: PlacementWorldRecord = _host.get_placement_world_registry().get_record_for_root(
		moved_node as Node2D) if moved_node is Node2D else null
	var record_3d: PlacementWorldRecord = _host._placement_world_registry_3d.get_record_for_root(
		moved_node as Node3D) if moved_node is Node3D and _host._placement_world_registry_3d != null else null
	if record_3d != null \
		and record_3d.coordinate_mode == PlacementWorldRecord.CoordinateMode.GRID \
		and _host._object_placement_service_3d == null:
		_fail_move_drop("GRID move: projection service not configured")
		return
	var old_transform_2d := (moved_node as Node2D).global_transform if moved_node is Node2D else Transform2D.IDENTITY
	var old_transform_3d := (moved_node as Node3D).global_transform if moved_node is Node3D else Transform3D.IDENTITY
	# Pre-validate the move target against the smooth occupancy registry so a
	# move cannot land inside occupied space (review gap).
	if _host._smooth_move_blocked(p_data):
		_refuse_move_drop(p_session, p_data,
			_move_failure_message(moved_node, "that space is already taken", moved_entry))
		return
	if not _host._grid_move_grounded(p_data):
		_refuse_move_drop(p_session, p_data,
			_move_failure_message(moved_node, "it needs solid ground underneath", moved_entry))
		return
	var move_results: ValidationResults = _host._group.manipulation_service.try_placement(p_data)
	# Provisional outcome: the property setter publishes a terminal lifecycle.
	# Keep it silent until BOTH transform and projection owners have committed.
	_host._last_dispatch_result_value = HostDispatchResult.from_validation_results(
		move_results,
		p_attempt_id,
		p_correlation,
		p_data.vetoed)
	if not _host._last_dispatch_result.is_successful:
		# The seat was refused (rule validation): report it and keep carrying.
		# The service has already left the data's lifecycle alone for exactly
		# this reason, so the ghost is still parented and the player can try
		# another seat without picking the object up again.
		_host._last_dispatch_result = _host._last_dispatch_result_value
		# A veto or a vanished endpoint already terminalised the carry, and
		# its status write emitted the one terminal event: announcing a
		# refusal on top would log CANCELED then FAILED for one click.
		if p_data.status == PlacementEnums.Status.STARTED:
			_announce_refused_move(p_session, p_data, p_data.message, move_results)
		else:
			_finalize_move(p_session, p_data)
		return
	# On a successful move, update exactly the projection owner selected by
	# the shared record. GRID and SMOOTH must not cross-call each other's
	# adapter.
	if moved_node is Node2D:
		_advance_move_projection_2d(p_session, moved_node as Node2D, moved_entry, record_2d, old_transform_2d)
	elif moved_node is Node3D:
		_advance_move_projection_3d(p_session, moved_node as Node3D, moved_entry, record_3d, old_transform_3d)
	_host._last_dispatch_result = _host._last_dispatch_result_value
	_finalize_move(p_session, p_data)


func _advance_move_projection_2d(
	p_session: PlacementSession,
	p_node: Node2D,
	p_entry: ScenePlacementEntry,
	p_record: PlacementWorldRecord,
	p_old_transform: Transform2D,
) -> void:
	if p_entry == null or p_record == null:
		return
	match p_record.coordinate_mode:
		PlacementWorldRecord.CoordinateMode.SMOOTH:
			var smooth_2d := _host._smooth_placement_service_for_session(p_session)
			if smooth_2d == null or not smooth_2d.update_placed_node(
				p_node, p_node.global_position, p_entry.footprint_2d, p_node.global_rotation):
				p_node.global_transform = p_old_transform
				_fail_move_projection(_projection_failure_message(p_node, p_record, p_entry))
		PlacementWorldRecord.CoordinateMode.GRID:
			# 2D GRID movement has no separate occupancy registry, but the
			# shared record still must advance transactionally.
			var grid_2d := _host._object_placement_service_for_session(p_session)
			if grid_2d == null or not grid_2d.update_placed_node(p_node, p_entry):
				p_node.global_transform = p_old_transform
				_fail_move_projection(_projection_failure_message(p_node, p_record, p_entry))


## 3D committed movement updates the projection owner selected by the shared
## record. GRID must never be routed through SMOOTH occupancy.
func _advance_move_projection_3d(
	p_session: PlacementSession,
	p_node: Node3D,
	p_entry: ScenePlacementEntry,
	p_record: PlacementWorldRecord,
	p_old_transform: Transform3D,
) -> void:
	if p_record == null:
		if _host._placement_world_registry_3d != null:
			# The record died mid-carry (external unregister, restore swap):
			# no projection can advance, so the drop must fail instead of
			# stranding a record-less ghost at the target.
			p_node.global_transform = p_old_transform
			_fail_move_projection(_move_failure_message(p_node, "it was removed", p_entry))
		return
	var projections_updated := false
	if p_record.coordinate_mode == PlacementWorldRecord.CoordinateMode.GRID:
		if _host._object_placement_service_3d.update_placed_node(p_node):
			projections_updated = true
		else:
			p_node.global_transform = p_old_transform
			_fail_move_projection(_grid_move_failure_message(p_node, p_record))
			return
	elif p_entry != null and _host._smooth_coordinator_or_create().occupancy_registry_3d() != null:
		var smooth_3d := _host._smooth_placement_service_3d_for_session(p_session)
		if smooth_3d != null:
			projections_updated = smooth_3d.update_placed_node(
				p_node, p_node.global_position, p_entry.footprint_3d_world, p_node.global_rotation.y)
			if not projections_updated:
				# Same named-refusal contract as the GRID branch: a provider
				# that hosts attached items says so, not "projection failed".
				var refusal := smooth_3d.get_last_move_refusal()
				if not refusal.is_empty():
					p_node.global_transform = p_old_transform
					_fail_move_projection(refusal)
					return
	if not projections_updated:
		p_node.global_transform = p_old_transform
		_fail_move_projection(_projection_failure_message(p_node, p_record, p_entry))


## The service retires the carry without announcing success. Publish the
## terminal event after the host projection and world record have committed.
func _finalize_move(p_session: PlacementSession, p_move: ManipulationData) -> void:
	var manipulation: ManipulationState = p_session.states.manipulation
	if _host._last_dispatch_result.is_successful:
		manipulation.finalize_move(p_move, true)
	else:
		manipulation.fail_move(p_move, _host._last_dispatch_result.failure_summary)


## Arms the manipulation state from the current hover target when a confirm
## arrives with no active target. 2D physics targeting already promotes the
## hovered body to its targetable root; 3D resolves the positioner cell to
## the placed root via the world registry. Roots without a Manipulatable
## component are left alone so the confirm falls through to the missing
## manipulation-target report instead of warning.
## True when the cursor is over an object a manipulation could target: the
## same lookup click-time acquisition uses, without arming any state.
func hovers_demolish_object(p_session: PlacementSession) -> bool:
	var targeting: GridTargetingState = p_session.states.targeting if p_session.states else null
	if targeting == null:
		return false
	if _host._is_3d_session(p_session):
		# A missed 3D click can leave the previous hover cell cached. Match the
		# click-time acquisition miss guard rather than demolishing that cell.
		if targeting.last_click_missed_3d:
			return false
		var root_3d: Node3D = _host._resolve_3d_root_at_cell(p_session, _host.get_positioner_cell_3d())
		return root_3d != null and PlacementSearchUtils.find_first(root_3d, Manipulatable) != null
	return targeting.target != null and PlacementSearchUtils.find_first(targeting.target, Manipulatable) != null


func _acquire_manipulation_target(session: PlacementSession) -> void:
	var targeting: GridTargetingState = session.states.targeting if session.states else null
	var manipulation: ManipulationState = session.states.manipulation if session.states else null
	if targeting == null or manipulation == null:
		return
	# A sky/void click consumes its miss marker here: the click aimed at
	# nothing, so acquisition finds no target instead of acting on the
	# stale hover cell. Consume-on-read keeps later keyboard confirms
	# working from live hover.
	if targeting.last_click_missed_3d:
		targeting.last_click_missed_3d = false
		return
	if _host._is_3d_session(session):
		var root_3d: Node3D = _host.get_aimed_root_3d(session)
		if root_3d != null and PlacementSearchUtils.find_first(root_3d, Manipulatable) != null:
			manipulation.set_targeted(root_3d)
	elif targeting.target != null:
		manipulation.set_targeted(targeting.target)


## Dispatches rotate input while in MOVE mode. Reads the active session's
## manipulation state and forwards to ManipulationService2D.rotate().

## This closes the gap where ManipulationParent._unhandled_input() returns
## early when a GridPlacementHost is present (`if _host != null: return`)
## but the host never mirrored `rotate_right` / `rotate_left` to the
## manipulation service. Tests previously called apply_rotation() directly,
## so the input path was untested.
func rotate(clockwise: bool) -> void:
	var session := _host._current_session()
	if session == null or session.states == null:
		return
	if _host._group == null or _host._group.manipulation_service == null:
		return
	var manip_state: ManipulationState = session.states.manipulation if session.states else null
	if manip_state == null:
		return
	var active_manipulatable := manip_state.active_manipulatable
	if active_manipulatable == null or active_manipulatable.root == null:
		# Loud failure, never a stale result: a rotate with nothing selected
		# must not leave the previous dispatch's result standing as if it were
		# this rotate's outcome.
		_host._last_dispatch_result = HostDispatchResult.from_report(
			_host._failure_report(
				"Rotate needs a selected object.",
				PlacementEnums.Action.ROTATE))
		return
	var settings := _host._get_manipulation_settings()
	var increment: float = settings.rotate_increment_degrees if settings != null else 90.0
	var degrees: float = -increment if clockwise else increment
	if not _host._group.manipulation_service.rotate(active_manipulatable.root, degrees):
		var denial: String = _host._group.manipulation_service.get_last_transform_denial()
		if not denial.is_empty():
			# Silent record: the service already emitted this denial's
			# FAILED event; announcing again would log it twice.
			_host._last_dispatch_result = HostDispatchResult.from_report(
				_host._failure_report(denial, PlacementEnums.Action.ROTATE))


## Dispatches horizontal / vertical flip input while in MOVE mode.
## Same rationale as [method _dispatch_manipulation_rotate].
func flip(horizontal: bool) -> void:
	var session := _host._current_session()
	if session == null or session.states == null:
		return
	if _host._group == null or _host._group.manipulation_service == null:
		return
	var manip_state: ManipulationState = session.states.manipulation if session.states else null
	if manip_state == null:
		return
	var active_manipulatable := manip_state.active_manipulatable
	if active_manipulatable == null or active_manipulatable.root == null:
		# Loud failure, never a stale result (see rotate).
		_host._last_dispatch_result = HostDispatchResult.from_report(
			_host._failure_report(
				"Flip needs a selected object.",
				PlacementEnums.Action.FLIP_H if horizontal else PlacementEnums.Action.FLIP_V))
		return
	if horizontal:
		if not _host._group.manipulation_service.flip_horizontal(active_manipulatable.root):
			var h_denial: String = _host._group.manipulation_service.get_last_transform_denial()
			if not h_denial.is_empty():
				# Silent record (see rotate): the service already emitted.
				_host._last_dispatch_result = HostDispatchResult.from_report(
					_host._failure_report(h_denial, PlacementEnums.Action.FLIP_H))
	else:
		if not _host._group.manipulation_service.flip_vertical(active_manipulatable.root):
			var v_denial: String = _host._group.manipulation_service.get_last_transform_denial()
			if not v_denial.is_empty():
				# Silent record (see rotate): the service already emitted.
				_host._last_dispatch_result = HostDispatchResult.from_report(
					_host._failure_report(v_denial, PlacementEnums.Action.FLIP_V))


## Press-drag-release demolish box for objects. The press opens a
## screen-space marquee, the drag sweeps it, and the release deletes every
## demolishable object inside at once; cancel aborts the whole deletion.
## A press+release without a drag is a plain click and deletes exactly the
## clicked object, preserving the legacy single-confirm behavior.

func start_demolish_box() -> void:
	# Session brush state, not the coordinator's: the coordinator is
	# 2D-only (the factory gates it out for 3D) while the registry state
	# exists for every session. Both names share one object in 2D.
	var session := _host._current_session()
	if session == null:
		return
	# The confirm press also started a DragService stroke (host._input
	# ticks before _unhandled_input dispatches); retire it so per-tile
	# immediates cannot race the box, which commits on release.
	_host._retire_drag_stroke()
	_host._ensure_brush_state_for_session(session).start_demolish_box(
		_pointer_screen_position(session))


func complete_demolish_box() -> void:
	var session := _host._current_session()
	if session == null:
		return
	var brush_state: BrushState = _host._ensure_brush_state_for_session(session)
	if not brush_state.is_demolish_box_active():
		return
	var mode: int = session.states.mode.current \
		if session.states != null and session.states.mode != null \
		else PlacementEnums.Mode.OFF
	var rect: Rect2 = brush_state.get_demolish_rect()
	brush_state.complete_demolish_box()
	_clear_box_highlight()
	if mode != PlacementEnums.Mode.DEMOLISH:
		# Mode toggled mid-drag (toggle paths do not retire drags): the
		# box is already completed above, so there is nothing to delete.
		_host._fail_dispatch(
			"Demolish box abandoned: left demolish mode before release.",
			PlacementEnums.Action.DEMOLISH)
		return
	if rect.size.x <= DEMOLISH_BOX_CLICK_SLOP_PX and rect.size.y <= DEMOLISH_BOX_CLICK_SLOP_PX:
		confirm()
		return
	_commit_demolish_box(session, rect)


## True when a marquee is too small to be a drag — the same threshold the
## input handler resolves a release with, so the drawn box and the committed
## gesture cannot disagree.
func _is_click_sized_rect(p_rect: Rect2) -> bool:
	return p_rect.size.x <= DEMOLISH_BOX_CLICK_SLOP_PX \
		and p_rect.size.y <= DEMOLISH_BOX_CLICK_SLOP_PX


## Deletes every demolishable object whose projected origin falls inside
## [param p_rect]. Each victim goes through the same
## [method ManipulationService2D.try_demolish] gate as a single confirm
## (enable flag, vetoes, dependents, refunds), so box deletion can never
## remove what a click could not.
func _commit_demolish_box(p_session: PlacementSession, p_rect: Rect2) -> void:
	if _host._group == null or _host._group.manipulation_service == null:
		_host._fail_missing_dep(
			p_session,
			HostDependencyHealth.MISSING_DEP_MANIPULATION_SERVICE,
			"No ManipulationService2D available for host demolish box.",
			PlacementEnums.Action.DEMOLISH)
		return
	var victims := demolish_box_victims(p_session, p_rect)
	PlacementLogger.debug(
		"[HostManipulationDispatch] Demolish box %s selected %d victim(s)." % [str(p_rect), victims.size()])
	if victims.is_empty():
		_host._fail_missing_dep(
			p_session,
			HostDependencyHealth.MISSING_DEP_MANIPULATION_TARGET,
			"No demolishable objects inside the demolish box.",
			PlacementEnums.Action.DEMOLISH)
		return
	var attempt_id: StringName = _host._allocate_attempt_id()
	var demolished := 0
	var first_issue := ""
	var kinds: Array[String] = []
	var manipulation: ManipulationState = null
	if p_session != null and p_session.states != null:
		manipulation = p_session.states.manipulation
	# One gesture, one log line: per-victim FINISHED lines stay quiet under
	# suspension (refunds still run per victim) and the box emits a single
	# kind-grouped summary below.
	if manipulation != null:
		manipulation.suspend_action_emission()
	for victim: Manipulatable in victims:
		var kind := _demolish_victim_kind(victim)
		var data: ManipulationData = _host._group.manipulation_service.try_demolish(victim)
		if data != null and data.status == PlacementEnums.Status.FINISHED:
			demolished += 1
			kinds.append(kind)
		elif first_issue.is_empty():
			first_issue = _demolish_failure_note(data)
	if manipulation != null:
		manipulation.resume_action_emission()
	_emit_demolish_box_summary(manipulation, kinds, demolished, victims.size(), first_issue)
	# Victims are queue_free'd: drop every manipulation active so no stale
	# target dangles into the next click (single confirms lean on the
	# terminal-data reset instead; the box clears eagerly).
	if p_session != null and p_session.states != null and p_session.states.manipulation != null:
		p_session.states.manipulation.data = null
		p_session.states.manipulation.active_manipulatable = null
		p_session.states.manipulation.active_target_node = null
	var lifecycle := PlacementLifecycleResult.new(
		PlacementLifecycleResult.OP_REMOVE, attempt_id, {})
	if demolished == victims.size():
		lifecycle.terminalize(PlacementLifecycleResult.OUTCOME_REMOVED)
		_host._last_dispatch_result = HostDispatchResult.new(
			null, true, "", PlacementEnums.Action.DEMOLISH, lifecycle)
	else:
		lifecycle.reject(PlacementLifecycleResult.REASON_RULE_VALIDATION)
		_host._last_dispatch_result = HostDispatchResult.new(
			null, false,
			"Demolished %d of %d boxed objects (%s)." % [demolished, victims.size(), first_issue],
			PlacementEnums.Action.DEMOLISH, lifecycle)


## Collects the demolishable manipulables whose projected volume touches
## [param p_rect]. 3D records test their registry pick box (mesh bounds +
## occupancy evidence, the same volume hover picking uses); 2D records
## test their canvas origin (flat pieces, no tall volumes to miss). Roots
## without a Manipulatable (or flagged not demolishable) are skipped,
## never failed.
func demolish_box_victims(p_session: PlacementSession, p_rect: Rect2) -> Array[Manipulatable]:
	var victims: Array[Manipulatable] = []
	for manipulatable: Manipulatable in _demolish_box_contents(p_session, p_rect):
		if manipulatable.is_demolishable():
			victims.append(manipulatable)
	return victims


## Every Manipulatable the box covers, demolishable or not. Box feedback needs
## the refused ones too: an object that a click would refuse must not look the
## same as one the release will delete.
func _demolish_box_contents(p_session: PlacementSession, p_rect: Rect2) -> Array[Manipulatable]:
	var contents: Array[Manipulatable] = []
	if p_session == null:
		return contents
	if _host._is_3d_session(p_session):
		if _host._placement_world_registry_3d == null:
			return contents
		var camera: Camera3D = _host.get_viewport().get_camera_3d()
		if camera == null:
			return contents
		for root_3d: Node3D in _host._placement_world_registry_3d.get_roots():
			if not is_instance_valid(root_3d):
				continue
			var record := _host._placement_world_registry_3d.get_record_for_root(root_3d)
			if _box_hits_record_3d(camera, record, root_3d, p_rect):
				_append_boxed_manipulatable(contents, root_3d)
	else:
		var registry := _host.get_placement_world_registry()
		if registry == null:
			return contents
		for root_2d: Node2D in registry.get_roots_2d():
			if not is_instance_valid(root_2d):
				continue
			if p_rect.has_point(root_2d.get_global_transform_with_canvas().origin):
				_append_boxed_manipulatable(contents, root_2d)
	return contents


## Marquee-vs-volume test: intersects the marquee with the projected pick
## box so boxing ANY visible part selects the object. Origin-only testing
## misses tall pieces (walls, trees) when the marquee covers their upper
## half but not their feet. Records without a volume degenerate to the
## origin test; fully-behind volumes do the same.
func _box_hits_record_3d(
	p_camera: Camera3D, p_record, p_root: Node3D, p_rect: Rect2
) -> bool:
	var origin: Vector3 = p_root.global_position
	var box := AABB()
	if p_record != null:
		box = PlacementWorldRegistry.pick_box_3d(p_record.occupancy_evidence, p_root)
	if box.size.length() <= 0.00001:
		return not p_camera.is_position_behind(origin) \
			and p_rect.has_point(p_camera.unproject_position(origin))
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	var front_count := 0
	for i in range(8):
		var corner: Vector3 = box.get_endpoint(i)
		if p_camera.is_position_behind(corner):
			continue
		front_count += 1
		var s: Vector2 = p_camera.unproject_position(corner)
		lo = lo.min(s)
		hi = hi.max(s)
	if front_count == 0:
		return not p_camera.is_position_behind(origin) \
			and p_rect.has_point(p_camera.unproject_position(origin))
	return p_rect.intersects(Rect2(lo, hi - lo))


func _append_boxed_manipulatable(p_contents: Array[Manipulatable], p_root: Node) -> void:
	var manipulatable := PlacementSearchUtils.find_first(p_root, Manipulatable) as Manipulatable
	if manipulatable != null and not p_contents.has(manipulatable):
		p_contents.append(manipulatable)


## One-line failure note for a rejected box victim. Never empty.
## The grouping kind for a demolish-box victim: the catalog entry display
## name (stable across sibling numbering, unlike node names), falling back
## to the node display name. Captured BEFORE try_demolish frees the root.
func _demolish_victim_kind(p_victim: Manipulatable) -> String:
	var root: Node = null
	if p_victim != null:
		root = p_victim.root if p_victim.root != null else p_victim
	if root != null and is_instance_valid(root):
		var entry := _entry_for_victim_root(root)
		if entry != null and not String(entry.display_name).is_empty():
			return String(entry.display_name)
		var named := PlacementObjectUtils.get_display_name(root, "")
		if not named.is_empty():
			return named
	return "object"


func _entry_for_victim_root(p_root: Node) -> ScenePlacementEntry:
	var via_instance: ScenePlacementEntry = _host._smooth_coordinator_or_create().entry_for_node(
		p_root)
	if via_instance != null:
		return via_instance
	if p_root is Node3D and _host._placement_world_registry_3d != null:
		var rec_3d := _host._placement_world_registry_3d.get_record_for_root(p_root as Node3D)
		if rec_3d != null:
			var entry_3d := rec_3d.get("scene_entry") as ScenePlacementEntry
			if entry_3d != null:
				return entry_3d
	if p_root is Node2D:
		var registry_2d := _host.get_placement_world_registry()
		if registry_2d != null:
			var rec_2d := registry_2d.get_record_for_root(p_root as Node2D)
			if rec_2d != null:
				var entry_2d := rec_2d.get("scene_entry") as ScenePlacementEntry
				if entry_2d != null:
					return entry_2d
	return null


## Emits the ONE action-log line for a demolish-box gesture: kind-grouped
## counts ("Demolished 2 x Small Crate, 1 x Wall"), with the shortfall and
## first blockage named on partial boxes. Sources stay null — victims are
## freed, and consumers treat source-less finishes as log-only.
func _emit_demolish_box_summary(
	p_manipulation, p_kinds: Array[String], p_demolished: int, p_attempted: int, p_first_issue: String
) -> void:
	if p_manipulation == null:
		return
	var summary := DemolishData.new(
		p_manipulation.get_manipulator(), null, null, PlacementEnums.Action.DEMOLISH)
	if p_demolished <= 0:
		summary.message = "Demolished 0 of %d: %s" % [p_attempted, p_first_issue]
		p_manipulation.data = summary
		summary.status = PlacementEnums.Status.FAILED
		return
	var groups := DemolishedKinds.combine(p_kinds)
	if p_demolished == p_attempted:
		summary.message = "Demolished %s" % groups
	else:
		summary.message = "Demolished %s (%d of %d: %s)" % [
			groups, p_demolished, p_attempted, p_first_issue]
	p_manipulation.data = summary
	summary.status = PlacementEnums.Status.FINISHED


func _demolish_failure_note(p_data: ManipulationData) -> String:
	if p_data == null:
		return "no demolish data"
	if not p_data.message.is_empty():
		return p_data.message
	if p_data.results != null:
		var issues := ", ".join(p_data.results.get_issues())
		if not issues.is_empty():
			return issues
	return "rejected"


## Aborts the in-progress drag (terrain, object LINE, or demolish box)
## and stays in the current mode. The marquee hides itself on the next
## tick because its visibility derives from the box lifecycle.
func cancel_active_drag() -> void:
	_host.cancel_all_drags()
	_clear_box_highlight()
	PlacementLogger.debug("[GridPlacementHost] Active drag canceled; staying in mode.")


## Tracks the live marquee corner while a demolish box is active. Polled
## (not motion-event driven) so hover-eating UI and camera rigs cannot
## strand a stale corner. Victim highlights re-push only when the rect
## changes, so a held-still marquee costs one comparison per tick.
func tick_demolish_box() -> void:
	var session := _host._current_session()
	var brush_state: BrushState = _host._ensure_brush_state_for_session(session) if session != null else null
	var active: bool = brush_state != null and brush_state.is_demolish_box_active()
	if active:
		brush_state.update_demolish_box(_pointer_screen_position(session))
	# A press with almost no travel is a click, and a click must look like one:
	# drawing the marquee for the few pixels a hand drifts mid-click flashed a
	# red box and read as "the drag swallowed my click". The box gesture starts
	# where the click gesture ends.
	var dragging: bool = active and not _is_click_sized_rect(brush_state.get_demolish_rect())
	if dragging:
		_refresh_box_highlight(session, brush_state.get_demolish_rect())
	else:
		_clear_box_highlight()
	_update_demolish_marquee(dragging, brush_state.get_demolish_rect() if dragging else Rect2())


## Where the pointer is, from the same cursor the aiming uses: the 3D
## positioner's screen resolver (which honours an injected source) with the
## viewport pointer as its fallback. Reading [method Viewport.get_mouse_position]
## here instead left the marquee anchored on a stale OS pointer — visible as a
## box that grows from the wrong corner — and left it undrivable from a test.
func _pointer_screen_position(p_session: PlacementSession) -> Vector2:
	if p_session != null and p_session.states != null and p_session.states.targeting != null:
		var positioner_3d := p_session.states.targeting.positioner_3d
		if _host._is_3d_session(p_session) and positioner_3d is GridPositioner3D:
			return (positioner_3d as GridPositioner3D).get_cursor_screen_position()
		# 2D anchors its box on the same cursor the aiming uses, for the same
		# reason: an injected cursor_source moved the cell while the marquee
		# stayed on the stale viewport pointer.
		var positioner_2d := p_session.states.targeting.positioner
		if positioner_2d is GridPositioner2D:
			return (positioner_2d as GridPositioner2D).get_cursor_screen_position()
	return _host.get_viewport().get_mouse_position()


## True while the marquee is drawn — the box gesture is live, not merely
## pressed. Read by tests and by the demo HUD to describe the gesture.
func is_demolish_marquee_visible() -> bool:
	return _demolish_marquee != null and _demolish_marquee.visible


## The marquee's viewport-pixel rect, or an empty rect when nothing is drawn.
func get_demolish_marquee_rect() -> Rect2:
	return _demolish_marquee.box_rect if is_demolish_marquee_visible() else Rect2()


## Pushes the current marquee victims to the 3D hover highlight so every
## object the release would delete already glows demolish-red, and tints the
## 2D victims the same way the hover target is tinted.
## No-op when the rect is unchanged since the last push.
func _refresh_box_highlight(p_session: PlacementSession, p_rect: Rect2) -> void:
	if _box_highlight_live and p_rect == _last_box_highlight_rect:
		return
	_box_highlight_live = true
	_last_box_highlight_rect = p_rect
	_push_box_roots(p_session, p_rect)


func _push_box_roots(p_session: PlacementSession, p_rect: Rect2) -> void:
	var contents := _demolish_box_contents(p_session, p_rect)
	var roots: Array[Node3D] = []
	var refused: Array[Node3D] = []
	for content: Manipulatable in contents:
		var root_3d := content.root as Node3D
		if root_3d == null or not is_instance_valid(root_3d):
			continue
		if content.is_demolishable():
			if not roots.has(root_3d):
				roots.append(root_3d)
		elif not refused.has(root_3d):
			refused.append(root_3d)
	var highlight := _find_box_highlight()
	if highlight != null:
		highlight.set_box_roots(roots)
		highlight.set_refused_box_roots(refused)
	_tint_box_victims_2d(contents)


## 2D has no scene highlight node, so the box has to paint its victims itself:
## without this a press-and-drag showed the marquee and nothing else, and the
## player could not tell which objects the release was about to delete. The
## colors come from the same highlighter the hover target uses, so a boxed
## object looks exactly like a hovered one.
func _tint_box_victims_2d(p_contents: Array[Manipulatable]) -> void:
	var highlighter := _target_highlighter_2d()
	if highlighter == null:
		return
	# The hovered object keeps the color the highlighter already gave it.
	var hovered: CanvasItem = highlighter.current_target
	var wanted: Array[CanvasItem] = []
	for content: Manipulatable in p_contents:
		var root: CanvasItem = content.root as CanvasItem if content != null else null
		if root == null or not is_instance_valid(root) or root == hovered:
			continue
		if wanted.has(root):
			continue
		wanted.append(root)
		# Valid or refused: both are answers the player needs. A refused
		# object is exactly the one that must not look deletable.
		highlighter.set_demolish_display(root, content.is_demolishable())
	for node: CanvasItem in _box_tinted_2d:
		if is_instance_valid(node) and node != hovered and not wanted.has(node):
			node.modulate = highlighter.highlight_settings.reset_color
	_box_tinted_2d = wanted


func _target_highlighter_2d() -> TargetHighlighterService:
	if _host._group == null:
		return null
	var highlighter := _host._group.target_highlighter
	if highlighter == null or highlighter.highlight_settings == null:
		return null
	return highlighter


## Clears pushed victim highlights. Idempotent: the empty push happens
## once per box end, so idle ticks stay free.
func _clear_box_highlight() -> void:
	if not _box_highlight_live and _box_tinted_2d.is_empty():
		return
	_box_highlight_live = false
	var highlight := _find_box_highlight()
	if highlight != null:
		highlight.set_box_roots([])
		highlight.set_refused_box_roots([])
	_release_box_tint_2d()


func _release_box_tint_2d() -> void:
	var highlighter := _target_highlighter_2d()
	var hovered: CanvasItem = highlighter.current_target if highlighter != null else null
	for node: CanvasItem in _box_tinted_2d:
		if is_instance_valid(node) and node != hovered:
			node.modulate = highlighter.highlight_settings.reset_color
	_box_tinted_2d.clear()


func _find_box_highlight() -> TargetHighlight3D:
	var tree: SceneTree = _host.get_tree()
	if tree == null:
		return null
	return tree.get_first_node_in_group(TargetHighlight3D.HIGHLIGHT_GROUP) as TargetHighlight3D


func _update_demolish_marquee(p_active: bool, p_rect: Rect2) -> void:
	if p_active:
		if _demolish_marquee == null:
			_demolish_marquee = DemolishBoxMarquee.new()
			_demolish_marquee.mouse_filter = Control.MOUSE_FILTER_IGNORE
			_demolish_marquee.set_anchors_preset(Control.PRESET_FULL_RECT)
			# Screen-space overlay. Parented straight to the host, a 2D session's
			# Camera2D canvas transform would draw the box at world coordinates;
			# a CanvasLayer keeps it in viewport pixels in both dimensions.
			var host_layer := _host.get_node_or_null(String(DEMOLISH_MARQUEE_LAYER)) as CanvasLayer
			if host_layer == null:
				host_layer = CanvasLayer.new()
				host_layer.name = DEMOLISH_MARQUEE_LAYER
				_host.add_child(host_layer)
			host_layer.add_child(_demolish_marquee)
		_demolish_marquee.box_rect = p_rect
		_demolish_marquee.visible = true
		_demolish_marquee.queue_redraw()
	elif _demolish_marquee != null:
		_demolish_marquee.visible = false
