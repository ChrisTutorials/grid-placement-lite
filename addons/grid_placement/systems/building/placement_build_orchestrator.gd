## Scene-free orchestration for the build/place flow.
##
## Extracted to:
## - Reduce the god-class footprint of the building system (~1,192 lines)
## - Centralize the build validation + report + signal emission flow
## - Enable per-game validation policy injection (different games want
##   different validation strictness, error messages, telemetry hooks)
##
## The orchestrator owns the [method run_build] flow as a pure coordination
## function: it takes all dependencies via [PlacementBuildContext], runs
## validation, builds the instance via a callback, and emits signals via
## a callback. It does NOT hold any state itself.
##
## All public methods take a focused context object ([PlacementReadinessContext],
## [PlacementFailureContext], or [PlacementBuildContext]) so the API style is
## consistent across the orchestrator.
class_name PlacementBuildOrchestrator
extends RefCounted

const ProviderTransformPolicy = preload("res://addons/grid_placement/validation/provider_transform_policy.gd")

## Player-facing reasons for build failures whose detail is developer-only. The
## detail itself goes to [PlacementLogger], never the action log.
const MSG_GRID_UNREADABLE := "Can't read the grid for this placement."
const MSG_NOTHING_SELECTED := "No object selected to place."
const MSG_BUILD_FAILED := "This object couldn't be created."
const MSG_CHECK_UNAVAILABLE := "This placement can't be checked right now."
const MSG_MAP_UNSUPPORTED := "This map can't be used for placement right now."

## Context object bundling all dependencies needed for a build attempt.
## Caller populates these fields before invoking
## [method PlacementBuildOrchestrator.run_build].
class PlacementBuildContext:
	## Shared states for plugin systems. Required.
	var states: PlacementStates
	## Settings for grid building system operation. Required.
	var settings: PlacementSettings
	## Context for resolving references to current objects. Required.
	var indicator_context: IndicatorContext
	## Currently selected scene_entry resource. Required.
	## The currently-selected scene_entry for the build. Typed Variant
	## deliberately: in the blacksmith freed-ref lifecycle race
	## (see AGENTS.md), the slot can become a freed
	## Object between the caller populating it and the orchestrator
	## running. The orchestrator's guard then short-circuits with a clean
	## "No scene_entry selected for build" issue BEFORE `_build_instance.call`
	## runs, so `_build_instance` itself only ever sees a valid
	## ScenePlacementEntry. Callers building the context should still pass
	## a ScenePlacementEntry in practice, but the Variant type lets the
	## regression test deterministically reproduce the freed variant.
	var selected_entry: Variant
	## Preview instance from the lazy preview builder. Required.
	var preview: Node2D
	## Previous build report (for indicator chain). May be null.
	var previous_report: PlacementReport
	## Callback: (ScenePlacementEntry, bool) -> Node2D — builds the scene instance.
	## Receives the scene_entry and the attach_scene_entry_instance flag.
	## Returns the placed Node2D, or null on failure.
	var build_instance: Callable
	## Optional: () -> Array[String] — why [member build_instance] returned
	## null, such as a rule that failed to apply after validation passed.
	## Reported as the refusal instead of the generic build failure.
	var build_issues: Callable
	## Callback: (PlacementReport, int, bool) -> void — emits the build result.
	## Receives the report, the build type, and a success flag.
	var emit_signal: Callable
	## Plugin-minted attempt id for this build, threaded from the dispatching
	## host. Empty when a scene-free caller runs the orchestrator directly.
	var attempt_id: StringName = &""
	## Opaque consumer correlation carried verbatim onto the committed
	## lifecycle result. Never used as plugin identity.
	var correlation_context: Dictionary = {}


