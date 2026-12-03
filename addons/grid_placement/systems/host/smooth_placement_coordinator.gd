## Smooth-placement collaborator for [GridPlacementHost].
##
## Owns the host's smooth/free placement plumbing: per-session service
## instances, the shared occupancy registries, preview ticking, commit
## dispatch, preview rotation, move-target pre-validation, and
## SceneEntryInstance entry resolution. Extracted from GridPlacementHost so
## the host stays under its architecture ceiling; behavior is unchanged.
class_name SmoothPlacementCoordinator
extends RefCounted

var _host: GridPlacementHost

## Per-session smooth placement services, keyed by session instance.
var _smooth_services: Dictionary = {}
## Per-session 3D smooth placement services, keyed by session instance.
var _smooth_services_3d: Dictionary = {}
## Shared 2D smooth occupancy registry (all sessions in one placement world).
var _smooth_registry: SmoothOccupancyRegistry2D
## Shared 3D smooth occupancy registry.
var _smooth_registry_3d: SmoothOccupancyRegistry3D
## World-scoped GRID provider ids; session eviction must not unpublish them.
var _bridged_grid_ids: Dictionary = {}
var _bridge_revision := -1
var _bridge_world_generation := -1


func _init(p_host: GridPlacementHost) -> void:
	_host = p_host


## Tears down every per-session service and clears both registries.
func clear_all() -> void:
	for service in _smooth_services.values():
		var smooth_service := service as SmoothPlacementService
		if smooth_service != null:
			smooth_service.clear_preview()
	for service in _smooth_services_3d.values():
		var smooth_service_3d := service as SmoothPlacementService3D
		if smooth_service_3d != null:
			smooth_service_3d.clear_preview()
	_smooth_services.clear()
	_smooth_services_3d.clear()
	_bridged_grid_ids.clear()
	_bridge_revision = -1
	_bridge_world_generation = -1
	if _smooth_registry != null:
		_smooth_registry.clear_all()
	if _smooth_registry_3d != null:
		_smooth_registry_3d.clear_all()


## Returns true when a 2D or 3D smooth service is registered for
## [param p_session]. Test/demo inspection without exposing the raw maps.
func has_smooth_service_for(p_session: PlacementSession) -> bool:
	if p_session == null:
		return false
	return _smooth_services.has(p_session) or _smooth_services_3d.has(p_session)


## Total count of live per-session smooth services (2D + 3D).
## Test/demo inspection without exposing the raw maps.
func smooth_service_count() -> int:
	return _smooth_services.size() + _smooth_services_3d.size()


## Clears smooth services for [param p_session] and frees previews.
func clear_for_session(p_session: PlacementSession) -> void:
	if p_session == null:
		return
	var svc := _smooth_services.get(p_session) as SmoothPlacementService
	if svc != null:
		svc.clear_preview()
	_smooth_services.erase(p_session)
	# Also clear 3D services for this session.
	var svc3d := _smooth_services_3d.get(p_session) as SmoothPlacementService3D
	if svc3d != null:
		svc3d.clear_preview()
	_smooth_services_3d.erase(p_session)
	# Keep the shared registry — only clear on dispose or full reset.


## Clears live previews on [param p_session]'s cached smooth services without
## dropping the caches. Selection changes must route through here: the preview
## tick only moves an existing ghost, so a model switch or deselection would
## otherwise leave the previous model's ghost on screen while commits use the
## newly selected entry.
func clear_previews(p_session: PlacementSession) -> void:
	if p_session == null:
		return
	var svc := _smooth_services.get(p_session) as SmoothPlacementService
	if svc != null:
		svc.clear_preview()
	var svc3d := _smooth_services_3d.get(p_session) as SmoothPlacementService3D
	if svc3d != null:
		svc3d.clear_preview()


## Returns or lazily creates the [SmoothPlacementService] for [param p_session].
## A cached service whose objects_parent was freed (scene teardown) is evicted
## and rebuilt, so a torn-down environment can never serve stale placement work.
func placement_service_for_session(p_session: PlacementSession) -> SmoothPlacementService:
	if not is_instance_valid(p_session):
		return null
	if _smooth_services.has(p_session):
		var cached := _smooth_services[p_session] as SmoothPlacementService
		if cached != null and is_instance_valid(cached.objects_parent):
			return cached
		_smooth_services.erase(p_session)
	var building := p_session.states.building if p_session and p_session.states else null
	if building == null or not is_instance_valid(building.placed_parent) or not building.placed_parent is Node2D:
		return null
	var svc := SmoothPlacementService.new()
	svc.configure(p_session, building.placed_parent as Node2D,
		occupancy_registry_for_session(p_session), _host.get_placement_world_registry(),
		_host.get_lifecycle_allocator(), _host.get_placement_world_id(),
		_host._session_id_for(p_session))
	_smooth_services[p_session] = svc
	return svc


