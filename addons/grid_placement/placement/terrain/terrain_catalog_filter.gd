## Pure data filter that reconciles a [PlacementCatalog] and
## [TerrainPalette] into a single view of "which terrains are actually
## available for this session".
##
## Extracted from [TerrainPaletteUI] so the catalog-first filtering
## contract is testable without UI scene-tree assumptions (no [Node]
## instantiation, no [code]_ready[/code]/[code]_validate[/code] asserts,
## no parent/child wiring).
##
## Catalog-first means: if the session's catalog has [code]tile_entries[/code],
## those are the canonical entries and the palette is treated as a display
## theme (icons + colors) rather than the source of truth. The palette's
## own entries are still available for visual continuity, but the catalog
## owns what the user can actually select.
##
## When no catalog is provided, falls back to the legacy palette-only
## resolution so scenes that pre-date the catalog contract keep working.
class_name TerrainCatalogFilter
extends RefCounted


## Returns the [PlacementCatalog] wired into [param p_session], or null.
## The catalog is the runtime contract for what entries are available;
## consumers should prefer it over folder-scanning the palette resource.
static func catalog_from_session(p_session: PlacementSession) -> PlacementCatalog:
	if p_session == null:
		return null
	var catalog_v: Variant = p_session.get("catalog")
	if catalog_v is PlacementCatalog:
		return catalog_v
	return null


## Returns the deduplicated set of terrain names available for the given
## catalog + palette. Catalog wins when non-null; otherwise the palette
## entries are returned as the legacy fallback.
##
## Surfaces catalog verification issues (unresolved terrain_name, null
## packed_scene, etc.) via [PlacementLogger.warn] at boot time so
## misconfigured catalogs are visible without requiring a caller loop.
static func get_available_terrain_names(p_catalog: PlacementCatalog, p_palette: TerrainPalette) -> Array[StringName]:
	var names: Array[StringName] = []
	if p_catalog != null:
		for tentry: TilePlacementEntry in p_catalog.tile_entries:
			if tentry != null and not tentry.terrain_name.is_empty():
				if not names.has(tentry.terrain_name):
					names.append(tentry.terrain_name)
		for issue: String in p_catalog.verify_catalog():
			PlacementLogger.warn("[TerrainPaletteUI] catalog issue: %s" % issue)
		return names
	# Legacy fallback: scenes without a session/catalog can still render
	# directly from the palette resource.
	if p_palette != null:
		for entry in p_palette.get_entries():
			if entry != null and not entry.terrain_name.is_empty() and not names.has(entry.terrain_name):
				names.append(entry.terrain_name)
	return names


## Resolves the canonical [TilePlacementEntry] for [param p_terrain_name].
## Catalog-first; falls back to the palette's inline entries when no
## catalog is wired. Param order (catalog, palette, terrain_name) keeps
## the catalog/palette pair in the lead so this signature visually matches
## [method get_available_terrain_names].
static func resolve_entry_for_terrain(p_catalog: PlacementCatalog, p_palette: TerrainPalette, p_terrain_name: StringName) -> TilePlacementEntry:
	if p_catalog != null:
		return p_catalog.find_tile_entry(p_terrain_name)
	if p_palette != null:
		for entry in p_palette.get_entries():
			if entry != null and entry.terrain_name == p_terrain_name:
				return entry
	return null
