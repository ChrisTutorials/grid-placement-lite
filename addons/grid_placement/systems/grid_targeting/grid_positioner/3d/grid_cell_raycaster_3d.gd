## Finds the GridMap cell under a screen position by casting a ray from the
## camera. Used by [GridPositioner3D].
##
## The ray checks physics objects first, then placed objects, then the ground
## plane, and returns the first cell it finds, or [constant MISS].
class_name GridCellRaycaster3D
extends Node3D

## Camera to cast from. Must be assigned. Not exported: [GridPositioner3D] owns
## the inspector knob and passes this in when it builds the raycaster.
var camera: Camera3D

## GridMap to find cells on. Must be assigned.
var grid: GridMap

## Height of the ground plane, in the GridMap's local space. 0 is the top of
## the bottom cell layer.
var ground_plane_y: float = 0.0

## When true the cursor resolves [member ground_plane_y] and ignores every
## surface under it. A storey selector, not a fallback: every 3D demo wires a
## level height source, which makes the plane unreachable otherwise (measured:
## aiming at storey 3 over the rooms level resolved the ground at (4, 0, 2)).
var prefer_plane: bool = false

## Physics layers that stop the ray, so pointing at a wall targets the wall
## instead of the floor behind it. Openings without collision, such as
## doorways, let the ray through. Set to none to always target the ground.
var cursor_collision_mask: int = 1

## When true the ground tier resolves any cell the ray crosses on the ground
## plane, ignoring the painted-extent bound. [GridPositioner3D] sets this while a
## terrain is selected: that bound keeps object hover out of the void, but
## painting terrain is how ground comes to exist, so a brush has to address bare
## plane. Bounded to the painted box, a patch could only grow one ring at a time
## and a new area could never be started.
var ground_extent_bypass: bool = false

## When true, a ray that strikes the side of a tall column below its top
## resolves the ground-plane cell under the pointer instead of the struck
## column. CELL placement and terrain painting need the empty cell behind a
## ring; INFO/MOVE/DEMOLISH and socket entries keep the side target.
var plain_ground: bool = false

## Last pick evidence for diagnostics and tests.
var last_screen_pos: Vector2 = Vector2.INF
var last_pick_cell: Vector3i = MISS
## Owner cell (the piece's own anchor) of the volume the last pick resolved
## through, or [constant MISS] when the pick came from physics or the ground.
## The hit cell alone cannot name a wide piece: its margins and pick shell map
## to whoever edge cell the ray entered.
var last_volume_owner_cell: Vector3i = MISS
## Ground column under the cursor — the cell the player reads as "aimed" —
## independent of which piece the ray struck. A stacking preview aims this
## cell on the next storey, so a piece wider than the one below lands where the
## player points instead of being pulled onto the host's anchor.
var last_ground_cell: Vector3i = MISS
var last_march_cell: Vector3i = MISS
var last_march_from_side: bool = false
var last_ground_plane_cell: Vector3i = MISS

## Sentinel returned when the ray misses the grid. The test asserts
## on `== MISS` rather than `== null` to make the contract
## explicit and to avoid Godot's null-Variant ambiguity.
const MISS: Vector3i = Vector3i(2147483647, 2147483647, 2147483647)


## Where a ray first crosses the ground: the cell and the world distance
## along the ray, or [constant MISS] and INF.
class GroundCrossing:
	extends RefCounted
	var cell: Vector3i = MISS
	var t: float = INF

	func _init(p_cell: Vector3i = MISS, p_t: float = INF) -> void:
		cell = p_cell
		t = p_t

## World-space ray of the most recent screen-to-cell call. The positioner
## mirrors it to the targeting state so hover identity resolves the record
## the ray hit, not the oldest record overlapping the cell column.
var last_ray_origin: Vector3 = Vector3.INF
var last_ray_dir: Vector3 = Vector3.DOWN

## Which tier of [method cell_from_ray] decided the most recent pick:
## physics (exact collider), volume (grown pick boxes), ground (marched or
## plane crossing), plane (legacy prefer_plane path), or miss. Restated on
## every pick like the owner cell; miss paths keep the default. Read-only
## tier label for failure evidence — the commit path never branches on it.
var last_pick_tier_3d: StringName = &"miss"
## Ray distance to the winning tier's hit, INF when nothing was hit. Which tier
## won is [member last_pick_tier_3d]; this is how far along the ray it was, so a
## pick that resolved too close or too far is a number, not an inference.
var last_pick_distance: float = INF

