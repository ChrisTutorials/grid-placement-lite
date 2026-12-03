## Explains one placement outcome in one place.
##
## Every surface that answers "why did this fail" renders from this function:
## the player action log, the console trace, and the headless trace CLI. One
## function means those surfaces cannot drift apart.
##
## The explanation is derived from the canonical [PlacementLifecycleResult] and
## the [PlacementReport] that carries it. It never changes placement state.
##
## Usage:
## [codeblock]
## var why := PlacementExplain.explain(host.get_last_dispatch_result())
## print(why["human"])       # "Rejected: rule_validation (2 issues)"
## print(why["failed_rules"]) # [{rule_id = "collisions_check", issues = [...]}]
## [/codeblock]
class_name PlacementExplain
extends RefCounted

## Per-reason guidance. `next_step` says what to do, `where_to_look` names the
## files that own the behaviour, so an agent can act on the answer without
## grepping the tree.
const REASON_GUIDE: Dictionary = {
	PlacementLifecycleResult.REASON_NONE: {
		"next_step": "No reason was recorded, so nothing was refused: the attempt either never reached a terminal outcome or finished without failing. Read the outcome and attempt_id before assuming a refusal.",
		"where_to_look": ["godot/addons/grid_placement/placement/placement_lifecycle_result.gd"],
	},
	PlacementLifecycleResult.REASON_RULE_VALIDATION: {
		"next_step": "A placement rule refused the attempt. Read failed_rules for the rule that refused it.",
		"where_to_look": ["godot/addons/grid_placement/placement/placement_rules/"],
	},
	PlacementLifecycleResult.REASON_OCCUPANCY_CONFLICT: {
		"next_step": "The target cell or space is already occupied — normally another player committed there first. Read conflict.instance_id for the piece that holds it and conflict.root_path for where it lives; the occupancy registry holds the record.",
		"where_to_look": [
			"godot/addons/grid_placement/services/smooth_occupancy_registry.gd",
			"godot/addons/grid_placement/services/placement_world_registry.gd",
		],
	},
	PlacementLifecycleResult.REASON_MISSING_DEPENDENCY: {
		"next_step": "A required node or service is not wired. Read errors[] and startup_diagnostics for the missing dependency.",
		"where_to_look": ["godot/addons/grid_placement/systems/host/host_missing_dependency_health.gd"],
	},
	PlacementLifecycleResult.REASON_INVALID_DEFINITION: {
		"next_step": "The entry or target was not usable. Check the entry's profile, footprint and the target type for the session's coordinate mode.",
		"where_to_look": ["godot/addons/grid_placement/placement/scene_entry/scene_placement_entry.gd"],
	},
	PlacementLifecycleResult.REASON_BOUNDS: {
		"next_step": "The target was outside the map bounds.",
		"where_to_look": ["godot/addons/grid_placement/placement/placement_rules/template_rules/within_tilemap_bounds_rule.gd"],
	},
	PlacementLifecycleResult.REASON_SURFACE: {
		"next_step": "No supporting surface was found under the target. Check the surface scan range and support policy.",
		"where_to_look": ["godot/addons/grid_placement/systems/building/3d/surface_support_evaluator_3d.gd"],
	},
	PlacementLifecycleResult.REASON_SLOPE: {
		"next_step": "The target surface is steeper than the allowed slope.",
		"where_to_look": ["godot/addons/grid_placement/systems/building/3d/placement_validation_3d.gd"],
	},
	PlacementLifecycleResult.REASON_GROUND: {
		"next_step": "There is no ground under the target. Check the level's GridMap covers the cell, then the ground/surface scan.",
		"where_to_look": [
			"godot/addons/grid_placement/systems/building/3d/placement_validation_3d.gd",
			"godot/addons/grid_placement/systems/building/3d/surface_support_evaluator_3d.gd",
		],
	},
	PlacementLifecycleResult.REASON_ELEVATION: {
		"next_step": "The target sits at a height the entry cannot reach: a CELL piece rests on the ground, so a row above it needs column support.",
		"where_to_look": ["godot/addons/grid_placement/systems/building/3d/placement_validation_3d.gd"],
	},
	PlacementLifecycleResult.REASON_CROSS_MODE_CONFLICT: {
		"next_step": "A GRID placement and a SMOOTH placement claim the same space. Read conflict.instance_id for the piece that holds it and conflict.root_path for where it lives; same-mode GRID contention instead reports occupancy_conflict with the same winner fields.",
		"where_to_look": [
			"godot/addons/grid_placement/systems/building/3d/placement_validation_3d.gd",
			"godot/addons/grid_placement/services/placement_world_registry.gd",
			"godot/addons/grid_placement/services/smooth_occupancy_registry.gd",
		],
	},
	PlacementLifecycleResult.REASON_TERMINAL_ATTEMPT: {
		"next_step": "This attempt already reached a terminal outcome, so it cannot be dispatched again. Start a new attempt instead of retrying the finished one.",
		"where_to_look": ["godot/addons/grid_placement/placement/placement_lifecycle_result.gd"],
	},
	PlacementLifecycleResult.REASON_UNSUPPORTED_OPERATION: {
		"next_step": "The operation is not available in this mode or dimension. Check the mode's declared actions before dispatching.",
		"where_to_look": ["godot/addons/grid_placement/placement/placement_runtime.gd"],
	},
	PlacementLifecycleResult.REASON_MISSING_INSTANCE: {
		"next_step": "The placed instance being moved, rotated or removed is no longer in the world. Reload the level or re-select the object.",
		"where_to_look": ["godot/addons/grid_placement/services/placement_world_registry.gd"],
	},
	PlacementLifecycleResult.REASON_ROLLBACK_FAILURE: {
		"next_step": "The attempt failed AND the rollback that should undo its partial work also failed. Read notes[] for what stayed behind before placing again.",
		"where_to_look": ["godot/addons/grid_placement/systems/building/placement_build_orchestrator.gd"],
	},
	PlacementLifecycleResult.REASON_INTERNAL_FAILURE: {
		"next_step": "The attempt failed inside the plugin. Read errors[] and notes[] for the internal cause.",
		"where_to_look": ["godot/addons/grid_placement/systems/building/placement_build_orchestrator.gd"],
	},
	PlacementLifecycleResult.REASON_CONSUMER_REJECTION: {
		"next_step": "The game vetoed the attempt through the consumer hook.",
		"where_to_look": ["godot/addons/grid_placement/systems/manipulation/manipulation_state.gd"],
	},
	PlacementLifecycleResult.REASON_CALLER_CANCELLED: {
		"next_step": "The operation was cancelled before it reached a service.",
		"where_to_look": ["godot/addons/grid_placement/placement/placement_runtime.gd"],
	},
}

