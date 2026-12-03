## Specialized [ManipulationData] for the terrain DEMOLISH action.
##
## Carries the terrain name, cells to erase, target map, and cell count
## for demolish operations. Exposes a [method veto] hook that listeners
## can call from the [signal PlacementState.pre_terrain_demolish] callback
## to cancel the demolition.
##
## Lifecycle (5.1.0-P):
## [codeblock]
## try_demolish_terrain:
##     status = STARTED
##     emit pre_terrain_demolish(data)   # listeners may call data.veto()
##     if data.vetoed:
##         status = CANCELED
##         return
##     erase_cells()
##     emit post_terrain_demolish(data)
##     emit post_terrain_removed(data)
##     status = FINISHED
## [/codeblock]
class_name TerrainDemolishData
extends ManipulationData

## The terrain name being demolished (e.g. "dungeon_floor").
## Resolved from the TileSet at erase time.
var terrain_name: StringName

## The grid cells to erase.
var cells: Array[Vector2i] = []

## The TileMapLayer where the terrain will be erased.
var target_map: TileMapLayer

## 3D variant: the GridMap cells to erase. Populated instead of [member cells]
## when the demolish targets a [GridMap]; build this shape with [method for_3d].
var cells_3d: Array[Vector3i] = []

## 3D variant: the GridMap where the terrain will be erased.
var target_map_3d: GridMap

## BuildCost snapshot for the demolish — set by terrain_placement_service when
## the demolish is initiated, so refunder pool has a stable value at handler time.
## Null cost → no refund (legacy / no-cost terrains), per AGENTS.md non-blocking policy.
var build_cost: BuildCost = null

func _init(
	p_manipulator: Node,
	p_source: Manipulatable,
	p_target: Manipulatable,
	p_action: PlacementEnums.Action,
	p_terrain_name: StringName,
	p_cells: Array[Vector2i],
	p_target_map: TileMapLayer,
):
	super(p_manipulator, p_source, p_target, p_action)
	terrain_name = p_terrain_name
	if p_cells != null and not p_cells.is_empty():
		cells = p_cells.duplicate()
	target_map = p_target_map


## Builds the 3D (GridMap) shape of this demolish payload. The veto contract,
## status lifecycle, and [BuildCost] handling are identical to 2D.
static func for_3d(
	p_terrain_name: StringName,
	p_cells: Array[Vector3i],
	p_grid_map: GridMap,
) -> TerrainDemolishData:
	var empty_2d: Array[Vector2i] = []
	var data := TerrainDemolishData.new(null, null, null, PlacementEnums.Action.DEMOLISH,
		p_terrain_name, empty_2d, null)
	if p_cells != null and not p_cells.is_empty():
		data.cells_3d = p_cells.duplicate()
	data.target_map_3d = p_grid_map
	return data


## True when this payload targets a [GridMap] (3D cells) rather than a
## [TileMapLayer] (2D cells).
func is_3d() -> bool:
	return target_map_3d != null or not cells_3d.is_empty()


## Effective cell count regardless of dimension; the refunder pool multiplies
## per-cell costs by this value.
func cell_count() -> int:
	return cells_3d.size() if is_3d() else cells.size()
