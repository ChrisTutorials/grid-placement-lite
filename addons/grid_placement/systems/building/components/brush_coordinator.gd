## Scene-free brush lifecycle coordinator. Owns [BrushState] and coordinates
## the start/complete/anchor/commit/cancel/paint sequence for terrain brushes,
## mirroring TerrainPlacementService2D and PlacementInputHandler
## (instance + configure) so behavior is swappable per-game by subclass.

## Paint outcomes are emitted by the terrain service. The coordinator emits
## the pending-fill preview cue after anchoring, without claiming a paint outcome.

## Usage:
## var coord := BrushCoordinator.new()
## coord.configure(states, terrain_service)
## coord.set_brush_shape(PlacementEnums.ObjectTool.LINE)
## coord.start_terrain_brush_drag()
## var report := coord.complete_terrain_brush()
class_name BrushCoordinator
# 6.0.0-211: extends BrushServiceContract so a 2D-typed reference does not
# leak into a 3D service group; the factory capability-checks before wiring.
extends BrushServiceContract

## Owned [BrushState]; [PlacementInputHandler] reads drag/pending flags to
## resolve InputIntents.
var brush_state: BrushState

## Injected dependencies (set by [method configure]).
var _states: PlacementStates
var _terrain_service: TerrainPlacementService2D
## Per-action cell cap forwarded to [BrushShapeGenerator]; synced from PlacementSettings.
var max_brush_cells: int = BrushShapeGenerator.MAX_BRUSH_CELLS

func _init() -> void:
	brush_state = BrushState.new()

## Injects the states and terrain service. Call once before use.
func configure(p_states: PlacementStates, p_terrain_service: TerrainServiceContract) -> void:
	_states = p_states
	# gbd-internal-3d-terrain-guard (6.0): the factory capability-gates
	# BrushCoordinator for DIMENSIONS_3D. A miswire that still reaches here gets
	# a deliberate diagnostic instead of a release-build cast failure.
	if p_terrain_service is TerrainPlacementService3D:
		_push_3d_guard_diagnostic()
		_terrain_service = null
		return
	# TerrainServiceContract lacks concrete methods like try_place_terrain_brush;
	# the assert guards silent null-on-cast-failure in test mocks.
	assert(p_terrain_service is TerrainPlacementService2D, "BrushCoordinator.configure expected TerrainPlacementService2D, got %s" % p_terrain_service.get_class())
	_terrain_service = p_terrain_service as TerrainPlacementService2D

## gbd-internal-3d-terrain-guard (6.0): diagnostic for a
## TerrainPlacementService3D wired to a BrushCoordinator. Factory paths
## capability-gate this; only a manual wire reaches it. Runtime-hardening
## lane.
func _push_3d_guard_diagnostic() -> void:
	var msg := ("[BrushCoordinator] Configuration rejected: terrain-brush placement "
		+ "is not supported in Grid Placement 6.0 for DIMENSIONS_3D sessions. "
		+ "PlacementServiceGroupFactory capability-gates BrushCoordinator attachment "
		+ "when settings.dimensions == DIMENSIONS_3D. If you reached this path, "
		+ "the brush has been miswired outside the factory. Supported 6.0 surface: "
		+ "2D terrain brush via TerrainPlacementService2D (TileMapLayer); "
		+ "3D object placement via TerrainPlacementService3D.try_place_terrain_by_name "
		+ "(GridMap, no brush coordination surface yet).")
	PlacementLogger.error(msg)
	PlacementLogger.error("[BrushCoordinator] 3D guard tripped: terrain-brush placement is unsupported in Grid Placement 6.0; see push_error for context.")

## Swaps the active [PlacementStates] for multi-session dispatch; a no-op in
## single-controller setups.
func set_states(p_states: PlacementStates) -> void:
	_states = p_states

# -- Brush shape ----------------------------------------------------

## Sets the current brush shape and cancels any pending shape or active drag.
func set_brush_shape(p_shape: int) -> void:
	brush_state.set_brush_shape(p_shape)

# -- Terrain brush drag ---------------------------------------------

