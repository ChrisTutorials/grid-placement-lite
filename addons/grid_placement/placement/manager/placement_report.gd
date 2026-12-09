## Full report for placement operation results and validation feedback.

## The [b]PlacementReport[/b] class serves as a detailed snapshot of any placement attempt
## within the Grid Building system. It encapsulates all relevant information about
## build, move, or placement operations, providing a complete audit trail for
## debugging, logging, and user feedback.

## [br][br][b]Core Purpose:[/b][br]
## This class aggregates data from multiple sources to provide a unified view of:[br]
## - The entity performing the placement action[br]
## - The object being placed or manipulated[br]
## - Validation results from rule checking systems[br]
## - Any issues or problems encountered during the process[br]
## - Diagnostic notes for debugging and monitoring[br][br]

## [b]Primary Use Cases:[/b][br]
## - [b]Success Validation:[/b] Determine whether the setup completed without issues — this is not a placement verdict, see [method is_successful][br]
## - [b]Error Reporting:[/b] Collect and present validation failures to users[br]
## - [b]Debugging Support:[/b] Provide detailed diagnostic information for developers[br]
## - [b]Audit Logging:[/b] Maintain records of all placement attempts and outcomes[br]
## - [b]System Integration:[/b] Pass placement results between different system components[br][br]

## [b]Architecture Integration:[/b][br]
## The report works closely with:[br]
## - [member indicators_report]: Results from RuleCheckIndicator2D validation[br]
## - [member placer]: The PlacementOwner entity initiating the placement[br]
## - [member preview_instance]: The Node2D being tested for placement validity[br][br]

## [b]Usage Example:[/b]
## [codeblock]
## # Create a placement report after attempting to build
## var report = PlacementReport.new(placer, preview, indicators_report, PlacementEnums.Action.PLACE)

## # Check if placement was successful
## if report.is_successful():
## print("Placement completed successfully!")
## # Log successful placement for analytics
## log_placement_success(report)
## else:
## print("Placement failed: ", report.get_issues())
## # Handle placement failure - show user feedback
## show_placement_errors(report)
## [/codeblock][br][br]

## [b]Key Properties:[/b][br]
## - [member placer]: The PlacementOwner entity responsible for initiating placement[br]
## - [member preview_instance]: The Node2D object being placed/tested[br]
## - [member indicators_report]: Validation results from IndicatorSetupReport[br]
## - [member action_type]: Type of placement action (PlacementEnums.Action)[br]
## - [member issues]: Array of error messages and validation failures[br]
## - [member notes]: Additional diagnostic information and metadata[br][br]

## [b]Thread Safety:[/b] This class is not thread-safe. All operations should be[br]
## performed on the main thread to ensure proper integration with Godot's scene system.[br][br]

## [b]Performance Notes:[/b] Reports are lightweight objects designed for frequent[br]
## creation during placement operations. Memory usage scales with the number of[br]
## issues and notes collected.[br][br]
class_name PlacementReport

## Canonical lifecycle result for this compatibility view. Legacy fields remain
## intact; new consumers should read this value for identities, typed outcome,
## reason, and opaque correlation context.
var lifecycle_result: PlacementLifecycleResult

## PlacementOwner for the root entity responsible for placing the preview_instance into the game world.
## This represents the player, AI, or other entity that initiated the placement action.
## Legacy: 6.3 sessions bind a plain placer root; read [member placer_root].
var placer : PlacementOwner

## The effective placer root for this attempt, or null when placement ran
## actor-free. [PlacementSession] is the authority that supplies it.
var placer_root : Node

## The preview instance for the object being manipulated (built, placed, etc.).
## This is the Node2D that represents the object being tested for placement validity.
var preview_instance : Node

## The root of the placed object (if any).
## This should be set after successful placement
var placed : Node

## The report from RuleCheckIndicator2D generation for the preview object.
## Contains detailed information about collision detection, rule validation, and indicator setup.
var indicators_report : IndicatorSetupReport

## The type of action that was attempted for this placement.
## Indicates whether this was a PLACE, MOVE, or other type of placement operation.
var action_type : PlacementEnums.Action

## Issues encountered during the placement attempt. Each entry pairs an
## internal service tag (for logs/telemetry) with a player-facing message (for
## the UI). See [PlacementIssue]. Use [method add_issue_tagged] for gameplay
## issues so the service name never leaks to players; use [method add_issue]
## for internal config errors that never reach the UI.
var issues: Array[PlacementIssue] = []

## Setup and configuration errors (developer problems) collected during the
## attempt. Kept separate from [member issues] so a setup failure is never
## shown to a player, and never lost: [method get_errors] is the only place
## the text of a failed check is preserved.
var errors: Array[String] = []

