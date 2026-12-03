## Terrain-aware tile painting and refresh planning for TileMapLayer targets.
class_name TerrainTilePainter
extends RefCounted


## A (terrain_set, terrain) pair on a TileSet. -1 means none.
class TerrainId:
	extends RefCounted
	var terrain_set: int = -1
	var terrain: int = -1

	func _init(p_terrain_set: int = -1, p_terrain: int = -1) -> void:
		terrain_set = p_terrain_set
		terrain = p_terrain

	func equals(p_other: TerrainId) -> bool:
		return p_other != null and terrain_set == p_other.terrain_set and terrain == p_other.terrain

	## The terrain painted on [param p_cell], or a none id when the cell is
	## empty.
	static func at(p_map: TileMapLayer, p_cell: Vector2i) -> TerrainId:
		var tile_data := p_map.get_cell_tile_data(p_cell) if p_map != null else null
		if tile_data == null:
			return TerrainId.new()
		return TerrainId.new(tile_data.get_terrain_set(), tile_data.get_terrain())


class TerrainPlacementPlan:
	extends RefCounted

	var target_cell: Vector2i = Vector2i.ZERO
	var target_cells: Array[Vector2i] = []  ## All cells painted by this plan (for multi-cell brushes)
	var terrain_set: int = -1
	var terrain: int = -1
	var refresh_groups: Array[TerrainRefreshGroup] = []
	var skipped_neighbors: Array[Vector2i] = []
	var issues: Array[String] = []
	## Target cells that ended apply_plan with no tile assigned (source_id == -1).
	## A non-empty list means the paint produced no renderable tile — the terrain
	## solver no-op'd and no fallback tile declared this terrain. Callers (and the
	## smoke verifier) should treat this as a debug signal, not a silent success.
	var unrendered_cells: Array[Vector2i] = []

	func is_successful() -> bool:
		return issues.is_empty()

	func add_issue(issue: String) -> void:
		issues.append(issue)

	func add_skipped_neighbor(cell: Vector2i) -> void:
		if not skipped_neighbors.has(cell):
			skipped_neighbors.append(cell)

	func add_refresh_cell(p_terrain_set: int, p_terrain: int, cell: Vector2i) -> void:
		var existing_group: TerrainRefreshGroup = null
		for group: TerrainRefreshGroup in refresh_groups:
			if group.terrain_set == p_terrain_set and group.terrain == p_terrain:
				existing_group = group
				break

		if existing_group == null:
			existing_group = TerrainRefreshGroup.new(p_terrain_set, p_terrain)
			refresh_groups.append(existing_group)

		if not existing_group.cells.has(cell):
			existing_group.cells.append(cell)

	func get_refresh_cell_count() -> int:
		var count := 0
		for group: TerrainRefreshGroup in refresh_groups:
			count += group.cells.size()
		return count

class TerrainRefreshGroup:
	extends RefCounted

	var terrain_set: int = -1
	var terrain: int = -1
	var cells: Array[Vector2i] = []

	func _init(p_terrain_set: int = -1, p_terrain: int = -1) -> void:
		terrain_set = p_terrain_set
		terrain = p_terrain


func build_plan(map: TileMapLayer, target_cell: Vector2i, terrain_set: int, terrain: int) -> TerrainPlacementPlan:
	return build_plan_multi(map, [target_cell], terrain_set, terrain)


