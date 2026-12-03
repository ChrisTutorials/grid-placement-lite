## Centralized validation system for PlacementSession configuration.
##
## Validates that all required dependencies and configurations are properly set up before systems start operating.
class_name PlacementConfigurationValidator
extends RefCounted

## Validates a [PlacementSession] configuration.
## Returns list of validation issues (empty if valid).
static func get_editor_issues(session: PlacementSession) -> Array[String]:
	if session == null:
		return ["PlacementSession is null"]

	var issues: Array[String] = []

	var contexts: PlacementContexts = session.get_contexts()

	if not contexts:
		issues.append("PlacementContexts is not initialized")
	else:
		issues.append_array(contexts.get_editor_issues())

	if not session.grid_placement_bundle:
		issues.append("GridPlacementBundle is not assigned in PlacementSession")
	else:
		issues.append_array(session.grid_placement_bundle.get_editor_issues())

	var templates: PlacementTemplates = session.get_templates()

	if not templates:
		issues.append("PlacementTemplates is not initialized")
	else:
		issues.append_array(templates.get_editor_issues())

	var actions: PlacementActions = session.get_actions()

	if not actions:
		issues.append("PlacementActions is not initialized")
	else:
		issues.append_array(actions.get_editor_issues())

	var states: PlacementStates = session.get_states()

	if not states:
		issues.append("PlacementStates is not initialized")

	return issues

## Validates runtime configuration (called after nodes are set up).
## [code]session[/code]: [i]PlacementSession[/i] - The session to validate
## [code]p_checks[/code]: [i]PlacementRuntimeChecks[/i] - The runtime checks to perform
static func get_runtime_issues(session: PlacementSession, p_checks: PlacementRuntimeChecks) -> Array[String]:
	if session == null:
		return ["PlacementSession is null"]

	var issues: Array[String] = _get_camera_2d_issues(session, p_checks)

	var contexts: PlacementContexts = session.get_contexts()

	if not contexts:
		issues.append("PlacementContexts is not initialized")
	else:
		issues.append_array(contexts.get_runtime_issues())

	if not session.grid_placement_bundle:
		issues.append("GridPlacementBundle is not assigned in PlacementSession")
	else:
		issues.append_array(session.grid_placement_bundle.get_runtime_issues())

	var templates: PlacementTemplates = session.get_templates()

	if not templates:
		issues.append("PlacementTemplates is not initialized")
	else:
		issues.append_array(templates.get_runtime_issues())

	var actions: PlacementActions = session.get_actions()

	if not actions:
		issues.append("PlacementActions is not initialized")
	else:
		issues.append_array(actions.get_runtime_issues())

	var states: PlacementStates = session.get_states()

	if not states:
		issues.append("PlacementStates is not initialized")
	else:
		issues.append_array(states.get_runtime_issues())

	return issues

## Helper function to format diagnostic sections into human-readable output
static func _format_diagnostic_sections(sections: Dictionary, title: String, p_resource: Resource, all_issues: Array) -> String:
	var lines: Array[String] = []
	lines.append("PlacementConfigurationValidator: %s" % title)
	var resource_path: String = "<unknown>"
	if p_resource.resource_path != null and p_resource.resource_path != "":
		resource_path = p_resource.resource_path
	lines.append("Resource: %s" % resource_path)
	lines.append("")

	for section_name in sections.keys():
		lines.append("--- %s ---" % section_name)
		var section_issues: Array = sections[section_name]
		if section_issues == null or section_issues.size() == 0:
			lines.append("OK")
		else:
			for it in section_issues:
				lines.append("- %s" % str(it))
		lines.append("")

	# Also include consolidated summary and total count
	lines.append("Summary: %d issue(s) found" % [all_issues.size()])
	if all_issues.size() > 0:
		lines.append("Consolidated issues:")
		for it in all_issues:
			lines.append("- %s" % str(it))

	return "\n".join(lines)

## Returns a human-readable, grouped diagnostic string for editor issues.
## This enumerates each main subresource (contexts, config, templates, actions, states)
## and prints the issues found for each one, including the resource path when available.
static func editor_diagnostic(session: PlacementSession) -> String:
	if session == null:
		return "PlacementConfigurationValidator: session is NULL"

	var sections := {}

	# PlacementContexts
	var contexts: PlacementContexts = session.contexts

	if not contexts:
		sections["PlacementContexts"] = ["PlacementContexts is not initialized"]
	else:
		sections["PlacementContexts"] = contexts.get_editor_issues()

	# GridPlacementBundle and its subresources
	if not session.grid_placement_bundle:
		sections["GridPlacementBundle"] = ["GridPlacementBundle is not assigned in PlacementSession"]
	else:
		sections["GridPlacementBundle"] = session.grid_placement_bundle.get_editor_issues()

	# PlacementTemplates
	var templates: PlacementTemplates = session.get_templates()
	if not templates:
		sections["PlacementTemplates"] = ["PlacementTemplates is not initialized"]
	else:
		sections["PlacementTemplates"] = templates.get_editor_issues()

	# PlacementActions
	var actions: PlacementActions = session.get_actions()
	if not actions:
		sections["PlacementActions"] = ["PlacementActions is not initialized"]
	else:
		sections["PlacementActions"] = actions.get_editor_issues()

	# PlacementStates
	var states: PlacementStates = session.states
	if not states:
		sections["PlacementStates"] = ["PlacementStates is not initialized"]

	# Use shared formatting function
	var all_issues: Array = get_editor_issues(session)
	return _format_diagnostic_sections(sections, "Editor Diagnostic", session, all_issues)

