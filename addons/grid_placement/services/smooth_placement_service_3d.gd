## Smooth/free 3D placement service for exact world-position placement.
##
## 3D counterpart of [SmoothPlacementService]. Provides preview, occupancy
## validation via [SmoothOccupancyRegistry3D], and commit at arbitrary
## [Vector3] world positions.
class_name SmoothPlacementService3D
extends RefCounted

## Tag on this service's player-facing issues; the messages themselves are
## shared on [PlacementCommitAttempt].
const SERVICE_NAME: StringName = &"SmoothPlacementService3D"


## Where a cursor position resolves to: grounded, or snapped to a socket.
class Pose:
	extends RefCounted
	var position: Vector3
	var yaw: float
	## Socket the pose consumes; empty when it did not snap.
	var socket_id: String = ""
	var snapped: bool = false
	## The ground ray found nothing under an unsnapped pose.
	var ground_miss: bool = false
	## The entry must attach to a socket and none was in range.
	var socket_required_miss: bool = false

	func _init(p_position: Vector3, p_yaw: float) -> void:
		position = p_position
		yaw = p_yaw

	## True when the pose can be placed.
	func is_ok() -> bool:
		return not ground_miss and not socket_required_miss

## The smooth occupancy registry. Must be configured before placement.
var occupancy_registry: SmoothOccupancyRegistry3D
## Shared committed-placement authority for this level. A 3D smooth commit is
## rejected until this registry is configured.
var world_registry: PlacementWorldRegistry
## Shared 3D placement settings authority. Host-owned services bind the same
## resource used by GRID; null preserves standalone historical OPTIONAL behavior.
var attachment_settings: ObjectPlacementSettings3D

## Optional physics blocker mask. Physics is validation evidence only; blocked
## external objects never enter the placement-world registry.
var occupied_mask: int = 0

## Optional Ground-collider ray. 0 keeps the supplied Y (free SMOOTH).
var ground_collision_mask: int = 0
var ground_ray_origin_y: float = 20.0
var ground_ray_end_y: float = -5.0

## World-space sockets. Parallel to GRID EDGE, never cell-keyed.
var socket_registry: SmoothSocketRegistry3D = SmoothSocketRegistry3D.new()
## Why the last [method update_placed_node] refused, or empty. Mirrors
## [member ObjectPlacementService3D._last_move_refusal] so both coordinate
## modes report one rule with one wording.
var _last_move_refusal: String = ""

## Refusal text for a provider that cannot move because other pieces are
## mounted on it. One wording for the one rule, shared with the GRID service
## and the host move/rotate gate.
const MOVE_REFUSAL_HAS_DEPENDENTS := ObjectPlacementService3D.move_refusal_has_dependents
## Last pose resolved by a preview, validation, or commit; null before any.
var last_resolve: Pose

## Parent node for committed placements. Must be set before [method try_place].
var objects_parent: Node3D

## The active session (read-only reference for state access).
var _session: PlacementSession

## Plugin-owned allocator for attempt/reservation IDs configured by the host.
var lifecycle_allocator: PlacementLifecycleAllocator
## World and session identifiers surfaced on the canonical lifecycle result.
var world_id: StringName = &""
var session_id: StringName = &""

## Cached preview node.
var _preview: Node3D
var _feedback_preview: Node3D
var _feedback_valid: bool
var _feedback_color: Color
var _feedback_pattern: Texture2D
var _blocked_overlay: StandardMaterial3D

## Ground contact ring for the SMOOTH preview. Each placement service owns
## its own ring instance; GRID previews show per-cell tile indicators, so
## the demo disables the grid ring and enables this one. The ring reparents
## under the ghost (not the preview parent) so preview-parent child counts
## stay exact; it is freed with the ghost and recreated on the next update.
var _contact_ring := PlacementContactRing3D.new()

## Last report from [method try_place].
var _last_report: PlacementReport

## Optional diagnostic sink supplied by the host. This keeps the service
## independently usable in focused/unit environments.
var _preview_diagnostic_sink: Callable

## Host-supplied authority for clearable decor: the dressing a placement
## clears rather than a solid occupant it rejects.
##
## The GRID path resolves this through `PlacementValidation3D._clearable_decor_record`,
## which reads the entry's `is_clearable_decor` flag from the live mount
## registry. SMOOTH placement validates against [PlacementWorldRegistry] only,
## and has no mount registry of its own, so without this seam a cell carrying
## grass or a small rock blocked a SMOOTH drop that GRID placement accepts.
## Measured on a booted `demo_3d`: 6 dressed columns sat on real terrain, GRID
## accepted all 6, SMOOTH accepted 0.
##
## Two callables, because reading and removing decor are different jobs with
## different owners:
## [br]- [_decor_resolver] takes a conflicting [PlacementWorldRecord] and
##   answers whether it is clearable decor.
## [br]- [_decor_clearer] takes such a record and removes it through the
##   authority that owns its mount projection, freeing the node on success.
##   Removing the world record alone would strand the mount entry, so the
##   smoother never does that itself.
##
## Both unset (standalone, unit) fail closed: every record conflicts, which is
## the historical behaviour.
var _decor_resolver: Callable
var _decor_clearer: Callable


