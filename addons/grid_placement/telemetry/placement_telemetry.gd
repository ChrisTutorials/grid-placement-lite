## Read-only telemetry surface for placement/manipulation state.
##
## Centralizes "how do I read placement state for a test assertion?" into one
## place so tests and diagnostics do not reach into private fields or
## re-derive map math. Each reader returns an immutable snapshot struct; tests
## assert against the snapshot fields.
##
## The readers are null-safe: pass whatever you have (session and/or host) and
## the snapshot fields default to "empty" values when the underlying state is
## missing — so a test can distinguish "no manipulation active" from "rotation
## is zero" by checking [member ManipulationSnapshot.is_active].
##
## Usage:
## [codeblock]
## var snap := PlacementTelemetry.read_manipulation(session)
## assert_int(snap.cardinal).is_equal(PlacementGridRotationUtils.CardinalDirection.EAST)
##
## var action := PlacementTelemetry.read_placement_action(session)
## assert_bool(action.last_report_success).is_true()
## [/codeblock]
##
## Regressions in placement state used to slip through because tests could not
## easily observe it. This class closes that gap.
class_name PlacementTelemetry
extends RefCounted

## Detail controls evidence production independently from PlacementLogger severity.
## SUMMARY is the default useful terminal signal; TRACE remains opt-in.
enum Detail { SUMMARY, DECISION, SPATIAL, TRACE }

const DETAIL_NAMES: Array[String] = ["SUMMARY", "DECISION", "SPATIAL", "TRACE"]


class DetailPolicy:
	extends RefCounted

	var level: Detail = Detail.SUMMARY

	func _init(p_level: Detail = Detail.SUMMARY) -> void:
		level = p_level

	func allows(p_detail: Detail) -> bool:
		return p_detail <= level

	func set_from_debug_settings(p_settings: PlacementDebugSettings) -> void:
		if p_settings == null:
			level = Detail.SUMMARY
			return
		level = clampi(p_settings.telemetry_detail, Detail.SUMMARY, Detail.TRACE) as Detail

	func set_level(p_level: Detail) -> void:
		level = clampi(p_level, Detail.SUMMARY, Detail.TRACE) as Detail



class Recorder:
	extends RefCounted

	const MAX_RECORDS: int = 128

	var policy: DetailPolicy
	var _records: Array[Dictionary] = []
	var _last_preview_signature: String = ""
	var _dropped_filtered: int = 0
	var _evicted: int = 0

	func _init(p_policy: DetailPolicy = null) -> void:
		policy = p_policy if p_policy != null else DetailPolicy.new(Detail.SPATIAL)

	## Records one structured diagnostic envelope when the selected detail allows it.
	## Records are bounded so long-running sessions cannot grow diagnostic memory
	## without limit.
	func record(p_detail: Detail, p_kind: StringName, p_evidence: Dictionary) -> bool:
		if policy == null or not policy.allows(p_detail):
			# Silent here means "the level was too low", not "nothing happened".
			_dropped_filtered += 1
			return false
		var normalized := PlacementTelemetry._normalize(p_evidence) as Dictionary
		var envelope := {
			"schema_version": PlacementLifecycleResult.SCHEMA_VERSION,
			"detail": PlacementTelemetry._detail_name(p_detail),
			"kind": String(p_kind),
			"evidence": normalized,
		}
		# Keep common evidence fields at the envelope root for quick inspection;
		# the nested copy remains the lossless structured payload.
		for key: String in normalized:
			envelope[key] = normalized[key]
		_records.append(envelope)
		while _records.size() > MAX_RECORDS:
			_records.pop_front()
			_evicted += 1
		return true

	## Records preview evidence only when target/validity/transform evidence changes.
	## Unchanged pointer frames are deliberately discarded.
	func record_preview(p_evidence: Dictionary) -> bool:
		return _record_deduplicated(Detail.SPATIAL, &"preview", p_evidence, true)

	func record_decision(p_evidence: Dictionary) -> bool:
		return _record_deduplicated(Detail.DECISION, &"decision", p_evidence, false)

	func _record_deduplicated(
		p_detail: Detail,
		p_kind: StringName,
		p_evidence: Dictionary,
		p_preview: bool,
	) -> bool:
		var normalized := PlacementTelemetry._normalize(p_evidence) as Dictionary
		var signature := JSON.stringify(normalized)
		if p_preview and signature == _last_preview_signature:
			return false
		var recorded := record(p_detail, p_kind, normalized)
		# Only a recorded frame is "seen". Remembering a signature the policy
		# filtered out would swallow the first now-eligible preview after the
		# level is raised, with the pointer unchanged.
		if p_preview and recorded:
			_last_preview_signature = signature
		return recorded

	func record_dispatch(p_dispatch: HostDispatchResult) -> bool:
		return record(Detail.SUMMARY, &"dispatch", PlacementTelemetry.snapshot_dispatch(p_dispatch))

	func preview_count() -> int:
		var count := 0
		for item: Dictionary in _records:
			if item.get("kind", "") == "preview":
				count += 1
		return count

	## Records the detail policy refused since [method clear]. Non-zero on a
	## debug session means the level was too low for what the caller asked to
	## record — the frames were not absent, they were not collected.
	func dropped_count() -> int:
		return _dropped_filtered

	## Records the bounded ring discarded since [method clear]. Non-zero means
	## old context is gone: the oldest evidence is no longer in [method records].
	func evicted_count() -> int:
		return _evicted

	## Collection health in one place, so a failure report can say "evidence was
	## dropped" instead of leaving a gap the reader cannot see.
	func stats() -> Dictionary:
		return {
			"records": _records.size(),
			"capacity": MAX_RECORDS,
			"dropped": _dropped_filtered,
			"evicted": _evicted,
			"detail": PlacementTelemetry._detail_name(policy.level) if policy != null else "NONE",
		}

	func records() -> Array[Dictionary]:
		return _records.duplicate(true)

	func latest() -> Dictionary:
		return {} if _records.is_empty() else _records.back().duplicate(true)

	func latest_json() -> String:
		return JSON.stringify(latest())

	func clear() -> void:
		_records.clear()
		_last_preview_signature = ""
		_dropped_filtered = 0
		_evicted = 0


