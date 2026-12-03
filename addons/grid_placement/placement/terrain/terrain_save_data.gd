## Saved terrain paint for a TileMapLayer.
##
## Each entry in [member terrain_cells] records one painted cell. Use
## [TerrainPersistence] to save and load a map.
## [codeblock]
## var data = TerrainSaveData.new()
## data.add_cell(Vector2i(3, 4), 0, 1)
## ResourceSaver.save(data, "user://terrain_save.res")
## [/codeblock]
class_name TerrainSaveData
extends Resource

## Read-only view of one saved cell.
class TerrainCellRecord extends RefCounted:
	var cell: Vector2i = Vector2i.ZERO
	var terrain_set: int = -1
	var terrain: int = -1
	var layer: String = ""


## One dictionary per painted cell, with these keys:
## - "x" (int) — cell x coordinate
## - "y" (int) — cell y coordinate
## - "terrain_set" (int) — terrain set index in the TileSet
## - "terrain" (int) — terrain index within the terrain set
## - "layer" (String, optional) — source TileMapLayer node path
@export var terrain_cells: Array[Dictionary] = []

## Path from the scene root to the TileMapLayer these cells came from. For
## reference only; loading does not need it.
@export var source_layer_path: String = ""

## Version of the save format, so newer versions of the plugin can still
## read older saves.
@export var format_version: int = 1


## Adds a cell record to the save data.
## [param p_layer] Optional node path of the source TileMapLayer (used by
## [method TerrainPersistence.save_all_terrain] for multi-layer saves).
func add_cell(p_cell: Vector2i, p_terrain_set: int, p_terrain: int, p_layer: String = "") -> void:
	var entry: Dictionary = {
		"x": p_cell.x,
		"y": p_cell.y,
		"terrain_set": p_terrain_set,
		"terrain": p_terrain,
	}
	if not p_layer.is_empty():
		entry["layer"] = p_layer
	terrain_cells.append(entry)


## Converts the wire-format [member terrain_cells] into a typed array
## of [TerrainCellRecord] for runtime consumers. The conversion is
## pure (no copy of the underlying dictionary), so callers can index
## the typed records without re-allocating the persistent data.
func as_typed_records() -> Array[TerrainCellRecord]:
	var typed: Array[TerrainCellRecord] = []
	for entry: Dictionary in terrain_cells:
		var rec := _record_from_entry(entry)
		if rec != null:
			typed.append(rec)
	return typed


## Coerces one wire-format entry, or returns null (loudly) when a value
## has the wrong type — a hand-edited save must lose that record, never
## error or mint a phantom (0,0) cell / misrouted layer.
static func _record_from_entry(p_entry: Dictionary) -> TerrainCellRecord:
	var x: Variant = p_entry.get("x", 0)
	var y: Variant = p_entry.get("y", 0)
	var set_index: Variant = p_entry.get("terrain_set", -1)
	var terrain_index: Variant = p_entry.get("terrain", -1)
	var layer: Variant = p_entry.get("layer", "")
	if not (x is int) or not (y is int) or not (set_index is int) \
		or not (terrain_index is int) or not (layer is String):
		PlacementLogger.error("TerrainSaveData: malformed cell record %s; skipping." % str(p_entry))
		return null
	var rec := TerrainCellRecord.new()
	rec.cell = Vector2i(x, y)
	rec.terrain_set = set_index
	rec.terrain = terrain_index
	rec.layer = layer
	return rec


## Returns true when the save data is empty (no terrain painted).
func is_empty() -> bool:
	return terrain_cells.is_empty()


## Clears all stored cell records.
func clear() -> void:
	terrain_cells.clear()
