## Shows the selected terrain on the hovered cell while painting terrain.
##
## Add one to the level scene; the [GridPlacementHost] connects it. It uses
## the target map's TileSet, so the preview matches the painted result on
## square and isometric maps.
@icon("res://addons/grid_placement/systems/grid_targeting/grid_targeter/grid_targeter_1.png")
class_name TerrainPreview
extends PlacementNode2D

## Scene-tree group the preview adds itself to.
const PREVIEW_GROUP := &"grid_placement_terrain_preview"

## Tint of the terrain preview.
@export var preview_self_modulate: Color = Color(0.6, 0.8, 1.0, 0.6)

var _placement_host: GridPlacementHost
var _session: PlacementSession
var _targeting_state: GridTargetingState
var _terrain_service: TerrainServiceContract
var _preview_layer: TileMapLayer
var _invalid_preview_layer: TileMapLayer
var _current_cell: Vector2i = Vector2i.MAX
var _current_terrain: StringName = StringName()
var _current_brush_shape: int = -1  ## Cached for change detection
var _current_drag_start: Vector2i = Vector2i.ZERO  ## Cached for change detection
var _current_drag_active: bool = false  ## Cached for change detection
var _current_cell_count: int = -1  ## Tracked for multi-cell drag updates
var _current_last_cell: Vector2i = Vector2i.MAX  ## Tracked for multi-cell drag updates
var _current_pending_active: bool = false  ## Tracked for FLOOD_FILL anchor/commit
var _current_invalid_count: int = -1  ## Tracked for validation changes
var _solved_map: TileMapLayer  ## Map the displayed solve was computed against
var _solved_terrain: StringName  ## Terrain the displayed solve painted

# Derived preview cache only; generation and validation remain host/service-owned.
var _refresh_key: Array = []
var _refresh_tick: int = -1
var _observed_map: TileMapLayer

var _highlight_settings: HighlightSettings

func resolve_placement_dependencies(p_container: PlacementSession) -> void:
	_session = p_container if p_container != null else null
	_targeting_state = p_container.get_states().targeting if p_container != null else null
	var settings := p_container.get_settings() if p_container != null else null
	_highlight_settings = settings.visual.get_highlight() if settings != null and settings.visual != null else null
	if _session != null and _session.get_mode_state() != null:
		var mode_state := _session.get_mode_state()
		if not mode_state.mode_changed.is_connected(_on_mode_changed):
			mode_state.mode_changed.connect(_on_mode_changed)
	if p_container != null:
		var refresh_after_edit := request_refresh.unbind(1)
		for changed: Signal in [p_container.get_states().building.post_terrain_paint, p_container.get_states().building.post_terrain_removed]:
			if not changed.is_connected(refresh_after_edit):
				changed.connect(refresh_after_edit)
	_ensure_preview_layers()
	_on_mode_changed(_session.get_mode_state().current if _session != null else PlacementEnums.Mode.OFF)


func resolve_placement_runtime(
	p_host: GridPlacementHost,
	p_session: PlacementSession,
) -> void:
	_placement_host = p_host
	_session = p_session
	_targeting_state = p_session.get_targeting_state() if p_session != null else null
	_terrain_service = p_host.get_terrain_service_for_session(p_session) if p_host != null else null
	request_refresh()
	set_physics_process(_is_terrain_preview_active())

func _ready() -> void:
	_ensure_preview_layers()
	add_to_group(PREVIEW_GROUP)
	# Same enter-tree/ready ordering as ObjectDragShapePreview: the host
	# binds before _ready runs, so only idle when still unbound — otherwise
	# the terrain ghost never ticks in live demos.
	if _placement_host == null or _session == null:
		set_physics_process(false)


func refresh_now() -> void:
	request_refresh()
	_physics_process(0.0)


func request_refresh() -> void:
	_current_cell = Vector2i.MAX
	_current_cell_count = -1
	_refresh_key = []
	_refresh_tick = -1


## Re-syncs physics polling with the authoritative painting state. The host
## calls this after place-machine transitions that do not change Mode
## (terrain/object select/clear), where [_on_mode_changed] cannot fire and
## the ghost would otherwise never scrub now that idle polling is off.
func sync_active_state() -> void:
	var active := _is_terrain_preview_active()
	set_physics_process(active)
	if not active:
		_clear_preview()

