## Stateless 3D placement geometry and registry-key helpers for
## [ObjectPlacementService3D]. Every method is static; callers pass the GridMap,
## a pre-resolved surface height, and cell size, so no placement state is held.
@tool
class_name ObjectPlacementGeometry3D
extends RefCounted


## A transform some lookup found. Lookups return null instead on a miss, so an
## identity transform never doubles as "not found".
class FoundTransform:
	extends RefCounted
	var transform: Transform3D

	func _init(p_transform: Transform3D) -> void:
		transform = p_transform

## Sentinel for a column with no ground item.
const NO_GROUND: float = -INF

## Default edge-stick margin for [method nearest_edge_sticky], as a fraction
## of the smaller horizontal cell extent. A rival edge must beat the current
## one by this distance before the ghost switches, so cursor tremor near a
## diagonal or the cell center cannot strobe the wall preview.
const EDGE_STICK_FRACTION: float = 0.15

## TOP ridge capture radius for [method nearest_top_socket], as a fraction of
## the cell X extent. A cursor pick inside this ring reads the cell-centered
## ridge socket ([constant Vector3i.ZERO]); outside it reads the nearest
## slope edge. The sticky variant holds each socket past this ring by the
## stick margin, so roof ghosts commit to a socket instead of strobing.
const TOP_RIDGE_FRACTION: float = 0.2

## Seam-closure shift for GRID CELL placement. For each cardinal partner
## direction (first per grid axis wins), the authored bounds are rotated by the
## placement yaw and the origin moves along the partner until the facing mesh
## face lands on the shared grid line: shift = half_footprint - face_dist,
## clamped at zero. Symmetric meshes centered on origin shift by zero.
##
## The yaw basis matches [method ObjectPlacementService3D._resolved_cell_transform]
## (Y by -90 degrees per step), so faces map to the rendered orientation.
static func seam_shift_3d(
	p_partner_dirs: Array,
	p_bounds: AABB,
	p_yaw_steps: int,
	p_cell_size: Vector3,
	p_footprint: Vector2i,
) -> Vector3:
	var shift := Vector3.ZERO
	if p_bounds.size.length_squared() <= 0.0:
		return shift
	var yaw := posmod(p_yaw_steps, 4)
	var basis := Basis(Vector3.UP, deg_to_rad(-90.0 * float(yaw)))
	var size := Vector2i(maxi(p_footprint.x, 1), maxi(p_footprint.y, 1))
	if yaw % 2 == 1:
		size = Vector2i(size.y, size.x)
	var used_axes := {}
	for dir_var: Variant in p_partner_dirs:
		if not (dir_var is Vector3i):
			continue
		var dir: Vector3i = dir_var
		if dir.y != 0:
			continue
		var grid_axis := 0 if dir.x != 0 else 2
		if used_axes.has(grid_axis):
			continue
		used_axes[grid_axis] = true
		var mesh_dir: Vector3 = basis.inverse() * Vector3(dir)
		var face_dist: float
		if absf(mesh_dir.x) >= absf(mesh_dir.z):
			face_dist = p_bounds.end.x if mesh_dir.x > 0.0 else -p_bounds.position.x
		else:
			face_dist = p_bounds.end.z if mesh_dir.z > 0.0 else -p_bounds.position.z
		var cells_along: int = size.x if grid_axis == 0 else size.y
		var cell_len: float = p_cell_size.x if grid_axis == 0 else p_cell_size.z
		var step: float = float(cells_along) * cell_len * 0.5 - face_dist
		if step <= 0.0:
			continue
		shift += Vector3(dir) * step
	return shift

## Column key (y zeroed) so elevated clicks share the ground cell's registry slot.
static func column_key(p_cell: Vector3i) -> Vector3i:
	return Vector3i(p_cell.x, 0, p_cell.z)

## Row a CELL piece books its footprint on.
##
## Only a piece that books its own storey reserves one row: that is the entry
## asking to stand on the piece below it, or a wall slot the level's wall holds
## (#1832, wall slots). Every other piece reserves the whole column, exactly as
## it always did, so 2.5D pads and their neighbours keep blocking each other.
static func occupancy_storey(p_cell: Vector3i, p_entry: ScenePlacementEntry) -> int:
	return p_cell.y if books_own_storey(p_entry) else 0


## True when [param p_entry] asks to stand on the piece in the column below.
static func stacks_on_column_support(p_entry: ScenePlacementEntry) -> bool:
	return p_entry != null and p_entry.snap_profile_3d != null \
		and p_entry.snap_profile_3d.require_column_support


## True when [param p_entry] books its own storey rather than the whole column.
## Column support is one reason (it stands on the piece below); a wall slot is
## the other (the level's wall holds it, so nothing below is required).
static func books_own_storey(p_entry: ScenePlacementEntry) -> bool:
	if p_entry == null or p_entry.snap_profile_3d == null:
		return false
	return p_entry.snap_profile_3d.require_column_support or p_entry.snap_profile_3d.wall_slot


## World-Y a piece on [param p_cell] sits above [param p_top_row]:
## one storey per row above the column's surface, for an entry that books its
## own storey. Zero for anything else, so a piece that does not book a storey
## keeps its surface seat.
##
## The seat rule lives here because the ghost and its footprint quads must
## agree: a quad that keeps the raw cell floor draws half a storey inside the
## room underneath whenever the preview climbs a storey.
static func storey_offset_y(p_cell: Vector3i, p_top_row: int, p_grid: GridMap,
		p_entry: ScenePlacementEntry) -> float:
	if p_grid == null or p_top_row == GridMap.INVALID_CELL_ITEM \
			or p_cell.y <= p_top_row or not books_own_storey(p_entry):
		return 0.0
	return float(p_cell.y - p_top_row) * p_grid.cell_size.y * _world_vertical_scale(p_grid)

## Global-Y ground plane of an EMPTY column: the cell's floor, half a cell below
## its centre. Indicators and every surface-less placement rest here, so a piece
## with no surface sits on the quad that marks its cell.
static func empty_column_floor_y(p_cell: Vector3i, p_grid: GridMap) -> float:
	return p_grid.to_global(
		p_grid.map_to_local(p_cell) - Vector3(0.0, p_grid.cell_size.y * 0.5, 0.0)).y

