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

## Per-cell [BuildCost] of [member terrain_name] (the first planned cell's
## terrain) — set by the terrain service when the demolish is initiated.
## Kept for listeners that read one terrain's price; the refund itself uses
## [method planned_cost]. Null cost → no refund (legacy / no-cost terrains).
var build_cost: BuildCost = null

## Exact cost of the planned cells (see [method planned_cost]). Private: the
## services set it through [method _price_plan].
var _total_cost: BuildCost = null
## True once a service priced the plan, so a free plan (null cost) is told
## apart from a payload nobody priced.
var _priced: bool = false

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


## Effective cell count regardless of dimension. For a service-built payload
## this is the planned (to-be-erased) cell count, not the requested brush.
func cell_count() -> int:
	return cells_3d.size() if is_3d() else cells.size()


## The cost the refunder pool sees. For a payload from the terrain services:
## the sum of each planned cell's OWN [member TilePlacementEntry.build_cost],
## so empty, duplicate and non-demolishable brush cells are never refunded and
## a mixed brush refunds each terrain at its own price (#2091). The services
## re-price it just before erasing, so the confirmed refund matches the cells
## actually erased even if a listener changed the map. Null when no planned
## cell costs anything. A payload built by hand keeps the legacy price,
## [member build_cost] × [method cell_count].
func planned_cost() -> BuildCost:
	if _priced:
		return _total_cost
	if build_cost == null:
		return null
	return build_cost.multiplied(cell_count()) if cell_count() > 1 else build_cost


## Service-side: prices this payload's plan from per-cell costs (null entries
## are free). Called again before the erase if the plan shrank.
func _price_plan(p_per_cell: Array[BuildCost]) -> void:
	_priced = true
	_total_cost = _sum_costs(p_per_cell)


## Sums per-cell costs into one [BuildCost]. Null when none costs anything.
static func _sum_costs(p_costs: Array[BuildCost]) -> BuildCost:
	var total := BuildCost.new()
	var by_id: Dictionary = {}
	var any := false
	for cost: BuildCost in p_costs:
		if cost == null:
			continue
		any = true
		for entry: Dictionary in cost.entries:
			var id: Variant = entry.get("id")
			by_id[id] = int(by_id.get(id, 0)) + int(entry.get("quantity", 0))
		for currency_id: Variant in cost.currency:
			total.currency[currency_id] = int(total.currency.get(currency_id, 0)) + int(cost.currency[currency_id])
	if not any:
		return null
	for id: Variant in by_id:
		total.entries.append({id = id, quantity = by_id[id]})
	return total
