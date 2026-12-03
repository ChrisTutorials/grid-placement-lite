## The 2D placement cursor. Snaps to the center of the tile under the mouse
## or moves tile by tile with the keyboard.
##
## How it moves is set in [GridTargetingSettings]. It only moves the cursor;
## rotating and flipping are handled by [ManipulationParent].
class_name GridPositioner2D
extends Node2D

## The player session this cursor belongs to. When set, the cursor connects
## to the nearest [GridPlacementHost] when it enters the scene.
@export var session : PlacementSession

## Optional actor this cursor places for (player, NPC, AI agent). The session
## is the authority; this is the scene-authored shortcut for it. Leave empty
## for actor-free placement. Assigning it at runtime rebinds the session.
@export var placer_root : Node :
	set(value):
		var previous := placer_root
		placer_root = value
		_apply_placer_root(previous)

# Enums are defined in logic/utils
const LOG_PREFIX : String = "[GridPositioner2D]"

#region Member variables
var _debug_settings: PlacementDebugSettings = null

# Explicitly injected dependencies (no service locator usage inside this class)
var _actions: PlacementActions = null

## Targeting state that holds a reference to this positioner.
var _targeting_state : GridTargetingState :
	set(value):
		if(_targeting_state == value):
			return

		remove_self_as_positioner()
		_targeting_state = value

		if is_instance_valid(_targeting_state):
			_targeting_state.positioner = self

## Re-binds to a new targeting state at runtime. Without this, a positioner
## configured with the fallback session writes coordinates against a stale map
## while the rule reads the active map, so WithinTilemapBoundsRule rejects
## valid cells (gbd-s-valid-map-area-regression).
func set_targeting_state(p_targeting_state: GridTargetingState) -> void:
	_targeting_state = p_targeting_state

var _targeting_settings : GridTargetingSettings
var _positioner_policy := PositionerPolicy.new()
var _cursor_screen_resolver := CursorScreenResolver.new()

## Optional cursor-source callable returning a screen position; null or unset
## falls back to the real viewport mouse. Tests inject a fixed value:
##   positioner.cursor_source = func(): return Vector2(100, 100)
var cursor_source: Callable

## Policy answering pointer-over-UI. 2D does not gate on it (the GUI already
## consumes a press before the host's unhandled input); it only names that
## press in the failure evidence. Headless tests inject a stub.
var ui_policy: PositionerUIPolicy = PositionerUIPolicy.new()
#endregion

#region Constants & Labels

#endregion

## Fail-fast: scenes and tests set dependencies explicitly.
func _init() -> void:
	pass

func _ready() -> void:
	# Invisible until dependencies are injected.
	visible = false
	# Host pattern: an exported session self-configures and registers with the
	# host.

	if session != null:
		_self_configure_from_session()
		_apply_placer_root(null)


## Writes [member placer_root] to the session through the session's precedence
## rule: an explicit binding this positioner did not write wins.
func _apply_placer_root(p_previous: Node) -> void:
	if session == null:
		return
	session.bind_positioner_placer_root(placer_root, p_previous)

var _mode_state : ModeState :
	set(value):
		if is_instance_valid(_mode_state):
			_mode_state.mode_changed.disconnect(_on_mode_changed)

		_mode_state = value

		if is_instance_valid(_mode_state):
			_on_mode_changed(_mode_state.current)
			_mode_state.mode_changed.connect(_on_mode_changed)

# Last known mouse world position, cached for per-frame follow.
var _last_mouse_world: Vector2 = Vector2.ZERO
var _has_mouse_world: bool = false

## Public flag & API for enabling/disabling input processing (used by tests)
var input_processing_enabled: bool = false

#region INPUT_STATE
# Last mouse input gate evaluation and projection snapshot.
var _last_mouse_input_status := PlacementMouseInputStatus.new()


# Last manual recenter mode, for diagnostics/tests.
var _last_manual_recenter_mode: int = PlacementEnums.CenteringMode.CENTER_ON_SCREEN

#endregion

#region VISIBILITY_DIAGNOSTICS
# Most recent visibility toggle reason, for diagnostics.
var _last_visibility_event_reason: String = ""
#endregion

