## Scene-free terrain placement service: terrain-name -> TileSet-ID resolution,
## plan building/gating/application, and signal emission. Keeps the terrain
## paint path directly unit-testable.
##
## Usage:
##   var service := TerrainPlacementService2D.new()
##   service.configure(building_state, building_settings)
##   var report := service.try_place_terrain_by_name(&"dungeon_floor", cell, map, owner)
class_name TerrainPlacementService2D
# 6.0.0-211: TerrainServiceContract adapter; the 3D variant extends it too.
extends TerrainServiceContract

## Player-facing paint failure reasons. Setup and plan details are written to
## the developer log instead of the action log.
const MSG_TERRAIN_NOT_READY := "Terrain can't be painted here yet."
const MSG_TERRAIN_CANT_PAINT := "Terrain can't be painted on these cells."

## Setup gap as a player reason: the developer detail is logged, and the caller
## gets the plain line back.
static func _setup_gap(p_detail: String) -> String:
	PlacementLogger.error("[TerrainPlacementService2D] " + p_detail)
	return MSG_TERRAIN_NOT_READY

## Cached answer to [method _world_registry_2d]; a registry replaced in-scene is
## re-resolved because a freed one fails [method is_instance_valid].
var _registry_2d: PlacementWorldRegistry

## The map and terrain id a paint resolves to, or the precondition failure
## that stopped it.
class _PaintTarget:
	extends RefCounted
	var map: TileMapLayer
	var terrain: TerrainTilePainter.TerrainId
	var failure: PlacementReport


func resolve_placement_dependencies(p_container: PlacementSession) -> void:
	_catalog = p_container.catalog if p_container != null else null

## (terrain_set, terrain) identity of one map cell; (-1, -1) when the cell
## holds no tile. Before/after snapshots of this key measure what a paint
## actually changed, since identical cells read valid but change nothing.
func _cell_terrain_key(p_map: TileMapLayer, p_cell: Vector2i) -> Vector2i:
	if p_map == null:
		return Vector2i(-1, -1)
	var td: TileData = p_map.get_cell_tile_data(p_cell)
	if td == null:
		return Vector2i(-1, -1)
	return Vector2i(td.get_terrain_set(), td.get_terrain())

## Paints terrain by name at [param target_cell], resolving the name against
## the TileSet (SSOT for terrain IDs), building a plan, emitting the vetoable
## pre_terrain_paint, applying, and emitting success/failed. Target map and
## owner fall back to the targeting/building state.
## [return] PlacementReport; check is_successful() for outcome.
func try_place_terrain_by_name(
	p_terrain_name: StringName,
	target_cell: Vector2i,
	target_map: TileMapLayer = null,
	p_builder_owner: Node = null,
	p_entry: TilePlacementEntry = null,
	p_palette: TerrainPalette = null
) -> PlacementReport:
	return _paint_terrain([target_cell], p_terrain_name, target_map, p_builder_owner, p_entry, p_palette)

## Paints terrain across [param p_cells] by name, resolving against
## [param p_target_map] (falls back to the targeting state).
## [return] PlacementReport with full placement diagnostics.
func try_place_terrain_brush(
	p_cells: Array[Vector2i],
	p_terrain_name: StringName,
	p_target_map: TileMapLayer = null,
	p_builder_owner: Node = null,
	p_entry: TilePlacementEntry = null,
	p_palette: TerrainPalette = null
) -> PlacementReport:
	return _paint_terrain(p_cells, p_terrain_name, p_target_map, p_builder_owner, p_entry, p_palette)

