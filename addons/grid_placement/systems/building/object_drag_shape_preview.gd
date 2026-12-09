## Live shape indicator for object multi-cell drags (LINE, RECTANGLE_FILL,
## RECTANGLE_OUTLINE).
##
## Terrain brushes already ghost the full pending shape while dragging
## (TerrainPreview); object drags previously showed only the single cursor
## ghost, so the area a release stamps was invisible. This node draws the
## pending shape from the session brush state's drag start to the live
## cursor cell: the exact generated cell path for LINE, a map-aligned polygon
## for rectangle shapes, and translucent fill only for RECTANGLE_FILL.
##
## On top of the span geometry, the overlay marks the ordered-simulation
## candidates: each shape cell, in commit order, whose footprint rect is
## anchored on mapped tile data and free of committed records plus
## already-accepted cells. Only these cells get placement markers, so a
## multi-cell drag shows the sparse subset it will actually stamp. Full
## rules still gate each commit, so commit results are always a subset of
## the preview — never more. The OBJECT_GHOSTS style draws a translucent
## copy of the live preview's sprites on those same cells instead of the
## map-shaped markers.
##
## Wiring: place one under World next to TerrainPreview. The host binder calls
## resolve_placement_runtime(host, session); the node then polls the session
## brush lifecycle every physics frame and hides itself whenever no object
## drag is active, so release, cancel, mode-exit, and session paths need no
## explicit teardown calls. 2D GRID TileMapLayer sessions only: without a
## target map (3D sessions) the node stays hidden.
@icon("res://addons/grid_placement/systems/grid_targeting/grid_targeter/grid_targeter_1.png")
class_name ObjectDragShapePreview
extends PlacementNode2D

## Scene-tree group so the host or tools can refresh all shape previews.
const PREVIEW_GROUP := "grid_placement_object_shape_preview"

## Fallback outline color when no highlight settings resolve.
const FALLBACK_OUTLINE := Color(0.6, 0.6, 1.0, 0.8)
## Fill alpha applied over the resolved outline color.
const FILL_ALPHA := 0.22

## Draw geometry for one drag frame. [member kind] is &"line", &"rect", or
## &"none"; [member points] and [member rect] are world space.
class Geometry:
	extends RefCounted
	var kind: StringName = &"none"
	var points: PackedVector2Array = PackedVector2Array()
	## World-space AABB of [member points].
	var rect: Rect2 = Rect2()
	## True only for RECTANGLE_FILL.
	var fill: bool = false
	## Ordered-simulation candidates, in commit order.
	var accepted_cells: Array[Vector2i] = []
	## World footprint rects, parallel to [member accepted_cells].
	var accepted_rects: Array[Rect2] = []
	## World-space tile markers, parallel to the accepted placement anchors.
	var marker_polygons: Array[PackedVector2Array] = []
	var marker_texture: Texture2D
	## The live cursor cell (where the live preview already draws).
	var current_cell: Vector2i = Vector2i.ZERO
	## The resolved [enum PlacementSettings.DragGhostStyle].
	var style: int = PlacementSettings.DragGhostStyle.PER_OBJECT_MARKERS

	func _init(p_kind: StringName = &"none", p_points := PackedVector2Array(), p_fill := false) -> void:
		kind = p_kind
		points = p_points
		rect = ObjectDragShapePreview._aabb_for_points(p_points)
		fill = p_fill

	func is_none() -> bool:
		return kind == &"none"

	## True when drawing [param p_other] would produce the same picture.
	func draws_same_as(p_other: Geometry) -> bool:
		return p_other != null and kind == p_other.kind and points == p_other.points \
			and rect == p_other.rect and fill == p_other.fill \
			and marker_polygons == p_other.marker_polygons and marker_texture == p_other.marker_texture \
			and style == p_other.style


var _placement_host: GridPlacementHost
var _session: PlacementSession
var _outline_color: Color = FALLBACK_OUTLINE

