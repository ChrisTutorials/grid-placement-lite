## Smooth/free placement service for exact world-position placement.
##
## Provides preview, spatial-overlap validation, and commit at arbitrary
## [Vector2] world positions — the non-grid counterpart of
## [ObjectPlacementService]. Grid mode remains untouched; this service
## activates only when [member PlacementSession.placement_coordinate_mode]
## is [constant PlacementEnums.PlacementCoordinateMode.SMOOTH].
##
## Validation uses [Area2D] + [CollisionShape2D] overlap queries against
## the scene's physics layer, not cell identity. The caller configures
## which collision layers count as "occupied" via [member occupied_mask].
##
## The committed node is parented to [member objects_parent] at the exact
## world position. No cell snapping, no TileMapLayer mutation.
class_name SmoothPlacementService
extends RefCounted

## Tag on this service's player-facing issues; the messages themselves are
## shared on [PlacementCommitAttempt].
const SERVICE_NAME: StringName = &"SmoothPlacementService"

## Physics collision mask for overlap queries. Only bodies/areas on these
## layers count as obstacles. Default: 0 (disabled). The registry is the
## primary authority; physics is an optional secondary layer. Set to a
## positive layer mask to enable physics validation.
var occupied_mask: int = 0

## Parent node for committed placements. Must be set before [method try_place].
var objects_parent: Node2D

## The active session (read-only reference for state access).
var _session: PlacementSession

## The smooth occupancy projection. It is optional for preview-only use, but
## committed placement requires the shared world registry below.
var occupancy_registry: SmoothOccupancyRegistry2D
## Shared world-scoped authority for committed 2D records. Required for every
## supported commit, move, and removal path.
var world_registry: PlacementWorldRegistry

## Plugin-owned allocator for attempt/reservation IDs. Configured by the host;
## used to mint the stable [PlacementLifecycleResult.attempt_id].
var lifecycle_allocator: PlacementLifecycleAllocator
## World and session identifiers surfaced on the canonical lifecycle result so
## backend consumers can correlate a commit without inspecting Godot nodes.
var world_id: StringName = &""
var session_id: StringName = &""

## Cached preview node.
var _preview: Node2D

## Last report from [method try_place].
var _last_report: PlacementReport



func configure(
	p_session: PlacementSession,
	p_objects_parent: Node2D,
	p_registry: SmoothOccupancyRegistry2D = null,
	p_world_registry: PlacementWorldRegistry = null,
	p_allocator: PlacementLifecycleAllocator = null,
	p_world_id: StringName = &"",
	p_session_id: StringName = &"",
) -> void:
	_session = p_session
	objects_parent = p_objects_parent
	occupancy_registry = p_registry
	world_registry = p_world_registry
	lifecycle_allocator = p_allocator
	world_id = p_world_id
	session_id = p_session_id


func get_last_report() -> PlacementReport:
	return _last_report


## Creates a preview instance for [param p_entry] and positions it at
## [param p_world_pos]. Returns the preview node or null on failure.
## The preview is tinted semi-transparent to distinguish it from committed objects.
## The preview is parented to [member objects_parent] so it inherits the correct
## transform space and is cleaned up when the parent is freed.
func create_preview_at(p_entry: ScenePlacementEntry, p_world_pos: Vector2) -> Node2D:
	clear_preview()
	if not PlacementPositioning2DUtils._is_valid_world_position(p_world_pos):
		return null
	if p_entry == null or p_entry.packed_scene == null:
		return null
	if objects_parent == null or not is_instance_valid(objects_parent):
		PlacementLogger.error("SmoothPlacementService: objects_parent missing or freed; cannot create preview.")
		return null
	var instance := p_entry.packed_scene.instantiate()
	if instance == null or not instance is Node2D:
		if instance:
			instance.queue_free()
		return null
	instance.set_meta(&"gp_preview", true)
	# Tint semi-transparent to indicate ghost/preview state.
	var node2d := instance as Node2D
	node2d.modulate = Color(1.0, 1.0, 1.0, 0.6)
	# Parent first, then set global position so transforms are correct.
	var authored_scale := node2d.scale
	var authored_skew := node2d.skew
	objects_parent.add_child(instance)
	node2d.global_transform = Transform2D(0.0, authored_scale, authored_skew, p_world_pos)
	_preview = instance
	return _preview