## Guidance for host sentinels that do not represent a terminal lifecycle
## result. These reasons must never be reported as caller cancellations.
const NO_DISPATCH_GUIDE: Dictionary = {
	HostDispatchResult.NoDispatchReason.UNCLASSIFIED: {
		"next_step": "No terminal attempt is available. Read the input and targeting snapshot before assigning a cause.",
		"where_to_look": ["godot/addons/grid_placement/systems/host/grid_placement_host.gd"],
	},
	HostDispatchResult.NoDispatchReason.NO_SELECTION: {
		"next_step": "A confirm reached the plugin in a placement mode with nothing selected. Select a scene entry or a terrain in the palette before clicking.",
		"where_to_look": [
			"godot/addons/grid_placement/ui/place_router/place_router_ui.gd",
			"godot/addons/grid_placement/ui/placement_panel/placement_panel.gd",
		],
	},
	HostDispatchResult.NoDispatchReason.WRONG_MODE: {
		"next_step": "The confirm arrived while no placement, MOVE, or DEMOLISH mode was active, so the intent mapper dropped it by design. Enter a mode first.",
		"where_to_look": [
			"godot/addons/grid_placement/systems/building/placement_input_handler.gd",
			"godot/addons/grid_placement/resources/states/placement_states.gd",
		],
	},
	HostDispatchResult.NoDispatchReason.INPUT_RESOLVED_NONE: {
		"next_step": "The host received an event but resolved no dispatch intent. Check event binding, current mode and selection.",
		"where_to_look": [
			"godot/addons/grid_placement/systems/building/placement_input_handler.gd",
			"godot/addons/grid_placement/systems/host/grid_placement_host.gd",
		],
	},
	HostDispatchResult.NoDispatchReason.TARGET_MISSED_3D: {
		"next_step": "The 3D confirm ray missed and the host discarded the click instead of reusing the cached hover cell. Aim at a valid surface and retry.",
		"where_to_look": [
			"godot/addons/grid_placement/systems/grid_targeting/grid_positioner_3d.gd",
			"godot/addons/grid_placement/systems/host/grid_placement_host.gd",
		],
	},
	HostDispatchResult.NoDispatchReason.UI_CONSUMED_GESTURE: {
		"next_step": "The confirm was pressed over a GUI control, which consumed it before the host saw it. Check which control is under the pointer (Viewport.gui_get_hovered_control) and its mouse_filter; set it to IGNORE if it should not block world clicks.",
		"where_to_look": [
			"godot/addons/grid_placement/systems/grid_targeting/positioner_ui_policy.gd",
			"godot/addons/grid_placement/systems/host/grid_placement_host.gd",
		],
	},
}