## Walkable surface height (global y): mesh AABB top of the highest occupied
## cell in the scan range plus [member ObjectPlacementSettings3D.surface_offset].
## Returns [constant NO_GROUND] when the column has no ground item.
static func resolve_surface_height(p_cell: Vector3i, p_grid: GridMap, p_settings: ObjectPlacementSettings3D) -> float:
	if p_grid == null or p_settings == null:
		return NO_GROUND
	var library: MeshLibrary = p_grid.mesh_library
	if library == null:
		return NO_GROUND
	for y: int in range(p_settings.surface_scan_max_y, p_settings.surface_scan_min_y - 1, -1):
		var probe := Vector3i(p_cell.x, y, p_cell.z)
		var item: int = p_grid.get_cell_item(probe)
		if item == GridMap.INVALID_CELL_ITEM:
			continue
		var mesh: Mesh = library.get_item_mesh(item)
		# The item's own mesh transform is part of the drawn tile: GridMap draws
		# item meshes at the cell center transformed by it, so a tile anchored to
		# rest on the cell floor (a thin ground pad) must report THAT top. Reading
		# the raw mesh AABB reported the untransformed height instead, which seats
		# placements above the tile they stand on whenever an item is offset.
		var item_aabb := AABB()
		if mesh != null:
			item_aabb = library.get_item_mesh_transform(item) * mesh.get_aabb()
		var top_offset: float = item_aabb.end.y
		var center_global: Vector3 = p_grid.to_global(p_grid.map_to_local(probe))

		# Global-Y contract: for the supported providers (translation + Y rotation
		# + uniform scale), local mesh height scales by the world Y basis length
		# before being added to the global center. Pitch/roll are out of contract.

		return center_global.y + top_offset * _world_vertical_scale(p_grid) + p_settings.surface_offset
	return NO_GROUND


## Grid row of the highest terrain item in the column, or INVALID_CELL_ITEM.
## Unlike [method resolve_surface_height] (a world-space height for slope
## math), this answers "which row is the ground" for grounding checks: a
## CELL placement may sit at or below the ground row, never above it
## without a mounting socket.
static func resolve_surface_row(p_cell: Vector3i, p_grid: GridMap, p_settings: ObjectPlacementSettings3D) -> int:
	if p_grid == null or p_settings == null:
		return GridMap.INVALID_CELL_ITEM
	for y: int in range(p_settings.surface_scan_max_y, p_settings.surface_scan_min_y - 1, -1):
		if p_grid.get_cell_item(Vector3i(p_cell.x, y, p_cell.z)) != GridMap.INVALID_CELL_ITEM:
			return y
	return GridMap.INVALID_CELL_ITEM

## Item name of the highest occupied cell in the column, or [code]&""[/code].
## Scans identically to [method resolve_surface_height], so the name matches
## the surface whose height that method reports.
static func resolve_surface_item_name(p_cell: Vector3i, p_grid: GridMap, p_settings: ObjectPlacementSettings3D) -> StringName:
	if p_grid == null or p_settings == null:
		return &""
	var library: MeshLibrary = p_grid.mesh_library
	if library == null:
		return &""
	for y: int in range(p_settings.surface_scan_max_y, p_settings.surface_scan_min_y - 1, -1):
		var probe := Vector3i(p_cell.x, y, p_cell.z)
		var item: int = p_grid.get_cell_item(probe)
		if item == GridMap.INVALID_CELL_ITEM:
			continue
		return library.get_item_name(item)
	return &""

## Placement position: footprint center in XZ, resting on the highest surface
## under the footprint so a step-straddling placement sits on the upper level.
## The yaw must match [method footprint_cells] so preview and commit agree.
static func placement_position(p_cell: Vector3i, p_entry: ScenePlacementEntry, p_grid: GridMap, p_settings: ObjectPlacementSettings3D, p_yaw_steps: int = 0) -> Vector3:
	var cells: Array[Vector3i] = footprint_cells(p_cell, p_entry, p_yaw_steps)
	var sum := Vector3.ZERO
	var max_surface: float = NO_GROUND
	var max_top_row: int = GridMap.INVALID_CELL_ITEM
	for cell: Vector3i in cells:
		sum += p_grid.to_global(p_grid.map_to_local(cell))
		max_surface = maxf(max_surface, resolve_surface_height(cell, p_grid, p_settings))
		var row := resolve_surface_row(cell, p_grid, p_settings)
		if row != GridMap.INVALID_CELL_ITEM:
			max_top_row = row if max_top_row == GridMap.INVALID_CELL_ITEM else maxi(max_top_row, row)
	var center: Vector3 = sum / float(cells.size())
	if max_surface == NO_GROUND:
		max_surface = empty_column_floor_y(cells[0], p_grid)
	else:
		max_surface += storey_offset_y(p_cell, max_top_row, p_grid, p_entry)
	return Vector3(center.x, max_surface, center.z)

## Footprint column keys for [param p_entry] at [param p_cell]: the cell is the
## footprint's minimum (x, z) corner and keys are y-normalized. [param p_yaw_steps]
## rotates in 90-degree increments (clockwise; negative is counter-clockwise),
## and odd totals swap the XZ dimensions.
static func footprint_cells(p_cell: Vector3i, p_entry: ScenePlacementEntry, p_yaw_steps: int = 0) -> Array[Vector3i]:
	var size: Vector2i = p_entry.footprint_3d if p_entry != null else Vector2i.ONE
	if p_yaw_steps % 2 == 1:
		size = Vector2i(size.y, size.x)
	size.x = maxi(size.x, 1)
	size.y = maxi(size.y, 1)
	var cells: Array[Vector3i] = []
	for dx: int in size.x:
		for dz: int in size.y:
			cells.append(Vector3i(p_cell.x + dx, 0, p_cell.z + dz))
	return cells

## World-space AABB of the yaw-rotated footprint; validation uses it for conflicts.
##
## The footprint comes back flattened to `y = 0`, so the piece's own storey is
## stamped back on here: this box is the piece's occupancy evidence, and a room
## on storey 1 must book storey 1, not the ground row (#1832).
static func cell_world_aabb(p_cell: Vector3i, p_entry: ScenePlacementEntry, p_yaw_steps: int, p_grid: GridMap) -> AABB:
	if p_grid == null or not is_instance_valid(p_grid):
		return AABB()
	var cells := footprint_cells(p_cell, p_entry, p_yaw_steps)
	var min_point := Vector3(INF, INF, INF)
	var max_point := Vector3(-INF, -INF, -INF)
	var half := p_grid.cell_size * 0.5
	for cell: Vector3i in cells:
		for x: float in [-half.x, half.x]:
			for y: float in [-half.y, half.y]:
				for z: float in [-half.z, half.z]:
					var corner := p_grid.global_transform * (Vector3(x, y, z)
						+ p_grid.map_to_local(Vector3i(cell.x,
							occupancy_storey(p_cell, p_entry), cell.z)))
					min_point = min_point.min(corner)
					max_point = max_point.max(corner)
	return AABB(min_point, max_point - min_point)

