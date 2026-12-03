## Scene-free drag service.

## All node-API calls removed: the host drives input/physics ticks
## via tick_input() and tick_physics().

## Hosted by GridPlacementHost.
class_name DragService
extends RefCounted

var _targeting_state: GridTargetingState
var _mode_state: ModeState
var _actions: PlacementActions
var drag_data: DragPathData = null

## Injected dependencies (set by [method configure]). The host provides
## these callbacks so the service doesn't need a scene-node reference.
var _deps: DragServiceDependencies

## Prevents multiple signal emissions in same physics frame.
var _last_signal_physics_frame: int = -1

## Test mode flag: when true, tick_input is a no-op (tests drive drag manually).
var _test_mode: bool = false


func _init() -> void:
	pass

## Injects all required dependencies. Call once before use.
## [param p_states] Shared states (targeting, mode, building).
## [param p_actions] Input action definitions.
## [param p_deps] Typed callbacks: has_selected_entry, get_brush_shape, try_build.
func configure(
	p_states: PlacementStates,
	p_actions: PlacementActions,
	p_deps: DragServiceDependencies = null,
) -> void:
	_targeting_state = p_states.targeting if p_states else null
	_mode_state = p_states.mode if p_states else null
	_actions = p_actions
	_deps = p_deps
	PlacementLogger.debug("[DragService] Dependencies resolved - targeting_state=%s, actions=%s" % [
		str(_targeting_state != null),
		str(_actions != null),
	])

## Returns runtime validation issues (empty when valid).
func get_runtime_issues() -> Array[String]:
	var issues: Array[String] = []
	if _targeting_state == null:
		issues.append("DragService requires _targeting_state")
	if _actions == null:
		issues.append("DragService requires _actions")
	if _deps != null and not _deps.is_valid():
		issues.append("DragService dependencies incomplete")
	return issues

## Public API: Start drag operation and return drag data.
func start_drag() -> DragPathData:
	return _start_drag()

## Public API: Stop drag operation.
func stop_drag() -> void:
	_stop_drag()


## Public API: Enable/disable test mode (suppresses tick_input processing).
func set_test_mode(enabled: bool) -> void:
	_test_mode = enabled

## Returns true if a drag is currently in progress.
func is_dragging() -> bool:
	return drag_data != null and drag_data.is_dragging


## Drag-build is a placement-mode activity: strokes open and build only
## while the session sits in a placement mode (PLACE). A MOVE or
## DEMOLISH confirm must pick/clear, never open a build stroke alongside
## it; a stroke abandoned by a mode switch goes inert instead of building
## through the new mode. Unknown mode fails closed (no stroke, no build).
func _in_placement_mode() -> bool:
	if _mode_state == null or not is_instance_valid(_mode_state):
		return false
	return PlacementEnums.is_placement_mode(_mode_state.current)


## Host-driven input tick. Called by GridPlacementHost._input(event).
## SINGLE mode does NOT support drag-placement — a single object is placed
## on confirm press (handled by the input handler's PLACE_SINGLE_OBJECT intent).
## Drag-placement is only available for multi-cell tools (LINE, RECTANGLE_*).
func tick_input(event: InputEvent) -> void:
	if _test_mode:
		return
	if not _actions or not InputMap.has_action(_actions.confirm_build):
		return
	# Release retires a live stroke BEFORE the selection/shape guards: the
	# press belonged to an older selection, and mode exit / palette switch
	# clears it mid-drag. Swallowing the release wedges the stroke — every
	# future press is ignored while is_dragging — with no error anywhere.
	if event.is_action_released(_actions.confirm_build):
		if is_dragging():
			_stop_drag()
		return
	# configure() allows null deps (unwired service): ignore input.
	if _deps == null or not _deps.is_valid():
		return
	# Guard: no scene_entry selected → skip drag.
	if not _deps.has_selected_entry.call():
		return
	# Guard: SINGLE mode does not drag-place. Multi-cell tools (LINE,
	# RECTANGLE_FILL, RECTANGLE_OUTLINE) use drag to define their shape.
	if _deps.get_brush_shape.call() == PlacementEnums.ObjectTool.SINGLE:
		return
	# Guard: no stroke outside placement modes. The release path above
	# stays ungated so a held stroke always retires on release.
	if not _in_placement_mode():
		return
	if event.is_action_pressed(_actions.confirm_build):
		if not is_dragging():
			_start_drag()