## Converts preview state plus caller-provided spatial evidence into one
## correlation-ready diagnostic envelope. This does not validate or mutate
## placement state; it only records what the caller observed.
static func snapshot_preview(
	p_session: PlacementSession,
	p_host: GridPlacementHost,
	p_evidence: Dictionary,
) -> Dictionary:
	# Typed read: the wire keys live in [PlacementPreviewEvidence] so a field
	# rename fails to parse instead of silently reading a default.
	var evidence := PlacementPreviewEvidence.from_dictionary(p_evidence)
	var snapshot := {
		"schema_version": PlacementLifecycleResult.SCHEMA_VERSION,
		"kind": "preview",
		"detail": "SPATIAL",
		"operation": "preview",
		"definition_key": evidence.definition_key,
		"dimension": String(evidence.dimension),
		"coordinate_mode": String(evidence.coordinate_mode),
		"mount_mode": String(evidence.mount_mode),
		"target": evidence.target,
		"resolved": evidence.resolved,
		"valid": evidence.valid,
		"attempt_id": String(evidence.attempt_id),
		"placed_instance_id": String(evidence.placed_instance_id),
		"reason": String(evidence.reason),
		"occupancy": evidence.occupancy,
		"provider": String(evidence.provider),
		"socket": String(evidence.socket),
		"fallback_reason": String(evidence.fallback_reason),
		"replace_alignment": String(evidence.replace_alignment),
		"replaced": evidence.replaced,
		"semantic": "NOT_EVALUATED",
		"spatial": "NOT_EVALUATED",
		"visual": "NOT_EVALUATED",
		"interaction": "NOT_EVALUATED",
		"correlation": {},
	}
	if p_host != null:
		snapshot["correlation"] = {
			"world_id": str(p_host.get_placement_world_id()),
			"session_id": str(p_host.get_placement_session_id(p_session)),
			"scenario": evidence.scenario,
			"checkpoint": evidence.checkpoint,
			"attempt_id": String(evidence.attempt_id),
		}
	return _normalize(snapshot) as Dictionary


## Converts a canonical dispatch result into a stable, JSON-safe summary.
## The snapshot is read-only data for logs/probes; it never changes placement.
static func snapshot_decision(
	p_session: PlacementSession,
	p_host: GridPlacementHost,
	p_evidence: Dictionary,
) -> Dictionary:
	var snapshot := snapshot_preview(p_session, p_host, p_evidence)
	snapshot["kind"] = "decision"
	snapshot["detail"] = "DECISION"
	snapshot["operation"] = "validate"
	snapshot["issues"] = p_evidence.get("issues", [])
	snapshot["conflict_owner"] = p_evidence.get("conflict_owner", "")
	snapshot["provider"] = p_evidence.get("provider", "")
	snapshot["socket"] = p_evidence.get("socket", "")
	return _normalize(snapshot) as Dictionary


