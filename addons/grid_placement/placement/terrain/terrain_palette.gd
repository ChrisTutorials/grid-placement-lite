## A set of terrains players can paint, such as "Dungeon Pack".
##
## Only terrains listed in [member entries] are offered. Everything else about
## a terrain (its tiles, color, and connections) still comes from the
## TileSet, matched by name when painting.
## [codeblock]
## var floor_entry := TilePlacementEntry.new()
## floor_entry.terrain_name = &"dungeon_floor"
## var wall_entry := TilePlacementEntry.new()
## wall_entry.terrain_name = &"stone_wall"
##
## var palette := TerrainPalette.new()
## palette.display_name = &"Dungeon Pack"
## palette.entries = [floor_entry, wall_entry]
## [/codeblock]
class_name TerrainPalette
extends Resource

@export_group("Identity")
## Name shown in the UI.
@export var display_name: StringName

## Optional icon shown in the UI.
@export var icon: Texture2D

@export_group("Rules")
## Rules checked when painting any terrain in this palette.
@export var placement_rules: Array[TilePaintRule] = []

## When on, [member PlacementSettings.base_tile_paint_rules] are skipped for
## this palette.
@export var ignore_base_rules: bool = false

@export_group("Entries")
## The terrains players can paint. Each name must match a terrain in the
## target map's TileSet.
@export var entries: Array[TilePlacementEntry] = []

## Optional TileMapLayer name, such as [code]&"Fences"[/code], that every
## terrain in this palette paints on. An entry's own
## [member TilePlacementEntry.target_layer_name] takes priority. Leave empty to
## paint on the level's target map.
@export var default_target_layer_name: StringName = &""

func get_editor_issues() -> Array[String]:
	var issues: Array[String] = []
	if entries.is_empty():
		issues.append("TerrainPalette has no terrain entries configured.")
	for entry in entries:
		if entry == null:
			issues.append("TerrainPalette contains a null TilePlacementEntry.")
		elif entry.terrain_name.is_empty():
			issues.append("TerrainPalette contains a TilePlacementEntry with an empty terrain name.")
	return issues

## Returns all configured terrain entries.
func get_entries() -> Array[TilePlacementEntry]:
	var result: Array[TilePlacementEntry] = []
	for entry in entries:
		if entry != null:
			result.append(entry)
	# 6.0.0: register the local entries into the central IdRegistry
	# under DOMAIN_TERRAIN so spend-side assert_known catches typos.
	for entry in entries:
		if entry != null and not entry.terrain_name.is_empty():
			IdRegistry.register(IdRegistry.DOMAIN_TERRAIN, entry.terrain_name, entry)
	return result
