## Scene-free intent mapper: converts raw InputEvents and placement state
## into discrete [InputIntent] values. The host's _unhandled_input
## becomes a thin forwarder that matches on the returned intent.
##
## Extracted to make the input-to-intent branching directly
## unit-testable without a scene runner.
##
## Usage:
##   var handler := PlacementInputHandler.new()
##   handler.configure(actions)
##   var intent := handler.resolve(event, brush_state, has_entry, has_terrain, mode, box_enabled)
##   handler.handle_intent(intent, host, is_in_mode)
class_name PlacementInputHandler
extends RefCounted

## How far a demolish box may grow before it stops being a plain click, in
## pixels. The box gesture is a drag-select; a box this small is the click the
## press would have been, and it must do what that press would have done.
##
## Raised from 6 after the gesture was reported as "a click turns into a drag
## box too easily": at 6 px a normal click's drift crossed it, which painted a
## red marquee and then refused with "no demolishable objects in the box"
## instead of demolishing the piece under the cursor. Nothing usable is
## drag-selected inside 12 px, so the larger threshold costs no real gesture.
const DEMOLISH_BOX_CLICK_SLOP_PX := 12.0


## Discrete placement intents produced by [method resolve].
## The host maps each intent to the corresponding action method.
enum InputIntent {
	NONE,                  ## No action to take
	TOGGLE_BUILD_MODE,     ## build_mode key pressed; caller toggles mode
	ENTER_PLACE_ROUTER,    ## build_mode from NONE with nothing selected
	EXIT_TO_NONE,          ## off_mode pressed; caller exits to NONE
	COMPLETE_TERRAIN_DRAG, ## confirm_build released with terrain drag
	COMPLETE_OBJECT_LINE,  ## confirm_build released with object LINE drag
	COMPLETE_DEMOLISH_DRAG,## confirm_build released with demolish drag
	COMMIT_PENDING,        ## confirm_build while pending shape is active
	ANCHOR_FLOOD_FILL,     ## confirm_build with FLOOD_FILL shape (first click)
	START_TERRAIN_DRAG,    ## confirm_build with LINE/RECTANGLE shape (press)
	START_DEMOLISH_DRAG,   ## confirm_build in demolish mode
	PLACE_SINGLE_TERRAIN,  ## confirm_build with SINGLE shape + terrain selected
	PLACE_SINGLE_OBJECT,   ## confirm_build with SINGLE shape + scene_entry selected
	DEMOLISH_SINGLE,       ## confirm_build in demolish mode (single click)
	START_DEMOLISH_BOX,    ## confirm_build press in object demolish mode (box enabled)
	COMPLETE_DEMOLISH_BOX, ## confirm_build released with demolish box
	CANCEL_ACTIVE_DRAG,    ## off_mode pressed with a drag in progress (abort, stay in mode)
	START_OBJECT_LINE,     ## confirm_build with LINE shape + LINE-capable scene_entry
	COMPLETE_OBJECT_LINE_PRESS,  ## confirm_build press while object LINE drag active
	# -- Manipulation mode intents  --
	TOGGLE_DEMOLISH_MODE,  ## demolish_mode key pressed; caller toggles DEMOLISH/OFF
	TOGGLE_MOVE_MODE,      ## moving_mode key pressed; caller toggles MOVE/OFF
	TOGGLE_INFO_MODE,      ## info_mode key pressed; caller toggles INFO/OFF
	ROTATE_RIGHT,          ## rotate_right key pressed in MOVE mode
	ROTATE_LEFT,           ## rotate_left key pressed in MOVE mode
	FLIP_HORIZONTAL,       ## flip_horizontal key pressed in MOVE mode
	FLIP_VERTICAL,         ## flip_vertical key pressed in MOVE mode
	CONFIRM_MANIPULATION,  ## confirm_build in DEMOLISH or MOVE mode (demolish or place moved object)
	# -- Eyedropper and demolish paint -------------------------
	EYEDROPPER,            ## pipette key pressed; sample the hovered placed object
}


