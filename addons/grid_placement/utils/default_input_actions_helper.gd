## Helper class for managing default input actions for the Grid Placement plugin.
## Provides utilities for applying default input mappings, validating actions,
## and formatting action bindings for display.
class_name DefaultInputActionsHelper
extends RefCounted

## Internal report structure for apply_default_input_actions_with_report.
class ActionSetupReport extends RefCounted:
	var created_actions: Array[StringName] = []
	var existing_actions: Array[StringName] = []
	var existing_action_events: Dictionary[StringName, Array] = {}
	var all_action_names: Array[StringName] = []

	func _init(
		p_created_actions: Array[StringName],
		p_existing_actions: Array[StringName],
		p_existing_action_events: Dictionary[StringName, Array],
		p_all_action_names: Array[StringName]
	) -> void:
		created_actions = p_created_actions
		existing_actions = p_existing_actions
		existing_action_events = p_existing_action_events
		all_action_names = p_all_action_names

## Applies default input actions to the project's Input Map.
## Creates any missing default actions with their default key/mouse bindings.
## param action_names: PlacementActionNames struct containing all action names
## param save_project: If true, saves the project settings after creating actions (editor only).
## Returns an array of action names that were created.
static func apply_default_input_actions(action_names: PlacementActionNames, save_project: bool = false) -> Array[StringName]:
	var created_actions: Array[StringName] = []
	var default_action_events: Dictionary[StringName, Array] = _get_default_action_events(action_names)
	var project_settings_synced: bool = false

	for action_name: StringName in default_action_events.keys():
		if has_configured_action(action_name):
			if not InputMap.has_action(action_name):
				_restore_action_from_project_settings(action_name)
			# Even if it exists in InputMap, ensure it's persisted to project settings if save_project is true
			if save_project and not ProjectSettings.has_setting(get_project_setting_path(action_name)):
				_sync_action_to_project_settings(action_name)
				project_settings_synced = true
			continue

		InputMap.add_action(action_name)
		for event: InputEvent in default_action_events[action_name]:
			InputMap.action_add_event(action_name, event)
		if save_project:
			_sync_action_to_project_settings(action_name)
			project_settings_synced = true
		created_actions.append(action_name)

	if save_project and project_settings_synced:
		ProjectSettings.save()

	return created_actions

## Returns true when an action already exists either in the live InputMap or in project settings.
static func has_configured_action(action_name: StringName) -> bool:
	return InputMap.has_action(action_name) or ProjectSettings.has_setting(get_project_setting_path(action_name))

## Returns the configured events for an action from InputMap or persisted project settings.
static func get_configured_action_events(action_name: StringName) -> Array[InputEvent]:
	if InputMap.has_action(action_name):
		return InputMap.action_get_events(action_name)

	var action_setting: Dictionary = ProjectSettings.get_setting(get_project_setting_path(action_name), {})
	var stored_events: Array = action_setting.get("events", [])
	var events: Array[InputEvent] = []
	for stored_event in stored_events:
		if stored_event is InputEvent:
			events.append(stored_event)
	return events

## Returns information about which actions were created vs already existed.
## Returns an ActionSetupReport struct with created_actions, existing_actions, existing_action_events, and all_action_names.
## param action_names: PlacementActionNames struct containing all action names
## param save_project: If true, saves the project settings after creating actions (editor only).
static func apply_default_input_actions_with_report(action_names: PlacementActionNames, save_project: bool = false) -> DefaultInputActionsHelper.ActionSetupReport:
	var all_action_names: Array[StringName] = action_names.get_all_names()
	var created_actions: Array[StringName] = apply_default_input_actions(action_names, save_project)

	var existing_actions: Array[StringName] = []
	var existing_action_events: Dictionary[StringName, Array] = {}

	for action_name: StringName in all_action_names:
		if not created_actions.has(action_name):
			existing_actions.append(action_name)
			existing_action_events[action_name] = get_configured_action_events(action_name)

	return ActionSetupReport.new(created_actions, existing_actions, existing_action_events, all_action_names)

## Syncs an action's configuration to the project settings.
## Ensures the action is persisted to project.godot when running in the editor.
## param action_name: The name of the action to sync.
static func _sync_action_to_project_settings(action_name: StringName) -> void:
	var events: Array[InputEvent] = InputMap.action_get_events(action_name)
	var action_setting_path: String = "input/%s" % String(action_name)
	var action_setting_value: Dictionary[String, Variant] = {
		"deadzone": InputMap.action_get_deadzone(action_name),
		"events": events
	}
	ProjectSettings.set_setting(action_setting_path, action_setting_value)

