class_name TerrainPlacementService3D
# 6.0.0-211: satisfies register_terrain(TerrainServiceContract).
extends TerrainServiceContract

## Player-facing reason when terrain cannot be painted because the scene is not
## set up. The setup detail is written to the developer log instead.
const MSG_TERRAIN_NOT_READY := "Terrain can't be painted here yet."

## Fires on every GridMap cell edit made through this service (paint,
## replace, or erase — erase reports [constant GridMap.INVALID_CELL_ITEM]).
## Games can connect to re-validate placed objects after terrain edits;
## the policy stays with the game, placement-time validation
## remains authoritative.
signal terrain_cell_changed(cell: Vector3i, item: int)

## When true, repainting identical terrain fails loudly (legacy behavior).
## Default false: identical repaints read as valid placements that changed
## nothing, with PlacementReport.placed left null, a "No tiles placed" note,
## and one acknowledgement in the action log. Rule rejections and config errors
## always fail loudly regardless of this flag.
var fail_on_identical_repaint: bool = false

# Parameter name matches TerrainServiceContract; the _building_settings
# member variable is the service's own state.
## Always [constant Dimensions.DIMENSIONS_3D].
func supported_dimensions() -> int:
	return Dimensions.DIMENSIONS_3D


## Rebinds state for split-screen/session dispatch.
## Settings stay host-scoped; state changes per active session.
func set_states(p_states: PlacementStates) -> void:
	# A drag belongs to the session that started it. This service is
	# shared across split-screen sessions, so a swap mid-drag must
	# retire the old session's anchor instead of letting the new
	# session complete (and paint) from it.
	if _terrain_dragging_3d and _terrain_drag_owner != null and p_states != null \
		and p_states.targeting != _terrain_drag_owner:
		cancel_terrain_drag_3d()
	super.set_states(p_states)


## Per-action cell cap for 3D terrain shapes, inherited from
## TerrainServiceContract and synced by the host from settings.
## 3D terrain drag anchor. The 2D BrushState stays Vector2i-typed, so 3D
## drags track here on the shared service, owner-tagged so a session swap
## retires a foreign stroke instead of completing from its anchor.
var _terrain_drag_start_3d: Vector3i = Vector3i.ZERO
var _terrain_dragging_3d: bool = false
var _terrain_drag_owner: GridTargetingState = null
var _terrain_drag_caller: Node = null
## Last continuous-paint segment: exact attempted cells and committed verdicts.
var _terrain_paint_segment_3d: Dictionary[Vector3i, bool] = {}

## Paints terrain [param p_terrain_name] on [param target_cell] of [param
## target_map] (the targeting state's map when null) and returns the report.
## [param p_entry] and [param p_palette] override catalog resolution.
func try_place_terrain_by_name(
	p_terrain_name: StringName,
	target_cell: Vector3i,
	target_map: GridMap = null,
	p_builder_owner = null,
	p_entry: TilePlacementEntry = null,
	p_palette: TerrainPalette = null,
) -> PlacementReport:
	var resolved_map: GridMap = target_map
	if resolved_map == null and _targeting_state:
		resolved_map = _targeting_state.target_map_3d
	var issues: Array[String] = validate_terrain_cell(
		p_terrain_name, target_cell, resolved_map, p_entry, p_palette)
	if not issues.is_empty():
		_record_terrain_paint_cell_3d(target_cell, false)
		var blocked := _failure_report(issues[0])
		_report_to_building_state(blocked, p_terrain_name, [target_cell])
		return blocked
	if _is_identical_paint(p_terrain_name, target_cell, resolved_map):
		_record_terrain_paint_cell_3d(target_cell, true)
		# Default mode only: strict mode fails identical paints in validate
		# above. Valid, nothing changed, placed stays null so callers can tell
		# "valid no-op" from "painted". The attempt is still acknowledged in
		# the action log with zero painted cells.
		var noop := PlacementReport.new(null, resolved_map, null, PlacementEnums.Action.PLACE)
		noop.add_note("No tiles placed: cell %s already contains terrain '%s'" % [target_cell, p_terrain_name])
		_report_to_building_state(noop, p_terrain_name, [target_cell], 0)
		return noop
	var item: int = _resolve_item(p_terrain_name, resolved_map)
	resolved_map.set_cell_item(target_cell, item)
	_record_terrain_paint_cell_3d(target_cell, true)
	terrain_cell_changed.emit(target_cell, item)
	var report := PlacementReport.new(null, resolved_map, null, PlacementEnums.Action.PLACE)
	report.placed = resolved_map
	_report_to_building_state(report, p_terrain_name, [target_cell])
	return report