func _ensure_preview_layers() -> void:
	if _preview_layer != null:
		return
	_preview_layer = TileMapLayer.new()
	_preview_layer.name = "TerrainPreviewLayer"
	_preview_layer.self_modulate = preview_self_modulate
	_preview_layer.top_level = true # follow the target map's transform, not this node's
	_preview_layer.visible = false
	add_child(_preview_layer)

	_invalid_preview_layer = TileMapLayer.new()
	_invalid_preview_layer.name = "TerrainInvalidPreviewLayer"
	_invalid_preview_layer.self_modulate = Color(1.0, 0.3, 0.3, 0.7) # Default fail red
	if _highlight_settings:
		_invalid_preview_layer.self_modulate = _highlight_settings.move_invalid_color
	_invalid_preview_layer.top_level = true
	_invalid_preview_layer.visible = false
	add_child(_invalid_preview_layer)

func _on_mode_changed(_p_mode: PlacementEnums.Mode) -> void:
	var active := _is_terrain_preview_active()
	set_physics_process(active)
	if not active:
		_clear_preview()
	elif is_inside_tree():
		_current_cell = Vector2i.MAX

func _physics_process(_delta: float) -> void:
	_ensure_runtime_dependencies()
	if _placement_host == null or _session == null or _targeting_state == null:
		return
	var target_map: TileMapLayer = _targeting_state.target_map
	var positioner: Node2D = _targeting_state.positioner
	var terrain_name: StringName = _get_selected_terrain_name()
	if not _is_terrain_preview_active():
		_clear_preview()
		return
	if target_map == null or not target_map.is_inside_tree() or positioner == null or terrain_name.is_empty():
		_clear_preview()
		return
	# Route exactly like the commit: an entry/palette target_layer_name
	# (fences) paints on a dedicated layer, and the ghost must solve against
	# that layer's neighbors — not the default target_map's — or the autotile
	# graphics diverge from what the commit stamps (#1522).
	target_map = _resolve_preview_map(target_map, terrain_name)

	if target_map != _observed_map:
		if is_instance_valid(_observed_map):
			_observed_map.changed.disconnect(request_refresh)
		_observed_map = target_map
		_observed_map.changed.connect(request_refresh)
		request_refresh()
	var brush_state := _placement_host.get_brush_state_for_session(_session)
	var current := target_map.local_to_map(target_map.to_local(positioner.global_position))
	var settings := _session.get_settings().building
	var key := [brush_state, brush_state.get_brush_shape(), current,
		brush_state.get_drag_start(), brush_state.is_terrain_dragging(), brush_state.is_pending(),
		brush_state.get_pending_cells().duplicate(), brush_state.has_commit_stamp(),
		terrain_name, _session.selected_terrain_entry, _session.selected_terrain_palette,
		target_map, target_map.tile_set, target_map.global_transform, settings.max_terrain_brush_cells]
	var tick := Engine.get_physics_frames()
	# SINGLE stays live every frame. Bulk previews use the same refresh cadence
	# as object drags; cell/lifecycle/selection changes and placement edits bypass it.
	if brush_state.get_brush_shape() != PlacementEnums.ObjectTool.SINGLE \
		and key == _refresh_key and _refresh_tick >= 0 \
		and tick - _refresh_tick < PlacementSettings.DRAG_PREVIEW_REFRESH_INTERVAL_TICKS:
		return
	_refresh_key = key
	_refresh_tick = tick

	var preview_cells := _placement_host.get_terrain_preview_cells_for_session(
		_session,
		target_map,
		terrain_name,
	)

	# Post-commit scrub: a successful paint stamps its cells on the brush
	# state. While the recomputed preview is exactly that set under the
	# same terrain, hide the ghost instead of re-tinting the committed
	# region. Any divergence (cursor move, new terrain/shape, fresh
	# anchor or drag) previews normally without touching the stamp — the
	# brush lifecycle owns when it is cleared.
	if _is_commit_residue(preview_cells, terrain_name, brush_state):
		_clear_preview()
		return

	var cell_count: int = preview_cells.size()
	var last_cell: Vector2i = preview_cells[-1] if not preview_cells.is_empty() else Vector2i.MAX
	var brush_shape: int = brush_state.get_brush_shape() if brush_state else PlacementEnums.ObjectTool.SINGLE
	var drag_start: Vector2i = brush_state.get_drag_start() if brush_state else Vector2i.ZERO
	var drag_active: bool = brush_state.is_terrain_dragging() if brush_state else false
	var pending_active: bool = brush_state.is_pending() if brush_state else false

	# Validate every preview cell in ONE batch pass (shared cache + rules resolved
	# once). This replaces the old per-cell loop that rescanned the whole TileSet
	# per cell — the source of the flood-fill lag. A scheduled bulk refresh
	# still observes dynamic collisions and rule/resource changes.
	var valid_cells: Array[Vector2i] = []
	var invalid_cells: Array[Vector2i] = []
	var entry: TilePlacementEntry = _session.selected_terrain_entry
	var palette: TerrainPalette = _session.selected_terrain_palette
	var issue_map: Dictionary = {}
	if _terrain_service:
		issue_map = _terrain_service.validate_terrain_cells(terrain_name, preview_cells, target_map, _targeting_state, entry, palette)
	for cell in preview_cells:
		if issue_map.has(cell):
			invalid_cells.append(cell)
		else:
			valid_cells.append(cell)
	# Drag-shape UX: no red until the drag preview is actually showing.
	# Hovering in LINE/RECTANGLE/FLOOD modes paints valid anchors only; the
	# invalid layer appears once the gesture starts (drag/pending) — or
	# always in SINGLE mode, where hover IS the placement preview.
	if not _show_invalid_for(brush_shape, drag_active, pending_active):
		invalid_cells = []

	var target_modulate := preview_self_modulate
	if _highlight_settings:
		target_modulate = _highlight_settings.build_preview_color

	var invalid_modulate := Color(1.0, 0.3, 0.3, 0.7)
	if _highlight_settings:
		invalid_modulate = _highlight_settings.move_invalid_color

	# Repaint guard: skip the set_cells_terrain_connect repaint when nothing
	# changed (validity included), and only refresh the tint.
	if (
		cell_count == _current_cell_count
		and invalid_cells.size() == _current_invalid_count
		and last_cell == _current_last_cell
		and terrain_name == _current_terrain
		and brush_shape == _current_brush_shape
		and drag_start == _current_drag_start
		and drag_active == _current_drag_active
		and pending_active == _current_pending_active
		and _preview_layer.visible
	):
		_preview_layer.self_modulate = target_modulate
		_invalid_preview_layer.self_modulate = invalid_modulate
		return

	_paint_preview_multi_sorted(target_map, valid_cells, invalid_cells, terrain_name)
	_preview_layer.self_modulate = target_modulate
	_invalid_preview_layer.self_modulate = invalid_modulate
	_current_cell_count = cell_count
	_current_invalid_count = invalid_cells.size()
	_current_last_cell = last_cell
	_current_brush_shape = brush_shape
	_current_drag_start = drag_start
	_current_drag_active = drag_active
	_current_pending_active = pending_active


