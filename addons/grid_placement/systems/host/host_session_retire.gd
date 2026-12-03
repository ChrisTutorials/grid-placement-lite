## Host session retirement: cancels live gestures, drops layer stashes, and
## parks sessions in OFF, all scoped to one session.
##
## Extracted from GridPlacementHost (which was over its line ceiling): state
## (the per-session stashed object layers), behavior (build/manipulation/
## drag cancel, layer restore, programmatic exit), and lifecycle together.
## The host keeps thin delegates for the two public API methods
## ([method GridPlacementHost.cancel_all_drags],
## [method GridPlacementHost.exit_placement_for_session]); every internal
## call site goes through this collaborator.
##
## No class_name by convention (same as HostSceneConsumerBinder): the host
## references it through a preload const so headless runs resolve it
## without an editor import scan.
extends RefCounted


## Object layers stashed per session while terrain painting retargets the
## session map to a paint layer. Selecting an object restores the stashed
## layer so placement validates against the object map again instead of
## the leftover paint layer ("outside of the map").
var _object_layer_by_session: Dictionary = {}

var _host: GridPlacementHost


func _init(p_host: GridPlacementHost) -> void:
	_host = p_host


## Stash the session's current map as its object layer when first leaving
## non-terrain for terrain so object selection can restore it later. The
## existing stash itself marks "already in terrain": a terrain-to-terrain
## switch keeps the original object layer, the paint layer must never
## overwrite it.
func stash_object_layer(p_session: PlacementSession, p_map: TileMapLayer) -> void:
	if p_session == null:
		return
	if not _object_layer_by_session.has(p_session) and p_map != null:
		_object_layer_by_session[p_session] = p_map


## Restores the object layer stashed when terrain painting retargeted the
## session map, and forgets the stash. No stash (pure object flow) is a
## no-op; a freed layer, or one no longer in this session's maps (level
## switched under an armed terrain), is dropped instead of restored.
func restore_object_layer(p_session: PlacementSession) -> void:
	if p_session == null or not _object_layer_by_session.has(p_session):
		return
	var layer: TileMapLayer = _object_layer_by_session[p_session] as TileMapLayer
	_object_layer_by_session.erase(p_session)
	if layer == null or not is_instance_valid(layer):
		return
	if p_session.states == null or p_session.states.targeting == null:
		return
	if not p_session.states.targeting.maps.has(layer):
		return
	p_session.states.targeting.target_map = layer


## Forgets the stash without restoring (session teardown).
func drop_stash(p_session: PlacementSession) -> void:
	_object_layer_by_session.erase(p_session)


func cancel_build_state(p_session: PlacementSession) -> void:
	# Previews die, selections survive: the catalog/terrain pick is session
	# state that a build-mode toggle must preserve (multiplayer isolation),
	# while the ghost must vanish so targeting unlocks. The preview tick is
	# placement-mode gated, so a surviving selection cannot rebuild a ghost
	# outside placement.
	# In-flight gestures retire too: release-intent resolution completes
	# whatever drag/pending state it finds regardless of mode, so a stroke
	# abandoned by a mode switch would otherwise commit in the new mode.
	# Scoped to this session's registry state on purpose: the shared
	# coordinator stays bound to the active session, and canceling through
	# it here would kill a different session's live stroke in split-screen.
	_host._ensure_brush_state_for_session(p_session).cancel_all()
	var object_service := _host._object_placement_service_for_session(p_session)
	if object_service != null:
		object_service.clear_preview()
	if _host._object_placement_service_3d != null:
		_host._object_placement_service_3d.clear_session_preview(_host._session_id_for(p_session))
	_host._smooth_coordinator_or_create().clear_previews(p_session)


func cancel_manipulation(p_session: PlacementSession) -> void:
	if p_session == null or p_session.states == null or p_session.states.manipulation == null:
		return
	var data: ManipulationData = p_session.states.manipulation.data
	if data == null:
		return
	if data.action == PlacementEnums.Action.MOVE \
		and _host._group != null and _host._group.manipulation_service != null:
		# Session-correct cancel: the shared service acts on swapped
		# states, so point it at this session for the cancel and restore
		# the active binding afterwards. Without the swap, canceling an
		# inactive session would kill the ACTIVE session's carry instead.
		var svc := _host._group.manipulation_service
		var restore := _host._active_session if _host._active_session != null else _host._session
		svc.set_states(p_session.get_states())
		svc.cancel()
		if restore != null and restore.get_states() != null:
			svc.set_states(restore.get_states())
	else:
		p_session.states.manipulation.data = null
		p_session.states.manipulation.active_target_node = null


## Retires an in-flight object stroke owned by the leaving session. The
## drag service is shared, so only the owner's stroke stops — a sibling
## session's stroke (or none) is untouched.
func stop_drag(p_session: PlacementSession) -> void:
	if p_session == null or p_session.states == null:
		return
	if _host._group == null or _host._group.drag_service == null:
		return
	var drags := _host._group.drag_service
	if not drags.is_dragging() or drags.drag_data == null:
		return
	if drags.drag_data.targeting_state == p_session.states.targeting:
		drags.stop_drag()


## Shared implementation for the public cancel plus mode-exit paths.
func cancel_all_drags() -> void:
	if _host._group == null:
		return
	if _host._group.brush_coordinator:
		_host._group.brush_coordinator.cancel_all()
	# Coordinator-less (3D) sessions keep their drag/box state on the
	# registry brush state; retire it too. Idempotent in 2D, where the
	# coordinator shares this same object.
	var retire_session := _host._current_session()
	if retire_session != null:
		_host._ensure_brush_state_for_session(retire_session).cancel_all()
	if _host._group.drag_service:
		_host._group.drag_service.stop_drag()
	if _host._group.terrain_service:
		_host._group.terrain_service.cancel_terrain_drag_3d()
	# A canceled 3D object drag projected span ghosts. The hover tick leaves
	# an active span in place, so cancel has to drop them or the ghost freezes.
	_host._object_span_commit_3d.release_preview()


## Parks a session in OFF mode and clears its selection: the programmatic
## EXIT_TO_NONE. In-flight drags retire first (the same global abort the
## Esc path runs — a stroke abandoned by the exit must never commit
## afterwards); parking the mode then drives the mode-change cleanup,
## idles the place machine, and clearing the selection drives preview
## cleanup and brush-shape restoration through the deselect path. Unknown
## sessions are a no-op that returns false.
func exit_placement(p_session: PlacementSession) -> bool:
	if not _host.owns_session(p_session):
		return false
	_host._activate_session(p_session)
	cancel_all_drags()
	if p_session.states != null and p_session.states.mode != null:
		p_session.states.mode.current = PlacementEnums.Mode.OFF
	_host._get_place_machine_for_session(p_session).enter_idle()
	if p_session.selected_entry != null:
		p_session.selected_entry = null
		_host._brush_shape_policy.restore_after_entry(p_session)
	p_session.selected_terrain_name = &""
	return true
