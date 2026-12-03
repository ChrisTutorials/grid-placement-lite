## One failure-evidence block, assembled from the surfaces the plugin already
## owns — never from a rival probe or a private field.
##
## A test that fails, or a runtime action that refuses, should be explainable
## from what the plugin recorded while it happened. This helper only *reads*:
## it composes [PlacementTelemetry] snapshots, [PlacementExplain] guidance and
## the host's bounded diagnostic records into one JSON-safe dictionary plus a
## compact text block, so a failing assertion can carry the evidence instead of
## the reader re-running it with prints.
##
## What it deliberately does not do: dispatch anything, mint an attempt id, or
## invent a record. Anything it could not read is named in [code]missing[/code]
## so an empty section reads as "unavailable here", not as "nothing happened".
##
## Usage:
## [codeblock]
## var evidence := PlacementFailureEvidence.capture(host, session, {
##     "scenario": "room-stacking",
##     "phase": "commit",
## })
## push_error(PlacementFailureEvidence.format(evidence))
## [/codeblock]
class_name PlacementFailureEvidence
extends RefCounted

## How many of the host's newest diagnostic records travel with a failure.
## The host's recorder is bounded; this keeps a failure message readable.
const RECORD_TAIL: int = 5


## Caller-observed gesture envelope keys, grouped by the proof they carry.
## Only these keys are copied into the evidence; anything else the caller
## passes is dropped so the block stays bounded. Absent keys are named in
## `origin.missing` instead of invented, so a partial envelope reads as
## partial, never as complete.
const ORIGIN_INPUT_KEYS: Array[String] = [
	"aim_source", "pointer_source", "screen_cursor", "viewport_size", "viewport",
	"delivery_route", "frame", "physics_tick",
]
const ORIGIN_PICK_KEYS: Array[String] = [
	"ray_origin", "ray_dir", "collision_mask", "tier", "collider", "candidates",
	"grid_transform", "cell_size", "rounding_note", "hit", "camera",
	"camera_projection", "from_side", "picked", "march_cell", "ground_plane_cell",
	"positioner_cell", "target", "pick_decision", "seat",
	"emitted_cell", "ground_cell", "volume_owner_cell", "terrain_target_cell",
	"terrain_support_is_block", "plain_ground_policy", "object_volumes",
]
const ORIGIN_COMMIT_KEYS: Array[String] = [
	"preview_cell", "preview_transform", "preview_cell_2d", "preview_transform_2d",
	"committed_cell", "committed_transform","committed_instance_id",
	"per_axis_displacement", "screen_delta_px", "preview_commit_delta_px", "tolerance_note",
	"removed_instance_id", "registry_delta",
]


## Which run and which shard produced this failure, as the shard runner
## exports it. A caller that already knows its labels passes them in the
## context and wins; a case run outside `run_test_tree.py` reads an empty
## value, which the block prints rather than inventing a run id.
const RUN_ID_ENV := "GP_TEST_RUN_ID"
const SHARD_ENV := "GP_TEST_SHARD"


