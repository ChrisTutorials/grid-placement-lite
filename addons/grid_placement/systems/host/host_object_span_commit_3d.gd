## 3D object span commit: a LINE or RECTANGLE drag released on the GRID commits
## its cells through [ObjectFillSpan3D], then clears the span ghosts it left.
##
## Extracted from GridPlacementHost (which was over its line ceiling). The host
## keeps the object-line dispatch and routes 3D sessions here. The collaborator
## reaches host privates only through the host reference passed to it. The 2D
## line commit already lives in [HostObjectShapeCommit].
##
## No class_name by convention (same as HostTerrainPaint3D): the host references
## it through a preload const so headless runs resolve it without an editor
## import scan.
extends RefCounted


var _host: GridPlacementHost


func _init(p_host: GridPlacementHost) -> void:
	_host = p_host


## Commits a 3D GRID object span (LINE / RECTANGLE_FILL / RECTANGLE_OUTLINE)
## through [ObjectFillSpan3D]. The press anchor lives in the session brush
## state; the release cell is the restored positioner cell.
func complete_line(p_session: PlacementSession) -> void:
	var brush_state := _host._ensure_brush_state_for_session(p_session)
	if not brush_state.is_object_line_dragging():
		_host._fail_dispatch("No object line drag is in progress.", PlacementEnums.Action.PLACE, p_session)
		return
	var service := _host.get_object_placement_service_3d_for_session(p_session)
	if service == null:
		brush_state.complete_object_line_drag()
		_host._fail_missing_dep(
			p_session,
			HostDependencyHealth.MISSING_DEP_OBJECT_SERVICE,
			"No ObjectPlacementService available for 3D object line placement.",
			PlacementEnums.Action.PLACE)
		return
	var shape := brush_state.get_brush_shape()
	if shape == PlacementEnums.ObjectTool.SINGLE:
		shape = PlacementEnums.ObjectTool.LINE
	var fill := ObjectFillSpan3D.new(service)
	fill.brush_shape = shape
	fill.start_cell = brush_state.get_object_line_drag_start_3d()
	fill.end_cell = _host.get_positioner_cell_3d()
	fill.max_cells = _host._max_object_drag_placements()
	var cells := fill.cells()
	if cells.is_empty():
		brush_state.complete_object_line_drag()
		release_preview(service)
		var reason := "Object drag produced no cells"
		if fill.budget_exceeded:
			reason += " (over the %d-cell cap)" % fill.max_cells
		_host._fail_dispatch(reason, PlacementEnums.Action.PLACE, p_session)
		return
	var result := fill.commit(cells)
	brush_state.complete_object_line_drag()
	# The hover tick will not overwrite a live span. This drag owned that
	# span, and the gesture is over, so drop it or the ghost stays on the
	# last drag cell while the pointer moves on.
	release_preview(service)
	_emit_result(p_session, result, cells.size())


## Drops span ghosts left by a finished 3D object drag. No-op when the
## preview is a single hover cell, so a terrain cancel does not blank it.
func release_preview(p_service: ObjectPlacementService3D = null) -> void:
	var service := p_service if p_service != null else _host._object_placement_service_3d
	if service == null or not service.is_span_preview_active():
		return
	service.clear_preview()


## Publishes one result and the single activity summary for a 3D span.
func _emit_result(
	p_session: PlacementSession,
	p_result: ObjectFillSpan3D.Result,
	p_attempted: int,
) -> void:
	if p_result.committed <= 0:
		var reason := p_result.blocked[0] if not p_result.blocked.is_empty() \
			else "Object drag placed nothing"
		_host._fail_dispatch(reason, PlacementEnums.Action.PLACE, p_session)
		return
	var summary := PlacementReport.new(null, null, null, PlacementEnums.Action.PLACE)
	summary.placed = p_result.last_success.placed if p_result.last_success != null else null
	# Same placer evidence a single press reports: the span lane builds its own
	# summary, so it has to stamp the actor or diagnostics read "no placer".
	summary.placer_root = p_session.get_placer_root()
	_host._last_dispatch_result = HostDispatchResult.from_report(summary, _host._allocate_attempt_id())
	if p_session.states != null and p_session.states.building != null:
		var data := PlacementActionData.build_bulk_object_action(
			p_session.selected_entry, summary, p_attempted, p_result.committed,
			p_result.blocked)
		p_session.states.building.action_performed.emit(data)
