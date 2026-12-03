## Self-wiring per-cell 3D indicator layer.
##
## Instance the scene as a peer of the positioner in a 3D level. Once the host
## has built its 3D object service this node mirrors the service's preview cell
## into the plugin's pooled per-cell quads (valid / blocked).
##
## No scene script and no manual [method IndicatorManager3D.configure] call are
## needed: the host owns the service and this layer's single indicator pool.
## Scene integrations read the same pool through the host getter.
##
## Resolution remains lazy for controller-owned sessions and services that
## arrive after the initial scene bind. In a zero-code scene the host composes
## its 3D GRID service before resolving consumers; the layer can use it at bind
## time, while the lazy lookup still supports externally supplied services.
##
## The manager is a child of this node, so scene content freed outside the
## placement lifecycle cannot leave the layer pointing at a freed manager
## (GH #1071): every use goes through [method _manager_or_create].
class_name IndicatorLayer3D
extends Node3D

var _host: GridPlacementHost
var _session: PlacementSession
## The 3D service, once the host has built or been given one.
var _service: ObjectPlacementService3D
var _grid: GridMap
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
		_draw_terrain_ghost()
		return
	if _terrain_ghost_active:
		_terrain_ghost_active = false
		_manager_or_create().clear()
	var cell: Vector3i = _service.get_preview_cell()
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
		_manager_or_create().clear()
		return
	var terrain_name: StringName = _session.selected_terrain_name
	if terrain_name.is_empty():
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
			var settings := _service.get_settings()
			cells = terrain_3d.stacked_paint_targets(terrain_name, _grid, span,
				settings.surface_scan_min_y, settings.surface_scan_max_y)
	var segment: Dictionary = terrain_3d.get_terrain_paint_segment_3d() \
		if terrain_3d != null and brush_shape == PlacementEnums.ObjectTool.SINGLE else {}
	update_terrain_cells(cells, terrain_name, segment)


## Draws scene-driven terrain candidates using the host selection's rules.
## Completed SINGLE segments carry the service's already-committed verdicts.
func update_terrain_cells(p_cells: Array[Vector3i], p_name: StringName,
		p_committed: Dictionary = {}) -> void:
	if not _ensure_configured():
		return
	var terrain := _host.get_terrain_service_for_session(_session) as TerrainPlacementService3D
	assert(terrain != null, "3D terrain feedback requires the host terrain service")
	var show_invalid := terrain.is_terrain_dragging_3d() \
		or _host.get_brush_shape_for_session(_session) == PlacementEnums.ObjectTool.SINGLE
	var valid: Dictionary = {}
	var shown: Array[Vector3i] = []
	for cell: Vector3i in p_cells:
		var allowed: bool = bool(p_committed[cell]) if p_committed.has(cell) else terrain.validate_terrain_cell(
			p_name, cell, _grid, _session.selected_terrain_entry, _session.selected_terrain_palette).is_empty()
		if allowed or show_invalid:
			shown.append(cell)
			valid[cell] = allowed
	# Terrain quads sit on the target cell's floor. A thin pad is that cell.
	# A full-height block raises the target to the cell above it.
	_manager_or_create().show_cells(shown, valid, true)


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


## The one indicator pool for this host and its scene integration.
func get_manager() -> IndicatorManager3D:
	_ensure_configured()
	return _manager_or_create()


func _manager_or_create() -> IndicatorManager3D:
	if is_instance_valid(_manager):
		return _manager
	_manager = IndicatorManager3D.new()
	_manager.name = "IndicatorManager3D"
	add_child(_manager)
	if _service != null and _grid != null:
		_manager.configure(_service, _grid, _service.get_settings())
	return _manager


func _exit_tree() -> void:
	_manager = null
