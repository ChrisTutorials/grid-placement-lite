## Coordinates the 3D placement-world restore boundary.
##
## Persistence supplies one validated batch. This coordinator stages every root,
## validates GRID and SMOOTH evidence together, replaces one generation, binds
## callbacks, and restores the complete previous projection set if any step
## fails. EDGE/FACE mounts remain authoritative records but deliberately carry
## no cross-mode AABB evidence: mount-versus-SMOOTH physical overlap is not
## certified until authored mount bounds exist.
class_name PlacementWorldRestoreCoordinator3D
extends PlacementWorldRestoreCoordinator

var grid_service: ObjectPlacementService3D
var smooth_registry: SmoothOccupancyRegistry3D
var socket_registry: SmoothSocketRegistry3D
var objects_parent: Node3D
var grid_map: GridMap


func configure(
	p_world_registry: PlacementWorldRegistry,
	p_grid_service: ObjectPlacementService3D,
	p_smooth_registry: SmoothOccupancyRegistry3D,
	p_objects_parent: Node3D,
	p_grid_map: GridMap,
	p_socket_registry: SmoothSocketRegistry3D = null,
) -> void:
	world_registry = p_world_registry
	grid_service = p_grid_service
	smooth_registry = p_smooth_registry
	objects_parent = p_objects_parent
	grid_map = p_grid_map
	socket_registry = p_socket_registry
	if socket_registry == null and world_registry != null:
		socket_registry = world_registry.smooth_sockets_3d
	if smooth_registry != null:
		smooth_registry.world_registry = p_world_registry


## Live records the save does not own: null scene_entry means scene-managed
## content (dressing/props), which the save pass skips and restore carries.
func _scene_owned_records() -> Array[PlacementWorldRecord]:
	var owned: Array[PlacementWorldRecord] = []
	if world_registry == null:
		return owned
	for root: Node3D in world_registry.get_roots():
		if root == null or not is_instance_valid(root):
			continue
		var record := world_registry.get_record_for_root(root)
		if record != null and record.scene_entry == null:
			owned.append(record)
	return owned


## Live roots the SCENE authored: nodes outside [member objects_parent], which
## no save state can rehydrate because no persisted root is a child of it.
##
## These must never be freed by a restore. The scene owns their lifetime and
## re-registers them itself (the 3D demo's `Demo3DDressing` walks its own prop
## nodes on `placed_objects_restored`). Freeing one deletes live scene content
## and leaves that re-registration holding only freed nodes, so the props are
## gone from the world and stay gone after every later load.
func _scene_authored_roots() -> Array[Node]:
	var roots: Array[Node] = []
	if world_registry == null or objects_parent == null:
		return roots
	for root: Node3D in world_registry.get_roots():
		if root == null or not is_instance_valid(root):
			continue
		if not objects_parent.is_ancestor_of(root):
			roots.append(root)
	return roots


