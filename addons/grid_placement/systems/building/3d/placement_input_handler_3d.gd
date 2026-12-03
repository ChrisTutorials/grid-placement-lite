## Resolves where a 3D EDGE or TOP piece mounts under the cursor: sticky
## wall-line picking with a tremor band, explicit face slots, room-aware
## re-hosting, same-type run continuation, and replacement of the piece
## already on the aimed slot.
##
## The handler keeps only pick state (the held wall line and the held TOP
## socket). Input events, the rotate keys, the camera ray, the ghost and
## the commit stay with the caller: the caller sets [member wall_axis_lock]
## from its rotate keys and passes the cursor's surface-plane point as the
## fallback when the positioner's physics pick does not belong to the cell.
##
## Usage:
##   var handler := PlacementInputHandler3D.new()
##   handler.configure(grid_map, object_service, positioner)
##   var mount := handler.resolve_edge_mount(cell, plane_hit)  # [cell, edge]
class_name PlacementInputHandler3D
extends RefCounted

## Wall axes: X runs east/west edges, Z runs north/south edges.
const AXIS_X := 0
const AXIS_Z := 1
## No axis latch: the cursor picks the nearest edge freely.
const NO_AXIS := -1
## Edge used when the cursor gives no usable point (no camera, level ray).
const DEFAULT_EDGE := Vector3i(0, 0, 1)

## Axis the rotate keys latched, or [constant NO_AXIS].
var wall_axis_lock: int = NO_AXIS

var _grid: GridMap
var _service: ObjectPlacementService3D
var _positioner: GridPositioner3D

## (_sticky_cell, _sticky_edge) is the wall line the facing hysteresis holds.
var _sticky_cell: Vector3i = GridPositioner3D.MISS
var _sticky_edge: Vector3i = Vector3i.ZERO
## (_sticky_top_cell, _sticky_top_edge) is the held TOP socket. A ZERO edge
## is a held ridge, not "no pick"; MISS on the cell means "seed freely".
var _sticky_top_cell: Vector3i = GridPositioner3D.MISS
var _sticky_top_edge: Vector3i = Vector3i.ZERO


## Binds the grid, the service whose occupancy the picks read, and the
## positioner whose physics pick hit is preferred over the plane point.
func configure(
	p_grid: GridMap,
	p_service: ObjectPlacementService3D,
	p_positioner: GridPositioner3D = null,
) -> void:
	_grid = p_grid
	_service = p_service
	_positioner = p_positioner


## Drops every held pick, so the next one seeds freely from the cursor.
func reset() -> void:
	reset_wall()
	_sticky_top_cell = GridPositioner3D.MISS
	_sticky_top_edge = Vector3i.ZERO


## Drops the held wall line.
func reset_wall() -> void:
	_sticky_cell = GridPositioner3D.MISS
	_sticky_edge = Vector3i.ZERO


## The held wall edge, or ZERO when none is held.
func get_held_edge() -> Vector3i:
	return _sticky_edge


## The cell of the held wall line, or [constant GridPositioner3D.MISS].
func get_held_cell() -> Vector3i:
	return _sticky_cell


## Holds (cell, edge) as the wall line, as a committed pick would.
func hold_wall(p_cell: Vector3i, p_edge: Vector3i) -> void:
	_sticky_cell = p_cell
	_sticky_edge = p_edge


## Axis of a cardinal edge/facing: X (east/west) or Z (north/south).
## Non-cardinal input (e.g. ZERO) reads as Z, matching nearest_edge's
## north-biased default.
static func axis_of_edge(p_edge: Vector3i) -> int:
	return AXIS_X if p_edge.x != 0 else AXIS_Z


## Column adjacency for the facing gate: picks hold while the cursor stays
## within the 3x3 around the last pick (Y ignored — terrain height must not
## re-face walls); farther jumps reseed freely from the cursor.
static func cells_near(p_a: Vector3i, p_b: Vector3i) -> bool:
	return absi(p_a.x - p_b.x) <= 1 and absi(p_a.z - p_b.z) <= 1


## The positioner's winning pick hit when it belongs to [param p_cell]:
## null when the positioner is unwired, on a miss, when the hit belongs to
## another cell, or when the collider is not placement-relevant (rock,
## dressing, player) — callers fall back to their surface-plane point.
func shared_hit_for(p_cell: Vector3i) -> GridPositioner3D.PickHit:
	if _positioner == null:
		return null
	var live: GridPositioner3D.PickHit = _positioner.get_last_pick_hit()
	if not live.has_hit or live.cell != p_cell:
		return null
	var col: Object = live.collider
	if col != null and not _positioner.is_placement_relevant_collider(col):
		return null
	return live