#region PROCESS
func _physics_process(delta: float) -> void:
	# STATE_FLOW diagnostics only; check mode before building the string.
	if _is_state_flow_logging_enabled():
		_log_state_flow(to_diagnostic_string())
#endregion

func _process(delta: float) -> void:
	# Detect external visibility changes against the computed expectation.
	if _targeting_settings != null and _mode_state != null:
		var expected_vis := should_be_visible()
		if visible != expected_vis:
			_log_visibility("visibility mismatch: current=%s expected=%s (mode=%s)" % [str(visible), str(expected_vis), str(_mode_state.current)])

	var mode_now: PlacementEnums.Mode = _mode_state.current if _mode_state else PlacementEnums.Mode.OFF

	# Reconcile to computed visibility so scene-load frames land in the intended state.
	var reconcile := _positioner_policy.visibility_reconcile(mode_now, visible, _last_mouse_input_status, _has_mouse_world)
	_apply_visibility_result(reconcile)

	# Apply per-tick retention decisions for hide_on_handled.
	var tick_res: MouseEventVisibilityResult = _positioner_policy.visibility_on_process_tick(
		mode_now,
		is_input_ready(),
		_last_mouse_input_status,
		_has_mouse_world
	)
	_apply_visibility_result(tick_res)

## Public API used by tests to enable input handling on this node.
func set_input_processing_enabled(p_enabled: bool) -> void:
	var was_enabled := input_processing_enabled
	input_processing_enabled = p_enabled
	set_process_input(p_enabled)
	_log_state_flow("set_input_processing_enabled -> %s (was=%s)" % [str(p_enabled), str(was_enabled)])
	if p_enabled and not was_enabled:
		_apply_recenter_on_enable()

func is_input_processing_enabled() -> bool:
	return input_processing_enabled

## Public helper: returns true when dependencies are injected and a target map is assigned
func is_input_ready() -> bool:
	return _targeting_state != null and _targeting_state.target_map != null

## True when all critical dependencies (settings, mode state) are injected.
func are_dependencies_ready() -> bool:
	return _targeting_settings != null and _mode_state != null

## Self-configures from [member session] and registers with the nearest
## [GridPlacementHost] for input routing.
func _self_configure_from_session() -> void:
	set_dependencies(
		session.get_states(),
		session.grid_placement_bundle,
			session.get_actions(),
		true
	)
	_apply_positioning_and_visibility_sequence.call_deferred()
	_log_state_flow("_self_configure_from_session -> %s" % to_diagnostic_string())
	# Register with the host for input routing (split-screen support).
	_register_with_host()

## Registers this positioner's [member session] with the nearest host.
func _register_with_host() -> void:
	var host := GridPlacementHost.find_host_from(self)
	if host != null and session != null:
		host.register_session(self, session)

## Handles mouse and keyboard input for the positioner.
func _input(event : InputEvent) -> void:
	# Return early when critical dependencies are not injected.
	if not are_dependencies_ready():
		return

	# Trace every input event.
	_log_mouse("GridPositioner2D._input() called with event: %s" % str(event))

	if not is_input_ready():
		_log_mouse("GridPositioner2D._input() gated - input not ready")
		return

	if event is InputEventMouseButton and (event as InputEventMouseButton).pressed \
			and ui_policy != null and ui_policy.is_over_ui(get_viewport()):
		var host := GridPlacementHost.find_host_from(self)
		if host != null:
			host.record_ui_consumed_gesture(event)

	if event is InputEventMouseMotion:
		var motion: InputEventMouseMotion = event
		var current_mode: PlacementEnums.Mode = _mode_state.current if _mode_state else PlacementEnums.Mode.OFF

		_handle_mouse_motion_event(motion, current_mode)

	if _actions != null and _targeting_settings.enable_keyboard_input:

		if _is_disabled_in_off_mode():
			return

		if event is InputEventKey and event.pressed and not event.echo:
			var key_event := event as InputEventKey
			_log_mouse("GridPositioner2D received key event: %s" % str(key_event.keycode))

			var tile_change: Vector2i = PositionerPolicy.get_tile_delta_from_key_event(key_event, _actions)

			if tile_change != Vector2i.ZERO and _targeting_state and _targeting_state.positioner:
				_move_positioner_by_tile(tile_change)

			# Recenter action: snap to camera/viewport center.
			if key_event.is_action_pressed(_actions.positioner_center):
				_log_mouse("Recenter action detected, calling _apply_recenter()")
				_apply_recenter()
			else:
				_log_mouse("Key %s is not positioner_center action (%s)" % [str(key_event.keycode), str(_actions.positioner_center)])

			# Rotation input is handled by ManipulationParent.

