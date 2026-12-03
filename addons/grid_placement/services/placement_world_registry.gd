## World-scoped authority for committed Grid Placement records.
##
## It owns only roots committed or deliberately rehydrated by Grid Placement.
## Environmental physics and arbitrary scene nodes remain validation inputs.
## GRID and SMOOTH records share this identity/conflict authority, while
## EDGE/FACE/socket records deliberately carry null cross-mode AABB evidence.
class_name PlacementWorldRegistry
extends RefCounted

## A copy of the committed records, taken by [method snapshot_state] so a
## multi-step operation can roll back through [method restore_state].
class Snapshot:
	extends RefCounted
	var records: Array[PlacementWorldRecord] = []
	var sockets: Array[SmoothSocketRegistry3D.Socket] = []


## A candidate generation built by [method _prepare_generation] before commit.
class _PreparedGeneration:
	extends RefCounted
	var records: Dictionary[StringName, PlacementWorldRecord] = {}
	var identity_lookup: Dictionary[int, StringName] = {}


## Projections registered for one record, kept so a failed batch unwinds.
class _ProjectionBatch:
	extends RefCounted
	var record: PlacementWorldRecord
	var projections: PlacementWorldProjections
	var names: Array[StringName]

	func _init(p_record: PlacementWorldRecord, p_projections: PlacementWorldProjections, p_names: Array[StringName]) -> void:
		record = p_record
		projections = p_projections
		names = p_names


## Pick-only generosity for 3D hover/click volumes, in world units per side.
## Thin faces (a 0.2m wall is ~14px at 10m) fall below any reasonable minimum
## pointer target without it. Applies to [method pick_box_3d] only — overlap
## certification ([method find_conflict_3d]) never sees grown boxes.
const PICK_MARGIN_3D := 0.15
## Owner cell of a pick volume with no GRID mount; the raycaster reads it as
## "no owner".
const NO_PICK_OWNER: Vector3i = GridCellRaycaster3D.MISS

## Socket identity and reservations outlive per-session services, like records.
var smooth_sockets_3d := SmoothSocketRegistry3D.new()

var _records: Dictionary[StringName, PlacementWorldRecord] = {}
## Runtime-root instance id -> placement id. This is the identity projection;
## it is kept separate from the save-facing record map so root lookup is O(1).
var _identity_lookup: Dictionary[int, StringName] = {}
var _generation: int = 0
var _removing: Dictionary[StringName, bool] = {}
## Dead-record sweeps run. Diagnostics + regression cover for hot loops:
## a bulk scan must prune once, not once per candidate.
var _prune_runs: int = 0

## Test and adapter seams. A projection adapter returns false to force the
## atomic registration/removal paths through their rollback branches.
var projection_registration_hook: Callable
## Optional compensating seam for adapters whose registration hook can mutate
## external state before rejecting. It is called in reverse order for every
## attempted projection when the registration transaction aborts.
var projection_registration_rollback_hook: Callable
var removal_failure_hook: Callable


## 3D cross-mode conflict policy: positive-volume AABB overlap conflicts;
## boundary-only contact is valid. Mount/socket records have null evidence and
## therefore do not claim physical overlap certification against SMOOTH yet.
func find_conflict_3d(p_world_aabb: AABB, p_exclude_root: Node3D = null) -> PlacementWorldRecord:
	_prune_dead_records()
	if not PlacementGeometryUtils.has_positive_volume(p_world_aabb):
		return null
	for record: PlacementWorldRecord in _records.values():
		if record.dimension != PlacementWorldRecord.Dimension.THREE_D:
			continue
		if p_exclude_root != null and record.root() == p_exclude_root:
			continue
		if record.occupancy_evidence is AABB and PlacementGeometryUtils.volume_intersects(
			p_world_aabb, record.occupancy_evidence as AABB):
			return record
	return null


## 2D cross-mode conflict policy: positive-area Rect2 overlap conflicts;
## boundary-only contact is valid. Preview nodes are never records.
## [param p_prune] sweeps dead records first (default); bulk scans pass
## false and call [method prune_dead_records] once up front instead.
func find_conflict_2d(p_world_rect: Rect2, p_exclude_root: Node2D = null, p_prune: bool = true) -> PlacementWorldRecord:
	if p_prune:
		_prune_dead_records()
	if not PlacementGeometryUtils.has_positive_area(p_world_rect):
		return null
	for record: PlacementWorldRecord in _records.values():
		if record.dimension != PlacementWorldRecord.Dimension.TWO_D:
			continue
		if p_exclude_root != null and record.root() == p_exclude_root:
			continue
		if record.occupancy_evidence is Rect2 \
			and PlacementGeometryUtils.area_intersects(p_world_rect, record.occupancy_evidence as Rect2):
			return record
	return null


## Registers a record and all supplied projections as one operation. No caller
## observes a world record if one of its projections is rejected.
func register(
	p_id: StringName,
	p_root: Node,
	p_entry: ScenePlacementEntry,
	p_dimension: int,
	p_coordinate_mode: int,
	p_mount_data: Dictionary,
	p_occupancy_evidence: Variant,
	p_transform: Variant = Transform3D.IDENTITY,
	p_projections: Variant = null,
	p_removal_callback: Callable = Callable(),
) -> PlacementWorldRecord:
	return register_with_projections(
		p_id,
		p_root,
		p_entry,
		p_dimension,
		p_coordinate_mode,
		p_mount_data,
		p_occupancy_evidence,
		p_projections,
		p_transform,
		p_removal_callback,
	)


## Registers a placement like [method register] and attaches per-service
## projection evidence ([param p_projections], keyed by projection name) in the
## same step. Returns the new record, or null when the id or root is already
## registered or the evidence does not fit the dimension.
func register_with_projections(
	p_id: StringName,
	p_root: Node,
	p_entry: ScenePlacementEntry,
	p_dimension: int,
	p_coordinate_mode: int,
	p_mount_data: Dictionary,
	p_occupancy_evidence: Variant,
	p_projections: Variant,
	p_transform: Variant = Transform3D.IDENTITY,
	p_removal_callback: Callable = Callable(),
) -> PlacementWorldRecord:
	var record := _prepare_record(
		p_id,
		p_root,
		p_entry,
		p_dimension,
		p_coordinate_mode,
		p_mount_data,
		p_occupancy_evidence,
		p_transform,
		p_removal_callback,
	)
	if record == null:
		return null
	_records[p_id] = record
	_identity_lookup[_root_key(p_root)] = p_id
	var bundle := PlacementWorldProjections.from_variant(p_projections)
	var registered_projection_names: Array[StringName] = []
	for projection_name: StringName in bundle.projection_keys():
		if not _register_projection(record, projection_name, bundle.get_projection(projection_name)):
			registered_projection_names.append(projection_name)
			_rollback_projection_registrations(
				record, bundle, registered_projection_names)
			_erase_record(p_id)
			return null
		registered_projection_names.append(projection_name)
	if not bind_generation_callback(p_id):
		_rollback_projection_registrations(
			record, bundle, registered_projection_names)
		_erase_record(p_id)
		return null
	return record


