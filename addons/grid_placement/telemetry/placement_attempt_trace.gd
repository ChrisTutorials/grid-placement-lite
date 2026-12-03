## One correlated placement attempt: what the player's input aimed at, what the
## preview showed, and what the dispatch actually committed or removed.
##
## The plugin already records each of those in its own surface — the positioner
## keeps the live pick, the session keeps the preview, the lifecycle result
## carries the outcome. What was missing is the join: a failure block could only
## show the pick, and a successful run showed the outcome with no memory of the
## input that produced it. This class builds that one bounded record from those
## surfaces, keyed by the attempt id the host mints.
##
## Read it through [method GridPlacementHost.get_last_attempt_trace] or, on a
## failure, as the `origin` block of [PlacementFailureEvidence]. It never casts a
## second ray, dispatches anything or invents a value: a field the live surfaces
## do not carry is left out, and [PlacementFailureEvidence] names it missing.
class_name PlacementAttemptTrace
extends RefCounted

## Candidate rows kept per attempt. Enough to show near/far ordering, bounded so
## a crowded level cannot turn one click into a payload.
const MAX_CANDIDATES: int = 5

## What the numbers mean, not just that they exist: preview and commit are the
## same seat, so their projected images must coincide. The original pointer and
## the committed cell center are NOT the same point — a cell snap moves the piece
## off the exact cursor, by up to half a cell.
const TOLERANCE_NOTE := "preview->commit must project to 0 px; input->cell may differ by up to half a cell (cell snap), reported not bounded"

## Distance that counts as "the same pixel" in the preview->commit comparison.
const PARITY_TOLERANCE_PX: float = 0.5

## Internal keys consumed by [method complete] and erased before the record is
## read: the registry size before the action, and the camera that aimed it.
const REGISTRY_SIZE_KEY := "_registry_size_before"
const CAMERA_KEY := "_camera"


## The original input and pick, captured BEFORE the host dispatches. Preview is
## still alive here, which is why the preview fields are read now.
## [param p_delivery_route] names the seam the gesture came through. A click the
## player made and a call a scene script or a test made produce the same
## dispatch, and only the route tells them apart. Empty when nothing observed
## the gesture (a capture taken after the fact), so the block names it missing
## instead of guessing a seam.
static func origin_before(
	p_host: GridPlacementHost,
	p_session: PlacementSession,
	p_delivery_route: String = "",
) -> Dictionary:
	var origin := {
		"frame": Engine.get_process_frames(),
		"physics_tick": Engine.get_physics_frames(),
	}
	if not p_delivery_route.is_empty():
		origin["delivery_route"] = p_delivery_route
	if p_host == null or p_session == null or p_session.states == null:
		return origin
	var targeting := p_session.get_targeting_state()
	if targeting == null:
		return origin
	# The record root this action will act on, so a demolition can be joined to
	# what dispatch removes. Targeting holds it while hovering; a manipulation
	# mode acquires it separately, and that acquired node is what dispatch takes.
	var target := _winner_root(targeting, p_session, p_host)
	_record_target(origin, target)
	var viewport := p_host.get_viewport()
	if viewport != null:
		origin["screen_cursor"] = viewport.get_mouse_position()
		_viewport(origin, viewport)
	var positioner_3d := targeting.positioner_3d
	var is_3d := positioner_3d != null and is_instance_valid(positioner_3d) and positioner_3d is GridPositioner3D
	# The seat the action is aimed at, which a removal has no coordinates for.
	origin["positioner_cell"] = p_host.get_positioner_cell_3d() if is_3d else p_host.get_positioner_cell()
	if is_3d:
		_pick_3d(origin, targeting, positioner_3d as GridPositioner3D, p_host, p_session)
	else:
		_pick_2d(origin, targeting, p_host)
	_preview(origin, p_session, p_host)
	origin[REGISTRY_SIZE_KEY] = _registry_size(p_host, targeting)
	return origin