## Shared paint flow for one cell or a brush: resolve the target, validate
## every cell in one batch, emit the vetoable pre_terrain_paint, apply one
## plan, and report the measured change.
func _paint_terrain(
	p_cells: Array[Vector2i],
	p_terrain_name: StringName,
	p_target_map: TileMapLayer,
	p_builder_owner: Node,
	p_entry: TilePlacementEntry,
	p_palette: TerrainPalette,
) -> PlacementReport:
	var first_cell := p_cells[0] if not p_cells.is_empty() else Vector2i()
	var target := _resolve_paint_target(p_target_map, p_entry, p_palette, p_terrain_name, first_cell)
	if target.failure != null:
		return target.failure
	var resolved_map := target.map
	if p_cells.is_empty():
		# An explicitly empty batch fails loud here (parity with
		# try_demolish_terrain and the 3D paint_cells contract) instead of
		# dying downstream in plan construction with a misleading issue.
		return _precondition_failure(
			PlacementEnums.PlacementType.TERRAIN,
			"No cells to paint with terrain '%s'." % p_terrain_name,
			resolved_map,
			p_terrain_name,
			Vector2i(),
		)

	# Validate every cell in one batch pass (shared cache, rules resolved once).
	var issues: Array[String] = []
	var cell_issue_map := validate_terrain_cells(p_terrain_name, p_cells, resolved_map, _targeting_state, p_entry, p_palette)
	for cell: Vector2i in cell_issue_map:
		issues.append_array(cell_issue_map[cell])

	var owner := p_builder_owner if p_builder_owner != null else _get_owner()
	var paint_data := TerrainPaintData.new(
		owner, null, null, PlacementEnums.Action.PLACE, p_terrain_name, first_cell, resolved_map)
	paint_data.terrain_set = target.terrain.terrain_set
	paint_data.terrain = target.terrain.terrain
	if not issues.is_empty():
		paint_data.veto()
	if _building_state != null:
		_building_state.pre_terrain_paint.emit(paint_data)

	# Re-validate after the listener emit: a pre_terrain_paint listener may
	# have freed the map mid-flow, and every report below hands it to typed
	# Node parameters that reject freed instances loudly.
	if not is_instance_valid(resolved_map):
		var gone := PlacementReport.new(owner, null, null, PlacementEnums.Action.PLACE)
		PlacementLogger.warn("[TerrainPlacementService2D] Terrain paint target map was removed before apply.")
		gone.add_issue(MSG_TERRAIN_NOT_READY)
		_emit_terrain_action(gone, PlacementEnums.PlacementType.TERRAIN, p_terrain_name, first_cell, p_cells.size())
		return gone
	var failure := PlacementReport.new(owner, resolved_map, null, PlacementEnums.Action.PLACE)
	if paint_data.vetoed:
		for issue in issues:
			failure.add_issue(issue)
		if issues.is_empty():
			failure.add_issue("Terrain paint was vetoed by a pre_terrain_paint listener.")
		_emit_terrain_action(failure, PlacementEnums.PlacementType.TERRAIN, p_terrain_name, first_cell, p_cells.size())
		return failure

	var terrain_painter := TerrainTilePainter.new()
	var plan := terrain_painter.build_plan_multi(resolved_map, p_cells, target.terrain.terrain_set, target.terrain.terrain)
	var before: Dictionary[Vector2i, Vector2i] = {}
	for cell in p_cells:
		before[cell] = _cell_terrain_key(resolved_map, cell)
	if not plan.is_successful():
		PlacementLogger.warn("[TerrainPlacementService2D] Failed to build terrain placement plan for %s at %s" % [p_terrain_name, first_cell])
		failure.add_issue(MSG_TERRAIN_CANT_PAINT)
	elif not terrain_painter.apply_plan(resolved_map, plan, false, true,
			_gather_preview_pins(resolved_map, p_terrain_name, p_cells)):
		PlacementLogger.warn("[TerrainPlacementService2D] Terrain placement failed while applying the refresh plan.")
		failure.add_issue(MSG_TERRAIN_CANT_PAINT)
	if not failure.get_issues().is_empty():
		_emit_terrain_action(failure, PlacementEnums.PlacementType.TERRAIN, p_terrain_name, first_cell, p_cells.size())
		return failure

	# The solver decides per-cell results: identical cells read valid but
	# change nothing, so the changed count is measured before/after, never
	# assumed from targets.
	var changed := 0
	for cell in p_cells:
		if _cell_terrain_key(resolved_map, cell) != before[cell]:
			changed += 1
	if changed == 0:
		# Acknowledge an identical repaint without charging or claiming painted cells.
		var noop := PlacementReport.new(owner, resolved_map, null, PlacementEnums.Action.PLACE)
		noop.add_note("No tiles changed: every cell already holds terrain '%s'" % p_terrain_name)
		_emit_terrain_action(noop, PlacementEnums.PlacementType.TERRAIN, p_terrain_name, first_cell, 0)
		return noop

	var success_report := PlacementReport.new(owner, resolved_map, null, PlacementEnums.Action.PLACE)
	success_report.placed = resolved_map
	if _building_state != null:
		_building_state.post_terrain_paint.emit(paint_data)
	_emit_terrain_action(success_report, PlacementEnums.PlacementType.TERRAIN, p_terrain_name, first_cell, changed)
	return success_report