## Reads the placement state and latest host result at the failure point.
## A non-empty last result is matched to this failure only when the caller
## supplies its expected attempt id.
## [param p_context] carries caller labels (`scenario`, `phase`, `run_id`,
## `shard`, `case`) and can include `expected_attempt_id` to match the latest
## host result to the action under test. Without that id, a non-empty last
## result is marked UNVERIFIED rather than attributed to the current failure.
static func capture(
	p_host: GridPlacementHost,
	p_session: PlacementSession,
	p_context: Dictionary = {},
) -> Dictionary:
	var missing: Array[String] = []
	var evidence := {
		"schema_version": PlacementLifecycleResult.SCHEMA_VERSION,
		"kind": "failure_evidence",
		"scenario": str(p_context.get("scenario", "")),
		"phase": str(p_context.get("phase", "")),
		"run_id": _label_or_environment(p_context, "run_id", RUN_ID_ENV),
		"shard": _label_or_environment(p_context, "shard", SHARD_ENV),
		"case": str(p_context.get("case", "")),
		"host_present": p_host != null,
		"session_present": p_session != null,
		"host_readiness": "UNAVAILABLE",
		"startup_diagnostics": {"state": "UNAVAILABLE", "count": 0, "items": [], "truncated": false},
		"runtime_issues": {"state": "UNAVAILABLE", "count": 0, "items": [], "truncated": false},
		"dispatch_state": "UNAVAILABLE",
		"dispatch_freshness": "UNAVAILABLE",
		"origin": _source_origin(p_context, p_host, p_session),
		"no_dispatch_reason": "none",
		"correlation": {"world_id": "", "session_id": ""},
		"expected_attempt_id": str(p_context.get("expected_attempt_id", "")),
	}
	if p_host == null and p_session == null:
		missing.append("host and session: nothing was wired, so no placement state exists")
		evidence["missing"] = missing
		return evidence

	if p_host != null:
		evidence["host_readiness"] = "READY" if p_host.is_ready() else "NOT_READY"
		var startup_summary := _bounded_issue_summary(
			p_host.collect_startup_diagnostics(p_session))
		startup_summary["state"] = "AVAILABLE"
		evidence["startup_diagnostics"] = startup_summary
		var runtime_summary := _bounded_issue_summary(p_host.get_runtime_issues())
		runtime_summary["state"] = "AVAILABLE"
		evidence["runtime_issues"] = runtime_summary
		var correlation: Dictionary = evidence["correlation"]
		var world_id := str(p_host.get_placement_world_id(false))
		correlation["world_id"] = world_id
		if p_session != null:
			correlation["session_id"] = str(p_host.get_placement_session_id(p_session))
		else:
			missing.append("correlation.session_id: no session was supplied")
		if world_id.is_empty():
			missing.append("correlation.world_id: not assigned before capture; left empty without initializing it")
	else:
		missing.append("correlation: host unavailable, so world/session identifiers could not be read")

	evidence["action"] = PlacementTelemetry.read_placement_action(p_session, p_host).to_dictionary()
	# Read the cast already bound under this session's positioner. Do not add a
	# second physics query or infer a hit from the screen pointer.
	var hover_cast := _find_targeting_cast(p_session)
	evidence["targeting"] = PlacementTelemetry.read_targeting(
		p_session, p_host, hover_cast, true
	).to_dictionary()
	evidence["manipulation"] = PlacementTelemetry.read_manipulation(p_session, p_host).to_dictionary()

	if p_host != null:
		var dispatch := p_host.get_last_dispatch_result()
		if dispatch == null:
			evidence["dispatch_state"] = "NO_RESULT"
			evidence["dispatch_freshness"] = "NO_RESULT"
			missing.append("dispatch: no host result is available; the action may not have reached host dispatch")
			evidence["explain"] = PlacementExplain.explain(null)
		elif dispatch.is_empty:
			evidence["dispatch_state"] = "NO_DISPATCH"
			evidence["dispatch_freshness"] = "NO_DISPATCH"
			evidence["no_dispatch_reason"] = HostDispatchResult.no_dispatch_reason_name(
				dispatch.no_dispatch_reason
			)
			missing.append("dispatch: no service call or terminal attempt (%s)" % evidence["no_dispatch_reason"])
			evidence["explain"] = PlacementExplain.explain(dispatch)
		else:
			evidence["dispatch_state"] = "DISPATCHED"
			var lifecycle := dispatch.get_lifecycle_result()
			var actual_attempt_id := str(lifecycle.attempt_id) if lifecycle != null else ""
			var expected_attempt_id := str(p_context.get("expected_attempt_id", ""))
			if actual_attempt_id.is_empty():
				evidence["dispatch_freshness"] = "NO_ATTEMPT_ID"
			elif expected_attempt_id.is_empty():
				evidence["dispatch_freshness"] = "UNVERIFIED"
			elif actual_attempt_id == expected_attempt_id:
				evidence["dispatch_freshness"] = "MATCHED"
			else:
				evidence["dispatch_freshness"] = "MISMATCHED"
			evidence["explain"] = PlacementExplain.explain(dispatch)
			evidence["dispatch"] = PlacementTelemetry.snapshot_dispatch(dispatch)
		var records := p_host.get_diagnostic_records()
		evidence["diagnostics"] = {
			"count": records.size(),
			"tail": _tail(records),
		}
	else:
		missing.append("host: no host, so dispatch and diagnostics could not be read")

	if p_session == null:
		missing.append("session: no session, so selection and mode could not be read")

	evidence["missing"] = missing
	return PlacementTelemetry._normalize(evidence) as Dictionary


