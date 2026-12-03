## A paintable terrain: a TileSet terrain name plus its painting options.
##
## Add entries to a [TerrainPalette] or a [PlacementCatalog].
## [codeblock]
## var entry := TilePlacementEntry.new()
## entry.terrain_name = &"dungeon_floor"
## entry.icon = preload("res://art/icon.png")
## [/codeblock]
class_name TilePlacementEntry
extends PlacementEntry

# Inherits PlacementEntry.placement_rules typed as Array[PlacementRule].
# TilePaintRules stored there are valid PlacementRules; use
# `rule is TilePaintRule` or `rule as TilePaintRule` to access tile-specific
# methods.

@export_group("Terrain")
## The terrain's name in the TileSet. Must match
## [method TileSet.get_terrain_name] exactly.
@export var terrain_name: StringName

## Optional name of the TileMapLayer node to paint on, such as
## [code]&"Fences"[/code]. Use it so fences or walls go on their own layer and
## do not replace the ground under them. The layer must be listed in
## [member PlacementLevelContext.maps]. Leave empty to paint on the level's
## target map. Overrides [member TerrainPalette.default_target_layer_name].
@export var target_layer_name: StringName = &""

## When on, demolish mode can erase this terrain. Leave off for ground such
## as grass or snow; turn on for removable features such as fences.
@export var demolishable: bool = false

## When on, a 3D paint aimed at a full-height block lands on the first free
## cell above that column. A thin pad is climbed too, unless a
## [TerrainStackRule3D] is on this entry: that rule replaces a thin slab and
## stacks only on full-height blocks. The block still fills one whole cell.
## A mesh shorter than the cell leaves an air gap under that block. Objects
## sit on the mesh top. A block cannot stand on an object. Ground slabs leave
## this off and paint in place.
## Read it through [method builds_on_thin_tiles] and
## [method TerrainPlacementService3D.stacked_cell].
@export var stacks_on_occupied_cells: bool = false

## When on, this terrain paints only where a tile already is, or in the cell
## directly above one. A thin pad counts as that ground. An empty column is
## refused. Off by default, so the tile can be the base on bare grid.
@export var require_existing_ground: bool = false

## True when a stacking paint should climb a thin occupied cell. A
## [TerrainStackRule3D] keeps the thin cell as the paint target, because that
## rule would refuse the cell above a slab that is not a full block.
func builds_on_thin_tiles() -> bool:
	if not stacks_on_occupied_cells:
		return false
	for rule in placement_rules:
		if rule is TerrainStackRule3D:
			return false
	return true

@export_group("Display")
## Optional color shown in the palette when the entry has no icon. Leave
## transparent to use the terrain color from the TileSet (2D) or the
## MeshLibrary material (3D). Set it when that color cannot be read, such as
## for a GridMap item that uses a shader.
@export var swatch_color: Color = Color(0, 0, 0, 0)

## True when [member swatch_color] is configured (any non-transparent color).
func has_swatch_color() -> bool:
	return swatch_color.a > 0.0

@export_group("Cost & Tools")
## Optional cost refunded when this terrain is demolished.
@export var build_cost: BuildCost

## Brush tools allowed for this terrain. Leave empty to allow every tool.
## Leave out tools that cannot work with this terrain's rules, such as
## rectangle outline for walls that need neighbors.
@export var supported_terrain_tools: Array[PlacementEnums.ObjectTool] = []

func get_display_name() -> StringName:
	return terrain_name

## Resolved tool set: the entry list when configured, else [param p_fallback].
## Callers intersect with the dimensional set (an entry cannot enable Flood
## fill where no backend exists).
func resolve_terrain_tools(p_fallback: Array[PlacementEnums.ObjectTool]) -> Array[PlacementEnums.ObjectTool]:
	if supported_terrain_tools.is_empty():
		return p_fallback
	return supported_terrain_tools.duplicate()

## Returns true if this entry has all required fields configured.
func is_valid() -> bool:
	return not terrain_name.is_empty()

## Returns the color for this terrain from a TileSet, or Color.GRAY as fallback.
func get_color_from_tileset(p_tileset: TileSet) -> Color:
	if not p_tileset or terrain_name.is_empty():
		return Color.GRAY
	for s in p_tileset.get_terrain_sets_count():
		for t in p_tileset.get_terrains_count(s):
			if p_tileset.get_terrain_name(s, t) == terrain_name:
				return p_tileset.get_terrain_color(s, t)
	return Color.GRAY