## Binds the clearable-decor authority. See [_decor_resolver].
func set_decor_resolver(p_resolver: Callable) -> void:
	_decor_resolver = p_resolver


## Binds the clearable-decor removal authority. See [_decor_resolver].
func set_decor_clearer(p_clearer: Callable) -> void:
	_decor_clearer = p_clearer

## Binds the read-only preview evidence sink (host-supplied, optional).
func set_preview_diagnostic_sink(p_sink: Callable) -> void:
	_preview_diagnostic_sink = p_sink


## Binds the service to [param p_session] and the parent that receives placed
## nodes and the preview. [param p_registry] holds smooth occupancy, [param
## p_world_registry] the shared committed placements; the allocator and ids
## stamp each commit's lifecycle result. Clears any preview.
func configure(
	p_session: PlacementSession,
	p_objects_parent: Node3D,
	p_registry: SmoothOccupancyRegistry3D = null,
	p_world_registry: PlacementWorldRegistry = null,
	p_allocator: PlacementLifecycleAllocator = null,
	p_world_id: StringName = &"",
	p_session_id: StringName = &"",
) -> void:
	clear_preview()
	_session = p_session
	objects_parent = p_objects_parent
	occupancy_registry = p_registry
	world_registry = p_world_registry
	if world_registry != null:
		socket_registry = world_registry.smooth_sockets_3d
	lifecycle_allocator = p_allocator
	world_id = p_world_id
	session_id = p_session_id
	if occupancy_registry != null:
		occupancy_registry.world_registry = p_world_registry


## Report of the last [method try_place], or null.
func get_last_report() -> PlacementReport:
	return _last_report


## Creates a preview instance at [param p_world_pos].
## The preview is made semi-transparent to distinguish it from committed objects.
func create_preview_at(p_entry: ScenePlacementEntry, p_world_pos: Vector3) -> Node3D:
	clear_preview()
	if not _configuration_issue().is_empty() or not p_world_pos.is_finite():
		return null
	if p_entry == null or p_entry.packed_scene == null or not _is_positive_footprint(_footprint_for(p_entry)):
		return null
	var instance := p_entry.packed_scene.instantiate()
	if instance == null or not instance is Node3D:
		if instance:
			instance.queue_free()
		return null
	instance.set_meta(&"gp_preview", true)
	var node3d := instance as Node3D
	# Ghost-tint every GeometryInstance3D in the instanced tree. Typical glTF
	# props are a Node3D root with MeshInstance3D children; tinting only the
	# root leaves those children fully opaque, so the preview is visually
	# indistinguishable from a committed object.
	if node3d is GeometryInstance3D:
		(node3d as GeometryInstance3D).transparency = 0.4
	for child_geometry in node3d.find_children("*", "GeometryInstance3D", true, false):
		(child_geometry as GeometryInstance3D).transparency = 0.4
	var authored_scale := node3d.scale
	objects_parent.add_child(instance)
	var resolved := _resolve_pose(p_entry, p_world_pos, 0.0)
	node3d.global_transform = Transform3D(Basis(Vector3.UP, resolved.yaw).scaled(authored_scale), resolved.position)
	_preview = instance
	var valid := validate_at(p_world_pos, p_entry)
	apply_preview_validity(valid)
	_emit_preview_diagnostic(p_entry, p_world_pos, valid)
	return _preview


## Moves the preview to [param p_world_pos], creating it on first use and re-
## validating. Clears it when the service is not configured.
func move_preview_to(p_world_pos: Vector3) -> void:
	if not _configuration_issue().is_empty() or not p_world_pos.is_finite():
		clear_preview()
		return
	if _preview and is_instance_valid(_preview):
		var yaw: float = _preview.global_rotation.y
		var entry: ScenePlacementEntry = _session.selected_entry if _session != null else null
		var resolved := _resolve_pose(entry, p_world_pos, yaw)
		_preview.global_position = resolved.position
		if resolved.snapped:
			_preview.global_rotation = Vector3(0.0, resolved.yaw, 0.0)
		if entry != null:
			var valid := validate_at(p_world_pos, entry)
			apply_preview_validity(valid)
			_emit_preview_diagnostic(entry, p_world_pos, valid)


## Rotates the current preview by fixed 90-degree yaw steps. Positive steps
## match the clockwise convention used by the grid 3D placement service.
## Returns the resulting yaw in degrees, or 0 when no preview exists.
func rotate_preview(p_steps: int = 1) -> float:
	if not _configuration_issue().is_empty():
		clear_preview()
		return 0.0
	if _preview and is_instance_valid(_preview):
		_preview.global_rotation = Vector3(0.0, _preview.global_rotation.y - deg_to_rad(90.0 * p_steps), 0.0)
		return rad_to_deg(_preview.global_rotation.y)
	return 0.0