## Compact multi-line block for an assertion message or a terminal dump.
static func format(p_evidence: Dictionary) -> String:
	if p_evidence.is_empty():
		return "[failure evidence] none captured"
	var lines: Array[String] = []
	lines.append("[failure evidence] schema %s  scenario=%s phase=%s" % [
		str(p_evidence.get("schema_version", "")),
		str(p_evidence.get("scenario", "")),
		str(p_evidence.get("phase", "")),
	])
	var correlation: Dictionary = p_evidence.get("correlation", {})
	lines.append("  correlation: world=%s session=%s" % [
		str(correlation.get("world_id", "")),
		str(correlation.get("session_id", "")),
	])
	lines.append("  dispatch_state=%s freshness=%s expected_attempt=%s no_dispatch_reason=%s" % [
		str(p_evidence.get("dispatch_state", "UNAVAILABLE")),
		str(p_evidence.get("dispatch_freshness", "UNAVAILABLE")),
		str(p_evidence.get("expected_attempt_id", "")),
		str(p_evidence.get("no_dispatch_reason", "none")),
	])
	var startup: Dictionary = p_evidence.get("startup_diagnostics", {})
	var runtime: Dictionary = p_evidence.get("runtime_issues", {})
	lines.append("  host_readiness=%s startup_issues=%d runtime_issues=%d" % [
		str(p_evidence.get("host_readiness", "UNAVAILABLE")),
		int(startup.get("count", 0)),
		int(runtime.get("count", 0)),
	])
	for issue: String in startup.get("items", []):
		lines.append("    startup: %s" % issue)
	if bool(startup.get("truncated", false)):
		var startup_omitted := int(startup.get("omitted", int(startup.get("count", 0)) - Array(startup.get("items", [])).size()))
		if startup_omitted > 0:
			lines.append("    startup: %d additional issue(s) omitted" % startup_omitted)
		if bool(startup.get("text_truncated", false)):
			lines.append("    startup: issue text clipped to 180 characters")
	for issue: String in runtime.get("items", []):
		lines.append("    runtime: %s" % issue)
	if bool(runtime.get("truncated", false)):
		var runtime_omitted := int(runtime.get("omitted", int(runtime.get("count", 0)) - Array(runtime.get("items", [])).size()))
		if runtime_omitted > 0:
			lines.append("    runtime: %d additional issue(s) omitted" % runtime_omitted)
		if bool(runtime.get("text_truncated", false)):
			lines.append("    runtime: issue text clipped to 180 characters")
	var action: Dictionary = p_evidence.get("action", {})
	lines.append("  mode=%s entry=%s preview=%s" % [
		_mode_name(int(action.get("mode", 0))),
		str(action.get("selected_entry_id", "")),
		str(action.get("has_preview", false)),
	])
	var targeting: Dictionary = p_evidence.get("targeting", {})
	lines.append("  target: cell2d=%s cell3d=%s maps=%s/%s manual=%s target=%s" % [
		str(targeting.get("positioner_cell", "")),
		str(targeting.get("positioner_cell_3d", "")),
		str(targeting.get("has_target_map", false)),
		str(targeting.get("has_target_map_3d", false)),
		str(targeting.get("is_manual_targeting", false)),
		str(targeting.get("target", "")),
	])
	if bool(targeting.get("has_preview_service_3d", false)):
		lines.append("  preview3d: bound=%s visible=%s cell=%s valid=%s held=%s held_at=%s" % [
			str(targeting.get("preview_bound_3d", false)),
			str(targeting.get("preview_ghost_visible_3d", false)),
			str(targeting.get("preview_cell_3d", "")),
			str(targeting.get("preview_valid_3d", false)),
			str(targeting.get("preview_hold_active_3d", false)),
			str(targeting.get("preview_cleared_cell_3d", "")),
		])
	lines.append("  hover: provided=%s enabled=%s pos=%s cache_populated=%s cache_pos=%s cache_stale=%s hits=%d collider=%s blocker=%s" % [
		str(targeting.get("cast_provided", false)),
		str(targeting.get("cast_enabled", false)),
		str(targeting.get("cast_position", "")),
		str(targeting.get("cast_cache_populated", false)),
		str(targeting.get("cast_cache_position", "")),
		str(targeting.get("cast_cache_stale", false)),
		int(targeting.get("hover_collision_count", 0)),
		str(targeting.get("hover_collider", "")),
		str(targeting.get("hover_blocker", "")),
	])
	if bool(targeting.get("has_pick_evidence_3d", false)):
		var pick_3d: Dictionary = targeting.get("pick_evidence_3d", {})
		var hit_3d: Dictionary = pick_3d.get("hit", {})
		var terrain_issues_text := str(pick_3d.get("terrain_issues", []))
		if terrain_issues_text.length() > 180:
			terrain_issues_text = terrain_issues_text.left(177) + "..."
		lines.append("  pick3d: live_ray=%s click_missed=%s target=%s screen=%s ray=%s/%s picked=%s march=%s emitted=%s hit=%s hit_cell=%s normal=%s collider=%s" % [
			str(targeting.get("has_live_pick_ray_3d", false)),
			str(targeting.get("last_click_missed_3d", false)),
			str(targeting.get("target_3d", "")),
			str(pick_3d.get("screen", "")),
			str(pick_3d.get("ray_origin", "")),
			str(pick_3d.get("ray_dir", "")),
			str(pick_3d.get("picked", "")),
			str(pick_3d.get("march_cell", "")),
			str(pick_3d.get("emitted_cell", "")),
			str(hit_3d.get("has_hit", false)),
			str(hit_3d.get("cell", "")),
			str(hit_3d.get("normal", "")),
			str(hit_3d.get("collider", "")),
		])
		lines.append("  pick3d policy: side=%s ground=%s plain_ground=%s support_block=%s terrain_target=%s terrain_issues=%s camera=%s projection=%s" % [
			str(pick_3d.get("from_side", false)),
			str(pick_3d.get("ground_plane_cell", "")),
			str(pick_3d.get("plain_ground_policy", false)),
			str(pick_3d.get("terrain_support_is_block", false)),
			str(pick_3d.get("terrain_target_cell", "")),
			terrain_issues_text,
			str(pick_3d.get("camera", "")),
			str(pick_3d.get("camera_projection", "")),
		])
	var origin: Dictionary = p_evidence.get("origin", {})
	if origin.is_empty() or str(origin.get("state", "")) != "AVAILABLE":
		lines.append("  origin: unavailable (no caller-supplied gesture envelope)")
	else:
		var fields: Dictionary = origin.get("fields", {})
		lines.append("  origin(%s): aim_source=%s pointer=%s screen=%s viewport=%s route=%s frame=%s tick=%s" % [
			str(origin.get("source", "?")),
			str(fields.get("aim_source", "?")), str(fields.get("pointer_source", "?")),
			str(fields.get("screen_cursor", "?")),
			str(fields.get("viewport_size", "?")), str(fields.get("delivery_route", "?")),
			str(fields.get("frame", "?")), str(fields.get("physics_tick", "?")),
		])
		var viewport_facts: Dictionary = fields.get("viewport", {})
		if not viewport_facts.is_empty():
			lines.append("  origin viewport: size=%s stretch=%s canvas=%s" % [
				str(viewport_facts.get("size", "?")),
				str(viewport_facts.get("stretch_transform", "?")),
				str(viewport_facts.get("canvas_transform", "?")),
			])
		var hit: Dictionary = fields.get("hit", {})
		if not hit.is_empty():
			lines.append("  origin hit: has_hit=%s cell=%s dist=%s pos=%s normal=%s collider=%s" % [
				str(hit.get("has_hit", "?")), str(hit.get("cell", "?")),
				str(hit.get("distance", "?")), str(hit.get("position", "?")),
				str(hit.get("normal", "?")), str(hit.get("collider", "?")),
			])
		var candidates: Array = fields.get("candidates", [])
		if not candidates.is_empty():
			var rows: Array[String] = []
			for row: Variant in candidates:
				rows.append(str(row))
			lines.append("  origin candidates: %s" % " | ".join(rows))
		if fields.has("preview_commit_delta_px"):
			lines.append("  origin parity: preview->commit=%s px registry_delta=%s" % [
				str(fields.get("preview_commit_delta_px", "?")), str(fields.get("registry_delta", "?"))])
		var decision: Dictionary = fields.get("pick_decision", {})
		if not decision.is_empty():
			lines.append("  origin pick decision: %s winner=%s kind=%s rank=%s margin=%s hit=%s entry=%s behind=%s volume=%s evidence=%s mesh=%s" % [
				str(decision.get("decision", "?")), str(decision.get("winner_record_id", "?")),
				str(decision.get("winner_kind", "?")), str(decision.get("winner_rank", "?")),
				str(decision.get("pick_margin", "?")), str(decision.get("winner_hit_distance", "?")),
				str(decision.get("winner_entry_distance", "?")), str(decision.get("behind", [])),
				str(decision.get("winner_pick_volume", "?")), str(decision.get("winner_evidence", "?")),
				str(decision.get("winner_mesh_bounds", "?")),
			])
			lines.append("  origin pick broad->narrow: %s" % str(decision.get("broad_phase", "?")))
		var seat: Dictionary = fields.get("seat", {})
		if not seat.is_empty():
			var rounding: Dictionary = seat.get("rounding", {})
			var seat_entry: Dictionary = seat.get("entry", {})
			lines.append("  origin seat: rounding=%s hit_local=%s cell=%s center=%s rule=%s" % [
				str(rounding.get("state", "?")), str(rounding.get("hit_local", "?")),
				str(rounding.get("cell", "?")), str(rounding.get("emitted_center", "?")),
				str(rounding.get("rule", "?")),
			])
			lines.append("  origin entry: %s mode=%s footprint=%s mount_height=%s pivot=%s" % [
				str(seat_entry.get("state", "?")), str(seat_entry.get("snap_mode", "?")),
				str(seat_entry.get("footprint_3d", "?")),
				str(seat_entry.get("mount_height", "?")), str(seat_entry.get("pivot", "?")),
			])
		lines.append("  origin pick: ray=%s/%s mask=%s tier=%s collider=%s candidates=%s grid=%s cell=%s rounding=%s" % [
			str(fields.get("ray_origin", "?")), str(fields.get("ray_dir", "?")),
			str(fields.get("collision_mask", "?")), str(fields.get("tier", "?")),
			str(fields.get("collider", "?")), str(fields.get("candidates", "?")),
			str(fields.get("grid_transform", "?")), str(fields.get("cell_size", "?")),
			str(fields.get("rounding_note", "?")),
		])
		lines.append("  origin commit: preview=%s/%s committed=%s/%s id=%s displacement=%s screen_delta=%s tolerance=%s removed=%s registry_delta=%s" % [
			str(fields.get("preview_cell", "?")), str(fields.get("preview_transform", "?")),
			str(fields.get("committed_cell", "?")), str(fields.get("committed_transform", "?")),
			str(fields.get("committed_instance_id", "?")), str(fields.get("per_axis_displacement", "?")),
			str(fields.get("screen_delta_px", "?")), str(fields.get("tolerance_note", "?")),
			str(fields.get("removed_instance_id", "?")), str(fields.get("registry_delta", "?")),
		])
		for gap: Variant in origin.get("missing", []):
			lines.append("  origin unavailable: %s" % str(gap))
	var explain: Dictionary = p_evidence.get("explain", {})
	if explain.is_empty():
		lines.append("  explain: (no dispatch)")
	else:
		lines.append("  explain: %s" % str(explain.get("human", "")))
		lines.append("  reason=%s guidance=%s next=%s attempt=%s" % [
			str(explain.get("reason", "")),
			str(explain.get("guidance", "")),
			str(explain.get("next_step", "")),
			str(explain.get("attempt_id", "")),
		])
	var diagnostics: Dictionary = p_evidence.get("diagnostics", {})
	if not diagnostics.is_empty():
		lines.append("  diagnostics: %d recorded" % int(diagnostics.get("count", 0)))
		for record: Dictionary in diagnostics.get("tail", []):
			lines.append("    - %s/%s %s" % [
				str(record.get("detail", "")),
				str(record.get("kind", "")),
				str(record.get("reason", "")),
			])
	var missing: Array = p_evidence.get("missing", [])
	for item: Variant in missing:
		lines.append("  unavailable: %s" % str(item))
	return "\n".join(lines)