## Restores placed states and GridMap cell data as one transaction.
## [param p_grid_states] contains dictionaries with x, y, z, item, and optional
## orientation values. When [param p_full_grid_snapshot] is true, the map is
## cleared before those cells are applied; otherwise, unsaved cells remain.
## Returns a Result with restored nodes on success, or a failed Result after
## rolling back when the input or commit is invalid.
func restore(
	p_placed_states: Array,
	p_grid_states: Array,
	p_full_grid_snapshot: bool,
	p_old_roots: Array = [],
) -> PlacementWorldRestoreCoordinator.Result:
	var failure := PlacementWorldRestoreCoordinator.Result.new()
	if world_registry == null or objects_parent == null or not is_instance_valid(objects_parent):
		return failure
	if not PlacementWorldRegistry.validate_saved_states(p_placed_states):
		return failure
	if not _valid_grid_states(p_grid_states):
		return failure
	if not _adapters_available_for_states(p_placed_states, p_grid_states):
		return failure

	var staging := Node3D.new()
	var plans: Array[Plan] = []
	if not _stage_plans(p_placed_states, staging, plans):
		staging.free()
		return failure

	plans = _sort_plans(plans)
	var prepared_records := _plan_records(plans)
	# Scene-owned records (null scene_entry: dressing/props the scene manages,
	# never the save — the save pass skips them) ride through the wipe and
	# re-commit with the restored batch. Validated together so a carried
	# record can never collide with what the save rehydrates.
	var carried := _scene_owned_records()
	prepared_records.append_array(carried)
	if not world_registry.validate_record_batch(prepared_records) \
		or not _validate_projection_plan(plans):
		staging.free()
		return failure

	var old_world := world_registry.snapshot_state()
	var old_grid: ObjectMountRegistry3D = grid_service.snapshot_placement_state() if grid_service != null else null
	var old_smooth: Array[SmoothOccupancyRegistry.Entry] = []
	if smooth_registry != null:
		old_smooth = smooth_registry.snapshot_state()
	var old_sockets: Array[SmoothSocketRegistry3D.Socket] = []
	if socket_registry != null:
		old_sockets = socket_registry.snapshot_state()
	var old_grid_map := _snapshot_grid_map()
	var old_roots := _collect_old_roots(p_old_roots, world_registry.get_roots())
	# Carried scene-owned roots are never freed: no restore plan rehydrates
	# them, so freeing would delete live scene content (the forest).
	for carried_record: PlacementWorldRecord in carried:
		old_roots.erase(carried_record.root())
	# Roots the SCENE authored are never freed either, and unlike the carried
	# set above their records are NOT re-committed here: the restore rehydrates
	# their copy from the save under [member objects_parent]. Freeing the
	# authored original would delete live scene content and leave the scene's
	# own re-registration pass holding only freed nodes, so after one load the
	# props exist solely as rehydrated copies and a second load drops them for
	# good. Keeping the originals alive is what makes a load idempotent.
	for scene_root: Node in _scene_authored_roots():
		old_roots.erase(scene_root)

	# The old generation stays untouched until every staged root has passed the
	# incoming validation above. From this point on, every failure enters the
	# single rollback branch below.
	if grid_service != null:
		grid_service._clear_local_placement_registries()
	if smooth_registry != null:
		smooth_registry.clear_all()
	if socket_registry != null:
		socket_registry.clear()
	world_registry.clear()

	for plan in plans:
		var node := plan.node as Node3D
		staging.remove_child(node)
		objects_parent.add_child(node)
		node.global_transform = plan.record.transform

	var commit_ok := true
	for plan in plans:
		if not plan.is_smooth():
			if not plan.mount._apply_to_local(grid_service, plan.node as Node3D, plan.entry):
				commit_ok = false
				break
		else:
			if not _commit_smooth_plan(plan):
				commit_ok = false
				break

	if commit_ok:
		commit_ok = _bind_restored_smooth_sockets(plans)
	if commit_ok:
		commit_ok = _apply_grid_states(p_grid_states, p_full_grid_snapshot)
	if commit_ok:
		commit_ok = world_registry.replace_records(prepared_records)
	if not commit_ok:
		if not _rollback(plans, staging, old_world, old_grid, old_smooth, old_sockets, old_grid_map):
			PlacementLogger.error("PlacementWorldRestoreCoordinator3D: rollback could not restore every projection")
		return failure

	return _finish(plans, staging, old_roots)


