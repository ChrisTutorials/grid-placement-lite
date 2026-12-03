@tool
## Read-only 3D placement validity policy seam.
##
## Runtime placement and development proof tooling consume this evaluator through
## one shared policy implementation. Everything here is static and side-effect
## free: callers supply explicit read-only state and receive typed reasons,
## per-cell evidence, and the resolved support facts used by preview/commit.
class_name PlacementValidation3D
extends RefCounted


## Typed rejection reasons for one placement attempt.
enum Reason {
	NONE = 0,
	MISSING_ENTRY = 1,
	MISSING_SCENE = 2,
	CELL_OCCUPIED = 4,
	NO_GROUND = 8,
	TOO_STEEP = 16,
	WORLD_CONFLICT = 32,
	NO_ADJACENT_SNAP = 64,
	INVALID_EDGE = 128,
	INVALID_FACE_NORMAL = 256,
	EDGE_OCCUPIED = 512,
	FACE_NOT_REGISTERED = 1024,
	FACE_OCCUPIED = 2048,
	FACE_INCOMPATIBLE_FAMILY = 4096,
	INSUFFICIENT_SUPPORT = 8192,
	CENTER_UNSUPPORTED = 16384,
	EDGE_SUPPORT_EXCEEDED = 32768,
	PLANARITY_EXCEEDED = 65536,
	PHYSICS_UNAVAILABLE = 131072,
	SUPPORT_HEIGHT_DELTA = 262144,
	SURFACE_SLOPE = 524288,
	INVALID_CORNER = 1048576,
	CORNER_OCCUPIED = 2097152,
	TOP_OCCUPIED = 4194304,
	TOP_REQUIRES_EDGE = 8388608,
	TOP_INCOMPATIBLE_FAMILY = 16777216,
	INVALID_TOP = 33554432,
	FLOATING = 67108864,
	## A footprint tile has no supporting wall within [const WALL_SUPPORT_RADIUS].
	NO_WALL_SUPPORT = 134217728,
	## A roof cap tile sits outside [const ROOF_SPAN_RADIUS] of any roof slope.
	NO_ROOF_SPAN = 268435456,
	## The anchor cell sits outside the GridMap bounds.
	OUT_OF_BOUNDS = 536870912,
	## A footprint cell has no accepting COLUMN provider directly underneath
	## it ([member PlacementSnapProfile3D.require_column_support]).
	NO_COLUMN_SUPPORT = 1073741824,
}


## GridMap components are only addressable inside +/-2^20; cells at or past
## the bound (including the INT_MAX MISS sentinel) fail closed here so no
## GridMap call ever sees them.
const GRID_BOUND := 1048576

## Minimum span penetration (meters) that counts as an EDGE overlap. Touching
## end-to-end (zero-area contact) stays legal; true overlaps penetrate by
## decimeters, so a millimeter guard only absorbs float dust.
const SPAN_OVERLAP_EPSILON := 0.001


## Structured result of one validation attempt.
class Result:
	extends RefCounted

	## Bitmask of [enum Reason] flags.
	var reasons: int = Reason.NONE
	## Human-readable aggregate issue strings, layered on [member reasons].
	var issues: Array[String] = []
	## CELL-only projection: footprint cell -> blocking issue strings.
	var cell_issues: Dictionary = {}

	# Typed evidence for preview/commit consumers. [member evidence] projects
	# the fields that were set into a Dictionary for diagnostics.

	## Footprint cells the CELL policy checked.
	var footprint_cells: Array[Vector3i] = []
	## True once the column survey recorded [member grid_min_surface] and
	## [member grid_max_surface] (0.0 when a bound had no ground).
	var has_grid_surface: bool = false
	var grid_min_surface: float = 0.0
	var grid_max_surface: float = 0.0
	## [enum ObjectPlacementSettings3D.SurfaceSupportMode], or -1 before the
	## support stage ran.
	var support_mode: int = -1
	## Which policy decided support: &"gridmap", &"gridmap_fallback",
	## &"physics", &"physics_required_unavailable", or empty before the
	## support stage ran.
	var support_authority: StringName = &""
	## Physics support evaluation, or null when physics was not sampled.
	var support: SurfaceSupportEvaluator3D.Result = null
	## First conflicting world record id, empty without a world conflict.
	var conflict_id: StringName = &""
	## Coordinate mode of the conflicting record (-1 when unknown): GRID
	## means same-mode GRID contention, SMOOTH means a cross-mode overlap.
	var conflict_coordinate_mode: int = -1
	var conflict_cells: Array[Vector3i] = []
	## Neighbor directions holding a compatible snap partner.
	var snap_partner_dirs: Array[Vector3i] = []
	## Footprint cells lacking the attachment/wall/roof support they need.
	var unsupported_cells: Array[Vector3i] = []
	## Live clearable-decor roots the commit removes before instantiating.
	var cleared_decor: Array[Node3D] = []

	## Read-only Dictionary projection of the typed evidence for diagnostics
	## and proof tooling. Keys appear only for evidence that was recorded.
	var evidence: Dictionary:
		get:
			return _evidence_dictionary()

	## True when physics decided support and resolved an anchor height.
	func has_physics_anchor() -> bool:
		return support_authority == &"physics" and support != null and support.has_support_anchor

	func is_valid() -> bool:
		return reasons == Reason.NONE

	func has_reason(p_reason: int) -> bool:
		return (reasons & p_reason) != 0

	## Rejects with [param p_reason]: records [param p_issue] once and
	## attributes it to each of [param p_cells].
	func reject(p_reason: int, p_issue: String, p_cells: Array[Vector3i] = []) -> void:
		reasons |= p_reason
		issues.append(p_issue)
		for cell: Vector3i in p_cells:
			add_cell_issue(cell, p_issue)

	## [method reject] attributed to the single cell [param p_cell].
	func reject_at(p_reason: int, p_issue: String, p_cell: Vector3i) -> void:
		reasons |= p_reason
		issues.append(p_issue)
		add_cell_issue(p_cell, p_issue)

	## Attributes [param p_issue] to [param p_cell] without a new aggregate issue.
	func add_cell_issue(p_cell: Vector3i, p_issue: String) -> void:
		# assign(): casting the untyped [] default to Array[String] is a script
		# error, so a cell [method validate_cell] did not pre-seed lost its issue.
		var cell_list: Array[String] = []
		cell_list.assign(cell_issues.get(p_cell, []))
		cell_list.append(p_issue)
		cell_issues[p_cell] = cell_list

	func cell_issue_map() -> Dictionary[Vector3i, Array]:
		var out: Dictionary[Vector3i, Array] = {}
		for cell: Variant in cell_issues.keys():
			var values: Array[String] = cell_issues[cell] as Array[String]
			out[cell] = values.duplicate()
		return out

	func _evidence_dictionary() -> Dictionary:
		var out: Dictionary = {}
		if not footprint_cells.is_empty():
			out["footprint_cells"] = footprint_cells.duplicate()
		if has_grid_surface:
			out["grid_min_surface"] = grid_min_surface
			out["grid_max_surface"] = grid_max_surface
		if support_mode >= 0:
			out["support_mode"] = support_mode
		if support != null:
			out["support_valid"] = support.valid
			out["support_ratio"] = support.support_ratio
			out["support_anchor_y"] = support.support_anchor_y
			out["support_has_anchor"] = support.has_support_anchor
			out["support_surface_name"] = support.support_surface_name
			out["support_normal"] = support.average_support_normal
			out["support_max_slope_degrees"] = support.max_slope_degrees
			out["support_max_height_delta"] = support.max_height_delta
			out["support_max_planarity_error"] = support.max_planarity_error
			out["support_max_unsupported_edge_ratio"] = support.max_unsupported_edge_ratio
			out["support_center_sample_present"] = support.center_sample_present
			out["support_center_supported"] = support.center_supported
			out["support_rejection_reason"] = support.rejection_reason
			out["support_min_ratio"] = support.effective_min_support_ratio
			out["support_world_up_clearance"] = support.effective_world_up_clearance
			out["support_planarity_limit"] = support.effective_planarity_error
			out["support_edge_limit"] = support.effective_max_unsupported_edge_ratio
			out["support_require_center"] = support.effective_require_center_support
		if not support_authority.is_empty():
			out["support_authority"] = support_authority
		if not cleared_decor.is_empty():
			out["cleared_decor"] = cleared_decor.duplicate()
		if not conflict_id.is_empty():
			out["conflict_id"] = conflict_id
			out["conflict_cells"] = conflict_cells.duplicate()
			if conflict_coordinate_mode >= 0:
				out["conflict_coordinate_mode"] = PlacementWorldRecord.coordinate_mode_to_wire(conflict_coordinate_mode)
		if not snap_partner_dirs.is_empty():
			out["snap_partner_dirs"] = snap_partner_dirs.duplicate()
		if not unsupported_cells.is_empty():
			out["unsupported_cells"] = unsupported_cells.duplicate()
		return out


## Read-only context for one validation attempt.
class PlacementValidationContext3D:
	extends RefCounted

	var grid: GridMap
	var settings: ObjectPlacementSettings3D
	## Physics world used only when surface support mode opts into physics.
	var world_3d: World3D
	var world_registry: PlacementWorldRegistry = null
	var preview_yaw_steps: int = 0
	## Committed GRID mounts the attempt is checked against.
	var mounts := ObjectMountRegistry3D.new()
	## A live node treated as ABSENT by every host lookup, without mutating
	## [member mounts]. Lets a caller ask the counterfactual a removal needs:
	## "would this CORNER still be hosted if [param mounts] had no
	## [member excluded_node]?". Null for ordinary validation, where nothing
	## is excluded and every committed mount counts. (#1529)
	var excluded_node: Node3D = null


## Validates GRID CELL placement. Aggregate validity and the per-cell indicator
## projection are produced here together so they cannot drift.
static func validate_cell(
	p_cell: Vector3i,
	p_entry: ScenePlacementEntry,
	p_context: PlacementValidationContext3D,
) -> Result:
	var result := Result.new()
	if not _check_entry(result, p_entry):
		return result
	if p_context == null or p_context.settings == null or p_context.grid == null:
		result.reject(Reason.NO_GROUND, "3D placement validation is missing its GridMap/settings context.")
		return result
	if absi(p_cell.x) >= GRID_BOUND or absi(p_cell.y) >= GRID_BOUND \
		or absi(p_cell.z) >= GRID_BOUND:
		result.reject(Reason.OUT_OF_BOUNDS, "Cell %s is outside the GridMap bounds." % str(p_cell))
		return result

	var cells: Array[Vector3i] = ObjectPlacementGeometry3D.footprint_cells(
		p_cell, p_entry, p_context.preview_yaw_steps)
	for cell: Vector3i in cells:
		result.cell_issues[cell] = [] as Array[String]
	result.footprint_cells = cells
	var profile: PlacementSnapProfile3D = p_entry.snap_profile_3d
	var occupy_columns := profile == null or profile.occupy_columns

	var survey := _survey_columns(result, p_cell, cells, occupy_columns, p_entry, profile, p_context)
	_check_surface_support(result, p_cell, cells, p_entry, profile, survey, p_context)
	if occupy_columns:
		_check_world_conflict(result, p_cell, cells, p_entry, p_context)
	_check_attachment(result, cells, p_entry, profile, p_context)
	if profile != null:
		_check_roof_supports(result, cells, p_entry, profile, p_context)
		if not profile.occupy_columns and _anchor_hosts_identical_overlay(p_cell, p_entry, p_context):
			result.reject(Reason.CELL_OCCUPIED,
				"'%s' is already placed here at this rotation." % p_entry.display_name, cells)
	# The game's own rule, if the entry carries one. Last, so its message is only
	# what the player sees when every plugin rule already passed.
	var policy: PlacementCellPolicy3D = p_entry.cell_policy_3d
	if policy != null:
		var policy_issue: String = policy.issue_for_cells(p_cell, cells, p_entry, p_context)
		if not policy_issue.is_empty():
			result.reject(Reason.CELL_OCCUPIED, policy_issue, cells)
	return result


## GridMap surface range of one CELL footprint, read by the support stage.
class ColumnSurvey:
	extends RefCounted

	var min_surface: float = INF
	var max_surface: float = ObjectPlacementGeometry3D.NO_GROUND
	var missing_ground: bool = false