## The live record with placement instance id [param p_id], or null.
func get_record(p_id: StringName) -> PlacementWorldRecord:
	_prune_dead_records()
	return _records.get(p_id) as PlacementWorldRecord


## Single source of 3D pick volumes: occupancy evidence unioned with the
## root's live mesh bounds, grown by [constant PICK_MARGIN_3D]. Evidence
## covers the footprint cell while tall meshes rise above it; the union is
## what the cursor ray actually crosses. Socket mounts carry null evidence
## (they certify no physical overlap), so they resolve from mesh bounds
## alone. Empty (zero size) when the record offers neither. Pick-only:
## overlap queries must keep using the raw evidence. The grown top clamps
## to the mesh top: full-column evidence reaches a whole row above flat
## records (tiles), and top hits there would map picks to the row above
## the placed cell instead of home.
static func pick_box_3d(p_evidence: Variant, p_root: Node) -> AABB:
	var box := AABB()
	var has_box := false
	if p_evidence is AABB:
		box = p_evidence as AABB
		has_box = true
	var meshes := PlacementObjectUtils.world_mesh_bounds(p_root)
	var has_meshes := meshes.size.length() > 0.00001
	if has_meshes:
		box = box.merge(meshes) if has_box else meshes
		has_box = true
	if not has_box:
		return AABB()
	var grown := box.grow(PICK_MARGIN_3D)
	if has_meshes:
		var top := grown.end
		top.y = minf(top.y, meshes.end.y + PICK_MARGIN_3D)
		grown.end = top
	return grown


## World-space pick boxes of live 3D GRID/SMOOTH records, one
## [method pick_box_3d] per record. Records with neither evidence nor
## meshes are skipped.
func get_pick_volumes_3d() -> Array[AABB]:
	var volumes: Array[AABB] = []
	_collect_pick_volumes_3d(volumes, [])
	return volumes


## Owner mount cell per [method get_pick_volumes_3d] entry, same order:
## rays that reach a box's ungrown core resolve the owner's mount cell (a
## boundary-straddling host's jutting face aims the host, not the void
## column the jut spills into; a stacked overlay's tall mesh aims its
## mount, not a phantom row above it). Null per entry without a GRID
## mount cell (smooth records, unmounted) hold [constant NO_PICK_OWNER]:
## those keep the legacy entry-side reading.
func get_pick_volume_owners_3d() -> Array[Vector3i]:
	var owners: Array[Vector3i] = []
	_collect_pick_volumes_3d([], owners)
	return owners


## Single pass behind the volume/owner getters so the two arrays cannot
## skew: appends each live 3D record's [method pick_box_3d] to [param
## p_volumes] and its owner mount cell to [param p_owners].
func _collect_pick_volumes_3d(p_volumes: Array[AABB], p_owners: Array[Vector3i]) -> void:
	_prune_dead_records()
	for record: PlacementWorldRecord in _records.values():
		if record.dimension != PlacementWorldRecord.Dimension.THREE_D:
			continue
		var box := pick_box_3d(record.occupancy_evidence, record.root())
		if box.size.length() <= 0.00001:
			continue
		p_volumes.append(box)
		p_owners.append(_pick_owner_cell(record))


## GRID mount cell of [param p_record] for pick mapping, or [constant
## NO_PICK_OWNER] when the record has no GRID mount (smooth placement,
## empty/invalid mount data).
static func _pick_owner_cell(p_record: PlacementWorldRecord) -> Vector3i:
	if p_record.coordinate_mode != PlacementWorldRecord.CoordinateMode.GRID:
		return NO_PICK_OWNER
	# A 2D mount names a Vector2i host cell, which has no Vector3i owner to
	# report. Only the 3D path can answer this question.
	if p_record.dimension != PlacementWorldRecord.Dimension.THREE_D:
		return NO_PICK_OWNER
	if p_record.mount_data.is_empty() \
			or not PlacementMount.is_valid_dict(p_record.mount_data):
		return NO_PICK_OWNER
	return PlacementMount.from_dict(p_record.mount_data).cell


## Serialized-mount validator for [param p_dimension].
##
## Each known dimension reaches exactly its own validator, and anything else
## is refused: an unknown dimension used to fall through to [method
## PlacementMount.is_valid_dict], so a 3D-shaped mount with a garbage
## dimension read as valid. Note the enum orders [constant
## PlacementWorldRecord.Dimension.TWO_D] at 0, so an unset int dimension is
## indistinguishable from an explicit TWO_D and routes to the 2D validator
## with it — every constructor and register site passes an explicit literal,
## so that case is latent, not live, but the reader should not assume an
## absent dimension is safe.
static func _is_valid_mount_dict(p_mount: Variant, p_dimension: int) -> bool:
	if p_dimension == PlacementWorldRecord.Dimension.TWO_D:
		return PlacementMount2D.is_valid_dict(p_mount)
	if p_dimension == PlacementWorldRecord.Dimension.THREE_D:
		return PlacementMount.is_valid_dict(p_mount)
	return false


## First live 3D record whose PICK box overlaps [param p_world_aabb] with
## positive volume. Unlike [method find_conflict_3d] (the overlap
## authority), this tests [method pick_box_3d]: socket mounts participate
## via their mesh bounds, and overhanging mesh parts claim their own
## columns. Pick-only: never use for overlap certification.
func find_pick_record_3d(p_world_aabb: AABB) -> PlacementWorldRecord:
	_prune_dead_records()
	if not PlacementGeometryUtils.has_positive_volume(p_world_aabb):
		return null
	for record: PlacementWorldRecord in _records.values():
		if record.dimension != PlacementWorldRecord.Dimension.THREE_D:
			continue
		var box := pick_box_3d(record.occupancy_evidence, record.root())
		if box.size.length() > 0.00001 \
			and PlacementGeometryUtils.volume_intersects(p_world_aabb, box):
			return record
	return null


## Live 3D record whose PICK box the ray enters first, or null on a miss.
## The ray-hit record is the hover identity authority: a resolved cell column
## can overlap several grown boxes (a canopy overhang spills into neighbor
## columns), but only the box the pointer ray crosses is the aimed-at object
## Entry distance ties keep registry order; genuinely ambiguous.
## Pick-only: never use for overlap certification.
func find_nearest_pick_record_3d(p_origin: Vector3, p_dir: Vector3) -> PlacementWorldRecord:
	_prune_dead_records()
	if p_dir.length() < 0.00001:
		return null
	var dir := p_dir.normalized()
	var best: PlacementWorldRecord = null
	var best_t := INF
	for record: PlacementWorldRecord in _records.values():
		if record.dimension != PlacementWorldRecord.Dimension.THREE_D:
			continue
		var box := pick_box_3d(record.occupancy_evidence, record.root())
		if box.size.length() <= 0.00001:
			continue
		# Broad phase: the grown pick box culls records the ray cannot touch.
		if PlacementObjectUtils.ray_aabb_entry(box, p_origin, dir) == null:
			continue
		var t := _ray_hit_distance_3d(record, p_origin, dir, box)
		if t < 0.0 or t >= best_t:
			continue
		best_t = t
		best = record
	return best


