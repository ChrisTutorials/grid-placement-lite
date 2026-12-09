## 3D preview feedback projected from ObjectPlacementService3D validation.
## CELL entries mark their footprint; EDGE hovers mark the tiles their wall
## spans. EDGE drags use their ghost band, and FACE/CORNER/TOP mounts use
## socket feedback. Every ground quad sits on the evaluated support surface.
class_name IndicatorManager3D
extends Node3D

## Lift above the resolved surface so quads never z-fight the ground,
## the grid-line plane, or the ghost's lower faces. Too small a lift reads
## as depth-precision scan lines where the coplanar surfaces overlap.
const SURFACE_LIFT: float = 0.06
## Quad inset within the cell so adjacent indicators read as separate cells.
const CELL_INSET: float = 0.92

var _service: ObjectPlacementService3D
var _grid: GridMap
var _settings: ObjectPlacementSettings3D
var _indicators: Array[RuleCheckIndicator3D] = []
var _valid_material: StandardMaterial3D
var _invalid_material: StandardMaterial3D
var _quad_mesh: PlaneMesh
## Presentation mode the pooled materials were built for; rebuilt lazily when
## the settings resource changes it (-1 = nothing built yet).
var _presentation_built: int = -1
var _pattern_built: Texture2D
var _valid_color_built: Color
var _invalid_color_built: Color


## Wires the manager to a configured service. Colors come from the
## service's [ObjectPlacementSettings3D] so ghost tint and cell quads agree.
func configure(p_service: ObjectPlacementService3D, p_grid: GridMap,
		p_settings: ObjectPlacementSettings3D) -> void:
	_service = p_service
	_grid = p_grid
	_settings = p_settings
	_presentation_built = -1
	_ensure_presentation()
	_quad_mesh = PlaneMesh.new()
	if _grid == null:
		PlacementLogger.error("IndicatorManager3D: configure() with null GridMap; indicators stay hidden until a grid is configured.")
		return
	_quad_mesh.size = Vector2(_grid.cell_size.x, _grid.cell_size.z) * CELL_INSET


## Resolves the active presentation policy and rebuilds pooled materials when
## it changed. Returns false when HIDDEN — the caller hides everything and
## returns (ghost tint still communicates valid/invalid).
func _ensure_presentation() -> bool:
	if _settings == null:
		return true
	var mode: int = _settings.indicator_presentation
	if mode == ObjectPlacementSettings3D.IndicatorPresentation.HIDDEN:
		return false
	var pattern: Texture2D = _settings.get_blocked_pattern_texture()
	if mode != _presentation_built or pattern != _pattern_built \
			or _valid_color_built != _settings.valid_color or _invalid_color_built != _settings.invalid_color:
		_valid_material = _make_material(_settings.valid_color, mode, true)
		_invalid_material = _make_material(_settings.invalid_color, mode, false)
		for indicator in _indicators:
			if is_instance_valid(indicator):
				indicator.valid_material = _valid_material
				indicator.invalid_material = _invalid_material
				# The pooled mesh holds the previous mode's material until
				# the next validity flip — refresh it now so a mode switch
				# takes effect on already-visible quads.
				if indicator.validity_mesh != null:
					if indicator.is_valid():
						indicator.validity_mesh.material_override = _valid_material
					else:
						indicator.validity_mesh.material_override = _invalid_material
		_presentation_built = mode
		_pattern_built = pattern
		_valid_color_built = _settings.valid_color
		_invalid_color_built = _settings.invalid_color
	return true


## Rebuilds per-cell indicators for previewing the active entry at
## [param p_cell]. Pass [constant ObjectPlacementService3D.MISS] (or call
## [method clear]) to hide everything.
## False for pieces that claim no ground cells and rest on walls (roof
## slopes, gables): they sit at roof height, so per-cell squares on the
## ground under them would mark cells the piece never touches. Their ghost
## tint still shows the verdict, and the report keeps the per-cell reasons.
## Ground overlays that claim no cells (floors, rugs) keep their indicators.
static func shows_ground_indicators(p_entry: ScenePlacementEntry) -> bool:
	var profile: PlacementSnapProfile3D = p_entry.snap_profile_3d if p_entry != null else null
	if p_entry != null and p_entry.is_grid_socket_mount():
		return profile.snap_mode == PlacementSnapProfile3D.SnapMode.EDGE
	return profile == null or profile.occupy_columns or not profile.require_wall_support