## CELL stage 1: per-column occupancy, surface range, and grounding. A column
## whose anchor row sits above the terrain top row floats: mounting above
## ground needs a socket, not a CELL placement.
static func _survey_columns(
	p_result: Result,
	p_cell: Vector3i,
	p_cells: Array[Vector3i],
	p_occupy_columns: bool,
	p_entry: ScenePlacementEntry,
	p_profile: PlacementSnapProfile3D,
	p_context: PlacementValidationContext3D,
) -> ColumnSurvey:
	var survey := ColumnSurvey.new()
	var floating_columns: Array[Vector3i] = []
	for cell: Vector3i in p_cells:
		# Occupancy is per storey: the footprint cells arrive flattened, so the
		# piece's own row is what it books. Two storeys of one column coexist,
		# and the same entry can be placed again above itself (#1832).
		var key := Vector3i(cell.x, ObjectPlacementGeometry3D.occupancy_storey(p_cell, p_entry), cell.z) \
			if ObjectPlacementGeometry3D.books_own_storey(p_entry) \
			else ObjectPlacementGeometry3D.column_key(cell)
		if p_context.mounts.occupied.has(key):
			# Occupancy values are nodes from the live service but plain
			# flags from hand-built contexts (tests, probes): only nodes
			# can resolve to decor, so anything else keeps the legacy path.
			var occupant: Variant = p_context.mounts.occupied.get(key)
			var existing: Node3D = occupant as Node3D if occupant is Node3D else null
			if _clearable_decor_entry(existing, p_context) != null:
				# Decorative dressing (grass, flowers): the commit clears it
				# instead of rejecting. Overlays record this too so a floor
				# replaces decor instead of stacking over it.
				_record_cleared_decor(p_result, existing)
			elif p_occupy_columns:
				# Name the storey the player is building on, not the flattened
				# column the indicator layer keys: the two rooms can sit in one
				# column and the message must not read as if they collided there.
				p_result.reject_at(Reason.CELL_OCCUPIED, "Cell %s is already occupied."
					% str(key), cell)
		var surface := ObjectPlacementGeometry3D.resolve_surface_height(
			cell, p_context.grid, p_context.settings)
		if surface == ObjectPlacementGeometry3D.NO_GROUND:
			survey.missing_ground = true
			continue
		survey.min_surface = minf(survey.min_surface, surface)
		survey.max_surface = maxf(survey.max_surface, surface)
		# The anchor row rests on the terrain top row or sinks below it (bury
		# keeps legacy slope semantics). A piece that requires column support
		# may also stack on a supported cell directly below it (#1662).
		var top_row := ObjectPlacementGeometry3D.resolve_surface_row(
			cell, p_context.grid, p_context.settings)
		if top_row != GridMap.INVALID_CELL_ITEM and p_cell.y > top_row \
				and not (p_profile != null and p_profile.wall_slot) \
				and not _is_supported_stack_cell(cell, p_cell.y, top_row, p_profile, p_context):
			floating_columns.append(cell)
	p_result.has_grid_surface = true
	p_result.grid_min_surface = survey.min_surface if survey.min_surface != INF else 0.0
	p_result.grid_max_surface = (
		survey.max_surface if survey.max_surface != ObjectPlacementGeometry3D.NO_GROUND else 0.0)
	if not floating_columns.is_empty():
		p_result.reject(Reason.FLOATING,
			"Cell %s floats above the terrain: CELL placement rests on the ground; mounting above ground needs an edge/face/top/corner socket." % str(p_cell),
			floating_columns)
		# A piece that opts into column support is not asking for a socket: it
		# is asking for the piece below. The socket sentence alone reads as
		# wrong advice for a room, so say what would hold it up.
		if p_profile != null and p_profile.require_column_support:
			p_result.issues.append(_column_support_message(p_entry, p_profile))
	return survey


## True when [param p_profile] opts into column support and a live CELL mount
## publishing an accepted family occupies the cell directly below
## ([param p_row] - 1) on column [param p_column_cell] (#1662).
static func _is_supported_stack_cell(
	p_column_cell: Vector3i,
	p_row: int,
	p_top_row: int,
	p_profile: PlacementSnapProfile3D,
	p_context: PlacementValidationContext3D,
) -> bool:
	if p_profile == null or not p_profile.require_column_support or p_context == null:
		return false
	if not _cell_has_column_support(p_column_cell, p_profile, p_context):
		return false
	var below := Vector3i(p_column_cell.x, p_row - 1, p_column_cell.z)
	return _has_accepting_cell_mount_at(below, p_top_row, p_profile, p_context)


## True when a live, non-excluded CELL mount publishing a family accepted by
## [param p_profile] covers [param p_cell] (treating ground-anchored mounts as
## resting on [param p_top_row]).
static func _has_accepting_cell_mount_at(
	p_cell: Vector3i,
	p_top_row: int,
	p_profile: PlacementSnapProfile3D,
	p_context: PlacementValidationContext3D,
) -> bool:
	var target_col := ObjectPlacementGeometry3D.column_key(p_cell)
	for node: Variant in p_context.mounts.placement_records.keys():
		if not is_instance_valid(node) or node == p_context.excluded_node:
			continue
		var mount := p_context.mounts.placement_records[node] as PlacementMount
		if mount == null or mount.type != PlacementMount.Type.CELL or mount.entry == null:
			continue
		var mount_profile: PlacementSnapProfile3D = mount.entry.snap_profile_3d
		if mount_profile == null or not p_profile.accepts_family(mount_profile.family):
			continue
		var mount_row: int = maxi(mount.cell.y, p_top_row)
		if mount_row != p_cell.y:
			continue
		if ObjectPlacementGeometry3D.footprint_cells(
				mount.cell, mount.entry, mount.yaw_steps).has(target_col):
			return true
	return false


## The clearable-decor entry placed on [param p_node], or null when the node
## is not live decor. Resolves through the placement records the context
## carries, so validation never trusts a stale or foreign node.
static func _clearable_decor_entry(
	p_node: Node3D,
	p_context: PlacementValidationContext3D,
) -> ScenePlacementEntry:
	if p_node == null or not is_instance_valid(p_node) or p_context == null:
		return null
	var mount: PlacementMount = p_context.mounts.placement_records.get(p_node) as PlacementMount
	if mount == null or mount.entry == null or not mount.entry.is_clearable_decor:
		return null
	return mount.entry


## Queues [param p_node] in the result evidence for the commit to remove.
## Deduplicated: multi-cell footprints meet the same occupant per column.
static func _record_cleared_decor(p_result: Result, p_node: Node3D) -> void:
	if not p_result.cleared_decor.has(p_node):
		p_result.cleared_decor.append(p_node)


## True when [param p_conflict] is a committed clearable-decor record whose
## live node is queued for clearing: the incoming placement removes the
## decor instead of reading it as a world overlap. Fails closed (false)
## when the record's node is gone, so a dangling record still blocks.
static func _clearable_decor_record(
	p_conflict: PlacementWorldRecord,
	p_result: Result,
	p_context: PlacementValidationContext3D,
) -> bool:
	if p_conflict == null:
		return false
	var root := p_conflict.root() as Node3D
	if _clearable_decor_entry(root, p_context) == null:
		return false
	_record_cleared_decor(p_result, root)
	return true


## CELL stage 2: surface support under the footprint, by the settings'
## [enum ObjectPlacementSettings3D.SurfaceSupportMode]. Physics support
## decides when it has evidence; otherwise the GridMap ground/slope policy
## does.
static func _check_surface_support(
	p_result: Result,
	p_cell: Vector3i,
	p_cells: Array[Vector3i],
	p_entry: ScenePlacementEntry,
	p_profile: PlacementSnapProfile3D,
	p_survey: ColumnSurvey,
	p_context: PlacementValidationContext3D,
) -> void:
	var support_mode := p_context.settings.surface_support_mode
	p_result.support_mode = support_mode
	var use_grid_authority := support_mode == ObjectPlacementSettings3D.SurfaceSupportMode.GRIDMAP_ONLY \
		or _check_physics_support(p_result, p_cells, p_entry, support_mode, p_context)
	if use_grid_authority:
		_check_grid_support(p_result, p_cell, p_cells, p_profile, p_survey, p_context)


## Physics half of the support stage. Returns true when the GridMap policy
## must decide instead (no World3D, or no usable physics hit outside
## PHYSICS_REQUIRED).
static func _check_physics_support(
	p_result: Result,
	p_cells: Array[Vector3i],
	p_entry: ScenePlacementEntry,
	p_support_mode: int,
	p_context: PlacementValidationContext3D,
) -> bool:
	var required := p_support_mode == ObjectPlacementSettings3D.SurfaceSupportMode.PHYSICS_REQUIRED
	if p_context.world_3d == null:
		if not required:
			p_result.support_authority = &"gridmap_fallback"
			return true
		p_result.reject(Reason.PHYSICS_UNAVAILABLE,
			"Physics surface support is required but World3D is unavailable.", p_cells)
		p_result.support_authority = &"physics_required_unavailable"
		return false
	var samples := SurfaceSupportSampler3D.sample_footprint(
		p_cells,
		p_context.grid,
		p_context.world_3d,
		p_context.settings,
		p_context.settings.support_collision_mask,
	)
	var support := SurfaceSupportEvaluator3D.evaluate(samples, p_context.settings, p_entry)
	p_result.support = support
	if not required and support.supported_sample_count <= 0:
		# No usable physics hit: compatibility mode falls back to the same
		# GridMap policy that existing projects used before slope support.
		p_result.support_authority = &"gridmap_fallback"
		return true
	p_result.support_authority = &"physics"
	if not support.valid:
		_apply_support_failure(p_result, p_cells, support)
	return false


## GridMap half of the support stage: every footprint column needs ground
## (when the settings and profile require it) and the surface may not shift
## more than max_elevation_delta across the footprint.
static func _check_grid_support(
	p_result: Result,
	p_cell: Vector3i,
	p_cells: Array[Vector3i],
	p_profile: PlacementSnapProfile3D,
	p_survey: ColumnSurvey,
	p_context: PlacementValidationContext3D,
) -> void:
	if p_result.support_authority.is_empty():
		p_result.support_authority = &"gridmap"
	var settings := p_context.settings
	var requires_ground := settings.require_ground_cell \
		and (p_profile == null or p_profile.require_ground_cell)
	if requires_ground and p_survey.missing_ground:
		# Player line only. The scan-range hint stays on the place report
		# note, which the action log does not print.
		p_result.reject(Reason.NO_GROUND, "No ground under this spot.")
		for cell: Vector3i in p_cells:
			var surface := ObjectPlacementGeometry3D.resolve_surface_height(
				cell, p_context.grid, settings)
			if surface == ObjectPlacementGeometry3D.NO_GROUND:
				p_result.add_cell_issue(cell, "No ground under cell %s." % str(cell))
	else:
		var limit := 0.0 if settings.require_level_footprint else settings.max_elevation_delta
		if not p_survey.missing_ground and (p_survey.max_surface - p_survey.min_surface) > limit:
			p_result.reject(Reason.TOO_STEEP,
				"Too steep: GridMap surface shifts %.2f across the footprint (max %.2f)." % [
					p_survey.max_surface - p_survey.min_surface, limit],
				p_cells)


## CELL stage 3: committed-world overlap. Mount-aware indicators: the
## conflict is attributed to the cells the committed record actually
## overlaps, so the indicator layer marks only the blocking cell of a
## multi-cell footprint. Cells tile the anchor AABB, so per-cell sub-AABB
## checks catch every AABB-record conflict.
##
## The probe runs on the piece's OWN storey: [param p_cells] arrives flattened
## to `y = 0`, and a record's evidence box sits on the storey it was committed
## on. Probing the flattened row made a room over a room read as an overlap
## with the room below, which is the last thing that kept one entry from
## stacking (#1832). Boxes that merely share a face are not an overlap.
static func _check_world_conflict(
	p_result: Result,
	p_cell: Vector3i,
	p_cells: Array[Vector3i],
	p_entry: ScenePlacementEntry,
	p_context: PlacementValidationContext3D,
) -> void:
	if p_context.world_registry == null:
		return
	var conflict_cells: Array[Vector3i] = []
	var first_conflict: PlacementWorldRecord = null
	for cell: Vector3i in p_cells:
		var conflict: PlacementWorldRecord = p_context.world_registry.find_conflict_3d(
			ObjectPlacementGeometry3D.single_cell_world_aabb(
				Vector3i(cell.x, ObjectPlacementGeometry3D.occupancy_storey(p_cell, p_entry), cell.z),
				p_context.grid))
		if conflict == null:
			continue
		if _clearable_decor_record(conflict, p_result, p_context):
			continue
		if first_conflict == null:
			first_conflict = conflict
		if not conflict_cells.has(cell):
			conflict_cells.append(cell)
	if first_conflict == null:
		return
	# Player-facing text: never expose the internal placement id. Machine
	# consumers (e.g. the editor probe) read conflict_id.
	p_result.reject(Reason.WORLD_CONFLICT, "Placement overlaps an existing object.", conflict_cells)
	p_result.conflict_id = first_conflict.placement_instance_id
	p_result.conflict_coordinate_mode = first_conflict.coordinate_mode
	p_result.conflict_cells = conflict_cells


