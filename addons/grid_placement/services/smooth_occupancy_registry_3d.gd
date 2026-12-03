## 3D smooth occupancy registry.
##
## Authoritative spatial tracking for smooth/free 3D placement. This is
## the primary validation layer: physics queries are available separately
## as an optional validator. Entry bookkeeping, snapshots and the projection
## rebuild live in [SmoothOccupancyRegistry]; this class owns the 3D geometry.
class_name SmoothOccupancyRegistry3D
extends SmoothOccupancyRegistry


## 3D entry: world-space footprint (AABB size), position, and yaw in radians.
class Entry3D:
	extends SmoothOccupancyRegistry.Entry

	## World-space axis-aligned footprint (size in world units). Set from
	## [member ScenePlacementEntry.footprint_3d] projected to world space.
	var footprint: Vector3
	## World position of the placed object.
	var position: Vector3
	## Rotation (yaw) in radians around the Y axis.
	var rotation_yaw: float

	func _init(p_node: Node3D, p_footprint: Vector3, p_position: Vector3, p_rotation_yaw: float) -> void:
		super(p_node)
		footprint = p_footprint
		position = p_position
		rotation_yaw = p_rotation_yaw

	## Axis-aligned bounds of the yawed footprint centered on [member position].
	func get_world_aabb() -> AABB:
		return SmoothOccupancyRegistry3D._world_aabb_for(position, footprint, rotation_yaw)

	func copy_for(p_node: Node) -> SmoothOccupancyRegistry.Entry:
		var node := p_node as Node3D
		if node == null or footprint == Vector3.ZERO:
			return null
		return Entry3D.new(node, footprint, position, rotation_yaw)

	func to_record() -> Dictionary:
		return {"position": position, "footprint": footprint, "rotation_yaw": rotation_yaw}

	func to_debug_record() -> Dictionary:
		var record := to_record()
		record["world_aabb"] = get_world_aabb()
		return record


## Returns true when [param p_position] with [param p_footprint] at
## [param p_rotation_yaw] does not overlap any existing occupied space.
## [param p_exclude_node] is the node being moved — its entry is skipped.
## Returns false when [param p_footprint] is [Vector3.ZERO].
func can_occupy(p_position: Vector3, p_footprint: Vector3, p_rotation_yaw: float, p_exclude_node: Node3D = null) -> bool:
	if not _is_valid_query(p_position, p_footprint):
		return false
	_clear_invalid_entries()
	var query_aabb := _world_aabb_for(p_position, p_footprint, p_rotation_yaw)
	for entry in _entries:
		if p_exclude_node != null and entry.is_node(p_exclude_node):
			continue
		if PlacementGeometryUtils.volume_intersects(query_aabb, (entry as Entry3D).get_world_aabb()):
			return false
	return true


## Registers a new occupancy entry after a successful commit.
func register(p_node: Node3D, p_position: Vector3, p_footprint: Vector3, p_rotation_yaw: float) -> bool:
	if not is_instance_valid(p_node) or not _is_valid_query(p_position, p_footprint) \
		or has_node(p_node):
		return false
	_entries.append(Entry3D.new(p_node, p_footprint, p_position, p_rotation_yaw))
	return true


## Updates an existing entry in place; false when the node was not tracked.
func update(p_node: Node3D, p_position: Vector3, p_footprint: Vector3, p_rotation_yaw: float) -> bool:
	if not is_instance_valid(p_node) or not _is_valid_query(p_position, p_footprint):
		return false
	var entry := _find_entry(p_node) as Entry3D
	if entry == null:
		return false
	entry.position = p_position
	entry.footprint = p_footprint
	entry.rotation_yaw = p_rotation_yaw
	return true


#region Internal

func _dimension() -> PlacementWorldRecord.Dimension:
	return PlacementWorldRecord.Dimension.THREE_D


func _accepts(p_entry: SmoothOccupancyRegistry.Entry) -> bool:
	return p_entry is Entry3D


## Axis-aligned bounds of the footprint rotated by [param p_rotation_yaw]
## around Y and centered on [param p_position]. Shared with the entry record.
static func _world_aabb_for(p_position: Vector3, p_footprint: Vector3, p_rotation_yaw: float) -> AABB:
	if p_footprint == Vector3.ZERO:
		return AABB(p_position, Vector3.ZERO)
	return Transform3D(Basis(Vector3.UP, p_rotation_yaw), p_position) \
		* AABB(-p_footprint * 0.5, p_footprint)


## Query validity: the position must be finite and the footprint strictly
## positive. NaN positions and zero/negative footprints can never positively
## intersect, so accepting them would answer "free" (or register a phantom
## entry that never conflicts). Fail closed instead.
static func _is_valid_query(p_position: Vector3, p_footprint: Vector3) -> bool:
	return is_finite(p_position.x) and is_finite(p_position.y) and is_finite(p_position.z) \
		and p_footprint.x > 0.0 and p_footprint.y > 0.0 and p_footprint.z > 0.0


#endregion