# Change-detection cache: redraw only when the drawn geometry changes.
var _drawn: Geometry = null
var _drawn_visible: bool = false
# Authored z_index, restored when the style is not OBJECT_GHOSTS (ghosts
# draw at the live preview's z so they sit over the placed objects).
var _authored_z_index: int = 0
# Simulation memo: the ordered sim rebuilds indicators per candidate, so
# identical drag inputs reuse the last result instead of re-simulating
# every physics tick. Any input change re-sims immediately; unchanged
# inputs re-sim at most every SIM_REFRESH_INTERVAL_TICKS (catches
# physics/cost drift the key cannot see). Half a second: drift is rare
# while a big-rect re-sim costs frames, so idle refresh stays infrequent.
const SIM_REFRESH_INTERVAL_TICKS := PlacementSettings.DRAG_PREVIEW_REFRESH_INTERVAL_TICKS
var _sim_key: Array = []
var _geometry_key: Array = []
var _sim_result := ObjectPlacementService.OrderedSim.new()
var _sim_tick: int = -1
## Full simulations run (memo misses). Diagnostics + regression cover for
## the polling gate: repeated identical updates must not increment this.
var _sim_runs: int = 0

## Last computed geometry, exposed for tests and proof drivers.
var _last_geometry := Geometry.new()


func _ready() -> void:
	top_level = true
	_authored_z_index = z_index
	add_to_group(PREVIEW_GROUP)
	visible = false
	# The host binds scene consumers in the controller's _enter_tree, which
	# always runs before any _ready: only idle when still unbound, so _ready
	# never clobbers an enter-tree binding (the ghost would never tick).
	if _placement_host == null or _session == null:
		set_physics_process(false)


## No-op: this preview takes its host/session pair through
## [method resolve_placement_runtime], so there is nothing to inject here.
## Without the override, the binder hits the PlacementNode2D abstract stub
## and logs a warning on every demo boot.
func resolve_placement_dependencies(_p_container: PlacementSession) -> void:
	pass


## Binds the real host/session contract used by scene consumers.
func resolve_placement_runtime(p_host: GridPlacementHost, p_session: PlacementSession) -> void:
	assert(p_host != null and p_session != null, "ObjectDragShapePreview requires a host and session")
	_placement_host = p_host
	_session = p_session
	_resolve_colors()
	if is_inside_tree():
		set_physics_process(true)
	request_refresh()


## Forces the next physics tick to recompute (used after wiring changes).
func request_refresh() -> void:
	_drawn = null
	_geometry_key = []
	_sim_key = []
	_sim_tick = -1


func _physics_process(_delta: float) -> void:
	update_preview()


## Recomputes visibility and geometry from the session brush lifecycle.
## Public so tests and proof drivers can drive it without physics frames.
func update_preview() -> void:
	var geometry := _compute_geometry()
	_last_geometry = geometry
	var should_show := not geometry.is_none()
	if should_show != visible:
		visible = should_show
	if not should_show:
		_clear_cache()
		return
	var ghosts := geometry.style == PlacementSettings.DragGhostStyle.OBJECT_GHOSTS
	z_index = _ghost_z_index() if ghosts else _authored_z_index
	# Ghost art follows the live preview (rotation, flip, validity tint),
	# which the geometry cache cannot see, so ghosts redraw every tick.
	if not ghosts and _drawn_visible == visible and geometry.draws_same_as(_drawn):
		return
	_drawn = geometry
	_drawn_visible = visible
	queue_redraw()


## Returns the last computed geometry.
func get_last_geometry() -> Geometry:
	return _last_geometry


## True while an object multi-cell drag shape should be drawn.
func is_shape_visible() -> bool:
	return visible and not _last_geometry.is_none()