## True when [param p_cells] is exactly the brush state's post-commit stamp
## under the same terrain: the ghost must hide instead of re-tinting the
## committed region. Presentation observes only — the stamp is owned and
## cleared by the brush lifecycle (shape/drag/anchor changes, host commits),
## never by this preview.
## True when the invalid layer may paint: always in SINGLE mode (hover is
## the preview), otherwise only while a drag gesture or flood anchor is
## live. Pure brush-lifecycle logic, unit-covered.
func _show_invalid_for(p_brush_shape: int, p_drag_active: bool, p_pending_active: bool) -> bool:
	if p_brush_shape == PlacementEnums.ObjectTool.SINGLE:
		return true
	return p_drag_active or p_pending_active


func _is_commit_residue(p_cells: Array[Vector2i], p_terrain: StringName, p_brush_state: BrushState) -> bool:
	if p_brush_state == null or not p_brush_state.has_commit_stamp():
		return false
	if p_terrain != p_brush_state.get_commit_stamp_terrain():
		return false
	var stamped: Dictionary[Vector2i, bool] = p_brush_state.get_commit_stamp_cells()
	for cell in p_cells:
		if not stamped.has(cell):
			return false
	return true


func _is_terrain_preview_active() -> bool:
	return (
		_placement_host != null
		and _session != null
		and _placement_host.is_painting_terrain_for_session(_session)
	)


