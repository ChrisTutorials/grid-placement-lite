## 2D smooth occupancy registry.
##
## Authoritative spatial tracking for smooth/free placement mode. This is
## the primary validation layer; a physics overlap query is optional, enabled
## by a non-zero [member SmoothPlacementService.occupied_mask]. Entry
## bookkeeping, snapshots and the projection rebuild live in
## [SmoothOccupancyRegistry]; this class owns the 2D geometry.
##
## Usage:
##   var registry := SmoothOccupancyRegistry2D.new()
##   if registry.can_occupy(position, footprint, rotation):
##       registry.register(node, position, footprint, rotation)
class_name SmoothOccupancyRegistry2D
extends SmoothOccupancyRegistry


## 2D entry: world-space footprint, position, and rotation in radians.
class Entry2D:
	extends SmoothOccupancyRegistry.Entry

	## World-space axis-aligned footprint (size in world units). Set from
	## [member ScenePlacementEntry.footprint_2d] at commit time.
	var footprint: Vector2
	## World position of the placed object.
	var position: Vector2
	## Rotation in radians.
	var rotation: float

	func _init(p_node: Node2D, p_footprint: Vector2, p_position: Vector2, p_rotation: float) -> void:
		super(p_node)
		footprint = p_footprint
		position = p_position
		rotation = p_rotation

	## Axis-aligned bounds of the rotated footprint centered on [member position].
	func get_world_rect() -> Rect2:
		return SmoothOccupancyRegistry2D._world_rect_for(position, footprint, rotation)

	func copy_for(p_node: Node) -> SmoothOccupancyRegistry.Entry:
		var node := p_node as Node2D
		if node == null or footprint == Vector2.ZERO:
			return null
		return Entry2D.new(node, footprint, position, rotation)

	func to_record() -> Dictionary:
		return {"position": position, "footprint": footprint, "rotation": rotation}

	func to_debug_record() -> Dictionary:
		var record := to_record()
		record["world_rect"] = get_world_rect()
		return record


## Returns true when [param p_position] with [param p_footprint] at
## [param p_rotation] does not overlap any existing occupied space.
## [param p_exclude_node] is the node being moved (if any) — its
## current entry is skipped during overlap checks.
##
## Overlap means positive-area intersection: boundary-only contact is valid,
## matching the 3D registry, the world authority, and the ordered sim, so a
## shape commit delivers exactly the cells the sim accepted.
##
## When [param p_footprint] is [Vector2.ZERO], returns false.
## Smooth placement requires a configured footprint.
func can_occupy(p_position: Vector2, p_footprint: Vector2, p_rotation: float, p_exclude_node: Node2D = null) -> bool:
	if not _is_valid_query(p_position, p_footprint):
		return false
	_clear_invalid_entries()
	var query_rect := _world_rect_for(p_position, p_footprint, p_rotation)
	for entry in _entries:
		if p_exclude_node != null and entry.is_node(p_exclude_node):
			continue
		if PlacementGeometryUtils.area_intersects(query_rect, (entry as Entry2D).get_world_rect()):
			return false
	return true


## Registers a new occupancy entry after a successful commit.
## [param p_node] is the committed node (must be a [Node2D] in the scene tree).
## [param p_position] is the world position.
## [param p_footprint] is the entry's [member ScenePlacementEntry.footprint_2d].
## [param p_rotation] is the node's rotation in radians.
func register(p_node: Node2D, p_position: Vector2, p_footprint: Vector2, p_rotation: float) -> bool:
	if not is_instance_valid(p_node) or not _is_valid_query(p_position, p_footprint) \
		or has_node(p_node):
		return false
	_entries.append(Entry2D.new(p_node, p_footprint, p_position, p_rotation))
	return true


## Updates an existing entry's position, footprint, and rotation.
## Used during move/manipulation operations. The entry is found by node identity.
## Returns true when the update was applied; false when the node was not tracked.
func update(p_node: Node2D, p_position: Vector2, p_footprint: Vector2, p_rotation: float) -> bool:
	if not is_instance_valid(p_node) or not _is_valid_query(p_position, p_footprint):
		return false
	var entry := _find_entry(p_node) as Entry2D
	if entry == null:
		return false
	entry.position = p_position
	entry.footprint = p_footprint
	entry.rotation = p_rotation
	return true


#region Internal

func _dimension() -> PlacementWorldRecord.Dimension:
	return PlacementWorldRecord.Dimension.TWO_D


func _accepts(p_entry: SmoothOccupancyRegistry.Entry) -> bool:
	return p_entry is Entry2D


## Query validity: the position must be finite and the footprint strictly
## positive. NaN positions and zero/negative footprints can never positively
## intersect, so accepting them would answer "free" (or register a phantom
## entry that never conflicts). Fail closed instead.
static func _is_valid_query(p_position: Vector2, p_footprint: Vector2) -> bool:
	return is_finite(p_position.x) and is_finite(p_position.y) \
		and p_footprint.x > 0.0 and p_footprint.y > 0.0


## Axis-aligned bounds of the footprint rotated by [param p_rotation] and
## centered on [param p_position]. The single implementation shared by the
## service, the registry, and the entry record.
static func _world_rect_for(p_position: Vector2, p_footprint: Vector2, p_rotation: float) -> Rect2:
	if p_footprint == Vector2.ZERO:
		return Rect2(p_position, Vector2.ZERO)
	return Transform2D(p_rotation, p_position) * Rect2(-p_footprint * 0.5, p_footprint)

#endregion