## CELL stage 4: adjacent-snap attachment. With require_all_cells_attached
## every footprint cell needs its own compatible neighbor; otherwise one
## partner anywhere on the footprint suffices.
static func _check_attachment(
	p_result: Result,
	p_cells: Array[Vector3i],
	p_entry: ScenePlacementEntry,
	p_profile: PlacementSnapProfile3D,
	p_context: PlacementValidationContext3D,
) -> void:
	if not _attachment_required(p_profile, p_context):
		return
	var snap_issue := "'%s' (family '%s') must attach to an adjacent %s." % [
		p_entry.display_name, p_profile.family, _display_family_list(p_profile.snaps_with)]
	if p_profile.require_all_cells_attached:
		var lacking := footprint_cells_without_support(p_cells, p_profile, p_context)
		if lacking.is_empty():
			p_result.snap_partner_dirs = compatible_neighbor_dirs(
				p_cells, p_profile, p_context)
			return
		p_result.reject(Reason.NO_ADJACENT_SNAP, snap_issue, lacking)
		p_result.unsupported_cells = lacking
		return
	var partner_dirs: Array[Vector3i] = compatible_neighbor_dirs(p_cells, p_profile, p_context)
	if partner_dirs.is_empty():
		p_result.reject(Reason.NO_ADJACENT_SNAP, snap_issue, p_cells)
	else:
		p_result.snap_partner_dirs = partner_dirs


## CELL stage 5: roof-kit supports. Wall-supported pieces need a wall within
## [constant WALL_SUPPORT_RADIUS] of every covered tile; roof-span caps need
## a roof slope within [constant ROOF_SPAN_RADIUS].
static func _check_roof_supports(
	p_result: Result,
	p_cells: Array[Vector3i],
	p_entry: ScenePlacementEntry,
	p_profile: PlacementSnapProfile3D,
	p_context: PlacementValidationContext3D,
) -> void:
	if p_profile.require_wall_support:
		var lacking_support := footprint_cells_without_wall_support(p_cells, p_context)
		if not lacking_support.is_empty():
			p_result.reject(Reason.NO_WALL_SUPPORT,
				"'%s' needs a supporting wall within %d cells of every covered tile." % [
					p_entry.display_name, WALL_SUPPORT_RADIUS])
			p_result.unsupported_cells = lacking_support
			for lacking_cell: Vector3i in lacking_support:
				p_result.add_cell_issue(lacking_cell,
					"No supporting wall within %d cells of %s." % [WALL_SUPPORT_RADIUS, str(lacking_cell)])
	if p_profile.require_roof_span:
		var lacking_span := footprint_cells_without_roof_span(p_cells, p_context)
		if not lacking_span.is_empty():
			p_result.reject(Reason.NO_ROOF_SPAN,
				"'%s' caps a roof end: every covered tile must sit within %d cells of a roof slope." % [
					p_entry.display_name, ROOF_SPAN_RADIUS])
			p_result.unsupported_cells = lacking_span
			for span_cell: Vector3i in lacking_span:
				p_result.add_cell_issue(span_cell,
					"No roof slope within %d cells of %s." % [ROOF_SPAN_RADIUS, str(span_cell)])
	if p_profile.require_column_support:
		var lacking_column := footprint_cells_without_column_support(
			p_cells, p_profile, p_context)
		if not lacking_column.is_empty():
			p_result.reject(Reason.NO_COLUMN_SUPPORT,
				_column_support_message(p_entry, p_profile))
			p_result.unsupported_cells = lacking_column
			for lacking_cell: Vector3i in lacking_column:
				p_result.add_cell_issue(lacking_cell,
					"No foundation underneath %s." % str(lacking_cell))


## Shared precondition of every mount validator: an entry with a packed scene.
static func _check_entry(p_result: Result, p_entry: ScenePlacementEntry) -> bool:
	if p_entry == null:
		p_result.reject(Reason.MISSING_ENTRY, "No active scene_entry entry.")
		return false
	if p_entry.packed_scene == null:
		p_result.reject(Reason.MISSING_SCENE, "No active scene_entry entry with a packed_scene.")
		return false
	return true


## Indicator/dev projection of the same aggregate CELL evaluation.
static func validate_cell_map(
	p_cell: Vector3i,
	p_entry: ScenePlacementEntry,
	p_context: PlacementValidationContext3D,
) -> Dictionary:
	return validate_cell(p_cell, p_entry, p_context).cell_issue_map()


static func validate_edge(
	p_cell: Vector3i,
	p_edge: Vector3i,
	p_entry: ScenePlacementEntry,
	p_context: PlacementValidationContext3D,
) -> Result:
	var result := Result.new()
	if not _check_entry(result, p_entry):
		return result

	if not (absi(p_edge.x) + absi(p_edge.z) == 1 and p_edge.y == 0):
		result.reject(Reason.INVALID_EDGE, "Edge %s is not one of the four cell edges." % str(p_edge))
		return result

	var edge_key := ObjectPlacementGeometry3D.edge_key(p_cell, p_edge)
	if p_context.mounts.edges.has(edge_key) and not is_same_type_edge_replace(p_context, edge_key, p_entry):
		result.reject(Reason.EDGE_OCCUPIED, "Edge %s of cell %s is already occupied." % [str(p_edge), str(p_cell)])

	var span_issue := _edge_span_overlap_issue(p_cell, p_edge, edge_key, p_entry, p_context)
	if not span_issue.is_empty():
		result.reject(Reason.EDGE_OCCUPIED, span_issue)

	var support_issue := _edge_support_issue(p_cell, p_edge, p_entry, p_context)
	if not support_issue.is_empty():
		result.reject(support_issue[&"reason"] as Reason, support_issue[&"message"] as String)
	return result


## The support half of [method validate_edge]: what the EDGE mount needs UNDER
## or BESIDE it to stand — floor under its span when
## [member PlacementSnapProfile3D.require_edge_span_floor_support] is set, or
## an accepting COLUMN occupant/overlay when the profile requires attachment.
## Returns an empty dictionary when the mount is supported, else
## {&"reason": Reason, &"message": String}.
##
## Split out of [method validate_edge] so [method edge_has_hosts] can ask the
## same question for the removal counterfactual. An EDGE mount is not held by
## its edge socket but by this support, so a provider that supplies it is a
## provider in the same sense a FACE mount's wall is (#1529).
static func _edge_support_issue(
	p_cell: Vector3i,
	p_edge: Vector3i,
	p_entry: ScenePlacementEntry,
	p_context: PlacementValidationContext3D,
) -> Dictionary:
	var profile: PlacementSnapProfile3D = p_entry.snap_profile_3d
	if profile != null and profile.require_edge_span_floor_support:
		var span_support_issue := _edge_span_floor_issue(
			p_cell, p_edge, p_entry, p_context)
		if not span_support_issue.is_empty():
			return {&"reason": Reason.NO_GROUND, &"message": span_support_issue}
	if _attachment_required(profile, p_context):
		var cell_key := ObjectPlacementGeometry3D.column_key(p_cell)
		if not _accepts_column_family(profile, p_context, cell_key):
			return {&"reason": Reason.NO_ADJACENT_SNAP, &"message":
				"'%s' (family '%s') must mount on a cell holding %s." % [
					p_entry.display_name, profile.family,
					_display_family_list(profile.snaps_with)]}
	return {}


## True when [param p_entry]'s snap profile makes an EDGE mount at its anchor
## DEMAND support — floor under its span, or an accepting COLUMN
## occupant/overlay. Anchor-only mounts (neither set) stand on their own, so
## they can never be stranded by a provider leaving and must never refuse one.
## Public so the mount registry can skip them before running the removal
## counterfactual (#1529). Reads [member
## PlacementValidationContext3D.settings]; a null context reads the live
## default, which is the same answer for an attachment flag.
static func edge_requires_support(
	p_entry: ScenePlacementEntry,
	p_context: PlacementValidationContext3D,
) -> bool:
	var profile: PlacementSnapProfile3D = p_entry.snap_profile_3d
	if profile == null:
		return false
	if profile.require_edge_span_floor_support:
		return true
	return _attachment_required(profile, p_context)


## Public EDGE-support query, the EDGE counterpart of [method corner_has_hosts].
## True when [param p_entry] mounted at [param p_cell]/[param p_edge] has the
## support [method validate_edge] demands. [member
## PlacementValidationContext3D.excluded_node] is honoured, so a caller can ask
## whether an EDGE mount would STILL be supported without a candidate node —
## the question an attachment-dependent EDGE mount's provider must answer
## before it moves or is demolished. Without this, moving the floor out from
## under an edge-snap pillar left the pillar mounted on a cell that no longer
## published the family it attaches to, and a later re-placement of that same
## pillar at its own socket was rejected by validate_edge (#1529).
static func edge_has_hosts(
	p_cell: Vector3i,
	p_edge: Vector3i,
	p_entry: ScenePlacementEntry,
	p_context: PlacementValidationContext3D,
) -> bool:
	if p_entry == null or p_context == null:
		return false
	return _edge_support_issue(p_cell, p_edge, p_entry, p_context).is_empty()


## Public CELL-support query, the CELL counterpart of [method edge_has_hosts].
## True when [param p_entry] anchored at [param p_cell] has every support
## [method validate_cell] demands of it: a wall within
## [constant WALL_SUPPORT_RADIUS] of every covered tile when
## [member PlacementSnapProfile3D.require_wall_support] is set, a roof slope
## within [constant ROOF_SPAN_RADIUS] when
## [member PlacementSnapProfile3D.require_roof_span] is set, and an
## accepted-family COLUMN occupant or overlay in the directions the attachment
## stage accepts when attachment is REQUIRED. An entry that demands none of the
## three is always supported, so it is nobody's dependent.
##
## The attachment half reads exactly what _check_attachment reads, including
## the per-cell [member PlacementSnapProfile3D.require_all_cells_attached]
## variant, so this query and a fresh placement can never disagree about which
## neighbour is load-bearing.
##
## [member PlacementValidationContext3D.excluded_node] is honoured through every
## one of those reads, so a caller can ask whether a CELL piece would STILL be
## supported without a candidate node — the question that a wall's, a roof's or
## a floor's provider must answer before it moves or is demolished. Without
## this, moving the wall out from under a roof left the roof mounted over tiles
## no wall carried, and validate_cell then rejected the roof at its own anchor
## with NO_WALL_SUPPORT (#1529). The same hole on the attachment stage left a
## CELL-mounted pillar on a floor that had moved away (#1529, round 5).
static func cell_has_hosts(
	p_cell: Vector3i,
	p_entry: ScenePlacementEntry,
	p_yaw_steps: int,
	p_context: PlacementValidationContext3D,
) -> bool:
	if p_entry == null or p_context == null:
		return false
	if not cell_requires_support(p_entry, p_context):
		return true
	var profile: PlacementSnapProfile3D = p_entry.snap_profile_3d
	var cells: Array[Vector3i] = ObjectPlacementGeometry3D.footprint_cells(
		p_cell, p_entry, p_yaw_steps)
	if profile.require_wall_support \
			and not footprint_cells_without_wall_support(cells, p_context).is_empty():
		return false
	if profile.require_roof_span \
			and not footprint_cells_without_roof_span(cells, p_context).is_empty():
		return false
	if profile.require_column_support:
		if not footprint_cells_without_column_support(
				cells, profile, p_context).is_empty():
			return false
		if p_context.grid != null and is_instance_valid(p_context.grid) \
				and p_context.settings != null:
			for cell: Vector3i in cells:
				var top_row := ObjectPlacementGeometry3D.resolve_surface_row(
					cell, p_context.grid, p_context.settings)
				if top_row != GridMap.INVALID_CELL_ITEM and p_cell.y > top_row \
						and not _is_supported_stack_cell(
							cell, p_cell.y, top_row, profile, p_context):
					return false
	# The attachment stage, in both of its policies. Any partner anywhere on the
	# footprint is enough under the default policy; under
	# require_all_cells_attached every footprint cell needs its own.
	if _attachment_required(profile, p_context):
		if profile.require_all_cells_attached:
			if not footprint_cells_without_support(cells, profile, p_context).is_empty():
				return false
		elif compatible_neighbor_dirs(cells, profile, p_context).is_empty():
			return false
	return true