## Host-driven physics tick. Called by GridPlacementHost._physics_process(delta).
func tick_physics(delta: float) -> void:
	update_drag_state(delta)

## Public API: Update drag state and check for tile changes.
## Extracted for testability; tests can call this directly.
func update_drag_state(delta: float) -> void:
	if not is_dragging() or drag_data == null:
		return
	# A stroke abandoned by a mode switch retires instead of building
	# through the new mode.
	if not _in_placement_mode():
		drag_data.stop()
		return
	var old_tile := drag_data.target_tile
	if not _can_continue_dragging():
		drag_data.stop()
		return
	drag_data.update(delta)
	if drag_data.target_tile != old_tile:
		var current_physics_frame := Engine.get_physics_frames()
		if current_physics_frame == _last_signal_physics_frame:
			return
		_last_signal_physics_frame = current_physics_frame
		if drag_data.target_tile == drag_data.last_attempted_tile:
			return
		drag_data.last_attempted_tile = drag_data.target_tile
		# Guard: dependencies must be wired (null deps hold the stroke).
		if _deps == null or not _deps.is_valid():
			return
		# Callback path (host-wired).
		if not _deps.has_selected_entry.call():
			return
		if _deps.get_brush_shape.call() == PlacementEnums.ObjectTool.SINGLE:
			return
		drag_data.build_requests += 1
		_deps.try_build.call(PlacementEnums.PlacementType.DRAG)

func _start_drag() -> DragPathData:
	if is_dragging():
		return null
	# The stroke constructor reads positioner + map immediately; refuse a
	# mapless/freed start instead of null-crashing inside DragPathData.
	if _targeting_state == null \
		or not is_instance_valid(_targeting_state.positioner) \
		or not is_instance_valid(_targeting_state.target_map):
		return null
	drag_data = DragPathData.new(_targeting_state.positioner, _targeting_state)
	drag_data.last_attempted_tile = Vector2i(999999, 999999)
	_last_signal_physics_frame = -1
	return drag_data

func _stop_drag() -> void:
	if drag_data != null and drag_data.is_dragging:
		drag_data.is_dragging = false
		drag_data = null
		_last_signal_physics_frame = -1

func _can_continue_dragging() -> bool:
	if drag_data == null:
		return false
	if drag_data.positioner == null:
		return false
	# A level rebuild may free the map under a live stroke; update() would
	# script-error passing it to the typed map parameter. Retire instead.
	if drag_data.targeting_state == null:
		return false
	var map_raw := drag_data.targeting_state.target_map
	if map_raw == null or not is_instance_valid(map_raw):
		return false
	return true

## Rebinds the drag service to the active session's targeting state and
## closure callbacks. Called by [GridPlacementHost._activate_session]
## so the closures stop capturing the default session and start capturing the
## device-resolved one.

## Without this rebind, on multi-session / split-screen dispatch, drag input
## routes through callbacks that read `_session.states` (the host's fallback),
## not the activated session's states; drag-build fires from the wrong
## session's preview, terrain, and brush shape.

## Callbacks preserve backward-compat with the [method configure] default Callable()
## placeholders, so older call sites that don't rebind still work.
##
## [param p_actions] Optional per-session [PlacementActions] rebind, mirroring
## [method configure]. When passed (non-null), it replaces the cached
## `_actions` so `tick_input` reads the device-resolved session's action map
## instead of the default session's. The host's `_rebind_drag_service` passes
## `_get_actions_for_session(p_session)` here on split-screen dispatch.
func set_states(
	p_states: PlacementStates,
	p_deps: DragServiceDependencies = null,
	p_actions: PlacementActions = null,
) -> void:
	if p_states != null:
		# A stroke belongs to the session/press that started it. Rebinding
		# to another session mid-drag would drive the NEW session's builds
		# from the OLD session's cursor; retire the stroke instead.
		if is_dragging() and p_states.targeting != _targeting_state:
			_stop_drag()
		_targeting_state = p_states.targeting
		_mode_state = p_states.mode
	if p_deps != null:
		_deps = p_deps
	if p_actions != null:
		_actions = p_actions