## Narrow phase for [method find_nearest_pick_record_3d]: distance along the
## ray to the first thing of [param p_record] it actually touches, or INF.
## With meshes, that is a mesh triangle or the footprint evidence (top
## clamped to the mesh top, so a flat tile's full-column evidence does not
## claim the air above it); the pick margin is broad phase only, so margin
## air around a mesh picks nothing. A record without meshes keeps
## the grown box, which is all it has.
static func _ray_hit_distance_3d(p_record: PlacementWorldRecord, p_origin: Vector3, p_dir: Vector3, p_box: AABB) -> float:
	var root := p_record.root()
	var meshes := PlacementObjectUtils.world_mesh_bounds(root)
	if meshes.size.length() <= 0.00001:
		var entry := PlacementObjectUtils.ray_aabb_entry(p_box, p_origin, p_dir)
		return INF if entry == null else (entry - p_origin).dot(p_dir)
	var best := PlacementObjectUtils.ray_mesh_distance(root, p_origin, p_dir)
	if p_record.occupancy_evidence is AABB:
		var evidence := p_record.occupancy_evidence as AABB
		var top := evidence.end
		top.y = minf(top.y, meshes.end.y)
		evidence.end = top
		if evidence.size.y > 0.0:
			var entry := PlacementObjectUtils.ray_aabb_entry(evidence, p_origin, p_dir)
			if entry != null:
				best = minf(best, (entry - p_origin).dot(p_dir))
	return best


## Diagnostic tier label for a pick: which evidence a ray actually engages on
## [param p_record], decided in the same order as [method _ray_hit_distance_3d].
## - mesh_triangle: a mesh triangle is the nearest solid thing.
## - evidence_aabb: the footprint evidence wins (or ties a triangle). On a
##   mesh-less record this is the ungrown core, so a core hit never reads as
##   a margin pick.
## - pick_margin: only the grown pick shell is entered, on a record with no
##   meshes. This picks: a mesh-less record has no narrow phase, so its grown
##   box is all it has.
## - mesh_bounds: the grown box is entered but the narrow phase misses on a
##   meshed record — mesh-derived bounds or margin air, broad phase only, so
##   it picks nothing. Distinct from no_hit so the trace can say the ray was
##   inside the bounds rather than nowhere near the record.
## - no_hit: the grown box is not entered at all.
## - no_record: null record, dead root, or degenerate ray.
## Diagnostic-only: the commit path does not call this (it uses the record
## the narrow phase already chose). Failure output uses it to name the kind
## instead of re-deriving it from private fields.
static func classify_pick_3d(p_record: PlacementWorldRecord, p_origin: Vector3, p_dir: Vector3) -> StringName:
	if p_record == null:
		return &"no_record"
	var root := p_record.root()
	if root == null or not is_instance_valid(root):
		return &"no_record"
	if p_dir.length() < 0.00001:
		return &"no_hit"
	var dir := p_dir.normalized()
	var meshes := PlacementObjectUtils.world_mesh_bounds(root)
	var has_meshes := meshes.size.length() > 0.00001
	var t_mesh := INF
	if has_meshes:
		t_mesh = PlacementObjectUtils.ray_mesh_distance(root, p_origin, dir)
	var t_evidence := INF
	if p_record.occupancy_evidence is AABB:
		var evidence := p_record.occupancy_evidence as AABB
		if has_meshes:
			var top := evidence.end
			top.y = minf(top.y, meshes.end.y)
			evidence.end = top
		if evidence.size.y > 0.0:
			var entry: Variant = PlacementObjectUtils.ray_aabb_entry(evidence, p_origin, dir)
			if entry != null:
				t_evidence = (entry - p_origin).dot(dir)
	if t_mesh <= t_evidence and t_mesh < INF:
		return &"mesh_triangle"
	if t_evidence < INF:
		return &"evidence_aabb"
	var box := pick_box_3d(p_record.occupancy_evidence, root)
	if box.size.length() <= 0.00001:
		return &"no_hit"
	if PlacementObjectUtils.ray_aabb_entry(box, p_origin, dir) == null:
		return &"no_hit"
	if has_meshes:
		return &"mesh_bounds"
	return &"pick_margin"


## Near-to-far ranking of every live 3D record whose grown pick box the ray
## enters, as typed [PlacementPickCandidate] rows (record id, narrow-phase
## kind, narrow hit distance, broad-phase entry distance). Hits sort before
## misses; hits sort by narrow distance, misses by box entry.
## Diagnostic-only: the commit path keeps its single-winner loop. Failure
## output uses this to name the winner and the rejected alternatives with
## exact numbers instead of re-deriving them from private fields; call
## [method PlacementPickCandidate.to_dict] at the evidence boundary.
func rank_pick_candidates_3d(p_origin: Vector3, p_dir: Vector3) -> Array[PlacementPickCandidate]:
	var ranked: Array[PlacementPickCandidate] = []
	if p_dir.length() < 0.00001:
		return ranked
	var dir := p_dir.normalized()
	_prune_dead_records()
	for record: PlacementWorldRecord in _records.values():
		if record.dimension != PlacementWorldRecord.Dimension.THREE_D:
			continue
		var box := pick_box_3d(record.occupancy_evidence, record.root())
		if box.size.length() <= 0.00001:
			continue
		var entry: Variant = PlacementObjectUtils.ray_aabb_entry(box, p_origin, dir)
		if entry == null:
			continue
		var entry_t: float = (entry - p_origin).dot(dir)
		if entry_t < 0.0:
			continue
		var narrow := _ray_hit_distance_3d(record, p_origin, dir, box)
		ranked.append(PlacementPickCandidate.new(
			str(record.placement_instance_id),
			classify_pick_3d(record, p_origin, dir),
			narrow if narrow < INF else PlacementPickCandidate.NARROW_MISS,
			entry_t,
			box,
			record.occupancy_evidence,
			PlacementObjectUtils.world_mesh_bounds(record.root()),
		))
	ranked.sort_custom(func(a: PlacementPickCandidate, b: PlacementPickCandidate) -> bool:
		if a.has_hit() != b.has_hit():
			return a.has_hit()
		if not a.has_hit():
			return a.entry_distance < b.entry_distance
		return a.hit_distance < b.hit_distance)
	return ranked

## Hover identity for a resolved cell column: the record the pointer ray hit
## when [param p_use_ray] carries a live ray, else the column overlap
## fallback. The ray hit must also overlap the column, so a ray that predates
## the cell (keyboard nav, teleport) degrades to column resolution instead of
## answering from a stale pointer. Pick-only: never use for overlap
## certification.
func resolve_hover_record_3d(p_column: AABB, p_ray_origin: Vector3, p_ray_dir: Vector3, p_use_ray: bool) -> PlacementWorldRecord:
	if p_use_ray:
		var hit := find_ray_hit_record_3d(p_column, p_ray_origin, p_ray_dir)
		if hit != null:
			return hit
	return find_pick_record_3d(p_column)