## Action name constants injected at configure time. Defaults match the
## canonical PlacementActions keys (BUILD_MODE, OFF_MODE, CONFIRM) so
## tests can omit configure() when they register the canonical
## project.godot action names.
var _build_mode_action: StringName = PlacementActions.BUILD_MODE
var _off_mode_action: StringName = PlacementActions.OFF_MODE
var _confirm_build_action: StringName = PlacementActions.CONFIRM
var _demolish_mode_action: StringName = PlacementActions.DEMOLISH_MODE
var _moving_mode_action: StringName = PlacementActions.MOVING_MODE
var _info_mode_action: StringName = PlacementActions.INFO_MODE
var _rotate_right_action: StringName = PlacementActions.ROTATE_RIGHT
var _rotate_left_action: StringName = PlacementActions.ROTATE_LEFT
var _flip_horizontal_action: StringName = PlacementActions.FLIP_HORIZONTAL
var _flip_vertical_action: StringName = PlacementActions.FLIP_VERTICAL
var _pipette_action: StringName = PlacementActions.PIPETTE


## Injects action names. Call once before [method resolve].
func configure(
	p_build_mode: StringName,
	p_off_mode: StringName,
	p_confirm_build: StringName,
	p_demolish_mode: StringName = PlacementActions.DEMOLISH_MODE,
	p_moving_mode: StringName = PlacementActions.MOVING_MODE,
	p_info_mode: StringName = PlacementActions.INFO_MODE,
	p_rotate_right: StringName = PlacementActions.ROTATE_RIGHT,
	p_rotate_left: StringName = PlacementActions.ROTATE_LEFT,
	p_flip_horizontal: StringName = PlacementActions.FLIP_HORIZONTAL,
	p_flip_vertical: StringName = PlacementActions.FLIP_VERTICAL,
	p_pipette: StringName = PlacementActions.PIPETTE,
) -> void:
	_build_mode_action = p_build_mode
	_off_mode_action = p_off_mode
	_confirm_build_action = p_confirm_build
	_demolish_mode_action = p_demolish_mode
	_moving_mode_action = p_moving_mode
	_info_mode_action = p_info_mode
	_rotate_right_action = p_rotate_right
	_rotate_left_action = p_rotate_left
	_flip_horizontal_action = p_flip_horizontal
	_flip_vertical_action = p_flip_vertical
	_pipette_action = p_pipette


## Resolves an [InputEvent] + placement state into an [InputIntent].
##
## [param p_event]        The raw input event from _unhandled_input.
## [param p_brush_state]  The BrushState owning all drag/pending/shape state.
## [param p_has_entry] True when a ScenePlacementEntry resource is selected.
## [param p_has_terrain]   True when a terrain name is selected.
## [param p_mode]          The current global Mode.
##
## [returns] The discrete intent. NONE means the event should be ignored.
## Convenience rebind from a [PlacementActions] resource.
##
## Unpacks the action [StringName] fields and delegates to [method configure].
## Called by [GridPlacementHost._configure_input_handler_for_session] on
## session activation / split-screen rebind so the handler reads the
## device-resolved session's action map instead of the default session's.
## [param p_actions] The session's [PlacementActions]; null is a no-op.
func _configure_from_actions(p_actions: PlacementActions) -> void:
	if p_actions == null:
		return
	configure(
		p_actions.build_mode,
		p_actions.off_mode,
		p_actions.confirm_build,
		p_actions.demolish_mode,
		p_actions.moving_mode,
		p_actions.info_mode,
		p_actions.rotate_right,
		p_actions.rotate_left,
		p_actions.flip_horizontal,
		p_actions.flip_vertical,
		p_actions.pipette,
	)