## Converts a canonical dispatch result into a stable, JSON-safe summary.
## The snapshot is read-only data for logs/probes; it never changes placement.
static func snapshot_dispatch(p_dispatch: HostDispatchResult) -> Dictionary:
	var empty := {
		"schema_version": PlacementLifecycleResult.SCHEMA_VERSION,
		"outcome": "none",
		"reason": "none",
		"attempt_id": "",
		"reservation_id": "",
		"placed_instance_id": "",
		"world_id": "",
		"session_id": "",
		"definition_key": "",
		"dimension": "",
		"coordinate_mode": "",
		"mount_mode": "",
		"coordinates": null,
		"footprint": null,
		"orientation": null,
		"yaw": 0.0,
		"terminalization_count": 0,
		"terminalization_violation": false,
		"correlation": {},
		"transition_evidence": {},
		"diagnostics": {},
		"semantic": "NOT_EVALUATED",
		"dispatch_state": "NO_RESULT",
		"no_dispatch_reason": "none",
		"is_empty": false,
		"spatial": "NOT_EVALUATED",
		"visual": "NOT_EVALUATED",
		"interaction": "NOT_EVALUATED",
		"first_failure_layer": "",
	}
	if p_dispatch == null:
		return empty
	if p_dispatch.is_empty:
		empty["dispatch_state"] = "NO_DISPATCH"
		empty["no_dispatch_reason"] = HostDispatchResult.no_dispatch_reason_name(
			p_dispatch.no_dispatch_reason
		)
		empty["is_empty"] = true
		return empty
	if p_dispatch.get_lifecycle_result() == null:
		empty["dispatch_state"] = "RESULT_WITHOUT_LIFECYCLE"
		return empty
	var result := p_dispatch.get_lifecycle_result()
	var data := result.to_dict()
	var correlation: Dictionary = result.correlation_context.duplicate(true)
	correlation["plugin_attempt_id"] = String(result.attempt_id)
	correlation["placed_instance_id"] = String(result.placed_instance_id)
	correlation["world_id"] = String(result.world_id)
	correlation["session_id"] = String(result.session_id)
	data["correlation"] = correlation
	data.erase("correlation_context")
	data["dispatch_state"] = "DISPATCHED"
	data["is_empty"] = false
	data["semantic"] = "PASS" if result.is_successful() and not result.terminalization_violation else "FAIL"
	if data["semantic"] == "FAIL":
		data["first_failure_layer"] = "semantic"
	return _normalize(data) as Dictionary


static func _detail_name(p_detail: Detail) -> String:
	return DETAIL_NAMES[p_detail]


static func _normalize(p_value: Variant) -> Variant:
	if p_value is Dictionary:
		var source := p_value as Dictionary
		var keys: Array = source.keys()
		keys.sort_custom(func(a: Variant, b: Variant) -> bool: return str(a) < str(b))
		var result := {}
		for key: Variant in keys:
			result[str(key)] = _normalize(source[key])
		return result
	if p_value is Array:
		var result: Array = []
		for item: Variant in p_value:
			result.append(_normalize(item))
		return result
	if p_value is StringName:
		return String(p_value)
	if p_value is Vector2 or p_value is Vector2i or p_value is Vector3 \
		or p_value is Vector3i or p_value is Basis or p_value is AABB \
		or p_value is Rect2 or p_value is Rect2i or p_value is Transform2D \
		or p_value is Transform3D:
		return var_to_str(p_value)
	return p_value


