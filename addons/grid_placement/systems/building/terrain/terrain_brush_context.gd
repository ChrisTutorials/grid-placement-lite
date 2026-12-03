## Carries the currently-selected terrain for one brush stroke: its name, the
## TilePlacementEntry to paint, and the TerrainPalette it came from. A null/empty
## context (is_empty() == true) means no terrain is selected.

class_name TerrainBrushContext
extends RefCounted

var terrain_name: StringName = &""
var terrain_entry: TilePlacementEntry
var terrain_palette: TerrainPalette


func clear() -> void:
	terrain_name = &""
	terrain_entry = null
	terrain_palette = null


func is_empty() -> bool:
	return terrain_name.is_empty()
