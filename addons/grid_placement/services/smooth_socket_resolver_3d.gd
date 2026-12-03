## Resolves a SMOOTH cursor into a world pose, optionally snapping to a
## published world-space socket. Never uses GridMap cell or EDGE keys.
class_name SmoothSocketResolver3D
extends RefCounted

const CORNER_DEG := 35.0
const TOUCHING_RADIUS := 0.08


## World pose a consumer takes when it snaps to a socket.
class SocketPose:
	extends RefCounted
	var position: Vector3
	var yaw: float

	func _init(p_position: Vector3, p_yaw: float) -> void:
		position = p_position
		yaw = p_yaw


static func publish_for(
	p_sockets: SmoothSocketRegistry3D,
	p_provider_id: String,
	p_origin: Vector3,
	p_yaw: float,
	p_footprint: Vector3,
	p_profile: PlacementSnapProfile3D,
) -> PackedStringArray:
	var ids := PackedStringArray()
	if p_sockets == null or p_profile == null or p_provider_id.is_empty():
		return ids
	var extent := p_profile.smooth_socket_extent
	var family := p_profile.family
	if p_profile.provides_smooth_role(SmoothSocketRegistry3D.Role.END):
		ids.append_array(p_sockets.publish_ends(p_provider_id, p_origin, p_yaw, extent, family))
	if p_profile.provides_smooth_role(SmoothSocketRegistry3D.Role.PERIMETER):
		ids.append_array(p_sockets.publish_perimeter(p_provider_id, p_origin, p_yaw, extent, family))
	if p_profile.provides_smooth_role(SmoothSocketRegistry3D.Role.UP):
		ids.append_array(p_sockets.publish_up_corners(
			p_provider_id,
			p_origin,
			p_yaw,
			p_origin.y + p_footprint.y * 0.5,
			p_footprint.x * 0.5,
			p_footprint.z * 0.5,
			family))
	return ids


static func pose_from_socket(
	p_hit: SmoothSocketRegistry3D.Socket,
	p_cursor: Vector3,
	p_profile: PlacementSnapProfile3D,
	p_footprint: Vector3,
) -> SocketPose:
	var extent := p_profile.smooth_socket_extent if p_profile != null else 0.5
	match p_hit.role:
		SmoothSocketRegistry3D.Role.END:
			return _end_pose(p_hit, p_cursor, extent, p_footprint)
		SmoothSocketRegistry3D.Role.PERIMETER:
			return _perimeter_pose(p_hit, p_footprint)
		SmoothSocketRegistry3D.Role.UP:
			return _up_pose(p_hit, p_footprint)
		_:
			return SocketPose.new(p_hit.origin, p_hit.yaw)


static func yaw_from_local_x(p_dir: Vector3) -> float:
	var d := Vector3(p_dir.x, 0.0, p_dir.z)
	if d.length_squared() < 0.000001:
		return 0.0
	d = d.normalized()
	return atan2(-d.z, d.x)


static func _end_pose(
	p_hit: SmoothSocketRegistry3D.Socket,
	p_cursor: Vector3,
	p_extent: float,
	p_footprint: Vector3,
) -> SocketPose:
	var origin := p_hit.origin
	var socket_yaw := p_hit.yaw
	var stored := p_hit.outward
	stored.y = 0.0
	if stored.length_squared() < 0.000001:
		stored = Basis.from_euler(Vector3(0.0, socket_yaw, 0.0)).x
	var outward := stored.normalized()
	var to_cursor := p_cursor - origin
	to_cursor.y = 0.0
	if to_cursor.length_squared() < 0.000001:
		to_cursor = outward
	var along := outward.dot(to_cursor)
	var across := Vector3.UP.cross(outward).dot(to_cursor)
	var off_axis := absf(rad_to_deg(atan2(across, along)))
	var half_thick := maxf(p_footprint.z, 0.02) * 0.5
	if off_axis > CORNER_DEG:
		var side := Vector3.UP.cross(outward)
		if side.dot(to_cursor) < 0.0:
			side = -side
		side.y = 0.0
		if side.length_squared() > 0.000001:
			side = side.normalized()
		# Nudge past the provider's thickness so yaw-90 AABBs only touch.
		return SocketPose.new(
			origin + side * (p_extent + half_thick) + outward * half_thick,
			yaw_from_local_x(side))
	return SocketPose.new(origin + outward * p_extent, socket_yaw)


static func _up_pose(p_hit: SmoothSocketRegistry3D.Socket, p_footprint: Vector3) -> SocketPose:
	var origin := p_hit.origin
	var yaw := p_hit.yaw
	var corner := p_hit.corner
	var half := p_footprint * 0.5
	if corner == Vector3.ZERO:
		return SocketPose.new(Vector3(origin.x, origin.y + half.y, origin.z), yaw)
	var basis := Basis.from_euler(Vector3(0.0, yaw, 0.0))
	# Vertex snap default: put the consumer's matching bottom corner on the
	# provider's top corner so the rest of the mesh covers the provider.
	var local := Vector3(corner.x * half.x, 0.0, corner.z * half.z)
	# Plate-on-beam correction: when the provider is notably thinner than the
	# consumer on an axis (half <= consumer half / 2), corner anchoring would
	# hang the whole consumer off one face of the thin axis — with the side
	# chosen by registry tie order, not by the player. Center across that axis
	# instead so a ceiling sits ON the wall beam. Equal-or-larger provider
	# halves keep the pure corner snap.
	var provider_half_x := absf(p_hit.provider_half_x)
	var provider_half_z := absf(p_hit.provider_half_z)
	if provider_half_x > 0.0 and provider_half_x <= half.x * 0.5:
		local.x = 0.0
	if provider_half_z > 0.0 and provider_half_z <= half.z * 0.5:
		local.z = 0.0
	var pos := origin - basis * local
	pos.y = origin.y + half.y
	return SocketPose.new(pos, yaw)


static func _perimeter_pose(p_hit: SmoothSocketRegistry3D.Socket, p_footprint: Vector3) -> SocketPose:
	var yaw := p_hit.yaw
	var outward := p_hit.outward
	outward.y = 0.0
	if outward.length_squared() < 0.000001:
		outward = Basis.from_euler(Vector3(0.0, yaw, 0.0)).z
	outward = outward.normalized()
	var half_thick := maxf(p_footprint.z, 0.02) * 0.5
	return SocketPose.new(p_hit.origin + outward * half_thick, yaw)