## Handles one mouse-motion event: snapped move and visibility.
func _handle_mouse_motion_event(motion: InputEventMouseMotion, current_mode: PlacementEnums.Mode) -> void:
	# The mouse gate applies in every mode.
	var input_allowed: bool = _mouse_input_gate()

	_last_mouse_input_status.allowed = input_allowed
	_last_mouse_input_status.method_name = "mouse_motion"
	# Update world position only when input is allowed.
	if input_allowed:
		_last_mouse_input_status.world = _convert_screen_to_world(motion.position)

	var vis_result: MouseEventVisibilityResult = _positioner_policy.visibility_on_mouse_event(current_mode, input_allowed)
	_log_mouse("_handle_mouse_motion_event: input_allowed=%s vis_result.apply=%s vis_result.visible=%s vis_result.reason=%s" % [str(input_allowed), str(vis_result.apply), str(vis_result.visible), str(vis_result.reason)])
	_apply_visibility_result(vis_result)

	if not input_allowed:
		return

	var world_pos: Vector2 = _convert_screen_to_world(motion.position)
	# Track the live world position for smooth placement.
	_targeting_state.smooth_world_position = world_pos
	_targeting_state.has_live_smooth_position = true

	var target_tile: Vector2i = PlacementPositioning2DUtils.get_tile_from_global_position(world_pos, _targeting_state.target_map)
	PlacementPositioning2DUtils.move_to_tile_center(self, target_tile, _targeting_state.target_map)

	_last_mouse_world = world_pos
	_has_mouse_world = true
	# The pointer this seat was computed from, and the seat it produced: a
	# captured attempt cannot re-read a delivered event, and only the tile can
	# prove the seat still belongs to that pointer.
	_targeting_state.pick_screen_2d = motion.position
	_targeting_state.pick_cell_2d = target_tile
	_targeting_state.has_live_pick_screen_2d = true

	## Centralized screen-to-world conversion via PlacementPositioning2DUtils.
func _convert_screen_to_world(screen_pos: Vector2) -> Vector2:

	var viewport: Viewport = _targeting_state.target_map.get_viewport()

	return PlacementPositioning2DUtils.convert_screen_to_world_position(screen_pos, viewport)

	## Moves back to the cached mouse world location, or the viewport center.
func _move_to_cached_mouse_world() -> Vector2i:
	if not _has_mouse_world or not is_input_ready():
		_log_positioning("move_to_cached_mouse_world -> fallback (has_cache=%s input_ready=%s)" % [str(_has_mouse_world), str(is_input_ready())])
		return move_to_viewport_center_tile()

	var map := _targeting_state.target_map
	var cached_tile: Vector2i = PlacementPositioning2DUtils.get_tile_from_global_position(_last_mouse_world, map)
	PlacementPositioning2DUtils.move_to_tile_center(self, cached_tile, map)
	_log_positioning("moved to cached mouse world -> tile %s pos %s" % [str(cached_tile), str(global_position)])
	return cached_tile

## Caches the current global position as the mouse world reference.
func _cache_current_world_position() -> void:
	_last_mouse_world = global_position
	_has_mouse_world = true

## Active viewport for the current target map, or null.
func _get_active_viewport() -> Viewport:
	return _targeting_state.target_map.get_viewport() if is_input_ready() else null

## Active Camera2D for a viewport, or null.
func _get_active_camera(p_vp: Viewport) -> Camera2D:
	return p_vp.get_camera_2d() if p_vp != null else null

## True when the positioner is blocked from input in OFF mode.
func _is_disabled_in_off_mode() -> bool:
	return _mode_state.current == PlacementEnums.Mode.OFF and not _targeting_settings.remain_active_in_off_mode


## Cursor screen position from [member cursor_source], else the viewport mouse.
func _get_cursor_screen_position(p_viewport: Viewport) -> Vector2:
	return _cursor_screen_resolver.get_screen_position(p_viewport, cursor_source)