## Context for [method is_ready_to_place] and [method is_ready_to_paint_terrain].
## Bundles everything the readiness predicates need: the shared states, the
## indicator context (place-only), the selected scene_entry (place-only), and
## the selected terrain name (terrain-only). Fields not relevant to a
## particular check are simply ignored.
class PlacementReadinessContext:
	## Shared states for plugin systems. Required.
	var states: PlacementStates
	## Context for indicator manager lookup. Required for [method is_ready_to_place].
	var indicator_context: IndicatorContext
	## Currently selected scene_entry resource. Required for [method is_ready_to_place].
	var selected_entry: ScenePlacementEntry
	## Currently selected terrain name. Required for [method is_ready_to_paint_terrain].
	var selected_terrain_name: StringName


## Context for [method report_precondition_failure].
## Bundles the report's owner, the build type, the failure message, and the
## target TileMapLayer so the failure-report factory has a single argument.
class PlacementFailureContext:
	## Owner for the report (PlacementOwner or null).
	var builder_owner: Node
	## Build type (SINGLE, DRAG, AREA, TERRAIN).
	var type: PlacementEnums.PlacementType
	## Human-readable failure message.
	var message: String
	## Target TileMapLayer (may be null).
	var target_map: TileMapLayer = null


## Returns true if system is ready to place a selected scene_entry.
## Checks if the building/targeting states are set, the scene_entry is
## selected, and the indicator context is available.
## [param p_ctx] Bundled readiness context (states, indicator_context, selected_entry)
static func is_ready_to_place(p_ctx: PlacementReadinessContext) -> bool:
	var issues: Array[String] = []
	if p_ctx == null or p_ctx.states == null or p_ctx.states.building == null or p_ctx.states.targeting == null:
		issues.append("PlacementStates or required sub-states are not set")
	else:
		issues.append_array(p_ctx.states.building.get_runtime_issues())
		issues.append_array(p_ctx.states.targeting.get_runtime_issues())
	if p_ctx == null or p_ctx.selected_entry == null:
		issues.append("No scene_entry resource selected.")
	if p_ctx == null or p_ctx.indicator_context == null:
		issues.append("No indicator context available.")
	if not issues.is_empty():
		PlacementLogger.debug("[PlacementBuildOrchestrator] placement readiness issues: %s" % str(issues))
	return issues.is_empty()


## Returns true if the system is currently ready to paint terrain.
## [param p_ctx] Bundled readiness context (states, selected_terrain_name)
static func is_ready_to_paint_terrain(p_ctx: PlacementReadinessContext) -> bool:
	var issues: Array[String] = []
	if p_ctx == null or p_ctx.states == null or p_ctx.states.targeting == null:
		issues.append("PlacementStates or required targeting state are not set")
	else:
		issues.append_array(p_ctx.states.targeting.get_runtime_issues())
		if p_ctx.states.targeting.positioner == null:
			issues.append("No targeting positioner available for terrain placement.")
		if p_ctx.states.targeting.target_map == null:
			issues.append("No target TileMapLayer available for terrain placement.")
	if p_ctx == null or p_ctx.selected_terrain_name.is_empty():
		issues.append("No terrain selected.")
	if not issues.is_empty():
		PlacementLogger.debug("[PlacementBuildOrchestrator] terrain readiness issues: %s" % str(issues))
	return issues.is_empty()


## DRY helper for the "missing dependency" early-return pattern in the
## terrain/decoration placement entrypoints. Builds a [PlacementReport] with
## the supplied message attached as the sole issue. The caller is responsible
## for emitting the failure signal via the caller's failure emission path.
## [param p_ctx] Bundled failure context (builder_owner, type, message, target_map)
static func report_precondition_failure(p_ctx: PlacementFailureContext) -> PlacementReport:
	assert(p_ctx != null, "[PlacementBuildOrchestrator] report_precondition_failure requires a PlacementFailureContext")
	var report := PlacementReport.new(p_ctx.builder_owner, p_ctx.target_map, null, PlacementEnums.Action.PLACE)
	report.add_issue(p_ctx.message)
	PlacementLogger.debug("[PlacementBuildOrchestrator] precondition failed for %s: %s" % [
		PlacementEnums.PlacementType.find_key(p_ctx.type), p_ctx.message
	])
	return report