## Dry-run of [method try_place_terrain_by_name]: returns an empty array when
## the paint would succeed, otherwise the blocking reasons. Used for hover
## previews so ghosts/indicators read validity without committing.
func validate_terrain_cell(
	p_terrain_name: StringName,
	target_cell: Vector3i,
	p_target_map: GridMap = null,
	p_entry: TilePlacementEntry = null,
	p_palette: TerrainPalette = null,
) -> Array[String]:
	var resolved_map: GridMap = p_target_map
	if resolved_map == null and _targeting_state:
		resolved_map = _targeting_state.target_map_3d
	if resolved_map == null:
		return _setup_issues("No GridMap available")
	if not resolved_map.is_inside_tree():
		return _setup_issues("GridMap is not inside the scene tree (inactive)")
	if _catalog != null and _catalog_entry(p_terrain_name) == null:
		return _setup_issues("Terrain '%s' is not in the placement catalog" % p_terrain_name)
	if target_cell == GridPositioner3D.MISS:
		return ["No terrain target under the cursor"]
	if resolved_map.mesh_library == null:
		return _setup_issues("GridMap has no MeshLibrary assigned; assign a MeshLibrary before painting terrain.")
	var item: int = _resolve_item(p_terrain_name, resolved_map)
	if item < 0:
		return _setup_issues("Unknown terrain: %s" % p_terrain_name)
	# Identical paints read valid by default (fail_on_identical_repaint off):
	# replacing a tile with itself is legal, it just changes nothing. The
	# paint entry points detect that and return no-op reports. Strict
	# mode fails here instead (legacy behavior). The 2D side shares the
	# valid-no-op contract and reports actually-changed counts like this one.
	# Authored ground requirement: the target cell already holds a tile, or the
	# cell directly under it does. A thin pad counts, so a block can sit on
	# it. An empty column is refused.
	if p_entry != null and p_entry.require_existing_ground:
		var on_tile := resolved_map.get_cell_item(target_cell) != GridMap.INVALID_CELL_ITEM
		var below := Vector3i(target_cell.x, target_cell.y - 1, target_cell.z)
		var supported := resolved_map.get_cell_item(below) != GridMap.INVALID_CELL_ITEM
		if not on_tile and not supported:
			return ["%s needs ground under this spot." % p_terrain_name]
	var previous_item: int = resolved_map.get_cell_item(target_cell)
	if previous_item == item:
		if fail_on_identical_repaint:
			return ["Cell %s already contains terrain '%s'; nothing to place" % [target_cell, p_terrain_name]]
		return []
	var issues: Array[String] = _validate_with_rules(
		p_terrain_name, target_cell, [target_cell], resolved_map, p_entry, p_palette)
	return issues


## Pure no-op detector: the target cell already holds the resolved item, so a
## paint would change nothing. Mirrors [method validate_terrain_cell]'s guard
## precedence (map, tree, catalog, item) so config errors are never
## misclassified as silent no-ops; only the identical branch qualifies.
func _is_identical_paint(
	p_terrain_name: StringName,
	target_cell: Vector3i,
	p_target_map: GridMap,
) -> bool:
	var resolved_map: GridMap = p_target_map
	if resolved_map == null and _targeting_state:
		resolved_map = _targeting_state.target_map_3d
	if resolved_map == null:
		return false
	if not resolved_map.is_inside_tree():
		return false
	if _catalog != null and _catalog_entry(p_terrain_name) == null:
		return false
	var item: int = _resolve_item(p_terrain_name, resolved_map)
	if item < 0:
		return false
	return resolved_map.get_cell_item(target_cell) == item