## Validates that [param p_world_pos] with the entry's footprint does not
## overlap any existing registry entry. Requires a configured [member footprint_3d_world].
##
## [param p_yaw] overrides the preview's yaw for the check. Pass a float to
## validate at an explicit command yaw in radians about +Y; leave it null (the
## interactive default) to validate at the preview's yaw.
func validate_at(p_world_pos: Vector3, p_entry: ScenePlacementEntry, p_yaw: Variant = null) -> bool:
	if not _configuration_issue().is_empty() or p_entry == null or not p_world_pos.is_finite() \
		or (p_yaw != null and not p_yaw is float):
		return false
	var fp := _footprint_for(p_entry)
	if not _is_positive_footprint(fp):
		PlacementLogger.error(("SmoothPlacementService3D: no positive footprint_3d_world configured on entry '%s'. "
			+ "Smooth 3D placement requires a positive footprint_3d_world.") % [p_entry.resource_path])
		return false
# An explicit yaw is authoritative; otherwise use the preview's. Either
	# way the value is the INPUT to socket/ground resolution, whose snap (if
	# any) is the final pose — that is deliberate, not a lost command pose.
	var yaw: float = p_yaw if p_yaw is float and p_yaw != null \
		else (_preview.global_rotation.y if _preview and is_instance_valid(_preview) else 0.0)
	if not is_finite(yaw):
		return false
	var resolved := _resolve_pose(p_entry, p_world_pos, yaw)
	if not resolved.is_ok() or not resolved.position.is_finite() or not is_finite(resolved.yaw):
		return false
	var pos := resolved.position
	var use_yaw := resolved.yaw
	if occupancy_registry != null and not occupancy_registry.can_occupy(pos, fp, use_yaw):
		return false
	var conflict := world_registry.find_conflict_3d(world_aabb(pos, fp, use_yaw))
	# Clearable decor is a soft occupant: the commit clears it, exactly as GRID
	# placement does. Only a solid occupant rejects.
	if conflict != null and not _is_clearable_decor(conflict):
		return false
	if not _shape_is_free(pos, fp, use_yaw):
		return false
	return true


## Attempts to place [param p_entry] at [param p_world_pos].
## Returns a [PlacementReport] carrying one canonical
## [PlacementLifecycleResult] (operation=commit, typed outcome/reason,
## stable attempt + placed-instance identity, geometry, and the opaque
## [param p_correlation_context]) so backend consumers never inspect nodes.
## [param p_pose] Optional authoritative command yaw in radians about +Y,
## used by the headless [PlacementRuntime] path. A float poses and validates
## this commit at that yaw; [code]null[/code] (the interactive default)
## inherits the live preview yaw exactly as before. The same resolved value
## drives ground/socket resolution, the node transform, occupancy, the world
## AABB, and the lifecycle geometry, so those can never disagree. A socket
## snap may still override it — that is the geometry authority's call, and the
## lifecycle records the snapped pose.
func try_place(
	p_entry: ScenePlacementEntry,
	p_world_pos: Vector3,
	p_correlation_context: Dictionary = {},
	p_pose: Variant = null,
	p_attempt_id: StringName = &"",
) -> PlacementReport:
	var attempt := PlacementCommitAttempt.new(
		PlacementReport.new(null, _preview, null, PlacementEnums.Action.PLACE),
		lifecycle_allocator, world_id, session_id, p_correlation_context, p_attempt_id)
	_last_report = _commit(attempt, p_entry, p_world_pos, p_pose)
	return _last_report


func _commit(
	p_attempt: PlacementCommitAttempt,
	p_entry: ScenePlacementEntry,
	p_world_pos: Vector3,
	p_pose: Variant = null,
) -> PlacementReport:
	var configuration_issue := _configuration_issue()
	if not configuration_issue.is_empty():
		return p_attempt.reject(PlacementLifecycleResult.REASON_MISSING_DEPENDENCY, configuration_issue)
	if p_entry == null or p_entry.packed_scene == null:
		return p_attempt.reject(PlacementLifecycleResult.REASON_INVALID_DEFINITION,
			"SmoothPlacementService3D: invalid scene_entry entry")
