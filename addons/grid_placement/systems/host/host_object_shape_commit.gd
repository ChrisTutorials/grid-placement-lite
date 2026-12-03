## Host object shape-drag commit: completes a 2D object LINE / rectangle drag
## as one AREA placement per cell and emits the single bulk summary.
##
## Extracted from GridPlacementHost to keep the host under its architecture
## ceiling. Owns no state: every session, service, and dispatch read/write
## goes through the host reference so the host stays the single input facade.
extends RefCounted

## Owning host (typed; GridPlacementHost is a global class, so the
## preload/class_name cycle resolves).
var _host: GridPlacementHost


func _init(p_host: GridPlacementHost) -> void:
	_host = p_host


## Commits an object LINE drag as one SINGLE placement per Bresenham cell so
## earlier cells validate occupancy. Restores the positioner.
func complete_line() -> void:
	# A second-press commit starts a fresh DragService stroke in _input before
	# this dispatch runs; retire it so the committed line is the only write.
	_host._retire_drag_stroke()
	var session: PlacementSession = _host._current_session()
	if _host._group == null or _host._group.brush_coordinator == null:
		return
	if not _host._group.brush_coordinator.is_object_line_dragging():
		_report_nothing_placed(session, "No object line drag is in progress.")
		return
	if not _has_line_targeting(session):
		return
	var targeting: GridTargetingState = session.states.targeting
	var map: TileMapLayer = targeting.target_map
	var cells := _drag_shape_cells(session, map)
	_host._group.brush_coordinator.complete_object_line_drag()
	if cells.is_empty():
		_report_nothing_placed(session, "Object line produced no cells")
		return
	# Ordered simulation shared with the drag ghost: each candidate runs the
	# same rule validation the commit is about to run, so multi-cell pieces
	# validate against each other in order and commit matches the preview
	# cell-for-cell (costed sets whose funds run out mid-commit excepted).
	var sim := ObjectPlacementService.OrderedSim.new()
	sim.cells = cells
	var object_service: ObjectPlacementService = _host.get_object_placement_service()
	var sim_entry: ScenePlacementEntry = session.selected_entry
	if object_service != null and sim_entry != null:
		var tile_size := map.tile_set.tile_size if map.tile_set != null else Vector2i(16, 16)
		sim = object_service.simulate_ordered_cells(
			cells, sim_entry, map,
			object_service.effective_drag_cap(sim_entry, tile_size, _host._max_object_drag_placements()))
		if sim.cells.is_empty():
			_report_nothing_placed(session, "Object drag produced no valid cells")
			return
	# Every cell publishes its own result, and a publish consumes the attempt
	# origin. Keep the gesture's capture so the later publishes — including the
	# one a reader ends up holding — still name the pointer and seat that aimed
	# the drag instead of an empty envelope.
	var outcome := _commit_cells(session, sim, object_service, _host._attempt_origin)
	if sim.capped:
		PlacementLogger.info("[GridPlacementHost] Object drag capped at %d placements; use a smaller area for the rest." % sim.cells.size())
	_emit_bulk_summary(session, sim_entry,
		cells.size() if sim.capped else sim.cells.size(),
		outcome.placed, outcome.last_placed, outcome.first_failure, outcome.blocked_issues)


## What a shape commit placed and what it skipped.
class _CommitOutcome:
	extends RefCounted
	var placed := 0
	var last_placed: Node = null
	var first_failure: PlacementReport = null
	## Per-cell blocked reasons, one entry per rejected cell, so the summary
	## can name what was skipped instead of printing a bare success count
	## that reads like an unqualified win. First issue text per cell matches
	## what the 3D fill path already collects.
	var blocked_issues: Array[String] = []


## Fails the drag closed (ending it and reporting the missing dependency)
## when the session lacks targeting, a target map or a positioner.
func _has_line_targeting(p_session: PlacementSession) -> bool:
	var dep := StringName()
	var message := ""
	if p_session == null or p_session.states == null or p_session.states.targeting == null:
		dep = HostDependencyHealth.MISSING_DEP_TARGETING
		message = "Targeting state is required for object line placement."
	elif p_session.states.targeting.target_map == null:
		dep = HostDependencyHealth.MISSING_DEP_TARGET_MAP
		message = "Targeting map is required for object line placement."
	elif p_session.states.targeting.positioner == null:
		dep = HostDependencyHealth.MISSING_DEP_POSITIONER
		message = "Positioner is required for object line placement."
	else:
		return true
	_host._group.brush_coordinator.complete_object_line_drag()
	_host._fail_missing_dep(p_session, dep, message, PlacementEnums.Action.PLACE)
	return false