func _prepare_plan(p_state: Dictionary, p_node: Node) -> Plan:
	var node := p_node as Node3D
	if node == null:
		return null
	var components: Array[Node] = node.find_children("", "SceneEntryInstance", true, false)
	if components.is_empty():
		return null
	var instance := components[0] as SceneEntryInstance
	var entry := instance.scene_entry if instance != null else null
	if entry == null or not SceneEntryInstance.is_valid_placement_instance_id(instance.placement_instance_id):
		return null
	var world_data := p_state.get(SceneEntryInstance.Names.WORLD_RECORD, {}) as Dictionary
	var mode_name := str(world_data.get(
		SceneEntryInstance.Names.COORDINATE_MODE, PlacementWorldRecord.COORDINATE_MODE_GRID))
	if not PlacementWorldRecord.is_wire_coordinate_mode(mode_name):
		return null
	var mode := PlacementWorldRecord.coordinate_mode_from_wire(mode_name)
	if mode == PlacementWorldRecord.CoordinateMode.GRID and grid_service == null:
		return null
	var transform := objects_parent.global_transform * node.transform
	if not _saved_world_matches(world_data, instance.placement_instance_id, transform):
		return null
	var projection: _Projection
	if mode == PlacementWorldRecord.CoordinateMode.GRID:
		var mount_data := world_data.get(SceneEntryInstance.Names.MOUNT, p_state.get(SceneEntryInstance.Names.MOUNT, {})) as Dictionary
		projection = _grid_projection(PlacementMount.from_dict(mount_data), entry, transform)
	else:
		projection = _smooth_projection(node, entry, transform, str(world_data.get(SceneEntryInstance.Names.SMOOTH_CONSUMED, "")))
	if projection == null:
		return null
	# Identity registers first, as on a live commit.
	var projections := PlacementWorldProjections.from_variant(projection.projections)
	projections.identity_lookup = instance.placement_instance_id
	var record := PlacementWorldRecord.new(
		instance.placement_instance_id,
		node,
		entry,
		PlacementWorldRecord.Dimension.THREE_D,
		mode,
		projection.mount.to_dict() if projection.mount != null else {},
		projection.evidence,
		0,
		transform,
		projections,
		_on_restored_root_exiting,
	)
	return Plan.new(node, entry, record, projection.mount)


## A restored record's mount, cross-mode evidence (an AABB, or null for
## sockets and overlays) and projections.
class _Projection:
	extends RefCounted
	var mount: PlacementMount
	var evidence: Variant
	var projections: PlacementWorldProjections = PlacementWorldProjections.new()


## True when the saved id, world transform and orientation (each optional)
## agree with the staged node.
func _saved_world_matches(p_world_data: Dictionary, p_id: StringName, p_transform: Transform3D) -> bool:
	if p_world_data.has(SceneEntryInstance.Names.PLACEMENT_INSTANCE_ID) \
		and StringName(str(p_world_data[SceneEntryInstance.Names.PLACEMENT_INSTANCE_ID])) != p_id:
		return false
	if p_world_data.has(SceneEntryInstance.Names.TRANSFORM):
		var saved_world_transform := str_to_var(str(p_world_data[SceneEntryInstance.Names.TRANSFORM]))
		if not saved_world_transform is Transform3D \
			or not _transforms_match(p_transform, saved_world_transform as Transform3D):
			return false
	if p_world_data.has(SceneEntryInstance.Names.ORIENTATION):
		var saved_orientation := str_to_var(str(p_world_data[SceneEntryInstance.Names.ORIENTATION]))
		if not saved_orientation is Basis \
			or not p_transform.basis.is_equal_approx(saved_orientation as Basis):
			return false
	return true