## Winning hit of the most recent [method cell_from_ray]: one ray, one hit.
## Socket picks (wall edge/corner/top) resolve from the SAME hit the cell
## came from instead of firing an independent ground-plane ray that ignores
## physics and volumes. Physics wins record the exact hit + face normal;
## volume wins the box entry + entry-face normal; ground wins the crossing
## with an up normal. Cleared on miss (no stale socket input).
var has_last_hit: bool = false
var last_hit_position: Vector3 = Vector3.INF
var last_hit_normal: Vector3 = Vector3.ZERO
var last_hit_cell: Vector3i = MISS
## The collider behind a physics-tier win ([code]null[/code] for volume and
## ground wins, which have no physics body). Socket consumers reject a hit
## whose collider is not placement-relevant (set dressing, player) instead
## of resolving a socket from it.
var last_hit_collider: Object = null
## Optional placement-relevance predicate for physics candidates: called
## with each candidate [CollisionObject3D], must return [bool]. An invalid
## callable accepts every candidate (legacy). The positioner wires this to
## its registry/grid check so rocks, dressing, and other unregistered
## bodies can never win the socket ray.
var placement_relevance_filter: Callable = Callable()

## Surface-height source for cursor ground hits: a Callable taking a
## Vector3i column cell (x, 0, z) and returning the world-space surface
## height as a float, or a non-finite value (such as
## [constant ObjectPlacementGeometry3D.NO_GROUND]) when the column has no
## ground. When valid, ground
## hits march the ray against these heights instead of the flat
## [member ground_plane_y] seed plane; when invalid the legacy plane math
## runs exactly as before. The 3D positioner wires the live placement
## support surface so the cursor and commits agree on "the ground".
var surface_height_source: Callable

## Hard cap on marched columns per ground hit (failsafe; horizon-grazing
## rays over empty columns would otherwise march to the far plane).
const SURFACE_MARCH_MAX_STEPS := 256
## Hard cap on placement-irrelevant bodies skipped per physics pick
## (failsafe; a dense rock pile in front of the aim must not re-query
## unboundedly — past the cap the volume/ground tiers take over).
const IRRELEVANT_SKIP_MAX := 8
## A surface caps the cell below it: crossings are mapped a hair under the
## surface so row-boundary tops (cube faces) resolve the item underneath
## instead of the empty row above, regardless of float noise.
const SURFACE_CELL_EPSILON := 0.0001
## Step past the shrunk-box entry when mapping a volume hit to its cell
## (then clamped back inside, so oblique rays cannot punch through a
## thin box into the far neighbor).
const VOLUME_CORE_EPS := 0.01
## Volumes thinner than this after shrinking keep the legacy entry+nudge
## reading: there is no core to re-enter.
const VOLUME_SHRINK_MIN_SIZE := 0.02
## Cells beyond the painted extent that an empty ground cell may still resolve
## to, so the next tile can start at the edge of a level.
const GROUND_EXTENT_RING := 1
## Outward box face normals, in the order [method _volume_entry_normal]
## measures entry distances.
const _FACE_NORMALS: Array[Vector3] = [
	Vector3(-1, 0, 0), Vector3(1, 0, 0),
	Vector3(0, -1, 0), Vector3(0, 1, 0),
	Vector3(0, 0, -1), Vector3(0, 0, 1),
]

## Returns the cell under [param p_screen_pos], or [member MISS]
## if the ray misses the grid. Plain-ground shorthand for
## [method ray_from_screen_to_cell_occluded] with no volumes; the physics
## tier ([member cursor_collision_mask]) still applies inside
## [method cell_from_ray], then the marched/plane ground.
func ray_from_screen_to_cell(p_screen_pos: Vector2) -> Vector3i:
	return ray_from_screen_to_cell_occluded(p_screen_pos, [])