func update_for_cell(p_cell: Vector3i) -> void:
	if _service == null or _grid == null:
		return
	var entry: ScenePlacementEntry = _service.get_active_entry()
	if entry == null or p_cell == ObjectPlacementService3D.MISS \
		or not shows_ground_indicators(entry):
		clear()
		return
	if not _ensure_presentation():
		clear()
		return
	if _service.is_span_preview_active():
		if entry.snap_profile_3d != null and entry.snap_profile_3d.snap_mode == PlacementSnapProfile3D.SnapMode.EDGE:
			clear()
		else:
			var span := _service.get_span_preview_cell_map()
			var cells: Array[Vector3i] = []
			cells.assign(span.keys())
			show_cells(cells, span)
		return
	var edge: Vector3i = _service.get_preview_edge()
	if edge != Vector3i.ZERO:
		_show_edge_span(p_cell, edge, entry)
		return
	# Reuse the same-frame validation cache that update_preview_cell already
	# populated — avoids a redundant full validation (ray casts, conflict
	# checks, snap resolution) on every mouse move, blocked or not.
	var cell_map: Dictionary = _service.cached_cell_map(p_cell, entry)
	_ensure_pool(cell_map.size())
	var index: int = 0
	for cell: Vector3i in cell_map:
		var indicator: RuleCheckIndicator3D = _indicators[index]
		indicator.visible = true
		# Footprint keys are stored at y=0. The preview cell carries the stack
		# row, and that row is what the quad has to sit on.
		indicator.global_position = _indicator_position(Vector3i(cell.x, p_cell.y, cell.z))
		# Pooled quads keep the EDGE/FACE wall-plane rotation: lay them flat
		# or a wall→floor entry switch leaves a stale vertical indicator.
		indicator.global_rotation = Vector3.ZERO
		indicator.set_valid((cell_map[cell] as Array[String]).is_empty())
		index += 1
	for hidden_index in range(index, _indicators.size()):
		_indicators[hidden_index].visible = false


## An EDGE wall stands on the tiles its span runs over, which can differ from the
## entry's unrotated footprint: a wall on an east edge runs along Z. Draws one quad
## per spanned tile, all tinted by the wall's own verdict, so the quads sit under
## the ghost instead of beside it.
func _show_edge_span(p_cell: Vector3i, p_edge: Vector3i, p_entry: ScenePlacementEntry) -> void:
	var cells: Array[Vector3i] = _service.edge_span_cells(p_cell, p_edge, p_entry)
	var verdict: bool = _service.validate_edge(p_cell, p_edge, p_entry).is_empty()
	var valid: Dictionary = {}
	for cell: Vector3i in cells:
		valid[cell] = verdict
	show_cells(cells, valid)


## Shows per-cell indicators for an explicit cell set — the rect-fill drag
## preview. Every cell in [param p_cells] gets a quad tinted from the
## authoritative [method ObjectPlacementService3D.validate_cell_map] verdict
## at that cell, so the drag rubber-band reads exactly where placements will
## land and which ones are blocked.
func update_for_cells(p_cells: Array[Vector3i]) -> void:
	if _service == null or _grid == null or p_cells.is_empty():
		clear()
		return
	var entry: ScenePlacementEntry = _service.get_active_entry()
	if entry == null or not shows_ground_indicators(entry):
		clear()
		return
	if not _ensure_presentation():
		clear()
		return
	_ensure_pool(p_cells.size())
	for i: int in range(p_cells.size()):
		var cell: Vector3i = p_cells[i]
		var indicator: RuleCheckIndicator3D = _indicators[i]
		indicator.visible = true
		indicator.global_position = _indicator_position(cell)
		# See update_for_cell: pooled quads must lose any wall-plane rotation.
		indicator.global_rotation = Vector3.ZERO
		var cell_map: Dictionary = _service.validate_cell_map(cell, entry)
		indicator.set_valid(
			cell_map.has(cell) and (cell_map[cell] as Array[String]).is_empty())
	for hidden_index in range(p_cells.size(), _indicators.size()):
		_indicators[hidden_index].visible = false


