## Scene-free target highlighter service.
##
## Replaces the old TargetHighlighter Node class (removed in 6.0).
## Pure logic, 0 node-API calls.
## Sets CanvasItem modulate colors based on the current placement mode and
## the target's Manipulatable state.
##
## Hosted by GridPlacementHost.
class_name TargetHighlighterService
extends RefCounted

var mode_state: ModeState
var targeting_state: GridTargetingState:
	set(value):
		if is_instance_valid(targeting_state):
			targeting_state.target_changed.disconnect(_on_target_changed)

		targeting_state = value

		if is_instance_valid(targeting_state):
			targeting_state.target_changed.connect(_on_target_changed)

var manipulation_state: ManipulationState:
	set(value):
		if is_instance_valid(manipulation_state):
			manipulation_state.data_changed.disconnect(_on_data_changed)
			manipulation_state.action_performed.disconnect(_on_manipulation_action_performed)

		manipulation_state = value

		if is_instance_valid(manipulation_state):
			manipulation_state.data_changed.connect(_on_data_changed)
			manipulation_state.action_performed.connect(_on_manipulation_action_performed)

var highlight_settings: HighlightSettings
var current_target: CanvasItem:
	set(value):
		# Reset colors on old current_target whenever the current_target changes.
		# The old target may already be freed (level teardown frees tinted
		# nodes before the highlighter lets go of them).
		if is_instance_valid(current_target):
			current_target.modulate = highlight_settings.reset_color

		current_target = value

## Resolves dependencies from the composition container.
## Returns true on success; false (with issues reported) on failure.[br][br]
## A session without visual settings has no highlight colors to paint. The
## session already logs the missing settings; the highlighter stays unbound
## (no state signals connected, so no handler can reach the missing colors)
## and [method get_runtime_issues] names what is missing.[br][br]
## [code]p_container[/code]: [i]PlacementSession[/i]
func resolve_placement_dependencies(p_container: PlacementSession) -> bool:
	var visual := p_container.get_visual_settings()
	var highlight: HighlightSettings = visual.get_highlight() if visual != null else null
	if highlight == null:
		# Let go of any earlier binding first, while its colors still exist
		# to reset the tinted target with.
		current_target = null
		targeting_state = null
		manipulation_state = null
		if is_instance_valid(mode_state) and mode_state.mode_changed.is_connected(_on_mode_changed):
			mode_state.mode_changed.disconnect(_on_mode_changed)
		mode_state = null
		highlight_settings = null
		return false
	highlight_settings = highlight
	mode_state = p_container.get_states().mode
	targeting_state = p_container.get_states().targeting
	manipulation_state = p_container.get_states().manipulation

	# React to mode changes to refresh colors without requiring a target change
	if is_instance_valid(mode_state) and not mode_state.mode_changed.is_connected(_on_mode_changed):
		mode_state.mode_changed.connect(_on_mode_changed)

	return get_runtime_issues().is_empty()

## Sets a canvas item modulate to either the valid or invalid move color.
func set_movable_display(p_target: CanvasItem, p_movable: bool) -> Color:
	if p_target == null: return Color.BLACK
	if p_movable:
		p_target.modulate = highlight_settings.move_valid_color
	else:
		p_target.modulate = highlight_settings.move_invalid_color
	return p_target.modulate

## Sets a canvas item modulate to either the valid or invalid demolish color.
func set_demolish_display(p_target: CanvasItem, p_demolishable: bool) -> Color:
	if p_target == null: return Color.BLACK
	if p_demolishable:
		p_target.modulate = highlight_settings.demolish_valid_color
	else:
		p_target.modulate = highlight_settings.demolish_invalid_color
	return p_target.modulate

## Sets the color of a build preview to the preview color.
func set_build_preview_display(p_target: CanvasItem) -> void:
	p_target.modulate = highlight_settings.build_preview_color

## Sets the color of an info-hover target.
func set_info_display(p_target: CanvasItem) -> void:
	p_target.modulate = highlight_settings.info_hover_color

