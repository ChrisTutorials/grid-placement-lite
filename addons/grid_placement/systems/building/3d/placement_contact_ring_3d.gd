## Ground contact ring for the 3D placement preview.
##
## Owns one pooled [MeshInstance3D] and one [ShaderMaterial] per profile, so
## cursor movement updates a shader uniform and a transform only — no
## per-frame material or mesh churn. Presentation only: it copies the
## authoritative ghost transform and validity, never computes them.
class_name PlacementContactRing3D
extends RefCounted

const RING_SHADER := preload("res://addons/grid_placement/systems/building/3d/shaders/placement_contact_ring.gdshader")
## Small lift above the resolved support height to avoid z-fighting.
const SURFACE_LIFT: float = 0.02

var _ring: MeshInstance3D
var _material: ShaderMaterial
var _profile_id: int = 0
var _radius: float = 0.0


## Shows or hides the ring for the current preview. [param p_ghost] must
## already carry the authoritative preview transform. Callers apply their
## mode's enable flag (GRID reads the profile flag, SMOOTH reads the
## settings-level smooth flag); null parent/profile/ghost hides.
func update(
	p_parent: Node3D,
	p_profile: PlacementPresentationProfile3D,
	p_ghost: Node3D,
	p_valid: bool
) -> void:
	if p_parent == null or p_profile == null or p_ghost == null:
		hide()
		return
	_ensure_ring(p_parent)
	if _ring == null:
		return
	_ensure_material(p_profile)
	if _radius <= 0.0:
		_radius = _measure_horizontal_radius(p_ghost)
	var radius: float = maxf(_radius + p_profile.ring_pad, 0.35)
	var origin := p_ghost.global_position
	_ring.global_position = Vector3(origin.x, origin.y + SURFACE_LIFT, origin.z)
	_ring.scale = Vector3(radius, radius, 1.0)
	var color: Color = p_profile.ring_valid_color if p_valid else p_profile.ring_blocked_color
	_material.set_shader_parameter("ring_color", color)
	_material.set_shader_parameter("ring_inner", p_profile.ring_inner)
	_material.set_shader_parameter("ring_softness", p_profile.ring_softness)
	_material.set_shader_parameter("pulse_speed", p_profile.ring_pulse_speed)
	_material.set_shader_parameter("pulse_amount", p_profile.ring_pulse_amount)
	_ring.visible = true


## Hides the ring without freeing it; the next update reuses the node.
func hide() -> void:
	if _ring != null and is_instance_valid(_ring):
		_ring.visible = false
	_radius = 0.0


## Releases the pooled node and material.
func dispose() -> void:
	hide()
	if _ring != null and is_instance_valid(_ring):
		_ring.queue_free()
	_ring = null
	_material = null
	_profile_id = 0


func is_ring_visible() -> bool:
	return _ring != null and is_instance_valid(_ring) and _ring.visible


func get_ring() -> MeshInstance3D:
	return _ring if _ring != null and is_instance_valid(_ring) else null


func get_material() -> ShaderMaterial:
	return _material


func _ensure_ring(p_parent: Node3D) -> void:
	if _ring != null and is_instance_valid(_ring):
		return
	var quad := QuadMesh.new()
	quad.size = Vector2(2.0, 2.0)
	_ring = MeshInstance3D.new()
	_ring.name = "PlacementContactRing3D"
	_ring.mesh = quad
	_ring.rotation.x = -PI * 0.5
	_ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_ring.visible = false
	p_parent.add_child(_ring)


func _ensure_material(p_profile: PlacementPresentationProfile3D) -> void:
	var profile_id := p_profile.get_instance_id()
	if _material == null or _profile_id != profile_id:
		_material = ShaderMaterial.new()
		_material.shader = p_profile.ring_shader if p_profile.ring_shader != null else RING_SHADER
		_profile_id = profile_id
	# The ring node is recreated whenever its ghost parent is freed; the
	# pooled material must be re-attached every time or the bare quad
	# renders with the default white material (a white plane at the cursor).
	if _ring != null and _ring.material_override != _material:
		_ring.material_override = _material


## Horizontal radius of the preview's mesh bounds, measured from the ghost
## origin. Cached per preview session; recalculated after hide().
func _measure_horizontal_radius(p_root: Node3D) -> float:
	var origin := p_root.global_position
	var radius := 0.0
	for mesh: MeshInstance3D in _collect_meshes(p_root):
		if mesh.mesh == null:
			continue
		var aabb := mesh.mesh.get_aabb()
		var corners: Array[Vector3] = [
			Vector3(aabb.position.x, 0.0, aabb.position.z),
			Vector3(aabb.position.x + aabb.size.x, 0.0, aabb.position.z),
			Vector3(aabb.position.x, 0.0, aabb.position.z + aabb.size.z),
			Vector3(aabb.position.x + aabb.size.x, 0.0, aabb.position.z + aabb.size.z),
		]
		for corner: Vector3 in corners:
			var world := mesh.global_transform * corner
			radius = maxf(radius, Vector2(world.x - origin.x, world.z - origin.z).length())
	return radius


func _collect_meshes(p_root: Node) -> Array[MeshInstance3D]:
	var meshes: Array[MeshInstance3D] = []
	if p_root is MeshInstance3D:
		meshes.append(p_root as MeshInstance3D)
	for child: Node in p_root.get_children():
		meshes.append_array(_collect_meshes(child))
	return meshes