## Cells of the active drag from its anchor to the positioner cell. Shape
## follows the session brush state, so RECTANGLE_FILL and LINE share this path.
func _drag_shape_cells(p_session: PlacementSession, p_map: TileMapLayer) -> Array[Vector2i]:
	var start: Vector2i = _host._group.brush_coordinator.get_object_line_drag_start()
	var end: Vector2i = _host.get_positioner_cell()
	var brush_shape: int = _host._ensure_brush_state_for_session(p_session).get_brush_shape()
	if brush_shape == PlacementEnums.ObjectTool.SINGLE:
		brush_shape = PlacementEnums.ObjectTool.LINE
	return BrushShapeGenerator.generate(
		brush_shape,
		start,
		end,
		p_map,
		BrushShapeGenerator.FloodFillMode.SAME_TERRAIN,
		Rect2i(),
		-1,
		_host._max_brush_cells()
	)


## Dispatches one AREA placement per simulated cell, then restores the
## positioner, the smooth cursor and the batch collision projection.
func _commit_cells(
	p_session: PlacementSession,
	p_sim: ObjectPlacementService.OrderedSim,
	p_object_service: ObjectPlacementService,
	p_gesture_origin: Dictionary,
) -> _CommitOutcome:
	var targeting: GridTargetingState = p_session.states.targeting
	var map: TileMapLayer = targeting.target_map
	var positioner: Node2D = targeting.positioner
	var saved_pos: Vector2 = positioner.global_position
	var saved_smooth := targeting.smooth_world_position
	# Per-item AREA events stay silent in the log by default (machine
	# consumers still see each placed node); one summary follows the loop.
	var outcome := _CommitOutcome.new()
	for commit_index: int in p_sim.cells.size():
		var cell := p_sim.cells[commit_index]
		var seat: Vector2 = map.to_global(map.map_to_local(cell))
		positioner.global_position = seat
		if p_session.placement_coordinate_mode == PlacementEnums.PlacementCoordinateMode.SMOOTH:
			# No motion refreshes the cursor mid-loop: seat it per cell so
			# smooth cells spread instead of piling on the release point.
			_host._smooth_coordinator_or_create().seat_shape_commit_cursor(
				p_session, p_sim.rects, commit_index, seat)
		_host._attempt_origin = p_gesture_origin
		_host._dispatch_object_placement(PlacementEnums.PlacementType.AREA)
		var cell_result: HostDispatchResult = _host.get_last_dispatch_result()
		var cell_report: PlacementReport = cell_result.inner_result if cell_result != null else null
		if cell_report != null and cell_report.placed != null:
			outcome.placed += 1
			outcome.last_placed = cell_report.placed
			p_object_service.append_batch_collision(outcome.last_placed as Node2D)
		else:
			if outcome.first_failure == null and cell_report != null:
				outcome.first_failure = cell_report
			outcome.blocked_issues.append_array(_blocked_reasons_for(cell_report, cell))
	targeting.projected_body_shapes.clear()
	positioner.global_position = saved_pos
	targeting.smooth_world_position = saved_smooth
	return outcome


## Reports a shape commit that produced nothing as a FAILURE to the
## activity log. Every such exit funnels through here so "nothing was
## placed" always reads as a failure with a reason; the failure helper
## records the dispatch result and announces the identical payload on the
## building channel (single manufacture point for rejection events).
func _report_nothing_placed(p_session: PlacementSession, p_message: String) -> void:
	_host._fail_dispatch(p_message, PlacementEnums.Action.PLACE, p_session)


## First issue text for one rejected cell, tagged with the cell so the log's
## combine_blocked_issues() can group same-cause failures while the reader
## still knows which cells were skipped. Returns an empty array when the
## report carries no reason (a bare dispatch miss), so the summary degrades
## to a count instead of inventing one.
func _blocked_reasons_for(p_report: PlacementReport, p_cell: Vector2i) -> Array[String]:
	var out: Array[String] = []
	if p_report == null:
		return out
	for reason: String in p_report.get_issues():
		if not reason.is_empty():
			out.append("%s (%d, %d)" % [reason, p_cell.x, p_cell.y])
	return out


## Emits the one summary line for a bulk shape commit: how many objects
## actually placed. All-failed commits reuse the single-failure format with
## the first failure's report so reasons still print once.
func _emit_bulk_summary(
	p_session: PlacementSession,
	p_entry: ScenePlacementEntry,
	p_attempted: int,
	p_placed: int,
	p_last_placed: Node,
	p_first_failure: PlacementReport,
	p_blocked_issues: Array[String] = [],
) -> void:
	if p_session == null or p_session.states == null or p_session.states.building == null:
		return
	if p_placed <= 0:
		var failure := p_first_failure
		if failure == null:
			failure = _host._failure_report(
				"Object drag placed nothing", PlacementEnums.Action.PLACE)
		var failure_data := PlacementActionData.build_object_action(
			p_entry, failure, PlacementEnums.PlacementType.SINGLE, p_entry,
			StringName(), PlacementActionData.INVALID_CELL, 0)
		p_session.states.building.action_performed.emit(failure_data)
		return
	var summary := PlacementReport.new(null, null, null, PlacementEnums.Action.PLACE)
	summary.placed = p_last_placed
	var data := PlacementActionData.build_bulk_object_action(
		p_entry, summary, p_attempted, p_placed, p_blocked_issues)
	p_session.states.building.action_performed.emit(data)
