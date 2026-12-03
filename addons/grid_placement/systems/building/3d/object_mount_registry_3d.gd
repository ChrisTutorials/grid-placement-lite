## Local GRID mount projection of [ObjectPlacementService3D]: which committed
## node holds each column, edge, corner, face, and top socket, and the mount
## each node was placed on. The [PlacementWorldRegistry] stays the shared
## authority; this is the service's fast per-socket index of it.
##
## Validation reads these maps through [member
## PlacementValidation3D.PlacementValidationContext3D.mounts]. Every mutation
## bumps [member revision] so cached validation can tell the state changed.
class_name ObjectMountRegistry3D
extends RefCounted


## Everything the registry holds for one node, captured before a move or
## removal so it can be put back exactly.
class NodeProjection:
	extends RefCounted
	var node: Node3D
	## True when the node held any socket or mount record.
	var had_projection: bool = false
	var occupied: Array[Vector3i] = []
	var families: Array[StringName] = []
	var overlay_cells: Array[Vector3i] = []
	## Index the node held in each [member overlay_cells] overlay stack, or
	## -1 when unknown. Absent on a projection built before this field existed.
	var overlay_indices: Array[int] = []
	var edges: Array[Vector3i] = []
	var edge_families: Array[StringName] = []
	var corners: Array[Vector3i] = []
	var faces: Array[Vector3i] = []
	var face_occupancy: Array[Vector4i] = []
	var tops: Array[Vector3i] = []
	var top_families: Array[StringName] = []
	## Index the node held in each [member tops] TOP stack, or -1 when unknown.
	## A mid-stack node (a story wall under roofs) must come back at its own
	## index, not as the head. Absent on a projection built before this field.
	var top_indices: Array[int] = []
	var placed: bool = false
	var placement_record: PlacementMount

	func _init(p_node: Node3D) -> void:
		node = p_node


## Cell key (the piece's OWN storey, so two storeys of one column both fit)
## -> occupying CELL node, and its snap family.
##
## Keys carry `y`: a room on storey 1 books the cells at `y = 1`, which is what
## lets one entry be placed on the ground and again above itself. Attachments
## stay storey-agnostic and read a column through [method occupant_in_column].
var occupied: Dictionary = {}
## Cell key -> snap family of the occupying CELL node.
var families: Dictionary = {}
## Column key -> Array of the non-occupying CELL overlays stacked on it.
var overlay_nodes: Dictionary = {}
var placed_nodes: Array[Node3D] = []
## Edge key -> mounted node, and its snap family.
var edges: Dictionary = {}
var edge_families: Dictionary = {}
## Corner key -> mounted node.
var corners: Dictionary = {}
## Face key -> providing node and its family, rebuilt from the records.
var faces: Dictionary = {}
var face_families: Dictionary = {}
## Face occupancy key (face + height band) -> mounted node.
var face_occupancy: Dictionary = {}
## Top key -> head of the stack mounted there, and its family.
var tops: Dictionary = {}
var top_families: Dictionary = {}
## Top key -> bottom-to-top Array of mounted nodes (story walls under roofs).
var top_stacks: Dictionary = {}
## Node -> the [PlacementMount] it was placed on.
var placement_records: Dictionary = {}
## Incremented by every mutation.
var revision: int = 0


## The mount [param p_node] was placed on, or null.
func mount_of(p_node: Node) -> PlacementMount:
	return placement_records.get(p_node) as PlacementMount