## Additional notes collected at setup time (aggregated from indicator reports and validator).
## Contains diagnostic information and metadata about the placement process.
var notes : Array[String] = []
## Validation results from rule evaluation, when available.
## Preserved so the action log can display detailed rule-level
## failure reasons (e.g. "Colliding on 3 tile(s)").
var validation_results: ValidationResults

## Surface metadata: mesh-library item name of the surface the placed
## object rests on (e.g. [code]&"Ground"[/code], [code]&"Block"[/code]).
## Default [code]&""[/code] means "unpopulated": a fresh report, or a
## placement that failed before commit. Populated on a successful 3D commit
## by the 3D service commit path.
var surface_of: StringName = &""

## Surface metadata: global Y of the resting surface the object was
## snapped onto. Default [constant @GDScript.NAN] means "unpopulated";
## consumers should branch on [code]is_nan(snapped_y)[/code] rather than a
## magic elevation.
var snapped_y: float = NAN

## Surface metadata: the grid cell the object was committed to.
## Default [constant Vector3i.ZERO] when unpopulated.
var snapped_cell: Vector3i = Vector3i.ZERO

## Creates a new PlacementReport with the specified parameters.
## [br][br]
## [param p_placer] The node responsible for the placement action: a 6.3 placer
## root (the player, a camera, an AI agent) or a legacy [PlacementOwner] adapter,
## which still fills [member placer] for consumers that read it [br]
## [param p_preview_instance] The Node2D being tested for placement [br]
## [param p_indicators_report] The IndicatorSetupReport containing validation results [br]
## [param p_action] The type of placement action being performed [br]
func _init(p_placer : Node, p_preview_instance : Node, p_indicators_report : IndicatorSetupReport, p_action : PlacementEnums.Action, p_validation_results: ValidationResults = null) -> void:
	lifecycle_result = PlacementLifecycleResult.new(
		PlacementLifecycleResult.OP_COMMIT,
		&"",
		{},
	)
	# A 6.3 placer root is any node; the legacy node only fills the legacy field.
	placer = p_placer as PlacementOwner
	placer_root = p_placer.owner_root if placer != null else p_placer
	preview_instance = p_preview_instance
	indicators_report = p_indicators_report
	action_type = p_action
	validation_results = p_validation_results


## Adds an internal config issue that never reaches the player UI. Wraps
## [param p_message] as a [PlacementIssue] with no service tag.
func add_issue(p_message: String) -> void:
	issues.append(PlacementIssue.new(p_message))

## Records a setup/configuration error. These never reach the player UI; they
## are the developer-facing cause of a failed check, and they are read back
## through [method get_errors] so the text is not lost with the console line.
func add_error(p_message: String) -> void:
	if not p_message.is_empty():
		errors.append(p_message)

## The player-facing issues only: the messages the action log may show.
##
## Developer diagnostics do not live here. They live in [method get_errors]
## (setup and configuration problems), in [method get_notes], and in the
## indicator report's informational diagnostics, so the player log cannot
## receive them.
##
## The rule reasons are part of this list: a report that carries rule results
## shows their issues, and a message that appears in both places is listed
## once.
func get_player_issues() -> Array[String]:
	var player: Array[String] = []
	for issue: PlacementIssue in issues:
		_add_unique(player, issue.message)
	if indicators_report:
		for issue: String in indicators_report.issues:
			_add_unique(player, issue)
	if validation_results != null:
		for rule: PlacementRule in validation_results.rule_results.keys():
			var rule_result: RuleResult = validation_results.rule_results[rule]
			if rule_result == null:
				continue
			for issue: String in rule_result.get_issues():
				_add_unique(player, issue)
	return player


## Appends [param p_message] to [param p_list] unless it is already there.
static func _add_unique(p_list: Array[String], p_message: String) -> void:
	if p_message.is_empty() or p_list.has(p_message):
		return
	p_list.append(p_message)


## The setup/configuration errors collected during this attempt.
func get_errors() -> Array[String]:
	return errors.duplicate()

## The diagnostic notes collected during this attempt.
func get_notes() -> Array[String]:
	return notes.duplicate()

## The rule evaluation results, or null when no rule ran.
func get_validation_results() -> ValidationResults:
	return validation_results

## Stores the rule evaluation results so the failing rules stay reachable
## after the attempt (the action log and [PlacementExplain] read them).
func set_validation_results(p_results: ValidationResults) -> void:
	validation_results = p_results