## Routes the paint map (entry target_layer_name -> palette default ->
## caller map -> targeting state, so feature terrains paint onto their own
## layer and the ground beneath survives) and resolves the terrain name.
func _resolve_paint_target(
	p_target_map: TileMapLayer,
	p_entry: TilePlacementEntry,
	p_palette: TerrainPalette,
	p_terrain_name: StringName,
	p_cell: Vector2i,
) -> _PaintTarget:
	var target := _PaintTarget.new()
	var map := p_target_map
	if map == null and _targeting_state:
		map = _targeting_state.target_map
	map = _resolve_map_for_entry(p_entry, map, p_palette)
	target.map = map
	var message := ""
	var failure_map := map
	var failure_name := p_terrain_name
	if map == null:
		PlacementLogger.error("[TerrainPlacementService2D] No target TileMapLayer available for terrain placement.")
		message = MSG_TERRAIN_NOT_READY
		failure_name = &""
	elif not map.is_inside_tree():
		PlacementLogger.error("[TerrainPlacementService2D] Target TileMapLayer is not inside the scene tree (inactive).")
		message = MSG_TERRAIN_NOT_READY
		failure_name = &""
	elif map.tile_set == null:
		PlacementLogger.error("[TerrainPlacementService2D] Target TileMapLayer has no TileSet assigned.")
		message = MSG_TERRAIN_NOT_READY
	elif p_terrain_name.is_empty():
		PlacementLogger.error("[TerrainPlacementService2D] No terrain name provided for placement.")
		message = MSG_TERRAIN_NOT_READY
	else:
		target.terrain = TerrainTilePainter.resolve_terrain_by_name(map.tile_set, p_terrain_name)
		if target.terrain == null:
			PlacementLogger.error("[TerrainPlacementService2D] Terrain name '%s' not found in target TileSet." % p_terrain_name)
			message = MSG_TERRAIN_NOT_READY
	if not message.is_empty():
		target.failure = _precondition_failure(
			PlacementEnums.PlacementType.TERRAIN, message, failure_map, failure_name, p_cell)
	return target

## Erases a batch of terrain cells (low-level API). For the full pre-demolish
## -> veto -> refund -> post-demolish lifecycle use [method try_demolish_terrain].
func erase_cells(
	p_cells: Array[Vector2i],
	p_target_map: TileMapLayer = null,
	p_builder_owner: Node = null
) -> PlacementReport:
	var resolved_map: TileMapLayer = p_target_map
	if resolved_map == null and _targeting_state:
		resolved_map = _targeting_state.target_map

	var owner := p_builder_owner if p_builder_owner != null else _get_owner()
	var report := PlacementReport.new(owner, resolved_map, null, PlacementEnums.Action.DEMOLISH)

	if resolved_map == null:
		return _precondition_failure(
			PlacementEnums.PlacementType.TERRAIN,
			_setup_gap("No target TileMapLayer available for terrain erase."),
			null,
			&"",
			p_cells[0] if not p_cells.is_empty() else Vector2i(),
		)

	if not resolved_map.is_inside_tree():
		return _precondition_failure(
			PlacementEnums.PlacementType.TERRAIN,
			_setup_gap("Target TileMapLayer is not inside the scene tree (inactive)."),
			resolved_map,
			&"",
			p_cells[0] if not p_cells.is_empty() else Vector2i(),
		)

	var tile_set: TileSet = resolved_map.tile_set
	if tile_set == null:
		return _precondition_failure(
			PlacementEnums.PlacementType.TERRAIN,
			_setup_gap("Target TileMapLayer has no TileSet available for terrain erase."),
			resolved_map,
			&"",
			p_cells[0] if not p_cells.is_empty() else Vector2i(),
		)

	for cell in p_cells:
		var tile_data := resolved_map.get_cell_tile_data(cell)
		if tile_data == null:
			continue # Nothing to erase

		var terrain_name := &""
		var t_set: int = tile_data.terrain_set
		if t_set >= 0 and tile_data.terrain >= 0:
			var t_id: int = tile_data.terrain
			terrain_name = tile_set.get_terrain_name(t_set, t_id)

		if t_set >= 0:
			var erase_cells_batch: Array[Vector2i] = [cell]
			resolved_map.set_cells_terrain_connect(erase_cells_batch, t_set, -1, false)
		resolved_map.erase_cell(cell)
		resolved_map.set_cell(cell, -1, Vector2i(-1, -1), -1)

		if _building_state != null:
			var remove_data := TerrainPaintData.new(
				owner,
				null,
				null,
				PlacementEnums.Action.DEMOLISH,
				terrain_name,
				cell,
				resolved_map
			)
			_building_state.post_terrain_removed.emit(remove_data)

	return report