## World-space AABB of one GridMap column, so multi-cell conflicts attribute
## the verdict to actually-overlapping cells. Footprint cells tile the anchor
## AABB axis-aligned, so any record overlapping the union overlaps a cell.
static func single_cell_world_aabb(p_cell: Vector3i, p_grid: GridMap) -> AABB:
	if p_grid == null or not is_instance_valid(p_grid):
		return AABB()
	var half: Vector3 = p_grid.cell_size * 0.5
	var center_local: Vector3 = p_grid.map_to_local(
		Vector3i(p_cell.x, p_cell.y, p_cell.z))
	var min_point: Vector3 = p_grid.global_transform * (center_local - half)
	var max_point: Vector3 = p_grid.global_transform * (center_local + half)
	return AABB(min_point, max_point - min_point)

## Nearest edge of [param p_cell] to [param p_world_point] as a map-local offset
## ((1,0,0), (-1,0,0), (0,0,1), or (0,0,-1)). Local-space algebra keeps
## occupancy keys and neighbors stable under rotated providers.
static func nearest_edge(p_grid: GridMap, p_cell: Vector3i, p_world_point: Vector3) -> Vector3i:
	if p_grid == null or not is_instance_valid(p_grid):
		# Quiet like the other geometry helpers: this runs on the per-frame
		# cursor path where the grid may be transiently unwired, and the
		# dispatch layer already reports missing grids loudly. ZERO is the
		# documented "no pick" sentinel, never a committable edge.
		return Vector3i.ZERO
	var center_local: Vector3 = p_grid.map_to_local(Vector3i(p_cell.x, 0, p_cell.z))
	var point_local: Vector3 = p_grid.to_local(p_world_point)
	var dx: float = point_local.x - center_local.x
	var dz: float = point_local.z - center_local.z
	if absf(dx) > absf(dz):
		return Vector3i(1, 0, 0) if dx >= 0.0 else Vector3i(-1, 0, 0)
	if absf(dx) < absf(dz):
		return Vector3i(0, 0, 1) if dz >= 0.0 else Vector3i(0, 0, -1)
	# abs(dx) == abs(dz): equidistant from two edges (or both zero = center).
	# Prefer the +Z (north) edge: it's the default orientation in the
	# demo's default camera view and avoids always snapping east at center.
	return Vector3i(0, 0, 1)


## Sticky variant of [method nearest_edge]: keeps [param p_current] unless a
## rival edge is closer by more than [param p_margin] (grid-local units).
## A non-cardinal [param p_current] (e.g. [constant Vector3i.ZERO] for "no
## pick yet") falls through to the plain nearest edge, as does a negative
## [param p_margin], which selects the [constant EDGE_STICK_FRACTION]
## default. Callers hold the last previewed edge so wall ghosts survive
## cursor tremor at diagonals, the center, and cell boundaries.
static func nearest_edge_sticky(p_grid: GridMap, p_cell: Vector3i, p_world_point: Vector3, p_current: Vector3i, p_margin: float = -1.0) -> Vector3i:
	if p_grid == null or not is_instance_valid(p_grid):
		# Per-frame cursor path: the grid may be transiently unwired.
		# Sticky keeps showing the current edge instead of crashing.
		return p_current
	var fresh := nearest_edge(p_grid, p_cell, p_world_point)
	if p_current.y != 0 or absi(p_current.x) + absi(p_current.z) != 1:
		return fresh
	if fresh == p_current:
		return fresh
	var center_local: Vector3 = p_grid.map_to_local(Vector3i(p_cell.x, 0, p_cell.z))
	var point_local: Vector3 = p_grid.to_local(p_world_point)
	var dx: float = point_local.x - center_local.x
	var dz: float = point_local.z - center_local.z
	var margin := p_margin
	if margin < 0.0:
		margin = EDGE_STICK_FRACTION * minf(p_grid.cell_size.x, p_grid.cell_size.z)
	if _edge_closeness(p_current, dx, dz) >= _edge_closeness(fresh, dx, dz) - margin:
		return p_current
	return fresh


## A hit normal counts as lateral (aimed at a side face, not the top or
## ground) while its map-local Y stays under this. Shared by the
## facing-first socket picks so edges and faces agree on what "facing"
## means; the 0.7 cosine is ~45 degrees off vertical.
const LATERAL_NORMAL_Y_MAX := 0.7


## Facing-aware edge pick for a cursor hit: a decisively lateral hit normal
## names its edge BEFORE planar distance (industry standard: filter socket
## candidates by facing first), so aiming at a wall face snaps that face's
## line even near a corner where plan-distance would pick the neighbor
## edge. Up, zero, and degenerate normals fall back to [method nearest_edge],
## as does a null grid (via the same fail-closed ZERO). Normals resolve in
## map-local space so rotated grids pick their own edges.
static func nearest_edge_for_hit(p_grid: GridMap, p_cell: Vector3i, p_world_point: Vector3, p_world_normal: Vector3) -> Vector3i:
	var face := lateral_face_for_hit(p_grid, p_world_normal)
	if face != Vector3i.ZERO:
		return face
	return nearest_edge(p_grid, p_cell, p_world_point)


## The face a cursor hit aims at, from its normal alone: a decisively
## lateral normal names its cardinal face (position-independent, so hits on
## multi-column-spanning walls resolve the aimed face even where the cell's
## own side planes would answer a neighbor). Returns [constant Vector3i.ZERO]
## for up, zero, and degenerate normals and null grids — the caller falls
## back to its ray. Single authority for facing-first picks: edges resolve
## through [method nearest_edge_for_hit], faces through here.
static func lateral_face_for_hit(p_grid: GridMap, p_world_normal: Vector3) -> Vector3i:
	if p_grid == null or not is_instance_valid(p_grid) or p_world_normal.length() <= 0.00001:
		return Vector3i.ZERO
	var local_n: Vector3 = (p_grid.global_transform.basis.inverse() * p_world_normal).normalized()
	if absf(local_n.y) >= LATERAL_NORMAL_Y_MAX:
		return Vector3i.ZERO
	if absf(local_n.x) >= absf(local_n.z):
		return Vector3i(1, 0, 0) if local_n.x >= 0.0 else Vector3i(-1, 0, 0)
	return Vector3i(0, 0, 1) if local_n.z >= 0.0 else Vector3i(0, 0, -1)


