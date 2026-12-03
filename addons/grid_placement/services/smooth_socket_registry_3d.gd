## World-space sockets for 3D SMOOTH object-to-object snap.
##
## Parallel to GRID EDGE/FACE keys, but the id is
## `(provider_instance_id, role, index)` — never a GridMap cell.
## Exclusive occupancy: one consumer per socket.
class_name SmoothSocketRegistry3D
extends RefCounted

enum Role { END = 0, PERIMETER = 1, FACE = 2, UP = 3 }

const ROLE_NAMES := {
	Role.END: "end",
	Role.PERIMETER: "perimeter",
	Role.FACE: "face",
	Role.UP: "up",
}

## One published socket. The registry hands out copies, so a caller can
## never mutate registry state through a returned record.
class Socket:
	extends RefCounted
	var id: String = ""
	var provider_id: String = ""
	var role: int = -1
	var index: int = 0
	var origin: Vector3 = Vector3.ZERO
	var yaw: float = 0.0
	var family: StringName = &""
	var outward: Vector3 = Vector3.ZERO
	var corner: Vector3 = Vector3.ZERO
	var occupied_by: String = ""
	## Provider top-face half extents; only UP corner sockets set them.
	var provider_half_x: float = 0.0
	var provider_half_z: float = 0.0
	## Distance from the query point; only [method nearest] sets it.
	var distance: float = 0.0

	func is_occupied() -> bool:
		return not occupied_by.is_empty()

	func copy() -> Socket:
		var other := Socket.new()
		other.id = id
		other.provider_id = provider_id
		other.role = role
		other.index = index
		other.origin = origin
		other.yaw = yaw
		other.family = family
		other.outward = outward
		other.corner = corner
		other.occupied_by = occupied_by
		other.provider_half_x = provider_half_x
		other.provider_half_z = provider_half_z
		other.distance = distance
		return other


var _sockets: Dictionary[String, Socket] = {}


static func socket_id(p_provider_id: String, p_role: int, p_index: int) -> String:
	return "%s:%s:%d" % [p_provider_id, ROLE_NAMES.get(p_role, str(p_role)), p_index]


func clear() -> void:
	_sockets.clear()


func publish_ends(
	p_provider_id: String,
	p_origin: Vector3,
	p_yaw: float,
	p_extent: float,
	p_family: StringName,
) -> PackedStringArray:
	var basis := Basis.from_euler(Vector3(0.0, p_yaw, 0.0))
	var ids := PackedStringArray()
	ids.append(_put(
		p_provider_id, Role.END, 0,
		p_origin + basis * Vector3(-p_extent, 0.0, 0.0), p_yaw, p_family, -basis.x))
	ids.append(_put(
		p_provider_id, Role.END, 1,
		p_origin + basis * Vector3(p_extent, 0.0, 0.0), p_yaw, p_family, basis.x))
	return ids


func publish_perimeter(
	p_provider_id: String,
	p_origin: Vector3,
	p_yaw: float,
	p_extent: float,
	p_family: StringName,
) -> PackedStringArray:
	var basis := Basis.from_euler(Vector3(0.0, p_yaw, 0.0))
	var offsets: Array[Vector3] = [
		Vector3(p_extent, 0.0, 0.0),
		Vector3(-p_extent, 0.0, 0.0),
		Vector3(0.0, 0.0, p_extent),
		Vector3(0.0, 0.0, -p_extent),
	]
	var yaws: Array[float] = [p_yaw + PI * 0.5, p_yaw - PI * 0.5, p_yaw, p_yaw + PI]
	var ids := PackedStringArray()
	for i: int in offsets.size():
		var world_offset := basis * offsets[i]
		ids.append(_put(
			p_provider_id, Role.PERIMETER, i,
			p_origin + world_offset, yaws[i], p_family, world_offset.normalized()))
	return ids


func publish_up(
	p_provider_id: String,
	p_origin: Vector3,
	p_yaw: float,
	p_top_y: float,
	p_family: StringName,
) -> String:
	return _put(
		p_provider_id, Role.UP, 0,
		Vector3(p_origin.x, p_top_y, p_origin.z), p_yaw, p_family, Vector3.UP)


## Four top-face AABB corners. Roofs/walls snap vertex-to-vertex, not to the
## AABB centroid (Valheim / V Rising / survival-builder convention).
func publish_up_corners(
	p_provider_id: String,
	p_origin: Vector3,
	p_yaw: float,
	p_top_y: float,
	p_half_x: float,
	p_half_z: float,
	p_family: StringName,
) -> PackedStringArray:
	var basis := Basis.from_euler(Vector3(0.0, p_yaw, 0.0))
	var ids := PackedStringArray()
	var signs: Array[Vector3] = [
		Vector3(-1.0, 0.0, -1.0),
		Vector3(-1.0, 0.0, 1.0),
		Vector3(1.0, 0.0, -1.0),
		Vector3(1.0, 0.0, 1.0),
	]
	for i: int in signs.size():
		var corner := signs[i]
		var local := Vector3(corner.x * p_half_x, 0.0, corner.z * p_half_z)
		var world := Vector3(p_origin.x, p_top_y, p_origin.z) + basis * local
		var outward := (basis * Vector3(corner.x, 0.0, corner.z)).normalized()
		var id := _put(
			p_provider_id, Role.UP, i, world, p_yaw, p_family, outward, corner)
		_sockets[id].provider_half_x = p_half_x
		_sockets[id].provider_half_z = p_half_z
		ids.append(id)
	return ids


