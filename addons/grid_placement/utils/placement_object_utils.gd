## Utility helpers for object introspection and display names.
##
## Provides functions to derive readable names and script identifiers for objects
## and resources, intended for logging and diagnostics across the plugin.
class_name PlacementObjectUtils


## Finds the script name on the script attached to an object if one exists.[br][br]
## [code]p_check[/code]: [i]Object[/i] - The object to inspect for script information
static func get_script_or_base_class_name(p_check: Object) -> String:
	var script: Script = p_check.get_script()

	if script == null:
		return p_check.get_class()

	var script_path: String = script.resource_path
	var split_path: PackedStringArray = script_path.rsplit("/")
	var script_name: String = split_path[split_path.size() - 1]

	return script_name


## Gets a display-friendly name for any object type.
## Returns the most appropriate identifier for logging and debugging purposes.[br][br]
## [code]obj[/code]: [i]Object[/i] - The object to get display name from
static func get_object_display_name(obj: Object) -> String:
	if obj == null:
		return "<null>"

	if obj is Node:
		# Return the node name (like "MyNode")
		return obj.name

	if obj is Resource:
		var path: String = obj.resource_path
		if path != "":
			# Return only the filename (like "MyResource.tres")
			return path.get_file()

	return obj.get_class()


## Gets a readable display name for a Node, with a fallback for absence.
## [code]node[/code]: [i]Node[/i] - Node to get display name for (can be null)
## [code]missing_name[/code]: [i]String[/i] - Value to return when node is null
static func get_display_name(node: Node, missing_name: String = "<none>") -> String:
	if node == null:
		return missing_name

	if not node.name.is_empty():
		return PlacementString.convert_name_to_readable(node.name)
	return node.to_string()


## World-space union of every MeshInstance3D AABB under [param p_root].
## Zero-size when the subtree holds no meshes. Hover picking and the 3D
## highlight union this with the record's occupancy evidence, because
## evidence covers the footprint cell while tall meshes rise above it.
static func world_mesh_bounds(p_root: Node) -> AABB:
	var bounds := AABB()
	var found := false
	if p_root == null or not is_instance_valid(p_root):
		return bounds
	for mesh_instance in p_root.find_children("", "MeshInstance3D", true, false):
		var world_box: AABB = (mesh_instance as MeshInstance3D).global_transform \
			* (mesh_instance as MeshInstance3D).get_aabb()
		if not found:
			bounds = world_box
			found = true
		else:
			bounds = bounds.merge(world_box)
	return bounds


## Triangle meshes for ray tests, cached per Mesh resource instance id.
## Each value is [weakref to the Mesh, TriangleMesh] so a freed or replaced
## mesh never answers with stale triangles.
static var _triangle_meshes: Dictionary = {}


## Distance along the normalized ray [param p_dir] to the nearest mesh
## triangle under [param p_root], or INF when it touches none. Uses the
## meshes' rest geometry (no skinning or blend shapes).
static func ray_mesh_distance(p_root: Node, p_origin: Vector3, p_dir: Vector3) -> float:
	var best := INF
	if p_root == null or not is_instance_valid(p_root):
		return best
	for node in p_root.find_children("", "MeshInstance3D", true, false):
		var mesh_instance := node as MeshInstance3D
		var triangles := _triangle_mesh_for(mesh_instance.mesh)
		if triangles == null:
			continue
		var to_local := mesh_instance.global_transform.affine_inverse()
		var hit := triangles.intersect_ray(to_local * p_origin, to_local.basis * p_dir)
		if hit.is_empty():
			continue
		var world_hit: Vector3 = mesh_instance.global_transform * (hit["position"] as Vector3)
		var t := (world_hit - p_origin).dot(p_dir)
		if t >= 0.0 and t < best:
			best = t
	return best


static func _triangle_mesh_for(p_mesh: Mesh) -> TriangleMesh:
	if p_mesh == null:
		return null
	var key := p_mesh.get_instance_id()
	var cached: Array = _triangle_meshes.get(key, [])
	if not cached.is_empty() and (cached[0] as WeakRef).get_ref() == p_mesh:
		return cached[1] as TriangleMesh
	var triangles := p_mesh.generate_triangle_mesh()
	if triangles == null:
		return null
	_triangle_meshes[key] = [weakref(p_mesh), triangles]
	return triangles


## Entry point of a ray into a world-space box, or null on miss.
## Shared by cursor-cell math and hover-identity math so both agree on what
## the pointer ray crosses. Keeps the native Vector3-or-null result contract.
static func ray_aabb_entry(p_box: AABB, p_origin: Vector3, p_dir: Vector3) -> Variant:
	return p_box.intersects_ray(p_origin, p_dir)
