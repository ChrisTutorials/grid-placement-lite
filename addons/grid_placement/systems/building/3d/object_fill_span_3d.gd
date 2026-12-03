## Line and rectangle fills for [ObjectPlacementService3D]: resolves one drag
## between two grid cells into the mounts the gesture places, previews them,
## and commits them in order through the service.
##
## Set the drag fields, then call [method cells] and pass the result to
## [method preview_edges] / [method cell_verdicts] while the drag moves and to
## [method commit] on release. CELL entries place one piece per span cell;
## EDGE entries mount one piece per authored span along the run. CORNER, FACE
## and TOP entries need a specific host per placement and are not fillable.
## [codeblock]
## var fill := ObjectFillSpan3D.new(service)
## fill.brush_shape = PlacementEnums.ObjectTool.RECTANGLE_FILL
## fill.start_cell = press_cell
## fill.end_cell = release_cell
## var result := fill.commit(fill.cells())
## print("placed %d/%d" % [result.committed, result.attempted])
## [/codeblock]
class_name ObjectFillSpan3D
extends RefCounted

const MISS := ObjectPlacementService3D.MISS

## Outcome of one [method commit].
class Result extends RefCounted:
	## Mounts the commit tried to place.
	var attempted: int = 0
	## Pieces actually placed.
	var committed: int = 0
	## The last report the commit produced, or null when nothing was tried.
	var last_report: PlacementReport
	## The last successful report, or null when nothing placed.
	var last_success: PlacementReport
	## The first issue of each failed mount, in commit order.
	var blocked: Array[String] = []

## The EDGE mounts a fill places: one cell and edge per piece, in order.
class EdgeMounts extends RefCounted:
	var cells: Array[Vector3i] = []
	var edges: Array[Vector3i] = []

	func add(p_cell: Vector3i, p_edge: Vector3i) -> void:
		cells.append(p_cell)
		edges.append(p_edge)

var service: ObjectPlacementService3D
## The [enum PlacementEnums.ObjectTool] the session brush holds.
var brush_shape: int = PlacementEnums.ObjectTool.LINE
## Grid cell the drag started on (its Y is the fill level).
var start_cell: Vector3i = Vector3i.ZERO
## Grid cell under the cursor now.
var end_cell: Vector3i = Vector3i.ZERO
## EDGE entries: anchor cell of the pressed mount; [constant MISS] means
## [member start_cell].
var anchor_cell: Vector3i = MISS
## EDGE entries: edge of the pressed mount. A pressed edge keeps its rotation
## along the whole run; [constant Vector3i.ZERO] derives facings from the drag.
var start_edge: Vector3i = Vector3i.ZERO
## Largest span a gesture may cover; a larger drag yields no cells at all so
## preview and commit never disagree. 0 means no limit.
var max_cells: int = 0
## Optional [code]func(cell: Vector3i) -> Vector3i[/code]: the edge nearest the
## cursor, for EDGE spans with no drag direction. Defaults to +Z.
var cursor_edge: Callable
## Optional [code]func(cell: Vector3i) -> Array[Vector3i][/code]: the
## [code][anchor_cell, edge][/code] mount under the cursor, for a one-cell EDGE
## span with no pressed edge. Defaults to [code][cell, cursor edge][/code].
var cursor_mount: Callable
## True when the last [method cells] call went over [member max_cells].
var budget_exceeded: bool = false


func _init(p_service: ObjectPlacementService3D = null) -> void:
	service = p_service


## True when the active entry mounts on grid edges (walls, fences).
func is_edge_fill() -> bool:
	var entry := _entry()
	return entry != null and entry.snap_profile_3d != null \
		and entry.snap_profile_3d.snap_mode == PlacementSnapProfile3D.SnapMode.EDGE