## Moves the existing preview to [param p_world_pos].
## The preview keeps its ghost tint from [method create_preview_at].
func move_preview_to(p_world_pos: Vector2) -> void:
	if not PlacementPositioning2DUtils._is_valid_world_position(p_world_pos):
		clear_preview()
		return
	if _preview and is_instance_valid(_preview):
		_preview.global_position = p_world_pos


## Rotates the current preview by [param p_degrees]. The committed node copies
## this rotation so the preview, validation, and registry use one transform.
## Returns the resulting preview rotation in degrees, or 0 when no preview exists.
## Non-finite degrees (a misconfigured rotate increment) are rejected loudly:
## NaN would otherwise poison the preview rotation permanently and spread to
## committed nodes.
func rotate_preview(p_degrees: float) -> float:
	if _preview and is_instance_valid(_preview):
		if not is_finite(p_degrees):
			PlacementLogger.error(
				"SmoothPlacementService.rotate_preview: non-finite degrees %s; keeping %.2f."
				% [str(p_degrees), _preview.global_rotation_degrees])
			return _preview.global_rotation_degrees
		_preview.global_rotation += deg_to_rad(p_degrees)
		return _preview.global_rotation_degrees
	return 0.0


## Returns true when the preview at [param p_world_pos] does not overlap
## any obstacle on [member occupied_mask] and does not conflict with the
## [member occupancy_registry].
##
## Validation order:
## 1. Check the smooth occupancy registry (primary authority).
## 2. If configured, run physics validation (optional secondary layer).
##
## [param p_rotation] overrides the preview's rotation for the overlap and
## registry check. Pass a float to validate at an explicit command pose;
## leave it null (the interactive default) to validate at the preview's pose.
##
## When [param p_entry] has no [member ScenePlacementEntry.footprint_2d],
## the check fails closed with an actionable error — callers must configure
## a footprint for smooth placement.
## The committed record whose space [param p_world_pos] would take, or null.
## [method validate_at] answers the same question as a boolean; a refusal that
## wants to name the blocker asks here.
func conflict_at(
	p_world_pos: Vector2,
	p_entry: ScenePlacementEntry,
	p_rotation: Variant = null,
) -> PlacementWorldRecord:
	if world_registry == null or p_entry == null:
		return null
	if not PlacementPositioning2DUtils._is_valid_world_position(p_world_pos):
		return null
	var fp: Vector2 = p_entry.footprint_2d if "footprint_2d" in p_entry else Vector2.ZERO
	if not fp.is_finite() or fp.x <= 0.0 or fp.y <= 0.0:
		return null
	var rot: float = p_rotation if p_rotation is float and p_rotation != null \
		else (_preview.global_rotation if _preview and is_instance_valid(_preview) else 0.0)
	if not is_finite(rot):
		return null
	return world_registry.find_conflict_2d(_world_rect_for(p_world_pos, fp, rot))


func validate_at(p_world_pos: Vector2, p_entry: ScenePlacementEntry, p_rotation: Variant = null) -> bool:
	if not PlacementPositioning2DUtils._is_valid_world_position(p_world_pos):
		return false
	if world_registry == null or p_entry == null or (p_rotation != null and not p_rotation is float):
		return false
	var fp: Vector2 = p_entry.footprint_2d if "footprint_2d" in p_entry else Vector2.ZERO
	if not fp.is_finite() or fp.x <= 0.0 or fp.y <= 0.0:
		PlacementLogger.error(("SmoothPlacementService: no positive footprint_2d configured on entry '%s'. "
			+ "Smooth placement requires a positive footprint_2d. "
			+ "Configure it on the ScenePlacementEntry resource.") % [p_entry.resource_path])
		return false
	# An explicit rotation is authoritative; otherwise use the preview's.
	var rot: float = p_rotation if p_rotation is float and p_rotation != null \
		else (_preview.global_rotation if _preview and is_instance_valid(_preview) else 0.0)
	if not is_finite(rot):
		return false
	if occupancy_registry != null and not occupancy_registry.can_occupy(p_world_pos, fp, rot):
		return false
	if world_registry != null:
		var world_rect := _world_rect_for(p_world_pos, fp, rot)
		if world_registry.find_conflict_2d(world_rect) != null:
			return false
	if occupied_mask > 0:
		var shape := RectangleShape2D.new()
		shape.size = fp
		if not _shape_is_free(p_world_pos, shape, rot):
			return false
	return true