func _ensure_runtime_dependencies() -> void:
	if _session != null and _targeting_state != null and _placement_host != null and _terrain_service != null:
		return
	if _targeting_state == null and _session != null and _session.get_states() != null:
		_targeting_state = _session.get_states().targeting
	if _terrain_service == null and _placement_host != null and _session != null:
		_terrain_service = _placement_host.get_terrain_service_for_session(_session)
	if _highlight_settings == null and _session != null and _session.get_settings() != null and _session.get_settings().visual != null:
		_highlight_settings = _session.get_settings().visual.get_highlight()


func _get_selected_terrain_name() -> StringName:
	return _session.selected_terrain_name if _session != null else StringName()


## The layer the commit will paint on: the same TerrainLayerRouting decision
## TerrainPlacementService2D makes from the session entry/palette, so ghost
## and commit solve against the same neighbors. Falls back to [param
## p_default] exactly when the commit does (no entry/palette layer pin).
func _resolve_preview_map(p_default: TileMapLayer, p_terrain_name: StringName) -> TileMapLayer:
	var maps: Array = _targeting_state.maps if _targeting_state != null else []
	var entry: TilePlacementEntry = _session.selected_terrain_entry if _session != null else null
	var palette: TerrainPalette = _session.selected_terrain_palette if _session != null else null
	return TerrainLayerRouting.resolve(maps, entry, palette, p_terrain_name, p_default, "TerrainPreview")


func _paint_preview_multi_sorted(p_target_map: TileMapLayer, p_valid_cells: Array[Vector2i], p_invalid_cells: Array[Vector2i], p_terrain_name: StringName) -> void:
	if p_valid_cells.is_empty() and p_invalid_cells.is_empty():
		_clear_preview()
		return
	if p_target_map.tile_set == null:
		_clear_preview()
		return

	var resolved := TerrainTilePainter.resolve_terrain_by_name(p_target_map.tile_set, p_terrain_name)
	if resolved == null:
		_clear_preview()
		return

	var preview_tileset := p_target_map.tile_set.duplicate() as TileSet
	for i in preview_tileset.get_physics_layers_count():
		preview_tileset.set_physics_layer_collision_layer(i, 0)
		preview_tileset.set_physics_layer_collision_mask(i, 0)

	# Setup valid layer
	_preview_layer.tile_set = preview_tileset
	_preview_layer.global_transform = p_target_map.global_transform
	_solve_ghost_layer(_preview_layer, p_target_map, p_valid_cells, resolved.terrain_set, resolved.terrain)

	# Setup invalid layer
	_invalid_preview_layer.tile_set = preview_tileset
	_invalid_preview_layer.global_transform = p_target_map.global_transform
	_solve_ghost_layer(_invalid_preview_layer, p_target_map, p_invalid_cells, resolved.terrain_set, resolved.terrain)
	_current_cell = p_valid_cells[0] if not p_valid_cells.is_empty() else (p_invalid_cells[0] if not p_invalid_cells.is_empty() else Vector2i.MAX)
	_current_terrain = p_terrain_name
	_solved_map = p_target_map
	_solved_terrain = p_terrain_name