## Span geometry for this fill. EDGE entries that did not opt into the brush
## shape (single-tool walls in any brush, SINGLE drags of multi-tool entries)
## span a LINE: the wall tool draws lines, never the sticky session shape.
## Entries that opted into the shape keep it (fence LINE/RECT).
func span_shape() -> int:
	if not is_edge_fill():
		return brush_shape
	if brush_shape == PlacementEnums.ObjectTool.SINGLE:
		return PlacementEnums.ObjectTool.LINE
	var entry := _entry()
	if entry == null or not entry.resolve_object_tools().has(brush_shape):
		return PlacementEnums.ObjectTool.LINE
	return brush_shape


## Span cells on the fill level, as (x, z) pairs. EDGE LINE drags snap to
## one axis (the pressed wall's own axis for pieces wider than a cell) and
## shift onto the pressed mount's anchor. Empty when the span exceeds
## [member max_cells] ([member budget_exceeded] is then true).
func cells() -> Array[Vector2i]:
	var shape := span_shape()
	var from := Vector2i(start_cell.x, start_cell.z)
	var to := Vector2i(end_cell.x, end_cell.z)
	if is_edge_fill() and shape == PlacementEnums.ObjectTool.LINE:
		var delta := to - from
		var entry := _entry()
		var span_axis := Vector2i.ZERO
		if entry != null and entry.footprint_3d.x > 1:
			span_axis = Vector2i(0, 1) if start_edge.x != 0 else Vector2i(1, 0)
		if span_axis == Vector2i.ZERO:
			span_axis = Vector2i(1, 0) if absi(delta.x) >= absi(delta.y) else Vector2i(0, 1)
		var distance := absi(delta.x) if span_axis.x != 0 else absi(delta.y)
		var direction := signi(delta.x) if span_axis.x != 0 else signi(delta.y)
		to = from + span_axis * direction * distance
	var limit := max_cells + 1 if max_cells > 0 else BrushShapeGenerator.MAX_BRUSH_CELLS
	var span := BrushShapeGenerator.generate(shape, from, to, null, 0, Rect2i(), -1, limit)
	budget_exceeded = max_cells > 0 and span.size() > max_cells
	if budget_exceeded:
		span.clear()
		return span
	var anchor := anchor_cell if anchor_cell != MISS else start_cell
	var offset := Vector2i(anchor.x - from.x, anchor.z - start_cell.z)
	for i: int in range(span.size()):
		span[i] += offset
	return span


## [param p_cells] lifted onto the fill level.
func cells_3d(p_cells: Array[Vector2i]) -> Array[Vector3i]:
	var lifted: Array[Vector3i] = []
	for c: Vector2i in p_cells:
		lifted.append(Vector3i(c.x, start_cell.y, c.y))
	return lifted


## Per-anchor verdict for a CELL fill, in commit order: [code]{cell: bool}[/code].
## [method commit] places the span cell by cell, so a multi-cell piece (a
## 2x2 box) blocks the anchors after it that its footprint covers. Each
## anchor is judged the way the commit will judge it: the service's own
## validation plus overlap with the footprints accepted before it.
func cell_verdicts(p_cells: Array[Vector3i]) -> Dictionary[Vector3i, bool]:
	var entry := _entry()
	if entry == null:
		return {}
	var results: Array[PlacementValidation3D.Result] = []
	for cell: Vector3i in p_cells:
		results.append(service.validate_cell_result(cell, entry))
	return cell_verdicts_from(p_cells, results)


