## Single resolver for the TileMapLayer a terrain paints onto.
##
## Both the host targeting/preview path (GridPlacementHost) and the paint
## service (TerrainPlacementService2D) call this, so a ghost always previews on
## the same layer its commit will paint. Resolution order:
## entry [member TilePlacementEntry.target_layer_name] ->
## palette [member TerrainPalette.default_target_layer_name] -> default map.
##
## The resolver never invents a new authority: it reads entry/palette data that
## the game authored and the maps the session declared in
## [member GridTargetingState.maps].
class_name TerrainLayerRouting
extends RefCounted


static func resolve(
	p_maps: Array,
	p_entry: TilePlacementEntry,
	p_palette: TerrainPalette,
	p_terrain_name: StringName,
	p_default: TileMapLayer,
	p_warn_source: String = "TerrainLayerRouting",
) -> TileMapLayer:
	if p_default == null:
		return null
	var wanted: StringName = &""
	var terrain := p_terrain_name
	if p_entry != null:
		if terrain.is_empty():
			terrain = p_entry.terrain_name
		if not p_entry.target_layer_name.is_empty():
			wanted = p_entry.target_layer_name
	if wanted.is_empty() and p_palette != null and not p_palette.default_target_layer_name.is_empty():
		wanted = p_palette.default_target_layer_name
	if wanted.is_empty():
		return p_default
	for map: TileMapLayer in p_maps:
		if map != null and map.name == String(wanted):
			return map
	PlacementLogger.warn(
		"[%s] Terrain '%s' wants layer '%s' but no TileMapLayer with that name is in targeting.maps; using the default target map."
		% [p_warn_source, terrain, wanted])
	return p_default