## Restores an action from persisted project settings into the live InputMap.
## Returns true when a persisted action existed and was restored.
static func _restore_action_from_project_settings(action_name: StringName) -> bool:
	var action_setting_path: String = get_project_setting_path(action_name)
	if not ProjectSettings.has_setting(action_setting_path):
		return false

	var action_setting: Dictionary = ProjectSettings.get_setting(action_setting_path, {})
	var deadzone: float = float(action_setting.get("deadzone", 0.5))
	var stored_events: Array = action_setting.get("events", [])
	InputMap.add_action(action_name, deadzone)
	for stored_event in stored_events:
		if stored_event is InputEvent:
			InputMap.action_add_event(action_name, stored_event)
	return true

## Returns the default input event mappings for all plugin actions.
## Maps action names to their default keyboard or mouse button events.
## param action_names: PlacementActionNames struct containing all action names
## Returns a dictionary of action names to arrays of InputEvent objects.
static func _get_default_action_events(action_names: PlacementActionNames) -> Dictionary[StringName, Array]:
	return {
		action_names.off: [_create_key_event(KEY_ESCAPE)],
		action_names.info: [_create_key_event(KEY_1)],
		action_names.build: [_create_key_event(KEY_2)],
		action_names.move: [_create_key_event(KEY_3)],
		action_names.demolish: [_create_key_event(KEY_4)],
		action_names.confirm: [_create_mouse_button_event(MOUSE_BUTTON_LEFT)],
		action_names.pipette: [_create_key_event(KEY_E)],
		action_names.rotate_right: [_create_key_event(KEY_T)],
		action_names.rotate_left: [_create_key_event(KEY_R)],
		action_names.flip_horizontal: [_create_key_event(KEY_F)],
		action_names.flip_vertical: [_create_key_event(KEY_G)],
		action_names.up: [_create_key_event(KEY_UP)],
		action_names.down: [_create_key_event(KEY_DOWN)],
		action_names.left: [_create_key_event(KEY_LEFT)],
		action_names.right: [_create_key_event(KEY_RIGHT)],
		action_names.center: [_create_key_event(KEY_C)]
	}

## Creates a keyboard input event for the specified keycode.
## param keycode: The key code to create an event for (e.g., KEY_ESCAPE).
## Returns an InputEventKey configured with the specified keycode.
static func _create_key_event(keycode: Key) -> InputEventKey:
	var event: InputEventKey = InputEventKey.new()
	event.physical_keycode = keycode
	return event

## Creates a mouse button input event for the specified button.
## param button_index: The mouse button index (e.g., MOUSE_BUTTON_LEFT).
## Returns an InputEventMouseButton configured with the specified button.
static func _create_mouse_button_event(button_index: MouseButton) -> InputEventMouseButton:
	var event: InputEventMouseButton = InputEventMouseButton.new()
	event.button_index = button_index
	return event

## Validates that an action is defined in the project's Input Map.
## Returns an array of issue descriptions. Empty array if action is valid.
static func validate_action(p_action_name: StringName) -> Array[String]:
	var issues: Array[String] = []

	if not InputMap.has_action(p_action_name):
		issues.append("[%s] action undefined in Project -> Project Settings -> Input Map" % p_action_name)

	return issues

## Validates that all required actions are defined in the project's Input Map.
## Checks every action in the [param action_names] struct (mode, building,
## manipulation, and positioner movement actions).
## param action_names: PlacementActionNames struct containing all action names
## Returns an array of issue descriptions for any missing or invalid actions.
static func get_editor_issues(action_names: PlacementActionNames) -> Array[String]:
	var issues: Array[String] = []

	for action: StringName in action_names.get_all_names():
		issues.append_array(validate_action(action))

	return issues

## Formats a human-readable description of input event bindings.
## param events: Array of InputEvent objects to format.
## Returns a string describing the bindings (e.g., "Key: Escape, Mouse: Left Click").
static func format_binding_description(events: Array[InputEvent]) -> String:
	if events.is_empty():
		return "NO BINDINGS"

	var descriptions: Array[String] = []
	for event: InputEvent in events:
		if event is InputEventKey:
			var key_event: InputEventKey = event as InputEventKey
			var key_name: String = OS.get_keycode_string(key_event.physical_keycode)
			descriptions.append("Key: %s" % key_name)
		elif event is InputEventMouseButton:
			var mouse_event: InputEventMouseButton = event as InputEventMouseButton
			var button_name: String = get_mouse_button_name(mouse_event.button_index)
			descriptions.append("Mouse: %s" % button_name)
		else:
			descriptions.append("Unknown event type")

	return ", ".join(descriptions)

## Returns a human-readable name for a mouse button.
## param button_index: The mouse button index (e.g., MOUSE_BUTTON_LEFT).
## Returns a string describing the mouse button.
static func get_mouse_button_name(button_index: MouseButton) -> String:
	match button_index:
		MOUSE_BUTTON_LEFT: return "Left Click"
		MOUSE_BUTTON_RIGHT: return "Right Click"
		MOUSE_BUTTON_MIDDLE: return "Middle Click"
		MOUSE_BUTTON_WHEEL_UP: return "Wheel Up"
		MOUSE_BUTTON_WHEEL_DOWN: return "Wheel Down"
		_: return "Button %d" % button_index