## Core build orchestration: validates placement, builds the instance, and
## emits the success/failure signal. Returns the [PlacementReport].
## [param p_ctx] Bundled context with all dependencies
## [param p_build_type] Build type (SINGLE, DRAG, AREA)
static func run_build(
	p_ctx: PlacementBuildContext,
	p_build_type: PlacementEnums.PlacementType,
) -> PlacementReport:
	var manager: IndicatorManager = p_ctx.indicator_context.get_manager() if p_ctx.indicator_context else null
	if not manager:
		PlacementLogger.error("IndicatorManager has not been set in IndicatorContext.")
		return null

	var builder_owner: Node = _get_builder_owner(p_ctx.states)
	var previous_indicators := p_ctx.previous_report.indicators_report if p_ctx.previous_report != null else null
	var report := PlacementReport.new(builder_owner, p_ctx.preview, previous_indicators, PlacementEnums.Action.PLACE)
	if p_ctx.states != null and p_ctx.states.targeting != null:
		report.placer_root = p_ctx.states.targeting.get_owner_root()

	# 6.0 provider transform contract: runtime 2D GRID placement supports
	# translation, but rotated/scaled TileMapLayer bases are rejected until all
	# collision/indicator/manipulation paths share one certified transform basis.
	var provider_issue := _provider_transform_issue(p_ctx)
	if not provider_issue.is_empty():
		PlacementLogger.error("[PlacementBuildOrchestrator] " + provider_issue)
		report.add_issue(MSG_MAP_UNSUPPORTED)
		var provider_lifecycle := _seed_lifecycle(p_ctx, report)
		provider_lifecycle.add_diagnostic(&"missing_dependency_kind", HostDependencyHealth.MISSING_DEP_UNSUPPORTED_PROVIDER_TRANSFORM)
		provider_lifecycle.reject(PlacementLifecycleResult.REASON_MISSING_DEPENDENCY)
		_emit_result(p_ctx, report, p_build_type, false)
		return report

	# Canonical 2D runtime projection is a required composition dependency. Check
	# it again at commit time so camera loss after a valid preview cannot commit
	# the old cell or a fabricated world-origin coordinate. Scene-free/headless
	# callers that do not use GridPositioner2D are intentionally unaffected.
	var projection_error := _projection_dependency_error(p_ctx)
	if projection_error != &"":
		PlacementLogger.error("[PlacementBuildOrchestrator] 2D projection dependency unavailable: %s" % String(projection_error))
		report.add_issue(MSG_GRID_UNREADABLE)
		var lifecycle := _seed_lifecycle(p_ctx, report)
		lifecycle.add_diagnostic(&"missing_dependency_kind", &"projection")
		lifecycle.add_diagnostic(&"projection_error", projection_error)
		lifecycle.reject(PlacementLifecycleResult.REASON_MISSING_DEPENDENCY)
		_emit_result(p_ctx, report, p_build_type, false)
		return report

	# Guard: if the build context was passed a null or already-freed
	# selected_entry (e.g. a UI lifecycle race where the palette
	# / sequence rebuilds after the caller populated it),
	# short-circuit with a clean "no scene_entry" failure issue. Without
	# this guard the orchestrator would still emit the misleading
	# "Failed to build instance for selected_entry=<freed>" issue
	# even though the missing ingredient is the scene_entry itself, not
	# the downstream _build_instance callback.
	if typeof(p_ctx.selected_entry) != TYPE_OBJECT \
		or not is_instance_valid(p_ctx.selected_entry):
		var safe_str := _safe_entry_str(p_ctx.selected_entry)
		PlacementLogger.debug(
			"[PlacementBuildOrchestrator] run_build aborted: selected_entry invalid (%s)" % safe_str
		)
		report.add_issue(MSG_NOTHING_SELECTED)
		_seed_lifecycle(p_ctx, report).reject(PlacementLifecycleResult.REASON_INVALID_DEFINITION)
		_emit_result(p_ctx, report, p_build_type, false)
		return report

	PlacementLogger.trace("[PlacementBuildOrchestrator] run_build: selected_entry=%s, manager=%s, type=%s" % [
		_safe_entry_str(p_ctx.selected_entry), str(manager), PlacementEnums.PlacementType.find_key(p_build_type)
	])

	# Validate placement against all rules
	var placement_validation: ValidationResults = manager.validate_placement()
	# Keep the rule results on the report: they are the only record of WHICH
	# rule refused the attempt, and the action log and [PlacementExplain] read
	# them long after this call returns.
	report.set_validation_results(placement_validation)
	if not placement_validation.is_successful():
		var diag_errors := placement_validation.get_errors()
		var validation_issues := placement_validation.get_issues()
		PlacementLogger.warn("[PlacementBuildOrchestrator] placement validation failed (%d errors, %d issues)" % [
			diag_errors.size(), validation_issues.size()
		])
		PlacementLogger.debug("[PlacementBuildOrchestrator] validation details - errors: %s, issues: %s" % [
			str(diag_errors), str(validation_issues)
		])
		# Setup errors are developer problems: the detail goes to the developer
		# log, and the player gets one plain line in their place. The text is
		# kept on the report so it is not lost with the console line.
		for error in diag_errors:
			PlacementLogger.error("[PlacementBuildOrchestrator] placement setup error: %s" % error)
			report.add_error(error)
		if not diag_errors.is_empty():
			report.add_issue(MSG_CHECK_UNAVAILABLE)
		for issue in validation_issues:
			report.add_issue(issue)
		# Rule rejection is a placement-mechanics verdict, not a consumer veto.
		# Reserve REASON_CONSUMER_REJECTION for an explicit game rejection.
		_seed_lifecycle(p_ctx, report).reject(PlacementLifecycleResult.REASON_RULE_VALIDATION)
		_emit_result(p_ctx, report, p_build_type, false)
		return report

	# Build the instance via the caller's callback
	if p_ctx.build_instance.is_valid():
		report.placed = p_ctx.build_instance.call(p_ctx.selected_entry)
	else:
		report.placed = null

	if report.placed == null and p_ctx.build_issues.is_valid():
		var build_issues: Array = p_ctx.build_issues.call()
		if not build_issues.is_empty():
			for issue: Variant in build_issues:
				report.add_issue(str(issue))
			_seed_lifecycle(p_ctx, report).reject(PlacementLifecycleResult.REASON_RULE_VALIDATION)
			_emit_result(p_ctx, report, p_build_type, false)
			return report

	if report.placed == null:
		var safe_str := _safe_entry_str(p_ctx.selected_entry)
		var fail_msg := "[PlacementBuildOrchestrator] _build_instance returned null for selected_entry=%s" % safe_str
		PlacementLogger.warn(fail_msg)
		report.add_issue(MSG_BUILD_FAILED)
		_seed_lifecycle(p_ctx, report).reject(PlacementLifecycleResult.REASON_ROLLBACK_FAILURE)
		_emit_result(p_ctx, report, p_build_type, false)
		return report

	# Populate the committed lifecycle BEFORE the result signal fires so
	# [signal PlacementState.action_performed] observers read a terminal,
	# correlated result instead of a non-terminal placeholder. The delivered
	# node is plugin placement bookkeeping, not the game's authoritative entity.
	var committed := _seed_lifecycle(p_ctx, report)
	var placed_instance := PlacementSearchUtils.find_first(report.placed, SceneEntryInstance) as SceneEntryInstance
	if placed_instance != null and not placed_instance.placement_instance_id.is_empty():
		committed.placed_instance_id = placed_instance.placement_instance_id
	if report.is_successful():
		committed.terminalize(PlacementLifecycleResult.OUTCOME_COMMITTED)
		_emit_result(p_ctx, report, p_build_type, true)
	else:
		committed.reject(PlacementLifecycleResult.REASON_RULE_VALIDATION)
		PlacementLogger.debug("[PlacementBuildOrchestrator] Built instance but PlacementReport has issues: %s" % str(report.get_issues()))
		_emit_result(p_ctx, report, p_build_type, false)
	return report


