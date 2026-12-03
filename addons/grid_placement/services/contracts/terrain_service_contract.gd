## Adapter/contract interface for the terrain placement service (6.0.0-S).
##
## 6.0.0-211: object-capability contract that the host queries instead
## of checking `is TerrainPlacementService2D` or `is TerrainPlacementService3D`.
## The hosted implementation injects the concrete service (2D or 3D) via
## [PlacementServiceGroup.register_terrain]; the rest of the host and the
## service group only ever hold the contract type.
##
## Capabilities express which dimensions the implementation supports; the
## factory consults them so a 3D group never silently gets attached to a
## 2D-only brush flow.
class_name TerrainServiceContract
extends RefCounted

## Bitmask-style capability flags. Concrete services override this.
func supported_dimensions() -> int:
	return 0

## Runtime state shared by both dimensions: the bound session's building
## and targeting state, the host's settings, and the catalog.
var _building_state: PlacementState
var _targeting_state: GridTargetingState
var _building_settings: PlacementSettings
var _catalog: PlacementCatalog

## Wires the service to the session's runtime state and the host settings.
func configure(p_states: PlacementStates, p_settings: PlacementSettings) -> void:
	set_states(p_states)
	_building_settings = p_settings

## Rebinds the session state for multi-session dispatch (host swap path).
## Settings stay host-scoped.
func set_states(p_states: PlacementStates) -> void:
	_building_state = p_states.building if p_states else null
	_targeting_state = p_states.targeting if p_states else null

## Rebinds the targeting state (the fallback target map comes from it).
func set_targeting_state(p_ts: GridTargetingState) -> void:
	_targeting_state = p_ts

## Sets the catalog terrain names resolve against.
func set_catalog(p_catalog: PlacementCatalog) -> void:
	_catalog = p_catalog

## Disposes any retained state. Optional; default is a no-op.
func dispose() -> void:
	pass

## Per-action cell cap for terrain shapes. The host syncs it from settings;
## services clamp generation to it. Declared here (not per implementation)
## so the host can sync dimension-dispatched services through this type.
var max_brush_cells: int = BrushShapeGenerator.MAX_BRUSH_CELLS

## Starts a 3D terrain drag at [param p_start]. 2D-only services do not
## implement drag tracking; the default errors so miswiring surfaces
## instead of silently dropping the gesture.
func start_terrain_drag_3d(_p_start: Vector3i, _p_owner: Node = null) -> void:
	PlacementLogger.error("TerrainServiceContract: start_terrain_drag_3d() not implemented")

## Resets feedback before the next continuous 3D paint segment.
func begin_terrain_paint_segment_3d() -> void:
	PlacementLogger.error("TerrainServiceContract: begin_terrain_paint_segment_3d() not implemented")

## Returns true while a 3D terrain drag is in progress.
func is_terrain_dragging_3d() -> bool:
	return false

## Cancels the 3D terrain drag without painting; a non-null owner must match.
func cancel_terrain_drag_3d(_p_owner: Node = null) -> void:
	pass

## Generates the pending 3D shape cells without mutating the world.
func preview_terrain_drag_3d(_p_current: Vector3i, _p_shape: int) -> Array[Vector3i]:
	return []

## Ends the 3D terrain drag and returns the generated shape cells.
func take_terrain_drag_cells_3d(_p_end: Vector3i, _p_shape: int) -> Array[Vector3i]:
	PlacementLogger.error("TerrainServiceContract: take_terrain_drag_cells_3d() not implemented")
	return []

## Commits the 3D terrain drag: paints the generated shape with
## game-authored rule evaluation.
func complete_terrain_drag_3d(
	_p_end: Vector3i,
	_p_shape: int,
	_p_terrain_name: StringName,
	_p_target_map: GridMap = null,
	_p_entry: TilePlacementEntry = null,
	_p_palette: TerrainPalette = null,
) -> PlacementReport:
	PlacementLogger.error("TerrainServiceContract: complete_terrain_drag_3d() not implemented")
	return null


## The bound session's placer (the actor node), or null when actor-free.
func _get_owner() -> Node:
	return _building_state.get_owner() if _building_state else null


## Routes a terrain outcome to action_performed: [PlacementActionLog] is the
## single surface that reports build results, for both dimensions.
func _emit_terrain_action(
	p_report: PlacementReport,
	p_build_type: PlacementEnums.PlacementType,
	p_terrain_name: StringName = &"",
	p_terrain_cell: Vector2i = PlacementActionData.INVALID_CELL,
	p_terrain_cell_count: int = 0,
) -> void:
	if _building_state == null:
		return
	_building_state.action_performed.emit(PlacementActionData.build_terrain_action(
		p_report, p_build_type, p_terrain_name, p_terrain_cell, p_terrain_cell_count))


## Routes terrain-demolish outcomes to post_terrain_demolish (success only)
## and action_performed so the log records DEMOLISH like object demolish.
func _notify_terrain_demolish(p_data: TerrainDemolishData) -> void:
	if _building_state == null or p_data == null:
		return
	_building_state.notify_terrain_demolish(p_data)