## Live 3D record the ray enters first whose PICK box also overlaps
## [param p_column] with positive volume, or null on a miss or when the hit
## leaves the column (a ray that predates the cell). Extracted from
## [method resolve_hover_record_3d] so aimed-cell resolution shares the exact
## ray-hit gate instead of duplicating it.
func find_ray_hit_record_3d(p_column: AABB, p_ray_origin: Vector3, p_ray_dir: Vector3) -> PlacementWorldRecord:
	var hit := find_nearest_pick_record_3d(p_ray_origin, p_ray_dir)
	if hit == null:
		return null
	var box := pick_box_3d(hit.occupancy_evidence, hit.root())
	if PlacementGeometryUtils.volume_intersects(p_column, box):
		return hit
	return null


## Aimed-cell identity for hover/acquire: the ray hit wins when usable,
## else the aimed column's own GRID mount (topmost), else a cell-less
## (smooth/unmounted) record overlapping the column. A GRID record mounted
## in another column never answers: without a pointer ray the aimed column
## is the whole aiming signal, so acting on a merely bleeding neighbor
## would demolish/grab the wrong object. Pick-only: never use for overlap
## certification.
func resolve_aimed_record_3d(p_cell: Vector3i, p_column: AABB, p_ray_origin: Vector3, p_ray_dir: Vector3, p_use_ray: bool) -> PlacementWorldRecord:
	if p_use_ray:
		var hit := find_ray_hit_record_3d(p_column, p_ray_origin, p_ray_dir)
		if hit != null:
			return hit
	var exact := find_column_mount_record_3d(p_cell)
	if exact != null:
		return exact
	return find_unmounted_pick_record_3d(p_column)


## Topmost live 3D GRID record mounted in [param p_cell]'s column (x/z
## match, any row, any socket kind: cell, edge, face, corner, top). The
## aiming unit is the full-height column, so an elevated cursor still grabs
## the ground object below it. Box-top order peels stacks from the top so
## a demolish never targets a load-bearing floor while its roofs stand;
## ties (including box-less records) keep registry order. Null when nothing
## is mounted in the column.
func find_column_mount_record_3d(p_cell: Vector3i) -> PlacementWorldRecord:
	_prune_dead_records()
	var best: PlacementWorldRecord = null
	var best_top := -INF
	for record: PlacementWorldRecord in _records.values():
		if record.dimension != PlacementWorldRecord.Dimension.THREE_D:
			continue
		var owned := _pick_owner_cell(record)
		if owned == NO_PICK_OWNER:
			continue
		if owned.x != p_cell.x or owned.z != p_cell.z:
			continue
		var top := -INF
		var box := pick_box_3d(record.occupancy_evidence, record.root())
		if box.size.length() > 0.00001:
			top = box.end.y
		if best == null or top > best_top:
			best = record
			best_top = top
	return best


## True when a live 3D record's GRID mount cell is exactly [param p_cell].
## Per-cell, unlike [method find_column_mount_record_3d] (same x/z, any y).
func has_mount_at_3d(p_cell: Vector3i) -> bool:
	_prune_dead_records()
	for record: PlacementWorldRecord in _records.values():
		if record.dimension != PlacementWorldRecord.Dimension.THREE_D:
			continue
		if _pick_owner_cell(record) == p_cell:
			return true
	return false


## First live 3D record with NO grid mount cell (smooth placement, legacy
## unmounted) whose PICK box overlaps [param p_world_aabb] with positive
## volume. Keeps cell-less records reachable by column aiming after the
## aimed-cell step claimed every GRID mount. Pick-only: never use for
## overlap certification.
func find_unmounted_pick_record_3d(p_world_aabb: AABB) -> PlacementWorldRecord:
	_prune_dead_records()
	if not PlacementGeometryUtils.has_positive_volume(p_world_aabb):
		return null
	for record: PlacementWorldRecord in _records.values():
		if record.dimension != PlacementWorldRecord.Dimension.THREE_D:
			continue
		if _pick_owner_cell(record) != NO_PICK_OWNER:
			continue
		var box := pick_box_3d(record.occupancy_evidence, record.root())
		if box.size.length() > 0.00001 \
			and PlacementGeometryUtils.volume_intersects(p_world_aabb, box):
			return record
	return null


## The live record whose placed root is [param p_root], or null.
func get_record_for_root(p_root: Node) -> PlacementWorldRecord:
	if not is_instance_valid(p_root):
		return null
	var id: StringName = _identity_lookup.get(_root_key(p_root), &"") as StringName
	if id.is_empty():
		return null
	return get_record(id)


## Every live placed root that is a Node3D.
func get_roots() -> Array[Node3D]:
	_prune_dead_records()
	var roots: Array[Node3D] = []
	for record: PlacementWorldRecord in _records.values():
		var root := record.root() as Node3D
		if root != null:
			roots.append(root)
	return roots


## Returns live 2D roots without narrowing the neutral registry to Node3D.
func get_roots_2d() -> Array[Node2D]:
	_prune_dead_records()
	var roots: Array[Node2D] = []
	for record: PlacementWorldRecord in _records.values():
		var root := record.root() as Node2D
		if root != null and record.dimension == PlacementWorldRecord.Dimension.TWO_D:
			roots.append(root)
	return roots


## Save data for [param p_root]'s record: its record save data, mount
## dictionary, and entry. Empty when the root is not registered.
func get_save_metadata_for_root(p_root: Node3D) -> Dictionary:
	var record := get_record_for_root(p_root)
	if record == null:
		return {}
	return {
		"record": record.to_save_data(),
		"mount": record.mount_data.duplicate(true),
		"entry": record.scene_entry,
	}


## Removes a record. Records with an owning projection callback use the full
## cleanup transaction; callback-free records are the dimension-neutral
## registry seam used by tests and adapters that own no external projection.
## Generation is checked when supplied, so an old tree-exit callback cannot
## remove a replacement with the same stable ID.
func unregister(p_id: StringName, p_generation: int = -1) -> bool:
	var record := _records.get(p_id) as PlacementWorldRecord
	if record == null or (p_generation >= 0 and record.generation != p_generation):
		return false
	if record.removal_callback.is_valid() and not _removing.has(p_id):
		return _remove_record_transaction(record)
	return _unregister_record(record)


## Runs a projection cleanup callback before removing the identity/world record.
## If either callback or the injected failure seam rejects, the caller's
## projection restore callback is invoked and the world record remains present.
## The projection ledger is restored as well, so a retry sees the same complete
## record even when the adapter failed after partially removing its state. A
## failed compensating callback keeps the record authoritative and reports a
## hard error rather than committing a partial removal.
##
## When [param p_force] is true the root is already dead (tree-exit
## bookkeeping): the removal hook is not consulted, nothing rolls back, and
## the record is always dropped so it cannot point at a freed object. A
## projection callback that still reports failure in that mode is an adapter
## bug and is reported as one.
func remove_transaction(
	p_id: StringName,
	p_remove_projections: Callable,
	p_restore_projections: Callable = Callable(),
	p_generation: int = -1,
	p_force: bool = false,
) -> bool:
	var record := _records.get(p_id) as PlacementWorldRecord
	if record == null or (p_generation >= 0 and record.generation != p_generation):
		return false
	if p_remove_projections.is_valid() and not p_restore_projections.is_valid():
		PlacementLogger.error("PlacementWorldRegistry: removal requires a projection rollback callback.")
		return false
	if not p_force and smooth_sockets_3d.has_occupied_sockets(String(p_id)):
		return false
	var projection_snapshot := record.projections.duplicate()
	var socket_snapshot := smooth_sockets_3d.snapshot_state()
	var removed := true
	if p_remove_projections.is_valid():
		removed = bool(p_remove_projections.call(record))
	if p_force:
		if not removed:
			PlacementLogger.error(
				"PlacementWorldRegistry: forced removal of record %s failed "
				+ "in its projection callback; dropping the world record anyway."
				% record.placement_instance_id)
		_unregister_record(record)
		return true
	if not removed or _removal_hook_rejects(record):
		smooth_sockets_3d.restore_state(socket_snapshot)
		return _rollback_removal(record, projection_snapshot, p_restore_projections)
	if not _unregister_record(record):
		smooth_sockets_3d.restore_state(socket_snapshot)
		return _rollback_removal(record, projection_snapshot, p_restore_projections)
	return true