## Demolishes terrain cells through the unified pipeline: resolve terrain
## names, emit the vetoable pre_terrain_demolish (refunders may veto, then
## status is CANCELED and erase is skipped), erase, emit post_terrain_demolish
## and action_performed.
## [return] [TerrainDemolishData]; check [member TerrainDemolishData.vetoed]
## and [member ManipulationData.status] for outcome.
func try_demolish_terrain(
	p_cells: Array[Vector2i],
	p_target_map: TileMapLayer = null,
	p_builder_owner: Node = null
) -> TerrainDemolishData:
	var resolved_map: TileMapLayer = p_target_map
	if resolved_map == null and _targeting_state:
		resolved_map = _targeting_state.target_map
	var candidate_maps := _demolish_candidate_maps(resolved_map)
	var owner := p_builder_owner if p_builder_owner != null else _get_owner()
	var tile_set: TileSet = resolved_map.tile_set if resolved_map != null else null
	var resolved_terrain_name: StringName = &""
	if tile_set != null:
		resolved_terrain_name = _demolish_report_name(candidate_maps, p_cells)

	var demolish_data := TerrainDemolishData.new(
		owner,
		null,  # no Manipulatable source for terrain
		null,  # no Manipulatable target for terrain
		PlacementEnums.Action.DEMOLISH,
		resolved_terrain_name,
		p_cells,
		resolved_map,
	)
	demolish_data.status = PlacementEnums.Status.STARTED

	if resolved_map == null:
		return _end_demolish(demolish_data, PlacementEnums.Status.FAILED,
			_setup_gap("No target TileMapLayer available for terrain demolish."), false)
	if not resolved_map.is_inside_tree():
		return _end_demolish(demolish_data, PlacementEnums.Status.FAILED,
			_setup_gap("Target TileMapLayer is not inside the scene tree (inactive)."), false)
	if tile_set == null:
		return _end_demolish(demolish_data, PlacementEnums.Status.FAILED,
			_setup_gap("Target TileMapLayer has no TileSet available for terrain demolish."), false)

	# Each cell erases one layer: the topmost that holds a demolishable
	# terrain. Feature layers (later in targeting.maps) come before the
	# default map, so demolishing a wall keeps demolishable grass beneath it.
	var erase_order: Array[TileMapLayer] = candidate_maps.slice(1)
	erase_order.reverse()
	erase_order.append(resolved_map)
	# The erase plan is the authority for count and refund (#2091): each
	# unique brush cell routed to the one layer it will erase, with that
	# layer's entry. Repeated and non-demolishable cells are left out.
	var unique_cells: Array[Vector2i] = []
	for cell: Vector2i in p_cells:
		if not unique_cells.has(cell):
			unique_cells.append(cell)
	var cell_entries: Dictionary[Vector2i, TilePlacementEntry] = {}
	var demolish_by_map := _route_demolishable_cells(unique_cells, erase_order, cell_entries)
	var demolishable_cells: Array[Vector2i] = []
	var per_cell_costs: Array[BuildCost] = []
	for cell: Vector2i in unique_cells:
		if cell_entries.has(cell):
			demolishable_cells.append(cell)
			per_cell_costs.append(cell_entries[cell].build_cost)
	if demolishable_cells.is_empty():
		return _end_demolish(demolish_data, PlacementEnums.Status.FAILED,
			"No selected terrain cells are configured as demolishable.")
	demolish_data.cells = demolishable_cells

	# terrain_name / build_cost name the first terrain actually erased.
	var first_entry: TilePlacementEntry = cell_entries[demolishable_cells[0]]
	demolish_data.terrain_name = first_entry.terrain_name
	if first_entry.build_cost != null:
		demolish_data.build_cost = first_entry.build_cost
	demolish_data._price_plan(per_cell_costs)

	# Emit pre_terrain_demolish; refunders may veto.
	if _building_state != null:
		_building_state.pre_terrain_demolish.emit(demolish_data)
	if demolish_data.vetoed:
		return _end_demolish(demolish_data, PlacementEnums.Status.CANCELED,
			"Terrain demolish was vetoed by a pre_terrain_demolish listener.")

	# A listener may have changed the maps. Re-route the plan against the
	# map as it is now and refund only what will be erased.
	var live_entries: Dictionary[Vector2i, TilePlacementEntry] = {}
	var live_by_map := _route_demolishable_cells(demolishable_cells, erase_order, live_entries)
	var plan_changed := live_entries.size() != cell_entries.size()
	for cell: Vector2i in demolishable_cells:
		if live_entries.get(cell) != cell_entries.get(cell):
			plan_changed = true
			break
	if plan_changed:
		var still_cells: Array[Vector2i] = []
		var still_costs: Array[BuildCost] = []
		for cell: Vector2i in demolishable_cells:
			if live_entries.has(cell):
				still_cells.append(cell)
				still_costs.append(live_entries[cell].build_cost)
		demolish_data.cells = still_cells
		demolish_data._price_plan(still_costs)
		demolish_by_map = live_by_map
	# Erase per routed map so a mixed Ground+Fences brush keeps the ground cell
	# under a demolished fence. Re-validate after the listener emit: a
	# pre_terrain_demolish listener may have freed a map mid-flow, and a freed
	# key would crash both the typed loop assignment and the erase call.
	var erased_count: int = 0
	for key: Variant in demolish_by_map.keys():
		if key == null or not is_instance_valid(key):
			continue
		var erase_map := key as TileMapLayer
		var erase_batch: Array[Vector2i] = []
		erase_batch.assign(demolish_by_map[erase_map])
		erase_cells(erase_batch, erase_map, owner)
		erased_count += erase_batch.size()
	if erased_count == 0:
		return _end_demolish(demolish_data, PlacementEnums.Status.FAILED,
			"Terrain demolish target maps were removed before erase, or a listener cleared the cells.")
	return _end_demolish(demolish_data, PlacementEnums.Status.FINISHED,
		"Demolished %d terrain cell(s)." % erased_count)