## Snapshot of the active manipulation transform (rotation, flip, target).
## Read via [method read_manipulation].
class ManipulationSnapshot:
	extends RefCounted
	## True when a [ManipulationParent] is wired and a target is under manipulation.
	var is_active: bool = false
	## Logical rotation in degrees (sprite-swap aware). 0.0 when inactive.
	var rotation_degrees: float = 0.0
	## Nearest cardinal facing derived from [member rotation_degrees].
	var cardinal: PlacementGridRotationUtils.CardinalDirection = PlacementGridRotationUtils.CardinalDirection.NORTH
	## Horizontal mirror state (negative scale.x).
	var flipped_horizontally: bool = false
	## Vertical mirror state (negative scale.y).
	var flipped_vertically: bool = false
	## The root node being manipulated, or null.
	var active_target: Node = null

	## JSON-safe value summary for whole-snapshot assertions. Node references
	## are reduced to presence flags so the result survives JSON.stringify.
	func to_dictionary() -> Dictionary:
		return PlacementTelemetry._normalize({
			"is_active": is_active,
			"rotation_degrees": rotation_degrees,
			"cardinal": int(cardinal),
			"flipped_horizontally": flipped_horizontally,
			"flipped_vertically": flipped_vertically,
			"has_active_target": active_target != null and is_instance_valid(active_target),
		}) as Dictionary


## Snapshot of placement/build state for the current selection + last action.
## Read via [method read_placement_action].
class PlacementActionSnapshot:
	extends RefCounted
	## Current placement mode (OFF/INFO/MOVE/DEMOLISH/PLACE).
	var mode: PlacementEnums.Mode = PlacementEnums.Mode.OFF
	## True when a scene_entry is selected for building.
	var has_entry: bool = false
	## The selected scene_entry's id, or an empty StringName.
	var selected_entry_id: StringName = &""
	## True when a terrain is selected for painting.
	var has_terrain: bool = false
	## The selected terrain's name, or an empty StringName.
	var selected_terrain_name: StringName = &""
	## True when a placement preview instance currently exists.
	var has_preview: bool = false
	## The last host dispatch result, or null when no action has dispatched.
	## This is the canonical "what just happened" surface — same object the
	## host tests assert against via [method GridPlacementHost.get_last_dispatch_result].
	var last_dispatch: HostDispatchResult = null
	## Convenience: True when [member last_dispatch] exists and reports success.
	var last_action_success: bool = false
	## Convenience: issues from [member last_dispatch], empty when no dispatch.
	var last_action_issues: Array[String] = []

	## JSON-safe value summary for whole-snapshot assertions. The dispatch
	## object is reduced to presence/success flags; assert the canonical
	## object itself via [method GridPlacementHost.get_last_dispatch_result].
	func to_dictionary() -> Dictionary:
		return PlacementTelemetry._normalize({
			"mode": int(mode),
			"has_entry": has_entry,
			"selected_entry_id": selected_entry_id,
			"has_terrain": has_terrain,
			"selected_terrain_name": selected_terrain_name,
			"has_preview": has_preview,
			"has_last_dispatch": last_dispatch != null,
			"last_action_success": last_action_success,
			"last_action_issues": last_action_issues,
		}) as Dictionary