func _grid_projection(p_mount: PlacementMount, p_entry: ScenePlacementEntry, p_transform: Transform3D) -> _Projection:
	var mount := p_mount
	var yaw_steps := _yaw_steps(p_transform.basis.get_euler().y)
	if mount == null:
		# The staged node is not parented under objects_parent yet. Use the
		# eventual world-space position so transformed parents reconstruct old
		# saves in the correct GRID column.
		var legacy_cell := grid_service.cell_from_world_point(p_transform.origin)
		if legacy_cell == ObjectPlacementService3D.MISS:
			return null
		mount = PlacementMount.for_cell(legacy_cell, p_entry, yaw_steps)
	if not _valid_mount(mount):
		return null
	if mount.type == PlacementMount.Type.CELL and mount.yaw_steps < 0:
		mount = PlacementMount.for_cell(mount.cell, p_entry, yaw_steps)
	var projection := _Projection.new()
	projection.mount = mount
	var projections := projection.projections
	if mount.type != PlacementMount.Type.CELL:
		projections.mount_socket = mount.to_dict()
	match mount.type:
		PlacementMount.Type.CELL:
			# Overlays carry null evidence, exactly like a live commit: batch
			# validation rejects overlapping AABBs, and stacked overlays
			# legally overlap.
			var cell_profile: PlacementSnapProfile3D = p_entry.snap_profile_3d
			if cell_profile == null or cell_profile.occupy_columns:
				var aabb := grid_service.world_aabb_for_mount(mount, p_entry)
				if aabb.size == Vector3.ZERO:
					return null
				projection.evidence = aabb
			projections.grid_occupancy = ObjectPlacementGeometry3D.footprint_cells(mount.cell, p_entry, mount.yaw_steps)
			projections.mount_socket = mount.to_dict()
		PlacementMount.Type.EDGE:
			projections.edge_socket = ObjectPlacementGeometry3D.edge_key(mount.cell, mount.edge)
			projections.has_edge_socket = true
		PlacementMount.Type.FACE:
			projections.face_socket = ObjectPlacementGeometry3D.face_occupancy_key(mount.cell, mount.face_normal, ObjectPlacementGeometry3D.mount_height_band(p_entry))
			projections.has_face_socket = true
		PlacementMount.Type.TOP:
			projections.top_socket = ObjectPlacementGeometry3D.top_key(mount.cell, mount.edge)
			projections.has_top_socket = true
		PlacementMount.Type.CORNER:
			projections.corner_socket = ObjectPlacementGeometry3D.corner_key(mount.cell, mount.corner)
			projections.has_corner_socket = true
	var provider_faces := FaceMountResolver3D.provider_face_keys_for_mount(mount, p_entry, mount.yaw_steps)
	if not provider_faces.is_empty():
		projections.mount_provider_faces.assign(provider_faces)
	return projection


func _smooth_projection(
	p_node: Node3D, p_entry: ScenePlacementEntry, p_transform: Transform3D, p_saved_consumed: String
) -> _Projection:
	var footprint := p_entry.footprint_3d_world
	if not SmoothPlacementService3D._is_positive_footprint(footprint) \
		or not p_transform.is_finite():
		return null
	var position := p_transform.origin
	var yaw := p_transform.basis.get_euler().y
	var projection := _Projection.new()
	projection.evidence = SmoothPlacementService3D.world_aabb(position, footprint, yaw)
	projection.projections.smooth_occupancy = SmoothOccupancyRegistry3D.Entry3D.new(p_node, footprint, position, yaw)
	if not p_saved_consumed.is_empty():
		projection.projections.smooth_consumed = p_saved_consumed
		projection.projections.has_smooth_consumed = true
	return projection


func _commit_smooth_plan(p_plan: Plan) -> bool:
	if smooth_registry == null:
		return false
	var node := p_plan.node as Node3D
	var entry := p_plan.entry
	var record := p_plan.record
	var projection := record.projections.get_projection(&"smooth_occupancy") as SmoothOccupancyRegistry3D.Entry3D
	var position := projection.position
	var footprint := projection.footprint
	var yaw := projection.rotation_yaw
	if not smooth_registry.register(node, position, footprint, yaw):
		return false
	if socket_registry != null:
		SmoothSocketResolver3D.publish_for(
			socket_registry,
			String(record.placement_instance_id),
			position,
			yaw,
			footprint,
			entry.snap_profile_3d)
	return true