## Lets the owning projection service perform the complete removal. The
## callback is generation-bound and is also used by tree-exit cleanup.
func remove_root(p_root: Node) -> bool:
	var record := get_record_for_root(p_root)
	if record == null:
		return false
	return _remove_record_transaction(record)


func _remove_record_transaction(p_record: PlacementWorldRecord, p_force: bool = false) -> bool:
	if p_record == null or not _records.has(p_record.placement_instance_id) \
		or _removing.has(p_record.placement_instance_id):
		return false
	if (_records[p_record.placement_instance_id] as PlacementWorldRecord) != p_record:
		return false
	var record := p_record
	var id := record.placement_instance_id
	_removing[id] = true
	var result := true
	if record.removal_callback.is_valid():
		var callback_result: Variant = record.removal_callback.call(record, p_force)
		result = callback_result == null or bool(callback_result)
	if p_force:
		# Tree-exit bookkeeping is never vetoed: the root is already dead,
		# so refusing would strand a record pointing at a freed object. The
		# callback above still ran, so an adapter that honors the flag has
		# already dropped its projection.
		result = true
	if result and _records.has(id):
		result = unregister(id, record.generation)
	_removing.erase(id)
	return result


## Binds the single callback for the current generation. The callback itself is
## supplied at registration time by the projection owner.
func bind_generation_callback(p_id: StringName) -> bool:
	var record := _records.get(p_id) as PlacementWorldRecord
	return _bind_generation_callback(record) if record != null else false


## Prepares a complete generation without touching the currently committed
## maps. This is the registry half of the restore transaction: callbacks are
## connected to the candidate generation first, then swapped in one commit.
func _prepare_generation(
	p_sources: Array,
	p_register_projections: bool,
	p_generation: int,
) -> _PreparedGeneration:
	var prepared := _PreparedGeneration.new()
	var next_records := prepared.records
	var next_identity_lookup := prepared.identity_lookup
	var replaced_callbacks: Array[PlacementWorldRecord] = []
	var registered_projection_batches: Array[_ProjectionBatch] = []
	for source_variant: Variant in p_sources:
		var source := source_variant as PlacementWorldRecord
		if source == null:
			_rollback_projection_batches(registered_projection_batches)
			return null
		var record := source.clone_for_generation(p_generation)
		var root := record.root()
		if next_records.has(record.placement_instance_id) \
			or root == null \
			or next_identity_lookup.has(_root_key(root)):
			_rollback_projection_batches(registered_projection_batches)
			return null
		var projections := record.projections.duplicate()
		record.projections.clear()
		next_records[record.placement_instance_id] = record
		next_identity_lookup[_root_key(root)] = record.placement_instance_id
		var registered_projection_names: Array[StringName] = []
		for projection_name: StringName in projections.projection_keys():
			if projection_name == &"generation_callback":
				continue
			if p_register_projections:
				if not _register_projection(record, projection_name, projections.get_projection(projection_name)):
					registered_projection_names.append(projection_name)
					_rollback_projection_registrations(record, projections, registered_projection_names)
					_rollback_projection_batches(registered_projection_batches)
					return null
				registered_projection_names.append(projection_name)
			else:
				record.projections.set_projection(projection_name, projections.get_projection(projection_name))
		if p_register_projections:
			registered_projection_batches.append(
				_ProjectionBatch.new(record, projections, registered_projection_names))
	for record: PlacementWorldRecord in next_records.values():
		var current_id: StringName = _identity_lookup.get(_root_key(record.root()), &"") as StringName
		var current := _records.get(current_id) as PlacementWorldRecord
		if current != null and current.exit_callback.is_valid() \
			and record.root().tree_exiting.is_connected(current.exit_callback):
			record.root().tree_exiting.disconnect(current.exit_callback)
			replaced_callbacks.append(current)
		if not _bind_generation_callback(record):
			_disconnect_generation_callbacks(next_records.values())
			for old_record: PlacementWorldRecord in replaced_callbacks:
				_bind_generation_callback(old_record)
			_rollback_projection_batches(registered_projection_batches)
			return null
	return prepared


func _replace_records(p_records: Array, p_register_projections: bool) -> bool:
	if not validate_record_batch(p_records):
		return false
	var next_generation := _generation + 1
	var prepared := _prepare_generation(
		p_records, p_register_projections, next_generation)
	if prepared == null:
		return false
	_disconnect_generation_callbacks(_records.values())
	_records = prepared.records
	_identity_lookup = prepared.identity_lookup
	_generation = next_generation
	return true


## Atomically replaces the world identity/projection generation. This is the
## registry half of the larger 3D restore transaction.
func replace_records(p_records: Array) -> bool:
	return _replace_records(p_records, true)


## True when [param p_records] are well-formed and consistent with each other:
## valid ids, no duplicate ids or roots, and no overlapping occupancy within
## the batch. Live records are not consulted.
func validate_record_batch(p_records: Array) -> bool:
	var ids: Dictionary = {}
	var roots: Dictionary = {}
	var seen_records: Array[PlacementWorldRecord] = []
	for candidate: Variant in p_records:
		var record := candidate as PlacementWorldRecord
		if record == null or not SceneEntryInstance.is_valid_placement_instance_id(
			record.placement_instance_id) or not _valid_record_shape(record):
			return false
		if ids.has(record.placement_instance_id):
			return false
		ids[record.placement_instance_id] = true
		var root := record.root()
		var root_key := _root_key(root)
		if root_key == 0 or roots.has(root_key):
			return false
		roots[root_key] = true
		for previous: PlacementWorldRecord in seen_records:
			if record.dimension != previous.dimension:
				continue
			if record.dimension == PlacementWorldRecord.Dimension.THREE_D \
				and record.occupancy_evidence is AABB \
				and previous.occupancy_evidence is AABB \
				and PlacementGeometryUtils.volume_intersects(
					record.occupancy_evidence as AABB, previous.occupancy_evidence as AABB):
				return false
			if record.dimension == PlacementWorldRecord.Dimension.TWO_D \
				and record.occupancy_evidence is Rect2 \
				and previous.occupancy_evidence is Rect2 \
				and PlacementGeometryUtils.area_intersects(
					record.occupancy_evidence as Rect2, previous.occupancy_evidence as Rect2):
				return false
		seen_records.append(record)
	return true