## Returns or lazily creates the [SmoothPlacementService3D] for [param p_session].
## Same stale-parent eviction contract as the 2D getter.
func placement_service_3d_for_session(p_session: PlacementSession) -> SmoothPlacementService3D:
	if not is_instance_valid(p_session):
		return null
	if _smooth_services_3d.has(p_session):
		var cached := _smooth_services_3d[p_session] as SmoothPlacementService3D
		if cached != null and is_instance_valid(cached.objects_parent):
			cached.attachment_settings = _attachment_settings_3d()
			cached.set_decor_resolver(_decor_resolver_3d())
			cached.set_decor_clearer(_decor_clearer_3d())
			return cached
	_smooth_services_3d.erase(p_session)
	var building := p_session.states.building if p_session and p_session.states else null
	if building == null or not is_instance_valid(building.placed_parent) or not building.placed_parent is Node3D:
		return null
	var svc := SmoothPlacementService3D.new()
	svc.configure(p_session, building.placed_parent as Node3D,
		occupancy_registry_3d(), _host.get_placement_world_registry_3d(),
		_host.get_lifecycle_allocator(), _host.get_placement_world_id(),
		_host._session_id_for(p_session))
	svc.attachment_settings = _attachment_settings_3d()
	svc.set_decor_resolver(_decor_resolver_3d())
	svc.set_decor_clearer(_decor_clearer_3d())
	svc.set_preview_diagnostic_sink(
		Callable(_host, "record_preview_diagnostic").bind(p_session))
	_smooth_services_3d[p_session] = svc
	return svc


## Clearable-decor authorities for SMOOTH 3D placement.
##
## The decor flag lives on the entry in the GRID service's mount registry, which
## is the same authority `PlacementValidation3D` reads for GRID placement. A
## SMOOTH placement that did not consult it could not place on a dressed cell
## at all: on a booted `demo_3d`, 6 dressed columns sat on real terrain, GRID
## accepted all 6, SMOOTH accepted 0.
##
## Returns a Callable answering whether a [PlacementWorldRecord]'s live root is
## clearable decor, or an invalid Callable when no GRID service owns this world.
## An invalid Callable fails closed inside the smooth service, which keeps the
## historical all-conflicts-block behaviour.
func _decor_resolver_3d() -> Callable:
	var grid_service := _decor_grid_service_3d()
	if grid_service == null:
		return Callable()
	return Callable(self, "_is_clearable_decor_record_3d").bind(grid_service)


## Returns a Callable removing a clearable-decor record through the GRID service
## that owns its mount projection, or an invalid Callable when there is none.
##
## Removal deliberately goes through the GRID service rather than
## `PlacementWorldRegistry.remove_root`: the world record is only half the
## state, and dropping it alone would strand the mount entry and leave the
## decor half-alive. The smoother must not do that itself.
func _decor_clearer_3d() -> Callable:
	var grid_service := _decor_grid_service_3d()
	if grid_service == null:
		return Callable()
	return Callable(self, "_clear_decor_record_3d").bind(grid_service)


func _decor_grid_service_3d() -> ObjectPlacementService3D:
	return _host._object_placement_service_3d


func _is_clearable_decor_record_3d(
	p_record: PlacementWorldRecord, p_grid_service: ObjectPlacementService3D) -> bool:
	if p_record == null or p_grid_service == null:
		return false
	var mount := _decor_mount_for(p_record, p_grid_service)
	return mount != null and mount.entry != null and mount.entry.is_clearable_decor


func _clear_decor_record_3d(
	p_record: PlacementWorldRecord, p_grid_service: ObjectPlacementService3D) -> bool:
	if p_record == null or p_grid_service == null:
		return false
	if not _is_clearable_decor_record_3d(p_record, p_grid_service):
		return false
	var root := p_record.root() as Node3D
	if root == null:
		return false
	# Unregister removes the mount projection and the world record together,
	# refusing when something else is still mounted on the prop.
	if not p_grid_service.unregister_placed_node(root):
		return false
	if is_instance_valid(root):
		root.free()
	return true


