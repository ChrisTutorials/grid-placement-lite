## Terrain intent dispatch: routes the terrain drag, brush, single-cell place
## and demolish intents to the terrain service and the brush coordinator. A 3D
## session's drag intents go to the 3D stroke collaborator instead.
##
## Extracted from GridPlacementHost (which was over its line ceiling). The host
## keeps the intent queue and calls [method dispatch] here. The collaborator
## reaches host privates only through the host reference passed to it.
##
## No class_name by convention (same as HostTerrainPaint3D): the host references
## it through a preload const so headless runs resolve it without an editor
## import scan.
extends RefCounted

## Terrain drag intents that a 3D session routes to its own terrain path.
const _TERRAIN_DRAG_INTENTS: Array[int] = [
	PlacementInputHandler.InputIntent.START_TERRAIN_DRAG,
	PlacementInputHandler.InputIntent.START_DEMOLISH_DRAG,
	PlacementInputHandler.InputIntent.COMPLETE_TERRAIN_DRAG,
	PlacementInputHandler.InputIntent.COMPLETE_DEMOLISH_DRAG,
]

var _host: GridPlacementHost


func _init(p_host: GridPlacementHost) -> void:
	_host = p_host


## Routes one terrain intent for the current session.
func dispatch(p_intent: int) -> void:
	var session := _host._current_session()
	_host._heal_missing_dep_flags(session)
	if _TERRAIN_DRAG_INTENTS.has(p_intent) and _host._is_3d_session(session):
		_host._terrain_paint_3d.dispatch(p_intent, session)
		return
	match p_intent:
		PlacementInputHandler.InputIntent.COMPLETE_DEMOLISH_DRAG:
			_complete_terrain_demolish_drag(session)
		PlacementInputHandler.InputIntent.PLACE_SINGLE_TERRAIN:
			_place_single_terrain(session)
		PlacementInputHandler.InputIntent.DEMOLISH_SINGLE:
			_demolish_single_terrain(session)
		_:
			_dispatch_terrain_brush_intent(p_intent, session)


## Brush intents: start a drag, finish a paint drag, anchor a flood fill, or
## commit the pending fill.
func _dispatch_terrain_brush_intent(p_intent: int, p_session: PlacementSession) -> void:
	if p_intent != PlacementInputHandler.InputIntent.COMMIT_PENDING \
			and _host._abort_if_targeting_precondition_failed(p_session, PlacementEnums.Action.PLACE):
		return
	var brush := _host._group.brush_coordinator if _host._group else null
	if brush == null:
		return
	match p_intent:
		PlacementInputHandler.InputIntent.START_TERRAIN_DRAG, PlacementInputHandler.InputIntent.START_DEMOLISH_DRAG:
			brush.start_terrain_brush_drag()
		PlacementInputHandler.InputIntent.COMPLETE_TERRAIN_DRAG:
			_host._last_dispatch_result = HostDispatchResult.from_report(brush.complete_terrain_brush())
		PlacementInputHandler.InputIntent.ANCHOR_FLOOD_FILL:
			brush.anchor_pending_terrain()
		PlacementInputHandler.InputIntent.COMMIT_PENDING:
			_host._last_dispatch_result = HostDispatchResult.from_report(brush.commit_pending())
		_:
			return
	_host._refresh_terrain_previews()


## 2D COMPLETE_DEMOLISH_DRAG: demolishes the dragged cells.
func _complete_terrain_demolish_drag(p_session: PlacementSession) -> void:
	if _host._abort_if_targeting_precondition_failed(p_session, PlacementEnums.Action.DEMOLISH):
		return
	if not (_host._group and _host._group.brush_coordinator and _host._group.terrain_service):
		return
	var drag_cells: Array[Vector2i] = _host._group.brush_coordinator.complete_terrain_brush_dry()
	if drag_cells.is_empty():
		_host._fail_dispatch("No terrain drag is in progress.", PlacementEnums.Action.DEMOLISH)
		return
	_host._last_dispatch_result = HostDispatchResult.from_demolish_data(
		_host._group.terrain_service.try_demolish_terrain(drag_cells), _host._allocate_attempt_id())
	_host._ensure_brush_state_for_session(p_session).clear_commit_stamp()


## PLACE_SINGLE_TERRAIN at the positioner cell, with the selected entry so its
## placement rules (e.g. wall adjacency) and target-layer routing apply.
func _place_single_terrain(p_session: PlacementSession) -> void:
	var terrain_name := p_session.selected_terrain_name if p_session != null else &""
	if terrain_name.is_empty():
		_host._fail_missing_dep(
			p_session,
			HostDependencyHealth.MISSING_DEP_SELECTED_TERRAIN,
			"No selected terrain.",
			PlacementEnums.Action.PLACE)
		return
	if _host._abort_if_targeting_precondition_failed(p_session, PlacementEnums.Action.PLACE):
		return
	if not (_host._group and _host._group.terrain_service and _host._place_machine.is_painting_terrain()):
		return
	var entry: TilePlacementEntry = p_session.selected_terrain_entry
	if not _host._brush_shape_policy.terrain_shapes_allowed(p_session).has(PlacementEnums.ObjectTool.SINGLE):
		_host._fail_dispatch(
			"Terrain brush shape SINGLE is not available for %s." % terrain_name,
			PlacementEnums.Action.PLACE, p_session)
		return
	if _host._is_3d_session(p_session):
		var surface := _host.get_positioner_cell_3d()
		var cell := _host.get_terrain_target_cell_3d()
		if surface == GridPositioner3D.MISS or cell == GridPositioner3D.MISS:
			return
		# Same repeat key as the held-mouse tick: the user's surface cell.
		_host._terrain_paint_3d.begin_stroke(p_session, cell, surface)
		_host._last_dispatch_result = HostDispatchResult.from_report(_host._group.terrain_service.try_place_terrain_by_name(
			terrain_name, cell, null, null, entry, p_session.selected_terrain_palette))
		return
	var cell := _host.get_positioner_cell()
	var report: PlacementReport = _host._group.terrain_service.try_place_terrain_by_name(terrain_name, cell, null, null, entry)
	if report != null and report.is_successful():
		_host._ensure_brush_state_for_session(p_session).stamp_commit([cell], terrain_name)
	_host._last_dispatch_result = HostDispatchResult.from_report(report)


## DEMOLISH_SINGLE terrain at the positioner cell.
func _demolish_single_terrain(p_session: PlacementSession) -> void:
	if _host._abort_if_targeting_precondition_failed(p_session, PlacementEnums.Action.DEMOLISH):
		return
	if not (_host._group and _host._group.terrain_service):
		return
	if _host._is_3d_session(p_session):
		var cells_3d: Array[Vector3i] = [_host.get_positioner_cell_3d()]
		_host._last_dispatch_result = HostDispatchResult.from_demolish_data(
			_host._group.terrain_service.try_demolish_terrain(cells_3d), _host._allocate_attempt_id())
		return
	var cells: Array[Vector2i] = [_host.get_positioner_cell()]
	_host._last_dispatch_result = HostDispatchResult.from_demolish_data(
		_host._group.terrain_service.try_demolish_terrain(cells), _host._allocate_attempt_id())
	_host._ensure_brush_state_for_session(p_session).clear_commit_stamp()
