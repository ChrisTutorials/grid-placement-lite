## Atomic owner for controller/session registrations and device routing.
class_name PlacementSessionRegistry
extends RefCounted

## Emitted when the last registration for a session goes away — through an
## unregister, a controller replacement or a dead-controller prune. Those last
## two never reach the host's unregister path, so this is the only retirement
## notice they get.
signal session_retired(session: PlacementSession)

var _default_registration: PlacementSessionRegistration
var _registrations: Array[PlacementSessionRegistration] = []
var _device_to_registration: Dictionary = {}


func set_default_session(
	p_session: PlacementSession,
	p_terrain_selected_callback: Callable,
	p_entry_selected_callback: Callable,
) -> void:
	if _default_registration != null and _default_registration.session == p_session:
		_default_registration.connect_signals(p_terrain_selected_callback, p_entry_selected_callback)
		return
	if _default_registration != null:
		_remove_registration(_default_registration)
		_default_registration.dispose()
	_default_registration = PlacementSessionRegistration.new(null, p_session)
	_default_registration.connect_signals(p_terrain_selected_callback, p_entry_selected_callback)


func register_session(
	p_controller: Node,
	p_session: PlacementSession,
	p_device: int,
	p_terrain_selected_callback: Callable,
	p_entry_selected_callback: Callable,
) -> void:
	if p_controller == null or p_session == null:
		return
	prune_dead_registrations()
	if _default_registration != null and _default_registration.session == p_session and _registrations.is_empty():
		_default_registration.set_controller(p_controller, p_device)
		_registrations.append(_default_registration)
		_connect_device(_default_registration, p_device)
		_default_registration.connect_signals(p_terrain_selected_callback, p_entry_selected_callback)
		return
	var existing := get_registration_for_controller(p_controller)
	if existing != null:
		if existing == _default_registration and existing.session == p_session:
			existing.set_controller(p_controller, p_device)
			if not _registrations.has(existing):
				_registrations.append(existing)
			_connect_device(existing, p_device)
			existing.connect_signals(p_terrain_selected_callback, p_entry_selected_callback)
			return
		_remove_registration(existing)
		_release_registration(existing)

	var registration := PlacementSessionRegistration.new(p_controller, p_session, p_device)
	registration.connect_signals(p_terrain_selected_callback, p_entry_selected_callback)
	_registrations.append(registration)
	_connect_device(registration, p_device)


func unregister_session(p_controller: Node) -> void:
	prune_dead_registrations()
	var registration := get_registration_for_controller(p_controller)
	if registration == null:
		return
	_remove_device(registration)
	if registration == _default_registration:
		registration.clear_controller()
		_registrations.erase(registration)
		# The default registration stays as the routing fallback (unbound, its
		# session signals kept), but the session no longer has a controller.
		if not _session_has_surviving_registration(registration):
			session_retired.emit(registration.session)
		return
	_remove_registration(registration)
	_release_registration(registration)


func get_registration_for_controller(p_controller: Node) -> PlacementSessionRegistration:
	for registration: PlacementSessionRegistration in _registrations:
		if registration != null and registration.matches_controller(p_controller):
			return registration
	return null


func get_registration_for_session(p_session: PlacementSession) -> PlacementSessionRegistration:
	if _default_registration != null and _default_registration.session == p_session:
		return _default_registration
	for registration: PlacementSessionRegistration in _registrations:
		if registration != null and registration.session == p_session:
			return registration
	return null


func resolve_session_for_device(p_device: int) -> PlacementSession:
	prune_dead_registrations()
	if _device_to_registration.has(p_device):
		var registration: PlacementSessionRegistration = _device_to_registration[p_device]
		if registration != null and registration.session != null:
			return registration.session
		_device_to_registration.erase(p_device)
	if _default_registration != null and _default_registration.session != null:
		return _default_registration.session
	for registration: PlacementSessionRegistration in _registrations:
		if registration != null and registration.session != null:
			return registration.session
	return null