## TOP socket under a cursor hit: the cell-centered ridge socket
## ([constant Vector3i.ZERO]) inside the [constant TOP_RIDGE_FRACTION] ring,
## else the nearest slope edge. Pure, so TOP seeds and re-resolves agree.
static func nearest_top_socket(p_grid: GridMap, p_cell: Vector3i, p_world_point: Vector3) -> Vector3i:
	if p_grid == null or not is_instance_valid(p_grid):
		return Vector3i.ZERO
	var center: Vector3 = p_grid.to_global(p_grid.map_to_local(Vector3i(p_cell.x, 0, p_cell.z)))
	var offset := Vector2(p_world_point.x - center.x, p_world_point.z - center.z)
	if offset.length() < TOP_RIDGE_FRACTION * p_grid.cell_size.x:
		return Vector3i.ZERO
	return nearest_edge(p_grid, p_cell, p_world_point)


## Sticky variant of [method nearest_top_socket]: keeps [param p_current]
## (a held slope edge, or [constant Vector3i.ZERO] for a held ridge) unless
## the cursor moves decisively off it. A held ridge survives past the ring
## by [param p_margin] (grid-local units); a held slope survives diagonal
## tremor via [method nearest_edge_sticky] and yields to the ridge only
## from decisively inside the ring. A negative [param p_margin] selects
## the [constant EDGE_STICK_FRACTION] default. Same-input repeats always
## agree (the fresh==current fast path), so hover, click, and drag
## re-resolves commit the socket the ghost showed.
static func nearest_top_socket_sticky(
	p_grid: GridMap, p_cell: Vector3i, p_world_point: Vector3,
	p_current: Vector3i, p_margin: float = -1.0,
) -> Vector3i:
	if p_grid == null or not is_instance_valid(p_grid):
		return p_current
	var fresh := nearest_top_socket(p_grid, p_cell, p_world_point)
	if fresh == p_current:
		return fresh
	var margin := p_margin
	if margin < 0.0:
		margin = EDGE_STICK_FRACTION * minf(p_grid.cell_size.x, p_grid.cell_size.z)
	var center: Vector3 = p_grid.to_global(p_grid.map_to_local(Vector3i(p_cell.x, 0, p_cell.z)))
	var r := Vector2(p_world_point.x - center.x, p_world_point.z - center.z).length()
	var ring := TOP_RIDGE_FRACTION * p_grid.cell_size.x
	if p_current == Vector3i.ZERO:
		if r <= ring + margin:
			return p_current
		return fresh
	if fresh == Vector3i.ZERO and r >= ring - margin:
		return p_current
	if fresh != Vector3i.ZERO:
		return nearest_edge_sticky(p_grid, p_cell, p_world_point, p_current, margin)
	return fresh


## Signed closeness of a cursor offset to [param p_edge]: how far the point
## sits from the cell center toward that edge (grid-local units).
static func _edge_closeness(p_edge: Vector3i, p_dx: float, p_dz: float) -> float:
	if p_edge.x > 0:
		return p_dx
	if p_edge.x < 0:
		return -p_dx
	if p_edge.z > 0:
		return p_dz
	return -p_dz

## Ray hit on the horizontal plane at [param p_surface_y], or
## [constant Vector3.INF] when the ray runs parallel to it. The cursor picks
## share this math, so every caller resolves the same surface point.
static func ray_plane_hit(p_origin: Vector3, p_direction: Vector3, p_surface_y: float) -> Vector3:
	if absf(p_direction.y) < 0.0001:
		return Vector3.INF
	var t: float = (p_surface_y - p_origin.y) / p_direction.y
	return p_origin + p_direction * t


## Vertical face hit by intersecting the cursor ray with the four side planes
## of [param p_cell]. FACE previews use this instead of ground-plane projection,
## which can land on a different edge under oblique cameras.
##
## Ray/plane math is GridMap-local, so the returned cardinal stays valid for
## face_key()/neighbor algebra under translated, Y-rotated, scaled providers.
static func face_normal_from_ray(p_grid: GridMap, p_cell: Vector3i,
		p_ray_origin: Vector3, p_ray_direction: Vector3, p_surface_y: float = 0.0) -> Vector3i:
	if p_grid == null or p_ray_direction.length_squared() <= 0.000001:
		return Vector3i(0, 0, 1)
	var local_origin: Vector3 = p_grid.to_local(p_ray_origin)
	var local_ray_point: Vector3 = p_grid.to_local(p_ray_origin + p_ray_direction)
	var direction: Vector3 = local_ray_point - local_origin
	if direction.length_squared() <= 0.000001:
		return Vector3i(0, 0, 1)
	direction = direction.normalized()
	var center: Vector3 = p_grid.map_to_local(Vector3i(p_cell.x, 0, p_cell.z))
	var half: Vector3 = p_grid.cell_size * 0.5
	var local_surface_y: float = _global_y_to_local_y(p_grid, p_surface_y)
	var normals: Array[Vector3i] = [
		Vector3i(1, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 1), Vector3i(0, 0, -1)
	]
	var best_t: float = INF
	var best_normal: Vector3i = Vector3i.ZERO
	for normal: Vector3i in normals:
		var denominator: float = direction.x if normal.x != 0 else direction.z
		if absf(denominator) <= 0.000001:
			continue
		var plane: float = center.x + float(normal.x) * half.x if normal.x != 0 else center.z + float(normal.z) * half.z
		var origin_axis: float = local_origin.x if normal.x != 0 else local_origin.z
		var t: float = (plane - origin_axis) / denominator
		if t < 0.0 or t >= best_t:
			continue
		var hit: Vector3 = local_origin + direction * t
		if hit.y < local_surface_y - 0.001:
			continue
		if normal.x != 0:
			if hit.z < center.z - half.z - 0.001 or hit.z > center.z + half.z + 0.001:
				continue
		elif hit.x < center.x - half.x - 0.001 or hit.x > center.x + half.x + 0.001:
			continue
		best_t = t
		best_normal = normal
	if best_normal != Vector3i.ZERO:
		return best_normal
	if absf(direction.y) > 0.000001:
		var ground_t: float = (local_surface_y - local_origin.y) / direction.y
		if ground_t >= 0.0:
			var local_hit: Vector3 = local_origin + direction * ground_t
			return nearest_edge(p_grid, p_cell, p_grid.to_global(local_hit))
	return Vector3i(0, 0, 1)


