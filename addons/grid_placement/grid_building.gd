@tool
extends EditorPlugin

const SETUP_DEFAULT_INPUT_ACTIONS_MENU_LABEL: String = "Grid Placement/Setup Default Input Actions"
const VALIDATE_CURRENT_SCENE_MENU_LABEL: String = "Grid Placement/Validate Current Scene Setup"
const OPEN_GETTING_STARTED_MENU_LABEL: String = "Grid Placement/Open Getting Started"
## Must name the DOCUMENTED SERIES, not an older one: the page is generated from
## `guides/getting-started.md` for the version in `plugin.cfg`. A stale path here
## is what sent 6.3 users to the v6-0 pages. `docs_guide_url_contract_test.gd`
## fails when this constant and `plugin.cfg` disagree.
const GETTING_STARTED_URL: String = "https://christutorials.com/docs/grid-placement/v6-3/guides/getting-started/"
const _EDITOR_SCENE_SETUP_HEALTH_PATH: String = "res://addons/grid_placement/validation/editor_scene_setup_health.gd"
## Owner-approved Lite guard (2026-11-06): the scene setup builder is cut from
## the Lite package, so these menu entries must not be registered there. Lite
## shows dead items and a failed builder load otherwise. Remove this guard when
## the builder-backed menu moves into a paid-only editor script.
const _SCENE_SETUP_BUILDER_PATH: String = "res://addons/grid_placement/tools/scene_setup_builder.gd"

const SCENE_SETUP_TYPES := ["platformer", "top_down", "isometric", "hex", "3d"]
const SCENE_SETUP_TYPE_LABELS := {
	"platformer": "Platformer 2D",
	"top_down": "Top-down 2D",
	"isometric": "Isometric 2D",
	"hex": "Hex 2D",
	"3d": "3D",
}


## True when this edition ships the scene setup builder.
func has_scene_setup_tools() -> bool:
	return ResourceLoader.exists(_SCENE_SETUP_BUILDER_PATH)


func _enter_tree() -> void:
	add_tool_menu_item(SETUP_DEFAULT_INPUT_ACTIONS_MENU_LABEL, _setup_default_input_actions)
	if has_scene_setup_tools():
		add_tool_menu_item("Grid Placement/Setup Scene", _setup_scene_prompt)
		for t in SCENE_SETUP_TYPES:
			var label: String = SCENE_SETUP_TYPE_LABELS[t]
			add_tool_menu_item("Grid Placement/Setup Hierarchy/%s" % label, Callable(self, "_setup_scene_type").bind(t))
		add_tool_menu_item("Grid Placement/Setup UI", _setup_ui)
	add_tool_menu_item(VALIDATE_CURRENT_SCENE_MENU_LABEL, _validate_current_scene_setup)
	add_tool_menu_item(OPEN_GETTING_STARTED_MENU_LABEL, _open_getting_started)


func _exit_tree() -> void:
	remove_tool_menu_item(SETUP_DEFAULT_INPUT_ACTIONS_MENU_LABEL)
	if has_scene_setup_tools():
		remove_tool_menu_item("Grid Placement/Setup Scene")
		for t in SCENE_SETUP_TYPES:
			var label: String = SCENE_SETUP_TYPE_LABELS[t]
			remove_tool_menu_item("Grid Placement/Setup Hierarchy/%s" % label)
		remove_tool_menu_item("Grid Placement/Setup UI")
	remove_tool_menu_item(VALIDATE_CURRENT_SCENE_MENU_LABEL)
	remove_tool_menu_item(OPEN_GETTING_STARTED_MENU_LABEL)


## Setup Scene: a popup lists the five types; the pick builds the rig only.
## The panel is the separate Setup UI action, so this is one of two presses.
func _setup_scene_prompt() -> void:
	if not Engine.is_editor_hint():
		PlacementLogger.error("Grid Placement: Setup command can only be run in the editor")
		return
	var menu := PopupMenu.new()
	for t in SCENE_SETUP_TYPES:
		menu.add_item(SCENE_SETUP_TYPE_LABELS[t])
	menu.id_pressed.connect(func(id: int) -> void: _setup_scene_type(SCENE_SETUP_TYPES[id]))
	menu.popup_hide.connect(menu.queue_free)
	get_editor_interface().get_base_control().add_child(menu)
	menu.popup_centered()


func _setup_scene_type(scene_type: String) -> void:
	if not Engine.is_editor_hint():
		PlacementLogger.error("Grid Placement: Setup command can only be run in the editor")
		return
	var builder: GDScript = load(_SCENE_SETUP_BUILDER_PATH) as GDScript
	if builder == null:
		PlacementLogger.error("Grid Placement: failed to load scene setup builder")
		return
	var root: Node = get_editor_interface().get_edited_scene_root()
	if root == null:
		_show_editor_dialog("Grid Placement Setup", "No edited scene is open.")
		return
	# Rig only: Setup UI is the other press. build_scene() remains the combined
	# helper for callers that explicitly want both.
	var report: Dictionary = run_setup_scene(builder, root, scene_type)
	_show_setup_report("Scene", SCENE_SETUP_TYPE_LABELS[scene_type], report)


## The body of the Setup Scene menu action. Separated from the editor guard and
## dialog so the menu-action test exercises the same call the menu makes.
static func run_setup_scene(builder: GDScript, root: Node, scene_type: String) -> Dictionary:
	return builder.build_hierarchy(root, scene_type)


