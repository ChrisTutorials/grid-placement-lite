## Runtime-owned collaborators for one controller/session relationship.
class_name PlacementSessionRegistration
extends RefCounted

var controller_ref: WeakRef
var session: PlacementSession
var device_id: int = -1
var place_machine: PlaceModeMachine
var brush_state: BrushState
var terrain_selected_callback: Callable
var entry_selected_callback: Callable
var disposed: bool = false


func _init(
	p_controller: Node,
	p_session: PlacementSession,
	p_device: int = -1,
) -> void:
	controller_ref = weakref(p_controller) if p_controller != null else null
	session = p_session
	device_id = p_device
	place_machine = PlaceModeMachine.new()
	if p_session != null:
		var states := p_session.get_states()
		if states != null and states.mode != null:
			place_machine.set_mode_state(states.mode)
	brush_state = BrushState.new()


func set_controller(p_controller: Node, p_device: int = -1) -> void:
	controller_ref = weakref(p_controller) if p_controller != null else null
	device_id = p_device


func clear_controller() -> void:
	controller_ref = null
	device_id = -1


func matches_controller(p_controller: Node) -> bool:
	return controller_ref != null and controller_ref.get_ref() == p_controller


func is_controller_bound() -> bool:
	return controller_ref != null


func is_controller_dead() -> bool:
	return is_controller_bound() and controller_ref.get_ref() == null


func connect_signals(
	p_terrain_selected_callback: Callable,
	p_entry_selected_callback: Callable,
) -> void:
	if disposed or session == null:
		return
	terrain_selected_callback = p_terrain_selected_callback.bind(session)
	if terrain_selected_callback.is_valid() and not session.terrain_selected.is_connected(terrain_selected_callback):
		session.terrain_selected.connect(terrain_selected_callback)
	entry_selected_callback = p_entry_selected_callback.bind(session)
	if entry_selected_callback.is_valid() and not session.entry_selected.is_connected(entry_selected_callback):
		session.entry_selected.connect(entry_selected_callback)


## [param p_keep_session_signals] leaves the session-level connections in
## place because another registration for the same session still depends on
## them: connect_signals() dedupes the identical bound callables, so the
## disconnect has to wait for the last registration.
func dispose(p_keep_session_signals: bool = false) -> void:
	if disposed:
		return
	disposed = true
	if session != null and not p_keep_session_signals:
		if terrain_selected_callback.is_valid() and session.terrain_selected.is_connected(terrain_selected_callback):
			session.terrain_selected.disconnect(terrain_selected_callback)
		if entry_selected_callback.is_valid() and session.entry_selected.is_connected(entry_selected_callback):
			session.entry_selected.disconnect(entry_selected_callback)
	if brush_state != null:
		brush_state.cancel_all()
	controller_ref = null
	session = null
	place_machine = null
	brush_state = null
	terrain_selected_callback = Callable()
	entry_selected_callback = Callable()
	device_id = -1
