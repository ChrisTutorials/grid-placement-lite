## How one 3D hover resolved: which record won, through which pick authority,
## over which volume, and where it sat in the near-to-far ranking.
##
## Built from the same registry queries the hover itself used — no second ray,
## no private field — so a demolition can name its victim and the geometry that
## claimed it. Diagnostic-only: [method to_dict] is the JSON-safe form the
## attempt trace and the failure block read.
class_name PlacementPickDecision
extends RefCounted

## The ray's narrow phase engaged the winner.
const RAY_HIT: StringName = &"ray_hit"
## The ray missed and the aimed column answered.
const COLUMN_FALLBACK: StringName = &"column_fallback"
## No pointer ray exists (keyboard or injected seat).
const NO_LIVE_RAY: StringName = &"no_live_ray"
## Nothing was hovered.
const NO_RECORD: StringName = &"no_record"

## Broad phase → narrow phase, in the registry's own order.
const BROAD_PHASE_NOTE := "grown pick box (footprint evidence ∪ mesh bounds, + margin) culls; narrow phase is mesh triangles plus top-clamped evidence"

## Which authority resolved the hover. See the constants above.
var decision: StringName = NO_RECORD
## Registry pick growth ([constant PlacementWorldRegistry.PICK_MARGIN_3D]).
var pick_margin: float = PlacementWorldRegistry.PICK_MARGIN_3D
var winner_record_id: String = ""
## Narrow-phase kind that decided the winner
## ([method PlacementWorldRegistry.classify_pick_3d]).
var winner_kind: StringName = &"no_record"
## The grown volume the winner was picked through, and the two bounds it was
## built from, so a mesh-derived box is never read as a mesh triangle.
var winner_pick_volume: AABB = AABB()
var winner_evidence: Variant = null
var winner_mesh_bounds: AABB = AABB()
## Near-to-far position of the winner, or -1 when it was not ranked.
var winner_rank: int = -1
var winner_hit_distance: float = PlacementPickCandidate.NARROW_MISS
var winner_entry_distance: float = 0.0
## Records the winner stands in front of, in ranking order.
var behind: Array[String] = []


## Reads the decision for the record the action resolved to.
## [param p_winner_root] is the root the action will act on, which is the
## hovered target while targeting and the acquired manipulation target while
## demolishing or moving — the caller names it instead of this struct choosing.
## [param p_aim_source] is the origin's own label, so a seat with no pointer ray
## is reported as such instead of being called a column fallback.
static func capture(
	p_host: GridPlacementHost,
	p_winner_root: Node3D,
	p_ray_origin: Vector3,
	p_ray_dir: Vector3,
	p_candidates: Array[PlacementPickCandidate],
	p_aim_source: String,
) -> PlacementPickDecision:
	var result := PlacementPickDecision.new()
	var record: PlacementWorldRecord = null
	if p_host != null and p_winner_root != null and is_instance_valid(p_winner_root):
		record = p_host.get_placement_world_registry_3d().get_record_for_root(p_winner_root)
	if record == null:
		return result
	var root := record.root()
	result.winner_record_id = String(record.placement_instance_id)
	result.winner_kind = PlacementWorldRegistry.classify_pick_3d(record, p_ray_origin, p_ray_dir)
	result.winner_pick_volume = PlacementWorldRegistry.pick_box_3d(record.occupancy_evidence, root)
	result.winner_evidence = record.occupancy_evidence
	result.winner_mesh_bounds = PlacementObjectUtils.world_mesh_bounds(root)
	for index in range(p_candidates.size()):
		var candidate: PlacementPickCandidate = p_candidates[index]
		if candidate.record_id != result.winner_record_id:
			continue
		result.winner_rank = index
		result.winner_hit_distance = candidate.hit_distance
		result.winner_entry_distance = candidate.entry_distance
		break
	for index in range(result.winner_rank + 1, p_candidates.size()):
		result.behind.append(p_candidates[index].record_id)
	if result.winner_kind not in [&"mesh_bounds", &"no_hit", &"no_record"]:
		result.decision = RAY_HIT
	elif p_aim_source == "viewport_mouse_ray":
		result.decision = COLUMN_FALLBACK
	else:
		result.decision = NO_LIVE_RAY
	return result


## True when the ray's narrow phase engaged the winner.
func is_ray_hit() -> bool:
	return decision == RAY_HIT


## JSON-safe form for failure evidence. The struct is the working form; this
## dictionary is the serialization form.
func to_dict() -> Dictionary:
	return {
		"decision": String(decision),
		"pick_margin": pick_margin,
		"broad_phase": BROAD_PHASE_NOTE,
		"winner_record_id": winner_record_id,
		"winner_kind": String(winner_kind),
		"winner_pick_volume": winner_pick_volume,
		"winner_evidence": winner_evidence,
		"winner_mesh_bounds": winner_mesh_bounds,
		"winner_rank": winner_rank,
		"winner_hit_distance": winner_hit_distance,
		"winner_entry_distance": winner_entry_distance,
		"behind": behind,
	}