## Public TOP-support query, the TOP counterpart of [method cell_has_hosts]
## and [method edge_has_hosts]. True when [param p_entry] mounted at
## [param p_cell]/[param p_edge] has every host [method validate_top] demands
## of that socket.
##
## BOTH host stages of a cell-centered socket are resolved here, because
## [method validate_top] runs two of them and a guard that enumerates one is
## blind to the other (#1529, round 7): a family-"floor" deck needs an opposite
## EDGE WALL PAIR, and anything else (a ridge) needs an opposite TOP pair. Both
## reject with [constant Reason.TOP_REQUIRES_EDGE]. Enumerating one family
## against one map — the shape the first cut of this guard took — missed the
## edges-sourced half entirely, so an upper floor deck could be stranded by
## moving a host wall while a ridge on the same socket was correctly refused.
## This query reads the stages themselves, so a future host stage added to
## [method validate_top] is a one-line addition here rather than a new hole.
##
## Every TOP mount demands a host: there is no anchor-only TOP socket, so
## unlike CELL and EDGE there is no separate "requires support" gate. The
## occupancy and incompatibility stages [method validate_top] also runs are
## deliberately NOT read here — a neighbouring piece becoming scene_entry is not
## stranding, and occupancy rejects only the piece being placed.
##
## [member PlacementValidationContext3D.excluded_node] is honoured through both
## pair lookups, so a caller can ask whether a TOP mount would STILL be hosted
## without a candidate node — the question the provider of a cell-centered deck
## or ridge must answer before it moves or is demolished.
static func top_has_hosts(
	p_cell: Vector3i,
	p_edge: Vector3i,
	p_entry: ScenePlacementEntry,
	p_context: PlacementValidationContext3D,
) -> bool:
	if p_entry == null or p_context == null:
		return false
	if not ObjectPlacementGeometry3D.is_top_edge(p_edge):
		return false
	var profile: PlacementSnapProfile3D = p_entry.snap_profile_3d
	if p_edge == Vector3i.ZERO:
		# Cell-centered socket. The deck/ridge split is validate_top's own.
		if profile != null and profile.family == &"floor":
			return _top_hosts_from_pair(_opposite_edge_pair(p_cell, p_context), profile)
		return _top_hosts_from_pair(_opposite_top_pair(p_cell, p_context), profile)
	# Wall-top socket: the host is the EDGE wall under it.
	var edge_key := ObjectPlacementGeometry3D.edge_key(p_cell, p_edge)
	if not _edge_socket_present(p_context, edge_key):
		return false
	if profile == null or not profile.require_adjacent_snap:
		return true
	# Prefer the current TOP stack head (an upper-story wall), exactly as
	# validate_top reads it.
	var family: StringName = &""
	var top_key := ObjectPlacementGeometry3D.top_key(p_cell, p_edge)
	if _top_socket_present(p_context, top_key):
		family = p_context.mounts.top_families.get(top_key, &"") as StringName
	if family == &"":
		family = p_context.mounts.edge_families.get(edge_key, &"") as StringName
	return profile.accepts_family(family)


## True when every family in a host pair satisfies [param p_profile], and a
## profile that demands no adjacent snap accepts whatever pair it was given —
## the family half of both cell-centered stages of [method validate_top].
static func _top_hosts_from_pair(
	p_pair: Array[StringName],
	p_profile: PlacementSnapProfile3D,
) -> bool:
	if p_pair.is_empty():
		return false
	if p_profile == null or not p_profile.require_adjacent_snap:
		return true
	for family_name: StringName in p_pair:
		if not p_profile.accepts_family(family_name):
			return false
	return true


## True when [param p_entry] DEMANDS support at all. Only such a CELL piece can
## be stranded by losing whatever holds it; the rest stand on their own anchor
## and are nobody's dependent. The EDGE counterpart of the same question is
## [method edge_requires_support].
##
## All three of the support-demanding CELL stages [method validate_cell] runs
## are enumerated here, not the two the first cut of this guard listed:
## [member PlacementSnapProfile3D.require_wall_support] and
## [member PlacementSnapProfile3D.require_roof_span] (the roof-kit stages), and
## REQUIRED attachment (the _check_attachment stage, which rejects with
## NO_ADJACENT_SNAP). An attachment-REQUIRED CELL piece is held by an
## accepted-family COLUMN occupant or overlay beside it, so losing that one node
## strands it exactly as losing a wall strands a roof — a pillar mounted on a
## floor was refused nothing and validate_cell then rejected the pillar at its
## own anchor with "'Pillar' (family 'wall') must attach to an adjacent
## ["floor"]." (#1529, round 5). Enumerating the flags a guard happens to know
## is how each earlier round missed the next stage, so this reads the stages'
## own gates instead.
##
## The remaining CELL stages cannot strand a mounted piece and are deliberately
## NOT read here, each for a different reason: _survey_columns and
## _check_surface_support read TERRAIN, which no placement moves;
## _check_world_conflict and _anchor_hosts_identical_overlay reject the piece
## being PLACED because of another node's columns, which only ever blocks a new
## placement — a committed piece is never re-validated against them, and a
## neighbour leaving makes such a piece scene_entry, not stranded.
static func cell_requires_support(
	p_entry: ScenePlacementEntry,
	p_context: PlacementValidationContext3D = null,
) -> bool:
	var profile: PlacementSnapProfile3D = p_entry.snap_profile_3d if p_entry != null else null
	if profile == null:
		return false
	if profile.require_wall_support or profile.require_roof_span:
		return true
	if profile.require_column_support:
		return true
	return _attachment_required(profile, p_context)


static func _edge_span_floor_issue(
	p_cell: Vector3i,
	p_edge: Vector3i,
	p_entry: ScenePlacementEntry,
	p_context: PlacementValidationContext3D,
) -> String:
	if p_context.grid == null or not is_instance_valid(p_context.grid):
		return "'%s' requires floor support under its full EDGE span." % p_entry.display_name
	var span := _span_world_rect(p_cell, p_edge, p_entry, p_context)
	if span.size.x <= 0.0 or span.size.y <= 0.0:
		return "'%s' requires floor support under its full EDGE span, but no span is authored." % \
			p_entry.display_name
	var unsupported: Array[Vector3i] = []
	for cell: Vector3i in _edge_span_support_cells(p_cell, p_edge, span, p_context):
		if not _column_has_family(p_context, ObjectPlacementGeometry3D.column_key(cell), &"floor"):
			unsupported.append(cell)
	if unsupported.is_empty():
		return ""
	unsupported.sort()
	var labels: Array[String] = []
	for cell: Vector3i in unsupported:
		labels.append(str(cell))
	return "'%s' requires floor support under every spanned tile; missing at %s." % [
		p_entry.display_name, ", ".join(labels)]


## Grid cells an EDGE mount's authored span covers on [param p_edge] of
## [param p_cell], the same tiles [method _edge_span_floor_issue] checks for
## floor support. Without an authored span, the entry claims one host edge.
static func edge_span_cells(
	p_cell: Vector3i,
	p_edge: Vector3i,
	p_entry: ScenePlacementEntry,
	p_context: PlacementValidationContext3D,
) -> Array[Vector3i]:
	var span := _span_world_rect(p_cell, p_edge, p_entry, p_context)
	if span.size.x <= 0.0 or span.size.y <= 0.0:
		return [p_cell]
	return _edge_span_support_cells(p_cell, p_edge, span, p_context)


static func _column_has_family(
	p_context: PlacementValidationContext3D,
	p_column_key: Vector3i,
	p_family: StringName,
) -> bool:
	# The occupant channel is keyed by column, so the excluded node has to be
	# resolved through `occupied` before its family counts. Without this a
	# removal counterfactual keeps seeing the very host it is trying to
	# remove, and the EDGE span-floor question answers "still supported" for a
	# floor that is on its way out (#1529).
	if p_context.excluded_node != null \
			and p_context.mounts.occupant_in_column(p_column_key) == p_context.excluded_node:
		return _overlay_union_for(p_column_key, p_context).has(p_family)
	if p_context.mounts.family_in_column(p_column_key) == p_family:
		return true
	return _overlay_union_for(p_column_key, p_context).has(p_family)


static func _edge_span_support_cells(
	p_cell: Vector3i,
	p_edge: Vector3i,
	p_span: Rect2,
	p_context: PlacementValidationContext3D,
) -> Array[Vector3i]:
	var cells: Array[Vector3i] = []
	if p_context.grid == null or not is_instance_valid(p_context.grid):
		return cells
	var grid := p_context.grid
	var world_y := grid.to_global(grid.map_to_local(ObjectPlacementGeometry3D.column_key(p_cell))).y
	var local_min := Vector2(INF, INF)
	var local_max := Vector2(-INF, -INF)
	for point: Vector2 in [
		p_span.position,
		Vector2(p_span.end.x, p_span.position.y),
		Vector2(p_span.position.x, p_span.end.y),
		p_span.end,
	]:
		var local := grid.to_local(Vector3(point.x, world_y, point.y))
		local_min = local_min.min(Vector2(local.x, local.z))
		local_max = local_max.max(Vector2(local.x, local.z))
	var local_span := Rect2(local_min, local_max - local_min)
	var run_axis := Vector3i(0, 0, 1) if p_edge.x != 0 else Vector3i(1, 0, 0)
	var cell_size := grid.cell_size
	var min_cell := maxf(minf(cell_size.x, cell_size.z), 0.001)
	var radius := ceili(maxf(local_span.size.x, local_span.size.y) / min_cell) + 2
	var half := cell_size * 0.5
	for offset: int in range(-radius, radius + 1):
		var cell := ObjectPlacementGeometry3D.column_key(p_cell) + run_axis * offset
		var local_center := grid.map_to_local(cell)
		var cell_rect := Rect2(
			Vector2(local_center.x - half.x, local_center.z - half.z),
			Vector2(cell_size.x, cell_size.z))
		if minf(local_span.end.x, cell_rect.end.x) - maxf(local_span.position.x, cell_rect.position.x) \
				<= SPAN_OVERLAP_EPSILON \
				or minf(local_span.end.y, cell_rect.end.y) - maxf(local_span.position.y, cell_rect.position.y) \
				<= SPAN_OVERLAP_EPSILON:
			continue
		cells.append(cell)
	return cells


## Union of live overlay snap families on one column, derived on demand from
## the raw overlay stack plus placement records. Lazy by design: an eager
## per-attempt precompute over every overlay column measured ~800us at 256
## overlays (O(build) per cursor move, O(n^2) per build); the span probe below
## queries at most 81 columns and attachment checks usually one.
static func _overlay_union_for(
	p_column_key: Vector3i,
	p_context: PlacementValidationContext3D,
) -> Array[StringName]:
	var out: Array[StringName] = []
	for node: Variant in p_context.mounts.overlay_nodes.get(p_column_key, []) as Array:
		if not is_instance_valid(node):
			continue
		if node == p_context.excluded_node:
			continue
		var mount := p_context.mounts.placement_records.get(node) as PlacementMount
		if mount == null or mount.entry == null or mount.entry.snap_profile_3d == null:
			continue
		var fam := mount.entry.snap_profile_3d.family
		if fam != &"" and not out.has(fam):
			out.append(fam)
	return out


## Overlay columns carrying at least one mount of [param p_family]
## (column keys, ascending). Lets consumers sense nearby family mass —
## gable auto-flip reads which side the roof span stands on — without
## reimplementing the overlay-union walk. Deterministic order.
static func overlay_columns_for_family(
	p_family: StringName,
	p_context: PlacementValidationContext3D,
) -> Array[Vector3i]:
	var out: Array[Vector3i] = []
	if p_family == &"" or p_context == null:
		return out
	for key: Variant in (p_context.mounts.overlay_nodes as Dictionary).keys():
		if key is Vector3i and _overlay_union_for(key, p_context).has(p_family):
			out.append(key)
	out.sort()
	return out


## True when [param p_profile] accepts EITHER family published on a column:
## the occupant channel or the non-occupying overlay channel (floors, roofs).
## Union — not overlay-wins — so a plant+floor column still reads as a
## "foundation" partner AND a "floor" partner, whichever the consumer needs.
## Stacked overlays publish a union too: every stacked family is consulted.
static func _accepts_column_family(
	p_profile: PlacementSnapProfile3D,
	p_context: PlacementValidationContext3D,
	p_column_key: Vector3i,
) -> bool:
	for fam: StringName in _overlay_union_for(p_column_key, p_context):
		if p_profile.accepts_family(fam):
			return true
	# The occupant channel counts only when the occupying node is present;
	# an excluded node must read as absent here or a removal counterfactual
	# would keep seeing the host it is trying to remove.
	if p_context.excluded_node != null:
		var occupant := p_context.mounts.occupant_in_column(p_column_key)
		if occupant == p_context.excluded_node:
			return false
	return p_profile.accepts_family(p_context.mounts.family_in_column(p_column_key))