## EDGE placement target: the host cell's map-local edge midpoint in world
## space at the global surface height. The yaw helper stays map-local; callers
## under a rotated GridMap compose provider yaw themselves.
static func edge_position(p_cell: Vector3i, p_edge: Vector3i, p_grid: GridMap, p_surface: float) -> Vector3:
	var key := column_key(p_cell)
	var center_local: Vector3 = p_grid.map_to_local(key)
	var half: Vector3 = p_grid.cell_size * 0.5
	var local_position := center_local + Vector3(
		float(p_edge.x) * half.x,
		0.0,
		float(p_edge.z) * half.z,
	)
	var world_position: Vector3 = p_grid.to_global(local_position)
	world_position.y = p_surface if p_surface != NO_GROUND else empty_column_floor_y(key, p_grid)
	return world_position

## Map-local yaw (radians) that runs the mounted piece ALONG the edge.
static func edge_yaw(p_edge: Vector3i) -> float:
	return PI * 0.5 if p_edge.x != 0 else 0.0


## Mount yaw for an EDGE piece: outward-facing profiles dress away from the
## host cell, all others run along the edge. Posing and span math share this
## so a span can never disagree with its piece about which way it runs.
static func _edge_mount_yaw(p_profile: PlacementSnapProfile3D, p_edge: Vector3i) -> float:
	if p_profile == null:
		return edge_yaw(p_edge)
	match p_profile.effective_edge_dressing():
		PlacementSnapProfile3D.EdgeDressing.OUTWARD:
			return edge_outward_yaw(p_edge)
		PlacementSnapProfile3D.EdgeDressing.INWARD:
			return edge_outward_yaw(p_edge) + PI
	return edge_yaw(p_edge)


## World XZ rect of an EDGE mount's span: [param p_local] is the entry-local
## XZ box (authored size at measured centroid), rotated by [param p_yaw] and
## seated on the edge midpoint. Yaw is always a quarter turn (cardinal
## edges), so the rotation is exact: odd steps swap extents, even keep them.
static func _edge_span_rect_xz(
	p_cell: Vector3i,
	p_edge: Vector3i,
	p_local: Rect2,
	p_yaw: float,
	p_grid: GridMap,
) -> Rect2:
	var center_local: Vector3 = p_grid.map_to_local(column_key(p_cell)) + Vector3(
		float(p_edge.x) * p_grid.cell_size.x * 0.5,
		0.0,
		float(p_edge.z) * p_grid.cell_size.z * 0.5,
	)
	var midpoint: Vector3 = p_grid.to_global(center_local)
	var steps := posmod(int(round(p_yaw / (PI * 0.5))), 4)
	var corners: Array[Vector2] = [
		p_local.position,
		p_local.position + Vector2(p_local.size.x, 0.0),
		p_local.position + Vector2(0.0, p_local.size.y),
		p_local.end,
	]
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for corner: Vector2 in corners:
		var rotated := corner
		for i in steps:
			# Godot +90 degrees about Y sends local +X to world -Z.
			rotated = Vector2(rotated.y, -rotated.x)
		lo = lo.min(rotated)
		hi = hi.max(rotated)
	return Rect2(Vector2(midpoint.x, midpoint.z) + lo, hi - lo)


## Map-local yaw (radians) that turns the piece's dressed (+Z) face ALONG
## the mount normal (outward from the host cell). Matches [method edge_yaw]
## on east/south edges; north/west edges gain half a turn so asymmetric
## pieces dress outward on every side of a ring.
static func edge_outward_yaw(p_edge: Vector3i) -> float:
	return atan2(float(p_edge.x), float(p_edge.z))

## Map-local yaw for TOP mounts. Roofs keep identity yaw (ridge along local Z);
## walls reuse EDGE yaw so east/west panels run along the host edge.
static func top_yaw(p_edge: Vector3i, p_family: StringName = &"roof") -> float:
	if p_family == &"wall":
		return edge_yaw(p_edge)
	return 0.0

## World position for a TOP mount: same XZ as the host EDGE, seated on the
## host wall's mesh top when [param p_host] is supplied. A [param p_height_factor]
## below 1.0 (upper decks) places Y at that fraction of the wall height.
static func top_position(
		p_cell: Vector3i,
		p_edge: Vector3i,
		p_grid: GridMap,
		p_surface: float,
		p_host: Node3D = null,
		p_height_factor: float = 1.0,
) -> Vector3:
	var factor := clampf(p_height_factor, 0.05, 1.0)
	if p_edge == Vector3i.ZERO:
		var key := column_key(p_cell)
		var world_position: Vector3 = p_grid.to_global(p_grid.map_to_local(key))
		world_position.y = p_surface if p_surface != NO_GROUND else empty_column_floor_y(key, p_grid)
		return _apply_host_height(world_position, p_host, factor)
	var position := edge_position(p_cell, p_edge, p_grid, p_surface)
	return _apply_host_height(position, p_host, factor)


## Raises a TOP position to the host mesh height when a host is present.
static func _apply_host_height(p_position: Vector3, p_host: Node3D, p_factor: float) -> Vector3:
	if p_host == null:
		return p_position
	var aabb := _mesh_aabb(p_host)
	if aabb.size == Vector3.ZERO:
		return p_position
	p_position.y = aabb.position.y + aabb.size.y * p_factor
	return p_position


## True when [param p_corner] is one of the four XZ corners: (±1, 0, ±1).
static func is_cell_corner(p_corner: Vector3i) -> bool:
	return p_corner.y == 0 and absi(p_corner.x) == 1 and absi(p_corner.z) == 1

## The four XZ cell-corner offsets, in stable order.
const CARDINAL_CORNERS: Array[Vector3i] = [
	Vector3i(1, 0, 1), Vector3i(1, 0, -1), Vector3i(-1, 0, -1), Vector3i(-1, 0, 1)
]

## Nearest XZ corner of [param p_cell] as a map-local (±1, 0, ±1) offset.
## Center ties resolve to (+1, 0, +1).
static func nearest_corner(p_grid: GridMap, p_cell: Vector3i, p_world_point: Vector3) -> Vector3i:
	var center_local: Vector3 = p_grid.map_to_local(Vector3i(p_cell.x, 0, p_cell.z))
	var point_local: Vector3 = p_grid.to_local(p_world_point)
	var dx: float = point_local.x - center_local.x
	var dz: float = point_local.z - center_local.z
	return Vector3i(1 if dx >= 0.0 else -1, 0, 1 if dz >= 0.0 else -1)