## Stamps [param p_attempt_id] on every issue that does not carry one yet.
## Called when the report is published, so the free-text issues and the typed
## lifecycle result share one identity.
func stamp_issue_attempt_ids(p_attempt_id: StringName) -> void:
	if p_attempt_id == &"":
		return
	for issue: PlacementIssue in issues:
		if issue.attempt_id == &"":
			issue.attempt_id = p_attempt_id

## Adds a gameplay-facing issue with its internal service tag separated from
## the player-facing message. The UI shows only [param p_message]; the service
## tag ([param p_service]) stays available for logs and telemetry.
func add_issue_tagged(p_service: StringName, p_message: String) -> void:
	issues.append(PlacementIssue.new(p_message, p_service))

## Adds a diagnostic note to the report's notes list.

## Notes contain additional information about the placement process that may be
## useful for debugging or logging, but don't represent errors.

## [param p_note] The diagnostic note to add to the report
func add_note(p_note : String) -> void:
	notes.append(p_note)

## Returns the root node of the entity responsible for placement.

## This is a convenience method that accesses the owner_root property of the placer.

## [return] The root Node of the PlacementOwner entity, or null if no placer is set
func get_owner_root() -> Node:
	if placer_root != null:
		return placer_root if is_instance_valid(placer_root) else null
	return placer.owner_root if placer != null else null


## Determines whether this report recorded a setup issue.

## This is a [b]setup[/b] status, not a placement verdict. The report is built by
## [method IndicatorManager.try_setup], which records rules that failed to set up
## (bad config, missing target, unusable shapes) — not whether the preview's
## current cell is legal. A report for an occupied or out-of-bounds cell carries
## no issues and reads successful here.

## For "may this object be placed?", ask [method IndicatorManager.validate_placement]
## and read [method ValidationResults.is_successful]; that is the call the commit
## path itself runs. If the cursor can outrun a physics frame, call
## [method IndicatorManager.ensure_fresh_collision_state] first, or the answer is
## one frame stale.

## [return] [code]true[/code] when no setup issue was recorded.
func is_successful() -> bool:
	if lifecycle_result != null and lifecycle_result.is_terminal():
		return lifecycle_result.is_successful()
	return get_issues().is_empty()


## Replaces the compatibility view's canonical lifecycle result. The report
## retains all historical fields while exposing exactly the supplied result.
func set_lifecycle_result(p_result: PlacementLifecycleResult) -> PlacementReport:
	lifecycle_result = p_result
	return self


## The canonical lifecycle result for this operation (ids, outcome, reason), or
## null when none was produced.
func get_lifecycle_result() -> PlacementLifecycleResult:
	return lifecycle_result

## Returns all issues from both the main report and indicators report.

## Combines issues from the report's own issues array with any issues
## found in the indicators report, providing a complete list of all
## problems encountered during the placement attempt.

## NOTE: Indicator diagnostics (from get_indicators_issues()) are only included
## if there are actual setup failures. Diagnostic messages like "No indicators generated"
## are informational - they explain why no indicators exist, but absence of indicators
## is not a failure when validation passes.

## [return] An array containing all issues from the report and indicators
func get_issues() -> Array[String]:
	var all_issues: Array[String] = []
	for issue: PlacementIssue in issues:
		all_issues.append(issue.message)
	if indicators_report:
		all_issues.append_array(indicators_report.issues)
		# Only include indicator diagnostics if there are actual failures
		# Diagnostic messages like "No indicators generated" are informational,
		# not failures - they shouldn't cause is_successful() to return false
		# when validation passes
		if not all_issues.is_empty():
			for indicator_issue: String in indicators_report.get_indicators_issues():
				if not all_issues.has(indicator_issue):
					all_issues.append(indicator_issue)
	return all_issues


## Factory: build a PlacementReport from validation issue dictionary
## Builds a PlacementReport using the owning PlacementOwner (not the owner_root Node)
static func from_failed_validation(validator_issues: Dictionary, owner: Node, target: Node, action: PlacementEnums.Action = PlacementEnums.Action.PLACE) -> PlacementReport:
	# Initialize report
	var report := PlacementReport.new(owner, target, null, action)
	# Which rule failed is developer detail: it goes to the developer log. The
	# player sees each rule's own reason, never the rule key or a setup summary.
	for key in validator_issues.keys():
		var msgs: Variant = validator_issues[key]
		PlacementLogger.error("Placement validation failed for rule %s: %s" % [str(key), str(msgs)])
		if msgs is Array:
			for msg in msgs:
				report.add_issue(str(msg))
	# A failed validation must never read as success, even with no rule reasons.
	if report.get_issues().is_empty():
		report.add_issue("Placement isn't ready yet.")
	return report