## Player-facing rendering of a snap-family allowlist: bracketed quoted
## names (`["floor", "wall"]`). Plain str() on Array[StringName] leaks
## script syntax (`[&"floor", ...]`) into the action log.
static func _display_family_list(p_families: Array[StringName]) -> String:
	var names: Array[String] = []
	for family: StringName in p_families:
		names.append("\"%s\"" % String(family))
	return "[%s]" % ", ".join(names)


## Player-facing [constant Reason.NO_COLUMN_SUPPORT] text: what the piece needs
## under every covered tile. A profile that lists
## [constant PlacementSnapProfile3D.GROUND_FAMILY] may take the level's ground
## as well, so the sentence says so — and leaves the reserved name out of the
## family list it quotes, which would otherwise ask the player to "hold"
## something called ground.
static func _column_support_message(
	p_entry: ScenePlacementEntry,
	p_profile: PlacementSnapProfile3D,
) -> String:
	var families: Array[StringName] = []
	for family: StringName in p_profile.snaps_with:
		if family != PlacementSnapProfile3D.GROUND_FAMILY:
			families.append(family)
	var held := _display_family_list(families) if not families.is_empty() else ""
	if not p_profile.accepts_family(PlacementSnapProfile3D.GROUND_FAMILY):
		return "'%s' (family '%s') needs a foundation underneath every covered tile: the column below each cell must hold %s." % [
			p_entry.display_name, p_profile.family, held]
	if held.is_empty():
		return "'%s' (family '%s') needs the ground underneath every covered tile." % [
			p_entry.display_name, p_profile.family]
	return "'%s' (family '%s') needs the ground or a piece underneath every covered tile: the column below each cell must hold %s, or the level's ground." % [
		p_entry.display_name, p_profile.family, held]


## True when mounting [param p_entry] on occupied [param p_edge_key] replaces
## the occupant: replacement allowed (the default), matching non-empty
## effective replace groups (authored group, else snap family), and a
## different entry (exact-duplicate mounts stay occupied).
static func is_same_type_edge_replace(
	p_context: PlacementValidationContext3D,
	p_edge_key: Vector3i,
	p_entry: ScenePlacementEntry,
) -> bool:
	if p_context.settings != null and not p_context.settings.allow_same_type_edge_replace:
		return false
	var occupying_family := p_context.mounts.edge_families.get(p_edge_key, &"") as StringName
	if occupying_family == &"":
		return false
	var profile: PlacementSnapProfile3D = p_entry.snap_profile_3d if p_entry != null else null
	if profile == null:
		return false
	var occupant := p_context.mounts.edges.get(p_edge_key) as Node3D
	var mount := p_context.mounts.placement_records.get(occupant) as PlacementMount
	var occupant_group := occupying_family
	if mount != null and mount.entry != null and mount.entry.snap_profile_3d != null:
		occupant_group = mount.entry.snap_profile_3d.effective_replace_group()
	if occupant_group == &"" or profile.effective_replace_group() != occupant_group:
		return false
	if mount != null and _is_same_entry(mount.entry, p_entry):
		return false
	return true

## Exact-duplicate detection for replacement: identical objects match, and
## cataloged entries match by resource path (the same .tres reloaded stays
## a duplicate). Anonymous in-memory entries match by identity only.
static func _is_same_entry(p_a: ScenePlacementEntry, p_b: ScenePlacementEntry) -> bool:
	if p_a == null or p_b == null:
		return false
	if p_a == p_b:
		return true
	return not String(p_a.resource_path).is_empty() \
		and p_a.resource_path == p_b.resource_path


## Blocking span-overlap message for an EDGE mount, or "" when clear. A piece
## longer than its edge (2 m walls on 1 m edges) extends past the anchor
## segment, so mounting must also reject overlap with spans already on
## adjoining edges. Either side without a resolvable span keeps legacy
## single-edge behavior. The anchor occupant is always skipped: it is
## governed by the anchor check, including same-type replacement.
static func _edge_span_overlap_issue(
	p_cell: Vector3i,
	p_edge: Vector3i,
	p_anchor_key: Vector3i,
	p_entry: ScenePlacementEntry,
	p_context: PlacementValidationContext3D,
) -> String:
	if p_context.grid == null or not is_instance_valid(p_context.grid):
		return ""
	var candidate := _span_world_rect(p_cell, p_edge, p_entry, p_context)
	if candidate.size.x <= 0.0 or candidate.size.y <= 0.0:
		return ""
	for key: Variant in p_context.mounts.edges:
		if key == p_anchor_key:
			continue
		var node := p_context.mounts.edges[key] as Node3D
		if node == null or not is_instance_valid(node):
			continue
		var mount := p_context.mounts.placement_records.get(node) as PlacementMount
		if mount == null or mount.entry == null:
			continue
		var other := _span_world_rect(mount.cell, mount.edge, mount.entry, p_context)
		if other.size.x <= 0.0 or other.size.y <= 0.0:
			continue
		if _spans_conflict(candidate, p_edge.x != 0, other, mount.edge.x != 0):
			return "'%s' would overlap '%s' on the adjoining edge span." % [
				p_entry.display_name, mount.entry.display_name]
	return ""


## World XZ span rect for an EDGE mount, or an empty rect when the entry
## authorizes no span. Size comes from authored footprint_3d_world (span
## INTENT: fence rails overhang their meshes for continuity, so mesh size
## would over-block chaining); position comes from the measured mesh
## centroid so offset kits (pas 2 m walls tile from the anchor bay) land
## exactly. Entries without a footprint keep legacy single-edge behavior.
static func _span_world_rect(
	p_cell: Vector3i,
	p_edge: Vector3i,
	p_entry: ScenePlacementEntry,
	p_context: PlacementValidationContext3D,
) -> Rect2:
	var empty := Rect2()
	if p_entry == null:
		return empty
	var size: Vector3 = p_entry.footprint_3d_world
	if size.x <= 0.0 or size.z <= 0.0:
		return empty
	var measured: AABB = p_entry._read_span_bounds()
	if measured.size.x <= 0.0 or measured.size.z <= 0.0:
		return empty
	var center := measured.get_center()
	var local := Rect2(
		Vector2(center.x - size.x * 0.5, center.z - size.z * 0.5),
		Vector2(size.x, size.z))
	var yaw := ObjectPlacementGeometry3D._edge_mount_yaw(p_entry.snap_profile_3d, p_edge)
	return ObjectPlacementGeometry3D._edge_span_rect_xz(p_cell, p_edge, local, yaw, p_context.grid)


## True when two EDGE spans genuinely intersect. Mere touching stays legal.
## Collinear spans conflict on any penetration. Perpendicular spans are valid
## corner or T-junctions when the overlap reaches an end of either span; only
## an intersection interior to both spans is a true pass-through crossing.
static func _spans_conflict(p_a: Rect2, p_a_runs_z: bool, p_b: Rect2, p_b_runs_z: bool) -> bool:
	var overlap_x0 := maxf(p_a.position.x, p_b.position.x)
	var overlap_x1 := minf(p_a.end.x, p_b.end.x)
	var overlap_y0 := maxf(p_a.position.y, p_b.position.y)
	var overlap_y1 := minf(p_a.end.y, p_b.end.y)
	if overlap_x1 - overlap_x0 <= SPAN_OVERLAP_EPSILON \
		or overlap_y1 - overlap_y0 <= SPAN_OVERLAP_EPSILON:
		return false
	if p_a_runs_z == p_b_runs_z:
		return true
	return not (_overlap_touches_span_end(p_a, p_a_runs_z, overlap_x0, overlap_x1, overlap_y0, overlap_y1) \
		or _overlap_touches_span_end(p_b, p_b_runs_z, overlap_x0, overlap_x1, overlap_y0, overlap_y1))


## True when the overlap interval reaches an end of the span along its run
## axis (within epsilon): the geometric signature of a corner joint.
static func _overlap_touches_span_end(
	p_rect: Rect2,
	p_runs_z: bool,
	p_overlap_x0: float,
	p_overlap_x1: float,
	p_overlap_y0: float,
	p_overlap_y1: float,
) -> bool:
	if p_runs_z:
		return p_overlap_y0 <= p_rect.position.y + SPAN_OVERLAP_EPSILON \
			or p_overlap_y1 >= p_rect.end.y - SPAN_OVERLAP_EPSILON
	return p_overlap_x0 <= p_rect.position.x + SPAN_OVERLAP_EPSILON \
		or p_overlap_x1 >= p_rect.end.x - SPAN_OVERLAP_EPSILON


static func validate_face(
	p_cell: Vector3i,
	p_face_normal: Vector3i,
	p_entry: ScenePlacementEntry,
	p_context: PlacementValidationContext3D,
) -> Result:
	var result := Result.new()
	if not _check_entry(result, p_entry):
		return result

	if not ObjectPlacementGeometry3D.is_cardinal_face_normal(p_face_normal):
		result.reject(Reason.INVALID_FACE_NORMAL, "Face normal %s is not one of the four vertical faces." % str(p_face_normal))
		return result

	var face_key := ObjectPlacementGeometry3D.face_key(p_cell, p_face_normal)
	if not p_context.mounts.faces.has(face_key):
		result.reject(Reason.FACE_NOT_REGISTERED, "Face %s of cell %s is not registered for mounting." % [str(p_face_normal), str(p_cell)])
	else:
		var height_band := ObjectPlacementGeometry3D.mount_height_band(p_entry)
		var occupancy_key := ObjectPlacementGeometry3D.face_occupancy_key(
			p_cell, p_face_normal, height_band)
		if p_context.mounts.face_occupancy.has(occupancy_key):
			result.reject(Reason.FACE_OCCUPIED, "Face %s of cell %s at height band %d is already occupied." % [
				str(p_face_normal), str(p_cell), height_band])

	var profile: PlacementSnapProfile3D = p_entry.snap_profile_3d
	if p_context.mounts.faces.has(face_key) and _attachment_required(profile, p_context):
		var family: StringName = p_context.mounts.face_families.get(face_key, &"") as StringName
		if not profile.accepts_family(family):
			result.reject(Reason.FACE_INCOMPATIBLE_FAMILY,
				"'%s' (family '%s') must mount on a face holding %s." % [
					p_entry.display_name, profile.family, _display_family_list(profile.snaps_with)])
	return result


static func validate_top(
	p_cell: Vector3i,
	p_edge: Vector3i,
	p_entry: ScenePlacementEntry,
	p_context: PlacementValidationContext3D,
) -> Result:
	var result := Result.new()
	if not _check_entry(result, p_entry):
		return result
	if not ObjectPlacementGeometry3D.is_top_edge(p_edge):
		result.reject(Reason.INVALID_TOP, "Top %s is not a wall-top edge or cell-centered ridge." % str(p_edge))
		return result

	var top_key := ObjectPlacementGeometry3D.top_key(p_cell, p_edge)
	var profile: PlacementSnapProfile3D = p_entry.snap_profile_3d
	# Story stacking: a TOP wall may host another TOP piece (upper wall or roof)
	# that accepts family "wall". Non-wall tops remain exclusive.
	if p_context.mounts.tops.has(top_key):
		var existing_family: StringName = p_context.mounts.top_families.get(top_key, &"") as StringName
		var can_stack := (
			existing_family == &"wall"
			and profile != null
			and profile.accepts_family(&"wall")
		)
		if not can_stack:
			result.reject(Reason.TOP_OCCUPIED, "Top %s of cell %s is already occupied." % [str(p_edge), str(p_cell)])

	if p_edge == Vector3i.ZERO:
		# Upper-story floor decks sit on opposite host walls. Ridges sit on
		# opposite roof tops. Same cell-centered TOP key, different hosts.
		var deck := profile != null and profile.family == &"floor"
		if deck:
			var walls := _opposite_edge_pair(p_cell, p_context)
			if walls.is_empty():
				result.reject(Reason.TOP_REQUIRES_EDGE,
					"'%s' upper floor requires opposite host walls on cell %s." % [
						p_entry.display_name, str(p_cell)])
			elif profile.require_adjacent_snap:
				for family_name: StringName in walls:
					if not profile.accepts_family(family_name):
						result.reject(Reason.TOP_INCOMPATIBLE_FAMILY,
							"'%s' (family '%s') must sit on walls holding %s." % [
								p_entry.display_name, profile.family, _display_family_list(profile.snaps_with)])
						break
			return result
		var pair := _opposite_top_pair(p_cell, p_context)
		if pair.is_empty():
			result.reject(Reason.TOP_REQUIRES_EDGE,
				"'%s' ridge requires opposite roof tops on cell %s." % [
					p_entry.display_name, str(p_cell)])
		elif profile != null and profile.require_adjacent_snap:
			for family_name: StringName in pair:
				if not profile.accepts_family(family_name):
					result.reject(Reason.TOP_INCOMPATIBLE_FAMILY,
						"'%s' (family '%s') must sit on tops holding %s." % [
							p_entry.display_name, profile.family, _display_family_list(profile.snaps_with)])
					break
		return result

	var edge_key := ObjectPlacementGeometry3D.edge_key(p_cell, p_edge)
	if not p_context.mounts.edges.has(edge_key):
		result.reject(Reason.TOP_REQUIRES_EDGE, "Top %s of cell %s has no host wall." % [str(p_edge), str(p_cell)])
	elif profile != null and profile.require_adjacent_snap:
		# Prefer the current TOP stack head (upper-story wall) when stacking.
		var family: StringName = &""
		if p_context.mounts.tops.has(top_key):
			family = p_context.mounts.top_families.get(top_key, &"") as StringName
		if family == &"":
			family = p_context.mounts.edge_families.get(edge_key, &"") as StringName
		if not profile.accepts_family(family):
			result.reject(Reason.TOP_INCOMPATIBLE_FAMILY,
				"'%s' (family '%s') must sit on a wall holding %s." % [
					p_entry.display_name, profile.family, _display_family_list(profile.snaps_with)])
	return result

