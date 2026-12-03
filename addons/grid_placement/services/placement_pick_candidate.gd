## One row of a near-to-far pick ranking: the record the ray's grown pick box
## enters, the narrow-phase kind that decided it, and the exact distances.
## A typed struct so ranking consumers read fields, not string keys; the
## JSON-safe dictionary form exists only at the evidence boundary.
class_name PlacementPickCandidate
extends RefCounted

## `hit_distance` when the narrow phase misses (broad-phase entry only).
const NARROW_MISS := -1.0

## Stable id of the ranked record ([member PlacementWorldRecord.placement_instance_id]).
var record_id: String = ""
## Narrow-phase kind from [method PlacementWorldRegistry.classify_pick_3d].
var kind: StringName = &"no_hit"
## Distance along the ray to the narrow-phase hit, or [constant NARROW_MISS].
var hit_distance: float = NARROW_MISS
## Distance along the ray to the grown-box entry (always finite: only
## entered boxes are ranked).
var entry_distance: float = 0.0
## The grown pick volume the ray crossed (broad phase), and the two bounds it
## was built from: the registry's footprint evidence (null when the record
## certifies none) and the root's mesh-derived bounds (zero size when it has
## no meshes). Together they say which geometry the number came from instead
## of implying that any box is mesh-accurate. Diagnostic-only, so the commit
## path never pays for it.
var pick_box: AABB = AABB()
var evidence_bounds: Variant = null
var mesh_bounds: AABB = AABB()


func _init(
	p_record_id: String = "",
	p_kind: StringName = &"no_hit",
	p_hit_distance: float = NARROW_MISS,
	p_entry_distance: float = 0.0,
	p_pick_box: AABB = AABB(),
	p_evidence_bounds: Variant = null,
	p_mesh_bounds: AABB = AABB(),
) -> void:
	record_id = p_record_id
	kind = p_kind
	hit_distance = p_hit_distance
	entry_distance = p_entry_distance
	pick_box = p_pick_box
	evidence_bounds = p_evidence_bounds
	mesh_bounds = p_mesh_bounds


## True when the narrow phase engaged something (not a bounds-only entry).
func has_hit() -> bool:
	return hit_distance >= 0.0


## JSON-safe row for failure evidence. The struct is the working form;
## this dictionary is the serialization form.
func to_dict() -> Dictionary:
	return {
		"record_id": record_id,
		"kind": String(kind),
		"hit_distance": hit_distance,
		"entry_distance": entry_distance,
		"pick_box": pick_box,
		"evidence_bounds": evidence_bounds,
		"mesh_bounds": mesh_bounds,
	}
