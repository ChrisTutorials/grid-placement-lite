## Typed host-level contract for GridPlacementHost dispatch results.

## Wraps heterogeneous downstream service result objects (PlacementReport,
## TerrainDemolishData, ValidationResults, ManipulationData, etc.) behind a
## stable host-owned API so that tests and debugging code do not depend on
## raw service-specific types.

## Use [member is_successful] and [method get_issues] for the host-level
## outcome; use [member inner_result] only for diagnostics.
class_name HostDispatchResult
extends RefCounted

## Canonical placement-domain lifecycle result for a terminal dispatch. An
## empty sentinel carries a compatibility token, not a terminal attempt.
var lifecycle_result: PlacementLifecycleResult

## The original downstream service result (PlacementReport, TerrainDemolishData,
## etc.). Prefer the typed host API for test assertions; use this only for
## detailed diagnostics.
var inner_result: RefCounted:
	set(value):
		assert(value == null or value is PlacementReport or value is ValidationResults or value is ManipulationData,
			"HostDispatchResult requires a PlacementReport, ValidationResults, ManipulationData, or null")
		inner_result = value

## Whether the dispatch completed without errors.
var is_successful: bool

## Human-readable failure summary when the dispatch failed.
## Aggregated from the inner result's issue/message properties.
var failure_summary: String = ""

## The action kind that was dispatched (PLACE, DEMOLISH, MOVE, etc.).
var action_type: PlacementEnums.Action

## Whether this result represents a no-op (no dispatch occurred).
## True when the host aborted before reaching any service method.
var is_empty: bool = false

## Reason the host produced a no-dispatch sentinel. This is not a lifecycle
## reason: no terminal placement attempt was created.
##
## The named causes are the ones the host can observe on its own input seam; a
## confirm that none of them explains stays [constant INPUT_RESOLVED_NONE]
## rather than being guessed into one of them.
enum NoDispatchReason {
	UNCLASSIFIED,
	## The gesture was resolved, but nothing was selected to act on. This is the
	## most common swallowed click: a PLACE-mode confirm with no scene entry and
	## no terrain in the palette.
	NO_SELECTION,
	## The confirm arrived while no placement, MOVE, or DEMOLISH mode was active
	## (OFF or INFO), so the intent mapper dropped it by design.
	WRONG_MODE,
	INPUT_RESOLVED_NONE,
	TARGET_MISSED_3D,
	## The confirm press landed on a GUI control. The positioner sees it in
	## [code]_input[/code] before the GUI consumes it, so the host's
	## [code]_unhandled_input[/code] never runs for it; the positioner reports
	## it through [method GridPlacementHost.record_ui_consumed_gesture].
	UI_CONSUMED_GESTURE,
}

var no_dispatch_reason: NoDispatchReason = NoDispatchReason.UNCLASSIFIED

const NO_DISPATCH_REASON_NAMES: Dictionary = {
	NoDispatchReason.UNCLASSIFIED: "unclassified",
	NoDispatchReason.NO_SELECTION: "no_selection",
	NoDispatchReason.WRONG_MODE: "wrong_mode",
	NoDispatchReason.INPUT_RESOLVED_NONE: "input_resolved_none",
	NoDispatchReason.TARGET_MISSED_3D: "target_missed_3d",
	NoDispatchReason.UI_CONSUMED_GESTURE: "ui_consumed_gesture",
}


func _init(p_inner_result: RefCounted, p_is_successful: bool, p_failure_summary: String = "", p_action: PlacementEnums.Action = PlacementEnums.Action.PLACE, p_lifecycle_result: PlacementLifecycleResult = null) -> void:
	inner_result = p_inner_result
	lifecycle_result = p_lifecycle_result
	is_successful = p_is_successful
	failure_summary = p_failure_summary
	action_type = p_action


## Sentinel factory for when no dispatch occurred (host aborted early).
## Use [member is_empty] to check for this state instead of checking null.
static func empty(
	p_no_dispatch_reason: NoDispatchReason = NoDispatchReason.UNCLASSIFIED
) -> HostDispatchResult:
	var lifecycle := PlacementLifecycleResult.new(PlacementLifecycleResult.OP_CANCEL, &"", {})
	lifecycle.cancel(PlacementLifecycleResult.REASON_CALLER_CANCELLED)
	var r := HostDispatchResult.new(null, false, "No dispatch occurred", PlacementEnums.Action.PLACE, lifecycle)
	r.is_empty = true
	r.no_dispatch_reason = p_no_dispatch_reason
	return r