## Builds a placement plan for multiple target cells (brush shapes).
## Paints every cell in [param p_cells] with the given terrain, then
## refreshes all neighbors of all target cells.
func build_plan_multi(map: TileMapLayer, p_cells: Array[Vector2i], terrain_set: int, terrain: int) -> TerrainPlacementPlan:
	var plan := TerrainPlacementPlan.new()
	if p_cells.is_empty():
		plan.add_issue("No target cells provided for terrain placement.")
		return plan
	plan.target_cell = p_cells[0]
	plan.target_cells = p_cells
	plan.terrain_set = terrain_set
	plan.terrain = terrain

	if map == null:
		plan.add_issue("Terrain placement requires a target TileMapLayer.")
		return plan

	var tile_set: TileSet = map.tile_set
	if tile_set == null:
		plan.add_issue("Target map has no TileSet assigned.")
		return plan

	var terrain_sets_count: int = tile_set.get_terrain_sets_count()
	if terrain_set < 0 or terrain_set >= terrain_sets_count:
		plan.add_issue("Terrain set %d is not available on the target TileSet." % terrain_set)
		return plan

	var terrains_count: int = tile_set.get_terrains_count(terrain_set)
	if terrain < 0 or terrain >= terrains_count:
		plan.add_issue("Terrain %d is not available in terrain set %d." % [terrain, terrain_set])
		return plan

	# Track unique neighbor sets to avoid redundant refreshes. Target cells are
	# painted by the upcoming connect pass — refreshing them as their *old*
	# terrain (e.g. dungeon_floor under a fence pen) would clobber autotiling
	# and collapse every cell onto the first matching atlas tile.
	var is_hex: bool = tile_set.tile_shape == TileSet.TILE_SHAPE_HEXAGON
	var target_lookup: Dictionary[Vector2i, bool] = {}
	for target_cell: Vector2i in p_cells:
		target_lookup[target_cell] = true
	var refreshed: Dictionary[Vector2i, bool] = {}
	for target_cell: Vector2i in p_cells:
		for neighbor_cell: Vector2i in BrushShapeGenerator.get_neighbors(target_cell, is_hex):
			if refreshed.has(neighbor_cell):
				continue
			refreshed[neighbor_cell] = true
			if target_lookup.has(neighbor_cell):
				continue

			var terrain_info := TerrainId.at(map, neighbor_cell)
			var neighbor_terrain_set := terrain_info.terrain_set
			var neighbor_terrain := terrain_info.terrain

			if neighbor_terrain_set < 0 or neighbor_terrain < 0:
				plan.add_skipped_neighbor(neighbor_cell)
				continue

			plan.add_refresh_cell(neighbor_terrain_set, neighbor_terrain, neighbor_cell)

	return plan

## ignore_empty_terrains defaults to false: with true, Godot's terrain solver
## refuses to place a tile whose neighbors are all empty cells, so painting
## into open space silently no-ops (the primary placement use case).
## [param p_pinned] optionally pins target cells to exact triples
## ({cell: [source_id, atlas_coords, alternative]}, usually the ghost's
## displayed solve): pinned cells are stamped instead of re-solved, because
## the engine solver picks randomly among matching variants and a second
## solve can differ from what the player saw (#1522). Pins whose tile does
## not declare the plan terrain fail closed to a fresh solve.
func apply_plan(map: TileMapLayer, plan: TerrainPlacementPlan, ignore_empty_terrains: bool = false, update_internals: bool = true, p_pinned: Dictionary = {}) -> bool:
	if map == null:
		PlacementLogger.error("[TerrainTilePainter] apply_plan: map is null — no TileMapLayer to paint into")
		return false
	if plan == null:
		PlacementLogger.error("[TerrainTilePainter] apply_plan: plan is null — build_plan must run first")
		return false
	if not plan.is_successful():
		PlacementLogger.error("[TerrainTilePainter] apply_plan: plan has unresolved issues: %s" % str(plan.issues))
		return false

	# Paint all target cells (single-cell or multi-cell brush)
	var targets: Array[Vector2i] = plan.target_cells if not plan.target_cells.is_empty() else [plan.target_cell]
	var stamped: Array[Vector2i] = []
	var connect_targets: Array[Vector2i] = []
	for cell: Vector2i in targets:
		if p_pinned.has(cell) and _pin_matches_plan(map, p_pinned[cell], plan):
			var pin: Array = p_pinned[cell]
			map.set_cell(cell, pin[0], pin[1], pin[2])
			stamped.append(cell)
		else:
			connect_targets.append(cell)
	if not connect_targets.is_empty():
		map.set_cells_terrain_connect(connect_targets, plan.terrain_set, plan.terrain, ignore_empty_terrains)

	for group: TerrainRefreshGroup in plan.refresh_groups:
		map.set_cells_terrain_connect(group.cells, group.terrain_set, group.terrain, ignore_empty_terrains)

	# If a refresh still drifted a target off the requested terrain (same-set
	# override such as Snow -> Grass), reconnect the brush so MATCH_SIDES
	# variants (fence rails / corners) stay intact instead of stamping the
	# first atlas tile onto every cell.
	_reconnect_target_cells_if_drifted(map, plan, ignore_empty_terrains)
	# A drift reconnect (or group refresh) may have rewritten stamped cells;
	# the pins are the displayed solve, so restamp them as the final say.
	for cell: Vector2i in stamped:
		var pin: Array = p_pinned[cell]
		map.set_cell(cell, pin[0], pin[1], pin[2])

	if update_internals:
		map.update_internals()

	_collect_unrendered_cells(map, plan)
	if not plan.unrendered_cells.is_empty():
		plan.add_issue("Terrain solver left %d cell(s) unrendered for terrain_set=%d terrain=%d: %s" % [
			plan.unrendered_cells.size(), plan.terrain_set, plan.terrain, str(plan.unrendered_cells),
		])
		return false
	return true