## Save-boundary validation. Missing IDs are legacy data and receive a fresh
## stable ID during staging; present empty/malformed IDs are rejected before
## any committed root or projection is changed.
static func validate_saved_states(p_states: Array) -> bool:
	var ids: Dictionary = {}
	for raw_state: Variant in p_states:
		if not raw_state is Dictionary:
			return false
		var state := raw_state as Dictionary
		if not state.has(SceneEntryInstance.Names.INSTANCE_NAME) \
			or not state.has(SceneEntryInstance.Names.TRANSFORM) \
			or not state.has(SceneEntryInstance.Names.ENTRY):
			return false
		# Read the mount as a Variant and only type it AFTER the gate below has
		# passed. Casting here threw "Invalid cast: could not convert value to
		# 'Dictionary'" on a save whose MOUNT is not a Dictionary, so a corrupt
		# save crashed the load instead of being refused -- the opposite of the
		# contract documented above this function.
		var raw_top_level_mount: Variant = state.get(SceneEntryInstance.Names.MOUNT, {})
		var transform := str_to_var(str(state[SceneEntryInstance.Names.TRANSFORM]))
		if not transform is Transform3D and not transform is Transform2D:
			return false
		if not transform.is_finite():
			return false
		# The saved transform is what tells a 2D state from a 3D one, and it is
		# a required key, so the mount gate can dispatch on it instead of
		# guessing. A state whose transform and mount disagree still fails:
		# a 2D mount under a 3D transform routes to the 3D validator and is
		# refused, which is the fail-closed outcome.
		var state_dimension := PlacementWorldRecord.Dimension.TWO_D \
			if transform is Transform2D else PlacementWorldRecord.Dimension.THREE_D
		if state.has(SceneEntryInstance.Names.MOUNT) \
				and not _is_valid_mount_dict(raw_top_level_mount, state_dimension):
			return false
		# Reached only when the gate accepted the value, so this cast cannot
		# throw. A 2D/3D mount that the gate accepted is necessarily a dict.
		var top_level_mount := raw_top_level_mount as Dictionary
		var world_data: Dictionary = {}
		if state.has(SceneEntryInstance.Names.WORLD_RECORD):
			var raw_world_data: Variant = state[SceneEntryInstance.Names.WORLD_RECORD]
			if not raw_world_data is Dictionary or not _valid_saved_world_data(raw_world_data as Dictionary):
				return false
			world_data = raw_world_data as Dictionary
			if state.has(SceneEntryInstance.Names.MOUNT) and world_data.has(SceneEntryInstance.Names.MOUNT) \
					and not _mount_data_matches(
						top_level_mount, world_data[SceneEntryInstance.Names.MOUNT] as Dictionary, state_dimension):
				return false
		var effective_id: StringName = &""
		if state.has(SceneEntryInstance.Names.PLACEMENT_INSTANCE_ID):
			var raw_id: Variant = state[SceneEntryInstance.Names.PLACEMENT_INSTANCE_ID]
			if not SceneEntryInstance.is_valid_placement_instance_id(raw_id):
				return false
			effective_id = StringName(str(raw_id))
		if world_data.has(SceneEntryInstance.Names.PLACEMENT_INSTANCE_ID):
			var world_id := StringName(str(world_data[SceneEntryInstance.Names.PLACEMENT_INSTANCE_ID]))
			if not SceneEntryInstance.is_valid_placement_instance_id(world_id):
				return false
			if not effective_id.is_empty() and effective_id != world_id:
				return false
			effective_id = world_id
		if not effective_id.is_empty():
			if ids.has(effective_id):
				return false
			ids[effective_id] = true
	return true


## Copies the registry for [method restore_state], so a multi-step operation
## can roll back.
func snapshot_state() -> Snapshot:
	var snapshot := Snapshot.new()
	snapshot.records.assign(_records.values())
	snapshot.sockets = smooth_sockets_3d.snapshot_state()
	return snapshot


## Restores a previous projection snapshot under a fresh generation so stale
## callbacks from the failed transaction cannot target the restored records.
func restore_state(p_snapshot: Snapshot) -> bool:
	if p_snapshot == null:
		return false
	if not _replace_records(p_snapshot.records, false):
		return false
	return smooth_sockets_3d.restore_state(p_snapshot.sockets)


## Drops every record without calling removal callbacks, and advances the
## generation. For level teardown.
func clear() -> void:
	smooth_sockets_3d.clear()
	_generation += 1
	_clear_records()


## Counter that advances on every clear and restore, so stale callbacks can
## tell their records are gone.
func generation() -> int:
	return _generation


## Number of live records.
func size() -> int:
	_prune_dead_records()
	return _records.size()


## Number of projections attached to record [param p_id] (0 when absent).
func projection_count(p_id: StringName) -> int:
	var record := _records.get(p_id) as PlacementWorldRecord
	return record.projections.projection_count() if record != null else 0
## Returns the registered projection evidence, or null when the record/projection is absent.
# @leaky-allowlist: projection evidence payloads are opaque Variants by registry contract
func get_projection(p_id: StringName, p_projection: StringName) -> Variant:
	var record := _records.get(p_id) as PlacementWorldRecord
	return record.projections.get_projection(p_projection) if record != null else null


## Moves [param p_root]'s record to a new transform and occupancy (and
## optionally projection evidence and mount data) after a move or rotate.
## Returns false and changes nothing when the root is not registered or the
## evidence does not fit.
func update_root(
	p_root: Node,
	p_transform: Variant,
	p_occupancy_evidence: Variant,
	p_projection_evidence: Variant = null,
	p_mount_data: Dictionary = {},
) -> bool:
	var record := get_record_for_root(p_root)
	if record == null or not _valid_dimension_adapter(
		record.root(), record.dimension, record.coordinate_mode, p_occupancy_evidence):
		return false
	if not p_mount_data.is_empty() and not _is_valid_mount_dict(p_mount_data, record.dimension):
		return false
	if record.dimension == PlacementWorldRecord.Dimension.THREE_D \
		and p_occupancy_evidence is AABB:
		var conflict := find_conflict_3d(p_occupancy_evidence as AABB, p_root as Node3D)
		if conflict != null:
			return false
	if record.dimension == PlacementWorldRecord.Dimension.TWO_D \
		and p_occupancy_evidence is Rect2:
		var conflict_2d := find_conflict_2d(p_occupancy_evidence as Rect2, p_root as Node2D)
		if conflict_2d != null:
			return false
	if not _valid_transform_for_dimension(p_transform, record.dimension):
		return false
	if smooth_sockets_3d.has_occupied_sockets(String(record.placement_instance_id)):
		return false
	record.transform = p_transform
	record.orientation = p_transform.basis if p_transform is Transform3D else p_transform
	record.occupancy_evidence = p_occupancy_evidence
	if p_projection_evidence is Dictionary or p_projection_evidence is PlacementWorldProjections:
		var projection_data := PlacementWorldProjections.from_variant(p_projection_evidence)
		var has_named_projection := false
		for projection_name: StringName in [
			&"grid_occupancy", &"smooth_occupancy", &"mount_socket",
			&"edge_socket", &"face_socket", &"top_socket", &"corner_socket",
			&"mount_provider_faces",
			&"identity_lookup", &"smooth_consumed", &"smooth_sockets",
			&"surface_socket",
		]:
			if projection_data.has_projection(projection_name):
				has_named_projection = true
				break
		if has_named_projection:
			for projection_name: StringName in projection_data.projection_keys():
				if projection_name == &"generation_callback":
					continue
				record.projections.set_projection(projection_name, projection_data.get_projection(projection_name))
	if not p_mount_data.is_empty():
		record.mount_data = p_mount_data.duplicate(true)
		record.mount_classification = StringName(str(record.mount_data.get("type", "")))
	record.mount_target_evidence = record.mount_data.duplicate(true)
	return true