## Solves one ghost layer to the exact tiles the commit will produce.
## The old paint connected the preview cells on an EMPTY layer, so the
## solver picked variants against void while the commit solves against the
## live neighbors (preview autotile never matched post-placement). Now the
## layer first mirrors the committed neighborhood (preview cells + their
## 1-ring, the only cells the solver reads), runs the commit-identical
## solver sequence (connect targets, refresh neighbor groups by their own
## terrain, reconnect drifted targets — mirroring TerrainTilePainter's
## apply_plan, which owns the commit sequence), then erases the mirrored
## context so only the preview cells render. Empty input clears + hides.
func _solve_ghost_layer(p_layer: TileMapLayer, p_target_map: TileMapLayer, p_cells: Array[Vector2i], p_terrain_set: int, p_terrain: int) -> void:
	p_layer.clear()
	if p_cells.is_empty():
		p_layer.visible = false
		return
	var wanted := {}
	for cell: Vector2i in p_cells:
		wanted[cell] = true
	var is_hex: bool = p_target_map.tile_set.tile_shape == TileSet.TILE_SHAPE_HEXAGON
	var context := {}
	for cell: Vector2i in p_cells:
		context[cell] = true
		for neighbor: Vector2i in BrushShapeGenerator.get_neighbors(cell, is_hex):
			context[neighbor] = true
	for cell: Vector2i in context:
		var src := p_target_map.get_cell_source_id(cell)
		if src != -1:
			p_layer.set_cell(cell, src, p_target_map.get_cell_atlas_coords(cell),
				p_target_map.get_cell_alternative_tile(cell))
	var painter := TerrainTilePainter.new()
	var plan := painter.build_plan_multi(p_layer, p_cells, p_terrain_set, p_terrain)
	if plan.is_successful():
		p_layer.set_cells_terrain_connect(plan.target_cells, plan.terrain_set, plan.terrain, false)
		for group: TerrainTilePainter.TerrainRefreshGroup in plan.refresh_groups:
			p_layer.set_cells_terrain_connect(group.cells, group.terrain_set, group.terrain, false)
		_reconnect_ghost_targets_if_drifted(p_layer, plan)
	p_layer.update_internals()
	for cell: Vector2i in context:
		if not wanted.has(cell):
			p_layer.set_cell(cell, -1)
	p_layer.visible = true


## Ghost-side mirror of the commit's drift reconnect: when a neighbor-group
## refresh overrode a preview cell onto another terrain of the set, paint
## the requested terrain back over the brush (MATCH_SIDES variants such as
## fence rails stay intact instead of collapsing onto one atlas tile).
func _reconnect_ghost_targets_if_drifted(p_layer: TileMapLayer, p_plan: TerrainTilePainter.TerrainPlacementPlan) -> void:
	var drifted := false
	for cell: Vector2i in p_plan.target_cells:
		var td: TileData = p_layer.get_cell_tile_data(cell)
		if td == null or td.get_terrain_set() != p_plan.terrain_set or td.get_terrain() != p_plan.terrain:
			drifted = true
			break
	if drifted:
		p_layer.set_cells_terrain_connect(p_plan.target_cells, p_plan.terrain_set, p_plan.terrain, false)


## Solved triples the ghost currently displays, for commit pinning (#1522):
## {"map", "terrain", "triples": {cell: [source, atlas_coords, alternative]}}.
## The commit stamps these instead of re-solving, because the engine solver
## picks randomly among matching variants and a second solve can differ from
## what the player saw. Both ghost layers are included (valid and invalid),
## keyed by cell; the commit only stamps cells it is painting.
func _get_solved_preview_triples() -> Dictionary:
	var triples := {}
	for layer: TileMapLayer in [_preview_layer, _invalid_preview_layer]:
		if layer == null:
			continue
		for cell: Vector2i in layer.get_used_cells():
			if triples.has(cell):
				continue
			triples[cell] = [layer.get_cell_source_id(cell),
				layer.get_cell_atlas_coords(cell), layer.get_cell_alternative_tile(cell)]
	return {"map": _solved_map, "terrain": _solved_terrain, "triples": triples}


func _clear_preview() -> void:
	if _preview_layer == null:
		return
	_preview_layer.clear()
	_preview_layer.visible = false
	if _invalid_preview_layer:
		_invalid_preview_layer.clear()
		_invalid_preview_layer.visible = false
	_current_cell = Vector2i.MAX
	_current_cell_count = -1
	_current_invalid_count = -1
	_refresh_key = []
	_refresh_tick = -1
	_current_last_cell = Vector2i.MAX
	_current_terrain = StringName()
	_current_brush_shape = -1
	_current_drag_start = Vector2i.ZERO
	_current_drag_active = false
	_current_pending_active = false
	_solved_map = null
	_solved_terrain = StringName()