func _compute_geometry() -> Geometry:
	var style := _resolve_drag_style()
	var none := Geometry.new()
	none.style = style
	if _placement_host == null or _session == null:
		return none
	var brush_state: BrushState = _placement_host.get_brush_state_for_session(_session)
	if brush_state == null or not brush_state.is_object_line_dragging():
		return none
	var shape: int = brush_state.get_brush_shape()
	if not _supports_shape(shape):
		return none
	var targeting := _targeting_state()
	if targeting == null:
		return none
	var target_map: TileMapLayer = targeting.target_map
	var positioner: Node2D = targeting.positioner
	if target_map == null or not is_instance_valid(target_map) or positioner == null:
		return none
	var start: Vector2i = brush_state.get_object_line_drag_start()
	var current: Vector2i = target_map.local_to_map(target_map.to_local(positioner.global_position))
	# Degenerate press (no motion yet): the ghost + validity quads already
	# cover the single cell, so span/markers stay hidden until the drag
	# actually spans cells. Keeps single-click placements clean while real
	# drags still preview the release.
	if start == current:
		return none
	var sim: ObjectPlacementService.OrderedSim
	if style != PlacementSettings.DragGhostStyle.SPAN_LINES:
		sim = _simulate_accepted(shape, start, current, target_map)
	# Memoize before generating LINE points, not merely before redraw.
	# Same-cell mouse motion has no effect on a snapped path. The sim still
	# refreshes dynamic rules on its existing schedule and replaces this key.
	var tile_set := target_map.tile_set
	if tile_set == null:
		return none
	var settings := _session.get_settings()
	var marker_texture: Texture2D = (settings.building.drag_marker_texture
		if settings != null and settings.building != null else null)
	var key := [shape, start, current, style, sim, marker_texture, target_map.get_instance_id(),
		target_map.global_transform, tile_set.get_instance_id(), tile_set.tile_size,
		tile_set.tile_shape, tile_set.tile_layout, tile_set.tile_offset_axis]
	if key == _geometry_key:
		return _last_geometry
	var geometry := geometry_for_cells(shape, start, current, target_map)
	geometry.style = style
	geometry.current_cell = current
	if sim != null:
		geometry.accepted_cells = sim.cells
		geometry.accepted_rects = sim.rects
		geometry.marker_texture = marker_texture
		for cell in sim.cells:
			geometry.marker_polygons.append(marker_polygon(target_map, cell, geometry.marker_texture != null))
	_geometry_key = key
	return geometry


## Drag ghost style from the session settings; defaults while unbound.
func _resolve_drag_style() -> int:
	if _session != null:
		var settings: GridPlacementSettings = _session.get_settings()
		if settings != null and settings.building != null:
			return settings.building.drag_ghost_style
	return PlacementSettings.DragGhostStyle.PER_OBJECT_MARKERS


## Runs the ordered-simulation candidates for the live drag through the
## object service (shared with the commit loop). Fails closed to no
## candidates when the service, selection, or coordinator cap is missing.
func _simulate_accepted(
	p_shape: int,
	p_start: Vector2i,
	p_current: Vector2i,
	p_map: TileMapLayer,
) -> ObjectPlacementService.OrderedSim:
	var empty := ObjectPlacementService.OrderedSim.new()
	if _placement_host == null or _session == null:
		return empty
	var service: ObjectPlacementService = _placement_host.get_object_placement_service()
	if service == null:
		return empty
	var entry: ScenePlacementEntry = _session.selected_entry
	if entry == null:
		return empty
	var coordinator: BrushCoordinator = _placement_host.get_brush_coordinator()
	var cap: int = (coordinator.max_brush_cells if coordinator != null
		else BrushShapeGenerator.MAX_BRUSH_CELLS)
	var placement_budget := BrushShapeGenerator.DEFAULT_OBJECT_DRAG_PLACEMENTS
	var settings: GridPlacementSettings = _session.get_settings()
	if settings != null and settings.building != null:
		placement_budget = settings.building.max_object_drag_placements
	var tile_size := Vector2i(16, 16)
	if p_map.tile_set != null:
		tile_size = p_map.tile_set.tile_size
	var placement_cap: int = service.effective_drag_cap(entry, tile_size, placement_budget)
	var preview: Node2D = service.get_preview()
	var rotation: float = preview.global_rotation if is_instance_valid(preview) else 0.0
	# Placed count catches world-occupancy changes during a drag.
	var states: PlacementStates = _session.get_states()
	var placed_count: int = (states.building.placed_parent.get_child_count()
		if states.building != null and states.building.placed_parent != null else -1)
	var tick := Engine.get_physics_frames()
	var key := [p_shape, p_start, p_current, entry.get_instance_id(), rotation, cap, placed_count, placement_cap]
	if key == _sim_key and _sim_tick >= 0 and tick - _sim_tick < SIM_REFRESH_INTERVAL_TICKS:
		return _sim_result
	_sim_runs += 1
	var cells: Array[Vector2i] = BrushShapeGenerator.generate(
		p_shape, p_start, p_current, p_map,
		BrushShapeGenerator.FloodFillMode.SAME_TERRAIN, Rect2i(), -1, cap)
	var result := service.simulate_ordered_cells(cells, entry, p_map, placement_cap)
	_sim_key = key
	_sim_result = result
	_sim_tick = tick
	return result


