## Specialized [ManipulationData] for the TERRAIN action.
##
## Carries the terrain name, resolved terrain set/terrain, target cell, and target map
## for painting operations. Exposes a [method veto] hook that listeners can call from
## the [signal PlacementState.pre_terrain_paint] callback to cancel the paint.
##
## Lifecycle (5.1.0-G):
## [codeblock]
## try_place_terrain_by_name:
##     status = STARTED
##     emit pre_terrain_paint(data)   # listeners may call data.veto()
##     if data.vetoed:
##         status = CANCELED
##         return
##     apply_plan()
##     status = FINISHED
## [/codeblock]
class_name TerrainPaintData
extends ManipulationData

## The terrain name to be painted (e.g. "dungeon_floor").
## This is the single source of truth for terrain identification.
var terrain_name: StringName

## The resolved terrain set index from the TileSet.
var terrain_set: int = -1

## The resolved terrain index within the terrain set.
var terrain: int = -1

## The grid cell where the terrain will be painted.
## This enables per-cell cost deduction, undo journaling, and effects.
var terrain_cell: Vector2i

## The TileMapLayer where the terrain will be painted.
var target_map: TileMapLayer

func _init(
    p_manipulator: Node,
    p_source: Manipulatable,
    p_target: Manipulatable,
    p_action: PlacementEnums.Action,
    p_terrain_name: StringName,
    p_terrain_cell: Vector2i,
    p_target_map: TileMapLayer,
):
	super(p_manipulator, p_source, p_target, p_action)
	terrain_name = p_terrain_name
	terrain_cell = p_terrain_cell
	target_map = p_target_map