## [method cell_verdicts] over evidence the caller already resolved with
## [method ObjectPlacementService3D.resolve_cell_span], so a drag frame that
## ghosts and indicates the same span validates each candidate once instead of
## once per consumer. [param p_validations] is parallel to [param p_cells].
func cell_verdicts_from(
	p_cells: Array[Vector3i],
	p_validations: Array[PlacementValidation3D.Result],
) -> Dictionary[Vector3i, bool]:
	var verdicts: Dictionary[Vector3i, bool] = {}
	var entry := _entry()
	if entry == null:
		return verdicts
	var claimed := {}
	var yaw := service.get_preview_yaw_steps()
	# Non-occupying overlays (floors, roofs) never claim their columns, so
	# the commit lets them overlap; only column occupants block each other.
	var profile := entry.snap_profile_3d
	var occupies := profile == null or profile.occupy_columns
	for i: int in range(p_cells.size()):
		var cell := p_cells[i]
		var footprint := ObjectPlacementGeometry3D.footprint_cells(cell, entry, yaw)
		var valid := i < p_validations.size() and p_validations[i].issues.is_empty()
		if valid and occupies:
			for covered: Vector3i in footprint:
				if claimed.has(covered):
					valid = false
					break
		if valid and occupies:
			for covered: Vector3i in footprint:
				claimed[covered] = true
		verdicts[cell] = valid
	return verdicts


## The EDGE mounts an EDGE fill over [param p_cells] places. A one-cell
## span is the plain click: the pressed mount, or the cursor's. Longer spans
## take one mount per authored span width, so a 2 m wall across four cells
## places two pieces. A longer span ATTEMPTS every mount it covers, so one
## that stands on an occupied edge is refused by the service and named once in
## the gesture's summary, with the service's own reason. A plain click still
## reports its occupied edge.
func edge_mounts(p_cells: Array[Vector2i]) -> EdgeMounts:
	var mounts := EdgeMounts.new()
	if p_cells.size() == 1:
		var solo_cell := anchor_cell if anchor_cell != MISS else start_cell
		var solo_edge := start_edge
		if solo_edge == Vector3i.ZERO:
			var solo := _cursor_mount_for(Vector3i(p_cells[0].x, start_cell.y, p_cells[0].y))
			solo_cell = solo[0]
			solo_edge = solo[1]
		mounts.add(solo_cell, solo_edge)
		return mounts
	var facings := _edge_facings(p_cells)
	var stride := 1
	var entry := _entry()
	if entry != null and not facings.is_empty():
		stride = maxi(1, entry.footprint_3d.x)
	for index: int in range(0, p_cells.size(), stride):
		var cell := Vector3i(p_cells[index].x, start_cell.y, p_cells[index].y)
		mounts.add(cell, facings[index])
	return mounts


## Tints the service's EDGE span ghosts for [param p_cells].
func preview_edges(p_cells: Array[Vector2i]) -> void:
	var mounts := edge_mounts(p_cells)
	service._update_preview_edge_span(mounts.cells, mounts.edges)


## Ghosts one object per candidate cell for a CELL fill over [param p_cells]
## (from [method cells]), tinted from [method cell_verdicts]. The EDGE
## counterpart is [method preview_edges]; without this the CELL span showed
## only the single cursor ghost while the release stamped the whole run.
##
## Returns the ordered verdicts it applied, so a caller indicating the same
## span reads one judgement instead of re-deriving it. [param p_validations]
## carries evidence already resolved by
## [method ObjectPlacementService3D.resolve_cell_span], parallel to the
## lifted cells; omitted, the span is validated here.
func preview_cells(
	p_cells: Array[Vector2i],
	p_validations: Array[PlacementValidation3D.Result] = [],
) -> Array[bool]:
	var lifted := cells_3d(p_cells)
	if lifted.is_empty():
		service.clear_preview()
		return []
	if p_validations.is_empty():
		p_validations = service.resolve_cell_span(lifted)
	var verdicts := cell_verdicts_from(lifted, p_validations)
	var ordered: Array[bool] = []
	for cell: Vector3i in lifted:
		ordered.append(bool(verdicts.get(cell, false)))
	return service.update_preview_cell_span(lifted, ordered, p_validations)