## Attempts to place [param p_entry] at [param p_world_pos].
## Returns a [PlacementReport] carrying one canonical
## [PlacementLifecycleResult] (operation=commit, typed outcome/reason,
## stable attempt + placed-instance identity, geometry, and the opaque
## [param p_correlation_context]) so backend consumers never inspect nodes.
## [param p_pose] Optional authoritative command rotation in radians about
## +Z, used by the headless [PlacementRuntime] path. A float poses and
## validates this commit at that rotation; [code]null[/code] (the
## interactive default) inherits the live preview rotation exactly as before.
## The same resolved value drives validation, the committed node transform,
## occupancy registration, the world rect, and the lifecycle geometry, so
## those can never disagree.
func try_place(
	p_entry: ScenePlacementEntry,
	p_world_pos: Vector2,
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
	p_world_pos: Vector2,
	p_pose: Variant = null,
) -> PlacementReport:
	var projection_error := _projection_dependency_error(p_world_pos)
	if projection_error != &"":
		var report := p_attempt.reject(PlacementLifecycleResult.REASON_MISSING_DEPENDENCY,
			"SmoothPlacementService: 2D projection dependency unavailable: %s" % String(projection_error))
		report.lifecycle_result.add_diagnostic(&"missing_dependency_kind", &"projection")
		report.lifecycle_result.add_diagnostic(&"projection_error", projection_error)
		return report
	if world_registry == null:
		return p_attempt.reject(PlacementLifecycleResult.REASON_MISSING_DEPENDENCY,
			"SmoothPlacementService: world_registry not configured")
	if objects_parent == null:
		return p_attempt.reject(PlacementLifecycleResult.REASON_MISSING_DEPENDENCY,
			"SmoothPlacementService: objects_parent not set")
	if p_entry == null or p_entry.packed_scene == null:
		return p_attempt.reject(PlacementLifecycleResult.REASON_INVALID_DEFINITION,
			"SmoothPlacementService: invalid scene_entry entry")
	# Resolve the authoritative rotation ONCE. Everything below — validation,
	# the node transform, occupancy, the world rect, the lifecycle geometry —
	# reads this single value, so an explicit command pose can never be
	# validated at one angle and committed at another.
	var rot: float = p_pose if p_pose is float and p_pose != null \
		else (_preview.global_rotation if _preview and is_instance_valid(_preview) else 0.0)
	if not is_finite(rot) or (p_pose != null and not p_pose is float):
		return p_attempt.reject(PlacementLifecycleResult.REASON_INVALID_DEFINITION, "Smooth placement requires a finite world pose")
	if not validate_at(p_world_pos, p_entry, rot):
		var rejected := p_attempt.reject(PlacementLifecycleResult.REASON_OCCUPANCY_CONFLICT,
			PlacementCommitAttempt.MSG_BLOCKED, SERVICE_NAME)
		# Name the piece that holds the space, so the player who lost a race for
		# the same spot can see what beat them.
		PlacementExplain.stamp_occupancy_conflict(rejected.get_lifecycle_result(),
			conflict_at(p_world_pos, p_entry, rot))
		return rejected
	# Commit: parent first, then set global position so transforms are correct.
	var node := p_entry.packed_scene.instantiate()
	var node2d := node as Node2D
	if node2d == null:
		if node != null:
			node.free()
		return p_attempt.reject(PlacementLifecycleResult.REASON_ROLLBACK_FAILURE,
			PlacementCommitAttempt.MSG_INSTANTIATION_FAILED, SERVICE_NAME)
	# Keep the packed scene's root name with readable sibling numbering
	# ("Crate", "Crate_2") instead of engine-generated "@" names.
	var authored_scale := node2d.scale
	var authored_skew := node2d.skew
	objects_parent.add_child(node2d, true)
	# Apply the same rotation validation used, so the committed transform,
	# occupancy record, and lifecycle geometry all agree.
	node2d.global_transform = Transform2D(rot, authored_scale, authored_skew, p_world_pos)
	# Stable identity is part of the committed record contract, including
	# packed scenes that do not author a SceneEntryInstance child.
	var id := SceneEntryInstance.ensure_on(node2d, p_entry).placement_instance_id
	var fp: Vector2 = p_entry.footprint_2d
	# Register occupancy after successful commit.
	if occupancy_registry != null and not occupancy_registry.register(node2d, p_world_pos, fp, node2d.global_rotation):
		node2d.free()
		return p_attempt.reject(PlacementLifecycleResult.REASON_OCCUPANCY_CONFLICT,
			PlacementCommitAttempt.MSG_OCCUPIED, SERVICE_NAME)
	var world_rect := _world_rect_for(node2d.global_position, fp, node2d.global_rotation)
	var world_record := world_registry.register(
		id,
		node2d,
		p_entry,
		PlacementWorldRecord.Dimension.TWO_D,
		PlacementWorldRecord.CoordinateMode.SMOOTH,
		{},
		world_rect,
		node2d.global_transform,
		{
			&"identity_lookup": id,
			&"smooth_occupancy": SmoothOccupancyRegistry2D.Entry2D.new(
				node2d, fp, node2d.global_position, node2d.global_rotation),
		},
		_on_world_record_exiting,
	)
	if world_record == null:
		if occupancy_registry != null:
			occupancy_registry.unregister(node2d)
		node2d.free()
		return p_attempt.reject(PlacementLifecycleResult.REASON_OCCUPANCY_CONFLICT,
			PlacementCommitAttempt.MSG_TAKEN, SERVICE_NAME)
	p_attempt.report.placed = node2d
	var lifecycle := p_attempt.begin_commit(id)
	lifecycle.set_geometry(
		PlacementCommitAttempt.definition_key(p_entry), &"2d", &"smooth", &"", world_rect, fp,
		node2d.global_transform, node2d.global_rotation_degrees)
	lifecycle.add_transition(&"committed_root", String(id))
	clear_preview()
	return p_attempt.commit(lifecycle)