func _bind_restored_smooth_sockets(p_plans: Array[Plan]) -> bool:
	if socket_registry == null:
		return p_plans.all(func(plan: Plan) -> bool: return str(plan.record.projections.get_projection(&"smooth_consumed", "")).is_empty())
	# Publish GRID providers too, before binding any consumer (save order is arbitrary).
	for plan in p_plans:
		if not plan.is_smooth():
			var transform: Transform3D = plan.record.transform
			SmoothSocketResolver3D.publish_for(socket_registry, String(plan.record.placement_instance_id),
				transform.origin, transform.basis.get_euler().y, plan.entry.footprint_3d_world, plan.entry.snap_profile_3d)
	for plan in p_plans:
		if not plan.is_smooth():
			continue
		var record := plan.record
		var consumed := str(record.projections.get_projection(&"smooth_consumed", ""))
		if consumed.is_empty():
			continue
		var instance_id := String(record.placement_instance_id)
		if not socket_registry.occupy(consumed, instance_id):
			return false
		var consumed_row := socket_registry.get_socket(consumed)
		if consumed_row.provider_id == instance_id:
			return false
		socket_registry.occupy_nearest_owned(
			consumed_row.origin,
			instance_id,
			instance_id,
			SmoothSocketResolver3D.TOUCHING_RADIUS,
		)
	return true


func _on_restored_root_exiting(p_record: PlacementWorldRecord, p_force: bool = false) -> bool:
	if p_record == null or world_registry == null:
		return false
	var node := p_record.root() as Node3D
	if p_record.coordinate_mode == PlacementWorldRecord.CoordinateMode.GRID:
		if grid_service == null:
			return false
		if node == null:
			grid_service.get_mounts().prune_invalid()
			return true
		var grid_snapshot := grid_service.snapshot_placement_state()
		return world_registry.remove_transaction(
			p_record.placement_instance_id,
			_remove_grid_projection.bind(node, p_force),
			_restore_grid_projection.bind(grid_snapshot),
			p_record.generation,
			p_force)
	if smooth_registry == null:
		return false
	if node == null:
		smooth_registry.clear_invalid_entries()
		return true
	var snapshot := smooth_registry.snapshot_state()
	var sockets: Array[SmoothSocketRegistry3D.Socket] = socket_registry.snapshot_state() if socket_registry != null else []
	return world_registry.remove_transaction(
		p_record.placement_instance_id,
		_remove_smooth_projection.bind(node),
		_restore_smooth_projection.bind(snapshot, sockets),
		p_record.generation,
		p_force)


func _remove_grid_projection(
	p_record: PlacementWorldRecord,
	p_node: Node3D,
	p_force: bool = false,
) -> bool:
	return grid_service._remove_local_projection_for_record(p_record, p_node, p_force)


func _restore_grid_projection(
	_p_record: PlacementWorldRecord,
	p_snapshot: ObjectMountRegistry3D,
) -> bool:
	return grid_service.restore_placement_state(p_snapshot)


func _remove_smooth_projection(
	p_record: PlacementWorldRecord,
	p_node: Node3D,
) -> bool:
	if socket_registry != null and p_record != null:
		var instance_id := String(p_record.placement_instance_id)
		socket_registry.release_consumer(instance_id)
		socket_registry.unpublish_provider(instance_id)
	return smooth_registry.unregister(p_node)


func _restore_smooth_projection(
	_p_record: PlacementWorldRecord,
	p_snapshot: Array[SmoothOccupancyRegistry.Entry],
	p_sockets: Array[SmoothSocketRegistry3D.Socket],
) -> bool:
	var sockets_ok := socket_registry == null or socket_registry.restore_state(p_sockets)
	return smooth_registry.restore_state(p_snapshot) and sockets_ok


func _rollback(
	p_plans: Array[Plan],
	p_staging: Node3D,
	p_old_world: PlacementWorldRegistry.Snapshot,
	p_old_grid: ObjectMountRegistry3D,
	p_old_smooth: Array[SmoothOccupancyRegistry.Entry],
	p_old_sockets: Array[SmoothSocketRegistry3D.Socket],
	p_old_grid_map: Array,
) -> bool:
	# Disconnect the new generation before freeing staged nodes. Their exit
	# callbacks must not observe a half-rolled-back projection set.
	if grid_service != null:
		grid_service._clear_local_placement_registries()
	if smooth_registry != null:
		smooth_registry.clear_all()
	if socket_registry != null:
		socket_registry.clear()
	world_registry.clear()
	_free_staged(p_plans, p_staging)
	_restore_grid_map(p_old_grid_map)
	var rollback_ok := true
	if grid_service != null:
		rollback_ok = grid_service.restore_placement_state(p_old_grid) and rollback_ok
	if smooth_registry != null:
		rollback_ok = smooth_registry.restore_state(p_old_smooth) and rollback_ok
	if socket_registry != null:
		rollback_ok = socket_registry.restore_state(p_old_sockets) and rollback_ok
	rollback_ok = world_registry.restore_state(p_old_world) and rollback_ok
	return rollback_ok