func _prepare_record(
	p_id: StringName,
	p_root: Node,
	p_entry: ScenePlacementEntry,
	p_dimension: int,
	p_coordinate_mode: int,
	p_mount_data: Dictionary,
	p_occupancy_evidence: Variant,
	p_transform: Variant,
	p_removal_callback: Callable,
) -> PlacementWorldRecord:
	if not SceneEntryInstance.is_valid_placement_instance_id(p_id) \
		or not is_instance_valid(p_root):
		return null
	if not _is_valid_mount_dict(p_mount_data, p_dimension):
		return null
	_prune_dead_records()
	if _records.has(p_id) or _identity_lookup.has(_root_key(p_root)):
		return null
	if not _valid_dimension_adapter(p_root, p_dimension, p_coordinate_mode, p_occupancy_evidence):
		return null
	if p_dimension == PlacementWorldRecord.Dimension.THREE_D and p_occupancy_evidence is AABB:
		if find_conflict_3d(p_occupancy_evidence as AABB) != null:
			return null
	if p_dimension == PlacementWorldRecord.Dimension.TWO_D and p_occupancy_evidence is Rect2:
		if find_conflict_2d(p_occupancy_evidence as Rect2) != null:
			return null
	var transform := p_transform
	if p_root is Node3D and transform is Transform3D \
		and transform == Transform3D.IDENTITY:
		transform = (p_root as Node3D).global_transform
	elif p_root is Node2D and transform is Transform2D \
		and transform == Transform2D.IDENTITY:
		transform = (p_root as Node2D).global_transform
	if not _valid_transform_for_dimension(transform, p_dimension):
		return null
	return PlacementWorldRecord.new(
		p_id,
		p_root,
		p_entry,
		p_dimension,
		p_coordinate_mode,
		p_mount_data,
		p_occupancy_evidence,
		_generation,
		transform,
		PlacementWorldProjections.empty(),
		p_removal_callback,
	)


func _register_projection(record: PlacementWorldRecord, p_name: StringName, p_evidence: Variant) -> bool:
	if p_name.is_empty() or record.projections.has_projection(p_name):
		return false
	if projection_registration_hook.is_valid() and not bool(
		projection_registration_hook.call(record, p_name, p_evidence)):
		return false
	record.projections.set_projection(p_name, p_evidence)
	return true


func _rollback_projection_registrations(
	p_record: PlacementWorldRecord,
	p_projections: PlacementWorldProjections,
	p_names: Array[StringName],
) -> void:
	if not projection_registration_rollback_hook.is_valid():
		return
	for index: int in range(p_names.size() - 1, -1, -1):
		var projection_name := p_names[index]
		var result: Variant = projection_registration_rollback_hook.call(
			p_record, projection_name, p_projections.get_projection(projection_name))
		if result != null and not bool(result):
			PlacementLogger.error("PlacementWorldRegistry: projection rollback failed for '%s'." % projection_name)


func _rollback_projection_batches(p_batches: Array[_ProjectionBatch]) -> void:
	for index: int in range(p_batches.size() - 1, -1, -1):
		var batch := p_batches[index]
		_rollback_projection_registrations(batch.record, batch.projections, batch.names)


## True when two serialized mounts name the same place. [param p_dimension]
## picks the parser: the 3D parser cannot read a 2D dict, so a 2D pair would
## otherwise compare as two nulls and be refused.
static func _mount_data_matches(
	p_left: Dictionary,
	p_right: Dictionary,
	p_dimension: int,
) -> bool:
	if p_left.is_empty() or p_right.is_empty():
		return p_left.is_empty() and p_right.is_empty()
	if p_dimension == PlacementWorldRecord.Dimension.TWO_D:
		return _mount_data_2d_matches(p_left, p_right)
	var left := PlacementMount.from_dict(p_left)
	var right := PlacementMount.from_dict(p_right)
	if left == null or right == null or left.type != right.type or left.cell != right.cell:
		return false
	match left.type:
		PlacementMount.Type.EDGE:
			return left.edge == right.edge
		PlacementMount.Type.FACE:
			return left.face_normal == right.face_normal
		PlacementMount.Type.TOP:
			return left.edge == right.edge
		PlacementMount.Type.CORNER:
			return left.corner == right.corner
		PlacementMount.Type.CELL:
			return left.yaw_steps < 0 or right.yaw_steps < 0 \
				or left.yaw_steps == right.yaw_steps
	return false


## 2D twin of [_mount_data_matches]'s 3D branch. Mirrors the same shape of
## comparison: the type and host cell are the identity, and SURFACE adds the
## two slot keys that a CELL mount does not claim.
static func _mount_data_2d_matches(p_left: Dictionary, p_right: Dictionary) -> bool:
	var left := PlacementMount2D.from_dict(p_left)
	var right := PlacementMount2D.from_dict(p_right)
	if left == null or right == null or left.type != right.type \
			or left.host_cell != right.host_cell:
		return false
	if left.type != PlacementMount2D.Type.SURFACE:
		return true
	return left.host_slot == right.host_slot and left.slot_index == right.slot_index


func _valid_record_shape(p_record: PlacementWorldRecord) -> bool:
	if not _is_valid_mount_dict(p_record.mount_data, p_record.dimension):
		return false
	if not _valid_transform_for_dimension(p_record.transform, p_record.dimension):
		return false
	return _valid_dimension_adapter(
		p_record.root(),
		p_record.dimension,
		p_record.coordinate_mode,
		p_record.occupancy_evidence)


static func _valid_dimension_adapter(
	p_root: Node,
	p_dimension: int,
	p_coordinate_mode: int,
	p_occupancy_evidence: Variant,
) -> bool:
	if p_dimension != PlacementWorldRecord.Dimension.TWO_D \
		and p_dimension != PlacementWorldRecord.Dimension.THREE_D:
		return false
	if p_coordinate_mode != PlacementWorldRecord.CoordinateMode.GRID \
		and p_coordinate_mode != PlacementWorldRecord.CoordinateMode.SMOOTH:
		return false
	if p_dimension == PlacementWorldRecord.Dimension.THREE_D:
		if not p_root is Node3D:
			return false
		return p_occupancy_evidence == null or p_occupancy_evidence is AABB
	if not p_root is Node2D:
		return false
	return p_occupancy_evidence == null or p_occupancy_evidence is Rect2