## Object-aware variant of [method ray_from_screen_to_cell]: world-space
## [param p_volumes] (placed-object occupancy boxes) are tested first, and
## the nearest ray hit wins. Without this, hovering a tall object returns
## the ground cell behind it (parallax), so the cursor and the targeting
## position disagree. Object hits bypass the empty-cell rule: an object
## overhanging an empty cell is still a valid info/move/demolish target.
## [param p_entry_nudge] must exceed any growth baked into the volumes:
## hits are mapped by re-entering the box shrunk by the nudge, which lands
## strictly inside the ungrown box at any ray angle — a fixed along-ray
## step only reaches the object's own column for near-normal rays, while
## oblique side entries strand in the neighbor column the margin spills
## into. Rays that never reach the shrunk box (margin-only clips) and
## volumes too thin to shrink keep the legacy entry+nudge reading.
func ray_from_screen_to_cell_occluded(
	p_screen_pos: Vector2,
	p_volumes: Array[AABB],
	p_entry_nudge: float = 0.01,
	p_volume_owners: Array[Vector3i] = []
) -> Vector3i:
	if camera == null or grid == null:
		return MISS

	var ray_origin: Vector3 = camera.project_ray_origin(p_screen_pos)
	var ray_normal: Vector3 = camera.project_ray_normal(p_screen_pos)
	last_ray_origin = ray_origin
	last_ray_dir = ray_normal
	last_screen_pos = p_screen_pos
	var picked := cell_from_ray(ray_origin, ray_normal, p_volumes, p_entry_nudge, p_volume_owners)
	last_pick_cell = picked
	return picked