## The body of the Setup UI menu action.
static func run_setup_ui(builder: GDScript, root: Node) -> Dictionary:
	return builder.build_ui(root)


## One UI setup for every workflow: the selection panel is scene-type agnostic
## and binds the session the scene's own rig already uses.
func _setup_ui() -> void:
	if not Engine.is_editor_hint():
		PlacementLogger.error("Grid Placement: Setup command can only be run in the editor")
		return
	var builder: GDScript = load(_SCENE_SETUP_BUILDER_PATH) as GDScript
	if builder == null:
		PlacementLogger.error("Grid Placement: failed to load scene setup builder")
		return
	var root: Node = get_editor_interface().get_edited_scene_root()
	if root == null:
		_show_editor_dialog("Grid Placement Setup", "No edited scene is open.")
		return
	var report: Dictionary = run_setup_ui(builder, root)
	_show_setup_report("UI", "", report)


func _show_setup_report(kind: String, label: String, report: Dictionary) -> void:
	var title := "Grid Placement %s setup" % kind
	if label != "":
		title += " (%s)" % label
	# A partial setup is named as one: "UI setup" that delivered no panel is
	# not a success the author should walk away from.
	if bool(report.get("failed", false)):
		title += ": incomplete"
	var lines: Array[String] = [title]
	lines.append("Created: " + (", ".join(report.created) if not report.created.is_empty() else "none"))
	lines.append("Preserved: " + (", ".join(report.preserved) if not report.preserved.is_empty() else "none"))
	lines.append("Needs config: " + (", ".join(report.needs_config) if not report.needs_config.is_empty() else "none"))
	var next_step := str(report.get("next_step", ""))
	if not next_step.is_empty():
		lines.append("Next step: " + next_step)
	_show_editor_dialog("Grid Placement Setup", "\n".join(lines))


func _setup_default_input_actions() -> void:
	if not Engine.is_editor_hint():
		print("ERROR: This command can only be run in the editor!")
		PlacementLogger.error("Grid Placement: Setup command can only be run in the editor")
		return

	var action_names: PlacementActionNames = PlacementActionNames.create_default()
	var report: DefaultInputActionsHelper.ActionSetupReport = DefaultInputActionsHelper.setup_and_report(action_names, true)
	var remaining_issues := DefaultInputActionsHelper.get_editor_issues(action_names)
	var message: String = "Grid Placement input actions are ready.\n\nCreated (%d): %s\nPreserved (%d): %s\nMissing after setup (%d): %s" % [
		report.created_actions.size(), _format_action_names(report.created_actions),
		report.existing_actions.size(), _format_action_names(report.existing_actions),
		remaining_issues.size(), "none" if remaining_issues.is_empty() else "; ".join(remaining_issues),
	]
	if report.created_actions.size() > 0:
		message += "\n\nEditor restart required: yes. Restart so Project Settings > Input Map reflects newly created actions."
	else:
		message += "\n\nEditor restart required: no new actions were created."
	_show_editor_dialog("Grid Placement Input Actions", message)


func _format_action_names(values: Array) -> String:
	if values.is_empty():
		return "none"
	var names: Array[String] = []
	for value in values:
		names.append(str(value))
	return ", ".join(names)


func _open_getting_started() -> void:
	OS.shell_open(GETTING_STARTED_URL)


func _validate_current_scene_setup() -> void:
	var root: Node = get_editor_interface().get_edited_scene_root()
	if root == null:
		_show_editor_dialog("Grid Placement Setup", "No edited scene is open. Open the scene you want to validate, then run this action again.")
		return

	var health_script: GDScript = load(_EDITOR_SCENE_SETUP_HEALTH_PATH) as GDScript
	if health_script == null:
		PlacementLogger.error("Grid Placement: failed to load editor scene setup health script")
		_show_editor_dialog("Grid Placement Setup", "Could not load the scene-setup health script. Reload the plugin and try again.")
		return

	var diagnostics: Array[Dictionary] = health_script.inspect(root)
	# Separate answers instead of one verdict (#1954): a wired rig with an
	# unpainted level or no catalog entry is configured, not playable.
	var summary: Dictionary = health_script.summarize(root, diagnostics)
	var lines: Array[String] = summary.get("lines", [])
	lines.append("")
	lines.append_array(health_script.render(diagnostics))
	var has_error: bool = health_script.has_required_errors(diagnostics)
	var input_issues: Array[String] = DefaultInputActionsHelper.get_editor_issues(PlacementActionNames.create_default())
	if input_issues.is_empty():
		lines.append("[OK] Default input actions installed")
	else:
		lines.append("[ERROR] Default input actions missing - Run Grid Placement/Setup Default Input Actions.")
		for issue in input_issues:
			lines.append("  - " + issue)
		has_error = true

	var title: String = "Grid Placement Setup: Action Required" if has_error \
		else ("Grid Placement Setup: Ready" if bool(summary.get("ready", false)) \
		else "Grid Placement Setup: Rig Ready - Content Needed")
	_show_editor_dialog(title, "\n".join(lines))


func _show_editor_dialog(title: String, message: String) -> void:
	# The report goes in a scrollable field: a plain dialog_text label sizes the
	# dialog to its longest line, and a line naming a node path is wider than
	# the screen. See EditorReportDialog for why the dialog stays bounded.
	var dialog: AcceptDialog = EditorReportDialog.build(title, message)
	get_editor_interface().get_base_control().add_child(dialog)
	dialog.confirmed.connect(dialog.queue_free)
	dialog.canceled.connect(dialog.queue_free)
	dialog.popup_centered()