## Runs game-authored placement rules against a 3D terrain paint. The
## plugin consumes rules here; it defines no game rules about how terrains
## behave. Only rules opting into 3D (see
## [method TilePaintRule.supports_3d_terrain]) evaluate; everything else is
## skipped so 2D-only rules never observe 3D cells.
func _validate_with_rules(
	p_terrain_name: StringName,
	p_cell: Vector3i,
	p_cells: Array[Vector3i],
	p_map: GridMap,
	p_entry: TilePlacementEntry = null,
	p_palette: TerrainPalette = null,
) -> Array[String]:
	if p_map == null:
		return []
	var entry: TilePlacementEntry = p_entry
	if entry == null:
		entry = _catalog_entry(p_terrain_name)
	var ctx := PlacementValidationContext.for_terrain_3d(
		p_cell, p_terrain_name, p_cells, p_map, _targeting_state)
	var results := PlacementValidationPipeline.validate(
		ctx, [], entry, p_palette, _building_settings)
	return results.get_all_issues()


## Paints [param p_terrain_name] across [param p_cells]. Cells already holding
## the item are skipped. Each other cell uses [method validate_terrain_cell],
## the same check the indicator uses, including
## [member TilePlacementEntry.require_existing_ground] and game-authored
## rules. An all-identical set returns a valid no-op report ([member
## PlacementReport.placed] null) that is acknowledged in the action log;
## fails when nothing was painted AND at least one cell was rejected or errored, or when the batch itself
## is empty (an explicitly empty paint is a caller bug, like erase).
func paint_cells(
	p_terrain_name: StringName,
	p_cells: Array[Vector3i],
	p_target_map: GridMap = null,
	p_entry: TilePlacementEntry = null,
	p_palette: TerrainPalette = null,
) -> PlacementReport:
	var resolved_map: GridMap = p_target_map
	if resolved_map == null and _targeting_state:
		resolved_map = _targeting_state.target_map_3d
	if resolved_map == null:
		return _setup_failure_report("No GridMap available")
	if not resolved_map.is_inside_tree():
		return _setup_failure_report("GridMap is not inside the scene tree (inactive)")
	if _catalog != null and _catalog_entry(p_terrain_name) == null:
		return _setup_failure_report("Terrain '%s' is not in the placement catalog" % p_terrain_name)
	if resolved_map.mesh_library == null:
		return _setup_failure_report("GridMap has no MeshLibrary assigned; assign a MeshLibrary before painting terrain.")
	var item: int = _resolve_item(p_terrain_name, resolved_map)
	if item < 0:
		return _setup_failure_report("Unknown terrain: %s" % p_terrain_name)
	if p_cells.is_empty():
		# Batch-primitive parity with erase_cells (and the 2D empty-brush
		# contract): an explicitly empty batch fails loud instead of
		# reporting a silent success that painted nothing.
		return _failure_report("No cells to paint with terrain '%s'." % p_terrain_name)
	var entry: TilePlacementEntry = p_entry
	if entry == null:
		entry = _catalog_entry(p_terrain_name)
	var painted := 0
	var rejected := 0
	var first_issue := ""
	for cell in p_cells:
		if resolved_map.get_cell_item(cell) == item:
			continue
		var issues := validate_terrain_cell(
			p_terrain_name, cell, resolved_map, entry, p_palette)
		if not issues.is_empty():
			rejected += 1
			if first_issue.is_empty():
				first_issue = issues[0]
			continue
		resolved_map.set_cell_item(cell, item)
		terrain_cell_changed.emit(cell, item)
		painted += 1
	if painted == 0 and rejected == 0:
		if fail_on_identical_repaint:
			var strict_report := _failure_report(
				"Nothing to place: every cell already contains terrain '%s'" % p_terrain_name)
			_report_to_building_state(strict_report, p_terrain_name, p_cells)
			return strict_report
		# Pure identical-paint no-op: valid, like the single-cell path, and
		# acknowledged in the action log with zero painted cells. placed stays
		# null: nothing changed.
		var noop := PlacementReport.new(null, resolved_map, null, PlacementEnums.Action.PLACE)
		noop.add_note("No tiles placed: every cell already contains terrain '%s'" % p_terrain_name)
		_report_to_building_state(noop, p_terrain_name, p_cells, 0)
		return noop
	if painted == 0:
		var reason := first_issue
		if reason.is_empty():
			reason = "Nothing to place: every cell already contains terrain '%s' or was rejected" % p_terrain_name
		var empty_report := _failure_report(reason)
		_report_to_building_state(empty_report, p_terrain_name, p_cells)
		return empty_report
	var report := PlacementReport.new(null, resolved_map, null, PlacementEnums.Action.PLACE)
	report.placed = resolved_map
	_report_to_building_state(report, p_terrain_name, p_cells, painted)
	return report