## The screen point this positioner aims from, for anything that has to draw
## at the same cursor: the demolish marquee anchors and grows here, so a
## project with an injected [member cursor_source] gets one box, not a box
## anchored on a stale OS pointer.
func get_cursor_screen_position() -> Vector2:
	return _get_cursor_screen_position(get_viewport())


## True when mouse input is allowed in the current mode and settings.
func _mouse_input_gate() -> bool:
	if not is_input_ready():
		return false

	var mouse_allowed : bool = _targeting_settings.enable_mouse_input if _targeting_settings != null else false

	if not mouse_allowed:
		return false

	# Use DRY helper for active when off check
	if _is_disabled_in_off_mode():
		return false

	return true

## Caches the position, logs diagnostics, and applies movement.
func _apply_mouse_world(world: Vector2, method: int, screen: Vector2) -> void:

	_last_mouse_world = world
	_has_mouse_world = true

	_log_mouse_motion(method, screen, world)

	_log_mouse("_apply_mouse_world vis=%s has_mouse=%s last_mouse_allowed=%s world=%s" % [str(visible), str(_has_mouse_world), str(_last_mouse_input_status != null and _last_mouse_input_status.allowed), str(world)])

	_handle_mouse_movement(world)

## Structured mouse motion log.
func _log_mouse_motion(p_method: int, p_screen: Vector2, p_world: Vector2) -> void:
	_log_mouse("mouse_motion proj=%s screen=%s -> world=%s" % [PlacementEnums.projection_method_to_string(p_method as PlacementEnums.ProjectionMethod), str(p_screen), str(p_world)])


## Recenters when input becomes enabled: cursor or viewport center per policy.
## Makes no changes while disabled in OFF mode.
func _apply_recenter_on_enable() -> void:
	if not is_input_ready():
		return
	if _targeting_settings == null:
		return

	# Skip recenter while disabled in OFF mode.
	var disabled_in_off_mode := _is_disabled_in_off_mode()

	if disabled_in_off_mode:
		_log_positioning("recenter_on_enable -> skipped (disabled_in_off_mode=true)")
		return

	var viewport_available := _get_active_viewport() != null
	var decision := _positioner_policy.recenter_on_enable_decision(
		_has_mouse_world,
		_targeting_settings.enable_mouse_input,
		viewport_available
	)
	_log_positioning("recenter_on_enable -> decision=%s policy=%d cached=%s mouse_enabled=%s viewport=%s" % [
		_recenter_decision_to_string(decision),
		_targeting_settings.position_on_enable_policy,
		str(_has_mouse_world),
		str(_targeting_settings.enable_mouse_input),
		str(viewport_available)
	])

	match decision:
		PositionerPolicy.RecenterDecision.NONE:
			return
		PositionerPolicy.RecenterDecision.LAST_SHOWN:
			_move_to_cached_mouse_world()
		PositionerPolicy.RecenterDecision.MOUSE_CURSOR:
			move_to_cursor_center_tile()
		PositionerPolicy.RecenterDecision.VIEW_CENTER:
			move_to_viewport_center_tile()
		_:
			move_to_viewport_center_tile()

	_cache_current_world_position()

## Applies positioning then visibility after injection, when Camera2D is ready.
func _apply_positioning_and_visibility_sequence() -> void:

	_apply_recenter_on_enable()
	# Visibility follows the final position and respects hide_on_handled.
	update_visibility()

func _recenter_decision_to_string(p_decision: int) -> String:
	match p_decision:
		PositionerPolicy.RecenterDecision.NONE:
			return "NONE"
		PositionerPolicy.RecenterDecision.LAST_SHOWN:
			return "LAST_SHOWN"
		PositionerPolicy.RecenterDecision.MOUSE_CURSOR:
			return "MOUSE_CURSOR"
		PositionerPolicy.RecenterDecision.VIEW_CENTER:
			return "VIEW_CENTER"
		_:
			return "UNKNOWN"