func get_active_sessions() -> Array[PlacementSession]:
	prune_dead_registrations()
	var sessions: Array[PlacementSession] = []
	for registration: PlacementSessionRegistration in _registrations:
		if registration != null and registration.session != null:
			sessions.append(registration.session)
	return sessions


func get_session_count() -> int:
	prune_dead_registrations()
	return _registrations.size()


func owns_session(p_session: PlacementSession) -> bool:
	prune_dead_registrations()
	return get_registration_for_session(p_session) != null


func get_place_machine(p_session: PlacementSession) -> PlaceModeMachine:
	var registration := get_registration_for_session(p_session)
	return registration.place_machine if registration != null else null


func get_brush_state(p_session: PlacementSession) -> BrushState:
	var registration := get_registration_for_session(p_session)
	return registration.brush_state if registration != null else null


func ensure_signals(
	p_session: PlacementSession,
	p_terrain_selected_callback: Callable,
	p_entry_selected_callback: Callable,
) -> void:
	var registration := get_registration_for_session(p_session)
	if registration != null:
		registration.connect_signals(p_terrain_selected_callback, p_entry_selected_callback)


func prune_dead_registrations() -> void:
	var dead: Array[PlacementSessionRegistration] = []
	for registration: PlacementSessionRegistration in _registrations:
		if registration == null:
			dead.append(registration)
			continue
		# The configured default has no controller until it is explicitly bound.
		# Once bound, however, a freed controller must invalidate its captured
		# session just like every other registration.
		if registration == _default_registration and not registration.is_controller_bound():
			continue
		if registration.is_controller_dead():
			dead.append(registration)
	for registration in dead:
		_remove_registration(registration)
		if registration == _default_registration:
			_default_registration = null
		_release_registration(registration)


func clear() -> void:
	# Empty the maps first so each registration is the last one it can see;
	# otherwise every disposal would find a sibling and keep the session-level
	# signals connected.
	var registrations: Array[PlacementSessionRegistration] = _registrations.duplicate()
	if _default_registration != null and not registrations.has(_default_registration):
		registrations.append(_default_registration)
	_registrations.clear()
	_device_to_registration.clear()
	_default_registration = null
	for registration: PlacementSessionRegistration in registrations:
		_release_registration(registration)


func _connect_device(p_registration: PlacementSessionRegistration, p_device: int) -> void:
	if p_device < 0:
		return
	var previous: PlacementSessionRegistration = _device_to_registration.get(p_device)
	if previous != null and previous != p_registration:
		previous.device_id = -1
	_device_to_registration[p_device] = p_registration


func _remove_device(p_registration: PlacementSessionRegistration) -> void:
	if p_registration == null:
		return
	if p_registration.device_id >= 0 and _device_to_registration.get(p_registration.device_id) == p_registration:
		_device_to_registration.erase(p_registration.device_id)
	p_registration.device_id = -1


func _remove_registration(p_registration: PlacementSessionRegistration) -> void:
	if p_registration == null:
		return
	_remove_device(p_registration)
	_registrations.erase(p_registration)


## Disposes [param p_registration], disconnecting its session's callbacks only
## when no other registration for that session survives. A session may be
## registered under several controllers at once (split-screen, or a demo that
## registers both a positioner and the host), and connect_signals() dedupes
## the identical bound callables into one shared connection per session.
func _release_registration(p_registration: PlacementSessionRegistration) -> void:
	if p_registration == null:
		return
	var surviving := _session_has_surviving_registration(p_registration)
	var session := p_registration.session
	p_registration.dispose(surviving)
	if not surviving and session != null:
		session_retired.emit(session)


func _session_has_surviving_registration(p_registration: PlacementSessionRegistration) -> bool:
	if p_registration.session == null:
		return false
	for other: PlacementSessionRegistration in _registrations:
		if other != null and other != p_registration and other.session == p_registration.session:
			return true
	return false