## Clears [param p_cells] on [param p_target_map] (the targeting state's map
## when null) and returns the report.
func erase_cells(p_cells: Array[Vector3i], p_target_map: GridMap = null) -> PlacementReport:
	var resolved_map: GridMap = p_target_map
	if resolved_map == null and _targeting_state:
		resolved_map = _targeting_state.target_map_3d
	if resolved_map == null:
		return _setup_failure_report("No GridMap available")
	if not resolved_map.is_inside_tree():
		return _setup_failure_report("GridMap is not inside the scene tree (inactive)")
	# Same no-op contract as try_place_terrain_by_name: erasing cells that hold
	# nothing is not a demolition and must not report success.
	var erased_any: bool = false
	for cell in p_cells:
		if resolved_map.get_cell_item(cell) == GridMap.INVALID_CELL_ITEM:
			continue
		resolved_map.set_cell_item(cell, GridMap.INVALID_CELL_ITEM)
		terrain_cell_changed.emit(cell, GridMap.INVALID_CELL_ITEM)
		erased_any = true
	if not erased_any:
		return _failure_report("Nothing to erase here: no terrain on these cells.")
	var report := PlacementReport.new(null, resolved_map, null, PlacementEnums.Action.DEMOLISH)
	return report

## Demolishes GridMap terrain through the same authority contract as 2D:
## [signal PlacementState.pre_terrain_demolish] fires with a typed
## [TerrainDemolishData] (3D cells), listeners may veto, and only then are the
## cells erased. The plugin also vetoes an erase that would leave a block
## standing over erased space ([method TerrainStacking3D.erase_leaves_floating]),
## so no listener is needed for stack support. Returns the typed payload;
## callers read [member TerrainDemolishData.status].
func try_demolish_terrain(
	p_cells: Array[Vector3i],
	p_target_map: GridMap = null,
) -> TerrainDemolishData:
	var resolved_map: GridMap = p_target_map
	if resolved_map == null and _targeting_state:
		resolved_map = _targeting_state.target_map_3d
	# The erase plan is the authority for count and refund (#2091): unique
	# cells that hold an item, in brush order. Empty and repeated brush cells
	# erase nothing, so they are neither reported nor refunded.
	var plan := _demolish_plan(p_cells, resolved_map)
	var terrain_name := _cell_terrain_name(plan[0], resolved_map) if not plan.is_empty() else &""
	var data := TerrainDemolishData.for_3d(terrain_name, plan, resolved_map)
	data.status = PlacementEnums.Status.STARTED
	if resolved_map == null:
		data.message = "No GridMap available"
		data.status = PlacementEnums.Status.FAILED
		_notify_terrain_demolish(data)
		return data
	if plan.is_empty():
		# Nothing to erase: no veto window, no refund, one FAILED result.
		data.message = "Nothing to erase here: no terrain on these cells."
		data.status = PlacementEnums.Status.FAILED
		_notify_terrain_demolish(data)
		return data
	var entry := _catalog_entry(terrain_name)
	if entry != null and entry.build_cost != null:
		data.build_cost = entry.build_cost
	data._price_plan(_plan_costs(plan, resolved_map))
	if _building_state != null:
		_building_state.pre_terrain_demolish.emit(data)
	if not data.vetoed and TerrainStacking3D.erase_leaves_floating(resolved_map, plan):
		data.veto()
		data.message = "A block above would be left floating. Clear the stack first."
		data.status = PlacementEnums.Status.CANCELED
		_notify_terrain_demolish(data)
		return data
	if data.vetoed:
		data.message = "Terrain demolish was vetoed by a pre_terrain_demolish listener."
		data.status = PlacementEnums.Status.CANCELED
		_notify_terrain_demolish(data)
		return data
	# A pre_terrain_demolish listener may have changed the map. Erase and
	# refund what is there now, never more than was planned and offered.
	plan = _demolish_plan(plan, resolved_map)
	data.cells_3d = plan.duplicate()
	data._price_plan(_plan_costs(plan, resolved_map))
	if plan.is_empty():
		data.message = "Nothing to erase here: no terrain on these cells."
		data.status = PlacementEnums.Status.FAILED
		_notify_terrain_demolish(data)
		return data
	var erase_report := erase_cells(plan, resolved_map)
	if erase_report.is_successful():
		data.message = "Demolished %d terrain cell(s)." % plan.size()
		data.status = PlacementEnums.Status.FINISHED
	else:
		data.message = ", ".join(erase_report.get_issues())
		data.status = PlacementEnums.Status.FAILED
	_notify_terrain_demolish(data)
	return data