## Starts a drag for LINE/RECTANGLE brush shapes at the current positioner
## cell. No-op when positioner or target_map is unavailable.
func start_terrain_brush_drag() -> void:
	# Log drag-start preconditions when positioner/target_map are null. The
	# original silent return masked the HTML5 "multi-build places nothing" case.
	# Behavior is unchanged: the early return stays for pre-bind callers.
	var positioner: Node2D = _get_positioner()
	var target_map: TileMapLayer = _get_target_map()
	if positioner == null:
		PlacementLogger.warn("[BrushCoordinator] start_terrain_brush_drag: no positioner wired (states.targeting.positioner is null); drag will not start.")
	if target_map == null:
		PlacementLogger.warn("[BrushCoordinator] start_terrain_brush_drag: no target TileMapLayer wired (states.targeting.target_map is null); drag will not start.")
	if positioner == null or target_map == null:
		return
	var cell: Vector2i = target_map.local_to_map(target_map.to_local(positioner.global_position))
	brush_state.start_terrain_drag(cell)
	PlacementLogger.debug("[BrushCoordinator] Brush drag started at %s" % str(cell))

## Completes a multi-cell terrain brush drag: generates cells from drag start
## to current cell and paints. Fails closed without a live drag or pending
## shape: cancel_all() zeroes the anchor, and completing from (0,0) would
## paint a phantom the user never drew.
func complete_terrain_brush() -> PlacementReport:
	if not brush_state.is_terrain_dragging() and not brush_state.is_pending():
		return _precondition_failure("No terrain drag is in progress.", _get_target_map())
	brush_state.complete_terrain_drag()
	return paint_with_current_brush()

## Completes a multi-cell terrain brush drag WITHOUT painting.
## [return] The generated cells (empty without a live drag or pending shape).
func complete_terrain_brush_dry() -> Array[Vector2i]:
	if not brush_state.is_terrain_dragging() and not brush_state.is_pending():
		return []
	var positioner: Node2D = _get_positioner()
	var target_map: TileMapLayer = _get_target_map()
	if positioner == null or target_map == null:
		brush_state.complete_terrain_drag()
		return []

	var current_cell: Vector2i = target_map.local_to_map(target_map.to_local(positioner.global_position))
	var cells: Array[Vector2i] = BrushShapeGenerator.generate(
		brush_state.get_brush_shape(),
		brush_state.get_drag_start(),
		current_cell,
		target_map,
		BrushShapeGenerator.FloodFillMode.SAME_TERRAIN,
		Rect2i(),
		-1,
		_max_cells(),
	)

	brush_state.complete_terrain_drag()
	return cells


# -- Pending shape (FLOOD_FILL anchor/commit) -----------------------

## Anchors a pending FLOOD_FILL at the current cell, computing and storing the
## fill region without mutating the world; a second confirm commits it.
func anchor_pending_terrain() -> void:
	var target_map: TileMapLayer = _get_target_map()
	var positioner: Node2D = _get_positioner()
	if target_map == null or positioner == null:
		return
	var anchor_cell: Vector2i = target_map.local_to_map(target_map.to_local(positioner.global_position))
	var cells: Array[Vector2i] = BrushShapeGenerator.generate(
		PlacementEnums.ObjectTool.FLOOD_FILL,
		anchor_cell,
		anchor_cell,
		target_map,
		BrushShapeGenerator.FloodFillMode.SAME_TERRAIN,
		Rect2i(),
		-1,
		_max_cells(),
	)
	if cells.is_empty():
		return
	brush_state.anchor_pending(brush_state.get_brush_shape(), anchor_cell, cells)
	_states.building.terrain_fill_pending.emit(_get_selected_terrain_name(), anchor_cell, cells.size())
	PlacementLogger.debug("[BrushCoordinator] Pending FLOOD_FILL anchored at %s, %d cells" % [str(anchor_cell), cells.size()])

## Commits the pending shape: paints the stored cells and discards pending state.
func commit_pending() -> PlacementReport:
	var cells: Array[Vector2i] = brush_state.get_pending_cells().duplicate()
	brush_state.commit_pending()
	PlacementLogger.debug("[BrushCoordinator] Committing pending shape %d cells" % cells.size())
	var report := _paint_cells(cells)
	if report != null and report.is_successful():
		brush_state.stamp_commit(cells, _get_selected_terrain_name())
	return report

## Cancels the pending shape with zero world mutation.
func cancel_pending() -> void:
	if not brush_state.is_pending():
		return
	PlacementLogger.debug("[BrushCoordinator] Canceling pending shape (%d cells)" % brush_state.get_pending_cells().size())
	brush_state.cancel_pending()

# -- Object LINE drag -----------------------------------------------

## Starts an object LINE drag at [param p_cell], separate from the terrain
## brush drag; tracks per-cell object multi-placement.
func start_object_line_drag(p_cell: Vector2i) -> void:
	brush_state.start_object_line_drag(p_cell)
	PlacementLogger.debug("[BrushCoordinator] Object LINE drag started at %s" % str(p_cell))