## Records target cells that ended apply_plan with no tile assigned and warns.
## A populated [member TerrainPlacementPlan.unrendered_cells] means the paint
## produced no renderable tile (solver no-op + no fallback tile for this terrain),
## so the change is invisible despite a "successful" apply. Surface it loudly so
## tests and callers can debug rather than ship a blank tile.
func _collect_unrendered_cells(map: TileMapLayer, plan: TerrainPlacementPlan) -> void:
	var cells: Array[Vector2i] = plan.target_cells if not plan.target_cells.is_empty() else [plan.target_cell]
	for cell: Vector2i in cells:
		if map.get_cell_source_id(cell) == -1:
			plan.unrendered_cells.append(cell)
	if not plan.unrendered_cells.is_empty():
		PlacementLogger.warn("TerrainTilePainter: %d/%d target cell(s) rendered no tile for terrain_set=%d terrain=%d: %s" % [
			plan.unrendered_cells.size(), cells.size(), plan.terrain_set, plan.terrain, str(plan.unrendered_cells),
		])


func _reconnect_target_cells_if_drifted(
	map: TileMapLayer,
	plan: TerrainPlacementPlan,
	ignore_empty_terrains: bool,
) -> void:
	var target_cells: Array[Vector2i] = plan.target_cells if not plan.target_cells.is_empty() else [plan.target_cell]
	var drifted: bool = false
	for cell: Vector2i in target_cells:
		var td: TileData = map.get_cell_tile_data(cell)
		if td == null or td.get_terrain_set() != plan.terrain_set or td.get_terrain() != plan.terrain:
			drifted = true
			break
	if not drifted:
		return
	map.set_cells_terrain_connect(target_cells, plan.terrain_set, plan.terrain, ignore_empty_terrains)

## True when [param p_pin] ([source_id, atlas_coords, alternative]) names a
## tile of [param p_plan]'s terrain on [param p_map]'s TileSet. Guards stale
## pins (and source-id skew between the ghost's duplicated TileSet and the
## map's): anything unexpected fails closed to a fresh solve.
func _pin_matches_plan(p_map: TileMapLayer, p_pin: Variant, p_plan: TerrainPlacementPlan) -> bool:
	if p_map == null or p_map.tile_set == null or p_plan == null:
		return false
	if not (p_pin is Array) or (p_pin as Array).size() != 3:
		return false
	var pin: Array = p_pin
	if not (pin[0] is int) or not (pin[1] is Vector2i) or not (pin[2] is int):
		return false
	if pin[0] < 0:
		return false
	var source := p_map.tile_set.get_source(pin[0]) as TileSetAtlasSource
	if source == null:
		return false
	var tile_data := source.get_tile_data(pin[1], pin[2])
	if tile_data == null:
		return false
	return tile_data.get_terrain_set() == p_plan.terrain_set \
		and tile_data.get_terrain() == p_plan.terrain


func paint_terrain(map: TileMapLayer, target_cell: Vector2i, terrain_set: int, terrain: int, ignore_empty_terrains: bool = false, update_internals: bool = true) -> TerrainPlacementPlan:
	var plan := build_plan(map, target_cell, terrain_set, terrain)
	if plan.is_successful():
		apply_plan(map, plan, ignore_empty_terrains, update_internals)
	return plan

## Resolves a terrain name to its (terrain_set, terrain) pair on a TileSet.
## Returns null if the name is not found or the TileSet is null.
static func resolve_terrain_by_name(tile_set: TileSet, terrain_name: StringName) -> TerrainId:
	if tile_set == null:
		return null

	var set_count: int = tile_set.get_terrain_sets_count()
	for s in set_count:
		var terrain_count: int = tile_set.get_terrains_count(s)
		for t in terrain_count:
			var name: StringName = tile_set.get_terrain_name(s, t)
			if name == terrain_name:
				return TerrainId.new(s, t)
	return null