## Returns a human-readable, grouped diagnostic string for runtime issues.
## This enumerates each main subresource (contexts, config, templates, actions, states)
## and prints the issues found for each one, including the resource path when available.
static func runtime_diagnostic(session: PlacementSession, p_checks: PlacementRuntimeChecks = null) -> String:
	if session == null:
		return "PlacementConfigurationValidator: session is NULL"

	if p_checks == null:
		# Best-effort: try to obtain runtime checks from the session
		p_checks = session.get_runtime_checks()

	var sections := {}

	# PlacementContexts
	var contexts: PlacementContexts = session.contexts

	if not contexts:
		sections["PlacementContexts"] = ["PlacementContexts is not initialized"]
	else:
		sections["PlacementContexts"] = contexts.get_runtime_issues()

	sections["PlacementRuntimeChecks"] = _get_camera_2d_issues(session, p_checks)

	# GridPlacementBundle and its subresources
	if not session.grid_placement_bundle:
		sections["GridPlacementBundle"] = ["GridPlacementBundle is not assigned in PlacementSession"]
	else:
		sections["GridPlacementBundle"] = session.grid_placement_bundle.get_runtime_issues()

	# PlacementTemplates
	var templates: PlacementTemplates = session.get_templates()
	if not templates:
		sections["PlacementTemplates"] = ["PlacementTemplates is not initialized"]
	else:
		sections["PlacementTemplates"] = templates.get_runtime_issues()

	# PlacementActions
	var actions: PlacementActions = session.get_actions()
	if not actions:
		sections["PlacementActions"] = ["PlacementActions is not initialized"]
	else:
		sections["PlacementActions"] = actions.get_runtime_issues()

	# PlacementStates
	var states: PlacementStates = session.states
	if not states:
		sections["PlacementStates"] = ["PlacementStates is not initialized"]
	else:
		sections["PlacementStates"] = states.get_runtime_issues()

	# Use shared formatting function
	var all_issues: Array = get_runtime_issues(session, p_checks)
	return _format_diagnostic_sections(sections, "Runtime Diagnostic", session, all_issues)



## Logs issues and returns whether no issues were found.
## Pass [code]emit_logs=false[/code] when a caller wants to collect the verdict
## without sending human-readable diagnostics to [PlacementLogger].
static func validate_editor(session: PlacementSession, emit_logs: bool = true) -> bool:
	var issues := get_editor_issues(session)

	if emit_logs:
		for issue in issues:
			PlacementLogger.warn(issue)

	return issues.is_empty()

## Highly recommended to call this deferred on ready for your main gameplay scene
## so the host has bound its scene consumers before validation
static func validate_runtime(session: PlacementSession, emit_logs: bool = true) -> bool:
	var runtime_checks: PlacementRuntimeChecks = session.get_runtime_checks() if session != null else null
	var issues := get_runtime_issues(session, runtime_checks)

	if emit_logs:
		for issue in issues:
			PlacementLogger.warn(issue)

	return issues.is_empty()

## Reads the session's actual projection dependency; no cached registry state.
static func _get_camera_2d_issues(session: PlacementSession, p_checks: PlacementRuntimeChecks) -> Array[String]:
	if p_checks == null or not p_checks.camera_2d:
		return []
	var settings: GridPlacementSettings = session.get_settings()
	if settings != null and settings.dimensions == Dimensions.DIMENSIONS_3D:
		return [] # A 3D project has no Camera2D; the check is for 2D viewports only.
	var targeting: GridTargetingState = session.get_states().targeting
	if targeting == null:
		return [] # PlacementStates reports the missing targeting dependency.
	var positioner: Node2D = targeting.positioner
	if not is_instance_valid(positioner) or not positioner.is_inside_tree():
		return ["Camera2D check requires a positioner inside the scene tree."]
	if positioner.get_viewport().get_camera_2d() == null:
		return ["Camera2D not found in the positioner's viewport."]
	return []