## The gesture envelope for this failure, from the most authoritative source
## that actually observed it: the caller when it drove the gesture itself, else
## the host's correlated attempt trace (captured before dispatch and joined to
## the result), else the live state as it stands at capture time. The `source`
## field says which, so a partial block is never mistaken for the real one.
static func _source_origin(
	p_context: Dictionary,
	p_host: GridPlacementHost,
	p_session: PlacementSession,
) -> Dictionary:
	var expected := str(p_context.get("expected_attempt_id", ""))
	var raw: Variant = p_context.get("origin", {})
	var source := "caller"
	if not (raw is Dictionary) or (raw as Dictionary).is_empty():
		raw = {}
		source = "none"
		var trace := p_host.get_last_attempt_trace() if p_host != null else {}
		var trace_id := str(trace.get("attempt_id", ""))
		# A recorded trace is only this failure's envelope when it names the same
		# attempt; otherwise it describes the previous action and would mislead.
		if expected.is_empty() or trace_id == expected:
			var trace_origin: Variant = trace.get("origin", {})
			if trace_origin is Dictionary and not (trace_origin as Dictionary).is_empty():
				raw = trace_origin
				source = "host_attempt_trace"
		if source == "none" and p_host != null:
			raw = PlacementAttemptTrace.origin_before(p_host, p_session)
			source = "live_state" if not (raw as Dictionary).is_empty() else "none"
	var block := _origin_block(raw)
	block["source"] = source
	return block