func _valid_mount(p_mount: PlacementMount) -> bool:
	if p_mount == null:
		return false
	match p_mount.type:
		PlacementMount.Type.CELL:
			return p_mount.yaw_steps >= -1 and p_mount.yaw_steps < 4
		PlacementMount.Type.EDGE:
			return absi(p_mount.edge.x) + absi(p_mount.edge.z) == 1 and p_mount.edge.y == 0
		PlacementMount.Type.FACE:
			return ObjectPlacementGeometry3D.is_cardinal_face_normal(p_mount.face_normal)
		PlacementMount.Type.TOP:
			return ObjectPlacementGeometry3D.is_top_edge(p_mount.edge)
		PlacementMount.Type.CORNER:
			return ObjectPlacementGeometry3D.is_cell_corner(p_mount.corner)
		_:
			return true


func _validate_projection_plan(p_plans: Array[Plan]) -> bool:
	var cells: Dictionary = {}
	var edges: Dictionary = {}
	var faces: Dictionary = {}
	var tops: Dictionary = {}
	var corners: Dictionary = {}
	for plan in p_plans:
		if plan.is_smooth():
			continue
		var mount := plan.mount
		var entry := plan.entry
		match mount.type:
			PlacementMount.Type.CELL:
				# Occupancy claims come only from column-occupying plans (same
				# rule the service commits by: null profile or occupy_columns).
				# Non-occupying overlays (floors under roofs, E+W slope pairs)
				# legally share columns with occupants and each other, so they
				# neither claim nor conflict.
				var cell_profile: PlacementSnapProfile3D = entry.snap_profile_3d if entry != null else null
				var cell_occupies := cell_profile == null or cell_profile.occupy_columns
				for cell: Vector3i in ObjectPlacementGeometry3D.footprint_cells(
					mount.cell, entry, mount.yaw_steps):
					if cell_occupies:
						if cells.has(cell):
							return false
						cells[cell] = true
			PlacementMount.Type.EDGE:
				var edge_key := ObjectPlacementGeometry3D.edge_key(mount.cell, mount.edge)
				if edges.has(edge_key):
					return false
				edges[edge_key] = true
			PlacementMount.Type.FACE:
				var face_key := ObjectPlacementGeometry3D.face_occupancy_key(
					mount.cell, mount.face_normal, ObjectPlacementGeometry3D.mount_height_band(entry))
				if faces.has(face_key):
					return false
				faces[face_key] = true
			PlacementMount.Type.TOP:
				var top_key := ObjectPlacementGeometry3D.top_key(mount.cell, mount.edge)
				var profile: PlacementSnapProfile3D = entry.snap_profile_3d if entry != null else null
				var family: StringName = profile.family if profile != null else &""
				if tops.has(top_key):
					var existing: StringName = tops[top_key] as StringName
					var can_stack := (
						existing == &"wall"
						and profile != null
						and profile.accepts_family(&"wall")
					)
					if not can_stack:
						return false
				tops[top_key] = family
			PlacementMount.Type.CORNER:
				var corner_key := ObjectPlacementGeometry3D.corner_key(mount.cell, mount.corner)
				if corners.has(corner_key):
					return false
				corners[corner_key] = true
	return true


static func _yaw_steps(p_yaw: float) -> int:
	return posmod(roundi(-rad_to_deg(p_yaw) / 90.0), 4)


static func _transforms_match(p_left: Transform3D, p_right: Transform3D) -> bool:
	return p_left.origin.is_equal_approx(p_right.origin) \
		and p_left.basis.is_equal_approx(p_right.basis)