## Converts a drag (shape, start cell, current cell) into world-space draw
## geometry on [param p_map]. LINE uses BrushShapeGenerator so the preview
## follows the same Bresenham/hex cell path as commit. Rectangle polygons are
## derived from the map's X/Y cell basis rather than screen axes, so square
## and isometric maps both outline the same logical rectangle. Hex maps build
## the span from the generator's axial corners instead of Cartesian offset
## min/max, so the drawn region matches the cells the release will stamp.
## Unsupported object tools (for example FLOOD_FILL) fail closed
## instead of being drawn as an unrelated rectangle.
static func geometry_for_cells(
	p_shape: int,
	p_start: Vector2i,
	p_current: Vector2i,
	p_map: TileMapLayer,
) -> Geometry:
	var none := Geometry.new()
	if p_map == null or not is_instance_valid(p_map) or p_map.tile_set == null:
		return none
	if not _supports_shape(p_shape):
		return none
	if p_shape == PlacementEnums.ObjectTool.LINE:
		var line_cells: Array[Vector2i] = BrushShapeGenerator.generate(
			p_shape, p_start, p_current, p_map)
		var line_points := PackedVector2Array()
		for cell in line_cells:
			line_points.append(_cell_center(p_map, cell))
		if line_points.is_empty():
			return none
		return Geometry.new(&"line", line_points)

	if p_map.tile_set.tile_shape == TileSet.TILE_SHAPE_HEXAGON:
		return _hex_rect_geometry(p_shape, p_start, p_current, p_map, none)
	var min_cell := Vector2i(mini(p_start.x, p_current.x), mini(p_start.y, p_current.y))
	var max_cell := Vector2i(maxi(p_start.x, p_current.x), maxi(p_start.y, p_current.y))
	return _span_parallelogram(
		p_map, min_cell, max_cell, p_shape == PlacementEnums.ObjectTool.RECTANGLE_FILL)


## Hex rectangle span: corners come from the generator's axial range (the
## same extent the commit set iterates), not Cartesian offset min/max.
static func _hex_rect_geometry(
	p_shape: int,
	p_start: Vector2i,
	p_current: Vector2i,
	p_map: TileMapLayer,
	p_none: Geometry,
) -> Geometry:
	var corners := BrushShapeGenerator.hex_rect_corner_cells(p_start, p_current)
	if corners.size() != 4:
		return p_none
	var basis_x := _cell_center(p_map, corners[0] + Vector2i.RIGHT) - _cell_center(p_map, corners[0])
	var basis_y := _cell_center(p_map, corners[0] + Vector2i.DOWN) - _cell_center(p_map, corners[0])
	return _corners_parallelogram(
		p_map, corners, basis_x * 0.5, basis_y * 0.5,
		p_shape == PlacementEnums.ObjectTool.RECTANGLE_FILL)