## Updates the positioner from an optional [param mouse_global_override] (used
## by tests and hidden-cursor scenarios), else the viewport cursor.
func _handle_mouse_movement(mouse_global_override: Variant = null) -> void:
	var input_ready := is_input_ready()

	# Log guard state.
	_log_mouse("handle_mouse_movement guard: input_ready=%s, override_provided=%s" % [str(input_ready), str(mouse_global_override != null)])

	if not input_ready:
		return

	_log_mouse("_handle_mouse_movement start vis=%s has_mouse=%s last_mouse_allowed=%s override=%s" % [str(visible), str(_has_mouse_world), str(_last_mouse_input_status != null and _last_mouse_input_status.allowed), str(mouse_global_override != null)])

	var mouse_global: Vector2
	if mouse_global_override != null:
		mouse_global = mouse_global_override
	else:

		var vp := _get_active_viewport()
		if vp != null:
			var screen_pos := _get_cursor_screen_position(vp)
			mouse_global = _convert_screen_to_world(screen_pos)
		else:
			# Headless fallback: keep the current position.
			mouse_global = self.global_position
			return  # Don't update position in test environments

	# Track the live world position for smooth placement.
	_targeting_state.smooth_world_position = mouse_global
	_targeting_state.has_live_smooth_position = true

	var target_tile: Vector2i = PlacementPositioning2DUtils.get_tile_from_global_position(mouse_global, _targeting_state.target_map)

	_log_positioning("handle_mouse tile=%s restrict_to_map=%s limit_adjacent=%s" % [str(target_tile), str(_targeting_settings.restrict_to_map_area), str(_targeting_settings.limit_to_adjacent)])

	if _targeting_settings.restrict_to_map_area:
		PlacementPositioning2DUtils.move_to_closest_valid_tile_center(self, target_tile, _targeting_state.get_owner_root(), _targeting_state.target_map, _targeting_settings)
	else:
		PlacementPositioning2DUtils.move_to_tile_center(self, target_tile, _targeting_state.target_map)

	# Cache for manual recenter and visibility retention.
	_last_mouse_world = mouse_global
	_has_mouse_world = true

	_log_mouse("_handle_mouse_movement end pos=%s tile=%s vis=%s" % [str(self.global_position), str(target_tile), str(visible)])

## Moves the positioner by [param p_tile_delta] tiles.
func _move_positioner_by_tile(p_tile_delta: Vector2i) -> void:
	if not is_input_ready():
		return

	var map := _targeting_state.target_map
	var current_tile: Vector2i = PlacementPositioning2DUtils.get_tile_from_global_position(global_position, map)
	var target_tile: Vector2i = current_tile + p_tile_delta
	PlacementPositioning2DUtils.move_to_tile_center(self, target_tile, map)

	# Keyboard movement makes the positioner visible.
	_set_visibility_reason("keyboard_movement")
	_set_visible_state(true)

	_last_mouse_world = global_position
	_has_mouse_world = true

# Rotation lives in ManipulationParent; this node only targets tile centers.

## Moves to the viewport center tile; returns the tile or Vector2i.ZERO.
func move_to_viewport_center_tile() -> Vector2i:
	if not is_input_ready():
		return Vector2i.ZERO

	var vp := _get_active_viewport()
	if vp != null:
		var result_tile: Vector2i = PlacementPositioning2DUtils.move_node_to_tile_at_viewport_center(self, _targeting_state.target_map, vp)
		_log_positioning("moved to viewport center -> tile %s pos %s" % [str(result_tile), str(self.global_position)])
		return result_tile
	else:
		# Headless fallback: tile (0,0), so recenter stays deterministic.

		var fallback_tile := Vector2i.ZERO
		var result_tile: Vector2i = PlacementPositioning2DUtils.move_to_tile_center(self, fallback_tile, _targeting_state.target_map)
		_log_positioning("no viewport available -> fallback to tile %s pos %s" % [str(result_tile), str(self.global_position)], false)
		return result_tile