## Treat a non-coordinate projection result or loss of the canonical runtime
## Camera2D as a missing dependency. Headless/service-only smooth callers remain
## supported when they provide a finite world position directly.
func _projection_dependency_error(p_world_pos: Vector2) -> StringName:
	if not PlacementPositioning2DUtils._is_valid_world_position(p_world_pos):
		return &"projection_failed"
	if _session == null or _session.states == null or _session.states.targeting == null:
		return &""
	var targeting := _session.states.targeting
	if not targeting.positioner is GridPositioner2D or targeting.target_map == null:
		return &""
	return PlacementPositioning2DUtils._get_projection_error(targeting.target_map.get_viewport())


## Frees the cached preview node.
func clear_preview() -> void:
	if _preview and is_instance_valid(_preview):
		_preview.queue_free()
	_preview = null


## Returns the current preview node, or null if no preview exists.
func get_preview() -> Node2D:
	return _preview if is_instance_valid(_preview) else null


## Returns true when a preview exists and is still valid.
func has_preview() -> bool:
	return _preview != null and is_instance_valid(_preview)


func unregister_placed_node(p_node: Node2D) -> bool:
	if world_registry == null:
		return false
	return world_registry.remove_root(p_node)


func update_placed_node(p_node: Node2D, p_position: Vector2, p_footprint: Vector2, p_rotation: float) -> bool:
	if world_registry == null:
		return false
	var record := world_registry.get_record_for_root(p_node)
	if record == null or record.coordinate_mode != PlacementWorldRecord.CoordinateMode.SMOOTH:
		return false
	var old_transform := p_node.global_transform
	var old_snapshot: Array[SmoothOccupancyRegistry.Entry] = []
	if occupancy_registry != null:
		old_snapshot = occupancy_registry.snapshot_state()
	if occupancy_registry != null and not occupancy_registry.update(
		p_node, p_position, p_footprint, p_rotation):
		return false
	var updated := world_registry.update_root(
		p_node,
		p_node.global_transform,
		_world_rect_for(p_position, p_footprint, p_rotation),
		{&"smooth_occupancy": SmoothOccupancyRegistry2D.Entry2D.new(
			p_node, p_footprint, p_position, p_rotation)},
	)
	if updated:
		return true
	p_node.global_transform = old_transform
	if occupancy_registry != null:
		occupancy_registry.restore_state(old_snapshot)
	return false