## Private: only canonical 2D GridPositioner2D runtime composition applies the
## map-provider transform contract. Scene-free callers that inject direct world
## state without the runtime positioner remain unaffected.
static func _provider_transform_issue(p_ctx: PlacementBuildContext) -> String:
	if p_ctx == null or p_ctx.states == null or p_ctx.states.targeting == null:
		return ""
	var targeting := p_ctx.states.targeting
	if not targeting.positioner is GridPositioner2D or targeting.target_map == null:
		return ""
	return ProviderTransformPolicy.issue_for_2d(targeting.target_map)


## Private: only canonical 2D GridPositioner2D runtime composition requires a
## current Camera2D. Headless/service-only callers use other positioner types.
static func _projection_dependency_error(p_ctx: PlacementBuildContext) -> StringName:
	if p_ctx == null or p_ctx.states == null or p_ctx.states.targeting == null:
		return &""
	var targeting := p_ctx.states.targeting
	if not targeting.positioner is GridPositioner2D:
		return &""
	if targeting.target_map == null:
		return &""
	return PlacementPositioning2DUtils._get_projection_error(targeting.target_map.get_viewport())


## Private: extracts the builder owner from states, with null-safety.
static func _get_builder_owner(p_states: PlacementStates) -> Node:
	return p_states.building.get_owner() if p_states and p_states.building else null