## Stable string name for structured diagnostics and snapshots.
static func no_dispatch_reason_name(p_reason: NoDispatchReason) -> String:
	return str(NO_DISPATCH_REASON_NAMES.get(p_reason, "unknown"))


## Canonical terminal lifecycle result, or null when none was produced.
## An empty sentinel carries a compatibility cancellation token, not a
## terminal result; check [member is_empty] and [member no_dispatch_reason] first.
func get_lifecycle_result() -> PlacementLifecycleResult:
	return lifecycle_result


## Projects live issues from the supported service result contracts.
func get_issues() -> Array[String]:
	if inner_result is PlacementReport:
		return (inner_result as PlacementReport).get_issues()
	if inner_result is ValidationResults:
		return (inner_result as ValidationResults).get_issues()
	if inner_result is ManipulationData:
		var results: ValidationResults = (inner_result as ManipulationData).results
		if results != null:
			return results.get_issues()
	return []


## Surface metadata passthrough: mesh-library item name of the surface
## the placed object rests on, or [code]&""[/code] when the inner result is not
## a [PlacementReport] or carries no surface metadata (failed or non-placement
## dispatch). Lets host-level callers read the metadata without downcasting.
func get_surface_of() -> StringName:
	if inner_result is PlacementReport:
		return inner_result.surface_of
	return &""


## Surface metadata passthrough: global Y of the resting surface, or
## [constant @GDScript.NAN] when unavailable. Branch on [code]is_nan(...)[/code].
func get_snapped_y() -> float:
	if inner_result is PlacementReport:
		return inner_result.snapped_y
	return NAN


## Surface metadata passthrough: the committed grid cell, or
## [constant Vector3i.ZERO] when unavailable.
func get_snapped_cell() -> Vector3i:
	if inner_result is PlacementReport:
		return inner_result.snapped_cell
	return Vector3i.ZERO


## Factory: build from a PlacementReport.
## [param p_attempt_id] is the plugin-minted attempt_id (allocated by the host's
## [PlacementLifecycleAllocator]); it is the ONLY source for the resulting
## lifecycle result's [member PlacementLifecycleResult.attempt_id]. Consumer
## correlation ([param p_correlation_context]) is preserved verbatim for
## traceability but is NEVER used to derive plugin lifecycle identity.
static func from_report(p_report: PlacementReport, p_attempt_id: StringName = &"", p_correlation_context: Dictionary = {}) -> HostDispatchResult:
	if p_report == null:
		# A missing report is itself a missing-dependency failure, not a
		# crash: surface it as a rejected result with the reason attached.
		var fallback := PlacementLifecycleResult.new(
			PlacementLifecycleResult.OP_COMMIT, p_attempt_id, p_correlation_context.duplicate(true))
		fallback.reject(PlacementLifecycleResult.REASON_MISSING_DEPENDENCY)
		return HostDispatchResult.new(
			null, false,
			"Host dispatch produced no report (missing dependency).",
			PlacementEnums.Action.PLACE, fallback)
	var issues := p_report.get_issues()
	var msg := ""
	# A failure summary rides only on failures (mirrors
	# from_manipulation_data): success notes must not masquerade as failures.
	if not p_report.is_successful() and not issues.is_empty():
		msg = ", ".join(issues)
	var lifecycle := p_report.get_lifecycle_result()
	if lifecycle == null:
		lifecycle = PlacementLifecycleResult.new(
			PlacementLifecycleResult.OP_COMMIT, p_attempt_id, p_correlation_context)
	# One attempt id per placement. The report's own lifecycle id — minted by
	# the service that actually ran the attempt — is authoritative; the
	# host-minted id is only a fallback for a report that never reached a
	# service. Overwriting the report's id here used to discard the id the
	# 3D and SMOOTH services had already stamped on their commit attempt,
	# which broke correlation between the bus, the telemetry envelopes and
	# the console.
	if lifecycle.attempt_id == &"" and p_attempt_id != &"":
		lifecycle.attempt_id = p_attempt_id
	# Consumer correlation is carried as-is. Preserve the report lifecycle's
	# correlation when it is already populated (the headless PlacementRuntime
	# and service paths build it from the caller's context); only fall back to
	# the p_correlation_context argument when the report's lifecycle carries
	# no correlation (e.g. a bare report).
	if lifecycle.correlation_context.is_empty():
		lifecycle.correlation_context = p_correlation_context.duplicate(true)
	var placed_node := p_report.placed
	if placed_node != null:
		var pi_children := placed_node.find_children("", "SceneEntryInstance", true, false)
		if not pi_children.is_empty():
			var pi := pi_children[0] as SceneEntryInstance
			if pi != null and not pi.placement_instance_id.is_empty():
				lifecycle.placed_instance_id = pi.placement_instance_id
	if not lifecycle.is_terminal():
		if p_report.is_successful():
			lifecycle.terminalize(PlacementLifecycleResult.OUTCOME_COMMITTED)
		else:
			# Placement mechanics rejected the attempt; only an explicit game
			# veto is a consumer rejection (REASON_CONSUMER_REJECTION).
			lifecycle.reject(PlacementLifecycleResult.REASON_INTERNAL_FAILURE)
	# The free-text issues and the typed lifecycle result must carry the same
	# identity, otherwise a console line and a bus emission cannot be joined.
	p_report.stamp_issue_attempt_ids(lifecycle.attempt_id)
	return HostDispatchResult.new(p_report, p_report.is_successful(), msg, p_report.action_type, lifecycle)


