## Self-wiring per-cell 3D indicator layer.
##
## Instance the scene as a peer of the positioner in a 3D level. Once the host
## has built its 3D object service this node mirrors the service's preview cell
## into the plugin's pooled per-cell quads (valid / blocked).
##
## No scene script and no manual [method IndicatorManager3D.configure] call are
## needed: the host owns the service, the service owns the preview cell, and this
## node only reads both. Configuring the manager by hand is what the 3D demo does
## in its own presenter; the layer does it here so a zero-code scene gets the
## same quads.
##
## Resolution remains lazy for controller-owned sessions and services that
## arrive after the initial scene bind. In a zero-code scene the host composes
## its 3D GRID service before resolving consumers; the layer can use it at bind
## time, while the lazy lookup still supports externally supplied services.
##
## The manager is a child of this node, so scene content freed outside the
## placement lifecycle cannot leave the layer pointing at a freed manager
## (GH #1071): every use goes through [method _manager_or_create].
extends PlacementNode3D

var _host: GridPlacementHost
var _session: PlacementSession
## The 3D service, once the host has built or been given one.
var _service: ObjectPlacementService3D
var _grid: GridMap
## Cells the quads were last drawn for. Object preview and terrain ghost keep
## separate caches: sharing one made the two sources replay each other's cells.
## Pointer motion within one cell does not re-run the layer every frame.
var _drawn_object_cell: Vector3i = ObjectPlacementService3D.MISS
var _drawn_terrain_cell: Vector3i = ObjectPlacementService3D.MISS
var _drawn_terrain_shape: int = -1
## True while the terrain ghost owns the indicator. Entering/leaving
## invalidates the other source so a stale cache cannot suppress a redraw.
var _terrain_ghost_active: bool = false
var _manager: IndicatorManager3D
## Deduped diagnostics controlled by the shared VISIBILITY logging category.
var _debug_last_state: String = ""


func resolve_placement_dependencies(p_container: PlacementSession) -> void:
	_session = p_container
	_service = null
	_grid = null
	_drawn_object_cell = ObjectPlacementService3D.MISS
	_drawn_terrain_cell = ObjectPlacementService3D.MISS
	_drawn_terrain_shape = -1
	_terrain_ghost_active = false
	if is_instance_valid(_manager):
		_manager.clear()


func resolve_placement_runtime(p_host: GridPlacementHost, p_session: PlacementSession) -> void:
	_host = p_host
	if p_session != null:
		_session = p_session
	_service = null
	_grid = null


func _process(_delta: float) -> void:
	_log_debug_state()
	if not _ensure_configured():
		return
	# Terrain painting takes the layer over while it is active: a terrain ghost is
	# not an object preview and has no entry for update_for_cell to read.
	if _host != null and _host.is_painting_terrain_for_session(_session):
		if not _terrain_ghost_active:
			_terrain_ghost_active = true
			_drawn_object_cell = ObjectPlacementService3D.MISS
		_draw_terrain_ghost()
		return
	if _terrain_ghost_active:
		_terrain_ghost_active = false
		_drawn_terrain_cell = ObjectPlacementService3D.MISS
		_drawn_terrain_shape = -1
		_manager_or_create().clear()
	var cell: Vector3i = _service.get_preview_cell()
	if cell == _drawn_object_cell:
		return
	_drawn_object_cell = cell
	if cell == ObjectPlacementService3D.MISS:
		_manager_or_create().clear()
		return
	# update_for_cell owns the rest of the policy: it clears when nothing is
	# selected, when the entry does not project ground quads, and when the
	# presentation setting is HIDDEN.
	_manager_or_create().update_for_cell(cell)