func resolve(
	p_event: InputEvent,
	p_brush_state: BrushState,
	p_has_entry: bool,
	p_has_terrain: bool,
	p_mode: int,
	p_demolish_box_enabled: bool = false,
) -> InputIntent:
	var is_in_mode := PlacementEnums.is_placement_mode(p_mode)
	var is_demolish := p_mode == PlacementEnums.Mode.DEMOLISH
	var is_move := p_mode == PlacementEnums.Mode.MOVE

	var hotkey := _resolve_mode_hotkey(p_event, p_brush_state, is_in_mode)
	if hotkey != InputIntent.NONE:
		return hotkey

	# The pipette reads the catalog rather than editing the world, so it
	# resolves in every mode including OFF. Checked before the mode gate
	# below, which would otherwise drop it as an out-of-mode event.
	if _action_pressed(p_event, _pipette_action):
		return InputIntent.EYEDROPPER

	# R/T/F/G rotate/flip the active target. In MOVE mode that's the picked-up
	# placed object; in PLACE mode with a scene_entry selected it's the
	# placement preview. The host dispatch branches by mode.
	if is_move or (is_in_mode and p_has_entry):
		var transform := _resolve_transform_hotkey(p_event)
		if transform != InputIntent.NONE:
			return transform

	# Retained catalog selections never arm placement in INFO or OFF.
	if not is_in_mode and not is_demolish and not is_move:
		return InputIntent.NONE

	# A release that completes no drag falls through; the press checks below
	# then reject it, so it still resolves to NONE.
	var release := _resolve_release(p_event, p_brush_state, is_demolish, p_has_terrain, p_has_entry)
	if release != InputIntent.NONE:
		return release
	if not _is_fresh_confirm_press(p_event):
		return InputIntent.NONE

	# -- Terrain demolish ---------------------------------------------
	# A terrain drag in flight is completed by the press that started it,
	# whatever else is enabled: the drag owns the gesture until it ends.
	if is_demolish and p_has_terrain and p_brush_state.is_terrain_dragging():
		return InputIntent.COMPLETE_DEMOLISH_DRAG

	if is_demolish and p_has_terrain:
		if p_brush_state.get_brush_shape() != PlacementEnums.ObjectTool.SINGLE:
			return InputIntent.START_DEMOLISH_DRAG
		return InputIntent.DEMOLISH_SINGLE

	# -- Manipulation confirm (object DEMOLISH or MOVE mode) ----------
	if is_demolish or is_move:
		# The demolish box defers the deletion to release so a drag can
		# sweep multiple objects (and cancel can abort the whole thing).
		# MOVE keeps immediate confirm; terrain demolish returned above.
		# start_demolish_box re-anchors through cancel_all, so a press while
		# a box is orphaned (its release never arrived) safely restarts
		# instead of stacking state.
		# The host clears has_terrain when an object is under the cursor,
		# so reaching here means the gesture is on an object -- and there
		# the box is the object gesture, while a bare-ground press was
		# already handled as the terrain erase above.
		if is_demolish and p_demolish_box_enabled:
			return InputIntent.START_DEMOLISH_BOX
		return InputIntent.CONFIRM_MANIPULATION

	# No selection → nothing to build
	if not p_has_entry and not p_has_terrain:
		return InputIntent.NONE

	# Pending shape: second confirm commits it
	if p_brush_state.is_pending():
		return InputIntent.COMMIT_PENDING
	if p_has_terrain:
		return _resolve_terrain_press(p_brush_state)
	return _resolve_object_press(p_brush_state)


## Mode hotkeys: build toggle / place router, Esc (cancel an in-progress
## drag in place, else exit), and the manipulation mode toggles. NONE when
## the event is none of them.
func _resolve_mode_hotkey(p_event: InputEvent, p_brush_state: BrushState, p_is_in_mode: bool) -> InputIntent:
	if _action_pressed(p_event, _build_mode_action):
		return InputIntent.TOGGLE_BUILD_MODE if p_is_in_mode else InputIntent.ENTER_PLACE_ROUTER
	if _action_pressed(p_event, _off_mode_action):
		return InputIntent.CANCEL_ACTIVE_DRAG if p_brush_state.is_any_drag_active() \
			else InputIntent.EXIT_TO_NONE
	if _action_pressed(p_event, _demolish_mode_action):
		return InputIntent.TOGGLE_DEMOLISH_MODE
	if _action_pressed(p_event, _moving_mode_action):
		return InputIntent.TOGGLE_MOVE_MODE
	if _action_pressed(p_event, _info_mode_action):
		return InputIntent.TOGGLE_INFO_MODE
	return InputIntent.NONE


## Rotate/flip hotkeys for the active target; NONE when the event is neither.
func _resolve_transform_hotkey(p_event: InputEvent) -> InputIntent:
	if _action_pressed(p_event, _rotate_right_action):
		return InputIntent.ROTATE_RIGHT
	if _action_pressed(p_event, _rotate_left_action):
		return InputIntent.ROTATE_LEFT
	if _action_pressed(p_event, _flip_horizontal_action):
		return InputIntent.FLIP_HORIZONTAL
	if _action_pressed(p_event, _flip_vertical_action):
		return InputIntent.FLIP_VERTICAL
	return InputIntent.NONE


