## Utility for saving and loading painted terrain cells on TileMapLayer nodes.
##
## Terrain paint data (set via [method TileMapLayer.set_cells_terrain_connect])
## is ephemeral — it lives only on the live TileMapLayer and is lost on scene
## reload. This class provides [method save_terrain] and [method load_terrain]
## to serialize/deserialize terrain cell data so painted terrain survives
## across sessions.
##
## Each cell record captures (cell, terrain_set, terrain) — the three values
## needed to restore via [method TileMapLayer.set_cells_terrain_connect].
## The TileSet is assumed to be the same resource used at paint time;
## terrain indices are scoped to that TileSet.
##
## Usage:
##   # Save
##   TerrainPersistence.save_terrain(tile_map, "user://terrain_save.res")
##   # Load
##   TerrainPersistence.load_terrain(tile_map, "user://terrain_save.res")
##
## [b]Authority contract:[/b] these save/load helpers are a convenience for
## plugin placement bookkeeping. The game owns its save file and must not persist
## the same terrain fact authoritatively in two places; do not call both this
## helper and the game save for the same terrain.
class_name TerrainPersistence
extends RefCounted


## Saves all terrain-painted cells from [param p_tile_map] to a
## [TerrainSaveData] resource at [param p_path].
##
## Iterates [method TileMapLayer.get_used_cells] and records every cell
## whose [member TileData.terrain_set] is >= 0 (terrain-painted).
##
## [param p_tile_map]  TileMapLayer to scan for terrain-painted cells.
## [param p_path]      File path for the saved .tres/.res (e.g. "user://terrain.res").
##
## [returns] [enum Error] — [code]OK[/code] on success, [code]ERR_INVALID_PARAMETER[/code]
##           when the tile map is null or has no TileSet.
static func save_terrain(p_tile_map: TileMapLayer, p_path: String) -> Error:
	if p_tile_map == null:
		PlacementLogger.error("[TerrainPersistence] save_terrain: p_tile_map is null")
		return ERR_INVALID_PARAMETER

	if p_tile_map.tile_set == null:
		PlacementLogger.error("[TerrainPersistence] save_terrain: TileMapLayer has no TileSet")
		return ERR_INVALID_PARAMETER

	var save_data := TerrainSaveData.new()
	save_data.source_layer_path = p_tile_map.get_path()

	for cell: Vector2i in p_tile_map.get_used_cells():
		var tile_data := p_tile_map.get_cell_tile_data(cell)
		if tile_data == null:
			continue

		# Only save terrain-painted cells (terrain_set >= 0).
		# Cells placed via direct tile ID (terrain_set == -1) are not terrain data.
		var terrain_set: int = tile_data.terrain_set
		if terrain_set < 0:
			continue

		var terrain: int = tile_data.terrain
		save_data.add_cell(cell, terrain_set, terrain)

	var result := ResourceSaver.save(save_data, p_path)
	if result != OK:
		PlacementLogger.error("[TerrainPersistence] save_terrain: ResourceSaver.save failed with error %d (path=%s)" % [result, p_path])
	return result


## Loads terrain-painted cells from a [TerrainSaveData] resource at [param p_path]
## and restores them onto [param p_tile_map] via
## [method TileMapLayer.set_cells_terrain_connect].
##
## Cells are grouped by (terrain_set, terrain) for efficient bulk painting.
##
## [param p_tile_map]  TileMapLayer to paint terrain cells onto.
## [param p_path]      File path to a previously saved .tres/.res.
##
## [returns] [enum Error] — [code]OK[/code] on success,
##           [code]ERR_FILE_NOT_FOUND[/code] when the file is missing,
##           [code]ERR_PARSE_ERROR[/code] when the file is corrupt.
static func load_terrain(p_tile_map: TileMapLayer, p_path: String) -> Error:
	if p_tile_map == null:
		PlacementLogger.error("[TerrainPersistence] load_terrain: p_tile_map is null")
		return ERR_INVALID_PARAMETER

	if not FileAccess.file_exists(p_path):
		return ERR_FILE_NOT_FOUND

	var loaded: Resource = ResourceLoader.load(p_path, "", ResourceLoader.CACHE_MODE_REPLACE)
	if loaded == null:
		PlacementLogger.error("[TerrainPersistence] load_terrain: failed to load resource from %s" % p_path)
		return ERR_PARSE_ERROR

	if not loaded is TerrainSaveData:
		PlacementLogger.error("[TerrainPersistence] load_terrain: loaded resource is not TerrainSaveData (got %s)" % loaded.get_class())
		return ERR_PARSE_ERROR

	var save_data := loaded as TerrainSaveData
	if save_data.is_empty():
		return OK

	_gate_format_version(save_data.format_version)

	_paint_grouped_cells(p_tile_map, _group_cells_by_terrain(save_data.as_typed_records()))
	return OK