## Layer routing for demolish: the resolved map first, then every other
## configured map, so demolishing a fence erases only the fence cell and the
## ground beneath stays untouched.
func _demolish_candidate_maps(p_resolved_map: TileMapLayer) -> Array[TileMapLayer]:
	var candidate_maps: Array[TileMapLayer] = []
	if p_resolved_map != null:
		candidate_maps.append(p_resolved_map)
	if _targeting_state != null:
		for map: TileMapLayer in _targeting_state.maps:
			if map != null and not candidate_maps.has(map):
				candidate_maps.append(map)
	return candidate_maps

## The first terrain name found under [param p_cells] across
## [param p_maps], for reporting; warns when a brush mixes terrains.
func _demolish_report_name(p_maps: Array[TileMapLayer], p_cells: Array[Vector2i]) -> StringName:
	var first_name: StringName = &""
	var seen_names: Array[StringName] = []
	for scan_map: TileMapLayer in p_maps:
		if scan_map == null or scan_map.tile_set == null:
			continue
		for cell in p_cells:
			var td := scan_map.get_cell_tile_data(cell)
			if td != null and td.terrain_set >= 0 and td.terrain >= 0:
				var cell_name := scan_map.tile_set.get_terrain_name(td.terrain_set, td.terrain)
				if not seen_names.has(cell_name):
					seen_names.append(cell_name)
					if first_name.is_empty():
						first_name = cell_name
	if seen_names.size() > 1:
		PlacementLogger.warn("[try_demolish_terrain] Mixed terrain brush detected: %s. Using '%s' for reporting." % [str(seen_names), first_name])
	return first_name

## Routes each cell to the first map in [param p_erase_order] holding a
## catalog-demolishable terrain there. Cells with none are left out.
## [param r_entries], when given, receives cell -> the entry erased there.
func _route_demolishable_cells(
	p_cells: Array[Vector2i], p_erase_order: Array[TileMapLayer],
	r_entries: Dictionary[Vector2i, TilePlacementEntry] = {},
) -> Dictionary[TileMapLayer, Array]:
	var by_map: Dictionary[TileMapLayer, Array] = {}
	for cell: Vector2i in p_cells:
		for scan_value: Variant in p_erase_order:
			# A pre_terrain_demolish listener may have freed a map (#2091
			# re-route); a typed loop variable would crash on the freed object.
			if scan_value == null or not is_instance_valid(scan_value):
				continue
			var scan_map := scan_value as TileMapLayer
			if scan_map == null or scan_map.tile_set == null:
				continue
			var td := scan_map.get_cell_tile_data(cell)
			if td == null or td.terrain_set < 0 or td.terrain < 0:
				continue
			var terrain_name: StringName = scan_map.tile_set.get_terrain_name(td.terrain_set, td.terrain)
			if terrain_name.is_empty():
				continue
			var entry: TilePlacementEntry = _catalog.find_tile_entry(terrain_name) if _catalog != null else null
			if entry != null and entry.demolishable:
				if not by_map.has(scan_map):
					by_map[scan_map] = []
				by_map[scan_map].append(cell)
				r_entries[cell] = entry
				break
	return by_map