## Drag completion on confirm release; NONE when the event completes none.
func _resolve_release(
	p_event: InputEvent,
	p_brush_state: BrushState,
	p_is_demolish: bool,
	p_has_terrain: bool,
	p_has_entry: bool,
) -> InputIntent:
	if not _is_confirm_released(p_event):
		return InputIntent.NONE
	if p_brush_state.is_terrain_dragging():
		if p_is_demolish:
			return InputIntent.COMPLETE_DEMOLISH_DRAG
		return InputIntent.COMPLETE_TERRAIN_DRAG if p_has_terrain else InputIntent.NONE
	if p_brush_state.is_object_line_dragging():
		return InputIntent.COMPLETE_OBJECT_LINE
	if p_brush_state.is_demolish_box_active():
		# A box that never grew is a plain click, and a click must do what
		# the press would have done: demolish the terrain under the cursor
		# when terrain is selected, else confirm the object under it. The box
		# is the drag gesture; the click is still a click.
		if _is_click_sized_box(p_brush_state.get_demolish_rect()):
			if p_has_terrain:
				return InputIntent.DEMOLISH_SINGLE
			if p_has_entry:
				return InputIntent.CONFIRM_MANIPULATION
		return InputIntent.COMPLETE_DEMOLISH_BOX
	return InputIntent.NONE


## True when a demolish box is too small to be a drag-select.
func _is_click_sized_box(p_rect: Rect2) -> bool:
	return p_rect.size.x <= DEMOLISH_BOX_CLICK_SLOP_PX \
		and p_rect.size.y <= DEMOLISH_BOX_CLICK_SLOP_PX


## True for an actual confirm press. Held-button motion events can report
## is_action_pressed == true, so motion and release events never count.
func _is_fresh_confirm_press(p_event: InputEvent) -> bool:
	if not _is_confirm_pressed(p_event):
		return false
	if p_event is InputEventMouseMotion or p_event is InputEventScreenDrag:
		return false
	if p_event is InputEventMouseButton or p_event is InputEventKey:
		return p_event.is_pressed()
	return true


func _resolve_terrain_press(p_brush_state: BrushState) -> InputIntent:
	if p_brush_state.is_terrain_dragging():
		return InputIntent.COMPLETE_TERRAIN_DRAG
	if p_brush_state.get_brush_shape() == PlacementEnums.ObjectTool.FLOOD_FILL:
		return InputIntent.ANCHOR_FLOOD_FILL
	if p_brush_state.get_brush_shape() != PlacementEnums.ObjectTool.SINGLE:
		return InputIntent.START_TERRAIN_DRAG
	return InputIntent.PLACE_SINGLE_TERRAIN


func _resolve_object_press(p_brush_state: BrushState) -> InputIntent:
	if p_brush_state.is_object_line_dragging():
		return InputIntent.COMPLETE_OBJECT_LINE_PRESS
	# Any opt-in multi-cell shape (LINE, RECTANGLE_FILL, ...) starts an
	# object drag; the shape rides the session brush state, which the host
	# syncs to the selected scene_entry's resolved tools on selection.
	if p_brush_state.get_brush_shape() != PlacementEnums.ObjectTool.SINGLE:
		return InputIntent.START_OBJECT_LINE
	return InputIntent.PLACE_SINGLE_OBJECT


func _action_pressed(p_event: InputEvent, p_action: StringName) -> bool:
	return InputMap.has_action(p_action) and p_event.is_action_pressed(p_action)


## Returns true when the event represents a confirm press according to the
## configured action mapping. Public so callers such as [GridPlacementHost]
## can apply host-level safe-recovery without reimplementing the action match.
func is_confirm_pressed(p_event: InputEvent) -> bool:
	return _is_confirm_pressed(p_event)


func _is_confirm_pressed(p_event: InputEvent) -> bool:
	return _matches_confirm_action(p_event, true)


func _is_confirm_released(p_event: InputEvent) -> bool:
	return _matches_confirm_action(p_event, false)


func _matches_confirm_action(p_event: InputEvent, p_pressed: bool) -> bool:
	if not InputMap.has_action(_confirm_build_action):
		return false
	if p_pressed and p_event.is_action_pressed(_confirm_build_action):
		return true
	if not p_pressed and p_event.is_action_released(_confirm_build_action):
		return true
	if p_event is InputEventMouseButton and p_event.pressed == p_pressed:
		for action_event: InputEvent in InputMap.action_get_events(_confirm_build_action):
			if action_event is InputEventMouseButton and action_event.button_index == p_event.button_index:
				return true
	return false