func _on_world_record_exiting(p_record: PlacementWorldRecord, p_force: bool = false) -> bool:
	if p_record == null or world_registry == null:
		return false
	# SMOOTH removal never vetoes, but the flag still forwards: on the forced
	# path the transaction skips the removal hook and never rolls back.
	var node := p_record.root() as Node2D
	if node == null:
		if occupancy_registry != null:
			occupancy_registry.clear_invalid_entries()
		return true
	var snapshot: Array[SmoothOccupancyRegistry.Entry] = []
	if occupancy_registry != null:
		snapshot = occupancy_registry.snapshot_state()
	return world_registry.remove_transaction(
		p_record.placement_instance_id,
		_remove_projection.bind(node),
		_restore_projection.bind(snapshot),
		p_record.generation,
		p_force)


func _remove_projection(_p_record: PlacementWorldRecord, p_node: Node2D) -> bool:
	return occupancy_registry == null or occupancy_registry.unregister(p_node)


func _restore_projection(_p_record: PlacementWorldRecord, p_snapshot: Array[SmoothOccupancyRegistry.Entry]) -> bool:
	return occupancy_registry == null or occupancy_registry.restore_state(p_snapshot)


static func _world_rect_for(p_position: Vector2, p_footprint: Vector2, p_rotation: float) -> Rect2:
	# SSOT: delegate to the occupancy registry, mirroring the 3D service's
	# delegation to SmoothOccupancyRegistry3D. The registry owns the AABB
	# math for both dimensions; this keeps one implementation instead of three.
	return SmoothOccupancyRegistry2D._world_rect_for(p_position, p_footprint, p_rotation)


#region Internal

func _shape_is_free(p_pos: Vector2, p_shape: Shape2D, p_rotation: float) -> bool:
	# Use physics space query for overlap detection.
	var space := objects_parent.get_world_2d().direct_space_state if objects_parent and objects_parent.get_world_2d() else null
	if space == null:
		# No physics space — fail closed.
		return false
	var params := PhysicsShapeQueryParameters2D.new()
	params.shape = p_shape
	params.transform = Transform2D(p_rotation, p_pos)
	params.collision_mask = occupied_mask
	# Exclude preview by collision RID so self-intersection is reliable.
	# A Node2D reference is not a collision object; use the actual RID.
	if _preview and is_instance_valid(_preview):
		var preview_rids: Array[RID] = []
		_collect_collision_rids(_preview, preview_rids)
		params.exclude = preview_rids
	var results := space.intersect_shape(params, 1)
	return results.is_empty()


## Recursively collects collision RIDs from [param p_node] into [param p_rids].
## This ensures self-exclusion works for preview scenes with nested collision
## shapes, not just the root node.
static func _collect_collision_rids(p_node: Node, p_rids: Array[RID]) -> void:
	if p_node is CollisionObject2D:
		var rid: RID = (p_node as CollisionObject2D).get_rid()
		if rid.is_valid():
			p_rids.append(rid)
	for child in p_node.get_children():
		_collect_collision_rids(child, p_rids)

#endregion