## Factory: build from a TerrainDemolishData.
static func from_demolish_data(
	p_data: TerrainDemolishData,
	p_attempt_id: StringName = &"",
	p_correlation_context: Dictionary = {},
) -> HostDispatchResult:
	if p_data == null:
		var missing := PlacementLifecycleResult.new(
			PlacementLifecycleResult.OP_REMOVE, p_attempt_id, p_correlation_context.duplicate(true))
		missing.reject(PlacementLifecycleResult.REASON_MISSING_DEPENDENCY)
		return HostDispatchResult.new(
			null, false,
			"Host dispatch produced no demolish data (missing dependency).",
			PlacementEnums.Action.DEMOLISH, missing)
	var ok: bool = p_data.status == PlacementEnums.Status.FINISHED
	var msg: String = p_data.message if not ok and not p_data.message.is_empty() else ""
	var lifecycle := PlacementLifecycleResult.new(
		PlacementLifecycleResult.OP_REMOVE,
		p_attempt_id,
		p_correlation_context.duplicate(true),
	)
	if ok:
		lifecycle.terminalize(PlacementLifecycleResult.OUTCOME_REMOVED)
	elif p_data.vetoed:
		lifecycle.reject(PlacementLifecycleResult.REASON_CONSUMER_REJECTION)
	else:
		lifecycle.reject(PlacementLifecycleResult.REASON_RULE_VALIDATION)
	return HostDispatchResult.new(p_data, ok, msg, PlacementEnums.Action.DEMOLISH, lifecycle)


## Factory: build from a ValidationResults (manipulation try_placement).
## [param p_consumer_vetoed] is true when the game vetoed the move through
## [signal ManipulationState.pre_move]; that is the only path that maps to
## [constant PlacementLifecycleResult.REASON_CONSUMER_REJECTION].
static func from_validation_results(
	p_result: ValidationResults,
	p_attempt_id: StringName = &"",
	p_correlation_context: Dictionary = {},
	p_consumer_vetoed: bool = false,
) -> HostDispatchResult:
	if p_result == null:
		var missing := PlacementLifecycleResult.new(
			PlacementLifecycleResult.OP_MOVE, p_attempt_id, p_correlation_context.duplicate(true))
		missing.reject(PlacementLifecycleResult.REASON_MISSING_DEPENDENCY)
		return HostDispatchResult.new(
			null, false,
			"Host dispatch produced no validation results (missing dependency).",
			PlacementEnums.Action.MOVE, missing)
	var issues := p_result.get_issues()
	var msg := ""
	# A failure summary rides only on failures (mirrors
	# from_manipulation_data): success notes must not masquerade as failures.
	if not p_result.is_successful():
		if not issues.is_empty():
			msg = ", ".join(issues)
		elif not p_result.message.is_empty():
			msg = p_result.message
	var lifecycle := PlacementLifecycleResult.new(
		PlacementLifecycleResult.OP_MOVE,
		p_attempt_id,
		p_correlation_context.duplicate(true),
	)
	if p_result.is_successful():
		lifecycle.terminalize(PlacementLifecycleResult.OUTCOME_MOVED)
	elif p_consumer_vetoed:
		lifecycle.reject(PlacementLifecycleResult.REASON_CONSUMER_REJECTION)
	else:
		lifecycle.reject(PlacementLifecycleResult.REASON_RULE_VALIDATION)
	return HostDispatchResult.new(p_result, p_result.is_successful(), msg, PlacementEnums.Action.MOVE, lifecycle)