static func validate_corner(
	p_cell: Vector3i,
	p_corner: Vector3i,
	p_entry: ScenePlacementEntry,
	p_context: PlacementValidationContext3D,
) -> Result:
	var result := Result.new()
	if not _check_entry(result, p_entry):
		return result

	if not ObjectPlacementGeometry3D.is_cell_corner(p_corner):
		result.reject(Reason.INVALID_CORNER, "Corner %s is not one of the four cell corners." % str(p_corner))
		return result

	var key := ObjectPlacementGeometry3D.corner_key(p_cell, p_corner)
	if p_context.mounts.corners.has(key):
		result.reject(Reason.CORNER_OCCUPIED, "Corner %s of cell %s is already occupied." % [str(p_corner), str(p_cell)])

	var profile: PlacementSnapProfile3D = p_entry.snap_profile_3d
	if _attachment_required(profile, p_context):
		if not _corner_has_hosts(p_cell, p_corner, profile, p_context):
			result.reasons |= Reason.NO_ADJACENT_SNAP
			if profile.resolve_corner_topology(p_context.settings) \
					== PlacementSnapProfile3D.CornerHostTopology.ANY_ONE:
				result.issues.append(
					"'%s' (family '%s') must mount on an intersection touching %s." % [
						p_entry.display_name, profile.family, _display_family_list(profile.snaps_with)])
			else:
				result.issues.append(
					"'%s' (family '%s') must mount on an intersection held by two orthogonal %s." % [
						p_entry.display_name, profile.family, _display_family_list(profile.snaps_with)])
	return result

## Drop verdict for a move: runs the SAME placement validator a fresh commit
## at the target mount would run (ground, bounds, occupancy, support, snap,
## duplicate-anchor), plus mount-face sharing for CELL/EDGE drops. Two
## move-only strictness deltas: edge drops never replace an occupant (a
## drop must not silently demolish one), and the caller removes the moved
## node first so it cannot collide with itself, overriding the context yaw
## with the drop yaw. Returns the full [Result] (valid when legal) so callers
## can report the blocking reasons instead of a bare pass/fail.
static func validate_move_drop(
	p_mount: PlacementMount,
	p_entry: ScenePlacementEntry,
	p_context: PlacementValidationContext3D,
) -> Result:
	if p_mount == null or p_entry == null or p_context == null:
		var missing := Result.new()
		missing.reject(
			Reason.MISSING_ENTRY,
			"Move target is missing its mount, entry, or validation context.")
		return missing
	var profile: PlacementSnapProfile3D = p_entry.snap_profile_3d
	match p_mount.type:
		PlacementMount.Type.EDGE:
			# Moves never replace: placement may swap a same-type edge
			# occupant, but a drop must not silently demolish one.
			var edge_key := ObjectPlacementGeometry3D.edge_key(p_mount.cell, p_mount.edge)
			if p_context.mounts.edges.has(edge_key):
				var taken := Result.new()
				taken.reject(Reason.EDGE_OCCUPIED,
					"Edge %s of cell %s is already occupied." % [str(p_mount.edge), str(p_mount.cell)])
				return taken
			var edge_result := validate_edge(p_mount.cell, p_mount.edge, p_entry, p_context)
			if edge_result.is_valid() and profile != null and profile.provides_mount_faces:
				var face_key := ObjectPlacementGeometry3D.face_key(p_mount.cell, p_mount.edge)
				if not FaceMountResolver3D.can_share_provider_face(
					p_context.mounts.placement_records, face_key, profile, null
				):
					edge_result.reject(Reason.FACE_OCCUPIED,
						"Cannot share the face on edge %s of cell %s: already claimed by an incompatible provider." % [
							str(p_mount.edge), str(p_mount.cell)])
			return edge_result
		PlacementMount.Type.FACE:
			return validate_face(p_mount.cell, p_mount.face_normal, p_entry, p_context)
		PlacementMount.Type.TOP:
			return validate_top(p_mount.cell, p_mount.edge, p_entry, p_context)
		PlacementMount.Type.CORNER:
			return validate_corner(p_mount.cell, p_mount.corner, p_entry, p_context)
		_:
			var cell_result := validate_cell(p_mount.cell, p_entry, p_context)
			if not cell_result.is_valid():
				return cell_result
			if profile == null or not profile.provides_mount_faces:
				return cell_result
			var cells := ObjectPlacementGeometry3D.footprint_cells(
				p_mount.cell, p_entry, p_context.preview_yaw_steps)
			for cell: Vector3i in cells:
				for normal: Vector3i in ObjectPlacementGeometry3D.CARDINAL_FACE_NORMALS:
					if cells.has(cell + normal):
						continue
					var key := ObjectPlacementGeometry3D.face_key(cell, normal)
					if not FaceMountResolver3D.can_share_provider_face(
						p_context.mounts.placement_records, key, profile, null
					):
						cell_result.reject(Reason.FACE_OCCUPIED,
							"Cannot share a provider face on cell %s: already claimed by an incompatible provider." % str(cell))
						return cell_result
			return cell_result


## Player-facing move-failure reason for a drop [Result]: one clause naming
## what is wrong in builder language — no rule codes, coordinates, mount
## kinds, or family jargon. The caller frames it ("Couldn't move Wall: ...").
## Priority order returns the most actionable blocker first; unmapped codes
## degrade to the generic fallback until they are mapped here.
static func player_move_failure(p_result: Result, p_entry: ScenePlacementEntry) -> String:
	if p_result == null or p_result.is_valid():
		return "it can't go there"
	var reasons := p_result.reasons
	if reasons & Reason.OUT_OF_BOUNDS != 0:
		return "it's outside the build area"
	if reasons & (Reason.CELL_OCCUPIED | Reason.EDGE_OCCUPIED | Reason.CORNER_OCCUPIED
			| Reason.TOP_OCCUPIED | Reason.FACE_OCCUPIED | Reason.WORLD_CONFLICT) != 0:
		return "that space is already taken"
	if reasons & (Reason.NO_GROUND | Reason.FLOATING | Reason.INSUFFICIENT_SUPPORT
			| Reason.CENTER_UNSUPPORTED | Reason.EDGE_SUPPORT_EXCEEDED
			| Reason.PLANARITY_EXCEEDED | Reason.SUPPORT_HEIGHT_DELTA
			| Reason.SURFACE_SLOPE | Reason.TOO_STEEP) != 0:
		return "it needs solid support underneath"
	if reasons & Reason.NO_WALL_SUPPORT != 0:
		return "it needs a supporting wall nearby"
	if reasons & Reason.NO_ROOF_SPAN != 0:
		return "it needs another roof slope nearby"
	if reasons & (Reason.NO_ADJACENT_SNAP | Reason.FACE_NOT_REGISTERED
			| Reason.FACE_INCOMPATIBLE_FAMILY | Reason.TOP_REQUIRES_EDGE
			| Reason.TOP_INCOMPATIBLE_FAMILY) != 0:
		return "it needs %s nearby" % _player_family_list(p_entry)
	return "it can't go there"


## Builder-language rendering of the snap families [param p_entry] attaches
## to ("a floor", "a floor or wall"). Family ids are developer words with
## underscores; the spaces and the shared article keep them readable.
static func _player_family_list(p_entry: ScenePlacementEntry) -> String:
	var families: Array[StringName] = []
	if p_entry != null and p_entry.snap_profile_3d != null:
		families = p_entry.snap_profile_3d.snaps_with
	if families.is_empty():
		return "support"
	var words: Array[String] = []
	for family: StringName in families:
		words.append(String(family).replace("_", " "))
	var first := words[0]
	var article := "an" if first.left(1).to_lower() in ["a", "e", "i", "o", "u"] else "a"
	if words.size() == 1:
		return "%s %s" % [article, first]
	if words.size() == 2:
		return "%s %s or %s" % [article, words[0], words[1]]
	var head := ", ".join(words.slice(0, words.size() - 1))
	return "%s %s, or %s" % [article, head, words[words.size() - 1]]


## Families of a pair of opposite wall-tops on [param p_cell], or empty.
##
## [member PlacementValidationContext3D.excluded_node] is honoured: a socket
## occupied only by the excluded node does not complete a pair, so the
## counterfactual a provider's move or demolition asks reads the same world
## [method validate_top] would read once that node is gone (#1529).
static func _opposite_top_pair(
	p_cell: Vector3i,
	p_context: PlacementValidationContext3D,
) -> Array[StringName]:
	var east := ObjectPlacementGeometry3D.top_key(p_cell, Vector3i(1, 0, 0))
	var west := ObjectPlacementGeometry3D.top_key(p_cell, Vector3i(-1, 0, 0))
	if _top_socket_present(p_context, east) and _top_socket_present(p_context, west):
		var east_west: Array[StringName] = [
			p_context.mounts.top_families.get(east, &"") as StringName,
			p_context.mounts.top_families.get(west, &"") as StringName,
		]
		return east_west
	var north := ObjectPlacementGeometry3D.top_key(p_cell, Vector3i(0, 0, 1))
	var south := ObjectPlacementGeometry3D.top_key(p_cell, Vector3i(0, 0, -1))
	if _top_socket_present(p_context, north) and _top_socket_present(p_context, south):
		var north_south: Array[StringName] = [
			p_context.mounts.top_families.get(north, &"") as StringName,
			p_context.mounts.top_families.get(south, &"") as StringName,
		]
		return north_south
	var empty: Array[StringName] = []
	return empty


## Families of a pair of opposite EDGE walls on [param p_cell], or empty.
##
## Exclusion-aware for the same reason as [method _opposite_top_pair]: the
## wall half of a cell-centered TOP host pair is read from `edges`, so a
## counterfactual that did not honour [member
## PlacementValidationContext3D.excluded_node] here would keep seeing the very
## host it is trying to remove (#1529, round 7).
static func _opposite_edge_pair(
	p_cell: Vector3i,
	p_context: PlacementValidationContext3D,
) -> Array[StringName]:
	var east := ObjectPlacementGeometry3D.edge_key(p_cell, Vector3i(1, 0, 0))
	var west := ObjectPlacementGeometry3D.edge_key(p_cell, Vector3i(-1, 0, 0))
	if _edge_socket_present(p_context, east) and _edge_socket_present(p_context, west):
		var east_west: Array[StringName] = [
			p_context.mounts.edge_families.get(east, &"") as StringName,
			p_context.mounts.edge_families.get(west, &"") as StringName,
		]
		return east_west
	var north := ObjectPlacementGeometry3D.edge_key(p_cell, Vector3i(0, 0, 1))
	var south := ObjectPlacementGeometry3D.edge_key(p_cell, Vector3i(0, 0, -1))
	if _edge_socket_present(p_context, north) and _edge_socket_present(p_context, south):
		var north_south: Array[StringName] = [
			p_context.mounts.edge_families.get(north, &"") as StringName,
			p_context.mounts.edge_families.get(south, &"") as StringName,
		]
		return north_south
	var empty: Array[StringName] = []
	return empty


