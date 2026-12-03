## Host lifecycle-result emission, attempt-id minting, and telemetry recording.
##
## Extracted from GridPlacementHost (#1472). Owns all three pieces of private
## state the host used to hold for this responsibility — the lifecycle bus, the
## attempt-id allocator, and the diagnostic recorder — so the host keeps only
## the assignment hook that couples emission to a dispatch result.
##
## The host passes the correlation node and the active session in per call
## rather than being read back through a host reference: this collaborator
## therefore needs no declared host-private reach (architecture Guard 12), and
## the emission ordering contract below stays owned by one class.
##
## Emission contract (order-sensitive, preserved verbatim):
##   1. A non-null result is recorded as a dispatch diagnostic BEFORE the
##      null-guard, so a null result still records nothing but a real result
##      is always in the history even when the bus is missing.
##   2. A missing bus or a null result emits nothing.
##   3. A result with no lifecycle result emits nothing.
extends RefCounted

## Emits each [HostDispatchResult]'s [PlacementLifecycleResult] to consumers.
## Observational only: never mutates dispatch behavior.
var _bus: PlacementLifecycleBus = PlacementLifecycleBus.new()

## Mints attempt_id values. Consumer correlation never influences identity.
var _allocator: PlacementLifecycleAllocator = PlacementLifecycleAllocator.new()

## Bounded, read-only diagnostics for the latest placement workflow.
var _recorder: PlacementTelemetry.Recorder = PlacementTelemetry.Recorder.new()


## Returns the plugin-owned [PlacementLifecycleBus].
func bus() -> PlacementLifecycleBus:
	return _bus


## Returns the plugin-owned lifecycle allocator.
func allocator() -> PlacementLifecycleAllocator:
	if _allocator == null:
		_allocator = PlacementLifecycleAllocator.new()
	return _allocator


## Mints the attempt_id for a host dispatch. The only source; consumer
## correlation must never override it.
func allocate_attempt_id() -> StringName:
	return _allocator.reserve_attempt_id()


## Records [param p_result] on the diagnostics recorder, then emits its
## lifecycle result. Callers assign through the host property setter, so this
## runs once per dispatch outcome and never for a no-dispatch reset.
func publish(p_result: HostDispatchResult) -> void:
	if p_result != null:
		_recorder.record_dispatch(p_result)
		_emit_placement_event(p_result)
	if _bus == null or p_result == null:
		return
	var lifecycle := p_result.get_lifecycle_result()
	if lifecycle != null:
		_bus.emit_result(lifecycle)


## True when the outcome already produced its own console line.
##
## The dependency-health path logs a missing dependency itself (once per
## gap), and marks the result so the funnel does not log it again. Every
## OTHER producer of that reason — the host's own dispatch failures, the
## smooth coordinator, the 3D service — logs nothing, so the funnel must
## still speak for them. Keying on the reason alone would silence them.
func _already_logged(p_result: HostDispatchResult) -> bool:
	if p_result == null:
		return false
	var lifecycle := p_result.get_lifecycle_result()
	if lifecycle == null:
		return false
	return lifecycle.diagnostics.has(&"logged_by_dependency_health")


## Emits one structured event line for the dispatched result.
##
## Every placement outcome passes through this funnel, so this is the one
## place where the attempt id, the typed reason and the failing rules can be
## joined into a single greppable line:
## [code]GP|WARNING|placement_rejected|attempt_id=...|reason=rule_validation|failed_rules=collisions_check[/code]
##
## The level follows the outcome: a committed placement is INFO, a refusal is
## WARNING (a recoverable state, visible at the default level), and a dispatch
## that never reached a service is DEBUG.
func _emit_placement_event(p_result: HostDispatchResult) -> void:
	var why := PlacementExplain.explain(p_result)
	# A result that already logged itself (the dependency-health path owns
	# that diagnosis, and logs once per gap) is not logged again. Every other
	# failure reaches the console through here.
	if _already_logged(p_result):
		return
	var succeeded := bool(why.get("succeeded", false))
	var level: int = PlacementLogger.LogLevel.WARNING
	var kind := "placement_rejected"
	if succeeded:
		level = PlacementLogger.LogLevel.INFO
		kind = "placement_committed"
	elif bool(why.get("is_empty", false)):
		level = PlacementLogger.LogLevel.DEBUG
		kind = "placement_no_dispatch"
	var fields := {
		"attempt_id": str(why.get("attempt_id", "")),
		"world_id": str(why.get("world_id", "")),
		"session_id": str(why.get("session_id", "")),
		"definition_key": str(why.get("definition_key", "")),
		"outcome": str(why.get("outcome", "")),
		"reason": str(why.get("reason", "")),
		"coordinates": str(why.get("coordinates", "")),
	}
	# The acting placer rides the same line as the attempt, so a refusal that
	# happened because no actor was bound names the rule that needed one.
	var placer: Dictionary = why.get("placer", {})
	if not placer.is_empty():
		fields["placer"] = str(placer.get("state", ""))
		if placer.has("required_by"):
			fields["placer_required_by"] = str(placer["required_by"])
	# A contention refusal names the piece that holds the space, on the same
	# line as the reason. `reason=occupancy_conflict` alone does not say who
	# won, and in multiplayer that is the only question the reader has.
	var conflict: Dictionary = why.get("conflict", {})
	if not conflict.is_empty():
		fields["conflict_instance_id"] = str(conflict.get("instance_id", ""))
		if conflict.has("root_path"):
			fields["conflict_root_path"] = str(conflict["root_path"])
	var failed: Array = why.get("failed_rules", [])
	if not failed.is_empty():
		var ids: PackedStringArray = PackedStringArray()
		for rule: Dictionary in failed:
			ids.append(str(rule.get("rule_id", "")))
		fields["failed_rules"] = "|".join(ids)
	var issues: Array = why.get("issues", [])
	if not issues.is_empty():
		fields["issues"] = "|".join(issues)
	var errors: Array = why.get("errors", [])
	if not errors.is_empty():
		fields["errors"] = "|".join(errors)
	PlacementLogger.event(level, kind, fields)


## Returns the latest structured diagnostics (read-only).
func records() -> Array[Dictionary]:
	return _recorder.records()


## Records a preview observation; identical evidence is ignored so pointer
## motion does not flood the diagnostic history.
func record_preview(
	p_node: Node,
	p_session: PlacementSession,
	p_evidence: Dictionary,
) -> bool:
	return _recorder.record_preview(
		PlacementTelemetry.snapshot_preview(p_session, p_node, p_evidence))


## Records validation and rejection evidence without per-frame logs.
func record_decision(
	p_node: Node,
	p_session: PlacementSession,
	p_evidence: Dictionary,
) -> bool:
	return _recorder.record_decision(
		PlacementTelemetry.snapshot_decision(p_session, p_node, p_evidence))


## Returns the latest diagnostic envelope as JSON, or empty when nothing was
## recorded.
func latest_json() -> String:
	return _recorder.latest_json()


## Clears developer diagnostics only; placement state is untouched.
func clear() -> void:
	_recorder.clear()


## Applies the session's evidence-detail setting without changing log severity.
func apply_detail_policy(p_session: PlacementSession) -> void:
	_recorder.policy.set_from_debug_settings(
		p_session.get_debug_settings() if p_session != null else null)