## Completes the object LINE drag (clears the drag-active flag, keeps the
## start cell for the completion flow to read).
func complete_object_line_drag() -> void:
	brush_state.complete_object_line_drag()

## Returns true while an object LINE drag is in progress.
func is_object_line_dragging() -> bool:
	return brush_state.is_object_line_dragging()

## Starts an object demolish box at the viewport-pixel [param p_anchor].
## The box selects placed objects by projected position and commits the
## whole deletion on release (or aborts it on cancel).
func start_demolish_box(p_anchor: Vector2) -> void:
	brush_state.start_demolish_box(p_anchor)
	PlacementLogger.debug("[BrushCoordinator] Demolish box started at %s" % str(p_anchor))

## Tracks the live marquee corner while the demolish box is active.
func update_demolish_box(p_current: Vector2) -> void:
	brush_state.update_demolish_box(p_current)

## Completes the demolish box (returns the lifecycle to IDLE).
func complete_demolish_box() -> void:
	brush_state.complete_demolish_box()

## Returns true while an object demolish box is in progress.
func is_demolish_box_active() -> bool:
	return brush_state.is_demolish_box_active()

## Returns the normalized (positive-size) demolish marquee rect.
func get_demolish_rect() -> Rect2:
	return brush_state.get_demolish_rect()

## Returns true while any press-drag-release gesture is in progress.
func is_any_drag_active() -> bool:
	return brush_state.is_any_drag_active()

# -- Bulk cancel ----------------------------------------------------

## Cancels all brush state (drag, pending, line drag). Used on mode exit.
func cancel_all() -> void:
	brush_state.cancel_all()

# -- Query methods (for host delegators) ----------------

## Returns true while a multi-cell brush drag is in progress.
func is_terrain_dragging() -> bool:
	return brush_state.is_terrain_dragging()

## Returns true when a pending shape is anchored and awaiting commit.
func is_pending() -> bool:
	return brush_state.is_pending()

## Returns the current brush shape enum value.
func get_brush_shape() -> int:
	return brush_state.get_brush_shape()

## Returns the current brush drag start cell.
func get_drag_start() -> Vector2i:
	return brush_state.get_drag_start()

## Returns the current pending-shape cells (for preview rendering).
func get_pending_cells() -> Array[Vector2i]:
	return brush_state.get_pending_cells()

## Returns the current object LINE drag start cell.
func get_object_line_drag_start() -> Vector2i:
	return brush_state.get_object_line_drag_start()

## Exposes the owned [BrushState] for [method PlacementInputHandler.resolve],
## which maps drag/pending state to an InputIntent.
func get_brush_state() -> BrushState:
	return brush_state

# -- Internal helpers -----------------------------------------------

## Core brush paint logic: resolves the selected terrain, generates brush cells
## from the positioner cell, and applies the multi-cell plan. Precondition
## failures return a report but do NOT emit the failed signal; the caller's
## delegator owns that.
func paint_with_current_brush() -> PlacementReport:
	var terrain_name: StringName = _get_selected_terrain_name()
	return _paint_cells_from_current_position(terrain_name)

## Paint helper for [method commit_pending]: paints a specific set of cells.
func _paint_cells(p_cells: Array[Vector2i]) -> PlacementReport:
	var target_map: TileMapLayer = _get_target_map()
	if target_map == null:
		return _precondition_failure("No target TileMapLayer available for terrain placement.", null)
	if _terrain_service == null:
		return _precondition_failure("TerrainPlacementService2D is not configured.", target_map)
	return _terrain_service.try_place_terrain_brush(
		p_cells, _get_selected_terrain_name(), target_map, _get_builder_owner(), _get_selected_terrain_entry(), _get_selected_terrain_palette())