## Shows per-cell indicators from an explicit validity map (cell Vector3i ->
## bool valid). Used by flows without an object entry (e.g. terrain ghosts),
## where the caller computed validity itself. Cells missing from the map read
## as blocked. [param p_on_cell_floor] keeps flat terrain feedback on its
## editing plane instead of lifting it onto a foreground terrain surface.
func show_cells(p_cells: Array[Vector3i], p_valid: Dictionary, p_on_cell_floor: bool = false) -> void:
	if _service == null or _grid == null or p_cells.is_empty():
		clear()
		return
	if not _ensure_presentation():
		clear()
		return
	_ensure_pool(p_cells.size())
	for i: int in range(p_cells.size()):
		var cell: Vector3i = p_cells[i]
		var indicator: RuleCheckIndicator3D = _indicators[i]
		indicator.visible = true
		indicator.global_position = _indicator_position(cell, p_on_cell_floor)
		# See update_for_cell: pooled quads must lose any wall-plane rotation.
		indicator.global_rotation = Vector3.ZERO
		indicator.set_valid(bool(p_valid.get(cell, false)))
	for hidden_index in range(p_cells.size(), _indicators.size()):
		_indicators[hidden_index].visible = false


## Shows one flat ground-tile indicator for previewing a FACE entry: the
## quad marks the host cell (never the wall plane) and is tinted from
## [method ObjectPlacementService3D.validate_face].
func update_for_face(p_cell: Vector3i, p_face_normal: Vector3i) -> void:
	if _service == null or _grid == null:
		return
	var entry: ScenePlacementEntry = _service.get_active_entry()
	if entry == null or p_cell == ObjectPlacementService3D.MISS:
		clear()
		return
	if not _ensure_presentation():
		clear()
		return
	_ensure_pool(1)
	var indicator: RuleCheckIndicator3D = _indicators[0]
	indicator.visible = true
	indicator.global_position = _indicator_position(p_cell)
	indicator.global_rotation = Vector3.ZERO
	indicator.set_valid(_service.validate_face(p_cell, p_face_normal, entry).is_empty())
	for hidden_index in range(1, _indicators.size()):
		_indicators[hidden_index].visible = false


## Shows the same spanned tiles as an EDGE hover through update_for_cell.
## Tinted from [method ObjectPlacementService3D.validate_edge].
func update_for_edge(p_cell: Vector3i, p_edge: Vector3i) -> void:
	if _service == null or _grid == null:
		return
	var entry: ScenePlacementEntry = _service.get_active_entry()
	if entry == null or p_cell == ObjectPlacementService3D.MISS:
		clear()
		return
	if not _ensure_presentation():
		clear()
		return
	_show_edge_span(p_cell, p_edge, entry)


## Shows one intersection-projected indicator for previewing a CORNER
## mount. The quad marks the actual claimed grid intersection —
## tinted from [method ObjectPlacementService3D.validate_corner] so the
## feedback exposes the same structural host contract (two orthogonal
## hosts, occupied-intersection rejection) the commit path evaluates.
## It never falls back to a ground-cell projection.
func update_for_corner(p_cell: Vector3i, p_corner: Vector3i) -> void:
	if _service == null or _grid == null:
		return
	var entry: ScenePlacementEntry = _service.get_active_entry()
	if entry == null or p_cell == ObjectPlacementService3D.MISS:
		clear()
		return
	if not _ensure_presentation():
		clear()
		return
	_ensure_pool(1)
	var indicator: RuleCheckIndicator3D = _indicators[0]
	indicator.visible = true
	var surface: float = ObjectPlacementGeometry3D.resolve_surface_height(
		ObjectPlacementGeometry3D.column_key(p_cell), _grid, _settings)
	indicator.global_position = ObjectPlacementGeometry3D.corner_position(
		p_cell, p_corner, _grid, surface) + Vector3(0.0, SURFACE_LIFT, 0.0)
	indicator.global_rotation = Vector3(0.0, ObjectPlacementGeometry3D.corner_yaw(p_corner), 0.0)
	indicator.set_valid(_service.validate_corner(p_cell, p_corner, entry).is_empty())
	for hidden_index in range(1, _indicators.size()):
		_indicators[hidden_index].visible = false


