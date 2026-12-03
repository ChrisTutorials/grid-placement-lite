## How a recorded world hit became the seat a piece is placed on: the grid-local
## hit, the cell [method GridMap.local_to_map] floors it to, the emitted seat's
## centre, and the selected entry geometry that conversion is relative to.
##
## Derived arithmetic over values the cast already recorded — the same grid
## transform it used — so the half-cell difference between the pointer and the
## snapped seat is explained instead of guessed. A missing half reads
## UNAVAILABLE rather than zeroed.
class_name PlacementSeatEvidence
extends RefCounted

const ROUNDING_RULE := "local_to_map floors grid-local x/z; y is the column's stack cell, not the hit's row; cell centres are the committed seat"
## 3D entries carry no pivot offset: the piece's scene root origin is the pivot.
const PIVOT_NOTE := "scene root origin; 3D entries carry no pivot offset"

var has_rounding: bool = false
var hit_local: Vector3 = Vector3.INF
var cell: Vector3i = GridPositioner3D.MISS
## The seat the positioner emitted, already snapped and stacked.
var emitted_center: Vector3 = Vector3.INF

var has_entry: bool = false
var entry_path: String = ""
var snap_mode: String = "none"
var footprint_3d: Vector2i = Vector2i.ONE
var footprint_3d_world: Vector3 = Vector3.ZERO
var mount_height: int = 0
var family: String = ""
var snaps_with: Array[StringName] = []


## [param p_hit] is the trace's recorded hit block: no hit means no rounding to
## report, and the entry is read anyway (the piece is still selected).
static func capture(
	p_session: PlacementSession,
	p_hit: Dictionary,
	p_emitted_cell: Variant,
	p_grid: GridMap,
) -> PlacementSeatEvidence:
	var result := PlacementSeatEvidence.new()
	var position: Variant = p_hit.get("position")
	if p_grid != null and is_instance_valid(p_grid) and bool(p_hit.get("has_hit", false)) \
			and position is Vector3:
		result.hit_local = p_grid.global_transform.affine_inverse() * (position as Vector3)
		result.cell = p_grid.local_to_map(result.hit_local)
		result.has_rounding = true
		if p_emitted_cell is Vector3i and p_emitted_cell != GridPositioner3D.MISS:
			result.emitted_center = p_grid.to_global(p_grid.map_to_local(p_emitted_cell))
	var entry: ScenePlacementEntry = p_session.selected_entry if p_session != null else null
	if entry == null:
		return result
	var profile: PlacementSnapProfile3D = entry.snap_profile_3d
	result.has_entry = true
	result.entry_path = entry.resource_path
	result.footprint_3d = entry.footprint_3d
	result.footprint_3d_world = entry.footprint_3d_world
	if profile != null:
		result.snap_mode = String(PlacementSnapProfile3D.SnapMode.find_key(profile.snap_mode))
		result.mount_height = profile.mount_height
		result.family = String(profile.family)
		result.snaps_with = profile.snaps_with.duplicate()
	return result


## JSON-safe form for failure evidence.
func to_dict() -> Dictionary:
	var rounding := {"state": "UNAVAILABLE", "rule": ROUNDING_RULE}
	if has_rounding:
		rounding["state"] = "AVAILABLE"
		rounding["hit_local"] = hit_local
		rounding["cell"] = cell
		rounding["emitted_center"] = emitted_center
	var entry := {"state": "no_selection", "pivot": PIVOT_NOTE}
	if has_entry:
		entry["state"] = "AVAILABLE"
		entry["resource_path"] = entry_path
		entry["snap_mode"] = snap_mode
		entry["footprint_3d"] = footprint_3d
		entry["footprint_3d_world"] = footprint_3d_world
		entry["mount_height"] = mount_height
		entry["family"] = family
		entry["snaps_with"] = snaps_with
	return {"rounding": rounding, "entry": entry}