## The committed or removed side of the same attempt. Called once the dispatch
## result exists; joins the registry record and the lifecycle result into the
## record captured by [method origin_before].
static func complete(
	p_origin: Dictionary,
	p_host: GridPlacementHost,
	p_session: PlacementSession,
	p_result: HostDispatchResult,
) -> Dictionary:
	var trace := {
		"schema_version": PlacementLifecycleResult.SCHEMA_VERSION,
		"kind": "attempt",
		"origin": p_origin.duplicate(true),
		"dispatch": PlacementTelemetry.snapshot_dispatch(p_result),
		"attempt_id": "",
		"parity": "NO_RESULT",
	}
	if p_result == null or p_result.get_lifecycle_result() == null:
		return trace
	var lifecycle := p_result.get_lifecycle_result()
	trace["attempt_id"] = String(lifecycle.attempt_id)
	var camera: Camera3D = p_origin.get(CAMERA_KEY) if p_origin.get(CAMERA_KEY) is Camera3D else null
	var before := int(p_origin.get(REGISTRY_SIZE_KEY, 0))
	(trace["origin"] as Dictionary).erase(REGISTRY_SIZE_KEY)
	(trace["origin"] as Dictionary).erase(CAMERA_KEY)
	var after := _registry_size(p_host, p_session.get_targeting_state() if p_session != null else null)
	(trace["origin"] as Dictionary)["registry_delta"] = after - before
	(trace["origin"] as Dictionary)["committed_cell"] = lifecycle.coordinates
	var instance_id := String(lifecycle.placed_instance_id)
	(trace["origin"] as Dictionary)["committed_instance_id"] = instance_id
	if lifecycle.operation == PlacementLifecycleResult.OP_REMOVE:
		# A removal has no placed instance; its identity is the record it took.
		(trace["origin"] as Dictionary)["removed_instance_id"] = instance_id
	if not (lifecycle.coordinates is Vector2i or lifecycle.coordinates is Vector3i):
		# Not every producer stamps a cell: a 3D commit through the report path
		# and a removal leave it null, and a 2D object commit stamps its
		# transform. The seat all of them acted on is the cell the pointer aimed
		# (checked against the record transform below).
		(trace["origin"] as Dictionary)["committed_cell"] = p_origin.get("positioner_cell")
	var transform := _committed_transform(p_host, lifecycle, instance_id)
	if transform != null:
		(trace["origin"] as Dictionary)["committed_transform"] = transform
		_measure(trace, transform, camera, p_host)
	return trace


## Distinct near-to-far rows for one ray, bounded to [constant MAX_CANDIDATES].
## Empty when the registry has no 3D record on the ray. Typed rows, so the
## decision reads fields instead of string keys; serialization happens once.
static func _candidates(p_host: GridPlacementHost, p_origin: Vector3, p_dir: Vector3) -> Array[PlacementPickCandidate]:
	var rows: Array[PlacementPickCandidate] = []
	if p_host == null or p_origin == Vector3.INF or p_dir.length() < 0.00001:
		return rows
	for candidate: PlacementPickCandidate in p_host.get_placement_world_registry_3d().rank_pick_candidates_3d(
			p_origin, p_dir):
		rows.append(candidate)
		if rows.size() >= MAX_CANDIDATES:
			break
	return rows


static func _pick_3d(
	p_origin: Dictionary,
	p_targeting: GridTargetingState,
	p_positioner: GridPositioner3D,
	p_host: GridPlacementHost,
	p_session: PlacementSession,
) -> void:
	# Synthetic vs real pointer is a claim about delivery, so it is read from the
	# plugin's own flag rather than assumed: a keyboard-moved or injected cell
	# never sets a live pointer ray.
	p_origin["aim_source"] = "viewport_mouse_ray" if p_targeting.has_live_pick_ray_3d else "no_live_pointer_ray"
	var pick := p_positioner.get_pick_observability()
	for key: String in ["screen", "ray_origin", "ray_dir", "tier", "collision_mask", "from_side", "picked",
			"march_cell", "ground_plane_cell", "camera", "camera_projection", "camera_viewport_size",
			"terrain_issues", "emitted_cell", "ground_cell", "volume_owner_cell", "terrain_target_cell",
			"terrain_support_is_block", "plain_ground_policy", "object_volumes"]:
		if pick.has(key):
			p_origin[_rename(key)] = pick[key]
	var hit: Dictionary = pick.get("hit", {})
	if not hit.is_empty():
		p_origin["hit"] = {
			"has_hit": hit.get("has_hit", false),
			"cell": hit.get("cell"),
			"position": hit.get("position"),
			"normal": hit.get("normal"),
			"distance": hit.get("distance", INF),
			"collider": hit.get("collider", ""),
			"collider_class": hit.get("collider_class", ""),
		}
	var ray_origin: Vector3 = pick.get("ray_origin", Vector3.INF)
	var ray_dir: Vector3 = pick.get("ray_dir", Vector3.ZERO)
	var candidates := _candidates(p_host, ray_origin, ray_dir)
	var rows: Array = []
	for candidate: PlacementPickCandidate in candidates:
		rows.append(candidate.to_dict())
	p_origin["candidates"] = rows
	p_origin["pick_decision"] = PlacementPickDecision.capture(
		p_host, _winner_root(p_targeting, p_session, p_host), ray_origin, ray_dir, candidates,
		p_origin["aim_source"]).to_dict()
	if pick.has("screen"):
		p_origin["screen_cursor"] = pick["screen"]
	if not p_origin.has("viewport_size") and pick.has("camera_viewport_size"):
		p_origin["viewport_size"] = pick["camera_viewport_size"]
	var grid := p_targeting.target_map_3d if p_targeting != null else null
	if grid != null and is_instance_valid(grid):
		p_origin["grid_transform"] = grid.global_transform
		p_origin["cell_size"] = grid.cell_size
	p_origin["seat"] = PlacementSeatEvidence.capture(
		p_session, p_origin.get("hit", {}), p_origin.get("positioner_cell"), grid).to_dict()
	p_origin[CAMERA_KEY] = null
	if p_positioner.camera != null:
		p_origin[CAMERA_KEY] = p_positioner.camera
	p_origin["rounding_note"] = "world_to_map on the ray hit, then the column's stack cell; cell centers are the committed seat"