## Unique occupied cells of [param p_cells], in brush order.
func _demolish_plan(p_cells: Array[Vector3i], p_map: GridMap) -> Array[Vector3i]:
	var plan: Array[Vector3i] = []
	if p_map == null:
		return plan
	for cell: Vector3i in p_cells:
		if plan.has(cell) or p_map.get_cell_item(cell) == GridMap.INVALID_CELL_ITEM:
			continue
		plan.append(cell)
	return plan


## Mesh-library name of the item at [param p_cell], or empty.
func _cell_terrain_name(p_cell: Vector3i, p_map: GridMap) -> StringName:
	if p_map == null or p_map.mesh_library == null:
		return &""
	var item := p_map.get_cell_item(p_cell)
	if item == GridMap.INVALID_CELL_ITEM:
		return &""
	return StringName(p_map.mesh_library.get_item_name(item))


## Each planned cell's own catalog build cost (null = free).
func _plan_costs(p_plan: Array[Vector3i], p_map: GridMap) -> Array[BuildCost]:
	var per_cell: Array[BuildCost] = []
	for cell: Vector3i in p_plan:
		var cell_entry := _catalog_entry(_cell_terrain_name(cell, p_map))
		per_cell.append(cell_entry.build_cost if cell_entry != null else null)
	return per_cell


## The catalog [TilePlacementEntry] whose terrain_name matches, or null.
func _catalog_entry(p_name: StringName) -> TilePlacementEntry:
	return _catalog.find_tile_entry(p_name) if _catalog != null else null


## The cell a paint of terrain [param p_name] aimed at [param p_cell] lands in
## on [param p_map]. Stacking terrains climb full-height blocks, up to
## [param p_max_row]. [method TilePlacementEntry.builds_on_thin_tiles] climbs
## a thin pad too, so the block builds on it. Other terrains return
## [param p_cell]. See [TerrainStacking3D].
func stacked_cell(p_name: StringName, p_map: GridMap, p_cell: Vector3i, p_max_row: int) -> Vector3i:
	return TerrainStacking3D.stacked_cell(
		p_map, _stacks(p_name), p_cell, p_max_row, _builds_on_thin(p_name))


## Paint targets for a brush stroke of terrain [param p_name] over
## [param p_cells] on [param p_map]. Stacking terrains resolve each column's
## top first, scanning rows [param p_min_row] to [param p_max_row]. See
## [TerrainStacking3D].
func stacked_paint_targets(
	p_name: StringName,
	p_map: GridMap,
	p_cells: Array[Vector3i],
	p_min_row: int,
	p_max_row: int,
) -> Array[Vector3i]:
	return TerrainStacking3D.stacked_targets(
		p_map, _stacks(p_name), p_cells, p_min_row, p_max_row, _builds_on_thin(p_name))