## Four-corner span polygon with half-cell expansion. Corners are positional:
## top-left, top-right, bottom-right, bottom-left.
static func _span_parallelogram(
	p_map: TileMapLayer,
	p_min_cell: Vector2i,
	p_max_cell: Vector2i,
	p_fill: bool,
) -> Geometry:
	var basis_x := _cell_center(p_map, p_min_cell + Vector2i.RIGHT) - _cell_center(p_map, p_min_cell)
	var basis_y := _cell_center(p_map, p_min_cell + Vector2i.DOWN) - _cell_center(p_map, p_min_cell)
	return _corners_parallelogram(
		p_map,
		[
			p_min_cell,
			Vector2i(p_max_cell.x, p_min_cell.y),
			p_max_cell,
			Vector2i(p_min_cell.x, p_max_cell.y),
		],
		basis_x * 0.5, basis_y * 0.5, p_fill)


static func _corners_parallelogram(
	p_map: TileMapLayer,
	p_corners: Array,
	p_half_x: Vector2,
	p_half_y: Vector2,
	p_fill: bool,
) -> Geometry:
	var top_left := _cell_center(p_map, p_corners[0]) - p_half_x - p_half_y
	var top_right := _cell_center(p_map, p_corners[1]) + p_half_x - p_half_y
	var bottom_right := _cell_center(p_map, p_corners[2]) + p_half_x + p_half_y
	var bottom_left := _cell_center(p_map, p_corners[3]) - p_half_x + p_half_y
	var outline := PackedVector2Array([top_left, top_right, bottom_right, bottom_left, top_left])
	return Geometry.new(&"rect", outline, p_fill)


static func _supports_shape(p_shape: int) -> bool:
	return (
		p_shape == PlacementEnums.ObjectTool.LINE
		or p_shape == PlacementEnums.ObjectTool.RECTANGLE_FILL
		or p_shape == PlacementEnums.ObjectTool.RECTANGLE_OUTLINE
	)


## World-space center of a cell. TileMapLayer.map_to_local already returns
## the cell center, so this is a thin transform wrapper.
static func _cell_center(p_map: TileMapLayer, p_cell: Vector2i) -> Vector2:
	return p_map.to_global(p_map.map_to_local(p_cell))


static func _aabb_for_points(p_points: PackedVector2Array) -> Rect2:
	if p_points.is_empty():
		return Rect2()
	var min_point := p_points[0]
	var max_point := p_points[0]
	for point in p_points:
		min_point.x = minf(min_point.x, point.x)
		min_point.y = minf(min_point.y, point.y)
		max_point.x = maxf(max_point.x, point.x)
		max_point.y = maxf(max_point.y, point.y)
	return Rect2(min_point, max_point - min_point)


func _draw() -> void:
	var kind := _last_geometry.kind
	if kind == &"none":
		return
	var style := _last_geometry.style
	var fill := Color(_outline_color.r, _outline_color.g, _outline_color.b, FILL_ALPHA)
	if style == PlacementSettings.DragGhostStyle.SPAN_LINES:
		_draw_span_lines(kind, fill)
		return
	# Object ghosts fall back to markers when the preview has no sprite art.
	if style == PlacementSettings.DragGhostStyle.OBJECT_GHOSTS and _draw_object_ghosts():
		return
	var texture := _last_geometry.marker_texture
	var uv := PackedVector2Array([Vector2.ZERO, Vector2.RIGHT, Vector2.ONE, Vector2.DOWN])
	for world_polygon in _last_geometry.marker_polygons:
		var polygon := PackedVector2Array()
		for point in world_polygon:
			polygon.append(to_local(point))
		if texture != null:
			draw_polygon(polygon, PackedColorArray([_outline_color]), uv, texture)
		else:
			draw_colored_polygon(polygon, fill)
			polygon.append(polygon[0])
			draw_polyline(polygon, _outline_color, _line_width(), true)