func _decor_mount_for(
	p_record: PlacementWorldRecord, p_grid_service: ObjectPlacementService3D) -> PlacementMount:
	var root := p_record.root() as Node3D
	if root == null or not is_instance_valid(root):
		return null
	var mounts := p_grid_service.get_mounts()
	if mounts == null:
		return null
	return mounts.placement_records.get(root) as PlacementMount


## Returns the same 3D settings resource bound to the scene-owned GRID service.
## Null means no GRID settings authority exists, preserving standalone SMOOTH
## behavior where INHERIT historically resolves OPTIONAL.
func _attachment_settings_3d() -> ObjectPlacementSettings3D:
	var grid_service := _host._object_placement_service_3d
	return grid_service.get_settings() if grid_service != null else null


## Returns or lazily creates the [SmoothOccupancyRegistry2D]. The registry is
## shared across all sessions in the same placement world so split-screen
## players see each other's objects as obstacles.
func occupancy_registry_for_session(_p_session: PlacementSession) -> SmoothOccupancyRegistry2D:
	if _smooth_registry == null:
		_smooth_registry = SmoothOccupancyRegistry2D.new()
	_smooth_registry.world_registry = _host.get_placement_world_registry()
	return _smooth_registry


## Returns or lazily creates the shared [SmoothOccupancyRegistry3D].
func occupancy_registry_3d() -> SmoothOccupancyRegistry3D:
	if _smooth_registry_3d == null:
		_smooth_registry_3d = SmoothOccupancyRegistry3D.new()
	_smooth_registry_3d.world_registry = _host.get_placement_world_registry_3d()
	return _smooth_registry_3d


## Pointer-driven smooth preview lifecycle.
## When the active session is in SMOOTH coordinate mode with a selected
## scene_entry, the ghost preview follows the positioner's live world position
## (written by GridPositioner2D on every mouse motion). This makes the
## preview track the pointer before the confirm click — not just at commit
## time. When the mode is not SMOOTH, nothing is selected, or the session
## has left placement, the preview is left untouched (commit/cleanup paths
## own those transitions). The placement gate is what keeps a surviving
## selection from rebuilding a stale ghost in info/move/demolish.
func tick_preview(p_session: PlacementSession) -> void:
	if p_session == null or p_session.states == null:
		return
	if p_session.placement_coordinate_mode != PlacementEnums.PlacementCoordinateMode.SMOOTH:
		return
	if p_session.selected_entry == null:
		return
	if p_session.states.mode == null \
		or not PlacementEnums.is_placement_mode(p_session.states.mode.current):
		return
	var targeting := p_session.states.targeting
	if targeting == null:
		return
	if _host._is_3d_session(p_session):
		_tick_preview_3d(p_session, targeting)
	else:
		_tick_preview_2d(p_session, targeting)


func _tick_preview_2d(p_session: PlacementSession, p_targeting: GridTargetingState) -> void:
	var smooth_svc := placement_service_for_session(p_session)
	if smooth_svc == null:
		return
	var world_pos := p_targeting.smooth_world_position
	if world_pos == Vector2.ZERO and not p_targeting.has_live_smooth_position:
		return
	if not smooth_svc.has_preview():
		smooth_svc.create_preview_at(p_session.selected_entry, world_pos)
	else:
		smooth_svc.move_preview_to(world_pos)


func _tick_preview_3d(p_session: PlacementSession, p_targeting: GridTargetingState) -> void:
	if p_session.selected_entry != null and p_session.selected_entry.is_grid_socket_mount():
		return
	var smooth_svc := placement_service_3d_for_session(p_session)
	if smooth_svc == null:
		return
	_bridge_if_grid_changed(p_session, smooth_svc)
	var world_pos := p_targeting.smooth_world_position_3d
	if world_pos == Vector3.ZERO and not p_targeting.has_live_smooth_position_3d:
		return
	if not smooth_svc.has_preview():
		smooth_svc.create_preview_at(p_session.selected_entry, world_pos)
	else:
		smooth_svc.move_preview_to(world_pos)


## Refreshes world sockets, including moves and same-count restore replacements.
func _bridge_if_grid_changed(p_session: PlacementSession, p_smooth_svc: SmoothPlacementService3D) -> void:
	var grid_svc: ObjectPlacementService3D = _host._object_placement_service_3d
	if grid_svc == null or p_smooth_svc == null or p_smooth_svc.socket_registry == null:
		return
	if _bridge_revision == grid_svc.get_mounts().revision \
		and _bridge_world_generation == p_smooth_svc.world_registry.generation():
		return
	bridge_grid_providers_3d(p_session, p_smooth_svc)