## True when the catalog entry for [param p_name] stacks on occupied cells.
## Unknown names report false.
func _stacks(p_name: StringName) -> bool:
	var entry := _catalog_entry(p_name)
	return entry != null and entry.stacks_on_occupied_cells


## True when that entry builds on a thin pad instead of replacing it.
func _builds_on_thin(p_name: StringName) -> bool:
	var entry := _catalog_entry(p_name)
	return entry != null and entry.builds_on_thin_tiles()


func _resolve_item(p_name: StringName, p_map: GridMap) -> int:
	var lib: MeshLibrary = p_map.mesh_library
	if lib == null:
		return -1
	var item_list: Array = lib.get_item_list()
	var target_name := String(p_name).to_lower()
	for item_id in item_list:
		var item_name := lib.get_item_name(item_id).to_lower()
		if item_name == target_name or item_name.replace(" ", "_") == target_name:
			return item_id
	return -1

func _failure_report(p_msg: String) -> PlacementReport:
	var report := PlacementReport.new(null, null, null, PlacementEnums.Action.PLACE)
	report.add_issue(p_msg)
	return report

## Setup failures (no GridMap, no MeshLibrary, catalog gaps) are developer
## problems. The detail goes to the developer log; the player gets a plain line.
func _setup_failure_report(p_detail: String) -> PlacementReport:
	return _failure_report(_setup_issues(p_detail)[0])

## Validation-verdict form of [method _setup_failure_report]. Validation runs on
## every hover, so the detail is verbose-only: it stays out of default logs.
func _setup_issues(p_detail: String) -> Array[String]:
	PlacementLogger.verbose("[TerrainPlacementService3D] " + p_detail)
	return [MSG_TERRAIN_NOT_READY]


## Routes paint outcomes to the building state (action_performed),
## mirroring terrain_placement_service_2d: PlacementActionLog is the single
## surface that reports build results, so 3D terrain paints must arrive the
## same way 2D paints do instead of relying on demo-side labels.
func _report_to_building_state(
	p_report: PlacementReport,
	p_terrain_name: StringName,
	p_cells: Array[Vector3i],
	p_changed_count: int = -1,
) -> void:
	var first_cell := Vector2i.ZERO
	if not p_cells.is_empty():
		first_cell = Vector2i(p_cells[0].x, p_cells[0].z)
	# Success reports carry the actually-changed count so the action log
	# reads "Painted N cells" for N real changes, not N targets. Failure
	# reports keep the targeted scope (what failed), via the default.
	var count := p_changed_count if p_changed_count >= 0 else p_cells.size()
	_emit_terrain_action(p_report, PlacementEnums.PlacementType.TERRAIN, p_terrain_name, first_cell, count)


#region 3D terrain drag (host-coordinated shapes)

## Starts a 3D terrain drag at [param p_start]. The 2D BrushState stays
## Vector2i-typed, so 3D drags track on this shared service instead,
## owner-tagged to the bound session.
## The shape itself comes from the caller (session brush shape); only
## SINGLE, LINE, RECTANGLE_FILL, and RECTANGLE_OUTLINE are shaped —
## FLOOD_FILL fails closed at commit time (no 3D flood fill).
func start_terrain_drag_3d(p_start: Vector3i, p_owner: Node = null) -> void:
	_terrain_paint_segment_3d.clear()
	_terrain_drag_start_3d = p_start
	_terrain_dragging_3d = true
	_terrain_drag_owner = _targeting_state
	_terrain_drag_caller = p_owner


## Returns true while a 3D terrain drag is in progress.
func is_terrain_dragging_3d() -> bool:
	return _terrain_dragging_3d