## Moves to the cursor tile, falling back to viewport mouse then view center.
func move_to_cursor_center_tile() -> Vector2i:
	if not is_input_ready():
		return Vector2i.ZERO

	var world_position: Vector2

	if _has_mouse_world:
		world_position = _last_mouse_world
	else:

		var vp := _get_active_viewport()
		if vp != null:

			var screen_pos := _get_cursor_screen_position(vp)
			world_position = _convert_screen_to_world(screen_pos)
		else:
			# Final fallback to view center
			return move_to_viewport_center_tile()

	var target_tile: Vector2i = PlacementPositioning2DUtils.get_tile_from_global_position(world_position, _targeting_state.target_map)
	var result_tile: Vector2i = PlacementPositioning2DUtils.move_to_tile_center(self, target_tile, _targeting_state.target_map)
	assert(target_tile == result_tile, "The target tile should always match the result tile after moving.")
	_log_positioning("moved to cursor tile -> tile %s pos %s" % [str(result_tile), str(self.global_position)])
	return result_tile

## Applies the configured manual recenter mode.
func _apply_recenter() -> void:
	var mode := _targeting_settings.manual_recenter_mode if _targeting_settings != null else PlacementEnums.CenteringMode.CENTER_ON_SCREEN
	_last_manual_recenter_mode = mode
	_log_positioning("_apply_recenter() called with mode: %d" % mode)
	match mode:
		PlacementEnums.CenteringMode.CENTER_ON_MOUSE:
			_log_positioning("Executing CENTER_ON_MOUSE recenter")
			move_to_cursor_center_tile()
			return
		_:
			_log_positioning("Executing viewport center recenter")
			move_to_viewport_center_tile()

func _exit_tree() -> void:
	# Unregister from host session registry to prevent stale weak refs.
	var host := GridPlacementHost.find_host_from(self)
	if host != null:
		host.unregister_session(self)
	remove_self_as_positioner()

## Clears this node from the targeting state's positioner slot.
func remove_self_as_positioner() -> void:
	if is_instance_valid(_targeting_state):

		if(_targeting_state.positioner == self):
			_targeting_state.positioner = null

## Sets visibility from the current mode and settings (hide_on_handled path).
func update_visibility() -> void:

	_set_visibility_reason("update_visibility")
	_set_visible_state(should_be_visible())

## Visibility for the current mode and settings; mouse gating is event-driven.
func should_be_visible() -> bool:
	# Keep current visibility until mode/state is ready, to avoid flicker.
	if _mode_state == null:
		return visible

	return _positioner_policy.should_be_visible(_mode_state.current, _last_mouse_input_status, _has_mouse_world)

## Explicit dependency injection for tests and advanced callers.
##
## [param p_states] Provides .targeting and .mode.
## [param p_config] Bundle settings (expects settings.targeting).
## [param p_actions] Optional keyboard bindings.
## [param enable_input] Enable input processing immediately (default true).
func set_dependencies(p_states : PlacementStates, p_config : GridPlacementBundle, p_actions: PlacementActions = null, enable_input: bool = true) -> void:
	_targeting_state = p_states.targeting
	_mode_state = p_states.mode

	_targeting_settings = p_config.settings.targeting if p_config != null and p_config.settings != null else null
	_positioner_policy.configure(_targeting_settings)
	_debug_settings = p_config.settings.debug if p_config != null and p_config.settings != null else null
	if _debug_settings == null:
		_debug_settings = PlacementDebugSettings.new()
	# Explicit actions win; fall back to config.actions.
	_actions = p_actions if p_actions != null else (p_config.actions if p_config != null else null)
	_last_manual_recenter_mode = _targeting_settings.manual_recenter_mode if _targeting_settings != null else PlacementEnums.CenteringMode.CENTER_ON_SCREEN
	if is_instance_valid(_targeting_state):
		_targeting_state.positioner = self

	update_visibility()

	var was_input_enabled := input_processing_enabled
	if enable_input:
		input_processing_enabled = true
		set_process_input(true)
		# _apply_recenter_on_enable() runs after setup, once the viewport is ready.

	validate_dependencies()

## Returns runtime validation issues; empty when dependencies are set.
func get_runtime_issues() -> Array[String]:
	var issues : Array[String] = []

	issues.append_array(PlacementValidation.check_not_null(self, ["_targeting_state", "_targeting_settings", "_mode_state"]))
	return issues

## Logs runtime issues; call once dependencies are expected to be resolved.
func validate_dependencies() -> bool:
	var issues := get_runtime_issues()

	if not issues.is_empty():
		issues.append("GridPositioner2D at %s has runtime issues and will not run correctly." % self.get_path())
		for issue in issues:
			PlacementLogger.warn(issue)

	return issues.is_empty()