## Records [param p_node] of [param p_entry] on [param p_mount].
func apply(p_node: Node3D, p_entry: ScenePlacementEntry, p_mount: PlacementMount) -> void:
	var profile: PlacementSnapProfile3D = p_entry.snap_profile_3d if p_entry != null else null
	var family: StringName = profile.family if profile != null else &""
	match p_mount.type:
		PlacementMount.Type.CELL:
			var cells := ObjectPlacementGeometry3D.footprint_cells(
				p_mount.cell, p_entry, p_mount.yaw_steps)
			if profile == null or profile.occupy_columns:
				var storey := ObjectPlacementGeometry3D.occupancy_storey(p_mount.cell, p_entry)
				for cell: Vector3i in cells:
					var storey_cell := Vector3i(cell.x, storey, cell.z)
					occupied[storey_cell] = p_node
					families[storey_cell] = family
			else:
				for cell: Vector3i in cells:
					add_overlay(cell, p_node)
			if profile != null and profile.provides_mount_faces and profile.face_socket_symmetric:
				p_node.set_meta(ObjectPlacementGeometry3D.FACE_SOCKET_SYMMETRIC_META, true)
		PlacementMount.Type.EDGE:
			var edge_key := ObjectPlacementGeometry3D.edge_key(p_mount.cell, p_mount.edge)
			edges[edge_key] = p_node
			edge_families[edge_key] = family
		PlacementMount.Type.CORNER:
			corners[ObjectPlacementGeometry3D.corner_key(p_mount.cell, p_mount.corner)] = p_node
		PlacementMount.Type.FACE:
			var height_band := ObjectPlacementGeometry3D.mount_height_band(p_entry)
			face_occupancy[ObjectPlacementGeometry3D.face_occupancy_key(
				p_mount.cell, p_mount.face_normal, height_band)] = p_node
		PlacementMount.Type.TOP:
			push_top(ObjectPlacementGeometry3D.top_key(p_mount.cell, p_mount.edge), p_node, family)
	if not placed_nodes.has(p_node):
		placed_nodes.append(p_node)
	placement_records[p_node] = p_mount
	_rebuild_faces()


## Occupying CELL node at exactly [param p_cell], storey included, or null.
func occupant_at(p_cell: Vector3i) -> Node3D:
	return occupied.get(p_cell) as Node3D


## Highest occupying CELL node anywhere in [param p_cell]'s column, or null.
##
## Occupancy is per storey, but a socket question (is there a room to hang a
## door on, does this column hold a floor) is not: the column counts as holding
## the family when any storey of it does.
func occupant_in_column(p_cell: Vector3i) -> Node3D:
	var best_cell := _highest_occupied_cell_in_column(p_cell)
	return null if best_cell == null else occupied.get(best_cell) as Node3D


## Snap family of the highest occupying CELL node in [param p_cell]'s column.
func family_in_column(p_cell: Vector3i) -> StringName:
	var best_cell := _highest_occupied_cell_in_column(p_cell)
	return &"" if best_cell == null else families.get(best_cell, &"") as StringName


## The occupied key with the highest storey in [param p_cell]'s column, or null.
func _highest_occupied_cell_in_column(p_cell: Vector3i) -> Variant:
	var best: Variant = null
	var best_y := -0x7FFFFFFF
	# Hand-built contexts (tests, probes) record a family without a node, so the
	# family keys count as presence too.
	var keys: Array = occupied.keys()
	for cell: Vector3i in families.keys():
		if not keys.has(cell):
			keys.append(cell)
	for cell: Vector3i in keys:
		if cell.x != p_cell.x or cell.z != p_cell.z:
			continue
		if occupied.get(cell) == null and families.get(cell, &"") == &"":
			continue
		if cell.y > best_y:
			best = cell
			best_y = cell.y
	return best


## Drops every socket and record [param p_node] holds.
func remove(p_node: Node3D) -> void:
	for cell: Vector3i in occupied.keys():
		if occupied[cell] == p_node:
			occupied.erase(cell)
			families.erase(cell)
	for cell: Vector3i in overlay_nodes.keys():
		(overlay_nodes[cell] as Array).erase(p_node)
		if (overlay_nodes[cell] as Array).is_empty():
			overlay_nodes.erase(cell)
	for edge_key: Vector3i in edges.keys():
		if edges[edge_key] == p_node:
			edges.erase(edge_key)
			edge_families.erase(edge_key)
	pop_top(p_node)
	for corner_key: Vector3i in corners.keys():
		if corners[corner_key] == p_node:
			corners.erase(corner_key)
	for occupancy_key: Vector4i in face_occupancy.keys():
		if face_occupancy[occupancy_key] == p_node:
			face_occupancy.erase(occupancy_key)
	placed_nodes.erase(p_node)
	placement_records.erase(p_node)
	_rebuild_faces()


