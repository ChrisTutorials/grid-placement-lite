## 3D terrain paint stroke: held-drag painting, the 3D terrain intent dispatch,
## and the stroke state they share.
##
## Extracted from GridPlacementHost (which was over its line ceiling). The
## last painted surface cell and the press anchor live here, so the per-frame
## tick, the press that starts a stroke, and the intent dispatch all read one
## owner. The host keeps the private names the frame loop calls, and delegates
## the rest here. The collaborator reaches host privates only through the
## host reference passed to it.
##
## No class_name by convention (same as HostSceneConsumerBinder): the host
## references it through a preload const so headless runs resolve it
## without an editor import scan.
extends RefCounted


var _host: GridPlacementHost


func _init(p_host: GridPlacementHost) -> void:
	_host = p_host


## Last painted user surface cell. [constant GridPositioner3D.MISS] whenever
## no stroke is open, so a stale cell cannot swallow the next stroke's first
## paint.
var _last_cell: Vector3i = GridPositioner3D.MISS
## Cell the stroke anchored on. [constant GridPositioner3D.MISS] whenever no
## stroke is open: a SINGLE release reads this to know the press already
## painted.
var _anchor_cell: Vector3i = GridPositioner3D.MISS


## True while a stroke this host opened is still live.
func has_stroke() -> bool:
	return _anchor_cell != GridPositioner3D.MISS


## Opens a stroke: prepares the shared brush lifecycle for the drag, tags the
## 3D service drag to this host, and records the cells the tick and the release
## read. [param p_last_cell] is the cell a press already painted; the default
## means nothing is painted yet.
##
## The only way a stroke starts, so "the brush is dragging" and "a stroke is
## open" cannot be set one without the other.
func begin_stroke(
	p_session: PlacementSession,
	p_anchor_cell: Vector3i,
	p_last_cell: Vector3i = GridPositioner3D.MISS,
) -> void:
	var brush_state: BrushState = _host._ensure_brush_state_for_session(p_session) if p_session != null else null
	if brush_state != null:
		brush_state.start_terrain_drag(Vector2i(p_anchor_cell.x, p_anchor_cell.z))
	var service: TerrainServiceContract = _host._group.terrain_service if _host._group != null else null
	if service != null:
		service.start_terrain_drag_3d(p_anchor_cell, _host)
	_anchor_cell = p_anchor_cell
	_last_cell = p_last_cell


## Closes the stroke: retires the brush lifecycle, cancels this host's 3D drag
## and forgets both cells. A demo-owned drag is left alone, the same ownership
## rule the tick follows.
##
## The only way a stroke ends, so no caller can retire the drag and leave the
## stroke state behind.
func end_stroke(p_session: PlacementSession) -> void:
	var brush_state: BrushState = _host._ensure_brush_state_for_session(p_session) if p_session != null else null
	if brush_state != null:
		brush_state.complete_terrain_drag()
	var service: TerrainServiceContract = _host._group.terrain_service if _host._group != null else null
	if service != null:
		service.cancel_terrain_drag_3d(_host)
	_anchor_cell = GridPositioner3D.MISS
	_last_cell = GridPositioner3D.MISS

func tick() -> void:
	var session := _host.get_session()
	if session == null or not _host._is_3d_session(session):
		return
	if _host._group == null or _host._group.terrain_service == null:
		return
	var brush_state := _host._ensure_brush_state_for_session(session)
	if not brush_state.is_terrain_dragging():
		end_stroke(session)
		return
	# A DEMOLISH erase drag is a press-to-release shape: the release commits
	# it and this tick paints nothing for it. The place machine is IDLE in
	# DEMOLISH, so the paint guard below would retire the erase on the first
	# frame and the release would find no drag (state-machine audit F1).
	if session.states != null and session.states.mode != null \
			and session.states.mode.current == PlacementEnums.Mode.DEMOLISH:
		return
	var machine := _host._get_place_machine_for_session(session)
	if session.selected_terrain_name.is_empty() or machine == null or not machine.is_painting_terrain():
		end_stroke(session)
		return
	if brush_state.get_brush_shape() != PlacementEnums.ObjectTool.SINGLE:
		return
	var actions := _host._get_actions_for_session(session)
	var confirm_action: StringName = actions.confirm_build if actions != null else PlacementActions.CONFIRM
	if not Input.is_action_pressed(confirm_action):
		_host._group.terrain_service.begin_terrain_paint_segment_3d()
		return
	# The repeat guard is the USER-DRIVEN surface cell, not the resolved
	# stack cell. Using the stack cell made every commit expose a new
	# "unpainted" cell above it, so a stationary held mouse auto-stacked
	# forever. A new surface cell (horizontal move or a deliberate new
	# elevation) is the input transition that permits another paint.
	var surface := _host.get_positioner_cell_3d()
	if surface == GridPositioner3D.MISS or surface == _last_cell:
		return
	var previous := _last_cell
	_last_cell = surface
	# Input frames can skip cells during a fast drag. Paint the full line
	# between the previous and current surface cells, resolving each cell to
	# its own terrain target, so the committed set matches the drag path.
	var path: Array[Vector3i] = [surface] if previous == GridPositioner3D.MISS \
		else BrushShapeGenerator.generate_3d_line(
			previous, surface, _host._max_brush_cells()).slice(1)
	# The shape generator excludes the terminal cell; the drag endpoint must
	# commit too.
	if path.is_empty() or path[path.size() - 1] != surface:
		path.append(surface)
	_host._group.terrain_service.begin_terrain_paint_segment_3d()
	for path_cell: Vector3i in path:
		var target := target_for_surface(path_cell)
		if target == GridPositioner3D.MISS:
			continue
		_host._group.terrain_service.try_place_terrain_by_name(
			session.selected_terrain_name, target, null, null,
			session.selected_terrain_entry, session.selected_terrain_palette)