## Ray-first cell resolution shared by screen picking and headless tests.
## Nearest-t wins across three tiers: exact physics solidity first
## ([member cursor_collision_mask]; fitted wall/door/floor collision — window
## and doorway voids carry none and pass through), then [param p_volumes]
## world-space occupancy boxes, then the marched/plane ground.
## [param p_volume_owners] optionally parallels [param p_volumes] (mount cell,
## or [constant MISS] for none, per box): a hit that reaches a box's ungrown core resolves
## the owner's mount cell, so aiming at a boundary-straddling host (or a
## stacked overlay's tall mesh) addresses the host instead of the neighbor
## column its mesh spills into or a phantom row above its mount. Missing
## or MISS owners keep the entry-side reading, as do margin-only clips.
func cell_from_ray(
	p_origin: Vector3,
	p_dir: Vector3,
	p_volumes: Array[AABB] = [],
	p_entry_nudge: float = 0.01,
	p_volume_owners: Array[Vector3i] = []
) -> Vector3i:
	if grid == null:
		_clear_hit()
		return MISS
	# Every pick restates the owner; a stale one would climb a piece the
	# cursor is no longer on.
	last_volume_owner_cell = MISS
	last_ground_cell = MISS
	last_pick_tier_3d = &"miss"
	last_pick_distance = INF
	var dir: Vector3 = p_dir.normalized() if p_dir.length() > 0.00001 else Vector3.DOWN
	var world_to_grid: Transform3D = grid.global_transform.affine_inverse()
	var grid_origin: Vector3 = world_to_grid * p_origin
	var grid_normal: Vector3 = world_to_grid.basis * dir

	if prefer_plane:
		var plane := _plane_ground(p_origin, dir, grid_origin, grid_normal)
		last_ground_plane_cell = plane.cell
		last_march_cell = MISS
		last_march_from_side = false
		last_ground_cell = plane.cell
		if plane.cell != MISS and not ground_extent_bypass and not _in_ground_extent(plane.cell):
			last_ground_cell = MISS
			plane.cell = MISS
		if plane.cell == MISS:
			_clear_hit()
			return MISS
		_record_hit(plane.cell, p_origin + dir * plane.t, Vector3.UP)
		last_pick_tier_3d = &"plane"
		last_pick_distance = plane.t
		return plane.cell

	# Exact physics solidity first: a fitted solid (wall/door/floor) under the
	# ray resolves from the hit ([method cell_from_hit_point]); openings pass
	# through to the tiers below. Competes by distance so a nearer volume or
	# nearer ground still wins; ties prefer the exact hit.
	var solid_t := INF
	var solid_cell := MISS
	var solid_hit: Dictionary = _physics_cursor_hit(p_origin, dir)
	if not solid_hit.is_empty():
		solid_cell = cell_from_hit_point(solid_hit["position"])
		if solid_cell != MISS:
			solid_t = (solid_hit["position"] - p_origin).dot(dir)

	# Object volumes: nearest entry point wins. Mapped through the box
	# shrunk past the pick growth so a side-face hit lands in the object's
	# own column at any ray angle, not its neighbor. Callers pass grown
	# volumes with a nudge past the growth (see PICK_MARGIN_3D).
	var best_volume_t := INF
	var best_volume_cell := MISS
	var best_volume_entry := Vector3.INF
	var best_volume_owner := MISS
	var best_volume := AABB()
	for i in range(p_volumes.size()):
		var volume: AABB = p_volumes[i]
		var entry: Variant = PlacementObjectUtils.ray_aabb_entry(volume, p_origin, dir)
		if entry == null:
			continue
		var t: float = (entry - p_origin).dot(dir)
		if t < 0.0 or t >= best_volume_t:
			continue
		best_volume_t = t
		best_volume_entry = entry
		best_volume = volume
		var owner := p_volume_owners[i] if i < p_volume_owners.size() else MISS
		best_volume_owner = owner
		best_volume_cell = _volume_hit_cell(
			p_origin, dir, volume, entry, p_entry_nudge, owner, world_to_grid)

	# Ground (grid-local math, compared in world distance so scaled
	# or rotated grids compare fairly against volume hits): surface march
	# when a height source is wired, else the legacy seed-plane crossing.
	last_march_cell = MISS
	last_march_from_side = false
	last_ground_plane_cell = _plane_ground(p_origin, dir, grid_origin, grid_normal).cell
	var ground := _march_surface(p_origin, dir, world_to_grid, grid_origin, grid_normal) \
		if surface_height_source.is_valid() \
		else _plane_ground(p_origin, dir, grid_origin, grid_normal)
	if not surface_height_source.is_valid():
		last_march_cell = ground.cell
		last_march_from_side = false
		last_ground_plane_cell = ground.cell
	var ground_cell := ground.cell
	var ground_t := ground.t
	# An empty ground cell is a valid target. The ground is where terrain gets
	# painted and floors get laid, so refusing to resolve a cell that has no
	# tile yet makes the first tile of a 3D level unreachable and forces every
	# level to ship pre-seeded ground. Whether a placement is *allowed* there
	# belongs to validation -- `ObjectPlacementSettings3D.require_ground_cell`
	# and `PlacementSnapProfile3D.require_ground_cell` already answer it, so the
	# ghost reads blocked instead of the pointer reading nothing.
	# The ground plane is unbounded, so a ray that clears the painted area still
	# crosses it. Only ground within the painted extent resolves; beyond it the
	# ground tier misses, as it did before empty cells became targetable.
	if ground_cell != MISS and not ground_extent_bypass \
			and not _in_ground_extent(ground_cell):
		ground_cell = MISS
		ground_t = INF
	last_ground_cell = ground_cell

	if solid_cell != MISS and solid_t <= best_volume_t and solid_t <= ground_t:
		_record_hit(solid_cell, solid_hit["position"], solid_hit["normal"],
			solid_hit["collider"])
		last_pick_tier_3d = &"physics"
		last_pick_distance = solid_t
		return solid_cell
	if best_volume_cell != MISS and best_volume_t <= ground_t:
		# Which piece the volume belongs to, whatever cell the hit mapped to:
		# hit margins and pick shells resolve to edge cells of a wide piece.
		last_volume_owner_cell = best_volume_owner
		_record_hit(best_volume_cell, best_volume_entry,
			_volume_entry_normal(best_volume, best_volume_entry, dir))
		last_pick_tier_3d = &"volume"
		last_pick_distance = best_volume_t
		return best_volume_cell
	if ground_cell != MISS:
		_record_hit(ground_cell, p_origin + dir * ground_t, Vector3.UP)
		last_pick_tier_3d = &"ground"
		last_pick_distance = ground_t
	else:
		_clear_hit()
	return ground_cell


## Records the winning tier's hit for socket picks to share.
func _record_hit(p_cell: Vector3i, p_position: Vector3, p_normal: Vector3,
		p_collider: Object = null) -> void:
	has_last_hit = true
	last_pick_cell = p_cell
	last_hit_cell = p_cell
	last_hit_position = p_position
	last_hit_normal = p_normal
	last_hit_collider = p_collider


## Clears the recorded hit (miss / unwired grid): socket picks must fall
## back to their own ray instead of consuming a stale hit.
func _clear_hit() -> void:
	has_last_hit = false
	last_volume_owner_cell = MISS
	last_ground_cell = MISS
	last_pick_cell = MISS
	last_hit_position = Vector3.INF
	last_hit_normal = Vector3.ZERO
	last_hit_cell = MISS
	last_hit_collider = null


