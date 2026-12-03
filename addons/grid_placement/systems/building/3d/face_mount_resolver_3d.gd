## FACE-mount mate policy for 3D object placement (declared-socket design).
##
## Stateful placement state lives in [ObjectPlacementService3D]; this class is
## the pure policy layer the service consults. Everything here is static and
## side-effect free: the caller supplies the face's provider node, the entry,
## and the grid context, and gets back a typed decision.
##
## Resolution contract: when the provider wall carries a declared FaceSocket
## node AND the consumer entry's [PlacementSnapProfile3D] names its
## face_mount_anchor child, the returned transform is the exact socket mate
## (socket · anchor⁻¹) so the piece sits flush on the authored face plane by
## construction. Otherwise the legacy cell-derived face plane serves the
## mount and [member Resolution.socket_declared] is false, so callers can
## log/verify which path served the transform.
class_name FaceMountResolver3D
extends RefCounted


## Consumer root-to-anchor local chain per (packed scene, anchor name). The
## socket mate only needs that scene-authored chain, which is immutable within
## a session — caching it here keeps FACE preview hovers from instantiating
## the consumer model on every mouse move. One instantiate per entry populates
## the cache; every later resolve is pure transform math.
static var _anchor_local_cache: Dictionary[String, ObjectPlacementGeometry3D.FoundTransform] = {}


## Typed result of one FACE-mount resolution.
class Resolution:
	extends RefCounted

	## World-space transform the consumer should be mounted at.
	var transform: Transform3D = Transform3D()
	## True when [member transform] is an exact declared-socket mate; false
	## when the legacy cell-derived fallback served the mount.
	var socket_declared: bool = false


## Resolves the FACE-mount transform for one placement attempt.
##
## [param p_provider] The node that registered the requested face, or null
## when the face is unregistered (always takes the fallback).
## [param p_entry] The consumer entry being mounted; may be null only when
## no snap profile is in play.
static func resolve(
	p_cell: Vector3i,
	p_face_normal: Vector3i,
	p_entry: ScenePlacementEntry,
	p_grid: GridMap,
	p_settings: ObjectPlacementSettings3D,
	p_provider: Node3D,
) -> Resolution:
	if p_provider != null:
		var socket := ObjectPlacementGeometry3D.declared_face_socket(p_provider)
		var anchor_name: StringName = (
			p_entry.snap_profile_3d.face_mount_anchor
			if p_entry != null and p_entry.snap_profile_3d != null
			else &""
		)
		var outward_first: bool = (
			p_entry.snap_profile_3d.face_mount_outward
			if p_entry != null and p_entry.snap_profile_3d != null
			else false
		)
		if socket != null and not anchor_name.is_empty():
			# The provider authors ONE canonical socket. Derive the socket
			# for the requested face via derived_face_mount_transform_for_anchor_local
			# (per-face sockets first; yaw derivation ONLY behind the
			# provider's explicit face_socket_symmetric opt-in, never
			# inferred). The consumer chain is cached per entry, so hovers
			# never instantiate the consumer model.
			var chain := _consumer_anchor_chain(p_entry, String(anchor_name))
			if chain != null:
				var mate := ObjectPlacementGeometry3D.derived_face_mount_transform_for_anchor_local(
					p_provider, socket, chain.transform, p_face_normal,
					p_cell, p_grid, outward_first)
				if mate != Transform3D():
					var exact := Resolution.new()
					exact.transform = mate
					exact.socket_declared = true
					return exact
	var fallback := Resolution.new()
	fallback.transform = ObjectPlacementGeometry3D.cell_derived_face_transform(
		p_cell, p_face_normal, p_grid, p_settings, p_entry)
	return fallback


## Cached root-to-anchor local chain for [param p_entry]'s consumer scene.
## Returns null (and the caller falls back to cell-derived math) when the
## entry, scene, or anchor declaration is missing. Misses are cached too.
static func _consumer_anchor_chain(
	p_entry: ScenePlacementEntry,
	p_anchor_name: String,
) -> ObjectPlacementGeometry3D.FoundTransform:
	if p_entry == null or p_entry.packed_scene == null or p_anchor_name.is_empty():
		return null
	var key := "%s|%s" % [p_entry.packed_scene.resource_path, p_anchor_name]
	if _anchor_local_cache.has(key):
		return _anchor_local_cache[key]
	var tmp: Node3D = p_entry.packed_scene.instantiate() as Node3D
	if tmp == null:
		_anchor_local_cache[key] = null
		return null
	var chain := ObjectPlacementGeometry3D.consumer_anchor_local(tmp, p_anchor_name)
	tmp.free()
	_anchor_local_cache[key] = chain
	return chain