## Settles [param p_data] with [param p_status] and [param p_message], and
## notifies listeners unless the demolish failed a precondition.
func _end_demolish(
	p_data: TerrainDemolishData,
	p_status: PlacementEnums.Status,
	p_message: String,
	p_notify: bool = true,
) -> TerrainDemolishData:
	p_data.message = p_message
	p_data.status = p_status
	if p_notify:
		_notify_terrain_demolish(p_data)
	return p_data

## Batch-validates every cell in a multi-cell paint through one pipeline pass
## that shares a per-batch scratch cache and a rule set resolved once, so the
## cell-independent TileSet collision scan runs once per batch (large flood-fills
## used to lag). SSOT validator used by [TerrainPreview] and
## [method try_place_terrain_brush]. [return] { cell : issues }; empty means valid.
func validate_terrain_cells(
	p_terrain_name: StringName,
	p_cells: Array[Vector2i],
	resolved_map: TileMapLayer,
	targeting_state: GridTargetingState = null,
	p_entry: TilePlacementEntry = null,
	p_palette: TerrainPalette = null
) -> Dictionary:
	var out: Dictionary = {}
	if resolved_map == null:
		PlacementLogger.verbose("[TerrainPlacementService2D] No target TileMapLayer available for terrain validation.")
		for cell in p_cells:
			out[cell] = [MSG_TERRAIN_NOT_READY]
		return out
	if not resolved_map.is_inside_tree():
		PlacementLogger.verbose("[TerrainPlacementService2D] Target TileMapLayer is not inside the scene tree (inactive).")
		for cell in p_cells:
			out[cell] = [MSG_TERRAIN_NOT_READY]
		return out
	if p_cells.is_empty():
		return out

	# One scratch cache for every cell context; rule set resolved once.
	var shared: Dictionary = {}
	var seed_ctx := PlacementValidationContext.for_terrain(
		p_cells[0], p_terrain_name, p_cells, resolved_map, targeting_state,
		targeting_state.world_facts_provider_2d if targeting_state != null else null,
		_world_registry_2d())
	var rules := PlacementValidationPipeline.resolve_rules(
		seed_ctx, p_entry, p_palette, _building_settings)

	for cell in p_cells:
		var ctx := PlacementValidationContext.for_terrain(
			cell, p_terrain_name, p_cells, resolved_map, targeting_state,
			targeting_state.world_facts_provider_2d if targeting_state != null else null,
		_world_registry_2d())
		ctx.shared_cache = shared
		var results := PlacementValidationPipeline.validate(
			ctx, rules, p_entry, p_palette, _building_settings)
		var issues := results.get_all_issues()
		if not issues.is_empty():
			out[cell] = issues
	return out

## Hands this service the committed-world registry so a rule can ask it what
## occupies a cell when the physics space cannot be read yet (#1886). This
## service is scene-free by design, so the owner (the host) supplies it; with no
## registry the rules keep their physics-only behaviour.
func set_world_registry_2d(p_registry: PlacementWorldRegistry) -> void:
	_registry_2d = p_registry


func _world_registry_2d() -> PlacementWorldRegistry:
	return _registry_2d


## Validates one terrain cell (collisions + adjacency). [return] Error strings, empty when valid.
func validate_terrain_cell(
	p_terrain_name: StringName,
	target_cell: Vector2i,
	preview_cells: Array[Vector2i],
	resolved_map: TileMapLayer,
	targeting_state: GridTargetingState = null,
	p_entry: TilePlacementEntry = null,
	p_palette: TerrainPalette = null
) -> Array[String]:
	if resolved_map == null:
		PlacementLogger.verbose("[TerrainPlacementService2D] No target TileMapLayer available for terrain validation.")
		return [MSG_TERRAIN_NOT_READY]
	if not resolved_map.is_inside_tree():
		PlacementLogger.verbose("[TerrainPlacementService2D] Target TileMapLayer is not inside the scene tree (inactive).")
		return [MSG_TERRAIN_NOT_READY]

	var ctx := PlacementValidationContext.for_terrain(
		target_cell,
		p_terrain_name,
		preview_cells,
		resolved_map,
		targeting_state,
		targeting_state.world_facts_provider_2d if targeting_state != null else null,
		_world_registry_2d()
	)

	var results := PlacementValidationPipeline.validate(ctx, [], p_entry, p_palette, _building_settings)
	return results.get_all_issues()