## Generates cells from the positioner and delegates to the terrain service;
## missing dependencies return a precondition-failure report without emitting
## the failed signal.
func _paint_cells_from_current_position(p_terrain_name: StringName) -> PlacementReport:
	if p_terrain_name.is_empty():
		return _precondition_failure("No terrain is selected for brush placement.", null)

	var target_map: TileMapLayer = _get_target_map()
	if target_map == null:
		return _precondition_failure("No target TileMapLayer available for brush placement.", null)

	var positioner: Node2D = _get_positioner()
	if positioner == null:
		return _precondition_failure("No targeting positioner available for brush placement.", target_map)

	var current_cell: Vector2i = target_map.local_to_map(target_map.to_local(positioner.global_position))
	var shape: int = brush_state.get_brush_shape()
	var start_cell: Vector2i = brush_state.get_drag_start()
	# Reject over-budget drags before generating (mirrors the 3D fill path):
	# the user gets "Brush limit is N cells" instead of a silently capped prefix.
	# FLOOD_FILL estimates -1 (region-dependent) and keeps the generator's cap.
	var estimate: int = BrushShapeGenerator.estimate_cell_count(
		shape, start_cell, current_cell, _tile_shape_for(target_map))
	if estimate > _max_cells():
		return _precondition_failure(
			"Brush limit is %d cells. Use a smaller area." % _max_cells(), target_map)
	var cells: Array[Vector2i] = BrushShapeGenerator.generate(
		shape,
		start_cell,
		current_cell,
		target_map,
		BrushShapeGenerator.FloodFillMode.SAME_TERRAIN,
		Rect2i(),
		-1,
		_max_cells(),
	)

	if cells.is_empty():
		return _precondition_failure("Brush shape generated no cells.", target_map)

	if _terrain_service == null:
		return _precondition_failure("TerrainPlacementService2D is not configured.", target_map)
	var brush_report := _terrain_service.try_place_terrain_brush(
		cells, p_terrain_name, target_map, _get_builder_owner(), _get_selected_terrain_entry(), _get_selected_terrain_palette())
	if brush_report != null and brush_report.is_successful():
		brush_state.stamp_commit(cells, p_terrain_name)
	return brush_report

## Builds a precondition-failure [PlacementReport]; does NOT emit the failed
## signal (the caller's delegator owns that).
func _precondition_failure(p_message: String, p_target_map: TileMapLayer = null) -> PlacementReport:
	var f_ctx := PlacementBuildOrchestrator.PlacementFailureContext.new()
	f_ctx.builder_owner = _get_builder_owner()
	f_ctx.type = PlacementEnums.PlacementType.TERRAIN
	f_ctx.message = p_message
	f_ctx.target_map = p_target_map
	return PlacementBuildOrchestrator.report_precondition_failure(f_ctx)

func _get_target_map() -> TileMapLayer:
	return _states.targeting.target_map if _states and _states.targeting else null

func _get_positioner() -> Node2D:
	return _states.targeting.positioner if _states and _states.targeting else null

func _get_builder_owner() -> Node:
	return _states.building.get_owner() if _states and _states.building else null

## Reads the selected terrain name from [TerrainBrushContext]; with no context
## wired, behaves as if no terrain is selected.
func _get_selected_terrain_name() -> StringName:
	if _terrain_context != null:
		return _terrain_context.terrain_name
	return &""

func _max_cells() -> int:
	return clampi(max_brush_cells, 1, BrushShapeGenerator.MAX_BRUSH_CELLS)

func _tile_shape_for(p_map: TileMapLayer) -> int:
	if p_map != null and p_map.tile_set != null:
		return p_map.tile_set.tile_shape
	return TileSet.TILE_SHAPE_SQUARE

## Typed terrain selection state shared between host, building system, and
## coordinator; replaces legacy Callable providers so consumers stay statically typed.
var _terrain_context: TerrainBrushContext

## Injects the typed terrain selection context so the coordinator reads the
## same name/entry/palette triple as the rest of the pipeline.
func set_terrain_context(p_context: TerrainBrushContext) -> void:
	_terrain_context = p_context

func _get_selected_terrain_entry() -> TilePlacementEntry:
	if _terrain_context != null:
		return _terrain_context.terrain_entry
	return null

func _get_selected_terrain_palette() -> TerrainPalette:
	if _terrain_context != null:
		return _terrain_context.terrain_palette
	return null

# --- 6.0.0-211 BrushServiceContract implementation --------------------
func supported_dimensions() -> int:
	# 2D-only brush lifecycle; no 3D counterpart yet.
	return BrushServiceContract.DIMENSION_2D

func get_runtime_issues() -> Array[String]:
	# Scene-free; lifecycle issues flow through PlacementServiceGroup. Default empty.
	return []

## Swaps the owned [BrushState] for per-session dispatch so one player's drag/
## pending state cannot leak into another's preview or intent resolution. The
## previous state is cancelled first, except on a no-op re-activate with the
## same instance, to avoid wiping an in-progress drag.
func set_session_brush_state(p_state: BrushState) -> void:
	if p_state == null:
		PlacementLogger.error("[BrushCoordinator] set_session_brush_state: null state; brush lifecycle will be reset")
		brush_state.cancel_all()
		brush_state = BrushState.new()
		return
	if p_state != brush_state:
		brush_state.cancel_all()
	brush_state = p_state
