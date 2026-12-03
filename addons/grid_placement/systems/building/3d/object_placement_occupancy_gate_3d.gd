## Occupancy admission for 3D placement mounts: can this entry claim this socket?
##
## Extracted from ObjectPlacementService3D (#1472). The service mixed two
## different questions in one body: *how* a mount is committed and *whether* it
## may be committed at all. The five predicates below are the second question,
## and they were already shared by every caller that seats a mount — the CELL
## and socket commit paths, the live move preview, and save rehydration — so
## they are one policy with three consumers, not five private helpers.
##
## This gate reads occupancy only. It never mutates the registry and never
## touches the scene tree, so the service stays the single writer and a caller
## cannot "reserve" a mount by asking.
##
## Admission contract (preserved verbatim from the service):
##   - CELL admits only when every footprint column is free, and, for an entry
##     that provides mount faces, only when every exposed cardinal face can
##     still be shared with a compatible provider.
##   - EDGE and CORNER admit when their socket is free or already held by
##     [param p_exclude_node] (the node being moved or replaced).
##   - FACE is the strictest: the face must already be *registered* by a
##     provider, and its height band must be free. A mount on an unregistered
##     face would have nothing to attach to.
##   - TOP admits a second occupant when the incumbent is a wall family and the
##     incoming profile accepts that family (roof over wall), so stacking is
##     policy rather than a blanket refusal.
extends RefCounted

## Live occupancy the predicates read. Injected rather than constructed so the
## service keeps sole ownership of the one registry instance.
var _mounts: ObjectMountRegistry3D


func _init(p_mounts: ObjectMountRegistry3D) -> void:
	_mounts = p_mounts


## True when [param p_entry] may claim every column in [param p_cells].
##
## [param p_cells] arrives flattened to y = 0, so the storey to test is
## [param p_cell]'s: occupancy is booked per storey, which is what lets one
## entry be placed on the ground and again directly above itself.
func can_apply_cell(
	p_cell: Vector3i,
	p_cells: Array[Vector3i],
	p_entry: ScenePlacementEntry,
	p_exclude_node: Node3D = null,
) -> bool:
	var profile: PlacementSnapProfile3D = p_entry.snap_profile_3d if p_entry != null else null
	var occupy_columns := profile == null or profile.occupy_columns
	if occupy_columns:
		var stacking := ObjectPlacementGeometry3D.books_own_storey(p_entry)
		for cell: Vector3i in p_cells:
			var occupant: Node3D = _mounts.occupant_at(Vector3i(cell.x, p_cell.y, cell.z)) if stacking \
				else _mounts.occupant_in_column(cell)
			if occupant != null and occupant != p_exclude_node:
				return false
	if profile == null or not profile.provides_mount_faces:
		return true
	for cell: Vector3i in p_cells:
		for normal: Vector3i in ObjectPlacementGeometry3D.CARDINAL_FACE_NORMALS:
			if p_cells.has(cell + normal):
				continue
			var key := ObjectPlacementGeometry3D.face_key(cell, normal)
			if not FaceMountResolver3D.can_share_provider_face(_mounts.placement_records, key, profile, p_exclude_node):
				return false
	return true


## True when [param p_entry] may claim the EDGE socket [param p_cell]/[param p_edge].
func can_apply_edge(
	p_cell: Vector3i,
	p_edge: Vector3i,
	p_entry: ScenePlacementEntry,
	p_exclude_node: Node3D = null,
) -> bool:
	var edge_key := ObjectPlacementGeometry3D.edge_key(p_cell, p_edge)
	if _mounts.edges.has(edge_key) and _mounts.edges[edge_key] != p_exclude_node:
		return false
	var profile: PlacementSnapProfile3D = p_entry.snap_profile_3d if p_entry != null else null
	if profile != null and profile.provides_mount_faces:
		var face_key := ObjectPlacementGeometry3D.face_key(p_cell, p_edge)
		if not FaceMountResolver3D.can_share_provider_face(_mounts.placement_records, face_key, profile, p_exclude_node):
			return false
	return true


## True when [param p_entry] may claim the CORNER socket
## [param p_cell]/[param p_corner]. Corners carry no face-provider policy, so
## free-socket admission is the whole rule.
func can_apply_corner(
	p_cell: Vector3i,
	p_corner: Vector3i,
	_p_entry: ScenePlacementEntry,
	p_exclude_node: Node3D = null,
) -> bool:
	var key := ObjectPlacementGeometry3D.corner_key(p_cell, p_corner)
	return not _mounts.corners.has(key) or _mounts.corners[key] == p_exclude_node


## True when [param p_entry] may claim the registered FACE [param p_cell]/
## [param p_face_normal]. The face must be registered AND its height band free.
func can_apply_face(
	p_cell: Vector3i,
	p_face_normal: Vector3i,
	p_entry: ScenePlacementEntry,
	p_exclude_node: Node3D = null,
) -> bool:
	var face_key := ObjectPlacementGeometry3D.face_key(p_cell, p_face_normal)
	if not _mounts.faces.has(face_key) or _mounts.faces[face_key] == p_exclude_node:
		return false
	var occupancy_key := ObjectPlacementGeometry3D.face_occupancy_key(
		p_cell, p_face_normal, ObjectPlacementGeometry3D.mount_height_band(p_entry))
	return not _mounts.face_occupancy.has(occupancy_key) or _mounts.face_occupancy[occupancy_key] == p_exclude_node


## True when [param p_entry] may claim the TOP mount above [param p_cell]/
## [param p_edge], allowing a stack over an existing wall-family piece.
func can_apply_top(
	p_cell: Vector3i,
	p_edge: Vector3i,
	p_entry: ScenePlacementEntry,
	p_exclude_node: Node3D = null,
) -> bool:
	var top_key := ObjectPlacementGeometry3D.top_key(p_cell, p_edge)
	if not _mounts.tops.has(top_key) or _mounts.tops[top_key] == p_exclude_node:
		return true
	var existing_family: StringName = _mounts.top_families.get(top_key, &"") as StringName
	var profile: PlacementSnapProfile3D = p_entry.snap_profile_3d if p_entry != null else null
	return existing_family == &"wall" and profile != null and profile.accepts_family(&"wall")
