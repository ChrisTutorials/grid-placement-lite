## Coordinates the 2D placement-world restore boundary.
##
## Both coordinate modes are staged from one save batch. The neutral world
## registry is replaced only after every node and smooth projection is ready;
## any failure restores the previous nodes, projection, and generation.
class_name PlacementWorldRestoreCoordinator2D
extends PlacementWorldRestoreCoordinator

var smooth_registry: SmoothOccupancyRegistry2D
var objects_parent: Node2D
## Optional shared 2D stacking-socket index. Injected by the host so a restored
## world and the live placement service read one ledger; null leaves surface
## stacking unmanaged here, exactly as before this field existed.
var surface_registry: ObjectSurfaceMountRegistry2D


func configure(
	p_world_registry: PlacementWorldRegistry,
	p_smooth_registry: SmoothOccupancyRegistry2D,
	p_objects_parent: Node2D,
	p_surface_registry: ObjectSurfaceMountRegistry2D = null,
) -> void:
	world_registry = p_world_registry
	smooth_registry = p_smooth_registry
	objects_parent = p_objects_parent
	surface_registry = p_surface_registry
	if smooth_registry != null:
		smooth_registry.world_registry = world_registry


## Restores placed states and their shared 2D occupancy/mount records as one
## transaction. Returns a Result with restored nodes on success, or a failed
## Result after rolling back when the input or commit is invalid.
func restore(p_states: Array, p_old_roots: Array = []) -> PlacementWorldRestoreCoordinator.Result:
	var failure := PlacementWorldRestoreCoordinator.Result.new()
	if world_registry == null or objects_parent == null \
		or not is_instance_valid(objects_parent):
		return failure
	if not PlacementWorldRegistry.validate_saved_states(p_states):
		return failure

	var staging := Node2D.new()
	var plans: Array[PlacementWorldRestoreCoordinator.Plan] = []
	if not _stage_plans(p_states, staging, plans):
		staging.free()
		return failure
	var prepared_records := _plan_records(plans)
	if not world_registry.validate_record_batch(prepared_records):
		staging.free()
		return failure

	var old_world := world_registry.snapshot_state()
	var old_smooth: Array[SmoothOccupancyRegistry.Entry] = []
	if smooth_registry != null:
		old_smooth = smooth_registry.snapshot_state()
	var old_roots := _collect_old_roots(p_old_roots, world_registry.get_roots_2d())

	if smooth_registry != null:
		smooth_registry.clear_all()
	world_registry.clear()
	for plan in plans:
		var node := plan.node as Node2D
		staging.remove_child(node)
		objects_parent.add_child(node)
		node.global_transform = plan.record.transform

	var commit_ok := true
	for plan in plans:
		if not plan.is_smooth():
			continue
		var projection := plan.record.projections.get_projection(&"smooth_occupancy") as SmoothOccupancyRegistry2D.Entry2D
		if smooth_registry == null or not smooth_registry.register(
			plan.node as Node2D, projection.position, projection.footprint, projection.rotation):
			commit_ok = false
			break
	if commit_ok:
		commit_ok = world_registry.replace_records(prepared_records)
	if commit_ok:
		commit_ok = _rebuild_surface_registry(plans)
	if not commit_ok:
		if not _rollback(plans, staging, old_world, old_smooth):
			PlacementLogger.error("PlacementWorldRestoreCoordinator2D: rollback could not restore every projection")
		return failure
	return _finish(plans, staging, old_roots)


## Repopulates the 2D stacking-socket index from the restored records.
##
## The world registry keeps each object's mount, but the socket index is a
## separate ledger of WHICH node holds each socket — without this rebuild a
## loaded world reports every surface slot free, so the first stackable after
## a load is handed a socket another object already occupies. Rebuilt only
## after the world records are in place, and rolled back with them.
##
## No-ops when no registry was injected, so a coordinator used only for smooth
## occupancy pays nothing and behaves exactly as before.
func _rebuild_surface_registry(p_plans: Array[PlacementWorldRestoreCoordinator.Plan]) -> bool:
	if surface_registry == null:
		return true
	surface_registry.clear()
	for plan: PlacementWorldRestoreCoordinator.Plan in p_plans:
		var mount := PlacementMount2D.from_dict(plan.record.mount_data)
		if mount == null or not mount.is_surface():
			continue
		mount.entry = plan.entry
		if not surface_registry.register_surface_node(plan.node as Node2D, plan.entry, mount):
			# Two saved objects claiming one socket: refuse the load rather
			# than let the second silently evict the first.
			PlacementLogger.error("PlacementWorldRestoreCoordinator2D: two restored objects claim surface slot %s"
				% mount.slot_key())
			return false
	return true


func _accepts_world_data(p_world_data: Dictionary) -> bool:
	return p_world_data.is_empty() or str(p_world_data.get(SceneEntryInstance.Names.DIMENSION, "2d")) == "2d"