## Draws the terrain ghost for the cell the pointer is on.
##
## Terrain has no [ScenePlacementEntry], so [method IndicatorManager3D.update_for_cell]
## can never draw it -- that reads `service.get_active_entry()` and clears on
## null. [method IndicatorManager3D.show_cells] takes an explicit validity map for
## exactly this case (its own doc names terrain ghosts) and had no caller in 3D,
## which is why painting terrain showed no cells at all. Validity here comes from
## the terrain service, not the object validator.
func _draw_terrain_ghost() -> void:
	var cell: Vector3i = _current_target_cell()
	if cell == ObjectPlacementService3D.MISS:
		_drawn_terrain_cell = ObjectPlacementService3D.MISS
		_manager_or_create().clear()
		return
	var terrain_name: StringName = _session.selected_terrain_name
	if terrain_name.is_empty():
		_drawn_terrain_cell = ObjectPlacementService3D.MISS
		_manager_or_create().clear()
		return
	var terrain_service := _host.get_terrain_service_for_session(_session)
	if terrain_service == null:
		return
	var brush_shape := _host.get_brush_shape_for_session(_session)
	# Always redraw, including SINGLE. A manager.clear() triggered by a
	# transient miss/UI/validity change must not be able to leave the green
	# hidden while the same valid cell remains targeted; the pooled update is
	# a few quads, not a full rebuild.
	var cells: Array[Vector3i] = [cell]
	var terrain_3d := terrain_service as TerrainPlacementService3D
	if terrain_3d != null and terrain_3d.is_terrain_dragging_3d():
		var span := terrain_3d.preview_terrain_drag_3d(cell, brush_shape)
		if not span.is_empty():
			cells = span
	var segment: Dictionary = terrain_3d.get_terrain_paint_segment_3d() \
		if terrain_3d != null and brush_shape == PlacementEnums.ObjectTool.SINGLE else {}
	var valid: Dictionary = {}
	# A cell missing from the map reads as blocked, so every previewed cell needs
	# an entry even when there is only one.
	for paint_cell: Vector3i in cells:
		if segment.has(paint_cell):
			valid[paint_cell] = segment[paint_cell]
			continue
		valid[paint_cell] = terrain_service.validate_terrain_cell(
			terrain_name,
			paint_cell,
			_grid,
			_session.selected_terrain_entry,
			_session.selected_terrain_palette,
		).is_empty()
	var entry := _session.selected_terrain_entry
	# A painted segment marks the committed cells at their bases, not the new
	# top surfaces exposed by those same commits.
	_manager_or_create().show_cells(cells, valid,
		not segment.is_empty() or entry == null or not entry.stacks_on_occupied_cells)
	_drawn_terrain_cell = cells.back() if not segment.is_empty() else cell
	_drawn_terrain_shape = brush_shape


## Terrain paint cell (first empty above the surface), from the session's
## 3D positioner. Same authority the commit uses.
##
## Reads [member GridTargetingState.positioner_3d], not `positioner`: that field
## is the 2D positioner and stays null in a 3D level. The host's own
## `get_terrain_preview_cells_for_session` reads `targeting.positioner` and casts
## it to Node2D, which is why it returns nothing in 3D.
func _current_target_cell() -> Vector3i:
	if _session == null:
		return ObjectPlacementService3D.MISS
	var states := _session.get_states()
	if states == null or states.targeting == null:
		return ObjectPlacementService3D.MISS
	var positioner: Node = states.targeting.positioner_3d
	if positioner is GridPositioner3D:
		return (positioner as GridPositioner3D).get_terrain_target_cell_3d()
	return ObjectPlacementService3D.MISS


## True once the layer holds a live service and grid. Re-resolves when either was
## freed with its scene, so a reloaded level rebinds instead of drawing into a
## released grid.
func _ensure_configured() -> bool:
	if is_instance_valid(_service) and is_instance_valid(_grid):
		return true
	_service = null
	_grid = null
	if _host == null or _session == null:
		return false
	# Null until the host has a service, and the host does not re-bind consumers
	# when it gets one, so this is polled until it answers. The getter also binds
	# this session as the input session, which is why it is not called again once
	# a service is held.
	var service := _host.get_object_placement_service_3d_for_session(_session)
	if service == null:
		return false
	var grid: GridMap = null
	var states := _session.get_states()
	if states != null and states.targeting != null:
		grid = states.targeting.target_map_3d
	if grid == null:
		return false
	_service = service
	_grid = grid
	# Redraw on the next frame even if the preview cell has not moved, because
	# configure() rebuilds the pool and the pooled quads start hidden.
	_drawn_object_cell = ObjectPlacementService3D.MISS
	_drawn_terrain_cell = ObjectPlacementService3D.MISS
	_drawn_terrain_shape = -1
	_terrain_ghost_active = false
	_manager_or_create().configure(service, grid, service.get_settings())
	return true


## One line whenever the indicator's visibility inputs change, so a missing
## green quad can be traced to target/MISS/painting/manager state instead of
## guessed from the recording.
func _log_debug_state() -> void:
	if _session == null:
		return
	var debug_settings := _session.get_debug_settings()
	if debug_settings == null or not debug_settings.is_grid_positioner_logging_enabled(
			PlacementDebugSettings.GridPositionerLogMode.VISIBILITY):
		_debug_last_state = ""
		return
	var manager := _manager
	var state := "painting=%s target=%s visible=%d configured=%s" % [
		str(_host != null and _host.is_painting_terrain_for_session(_session)),
		str(_current_target_cell()),
		manager.get_visible_count() if is_instance_valid(manager) else -1,
		str(is_instance_valid(_service) and is_instance_valid(_grid)),
	]
	if state == _debug_last_state:
		return
	_debug_last_state = state
	PlacementLogger.verbose("[IndicatorLayer3D] %s" % state)


func _manager_or_create() -> IndicatorManager3D:
	if is_instance_valid(_manager):
		return _manager
	_manager = IndicatorManager3D.new()
	_manager.name = "IndicatorManager3D"
	add_child(_manager)
	return _manager


func _exit_tree() -> void:
	_manager = null