## A map-aligned tile marker. Custom textures use the full tile rectangle so
## their alpha can author any silhouette instead of being clipped to the tile.
static func marker_polygon(p_map: TileMapLayer, p_cell: Vector2i, p_rectangular: bool = false) -> PackedVector2Array:
	var tile_set := p_map.tile_set
	var size := Vector2(tile_set.tile_size)
	var shape := TileSet.TILE_SHAPE_SQUARE if p_rectangular else tile_set.tile_shape
	var flat_hex := shape == TileSet.TILE_SHAPE_HEXAGON and tile_set.tile_offset_axis == TileSet.TILE_OFFSET_AXIS_VERTICAL
	var polygon_size := Vector2(size.y, size.x) if flat_hex else size
	var polygon := PlacementGeometryMath.get_tile_polygon(-polygon_size * 0.5, polygon_size, shape)
	var center := p_map.map_to_local(p_cell)
	for i in polygon.size():
		var point := Vector2(polygon[i].y, polygon[i].x) if flat_hex else polygon[i]
		polygon[i] = p_map.to_global(center + point)
	return polygon


## Object-ghosts style: a translucent copy of the live preview's sprites on
## every accepted cell except the cursor cell, where the live preview already
## sits. Each copy is the preview's own transform shifted by the offset from
## the positioner to that cell, so anchor offsets, rotation, and flips match
## what the commit will place. Only Sprite2D and AnimatedSprite2D art is
## copied. Returns false when there is no sprite art to draw.
func _draw_object_ghosts() -> bool:
	var targeting := _targeting_state()
	var service: ObjectPlacementService = (_placement_host.get_object_placement_service()
		if _placement_host != null else null)
	if targeting == null or service == null or targeting.positioner == null:
		return false
	var map: TileMapLayer = targeting.target_map
	var preview: Node2D = service.get_preview()
	if map == null or not is_instance_valid(map) or not is_instance_valid(preview):
		return false
	var sprites: Array[CanvasItem] = []
	_collect_sprite_art(preview, sprites)
	if sprites.is_empty():
		return false
	var current := _last_geometry.current_cell
	var cells := _last_geometry.accepted_cells.duplicate()
	# Far cells first so nearer ghosts overlap them, like the y-sorted world.
	cells.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return _cell_center(map, a).y < _cell_center(map, b).y)
	var to_local_xform := get_global_transform().affine_inverse()
	var origin: Vector2 = targeting.positioner.global_position
	for cell: Vector2i in cells:
		if cell == current:
			continue
		var shift := Transform2D(0.0, _cell_center(map, cell) - origin)
		for art in sprites:
			draw_set_transform_matrix(to_local_xform * shift * art.get_global_transform())
			_draw_sprite_art(art, _modulate_chain(art, preview))
	draw_set_transform_matrix(Transform2D.IDENTITY)
	return true


static func _collect_sprite_art(p_node: Node, r_out: Array[CanvasItem]) -> void:
	if p_node is CanvasItem and not (p_node as CanvasItem).visible:
		return
	if p_node is Sprite2D or p_node is AnimatedSprite2D:
		r_out.append(p_node)
	for child in p_node.get_children():
		_collect_sprite_art(child, r_out)


## Product of modulate from [param p_art] up to [param p_root] (which holds
## the preview ghost alpha), times the art's own self_modulate.
static func _modulate_chain(p_art: CanvasItem, p_root: Node2D) -> Color:
	var color := p_art.self_modulate
	var node: Node = p_art
	while node != null:
		if node is CanvasItem:
			color *= (node as CanvasItem).modulate
		if node == p_root:
			break
		node = node.get_parent()
	return color