## Places the fill over [param p_cells] (from [method cells]) through the
## service, in order, and reports what happened.
func commit(p_cells: Array[Vector2i]) -> Result:
	var result := Result.new()
	if p_cells.is_empty():
		return result
	if is_edge_fill():
		var mounts := edge_mounts(p_cells)
		for index: int in range(mounts.cells.size()):
			_record(result, service.try_place_report_edge(mounts.cells[index], mounts.edges[index]))
		return result
	for cell: Vector3i in cells_3d(p_cells):
		_record(result, service.try_place_report(cell))
	return result


func _record(p_result: Result, p_report: PlacementReport) -> void:
	p_result.attempted += 1
	p_result.last_report = p_report
	if p_report.is_successful() and p_report.placed != null:
		p_result.committed += 1
		p_result.last_success = p_report
		return
	var issues := p_report.get_issues()
	if not issues.is_empty():
		p_result.blocked.append(issues[0])


## Mount edge per span cell, matching the commit facing exactly so the
## tinted ghost and the committed panels agree. A pressed edge mounts the
## whole run with the aimed rotation. OUTLINE always faces the rect center
## (closed inner pen). Without a pressed edge, LINE chains each cell toward
## the next and FILL uses the drag's dominant axis; degenerate spans fall
## back to the cursor-nearest edge.
func _edge_facings(p_cells: Array[Vector2i]) -> Array[Vector3i]:
	var facings: Array[Vector3i] = []
	var shape := span_shape()
	var from := Vector2i(start_cell.x, start_cell.z)
	var to := Vector2i(end_cell.x, end_cell.z)
	if shape == PlacementEnums.ObjectTool.RECTANGLE_OUTLINE:
		var center := Vector2(from + to) * 0.5
		for c: Vector2i in p_cells:
			var toward := center - Vector2(c)
			var facing := Vector3i.ZERO
			if toward.length_squared() >= 0.001:
				facing = _axis_facing(toward)
			facings.append(facing if facing != Vector3i.ZERO else _cursor_edge_for(c))
		return facings
	if start_edge != Vector3i.ZERO:
		for _c: Vector2i in p_cells:
			facings.append(start_edge)
		return facings
	if shape == PlacementEnums.ObjectTool.RECTANGLE_FILL:
		var uniform := _axis_facing(Vector2(to - from))
		for c: Vector2i in p_cells:
			facings.append(uniform if uniform != Vector3i.ZERO else _cursor_edge_for(c))
		return facings
	for i: int in range(p_cells.size()):
		var step := Vector2i.ZERO
		if i + 1 < p_cells.size():
			step = p_cells[i + 1] - p_cells[i]
		elif i > 0:
			step = p_cells[i] - p_cells[i - 1]
		var facing := _axis_facing(Vector2(step))
		facings.append(facing if facing != Vector3i.ZERO else _cursor_edge_for(p_cells[i]))
	return facings


## Dominant-axis edge facing along [param p_delta] (ties prefer X; the 2D Y
## axis is 3D Z); [constant Vector3i.ZERO] for a zero delta.
static func _axis_facing(p_delta: Vector2) -> Vector3i:
	if p_delta == Vector2.ZERO:
		return Vector3i.ZERO
	if absf(p_delta.x) >= absf(p_delta.y):
		return Vector3i(1 if p_delta.x > 0.0 else -1, 0, 0)
	return Vector3i(0, 0, 1 if p_delta.y > 0.0 else -1)


func _cursor_edge_for(p_cell: Vector2i) -> Vector3i:
	var cell := Vector3i(p_cell.x, start_cell.y, p_cell.y)
	return cursor_edge.call(cell) if cursor_edge.is_valid() else Vector3i(0, 0, 1)


func _cursor_mount_for(p_cell: Vector3i) -> Array[Vector3i]:
	if cursor_mount.is_valid():
		return cursor_mount.call(p_cell)
	var edge := cursor_edge.call(p_cell) if cursor_edge.is_valid() else Vector3i(0, 0, 1)
	return [p_cell, edge]


func _entry() -> ScenePlacementEntry:
	return service.get_active_entry() if service != null else null