## Snapshot of targeting/positioner state (current cell, map, manual targeting).
## Read via [method read_targeting].
class TargetingSnapshot:
	extends RefCounted
	## Current placement mode.
	var mode: PlacementEnums.Mode = PlacementEnums.Mode.OFF
	## The 2D cell under the positioner, or [constant Vector2i.ZERO] when unresolved.
	var positioner_cell: Vector2i = Vector2i.ZERO
	## The 3D cell under the positioner, or [constant Vector3i.ZERO] when unresolved.
	var positioner_cell_3d: Vector3i = Vector3i.ZERO
	## True when a 2D target map is wired.
	var has_target_map: bool = false
	## Name of the layer the next terrain paint lands on. Routing is sticky
	## (TerrainLayerRouting falls back to the current map), so "painted somewhere
	## else" is the common surprise: the name here is the answer, without a scan
	## of every TileMapLayer in the scene.
	var target_map_name: StringName = &""
	## True when a 3D target map is wired. Lets tests distinguish "3D
	## unwired" from "wired but resolving ZERO" without touching state.
	var has_target_map_3d: bool = false
	## True when the session has a live 3D positioner.
	var has_positioner_3d: bool = false
	## True when the host owns a 3D GRID placement service.
	var has_preview_service_3d: bool = false
	## True when that service's bound session is the one read here. Another
	## player's parked preview is not this session's state, so the preview
	## fields below stay at their defaults instead of reporting it.
	var preview_bound_3d: bool = false
	## True when the bound session's 3D preview ghost exists and is visible.
	var preview_ghost_visible_3d: bool = false
	## Cell the 3D preview is posed on, or [constant GridCellRaycaster3D.MISS].
	var preview_cell_3d: Vector3i = Vector3i.ZERO
	## Validity of the last 3D preview pose.
	var preview_valid_3d: bool = false
	## True while a consumer's clear is holding the hover tick off a cell.
	var preview_hold_active_3d: bool = false
	## The held cell, or [constant GridCellRaycaster3D.MISS]. This is the answer
	## to "why is there no ghost": the consumer asked for none here.
	var preview_cleared_cell_3d: Vector3i = Vector3i.ZERO
	## True when this call requested detailed 3D pick evidence.
	var pick_evidence_3d_requested: bool = false
	## True when a requested cached 3D pick snapshot was captured.
	var has_pick_evidence_3d: bool = false
	## Cached 3D pick evidence from GridPositioner3D; no second ray is cast.
	var pick_evidence_3d: Dictionary = {}
	## The 3D node the targeting state points at, or null.
	var target_3d: Node3D = null
	## True after the 3D positioner publishes an actual mouse ray.
	var has_live_pick_ray_3d: bool = false
	## True when the latest 3D click explicitly missed the grid.
	var last_click_missed_3d: bool = false
	## True while a build preview / move copy is driving manual targeting.
	var is_manual_targeting: bool = false
	## The node the targeting state points at right now (hover target, preview, or
	## move copy). Read it here instead of reaching into the session's state.
	var target: Node2D = null
	## True when a shape cast was passed to [method read_targeting]; without one the
	## hover fields below stay at their defaults and cannot be read as "nothing seen".
	var cast_provided: bool = false
	## True while the hover cast itself is enabled.
	var cast_enabled: bool = false
	## True when the passed cast carries a shape to query with. A shapeless
	## cast reports zero collisions forever, which reads exactly like empty
	## ground unless it is named.
	var cast_has_shape: bool = false
	## True when the hover cast's own collision cache holds a read. False means
	## the hover fields came from a live query of a cast that has not run its
	## physics update yet: off the physics thread that cast resolves nothing,
	## so "sees nothing" is not the same claim.
	var cast_cache_populated: bool = false
	## Where the hover cast actually is — the positioner drives it every physics
	## frame, so a position assigned by a caller does not stick.
	var cast_position: Vector2 = Vector2.ZERO
	## How many colliders the hover cast's last update reported.
	var hover_collision_count: int = 0
	## The first collider the hover cast reported, or null.
	var hover_collider: Node = null
	## Brush shape the next paint or drag will use, as the host reports it.
	## -1 when no host was passed, so "unread" never looks like SINGLE.
	var brush_shape: int = -1
	var _cast_cache_stale: bool = false
	var _cast_cache_position: Vector2 = Vector2.ZERO

	## Why the hover path has no target, in the order it gives up. Empty when the
	## path is healthy. One string, so a log or a test does not have to re-derive
	## the answer from five fields.
	func hover_blocker() -> StringName:
		if is_manual_targeting:
			return &"manual target lock"
		if not cast_provided:
			return &"no cast passed to read_targeting"
		if not cast_enabled:
			return &"cast disabled"
		if not cast_has_shape:
			return &"cast has no shape"
		if _cast_cache_stale:
			return &"cast cache stale"
		if hover_collision_count == 0:
			return &"cast sees nothing at its own position"
		return &""

	## JSON-safe value summary for whole-snapshot assertions.
	func to_dictionary() -> Dictionary:
		return PlacementTelemetry._normalize({
			"mode": int(mode),
			"positioner_cell": positioner_cell,
			"positioner_cell_3d": positioner_cell_3d,
			"has_target_map": has_target_map,
			"target_map_name": target_map_name,
			"brush_shape": brush_shape,
			"has_target_map_3d": has_target_map_3d,
			"has_positioner_3d": has_positioner_3d,
			"has_preview_service_3d": has_preview_service_3d,
			"preview_bound_3d": preview_bound_3d,
			"preview_ghost_visible_3d": preview_ghost_visible_3d,
			"preview_cell_3d": preview_cell_3d,
			"preview_valid_3d": preview_valid_3d,
			"preview_hold_active_3d": preview_hold_active_3d,
			"preview_cleared_cell_3d": preview_cleared_cell_3d,
			"pick_evidence_3d_requested": pick_evidence_3d_requested,
			"has_pick_evidence_3d": has_pick_evidence_3d,
			"pick_evidence_3d": pick_evidence_3d,
			"has_live_pick_ray_3d": has_live_pick_ray_3d,
			"last_click_missed_3d": last_click_missed_3d,
			"is_manual_targeting": is_manual_targeting,
			"target": target.name if target != null else "",
			"target_3d": target_3d.name if target_3d != null and is_instance_valid(target_3d) else "",
			"cast_provided": cast_provided,
			"cast_enabled": cast_enabled,
			"cast_has_shape": cast_has_shape,
			"cast_cache_populated": cast_cache_populated,
			"cast_position": cast_position,
			"cast_cache_position": _cast_cache_position,
			"cast_cache_stale": _cast_cache_stale,
			"hover_collision_count": hover_collision_count,
			"hover_collider": hover_collider.name if hover_collider != null else "",
			"hover_blocker": String(hover_blocker()),
		}) as Dictionary