## Saves all terrain-painted cells from all TileMapLayers tracked by
## [param p_targeting_state] to a single [TerrainSaveData] resource.
##
## Each cell record includes a "layer" key with the TileMapLayer's node path
## so [method load_all_terrain] can restore cells to the correct layer.
##
## [param p_targeting_state]  GridTargetingState with a populated [member maps] array.
## [param p_path]             File path for the saved .tres/.res.
##
## [returns] [enum Error] — [code]OK[/code] on success,
##           [code]ERR_INVALID_PARAMETER[/code] when targeting state is null
##           or has no maps.
static func save_all_terrain(p_targeting_state: GridTargetingState, p_path: String) -> Error:
	if p_targeting_state == null:
		PlacementLogger.error("[TerrainPersistence] save_all_terrain: p_targeting_state is null")
		return ERR_INVALID_PARAMETER

	if p_targeting_state.maps.is_empty():
		return ERR_INVALID_PARAMETER

	var save_data := TerrainSaveData.new()

	for map: TileMapLayer in p_targeting_state.maps:
		if map == null or map.tile_set == null:
			continue
		var layer_path := map.get_path()

		for cell: Vector2i in map.get_used_cells():
			var tile_data := map.get_cell_tile_data(cell)
			if tile_data == null:
				continue
			var terrain_set: int = tile_data.terrain_set
			if terrain_set < 0:
				continue
			save_data.add_cell(cell, terrain_set, tile_data.terrain, layer_path)

	var result := ResourceSaver.save(save_data, p_path)
	if result != OK:
		PlacementLogger.error("[TerrainPersistence] save_all_terrain: ResourceSaver.save failed with error %d" % result)
	return result