# Resolve the authoritative yaw ONCE and hand the SAME value to both the
	# pose resolution and validate_at, so the commit is never validated at one
	# yaw and placed at another.
	var yaw: float = p_pose if p_pose is float and p_pose != null \
		else (_preview.global_rotation.y if _preview and is_instance_valid(_preview) else 0.0)
	if not p_world_pos.is_finite() or not is_finite(yaw) or (p_pose != null and not p_pose is float):
		return p_attempt.reject(PlacementLifecycleResult.REASON_INVALID_DEFINITION, "Smooth placement requires a finite world pose")
	var resolved := _resolve_pose(p_entry, p_world_pos, yaw)
	if resolved.ground_miss:
		return p_attempt.reject(PlacementLifecycleResult.REASON_GROUND,
			"SmoothPlacementService3D: no ground collider")
	if resolved.socket_required_miss:
		return p_attempt.reject(PlacementLifecycleResult.REASON_SURFACE,
			"SmoothPlacementService3D: socket attachment required but none in radius")
	if not validate_at(p_world_pos, p_entry, yaw):
		return p_attempt.reject(PlacementLifecycleResult.REASON_OCCUPANCY_CONFLICT,
			PlacementCommitAttempt.MSG_OCCUPIED, SERVICE_NAME)
	var node := p_entry.packed_scene.instantiate()
	var node3d := node as Node3D
	if node3d == null:
		if node != null:
			node.free()
		return p_attempt.reject(PlacementLifecycleResult.REASON_ROLLBACK_FAILURE,
			PlacementCommitAttempt.MSG_INSTANTIATION_FAILED, SERVICE_NAME)
	# Keep the packed scene's root name with readable sibling numbering
	# ("Crate", "Crate_2") instead of engine-generated "@" names.
	var authored_scale := node3d.scale
	objects_parent.add_child(node3d, true)
	node3d.global_transform = Transform3D(Basis(Vector3.UP, resolved.yaw).scaled(authored_scale), resolved.position)
	var instance_id := SceneEntryInstance.ensure_on(node3d, p_entry).placement_instance_id
	var footprint := _footprint_for(p_entry)
	if not occupancy_registry.register(node3d, resolved.position, footprint, resolved.yaw):
		node3d.free()
		return p_attempt.reject(PlacementLifecycleResult.REASON_OCCUPANCY_CONFLICT,
			PlacementCommitAttempt.MSG_OCCUPIED, SERVICE_NAME)
	var consumed_id := resolved.socket_id
	if not consumed_id.is_empty() and not socket_registry.occupy(consumed_id, String(instance_id)):
		occupancy_registry.unregister(node3d)
		node3d.free()
		return p_attempt.reject(PlacementLifecycleResult.REASON_OCCUPANCY_CONFLICT,
			PlacementCommitAttempt.MSG_MOUNT_TAKEN, SERVICE_NAME)
	_publish_and_bind_sockets(String(instance_id), resolved.position, resolved.yaw, footprint, p_entry, consumed_id)
	var bounds := world_aabb(resolved.position, footprint, resolved.yaw)
	# Clear decor BEFORE registering: the registry refuses an overlapping
	# registration, so leaving the dressing in place would block the very commit
	# validate_at just approved. The snapshot restores the world if this commit
	# then fails, so a rejected placement never destroys the dressing.
	var decor_snapshot := _clear_decor_under(bounds)
	if decor_snapshot == null and _decor_resolver.is_valid() \
			and _decor_clearer.is_valid() and _has_clearable_decor_under(bounds):
		_clear_sockets_for(String(instance_id), consumed_id)
		occupancy_registry.unregister(node3d)
		node3d.free()
		return p_attempt.reject(PlacementLifecycleResult.REASON_OCCUPANCY_CONFLICT,
			PlacementCommitAttempt.MSG_OCCUPIED, SERVICE_NAME)
	var world_record := world_registry.register(
		instance_id, node3d, p_entry, PlacementWorldRecord.Dimension.THREE_D,
		PlacementWorldRecord.CoordinateMode.SMOOTH, {},
		bounds,
		node3d.global_transform,
		_smooth_projections(node3d, instance_id, resolved.position, footprint, resolved.yaw, consumed_id),
		_on_world_record_exiting)
	if world_record == null:
		if decor_snapshot != null:
			world_registry.restore_state(decor_snapshot)
		_clear_sockets_for(String(instance_id), consumed_id)
		occupancy_registry.unregister(node3d)
		node3d.free()
		return p_attempt.reject(PlacementLifecycleResult.REASON_OCCUPANCY_CONFLICT,
			PlacementCommitAttempt.MSG_TAKEN, SERVICE_NAME)
	p_attempt.report.placed = node3d
	var lifecycle := p_attempt.begin_commit(instance_id)
	lifecycle.set_geometry(
		PlacementCommitAttempt.definition_key(p_entry), &"3d", &"smooth", &"",
		bounds, footprint, node3d.global_transform, node3d.global_rotation_degrees.y)
	lifecycle.add_transition(&"committed_root", String(instance_id))
	clear_preview()
	return p_attempt.commit(lifecycle)


## Removes every clearable-decor record overlapping [param p_bounds], through
## the authority that owns each record's mount projection.
##
## Runs BEFORE [method PlacementWorldRegistry.register] because the registry
## refuses a registration that overlaps an existing record, so a decor record
## left in place blocks the very commit validation just approved. Only decor is
## touched; a solid occupant would have rejected the commit before this ran.
##
## Removal is reversible: the caller restores [param p_snapshot] if its own
## commit fails, so a rejected placement never destroys the dressing.
func _clear_decor_under(p_bounds: AABB) -> PlacementWorldRegistry.Snapshot:
	if not _decor_resolver.is_valid() or not _decor_clearer.is_valid() \
			or world_registry == null:
		return null
	var snapshot := world_registry.snapshot_state()
	for record: PlacementWorldRecord in _decor_records_under(p_bounds):
		if not _is_clearable_decor(record):
			continue
		if not _decor_clearer.call(record):
			# The mount projection refused. Put the world back and let the
			# commit fail rather than commit a node that overlaps live decor.
			world_registry.restore_state(snapshot)
			PlacementLogger.warn(
				"[SmoothPlacementService3D] decor removal refused for %s; commit aborted"
				% [record.placement_instance_id])
			return null
	return snapshot