## Everything [param p_node] holds, for [method restore].
func capture(p_node: Node3D) -> NodeProjection:
	var projection := NodeProjection.new(p_node)
	projection.placed = placed_nodes.has(p_node)
	projection.placement_record = mount_of(p_node)
	for cell: Vector3i in occupied.keys():
		if occupied[cell] == p_node:
			projection.occupied.append(cell)
			projection.families.append(families.get(cell, &""))
	for cell: Vector3i in overlay_nodes.keys():
		if (overlay_nodes[cell] as Array).has(p_node):
			projection.overlay_cells.append(cell)
			projection.overlay_indices.append((overlay_nodes[cell] as Array).find(p_node))
	for edge_key: Vector3i in edges.keys():
		if edges[edge_key] == p_node:
			projection.edges.append(edge_key)
			projection.edge_families.append(edge_families.get(edge_key, &""))
	for top_key: Vector3i in top_stacks.keys():
		if (top_stacks[top_key] as Array).has(p_node):
			projection.tops.append(top_key)
			projection.top_families.append(_family_of(p_node))
			projection.top_indices.append((top_stacks[top_key] as Array).find(p_node))
	if projection.tops.is_empty():
		for top_key: Vector3i in tops.keys():
			if tops[top_key] == p_node:
				projection.tops.append(top_key)
				projection.top_families.append(top_families.get(top_key, &""))
				# No stack behind this head: the position is unknowable, so
				# restore appends and the node becomes the head, as before.
				projection.top_indices.append(-1)
	for corner_key: Vector3i in corners.keys():
		if corners[corner_key] == p_node:
			projection.corners.append(corner_key)
	for face_key: Vector3i in faces.keys():
		if faces[face_key] == p_node:
			projection.faces.append(face_key)
	for occupancy_key: Vector4i in face_occupancy.keys():
		if face_occupancy[occupancy_key] == p_node:
			projection.face_occupancy.append(occupancy_key)
	projection.had_projection = projection.placement_record != null \
		or not (projection.occupied.is_empty() and projection.overlay_cells.is_empty()
			and projection.edges.is_empty() and projection.tops.is_empty()
			and projection.corners.is_empty() and projection.faces.is_empty()
			and projection.face_occupancy.is_empty())
	return projection


## Puts back what [method capture] recorded. Faces are rebuilt from the
## restored records rather than copied.
func restore(p_projection: NodeProjection) -> void:
	var node := p_projection.node
	if node == null:
		return
	for i: int in range(p_projection.occupied.size()):
		occupied[p_projection.occupied[i]] = node
		families[p_projection.occupied[i]] = p_projection.families[i]
	for i: int in range(p_projection.overlay_cells.size()):
		add_overlay(p_projection.overlay_cells[i], node, _index_at(p_projection.overlay_indices, i))
	for i: int in range(p_projection.edges.size()):
		edges[p_projection.edges[i]] = node
		edge_families[p_projection.edges[i]] = p_projection.edge_families[i]
	for corner_key: Vector3i in p_projection.corners:
		corners[corner_key] = node
	for occupancy_key: Vector4i in p_projection.face_occupancy:
		face_occupancy[occupancy_key] = node
	for i: int in range(p_projection.tops.size()):
		push_top(p_projection.tops[i], node, p_projection.top_families[i],
			_index_at(p_projection.top_indices, i))
	if p_projection.placed and not placed_nodes.has(node):
		placed_nodes.append(node)
	if p_projection.placement_record != null:
		placement_records[node] = p_projection.placement_record
	_rebuild_faces()


## Stacks [param p_node] on top socket [param p_top_key] and makes it the
## head. [param p_index] < 0 (the default, and every placement-time caller)
## appends. [method restore] passes the index [method capture] recorded, so a
## node that was mid-stack comes back mid-stack and the head is unchanged.
func push_top(
	p_top_key: Vector3i,
	p_node: Node3D,
	p_family: StringName,
	p_index: int = -1,
) -> void:
	var stack: Array = top_stacks.get(p_top_key, []) as Array
	revision += 1
	if stack.has(p_node):
		tops[p_top_key] = stack[stack.size() - 1] as Node3D
		return
	if p_index < 0 or p_index > stack.size():
		stack.append(p_node)
	else:
		stack.insert(p_index, p_node)
	top_stacks[p_top_key] = stack
	var head: Node3D = stack[stack.size() - 1] as Node3D
	tops[p_top_key] = head
	# A mid-stack insert leaves an existing node as the head, so the published
	# family follows the head rather than the node being restored.
	top_families[p_top_key] = p_family if head == p_node else _family_of(head)