## True when [param p_cell] is painted or lies within [constant GROUND_EXTENT_RING]
## cells of the painted x/z extent. A grid with nothing painted has no extent
## yet, so every ground cell is in range: the first tile can go anywhere.
## Last pick evidence for diagnostics and tests. `from_side` distinguishes a
## tall-column side hit; `ground_plane_cell` is the cell the plain-ground
## policy resolved instead of that side.
func get_last_pick_evidence() -> Dictionary:
	return {
		"screen": last_screen_pos,
		"ray_origin": last_ray_origin,
		"ray_dir": last_ray_dir,
		"picked": last_pick_cell,
		"march_cell": last_march_cell,
		"tier": last_pick_tier_3d,
		"hit_distance": last_pick_distance,
		"collision_mask": cursor_collision_mask,
		"from_side": last_march_from_side,
		"ground_plane_cell": last_ground_plane_cell,
		"plain_ground": plain_ground,
	}


func _in_ground_extent(p_cell: Vector3i) -> bool:
	if grid.get_cell_item(p_cell) != GridMap.INVALID_CELL_ITEM:
		return true
	var used: Array[Vector3i] = grid.get_used_cells()
	if used.is_empty():
		return true
	var min_x := used[0].x
	var max_x := used[0].x
	var min_z := used[0].z
	var max_z := used[0].z
	for cell in used:
		min_x = mini(min_x, cell.x)
		max_x = maxi(max_x, cell.x)
		min_z = mini(min_z, cell.z)
		max_z = maxi(max_z, cell.z)
	return p_cell.x >= min_x - GROUND_EXTENT_RING and p_cell.x <= max_x + GROUND_EXTENT_RING \
		and p_cell.z >= min_z - GROUND_EXTENT_RING and p_cell.z <= max_z + GROUND_EXTENT_RING


## Outward face normal of [param p_box] at a ray-entry point: the entry
## face whose normal most opposes [param p_dir] (entry faces satisfy
## normal·dir < 0; exact corner/edge entries resolve deterministically to
## the most-opposed face). Vector3.ZERO when the point matches no face.
func _volume_entry_normal(p_box: AABB, p_entry: Vector3, p_dir: Vector3) -> Vector3:
	var best := Vector3.ZERO
	var best_dot := 0.0
	var dists := PackedFloat32Array([
		p_entry.x - p_box.position.x, p_box.end.x - p_entry.x,
		p_entry.y - p_box.position.y, p_box.end.y - p_entry.y,
		p_entry.z - p_box.position.z, p_box.end.z - p_entry.z,
	])
	for index: int in range(_FACE_NORMALS.size()):
		if dists[index] < 0.0 or dists[index] > 0.002:
			continue
		var dot := _FACE_NORMALS[index].dot(p_dir)
		if dot < best_dot:
			best_dot = dot
			best = _FACE_NORMALS[index]
	return best


## Seed-plane ground crossing. No empty-cell rule here: cell callers apply
## it, point callers keep the raw crossing like the legacy plane.
func _plane_ground(
	p_origin: Vector3,
	p_dir: Vector3,
	p_grid_origin: Vector3,
	p_grid_normal: Vector3
) -> GroundCrossing:
	if absf(p_grid_normal.y) < 0.00001:
		return GroundCrossing.new()
	var t: float = (ground_plane_y - p_grid_origin.y) / p_grid_normal.y
	if t < 0.0:
		return GroundCrossing.new()
	var local_hit := p_grid_origin + p_grid_normal * t
	local_hit.y = ground_plane_y
	var candidate: Vector3i = grid.local_to_map(local_hit)
	var world_hit: Vector3 = grid.global_transform * local_hit
	return GroundCrossing.new(candidate, (world_hit - p_origin).dot(p_dir))