## Explains a host dispatch result.
##
## Returns a JSON-safe dictionary with the typed outcome and reason, the
## player-facing issues, the developer-facing errors and notes, the failing
## rules with their stable ids, and the next step to take.
static func explain(p_result: HostDispatchResult) -> Dictionary:
	var out := _empty_explanation()
	if p_result == null:
		out["human"] = "No dispatch result was produced."
		out["next_step"] = "Call the host's dispatch path, then read host.get_last_dispatch_result()."
		return out
	if p_result.is_empty:
		var reason_name := HostDispatchResult.no_dispatch_reason_name(p_result.no_dispatch_reason)
		var guide: Dictionary = NO_DISPATCH_GUIDE.get(p_result.no_dispatch_reason, {})
		out["outcome"] = "none"
		out["reason"] = "none"
		out["action"] = ""
		out["is_empty"] = true
		out["succeeded"] = false
		out["no_dispatch_reason"] = reason_name
		out["first_failure"] = "No dispatch occurred."
		out["guidance"] = "MAPPED" if not guide.is_empty() else "UNMAPPED"
		out["next_step"] = str(guide.get("next_step",
			"No guidance is recorded for no-dispatch reason '%s'." % reason_name))
		out["where_to_look"] = guide.get("where_to_look", [])
		out["human"] = _human(out)
		return out

	out["is_empty"] = p_result.is_empty
	out["succeeded"] = p_result.is_successful
	var action_name := PlacementEnums.Action.find_key(p_result.action_type)
	out["action"] = str(action_name) if action_name != null else ""

	var lifecycle := p_result.get_lifecycle_result()
	if lifecycle != null:
		out["outcome"] = String(lifecycle.outcome)
		out["reason"] = String(lifecycle.reason)
		out["attempt_id"] = String(lifecycle.attempt_id)
		out["session_id"] = String(lifecycle.session_id)
		out["world_id"] = String(lifecycle.world_id)
		out["definition_key"] = String(lifecycle.definition_key)
		out["coordinates"] = lifecycle.coordinates
		out["operation"] = String(lifecycle.operation)
		out["dimension"] = String(lifecycle.dimension)
		out["coordinate_mode"] = String(lifecycle.coordinate_mode)
		out["mount_mode"] = String(lifecycle.mount_mode)
	out["placer"] = placer_evidence(lifecycle)
	out["conflict"] = _conflict_evidence(lifecycle)

	var issues := p_result.get_issues()
	out["issues"] = issues

	var report: PlacementReport = p_result.inner_result as PlacementReport
	if report != null:
		out["errors"] = report.get_errors()
		out["notes"] = report.get_notes()
		out["failed_rules"] = _failed_rules(report.get_validation_results())
	elif p_result.inner_result is ValidationResults:
		var results := p_result.inner_result as ValidationResults
		out["errors"] = results.get_errors()
		out["failed_rules"] = _failed_rules(results)

	# The first failure is the first thing to look at: a setup error blocks
	# the check itself, a failing rule is a placement decision.
	if not out["errors"].is_empty():
		out["first_failure"] = str(out["errors"][0])
	elif not out["failed_rules"].is_empty():
		var first_rule: Dictionary = out["failed_rules"][0]
		var rule_issues: Array = first_rule.get("issues", [])
		out["first_failure"] = str(rule_issues[0]) if not rule_issues.is_empty() else str(first_rule.get("rule_id", ""))
	elif not issues.is_empty():
		out["first_failure"] = str(issues[0])
	elif p_result.is_empty:
		out["first_failure"] = "No dispatch occurred."

	_apply_guidance(out)
	out["human"] = _human(out)
	return out