## True when any record overlapping [param p_bounds] is clearable decor.
func _has_clearable_decor_under(p_bounds: AABB) -> bool:
	for record: PlacementWorldRecord in _decor_records_under(p_bounds):
		if _is_clearable_decor(record):
			return true
	return false


## All 3D records whose occupancy evidence positively overlaps [param p_bounds].
func _decor_records_under(p_bounds: AABB) -> Array[PlacementWorldRecord]:
	var found: Array[PlacementWorldRecord] = []
	for root: Node3D in world_registry.get_roots():
		var record := world_registry.get_record_for_root(root)
		if record == null or record.dimension != PlacementWorldRecord.Dimension.THREE_D:
			continue
		if record.occupancy_evidence is AABB and PlacementGeometryUtils.volume_intersects(
				p_bounds, record.occupancy_evidence as AABB):
			found.append(record)
	return found


## True when [param p_record] is clearable decor this commit may remove.
## Fails closed when no resolver is bound: a standalone or unit-configured
## service keeps the historical behaviour and treats the record as a conflict.
func _is_clearable_decor(p_record: PlacementWorldRecord) -> bool:
	if p_record == null or not _decor_resolver.is_valid():
		return false
	return bool(_decor_resolver.call(p_record))


## Shared GRID/SMOOTH conflict evidence. This is placement-domain geometry,
## not a physics or general-world collision query.
static func world_aabb(p_position: Vector3, p_footprint: Vector3, p_rotation_yaw: float) -> AABB:
	return SmoothOccupancyRegistry3D._world_aabb_for(p_position, p_footprint, p_rotation_yaw)


## Rehydrates a committed SMOOTH record prepared by the coordinated restore
## transaction. No scene instantiation occurs here.
func rehydrate_record(
	p_node: Node3D,
	p_entry: ScenePlacementEntry,
	p_record: PlacementWorldRecord,
) -> bool:
	if p_node == null or p_record == null or p_entry == null or world_registry == null:
		return false
	var footprint := _footprint_for(p_entry)
	var position := p_node.global_position
	var yaw := p_node.global_rotation.y
	var smooth_projection: Variant = p_record.projections.get_projection(&"smooth_occupancy")
	if smooth_projection is SmoothOccupancyRegistry3D.Entry3D:
		var projection := smooth_projection as SmoothOccupancyRegistry3D.Entry3D
		position = projection.position
		footprint = projection.footprint
		yaw = projection.rotation_yaw
	if not _is_positive_footprint(footprint) or not position.is_finite() or not is_finite(yaw) \
		or not occupancy_registry.register(p_node, position, footprint, yaw):
		return false
	var consumed_id := str(p_record.projections.get_projection(&"smooth_consumed", ""))
	if not consumed_id.is_empty() and not socket_registry.occupy(consumed_id, String(p_record.placement_instance_id)):
		occupancy_registry.unregister(p_node)
		return false
	_publish_and_bind_sockets(
		String(p_record.placement_instance_id), position, yaw, footprint, p_entry, consumed_id)
	var registered := world_registry.register(
		p_record.placement_instance_id, p_node, p_entry,
		PlacementWorldRecord.Dimension.THREE_D,
		PlacementWorldRecord.CoordinateMode.SMOOTH, {},
		world_aabb(position, footprint, yaw),
		p_node.global_transform,
		_smooth_projections(p_node, p_record.placement_instance_id, position, footprint, yaw, consumed_id),
		_on_world_record_exiting)
	if registered == null:
		_clear_sockets_for(String(p_record.placement_instance_id), consumed_id)
		occupancy_registry.unregister(p_node)
		return false
	return true


## Removes [param p_node]'s SMOOTH placement from occupancy and the world
## registry without freeing it. Returns false when it is not a SMOOTH
## placement.
func unregister_placed_node(p_node: Node3D) -> bool:
	return _unregister_placed_node(p_node, false)


func _unregister_placed_node(p_node: Node3D, p_force: bool) -> bool:
	if p_node == null or world_registry == null or occupancy_registry == null:
		return false
	var record := world_registry.get_record_for_root(p_node)
	if record == null or record.coordinate_mode != PlacementWorldRecord.CoordinateMode.SMOOTH:
		return false
	var snapshot := occupancy_registry.snapshot_state()
	var sockets := socket_registry.snapshot_state()
	return world_registry.remove_transaction(
		record.placement_instance_id,
		_remove_occupancy_for_record.bind(p_node),
		_restore_occupancy_for_record.bind(snapshot, sockets),
		record.generation,
		p_force)