## The face keys a committed mount projects onto: every exposed face of a
## CELL mount's footprint, or the mounted face of an EDGE mount. Empty for
## mounts that do not provide mount faces (or null mount/entry).
static func provider_face_keys_for_mount(
	p_mount: PlacementMount,
	p_entry: ScenePlacementEntry,
	p_yaw_steps: int = -1,
) -> Array[Vector3i]:
	var result: Array[Vector3i] = []
	if p_mount == null or p_entry == null or p_entry.snap_profile_3d == null \
		or not p_entry.snap_profile_3d.provides_mount_faces:
		return result
	match p_mount.type:
		PlacementMount.Type.CELL:
			var yaw_steps := p_mount.yaw_steps
			if yaw_steps < 0:
				yaw_steps = p_yaw_steps if p_yaw_steps >= 0 else 0
			var cells := ObjectPlacementGeometry3D.footprint_cells(
				p_mount.cell, p_entry, yaw_steps)
			for cell: Vector3i in cells:
				for normal: Vector3i in ObjectPlacementGeometry3D.CARDINAL_FACE_NORMALS:
					if cells.has(cell + normal):
						continue
					result.append(ObjectPlacementGeometry3D.face_key(cell, normal))
		PlacementMount.Type.EDGE:
			result.append(ObjectPlacementGeometry3D.face_key(p_mount.cell, p_mount.edge))
	return result


## Provider-topology policy: a canonical face key may have two compatible
## providers on opposite sides of the same boundary; that boundary becomes an
## internal seam rather than rejecting the second wall. More than two providers
## on one lattice face is impossible for a valid modular boundary and fails closed.
static func can_share_provider_face(
	p_records: Dictionary,
	p_face_key: Vector3i,
	p_candidate_profile: PlacementSnapProfile3D,
	p_exclude_node: Node3D = null,
) -> bool:
	if p_candidate_profile == null or not p_candidate_profile.provides_mount_faces:
		return false
	var providers := _providers_for_face(p_records, p_face_key, p_exclude_node)
	if providers.size() >= 2:
		return false
	for provider: Dictionary in providers:
		var family: StringName = provider.get(&"family", &"") as StringName
		if family.is_empty() or (
				family != p_candidate_profile.family
				and not p_candidate_profile.accepts_family(family)):
			return false
	return true


## Derives the currently mountable face surface from committed provider records.
## Exactly one provider exposes a face. Two providers sharing the canonical key
## suppress that internal boundary; removing either provider exposes the survivor
## again on the next rebuild. The placement records remain the authority, so this
## projection is deterministic across commit, move, rollback, and restore.
static func exposed_provider_faces(p_records: Dictionary) -> Dictionary:
	var buckets: Dictionary = {}
	for node_variant: Variant in p_records.keys():
		# A freed Object key can remain in the authoritative record map while a
		# dependent FACE mount keeps that record alive. Validate the Object before
		# casting so cleanup/projection rebuilds do not error on the freed key.
		if node_variant == null or not is_instance_valid(node_variant):
			continue
		var node := node_variant as Node3D
		if node == null:
			continue
		var mount := p_records.get(node_variant) as PlacementMount
		if mount == null or mount.entry == null or mount.entry.snap_profile_3d == null:
			continue
		var profile: PlacementSnapProfile3D = mount.entry.snap_profile_3d
		if not profile.provides_mount_faces:
			continue
		for key: Vector3i in provider_face_keys_for_mount(mount, mount.entry):
			var providers: Array = buckets.get(key, []) as Array
			providers.append({&"node": node, &"family": profile.family})
			buckets[key] = providers
	var faces: Dictionary = {}
	var families: Dictionary = {}
	for key_variant: Variant in buckets.keys():
		var providers: Array = buckets[key_variant] as Array
		if providers.size() != 1:
			continue
		var provider := providers[0] as Dictionary
		faces[key_variant] = provider.get(&"node")
		families[key_variant] = provider.get(&"family", &"")
	return {&"faces": faces, &"families": families}


static func _providers_for_face(
	p_records: Dictionary,
	p_face_key: Vector3i,
	p_exclude_node: Node3D,
) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for node_variant: Variant in p_records.keys():
		if node_variant == null or not is_instance_valid(node_variant):
			continue
		var node := node_variant as Node3D
		if node == null or node == p_exclude_node:
			continue
		var mount := p_records.get(node_variant) as PlacementMount
		if mount == null or mount.entry == null or mount.entry.snap_profile_3d == null:
			continue
		var profile: PlacementSnapProfile3D = mount.entry.snap_profile_3d
		if not profile.provides_mount_faces \
				or not provider_face_keys_for_mount(mount, mount.entry).has(p_face_key):
			continue
		result.append({&"node": node, &"family": profile.family})
	return result