## Publishes SMOOTH world sockets for GRID-placed providers (walls, floors)
## into [param p_session]'s SMOOTH registry, so socket consumers (ceilings,
## pillars, trims) snap in SMOOTH mode exactly as they do to SMOOTH-placed
## providers. Geometry refresh preserves socket reservations; removed providers are
## unpublished. Returns the number of newly bridged providers.
func bridge_grid_providers_3d(p_session: PlacementSession, p_smooth_svc: SmoothPlacementService3D = null) -> int:
	var grid_svc: ObjectPlacementService3D = _host._object_placement_service_3d
	if grid_svc == null:
		return 0
	var smooth_svc := p_smooth_svc if p_smooth_svc != null else placement_service_3d_for_session(p_session)
	if smooth_svc == null or smooth_svc.socket_registry == null:
		return 0
	_prune_dead_bridges(p_session, smooth_svc.socket_registry)
	var bridged: Dictionary = _bridged_grid_ids
	var count := 0
	for node in grid_svc.get_placed_nodes():
		if _bridge_grid_node(smooth_svc.socket_registry, bridged, node):
			count += 1
	_bridge_revision = grid_svc.get_mounts().revision
	_bridge_world_generation = smooth_svc.world_registry.generation()
	return count


func _bridge_grid_node(p_registry: SmoothSocketRegistry3D, p_bridged: Dictionary, p_node: Node3D) -> bool:
	if p_node == null or not is_instance_valid(p_node):
		return false
	var grid_svc: ObjectPlacementService3D = _host._object_placement_service_3d
	if grid_svc == null:
		return false
	var entry := grid_svc.get_save_metadata(p_node).get("entry") as ScenePlacementEntry
	if entry == null:
		return false
	var profile := entry.snap_profile_3d
	if profile == null or profile.smooth_sockets == PlacementSnapProfile3D.SmoothSocketKind.NONE:
		return false
	var provider_id := _grid_provider_id(p_node)
	var was_bridged := p_bridged.has(provider_id)
	var footprint: Vector3 = entry.footprint_3d_world if "footprint_3d_world" in entry else Vector3.ZERO
	if footprint == Vector3.ZERO:
		footprint = PlacementObjectUtils.world_mesh_bounds(p_node).size
	if footprint == Vector3.ZERO:
		return false
	SmoothSocketResolver3D.publish_for(
		p_registry, provider_id, p_node.global_position, p_node.global_rotation.y,
		footprint, profile)
	p_bridged[provider_id] = weakref(p_node)
	return not was_bridged


## Stable bridge id for a GRID node: its world-record instance id when
## registered, else a node-unique fallback.
func _grid_provider_id(p_node: Node3D) -> String:
	var registry := _host.get_placement_world_registry_3d()
	if registry != null:
		var record := registry.get_record_for_root(p_node)
		if record != null and not String(record.placement_instance_id).is_empty():
			return String(record.placement_instance_id)
	return "gridnode:%d" % p_node.get_instance_id()


## Unpublishes bridged providers whose node is gone (demolish, restore).
func _prune_dead_bridges(_p_session: PlacementSession, p_registry: SmoothSocketRegistry3D) -> void:
	var bridged: Dictionary = _bridged_grid_ids
	var nodes := _host._object_placement_service_3d.get_placed_nodes()
	var live_ids: Dictionary[String, bool] = {}
	for node: Node3D in nodes:
		live_ids[_grid_provider_id(node)] = true
	var doomed: Array = []
	for provider_id in bridged:
		var ref: WeakRef = bridged[provider_id] as WeakRef
		if ref == null or not is_instance_valid(ref.get_ref()) or not nodes.has(ref.get_ref()):
			doomed.append(provider_id)
	for provider_id in doomed:
		if not live_ids.has(str(provider_id)):
			p_registry.unpublish_provider(str(provider_id))
		bridged.erase(provider_id)