## Marches the ray through grid columns (Amanatides & Woo DDA in cell
## space) and returns the first surface crossing. Empty columns (null height) are skipped; past the camera far
## (or the step cap) the ray uses the seed plane when no surface was struck.
## Seeing a column after passing below ground must not erase a bare-ground hit.
## No empty-cell rule here: cell callers apply it, point callers keep the
## raw crossing like the legacy plane.
func _march_surface(
	p_origin: Vector3,
	p_dir: Vector3,
	p_world_to_grid: Transform3D,
	p_grid_origin: Vector3,
	p_grid_normal: Vector3
) -> GroundCrossing:
	var cell_size := grid.cell_size
	if cell_size.x <= 0.0 or cell_size.y <= 0.0 or cell_size.z <= 0.0:
		return GroundCrossing.new()
	var pos := Vector3(
		p_grid_origin.x / cell_size.x,
		p_grid_origin.y,
		p_grid_origin.z / cell_size.z)
	var d := Vector3(
		p_grid_normal.x / cell_size.x,
		p_grid_normal.y,
		p_grid_normal.z / cell_size.z)
	var xi := floori(pos.x)
	var zi := floori(pos.z)
	var step_x := 1 if d.x > 0.0 else -1
	var step_z := 1 if d.z > 0.0 else -1
	var t_delta_x := 1.0 / absf(d.x) if absf(d.x) >= 0.00001 else INF
	var t_delta_z := 1.0 / absf(d.z) if absf(d.z) >= 0.00001 else INF
	var frac_x := pos.x - float(xi)
	var frac_z := pos.z - float(zi)
	var t_max_x := INF
	var t_max_z := INF
	if absf(d.x) >= 0.00001:
		t_max_x = ((1.0 - frac_x) if step_x > 0 else frac_x) * t_delta_x
	if absf(d.z) >= 0.00001:
		t_max_z = ((1.0 - frac_z) if step_z > 0 else frac_z) * t_delta_z
	var t := 0.0
	var steps := 0
	while steps < SURFACE_MARCH_MAX_STEPS:
		var t_next: float = minf(t_max_x, t_max_z)
		var y_enter: float = p_grid_origin.y + p_grid_normal.y * t
		var y_exit: float = p_grid_origin.y + p_grid_normal.y * t_next
		var h_world: float = surface_height_source.call(Vector3i(xi, 0, zi))
		if is_finite(h_world):
			var h_local := _world_height_to_local(h_world, p_world_to_grid)
			var d_enter := y_enter - h_local
			var d_exit := y_exit - h_local
			if is_zero_approx(d_enter) or d_enter * d_exit <= 0.0:
				var tc := t
				if absf(p_grid_normal.y) >= 0.00001:
					tc = t + (h_local - y_enter) / p_grid_normal.y
				var local_hit: Vector3 = p_grid_origin + p_grid_normal * tc
				var map_hit := Vector3(
					local_hit.x, local_hit.y - SURFACE_CELL_EPSILON, local_hit.z)
				# The seed plane owns its row; epsilon must not turn it into row -1.
				if h_local == ground_plane_y:
					map_hit.y = ground_plane_y
				var candidate: Vector3i = grid.local_to_map(map_hit)
				var world_hit: Vector3 = grid.global_transform * local_hit
				var world_t: float = (world_hit - p_origin).dot(p_dir)
				if camera != null and world_t > camera.far:
					return GroundCrossing.new()
				last_march_cell = candidate
				last_march_from_side = false
				return GroundCrossing.new(candidate, world_t)
			# A ray that enters this column through a side face below its top
			# never crosses the top, so the crossing above misses it. The side it
			# struck is the surface: resolve this column at the entry point instead
			# of marching on to the ground behind it. The floor check keeps rays
			# that dip under the ground plane from reading a column's underside.
			if steps > 0 and d_enter < 0.0 \
					and y_enter - SURFACE_CELL_EPSILON >= ground_plane_y:
				var side_hit: Vector3 = p_grid_origin + p_grid_normal * t
				var side_cell := grid.local_to_map(Vector3(
					(float(xi) + 0.5) * cell_size.x,
					side_hit.y - SURFACE_CELL_EPSILON,
					(float(zi) + 0.5) * cell_size.z))
				var side_t: float = (grid.global_transform * side_hit - p_origin).dot(p_dir)
				if camera != null and side_t > camera.far:
					return GroundCrossing.new()
				last_march_cell = side_cell
				last_march_from_side = true
				if plain_ground:
					var plane := _plane_ground(p_origin, p_dir, p_grid_origin, p_grid_normal)
					last_ground_plane_cell = plane.cell
					return plane
				return GroundCrossing.new(side_cell, side_t)
		if t_max_x < t_max_z:
			xi += step_x
			t = t_max_x
			t_max_x += t_delta_x
		else:
			zi += step_z
			t = t_max_z
			t_max_z += t_delta_z
		steps += 1
	var plane := _plane_ground(p_origin, p_dir, p_grid_origin, p_grid_normal)
	if camera != null and plane.t > camera.far:
		return GroundCrossing.new()
	last_march_cell = plane.cell
	last_march_from_side = false
	last_ground_plane_cell = plane.cell
	return plane