## Resolves the effective TileMapLayer through the shared
## [TerrainLayerRouting] authority: entry target_layer_name -> palette
## default_target_layer_name -> provided default. The host preview path calls
## the same resolver, so ghost and commit cannot disagree on the layer.
## Solved triples the ghost currently displays for this exact paint, or {}.
## The commit stamps these instead of re-solving (#1522: the engine solver
## picks randomly among matching variants). A ghost only qualifies when it
## solved the same map and terrain and covers every painted cell; anything
## else (no ghost, stale solve, headless/API commit) falls back to a fresh
## solve, which has no displayed preview to contradict.
func _gather_preview_pins(
	p_map: TileMapLayer, p_terrain_name: StringName, p_cells: Array[Vector2i]
) -> Dictionary:
	if p_map == null or not is_instance_valid(p_map) or not p_map.is_inside_tree():
		return {}
	var tree := p_map.get_tree()
	if tree == null:
		return {}
	for node: Node in tree.get_nodes_in_group(TerrainPreview.PREVIEW_GROUP):
		if not (node is TerrainPreview):
			continue
		var solved: Dictionary = (node as TerrainPreview)._get_solved_preview_triples()
		if solved.get("map") != p_map or solved.get("terrain") != p_terrain_name:
			continue
		var triples: Dictionary = solved.get("triples", {})
		var covers := true
		for cell: Vector2i in p_cells:
			if not triples.has(cell):
				covers = false
				break
		if covers:
			return triples
	return {}


func _resolve_map_for_entry(
	p_entry: TilePlacementEntry,
	p_default: TileMapLayer,
	p_palette: TerrainPalette = null
) -> TileMapLayer:
	var maps: Array = _targeting_state.maps if _targeting_state != null else []
	return TerrainLayerRouting.resolve(
		maps,
		p_entry,
		p_palette,
		p_entry.terrain_name if p_entry != null else &"",
		p_default,
		"TerrainPlacementService2D")

## Builds a precondition-failure [PlacementReport] and emits the failed signal.
func _precondition_failure(
	p_type: PlacementEnums.PlacementType,
	p_message: String,
	p_target_map: TileMapLayer = null,
	p_terrain_name: StringName = &"",
	p_terrain_cell: Vector2i = PlacementActionData.INVALID_CELL,
) -> PlacementReport:
	var owner := _get_owner()
	var report := PlacementReport.new(owner, p_target_map, null, PlacementEnums.Action.PLACE)
	report.add_issue(p_message)
	_emit_terrain_action(report, p_type, p_terrain_name, p_terrain_cell)
	return report

## Resolves a terrain's collision polygons once (cell-independent): Array of
## { mask, points }. The TileSet scan is the per-cell cost that lags multi-cell
## paints, so callers memoize per batch (see PlacementValidationContext.shared_cache).
static func resolve_terrain_collision_polygons(
	resolved_map: TileMapLayer,
	p_terrain_name: StringName
) -> Array:
	var polys: Array = []
	if resolved_map == null or resolved_map.tile_set == null:
		return polys
	var tile_set := resolved_map.tile_set

	# Find one representative tile for the terrain (collision is terrain-wide).
	var resolved_tile_data: TileData = null
	for source_idx in range(tile_set.get_source_count()):
		var source := tile_set.get_source(tile_set.get_source_id(source_idx))
		if source is TileSetAtlasSource:
			for tile_idx in range(source.get_tiles_count()):
				var tile_data: TileData = source.get_tile_data(source.get_tile_id(tile_idx), 0)
				if tile_data and tile_data.terrain_set >= 0 and tile_data.terrain >= 0 \
						and tile_set.get_terrain_name(tile_data.terrain_set, tile_data.terrain) == p_terrain_name:
					resolved_tile_data = tile_data
					break
		if resolved_tile_data:
			break
	if resolved_tile_data == null:
		return polys

	for layer_idx in range(tile_set.get_physics_layers_count()):
		var layer_mask := tile_set.get_physics_layer_collision_mask(layer_idx)
		var layer_col := tile_set.get_physics_layer_collision_layer(layer_idx)
		if layer_mask == 0 and layer_col == 0:
			continue
		for poly_idx in range(resolved_tile_data.get_collision_polygons_count(layer_idx)):
			var points := resolved_tile_data.get_collision_polygon_points(layer_idx, poly_idx)
			if points.size() >= 3:
				polys.append({"mask": layer_mask | layer_col, "points": points})
	return polys

## Boundary-contact tolerance (pixels per side) for terrain collision
## queries. Physics overlap tests report boundary-touching shapes as hits,
## and resting rigid bodies penetrate cell boundaries by fractions of a
## pixel — without tolerance, a box merely touching a cell's edge blocks
## painting there (platformer: box at rest overlaps the neighbor cell by
## ~0.0001px on one side and ~0.27px below, both read as blocked). The
## inset keeps hairline contact from counting as occupancy while genuine
## overlaps still block. Mirrors the precedent in
## [method TilePaintCollisionRule._cell_query_shape], which insets its
## feature-layer query for the same reason.
const TERRAIN_QUERY_INSET_PX: float = 0.5