## Explains a bare lifecycle result, for callers that hold no dispatch wrapper.
static func explain_lifecycle(p_lifecycle: PlacementLifecycleResult) -> Dictionary:
	if p_lifecycle == null:
		return _empty_explanation()
	var out := _empty_explanation()
	out["outcome"] = String(p_lifecycle.outcome)
	out["reason"] = String(p_lifecycle.reason)
	out["attempt_id"] = String(p_lifecycle.attempt_id)
	out["session_id"] = String(p_lifecycle.session_id)
	out["world_id"] = String(p_lifecycle.world_id)
	out["definition_key"] = String(p_lifecycle.definition_key)
	out["coordinates"] = p_lifecycle.coordinates
	out["succeeded"] = p_lifecycle.is_successful()
	out["placer"] = placer_evidence(p_lifecycle)
	out["conflict"] = _conflict_evidence(p_lifecycle)
	_apply_guidance(out)
	out["human"] = _human(out)
	return out


## What the plugin recorded about the acting placer for this attempt, or an
## empty dictionary when nothing was recorded.
##
## Three states, and all three are evidence:
## [code]bound[/code] a live placer node was attached to the session;
## [code]not_required[/code] no enabled rule needs one, so actor-free
## placement is the correct answer, not a missing dependency;
## [code]missing_required[/code] a rule demanded a placer and there was none —
## and [code]required_by[/code] names that rule, so the refusal points at the
## dependency instead of at the click.
static func placer_evidence(p_lifecycle: PlacementLifecycleResult) -> Dictionary:
	if p_lifecycle == null:
		return {}
	var state := str(p_lifecycle.diagnostics.get(&"placer_state", ""))
	if state.is_empty():
		return {}
	var out := {"state": state}
	var path := str(p_lifecycle.diagnostics.get(&"placer_path", ""))
	if not path.is_empty():
		out["path"] = path
	var required_by := str(p_lifecycle.diagnostics.get(&"placer_required_by", ""))
	if not required_by.is_empty():
		out["required_by"] = required_by
	return out


## The piece that already held a contested space, or an empty dictionary
## when this outcome was not a contention. Contention is the multiplayer
## failure mode, so the explanation names the winner instead of only the
## reason, which is what lets a losing player be told who beat them.
static func _conflict_evidence(p_lifecycle: PlacementLifecycleResult) -> Dictionary:
	if p_lifecycle == null:
		return {}
	var instance_id := str(p_lifecycle.diagnostics.get(&"conflict_instance_id", ""))
	if instance_id.is_empty():
		return {}
	var out := {"instance_id": instance_id}
	var path := str(p_lifecycle.diagnostics.get(&"conflict_root_path", ""))
	if not path.is_empty():
		out["root_path"] = path
	return out