## Loads terrain-painted cells from [param p_path] and restores them to the
## correct TileMapLayers tracked by [param p_targeting_state].
##
## Cells are dispatched to their source layer based on the "layer" key
## written by [method save_all_terrain]. Cells without a "layer" key
## (saved via [method save_terrain]) are painted onto the first available map.
##
## For targeted single-layer restore, use [method load_terrain] directly.
##
## [param p_targeting_state]  GridTargetingState with TileMapLayers.
## [param p_path]             File path to a previously saved .tres/.res.
##
## [returns] [enum Error] — [code]OK[/code] on success,
##           [code]ERR_FILE_NOT_FOUND[/code] when the file is missing,
##           [code]ERR_PARSE_ERROR[/code] when the file is corrupt.
static func load_all_terrain(p_targeting_state: GridTargetingState, p_path: String) -> Error:
	if p_targeting_state == null:
		PlacementLogger.error("[TerrainPersistence] load_all_terrain: p_targeting_state is null")
		return ERR_INVALID_PARAMETER

	if p_targeting_state.maps.is_empty():
		return ERR_INVALID_PARAMETER

	if not FileAccess.file_exists(p_path):
		return ERR_FILE_NOT_FOUND

	var loaded: Resource = ResourceLoader.load(p_path, "", ResourceLoader.CACHE_MODE_REPLACE)
	if loaded == null:
		return ERR_PARSE_ERROR

	if not loaded is TerrainSaveData:
		return ERR_PARSE_ERROR

	var save_data := loaded as TerrainSaveData
	if save_data.is_empty():
		return OK

	_gate_format_version(save_data.format_version)

	# Build a path → map lookup for dispatching cells to the correct layer.
	# Cast to String: map.get_path() returns NodePath, but saved entries
	# store layer as String. Godot 4 hashes dict keys by type — a NodePath
	# key won't match a String lookup.
	var map_by_path: Dictionary = {}
	for map: TileMapLayer in p_targeting_state.maps:
		if map == null:
			continue
		map_by_path[str(map.get_path())] = map

	# Partition cells by layer, then group each layer by terrain.
	# Use typed records so the grouping helper stays statically typed
	# from this load path.
	var cells_by_layer: Dictionary = {}  # key: layer_path, value: Array[TerrainSaveData.TerrainCellRecord]
	var unlayered_cells: Array[TerrainSaveData.TerrainCellRecord] = []

	for rec: TerrainSaveData.TerrainCellRecord in save_data.as_typed_records():
		if rec.layer.is_empty():
			unlayered_cells.append(rec)
			continue
		if not cells_by_layer.has(rec.layer):
			cells_by_layer[rec.layer] = []
		cells_by_layer[rec.layer].append(rec)

	# Paint cells onto their source layers.
	for layer_path in cells_by_layer:
		var target_map: TileMapLayer = map_by_path.get(layer_path, null)
		if target_map == null:
			PlacementLogger.warn("[TerrainPersistence] load_all_terrain: no matching TileMapLayer for path %s — skipping %d cells" % [layer_path, cells_by_layer[layer_path].size()])
			continue
		_paint_grouped_cells(target_map, _group_cells_by_terrain(cells_by_layer[layer_path]))

	# Unlayered cells (from save_terrain, not save_all_terrain) go to the first available map.
	if not unlayered_cells.is_empty():
		var fallback_map: TileMapLayer = null
		for map: TileMapLayer in p_targeting_state.maps:
			if map != null:
				fallback_map = map
				break
		if fallback_map == null:
			PlacementLogger.warn("[TerrainPersistence] load_all_terrain: no available TileMapLayer — skipping %d unlayered cells" % unlayered_cells.size())
		else:
			_paint_grouped_cells(fallback_map, _group_cells_by_terrain(unlayered_cells))

	return OK


#region Private Helpers

## Gate that asserts the save-file format version is compatible.
## Tolerates an absent field (version 0 = pre-format_version save, treated as v1
## silently). When a future 6.x minor adds a new cell-record shape, increment
## [member TerrainSaveData.format_version] and branch here.
static func _gate_format_version(p_version: int) -> void:
	if p_version == 0:
		# Pre-format_version save — treat as v1 silently.
		return
	if p_version > 1:
		PlacementLogger.warn("[TerrainPersistence] save file format_version is %d (this loader expects v1) — data may be incomplete" % p_version)


## Groups cell entries by (terrain_set, terrain) for efficient bulk painting.
## Accepts typed [TerrainSaveData.TerrainCellRecord] values. Returns a
## Dictionary where keys are "set_index" strings and values are
## {"set": int, "terrain": int, "cells": Array[Vector2i]}.
static func _group_cells_by_terrain(p_records: Array[TerrainSaveData.TerrainCellRecord]) -> Dictionary:
	var groups: Dictionary = {}
	for rec: TerrainSaveData.TerrainCellRecord in p_records:
		if rec.terrain_set < 0 or rec.terrain < 0:
			continue
		var key := "%d_%d" % [rec.terrain_set, rec.terrain]
		if not groups.has(key):
			groups[key] = {"set": rec.terrain_set, "terrain": rec.terrain, "cells": []}
		groups[key]["cells"].append(rec.cell)
	return groups


## Paints grouped terrain cells onto [param p_tile_map].
static func _paint_grouped_cells(p_tile_map: TileMapLayer, p_groups: Dictionary) -> void:
	for key in p_groups:
		var group: Dictionary = p_groups[key]
		p_tile_map.set_cells_terrain_connect(group["cells"], group["set"], group["terrain"], false)
	# Trigger redraw so terrain appears immediately after load
	# (matches TerrainTilePainter.apply_plan convention).
	p_tile_map.update_internals()

#endregion