static func _pick_2d(
	p_origin: Dictionary,
	p_targeting: GridTargetingState,
	p_host: GridPlacementHost,
) -> void:
	# The 2D path aims through a ShapeCast at the pointer, so there is no ray to
	# report. Saying so is the honest answer; leaving the ray fields empty would
	# read the same as "3D unwired".
	p_origin["aim_source"] = "2d_shape_cast_at_pointer"
	var seat := p_host.get_positioner_cell() if p_host != null else Vector2i.ZERO
	# The engine's own mouse position is not the pointer that aimed this seat:
	# injected input never updates it. Read the one the positioner aimed from,
	# and only when the seat is still the seat it produced.
	if p_targeting != null and p_targeting.has_live_pick_screen_2d \
			and p_targeting.pick_cell_2d == seat:
		p_origin["screen_cursor"] = p_targeting.pick_screen_2d
		p_origin["pointer_source"] = "positioner_mouse_motion"
	else:
		p_origin["pointer_source"] = "engine_mouse_position_fallback"
	var map := p_targeting.target_map if p_targeting != null else null
	if map != null and is_instance_valid(map):
		p_origin["grid_transform"] = map.global_transform
		p_origin["cell_size"] = p_targeting.get_tile_size()
	p_origin["rounding_note"] = "2D cast position -> local_to_map; no pointer ray exists in this path"
	p_origin["preview_cell_2d"] = seat


## What the player saw under the cursor. The press can hide or clear the ghost
## before the dispatch reads it, so the host keeps the last seat it published
## and that seat stands in for a preview that is already gone.
static func _preview(p_origin: Dictionary, p_session: PlacementSession, p_host: GridPlacementHost) -> void:
	var preview: Node = p_session.states.building.preview \
		if p_session.states != null and p_session.states.building != null else null
	if preview != null and is_instance_valid(preview):
		if preview is Node3D:
			p_origin["preview_cell"] = p_host.get_positioner_cell_3d()
			p_origin["preview_transform"] = (preview as Node3D).global_transform
		elif preview is Node2D:
			p_origin["preview_cell_2d"] = p_host.get_positioner_cell()
			p_origin["preview_transform_2d"] = (preview as Node2D).global_transform
		return
	var last_seat := p_host.get_last_preview_seat()
	for key: String in last_seat:
		p_origin[key] = last_seat[key]


## The viewport the pointer arrived in: its size, the stretch applied to the
## window contents, and the canvas transform that turns a viewport pixel into a
## world point. A stretched or camera-zoomed viewport moves the cursor before
## any ray or cast sees it, so a seat that looks wrong on a real window is
## explained here first. Engine facts only; nothing is converted twice.
static func _viewport(p_origin: Dictionary, p_viewport: Viewport) -> void:
	p_origin["viewport_size"] = p_viewport.get_visible_rect().size
	p_origin["viewport"] = {
		"size": p_viewport.size,
		"stretch_transform": p_viewport.get_stretch_transform(),
		"canvas_transform": p_viewport.get_canvas_transform(),
	}


## The record root the action will act on. A manipulation mode removes or
## moves the acquired target; acquisition happens at confirm, after this record
## is taken, so the same aimed-cell answer it will read is asked here first.
## A placement aims at a cell, not at a record, so it reports none.
static func _winner_root(
	p_targeting: GridTargetingState,
	p_session: PlacementSession,
	p_host: GridPlacementHost,
) -> Node3D:
	if p_session != null and p_session.states != null and p_session.states.manipulation != null:
		var acquired: Node = p_session.states.manipulation.active_target_node
		# Valid first, then the type: `is` on a freed instance is itself an error.
		if is_instance_valid(acquired) and acquired is Node3D:
			return acquired as Node3D
	if p_session != null and p_session.states != null and p_session.states.mode != null \
			and p_session.states.mode.current in [PlacementEnums.Mode.DEMOLISH, PlacementEnums.Mode.MOVE]:
		return p_host.get_aimed_root_3d(p_session) if p_host != null else null
	var hovered: Node3D = p_targeting.target_3d if p_targeting != null else null
	return hovered if hovered != null and is_instance_valid(hovered) else null