## Takes [param p_node] off whichever top stack holds it; the node below
## becomes the head.
func pop_top(p_node: Node3D) -> void:
	revision += 1
	for top_key: Vector3i in top_stacks.keys():
		var stack: Array = top_stacks[top_key] as Array
		var idx := stack.find(p_node)
		if idx < 0:
			continue
		stack.remove_at(idx)
		if stack.is_empty():
			top_stacks.erase(top_key)
			tops.erase(top_key)
			top_families.erase(top_key)
		else:
			var head: Node3D = stack[stack.size() - 1] as Node3D
			tops[top_key] = head
			top_families[top_key] = _family_of(head)
		return
	# Legacy / rehydrate path: node was the sole tops entry without a stack.
	for top_key: Vector3i in tops.keys():
		if tops[top_key] == p_node:
			tops.erase(top_key)
			top_families.erase(top_key)
			top_stacks.erase(top_key)
			return


## Adds [param p_node] to the overlay stack on column [param p_cell].
## [param p_index] < 0 (the default, and every placement-time caller) appends;
## [method restore] passes the index [method capture] recorded.
func add_overlay(p_cell: Vector3i, p_node: Node3D, p_index: int = -1) -> void:
	var nodes: Array = overlay_nodes.get(p_cell, [])
	if not nodes.has(p_node):
		if p_index < 0 or p_index > nodes.size():
			nodes.append(p_node)
		else:
			nodes.insert(p_index, p_node)
		overlay_nodes[p_cell] = nodes
		revision += 1


## The recorded stack index at [param p_i], or -1 when the projection carries
## none (an older projection, or a shorter index array). -1 means "append",
## which is the behaviour before stack positions were captured.
func _index_at(p_indices: Array[int], p_i: int) -> int:
	return p_indices[p_i] if p_i < p_indices.size() else -1


## True when removing [param p_provider] would strand FACE mounts on the
## faces it provides ([param p_projection] from [method capture]).
func has_face_dependents(p_projection: NodeProjection, p_provider: Node3D) -> bool:
	for face_key: Vector3i in p_projection.faces:
		for occupancy_key: Vector4i in face_occupancy.keys():
			var target_face := Vector3i(occupancy_key.x, occupancy_key.y, occupancy_key.z)
			if target_face == face_key and face_occupancy[occupancy_key] != p_provider:
				return true
	return false


## True when removing [param p_provider] would strand TOP mounts stacked on
## it or a ridge resting on its wall top.
func has_top_dependents(p_projection: NodeProjection, p_provider: Node3D) -> bool:
	for edge_key: Vector3i in p_projection.edges:
		if tops.has(edge_key) and tops[edge_key] != p_provider:
			return true
	for top_key: Vector3i in p_projection.tops:
		var stack: Array = top_stacks.get(top_key, []) as Array
		var idx := stack.find(p_provider)
		if idx >= 0 and idx < stack.size() - 1:
			return true
	var mount := mount_of(p_provider)
	# ZERO tops are shared by floor decks and ridges. Only a ridge blocks
	# peeling a wall-top (roof/gable/story wall).
	return mount != null and mount.type == PlacementMount.Type.TOP \
		and mount.edge != Vector3i.ZERO \
		and _ridge_blocks(ObjectPlacementGeometry3D.top_key(mount.cell, Vector3i.ZERO), p_provider)