func _remove_occupancy_for_record(
	p_record: PlacementWorldRecord,
	p_node: Node3D,
) -> bool:
	var instance_id := String(p_record.placement_instance_id) if p_record != null else ""
	var consumed_id := str(p_record.projections.get_projection(&"smooth_consumed", "")) if p_record != null else ""
	_clear_sockets_for(instance_id, consumed_id)
	return occupancy_registry.unregister(p_node)


func _restore_occupancy_for_record(
	_p_record: PlacementWorldRecord,
	p_snapshot: Array[SmoothOccupancyRegistry.Entry],
	p_sockets: Array[SmoothSocketRegistry3D.Socket],
) -> bool:
	var sockets_ok := socket_registry.restore_state(p_sockets)
	return occupancy_registry.restore_state(p_snapshot) and sockets_ok


func _on_world_record_exiting(p_record: PlacementWorldRecord, p_force: bool = false) -> bool:
	# SMOOTH removal never vetoes, but the flag still forwards: on the forced
	# path the transaction skips the removal hook and never rolls back.
	var root := p_record.root() as Node3D if p_record != null else null
	if root == null:
		if occupancy_registry != null:
			occupancy_registry.clear_invalid_entries()
		return true
	return _unregister_placed_node(root, p_force)


## Re-seats [param p_node]'s SMOOTH occupancy at [param p_position] with [param
## p_footprint] and [param p_yaw] after a move or rotate. Returns false and
## puts the node back at its recorded transform when the new spot overlaps
## another placement.
func update_placed_node(
	p_node: Node3D,
	p_position: Vector3,
	p_footprint: Vector3,
	p_yaw: float,
) -> bool:
	# Cleared FIRST, before any early return (#1529 review): a refusal from an
	# earlier call must never be reported for this one. Callers read this
	# channel on every false return, so a stale reason here is a wrong message
	# to the player.
	_last_move_refusal = ""
	if p_node == null or occupancy_registry == null or world_registry == null:
		return false
	var old_record := world_registry.get_record_for_root(p_node)
	if old_record == null or old_record.coordinate_mode != PlacementWorldRecord.CoordinateMode.SMOOTH:
		return false
	var old_transform := old_record.transform if old_record != null else p_node.global_transform
	var occupancy_snapshot := occupancy_registry.snapshot_state()
	var socket_snapshot := socket_registry.snapshot_state()
	if not p_position.is_finite() or not is_finite(p_yaw) or not _is_positive_footprint(p_footprint):
		p_node.global_transform = old_transform
		return false
	# A provider whose published sockets other placements occupy does not
	# move (#1529). Each occupant's world record names the socket id, so
	# moving away strands it. Same contract as the GRID refusal.
	if socket_registry != null \
		and socket_registry.has_occupied_sockets(str(old_record.placement_instance_id)):
		_last_move_refusal = MOVE_REFUSAL_HAS_DEPENDENTS % PlacementObjectUtils.get_display_name(
			p_node)
		p_node.global_transform = old_transform
		return false
	if not occupancy_registry.can_occupy(p_position, p_footprint, p_yaw, p_node):
		p_node.global_transform = old_transform
		return false
	if not occupancy_registry.update(p_node, p_position, p_footprint, p_yaw):
		p_node.global_transform = old_transform
		return false
	# A moved consumer detaches; retaining its old socket id would strand the relationship.
	var consumed_id := ""
	var instance_id := String(old_record.placement_instance_id)
	_clear_sockets_for(instance_id, consumed_id)
	var entry := old_record.scene_entry
	_publish_and_bind_sockets(instance_id, p_position, p_yaw, p_footprint, entry, consumed_id)
	var updated := world_registry.update_root(
		p_node, p_node.global_transform, world_aabb(p_position, p_footprint, p_yaw),
		_smooth_projections(p_node, old_record.placement_instance_id, p_position, p_footprint, p_yaw, consumed_id))
	if not updated:
		occupancy_registry.restore_state(occupancy_snapshot)
		p_node.global_transform = old_transform
		socket_registry.restore_state(socket_snapshot)
	return updated


## Why the most recent [method update_placed_node] call refused, or empty
## when it did not refuse because of occupied sockets. Lets a caller surface
## the real reason instead of a generic "projection update failed".
func get_last_move_refusal() -> String:
	return _last_move_refusal


## Frees the preview and hides its contact ring.
func clear_preview() -> void:
	var preview := _preview
	_preview = null
	_contact_ring.hide()
	if is_instance_valid(preview):
		preview.queue_free()


## Tints the live preview with the GRID 3D valid/invalid ghost colors so a
## blocked overlap is visually distinct from a valid ghost and from an
## opaque committed object. Nested MeshInstance3D children (gltf models)
## must be overridden; the root is often a plain Node3D.
func _emit_preview_diagnostic(
	p_entry: ScenePlacementEntry,
	p_world_pos: Vector3,
	p_valid: bool,
) -> void:
	if not _preview_diagnostic_sink.is_valid():
		return
	var evidence := PlacementPreviewEvidence.new()
	evidence.dimension = &"3d"
	evidence.coordinate_mode = &"SMOOTH"
	evidence.mount_mode = &"SMOOTH"
	evidence.definition_key = p_entry.resource_path if p_entry != null else ""
	evidence.target = p_world_pos
	evidence.resolved = _preview.global_transform if get_preview() != null else Transform3D.IDENTITY
	evidence.valid = p_valid
	evidence.reason = &"none" if p_valid else &"occupancy_conflict"
	_preview_diagnostic_sink.call(evidence.to_dictionary())