## One caller label, falling back to the shard runner's environment so a
## failure artifact can always be matched to the run that produced it.
## The caller's gesture envelope: what the original input observed, copied
## key by key from the fixed allow-lists above. A non-dict or empty envelope
## reads UNAVAILABLE; a partial one keeps its fields and names every gap.
static func _origin_block(p_raw: Variant) -> Dictionary:
	var block := {"state": "UNAVAILABLE", "fields": {}, "missing": []}
	if not (p_raw is Dictionary):
		return block
	var source := p_raw as Dictionary
	var fields := {}
	var missing: Array = []
	for key: String in ORIGIN_INPUT_KEYS + ORIGIN_PICK_KEYS + ORIGIN_COMMIT_KEYS:
		if source.has(key):
			fields[key] = source[key]
		else:
			missing.append(key)
	if fields.is_empty():
		return block
	block["state"] = "AVAILABLE"
	block["fields"] = fields
	block["missing"] = missing
	return block


static func _label_or_environment(p_context: Dictionary, p_key: String, p_env: String) -> String:
	var from_context := str(p_context.get(p_key, ""))
	if not from_context.is_empty():
		return from_context
	return OS.get_environment(p_env)


## Finds the actual 2D hover cast under the session's bound positioner.
## The tree is the runtime owner of the cast; no parallel physics probe is built.
static func _find_targeting_cast(p_session: PlacementSession) -> TargetingShapeCast2D:
	if p_session == null:
		return null
	var targeting := p_session.get_targeting_state()
	if targeting == null or targeting.positioner == null:
		return null
	if not is_instance_valid(targeting.positioner):
		return null
	for candidate: Node in targeting.positioner.find_children("*", "ShapeCast2D", true, false):
		if candidate is TargetingShapeCast2D:
			return candidate as TargetingShapeCast2D
	return null


static func _bounded_issue_summary(p_issues: Array[String]) -> Dictionary:
	var items: Array[String] = []
	var item_count := mini(RECORD_TAIL, p_issues.size())
	var omitted := p_issues.size() - item_count
	var text_truncated := false
	for index: int in range(item_count):
		var issue: String = p_issues[index]
		if issue.length() > 180:
			text_truncated = true
			issue = issue.left(177) + "..."
		items.append(issue)
	return {
		"count": p_issues.size(),
		"items": items,
		"omitted": omitted,
		"text_truncated": text_truncated,
		"truncated": omitted > 0 or text_truncated,
	}


static func _tail(p_records: Array) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var start := maxi(0, p_records.size() - RECORD_TAIL)
	for index: int in range(start, p_records.size()):
		var record: Variant = p_records[index]
		if record is Dictionary:
			out.append((record as Dictionary).duplicate(true))
	return out


static func _mode_name(p_mode: int) -> String:
	var found: Variant = PlacementEnums.Mode.find_key(p_mode)
	return str(found) if found != null else str(p_mode)