## Gets the project setting path for an action.
## param action_name: The name of the action.
## Returns the project setting path string.
static func get_project_setting_path(action_name: StringName) -> String:
	return "input/%s" % String(action_name)

## Applies default input actions and prints a detailed report to the console.
## This is the main entry point for the "Setup Default Input Actions" menu command.
## param action_names: PlacementActionNames struct containing all action names
## param save_project: If true, saves the project settings after creating actions (editor only).
## Returns an ActionSetupReport struct with created_actions, existing_actions, existing_action_events, and all_action_names.
static func setup_and_report(action_names: PlacementActionNames, save_project: bool = false) -> DefaultInputActionsHelper.ActionSetupReport:
	var separator: String = "------------------------------------------------------------"
	print(separator)
	print("Grid Placement: Setting up default input actions...")
	print(separator)

	# Apply default input actions
	var report: DefaultInputActionsHelper.ActionSetupReport = apply_default_input_actions_with_report(action_names, save_project)

	# Print detailed results
	print("")
	print("Setup Results:")
	print("  Actions created: %d" % report.created_actions.size())
	print("  Actions already existed: %d" % report.existing_actions.size())
	print("  Total actions: %d" % report.all_action_names.size())
	print("")

	# Show which actions were created, grouped by category
	if report.created_actions.size() > 0:
		print("✓ Created Actions:")
		_print_actions_by_category(report.created_actions, action_names)
		print("")

	# Show which actions were preserved
	if report.existing_actions.size() > 0:
		print("⊘ Preserved Existing Actions:")
		_print_actions_by_category(report.existing_actions, action_names, report.existing_action_events)
		print("")

	# Show summary
	print(separator)
	if report.created_actions.size() > 0:
		print("✓ SUCCESS: Initialized %d default input actions" % report.created_actions.size())
		print("")
		print("⚠ IMPORTANT: The Input Map UI will not reflect these changes until the editor is restarted.")
		print("⚠ Please restart the editor manually to see the changes in the Input Map UI.")
	else:
		print("⊘ NO CHANGES: All input actions already configured")
	print(separator)

	return report

## Prints actions grouped by category.
## param actions: Array of action names to print
## param action_names: PlacementActionNames struct containing all action names
## param existing_action_events: Optional dictionary of existing action events (for existing actions)
static func _print_actions_by_category(actions: Array[StringName], action_names: PlacementActionNames, existing_action_events: Dictionary[StringName, Array] = {}) -> void:
	var mode_actions: Array[StringName] = []
	var placement_actions: Array[StringName] = []
	var movement_actions: Array[StringName] = []

	# Group actions by category
	for action_name: StringName in actions:
		if action_name == action_names.off or action_name == action_names.info or action_name == action_names.build or action_name == action_names.move or action_name == action_names.demolish:
			mode_actions.append(action_name)
		elif action_name == action_names.confirm or action_name == action_names.rotate_right or action_name == action_names.rotate_left or action_name == action_names.flip_horizontal or action_name == action_names.flip_vertical:
			placement_actions.append(action_name)
		elif action_name == action_names.up or action_name == action_names.down or action_name == action_names.left or action_name == action_names.right or action_name == action_names.center:
			movement_actions.append(action_name)

	# Print mode actions
	if mode_actions.size() > 0:
		print("  Mode Actions:")
		for action_name: StringName in mode_actions:
			var binding_desc: String = _get_action_binding_description(action_name, existing_action_events)
			print("    - %s: %s" % [action_name, binding_desc])

	# Print placement actions
	if placement_actions.size() > 0:
		print("  Placement Actions:")
		for action_name: StringName in placement_actions:
			var binding_desc: String = _get_action_binding_description(action_name, existing_action_events)
			print("    - %s: %s" % [action_name, binding_desc])

	# Print movement actions
	if movement_actions.size() > 0:
		print("  Movement Actions:")
		for action_name: StringName in movement_actions:
			var binding_desc: String = _get_action_binding_description(action_name, existing_action_events)
			print("    - %s: %s" % [action_name, binding_desc])

## Gets the binding description for an action.
## param action_name: The name of the action
## param existing_action_events: Optional dictionary of existing action events
## Returns a string describing the bindings
static func _get_action_binding_description(action_name: StringName, existing_action_events: Dictionary[StringName, Array] = {}) -> String:
	var events: Array[InputEvent]

	# For existing actions, use the provided events dictionary
	if existing_action_events.has(action_name):
		events = existing_action_events[action_name]
	else:
		# For newly created actions, get from InputMap
		events = InputMap.action_get_events(action_name)

	return format_binding_description(events)