## Shrinks a convex query polygon toward its centroid by [param p_inset_px]
## per side (AABB-based, per axis), so boundary-only contact does not read
## as occupancy. Returns the original points when the inset would collapse
## any axis — thin shapes such as 1px one-way strips are all boundary and
## keep the strict test.
static func inset_polygon_points(
	p_points: PackedVector2Array,
	p_inset_px: float = TERRAIN_QUERY_INSET_PX
) -> PackedVector2Array:
	if p_points.size() < 3 or p_inset_px <= 0.0:
		return p_points
	var min_p := p_points[0]
	var max_p := p_points[0]
	for p in p_points:
		min_p.x = minf(min_p.x, p.x)
		min_p.y = minf(min_p.y, p.y)
		max_p.x = maxf(max_p.x, p.x)
		max_p.y = maxf(max_p.y, p.y)
	var size := max_p - min_p
	if size.x <= p_inset_px * 2.0 or size.y <= p_inset_px * 2.0:
		return p_points
	var centroid := (min_p + max_p) * 0.5
	var factor := Vector2(
		(size.x - p_inset_px * 2.0) / size.x,
		(size.y - p_inset_px * 2.0) / size.y)
	var out := PackedVector2Array()
	out.resize(p_points.size())
	for i in range(p_points.size()):
		out[i] = Vector2(
			centroid.x + (p_points[i].x - centroid.x) * factor.x,
			centroid.y + (p_points[i].y - centroid.y) * factor.y)
	return out

## Cheap per-cell physics test against pre-resolved polygons (no TileSet scan).
## Unlike the object-placement path there is no preview ghost to exclude: every
## collider is a real blocker, so [member GridTargetingState.target] is NOT
## excluded (excluding it let a blocker masquerade as valid during a drag).
##
## Query polygons are inset by [constant TERRAIN_QUERY_INSET_PX] per side so
## boundary-only contact (resting penetration, physics jitter) does not block.
static func cell_collides_with_polygons(
	resolved_map: TileMapLayer,
	target_cell: Vector2i,
	polys: Array,
	_targeting_state: GridTargetingState = null
) -> bool:
	if polys.is_empty() or resolved_map == null:
		return false
	var world_2d := resolved_map.get_world_2d()
	if world_2d == null:
		return false
	var space_state := world_2d.direct_space_state
	if space_state == null:
		return false

	var cell_local_pos := resolved_map.map_to_local(target_cell)
	var xform := resolved_map.global_transform
	xform.origin = resolved_map.to_global(cell_local_pos)

	for poly in polys:
		var shape := ConvexPolygonShape2D.new()
		shape.points = inset_polygon_points(poly["points"])
		var query := PhysicsShapeQueryParameters2D.new()
		query.collision_mask = poly["mask"]
		query.shape = shape
		query.transform = xform
		for res in space_state.intersect_shape(query):
			var collider := res.get("collider")
			if collider == resolved_map:
				continue
			return true
	return false

## Saves all terrain-painted cells from the active target map. Wraps
## [method TerrainPersistence.save_terrain].
func save_terrain(p_path: String) -> Error:
	var resolved_map: TileMapLayer = _targeting_state.target_map if _targeting_state else null
	return TerrainPersistence.save_terrain(resolved_map, p_path)

## Loads terrain-painted cells onto the active target map. Wraps
## [method TerrainPersistence.load_terrain].
func load_terrain(p_path: String) -> Error:
	var resolved_map: TileMapLayer = _targeting_state.target_map if _targeting_state else null
	return TerrainPersistence.load_terrain(resolved_map, p_path)

## Saves every terrain layer tracked by the targeting state. Wraps
## [method TerrainPersistence.save_all_terrain].
func save_all_terrain(p_path: String) -> Error:
	return TerrainPersistence.save_all_terrain(_targeting_state, p_path)

## Loads terrain onto every layer tracked by the targeting state. Wraps
## [method TerrainPersistence.load_all_terrain].
func load_all_terrain(p_path: String) -> Error:
	return TerrainPersistence.load_all_terrain(_targeting_state, p_path)

func supported_dimensions() -> int:
	# 2D TileMap-based placement; no production 3D counterpart yet.
	return Dimensions.DIMENSIONS_2D