## Private: returns the report's canonical lifecycle seeded with the dispatch's
## plugin attempt id and opaque consumer correlation. PlacementReport already
## owns a lifecycle instance; reuse it so every failure path terminalizes the
## same object the report exposes.
static func _seed_lifecycle(p_ctx: PlacementBuildContext, p_report: PlacementReport) -> PlacementLifecycleResult:
	var lifecycle := p_report.get_lifecycle_result()
	if lifecycle == null:
		lifecycle = PlacementLifecycleResult.new(PlacementLifecycleResult.OP_COMMIT)
	if p_ctx != null and p_ctx.attempt_id != &"":
		lifecycle.attempt_id = p_ctx.attempt_id
	# Name the definition so a refused attempt says WHICH object was refused.
	# The selected entry can be a freed instance (the blacksmith race the
	# context documents), so the validity check comes before the type check.
	if lifecycle.definition_key == &"" and p_ctx != null \
			and typeof(p_ctx.selected_entry) == TYPE_OBJECT \
			and is_instance_valid(p_ctx.selected_entry) \
			and p_ctx.selected_entry is ScenePlacementEntry:
		lifecycle.definition_key = PlacementCommitAttempt.definition_key(p_ctx.selected_entry)
	if p_ctx != null and lifecycle.correlation_context.is_empty():
		lifecycle.correlation_context = p_ctx.correlation_context.duplicate(true)
	return lifecycle


## Private: emits the build result via the caller's callback, with null-safety.
static func _emit_result(p_ctx: PlacementBuildContext, p_report: PlacementReport, p_build_type: PlacementEnums.PlacementType, p_success: bool) -> void:
	if p_ctx.emit_signal.is_valid():
		p_ctx.emit_signal.call(p_report, p_build_type, p_success)


## Private: defensive stringification for logs and issues. Guards against
## leaking Godot's default `<Resource#-...>` / `<Object#-...>` freed-instance
## tell when the input Object / Resource has been freed (or nulled) upstream
## between validation and the user-facing error path.
## Returns one of:
##   - `"<null>"` if OBJ is null
##   - `"<freed>"` if OBJ has been freed (no longer is_instance_valid)
##   - `OBJ.resource_path` for valid Resource with a non-empty path
##   - `str(OBJ)` fallback otherwise (e.g. newly-allocated placeholder Resource)
static func _safe_entry_str(obj: Variant) -> String:
	if typeof(obj) != TYPE_OBJECT:
		return "<null>"
	if not is_instance_valid(obj):
		return "<freed>"
	if obj is Resource and not obj.resource_path.is_empty():
		return obj.resource_path
	if obj is Resource:
		return obj.get_class()
	return str(obj)