## CORNER placement target: the host cell's XZ corner intersection in world
## space at the global surface height. The yaw helper stays map-local.
static func corner_position(p_cell: Vector3i, p_corner: Vector3i, p_grid: GridMap, p_surface: float) -> Vector3:
	var key := column_key(p_cell)
	var center_local: Vector3 = p_grid.map_to_local(key)
	var half: Vector3 = p_grid.cell_size * 0.5
	var local_position := center_local + Vector3(
		float(p_corner.x) * half.x,
		0.0,
		float(p_corner.z) * half.z,
	)
	var world_position: Vector3 = p_grid.to_global(local_position)
	world_position.y = p_surface if p_surface != NO_GROUND else empty_column_floor_y(key, p_grid)
	return world_position

## Map-local yaw sending a local +X/+Z occupancy onto the exterior axes of
## [param p_corner]. Discrete 90-degree values only; signs match [method face_yaw]
## (positive yaw sends local +X toward +Z).
static func corner_yaw(p_corner: Vector3i) -> float:
	var sx := 1 if p_corner.x > 0 else 0
	var sz := 1 if p_corner.z > 0 else 0
	match Vector2i(sx, sz):
		Vector2i(0, 0):
			return 0.0
		Vector2i(0, 1):
			return PI * 0.5
		Vector2i(1, 1):
			return PI
		_:
			return -PI * 0.5

## Canonical corner key in doubled cell coordinates; the four sharing cells map to one.
static func corner_key(p_cell: Vector3i, p_corner: Vector3i) -> Vector3i:
	return Vector3i(2 * p_cell.x + p_corner.x, 0, 2 * p_cell.z + p_corner.z)

## FACE placement target: the registered map-local vertical face midpoint in
## world space, raised by the entry's mount-height band in scaled cell-height units.
static func face_position(p_cell: Vector3i, p_face_normal: Vector3i, p_grid: GridMap, p_surface: float, p_height_band: int) -> Vector3:
	var key := column_key(p_cell)
	var center_local: Vector3 = p_grid.map_to_local(key)
	var half: Vector3 = p_grid.cell_size * 0.5
	var local_position := center_local + Vector3(
		float(p_face_normal.x) * half.x,
		0.0,
		float(p_face_normal.z) * half.z,
	)
	var world_position: Vector3 = p_grid.to_global(local_position)
	var surface: float = p_surface if p_surface != NO_GROUND else empty_column_floor_y(key, p_grid)
	world_position.y = surface + float(p_height_band) * p_grid.cell_size.y * _world_vertical_scale(p_grid)
	return world_position

## Map-local yaw pointing local forward (-Z) out of the wall; rotated providers
## compose their own yaw. Kit FACE consumers (shutters, wall art) author
## their visible bulk on local -Z (measured: shutters span z in
## [-0.56, -0.09]), so -Z-outward seats the mesh proud of the face plane;
## EDGE pieces instead dress a +Z decor sliver ([method edge_outward_yaw]).
## The two mount kinds agree on the wall, not on the local axis.
static func face_yaw(p_face_normal: Vector3i) -> float:
	return atan2(float(-p_face_normal.x), float(-p_face_normal.z))

## Node name of the optional declared FACE mount socket: a Node3D child whose
## origin sits on the wall's visible face plane with -Z outward. When present,
## the service mates consumers to it instead of the cell-derived fallback.
const FACE_SOCKET_NODE_NAME := "FaceSocket"

## Meta key stamped when the provider opts into rotational symmetry
## ([member PlacementSnapProfile3D.face_socket_symmetric]). True permits yaw
## derivation onto faces without an authored socket; absent is fail-closed.
const FACE_SOCKET_SYMMETRIC_META := &"_gp_face_socket_symmetric"

## Declared FACE socket of [param p_provider] (root or direct child named
## [constant FACE_SOCKET_NODE_NAME]), or null for cell-derived face math.
static func declared_face_socket(p_provider: Node3D) -> Node3D:
	if p_provider == null:
		return null
	if p_provider.name == FACE_SOCKET_NODE_NAME:
		return p_provider
	for child: Node in p_provider.get_children():
		if child is Node3D and child.name == FACE_SOCKET_NODE_NAME:
			return child as Node3D
	return null


## Root-to-anchor local chain (`consumer.transform * anchor.transform`) for a
## consumer instance. Scene-authored and immutable, so callers that resolve
## every mouse move cache it once per entry instead of re-deriving it per call.
## Returns null when the anchor declaration is missing.
static func consumer_anchor_local(p_consumer: Node3D, p_anchor_name: String) -> FoundTransform:
	var anchor := _find_anchor(p_consumer, p_anchor_name) if p_consumer != null else null
	if anchor == null:
		return null
	return FoundTransform.new(p_consumer.transform * anchor.transform)


## Socket-mate variant taking the consumer's precomputed root-to-anchor local
## chain instead of a live consumer node, so per-hover resolvers don't
## instantiate the consumer model on every call. [param p_cell]/[param p_grid]
## select the authored socket on the requesting side of the boundary (a null
## grid keeps the legacy outward match). [param p_outward_first] reorders
## derivation for one-sided consumers: the yaw-matching (outward-facing)
## socket wins over the requesting-side socket, and the requesting-side
## step is skipped entirely — a flagged consumer never mirrors onto the
## far side. Returns [constant Transform3D()] when no authored socket
## serves [param p_face_normal].
static func derived_face_mount_transform_for_anchor_local(
	p_provider: Node3D,
	p_socket: Node3D,
	p_anchor_local: Transform3D,
	p_face_normal: Vector3i,
	p_cell: Vector3i = Vector3i(0, 0, 0),
	p_grid: GridMap = null,
	p_outward_first: bool = false,
) -> Transform3D:
	var socket := _derived_socket_world(
		p_provider, p_socket, p_face_normal, p_cell, p_grid, p_outward_first)
	if socket == null:
		return Transform3D()
	return socket.transform * p_anchor_local.affine_inverse()


## Tolerance for the requesting-side test in
## [_socket_on_requesting_side]: covers float yaw residue while staying two
## orders of magnitude below the thinnest sane socket offset, so a far-broad
## socket never reads as inside the requesting cell.
const _REQUESTING_SIDE_EPS := 0.001