## Stamps the instance that already holds a contested space onto
## [param p_lifecycle], so a losing player can see what blocked the commit
## instead of only that it refused. Both occupancy lanes call this, so a
## shared world reports contention one way.
static func stamp_occupancy_conflict(
	p_lifecycle: PlacementLifecycleResult,
	p_record: PlacementWorldRecord,
) -> void:
	if p_lifecycle == null or p_record == null:
		return
	var instance_id := str(p_record.placement_instance_id)
	if instance_id.is_empty():
		return
	p_lifecycle.add_diagnostic(&"conflict_instance_id", instance_id)
	var root: Variant = p_record.root_ref.get_ref() if p_record.root_ref != null else null
	if root is Node and is_instance_valid(root):
		p_lifecycle.add_diagnostic(&"conflict_root_path", str(root.get_path()))


## Fills next_step/where_to_look from [constant REASON_GUIDE]. An unmapped
## reason says so, so a new typed reason cannot ship as a blank explanation.
static func _apply_guidance(p_out: Dictionary) -> void:
	var reason := str(p_out.get("reason", PlacementLifecycleResult.REASON_NONE))
	var guide: Dictionary = REASON_GUIDE.get(reason, {})
	p_out["guidance"] = "MAPPED" if not guide.is_empty() else "UNMAPPED"
	p_out["next_step"] = str(guide.get("next_step",
		"No guidance is recorded for reason '%s'. Add it to PlacementExplain.REASON_GUIDE." % reason))
	p_out["where_to_look"] = guide.get("where_to_look",
		["godot/addons/grid_placement/utils/placement_explain.gd"])


## One sentence describing the outcome.
static func _human(p_out: Dictionary) -> String:
	var reason := str(p_out.get("reason", PlacementLifecycleResult.REASON_NONE))
	var outcome := str(p_out.get("outcome", ""))
	if bool(p_out.get("is_empty", false)):
		return "No dispatch occurred (%s)." % str(p_out.get("no_dispatch_reason", "unclassified"))
	if bool(p_out.get("succeeded", false)):
		return "Succeeded: %s." % outcome
	# rejected / cancelled / failed are different terminal outcomes and the
	# reader acts differently on each; calling all three "Rejected" hid that.
	var verb := "Rejected"
	if outcome == String(PlacementLifecycleResult.OUTCOME_CANCELLED):
		verb = "Cancelled"
	elif outcome == String(PlacementLifecycleResult.OUTCOME_FAILED):
		verb = "Failed"
	var failed_rules: Array = p_out.get("failed_rules", [])
	var detail := ""
	if not failed_rules.is_empty():
		var first: Dictionary = failed_rules[0]
		detail = " (rule %s)" % str(first.get("rule_id", "?"))
	var errors: Array = p_out.get("errors", [])
	if not errors.is_empty():
		detail = " (%s)" % str(errors[0])
	return "%s: %s%s." % [verb, reason, detail]


## The failing rules, each with its stable id and its issues.
static func _failed_rules(p_results: ValidationResults) -> Array[Dictionary]:
	var failed: Array[Dictionary] = []
	if p_results == null:
		return failed
	for rule: PlacementRule in p_results.rule_results.keys():
		var result: RuleResult = p_results.rule_results[rule]
		if result == null:
			continue
		var rule_issues := result.get_issues()
		if rule_issues.is_empty():
			continue
		failed.append({
			"rule_id": String(result.rule_id),
			"rule": rule.resource_path,
			"issues": rule_issues,
		})
	return failed


## The shape of an explanation with nothing filled in yet.
static func _empty_explanation() -> Dictionary:
	return {
		"outcome": String(PlacementLifecycleResult.OUTCOME_STARTED),
		"reason": String(PlacementLifecycleResult.REASON_NONE),
		"operation": "",
		"action": "",
		"dimension": "",
		"coordinate_mode": "",
		"mount_mode": "",
		"succeeded": false,
		"is_empty": false,
		"no_dispatch_reason": "none",
		"attempt_id": "",
		"session_id": "",
		"world_id": "",
		"definition_key": "",
		"coordinates": null,
		"human": "",
		"issues": [],
		"errors": [],
		"notes": [],
		"failed_rules": [],
		"placer": {},
		"conflict": {},
		"first_failure": "",
		"guidance": "UNMAPPED",
		"next_step": "",
		"where_to_look": [],
	}
