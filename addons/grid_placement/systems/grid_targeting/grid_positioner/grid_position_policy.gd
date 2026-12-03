## Injectable positioning policy for GridPositioner2D.
##
## Encapsulates all positioning *decisions* (visibility, recenter, mouse follow,
## clamping) as instance methods with injected [member _settings]. Previously
## these were static methods on [code]GridPositionerLogic[/code]; the class is now
## [code]PositionerPolicy[/code] (Strategy pattern: different games can inject
## different policies).
##
## Usage:
##   var policy := PositionerPolicy.new()
##   policy.configure(targeting_settings)
##   var decision := policy.recenter_on_enable_decision(has_cache, mouse_ok, vp_ok)
class_name PositionerPolicy
extends RefCounted

const ProjectionMethod = PlacementEnums.ProjectionMethod

## Recenter-on-enable decision outcomes.
const RecenterDecision = {
	NONE = 0,
	LAST_SHOWN = 1,
	MOUSE_CURSOR = 2,
	VIEW_CENTER = 3,
}

var _settings: GridTargetingSettings


## Injects targeting settings. Call once before use.
func configure(p_settings: GridTargetingSettings) -> void:
	_settings = p_settings


## Computes whether the positioner should be visible based on mode and settings.
##
## Visibility is determined by the following priority order:
## 1. [b]Mode-based visibility:[/b] OFF mode respects [code]remain_active_in_off_mode[/code], INFO mode is always hidden
## 2. [b]Recent allowed input:[/b] If mouse input was recently allowed, show positioner
## 3. [b]Cached mouse world override:[/b] If mouse world position exists and mouse input enabled, show positioner (overrides hide_on_handled)
## 4. [b]Hide on handled:[/b] If mouse input enabled + hide_on_handled=true + input blocked, hide positioner
## 5. [b]Default:[/b] Show positioner for active modes (PLACE, MOVE, etc.)
func should_be_visible(mode: PlacementEnums.Mode, last_mouse_input_status: PlacementMouseInputStatus, has_mouse_world: bool) -> bool:
	match mode:
		PlacementEnums.Mode.OFF:
			return _settings != null and _settings.remain_active_in_off_mode
		PlacementEnums.Mode.INFO:
			return false
		_:
			if last_mouse_input_status != null and last_mouse_input_status.allowed:
				return true

			if has_mouse_world and _settings and _settings.enable_mouse_input:
				return true

			if _settings != null and _settings.hide_on_handled and _settings.enable_mouse_input:
				if last_mouse_input_status != null and not last_mouse_input_status.allowed:
					return false

			return true


## Computes visibility for a specific mode value.
func should_be_visible_for_mode(mode: PlacementEnums.Mode) -> bool:
	match mode:
		PlacementEnums.Mode.OFF:
			return _settings != null and _settings.remain_active_in_off_mode
		PlacementEnums.Mode.INFO:
			return false
		_:
			return true


## Returns whether the positioner is considered active for the given mode.
func is_positioner_active(mode: PlacementEnums.Mode) -> bool:
	if mode == PlacementEnums.Mode.OFF:
		return _settings != null and _settings.remain_active_in_off_mode
	return true


## Mouse follow allowed gate.
func is_mouse_follow_allowed(mode: PlacementEnums.Mode, input_ready: bool) -> bool:
	if not input_ready:
		return false
	if _settings == null:
		return false
	if not _settings.enable_mouse_input:
		return false
	if mode == PlacementEnums.Mode.OFF and not _settings.remain_active_in_off_mode:
		return false
	return true


## Builds a diagnostic trace string for visibility decisions.
func visibility_decision_trace(mode_state: ModeState, last_mouse_input_status: PlacementMouseInputStatus, has_mouse_world: bool) -> String:
	var mode_val: String = PlacementEnums.mode_to_string(mode_state.current) if mode_state != null else "<none>"
	var last_allowed: String = str(last_mouse_input_status != null and last_mouse_input_status.allowed)
	var mouse_enabled: String = str(_settings.enable_mouse_input) if _settings != null else "<n/a>"
	var computed_should: String = str(should_be_visible(mode_state.current if mode_state else PlacementEnums.Mode.OFF, last_mouse_input_status, has_mouse_world))
	return "mode=%s, last_mouse_allowed=%s, has_mouse_world=%s, mouse_enabled=%s, computed_should=%s" \
		% [mode_val, last_allowed, str(has_mouse_world), mouse_enabled, computed_should]