## Cancels the 3D terrain drag; a non-null owner only retires its own stroke.
func cancel_terrain_drag_3d(p_owner: Node = null) -> void:
	if p_owner != null and p_owner != _terrain_drag_caller:
		return
	_terrain_paint_segment_3d.clear()
	_terrain_dragging_3d = false
	_terrain_drag_owner = null
	_terrain_drag_caller = null


## Starts feedback for the next interpolated SINGLE segment. The paint calls
## below record their own outcomes; presentation never rebuilds the path.
func begin_terrain_paint_segment_3d() -> void:
	_terrain_paint_segment_3d.clear()


## Read-only projection of the last segment's per-cell paint verdicts.
func get_terrain_paint_segment_3d() -> Dictionary[Vector3i, bool]:
	return _terrain_paint_segment_3d.duplicate()


func _record_terrain_paint_cell_3d(p_cell: Vector3i, p_valid: bool) -> void:
	if _terrain_dragging_3d:
		_terrain_paint_segment_3d[p_cell] = p_valid


## Generates the pending shape cells from the drag anchor to
## [param p_current] without mutating the world. Used for hover/drag
## previews so ghosts read exactly what a commit would stamp. SINGLE returns
## the last continuous segment already attempted by the paint path.
func preview_terrain_drag_3d(p_current: Vector3i, p_shape: int) -> Array[Vector3i]:
	if not _terrain_dragging_3d:
		return []
	if p_shape == PlacementEnums.ObjectTool.SINGLE and not _terrain_paint_segment_3d.is_empty():
		var cells: Array[Vector3i] = []
		cells.assign(_terrain_paint_segment_3d.keys())
		return cells
	return _generate_3d_shape(p_shape, _terrain_drag_start_3d, p_current)


## Commits the 3D terrain drag: generates the shape from the anchor to
## [param p_end] and paints it with game-authored rule evaluation.
## FLOOD_FILL has no 3D shape math and fails closed with a report.
func complete_terrain_drag_3d(
	p_end: Vector3i,
	p_shape: int,
	p_terrain_name: StringName,
	p_target_map: GridMap = null,
	p_entry: TilePlacementEntry = null,
	p_palette: TerrainPalette = null,
) -> PlacementReport:
	var cells := take_terrain_drag_cells_3d(p_end, p_shape)
	if cells.is_empty():
		if p_shape == PlacementEnums.ObjectTool.FLOOD_FILL:
			return _failure_report("3D terrain can't be flood filled. Use single, line, or rectangle.")
		return _failure_report("3D terrain drag produced no cells.")
	return paint_cells(p_terrain_name, cells, p_target_map, p_entry, p_palette)


## Ends the 3D terrain drag and returns the generated shape cells without
## painting. Used by erase flows and dry-run previews of the commit set.
func take_terrain_drag_cells_3d(p_end: Vector3i, p_shape: int) -> Array[Vector3i]:
	if not _terrain_dragging_3d:
		return []
	cancel_terrain_drag_3d()
	return _generate_3d_shape(p_shape, _terrain_drag_start_3d, p_end)


## Shape dispatch shared by preview and commit paths.
func _generate_3d_shape(
	p_shape: int,
	p_start: Vector3i,
	p_end: Vector3i,
) -> Array[Vector3i]:
	var cap := clampi(max_brush_cells, 1, BrushShapeGenerator.MAX_BRUSH_CELLS)
	match p_shape:
		PlacementEnums.ObjectTool.LINE:
			return BrushShapeGenerator.generate_3d_line(p_start, p_end, cap)
		PlacementEnums.ObjectTool.RECTANGLE_FILL:
			return BrushShapeGenerator.generate_3d_rect_fill(p_start, p_end, cap)
		PlacementEnums.ObjectTool.RECTANGLE_OUTLINE:
			return BrushShapeGenerator.generate_3d_rect_outline(p_start, p_end, cap)
		PlacementEnums.ObjectTool.FLOOD_FILL:
			# No 3D flood fill: callers fail closed on the empty set.
			return []
		_:
			return [p_end]

#endregion 3D terrain drag (host-coordinated shapes)