func unpublish_provider(p_provider_id: String) -> void:
	var doomed: Array[String] = []
	for id: String in _sockets:
		if _sockets[id].provider_id == p_provider_id:
			doomed.append(id)
	for id: String in doomed:
		_sockets.erase(id)


func occupy(p_id: String, p_consumer_id: String) -> bool:
	if p_id.is_empty() or p_consumer_id.is_empty() or not _sockets.has(p_id):
		return false
	var socket := _sockets[p_id]
	if socket.is_occupied() and socket.occupied_by != p_consumer_id:
		return false
	socket.occupied_by = p_consumer_id
	return true


func release(p_id: String) -> bool:
	if not _sockets.has(p_id):
		return false
	_sockets[p_id].occupied_by = ""
	return true


func release_consumer(p_consumer_id: String) -> void:
	for socket: Socket in _sockets.values():
		if socket.occupied_by == p_consumer_id:
			socket.occupied_by = ""


func is_occupied(p_id: String) -> bool:
	if not _sockets.has(p_id):
		return false
	return (_sockets[p_id] as Socket).is_occupied()


## True when [param p_provider_id] currently publishes a socket that another
## placement occupies. That occupant's own world record names the socket id,
## so the provider moving away would strand it on a socket its provider no
## longer publishes (#1529, SMOOTH half).
func has_occupied_sockets(p_provider_id: String) -> bool:
	if p_provider_id.is_empty():
		return false
	for socket: Socket in _sockets.values():
		if socket.provider_id == p_provider_id and socket.is_occupied() and socket.occupied_by != p_provider_id:
			return true
	return false


## A copy of the socket, or null when [param p_id] is not published.
func get_socket(p_id: String) -> Socket:
	if not _sockets.has(p_id):
		return null
	return _sockets[p_id].copy()


func nearest(
	p_world_pos: Vector3,
	p_roles: Array[int],
	p_snaps_with: Array[StringName],
	p_radius: float,
	p_exclude_provider_id: String = "",
) -> Socket:
	if p_radius <= 0.0:
		return null
	var best: Socket = null
	var best_dist := p_radius
	for socket: Socket in _sockets.values():
		if socket.is_occupied() or socket.provider_id == p_exclude_provider_id:
			continue
		if not p_roles.has(socket.role):
			continue
		if not p_snaps_with.is_empty() \
			and (socket.family == &"" or not p_snaps_with.has(socket.family)):
			continue
		var dist := socket.origin.distance_to(p_world_pos)
		if dist <= best_dist:
			best_dist = dist
			best = socket
	if best == null:
		return null
	var hit := best.copy()
	hit.distance = best_dist
	return hit


func occupy_nearest_owned(
	p_world_pos: Vector3,
	p_owner_id: String,
	p_occupant_id: String,
	p_radius: float,
) -> String:
	if p_owner_id.is_empty() or p_radius <= 0.0:
		return ""
	var best_id := ""
	var best_dist := p_radius
	for socket: Socket in _sockets.values():
		if socket.provider_id != p_owner_id or socket.is_occupied():
			continue
		var dist := socket.origin.distance_to(p_world_pos)
		if dist <= best_dist:
			best_dist = dist
			best_id = socket.id
	if best_id.is_empty() or not occupy(best_id, p_occupant_id):
		return ""
	return best_id


func size() -> int:
	return _sockets.size()


## Copies of every socket, for rollback via [method restore_state].
func snapshot_state() -> Array[Socket]:
	var result: Array[Socket] = []
	for socket: Socket in _sockets.values():
		result.append(socket.copy())
	return result


func restore_state(p_snapshot: Array[Socket]) -> bool:
	var restored: Dictionary[String, Socket] = {}
	for socket: Socket in p_snapshot:
		if socket == null or socket.id.is_empty() or restored.has(socket.id):
			return false
		restored[socket.id] = socket.copy()
	_sockets = restored
	return true


func _put(
	p_provider_id: String,
	p_role: int,
	p_index: int,
	p_origin: Vector3,
	p_yaw: float,
	p_family: StringName,
	p_outward: Vector3 = Vector3.ZERO,
	p_corner: Vector3 = Vector3.ZERO,
) -> String:
	var id := socket_id(p_provider_id, p_role, p_index)
	var socket := Socket.new()
	socket.id = id
	socket.provider_id = p_provider_id
	socket.role = p_role
	socket.index = p_index
	socket.origin = p_origin
	socket.yaw = p_yaw
	socket.family = p_family
	socket.outward = p_outward
	socket.corner = p_corner
	# Re-publishing geometry (GRID moves or a rebuilt session) must not release reservations.
	if _sockets.has(id):
		socket.occupied_by = _sockets[id].occupied_by
	_sockets[id] = socket
	return id