## Room-aware edge mount for single placement, as [cell, edge]. A face hit
## names its slot outright; otherwise the sticky cursor pick is re-hosted
## interior-side and resolved onto the piece already on that slot. The
## mount cell can be the neighbor across the line (same physical wall).
## [param p_plane_hit] is the cursor's surface-plane point, used when the
## positioner's hit does not belong to the cell ([constant Vector3.INF]
## when the ray is degenerate).
func resolve_edge_mount(p_cell: Vector3i, p_plane_hit: Vector3 = Vector3.INF) -> Array[Vector3i]:
	if p_cell == ObjectPlacementService3D.MISS:
		return [p_cell, DEFAULT_EDGE]
	# A face hit bypasses sticky/run/room (all no-ops or wrong-side flips
	# for an explicitly aimed face); validity still belongs to the service
	# (occupied slots ghost red on the aimed face).
	var live := shared_hit_for(p_cell)
	if live != null:
		var faced := face_mount_for_hit(p_cell, live.position, live.normal)
		if faced[0] != GridPositioner3D.MISS:
			hold_wall(faced[0], faced[1])
			return occupant_mount_for(faced)
	return occupant_mount_for(room_mount_for(p_cell, edge_under_cursor(p_cell, p_plane_hit)))


## Nearest edge of [param p_cell] to the cursor: the positioner's hit when
## it belongs to this cell, else [param p_plane_hit], else
## [constant DEFAULT_EDGE].
func edge_under_cursor(p_cell: Vector3i, p_plane_hit: Vector3 = Vector3.INF) -> Vector3i:
	var live := shared_hit_for(p_cell)
	if live != null:
		return edge_pick_for_hit(p_cell, live.position, live.normal)
	if p_plane_hit == Vector3.INF:
		return DEFAULT_EDGE
	return edge_pick_for_hit(p_cell, p_plane_hit)


## Facing core shared by hover, click, and drag-fallback paths, driven by an
## explicit surface hit so tests sweep synthetic cursors through the full
## sticky evolution. Fresh contexts (no wall line yet, or the cursor jumped
## beyond the neighboring 3x3) seed freely from the cursor; near the held
## edge the side holds with a stick-margin band around the pick cell's
## center, so tremor never strobes the ghost while a decisive move to the
## far half re-lines it. Cell crossings along a run keep facing; the axis
## latch owns the axis. Run alignment then keeps facing with adjacent pieces.
func edge_pick_for_hit(p_cell: Vector3i, p_hit: Vector3, p_normal: Vector3 = Vector3.ZERO) -> Vector3i:
	var edge: Vector3i
	if _has_held_wall() and cells_near(_sticky_cell, p_cell):
		var want_axis := wall_axis_lock if wall_axis_lock >= 0 else axis_of_edge(_sticky_edge)
		if axis_of_edge(_sticky_edge) != want_axis:
			# Fresh toggle onto a new axis (or first latch): no wall line on
			# this axis yet — seed the side from the cursor half.
			edge = axis_side_edge(p_cell, p_hit, want_axis)
		else:
			edge = hysteresis_side(p_cell, _sticky_edge, p_hit)
	else:
		reset_wall()
		if wall_axis_lock < 0:
			edge = ObjectPlacementGeometry3D.nearest_edge_for_hit(_grid, p_cell, p_hit, p_normal)
		else:
			edge = axis_side_edge(p_cell, p_hit, wall_axis_lock)
	var profile := _active_profile()
	if profile != null:
		edge = _service.snap_edge_to_run(p_cell, edge, profile.family)
	hold_wall(p_cell, edge)
	return edge


## Held-side hysteresis for the automatic inside/outside pick: the mount is
## always one of the pick cell's two edges on the held axis, and the cell
## center plane is the decision boundary between them. The held edge wins
## unless the cursor is past the center toward the far edge by more than
## the stick margin. Grid-local and pure given the grid, edge, and hit.
func hysteresis_side(p_pick_cell: Vector3i, p_held_edge: Vector3i, p_hit: Vector3) -> Vector3i:
	var axis := axis_of_edge(p_held_edge)
	var center_local: Vector3 = _grid.map_to_local(Vector3i(p_pick_cell.x, 0, p_pick_cell.z))
	var hit_local: Vector3 = _grid.to_local(p_hit)
	var outward: float = float(p_held_edge.x + p_held_edge.z)
	var center: float = center_local.x if axis == AXIS_X else center_local.z
	var cursor: float = hit_local.x if axis == AXIS_X else hit_local.z
	if (cursor - center) * outward < -stick_margin():
		return Vector3i(-p_held_edge.x, 0, -p_held_edge.z)
	return p_held_edge