## True when a live node other than the excluded one stands on the EDGE wall
## socket [param p_key].
static func _edge_socket_present(
	p_context: PlacementValidationContext3D,
	p_key: Vector3i,
) -> bool:
	var node: Node3D = p_context.mounts.edges.get(p_key) as Node3D
	return node != null and is_instance_valid(node) and node != p_context.excluded_node


## True when a live node other than the excluded one stands on the TOP socket
## [param p_key].
static func _top_socket_present(
	p_context: PlacementValidationContext3D,
	p_key: Vector3i,
) -> bool:
	var node: Node3D = p_context.mounts.tops.get(p_key) as Node3D
	return node != null and is_instance_valid(node) and node != p_context.excluded_node

## Resolved attachment gate: one policy instead of validator-specific
## readings of the legacy require_adjacent_snap boolean.
static func _attachment_required(
	p_profile: PlacementSnapProfile3D,
	p_context: PlacementValidationContext3D,
) -> bool:
	if p_profile == null:
		return false
	# Null-safe: the EDGE and CELL support queries are also called with no
	# context, where the profile's own flags are the only reachable answer.
	# No settings resolves to OPTIONAL, which preserves historical free
	# placement (see PlacementSnapProfile3D.resolve_attachment).
	var settings: ObjectPlacementSettings3D = p_context.settings if p_context != null else null
	return p_profile.requires_attachment(settings)


## Public corner-host query. True when [param p_cell]/[param p_corner] has the
## host geometry [param p_profile] requires. [member
## PlacementValidationContext3D.excluded_node] is honoured, so a caller can ask
## whether a corner would STILL be hosted without a candidate node — the
## question a CORNER dependent's host provider must answer before it moves or
## is demolished. ([method validate_corner] applies the same check as part of
## a fresh placement.)
static func corner_has_hosts(
	p_cell: Vector3i,
	p_corner: Vector3i,
	p_profile: PlacementSnapProfile3D,
	p_context: PlacementValidationContext3D,
) -> bool:
	if p_profile == null or p_context == null:
		return false
	if not ObjectPlacementGeometry3D.is_cell_corner(p_corner):
		return false
	return _corner_has_hosts(p_cell, p_corner, p_profile, p_context)


## Topology-aware CORNER host check: ANY_ONE accepts a single
## compatible host touching the canonical intersection; TWO_ORTHOGONAL keeps
## the strict two-perpendicular-hosts contract.
static func _corner_has_hosts(
	p_cell: Vector3i,
	p_corner: Vector3i,
	p_profile: PlacementSnapProfile3D,
	p_context: PlacementValidationContext3D,
) -> bool:
	var settings: ObjectPlacementSettings3D = p_context.settings
	var topology: int = p_profile.resolve_corner_topology(settings)
	if topology == PlacementSnapProfile3D.CornerHostTopology.ANY_ONE:
		return _corner_has_any_host(p_cell, p_corner, p_profile, p_context)
	return _corner_has_orthogonal_hosts(p_cell, p_corner, p_profile, p_context)


## One compatible host on the corner's own cell or either adjoining cell,
## or one compatible EDGE mount whose span touches the corner point.
## CELL hosts resolve by column; EDGE mounts (which reserve no columns)
## resolve geometrically so corners join edge-wall ends on either side.
static func _corner_has_any_host(
	p_cell: Vector3i,
	p_corner: Vector3i,
	p_profile: PlacementSnapProfile3D,
	p_context: PlacementValidationContext3D,
) -> bool:
	var candidates: Array[Vector3i] = [
		ObjectPlacementGeometry3D.column_key(p_cell),
		ObjectPlacementGeometry3D.column_key(p_cell + Vector3i(p_corner.x, 0, 0)),
		ObjectPlacementGeometry3D.column_key(p_cell + Vector3i(0, 0, p_corner.z)),
	]
	for key: Vector3i in candidates:
		if _accepts_column_family(p_profile, p_context, key):
			return true
	return _corner_touches_edge_mount(p_cell, p_corner, p_profile, p_context)


## True when an accepted-family EDGE mount's world footprint touches the
## corner point (within a float-safe epsilon). Span-agnostic: 1 m panels
## and 2 m wall segments host identically at either end or mid-span.
static func _corner_touches_edge_mount(
	p_cell: Vector3i,
	p_corner: Vector3i,
	p_profile: PlacementSnapProfile3D,
	p_context: PlacementValidationContext3D,
) -> bool:
	if p_context.grid == null or p_context.mounts.edges.is_empty():
		return false
	var cell_size: Vector3 = p_context.grid.cell_size
	var center: Vector3 = p_context.grid.to_global(
		p_context.grid.map_to_local(ObjectPlacementGeometry3D.column_key(p_cell)))
	var point := Vector2(
		center.x + float(p_corner.x) * cell_size.x * 0.5,
		center.z + float(p_corner.z) * cell_size.z * 0.5)
	const TOUCH_EPSILON: float = 0.15
	for key: Variant in p_context.mounts.edges:
		var edge_node := p_context.mounts.edges[key] as Node3D
		if edge_node == p_context.excluded_node:
			continue
		if not p_profile.accepts_family(p_context.mounts.edge_families.get(key, &"") as StringName):
			continue
		var box := _mount_world_rect_xz(edge_node)
		if box.position.x - TOUCH_EPSILON <= point.x \
				and point.x <= box.end.x + TOUCH_EPSILON \
				and box.position.y - TOUCH_EPSILON <= point.y \
				and point.y <= box.end.y + TOUCH_EPSILON:
			return true
	return false


## World XZ rect of a mount node's meshes (origin point when meshless).
static func _mount_world_rect_xz(p_node: Node3D) -> Rect2:
	if p_node == null or not is_instance_valid(p_node):
		return Rect2(Vector2.INF, Vector2.ZERO)
	var rect := Rect2(Vector2.INF, Vector2(-INF, -INF))
	var found := false
	var stack: Array[Node] = [p_node]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		if node is MeshInstance3D:
			var mesh := (node as MeshInstance3D).mesh
			if mesh != null:
				var world: AABB = (node as MeshInstance3D).global_transform * mesh.get_aabb()
				var flat := Rect2(Vector2(world.position.x, world.position.z), Vector2(world.size.x, world.size.z))
				rect = flat if not found else rect.merge(flat)
				found = true
		for child: Node in node.get_children():
			stack.append(child)
	if not found:
		var origin: Vector3 = p_node.global_position
		return Rect2(Vector2(origin.x, origin.z), Vector2.ZERO)
	return rect


## Two perpendicular accepted hosts that share [param p_corner]. The host cell
## may supply only one axis; the other axis must come from a different cell so
## a single wall cannot count as both adjoining pieces. Perpendicularity comes
## from the hosts' persisted CELL mount yaw, not their rendered transform.
static func _corner_has_orthogonal_hosts(
	p_cell: Vector3i,
	p_corner: Vector3i,
	p_profile: PlacementSnapProfile3D,
	p_context: PlacementValidationContext3D,
) -> bool:
	var host := ObjectPlacementGeometry3D.column_key(p_cell)
	var x_neighbor := ObjectPlacementGeometry3D.column_key(
		p_cell + Vector3i(p_corner.x, 0, 0))
	var z_neighbor := ObjectPlacementGeometry3D.column_key(
		p_cell + Vector3i(0, 0, p_corner.z))
	var x_cells: Array[Vector3i] = []
	var z_cells: Array[Vector3i] = []
	if _accepts_column_family(p_profile, p_context, host):
		x_cells.append(host)
		z_cells.append(host)
	if _accepts_column_family(p_profile, p_context, x_neighbor):
		x_cells.append(x_neighbor)
	if _accepts_column_family(p_profile, p_context, z_neighbor):
		z_cells.append(z_neighbor)
	for x_cell: Vector3i in x_cells:
		for z_cell: Vector3i in z_cells:
			if x_cell == z_cell:
				continue
			var x_yaw := _occupied_cell_mount_yaw(x_cell, p_context)
			var z_yaw := _occupied_cell_mount_yaw(z_cell, p_context)
			if x_yaw >= 0 and z_yaw >= 0 and posmod(x_yaw - z_yaw, 2) == 1:
				return true
	return false


## Returns authoritative persisted yaw for a live CELL placement. Missing,
## legacy, or non-CELL mount data fails closed so presentation transforms cannot
## accidentally satisfy the structural CORNER contract.
static func _occupied_cell_mount_yaw(
	p_cell: Vector3i,
	p_context: PlacementValidationContext3D,
) -> int:
	# CORNER keys are columns, not storeys (an upper room still shares the
	# corner posts of the one below), so read the column's occupant.
	var node := p_context.mounts.occupant_in_column(p_cell)
	if node == null or not is_instance_valid(node):
		return -1
	if node == p_context.excluded_node:
		return -1
	var components: Array[Node] = node.find_children("", "SceneEntryInstance", true, false)
	if components.is_empty():
		return -1
	var instance := components[0] as SceneEntryInstance
	if instance == null:
		return -1
	var mount := PlacementMount.from_dict(instance.saved_mount_data)
	if mount == null or mount.type != PlacementMount.Type.CELL:
		return -1
	return mount.yaw_steps


## Cardinal directions (grid space) from the footprint to compatible,
## non-footprint snap partners. One entry per direction; used for seam
## closure and any future partner-aware positioning.
static func compatible_neighbor_dirs(
	p_footprint: Array[Vector3i],
	p_profile: PlacementSnapProfile3D,
	p_context: PlacementValidationContext3D,
) -> Array[Vector3i]:
	var dirs: Array[Vector3i] = []
	for cell: Vector3i in p_footprint:
		for offset: Vector3i in _compatible_neighbor_offsets(cell, p_footprint, p_profile, p_context):
			if not dirs.has(offset):
				dirs.append(offset)
	return dirs


## Chebyshev radius (cells) of the wall-support zone for CELL pieces with
## [member PlacementSnapProfile3D.require_wall_support]. The house roof
## slopes span ~7.6 m from a 2x2 anchor, so the walls under the eaves sit up
## to 2 cells from the anchor cells; radius 2 keeps the canonical deck +
## wall ring green while a bare deck reads red.
const WALL_SUPPORT_RADIUS := 2


## Footprint cells with no load-bearing wall (EDGE mount of family "wall")
## within [constant WALL_SUPPORT_RADIUS]. A wall serves both columns it
## stands between. Used by the require_wall_support policy so only the
## dangling tiles are marked; empty means every cell is supported.
static func footprint_cells_without_wall_support(
	p_footprint: Array[Vector3i],
	p_context: PlacementValidationContext3D,
) -> Array[Vector3i]:
	var lacking: Array[Vector3i] = []
	for cell: Vector3i in p_footprint:
		if not _cell_has_wall_support(cell, p_context):
			lacking.append(cell)
	return lacking


## Chebyshev radius (cells) of the roof-span zone for CELL pieces with
## [member PlacementSnapProfile3D.require_roof_span]. Roof slope meshes span
## ~7.6 m from a 2x2 anchor, so a gable capping the span end sits up to 3
## cells from the nearest roof column; radius 4 keeps the canonical house
## green while a gable in a roofless ring reads red.
const ROOF_SPAN_RADIUS := 4


## True when the COLUMN directly under [param p_cell] publishes a family the
## profile accepts. Both channels count: the occupying CELL node and every
## non-occupying overlay stacked on that exact column, unioned through the
## shared reader, so an occupying foundation and a non-occupying floor deck
## are interchangeable providers.
##
## This is the VERTICAL check. CELL attachment reads the CARDINAL neighbours
## one layer out and cannot see underneath, which is exactly the gap this
## closes: a room whose foundation sits in the cell next door is attached but
## has nothing under it.
##
## [member PlacementValidationContext3D.excluded_node] is honoured through
## both channels, so a caller can ask whether a CELL piece would STILL be
## supported without a candidate node — the question that a foundation's
## provider must answer before it moves or is demolished. Without that, moving
## the floor out from under a room left the room standing on an empty column,
## and validate_cell then rejected the room at its own anchor
## (the #1529 shape, on the vertical axis).
##
## A THIRD channel serves profiles that list
## [constant PlacementSnapProfile3D.GROUND_FAMILY]: the level's own ground
## holds the piece up too, so one entry can stand on the terrain OR on a
## placed piece (a crate on the ground, or a crate on a crate). It is read
## here rather than in [method _accepts_column_family] on purpose: that reader
## also answers corner and neighbour hosts, and the ground must never count as
## a wall partner. The read is the GridMap ground a column rests on, so a
## level whose support comes from physics alone offers no ground family.
static func _cell_has_column_support(
	p_cell: Vector3i,
	p_profile: PlacementSnapProfile3D,
	p_context: PlacementValidationContext3D,
) -> bool:
	if p_profile == null or p_context == null:
		return false
	var column_key := ObjectPlacementGeometry3D.column_key(p_cell)
	if _accepts_column_family(p_profile, p_context, column_key):
		return true
	if not p_profile.accepts_family(PlacementSnapProfile3D.GROUND_FAMILY):
		return false
	return ObjectPlacementGeometry3D.resolve_surface_row(
		column_key, p_context.grid, p_context.settings) != GridMap.INVALID_CELL_ITEM