## World-space surface height as a grid-local plane height. Supports the
## same providers as the placement surface authority (translation, Y
## rotation, uniform scale); pitch/roll are out of contract.
func _world_height_to_local(p_world_y: float, p_world_to_grid: Transform3D) -> float:
	var probe: Vector3 = p_world_to_grid * Vector3(0.0, p_world_y, 0.0)
	return probe.y


## Cell a volume hit maps to. Re-enters the box shrunk by [param
## p_entry_nudge] (past the pick growth, strictly inside the ungrown box):
## a [param p_owner] mount cell then answers the owner's mount cell outright
## (the mesh is the owner's regardless of which height the ray meets it
## at); without an owner ([constant MISS]), a hair past the core entry (clamped back
## inside) keeps the entry-side reading. Falls back to the legacy
## entry+nudge cell when the ray never reaches the shrunk box (a
## margin-only clip) or the box is too thin to shrink.
func _volume_hit_cell(p_origin: Vector3, p_dir: Vector3, p_volume: AABB,
		p_entry: Vector3, p_entry_nudge: float, p_owner: Vector3i,
		p_world_to_grid: Transform3D) -> Vector3i:
	var shrunk: AABB = p_volume.grow(-p_entry_nudge)
	if shrunk.size.x >= VOLUME_SHRINK_MIN_SIZE \
			and shrunk.size.y >= VOLUME_SHRINK_MIN_SIZE \
			and shrunk.size.z >= VOLUME_SHRINK_MIN_SIZE:
		var core_entry: Variant = PlacementObjectUtils.ray_aabb_entry(shrunk, p_origin, p_dir)
		if core_entry != null \
				and ((core_entry as Vector3) - p_origin).dot(p_dir) >= 0.0:
			if p_owner != MISS:
				return p_owner
			var inside: Vector3 = ((core_entry as Vector3) \
				+ p_dir * VOLUME_CORE_EPS).clamp(shrunk.position, shrunk.end)
			return grid.local_to_map(p_world_to_grid * inside)
	return grid.local_to_map(p_world_to_grid * (p_entry + p_dir * p_entry_nudge))


## Returns the world-space hit point of the ray through [param p_screen_pos]:
## the physics solid hit when the cursor ray strikes one first (wall/door/
## floor on [member cursor_collision_mask]), else the surface-height march
## when a source is wired (same crossing [method cell_from_ray] resolves),
## else the [member ground_plane_y] plane. Returns [constant INF] on a miss.
## Unlike the cell path this keeps no empty-cell rule, matching legacy.
## Smooth placement consumes this, so grid and smooth cursors share one ray.
func ray_intersection_point(p_screen_pos: Vector2) -> Vector3:
	if camera == null:
		return Vector3.INF

	var ray_origin: Vector3 = camera.project_ray_origin(p_screen_pos)
	var ray_normal: Vector3 = camera.project_ray_normal(p_screen_pos)

	var solid_hit: Dictionary = _physics_cursor_hit(ray_origin, ray_normal)
	if not solid_hit.is_empty():
		return solid_hit["position"]

	return _ground_point_no_physics(ray_origin, ray_normal)


## Cursor-tracking ground point for smooth previews: the surface crossing
## when the march resolves one, else the flat seed-plane crossing, so an
## off-grid or far-away aim still moves the ghost instead of freezing it at
## the last cell hit. The fallback clamps to the camera far plane along the
## ray — the clamped point reprojects to the same pixel, so the ghost stays
## exactly under the cursor. Returns [constant INF] only when the ray runs
## parallel to or away from the ground (true sky).
##
## NOTE: this intentionally does NOT take the physics tier: during a smooth
## drag the ghost must track the ground, not stick to walls it sweeps past.
## Single-shot cursor queries ([method ray_intersection_point],
## [method cell_from_ray]) do take the physics tier first.
func ray_ground_tracking_point(p_screen_pos: Vector2) -> Vector3:
	if camera == null:
		return Vector3.INF
	var ray_origin: Vector3 = camera.project_ray_origin(p_screen_pos)
	var ray_normal: Vector3 = camera.project_ray_normal(p_screen_pos)
	# Bypass ray_intersection_point's physics tier: tracking follows ground.
	var surface_hit := _ground_point_no_physics(ray_origin, ray_normal)
	if surface_hit != Vector3.INF:
		return surface_hit
	if absf(ray_normal.y) < 0.00001:
		return Vector3.INF
	var t: float = (ground_plane_y - ray_origin.y) / ray_normal.y
	if t < 0.0:
		return Vector3.INF
	if camera.far > 0.0 and t > camera.far:
		t = camera.far
	return ray_origin + ray_normal * t