## Commits smooth placement at the session's smooth world position via the
## dimension service.
func dispatch_placement(p_session: PlacementSession, p_correlation_context: Dictionary = {}, p_attempt_id: StringName = &"") -> PlacementReport:
	var targeting := p_session.states.targeting if p_session.states else null
	if targeting == null:
		return _host._failure_report("Smooth placement: no targeting state", PlacementEnums.Action.PLACE, {}, PlacementLifecycleResult.REASON_MISSING_DEPENDENCY)
	var building := p_session.states.building if p_session.states else null
	if building == null or not is_instance_valid(building.placed_parent):
		return _host._failure_report("Smooth placement: no placed parent", PlacementEnums.Action.PLACE, {}, PlacementLifecycleResult.REASON_MISSING_DEPENDENCY)
	var entry := p_session.selected_entry
	if entry == null:
		return _host._failure_report("Smooth placement: no selected scene_entry", PlacementEnums.Action.PLACE, {}, PlacementLifecycleResult.REASON_INVALID_DEFINITION)

	if _host._is_3d_session(p_session):
		return _dispatch_placement_3d(p_session, targeting, entry, p_correlation_context, p_attempt_id)
	return _dispatch_placement_2d(p_session, targeting, entry, p_correlation_context, p_attempt_id)

func _dispatch_placement_2d(p_session: PlacementSession, p_targeting: GridTargetingState, p_entry: ScenePlacementEntry, p_correlation_context: Dictionary = {}, p_attempt_id: StringName = &"") -> PlacementReport:
	var smooth_svc := placement_service_for_session(p_session)
	if smooth_svc == null:
		return _host._failure_report("Smooth placement: service not configured", PlacementEnums.Action.PLACE, {}, PlacementLifecycleResult.REASON_MISSING_DEPENDENCY)
	var world_pos := p_targeting.smooth_world_position
	if not smooth_svc.has_preview():
		smooth_svc.create_preview_at(p_entry, world_pos)
	else:
		smooth_svc.move_preview_to(world_pos)
	return smooth_svc.try_place(p_entry, world_pos, p_correlation_context, null, p_attempt_id)

func _dispatch_placement_3d(p_session: PlacementSession, p_targeting: GridTargetingState, p_entry: ScenePlacementEntry, p_correlation_context: Dictionary = {}, p_attempt_id: StringName = &"") -> PlacementReport:
	if p_entry != null and p_entry.is_grid_socket_mount():
		return _host._failure_report("Socket mounts snap on the GRID path in every coordinate mode", PlacementEnums.Action.PLACE, {}, PlacementLifecycleResult.REASON_INVALID_DEFINITION)
	var smooth_svc := placement_service_3d_for_session(p_session)
	if smooth_svc == null:
		return _host._failure_report("Smooth placement 3D: service not configured", PlacementEnums.Action.PLACE, {}, PlacementLifecycleResult.REASON_MISSING_DEPENDENCY)
	bridge_grid_providers_3d(p_session, smooth_svc)
	var world_pos := p_targeting.smooth_world_position_3d
	if not smooth_svc.has_preview():
		smooth_svc.create_preview_at(p_entry, world_pos)
	else:
		smooth_svc.move_preview_to(world_pos)
	return smooth_svc.try_place(p_entry, world_pos, p_correlation_context, null, p_attempt_id)

## Seats the smooth cursor for one shape-commit cell from the ordered sim's
## accepted rect centers (the exact seats the sim validated, anchor offsets
## included). Falls back to [param p_fallback] when the sim was skipped or
## its rects don't parallel the commit cells.
func seat_shape_commit_cursor(
	p_session: PlacementSession,
	p_rects: Array[Rect2],
	p_index: int,
	p_fallback: Vector2,
) -> void:
	var targeting := p_session.states.targeting \
		if p_session != null and p_session.states != null else null
	if targeting == null:
		return
	if p_index >= 0 and p_index < p_rects.size():
		targeting.smooth_world_position = p_rects[p_index].get_center()
	else:
		targeting.smooth_world_position = p_fallback


## True when rotate input should affect a live smooth preview.
func smooth_preview_applies(p_session: PlacementSession) -> bool:
	if p_session == null or p_session.states == null:
		return false
	if p_session.placement_coordinate_mode != PlacementEnums.PlacementCoordinateMode.SMOOTH:
		return false
	var mode: int = p_session.states.mode.current if p_session.states.mode else PlacementEnums.Mode.OFF
	if not PlacementEnums.is_placement_mode(mode):
		return false
	if p_session.selected_entry == null:
		return false
	if _host._is_3d_session(p_session) and p_session.selected_entry.is_grid_socket_mount():
		return false
	var manipulation := p_session.states.manipulation
	return manipulation == null or manipulation.active_manipulatable == null