## Hides all indicators (pool retained for reuse).
func clear() -> void:
	_prune_freed_indicators()
	for indicator in _indicators:
		if is_instance_valid(indicator):
			indicator.visible = false


func get_indicators() -> Array[RuleCheckIndicator3D]:
	return _indicators


## Visible indicator count — test/debug convenience.
func get_visible_count() -> int:
	var count: int = 0
	for indicator in _indicators:
		if is_instance_valid(indicator) and indicator.visible:
			count += 1
	return count


func _indicator_position(p_cell: Vector3i, p_on_cell_floor: bool = false) -> Vector3:
	var base: Vector3 = _grid.to_global(_grid.map_to_local(p_cell))
	# `base.y` is the cell centre. Empty columns and cells above the terrain
	# row use the cell floor, which is the seat of the next stacked piece.
	# A cell on or under the terrain row keeps the mesh top, so a thin pad
	# and face/edge quads stay put.
	var floor_y: float = ObjectPlacementGeometry3D.empty_column_floor_y(p_cell, _grid)
	var y: float = floor_y
	if not p_on_cell_floor:
		var surface: float = ObjectPlacementGeometry3D.resolve_surface_height(p_cell, _grid, _settings)
		var row: int = ObjectPlacementGeometry3D.resolve_surface_row(p_cell, _grid, _settings)
		if surface != ObjectPlacementGeometry3D.NO_GROUND \
				and (row == GridMap.INVALID_CELL_ITEM or p_cell.y <= row):
			y = surface
		elif surface != ObjectPlacementGeometry3D.NO_GROUND:
			# A stacked preview stands a storey per row above the surface, so its
			# quad rides that seat. The raw cell floor is half a cell lower, inside
			# the room the preview stands on.
			# A seat BELOW the cell floor is not a seat: an entry that does not
			# stack on column support (or no entry selected) has no storey offset,
			# and sinking the quad to the pad top draws it inside the piece it
			# marks (#1868 regression, iso 2.5D surface alignment).
			y = maxf(y, surface + ObjectPlacementGeometry3D.storey_offset_y(
				p_cell, row, _grid, _service.get_active_entry() if _service != null else null))
	return Vector3(base.x, y + SURFACE_LIFT, base.z)


func _ensure_pool(p_count: int) -> void:
	# Pooled indicators are scene content and can be freed outside
	# the placement lifecycle. Prune deleted entries before indexing so the
	# next update heals the pool instead of touching a freed object.
	_prune_freed_indicators()
	while _indicators.size() < p_count:
		var indicator := RuleCheckIndicator3D.new()
		indicator.enabled = false  # validity is service-driven, not physics-driven
		indicator.valid_material = _valid_material
		indicator.invalid_material = _invalid_material
		var mesh := MeshInstance3D.new()
		mesh.mesh = _quad_mesh
		mesh.material_override = _valid_material
		indicator.validity_mesh = mesh
		indicator.add_child(mesh)
		add_child(indicator)
		_indicators.append(indicator)


## Drops pooled indicators that were freed outside the placement lifecycle.
## Called by _ensure_pool before any indexing; every update path funnels
## through the pool, so one prune point covers all of them.
func _prune_freed_indicators() -> void:
	if _indicators.is_empty():
		return
	var live: Array[RuleCheckIndicator3D] = []
	for indicator in _indicators:
		if is_instance_valid(indicator):
			live.append(indicator)
	_indicators = live

func _make_material(p_color: Color, _p_mode: int, p_valid: bool) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = p_color
	if not p_valid and _settings.get_blocked_pattern_texture() != null:
		material.albedo_texture = _settings.get_blocked_pattern_texture()
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	# Transparent mount quads must not fight the ghost depth or disappear
	# at grazing camera angles; depth testing is disabled for every visible
	# presentation mode. HIDDEN is handled before a material is built.
	material.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	# Default (null profile or indicator_no_depth_test = true) draws through
	# foreground geometry so fixed iso rays don't hide the target cell behind
	# boxes. Freelook 3D profiles can set indicator_no_depth_test = false so
	# floor quads respect depth behind walls and posts in front of them.
	var profile: PlacementPresentationProfile3D = _settings.presentation_profile \
		if _settings != null else null
	material.no_depth_test = profile.indicator_no_depth_test if profile != null else true
	material.render_priority = 1
	return material