## The node recorded by [param p_record] hosts live socket
## dependents: TOP mounts on its edge, a ridge on its wall top, FACE
## mounts on the faces it provides, or a CORNER, EDGE or CELL mount whose
## host geometry this node supplies.
##
## CORNER, EDGE and CELL hosts are resolved through [param p_corner_context]
## rather than a socket key: a corner is hosted by COLUMN occupants and
## EDGE-wall footprints around it, an EDGE mount by the support under or beside
## its socket, and a CELL mount by the walls, roof spans or compatible
## neighbours around its footprint — none is named by one socket, so the
## registry cannot tell from its own maps
## whether removing this node strands it. It asks the validator the same
## counterfactual a fresh placement runs — "are there still hosts with this
## node excluded?" — so the move/demolish refusal and a later re-placement of
## the same mount can never disagree. A null context means no such judgement is
## possible and those dependents do not count, which is the safe direction only
## because every caller supplies one (#1529).
func has_live_dependents(
	p_record: PlacementWorldRecord,
	p_corner_context: PlacementValidation3D.PlacementValidationContext3D = null,
) -> bool:
	if p_record == null or p_record.scene_entry == null:
		return false
	var mount := PlacementMount.from_dict(p_record.mount_data)
	if mount != null and mount.type == PlacementMount.Type.EDGE:
		var edge_key := ObjectPlacementGeometry3D.edge_key(mount.cell, mount.edge)
		if tops.has(edge_key) and is_instance_valid(tops[edge_key]):
			return true
	if _has_live_top_dependent(p_record, p_corner_context):
		return true
	if _has_live_corner_dependent(p_record, p_corner_context):
		return true
	if _has_live_edge_dependent(p_record, p_corner_context):
		return true
	if _has_live_cell_dependent(p_record, p_corner_context):
		return true
	var profile: PlacementSnapProfile3D = p_record.scene_entry.snap_profile_3d
	if mount == null or profile == null or not profile.provides_mount_faces:
		return false
	var yaw_steps := mount.yaw_steps
	if yaw_steps < 0:
		yaw_steps = ObjectPlacementGeometry3D.yaw_steps_from_rotation(p_record.transform.basis.get_euler().y)
	var provider_faces := FaceMountResolver3D.provider_face_keys_for_mount(
		mount, p_record.scene_entry, yaw_steps)
	for occupancy_key: Vector4i in face_occupancy.keys():
		if not is_instance_valid(face_occupancy[occupancy_key]):
			continue
		if provider_faces.has(Vector3i(occupancy_key.x, occupancy_key.y, occupancy_key.z)):
			return true
	return false


## True when a live CORNER mount is hosted only because [param p_record]'s
## node supplies one of its hosts. A corner is not owned by one socket, so this
## asks the validator the removal counterfactual per corner: hosted now, and no
## longer hosted with this node excluded. A corner that keeps a host when the
## node goes away is not this node's dependent and must not refuse its move.
func _has_live_corner_dependent(
	p_record: PlacementWorldRecord,
	p_corner_context: PlacementValidation3D.PlacementValidationContext3D,
) -> bool:
	if p_corner_context == null or corners.is_empty():
		return false
	var provider := p_record.root() as Node3D
	if provider == null or not is_instance_valid(provider):
		return false
	var settings: ObjectPlacementSettings3D = p_corner_context.settings
	# Evaluate against the COMMITTED transform, not where the player has
	# currently dragged the node. A move arrives with the node already carried
	# to its drop position, and an EDGE host's corner test reads the host's
	# world footprint: evaluated mid-carry the host already looks like it left
	# the corner, the corner reads as hosted by nothing, and the dependent
	# disappears from under the guard that exists to catch it. The question is
	# "if this node's record went away, would the corner still be hosted", so it
	# is answered against the placement the record still holds. Restored on
	# every exit below; this runs mid-carry and the caller owns that transform.
	var carried_transform := provider.global_transform
	provider.global_transform = p_record.transform
	for corner_node: Variant in corners.values():
		if not is_instance_valid(corner_node) or corner_node == provider:
			continue
		var corner_mount := placement_records.get(corner_node) as PlacementMount
		if corner_mount == null or corner_mount.type != PlacementMount.Type.CORNER:
			continue
		var profile: PlacementSnapProfile3D = \
			corner_mount.entry.snap_profile_3d if corner_mount.entry != null else null
		if profile == null or not profile.requires_attachment(settings):
			continue
		# Question 1, with nothing excluded: is this corner hosted at all? A
		# corner nothing holds is already stranded for reasons that are not
		# this node's business, so it must not make this node look load-bearing.
		if not PlacementValidation3D.corner_has_hosts(
				corner_mount.cell, corner_mount.corner, profile, p_corner_context):
			continue
		# Question 2, the counterfactual: with the provider excluded, does the
		# corner still have a host? A surviving host means the corner is not
		# this node's dependent and its move must not be refused.
		#
		# Restore on both exits: the context is caller-owned and shared with
		# the live validator, so leaving the exclusion set would corrupt every
		# later drop.
		p_corner_context.excluded_node = provider
		var hosted_without := PlacementValidation3D.corner_has_hosts(
			corner_mount.cell, corner_mount.corner, profile, p_corner_context)
		p_corner_context.excluded_node = null
		if not hosted_without:
			provider.global_transform = carried_transform
			return true
	p_corner_context.excluded_node = null
	provider.global_transform = carried_transform
	return false