static func _valid_transform_for_dimension(p_transform: Variant, p_dimension: int) -> bool:
	if p_dimension == PlacementWorldRecord.Dimension.THREE_D:
		return p_transform is Transform3D and (p_transform as Transform3D).is_finite()
	if p_dimension == PlacementWorldRecord.Dimension.TWO_D:
		return p_transform is Transform2D and (p_transform as Transform2D).is_finite()
	return false


static func _valid_saved_world_data(p_data: Dictionary) -> bool:
	var dimension := str(p_data.get(SceneEntryInstance.Names.DIMENSION, "3d"))
	if dimension != "3d" and dimension != "2d":
		return false
	var mode := str(p_data.get(
		SceneEntryInstance.Names.COORDINATE_MODE, PlacementWorldRecord.COORDINATE_MODE_GRID))
	if not PlacementWorldRecord.is_wire_coordinate_mode(mode):
		return false
	if p_data.has(SceneEntryInstance.Names.PLACEMENT_INSTANCE_ID) and not SceneEntryInstance.is_valid_placement_instance_id(
		p_data[SceneEntryInstance.Names.PLACEMENT_INSTANCE_ID]):
		return false
	var saved_transform: Variant = null
	var saved_orientation: Variant = null
	if p_data.has("transform"):
		saved_transform = str_to_var(str(p_data["transform"]))
		if (dimension == "3d" and not saved_transform is Transform3D) \
			or (dimension == "2d" and not saved_transform is Transform2D):
			return false
	if p_data.has("orientation"):
		saved_orientation = str_to_var(str(p_data["orientation"]))
		if (dimension == "3d" and not saved_orientation is Basis) \
			or (dimension == "2d" and not saved_orientation is Transform2D):
			return false
	if saved_transform is Transform3D and saved_orientation is Basis \
		and not (saved_transform as Transform3D).basis.is_equal_approx(
				saved_orientation as Basis):
		return false
	if saved_transform is Transform2D and saved_orientation is Transform2D \
		and not (saved_transform as Transform2D).is_equal_approx(saved_orientation as Transform2D):
		return false
	if p_data.has("mount") \
			and not _is_valid_mount_dict(
				p_data["mount"],
				PlacementWorldRecord.Dimension.TWO_D if dimension == "2d" \
					else PlacementWorldRecord.Dimension.THREE_D):
		return false
	return true


func _on_root_exiting(p_id: StringName, p_generation: int) -> void:
	var record := _records.get(p_id) as PlacementWorldRecord
	if record == null or record.generation != p_generation:
		return
	_remove_record_transaction(record, true)


func _removal_hook_rejects(p_record: PlacementWorldRecord) -> bool:
	return removal_failure_hook.is_valid() and not bool(removal_failure_hook.call(p_record))


func _restore_projections(p_restore: Callable, p_record: PlacementWorldRecord) -> bool:
	if not p_restore.is_valid():
		return false
	# Existing adapter restore seams predate the boolean return contract and
	# return void. Treat null as success while respecting explicit failures.
	var result: Variant = p_restore.call(p_record)
	return result == null or bool(result)


func _rollback_removal(
	p_record: PlacementWorldRecord,
	p_projection_snapshot: PlacementWorldProjections,
	p_restore_projections: Callable,
) -> bool:
	# Restore the ledger before invoking the adapter so a retry sees the full
	# projection set even when the adapter reports a compensating failure.
	p_record.projections = p_projection_snapshot
	var restored := _restore_projections(p_restore_projections, p_record)
	if not restored:
		PlacementLogger.error(
			"PlacementWorldRegistry: removal rollback failed; "
			+ "the authoritative record was retained for retry.")
	return false


func _unregister_record(p_record: PlacementWorldRecord) -> bool:
	if p_record == null or not _records.has(p_record.placement_instance_id):
		return false
	if (_records[p_record.placement_instance_id] as PlacementWorldRecord) != p_record:
		return false
	_erase_record(p_record.placement_instance_id)
	return true


## Sweeps records whose root is gone. Public so bulk scans prune once up
## front and pass [code]p_prune=false[/code] per candidate.
func prune_dead_records() -> void:
	_prune_dead_records()


func _prune_dead_records() -> void:
	_prune_runs += 1
	for id: StringName in _records.keys():
		var record := _records[id] as PlacementWorldRecord
		if record == null or not is_instance_valid(record.root()):
			# A tree-exit callback can reject after the root has already begun
			# deletion. Give the owning projection adapter one last cleanup pass
			# before dropping the world identity, or local occupancy can survive
			# as a ghost with no live root to remove it. The pass is forced: the
			# root is gone, so there is nothing a veto could protect, and the
			# record is dropped even when the adapter reports failure (matching
			# the forced branch of remove_transaction).
			var cleanup_ok := true
			if record != null and record.removal_callback.is_valid():
				var callback_result: Variant = record.removal_callback.call(record, true)
				cleanup_ok = callback_result == null or bool(callback_result)
			if not cleanup_ok:
				PlacementLogger.error(
					"PlacementWorldRegistry: forced cleanup of dead record %s failed "
					+ "in its projection callback; dropping the world record anyway."
					% id)
			_erase_record(id)


func _clear_records() -> void:
	_disconnect_generation_callbacks(_records.values())
	_records.clear()
	_identity_lookup.clear()
	_removing.clear()


func _erase_record(p_id: StringName) -> void:
	var record := _records.get(p_id) as PlacementWorldRecord
	if record == null:
		return
	var root := record.root()
	if root != null and record.exit_callback.is_valid() \
		and root.tree_exiting.is_connected(record.exit_callback):
		root.tree_exiting.disconnect(record.exit_callback)
	if root != null:
		_identity_lookup.erase(_root_key(root))
	else:
		for root_key: int in _identity_lookup.keys():
			if _identity_lookup[root_key] == p_id:
				_identity_lookup.erase(root_key)
	smooth_sockets_3d.release_consumer(String(p_id))
	smooth_sockets_3d.unpublish_provider(String(p_id))
	_records.erase(p_id)


func _bind_generation_callback(p_record: PlacementWorldRecord) -> bool:
	if p_record == null:
		return false
	var root := p_record.root()
	if root == null or not is_instance_valid(root):
		return false
	if p_record.exit_callback.is_valid() and root.tree_exiting.is_connected(p_record.exit_callback):
		root.tree_exiting.disconnect(p_record.exit_callback)
	var callback := _on_root_exiting.bind(
		p_record.placement_instance_id, p_record.generation)
	if root.tree_exiting.connect(callback, CONNECT_ONE_SHOT) != OK:
		return false
	p_record.exit_callback = callback
	p_record.projections.set_projection(&"generation_callback", p_record.generation)
	return true


func _disconnect_generation_callbacks(p_records: Array) -> void:
	for raw_record: Variant in p_records:
		var record := raw_record as PlacementWorldRecord
		if record == null:
			continue
		var root := record.root()
		if root != null and record.exit_callback.is_valid() \
			and root.tree_exiting.is_connected(record.exit_callback):
			root.tree_exiting.disconnect(record.exit_callback)


static func _root_key(p_root: Node) -> int:
	return p_root.get_instance_id() if p_root != null else 0