## Sets the target modulate to colors based on current mode actionability.
func set_actionable_colors(p_target: CanvasItem) -> Color:
	var manipulatable: Manipulatable = PlacementSearchUtils.find_first(p_target, Manipulatable)
	var settings: ManipulatableSettings
	if manipulatable != null:
		settings = manipulatable.settings
	if PlacementEnums.is_placement_mode(mode_state.current):
		var preview_object := _resolve_preview_object(p_target)
		if preview_object != null:
			set_build_preview_display(preview_object)
		else:
			p_target.modulate = highlight_settings.reset_color
		return p_target.modulate

	match(mode_state.current):
		PlacementEnums.Mode.INFO:
			set_info_display(p_target)
		PlacementEnums.Mode.MOVE:
			if manipulatable != null:
				set_movable_display(p_target, manipulatable.is_movable())
			else:
				set_movable_display(p_target, false)
		PlacementEnums.Mode.DEMOLISH:
			if manipulatable != null:
				set_demolish_display(p_target, manipulatable.is_demolishable())
			else:
				set_demolish_display(p_target, false)
	return p_target.modulate

## Checks if the highlighter should highlight the target based on manipulation data.
func should_highlight(p_data: ManipulationData, p_target: CanvasItem) -> bool:
	if p_target == null: return false
	if p_data == null: return true
	if p_data.target == null: return false
	if not is_instance_valid(p_data.target.root): return false
	return p_data.target.root == p_target

## Returns true if the highlighter is locked by active manipulation state.
func is_locked() -> bool:
	if manipulation_state == null: return false
	return manipulation_state.data != null

## Returns runtime validation issues (empty when valid).
func get_runtime_issues() -> Array[String]:
	return PlacementValidation.check_not_null(self, ["mode_state", "manipulation_state", "highlight_settings", "targeting_state"])

func _on_data_changed(p_manipulation: ManipulationData) -> void:
	if p_manipulation == null || p_manipulation.target == null || p_manipulation.target.root == null:
		current_target = null
		return
	current_target = p_manipulation.source.root
	match mode_state.current:
		PlacementEnums.Mode.DEMOLISH:
			set_demolish_display(current_target, p_manipulation.target.is_demolishable())

func _on_manipulation_action_performed(p_data: ManipulationData) -> void:
	if p_data == null:
		return
	# Transform telemetry shares this channel but owns no lifecycle: a
	# mid-carry rotate/flip must not clear the active highlight.
	if not p_data.is_lifecycle_action():
		return
	match p_data.status:
		PlacementEnums.Status.STARTED:
			_on_started(p_data)
		PlacementEnums.Status.CANCELED:
			_on_canceled(p_data)
		PlacementEnums.Status.FINISHED:
			_on_finished(p_data)

func _on_started(p_data: ManipulationData) -> void:
	if not is_instance_valid(p_data) || p_data.target == null: return
	current_target = p_data.target.root
	current_target.modulate = highlight_settings.active_manipulation_color

func _on_canceled(_p_data: ManipulationData) -> void:
	current_target = null

func _on_finished(_p_data: ManipulationData) -> void:
	current_target = null

func _on_target_changed(p_target: Node, _p_old: Node) -> void:
	if is_locked(): return
	var old := current_target
	current_target = p_target
	if not should_highlight(manipulation_state.data, p_target): return
	if is_instance_valid(current_target):
		set_actionable_colors(current_target)

func _on_mode_changed(_p_mode: PlacementEnums.Mode) -> void:
	if is_locked(): return
	if is_instance_valid(current_target):
		set_actionable_colors(current_target)

## Returns the CanvasItem that actually carries the building_node preview script.
## Callers must tint the returned node rather than the target so sibling nodes
## (rule check indicators) keep their own colors.
func _resolve_preview_object(p_target: CanvasItem) -> CanvasItem:
	if p_target == null: return null
	var building_node_script_path := "res://addons/grid_placement/components/building_node.gd"
	if p_target.get_script() != null and p_target.get_script().resource_path == building_node_script_path:
		return p_target
	for child in p_target.get_children():
		if child.get_script() != null and child.get_script().resource_path == building_node_script_path:
			if child is CanvasItem: return child
			return p_target
	return null