## The tremor band half-width in grid units:
## [constant ObjectPlacementGeometry3D.EDGE_STICK_FRACTION] of the smaller
## horizontal cell size.
func stick_margin() -> float:
	return ObjectPlacementGeometry3D.EDGE_STICK_FRACTION * minf(_grid.cell_size.x, _grid.cell_size.z)


## Cursor-half side pick constrained to [param p_axis]: which of the axis's
## two parallel edges the cursor favors. Grid-local algebra, so the pick
## stays stable under rotated providers.
func axis_side_edge(p_cell: Vector3i, p_hit: Vector3, p_axis: int) -> Vector3i:
	var center_local: Vector3 = _grid.map_to_local(Vector3i(p_cell.x, 0, p_cell.z))
	var hit_local: Vector3 = _grid.to_local(p_hit)
	var along: float = hit_local.x - center_local.x \
		if p_axis == AXIS_X else hit_local.z - center_local.z
	if p_axis == AXIS_X:
		return Vector3i(1, 0, 0) if along >= 0.0 else Vector3i(-1, 0, 0)
	return Vector3i(0, 0, 1) if along >= 0.0 else Vector3i(0, 0, -1)


## Slot mount for a lateral face hit, as [cell, face]: the grid line nearest
## the hit along the face axis, hosted so edge == face (an OUTWARD ghost
## dresses toward the aim). [MISS, ZERO] for up/zero normals, degenerate
## grids, no active entry, and faces off the latched axis.
func face_mount_for_hit(p_cell: Vector3i, p_hit: Vector3, p_normal: Vector3) -> Array[Vector3i]:
	var none: Array[Vector3i] = [GridPositioner3D.MISS, Vector3i.ZERO]
	if _service == null or _grid == null or _service.get_active_entry() == null:
		return none
	var face: Vector3i = ObjectPlacementGeometry3D.lateral_face_for_hit(_grid, p_normal)
	if face == Vector3i.ZERO:
		return none
	if wall_axis_lock >= 0 and axis_of_edge(face) != wall_axis_lock:
		return none
	var axis := 0 if face.x != 0 else 2
	var local: Vector3 = _grid.to_local(p_hit)
	var size: float = _grid.cell_size[axis]
	if size <= 0.00001:
		return none
	# Nearest line along the face axis; exact ties break toward the aimer so
	# the ghost stays on the visible side.
	var f: float = local[axis] / size
	var line: int = int(floor(f + 0.5)) if face[axis] > 0 else int(ceil(f - 0.5))
	var side_cell: Vector3i = _grid.local_to_map(local)
	side_cell[axis] = line - 1 if face[axis] > 0 else line
	# Keep the pick cell's level: tall panels report hits a story above
	# their mount, and the ghost seats on the aimed level.
	side_cell.y = p_cell.y
	return [side_cell, face]


## Room-aware mount resolution, as [cell, edge]: when the picked wall line
## borders exactly one floored column, the mount hosts on the floored
## (interior) side with the dressed face outward. Partition lines, open
## ground, non-cardinal edges and same-type run continuations keep the
## cursor pick. Edge keys are canonical across the line, so re-hosting
## targets the same slot.
func room_mount_for(p_cell: Vector3i, p_edge: Vector3i) -> Array[Vector3i]:
	if p_edge.y != 0 or absi(p_edge.x) + absi(p_edge.z) != 1:
		return [p_cell, p_edge]
	var across := p_cell + p_edge
	var here_floored := is_interior_column(p_cell)
	if here_floored == is_interior_column(across):
		return [p_cell, p_edge]
	# Run continuation outranks floor-side re-hosting: a same-type wall on
	# the axis keeps the cursor mount even when it is invalid.
	if continues_same_type_run(p_cell, p_edge) or here_floored:
		return [p_cell, p_edge]
	return [across, Vector3i(-p_edge.x, 0, -p_edge.z)]


## True when (cell, edge) continues an already-placed same-family wall run
## along its axis. No validity check by design.
func continues_same_type_run(p_cell: Vector3i, p_edge: Vector3i) -> bool:
	var family := _active_family()
	if family == &"":
		return false
	var run_axis := Vector3i(0, 0, 1) if p_edge.x != 0 else Vector3i(1, 0, 0)
	for sign: int in [1, -1]:
		var neighbor := Vector3i(p_cell.x + run_axis.x * sign, p_cell.y, p_cell.z + run_axis.z * sign)
		if _service.is_edge_occupied(neighbor, p_edge) \
			and _service.get_edge_family(neighbor, p_edge) == family:
			return true
	return false