## Terrain placement target for one surface cell. A stacking entry climbs
## full-height blocks. [method TilePlacementEntry.builds_on_thin_tiles] also
## climbs a thin pad, so a block builds on it instead of replacing it.
## Drag interpolation uses this per path cell so a jumped-over column keeps
## its own elevation.
func target_for_surface(p_surface: Vector3i) -> Vector3i:
	var session := _host._current_session()
	var entry := session.selected_terrain_entry if session != null else null
	if entry == null or not entry.stacks_on_occupied_cells:
		return p_surface
	if session.states == null or session.states.targeting == null:
		return p_surface
	var target_map := session.states.targeting.target_map_3d
	if target_map == null:
		return p_surface
	return TerrainStacking3D.stacked_cell(
		target_map, true, p_surface, p_surface.y + 63, entry.builds_on_thin_tiles())


## Host-coordinated 3D terrain painting: routes drag and erase intents to the
## dimension service so game-authored rules evaluate. FLOOD_FILL has no 3D
## shape math and fails closed. Kept small by design: shape generation, rule
## evaluation, and drag lifecycle live in [TerrainPlacementService3D]
## (line-ceiling manifest).
func dispatch(p_intent: int, p_session: PlacementSession) -> void:
	var service: TerrainServiceContract = _host._group.terrain_service if _host._group else null
	if service == null:
		_host._fail_developer(
			"No terrain service available for host 3D terrain dispatch.",
			PlacementEnums.Action.PLACE)
		return
	var terrain_name := p_session.selected_terrain_name if p_session != null else &""
	var entry: TilePlacementEntry = p_session.selected_terrain_entry if p_session != null else null
	var palette: TerrainPalette = p_session.selected_terrain_palette if p_session != null else null
	var brush_state := _host._ensure_brush_state_for_session(p_session)
	var brush_shape := brush_state.get_brush_shape()
	if not _host._brush_shape_policy.terrain_shapes_allowed(p_session).has(brush_shape):
		end_stroke(p_session)
		_host._fail_dispatch(
			"Terrain brush shape %d is not available for %s." % [brush_shape, terrain_name],
			PlacementEnums.Action.PLACE, p_session)
		return
	match p_intent:
		PlacementInputHandler.InputIntent.START_TERRAIN_DRAG, PlacementInputHandler.InputIntent.START_DEMOLISH_DRAG:
			# The 3D service owns the shape anchor, but the shared brush
			# lifecycle is what the input handler reads to resolve the
			# release into COMPLETE_TERRAIN_DRAG. Without this the drag starts
			# and then silently never commits.
			var paint_start := p_intent == PlacementInputHandler.InputIntent.START_TERRAIN_DRAG
			var start_cell := _host.get_terrain_target_cell_3d() if paint_start else _host.get_positioner_cell_3d()
			if start_cell == GridPositioner3D.MISS:
				end_stroke(p_session)
				return
			begin_stroke(p_session, start_cell)
		PlacementInputHandler.InputIntent.COMPLETE_TERRAIN_DRAG:
			if terrain_name.is_empty():
				end_stroke(p_session)
				_host._fail_missing_dep(
					p_session,
					HostDependencyHealth.MISSING_DEP_SELECTED_TERRAIN,
					"No selected terrain for host terrain placement.",
					PlacementEnums.Action.PLACE)
				return
			var paint_cell := _host.get_terrain_target_cell_3d()
			if paint_cell == GridPositioner3D.MISS:
				end_stroke(p_session)
				return
			if brush_shape == PlacementEnums.ObjectTool.SINGLE and has_stroke():
				# Press already painted and logged this cell. Held motion
				# paints newly entered cells in tick.
				# Stamping the anchor again logs "already <terrain>".
				end_stroke(p_session)
				return
			var paint_report = service.complete_terrain_drag_3d(
				paint_cell, brush_shape, terrain_name, null, entry, palette)
			end_stroke(p_session)
			_host._last_dispatch_result = HostDispatchResult.from_report(paint_report)
		PlacementInputHandler.InputIntent.COMPLETE_DEMOLISH_DRAG:
			var cells := service.take_terrain_drag_cells_3d(_host.get_positioner_cell_3d(), brush_shape)
			end_stroke(p_session)
			if cells.is_empty():
				_host._fail_dispatch(
					"3D terrain drag produced no cells.",
					PlacementEnums.Action.DEMOLISH)
				return
			_host._last_dispatch_result = HostDispatchResult.from_demolish_data(service.try_demolish_terrain(cells), _host._allocate_attempt_id())