## Reads manipulation transform state from a session. Pass the host only if you
## also want the host-resolved cell (not used here, but kept for symmetry).
static func read_manipulation(p_session: PlacementSession, p_host: GridPlacementHost = null) -> ManipulationSnapshot:
	var snap := ManipulationSnapshot.new()
	if p_session == null or p_session.states == null:
		return snap
	var manip := p_session.get_manipulation_state()
	if manip == null or not manip.has_manipulation_parent():
		return snap
	var parent: ManipulationParent = manip.parent
	if parent == null or not is_instance_valid(parent):
		return snap
	snap.is_active = manip.active_target_node != null
	snap.rotation_degrees = parent.get_logical_rotation_degrees()
	snap.cardinal = parent.get_cardinal()
	snap.flipped_horizontally = parent.is_flipped_horizontally()
	snap.flipped_vertically = parent.is_flipped_vertically()
	snap.active_target = manip.active_target_node
	return snap


## Reads placement/build state from a session: current selection, preview, and
## the last host dispatch result (via [method GridPlacementHost.get_last_dispatch_result]
## when a host is wired).
static func read_placement_action(p_session: PlacementSession, p_host: GridPlacementHost = null) -> PlacementActionSnapshot:
	var snap := PlacementActionSnapshot.new()
	if p_session == null:
		return snap
	snap.mode = _read_mode(p_session)
	snap.has_entry = p_session.selected_entry != null
	if snap.has_entry:
		snap.selected_entry_id = p_session.selected_entry.id
	snap.has_terrain = p_session.selected_terrain_name != &"" and p_session.selected_terrain_name != null
	snap.selected_terrain_name = p_session.selected_terrain_name if snap.has_terrain else &""
	snap.has_preview = _read_has_preview(p_session)
	if p_host != null:
		var last_dispatch := p_host.get_last_dispatch_result()
		if last_dispatch != null and not last_dispatch.is_empty:
			snap.last_dispatch = last_dispatch
			snap.last_action_success = last_dispatch.is_successful
			snap.last_action_issues = last_dispatch.get_issues()
	return snap