## The actionable record root's name. A demolished object is freed before the
## result is published, so its name has to be read here.
static func _record_target(p_origin: Dictionary, p_target: Node3D) -> void:
	if p_target != null and is_instance_valid(p_target):
		p_origin["target"] = str(p_target.name)


## The registry record's own transform, not the node's: a committed record is the
## answer to "where does the world say it is".
static func _committed_transform(
	p_host: GridPlacementHost,
	p_lifecycle: PlacementLifecycleResult,
	p_instance_id: String,
) -> Variant:
	if p_instance_id.is_empty() or p_host == null:
		return null
	if String(p_lifecycle.dimension) == "3d":
		var record := p_host.get_placement_world_registry_3d().get_record(StringName(p_instance_id))
		return record.transform if record != null else null
	var registry_2d := p_host.get_placement_world_registry()
	if registry_2d == null:
		return null
	var record_2d := registry_2d.get_record(StringName(p_instance_id))
	return record_2d.transform if record_2d != null else null


## Numeric parity between the seat the preview showed and the seat the world
## recorded, in world axes and on screen. 2D carries a transform but no camera
## projection here, so its screen delta stays unavailable rather than guessed.
static func _measure(
	p_trace: Dictionary,
	p_transform: Variant,
	p_camera: Camera3D,
	p_host: GridPlacementHost,
) -> void:
	var origin: Dictionary = p_trace["origin"]
	origin["tolerance_note"] = TOLERANCE_NOTE
	var preview: Variant = origin.get("preview_transform")
	if preview is Transform3D and p_transform is Transform3D:
		var delta: Vector3 = (p_transform as Transform3D).origin - (preview as Transform3D).origin
		origin["per_axis_displacement"] = Vector3(absf(delta.x), absf(delta.y), absf(delta.z))
		# The camera that aimed the ray, not whichever camera the viewport calls
		# current: a scene runner or a split-screen viewport has a different one.
		var camera := p_camera
		if camera == null and p_host != null and p_host.get_viewport() != null:
			camera = p_host.get_viewport().get_camera_3d()
		if camera != null and preview is Transform3D:
			var preview_px := camera.unproject_position((preview as Transform3D).origin)
			var commit_px := camera.unproject_position((p_transform as Transform3D).origin)
			var parity_px := commit_px.distance_to(preview_px)
			origin["preview_commit_delta_px"] = parity_px
			p_trace["parity"] = "MATCHED" if parity_px <= PARITY_TOLERANCE_PX else "MISMATCHED"
			if origin.has("screen_cursor"):
				origin["screen_delta_px"] = commit_px.distance_to(origin["screen_cursor"])
		return
	var preview_2d: Variant = origin.get("preview_transform_2d")
	if preview_2d is Transform2D and p_transform is Transform2D:
		var origin_2d: Vector2 = (p_transform as Transform2D).origin
		var delta_2d: Vector2 = origin_2d - (preview_2d as Transform2D).origin
		origin["per_axis_displacement"] = Vector2(absf(delta_2d.x), absf(delta_2d.y))
		p_trace["parity"] = "MATCHED" if delta_2d.length() <= 0.001 else "MISMATCHED"
		# Where the committed world point lands on screen, through the same
		# canvas transform the positioner aimed through. A cell snap moves the
		# piece off the pointer, so this is reported, not bounded by parity.
		var viewport_2d := p_host.get_viewport() if p_host != null else null
		if viewport_2d != null and origin.has("screen_cursor"):
			origin["screen_delta_px"] = (viewport_2d.get_canvas_transform() * origin_2d).distance_to(
				origin["screen_cursor"])


static func _registry_size(p_host: GridPlacementHost, p_targeting: GridTargetingState) -> int:
	if p_host == null:
		return 0
	if p_targeting != null and p_targeting.target_map_3d != null:
		return p_host.get_placement_world_registry_3d().get_roots().size()
	var registry_2d := p_host.get_placement_world_registry()
	return registry_2d.get_roots_2d().size() if registry_2d != null else 0


## Keeps the positioner's own field names where the failure-evidence allow-list
## already uses them; only the camera viewport needs a transport name.
static func _rename(p_key: String) -> String:
	if p_key == "camera_viewport_size":
		return "viewport_size"
	return p_key