## Factory: build from a ManipulationData (try_move, try_demolish).
static func from_manipulation_data(
	p_data: ManipulationData,
	p_attempt_id: StringName = &"",
	p_correlation_context: Dictionary = {},
) -> HostDispatchResult:
	if p_data == null:
		var missing := PlacementLifecycleResult.new(
			PlacementLifecycleResult.OP_MOVE, p_attempt_id, p_correlation_context.duplicate(true))
		missing.reject(PlacementLifecycleResult.REASON_MISSING_DEPENDENCY)
		return HostDispatchResult.new(
			null, false,
			"Host dispatch produced no manipulation data (missing dependency).",
			PlacementEnums.Action.MOVE, missing)
	var ok: bool = p_data.status == PlacementEnums.Status.FINISHED
	var msg := ""
	# A failure summary rides only on failures: successful validation notes
	# ("No placement rules to validate") must not masquerade as failures.
	if not ok:
		if not p_data.message.is_empty():
			msg = p_data.message
		elif p_data.results != null:
			msg = ", ".join(p_data.results.get_issues())
	# Map the manipulation action to the canonical lifecycle operation +
	# terminal outcome so move/demolish dispatches carry a typed result.
	var lifecycle := PlacementLifecycleResult.new(
		_OM_OPERATION[p_data.action],
		p_attempt_id,
		p_correlation_context.duplicate(true) if p_correlation_context != null else {},
	)
	if ok:
		lifecycle.terminalize(_OM_OUTCOME[p_data.action])
	elif p_data.vetoed:
		lifecycle.reject(PlacementLifecycleResult.REASON_CONSUMER_REJECTION)
	else:
		lifecycle.reject(PlacementLifecycleResult.REASON_RULE_VALIDATION)
	# Preserve the moved/demolished node's stable placed-instance identity on
	# the lifecycle result so backend consumers can correlate a move/removal
	# to the original commit. Mirrors from_report's identity read.
	if p_data.source != null and p_data.source.root != null:
		var pi_children := p_data.source.root.find_children("", "SceneEntryInstance", true, false)
		if not pi_children.is_empty():
			var pi := pi_children[0] as SceneEntryInstance
			if pi != null and not pi.placement_instance_id.is_empty():
				lifecycle.placed_instance_id = pi.placement_instance_id
	return HostDispatchResult.new(p_data, ok, msg, p_data.action, lifecycle)


## Maps a PlacementEnums.Action to its canonical lifecycle operation.
const _OM_OPERATION: Dictionary = {
	PlacementEnums.Action.MOVE: PlacementLifecycleResult.OP_MOVE,
	PlacementEnums.Action.DEMOLISH: PlacementLifecycleResult.OP_REMOVE,
	PlacementEnums.Action.PLACE: PlacementLifecycleResult.OP_COMMIT,
}

## Maps a successful PlacementEnums.Action to its terminal lifecycle outcome.
const _OM_OUTCOME: Dictionary = {
	PlacementEnums.Action.MOVE: PlacementLifecycleResult.OUTCOME_MOVED,
	PlacementEnums.Action.DEMOLISH: PlacementLifecycleResult.OUTCOME_REMOVED,
	PlacementEnums.Action.PLACE: PlacementLifecycleResult.OUTCOME_COMMITTED,
}