## The authored socket on the requesting cell's side of the requested
## boundary, or null when no candidate qualifies (caller falls back to
## outward matching, then symmetric derivation, then the cell-derived miss).
## Only sockets whose outward runs along the request axis qualify — a
## same-axis socket facing back into the requesting cell is the visible
## face of a thin straddling wall, while an off-axis socket is an unrelated
## face and must not serve (fail-closed). Ties prefer the outward-matching
## socket (centered providers), then the nearest socket to the boundary
## plane (provider centered across the boundary).
static func _socket_on_requesting_side(
	p_sockets: Array[Node3D],
	p_provider: Node3D,
	p_cell: Vector3i,
	p_face_normal: Vector3i,
	p_grid: GridMap,
	p_yaw_to: float,
) -> Node3D:
	if p_grid == null:
		return null
	var axis := Vector3(float(p_face_normal.x), 0.0, float(p_face_normal.z))
	if axis.length_squared() < 0.5:
		return null
	axis = axis.normalized()
	var center: Vector3 = p_grid.to_global(p_grid.map_to_local(p_cell))
	var half: float = p_grid.cell_size.x * 0.5 if p_face_normal.x != 0 else p_grid.cell_size.z * 0.5
	var opposite: Node3D = null
	var nearest_outside: Node3D = null
	var nearest_outside_s := INF
	for candidate: Node3D in p_sockets:
		var socket_world: Vector3 = (p_provider.global_transform * candidate.transform).origin
		var s := (socket_world - center).dot(axis)
		var outward := (candidate.transform.basis * Vector3.FORWARD).normalized()
		var candidate_dir := Vector3(outward.x, 0.0, outward.z).normalized()
		var yaw_candidate := atan2(-candidate_dir.x, -candidate_dir.z)
		var d := absf(wrapf(yaw_candidate - p_yaw_to, -PI, PI))
		if s <= half + _REQUESTING_SIDE_EPS:
			if d < 0.01:
				return candidate
			if opposite == null and absf(d - PI) < 0.01:
				opposite = candidate
		elif d < 0.01 or absf(d - PI) < 0.01:
			if s < nearest_outside_s:
				nearest_outside_s = s
				nearest_outside = candidate
	if opposite != null:
		return opposite
	return nearest_outside


## World transform of the provider socket serving [param p_face_normal].
## Returns `{ok: bool, world: Transform3D}`; `ok` is false when no authored
## socket serves the face and yaw derivation is not opted in (fail-closed).
## [param p_cell] is the requesting cell: a thin edge-mounted wall straddles
## the requested boundary with a socket on each broad face, and outward
## matching alone mates the FAR socket (its outward equals the request
## normal across the boundary). The requesting side wins instead, so a
## room-side aim mounts the room-side socket and the neighbor-side aim of
## the same boundary mounts the far socket.
## First authored socket whose outward yaw matches the requested face yaw
## ([param p_yaw_to]) within tolerance, or null. Exact per-face socket:
## the caller mates directly with no rotation.
static func _outward_matching_socket(
	p_sockets: Array[Node3D], p_yaw_to: float
) -> Node3D:
	for candidate: Node3D in p_sockets:
		var outward := (candidate.transform.basis * Vector3.FORWARD).normalized()
		var candidate_dir := Vector3(outward.x, 0.0, outward.z).normalized()
		var yaw_candidate := atan2(-candidate_dir.x, -candidate_dir.z)
		if absf(wrapf(yaw_candidate - p_yaw_to, -PI, PI)) < 0.01:
			return candidate
	return null


static func _derived_socket_world(
	p_provider: Node3D,
	p_socket: Node3D,
	p_face_normal: Vector3i,
	p_cell: Vector3i,
	p_grid: GridMap,
	p_outward_first: bool = false,
) -> FoundTransform:
	if p_provider == null or p_socket == null:
		return null
	# Prefer an authored socket matching the requested face normal.

	var target := Vector3(float(p_face_normal.x), 0.0, float(p_face_normal.z)).normalized()
	# Authored sockets live in the provider's frame, so the requested world
	# normal must be expressed there before yaw matching — otherwise a yawed
	# provider mis-mates (or misses) its per-face sockets. Identity for
	# unyawed providers.
	var target_local: Vector3 = (
		p_provider.global_transform.affine_inverse().basis * target).normalized()
	var yaw_to := atan2(-target_local.x, -target_local.z)
	var sockets: Array[Node3D] = []
	if p_socket.get_parent() == p_provider or p_socket == p_provider:
		sockets.append(p_socket)
	for child: Node in p_provider.get_children():
		if child is Node3D and String(child.name).begins_with(FACE_SOCKET_NODE_NAME) \
				and not sockets.has(child):
			sockets.append(child)
	if p_outward_first:
		# One-sided consumer: the outward-facing socket wins outright. No
		# requesting-side fallback — that step is what mirrors dressing
		# onto the far side. A miss falls through to symmetric derivation,
		# then the caller's cell-derived outward plane.
		var outward_match := _outward_matching_socket(sockets, yaw_to)
		if outward_match != null:
			return FoundTransform.new(p_provider.global_transform * outward_match.transform)
	else:
		var sided := _socket_on_requesting_side(
			sockets, p_provider, p_cell, p_face_normal, p_grid, yaw_to)
		if sided != null:
			return FoundTransform.new(p_provider.global_transform * sided.transform)
		var legacy_match := _outward_matching_socket(sockets, yaw_to)
		if legacy_match != null:
			return FoundTransform.new(p_provider.global_transform * legacy_match.transform)
	# No authored socket serves this face. Yaw derivation is fail-closed: only
	# the face_socket_symmetric opt-in (true rotational symmetry) enables it,
	# never the socket count.

	var symmetric := _provider_declares_face_socket_symmetric(p_provider)
	if not symmetric:
		return null
	var outward_local := (p_socket.transform.basis * Vector3.FORWARD).normalized()
	# Yaw-only rotation that carries outward_local onto p_face_normal.
	var yaw_from := atan2(-outward_local.x, -outward_local.z)
	var yaw := yaw_to - yaw_from
	var rotated_socket_local := Transform3D(Basis(Vector3.UP, yaw), Vector3.ZERO) * p_socket.transform
	return FoundTransform.new(p_provider.global_transform * rotated_socket_local)

## Rotational-symmetry opt-in, read from meta
## [constant FACE_SOCKET_SYMMETRIC_META]. A symmetric mesh keeps the same plane
## distance when the canonical socket is yaw-rotated. Absent meta means not symmetric.
static func _provider_declares_face_socket_symmetric(p_provider: Node3D) -> bool:
	if p_provider == null:
		return false
	return bool(p_provider.get_meta(FACE_SOCKET_SYMMETRIC_META, false))

## Direct child (or the root) named [param p_anchor_name].
static func _find_anchor(p_consumer: Node3D, p_anchor_name: String) -> Node3D:
	if p_consumer == null:
		return null
	if p_consumer.name == p_anchor_name:
		return p_consumer
	for child: Node in p_consumer.get_children():
		if child is Node3D and child.name == p_anchor_name:
			return child as Node3D
	return null