## Tints the preview and its contact ring for [param p_valid].
func apply_preview_validity(p_valid: bool) -> void:
	var preview := get_preview()
	if preview == null:
		return
	_update_contact_ring(preview, p_valid)
	var color := Color(0.25, 0.9, 0.35, 0.55) if p_valid else Color(0.95, 0.2, 0.2, 0.75)
	if attachment_settings != null:
		color = attachment_settings.valid_color if p_valid else attachment_settings.invalid_color
	var pattern: Texture2D = attachment_settings.get_blocked_pattern_texture() if attachment_settings != null else null
	if is_instance_valid(_feedback_preview) and _feedback_preview == preview \
			and _feedback_valid == p_valid and _feedback_color == color and _feedback_pattern == pattern:
		return
	_blocked_overlay = attachment_settings.create_blocked_overlay() if pattern != null and not p_valid else null
	_tint_preview(preview, color, p_valid)
	_feedback_preview = preview
	_feedback_valid = p_valid
	_feedback_color = color
	_feedback_pattern = pattern


## Shows or hides the SMOOTH contact ring for [param p_preview]. Colors and
## shape come from the shared presentation profile; the on/off gate is the
## settings-level smooth flag, independent of the GRID ring flag. The ring
## reparents under the ghost so it never perturbs preview-parent child
## counts; global-space posing keeps it correct regardless of ghost yaw.
func _update_contact_ring(p_preview: Node3D, p_valid: bool) -> void:
	if attachment_settings == null or not attachment_settings.smooth_enable_contact_ring:
		_contact_ring.hide()
		return
	_contact_ring.update(
		p_preview, attachment_settings.presentation_profile, p_preview, p_valid)


func _tint_preview(p_root: Node, p_color: Color, p_valid: bool) -> void:
	if p_root == _contact_ring.get_ring():
		return
	if p_root is MeshInstance3D:
		var material := StandardMaterial3D.new()
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		material.albedo_color = p_color
		if not p_valid:
			material.no_depth_test = true
		material.next_pass = _blocked_overlay
		(p_root as MeshInstance3D).material_override = material
	if p_root is GeometryInstance3D:
		(p_root as GeometryInstance3D).transparency = 0.45
	for child: Node in p_root.get_children():
		_tint_preview(child, p_color, p_valid)


## The live preview node, or null.
func get_preview() -> Node3D:
	if not is_instance_valid(_preview):
		_preview = null
	return _preview


## True while a preview exists.
func has_preview() -> bool:
	return get_preview() != null


func _configuration_issue() -> String:
	if not is_instance_valid(_session):
		return "SmoothPlacementService3D: session not configured"
	if not is_instance_valid(objects_parent):
		return "SmoothPlacementService3D: objects_parent is invalid"
	if not objects_parent.is_inside_tree():
		return "SmoothPlacementService3D: objects_parent is not in the scene tree"
	if occupancy_registry == null:
		return "SmoothPlacementService3D: occupancy_registry not configured"
	if world_registry == null:
		return "SmoothPlacementService3D: world_registry not configured"
	return ""


func _shape_is_free(p_position: Vector3, p_footprint: Vector3, p_yaw: float) -> bool:
	if occupied_mask <= 0:
		return true
	if objects_parent == null or objects_parent.get_world_3d() == null:
		return false
	var shape := BoxShape3D.new()
	shape.size = p_footprint
	var params := PhysicsShapeQueryParameters3D.new()
	params.shape = shape
	params.transform = Transform3D(Basis(Vector3.UP, p_yaw), p_position)
	params.collision_mask = occupied_mask
	if _preview != null and is_instance_valid(_preview):
		params.exclude = _collision_rids(_preview)
	var results := objects_parent.get_world_3d().direct_space_state.intersect_shape(params, 1)
	return results.is_empty()


func _collision_rids(p_root: Node) -> Array[RID]:
	var result: Array[RID] = []
	_collect_collision_rids(p_root, result)
	return result


func _collect_collision_rids(p_root: Node, p_out: Array[RID]) -> void:
	if p_root is CollisionObject3D:
		var rid := (p_root as CollisionObject3D).get_rid()
		if rid.is_valid():
			p_out.append(rid)
	for child: Node in p_root.get_children():
		_collect_collision_rids(child, p_out)


func _footprint_for(p_entry: ScenePlacementEntry) -> Vector3:
	if p_entry == null or not "footprint_3d_world" in p_entry:
		return Vector3.ZERO
	return p_entry.footprint_3d_world