## Ground crossing without the physics tier (march, else seed plane): the
## shared tail of [method ray_intersection_point] and
## [method ray_ground_tracking_point]. Tracking must ignore solids or a
## smooth drag sticks to every wall it sweeps past.
func _ground_point_no_physics(p_origin: Vector3, p_normal: Vector3) -> Vector3:
	if surface_height_source.is_valid() and grid != null:
		var world_to_grid: Transform3D = grid.global_transform.affine_inverse()
		var marched := _march_surface(
			p_origin, p_normal, world_to_grid,
			world_to_grid * p_origin, world_to_grid.basis * p_normal)
		if marched.cell != MISS:
			return p_origin + p_normal * marched.t
		# Off-grid: fall through to the seed plane so Smooth tracking
		# still follows the cursor instead of freezing at the last cell.
	if absf(p_normal.y) < 0.00001:
		return Vector3.INF
	var t: float = (ground_plane_y - p_origin.y) / p_normal.y
	if t < 0.0:
		return Vector3.INF
	return p_origin + p_normal * t


## Resolves a physics cursor hit (world space) to a grid cell: the cell
## containing the hit point when the grid owns it (stacked terrain), else
## the ground-row footprint under the hit (placed scene objects such as
## walls/doors live outside the GridMap). Returns [member MISS] when
## neither resolves. Pure grid math — no physics, safe to unit-test headless.
func cell_from_hit_point(p_hit_world: Vector3) -> Vector3i:
	if grid == null:
		return MISS
	var world_to_grid: Transform3D = grid.global_transform.affine_inverse()
	var local_hit: Vector3 = world_to_grid * p_hit_world
	var hit_cell: Vector3i = grid.local_to_map(local_hit)
	if grid.get_cell_item(hit_cell) != GridMap.INVALID_CELL_ITEM:
		return hit_cell
	var probe := Vector3(local_hit.x, ground_plane_y + grid.cell_size.y * 0.5, local_hit.z)
	var footprint: Vector3i = grid.local_to_map(probe)
	if grid.get_cell_item(footprint) != GridMap.INVALID_CELL_ITEM:
		return footprint
	return MISS


## Single physics pre-pass shared by cell and point resolution. Casts the
## cursor ray against [member cursor_collision_mask] (bodies only; areas and
## trigger volumes never block the cursor). Returns the intersect_ray hit or
## an empty Dictionary on miss/disabled/unavailable space state.
func _physics_cursor_hit(p_origin: Vector3, p_normal: Vector3) -> Dictionary:
	if cursor_collision_mask == 0 or grid == null or not grid.is_inside_tree():
		return {}
	var world: World3D = grid.get_world_3d()
	if world == null:
		return {}
	var space: PhysicsDirectSpaceState3D = world.direct_space_state
	if space == null:
		return {}
	var ray_length: float = camera.far if camera != null and camera.far > 0.0 else 1000.0
	var query := PhysicsRayQueryParameters3D.create(
		p_origin, p_origin + p_normal * ray_length, cursor_collision_mask)
	query.collide_with_areas = false
	query.collide_with_bodies = true
	var hit: Dictionary = space.intersect_ray(query)
	if not placement_relevance_filter.is_valid():
		return hit
	# Placement-irrelevant bodies (rocks, dressing, player) never win the
	# socket ray: skip past them so a wire-frame shell they overlap keeps
	# resolving to the grid content behind them. Bounded: whatever remains
	# past the cap falls through to the volume/ground tiers below.
	var skipped := 0
	var excluded: Array[RID] = []
	while not hit.is_empty() \
		and not bool(placement_relevance_filter.call(hit["collider"])) \
		and skipped < IRRELEVANT_SKIP_MAX:
		# exclude carries RIDs, not objects: the bodies-only query only
		# ever returns CollisionObject3D colliders. Assigned, not
		# appended: the getter returns a copy, so append() silently
		# drops the RID and the ray re-hits the same body.
		excluded.append((hit["collider"] as CollisionObject3D).get_rid())
		query.exclude = excluded
		hit = space.intersect_ray(query)
		skipped += 1
	if not hit.is_empty() \
		and not bool(placement_relevance_filter.call(hit["collider"])):
		return {}
	return hit