func _prepare_plan(p_state: Dictionary, p_node: Node) -> PlacementWorldRestoreCoordinator.Plan:
	var node := p_node as Node2D
	if node == null:
		return null
	var components := node.find_children("", "SceneEntryInstance", true, false)
	if components.is_empty():
		return null
	var instance := components[0] as SceneEntryInstance
	var entry := instance.scene_entry if instance != null else null
	if instance == null or entry == null \
		or not SceneEntryInstance.is_valid_placement_instance_id(instance.placement_instance_id):
		return null
	var world_data := p_state.get(SceneEntryInstance.Names.WORLD_RECORD, {}) as Dictionary
	var mode_name := str(world_data.get(
		SceneEntryInstance.Names.COORDINATE_MODE, PlacementWorldRecord.COORDINATE_MODE_GRID))
	if not PlacementWorldRecord.is_wire_coordinate_mode(mode_name):
		return null
	var transform := objects_parent.global_transform * node.transform
	if world_data.has(SceneEntryInstance.Names.TRANSFORM):
		var saved_transform := str_to_var(str(world_data[SceneEntryInstance.Names.TRANSFORM]))
		if not saved_transform is Transform2D \
			or not transform.is_equal_approx(saved_transform as Transform2D):
			return null
	var footprint := entry.footprint_2d
	if footprint == Vector2.ZERO:
		return null
	var position := transform.origin
	var rotation := transform.get_rotation()
	# Read the saved mount instead of hard-coding {}. An empty dict is the
	# legacy "derive CELL from transform" marker, but a real SURFACE mount that
	# is replaced by {} here comes back with no mount at all — every stacked
	# object in a loaded world collapses onto slot 0 of its host, because
	# nothing records which socket it held. The 3D twin reads the same field
	# the same way.
	var mount_data := world_data.get(SceneEntryInstance.Names.MOUNT, p_state.get(SceneEntryInstance.Names.MOUNT, {})) as Dictionary
	var mount := PlacementMount2D.from_dict(mount_data)
	# A SURFACE-mounted record carries NO rect occupancy, exactly as the live
	# commit registers it. Its rect necessarily covers the host it stacks on, so
	# presenting it would make validate_record_batch() reject the whole restore
	# batch — one stacked book would make the entire saved world fail to load.
	# The socket table is the occupancy authority for these; the host keeps the
	# cell.
	var is_surface := mount != null and mount.is_surface()
	var record := PlacementWorldRecord.new(
		instance.placement_instance_id,
		node,
		entry,
		PlacementWorldRecord.Dimension.TWO_D,
		PlacementWorldRecord.coordinate_mode_from_wire(mode_name),
		mount.to_dict() if mount != null else {},
		null if is_surface else SmoothPlacementService._world_rect_for(position, footprint, rotation),
		0,
		transform,
		{
			&"identity_lookup": instance.placement_instance_id,
			&"smooth_occupancy" if mode_name == "smooth" else &"grid_occupancy":
			SmoothOccupancyRegistry2D.Entry2D.new(node, footprint, position, rotation),
		},
		_on_root_exiting,
	)
	return PlacementWorldRestoreCoordinator.Plan.new(node, entry, record)


func _on_root_exiting(p_record: PlacementWorldRecord, p_force: bool = false) -> bool:
	# Restore cleanup never vetoes, but the flag still forwards: on the forced
	# path the transaction skips the removal hook and never rolls back.
	if p_record == null or world_registry == null:
		return false
	var node := p_record.root() as Node2D
	if node == null:
		if smooth_registry != null:
			smooth_registry.clear_invalid_entries()
		return true
	var snapshot: Array[SmoothOccupancyRegistry.Entry] = []
	if smooth_registry != null:
		snapshot = smooth_registry.snapshot_state()
	return world_registry.remove_transaction(
		p_record.placement_instance_id,
		_remove_projection.bind(node),
		_restore_projection.bind(snapshot),
		p_record.generation,
		p_force)


func _remove_projection(p_record: PlacementWorldRecord, p_node: Node2D) -> bool:
	if p_record.coordinate_mode != PlacementWorldRecord.CoordinateMode.SMOOTH:
		return true
	return smooth_registry != null and smooth_registry.unregister(p_node)


func _restore_projection(p_record: PlacementWorldRecord, p_snapshot: Array[SmoothOccupancyRegistry.Entry]) -> bool:
	if p_record.coordinate_mode != PlacementWorldRecord.CoordinateMode.SMOOTH:
		return true
	return smooth_registry != null and smooth_registry.restore_state(p_snapshot)


func _rollback(
	p_plans: Array[PlacementWorldRestoreCoordinator.Plan],
	p_staging: Node2D,
	p_old_world: PlacementWorldRegistry.Snapshot,
	p_old_smooth: Array[SmoothOccupancyRegistry.Entry],
) -> bool:
	if smooth_registry != null:
		smooth_registry.clear_all()
	world_registry.clear()
	# The socket ledger was rebuilt from the batch that is being abandoned, so
	# it has to go back to the previous world's holdings. Left stale, every slot
	# the failed load claimed would still read as taken.
	if surface_registry != null:
		surface_registry.clear()
	_free_staged(p_plans, p_staging)
	var result := true
	if smooth_registry != null:
		result = smooth_registry.restore_state(p_old_smooth) and result
	result = world_registry.restore_state(p_old_world) and result
	return result