func _on_mode_changed(p_mode : PlacementEnums.Mode) -> void:
	# Entering a placement mode recenters so the positioner is on screen.
	if PlacementEnums.is_placement_mode(p_mode):
		_apply_recenter_on_enable()

	_set_visibility_reason("mode_changed:" + str(p_mode))
	_set_visible_state(_positioner_policy.should_be_visible_for_mode(p_mode))

	_log_state_flow("mode_changed -> %s, visible=%s, remain_active_in_off_mode=%s" % [str(p_mode), str(visible), str(_targeting_settings.remain_active_in_off_mode if _targeting_settings else "<n/a>")])

#region Movement Utility Methods
#endregion

## Visual helpers delegate to PlacementSearchUtils.
func get_visual_node() -> Node:
	return PlacementSearchUtils.find_visual_node_direct(self)

func is_visual_visible() -> bool:
	return PlacementSearchUtils.is_visual_visible(self)

## Keeps this node and its visual in sync for visibility.
func _set_visible_state(p_visible: bool) -> void:
	var old_self: bool = visible
	var visual := get_visual_node()
	var had_visual: bool = visual != null and visual is CanvasItem
	visible = p_visible
	if had_visual:
		(visual as CanvasItem).visible = p_visible
	_log_visibility_change(p_visible, old_self, visual if had_visual else null)

## Schedules end-of-frame state logging to catch the final state.
func _schedule_end_of_frame_state_log() -> void:
	if not is_inside_tree():
		return

	call_deferred("_log_end_of_frame_state_async")

## Deferred end-of-frame state log.
func _log_end_of_frame_state_async() -> void:
	if not _is_visibility_logging_enabled():
		return
	var visual := get_visual_node()
	var ctx := _visibility_context(visual if visual and visual is CanvasItem else null)
	var state := "visible=%s" % str(visible)
	if visual and visual is CanvasItem:
		state += " visual_visible=%s" % str((visual as CanvasItem).visible)
	state += " %s" % ctx
	# Never throttle this log: the test runner's loop detector aborts suites when
	# it fires per-frame, and every suite instantiates a positioner.

	_log_visibility("end_of_frame_state %s" % state, true)

## Logs screen/camera bounds, positioner relation, mouse world, and tile info.
func _log_screen_and_mouse_state() -> void:
	if not _is_mouse_input_logging_enabled():
		return
	var vp := _get_active_viewport()
	var cam := _get_active_camera(vp)
	var map_ref: Variant = null
	if is_input_ready():
		map_ref = _targeting_state.target_map
	var msg := PlacementDiagnostics.format_screen_state(cam, vp, global_position, _has_mouse_world, _last_mouse_world, map_ref)
	_log_mouse(msg)

## Builds a visibility context string via PlacementDiagnostics.
func _visibility_context(visual: CanvasItem) -> String:
	var vp := _get_active_viewport()
	var cam := _get_active_camera(vp)
	return PlacementDiagnostics.format_visibility_context(self, visual, vp, cam)

## Stack summary lives in PlacementDiagnostics.format_stack_summary.

## True when the positioner should update this frame.
func is_positioner_active() -> bool:
	if _mode_state == null:
		return false
	# OFF mode may still be active when settings allow it.
	return _positioner_policy.is_positioner_active(_mode_state.current)

## True when all critical dependencies are resolved.
func are_dependencies_resolved() -> bool:
	return _mode_state != null and _targeting_settings != null and _targeting_state != null

## Concise state summary for tests and logging; safe before injection.
func to_diagnostic_string() -> String:
	var vp: Viewport = _get_active_viewport()
	var cam: Camera2D = _get_active_camera(vp)
	var visual := get_visual_node()
	var ts := _targeting_settings
	return "deps=%s mode=%s vis=%s pos=%s input=%s mouse=%s kb=%s restrict=%s visual=%s cam=%s" % [
		str(are_dependencies_resolved()),
		str(_mode_state.current) if _mode_state else "<none>",
		str(visible), str(global_position), str(is_input_ready()),
		str(ts.enable_mouse_input) if ts else "?",
		str(ts.enable_keyboard_input) if ts else "?",
		str(ts.restrict_to_map_area) if ts else "?",
		"%s(vis=%s)" % [visual.name, str(visual.visible)] if visual else "<none>",
		str(cam.global_position) if cam else "<none>",
	]