## Rotates the active smooth preview: 2D uses the configured increment, 3D a
## fixed yaw step.
func dispatch_preview_rotate(p_session: PlacementSession, p_clockwise: bool) -> void:
	if p_session == null:
		return
	var settings := _host._get_manipulation_settings()
	if settings != null and not settings.enable_rotate:
		return
	if _host._is_3d_session(p_session):
		var smooth_3d := placement_service_3d_for_session(p_session)
		if smooth_3d != null:
			smooth_3d.rotate_preview(1 if p_clockwise else -1)
		return
	var smooth_2d := placement_service_for_session(p_session)
	if smooth_2d != null:
		var increment: float = settings.rotate_increment_degrees if settings != null else 90.0
		smooth_2d.rotate_preview(-increment if p_clockwise else increment)


## Pre-validates a move target against the smooth occupancy registries.
## Returns true when the target position is occupied by another smooth-placed
## object (excluding the object being moved).
func move_blocked(p_move: ManipulationData) -> bool:
	if p_move == null or p_move.target == null or p_move.source == null:
		return false
	var target_node: Node = p_move.target.root
	var source: Manipulatable = p_move.source
	var source_node: Node = source.root
	var entry: ScenePlacementEntry = entry_for_node(source_node)
	if entry == null:
		return false
	var source_world_record := _host.get_placement_world_registry_3d().get_record_for_root(
		source_node as Node3D) if source_node is Node3D else null
	if source_world_record != null and source_world_record.occupancy_evidence == null:
		# EDGE/FACE socket records deliberately have no physical AABB evidence;
		# their mount-vs-SMOOTH overlap remains uncertified. Let the specialized
		# GRID projection validate the target socket instead.
		return false
	# The registry is keyed on the SOURCE node (registered at placement).
	# Exclude it so the object's own entry does not block its move.
	var exclude_node: Node = source_node
	if target_node is Node2D:
		var target2d := target_node as Node2D
		var fp: Vector2 = entry.footprint_2d if "footprint_2d" in entry else Vector2.ZERO
		if fp == Vector2.ZERO:
			return false
		var exclude2d: Node2D = exclude_node as Node2D if exclude_node is Node2D else null
		if _smooth_registry != null and not _smooth_registry.can_occupy(
			target2d.global_position, fp, target2d.global_rotation, exclude2d):
			return true
		var world_conflict_2d := _host.get_placement_world_registry().find_conflict_2d(
			SmoothPlacementService._world_rect_for(
				target2d.global_position, fp, target2d.global_rotation), exclude2d)
		return world_conflict_2d != null
	if target_node is Node3D and _smooth_registry_3d != null:
		var target3d := target_node as Node3D
		var fp: Vector3 = entry.footprint_3d_world if "footprint_3d_world" in entry else Vector3.ZERO
		if fp == Vector3.ZERO:
			return false
		var exclude3d: Node3D = exclude_node as Node3D if exclude_node is Node3D else null
		if not _smooth_registry_3d.can_occupy(target3d.global_position, fp, target3d.global_rotation.y, exclude3d):
			return true
		if _host.is_lenient_ground_move(p_move):
			# Lenient GRID moves ignore grid-neighbor volumes (the grid
			# projection owns column occupancy); the smooth-registry veto
			# above still protects smooth-placed objects.
			return false
		var world_conflict := _host.get_placement_world_registry_3d().find_conflict_3d(
			SmoothPlacementService3D.world_aabb(target3d.global_position, fp, target3d.global_rotation.y),
			exclude3d)
		return world_conflict != null
	return false


## Resolves the entry that created a committed node through its persisted
## SceneEntryInstance component. Manipulatable only owns transform settings.
func entry_for_node(p_node: Node) -> ScenePlacementEntry:
	if p_node == null:
		return null
	var instance := p_node as SceneEntryInstance
	if instance == null:
		var components: Array[Node] = p_node.find_children("", "SceneEntryInstance", true, false)
		if not components.is_empty():
			instance = components[0] as SceneEntryInstance
	return instance.scene_entry if instance != null else null


## Callable resolver: returns the 3D footprint for a smooth-placed node.
func footprint_resolver_3d(p_node: Node) -> Vector3:
	var entry := entry_for_node(p_node)
	return entry.footprint_3d_world if entry != null else Vector3.ZERO