## Draws one Sprite2D / AnimatedSprite2D frame in its own local space, the
## way the node itself draws (offset, centering, region, frames, flips).
func _draw_sprite_art(p_art: CanvasItem, p_color: Color) -> void:
	var texture: Texture2D = null
	var source := Rect2()
	var dest := Rect2()
	var flip_h := false
	var flip_v := false
	if p_art is Sprite2D:
		var sprite := p_art as Sprite2D
		texture = sprite.texture
		if texture == null:
			return
		var sheet := sprite.region_rect if sprite.region_enabled else Rect2(Vector2.ZERO, texture.get_size())
		var frame_size := sheet.size / Vector2(sprite.hframes, sprite.vframes)
		source = Rect2(sheet.position + Vector2(sprite.frame_coords) * frame_size, frame_size)
		dest = sprite.get_rect()
		flip_h = sprite.flip_h
		flip_v = sprite.flip_v
	else:
		var animated := p_art as AnimatedSprite2D
		if animated.sprite_frames == null or not animated.sprite_frames.has_animation(animated.animation):
			return
		texture = animated.sprite_frames.get_frame_texture(animated.animation, animated.frame)
		if texture == null:
			return
		source = Rect2(Vector2.ZERO, texture.get_size())
		var offset := animated.offset
		if animated.centered:
			offset -= texture.get_size() / 2.0
		dest = Rect2(offset, texture.get_size())
		flip_h = animated.flip_h
		flip_v = animated.flip_v
	if flip_h:
		dest.size.x = -dest.size.x
	if flip_v:
		dest.size.y = -dest.size.y
	draw_texture_rect_region(texture, dest, source, p_color)


## Ghosts share the live preview's z so they draw over placed objects.
func _ghost_z_index() -> int:
	if _session != null:
		var settings: GridPlacementSettings = _session.get_settings()
		if settings != null and settings.building != null:
			return settings.building.preview_instance_z_index
	return _authored_z_index


## Span-lines style: the drag line / rectangle outline / fill without
## per-cell markers.
func _draw_span_lines(p_kind: StringName, p_fill: Color) -> void:
	if p_kind == &"line":
		var points := _last_geometry.points
		if points.size() >= 1:
			var width := _line_width()
			if points.size() >= 2:
				draw_polyline(points, _outline_color, width)
			draw_circle(points[0], width * 0.75, _outline_color)
			if points.size() >= 2:
				draw_circle(points[points.size() - 1], width * 0.75, _outline_color)
	elif p_kind == &"rect":
		var rect_points := _last_geometry.points
		if rect_points.size() >= 5:
			if _last_geometry.fill:
				var polygon := PackedVector2Array([rect_points[0], rect_points[1], rect_points[2], rect_points[3]])
				draw_colored_polygon(polygon, p_fill)
			draw_polyline(rect_points, _outline_color, _line_width())


## Line/outline width scaled from the map cell size so the indicator reads
## at any zoom. Falls back to a constant when no map resolves.
func _line_width() -> float:
	var targeting := _targeting_state()
	if targeting != null and targeting.target_map != null and is_instance_valid(targeting.target_map):
		var tile_set: TileSet = targeting.target_map.tile_set
		if tile_set != null:
			var smallest := float(mini(tile_set.tile_size.x, tile_set.tile_size.y))
			var world_smallest: float = smallest * absf(targeting.target_map.global_scale.x)
			return maxf(2.0, world_smallest * 0.12)
	return 3.0


## Resolves the active session's targeting state, or null while unbound.
func _targeting_state() -> GridTargetingState:
	return _session.get_states().targeting if _session != null else null


func _resolve_colors() -> void:
	_outline_color = FALLBACK_OUTLINE
	if _session != null:
		var settings: GridPlacementSettings = _session.get_settings()
		if settings != null and settings.visual != null:
			_outline_color = settings.visual.get_highlight().build_preview_color


func _clear_cache() -> void:
	_drawn = null
	_drawn_visible = false
	_geometry_key = []
	_sim_key = []
	_sim_tick = -1