## A column floored on either channel (occupant or overlay family "floor")
## reads as room interior.
func is_interior_column(p_cell: Vector3i) -> bool:
	if _service == null:
		return false
	return _service.get_family_at(p_cell) == &"floor" \
		or _service.get_overlay_families(p_cell).has(&"floor")


## A slot a placed piece already covers resolves to that piece's own mount,
## so a replacement previews and commits exactly where the piece stands.
## The aimed anchor of a piece that cannot be replaced keeps the aimed pick
## (it ghosts red facing the aimer).
func occupant_mount_for(p_mount: Array[Vector3i]) -> Array[Vector3i]:
	if _service == null or p_mount[0] == GridPositioner3D.MISS:
		return p_mount
	var occupant: Array[Vector3i] = _service.get_edge_occupant_mount(p_mount[0], p_mount[1])
	if occupant[0] == ObjectPlacementService3D.MISS:
		return p_mount
	var aimed_anchor := ObjectPlacementGeometry3D.edge_key(p_mount[0], p_mount[1]) \
		== ObjectPlacementGeometry3D.edge_key(occupant[0], occupant[1])
	if aimed_anchor and not _service.can_replace_edge(occupant[0], occupant[1], _service.get_active_entry()):
		return p_mount
	return occupant


## TOP socket under the cursor, with roof-slope hysteresis (see
## [method top_pick_for_hit]).
func top_under_cursor(p_cell: Vector3i, p_plane_hit: Vector3 = Vector3.INF) -> Vector3i:
	var live := shared_hit_for(p_cell)
	if live != null:
		return top_pick_for_hit(p_cell, live.position)
	if p_plane_hit == Vector3.INF:
		return DEFAULT_EDGE
	return top_pick_for_hit(p_cell, p_plane_hit)


## TOP socket pick with roof-slope hysteresis: the held socket (slope or
## ridge) survives cursor tremor while the cursor stays near the latch
## cell; farther jumps reseed freely from the cursor.
func top_pick_for_hit(p_cell: Vector3i, p_hit: Vector3) -> Vector3i:
	var edge: Vector3i
	if _sticky_top_cell != GridPositioner3D.MISS and cells_near(_sticky_top_cell, p_cell):
		edge = ObjectPlacementGeometry3D.nearest_top_socket_sticky(_grid, p_cell, p_hit, _sticky_top_edge)
	else:
		edge = ObjectPlacementGeometry3D.nearest_top_socket(_grid, p_cell, p_hit)
	_sticky_top_cell = p_cell
	_sticky_top_edge = edge
	return edge


## Latch-axis projection for FACE picks: the ray face wins when it is already
## on the axis; an off-axis ray holds the last in-axis facing, falling back
## to the cursor half of [param p_cursor_point]. Read-only on the held line.
func constrain_face_to_axis(p_cell: Vector3i, p_ray_face: Vector3i, p_cursor_point: Vector3) -> Vector3i:
	if wall_axis_lock < 0:
		return p_ray_face
	if p_ray_face.y == 0 and absi(p_ray_face.x) + absi(p_ray_face.z) == 1 \
		and axis_of_edge(p_ray_face) == wall_axis_lock:
		return p_ray_face
	if _is_cardinal(_sticky_edge) and axis_of_edge(_sticky_edge) == wall_axis_lock:
		return _sticky_edge
	return axis_side_edge(p_cell, p_cursor_point, wall_axis_lock)


## Toggles the wall axis latch: the first press latches the axis across
## [param p_seed_edge]; later presses flip it.
func toggle_wall_axis(p_seed_edge: Vector3i) -> void:
	if wall_axis_lock < 0:
		wall_axis_lock = 1 - axis_of_edge(p_seed_edge)
	else:
		wall_axis_lock = 1 - wall_axis_lock


func _has_held_wall() -> bool:
	return _sticky_cell != GridPositioner3D.MISS and _is_cardinal(_sticky_edge)


static func _is_cardinal(p_edge: Vector3i) -> bool:
	return p_edge.y == 0 and absi(p_edge.x) + absi(p_edge.z) == 1


func _active_profile() -> PlacementSnapProfile3D:
	if _service == null:
		return null
	var entry: ScenePlacementEntry = _service.get_active_entry()
	return entry.snap_profile_3d if entry != null else null


func _active_family() -> StringName:
	var profile := _active_profile()
	return profile.family if profile != null else &""