## True when a live EDGE mount is supported only because [param p_record]'s
## node supplies its support. The EDGE counterpart of
## [method _has_live_corner_dependent], and the fourth dependent kind (#1529,
## round 3).
##
## An EDGE mount occupies an edge socket, but what actually holds it is the
## support underneath or beside it: floor under its span, or an accepting
## COLUMN occupant/overlay when the profile requires attachment. Neither is
## named by the socket, so the registry cannot tell from its own maps whether
## removing this node strands the mount, and reading `edges` alone would not
## help — every EDGE mount lives there, hosted or not. It asks the validator
## the same counterfactual a fresh placement runs: hosted now, and no longer
## hosted with this node excluded. The provider therefore may be the mount's
## cell occupant OR any overlay publishing an accepted family on that column.
##
## A mount that keeps support without this node is not its dependent and must
## not refuse its move, and a mount that is already unsupported for unrelated
## reasons must not make this node look load-bearing.
func _has_live_edge_dependent(
	p_record: PlacementWorldRecord,
	p_context: PlacementValidation3D.PlacementValidationContext3D,
) -> bool:
	if p_context == null or edges.is_empty():
		return false
	var provider := p_record.root() as Node3D
	if provider == null or not is_instance_valid(provider):
		return false
	for edge_key: Vector3i in edges.keys():
		var edge_node := edges[edge_key] as Node3D
		if not is_instance_valid(edge_node) or edge_node == provider:
			continue
		var mount := placement_records.get(edge_node) as PlacementMount
		if mount == null or mount.type != PlacementMount.Type.EDGE:
			continue
		var entry := mount.entry
		if entry == null or entry.snap_profile_3d == null:
			continue
		# Only mounts that DEMAND support can be stranded by losing it. An
		# anchor-only EDGE mount (no attachment, no span floor requirement)
		# stands on its own and is nobody's dependent.
		if not PlacementValidation3D.edge_requires_support(entry, p_context):
			continue
		# Question 1, with nothing excluded: is this mount supported at all? A
		# mount nothing holds is already stranded for reasons that are not this
		# node's business, so it must not make this node look load-bearing.
		if not PlacementValidation3D.edge_has_hosts(
			mount.cell, mount.edge, entry, p_context):
			continue
		# Question 2, the counterfactual: with the provider excluded, does the
		# mount still have support? A surviving occupant or overlay means the
		# mount is not this node's dependent and its move must not be refused.
		#
		# Restore on both exits: the context is caller-owned and shared with
		# the live validator, so leaving the exclusion set would corrupt every
		# later drop.
		p_context.excluded_node = provider
		var hosted_without := PlacementValidation3D.edge_has_hosts(
			mount.cell, mount.edge, entry, p_context)
		p_context.excluded_node = null
		if not hosted_without:
			return true
	return false