func _set_visibility_reason(p_reason: String) -> void:
	_last_visibility_event_reason = p_reason

func _visibility_decision_trace() -> String:
	# Pass a Dictionary snapshot (public API) to the logic helper to satisfy its typed signature
	return _positioner_policy.visibility_decision_trace(_mode_state, _last_mouse_input_status, _has_mouse_world)
#endregion

#region Debug diagnostics (GridPlacementBundle.debug.grid_positioner_log_mode)

func _is_logging_mode(p_mode: PlacementDebugSettings.GridPositionerLogMode) -> bool:
	return _debug_settings != null and _debug_settings.is_grid_positioner_logging_enabled(p_mode)

func _is_visibility_logging_enabled() -> bool:
	return _is_logging_mode(PlacementDebugSettings.GridPositionerLogMode.VISIBILITY)

func _is_mouse_input_logging_enabled() -> bool:
	return _is_logging_mode(PlacementDebugSettings.GridPositionerLogMode.MOUSE_INPUT)


func _is_state_flow_logging_enabled() -> bool:
	return _is_logging_mode(PlacementDebugSettings.GridPositionerLogMode.STATE_FLOW)

#endregion

#region Logging helpers

func _log_debug(p_mode: PlacementDebugSettings.GridPositionerLogMode, p_message: String, p_throttled: bool = true) -> void:
	if not _is_logging_mode(p_mode):
		return
	var formatted := PlacementDiagnostics.format_debug("%s %s" % [LOG_PREFIX, p_message], "GridPositioner2D", get_script().resource_path)
	PlacementLogger.verbose(formatted)

## Visibility-change logging.
func _log_visibility_change(p_visible: bool, p_old_self: bool, p_visual: CanvasItem) -> void:
	if not _is_visibility_logging_enabled() and not _is_mouse_input_logging_enabled():
		return
	if _is_visibility_logging_enabled() and not p_visible:
		var lm := _last_mouse_input_status
		var mi := "allowed=%s method=%s pos=%s" % [str(lm.allowed), str(lm.method_name), str(lm.world)] if lm else "<n/a>"
		_log_visibility("visibility_off reason=%s trace=[%s] mouse=[%s] has_world=%s stack=%s" % [
			_last_visibility_event_reason, _visibility_decision_trace(), mi, str(_has_mouse_world),
			PlacementDiagnostics.format_stack_summary(get_stack(), 6)], false)
	if _is_visibility_logging_enabled():
		var ov := str(p_visual.visible) if p_visual else "n/a"
		_log_visibility("set_visible(%s) self:%s->%s visual:%s->%s %s" % [
			str(p_visible), str(p_old_self), str(visible), ov,
			str(p_visual.visible) if p_visual else "n/a",
			_visibility_context(p_visual)])
		if p_visual:
			_log_visibility("visual_state %s" % PlacementDiagnostics.format_canvas_item_state(p_visual))
	if _is_mouse_input_logging_enabled():
		_log_screen_and_mouse_state()
	if _is_visibility_logging_enabled():
		_schedule_end_of_frame_state_log()

func _log_visibility(p_message: String, p_throttled: bool = true) -> void:
	_log_debug(PlacementDebugSettings.GridPositionerLogMode.VISIBILITY, p_message, p_throttled)

func _log_mouse(p_message: String, p_throttled: bool = true) -> void:
	_log_debug(PlacementDebugSettings.GridPositionerLogMode.MOUSE_INPUT, p_message, p_throttled)

func _log_positioning(p_message: String, p_throttled: bool = true) -> void:
	_log_debug(PlacementDebugSettings.GridPositionerLogMode.POSITIONING, p_message, p_throttled)

func _log_state_flow(p_message: String, p_throttled: bool = true) -> void:
	_log_debug(PlacementDebugSettings.GridPositionerLogMode.STATE_FLOW, p_message, p_throttled)

#endregion


func _apply_visibility_result(p_result: MouseEventVisibilityResult) -> void:
	if p_result != null and p_result.apply:
		_set_visibility_reason(p_result.reason)
		_set_visible_state(p_result.visible)