## Footprint cells with no accepting COLUMN provider directly underneath
## (the [member PlacementSnapProfile3D.require_column_support] policy). Used
## so only the unsupported tiles are marked; empty means every cell is
## supported.
static func footprint_cells_without_column_support(
	p_footprint: Array[Vector3i],
	p_profile: PlacementSnapProfile3D,
	p_context: PlacementValidationContext3D,
) -> Array[Vector3i]:
	var lacking: Array[Vector3i] = []
	for cell: Vector3i in p_footprint:
		if not _cell_has_column_support(cell, p_profile, p_context):
			lacking.append(cell)
	return lacking


## Footprint cells outside every roof span (no family-"roof" overlay column
## within [constant ROOF_SPAN_RADIUS]). Used by the require_roof_span policy
## so only the dangling tiles are marked; empty means every cell caps a span.
static func footprint_cells_without_roof_span(
	p_footprint: Array[Vector3i],
	p_context: PlacementValidationContext3D,
) -> Array[Vector3i]:
	var lacking: Array[Vector3i] = []
	for cell: Vector3i in p_footprint:
		if not _cell_has_roof_span(cell, p_context):
			lacking.append(cell)
	return lacking


## True when a family-"roof" overlay column stands on any zone cell around
## [param p_cell] (9x9 at radius 4).
static func _cell_has_roof_span(
	p_cell: Vector3i,
	p_context: PlacementValidationContext3D,
) -> bool:
	for dx: int in range(-ROOF_SPAN_RADIUS, ROOF_SPAN_RADIUS + 1):
		for dz: int in range(-ROOF_SPAN_RADIUS, ROOF_SPAN_RADIUS + 1):
			var zone := Vector3i(p_cell.x + dx, 0, p_cell.z + dz)
			var unions: Array[StringName] = _overlay_union_for(zone, p_context)
			if unions.has(&"roof"):
				return true
	return false


## True when the anchor already hosts the identical non-occupying CELL piece
## (same entry, same yaw): a restack would z-fight, so it reads as occupied.
## Only the anchor column is compared — stacked mates (opposite slope, rug on
## floor) differ in entry or yaw and still pass.
static func _anchor_hosts_identical_overlay(
	p_anchor: Vector3i,
	p_entry: ScenePlacementEntry,
	p_context: PlacementValidationContext3D,
) -> bool:
	var profile: PlacementSnapProfile3D = p_entry.snap_profile_3d if p_entry != null else null
	var requires_column_support := profile != null and profile.require_column_support
	var yaw: int = p_context.preview_yaw_steps
	for node: Variant in p_context.mounts.placement_records.keys():
		if not is_instance_valid(node):
			continue
		var mount := p_context.mounts.placement_records[node] as PlacementMount
		if mount == null or mount.type != PlacementMount.Type.CELL:
			continue
		if mount.cell != p_anchor:
			continue
		# A piece that needs column support must never overlap an existing
		# CELL piece in the same cell -- it should target the cell above
		# instead. (Issue #1724.) The exception is the piece's own PROVIDER:
		# a room seats on a foundation in the foundation's own cell, which is
		# what its profile says ("such as a room on a foundation"), and a
		# layer that shares its cell with the piece below it is the whole
		# point of occupy_columns = false. What must never share a cell is a
		# piece of the SAME kind -- a stackable crate over another crate has
		# to target the cell above.
		if requires_column_support and not _is_accepted_provider(mount, p_entry, profile):
			return true
		if mount.entry == null or not _is_same_entry(mount.entry, p_entry):
			continue
		if mount.yaw_steps != yaw:
			continue
		return true
	return false


## True when the occupant at the anchor is a PROVIDER this piece may seat
## on: a placed piece whose family the piece accepts, and not a piece of the
## same kind. Two of the same kind are an identical overlay, not a provider --
## that is the case #1724 refuses, so a stackable crate has to target the cell
## above the crate it was aimed at.
static func _is_accepted_provider(
	p_mount: PlacementMount,
	p_entry: ScenePlacementEntry,
	p_profile: PlacementSnapProfile3D,
) -> bool:
	if p_mount == null or p_mount.entry == null or p_profile == null:
		return false
	var occupant_profile: PlacementSnapProfile3D = p_mount.entry.snap_profile_3d
	if occupant_profile == null:
		return false
	if not p_profile.accepts_family(occupant_profile.family):
		return false
	return occupant_profile.family != p_profile.family


## True when a family-"wall" EDGE stands on any of the 5x5 zone cells around
## [param p_cell]. Any wall within radius has an adjacent column inside the
## zone, and any wall edging a zone cell is within radius of the center, so
## scanning zone edges is exact without walking the whole edge registry.
##
## [member PlacementValidationContext3D.excluded_node] is honoured, so a caller
## can ask whether a wall-supported CELL piece would STILL be supported without
## a candidate node — the question that wall's provider must answer before it
## moves or is demolished. Without this, moving the wall out from under a roof
## left the roof mounted over tiles no wall carried, and validate_cell then
## rejected the roof at its own anchor with NO_WALL_SUPPORT (#1529).
static func _cell_has_wall_support(
	p_cell: Vector3i,
	p_context: PlacementValidationContext3D,
) -> bool:
	var seen: Dictionary = {}
	for dx: int in range(-WALL_SUPPORT_RADIUS, WALL_SUPPORT_RADIUS + 1):
		for dz: int in range(-WALL_SUPPORT_RADIUS, WALL_SUPPORT_RADIUS + 1):
			var zone := Vector3i(p_cell.x + dx, 0, p_cell.z + dz)
			for offset: Vector3i in ObjectPlacementGeometry3D.CARDINAL_FACE_NORMALS:
				var key := ObjectPlacementGeometry3D.edge_key(zone, offset)
				if seen.has(key):
					continue
				seen[key] = true
				if not p_context.mounts.edges.has(key):
					continue
				if p_context.mounts.edges[key] == p_context.excluded_node:
					continue
				if (p_context.mounts.edge_families.get(key, &"") as StringName) == &"wall":
					return true
	return false


## Footprint cells with no compatible snap partner in any cardinal
## direction. Used by the require_all_cells_attached policy so only the
## dangling tiles are marked; empty means every cell is supported.
static func footprint_cells_without_support(
	p_footprint: Array[Vector3i],
	p_profile: PlacementSnapProfile3D,
	p_context: PlacementValidationContext3D,
) -> Array[Vector3i]:
	var lacking: Array[Vector3i] = []
	for cell: Vector3i in p_footprint:
		if not _cell_has_compatible_neighbor(cell, p_footprint, p_profile, p_context):
			lacking.append(cell)
	return lacking


static func _cell_has_compatible_neighbor(
	p_cell: Vector3i,
	p_footprint: Array[Vector3i],
	p_profile: PlacementSnapProfile3D,
	p_context: PlacementValidationContext3D,
) -> bool:
	return not _compatible_neighbor_offsets(
		p_cell, p_footprint, p_profile, p_context).is_empty()


static func _compatible_neighbor_offsets(
	p_cell: Vector3i,
	p_footprint: Array[Vector3i],
	p_profile: PlacementSnapProfile3D,
	p_context: PlacementValidationContext3D,
) -> Array[Vector3i]:
	var offsets: Array[Vector3i] = []
	for offset: Vector3i in ObjectPlacementGeometry3D.CARDINAL_FACE_NORMALS:
		var neighbor := p_cell + offset
		if p_footprint.has(neighbor):
			continue
		var neighbor_key := ObjectPlacementGeometry3D.column_key(neighbor)
		if _accepts_column_family(p_profile, p_context, neighbor_key):
			offsets.append(offset)
	return offsets


static func _apply_support_failure(
	p_result: Result,
	p_cells: Array[Vector3i],
	p_support: SurfaceSupportEvaluator3D.Result,
) -> void:
	var reason: int = Reason.INSUFFICIENT_SUPPORT
	var issue: String
	match p_support.rejection_reason:
		&"insufficient_support":
			issue = "Insufficient surface support: %.0f%% supported (min %.0f%%)." % [
				p_support.support_ratio * 100.0,
				p_support.effective_min_support_ratio * 100.0,
			]
		&"center_unsupported":
			reason = Reason.CENTER_UNSUPPORTED
			issue = "Footprint center lacks required support."
		&"edge_support_exceeded":
			reason = Reason.EDGE_SUPPORT_EXCEEDED
			issue = "Unsupported edge %.0f%% exceeds maximum %.0f%%." % [
				p_support.max_unsupported_edge_ratio * 100.0,
				p_support.effective_max_unsupported_edge_ratio * 100.0,
			]
		&"ground_slope_exceeded":
			reason = Reason.SURFACE_SLOPE
			# The configured maximum lives in the settings; the evaluator
			# reports no slope threshold of its own to quote here.
			issue = "Surface slope %.1f degrees exceeds the configured maximum." % p_support.max_slope_degrees
		&"planarity_exceeded":
			reason = Reason.PLANARITY_EXCEEDED
			issue = "Support planarity error %.3f exceeds maximum %.3f." % [
				p_support.max_planarity_error, p_support.effective_planarity_error]
		&"support_height_delta_exceeded":
			reason = Reason.SUPPORT_HEIGHT_DELTA
			issue = "Support height spread %.2f exceeds world-up clearance %.2f." % [
				p_support.max_height_delta, p_support.effective_world_up_clearance]
		&"missing_support_samples":
			issue = "No physics support samples could be evaluated under the footprint."
		_:
			issue = "Surface support is invalid: %s." % String(p_support.rejection_reason)
	p_result.reject(reason, issue, p_cells)


## Lifecycle rejection reason for a validation [Result]: maps this evaluator's
## typed [enum Reason] bits onto the shared [PlacementLifecycleResult] reason
## vocabulary so commit paths report one stable reason per rejection class.
static func lifecycle_reason_for(p_result: Result) -> StringName:
	if p_result.has_reason(Reason.MISSING_ENTRY) \
		or p_result.has_reason(Reason.MISSING_SCENE) \
		or p_result.has_reason(Reason.PHYSICS_UNAVAILABLE):
		return PlacementLifecycleResult.REASON_MISSING_DEPENDENCY
	if p_result.has_reason(Reason.WORLD_CONFLICT):
		# Same-mode GRID contention (multiplayer race for one cell) is an
		# occupancy refusal with a named winner; only a SMOOTH holder makes
		# a GRID attempt cross-mode. Hand-built results without a recorded
		# mode keep the historical cross-mode mapping.
		if p_result.conflict_coordinate_mode == PlacementWorldRecord.CoordinateMode.GRID:
			return PlacementLifecycleResult.REASON_OCCUPANCY_CONFLICT
		return PlacementLifecycleResult.REASON_CROSS_MODE_CONFLICT
	if p_result.has_reason(Reason.CELL_OCCUPIED):
		return PlacementLifecycleResult.REASON_OCCUPANCY_CONFLICT
	if p_result.has_reason(Reason.SURFACE_SLOPE):
		return PlacementLifecycleResult.REASON_SLOPE
	if p_result.has_reason(Reason.NO_GROUND) \
		or p_result.has_reason(Reason.INSUFFICIENT_SUPPORT):
		return PlacementLifecycleResult.REASON_GROUND
	if p_result.has_reason(Reason.TOO_STEEP) \
		or p_result.has_reason(Reason.SUPPORT_HEIGHT_DELTA) \
		or p_result.has_reason(Reason.FLOATING):
		return PlacementLifecycleResult.REASON_ELEVATION
	if p_result.has_reason(Reason.CENTER_UNSUPPORTED) \
		or p_result.has_reason(Reason.EDGE_SUPPORT_EXCEEDED) \
		or p_result.has_reason(Reason.PLANARITY_EXCEEDED) \
		or p_result.has_reason(Reason.NO_ADJACENT_SNAP):
		return PlacementLifecycleResult.REASON_SURFACE
	return PlacementLifecycleResult.REASON_SURFACE