## Reads targeting/positioner state. The positioner cell requires the host's
## resolver; pass it for a real cell, otherwise [member TargetingSnapshot.positioner_cell] stays ZERO.
## Pass the hover shape cast to also report what it sees and where it actually
## is — the positioner moves it every physics frame, so its position is the
## answer to "why is there no target" more often than the colliders are.
## Set [param p_include_pick_evidence_3d] only when a detailed failure snapshot
## needs the 3D positioner's cached ray, hit, camera, and rule context.
static func read_targeting(
	p_session: PlacementSession,
	p_host: GridPlacementHost = null,
	p_cast: ShapeCast2D = null,
	p_include_pick_evidence_3d: bool = false,
) -> TargetingSnapshot:
	var snap := TargetingSnapshot.new()
	snap.pick_evidence_3d_requested = p_include_pick_evidence_3d
	if p_session == null or p_session.states == null:
		return snap
	snap.mode = _read_mode(p_session)
	var targeting := p_session.get_targeting_state()
	if targeting != null:
		snap.has_target_map = targeting.target_map != null and is_instance_valid(targeting.target_map)
		if snap.has_target_map:
			snap.target_map_name = targeting.target_map.name
		snap.has_target_map_3d = targeting.target_map_3d != null and is_instance_valid(targeting.target_map_3d)
		snap.is_manual_targeting = targeting.is_manual_targeting_active
		snap.has_live_pick_ray_3d = targeting.has_live_pick_ray_3d
		snap.last_click_missed_3d = targeting.last_click_missed_3d
		snap.target = targeting.target
		snap.target_3d = targeting.target_3d
		var positioner_3d := targeting.positioner_3d
		if positioner_3d != null and is_instance_valid(positioner_3d):
			snap.has_positioner_3d = true
			if p_include_pick_evidence_3d and positioner_3d is GridPositioner3D:
				# Detailed context is collected only on request. This reads the
				# positioner's cached pick and does not issue another ray/query.
				snap.pick_evidence_3d = (positioner_3d as GridPositioner3D).get_pick_observability()
				snap.has_pick_evidence_3d = true
	if p_host != null:
		snap.positioner_cell = p_host.get_positioner_cell()
		snap.positioner_cell_3d = p_host.get_positioner_cell_3d()
		snap.brush_shape = p_host.get_brush_shape_for_session(p_session)
		# Read the bound preview slot only. get_object_placement_service_3d_for_session
		# activates the session, and a diagnostic read must not change which
		# player's preview the next frame ticks.
		var service_3d := p_host.get_object_placement_service_3d()
		if service_3d != null:
			snap.has_preview_service_3d = true
			snap.preview_bound_3d = service_3d.get_session_id() \
				== p_host.get_placement_session_id(p_session)
			if snap.preview_bound_3d:
				var ghost := service_3d.get_preview_ghost()
				snap.preview_ghost_visible_3d = ghost != null and ghost.visible
				snap.preview_cell_3d = service_3d.get_preview_cell()
				snap.preview_valid_3d = service_3d.is_preview_valid()
				var cleared := service_3d.get_preview_cleared_cell()
				snap.preview_hold_active_3d = cleared != GridCellRaycaster3D.MISS
				snap.preview_cleared_cell_3d = cleared
	if p_cast != null and is_instance_valid(p_cast):
		snap.cast_provided = true
		snap.cast_enabled = p_cast.enabled
		snap.cast_has_shape = p_cast.shape != null
		snap.cast_position = p_cast.global_position
		if p_cast is PlacementCachedShapeCast2D:
			var cached_cast := p_cast as PlacementCachedShapeCast2D
			# A cast that never ran its own physics update has no cache to
			# report: its empty, stale-by-default cache would read as "sees
			# nothing". Report the live cast until a cache exists.
			snap._cast_cache_position = snap.cast_position
			snap.hover_collision_count = p_cast.get_collision_count()
			if snap.hover_collision_count > 0:
				snap.hover_collider = _live_collider(p_cast.get_collider(0))
			if cached_cast.is_cache_populated():
				snap.cast_cache_populated = true
				# Position and staleness first, from the non-refreshing view:
				# reading either after the colliders could describe a cache the
				# read itself just refreshed, which is not the hover the player saw.
				snap._cast_cache_position = cached_cast.cached_global_transform.origin
				snap._cast_cache_stale = cached_cast.is_cache_stale()
				var cached_colliders := cached_cast.cached_colliders_snapshot
				snap.hover_collision_count = cached_colliders.size()
				snap.hover_collider = _live_collider(
					cached_colliders[0] if not cached_colliders.is_empty() else null)
		else:
			snap._cast_cache_position = snap.cast_position
			snap.hover_collision_count = p_cast.get_collision_count()
			if snap.hover_collision_count > 0:
				snap.hover_collider = _live_collider(p_cast.get_collider(0))
	return snap


## A cast that hit something the frame before can still name it after the node
## was freed. Assigning that to the snapshot is a script error, and it lands in
## the failure-evidence path -- the one place that must not throw, because a
## throwing capture turns one failed assertion into Nil snapshots and no
## evidence. Report no collider instead; the count stays as the cast reported it.
static func _live_collider(p_collider: Object) -> Object:
	return p_collider if is_instance_valid(p_collider) else null


static func _read_mode(p_session: PlacementSession) -> PlacementEnums.Mode:
	if p_session == null or p_session.states == null:
		return PlacementEnums.Mode.OFF
	var mode_state := p_session.get_mode_state()
	if mode_state == null:
		return PlacementEnums.Mode.OFF
	return mode_state.current


static func _read_has_preview(p_session: PlacementSession) -> bool:
	if p_session.states != null and p_session.states.building != null:
		return is_instance_valid(p_session.states.building.preview)
	return false