## Canonical edge key in doubled cell coordinates; a shared edge maps to one key.
static func edge_key(p_cell: Vector3i, p_edge: Vector3i) -> Vector3i:
	return Vector3i(2 * p_cell.x + p_edge.x, 0, 2 * p_cell.z + p_edge.z)

## TOP occupancy key. Cardinal edges reuse the EDGE key; a zero edge is the
## cell-centered ridge, stored with y=1 so it cannot collide with a wall top.
static func top_key(p_cell: Vector3i, p_edge: Vector3i) -> Vector3i:
	if p_edge == Vector3i.ZERO:
		return Vector3i(2 * p_cell.x, 1, 2 * p_cell.z)
	return edge_key(p_cell, p_edge)

## True for a wall-top cardinal or cell-centered ridge (zero edge).
static func is_top_edge(p_edge: Vector3i) -> bool:
	if p_edge == Vector3i.ZERO:
		return true
	return absi(p_edge.x) + absi(p_edge.z) == 1 and p_edge.y == 0

## Canonical face key in doubled cell coordinates; shared faces map to one key.
static func face_key(p_cell: Vector3i, p_face_normal: Vector3i) -> Vector3i:
	return Vector3i(2 * p_cell.x + p_face_normal.x, 0, 2 * p_cell.z + p_face_normal.z)

static func face_occupancy_key(p_cell: Vector3i, p_face_normal: Vector3i, p_height_band: int) -> Vector4i:
	var fk: Vector3i = face_key(p_cell, p_face_normal)
	return Vector4i(fk.x, fk.y, fk.z, maxi(p_height_band, 0))

## The four vertical cardinal face normals, in stable order.
const CARDINAL_FACE_NORMALS: Array[Vector3i] = [
	Vector3i(1, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 1), Vector3i(0, 0, -1)
]

## True when [param p_face_normal] is one of the four vertical cardinals.
static func is_cardinal_face_normal(p_face_normal: Vector3i) -> bool:
	return CARDINAL_FACE_NORMALS.has(p_face_normal)

## Degrees per quarter turn in the GRID yaw lattice. Named so the conversion
## below and the "is this angle representable" check read one constant instead
## of two hardcoded 90s.
const YAW_STEP_DEGREES := 90.0

## Yaw steps (0..3) from world yaw, for reconstructing committed CELL footprints.
static func yaw_steps_from_rotation(p_rotation_yaw: float) -> int:
	return posmod(roundi(-rad_to_deg(p_rotation_yaw) / YAW_STEP_DEGREES), 4)

## True when [param p_rotation_yaw] is exactly a yaw the GRID lattice can
## represent — the check [PlacementRuntime] uses to fail a command's pose
## closed BEFORE any mutation.
##
## Round-trips through [method yaw_steps_from_rotation] and the inverse
## [code]-YAW_STEP_DEGREES * steps[/code] rather than hardcoding an angle, so
## the accepted set is by construction the set this geometry authority can
## represent. Non-finite input is never on the lattice.
##
## The comparison is MODULAR, not exact. [method yaw_steps_from_rotation] folds
## the angle into a quarter turn, so +90 and -270 are the same lattice point
## with different canonical values; a plain equality check would reject every
## positive yaw. [param p_tolerance_degrees] absorbs the rad/deg round trip.
static func is_supported_yaw_pose(p_rotation_yaw: float, p_tolerance_degrees: float = 0.01) -> bool:
	if not is_finite(p_rotation_yaw):
		return false
	var canonical := -YAW_STEP_DEGREES * float(yaw_steps_from_rotation(p_rotation_yaw))
	var delta := fposmod(rad_to_deg(p_rotation_yaw) - canonical, 360.0)
	return delta <= p_tolerance_degrees or delta >= 360.0 - p_tolerance_degrees


## Basis that keeps map-local yaw while aligning local UP to a support-plane
## normal: flat ground stays a pure Y rotation, tilted supports tilt the piece.
static func basis_for_support_normal(p_normal: Vector3, p_yaw_degrees: float) -> Basis:
	var up := p_normal.normalized()
	if up.is_zero_approx() or up.is_equal_approx(Vector3.UP):
		return Basis(Vector3.UP, deg_to_rad(p_yaw_degrees))
	var forward := Vector3.FORWARD.rotated(Vector3.UP, deg_to_rad(p_yaw_degrees))
	forward = forward - up * forward.dot(up)
	if forward.is_zero_approx():
		forward = Vector3.FORWARD
	else:
		forward = forward.normalized()
	var right := up.cross(forward).normalized()
	var corrected_forward := right.cross(up).normalized()
	return Basis(right, up, corrected_forward)

## Mount-height band from the snap profile, clamped non-negative.
static func mount_height_band(p_entry: ScenePlacementEntry) -> int:
	var profile: PlacementSnapProfile3D = p_entry.snap_profile_3d if p_entry != null else null
	return maxi(profile.mount_height if profile != null else 0, 0)

## Legacy cell-derived FACE fallback: yaw toward the face normal on the face
## plane at the mount-height band, for assets with no FaceSocket.
static func cell_derived_face_transform(
	p_cell: Vector3i,
	p_face_normal: Vector3i,
	p_grid: GridMap,
	p_settings: ObjectPlacementSettings3D,
	p_entry: ScenePlacementEntry,
) -> Transform3D:
	return Transform3D(
		Basis(Vector3.UP, face_yaw(p_face_normal)),
		face_position(
			p_cell, p_face_normal, p_grid,
			resolve_surface_height(column_key(p_cell), p_grid, p_settings),
			mount_height_band(p_entry)))

## Length of one GridMap-local Y unit in world space. Correct for the supported
## provider class (translation + Y rotation + uniform scale).
static func _world_vertical_scale(p_grid: GridMap) -> float:
	return p_grid.global_transform.basis.y.length()

## Global-Y to GridMap-local Y for the supported provider transform class.
static func _global_y_to_local_y(p_grid: GridMap, p_global_y: float) -> float:
	var reference: Vector3 = p_grid.global_position
	reference.y = p_global_y
	return p_grid.to_local(reference).y

## World-space mesh AABB of a node's MeshInstance3D hierarchy.
static func _mesh_aabb(p_node: Node3D) -> AABB:
	var result := AABB()
	var first := true
	var stack: Array[Node] = [p_node]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		stack.append_array(node.get_children())
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var piece: AABB = mi.global_transform * mi.mesh.get_aabb()
		if first:
			result = piece
			first = false
		else:
			result = result.merge(piece)
	return result