## Event-driven visibility decision helper.
## Returns a MouseEventVisibilityResult with `apply=true` when the positioner
## visibility should be changed because of an InputEvent (mouse motion) and
## `visible` indicating the target visibility.
func visibility_on_mouse_event(mode: PlacementEnums.Mode, input_allowed: bool) -> MouseEventVisibilityResult:
	var res := MouseEventVisibilityResult.new()
	if _settings == null:
		return res
	if not _settings.enable_mouse_input:
		return res
	if not _settings.hide_on_handled:
		return res

	if not input_allowed:
		res.apply = true
		res.visible = false
		res.reason = "mouse_gate:blocked"
		return res

	if input_allowed:
		res.apply = true
		res.visible = true
		res.reason = "mouse_event:allowed"
		return res

	return res


## Per-tick visibility decision helper used by GridPositioner2D._process.
## It centralizes the behavior where, even when continuous follow without events
## is disabled, we keep the positioner visible if recent mouse input was allowed
## or a cached mouse world exists. Only applies when hide_on_handled is true.
func visibility_on_process_tick(mode: PlacementEnums.Mode, input_ready: bool, last_mouse_input_status: PlacementMouseInputStatus, has_mouse_world: bool) -> MouseEventVisibilityResult:
	var res := MouseEventVisibilityResult.new()
	if _settings == null:
		return res
	if not _settings.hide_on_handled:
		return res

	if not is_mouse_follow_allowed(mode, input_ready):
		return res

	if last_mouse_input_status != null and last_mouse_input_status.allowed:
		res.apply = true
		res.visible = true
		res.reason = "retain_from_last_mouse_allowed"
		return res

	if has_mouse_world and _settings.enable_mouse_input:
		res.apply = true
		res.visible = true
		res.reason = "retain_from_cached_mouse_world"
		return res

	return res


## Per-tick reconciliation: if computed visibility differs from current, request an update.
## This ensures that when no event has fired yet (e.g., on scene load), the positioner is
## set to the expected visibility derived from mode/settings.
func visibility_reconcile(mode: PlacementEnums.Mode, current_visible: bool, last_mouse_input_status: PlacementMouseInputStatus, has_mouse_world: bool) -> MouseEventVisibilityResult:
	var res := MouseEventVisibilityResult.new()

	var is_hide_on_handled_active := _settings != null and _settings.hide_on_handled and _settings.enable_mouse_input
	var last_mouse_blocked := last_mouse_input_status != null and not last_mouse_input_status.allowed
	var might_be_hidden_by_handled := is_hide_on_handled_active and last_mouse_blocked and not current_visible

	if might_be_hidden_by_handled:
		return res

	if is_hide_on_handled_active and last_mouse_blocked and not has_mouse_world:
		if current_visible:
			res.apply = true
			res.visible = false
			res.reason = "reconcile_hide_on_handled"
		return res

	var target_should := should_be_visible(mode, last_mouse_input_status, has_mouse_world)
	if target_should != current_visible:
		res.apply = true
		res.visible = target_should
		res.reason = "reconcile_should_be_visible"
	return res


## Decide how to recenter on enable based on policy and available context.
func recenter_on_enable_decision(has_cached_mouse_world: bool, mouse_input_enabled: bool, viewport_available: bool) -> int:
	var policy: int = _settings.position_on_enable_policy if _settings else GridTargetingSettings.RecenterOnEnablePolicy.NONE
	match policy:
		GridTargetingSettings.RecenterOnEnablePolicy.NONE:
			return RecenterDecision.NONE
		GridTargetingSettings.RecenterOnEnablePolicy.LAST_SHOWN:
			if has_cached_mouse_world:
				return RecenterDecision.LAST_SHOWN
			if mouse_input_enabled:
				return RecenterDecision.MOUSE_CURSOR
			return RecenterDecision.VIEW_CENTER
		GridTargetingSettings.RecenterOnEnablePolicy.VIEW_CENTER:
			return RecenterDecision.VIEW_CENTER
		GridTargetingSettings.RecenterOnEnablePolicy.MOUSE_CURSOR:
			if has_cached_mouse_world:
				return RecenterDecision.MOUSE_CURSOR
			if mouse_input_enabled and viewport_available:
				return RecenterDecision.MOUSE_CURSOR
			return RecenterDecision.VIEW_CENTER
		_:
			return RecenterDecision.NONE


## Keyboard helper: compute tile delta from a key event and actions.
static func get_tile_delta_from_key_event(event: InputEventKey, actions: PlacementActions) -> Vector2i:
	var move := Vector2.ZERO
	if event.is_action_pressed(actions.positioner_up):
		move += Vector2(0, -1)
	if event.is_action_pressed(actions.positioner_down):
		move += Vector2(0, 1)
	if event.is_action_pressed(actions.positioner_left):
		move += Vector2(-1, 0)
	if event.is_action_pressed(actions.positioner_right):
		move += Vector2(1, 0)
	return Vector2i(move)