func _sort_plans(p_plans: Array[Plan]) -> Array[Plan]:
	var sorted: Array[Plan] = []
	for mount_type: int in [
		PlacementMount.Type.CELL, PlacementMount.Type.EDGE,
		PlacementMount.Type.FACE, PlacementMount.Type.CORNER,
	]:
		for plan in p_plans:
			var type := plan.mount.type if plan.mount != null else PlacementMount.Type.CELL
			if not plan.is_smooth() and type == mount_type:
				sorted.append(plan)
	# TOP walls must rehydrate before roofs/gables on the same key.
	for family_name: StringName in [&"wall", &"floor", &"roof", &"gable", &"ridge"]:
		for plan in p_plans:
			if _is_grid_top_family(plan, family_name):
				sorted.append(plan)
	for plan in p_plans:
		if not plan.is_smooth() and plan.mount != null \
				and plan.mount.type == PlacementMount.Type.TOP and not sorted.has(plan):
			sorted.append(plan)
	for plan in p_plans:
		if plan.is_smooth():
			sorted.append(plan)
	return sorted


func _is_grid_top_family(p_plan: Plan, p_family: StringName) -> bool:
	if p_plan.is_smooth() or p_plan.mount == null or p_plan.mount.type != PlacementMount.Type.TOP:
		return false
	if p_plan.entry == null or p_plan.entry.snap_profile_3d == null:
		return p_family == &""
	return p_plan.entry.snap_profile_3d.family == p_family


func _valid_grid_states(p_states: Array) -> bool:
	for raw_state: Variant in p_states:
		if not raw_state is Dictionary:
			return false
		var state := raw_state as Dictionary
		for key: String in ["x", "y", "z", "item"]:
			if not state.has(key) or not _is_integer_value(state[key]):
				return false
		if state.has("orientation") and not _is_integer_value(state["orientation"]):
			return false
	return true


static func _is_integer_value(p_value: Variant) -> bool:
	if p_value is int:
		return true
	if p_value is float:
		return is_equal_approx(float(p_value), roundf(float(p_value)))
	return false


func _adapters_available_for_states(p_states: Array, p_grid_states: Array) -> bool:
	if not p_grid_states.is_empty() and grid_map == null:
		return false
	for raw_state: Variant in p_states:
		var state := raw_state as Dictionary
		var world_data := state.get(SceneEntryInstance.Names.WORLD_RECORD, {}) as Dictionary
		var mode := str(world_data.get(
			SceneEntryInstance.Names.COORDINATE_MODE, PlacementWorldRecord.COORDINATE_MODE_GRID))
		if mode == PlacementWorldRecord.COORDINATE_MODE_GRID and grid_service == null:
			return false
		if mode == PlacementWorldRecord.COORDINATE_MODE_SMOOTH and smooth_registry == null:
			return false
	return true


func _apply_grid_states(p_states: Array, p_full_snapshot: bool) -> bool:
	if grid_map == null:
		return p_states.is_empty()
	if p_full_snapshot:
		grid_map.clear()
	for raw_state: Variant in p_states:
		var state := raw_state as Dictionary
		grid_map.set_cell_item(
			Vector3i(int(state["x"]), int(state["y"]), int(state["z"])),
			int(state["item"]), int(state.get("orientation", 0)))
	return true


func _snapshot_grid_map() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if grid_map == null:
		return result
	for cell: Vector3i in grid_map.get_used_cells():
		result.append({
			"x": cell.x,
			"y": cell.y,
			"z": cell.z,
			"item": grid_map.get_cell_item(cell),
			"orientation": grid_map.get_cell_item_orientation(cell),
		})
	return result


func _restore_grid_map(p_states: Array) -> void:
	if grid_map == null:
		return
	grid_map.clear()
	for state: Dictionary in p_states:
		grid_map.set_cell_item(
			Vector3i(int(state["x"]), int(state["y"]), int(state["z"])),
			int(state["item"]), int(state.get("orientation", 0)))