## True when a live CELL mount is supported only because [param p_record]'s
## node supplies its support. The fifth dependent kind (#1529, round 4), and
## the counterpart of [method _has_live_edge_dependent] for the CELL side of
## the house kit.
##
## A CELL mount names no support socket either: a wall-supported roof is held by
## family-"wall" EDGE walls standing near its footprint, a span-capping gable
## by a family-"roof" overlay, and an attachment-REQUIRED piece (a pillar on a
## floor) by an accepted-family COLUMN occupant or overlay beside it. None is in
## a map the registry can decide from, so it asks the validator the same
## counterfactual a fresh placement runs: supported now, and no longer supported
## with this node excluded. The provider may therefore be an EDGE wall, another
## CELL overlay, or the cell provider of an attachment-dependent piece.
##
## Only pieces that DEMAND support can be stranded by losing it; a plain CELL
## piece stands on its own anchor and is nobody's dependent. A piece that is
## already unsupported for unrelated reasons must not make this node look
## load-bearing, and a piece that keeps support without this node must not
## refuse its move.
func _has_live_cell_dependent(
	p_record: PlacementWorldRecord,
	p_context: PlacementValidation3D.PlacementValidationContext3D,
) -> bool:
	if p_context == null:
		return false
	var provider := p_record.root() as Node3D
	if provider == null or not is_instance_valid(provider):
		return false
	for node: Variant in placement_records.keys():
		if not is_instance_valid(node) or node == provider:
			continue
		var mount := placement_records[node] as PlacementMount
		if mount == null or mount.type != PlacementMount.Type.CELL:
			continue
		var entry := mount.entry
		if not PlacementValidation3D.cell_requires_support(entry, p_context):
			continue
		# Question 1, with nothing excluded: is this piece supported at all? A
		# piece nothing holds is already stranded for reasons that are not this
		# node's business, so it must not make this node look load-bearing.
		if not PlacementValidation3D.cell_has_hosts(
				mount.cell, entry, mount.yaw_steps, p_context):
			continue
		# Question 2, the counterfactual: with the provider excluded, does the
		# piece still have support? A surviving wall or roof means the piece is
		# not this node's dependent and its move must not be refused.
		#
		# Restore on both exits: the context is caller-owned and shared with the
		# live validator, so leaving the exclusion set would corrupt every later
		# drop.
		p_context.excluded_node = provider
		var hosted_without := PlacementValidation3D.cell_has_hosts(
			mount.cell, entry, mount.yaw_steps, p_context)
		p_context.excluded_node = null
		if not hosted_without:
			return true
	return false


## True when a live TOP mount is hosted only because [param p_record]'s node
## supplies its host. The sixth dependent kind (#1529, round 7), and the TOP
## counterpart of [method _has_live_cell_dependent].
##
## A wall-top socket names its host exactly — the EDGE wall under it — so that
## half is already the direct [code]tops[/code] read above. A CELL-CENTERED TOP
## socket names none: [method PlacementValidation3D.validate_top] runs two host
## stages on that one socket, a family-"floor" upper-story deck needing an
## opposite EDGE WALL PAIR and anything else (a ridge) an opposite TOP pair,
## both rejecting with TOP_REQUIRES_EDGE. The first cut of this guard tested
## the dependent's family against one family string and read only the tops map,
## so the edges-sourced half had no channel at all: moving a deck's host wall
## committed and stranded the deck on a socket whose opposite wall pair no
## longer existed. Same unreached-branch shape as rounds 2-5, one level up.
##
## It therefore asks the validator the same counterfactual a fresh placement
## runs, through [method PlacementValidation3D.top_has_hosts], which resolves
## both stages. The provider may therefore be an EDGE wall (a deck) or a
## wall-top piece (a ridge), and any family that can occupy the socket — the
## shipped ones measured are "floor", "ridge", "roof", "gable" and "wall" — is
## covered without this guard enumerating families.
##
## A mount that keeps its host without this node is not its dependent and must
## not refuse its move, and a mount already unsupported for unrelated reasons
## must not make this node look load-bearing.
func _has_live_top_dependent(
	p_record: PlacementWorldRecord,
	p_context: PlacementValidation3D.PlacementValidationContext3D,
) -> bool:
	if p_context == null:
		return false
	var provider := p_record.root() as Node3D
	if provider == null or not is_instance_valid(provider):
		return false
	for node: Variant in placement_records.keys():
		if not is_instance_valid(node) or node == provider:
			continue
		var mount := placement_records[node] as PlacementMount
		if mount == null or mount.type != PlacementMount.Type.TOP:
			continue
		var entry := mount.entry
		if entry == null:
			continue
		# Question 1, with nothing excluded: is this mount hosted at all? A
		# mount nothing holds is already stranded for reasons that are not this
		# node's business, so it must not make this node look load-bearing.
		if not PlacementValidation3D.top_has_hosts(
			mount.cell, mount.edge, entry, p_context):
			continue
		# Question 2, the counterfactual: with the provider excluded, does the
		# mount still have its host? A surviving wall or roof means the mount is
		# not this node's dependent and its move must not be refused.
		#
		# Restore on both exits: the context is caller-owned and shared with the
		# live validator, so leaving the exclusion set would corrupt every later
		# drop.
		p_context.excluded_node = provider
		var hosted_without := PlacementValidation3D.top_has_hosts(
			mount.cell, mount.edge, entry, p_context)
		p_context.excluded_node = null
		if not hosted_without:
			return true
	return false