## Zero and negative footprints can never positively intersect, so they must
## fail closed: otherwise registration succeeds but the entry can never
## conflict, silently allowing overlaps.
static func _is_positive_footprint(p_footprint: Vector3) -> bool:
	return p_footprint.is_finite() and p_footprint.x > 0.0 and p_footprint.y > 0.0 and p_footprint.z > 0.0


func _resolve_pose(
	p_entry: ScenePlacementEntry,
	p_cursor: Vector3,
	p_yaw: float,
) -> Pose:
	var ground_y := _ground_y(p_cursor)
	var result := Pose.new(p_cursor if is_nan(ground_y) else Vector3(p_cursor.x, ground_y, p_cursor.z), p_yaw)
	var profile := p_entry.snap_profile_3d if p_entry != null else null
	var consume: Array[int] = []
	if profile != null:
		consume = profile.consume_smooth_roles()
	var query := p_cursor if consume.has(SmoothSocketRegistry3D.Role.UP) else result.position
	if profile != null \
		and profile.smooth_snap_radius > 0.0 \
		and profile.smooth_sockets != PlacementSnapProfile3D.SmoothSocketKind.NONE:
		var hit := socket_registry.nearest(
			query,
			consume,
			profile.snaps_with,
			profile.smooth_snap_radius,
		)
		if hit != null:
			var posed := SmoothSocketResolver3D.pose_from_socket(
				hit, p_cursor, profile, _footprint_for(p_entry))
			result.position = posed.position
			result.yaw = posed.yaw
			result.socket_id = hit.id
			result.snapped = true
	if not result.snapped:
		if _socket_required(profile):
			result.socket_required_miss = true
		elif is_nan(ground_y):
			result.ground_miss = true
	last_resolve = result
	return result


## Socket-consumption gate for the shared attachment policy: when the
## entry declares smooth sockets with a snap radius and resolves REQUIRED,
## a missing socket rejects the pose instead of falling back to free
## placement. Host-owned services use the same ObjectPlacementSettings3D
## authority as GRID; standalone services with no settings keep historical
## OPTIONAL fallback for INHERIT.
func _socket_required(p_profile: PlacementSnapProfile3D) -> bool:
	if p_profile == null:
		return false
	if p_profile.smooth_sockets == PlacementSnapProfile3D.SmoothSocketKind.NONE:
		return false
	if p_profile.smooth_snap_radius <= 0.0:
		return false
	return p_profile.requires_attachment(attachment_settings)


## Ground height under [param p_pos]: its own y when ground probing is off,
## NAN when the ray hits nothing.
func _ground_y(p_pos: Vector3) -> float:
	if ground_collision_mask <= 0:
		return p_pos.y
	if objects_parent == null or objects_parent.get_world_3d() == null:
		return NAN
	var query := PhysicsRayQueryParameters3D.create(
		Vector3(p_pos.x, ground_ray_origin_y, p_pos.z),
		Vector3(p_pos.x, ground_ray_end_y, p_pos.z),
	)
	query.collision_mask = ground_collision_mask
	query.collide_with_bodies = true
	query.collide_with_areas = false
	if _preview != null and is_instance_valid(_preview):
		query.exclude = _collision_rids(_preview)
	var hit: Dictionary = objects_parent.get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return NAN
	return (hit["position"] as Vector3).y


func _smooth_projections(
	p_node: Node3D,
	p_instance_id: StringName,
	p_position: Vector3,
	p_footprint: Vector3,
	p_yaw: float,
	p_consumed_id: String,
) -> PlacementWorldProjections:
	var bundle := PlacementWorldProjections.new()
	bundle.identity_lookup = p_instance_id
	bundle.smooth_occupancy = SmoothOccupancyRegistry3D.Entry3D.new(p_node, p_footprint, p_position, p_yaw)
	# Stored even when empty, like the legacy Dictionary literal: the key's
	# presence (not its value) is what projection_count reports.
	bundle.smooth_consumed = p_consumed_id
	bundle.has_smooth_consumed = true
	return bundle


func _publish_and_bind_sockets(
	p_instance_id: String,
	p_origin: Vector3,
	p_yaw: float,
	p_footprint: Vector3,
	p_entry: ScenePlacementEntry,
	p_consumed_id: String,
) -> void:
	if socket_registry == null or p_instance_id.is_empty():
		return
	var profile := p_entry.snap_profile_3d if p_entry != null else null
	SmoothSocketResolver3D.publish_for(
		socket_registry, p_instance_id, p_origin, p_yaw, p_footprint, profile)
	if p_consumed_id.is_empty():
		return
	var consumed := socket_registry.get_socket(p_consumed_id)
	if consumed == null:
		return
	socket_registry.occupy(p_consumed_id, p_instance_id)
	socket_registry.occupy_nearest_owned(
		consumed.origin,
		p_instance_id,
		p_instance_id,
		SmoothSocketResolver3D.TOUCHING_RADIUS,
	)


func _clear_sockets_for(p_instance_id: String, _p_consumed_id: String) -> void:
	if socket_registry == null:
		return
	if not p_instance_id.is_empty():
		socket_registry.release_consumer(p_instance_id)
		socket_registry.unpublish_provider(p_instance_id)