## Drops entries whose node was freed without being unregistered.
func prune_invalid() -> void:
	for cell: Vector3i in occupied.keys():
		if not is_instance_valid(occupied[cell]):
			occupied.erase(cell)
			families.erase(cell)
	for edge_key: Vector3i in edges.keys():
		if not is_instance_valid(edges[edge_key]):
			edges.erase(edge_key)
			edge_families.erase(edge_key)
	for top_key: Vector3i in tops.keys():
		if not is_instance_valid(tops[top_key]):
			tops.erase(top_key)
			top_families.erase(top_key)
			top_stacks.erase(top_key)
	for top_key: Vector3i in top_stacks.keys():
		var cleaned: Array = []
		for node_variant: Variant in top_stacks[top_key] as Array:
			if is_instance_valid(node_variant):
				cleaned.append(node_variant)
		if cleaned.is_empty():
			top_stacks.erase(top_key)
		else:
			top_stacks[top_key] = cleaned
			tops[top_key] = cleaned[cleaned.size() - 1]
	for corner_key: Vector3i in corners.keys():
		if not is_instance_valid(corners[corner_key]):
			corners.erase(corner_key)
	for occupancy_key: Vector4i in face_occupancy.keys():
		if not is_instance_valid(face_occupancy[occupancy_key]):
			face_occupancy.erase(occupancy_key)
	var index := 0
	while index < placed_nodes.size():
		if not is_instance_valid(placed_nodes[index]):
			placed_nodes.remove_at(index)
		else:
			index += 1
	for node_variant: Variant in placement_records.keys():
		if not is_instance_valid(node_variant):
			placement_records.erase(node_variant)
	_rebuild_faces()


func clear() -> void:
	occupied.clear()
	families.clear()
	overlay_nodes.clear()
	placed_nodes.clear()
	edges.clear()
	edge_families.clear()
	corners.clear()
	faces.clear()
	face_families.clear()
	face_occupancy.clear()
	tops.clear()
	top_families.clear()
	top_stacks.clear()
	placement_records.clear()
	revision += 1


## A copy of the maps for [method restore_from]. Nodes are shared, not copied.
func snapshot() -> ObjectMountRegistry3D:
	var copy := ObjectMountRegistry3D.new()
	copy.restore_from(self)
	return copy


## Replaces this registry's maps with copies of [param p_other]'s.
func restore_from(p_other: ObjectMountRegistry3D) -> void:
	occupied = p_other.occupied.duplicate()
	families = p_other.families.duplicate()
	overlay_nodes = p_other.overlay_nodes.duplicate(true)
	placed_nodes = p_other.placed_nodes.duplicate()
	edges = p_other.edges.duplicate()
	edge_families = p_other.edge_families.duplicate()
	corners = p_other.corners.duplicate()
	face_occupancy = p_other.face_occupancy.duplicate()
	tops = p_other.tops.duplicate()
	top_families = p_other.top_families.duplicate()
	top_stacks = p_other.top_stacks.duplicate(true)
	placement_records = p_other.placement_records.duplicate()
	_rebuild_faces()


func _family_of(p_node: Node) -> StringName:
	var mount := mount_of(p_node)
	if mount != null and mount.entry != null and mount.entry.snap_profile_3d != null:
		return mount.entry.snap_profile_3d.family
	return &""


func _ridge_blocks(p_ridge_key: Vector3i, p_provider: Node3D) -> bool:
	return tops.has(p_ridge_key) and tops[p_ridge_key] != p_provider \
		and (top_families.get(p_ridge_key, &"") as StringName) == &"ridge"


func _rebuild_faces() -> void:
	var projection := FaceMountResolver3D.exposed_provider_faces(placement_records)
	faces = projection[&"faces"] as Dictionary
	face_families = projection[&"families"] as Dictionary
	revision += 1
